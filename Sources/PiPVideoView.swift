import Cocoa
import QuartzCore
import ScreenCaptureKit
import CoreAudio
import Accelerate

private struct SyncedLyricLine {
    let time: Double
    let text: String
}

private enum MediaSourcePreference {
    case auto
    case safari
    case music
}

private final class TappablePiPContainer: NSView {
    var onSingleTap: (() -> Void)?
    var onDoubleTap: ((CGFloat, CGFloat) -> Void)?
    var onLongPress: (() -> Void)?
    var onVerticalSwipe: (() -> Void)?
    var onHorizontalSwipe: (() -> Void)?

    private var longPressWorkItem: DispatchWorkItem?
    private var singleTapWorkItem: DispatchWorkItem?
    private var didTriggerLongPress = false
    private var didTriggerSwipe = false
    private var lastTapTime: CFTimeInterval = 0
    private var touchStartPoint: NSPoint = .zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        allowedTouchTypes = [.direct]
        wantsRestingTouches = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func pressBegan(at pt: NSPoint) {
        didTriggerLongPress = false
        didTriggerSwipe = false
        touchStartPoint = pt
        longPressWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, !self.didTriggerSwipe else { return }
            self.didTriggerLongPress = true
            self.singleTapWorkItem?.cancel()
            self.onLongPress?()
        }
        longPressWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    private func pressMoved(to pt: NSPoint) {
        let dy = abs(pt.y - touchStartPoint.y)
        let dx = abs(pt.x - touchStartPoint.x)
        if !didTriggerSwipe && dy > 8 && dy > dx {
            didTriggerSwipe = true
            longPressWorkItem?.cancel()
            singleTapWorkItem?.cancel()
            onVerticalSwipe?()
        } else if !didTriggerSwipe && dx > 16 && dx > dy {
            didTriggerSwipe = true
            longPressWorkItem?.cancel()
            singleTapWorkItem?.cancel()
            onHorizontalSwipe?()
        }
    }

    private func pressEnded(at pt: NSPoint) {
        longPressWorkItem?.cancel()
        longPressWorkItem = nil
        guard !didTriggerLongPress, !didTriggerSwipe else { return }

        let now = CACurrentMediaTime()
        if now - lastTapTime < 0.28 {
            singleTapWorkItem?.cancel()
            singleTapWorkItem = nil
            lastTapTime = 0
            onDoubleTap?(pt.x, bounds.width)
        } else {
            lastTapTime = now
            singleTapWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.onSingleTap?()
            }
            singleTapWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
        }
    }

    override func touchesBegan(with event: NSEvent) {
        let pt = event.touches(matching: .began, in: self).first?.location(in: self) ?? NSPoint(x: bounds.midX, y: bounds.midY)
        pressBegan(at: pt)
    }

    override func touchesMoved(with event: NSEvent) {
        if let pt = event.touches(matching: .moved, in: self).first?.location(in: self) {
            pressMoved(to: pt)
        }
    }

    override func touchesEnded(with event: NSEvent) {
        let pt = event.touches(matching: .ended, in: self).first?.location(in: self) ?? NSPoint(x: bounds.midX, y: bounds.midY)
        pressEnded(at: pt)
    }

    override func touchesCancelled(with event: NSEvent) {
        longPressWorkItem?.cancel()
        longPressWorkItem = nil
    }

    override func mouseDown(with event: NSEvent) {
        pressBegan(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        pressMoved(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        pressEnded(at: convert(event.locationInWindow, from: nil))
    }
}

private final class SwipeableSubtitleView: NSView {
    var onSwipe: (() -> Void)?
    var onTap: (() -> Void)?
    private var startPoint: NSPoint = .zero
    private var didSwipe = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        allowedTouchTypes = [.direct]
        wantsRestingTouches = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesBegan(with event: NSEvent) {
        startPoint = event.touches(matching: .began, in: self).first?.location(in: self) ?? .zero
        didSwipe = false
    }

    override func touchesMoved(with event: NSEvent) {
        guard !didSwipe, let pt = event.touches(matching: .moved, in: self).first?.location(in: self) else { return }
        if abs(pt.x - startPoint.x) > 22 || abs(pt.y - startPoint.y) > 8 {
            didSwipe = true
            onSwipe?()
        }
    }

    override func touchesEnded(with event: NSEvent) {
        if !didSwipe {
            onTap?()
        }
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        didSwipe = false
    }

    override func mouseUp(with event: NSEvent) {
        if !didSwipe {
            onTap?()
        }
    }
}

// MARK: - AVTouchBar-style Multi-Column Spectrum Equalizer (Real Audio + Silence Gate)

private final class AVWaveformView: NSView, SCStreamOutput {
    private let gradientLayer = CAGradientLayer()
    private let shapeMask = CAShapeLayer()
    private let barCount = 100
    private var smoothedHeights: [CGFloat]
    private var liveBands: [CGFloat]
    private var hasLiveAudioData = false
    private var lastAudioPacketTime: CFTimeInterval = 0
    private var timer: Timer?
    private var scStream: SCStream?
    private let audioQueue = DispatchQueue(label: "com.supertouchbar.audiofft", qos: .userInteractive)
    private let lock = NSLock()
    var isPlayingMedia = true

    override init(frame frameRect: NSRect) {
        self.smoothedHeights = Array(repeating: 0.0, count: 100)
        self.liveBands = Array(repeating: 0.0, count: 100)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        gradientLayer.colors = [
            NSColor(calibratedRed: 0.44, green: 0.24, blue: 0.96, alpha: 1.0).cgColor, // deep violet
            NSColor(calibratedRed: 0.86, green: 0.25, blue: 0.78, alpha: 1.0).cgColor, // magenta/pink
            NSColor(calibratedRed: 0.62, green: 0.30, blue: 0.95, alpha: 1.0).cgColor, // purple
            NSColor(calibratedRed: 0.28, green: 0.52, blue: 0.98, alpha: 1.0).cgColor, // electric blue
            NSColor(calibratedRed: 0.16, green: 0.72, blue: 0.96, alpha: 1.0).cgColor, // cyan-blue
            NSColor(calibratedRed: 0.54, green: 0.32, blue: 0.96, alpha: 1.0).cgColor  // violet tail
        ]
        gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        gradientLayer.mask = shapeMask
        layer?.addSublayer(gradientLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        gradientLayer.frame = bounds
        shapeMask.frame = bounds
        renderBars()
    }

    func startAnimating() {
        startSystemAudioCaptureIfPermitted()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
            self?.step()
        }
    }

    func stopAnimating() {
        timer?.invalidate()
        timer = nil
        stopSystemAudioCapture()
    }

    private func startSystemAudioCaptureIfPermitted() {
        guard scStream == nil else { return }
        guard CGPreflightScreenCaptureAccess() else { return }

        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, _ in
            guard let self = self, let display = content?.displays.first else { return }
            let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.capturesAudio = true
            cfg.excludesCurrentProcessAudio = true
            cfg.sampleRate = 48000
            cfg.channelCount = 1
            cfg.width = 2
            cfg.height = 2
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 2)

            let stream = SCStream(filter: filter, configuration: cfg, delegate: nil)
            do {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.audioQueue)
                stream.startCapture { _ in }
                self.scStream = stream
            } catch {
                self.scStream = nil
            }
        }
    }

    private func stopSystemAudioCapture() {
        guard let stream = scStream else { return }
        scStream = nil
        hasLiveAudioData = false
        stream.stopCapture { _ in }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLength, dataPointerOut: &dataPointer)
        guard status == noErr, let ptr = dataPointer, totalLength >= MemoryLayout<Float>.size else { return }

        let sampleCount = totalLength / MemoryLayout<Float>.size
        let floatPtr = UnsafeRawPointer(ptr).bindMemory(to: Float.self, capacity: sampleCount)

        // Check overall RMS first — silence gate
        var rms: Float = 0
        vDSP_rmsqv(floatPtr, 1, &rms, vDSP_Length(sampleCount))

        var computed = [CGFloat](repeating: 0, count: barCount)
        if rms > 0.030 {
            // Split samples into FFT (512-point) or energy bins across frequencies
            let n = min(512, sampleCount)
            let log2n = vDSP_Length(floor(log2(Float(n))))
            let fftN = 1 << Int(log2n)
            if fftN >= 64, let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) {
                var window = [Float](repeating: 0, count: fftN)
                vDSP_hann_window(&window, vDSP_Length(fftN), Int32(vDSP_HANN_NORM))
                var windowed = [Float](repeating: 0, count: fftN)
                vDSP_vmul(floatPtr, 1, window, 1, &windowed, 1, vDSP_Length(fftN))

                var realp = [Float](repeating: 0, count: fftN / 2)
                var imagp = [Float](repeating: 0, count: fftN / 2)
                var mags = [Float](repeating: 0, count: fftN / 2)

                realp.withUnsafeMutableBufferPointer { rBuf in
                    imagp.withUnsafeMutableBufferPointer { iBuf in
                        var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                        windowed.withUnsafeBufferPointer { wBuf in
                            wBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftN / 2) { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(fftN / 2))
                            }
                        }
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(kFFTDirection_Forward))
                        vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(fftN / 2))
                    }
                }
                vDSP_destroy_fftsetup(setup)

                let usefulBins = min(84, max(barCount, fftN / 4))
                for b in 0..<barCount {
                    let t0 = Double(b) / Double(barCount)
                    let t1 = Double(b + 1) / Double(barCount)
                    let startBin = max(1, Int(t0 * Double(usefulBins)))
                    let endBin = max(startBin + 1, min(fftN / 2, Int(t1 * Double(usefulBins)) + 1))
                    var sum: Float = 0
                    for k in startBin..<endBin {
                        sum += sqrtf(mags[k])
                    }
                    let avg = sum / Float(endBin - startBin)
                    let freqBoost = 0.85 + 1.45 * Float(b) / Float(barCount)
                    let norm = min(1.0, max(0.0, CGFloat(powf(avg * freqBoost, 0.52))))
                    computed[b] = norm
                }
            }
        }

        lock.lock()
        liveBands = computed
        hasLiveAudioData = true
        lastAudioPacketTime = CACurrentMediaTime()
        lock.unlock()
    }

    private func isSystemOutputMutedOrZero() -> Bool {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr,
              deviceID != kAudioObjectUnknown else {
            return false
        }

        var muted: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &muteAddr, 0, nil, &muteSize, &muted) == noErr, muted != 0 {
            return true
        }

        var vol: Float32 = 1.0
        var volSize = UInt32(MemoryLayout<Float32>.size)
        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &volAddr, 0, nil, &volSize, &vol) == noErr, vol <= 0.005 {
            return true
        }
        return false
    }

    private func step() {
        let now = CACurrentMediaTime()
        lock.lock()
        let liveReady = hasLiveAudioData && (now - lastAudioPacketTime < 0.35)
        let bandsSnapshot = liveBands
        lock.unlock()

        if liveReady {
            // Genuine real-time audio spectrum: drops to 0 on silence
            for i in 0..<barCount {
                let target = bandsSnapshot[i] * 0.65
                let rate: CGFloat = target > smoothedHeights[i] ? 0.12 : 0.08
                smoothedHeights[i] += (target - smoothedHeights[i]) * rate
            }
        } else {
            // No real audio stream yet — keep bars flat at 0 (never fake)
            for i in 0..<barCount {
                smoothedHeights[i] += (0.0 - smoothedHeights[i]) * 0.35
            }
        }
        renderBars()
    }

    private func renderBars() {
        let w = bounds.width
        let h = bounds.height
        guard w > 8, h > 4 else { return }

        let gap: CGFloat = 0.8
        let totalGap = gap * CGFloat(barCount - 1)
        let barW = max(1.0, (w - totalGap) / CGFloat(barCount))
        let corner = min(barW * 0.45, 1.5)
        let path = CGMutablePath()

        for i in 0..<barCount {
            let bx = CGFloat(i) * (barW + gap)
            let rawH = smoothedHeights[i] * (h - 2.0)
            let bh = max(1.5, rawH)
            let rect = CGRect(x: bx, y: 0, width: barW, height: bh)
            path.addRoundedRect(in: rect, cornerWidth: corner, cornerHeight: corner)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shapeMask.path = path
        CATransaction.commit()
    }
}

// MARK: - MediaRemote Bridge (Uses Apple-signed /usr/bin/swift helper on macOS 15.4+ where mediaremoted restricts third-party .app bundles)

private final class MediaRemoteBridge {
    static let shared = MediaRemoteBridge()

    struct NowPlaying {
        let title: String
        let artist: String
        let isPlaying: Bool
        let playbackRate: Double
        let elapsed: Double
        let duration: Double
        let artwork: CGImage?
    }

    private var helperProc: Process?
    private var stdinPipe: Pipe?
    private var latest: NowPlaying?
    private var lastArtworkId: String = ""
    private var cachedArtwork: CGImage?
    private let lock = NSLock()
    private var isRunningHelper = false

    private init() {}

    func startHelperIfNeeded() {
        lock.lock()
        if isRunningHelper {
            lock.unlock()
            return
        }
        isRunningHelper = true
        lock.unlock()

        let swiftScript = """
        import Foundation
        let h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
        typealias GetFn = @convention(c) (DispatchQueue, @escaping ([String: Any]) -> Void) -> Void
        typealias CmdFn = @convention(c) (UInt32, CFDictionary?) -> Bool
        typealias SeekFn = @convention(c) (Double) -> Void
        guard let getSym = dlsym(h, "MRMediaRemoteGetNowPlayingInfo") else { exit(1) }
        let getFn = unsafeBitCast(getSym, to: GetFn.self)
        let cmdSym = dlsym(h, "MRMediaRemoteSendCommand")
        let cmdFn = cmdSym.map { unsafeBitCast($0, to: CmdFn.self) }
        let seekSym = dlsym(h, "MRMediaRemoteSetElapsedTime")
        let seekFn = seekSym.map { unsafeBitCast($0, to: SeekFn.self) }

        DispatchQueue.global().async {
            while let line = readLine() {
                let s = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if s.hasPrefix("SEEK:"), let t = Double(s.dropFirst(5)), let fn = seekFn {
                    fn(max(0.0, t))
                } else if let c = UInt32(s), let fn = cmdFn {
                    _ = fn(c, nil)
                }
            }
        }

        let q = DispatchQueue(label: "mr.poll")
        var lastArtId = ""
        while true {
            let sem = DispatchSemaphore(value: 0)
            getFn(q) { info in
                let title = (info["kMRMediaRemoteNowPlayingInfoTitle"] as? String ?? "").replacingOccurrences(of: "\\n", with: " ").replacingOccurrences(of: "|||", with: " ")
                let artist = (info["kMRMediaRemoteNowPlayingInfoArtist"] as? String ?? "").replacingOccurrences(of: "\\n", with: " ").replacingOccurrences(of: "|||", with: " ")
                let rate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? 0.0
                let elapsed = (info["kMRMediaRemoteNowPlayingInfoElapsedTime"] as? NSNumber)?.doubleValue ?? 0.0
                let duration = (info["kMRMediaRemoteNowPlayingInfoDuration"] as? NSNumber)?.doubleValue ?? 0.0
                let artId = info["kMRMediaRemoteNowPlayingInfoArtworkIdentifier"] as? String ?? title
                var artB64 = ""
                if !title.isEmpty, artId != lastArtId, let data = info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data {
                    lastArtId = artId
                    artB64 = data.base64EncodedString()
                }
                print("\\(title)|||\\(artist)|||\\(rate)|||\\(elapsed)|||\\(duration)|||\\(artId)|||\\(artB64)")
                fflush(stdout)
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 0.4)
            Thread.sleep(forTimeInterval: 0.45)
        }
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        proc.arguments = ["-e", swiftScript]

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = Pipe()

        var lineBuffer = Data()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            lineBuffer.append(chunk)
            while let nlRange = lineBuffer.firstRange(of: Data([0x0A])) {
                let lineData = lineBuffer.subdata(in: 0..<nlRange.lowerBound)
                lineBuffer.removeSubrange(0..<nlRange.upperBound)
                if let line = String(data: lineData, encoding: .utf8) {
                    self?.parseHelperLine(line)
                }
            }
        }

        proc.terminationHandler = { [weak self] _ in
            self?.lock.lock()
            self?.isRunningHelper = false
            self?.helperProc = nil
            self?.stdinPipe = nil
            self?.lock.unlock()
        }

        do {
            try proc.run()
            lock.lock()
            self.helperProc = proc
            self.stdinPipe = inPipe
            self.lock.unlock()
        } catch {
            lock.lock()
            self.isRunningHelper = false
            lock.unlock()
        }
    }

    func stopHelper() {
        lock.lock()
        let p = helperProc
        helperProc = nil
        stdinPipe = nil
        isRunningHelper = false
        latest = nil
        lock.unlock()
        p?.terminate()
    }

    private func parseHelperLine(_ line: String) {
        let parts = line.components(separatedBy: "|||")
        guard parts.count >= 7 else { return }
        let title = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            lock.lock()
            latest = nil
            lock.unlock()
            return
        }
        let artist = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let rate = Double(parts[2]) ?? 0.0
        let elapsed = Double(parts[3]) ?? 0.0
        let duration = Double(parts[4]) ?? 0.0
        let artId = parts[5]
        let artB64 = parts[6]

        lock.lock()
        if !artB64.isEmpty, let data = Data(base64Encoded: artB64), let nsImg = NSImage(data: data) {
            cachedArtwork = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil)
            lastArtworkId = artId
        } else if artId != lastArtworkId {
            cachedArtwork = nil
            lastArtworkId = artId
        }
        let art = cachedArtwork
        latest = NowPlaying(
            title: title,
            artist: artist,
            isPlaying: rate > 0.01,
            playbackRate: rate > 0.01 ? rate : 1.0,
            elapsed: elapsed,
            duration: duration,
            artwork: art
        )
        lock.unlock()
    }

    func getNowPlaying() -> NowPlaying? {
        startHelperIfNeeded()
        lock.lock()
        let val = latest
        lock.unlock()
        return val
    }

    func sendCommand(_ cmd: UInt32) {
        lock.lock()
        let pipe = stdinPipe
        lock.unlock()
        if let data = "\(cmd)\n".data(using: .utf8) {
            try? pipe?.fileHandleForWriting.write(contentsOf: data)
        }
    }

    func seekBy(delta: Double) {
        lock.lock()
        let pipe = stdinPipe
        let current = latest?.elapsed ?? 0.0
        lock.unlock()
        let target = max(0.0, current + delta)
        if let data = "SEEK:\(target)\n".data(using: .utf8) {
            try? pipe?.fileHandleForWriting.write(contentsOf: data)
        }
    }
}

final class PiPVideoView: NSView {
    // Left: PiP Video (106x30) or Spotify Square Artwork (30x30)
    private let pipContainer = TappablePiPContainer()
    private var pipWidthConstraint: NSLayoutConstraint!
    private let videoImageLayer = CALayer()

    private let stateOverlay = NSView()
    private let stateIconLabel = NSTextField(labelWithString: "⏸")
    private let seekOverlayLabel = NSTextField(labelWithString: "")
    private let speedBadgeContainer = NSView()
    private let speedBadgeLabel = NSTextField(labelWithString: "2x")

    // 1pt Red (#FF0000) Progress Bar — visible ONLY when paused
    private let progressBarTrack = NSView()
    private let progressBarFill = NSView()
    private var progressFillWidth: NSLayoutConstraint!

    private let musicWaveLayer = CAGradientLayer()
    private var waveBars: [CALayer] = []
    private var waveTimer: Timer?
    private var wavePhase: CGFloat = 0

    // Right: Fixed-frame Subtitle / Lyrics Container (55% dark translucent, swipeable to switch source, tap to toggle waveform)
    private let subtitleContainer = SwipeableSubtitleView()
    private let subtitleLabel = NSTextField(labelWithString: "Mở video Safari hoặc phát nhạc Spotify / Apple Music")
    private let karaokeClipView = NSView()
    private let karaokeLabel = NSTextField(labelWithString: "")
    private var karaokeClipWidth: NSLayoutConstraint!
    private var karaokeTimer: Timer?
    private var lastRawSpotifyPos: Double = -1
    private var lastMusicBasePos: Double = 0
    private var lastMusicBaseWallTime: CFTimeInterval = 0
    private var lastMusicIsPlaying = false
    private let waveformView = AVWaveformView()
    private var isWaveformMode = false

    private var loopTimer: Timer?
    private var currentPollInterval: TimeInterval = 1.0 / 15.0
    private var lastMediaPlayingTime: CFTimeInterval = CACurrentMediaTime()
    private var splitTimer: Timer?
    private var seekHideTimer: Timer?
    private var isActive = false
    private var isTicking = false
    private var isSafariVideoMode = false
    private var isSpeed2x = false
    private var isCoverArtOnlyMode = false
    private var hasSafariSource = false
    private var hasMusicSource = false
    private var lastKnownPaused = false

    private var sourcePreference: MediaSourcePreference = .auto
    private var lastActiveSource: MediaSourcePreference = .safari
    private var lastTrackedSafariURL: String = ""

    private var currentRawSentence = ""
    private var lastRawInputSentence = ""
    private var currentTrackKey = ""
    private var parsedLyrics: [SyncedLyricLine] = []
    private var fetchingTrackKey: String?

    private var currentYTVideoID = ""
    private var currentSubLang = "vi"
    private var ytVttCues: [SyncedLyricLine] = []
    private var fetchingYTVideoID: String?
    private var lastReportedVideoTime: Double = 0
    private var lastReportedWallTime: CFTimeInterval = 0

    private var artworkCache: [String: NSImage] = [:]
    private var fetchingArtworkURL: String?

    private let cacheDir = "/tmp/AppleTouchBarHub_lyrics"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        try? FileManager.default.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopActive()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 6

        pipContainer.wantsLayer = true
        pipContainer.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.72).cgColor
        pipContainer.layer?.cornerRadius = 5
        pipContainer.layer?.masksToBounds = true
        pipContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pipContainer)

        setupMusicWaveLayer()

        // AspectFill CALayer for zero-distortion Retina rendering
        videoImageLayer.contentsGravity = .resizeAspectFill
        videoImageLayer.masksToBounds = true
        videoImageLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        videoImageLayer.isHidden = true
        pipContainer.layer?.addSublayer(videoImageLayer)

        // Centered circular Pause/Play badge
        stateOverlay.wantsLayer = true
        stateOverlay.layer?.backgroundColor = NSColor(calibratedWhite: 0.0, alpha: 0.65).cgColor
        stateOverlay.layer?.cornerRadius = 11
        stateOverlay.layer?.masksToBounds = true
        stateOverlay.alphaValue = 0.0
        stateOverlay.isHidden = true
        stateOverlay.translatesAutoresizingMaskIntoConstraints = false
        pipContainer.addSubview(stateOverlay)

        stateIconLabel.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        stateIconLabel.textColor = .white
        stateIconLabel.alignment = .center
        stateIconLabel.translatesAutoresizingMaskIntoConstraints = false
        stateOverlay.addSubview(stateIconLabel)

        // Seek / Source overlay
        seekOverlayLabel.wantsLayer = true
        seekOverlayLabel.layer?.backgroundColor = NSColor(calibratedWhite: 0.0, alpha: 0.72).cgColor
        seekOverlayLabel.layer?.cornerRadius = 6
        seekOverlayLabel.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        seekOverlayLabel.textColor = .white
        seekOverlayLabel.alignment = .center
        seekOverlayLabel.isHidden = true
        seekOverlayLabel.translatesAutoresizingMaskIntoConstraints = false
        pipContainer.addSubview(seekOverlayLabel)

        // Speed 2x badge in bottom-right corner (tiny circular gray translucent, centered text)
        speedBadgeContainer.wantsLayer = true
        speedBadgeContainer.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.78).cgColor
        speedBadgeContainer.layer?.cornerRadius = 6.5
        speedBadgeContainer.layer?.masksToBounds = true
        speedBadgeContainer.isHidden = true
        speedBadgeContainer.translatesAutoresizingMaskIntoConstraints = false
        pipContainer.addSubview(speedBadgeContainer)

        speedBadgeLabel.font = NSFont.systemFont(ofSize: 6.5, weight: .bold)
        speedBadgeLabel.textColor = .white
        speedBadgeLabel.alignment = .center
        speedBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        speedBadgeContainer.addSubview(speedBadgeLabel)

        // 1pt Red (#FF0000) Progress Bar — visible ONLY when paused
        progressBarTrack.wantsLayer = true
        progressBarTrack.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.25).cgColor
        progressBarTrack.isHidden = true
        progressBarTrack.translatesAutoresizingMaskIntoConstraints = false
        pipContainer.addSubview(progressBarTrack)

        progressBarFill.wantsLayer = true
        progressBarFill.layer?.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.0, blue: 0.0, alpha: 1.0).cgColor
        progressBarFill.translatesAutoresizingMaskIntoConstraints = false
        progressBarTrack.addSubview(progressBarFill)
        progressFillWidth = progressBarFill.widthAnchor.constraint(equalToConstant: 0)

        // Right: Fixed-frame Subtitle / Lyrics Container (55% dark translucent)
        subtitleContainer.wantsLayer = true
        subtitleContainer.layer?.backgroundColor = NSColor(calibratedWhite: 0.05, alpha: 0.55).cgColor
        subtitleContainer.layer?.cornerRadius = 6
        subtitleContainer.layer?.masksToBounds = true
        subtitleContainer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subtitleContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subtitleContainer)

        subtitleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        subtitleLabel.textColor = .white
        subtitleLabel.alignment = .left
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleContainer.addSubview(subtitleLabel)

        karaokeClipView.wantsLayer = true
        karaokeClipView.layer?.masksToBounds = true
        karaokeClipView.isHidden = true
        karaokeClipView.translatesAutoresizingMaskIntoConstraints = false
        subtitleContainer.addSubview(karaokeClipView)

        karaokeLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        karaokeLabel.textColor = NSColor(calibratedRed: 1.0, green: 0.24, blue: 0.56, alpha: 1.0)
        karaokeLabel.alignment = .left
        karaokeLabel.lineBreakMode = .byTruncatingTail
        karaokeLabel.translatesAutoresizingMaskIntoConstraints = false
        karaokeClipView.addSubview(karaokeLabel)

        karaokeClipWidth = karaokeClipView.widthAnchor.constraint(equalToConstant: 0)

        waveformView.isHidden = true
        waveformView.translatesAutoresizingMaskIntoConstraints = false
        subtitleContainer.addSubview(waveformView)

        pipContainer.onSingleTap = { [weak self] in
            self?.handlePiPTap()
        }
        pipContainer.onDoubleTap = { [weak self] x, width in
            self?.handlePiPDoubleTap(x: x, width: width)
        }
        pipContainer.onLongPress = { [weak self] in
            self?.handlePiPLongPress()
        }
        pipContainer.onVerticalSwipe = { [weak self] in
            self?.handleVerticalSwipeSwitch()
        }
        pipContainer.onHorizontalSwipe = { [weak self] in
            self?.toggleCoverArtOnlyMode()
        }
        subtitleContainer.onSwipe = { [weak self] in
            self?.handleVerticalSwipeSwitch()
        }
        subtitleContainer.onTap = { [weak self] in
            self?.toggleWaveformMode()
        }

        pipWidthConstraint = pipContainer.widthAnchor.constraint(equalToConstant: 76)

        NSLayoutConstraint.activate([
            pipContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            pipContainer.topAnchor.constraint(equalTo: topAnchor),
            pipContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            pipWidthConstraint,

            stateOverlay.centerXAnchor.constraint(equalTo: pipContainer.centerXAnchor),
            stateOverlay.centerYAnchor.constraint(equalTo: pipContainer.centerYAnchor),
            stateOverlay.widthAnchor.constraint(equalToConstant: 22),
            stateOverlay.heightAnchor.constraint(equalToConstant: 22),

            stateIconLabel.centerXAnchor.constraint(equalTo: stateOverlay.centerXAnchor),
            stateIconLabel.centerYAnchor.constraint(equalTo: stateOverlay.centerYAnchor),

            seekOverlayLabel.centerXAnchor.constraint(equalTo: pipContainer.centerXAnchor),
            seekOverlayLabel.centerYAnchor.constraint(equalTo: pipContainer.centerYAnchor),
            seekOverlayLabel.widthAnchor.constraint(equalToConstant: 46),
            seekOverlayLabel.heightAnchor.constraint(equalToConstant: 18),

            speedBadgeContainer.bottomAnchor.constraint(equalTo: pipContainer.bottomAnchor, constant: -3),
            speedBadgeContainer.trailingAnchor.constraint(equalTo: pipContainer.trailingAnchor, constant: -2),
            speedBadgeContainer.widthAnchor.constraint(equalToConstant: 13),
            speedBadgeContainer.heightAnchor.constraint(equalToConstant: 13),

            speedBadgeLabel.centerXAnchor.constraint(equalTo: speedBadgeContainer.centerXAnchor),
            speedBadgeLabel.centerYAnchor.constraint(equalTo: speedBadgeContainer.centerYAnchor),

            progressBarTrack.leadingAnchor.constraint(equalTo: pipContainer.leadingAnchor),
            progressBarTrack.trailingAnchor.constraint(equalTo: pipContainer.trailingAnchor),
            progressBarTrack.bottomAnchor.constraint(equalTo: pipContainer.bottomAnchor),
            progressBarTrack.heightAnchor.constraint(equalToConstant: 1),

            progressBarFill.leadingAnchor.constraint(equalTo: progressBarTrack.leadingAnchor),
            progressBarFill.topAnchor.constraint(equalTo: progressBarTrack.topAnchor),
            progressBarFill.bottomAnchor.constraint(equalTo: progressBarTrack.bottomAnchor),
            progressFillWidth,

            subtitleContainer.leadingAnchor.constraint(equalTo: pipContainer.trailingAnchor, constant: 6),
            subtitleContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            subtitleContainer.topAnchor.constraint(equalTo: topAnchor),
            subtitleContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            subtitleLabel.leadingAnchor.constraint(equalTo: subtitleContainer.leadingAnchor, constant: 10),
            subtitleLabel.trailingAnchor.constraint(equalTo: subtitleContainer.trailingAnchor, constant: -10),
            subtitleLabel.centerYAnchor.constraint(equalTo: subtitleContainer.centerYAnchor),

            karaokeClipView.leadingAnchor.constraint(equalTo: subtitleLabel.leadingAnchor),
            karaokeClipView.topAnchor.constraint(equalTo: subtitleContainer.topAnchor),
            karaokeClipView.bottomAnchor.constraint(equalTo: subtitleContainer.bottomAnchor),
            karaokeClipWidth,

            karaokeLabel.leadingAnchor.constraint(equalTo: karaokeClipView.leadingAnchor),
            karaokeLabel.widthAnchor.constraint(equalTo: subtitleLabel.widthAnchor),
            karaokeLabel.centerYAnchor.constraint(equalTo: subtitleLabel.centerYAnchor),

            waveformView.leadingAnchor.constraint(equalTo: subtitleContainer.leadingAnchor),
            waveformView.trailingAnchor.constraint(equalTo: subtitleContainer.trailingAnchor),
            waveformView.topAnchor.constraint(equalTo: subtitleContainer.topAnchor),
            waveformView.bottomAnchor.constraint(equalTo: subtitleContainer.bottomAnchor)
        ])
    }

    private func setupMusicWaveLayer() {
        musicWaveLayer.colors = [
            NSColor(calibratedRed: 0.12, green: 0.06, blue: 0.28, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.34, green: 0.11, blue: 0.40, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.06, green: 0.14, blue: 0.30, alpha: 1.0).cgColor
        ]
        musicWaveLayer.startPoint = CGPoint(x: 0, y: 0)
        musicWaveLayer.endPoint = CGPoint(x: 1, y: 1)
        pipContainer.layer?.addSublayer(musicWaveLayer)

        for i in 0..<14 {
            let bar = CALayer()
            let hue = CGFloat(i) / 14.0
            bar.backgroundColor = NSColor(calibratedHue: 0.76 + hue * 0.20, saturation: 0.85, brightness: 0.95, alpha: 0.92).cgColor
            bar.cornerRadius = 1.5
            bar.frame = CGRect(x: CGFloat(6 + i * 7), y: 2, width: 4, height: 6)
            musicWaveLayer.addSublayer(bar)
            waveBars.append(bar)
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        musicWaveLayer.frame = pipContainer.bounds
        videoImageLayer.frame = pipContainer.bounds
        CATransaction.commit()
    }

    private func setPiPSize(isSquare: Bool) {
        let targetW: CGFloat = isSquare ? 60 : 76
        guard pipWidthConstraint.constant != targetW else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.allowsImplicitAnimation = true
            pipWidthConstraint.constant = targetW
            layoutSubtreeIfNeeded()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoImageLayer.frame = pipContainer.bounds
        musicWaveLayer.frame = pipContainer.bounds
        CATransaction.commit()
    }

    // MARK: - Lifecycle

    func startActive() {
        isActive = true
        lastMediaPlayingTime = CACurrentMediaTime()
        startWaveAnimation()
        if isWaveformMode {
            waveformView.startAnimating()
        }
        tickOnce()
        scheduleLoopTimer(interval: 1.0 / 15.0)
    }

    private func scheduleLoopTimer(interval: TimeInterval) {
        if loopTimer != nil && abs(currentPollInterval - interval) < 0.01 { return }
        currentPollInterval = interval
        loopTimer?.invalidate()
        loopTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.tickOnce()
        }
    }

    func stopActive() {
        isActive = false
        loopTimer?.invalidate()
        loopTimer = nil
        splitTimer?.invalidate()
        splitTimer = nil
        seekHideTimer?.invalidate()
        seekHideTimer = nil
        karaokeTimer?.invalidate()
        karaokeTimer = nil
        karaokeClipView.isHidden = true
        stopWaveAnimation()
        waveformView.stopAnimating()
        MediaRemoteBridge.shared.stopHelper()
        currentRawSentence = ""
        lastRawInputSentence = ""
    }

    private func toggleWaveformMode() {
        HubSettings.shared.triggerHaptic(.alignment)
        isWaveformMode.toggle()
        subtitleLabel.isHidden = isWaveformMode
        if isWaveformMode {
            karaokeClipView.isHidden = true
        }
        waveformView.isHidden = !isWaveformMode
        if isWaveformMode {
            waveformView.isPlayingMedia = !lastKnownPaused
            waveformView.startAnimating()
        } else {
            waveformView.stopAnimating()
        }
    }

    private func startWaveAnimation() {
        guard waveTimer == nil else { return }
        waveTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.stepWaveFrame()
        }
    }

    private func stopWaveAnimation() {
        waveTimer?.invalidate()
        waveTimer = nil
    }

    private func stepWaveFrame() {
        guard isActive, !musicWaveLayer.isHidden else { return }
        wavePhase += 0.14
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in waveBars.enumerated() {
            let w = sin(wavePhase + CGFloat(i) * 0.48) * 0.5 + 0.5
            let p = cos(wavePhase * 0.65 - CGFloat(i) * 0.28) * 0.5 + 0.5
            let h = 4.0 + (w * 0.65 + p * 0.35) * 18.0
            bar.frame = CGRect(x: CGFloat(6 + i * 7), y: 2, width: 4, height: h)
        }
        CATransaction.commit()
    }

    private func updateProgressBar(current: Double, duration: Double, isPaused: Bool) {
        progressBarTrack.isHidden = !isPaused
        if isPaused && duration > 0 {
            let ratio = CGFloat(max(0, min(1, current / duration)))
            progressFillWidth.constant = pipWidthConstraint.constant * ratio
        }
    }

    // MARK: - Smart Auto-Source Priority (Safari Video vs Spotify/Apple Music)

    private var tickCounter = 0
    private var cachedMusicInfo: MusicTrackInfo?

    private func tickOnce() {
        guard isActive, !isTicking else { return }
        isTicking = true
        tickCounter += 1
        let shouldPollMusic = (tickCounter % 8 == 1) || !isSafariVideoMode

        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            guard let self = self else { return }
            defer { self.isTicking = false }

            let musicInfo: MusicTrackInfo?
            if shouldPollMusic {
                musicInfo = self.fetchMusicPlayback()
                self.cachedMusicInfo = musicInfo
            } else {
                musicInfo = self.cachedMusicInfo
            }
            let safariData = self.fetchSafariVideoAndSubtitle(musicIsPlaying: musicInfo?.isPlaying == true)

            let safariPlayingAudio = (safariData != nil && !safariData!.isPaused && !safariData!.isMuted)
            let musicPlaying = (musicInfo != nil && musicInfo!.isPlaying)
            let anyPlaying = safariPlayingAudio || musicPlaying
            if anyPlaying {
                self.lastMediaPlayingTime = CACurrentMediaTime()
            }
            let isIdleLong = !anyPlaying && (CACurrentMediaTime() - self.lastMediaPlayingTime > 5.0)
            let targetInterval: TimeInterval = isIdleLong ? 2.0 : (1.0 / 15.0)

            let chosenSource: MediaSourcePreference
            switch self.sourcePreference {
            case .safari:
                chosenSource = safariData != nil ? .safari : (musicInfo != nil ? .music : .safari)
            case .music:
                chosenSource = musicInfo != nil ? .music : (safariData != nil ? .safari : .music)
            case .auto:
                if safariPlayingAudio {
                    chosenSource = .safari
                    self.lastActiveSource = .safari
                } else if musicPlaying {
                    chosenSource = .music
                    self.lastActiveSource = .music
                } else if safariData != nil && (self.lastActiveSource == .safari || musicInfo == nil) {
                    chosenSource = .safari
                } else if musicInfo != nil {
                    chosenSource = .music
                } else {
                    chosenSource = .safari
                }
            }

            DispatchQueue.main.async {
                guard self.isActive else { return }
                self.hasSafariSource = (safariData != nil)
                self.hasMusicSource = (musicInfo != nil)
                self.scheduleLoopTimer(interval: targetInterval)
                if chosenSource == .safari, let sData = safariData {
                    self.renderSafariMode(sData)
                } else if chosenSource == .music, let mInfo = musicInfo {
                    self.renderMusicMode(mInfo)
                } else {
                    self.renderIdleMode()
                }
            }
        }
    }

    private func renderSafariMode(_ safariData: SafariFrameData) {
        isSafariVideoMode = true
        karaokeClipView.isHidden = true
        karaokeTimer?.invalidate()
        karaokeTimer = nil
        lastTrackedSafariURL = safariData.url
        setPiPSize(isSquare: false)

        if let cgImg = safariData.cgImage {
            if videoImageLayer.isHidden {
                videoImageLayer.isHidden = false
                musicWaveLayer.isHidden = true
                stopWaveAnimation()
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            videoImageLayer.contents = cgImg
            CATransaction.commit()
        } else if isCoverArtOnlyMode, let vid = extractYouTubeID(safariData.url) {
            let thumbURL = "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
            if let cached = artworkCache[thumbURL],
               let cgImg = cached.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                if videoImageLayer.isHidden {
                    videoImageLayer.isHidden = false
                    musicWaveLayer.isHidden = true
                    stopWaveAnimation()
                }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                videoImageLayer.contents = cgImg
                CATransaction.commit()
            } else {
                loadArtwork(urlString: thumbURL)
            }
        }
        updatePausedIndicator(isPaused: safariData.isPaused)
        updateProgressBar(current: safariData.currentTime, duration: safariData.duration, isPaused: safariData.isPaused)

        let rateChanged = abs(safariData.playbackRate - 1.0) > 0.05
        isSpeed2x = safariData.playbackRate >= 1.8
        if rateChanged {
            let formatted = (safariData.playbackRate.truncatingRemainder(dividingBy: 1.0) == 0)
                ? String(format: "%.0fx", safariData.playbackRate)
                : String(format: "%.2gx", safariData.playbackRate)
            speedBadgeLabel.stringValue = formatted
            speedBadgeContainer.isHidden = false
        } else {
            speedBadgeContainer.isHidden = true
        }
        waveformView.isPlayingMedia = !safariData.isPaused && !safariData.isMuted

        if let vid = extractYouTubeID(safariData.url) {
            let langChanged = !safariData.subLang.isEmpty && safariData.subLang != currentSubLang
            if currentYTVideoID != vid || langChanged {
                currentYTVideoID = vid
                if !safariData.subLang.isEmpty {
                    currentSubLang = safariData.subLang
                }
                ytVttCues = []
                loadYouTubeVTT(videoID: vid, url: safariData.url, lang: currentSubLang)
            }
            if !safariData.isHidden && !safariData.subtitle.isEmpty {
                displaySentence(safariData.subtitle)
            } else if !ytVttCues.isEmpty {
                let now = CACurrentMediaTime()
                let currentSmooth = lastReportedVideoTime + (safariData.isPaused ? 0.0 : min(0.6, (now - lastReportedWallTime) * safariData.playbackRate))
                // Only sync if video jumped (> 1.5s seek) or caught up ahead of smoothPos (never jump backwards!)
                if safariData.isPaused || abs(safariData.currentTime - currentSmooth) > 1.5 || safariData.currentTime > currentSmooth {
                    lastReportedVideoTime = safariData.currentTime
                    lastReportedWallTime = now
                }
                let drift = safariData.isPaused ? 0.0 : min(0.6, (now - lastReportedWallTime) * safariData.playbackRate)
                let smoothPos = lastReportedVideoTime + drift + 0.35
                let line = lineFor(position: smoothPos, in: ytVttCues)
                if !line.isEmpty {
                    displaySentence(line)
                }
            } else if !safariData.subtitle.isEmpty {
                displaySentence(safariData.subtitle)
            } else if !safariData.title.isEmpty && currentRawSentence.isEmpty {
                displaySentence(safariData.title)
            }
        } else if !safariData.subtitle.isEmpty {
            displaySentence(safariData.subtitle)
        } else if !safariData.title.isEmpty && (currentRawSentence.isEmpty || safariData.url == "webapp://mediaremote") {
            displaySentence(safariData.title)
        }
    }

    private func renderMusicMode(_ trackInfo: MusicTrackInfo) {
        isSafariVideoMode = false
        speedBadgeContainer.isHidden = true
        waveformView.isPlayingMedia = trackInfo.isPlaying
        updatePausedIndicator(isPaused: !trackInfo.isPlaying)
        updateProgressBar(current: trackInfo.position, duration: trackInfo.duration, isPaused: !trackInfo.isPlaying)

        if let artURL = trackInfo.artworkURL, !artURL.isEmpty {
            setPiPSize(isSquare: true)
            if let cachedImg = artworkCache[artURL],
               let cgImg = cachedImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                videoImageLayer.contents = cgImg
                videoImageLayer.isHidden = false
                musicWaveLayer.isHidden = true
                stopWaveAnimation()
            } else {
                loadArtwork(urlString: artURL)
            }
        } else {
            setPiPSize(isSquare: false)
            if !videoImageLayer.isHidden {
                videoImageLayer.isHidden = true
                musicWaveLayer.isHidden = false
                startWaveAnimation()
            }
        }

        let key = "\(trackInfo.artist)||\(trackInfo.title)"
        let now = CACurrentMediaTime()
        if !trackInfo.isPlaying || abs(trackInfo.position - lastRawSpotifyPos) > 0.01 {
            lastRawSpotifyPos = trackInfo.position
            lastMusicBasePos = trackInfo.position
            lastMusicBaseWallTime = now
        }
        lastMusicIsPlaying = trackInfo.isPlaying

        if currentTrackKey != key {
            currentTrackKey = key
            parsedLyrics = []
            karaokeClipView.isHidden = true
            displaySentence("Đang tải lời bài hát...")
            loadLyrics(artist: trackInfo.artist, title: trackInfo.title, key: key)
        } else if !parsedLyrics.isEmpty {
            startKaraokeTimerIfNeeded()
            stepKaraokeSweep()
        } else if fetchingTrackKey != key {
            karaokeClipView.isHidden = true
            displaySentence("\(trackInfo.title) — \(trackInfo.artist)")
        }
    }

    private func renderIdleMode() {
        isSafariVideoMode = false
        karaokeClipView.isHidden = true
        karaokeTimer?.invalidate()
        karaokeTimer = nil
        speedBadgeContainer.isHidden = true
        waveformView.isPlayingMedia = false
        stateOverlay.isHidden = true
        progressBarTrack.isHidden = true
        setPiPSize(isSquare: false)
        if !videoImageLayer.isHidden {
            videoImageLayer.isHidden = true
            musicWaveLayer.isHidden = false
            startWaveAnimation()
        }
        displaySentence("Mở video Safari hoặc phát nhạc Spotify / Apple Music")
    }

    // MARK: - Smooth Full-Sentence Display (2-Part Split 1.5s + Instant Cancel + 0.12s Fade)

    private func displaySentence(_ rawText: String) {
        // Keep only the newest line if multiple lines are stacked
        let lines = rawText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var cleaned = (lines.last ?? rawText)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleaned.isEmpty, cleaned != lastRawInputSentence else { return }
        lastRawInputSentence = cleaned

        // If a single cue still contains 2 sentences separated by ". ", "? ", or "! ", keep only the newest sentence
        if cleaned.count > 42 {
            let parts = cleaned.components(separatedBy: CharacterSet(charactersIn: ".!?"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if parts.count >= 2, let newest = parts.last, newest.count >= 6 {
                cleaned = newest
            }
        }

        splitTimer?.invalidate()
        splitTimer = nil
        currentRawSentence = cleaned

        let maxWidth = max(220, subtitleContainer.bounds.width - 20)
        let font = subtitleLabel.font ?? NSFont.systemFont(ofSize: 12, weight: .semibold)
        let textWidth = (cleaned as NSString).size(withAttributes: [.font: font]).width

        if textWidth <= maxWidth {
            setSubtitleTextAnimated(cleaned)
        } else {
            // Keep the newest tail words that fit maxWidth so streaming words never jump back to firstHalf
            let words = cleaned.components(separatedBy: " ").filter { !$0.isEmpty }
            var tail = ""
            for w in words.reversed() {
                let candidate = tail.isEmpty ? w : "\(w) \(tail)"
                let wWidth = (candidate as NSString).size(withAttributes: [.font: font]).width
                if wWidth <= maxWidth {
                    tail = candidate
                } else {
                    break
                }
            }
            setSubtitleTextAnimated(tail.isEmpty ? cleaned : tail)
        }
    }

    private func karaokeLineFor(position: Double) -> (String, Double) {
        guard !parsedLyrics.isEmpty else { return ("", 0.0) }
        var idx = 0
        for (i, line) in parsedLyrics.enumerated() {
            if line.time <= position + 0.25 {
                idx = i
            } else {
                break
            }
        }
        let start = parsedLyrics[idx].time
        let end = (idx + 1 < parsedLyrics.count) ? parsedLyrics[idx + 1].time : (start + 3.2)
        // Account for natural breath/pause gap (~20%) at the end of each LRC line
        let activeDur = max(0.6, (end - start) * 0.80)
        let progress = max(0.0, min(1.0, (position - start) / activeDur))
        return (parsedLyrics[idx].text, progress)
    }

    private func startKaraokeTimerIfNeeded() {
        guard karaokeTimer == nil else { return }
        karaokeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.stepKaraokeSweep()
        }
    }

    private func stepKaraokeSweep() {
        guard isActive, !isSafariVideoMode, !isWaveformMode, !parsedLyrics.isEmpty else {
            karaokeClipView.isHidden = true
            return
        }
        let now = CACurrentMediaTime()
        let smoothPos = lastMusicBasePos + (lastMusicIsPlaying ? max(0.0, now - lastMusicBaseWallTime) : 0.0) + 0.35
        let (line, progress) = karaokeLineFor(position: smoothPos)
        let cleaned = line
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        if subtitleLabel.stringValue != cleaned {
            subtitleLabel.stringValue = cleaned
            karaokeLabel.stringValue = cleaned
        }
        let font = subtitleLabel.font ?? NSFont.systemFont(ofSize: 12, weight: .semibold)
        let textW = (cleaned as NSString).size(withAttributes: [.font: font]).width
        let maxW = max(1, subtitleLabel.bounds.width)
        let visibleW = min(textW, maxW)
        karaokeClipWidth.constant = max(0, min(visibleW, CGFloat(progress) * visibleW))
        karaokeClipView.isHidden = false
    }

    private func setSubtitleTextAnimated(_ text: String) {
        subtitleLabel.stringValue = text
    }

    private func splitSentenceInTwo(_ text: String) -> (String, String) {
        let words = text.components(separatedBy: " ").filter { !$0.isEmpty }
        guard words.count > 1 else { return (text, "") }

        let halfTarget = text.count / 2
        var firstWords: [String] = []
        var acc = 0

        for (idx, w) in words.enumerated() {
            if idx > 0 && acc >= halfTarget {
                return (firstWords.joined(separator: " "), words[idx...].joined(separator: " "))
            }
            firstWords.append(w)
            acc += w.count + 1
        }
        return (text, "")
    }

    // MARK: - Multi-Tab Safari JS (212x60 @2x JPEG 0.85 + Stability Priority)

    private struct SafariFrameData {
        let cgImage: CGImage?
        let subtitle: String
        let subLang: String
        let isHidden: Bool
        let isPaused: Bool
        let isMuted: Bool
        let url: String
        let currentTime: Double
        let duration: Double
        let playbackRate: Double
        let title: String
    }

    private func runningSafariWebAppNames() -> [String] {
        var names: [String] = []
        for app in NSWorkspace.shared.runningApplications {
            let bid = app.bundleIdentifier ?? ""
            let name = app.localizedName ?? ""
            if bid.hasPrefix("com.apple.Safari.WebApp") || name == "YouTube" {
                if !name.isEmpty && !names.contains(name) {
                    names.append(name)
                }
            }
        }
        return names
    }

    private func fetchSafariVideoAndSubtitle(musicIsPlaying: Bool = false) -> SafariFrameData? {
        let skipCanvas = isCoverArtOnlyMode ? "true" : "false"
        let js = """
        (function(){
            var v = document.querySelector('video');
            if (!v || v.readyState < 2) return '';
            var dataUrl = '';
            if (!\(skipCanvas)) {
                try {
                    if (!window._tbCanvas || window._tbCanvas.width !== 160) {
                        window._tbCanvas = document.createElement('canvas');
                        window._tbCanvas.width = 160;
                        window._tbCanvas.height = 46;
                    }
                    var c = window._tbCanvas;
                    var ctx = c.getContext('2d');
                    ctx.drawImage(v, 0, 0, 160, 46);
                    dataUrl = c.toDataURL('image/jpeg', 0.65);
                } catch(e) { dataUrl = ''; }
            }

            var sub = '';
            var subLang = '';
            try {
                var mp = document.getElementById('movie_player');
                if (mp) {
                    if ((!v.textTracks || v.textTracks.length === 0) && typeof mp.loadModule === 'function' && !window._tbLoadedCC) {
                        window._tbLoadedCC = true;
                        mp.loadModule('captions');
                    }
                    if (typeof mp.getOption === 'function') {
                        var tr = mp.getOption('captions', 'track');
                        if (tr && tr.languageCode) subLang = tr.languageCode;
                    }
                }
            } catch(e) {}
            if (!subLang && v.textTracks) {
                var hasActive = false;
                for (var j = 0; j < v.textTracks.length; j++) {
                    if (v.textTracks[j].mode !== 'disabled') {
                        hasActive = true;
                        if (v.textTracks[j].language) { subLang = v.textTracks[j].language; break; }
                    }
                }
                if (!hasActive && v.textTracks.length > 0) {
                    v.textTracks[0].mode = 'hidden';
                    if (v.textTracks[0].language) subLang = v.textTracks[0].language;
                }
            }
            if (!document.hidden && !v.paused) {
                var wins = document.querySelectorAll('.caption-window, .ytp-caption-window-bottom');
                for (var w = 0; w < wins.length; w++) {
                    var cs = window.getComputedStyle(wins[w]);
                    if (cs.display === 'none' || cs.visibility === 'hidden' || cs.opacity === '0') continue;
                    var lines = wins[w].querySelectorAll('.caption-visual-line');
                    if (lines && lines.length > 0) {
                        var lastLine = lines[lines.length - 1];
                        var segs = lastLine.querySelectorAll('.ytp-caption-segment');
                        var txt = (segs && segs.length > 0)
                            ? Array.from(segs).map(function(e){ return e.innerText.trim(); }).filter(Boolean).join(' ')
                            : (lastLine.innerText || '').trim();
                        if (txt) { sub = txt; break; }
                    }
                    var segs = wins[w].querySelectorAll('.ytp-caption-segment');
                    if (segs && segs.length > 0) {
                        var txt = (segs[segs.length - 1].innerText || '').trim();
                        if (txt) { sub = txt; break; }
                    }
                }
                if (!sub && v.textTracks) {
                    for (var j = 0; j < v.textTracks.length; j++) {
                        var cues = v.textTracks[j].activeCues;
                        if (cues && cues.length > 0) {
                            var out = [];
                            for (var k = 0; k < cues.length; k++) {
                                if (cues[k].text) out.push(cues[k].text.replace(/<[^>]+>/g, '').trim());
                            }
                            if (out.length > 0) { sub = out.join(' '); break; }
                        }
                    }
                }
            }
            var title = (document.title || '').replace(' - YouTube', '').trim();
            var muted = (v.muted || v.volume === 0) ? '1' : '0';
            return dataUrl + '|||' + sub + '|||' + subLang + '|||' + (document.hidden ? '1' : '0') + '|||' + (v.paused ? '1' : '0') + '|||' + muted + '|||' + location.href + '|||' + String(v.currentTime || 0) + '|||' + String(v.duration || 0) + '|||' + String(v.playbackRate || 1) + '|||' + title;
        })();
        """
        let escapedJS = js
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        let escapedLastURL = lastTrackedSafariURL
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        // Priority: 1) Safari front tab playing, 2) lastTrackedURL / any tab, 3) Safari Web App fallback
        let script = """
        if application "Safari" is running then
            tell application "Safari"
                set pausedFallback to ""
                -- Step 1: Front tab if playing audio
                if (count of windows) > 0 then
                    try
                        set res to do JavaScript "\(escapedJS)" in current tab of front window
                        if res is not "" then
                            if res contains "|||0|||0|||" then return res
                            set pausedFallback to res
                        end if
                    end try
                end if
                -- Step 2: Check last tracked URL first for stability, then any playing tab
                set firstPlaying to ""
                repeat with w in windows
                    repeat with t in tabs of w
                        try
                            set u to URL of t
                            if u contains "youtube.com" or u contains "youtu.be" then
                                set res to do JavaScript "\(escapedJS)" in t
                                if res is not "" then
                                    if res contains "|||0|||0|||" then
                                        if "\(escapedLastURL)" is not "" and u is "\(escapedLastURL)" then return res
                                        if firstPlaying is "" then set firstPlaying to res
                                    else if "\(escapedLastURL)" is not "" and u is "\(escapedLastURL)" then
                                        set pausedFallback to res
                                    else if pausedFallback is "" then
                                        set pausedFallback to res
                                    end if
                                end if
                            end if
                        end try
                    end repeat
                end repeat
                if firstPlaying is not "" then return firstPlaying
                if pausedFallback is not "" then return pausedFallback
            end tell
        end if
        return ""
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()

        var safariResult: SafariFrameData? = nil
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            if let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                let parts = raw.components(separatedBy: "|||")
                if parts.count >= 11 {
                    let dataUrl = parts[0]
                    var cgImg: CGImage? = nil
                    if !dataUrl.isEmpty {
                        autoreleasepool {
                            let b64: String
                            if let commaIdx = dataUrl.firstIndex(of: ",") {
                                b64 = String(dataUrl[dataUrl.index(after: commaIdx)...])
                            } else {
                                b64 = dataUrl
                            }
                            if let imgData = Data(base64Encoded: b64),
                               let nsImg = NSImage(data: imgData) {
                                cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil)
                            }
                        }
                    }

                    safariResult = SafariFrameData(
                        cgImage: cgImg,
                        subtitle: parts[1],
                        subLang: parts[2],
                        isHidden: parts[3] == "1",
                        isPaused: parts[4] == "1",
                        isMuted: parts[5] == "1",
                        url: parts[6],
                        currentTime: Double(parts[7]) ?? 0.0,
                        duration: Double(parts[8]) ?? 0.0,
                        playbackRate: Double(parts[9]) ?? 1.0,
                        title: parts[10]
                    )
                }
            }
        } catch {}

        // If Safari is actively playing unmuted video, use it; otherwise prefer Web App (only if Spotify/Music isn't playing)
        if let s = safariResult, !s.isPaused && !s.isMuted {
            return s
        }
        if !musicIsPlaying, let webApp = fetchWebAppMediaRemoteFallback() {
            if !webApp.isPaused || safariResult == nil || lastTrackedSafariURL == "webapp://mediaremote" {
                return webApp
            }
        }
        return safariResult
    }

    private func fetchWebAppMediaRemoteFallback() -> SafariFrameData? {
        let webApps = runningSafariWebAppNames()
        guard !webApps.isEmpty, let np = MediaRemoteBridge.shared.getNowPlaying() else {
            return nil
        }

        let displayTitle = np.artist.isEmpty ? np.title : "\(np.title) — \(np.artist)"
        return SafariFrameData(
            cgImage: np.artwork,
            subtitle: "",
            subLang: "",
            isHidden: false,
            isPaused: !np.isPlaying,
            isMuted: false,
            url: "webapp://mediaremote",
            currentTime: np.elapsed,
            duration: np.duration,
            playbackRate: np.playbackRate,
            title: displayTitle
        )
    }

    private func updatePausedIndicator(isPaused: Bool) {
        if isPaused {
            stateIconLabel.stringValue = "⏸"
            stateOverlay.isHidden = false
            stateOverlay.alphaValue = 1.0
        } else if lastKnownPaused && !isPaused {
            stateIconLabel.stringValue = "▶"
            stateOverlay.isHidden = false
            stateOverlay.alphaValue = 1.0
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.45
                stateOverlay.animator().alphaValue = 0.0
            }, completionHandler: {
                if !self.lastKnownPaused {
                    self.stateOverlay.isHidden = true
                }
            })
        } else {
            stateOverlay.isHidden = true
        }
        lastKnownPaused = isPaused
    }

    // MARK: - PiP Gestures: Single Tap, Double Tap (-10s/+10s), Long Press (2x), Vertical Swipe (Source)

    private func handlePiPTap() {
        HubSettings.shared.triggerHaptic(.alignment)
        if isSafariVideoMode {
            let nextPaused = !lastKnownPaused
            updatePausedIndicator(isPaused: nextPaused)
            if lastTrackedSafariURL == "webapp://mediaremote" {
                MediaRemoteBridge.shared.sendCommand(2) // Toggle Play/Pause
            } else {
                runSafariVideoJS("(function(){ var v=document.querySelector('video'); if(v && v.readyState>=2){ v.paused ? v.play() : v.pause(); return '1'; } return ''; })();")
            }
        } else {
            let script = """
            if application "Spotify" is running then
                tell application "Spotify" to playpause
            else if application "Music" is running then
                tell application "Music" to playpause
            end if
            """
            runOsascriptAsync(script)
        }
    }

    private func handlePiPDoubleTap(x: CGFloat, width: CGFloat) {
        HubSettings.shared.triggerHaptic(.alignment)
        let isLeft = x < (width / 2.0)
        if isSafariVideoMode {
            if lastTrackedSafariURL == "webapp://mediaremote" {
                MediaRemoteBridge.shared.seekBy(delta: isLeft ? -10.0 : 10.0)
                showSeekOverlay(isLeft ? "« 10s" : "10s »")
            } else {
                let js = isLeft
                    ? "(function(){ var v=document.querySelector('video'); if(v && v.readyState>=2){ v.currentTime=Math.max(0, v.currentTime-10); return '1'; } return ''; })();"
                    : "(function(){ var v=document.querySelector('video'); if(v && v.readyState>=2){ v.currentTime+=10; return '1'; } return ''; })();"
                runSafariVideoJS(js)
                showSeekOverlay(isLeft ? "« 10s" : "10s »")
            }
        } else {
            let cmd = isLeft ? "previous track" : "next track"
            let script = """
            if application "Spotify" is running then
                tell application "Spotify" to \(cmd)
            else if application "Music" is running then
                tell application "Music" to \(cmd)
            end if
            """
            runOsascriptAsync(script)
            showSeekOverlay(isLeft ? "« Prev" : "Next »")
        }
    }

    private func handlePiPLongPress() {
        guard isSafariVideoMode else { return }
        HubSettings.shared.triggerHaptic(.levelChange)
        isSpeed2x.toggle()
        speedBadgeContainer.isHidden = !isSpeed2x
        let rate = isSpeed2x ? "2.0" : "1.0"
        runSafariVideoJS("(function(){ var v=document.querySelector('video'); if(v && v.readyState>=2){ v.playbackRate=\(rate); return '1'; } return ''; })();")
    }

    private func toggleCoverArtOnlyMode() {
        guard isSafariVideoMode && lastTrackedSafariURL != "webapp://mediaremote" else { return }
        HubSettings.shared.triggerHaptic(.alignment)
        isCoverArtOnlyMode.toggle()
        tickOnce()
    }

    private func handleVerticalSwipeSwitch() {
        // Only switch if the other source actually exists
        if isSafariVideoMode && !hasMusicSource { return }
        if !isSafariVideoMode && !hasSafariSource { return }
        HubSettings.shared.triggerHaptic(.levelChange)
        switch sourcePreference {
        case .auto:
            sourcePreference = isSafariVideoMode ? .music : .safari
        case .safari:
            sourcePreference = .music
        case .music:
            sourcePreference = .safari
        }
        showSeekOverlay(sourcePreference == .music ? "♫ Music" : "▶ Safari")
        tickOnce()
    }

    private func showSeekOverlay(_ text: String) {
        seekHideTimer?.invalidate()
        seekOverlayLabel.stringValue = text
        seekOverlayLabel.isHidden = false
        seekOverlayLabel.alphaValue = 1.0
        seekHideTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            self?.seekOverlayLabel.isHidden = true
        }
    }

    private func runSafariVideoJS(_ js: String) {
        let escapedJS = js.replacingOccurrences(of: "\"", with: "\\\"")
        let escapedLastURL = lastTrackedSafariURL
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let script = """
        if application "Safari" is running then
            tell application "Safari"
                if "\(escapedLastURL)" is not "" then
                    repeat with w in windows
                        repeat with t in tabs of w
                            try
                                if (URL of t) is "\(escapedLastURL)" then
                                    set res to do JavaScript "\(escapedJS)" in t
                                    if res is not "" then return res
                                end if
                            end try
                        end repeat
                    end repeat
                end if
                if (count of windows) > 0 then
                    try
                        set res to do JavaScript "\(escapedJS)" in current tab of front window
                        if res is not "" then return res
                    end try
                end if
                repeat with w in windows
                    repeat with t in tabs of w
                        try
                            set u to URL of t
                            if u contains "youtube.com" or u contains "youtu.be" then
                                set res to do JavaScript "\(escapedJS)" in t
                                if res is not "" then return res
                            end if
                        end try
                    end repeat
                end repeat
            end tell
        end if
        """
        runOsascriptAsync(script)
    }

    private func runOsascriptAsync(_ script: String) {
        DispatchQueue.global(qos: .userInteractive).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try? proc.run()
        }
    }

    // MARK: - Background YouTube Vietnamese VTT Fallback

    private func extractYouTubeID(_ urlStr: String) -> String? {
        let patterns = ["v=([A-Za-z0-9_-]{11})", "youtu\\.be/([A-Za-z0-9_-]{11})", "shorts/([A-Za-z0-9_-]{11})"]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat),
               let m = regex.firstMatch(in: urlStr, range: NSRange(location: 0, length: (urlStr as NSString).length)),
               m.numberOfRanges > 1 {
                return (urlStr as NSString).substring(with: m.range(at: 1))
            }
        }
        return nil
    }

    private func loadYouTubeVTT(videoID: String, url: String, lang: String) {
        let shortLang = String(lang.split(separator: "-").first ?? Substring(lang))
        let targetLang = shortLang.isEmpty ? "vi" : shortLang

        if let existing = findCachedVTT(videoID: videoID, preferredLang: targetLang),
           let content = try? String(contentsOfFile: existing, encoding: .utf8) {
            self.ytVttCues = parseVTT(content)
            return
        }
        guard fetchingYTVideoID != "\(videoID)_\(targetLang)" else { return }
        fetchingYTVideoID = "\(videoID)_\(targetLang)"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let ytdlp = ["/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"].first {
                FileManager.default.isExecutableFile(atPath: $0)
            }
            guard let ytdlpPath = ytdlp else {
                DispatchQueue.main.async { self.fetchingYTVideoID = nil }
                return
            }

            let outTemplate = "\(self.cacheDir)/yt_\(videoID)"
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ytdlpPath)
            proc.arguments = [
                "--write-sub", "--write-auto-sub",
                "--sub-lang", "\(targetLang),\(targetLang)-orig",
                "--sub-format", "vtt",
                "--skip-download",
                "--no-playlist",
                "-o", outTemplate,
                url
            ]
            proc.environment = [
                "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                "HOME": NSHomeDirectory()
            ]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try? proc.run()
            proc.waitUntilExit()

            let cues: [SyncedLyricLine]
            if let vttPath = self.findCachedVTT(videoID: videoID, preferredLang: targetLang),
               let content = try? String(contentsOfFile: vttPath, encoding: .utf8) {
                cues = self.parseVTT(content)
            } else {
                cues = []
            }

            DispatchQueue.main.async {
                if self.currentYTVideoID == videoID {
                    self.ytVttCues = cues
                }
                self.fetchingYTVideoID = nil
            }
        }
    }

    private func findCachedVTT(videoID: String, preferredLang: String) -> String? {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: cacheDir) else { return nil }
        let matches = files.filter { $0.hasPrefix("yt_\(videoID)") && $0.hasSuffix(".vtt") }
        if let exact = matches.first(where: { $0.contains(".\(preferredLang).") || $0.contains(".\(preferredLang)-") }) {
            return "\(cacheDir)/\(exact)"
        }
        return nil
    }

    private func parseVTT(_ vtt: String) -> [SyncedLyricLine] {
        var result: [SyncedLyricLine] = []
        let tagRegex = try? NSRegularExpression(pattern: "<(\\d{1,2}:)?\\d{2}:\\d{2}[.,]\\d{3}>")

        for block in vtt.components(separatedBy: "\n\n") {
            let lines = block.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let timeLine = lines.first(where: { $0.contains("-->") }) else { continue }
            let timeParts = timeLine.components(separatedBy: "-->")
            let startStr = timeParts.first?.trimmingCharacters(in: .whitespaces) ?? ""
            let endStr = timeParts.dropFirst().first?.components(separatedBy: " ").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let startSec = parseVTTTime(startStr) else { continue }
            let endSec = parseVTTTime(endStr) ?? (startSec + 2.5)
            // Skip YouTube's 10ms static transition cues (they duplicate the finished line without <c> tags)
            if (endSec - startSec) < 0.15 { continue }

            let textLines = lines.filter { !$0.contains("-->") && !$0.isEmpty && $0 != "WEBVTT" && Int($0) == nil }
            // Keep only the newest line if VTT cue has stacked lines
            let rawLine = textLines.last ?? ""
            guard !rawLine.isEmpty else { continue }

            // Check for YouTube inline word timestamps: e.g. "word1<00:00:12.345><c> word2</c>"
            let nsRaw = rawLine as NSString
            let matches = tagRegex?.matches(in: rawLine, range: NSRange(location: 0, length: nsRaw.length)) ?? []
            if !matches.isEmpty {
                var lastEnd = 0
                var currentTime = startSec
                var accText = ""

                for m in matches {
                    let prefixRange = NSRange(location: lastEnd, length: m.range.location - lastEnd)
                    let chunk = nsRaw.substring(with: prefixRange)
                        .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !chunk.isEmpty {
                        accText = accText.isEmpty ? chunk : "\(accText) \(chunk)"
                        result.append(SyncedLyricLine(time: currentTime, text: accText))
                    }
                    let tagStr = nsRaw.substring(with: m.range)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
                    if let t = parseVTTTime(tagStr) {
                        currentTime = t
                    }
                    lastEnd = m.range.location + m.range.length
                }
                if lastEnd < nsRaw.length {
                    let tail = nsRaw.substring(from: lastEnd)
                        .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tail.isEmpty {
                        accText = accText.isEmpty ? tail : "\(accText) \(tail)"
                        result.append(SyncedLyricLine(time: currentTime, text: accText))
                    }
                }
            } else {
                let cleanText = rawLine
                    .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanText.isEmpty else { continue }
                if cleanText == result.last?.text { continue }
                let words = cleanText.components(separatedBy: " ").filter { !$0.isEmpty }
                if words.count > 1 {
                    let span = max(0.4, min(endSec - startSec, Double(words.count) * 0.32))
                    let step = span / Double(words.count)
                    var acc = ""
                    for (idx, w) in words.enumerated() {
                        acc = acc.isEmpty ? w : "\(acc) \(w)"
                        result.append(SyncedLyricLine(time: startSec + Double(idx) * step, text: acc))
                    }
                } else {
                    result.append(SyncedLyricLine(time: startSec, text: cleanText))
                }
            }
        }
        let sorted = result.sorted { $0.time < $1.time }
        var cleaned: [SyncedLyricLine] = []
        cleaned.reserveCapacity(sorted.count)
        for item in sorted {
            if let last = cleaned.last {
                if item.text == last.text { continue }
                if abs(item.time - last.time) < 0.04 {
                    // Replace same-timestamp cue with the newer/longer one instead of flickering
                    cleaned[cleaned.count - 1] = SyncedLyricLine(time: last.time, text: item.text)
                    continue
                }
            }
            cleaned.append(item)
        }
        return cleaned
    }

    private func parseVTTTime(_ s: String) -> Double? {
        let parts = s.replacingOccurrences(of: ",", with: ".").components(separatedBy: ":")
        if parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]), let sec = Double(parts[2]) {
            return h * 3600 + m * 60 + sec
        } else if parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) {
            return m * 60 + sec
        }
        return nil
    }

    // MARK: - Spotify / Apple Music + HD Artwork + lrclib.net

    private struct MusicTrackInfo {
        let source: String
        let title: String
        let artist: String
        let position: Double
        let duration: Double
        let isPlaying: Bool
        let artworkURL: String?
    }

    private func fetchMusicPlayback() -> MusicTrackInfo? {
        let script = """
        if application "Spotify" is running then
            tell application "Spotify"
                if player state is playing or player state is paused then
                    set artUrl to ""
                    try
                        set artUrl to (artwork url of current track)
                    end try
                    set durSec to ((duration of current track) / 1000)
                    set isPl to (player state is playing)
                    return "Spotify|||" & (name of current track) & "|||" & (artist of current track) & "|||" & (player position as string) & "|||" & (durSec as string) & "|||" & (isPl as string) & "|||" & artUrl
                end if
            end tell
        end if
        if application "Music" is running then
            tell application "Music"
                if player state is playing or player state is paused then
                    set durSec to (duration of current track)
                    set isPl to (player state is playing)
                    return "Music|||" & (name of current track) & "|||" & (artist of current track) & "|||" & (player position as string) & "|||" & (durSec as string) & "|||" & (isPl as string) & "|||"
                end if
            end tell
        end if
        return ""
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            if let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !str.isEmpty {
                let parts = str.components(separatedBy: "|||")
                if parts.count >= 7 {
                    let pos = Double(parts[3].replacingOccurrences(of: ",", with: ".")) ?? 0.0
                    let dur = Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0.0
                    let isPlaying = parts[5].lowercased() == "true"
                    var art = parts[6].isEmpty ? nil : parts[6]
                    if let rawArt = art {
                        art = rawArt
                            .replacingOccurrences(of: "ab67616d00004851", with: "ab67616d0000b273")
                            .replacingOccurrences(of: "ab67616d00001e02", with: "ab67616d0000b273")
                    }
                    return MusicTrackInfo(
                        source: parts[0],
                        title: parts[1],
                        artist: parts[2],
                        position: pos,
                        duration: dur,
                        isPlaying: isPlaying,
                        artworkURL: art
                    )
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    private func loadArtwork(urlString: String) {
        guard fetchingArtworkURL != urlString, let url = URL(string: urlString) else { return }
        fetchingArtworkURL = urlString
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self = self else { return }
            if let data = data, let img = NSImage(data: data),
               let cgImg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                DispatchQueue.main.async {
                    self.artworkCache[urlString] = img
                    self.fetchingArtworkURL = nil
                    if self.isActive && (!self.isSafariVideoMode || self.isCoverArtOnlyMode) {
                        self.videoImageLayer.contents = cgImg
                        self.videoImageLayer.isHidden = false
                        self.musicWaveLayer.isHidden = true
                        self.stopWaveAnimation()
                    }
                }
            } else {
                DispatchQueue.main.async { self.fetchingArtworkURL = nil }
            }
        }.resume()
    }

    private func loadLyrics(artist: String, title: String, key: String) {
        let safe = key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        let file = "\(cacheDir)/\(String(safe.prefix(120))).lrc"
        if let cached = try? String(contentsOfFile: file, encoding: .utf8), !cached.isEmpty {
            self.parsedLyrics = parseLRC(cached)
            return
        }

        fetchingTrackKey = key
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        comps.queryItems = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: title)
        ]
        guard let url = comps.url else { fetchingTrackKey = nil; return }
        var req = URLRequest(url: url, timeoutInterval: 8.0)
        req.setValue("AppleTouchBarHub/1.0", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self else { return }
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let synced = json["syncedLyrics"] as? String, !synced.isEmpty {
                try? synced.write(toFile: file, atomically: true, encoding: .utf8)
                let lines = self.parseLRC(synced)
                DispatchQueue.main.async {
                    if self.currentTrackKey == key {
                        self.parsedLyrics = lines
                        self.fetchingTrackKey = nil
                    }
                }
            } else {
                DispatchQueue.main.async {
                    if self.currentTrackKey == key {
                        self.fetchingTrackKey = nil
                        self.displaySentence("\(title) — \(artist)")
                    }
                }
            }
        }.resume()
    }

    private func parseLRC(_ lrc: String) -> [SyncedLyricLine] {
        var result: [SyncedLyricLine] = []
        let regex = try? NSRegularExpression(pattern: "\\[(\\d{1,2}):(\\d{2}(?:\\.\\d{1,3})?)\\]")
        for rawLine in lrc.components(separatedBy: .newlines) {
            let nsLine = rawLine as NSString
            let matches = regex?.matches(in: rawLine, range: NSRange(location: 0, length: nsLine.length)) ?? []
            guard !matches.isEmpty else { continue }
            let lastEnd = matches.last!.range.location + matches.last!.range.length
            let lyricText = nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lyricText.isEmpty else { continue }
            for m in matches {
                let minStr = nsLine.substring(with: m.range(at: 1))
                let secStr = nsLine.substring(with: m.range(at: 2))
                if let mins = Double(minStr), let secs = Double(secStr) {
                    result.append(SyncedLyricLine(time: mins * 60.0 + secs, text: lyricText))
                }
            }
        }
        let sorted = result.sorted { $0.time < $1.time }
        var cleaned: [SyncedLyricLine] = []
        cleaned.reserveCapacity(sorted.count)
        for item in sorted {
            if let last = cleaned.last {
                if item.text == last.text { continue }
                if abs(item.time - last.time) < 0.04 {
                    // Replace same-timestamp cue with the newer/longer one instead of flickering
                    cleaned[cleaned.count - 1] = SyncedLyricLine(time: last.time, text: item.text)
                    continue
                }
            }
            cleaned.append(item)
        }
        return cleaned
    }

    private func lineFor(position: Double, in lines: [SyncedLyricLine]? = nil) -> String {
        let source = lines ?? parsedLyrics
        var current = source.first?.text ?? ""
        for line in source {
            if line.time <= position + 0.25 {
                current = line.text
            } else {
                break
            }
        }
        return current
    }
}

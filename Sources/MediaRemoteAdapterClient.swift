import Foundation
import AppKit

/// Real-time (0ms) Now Playing state listener powered by `ungive/mediaremote-adapter`
/// (`MediaRemoteAdapter.framework` + `mediaremote-adapter.pl` via `/usr/bin/perl`).
/// Works on macOS 15+ for all media players and web browsers (Safari, Chrome, Brave, Cốc Cốc, etc.).
final class MediaRemoteAdapterClient {
    static let shared = MediaRemoteAdapterClient()

    private let queue = DispatchQueue(label: "com.supertouchbar.mediaremote-adapter", qos: .userInteractive)
    private var process: Process?
    private var stdoutPipe: Pipe?
    private var lineBuffer = Data()
    private var isRunning = false
    private var restartWorkItem: DispatchWorkItem?

    private(set) var isReady: Bool = false
    private(set) var isAdapterRunning: Bool = false
    private(set) var isPlaying: Bool = false
    private(set) var currentBundleIdentifier: String?
    private(set) var currentTitle: String?
    private(set) var currentArtist: String?
    private var hasReceivedInitialState = false

    typealias PlaybackListener = (_ isPlaying: Bool, _ bundleIdentifier: String?) -> Void
    private var listeners: [UUID: PlaybackListener] = [:]

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.stop()
        }
    }

    @discardableResult
    func addPlaybackListener(_ handler: @escaping PlaybackListener) -> UUID {
        let id = UUID()
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.listeners[id] = handler
            if self.isReady {
                handler(self.isPlaying, self.currentBundleIdentifier)
            }
            if !self.isRunning {
                self.start()
            }
        }
        return id
    }

    func removePlaybackListener(_ id: UUID) {
        DispatchQueue.main.async { [weak self] in
            self?.listeners.removeValue(forKey: id)
        }
    }

    func start() {
        queue.async { [weak self] in
            guard let self = self, !self.isRunning else { return }
            guard let (scriptPath, frameworkPath) = self.resolveAdapterPaths() else {
                return
            }
            self.isRunning = true
            self.launchProcess(scriptPath: scriptPath, frameworkPath: frameworkPath)
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.isRunning = false
            self.restartWorkItem?.cancel()
            self.restartWorkItem = nil
            self.stdoutPipe?.fileHandleForReading.readabilityHandler = nil
            self.stdoutPipe = nil
            if let proc = self.process, proc.isRunning {
                proc.terminate()
            }
            self.process = nil
            self.lineBuffer.removeAll(keepingCapacity: false)
            DispatchQueue.main.async {
                self.isReady = false
                self.isAdapterRunning = false
            }
        }
    }

    private func resolveAdapterPaths() -> (script: String, framework: String)? {
        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL {
            let script = resURL.appendingPathComponent("mediaremote-adapter.pl").path
            let framework = resURL.appendingPathComponent("MediaRemoteAdapter.framework").path
            if fm.fileExists(atPath: script), fm.fileExists(atPath: framework) {
                return (script, framework)
            }
        }
        let fallbackRes = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources")
        let script = fallbackRes.appendingPathComponent("mediaremote-adapter.pl").path
        let framework = fallbackRes.appendingPathComponent("MediaRemoteAdapter.framework").path
        if fm.fileExists(atPath: script), fm.fileExists(atPath: framework) {
            return (script, framework)
        }
        return nil
    }

    private func launchProcess(scriptPath: String, frameworkPath: String) {
        let proc = Process()
        let pipe = Pipe()

        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = [scriptPath, frameworkPath, "stream"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        self.process = proc
        self.stdoutPipe = pipe
        self.lineBuffer.removeAll(keepingCapacity: true)

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            self?.queue.async {
                self?.consumeChunk(chunk)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            self?.queue.async {
                guard let self = self else { return }
                self.stdoutPipe?.fileHandleForReading.readabilityHandler = nil
                self.stdoutPipe = nil
                self.process = nil
                DispatchQueue.main.async {
                    self.isReady = false
                    self.isAdapterRunning = false
                }
                guard self.isRunning else { return }
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self, self.isRunning,
                          let paths = self.resolveAdapterPaths() else { return }
                    self.launchProcess(scriptPath: paths.script, frameworkPath: paths.framework)
                }
                self.restartWorkItem = work
                self.queue.asyncAfter(deadline: .now() + 2.0, execute: work)
            }
        }

        do {
            try proc.run()
            DispatchQueue.main.async {
                self.isAdapterRunning = true
            }
            NSLog("[MediaRemoteAdapter] Started: perl %@ %@ stream", scriptPath, frameworkPath)
        } catch {
            self.process = nil
            self.stdoutPipe = nil
            self.isRunning = false
            DispatchQueue.main.async {
                self.isAdapterRunning = false
            }
            NSLog("[MediaRemoteAdapter] Failed to start: %@", error.localizedDescription)
        }
    }

    private func consumeChunk(_ chunk: Data) {
        lineBuffer.append(chunk)
        let newline = Data([0x0A])
        while let range = lineBuffer.range(of: newline) {
            let lineData = lineBuffer.subdata(in: 0..<range.lowerBound)
            lineBuffer.removeSubrange(0..<range.upperBound)
            if !lineData.isEmpty {
                parseJSONLine(lineData)
            }
        }
    }

    private func parseJSONLine(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String,
              type == "data",
              let payload = obj["payload"] as? [String: Any] else {
            return
        }

        let isDiff = (obj["diff"] as? Bool) ?? false

        var newPlaying: Bool? = nil
        var newBundleId: String? = currentBundleIdentifier
        var newTitle: String? = currentTitle
        var newArtist: String? = currentArtist

        if !isDiff && payload.isEmpty {
            newPlaying = false
            newBundleId = nil
            newTitle = nil
            newArtist = nil
        } else {
            let playingVal = (payload["playing"] as? Bool) ?? (payload["playing"] as? NSNumber)?.boolValue
            let rateVal = (payload["playbackRate"] as? Double) ?? (payload["playbackRate"] as? NSNumber)?.doubleValue

            if playingVal == false || (rateVal != nil && rateVal! <= 0.01) {
                newPlaying = false
            } else if playingVal == true || (rateVal != nil && rateVal! > 0.01) {
                newPlaying = true
            } else if !isDiff {
                newPlaying = false
            }

            if let bundleId = payload["bundleIdentifier"] as? String {
                newBundleId = bundleId
            } else if payload.keys.contains("bundleIdentifier") {
                newBundleId = nil
            }
            if let title = payload["title"] as? String {
                newTitle = title
            }
            if let artist = payload["artist"] as? String {
                newArtist = artist
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let wasReady = self.isReady
            self.isReady = true
            self.currentBundleIdentifier = newBundleId
            self.currentTitle = newTitle
            self.currentArtist = newArtist

            if let playing = newPlaying {
                let changed = (!self.hasReceivedInitialState) || (self.isPlaying != playing) || !wasReady
                self.hasReceivedInitialState = true
                self.isPlaying = playing
                if changed {
                    for handler in self.listeners.values {
                        handler(playing, newBundleId)
                    }
                }
            }
        }
    }
}

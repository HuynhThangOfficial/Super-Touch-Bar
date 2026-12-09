import Cocoa
import AVFoundation
import os

private struct PianoVoice {
    let frequency: Double
    var phase: Double = 0.0
    var amplitude: Double = 0.45
    let decayPerSample: Double
}

final class PianoView: NSView {
    private struct KeySpec {
        let freq: Double
        let isSharp: Bool
        let whiteIndex: Int // 0..13 for white keys, or left-adjacent white index for black keys
    }

    // 2 Octaves (C4 to B5): 14 white keys + 10 black keys = 24 keys
    private let keys: [KeySpec] = [
        // Octave 4
        KeySpec(freq: 261.63, isSharp: false, whiteIndex: 0),  // C4
        KeySpec(freq: 277.18, isSharp: true,  whiteIndex: 0),  // C#4
        KeySpec(freq: 293.66, isSharp: false, whiteIndex: 1),  // D4
        KeySpec(freq: 311.13, isSharp: true,  whiteIndex: 1),  // D#4
        KeySpec(freq: 329.63, isSharp: false, whiteIndex: 2),  // E4
        KeySpec(freq: 349.23, isSharp: false, whiteIndex: 3),  // F4
        KeySpec(freq: 369.99, isSharp: true,  whiteIndex: 3),  // F#4
        KeySpec(freq: 392.00, isSharp: false, whiteIndex: 4),  // G4
        KeySpec(freq: 415.30, isSharp: true,  whiteIndex: 4),  // G#4
        KeySpec(freq: 440.00, isSharp: false, whiteIndex: 5),  // A4
        KeySpec(freq: 466.16, isSharp: true,  whiteIndex: 5),  // A#4
        KeySpec(freq: 493.88, isSharp: false, whiteIndex: 6),  // B4
        // Octave 5
        KeySpec(freq: 523.25, isSharp: false, whiteIndex: 7),  // C5
        KeySpec(freq: 554.37, isSharp: true,  whiteIndex: 7),  // C#5
        KeySpec(freq: 587.33, isSharp: false, whiteIndex: 8),  // D5
        KeySpec(freq: 622.25, isSharp: true,  whiteIndex: 8),  // D#5
        KeySpec(freq: 659.25, isSharp: false, whiteIndex: 9),  // E5
        KeySpec(freq: 698.46, isSharp: false, whiteIndex: 10), // F5
        KeySpec(freq: 739.99, isSharp: true,  whiteIndex: 10), // F#5
        KeySpec(freq: 783.99, isSharp: false, whiteIndex: 11), // G5
        KeySpec(freq: 830.61, isSharp: true,  whiteIndex: 11), // G#5
        KeySpec(freq: 880.00, isSharp: false, whiteIndex: 12), // A5
        KeySpec(freq: 932.33, isSharp: true,  whiteIndex: 12), // A#5
        KeySpec(freq: 987.77, isSharp: false, whiteIndex: 13)  // B5
    ]

    private let whiteKeyCount: CGFloat = 14.0
    private var pressedIndices = Set<Int>()
    private var activeMouseKey: Int?

    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var voices: [PianoVoice] = []
    private var voiceLock = os_unfair_lock_s()
    private var sampleRate: Double = 44100.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = 6
        allowedTouchTypes = [.direct]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func startActive() {
        setupAudioEngineIfNeeded()
        if let engine = audioEngine, !engine.isRunning {
            try? engine.start()
        }
        needsDisplay = true
    }

    func stopActive() {
        pressedIndices.removeAll()
        os_unfair_lock_lock(&voiceLock)
        voices.removeAll()
        os_unfair_lock_unlock(&voiceLock)
        audioEngine?.stop()
    }

    private func setupAudioEngineIfNeeded() {
        guard audioEngine == nil else { return }

        let engine = AVAudioEngine()
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)
        sampleRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 44100.0
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!

        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self = self else { return noErr }
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let sr = self.sampleRate

            os_unfair_lock_lock(&self.voiceLock)
            let count = Int(frameCount)
            for frame in 0..<count {
                var sample: Double = 0.0
                var i = self.voices.count - 1
                while i >= 0 {
                    let phase = self.voices[i].phase
                    let amp = self.voices[i].amplitude
                    let wave = sin(phase) * 0.68
                             + sin(phase * 2.0) * 0.22
                             + sin(phase * 3.0) * 0.10
                    sample += wave * amp

                    self.voices[i].phase += 2.0 * Double.pi * self.voices[i].frequency / sr
                    if self.voices[i].phase > 2.0 * Double.pi {
                        self.voices[i].phase -= 2.0 * Double.pi
                    }
                    self.voices[i].amplitude *= self.voices[i].decayPerSample
                    if self.voices[i].amplitude < 0.0008 {
                        self.voices.remove(at: i)
                    }
                    i -= 1
                }

                let clamped = Float(max(-0.92, min(0.92, sample)))
                for buf in abl {
                    if let ptr = buf.mData?.assumingMemoryBound(to: Float.self) {
                        ptr[frame] = clamped
                    }
                }
            }
            os_unfair_lock_unlock(&self.voiceLock)
            return noErr
        }

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.85

        self.audioEngine = engine
        self.sourceNode = node
    }

    private func playNote(index: Int) {
        guard index >= 0 && index < keys.count else { return }
        if audioEngine?.isRunning != true {
            startActive()
        }
        let freq = keys[index].freq
        let decay = pow(0.001, 1.0 / (sampleRate * 1.15))
        let voice = PianoVoice(frequency: freq, phase: 0.0, amplitude: 0.42, decayPerSample: decay)

        os_unfair_lock_lock(&voiceLock)
        if voices.count > 16 {
            voices.removeFirst()
        }
        voices.append(voice)
        os_unfair_lock_unlock(&voiceLock)
    }

    private func blackKeyRect(forWhiteIndex wIdx: Int) -> CGRect {
        let whiteW = bounds.width / whiteKeyCount
        let blackW = whiteW * 0.58
        let blackH = bounds.height * 0.58
        let x = CGFloat(wIdx + 1) * whiteW - blackW / 2.0
        return CGRect(x: x, y: bounds.height - blackH, width: blackW, height: blackH)
    }

    private func keyIndex(at point: NSPoint) -> Int? {
        guard bounds.width > 0 else { return nil }
        // Check black keys first (top 58% of Touch Bar)
        for (i, key) in keys.enumerated() where key.isSharp {
            if blackKeyRect(forWhiteIndex: key.whiteIndex).contains(point) {
                return i
            }
        }
        // Check white keys
        let whiteW = bounds.width / whiteKeyCount
        let wIdx = Int(point.x / whiteW)
        return keys.firstIndex { !$0.isSharp && $0.whiteIndex == wIdx }
    }

    // MARK: - Touch Bar Multi-Touch & Glissando

    override func touchesBegan(with event: NSEvent) {
        for touch in event.touches(matching: .began, in: self) {
            let pt = touch.location(in: self)
            if let idx = keyIndex(at: pt) {
                pressedIndices.insert(idx)
                playNote(index: idx)
            }
        }
        needsDisplay = true
    }

    override func touchesMoved(with event: NSEvent) {
        var nextIndices = Set<Int>()
        for touch in event.touches(matching: .touching, in: self) {
            let pt = touch.location(in: self)
            if let idx = keyIndex(at: pt) {
                nextIndices.insert(idx)
                if !pressedIndices.contains(idx) {
                    playNote(index: idx)
                }
            }
        }
        if nextIndices != pressedIndices {
            pressedIndices = nextIndices
            needsDisplay = true
        }
    }

    override func touchesEnded(with event: NSEvent) {
        for touch in event.touches(matching: .ended, in: self) {
            let pt = touch.location(in: self)
            if let idx = keyIndex(at: pt) {
                pressedIndices.remove(idx)
            }
        }
        if event.touches(matching: .touching, in: self).isEmpty {
            pressedIndices.removeAll()
        }
        needsDisplay = true
    }

    override func touchesCancelled(with event: NSEvent) {
        pressedIndices.removeAll()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = keyIndex(at: pt) {
            activeMouseKey = idx
            pressedIndices.insert(idx)
            playNote(index: idx)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = keyIndex(at: pt), idx != activeMouseKey {
            if let old = activeMouseKey {
                pressedIndices.remove(old)
            }
            activeMouseKey = idx
            pressedIndices.insert(idx)
            playNote(index: idx)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let idx = activeMouseKey {
            pressedIndices.remove(idx)
            activeMouseKey = nil
            needsDisplay = true
        }
    }

    // MARK: - Realistic Piano Drawing (14 White Keys + 10 Overlaid Black Keys)

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let whiteW = bounds.width / whiteKeyCount

        // 1. Draw all white keys
        for (i, key) in keys.enumerated() where !key.isSharp {
            let rect = CGRect(x: CGFloat(key.whiteIndex) * whiteW + 0.5, y: 0, width: whiteW - 1.0, height: bounds.height)
            let isPressed = pressedIndices.contains(i)
            ctx.setFillColor(isPressed
                ? NSColor(calibratedRed: 0.68, green: 0.88, blue: 1.0, alpha: 1.0).cgColor
                : NSColor(calibratedWhite: 0.96, alpha: 1.0).cgColor)
            ctx.fill(rect)
        }

        // 2. Draw overlaid black sharp keys at top 58%
        for (i, key) in keys.enumerated() where key.isSharp {
            let rect = blackKeyRect(forWhiteIndex: key.whiteIndex)
            let isPressed = pressedIndices.contains(i)
            let path = CGPath(roundedRect: rect, cornerWidth: 2, cornerHeight: 2, transform: nil)
            ctx.setFillColor(isPressed
                ? NSColor.systemCyan.cgColor
                : NSColor(calibratedWhite: 0.08, alpha: 1.0).cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }
    }
}

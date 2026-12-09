import Cocoa
import AVFoundation
import Speech

extension Notification.Name {
    static let robotVoiceListeningChanged = Notification.Name("AppleTouchBarHub.robotVoiceListeningChanged")
}

final class VoiceDictationController {
    private let audioEngine = AVAudioEngine()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer? = SFSpeechRecognizer(locale: Locale(identifier: "vi-VN")) ?? SFSpeechRecognizer()

    private(set) var isRecording: Bool = false
    private var latestTranscript: String = ""
    private var elapsedSeconds: Int = 0
    private var tickTimer: Timer?

    var onStateChanged: ((Bool, Int) -> Void)?
    var onInsertText: ((String) -> Void)?

    func toggleRecording() {
        if isRecording {
            stopAndInsertText()
        } else {
            requestPermissionsAndStart()
        }
    }

    private func requestPermissionsAndStart() {
        SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
            guard authStatus == .authorized else { return }
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                guard granted else { return }
                DispatchQueue.main.async {
                    self?.startRecording()
                }
            }
        }
    }

    private func startRecording() {
        guard !isRecording, let recognizer = recognizer, recognizer.isAvailable else { return }
        latestTranscript = ""
        elapsedSeconds = 0

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if #available(macOS 10.15, *), recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        self.recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            self.recognitionRequest = nil
            return
        }

        isRecording = true
        HubSettings.shared.triggerHaptic(.alignment)
        NotificationCenter.default.post(name: .robotVoiceListeningChanged, object: true)
        onStateChanged?(true, 0)

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            if let result = result {
                self?.latestTranscript = result.bestTranscription.formattedString
            }
            if error != nil {
                DispatchQueue.main.async {
                    if self?.isRecording == true {
                        self?.stopAndInsertText()
                    }
                }
            }
        }

        tickTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, self.isRecording else { return }
            self.elapsedSeconds += 1
            self.onStateChanged?(true, self.elapsedSeconds)
            if self.elapsedSeconds >= 60 {
                self.stopAndInsertText()
            }
        }
        tickTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    func cancelRecording() {
        guard isRecording else { return }
        isRecording = false
        tickTimer?.invalidate()
        tickTimer = nil
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        latestTranscript = ""
        onStateChanged?(false, 0)
        NotificationCenter.default.post(name: .robotVoiceListeningChanged, object: false)
    }

    func stopAndInsertText() {
        guard isRecording else { return }
        isRecording = false
        tickTimer?.invalidate()
        tickTimer = nil

        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil

        onStateChanged?(false, 0)
        NotificationCenter.default.post(name: .robotVoiceListeningChanged, object: false)

        let textToInsert = latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        latestTranscript = ""
        guard !textToInsert.isEmpty else { return }

        if let customInsert = onInsertText {
            customInsert(textToInsert)
            return
        }

        let pb = NSPasteboard.general
        let savedClipboard = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(textToInsert, forType: .string)

        // Post Cmd + V
        if let src = CGEventSource(stateID: .combinedSessionState),
           let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true),
           let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false) {
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cghidEventTap)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                up.post(tap: .cghidEventTap)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if let old = savedClipboard {
                pb.clearContents()
                pb.setString(old, forType: .string)
            }
        }
    }
}

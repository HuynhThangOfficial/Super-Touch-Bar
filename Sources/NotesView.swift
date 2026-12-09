import Cocoa

final class NotesView: NSView {
    private let micCap = NSView()
    private let micIconView = NSImageView()
    private let micTimerLabel = NSTextField(labelWithString: "")
    private let micBtn = NSButton()
    private var micWidthConstraint: NSLayoutConstraint!
    private let voiceDictation = VoiceDictationController()

    private let displayLabel = NSTextField(labelWithString: "|")
    private let statusLabel = NSTextField(labelWithString: "")

    private var buffer: String = ""
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var cursorTimer: Timer?
    private var showCursor = true
    private var isActive = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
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

        displayLabel.font = NSFont.systemFont(ofSize: 15.0, weight: .medium)
        displayLabel.textColor = .white
        displayLabel.lineBreakMode = .byTruncatingHead
        displayLabel.maximumNumberOfLines = 1
        displayLabel.usesSingleLineMode = true
        displayLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        statusLabel.textColor = NSColor.systemGreen
        statusLabel.alignment = .right
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        micCap.wantsLayer = true
        micCap.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        micCap.layer?.cornerRadius = 6
        micCap.layer?.borderWidth = 0.8
        micCap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        micCap.translatesAutoresizingMaskIntoConstraints = false

        if let micImg = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Dictate") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            micIconView.image = micImg.withSymbolConfiguration(cfg) ?? micImg
        }
        micIconView.contentTintColor = .white
        micIconView.translatesAutoresizingMaskIntoConstraints = false
        micCap.addSubview(micIconView)

        micTimerLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        micTimerLabel.textColor = .white
        micTimerLabel.isHidden = true
        micTimerLabel.translatesAutoresizingMaskIntoConstraints = false
        micCap.addSubview(micTimerLabel)

        micBtn.title = ""
        micBtn.isBordered = false
        micBtn.target = self
        micBtn.action = #selector(micBtnTapped)
        micBtn.translatesAutoresizingMaskIntoConstraints = false
        micCap.addSubview(micBtn)

        voiceDictation.onStateChanged = { [weak self] isRecording, elapsed in
            self?.updateMicButtonUI(isRecording: isRecording, elapsed: elapsed)
        }
        voiceDictation.onInsertText = { [weak self] text in
            guard let self = self else { return }
            if !self.buffer.isEmpty && !self.buffer.hasSuffix(" ") {
                self.buffer.append(" ")
            }
            self.buffer.append(text)
            self.refreshDisplayText()
        }

        addSubview(micCap)
        addSubview(displayLabel)
        addSubview(statusLabel)

        micWidthConstraint = micCap.widthAnchor.constraint(equalToConstant: 30)

        NSLayoutConstraint.activate([
            micCap.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            micCap.centerYAnchor.constraint(equalTo: centerYAnchor),
            micWidthConstraint,
            micCap.heightAnchor.constraint(equalToConstant: 30),

            micIconView.centerXAnchor.constraint(equalTo: micCap.centerXAnchor),
            micIconView.centerYAnchor.constraint(equalTo: micCap.centerYAnchor),

            micTimerLabel.centerXAnchor.constraint(equalTo: micCap.centerXAnchor),
            micTimerLabel.centerYAnchor.constraint(equalTo: micCap.centerYAnchor),

            micBtn.leadingAnchor.constraint(equalTo: micCap.leadingAnchor),
            micBtn.trailingAnchor.constraint(equalTo: micCap.trailingAnchor),
            micBtn.topAnchor.constraint(equalTo: micCap.topAnchor),
            micBtn.bottomAnchor.constraint(equalTo: micCap.bottomAnchor),

            displayLabel.leadingAnchor.constraint(equalTo: micCap.trailingAnchor, constant: 8),
            displayLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusLabel.leadingAnchor, constant: -10),
            displayLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @objc private func micBtnTapped() {
        voiceDictation.toggleRecording()
    }

    private func updateMicButtonUI(isRecording: Bool, elapsed: Int) {
        if isRecording {
            let mins = elapsed / 60
            let secs = elapsed % 60
            micTimerLabel.stringValue = String(format: "%d:%02d", mins, secs)
            micTimerLabel.isHidden = false
            micIconView.isHidden = true
            micCap.layer?.backgroundColor = NSColor(calibratedRed: 0.90, green: 0.20, blue: 0.20, alpha: 0.55).cgColor
            micCap.layer?.borderColor = NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.40, alpha: 0.70).cgColor
            micWidthConstraint.constant = 46
        } else {
            micTimerLabel.isHidden = true
            micIconView.isHidden = false
            if let micImg = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Dictate") {
                let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
                micIconView.image = micImg.withSymbolConfiguration(cfg) ?? micImg
            }
            micCap.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
            micCap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
            micWidthConstraint.constant = 30
        }
    }

    func startActive() {
        isActive = true
        buffer = ""
        refreshDisplayText()

        if !startEventTap() {
            statusLabel.stringValue = ""
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        } else {
            statusLabel.stringValue = ""
        }

        cursorTimer?.invalidate()
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.showCursor.toggle()
            self.refreshDisplayText()
        }
    }

    func stopActive() {
        isActive = false
        voiceDictation.cancelRecording()
        cursorTimer?.invalidate()
        cursorTimer = nil
        stopEventTap()
    }

    // MARK: - CGEventTap (Swallows keystrokes so MacBook text fields don't receive them)

    private func startEventTap() -> Bool {
        stopEventTap()
        let mask = (1 << CGEventType.keyDown.rawValue)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard type == .keyDown, let refcon = refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let notesView = Unmanaged<NotesView>.fromOpaque(refcon).takeUnretainedValue()
                guard notesView.isActive else {
                    return Unmanaged.passUnretained(event)
                }
                let flags = event.flags
                if flags.contains(.maskCommand) || flags.contains(.maskControl) {
                    return Unmanaged.passUnretained(event)
                }
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                var chars = [UniChar](repeating: 0, count: 4)
                var len: Int = 0
                event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &len, unicodeString: &chars)
                let str = len > 0 ? String(utf16CodeUnits: chars, count: len) : ""

                DispatchQueue.main.async {
                    notesView.handleInterceptedKey(keyCode: keyCode, chars: str)
                }
                // Swallow event so it does NOT type into the MacBook's active app
                return nil
            },
            userInfo: selfPtr
        ) else {
            return false
        }

        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.eventTap = tap
        self.runLoopSource = src
        return true
    }

    private func stopEventTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            runLoopSource = nil
        }
    }

    private func handleInterceptedKey(keyCode: Int64, chars: String) {
        switch keyCode {
        case 36, 76: // Return / Enter
            let noteText = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !noteText.isEmpty {
                saveNoteToAppleNotes(noteText)
            }
            buffer = ""
        case 51: // Backspace
            if !buffer.isEmpty {
                buffer.removeLast()
            }
        case 53: // Escape
            buffer = ""
        default:
            for ch in chars where !ch.isNewline && ch != "\u{7F}" {
                applyTelexCharacter(ch)
            }
        }
        refreshDisplayText()
    }

    // MARK: - Built-in Vietnamese Telex Composer

    private func applyTelexCharacter(_ ch: Character) {
        guard let last = buffer.last else {
            buffer.append(ch)
            return
        }
        let lower = Character(String(ch).lowercased())

        // 1. Double-letter vowels & dd -> đ
        let pairs: [String: Character] = [
            "aa": "â", "AA": "Â", "Aa": "Â",
            "aw": "ă", "AW": "Ă", "Aw": "Ă",
            "ee": "ê", "EE": "Ê", "Ee": "Ê",
            "oo": "ô", "OO": "Ô", "Oo": "Ô",
            "ow": "ơ", "OW": "Ơ", "Ow": "Ơ",
            "uw": "ư", "UW": "Ư", "Uw": "Ư",
            "dd": "đ", "DD": "Đ", "Dd": "Đ"
        ]
        let key = "\(last)\(ch)"
        if let mapped = pairs[key] {
            buffer.removeLast()
            buffer.append(mapped)
            return
        }

        // 1b. 'w' horn/breve anywhere in current word (e.g. nhung + w -> nhưng, sụ + w -> sự)
        if lower == "w" {
            let wMap: [Character: Character] = [
                "u": "ư", "U": "Ư", "ú": "ứ", "Ú": "Ứ", "ù": "ừ", "Ù": "Ừ", "ủ": "ử", "Ủ": "Ử", "ũ": "ữ", "Ũ": "Ữ", "ụ": "ự", "Ụ": "Ự",
                "o": "ơ", "O": "Ơ", "ó": "ớ", "Ó": "Ớ", "ò": "ờ", "Ò": "Ờ", "ỏ": "ở", "Ỏ": "Ở", "õ": "ỡ", "Õ": "Ỡ", "ọ": "ợ", "Ọ": "Ợ",
                "a": "ă", "A": "Ă", "á": "ắ", "Á": "Ắ", "à": "ằ", "À": "Ằ", "ả": "ẳ", "Ả": "Ẳ", "ã": "ẵ", "Ã": "Ẵ", "ạ": "ặ", "Ạ": "Ặ"
            ]
            var idx = buffer.endIndex
            while idx > buffer.startIndex {
                idx = buffer.index(before: idx)
                let c = buffer[idx]
                if c.isWhitespace { break }
                if let rep = wMap[c] {
                    buffer.replaceSubrange(idx...idx, with: [rep])
                    return
                }
            }
        }

        // 2. Tone marks: s (sắc), f (huyền), r (hỏi), x (ngã), j (nặng)
        let toneIdx: Int?
        switch lower {
        case "s": toneIdx = 0
        case "f": toneIdx = 1
        case "r": toneIdx = 2
        case "x": toneIdx = 3
        case "j": toneIdx = 4
        default: toneIdx = nil
        }

        if let tIdx = toneIdx, applyToneToLastVowel(toneIndex: tIdx) {
            return
        }

        buffer.append(ch)
    }

    private func applyToneToLastVowel(toneIndex: Int) -> Bool {
        let toneTable: [Character: [Character]] = [
            "a": ["á", "à", "ả", "ã", "ạ"], "A": ["Á", "À", "Ả", "Ã", "Ạ"],
            "ă": ["ắ", "ằ", "ẳ", "ẵ", "ặ"], "Ă": ["Ắ", "Ằ", "Ẳ", "Ẵ", "Ặ"],
            "â": ["ấ", "ầ", "ẩ", "ẫ", "ậ"], "Â": ["Ấ", "Ầ", "Ẩ", "Ẫ", "Ậ"],
            "e": ["é", "è", "ẻ", "ẽ", "ẹ"], "E": ["É", "È", "Ẻ", "Ẽ", "Ẹ"],
            "ê": ["ế", "ề", "ể", "ễ", "ệ"], "Ê": ["Ế", "Ề", "Ể", "Ễ", "Ệ"],
            "i": ["í", "ì", "ỉ", "ĩ", "ị"], "I": ["Í", "Ì", "Ỉ", "Ĩ", "Ị"],
            "o": ["ó", "ò", "ỏ", "õ", "ọ"], "O": ["Ó", "Ò", "Ỏ", "Õ", "Ọ"],
            "ô": ["ố", "ồ", "ổ", "ỗ", "ộ"], "Ô": ["Ố", "Ồ", "Ổ", "Ỗ", "Ộ"],
            "ơ": ["ớ", "ờ", "ở", "ỡ", "ợ"], "Ơ": ["Ớ", "Ờ", "Ở", "Ỡ", "Ợ"],
            "u": ["ú", "ù", "ủ", "ũ", "ụ"], "U": ["Ú", "Ù", "Ủ", "Ũ", "Ụ"],
            "ư": ["ứ", "ừ", "ử", "ữ", "ự"], "Ư": ["Ứ", "Ừ", "Ử", "Ữ", "Ự"],
            "y": ["ý", "ỳ", "ỷ", "ỹ", "ỵ"], "Y": ["Ý", "Ỳ", "Ỷ", "Ỹ", "Ỵ"]
        ]

        // Prefer accented/modified vowels (ê, ô, ơ, â, ă, ư) in current word first (e.g. nhieu + f -> nhiều)
        let priorityVowels: Set<Character> = ["ê", "Ê", "ô", "Ô", "ơ", "Ơ", "â", "Â", "ă", "Ă", "ư", "Ư"]
        // Collect vowel indices in current word (stop at space)
        var vowelIndices: [String.Index] = []
        var hasTrailingConsonant = false
        var idx = buffer.endIndex
        while idx > buffer.startIndex {
            idx = buffer.index(before: idx)
            let c = buffer[idx]
            if c == " " { break }
            if priorityVowels.contains(c), let variants = toneTable[c] {
                buffer.replaceSubrange(idx...idx, with: String(variants[toneIndex]))
                return true
            }
            if toneTable[c] != nil {
                vowelIndices.append(idx)
            } else if vowelIndices.isEmpty {
                hasTrailingConsonant = true
            }
        }
        if !vowelIndices.isEmpty {
            // If word ends in a 2-vowel cluster (e.g. may + f -> mày), tone goes on first vowel of the cluster
            let targetIdx = (!hasTrailingConsonant && vowelIndices.count >= 2) ? vowelIndices[1] : vowelIndices[0]
            let c = buffer[targetIdx]
            if let variants = toneTable[c] {
                buffer.replaceSubrange(targetIdx...targetIdx, with: String(variants[toneIndex]))
                return true
            }
        }
        return false
    }

    private func refreshDisplayText() {
        let pStyle = NSMutableParagraphStyle()
        pStyle.lineBreakMode = .byTruncatingHead
        let attr = NSMutableAttributedString(string: buffer, attributes: [
            .font: displayLabel.font ?? NSFont.systemFont(ofSize: 15.0, weight: .medium),
            .foregroundColor: NSColor.white,
            .paragraphStyle: pStyle
        ])
        let cursorAttr = NSAttributedString(string: "|", attributes: [
            .font: displayLabel.font ?? NSFont.systemFont(ofSize: 15.0, weight: .medium),
            .foregroundColor: showCursor ? NSColor.white : NSColor.clear,
            .paragraphStyle: pStyle
        ])
        attr.append(cursorAttr)
        displayLabel.attributedStringValue = attr
    }

    // MARK: - Background AppleScript Save (No Notes Window Activation)

    private func saveNoteToAppleNotes(_ content: String) {
        statusLabel.stringValue = "⏳"
        statusLabel.textColor = .systemCyan

        let line = content

        let escaped = line
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        let scriptSource = """
        tell application "Notes"
            set targetName to "Super Touch Bar Notes"
            set newLine to "<br>" & "\(escaped)"
            try
                set targetNote to first note of default account whose name is targetName and container is not (folder "Recently Deleted" of default account)
                set body of targetNote to (body of targetNote) & newLine
            on error
                make new note with properties {body:"<h1>Super Touch Bar Notes</h1>" & newLine}
            end try
        end tell
        """

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var error: NSDictionary?
            let script = NSAppleScript(source: scriptSource)
            script?.executeAndReturnError(&error)
            DispatchQueue.main.async {
                if error == nil {
                    HubSettings.shared.triggerHaptic(.alignment)
                    self?.statusLabel.stringValue = "✓"
                    self?.statusLabel.textColor = .systemGreen
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if self?.isActive == true && self?.statusLabel.stringValue == "✓ Đã lưu" {
                            self?.statusLabel.stringValue = "✓"
                        }
                    }
                } else {
                    self?.statusLabel.stringValue = "⚠️ Automation Notes"
                    self?.statusLabel.textColor = .systemOrange
                }
            }
        }
    }
}

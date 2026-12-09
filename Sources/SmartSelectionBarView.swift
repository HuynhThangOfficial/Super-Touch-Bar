import Cocoa
import ApplicationServices
import CoreServices

private final class KeyableLookupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class SmartSelectionBarView: NSView {
    var onClose: (() -> Void)?

    private var selectedText: String = ""
    private var currentDictWord: String? = nil
    private var lastSelectionCGPoint: CGPoint? = nil
    private var lookupHostPanel: NSPanel? = nil

    private let stack = NSStackView()
    private let copyBtn = NSButton()
    private let dictBox = NSView()
    private let dictIconView = NSImageView()
    private let dictLabel = NSTextField(labelWithString: "")
    private let statsBox = NSView()
    private var showWordCount = false
    private var lastWordCount = 0
    private var lastCharCount = 0
    private let statsLabel = NSTextField(labelWithString: "")
    private let searchBtn = NSButton()
    private let caseBtn = NSButton()
    private let noteBtn = NSButton()
    private let closeBtn = NSButton()

    private var isUppercaseNext = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 6
        layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        layer?.masksToBounds = true
        layer?.cornerRadius = 6

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.heightAnchor.constraint(equalToConstant: 30)
        ])

        let makeMiniAppBox: (NSButton, String, Selector) -> NSView = { btn, symbol, action in
            let box = NSView()
            box.wantsLayer = true
            box.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
            box.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
            box.layer?.borderWidth = 0.8
            box.layer?.cornerRadius = 6
            box.layer?.masksToBounds = true
            box.translatesAutoresizingMaskIntoConstraints = false
            box.widthAnchor.constraint(equalToConstant: 30).isActive = true
            box.heightAnchor.constraint(equalToConstant: 30).isActive = true

            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
                let iv = NSImageView(image: img.withSymbolConfiguration(cfg) ?? img)
                iv.contentTintColor = .white
                iv.translatesAutoresizingMaskIntoConstraints = false
                box.addSubview(iv)
                NSLayoutConstraint.activate([
                    iv.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                    iv.centerYAnchor.constraint(equalTo: box.centerYAnchor)
                ])
            }

            btn.title = ""
            btn.isBordered = false
            btn.isTransparent = true
            btn.target = self
            btn.action = action
            btn.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(btn)
            NSLayoutConstraint.activate([
                btn.leadingAnchor.constraint(equalTo: box.leadingAnchor),
                btn.trailingAnchor.constraint(equalTo: box.trailingAnchor),
                btn.topAnchor.constraint(equalTo: box.topAnchor),
                btn.bottomAnchor.constraint(equalTo: box.bottomAnchor)
            ])
            return box
        }

        let copyBox = makeMiniAppBox(copyBtn, "doc.on.doc", #selector(copyTapped))
        let searchBox = makeMiniAppBox(searchBtn, "magnifyingglass", #selector(searchTapped))
        let caseBox = makeMiniAppBox(caseBtn, "textformat", #selector(caseTapped))
        let noteBox = makeMiniAppBox(noteBtn, "note.text.badge.plus", #selector(addToNotesTapped))
        let closeBox = makeMiniAppBox(closeBtn, "xmark", #selector(closeTapped))

        dictBox.wantsLayer = true
        dictBox.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        dictBox.layer?.cornerRadius = 6
        dictBox.layer?.borderWidth = 0.8
        dictBox.layer?.borderColor = NSColor.systemCyan.withAlphaComponent(0.45).cgColor
        dictBox.isHidden = true
        dictBox.setContentHuggingPriority(.defaultLow, for: .horizontal)
        dictBox.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        dictBox.translatesAutoresizingMaskIntoConstraints = false
        dictBox.heightAnchor.constraint(equalToConstant: 30).isActive = true

        if let bookImg = NSImage(systemSymbolName: "book.fill", accessibilityDescription: "Từ điển") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            dictIconView.image = bookImg.withSymbolConfiguration(cfg) ?? bookImg
            dictIconView.contentTintColor = .systemCyan
        }
        dictIconView.translatesAutoresizingMaskIntoConstraints = false
        dictBox.addSubview(dictIconView)

        dictLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        dictLabel.textColor = .white
        dictLabel.lineBreakMode = .byTruncatingTail
        dictLabel.translatesAutoresizingMaskIntoConstraints = false
        dictBox.addSubview(dictLabel)
        NSLayoutConstraint.activate([
            dictIconView.leadingAnchor.constraint(equalTo: dictBox.leadingAnchor, constant: 7),
            dictIconView.centerYAnchor.constraint(equalTo: dictBox.centerYAnchor),
            dictIconView.widthAnchor.constraint(equalToConstant: 14),
            dictIconView.heightAnchor.constraint(equalToConstant: 14),

            dictLabel.leadingAnchor.constraint(equalTo: dictIconView.trailingAnchor, constant: 5),
            dictLabel.trailingAnchor.constraint(equalTo: dictBox.trailingAnchor, constant: -7),
            dictLabel.centerYAnchor.constraint(equalTo: dictBox.centerYAnchor)
        ])

        statsBox.wantsLayer = true
        statsBox.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        statsBox.layer?.cornerRadius = 6
        statsBox.layer?.borderWidth = 0.8
        statsBox.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        statsBox.isHidden = true
        statsBox.setContentHuggingPriority(.required, for: .horizontal)
        statsBox.setContentCompressionResistancePriority(.required, for: .horizontal)
        statsBox.translatesAutoresizingMaskIntoConstraints = false
        statsBox.heightAnchor.constraint(equalToConstant: 30).isActive = true

        statsLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        statsLabel.textColor = NSColor(calibratedWhite: 0.90, alpha: 1.0)
        statsLabel.setContentHuggingPriority(.required, for: .horizontal)
        statsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statsLabel.translatesAutoresizingMaskIntoConstraints = false
        statsBox.addSubview(statsLabel)
        let statsTap = NSClickGestureRecognizer(target: self, action: #selector(toggleStatsMode))
        statsBox.addGestureRecognizer(statsTap)
        NSLayoutConstraint.activate([
            statsLabel.leadingAnchor.constraint(equalTo: statsBox.leadingAnchor, constant: 8),
            statsLabel.trailingAnchor.constraint(equalTo: statsBox.trailingAnchor, constant: -8),
            statsLabel.centerYAnchor.constraint(equalTo: statsBox.centerYAnchor)
        ])

        let dictTap = NSClickGestureRecognizer(target: self, action: #selector(dictTapped))
        dictTap.allowedTouchTypes = [.direct]
        dictBox.addGestureRecognizer(dictTap)

        stack.addArrangedSubview(copyBox)
        stack.addArrangedSubview(statsBox)
        stack.addArrangedSubview(dictBox)
        stack.addArrangedSubview(searchBox)
        stack.addArrangedSubview(caseBox)
        stack.addArrangedSubview(noteBox)
    }

    private func configureActionButton(_ btn: NSButton, symbol: String?, title: String?, action: Selector) {
        btn.setButtonType(.momentaryChange)
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        btn.layer?.cornerRadius = 6
        btn.layer?.borderWidth = 0.8
        btn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        btn.layer?.masksToBounds = true
        btn.contentTintColor = .white
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 30).isActive = true

        if let sym = symbol, let img = NSImage(systemSymbolName: sym, accessibilityDescription: title) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            btn.image = img.withSymbolConfiguration(cfg) ?? img
            btn.imageScaling = .scaleNone
            if let t = title {
                btn.title = " \(t)"
                btn.imagePosition = .imageLeft
                btn.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                btn.widthAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
            } else {
                btn.title = ""
                btn.imagePosition = .imageOnly
                btn.widthAnchor.constraint(equalToConstant: 30).isActive = true
            }
        } else if let t = title {
            btn.title = t
            btn.font = NSFont.systemFont(ofSize: 11.5, weight: .bold)
            btn.widthAnchor.constraint(equalToConstant: 34).isActive = true
        }
    }

    func updateSelection(_ text: String, screenPoint: CGPoint? = nil) {
        selectedText = text
        if let pt = screenPoint { lastSelectionCGPoint = pt }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Accurate word & character counter (default C, tap to toggle W)
        if !text.isEmpty {
            var wordCount = 0
            text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { _, _, _, _ in
                wordCount += 1
            }
            lastWordCount = wordCount
            lastCharCount = text.count
            showWordCount = false
            statsLabel.stringValue = "\(lastCharCount) C"
            statsBox.isHidden = false
        } else {
            statsBox.isHidden = true
        }

        if trimmed.count > 0 && trimmed.count <= 40 && !trimmed.contains("://"),
           let cfDef = DCSCopyTextDefinition(nil, trimmed as CFString, CFRangeMake(0, trimmed.utf16.count))?.takeRetainedValue() {
            let raw = (cfDef as String).replacingOccurrences(of: "\n", with: " ")
            let compact = raw.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
            if !compact.isEmpty {
                currentDictWord = trimmed
                dictLabel.stringValue = compact
                dictBox.isHidden = false
                return
            }
        }
        currentDictWord = nil
        dictBox.isHidden = true
    }

    private func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        guard let src = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) {
            up.post(tap: .cghidEventTap)
        }
    }

    @objc private func copyTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        postKey(8, flags: .maskCommand) // Cmd+C
        let iv = copyBtn.superview?.subviews.compactMap({ $0 as? NSImageView }).first
        if let checkImg = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .bold)
            let styled = checkImg.withSymbolConfiguration(cfg) ?? checkImg
            iv?.image = styled
            iv?.contentTintColor = .systemGreen
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if let docImg = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy") {
                let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
                let styled = docImg.withSymbolConfiguration(cfg) ?? docImg
                iv?.image = styled
                iv?.contentTintColor = .white
            }
        }
    }

    private func isSystemLookUpVisible() -> Bool {
        guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            return false
        }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
        let myPID = ProcessInfo.processInfo.processIdentifier
        for info in list {
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            if layer <= 0 { continue }
            let pid = info[kCGWindowOwnerPID as String] as? pid_t ?? -1
            if let bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
               bid == "com.apple.LookupViewService" {
                return true
            }
            let owner = (info[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            if owner.contains("lookup") || owner.contains("tra cứu") {
                return true
            }
            // Detect Look Up popover window hosted by frontmost app or our app (typical size ~300-460 x 220-520)
            if (pid == frontPID || pid == myPID) && (layer >= 3) {
                if let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                   let w = boundsDict["Width"] as? CGFloat,
                   let h = boundsDict["Height"] as? CGFloat,
                   w >= 280 && w <= 480 && h >= 200 && h <= 560 {
                    return true
                }
            }
        }
        return false
    }

    @objc private func dictTapped() {
        guard let word = currentDictWord, !word.isEmpty else { return }
        if isSystemLookUpVisible() {
            return
        }
        HubSettings.shared.triggerHaptic(.alignment)

        let attr = NSAttributedString(
            string: word,
            attributes: [.font: NSFont.systemFont(ofSize: 14)]
        )
        let wordSize = attr.size()
        let w = max(24, ceil(wordSize.width) + 6)
        let h = max(20, ceil(wordSize.height) + 4)

        let mouse = NSEvent.mouseLocation
        let panel = KeyableLookupPanel(
            contentRect: NSRect(x: mouse.x - w * 0.5, y: mouse.y - h * 0.5, width: w, height: h),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        let hostView = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        panel.contentView = hostView
        lookupHostPanel?.orderOut(nil)
        lookupHostPanel = panel

        panel.makeKeyAndOrderFront(nil)

        hostView.showDefinition(
            for: attr,
            range: NSRange(location: 0, length: attr.length),
            options: [.presentationType: NSView.DefinitionPresentationType.overlay],
            baselineOriginProvider: { _ in NSPoint(x: 3, y: 4) }
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            DistributedNotificationCenter.default().post(
                name: Notification.Name("com.supertouchbar.reopen"),
                object: nil
            )
        }
    }

    @objc private func searchTapped() {
        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://www.google.com/search?q=\(encoded)") else { return }
        HubSettings.shared.triggerHaptic(.alignment)
        NSWorkspace.shared.open(url)
    }

    @objc private func toggleStatsMode() {
        HubSettings.shared.triggerHaptic(.alignment)
        showWordCount.toggle()
        statsLabel.stringValue = showWordCount ? "\(lastWordCount) W" : "\(lastCharCount) C"
    }

    @objc private func caseTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        let converted = isUppercaseNext ? selectedText.uppercased() : selectedText.lowercased()
        isUppercaseNext.toggle()
        selectedText = converted
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(converted, forType: .string)
        postKey(9, flags: .maskCommand) // Cmd+V
        let count = converted.count
        if count > 0 && count <= 100 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
                for _ in 0..<count {
                    self?.postKey(123, flags: .maskShift) // Shift+Left
                }
            }
        }
    }

    @objc private func addToNotesTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        let text = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "<br>")
        let source = """
        tell application "Notes"
            make new note with properties {body:"<h1>Super Touch Bar Notes</h1><br>\(escaped)"}
        end tell
        """
        DispatchQueue.global(qos: .userInitiated).async {
            var err: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&err)
        }
    }

    @objc private func closeTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        onClose?()
    }
}

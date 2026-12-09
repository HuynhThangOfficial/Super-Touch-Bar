import Cocoa
import AVFoundation
import PDFKit
import UniformTypeIdentifiers

// MARK: - EbookReaderView (Event-Driven 0% CPU Touch Bar Ebook Reader)

final class EbookReaderView: NSView, AVSpeechSynthesizerDelegate {
    var onTTSStateChanged: ((Bool) -> Void)?

    private let openBtn = NSButton()
    private var openBtnWidthConstraint: NSLayoutConstraint!
    private let progressLabel = NSTextField(labelWithString: "")
    private let textContainer = NSView()
    private let leftChevron = NSTextField(labelWithString: "‹")
    private let rightChevron = NSTextField(labelWithString: "›")
    private let lineLabel = NSTextField(labelWithString: "Chọn sách (.epub, .pdf, .txt, .md) để bắt đầu đọc")

    private var rawBookText: String = ""
    private var lastWrappedWidth: CGFloat = 0
    private var lines: [String] = []
    private var currentIndex: Int = 0
    private var currentBookKey: String = ""
    private var touchStartX: CGFloat? = nil

    private var isTTSEnabled = false
    private var isAutoReadEnabled = false
    private var autoReadTimer: Timer?
    private weak var currentUtterance: AVSpeechUtterance?
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let s = AVSpeechSynthesizer()
        s.delegate = self
        return s
    }()
    private var sleepObserver: Any?

    private let progressPrefix = "AppleTouchBarHub.EbookProgress."
    private let lastBookPathKey = "AppleTouchBarHub.EbookLastPath"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        restoreLastBookIfAvailable()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.68).cgColor
        layer?.cornerRadius = 6
        allowedTouchTypes = [.direct]
        wantsRestingTouches = false

        configureEmptyOpenButton()

        progressLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        progressLabel.textColor = NSColor(calibratedRed: 0.96, green: 0.90, blue: 0.78, alpha: 0.85)
        progressLabel.alignment = .right
        progressLabel.setContentHuggingPriority(.required, for: .horizontal)
        progressLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        progressLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progressLabel)

        textContainer.wantsLayer = true
        textContainer.layer?.backgroundColor = NSColor.clear.cgColor
        textContainer.allowedTouchTypes = [.direct]
        textContainer.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        textContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textContainer)

        lineLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        lineLabel.textColor = NSColor(calibratedRed: 245.0 / 255.0, green: 230.0 / 255.0, blue: 200.0 / 255.0, alpha: 1.0) // #F5E6C8
        lineLabel.lineBreakMode = .byClipping
        lineLabel.maximumNumberOfLines = 1
        lineLabel.alignment = .left
        lineLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        lineLabel.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        lineLabel.translatesAutoresizingMaskIntoConstraints = false
        textContainer.addSubview(lineLabel)

        for chev in [leftChevron, rightChevron] {
            chev.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
            chev.textColor = NSColor(calibratedRed: 0.96, green: 0.90, blue: 0.78, alpha: 0.55)
            chev.alignment = .center
            chev.setContentHuggingPriority(.required, for: .horizontal)
            chev.setContentCompressionResistancePriority(.required, for: .horizontal)
            chev.translatesAutoresizingMaskIntoConstraints = false
            textContainer.addSubview(chev)
        }
        rightChevron.wantsLayer = true
        rightChevron.layer?.cornerRadius = 4
        rightChevron.layer?.borderWidth = 0.6
        rightChevron.toolTip = "Chạm › để bật/tắt Tự động đọc (Auto-Read)"
        updateAutoReadButtonUI()

        let rightChevTap = NSClickGestureRecognizer(target: self, action: #selector(autoReadTapped))
        rightChevron.addGestureRecognizer(rightChevTap)

        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stopActive()
        }

        addSubview(openBtn)

        openBtnWidthConstraint = openBtn.widthAnchor.constraint(equalToConstant: 84)

        NSLayoutConstraint.activate([
            openBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            openBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            openBtnWidthConstraint,
            openBtn.heightAnchor.constraint(equalToConstant: 26),

            progressLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            progressLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            textContainer.leadingAnchor.constraint(equalTo: openBtn.trailingAnchor, constant: 6),
            textContainer.trailingAnchor.constraint(equalTo: progressLabel.leadingAnchor, constant: -4),
            textContainer.topAnchor.constraint(equalTo: topAnchor),
            textContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            leftChevron.leadingAnchor.constraint(equalTo: textContainer.leadingAnchor, constant: 2),
            leftChevron.centerYAnchor.constraint(equalTo: textContainer.centerYAnchor),

            rightChevron.trailingAnchor.constraint(equalTo: textContainer.trailingAnchor, constant: -2),
            rightChevron.centerYAnchor.constraint(equalTo: textContainer.centerYAnchor),
            rightChevron.widthAnchor.constraint(equalToConstant: 14),

            lineLabel.leadingAnchor.constraint(equalTo: leftChevron.trailingAnchor, constant: 4),
            lineLabel.trailingAnchor.constraint(equalTo: rightChevron.leadingAnchor, constant: -4),
            lineLabel.centerYAnchor.constraint(equalTo: textContainer.centerYAnchor)
        ])
    }

    deinit {
        if let obs = sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        stopActive()
    }

    override func layout() {
        super.layout()
        let avail = max(160, textContainer.bounds.width - 36)
        if !rawBookText.isEmpty && abs(avail - lastWrappedWidth) > 12 {
            let oldCount = max(1, lines.count)
            let ratio = Double(currentIndex) / Double(oldCount)
            lastWrappedWidth = avail
            let textCopy = rawBookText
            let fontCopy = lineLabel.font ?? NSFont.systemFont(ofSize: 13.5, weight: .medium)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let wrapped = Self.wrapTextIntoLines(textCopy, maxPixelWidth: avail, font: fontCopy)
                DispatchQueue.main.async {
                    guard let self = self, self.lastWrappedWidth == avail else { return }
                    self.lines = wrapped
                    if !self.lines.isEmpty {
                        self.currentIndex = max(0, min(Int(round(ratio * Double(self.lines.count))), self.lines.count - 1))
                        self.renderCurrentLine()
                    }
                }
            }
        }
    }

    private func configureEmptyOpenButton() {
        openBtn.setButtonType(.momentaryChange)
        openBtn.isBordered = false
        openBtn.wantsLayer = true
        openBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        openBtn.layer?.cornerRadius = 6
        openBtn.layer?.borderWidth = 0.8
        openBtn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        openBtn.layer?.masksToBounds = true
        if let img = NSImage(systemSymbolName: "book.fill", accessibilityDescription: "Mở sách") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            openBtn.image = img.withSymbolConfiguration(cfg) ?? img
        }
        openBtn.title = " Mở sách"
        openBtn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        openBtn.imagePosition = .imageLeading
        openBtn.contentTintColor = .white
        openBtn.toolTip = "Mở sách (.epub, .pdf, .txt, .md)"
        openBtn.target = self
        openBtn.action = #selector(openBookTapped)
        openBtn.translatesAutoresizingMaskIntoConstraints = false
    }

    private func applyCoverThumbnail(_ image: NSImage, title: String) {
        openBtn.title = ""
        openBtn.image = image
        openBtn.imagePosition = .imageOnly
        openBtn.imageScaling = .scaleProportionallyUpOrDown
        openBtn.contentTintColor = nil
        openBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1.0).cgColor
        openBtn.layer?.cornerRadius = 4
        openBtn.layer?.borderWidth = 0.5
        openBtn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.32).cgColor
        openBtn.layer?.masksToBounds = true
        openBtn.toolTip = "\(title) — Chạm để đổi sách"
        openBtnWidthConstraint.constant = 20
    }

    @objc private func openBookTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        let prevApp = NSWorkspace.shared.frontmostApplication
        let panel = NSOpenPanel()
        panel.title = "Chọn sách hoặc tài liệu để đọc trên Touch Bar"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.pdf, .plainText]
        if let epub = UTType(filenameExtension: "epub") { types.append(epub) }
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        panel.allowedContentTypes = types

        NSApp.activate(ignoringOtherApps: true)
        let resp = panel.runModal()
        if let prev = prevApp, prev.bundleIdentifier != Bundle.main.bundleIdentifier {
            prev.activate(options: [])
        }
        if resp == .OK, let url = panel.url {
            loadBook(from: url)
        }
        TouchBarController.shared?.presentFullScreenTouchBar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            TouchBarController.shared?.presentFullScreenTouchBar()
        }
    }

    private func restoreLastBookIfAvailable() {
        guard let path = UserDefaults.standard.string(forKey: lastBookPathKey),
              FileManager.default.fileExists(atPath: path) else { return }
        loadBook(from: URL(fileURLWithPath: path))
    }

    private func loadBook(from url: URL) {
        UserDefaults.standard.set(url.path, forKey: lastBookPathKey)
        let ext = url.pathExtension.lowercased()
        let bookKey = url.lastPathComponent
        let bookTitle = url.deletingPathExtension().lastPathComponent
        lineLabel.stringValue = "Đang tải \(bookKey)..."
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let text: String
            var coverImage: NSImage? = nil
            switch ext {
            case "pdf":
                let pdfDoc = PDFDocument(url: url)
                text = pdfDoc?.string ?? ""
                coverImage = pdfDoc?.page(at: 0)?.thumbnail(of: CGSize(width: 40, height: 52), for: .mediaBox)
            case "epub":
                let res = Self.extractEPUB(url: url)
                text = res.text
                coverImage = res.cover
            default:
                text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            }
            let finalCover = coverImage ?? Self.makeWarmLetterCover(title: bookTitle)
            DispatchQueue.main.async {
                self?.applyCoverThumbnail(finalCover, title: bookTitle)
                self?.loadRawText(text, bookKey: bookKey)
            }
        }
    }

    private func loadRawText(_ raw: String, bookKey: String) {
        currentBookKey = bookKey
        rawBookText = raw
        let avail = textContainer.bounds.width > 80 ? (textContainer.bounds.width - 36) : 540
        lastWrappedWidth = avail
        lines = Self.wrapTextIntoLines(raw, maxPixelWidth: avail, font: lineLabel.font ?? NSFont.systemFont(ofSize: 13.5, weight: .medium))
        if lines.isEmpty {
            lineLabel.stringValue = "Không đọc được nội dung văn bản."
            progressLabel.stringValue = ""
            return
        }
        let saved = UserDefaults.standard.integer(forKey: progressPrefix + bookKey)
        currentIndex = max(0, min(saved, lines.count - 1))
        renderCurrentLine()
    }

    private func renderCurrentLine() {
        guard !lines.isEmpty else { return }
        lineLabel.stringValue = lines[currentIndex]
        let pct = Int(round(Double(currentIndex + 1) / Double(lines.count) * 100.0))
        progressLabel.stringValue = "\(pct)%"
        if !currentBookKey.isEmpty {
            UserDefaults.standard.set(currentIndex, forKey: progressPrefix + currentBookKey)
        }
    }

    private func stepLine(delta: Int, manual: Bool = false) {
        guard !lines.isEmpty else { return }
        if manual && isAutoReadEnabled && (!isTTSEnabled || delta < 0) {
            setAutoReadEnabled(false)
        }
        let next = max(0, min(currentIndex + delta, lines.count - 1))
        guard next != currentIndex else {
            if next == lines.count - 1 && delta > 0 {
                if isAutoReadEnabled { setAutoReadEnabled(false) }
                if isTTSEnabled { setTTSEnabled(false) }
            }
            return
        }
        currentIndex = next
        if manual {
            HubSettings.shared.triggerHaptic(.generic)
        }
        renderCurrentLine()
        if isTTSEnabled {
            speakCurrentLine()
        }
    }

    // MARK: - Auto-Read & Text-to-Speech (TTS)

    func stopActive() {
        setTTSEnabled(false)
        setAutoReadEnabled(false)
    }

    func toggleTTS() {
        HubSettings.shared.triggerHaptic(.alignment)
        if !isTTSEnabled {
            guard !lines.isEmpty else { return }
            setTTSEnabled(true)
            setAutoReadEnabled(true)
            speakCurrentLine()
        } else {
            setTTSEnabled(false)
            if isAutoReadEnabled {
                restartAutoReadTimer()
            }
        }
    }

    @objc private func autoReadTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        guard !lines.isEmpty else { return }
        setAutoReadEnabled(!isAutoReadEnabled)
    }

    private func setTTSEnabled(_ enabled: Bool) {
        isTTSEnabled = enabled
        if !enabled {
            synthesizer.stopSpeaking(at: .immediate)
        }
        onTTSStateChanged?(enabled)
    }

    private func setAutoReadEnabled(_ enabled: Bool) {
        isAutoReadEnabled = enabled
        if enabled {
            if !isTTSEnabled {
                restartAutoReadTimer()
            } else {
                autoReadTimer?.invalidate()
                autoReadTimer = nil
            }
        } else {
            autoReadTimer?.invalidate()
            autoReadTimer = nil
        }
        updateAutoReadButtonUI()
    }

    private func restartAutoReadTimer() {
        autoReadTimer?.invalidate()
        autoReadTimer = Timer.scheduledTimer(withTimeInterval: 5.5, repeats: true) { [weak self] _ in
            guard let self = self, self.isAutoReadEnabled, !self.isTTSEnabled else { return }
            self.stepLine(delta: 1, manual: false)
        }
    }

    private func updateAutoReadButtonUI() {
        if isAutoReadEnabled {
            rightChevron.textColor = .white
            rightChevron.layer?.backgroundColor = NSColor(calibratedWhite: 0.36, alpha: 0.92).cgColor
            rightChevron.layer?.borderColor = NSColor(calibratedWhite: 0.72, alpha: 0.75).cgColor
        } else {
            rightChevron.textColor = NSColor(calibratedRed: 0.96, green: 0.90, blue: 0.78, alpha: 0.55)
            rightChevron.layer?.backgroundColor = NSColor.clear.cgColor
            rightChevron.layer?.borderColor = NSColor.clear.cgColor
        }
    }

    private func speakCurrentLine() {
        guard isTTSEnabled, currentIndex >= 0, currentIndex < lines.count else { return }
        if synthesizer.isSpeaking {
            currentUtterance = nil
            synthesizer.stopSpeaking(at: .immediate)
        }
        let text = lines[currentIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if isAutoReadEnabled { stepLine(delta: 1, manual: false) }
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        let lang = Self.detectLanguageCode(text)
        utterance.voice = AVSpeechSynthesisVoice(language: lang)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        currentUtterance = utterance
        synthesizer.speak(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self,
                  utterance === self.currentUtterance,
                  self.isTTSEnabled,
                  self.isAutoReadEnabled else { return }
            self.stepLine(delta: 1, manual: false)
        }
    }

    private static func detectLanguageCode(_ text: String) -> String {
        let viChars = CharacterSet(charactersIn: "ăâđêôơưĂÂĐÊÔƠƯáàảãạấầẩẫậắằẳẵặéèẻẽẹếềểễệíìỉĩịóòỏõọốồổỗộớờởỡợúùủũụứừửữựýỳỷỹỵÁÀẢÃẠẤẦẨẪẬẮẰẲẴẶÉÈẺẼẸẾỀỂỄỆÍÌỈĨỊÓÒỎÕỌỐỒỔỖỘỚỜỞỠỢÚÙỦŨỤỨỪỬỮỰÝỲỶỸỴ")
        if text.rangeOfCharacter(from: viChars) != nil {
            return "vi-VN"
        }
        return "en-US"
    }

    // Touch & Swipe navigation anywhere to the right of openBtn (excluding rightChevron tap)
    override func touchesBegan(with event: NSEvent) {
        if let t = event.touches(matching: .began, in: self).first {
            let x = t.location(in: self).x
            touchStartX = (x > openBtn.frame.maxX && x < progressLabel.frame.minX) ? x : nil
        }
    }

    override func touchesEnded(with event: NSEvent) {
        guard let startX = touchStartX, let t = event.touches(matching: .ended, in: self).first else {
            touchStartX = nil
            return
        }
        let endX = t.location(in: self).x
        touchStartX = nil
        let dx = endX - startX
        if abs(dx) > 18 {
            // Swipe left -> next, swipe right -> prev
            stepLine(delta: dx < 0 ? 1 : -1, manual: true)
        } else if endX > openBtn.frame.maxX && endX < progressLabel.frame.minX {
            let ptInText = textContainer.convert(NSPoint(x: endX, y: textContainer.bounds.midY), from: self)
            if rightChevron.frame.contains(ptInText) {
                autoReadTapped()
            } else {
                stepLine(delta: ptInText.x < textContainer.bounds.width * 0.35 ? -1 : 1, manual: true)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard pt.x > openBtn.frame.maxX && pt.x < progressLabel.frame.minX else { return }
        let ptInText = textContainer.convert(pt, from: self)
        if rightChevron.frame.contains(ptInText) {
            autoReadTapped()
        } else {
            stepLine(delta: ptInText.x < textContainer.bounds.width * 0.35 ? -1 : 1, manual: true)
        }
    }

    // MARK: - Word-boundary Pixel-Width Line Wrapping

    private static func wrapTextIntoLines(_ raw: String, maxPixelWidth: CGFloat, font: NSFont) -> [String] {
        var result: [String] = []
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let paragraphs = raw.components(separatedBy: .newlines)
        for para in paragraphs {
            let words = para.split(whereSeparator: { $0.isWhitespace })
            guard !words.isEmpty else { continue }
            var current = ""
            for w in words {
                let candidate = current.isEmpty ? String(w) : "\(current) \(w)"
                let wWidth = (candidate as NSString).size(withAttributes: attrs).width
                if current.isEmpty || wWidth <= maxPixelWidth {
                    current = candidate
                } else {
                    result.append(current)
                    current = String(w)
                }
            }
            if !current.isEmpty { result.append(current) }
        }
        return result
    }

    // MARK: - EPUB Extraction (/usr/bin/unzip + content.opf spine order + HTML strip)

    private static func makeWarmLetterCover(title: String) -> NSImage {
        let size = NSSize(width: 40, height: 52)
        let img = NSImage(size: size)
        img.lockFocus()
        let rect = NSRect(origin: .zero, size: size)
        NSColor(calibratedRed: 0.24, green: 0.18, blue: 0.13, alpha: 1.0).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        let ch = String(title.trimmingCharacters(in: .whitespacesAndNewlines).first ?? "S").uppercased()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 22, weight: .bold),
            .foregroundColor: NSColor(calibratedRed: 0.96, green: 0.90, blue: 0.78, alpha: 1.0)
        ]
        let str = NSAttributedString(string: ch, attributes: attrs)
        let strSize = str.size()
        str.draw(at: NSPoint(x: (size.width - strSize.width) / 2, y: (size.height - strSize.height) / 2))
        img.unlockFocus()
        return img
    }

    private static func extractEPUB(url: URL) -> (text: String, cover: NSImage?) {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("stb_epub_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        proc.arguments = ["-qq", "-o", url.path, "-d", tmpDir.path]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()

        // Locate content.opf
        guard let enumerator = FileManager.default.enumerator(at: tmpDir, includingPropertiesForKeys: nil) else { return ("", nil) }
        var opfURL: URL? = nil
        var allXHTML: [URL] = []
        var coverFallbackURL: URL? = nil
        let imgExts: Set<String> = ["jpg", "jpeg", "png", "webp"]
        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            if ext == "opf" { opfURL = fileURL }
            if ext == "xhtml" || ext == "html" || ext == "htm" { allXHTML.append(fileURL) }
            if imgExts.contains(ext), fileURL.lastPathComponent.lowercased().contains("cover") {
                coverFallbackURL = coverFallbackURL ?? fileURL
            }
        }

        var orderedURLs: [URL] = []
        var coverURL: URL? = nil
        if let opf = opfURL, let opfStr = try? String(contentsOf: opf, encoding: .utf8) {
            let opfDir = opf.deletingLastPathComponent()
            var coverMetaId: String? = nil
            if let metaRegex = try? NSRegularExpression(pattern: "<meta[^>]+name=[\"']cover[\"'][^>]*>", options: .caseInsensitive) {
                let ns = opfStr as NSString
                if let m = metaRegex.firstMatch(in: opfStr, range: NSRange(location: 0, length: ns.length)) {
                    coverMetaId = extractAttr("content", from: ns.substring(with: m.range))
                }
            }
            // Map manifest id -> href
            var idToHref: [String: String] = [:]
            if let itemRegex = try? NSRegularExpression(pattern: "<item[^>]+>", options: .caseInsensitive) {
                let ns = opfStr as NSString
                for m in itemRegex.matches(in: opfStr, range: NSRange(location: 0, length: ns.length)) {
                    let tag = ns.substring(with: m.range)
                    if let id = extractAttr("id", from: tag), let href = extractAttr("href", from: tag) {
                        idToHref[id] = href
                        let decodedHref = href.removingPercentEncoding ?? href
                        let candidate = opfDir.appendingPathComponent(decodedHref)
                        if (id == coverMetaId || tag.lowercased().contains("cover-image") || id.lowercased().contains("cover")),
                           imgExts.contains(candidate.pathExtension.lowercased()),
                           FileManager.default.fileExists(atPath: candidate.path) {
                            coverURL = coverURL ?? candidate
                        }
                    }
                }
            }
            if let refRegex = try? NSRegularExpression(pattern: "<itemref[^>]+idref=[\"']([^\"']+)[\"']", options: .caseInsensitive) {
                let ns = opfStr as NSString
                for m in refRegex.matches(in: opfStr, range: NSRange(location: 0, length: ns.length)) {
                    let idref = ns.substring(with: m.range(at: 1))
                    if let href = idToHref[idref] {
                        let decodedHref = href.removingPercentEncoding ?? href
                        let chapterURL = opfDir.appendingPathComponent(decodedHref)
                        if FileManager.default.fileExists(atPath: chapterURL.path) {
                            orderedURLs.append(chapterURL)
                        }
                    }
                }
            }
        }
        if orderedURLs.isEmpty {
            orderedURLs = allXHTML.sorted { $0.path < $1.path }
        }

        var coverImage: NSImage? = nil
        if let finalCoverURL = coverURL ?? coverFallbackURL {
            coverImage = NSImage(contentsOf: finalCoverURL)
        }

        var chunks: [String] = []
        for ch in orderedURLs {
            if let html = try? String(contentsOf: ch, encoding: .utf8) {
                chunks.append(stripHTML(html))
            }
        }
        return (chunks.joined(separator: "\n"), coverImage)
    }

    private static func extractAttr(_ name: String, from tag: String) -> String? {
        let pattern = "\(name)=[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let ns = tag as NSString
        guard let m = regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func stripHTML(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: "<(script|style)[^>]*>[\\s\\S]*?</\\1>", with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "</(p|div|h[1-6]|li|br)>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&mdash;", "—"), ("&ndash;", "–")
        ]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        return s
    }
}

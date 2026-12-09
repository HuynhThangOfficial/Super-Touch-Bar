import Cocoa

extension Notification.Name {
    static let openFileShelfInSmartDock = Notification.Name("AppleTouchBarHub.openFileShelfInSmartDock")
}

// MARK: - FileShelfManager (Auto-Catch Drag + In-Memory URLs, 0% CPU when idle)

final class FileShelfManager {
    static let shared = FileShelfManager()
    private(set) var files: [URL] = []
    var onFilesChanged: (([URL]) -> Void)?

    private var dragTimer: Timer?
    private var lastDragChangeCount: Int = NSPasteboard(name: .drag).changeCount
    private var isScreenAsleep = false

    private init() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.isScreenAsleep = true
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.isScreenAsleep = false
        }
        startDragCatcher()
    }

    func startDragCatcher() {
        dragTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, !self.isScreenAsleep else { return }
            let idle = min(
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved),
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            )
            if idle >= 55.0 { return }

            let dragPB = NSPasteboard(name: .drag)
            if dragPB.changeCount != self.lastDragChangeCount {
                self.lastDragChangeCount = dragPB.changeCount
                if let urls = dragPB.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
                   !urls.isEmpty {
                    var added = false
                    for u in urls where !self.files.contains(u) {
                        self.files.append(u)
                        added = true
                    }
                    if added {
                        HubSettings.shared.triggerHaptic(.alignment)
                        self.onFilesChanged?(self.files)
                        NotificationCenter.default.post(name: .openFileShelfInSmartDock, object: nil)
                    }
                }
            }
        }
        t.tolerance = 0.25
        dragTimer = t
    }

    func addFiles(_ urls: [URL]) {
        var added = false
        for u in urls where !files.contains(u) {
            files.append(u)
            added = true
        }
        if added {
            onFilesChanged?(files)
        }
    }

    func removeFile(_ url: URL) {
        files.removeAll { $0 == url }
        onFilesChanged?(files)
    }

    func clearAll() {
        files.removeAll()
        onFilesChanged?(files)
    }
}

// MARK: - TouchBarFileShelfView (100% On-Touch-Bar File Shelf)

final class TouchBarFileShelfView: NSView {
    var onClose: (() -> Void)?

    private let clipBtn = NSButton()
    private let addBtn = NSButton()
    private let scrollView = NSScrollView()
    private let docView = NSView()
    private let filesStack = NSStackView()
    private var pasteAllCap: NSView!
    private var airdropCap: NSView!
    private let airdropBtn = NSButton()
    private let zipBtn = NSButton()
    private let clearBtn = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        reloadFiles()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        let addCap = makeShelfCap(width: 30, symbol: "plus", text: nil, tip: "Chọn file từ máy", action: #selector(addFromPanel))

        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        docView.translatesAutoresizingMaskIntoConstraints = false
        filesStack.orientation = .horizontal
        filesStack.spacing = 6
        filesStack.alignment = .centerY
        filesStack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(filesStack)
        scrollView.documentView = docView

        let pasteAll = makeShelfCap(width: 30, symbol: "doc.on.clipboard", text: nil, tip: "Dán tất cả file (Cmd+V)", action: #selector(pasteAllTapped))
        pasteAllCap = pasteAll
        let airdrop = makeShelfCap(width: 30, symbol: "paperplane.fill", text: nil, tip: "Gửi qua AirDrop", action: #selector(airdropTapped))
        airdropCap = airdrop

        addSubview(addCap)
        addSubview(pasteAll)
        addSubview(airdrop)

        NSLayoutConstraint.activate([
            addCap.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            addCap.centerYAnchor.constraint(equalTo: centerYAnchor),

            airdrop.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            airdrop.centerYAnchor.constraint(equalTo: centerYAnchor),

            pasteAll.trailingAnchor.constraint(equalTo: airdrop.leadingAnchor, constant: -4),
            pasteAll.centerYAnchor.constraint(equalTo: centerYAnchor),

            scrollView.leadingAnchor.constraint(equalTo: addCap.trailingAnchor, constant: 6),
            scrollView.trailingAnchor.constraint(equalTo: pasteAll.leadingAnchor, constant: -6),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            docView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
            filesStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 2),
            filesStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -2),
            filesStack.centerYAnchor.constraint(equalTo: docView.centerYAnchor),
            filesStack.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    private func makeShelfCap(width: CGFloat, symbol: String?, text: String?, tip: String, action: Selector) -> NSView {
        let cap = NSView()
        cap.wantsLayer = true
        cap.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        cap.layer?.cornerRadius = 6
        cap.layer?.borderWidth = 0.8
        cap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        cap.translatesAutoresizingMaskIntoConstraints = false
        cap.widthAnchor.constraint(equalToConstant: width).isActive = true
        cap.heightAnchor.constraint(equalToConstant: 30).isActive = true

        if let sym = symbol, let img = NSImage(systemSymbolName: sym, accessibilityDescription: tip) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let iv = NSImageView(image: img.withSymbolConfiguration(cfg) ?? img)
            iv.contentTintColor = .white
            iv.translatesAutoresizingMaskIntoConstraints = false
            cap.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.centerXAnchor.constraint(equalTo: cap.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: cap.centerYAnchor)
            ])
        } else if let t = text {
            let lbl = NSTextField(labelWithString: t)
            lbl.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            lbl.textColor = .white
            lbl.alignment = .center
            lbl.translatesAutoresizingMaskIntoConstraints = false
            cap.addSubview(lbl)
            NSLayoutConstraint.activate([
                lbl.centerXAnchor.constraint(equalTo: cap.centerXAnchor),
                lbl.centerYAnchor.constraint(equalTo: cap.centerYAnchor)
            ])
        }

        let btn = NSButton(title: "", target: self, action: action)
        btn.isBordered = false
        btn.toolTip = tip
        btn.translatesAutoresizingMaskIntoConstraints = false
        cap.addSubview(btn)
        NSLayoutConstraint.activate([
            btn.leadingAnchor.constraint(equalTo: cap.leadingAnchor),
            btn.trailingAnchor.constraint(equalTo: cap.trailingAnchor),
            btn.topAnchor.constraint(equalTo: cap.topAnchor),
            btn.bottomAnchor.constraint(equalTo: cap.bottomAnchor)
        ])
        return cap
    }

    func reloadFiles() {
        filesStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let list = FileShelfManager.shared.files
        airdropCap?.isHidden = list.isEmpty
        pasteAllCap?.isHidden = (list.count < 2)
        if list.isEmpty {
            let empty = NSTextField(labelWithString: "")
            empty.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            empty.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.45)
            filesStack.addArrangedSubview(empty)
            return
        }
        for (idx, url) in list.enumerated() {
            let chip = ShelfTouchChip(url: url, index: idx)
            chip.onTap = { [weak self] targetURL in
                self?.pasteFileToActiveApp(targetURL)
            }
            chip.onLongPress = { [weak self] targetURL in
                HubSettings.shared.triggerHaptic(.alignment)
                FileShelfManager.shared.removeFile(targetURL)
                self?.reloadFiles()
            }
            filesStack.addArrangedSubview(chip)
        }
        let trashCap = makeShelfCap(width: 30, symbol: "trash", text: nil, tip: "Dọn sạch kệ", action: #selector(clearTapped))
        filesStack.addArrangedSubview(trashCap)
    }

    @objc private func pasteAllTapped() {
        let list = FileShelfManager.shared.files
        guard list.count >= 2 else { return }
        HubSettings.shared.triggerHaptic(.levelChange)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(list as [NSURL])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let src = CGEventSource(stateID: .hidSystemState)
            if let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true),
               let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false) {
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
        }
    }

    private func pasteFileToActiveApp(_ url: URL) {
        HubSettings.shared.triggerHaptic(.levelChange)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let src = CGEventSource(stateID: .hidSystemState)
            if let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true),
               let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false) {
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
        }
    }

    @objc private func addFromClipboard() {
        HubSettings.shared.triggerHaptic(.alignment)
        if let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            FileShelfManager.shared.addFiles(urls)
            reloadFiles()
        }
    }

    @objc private func addFromPanel() {
        HubSettings.shared.triggerHaptic(.alignment)
        let prevApp = NSWorkspace.shared.frontmostApplication
        let panel = NSOpenPanel()
        panel.title = "Chọn file hoặc thư mục đưa lên File Shelf"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        let resp = panel.runModal()
        if let prev = prevApp, prev.bundleIdentifier != Bundle.main.bundleIdentifier {
            prev.activate(options: [])
        }
        if resp == .OK && !panel.urls.isEmpty {
            FileShelfManager.shared.addFiles(panel.urls)
            reloadFiles()
        }
        TouchBarController.shared?.presentFullScreenTouchBar()
    }

    @objc private func airdropTapped() {
        let list = FileShelfManager.shared.files
        guard !list.isEmpty else { return }
        HubSettings.shared.triggerHaptic(.alignment)
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: list)
    }

    @objc private func zipTapped() {
        let list = FileShelfManager.shared.files
        guard !list.isEmpty else { return }
        HubSettings.shared.triggerHaptic(.alignment)
        let fmt = DateFormatter()
        fmt.dateFormat = "HHmmss"
        let zipURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop")
            .appendingPathComponent("Shelf_\(fmt.string(from: Date())).zip")
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            proc.arguments = ["-r", "-j", zipURL.path] + list.map { $0.path }
            try? proc.run()
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                DispatchQueue.main.async {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([zipURL as NSURL])
                    HubSettings.shared.triggerHaptic(.levelChange)
                }
            }
        }
    }

    @objc private func clearTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        FileShelfManager.shared.clearAll()
        reloadFiles()
    }
}

private final class ShelfTouchChip: NSView {
    let url: URL
    var onTap: ((URL) -> Void)?
    var onLongPress: ((URL) -> Void)?

    init(url: URL, index: Int) {
        self.url = url
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.8
        layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 31).isActive = true

        let imgExts: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "gif"]
        let thumb: NSImage
        if imgExts.contains(url.pathExtension.lowercased()), let loaded = NSImage(contentsOf: url) {
            thumb = loaded
        } else {
            thumb = NSWorkspace.shared.icon(forFile: url.path)
        }
        let iv = NSImageView(image: thumb)
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.wantsLayer = true
        iv.layer?.cornerRadius = 4
        iv.layer?.masksToBounds = true
        iv.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iv)

        let lbl = NSTextField(labelWithString: url.lastPathComponent)
        lbl.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        lbl.textColor = .white
        lbl.lineBreakMode = .byTruncatingMiddle
        lbl.maximumNumberOfLines = 1
        lbl.translatesAutoresizingMaskIntoConstraints = false
        addSubview(lbl)

        NSLayoutConstraint.activate([
            iv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            iv.centerYAnchor.constraint(equalTo: centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: 20),
            iv.heightAnchor.constraint(equalToConstant: 20),

            lbl.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 4),
            lbl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            lbl.centerYAnchor.constraint(equalTo: centerYAnchor),
            lbl.widthAnchor.constraint(lessThanOrEqualToConstant: 120)
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        click.allowedTouchTypes = [.direct]
        addGestureRecognizer(click)

        let press = NSPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        press.allowedTouchTypes = [.direct]
        press.minimumPressDuration = 0.45
        addGestureRecognizer(press)
    }

    @objc private func tapped() {
        onTap?(url)
    }

    @objc private func longPressed(_ gr: NSPressGestureRecognizer) {
        if gr.state == .began {
            onLongPress?(url)
        }
    }
}

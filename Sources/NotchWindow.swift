import Cocoa
import QuartzCore

final class NotchWindowController {
    private var panel: NSPanel?
    private var islandView: DynamicIslandView?
    private var refreshTimer: Timer?
    private var isExpanded = false

    private let compactSize = NSSize(width: 190, height: 28)
    private let expandedSize = NSSize(width: 396, height: 56)

    func showNotch() {
        if panel == nil {
            createPanel()
        }
        guard let panel = panel else { return }
        isExpanded = false
        positionPanel(panel, size: compactSize, animated: false)
        islandView?.setExpanded(false, animated: false)
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }
        startUpdating()
    }

    func hideNotch() {
        stopUpdating()
        guard let panel = panel else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    private func createPanel() {
        let rect = NSRect(origin: .zero, size: compactSize)
        let panel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false

        let content = DynamicIslandView(frame: rect)
        content.onHoverChanged = { [weak self] hovered in
            self?.setExpanded(hovered)
        }
        content.onMediaAction = { [weak self] action in
            self?.performMediaAction(action)
        }
        panel.contentView = content
        self.islandView = content
        self.panel = panel
    }

    private func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded, let panel = panel else { return }
        isExpanded = expanded
        let targetSize = expanded ? expandedSize : compactSize
        positionPanel(panel, size: targetSize, animated: true)
        islandView?.setExpanded(expanded, animated: true)
    }

    private func positionPanel(_ panel: NSPanel, size: NSSize, animated: Bool) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.frame
        let x = frame.midX - size.width / 2.0
        // Centered neatly at top edge as a floating Apple Dynamic Island pill
        let y = frame.maxY - size.height - 4.0
        let targetFrame = NSRect(x: x, y: y, width: size.width, height: size.height)

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func startUpdating() {
        stopUpdating()
        updateContent()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.updateContent()
        }
    }

    private func stopUpdating() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func updateContent() {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        islandView?.updateClock(fmt.string(from: Date()))

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let info = self?.fetchNowPlaying()
            DispatchQueue.main.async {
                self?.islandView?.updateMedia(title: info?.title, artist: info?.artist, isPlaying: info?.isPlaying ?? false)
            }
        }
    }

    private func fetchNowPlaying() -> (title: String, artist: String, isPlaying: Bool)? {
        let script = """
        if application "Spotify" is running then
            tell application "Spotify"
                if player state is playing or player state is paused then
                    return (name of current track) & "|||" & (artist of current track) & "|||" & (player state as string)
                end if
            end tell
        end if
        if application "Music" is running then
            tell application "Music"
                if player state is playing or player state is paused then
                    return (name of current track) & "|||" & (artist of current track) & "|||" & (player state as string)
                end if
            end tell
        end if
        return ""
        """
        var err: NSDictionary?
        if let asObj = NSAppleScript(source: script) {
            let res = asObj.executeAndReturnError(&err)
            if err == nil, let str = res.stringValue, !str.isEmpty {
                let parts = str.components(separatedBy: "|||")
                if parts.count == 3 {
                    return (parts[0], parts[1], parts[2].lowercased().contains("playing"))
                }
            }
        }
        return nil
    }

    private func performMediaAction(_ action: String) {
        let cmd: String
        switch action {
        case "prev": cmd = "previous track"
        case "next": cmd = "next track"
        default: cmd = "playpause"
        }

        let script = """
        if application "Spotify" is running then
            tell application "Spotify" to \(cmd)
        else if application "Music" is running then
            tell application "Music" to \(cmd)
        end if
        """
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var err: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&err)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                self?.updateContent()
            }
        }
    }
}

// MARK: - Dynamic Island Pill View

private final class DynamicIslandView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onMediaAction: ((String) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var isExpanded = false

    // Compact elements
    private let compactIcon = NSTextField(labelWithString: "♫")
    private let waveDot = NSView()
    private let compactClock = NSTextField(labelWithString: "00:00")

    // Expanded elements
    private let expandedContainer = NSView()
    private let titleLabel = NSTextField(labelWithString: " Dynamic Island")
    private let subtitleLabel = NSTextField(labelWithString: "AppleTouchBarHub")
    private let prevBtn = NSButton(title: "⏮", target: nil, action: nil)
    private let playBtn = NSButton(title: "⏯", target: nil, action: nil)
    private let nextBtn = NSButton(title: "⏭", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = frame.height / 2.0
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.65
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -2)

        // Compact UI
        compactIcon.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        compactIcon.textColor = .systemPink
        compactIcon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(compactIcon)

        waveDot.wantsLayer = true
        waveDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        waveDot.layer?.cornerRadius = 3
        waveDot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(waveDot)

        compactClock.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        compactClock.textColor = .white
        compactClock.alignment = .right
        compactClock.translatesAutoresizingMaskIntoConstraints = false
        addSubview(compactClock)

        // Expanded UI
        expandedContainer.alphaValue = 0.0
        expandedContainer.isHidden = true
        expandedContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(expandedContainer)

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        expandedContainer.addSubview(titleLabel)

        subtitleLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        subtitleLabel.textColor = NSColor(calibratedWhite: 0.68, alpha: 1.0)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        expandedContainer.addSubview(subtitleLabel)

        configureMediaBtn(prevBtn, action: #selector(prevTapped))
        configureMediaBtn(playBtn, action: #selector(playTapped))
        configureMediaBtn(nextBtn, action: #selector(nextTapped))

        let controlsStack = NSStackView(views: [prevBtn, playBtn, nextBtn])
        controlsStack.orientation = .horizontal
        controlsStack.spacing = 6
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        expandedContainer.addSubview(controlsStack)

        NSLayoutConstraint.activate([
            compactIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            compactIcon.centerYAnchor.constraint(equalTo: centerYAnchor),

            waveDot.leadingAnchor.constraint(equalTo: compactIcon.trailingAnchor, constant: 6),
            waveDot.centerYAnchor.constraint(equalTo: centerYAnchor),
            waveDot.widthAnchor.constraint(equalToConstant: 6),
            waveDot.heightAnchor.constraint(equalToConstant: 6),

            compactClock.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            compactClock.centerYAnchor.constraint(equalTo: centerYAnchor),

            expandedContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            expandedContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            expandedContainer.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            expandedContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),

            titleLabel.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            titleLabel.topAnchor.constraint(equalTo: expandedContainer.topAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -10),

            subtitleLabel.leadingAnchor.constraint(equalTo: expandedContainer.leadingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: controlsStack.leadingAnchor, constant: -10),

            controlsStack.trailingAnchor.constraint(equalTo: expandedContainer.trailingAnchor),
            controlsStack.centerYAnchor.constraint(equalTo: expandedContainer.centerYAnchor)
        ])
    }

    private func configureMediaBtn(_ btn: NSButton, action: Selector) {
        btn.target = self
        btn.action = action
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.backgroundColor = NSColor(calibratedWhite: 0.16, alpha: 1.0).cgColor
        btn.layer?.cornerRadius = 13
        btn.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        btn.contentTintColor = .white
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: 26).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 26).isActive = true
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2.0
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let ta = trackingArea { removeTrackingArea(ta) }
        let ta = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(ta)
        trackingArea = ta
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }

    func setExpanded(_ expanded: Bool, animated: Bool) {
        isExpanded = expanded
        if expanded {
            expandedContainer.isHidden = false
        }

        let apply = {
            self.compactIcon.animator().alphaValue = expanded ? 0.0 : 1.0
            self.waveDot.animator().alphaValue = expanded ? 0.0 : 1.0
            self.compactClock.animator().alphaValue = expanded ? 0.0 : 1.0
            self.expandedContainer.animator().alphaValue = expanded ? 1.0 : 0.0
        }

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                apply()
            }, completionHandler: {
                if !expanded {
                    self.expandedContainer.isHidden = true
                }
            })
        } else {
            compactIcon.alphaValue = expanded ? 0.0 : 1.0
            waveDot.alphaValue = expanded ? 0.0 : 1.0
            compactClock.alphaValue = expanded ? 0.0 : 1.0
            expandedContainer.alphaValue = expanded ? 1.0 : 0.0
            expandedContainer.isHidden = !expanded
        }
    }

    func updateClock(_ time: String) {
        compactClock.stringValue = time
    }

    func updateMedia(title: String?, artist: String?, isPlaying: Bool) {
        if let title = title, !title.isEmpty {
            titleLabel.stringValue = title
            subtitleLabel.stringValue = artist ?? "Now Playing"
            waveDot.layer?.backgroundColor = isPlaying ? NSColor.systemGreen.cgColor : NSColor.systemOrange.cgColor
            compactIcon.textColor = isPlaying ? .systemPink : .systemGray
            playBtn.title = isPlaying ? "❚❚" : "▶"
        } else {
            titleLabel.stringValue = " Dynamic Island"
            subtitleLabel.stringValue = "Super Touch Bar • Sẵn sàng"
            waveDot.layer?.backgroundColor = NSColor.systemCyan.cgColor
            compactIcon.textColor = .systemCyan
            playBtn.title = "▶"
        }
    }

    @objc private func prevTapped() { onMediaAction?("prev") }
    @objc private func playTapped() { onMediaAction?("playpause") }
    @objc private func nextTapped() { onMediaAction?("next") }
}

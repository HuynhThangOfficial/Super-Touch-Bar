import Cocoa
import IOKit.ps
import Vision
import QuartzCore
import ObjectiveC

// MARK: - Touch Bar Modes


private var gHasPromptedAccessibility = false
private func promptAccessibilityOnce(openSettings: Bool = false) {
    guard !gHasPromptedAccessibility else { return }
    gHasPromptedAccessibility = true
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(opts)
    if openSettings, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
        NSWorkspace.shared.open(url)
    }
}

enum TouchBarMode: Equatable {
    case miniAppPicker
    case smartDock
    case expandedControls
    case notes
    case dino
    case lyrics
    case piano
    case pipVideo
    case timer
    case pet
    case whacAMole
    case ambilight
    case magnifier
    case fnKeys
    case writingTools
    case ebookReader
    case gesturePad
    case ruler
    case fileShelf
}

extension Notification.Name {
    static let keepTouchBarVisible = Notification.Name("AppleTouchBarHub.keepTouchBarVisible")
}

// MARK: - Private API DFRFoundation Bridge

final class DFRPrivateAPI {
    static let shared = DFRPrivateAPI()

    private typealias DFRSetCloseBoxFn = @convention(c) (Bool) -> Void
    private typealias DFRSetPresenceFn = @convention(c) (CFString, Bool) -> Void
    private typealias DFRSetStatusFn = @convention(c) (Int32) -> Void

    private var setCloseBoxFn: DFRSetCloseBoxFn?
    private var setPresenceFn: DFRSetPresenceFn?
    private var setStatusFn: DFRSetStatusFn?

    private init() {
        let path = "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation"
        if let handle = dlopen(path, RTLD_NOW) {
            if let sym = dlsym(handle, "DFRSystemModalShowsCloseBoxWhenFrontMost") {
                setCloseBoxFn = unsafeBitCast(sym, to: DFRSetCloseBoxFn.self)
            }
            if let sym = dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier") {
                setPresenceFn = unsafeBitCast(sym, to: DFRSetPresenceFn.self)
            }
            if let sym = dlsym(handle, "DFRSetStatus") {
                setStatusFn = unsafeBitCast(sym, to: DFRSetStatusFn.self)
            }
        }
    }

    func setDFRStatus(_ status: Int32) {
        setStatusFn?(status)
    }

    func setSystemModalShowsCloseBox(_ show: Bool) {
        setCloseBoxFn?(show)
    }

    func setControlStripPresence(for identifier: NSTouchBarItem.Identifier, present: Bool) {
        setPresenceFn?(identifier.rawValue as CFString, present)
    }

    func addSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        guard NSTouchBarItem.responds(to: sel),
              let imp = NSTouchBarItem.method(for: sel) else { return }
        typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        let fn = unsafeBitCast(imp, to: Fn.self)
        fn(NSTouchBarItem.self, sel, item)
    }

    func removeSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("removeSystemTrayItem:")
        guard NSTouchBarItem.responds(to: sel),
              let imp = NSTouchBarItem.method(for: sel) else { return }
        typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        let fn = unsafeBitCast(imp, to: Fn.self)
        fn(NSTouchBarItem.self, sel, item)
    }

    func presentSystemModalTouchBar(_ touchBar: NSTouchBar, placement: Int64 = 0, systemTrayItemIdentifier identifier: NSTouchBarItem.Identifier?) {
        let placementSel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        if NSTouchBar.responds(to: placementSel), let imp = NSTouchBar.method(for: placementSel) {
            typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSTouchBarItem.Identifier?) -> Void
            let fn = unsafeBitCast(imp, to: Fn.self)
            fn(NSTouchBar.self, placementSel, touchBar, placement, identifier)
            return
        }

        let modernSel = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        let legacySel = NSSelectorFromString("presentSystemModalFunctionBar:systemTrayItemIdentifier:")

        let targetSel: Selector?
        if NSTouchBar.responds(to: modernSel) {
            targetSel = modernSel
        } else if NSTouchBar.responds(to: legacySel) {
            targetSel = legacySel
        } else {
            targetSel = nil
        }

        guard let sel = targetSel, let imp = NSTouchBar.method(for: sel) else { return }
        typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBar, NSTouchBarItem.Identifier?) -> Void
        let fn = unsafeBitCast(imp, to: Fn.self)
        fn(NSTouchBar.self, sel, touchBar, identifier)
    }

    func dismissSystemModalTouchBar(_ touchBar: NSTouchBar) {
        let sel = NSSelectorFromString("dismissSystemModalTouchBar:")
        guard NSTouchBar.responds(to: sel),
              let imp = NSTouchBar.method(for: sel) else { return }
        typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        let fn = unsafeBitCast(imp, to: Fn.self)
        fn(NSTouchBar.self, sel, touchBar)
    }
}

// MARK: - TouchBarController

final class TouchBarController: NSObject, NSTouchBarDelegate {
    static weak var shared: TouchBarController?
    var activeTouchBar: NSTouchBar? { systemTouchBar }

    private let controlStripIdentifier = NSTouchBarItem.Identifier("com.supertouchbar.AppleTouchBarHub.controlStrip")
    private let fullBodyIdentifier = NSTouchBarItem.Identifier("com.supertouchbar.AppleTouchBarHub.fullBody")

    private var systemTouchBar: NSTouchBar?
    private var controlStripItem: NSCustomTouchBarItem?
    private var physicalRootView: TouchBarRootView?
    private var rootStretchWidth: NSLayoutConstraint?
    private var rootMaxWidth: NSLayoutConstraint?

    // Optional on-screen simulator window for testing/preview
    private var simulatorPanel: NSPanel?
    private var simulatorRootView: TouchBarRootView?

    override init() {
        super.init()
        TouchBarController.shared = self
        setupTouchBar()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeepTouchBarVisible),
            name: .keepTouchBarVisible,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleFullTouchBarChanged),
            name: .fullTouchBarModeChanged,
            object: nil
        )
    }

    @objc private func handleFullTouchBarChanged() {
        presentFullScreenTouchBar()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleKeepTouchBarVisible() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.presentFullScreenTouchBar()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.presentFullScreenTouchBar()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.60) { [weak self] in
            self?.presentFullScreenTouchBar()
        }
    }

    private func setupTouchBar() {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = [fullBodyIdentifier]
        self.systemTouchBar = bar
        NSApp.touchBar = bar

        let stripItem = NSCustomTouchBarItem(identifier: controlStripIdentifier)
        let btn = NSButton(title: "", target: self, action: #selector(controlStripTapped))
        btn.bezelColor = NSColor(calibratedWhite: 0.18, alpha: 1.0)
        let stripIcon = NSImageView(image: BrandIcon.makeDefaultLogoIcon(size: NSSize(width: 20, height: 18)))
        stripIcon.contentTintColor = .white
        stripIcon.translatesAutoresizingMaskIntoConstraints = false
        btn.addSubview(stripIcon)
        NSLayoutConstraint.activate([
            stripIcon.centerXAnchor.constraint(equalTo: btn.centerXAnchor),
            stripIcon.centerYAnchor.constraint(equalTo: btn.centerYAnchor, constant: 0.0),
            stripIcon.widthAnchor.constraint(equalToConstant: 18),
            stripIcon.heightAnchor.constraint(equalToConstant: 18)
        ])
        stripItem.view = btn
        self.controlStripItem = stripItem

        DFRPrivateAPI.shared.setSystemModalShowsCloseBox(false)
        DFRPrivateAPI.shared.addSystemTrayItem(stripItem)
        DFRPrivateAPI.shared.setControlStripPresence(for: controlStripIdentifier, present: true)
    }

    @objc private func controlStripTapped() {
        presentFullScreenTouchBar()
    }

    func presentFullScreenTouchBar() {
        guard let bar = systemTouchBar else { return }
        NSApp.touchBar = bar
        let full = HubSettings.shared.isFullTouchBarEnabled || (physicalRootView?.isAmbilightActive == true)

        if let root = physicalRootView {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.22
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            root.layer?.add(fade, forKey: "fullBarTransition")

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                ctx.allowsImplicitAnimation = true
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                rootMaxWidth?.constant = full ? 1005 : 685
                rootStretchWidth?.constant = full ? 1005 : 620
                root.layoutSubtreeIfNeeded()
            }
        } else {
            rootMaxWidth?.constant = full ? 1005 : 685
            rootStretchWidth?.constant = full ? 1005 : 620
        }

        DFRPrivateAPI.shared.dismissSystemModalTouchBar(bar)
        DFRPrivateAPI.shared.setControlStripPresence(for: controlStripIdentifier, present: !full)
        DFRPrivateAPI.shared.setSystemModalShowsCloseBox(!full)
        DFRPrivateAPI.shared.presentSystemModalTouchBar(
            bar,
            placement: full ? 1 : 0,
            systemTrayItemIdentifier: full ? nil : controlStripIdentifier
        )
        DFRPrivateAPI.shared.setSystemModalShowsCloseBox(!full)
    }

    func teardown() {
        physicalRootView?.deactivateCurrentMiniApp()
        if let bar = systemTouchBar {
            DFRPrivateAPI.shared.dismissSystemModalTouchBar(bar)
        }
        if let stripItem = controlStripItem {
            DFRPrivateAPI.shared.removeSystemTrayItem(stripItem)
        }
    }

    func switchMode(to mode: TouchBarMode) {
        physicalRootView?.setMode(mode, animated: true)
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard identifier == fullBodyIdentifier else { return nil }
        let item = NSCustomTouchBarItem(identifier: identifier)
        let root = TouchBarRootView(frame: NSRect(x: 0, y: 0, width: 620, height: 30))
        root.translatesAutoresizingMaskIntoConstraints = false
        root.setContentHuggingPriority(NSLayoutConstraint.Priority(100), for: .horizontal)
        root.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(100), for: .horizontal)
        let full = HubSettings.shared.isFullTouchBarEnabled || (physicalRootView?.isAmbilightActive == true)
        let stretchWidth = root.widthAnchor.constraint(equalToConstant: full ? 1005 : 620)
        stretchWidth.priority = NSLayoutConstraint.Priority(750)
        let maxWidth = root.widthAnchor.constraint(lessThanOrEqualToConstant: full ? 1005 : 685)
        self.rootStretchWidth = stretchWidth
        self.rootMaxWidth = maxWidth
        NSLayoutConstraint.activate([
            root.heightAnchor.constraint(equalToConstant: 30),
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 480),
            maxWidth,
            stretchWidth
        ])
        self.physicalRootView = root
        item.view = root
        return item
    }
}

// MARK: - Direct Touch Apple Button (100% Reliable Single / Double / Long Press)

// MARK: - RobotHomeFaceView (Cute Expressive Minimalist Robot Face on Home Touch)

private final class RobotHomeFaceView: NSView {
    enum Expression {
        case normal
        case music
        case touched
        case swiped
        case sleepy
    }

    private let leftEyeLayer = CAShapeLayer()
    private let rightEyeLayer = CAShapeLayer()
    private let mouthLayer = CAShapeLayer()

    private var animTimer: Timer?
    private var musicCheckCounter: Int = 0
    private var isMusicPlaying: Bool = false
    private var isBlinking: Bool = false
    private var nextBlinkTime: CFTimeInterval = CACurrentMediaTime() + 3.5
    private var blinkEndTime: CFTimeInterval = 0

    private var touchExpireTime: CFTimeInterval = 0
    private var swipeExpireTime: CFTimeInterval = 0

    private var eyeOffsetX: CGFloat = 0
    private var eyeOffsetY: CGFloat = 0
    private var phase: CGFloat = 0

    private typealias MRIsPlayingFn = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    private var mrIsPlayingFn: MRIsPlayingFn?

    private let cyanColor = NSColor(calibratedRed: 0.44, green: 0.94, blue: 1.0, alpha: 1.0)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        setupLayers()
        loadMediaRemote()
        startAnimTimer()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        animTimer?.invalidate()
    }

    private func loadMediaRemote() {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        if let handle = dlopen(path, RTLD_LAZY),
           let sym = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") {
            mrIsPlayingFn = unsafeBitCast(sym, to: MRIsPlayingFn.self)
        }
    }

    private func setupLayers() {
        for eye in [leftEyeLayer, rightEyeLayer] {
            eye.fillColor = cyanColor.cgColor
            eye.strokeColor = cyanColor.cgColor
            eye.lineWidth = 0
            eye.lineCap = .round
            eye.lineJoin = .round
            eye.shadowColor = cyanColor.cgColor
            eye.shadowRadius = 3.5
            eye.shadowOpacity = 0.72
            eye.shadowOffset = .zero
            layer?.addSublayer(eye)
        }

        mouthLayer.fillColor = NSColor.clear.cgColor
        mouthLayer.strokeColor = cyanColor.cgColor
        mouthLayer.lineWidth = 1.9
        mouthLayer.lineCap = .round
        mouthLayer.lineJoin = .round
        mouthLayer.shadowColor = cyanColor.cgColor
        mouthLayer.shadowRadius = 2.8
        mouthLayer.shadowOpacity = 0.65
        mouthLayer.shadowOffset = .zero
        layer?.addSublayer(mouthLayer)
    }

    func triggerTouch() {
        touchExpireTime = CACurrentMediaTime() + 0.85
        renderFace()
    }

    func triggerSwipe() {
        swipeExpireTime = CACurrentMediaTime() + 1.35
        renderFace()
    }

    private func startAnimTimer() {
        animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        if let t = animTimer {
            RunLoop.main.add(t, forMode: .common)
        }
    }

    private func tick() {
        guard !isHidden, window != nil else { return }
        let now = CACurrentMediaTime()
        phase += 0.22

        // Poll MediaRemote ~every 1.5s
        musicCheckCounter += 1
        if musicCheckCounter >= 36 {
            musicCheckCounter = 0
            mrIsPlayingFn?(DispatchQueue.main) { [weak self] playing in
                self?.isMusicPlaying = playing
            }
        }

        // Smooth mouse eye-tracking using NSEvent.mouseLocation
        let mouse = NSEvent.mouseLocation
        let screenFrame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let nx = max(-1.0, min(1.0, ((mouse.x - screenFrame.midX) / max(1, screenFrame.width * 0.5))))
        let ny = max(-1.0, min(1.0, ((mouse.y - screenFrame.midY) / max(1, screenFrame.height * 0.5))))
        let targetX = nx * 3.6
        let targetY = ny * 1.8
        eyeOffsetX += (targetX - eyeOffsetX) * 0.24
        eyeOffsetY += (targetY - eyeOffsetY) * 0.24

        // Natural blink every 3-5 seconds in normal mode
        if isBlinking {
            if now >= blinkEndTime {
                isBlinking = false
                nextBlinkTime = now + Double.random(in: 3.0...5.0)
            }
        } else if now >= nextBlinkTime {
            isBlinking = true
            blinkEndTime = now + 0.14
        }

        renderFace()
    }

    private func currentExpression() -> Expression {
        let now = CACurrentMediaTime()
        if now < swipeExpireTime { return .swiped }
        if now < touchExpireTime { return .touched }
        if isMusicPlaying { return .music }

        let mouseIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
        let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let idle = min(mouseIdle, keyIdle)
        if idle >= 45.0 { return .sleepy }
        return .normal
    }

    override func layout() {
        super.layout()
        renderFace()
    }

    private func renderFace() {
        let b = bounds
        guard b.width > 8, b.height > 8 else { return }

        let expr = currentExpression()
        let cx = b.midX
        let eyeY = b.midY + 2.8
        let eyeSpacing: CGFloat = min(13.5, b.width * 0.25)
        let lx = cx - eyeSpacing * 0.5 + (expr == .normal ? eyeOffsetX : 0)
        let rx = cx + eyeSpacing * 0.5 + (expr == .normal ? eyeOffsetX : 0)
        let ey = eyeY + (expr == .normal ? eyeOffsetY : 0)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch expr {
        case .normal:
            let eyeW: CGFloat = 7.2
            let eyeH: CGFloat = isBlinking ? 1.4 : 9.4
            let r: CGFloat = isBlinking ? 0.7 : 2.8
            setFilledRectEye(leftEyeLayer, center: CGPoint(x: lx, y: ey), size: CGSize(width: eyeW, height: eyeH), radius: r)
            setFilledRectEye(rightEyeLayer, center: CGPoint(x: rx, y: ey), size: CGSize(width: eyeW, height: eyeH), radius: r)
            // Gentle smile (◡)
            setSmileMouth(center: CGPoint(x: cx + eyeOffsetX * 0.45, y: b.midY - 6.8), width: 9.0, depth: 3.4)

        case .music:
            let bounce = sin(phase * 1.4) * 1.1
            // Happy ^ ^ eyes
            setCaretEye(leftEyeLayer, center: CGPoint(x: lx, y: ey + bounce), width: 8.0, height: 4.5)
            setCaretEye(rightEyeLayer, center: CGPoint(x: rx, y: ey + bounce), width: 8.0, height: 4.5)
            // Singing lip-sync (alternates o / ◡)
            let openFactor = (sin(phase * 2.1) + 1.0) * 0.5
            if openFactor > 0.48 {
                setOMouth(center: CGPoint(x: cx, y: b.midY - 6.8), rx: 3.0 + openFactor * 1.0, ry: 2.2 + openFactor * 1.5)
            } else {
                setSmileMouth(center: CGPoint(x: cx, y: b.midY - 6.6), width: 9.5, depth: 3.8)
            }

        case .touched:
            // Playful wink (^ •)
            setCaretEye(leftEyeLayer, center: CGPoint(x: lx, y: ey + 0.5), width: 8.0, height: 4.6)
            setFilledRectEye(rightEyeLayer, center: CGPoint(x: rx, y: ey), size: CGSize(width: 7.4, height: 9.4), radius: 3.4)
            // Big grin (D)
            setGrinDMouth(center: CGPoint(x: cx, y: b.midY - 6.4), width: 11.0, height: 5.0)

        case .swiped:
            // Delighted tight squint (> <)
            setChevronEye(leftEyeLayer, center: CGPoint(x: lx, y: ey), pointingRight: true)
            setChevronEye(rightEyeLayer, center: CGPoint(x: rx, y: ey), pointingRight: false)
            // Wavy smile (ω)
            setWavyMouth(center: CGPoint(x: cx, y: b.midY - 6.8), width: 12.0, depth: 3.2)

        case .sleepy:
            // Droopy sleepy eyes
            setFilledRectEye(leftEyeLayer, center: CGPoint(x: lx, y: ey - 1.0), size: CGSize(width: 7.4, height: 2.8), radius: 1.4)
            setFilledRectEye(rightEyeLayer, center: CGPoint(x: rx, y: ey - 1.0), size: CGSize(width: 7.4, height: 2.8), radius: 1.4)
            // Small yawning o (○)
            let yawn = (sin(phase * 0.55) + 1.0) * 0.5
            setOMouth(center: CGPoint(x: cx, y: b.midY - 7.0), rx: 2.4 + yawn * 1.2, ry: 2.6 + yawn * 1.5)
        }

        CATransaction.commit()
    }

    private func setFilledRectEye(_ layer: CAShapeLayer, center: CGPoint, size: CGSize, radius: CGFloat) {
        let rect = CGRect(x: center.x - size.width * 0.5, y: center.y - size.height * 0.5, width: size.width, height: size.height)
        layer.path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        layer.fillColor = cyanColor.cgColor
        layer.lineWidth = 0
    }

    private func setCaretEye(_ layer: CAShapeLayer, center: CGPoint, width: CGFloat, height: CGFloat) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: center.x - width * 0.5, y: center.y - height * 0.45))
        p.addQuadCurve(to: CGPoint(x: center.x + width * 0.5, y: center.y - height * 0.45), control: CGPoint(x: center.x, y: center.y + height * 0.85))
        layer.path = p
        layer.fillColor = NSColor.clear.cgColor
        layer.lineWidth = 2.1
    }

    private func setChevronEye(_ layer: CAShapeLayer, center: CGPoint, pointingRight: Bool) {
        let p = CGMutablePath()
        let dir: CGFloat = pointingRight ? 1 : -1
        p.move(to: CGPoint(x: center.x - 3.2 * dir, y: center.y + 3.4))
        p.addLine(to: CGPoint(x: center.x + 2.8 * dir, y: center.y))
        p.addLine(to: CGPoint(x: center.x - 3.2 * dir, y: center.y - 3.4))
        layer.path = p
        layer.fillColor = NSColor.clear.cgColor
        layer.lineWidth = 2.0
    }

    private func setSmileMouth(center: CGPoint, width: CGFloat, depth: CGFloat) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: center.x - width * 0.5, y: center.y + depth * 0.35))
        p.addQuadCurve(to: CGPoint(x: center.x + width * 0.5, y: center.y + depth * 0.35), control: CGPoint(x: center.x, y: center.y - depth))
        mouthLayer.path = p
        mouthLayer.fillColor = NSColor.clear.cgColor
        mouthLayer.lineWidth = 1.9
    }

    private func setGrinDMouth(center: CGPoint, width: CGFloat, height: CGFloat) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: center.x - width * 0.5, y: center.y + height * 0.35))
        p.addLine(to: CGPoint(x: center.x + width * 0.5, y: center.y + height * 0.35))
        p.addQuadCurve(to: CGPoint(x: center.x - width * 0.5, y: center.y + height * 0.35), control: CGPoint(x: center.x, y: center.y - height * 1.15))
        p.closeSubpath()
        mouthLayer.path = p
        mouthLayer.fillColor = cyanColor.withAlphaComponent(0.85).cgColor
        mouthLayer.lineWidth = 1.6
    }

    private func setWavyMouth(center: CGPoint, width: CGFloat, depth: CGFloat) {
        let p = CGMutablePath()
        let hw = width * 0.5
        p.move(to: CGPoint(x: center.x - hw, y: center.y + depth * 0.3))
        p.addQuadCurve(to: CGPoint(x: center.x, y: center.y + depth * 0.25), control: CGPoint(x: center.x - hw * 0.5, y: center.y - depth))
        p.addQuadCurve(to: CGPoint(x: center.x + hw, y: center.y + depth * 0.3), control: CGPoint(x: center.x + hw * 0.5, y: center.y - depth))
        mouthLayer.path = p
        mouthLayer.fillColor = NSColor.clear.cgColor
        mouthLayer.lineWidth = 1.9
    }

    private func setOMouth(center: CGPoint, rx: CGFloat, ry: CGFloat) {
        let rect = CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)
        mouthLayer.path = CGPath(ellipseIn: rect, transform: nil)
        mouthLayer.fillColor = NSColor.clear.cgColor
        mouthLayer.lineWidth = 1.8
    }
}

private final class MarqueeNameView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var lastText: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true

        label.font = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
        label.textColor = NSColor(calibratedWhite: 0.92, alpha: 1.0)
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        label.wantsLayer = true
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(text: String) {
        lastText = text
        label.stringValue = text
        label.sizeToFit()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let textW = label.intrinsicContentSize.width
        let h = label.intrinsicContentSize.height
        let y = (bounds.height - h) * 0.5
        let w = min(textW, bounds.width)
        let x = max(0, (bounds.width - w) * 0.5)
        label.frame = NSRect(x: x, y: y, width: w, height: h)
    }
}

private final class AppleLogoButtonView: NSView {
    var onSingleTap: (() -> Void)?
    var onDoubleTap: (() -> Void)?
    var onTripleTap: (() -> Void)?
    var onLongPress: (() -> Void)?
    var onTouchInteract: (() -> Void)?
    var onSwipeAcross: (() -> Void)?

    private var touchStartX: CGFloat?
    private var didTriggerSwipe = false

    private var longPressWorkItem: DispatchWorkItem?
    private var multiTapWorkItem: DispatchWorkItem?
    private var didTriggerLongPress = false
    private var tapCount = 0
    private var lastTapTime: CFTimeInterval = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        allowedTouchTypes = [.direct]
        wantsRestingTouches = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func handlePressBegan() {
        didTriggerLongPress = false
        longPressWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.didTriggerLongPress = true
            self.multiTapWorkItem?.cancel()
            self.tapCount = 0
            HubSettings.shared.triggerHaptic(.levelChange)
            self.onLongPress?()
        }
        longPressWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: item)
    }

    private func handlePressEnded() {
        longPressWorkItem?.cancel()
        longPressWorkItem = nil
        guard !didTriggerLongPress else { return }

        let now = CACurrentMediaTime()
        if now - lastTapTime < 0.38 {
            tapCount += 1
        } else {
            tapCount = 1
        }
        lastTapTime = now
        multiTapWorkItem?.cancel()

        if tapCount >= 3 {
            tapCount = 0
            lastTapTime = 0
            HubSettings.shared.triggerHaptic(.levelChange)
            onTripleTap?()
            return
        }

        let currentTaps = tapCount
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.tapCount = 0
            if currentTaps == 2 {
                HubSettings.shared.triggerHaptic(.alignment)
                self.onDoubleTap?()
            } else {
                HubSettings.shared.triggerHaptic(.generic)
                self.onSingleTap?()
            }
        }
        multiTapWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: item)
    }

    private func handlePressCancelled() {
        longPressWorkItem?.cancel()
        longPressWorkItem = nil
    }

    override func touchesBegan(with event: NSEvent) {
        if let t = event.touches(matching: .began, in: self).first {
            touchStartX = t.location(in: self).x
            didTriggerSwipe = false
        }
        onTouchInteract?()
        handlePressBegan()
    }

    override func touchesMoved(with event: NSEvent) {
        if let startX = touchStartX, let t = event.touches(matching: .moved, in: self).first {
            if abs(t.location(in: self).x - startX) > 6.0 && !didTriggerSwipe {
                didTriggerSwipe = true
                longPressWorkItem?.cancel()
                onSwipeAcross?()
            }
        }
    }

    override func touchesEnded(with event: NSEvent) {
        touchStartX = nil
        if didTriggerSwipe {
            didTriggerSwipe = false
            longPressWorkItem?.cancel()
            return
        }
        handlePressEnded()
    }

    override func touchesCancelled(with event: NSEvent) {
        touchStartX = nil
        didTriggerSwipe = false
        handlePressCancelled()
    }

    override func mouseDown(with event: NSEvent) {
        touchStartX = convert(event.locationInWindow, from: nil).x
        didTriggerSwipe = false
        onTouchInteract?()
        handlePressBegan()
    }

    override func mouseDragged(with event: NSEvent) {
        if let startX = touchStartX {
            let x = convert(event.locationInWindow, from: nil).x
            if abs(x - startX) > 6.0 && !didTriggerSwipe {
                didTriggerSwipe = true
                longPressWorkItem?.cancel()
                onSwipeAcross?()
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        touchStartX = nil
        if didTriggerSwipe {
            didTriggerSwipe = false
            longPressWorkItem?.cancel()
            return
        }
        handlePressEnded()
    }
}

// MARK: - TouchBarRootView (Fixed  Control + RGB + Dynamic Body)

final class TouchBarRootView: NSView {
    var isAmbilightActive: Bool { currentMode == .ambilight }
    private var currentMode: TouchBarMode = .miniAppPicker
    private var previousModeBeforeFn: TouchBarMode = .miniAppPicker
    private var isTouchBarLocked = false
    private var lockTapCount = 0
    private var lockResetTimer: Timer? = nil
    private let notifBannerView = TouchBarNotificationBannerView()
    private let smartSelectionBar = SmartSelectionBarView()
    private var selectionMouseUpMon: Any?
    private var selectionMouseDownMon: Any?
    private var selectionMouseDragMon: Any?
    private var selectionKeyUpMon: Any?
    private var selectionDragStart: CGPoint? = nil
    private var didDragSelect = false
    private var notifAXObserver: AXObserver?
    private var notifPollTimer: Timer?
    private var lastNotifSignature: String = ""
    private var didPromptAccessibilityThisSession = false

    private let lockPromptContainer = NSView()
    private let lockPromptLabel = NSTextField(labelWithString: "Nhấn 3 lần liên tiếp")
    private var lockDots: [NSView] = []
    private var lastFnPressTime: CFTimeInterval = 0
    private var wasFnDown = false
    private var fnFlagsGlobalMon: Any?
    private var fnFlagsLocalMon: Any?

    // RGB animated background layer
    private let rgbLayer = CAGradientLayer()
    private var rgbTimer: Timer?
    private var rgbPhase: CGFloat = 0

    // Left fixed Home Touch button
    private let appleButtonContainer = AppleLogoButtonView()
    private let robotFaceView = HomeTouchEyesHostView()
    private let appleNameView = MarqueeNameView()
    private let ambilightDrawerBtn = NSButton()
    private let ambilightBlurBox = NSView()
    private let ambilightBlurBtn = NSButton(title: "", target: nil, action: nil)
    private var isAmbilightDrawerExpanded = false
    private let ebookDrawerBtn = NSButton()
    private let ebookTTSBox = NSView()
    private let ebookTTSBtn = NSButton(title: "", target: nil, action: nil)
    private var isEbookDrawerExpanded = false
    private var appleWidthConstraint: NSLayoutConstraint!
    private var robotCenterXConstraint: NSLayoutConstraint!
    private var robotLeadingConstraint: NSLayoutConstraint!
    private var bodyLeadingToApple: NSLayoutConstraint!
    private var bodyLeadingToBlurBtn: NSLayoutConstraint!
    private var bodyLeadingToTTSBtn: NSLayoutConstraint!
    private var bodyLeadingToEdge: NSLayoutConstraint!
    private var bodyTrailingConstraint: NSLayoutConstraint!
    private var bodyTopConstraint: NSLayoutConstraint!
    private var bodyBottomConstraint: NSLayoutConstraint!
    private var ambilightAppleHideTimer: Timer?

    // Body container
    private let effectsView = TouchBarEffectsView()
    private let bodyContainer = NSView()

    // Cached views
    private lazy var writingToolsView = WritingToolsView()
    private lazy var ebookReaderView = EbookReaderView()
    private lazy var gesturePadView = GesturePadView()
    private lazy var rulerView = RulerView()
    private lazy var fileShelfView = TouchBarFileShelfView()
    private lazy var pickerView: MiniAppPickerView = {
        let v = MiniAppPickerView()
        v.onSelectMode = { [weak self] mode in
            self?.setMode(mode, animated: true)
        }
        return v
    }()
    private lazy var smartDockView = SmartDockView()
    private lazy var expandedControlsView: ExpandedControlsView = {
        let v = ExpandedControlsView()
        v.onCollapse = { [weak self] in
            self?.setMode(.miniAppPicker, animated: true)
        }
        v.onHideAllButtons = { [weak self] in
            self?.enterHiddenButtonsMode()
        }
        return v
    }()
    private var isButtonsHidden = false

    // 5 Mini-Apps
    private lazy var notesView = NotesView()
    private lazy var dinoView = DinoGameView()
    private lazy var pianoView = PianoView()
    private lazy var pipVideoView = PiPVideoView()
    private lazy var timerView = TimerView()
    private lazy var whacAMoleView = WhacAMoleView()
    private lazy var ambilightView = AmbilightView()
    private lazy var magnifierView = MagnifierView()
    private lazy var fnKeysView = FnKeysView()

    private weak var activeBodyView: NSView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupLayers()
        setupLayout()
        setupAppleGestures()
        setupNotifications()
        updateRGBState()
        setMode(.miniAppPicker, animated: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        rgbTimer?.invalidate()
        deactivateCurrentMiniApp()
    }

    private func setupLayers() {
        layer?.backgroundColor = NSColor(calibratedWhite: 0.04, alpha: 1.0).cgColor
        layer?.cornerRadius = 0
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        rgbLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        rgbLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        rgbLayer.opacity = 0.0
        rgbLayer.cornerRadius = 6
        rgbLayer.cornerCurve = .continuous
        rgbLayer.masksToBounds = true
        rgbLayer.colors = makeRGBColors(phase: 0)
        layer?.insertSublayer(rgbLayer, at: 0)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rgbLayer.frame = bounds
        CATransaction.commit()
    }

    private func setupLayout() {
        appleButtonContainer.wantsLayer = true
        appleButtonContainer.allowedTouchTypes = [.direct]
        appleButtonContainer.wantsRestingTouches = false
        appleButtonContainer.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.40).cgColor
        appleButtonContainer.layer?.cornerRadius = 6
        appleButtonContainer.layer?.borderWidth = 0.8
        appleButtonContainer.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        appleButtonContainer.layer?.masksToBounds = true
        appleButtonContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(appleButtonContainer)

        robotFaceView.translatesAutoresizingMaskIntoConstraints = false
        appleButtonContainer.addSubview(robotFaceView)

        appleNameView.translatesAutoresizingMaskIntoConstraints = false
        appleNameView.isHidden = true
        appleButtonContainer.addSubview(appleNameView)

        ambilightDrawerBtn.title = "▸"
        ambilightDrawerBtn.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        ambilightDrawerBtn.isBordered = false
        ambilightDrawerBtn.wantsLayer = true
        ambilightDrawerBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        ambilightDrawerBtn.layer?.cornerRadius = 6
        ambilightDrawerBtn.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        ambilightDrawerBtn.layer?.borderWidth = 0.8
        ambilightDrawerBtn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        ambilightDrawerBtn.contentTintColor = .white
        ambilightDrawerBtn.isHidden = true
        ambilightDrawerBtn.target = self
        ambilightDrawerBtn.action = #selector(toggleAmbilightDrawer)
        ambilightDrawerBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ambilightDrawerBtn)

        ambilightBlurBox.wantsLayer = true
        ambilightBlurBox.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        ambilightBlurBox.layer?.cornerRadius = 6
        ambilightBlurBox.layer?.borderWidth = 0.8
        ambilightBlurBox.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        ambilightBlurBox.layer?.masksToBounds = true
        ambilightBlurBox.isHidden = true
        ambilightBlurBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ambilightBlurBox)

        ambilightBlurBtn.setButtonType(.momentaryChange)
        ambilightBlurBtn.isBordered = false
        if let dropImg = NSImage(systemSymbolName: "drop.fill", accessibilityDescription: "Blur") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            ambilightBlurBtn.image = dropImg.withSymbolConfiguration(cfg) ?? dropImg
            ambilightBlurBtn.imagePosition = .imageOnly
            ambilightBlurBtn.imageScaling = .scaleNone
        } else {
            ambilightBlurBtn.title = "💧"
        }
        ambilightBlurBtn.contentTintColor = .white
        ambilightBlurBtn.target = self
        ambilightBlurBtn.action = #selector(ambilightBlurTapped)
        ambilightBlurBtn.translatesAutoresizingMaskIntoConstraints = false
        ambilightBlurBox.addSubview(ambilightBlurBtn)

        ebookDrawerBtn.title = "▸"
        ebookDrawerBtn.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        ebookDrawerBtn.isBordered = false
        ebookDrawerBtn.wantsLayer = true
        ebookDrawerBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        ebookDrawerBtn.layer?.cornerRadius = 6
        ebookDrawerBtn.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        ebookDrawerBtn.layer?.borderWidth = 0.8
        ebookDrawerBtn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        ebookDrawerBtn.contentTintColor = .white
        ebookDrawerBtn.isHidden = true
        ebookDrawerBtn.target = self
        ebookDrawerBtn.action = #selector(toggleEbookDrawer)
        ebookDrawerBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ebookDrawerBtn)

        ebookTTSBox.wantsLayer = true
        ebookTTSBox.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        ebookTTSBox.layer?.cornerRadius = 6
        ebookTTSBox.layer?.borderWidth = 0.8
        ebookTTSBox.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        ebookTTSBox.layer?.masksToBounds = true
        ebookTTSBox.isHidden = true
        ebookTTSBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ebookTTSBox)

        ebookTTSBtn.setButtonType(.momentaryChange)
        ebookTTSBtn.isBordered = false
        if let spkImg = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Đọc sách bằng giọng nói") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            ebookTTSBtn.image = spkImg.withSymbolConfiguration(cfg) ?? spkImg
            ebookTTSBtn.imagePosition = .imageOnly
            ebookTTSBtn.imageScaling = .scaleNone
        } else {
            ebookTTSBtn.title = "🔊"
        }
        ebookTTSBtn.contentTintColor = .white
        ebookTTSBtn.target = self
        ebookTTSBtn.action = #selector(ebookTTSTapped)
        ebookTTSBtn.translatesAutoresizingMaskIntoConstraints = false
        ebookTTSBox.addSubview(ebookTTSBtn)

        ebookReaderView.onTTSStateChanged = { [weak self] active in
            guard let self = self else { return }
            self.ebookTTSBox.layer?.backgroundColor = active
                ? NSColor(calibratedWhite: 0.36, alpha: 0.92).cgColor
                : NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
            self.ebookTTSBox.layer?.borderColor = active
                ? NSColor(calibratedWhite: 0.72, alpha: 0.75).cgColor
                : NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        }

        effectsView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectsView)

        bodyContainer.wantsLayer = true
        bodyContainer.layer?.backgroundColor = NSColor.clear.cgColor
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bodyContainer)

        lockPromptContainer.wantsLayer = true
        lockPromptContainer.isHidden = true
        lockPromptContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(lockPromptContainer)

        notifBannerView.isHidden = true
        notifBannerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(notifBannerView)

        smartSelectionBar.isHidden = true
        smartSelectionBar.onClose = { [weak self] in
            self?.hideSmartSelectionBar()
        }
        smartSelectionBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(smartSelectionBar)

        let dotsStack = NSStackView()
        dotsStack.orientation = .horizontal
        dotsStack.spacing = 6
        dotsStack.translatesAutoresizingMaskIntoConstraints = false
        lockPromptContainer.addSubview(dotsStack)

        for _ in 0..<3 {
            let d = NSView()
            d.wantsLayer = true
            d.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.25).cgColor
            d.layer?.cornerRadius = 3
            d.translatesAutoresizingMaskIntoConstraints = false
            d.widthAnchor.constraint(equalToConstant: 6).isActive = true
            d.heightAnchor.constraint(equalToConstant: 6).isActive = true
            dotsStack.addArrangedSubview(d)
            lockDots.append(d)
        }

        NSLayoutConstraint.activate([
            dotsStack.centerXAnchor.constraint(equalTo: lockPromptContainer.centerXAnchor),
            dotsStack.centerYAnchor.constraint(equalTo: lockPromptContainer.centerYAnchor)
        ])

        _ = FileShelfManager.shared
        NotificationCenter.default.addObserver(
            forName: .openFileShelfInSmartDock,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            if self.currentMode != .fileShelf {
                self.setMode(.fileShelf, animated: true)
            } else {
                self.fileShelfView.reloadFiles()
            }
        }

        appleWidthConstraint = appleButtonContainer.widthAnchor.constraint(equalToConstant: 62)
        bodyLeadingToApple = bodyContainer.leadingAnchor.constraint(equalTo: appleButtonContainer.trailingAnchor, constant: 4)
        bodyLeadingToBlurBtn = bodyContainer.leadingAnchor.constraint(equalTo: ambilightBlurBox.trailingAnchor, constant: 4)
        bodyLeadingToTTSBtn = bodyContainer.leadingAnchor.constraint(equalTo: ebookTTSBox.trailingAnchor, constant: 4)
        bodyLeadingToEdge = bodyContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0)
        bodyTrailingConstraint = bodyContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1)
        bodyTopConstraint = bodyContainer.topAnchor.constraint(equalTo: topAnchor, constant: 1)
        bodyBottomConstraint = bodyContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1)

        robotCenterXConstraint = robotFaceView.centerXAnchor.constraint(equalTo: appleButtonContainer.centerXAnchor)
        robotLeadingConstraint = robotFaceView.leadingAnchor.constraint(equalTo: appleButtonContainer.leadingAnchor, constant: 6)

        NSLayoutConstraint.activate([
            appleButtonContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0),
            appleButtonContainer.topAnchor.constraint(equalTo: topAnchor, constant: 0),
            appleButtonContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 0),
            appleWidthConstraint,

            robotCenterXConstraint,
            robotFaceView.centerYAnchor.constraint(equalTo: appleButtonContainer.centerYAnchor),
            robotFaceView.widthAnchor.constraint(equalToConstant: 50),
            robotFaceView.heightAnchor.constraint(equalToConstant: 26),

            appleNameView.leadingAnchor.constraint(equalTo: robotFaceView.trailingAnchor, constant: 6),
            appleNameView.trailingAnchor.constraint(equalTo: appleButtonContainer.trailingAnchor, constant: -8),
            appleNameView.centerYAnchor.constraint(equalTo: appleButtonContainer.centerYAnchor),
            appleNameView.heightAnchor.constraint(equalToConstant: 22),

            ambilightDrawerBtn.leadingAnchor.constraint(equalTo: appleButtonContainer.trailingAnchor, constant: 0),
            ambilightDrawerBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            ambilightDrawerBtn.widthAnchor.constraint(equalToConstant: 18),
            ambilightDrawerBtn.heightAnchor.constraint(equalToConstant: 30),

            ambilightBlurBox.leadingAnchor.constraint(equalTo: ambilightDrawerBtn.trailingAnchor, constant: 3),
            ambilightBlurBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            ambilightBlurBox.widthAnchor.constraint(equalToConstant: 30),
            ambilightBlurBox.heightAnchor.constraint(equalToConstant: 30),

            ambilightBlurBtn.leadingAnchor.constraint(equalTo: ambilightBlurBox.leadingAnchor),
            ambilightBlurBtn.trailingAnchor.constraint(equalTo: ambilightBlurBox.trailingAnchor),
            ambilightBlurBtn.topAnchor.constraint(equalTo: ambilightBlurBox.topAnchor),
            ambilightBlurBtn.bottomAnchor.constraint(equalTo: ambilightBlurBox.bottomAnchor),

            ebookDrawerBtn.leadingAnchor.constraint(equalTo: appleButtonContainer.trailingAnchor, constant: 0),
            ebookDrawerBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            ebookDrawerBtn.widthAnchor.constraint(equalToConstant: 18),
            ebookDrawerBtn.heightAnchor.constraint(equalToConstant: 30),

            ebookTTSBox.leadingAnchor.constraint(equalTo: ebookDrawerBtn.trailingAnchor, constant: 3),
            ebookTTSBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            ebookTTSBox.widthAnchor.constraint(equalToConstant: 30),
            ebookTTSBox.heightAnchor.constraint(equalToConstant: 30),

            ebookTTSBtn.leadingAnchor.constraint(equalTo: ebookTTSBox.leadingAnchor),
            ebookTTSBtn.trailingAnchor.constraint(equalTo: ebookTTSBox.trailingAnchor),
            ebookTTSBtn.topAnchor.constraint(equalTo: ebookTTSBox.topAnchor),
            ebookTTSBtn.bottomAnchor.constraint(equalTo: ebookTTSBox.bottomAnchor),

            effectsView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectsView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectsView.topAnchor.constraint(equalTo: topAnchor),
            effectsView.bottomAnchor.constraint(equalTo: bottomAnchor),

            bodyLeadingToApple,
            bodyTrailingConstraint,
            bodyTopConstraint,
            bodyBottomConstraint,

            lockPromptContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            lockPromptContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            lockPromptContainer.topAnchor.constraint(equalTo: topAnchor),
            lockPromptContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            notifBannerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            notifBannerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            notifBannerView.topAnchor.constraint(equalTo: topAnchor),
            notifBannerView.bottomAnchor.constraint(equalTo: bottomAnchor),

            smartSelectionBar.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            smartSelectionBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            smartSelectionBar.topAnchor.constraint(equalTo: topAnchor),
            smartSelectionBar.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        fnFlagsGlobalMon = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] ev in
            self?.handleFnFlagsChanged(ev)
        }
        fnFlagsLocalMon = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] ev in
            self?.handleFnFlagsChanged(ev)
            return ev
        }

        setupSmartSelectionMonitors()
        if HubSettings.shared.isNotificationBannerEnabled {
            startNotificationBannerMonitoring()
        }
    }

    private func setupSmartSelectionMonitors() {
        selectionMouseDownMon = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.selectionDragStart = CGEvent(source: nil)?.location
            self?.didDragSelect = false
        }
        selectionMouseDragMon = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            guard let self = self, let start = self.selectionDragStart,
                  let cur = CGEvent(source: nil)?.location else { return }
            if hypot(cur.x - start.x, cur.y - start.y) > 5 {
                self.didDragSelect = true
            }
        }
        selectionMouseUpMon = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] ev in
            let dragged = self?.didDragSelect ?? false
            let isDoubleClick = (ev.clickCount >= 2)
            let start = self?.selectionDragStart
            let end = CGEvent(source: nil)?.location ?? .zero
            let mid = start.map { CGPoint(x: ($0.x + end.x) * 0.5, y: ($0.y + end.y) * 0.5) } ?? end
            self?.selectionDragStart = nil
            self?.didDragSelect = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                self?.checkFrontmostSelection(allowClipboardFallback: dragged || isDoubleClick, cgPoint: mid)
            }
        }
        selectionKeyUpMon = NSEvent.addGlobalMonitorForEvents(matching: .keyUp) { [weak self] ev in
            let mods = ev.modifierFlags
            let isShiftArrow = mods.contains(.shift) && (ev.keyCode >= 123 && ev.keyCode <= 126)
            let isCmdA = mods.contains(.command) && ev.keyCode == 0
            let isCmdZ = mods.contains(.command) && ev.keyCode == 6
            let isDelete = (ev.keyCode == 51 || ev.keyCode == 117)
            if isDelete {
                DispatchQueue.main.async {
                    if self?.smartSelectionBar.isHidden == false {
                        self?.hideSmartSelectionBar()
                    }
                }
            }
            if isShiftArrow || isCmdA || isCmdZ {
                let pt = CGEvent(source: nil)?.location
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    self?.checkFrontmostSelection(allowClipboardFallback: isShiftArrow, cgPoint: pt)
                }
            }
        }
    }

    private func checkFrontmostSelection(allowClipboardFallback: Bool = false, cgPoint: CGPoint? = nil) {
        guard HubSettings.shared.isSmartSelectionEnabled, !isTouchBarLocked else {
            hideSmartSelectionBar()
            return
        }
        if !AXIsProcessTrusted() {
            if !didPromptAccessibilityThisSession {
                didPromptAccessibilityThisSession = true
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                promptAccessibilityOnce()
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
            hideSmartSelectionBar()
            return
        }
        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            hideSmartSelectionBar()
            return
        }
        let appEl = AXUIElementCreateApplication(frontApp.processIdentifier)
        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        var focusedObj: AnyObject?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focusedObj) == .success,
              let focused = focusedObj else {
            hideSmartSelectionBar()
            return
        }
        let focusedEl = focused as! AXUIElement
        var roleObj: AnyObject?
        if AXUIElementCopyAttributeValue(focusedEl, kAXRoleAttribute as CFString, &roleObj) == .success,
           let role = roleObj as? String, role == "AXSecureTextField" {
            hideSmartSelectionBar()
            return
        }
        var subroleObj: AnyObject?
        if AXUIElementCopyAttributeValue(focusedEl, kAXSubroleAttribute as CFString, &subroleObj) == .success,
           let subrole = subroleObj as? String, subrole == "AXSecureTextField" {
            hideSmartSelectionBar()
            return
        }
        var selObj: AnyObject?
        if AXUIElementCopyAttributeValue(focusedEl, kAXSelectedTextAttribute as CFString, &selObj) == .success,
           let sel = selObj as? String,
           !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showSmartSelectionBar(with: sel, cgPoint: cgPoint)
        } else if allowClipboardFallback {
            runSilentPasteboardFallback(cgPoint: cgPoint)
        } else {
            hideSmartSelectionBar()
        }
    }

    private func runSilentPasteboardFallback(cgPoint: CGPoint? = nil) {
        let pb = NSPasteboard.general
        let prevCount = pb.changeCount
        let prevString = pb.string(forType: .string)

        guard let src = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: 8, keyDown: false) else {
            hideSmartSelectionBar()
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.100) { [weak self] in
            let newCount = pb.changeCount
            let copied = pb.string(forType: .string)
            if newCount != prevCount {
                pb.clearContents()
                if let old = prevString {
                    pb.setString(old, forType: .string)
                }
            }
            if let text = copied, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, newCount != prevCount {
                self?.showSmartSelectionBar(with: text, cgPoint: cgPoint)
            } else {
                self?.hideSmartSelectionBar()
            }
        }
    }

    private func showSmartSelectionBar(with text: String, cgPoint: CGPoint? = nil) {
        let pt = cgPoint ?? CGEvent(source: nil)?.location
        smartSelectionBar.updateSelection(text, screenPoint: pt)
        if smartSelectionBar.isHidden {
            bodyContainer.isHidden = true
            smartSelectionBar.alphaValue = 0
            smartSelectionBar.isHidden = false
            HubSettings.shared.triggerHaptic(.alignment)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                self.smartSelectionBar.animator().alphaValue = 1
            }
        }
    }

    private func hideSmartSelectionBar() {
        guard !smartSelectionBar.isHidden else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            self.smartSelectionBar.animator().alphaValue = 0
        }, completionHandler: {
            self.smartSelectionBar.isHidden = true
            self.smartSelectionBar.alphaValue = 1
            self.bodyContainer.isHidden = false
            let mergeApple = (self.currentMode == .fnKeys || self.currentMode == .smartDock || self.currentMode == .ambilight || self.currentMode == .ebookReader)
            self.appleButtonContainer.layer?.maskedCorners = mergeApple
                ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
                : [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        })
    }

    func startNotificationBannerMonitoring() {
        guard notifPollTimer == nil else { return }
        notifPollTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.pollNotificationCenterBanner()
        }
    }

    func stopNotificationBannerMonitoring() {
        notifPollTimer?.invalidate()
        notifPollTimer = nil
    }

    private func pollNotificationCenterBanner() {
        guard HubSettings.shared.isNotificationBannerEnabled, AXIsProcessTrusted() else { return }
        guard let ncApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.notificationcenterui" }) else { return }
        let appEl = AXUIElementCreateApplication(ncApp.processIdentifier)
        var winsObj: AnyObject?
        guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &winsObj) == .success,
              let wins = winsObj as? [AXUIElement], !wins.isEmpty else { return }
        for win in wins {
            var texts: [String] = []
            collectAXTexts(from: win, into: &texts, limit: 4)
            guard let title = texts.first, !title.isEmpty else { continue }
            let body = texts.dropFirst().joined(separator: " ")
            let sig = "\(title)|\(body)"
            guard sig != lastNotifSignature else { return }
            lastNotifSignature = sig
            var allHints = texts
            collectAXAppHints(from: win, into: &allHints, depth: 0)
            let matchedApp = NSWorkspace.shared.runningApplications.first { app in
                guard app.activationPolicy == .regular, let name = app.localizedName, !name.isEmpty else { return false }
                return allHints.contains { $0.localizedCaseInsensitiveContains(name) }
            }
            var appIcon: NSImage? = matchedApp?.icon
            var appNamePrefix = matchedApp?.localizedName
            if appIcon == nil {
                for dir in ["/Applications", "/System/Applications"] {
                    if let files = try? FileManager.default.contentsOfDirectory(atPath: dir) {
                        for f in files where f.hasSuffix(".app") {
                            let base = (f as NSString).deletingPathExtension
                            if allHints.contains(where: { $0.localizedCaseInsensitiveContains(base) }) {
                                appIcon = NSWorkspace.shared.icon(forFile: "\(dir)/\(f)")
                                appNamePrefix = base
                                break
                            }
                        }
                    }
                    if appIcon != nil { break }
                }
            }
            let finalTitle = (appNamePrefix != nil && !title.localizedCaseInsensitiveContains(appNamePrefix!))
                ? "\(appNamePrefix!): \(title)"
                : title
            notifBannerView.show(
                icon: appIcon ?? NSImage(systemSymbolName: "bell.fill", accessibilityDescription: "Thông báo"),
                title: finalTitle,
                body: body,
                appBundleID: matchedApp?.bundleIdentifier
            )
            return
        }
    }

    private func collectAXAppHints(from el: AXUIElement, into out: inout [String], depth: Int) {
        if depth > 5 { return }
        for attr in [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute] {
            var obj: AnyObject?
            if AXUIElementCopyAttributeValue(el, attr as CFString, &obj) == .success,
               let s = obj as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(s)
            }
        }
        var childrenObj: AnyObject?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenObj) == .success,
           let children = childrenObj as? [AXUIElement] {
            for c in children {
                collectAXAppHints(from: c, into: &out, depth: depth + 1)
            }
        }
    }

    private func collectAXTexts(from el: AXUIElement, into out: inout [String], limit: Int) {
        if out.count >= limit { return }
        var roleObj: AnyObject?
        let role = (AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleObj) == .success) ? (roleObj as? String ?? "") : ""
        if role == "AXStaticText" {
            var valObj: AnyObject?
            if AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &valObj) == .success,
               let s = valObj as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(s)
            }
        }
        var childrenObj: AnyObject?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenObj) == .success,
           let children = childrenObj as? [AXUIElement] {
            for c in children {
                collectAXTexts(from: c, into: &out, limit: limit)
                if out.count >= limit { break }
            }
        }
    }

    private func handleFnFlagsChanged(_ ev: NSEvent) {
        let mods = ev.modifierFlags
        let hasOtherMods = mods.contains(.command) || mods.contains(.option) || mods.contains(.control) || mods.contains(.shift)
        let isFnDown = mods.contains(.function)
        if hasOtherMods {
            wasFnDown = false
            return
        }
        if isFnDown && !wasFnDown {
            wasFnDown = true
            let now = CACurrentMediaTime()
            if now - lastFnPressTime < 0.35 {
                lastFnPressTime = 0
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    HubSettings.shared.triggerHaptic(.levelChange)
                    if self.currentMode == .fnKeys {
                        self.setMode(self.previousModeBeforeFn, animated: true)
                    } else {
                        self.previousModeBeforeFn = self.currentMode
                        self.setMode(.fnKeys, animated: true)
                    }
                }
            } else {
                lastFnPressTime = now
            }
        } else if !isFnDown {
            wasFnDown = false
        }
    }

    private func setupAppleGestures() {
        appleButtonContainer.onTouchInteract = { [weak self] in
            self?.robotFaceView.triggerTouch()
        }
        appleButtonContainer.onSwipeAcross = { [weak self] in
            self?.robotFaceView.triggerSwipe()
        }
        appleButtonContainer.onSingleTap = { [weak self] in
            guard let self = self, !self.isTouchBarLocked else { return }
            if !self.smartSelectionBar.isHidden {
                self.hideSmartSelectionBar()
                return
            }
            if self.currentMode == .miniAppPicker {
                self.setMode(.smartDock, animated: true)
            } else {
                self.setMode(.miniAppPicker, animated: true)
            }
        }
        appleButtonContainer.onDoubleTap = { [weak self] in
            guard let self = self, !self.isTouchBarLocked else { return }
            self.isTouchBarLocked = true
            self.lockTapCount = 0
            self.updateLockDots()
            HubSettings.shared.triggerHaptic(.levelChange)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                self.appleButtonContainer.animator().alphaValue = 0
                self.bodyContainer.animator().alphaValue = 0
            }, completionHandler: {
                self.appleButtonContainer.isHidden = true
                self.bodyContainer.isHidden = true
                self.appleButtonContainer.alphaValue = 1
                self.bodyContainer.alphaValue = 1
                self.lockPromptContainer.isHidden = true
            })
        }
        appleButtonContainer.onLongPress = { [weak self] in
            guard let self = self, !self.isTouchBarLocked else { return }
            HubSettings.shared.triggerHaptic(.levelChange)
            if self.currentMode == .expandedControls {
                self.setMode(.miniAppPicker, animated: true)
            } else {
                self.setMode(.expandedControls, animated: true)
            }
        }
    }

    private func toggleMacBookFullscreen() {
        if !AXIsProcessTrusted() {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            promptAccessibilityOnce()
            return
        }
        DispatchQueue.global(qos: .userInteractive).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", "tell application \"System Events\" to keystroke \"f\" using {control down, command down}"]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try? proc.run()
            proc.waitUntilExit()
        }
    }

    private func enterHiddenButtonsMode() {
        guard !isButtonsHidden else { return }
        isButtonsHidden = true
        appleButtonContainer.isHidden = true
        bodyContainer.isHidden = true
    }

    private func exitHiddenButtonsMode() {
        guard isButtonsHidden else { return }
        isButtonsHidden = false
        appleButtonContainer.isHidden = false
        bodyContainer.isHidden = false
        setMode(.miniAppPicker, animated: true)
    }

    private func updateLockDots() {
        for (i, d) in lockDots.enumerated() {
            d.layer?.backgroundColor = (i < lockTapCount)
                ? NSColor.systemCyan.cgColor
                : NSColor(calibratedWhite: 1.0, alpha: 0.25).cgColor
        }
    }

    override func touchesBegan(with event: NSEvent) {
        if isTouchBarLocked {
            lockResetTimer?.invalidate()
            if lockPromptContainer.isHidden {
                lockTapCount = 0
                lockPromptContainer.alphaValue = 0
                lockPromptContainer.isHidden = false
                updateLockDots()
                HubSettings.shared.triggerHaptic(.alignment)
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    self.lockPromptContainer.animator().alphaValue = 1
                }
            } else {
                lockTapCount += 1
                updateLockDots()
                HubSettings.shared.triggerHaptic(.alignment)
                if lockTapCount >= 3 {
                    isTouchBarLocked = false
                    lockTapCount = 0
                    updateLockDots()
                    appleButtonContainer.alphaValue = 0
                    bodyContainer.alphaValue = 0
                    appleButtonContainer.isHidden = false
                    bodyContainer.isHidden = false
                                HubSettings.shared.triggerHaptic(.levelChange)
                    NSAnimationContext.runAnimationGroup({ ctx in
                        ctx.duration = 0.25
                        self.lockPromptContainer.animator().alphaValue = 0
                        self.appleButtonContainer.animator().alphaValue = 1
                        self.bodyContainer.animator().alphaValue = 1
                    }, completionHandler: {
                        self.lockPromptContainer.isHidden = true
                        self.lockPromptContainer.alphaValue = 1
                    })
                    return
                }
            }
            lockResetTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
                guard let self = self else { return }
                self.lockTapCount = 0
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.2
                    self.lockPromptContainer.animator().alphaValue = 0
                }, completionHandler: {
                    self.lockPromptContainer.isHidden = true
                    self.lockPromptContainer.alphaValue = 1
                    self.updateLockDots()
                })
            }
            return
        }
        if isButtonsHidden {
            HubSettings.shared.triggerHaptic(.generic)
            exitHiddenButtonsMode()
            return
        }
        super.touchesBegan(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        if isButtonsHidden {
            HubSettings.shared.triggerHaptic(.generic)
            exitHiddenButtonsMode()
            return
        }
        super.mouseDown(with: event)
    }

    func deactivateCurrentMiniApp() {
        notesView.stopActive()
        dinoView.stopActive()
        pianoView.stopActive()
        pipVideoView.stopActive()
        timerView.stopActive()
        whacAMoleView.stopActive()
        ambilightView.stopActive()
        magnifierView.stopActive()
        fnKeysView.stopActive()
        smartDockView.stopActive()
        writingToolsView.stopActive()
        ebookReaderView.stopActive()
        gesturePadView.stopActive()
        rulerView.stopActive()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            pauseAllBackgroundActivity()
        } else {
            resumeActiveBackgroundActivity()
        }
    }

    func pauseAllBackgroundActivity() {
        rgbTimer?.invalidate()
        rgbTimer = nil
        effectsView.stopAll()
        deactivateCurrentMiniApp()
    }

    func resumeActiveBackgroundActivity() {
        updateRGBState()
        reactivateCurrentMode()
    }

    private func reactivateCurrentMode() {
        switch currentMode {
        case .writingTools: writingToolsView.startActive()
        case .ebookReader: break
        case .notes: notesView.startActive()
        case .dino: dinoView.startActive()
        case .lyrics, .pipVideo: pipVideoView.startActive()
        case .piano: pianoView.startActive()
        case .timer, .pet: timerView.startActive()
        case .whacAMole: whacAMoleView.startActive()
        case .ambilight: ambilightView.startActive()
        case .magnifier: magnifierView.startActive()
        case .fnKeys: break
        default: break
        }
    }

    @objc private func toggleAmbilightDrawer() {
        HubSettings.shared.triggerHaptic(.alignment)
        isAmbilightDrawerExpanded.toggle()
        ambilightDrawerBtn.title = isAmbilightDrawerExpanded ? "◂" : "▸"
        setAppleButtonVisibleInAmbilight(true)
        ambilightAppleHideTimer?.invalidate()
        ambilightAppleHideTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
            guard let self = self, self.currentMode == .ambilight else { return }
            self.setAppleButtonVisibleInAmbilight(false)
        }
    }

    @objc private func ambilightBlurTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        let isBlur = ambilightView.toggleBlurMode()
        ambilightBlurBtn.title = isBlur ? "💧" : "💎"
        ambilightAppleHideTimer?.invalidate()
        ambilightAppleHideTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
            guard let self = self, self.currentMode == .ambilight else { return }
            self.setAppleButtonVisibleInAmbilight(false)
        }
    }

    @objc private func toggleEbookDrawer() {
        HubSettings.shared.triggerHaptic(.alignment)
        isEbookDrawerExpanded.toggle()
        ebookDrawerBtn.title = isEbookDrawerExpanded ? "◂" : "▸"
        setAppleButtonVisibleInAmbilight(true)
    }

    @objc private func ebookTTSTapped() {
        ebookReaderView.toggleTTS()
    }

    private func setAppleButtonVisibleInAmbilight(_ visible: Bool) {
        ambilightAppleHideTimer?.invalidate()
        ambilightAppleHideTimer = nil
        if !isButtonsHidden {
            appleButtonContainer.isHidden = !visible
        }
        let showBlurDrawer = visible && (currentMode == .ambilight) && !isButtonsHidden
        let showEbookDrawer = visible && (currentMode == .ebookReader) && !isButtonsHidden
        ambilightDrawerBtn.isHidden = !showBlurDrawer
        ambilightBlurBox.isHidden = !(showBlurDrawer && isAmbilightDrawerExpanded)
        ebookDrawerBtn.isHidden = !showEbookDrawer
        ebookTTSBox.isHidden = !(showEbookDrawer && isEbookDrawerExpanded)

        bodyLeadingToApple.isActive = visible && !showBlurDrawer && !showEbookDrawer
        if showBlurDrawer {
            bodyLeadingToBlurBtn.constant = isAmbilightDrawerExpanded ? 4 : -30
            bodyLeadingToBlurBtn.isActive = true
            bodyLeadingToTTSBtn.isActive = false
        } else if showEbookDrawer {
            bodyLeadingToBlurBtn.isActive = false
            bodyLeadingToTTSBtn.constant = isEbookDrawerExpanded ? 4 : -30
            bodyLeadingToTTSBtn.isActive = true
        } else {
            bodyLeadingToBlurBtn.isActive = false
            bodyLeadingToTTSBtn.isActive = false
        }
        bodyLeadingToEdge.isActive = !visible
        layoutSubtreeIfNeeded()
    }

    func setMode(_ mode: TouchBarMode, animated: Bool) {
        let wasAmbilight = (currentMode == .ambilight)
        let wasSmartDock = (currentMode == .smartDock)
        deactivateCurrentMiniApp()
        currentMode = mode
        robotFaceView.setInspectorMode(false)
        if mode == .smartDock && !wasSmartDock {
            SmartDockView.hideSystemDockForSmartDock()
        } else if mode != .smartDock && wasSmartDock {
            SmartDockView.restoreSystemDockIfNeeded()
        }
        if (mode == .ambilight) != wasAmbilight && !HubSettings.shared.isFullTouchBarEnabled {
            NotificationCenter.default.post(name: .fullTouchBarModeChanged, object: nil)
        }
        if mode == .ambilight || mode == .magnifier {
            layer?.cornerRadius = 0
            rgbLayer.cornerRadius = 6
            bodyTrailingConstraint.constant = 0
            bodyTopConstraint.constant = 0
            bodyBottomConstraint.constant = 0
            let toggleHomeTouch: () -> Void = { [weak self] in
                guard let self = self, (self.currentMode == .ambilight || self.currentMode == .magnifier) else { return }
                if !self.appleButtonContainer.isHidden {
                    self.setAppleButtonVisibleInAmbilight(false)
                } else {
                    self.setAppleButtonVisibleInAmbilight(true)
                    self.ambilightAppleHideTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
                        guard let self = self, (self.currentMode == .ambilight || self.currentMode == .magnifier) else { return }
                        self.setAppleButtonVisibleInAmbilight(false)
                    }
                }
            }
            ambilightView.onTap = toggleHomeTouch
            if magnifierView.gestureRecognizers.isEmpty {
                let magTap = NSClickGestureRecognizer(target: self, action: #selector(magnifierBarTapped))
                magTap.allowedTouchTypes = [.direct]
                magnifierView.addGestureRecognizer(magTap)
            }
            setAppleButtonVisibleInAmbilight(false)
        } else {
            let allCorners: CACornerMask = [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            layer?.cornerRadius = 0
            rgbLayer.cornerRadius = 6
            layer?.maskedCorners = allCorners
            rgbLayer.maskedCorners = allCorners
            bodyTrailingConstraint.constant = -1
            bodyTopConstraint.constant = 1
            bodyBottomConstraint.constant = -1
            setAppleButtonVisibleInAmbilight(true)
        }
        updateRGBState()

        // Animate Home Touch pill expansion for Long Press (expandedControls)
        let isExpanded = (mode == .expandedControls)
        let customName = HubSettings.shared.customAppName
        let nameFont = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
        let measuredNameWidth = (customName as NSString).size(withAttributes: [.font: nameFont]).width
        let targetWidth: CGFloat = isExpanded ? max(130, min(560, ceil(measuredNameWidth) + 78)) : 62

        let applyAppleStyle = {
            self.appleWidthConstraint.constant = targetWidth
            self.robotFaceView.isHidden = false
            self.robotCenterXConstraint.isActive = !isExpanded
            self.robotLeadingConstraint.isActive = isExpanded
            if isExpanded {
                self.appleNameView.isHidden = false
                self.appleNameView.update(text: customName)
                self.appleButtonContainer.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
                self.appleButtonContainer.layer?.borderWidth = 0.8
                self.appleButtonContainer.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
            } else {
                self.appleNameView.isHidden = true
                self.appleButtonContainer.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
                self.appleButtonContainer.layer?.borderWidth = 0.8
                self.appleButtonContainer.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
            }
            self.layoutSubtreeIfNeeded()
        }

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                ctx.allowsImplicitAnimation = true
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                applyAppleStyle()
            }
        } else {
            applyAppleStyle()
        }

        // Smooth Apple-style transition when swapping Touch Bar body view
        if animated {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.22
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bodyContainer.layer?.add(transition, forKey: "modeTransition")
        }

        // Swap body view
        activeBodyView?.removeFromSuperview()
        let mergeApple = (mode == .fnKeys || mode == .smartDock || mode == .ambilight || mode == .ebookReader)
        bodyLeadingToApple.constant = mergeApple ? 0 : 4
        bodyTopConstraint.constant = 0
        bodyBottomConstraint.constant = 0
        let hideApple = (mode == .magnifier || mode == .ambilight || mode == .piano || mode == .dino || mode == .whacAMole)
        appleButtonContainer.layer?.maskedCorners = mergeApple
            ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]

        let nextView: NSView
        switch mode {
        case .writingTools:
            nextView = writingToolsView
            writingToolsView.startActive()
        case .ebookReader:
            nextView = ebookReaderView
        case .gesturePad:
            nextView = gesturePadView
        case .ruler:
            nextView = rulerView
        case .fileShelf:
            fileShelfView.reloadFiles()
            nextView = fileShelfView
        case .miniAppPicker:
            nextView = pickerView
        case .smartDock:
            smartDockView.reloadApps()
            smartDockView.startActive()
            nextView = smartDockView
        case .expandedControls:
            expandedControlsView.refreshStates()
            nextView = expandedControlsView
        case .notes:
            nextView = notesView
            notesView.startActive()
        case .dino:
            nextView = dinoView
            dinoView.startActive()
        case .lyrics, .pipVideo:
            nextView = pipVideoView
            pipVideoView.startActive()
        case .piano:
            nextView = pianoView
            pianoView.startActive()
        case .timer, .pet:
            nextView = timerView
            timerView.startActive()
        case .whacAMole:
            nextView = whacAMoleView
            whacAMoleView.startActive()
        case .ambilight:
            nextView = ambilightView
            ambilightView.startActive()
        case .magnifier:
            nextView = magnifierView
            magnifierView.startActive()
        case .fnKeys:
            nextView = fnKeysView
        }

        nextView.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(nextView)
        NSLayoutConstraint.activate([
            nextView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            nextView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            nextView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            nextView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor)
        ])
        activeBodyView = nextView
    }


    // MARK: - RGB Background

    private func setupNotifications() {
        NotificationCenter.default.addObserver(self, selector: #selector(handleRGBChanged), name: .rgbModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleRGBChanged), name: .bgEffectModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleTogglesChanged), name: .autoStartModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleTogglesChanged), name: .hapticModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handlePetChanged), name: .petModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleCustomAppNameChanged), name: .customAppNameChanged, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(handleScreenSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(handleScreenWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    @objc private func handleScreenSleep() {
        pauseAllBackgroundActivity()
    }

    @objc private func handleScreenWake() {
        if window != nil {
            resumeActiveBackgroundActivity()
        }
    }

    @objc private func handlePetChanged() {
        expandedControlsView.refreshStates()
    }

    @objc private func handleRGBChanged() {
        updateRGBState()
        expandedControlsView.refreshStates()
    }

    @objc private func handleTogglesChanged() {
        expandedControlsView.refreshStates()
    }

    @objc private func handleCustomAppNameChanged() {
        setMode(currentMode, animated: true)
    }

    @objc private func magnifierBarTapped() {
        guard currentMode == .magnifier else { return }
        if !appleButtonContainer.isHidden {
            setAppleButtonVisibleInAmbilight(false)
        } else {
            setAppleButtonVisibleInAmbilight(true)
            ambilightAppleHideTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
                guard let self = self, self.currentMode == .magnifier else { return }
                self.setAppleButtonVisibleInAmbilight(false)
            }
        }
    }

    private func updateRGBState() {
        let enabled = HubSettings.shared.isRGBEnabled && (currentMode != .ambilight) && (currentMode != .magnifier)
        let mode = HubSettings.shared.bgEffectMode
        if enabled && mode == .rgb {
            effectsView.stopAll()
            rgbLayer.opacity = 0.92
            if rgbTimer == nil && window != nil {
                rgbTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
                    guard let self = self else { return }
                    self.rgbPhase = (self.rgbPhase + 0.011).truncatingRemainder(dividingBy: 1.0)
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.rgbLayer.colors = self.makeRGBColors(phase: self.rgbPhase)
                    CATransaction.commit()
                }
            }
        } else if enabled {
            rgbTimer?.invalidate()
            rgbTimer = nil
            rgbLayer.opacity = 0.0
            effectsView.setMode(mode, enabled: window != nil)
        } else {
            rgbTimer?.invalidate()
            rgbTimer = nil
            rgbLayer.opacity = 0.0
            effectsView.stopAll()
        }
    }

    private func makeRGBColors(phase: CGFloat) -> [CGColor] {
        let stops: [CGFloat] = [0.0, 0.16, 0.33, 0.5, 0.66, 0.83, 1.0]
        return stops.map { s in
            let hue = (s + phase).truncatingRemainder(dividingBy: 1.0)
            return NSColor(calibratedHue: hue, saturation: 1.0, brightness: 0.95, alpha: 1.0).cgColor
        }
    }
}

// MARK: - Tappable Paste Box

private final class TappablePasteBox: NSView {
    var onTap: (() -> Void)?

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
        onTap?()
    }

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }
}

// MARK: - WritingToolsView (Swipeable Emojis + Dynamic Clipboard)

final class WritingToolsView: NSView {
    private let clockLabel = NSTextField(labelWithString: "00:00:00")

    private let micCap = NSView()
    private let micIconView = NSImageView()
    private let micTimerLabel = NSTextField(labelWithString: "")
    private let micBtn = NSButton()
    private var micWidthConstraint: NSLayoutConstraint!
    private let voiceDictation = VoiceDictationController()

    private let plainPasteCap = NSView()
    private let plainPasteBtn = NSButton()
    private var isAutoPlainPasteEnabled = false
    private var plainPasteTimer: Timer?
    private var lastPasteChangeCount: Int = NSPasteboard.general.changeCount
    private var plainPasteStartTime: TimeInterval = 0

    private let ocrCap = NSView()
    private let ocrBtn = NSButton()

    private let emojiClip = NSView()
    private let emojiStack = NSStackView()
    private var emojiLeadingConstraint: NSLayoutConstraint!
    private var emojiPanStart: CGFloat = 0
    private var emojiLastTouchX: CGFloat = 0

    private let pasteBox = TappablePasteBox()
    private let pasteImageView = NSImageView()
    private let pasteLabel = NSTextField(labelWithString: "")
    private var pasteLabelLeadingConstraint: NSLayoutConstraint!

    private let centerContainer = NSView()
    private let countdownLabel = NSTextField(labelWithString: "17:30")
    private let progressTrack = NSView()
    private let progressFill = NSView()
    private var progressFillWidth: NSLayoutConstraint!
    private var currentRatio: CGFloat = 0.0

    private var timer: Timer?
    private let emojis = ["😂", "❤️", "🔥", "😭", "🥰", "👍", "🎉", "✨", "🙏", "😎", "🤣", "🥹", "💯", "👀", "🙌", "🥳"]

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

        clockLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .bold)
        clockLabel.textColor = .white
        clockLabel.setContentHuggingPriority(.required, for: .horizontal)
        clockLabel.translatesAutoresizingMaskIntoConstraints = false

        // Swipeable Emoji Strip (borderless clip container)
        emojiClip.wantsLayer = true
        emojiClip.layer?.masksToBounds = true
        emojiClip.allowedTouchTypes = [.direct]
        emojiClip.translatesAutoresizingMaskIntoConstraints = false

        let emojiPan = NSPanGestureRecognizer(target: self, action: #selector(handleEmojiPan(_:)))
        emojiPan.allowedTouchTypes = [.direct]
        emojiClip.addGestureRecognizer(emojiPan)

        emojiStack.orientation = .horizontal
        emojiStack.spacing = 4
        emojiStack.translatesAutoresizingMaskIntoConstraints = false
        emojiClip.addSubview(emojiStack)
        emojiLeadingConstraint = emojiStack.leadingAnchor.constraint(equalTo: emojiClip.leadingAnchor, constant: 0)

        for (idx, em) in emojis.enumerated() {
            let btn = NSButton(title: em, target: self, action: #selector(emojiTapped(_:)))
            btn.tag = idx
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.backgroundColor = NSColor.clear.cgColor
            btn.layer?.cornerRadius = 5
            btn.font = NSFont.systemFont(ofSize: 28)
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.widthAnchor.constraint(equalToConstant: 36).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 30).isActive = true
            emojiStack.addArrangedSubview(btn)
        }

        // Dynamic Clipboard (Paste) box — hidden when empty, hugs short text, expands up to 210pt
        pasteBox.wantsLayer = true
        pasteBox.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.68).cgColor
        pasteBox.layer?.cornerRadius = 5
        pasteBox.layer?.borderWidth = 0.6
        pasteBox.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
        pasteBox.setContentHuggingPriority(.required, for: .horizontal)
        pasteBox.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pasteBox.translatesAutoresizingMaskIntoConstraints = false

        pasteBox.onTap = { [weak self] in
            self?.pasteBoxTapped()
        }

        pasteImageView.wantsLayer = true
        pasteImageView.layer?.cornerRadius = 3.5
        pasteImageView.layer?.masksToBounds = true
        pasteImageView.imageScaling = .scaleProportionallyUpOrDown
        pasteImageView.isHidden = true
        pasteImageView.translatesAutoresizingMaskIntoConstraints = false
        pasteBox.addSubview(pasteImageView)

        pasteLabel.font = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
        pasteLabel.textColor = NSColor(calibratedWhite: 0.92, alpha: 1.0)
        pasteLabel.lineBreakMode = .byTruncatingTail
        pasteLabel.setContentHuggingPriority(.required, for: .horizontal)
        pasteLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pasteLabel.translatesAutoresizingMaskIntoConstraints = false
        pasteBox.addSubview(pasteLabel)

        centerContainer.wantsLayer = true
        centerContainer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        centerContainer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        centerContainer.translatesAutoresizingMaskIntoConstraints = false

        countdownLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        countdownLabel.textColor = NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.48, alpha: 1.0)
        countdownLabel.setContentHuggingPriority(.required, for: .horizontal)
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false

        progressTrack.wantsLayer = true
        progressTrack.layer?.backgroundColor = NSColor(calibratedWhite: 0.18, alpha: 0.75).cgColor
        progressTrack.layer?.cornerRadius = 4.5
        progressTrack.layer?.borderWidth = 0.6
        progressTrack.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
        progressTrack.translatesAutoresizingMaskIntoConstraints = false

        progressFill.wantsLayer = true
        progressFill.layer?.backgroundColor = NSColor.systemOrange.cgColor
        progressFill.layer?.cornerRadius = 4.5
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)

        centerContainer.addSubview(countdownLabel)
        centerContainer.addSubview(progressTrack)

        // Quick Voice Note (Dictate) button — FnKeysView cap + centered icon + transparent NSButton
        micCap.wantsLayer = true
        micCap.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        micCap.layer?.cornerRadius = 6
        micCap.layer?.borderWidth = 0.8
        micCap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        micCap.translatesAutoresizingMaskIntoConstraints = false

        if let micImg = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Dictate") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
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

        let micLongPress = NSPressGestureRecognizer(target: self, action: #selector(micLongPressed(_:)))
        micLongPress.allowedTouchTypes = [.direct]
        micLongPress.minimumPressDuration = 0.5
        micCap.addGestureRecognizer(micLongPress)

        voiceDictation.onStateChanged = { [weak self] isRecording, elapsed in
            self?.updateMicButtonUI(isRecording: isRecording, elapsed: elapsed)
        }

        addSubview(micCap)
        addSubview(plainPasteCap)
        addSubview(ocrCap)
        addSubview(emojiClip)
        addSubview(pasteBox)

        plainPasteCap.wantsLayer = true
        plainPasteCap.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        plainPasteCap.layer?.cornerRadius = 6
        plainPasteCap.layer?.borderWidth = 0.8
        plainPasteCap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        plainPasteCap.translatesAutoresizingMaskIntoConstraints = false

        let ppImg = NSImage(systemSymbolName: "doc.plaintext", accessibilityDescription: "Auto Plain Paste")
        let ppCfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let ppIV = NSImageView(image: ppImg?.withSymbolConfiguration(ppCfg) ?? ppImg ?? NSImage())
        ppIV.contentTintColor = .white
        ppIV.translatesAutoresizingMaskIntoConstraints = false
        plainPasteCap.addSubview(ppIV)

        plainPasteBtn.title = ""
        plainPasteBtn.isBordered = false
        plainPasteBtn.toolTip = "Tự động lọc định dạng chữ (Auto Plain Paste)"
        plainPasteBtn.target = self
        plainPasteBtn.action = #selector(plainPasteTapped)
        plainPasteBtn.translatesAutoresizingMaskIntoConstraints = false
        plainPasteCap.addSubview(plainPasteBtn)

        ocrCap.wantsLayer = true
        ocrCap.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        ocrCap.layer?.cornerRadius = 6
        ocrCap.layer?.borderWidth = 0.8
        ocrCap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        ocrCap.translatesAutoresizingMaskIntoConstraints = false

        let ocrImg = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: "Screen OCR")
        let ocrCfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        let ocrIV = NSImageView(image: ocrImg?.withSymbolConfiguration(ocrCfg) ?? ocrImg ?? NSImage())
        ocrIV.contentTintColor = .white
        ocrIV.translatesAutoresizingMaskIntoConstraints = false
        ocrCap.addSubview(ocrIV)

        ocrBtn.title = ""
        ocrBtn.isBordered = false
        ocrBtn.toolTip = "Quét chữ từ màn hình (Screen OCR)"
        ocrBtn.target = self
        ocrBtn.action = #selector(screenOCRTapped)
        ocrBtn.translatesAutoresizingMaskIntoConstraints = false
        ocrCap.addSubview(ocrBtn)
        NotificationCenter.default.addObserver(forName: Notification.Name("com.supertouchbar.triggerOCR"), object: nil, queue: .main) { [weak self] _ in
            self?.screenOCRTapped()
        }

        NSLayoutConstraint.activate([
            ocrIV.centerXAnchor.constraint(equalTo: ocrCap.centerXAnchor),
            ocrIV.centerYAnchor.constraint(equalTo: ocrCap.centerYAnchor),
            ocrBtn.leadingAnchor.constraint(equalTo: ocrCap.leadingAnchor),
            ocrBtn.trailingAnchor.constraint(equalTo: ocrCap.trailingAnchor),
            ocrBtn.topAnchor.constraint(equalTo: ocrCap.topAnchor),
            ocrBtn.bottomAnchor.constraint(equalTo: ocrCap.bottomAnchor)
        ])

        progressFillWidth = progressFill.widthAnchor.constraint(equalToConstant: 12)
        pasteLabelLeadingConstraint = pasteLabel.leadingAnchor.constraint(equalTo: pasteBox.leadingAnchor, constant: 7)
        pasteLabelLeadingConstraint.isActive = true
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

            plainPasteCap.leadingAnchor.constraint(equalTo: micCap.trailingAnchor, constant: 6),
            plainPasteCap.centerYAnchor.constraint(equalTo: centerYAnchor),
            plainPasteCap.widthAnchor.constraint(equalToConstant: 30),
            plainPasteCap.heightAnchor.constraint(equalToConstant: 30),

            ppIV.centerXAnchor.constraint(equalTo: plainPasteCap.centerXAnchor),
            ppIV.centerYAnchor.constraint(equalTo: plainPasteCap.centerYAnchor),

            plainPasteBtn.leadingAnchor.constraint(equalTo: plainPasteCap.leadingAnchor),
            plainPasteBtn.trailingAnchor.constraint(equalTo: plainPasteCap.trailingAnchor),
            plainPasteBtn.topAnchor.constraint(equalTo: plainPasteCap.topAnchor),
            plainPasteBtn.bottomAnchor.constraint(equalTo: plainPasteCap.bottomAnchor),

            ocrCap.leadingAnchor.constraint(equalTo: plainPasteCap.trailingAnchor, constant: 6),
            ocrCap.centerYAnchor.constraint(equalTo: centerYAnchor),
            ocrCap.widthAnchor.constraint(equalToConstant: 30),
            ocrCap.heightAnchor.constraint(equalToConstant: 30),

            emojiClip.leadingAnchor.constraint(equalTo: ocrCap.trailingAnchor, constant: 8),
            emojiClip.centerYAnchor.constraint(equalTo: centerYAnchor),
            emojiClip.widthAnchor.constraint(equalToConstant: 210),
            emojiClip.heightAnchor.constraint(equalToConstant: 30),

            emojiLeadingConstraint,
            emojiStack.centerYAnchor.constraint(equalTo: emojiClip.centerYAnchor),

            pasteBox.leadingAnchor.constraint(equalTo: emojiClip.trailingAnchor, constant: 8),
            pasteBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            pasteBox.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            pasteBox.heightAnchor.constraint(equalToConstant: 28),

            pasteImageView.leadingAnchor.constraint(equalTo: pasteBox.leadingAnchor, constant: 6),
            pasteImageView.centerYAnchor.constraint(equalTo: pasteBox.centerYAnchor),
            pasteImageView.widthAnchor.constraint(equalToConstant: 14),
            pasteImageView.heightAnchor.constraint(equalToConstant: 14),

            pasteLabel.trailingAnchor.constraint(equalTo: pasteBox.trailingAnchor, constant: -7),
            pasteLabel.centerYAnchor.constraint(equalTo: pasteBox.centerYAnchor)
        ])
    }

    @objc private func plainPasteTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        isAutoPlainPasteEnabled.toggle()
        if isAutoPlainPasteEnabled {
            startPlainPasteMonitor()
        } else {
            stopPlainPasteMonitor()
        }
    }

    @objc private func screenOCRTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        let prevCount = NSPasteboard.general.changeCount
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-i", "-c"]
            try? proc.run()
            proc.waitUntilExit()

            guard NSPasteboard.general.changeCount != prevCount,
                  let img = NSImage(pasteboard: .general),
                  let cgImg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }

            let req = VNRecognizeTextRequest { request, _ in
                guard let obs = request.results as? [VNRecognizedTextObservation] else { return }
                let text = obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                guard !text.isEmpty else { return }
                DispatchQueue.main.async {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    HubSettings.shared.triggerHaptic(.levelChange)
                }
            }
            req.recognitionLanguages = ["vi-VN", "en-US"]
            req.recognitionLevel = .accurate
            let handler = VNImageRequestHandler(cgImage: cgImg, options: [:])
            try? handler.perform([req])
        }
    }

    private func stripRichTextFromPasteboard() {
        let pb = NSPasteboard.general
        guard let types = pb.types else { return }
        let hasImageOrFile = types.contains(.png) || types.contains(.tiff) || types.contains(.fileURL)
        let hasRich = types.contains(.rtf) || types.contains(.html) || types.contains(.rtfd)
        if !hasImageOrFile && hasRich && types.contains(.string),
           let plain = pb.string(forType: .string) {
            pb.clearContents()
            pb.setString(plain, forType: .string)
        }
    }

    private func startPlainPasteMonitor() {
        plainPasteTimer?.invalidate()
        stripRichTextFromPasteboard()
        lastPasteChangeCount = NSPasteboard.general.changeCount
        plainPasteStartTime = CACurrentMediaTime()
        let t = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, self.isAutoPlainPasteEnabled else { return }
            let idle = min(
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved),
                CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            )
            if idle >= 55.0 {
                self.isAutoPlainPasteEnabled = false
                self.stopPlainPasteMonitor()
                return
            }
            let pb = NSPasteboard.general
            if pb.changeCount != self.lastPasteChangeCount {
                self.stripRichTextFromPasteboard()
                self.lastPasteChangeCount = pb.changeCount
            }
        }
        t.tolerance = 0.25
        plainPasteTimer = t
        updatePlainPasteUI()
    }

    private func stopPlainPasteMonitor() {
        plainPasteTimer?.invalidate()
        plainPasteTimer = nil
        updatePlainPasteUI()
    }

    private func updatePlainPasteUI() {
        if isAutoPlainPasteEnabled {
            plainPasteCap.layer?.backgroundColor = NSColor(calibratedWhite: 0.36, alpha: 0.92).cgColor
            plainPasteCap.layer?.borderColor = NSColor(calibratedWhite: 0.72, alpha: 0.75).cgColor
        } else {
            plainPasteCap.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
            plainPasteCap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        }
    }

    @objc private func micBtnTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        // Trigger macOS Dictation (Fn key twice)
        for i in 0..<2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.08) {
                let down = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: true)
                let up = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: false)
                down?.post(tap: .cghidEventTap)
                up?.post(tap: .cghidEventTap)
            }
        }
    }

    @objc private func micLongPressed(_ gr: NSPressGestureRecognizer) {
        guard gr.state == .began else { return }
        HubSettings.shared.triggerHaptic(.alignment)
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Siri.app"))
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

    @objc private func handleEmojiPan(_ gesture: NSPanGestureRecognizer) {
        let minOffset = min(0, emojiClip.bounds.width - emojiStack.fittingSize.width)
        switch gesture.state {
        case .began:
            emojiPanStart = emojiLeadingConstraint.constant
        case .changed:
            let dx = gesture.translation(in: emojiClip).x
            emojiLeadingConstraint.constant = max(minOffset, min(0, emojiPanStart + dx))
        default:
            break
        }
    }

    @objc private func emojiTapped(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < emojis.count else { return }
        let em = emojis[sender.tag]
        HubSettings.shared.triggerHaptic(.alignment)
        typeUnicodeString(em)
    }

    private func typeUnicodeString(_ str: String) {
        let utf16 = Array(str.utf16)
        if AXIsProcessTrusted() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                let src = CGEventSource(stateID: .hidSystemState)
                let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true)
                let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false)
                down?.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                up?.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                down?.post(tap: .cghidEventTap)
                up?.post(tap: .cghidEventTap)
            }
        } else {
            let pb = NSPasteboard.general
            let prev = pb.string(forType: .string)
            pb.clearContents()
            pb.setString(str, forType: .string)
            simulateCmdV()
            if let prev = prev {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    pb.clearContents()
                    pb.setString(prev, forType: .string)
                }
            }
        }
    }

    @objc private func pasteBoxTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        simulateCmdV()
    }

    private func simulateCmdV() {
        if AXIsProcessTrusted() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                let src = CGEventSource(stateID: .hidSystemState)
                let vDown = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)
                vDown?.flags = .maskCommand
                let vUp = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
                vUp?.flags = .maskCommand
                vDown?.post(tap: .cghidEventTap)
                vUp?.post(tap: .cghidEventTap)
            }
        } else {
            DispatchQueue.global(qos: .userInteractive).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", "tell application \"System Events\" to keystroke \"v\" using command down"]
                proc.standardOutput = Pipe()
                proc.standardError = Pipe()
                try? proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus != 0 {
                    DispatchQueue.main.async {
                        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                        promptAccessibilityOnce()
                    }
                }
            }
        }
    }

    override func layout() {
        super.layout()
        updateProgressFillWidth()
    }

    private func updateProgressFillWidth() {
        let trackW = max(12, progressTrack.bounds.width)
        progressFillWidth.constant = max(6, trackW * currentRatio)
    }

    func startActive() {
        updateStatus()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.updateStatus()
        }
    }

    func stopActive() {
        timer?.invalidate()
        timer = nil
        voiceDictation.cancelRecording()
        if isAutoPlainPasteEnabled {
            isAutoPlainPasteEnabled = false
            stopPlainPasteMonitor()
        }
    }

    private func updateStatus() {
        let now = Date()
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HH:mm:ss"
        clockLabel.stringValue = timeFmt.string(from: now)

        if let clip = NSPasteboard.general.string(forType: .string)?
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !clip.isEmpty {
            pasteBox.isHidden = false
            if let sym = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Paste") {
                let cfg = NSImage.SymbolConfiguration(pointSize: 7, weight: .medium)
                pasteImageView.image = sym.withSymbolConfiguration(cfg) ?? sym
                pasteImageView.contentTintColor = .white
                pasteImageView.isHidden = false
                pasteLabelLeadingConstraint.constant = 24
            } else {
                pasteImageView.isHidden = true
                pasteLabelLeadingConstraint.constant = 7
            }
            pasteLabel.isHidden = false
            pasteLabel.stringValue = clip
        } else if let img = NSPasteboard.general.readObjects(forClasses: [NSImage.self], options: nil)?.first as? NSImage {
            pasteBox.isHidden = false
            pasteImageView.image = img
            pasteImageView.isHidden = false
            pasteLabel.isHidden = false
            pasteLabelLeadingConstraint.constant = 38
            pasteLabel.stringValue = "Ảnh"
        } else {
            pasteBox.isHidden = true
            pasteImageView.isHidden = true
            pasteLabel.stringValue = ""
        }

        let cal = Calendar.current
        var startComp = cal.dateComponents([.year, .month, .day], from: now)
        startComp.hour = 8
        startComp.minute = 30
        startComp.second = 0

        var endComp = cal.dateComponents([.year, .month, .day], from: now)
        endComp.hour = 17
        endComp.minute = 30
        endComp.second = 0

        if let start = cal.date(from: startComp), let end = cal.date(from: endComp) {
            let total = end.timeIntervalSince(start)
            let remaining = end.timeIntervalSince(now)
            if remaining <= 0 {
                countdownLabel.stringValue = "🎉 17:30!"
                currentRatio = 1.0
                progressFill.layer?.backgroundColor = NSColor.systemGreen.cgColor
            } else {
                let hrs = Int(remaining) / 3600
                let mins = (Int(remaining) % 3600) / 60
                let secs = Int(remaining) % 60
                countdownLabel.stringValue = String(format: "%02d:%02d:%02d", hrs, mins, secs)
                let elapsed = max(0, min(total, now.timeIntervalSince(start)))
                currentRatio = CGFloat(elapsed / total)
                progressFill.layer?.backgroundColor = currentRatio > 0.8 ? NSColor.systemGreen.cgColor : NSColor.systemOrange.cgColor
            }
            updateProgressFillWidth()
        }
    }
}

// MARK: - MiniAppPickerView (Single Tap)

final class MiniAppPickerView: NSView {
    var onSelectMode: ((TouchBarMode) -> Void)?

    private var priorityItems: [(symbol: String, mode: TouchBarMode, key: String)] = []
    private var secondaryItems: [(symbol: String, mode: TouchBarMode, key: String)] = []

    private static let defaultSecondary: [(symbol: String, mode: TouchBarMode, key: String)] = [
        ("pianokeys", .piano, "piano"),
        ("hare", .dino, "dino"),
        ("gamecontroller", .whacAMole, "whacAMole")
    ]
    private var isMoreExpanded = false
    private let stack = NSStackView()
    private let orderDefaultsKey = "AppleTouchBarHub.MiniAppPriorityOrder"
    private var draggingIndex: Int? = nil

    private static let defaultPriority: [(symbol: String, mode: TouchBarMode, key: String)] = [
        ("hand.draw", .gesturePad, "gesturePad"),
        ("play.rectangle", .pipVideo, "pipVideo"),
        ("keyboard", .fnKeys, "fnKeys"),
        ("note.text", .notes, "notes"),
        ("tray.and.arrow.down.fill", .fileShelf, "fileShelf"),
        ("book.pages", .ebookReader, "ebookReader"),
        ("tv", .ambilight, "ambilight"),
        ("magnifyingglass", .magnifier, "magnifier"),
        ("timer", .timer, "timer"),
        ("ruler", .ruler, "ruler")
    ]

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

        loadPriorityOrder()
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        let docView = NSView()
        docView.translatesAutoresizingMaskIntoConstraints = false

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stack)
        scrollView.documentView = docView

        let press = NSPressGestureRecognizer(target: self, action: #selector(handleReorderPress(_:)))
        press.allowedTouchTypes = [.direct]
        press.minimumPressDuration = 0.45
        stack.addGestureRecognizer(press)

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            docView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),

            stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: docView.centerYAnchor),
            stack.heightAnchor.constraint(equalToConstant: 30)
        ])

        rebuildStack()
    }

    private func loadPriorityOrder() {
        let allItems = Self.defaultPriority + Self.defaultSecondary
        let secKey = "MiniAppPickerSecondaryOrder"
        if let savedPri = UserDefaults.standard.stringArray(forKey: orderDefaultsKey) {
            var pri: [(symbol: String, mode: TouchBarMode, key: String)] = []
            for k in savedPri {
                if let match = allItems.first(where: { $0.key == k }), !pri.contains(where: { $0.key == k }) {
                    pri.append(match)
                }
            }
            var sec: [(symbol: String, mode: TouchBarMode, key: String)] = []
            if let savedSec = UserDefaults.standard.stringArray(forKey: secKey) {
                for k in savedSec {
                    if let match = allItems.first(where: { $0.key == k }),
                       !pri.contains(where: { $0.key == k }),
                       !sec.contains(where: { $0.key == k }) {
                        sec.append(match)
                    }
                }
            }
            for item in allItems where !pri.contains(where: { $0.key == item.key }) && !sec.contains(where: { $0.key == item.key }) {
                if Self.defaultSecondary.contains(where: { $0.key == item.key }) {
                    sec.append(item)
                } else {
                    pri.append(item)
                }
            }
            priorityItems = pri
            secondaryItems = sec
        } else {
            priorityItems = Self.defaultPriority
            secondaryItems = Self.defaultSecondary
        }
    }

    private func savePriorityOrder() {
        UserDefaults.standard.set(priorityItems.map { $0.key }, forKey: orderDefaultsKey)
        UserDefaults.standard.set(secondaryItems.map { $0.key }, forKey: "MiniAppPickerSecondaryOrder")
    }

    private func rebuildStack() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for (index, item) in priorityItems.enumerated() {
            let box = makeIconBox(symbol: item.symbol, tag: index, action: #selector(itemTapped(_:)))
            stack.addArrangedSubview(box)
        }

        // More 📁 folder button
        let moreSym = isMoreExpanded ? "folder.badge.minus" : "folder.fill"
        let moreBox = makeIconBox(symbol: moreSym, tag: -1, action: #selector(moreFolderTapped))
        stack.addArrangedSubview(moreBox)

        if isMoreExpanded {
            for (sIdx, item) in secondaryItems.enumerated() {
                let box = makeIconBox(symbol: item.symbol, tag: 1000 + sIdx, action: #selector(itemTapped(_:)))
                stack.addArrangedSubview(box)
            }
        }
    }

    private func makeIconBox(symbol: String, tag: Int, action: Selector) -> NSView {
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
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            let iv = NSImageView(image: img.withSymbolConfiguration(cfg) ?? img)
            iv.contentTintColor = .white
            iv.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(iv)
            NSLayoutConstraint.activate([
                iv.centerXAnchor.constraint(equalTo: box.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: box.centerYAnchor)
            ])
        }

        let btn = NSButton(title: "", target: self, action: action)
        btn.tag = tag
        btn.isBordered = false
        btn.isTransparent = true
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

    @objc private func moreFolderTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        isMoreExpanded.toggle()
        rebuildStack()
    }

    @objc private func handleReorderPress(_ gr: NSPressGestureRecognizer) {
        let folderIdx = priorityItems.count
        let locInStack = gr.location(in: stack)
        switch gr.state {
        case .began:
            if let idx = stack.arrangedSubviews.firstIndex(where: { $0.frame.contains(locInStack) }), idx != folderIdx {
                draggingIndex = idx
                HubSettings.shared.triggerHaptic(.levelChange)
            }
        case .changed:
            guard let curIdx = draggingIndex else { return }
            for (targetIdx, sub) in stack.arrangedSubviews.enumerated() where targetIdx != curIdx && targetIdx != folderIdx {
                if sub.frame.contains(locInStack) {
                    let moved: (symbol: String, mode: TouchBarMode, key: String)
                    if curIdx < folderIdx {
                        moved = priorityItems.remove(at: curIdx)
                    } else {
                        let sIdx = curIdx - folderIdx - 1
                        guard sIdx >= 0 && sIdx < secondaryItems.count else { break }
                        moved = secondaryItems.remove(at: sIdx)
                    }

                    let newStackIdx: Int
                    if targetIdx < folderIdx {
                        let insertIdx = min(targetIdx, priorityItems.count)
                        priorityItems.insert(moved, at: insertIdx)
                        newStackIdx = insertIdx
                    } else {
                        let newFolderIdx = priorityItems.count
                        let sTarget = max(0, min(targetIdx - newFolderIdx - 1, secondaryItems.count))
                        secondaryItems.insert(moved, at: sTarget)
                        newStackIdx = newFolderIdx + 1 + sTarget
                    }

                    draggingIndex = newStackIdx
                    savePriorityOrder()
                    HubSettings.shared.triggerHaptic(.generic)
                    rebuildStack()
                    break
                }
            }
        case .ended, .cancelled, .failed:
            draggingIndex = nil
            rebuildStack()
        default:
            break
        }
    }

    @objc private func itemTapped(_ sender: NSButton) {
        HubSettings.shared.triggerHaptic(.levelChange)
        if sender.tag >= 1000 {
            let sIdx = sender.tag - 1000
            if sIdx >= 0 && sIdx < secondaryItems.count {
                onSelectMode?(secondaryItems[sIdx].mode)
            }
        } else if sender.tag >= 0 && sender.tag < priorityItems.count {
            onSelectMode?(priorityItems[sender.tag].mode)
        }
    }
}

// MARK: - FnKeysView (F1-F12 Mechanical 3-Cluster Liquid Glass Bar)

final class FnKeysView: NSView {
    private struct FnKeySpec {
        let label: String
        let symbol: String
        let keyCode: CGKeyCode
    }

    private let specs: [FnKeySpec] = [
        FnKeySpec(label: "F1",  symbol: "sun.min",           keyCode: 122),
        FnKeySpec(label: "F2",  symbol: "sun.max",           keyCode: 120),
        FnKeySpec(label: "F3",  symbol: "rectangle.3.group", keyCode: 99),
        FnKeySpec(label: "F4",  symbol: "magnifyingglass",   keyCode: 118),
        FnKeySpec(label: "F5",  symbol: "mic",               keyCode: 96),
        FnKeySpec(label: "F6",  symbol: "moon",              keyCode: 97),
        FnKeySpec(label: "F7",  symbol: "backward",          keyCode: 98),
        FnKeySpec(label: "F8",  symbol: "playpause",         keyCode: 100),
        FnKeySpec(label: "F9",  symbol: "forward",           keyCode: 101),
        FnKeySpec(label: "F10", symbol: "speaker.slash",     keyCode: 109),
        FnKeySpec(label: "F11", symbol: "speaker.wave.1",    keyCode: 103),
        FnKeySpec(label: "F12", symbol: "speaker.wave.3",    keyCode: 111)
    ]

    private var keyCaps: [NSView] = []
    private var glowLayers: [CALayer] = []
    private var keyLockBadges: [NSImageView] = []
    private var lockedKeyIndex: Int? = nil
    private var activeIndex: Int? = nil
    private var lastTapIndex: Int? = nil
    private var lastTapTime: CFTimeInterval = 0

    private var isModifiersExpanded = false
    private var stickyCtrl = false
    private var stickyOpt = false
    private var stickyCmd = false
    private var stickyShift = false
    private var lockedModifiers: [Bool] = [false, false, false, false]
    private var modLockBadges: [NSImageView] = []
    private var lastModTapIndex: Int? = nil
    private var lastModTapTime: CFTimeInterval = 0
    private var stickyEventTap: CFMachPort? = nil
    private var stickyRunLoopSource: CFRunLoopSource? = nil
    private var heldModifierIndex: Int? = nil
    private var isModifierHeld = false
    private var modifierWasActiveOnDown = false
    private var holdModifierTimer: Timer? = nil

    private let drawerToggleBtn = NSButton()
    private let accessToastLabel = NSTextField(labelWithString: "")
    private let ctrlBtn = NSButton()
    private let optBtn = NSButton()
    private let cmdBtn = NSButton()
    private let shiftBtn = NSButton()
    private let modifiersStack = NSStackView()
    private let rootStack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        allowedTouchTypes = [.direct]

        drawerToggleBtn.title = "▸"
        drawerToggleBtn.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        drawerToggleBtn.isBordered = false
        drawerToggleBtn.wantsLayer = true
        drawerToggleBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        drawerToggleBtn.layer?.cornerRadius = 6
        drawerToggleBtn.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        drawerToggleBtn.layer?.borderWidth = 0.8
        drawerToggleBtn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        drawerToggleBtn.contentTintColor = .white
        drawerToggleBtn.target = self
        drawerToggleBtn.action = #selector(toggleModifiersDrawer)
        drawerToggleBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(drawerToggleBtn)

        accessToastLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        accessToastLabel.textColor = .white
        accessToastLabel.backgroundColor = NSColor(calibratedRed: 0.82, green: 0.20, blue: 0.14, alpha: 0.98)
        accessToastLabel.isBezeled = false
        accessToastLabel.drawsBackground = true
        accessToastLabel.alignment = .center
        accessToastLabel.wantsLayer = true
        accessToastLabel.layer?.cornerRadius = 6
        accessToastLabel.layer?.masksToBounds = true
        accessToastLabel.layer?.zPosition = 999
        accessToastLabel.isHidden = true
        accessToastLabel.translatesAutoresizingMaskIntoConstraints = false

        let modSpecs: [(NSButton, String, Selector)] = [
            (ctrlBtn, "⌃", #selector(toggleCtrl)),
            (optBtn, "⌥", #selector(toggleOpt)),
            (cmdBtn, "⌘", #selector(toggleCmd)),
            (shiftBtn, "⇧", #selector(toggleShift))
        ]
        modifiersStack.orientation = .horizontal
        modifiersStack.distribution = .fillEqually
        modifiersStack.spacing = 3
        modifiersStack.translatesAutoresizingMaskIntoConstraints = false
        drawerToggleBtn.isHidden = false
        modifiersStack.isHidden = true
        addSubview(modifiersStack)

        for (btn, title, action) in modSpecs {
            btn.title = title
            btn.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            btn.isBordered = false
            btn.wantsLayer = true
            btn.layer?.cornerRadius = 5
            btn.layer?.borderWidth = 0.8
            btn.target = self
            btn.action = action
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.widthAnchor.constraint(equalToConstant: 26).isActive = true
            btn.heightAnchor.constraint(equalToConstant: 30).isActive = true

            let badge = NSImageView()
            if let lockImg = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Locked") {
                let cfg = NSImage.SymbolConfiguration(pointSize: 6.5, weight: .bold)
                badge.image = lockImg.withSymbolConfiguration(cfg) ?? lockImg
                badge.contentTintColor = .systemYellow
            }
            badge.isHidden = true
            badge.translatesAutoresizingMaskIntoConstraints = false
            btn.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.trailingAnchor.constraint(equalTo: btn.trailingAnchor, constant: -1),
                badge.topAnchor.constraint(equalTo: btn.topAnchor, constant: 1)
            ])
            modLockBadges.append(badge)

            modifiersStack.addArrangedSubview(btn)
        }
        updateModifierButtonsAppearance()

        rootStack.orientation = .horizontal
        rootStack.distribution = .fillEqually
        rootStack.spacing = 8
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)
        addSubview(accessToastLabel)

        NSLayoutConstraint.activate([
            drawerToggleBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0),
            drawerToggleBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            drawerToggleBtn.widthAnchor.constraint(equalToConstant: 18),
            drawerToggleBtn.heightAnchor.constraint(equalToConstant: 30),

            accessToastLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            accessToastLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            accessToastLabel.heightAnchor.constraint(equalToConstant: 24),

            modifiersStack.leadingAnchor.constraint(equalTo: drawerToggleBtn.trailingAnchor, constant: 2),
            modifiersStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            modifiersStack.heightAnchor.constraint(equalToConstant: 30),

            rootStack.leadingAnchor.constraint(equalTo: drawerToggleBtn.trailingAnchor, constant: 4),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 0),
            rootStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            rootStack.heightAnchor.constraint(equalToConstant: 30)
        ])

        for clusterIdx in 0..<3 {
            let cluster = NSStackView()
            cluster.orientation = .horizontal
            cluster.distribution = .fillEqually
            cluster.spacing = 4
            cluster.translatesAutoresizingMaskIntoConstraints = false

            let start = clusterIdx * 4
            let isMiddleCluster = (clusterIdx == 1)
            let baseWhite: CGFloat = 0.14
            let baseAlpha: CGFloat = isMiddleCluster ? 0.72 : 0.94
            let borderAlpha: CGFloat = isMiddleCluster ? 0.24 : 0.18
            for i in start..<(start + 4) {
                let spec = specs[i]
                let cap = NSView()
                cap.wantsLayer = true
                cap.layer?.backgroundColor = NSColor(calibratedWhite: baseWhite, alpha: baseAlpha).cgColor
                cap.layer?.cornerRadius = 5
                cap.layer?.borderWidth = 0.8
                cap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: borderAlpha).cgColor
                cap.translatesAutoresizingMaskIntoConstraints = false

                let lbl = NSTextField(labelWithString: spec.label)
                lbl.font = NSFont.systemFont(ofSize: 13, weight: .regular)
                lbl.textColor = .white
                lbl.alignment = .center
                lbl.translatesAutoresizingMaskIntoConstraints = false
                cap.addSubview(lbl)

                NSLayoutConstraint.activate([
                    lbl.centerXAnchor.constraint(equalTo: cap.centerXAnchor),
                    lbl.centerYAnchor.constraint(equalTo: cap.centerYAnchor)
                ])

                keyCaps.append(cap)
                let glow = CALayer()
                glow.borderColor = NSColor.systemCyan.withAlphaComponent(0.95).cgColor
                glow.borderWidth = 1.4
                glow.cornerRadius = 5
                glow.shadowColor = NSColor.systemCyan.cgColor
                glow.shadowRadius = 3.0
                glow.shadowOpacity = 0.8
                glow.shadowOffset = .zero
                glow.opacity = 0
                glow.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
                cap.layer?.addSublayer(glow)
                glowLayers.append(glow)

                let badge = NSImageView()
                if let lockImg = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Locked") {
                    let cfg = NSImage.SymbolConfiguration(pointSize: 7, weight: .bold)
                    badge.image = lockImg.withSymbolConfiguration(cfg) ?? lockImg
                    badge.contentTintColor = .systemYellow
                }
                badge.isHidden = true
                badge.translatesAutoresizingMaskIntoConstraints = false
                cap.addSubview(badge)
                NSLayoutConstraint.activate([
                    badge.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -2),
                    badge.topAnchor.constraint(equalTo: cap.topAnchor, constant: 2)
                ])
                keyLockBadges.append(badge)

                cluster.addArrangedSubview(cap)
            }
            rootStack.addArrangedSubview(cluster)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if drawerToggleBtn.frame.contains(local) {
            return super.hitTest(point)
        }
        return bounds.contains(local) ? self : nil
    }

    @objc private func toggleModifiersDrawer() {
        HubSettings.shared.triggerHaptic(.alignment)
        isModifiersExpanded.toggle()
        drawerToggleBtn.title = isModifiersExpanded ? "◂" : "▸"
        modifiersStack.isHidden = !isModifiersExpanded
        if let c = constraints.first(where: { $0.firstItem === rootStack && $0.firstAttribute == .leading }) {
            c.isActive = false
        }
        let anchor = isModifiersExpanded ? modifiersStack.trailingAnchor : drawerToggleBtn.trailingAnchor
        rootStack.leadingAnchor.constraint(equalTo: anchor, constant: 4).isActive = true
        layoutSubtreeIfNeeded()
    }

    @objc private func toggleCtrl() {
        guard ensureAccessibilityOrPrompt() else { return }
        HubSettings.shared.triggerHaptic(.alignment)
        stickyCtrl.toggle()
        updateStickyTap()
        updateModifierButtonsAppearance()
    }

    @objc private func toggleOpt() {
        guard ensureAccessibilityOrPrompt() else { return }
        HubSettings.shared.triggerHaptic(.alignment)
        stickyOpt.toggle()
        updateStickyTap()
        updateModifierButtonsAppearance()
    }

    @objc private func toggleCmd() {
        guard ensureAccessibilityOrPrompt() else { return }
        HubSettings.shared.triggerHaptic(.alignment)
        stickyCmd.toggle()
        updateStickyTap()
        updateModifierButtonsAppearance()
    }

    @objc private func toggleShift() {
        guard ensureAccessibilityOrPrompt() else { return }
        HubSettings.shared.triggerHaptic(.alignment)
        stickyShift.toggle()
        updateStickyTap()
        updateModifierButtonsAppearance()
    }

    private func releaseAllStickyModifiers() {
        if !lockedModifiers[0] { stickyCtrl = false }
        if !lockedModifiers[1] { stickyOpt = false }
        if !lockedModifiers[2] { stickyCmd = false }
        if !lockedModifiers[3] { stickyShift = false }
        updateStickyTap()
        updateModifierButtonsAppearance()
    }

    private func updateStickyTap() {
        let anySticky = stickyCtrl || stickyOpt || stickyCmd || stickyShift
        if anySticky {
            if stickyEventTap == nil {
                let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
                let refcon = Unmanaged.passUnretained(self).toOpaque()
                if let tap = CGEvent.tapCreate(
                    tap: .cgSessionEventTap,
                    place: .headInsertEventTap,
                    options: .defaultTap,
                    eventsOfInterest: CGEventMask(mask),
                    callback: { _, type, event, userInfo in
                        guard let userInfo = userInfo else { return Unmanaged.passUnretained(event) }
                        let view = Unmanaged<FnKeysView>.fromOpaque(userInfo).takeUnretainedValue()
                        return view.handleStickyKeyEvent(type: type, event: event)
                    },
                    userInfo: refcon
                ) {
                    stickyEventTap = tap
                    let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
                    stickyRunLoopSource = src
                    CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
            }
        } else if let tap = stickyEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let src = stickyRunLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            }
            CFMachPortInvalidate(tap)
            stickyEventTap = nil
            stickyRunLoopSource = nil
        }
    }

    private func handleStickyKeyEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = stickyEventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard stickyCtrl || stickyOpt || stickyCmd || stickyShift else {
            return Unmanaged.passUnretained(event)
        }
        var flags = event.flags
        if stickyCtrl  { flags.insert(.maskControl) }
        if stickyOpt   { flags.insert(.maskAlternate) }
        if stickyCmd   { flags.insert(.maskCommand) }
        if stickyShift { flags.insert(.maskShift) }
        event.flags = flags
        if type == .keyUp && !isModifierHeld {
            DispatchQueue.main.async { [weak self] in
                self?.releaseAllStickyModifiers()
            }
        }
        return Unmanaged.passUnretained(event)
    }

    func stopActive() {
        releaseAllStickyModifiers()
    }

    deinit {
        releaseAllStickyModifiers()
    }

    private func ensureAccessibilityOrPrompt() -> Bool {
        if AXIsProcessTrusted() { return true }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        promptAccessibilityOnce()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        accessToastLabel.stringValue = "  Hãy bật Trợ năng cho \(HubSettings.shared.customAppName)  "
        accessToastLabel.isHidden = false
        addSubview(accessToastLabel, positioned: .above, relativeTo: rootStack)
        accessToastLabel.layer?.zPosition = 999
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideAccessToast), object: nil)
        perform(#selector(hideAccessToast), with: nil, afterDelay: 2.5)
        return false
    }

    @objc private func hideAccessToast() {
        accessToastLabel.isHidden = true
    }

    private func updateModifierButtonsAppearance() {
        let pairs: [(NSButton, Bool)] = [
            (ctrlBtn, stickyCtrl),
            (optBtn, stickyOpt),
            (cmdBtn, stickyCmd),
            (shiftBtn, stickyShift)
        ]
        for (btn, active) in pairs {
            btn.layer?.backgroundColor = active
                ? NSColor.systemCyan.withAlphaComponent(0.38).cgColor
                : NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
            btn.layer?.borderColor = active
                ? NSColor.systemCyan.cgColor
                : NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
            btn.contentTintColor = .white
        }
    }

    private func capIndex(at point: NSPoint) -> Int? {
        for (idx, cap) in keyCaps.enumerated() {
            let ptInCap = cap.convert(point, from: self)
            if cap.bounds.contains(ptInCap) {
                return idx
            }
        }
        return nil
    }

    private func currentModifierFlags() -> CGEventFlags {
        let mod = NSEvent.modifierFlags
        var flags: CGEventFlags = [.maskSecondaryFn]
        if mod.contains(.command) || stickyCmd   { flags.insert(.maskCommand) }
        if mod.contains(.option)  || stickyOpt   { flags.insert(.maskAlternate) }
        if mod.contains(.shift)   || stickyShift { flags.insert(.maskShift) }
        if mod.contains(.control) || stickyCtrl  { flags.insert(.maskControl) }
        return flags
    }

    private func postFnKey(_ keyCode: CGKeyCode, down: Bool, flags: CGEventFlags) {
        guard let src = CGEventSource(stateID: .hidSystemState),
              let ev = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: down) else { return }
        ev.flags = flags
        ev.post(tap: .cghidEventTap)
    }

    private func sendFnKeyTap(_ keyCode: CGKeyCode) {
        let flags = currentModifierFlags()
        postFnKey(keyCode, down: true, flags: flags)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
            self?.postFnKey(keyCode, down: false, flags: flags)
            self?.releaseAllStickyModifiers()
        }
    }

    override func layout() {
        super.layout()
        for (idx, cap) in keyCaps.enumerated() where idx < glowLayers.count {
            glowLayers[idx].frame = cap.bounds
        }
    }

    private func setCapHighlighted(_ idx: Int, highlighted: Bool) {
        guard idx >= 0 && idx < keyCaps.count else { return }
        let cap = keyCaps[idx]
        let isMiddle = (idx >= 4 && idx <= 7)
        let baseWhite: CGFloat = isMiddle ? 0.22 : 0.14
        let borderAlpha: CGFloat = isMiddle ? 0.26 : 0.18
        cap.layer?.backgroundColor = NSColor(calibratedWhite: highlighted ? 0.44 : baseWhite, alpha: 0.94).cgColor
        cap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: highlighted ? 0.65 : borderAlpha).cgColor
    }

    private func markLastPressed(_ idx: Int) {
        setCapHighlighted(idx, highlighted: false)
        guard idx >= 0 && idx < glowLayers.count else { return }
        for (i, g) in glowLayers.enumerated() where i != idx {
            g.removeAllAnimations()
            g.opacity = 0
        }
        let glow = glowLayers[idx]
        glow.frame = keyCaps[idx].bounds
        glow.removeAllAnimations()
        let anim = CAKeyframeAnimation(keyPath: "opacity")
        anim.values = [1.0, 1.0, 0.0]
        anim.keyTimes = [0.0, 0.6, 1.0]
        anim.duration = 5.0
        anim.isRemovedOnCompletion = false
        anim.fillMode = .forwards
        glow.add(anim, forKey: "fadeGlow")
    }

    private func modifierIndex(at point: NSPoint) -> Int? {
        guard isModifiersExpanded else { return nil }
        let btns = [ctrlBtn, optBtn, cmdBtn, shiftBtn]
        for (idx, btn) in btns.enumerated() {
            let ptInBtn = btn.convert(point, from: self)
            if btn.bounds.contains(ptInBtn) { return idx }
        }
        return nil
    }

    private func setModifier(_ idx: Int, active: Bool) {
        switch idx {
        case 0: stickyCtrl = active
        case 1: stickyOpt = active
        case 2: stickyCmd = active
        case 3: stickyShift = active
        default: break
        }
        updateStickyTap()
        updateModifierButtonsAppearance()
    }

    private func toggleModifier(_ idx: Int) {
        switch idx {
        case 0: stickyCtrl.toggle()
        case 1: stickyOpt.toggle()
        case 2: stickyCmd.toggle()
        case 3: stickyShift.toggle()
        default: break
        }
        updateStickyTap()
        updateModifierButtonsAppearance()
    }

    override func touchesBegan(with event: NSEvent) {
        if let touch = event.touches(matching: .began, in: self).first {
            let pt = touch.location(in: self)
            if let modIdx = modifierIndex(at: pt) {
                if ensureAccessibilityOrPrompt() {
                    let currentlyActive = [stickyCtrl, stickyOpt, stickyCmd, stickyShift][modIdx]
                    modifierWasActiveOnDown = currentlyActive
                    heldModifierIndex = modIdx
                    isModifierHeld = false
                    HubSettings.shared.triggerHaptic(.alignment)
                    if !currentlyActive {
                        setModifier(modIdx, active: true)
                    }
                    holdModifierTimer?.invalidate()
                    holdModifierTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
                        guard let self = self, self.heldModifierIndex == modIdx else { return }
                        self.isModifierHeld = true
                        self.setModifier(modIdx, active: true)
                    }
                }
                super.touchesBegan(with: event)
                return
            }
            if let idx = capIndex(at: pt) {
                for g in glowLayers {
                    g.removeAllAnimations()
                    g.opacity = 0
                }
                activeIndex = idx
                HubSettings.shared.triggerHaptic(.levelChange)
                setCapHighlighted(idx, highlighted: true)
            }
        }
        super.touchesBegan(with: event)
    }

    override func touchesMoved(with event: NSEvent) {
        if let touch = event.touches(matching: .moved, in: self).first {
            let pt = touch.location(in: self)
            if let newIdx = capIndex(at: pt), newIdx != activeIndex {
                if let oldIdx = activeIndex {
                    setCapHighlighted(oldIdx, highlighted: false)
                    let crossedCluster = (oldIdx == 3 && newIdx == 4) || (oldIdx == 4 && newIdx == 3)
                        || (oldIdx == 7 && newIdx == 8) || (oldIdx == 8 && newIdx == 7)
                    HubSettings.shared.triggerHaptic(crossedCluster ? .levelChange : .alignment)
                } else {
                    HubSettings.shared.triggerHaptic(.alignment)
                }
                activeIndex = newIdx
                setCapHighlighted(newIdx, highlighted: true)
            }
        }
        super.touchesMoved(with: event)
    }

    override func touchesEnded(with event: NSEvent) {
        holdModifierTimer?.invalidate()
        holdModifierTimer = nil
        if let modIdx = heldModifierIndex {
            let now = CACurrentMediaTime()
            if isModifierHeld {
                setModifier(modIdx, active: false)
            } else if lockedModifiers[modIdx] {
                lockedModifiers[modIdx] = false
                modLockBadges[modIdx].isHidden = true
                setModifier(modIdx, active: false)
                lastModTapIndex = nil
            } else if lastModTapIndex == modIdx && (now - lastModTapTime) < 0.32 {
                lastModTapIndex = nil
                lastModTapTime = 0
                lockedModifiers[modIdx] = true
                modLockBadges[modIdx].isHidden = false
                setModifier(modIdx, active: true)
                HubSettings.shared.triggerHaptic(.levelChange)
            } else {
                lastModTapIndex = modIdx
                lastModTapTime = now
                if modifierWasActiveOnDown {
                    setModifier(modIdx, active: false)
                }
            }
            heldModifierIndex = nil
            isModifierHeld = false
            modifierWasActiveOnDown = false
            super.touchesEnded(with: event)
            return
        }
        if let idx = activeIndex {
            let now = CACurrentMediaTime()
            if lastTapIndex == idx && (now - lastTapTime) < 0.32 {
                lastTapIndex = nil
                lastTapTime = 0
                if lockedKeyIndex == idx {
                    lockedKeyIndex = nil
                    keyLockBadges[idx].isHidden = true
                } else {
                    if let oldLocked = lockedKeyIndex, oldLocked < keyLockBadges.count {
                        keyLockBadges[oldLocked].isHidden = true
                    }
                    lockedKeyIndex = idx
                    keyLockBadges[idx].isHidden = false
                }
                HubSettings.shared.triggerHaptic(.levelChange)
                setCapHighlighted(idx, highlighted: false)
            } else {
                lastTapIndex = idx
                lastTapTime = now
                if ensureAccessibilityOrPrompt() {
                    sendFnKeyTap(specs[idx].keyCode)
                }
                markLastPressed(idx)
            }
            activeIndex = nil
        }
        super.touchesEnded(with: event)
    }

    override func touchesCancelled(with event: NSEvent) {
        holdModifierTimer?.invalidate()
        holdModifierTimer = nil
        if let modIdx = heldModifierIndex {
            if isModifierHeld { setModifier(modIdx, active: false) }
            heldModifierIndex = nil
            isModifierHeld = false
        }
        if let idx = activeIndex {
            setCapHighlighted(idx, highlighted: false)
            activeIndex = nil
        }
        super.touchesCancelled(with: event)
    }
}

// MARK: - SmartDockView (Double Tap - Borderless Pan Container, Zero NSScrollView Edges)

final class SmartDockView: NSView {
    private let clipContainer = NSView()
    private let dockScrollView = NSScrollView()
    private let stackView = NSStackView()
    private var stackLeadingConstraint: NSLayoutConstraint!
    private var displayedApps: [(name: String, bundleURL: URL, icon: NSImage, isRunning: Bool, runningApp: NSRunningApplication?)] = []
    private var lastCGKeyEventTime: CFTimeInterval = 0
    private var longPressTimer: Timer? = nil
    private var touchDownX: CGFloat = 0
    private var touchDownIndex: Int? = nil
    private var touchDidPan = false
    private var touchDidLongPress = false
    private var virtualLongPressTimer: Timer? = nil
    private var virtualMouseDownIndex: Int? = nil
    private var virtualDidLongPress = false
    private let toastLabel = NSTextField(labelWithString: "")
    private var panStartLeading: CGFloat = 0
    private var lastTouchX: CGFloat = 0

    // Virtual Cursor state
    private let virtualCursorLayer = CALayer()
    private var isVirtualCursorActive = false
    private var isKeyboardNavEnabled = false
    private var isNavDrawerExpanded = false
    private let navDrawerBtn = NSButton()
    private let navToggleBox = NSView()
    private let navToggleBtn = NSButton()
    private var lastExitTime: CFTimeInterval = 0
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var virtualX: CGFloat = 100
    private var virtualY: CGFloat = 24
    private var hoveredIndex: Int? = nil
    private var appCells: [NSView] = []
    private var mouseMoveMon: Any?
    private var mouseClickMon: Any?
    private var mouseUpMon: Any?
    private var escKeyMon: Any?
    private var localKeyMon: Any?

    private static var didHideSystemDock = false
    private static var savedDockAutohide = false

    static func hideSystemDockForSmartDock() {
        guard !didHideSystemDock else { return }
        didHideSystemDock = true
        savedDockAutohide = UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") ?? false
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-c", "defaults write com.apple.dock autohide -bool true && defaults write com.apple.dock autohide-delay -float 1000 && killall Dock"]
            try? p.run()
            p.waitUntilExit()
        }
    }

    static func restoreSystemDockIfNeeded(sync: Bool = false) {
        guard didHideSystemDock else { return }
        didHideSystemDock = false
        let cmd = "defaults delete com.apple.dock autohide-delay 2>/dev/null; defaults write com.apple.dock autohide -bool false && killall Dock"
        let work = {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-c", cmd]
            try? p.run()
            p.waitUntilExit()
        }
        if sync {
            work()
        } else {
            DispatchQueue.global(qos: .userInitiated).async(execute: work)
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        allowedTouchTypes = [.direct]

        clipContainer.wantsLayer = true
        clipContainer.layer?.backgroundColor = NSColor.clear.cgColor
        clipContainer.layer?.cornerRadius = 6
        clipContainer.layer?.masksToBounds = true
        clipContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(clipContainer)

        toastLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.9)
        toastLabel.isBezeled = false
        toastLabel.drawsBackground = true
        toastLabel.alignment = .center
        toastLabel.wantsLayer = true
        toastLabel.layer?.cornerRadius = 6
        toastLabel.layer?.masksToBounds = true
        toastLabel.isHidden = true
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toastLabel)

        stackView.orientation = .horizontal
        stackView.spacing = 2
        stackView.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 4)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        dockScrollView.drawsBackground = false
        dockScrollView.hasHorizontalScroller = false
        dockScrollView.hasVerticalScroller = false
        dockScrollView.horizontalScrollElasticity = .allowed
        dockScrollView.verticalScrollElasticity = .none
        dockScrollView.translatesAutoresizingMaskIntoConstraints = false
        clipContainer.addSubview(dockScrollView)

        let docView = NSView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stackView)
        dockScrollView.documentView = docView

        NSLayoutConstraint.activate([
            dockScrollView.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor),
            dockScrollView.trailingAnchor.constraint(equalTo: clipContainer.trailingAnchor),
            dockScrollView.topAnchor.constraint(equalTo: clipContainer.topAnchor),
            dockScrollView.bottomAnchor.constraint(equalTo: clipContainer.bottomAnchor),
            docView.heightAnchor.constraint(equalTo: dockScrollView.contentView.heightAnchor),
            stackView.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 2),
            stackView.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -8),
            stackView.centerYAnchor.constraint(equalTo: docView.centerYAnchor),
            stackView.heightAnchor.constraint(equalToConstant: 30)
        ])

        virtualCursorLayer.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        virtualCursorLayer.cornerRadius = 5
        virtualCursorLayer.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.35).cgColor
        virtualCursorLayer.borderColor = NSColor.white.cgColor
        virtualCursorLayer.borderWidth = 1.5
        virtualCursorLayer.shadowColor = NSColor.systemCyan.cgColor
        virtualCursorLayer.shadowRadius = 4.0
        virtualCursorLayer.shadowOpacity = 0.9
        virtualCursorLayer.zPosition = 999
        virtualCursorLayer.isHidden = true
        clipContainer.layer?.addSublayer(virtualCursorLayer)

        navDrawerBtn.title = "▸"
        navDrawerBtn.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        navDrawerBtn.isBordered = false
        navDrawerBtn.wantsLayer = true
        navDrawerBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        navDrawerBtn.layer?.cornerRadius = 6
        navDrawerBtn.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        navDrawerBtn.layer?.borderWidth = 0.8
        navDrawerBtn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        navDrawerBtn.contentTintColor = .white
        navDrawerBtn.target = self
        navDrawerBtn.action = #selector(toggleNavDrawer)
        navDrawerBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(navDrawerBtn)

        navToggleBox.wantsLayer = true
        navToggleBox.layer?.cornerRadius = 6
        navToggleBox.layer?.borderWidth = 0.8
        navToggleBox.layer?.masksToBounds = true
        navToggleBox.isHidden = true
        navToggleBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(navToggleBox)

        navToggleBtn.title = ""
        navToggleBtn.imagePosition = .imageOnly
        navToggleBtn.imageScaling = .scaleNone
        if let sym = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: "Nav") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            navToggleBtn.image = sym.withSymbolConfiguration(cfg) ?? sym
        } else {
            navToggleBtn.title = "⇄"
        }
        navToggleBtn.setButtonType(.momentaryChange)
        navToggleBtn.isBordered = false
        navToggleBtn.target = self
        navToggleBtn.action = #selector(toggleKeyboardNav)
        navToggleBtn.translatesAutoresizingMaskIntoConstraints = false
        navToggleBox.addSubview(navToggleBtn)
        updateNavToggleAppearance()

        stackLeadingConstraint = stackView.leadingAnchor.constraint(equalTo: clipContainer.leadingAnchor, constant: 0)

        NSLayoutConstraint.activate([
            navDrawerBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 0),
            navDrawerBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            navDrawerBtn.widthAnchor.constraint(equalToConstant: 18),
            navDrawerBtn.heightAnchor.constraint(equalToConstant: 30),

            navToggleBox.leadingAnchor.constraint(equalTo: navDrawerBtn.trailingAnchor, constant: 3),
            navToggleBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            navToggleBox.widthAnchor.constraint(equalToConstant: 30),
            navToggleBox.heightAnchor.constraint(equalToConstant: 30),

            navToggleBtn.leadingAnchor.constraint(equalTo: navToggleBox.leadingAnchor),
            navToggleBtn.trailingAnchor.constraint(equalTo: navToggleBox.trailingAnchor),
            navToggleBtn.topAnchor.constraint(equalTo: navToggleBox.topAnchor),
            navToggleBtn.bottomAnchor.constraint(equalTo: navToggleBox.bottomAnchor),

            clipContainer.leadingAnchor.constraint(equalTo: navDrawerBtn.trailingAnchor, constant: 4),
            clipContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            clipContainer.topAnchor.constraint(equalTo: topAnchor),
            clipContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            toastLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            toastLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            toastLabel.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    deinit {
        stopActive()
    }

    func startActive() {
        if eventTap == nil {
            let mask = (1 << CGEventType.mouseMoved.rawValue)
                | (1 << CGEventType.leftMouseDown.rawValue)
                | (1 << CGEventType.leftMouseUp.rawValue)
                | (1 << CGEventType.keyDown.rawValue)
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            if let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(mask),
                callback: { _, type, event, userInfo in
                    guard let userInfo = userInfo else { return Unmanaged.passUnretained(event) }
                    let dock = Unmanaged<SmartDockView>.fromOpaque(userInfo).takeUnretainedValue()
                    return dock.handleCGEvent(type: type, event: event)
                },
                userInfo: refcon
            ) {
                eventTap = tap
                let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
                runLoopSource = src
                CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
                CGEvent.tapEnable(tap: tap, enable: true)
            } else {
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                promptAccessibilityOnce()
                if mouseMoveMon == nil {
                    mouseMoveMon = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] ev in
                        self?.handleGlobalMouseMove(ev)
                    }
                }
                if mouseClickMon == nil {
                    mouseClickMon = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                        self?.handleVirtualLeftMouseDown()
                    }
                }
                if mouseUpMon == nil {
                    mouseUpMon = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
                        self?.handleVirtualLeftMouseUp()
                    }
                }
            }
        }
        if escKeyMon == nil {
            escKeyMon = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                self?.handleFallbackKeyDown(ev)
            }
        }
        if localKeyMon == nil {
            localKeyMon = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                if self?.handleFallbackKeyDown(ev) == true { return nil }
                return ev
            }
        }
        let wsNc = NSWorkspace.shared.notificationCenter
        wsNc.removeObserver(self)
        wsNc.addObserver(self, selector: #selector(workspaceAppsChanged), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        wsNc.addObserver(self, selector: #selector(workspaceAppsChanged), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        wsNc.addObserver(self, selector: #selector(workspaceAppsChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @discardableResult
    private func handleFallbackKeyDown(_ ev: NSEvent) -> Bool {
        if CACurrentMediaTime() - lastCGKeyEventTime < 0.05 { return false }
        if ev.keyCode == 53 { // Esc
            exitVirtualCursor()
            if isKeyboardNavEnabled {
                isKeyboardNavEnabled = false
                updateNavToggleAppearance()
            }
            return true
        }
        if isVirtualCursorActive || isKeyboardNavEnabled {
            if ev.keyCode == 123 { moveKeyboardSelection(delta: -1); return true }
            if ev.keyCode == 124 { moveKeyboardSelection(delta: 1); return true }
            if ev.keyCode == 36 || (ev.keyCode == 49 && isVirtualCursorActive) {
                if ev.keyCode == 36 && ev.isARepeat {
                    if let idx = hoveredIndex {
                        quitApp(at: idx)
                    }
                    return true
                }
                activateKeyboardSelection()
                return true
            }
        }
        return false
    }

    @objc private func workspaceAppsChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.reloadApps()
        }
    }

    func stopActive() {
        exitVirtualCursor()
        if isKeyboardNavEnabled {
            isKeyboardNavEnabled = false
            updateNavToggleAppearance()
        }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let src = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            }
            CFMachPortInvalidate(tap)
            eventTap = nil
            runLoopSource = nil
        }
        if let m = mouseMoveMon { NSEvent.removeMonitor(m); mouseMoveMon = nil }
        if let c = mouseClickMon { NSEvent.removeMonitor(c); mouseClickMon = nil }
        if let u = mouseUpMon { NSEvent.removeMonitor(u); mouseUpMon = nil }
        if let k = escKeyMon { NSEvent.removeMonitor(k); escKeyMon = nil }
        if let l = localKeyMon { NSEvent.removeMonitor(l); localKeyMon = nil }
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        if type == .mouseMoved {
            let dx = CGFloat(event.getDoubleValueField(.mouseEventDeltaX))
            let dy = CGFloat(event.getDoubleValueField(.mouseEventDeltaY))
            if !isVirtualCursorActive {
                if CACurrentMediaTime() - lastExitTime >= 0.35 {
                    let loc = NSEvent.mouseLocation
                    let minY = NSScreen.main?.frame.minY ?? 0
                    if loc.y <= minY + 1.0 {
                        DispatchQueue.main.async { [weak self] in
                            self?.enterVirtualCursor(fromScreenX: loc.x)
                        }
                    }
                }
                return Unmanaged.passUnretained(event)
            }

            DispatchQueue.main.async { [weak self] in
                self?.updateVirtualCursorDelta(dx: dx, dy: dy)
            }
            return nil
        }

        if type == .keyDown {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if keyCode == 53 { // Esc
                if isVirtualCursorActive || isKeyboardNavEnabled {
                    lastCGKeyEventTime = CACurrentMediaTime()
                    DispatchQueue.main.async { [weak self] in
                        self?.exitVirtualCursor()
                        if self?.isKeyboardNavEnabled == true {
                            self?.isKeyboardNavEnabled = false
                            self?.updateNavToggleAppearance()
                        }
                    }
                }
                return Unmanaged.passUnretained(event)
            }
            if isVirtualCursorActive || isKeyboardNavEnabled {
                if keyCode == 123 { // Left arrow
                    lastCGKeyEventTime = CACurrentMediaTime()
                    DispatchQueue.main.async { [weak self] in self?.moveKeyboardSelection(delta: -1) }
                    return nil
                }
                if keyCode == 124 { // Right arrow
                    lastCGKeyEventTime = CACurrentMediaTime()
                    DispatchQueue.main.async { [weak self] in self?.moveKeyboardSelection(delta: 1) }
                    return nil
                }
                if keyCode == 36 || (keyCode == 49 && isVirtualCursorActive) { // Return or Space
                    lastCGKeyEventTime = CACurrentMediaTime()
                    let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                    DispatchQueue.main.async { [weak self] in
                        if keyCode == 36 && isRepeat, let idx = self?.hoveredIndex {
                            self?.quitApp(at: idx)
                        } else if !isRepeat {
                            self?.activateKeyboardSelection()
                        }
                    }
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        if isVirtualCursorActive {
            if type == .leftMouseDown {
                DispatchQueue.main.async { [weak self] in
                    self?.handleVirtualLeftMouseDown()
                }
                return nil
            }
            if type == .leftMouseUp {
                DispatchQueue.main.async { [weak self] in
                    self?.handleVirtualLeftMouseUp()
                }
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }

    private func updateVirtualCursorDelta(dx: CGFloat, dy: CGFloat) {
        guard isVirtualCursorActive else { return }
        virtualX = max(6, min(clipContainer.bounds.width - 6, virtualX + dx * 1.3))
        virtualY = min(0.0, virtualY + dy)
        if virtualY < -35.0 {
            exitVirtualCursor()
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        virtualCursorLayer.position = CGPoint(x: virtualX, y: 15.0)
        CATransaction.commit()

        updateHoverHighlight()
    }

    private func handleGlobalMouseMove(_ ev: NSEvent) {
        if !isVirtualCursorActive {
            if CACurrentMediaTime() - lastExitTime < 0.35 { return }
            let loc = NSEvent.mouseLocation
            let minY = NSScreen.main?.frame.minY ?? 0
            if loc.y <= minY + 1.0 {
                enterVirtualCursor(fromScreenX: loc.x)
            }
            return
        }

        virtualX = max(6, min(clipContainer.bounds.width - 6, virtualX + ev.deltaX * 1.3))
        virtualY = min(0.0, virtualY + ev.deltaY)
        if virtualY < -35.0 {
            exitVirtualCursor()
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        virtualCursorLayer.position = CGPoint(x: virtualX, y: 15.0)
        CATransaction.commit()

        updateHoverHighlight()
    }

    @objc private func toggleNavDrawer() {
        HubSettings.shared.triggerHaptic(.alignment)
        isNavDrawerExpanded.toggle()
        navDrawerBtn.title = isNavDrawerExpanded ? "◂" : "▸"
        navToggleBox.isHidden = !isNavDrawerExpanded
        if let c = constraints.first(where: { $0.firstItem === clipContainer && $0.firstAttribute == .leading }) {
            c.isActive = false
        }
        let anchor = isNavDrawerExpanded ? navToggleBox.trailingAnchor : navDrawerBtn.trailingAnchor
        clipContainer.leadingAnchor.constraint(equalTo: anchor, constant: 4).isActive = true
        layoutSubtreeIfNeeded()
    }

    @objc private func toggleKeyboardNav() {
        HubSettings.shared.triggerHaptic(.levelChange)
        isKeyboardNavEnabled.toggle()
        updateNavToggleAppearance()
        if isKeyboardNavEnabled {
            if !AXIsProcessTrusted() {
                showToast("Hãy bật lại Trợ năng cho app")
            } else if eventTap == nil {
                startActive()
            }
            if hoveredIndex == nil && !displayedApps.isEmpty {
                let activeIdx = displayedApps.firstIndex(where: { $0.runningApp?.isActive == true }) ?? 0
                hoveredIndex = activeIdx
                refreshCellHighlights()
                scrollToCell(at: activeIdx)
            }
        } else if !isVirtualCursorActive {
            hoveredIndex = nil
            refreshCellHighlights()
        }
    }

    private func updateNavToggleAppearance() {
        if isKeyboardNavEnabled {
            navToggleBox.layer?.backgroundColor = NSColor(calibratedWhite: 0.36, alpha: 0.92).cgColor
            navToggleBox.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.65).cgColor
            navToggleBtn.contentTintColor = .white
            navToggleBtn.alphaValue = 1.0
        } else {
            navToggleBox.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
            navToggleBox.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
            navToggleBtn.contentTintColor = .white
            navToggleBtn.alphaValue = 1.0
        }
    }

    private func moveKeyboardSelection(delta: Int) {
        guard !displayedApps.isEmpty else { return }
        let count = displayedApps.count
        let current = hoveredIndex ?? (delta > 0 ? -1 : count)
        let next = (current + delta + count) % count
        hoveredIndex = next
        refreshCellHighlights()
        scrollToCell(at: next)
    }

    private func activateKeyboardSelection() {
        guard let idx = hoveredIndex, idx >= 0, idx < displayedApps.count else { return }
        HubSettings.shared.triggerHaptic(.levelChange)
        activateApp(at: idx)
        if isVirtualCursorActive {
            exitVirtualCursor()
        }
    }

    private func scrollToCell(at idx: Int) {
        guard idx >= 0 && idx < appCells.count else { return }
        let cell = appCells[idx]
        let cellRectInClip = cell.convert(cell.bounds, to: clipContainer)
        var offset = stackLeadingConstraint.constant
        if cellRectInClip.minX < 8 {
            offset += (8 - cellRectInClip.minX)
        } else if cellRectInClip.maxX > clipContainer.bounds.width - 8 {
            offset -= (cellRectInClip.maxX - (clipContainer.bounds.width - 8))
        }
        let maxOffset: CGFloat = 0
        let minOffset = min(0, clipContainer.bounds.width - stackView.frame.width)
        stackLeadingConstraint.constant = max(minOffset, min(maxOffset, offset))
        layoutSubtreeIfNeeded()
    }

    private func handleGlobalLeftClick() {
        guard isVirtualCursorActive, let idx = hoveredIndex, idx >= 0, idx < displayedApps.count else { return }
        HubSettings.shared.triggerHaptic(.levelChange)
        activateApp(at: idx)
    }

    private func handleVirtualLeftMouseDown() {
        guard isVirtualCursorActive else { return }
        virtualLongPressTimer?.invalidate()
        virtualDidLongPress = false
        virtualMouseDownIndex = hoveredIndex
        if let idx = hoveredIndex, idx >= 0, idx < displayedApps.count, displayedApps[idx].runningApp != nil {
            virtualLongPressTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
                guard let self = self, self.isVirtualCursorActive, let downIdx = self.virtualMouseDownIndex else { return }
                self.virtualDidLongPress = true
                self.quitApp(at: downIdx)
            }
        }
    }

    private func handleVirtualLeftMouseUp() {
        virtualLongPressTimer?.invalidate()
        virtualLongPressTimer = nil
        if virtualDidLongPress {
            virtualDidLongPress = false
            virtualMouseDownIndex = nil
            return
        }
        if isVirtualCursorActive, let idx = hoveredIndex ?? virtualMouseDownIndex, idx >= 0, idx < displayedApps.count {
            HubSettings.shared.triggerHaptic(.levelChange)
            activateApp(at: idx)
        }
        virtualMouseDownIndex = nil
    }

    private func enterVirtualCursor(fromScreenX screenX: CGFloat) {
        isVirtualCursorActive = true
        let screenW = NSScreen.main?.frame.width ?? 1440
        let ratio = max(0, min(1, screenX / max(1, screenW)))
        virtualX = ratio * max(100, bounds.width)
        virtualY = 0.0

        CGAssociateMouseAndMouseCursorPosition(boolean_t(0))
        CGDisplayHideCursor(CGMainDisplayID())

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        virtualCursorLayer.position = CGPoint(x: virtualX, y: 15.0)
        virtualCursorLayer.isHidden = false
        CATransaction.commit()
        updateHoverHighlight()
    }

    private func exitVirtualCursor() {
        guard isVirtualCursorActive else { return }
        virtualLongPressTimer?.invalidate()
        virtualLongPressTimer = nil
        virtualDidLongPress = false
        isVirtualCursorActive = false
        lastExitTime = CACurrentMediaTime()
        virtualCursorLayer.isHidden = true
        hoveredIndex = nil
        refreshCellHighlights()

        if let screen = NSScreen.main {
            let ratio = max(0, min(1, virtualX / max(1, bounds.width)))
            let targetX = screen.frame.minX + ratio * screen.frame.width
            let targetY = screen.frame.height - 3
            CGWarpMouseCursorPosition(CGPoint(x: targetX, y: targetY))
        }
        CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
        CGDisplayShowCursor(CGMainDisplayID())
    }

    private func updateHoverHighlight() {
        let ptInClip = CGPoint(x: virtualX, y: 15.0)
        var found: Int? = nil
        for (idx, cell) in appCells.enumerated() {
            let ptInCell = cell.convert(ptInClip, from: clipContainer)
            if ptInCell.x >= 0 && ptInCell.x <= cell.bounds.width {
                found = idx
                break
            }
        }
        if found != hoveredIndex {
            hoveredIndex = found
            refreshCellHighlights()
        }
    }

    private func refreshCellHighlights() {
        for (idx, cell) in appCells.enumerated() {
            let isActiveApp = (idx < displayedApps.count) && (displayedApps[idx].runningApp?.isActive == true)
            let isHovered = (hoveredIndex == idx)
            if isHovered {
                cell.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.42).cgColor
                cell.layer?.borderColor = NSColor.systemCyan.cgColor
                cell.layer?.borderWidth = 1.5
                cell.layer?.cornerRadius = 6
            } else if isActiveApp {
                cell.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.22).cgColor
                cell.layer?.borderWidth = 0
                cell.layer?.cornerRadius = 6
            } else {
                cell.layer?.backgroundColor = NSColor.clear.cgColor
                cell.layer?.borderWidth = 0
            }
        }
    }

    func reloadApps() {
        stackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        displayedApps.removeAll()
        appCells.removeAll()

        let ws = NSWorkspace.shared
        let runningApps = ws.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleURL != nil }
        var runningByBundleID: [String: NSRunningApplication] = [:]
        var runningByPath: [String: NSRunningApplication] = [:]
        for app in runningApps {
            if let bid = app.bundleIdentifier { runningByBundleID[bid] = app }
            if let path = app.bundleURL?.path { runningByPath[path] = app }
        }

        var seenKeys = Set<String>()

        func appendApp(url: URL, nameFallback: String? = nil) {
            let bid = Bundle(url: url)?.bundleIdentifier ?? url.path
            let path = url.path
            guard !seenKeys.contains(bid), !seenKeys.contains(path) else { return }
            seenKeys.insert(bid)
            seenKeys.insert(path)
            let runApp = runningByBundleID[bid] ?? runningByPath[path]
            let name = runApp?.localizedName ?? nameFallback ?? FileManager.default.displayName(atPath: path)
            let icon = runApp?.icon ?? ws.icon(forFile: path)
            displayedApps.append((name, url, icon, runApp != nil, runApp))
        }

        // 1. Always Finder first on the left
        let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        appendApp(url: finderURL, nameFallback: "Finder")

        // 2. Exact order from ~/Library/Preferences/com.apple.dock.plist persistent-apps
        let dockPlistPath = NSHomeDirectory() + "/Library/Preferences/com.apple.dock.plist"
        if let dict = NSDictionary(contentsOfFile: dockPlistPath),
           let persistentApps = dict["persistent-apps"] as? [[String: Any]] {
            for entry in persistentApps {
                guard let tileData = entry["tile-data"] as? [String: Any],
                      let fileData = tileData["file-data"] as? [String: Any],
                      let urlStr = fileData["_CFURLString"] as? String,
                      let appURL = URL(string: urlStr) else { continue }
                let cleanURL = URL(fileURLWithPath: appURL.path)
                guard FileManager.default.fileExists(atPath: cleanURL.path) else { continue }
                let label = tileData["file-label"] as? String
                appendApp(url: cleanURL, nameFallback: label)
            }
        }

        let persistentCount = displayedApps.count

        // 3. Temporary running apps (not in persistent-apps)
        for app in runningApps {
            guard let url = app.bundleURL else { continue }
            let bid = app.bundleIdentifier ?? url.path
            let path = url.path
            guard !seenKeys.contains(bid), !seenKeys.contains(path) else { continue }
            appendApp(url: url, nameFallback: app.localizedName)
        }

        for (idx, item) in displayedApps.enumerated() {
            if idx == persistentCount && persistentCount > 0 {
                let sepWrap = NSView()
                sepWrap.translatesAutoresizingMaskIntoConstraints = false
                sepWrap.widthAnchor.constraint(equalToConstant: 7).isActive = true
                sepWrap.heightAnchor.constraint(equalToConstant: 26).isActive = true

                let sep = NSView()
                sep.wantsLayer = true
                sep.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.25).cgColor
                sep.translatesAutoresizingMaskIntoConstraints = false
                sepWrap.addSubview(sep)
                NSLayoutConstraint.activate([
                    sep.centerXAnchor.constraint(equalTo: sepWrap.centerXAnchor),
                    sep.centerYAnchor.constraint(equalTo: sepWrap.centerYAnchor),
                    sep.widthAnchor.constraint(equalToConstant: 1),
                    sep.heightAnchor.constraint(equalToConstant: 18)
                ])
                stackView.addArrangedSubview(sepWrap)
            }

            let cell = NSView()
            cell.wantsLayer = true
            if item.runningApp?.isActive == true {
                cell.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.22).cgColor
                cell.layer?.cornerRadius = 6
            }
            cell.translatesAutoresizingMaskIntoConstraints = false
            cell.widthAnchor.constraint(equalToConstant: 35).isActive = true
            cell.heightAnchor.constraint(equalToConstant: 30).isActive = true

            let btn = NSImageView()
            btn.image = item.icon
            btn.imageScaling = .scaleProportionallyUpOrDown
            btn.toolTip = item.name
            btn.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(btn)

            NSLayoutConstraint.activate([
                btn.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                btn.topAnchor.constraint(equalTo: cell.topAnchor, constant: -2),
                btn.widthAnchor.constraint(equalToConstant: 35),
                btn.heightAnchor.constraint(equalToConstant: 35)
            ])

            if item.isRunning {
                let dot = NSView()
                dot.wantsLayer = true
                dot.layer?.backgroundColor = NSColor(calibratedRed: 0.188, green: 0.820, blue: 0.345, alpha: 1.0).cgColor // #30D158
                dot.layer?.cornerRadius = 3.0
                dot.layer?.borderWidth = 0.0
                dot.layer?.shadowColor = NSColor.black.cgColor
                dot.layer?.shadowRadius = 2.5
                dot.layer?.shadowOpacity = 0.9
                dot.layer?.shadowOffset = CGSize(width: 0, height: -0.5)
                dot.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(dot)
                NSLayoutConstraint.activate([
                    dot.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                    dot.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -2),
                    dot.widthAnchor.constraint(equalToConstant: 6),
                    dot.heightAnchor.constraint(equalToConstant: 6)
                ])
            }

            let tapBtn = NSButton(title: "", target: self, action: #selector(dockAppTapped(_:)))
            tapBtn.tag = idx
            tapBtn.isBordered = false
            tapBtn.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tapBtn)
            NSLayoutConstraint.activate([
                tapBtn.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                tapBtn.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                tapBtn.topAnchor.constraint(equalTo: cell.topAnchor),
                tapBtn.bottomAnchor.constraint(equalTo: cell.bottomAnchor)
            ])

            if item.runningApp != nil {
                let press = NSPressGestureRecognizer(target: self, action: #selector(dockAppLongPressed(_:)))
                press.allowedTouchTypes = [.direct]
                press.minimumPressDuration = 0.55
                cell.addGestureRecognizer(press)
            }

            appCells.append(cell)
            stackView.addArrangedSubview(cell)
        }
    }

    private func clampLeadingOffset(_ proposed: CGFloat) -> CGFloat {
        let contentW = stackView.fittingSize.width
        let containerW = clipContainer.bounds.width
        let minOffset = min(0, containerW - contentW)
        return max(minOffset, min(0, proposed))
    }

    private func cellIndex(atClipX x: CGFloat) -> Int? {
        let pt = CGPoint(x: x, y: 15.0)
        for (idx, cell) in appCells.enumerated() {
            let ptInCell = cell.convert(pt, from: clipContainer)
            if ptInCell.x >= 0 && ptInCell.x <= cell.bounds.width {
                return idx
            }
        }
        return nil
    }

    @objc private func dockAppTapped(_ sender: NSButton) {
        HubSettings.shared.triggerHaptic(.levelChange)
        activateApp(at: sender.tag)
    }

    @objc private func dockAppLongPressed(_ gr: NSPressGestureRecognizer) {
        guard gr.state == .began, let view = gr.view, let idx = appCells.firstIndex(of: view) else { return }
        quitApp(at: idx)
    }

    private func quitApp(at idx: Int) {
        guard idx >= 0 && idx < displayedApps.count, let running = displayedApps[idx].runningApp else { return }
        let appName = displayedApps[idx].name
        HubSettings.shared.triggerHaptic(.levelChange)
        running.terminate()
        showToast("Đã thoát \(appName)")
    }

    @objc private func handlePan(_ gesture: NSPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            panStartLeading = stackLeadingConstraint.constant
        case .changed:
            let dx = gesture.translation(in: clipContainer).x
            stackLeadingConstraint.constant = clampLeadingOffset(panStartLeading + dx)
        default:
            break
        }
    }

    @objc private func appTapped(_ sender: NSButton) {
        activateApp(at: sender.tag)
    }

    private func showToast(_ text: String) {
        toastLabel.stringValue = "  \(text)  "
        toastLabel.isHidden = false
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(hideToast), object: nil)
        perform(#selector(hideToast), with: nil, afterDelay: 1.0)
    }

    @objc private func hideToast() {
        toastLabel.isHidden = true
    }

    @objc private func handleSingleTap(_ gr: NSClickGestureRecognizer) {
        let loc = gr.location(in: clipContainer)
        for (idx, cell) in appCells.enumerated() {
            let ptInCell = cell.convert(CGPoint(x: loc.x, y: 15.0), from: clipContainer)
            if ptInCell.x >= 0 && ptInCell.x <= cell.bounds.width {
                HubSettings.shared.triggerHaptic(.levelChange)
                activateApp(at: idx)
                break
            }
        }
    }

    private func activateApp(at idx: Int) {
        guard idx >= 0 && idx < displayedApps.count else { return }
        let entry = displayedApps[idx]
        if let running = entry.runningApp, running.isActive {
            running.hide()
        } else {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: entry.bundleURL, configuration: config, completionHandler: nil)
        }
    }
}

// MARK: - TouchBarNotificationBannerView

final class TouchBarNotificationBannerView: NSView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let bodyLabel = NSTextField(labelWithString: "")
    private var dismissTimer: Timer? = nil
    private var targetBundleID: String? = nil

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.10, alpha: 0.94).cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.8
        layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.28).cgColor
        allowedTouchTypes = [.direct]

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = .white
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 4
        iconView.layer?.masksToBounds = true
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        bodyLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        bodyLabel.textColor = NSColor(calibratedWhite: 0.85, alpha: 1.0)
        bodyLabel.lineBreakMode = .byTruncatingTail
        bodyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bodyLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            bodyLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            bodyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            bodyLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        let tap = NSClickGestureRecognizer(target: self, action: #selector(bannerTapped))
        tap.allowedTouchTypes = [.direct]
        addGestureRecognizer(tap)

        let pan = NSPanGestureRecognizer(target: self, action: #selector(handleSwipe(_:)))
        pan.allowedTouchTypes = [.direct]
        addGestureRecognizer(pan)
    }

    func show(icon: NSImage?, title: String, body: String, appBundleID: String?) {
        if let img = icon {
            iconView.image = img
        } else if let bell = NSImage(systemSymbolName: "bell.fill", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            iconView.image = bell.withSymbolConfiguration(cfg) ?? bell
        }
        titleLabel.stringValue = title
        bodyLabel.stringValue = body
        targetBundleID = appBundleID

        HubSettings.shared.triggerHaptic(.levelChange)
        alphaValue = 0
        isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            self.animator().alphaValue = 1
        }
        dismissTimer?.invalidate()
        dismissTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { [weak self] _ in
            self?.dismiss()
        }
    }

    func dismiss() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        guard !isHidden else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            self.animator().alphaValue = 0
        }, completionHandler: {
            self.isHidden = true
            self.alphaValue = 1
        })
    }

    @objc private func bannerTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        if let bid = targetBundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
        dismiss()
    }

    @objc private func handleSwipe(_ gr: NSPanGestureRecognizer) {
        let tr = gr.translation(in: self)
        if gr.state == .changed && (tr.x > 30 || tr.y > 10) {
            HubSettings.shared.triggerHaptic(.alignment)
            dismiss()
        }
    }
}

// MARK: - ExpandedControlsView (Long Press: RGB, Auto-Start, Exit)

final class ExpandedControlsView: NSView {
    var onCollapse: (() -> Void)?
    var onHideAllButtons: (() -> Void)?

    private let rgbBtn = NSButton()
    private let autoStartBtn = NSButton()
    private let hapticBtn = NSButton()
    private let fullBarBtn = NSButton()
    private let notifBannerBtn = NSButton()
    private let smartSelBtn = NSButton()
    private let hideAllBtn = NSButton()
    private let exitBtn = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        refreshStates()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 6

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.horizontalScrollElasticity = .allowed
        scrollView.verticalScrollElasticity = .none
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        let docView = NSView()
        docView.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stack)
        scrollView.documentView = docView

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            docView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),

            stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: docView.centerYAnchor),
            stack.heightAnchor.constraint(equalToConstant: 30)
        ])

        configureButton(rgbBtn, title: "rainbow", tip: "RGB", action: #selector(toggleRGB))
        configureButton(autoStartBtn, title: "power", tip: "Auto-Start", action: #selector(toggleAutoStart))
        configureButton(hapticBtn, title: "hand.tap", tip: "Rung phản hồi", action: #selector(toggleHaptic))
        configureButton(fullBarBtn, title: "rectangle.expand.vertical", tip: "Full Touch Bar (Ẩn X & Control Strip)", action: #selector(toggleFullBar))
        configureButton(notifBannerBtn, title: "bell.fill", tip: "Thông báo thông minh trên Touch Bar", action: #selector(toggleNotifBanner))
        configureButton(smartSelBtn, title: "scissors", tip: "Thanh công cụ bôi đen thông minh", action: #selector(toggleSmartSel))
        configureButton(exitBtn, title: "xmark.circle", tip: "Exit", action: #selector(triggerExit))

        for btn in [rgbBtn, autoStartBtn, hapticBtn, fullBarBtn, notifBannerBtn, smartSelBtn, exitBtn] {
            let box = NSView()
            box.wantsLayer = true
            box.layer?.cornerRadius = 6
            box.layer?.borderWidth = 0.8
            box.layer?.masksToBounds = true
            box.translatesAutoresizingMaskIntoConstraints = false
            box.widthAnchor.constraint(equalToConstant: 30).isActive = true
            box.heightAnchor.constraint(equalToConstant: 30).isActive = true
            box.addSubview(btn)
            NSLayoutConstraint.activate([
                btn.leadingAnchor.constraint(equalTo: box.leadingAnchor),
                btn.trailingAnchor.constraint(equalTo: box.trailingAnchor),
                btn.topAnchor.constraint(equalTo: box.topAnchor),
                btn.bottomAnchor.constraint(equalTo: box.bottomAnchor)
            ])
            stack.addArrangedSubview(box)
        }
    }

    private func configureButton(_ btn: NSButton, title: String, tip: String, action: Selector) {
        if let sym = NSImage(systemSymbolName: title, accessibilityDescription: tip) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            btn.image = sym.withSymbolConfiguration(cfg) ?? sym
            btn.imagePosition = .imageOnly
            btn.imageScaling = .scaleNone
            btn.title = ""
        } else {
            btn.title = title
        }
        btn.toolTip = tip
        btn.target = self
        btn.action = action
        btn.setButtonType(.momentaryChange)
        btn.isBordered = false
        btn.contentTintColor = .white
        btn.translatesAutoresizingMaskIntoConstraints = false
    }

    func refreshStates() {
        let mutedActive = NSColor(calibratedWhite: 0.36, alpha: 0.92)
        let rgbSym: String
        switch HubSettings.shared.bgEffectMode {
        case .rgb: rgbSym = "rainbow"
        case .matrix: rgbSym = "square.grid.3x3.fill"
        case .systemHack: rgbSym = "terminal"
        }
        if let sym = NSImage(systemSymbolName: rgbSym, accessibilityDescription: "RGB") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            rgbBtn.image = sym.withSymbolConfiguration(cfg) ?? sym
        }
        applyToggleStyle(rgbBtn, isOn: HubSettings.shared.isRGBEnabled, glowColor: mutedActive)
        applyToggleStyle(autoStartBtn, isOn: HubSettings.shared.isAutoStartEnabled, glowColor: mutedActive)
        applyToggleStyle(hapticBtn, isOn: HubSettings.shared.isHapticEnabled, glowColor: mutedActive)
        applyToggleStyle(fullBarBtn, isOn: HubSettings.shared.isFullTouchBarEnabled, glowColor: mutedActive)
        applyToggleStyle(notifBannerBtn, isOn: HubSettings.shared.isNotificationBannerEnabled, glowColor: mutedActive)
        applyToggleStyle(smartSelBtn, isOn: HubSettings.shared.isSmartSelectionEnabled, glowColor: mutedActive)
        applyToggleStyle(hideAllBtn, isOn: false, glowColor: mutedActive)

        exitBtn.superview?.layer?.backgroundColor = NSColor(calibratedRed: 0.42, green: 0.16, blue: 0.18, alpha: 0.85).cgColor
        exitBtn.superview?.layer?.borderColor = NSColor(calibratedRed: 0.72, green: 0.32, blue: 0.34, alpha: 0.85).cgColor
        exitBtn.contentTintColor = .white
    }

    private func applyToggleStyle(_ btn: NSButton, isOn: Bool, glowColor: NSColor) {
        let targetLayer = btn.superview?.layer ?? btn.layer
        if isOn {
            targetLayer?.backgroundColor = glowColor.cgColor
            targetLayer?.borderColor = NSColor(calibratedWhite: 0.72, alpha: 0.75).cgColor
            targetLayer?.shadowOpacity = 0.0
            btn.contentTintColor = .white
            btn.alphaValue = 1.0
        } else {
            targetLayer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.85).cgColor
            targetLayer?.borderColor = NSColor(calibratedWhite: 0.35, alpha: 0.6).cgColor
            targetLayer?.shadowOpacity = 0.0
            btn.contentTintColor = NSColor(calibratedWhite: 0.52, alpha: 1.0)
            btn.alphaValue = 0.65
        }
    }

    @objc private func toggleRGB() {
        HubSettings.shared.triggerHaptic(.alignment)
        if !HubSettings.shared.isRGBEnabled {
            HubSettings.shared.isRGBEnabled = true
            HubSettings.shared.bgEffectMode = .rgb
        } else {
            switch HubSettings.shared.bgEffectMode {
            case .rgb: HubSettings.shared.bgEffectMode = .matrix
            case .matrix: HubSettings.shared.bgEffectMode = .systemHack
            case .systemHack: HubSettings.shared.isRGBEnabled = false
            }
        }
        refreshStates()
    }

    @objc private func toggleNotifBanner() {
        HubSettings.shared.triggerHaptic(.alignment)
        if !HubSettings.shared.isNotificationBannerEnabled && !AXIsProcessTrusted() {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            promptAccessibilityOnce()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
        HubSettings.shared.isNotificationBannerEnabled.toggle()
        let on = HubSettings.shared.isNotificationBannerEnabled
        if let root = superview?.superview as? TouchBarRootView {
            if on { root.startNotificationBannerMonitoring() }
            else { root.stopNotificationBannerMonitoring() }
        }
        refreshStates()
    }

    @objc private func toggleSmartSel() {
        HubSettings.shared.triggerHaptic(.alignment)
        HubSettings.shared.isSmartSelectionEnabled.toggle()
        refreshStates()
    }

    @objc private func toggleAutoStart() {
        HubSettings.shared.isAutoStartEnabled.toggle()
        refreshStates()
    }

    @objc private func toggleHaptic() {
        HubSettings.shared.isHapticEnabled.toggle()
        if HubSettings.shared.isHapticEnabled {
            HubSettings.shared.triggerHaptic(.generic)
        }
        refreshStates()
    }

    @objc private func toggleFullBar() {
        HubSettings.shared.triggerHaptic(.alignment)
        HubSettings.shared.isFullTouchBarEnabled.toggle()
        refreshStates()
    }

    @objc private func triggerHideAll() {
        HubSettings.shared.triggerHaptic(.alignment)
        onHideAllButtons?()
    }

    @objc private func togglePet() {
        HubSettings.shared.isPetEnabled.toggle()
        refreshStates()
    }

    @objc private func triggerExit() {
        NSApp.terminate(nil)
    }
}

import Cocoa
import Carbon.HIToolbox

// MARK: - Holdable Scroll Button (Tap or Press-and-Hold)

private final class HoldScrollButton: NSButton {
    var onStep: (() -> Void)?
    private var holdDelayTimer: Timer?
    private var repeatTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowedTouchTypes = [.direct]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func beginHold() {
        stopHold()
        HubSettings.shared.triggerHaptic(.generic)
        onStep?()
        holdDelayTimer = Timer.scheduledTimer(withTimeInterval: 0.28, repeats: false) { [weak self] _ in
            self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.055, repeats: true) { [weak self] _ in
                self?.onStep?()
            }
        }
    }

    private func stopHold() {
        holdDelayTimer?.invalidate()
        holdDelayTimer = nil
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    override func mouseDown(with event: NSEvent) { beginHold() }
    override func mouseUp(with event: NSEvent) { stopHold() }
    override func touchesBegan(with event: NSEvent) { beginHold() }
    override func touchesEnded(with event: NSEvent) { stopHold() }
    override func touchesCancelled(with event: NSEvent) { stopHold() }
}

// MARK: - MouseAxisSliderView (48x30 pt Touch Slider for X/Y Cursor + Left/Right Click, 0% CPU on release)

private final class MouseAxisSliderView: NSView {
    enum Axis {
        case horizontal // ↔ X + Left Click
        case vertical   // ↕ Y + Right Click
    }

    private let axis: Axis
    private let sliderWidth: CGFloat = 48
    private let sliderHeight: CGFloat = 30
    private let maxOffset: CGFloat = 14
    private let maxSpeed: CGFloat = 15.0

    private let trackLayer = CALayer()
    private let knobLayer = CAShapeLayer()
    private let symbolLabel = NSTextField(labelWithString: "")

    private var touchStartTime: TimeInterval = 0
    private var startX: CGFloat = 0
    private var activeTouchIdentity: AnyObject?
    private var isDragging = false
    private var normValue: CGFloat = 0
    private var moveTimer: Timer?
    private var lastClickTime: TimeInterval = 0

    init(axis: Axis) {
        self.axis = axis
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopMoveTimer()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        layer?.cornerRadius = 6
        layer?.borderWidth = 0.8
        layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        allowedTouchTypes = [.direct]
        wantsRestingTouches = false
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: sliderWidth).isActive = true
        heightAnchor.constraint(equalToConstant: sliderHeight).isActive = true

        // Subtle horizontal track groove
        trackLayer.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor
        trackLayer.cornerRadius = 1.5
        trackLayer.frame = NSRect(x: 8, y: (sliderHeight - 3) / 2, width: sliderWidth - 16, height: 3)
        layer?.addSublayer(trackLayer)

        // Glowing sliding knob
        let knobSize: CGFloat = 12
        let knobRect = NSRect(x: -knobSize / 2, y: -knobSize / 2, width: knobSize, height: knobSize)
        knobLayer.path = CGPath(ellipseIn: knobRect, transform: nil)
        knobLayer.fillColor = NSColor(calibratedRed: 0.88, green: 0.94, blue: 1.0, alpha: 0.95).cgColor
        knobLayer.strokeColor = NSColor.white.cgColor
        knobLayer.lineWidth = 0.8
        knobLayer.shadowColor = NSColor(calibratedRed: 0.55, green: 0.82, blue: 1.0, alpha: 1.0).cgColor
        knobLayer.shadowRadius = 3.5
        knobLayer.shadowOpacity = 0.7
        knobLayer.shadowOffset = .zero
        knobLayer.position = NSPoint(x: sliderWidth / 2, y: sliderHeight / 2)
        layer?.addSublayer(knobLayer)

        // Tiny axis indicator (↔ / ↕)
        symbolLabel.stringValue = (axis == .horizontal) ? "↔" : "↕"
        symbolLabel.font = NSFont.systemFont(ofSize: 8.5, weight: .bold)
        symbolLabel.textColor = NSColor(calibratedWhite: 1.0, alpha: 0.45)
        symbolLabel.alignment = .center
        symbolLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbolLabel)
        NSLayoutConstraint.activate([
            symbolLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbolLabel.topAnchor.constraint(equalTo: topAnchor, constant: 1)
        ])
    }

    func stopActive() {
        stopMoveTimer()
        resetKnob(animated: false)
    }

    private func beginTouch(at x: CGFloat) {
        knobLayer.removeAllAnimations()
        touchStartTime = CACurrentMediaTime()
        startX = x
        isDragging = false
        normValue = 0
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.06)
        knobLayer.transform = CATransform3DMakeScale(0.92, 0.92, 1)
        CATransaction.commit()
    }

    private func moveTouch(to x: CGFloat) {
        let dx0 = x - startX
        let deadzone: CGFloat = 1.2
        let effX: CGFloat = abs(dx0) < deadzone ? 0 : (dx0 - (dx0 > 0 ? deadzone : -deadzone))
        let clampedOffset = max(-maxOffset, min(maxOffset, effX * 1.15))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        knobLayer.position = NSPoint(x: sliderWidth / 2 + clampedOffset, y: sliderHeight / 2)
        CATransaction.commit()
        CATransaction.flush()

        normValue = max(-1.0, min(1.0, clampedOffset / maxOffset))

        let elapsed = CACurrentMediaTime() - touchStartTime
        if !isDragging && (abs(dx0) >= 2.2 || elapsed >= 0.22) {
            isDragging = true
            startMoveTimer()
        }
    }

    private func endTouch(at x: CGFloat) {
        let elapsed = CACurrentMediaTime() - touchStartTime
        let dx0 = abs(x - startX)
        stopMoveTimer()

        if !isDragging && elapsed < 0.22 && dx0 < 2.5 {
            performClick()
        }
        isDragging = false
        activeTouchIdentity = nil
        normValue = 0
        resetKnob(animated: true)
    }

    private func performClick() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.06)
        knobLayer.transform = CATransform3DMakeScale(0.84, 0.84, 1)
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.resetKnob(animated: true)
        }

        HubSettings.shared.triggerHaptic(.levelChange)
        let pos = currentCGMousePoint()

        if axis == .horizontal {
            let now = CACurrentMediaTime()
            let clickCount: Int64 = (now - lastClickTime) < 0.35 ? 2 : 1
            lastClickTime = (clickCount == 2) ? 0 : now
            if let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: pos, mouseButton: .left),
               let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: pos, mouseButton: .left) {
                down.setIntegerValueField(.mouseEventClickState, value: clickCount)
                up.setIntegerValueField(.mouseEventClickState, value: clickCount)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
        } else {
            if let down = CGEvent(mouseEventSource: nil, mouseType: .rightMouseDown, mouseCursorPosition: pos, mouseButton: .right),
               let up = CGEvent(mouseEventSource: nil, mouseType: .rightMouseUp, mouseCursorPosition: pos, mouseButton: .right) {
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
        }
    }

    private func startMoveTimer() {
        guard moveTimer == nil else { return }
        moveTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepCursor()
        }
    }

    private func stopMoveTimer() {
        moveTimer?.invalidate()
        moveTimer = nil
    }

    private func stepCursor() {
        let speed = (normValue >= 0 ? 1.0 : -1.0) * pow(abs(normValue), 1.8) * maxSpeed
        guard abs(speed) > 0.01 else { return }

        var pt = currentCGMousePoint()
        if axis == .horizontal {
            pt.x += speed
        } else {
            // Left (dx < 0) -> Down (y increases), Right (dx > 0) -> Up (y decreases)
            pt.y -= speed
        }

        let screenH = NSScreen.main?.frame.height ?? 900
        let screenW = NSScreen.main?.frame.width ?? 1440
        pt.x = max(0, min(screenW - 1, pt.x))
        pt.y = max(0, min(screenH - 1, pt.y))

        if let ev = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left) {
            ev.post(tap: .cghidEventTap)
        }
    }

    private func currentCGMousePoint() -> CGPoint {
        let nsPt = NSEvent.mouseLocation
        let mainH = NSScreen.screens.first?.frame.height ?? (NSScreen.main?.frame.height ?? 900)
        return CGPoint(x: nsPt.x, y: mainH - nsPt.y)
    }

    private func resetKnob(animated: Bool) {
        let center = NSPoint(x: sliderWidth / 2, y: sliderHeight / 2)
        if animated {
            let spring = CASpringAnimation(keyPath: "position")
            spring.fromValue = NSValue(point: knobLayer.position)
            spring.toValue = NSValue(point: center)
            spring.damping = 14
            spring.stiffness = 260
            spring.duration = spring.settlingDuration
            knobLayer.position = center
            knobLayer.add(spring, forKey: "springBack")

            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            knobLayer.transform = CATransform3DIdentity
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            knobLayer.position = center
            knobLayer.transform = CATransform3DIdentity
            CATransaction.commit()
        }
    }

    override func touchesBegan(with event: NSEvent) {
        if let t = event.touches(matching: .began, in: self).first {
            activeTouchIdentity = t.identity as AnyObject
            beginTouch(at: t.location(in: self).x)
        }
    }

    override func touchesMoved(with event: NSEvent) {
        let touches = event.touches(matching: .moved, in: self)
        let match = touches.first { ($0.identity as AnyObject).isEqual(activeTouchIdentity) } ?? touches.first
        if let t = match {
            moveTouch(to: t.location(in: self).x)
        }
    }

    override func touchesEnded(with event: NSEvent) {
        let touches = event.touches(matching: .ended, in: self)
        let match = touches.first { ($0.identity as AnyObject).isEqual(activeTouchIdentity) } ?? touches.first
        endTouch(at: match?.location(in: self).x ?? startX)
    }

    override func touchesCancelled(with event: NSEvent) {
        endTouch(at: startX)
    }

    override func mouseDown(with event: NSEvent) {
        beginTouch(at: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseDragged(with event: NSEvent) {
        moveTouch(to: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseUp(with event: NSEvent) {
        endTouch(at: convert(event.locationInWindow, from: nil).x)
    }
}

// MARK: - GesturePadView (Event-Driven, 0% CPU when idle)

private final class GesturePadScrollView: NSScrollView, NSGestureRecognizerDelegate {
    override func layout() {
        super.layout()
        for gr in gestureRecognizers { gr.delegate = self }
        for gr in contentView.gestureRecognizers { gr.delegate = self }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        let loc = gestureRecognizer.location(in: self)
        if let hit = hitTest(loc), hit is MouseAxisSliderView || hit.superview is MouseAxisSliderView {
            return false
        }
        return true
    }
}

final class GesturePadView: NSView {
    private static let syntheticScrollTag: Int64 = 0x535442

    private let stack = NSStackView()
    private let mouseSliderX = MouseAxisSliderView(axis: .horizontal)
    private let mouseSliderY = MouseAxisSliderView(axis: .vertical)
    private let autoScrollBtn = NSButton()
    private let pageUpBtn = HoldScrollButton()
    private let pageDownBtn = HoldScrollButton()
    private let topBtn = NSButton()
    private let fullscreenBtn = NSButton()
    private let missionControlBtn = NSButton()
    private let desktopBtn = NSButton()

    private var autoScrollCap: NSView!
    private var autoScrollIconView: NSImageView?
    private var autoScrollLabel: NSTextField!
    private var stageManagerCap: NSView!
    private var pinnedWindow: PinnedImageWindow?

    private var autoScrollSpeed: Int = 0 // 0 = off, 1 = 1x, 2 = 2x, 3 = 3x
    private var autoScrollTimer: Timer?
    private var userInterruptMonitor: Any?
    private var sleepObserver: Any?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let obs = sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        stopActive()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        let scrollView = GesturePadScrollView()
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
        stack.spacing = 6
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stack)
        scrollView.documentView = docView

        let autoCap = makeFnCap(width: 36, symbol: "arrow.down.circle", text: nil, action: #selector(autoScrollTapped))
        autoScrollCap = autoCap.cap
        autoScrollIconView = autoCap.cap.subviews.compactMap { $0 as? NSImageView }.first
        let speedLbl = NSTextField(labelWithString: "1x")
        speedLbl.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        speedLbl.textColor = .white
        speedLbl.alignment = .center
        speedLbl.isSelectable = false
        speedLbl.isHidden = true
        speedLbl.translatesAutoresizingMaskIntoConstraints = false
        if let topBtn = autoCap.cap.subviews.last {
            autoCap.cap.addSubview(speedLbl, positioned: .below, relativeTo: topBtn)
        } else {
            autoCap.cap.addSubview(speedLbl)
        }
        NSLayoutConstraint.activate([
            speedLbl.centerXAnchor.constraint(equalTo: autoCap.cap.centerXAnchor),
            speedLbl.centerYAnchor.constraint(equalTo: autoCap.cap.centerYAnchor)
        ])
        autoScrollLabel = speedLbl

        let upCap = makeFnHoldCap(width: 36, symbol: "chevron.up", tip: "Cuộn lên 1 trang (nhấn giữ để cuộn liên tục)") { [weak self] in
            self?.postPixelScroll(deltaY: 260)
        }
        let downCap = makeFnHoldCap(width: 36, symbol: "chevron.down", tip: "Cuộn xuống 1 trang (nhấn giữ để cuộn liên tục)") { [weak self] in
            self?.postPixelScroll(deltaY: -260)
        }
        let scrollPill = NSView()
        scrollPill.wantsLayer = true
        scrollPill.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        scrollPill.layer?.cornerRadius = 6
        scrollPill.layer?.borderWidth = 0.8
        scrollPill.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        scrollPill.translatesAutoresizingMaskIntoConstraints = false
        scrollPill.heightAnchor.constraint(equalToConstant: 30).isActive = true
        upCap.layer?.backgroundColor = NSColor.clear.cgColor
        upCap.layer?.borderWidth = 0
        downCap.layer?.backgroundColor = NSColor.clear.cgColor
        downCap.layer?.borderWidth = 0
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.22).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false
        let pillStack = NSStackView(views: [upCap, divider, downCap])
        pillStack.orientation = .horizontal
        pillStack.spacing = 0
        pillStack.alignment = .centerY
        pillStack.translatesAutoresizingMaskIntoConstraints = false
        scrollPill.addSubview(pillStack)
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.heightAnchor.constraint(equalToConstant: 16),
            pillStack.leadingAnchor.constraint(equalTo: scrollPill.leadingAnchor),
            pillStack.trailingAnchor.constraint(equalTo: scrollPill.trailingAnchor),
            pillStack.topAnchor.constraint(equalTo: scrollPill.topAnchor),
            pillStack.bottomAnchor.constraint(equalTo: scrollPill.bottomAnchor)
        ])

        let topCap = makeFnCap(width: 36, symbol: "arrow.up.to.line", text: nil, action: #selector(scrollToTopTapped)).cap
        let fullCap = makeFnCap(width: 36, symbol: "arrow.up.left.and.arrow.down.right", text: nil, action: #selector(fullscreenTapped)).cap
        let mcCap = makeFnCap(width: 36, symbol: "square.grid.2x2", text: nil, action: #selector(missionControlTapped)).cap
        let stageCap = makeFnCap(width: 36, symbol: "rectangle.3.group", text: nil, action: #selector(stageManagerTapped)).cap
        stageManagerCap = stageCap
        let snapLeftCap = makeFnCap(width: 36, symbol: "rectangle.lefthalf.inset.filled", text: nil, action: #selector(snapLeftTapped)).cap
        let snapRightCap = makeFnCap(width: 36, symbol: "rectangle.righthalf.inset.filled", text: nil, action: #selector(snapRightTapped)).cap
        let pinCap = makeFnCap(width: 36, symbol: "pin.fill", text: nil, action: #selector(pinScreenshotTapped)).cap
        let ocrCap = makeFnCap(width: 36, symbol: "text.viewfinder", text: nil, action: #selector(ocrTapped)).cap

        [mouseSliderX, mouseSliderY, autoCap.cap, scrollPill, topCap, fullCap, mcCap, stageCap, snapLeftCap, snapRightCap, pinCap, ocrCap].forEach {
            stack.addArrangedSubview($0)
        }

        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            docView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
            stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: docView.centerYAnchor)
        ])

        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stopActive()
        }

        updateAutoScrollUI()
        updateStageManagerUI()
    }

    private func makeFnKeyCap(width: CGFloat) -> NSView {
        let cap = NSView()
        cap.wantsLayer = true
        cap.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        cap.layer?.cornerRadius = 6
        cap.layer?.borderWidth = 0.8
        cap.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        cap.translatesAutoresizingMaskIntoConstraints = false
        cap.widthAnchor.constraint(equalToConstant: width).isActive = true
        cap.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return cap
    }

    private func makeFnCap(width: CGFloat, symbol: String, text: String?, action: Selector) -> (cap: NSView, label: NSTextField?) {
        let cap = makeFnKeyCap(width: width)
        let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
        let iv = NSImageView(image: img?.withSymbolConfiguration(cfg) ?? img ?? NSImage())
        iv.contentTintColor = .white
        iv.translatesAutoresizingMaskIntoConstraints = false
        cap.addSubview(iv)

        var lblOut: NSTextField? = nil
        if let t = text {
            let lbl = NSTextField(labelWithString: t)
            lbl.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
            lbl.textColor = .white
            lbl.translatesAutoresizingMaskIntoConstraints = false
            cap.addSubview(lbl)
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 6),
                iv.centerYAnchor.constraint(equalTo: cap.centerYAnchor),
                lbl.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 3),
                lbl.centerYAnchor.constraint(equalTo: cap.centerYAnchor)
            ])
            lblOut = lbl
        } else {
            NSLayoutConstraint.activate([
                iv.centerXAnchor.constraint(equalTo: cap.centerXAnchor),
                iv.centerYAnchor.constraint(equalTo: cap.centerYAnchor)
            ])
        }

        let btn = NSButton(title: "", target: self, action: action)
        btn.isBordered = false
        btn.translatesAutoresizingMaskIntoConstraints = false
        cap.addSubview(btn)
        NSLayoutConstraint.activate([
            btn.leadingAnchor.constraint(equalTo: cap.leadingAnchor),
            btn.trailingAnchor.constraint(equalTo: cap.trailingAnchor),
            btn.topAnchor.constraint(equalTo: cap.topAnchor),
            btn.bottomAnchor.constraint(equalTo: cap.bottomAnchor)
        ])
        return (cap, lblOut)
    }

    private func makeFnHoldCap(width: CGFloat, symbol: String, tip: String, onStep: @escaping () -> Void) -> NSView {
        let cap = makeFnKeyCap(width: width)
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        let iv = NSImageView(image: img?.withSymbolConfiguration(cfg) ?? img ?? NSImage())
        iv.contentTintColor = .white
        iv.translatesAutoresizingMaskIntoConstraints = false
        cap.addSubview(iv)
        NSLayoutConstraint.activate([
            iv.centerXAnchor.constraint(equalTo: cap.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: cap.centerYAnchor)
        ])

        let btn = HoldScrollButton()
        btn.title = ""
        btn.isBordered = false
        btn.toolTip = tip
        btn.onStep = onStep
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

    func stopActive() {
        stopAutoScroll()
        mouseSliderX.stopActive()
        mouseSliderY.stopActive()
    }

    // MARK: - Auto-Scroll

    @objc private func autoScrollTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        autoScrollSpeed = (autoScrollSpeed + 1) % 4
        if autoScrollSpeed == 0 {
            stopAutoScroll()
        } else {
            startAutoScroll()
        }
    }

    private func startAutoScroll() {
        autoScrollTimer?.invalidate()
        let stepY: Int32
        let interval: TimeInterval
        switch autoScrollSpeed {
        case 1:
            stepY = -1
            interval = 0.035
        case 2:
            stepY = -2
            interval = 0.028
        default:
            stepY = -4
            interval = 0.022
        }
        autoScrollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.postPixelScroll(deltaY: stepY)
        }
        if userInterruptMonitor == nil {
            userInterruptMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { [weak self] event in
                if event.type == .scrollWheel,
                   let cg = event.cgEvent,
                   cg.getIntegerValueField(.eventSourceUserData) == Self.syntheticScrollTag {
                    return
                }
                DispatchQueue.main.async {
                    self?.stopAutoScroll()
                }
            }
        }
        updateAutoScrollUI()
        updateStageManagerUI()
    }

    private func stopAutoScroll() {
        autoScrollSpeed = 0
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
        if let mon = userInterruptMonitor {
            NSEvent.removeMonitor(mon)
            userInterruptMonitor = nil
        }
        updateAutoScrollUI()
        updateStageManagerUI()
    }

    private func updateAutoScrollUI() {
        if autoScrollSpeed == 0 {
            autoScrollIconView?.isHidden = false
            autoScrollLabel?.isHidden = true
            autoScrollCap?.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
            autoScrollCap?.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        } else {
            autoScrollIconView?.isHidden = true
            autoScrollLabel?.isHidden = false
            autoScrollLabel?.stringValue = "\(autoScrollSpeed)x"
            autoScrollCap?.layer?.backgroundColor = NSColor(calibratedWhite: 0.36, alpha: 0.92).cgColor
            autoScrollCap?.layer?.borderColor = NSColor(calibratedWhite: 0.72, alpha: 0.75).cgColor
        }
    }

    private func postPixelScroll(deltaY: Int32) {
        guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: deltaY, wheel2: 0, wheel3: 0) else { return }
        ev.setIntegerValueField(.eventSourceUserData, value: Self.syntheticScrollTag)
        ev.post(tap: .cghidEventTap)
    }

    // MARK: - Actions

    @objc private func scrollToTopTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        postKeyCombo(keyCode: CGKeyCode(kVK_UpArrow), flags: .maskCommand)
    }

    @objc private func fullscreenTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        postKeyCombo(keyCode: CGKeyCode(kVK_ANSI_F), flags: [.maskControl, .maskCommand])
    }

    @objc private func missionControlTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        let mcURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        if FileManager.default.fileExists(atPath: mcURL.path) {
            NSWorkspace.shared.openApplication(at: mcURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            postKeyCombo(keyCode: CGKeyCode(kVK_UpArrow), flags: .maskControl)
        }
    }

    @objc private func showDesktopTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        postKeyCombo(keyCode: CGKeyCode(kVK_F3), flags: .maskCommand)
    }

    @objc private func stageManagerTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        let suite = UserDefaults(suiteName: "com.apple.WindowManager")
        let current = suite?.bool(forKey: "GloballyEnabled") ?? false
        let next = !current
        suite?.set(next, forKey: "GloballyEnabled")
        DistributedNotificationCenter.default().post(
            name: NSNotification.Name("com.apple.WindowManager.GloballyEnabledDidChange"),
            object: nil
        )
        updateStageManagerUI(forcedState: next)
    }

    private func updateStageManagerUI(forcedState: Bool? = nil) {
        let isOn = forcedState ?? (UserDefaults(suiteName: "com.apple.WindowManager")?.bool(forKey: "GloballyEnabled") ?? false)
        if isOn {
            stageManagerCap?.layer?.backgroundColor = NSColor(calibratedWhite: 0.36, alpha: 0.92).cgColor
            stageManagerCap?.layer?.borderColor = NSColor(calibratedWhite: 0.72, alpha: 0.75).cgColor
        } else {
            stageManagerCap?.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
            stageManagerCap?.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        }
    }

    @objc private func snapLeftTapped() {
        snapFrontWindow(leftHalf: true)
    }

    @objc private func snapRightTapped() {
        snapFrontWindow(leftHalf: false)
    }

    private func snapFrontWindow(leftHalf: Bool) {
        HubSettings.shared.triggerHaptic(.alignment)
        guard let app = NSWorkspace.shared.frontmostApplication,
              let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let appElem = AXUIElementCreateApplication(app.processIdentifier)
        var focusedWin: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElem, kAXFocusedWindowAttribute as CFString, &focusedWin) == .success,
              let win = focusedWin else { return }

        let vis = screen.visibleFrame
        let mainH = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let halfW = floor(vis.width / 2.0)
        var targetPos = CGPoint(
            x: leftHalf ? vis.minX : (vis.minX + halfW),
            y: mainH - vis.maxY
        )
        var targetSize = CGSize(width: halfW, height: vis.height)

        if let posVal = AXValueCreate(.cgPoint, &targetPos) {
            AXUIElementSetAttributeValue(win as! AXUIElement, kAXPositionAttribute as CFString, posVal)
        }
        if let sizeVal = AXValueCreate(.cgSize, &targetSize) {
            AXUIElementSetAttributeValue(win as! AXUIElement, kAXSizeAttribute as CFString, sizeVal)
        }
    }

    // MARK: - Pin Screenshot

    @objc private func pinScreenshotTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        var image = NSImage(pasteboard: .general)
        if image == nil {
            let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
            if let files = try? FileManager.default.contentsOfDirectory(at: desktop, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]) {
                let imgs = files.filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
                let sorted = imgs.sorted {
                    let d1 = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                    let d2 = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                    return d1 > d2
                }
                if let latest = sorted.first {
                    image = NSImage(contentsOf: latest)
                }
            }
        }
        guard let finalImg = image else { return }
        if let existing = pinnedWindow, existing.isVisible {
            existing.updateImage(finalImg)
            existing.orderFrontRegardless()
        } else {
            let win = PinnedImageWindow(image: finalImg)
            win.onClose = { [weak self] in
                self?.pinnedWindow = nil
            }
            win.orderFrontRegardless()
            pinnedWindow = win
        }
    }

    @objc private func ocrTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        NotificationCenter.default.post(name: Notification.Name("com.supertouchbar.triggerOCR"), object: nil)
    }

    private func postKeyCombo(keyCode: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .hidSystemState)
        if let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
           let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) {
            down.flags = flags
            up.flags = flags
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - PinnedImageWindow (CleanShot-style: Drag, Scroll-Zoom, Double-Click Ghost, Copy)

private final class PinnedImageWindow: NSWindow {
    var onClose: (() -> Void)?
    private let imageView = NSImageView()
    private let toastLabel = NSTextField(labelWithString: "Đã chép ảnh!")
    private var currentImage: NSImage
    private var imageAspectRatio: CGFloat = 1.0
    private var isGhost = false

    init(image: NSImage) {
        self.currentImage = image
        let ratio = image.size.height > 0 ? (image.size.width / image.size.height) : 1.0
        self.imageAspectRatio = max(0.2, min(5.0, ratio))
        let w: CGFloat = min(560, max(340, image.size.width * 0.95))
        let h: CGFloat = max(220, w / self.imageAspectRatio)
        let mouse = NSEvent.mouseLocation
        let rect = NSRect(x: mouse.x - w / 2, y: mouse.y - h / 2, width: w, height: h)

        super.init(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let container = NSView(frame: NSRect(origin: .zero, size: NSSize(width: w, height: h)))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedWhite: 0.10, alpha: 0.92).cgColor
        container.layer?.cornerRadius = 8
        container.layer?.borderWidth = 1.0
        container.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.25).cgColor
        container.layer?.masksToBounds = true

        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.setContentCompressionResistancePriority(.fittingSizeCompression, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.fittingSizeCompression, for: .vertical)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(imageView)

        let dragOverlay = DragGhostOverlayView(frame: container.bounds)
        dragOverlay.autoresizingMask = [.width, .height]
        dragOverlay.onDoubleClick = { [weak self] in
            self?.doubleClicked()
        }
        container.addSubview(dragOverlay)

        let closeBtn = NSButton()
        closeBtn.title = "×"
        closeBtn.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        closeBtn.isBordered = false
        closeBtn.wantsLayer = true
        closeBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.15, alpha: 0.85).cgColor
        closeBtn.layer?.cornerRadius = 9
        closeBtn.contentTintColor = .white
        closeBtn.target = self
        closeBtn.action = #selector(closeTapped)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(closeBtn)

        let copyBtn = NSButton()
        copyBtn.title = "⧉"
        copyBtn.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        copyBtn.isBordered = false
        copyBtn.wantsLayer = true
        copyBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.15, alpha: 0.85).cgColor
        copyBtn.layer?.cornerRadius = 9
        copyBtn.contentTintColor = .white
        copyBtn.toolTip = "Sao chép ảnh"
        copyBtn.target = self
        copyBtn.action = #selector(copyTapped)
        copyBtn.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(copyBtn)

        toastLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.9)
        toastLabel.drawsBackground = true
        toastLabel.isBezeled = false
        toastLabel.alignment = .center
        toastLabel.wantsLayer = true
        toastLabel.layer?.cornerRadius = 5
        toastLabel.isHidden = true
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(toastLabel)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: container.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            closeBtn.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            closeBtn.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            closeBtn.widthAnchor.constraint(equalToConstant: 18),
            closeBtn.heightAnchor.constraint(equalToConstant: 18),

            copyBtn.leadingAnchor.constraint(equalTo: closeBtn.trailingAnchor, constant: 4),
            copyBtn.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            copyBtn.widthAnchor.constraint(equalToConstant: 18),
            copyBtn.heightAnchor.constraint(equalToConstant: 18),

            toastLabel.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            toastLabel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            toastLabel.widthAnchor.constraint(equalToConstant: 96),
            toastLabel.heightAnchor.constraint(equalToConstant: 22)
        ])

        contentView = container
    }

    func updateImage(_ image: NSImage) {
        currentImage = image
        imageView.image = image
        let ratio = image.size.height > 0 ? (image.size.width / image.size.height) : 1.0
        imageAspectRatio = max(0.2, min(5.0, ratio))
        let w = frame.width
        let h = max(120, w / imageAspectRatio)
        setFrame(NSRect(x: frame.origin.x, y: frame.origin.y, width: w, height: h), display: true)
    }

    @objc private func closeTapped() {
        onClose?()
        orderOut(nil)
        TouchBarController.shared?.presentFullScreenTouchBar()
    }

    @objc private func copyTapped() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([currentImage])
        HubSettings.shared.triggerHaptic(.alignment)
        toastLabel.isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.toastLabel.isHidden = true
        }
    }

    @objc private func doubleClicked() {
        isGhost.toggle()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            self.animator().alphaValue = self.isGhost ? 0.45 : 1.0
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase == [] else { return }
        let delta = max(-10.0, min(10.0, event.scrollingDeltaY))
        guard abs(delta) > 0.2 else { return }
        let cur = frame
        let newW = max(48, min(900, cur.width + delta * 1.5))
        let newH = newW / imageAspectRatio
        let dx = (newW - cur.width) / 2.0
        let dy = (newH - cur.height) / 2.0
        let vis = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let clampedX = max(vis.minX, min(vis.maxX - newW, cur.origin.x - dx))
        let clampedY = max(vis.minY, min(vis.maxY - newH, cur.origin.y - dy))
        setFrame(NSRect(x: clampedX, y: clampedY, width: newW, height: newH), display: true)
    }
}

private final class DragGhostOverlayView: NSView {
    var onDoubleClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
        } else {
            window?.performDrag(with: event)
        }
    }
}

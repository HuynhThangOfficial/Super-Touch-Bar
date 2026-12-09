import Cocoa

// MARK: - RulerView (Event-Driven 0% CPU Physical Touch Bar Ruler)

final class RulerView: NSView {
    private enum Unit {
        case cm
        case inch
    }

    private var unit: Unit = .cm
    // MacBook Pro Touch Bar is ~227 PPI (113.5 pt per inch at 2x Retina -> ~44.685 pt per cm)
    private let ptPerInch: CGFloat = 113.5
    private let ptPerCm: CGFloat = 44.685
    private let originX: CGFloat = 8

    private var markerX: CGFloat? = nil
    private var marker2X: CGFloat? = nil
    private var zeroOffsetPt: CGFloat = 0
    private var lastTickIndex: Int = -1

    private let unitBtn = NSButton()
    private let zeroBtn = NSButton()
    private let readoutLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func stopActive() {}

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 6
        allowedTouchTypes = [.direct]
        wantsRestingTouches = false

        configureTinyButton(unitBtn, title: "cm", action: #selector(toggleUnit))
        configureTinyButton(zeroBtn, title: "0", action: #selector(toggleZero))
        zeroBtn.toolTip = "Đặt mốc Zero (Set 0)"

        readoutLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        readoutLabel.textColor = NSColor(calibratedRed: 0.45, green: 0.88, blue: 1.0, alpha: 0.95)
        readoutLabel.alignment = .right
        readoutLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(readoutLabel)

        NSLayoutConstraint.activate([
            readoutLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            readoutLabel.topAnchor.constraint(equalTo: topAnchor, constant: 1),

            unitBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            unitBtn.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            unitBtn.widthAnchor.constraint(equalToConstant: 24),
            unitBtn.heightAnchor.constraint(equalToConstant: 15),

            zeroBtn.trailingAnchor.constraint(equalTo: unitBtn.leadingAnchor, constant: -4),
            zeroBtn.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            zeroBtn.widthAnchor.constraint(equalToConstant: 20),
            zeroBtn.heightAnchor.constraint(equalToConstant: 15)
        ])
    }

    private func configureTinyButton(_ btn: NSButton, title: String, action: Selector) {
        btn.setButtonType(.momentaryChange)
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.backgroundColor = NSColor(calibratedWhite: 0.16, alpha: 0.85).cgColor
        btn.layer?.cornerRadius = 4
        btn.layer?.borderWidth = 0.7
        btn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        btn.layer?.masksToBounds = true
        btn.title = title
        btn.font = NSFont.monospacedSystemFont(ofSize: 9, weight: .bold)
        btn.contentTintColor = .white
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(btn)
    }

    @objc private func toggleUnit() {
        HubSettings.shared.triggerHaptic(.alignment)
        unit = (unit == .cm) ? .inch : .cm
        unitBtn.title = (unit == .cm) ? "cm" : "in"
        updateReadout()
        needsDisplay = true
    }

    @objc private func toggleZero() {
        HubSettings.shared.triggerHaptic(.alignment)
        if zeroOffsetPt != 0 {
            zeroOffsetPt = 0
            zeroBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.16, alpha: 0.85).cgColor
            zeroBtn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        } else if let mx = markerX {
            zeroOffsetPt = mx - originX
            zeroBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.36, alpha: 0.92).cgColor
            zeroBtn.layer?.borderColor = NSColor(calibratedWhite: 0.72, alpha: 0.75).cgColor
        }
        updateReadout()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let maxX = max(40, zeroBtn.frame.minX - 8)

        // Baseline
        ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: 0.35).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: originX, y: 0.5))
        ctx.addLine(to: CGPoint(x: maxX, y: 0.5))
        ctx.strokePath()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.85)
        ]

        if unit == .cm {
            let mmStep = ptPerCm / 10.0
            var mm = 0
            while true {
                let x = originX + CGFloat(mm) * mmStep
                if x > maxX { break }
                let isCm = (mm % 10 == 0)
                let isHalfCm = (mm % 5 == 0)
                let tickH: CGFloat = isCm ? 14 : (isHalfCm ? 9.5 : 5.5)
                ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: isCm ? 0.92 : (isHalfCm ? 0.65 : 0.40)).cgColor)
                ctx.setLineWidth(isCm ? 1.2 : 0.8)
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: tickH))
                ctx.strokePath()

                if isCm {
                    let lbl = NSAttributedString(string: "\(mm / 10)", attributes: attrs)
                    lbl.draw(at: NSPoint(x: x + 2, y: 14.5))
                }
                mm += 1
            }
        } else {
            let subStep = ptPerInch / 8.0
            var sub = 0
            while true {
                let x = originX + CGFloat(sub) * subStep
                if x > maxX { break }
                let isInch = (sub % 8 == 0)
                let isHalf = (sub % 4 == 0)
                let isQuarter = (sub % 2 == 0)
                let tickH: CGFloat = isInch ? 14 : (isHalf ? 10 : (isQuarter ? 7.5 : 5))
                ctx.setStrokeColor(NSColor(calibratedWhite: 1.0, alpha: isInch ? 0.92 : 0.48).cgColor)
                ctx.setLineWidth(isInch ? 1.2 : 0.8)
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: tickH))
                ctx.strokePath()

                if isInch {
                    let lbl = NSAttributedString(string: "\(sub / 8)", attributes: attrs)
                    lbl.draw(at: NSPoint(x: x + 2, y: 14.5))
                }
                sub += 1
            }
        }

        // Zero marker line if shifted
        if zeroOffsetPt != 0 {
            let zx = max(originX, min(maxX, originX + zeroOffsetPt))
            ctx.setStrokeColor(NSColor.systemYellow.withAlphaComponent(0.75).cgColor)
            ctx.setLineWidth(1.2)
            ctx.move(to: CGPoint(x: zx, y: 0))
            ctx.addLine(to: CGPoint(x: zx, y: bounds.height))
            ctx.strokePath()
        }

        // 2-Finger Caliper or Single Marker
        if let m1 = markerX, let m2 = marker2X {
            let c1 = max(originX, min(maxX, m1))
            let c2 = max(originX, min(maxX, m2))
            let low = min(c1, c2)
            let high = max(c1, c2)

            ctx.setFillColor(NSColor(calibratedRed: 0.25, green: 0.72, blue: 1.0, alpha: 0.22).cgColor)
            ctx.fill(CGRect(x: low, y: 0, width: high - low, height: bounds.height))

            ctx.setStrokeColor(NSColor(calibratedRed: 0.35, green: 0.85, blue: 1.0, alpha: 0.95).cgColor)
            ctx.setLineWidth(1.5)
            for cx in [low, high] {
                ctx.move(to: CGPoint(x: cx, y: 0))
                ctx.addLine(to: CGPoint(x: cx, y: bounds.height))
                ctx.strokePath()
            }
        } else if let mx = markerX {
            let clampedX = max(originX, min(maxX, mx))
            let startX = max(originX, min(maxX, originX + zeroOffsetPt))
            let low = min(startX, clampedX)
            let high = max(startX, clampedX)

            ctx.setFillColor(NSColor(calibratedRed: 0.25, green: 0.72, blue: 1.0, alpha: 0.16).cgColor)
            ctx.fill(CGRect(x: low, y: 0, width: high - low, height: bounds.height))

            ctx.setStrokeColor(NSColor(calibratedRed: 0.35, green: 0.85, blue: 1.0, alpha: 0.95).cgColor)
            ctx.setLineWidth(1.5)
            ctx.move(to: CGPoint(x: clampedX, y: 0))
            ctx.addLine(to: CGPoint(x: clampedX, y: bounds.height))
            ctx.strokePath()
        }
    }

    private func updateSingleMarker(at x: CGFloat) {
        let maxX = max(40, zeroBtn.frame.minX - 8)
        guard x < zeroBtn.frame.minX else { return }
        let clamped = max(originX, min(maxX, x))
        markerX = clamped
        marker2X = nil

        let distPt = abs((clamped - originX) - zeroOffsetPt)
        let tickIdx = (unit == .cm) ? Int(round(distPt / (ptPerCm / 10.0))) : Int(round(distPt / (ptPerInch / 8.0)))
        if tickIdx != lastTickIndex {
            lastTickIndex = tickIdx
            if (unit == .cm && tickIdx % 5 == 0) || (unit == .inch && tickIdx % 4 == 0) {
                HubSettings.shared.triggerHaptic(.generic)
            }
        }
        updateReadout()
        needsDisplay = true
    }

    private func updateTwoFingerCaliper(x1: CGFloat, x2: CGFloat) {
        let maxX = max(40, zeroBtn.frame.minX - 8)
        markerX = max(originX, min(maxX, x1))
        marker2X = max(originX, min(maxX, x2))
        updateReadout()
        needsDisplay = true
    }

    private func formatDistance(pt: CGFloat, prefix: String = "") -> String {
        if unit == .cm {
            let cm = pt / ptPerCm
            let mm = Int(round(cm * 10.0))
            return String(format: "%@%.1f cm (%d mm)", prefix, cm, mm)
        } else {
            let inches = pt / ptPerInch
            return String(format: "%@%.2f in", prefix, inches)
        }
    }

    private func updateReadout() {
        if let m1 = markerX, let m2 = marker2X {
            readoutLabel.stringValue = formatDistance(pt: abs(m2 - m1), prefix: "Δ ")
        } else if let mx = markerX {
            let distPt = abs((mx - originX) - zeroOffsetPt)
            readoutLabel.stringValue = formatDistance(pt: distPt)
        } else {
            readoutLabel.stringValue = ""
        }
    }

    override func touchesBegan(with event: NSEvent) {
        let active = event.touches(matching: .touching, in: self)
        if active.count >= 2 {
            let pts = active.prefix(2).map { $0.location(in: self).x }
            updateTwoFingerCaliper(x1: pts[0], x2: pts[1])
        } else if let t = event.touches(matching: .began, in: self).first {
            updateSingleMarker(at: t.location(in: self).x)
        }
    }

    override func touchesMoved(with event: NSEvent) {
        let active = event.touches(matching: .touching, in: self)
        if active.count >= 2 {
            let pts = active.prefix(2).map { $0.location(in: self).x }
            updateTwoFingerCaliper(x1: pts[0], x2: pts[1])
        } else if let t = event.touches(matching: .moved, in: self).first {
            updateSingleMarker(at: t.location(in: self).x)
        }
    }

    override func mouseDown(with event: NSEvent) {
        updateSingleMarker(at: convert(event.locationInWindow, from: nil).x)
    }

    override func mouseDragged(with event: NSEvent) {
        updateSingleMarker(at: convert(event.locationInWindow, from: nil).x)
    }
}

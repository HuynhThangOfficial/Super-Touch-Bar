import Cocoa
import QuartzCore
import ScreenCaptureKit

// MARK: - TouchBarEffectsView (Matrix Rain, Keystroke Lightning, Ambilight Screen Glow)

final class TouchBarEffectsView: NSView {
    private var effectMode: TouchBarEffectMode = .rgb
    private var isActive = false

    // 1. Matrix Digital Rain
    private struct MatrixDrop {
        var x: CGFloat
        var y: CGFloat
        var speed: CGFloat
        var char: String
        var alpha: CGFloat
    }
    private let matrixChars = ["0", "1", "ｱ", "ｲ", "ｳ", "ｴ", "ｵ", "ｶ", "ｷ", "ｸ", "ｹ", "ｺ", "ｻ", "ｼ", "ｽ", "ｾ", "ｿ", "ﾀ", "ﾁ", "ﾂ", "ﾃ", "ﾄ"]
    private var matrixDrops: [MatrixDrop] = []
    private var matrixLayers: [CATextLayer] = []
    private var matrixTimer: Timer?

    // 2. Keystroke Laser / Lightning
    private struct LightningPulse {
        var centerX: CGFloat
        var radius: CGFloat
        var alpha: CGFloat
    }
    private var pulses: [LightningPulse] = []
    private let lightningLayer = CAShapeLayer()
    private var lightningTimer: Timer?
    private var globalKeyMon: Any?
    private var localKeyMon: Any?

    // 3. Ambilight Screen Glow
    private let ambilightLayer = CAGradientLayer()
    private var ambilightTimer: Timer?
    private var isCapturingAmbilight = false
    private var cachedDisplay: SCDisplay?

    // 2. System Hack (3-Phase Breach -> Decrypt -> Root)
    private let hackGlitchLayer = CAShapeLayer()
    private let hackTextLayer = CATextLayer()
    private let hackFlashLayer = CALayer()
    private var hackTimer: Timer?
    private var hackPhaseStart: CFTimeInterval = 0
    private var hackPhase: Int = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        setupLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopAll()
    }

    private func setupLayers() {
        lightningLayer.fillColor = NSColor.clear.cgColor
        lightningLayer.strokeColor = NSColor(calibratedRed: 0.30, green: 0.85, blue: 1.0, alpha: 1.0).cgColor
        lightningLayer.lineWidth = 2.0
        lightningLayer.shadowColor = NSColor.systemCyan.cgColor
        lightningLayer.shadowRadius = 6.0
        lightningLayer.shadowOpacity = 0.95
        lightningLayer.isHidden = true
        layer?.addSublayer(lightningLayer)

        ambilightLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        ambilightLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        ambilightLayer.opacity = 0.88
        ambilightLayer.isHidden = true
        layer?.addSublayer(ambilightLayer)

        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        hackGlitchLayer.fillColor = NSColor.clear.cgColor
        hackGlitchLayer.isHidden = true
        layer?.addSublayer(hackGlitchLayer)

        hackTextLayer.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        hackTextLayer.fontSize = 11
        hackTextLayer.alignmentMode = .center
        hackTextLayer.contentsScale = scale
        hackTextLayer.isHidden = true
        layer?.addSublayer(hackTextLayer)

        hackFlashLayer.backgroundColor = NSColor(calibratedRed: 0.15, green: 1.0, blue: 0.45, alpha: 0.45).cgColor
        hackFlashLayer.opacity = 0
        hackFlashLayer.isHidden = true
        layer?.addSublayer(hackFlashLayer)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lightningLayer.frame = bounds
        ambilightLayer.frame = bounds
        hackGlitchLayer.frame = bounds
        hackFlashLayer.frame = bounds
        hackTextLayer.frame = CGRect(x: 8, y: 7, width: max(40, bounds.width - 16), height: 16)
        CATransaction.commit()
        if effectMode == .matrix && isActive {
            rebuildMatrixColumns()
        }
    }

    func setMode(_ mode: TouchBarEffectMode, enabled: Bool) {
        stopAll()
        effectMode = mode
        guard enabled, mode != .rgb else {
            isActive = false
            return
        }
        isActive = true
        switch mode {
        case .rgb:
            break
        case .matrix:
            startMatrix()
        case .systemHack:
            startSystemHack()
        }
    }

    func stopAll() {
        isActive = false
        matrixTimer?.invalidate()
        matrixTimer = nil
        for l in matrixLayers { l.isHidden = true }

        lightningTimer?.invalidate()
        lightningTimer = nil
        lightningLayer.isHidden = true
        pulses.removeAll()
        if let g = globalKeyMon { NSEvent.removeMonitor(g); globalKeyMon = nil }
        if let l = localKeyMon { NSEvent.removeMonitor(l); localKeyMon = nil }

        ambilightTimer?.invalidate()
        ambilightTimer = nil
        ambilightLayer.isHidden = true

        hackTimer?.invalidate()
        hackTimer = nil
        hackGlitchLayer.isHidden = true
        hackTextLayer.isHidden = true
        hackFlashLayer.isHidden = true
    }

    // MARK: - 1. Matrix Digital Rain

    private func startMatrix() {
        rebuildMatrixColumns()
        matrixTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
            self?.stepMatrix()
        }
    }

    private func rebuildMatrixColumns() {
        let w = max(200, bounds.width)
        let colSpacing: CGFloat = 14
        let count = Int(w / colSpacing)
        if matrixLayers.count != count {
            for l in matrixLayers { l.removeFromSuperlayer() }
            matrixLayers.removeAll()
            matrixDrops.removeAll()
            let scale = NSScreen.main?.backingScaleFactor ?? 2.0
            for i in 0..<count {
                let tl = CATextLayer()
                tl.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
                tl.fontSize = 10
                tl.alignmentMode = .center
                tl.contentsScale = scale
                tl.shadowColor = NSColor.systemGreen.cgColor
                tl.shadowRadius = 3.0
                tl.shadowOpacity = 0.85
                layer?.addSublayer(tl)
                matrixLayers.append(tl)

                matrixDrops.append(MatrixDrop(
                    x: CGFloat(i) * colSpacing + 2,
                    y: CGFloat.random(in: 0...30),
                    speed: CGFloat.random(in: 0.7...1.8),
                    char: matrixChars.randomElement() ?? "1",
                    alpha: CGFloat.random(in: 0.4...1.0)
                ))
            }
        }
        for l in matrixLayers { l.isHidden = false }
    }

    private func stepMatrix() {
        guard isActive, effectMode == .matrix else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0..<matrixDrops.count {
            matrixDrops[i].y -= matrixDrops[i].speed
            if matrixDrops[i].y < -12 {
                matrixDrops[i].y = 30
                matrixDrops[i].speed = CGFloat.random(in: 0.7...1.8)
                matrixDrops[i].alpha = CGFloat.random(in: 0.55...1.0)
            }
            if Int.random(in: 0..<5) == 0 {
                matrixDrops[i].char = matrixChars.randomElement() ?? "0"
            }
            let tl = matrixLayers[i]
            tl.string = matrixDrops[i].char
            tl.foregroundColor = NSColor(calibratedRed: 0.18, green: 1.0, blue: 0.35, alpha: matrixDrops[i].alpha).cgColor
            tl.frame = CGRect(x: matrixDrops[i].x, y: matrixDrops[i].y, width: 12, height: 14)
        }
        CATransaction.commit()
    }

    // MARK: - 2. System Hack (3-Phase Cycle)

    private func startSystemHack() {
        hackPhase = 0
        hackPhaseStart = CACurrentMediaTime()
        hackGlitchLayer.isHidden = false
        hackTextLayer.isHidden = false
        hackFlashLayer.isHidden = false
        hackTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            self?.stepSystemHack()
        }
    }

    private func stepSystemHack() {
        guard isActive, effectMode == .systemHack else { return }
        let now = CACurrentMediaTime()
        let elapsed = now - hackPhaseStart
        let phaseDur: CFTimeInterval = 3.5

        if elapsed >= phaseDur {
            hackPhase = (hackPhase + 1) % 3
            hackPhaseStart = now
        }

        let progress = min(1.0, max(0.0, (now - hackPhaseStart) / phaseDur))
        let w = max(100, bounds.width)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch hackPhase {
        case 0:
            // Phase 1: BREACH DETECTED (red #FF2A4B & cyan #00F0FF horizontal glitches)
            hackFlashLayer.opacity = 0
            let isRed = Bool.random()
            hackGlitchLayer.strokeColor = isRed
                ? NSColor(calibratedRed: 1.0, green: 0.165, blue: 0.294, alpha: 0.90).cgColor
                : NSColor(calibratedRed: 0.0, green: 0.941, blue: 1.0, alpha: 0.85).cgColor
            hackGlitchLayer.lineWidth = CGFloat.random(in: 1.0...3.0)
            let path = CGMutablePath()
            for _ in 0..<Int.random(in: 2...5) {
                let y = CGFloat.random(in: 2...28)
                let x1 = CGFloat.random(in: 0...(w * 0.7))
                let len = CGFloat.random(in: 24...140)
                path.move(to: CGPoint(x: x1, y: y))
                path.addLine(to: CGPoint(x: min(w, x1 + len), y: y))
            }
            hackGlitchLayer.path = path
            hackTextLayer.string = (Int(now * 6) % 2 == 0) ? "⚠️ SYSTEM BREACH DETECTED" : "⚠️ BREACH DETECTED // 0xDEAD"
            hackTextLayer.foregroundColor = NSColor(calibratedRed: 1.0, green: 0.165, blue: 0.294, alpha: 1.0).cgColor

        case 1:
            // Phase 2: DECRYPTING... (Hex/Binary + Progress Bar 1% -> 100%)
            hackGlitchLayer.path = nil
            hackFlashLayer.opacity = 0
            let pct = max(1, min(100, Int(progress * 100.0)))
            let filled = pct / 10
            let bar = String(repeating: "█", count: filled) + String(repeating: "░", count: max(0, 10 - filled))
            let hex = String(format: "0x%04X", Int.random(in: 0x1000...0xFFFF))
            let bin = (0..<8).map { _ in Bool.random() ? "1" : "0" }.joined()
            hackTextLayer.string = "\(hex) \(bin) · BYPASSING SECURITY [\(bar)] \(pct)%"
            hackTextLayer.foregroundColor = NSColor(calibratedRed: 0.0, green: 0.941, blue: 1.0, alpha: 1.0).cgColor

        default:
            // Phase 3: ROOT GRANTED (brief flash + neon green)
            hackGlitchLayer.path = nil
            hackFlashLayer.opacity = (now - hackPhaseStart < 0.25) ? 0.55 : 0.0
            hackTextLayer.string = "🔓 ROOT ACCESS GRANTED — OVERRIDE ACTIVE"
            hackTextLayer.foregroundColor = NSColor(calibratedRed: 0.22, green: 1.0, blue: 0.48, alpha: 1.0).cgColor
        }

        CATransaction.commit()
    }
}

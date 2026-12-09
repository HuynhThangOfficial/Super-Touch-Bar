import Cocoa
import QuartzCore

// MARK: - Whac-A-Mole Mini-App (Đập chuột chũi)

final class WhacAMoleView: NSView {
    private enum MoleKind {
        case normal   // 🐹 +1
        case golden   // 👑 +3
        case bomb     // 💣 -2
    }

    private struct HoleSlot {
        let holeLayer = CALayer()
        let moleLayer = CATextLayer()
        var isUp = false
        var kind: MoleKind = .normal
        var hideDeadline: CFTimeInterval = 0
        var hitFlashUntil: CFTimeInterval = 0
    }

    private var slots: [HoleSlot] = []
    private let holeCount = 7
    private let scoreLabel = NSTextField(labelWithString: "🐹 0")
    private let timerLabel = NSTextField(labelWithString: "30s")
    private let restartLabel = NSTextField(labelWithString: "Chạm để chơi lại")

    private var gameTimer: Timer?
    private var isActive = false
    private var isGameOver = false
    private var score = 0
    private var bestScore = 0
    private var remainingSeconds: Double = 30.0
    private var nextSpawnAt: CFTimeInterval = 0
    private var lastTickTime: CFTimeInterval = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        allowedTouchTypes = [.direct]
        wantsRestingTouches = false
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        layer?.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.14, blue: 0.07, alpha: 0.72).cgColor
        layer?.cornerRadius = 6
        layer?.masksToBounds = true

        for _ in 0..<holeCount {
            let slot = HoleSlot()

            slot.holeLayer.backgroundColor = NSColor(calibratedRed: 0.14, green: 0.09, blue: 0.05, alpha: 0.92).cgColor
            slot.holeLayer.borderColor = NSColor(calibratedRed: 0.36, green: 0.25, blue: 0.14, alpha: 0.85).cgColor
            slot.holeLayer.borderWidth = 1.0
            slot.holeLayer.cornerRadius = 5
            layer?.addSublayer(slot.holeLayer)

            slot.moleLayer.fontSize = 18
            slot.moleLayer.alignmentMode = .center
            slot.moleLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
            slot.moleLayer.isHidden = true
            layer?.addSublayer(slot.moleLayer)

            slots.append(slot)
        }

        scoreLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        scoreLabel.textColor = .systemYellow
        scoreLabel.alignment = .right
        scoreLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scoreLabel)

        timerLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        timerLabel.textColor = .white
        timerLabel.alignment = .right
        timerLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(timerLabel)

        restartLabel.font = NSFont.systemFont(ofSize: 12, weight: .bold)
        restartLabel.textColor = .white
        restartLabel.alignment = .center
        restartLabel.wantsLayer = true
        restartLabel.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        restartLabel.layer?.cornerRadius = 6
        restartLabel.layer?.masksToBounds = true
        restartLabel.layer?.borderWidth = 0.8
        restartLabel.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        restartLabel.isHidden = true
        restartLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(restartLabel)

        NSLayoutConstraint.activate([
            scoreLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scoreLabel.topAnchor.constraint(equalTo: topAnchor, constant: 2),

            timerLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            timerLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),

            restartLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            restartLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            restartLabel.widthAnchor.constraint(equalToConstant: 32),
            restartLabel.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    override func layout() {
        super.layout()
        layoutHoles()
    }

    private func layoutHoles() {
        let hudWidth: CGFloat = 74
        let playWidth = max(120, bounds.width - hudWidth)
        let slotW = playWidth / CGFloat(holeCount)
        let holeW: CGFloat = min(38, slotW - 8)
        let holeH: CGFloat = 10

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for i in 0..<slots.count {
            let cx = CGFloat(i) * slotW + slotW * 0.5
            slots[i].holeLayer.frame = CGRect(x: cx - holeW * 0.5, y: 2, width: holeW, height: holeH)
            slots[i].moleLayer.frame = CGRect(x: cx - 15, y: 5, width: 30, height: 24)
        }
        CATransaction.commit()
    }

    func startActive() {
        isActive = true
        resetGame()
        gameTimer?.invalidate()
        lastTickTime = CACurrentMediaTime()
        gameTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            self?.stepGame()
        }
    }

    func stopActive() {
        isActive = false
        gameTimer?.invalidate()
        gameTimer = nil
    }

    private func resetGame() {
        score = 0
        remainingSeconds = 30.0
        isGameOver = false
        restartLabel.isHidden = true
        let now = CACurrentMediaTime()
        nextSpawnAt = now + 0.25
        lastTickTime = now
        for i in 0..<slots.count {
            slots[i].isUp = false
            slots[i].hitFlashUntil = 0
            slots[i].moleLayer.isHidden = true
        }
        updateHUD()
    }

    private func stepGame() {
        guard isActive else { return }
        let now = CACurrentMediaTime()
        let dt = min(0.2, now - lastTickTime)
        lastTickTime = now

        if isGameOver { return }

        remainingSeconds = max(0, remainingSeconds - dt)
        if remainingSeconds <= 0 {
            isGameOver = true
            bestScore = max(bestScore, score)
            for i in 0..<slots.count {
                slots[i].isUp = false
                slots[i].moleLayer.isHidden = true
            }
            restartLabel.stringValue = "↻"
            restartLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
            restartLabel.isHidden = false
            HubSettings.shared.triggerHaptic(.levelChange)
            updateHUD()
            return
        }

        // Hide expired moles or hit flashes
        for i in 0..<slots.count {
            if slots[i].hitFlashUntil > 0 && now >= slots[i].hitFlashUntil {
                slots[i].hitFlashUntil = 0
                slots[i].moleLayer.isHidden = true
            } else if slots[i].isUp && now >= slots[i].hideDeadline {
                slots[i].isUp = false
                slots[i].moleLayer.isHidden = true
            }
        }

        // Spawn new moles (faster, multi-spawn, more bombs)
        if now >= nextSpawnAt {
            var downIndices = slots.indices.filter { !slots[$0].isUp && slots[$0].hitFlashUntil == 0 }.shuffled()
            let spawnCount = (remainingSeconds < 20.0 && Int.random(in: 0..<3) == 0 && downIndices.count >= 2) ? 2 : 1
            let elapsed = 30.0 - remainingSeconds
            for _ in 0..<spawnCount {
                guard let pick = downIndices.popLast() else { break }
                let roll = Int.random(in: 0..<12)
                let kind: MoleKind = (roll == 0) ? .golden : (roll <= 3 ? .bomb : .normal)
                slots[pick].isUp = true
                slots[pick].kind = kind
                let stayDuration = max(0.32, 0.68 - elapsed * 0.012)
                slots[pick].hideDeadline = now + stayDuration
                switch kind {
                case .normal: slots[pick].moleLayer.string = "🐹"
                case .golden: slots[pick].moleLayer.string = "👑"
                case .bomb:   slots[pick].moleLayer.string = "💣"
                }
                slots[pick].moleLayer.isHidden = false
            }
            let spawnInterval = max(0.18, 0.44 - elapsed * 0.009)
            nextSpawnAt = now + spawnInterval
        }

        updateHUD()
    }

    private func updateHUD() {
        bestScore = max(bestScore, score)
        scoreLabel.stringValue = "🏆 \(bestScore)  🐹 \(score)"
        timerLabel.stringValue = String(format: "%.0fs", ceil(remainingSeconds))
        timerLabel.textColor = remainingSeconds <= 5 ? .systemRed : .white
    }

    private func handleTap(at point: NSPoint) {
        if isGameOver {
            if restartLabel.frame.contains(point) {
                HubSettings.shared.triggerHaptic(.generic)
                resetGame()
            }
            return
        }

        let hudWidth: CGFloat = 74
        let playWidth = max(120, bounds.width - hudWidth)
        let slotW = playWidth / CGFloat(holeCount)
        let index = Int(point.x / slotW)
        guard index >= 0 && index < slots.count else { return }

        if slots[index].isUp {
            slots[index].isUp = false
            switch slots[index].kind {
            case .normal:
                score += 1
                slots[index].moleLayer.string = "💥"
                HubSettings.shared.triggerHaptic(.alignment)
            case .golden:
                score += 3
                slots[index].moleLayer.string = "✨"
                HubSettings.shared.triggerHaptic(.alignment)
            case .bomb:
                score = max(0, score - 2)
                slots[index].moleLayer.string = "💢"
                HubSettings.shared.triggerHaptic(.levelChange)
            }
            slots[index].hitFlashUntil = CACurrentMediaTime() + 0.18
            updateHUD()
        }
    }

    override func touchesBegan(with event: NSEvent) {
        for touch in event.touches(matching: .began, in: self) {
            handleTap(at: touch.location(in: self))
        }
    }

    override func mouseDown(with event: NSEvent) {
        handleTap(at: convert(event.locationInWindow, from: nil))
    }
}

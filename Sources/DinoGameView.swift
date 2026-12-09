import Cocoa

final class DinoGameView: NSView {
    private struct Cactus {
        var x: CGFloat
        var width: CGFloat
        var height: CGFloat
    }

    private var timer: Timer?
    private var isRunning = false
    private var isGameOver = false
    private let replayBtn = NSButton()

    private var dinoY: CGFloat = 0
    private var dinoVelocity: CGFloat = 0
    private var isOnGround = true
    private var legToggle = false
    private var frameCounter = 0

    private var cacti: [Cactus] = []
    private var groundOffset: CGFloat = 0
    private var speed: CGFloat = 4.2
    private var score: Int = 0
    private var highScore: Int = 0

    private let dinoX: CGFloat = 46
    private let dinoWidth: CGFloat = 14
    private let dinoHeight: CGFloat = 16
    private let groundY: CGFloat = 4

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 6
        allowedTouchTypes = [.direct]
        setupReplayBtn()
    }

    private func setupReplayBtn() {
        replayBtn.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Replay")
        replayBtn.isBordered = false
        replayBtn.wantsLayer = true
        replayBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        replayBtn.layer?.cornerRadius = 6
        replayBtn.layer?.masksToBounds = true
        replayBtn.layer?.borderWidth = 0.8
        replayBtn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.24).cgColor
        replayBtn.contentTintColor = .white
        replayBtn.target = self
        replayBtn.action = #selector(replayBtnTapped)
        replayBtn.isHidden = true
        replayBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(replayBtn)
        NSLayoutConstraint.activate([
            replayBtn.centerXAnchor.constraint(equalTo: centerXAnchor),
            replayBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            replayBtn.widthAnchor.constraint(equalToConstant: 32),
            replayBtn.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    @objc private func replayBtnTapped() {
        HubSettings.shared.triggerHaptic(.alignment)
        resetGame()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func startActive() {
        resetGame()
        isRunning = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepGame()
        }
    }

    func stopActive() {
        isRunning = false
        timer?.invalidate()
        timer = nil
    }

    private func resetGame() {
        isGameOver = false
        replayBtn.isHidden = true
        dinoY = 0
        dinoVelocity = 0
        isOnGround = true
        speed = 4.2
        score = 0
        frameCounter = 0
        cacti = [
            Cactus(x: max(bounds.width, 500) + 60, width: 9, height: 12),
            Cactus(x: max(bounds.width, 500) + 270, width: 12, height: 14)
        ]
        needsDisplay = true
    }

    private func handleJumpOrRestart() {
        if isGameOver { return }
        if isOnGround {
            dinoVelocity = 4.95
            isOnGround = false
            HubSettings.shared.triggerHaptic(.generic)
        }
    }

    // Touch Bar direct touch support
    override func touchesBegan(with event: NSEvent) {
        handleJumpOrRestart()
    }

    // Mouse click support (for simulator preview)
    override func mouseDown(with event: NSEvent) {
        handleJumpOrRestart()
    }

    private func stepGame() {
        guard isRunning, !isGameOver else { return }

        frameCounter += 1
        if frameCounter % 6 == 0 {
            legToggle.toggle()
            score += 1
            if score > highScore { highScore = score }
            speed = min(9.5, 4.2 + CGFloat(score) * 0.004)
        }

        // Dino jump physics
        if !isOnGround {
            dinoY += dinoVelocity
            dinoVelocity -= 0.42
            if dinoY <= 0 {
                dinoY = 0
                dinoVelocity = 0
                isOnGround = true
            }
        }

        // Scroll ground
        groundOffset = (groundOffset + speed).truncatingRemainder(dividingBy: 24)

        // Move cacti & spawn new ones
        let w = max(bounds.width, 400)
        for i in cacti.indices {
            cacti[i].x -= speed
        }
        cacti.removeAll { $0.x + $0.width < -10 }

        let rightmost = cacti.map { $0.x }.max() ?? 0
        let minGap = max(135, 220 - speed * 8)
        if rightmost < w - minGap {
            let randomGap = CGFloat.random(in: 20...140)
            let cactusW: CGFloat = Bool.random() ? 8 : 13
            let cactusH: CGFloat = CGFloat.random(in: 10...14)
            cacti.append(Cactus(x: w + randomGap, width: cactusW, height: cactusH))
        }

        // Collision detection (with slight forgiveness margin)
        let dinoRect = NSRect(x: dinoX + 2, y: groundY + dinoY + 1, width: dinoWidth - 4, height: dinoHeight - 3)
        for c in cacti {
            let cRect = NSRect(x: c.x + 1, y: groundY, width: c.width - 2, height: c.height - 1)
            if dinoRect.intersects(cRect) {
                isGameOver = true
                replayBtn.isHidden = false
                HubSettings.shared.triggerHaptic(.levelChange)
                break
            }
        }

        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Ground line
        ctx.setStrokeColor(NSColor(calibratedWhite: 0.45, alpha: 0.9).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: 0, y: groundY))
        ctx.addLine(to: CGPoint(x: bounds.width, y: groundY))
        ctx.strokePath()

        // Ground pebbles
        ctx.setFillColor(NSColor(calibratedWhite: 0.35, alpha: 0.8).cgColor)
        var px = -groundOffset
        while px < bounds.width {
            ctx.fill(CGRect(x: px, y: 1.5, width: 3, height: 1))
            px += 24
        }

        // Draw Dino (pixel-style T-Rex)
        drawDino(in: ctx, x: dinoX, y: groundY + dinoY)

        // Draw Cacti
        ctx.setFillColor(NSColor.systemGreen.cgColor)
        for c in cacti {
            // Main stem
            let stemX = c.x + c.width * 0.32
            let stemW = max(3, c.width * 0.36)
            ctx.fill(CGRect(x: stemX, y: groundY, width: stemW, height: c.height))
            // Left arm
            ctx.fill(CGRect(x: c.x, y: groundY + c.height * 0.42, width: stemX - c.x + 1, height: 2.2))
            ctx.fill(CGRect(x: c.x, y: groundY + c.height * 0.42, width: 2.2, height: c.height * 0.32))
            // Right arm
            let rightX = stemX + stemW
            ctx.fill(CGRect(x: rightX - 1, y: groundY + c.height * 0.52, width: c.x + c.width - rightX + 1, height: 2.2))
            ctx.fill(CGRect(x: c.x + c.width - 2.2, y: groundY + c.height * 0.52, width: 2.2, height: c.height * 0.28))
        }

        // Score top-right
        let scoreStr = String(format: "HI %05d  %05d", highScore, score) as NSString
        let scoreAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: NSColor(calibratedWhite: 0.88, alpha: 1.0)
        ]
        let size = scoreStr.size(withAttributes: scoreAttrs)
        scoreStr.draw(at: NSPoint(x: bounds.width - size.width - 10, y: bounds.height - size.height - 6), withAttributes: scoreAttrs)

        // Game Over overlay handled by replayBtn
    }

    private func drawDino(in ctx: CGContext, x: CGFloat, y: CGFloat) {
        let color = isGameOver ? NSColor.systemRed.cgColor : NSColor(calibratedWhite: 0.94, alpha: 1.0).cgColor
        ctx.setFillColor(color)

        // Head
        ctx.fill(CGRect(x: x + 6, y: y + 10, width: 8, height: 6))
        // Body
        ctx.fill(CGRect(x: x + 2, y: y + 4, width: 8, height: 7))
        // Tail
        ctx.fill(CGRect(x: x, y: y + 6, width: 3, height: 4))
        // Tiny arm
        ctx.fill(CGRect(x: x + 10, y: y + 7, width: 3, height: 2))

        // Animated legs
        if !isOnGround {
            ctx.fill(CGRect(x: x + 3, y: y, width: 2.5, height: 4))
            ctx.fill(CGRect(x: x + 7.5, y: y, width: 2.5, height: 4))
        } else if legToggle {
            ctx.fill(CGRect(x: x + 3, y: y, width: 2.5, height: 4))
            ctx.fill(CGRect(x: x + 7.5, y: y + 1.5, width: 2.5, height: 2.5))
        } else {
            ctx.fill(CGRect(x: x + 3, y: y + 1.5, width: 2.5, height: 2.5))
            ctx.fill(CGRect(x: x + 7.5, y: y, width: 2.5, height: 4))
        }

        // Eye
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(CGRect(x: x + 11, y: y + 13.5, width: 1.5, height: 1.5))
    }
}

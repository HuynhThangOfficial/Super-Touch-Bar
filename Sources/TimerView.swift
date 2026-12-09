import Cocoa
import QuartzCore

final class TimerView: NSView {
    private enum SubMode {
        case countdown
        case stopwatch
    }

    private var subMode: SubMode = .countdown
    private var isActive = false

    // Left mode switcher: [Đếm ngược | Bấm giờ]
    private let modeSwitchBtn = NSButton(title: "", target: nil, action: nil)

    // Countdown state (persists in background even when switching Mini-Apps)
    private var totalSeconds: TimeInterval = 5 * 60
    private var remainingSeconds: TimeInterval = 5 * 60
    private var countdownEndDate: Date?
    private var isCountdownRunning = false
    private var countdownTimer: Timer?
    private var flashTimer: Timer?
    private var flashCount = 0

    // Countdown UI
    private let countdownContainer = NSView()
    private let preset5Btn = NSButton(title: "5", target: nil, action: nil)
    private let preset15Btn = NSButton(title: "15", target: nil, action: nil)
    private let preset30Btn = NSButton(title: "30", target: nil, action: nil)
    private let preset60Btn = NSButton(title: "60", target: nil, action: nil)
    private let minus1Btn = NSButton(title: "-1", target: nil, action: nil)
    private let plus1Btn = NSButton(title: "+1", target: nil, action: nil)
    private let countdownLabel = NSTextField(labelWithString: "05:00")
    private let progressTrack = NSView()
    private let progressFill = NSView()
    private var progressFillWidth: NSLayoutConstraint!
    private let cdStartPauseBtn = NSButton(title: "▶", target: nil, action: nil)
    private let cdResetBtn = NSButton(title: "↺", target: nil, action: nil)

    // Stopwatch state
    private var swElapsed: TimeInterval = 0
    private var swStartDate: Date?
    private var isStopwatchRunning = false
    private var swTimer: Timer?
    private var lastLapText = ""

    // Stopwatch UI
    private let stopwatchContainer = NSView()
    private let swLabel = NSTextField(labelWithString: "00:00.00")
    private let lapLabel = NSTextField(labelWithString: "")
    private let swStartPauseBtn = NSButton(title: "▶", target: nil, action: nil)
    private let swLapResetBtn = NSButton(title: "↺", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
        updateCountdownUI()
        updateStopwatchUI()
        updateSubModeVisibility()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        countdownTimer?.invalidate()
        swTimer?.invalidate()
        flashTimer?.invalidate()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.cornerRadius = 6

        // Left mode switch button
        modeSwitchBtn.target = self
        modeSwitchBtn.action = #selector(toggleSubMode)
        modeSwitchBtn.isBordered = false
        modeSwitchBtn.wantsLayer = true
        modeSwitchBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 0.72).cgColor
        modeSwitchBtn.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.65).cgColor
        modeSwitchBtn.layer?.borderWidth = 0.8
        modeSwitchBtn.layer?.cornerRadius = 6
        modeSwitchBtn.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        modeSwitchBtn.contentTintColor = .white
        modeSwitchBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(modeSwitchBtn)

        setupCountdownUI()
        setupStopwatchUI()

        NSLayoutConstraint.activate([
            modeSwitchBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            modeSwitchBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            modeSwitchBtn.widthAnchor.constraint(equalToConstant: 88),
            modeSwitchBtn.heightAnchor.constraint(equalToConstant: 24),

            countdownContainer.leadingAnchor.constraint(equalTo: modeSwitchBtn.trailingAnchor, constant: 6),
            countdownContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            countdownContainer.topAnchor.constraint(equalTo: topAnchor),
            countdownContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            stopwatchContainer.leadingAnchor.constraint(equalTo: modeSwitchBtn.trailingAnchor, constant: 6),
            stopwatchContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            stopwatchContainer.topAnchor.constraint(equalTo: topAnchor),
            stopwatchContainer.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func setupCountdownUI() {
        countdownContainer.wantsLayer = true
        countdownContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countdownContainer)

        let presets: [(NSButton, Int)] = [
            (preset5Btn, 5), (preset15Btn, 15), (preset30Btn, 30), (preset60Btn, 60)
        ]
        let presetStack = NSStackView()
        presetStack.orientation = .horizontal
        presetStack.spacing = 4
        presetStack.translatesAutoresizingMaskIntoConstraints = false
        for (btn, mins) in presets {
            configureMiniBtn(btn, action: #selector(presetTapped(_:)), width: 28)
            btn.tag = mins
            presetStack.addArrangedSubview(btn)
        }
        configureMiniBtn(minus1Btn, action: #selector(minus1Tapped), width: 28)
        configureMiniBtn(plus1Btn, action: #selector(plus1Tapped), width: 28)
        presetStack.addArrangedSubview(minus1Btn)
        presetStack.addArrangedSubview(plus1Btn)
        countdownContainer.addSubview(presetStack)

        countdownLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 14.5, weight: .bold)
        countdownLabel.textColor = .white
        countdownLabel.alignment = .center
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false
        countdownContainer.addSubview(countdownLabel)

        progressTrack.wantsLayer = true
        progressTrack.layer?.backgroundColor = NSColor(calibratedWhite: 0.16, alpha: 0.72).cgColor
        progressTrack.layer?.cornerRadius = 3.5
        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        countdownContainer.addSubview(progressTrack)

        progressFill.wantsLayer = true
        progressFill.layer?.backgroundColor = NSColor.systemOrange.cgColor
        progressFill.layer?.cornerRadius = 3.5
        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.addSubview(progressFill)
        progressFillWidth = progressFill.widthAnchor.constraint(equalToConstant: 70)

        configureMiniBtn(cdStartPauseBtn, action: #selector(toggleCountdown), width: 30, tint: NSColor.systemGreen.withAlphaComponent(0.45))
        configureMiniBtn(cdResetBtn, action: #selector(resetCountdown), width: 28)
        countdownContainer.addSubview(cdStartPauseBtn)
        countdownContainer.addSubview(cdResetBtn)

        NSLayoutConstraint.activate([
            presetStack.leadingAnchor.constraint(equalTo: countdownContainer.leadingAnchor),
            presetStack.centerYAnchor.constraint(equalTo: countdownContainer.centerYAnchor),

            countdownLabel.leadingAnchor.constraint(equalTo: presetStack.trailingAnchor, constant: 8),
            countdownLabel.centerYAnchor.constraint(equalTo: countdownContainer.centerYAnchor),
            countdownLabel.widthAnchor.constraint(equalToConstant: 52),

            progressTrack.leadingAnchor.constraint(equalTo: countdownLabel.trailingAnchor, constant: 6),
            progressTrack.trailingAnchor.constraint(equalTo: cdStartPauseBtn.leadingAnchor, constant: -8),
            progressTrack.centerYAnchor.constraint(equalTo: countdownContainer.centerYAnchor),
            progressTrack.heightAnchor.constraint(equalToConstant: 7),

            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            progressFillWidth,

            cdStartPauseBtn.trailingAnchor.constraint(equalTo: cdResetBtn.leadingAnchor, constant: -4),
            cdStartPauseBtn.centerYAnchor.constraint(equalTo: countdownContainer.centerYAnchor),

            cdResetBtn.trailingAnchor.constraint(equalTo: countdownContainer.trailingAnchor),
            cdResetBtn.centerYAnchor.constraint(equalTo: countdownContainer.centerYAnchor)
        ])
    }

    private func setupStopwatchUI() {
        stopwatchContainer.wantsLayer = true
        stopwatchContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stopwatchContainer)

        swLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .bold)
        swLabel.textColor = .white
        swLabel.alignment = .left
        swLabel.translatesAutoresizingMaskIntoConstraints = false
        stopwatchContainer.addSubview(swLabel)

        lapLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        lapLabel.textColor = NSColor.systemCyan
        lapLabel.alignment = .left
        lapLabel.translatesAutoresizingMaskIntoConstraints = false
        stopwatchContainer.addSubview(lapLabel)

        configureMiniBtn(swStartPauseBtn, action: #selector(toggleStopwatch), width: 30, tint: NSColor.systemGreen.withAlphaComponent(0.45))
        configureMiniBtn(swLapResetBtn, action: #selector(lapOrResetStopwatch), width: 28)
        stopwatchContainer.addSubview(swStartPauseBtn)
        stopwatchContainer.addSubview(swLapResetBtn)

        NSLayoutConstraint.activate([
            swLabel.leadingAnchor.constraint(equalTo: stopwatchContainer.leadingAnchor, constant: 8),
            swLabel.centerYAnchor.constraint(equalTo: stopwatchContainer.centerYAnchor),
            swLabel.widthAnchor.constraint(equalToConstant: 92),

            lapLabel.leadingAnchor.constraint(equalTo: swLabel.trailingAnchor, constant: 8),
            lapLabel.trailingAnchor.constraint(lessThanOrEqualTo: swStartPauseBtn.leadingAnchor, constant: -8),
            lapLabel.centerYAnchor.constraint(equalTo: stopwatchContainer.centerYAnchor),

            swStartPauseBtn.trailingAnchor.constraint(equalTo: swLapResetBtn.leadingAnchor, constant: -6),
            swStartPauseBtn.centerYAnchor.constraint(equalTo: stopwatchContainer.centerYAnchor),

            swLapResetBtn.trailingAnchor.constraint(equalTo: stopwatchContainer.trailingAnchor),
            swLapResetBtn.centerYAnchor.constraint(equalTo: stopwatchContainer.centerYAnchor)
        ])
    }

    private func configureMiniBtn(_ btn: NSButton, action: Selector, width: CGFloat, tint: NSColor = NSColor(calibratedWhite: 0.14, alpha: 0.72)) {
        btn.target = self
        btn.action = action
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.backgroundColor = tint.cgColor
        btn.layer?.cornerRadius = 5
        btn.layer?.borderWidth = 0.6
        btn.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
        btn.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        btn.contentTintColor = .white
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.widthAnchor.constraint(equalToConstant: width).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    func startActive() {
        isActive = true
        updateCountdownUI()
        updateStopwatchUI()
    }

    func stopActive() {
        // Keep countdown & stopwatch timers running in the background!
        isActive = false
    }

    override func layout() {
        super.layout()
        updateProgressWidth()
    }

    @objc private func toggleSubMode() {
        HubSettings.shared.triggerHaptic(.generic)
        subMode = (subMode == .countdown) ? .stopwatch : .countdown
        updateSubModeVisibility()
    }

    private func updateSubModeVisibility() {
        let isCD = (subMode == .countdown)
        countdownContainer.isHidden = !isCD
        stopwatchContainer.isHidden = isCD
        modeSwitchBtn.imagePosition = .imageOnly
        modeSwitchBtn.widthAnchor.constraint(equalToConstant: 30).isActive = true
        modeSwitchBtn.title = ""
        modeSwitchBtn.imageHugsTitle = true
        if let img = NSImage(systemSymbolName: isCD ? "hourglass" : "stopwatch", accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            modeSwitchBtn.image = img.withSymbolConfiguration(cfg) ?? img
            modeSwitchBtn.imagePosition = .imageLeading
            modeSwitchBtn.contentTintColor = .white
        }
        modeSwitchBtn.layer?.borderColor = (isCD ? NSColor.systemOrange : NSColor.systemCyan).withAlphaComponent(0.7).cgColor
    }

    // MARK: - Countdown Logic (Background-capable)

    @objc private func presetTapped(_ sender: NSButton) {
        let secs = TimeInterval(sender.tag * 60)
        isCountdownRunning = false
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdownEndDate = nil
        totalSeconds = secs
        remainingSeconds = secs
        updateCountdownUI()
    }

    @objc private func minus1Tapped() {
        adjustCountdown(delta: -60)
    }

    @objc private func plus1Tapped() {
        adjustCountdown(delta: 60)
    }

    private func adjustCountdown(delta: TimeInterval) {
        let next = max(60, remainingSeconds + delta)
        remainingSeconds = next
        if !isCountdownRunning {
            totalSeconds = next
        } else {
            totalSeconds = max(totalSeconds, next)
            countdownEndDate = Date().addingTimeInterval(next)
        }
        updateCountdownUI()
    }

    @objc private func toggleCountdown() {
        HubSettings.shared.triggerHaptic(.generic)
        if isCountdownRunning {
            if let end = countdownEndDate {
                remainingSeconds = max(0, end.timeIntervalSinceNow)
            }
            isCountdownRunning = false
            countdownTimer?.invalidate()
            countdownTimer = nil
            countdownEndDate = nil
        } else {
            if remainingSeconds <= 0 {
                remainingSeconds = totalSeconds
            }
            countdownEndDate = Date().addingTimeInterval(remainingSeconds)
            isCountdownRunning = true
            countdownTimer?.invalidate()
            countdownTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                self?.tickCountdown()
            }
        }
        updateCountdownUI()
    }

    @objc private func resetCountdown() {
        isCountdownRunning = false
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdownEndDate = nil
        flashTimer?.invalidate()
        flashTimer = nil
        layer?.backgroundColor = NSColor.clear.cgColor
        remainingSeconds = totalSeconds
        updateCountdownUI()
    }

    private func tickCountdown() {
        guard isCountdownRunning, let end = countdownEndDate else { return }
        let rem = end.timeIntervalSinceNow
        if rem <= 0 {
            remainingSeconds = 0
            isCountdownRunning = false
            countdownTimer?.invalidate()
            countdownTimer = nil
            countdownEndDate = nil
            updateCountdownUI()
            triggerCountdownFinishedAlert()
        } else {
            remainingSeconds = rem
            updateCountdownUI()
        }
    }

    private func updateCountdownUI() {
        let totalInt = Int(ceil(remainingSeconds))
        let mins = totalInt / 60
        let secs = totalInt % 60
        countdownLabel.stringValue = String(format: "%02d:%02d", mins, secs)
        cdStartPauseBtn.title = isCountdownRunning ? "❚❚" : "▶"
        cdStartPauseBtn.layer?.backgroundColor = (isCountdownRunning ? NSColor.systemOrange : NSColor.systemGreen).withAlphaComponent(0.45).cgColor
        updateProgressWidth()
    }

    private func updateProgressWidth() {
        let trackW = max(12, progressTrack.bounds.width)
        let ratio = totalSeconds > 0 ? CGFloat(max(0, min(1, remainingSeconds / totalSeconds))) : 0
        progressFillWidth.constant = max(4, trackW * ratio)
    }

    private func triggerCountdownFinishedAlert() {
        if let sound = NSSound(named: "Glass") ?? NSSound(named: "Ping") {
            sound.play()
        } else {
            NSSound.beep()
        }

        flashCount = 0
        flashTimer?.invalidate()
        flashTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            self.flashCount += 1
            let on = (self.flashCount % 2 == 1)
            self.layer?.backgroundColor = on
                ? NSColor.systemRed.withAlphaComponent(0.55).cgColor
                : NSColor.clear.cgColor
            if self.flashCount >= 8 {
                t.invalidate()
                self.flashTimer = nil
                self.layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }

    // MARK: - Stopwatch Logic

    @objc private func toggleStopwatch() {
        HubSettings.shared.triggerHaptic(.generic)
        if isStopwatchRunning {
            if let start = swStartDate {
                swElapsed += Date().timeIntervalSince(start)
            }
            isStopwatchRunning = false
            swStartDate = nil
            swTimer?.invalidate()
            swTimer = nil
        } else {
            swStartDate = Date()
            isStopwatchRunning = true
            swTimer?.invalidate()
            swTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
                self?.updateStopwatchUI()
            }
        }
        updateStopwatchUI()
    }

    @objc private func lapOrResetStopwatch() {
        HubSettings.shared.triggerHaptic(.generic)
        if isStopwatchRunning {
            let current = currentStopwatchElapsed()
            lastLapText = "Lap: \(formatStopwatch(current))"
            lapLabel.stringValue = lastLapText
        } else {
            swElapsed = 0
            swStartDate = nil
            lastLapText = ""
            lapLabel.stringValue = ""
            updateStopwatchUI()
        }
    }

    private func currentStopwatchElapsed() -> TimeInterval {
        if isStopwatchRunning, let start = swStartDate {
            return swElapsed + Date().timeIntervalSince(start)
        }
        return swElapsed
    }

    private func updateStopwatchUI() {
        let elapsed = currentStopwatchElapsed()
        swLabel.stringValue = formatStopwatch(elapsed)
        swStartPauseBtn.title = isStopwatchRunning ? "❚❚" : "▶"
        swStartPauseBtn.layer?.backgroundColor = (isStopwatchRunning ? NSColor.systemOrange : NSColor.systemGreen).withAlphaComponent(0.45).cgColor
        if isStopwatchRunning {
            swLapResetBtn.title = ""
            swLapResetBtn.image = NSImage(systemSymbolName: "flag.fill", accessibilityDescription: "Lap")
        } else {
            swLapResetBtn.image = nil
            swLapResetBtn.title = "↺"
        }
    }

    private func formatStopwatch(_ interval: TimeInterval) -> String {
        let totalCs = Int(interval * 100)
        let cs = totalCs % 100
        let totalSec = totalCs / 100
        let secs = totalSec % 60
        let mins = totalSec / 60
        return String(format: "%02d:%02d.%02d", mins, secs, cs)
    }
}

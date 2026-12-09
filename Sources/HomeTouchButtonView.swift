import Cocoa
import SwiftUI
import IOKit.ps

enum HomeTouchEyeState: Equatable {
    case normal
    case touched
    case swiped
    case music
    case sleepy
    case charging
    case lowBattery
    case dizzy
    case wakeGreeting
    case awe
    case sneeze
    case closeXX
    case sunglasses
    case gentleSway
    case angry
    case waterReminder
}

final class HomeTouchEyeModel: ObservableObject {
    @AppStorage("robotStaticMode") var robotStaticMode: Bool = false
    @Published var eyeOffset: CGSize = .zero
    @Published var isBlinking: Bool = false
    @Published var eyeState: HomeTouchEyeState = .normal
    @Published var isInspectorMode: Bool = false
    @Published var musicBounce: Bool = false
    @Published var dizzyAngle: Double = 0
    @Published var customColor: Color = Color(HubSettings.shared.robotEyeColor)
    @Published var sleepBubbleExpanded: Bool = false
    @Published var sunglassesDropped: Bool = false
    @Published var swayAngle: Double = 0
    @Published var isLowBattery: Bool = false
    @Published var isChargingActive: Bool = false
    @Published var laserDotX: CGFloat? = nil
    @Published var waterWavePhase: CGFloat = 0
    @Published var bubblePos: CGPoint? = nil
    @Published var bubblePopped: Bool = false
    @Published var isWandering: Bool = false
    @Published var wanderOffsetX: CGFloat = 0
    @Published var wanderOpacity: Double = 1.0
    @Published var wanderBrakeTilt: Double = 0
    @Published var isListeningVoice: Bool = false
    private var voiceObserver: NSObjectProtocol?
    private var wanderWorkItems: [DispatchWorkItem] = []

    private var wasHighBrightness: Bool = false
    private var wasPluggedIn: Bool? = nil

    private var mouseMonitor: Any?
    private var keyDownMonitor: Any?
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var lockObserver: NSObjectProtocol?
    private var unlockObserver: NSObjectProtocol?
    private var didWakeObserver: NSObjectProtocol?
    private var testEyeObserver: NSObjectProtocol?
    private var appTerminateObserver: NSObjectProtocol?
    private var colorObserver: NSObjectProtocol?

    private var blinkWorkItem: DispatchWorkItem?
    private var resetStateWorkItem: DispatchWorkItem?
    private var statusTimer: Timer?
    private var sneezeTimer: Timer?
    private var waterTimer: Timer?
    private var waterWaveTimer: Timer?
    private var musicBounceTimer: Timer?
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var pendingWaterReminderUntil: Date? = nil
    private var lastRemindedHour: Int = Calendar.current.component(.hour, from: Date())

    private var mrAdapterListenerID: UUID?
    private var wasAdapterPlaying: Bool = false
    private var pendingPauseWorkItem: DispatchWorkItem?

    private var lastMouseUpdate: CFTimeInterval = 0
    private var isScreenAsleep: Bool = false

    // Power state
    // (wasPluggedIn and isLowBattery are declared above)

    // Shake-to-locate detection
    private var lastMouseX: CGFloat? = nil
    private var lastDir: Int = 0
    private var reversalTimestamps: [CFTimeInterval] = []

    // Audio / Idle flags
    private var isAudioPlaying: Bool = false
    private var isSleepyIdle: Bool = false
    var isSleepyIdleForBubble: Bool { isSleepyIdle }

    init() {
        if !robotStaticMode {
            setupEventDrivenMouseAndScrollTracking()
            setupKeyMonitors()
            setupSleepAndWakeObservers()
            setupAppTerminateObserver()
            setupPowerSourceObserver()
            setupMediaRemoteAdapter()
            setupLightweightStatusTimer()
            scheduleNextBlink()
            scheduleNextIdleBehavior()
            scheduleNextWaterReminder()
        }

        colorObserver = NotificationCenter.default.addObserver(forName: .customAppNameChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.customColor = Color(HubSettings.shared.robotEyeColor)
            self.applyStaticModeIfNeeded()
        }
        testEyeObserver = NotificationCenter.default.addObserver(forName: .testRobotEye, object: nil, queue: .main) { [weak self] note in
            guard let id = note.object as? String else { return }
            self?.runTestExpression(id)
        }
        voiceObserver = NotificationCenter.default.addObserver(forName: .robotVoiceListeningChanged, object: nil, queue: .main) { [weak self] note in
            guard let self = self, let listening = note.object as? Bool else { return }
            self.isListeningVoice = listening
            if !listening {
                self.triggerTouch()
            }
        }
    }

    deinit {
        if let mon = mouseMonitor { NSEvent.removeMonitor(mon) }
        if let mon = keyDownMonitor { NSEvent.removeMonitor(mon) }
        let nc = NSWorkspace.shared.notificationCenter
        if let obs = sleepObserver { nc.removeObserver(obs) }
        if let obs = wakeObserver { nc.removeObserver(obs) }
        if let obs = lockObserver { DistributedNotificationCenter.default().removeObserver(obs) }
        if let obs = unlockObserver { DistributedNotificationCenter.default().removeObserver(obs) }
        if let obs = didWakeObserver { nc.removeObserver(obs) }
        if let id = mrAdapterListenerID { MediaRemoteAdapterClient.shared.removePlaybackListener(id) }
        pendingPauseWorkItem?.cancel()
        if let obs = testEyeObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = voiceObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = appTerminateObserver { nc.removeObserver(obs) }
        if let obs = colorObserver { NotificationCenter.default.removeObserver(obs) }
        if let src = powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
        }
        blinkWorkItem?.cancel()
        resetStateWorkItem?.cancel()
        statusTimer?.invalidate()
        sneezeTimer?.invalidate()
        waterTimer?.invalidate()
        waterWaveTimer?.invalidate()
        musicBounceTimer?.invalidate()
    }

    private func applyStaticModeIfNeeded() {
        if robotStaticMode {
            if let mon = mouseMonitor { NSEvent.removeMonitor(mon); mouseMonitor = nil }
            if let mon = keyDownMonitor { NSEvent.removeMonitor(mon); keyDownMonitor = nil }
            if let id = mrAdapterListenerID { MediaRemoteAdapterClient.shared.removePlaybackListener(id); mrAdapterListenerID = nil }
            blinkWorkItem?.cancel(); blinkWorkItem = nil
            resetStateWorkItem?.cancel(); resetStateWorkItem = nil
            statusTimer?.invalidate(); statusTimer = nil
            sneezeTimer?.invalidate(); sneezeTimer = nil
            waterTimer?.invalidate(); waterTimer = nil
            waterWaveTimer?.invalidate(); waterWaveTimer = nil
            musicBounceTimer?.invalidate(); musicBounceTimer = nil
            isBlinking = false
            isAudioPlaying = false
            isSleepyIdle = false
            eyeOffset = .zero
            eyeState = .normal
        } else {
            if mouseMonitor == nil { setupEventDrivenMouseAndScrollTracking() }
            if keyDownMonitor == nil { setupKeyMonitors() }
            if mrAdapterListenerID == nil { setupMediaRemoteAdapter() }
            if statusTimer == nil { setupLightweightStatusTimer() }
            scheduleNextBlink()
            scheduleNextIdleBehavior()
        }
    }

    private func setupEventDrivenMouseAndScrollTracking() {
        guard !robotStaticMode else { return }
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .scrollWheel]) { [weak self] ev in
            guard let self = self, !self.isScreenAsleep else { return }
            let now = CACurrentMediaTime()

            if ev.type == .scrollWheel {
                let dy = ev.scrollingDeltaY
                if abs(dy) > 12.0 {
                    let glanceY = max(-3.2, min(3.2, -dy * 0.08))
                    DispatchQueue.main.async {
                        self.eyeOffset = CGSize(width: self.eyeOffset.width, height: glanceY)
                    }
                }
                return
            }

            let mouse = NSEvent.mouseLocation

            // Shake-to-locate detection (>= 6 horizontal reversals in 1.5s)
            if let prevX = self.lastMouseX {
                let dx = mouse.x - prevX
                if abs(dx) > 4.0 {
                    let dir = dx > 0 ? 1 : -1
                    if self.lastDir != 0 && dir != self.lastDir {
                        self.reversalTimestamps.append(now)
                        self.reversalTimestamps.removeAll { now - $0 > 1.5 }
                        if self.reversalTimestamps.count >= 6 {
                            self.reversalTimestamps.removeAll()
                            DispatchQueue.main.async { self.triggerDizzy() }
                        }
                    }
                    self.lastDir = dir
                    self.lastMouseX = mouse.x
                }
            } else {
                self.lastMouseX = mouse.x
            }

            guard now - self.lastMouseUpdate >= 0.06 else { return }
            self.lastMouseUpdate = now

            let screen = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let nx = max(-1.0, min(1.0, (mouse.x - screen.midX) / max(1.0, screen.width * 0.5)))
            let ny = max(-1.0, min(1.0, (mouse.y - screen.midY) / max(1.0, screen.height * 0.5)))
            let target = CGSize(width: nx * 4.2, height: -ny * 2.2)

            DispatchQueue.main.async {
                self.checkPendingWaterReminder()
                if self.isWandering {
                    self.dashBackFromWander()
                }
                if self.isSleepyIdle {
                    self.isSleepyIdle = false
                    self.triggerWakeGreeting()
                }
                self.eyeOffset = target
            }
        }
    }

    private func setupKeyMonitors() {
        keyDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.checkPendingWaterReminder()
                if self.isWandering { self.dashBackFromWander() }
            }
            if self.isSleepyIdle {
                DispatchQueue.main.async {
                    self.isSleepyIdle = false
                    self.triggerWakeGreeting()
                }
            }
            let flags = ev.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Cmd + W (13) or Cmd + Q (12) -> quick X X flash
            if flags.contains(.command) && !flags.contains(.option) && !flags.contains(.control) && (ev.keyCode == 13 || ev.keyCode == 12) {
                DispatchQueue.main.async {
                    self.triggerCloseXX()
                }
            }
            // Cmd + Shift + N (45) -> Incognito Cool Sunglasses for 2s
            if flags.contains([.command, .shift]) && ev.keyCode == 45 {
                DispatchQueue.main.async {
                    self.triggerSunglasses()
                }
            }
        }
    }

    private func setupAppTerminateObserver() {
        let nc = NSWorkspace.shared.notificationCenter
        appTerminateObserver = nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.triggerCloseXX()
        }
    }

    private func setupSleepAndWakeObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        sleepObserver = nc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.isScreenAsleep = true
            self?.eyeState = .sleepy
            self?.blinkWorkItem?.cancel()
            self?.blinkWorkItem = nil
            self?.sneezeTimer?.invalidate()
            self?.sneezeTimer = nil
            self?.isBlinking = false
        }
        wakeObserver = nc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.isScreenAsleep = false
            self.scheduleNextBlink()
            self.scheduleNextIdleBehavior()
        }
        lockObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.isSleepyIdle = false
            self?.eyeState = .sleepy
        }
        unlockObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.eyeState = .sleepy
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.triggerWakeGreeting()
            }
        }
        didWakeObserver = nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleNextWaterReminder()
        }
    }

    private func scheduleNextWaterReminder() {
        waterTimer?.invalidate()
        guard let nextHour = Calendar.current.nextDate(
            after: Date(),
            matching: DateComponents(minute: 0, second: 0),
            matchingPolicy: .nextTime
        ) else { return }
        let interval = max(1.0, nextHour.timeIntervalSinceNow)
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            if HubSettings.shared.isWaterReminderEnabled {
                let mouseIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
                let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
                let idle = min(mouseIdle, keyIdle)
                if !self.isScreenAsleep && idle < 55.0 {
                    self.triggerWaterReminder()
                } else {
                    self.pendingWaterReminderUntil = Date().addingTimeInterval(15 * 60)
                }
            }
            self.scheduleNextWaterReminder()
        }
        t.tolerance = 1.0
        waterTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func checkPendingWaterReminder() {
        guard let deadline = pendingWaterReminderUntil else { return }
        pendingWaterReminderUntil = nil
        if Date() <= deadline && HubSettings.shared.isWaterReminderEnabled {
            triggerWaterReminder()
        }
    }

    func triggerWaterReminder() {
        HubSettings.shared.triggerHaptic(.alignment)
        waterWaveTimer?.invalidate()
        waterWaveTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0, repeats: true) { [weak self] _ in
            self?.waterWavePhase += 0.25
        }
        if let wt = waterWaveTimer {
            RunLoop.main.add(wt, forMode: .common)
        }
        scheduleTemporaryState(.waterReminder, duration: 8.0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
            self?.waterWaveTimer?.invalidate()
            self?.waterWaveTimer = nil
        }
    }

    func runTestExpression(_ id: String) {
        switch id {
        case "touched": triggerTouch()
        case "swiped": triggerSwipe()
        case "music":
            isAudioPlaying = true
            updateMusicBounceTimer()
            scheduleTemporaryState(.music, duration: 3.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.isAudioPlaying = false
                self?.updateMusicBounceTimer()
            }
        case "angry": triggerAngryMode()
        case "charging": triggerChargingBoost()
        case "lowBattery":
            isLowBattery = true
            scheduleTemporaryState(.lowBattery, duration: 3.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.checkPowerSource(triggerBoostIfPlugged: false)
            }
        case "dizzy": triggerDizzy()
        case "sunglasses": triggerSunglasses()
        case "wake": triggerWakeGreeting()
        case "sneeze": triggerCuteSneeze()
        case "sway": triggerGentleSway()
        case "laser": triggerLaserPointer()
        case "bubble": triggerSoapBubble()
        case "wander": triggerWanderingEyes()
        case "water": triggerWaterReminder()
        case "closeXX": triggerCloseXX()
        default: break
        }
    }

    private func setupPowerSourceObserver() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx = ctx else { return }
            let model = Unmanaged<HomeTouchEyeModel>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async {
                model.checkPowerSource(triggerBoostIfPlugged: true)
            }
        }, context)?.takeRetainedValue() {
            powerSourceRunLoopSource = src
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        }
        checkPowerSource(triggerBoostIfPlugged: false)
    }

    private func checkPowerSource(triggerBoostIfPlugged: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }

        var pluggedIn = false
        var capacity = 100
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            if let state = desc[kIOPSPowerSourceStateKey] as? String, state == kIOPSACPowerValue {
                pluggedIn = true
            }
            if let cap = desc[kIOPSCurrentCapacityKey] as? Int {
                capacity = cap
            }
        }

        let prevPlugged = wasPluggedIn
        wasPluggedIn = pluggedIn
        isChargingActive = pluggedIn
        isLowBattery = (!pluggedIn && capacity < 15)

        if triggerBoostIfPlugged, prevPlugged == false, pluggedIn == true {
            triggerChargingBoost()
        } else {
            refreshResolvedState()
        }
    }

    private func setupMediaRemoteAdapter() {
        mrAdapterListenerID = MediaRemoteAdapterClient.shared.addPlaybackListener { [weak self] isPlaying, _ in
            guard let self = self else { return }
            if self.wasAdapterPlaying && !isPlaying {
                self.pendingPauseWorkItem?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    guard let self = self, !self.wasAdapterPlaying else { return }
                    self.isAudioPlaying = false
                    self.updateMusicBounceTimer()
                    self.triggerAngryMode()
                }
                self.pendingPauseWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: item)
            } else if isPlaying {
                self.pendingPauseWorkItem?.cancel()
                if !self.isAudioPlaying {
                    self.isAudioPlaying = true
                    self.updateMusicBounceTimer()
                    self.refreshResolvedState()
                }
            } else if self.isAudioPlaying {
                self.isAudioPlaying = false
                self.updateMusicBounceTimer()
                self.refreshResolvedState()
            }
            self.wasAdapterPlaying = isPlaying
        }
    }

    private func setupLightweightStatusTimer() {
        statusTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self = self, !self.isScreenAsleep else { return }
            let now = CACurrentMediaTime()
            let mouseIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
            let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            let sleepy = (min(mouseIdle, keyIdle) >= 45.0)

            // App-Nap-immune on-the-hour Water Reminder check (e.g. 9:00, 10:00...)
            let nowDate = Date()
            let comps = Calendar.current.dateComponents([.hour, .minute], from: nowDate)
            if let hr = comps.hour, let minute = comps.minute, hr != self.lastRemindedHour {
                self.lastRemindedHour = hr
                if minute == 0 && HubSettings.shared.isWaterReminderEnabled {
                    let idle = min(mouseIdle, keyIdle)
                    if !self.isScreenAsleep && idle < 55.0 {
                        self.triggerWaterReminder()
                    } else {
                        self.pendingWaterReminderUntil = nowDate.addingTimeInterval(15 * 60)
                    }
                }
            }

            // Check screen brightness >= 90%
            let bright = Self.currentDisplayBrightness()
            if bright >= 0.90 && !self.wasHighBrightness {
                self.wasHighBrightness = true
                self.triggerSunglasses()
            } else if bright < 0.85 {
                self.wasHighBrightness = false
            }

            if sleepy != self.isSleepyIdle {
                self.isSleepyIdle = sleepy
                self.refreshResolvedState()
            }
        }
        statusTimer?.tolerance = 0.25
        if let t = statusTimer {
            RunLoop.main.add(t, forMode: .common)
        }
    }

    private static func currentDisplayBrightness() -> Float {
        var brightness: Float = 0.5
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"))
        if service != 0 {
            IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &brightness)
            IOObjectRelease(service)
        }
        return brightness
    }

    private func updateMusicBounceTimer() {
        if isAudioPlaying {
            if musicBounceTimer == nil {
                musicBounceTimer = Timer.scheduledTimer(withTimeInterval: 0.24, repeats: true) { [weak self] _ in
                    self?.musicBounce.toggle()
                }
                if let t = musicBounceTimer {
                    RunLoop.main.add(t, forMode: .common)
                }
            }
        } else {
            musicBounceTimer?.invalidate()
            musicBounceTimer = nil
            musicBounce = false
        }
    }

    private func refreshResolvedState() {
        if robotStaticMode {
            eyeOffset = .zero
            eyeState = .normal
            isBlinking = false
            return
        }
        switch eyeState {
        case .touched, .swiped, .charging, .dizzy, .wakeGreeting, .awe, .sneeze, .closeXX, .sunglasses, .gentleSway, .angry, .waterReminder:
            return
        default:
            break
        }
        if isAudioPlaying {
            eyeState = .music
        } else if isLowBattery {
            eyeState = .lowBattery
        } else if isSleepyIdle {
            eyeState = .sleepy
            eyeOffset = .zero
        } else {
            eyeState = .normal
        }
    }

    private func scheduleNextBlink() {
        blinkWorkItem?.cancel()
        guard !isScreenAsleep else { return }
        let delay = Double.random(in: 3.0...5.0)
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, !self.isScreenAsleep else { return }
            if self.eyeState == .normal || self.eyeState == .lowBattery {
                self.isBlinking = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                    self?.isBlinking = false
                    self?.scheduleNextBlink()
                }
            } else {
                self.scheduleNextBlink()
            }
        }
        blinkWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func scheduleNextIdleBehavior() {
        sneezeTimer?.invalidate()
        guard !isScreenAsleep else { return }
        let interval: TimeInterval = 20.0
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            guard let self = self, !self.isScreenAsleep else { return }
            let mouseIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
            let keyIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
            let idle = min(mouseIdle, keyIdle)
            if idle >= 18.0 && idle < 55.0 && self.eyeState == .normal {
                let pick = Int.random(in: 0..<24)
                switch pick {
                case 0..<3:
                    self.triggerCuteSneeze()
                case 3..<6:
                    self.triggerGentleSway()
                case 6..<9:
                    self.scheduleTemporaryState(.touched, duration: 0.75)
                case 9..<12:
                    self.triggerDoubleBlink()
                case 12..<15:
                    self.scheduleTemporaryState(.wakeGreeting, duration: 1.2)
                case 15..<18:
                    self.triggerLaserPointer()
                case 18..<21:
                    self.triggerSoapBubble()
                default:
                    self.triggerWanderingEyes()
                }
            }
            self.scheduleNextIdleBehavior()
        }
        t.tolerance = 2.0
        sneezeTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    func triggerGentleSway() {
        swayAngle = 0
        scheduleTemporaryState(.gentleSway, duration: 2.2)
        withAnimation(.easeInOut(duration: 0.55)) { swayAngle = -4.0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            withAnimation(.easeInOut(duration: 0.55)) { self?.swayAngle = 4.0 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.10) { [weak self] in
            withAnimation(.easeInOut(duration: 0.55)) { self?.swayAngle = -4.0 }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) { [weak self] in
            withAnimation(.easeInOut(duration: 0.55)) { self?.swayAngle = 0 }
        }
    }

    func triggerDoubleBlink() {
        isBlinking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
            self?.isBlinking = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
                self?.isBlinking = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
                    self?.isBlinking = false
                }
            }
        }
    }

    func triggerSoapBubble() {
        bubblePopped = false
        bubblePos = CGPoint(x: 2, y: 12)
        eyeOffset = CGSize(width: 0.5, height: 2.2)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.bubblePos = CGPoint(x: -3, y: -11)
            self?.eyeOffset = CGSize(width: -0.6, height: -2.4)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.55) { [weak self] in
            self?.bubblePopped = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.90) { [weak self] in
            self?.bubblePos = nil
            self?.bubblePopped = false
            self?.eyeOffset = .zero
        }
    }

    func triggerWanderingEyes() {
        wanderWorkItems.forEach { $0.cancel() }
        wanderWorkItems.removeAll()
        isWandering = true
        wanderOpacity = 1.0
        wanderOffsetX = 0
        wanderBrakeTilt = 0

        let schedule: (TimeInterval, @escaping () -> Void) -> Void = { [weak self] delay, block in
            let w = DispatchWorkItem(block: block)
            self?.wanderWorkItems.append(w)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
        }

        // Look left & right
        eyeOffset = CGSize(width: -4.0, height: 0)
        schedule(0.35) { [weak self] in self?.eyeOffset = CGSize(width: 4.0, height: 0) }
        // Slide all the way past the left edge of Home Touch until out of sight (no opacity fade)
        schedule(0.75) { [weak self] in
            withAnimation(.easeInOut(duration: 0.85)) {
                self?.wanderOffsetX = -65
            }
        }
        // Auto-return if untouched
        schedule(4.2) { [weak self] in
            self?.dashBackFromWander()
        }
    }

    func dashBackFromWander() {
        guard isWandering else { return }
        wanderWorkItems.forEach { $0.cancel() }
        wanderWorkItems.removeAll()
        isWandering = false
        eyeOffset = .zero
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
            wanderOffsetX = 0
            wanderOpacity = 1.0
            wanderBrakeTilt = 10.0
        }
        isBlinking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.isBlinking = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
            withAnimation(.spring(response: 0.48, dampingFraction: 0.78)) {
                self?.wanderBrakeTilt = 0
            }
        }
    }

    func triggerTouch() {
        if isWandering { dashBackFromWander() }
        scheduleTemporaryState(.touched, duration: 0.85)
    }

    func triggerSwipe() {
        scheduleTemporaryState(.swiped, duration: 1.25)
    }

    func triggerChargingBoost() {
        HubSettings.shared.triggerHaptic(.levelChange)
        scheduleTemporaryState(.charging, duration: 2.0)
    }

    func triggerDizzy() {
        dizzyAngle = 0
        eyeOffset = .zero
        scheduleTemporaryState(.dizzy, duration: 1.5)
        withAnimation(.linear(duration: 1.5)) {
            dizzyAngle = 720
        }
    }

    func triggerAngryMode() {
        HubSettings.shared.triggerHaptic(.generic)
        scheduleTemporaryState(.angry, duration: 2.0)
    }

    func triggerLaserPointer() {
        // Fly in from outside left (-42) -> bounce around -> zip out right (42)
        laserDotX = -42
        eyeOffset = CGSize(width: -4.5, height: 0.4)
        let positions: [CGFloat] = [-18, 18, -14, 16]
        for (idx, pos) in positions.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 + Double(idx) * 0.45) { [weak self] in
                guard let self = self else { return }
                self.laserDotX = pos
                self.eyeOffset = CGSize(width: pos * 0.23, height: (idx % 2 == 0) ? -0.8 : 0.8)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.90) { [weak self] in
            self?.laserDotX = 42
            self?.eyeOffset = CGSize(width: 4.5, height: 0.2)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.20) { [weak self] in
            self?.laserDotX = nil
            self?.eyeOffset = .zero
        }
    }

    func triggerCloseXX() {
        scheduleTemporaryState(.closeXX, duration: 1.0)
    }

    func triggerSunglasses() {
        sunglassesDropped = false
        scheduleTemporaryState(.sunglasses, duration: 2.0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            self?.sunglassesDropped = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.68) { [weak self] in
            self?.sunglassesDropped = false
        }
    }

    func triggerWakeGreeting() {
        isBlinking = false
        // Start from closed/sleepy (- -), then open wide (O O), blink 2x, then smile (^ ^)
        eyeState = .sleepy
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
            guard let self = self else { return }
            self.eyeState = .awe
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
                guard let self = self else { return }
                self.eyeState = .normal
                self.isBlinking = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                    self?.isBlinking = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                        self?.isBlinking = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                            self?.isBlinking = false
                            self?.scheduleTemporaryState(.wakeGreeting, duration: 2.4)
                        }
                    }
                }
            }
        }
    }

    func triggerCuteSneeze() {
        HubSettings.shared.triggerHaptic(.generic)
        eyeState = .sneeze
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
            guard let self = self else { return }
            self.eyeState = .normal
            self.isBlinking = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
                self?.isBlinking = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
                    self?.isBlinking = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
                        self?.isBlinking = false
                        self?.refreshResolvedState()
                    }
                }
            }
        }
    }

    private func scheduleTemporaryState(_ state: HomeTouchEyeState, duration: TimeInterval) {
        resetStateWorkItem?.cancel()
        eyeState = state
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.eyeState = .normal
            self.refreshResolvedState()
        }
        resetStateWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }
}

struct HomeTouchButtonView: View {
    @ObservedObject var model: HomeTouchEyeModel

    private var activeColor: Color {
        if model.eyeState == .angry {
            return Color(red: 1.0, green: 69.0 / 255.0, blue: 58.0 / 255.0)
        }
        if model.eyeState == .charging {
            return Color(red: 48.0 / 255.0, green: 209.0 / 255.0, blue: 88.0 / 255.0)
        }
        if model.isLowBattery {
            return Color(red: 1.0, green: 159.0 / 255.0, blue: 10.0 / 255.0)
        }
        return model.customColor
    }

    var body: some View {
        ZStack {
            HStack(spacing: 6.5) {
                leftEye
                rightEye
            }
            .overlay(alignment: .top) {
                if model.eyeState == .sleepy && model.isSleepyIdleForBubble {
                    Circle()
                        .stroke(activeColor.opacity(0.65), lineWidth: 1.1)
                        .background(Circle().fill(activeColor.opacity(0.14)))
                        .frame(width: 7.5, height: 7.5)
                        .scaleEffect(model.sleepBubbleExpanded ? 1.18 : 0.65)
                        .offset(y: -5.5)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                                model.sleepBubbleExpanded = true
                            }
                        }
                        .onDisappear {
                            model.sleepBubbleExpanded = false
                        }
                }
            }
            .overlay(alignment: .topTrailing) {
                if model.eyeState == .angry {
                    Text("💢")
                        .font(.system(size: 8.5))
                        .offset(x: 4, y: -5)
                }
            }
            .offset(x: model.eyeOffset.width + model.wanderOffsetX, y: model.eyeOffset.height)
            .offset(y: model.eyeState == .music ? (model.musicBounce ? -1.4 : 0.8) : 0)
            .rotationEffect(.degrees(
                model.wanderBrakeTilt +
                (model.isListeningVoice ? -6.5 : 0) +
                (model.eyeState == .gentleSway ? model.swayAngle :
                (model.eyeState == .music ? (model.musicBounce ? -4.0 : 4.0) : 0))
            ))
            .animation(.spring(response: 0.35, dampingFraction: 0.75), value: model.eyeOffset)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: model.eyeState)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: model.musicBounce)

            if model.eyeState == .sunglasses {
                sunglassesView
                    .offset(model.eyeOffset)
                    .offset(y: model.sunglassesDropped ? 0 : -14)
                    .opacity(model.sunglassesDropped ? 1.0 : 0.0)
                    .animation(.spring(response: 0.30, dampingFraction: 0.76), value: model.sunglassesDropped)
                    .animation(.spring(response: 0.35, dampingFraction: 0.75), value: model.eyeOffset)
            }

            if let dotX = model.laserDotX {
                Circle()
                    .fill(Color(red: 1.0, green: 0.25, blue: 0.35))
                    .frame(width: 4.5, height: 4.5)
                    .shadow(color: Color(red: 1.0, green: 0.25, blue: 0.35).opacity(0.95), radius: 4.0)
                    .offset(x: dotX, y: 7.5)
                    .animation(.easeInOut(duration: 0.42), value: dotX)
            }

            if let bubble = model.bubblePos {
                Circle()
                    .stroke(Color(red: 0.55, green: 0.92, blue: 1.0).opacity(model.bubblePopped ? 0 : 0.85), lineWidth: 1.1)
                    .background(Circle().fill(Color.white.opacity(model.bubblePopped ? 0 : 0.14)))
                    .frame(width: 8.0, height: 8.0)
                    .scaleEffect(model.bubblePopped ? 1.6 : 1.0)
                    .offset(x: bubble.x, y: bubble.y)
                    .animation(.easeInOut(duration: 1.45), value: bubble)
                    .animation(.easeOut(duration: 0.28), value: model.bubblePopped)
            }

            if model.isInspectorMode {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        model.customColor.opacity(0.78),
                        style: StrokeStyle(lineWidth: 1.2, dash: [4, 2.5])
                    )
                    .padding(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hydrationCupEye: some View {
        let waterBlue = Color(red: 50.0 / 255.0, green: 173.0 / 255.0, blue: 230.0 / 255.0) // #32ADE6
        return ZStack {
            WaveWaterShape(phase: model.waterWavePhase, fillLevel: 0.65)
                .fill(waterBlue)
                .clipShape(RoundedRectangle(cornerRadius: 3.2, style: .continuous))
            RoundedRectangle(cornerRadius: 3.2, style: .continuous)
                .stroke(waterBlue.opacity(0.95), lineWidth: 1.3)
        }
        .frame(width: 8.8, height: 11.6)
        .shadow(color: waterBlue.opacity(0.75), radius: 4.0)
    }

    private var halfMoonEye: some View {
        UnevenRoundedRectangle(
            topLeadingRadius: 9.0,
            bottomLeadingRadius: 2.0,
            bottomTrailingRadius: 2.0,
            topTrailingRadius: 9.0,
            style: .continuous
        )
        .fill(activeColor)
        .frame(width: 10.6, height: 8.4)
        .shadow(color: activeColor.opacity(0.75), radius: 3.8)
    }

    private var happyArcEye: some View {
        Path { p in
            p.move(to: CGPoint(x: 0.5, y: 7.0))
            p.addQuadCurve(to: CGPoint(x: 9.5, y: 7.0), control: CGPoint(x: 5.0, y: 0.5))
        }
        .stroke(activeColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        .frame(width: 10.0, height: 9.0)
        .shadow(color: activeColor.opacity(0.75), radius: 3.5)
    }

    private var sunglassesView: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 3.4, style: .continuous)
                .fill(Color.black.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 3.4, style: .continuous)
                        .stroke(model.customColor.opacity(0.9), lineWidth: 1.3)
                )
                .frame(width: 10.5, height: 12.2)

            Rectangle()
                .fill(model.customColor.opacity(0.9))
                .frame(width: 3.2, height: 1.6)
                .offset(y: -1.8)

            RoundedRectangle(cornerRadius: 3.4, style: .continuous)
                .fill(Color.black.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 3.4, style: .continuous)
                        .stroke(model.customColor.opacity(0.9), lineWidth: 1.3)
                )
                .frame(width: 10.5, height: 12.2)
        }
        .shadow(color: model.customColor.opacity(0.45), radius: 3.0)
    }

    @ViewBuilder
    private var leftEye: some View {
        switch model.eyeState {
        case .touched:
            RoundedRectangle(cornerRadius: 2.8, style: .continuous)
                .fill(activeColor)
                .frame(width: 9.5, height: 11.6)
                .scaleEffect(x: 1.12, y: 0.14)
                .shadow(color: activeColor.opacity(0.65), radius: 3.5)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: model.eyeState)
        case .swiped, .sneeze:
            RoundedRectangle(cornerRadius: 2.8, style: .continuous)
                .fill(activeColor)
                .frame(width: 9.5, height: 11.6)
                .scaleEffect(x: 1.15, y: 0.18)
                .rotationEffect(.degrees(14))
                .shadow(color: activeColor.opacity(0.65), radius: 3.5)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: model.eyeState)
        case .music:
            halfMoonEye
        case .charging, .wakeGreeting:
            happyArcEye
        case .angry:
            UnevenRoundedRectangle(
                topLeadingRadius: 1.0,
                bottomLeadingRadius: 4.0,
                bottomTrailingRadius: 4.0,
                topTrailingRadius: 4.0,
                style: .continuous
            )
            .fill(activeColor)
            .frame(width: 9.6, height: 9.6)
            .rotationEffect(.degrees(18))
            .shadow(color: activeColor.opacity(0.80), radius: 4.0)
        case .sleepy:
            RoundedRectangle(cornerRadius: 2.8, style: .continuous)
                .fill(activeColor.opacity(0.75))
                .frame(width: 9.2, height: 11.6)
                .scaleEffect(x: 1.05, y: 0.26)
                .shadow(color: activeColor.opacity(0.45), radius: 2.5)
                .animation(.easeInOut(duration: 0.35), value: model.eyeState)
        case .lowBattery:
            RoundedRectangle(cornerRadius: 3.0, style: .continuous)
                .fill(activeColor)
                .frame(width: 9.0, height: 11.6)
                .scaleEffect(x: model.isBlinking ? 1.10 : 1.02, y: model.isBlinking ? 0.10 : 0.55)
                .rotationEffect(.degrees(-8))
                .shadow(color: activeColor.opacity(0.60), radius: 3.0)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: model.isBlinking)
        case .dizzy:
            RoundedRectangle(cornerRadius: 3.0, style: .continuous)
                .stroke(activeColor, lineWidth: 2.0)
                .frame(width: 8.5, height: 8.5)
                .rotationEffect(.degrees(model.dizzyAngle))
                .shadow(color: activeColor.opacity(0.70), radius: 3.5)
        case .awe:
            RoundedRectangle(cornerRadius: 4.0, style: .continuous)
                .fill(activeColor)
                .frame(width: 9.2, height: 12.6)
                .scaleEffect(1.16)
                .shadow(color: activeColor.opacity(0.85), radius: 4.5)
                .animation(.spring(response: 0.32, dampingFraction: 0.72), value: model.eyeState)
        case .closeXX:
            ZStack {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(activeColor)
                    .frame(width: 9.5, height: 2.2)
                    .rotationEffect(.degrees(45))
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(activeColor)
                    .frame(width: 9.5, height: 2.2)
                    .rotationEffect(.degrees(-45))
            }
            .shadow(color: activeColor.opacity(0.75), radius: 3.5)
        case .waterReminder:
            hydrationCupEye
        case .normal, .sunglasses, .gentleSway:
            RoundedRectangle(cornerRadius: 3.2, style: .continuous)
                .fill(activeColor)
                .frame(width: 8.8, height: 11.6)
                .scaleEffect(x: model.isBlinking ? 1.12 : 1.0, y: model.isBlinking ? 0.1 : 1.0)
                .shadow(color: activeColor.opacity(0.65), radius: 3.5)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: model.isBlinking)
        }
    }

    @ViewBuilder
    private var rightEye: some View {
        switch model.eyeState {
        case .swiped, .sneeze:
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(activeColor)
                .frame(width: 8.5, height: 10.5)
                .scaleEffect(x: 1.15, y: 0.18)
                .rotationEffect(.degrees(-14))
                .shadow(color: activeColor.opacity(0.65), radius: 3.5)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: model.eyeState)
        case .music:
            halfMoonEye
        case .charging, .wakeGreeting:
            happyArcEye
        case .angry:
            UnevenRoundedRectangle(
                topLeadingRadius: 4.0,
                bottomLeadingRadius: 4.0,
                bottomTrailingRadius: 4.0,
                topTrailingRadius: 1.0,
                style: .continuous
            )
            .fill(activeColor)
            .frame(width: 8.8, height: 8.6)
            .rotationEffect(.degrees(-18))
            .shadow(color: activeColor.opacity(0.80), radius: 4.0)
        case .sleepy:
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(activeColor.opacity(0.75))
                .frame(width: 8.2, height: 10.5)
                .scaleEffect(x: 1.05, y: 0.26)
                .shadow(color: activeColor.opacity(0.45), radius: 2.5)
                .animation(.easeInOut(duration: 0.35), value: model.eyeState)
        case .lowBattery:
            RoundedRectangle(cornerRadius: 2.8, style: .continuous)
                .fill(activeColor)
                .frame(width: 8.0, height: 10.5)
                .scaleEffect(x: model.isBlinking ? 1.10 : 1.02, y: model.isBlinking ? 0.10 : 0.55)
                .rotationEffect(.degrees(8))
                .shadow(color: activeColor.opacity(0.60), radius: 3.0)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: model.isBlinking)
        case .dizzy:
            RoundedRectangle(cornerRadius: 3.0, style: .continuous)
                .stroke(activeColor, lineWidth: 2.0)
                .frame(width: 8.5, height: 8.5)
                .rotationEffect(.degrees(-model.dizzyAngle))
                .shadow(color: activeColor.opacity(0.70), radius: 3.5)
        case .awe:
            RoundedRectangle(cornerRadius: 4.0, style: .continuous)
                .fill(activeColor)
                .frame(width: 9.2, height: 12.6)
                .scaleEffect(1.16)
                .shadow(color: activeColor.opacity(0.85), radius: 4.5)
                .animation(.spring(response: 0.32, dampingFraction: 0.72), value: model.eyeState)
        case .closeXX:
            ZStack {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(activeColor)
                    .frame(width: 9.5, height: 2.2)
                    .rotationEffect(.degrees(45))
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(activeColor)
                    .frame(width: 9.5, height: 2.2)
                    .rotationEffect(.degrees(-45))
            }
            .shadow(color: activeColor.opacity(0.75), radius: 3.5)
        case .waterReminder:
            hydrationCupEye
        default:
            RoundedRectangle(cornerRadius: 3.2, style: .continuous)
                .fill(activeColor)
                .frame(width: 8.8, height: 11.6)
                .scaleEffect(x: model.isBlinking ? 1.12 : 1.0, y: model.isBlinking ? 0.1 : 1.0)
                .shadow(color: activeColor.opacity(0.65), radius: 3.5)
                .animation(.spring(response: 0.22, dampingFraction: 0.65), value: model.isBlinking)
        }
    }
}

private struct WaveWaterShape: Shape {
    var phase: CGFloat
    var fillLevel: CGFloat

    var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let waterTop = rect.height * (1.0 - fillLevel)
        let amp: CGFloat = 1.4
        path.move(to: CGPoint(x: 0, y: rect.height))
        path.addLine(to: CGPoint(x: 0, y: waterTop))
        let steps = 16
        for i in 0...steps {
            let x = rect.width * CGFloat(i) / CGFloat(steps)
            let relX = CGFloat(i) / CGFloat(steps)
            let y = waterTop + sin(relX * .pi * 2.0 + phase) * amp
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.closeSubpath()
        return path
    }
}

final class HomeTouchEyesHostView: NSView {
    private let model = HomeTouchEyeModel()
    private let hostingView: NSHostingView<HomeTouchButtonView>

    override init(frame frameRect: NSRect) {
        hostingView = NSHostingView(rootView: HomeTouchButtonView(model: model))
        super.init(frame: frameRect)
        wantsLayer = true
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func triggerTouch() { model.triggerTouch() }
    func triggerSwipe() { model.triggerSwipe() }
    func setInspectorMode(_ enabled: Bool) { model.isInspectorMode = enabled }
}

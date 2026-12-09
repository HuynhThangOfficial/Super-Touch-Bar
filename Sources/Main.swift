import Cocoa
import ServiceManagement
import ObjectiveC

// MARK: - App State & Notifications

extension Notification.Name {
    static let rgbModeChanged = Notification.Name("AppleTouchBarHub.rgbModeChanged")
    static let autoStartModeChanged = Notification.Name("AppleTouchBarHub.autoStartModeChanged")
    static let hapticModeChanged = Notification.Name("AppleTouchBarHub.hapticModeChanged")
    static let petModeChanged = Notification.Name("AppleTouchBarHub.petModeChanged")
    static let petCharacterChanged = Notification.Name("AppleTouchBarHub.petCharacterChanged")
    static let fullTouchBarModeChanged = Notification.Name("AppleTouchBarHub.fullTouchBarModeChanged")
    static let bgEffectModeChanged = Notification.Name("AppleTouchBarHub.bgEffectModeChanged")
    static let customAppNameChanged = Notification.Name("AppleTouchBarHub.customAppNameChanged")
    static let testRobotEye = Notification.Name("AppleTouchBarHub.testRobotEye")
}

// MARK: - Exclusive Visor Brand Logo

enum BrandIcon {
    /// Crisp vector template icon matching the app logo: rounded visor/Touch Bar capsule outline with two symmetric rounded-square pads inside.
    static func makeDefaultLogoIcon(size: NSSize = NSSize(width: 22, height: 19), tint: NSColor? = nil) -> NSImage {
        let img = NSImage(size: size, flipped: false) { rect in
            let sx = rect.width / 20.0
            let sy = rect.height / 18.0
            let s = min(sx, sy)
            let color = tint ?? NSColor.black
            color.setStroke()
            color.setFill()

            let outerRect = NSRect(x: 1.2 * sx, y: 3.6 * sy, width: 17.6 * sx, height: 10.8 * sy)
            let outerPath = NSBezierPath(roundedRect: outerRect, xRadius: 4.5 * s, yRadius: 4.5 * s)
            outerPath.lineWidth = 1.65 * s
            outerPath.lineCapStyle = .round
            outerPath.lineJoinStyle = .round
            outerPath.stroke()

            let leftPad = NSRect(x: 4.4 * sx, y: 6.1 * sy, width: 4.4 * sx, height: 5.8 * sy)
            NSBezierPath(roundedRect: leftPad, xRadius: 1.45 * s, yRadius: 1.45 * s).fill()

            let rightPad = NSRect(x: 11.2 * sx, y: 6.1 * sy, width: 4.4 * sx, height: 5.8 * sy)
            NSBezierPath(roundedRect: rightPad, xRadius: 1.45 * s, yRadius: 1.45 * s).fill()

            return true
        }
        img.isTemplate = (tint == nil)
        return img
    }

    static func makeHeaderAttributedTitle(_ name: String) -> NSAttributedString {
        let font = NSFont.menuFont(ofSize: 0)
        let result = NSMutableAttributedString(
            string: "\(name)  ",
            attributes: [.font: font]
        )
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        if let pencil = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Đổi tên")?.withSymbolConfiguration(cfg) {
            pencil.isTemplate = true
            let att = NSTextAttachment()
            att.image = pencil
            let sz = pencil.size
            att.bounds = NSRect(x: 0, y: -1.5, width: sz.width, height: sz.height)
            result.append(NSAttributedString(attachment: att))
        }
        return result
    }
}

enum TouchBarEffectMode: Int, CaseIterable {
    case rgb = 0
    case matrix = 1
    case systemHack = 2

    var displayName: String {
        switch self {
        case .rgb: return "Đèn nền RGB"
        case .matrix: return "Mưa Mã Ma Trận (Matrix)"
        case .systemHack: return "System Hack (Breach)"
        }
    }
}

final class HubSettings {
    static let shared = HubSettings()

    private let defaults = UserDefaults.standard
    private let rgbKey = "AppleTouchBarHub.RGBEnabled"
    private let bgEffectKey = "AppleTouchBarHub.BGEffectMode"
    private let autoStartKey = "AppleTouchBarHub.AutoStartEnabled"
    private let hapticKey = "AppleTouchBarHub.HapticEnabled"
    private let petKey = "AppleTouchBarHub.PetEnabled"
    private let petCharKey = "AppleTouchBarHub.PetCharacter"
    private let fullBarKey = "AppleTouchBarHub.FullTouchBarEnabled"
    private let notifBannerKey = "AppleTouchBarHub.NotificationBannerEnabled"
    private let smartSelKey = "AppleTouchBarHub.SmartSelectionEnabled"
    private let waterReminderKey = "AppleTouchBarHub.WaterReminderEnabled"
    private let customAppNameKey = "AppleTouchBarHub.CustomAppName"
    private let robotEyeColorHexKey = "AppleTouchBarHub.RobotEyeColorHex"

    var customAppName: String {
        get {
            let val = defaults.string(forKey: customAppNameKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return val.isEmpty ? "Super Touch Bar" : val
        }
        set {
            let trimmed = String(newValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
            defaults.set(trimmed.isEmpty ? "Super Touch Bar" : trimmed, forKey: customAppNameKey)
            NotificationCenter.default.post(name: .customAppNameChanged, object: customAppName)
        }
    }

    var robotEyeColor: NSColor {
        get {
            guard let hex = defaults.string(forKey: robotEyeColorHexKey),
                  let rgb = Int(hex.replacingOccurrences(of: "#", with: ""), radix: 16) else {
                return NSColor(calibratedRed: 0.0, green: 240.0 / 255.0, blue: 1.0, alpha: 1.0)
            }
            let r = CGFloat((rgb >> 16) & 0xFF) / 255.0
            let g = CGFloat((rgb >> 8) & 0xFF) / 255.0
            let b = CGFloat(rgb & 0xFF) / 255.0
            return NSColor(calibratedRed: r, green: g, blue: b, alpha: 1.0)
        }
        set {
            guard let c = newValue.usingColorSpace(.deviceRGB) else { return }
            let hex = String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
            defaults.set(hex, forKey: robotEyeColorHexKey)
            NotificationCenter.default.post(name: .customAppNameChanged, object: customAppName)
        }
    }

    var isNotificationBannerEnabled: Bool {
        get { defaults.bool(forKey: notifBannerKey) }
        set { defaults.set(newValue, forKey: notifBannerKey) }
    }

    var isSmartSelectionEnabled: Bool {
        get {
            if defaults.object(forKey: smartSelKey) == nil { return true }
            return defaults.bool(forKey: smartSelKey)
        }
        set { defaults.set(newValue, forKey: smartSelKey) }
    }

    var isWaterReminderEnabled: Bool {
        get {
            if defaults.object(forKey: waterReminderKey) == nil { return true }
            return defaults.bool(forKey: waterReminderKey)
        }
        set { defaults.set(newValue, forKey: waterReminderKey) }
    }

    var bgEffectMode: TouchBarEffectMode {
        get { TouchBarEffectMode(rawValue: defaults.integer(forKey: bgEffectKey)) ?? .rgb }
        set {
            defaults.set(newValue.rawValue, forKey: bgEffectKey)
            NotificationCenter.default.post(name: .bgEffectModeChanged, object: newValue)
        }
    }

    var isFullTouchBarEnabled: Bool {
        get { defaults.bool(forKey: fullBarKey) }
        set {
            defaults.set(newValue, forKey: fullBarKey)
            NotificationCenter.default.post(name: .fullTouchBarModeChanged, object: newValue)
        }
    }

    var petCharacter: String {
        get {
            let val = defaults.string(forKey: petCharKey) ?? "cinnamoroll"
            return (val == "chiikawa") ? "chiikawa" : "cinnamoroll"
        }
        set {
            defaults.set(newValue, forKey: petCharKey)
            NotificationCenter.default.post(name: .petCharacterChanged, object: newValue)
        }
    }

    var isPetEnabled: Bool {
        get {
            if defaults.object(forKey: petKey) == nil { return true }
            return defaults.bool(forKey: petKey)
        }
        set {
            defaults.set(newValue, forKey: petKey)
            NotificationCenter.default.post(name: .petModeChanged, object: newValue)
        }
    }

    var isHapticEnabled: Bool {
        get {
            if defaults.object(forKey: hapticKey) == nil { return true }
            return defaults.bool(forKey: hapticKey)
        }
        set {
            defaults.set(newValue, forKey: hapticKey)
            NotificationCenter.default.post(name: .hapticModeChanged, object: newValue)
        }
    }

    private var actuatorRef: UnsafeMutableRawPointer?

    private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias MTDeviceGetDeviceIDFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias MTActuatorCreateFn = @convention(c) (UInt64) -> UnsafeMutableRawPointer?
    private typealias MTActuatorOpenFn = @convention(c) (UnsafeMutableRawPointer) -> Int32
    private typealias MTActuatorActuateFn = @convention(c) (UnsafeMutableRawPointer, Int32, UInt32, Float, Float) -> Int32

    private var actuateFn: MTActuatorActuateFn?

    private init() {
        setupActuator()
    }

    private func setupActuator() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW),
              let listSym = dlsym(handle, "MTDeviceCreateList"),
              let idSym = dlsym(handle, "MTDeviceGetDeviceID"),
              let createSym = dlsym(handle, "MTActuatorCreateFromDeviceID"),
              let openSym = dlsym(handle, "MTActuatorOpen"),
              let actuateSym = dlsym(handle, "MTActuatorActuate") else {
            return
        }
        let listFn = unsafeBitCast(listSym, to: MTDeviceCreateListFn.self)
        let getIDFn = unsafeBitCast(idSym, to: MTDeviceGetDeviceIDFn.self)
        let createFn = unsafeBitCast(createSym, to: MTActuatorCreateFn.self)
        let openFn = unsafeBitCast(openSym, to: MTActuatorOpenFn.self)
        self.actuateFn = unsafeBitCast(actuateSym, to: MTActuatorActuateFn.self)

        guard let list = listFn()?.takeRetainedValue() else { return }
        let count = CFArrayGetCount(list)
        for i in 0..<count {
            guard let devPtr = CFArrayGetValueAtIndex(list, i) else { continue }
            var devID: UInt64 = 0
            if getIDFn(UnsafeMutableRawPointer(mutating: devPtr), &devID) == 0,
               let act = createFn(devID),
               openFn(act) == 0 {
                self.actuatorRef = act
                break
            }
        }
    }

    func triggerHaptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .levelChange) {
        guard isHapticEnabled else { return }
        if let act = actuatorRef, let fn = actuateFn {
            // Actuation ID 6 = strong tactile click (always use strong feedback)
            _ = fn(act, 6, 0, 0.0, 0.0)
            return
        }
        if Thread.isMainThread {
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        } else {
            DispatchQueue.main.async {
                NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
            }
        }
    }

    var isRGBEnabled: Bool {
        get { defaults.bool(forKey: rgbKey) }
        set {
            defaults.set(newValue, forKey: rgbKey)
            NotificationCenter.default.post(name: .rgbModeChanged, object: newValue)
        }
    }

    var isAutoStartEnabled: Bool {
        get {
            if #available(macOS 13.0, *) {
                let status = SMAppService.mainApp.status
                if status == .enabled { return true }
            }
            return FileManager.default.fileExists(atPath: launchAgentPath) || defaults.bool(forKey: autoStartKey)
        }
        set {
            defaults.set(newValue, forKey: autoStartKey)
            configureAutoStart(enabled: newValue)
            NotificationCenter.default.post(name: .autoStartModeChanged, object: newValue)
        }
    }

    private var launchAgentPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/LaunchAgents/com.supertouchbar.AppleTouchBarHub.plist"
    }

    private func configureAutoStart(enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                    removeLaunchAgentFallback()
                    return
                } else {
                    try SMAppService.mainApp.unregister()
                    removeLaunchAgentFallback()
                    return
                }
            } catch {
                // Fallback to LaunchAgent plist for ad-hoc signed / local bundles
            }
        }

        if enabled {
            installLaunchAgentFallback()
        } else {
            removeLaunchAgentFallback()
        }
    }

    private func installLaunchAgentFallback() {
        let execPath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
        let plist: [String: Any] = [
            "Label": "com.supertouchbar.AppleTouchBarHub",
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false
        ]
        let dir = (launchAgentPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        (plist as NSDictionary).write(toFile: launchAgentPath, atomically: true)
    }

    private func removeLaunchAgentFallback() {
        try? FileManager.default.removeItem(atPath: launchAgentPath)
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var touchBarController: TouchBarController?

    private var headerMenuItem: NSMenuItem?
    private var quitMenuItem: NSMenuItem?
    private var rgbMenuItem: NSMenuItem?
    private var effectSubmenu: NSMenu?
    private var hapticMenuItem: NSMenuItem?
    private var fullTouchBarMenuItem: NSMenuItem?
    private var notifBannerMenuItem: NSMenuItem?
    private var smartSelMenuItem: NSMenuItem?
    private var waterReminderMenuItem: NSMenuItem?
    private var autoStartMenuItem: NSMenuItem?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                DistributedNotificationCenter.default().post(
                    name: Notification.Name("com.supertouchbar.reopen"),
                    object: nil
                )
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)

        setupMenuBar()
        setupTouchBar()
        setupNotifications()

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.supertouchbar.reopen"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.touchBarController?.presentFullScreenTouchBar()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        touchBarController?.presentFullScreenTouchBar()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        SmartDockView.restoreSystemDockIfNeeded(sync: true)
        touchBarController?.teardown()
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: 28)
        item.isVisible = true
        if let button = item.button {
            button.image = BrandIcon.makeDefaultLogoIcon(size: NSSize(width: 22, height: 19))
            button.title = ""
            button.toolTip = HubSettings.shared.customAppName
        }

        let menu = NSMenu()
        menu.delegate = self

        let header = NSMenuItem(title: HubSettings.shared.customAppName, action: #selector(renameAppFromMenu), keyEquivalent: "")
        header.target = self
        header.image = BrandIcon.makeDefaultLogoIcon(size: NSSize(width: 19, height: 16))
        header.attributedTitle = BrandIcon.makeHeaderAttributedTitle(HubSettings.shared.customAppName)
        menu.addItem(header)
        self.headerMenuItem = header

        menu.addItem(.separator())

        let settingsSubmenu = NSMenu()

        let rgbItem = NSMenuItem(title: "Đèn nền / Hiệu ứng Touch Bar", action: #selector(toggleRGBFromMenu), keyEquivalent: "r")
        rgbItem.target = self
        settingsSubmenu.addItem(rgbItem)
        self.rgbMenuItem = rgbItem

        let effectSub = NSMenu()
        for mode in TouchBarEffectMode.allCases {
            let eItem = NSMenuItem(title: mode.displayName, action: #selector(selectEffectFromMenu(_:)), keyEquivalent: "")
            eItem.target = self
            eItem.tag = mode.rawValue
            effectSub.addItem(eItem)
        }
        self.effectSubmenu = effectSub
        let effectRoot = NSMenuItem(title: "Kiểu hiệu ứng nền", action: nil, keyEquivalent: "")
        effectRoot.submenu = effectSub
        settingsSubmenu.addItem(effectRoot)

        let fullBarItem = NSMenuItem(title: "Full Touch Bar (Ẩn X & Control Strip)", action: #selector(toggleFullTouchBarFromMenu), keyEquivalent: "")
        fullBarItem.target = self
        settingsSubmenu.addItem(fullBarItem)
        self.fullTouchBarMenuItem = fullBarItem

        let notifItem = NSMenuItem(title: "Thông báo thông minh trên Touch Bar", action: #selector(toggleNotifBannerFromMenu), keyEquivalent: "")
        notifItem.target = self
        settingsSubmenu.addItem(notifItem)
        self.notifBannerMenuItem = notifItem

        let smartSelItem = NSMenuItem(title: "Thanh công cụ bôi đen thông minh", action: #selector(toggleSmartSelFromMenu), keyEquivalent: "")
        smartSelItem.target = self
        settingsSubmenu.addItem(smartSelItem)
        self.smartSelMenuItem = smartSelItem

        let waterItem = NSMenuItem(title: "Nhắc uống nước mỗi giờ chẵn", action: #selector(toggleWaterReminderFromMenu), keyEquivalent: "")
        waterItem.target = self
        settingsSubmenu.addItem(waterItem)
        self.waterReminderMenuItem = waterItem

        settingsSubmenu.addItem(.separator())

        let hapticItem = NSMenuItem(title: "Rung phản hồi (Taptic)", action: #selector(toggleHapticFromMenu(_:)), keyEquivalent: "")
        hapticItem.target = self
        settingsSubmenu.addItem(hapticItem)
        self.hapticMenuItem = hapticItem

        let autoItem = NSMenuItem(title: "Tự khởi động cùng macOS", action: #selector(toggleAutoStartFromMenu), keyEquivalent: "")
        autoItem.target = self
        settingsSubmenu.addItem(autoItem)
        self.autoStartMenuItem = autoItem

        let settingsRoot = NSMenuItem(title: "Cài đặt hệ thống", action: nil, keyEquivalent: "")
        settingsRoot.submenu = settingsSubmenu
        menu.addItem(settingsRoot)

        let guideItem = NSMenuItem(title: "Quick Guide", action: #selector(openQuickGuide), keyEquivalent: "g")
        guideItem.target = self
        menu.addItem(guideItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Thoát \(HubSettings.shared.customAppName)", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        self.quitMenuItem = quitItem

        item.menu = menu
        self.statusItem = item
        syncMenuStates()
    }

    func menuWillOpen(_ menu: NSMenu) {
        syncMenuStates()
    }

    private func syncMenuStates() {
        let name = HubSettings.shared.customAppName
        let headerIcon = BrandIcon.makeDefaultLogoIcon(size: NSSize(width: 19, height: 16))
        headerMenuItem?.image = headerIcon
        headerMenuItem?.attributedTitle = BrandIcon.makeHeaderAttributedTitle(name)

        if let item = statusItem, let button = item.button {
            item.length = 28
            button.image = BrandIcon.makeDefaultLogoIcon(size: NSSize(width: 22, height: 19))
            button.title = ""
            button.toolTip = name
        }
        quitMenuItem?.title = "Thoát \(name)"

        rgbMenuItem?.state = HubSettings.shared.isRGBEnabled ? .on : .off
        if let effectSub = effectSubmenu {
            for eItem in effectSub.items {
                eItem.state = (eItem.tag == HubSettings.shared.bgEffectMode.rawValue) ? .on : .off
            }
        }
        fullTouchBarMenuItem?.state = HubSettings.shared.isFullTouchBarEnabled ? .on : .off
        notifBannerMenuItem?.state = HubSettings.shared.isNotificationBannerEnabled ? .on : .off
        smartSelMenuItem?.state = HubSettings.shared.isSmartSelectionEnabled ? .on : .off
        waterReminderMenuItem?.state = HubSettings.shared.isWaterReminderEnabled ? .on : .off
        hapticMenuItem?.state = HubSettings.shared.isHapticEnabled ? .on : .off
        autoStartMenuItem?.state = HubSettings.shared.isAutoStartEnabled ? .on : .off
    }

    private func setupTouchBar() {
        let controller = TouchBarController()
        self.touchBarController = controller
        controller.presentFullScreenTouchBar()
    }

    private func setupNotifications() {
        NotificationCenter.default.addObserver(self, selector: #selector(handleRGBChanged), name: .rgbModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleAutoStartChanged), name: .autoStartModeChanged, object: nil)
    }

    @objc private func toggleFullTouchBarFromMenu() {
        HubSettings.shared.isFullTouchBarEnabled.toggle()
        syncMenuStates()
    }

    @objc private func toggleNotifBannerFromMenu() {
        HubSettings.shared.isNotificationBannerEnabled.toggle()
        syncMenuStates()
    }

    @objc private func toggleSmartSelFromMenu() {
        HubSettings.shared.isSmartSelectionEnabled.toggle()
        syncMenuStates()
    }

    @objc private func toggleWaterReminderFromMenu() {
        HubSettings.shared.isWaterReminderEnabled.toggle()
        syncMenuStates()
    }

    @objc private func openQuickGuide() {
        QuickGuideWindowController.shared.show()
    }

    @objc private func toggleHapticFromMenu(_ sender: NSMenuItem) {
        HubSettings.shared.isHapticEnabled.toggle()
        sender.state = HubSettings.shared.isHapticEnabled ? .on : .off
    }

    @objc private func toggleRGBFromMenu() {
        HubSettings.shared.isRGBEnabled.toggle()
    }

    @objc private func selectEffectFromMenu(_ sender: NSMenuItem) {
        if let mode = TouchBarEffectMode(rawValue: sender.tag) {
            HubSettings.shared.isRGBEnabled = true
            HubSettings.shared.bgEffectMode = mode
            if let menu = sender.menu {
                for item in menu.items {
                    item.state = (item.tag == mode.rawValue) ? .on : .off
                }
            }
        }
    }

    @objc private func toggleAutoStartFromMenu() {
        HubSettings.shared.isAutoStartEnabled.toggle()
    }

    @objc private func handleRGBChanged() {
        rgbMenuItem?.state = HubSettings.shared.isRGBEnabled ? .on : .off
    }

    @objc private func handleAutoStartChanged() {
        autoStartMenuItem?.state = HubSettings.shared.isAutoStartEnabled ? .on : .off
    }

    @objc private func renameAppFromMenu() {
        let prevApp = NSWorkspace.shared.frontmostApplication

        let alert = NSAlert()
        alert.messageText = "Tùy chỉnh tên & màu sắc"
        alert.informativeText = "Tên hiển thị và màu đôi mắt Robot trên nút Home Touch."
        alert.addButton(withTitle: "Lưu")
        alert.addButton(withTitle: "Hủy")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 290, height: 116))

        let nameLabel = NSTextField(labelWithString: "Tên hiển thị:")
        nameLabel.frame = NSRect(x: 0, y: 94, width: 290, height: 18)
        container.addSubview(nameLabel)

        let saveBtn = alert.buttons.first
        let input = NSTextField(frame: NSRect(x: 0, y: 68, width: 290, height: 24))
        input.stringValue = HubSettings.shared.customAppName
        input.placeholderString = "Super Touch Bar"
        saveBtn?.isEnabled = (input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).count <= 50)
        let checkTimer = Timer(timeInterval: 0.12, repeats: true) { _ in
            let editorText = (alert.window.fieldEditor(false, for: input) as? NSTextView)?.string ?? input.stringValue
            saveBtn?.isEnabled = (editorText.trimmingCharacters(in: .whitespacesAndNewlines).count <= 50)
        }
        RunLoop.main.add(checkTimer, forMode: .modalPanel)
        container.addSubview(input)

        let colorLabel = NSTextField(labelWithString: "Màu mắt Robot:")
        colorLabel.frame = NSRect(x: 0, y: 38, width: 110, height: 18)
        container.addSubview(colorLabel)

        let colorWell = NSColorWell(frame: NSRect(x: 116, y: 34, width: 52, height: 26))
        colorWell.color = HubSettings.shared.robotEyeColor
        container.addSubview(colorWell)

        let staticCheck = NSButton(checkboxWithTitle: "Chế độ tĩnh (Tắt chuyển động & biểu cảm Robot)", target: nil, action: nil)
        staticCheck.frame = NSRect(x: 0, y: 6, width: 290, height: 20)
        staticCheck.state = UserDefaults.standard.bool(forKey: "robotStaticMode") ? .on : .off
        container.addSubview(staticCheck)

        alert.accessoryView = container
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = input
        let resp = alert.runModal()

        if resp == .alertFirstButtonReturn {
            UserDefaults.standard.set(staticCheck.state == .on, forKey: "robotStaticMode")
            HubSettings.shared.customAppName = input.stringValue
            HubSettings.shared.robotEyeColor = colorWell.color
            NotificationCenter.default.post(name: .customAppNameChanged, object: nil)
            syncMenuStates()
        }

        if let prevApp = prevApp, prevApp.bundleIdentifier != Bundle.main.bundleIdentifier {
            prevApp.activate(options: [])
        }
        touchBarController?.presentFullScreenTouchBar()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.touchBarController?.presentFullScreenTouchBar()
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

// MARK: - Main Entry Point

@main
struct AppleTouchBarHubMain {
    private static var strongDelegate: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        strongDelegate = delegate
        app.delegate = delegate
        app.run()
    }
}

import Cocoa
import QuartzCore
import ScreenCaptureKit

// MARK: - Live Pixel Magnifier Mini-App (Kính lúp soi điểm ảnh 6x quanh con trỏ chuột)

final class MagnifierView: NSView {
    private let zoomLayer = CALayer()
    private let crosshairV = CALayer()
    private let crosshairH = CALayer()
    private let copyHexBtn = NSButton(title: "🔍 #000000 📋", target: nil, action: nil)
    private var currentHex = "#000000"
    private var copiedUntil: CFTimeInterval = 0

    private var timer: Timer?
    private var isActive = false
    private var isCapturing = false
    private var cachedDisplay: SCDisplay?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.06, alpha: 1.0).cgColor

        zoomLayer.contentsGravity = .resizeAspectFill
        zoomLayer.magnificationFilter = .nearest
        zoomLayer.minificationFilter = .nearest
        zoomLayer.masksToBounds = true
        layer?.addSublayer(zoomLayer)

        crosshairV.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.25, blue: 0.35, alpha: 0.75).cgColor
        crosshairH.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.25, blue: 0.35, alpha: 0.75).cgColor
        layer?.addSublayer(crosshairV)
        layer?.addSublayer(crosshairH)

        copyHexBtn.isBordered = false
        copyHexBtn.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
        copyHexBtn.contentTintColor = .white
        copyHexBtn.wantsLayer = true
        copyHexBtn.layer?.backgroundColor = NSColor(calibratedWhite: 0.0, alpha: 0.68).cgColor
        copyHexBtn.layer?.cornerRadius = 5
        copyHexBtn.target = self
        copyHexBtn.action = #selector(copyHexTapped)
        copyHexBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(copyHexBtn)

        NSLayoutConstraint.activate([
            copyHexBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            copyHexBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
            copyHexBtn.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        zoomLayer.frame = bounds
        crosshairV.frame = CGRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height)
        crosshairH.frame = CGRect(x: 0, y: bounds.midY - 0.5, width: bounds.width, height: 1)
        CATransaction.commit()
    }

    func startActive() {
        isActive = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            self?.step()
        }
        step()
    }

    func stopActive() {
        isActive = false
        timer?.invalidate()
        timer = nil
    }

    private func step() {
        guard isActive, !isCapturing, let screen = NSScreen.main else { return }
        isCapturing = true

        let mouse = NSEvent.mouseLocation
        let screenH = screen.frame.height
        // Convert AppKit bottom-left coordinates to ScreenCaptureKit top-left coordinates
        let scX = mouse.x - screen.frame.origin.x
        let scY = screenH - (mouse.y - screen.frame.origin.y)

        let captureBlock: (SCDisplay) -> Void = { [weak self] display in
            guard let self = self else { return }
            let sampleW: CGFloat = 480
            let sampleH: CGFloat = 26
            let srcX = max(0, min(CGFloat(display.width) - sampleW, scX - sampleW * 0.5))
            let srcY = max(0, min(CGFloat(display.height) - sampleH, scY - sampleH * 0.5))

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.sourceRect = CGRect(x: srcX, y: srcY, width: sampleW, height: sampleH)
            cfg.width = Int(sampleW * 2)
            cfg.height = Int(sampleH * 2)
            cfg.showsCursor = false

            SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) { [weak self] img, _ in
                defer { self?.isCapturing = false }
                guard let self = self, let cgImg = img else { return }
                let hex = self.centerPixelHex(cgImg)
                DispatchQueue.main.async {
                    guard self.isActive else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self.zoomLayer.contents = cgImg
                    CATransaction.commit()
                    if !hex.isEmpty {
                        self.currentHex = hex
                    }
                    if CACurrentMediaTime() < self.copiedUntil {
                        self.copyHexBtn.title = " ✓ Đã copy \(self.currentHex) "
                    } else {
                        self.copyHexBtn.title = " \(self.currentHex) 📋 "
                    }
                }
            }
        }

        if let d = cachedDisplay {
            captureBlock(d)
        } else {
            SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { [weak self] content, _ in
                guard let self = self, let d = content?.displays.first else {
                    self?.isCapturing = false
                    return
                }
                self.cachedDisplay = d
                captureBlock(d)
            }
        }
    }

    @objc private func copyHexTapped() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(currentHex, forType: .string)
        HubSettings.shared.triggerHaptic(.alignment)
        copiedUntil = CACurrentMediaTime() + 0.9
        copyHexBtn.title = " ✓ Đã copy \(currentHex) "
    }

    private func centerPixelHex(_ image: CGImage) -> String {
        let rep = NSBitmapImageRep(cgImage: image)
        let cx = rep.pixelsWide / 2
        let cy = rep.pixelsHigh / 2
        guard let c = rep.colorAt(x: cx, y: cy)?.usingColorSpace(.sRGB) else { return "" }
        let r = Int(round(c.redComponent * 255))
        let g = Int(round(c.greenComponent * 255))
        let b = Int(round(c.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

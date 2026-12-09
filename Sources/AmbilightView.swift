import Cocoa
import QuartzCore
import ScreenCaptureKit

// MARK: - Ambilight Mini-App (Phản chiếu ánh sáng mép dưới màn hình MacBook)

final class AmbilightView: NSView {
    var onTap: (() -> Void)?
    private let gradientLayer = CAGradientLayer()
    private let crispLayer = CALayer()
    private let edgeVignetteLayer = CAGradientLayer()
    private var isBlurEnabled = true
    private var timer: Timer?
    private var isActive = false
    private var isCapturing = false
    private var cachedDisplay: SCDisplay?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 0
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.05, alpha: 1.0).cgColor

        gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        gradientLayer.colors = [
            NSColor(calibratedRed: 0.12, green: 0.22, blue: 0.48, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.32, green: 0.16, blue: 0.46, alpha: 1).cgColor
        ]
        layer?.addSublayer(gradientLayer)

        crispLayer.contentsGravity = .resize
        // Inset horizontally (x: 0.11, width: 0.78) so screen objects align vertically with the physical Touch Bar
        crispLayer.contentsRect = CGRect(x: 0.085, y: 0.053, width: 0.83, height: 0.06)
        crispLayer.masksToBounds = true
        crispLayer.isHidden = true
        layer?.addSublayer(crispLayer)

        edgeVignetteLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        edgeVignetteLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        edgeVignetteLayer.colors = [
            NSColor(calibratedWhite: 0.0, alpha: 0.45).cgColor,
            NSColor(calibratedWhite: 0.0, alpha: 0.0).cgColor,
            NSColor(calibratedWhite: 0.0, alpha: 0.0).cgColor,
            NSColor(calibratedWhite: 0.0, alpha: 0.45).cgColor
        ]
        edgeVignetteLayer.locations = [0.0, 0.035, 0.965, 1.0]
        edgeVignetteLayer.isHidden = false
        layer?.addSublayer(edgeVignetteLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        crispLayer.frame = bounds
        edgeVignetteLayer.frame = bounds
        CATransaction.commit()
    }

    func startActive() {
        guard !isActive else { return }
        isActive = true
        allowedTouchTypes = [.direct]
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12.0, repeats: true) { [weak self] _ in
            self?.step()
        }
        step()
    }

    func stopActive() {
        guard isActive else { return }
        isActive = false
        timer?.invalidate()
        timer = nil
    }

    override func touchesBegan(with event: NSEvent) {
        onTap?()
    }

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }

    @discardableResult
    func toggleBlurMode() -> Bool {
        isBlurEnabled.toggle()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.isHidden = !isBlurEnabled
        crispLayer.isHidden = isBlurEnabled
        CATransaction.commit()
        step()
        return isBlurEnabled
    }

    private func step() {
        guard isActive, !isCapturing else { return }
        isCapturing = true
        let blurMode = isBlurEnabled

        let captureBlock: (SCDisplay) -> Void = { [weak self] display in
            guard let self = self else { return }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            if blurMode {
                cfg.width = 64
                cfg.height = max(32, (64 * display.height) / max(1, display.width))
            } else {
                // Match exact native display aspect ratio so SCStreamConfiguration never adds black pillarbox bars
                cfg.width = max(640, display.width / 2)
                cfg.height = max(400, display.height / 2)
            }
            cfg.showsCursor = false

            SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) { [weak self] img, _ in
                defer { self?.isCapturing = false }
                guard let self = self, let cgImg = img else { return }
                if blurMode {
                    let colors = self.sampleBottomEdgeColors(cgImg, count: 10)
                    DispatchQueue.main.async {
                        guard self.isActive else { return }
                        CATransaction.begin()
                        CATransaction.setAnimationDuration(0.14)
                        self.gradientLayer.colors = colors
                        CATransaction.commit()
                    }
                } else {
                    DispatchQueue.main.async {
                        guard self.isActive else { return }
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.crispLayer.contents = cgImg
                        CATransaction.commit()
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

    private func sampleBottomEdgeColors(_ image: CGImage, count: Int) -> [CGColor] {
        let rep = NSBitmapImageRep(cgImage: image)
        let w = rep.pixelsWide
        let h = rep.pixelsHigh
        guard w >= count, h > 2 else { return [NSColor.black.cgColor, NSColor.black.cgColor] }
        let sampleY = max(0, h - 4)
        var out: [CGColor] = []
        for i in 0..<count {
            let sx = min(w - 1, (i * w) / count + (w / (count * 2)))
            if let c = rep.colorAt(x: sx, y: sampleY) {
                out.append(c.cgColor)
            }
        }
        return out.count >= 2 ? out : [NSColor.black.cgColor, NSColor.black.cgColor]
    }
}

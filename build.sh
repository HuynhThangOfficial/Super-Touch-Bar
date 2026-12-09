#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Super Touch Bar"
EXEC_NAME="SuperTouchBar"
APP_BUNDLE="$PROJECT_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
SDK_PATH="$(xcrun --show-sdk-path)"

echo "🔨 Building ${APP_NAME}.app..."
rm -rf "$PROJECT_DIR/AppleTouchBarHub.app"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

swiftc \
  -swift-version 5 \
  -O \
  -sdk "$SDK_PATH" \
  -framework Cocoa \
  -framework AppKit \
  -framework AVFoundation \
  -framework WebKit \
  -framework ServiceManagement \
  -framework QuartzCore \
  -framework ScreenCaptureKit \
  -framework CoreAudio \
  -framework Accelerate \
  -framework IOKit \
  -framework SwiftUI \
  -framework Speech \
  -framework PDFKit \
  -framework Vision \
  "$PROJECT_DIR/Sources/Main.swift" \
  "$PROJECT_DIR/Sources/HomeTouchButtonView.swift" \
  "$PROJECT_DIR/Sources/EbookReaderView.swift" \
  "$PROJECT_DIR/Sources/GesturePadView.swift" \
  "$PROJECT_DIR/Sources/RulerView.swift" \
  "$PROJECT_DIR/Sources/FileShelfWindow.swift" \
  "$PROJECT_DIR/Sources/VoiceDictationHelper.swift" \
  "$PROJECT_DIR/Sources/TouchBarController.swift" \
  "$PROJECT_DIR/Sources/NotesView.swift" \
  "$PROJECT_DIR/Sources/DinoGameView.swift" \
  "$PROJECT_DIR/Sources/PianoView.swift" \
  "$PROJECT_DIR/Sources/PiPVideoView.swift" \
  "$PROJECT_DIR/Sources/TimerView.swift" \
  "$PROJECT_DIR/Sources/WhacAMoleView.swift" \
  "$PROJECT_DIR/Sources/TouchBarEffectsView.swift" \
  "$PROJECT_DIR/Sources/AmbilightView.swift" \
  "$PROJECT_DIR/Sources/MagnifierView.swift" \
  "$PROJECT_DIR/Sources/SmartSelectionBarView.swift" \
  "$PROJECT_DIR/Sources/MediaRemoteAdapterClient.swift" \
  "$PROJECT_DIR/Sources/QuickGuideWindow.swift" \
  -o "$MACOS_DIR/$EXEC_NAME"

if [ -d "$PROJECT_DIR/Resources/MediaRemoteAdapter.framework" ]; then
  rm -rf "$RESOURCES_DIR/MediaRemoteAdapter.framework"
  cp -R "$PROJECT_DIR/Resources/MediaRemoteAdapter.framework" "$RESOURCES_DIR/MediaRemoteAdapter.framework"
fi

if [ -f "$PROJECT_DIR/Resources/mediaremote-adapter.pl" ]; then
  cp "$PROJECT_DIR/Resources/mediaremote-adapter.pl" "$RESOURCES_DIR/mediaremote-adapter.pl"
  chmod +x "$RESOURCES_DIR/mediaremote-adapter.pl"
fi

echo "🎨 Generating Liquid Glass AppIcon.icns (1024x1024)..."
ICONSET_DIR="$PROJECT_DIR/Resources/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift -e '
import Cocoa
import CoreGraphics

let outDir = CommandLine.arguments[1]
let size: CGFloat = 1024

func renderIcon() -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size),
        pixelsHigh: Int(size),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { fatalError("No CGContext") }
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let inset: CGFloat = 44
    let iconRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let squircle = NSBezierPath(roundedRect: iconRect, xRadius: 215, yRadius: 215)

    // 1. Dark Graphite macOS squircle background (matching uploaded logo)
    ctx.saveGState()
    squircle.addClip()
    let bgColors = [
        NSColor(calibratedRed: 0.19, green: 0.20, blue: 0.22, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.145, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.06, green: 0.065, blue: 0.075, alpha: 1.0).cgColor
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0.0, 0.52, 1.0])!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: size/2, y: size - inset), end: CGPoint(x: size/2, y: inset), options: [])

    // Soft ambient cyan glow behind the center visor
    let ambientColors = [
        NSColor(calibratedRed: 0.25, green: 0.85, blue: 1.0, alpha: 0.24).cgColor,
        NSColor(calibratedRed: 0.15, green: 0.72, blue: 0.95, alpha: 0.08).cgColor,
        NSColor(calibratedRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.0).cgColor
    ] as CFArray
    let ambientGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: ambientColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawRadialGradient(ambientGrad, startCenter: CGPoint(x: 512, y: 512), startRadius: 30, endCenter: CGPoint(x: 512, y: 512), endRadius: 360, options: [])

    // 2. Outer glowing ice-cyan rounded visor capsule
    let visorRect = CGRect(x: 196, y: 362, width: 632, height: 300)
    let visorPath = NSBezierPath(roundedRect: visorRect, xRadius: 128, yRadius: 128)

    // Subtle dark recessed interior
    NSColor(calibratedRed: 0.07, green: 0.11, blue: 0.14, alpha: 0.88).setFill()
    visorPath.fill()

    // Cyan neon outline with outer glow
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 34, color: NSColor(calibratedRed: 0.25, green: 0.88, blue: 1.0, alpha: 0.85).cgColor)
    NSColor(calibratedRed: 0.55, green: 0.93, blue: 1.0, alpha: 1.0).setStroke()
    visorPath.lineWidth = 24
    visorPath.stroke()
    ctx.restoreGState()

    // Crisp bright inner core stroke
    NSColor(calibratedRed: 0.78, green: 0.97, blue: 1.0, alpha: 0.95).setStroke()
    visorPath.lineWidth = 10
    visorPath.stroke()

    // 3. Two symmetric glowing cyan rounded-square pads inside
    for padX in [298.0, 566.0] {
        let padRect = CGRect(x: padX, y: 432, width: 160, height: 160)
        let padPath = NSBezierPath(roundedRect: padRect, xRadius: 48, yRadius: 48)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 30, color: NSColor(calibratedRed: 0.25, green: 0.88, blue: 1.0, alpha: 0.80).cgColor)
        padPath.addClip()
        let padColors = [
            NSColor(calibratedRed: 0.72, green: 0.96, blue: 1.0, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.36, green: 0.87, blue: 1.0, alpha: 1.0).cgColor
        ] as CFArray
        let padGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: padColors, locations: [0.0, 1.0])!
        ctx.drawLinearGradient(padGrad, start: CGPoint(x: padRect.midX, y: padRect.maxY), end: CGPoint(x: padRect.midX, y: padRect.minY), options: [])
        ctx.restoreGState()
    }

    ctx.restoreGState()

    // 4. Subtle metallic squircle border rim
    NSColor(calibratedWhite: 1.0, alpha: 0.22).setStroke()
    squircle.lineWidth = 4.0
    squircle.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let master = renderIcon()
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

let masterImg = NSImage(size: NSSize(width: size, height: size))
masterImg.addRepresentation(master)

for (name, px) in sizes {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    masterImg.draw(in: NSRect(x: 0, y: 0, width: px, height: px), from: .zero, operation: .copy, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
' "$ICONSET_DIR"

iconutil -c icns "$ICONSET_DIR" -o "$PROJECT_DIR/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

if [ -f "$PROJECT_DIR/Resources/AppIcon.icns" ]; then
  cp "$PROJECT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>vi</string>
    <key>CFBundleExecutable</key>
    <string>SuperTouchBar</string>
    <key>CFBundleIdentifier</key>
    <string>com.supertouchbar.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Super Touch Bar</string>
    <key>CFBundleDisplayName</key>
    <string>Super Touch Bar</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>AppleTouchBarHub cần quyền Automation để lưu ghi chú vào Apple Notes, lấy phụ đề/YouTube trên Safari và đồng bộ lời bài hát từ Spotify/Apple Music.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Super Touch Bar cần quyền Nhận diện giọng nói để chuyển lời nói thành văn bản trực tiếp từ Touch Bar.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Super Touch Bar cần quyền Micro để thu âm giọng nói cho tính năng Dictate trên Touch Bar.</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

SIGN_ID="Apple Development: thanghuynhofficial@gmail.com (5362926TP8)"
if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "$SIGN_ID"; then
  SIGN_ID="-"
fi
codesign --force --deep --sign "$SIGN_ID" "$APP_BUNDLE" >/dev/null 2>&1 || true
if [ -d "/Applications/Super Touch Bar.app" ]; then
  rm -rf "/Applications/Super Touch Bar.app"
  cp -R "$APP_BUNDLE" "/Applications/Super Touch Bar.app"
  codesign --force --deep --sign "$SIGN_ID" "/Applications/Super Touch Bar.app" >/dev/null 2>&1 || true
fi

echo "✅ Built successfully: $APP_BUNDLE"

import Cocoa
import SwiftUI

final class QuickGuideWindowController: NSObject, NSWindowDelegate {
    static let shared = QuickGuideWindowController()
    private var window: NSWindow?

    func show() {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 580),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Super Touch Bar — Quick Guide"
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = NSHostingView(rootView: QuickGuideRootView())
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = win
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.window?.contentView = nil
            self?.window = nil
            DistributedNotificationCenter.default().post(
                name: Notification.Name("com.supertouchbar.reopen"),
                object: nil
            )
        }
    }
}

private enum MiniDiagramKind {
    case homeTouch
    case touchLock
    case reorderApps
    case quickSettings
    case gesturePad
    case fileShelf
    case notes
    case pipMedia
    case fnKeys
    case ebook
    case ambilightMagnifier
    case rulerClock
    case games
    case permissions
}

private struct GuideItem: Identifiable {
    let id = UUID()
    let diagram: MiniDiagramKind
    let accent: Color
    let title: String
    let subtitle: String
    let details: String
    let gestureBadge: String
}

private struct GuideSection: Identifiable {
    let id = UUID()
    let title: String
    let items: [GuideItem]
}

// MARK: - 110x48 OLED Touch Bar Mini-Diagrams

private struct TouchBarMiniDiagram: View {
    let kind: MiniDiagramKind
    let accent: Color

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            diagramContent
                .padding(.horizontal, 6)
        }
        .frame(width: 110, height: 48)
    }

    @ViewBuilder
    private var diagramContent: some View {
        switch kind {
        case .homeTouch:
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 24, height: 22)
                    .overlay(Image(systemName: "eyes").font(.system(size: 10)).foregroundColor(.cyan))
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white.opacity(0.7))
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 50, height: 22)
                    .overlay(
                        HStack(spacing: 4) {
                            Image(systemName: "app.fill").font(.system(size: 9)).foregroundColor(.blue)
                            Image(systemName: "safari.fill").font(.system(size: 9)).foregroundColor(.cyan)
                            Image(systemName: "folder.fill").font(.system(size: 9)).foregroundColor(.yellow)
                        }
                    )
            }
        case .touchLock:
            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill").font(.system(size: 10)).foregroundColor(.orange)
                    Text("2× Tap").font(.system(size: 8, weight: .bold)).foregroundColor(.white.opacity(0.85))
                }
                HStack(spacing: 5) {
                    Circle().fill(Color.white.opacity(0.7)).frame(width: 5, height: 5)
                    Circle().fill(Color.white.opacity(0.7)).frame(width: 5, height: 5)
                    Circle().fill(Color.white.opacity(0.7)).frame(width: 5, height: 5)
                    Text("3×").font(.system(size: 8, weight: .semibold)).foregroundColor(.secondary)
                }
            }
        case .reorderApps:
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.purple.opacity(0.35))
                    .frame(width: 20, height: 20)
                    .overlay(Image(systemName: "hand.draw").font(.system(size: 9)).foregroundColor(.white))
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.purple)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 20, height: 20)
                    .overlay(Image(systemName: "folder.fill").font(.system(size: 9)).foregroundColor(.yellow))
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 20, height: 20)
                    .overlay(Image(systemName: "pianokeys").font(.system(size: 9)).foregroundColor(.white.opacity(0.8)))
            }
        case .quickSettings:
            HStack(spacing: 4) {
                ForEach(["rainbow", "power", "hand.tap", "bell.fill"], id: \.self) { sym in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(0.15))
                        .frame(width: 20, height: 22)
                        .overlay(Image(systemName: sym).font(.system(size: 9)).foregroundColor(.white))
                }
            }
        case .gesturePad:
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.mint.opacity(0.25))
                    .frame(width: 28, height: 22)
                    .overlay(Image(systemName: "arrow.left.and.right").font(.system(size: 9)).foregroundColor(.mint))
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 20, height: 22)
                    .overlay(Text("2x").font(.system(size: 9, weight: .bold)).foregroundColor(.white))
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 20, height: 22)
                    .overlay(Image(systemName: "pin.fill").font(.system(size: 9)).foregroundColor(.yellow))
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 20, height: 22)
                    .overlay(Image(systemName: "text.viewfinder").font(.system(size: 9)).foregroundColor(.cyan))
            }
        case .fileShelf:
            HStack(spacing: 4) {
                Image(systemName: "cursorarrow.click.2")
                    .font(.system(size: 11))
                    .foregroundColor(.indigo)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white.opacity(0.6))
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.15))
                    .frame(width: 44, height: 22)
                    .overlay(
                        HStack(spacing: 3) {
                            Image(systemName: "doc.fill").font(.system(size: 9)).foregroundColor(.white)
                            Text("pdf").font(.system(size: 8, weight: .semibold)).foregroundColor(.white)
                        }
                    )
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 9))
                    .foregroundColor(.cyan)
            }
        case .notes:
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.red.opacity(0.45))
                    .frame(width: 20, height: 20)
                    .overlay(Image(systemName: "mic.fill").font(.system(size: 9)).foregroundColor(.white))
                Text("Ghi chú|")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white)
                Spacer()
                Text("✓")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.green)
            }
        case .pipMedia:
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.pink.opacity(0.35))
                    .frame(width: 28, height: 22)
                    .overlay(Image(systemName: "play.fill").font(.system(size: 9)).foregroundColor(.white))
                HStack(spacing: 2) {
                    ForEach([6, 12, 18, 10, 16, 8, 14, 7], id: \.self) { h in
                        Capsule()
                            .fill(LinearGradient(colors: [.purple, .pink, .cyan], startPoint: .bottom, endPoint: .top))
                            .frame(width: 3, height: CGFloat(h))
                    }
                }
            }
        case .fnKeys:
            HStack(spacing: 3) {
                Text("▸").font(.system(size: 9, weight: .bold)).foregroundColor(.white.opacity(0.7))
                ForEach(["F1", "F2", "F3", "F4"], id: \.self) { f in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 19, height: 20)
                        .overlay(Text(f).font(.system(size: 8, weight: .bold)).foregroundColor(.white))
                }
            }
        case .ebook:
            HStack(spacing: 4) {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 9)).foregroundColor(.orange)
                Text("‹ Chapter 1 ›")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(Color(red: 0.96, green: 0.90, blue: 0.78))
            }
        case .ambilightMagnifier:
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [.blue, .purple, .pink], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 44, height: 22)
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(0.15))
                        .frame(width: 44, height: 22)
                    HStack(spacing: 3) {
                        Image(systemName: "plus.magnifyingglass").font(.system(size: 9)).foregroundColor(.teal)
                        Text("#FF").font(.system(size: 8, weight: .bold)).foregroundColor(.white)
                    }
                }
            }
        case .rulerClock:
            VStack(spacing: 3) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(0..<10, id: \.self) { i in
                        Rectangle()
                            .fill(Color.white.opacity(i % 5 == 0 ? 0.95 : 0.5))
                            .frame(width: 1.5, height: i % 5 == 0 ? 12 : 6)
                    }
                    Text("cm").font(.system(size: 7, weight: .bold)).foregroundColor(.cyan)
                    Spacer()
                    Image(systemName: "timer").font(.system(size: 9)).foregroundColor(.green)
                }
                Rectangle().fill(Color.white.opacity(0.4)).frame(height: 1)
            }
        case .games:
            HStack(spacing: 6) {
                Image(systemName: "pianokeys").font(.system(size: 12)).foregroundColor(.white)
                Image(systemName: "hare.fill").font(.system(size: 12)).foregroundColor(.green)
                HStack(spacing: 2) {
                    Text("🏆").font(.system(size: 9))
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .bold)).foregroundColor(.yellow)
                }
            }
        case .permissions:
            HStack(spacing: 8) {
                Image(systemName: "figure.walk.circle.fill").font(.system(size: 14)).foregroundColor(.blue)
                Image(systemName: "record.circle.fill").font(.system(size: 14)).foregroundColor(.red)
                Text("0% CPU").font(.system(size: 9, weight: .bold)).foregroundColor(.green)
            }
        }
    }
}

private struct QuickGuideRootView: View {
    @State private var expandedID: UUID? = nil

    private let sections: [GuideSection] = [
        GuideSection(
            title: "Section 1 — Core Navigation & Global Gestures",
            items: [
                GuideItem(
                    diagram: .homeTouch,
                    accent: .cyan,
                    title: "Home Touch & Smart Dock",
                    subtitle: "Main anchor on the far left of the Touch Bar.",
                    details: """
                    • Single Tap Home Touch → Returns to the Mini-App Picker, or toggles between Mini-App Picker and Smart Dock.
                    • Swipe Across Home Touch → Quickly switches between Smart Dock and Mini-App Picker.
                    • Smart Dock Horizontal Scroll → Elastic two-ended scroll over running apps & Finder.
                    • Tap ▸ Drawer (left of Smart Dock) → Reveals the Left/Right arrow navigation button to switch apps via keyboard arrows.
                    • Tap App Icon in Smart Dock → Activates and brings that application to the front.
                    """,
                    gestureBadge: "Tap / Swipe"
                ),
                GuideItem(
                    diagram: .touchLock,
                    accent: .orange,
                    title: "Touch Lock",
                    subtitle: "Disable accidental Touch Bar presses instantly.",
                    details: """
                    • Double-Tap Home Touch → Locks the Touch Bar and hides all controls cleanly.
                    • Tap Anywhere 3 Times Consecutively → Unlocks the Touch Bar (3 dots show progress) and restores all buttons.
                    """,
                    gestureBadge: "Double-Tap"
                ),
                GuideItem(
                    diagram: .quickSettings,
                    accent: .blue,
                    title: "Quick Settings",
                    subtitle: "Instant visual, hardware & feature toggles.",
                    details: """
                    • Long-Press Home Touch (0.5s) → Opens or closes the Quick Settings bar.
                    • Rainbow / Grid / Terminal → Cycles background effect (RGB / Matrix / System Hack) and toggles it on/off.
                    • Power → Enables/disables Auto-Start at macOS login.
                    • Hand Tap → Toggles Taptic Engine haptic feedback.
                    • Full Touch Bar → Expands edge-to-edge (hides system X & Control Strip).
                    • Bell → Toggles Smart Notification banners on the Touch Bar.
                    • Text Cursor → Toggles Smart Selection bar (W/C counter, Dictionary, Search, Aa case toggle, Notes).
                    • X Circle → Quits Super Touch Bar.
                    """,
                    gestureBadge: "Long-Press"
                ),
                GuideItem(
                    diagram: .reorderApps,
                    accent: .purple,
                    title: "Pinned Apps ↔ More Reordering",
                    subtitle: "Customize order and promote/demote any mini-app.",
                    details: """
                    • Long-Press Any Mini-App Icon (0.45s) + Drag → Smoothly reorders icons horizontally across any number of slots.
                    • Tap More 📁 → Expands or collapses secondary mini-apps (Piano, Dino Run, Whack-a-Mole).
                    • Drag Priority App Past More 📁 → Moves it into the More folder.
                    • Expand More 📁 → Hold & Drag App Left of More 📁 → Promotes it onto the Priority bar.
                    • Order is persisted permanently in UserDefaults.
                    """,
                    gestureBadge: "Hold & Drag"
                )
            ]
        ),
        GuideSection(
            title: "Section 2 — Priority Productivity Mini-Apps",
            items: [
                GuideItem(
                    diagram: .gesturePad,
                    accent: .mint,
                    title: "Gesture Pad",
                    subtitle: "Cursor joysticks, Auto-Scroll, Pin Screenshot, Screen OCR & Window Snap.",
                    details: """
                    • Touch & Drag X / Y Joysticks → Moves macOS mouse cursor horizontally or vertically (scroll view yields to joystick touches).
                    • Swipe Outside Joysticks → Scrolls horizontally across all Gesture Pad action buttons.
                    • Tap Auto-Scroll (circle icon) → Cycles 1x → 2x → 3x → Off; automatically stops if you scroll manually or press any key.
                    • Tap / Hold ▲ | ▼ Pill → Scrolls 1 page up/down (±260 px) or holds for continuous scrolling.
                    • Tap Pin Screenshot → Pins clipboard image (or newest Desktop screenshot) into a floating window:
                      ↳ Two-Finger Scroll on Pinned Image → Resizes smoothly (48–900 px).
                      ↳ Double-Click Pinned Image → Toggles 45% Ghost Mode transparency.
                      ↳ Tap × / ⧉ → Closes pinned window or copies image to clipboard.
                    • Tap Screen OCR (viewfinder) → Drag-select any screen region to recognize & copy text.
                    • Tap Snap Left / Right / Fullscreen / Mission Control / Stage Manager → Instant window layout controls.
                    """,
                    gestureBadge: "Drag / Scroll"
                ),
                GuideItem(
                    diagram: .fileShelf,
                    accent: .indigo,
                    title: "File Shelf (Auto-Catch Drag)",
                    subtitle: "Monitors NSPasteboard(.drag) every 0.5s; 0% CPU when idle/asleep.",
                    details: """
                    • Drag Any File/Folder in Finder → Automatically catches its URL into File Shelf, vibrates once, and opens File Shelf on the Touch Bar (sleeps at 0% CPU after 55s idle or screen sleep).
                    • Tap + Button → Opens NSOpenPanel to manually pick files or folders.
                    • Tap Any File Chip → Writes that file URL to Clipboard and sends Cmd+V to paste/upload into the active app (keeps file on shelf).
                    • Long-Press File Chip (0.45s) → Removes that single file from the shelf.
                    • Tap Paste All (doc.on.clipboard, shown when ≥ 2 files) → Pastes all shelved files at once via Cmd+V.
                    • Tap AirDrop (paperplane, shown when ≥ 1 file) → Opens macOS AirDrop share sheet.
                    • Tap Trash (end of list) → Clears the entire shelf.
                    """,
                    gestureBadge: "Auto-Catch"
                ),
                GuideItem(
                    diagram: .notes,
                    accent: .yellow,
                    title: "Notes (Live Telex Scratchpad & Dictation)",
                    subtitle: "Types directly onto Touch Bar via CGEventTap without disturbing open apps.",
                    details: """
                    • Type on MacBook Keyboard → Keystrokes are captured by CGEventTap (with built-in Vietnamese Telex composer) and shown on the Touch Bar without typing into the frontmost app.
                    • Tap Mic Button → Toggles live Voice Dictation (turns red with M:SS timer) and appends speech directly into the note.
                    • Press Return / Enter → Saves the note line directly into "Super Touch Bar Notes" in Apple Notes in the background (shows ⏳ → ✓).
                    • Press Backspace / Escape → Deletes last character or clears the note buffer.
                    """,
                    gestureBadge: "Type / Dictate"
                ),
                GuideItem(
                    diagram: .pipMedia,
                    accent: .pink,
                    title: "PiP Audio / Video & Live Spectrum",
                    subtitle: "Unified control for Safari Video, WebApps, Spotify & Apple Music.",
                    details: """
                    • Single Tap Thumbnail / Info → Toggles Play / Pause.
                    • Double-Tap Left or Right Half → Seeks -10s / +10s (Safari/WebApp) or Previous / Next track (Spotify/Music).
                    • Long-Press (0.4s) → Toggles 2.0x playback speed on Safari HTML5 video.
                    • Horizontal Swipe on Thumbnail → Toggles Cover-Art-Only mode (Safari).
                    • Vertical Swipe → Switches media source between Safari and Music/Spotify.
                    • Tap Subtitle Area → Toggles the 100-column real-time audio spectrum equalizer.
                    """,
                    gestureBadge: "Tap / 2×Tap / Swipe"
                ),
                GuideItem(
                    diagram: .fnKeys,
                    accent: .gray,
                    title: "Fn Keys",
                    subtitle: "Full F1–F12 row in 3 clusters + collapsible modifier drawer.",
                    details: """
                    • Tap F1–F12 → Sends standard macOS function keys.
                    • Tap ▸ Drawer (left) → Expands/collapses sticky Ctrl, Opt, Cmd, and Shift modifier keys.
                    """,
                    gestureBadge: "Tap / Drawer"
                )
            ]
        ),
        GuideSection(
            title: "Section 3 — Utility, Visual & Entertainment Mini-Apps",
            items: [
                GuideItem(
                    diagram: .ebook,
                    accent: .brown,
                    title: "Ebook Reader",
                    subtitle: "Read .epub, .pdf, .txt, .md books with TTS narration.",
                    details: """
                    • Tap Open Button → Pick an .epub, .pdf, .txt, or .md file (progress is auto-saved).
                    • Swipe Left / Right → Turns lines/pages forward or backward.
                    • Tap › Chevron → Toggles Auto-Read mode.
                    • Tap ▸ Drawer (left) → Reveals the Speaker button for built-in Text-to-Speech narration.
                    """,
                    gestureBadge: "Swipe / Tap"
                ),
                GuideItem(
                    diagram: .ambilightMagnifier,
                    accent: .teal,
                    title: "Ambilight & Magnifier",
                    subtitle: "Screen-edge ambient lighting and 20 FPS pixel loupe.",
                    details: """
                    • Ambilight → Samples screen border colors onto the Touch Bar; controls auto-hide after 5s. Tap anywhere to show controls; tap ▸ Drawer to switch Blur (💧) vs Crisp (💎) mode.
                    • Magnifier → Shows live zoomed pixels around your mouse cursor with a crosshair; tap the HEX button (#RRGGBB) on the right to copy the pixel color.
                    """,
                    gestureBadge: "Auto-Hide / Copy"
                ),
                GuideItem(
                    diagram: .rulerClock,
                    accent: .green,
                    title: "Ruler & Clock",
                    subtitle: "True physical-scale ruler and Countdown / Stopwatch.",
                    details: """
                    • Ruler → Physical 227 PPI scale (cm / inch). Drag 1 finger to measure from 0; touch with 2 fingers for Δ caliper distance; tap 0 to set/reset custom zero; tap cm/in to switch units.
                    • Clock → Tap the square mode button on the left to switch between Countdown (5, 15, 30, 60, -1, +1) and Stopwatch (with SF Symbol lap flag).
                    """,
                    gestureBadge: "1–2 Finger"
                ),
                GuideItem(
                    diagram: .games,
                    accent: .red,
                    title: "Piano, Dino Run & Whack-a-Mole",
                    subtitle: "2-octave polyphonic synth & Touch Bar arcade games.",
                    details: """
                    • Piano → 24-key (C4–B5) multi-touch synthesizer with real-time AVAudioEngine synthesis.
                    • Dino Run → Tap anywhere to jump over cacti; tap the centered Replay button when Game Over.
                    • Whack-a-Mole → Tap popping moles (Normal +1, Golden +3, Bomb -2); tracks live 🏆 high score; tap the centered Replay button when time expires.
                    """,
                    gestureBadge: "Multi-Touch"
                )
            ]
        ),
        GuideSection(
            title: "Section 4 — Permissions & Zero-CPU Architecture",
            items: [
                GuideItem(
                    diagram: .permissions,
                    accent: .green,
                    title: "Accessibility, Screen Recording & 0% CPU",
                    subtitle: "Privacy permissions required for full functionality.",
                    details: """
                    • Accessibility → Required for Gesture Pad cursor/scroll/snap, File Shelf Cmd+V paste, Notes CGEventTap key capture, Smart Selection Cmd+C/V, and Fn Keys.
                    • Screen Recording → Required for Screen OCR, Pin Screenshot, Ambilight, Magnifier, and PiP live audio spectrum.
                    • Zero-CPU Architecture → File Shelf & Smart Selection sleep when idle (55s) or screen-off; closing this Quick Guide releases all SwiftUI views immediately for 0% CPU.
                    """,
                    gestureBadge: "macOS Privacy"
                )
            ]
        )
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(section.title)
                            .font(.headline)
                            .foregroundColor(.primary)

                        ForEach(section.items) { item in
                            Button(action: {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    expandedID = (expandedID == item.id) ? nil : item.id
                                }
                            }) {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(spacing: 12) {
                                        TouchBarMiniDiagram(kind: item.diagram, accent: item.accent)

                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack {
                                                Text(item.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundColor(.primary)
                                                Spacer()
                                                Text(item.gestureBadge)
                                                    .font(.caption2.weight(.medium))
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 2)
                                                    .background(Color.secondary.opacity(0.14))
                                                    .clipShape(Capsule())
                                            }
                                            Text(item.subtitle)
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }

                                    if expandedID == item.id {
                                        Divider()
                                        Text(item.details)
                                            .font(.caption)
                                            .foregroundColor(.primary.opacity(0.88))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(10)
                                .background(Color(NSColor.controlBackgroundColor))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 540, height: 580)
    }
}

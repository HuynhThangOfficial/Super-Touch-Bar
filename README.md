# Super Touch Bar

> **Turn your MacBook Touch Bar into a 0%-Idle-CPU productivity & utility powerhouse.**

![macOS](https://img.shields.io/badge/macOS-13.0%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5%20%7C%20AppKit%20%7C%20SwiftUI-orange?logo=swift)
![Idle CPU](https://img.shields.io/badge/Idle%20CPU-0%25-brightgreen)
![License](https://img.shields.io/badge/License-Personal%20Use%20Only-blue)

**Super Touch Bar** replaces the static macOS Control Strip with a responsive, event-driven Touch Bar suite built natively in Swift (`AppKit`, `SwiftUI`, `ScreenCaptureKit`, `Vision`, `AVFoundation`, and `CoreGraphics`). Designed strictly around Apple Human Interface Guidelines (`30 pt` full-height controls, `6 pt` corner radius, Taptic Engine haptics), it stays fast while consuming **0% CPU when idle**.

---

## Core Highlights

- **0% Idle CPU Architecture**: Background monitors (such as File Shelf's `NSPasteboard(name: .drag)` watcher and Smart Selection polling) automatically enter low-power sleep after 55 seconds of user inactivity or when the display sleeps (`NSWorkspace.screensDidSleepNotification`). Utility windows like the SwiftUI Quick Guide release their view hierarchies immediately upon closing.
- **Icon-First Apple HIG Layout**: Full `30 pt` button height, `6 pt` corner radius, crisp SF Symbols, and Taptic Engine feedback on every interaction.
- **Zero-Interference Overlay System**: Smart Notification banners and Smart Selection context tools take top display priority without disrupting your active workflow.

---

## Complete Feature Breakdown

### 1. Home Touch, Smart Dock & Global Gestures
- **Home Touch Button** (far left of Touch Bar):
  - **Single Tap**: Returns Home to the Mini-App Picker, or toggles between the Mini-App Picker and **Smart Dock**.
  - **Swipe Across**: Quickly switches between Smart Dock and Mini-App Picker.
  - **Double-Tap**: Activates **Touch Lock** (hides all Touch Bar controls to prevent accidental taps). Tap anywhere **3 times consecutively** to unlock.
  - **Long-Press (0.5s)**: Opens or closes **Quick Settings**.
- **Smart Dock**:
  - Elastic horizontal scroll across running applications and Finder.
  - **Tap App Icon**: Brings that application immediately to the front.
  - **Left `▸` Drawer**: Reveals the keyboard Left/Right navigation toggle for switching apps with arrow keys.
- **Mini-App Picker (Pinned Apps ↔ `More 📁`)**:
  - **Priority Bar**: Gesture Pad, PiP Audio/Video, Fn Keys, Notes, File Shelf, Ebook Reader, Ambilight, Magnifier, Clock, Ruler.
  - **`More 📁` Folder**: Piano, Dino Run, Whack-a-Mole.
  - **Hold (0.45s) & Drag Horizontally**: Smoothly reorder mini-apps or drag icons across the `More 📁` boundary to promote/demote apps between the Priority bar and `More`. Order is persisted in `UserDefaults`.
- **Quick Settings (7 Built-in Toggles)**:
  - **Background Effect (`rainbow`)**: Cycles animated Touch Bar border effects (RGB / Matrix / System Hack) and toggles them on/off.
  - **Auto-Start (`power`)**: Launch Super Touch Bar at macOS login (`SMAppService`).
  - **Haptics (`hand.tap`)**: Toggle Taptic Engine feedback.
  - **Full Touch Bar (`rectangle.expand.vertical`)**: Expand edge-to-edge (hides system `X` and Control Strip).
  - **Smart Notifications (`bell.fill`)**: Display incoming macOS notifications on the Touch Bar.
  - **Smart Selection (`text.cursor`)**: Contextual toolbar when text is selected (`C`/`W` character/word count toggle, Dictionary Lookup, Web Search, `Aa` case toggle preserving selection, Add to Apple Notes).
  - **Exit (`xmark.circle`)**: Quit Super Touch Bar.

### 2. Priority Productivity Mini-Apps
- **Gesture Pad** (`GesturePadView.swift`):
  - **X / Y Joysticks (`MouseAxisSliderView`)**: Drag directly on the horizontal/vertical sliders to move the macOS cursor smoothly (the custom `GesturePadScrollView` yields horizontal touches on sliders while scrolling elsewhere).
  - **Auto-Scroll**: Cycles `1x` → `2x` → `3x` → Off; automatically stops if you manually scroll or press any key.
  - **`▲ | ▼` Scroll Pill**: Tap to scroll 1 page (`±260 px`), or hold for continuous scrolling.
  - **Window & Desktop Controls**: Scroll to Top (`Cmd + Up`), Fullscreen (`Ctrl + Cmd + F`), Mission Control, Stage Manager toggle, and 50% Snap Left / Snap Right (`AXUIElement`).
  - **Pin Screenshot (`PinnedImageWindow`)**: Pins the clipboard image (or latest Desktop screenshot) as a floating window. Supports **two-finger scroll** to resize (`48–900 px`), **double-click** for `45%` translucent Ghost Mode, copy (`⧉`), and close (`×`).
  - **Screen OCR**: Drag-select any region (`screencapture -i`) and copy recognized text automatically via Apple **Vision** (`VNRecognizeTextRequest`).
- **File Shelf** (`FileShelfWindow.swift`):
  - **Auto-Catch Drag**: `FileShelfManager` checks `NSPasteboard(name: .drag).changeCount` every `0.5s` (`tolerance: 0.25s`, sleeps after `55s` idle or screen sleep). Dragging any file/folder in Finder automatically captures its URL and opens File Shelf on the Touch Bar.
  - **Tap `+`**: Opens `NSOpenPanel` to manually select files/folders.
  - **Tap File Chip**: Writes the file URL to `NSPasteboard.general` and sends `Cmd + V` to paste/upload into the active app while keeping the file on the shelf.
  - **Long-Press File Chip (0.45s)**: Removes that individual file from the shelf.
  - **Paste All (`doc.on.clipboard`)**: Appears when 2+ files are shelved; pastes all files simultaneously via `Cmd + V`.
  - **AirDrop (`paperplane.fill`) & Clear (`trash`)**: Share all shelved files via AirDrop or clear the entire shelf.
- **Notes** (`NotesView.swift`):
  - Uses a `CGEventTap` to swallow keyboard input directly into the Touch Bar scratchpad (with a built-in **Vietnamese Telex** composer) without typing into the frontmost macOS app.
  - **Mic Button**: Built-in live Voice Dictation (`VoiceDictationController`) with timer capsule.
  - **Return / Enter**: Saves the note directly into `"Super Touch Bar Notes"` in **Apple Notes** via background AppleScript (`⏳` → `✓`).
- **PiP Audio / Video** (`PiPVideoView.swift`):
  - Unified controller for Safari HTML5 video, WebApps (`MediaRemote`), Spotify, and Apple Music, paired with a 100-column `AVWaveformView` audio spectrum (`ScreenCaptureKit`).
  - **Single Tap**: Play / Pause.
  - **Double-Tap Left / Right**: Seek `-10s` / `+10s` (Safari/WebApp) or Previous / Next track (Spotify/Music).
  - **Long-Press (0.4s)**: Toggle `2.0x` playback speed (Safari video).
  - **Horizontal Swipe**: Toggle Cover-Art-Only mode (Safari).
  - **Vertical Swipe**: Switch between Safari and Music/Spotify sources.
  - **Tap Subtitle Area**: Toggle the live audio spectrum equalizer.
- **Fn Keys** (`FnKeysView`):
  - Full `F1–F12` row organized into 3 clusters of 4 keys, plus a collapsible `▸` left drawer for sticky `Ctrl`, `Opt`, `Cmd`, and `Shift` modifiers.

### 3. Utility, Visual & Entertainment Mini-Apps
- **Ebook Reader** (`EbookReaderView.swift`): Opens `.epub`, `.pdf`, `.txt`, and `.md` files with saved reading progress; swipe left/right to turn lines/pages; tap `›` for Auto-Read; tap `▸` drawer (left) to toggle built-in `AVSpeechSynthesizer` Text-to-Speech.
- **Ambilight** (`AmbilightView.swift`): Samples screen border colors at 12 FPS via `ScreenCaptureKit`; controls auto-hide after 5s of inactivity; tap `▸` drawer to switch Blur (`💧`) vs Crisp (`💎`) mode.
- **Magnifier** (`MagnifierView.swift`): 20 FPS live pixel loupe around the cursor via `SCScreenshotManager` with crosshair and one-tap `#RRGGBB` HEX copy button.
- **Ruler** (`RulerView.swift`): Physical-scale `227 PPI` Touch Bar ruler (`cm` / `in`). Drag 1 finger to measure, use **2 fingers** for `Δ` caliper measurement, tap `0` to set/reset a custom zero mark, and tap `cm`/`in` to switch units.
- **Clock** (`TimerView.swift`): Square icon toggle between Countdown (`5`, `15`, `30`, `60`, `-1`, `+1`, Start/Pause, Reset) and Stopwatch (Start/Pause, Lap `flag.fill` / Reset `↺`).
- **Piano** (`PianoView.swift`): 24-key (`C4–B5`) polyphonic `AVAudioEngine` synthesizer with multi-touch support.
- **Dino Run & Whack-a-Mole** (`DinoGameView.swift`, `WhacAMoleView.swift`): Arcade mini-games with live `HI` / `🏆` high-score tracking and centered replay buttons on Game Over.
- **Built-in Quick Guide** (`QuickGuideWindow.swift`): Accessible from the menu bar (`Quick Guide` / `⌘G`) with interactive `110×48 pt` SwiftUI OLED mini-diagrams.

---

## Installation & Build

```bash
git clone https://github.com/HuynhThangOfficial/Super-Touch-Bar.git
cd "Super Touch Bar"
chmod +x build.sh
./build.sh
cp -R "Super Touch Bar.app" "/Applications/Super Touch Bar.app"
open -a "/Applications/Super Touch Bar.app"
```

---

## Required macOS Permissions

To unlock all capabilities, grant the following permissions in **System Settings → Privacy & Security**:

1. **Accessibility**: Required for Gesture Pad cursor control, Auto-Scroll, Window Snapping (`AXUIElement`), Notes `CGEventTap` key capture, File Shelf `Cmd + V` paste, Smart Selection, and Fn Keys.
2. **Screen Recording**: Required for Screen OCR (`screencapture` + Vision), Pin Screenshot, Ambilight border sampling, Magnifier live loupe, and PiP real-time audio spectrum (`ScreenCaptureKit`).

---

## License

**Source-Available — Personal & Educational Use Only**
Copyright (c) 2026 **HuynhThangOfficial**. See [LICENSE](LICENSE) for full terms.

- **Permitted**: Free personal use and viewing the source code on this official repository for learning and research.
- **Strictly Prohibited**:
  1. Any commercial use, sale, monetization, or integration into revenue-generating software/services.
  2. Any copying, renaming, repackaging, or redistribution of builds or source code (even for free) as another standalone application without prior written consent from the author (**HuynhThangOfficial**).

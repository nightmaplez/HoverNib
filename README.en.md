<p align="center">
  <img src="Assets/Brand/About@2x.png" width="96" alt="HoverNib">
</p>

<h1 align="center">HoverNib</h1>

<p align="center">
  A native, lightweight macOS menu bar screen annotation tool.<br>
  <strong>Swift 6 · AppKit · Zero Dependencies · No Screen Recording or Accessibility Permissions · 100% Offline</strong>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

<p align="center">
  <img src="docs/assets/demo.gif" width="840" alt="HoverNib interactive annotation demo">
</p>

---

HoverNib draws a transparent, non-activating vector overlay above your desktop and full-screen Spaces so you can sketch, highlight, point, and type notes during demos, calls, or reviews—then dismiss everything cleanly in one keystroke.

- **Privacy by design**: Draws directly over your screen without capturing pixels, logging keystrokes in other apps, or making network requests. Requires **no Screen Recording** and **no Accessibility** permissions.
- **Native macOS craft**: Built with Swift 6, SwiftPM, AppKit, CoreGraphics, QuartzCore, and Carbon. Supports multi-display setups (including negative origins and mixed scaling), full-screen Spaces, Dark/Light appearance, and Reduce Motion.
- **Real IME & text editing**: Uses a full `NSTextView` / TextKit editor with native Chinese/CJK composition, multiline paste, and overflow protection.
- **Instant bilingual UI**: Switch between Simplified Chinese and English right from the menu bar without losing active ink, text drafts, undo history, or custom shortcuts.

## Quick Start

Press **⌃⌥A** (or click the nib icon in the menu bar) to start annotating. Press **⌃⌥A** again—or press **Esc**—to clear the overlay and return focus to your previous app.

To switch interface language, click the menu bar nib icon → **语言 / Language** → choose **简体中文** or **English**. The setting applies immediately and stays local to HoverNib without altering system language or input sources.

## Screenshots

<p align="center">
  <img src="docs/assets/hero.png" width="840" alt="HoverNib transparent vector overlay and native floating toolbar">
  <br>
  <em>Transparent vector overlay with pen, filled shapes, 45° arrow, bilingual text, and native vibrancy toolbar</em>
</p>

<p align="center">
  <img src="docs/assets/shortcuts.png" width="840" alt="HoverNib Shortcut Settings in Dark English and Light Simplified Chinese">
  <br>
  <em>Customizable global & annotation shortcuts with instant Dark/Light and English/Chinese UI switching</em>
</p>

## Controls & Default Shortcuts

| Action | Default Shortcut / Gesture |
| --- | --- |
| Pen, Box, Arrow, Text, Ellipse | `1`, `2`, `3`, `4`, `5` |
| Straight line, square, circle, or 45° snapped arrow | Hold `Shift` while dragging. Releasing either `Shift` or the mouse first preserves the locked shape; dragging more than 2 pt after releasing `Shift` unlocks freehand / freeform |
| Translucent fill for Box or Ellipse | Hold `⌥` (Option) when starting the drag |
| Red, Amber, Tech Blue, Emerald, White | `R`, `Y`, `B`, `G`, `W` |
| Adjust stroke width (1–32 pt) or font size (12–96 pt) | Scroll wheel / two-finger scroll, or `[` / `]` when not editing text |
| Width presets (non-text tools) | `6`, `7`, `8` for 2, 4, 8 pt |
| Temporarily hide ink | Hold `Space` (when not editing text); release to restore |
| Commit text | `Return` or click outside (during IME composition, `Return` confirms candidates first) |
| Undo stroke, Redo stroke, Clear all | `⌘Z`, `⌘⇧Z`, `C` |
| Exit | `Esc` (cancels active text editing first; press again to exit annotation) |

### Highlights

- **Shared Shape button**: Box and Ellipse share one toolbar button. Click the active shape button again to toggle between them, or press `2` / `5` directly. Switching back from another tool remembers the most recently used shape in the current session.
- **Unobtrusive toolbar**: Drag the left nib grip to move the toolbar across displays. Drawing near the toolbar fades it out and lets strokes pass underneath, restoring automatically on mouse up. Hover any button to see its active shortcut.
- **Smart text editing**: While typing or composing with an IME, letters, digits, spaces, and brackets go to the system input method while scrolling still resizes text. `⌘Z` / `⌘⇧Z` undo/redo text edits locally until committed as a single stroke. Multiline paste preserves line breaks; tall text scrolls to follow the insertion point and highlights overflow with an orange border until resized or shortened.
- **Launch at Login**: Move `HoverNib.app` into `/Applications` before enabling Launch at Login from the menu bar. If macOS requires approval, the menu provides a direct shortcut to System Settings.

## Customizing Shortcuts

Open **Shortcut Settings** from the menu bar:

1. **Global toggle shortcut** (top): Press any letter/digit combined with at least one of `⌃`, `⌥`, or `⌘` (optionally with `⇧`). If registration conflicts with another app, the existing shortcut stays active.
2. **Annotation shortcuts** (20 commands below): Click a key badge and press a new key or modifier combination. Conflicts with other annotation commands or the global shortcut are rejected safely. Press `Esc` to cancel recording, `⌫` to restore an individual command, or **Reset Shortcuts** to reset all annotation bindings without changing your global toggle.

Even if you rebind the exit key, `Esc` always cancels text editing first and exits annotation second.

## Download & Install

Download the Universal Binary (**Apple Silicon `arm64` + Intel `x86_64`**, macOS 14+) from [GitHub Releases](../../releases):

- **`.dmg`** — Drag `HoverNib.app` into `/Applications` (recommended, especially if you plan to enable Launch at Login).
- **`.zip`** — Packaged with `ditto` to preserve macOS metadata and signature.
- **`SHA256SUMS.txt`** — Verify integrity with `shasum -a 256 -c SHA256SUMS.txt`.

> **First launch note (ad-hoc signed, not notarized):** Prebuilt releases are ad-hoc signed without an Apple Developer ID certificate. If macOS Gatekeeper blocks the app on first launch, move `HoverNib.app` to `/Applications` and run:
> ```sh
> xattr -cr /Applications/HoverNib.app
> ```
> You can also allow it in **System Settings → Privacy & Security → Open Anyway**, or build directly from source below.

## Build from Source

Requires **macOS 14+**, **Swift 6**, and **Apple Command Line Tools** (or Xcode).

```sh
./Scripts/build.sh && open dist/HoverNib.app
```

`Scripts/build.sh` regenerates brand assets (`Scripts/GenerateBrand.swift` + `iconutil`), builds the Release binary with SwiftPM, validates resources and `Info.plist`, packages `dist/HoverNib.app`, and applies local ad-hoc signing (`codesign --verify --strict`). If verification fails, any previous bundle in `dist/` is automatically restored.

- The local build targets the host CPU architecture and uses ad-hoc signing (not notarized with Developer ID). Build on the target Mac architecture or sign/notarize separately for external distribution.
- Only one build may publish into `dist/` at a time. If an interrupted run leaves a stale lock, confirm no build is active, inspect `dist/.hover-build.*/previous.app` if needed, and remove `dist/.hover-build.lock`.

## Testing & Verification

Run from the repository root:

```sh
Scripts/test.sh
Scripts/test.sh -c release
Scripts/test-tools.sh
Scripts/performance.sh
```

| Command | Scope |
| --- | --- |
| `Scripts/test.sh` / `-c release` | Debug & Release Swift Testing suite (auto-configures Swift Testing framework search paths for standalone Command Line Tools) |
| `Scripts/test-tools.sh` | Verifies packaging safeguards in temporary copies: symlink rejection, concurrent publish lock, rollback on failed verification, and binary identity verification |
| `Scripts/performance.sh` | Release idle sampling + 100-cycle isolated session lifecycle check |
| `Scripts/performance.sh --stress` / `--soak` / `--full` | 300-cycle stress test, 5-minute soak, heap/leak diagnostics, and baseline comparison |
| `Scripts/performance.sh --live` / `--live-soak` | Visible multi-display overlay checks (**run only on an idle desktop**; aborts immediately on real input) |

All test harnesses and probes live under `Scripts/` and are never linked into the release `.app`. Diagnostic outputs stay in `.build/performance/`.

## Architecture

- `Sources/HoverNib/AppDelegate.swift` & `main.swift` — Menu bar lifecycle, language menu, and on-demand `SMAppService.mainApp` login item management.
- `Sources/HoverNib/HotKey.swift` — Carbon global hotkey registration with conflict rollback and key-repeat filtering.
- `Sources/HoverNib/AppLanguage.swift` — In-app Simplified Chinese / English localization strings and persistence.
- `Sources/HoverNib/AnnotationShortcuts.swift` — Customizable annotation command bindings, validation, and storage.
- `Sources/HoverNib/Session.swift` — Per-session ownership of windows, toolbar, active editor, event monitors, and cross-screen undo/redo stack.
- `Sources/HoverNib/Panel.swift` & `Canvas.swift` — Non-activating overlay panels, transparent hit-testing, coordinate mapping, and `InlineEditor` (TextKit / IME).
- `Sources/HoverNib/Ink.swift` — Vector stroke model with incremental per-frame segment updates and end-of-stroke path merging.
- `Sources/HoverNib/DesignTokens.swift`, `Toolbar.swift`, `InfoPanel.swift` — Native vibrancy UI components and reusable hint/settings panels.
- `Scripts/GenerateBrand.swift` — Single source of truth for brand geometry (`Assets/Brand/` and `Sources/HoverNib/BrandMark.swift`).

## License

Released under the [MIT License](LICENSE).

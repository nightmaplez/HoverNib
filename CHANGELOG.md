# Changelog

All notable changes to HoverNib will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-12-28

### Added

- Native macOS 14+ menu bar screen annotation overlay built with Swift 6, AppKit, CoreGraphics, QuartzCore, and Carbon, with zero third-party runtime dependencies.
- Vector annotation tools: freehand pen, rectangle/box, ellipse, arrow, and inline text editor across multiple displays and full-screen Spaces.
- Geometry helpers: hold `Shift` for straight lines, squares, circles, and 45° snapped arrows with release-order protection (2 pt unlock threshold); hold `⌥` (Option) on drag start to add translucent fill for boxes and ellipses.
- Five ink colors (red, amber, tech blue, emerald, white), width presets (`6`/`7`/`8`), scroll-wheel and bracket sizing, hold `Space` to temporarily hide ink, and stroke-level undo, redo, and clear.
- Full native `NSTextView` / TextKit inline editor supporting IME composition, multiline paste, overflow scroll guard, and two-stage `Esc` (cancel editing first, exit annotation second).
- Customizable global toggle shortcut (`⌃⌥A` by default) and 20 customizable in-session annotation shortcuts with conflict protection and one-click reset.
- Instant in-app Simplified Chinese and English UI switching while preserving active ink, text drafts, undo history, and custom shortcuts.
- Privacy-first architecture: no screen recording permission, no accessibility permission, no global keylogging, and no network requests.

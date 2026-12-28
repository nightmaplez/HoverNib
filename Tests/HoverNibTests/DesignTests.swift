import AppKit
import Carbon.HIToolbox
import Testing
@testable import HoverNib

@MainActor
struct DesignTests {
    private func luminance(_ color: NSColor) throws -> CGFloat {
        let srgb = try #require(color.usingColorSpace(.sRGB))
        func linear(_ n: CGFloat) -> CGFloat {
            n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(srgb.redComponent) + 0.7152 * linear(srgb.greenComponent)
            + 0.0722 * linear(srgb.blueComponent)
    }

    @Test func editorMeetsAAForAllInks() throws {
        let background = try luminance(DesignTokens.editorBackground)
        for color in InkColor.allCases {
            let foreground = try luminance(color.nsColor)
            let contrast = (foreground + 0.05) / (background + 0.05)
            #expect(contrast >= 4.5)
        }
    }

    @Test func toolbarAndTemplateKeepTheirDimensions() {
        #expect(DesignTokens.toolbarSize == CGSize(width: 504, height: 52))
        #expect(DesignTokens.height / 2 - DesignTokens.inset == DesignTokens.control / 2)
        #expect(DesignTokens.dotDiameter < DesignTokens.ringDiameter)
        #expect(DesignTokens.ringDiameter < DesignTokens.colorSpacing)
        #expect((0.12...0.18).contains(DesignTokens.duration))
        let image = Brand.template(size: 18)
        #expect(image.isTemplate)
        #expect(image.size == CGSize(width: 18, height: 18))
    }

    private func checkLayout(in view: NSView) {
        let items = view.subviews.filter { !$0.isHidden }
        for (index, item) in items.enumerated() {
            #expect(view.bounds.contains(item.frame))
            for other in items.dropFirst(index + 1) {
                #expect(!item.frame.intersects(other.frame))
            }
            if let field = item as? NSTextField {
                #expect(field.intrinsicContentSize.width <= field.bounds.width, "\(field.stringValue)")
                #expect(field.intrinsicContentSize.height <= field.bounds.height, "\(field.stringValue)")
            } else if item is KeyBadge || item is ToolShortcutRow {
                checkLayout(in: item)
            }
        }
    }

    private func checkTools(_ tools: [Tool], in surface: NSView, shortcuts: AnnotationShortcuts? = nil,
                            language: AppLanguage = .chinese) throws {
        let rows = surface.subviews.compactMap { $0 as? ToolShortcutRow }
            .filter { !$0.isHidden }.sorted { $0.frame.minY > $1.frame.minY }
        try #require(rows.count == tools.count)
        for (row, tool) in zip(rows, tools) {
            let key = try #require(row.subviews.first { $0 is KeyBadge }?.subviews.first as? NSTextField)
            let fields = row.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
            #expect(key.stringValue == (shortcuts?[.tool(tool)].display(in: language) ?? tool.key))
            #expect(fields == [language.title(.tool(tool)), language.gesture(tool)])
        }
        checkLayout(in: surface)
    }

    @Test(arguments: [false, true], AppLanguage.allCases)
    func shortcutSettingsFitDefaultAndLongCustomKeys(custom: Bool, language: AppLanguage) throws {
        _ = NSApplication.shared
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let shortcut = try #require(Shortcut(code: kVK_ANSI_W, modifiers: [.control, .option, .shift, .command]))
        shortcut.save(to: defaults)
        let shortcuts = AnnotationShortcuts()
        if custom {
            let codes = Shortcut.keys.keys.sorted().filter { $0 != kVK_ANSI_W }
            for (action, code) in zip(Action.all, codes) {
                let key = AnnotationKey(code, [.control, .option, .shift, .command])
                try #require(shortcuts.assign(key, to: action, global: shortcut) == nil)
            }
        }
        let info = InfoPanel(hotKey: HotKey(defaults: defaults) {}, record: true, shortcuts: shortcuts, language: language) {}
        defer { info.close() }
        let surface = try #require(NSApp.windows.first { $0.delegate === info }?.contentView)
        let titles = surface.subviews.compactMap { $0 as? NSTextField }
        let badges = surface.subviews.compactMap { $0 as? KeyBadge } +
            surface.subviews.compactMap { ($0 as? ToolShortcutRow)?.key }

        #expect(titles.contains { $0.stringValue == language.globalTitle(registered: false) })
        #expect(titles.contains { $0.stringValue == "⌃⌥⇧⌘W" })
        #expect(titles.contains { $0.stringValue == language.text("标注快捷键", "Annotation Shortcuts") })
        #expect(surface.subviews.contains { ($0 as? NSButton)?.title == language.text("恢复默认", "Reset Shortcut") })
        try checkTools([.pen, .box, .arrow, .text, .ellipse], in: surface, shortcuts: shortcuts, language: language)
        #expect(Tool.box.gestureHint.contains("正方形") && Tool.ellipse.gestureHint.contains("正圆"))
        #expect(badges.count == 20)
        for action in Action.all {
            let expected = language.title(action) + language.text("快捷键", " shortcut")
            let badge = try #require(badges.first { $0.accessibilityLabel() == expected })
            #expect((badge.subviews.first as? NSTextField)?.stringValue == shortcuts[action].display(in: language))
            #expect(badge.accessibilityRole() == .button)
        }
        for note in language.shortcutNotes { #expect(titles.contains { $0.stringValue == note }) }
    }

    @Test func aboutPanelOnlyShowsAppInformation() throws {
        _ = NSApplication.shared
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let info = InfoPanel(hotKey: HotKey(defaults: defaults) {}, record: false) {}
        defer { info.close() }
        let surface = try #require(NSApp.windows.first { $0.delegate === info }?.contentView)
        let titles = surface.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
        #expect(titles.count == 2 && titles.contains("HoverNib"))
        #expect(titles.contains { $0.hasPrefix("版本 ") })
        #expect(!surface.subviews.contains { $0 is KeyBadge || $0 is ToolShortcutRow })
        checkLayout(in: surface)
        info.setLanguage(.english)
        #expect(surface.subviews.contains { ($0 as? NSTextField)?.stringValue.hasPrefix("Version ") == true })
        checkLayout(in: surface)
    }

    @Test func shapeHintPairsBothKeysAndReusesThePanelForOtherTools() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        let previous = NSApp.windows
        let toolbar = Toolbar(screen: screen)
        defer { toolbar.close() }
        toolbar.session = session
        toolbar.refresh(animated: false)
        let panel = try #require(NSApp.windows.first { $0 is Panel && !previous.contains($0) })
        let surface = try #require(panel.contentView)
        let button = try #require(surface.subviews.first { $0.accessibilityLabel() == "框选" })
        let help = try #require(button.accessibilityHelp())
        #expect(help.contains("2") && help.contains("5"))
        // 同步验证提示窗，避免等待悬停时让其他 AppKit 用例误取本例的工具条。
        toolbar.tip(.action(.tool(.box)), above: button.frame)
        let hint = try #require(NSApp.windows.first { $0 is Panel && $0 !== panel && !previous.contains($0) })
        let content = try #require(hint.contentView)
        #expect(!hint.isVisible)
        try checkTools([.box, .ellipse], in: content)
        toolbar.tip(.action(.tool(.ellipse)), above: button.frame)
        try checkTools([.ellipse, .box], in: content)
        let key = AnnotationKey(kVK_ANSI_W, [.control, .shift, .option, .command])
        #expect(session.shortcuts.assign(key, to: .tool(.ellipse), global: .standard) == nil)
        toolbar.refreshShortcuts()
        toolbar.tip(.action(.tool(.box)), above: button.frame)
        try checkTools([.box, .ellipse], in: content, shortcuts: session.shortcuts)
        #expect(button.accessibilityHelp()?.contains("⌃⌥⇧⌘W") == true)
        #expect(session.shortcuts.assign(AnnotationKey(kVK_ANSI_D), to: .clear, global: .standard) == nil)
        toolbar.tip(.action(.clear), above: button.frame)
        let badge = try #require(content.subviews.first { $0 is KeyBadge })
        #expect((badge.subviews.first as? NSTextField)?.stringValue == "D")
        let pen = try #require(surface.subviews.first { $0.accessibilityLabel() == "画笔" })
        toolbar.tip(.action(.tool(.pen)), above: pen.frame)
        try checkTools([.pen], in: content)
        session.language = .english
        toolbar.refreshShortcuts()
        #expect(button.accessibilityLabel() == "Rectangle")
        #expect(button.accessibilityHelp()?.contains("ellipse") == true)
        toolbar.tip(.action(.tool(.box)), above: button.frame)
        try checkTools([.box, .ellipse], in: content, shortcuts: session.shortcuts, language: .english)
        session.perform(.tool(.ellipse))
        toolbar.refresh(animated: false)
        #expect(button.accessibilityLabel() == "Ellipse")
        toolbar.indicateSize(text: true, value: 28)
        #expect(content.subviews.contains { ($0 as? NSTextField)?.stringValue == "Font size" })
        toolbar.indicateTextLimit()
        #expect(content.subviews.contains { ($0 as? NSTextField)?.stringValue == AppLanguage.english.textLimit })
        checkLayout(in: content)
        session.language = .chinese
        toolbar.refreshShortcuts()
        #expect(button.accessibilityLabel() == "椭圆")
        toolbar.indicateSize(text: false, value: 8)
        try checkTools([], in: content)
        #expect(content.subviews.contains { !$0.isHidden && ($0 as? NSTextField)?.stringValue == "笔宽" })
    }
}

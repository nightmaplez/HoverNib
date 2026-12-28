import AppKit
import Carbon.HIToolbox
import Testing
@testable import HoverNib

@MainActor
struct LanguageTests {
    // 离屏时没有 AppKit 的菜单跟踪循环，显式发送打开前的委托回调。
    private func openMenu(_ menu: NSMenu) {
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
    }

    private func statusMenu(_ menu: NSMenu, over canvas: Canvas) throws -> NSMenu {
        let window = try #require(canvas.window)
        canvas.updateLayer()
        // 用离屏状态栏按钮和系统窗口层级检验同一点的命中顺序，不创建系统状态项。
        let frame = canvas.screenFrame
        let rect = CGRect(x: frame.maxX - 120, y: frame.maxY - 22, width: 22, height: 22)
        let status = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        defer { status.close() }
        let button = NSStatusBarButton(frame: CGRect(origin: .zero, size: rect.size))
        button.menu = menu
        status.contentView = button
        let point = CGPoint(x: rect.midX, y: rect.midY)
        #expect(!window.isVisible && !status.isVisible)
        #expect(window.frame == frame)
        #expect(window.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]))
        #expect(window.level.rawValue > Int(CGWindowLevelForKey(.dockWindow)))
        // 菜单栏隐藏时，原来的顶边仍应能落笔。
        #expect(!window.ignoresMouseEvents && canvas.hitTest(window.convertPoint(fromScreen: point)) === canvas)
        #expect(window.level.rawValue < NSWindow.Level.mainMenu.rawValue)
        status.level = .statusBar
        let front = [window, status].filter { $0.frame.contains(point) && !$0.ignoresMouseEvents }
            .max { $0.level.rawValue < $1.level.rawValue }
        let target = try #require(front)
        let hit = target.contentView?.hitTest(target.convertPoint(fromScreen: point))
        try #require(hit === button, "状态栏层级 \(status.level.rawValue)，画布层级 \(window.level.rawValue)")
        return try #require(hit?.menu)
    }

    @Test func menuSwitchPersistsWithoutChangingShortcutsOrSystemLanguage() throws {
        _ = NSApplication.shared
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let global = try #require(Shortcut(code: kVK_ANSI_L, modifiers: [.control, .option]))
        global.save(to: defaults)
        let shortcuts = AnnotationShortcuts(defaults: defaults, global: global)
        try #require(shortcuts.assign(AnnotationKey(kVK_ANSI_E), to: .tool(.ellipse), global: global) == nil)
        let delegate = AppDelegate(defaults: defaults)
        let menu = delegate.menu
        openMenu(menu)
        #expect(delegate.language == .chinese)
        #expect(menu.items.first?.title == "开始标注")
        let languages = try #require(menu.item(withTitle: "语言 / Language")?.submenu)
        languages.update()
        #expect(menu.item(withTitle: "语言 / Language")?.isEnabled == true)
        #expect(languages.items.allSatisfy { $0.isEnabled })
        #expect(languages.items.map(\.title) == ["简体中文", "English"])
        #expect(languages.items.map(\.state) == [.on, .off])
        let login = try #require(menu.items.first { $0.title.hasPrefix("开机自启") })
        let loginState = login.state
        languages.performActionForItem(at: 1)
        #expect(delegate.language == .english)
        #expect(menu.items.first?.title == "Start Annotating")
        #expect(menu.items.first?.keyEquivalent == global.keyEquivalent)
        #expect(menu.items.contains { $0.title.hasPrefix("Keyboard Shortcuts") })
        #expect(menu.item(withTitle: "Language / 语言")?.submenu === languages)
        #expect(languages.items.map(\.state) == [.off, .on])
        #expect(login.title.hasPrefix("Launch at Login") && login.state == loginState)
        #expect(menu.item(withTitle: "About HoverNib") != nil)
        #expect(menu.item(withTitle: "Quit HoverNib")?.keyEquivalent == "q")
        openMenu(menu)
        #expect(menu.items.filter { !$0.isSeparatorItem }.count == 6)
        #expect(AppDelegate(defaults: defaults).language == .english)
        #expect(Shortcut.load(from: defaults) == global)
        #expect(AnnotationShortcuts(defaults: defaults, global: global)[.tool(.ellipse)].display == "E")
        #expect(defaults.persistentDomain(forName: domain)?["AppleLanguages"] == nil)
        languages.performActionForItem(at: 0)
        #expect(menu.items.first?.title == "开始标注")
        #expect(AppLanguage.load(from: defaults) == .chinese)
        defaults.set("invalid", forKey: "appLanguage")
        #expect(AppLanguage.load(from: defaults) == .chinese)
    }

    @Test func switchingDuringRecordingKeepsTheTargetAndLocalizesResponses() throws {
        _ = NSApplication.shared
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let shortcuts = AnnotationShortcuts()
        let panel = InfoPanel(hotKey: HotKey(defaults: defaults) {}, record: true, shortcuts: shortcuts) {}
        defer { panel.close() }
        let surface = try #require(NSApp.windows.first { $0.delegate === panel }?.contentView)
        func contains(_ text: String) -> Bool {
            surface.subviews.contains { ($0 as? NSTextField)?.stringValue.contains(text) == true }
        }
        func key(_ code: Int) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(code)))
        }
        let row = try #require(surface.subviews.compactMap { $0 as? ToolShortcutRow }.first {
            $0.key.accessibilityLabel() == "椭圆快捷键"
        })
        #expect(row.key.accessibilityPerformPress())
        panel.setLanguage(.english)
        #expect(panel.recording == .tool(.ellipse))
        #expect(contains("Press a key for Ellipse"))
        panel.globalShortcutPressed()
        #expect(contains("starts and stops annotation"))
        panel.handle(try key(kVK_ANSI_2))
        #expect(contains("Rectangle already uses 2"))
        #expect(shortcuts[.tool(.ellipse)].display == "5")
        panel.handle(try key(kVK_ANSI_E))
        #expect(contains("Ellipse is now E"))
        #expect(shortcuts[.peek].display(in: .english) == "Space")
        panel.setLanguage(.chinese)
        #expect(shortcuts[.tool(.ellipse)].display == "E")
        #expect(shortcuts[.peek].display(in: .chinese) == "空格")
        #expect(contains("标注快捷键"))
        #expect(surface.subviews.filter { $0 is ToolShortcutRow }.count == Tool.allCases.count)
    }

    @Test func statusButtonReachesSettingsAndLanguageWhileEditing() throws {
        _ = NSApplication.shared
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let screen = try #require(NSScreen.screens.first)
        let previous = NSApp.windows
        var active: Canvas?
        var settings: InfoPanel?
        // 仍由状态菜单创建会话和设置面板，只替换将窗口显示到桌面的步骤。
        let delegate = AppDelegate(defaults: defaults, startSession: { session in
            active = session.rebuildCanvases(on: [screen]) { _, toolbar in toolbar.refresh(animated: false) }
        }, presentInfo: { settings = $0 })
        openMenu(delegate.menu)
        let start = try #require(delegate.menu.items.firstIndex { $0.title == "开始标注" })
        delegate.menu.performActionForItem(at: start)
        defer { delegate.toggle() }
        let canvas = try #require(active)
        let session = try #require(canvas.session)
        let bar = try #require(NSApp.windows.first { !previous.contains($0) && $0.frame.size == DesignTokens.toolbarSize })
        let window = try #require(canvas.window)
        #expect(bar.level.rawValue > window.level.rawValue && bar.level.rawValue < NSWindow.Level.mainMenu.rawValue)
        let menu = try statusMenu(delegate.menu, over: canvas)
        openMenu(menu)
        #expect(menu.items.first?.title == "结束标注")
        let index = try #require(menu.items.firstIndex { $0.title.hasPrefix("快捷键设置") && $0.isEnabled })
        menu.performActionForItem(at: index)
        let info = try #require(settings)
        let panel = try #require(NSApp.windows.first { $0.delegate === info })
        #expect(info.recordsShortcut && !panel.isVisible && !panel.ignoresMouseEvents)
        #expect(panel.level.rawValue > bar.level.rawValue && panel.level.rawValue < NSWindow.Level.mainMenu.rawValue)
        let beforeHint = NSApp.windows
        session.adjust(by: 1)
        let hint = try #require(NSApp.windows.first { $0 is Panel && !beforeHint.contains($0) })
        #expect(hint.level.rawValue > window.level.rawValue && hint.level.rawValue < panel.level.rawValue)
        info.close()
        #expect(session.strokes.isEmpty)
        let point = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        session.begin(at: point, on: canvas)
        session.endStroke()
        let stroke = try #require(session.strokes.first)
        session.perform(.tool(.text))
        session.begin(at: point, on: canvas)
        let editor = try #require(canvas.window?.firstResponder as? InlineEditor)
        editor.insertText("草稿 Draft", replacementRange: NSRange(location: NSNotFound, length: 0))
        let editingMenu = try statusMenu(delegate.menu, over: canvas)
        openMenu(editingMenu)
        let languages = try #require(editingMenu.item(withTitle: "语言 / Language")?.submenu)
        languages.performActionForItem(at: 1)
        #expect(AppLanguage.load(from: defaults) == .english && session.language == .english)
        #expect(bar.contentView?.subviews.contains { $0.accessibilityLabel() == "Text" } == true)
        #expect(canvas.window?.firstResponder === editor)
        #expect(editor.string == "草稿 Draft")
        #expect(session.strokes.first === stroke)
        session.perform(.undo)
        #expect(editor.string.isEmpty && session.strokes.count == 1)
        session.perform(.redo)
        #expect(editor.string == "草稿 Draft")
        editor.setMarkedText("bi", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        languages.performActionForItem(at: 0)
        #expect(editor.hasMarkedText())
        #expect(bar.contentView?.subviews.contains { $0.accessibilityLabel() == "文字" } == true)
        session.finishEditing(commit: false)
        session.perform(.undo)
        #expect(session.strokes.isEmpty)
    }
}

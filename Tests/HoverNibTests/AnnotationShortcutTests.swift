import AppKit
import Carbon.HIToolbox
import Testing
@testable import HoverNib

@MainActor
struct AnnotationShortcutTests {
    private func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [], repeated: Bool = false,
                     type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: repeated, keyCode: UInt16(code)))
    }

    @Test func recordingConflictsCancellationAndResets() throws {
        _ = NSApplication.shared
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let global = try #require(Shortcut(code: kVK_ANSI_J, modifiers: [.control, .option]))
        global.save(to: defaults)
        let hotKey = HotKey(defaults: defaults) {}
        let shortcuts = AnnotationShortcuts(defaults: defaults, global: global)
        let info = InfoPanel(hotKey: hotKey, record: true, shortcuts: shortcuts) {}
        defer { info.close() }
        let surface = try #require(NSApp.windows.first { $0.delegate === info }?.contentView)
        let row = try #require(surface.subviews.compactMap { $0 as? ToolShortcutRow }
            .first { $0.key.accessibilityLabel() == "椭圆快捷键" })
        let point = row.convert(CGPoint(x: row.key.frame.midX, y: row.key.frame.midY), to: surface)
        #expect(surface.hitTest(point) === row.key)
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        row.key.mouseDown(with: click)
        #expect(info.recording == .tool(.ellipse))
        info.handle(try key(kVK_ANSI_2))
        #expect(surface.subviews.contains { ($0 as? NSTextField)?.stringValue.contains("「框选」已使用") == true })
        info.globalShortcutPressed()
        info.handle(try key(kVK_ANSI_J, [.option, .control]))
        info.handle(try key(kVK_ANSI_C, .command))
        info.handle(try key(kVK_ANSI_O, repeated: true))
        #expect(info.recording == .tool(.ellipse))
        #expect(shortcuts[.tool(.ellipse)].display == "5")
        info.handle(try key(kVK_Escape))
        #expect(info.recording == nil && surface.window?.delegate === info)

        #expect(row.key.accessibilityPerformPress())
        info.handle(try key(kVK_ANSI_O, [.control, .capsLock]))
        #expect(info.recording == nil)
        #expect((row.key.subviews.first as? NSTextField)?.stringValue == "⌃O")
        let reloaded = AnnotationShortcuts(defaults: defaults, global: global)
        #expect(reloaded[.tool(.ellipse)].display == "⌃O")
        #expect(reloaded.owner(of: AnnotationKey(kVK_ANSI_5)) == nil)
        // 已分给标注的组合不能注册为全局键。
        info.handle(try key(kVK_ANSI_O, .control))
        #expect(surface.subviews.contains { ($0 as? NSTextField)?.stringValue.contains("「椭圆」已使用") == true })
        #expect(hotKey.shortcut == global && !hotKey.isRegistered)

        #expect(row.key.accessibilityPerformPress())
        info.handle(try key(kVK_Delete))
        #expect(shortcuts[.tool(.ellipse)].display == "5")
        let clear = try #require(surface.subviews.first { $0.accessibilityLabel() == "清空快捷键" })
        #expect(clear.accessibilityPerformPress())
        info.handle(try key(kVK_ANSI_D))
        #expect(shortcuts[.clear].display == "D")
        let reset = try #require(surface.subviews.compactMap { $0 as? NSButton }.first { $0.title == "恢复标注默认值" })
        reset.performClick(nil)
        let restored = AnnotationShortcuts(defaults: defaults, global: global)
        for action in Action.all {
            #expect(restored[action] == action.defaultKey)
            #expect(shortcuts[action] == action.defaultKey)
        }
        #expect(Shortcut.load(from: defaults) == global)
    }

    @Test func everyCommandRoundTrips() throws {
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let shortcuts = AnnotationShortcuts(defaults: defaults)
        for (action, code) in zip(Action.all, Shortcut.keys.keys.sorted()) {
            try #require(shortcuts.assign(AnnotationKey(code, .control), to: action, global: .standard) == nil)
        }
        let restored = AnnotationShortcuts(defaults: defaults)
        for action in Action.all {
            let binding = shortcuts[action]
            #expect(restored[action] == binding)
            #expect(try restored.action(for: key(binding.code, .control)) == action)
        }
    }

    @Test(arguments: [
        ["code": kVK_ANSI_5, "modifiers": 0],
        ["code": Int.max, "modifiers": 0],
        ["code": kVK_ANSI_D, "modifiers": -1],
        ["code": kVK_ANSI_C, "modifiers": Int(NSEvent.ModifierFlags.command.rawValue)],
        ["code": Shortcut.standard.code, "modifiers": Int(Shortcut.standard.modifiers.rawValue)]
    ])
    func invalidMappingRestoresOnlyAffectedKeys(badEntry: [String: Int]) throws {
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        // 框选回退到 2 后，借用 2 的箭头也要回退。独立改键及合法互换应保留。
        defaults.set(["tool.box": badEntry, "tool.arrow": ["code": kVK_ANSI_2, "modifiers": 0],
                      "thin": ["code": kVK_ANSI_7, "modifiers": 0],
                      "medium": ["code": kVK_ANSI_6, "modifiers": 0],
                      "clear": ["code": kVK_ANSI_D, "modifiers": 0]], forKey: "annotationShortcuts")
        let repaired = AnnotationShortcuts(defaults: defaults)
        #expect(repaired[.thin] == Action.medium.defaultKey)
        #expect(repaired[.medium] == Action.thin.defaultKey)
        #expect(repaired[.clear] == AnnotationKey(kVK_ANSI_D))
        #expect(repaired[.tool(.box)] == Action.tool(.box).defaultKey)
        #expect(repaired[.tool(.arrow)] == Action.tool(.arrow).defaultKey)
        #expect(repaired[.tool(.ellipse)] == Action.tool(.ellipse).defaultKey)
        for action in Action.all { #expect(repaired.owner(of: repaired[action]) == action) }
    }

    @Test func duplicateCustomKeysKeepTheFirstOwnerAndUnrelatedBindings() throws {
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let duplicate = ["code": kVK_ANSI_E, "modifiers": 0]
        defaults.set(["tool.box": duplicate, "tool.ellipse": duplicate,
                      "increase": ["code": kVK_ANSI_Equal, "modifiers": 0]], forKey: "annotationShortcuts")
        let shortcuts = AnnotationShortcuts(defaults: defaults)
        #expect(shortcuts.owner(of: AnnotationKey(kVK_ANSI_E)) == .tool(.box))
        #expect(shortcuts.owner(of: AnnotationKey(kVK_ANSI_5)) == .tool(.ellipse))
        #expect(shortcuts.owner(of: AnnotationKey(kVK_ANSI_Equal)) == .increase)
        #expect(shortcuts.owner(of: AnnotationKey(kVK_ANSI_2)) == nil)
    }

    @Test func repeatCannotChangeCommandsDuringAPenStroke() throws {
        _ = NSApplication.shared
        let session = Session {}
        defer { session.stop() }
        let canvas = Canvas(screen: try #require(NSScreen.screens.first), session: session)
        try #require(session.shortcuts.assign(AnnotationKey(kVK_ANSI_2, .shift), to: .increase, global: .standard) == nil)
        session.begin(at: CGPoint(x: 10, y: 10), on: canvas)
        session.drag(to: CGPoint(x: 80, y: 70), constrained: true)
        #expect(try session.handle(key(kVK_ANSI_2, .shift)))
        #expect(try session.handle(key(kVK_ANSI_2, .shift, repeated: true)))
        #expect(session.width == 6)
        _ = session.handle(try key(kVK_Shift, type: .flagsChanged))
        #expect(try session.handle(key(kVK_ANSI_2, repeated: true)))
        #expect(session.tool == .pen && session.strokes.isEmpty)
        let end = CGPoint(x: 240, y: 200)
        session.endStroke(at: end, constrained: false)
        #expect(session.strokes.count == 1 && session.strokes.first?.bounds.contains(end) == true)
        _ = session.handle(try key(kVK_ANSI_2, type: .keyUp))
        #expect(try session.handle(key(kVK_ANSI_2)))
        // 反方向也一样，先按框选再补 Shift，自动重复不能开启增宽。
        #expect(try session.handle(key(kVK_ANSI_2, .shift, repeated: true)))
        #expect(session.tool == .box && session.width == 6)
    }

    @Test func releasingShiftCannotTurnRepeatedRedoIntoUndo() throws {
        _ = NSApplication.shared
        let session = Session {}
        defer { session.stop() }
        let canvas = Canvas(screen: try #require(NSScreen.screens.first), session: session)
        for _ in 0..<2 {
            session.begin(at: .zero, on: canvas)
            session.endStroke()
        }
        session.perform(.undo)
        session.perform(.undo)
        #expect(try session.handle(key(kVK_ANSI_Z, [.command, .shift])))
        #expect(session.strokes.count == 1)
        #expect(try session.handle(key(kVK_ANSI_Z, [.command, .shift], repeated: true)))
        #expect(session.strokes.count == 2)
        _ = session.handle(try key(kVK_Shift, .command, type: .flagsChanged))
        #expect(try session.handle(key(kVK_ANSI_Z, .command, repeated: true)))
        #expect(session.strokes.count == 2)
        _ = session.handle(try key(kVK_ANSI_Z, .command, type: .keyUp))
        #expect(try session.handle(key(kVK_ANSI_Z, .command)))
        #expect(session.strokes.count == 1)
    }

    @Test func repeatRequiresAnInitialMatchAndEndsWithKeyUpOrFocusLoss() throws {
        let session = Session {}
        defer { session.stop() }
        let code = kVK_ANSI_RightBracket
        #expect(try !session.handle(key(code, .option)))
        _ = session.handle(try key(code, repeated: true))
        #expect(session.width == 4)
        #expect(try session.handle(key(code)))
        _ = session.handle(try key(code, type: .keyUp))
        _ = session.handle(try key(code, repeated: true))
        #expect(session.width == 5)
        #expect(try session.handle(key(code)))
        session.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        _ = session.handle(try key(code, repeated: true))
        #expect(session.width == 6)
        #expect(try session.handle(key(kVK_ANSI_2)))
        _ = session.handle(try key(code, repeated: true))
        #expect(session.width == 6)
    }

    @Test func customKeysChangeActiveSessionAndPreserveShiftAndKeyUp() throws {
        _ = NSApplication.shared
        let shortcuts = AnnotationShortcuts()
        var exits = 0
        let session = Session(shortcuts: shortcuts) { exits += 1 }
        defer { session.stop() }
        let canvas = Canvas(screen: try #require(NSScreen.screens.first), session: session)
        session.attach(canvas)
        let changes: [(Action, Int)] = [
            (.tool(.ellipse), kVK_ANSI_O), (.color(.green), kVK_ANSI_F), (.thick, kVK_ANSI_T),
            (.decrease, kVK_ANSI_Minus), (.increase, kVK_ANSI_Equal), (.undo, kVK_ANSI_U),
            (.redo, kVK_ANSI_I), (.clear, kVK_ANSI_D), (.exit, kVK_ANSI_Q)
        ]
        for (action, code) in changes {
            try #require(shortcuts.assign(AnnotationKey(code), to: action, global: .standard) == nil)
        }
        try #require(shortcuts.assign(AnnotationKey(kVK_ANSI_H, .option), to: .peek, global: .standard) == nil)
        #expect(try !session.handle(key(kVK_ANSI_5)))
        #expect(try session.handle(key(kVK_ANSI_O, .shift)))
        #expect(session.tool == .ellipse)
        #expect(try session.handle(key(kVK_ANSI_F)))
        #expect(session.color == .green)
        #expect(try session.handle(key(kVK_ANSI_T)) && session.width == 8)
        #expect(try session.handle(key(kVK_ANSI_Minus)) && session.width == 7)
        #expect(try session.handle(key(kVK_ANSI_Equal)) && session.width == 8)
        session.begin(at: .zero, on: canvas)
        session.drag(to: CGPoint(x: 60, y: 40), constrained: false)
        #expect(try session.handle(key(kVK_ANSI_O, repeated: true)))
        #expect(session.strokes.isEmpty)
        session.endStroke()
        #expect(try !session.handle(key(kVK_ANSI_Z, .command)))
        #expect(try session.handle(key(kVK_ANSI_U)) && session.strokes.isEmpty)
        #expect(try session.handle(key(kVK_ANSI_I)) && session.strokes.count == 1)
        #expect(try !session.handle(key(kVK_Space)))
        #expect(try session.handle(key(kVK_ANSI_H, .option)) && session.isPeeking)
        #expect(try session.handle(key(kVK_ANSI_H, type: .keyUp)) && !session.isPeeking)
        #expect(try session.handle(key(kVK_ANSI_D)) && session.strokes.isEmpty)
        #expect(try session.handle(key(kVK_ANSI_Q, repeated: true)) && exits == 0)
        #expect(try session.handle(key(kVK_ANSI_Q)) && exits == 1)
        #expect(try session.handle(key(kVK_Escape)) && exits == 2)
    }

    @Test func customKeysPassThroughTextAndComposition() throws {
        _ = NSApplication.shared
        let shortcuts = AnnotationShortcuts()
        var exits = 0
        let session = Session(shortcuts: shortcuts) { exits += 1 }
        defer { session.stop() }
        try #require(shortcuts.assign(AnnotationKey(kVK_ANSI_U), to: .undo, global: .standard) == nil)
        try #require(shortcuts.assign(AnnotationKey(kVK_ANSI_I), to: .exit, global: .standard) == nil)
        let screen = try #require(NSScreen.screens.first)
        let canvas = try #require(session.rebuildCanvases(on: [screen]))
        session.perform(.tool(.text))
        session.begin(at: CGPoint(x: screen.frame.midX, y: screen.frame.midY), on: canvas)
        let editor = try #require(canvas.window?.firstResponder as? InlineEditor)
        let range = NSRange(location: NSNotFound, length: 0)
        editor.insertText("标注", replacementRange: range)
        #expect(try !session.handle(key(kVK_ANSI_U)))
        #expect(try session.handle(key(kVK_ANSI_Z, .command)))
        #expect(editor.string.isEmpty)
        #expect(try session.handle(key(kVK_ANSI_Z, [.command, .shift])))
        #expect(editor.string == "标注")
        editor.setMarkedText("bi", selectedRange: NSRange(location: 2, length: 0), replacementRange: range)
        for code in [kVK_ANSI_U, kVK_ANSI_I, kVK_ANSI_5, kVK_Return, kVK_Space] {
            #expect(try !session.handle(key(code)))
        }
        #expect(editor.hasMarkedText() && exits == 0)
        #expect(try session.handle(key(kVK_Escape)) && exits == 0)
        #expect(try session.handle(key(kVK_Escape)) && exits == 1)
    }

    @Test func explicitShiftAndReusedKeysDoNotOverrideEachOther() throws {
        let shortcuts = AnnotationShortcuts()
        let session = Session(shortcuts: shortcuts) {}
        defer { session.stop() }
        #expect(try session.handle(key(kVK_ANSI_2, .shift)))
        #expect(session.tool == .box)
        try #require(shortcuts.assign(AnnotationKey(kVK_ANSI_2, .shift), to: .tool(.ellipse), global: .standard) == nil)
        #expect(try session.handle(key(kVK_ANSI_2, .shift)))
        #expect(session.tool == .ellipse)
        #expect(try session.handle(key(kVK_ANSI_2)))
        #expect(session.tool == .box)
        // 移走默认键后可将其分给其他命令。单项恢复遇到占用时不得抢走键位。
        try #require(shortcuts.assign(AnnotationKey(kVK_ANSI_5), to: .tool(.pen), global: .standard) == nil)
        #expect(shortcuts.assign(Action.tool(.ellipse).defaultKey, to: .tool(.ellipse), global: .standard) != nil)
        #expect(try session.handle(key(kVK_ANSI_5)))
        #expect(session.tool == .pen)
        #expect(try session.handle(key(kVK_ANSI_2, .shift)))
        #expect(session.tool == .ellipse)
    }
}

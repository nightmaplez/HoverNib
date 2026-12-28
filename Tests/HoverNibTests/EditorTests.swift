import AppKit
import Carbon.HIToolbox
import Testing
@testable import HoverNib

@MainActor
struct EditorTests {
    // 真实的非激活面板和 TextKit 文本系统，窗口不排序到桌面，不切换系统输入源。
    private func withCanvas(on screen: NSScreen, session: Session,
                            _ body: (Canvas, Panel) throws -> Void) rethrows {
        let window = Panel(frame: screen.frame, levelOffset: 0, takesKeys: true, shadow: false)
        let canvas = Canvas(screen: screen, session: session)
        window.contentView = canvas
        window.makeFirstResponder(canvas)
        session.attach(canvas)
        session.perform(.tool(.text))
        defer {
            session.stop()
            window.contentView = nil
            window.close()
        }
        try body(canvas, window)
    }

    private func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [], repeated: Bool = false,
                     type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                      timestamp: 0, windowNumber: 0, context: nil,
                                      characters: "", charactersIgnoringModifiers: "",
                                      isARepeat: repeated, keyCode: UInt16(code)))
    }

    private var selection: NSRange { NSRange(location: NSNotFound, length: 0) }

    @Test func spacePassesThroughDuringEditingAndComposition() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        try withCanvas(on: screen, session: session) { canvas, window in
            let point = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
            session.begin(at: point, on: canvas)
            let first = try #require(window.firstResponder as? InlineEditor)
            first.insertText("已提交", replacementRange: selection)
            first.insertNewline(nil)
            let layer = try #require(canvas.layer?.sublayers?.first { $0 is InkLayer })
            let down = try key(kVK_Space), up = try key(kVK_Space, type: .keyUp)
            #expect(session.handle(down))
            #expect(layer.isHidden)
            session.begin(at: point, on: canvas)
            #expect(canvas.subviews.isEmpty)
            #expect(session.handle(up))
            session.begin(at: point, on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            let events = [down, try key(kVK_Space, repeated: true), up]
            @MainActor func expectPassThrough() {
                for event in events {
                    #expect(!session.handle(event))
                    #expect(!layer.isHidden)
                }
            }
            expectPassThrough()
            editor.setMarkedText("bi", selectedRange: NSRange(location: 2, length: 0), replacementRange: selection)
            expectPassThrough()
            #expect(editor.hasMarkedText() && editor.string == "bi")
            #expect(window.firstResponder === editor)
        }
    }

    @Test func compositionOwnsToolKeysAndReturn() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        try withCanvas(on: screen, session: session) { canvas, window in
            session.begin(at: screen.frame.origin, on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: selection)
            for code in [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_R, kVK_ANSI_Y,
                         kVK_ANSI_B, kVK_ANSI_G, kVK_ANSI_W, kVK_ANSI_C, kVK_Return, kVK_ANSI_LeftBracket] {
                let event = try key(code)
                #expect(!session.handle(event))
            }
            #expect(session.tool == .text && session.color == .red)
            session.adjust(by: 4)
            session.perform(.color(.blue))
            #expect(editor.font?.pointSize == 36)
            #expect(editor.hasMarkedText())
            editor.insertText("中文 rybgwc 1234", replacementRange: selection)
            #expect(!editor.hasMarkedText())
            #expect(editor.string == "中文 rybgwc 1234")
            editor.insertNewline(nil)
            #expect(window.firstResponder === canvas)
            #expect(editor.superview == nil)
            #expect(editor.session == nil)
        }
    }

    @Test func escapeCancelsMarkedTextThenExits() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        var exits = 0
        let session = Session { exits += 1 }
        try withCanvas(on: screen, session: session) { canvas, window in
            session.begin(at: screen.frame.origin, on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            editor.setMarkedText("bi", selectedRange: NSRange(location: 2, length: 0), replacementRange: selection)
            let escape = try key(kVK_Escape)
            let repeated = try key(kVK_Escape, repeated: true)
            #expect(session.handle(escape))
            #expect(!editor.hasMarkedText())
            #expect(editor.superview == nil)
            #expect(window.firstResponder === canvas)
            #expect(session.handle(repeated))
            #expect(exits == 0)
            #expect(session.handle(escape))
            #expect(exits == 1)
        }
    }

    @Test func blankClickAndUndoAreScopedToOneEdit() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let point = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        let session = Session {}
        try withCanvas(on: screen, session: session) { canvas, window in
            for i in 0..<6 {
                session.begin(at: point, on: canvas)
                let editor = try #require(window.firstResponder as? InlineEditor)
                let undo = try #require(editor.undoManager)
                #expect(!undo.canUndo)
                editor.insertText("示例 \(i)", replacementRange: selection)
                #expect(undo.canUndo)
                if i.isMultiple(of: 2) { session.begin(at: .zero, on: canvas) }
                else { editor.cancelOperation(nil) }
                #expect(!undo.canUndo)
                #expect(window.firstResponder === canvas)
                #expect(canvas.subviews.isEmpty)
            }
        }
    }

    @Test func originAndInsertionRectStayOnScreenWhenWrapping() throws {
        _ = NSApplication.shared
        let screens = NSScreen.screens
        try #require(!screens.isEmpty)
        for screen in screens {
            let session = Session {}
            try withCanvas(on: screen, session: session) { canvas, window in
                session.adjust(by: 100)
                let frame = screen.frame
                for point in [frame.origin, CGPoint(x: frame.maxX - 1, y: frame.maxY - 1)] {
                    session.begin(at: point, on: canvas)
                    let editor = try #require(window.firstResponder as? InlineEditor)
                    let text = String(repeating: "混排ABC", count: max(3, Int(frame.width / session.textSize / 2)))
                    editor.insertText(text, replacementRange: selection)
                    window.display()
                    #expect(canvas.bounds.contains(editor.frame))
                    #expect(frame.contains(editor.globalOrigin))
                    let caret = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
                    #expect(caret.height > 0)
                    #expect(frame.contains(CGPoint(x: caret.midX, y: caret.midY)))
                    let stroke = InkStroke(text: text, origin: editor.globalOrigin, color: session.color,
                                           size: session.textSize, maxWidth: editor.textLimit.width)
                    let group = InkLayer()
                    stroke.render(in: group)
                    let label = try #require(group.sublayers?.last as? CATextLayer)
                    #expect(label.isWrapped)
                    #expect(frame.contains(label.frame))
                    session.finishEditing(commit: true)
                }
            }
        }
    }
}

extension EditorTests {
    // 保留两笔已提交标注和一笔待重做标注。按钮走真实工具条的按下动作，不显示窗口。
    private func withDraftAndUndoButton(_ body: (Session, InlineEditor, NSView) throws -> Void) throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        try withCanvas(on: screen, session: session) { canvas, window in
            let center = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
            session.perform(.tool(.pen))
            for point in [screen.frame.origin, center, CGPoint(x: center.x + 20, y: center.y)] {
                session.begin(at: point, on: canvas)
                session.endStroke()
            }
            session.perform(.undo)
            try #require(session.strokes.count == 2)
            session.perform(.tool(.text))
            session.begin(at: center, on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            let toolbar = Toolbar(screen: screen)
            defer { toolbar.close() }
            toolbar.session = session
            let panel = try #require(NSApp.windows.first { $0 is Panel && $0.frame.size == DesignTokens.toolbarSize })
            let button = try #require(panel.contentView?.subviews.first { $0.accessibilityLabel() == "撤销" })
            try body(session, editor, button)
        }
    }

    // 测试在同一个事件中连续输入，显式把首段文字分到单独的撤销组。
    private func insertFirstEdit(_ text: String, into editor: InlineEditor) throws {
        let manager = try #require(editor.undoManager)
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        editor.insertText(text, replacementRange: selection)
        editor.breakUndoCoalescing()
        manager.endUndoGrouping()
        manager.groupsByEvent = true
    }

    private func expectDraftStyle(_ editor: InlineEditor, in session: Session) throws {
        let font = InkText.font(session.textSize), color = session.color.nsColor
        #expect(editor.font == font && editor.textColor == color)
        #expect(editor.typingAttributes[.font] as? NSFont == font)
        #expect(editor.typingAttributes[.foregroundColor] as? NSColor == color)
        let text = try #require(editor.textStorage)
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, _ in
            #expect(attributes[.font] as? NSFont == font)
            #expect(attributes[.foregroundColor] as? NSColor == color)
        }
    }

    @Test func redoUsesCurrentSizeForPreviewAndHeightLimit() throws {
        _ = NSApplication.shared
        final class Screen: NSScreen {
            override var frame: CGRect { CGRect(x: 0, y: 0, width: 1440, height: 1107) }
            override var visibleFrame: CGRect { frame }
        }
        let screen = Screen()
        let session = Session {}
        try withCanvas(on: screen, session: session) { canvas, window in
            session.begin(at: screen.frame.origin, on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            let text = Array(repeating: "A", count: 33).joined(separator: "\n")
            editor.insertText(text, replacementRange: selection)
            try #require(session.textSize == 28 && !editor.exceedsScreen)
            session.perform(.undo)
            try #require(editor.string.isEmpty)
            session.adjust(by: 1)
            #expect(session.handle(try key(kVK_ANSI_Z, [.command, .shift])))
            #expect(editor.string == text && session.textSize == 30)
            try expectDraftStyle(editor, in: session)
            #expect(editor.exceedsScreen)
            #expect(!session.finishEditing(commit: true))
            #expect(session.strokes.isEmpty && window.firstResponder === editor)

            // 删掉前三行，保留重做恢复的其余文字，验证能以 30 pt 完整落字。
            editor.insertText("", replacementRange: NSRange(location: 0, length: 6))
            try expectDraftStyle(editor, in: session)
            try #require(!editor.exceedsScreen && session.finishEditing(commit: true))
            let group = try #require(canvas.layer?.sublayers?.first { $0 is InkLayer })
            let label = try #require(group.sublayers?.last as? CATextLayer)
            let result = try #require(label.string as? NSAttributedString)
            #expect(result.string == String(text.dropFirst(6)))
            #expect(result.attribute(.font, at: 0, effectiveRange: nil) as? NSFont == InkText.font(30))
            #expect(screen.frame.contains(label.frame))
        }
    }

    @Test func redoUsesCurrentColorForPreviewAndCommitAfterRebuild() throws {
        _ = NSApplication.shared
        let screen = DraftScreen(try #require(NSScreen.screens.first))
        let session = Session {}
        defer { session.stop() }
        let canvas = try #require(session.rebuildCanvases(on: [screen]))
        session.perform(.tool(.text))
        session.begin(at: screen.frame.origin, on: canvas)
        let editor = try #require(canvas.window?.firstResponder as? InlineEditor)
        let history = try #require(editor.undoManager)
        editor.insertText("text", replacementRange: selection)
        history.undo()
        try #require(editor.string.isEmpty)
        session.perform(.color(.blue))
        screen.inset = 8
        let replacement = try #require(session.rebuildCanvases(on: [screen]))
        try #require(replacement.window?.firstResponder === editor && history.canRedo)
        try expectDraftStyle(editor, in: session)
        history.redo()
        #expect(editor.string == "text" && session.color == .blue)
        try expectDraftStyle(editor, in: session)
        let preview = try #require(editor.textColor)
        try #require(session.finishEditing(commit: true))
        let group = try #require(replacement.layer?.sublayers?.first { $0 is InkLayer })
        let label = try #require(group.sublayers?.last as? CATextLayer)
        let result = try #require(label.string as? NSAttributedString)
        #expect(result.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == preview)
    }

    @Test func undoRestylesTextRestoredInTheMiddleOfADraft() throws {
        try withDraftAndUndoButton { session, editor, button in
            try insertFirstEdit("text", into: editor)
            editor.setSelectedRange(NSRange(location: 1, length: 2))
            editor.deleteBackward(nil)
            session.adjust(by: 1)
            session.perform(.color(.green))
            #expect(button.accessibilityPerformPress())
            #expect(editor.string == "text")
            try expectDraftStyle(editor, in: session)
            #expect(session.handle(try key(kVK_ANSI_Z, [.command, .shift])))
            #expect(editor.string == "tt" && session.strokes.count == 2)
        }
    }

    @Test func undoStaysInEmptyDraftUntilEditingEnds() throws {
        let undo = try key(kVK_ANSI_Z, .command)
        let redo = try key(kVK_ANSI_Z, [.command, .shift])
        try withDraftAndUndoButton { session, editor, button in
            let first = session.strokes[0], last = session.strokes[1]
            #expect(button.accessibilityPerformPress())
            #expect(session.handle(undo))
            #expect(session.handle(redo))
            #expect(editor.window?.firstResponder === editor)
            #expect(session.strokes.count == 2 && session.strokes.last === last)

            editor.insertText("一笔", replacementRange: selection)
            #expect(session.handle(redo))
            #expect(session.handle(undo))
            #expect(editor.string.isEmpty)
            #expect(button.accessibilityPerformPress())
            #expect(session.handle(redo))
            #expect(editor.string == "一笔")
            editor.selectAll(nil)
            editor.deleteBackward(nil)
            #expect(editor.string.isEmpty)
            #expect(button.accessibilityPerformPress())
            #expect(editor.string == "一笔")
            #expect(session.strokes.count == 2 && session.strokes.last === last)

            editor.cancelOperation(nil)
            #expect(session.handle(redo))
            #expect(session.strokes.count == 3)
            #expect(button.accessibilityPerformPress())
            #expect(session.strokes.count == 2 && session.strokes.last === last)
            #expect(button.accessibilityPerformPress())
            #expect(session.strokes.count == 1 && session.strokes.last === first)
            #expect(session.handle(undo))
            #expect(session.strokes.isEmpty)
        }
    }

    @Test func compositionDoesNotConsumePendingRedo() throws {
        let undo = try key(kVK_ANSI_Z, .command)
        let redo = try key(kVK_ANSI_Z, [.command, .shift])
        try withDraftAndUndoButton { session, editor, _ in
            let manager = try #require(editor.undoManager)
            editor.insertText("中", replacementRange: selection)
            #expect(session.handle(undo))
            // 避免组字本身清空重做记录，确保快捷键确实有可重做的文字。
            manager.disableUndoRegistration()
            editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: selection)
            manager.enableUndoRegistration()
            try #require(editor.hasMarkedText() && manager.canRedo)
            #expect(session.handle(undo))
            #expect(session.handle(redo))
            #expect(manager.canRedo)
            #expect(editor.hasMarkedText() && editor.string == "zhong")
            #expect(session.strokes.count == 2)
            editor.cancelOperation(nil)
            #expect(session.handle(redo))
            #expect(session.strokes.count == 3)
        }
    }

    @Test func undoAndRedoPreserveCompositionUntilConfirmation() throws {
        let undo = try key(kVK_ANSI_Z, .command)
        let redo = try key(kVK_ANSI_Z, [.command, .shift])
        try withDraftAndUndoButton { session, editor, button in
            try insertFirstEdit("输入", into: editor)
            editor.setMarkedText("zho", selectedRange: NSRange(location: 3, length: 0), replacementRange: selection)
            session.adjust(by: 1)
            session.perform(.color(.blue))
            try expectDraftStyle(editor, in: session)
            editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: selection)
            let marked = editor.markedRange(), caret = editor.selectedRange()
            try #require(editor.hasMarkedText())
            try expectDraftStyle(editor, in: session)
            #expect(button.accessibilityPerformPress())
            #expect(session.handle(undo))
            #expect(session.handle(redo))
            #expect(editor.window?.firstResponder === editor)
            #expect(editor.string == "输入zhong")
            #expect(editor.markedRange() == marked && editor.selectedRange() == caret)
            #expect(session.strokes.count == 2)

            editor.insertText("中", replacementRange: selection)
            #expect(!editor.hasMarkedText())
            #expect(editor.string == "输入中")
            try expectDraftStyle(editor, in: session)
            #expect(button.accessibilityPerformPress())
            #expect(editor.string == "输入")
            #expect(session.handle(redo))
            #expect(editor.string == "输入中")
            try expectDraftStyle(editor, in: session)
            #expect(session.handle(undo))
            #expect(editor.string == "输入")
            #expect(editor.window?.firstResponder === editor)
            #expect(session.strokes.count == 2)
        }
    }

    @Test func undoAndRedoRefitOversizeDraftBeforeCommit() throws {
        let undo = try key(kVK_ANSI_Z, .command)
        let redo = try key(kVK_ANSI_Z, [.command, .shift])
        try withDraftAndUndoButton { session, editor, button in
            let manager = try #require(editor.undoManager)
            let window = try #require(editor.window)
            let short = "第一行\n第二行"
            let extra = String(repeating: "\n更多", count: Int(editor.textLimit.height / 20))
            try insertFirstEdit(short, into: editor)
            let height = editor.frame.height
            editor.insertText(extra, replacementRange: selection)
            try #require(editor.exceedsScreen)
            #expect(!session.finishEditing(commit: true))
            #expect(button.accessibilityPerformPress())
            #expect(editor.string == short && !editor.exceedsScreen)
            #expect(editor.frame.height == height)
            #expect(session.handle(redo))
            #expect(editor.string == short + extra && editor.exceedsScreen)
            window.display()
            let caret = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
            #expect(caret.height > 0 && window.frame.contains(caret))
            #expect(!session.finishEditing(commit: true))
            #expect(editor.window?.firstResponder === editor)
            #expect(session.strokes.count == 2)
            #expect(session.handle(undo))
            #expect(editor.string == short && !editor.exceedsScreen)
            manager.redo()
            #expect(editor.exceedsScreen)
            manager.undo()
            #expect(!editor.exceedsScreen && editor.frame.height == height)
            #expect(manager.canRedo)
            #expect(session.finishEditing(commit: true))
            #expect(!manager.canUndo && !manager.canRedo)
            #expect(session.strokes.count == 3)
            #expect(button.accessibilityPerformPress())
            #expect(session.strokes.count == 2)
        }
    }
}

extension EditorTests {
    @Test func blankTextKeepsRedoAndCommittedTextReplacesIt() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        let redo = try key(kVK_ANSI_Z, [.command, .shift])
        try withCanvas(on: screen, session: session) { canvas, window in
            @MainActor func commit(_ text: String) throws {
                session.begin(at: screen.frame.origin, on: canvas)
                let editor = try #require(window.firstResponder as? InlineEditor)
                editor.insertText(text, replacementRange: selection)
                try #require(session.finishEditing(commit: true))
            }
            try commit("原标注")
            weak var original: InkStroke?
            original = session.strokes.last
            session.perform(.undo)
            try commit(" \n ")
            #expect(session.strokes.isEmpty)
            #expect(session.handle(redo))
            #expect(session.strokes.count == 1 && session.strokes.last === original)
            let group = try #require(canvas.layer?.sublayers?.first { $0 is InkLayer })
            let label = try #require(group.sublayers?.last as? CATextLayer)
            #expect((label.string as? NSAttributedString)?.string == "原标注")

            session.perform(.undo)
            try commit("新标注")
            #expect(original == nil)
            #expect(session.handle(redo))
            #expect(session.strokes.count == 1)
        }
    }

    @Test(arguments: [1, 2])
    func toolbarFitsAboveOrBelowOnNegativeScreen(scale: Int) throws {
        let pixel = 1 / CGFloat(scale)
        let area = CGRect(x: -1920, y: -380, width: 1920, height: 1024)
        let size = DesignTokens.toolbarSize
        let frame = CGRect(origin: CGPoint(x: -1200 + pixel, y: area.midY), size: size)
        for edge in [CGRectEdge.maxYEdge, .minYEdge] {
            for gap in [-pixel, 0, pixel] {
                let (space, editor) = area.divided(atDistance: size.height + gap, from: edge)
                let origin = Toolbar.position(for: frame, clearOf: editor, in: area)
                if gap < 0 {
                    #expect(origin == nil)
                    continue
                }
                let moved = CGRect(origin: try #require(origin), size: size)
                #expect(space.contains(moved))
                #expect(moved.minX == frame.minX)
                #expect(moved.minY == moved.minY.rounded())
            }
        }
    }

    @Test func toolbarMovesOnlyForActualOverlap() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let toolbar = Toolbar(screen: screen)
        defer { toolbar.close() }
        let panel = try #require(NSApp.windows.first { $0 is Panel && $0.frame.size == DesignTokens.toolbarSize })
        let original = panel.frame
        for rect in [original.offsetBy(dx: 0, dy: original.height),
                     original.offsetBy(dx: original.width, dy: 0),
                     original.offsetBy(dx: screen.frame.width, dy: 0)] {
            toolbar.avoid(editor: rect)
            #expect(panel.frame == original)
        }
        let overlap = original.offsetBy(dx: 0, dy: original.height - 0.5)
        toolbar.avoid(editor: overlap)
        let temporary = panel.frame
        #expect(temporary.minY >= overlap.maxY)
        #expect(screen.visibleFrame.contains(temporary))
        #expect(!panel.ignoresMouseEvents && panel.alphaValue == 1)
        toolbar.avoid(editor: overlap)
        #expect(panel.frame == temporary)
        toolbar.avoid(editor: nil)
        #expect(panel.frame == original)

        panel.setFrameOrigin(temporary.origin)
        toolbar.avoid(editor: temporary)
        #expect(panel.frame.maxY <= temporary.minY)
        #expect(screen.visibleFrame.contains(panel.frame))
        toolbar.avoid(editor: nil)
        #expect(panel.frame == temporary)
    }

    // 只向隐藏面板的拖动区传递窗口坐标，不移动系统指针。
    private func dragGrip(_ panel: NSWindow, steps: [CGFloat], beforeRelease: () -> Void = {}) throws {
        let previous = NSCursor.current
        defer { previous.set() }
        let point = CGPoint(x: DesignTokens.inset + DesignTokens.gripWidth / 2, y: panel.frame.height / 2)
        let grip = try #require(panel.contentView?.hitTest(point))
        func mouse(_ type: NSEvent.EventType, dy: CGFloat = 0) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x, y: point.y + dy),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0))
        }
        grip.mouseDown(with: try mouse(.leftMouseDown))
        for dy in steps { grip.mouseDragged(with: try mouse(.leftMouseDragged, dy: dy)) }
        beforeRelease()
        grip.mouseUp(with: try mouse(.leftMouseUp))
    }

    @Test func toolbarRemembersOnlyCompletedGripMovesAcrossSessions() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let position = ToolbarPosition()
        let session = Session(toolbarPosition: position) {}
        let toolbar = session.makeToolbar(on: screen)
        defer { toolbar.close() }
        let panel = try #require(NSApp.windows.first { $0 is Panel && $0.frame.size == DesignTokens.toolbarSize })
        let original = panel.frame
        try dragGrip(panel, steps: [32, 40]) {
            #expect(panel.frame != original)
            #expect(position.frame(on: screen) == original)
        }
        let dropped = panel.frame
        #expect(dropped == original.offsetBy(dx: 0, dy: 72))
        #expect(position.frame(on: screen) == dropped)

        toolbar.avoid(editor: dropped)
        let temporary = panel.frame
        try #require(temporary != dropped)
        toolbar.avoid(CGPoint(x: temporary.midX, y: temporary.midY))
        #expect(panel.ignoresMouseEvents && position.frame(on: screen) == dropped)
        toolbar.avoid(nil)
        #expect(!panel.ignoresMouseEvents && position.frame(on: screen) == dropped)
        // 临时避让时单击、贴边拖不动或拖回原点，都不能把临时位置记为落点。
        for steps: [CGFloat] in [[], [0], [20], [-40, 40]] {
            try dragGrip(panel, steps: steps)
            #expect(panel.frame == temporary)
            #expect(position.frame(on: screen) == dropped)
        }
        toolbar.avoid(editor: nil)
        #expect(panel.frame == dropped)

        let next = Session(toolbarPosition: position) {}
        let restored = next.makeToolbar(on: screen)
        defer { restored.close() }
        let reopened = try #require(NSApp.windows.first { $0 is Panel && $0 !== panel && $0.frame.size == DesignTokens.toolbarSize })
        #expect(!reopened.isVisible && reopened.frame == dropped)
    }

    // 单独接入隐藏工具条的避让回调，避免启动整个标注会话或在桌面显示字号提示。
    private func withToolbarDraft(position: ToolbarPosition = ToolbarPosition(),
                                  _ body: (Session, InlineEditor, NSWindow) throws -> Void) throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session(toolbarPosition: position) {}
        let toolbar = session.makeToolbar(on: screen)
        defer { toolbar.close() }
        session.avoidEditor = toolbar.avoid(editor:)
        let panel = try #require(NSApp.windows.first { $0 is Panel && $0.frame.size == DesignTokens.toolbarSize })
        let original = panel.frame
        try withCanvas(on: screen, session: session) { canvas, window in
            session.begin(at: CGPoint(x: original.midX, y: original.maxY + 48), on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            #expect(panel.frame == original)
            try body(session, editor, panel)
        }
    }

    @Test(arguments: [false, true])
    func toolbarAvoidsPastedLinesThroughUndoAndCommit(dragBeforeCommit: Bool) throws {
        let position = ToolbarPosition()
        try withToolbarDraft(position: position) { session, editor, panel in
            let original = panel.frame, anchor = editor.anchor
            let screen = try #require(panel.screen)
            let window = try #require(editor.window)
            let viewport = try #require(editor.enclosingScrollView)
            let undo = try #require(panel.contentView?.subviews.first { $0.accessibilityLabel() == "撤销" })
            let text = "第一行\n第二行\n第三行\n第四行"
            editor.insertText(text, replacementRange: selection)
            let visible = window.convertToScreen(viewport.frame)
            try #require(original.intersects(visible))
            let temporary = panel.frame
            #expect(temporary.minY >= visible.maxY)
            #expect(editor.anchor == anchor && window.firstResponder === editor)
            #expect(!panel.ignoresMouseEvents)
            #expect(undo.accessibilityPerformPress())
            #expect(editor.string.isEmpty)
            #expect(!original.intersects(window.convertToScreen(viewport.frame)))
            #expect(panel.frame == temporary)
            #expect(session.handle(try key(kVK_ANSI_Z, [.command, .shift])))
            #expect(editor.string == text && panel.frame == temporary)
            #expect(position.frame(on: screen) == original)
            if dragBeforeCommit {
                try dragGrip(panel, steps: [-40])
                #expect(panel.frame == temporary.offsetBy(dx: 0, dy: -40))
            }
            let expected = dragBeforeCommit ? panel.frame : original
            #expect(session.finishEditing(commit: true))
            #expect(session.strokes.count == 1)
            #expect(panel.frame == expected)
            #expect(position.frame(on: screen) == expected)
        }
    }

    @Test func droppingBackAtTheAvoidancePositionKeepsItAfterEditing() throws {
        let position = ToolbarPosition()
        try withToolbarDraft(position: position) { session, editor, panel in
            let screen = try #require(panel.screen)
            let original = panel.frame
            editor.insertText("一\n二\n三\n四", replacementRange: selection)
            let temporary = panel.frame
            try #require(temporary != original)

            try dragGrip(panel, steps: [-40])
            #expect(panel.frame == temporary.offsetBy(dx: 0, dy: -40))
            #expect(position.frame(on: screen) == panel.frame)
            try dragGrip(panel, steps: [40])
            #expect(panel.frame == temporary)
            #expect(session.finishEditing(commit: true))
            #expect(panel.frame == temporary)
            #expect(position.frame(on: screen) == temporary)
        }
    }

    @Test func toolbarAvoidsLargerMarkedTextAndRestoresOnEscape() throws {
        try withToolbarDraft { session, editor, panel in
            let original = panel.frame
            editor.insertText("输入\n第二行", replacementRange: selection)
            editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: selection)
            let marked = editor.markedRange(), caret = editor.selectedRange()
            #expect(panel.frame == original)
            session.adjust(by: 12)
            let window = try #require(editor.window)
            let visible = window.convertToScreen(try #require(editor.enclosingScrollView).frame)
            #expect(original.intersects(visible) && !panel.frame.intersects(visible))
            #expect(editor.hasMarkedText() && editor.markedRange() == marked)
            #expect(editor.selectedRange() == caret && window.firstResponder === editor)
            #expect(session.handle(try key(kVK_Escape)))
            #expect(panel.frame == original && session.strokes.isEmpty)
        }
    }

    @Test func oversizeDraftKeepsToolbarUsableAndRespectsDragging() throws {
        try withToolbarDraft { session, editor, panel in
            let original = panel.frame
            let undo = try #require(panel.contentView?.subviews.first { $0.accessibilityLabel() == "撤销" })
            let extra = String(repeating: "\n更多", count: Int(editor.textLimit.height / 20))
            editor.insertText(extra, replacementRange: selection)
            try #require(editor.exceedsScreen)
            #expect(panel.frame == original && !panel.ignoresMouseEvents)
            #expect(undo.accessibilityPerformPress())
            #expect(editor.string.isEmpty)

            try insertFirstEdit("一\n二\n三\n四", into: editor)
            let temporary = panel.frame
            try #require(temporary != original)
            editor.insertText(extra, replacementRange: selection)
            #expect(!session.finishEditing(commit: true))
            #expect(panel.frame == temporary && !panel.ignoresMouseEvents)
            // 与拖动区一样直接改变面板原点，后续撤销重排和结束编辑均应尊重新位置。
            panel.setFrameOrigin(CGPoint(x: original.minX, y: original.midY + 32))
            let dragged = panel.frame
            #expect(undo.accessibilityPerformPress())
            #expect(!editor.exceedsScreen && editor.window?.firstResponder === editor)
            #expect(!panel.frame.intersects(dragged))
            editor.cancelOperation(nil)
            #expect(panel.frame == dragged)
        }
    }
}

extension EditorTests {
    private final class MenuScreen: NSScreen {
        var height: CGFloat = 1000
        var menuHeight: CGFloat = 24
        override var frame: CGRect { CGRect(x: -1440, y: 900 - height, width: 1440, height: height) }
        override var visibleFrame: CGRect {
            // 底部留给 Dock 的 48 pt 仍可标注。
            CGRect(x: frame.minX, y: frame.minY + 48, width: frame.width, height: height - menuHeight - 48)
        }
    }

    @Test(arguments: [true, false])
    func topEdgeTextClearsOnlyTheVisibleMenuBar(menuVisible: Bool) throws {
        _ = NSApplication.shared
        let screen = MenuScreen()
        screen.menuHeight = menuVisible ? 24 : 0
        let session = Session {}
        try withCanvas(on: screen, session: session) { canvas, window in
            #expect(canvas.screenFrame == screen.frame && window.frame == screen.frame)
            session.adjust(by: -8)
            session.begin(at: CGPoint(x: screen.frame.midX, y: 874), on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            let content = "第一行\n第二行\n第三行\n第四行\n第五行"
            editor.insertText(content, replacementRange: selection)
            window.display()
            let preview = window.convertToScreen(try #require(editor.enclosingScrollView).frame)
            #expect(session.textSize == 12 && !editor.exceedsScreen)
            #expect(preview.maxY == screen.visibleFrame.maxY - 4)
            try #require(session.finishEditing(commit: true))
            let group = try #require(canvas.layer?.sublayers?.first { $0 is InkLayer })
            let label = try #require(group.sublayers?.last as? CATextLayer)
            #expect((label.string as? NSAttributedString)?.string == content)
            #expect(label.frame.maxY <= screen.visibleFrame.maxY)
            #expect(preview.contains(label.frame))
        }
    }

    @Test func menuBarCanPreventCommitUntilTheWholeDraftFits() throws {
        _ = NSApplication.shared
        let screen = MenuScreen()
        let content = Array(repeating: "A", count: 60).joined(separator: "\n")
        // 按系统字体实测高度选择屏高，隐藏菜单栏后刚好能放下整篇草稿和内边距。
        screen.height = InkText.measure(content, font: InkText.font(12), width: screen.frame.width).height + 24
        let session = Session {}
        defer { session.stop() }
        let canvas = try #require(session.rebuildCanvases(on: [screen]))
        session.perform(.tool(.text))
        session.adjust(by: -8)
        session.begin(at: CGPoint(x: screen.frame.midX, y: 874), on: canvas)
        let editor = try #require(canvas.window?.firstResponder as? InlineEditor)
        editor.insertText(content, replacementRange: selection)
        #expect(editor.exceedsScreen)
        #expect(!session.finishEditing(commit: true))
        try #require(session.strokes.isEmpty && canvas.window?.firstResponder === editor)
        screen.menuHeight = 0
        let replacement = try #require(session.rebuildCanvases(on: [screen]))
        #expect(replacement.window?.firstResponder === editor && editor.string == content)
        #expect(!editor.exceedsScreen)
        #expect(session.finishEditing(commit: true) && session.strokes.count == 1)
    }

    @Test func pastedLinesRemainInsideTheScreenAfterCommit() throws {
        _ = NSApplication.shared
        let screens = NSScreen.screens
        try #require(!screens.isEmpty)
        for screen in screens {
            let session = Session {}
            try withCanvas(on: screen, session: session) { canvas, window in
                let anchor = CGPoint(x: screen.frame.maxX - 1, y: screen.frame.maxY - 1)
                for content in ["hello\nworld", "中文标注ABC\n第二行DEF", "123456789\r\n123456789"] {
                    session.begin(at: anchor, on: canvas)
                    let editor = try #require(window.firstResponder as? InlineEditor)
                    editor.insertText(content, replacementRange: selection)
                    window.display()
                    let preview = try #require(editor.enclosingScrollView).frame
                    #expect(canvas.bounds.contains(preview))
                    #expect(session.finishEditing(commit: true))
                    let group = InkLayer()
                    try #require(session.strokes.last).render(in: group)
                    let label = try #require(group.sublayers?.last as? CATextLayer)
                    let string = try #require(label.string as? NSAttributedString)
                    #expect(string.string == content)
                    #expect(label.isWrapped)
                    #expect(label.frame.height > 50)
                    #expect(screen.frame.contains(label.frame))
                    #expect(window.convertToScreen(preview).contains(label.frame))
                    session.perform(.undo)
                }
            }
        }
    }

    @Test func tallTextScrollsAndRequiresACompleteFitBeforeCommit() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        var reported: CGRect?
        session.avoidEditor = { reported = $0 }
        try withCanvas(on: screen, session: session) { canvas, window in
            session.adjust(by: 100)
            let center = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
            session.begin(at: center, on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            let count = Int(ceil(screen.frame.width / 96) * ceil(screen.frame.height / 96))
            let content = String(repeating: "中", count: count) + "口"
            editor.insertText(content, replacementRange: selection)
            window.display()
            let viewport = try #require(editor.enclosingScrollView)
            #expect(editor.exceedsScreen)
            #expect(canvas.bounds.contains(viewport.frame))
            #expect(editor.frame.height > viewport.frame.height)
            #expect(reported == window.convertToScreen(viewport.frame))
            let caret = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
            #expect(caret.height > 90)
            #expect(screen.frame.contains(caret))
            #expect(!session.finishEditing(commit: true))
            #expect(reported != nil)
            session.begin(at: .zero, on: canvas)
            session.perform(.tool(.pen))
            #expect(session.tool == .text)
            #expect(session.strokes.isEmpty)
            #expect(window.firstResponder === editor)
            #expect(editor.string == content)
            session.adjust(by: -30)
            #expect(!editor.exceedsScreen)
            #expect(session.finishEditing(commit: true))
            #expect(reported == nil)
            let group = InkLayer()
            try #require(session.strokes.last).render(in: group)
            let label = try #require(group.sublayers?.last as? CATextLayer)
            let text = try #require(label.string as? NSAttributedString)
            #expect(text.string == content)
            #expect(screen.frame.contains(label.frame))
            #expect(window.firstResponder === canvas)
            #expect(canvas.subviews.isEmpty)
        }
    }

    @Test func increasingSizeKeepsTheTextLimitWarningDuringScrolling() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        defer { session.stop() }
        let canvas = try #require(session.rebuildCanvases(on: [screen]) { _, bar in
            bar.refresh(animated: false)
        })
        session.perform(.tool(.text))
        session.begin(at: screen.frame.origin, on: canvas)
        let editor = try #require(canvas.window?.firstResponder as? InlineEditor)
        let content = String(repeating: "一行\n", count: Int(screen.frame.height / 60)) + "末行"
        editor.insertText(content, replacementRange: selection)
        try #require(!editor.exceedsScreen)
        let previous = NSApp.windows
        session.adjust(by: 30)
        try #require(editor.exceedsScreen)
        let hint = try #require(NSApp.windows.first { $0 is Panel && !previous.contains($0) })
        #expect(!hint.isVisible)
        let title = try #require(hint.contentView?.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(title.stringValue.contains("文字超出屏幕"))
        session.adjust(by: 1)
        #expect(title.stringValue.contains("文字超出屏幕"))
        session.adjust(by: -31)
        #expect(!editor.exceedsScreen && title.stringValue == "字号")
    }

    @Test func oversizeDraftCanBeEditedOrCancelled() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        try withCanvas(on: screen, session: session) { canvas, window in
            session.begin(at: screen.frame.origin, on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            let content = String(repeating: "一行\n", count: Int(screen.frame.height / 60)) + "末行"
            editor.insertText(content, replacementRange: selection)
            #expect(!editor.exceedsScreen)
            session.adjust(by: 100)
            #expect(editor.exceedsScreen)
            editor.setMarkedText("bi", selectedRange: NSRange(location: 2, length: 0), replacementRange: selection)
            #expect(editor.hasMarkedText())
            let escape = try key(kVK_Escape)
            #expect(session.handle(escape))
            #expect(window.firstResponder === canvas)
            #expect(session.strokes.isEmpty && canvas.subviews.isEmpty)
        }
    }
}

extension EditorTests {
    @Test func lastGlyphSurvivesResizingAnOversizeDraft() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        try withCanvas(on: screen, session: session) { canvas, window in
            let count = Int(ceil(screen.frame.width / 96) * ceil(screen.frame.height / 96))
            var first: Data?
            for suffix in ["口", "大"] {
                session.adjust(by: 100)
                session.begin(at: screen.frame.origin, on: canvas)
                let editor = try #require(window.firstResponder as? InlineEditor)
                editor.insertText(String(repeating: "中", count: count) + suffix, replacementRange: selection)
                #expect(!session.finishEditing(commit: true))
                session.adjust(by: -24)
                #expect(session.finishEditing(commit: true))
                let stroke = try #require(session.strokes.last)
                let group = InkLayer()
                group.frame = CGRect(origin: .zero, size: screen.frame.size)
                group.bounds = screen.frame
                stroke.render(in: group)
                // 比较实际字形像素，防止字符串完整但底行仍被图层裁掉。
                let width = Int(screen.frame.width), height = Int(screen.frame.height)
                let context = try #require(CGContext(data: nil, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                group.render(in: context)
                let pixels = Data(bytes: try #require(context.data), count: height * width * 4)
                #expect(pixels.contains { $0 > 0 })
                if let first { #expect(first != pixels) }
                else { first = pixels }
                session.perform(.undo)
            }
        }
    }

    // 只改变可见区，面板保持隐藏，不调整系统 Dock 或显示器。
    private final class DraftScreen: NSScreen {
        let screen: NSScreen
        var inset: CGFloat = 0
        init(_ screen: NSScreen) { self.screen = screen }
        override var frame: CGRect { screen.frame }
        override var visibleFrame: CGRect { screen.visibleFrame.insetBy(dx: 0, dy: inset) }
    }

    @Test func visibleFrameChangesWaitForThePenToReachMouseUp() throws {
        _ = NSApplication.shared
        let screen = DraftScreen(try #require(NSScreen.screens.first))
        let session = Session {}
        defer { session.stop() }
        let canvas = try #require(session.rebuildCanvases(on: [screen]))
        let start = CGPoint(x: screen.frame.midX, y: screen.frame.midY)
        let end = CGPoint(x: start.x + 120, y: start.y)
        var appliedInsets = [CGFloat]()
        session.begin(at: start, on: canvas)
        session.drag(to: CGPoint(x: start.x + 40, y: start.y + 50), constrained: false)
        for inset: CGFloat in [8, 16] {
            screen.inset = inset
            let rebuilt = session.rebuildCanvases(on: [screen]) { _, _ in appliedInsets.append(inset) }
            #expect(rebuilt == nil && appliedInsets.isEmpty)
            #expect(canvas.window != nil && session.strokes.isEmpty)
        }
        session.drag(to: CGPoint(x: start.x + 80, y: start.y - 50), constrained: false)
        session.endStroke(at: end, constrained: false)
        try #require(session.strokes.count == 1)
        let group = InkLayer()
        session.strokes[0].render(in: group)
        let path = try #require((group.sublayers?.last as? CAShapeLayer)?.path)
        #expect(path.currentPoint == end)
        #expect(path.boundingBox.minY < start.y && path.boundingBox.maxY > start.y)
        // 只应用最新一次重排，重复通知不再触发重建。
        #expect(appliedInsets == [16])
        #expect(session.rebuildCanvases(on: [screen]) == nil)
    }

    @Test func visibleFrameChangesKeepDraftHistoryAndToolbarAvoidance() throws {
        _ = NSApplication.shared
        let screen = DraftScreen(try #require(NSScreen.screens.first))
        let position = ToolbarPosition()
        let session = Session(toolbarPosition: position) {}
        defer { session.stop() }
        let canvas = try #require(session.rebuildCanvases(on: [screen]))
        let bar = position.frame(on: screen)
        let point = CGPoint(x: bar.midX, y: bar.maxY + 48)
        let undo = try key(kVK_ANSI_Z, .command)
        let redo = try key(kVK_ANSI_Z, [.command, .shift])
        for _ in 0..<2 {
            session.begin(at: point, on: canvas)
            session.endStroke()
        }
        let strokes = session.strokes
        #expect(session.handle(undo))
        session.perform(.tool(.text))
        session.begin(at: point, on: canvas)
        let editor = try #require(canvas.window?.firstResponder as? InlineEditor)
        let history = try #require(editor.undoManager)
        try insertFirstEdit("第一行", into: editor)
        let extra = "\n第二行\n第三行\n第四行"
        editor.insertText(extra, replacementRange: selection)
        let range = NSRange(location: 4, length: 2)
        editor.setSelectedRange(range)
        #expect(session.rebuildCanvases(on: [screen]) == nil)
        func rebuild(inset: CGFloat) throws -> (NSWindow, NSWindow) {
            let previous = NSApp.windows
            screen.inset = inset
            let target = session.rebuildCanvases(on: [screen]) { window, toolbar in
                #expect(window.firstResponder is Canvas && editor.window == nil)
                toolbar.refresh(animated: false)
            }
            let window = try #require(target?.window)
            let toolbar = try #require(NSApp.windows.first {
                $0 is Panel && $0.frame.size == bar.size && !previous.contains($0)
            })
            #expect(!window.isVisible && !toolbar.isVisible)
            #expect(window.firstResponder === editor && editor.undoManager === history)
            return (window, toolbar)
        }

        let (replacement, moved) = try rebuild(inset: 8)
        #expect(canvas.window == nil)
        #expect(editor.string == "第一行" + extra && editor.selectedRange() == range)
        let visible = replacement.convertToScreen(try #require(editor.enclosingScrollView).frame)
        #expect(position.frame(on: screen).intersects(visible) && !moved.frame.intersects(visible))
        let height = editor.frame.height
        #expect(session.handle(undo))
        #expect(editor.string == "第一行" && editor.frame.height < height)
        let caret = editor.selectedRange()

        // 撤销后再重建，验证已有的重做组也跟随草稿。
        let (window, toolbar) = try rebuild(inset: 16)
        let original = position.frame(on: screen)
        #expect(toolbar.frame == original && editor.selectedRange() == caret)
        #expect(history.canUndo && history.canRedo)
        #expect(session.handle(redo))
        #expect(editor.string == "第一行" + extra && editor.frame.height == height)
        let viewport = window.convertToScreen(try #require(editor.enclosingScrollView).frame)
        #expect(original.intersects(viewport) && !toolbar.frame.intersects(viewport))
        #expect(session.handle(undo))
        #expect(session.handle(undo))
        #expect(editor.string.isEmpty)
        #expect(session.handle(undo))
        #expect(session.strokes.count == 1 && session.strokes.first === strokes.first)
        #expect(session.handle(try key(kVK_Escape)))
        #expect(toolbar.frame == original)
        #expect(!history.canUndo && !history.canRedo)
        #expect(session.handle(redo))
        #expect(session.strokes.count == 2 && session.strokes.last === strokes.last)
    }

    enum DraftEnd: CaseIterable { case commit, cancel, stop }

    @Test(arguments: DraftEnd.allCases)
    func rebuiltDraftReleasesEditorHistoryAndCanvases(end: DraftEnd) async throws {
        _ = NSApplication.shared
        let screen = DraftScreen(try #require(NSScreen.screens.first))
        let session = Session {}
        defer { session.stop() }
        weak var oldCanvas: Canvas?, newCanvas: Canvas?
        weak var draft: InlineEditor?
        weak var history: UndoManager?
        try autoreleasepool {
            let canvas = try #require(session.rebuildCanvases(on: [screen]))
            oldCanvas = canvas
            session.perform(.tool(.text))
            session.begin(at: screen.frame.origin, on: canvas)
            let editor = try #require(canvas.window?.firstResponder as? InlineEditor)
            draft = editor
            history = editor.undoManager
            try insertFirstEdit("原文", into: editor)
            editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0), replacementRange: selection)
            let marked = editor.markedRange()
            screen.inset = 8
            newCanvas = session.rebuildCanvases(on: [screen])
            try #require(newCanvas?.window?.firstResponder === editor)
            #expect(session.handle(try key(kVK_ANSI_Z, .command)))
            #expect(session.handle(try key(kVK_ANSI_Z, [.command, .shift])))
            #expect(editor.hasMarkedText() && editor.markedRange() == marked)
            #expect(editor.string == "原文zhong")
            editor.insertText("中", replacementRange: selection)
            #expect(editor.string == "原文中")
            session.perform(.undo)
            #expect(editor.string == "原文")
            #expect(history?.canUndo == true && history?.canRedo == true)
            switch end {
            case .commit:
                editor.insertNewline(nil)
                #expect(session.strokes.count == 1)
            case .cancel:
                editor.cancelOperation(nil)
                #expect(session.strokes.isEmpty)
            case .stop:
                session.stop()
            }
            #expect(history?.canUndo == false && history?.canRedo == false)
            #expect(editor.window == nil && editor.session == nil)
        }
        // 等待 AppKit 释放输入上下文，提交和取消后保留会话与画布，避免 stop 掩盖残留引用。
        let deadline = ContinuousClock.now + .seconds(5)
        while (draft != nil || history != nil) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(draft == nil)
        #expect(history == nil)
        #expect(oldCanvas == nil)
        if end != .stop {
            #expect(newCanvas?.session === session)
            autoreleasepool { session.stop() }
        }
        #expect(newCanvas == nil)
    }

    @Test func textAndSelectionSurviveMovingTheEditorBetweenCanvases() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let second = NSScreen.screens.last ?? screen
        let session = Session {}
        try withCanvas(on: screen, session: session) { canvas, window in
            let replacement = Panel(frame: second.frame, levelOffset: 0, takesKeys: true, shadow: false)
            defer { replacement.close() }
            let other = Canvas(screen: second, session: session)
            replacement.contentView = other
            session.begin(at: screen.frame.origin, on: canvas)
            let editor = try #require(window.firstResponder as? InlineEditor)
            let text = "跨屏\n保留草稿"
            editor.insertText(text, replacementRange: selection)
            let range = NSRange(location: 3, length: 2)
            editor.setSelectedRange(range)
            editor.detach()
            editor.attach(to: other)
            #expect(window.firstResponder === canvas)
            #expect(replacement.firstResponder === editor)
            #expect(editor.selectedRange() == range)
            #expect(editor.string == text)
            #expect(second.frame.contains(editor.globalOrigin))
            #expect(session.finishEditing(commit: true))
            #expect(replacement.firstResponder === other)
            #expect(other.subviews.isEmpty)
        }
    }
}

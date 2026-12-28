import AppKit
import Carbon.HIToolbox
import Testing
@testable import HoverNib

@MainActor
struct SessionTests {
    // 直接交给会话处理，不向系统投递按键，也不打开标注窗口。
    private func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [], repeated: Bool = false,
                     type: NSEvent.EventType = .keyDown) -> NSEvent {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                         windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                         isARepeat: repeated, keyCode: UInt16(code))!
    }

    @Test func clampsToSecondaryDisplayWithNegativeOrigin() {
        let screen = CGRect(x: -1920, y: -380, width: 1920, height: 1024)
        let size = CGSize(width: 504, height: 52)
        let interior = CGPoint(x: -1200.5, y: -90.5)
        #expect(screen.placing(size, at: interior) == CGRect(origin: interior, size: size))
        let lowerLeft = screen.placing(size, at: CGPoint(x: -2200, y: -400))
        #expect(lowerLeft.origin == screen.origin)
        let upperRight = screen.placing(size, at: CGPoint(x: 30, y: 690))
        #expect(upperRight.maxX == screen.maxX)
        #expect(upperRight.maxY == screen.maxY)
        #expect(upperRight.size == size)
    }

    private final class ToolbarScreen: NSScreen {
        let number: CGDirectDisplayID
        let area: CGRect

        init(_ number: CGDirectDisplayID, area: CGRect) {
            self.number = number
            self.area = area
        }

        override var visibleFrame: CGRect { area }
        override var deviceDescription: [NSDeviceDescriptionKey: Any] {
            [NSDeviceDescriptionKey("NSScreenNumber"): number]
        }
    }

    @Test func toolbarRestoresVisibleOffsetAndClampsAfterDisplayChanges() {
        let position = ToolbarPosition()
        let area = CGRect(x: -1920, y: -380, width: 1920, height: 1024)
        let left = ToolbarScreen(1, area: area)
        let origin = CGPoint(x: -600, y: 500)
        position.remember(origin, on: left)

        // 屏幕重建后对象与可见区原点都可以变化。
        let moved = ToolbarScreen(1, area: area.offsetBy(dx: -100, dy: 48))
        #expect(position.frame(on: moved).origin == CGPoint(x: -700, y: 548))
        let smaller = ToolbarScreen(1, area: CGRect(x: -1200, y: -300, width: 1200, height: 720))
        let clamped = position.frame(on: smaller)
        #expect(smaller.visibleFrame.contains(clamped))
        #expect(clamped.maxX == smaller.visibleFrame.maxX && clamped.maxY == smaller.visibleFrame.maxY)
        #expect(position.frame(on: left).origin == origin)
    }

    @Test func toolbarDefaultsOnAnotherDisplayAndKeepsOnlyTheLastDrop() {
        let position = ToolbarPosition()
        let area = CGRect(x: 0, y: 60, width: 1440, height: 800)
        let first = ToolbarScreen(1, area: area)
        let replacement = ToolbarScreen(2, area: area)
        let fallback = CGPoint(x: area.midX - DesignTokens.toolbarSize.width / 2, y: area.minY + 24)
        let origin = CGPoint(x: 32, y: 200)
        position.remember(origin, on: first)
        // 拔屏后，即使另一块屏幕占据相同区域，也不能沿用原位置。
        #expect(position.frame(on: replacement).origin == fallback)
        #expect(position.frame(on: first).origin == origin)
        position.remember(CGPoint(x: 120, y: 300), on: replacement)
        #expect(position.frame(on: first).origin == fallback)
    }

    @Test func toolAndColorKeysAreIndependent() {
        let previous = NSCursor.current
        defer { previous.set() }
        let session = Session {}
        #expect(session.tool == .pen)
        #expect(session.color == .red)
        session.perform(.color(.blue))
        for (code, tool) in [(kVK_ANSI_2, Tool.box), (kVK_ANSI_1, .pen), (kVK_ANSI_3, .arrow),
                             (kVK_ANSI_5, .ellipse), (kVK_ANSI_4, .text)] {
            #expect(session.handle(key(code)))
            #expect(session.tool == tool)
            #expect(session.color == .blue)
        }
        for (code, color) in [(kVK_ANSI_Y, InkColor.yellow), (kVK_ANSI_B, .blue), (kVK_ANSI_G, .green),
                              (kVK_ANSI_W, .white), (kVK_ANSI_R, .red)] {
            #expect(session.handle(key(code)))
            #expect(session.color == color)
            #expect(session.tool == .text)
        }
    }

    @Test func widthAndTextSizeUseSeparateRanges() {
        let previous = NSCursor.current
        defer { previous.set() }
        let session = Session {}
        session.perform(.tool(.box))
        session.adjust(by: 0.5)
        #expect(session.width == 4.5)
        session.adjust(by: -100)
        #expect(session.width == 1)
        session.adjust(by: 100)
        #expect(session.width == 32)
        #expect(session.handle(key(kVK_ANSI_LeftBracket)))
        #expect(session.width == 31)

        session.perform(.tool(.text))
        #expect(session.textSize == 28)
        #expect(session.handle(key(kVK_ANSI_RightBracket)))
        #expect(session.textSize == 30)
        session.adjust(by: 100)
        #expect(session.textSize == 96)
        session.adjust(by: -100)
        #expect(session.textSize == 12)
        session.perform(.tool(.arrow))
        #expect(session.width == 31)
    }

    @Test func widthPresetsReplaceFractionalWidthsAndUpdateThePenCursor() {
        let session = Session {}
        session.adjust(by: 4)
        let thickCursor = session.cursor
        for (code, width) in [(kVK_ANSI_6, CGFloat(2)), (kVK_ANSI_7, 4), (kVK_ANSI_8, 8)] {
            session.adjust(by: 0.35)
            #expect(session.cursor !== thickCursor)
            #expect(session.handle(key(code)))
            #expect(session.width == width)
            #expect(session.tool == .pen)
        }
        #expect(session.cursor === thickCursor)
        #expect(session.handle(key(kVK_ANSI_LeftBracket)))
        #expect(session.width == 7)
        #expect(session.handle(key(kVK_ANSI_RightBracket)))
        #expect(session.width == 8)
    }

    @Test func widthPresetsLeaveModifiedShortcutsAlone() {
        let session = Session {}
        session.adjust(by: 0.5)
        for code in [kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8] {
            for flags: NSEvent.ModifierFlags in [.command, .control, .option, [.command, .shift]] {
                #expect(!session.handle(key(code, flags)))
                #expect(session.width == 4.5)
            }
        }
    }

    @Test func widthPresetsPassThroughBeforeAndDuringTextInput() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        let panel = Panel(frame: screen.frame, levelOffset: 0, takesKeys: true, shadow: false)
        let canvas = Canvas(screen: screen, session: session)
        panel.contentView = canvas
        defer {
            session.stop()
            panel.close()
        }
        func expectPassThrough() {
            for code in [kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8] {
                #expect(!session.handle(key(code)))
            }
            #expect(session.width == 4 && session.textSize == 28)
        }

        session.perform(.tool(.text))
        expectPassThrough()
        session.begin(at: screen.frame.origin, on: canvas)
        let editor = try #require(panel.firstResponder as? InlineEditor)
        expectPassThrough()
        editor.setMarkedText("bi", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        expectPassThrough()
        #expect(editor.hasMarkedText() && editor.string == "bi")
    }

    @Test(arguments: [Tool.pen, .box, .arrow, .ellipse])
    func widthPresetsResizeConstrainedStrokesWithoutSplittingUndo(tool: Tool) throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        let canvas = Canvas(screen: screen, session: session)
        session.attach(canvas)
        let end = CGPoint(x: 120, y: 24)
        session.perform(.tool(tool))
        session.begin(at: .zero, on: canvas, constrained: true)
        session.drag(to: end, constrained: true)
        #expect(session.handle(key(kVK_ANSI_8, .shift)))
        #expect(session.handle(key(kVK_ANSI_8, .shift, repeated: true)))
        #expect(session.strokes.isEmpty)
        session.endStroke(at: end, constrained: true)

        // 与直接用粗笔绘制的约束几何对比，箭翼也应随笔宽一起放大。
        let expected = InkStroke(tool: tool, start: .zero, color: .red, width: 8)
        _ = expected.update(to: end, constrained: true)
        let stroke = try #require(session.strokes.first)
        #expect(stroke.bounds == expected.bounds)
        let group = try #require(canvas.layer?.sublayers?.first as? InkLayer)

        // 下一笔切到细线后同帧撤销，只应移除正在拖动的那一笔。
        session.begin(at: .zero, on: canvas)
        session.drag(to: end, constrained: false)
        #expect(session.handle(key(kVK_ANSI_6)))
        session.perform(.undo)
        canvas.updateLayer()
        #expect(session.strokes.count == 1 && session.strokes.first === stroke)
        #expect(stroke.bounds == expected.bounds)
        #expect(canvas.layer?.sublayers == [group])
        #expect((group.sublayers?.last as? CAShapeLayer)?.lineWidth == 8)

        #expect(session.handle(key(kVK_ANSI_Z, [.command, .shift])))
        canvas.updateLayer()
        #expect(canvas.layer?.sublayers?.count == 2)
        #expect((canvas.layer?.sublayers?.last?.sublayers?.last as? CAShapeLayer)?.lineWidth == 2)
        session.perform(.undo)
        session.perform(.undo)
        #expect(session.strokes.isEmpty)
    }

    @Test func respectsOtherShortcutsAndIgnoresRepeatedEscape() {
        let previous = NSCursor.current
        defer { previous.set() }
        var exits = 0
        let session = Session { exits += 1 }
        #expect(!session.handle(key(kVK_ANSI_3, .control)))
        #expect(!session.handle(key(kVK_ANSI_B, .option)))
        #expect(!session.handle(key(kVK_ANSI_C, .command)))
        #expect(!session.handle(key(kVK_ANSI_Z)))
        #expect(!session.handle(key(kVK_ANSI_Z, [.command, .shift, .option])))
        #expect(session.tool == .pen && session.color == .red)
        #expect(session.handle(key(kVK_ANSI_Z, .command)))
        #expect(session.handle(key(kVK_ANSI_C)))
        #expect(session.handle(key(kVK_Escape, repeated: true)))
        #expect(exits == 0)
        #expect(session.handle(key(kVK_Escape)))
        #expect(exits == 1)
    }
}

extension SessionTests {
    // 只用屏幕几何创建离屏画布，单屏机器也能验证跨屏图层顺序。
    private final class LeftScreen: NSScreen {
        override var frame: CGRect { CGRect(x: -400, y: 0, width: 400, height: 300) }
        override var visibleFrame: CGRect { frame }
    }

    private func paths(on canvas: Canvas) -> [CGRect] {
        (canvas.layer?.sublayers ?? []).compactMap {
            ($0.sublayers?.last as? CAShapeLayer)?.path?.boundingBox
        }
    }

    @Test func spaceHidesOnlyInkAcrossScreensAndPreservesBothStacks() throws {
        _ = NSApplication.shared
        let session = Session {}
        defer { session.stop() }
        let left = Canvas(screen: LeftScreen(), session: session)
        let right = Canvas(screen: try #require(NSScreen.screens.first), session: session)
        let canvases = [left, right]
        for canvas in canvases { session.attach(canvas) }
        for y in [40, 60, 80, 100] {
            session.begin(at: CGPoint(x: -50, y: y), on: left)
            session.endStroke(at: CGPoint(x: 50, y: y), constrained: false)
        }
        let original = session.strokes.map(ObjectIdentifier.init)
        session.perform(.undo)
        session.perform(.undo)
        for canvas in canvases { canvas.updateLayer() }
        let layers = canvases.flatMap { $0.layer?.sublayers ?? [] }
        try #require(layers.count == 4)
        for flags: NSEvent.ModifierFlags in [.command, .shift, .control, .option, .function] {
            #expect(!session.handle(key(kVK_Space, flags)))
            #expect(!session.handle(key(kVK_Space, flags, type: .keyUp)))
        }
        #expect(session.handle(key(kVK_Space)))
        #expect(layers.allSatisfy { $0.isHidden })
        #expect(session.handle(key(kVK_Space, repeated: true)))
        #expect(!session.handle(key(kVK_ANSI_C, type: .keyUp)))
        #expect(layers.allSatisfy { $0.isHidden })
        #expect(layers.allSatisfy { $0.animation(forKey: "hidden") == nil })
        for canvas in canvases {
            #expect(canvas.layer?.isHidden == false)
            let fill = try #require(canvas.layer?.backgroundColor)
            #expect(abs(fill.alpha - CGFloat(1) / 255) < 0.00001)
            #expect(canvas.hitTest(CGPoint(x: 20, y: 20)) === canvas)
        }

        // 先按空格再按 Shift，抬起空格时已有修饰键也要恢复。
        #expect(session.handle(key(kVK_Space, .shift, type: .keyUp)))
        #expect(layers.allSatisfy { !$0.isHidden })
        #expect(canvases.flatMap { $0.layer?.sublayers ?? [] } == layers)
        #expect(session.strokes.map(ObjectIdentifier.init) == Array(original.prefix(2)))
        let redo = key(kVK_ANSI_Z, [.command, .shift])
        #expect(session.handle(redo))
        #expect(session.handle(redo))
        #expect(session.strokes.map(ObjectIdentifier.init) == original)
    }

    @Test func spaceFinishesTheCurrentDragAndBlocksNewStrokesUntilRelease() throws {
        _ = NSApplication.shared
        let session = Session {}
        defer { session.stop() }
        let canvas = Canvas(screen: try #require(NSScreen.screens.first), session: session)
        session.attach(canvas)
        let last = CGPoint(x: 60, y: 50), next = CGPoint(x: 160, y: 90)
        session.begin(at: CGPoint(x: 20, y: 50), on: canvas)
        session.drag(to: last, constrained: false)
        #expect(session.handle(key(kVK_Space)))
        session.drag(to: next, constrained: false)
        session.endStroke(at: next, constrained: false)
        let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: next, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        #expect(session.handle(down))
        canvas.mouseDown(with: down)
        session.endStroke()
        canvas.updateLayer()
        #expect(session.strokes.count == 1)
        #expect(paths(on: canvas).first?.maxX == last.x)
        #expect(canvas.layer?.sublayers?.first?.isHidden == true)

        session.perform(.undo)
        #expect(session.handle(key(kVK_ANSI_Z, [.command, .shift])))
        #expect(canvas.layer?.sublayers?.first?.isHidden == true)
        #expect(session.handle(key(kVK_Space, type: .keyUp)))
        #expect(canvas.layer?.sublayers?.first?.isHidden == false)
        #expect(!session.handle(down))
        canvas.mouseDown(with: down)
        session.endStroke()
        #expect(session.strokes.count == 2)
    }

    @Test func losingKeyWindowRebuildingAndStoppingRestoreInkWithoutKeyUp() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        let panel = Panel(frame: screen.frame, levelOffset: 0, takesKeys: true, shadow: false)
        defer { panel.close() }
        let canvas = Canvas(screen: screen, session: session)
        panel.contentView = canvas
        session.attach(canvas)
        session.begin(at: screen.frame.origin, on: canvas)
        session.endStroke()
        let layer = try #require(canvas.layer?.sublayers?.first as? InkLayer)
        let space = key(kVK_Space)
        #expect(session.handle(space))
        #expect(layer.isHidden)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: panel)
        #expect(!layer.isHidden)
        _ = session.handle(key(kVK_Space, repeated: true))
        #expect(!layer.isHidden)

        #expect(session.handle(space))
        #expect(layer.isHidden)
        session.rebuildScreens([])
        #expect(!layer.isHidden)
        let replacement = Canvas(screen: screen, session: session)
        session.attach(replacement)
        let restored = try #require(replacement.layer?.sublayers?.first as? InkLayer)
        #expect(!restored.isHidden)
        #expect(session.handle(space))
        #expect(restored.isHidden)
        session.stop()
        #expect(!restored.isHidden)
    }

    @Test func redoRestoresCrossScreenLayersInOrderAfterRebuild() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        defer { session.stop() }
        let left = Canvas(screen: LeftScreen(), session: session)
        let right = Canvas(screen: screen, session: session)
        session.attach(left)
        session.attach(right)
        session.begin(at: CGPoint(x: -120, y: 50), on: left)
        session.drag(to: CGPoint(x: -80, y: 90), constrained: false)
        session.endStroke(at: CGPoint(x: -60, y: 50), constrained: false)
        session.perform(.tool(.ellipse))
        session.begin(at: CGPoint(x: -80, y: 40), on: left)
        session.endStroke(at: CGPoint(x: 80, y: 120), constrained: false)
        session.perform(.tool(.arrow))
        session.begin(at: CGPoint(x: 40, y: 80), on: right)
        session.endStroke(at: CGPoint(x: 120, y: 120), constrained: false)
        let original = session.strokes
        let leftPaths = paths(on: left), rightPaths = paths(on: right)
        try #require(original.count == 3 && leftPaths.count == 2 && rightPaths.count == 2)
        #expect(leftPaths.last == rightPaths.first)

        let undo = key(kVK_ANSI_Z, .command), redo = key(kVK_ANSI_Z, [.command, .shift])
        #expect(session.handle(undo))
        #expect(session.handle(undo))
        #expect(paths(on: left) == [leftPaths[0]])
        #expect(paths(on: right).isEmpty)

        // 模拟拔屏后重新接入两块画布，避免在桌面上显示浮层。
        session.rebuildScreens([])
        let newLeft = Canvas(screen: LeftScreen(), session: session)
        let newRight = Canvas(screen: screen, session: session)
        session.attach(newLeft)
        session.attach(newRight)
        #expect(session.strokes.count == 1 && session.strokes.first === original[0])
        #expect(paths(on: newLeft) == [leftPaths[0]])
        #expect(paths(on: newRight).isEmpty)
        let firstLayer = try #require(newLeft.layer?.sublayers?.first)
        #expect(session.handle(redo))
        #expect(session.strokes.last === original[1])
        #expect(paths(on: newLeft) == leftPaths)
        #expect(paths(on: newRight) == [rightPaths[0]])
        #expect(session.handle(redo))
        #expect(session.strokes.map(ObjectIdentifier.init) == original.map(ObjectIdentifier.init))
        #expect(newLeft.layer?.sublayers?.first === firstLayer)
        #expect(paths(on: newLeft) == leftPaths)
        #expect(paths(on: newRight) == rightPaths)
        #expect(paths(on: right).isEmpty)
    }

    @Test func onlyDrawableStrokesDiscardRedo() throws {
        _ = NSApplication.shared
        let session = Session {}
        defer { session.stop() }
        let canvas = Canvas(screen: try #require(NSScreen.screens.first), session: session)
        session.attach(canvas)
        let point = CGPoint(x: 80, y: 100)
        let redo = key(kVK_ANSI_Z, [.command, .shift])
        session.begin(at: point, on: canvas)
        #expect(session.handle(redo))
        #expect(session.strokes.isEmpty)
        session.endStroke()
        weak var dot: InkStroke?
        dot = session.strokes.last
        session.perform(.undo)
        session.perform(.tool(.arrow))
        session.perform(.color(.blue))
        session.begin(at: point, on: canvas)
        session.drag(to: CGPoint(x: 130, y: 100), constrained: false)
        canvas.flushStroke()
        session.endStroke(at: CGPoint(x: 81, y: 100), constrained: false)
        #expect(session.strokes.isEmpty && paths(on: canvas).isEmpty)
        #expect(session.handle(redo))
        #expect(session.strokes.count == 1 && session.strokes.last === dot)
        session.perform(.undo)
        session.begin(at: point, on: canvas)
        session.drag(to: CGPoint(x: 130, y: 100), constrained: false)
        #expect(session.handle(redo))
        #expect(dot == nil)
        #expect(session.handle(redo))
        #expect(session.strokes.count == 1 && paths(on: canvas).count == 1)
    }

    @Test(arguments: [false, true])
    func clearAndStopReleaseBothStacks(stop: Bool) throws {
        _ = NSApplication.shared
        let session = Session {}
        let canvas = Canvas(screen: try #require(NSScreen.screens.first), session: session)
        session.attach(canvas)
        for x in [50, 100] {
            session.begin(at: CGPoint(x: x, y: 50), on: canvas)
            session.endStroke()
        }
        weak var first: InkStroke?, last: InkStroke?
        first = session.strokes.first
        last = session.strokes.last
        session.perform(.undo)
        #expect(first != nil && last != nil)
        if stop { session.stop() } else { session.perform(.clear) }
        #expect(first == nil && last == nil)
        #expect(session.handle(key(kVK_ANSI_Z, [.command, .shift])))
        #expect(session.strokes.isEmpty)
    }
}

extension SessionTests {
    @Test func cursorReuseHonorsFractionalWidthsAndSessionLifetime() {
        let session = Session {}
        session.adjust(by: 4)
        weak var first: NSCursor?
        first = session.cursor
        session.perform(.color(.blue))
        #expect(session.cursor !== first)
        session.perform(.color(.red))
        #expect(session.cursor === first)
        session.adjust(by: 0.25)
        #expect(session.cursor !== first)
        session.adjust(by: -0.25)
        #expect(session.cursor === first)
        session.perform(.undo)
        session.perform(.clear)
        #expect(session.cursor === first)
        session.adjust(by: .infinity)
        session.adjust(by: .nan)
        #expect(session.width == 8)
        session.stop()
        let reset = session.cursor === NSCursor.arrow
        #expect(reset)
        #expect(first == nil)
    }
}

extension SessionTests {
    @Test func repeatedToolKeyDoesNotFinishAnActiveStroke() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        let canvas = Canvas(screen: screen, session: session)
        for (code, tool) in [(kVK_ANSI_1, Tool.pen), (kVK_ANSI_2, .box), (kVK_ANSI_3, .arrow), (kVK_ANSI_5, .ellipse)] {
            session.perform(.tool(tool))
            session.begin(at: CGPoint(x: 50, y: 50), on: canvas)
            session.drag(to: CGPoint(x: 80, y: 80), constrained: false)
            #expect(session.handle(key(code, repeated: true)))
            #expect(session.strokes.isEmpty)
            session.drag(to: CGPoint(x: 200, y: 200), constrained: false)
            session.endStroke()
            let stroke = try #require(session.strokes.first)
            #expect(session.strokes.count == 1)
            #expect(stroke.bounds.contains(CGPoint(x: 200, y: 200)))
            session.perform(.undo)
            #expect(session.strokes.isEmpty)
        }
        session.stop()
    }
}

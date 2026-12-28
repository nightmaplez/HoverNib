import AppKit
import Carbon.HIToolbox
import Testing
@testable import HoverNib

@MainActor
struct CanvasTests {
    private func canvas(session: Session = Session {}) throws -> Canvas {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        return Canvas(screen: screen, session: session)
    }

    // 直接走画布的鼠标回调和会话的修饰键处理，不向桌面投递事件。
    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, shift: Bool = false,
                       option: Bool = false) throws -> NSEvent {
        var flags: NSEvent.ModifierFlags = shift ? .shift : []
        if option { flags.insert(.option) }
        return try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
    }

    private func key(_ type: NSEvent.EventType, _ code: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: UInt16(code)))
    }

    private func shift(_ down: Bool) throws -> NSEvent {
        try key(.flagsChanged, kVK_Shift, down ? .shift : [])
    }

    private func committedPath(_ session: Session) throws -> CGPath {
        let stroke = try #require(session.strokes.last)
        let group = InkLayer()
        stroke.render(in: group)
        return try #require((group.sublayers?.last as? CAShapeLayer)?.path)
    }

    private func pathBounds(_ session: Session) throws -> CGRect {
        try committedPath(session).boundingBoxOfPath
    }

    @Test func constrainedShapesSurviveEitherReleaseOrder() throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        let start = CGPoint(x: 100, y: 100)
        let end = CGPoint(x: 280, y: 198)
        for tool in [Tool.ellipse, .box, .arrow] {
            session.perform(.tool(tool))
            let side = tool == .arrow ? 139 : 180
            for releaseShiftFirst in [true, false] {
                canvas.mouseDown(with: try mouse(.leftMouseDown, start, shift: true))
                canvas.mouseDragged(with: try mouse(.leftMouseDragged, end, shift: true))
                if releaseShiftFirst { _ = session.handle(try shift(false)) }
                canvas.mouseUp(with: try mouse(.leftMouseUp, end, shift: !releaseShiftFirst))
                if !releaseShiftFirst { _ = session.handle(try shift(false)) }
                let size = try pathBounds(session).size
                #expect(size == CGSize(width: side, height: side), "\(tool)，先松 Shift：\(releaseShiftFirst)")
                session.perform(.undo)
                #expect(session.strokes.isEmpty)
            }
        }
    }

    @Test(arguments: [Tool.box, .ellipse], [false, true])
    func shapeUsesExplicitShiftReleaseOnFinalMouseUp(tool: Tool, released: Bool) throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        session.perform(.tool(tool))
        for distance in [2, 3] {
            canvas.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 100, y: 100), shift: true))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 280, y: 198), shift: true))
            if released { _ = session.handle(try shift(false)) }
            // 两种抬笔事件都不带 Shift，最后的位移没有经过 mouseDragged。
            canvas.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 280, y: 198 + distance)))
            let height = released && distance > 2 ? 101 : 180
            let size = try pathBounds(session).size
            #expect(size == CGSize(width: 180, height: height))
            session.perform(.undo)
        }
    }

    @Test func arrowShiftAtRestHoldsThroughJitterUntilDraggingContinues() throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        session.perform(.tool(.arrow))
        let start = CGPoint(x: 100, y: 100)
        let end = CGPoint(x: 220, y: 180)
        for distance in [2, 3] {
            canvas.mouseDown(with: try mouse(.leftMouseDown, start))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, end))
            _ = session.handle(try shift(true))
            _ = session.handle(try shift(false))
            for dx in 1...distance {
                canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 220 + dx, y: 180)))
            }
            canvas.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 220 + distance, y: 180)))
            let expected = distance == 2 ? CGSize(width: 100, height: 100) : CGSize(width: 123, height: 80)
            #expect(try pathBounds(session).size == expected)
        }

        // 快速拖动可能只收到按下和抬起，最后一个坐标仍需沿按下时的约束投影。
        canvas.mouseDown(with: try mouse(.leftMouseDown, start, shift: true))
        canvas.mouseUp(with: try mouse(.leftMouseUp, end))
        #expect(try pathBounds(session).size == CGSize(width: 100, height: 100))
    }

    @Test(arguments: [false, true])
    func arrowUsesExplicitShiftReleaseWhenMouseUpBringsTheLastMovement(released: Bool) throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        session.perform(.tool(.arrow))
        canvas.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 100, y: 100), shift: true))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 220, y: 180), shift: true))
        if released { _ = session.handle(try shift(false)) }
        // 超过 2 pt 的最后一段位移仅由抬笔送达，两种顺序的抬笔都不带 Shift。
        canvas.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 240, y: 180)))
        let expected = released ? CGSize(width: 140, height: 80) : CGSize(width: 110, height: 110)
        #expect(try pathBounds(session).size == expected)
    }

    @Test(arguments: [false, true])
    func fractionalArrowCrossesMinimumLengthWhenSnapped(releaseShiftFirst: Bool) throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        session.perform(.tool(.arrow))
        let start = CGPoint(x: 100, y: 100)
        let end = CGPoint(x: 101.75, y: 101)
        // 原长约 2.016 pt，吸附后约 1.945 pt，未达到 2 pt 的绘制门槛。
        canvas.mouseDown(with: try mouse(.leftMouseDown, start, shift: true))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, end, shift: true))
        if releaseShiftFirst { _ = session.handle(try shift(false)) }
        canvas.mouseUp(with: try mouse(.leftMouseUp, end, shift: !releaseShiftFirst))
        // 没有可保持的预览，先松 Shift 会恢复自由箭头。
        #expect(session.strokes.count == (releaseShiftFirst ? 1 : 0))
    }

    @Test func mouseUpWithoutShiftKeepsConstraintAndFinalPoint() throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        session.perform(.tool(.ellipse))
        canvas.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 300, y: 300)))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 220, y: 160)))
        _ = session.handle(try shift(true))
        // 抬笔事件可能已不带 Shift，且包含最后一个尚未送达的坐标。
        canvas.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 216, y: 150)))
        let size = try pathBounds(session).size
        #expect(size == CGSize(width: 150, height: 150))
    }

    @Test func shiftReleaseIgnoresSmallPointerJitter() throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        session.perform(.tool(.ellipse))
        let start = CGPoint(x: 100, y: 300)
        let end = CGPoint(x: 280, y: 300)
        canvas.mouseDown(with: try mouse(.leftMouseDown, start, shift: true))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, end, shift: true))
        _ = session.handle(try shift(false))
        // 横向拖动后抖到起点下方，不能让正圆整个翻到另一侧。
        let jitter = CGPoint(x: 280, y: 299)
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, jitter))
        canvas.mouseUp(with: try mouse(.leftMouseUp, jitter))
        let bounds = try pathBounds(session)
        let origin = CGPoint(x: canvas.screenFrame.minX + start.x, y: canvas.screenFrame.minY + start.y)
        #expect(bounds == CGRect(origin: origin, size: CGSize(width: 180, height: 180)))
    }

    @Test func continuingToDragOrStartingANewShapeRestoresFreeProportions() throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        session.perform(.tool(.ellipse))
        let start = CGPoint(x: 100, y: 100)
        let end = CGPoint(x: 280, y: 198)
        canvas.mouseDown(with: try mouse(.leftMouseDown, start))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, end, shift: true))
        _ = session.handle(try shift(false))
        // 每次仅移动 1 pt，累计位移超过容差也应解除约束。
        for dy in 1...3 {
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 280, y: 198 + dy)))
        }
        canvas.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 280, y: 201)))
        #expect(try pathBounds(session).size == CGSize(width: 180, height: 101))

        canvas.mouseDown(with: try mouse(.leftMouseDown, start, shift: true))
        // 快速落笔时可能只有按下和抬起，不能丢失起笔时的 Shift。
        canvas.mouseUp(with: try mouse(.leftMouseUp, end))
        #expect(try pathBounds(session).size == CGSize(width: 180, height: 180))
        canvas.mouseDown(with: try mouse(.leftMouseDown, start))
        canvas.mouseUp(with: try mouse(.leftMouseUp, end))
        #expect(try pathBounds(session).size == CGSize(width: 180, height: 98))
    }

    @Test(arguments: [true, false])
    func straightPenSurvivesEitherReleaseOrder(releaseShiftFirst: Bool) throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        let end = CGPoint(x: 220, y: 100)
        canvas.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 100, y: 100), shift: true))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 140, y: 180), shift: true))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, end, shift: true))
        if releaseShiftFirst { _ = session.handle(try shift(false)) }
        canvas.mouseUp(with: try mouse(.leftMouseUp, end, shift: !releaseShiftFirst))
        if !releaseShiftFirst { _ = session.handle(try shift(false)) }
        #expect(try pathBounds(session).size == CGSize(width: 120, height: 0))
    }

    @Test func penHoldsPreviewThroughJitterThenRestoresEverySample() throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        session.attach(canvas)
        let start = CGPoint(x: 100, y: 100)
        let curve = [CGPoint(x: 140, y: 180), CGPoint(x: 220, y: 100)]
        let jitter = [CGPoint(x: 221, y: 100), CGPoint(x: 222, y: 100)]
        let end = CGPoint(x: 223, y: 100)
        canvas.mouseDown(with: try mouse(.leftMouseDown, start))
        for point in curve { canvas.mouseDragged(with: try mouse(.leftMouseDragged, point)) }
        _ = session.handle(try shift(true))
        canvas.flushStroke()
        let group = try #require(canvas.layer?.sublayers?.first as? InkLayer)
        let line = try #require(group.sublayers?.last as? CAShapeLayer)
        let preview = try #require(line.path)
        #expect(preview.boundingBoxOfPath.size == CGSize(width: 120, height: 0))
        _ = session.handle(try shift(false))
        canvas.flushStroke()
        #expect(line.path == preview)
        for point in jitter {
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, point))
            canvas.flushStroke()
            #expect(line.path == preview)
        }
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, end))
        canvas.flushStroke()
        #expect(try #require(line.path).boundingBoxOfPath.height > 0)
        canvas.mouseUp(with: try mouse(.leftMouseUp, end))
        let restored = try committedPath(session)

        // 逐点比较同一条全程手绘的曲线，连容差内的采样也应保留。
        session.perform(.undo)
        #expect(session.strokes.isEmpty)
        canvas.mouseDown(with: try mouse(.leftMouseDown, start))
        for point in curve + jitter { canvas.mouseDragged(with: try mouse(.leftMouseDragged, point)) }
        canvas.mouseUp(with: try mouse(.leftMouseUp, end))
        #expect(try committedPath(session) == restored)
    }

    @Test func pressingShiftAgainMovesThePenConstraintToTheLatestSample() throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        canvas.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 100, y: 100)))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 140, y: 180)))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 220, y: 100), shift: true))
        _ = session.handle(try shift(false))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 222, y: 100)))
        _ = session.handle(try shift(true))
        _ = session.handle(try shift(false))
        canvas.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 224, y: 100)))
        #expect(try pathBounds(session).size == CGSize(width: 122, height: 0))
    }

    @Test(arguments: [true, false], [2, 3])
    func penUsesShiftReleaseAndFinalMouseUpDistance(released: Bool, distance: Int) throws {
        let session = Session {}
        let canvas = try canvas(session: session)
        canvas.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 100, y: 100)))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 140, y: 180)))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 220, y: 100), shift: true))
        if released { _ = session.handle(try key(.flagsChanged, kVK_RightShift, [])) }
        // 最后一段位移可能只随抬笔送达，且抬笔事件本身不带 Shift。
        canvas.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 220 + distance, y: 100)))
        let size = try pathBounds(session).size
        #expect(size.width == (distance == 2 ? 120 : 123))
        #expect((size.height > 0) == (released && distance > 2))
    }

    @Test func deferredUpdatesKeepEverySampleAndTheFinalPoint() throws {
        let canvas = try canvas()
        let start = CGPoint(x: canvas.screenFrame.midX, y: canvas.screenFrame.midY)
        let stroke = InkStroke(tool: .pen, start: start, color: .blue, width: 4)
        for index in 1...12 {
            _ = stroke.update(to: CGPoint(x: start.x + CGFloat(index), y: start.y + CGFloat(index % 2) * 20), constrained: false)
            canvas.invalidate(stroke)
        }
        canvas.updateLayer()
        let group = try #require(canvas.layer?.sublayers?.first)
        let line = try #require(group.sublayers?.last as? CAShapeLayer)
        let path = try #require(line.path)
        var samples = 0
        path.applyWithBlock { if $0.pointee.type == .addQuadCurveToPoint { samples += 1 } }
        #expect(samples == 12)
        #expect(path.currentPoint == CGPoint(x: start.x + 12, y: start.y))

        let end = CGPoint(x: start.x + 160, y: start.y)
        _ = stroke.update(to: end, constrained: true)
        canvas.invalidate(stroke)
        stroke.finish()
        canvas.finish(stroke)
        #expect(line.path?.currentPoint == end)
        #expect(line.path?.boundingBox.height == 0)
        #expect(group.sublayers?.last === line)
    }

    @Test func erasedPendingGeometryDoesNotReturnOnNextFrame() throws {
        let canvas = try canvas()
        let point = CGPoint(x: canvas.screenFrame.midX, y: canvas.screenFrame.midY)
        let stroke = InkStroke(tool: .pen, start: point, color: .white, width: 6)
        canvas.invalidate(stroke)
        canvas.remove(stroke)
        canvas.updateLayer()
        #expect(canvas.layer?.sublayers?.isEmpty != false)
        canvas.invalidate(stroke)
        canvas.flushStroke()
        #expect(canvas.layer?.sublayers?.count == 1)
        canvas.invalidate(stroke)
        canvas.clear()
        canvas.updateLayer()
        #expect(canvas.layer?.sublayers?.isEmpty != false)
    }

    @Test func collapsedShapesEraseThePreviousLayer() throws {
        let canvas = try canvas()
        let point = CGPoint(x: canvas.screenFrame.midX, y: canvas.screenFrame.midY)
        for tool in [Tool.box, .arrow, .ellipse] {
            let stroke = InkStroke(tool: tool, start: point, color: .green, width: 2)
            _ = stroke.update(to: CGPoint(x: point.x + 10, y: point.y + 16), constrained: false)
            canvas.invalidate(stroke)
            canvas.flushStroke()
            #expect(canvas.layer?.sublayers?.count == 1)
            _ = stroke.update(to: point, constrained: false)
            canvas.invalidate(stroke)
            canvas.flushStroke()
            #expect(canvas.layer?.sublayers?.isEmpty != false)
        }
    }
}

extension CanvasTests {
    private final class TestScreen: NSScreen {
        var x: CGFloat = 0
        override var frame: CGRect { CGRect(x: x, y: 0, width: 96, height: 96) }
        override var visibleFrame: CGRect { frame }
    }

    @Test func spaceBlocksOptionBoxUntilReleaseAndRedoRestoresFill() throws {
        _ = NSApplication.shared
        let session = Session {}
        let canvas = Canvas(screen: TestScreen(), session: session)
        session.attach(canvas)
        canvas.updateLayer()
        let root = try #require(canvas.layer)
        let blank = try pixels(root, scale: 1)
        session.begin(at: CGPoint(x: 12, y: 12), on: canvas)
        session.endStroke()
        let original = try pixels(root, scale: 1)
        #expect(original != blank)

        session.perform(.tool(.box))
        let down = try mouse(.leftMouseDown, CGPoint(x: 24, y: 32), option: true)
        let end = CGPoint(x: 72, y: 64)
        func drawBox() throws {
            canvas.mouseDown(with: down)
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, end, option: true))
            canvas.mouseUp(with: try mouse(.leftMouseUp, end, option: true))
            canvas.updateLayer()
        }

        #expect(try session.handle(key(.keyDown, kVK_Space, [])))
        #expect(session.handle(down))
        // 绕过本地事件拦截，直接调用画布回调也不能留下隐藏的框选。
        try drawBox()
        #expect(session.strokes.count == 1)
        #expect(try pixels(root, scale: 1) == blank)
        #expect(try session.handle(key(.keyUp, kVK_Space, .option)))
        #expect(try pixels(root, scale: 1) == original)

        #expect(!session.handle(down))
        try drawBox()
        #expect(session.strokes.count == 2)
        let filled = try pixels(root, scale: 1)
        // 中心像素叠加一次 18% 底色和画布的 1/255 命中背景。
        #expect((46...48).contains(filled[(48 * 96 + 48) * 4 + 3]))
        #expect(try session.handle(key(.keyDown, kVK_ANSI_Z, .command)))
        #expect(try pixels(root, scale: 1) == original)
        #expect(try session.handle(key(.keyDown, kVK_ANSI_Z, [.command, .shift])))
        #expect(try pixels(root, scale: 1) == filled)
    }

    @Test(arguments: [Tool.box, .ellipse], [NSEvent.ModifierFlags(), .option, .shift, [.shift, .option]])
    func optionAtMouseDownSurvivesShiftReleaseAndCrossScreenRedo(tool: Tool, flags: NSEvent.ModifierFlags) throws {
        _ = NSApplication.shared
        let session = Session {}
        let screen = TestScreen()
        screen.x = -96
        let left = Canvas(screen: screen, session: session)
        let right = Canvas(screen: TestScreen(), session: session)
        session.attach(left)
        session.attach(right)
        session.perform(.tool(tool))
        let shift = flags.contains(.shift), filled = flags.contains(.option)
        let start = CGPoint(x: 64, y: shift ? 16 : 32), end = CGPoint(x: 128, y: 64)
        left.mouseDown(with: try mouse(.leftMouseDown, start, shift: shift, option: filled))
        // 起笔后反转 Option。跨屏预览和抬笔都应保留起笔的底色。
        _ = session.handle(try key(.flagsChanged, kVK_Option, flags.symmetricDifference(.option)))
        left.mouseDragged(with: try mouse(.leftMouseDragged, end, shift: shift, option: !filled))
        left.updateLayer()
        right.updateLayer()
        func snapshots() throws -> [Data] {
            try [left, right].enumerated().map { index, canvas in
                let root = try #require(canvas.layer)
                let group = try #require(root.sublayers?.first as? InkLayer)
                let scale = index + 1
                group.updateScale(CGFloat(scale))
                return try pixels(root, scale: scale)
            }
        }
        let preview = try snapshots()
        for (index, data) in preview.enumerated() {
            let scale = index + 1, x = index == 0 ? 80 : 16
            let alpha = data[(48 * scale * 96 + x) * scale * 4 + 3]
            // 画布为命中测试保留 1/255 的背景，空心区域只应有这一层。
            if filled { #expect((46...48).contains(alpha)) }
            else { #expect(alpha == 1) }
        }
        if shift { _ = session.handle(try key(.flagsChanged, kVK_Shift, filled ? [] : .option)) }
        left.mouseUp(with: try mouse(.leftMouseUp, end, option: !filled))
        #expect(try pathBounds(session) == CGRect(x: -32, y: start.y, width: 64, height: shift ? 64 : 32))
        #expect(try snapshots() == preview)
        #expect(try session.handle(key(.keyDown, kVK_ANSI_Z, .command)))
        for canvas in [left, right] { #expect(canvas.layer?.sublayers?.isEmpty != false) }
        session.perform(.color(.green))
        #expect(try session.handle(key(.keyDown, kVK_ANSI_Z, [.command, .shift])))
        #expect(try snapshots() == preview)
    }

    @Test(arguments: [Tool.pen, .arrow], [false, true])
    func optionLeavesPenAndArrowPixelsUnchanged(tool: Tool, shift: Bool) throws {
        _ = NSApplication.shared
        let session = Session {}
        let canvas = Canvas(screen: TestScreen(), session: session)
        session.attach(canvas)
        session.perform(.tool(tool))
        func draw(option: Bool) throws -> Data {
            session.perform(.clear)
            canvas.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 12, y: 24), shift: shift, option: option))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 40, y: 80), shift: shift, option: option))
            canvas.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 80, y: 36), shift: shift, option: option))
            let group = try #require(canvas.layer?.sublayers?.first as? InkLayer)
            let lines = try #require(group.sublayers as? [CAShapeLayer])
            #expect(lines.allSatisfy { $0.fillColor == nil })
            return try pixels(group)
        }
        #expect(try draw(option: true) == draw(option: false))
    }
}

extension CanvasTests {
    @Test func transparentBackingStillAcceptsClicks() throws {
        let canvas = try canvas()
        canvas.layer?.backgroundColor = CGColor.clear
        canvas.updateLayer()
        let fill = try #require(canvas.layer?.backgroundColor)
        #expect(abs(fill.alpha - CGFloat(1) / 255) < 0.00001)
        let hit = canvas.hitTest(CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY))
        #expect(hit === canvas)
        let panel = Panel(frame: canvas.screenFrame, levelOffset: 0, takesKeys: true, shadow: false)
        defer { panel.close() }
        panel.contentView = canvas
        #expect(panel.canBecomeKey)
        #expect(!panel.canBecomeMain)
        #expect(!panel.ignoresMouseEvents)
        #expect(panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary]))
    }
}

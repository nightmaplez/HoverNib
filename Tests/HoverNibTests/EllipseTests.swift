import AppKit
import Carbon.HIToolbox
import Testing
@testable import HoverNib

@MainActor
struct EllipseTests {
    @Test func ellipseConvertsToCircleInEveryQuadrant() throws {
        let start = CGPoint(x: -1400, y: 980)
        for x in [-1, 1] {
            for y in [-1, 1] {
                let dx = CGFloat(x) * 128
                let dy = CGFloat(y) * 76
                let stroke = InkStroke(tool: .ellipse, start: start, color: .yellow, width: 4)
                #expect(!stroke.isDrawable)
                let end = CGPoint(x: start.x + dx, y: start.y + dy)
                _ = stroke.update(to: end, constrained: false)
                let oval = stroke.bounds
                #expect(oval.width - oval.height == 52)
                let changed = stroke.update(to: end, constrained: true)
                let circle = stroke.bounds
                #expect(changed.contains(oval) && changed.contains(circle))
                #expect(circle.width == circle.height)
                #expect(circle.midX == start.x + dx / 2)
                #expect(circle.midY == start.y + CGFloat(y) * 64)
                let restored = stroke.update(to: end, constrained: false)
                #expect(restored.contains(circle))
                #expect(stroke.bounds == oval)
                #expect(stroke.resize(to: 12).contains(oval))
                let thick = stroke.bounds
                #expect(thick.width == oval.width + 8)
                #expect(stroke.update(to: start, constrained: false).contains(thick))
                #expect(!stroke.isDrawable)
            }
        }
    }

    @Test func ellipseIsHollowAndHasNoRectangularCorners() throws {
        let stroke = InkStroke(tool: .ellipse, start: CGPoint(x: 10, y: 20), color: .green, width: 4)
        _ = stroke.update(to: CGPoint(x: 110, y: 80), constrained: false)
        stroke.finish()
        for scale in [1, 2] {
            let group = InkLayer()
            group.frame = CGRect(x: 0, y: 0, width: 120, height: 100)
            group.contentsScale = CGFloat(scale)
            stroke.render(in: group)
            let line = try #require(group.sublayers?.last as? CAShapeLayer)
            let path = try #require(line.path)
            #expect(path.boundingBoxOfPath == CGRect(x: 10, y: 20, width: 100, height: 60))
            #expect(line.fillColor == nil)
            #expect(line.contentsScale == CGFloat(scale))
            let row = 120 * scale * 4
            let context = try #require(CGContext(data: nil, width: 120 * scale, height: 100 * scale,
                bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            group.render(in: context)
            let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
            func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[y * scale * row + x * scale * 4 + 3] }
            #expect(alpha(60, 50) == 0)
            #expect(alpha(10, 20) == 0)
            #expect(alpha(110, 80) == 0)
            #expect(alpha(10, 50) == 255)
            #expect(alpha(110, 50) == 255)
            #expect(alpha(60, 20) == 255)
            #expect(alpha(60, 80) == 255)
        }
    }

    @Test func numericSelectionIsDirectAndRepeatSafe() throws {
        let session = Session {}
        for (key, tool) in [(kVK_ANSI_5, Tool.ellipse), (kVK_ANSI_5, .ellipse), (kVK_ANSI_2, .box),
                            (kVK_ANSI_3, .arrow), (kVK_ANSI_4, .text), (kVK_ANSI_1, .pen)] {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: tool == session.tool, keyCode: UInt16(key)))
            #expect(session.handle(event))
            #expect(session.tool == tool)
            if tool == .ellipse {
                let crosshair = session.cursor === NSCursor.crosshair
                #expect(crosshair)
            }
        }
        #expect(Tool.allCases.map(\.key) == ["1", "2", "3", "4", "5"])
    }

    @Test func oneShapeButtonSwitchesAndRemembersTheLastShape() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        let toolbar = Toolbar(screen: screen)
        defer { toolbar.close() }
        toolbar.session = session
        toolbar.refresh(animated: false)
        let window = try #require(NSApp.windows.first { $0 is Panel && $0.frame.size == DesignTokens.toolbarSize })
        let surface = try #require(window.contentView)
        let button = try #require(surface.subviews.first { $0.accessibilityLabel() == "框选" })
        let position = button.frame
        #expect(button.accessibilityPerformPress())
        toolbar.refresh(animated: false)
        #expect(session.tool == .box)
        #expect(button.accessibilityPerformPress())
        toolbar.refresh(animated: false)
        #expect(session.tool == .ellipse)
        #expect(button.accessibilityLabel() == "椭圆")
        #expect(button.frame == position)
        session.perform(.tool(.text))
        toolbar.refresh(animated: false)
        #expect(button.accessibilityPerformPress())
        toolbar.refresh(animated: false)
        #expect(session.tool == .ellipse)
        #expect(button.accessibilityPerformPress())
        toolbar.refresh(animated: false)
        #expect(session.tool == .box)
        #expect(button.accessibilityLabel() == "框选")
        #expect(window.frame.width == 504)
    }
}

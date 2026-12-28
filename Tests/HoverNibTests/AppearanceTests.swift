import AppKit
import Testing
@testable import HoverNib

@MainActor
struct AppearanceTests {
    // 只渲染未显示的工具条本身。中心区域的中性实色像素用于排除抗锯齿边缘。
    private func contrast(in surface: NSView, button: NSView, dark: Bool) throws -> Double {
        let width = 48
        let rowBytes = width * 4
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: width, bitsPerComponent: 8,
                                            bytesPerRow: rowBytes, space: space,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: 2, y: 2)
        context.translateBy(x: 12 - button.frame.midX, y: 12 - button.frame.midY)
        context.setFillColor(gray: dark ? 1 : 0, alpha: 1)
        context.fill(surface.bounds)
        let layer = try #require(surface.layer)
        surface.effectiveAppearance.performAsCurrentDrawingAppearance { layer.render(in: context) }
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        var histogram = [Int](repeating: 0, count: 256)
        for offset in stride(from: 0, to: width * rowBytes, by: 4) {
            let red = Int(pixels[offset])
            let green = Int(pixels[offset + 1])
            let blue = Int(pixels[offset + 2])
            if abs(red - green) < 3 && abs(green - blue) < 3 { histogram[red] += 1 }
        }
        let gray = histogram.indices.filter { histogram[$0] >= 6 }
        let background = try #require(gray.max { histogram[$0] < histogram[$1] })
        let foreground = try #require(dark ? gray.max() : gray.min())
        func luminance(_ byte: Int) -> Double {
            let x = Double(byte) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return (luminance(max(foreground, background)) + 0.05) / (luminance(min(foreground, background)) + 0.05)
    }

    @Test func selectedToolMaintainsContrastWhilePressed() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let session = Session {}
        let toolbar = Toolbar(screen: screen)
        defer { toolbar.close() }
        toolbar.session = session
        toolbar.refresh(animated: false)
        let panel = try #require(NSApp.windows.first { $0 is Panel && $0.frame.size == DesignTokens.toolbarSize })
        let surface = try #require(panel.contentView)
        let pen = try #require(surface.subviews.first { $0.accessibilityLabel() == Tool.pen.title })
        let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                            timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1,
                            clickCount: 1, pressure: 1))
        for dark in [false, true] {
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for pressed in [false, true] {
                if pressed { pen.mouseDown(with: down) } else { pen.mouseUp(with: down) }
                panel.display()
                CATransaction.flush()
                let ratio = try contrast(in: surface, button: pen, dark: dark)
                #expect(ratio >= 4.5, "深色 \(dark)，按下 \(pressed)，图标对比度 \(ratio)")
            }
        }
        #expect(!panel.isVisible)
    }
}

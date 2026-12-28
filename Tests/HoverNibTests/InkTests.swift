import AppKit
import Testing
@testable import HoverNib

@MainActor
struct InkTests {
    @Test func freehandUpdatesOnlyTheTipAndRestoresAfterShift() {
        let stroke = InkStroke(tool: .pen, start: .zero, color: .red, width: 4)
        #expect(stroke.isDrawable)
        _ = stroke.update(to: CGPoint(x: 100, y: 80), constrained: false)
        _ = stroke.update(to: CGPoint(x: 200, y: 0), constrained: false)
        let end = CGPoint(x: 210, y: 0)
        let dirty = stroke.update(to: end, constrained: false)
        #expect(dirty.contains(end))
        #expect(!dirty.contains(CGPoint.zero))
        let full = stroke.bounds
        #expect(stroke.update(to: end, constrained: true).contains(full))
        #expect(stroke.bounds.height < 10)
        #expect(stroke.update(to: end, constrained: false).contains(full))
        #expect(stroke.bounds == full)
    }

    @Test func squareExtendsIntoTheDragQuadrant() {
        let stroke = InkStroke(tool: .box, start: CGPoint(x: -120, y: 140), color: .blue, width: 2)
        #expect(!stroke.isDrawable)
        let end = CGPoint(x: -140, y: 100)
        _ = stroke.update(to: end, constrained: true)
        let square = stroke.bounds
        #expect(square.width == square.height)
        #expect(square.midX == -140)
        #expect(square.midY == 120)
        #expect(stroke.update(to: end, constrained: false).contains(square))
        #expect(stroke.bounds.width < stroke.bounds.height)
    }

    @Test func arrowResizesAndErasesItsOldHead() {
        let stroke = InkStroke(tool: .arrow, start: .zero, color: .green, width: 2)
        _ = stroke.update(to: CGPoint(x: 150, y: 0), constrained: false)
        let thin = stroke.bounds
        let changed = stroke.resize(to: 12)
        #expect(changed.contains(thin))
        #expect(stroke.bounds.height > thin.height + 10)
        let thick = stroke.bounds
        #expect(stroke.update(to: .zero, constrained: false).contains(thick))
        #expect(!stroke.isDrawable)
    }

    @Test func labelReflowsAtNewSize() {
        let label = InkStroke(text: "凌空 HoverNib", origin: .zero, color: .white, size: 24)
        let small = label.bounds
        let changed = label.resize(to: 36)
        #expect(changed.contains(small))
        #expect(label.bounds.width > small.width)
        #expect(label.bounds.height > small.height)
    }

    @Test func dotAndLongStraightStrokeRenderAcrossParts() throws {
        let context = try #require(CGContext(data: nil, width: 320, height: 32, bitsPerComponent: 8,
            bytesPerRow: 1280, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let group = InkLayer()
        group.frame = CGRect(x: 0, y: 0, width: 320, height: 32)
        let stroke = InkStroke(tool: .pen, start: CGPoint(x: 8, y: 16), color: .white, width: 4)
        stroke.render(in: group)
        group.render(in: context)
        #expect(pixels[16 * 1280 + 8 * 4 + 3] == 255)
        for x in 9...310 {
            _ = stroke.update(to: CGPoint(x: x, y: 16), constrained: false)
        }
        stroke.finish()
        stroke.render(in: group)
        group.render(in: context)
        for x in 8...310 {
            #expect(pixels[16 * 1280 + x * 4 + 3] == 255)
        }
    }

    @Test func secondaryScreenUsesGlobalCoordinatesAndRetainsFinishedParts() throws {
        let group = InkLayer()
        let screen = CGRect(x: -400, y: 900, width: 320, height: 32)
        let canvas = CALayer()
        canvas.frame = CGRect(origin: .zero, size: screen.size)
        canvas.addSublayer(group)
        group.frame = CGRect(origin: .zero, size: screen.size)
        group.bounds = screen
        let stroke = InkStroke(tool: .pen, start: CGPoint(x: -396, y: 916), color: .red, width: 4)
        for x in -395 ... -90 {
            _ = stroke.update(to: CGPoint(x: x, y: 916), constrained: false)
            stroke.render(in: group)
        }
        let context = try #require(CGContext(data: nil, width: 320, height: 32, bitsPerComponent: 8,
            bytesPerRow: 1280, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.render(in: context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        for x in 4...310 {
            #expect(pixels[16 * 1280 + x * 4 + 3] == 255)
        }
        #expect(group.sublayers?.count == 8)
        _ = stroke.update(to: CGPoint(x: -90, y: 916), constrained: true)
        stroke.render(in: group)
        #expect(group.sublayers?.count == 2)
        _ = stroke.update(to: CGPoint(x: -90, y: 916), constrained: false)
        stroke.render(in: group)
        #expect(group.sublayers?.count == 8)
    }
}

extension InkTests {
    @Test(arguments: [false, true])
    func shiftRewritesOnlyTheEndsUntilWidthOrScaleChanges(changeScale: Bool) throws {
        let stroke = InkStroke(tool: .pen, start: .zero, color: .blue, width: 3)
        let group = InkLayer()
        group.contentsScale = 1
        for i in 1...400 {
            _ = stroke.update(to: CGPoint(x: i, y: i % 9), constrained: false)
        }
        stroke.render(in: group)
        let end = CGPoint(x: 400, y: 4)
        let marker = CGPoint(x: -1, y: -1)
        let partCount = 5
        for invalidate in [false, false, true, false] {
            let lines = try #require(group.sublayers as? [CAShapeLayer])
            try #require(lines.count == 2 * partCount)
            // 相同路径再次赋值时，系统可能保留原对象。用不出墨的 move 标记每个快照。
            for line in lines {
                let marked = try #require(line.path?.mutableCopy())
                marked.move(to: marker)
                line.path = marked
            }
            _ = stroke.update(to: end, constrained: true)
            stroke.render(in: group)
            if invalidate {
                if changeScale { group.updateScale(2) }
                else { _ = stroke.resize(to: 8) }
                stroke.render(in: group)
            }
            _ = stroke.update(to: end, constrained: false)
            stroke.render(in: group)
            let restored = try #require(group.sublayers as? [CAShapeLayer])
            try #require(restored.count == lines.count)
            for (index, line) in restored.enumerated() {
                let middle = (1..<(partCount - 1)).contains(index % partCount)
                #expect(line === lines[index])
                #expect((line.path?.currentPoint == marker) == (middle && !invalidate))
            }
        }
        let restored = try #require(group.sublayers as? [CAShapeLayer])
        #expect(restored.allSatisfy { $0.contentsScale == (changeScale ? 2 : 1) })
        #expect(restored.prefix(partCount).allSatisfy { $0.lineWidth == (changeScale ? 4.5 : 9.5) })
        #expect(restored.suffix(partCount).allSatisfy { $0.lineWidth == (changeScale ? 3 : 8) })
    }

    @Test(arguments: [95, 96, 97, 287, 288, 289], [1, 200])
    func shiftRestoresHiddenSamplesAcrossSegmentAndScreenBoundaries(initial: Int, added: Int) throws {
        func point(_ i: Int) -> CGPoint { CGPoint(x: i + 4, y: 16 + i % 11) }
        let stroke = InkStroke(tool: .pen, start: point(0), color: .white, width: 4)
        let reference = InkStroke(tool: .pen, start: point(0), color: .white, width: 4)
        let first = InkLayer(), late = InkLayer(), fresh = InkLayer(), control = InkLayer()
        for group in [first, late, fresh, control] {
            group.frame = CGRect(x: 0, y: 0, width: 512, height: 40)
            group.contentsScale = 2
        }
        let last = initial + added
        let marker = CGPoint(x: -1, y: -1)
        var middle: [CAShapeLayer] = []
        for i in 1...last {
            _ = reference.update(to: point(i), constrained: false)
            _ = stroke.update(to: point(i), constrained: i > initial)
            if i == initial {
                stroke.render(in: first)
                #expect(first.sublayers?.count == 2 * ((initial + 95) / 96))
                if initial == 288 && added == 200 {
                    // 三段扩为六段时，旧中段的轮廓和墨线都应保留原路径。
                    let lines = try #require(first.sublayers as? [CAShapeLayer])
                    try #require(lines.count == 6)
                    middle = [lines[1], lines[4]]
                    for line in middle {
                        let marked = try #require(line.path?.mutableCopy())
                        marked.move(to: marker)
                        line.path = marked
                    }
                }
            }
            if i == initial + 1 {
                stroke.render(in: first)
                stroke.render(in: late)
            }
        }
        // 旧屏有隐藏段，第二屏仅见过直线，第三屏此时才首次绘制。
        _ = stroke.update(to: point(last), constrained: false)
        reference.render(in: control)
        let expected = try pixels(control)
        for group in [first, late, fresh] {
            stroke.render(in: group)
            #expect(group.sublayers?.count == 2 * ((last + 95) / 96))
            #expect(try pixels(group) == expected)
        }
        for line in middle {
            #expect(line.superlayer === first && line.path?.currentPoint == marker)
        }
        stroke.finish()
        reference.finish()
        reference.render(in: control)
        let committed = try pixels(control)
        for group in [first, late, fresh] {
            stroke.render(in: group)
            let lines = try #require(group.sublayers as? [CAShapeLayer])
            try #require(lines.count == 2)
            #expect(lines[0].path === lines[1].path)
            #expect(lines[1].path?.currentPoint == point(last))
            #expect(try pixels(group) == committed)
        }
    }

    @Test func shiftReusesFinishedSegmentsAndReleasesHiddenLines() throws {
        let stroke = InkStroke(tool: .pen, start: .zero, color: .blue, width: 3)
        let group = InkLayer()
        for i in 1...400 {
            _ = stroke.update(to: CGPoint(x: i, y: i % 9), constrained: false)
        }
        stroke.render(in: group)
        let count = try #require(group.sublayers?.count)
        try #require(count > 2)
        weak var last: CAShapeLayer?
        weak var middle: CALayer?
        last = group.sublayers?.last as? CAShapeLayer
        middle = group.sublayers?[1]
        let end = CGPoint(x: 400, y: 4)
        _ = stroke.update(to: end, constrained: true)
        stroke.render(in: group)
        #expect(group.sublayers?.count == 2)
        _ = stroke.resize(to: 10)
        _ = stroke.update(to: end, constrained: false)
        stroke.render(in: group)
        #expect(group.sublayers?.count == count)
        #expect(group.sublayers?.last === last)
        #expect(last?.lineWidth == 10)
        #expect(last?.path?.currentPoint == end)

        _ = stroke.update(to: end, constrained: true)
        stroke.render(in: group)
        stroke.finish()
        stroke.render(in: group)
        CATransaction.flush()
        #expect(group.sublayers?.count == 2)
        #expect(last == nil)
        #expect(middle == nil)
    }

    @Test func constrainedClickRemainsADot() throws {
        let stroke = InkStroke(tool: .pen, start: .zero, color: .white, width: 4)
        _ = stroke.update(to: .zero, constrained: true)
        stroke.finish()
        let group = InkLayer()
        stroke.render(in: group)
        let path = try #require((group.sublayers?.last as? CAShapeLayer)?.path)
        #expect(path.currentPoint.x > 0)
        #expect(path.currentPoint.x < 0.01)
    }
}

extension InkTests {
    @Test func completedCurveKeepsAllSamplesWithAUniformOutline() throws {
        let stroke = InkStroke(tool: .pen, start: CGPoint(x: 4, y: 16), color: .white, width: 4)
        let group = InkLayer()
        group.frame = CGRect(x: 0, y: 0, width: 512, height: 32)
        for x in 5...506 {
            _ = stroke.update(to: CGPoint(x: x, y: 16), constrained: false)
        }
        stroke.render(in: group)
        #expect((group.sublayers?.count ?? 0) > 2)
        stroke.finish()
        stroke.render(in: group)
        #expect(group.sublayers?.count == 2)
        let line = try #require(group.sublayers?.last as? CAShapeLayer)
        let path = try #require(line.path)
        #expect((group.sublayers?.first as? CAShapeLayer)?.path === path)
        var samples = 0
        path.applyWithBlock { if $0.pointee.type == .addQuadCurveToPoint { samples += 1 } }
        #expect(samples == 502)
        #expect(path.currentPoint == CGPoint(x: 506, y: 16))
        #expect(stroke.update(to: .zero, constrained: true).isNull)
        let context = try #require(CGContext(data: nil, width: 1024, height: 64, bitsPerComponent: 8,
            bytesPerRow: 4096, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: 2, y: 2)
        group.render(in: context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let alpha = (20...1000).map { pixels[27 * 4096 + $0 * 4 + 3] }
        #expect((alpha.min() ?? 0) > 0)
        #expect(alpha.min() == alpha.max())
    }
}

extension InkTests {
    private func arrowPoints(_ path: CGPath) throws -> [CGPoint] {
        var points: [CGPoint] = []
        path.applyWithBlock { points.append($0.pointee.points[0]) }
        try #require(points.count == 5)
        return points
    }

    @Test(arguments: [-1, 1], [-1, 1])
    func arrowsProjectToTheNearestOfEightDirections(sx: Int, sy: Int) throws {
        // 斜率 0.41 和 0.42 分居 22.5° 两侧，交换坐标再验证 67.5° 的分界。
        let samples = [(100, 41, 100, 0), (100, 42, 71, 71), (42, 100, 71, 71), (41, 100, 0, 100)]
        let stroke = InkStroke(tool: .arrow, start: .zero, color: .red, width: 4)
        let group = InkLayer()
        for (dx, dy, x, y) in samples {
            let point = CGPoint(x: sx * dx, y: sy * dy)
            let tip = CGPoint(x: sx * x, y: sy * y)
            _ = stroke.update(to: point, constrained: true)
            stroke.render(in: group)
            let path = try #require((group.sublayers?.last as? CAShapeLayer)?.path)
            let points = try arrowPoints(path)
            #expect(points[0] == .zero)
            #expect(points[1] == tip && points[3] == tip)
            // 两个翼端关于箭杆对称，分别到起点、箭尖的距离应相等。
            let left = points[2], right = points[4]
            #expect(left != right)
            for center in [CGPoint.zero, tip] {
                let a = hypot(left.x - center.x, left.y - center.y)
                let b = hypot(right.x - center.x, right.y - center.y)
                #expect(abs(a - b) < 0.000001)
            }
        }
    }

    @Test func arrowShiftChangesAtRestAndSurvivesResizing() throws {
        let stroke = InkStroke(tool: .arrow, start: .zero, color: .green, width: 2)
        let point = CGPoint(x: 100, y: 30)
        _ = stroke.update(to: point, constrained: false)
        let free = stroke.bounds
        let dirty = stroke.update(to: point, constrained: true)
        #expect(dirty.contains(free) && dirty.contains(stroke.bounds))
        let group = InkLayer()
        _ = stroke.resize(to: 8)
        stroke.render(in: group)
        let snapped = try #require((group.sublayers?.last as? CAShapeLayer)?.path)
        #expect(try arrowPoints(snapped)[1] == CGPoint(x: 100, y: 0))
        let previous = stroke.bounds
        #expect(stroke.update(to: point, constrained: false).contains(previous))
        stroke.render(in: group)
        let restored = try #require((group.sublayers?.last as? CAShapeLayer)?.path)
        #expect(try arrowPoints(restored)[1] == point)
    }

    @Test func constrainedArrowIgnoresClicksAndTinyDrags() {
        let stroke = InkStroke(tool: .arrow, start: .zero, color: .blue, width: 4)
        #expect(stroke.update(to: .zero, constrained: true).isNull)
        _ = stroke.update(to: CGPoint(x: 2, y: 0), constrained: true)
        let previous = stroke.bounds
        #expect(stroke.isDrawable)
        #expect(stroke.update(to: CGPoint(x: 1, y: 1), constrained: true).contains(previous))
        #expect(!stroke.isDrawable && stroke.bounds.isNull)
        _ = stroke.update(to: .zero, constrained: true)
        stroke.finish()
        #expect(!stroke.isDrawable)
    }

    @Test func changingScaleWhileConstrainedUpdatesHiddenSegments() throws {
        let stroke = InkStroke(tool: .pen, start: .zero, color: .green, width: 4)
        let group = InkLayer()
        group.contentsScale = 1
        for i in 1...260 {
            _ = stroke.update(to: CGPoint(x: i, y: i % 12), constrained: false)
        }
        stroke.render(in: group)
        let count = try #require(group.sublayers?.count)
        _ = stroke.update(to: CGPoint(x: 261, y: 7), constrained: true)
        stroke.render(in: group)
        #expect(group.sublayers?.count == 2)
        group.updateScale(2)
        _ = stroke.update(to: CGPoint(x: 261, y: 7), constrained: false)
        stroke.render(in: group)
        let restored = try #require(group.sublayers)
        #expect(restored.count == count)
        #expect(restored.allSatisfy { $0.contentsScale == 2 })
    }

    @Test(arguments: [false, true])
    func horizontalAndVerticalDisplaysPreserveGlobalEndpoints(constrained: Bool) throws {
        let displays = [CGRect(x: -1024, y: -100, width: 1024, height: 768),
                        CGRect(x: 0, y: 0, width: 1600, height: 900),
                        CGRect(x: -400, y: 900, width: 1920, height: 1080),
                        CGRect(x: 120, y: -1080, width: 1920, height: 1080)]
        // 从左屏跨过主屏到上屏，吸附后的半点坐标不能按屏幕像素取整。
        let start = CGPoint(x: -500, y: -50)
        let end = CGPoint(x: 1200, y: 1451)
        let tip = constrained ? CGPoint(x: 1100.5, y: 1550.5) : end
        let stroke = InkStroke(tool: .arrow, start: start, color: .blue, width: 8)
        _ = stroke.update(to: end, constrained: constrained)
        let preview = InkLayer()
        stroke.render(in: preview)
        let path = try #require((preview.sublayers?.last as? CAShapeLayer)?.path)
        #expect(try arrowPoints(path)[1] == tip)
        stroke.finish()
        for (index, frame) in displays.enumerated() {
            let root = CALayer()
            root.frame = CGRect(origin: .zero, size: frame.size)
            let group = InkLayer()
            group.frame = root.bounds
            group.bounds = frame
            group.contentsScale = index.isMultiple(of: 2) ? 1 : 2
            root.addSublayer(group)
            stroke.render(in: group)
            let line = try #require(group.sublayers?.last as? CAShapeLayer)
            let committed = try #require(line.path)
            #expect((group.sublayers?.first as? CAShapeLayer)?.path === committed)
            #expect(committed == path)
            #expect(line.contentsScale == group.contentsScale)
            #expect(line.convert(tip, to: root) == CGPoint(x: tip.x - frame.minX, y: tip.y - frame.minY))
            #expect(line.convert(start, to: root) == CGPoint(x: start.x - frame.minX, y: start.y - frame.minY))
        }
    }
}

@MainActor
func pixels(_ root: CALayer, scale: Int = 2) throws -> Data {
    let width = Int(root.bounds.width) * scale, height = Int(root.bounds.height) * scale
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    root.render(in: context)
    return Data(bytes: try #require(context.data), count: context.bytesPerRow * context.height)
}

extension InkTests {
    @Test(arguments: [Tool.box, .ellipse], [1, 2])
    func shapeFillUsesOnlyTheInkLayer(tool: Tool, scale: Int) throws {
        let start = CGPoint(x: 12, y: 20), end = CGPoint(x: 108, y: 80)
        let stroke = InkStroke(tool: tool, start: start, color: .blue, width: 4, filled: true)
        let group = InkLayer()
        group.frame = CGRect(x: 0, y: 0, width: 120, height: 100)
        group.contentsScale = CGFloat(scale)
        _ = stroke.update(to: end, constrained: false)
        stroke.render(in: group)
        let preview = try pixels(group, scale: scale)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { preview[(y * scale * 120 + x) * scale * 4 + 3] }
        // 18% 对应约 46 级。轮廓重复填充会升到约 84 级。
        #expect((45...47).contains(alpha(60, 50)))
        #expect(alpha(12, 50) == 255)
        #expect(alpha(18, 26) == (tool == .box ? alpha(60, 50) : 0))
        stroke.finish()
        stroke.render(in: group)
        #expect(try pixels(group, scale: scale) == preview)
        let lines = try #require(group.sublayers as? [CAShapeLayer])
        try #require(lines.count == 2)
        #expect(lines[0].path === lines[1].path)
        #expect(lines[0].fillColor == nil)
        #expect(lines[1].fillColor == InkColor.blue.nsColor.withAlphaComponent(0.18).cgColor)

        // 仅去掉墨色层底色，应逐字节还原默认的空心描边。
        lines[1].fillColor = nil
        let hollow = InkStroke(tool: tool, start: start, color: .blue, width: 4)
        _ = hollow.update(to: end, constrained: false)
        hollow.finish()
        let reference = InkLayer()
        reference.frame = group.frame
        reference.contentsScale = group.contentsScale
        hollow.render(in: reference)
        #expect(try pixels(group, scale: scale) == pixels(reference, scale: scale))
    }

    @Test func committedStrokesSharePathsAndMatchPreviewPixels() throws {
        let root = CALayer()
        root.frame = CGRect(x: 0, y: 0, width: 600, height: 96)
        var drawings: [(InkStroke, InkLayer)] = []
        // 每格一笔，依次检查圆点、曲线、Shift 直线、框选、椭圆和箭头。
        for (index, tool) in [Tool.pen, .pen, .pen, .box, .ellipse, .arrow].enumerated() {
            let x = index * 100 + 16
            let stroke = InkStroke(tool: tool, start: CGPoint(x: x, y: 20), color: .white, width: 8)
            if index != 0 {
                _ = stroke.update(to: CGPoint(x: x + 32, y: 80), constrained: false)
                _ = stroke.update(to: CGPoint(x: x + 64, y: 56), constrained: index == 2)
            }
            let group = InkLayer()
            group.frame = root.bounds
            group.contentsScale = 2
            root.addSublayer(group)
            stroke.render(in: group)
            drawings.append((stroke, group))
        }
        let preview = try pixels(root)
        var paths = Set<ObjectIdentifier>()
        for (stroke, group) in drawings {
            stroke.finish()
            stroke.render(in: group)
            let outline = try #require(group.sublayers?.first as? CAShapeLayer)
            let ink = try #require(group.sublayers?.last as? CAShapeLayer)
            let path = try #require(ink.path)
            #expect(outline.path === path)
            paths.insert(ObjectIdentifier(path))
            #expect(outline.lineWidth == 9.5 && ink.lineWidth == 8)
            for line in [outline, ink] {
                #expect(line.lineCap == .round && line.lineJoin == .round)
                #expect(line.fillColor == nil)
            }
        }
        #expect(paths.count == drawings.count)
        #expect(try pixels(root) == preview)
    }

    @Test func committedGeometrySurvivesDisplayReplacement() throws {
        for tool in [Tool.pen, .box, .arrow, .ellipse] {
            let stroke = InkStroke(tool: tool, start: CGPoint(x: -500, y: -100), color: .red, width: 4)
            for index in 1...600 {
                let point = CGPoint(x: index - 500, y: (index % 71) + 80)
                _ = stroke.update(to: point, constrained: false)
            }
            stroke.finish()
            let bounds = stroke.bounds
            weak var previous: InkLayer?
            let path: CGPath = try autoreleasepool {
                let layer = InkLayer()
                previous = layer
                layer.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
                layer.bounds.origin = CGPoint(x: -1024, y: -120)
                stroke.render(in: layer)
                let rendered = try #require((layer.sublayers?.last as? CAShapeLayer)?.path)
                #expect((layer.sublayers?.first as? CAShapeLayer)?.path === rendered)
                return try #require(rendered.copy())
            }
            CATransaction.flush()
            #expect(previous == nil)
            let replacement = InkLayer()
            replacement.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
            replacement.contentsScale = 2
            stroke.render(in: replacement)
            let redrawn = try #require((replacement.sublayers?.last as? CAShapeLayer)?.path)
            #expect((replacement.sublayers?.first as? CAShapeLayer)?.path === redrawn)
            #expect(redrawn == path)
            #expect(redrawn.boundingBox.insetBy(dx: -4, dy: -4) == bounds)
            #expect(stroke.bounds == bounds)
        }
    }
}

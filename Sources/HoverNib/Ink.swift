import AppKit

// 每屏独立的预览索引。落笔期间保留被 Shift 隐藏的分段，结束后只保留最终的一对线条。
@MainActor
final class InkLayer: CALayer {
    fileprivate var pairs: [(outline: CAShapeLayer, ink: CAShapeLayer)] = []
    fileprivate var visibleCount = 0
    fileprivate var curveTailIndex = 0
    fileprivate var lineWidth: CGFloat = 0

    func updateScale(_ scale: CGFloat) {
        if contentsScale != scale { curveTailIndex = 0 }
        contentsScale = scale
        sublayers?.forEach { $0.contentsScale = scale }
        // 按住 Shift 时，曲线的其余分段不在图层树里，恢复时也要使用新的缩放。
        for pair in pairs.dropFirst(visibleCount) {
            pair.outline.contentsScale = scale
            pair.ink.contentsScale = scale
        }
    }
}

@MainActor
enum InkText {
    static func font(_ size: CGFloat) -> NSFont {
        .systemFont(ofSize: size, weight: .semibold)
    }

    // 短标注只测量一行。超出屏宽时，编辑器与落字图层使用同一个排版宽度。
    static func measure(_ text: String, font: NSFont, width: CGFloat) -> CGSize {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let string = text as NSString
        let natural = string.size(withAttributes: attributes)
        guard natural.width > width else {
            return CGSize(width: ceil(natural.width), height: ceil(natural.height))
        }
        // 高度必须测完整。提前截到屏幕高度会让末行消失，编辑器也无法判断是否溢出。
        let rect = string.boundingRect(with: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading],
                                       attributes: attributes)
        return CGSize(width: width, height: ceil(rect.height))
    }
}

/// 统一使用屏幕坐标。每次变更返回需要擦除和补绘的区域，包含描边与抗锯齿余量。
@MainActor
final class InkStroke {
    private let tool: Tool
    private let start: CGPoint
    private let color: InkColor
    private let fillColor: CGColor?
    private var width: CGFloat
    private var end: CGPoint
    private var shape: CGPath?
    private var finished = false
    private var label: NSAttributedString?
    private var textWidth = CGFloat.greatestFiniteMagnitude
    private var outline: NSColor { .black.withAlphaComponent(color == .white ? 0.65 : 0.38) }

    // 长笔迹分段保存。移动时只追加一段二次曲线，只替换最末一段的图层路径。
    private struct Part {
        static let capacity = 96
        let path = CGMutablePath()
        var count = 0
    }
    private var parts: [Part] = []
    private var anchor: CGPoint
    private var extent: CGRect

    // 零长度线段在不同后端的圆头行为不一致，保留肉眼不可见的一小段。
    private var dotEnd: CGPoint { CGPoint(x: start.x + 0.001, y: start.y) }

    init(tool: Tool, start: CGPoint, color: InkColor, width: CGFloat, filled: Bool = false) {
        self.tool = tool
        self.start = start
        self.color = color
        fillColor = filled && (tool == .box || tool == .ellipse)
            ? color.nsColor.withAlphaComponent(0.18).cgColor : nil
        self.width = width
        end = start
        anchor = start
        extent = CGRect(origin: start, size: .zero)
    }

    convenience init(text: String, origin: CGPoint, color: InkColor, size: CGFloat,
                     maxWidth: CGFloat = .greatestFiniteMagnitude) {
        self.init(tool: .text, start: origin, color: color, width: size)
        textWidth = maxWidth
        setLabel(text)
    }

    private func setLabel(_ text: String) {
        let font = InkText.font(width)
        label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color.nsColor])
        extent = CGRect(origin: start, size: InkText.measure(text, font: font, width: textWidth))
    }

    var isDrawable: Bool {
        switch tool {
        case .pen: true
        case .box, .ellipse, .arrow: shape != nil
        case .text: (label?.length ?? 0) > 0
        }
    }

    var hasShape: Bool { shape != nil }

    private var padding: CGFloat { tool == .text ? max(5, width * 0.2) : width / 2 + 2 }

    var bounds: CGRect {
        guard isDrawable else { return .null }
        return (shape?.boundingBox ?? extent).insetBy(dx: -padding, dy: -padding)
    }

    func update(to point: CGPoint, constrained: Bool) -> CGRect {
        guard !finished else { return .null }
        let previous = bounds
        switch tool {
        case .pen:
            let wasStraight = shape != nil
            // 直线预览保持不动时，隐藏轨迹的末端也可能已向前移动。
            let changed = recordPenSample(at: point)
            if constrained {
                let tip = point == start ? dotEnd : point
                guard shape?.currentPoint != tip else { return .null }
                let line = CGMutablePath()
                line.move(to: start)
                line.addLine(to: tip)
                shape = line
            } else {
                shape = nil
                if !wasStraight { return changed }
            }
        case .box, .ellipse:
            var dx = point.x - start.x
            var dy = point.y - start.y
            if constrained {
                let side = max(abs(dx), abs(dy))
                dx = dx < 0 ? -side : side
                dy = dy < 0 ? -side : side
            }
            let rect = CGRect(x: start.x, y: start.y, width: dx, height: dy).standardized
            if rect.isEmpty {
                shape = nil
            } else if tool == .ellipse {
                shape = CGPath(ellipseIn: rect, transform: nil)
            } else {
                shape = CGPath(rect: rect, transform: nil)
            }
        case .arrow:
            let tip = constrained ? snappedArrowTip(point) : point
            guard tip != end else { return .null }
            end = tip
            shape = arrow(to: tip)
        case .text:
            return .null
        }
        return previous.union(bounds)
    }

    @discardableResult
    func recordPenSample(at point: CGPoint) -> CGRect {
        guard point != end else { return .null }
        let middle = CGPoint(x: (end.x + point.x) / 2, y: (end.y + point.y) / 2)
        if parts.isEmpty || parts.last?.count == Part.capacity {
            let part = Part()
            part.path.move(to: anchor)
            parts.append(part)
        }
        let index = parts.count - 1
        let region = CGRect(origin: anchor, size: .zero)
            .union(CGRect(origin: end, size: .zero))
            .union(CGRect(origin: point, size: .zero))
        parts[index].path.addQuadCurve(to: middle, control: end)
        parts[index].count += 1
        extent = extent.union(region)
        anchor = middle
        end = point
        return region.insetBy(dx: -padding, dy: -padding)
    }

    // 以 22.5° 为分界，将指针正交投影到最近的水平线、垂直线或对角线。
    private func snappedArrowTip(_ point: CGPoint) -> CGPoint {
        let dx = point.x - start.x
        let dy = point.y - start.y
        let slope = tan(CGFloat.pi / 8)
        if abs(dy) <= abs(dx) * slope { return CGPoint(x: point.x, y: start.y) }
        if abs(dx) <= abs(dy) * slope { return CGPoint(x: start.x, y: point.y) }
        let side = (abs(dx) + abs(dy)) / 2
        return CGPoint(x: start.x + copysign(side, dx), y: start.y + copysign(side, dy))
    }

    private func arrow(to point: CGPoint) -> CGPath? {
        let dx = point.x - start.x
        let dy = point.y - start.y
        let length = hypot(dx, dy)
        guard length >= 2 else { return nil }
        let scale = min(0.45, (9 + width * 2.6) / length)
        let base = CGPoint(x: point.x - scale * dx, y: point.y - scale * dy)
        let x = dy * scale * 0.55
        let y = dx * scale * 0.55
        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: point)
        path.move(to: CGPoint(x: base.x - x, y: base.y + y))
        path.addLine(to: point)
        path.addLine(to: CGPoint(x: base.x + x, y: base.y - y))
        return path
    }

    func resize(to width: CGFloat) -> CGRect {
        guard self.width != width else { return .null }
        let previous = bounds
        self.width = width
        if tool == .arrow { shape = arrow(to: end) }
        if let label { setLabel(label.string) }
        return previous.union(bounds)
    }

    func finish() {
        if shape == nil, let first = parts.first {
            // 抬笔时一次性合并，避免分段接头重复叠加半透明轮廓。
            let path = first.path
            for part in parts.dropFirst() { path.addPath(part.path) }
            path.addLine(to: end)
            shape = path
        }
        parts.removeAll()
        finished = true
    }

    // 每块显示器各有一组图层。所有轮廓位于墨水下方，分段连接处不会出现黑边。
    func render(in group: InkLayer) {
        if let label {
            // 单独绘制底衬，避免直接描边在中文笔画交叠处留下细缝。
            let border = NSMutableAttributedString(attributedString: label)
            border.addAttributes([.strokeWidth: -160 / width, .strokeColor: outline],
                                 range: NSRange(location: 0, length: label.length))
            let background = CATextLayer()
            background.shadowOpacity = 0.35
            background.shadowOffset = CGSize(width: 0, height: -1)
            background.shadowRadius = 1
            background.string = border
            let text = CATextLayer()
            text.string = label
            let multiline = extent.width >= textWidth || label.string.contains(where: \.isNewline)
            for layer in [background, text] {
                layer.contentsScale = group.contentsScale
                layer.isWrapped = multiline
                layer.frame = extent.integral.insetBy(dx: layer.isWrapped ? 0 : -2, dy: -2)
                layer.alignmentMode = layer.isWrapped ? .left : .center
            }
            group.sublayers = [background, text]
            return
        }

        let count = shape == nil ? max(1, parts.count) : 1
        let existing = group.visibleCount
        defer {
            if finished {
                group.pairs.removeAll()
                group.visibleCount = 0
                group.curveTailIndex = 0
            }
        }

        func makeLine(_ color: NSColor, width: CGFloat, fill: CGColor? = nil) -> CAShapeLayer {
            let line = CAShapeLayer()
            line.frame = group.bounds
            line.bounds = group.bounds
            line.contentsScale = group.contentsScale
            line.lineCap = .round
            line.lineJoin = .round
            line.fillColor = fill
            line.strokeColor = color.cgColor
            line.lineWidth = width
            return line
        }
        if existing != count || finished {
            // 预览时直接更新 path。显式赋过值的属性会遮住 style，抬笔时换一个轮廓层。
            if finished && existing > 0 {
                group.pairs[0].outline = makeLine(outline, width: width + 1.5)
            }
            while group.pairs.count < count {
                group.pairs.append((makeLine(outline, width: width + 1.5),
                                    makeLine(color.nsColor, width: width, fill: fillColor)))
            }
            let visible = group.pairs.prefix(count)
            group.sublayers = visible.map(\.outline) + visible.map(\.ink)
            group.visibleCount = count
        }
        if group.lineWidth != width && existing > 0 {
            group.curveTailIndex = 0
            for pair in group.pairs {
                pair.outline.lineWidth = width + 1.5
                pair.ink.lineWidth = width
            }
        }
        group.lineWidth = width

        func updatePath(at i: Int) {
            let path: CGPath
            if let shape {
                path = shape
            } else if i < count - 1 {
                path = parts[i].path
            } else {
                let tail = parts.last?.path.mutableCopy() ?? CGMutablePath()
                if parts.isEmpty { tail.move(to: start) }
                tail.addLine(to: parts.isEmpty ? dotEnd : end)
                path = tail
            }
            let pair = group.pairs[i]
            pair.ink.path = path
            if finished, let committed = pair.ink.path {
                // path 赋值总会复制。用 style 让轮廓和模型复用墨色层的不可变快照。
                let style: NSDictionary = [#keyPath(CAShapeLayer.path): committed]
                pair.outline.setValue(style, forKey: #keyPath(CALayer.style))
                if shape != nil { shape = committed }
            } else {
                pair.outline.path = path
            }
        }
        if shape != nil {
            updatePath(at: 0)
            return
        }
        // 直线只覆盖首段。其余曲线从这块屏幕上次的尾段开始补绘，去掉旧的半个采样。
        if existing == 1 && group.curveTailIndex > 0 { updatePath(at: 0) }
        for i in group.curveTailIndex..<count { updatePath(at: i) }
        group.curveTailIndex = count - 1
    }
}

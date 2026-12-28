import AppKit

final class Canvas: NSView {
    private static let hitFill = CGColor(gray: 0, alpha: 1 / 255)
    weak var session: Session?
    let screenFrame: CGRect
    fileprivate let editorMaxY: CGFloat
    private var groups = [ObjectIdentifier: InkLayer]()
    private var pending: InkStroke?

    init(screen: NSScreen, session: Session) {
        self.session = session
        screenFrame = screen.frame
        editorMaxY = screen.visibleFrame.maxY
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
    }

    required init?(coder: NSCoder) { return nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        // 保留一个透明度级别，避免 WindowServer 把完全透明的像素当作穿透区域。
        layer?.backgroundColor = Self.hitFill
        flushStroke()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let scale = window?.backingScaleFactor else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for group in groups.values { group.updateScale(scale) }
        CATransaction.commit()
    }

    // 每个采样点都已写入矢量轨迹。利用 AppKit 的同帧合并，仅在提交时复制末段路径。
    func invalidate(_ stroke: InkStroke) {
        guard pending !== stroke else { return }
        flushStroke()
        pending = stroke
        needsDisplay = true
    }

    func flushStroke() {
        guard let stroke = pending else { return }
        pending = nil
        display(stroke)
    }

    func finish(_ stroke: InkStroke) {
        guard pending === stroke || groups[ObjectIdentifier(stroke)] != nil else { return }
        pending = nil
        display(stroke)
    }

    func setInkHidden(_ hidden: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for group in groups.values { group.isHidden = hidden }
        CATransaction.commit()
    }

    func display(_ stroke: InkStroke) {
        guard screenFrame.intersects(stroke.bounds) else { remove(stroke); return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let id = ObjectIdentifier(stroke)
        let group = groups[id] ?? InkLayer()
        if group.superlayer == nil {
            group.frame = bounds
            group.bounds = screenFrame
            group.contentsScale = window?.backingScaleFactor ?? 2
            group.isHidden = session?.isPeeking == true
            layer?.addSublayer(group)
            groups[id] = group
        }
        stroke.render(in: group)
        CATransaction.commit()
    }

    func remove(_ stroke: InkStroke) {
        if pending === stroke { pending = nil }
        groups.removeValue(forKey: ObjectIdentifier(stroke))?.removeFromSuperlayer()
    }

    func clear() {
        pending = nil
        for group in groups.values { group.removeFromSuperlayer() }
        groups.removeAll()
    }

    override func resetCursorRects() {
        if let cursor = session?.cursor { addCursorRect(bounds, cursor: cursor) }
    }

    private func point(_ event: NSEvent) -> CGPoint {
        let pos = event.locationInWindow
        return CGPoint(x: screenFrame.minX + pos.x, y: screenFrame.minY + pos.y)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        let flags = event.modifierFlags
        session?.begin(at: point(event), on: self, constrained: flags.contains(.shift), filled: flags.contains(.option))
    }

    override func mouseDragged(with event: NSEvent) {
        session?.drag(to: point(event), constrained: event.modifierFlags.contains(.shift))
    }

    override func mouseUp(with event: NSEvent) {
        session?.endStroke(at: point(event), constrained: event.modifierFlags.contains(.shift))
    }

    override func scrollWheel(with event: NSEvent) { session?.scroll(event) }

    static func penCursor(_ color: InkColor, diameter: CGFloat) -> NSCursor {
        let side = ceil(diameter / 2) * 2 + 8
        let size = CGSize(width: side, height: side)
        let ink = color.nsColor
        let image = NSImage(size: size, flipped: false) { rect in
            let inset = (side - diameter) / 2
            let ring = NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset))
            for (stroke, weight) in [(NSColor.black.withAlphaComponent(0.7), 3.5), (.white, 2.5), (ink, 1.5)] {
                stroke.setStroke()
                ring.lineWidth = weight
                ring.stroke()
            }
            return true
        }
        return NSCursor(image: image, hotSpot: CGPoint(x: side / 2, y: side / 2))
    }
}

// 保留完整的 NSTextInputClient 路径，由系统管理拼音组字、候选窗与插入点。
final class InlineEditor: NSTextView {
    private(set) weak var session: Session?
    private(set) var anchor = CGPoint.zero
    private(set) var exceedsScreen = false
    private var area = CGRect.zero
    private var styleChangedDuringComposition = false

    // 历史跟随草稿，重建面板时继续使用同一个 TextKit 撤销栈。
    private let history = UndoManager()
    private static let historyNotifications: [Notification.Name] = [
        .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange
    ]
    override var undoManager: UndoManager? { history }

    // 组字范围由输入法管理，确认候选词前保留原文和选区。
    var draftUndoManager: UndoManager? { hasMarkedText() ? nil : undoManager }

    convenience init(at point: CGPoint, session: Session) {
        self.init(frame: CGRect(x: 0, y: 0, width: 120, height: 48))
        self.session = session
        anchor = point
        isRichText = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        allowsUndo = true
        isHorizontallyResizable = false
        isVerticallyResizable = false
        textContainer?.lineFragmentPadding = 0
        textContainer?.lineBreakMode = .byWordWrapping
        textContainer?.widthTracksTextView = true
        textContainerInset = NSSize(width: 8, height: 4)
        drawsBackground = false
        appearance = NSAppearance(named: .darkAqua)
        updateStyle()
        for name in Self.historyNotifications {
            NotificationCenter.default.addObserver(self, selector: #selector(historyDidChange),
                                                   name: name, object: history)
        }
    }

    func attach(to canvas: Canvas) {
        // 仅避让顶部菜单栏，保留画布在 Dock 所在边的可用空间。
        area = canvas.screenFrame
        area.size.height = canvas.editorMaxY - area.minY
        area = area.insetBy(dx: 4, dy: 4)
        maxSize = CGSize(width: area.width, height: CGFloat.greatestFiniteMagnitude)
        // 只限制可见区域。TextKit 仍能排完整篇文字并把插入点滚入视野。
        let scroll = NSScrollView(frame: frame)
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.wantsLayer = true
        scroll.layer?.cornerCurve = .continuous
        scroll.layer?.cornerRadius = 8
        scroll.layer?.masksToBounds = true
        scroll.layer?.backgroundColor = DesignTokens.editorBackground.cgColor
        scroll.layer?.borderWidth = DesignTokens.edge
        canvas.addSubview(scroll)
        scroll.documentView = self
        fit()
        canvas.window?.makeFirstResponder(self)
    }

    func detach() {
        let scroll = enclosingScrollView
        window?.makeFirstResponder(scroll?.superview)
        scroll?.documentView = nil
        scroll?.removeFromSuperview()
    }

    func finish() {
        session = nil
        detach()
        breakUndoCoalescing()
        NotificationCenter.default.removeObserver(self, name: nil, object: history)
        history.removeAllActions()
    }

    func updateStyle() {
        guard let session else { return }
        font = InkText.font(session.textSize)
        textColor = session.color.nsColor
        insertionPointColor = .white
        styleChangedDuringComposition = hasMarkedText()
        fit()
    }

    override func didChangeText() {
        super.didChangeText()
        // 确认候选词时 TextKit 可能恢复开始组字时的输入属性。
        if styleChangedDuringComposition && !hasMarkedText() { updateStyle() }
        else { fit() }
    }

    // TextKit 会连同局部文字恢复旧属性，且不一定调用 didChangeText。按会话样式统一全文后再重排。
    @objc private func historyDidChange(_ notification: Notification) { updateStyle() }

    private func fit() {
        guard let session, let scroll = enclosingScrollView, let window else { return }
        let font = InkText.font(session.textSize)
        let measured = InkText.measure(string.isEmpty ? "字" : string, font: font, width: textLimit.width)
        let size = CGSize(width: min(area.width, max(96, measured.width + 32)),
                          height: measured.height + 2 * textContainerInset.height)
        let visible = CGSize(width: size.width, height: min(area.height, size.height))
        let origin = CGPoint(x: anchor.x - textContainerInset.width, y: anchor.y - visible.height / 2)
        let viewport = area.placing(visible, at: origin)
        let next = window.convertFromScreen(viewport)
        let wasOver = exceedsScreen
        exceedsScreen = size.height > area.height
        scroll.layer?.borderColor = (exceedsScreen ? NSColor.systemOrange : NSColor.white.withAlphaComponent(0.24)).cgColor
        if scroll.frame != next { scroll.frame = next }
        if frame.size != size { setFrameSize(size) }
        if exceedsScreen || wasOver { scrollRangeToVisible(selectedRange()) }
        session.avoidEditor(viewport)
        if exceedsScreen && !wasOver { session.showTextLimit() }
        // 右、上边缘输入时编辑框会移动，通知输入法重新询问候选窗锚点。
        if window.firstResponder === self { inputContext?.invalidateCharacterCoordinates() }
    }

    var textLimit: CGSize {
        CGSize(width: max(1, area.width - 2 * textContainerInset.width),
               height: max(1, area.height - 2 * textContainerInset.height))
    }

    var globalOrigin: CGPoint {
        guard let scroll = enclosingScrollView, let window else { return anchor }
        let point = CGPoint(x: scroll.frame.minX + textContainerInset.width,
                            y: scroll.frame.minY + textContainerInset.height)
        return window.convertPoint(toScreen: point)
    }

    override func insertNewline(_ sender: Any?) { session?.finishEditing(commit: true) }
    override func cancelOperation(_ sender: Any?) { session?.finishEditing(commit: false) }
    override func scrollWheel(with event: NSEvent) { session?.scroll(event) }
}

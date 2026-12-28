import AppKit

@MainActor
private func drawTemplate(_ image: NSImage, in rect: CGRect, on view: NSView) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
    image.draw(in: rect)
    DesignTokens.ink(view).setFill()
    rect.fill(using: .sourceIn)
    context.endTransparencyLayer()
}

private extension Action {
    var symbol: String? {
        switch self {
        case .tool(let tool): tool.symbol
        case .color, .thin, .medium, .thick, .decrease, .increase, .peek, .redo: nil
        case .undo: "arrow.uturn.backward"
        case .clear: "trash"
        case .exit: "xmark"
        }
    }
}

// 由应用委托在各次标注之间保留，只记最近一次手动放下的位置。
@MainActor
final class ToolbarPosition {
    private var last: (screenID: CGDirectDisplayID, offset: CGPoint)?

    private func screenID(_ screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    func remember(_ origin: CGPoint, on screen: NSScreen) {
        guard let id = screenID(screen) else { return }
        let area = screen.visibleFrame
        last = (id, CGPoint(x: origin.x - area.minX, y: origin.y - area.minY))
    }

    func frame(on screen: NSScreen) -> CGRect {
        let area = screen.visibleFrame
        let size = DesignTokens.toolbarSize
        let origin: CGPoint
        if let last, last.screenID == screenID(screen) {
            origin = CGPoint(x: area.minX + last.offset.x, y: area.minY + last.offset.y)
        } else {
            origin = CGPoint(x: (area.midX - size.width / 2).rounded(), y: area.minY + 24)
        }
        return area.placing(size, at: origin)
    }
}

@MainActor
final class Toolbar {
    enum Hint {
        case action(Action)
        case size(String, String)
        case textLimit
    }

    private let surface: Surface
    private let indicator = SelectionView()
    private var buttons = [ToolButton]()
    private let panel: Panel
    private var tooltip: HintPanel?
    private var showingSize = false
    private var delay: Task<Void, Never>?
    private var faded = false
    private var editorMove: (original: CGPoint, temporary: CGPoint)?
    weak var session: Session? { didSet { refreshShortcuts() } }

    func refreshShortcuts() {
        hideTip()
        guard let session else { return }
        for button in buttons { button.updateShortcutHelp(session.shortcuts, language: session.language) }
    }

    init(screen: NSScreen, position: ToolbarPosition = ToolbarPosition()) {
        let frame = position.frame(on: screen)
        let size = frame.size
        panel = Panel(frame: frame, levelOffset: 1)
        surface = Surface(size: size, radius: DesignTokens.radius)
        panel.contentView = surface
        indicator.wantsLayer = true
        indicator.layer?.cornerRadius = DesignTokens.radius - DesignTokens.inset
        indicator.layer?.cornerCurve = .continuous
        indicator.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.25).cgColor
        indicator.layer?.borderWidth = DesignTokens.edge
        surface.addSubview(indicator)
        let grip = Grip(frame: CGRect(x: DesignTokens.inset, y: DesignTokens.inset,
                                      width: DesignTokens.gripWidth, height: DesignTokens.control))
        grip.onDrop = { [weak self] origin, screen in
            self?.editorMove = nil
            position.remember(origin, on: screen)
        }
        surface.addSubview(grip)

        var x = grip.frame.maxX
        func divider() {
            let line = NSView(frame: CGRect(x: x + 8, y: 16, width: DesignTokens.edge, height: 20))
            line.wantsLayer = true
            line.layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.3).cgColor
            surface.addSubview(line)
            x += DesignTokens.dividerSpacing
        }
        func add(_ action: Action, spacing: CGFloat) {
            let side = min(DesignTokens.control, spacing)
            let rect = CGRect(x: x + (spacing - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            let button = ToolButton(frame: rect, action: action)
            button.toolbar = self
            buttons.append(button)
            surface.addSubview(button)
            x += spacing
        }
        divider()
        for tool in Tool.toolbarSlots { add(.tool(tool), spacing: DesignTokens.toolSpacing) }
        divider()
        for color in InkColor.allCases { add(.color(color), spacing: DesignTokens.colorSpacing) }
        divider()
        for action in [Action.undo, .clear, .exit] { add(action, spacing: DesignTokens.control) }
    }

    func show() {
        refresh(animated: false)
        panel.orderFrontRegardless()
    }

    func close() {
        hideTip()
        tooltip?.close()
        tooltip = nil
        indicator.layer?.removeAllAnimations()
        panel.orderOut(nil)
        panel.close()
    }

    func refresh(animated: Bool = true) {
        guard let session else { return }
        for button in buttons {
            button.refresh(for: session)
            if button.action == .tool(session.tool), indicator.frame != button.frame {
                // 模型位置立即到位，连续切换从当前显示位置接续，尺寸提示也能对准目标工具。
                let previous = indicator.layer?.presentation()?.position ?? indicator.layer?.position
                indicator.frame = button.frame
                guard let layer = indicator.layer else { continue }
                layer.removeAnimation(forKey: "selection")
                if animated, !DesignTokens.reduceMotion, let previous {
                    let slide = CABasicAnimation(keyPath: "position")
                    slide.fromValue = previous
                    slide.toValue = layer.position
                    slide.duration = DesignTokens.duration
                    slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    layer.add(slide, forKey: "selection")
                }
            }
        }
    }

    func avoid(_ point: CGPoint?) {
        if point != nil && faded { return }
        let distance = DesignTokens.avoidance
        let near = point.map { panel.frame.insetBy(dx: -distance, dy: -distance).contains($0) } ?? false
        guard near != faded else { return }
        faded = near
        hideTip()
        panel.ignoresMouseEvents = near
        let alpha = near ? DesignTokens.fadedAlpha : 1
        if panel.isVisible {
            DesignTokens.animate { panel.animator().alphaValue = alpha }
        } else {
            panel.alphaValue = alpha
        }
    }

    func avoid(editor: CGRect?) {
        let frame = panel.frame
        // 拖动后以用户选定的位置为准，后续重排也不能恢复到拖动前。
        if let move = editorMove, move.temporary != frame.origin { editorMove = nil }
        if let editor {
            guard frame.intersects(editor), let area = panel.screen?.visibleFrame,
                  let origin = Self.position(for: frame, clearOf: editor, in: area) else { return }
            let original = editorMove?.original ?? frame.origin
            hideTip()
            panel.setFrameOrigin(origin)
            editorMove = (original, panel.frame.origin)
        } else if let move = editorMove {
            hideTip()
            panel.setFrameOrigin(move.original)
            editorMove = nil
        }
    }

    // 停在空余较多一侧的屏幕边缘，避免每增加一行都跟着移动。
    static func position(for frame: CGRect, clearOf editor: CGRect, in area: CGRect) -> CGPoint? {
        let above = area.maxY - editor.maxY
        let below = editor.minY - area.minY
        // 窗口原点会对齐到整点，余量向下取整，避免挤回半点。
        let margin = min(DesignTokens.inset, floor(max(above, below) - frame.height))
        guard margin >= 0, frame.width <= area.width else { return nil }
        let y = above >= below ? area.maxY - frame.height - margin : area.minY + margin
        return area.placing(frame.size, at: CGPoint(x: frame.minX, y: y)).origin
    }

    func hideTip() {
        delay?.cancel()
        delay = nil
        tooltip?.hide()
        showingSize = false
    }

    fileprivate func hover(_ button: ToolButton) {
        hideTip()
        guard !faded else { return }
        delay = Task { [weak self, weak button] in
            do { try await Task.sleep(for: DesignTokens.hoverDelay) } catch { return }
            guard let self, let button else { return }
            self.tip(.action(button.action), above: button.frame)
        }
    }

    func indicateSize(text: Bool, value: CGFloat) {
        guard !faded else { return }
        let number = value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
        if showingSize {
            delay?.cancel()
            tooltip?.setValue(number + " pt")
        } else {
            hideTip()
            guard let session else { return }
            tip(.size(session.language.sizeTitle(textTool: text), number + " pt"), above: indicator.frame)
        }
        dismissTip(after: DesignTokens.sizeDuration)
    }

    func indicateTextLimit() {
        hideTip()
        tip(.textLimit, above: indicator.frame)
        dismissTip(after: .seconds(3))
    }

    private func dismissTip(after duration: Duration) {
        delay = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            self?.hideTip()
        }
    }

    func tip(_ hint: Hint, above anchor: CGRect) {
        guard let screen = panel.screen, let session else { return }
        let tip = tooltip ?? HintPanel()
        tooltip = tip
        if case .size = hint { showingSize = true } else { showingSize = false }
        tip.show(hint, above: anchor, toolbar: panel, screen: screen, shortcuts: session.shortcuts, language: session.language)
    }
}

private final class SelectionView: NSView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.borderColor = DesignTokens.ink(self).withAlphaComponent(0.6).cgColor
    }
}

// 悬停提示与尺寸共用一个窗口，仅在本次会话首次显示时创建。
@MainActor
private final class HintPanel {
    private let panel: Panel
    private let title: NSTextField
    private let key = KeyBadge("", frame: CGRect(x: 0, y: 8, width: 20, height: 20))
    private let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    private var toolRows = [ToolShortcutRow]()

    init() {
        let size = CGSize(width: 120, height: 36)
        // 提示与工具条同层，前置时也不会盖住快捷键设置。
        panel = Panel(frame: CGRect(origin: .zero, size: size), levelOffset: 1)
        panel.ignoresMouseEvents = true
        title = label("", font: font, frame: .zero)
        let surface = Surface(size: size, radius: DesignTokens.hintRadius)
        surface.addSubview(title)
        surface.addSubview(key)
        panel.contentView = surface
    }

    func show(_ hint: Toolbar.Hint, above anchor: CGRect, toolbar: Panel, screen: NSScreen,
              shortcuts: AnnotationShortcuts, language: AppLanguage) {
        let size: CGSize
        switch hint {
        case .action(.tool(let tool)): size = layoutTool(tool, shortcuts: shortcuts, language: language)
        case .action(let action): size = layoutLabel((language.title(action), shortcuts[action].display(in: language)))
        case .size(let name, let value): size = layoutLabel((name, value), keyWidth: 64)
        case .textLimit: size = layoutLabel((language.textLimit, language.text("滚轮", "Scroll")))
        }
        let safe = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let top = toolbar.frame.maxY + 8
        let origin = CGPoint(x: toolbar.frame.minX + anchor.midX - size.width / 2,
                             y: top + size.height > safe.maxY ? toolbar.frame.minY - size.height - 8 : top)
        panel.setFrame(safe.placing(size, at: origin), display: true)
        if toolbar.isVisible { panel.orderFrontRegardless() }
    }

    private func layoutTool(_ tool: Tool, shortcuts: AnnotationShortcuts, language: AppLanguage) -> CGSize {
        let tools = tool.alternateShape.map { [tool, $0] } ?? [tool]
        let keys = tools.map { shortcuts[.tool($0)].display(in: language) }
        let widest = keys.reduce(CGFloat(20)) { max($0, KeyBadge.width(for: $1)) }
        let width = DesignTokens.toolHintWidth + widest - 20
        let height: CGFloat = tools.count == 2 ? 88 : 36
        key.isHidden = true
        title.isHidden = tools.count == 1
        if !title.isHidden {
            title.stringValue = language.shapeHint
            title.frame = CGRect(x: 12, y: 8, width: width - 24, height: 16)
        }
        // 两个形状在同一提示窗内分别配对键位，切回其他工具时复用第一行。
        while toolRows.count < tools.count {
            let row = ToolShortcutRow(width: width - 24)
            panel.contentView?.addSubview(row)
            toolRows.append(row)
        }
        for (index, row) in toolRows.enumerated() {
            row.isHidden = index >= tools.count
            guard !row.isHidden else { continue }
            row.setFrameSize(CGSize(width: width - 24, height: DesignTokens.shortcutHeight))
            row.configure(tools[index], shortcut: keys[index], minimumWidth: widest, language: language)
            let y = height - 8 - row.frame.height - CGFloat(index) * DesignTokens.shortcutSpacing
            row.setFrameOrigin(CGPoint(x: 12, y: y))
        }
        return CGSize(width: width, height: height)
    }

    private func layoutLabel(_ hint: (String, String), keyWidth: CGFloat? = nil) -> CGSize {
        for row in toolRows { row.isHidden = true }
        title.isHidden = false
        key.isHidden = false
        let keyWidth = keyWidth ?? KeyBadge.width(for: hint.1)
        let titleWidth = DesignTokens.textWidth(hint.0, font: font) + 4
        title.stringValue = hint.0
        title.frame = CGRect(x: 12, y: 10, width: titleWidth, height: 16)
        key.frame = CGRect(x: 20 + titleWidth, y: 8, width: keyWidth, height: 20)
        key.setText(hint.1)
        return CGSize(width: 28 + titleWidth + keyWidth, height: 36)
    }

    func setValue(_ text: String) { key.setText(text) }
    func hide() { if panel.isVisible { panel.orderOut(nil) } }
    func close() { panel.close() }
}

private final class Grip: NSView {
    var onDrop: ((CGPoint, NSScreen) -> Void)?
    private var dragOffset = CGPoint.zero
    private var startOrigin = CGPoint.zero
    private var drop: (origin: CGPoint, screen: NSScreen)?
    private let image = Brand.template(size: 16)

    override func draw(_ dirtyRect: NSRect) {
        drawTemplate(image, in: CGRect(x: 8, y: 10, width: 16, height: 16), on: self)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        dragOffset = event.locationInWindow
        startOrigin = window?.frame.origin ?? .zero
        drop = nil
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? window.screen else { return }
        let origin = CGPoint(x: point.x - dragOffset.x, y: point.y - dragOffset.y)
        window.setFrameOrigin(screen.visibleFrame.insetBy(dx: 8, dy: 8).placing(window.frame.size, at: origin).origin)
        drop = window.frame.origin == startOrigin ? nil : (window.frame.origin, screen)
    }

    override func mouseUp(with event: NSEvent) {
        NSCursor.openHand.set()
        if let drop { onDrop?(drop.origin, drop.screen) }
        drop = nil
    }
}

private final class ToolButton: NSView {
    private(set) var action: Action
    weak var toolbar: Toolbar?
    private let icon: NSImage?
    private lazy var ellipseIcon = Self.makeIcon(for: .tool(.ellipse))
    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var pressed = false { didSet { if pressed != oldValue { needsDisplay = true } } }
    private var selected = false {
        didSet {
            if selected != oldValue {
                needsDisplay = true
                setAccessibilityValue(selected)
            }
        }
    }

    private static func makeIcon(for action: Action) -> NSImage? {
        action.symbol.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: DesignTokens.symbolSize, weight: .medium))
        }
    }

    init(frame: CGRect, action: Action) {
        self.action = action
        icon = Self.makeIcon(for: action)
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited], owner: self))
    }

    func updateShortcutHelp(_ shortcuts: AnnotationShortcuts, language: AppLanguage) {
        setAccessibilityLabel(language.title(action))
        let key = shortcuts[action].display(in: language)
        if case .tool(let tool) = action, tool.alternateShape != nil {
            let box = shortcuts[.tool(.box)].display(in: language)
            let ellipse = shortcuts[.tool(.ellipse)].display(in: language)
            setAccessibilityHelp(language.shapeHelp(box: box, ellipse: ellipse))
        } else if case .tool(let tool) = action {
            let gesture = language.gesture(tool)
            setAccessibilityHelp(language.text("快捷键 \(key)。\(gesture)。", "Shortcut \(key). \(gesture)."))
        } else {
            setAccessibilityHelp(language.text("快捷键 \(key)。", "Shortcut \(key)."))
        }
    }

    required init?(coder: NSCoder) { return nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }

    func refresh(for session: Session) {
        if case .tool(let tool) = action, tool.alternateShape == session.shapeTool {
            action = .tool(session.shapeTool)
            setAccessibilityLabel(session.language.title(action))
            needsDisplay = true
        }
        selected = action == .tool(session.tool) || action == .color(session.color)
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = DesignTokens.ink(self)
        if hovered || pressed {
            ink.withAlphaComponent(pressed ? DesignTokens.pressedAlpha : DesignTokens.hoverAlpha).setFill()
            NSBezierPath(ovalIn: bounds).fill()
        }
        if case .color(let color) = action {
            let dotInset = (bounds.width - DesignTokens.dotDiameter) / 2
            let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: dotInset, dy: dotInset))
            color.nsColor.setFill()
            dot.fill()
            ink.withAlphaComponent(0.38).setStroke()
            dot.lineWidth = 0.75
            dot.stroke()
            if selected {
                ink.setStroke()
                let ringInset = (bounds.width - DesignTokens.ringDiameter) / 2
                let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: ringInset, dy: ringInset))
                ring.lineWidth = 1.75
                ring.stroke()
            }
        } else if action == .tool(.text) {
            let glyph = NSBezierPath()
            glyph.lineWidth = 2
            glyph.lineCapStyle = .round
            glyph.lineJoinStyle = .round
            glyph.move(to: CGPoint(x: 11, y: 23))
            glyph.line(to: CGPoint(x: 11, y: 25))
            glyph.line(to: CGPoint(x: 25, y: 25))
            glyph.line(to: CGPoint(x: 25, y: 23))
            glyph.move(to: CGPoint(x: 18, y: 25))
            glyph.line(to: CGPoint(x: 18, y: 11))
            ink.setStroke()
            glyph.stroke()
        } else if let icon = action == .tool(.ellipse) ? ellipseIcon : icon {
            let size = icon.size
            let rect = CGRect(x: (bounds.midX - size.width / 2).rounded(), y: (bounds.midY - size.height / 2).rounded(),
                              width: size.width, height: size.height)
            drawTemplate(icon, in: rect, on: self)
        }
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; toolbar?.hover(self) }
    override func mouseExited(with event: NSEvent) { hovered = false; toolbar?.hideTip() }
    override func mouseDown(with event: NSEvent) { pressed = true; toolbar?.hideTip() }
    override func mouseDragged(with event: NSEvent) { pressed = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        pressed = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { _ = accessibilityPerformPress() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let session = toolbar?.session else { return false }
        if selected, case .tool(let tool) = action, let alternate = tool.alternateShape {
            session.perform(.tool(alternate))
        } else {
            session.perform(action)
        }
        return true
    }

    override func scrollWheel(with event: NSEvent) { toolbar?.session?.scroll(event) }
}

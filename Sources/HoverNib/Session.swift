import AppKit
import Carbon.HIToolbox

@MainActor
final class Session: NSObject, NSWindowDelegate {
    private var windows = [Panel]()
    private var canvases = [Canvas]()
    private var visibleFrames = [CGRect]()
    private var deferredRebuild: (() -> Void)?
    private var toolbar: Toolbar?
    private let toolbarPosition: ToolbarPosition
    let shortcuts: AnnotationShortcuts
    var language: AppLanguage {
        didSet {
            // 只刷新工具条文案，保留现有画布、文字输入和撤销顺序。
            if language != oldValue { toolbar?.refreshShortcuts() }
        }
    }
    private var peekCode: Int?
    private var repeatingAction: Action?
    private var monitor: Any?
    private var editor: InlineEditor?
    private(set) var strokes = [InkStroke]()
    private var undone = [InkStroke]()
    private var current: InkStroke?
    private var lastPoint = CGPoint.zero
    private enum StrokeConstraint: Equatable { case free, held, released(at: CGPoint) }
    private var constraint = StrokeConstraint.free
    private static let releaseTolerance: CGFloat = 2
    private let exit: () -> Void

    private struct CursorKey: Hashable {
        let color: InkColor
        let diameter: CGFloat
    }
    private var penCursors: [CursorKey: NSCursor] = [:]

    private(set) var tool = Tool.pen
    private(set) var shapeTool = Tool.box
    private(set) var color = InkColor.red
    private(set) var width: CGFloat = 4
    private(set) var textSize: CGFloat = 28
    private(set) var cursor: NSCursor = .crosshair
    private(set) var isPeeking = false {
        didSet {
            guard isPeeking != oldValue else { return }
            if !isPeeking { peekCode = nil }
            for canvas in canvases { canvas.setInkHidden(isPeeking) }
        }
    }

    init(toolbarPosition: ToolbarPosition = ToolbarPosition(), shortcuts: AnnotationShortcuts = AnnotationShortcuts(),
         language: AppLanguage = .chinese, exit: @escaping () -> Void) {
        self.toolbarPosition = toolbarPosition
        self.shortcuts = shortcuts
        self.language = language
        self.exit = exit
    }

    func start() { rebuildScreens() }

    func refreshShortcuts() {
        repeatingAction = nil
        isPeeking = false
        toolbar?.refreshShortcuts()
    }

    @discardableResult
    func rebuildCanvases(on screens: [NSScreen], present: ((NSWindow, Toolbar) -> Void)? = nil) -> Canvas? {
        deferredRebuild = nil
        let nextVisibleFrames = screens.map(\.visibleFrame)
        if screens.map(\.frame) == canvases.map(\.screenFrame) {
            guard nextVisibleFrames != visibleFrames else { return nil }
            // Dock 等只改变可见区时，原画布仍能接收拖动和抬笔，只保留最后一次重排。
            if current != nil {
                deferredRebuild = { [weak self] in self?.rebuildCanvases(on: screens, present: present) }
                return nil
            }
        }
        editor?.detach()
        endStroke()
        closeWindows()

        let mouse = NSEvent.mouseLocation
        guard let active = screens.first(where: { $0.frame.contains(mouse) }) ?? screens.first else { return nil }
        visibleFrames = nextVisibleFrames
        updateCursor()
        for screen in screens {
            let window = Panel(frame: screen.frame, levelOffset: 0, takesKeys: true, shadow: false)
            let canvas = Canvas(screen: screen, session: self)
            window.contentView = canvas
            window.ignoresMouseEvents = false
            window.makeFirstResponder(canvas)
            windows.append(window)
            attach(canvas)
        }
        let point = editor?.anchor ?? mouse
        let target = canvases.first { $0.screenFrame.contains(point) } ?? canvases[0]
        // 草稿重排可能立即触发超高提示，先让工具条确定指示器位置。
        if let present, let window = target.window {
            let toolbar = makeToolbar(on: active)
            self.toolbar = toolbar
            present(window, toolbar)
        }
        editor?.attach(to: target)
        return target
    }

    func rebuildScreens(_ screens: [NSScreen] = NSScreen.screens) {
        rebuildCanvases(on: screens) { [weak self] in self?.showWindows($0, toolbar: $1) }
    }

    private func showWindows(_ window: NSWindow, toolbar: Toolbar) {
        for panel in windows { panel.orderFrontRegardless() }
        window.makeKey()
        if window.isKeyWindow { cursor.set() }
        toolbar.show()
        let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown]
        monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self, let target = event.window ?? NSApp.keyWindow,
                  self.windows.contains(where: { $0 === target }) else { return event }
            return self.handle(event) ? nil : event
        }
    }

    func makeToolbar(on screen: NSScreen) -> Toolbar {
        let toolbar = Toolbar(screen: screen, position: toolbarPosition)
        toolbar.session = self
        return toolbar
    }

    func attach(_ canvas: Canvas) {
        canvas.window?.delegate = self
        canvases.append(canvas)
        for stroke in strokes { canvas.display(stroke) }
    }

    // 非激活面板失去焦点后，抬键可能发给其他应用。
    func windowDidResignKey(_ notification: Notification) {
        repeatingAction = nil
        isPeeking = false
    }

    func stop() {
        finishEditing(commit: false)
        closeWindows()
        strokes.removeAll()
        undone.removeAll()
        current = nil
    }

    private func closeWindows() {
        deferredRebuild = nil
        repeatingAction = nil
        isPeeking = false
        let wasKey = windows.contains(where: \.isKeyWindow)
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        toolbar?.close()
        toolbar = nil
        for window in windows {
            window.delegate = nil
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        windows.removeAll()
        canvases.removeAll()
        visibleFrames.removeAll()
        penCursors.removeAll()
        cursor = .arrow
        if wasKey { NSCursor.arrow.set() }
    }

    private func display(_ stroke: InkStroke, dirty: CGRect) {
        for canvas in canvases where canvas.screenFrame.intersects(dirty) { canvas.display(stroke) }
    }

    private func invalidate(_ stroke: InkStroke, dirty: CGRect) {
        guard !dirty.isNull else { return }
        for canvas in canvases where canvas.screenFrame.intersects(dirty) { canvas.invalidate(stroke) }
    }

    private func updateCursor() {
        let next: NSCursor
        switch tool {
        case .pen:
            let key = CursorKey(color: color, diameter: max(5, width))
            if let cached = penCursors[key] {
                next = cached
            } else {
                next = Canvas.penCursor(color, diameter: key.diameter)
                // 常用整数笔宽可复用。精细滚动产生的连续小数不进入缓存。
                if key.diameter.rounded() == key.diameter {
                    if penCursors.count >= 32 { penCursors.removeAll(keepingCapacity: true) }
                    penCursors[key] = next
                }
            }
        case .box, .ellipse, .arrow: next = .crosshair
        case .text: next = .iBeam
        }
        guard next !== cursor else { return }
        cursor = next
        for canvas in canvases { canvas.window?.invalidateCursorRects(for: canvas) }
        if windows.contains(where: \.isKeyWindow) { cursor.set() }
    }

    func begin(at point: CGPoint, on canvas: Canvas, constrained: Bool = false, filled: Bool = false) {
        guard !isPeeking else { return }
        endStroke()
        if editor != nil {
            guard finishEditing(commit: true) else { return }
            canvas.window?.makeFirstResponder(canvas)
            return
        }
        toolbar?.hideTip()
        if tool == .text {
            let editor = InlineEditor(at: point, session: self)
            self.editor = editor
            editor.attach(to: canvas)
        } else {
            lastPoint = point
            constraint = constrained ? .held : .free
            current = InkStroke(tool: tool, start: point, color: color, width: width, filled: filled)
            if let current { invalidate(current, dirty: current.bounds) }
            toolbar?.avoid(point)
        }
    }

    private func nearConstrainedPoint(_ point: CGPoint) -> Bool {
        let anchor: CGPoint
        switch constraint {
        case .free: return false
        case .held: anchor = lastPoint
        case .released(let origin): anchor = origin
        }
        return current?.hasShape == true &&
            hypot(point.x - anchor.x, point.y - anchor.y) <= Self.releaseTolerance
    }

    func drag(to point: CGPoint, constrained: Bool) {
        guard let current else { return }
        if !constrained && nearConstrainedPoint(point) {
            // 抖动时只追加隐藏的手绘轨迹。始终从松键位置量距离，避免慢速拖动无法解除约束。
            if constraint == .held { constraint = .released(at: lastPoint) }
            if tool == .pen { current.recordPenSample(at: point) }
            lastPoint = point
            return
        }
        constraint = constrained ? .held : .free
        lastPoint = point
        invalidate(current, dirty: current.update(to: point, constrained: constrained))
        toolbar?.avoid(point)
    }

    func endStroke(at point: CGPoint, constrained: Bool) {
        // 抬笔可能不带 Shift。未观察到松键时保留约束，仍按住 Shift 的画笔精确落在末端。
        if (tool == .pen && constrained) || !nearConstrainedPoint(point) {
            drag(to: point, constrained: constrained || constraint == .held)
        }
        endStroke()
    }

    func endStroke() {
        guard let stroke = current else { return }
        current = nil
        // 即使按下、移动和抬笔都在同一帧内，也要先落下最后一个采样点。
        stroke.finish()
        for canvas in canvases { canvas.finish(stroke) }
        if stroke.isDrawable { record(stroke) }
        toolbar?.avoid(nil)
        deferredRebuild?()
    }

    private func record(_ stroke: InkStroke) {
        strokes.append(stroke)
        undone.removeAll()
    }

    lazy var avoidEditor: (CGRect?) -> Void = { [weak self] in self?.toolbar?.avoid(editor: $0) }
    func showTextLimit() { toolbar?.indicateTextLimit() }

    @discardableResult
    func finishEditing(commit: Bool) -> Bool {
        guard let editor else { return true }
        if editor.hasMarkedText() {
            editor.unmarkText()
            if !commit { editor.inputContext?.discardMarkedText() }
        }
        if commit {
            // 粘贴的换行必须和预览一致，否则右侧会按多行定位、却按单行落字。
            let text = editor.string
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard !editor.exceedsScreen else {
                    if editor.window?.isVisible == true { editor.window?.makeKey() }
                    editor.window?.makeFirstResponder(editor)
                    showTextLimit()
                    return false
                }
                let stroke = InkStroke(text: text, origin: editor.globalOrigin, color: color,
                                       size: textSize, maxWidth: editor.textLimit.width)
                record(stroke)
                display(stroke, dirty: stroke.bounds)
            }
        }
        self.editor = nil
        editor.finish()
        avoidEditor(nil)
        return true
    }

    func perform(_ action: Action) {
        toolbar?.hideTip()
        switch action {
        case .thin: setWidth(2); return
        case .medium: setWidth(4); return
        case .thick: setWidth(8); return
        case .decrease: adjust(by: -1); return
        case .increase: adjust(by: 1); return
        case .redo: redo(); return
        case .peek:
            endStroke()
            peekCode = shortcuts[.peek].code
            isPeeking = true
            return
        case .exit:
            exit()
            return
        case .undo:
            // 即使草稿为空或没有可撤销的文字，编辑期间也不能回退到标注栈。
            if let editor {
                editor.draftUndoManager?.undo()
                return
            }
            endStroke()
            if let last = strokes.popLast() {
                undone.append(last)
                for canvas in canvases { canvas.remove(last) }
            }
            return
        case .clear:
            finishEditing(commit: false)
            endStroke()
            for canvas in canvases { canvas.clear() }
            strokes.removeAll()
            undone.removeAll()
            return
        case .tool(let tool):
            // 重选文字仍需提交草稿，重选其他工具不能截断拖动中的笔迹。
            guard finishEditing(commit: true), tool != self.tool else { return }
            endStroke()
            self.tool = tool
            if tool.alternateShape != nil { shapeTool = tool }
            updateCursor()
        case .color(let ink):
            guard ink != color else { return }
            color = ink
            editor?.updateStyle()
            if tool == .pen { updateCursor() }
        }
        toolbar?.refresh()
    }

    private func redo() {
        if let editor {
            editor.draftUndoManager?.redo()
            return
        }
        // 空栈时不打断拖动。有历史时与撤销一样先落笔，有效的新笔会截断重做。
        guard !undone.isEmpty else { return }
        endStroke()
        if let stroke = undone.popLast() {
            strokes.append(stroke)
            display(stroke, dirty: stroke.bounds)
        }
    }

    func scroll(_ event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        let amount = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.05 : 1)
        adjust(by: amount)
    }

    func adjust(by amount: CGFloat) {
        guard amount.isFinite, amount != 0 else { return }
        if tool == .text {
            let next = min(96, max(12, textSize + 2 * amount))
            if next != textSize {
                textSize = next
                editor?.updateStyle()
            }
            // 重排刚刚显示的超高警告优先，内容放得下后再恢复字号提示。
            if editor?.exceedsScreen != true { toolbar?.indicateSize(text: true, value: textSize) }
        } else {
            setWidth(width + amount)
        }
    }

    private func setWidth(_ value: CGFloat) {
        let next = min(32, max(1, value))
        if next != width {
            width = next
            if let current { invalidate(current, dirty: current.resize(to: width)) }
            if tool == .pen { updateCursor() }
        }
        toolbar?.indicateSize(text: false, value: width)
    }

    func handle(_ event: NSEvent) -> Bool {
        // 点到另一屏时，在 AppKit 切换键盘焦点之前拦下这次点击。
        if event.type == .leftMouseDown { return isPeeking }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let code = Int(event.keyCode)
        if event.type == .flagsChanged {
            if code == kVK_Shift || code == kVK_RightShift {
                drag(to: lastPoint, constrained: flags.contains(.shift))
            }
            return false
        }
        if event.type == .keyUp {
            if let repeatingAction, shortcuts[repeatingAction].code == code { self.repeatingAction = nil }
            guard code == peekCode, isPeeking else { return false }
            isPeeking = false
            return true
        }
        if !event.isARepeat { repeatingAction = nil }
        // 暂隐期间先松开修饰键，系统仍可能重复发送同一物理键。
        if code == peekCode && isPeeking { return true }
        if code == kVK_Escape {
            if !event.isARepeat {
                if editor != nil { finishEditing(commit: false) } else { exit() }
            }
            return true
        }
        if let editor {
            // 合成和回车先交给输入法。菜单栏代理应用没有常规的“编辑”菜单。
            if flags == .command && code == kVK_ANSI_Z { perform(.undo); return true }
            if flags == [.command, .shift] && code == kVK_ANSI_Z { perform(.redo); return true }
            if flags == .command {
                switch code {
                case kVK_ANSI_A: editor.selectAll(nil)
                case kVK_ANSI_C: editor.copy(nil)
                case kVK_ANSI_X: editor.cut(nil)
                case kVK_ANSI_V: editor.pasteAsPlainText(nil)
                default: return false
                }
                return true
            }
            return false
        }
        guard let action = shortcuts.action(for: event) else { return false }
        if tool == .text && (action == .thin || action == .medium || action == .thick) { return false }
        // 重复事件携带的是当前修饰键。只允许首次按下时匹配的命令连发。
        if event.isARepeat {
            guard action == repeatingAction else { return true }
        } else if action == .increase || action == .decrease || action == .undo || action == .redo {
            repeatingAction = action
        }
        perform(action)
        return true
    }
}

import AppKit
import ServiceManagement

extension Probe {
    static func exercisePanels(_ delegate: AppDelegate) async throws {
        guard isolated else { Measurement.fail("高频窗口测试仅允许隔离运行") }
        let menu = delegate.menu
        delegate.menuNeedsUpdate(menu)
        let status = SMAppService.mainApp.status
        let expected: NSControl.StateValue = status == .enabled ? .on : (status == .requiresApproval ? .mixed : .off)
        let language = delegate.language
        guard menu.items.filter({ !$0.isSeparatorItem }).count == 6,
              menu.items.first?.title == language.toggle(active: false),
              menu.item(withTitle: language.languageMenu)?.submenu?.item(withTitle: language.name)?.state == .on,
              menu.item(withTitle: language.login(needsApproval: status == .requiresApproval))?.state == expected,
              let about = menu.items.firstIndex(where: { $0.title == language.about }),
              let settings = menu.items.firstIndex(where: { $0.title == language.settings(registered: false) })
        else { Measurement.fail("菜单或登录项只读状态不符") }
        for i in 1...50 {
            weak var previous: Panel?
            autoreleasepool {
                delegate.menuNeedsUpdate(menu)
                menu.performActionForItem(at: i.isMultiple(of: 2) ? settings : about)
                let panels = NSApp.windows.compactMap { $0 as? Panel }
                guard panels.count == 1, let window = panels.first, !window.isVisible else {
                    Measurement.fail("关于或快捷键窗口异常")
                }
                previous = window
                window.display()
                window.close()
            }
            postTurn()
            try await Task.sleep(for: .milliseconds(30))
            if previous != nil { Measurement.fail("信息面板未释放") }
            if [1, 2, 10, 50].contains(i) { Resources.snapshot("info-\(i)") }
        }
    }

    static func exerciseLoad(_ session: Session, _ canvas: Canvas, _ views: [Canvas], _ point: CGPoint) async throws {
        guard isolated else { Measurement.fail("高频绘制仅允许隔离运行") }
        func inkCount(_ view: Canvas) -> Int { view.layer?.sublayers?.filter { $0.sublayers?.first is CAShapeLayer || $0.sublayers?.first is CATextLayer }.count ?? 0 }
        session.perform(.clear)
        if let other = views.first(where: { $0 !== canvas }) {
            var end = CGPoint(x: other.screenFrame.midX, y: other.screenFrame.midY)
            if end.x == point.x { end.x += 48 }
            if end.y == point.y { end.y += 48 }
            for tool in [Tool.pen, .box, .arrow, .ellipse] {
                session.perform(.tool(tool))
                session.begin(at: point, on: canvas)
                session.drag(to: end, constrained: false)
                session.endStroke()
                guard inkCount(canvas) == 1, inkCount(other) == 1 else { Measurement.fail("跨屏笔迹缺失") }
                session.perform(.undo)
                guard views.allSatisfy({ inkCount($0) == 0 }) else { Measurement.fail("跨屏撤销残留") }
            }
            print("# 画笔、框选、箭头和椭圆的跨屏绘制与撤销通过")
        } else { print("# 当前只有一块屏幕，未验证跨屏绘制") }

        guard let up = scroll(1), let down = scroll(-1),
              let toolbar = NSApp.windows.first(where: { $0 is Panel && $0.frame.size == DesignTokens.toolbarSize })
        else { Measurement.fail("无法取得滚轮事件或工具条") }
        session.perform(.tool(.pen))
        session.begin(at: CGPoint(x: toolbar.frame.midX, y: toolbar.frame.midY), on: canvas)
        guard toolbar.ignoresMouseEvents else { Measurement.fail("工具条没有避让") }
        session.endStroke()
        guard !toolbar.ignoresMouseEvents else { Measurement.fail("工具条没有恢复") }
        session.perform(.clear)
        weak var tip: NSWindow?
        for i in 0..<500 {
            autoreleasepool {
                session.perform(.tool(Tool.allCases[i % Tool.allCases.count]))
                session.perform(.color(InkColor.allCases[i % 5]))
                session.scroll(i % 40 < 20 ? up : down)
                guard let panel = NSApp.windows.first(where: { $0 is Panel && $0.frame.height == 36 }) else {
                    Measurement.fail("没有显示尺寸提示")
                }
                if i == 0 { tip = panel }
                else if tip !== panel { Measurement.fail("重复创建了提示窗口") }
            }
            if i.isMultiple(of: 25) { try await Task.sleep(for: .milliseconds(8)) }
        }
        Resources.snapshot("switch-500")

        // 保持原来的 200 笔负载，椭圆单独追加，便于与原版比较。
        let tools: [Tool] = [.pen, .box, .arrow]
        for i in 0..<200 {
            autoreleasepool {
                session.perform(.tool(tools[i % tools.count]))
                session.perform(.color(InkColor.allCases[i % 5]))
                session.scroll(i % 32 < 16 ? up : down)
                let start = CGPoint(x: point.x - 240, y: point.y + CGFloat(i % 100))
                session.begin(at: start, on: canvas)
                for j in 1...(i == 0 ? 12000 : (i % 3 == 0 ? 800 : 32)) {
                    let end = CGPoint(x: start.x + CGFloat(j % 640), y: point.y + sin(CGFloat(j) / 25) * 180)
                    session.drag(to: end, constrained: i == 0 && j % 400 < 20)
                    if j.isMultiple(of: 64) { canvas.window?.displayIfNeeded() }
                }
                session.endStroke()
            }
            if i.isMultiple(of: 10) { try await Task.sleep(for: .milliseconds(10)) }
        }
        guard inkCount(canvas) == 200 else { Measurement.fail("笔迹数量异常") }
        Resources.snapshot("heavy")
        for _ in 0..<100 { session.perform(.undo) }
        guard inkCount(canvas) == 100 else { Measurement.fail("连续撤销数量异常") }
        session.perform(.clear)
        session.perform(.tool(.ellipse))
        for i in 1...50 {
            session.begin(at: point, on: canvas)
            let end = CGPoint(x: point.x + CGFloat(i * 3), y: point.y - CGFloat(i * 2))
            session.drag(to: end, constrained: false)
            session.drag(to: end, constrained: i.isMultiple(of: 2))
            session.endStroke()
        }
        guard inkCount(canvas) == 50 else { Measurement.fail("椭圆或正圆数量异常") }
        Resources.snapshot("ellipses-50")
        for _ in 0..<25 { session.perform(.undo) }
        guard inkCount(canvas) == 25 else { Measurement.fail("椭圆撤销数量异常") }
        session.perform(.clear)
        session.perform(.tool(.text))
        for i in 0..<50 {
            session.begin(at: point, on: canvas)
            guard let editor = canvas.window?.firstResponder as? InlineEditor else { Measurement.fail("重复编辑时丢失焦点") }
            editor.insertText("中文 Retina \(i)", replacementRange: NSRange(location: NSNotFound, length: 0))
            editor.scrollWheel(with: i % 8 < 4 ? up : down)
            session.finishEditing(commit: i.isMultiple(of: 2))
            if i.isMultiple(of: 5) { try await Task.sleep(for: .milliseconds(5)) }
        }
        guard inkCount(canvas) == 25 else { Measurement.fail("文字提交与取消数量异常") }
        session.perform(.clear)
        try await Task.sleep(for: .milliseconds(200))
        guard views.allSatisfy({ inkCount($0) == 0 }) else { Measurement.fail("清空后有笔迹残留") }
        Resources.snapshot("cleared")
    }

    private static func scroll(_ delta: Int32) -> NSEvent? {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                  wheel1: delta, wheel2: 0, wheel3: 0) else { return nil }
        return NSEvent(cgEvent: event)
    }
}

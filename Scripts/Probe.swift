// 独立入口。不投递系统鼠标或键盘事件，不编译进 HoverNib.app。
import AppKit
import Carbon.HIToolbox

@main @MainActor
struct Probe {
    private enum Scenario: String {
        case drawing, text, ime, mixed

        var draws: Bool { self == .drawing || self == .mixed }
    }

    #if ISOLATED
    static let isolated = true
    #else
    static let isolated = false
    #endif
    static let soak = CommandLine.arguments.contains("--soak")
    static let profile = CommandLine.arguments.contains("--profile")
    static let heavy = CommandLine.arguments.contains("--heavy")
    static let checkpoints = [1, 10, 25, 50, 75, 100, 150, 200, 250, 300, 500, 750, 1000]
    static var sending = false

    static func main() {
        guard let rounds = CommandLine.arguments.dropFirst().compactMap(Int.init).first,
              (1...1000).contains(rounds) else { Measurement.fail("轮数应为 1 到 1000") }
        // 原有轮次、重负载和可见测试默认走混合路径。显式场景只做单轮隔离内存对照。
        let options = CommandLine.arguments.filter { $0.hasPrefix("--scenario") }
        let peakOnly = !options.isEmpty
        let scenario: Scenario
        if let option = options.first {
            guard options.count == 1, option.hasPrefix("--scenario="),
                  let value = Scenario(rawValue: String(option.dropFirst("--scenario=".count))),
                  isolated, rounds == 1, !heavy, !soak, !profile else { Measurement.fail("无效的探针场景或负载组合") }
            scenario = value
        } else {
            scenario = .mixed
        }
        let app = NSApplication.shared
        guard let defaults = UserDefaults(suiteName: "HoverNibProbe.\(UUID())") else {
            Measurement.fail("无法创建探针偏好域")
        }
        let delegate = AppDelegate(defaults: defaults)
        // 隔离探针直接驱动委托，避免启动回调向用户菜单栏添加状态项。
        if !isolated { app.delegate = delegate }
        app.setActivationPolicy(.accessory)
        Task {
            try await Task.sleep(for: .milliseconds(500))
            let safety = isolated ? nil : DesktopSafety(started: ProcessInfo.processInfo.systemUptime)
            let monitor = isolated ? nil : protectDesktop()
            defer { if let monitor { NSEvent.removeMonitor(monitor) } }
            print("# PID \(getpid())  \(isolated ? "隔离，不含窗口显示成本" : "真实显示器")  \(NSScreen.screens.map { "\($0.frame) @\($0.backingScaleFactor)" })")
            Resources.header()
            Resources.snapshot("idle")
            if heavy { try await exercisePanels(delegate) }
            var history: [Lifetime] = []
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            for index in 1...rounds {
                let report = checkpoints.contains(index) || index == rounds
                let lifetime = Lifetime()
                safety?.check()
                delegate.toggle()
                try await Task.sleep(for: .milliseconds(isolated ? 2 : 120))
                if isolated {
                    if app.windows.contains(where: { $0 is Panel && $0.isVisible }) { Measurement.fail("隔离窗口意外显示") }
                } else if !(app.keyWindow?.contentView is Canvas) {
                    Measurement.fail("画布没有获得键盘焦点")
                }
                if index == 1 { Resources.snapshot("entered") }
                try await exercise(index, lifetime, scenario)
                try await Task.sleep(for: .milliseconds(isolated ? 4 : 180))
                if report { Resources.snapshot("open-\(index)") }
                if peakOnly {
                    // 给各场景同样的时间处理延迟提交。隐藏工具条的动画键可能滞留，不在这里测静置 CPU。
                    try await Task.sleep(for: .milliseconds(200))
                } else if index == 1 && !heavy {
                    try await stationary()
                    if profile { try await Task.sleep(for: .seconds(8)) }
                }
                if isolated || !index.isMultiple(of: 2) { delegate.toggle() } else { escape() }
                if index == 1 { Resources.snapshot("immediate") }
                postTurn()
                try await Task.sleep(for: .milliseconds(report ? 300 : (isolated ? 18 : 180)))
                history.append(lifetime)
                if history.count > 80 { history.removeFirst().check() }
                guard lifetime.session == nil, lifetime.canvas == nil,
                      !app.windows.contains(where: { $0 is Panel && $0.isVisible }) else {
                    Measurement.fail("退出后仍有会话、画布或可见面板")
                }
                if !isolated && NSWorkspace.shared.frontmostApplication?.processIdentifier != front {
                    Measurement.fail("退出后前台应用发生变化")
                }
                if report { Resources.snapshot("closed-\(index)") }
            }
            try await Task.sleep(for: .seconds(2))
            for lifetime in history { lifetime.check() }
            postTurn()
            try await Task.sleep(for: .milliseconds(200))
            Resources.snapshot("settled")
            if profile {
                try await Task.sleep(for: .seconds(15))
                Resources.snapshot("after15")
            }
            guard !app.windows.contains(where: { $0 is Panel }) else { Measurement.fail("面板未释放") }
            print("# 已验证 \(rounds) 轮会话及弱引用释放")
            app.terminate(nil)
        }
        app.run()
    }

    private static func protectDesktop() -> Any {
        let mouse = NSEvent.mouseLocation
        guard let monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .keyDown, .keyUp, .scrollWheel, .flagsChanged
        ], handler: { event in
            if event.type == .mouseMoved && mouse == NSEvent.mouseLocation { return event }
            guard sending else { Measurement.fail("检测到用户操作，已撤下测试浮层") }
            return event
        }) else { Measurement.fail("无法启用本地输入保护") }
        return monitor
    }

    static func postTurn() {
        // 仅靠 Task 驱动时，空闲桌面可能一直没有新的 AppKit 事件来排空自动释放池。
        guard let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                            timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)
        else { Measurement.fail("无法创建本地事件") }
        NSApp.postEvent(event, atStart: false)
    }

    private static func stationary() async throws {
        try await Task.sleep(for: .seconds(1))
        let time = CACurrentMediaTime()
        let cpu = Measurement.cpuTicks()
        let start = mach_absolute_time()
        try await Task.sleep(for: .seconds(soak ? 300 : 5), tolerance: .milliseconds(50))
        let duration = CACurrentMediaTime() - time
        let used = Double(Measurement.cpuTicks() - cpu) / Double(mach_absolute_time() - start) * 100
        print(String(format: "# 静置 %.2f 秒，区间 CPU %.4f%%", duration, used))
        if Resources.snapshot("stationary") != 0 { Measurement.fail("静置后仍有动画") }
    }

    private static func escape() {
        guard let window = NSApp.keyWindow, let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(kVK_Escape)
        ) else { Measurement.fail("无法向画布发送 ESC") }
        sending = true
        defer { sending = false }
        NSApp.sendEvent(event)
    }

    private static func draw(_ session: Session, on canvas: Canvas, at point: CGPoint, detail: Bool) async throws {
        for tool in [Tool.pen, .box, .arrow, .ellipse] {
            session.perform(.tool(tool))
            for i in 0..<(tool == .pen ? 16 : 1) {
                let start = CGPoint(x: point.x, y: point.y + CGFloat(i * 4))
                session.begin(at: start, on: canvas)
                for j in 1...120 {
                    let y = tool == .pen ? sin(CGFloat(j) / 12) * 28 : CGFloat(j)
                    session.drag(to: CGPoint(x: start.x + CGFloat(j * 2), y: start.y + y), constrained: i == 1)
                    if detail && tool == .pen && i == 0 && j == 60 {
                        try await Task.sleep(for: .milliseconds(80))
                        if isolated { canvas.window?.display() }
                        guard canvas.layer?.sublayers?.contains(where: { $0.sublayers?.first is CAShapeLayer }) == true
                        else { Measurement.fail("拖动中画布没有更新") }
                    }
                }
                session.endStroke()
                if detail && i == 0 {
                    try await Task.sleep(for: .milliseconds(60))
                    Resources.snapshot("first-\(tool)")
                }
            }
        }
    }

    private static func exercise(_ index: Int, _ life: Lifetime, _ scenario: Scenario) async throws {
        let views = NSApp.windows.compactMap { $0.contentView as? Canvas }
        guard views.count == NSScreen.screens.count, let canvas = (NSApp.keyWindow?.contentView as? Canvas) ?? views.first,
              let session = canvas.session else { Measurement.fail("画布与屏幕不一致") }
        let point = CGPoint(x: canvas.screenFrame.midX - 120, y: canvas.screenFrame.midY)
        let detail = index == 1 && !heavy
        if scenario.draws { try await draw(session, on: canvas, at: point, detail: detail) }
        life.track(session, on: canvas, expectsInk: scenario.draws)
        if scenario == .drawing { return }

        session.perform(.tool(.text))
        session.begin(at: CGPoint(x: point.x, y: point.y - 64), on: canvas)
        guard let editor = canvas.window?.firstResponder as? InlineEditor else { Measurement.fail("文字编辑器没有焦点") }
        life.editor = editor
        if detail {
            try await Task.sleep(for: .milliseconds(80))
            Resources.snapshot("first-text")
        }
        let range = NSRange(location: NSNotFound, length: 0)
        if scenario != .text {
            editor.setMarkedText("bi", selectedRange: NSRange(location: 2, length: 0), replacementRange: range)
            guard editor.hasMarkedText() else { Measurement.fail("无法组字") }
            if scenario == .ime { Resources.snapshot("composing") }
        }
        let text = scenario == .text ? "HoverNib" : "落笔 HoverNib"
        editor.insertText(text, replacementRange: range)
        guard editor.string == text && !editor.hasMarkedText() else { Measurement.fail("文字提交异常") }
        if detail {
            try await Task.sleep(for: .milliseconds(60))
            Resources.snapshot(scenario == .text ? "plain" : "marked")
        }
        if index.isMultiple(of: 2) {
            if isolated { editor.cancelOperation(nil) } else { escape() }
        } else { editor.insertNewline(nil) }
        guard canvas.window?.firstResponder === canvas else { Measurement.fail("焦点没有恢复到画布") }
        if heavy { try await exerciseLoad(session, canvas, views, point) }
    }
}

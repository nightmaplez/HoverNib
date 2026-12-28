import Foundation

// 语言仅用于界面。快捷键标识、已保存的按键和用户输入的标注不随语言变化。
enum AppLanguage: String, CaseIterable {
    case chinese = "zh-Hans"
    case english = "en"

    static func load(from defaults: UserDefaults) -> Self {
        defaults.string(forKey: "appLanguage").flatMap(Self.init(rawValue:)) ?? .chinese
    }

    func save(to defaults: UserDefaults) { defaults.set(rawValue, forKey: "appLanguage") }

    func text(_ chinese: String, _ english: String) -> String {
        self == .chinese ? chinese : english
    }

    var name: String { text("简体中文", "English") }
    var languageMenu: String { text("语言 / Language", "Language / 语言") }
    var about: String { text("关于 HoverNib", "About HoverNib") }
    var quit: String { text("退出", "Quit HoverNib") }
    var close: String { text("关闭", "Close") }
    var loginError: String { text("无法更改开机自启", "Couldn’t Change Launch at Login") }
    var loginAdvice: String { text("请将 HoverNib 移到「应用程序」后重试。", "Move HoverNib to Applications and try again.") }

    func toggle(active: Bool) -> String {
        active ? text("结束标注", "Stop Annotating") : text("开始标注", "Start Annotating")
    }

    func settings(registered: Bool) -> String {
        registered ? text("快捷键设置…", "Keyboard Shortcuts…")
            : text("快捷键设置…（快捷键被占用）", "Keyboard Shortcuts… (Shortcut in Use)")
    }

    func login(needsApproval: Bool) -> String {
        needsApproval ? text("开机自启（需批准）", "Launch at Login (Approval Required)")
            : text("开机自启", "Launch at Login")
    }

    func title(_ action: Action) -> String {
        switch action {
        case .tool(.pen): text("画笔", "Pen")
        case .tool(.box): text("框选", "Rectangle")
        case .tool(.arrow): text("箭头", "Arrow")
        case .tool(.text): text("文字", "Text")
        case .tool(.ellipse): text("椭圆", "Ellipse")
        case .color(.red): text("红色", "Red")
        case .color(.yellow): text("琥珀黄", "Amber")
        case .color(.blue): text("科技蓝", "Blue")
        case .color(.green): text("翠绿", "Green")
        case .color(.white): text("白色", "White")
        case .thin: text("笔宽 2 pt", "2 pt stroke")
        case .medium: text("笔宽 4 pt", "4 pt stroke")
        case .thick: text("笔宽 8 pt", "8 pt stroke")
        case .decrease: text("减小笔宽 / 字号", "Decrease size")
        case .increase: text("增大笔宽 / 字号", "Increase size")
        case .undo: text("撤销", "Undo")
        case .redo: text("重做", "Redo")
        case .clear: text("清空", "Clear All")
        case .peek: text("按住暂隐笔迹", "Hold to hide")
        case .exit: text("退出标注", "Exit")
        }
    }

    func gesture(_ tool: Tool) -> String {
        switch tool {
        case .pen: text("按住 ⇧ 画直线", "⇧ Straight line")
        case .box: text("按住 ⇧ 画正方形", "⇧ Square")
        case .arrow: text("按住 ⇧ 每 45° 吸附", "⇧ Snap to 45°")
        case .text: text("按 ↩ 确认文字", "↩ Confirm text")
        case .ellipse: text("按住 ⇧ 画正圆", "⇧ Circle")
        }
    }

    var shapeHint: String { text("选中后再点切换 · ⌥ 起笔填充", "Click again to switch · ⌥ to fill") }
    var textLimit: String {
        text("文字超出屏幕，请缩短内容或调小字号", "Text doesn’t fit. Shorten it or reduce the font size.")
    }

    func sizeTitle(textTool: Bool) -> String {
        textTool ? text("字号", "Font size") : text("笔宽", "Stroke width")
    }

    func shapeHelp(box: String, ellipse: String) -> String {
        text("框选按 \(box)，椭圆按 \(ellipse)。选中后再按一次可切换。按住 Shift 拖动可画正方形或正圆，按住 Option 起笔可填充。",
             "Press \(box) for a rectangle or \(ellipse) for an ellipse. Click again to switch. Hold Shift for a square or circle. Start dragging with Option to fill.")
    }

    func globalTitle(registered: Bool) -> String {
        registered ? text("开始 / 结束标注", "Start or Stop Annotating")
            : text("开始 / 结束标注（快捷键不可用）", "Start or Stop Annotating (Unavailable)")
    }

    var globalHint: String {
        text("按下 ⌃、⌥ 或 ⌘，搭配字母或数字即可更改全局快捷键", "Press ⌃, ⌥ or ⌘ with a letter or number to change the shortcut.")
    }
    var globalInvalid: String {
        text("更改全局快捷键请搭配 ⌃、⌥ 或 ⌘，避开常用编辑快捷键", "Use ⌃, ⌥ or ⌘. Common editing shortcuts are reserved.")
    }
    var globalTaken: String { text("快捷键已被占用，请按下新的组合键", "Shortcut in use. Press a different combination.") }
    var globalConflict: String {
        text("与「开始 / 结束标注」冲突，请换一个快捷键", "This shortcut starts and stops annotation. Choose another.")
    }
    var unsupportedKey: String { text("此按键已保留或不受支持，请换一个快捷键", "Reserved or unsupported key. Choose another.") }
    var keyHint: String {
        text("请使用字母、数字或常用标点，也可搭配修饰键", "Use a letter, number or punctuation key, with or without modifiers.")
    }
    var guide: String {
        text("点击键帽后按新键，按 Esc 取消，按 ⌫ 恢复该项默认值", "Click a key, then press a shortcut. Esc cancels. ⌫ resets the key.")
    }
    var shortcutHelp: String {
        text("按下后输入新的快捷键，按 Esc 取消，按删除键恢复默认", "Press to change the shortcut. Escape cancels. Delete restores the default.")
    }
    var shortcutNotes: [String] {
        [text("⌥ 起笔填充框选或椭圆，滚轮调整笔宽或字号。", "Option-drag to fill shapes. Scroll to change stroke width or font size."),
         text("编辑文字时保留系统按键。Esc 始终可取消输入或退出标注。", "Text editing uses system shortcuts. Esc cancels editing or exits.")]
    }

    func conflicts(with action: Action, key: String) -> String {
        let name = title(action)
        return text("「\(name)」已使用 \(key)，请换一个快捷键", "\(name) already uses \(key). Choose another shortcut.")
    }

    func recording(_ action: Action) -> String {
        let name = title(action)
        return text("正在设置「\(name)」，按新键保存，Esc 取消，⌫ 恢复默认",
                    "Press a key for \(name). Esc cancels. ⌫ resets.")
    }

    func assigned(_ action: Action, key: String) -> String {
        let name = title(action)
        return text("已设置「\(name)」为 \(key)，可继续点击其他键帽", "\(name) is now \(key). Click another key to change it.")
    }
}

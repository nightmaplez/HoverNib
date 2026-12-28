import AppKit
import Carbon.HIToolbox

// 标注命令只由本地事件触发。工具按钮和快捷键共用同一个操作。
enum Action: Hashable {
    case tool(Tool), color(InkColor)
    case thin, medium, thick, decrease, increase
    case undo, redo, clear, peek, exit

    static let sizes: [Action] = [.thin, .medium, .thick, .decrease, .increase]
    static let editing: [Action] = [.undo, .redo, .clear, .peek, .exit]
    static let all = Tool.allCases.map(Action.tool) + InkColor.allCases.map(Action.color) + sizes + editing

    // 持久化标识与中文文案、按钮位置和用户选择的按键无关。
    var identifier: String {
        switch self {
        case .tool(let tool): "tool.\(tool)"
        case .color(let color): "color.\(color)"
        default: String(describing: self)
        }
    }

    var defaultKey: AnnotationKey {
        switch self {
        case .tool(let tool):
            AnnotationKey([kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5][tool.rawValue])
        case .color(let color):
            AnnotationKey([kVK_ANSI_R, kVK_ANSI_Y, kVK_ANSI_B, kVK_ANSI_G, kVK_ANSI_W][color.rawValue])
        case .thin: AnnotationKey(kVK_ANSI_6)
        case .medium: AnnotationKey(kVK_ANSI_7)
        case .thick: AnnotationKey(kVK_ANSI_8)
        case .decrease: AnnotationKey(kVK_ANSI_LeftBracket)
        case .increase: AnnotationKey(kVK_ANSI_RightBracket)
        case .undo: AnnotationKey(kVK_ANSI_Z, .command)
        case .redo: AnnotationKey(kVK_ANSI_Z, [.command, .shift])
        case .clear: AnnotationKey(kVK_ANSI_C)
        case .peek: AnnotationKey(kVK_Space)
        case .exit: AnnotationKey(kVK_Escape)
        }
    }
}

struct AnnotationKey: Hashable {
    private static let otherKeys = [
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]", kVK_ANSI_Minus: "-",
        kVK_ANSI_Equal: "=", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
        kVK_Space: "Space", kVK_Escape: "Esc"
    ]
    static let mask: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    let code: Int
    let modifiers: NSEvent.ModifierFlags

    init(_ code: Int, _ modifiers: NSEvent.ModifierFlags = []) {
        self.code = code
        self.modifiers = modifiers
    }

    init(_ shortcut: Shortcut) { self.init(shortcut.code, shortcut.modifiers) }

    func hash(into hasher: inout Hasher) {
        hasher.combine(code)
        hasher.combine(modifiers.rawValue)
    }

    init?(event: NSEvent) {
        guard event.type == .keyDown, !event.modifierFlags.contains(.function) else { return nil }
        self.init(Int(event.keyCode), event.modifierFlags.intersection(Self.mask))
    }

    private var name: String? { Shortcut.keys[code] ?? Self.otherKeys[code] }
    var display: String { display(in: .chinese) }
    func display(in language: AppLanguage) -> String {
        if code == kVK_Space { return language.text("空格", "Space") }
        // 只有通过 allowed 校验的绑定和内置默认键会进入界面。
        return Shortcut.display(name!, modifiers: modifiers)
    }

    func allowed(for action: Action) -> Bool {
        guard name != nil, modifiers.isSubset(of: Self.mask) else { return false }
        if code == kVK_Escape { return action == .exit && modifiers.isEmpty }
        if code == kVK_Space { return modifiers.isEmpty }
        if modifiers == .command {
            if code == kVK_ANSI_Z { return action == .undo }
            if [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_V, kVK_ANSI_Q, kVK_ANSI_W].contains(code) { return false }
        }
        if modifiers == [.shift, .command] {
            if code == kVK_ANSI_Z { return action == .redo }
            if code == kVK_ANSI_V || code == kVK_ANSI_Q { return false }
        }
        return true
    }
}

@MainActor
final class AnnotationShortcuts {
    private static let storageKey = "annotationShortcuts"
    private let defaults: UserDefaults?
    private var bindings = [Action: AnnotationKey]()
    private var actions = [AnnotationKey: Action]()

    init(defaults: UserDefaults? = nil, global: Shortcut = .standard) {
        self.defaults = defaults
        let saved = defaults?.dictionary(forKey: Self.storageKey) ?? [:]
        // 先读自定义项，允许两个操作合法互换。重复改键按操作顺序保留第一项。
        for action in Action.all {
            guard let entry = saved[action.identifier] as? [String: Int],
                  let code = entry["code"], let flags = entry["modifiers"], flags >= 0 else { continue }
            let key = AnnotationKey(code, .init(rawValue: UInt(flags)))
            guard key.allowed(for: action), key != AnnotationKey(global), actions[key] == nil else { continue }
            bindings[action] = key
            actions[key] = action
        }
        // 默认键归原操作所有。若被借用，只沿占用关系逐个还原，直到找到空位。
        for action in Action.all where bindings[action] == nil {
            var next: Action? = action
            while let owner = next {
                let key = owner.defaultKey
                bindings[owner] = key
                next = actions.updateValue(owner, forKey: key)
            }
        }
    }

    subscript(_ action: Action) -> AnnotationKey { bindings[action]! }

    func owner(of key: AnnotationKey) -> Action? { actions[key] }

    func action(for event: NSEvent) -> Action? {
        guard let key = AnnotationKey(event: event) else { return nil }
        if let exact = actions[key] { return exact }
        // 旧版按住 Shift 画图时也可切换工具。用户单独指定的 Shift 组合优先。
        guard key.modifiers == .shift, key.code != kVK_Space else { return nil }
        return actions[AnnotationKey(key.code)]
    }

    func assign(_ key: AnnotationKey, to action: Action, global: Shortcut, language: AppLanguage = .chinese) -> String? {
        guard key != AnnotationKey(global) else { return language.globalConflict }
        if let owner = actions[key], owner != action {
            return language.conflicts(with: owner, key: key.display(in: language))
        }
        guard key.allowed(for: action) else { return language.unsupportedKey }
        actions.removeValue(forKey: self[action])
        bindings[action] = key
        actions[key] = action
        save()
        return nil
    }

    func reset() {
        actions.removeAll(keepingCapacity: true)
        for action in Action.all {
            bindings[action] = action.defaultKey
            actions[action.defaultKey] = action
        }
        defaults?.removeObject(forKey: Self.storageKey)
    }

    private func save() {
        guard let defaults else { return }
        var saved = [String: [String: Int]]()
        for (action, key) in bindings where key != action.defaultKey {
            saved[action.identifier] = ["code": key.code, "modifiers": Int(key.modifiers.rawValue)]
        }
        defaults.set(saved, forKey: Self.storageKey)
    }
}

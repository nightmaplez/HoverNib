import AppKit
import Carbon.HIToolbox

struct Shortcut: Equatable {
    static let keys = Dictionary(uniqueKeysWithValues: zip([
        kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
        kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L,
        kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
        kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
        kVK_ANSI_Y, kVK_ANSI_Z, kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3,
        kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9
    ], "abcdefghijklmnopqrstuvwxyz0123456789".map(String.init)))

    private static let symbols: [(NSEvent.ModifierFlags, String, Int)] = [
        (.control, "⌃", controlKey), (.option, "⌥", optionKey),
        (.shift, "⇧", shiftKey), (.command, "⌘", cmdKey)
    ]
    static let standard = Shortcut()

    let code: Int
    let modifiers: NSEvent.ModifierFlags
    let keyEquivalent: String

    // 默认启动无需构造可录制键位表，只有读到自定义配置或开始录制时才会用到它。
    private init() {
        code = kVK_ANSI_A
        modifiers = [.control, .option]
        keyEquivalent = "a"
    }

    static func display(_ key: String, modifiers: NSEvent.ModifierFlags) -> String {
        symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + key.uppercased()
    }

    var display: String { Self.display(keyEquivalent, modifiers: modifiers) }

    fileprivate var carbonModifiers: UInt32 {
        UInt32(Self.symbols.reduce(0) { modifiers.contains($1.0) ? $0 | $1.2 : $0 })
    }

    init?(event: NSEvent) {
        guard event.type == .keyDown, !event.isARepeat else { return nil }
        self.init(code: Int(event.keyCode), modifiers: event.modifierFlags)
    }

    init?(code: Int, modifiers: NSEvent.ModifierFlags) {
        let flags = modifiers.intersection([.control, .option, .shift, .command])
        guard let key = Self.keys[code],
              !flags.subtracting(.shift).isEmpty,
              flags != .command || !"acvxzqw".contains(key),
              flags != [.shift, .command] || !"zvq".contains(key) else { return nil }
        self.code = code
        self.modifiers = flags
        self.keyEquivalent = key
    }

    static func load(from defaults: UserDefaults) -> Shortcut {
        guard let saved = defaults.dictionary(forKey: "shortcut") as? [String: Int],
              let code = saved["code"], let flags = saved["modifiers"], flags >= 0,
              let shortcut = Shortcut(code: code, modifiers: .init(rawValue: UInt(flags))),
              shortcut.modifiers.rawValue == UInt(flags)
        else { return .standard }
        return shortcut
    }

    func save(to defaults: UserDefaults) {
        defaults.set(["code": code, "modifiers": Int(modifiers.rawValue)], forKey: "shortcut")
    }
}

@MainActor
final class HotKey {
    private let handler: () -> Void
    private let defaults: UserDefaults
    private var listener: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var identifier = EventHotKeyID(signature: 0x484E4942, id: 0) // HNIB
    private var isDown = false
    private(set) var shortcut: Shortcut
    var isRegistered: Bool { registration != nil }

    init(defaults: UserDefaults = .standard, handler: @escaping () -> Void) {
        self.defaults = defaults
        shortcut = Shortcut.load(from: defaults)
        self.handler = handler
    }

    // 读取快捷键与接管全局按键分开，只有应用入口主动启用 Carbon。
    func start() {
        guard listener == nil else { return }
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated { owner.receive(event) }
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &listener)
        if status == noErr { register(shortcut) }
    }

    deinit {
        MainActor.assumeIsolated {
            unregister()
            if let listener { RemoveEventHandler(listener) }
        }
    }

    @discardableResult
    func register(_ shortcut: Shortcut) -> Bool {
        guard listener != nil else { return false }
        if isRegistered, shortcut == self.shortcut { return true }

        // 先独占注册新键。冲突时保留旧键，递增 ID 以丢弃排队中的旧事件。
        let next = EventHotKeyID(signature: identifier.signature, id: identifier.id &+ 1)
        var token: EventHotKeyRef?
        guard RegisterEventHotKey(
            UInt32(shortcut.code), shortcut.carbonModifiers, next,
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &token
        ) == noErr, let token else { return false }

        unregister()
        registration = token
        identifier = next
        if self.shortcut != shortcut {
            self.shortcut = shortcut
            shortcut.save(to: defaults)
        }
        return true
    }

    func unregister() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        isDown = false
    }

    private func receive(_ event: EventRef) -> OSStatus {
        var key = EventHotKeyID()
        guard isRegistered, GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &key
        ) == noErr, key.signature == identifier.signature, key.id == identifier.id
        else { return OSStatus(eventNotHandledErr) }

        let wasDown = isDown
        isDown = GetEventKind(event) == kEventHotKeyPressed
        if isDown && !wasDown { handler() }
        return noErr
    }
}

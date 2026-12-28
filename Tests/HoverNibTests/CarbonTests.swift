import AppKit
import Carbon.HIToolbox
import Testing
@testable import HoverNib

@MainActor
struct CarbonTests {
    // 直接给本进程的 Carbon 事件目标发送热键通知，不向桌面发送按键。
    private func send(_ kind: Int, id: UInt32) throws {
        var reference: EventRef?
        let status = CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(),
                                 EventAttributes(kEventAttributeNone), &reference)
        try #require(status == noErr)
        let event = try #require(reference)
        defer { ReleaseEvent(event) }
        var key = EventHotKeyID(signature: 0x484E4942, id: id)
        try #require(SetEventParameter(event, EventParamName(kEventParamDirectObject),
                                      EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &key) == noErr)
        _ = SendEventToEventTarget(event, GetApplicationEventTarget())
    }

    @Test func registrationConflictRepeatAndRestart() throws {
        _ = NSApplication.shared
        let domain = "HoverNibTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let flags: NSEvent.ModifierFlags = [.control, .shift, .option, .command]
        let first = try #require(Shortcut(code: kVK_ANSI_8, modifiers: flags))
        let second = try #require(Shortcut(code: kVK_ANSI_9, modifiers: flags))
        first.save(to: defaults)
        var count = 0
        let hotKey = HotKey(defaults: defaults) { count += 1 }
        defer { hotKey.unregister() }
        #expect(!hotKey.isRegistered)
        #expect(!hotKey.register(second))
        hotKey.start()
        hotKey.start()
        try #require(hotKey.isRegistered)
        #expect(hotKey.shortcut == first)
        // 另一个注册者独占同一组合时，快捷键设置保留原键位并标明不可用。
        let blocked = HotKey(defaults: defaults) {}
        blocked.start()
        try #require(!blocked.isRegistered)
        for key in [hotKey, blocked] {
            let info = InfoPanel(hotKey: key, record: true) {}
            defer { info.close() }
            let surface = try #require(NSApp.windows.first { $0.delegate === info }?.contentView)
            let titles = surface.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
            let title = try #require(titles.first { $0.hasPrefix("开始 / 结束标注") })
            #expect(title.contains("不可用") == !key.isRegistered)
            #expect(titles.contains(key.shortcut.display))
            #expect(surface.subviews.filter { $0 is ToolShortcutRow }.count == Tool.allCases.count)
            info.setLanguage(.english)
            let fields = surface.subviews.compactMap { $0 as? NSTextField }
            #expect(fields.contains { $0.stringValue == AppLanguage.english.globalTitle(registered: key.isRegistered) })
            #expect(fields.contains { $0.stringValue == key.shortcut.display })
            for field in fields { #expect(field.intrinsicContentSize.width <= field.bounds.width, "\(field.stringValue)") }
        }
        try send(kEventHotKeyPressed, id: 1)
        try send(kEventHotKeyPressed, id: 1)
        #expect(count == 1)
        try send(kEventHotKeyReleased, id: 1)
        try send(kEventHotKeyPressed, id: 1)
        #expect(count == 2)

        var conflict: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_9), UInt32(controlKey | shiftKey | optionKey | cmdKey),
                                         EventHotKeyID(signature: 0x54455354, id: 1), GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive), &conflict)
        try #require(result == noErr)
        let token = try #require(conflict)
        #expect(!hotKey.register(second))
        #expect(hotKey.isRegistered)
        #expect(hotKey.shortcut == first)
        #expect(Shortcut.load(from: defaults) == first)
        #expect(UnregisterEventHotKey(token) == noErr)
        try #require(hotKey.register(second))
        try send(kEventHotKeyPressed, id: 1)
        #expect(count == 2)
        try send(kEventHotKeyPressed, id: 2)
        #expect(count == 3)
        hotKey.unregister()
        let reloaded = HotKey(defaults: defaults) {}
        defer { reloaded.unregister() }
        #expect(!reloaded.isRegistered)
        reloaded.start()
        #expect(reloaded.isRegistered)
        #expect(reloaded.shortcut == second)
    }
}

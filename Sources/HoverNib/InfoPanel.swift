import AppKit
import Carbon.HIToolbox

@MainActor
final class InfoPanel: NSObject, NSWindowDelegate {
    private static let inset: CGFloat = 24
    private static let headerHeight: CGFloat = 184
    let recordsShortcut: Bool
    private var language: AppLanguage
    private let hotKey: HotKey
    private let shortcuts: AnnotationShortcuts
    private let window: Panel
    private let surface: Surface
    private let onClose: () -> Void
    private var monitor: Any?
    private var message: NSTextField?
    private var guide: NSTextField?
    private var badges = [Action: KeyBadge]()
    private var titles = [Action: NSTextField]()
    private var toolRows = [Tool: ToolShortcutRow]()
    private(set) var recording: Action?

    init(hotKey: HotKey, record: Bool, shortcuts: AnnotationShortcuts = AnnotationShortcuts(),
         language: AppLanguage = .chinese, onClose: @escaping () -> Void) {
        self.hotKey = hotKey
        self.shortcuts = shortcuts
        self.language = language
        self.onClose = onClose
        recordsShortcut = record
        let count = max(Tool.allCases.count, InkColor.allCases.count) + max(Action.sizes.count, Action.editing.count)
        let height = Self.headerHeight + CGFloat(count) * DesignTokens.shortcutSpacing + 112
        let size = record ? CGSize(width: 464, height: height) : CGSize(width: 300, height: 112)
        window = Panel(frame: CGRect(origin: .zero, size: size), levelOffset: 2, takesKeys: true)
        surface = Surface(size: size, radius: DesignTokens.panelRadius)
        super.init()
        window.contentView = surface
        window.delegate = self
        window.isMovableByWindowBackground = true
        populate()
    }

    func setLanguage(_ choice: AppLanguage) {
        guard choice != language else { return }
        language = choice
        // 保持窗口位置和已有的本地监听器，继续录制之前选中的操作。
        surface.subviews = []
        badges.removeAll()
        titles.removeAll()
        toolRows.removeAll()
        populate()
        if let recording { select(recording) }
    }

    private func populate() {
        let size = surface.bounds.size
        let close = NSButton(title: "×", target: self, action: #selector(close))
        if let icon = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: language.close) {
            close.image = icon
            close.imagePosition = .imageOnly
        }
        close.setAccessibilityLabel(language.close)
        close.isBordered = false
        close.frame = CGRect(x: size.width - 40, y: size.height - 40, width: 28, height: 28)
        close.contentTintColor = .labelColor
        surface.addSubview(close)
        if recordsShortcut {
            recorder()
            shortcutTable()
        } else {
            about()
        }
    }

    func show() {
        guard monitor == nil else { return }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else {
            close()
            return
        }
        let area = screen.visibleFrame
        window.setFrameOrigin(CGPoint(x: (area.midX - window.frame.width / 2).rounded(),
                                      y: (area.midY - window.frame.height / 2).rounded()))
        window.makeKeyAndOrderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window.isKeyWindow else { return event }
            self.handle(event)
            return nil
        }
    }

    func handle(_ event: NSEvent) {
        guard event.type == .keyDown, !event.isARepeat else { return }
        guard recordsShortcut else { close(); return }
        let code = Int(event.keyCode)
        if let action = recording {
            if code == kVK_Escape { select(nil); return }
            let restore = code == kVK_Delete && event.modifierFlags.intersection(AnnotationKey.mask).isEmpty
            guard let key = restore ? action.defaultKey : AnnotationKey(event: event) else {
                guide?.stringValue = language.keyHint
                return
            }
            if let error = shortcuts.assign(key, to: action, global: hotKey.shortcut, language: language) {
                guide?.stringValue = error
            } else {
                updateBadges()
                select(nil)
                guide?.stringValue = language.assigned(action, key: key.display(in: language))
            }
        } else if code == kVK_Escape {
            close()
        } else if let shortcut = Shortcut(event: event) {
            record(shortcut)
        } else {
            message?.stringValue = language.globalInvalid
        }
    }

    // Carbon 会先收到当前全局组合键。录制标注键时只提示冲突，不关闭窗口或切换会话。
    func globalShortcutPressed() {
        if recording != nil { guide?.stringValue = language.globalConflict }
        else { close() }
    }

    @objc func close() { window.close() }
    func windowDidResignKey(_ notification: Notification) { close() }
    func windowWillClose(_ notification: Notification) {
        window.delegate = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        onClose()
    }

    private func recorder() {
        let top = surface.bounds.height
        let title = language.globalTitle(registered: hotKey.isRegistered)
        surface.addSubview(label(title, font: .systemFont(ofSize: 17, weight: .semibold),
                                 frame: CGRect(x: Self.inset, y: top - 40, width: 352, height: 24)))
        let value = label(hotKey.shortcut.display, font: DesignTokens.digits(25),
                          frame: CGRect(x: Self.inset, y: top - 80, width: 272, height: 36))
        surface.addSubview(value)
        let hint = hotKey.isRegistered ? language.globalHint : language.globalTaken
        let message = label(hint, font: .systemFont(ofSize: 13),
                            frame: CGRect(x: Self.inset, y: top - 104, width: 416, height: 20))
        self.message = message
        surface.addSubview(message)
        let restore = NSButton(title: language.text("恢复默认", "Reset Shortcut"), target: self, action: #selector(restoreDefault))
        restore.frame = CGRect(x: 312, y: top - 80, width: 132, height: 32)
        restore.setAccessibilityLabel(language.text("恢复全局快捷键默认值", "Reset global shortcut"))
        surface.addSubview(restore)
    }

    @objc private func restoreDefault() {
        select(nil)
        record(.standard)
    }

    private func record(_ value: Shortcut) {
        if let owner = shortcuts.owner(of: AnnotationKey(value)) {
            message?.stringValue = language.conflicts(with: owner, key: value.display)
        } else if hotKey.register(value) {
            close()
        } else {
            message?.stringValue = language.globalTaken
        }
    }

    private func about() {
        let logo = NSImageView(image: Brand.about())
        logo.frame = CGRect(x: 16, y: 16, width: 80, height: 80)
        surface.addSubview(logo)
        surface.addSubview(label("HoverNib", font: .systemFont(ofSize: 22, weight: .semibold),
                                 frame: CGRect(x: 108, y: 56, width: 144, height: 28)))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        surface.addSubview(label(language.text("版本 ", "Version ") + version, font: DesignTokens.digits(),
                                 frame: CGRect(x: 108, y: 32, width: 160, height: 20)))
    }

    private func separator(at y: CGFloat) {
        let line = NSBox(frame: CGRect(x: Self.inset, y: y, width: surface.bounds.width - 2 * Self.inset, height: 1))
        line.boxType = .separator
        surface.addSubview(line)
    }

    private func shortcutTable() {
        let left = Self.inset, right = surface.bounds.width - Self.inset
        var y = surface.bounds.height - Self.headerHeight
        separator(at: y + 64)
        surface.addSubview(label(language.text("标注快捷键", "Annotation Shortcuts"), font: .systemFont(ofSize: 15, weight: .semibold),
                                 frame: CGRect(x: left, y: y + 28, width: 264, height: 24)))
        let restore = NSButton(title: language.text("恢复标注默认值", "Reset Shortcuts"), target: self, action: #selector(resetAnnotations))
        restore.frame = CGRect(x: 312, y: y + 24, width: 132, height: 32)
        surface.addSubview(restore)
        let guide = label(language.guide, font: .systemFont(ofSize: 13),
                          frame: CGRect(x: left, y: y, width: right - left, height: 20))
        self.guide = guide
        surface.addSubview(guide)

        for (index, tool) in Tool.allCases.enumerated() {
            let row = ToolShortcutRow(width: 248)
            row.setFrameOrigin(CGPoint(x: left, y: y - CGFloat(index + 1) * DesignTokens.shortcutSpacing))
            surface.addSubview(row)
            toolRows[tool] = row
            bind(row.key, to: .tool(tool))
        }
        addColumn(InkColor.allCases.map(Action.color), x: 300, top: y, right: right)
        y -= CGFloat(max(Tool.allCases.count, InkColor.allCases.count)) * DesignTokens.shortcutSpacing
        separator(at: y - 16)
        y -= 20
        addColumn(Action.sizes, x: left, top: y, right: 232)
        addColumn(Action.editing, x: 252, top: y, right: right)
        updateBadges()
        y -= CGFloat(max(Action.sizes.count, Action.editing.count)) * DesignTokens.shortcutSpacing
        separator(at: y - 16)
        for note in language.shortcutNotes {
            y -= 24
            let field = label(note, font: .systemFont(ofSize: 12),
                              frame: CGRect(x: left, y: y - 24, width: right - left, height: 20))
            field.textColor = .secondaryLabelColor
            surface.addSubview(field)
        }
    }

    private func addColumn(_ actions: [Action], x: CGFloat, top: CGFloat, right: CGFloat) {
        for (index, action) in actions.enumerated() {
            let y = top - CGFloat(index + 1) * DesignTokens.shortcutSpacing
            let badge = KeyBadge("", frame: CGRect(x: x, y: y, width: 36, height: DesignTokens.shortcutHeight))
            surface.addSubview(badge)
            bind(badge, to: action)
            let title = label(language.title(action), font: .systemFont(ofSize: 13),
                              frame: CGRect(x: x, y: y, width: right - x, height: DesignTokens.shortcutHeight))
            titles[action] = title
            surface.addSubview(title)
        }
    }

    private func bind(_ badge: KeyBadge, to action: Action) {
        badges[action] = badge
        badge.makeEditable(for: action, language: language) { [weak self] in
            guard let self else { return }
            self.select(self.recording == action ? nil : action)
        }
    }

    private func updateBadges() {
        // 每列按最长的组合键对齐。缩短组合时，标题也应随键帽移回去。
        let columns = [Tool.allCases.map(Action.tool), InkColor.allCases.map(Action.color), Action.sizes, Action.editing]
        for column in columns {
            let width = column.reduce(CGFloat(36)) { max($0, KeyBadge.width(for: shortcuts[$1].display(in: language))) }
            for action in column {
                guard let badge = badges[action] else { continue }
                let key = shortcuts[action].display(in: language)
                if case .tool(let tool) = action {
                    toolRows[tool]?.configure(tool, shortcut: key, minimumWidth: width, language: language)
                } else if let title = titles[action] {
                    badge.frame.size.width = width
                    badge.setText(key)
                    let x = badge.frame.maxX + 8
                    title.frame = CGRect(x: x, y: badge.frame.minY, width: title.frame.maxX - x, height: badge.frame.height)
                }
                badge.setRecording(false)
            }
        }
    }

    private func select(_ action: Action?) {
        if let recording { badges[recording]?.setRecording(false) }
        recording = action
        if let action {
            badges[action]?.setRecording(true)
            guide?.stringValue = language.recording(action)
        } else {
            guide?.stringValue = language.guide
        }
    }

    @objc private func resetAnnotations() {
        select(nil)
        shortcuts.reset()
        updateBadges()
        guide?.stringValue = language.text("已恢复所有标注快捷键，开始和结束标注的全局快捷键不变",
                                           "Annotation shortcuts reset. The global shortcut is unchanged.")
    }
}

import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults: UserDefaults
    private let startSession: (Session) -> Void
    private let presentInfo: (InfoPanel) -> Void
    let menu = NSMenu()
    private(set) var language: AppLanguage
    private var item: NSStatusItem?
    private lazy var hotKey = HotKey(defaults: defaults) { [weak self] in
        guard let self else { return }
        if let info = self.info, info.recordsShortcut { info.globalShortcutPressed() } else { self.toggle() }
    }
    private lazy var shortcuts = AnnotationShortcuts(defaults: defaults, global: hotKey.shortcut)
    private var session: Session?
    private let toolbarPosition = ToolbarPosition()
    private var info: InfoPanel?
    private lazy var toggleItem = NSMenuItem(title: "", action: #selector(toggle), keyEquivalent: "")
    private lazy var shortcutItem = NSMenuItem(title: "", action: #selector(settings), keyEquivalent: "")
    private lazy var loginItem = NSMenuItem(title: "", action: #selector(toggleLogin), keyEquivalent: "")
    private lazy var aboutItem = NSMenuItem(title: "", action: #selector(about), keyEquivalent: "")
    private lazy var quitItem = NSMenuItem(title: "", action: #selector(quit), keyEquivalent: "q")
    private lazy var languageItem: NSMenuItem = {
        let entry = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for choice in AppLanguage.allCases {
            let option = menu.addItem(withTitle: choice.name, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            option.target = self
            option.representedObject = choice.rawValue
        }
        entry.submenu = menu
        return entry
    }()

    init(defaults: UserDefaults = .standard, startSession: @escaping (Session) -> Void = { $0.start() },
         presentInfo: @escaping (InfoPanel) -> Void = { $0.show() }) {
        self.defaults = defaults
        self.startSession = startSession
        self.presentInfo = presentInfo
        language = AppLanguage.load(from: defaults)
        super.init()
        menu.delegate = self
    }

    func enableGlobalShortcut() { hotKey.start() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.item = item
        item.button?.image = Brand.template(size: 18)
        item.button?.setAccessibilityLabel("HoverNib")
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu.numberOfItems == 0 {
            menu.items = [
                toggleItem, .separator(), shortcutItem, languageItem, loginItem, .separator(), aboutItem, quitItem
            ]
            for entry in menu.items where !entry.isSeparatorItem { entry.target = self }
        }
        toggleItem.keyEquivalent = hotKey.shortcut.keyEquivalent
        toggleItem.keyEquivalentModifierMask = hotKey.shortcut.modifiers
        let status = SMAppService.mainApp.status
        loginItem.state = status == .enabled ? .on : (status == .requiresApproval ? .mixed : .off)
        refreshMenuTitles()
    }

    private func refreshMenuTitles() {
        toggleItem.title = language.toggle(active: session != nil)
        shortcutItem.title = language.settings(registered: hotKey.isRegistered)
        languageItem.title = language.languageMenu
        languageItem.submenu?.title = language.languageMenu
        for option in languageItem.submenu?.items ?? [] {
            option.state = option.representedObject as? String == language.rawValue ? .on : .off
        }
        loginItem.title = language.login(needsApproval: loginItem.state == .mixed)
        aboutItem.title = language.about
        quitItem.title = language.quit
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String, let choice = AppLanguage(rawValue: code),
              choice != language else { return }
        language = choice
        choice.save(to: defaults)
        refreshMenuTitles()
        session?.language = choice
        info?.setLanguage(choice)
    }

    @objc func toggle() {
        info?.close()
        if let session {
            self.session = nil
            session.stop()
        } else {
            let session = Session(toolbarPosition: toolbarPosition, shortcuts: shortcuts, language: language) { [weak self] in
                self?.toggle()
            }
            self.session = session
            startSession(session)
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        session?.rebuildScreens()
    }

    @objc private func settings() { showInfo(record: true) }
    @objc private func about() { showInfo(record: false) }

    private func showInfo(record: Bool) {
        info?.close()
        let panel = InfoPanel(hotKey: hotKey, record: record, shortcuts: shortcuts, language: language) { [weak self] in
            self?.info = nil
            if record { self?.session?.refreshShortcuts() }
        }
        info = panel
        presentInfo(panel)
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default:
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = language.loginError
            alert.informativeText = language.loginAdvice + "\n" + error.localizedDescription
            alert.addButton(withTitle: language.text("好", "OK"))
            alert.runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        hotKey.unregister()
        session?.stop()
        info?.close()
    }
}

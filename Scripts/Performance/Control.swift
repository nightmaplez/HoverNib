import AppKit

// 每个对照单独编译，使用同一部署目标、LSUIElement、优化级别及签名方式。
@main @MainActor
struct Control {
    #if STATUS
    static var item: NSStatusItem?
    #endif

    #if TEXT
    static var windows: [NSPanel] = []
    static func prepareText() {
        for screen in NSScreen.screens {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.contentView?.wantsLayer = true
            windows.append(panel)
        }
        guard let panel = windows.first, let canvas = panel.contentView else { exit(1) }
        let material = NSVisualEffectView(frame: CGRect(x: 0, y: 0, width: 504, height: 52))
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        canvas.addSubview(material)
        let text = NSTextView(frame: CGRect(x: 200, y: 100, width: 520, height: 48))
        text.isRichText = false
        text.font = .systemFont(ofSize: 28, weight: .semibold)
        text.allowsUndo = true
        canvas.addSubview(text)
        guard panel.makeFirstResponder(text) else { exit(1) }
        let range = NSRange(location: NSNotFound, length: 0)
        text.setMarkedText("bi", selectedRange: NSRange(location: 2, length: 0), replacementRange: range)
        guard text.hasMarkedText() else { exit(1) }
        text.insertText("落笔 HoverNib", replacementRange: range)
        guard text.string == "落笔 HoverNib" else { exit(1) }
    }
    #endif

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        #if STATUS
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        #endif
        #if TEXT
        prepareText()
        #endif
        app.run()
    }
}

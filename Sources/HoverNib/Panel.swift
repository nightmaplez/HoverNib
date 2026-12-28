import AppKit

// 非激活面板可以独占键盘焦点，同时留在其他应用的全屏空间。
final class Panel: NSPanel {
    private let takesKeys: Bool
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect, levelOffset: Int, takesKeys: Bool = false, shadow: Bool = true) {
        self.takesKeys = takesKeys
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary,
                              .ignoresCycle, .canJoinAllApplications]
        // 画布、工具条和浮窗置于 Dock 与菜单栏之间。菜单栏隐藏时仍可画到屏幕顶边。
        level = .init(rawValue: NSWindow.Level.mainMenu.rawValue - 3 + levelOffset)
        animationBehavior = .none
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = shadow
        acceptsMouseMovedEvents = true
        isRestorable = false
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

extension CGRect {
    func placing(_ size: CGSize, at point: CGPoint) -> CGRect {
        CGRect(x: max(minX, min(point.x, maxX - size.width)),
               y: max(minY, min(point.y, maxY - size.height)), width: size.width, height: size.height)
    }
}

@MainActor
func label(_ text: String, font: NSFont, frame: CGRect,
           alignment: NSTextAlignment = .left) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = font
    field.alignment = alignment
    field.frame = frame
    field.textColor = .labelColor
    return field
}

final class KeyBadge: NSView {
    private let field: NSTextField
    private var onPress: (() -> Void)?
    private var language = AppLanguage.chinese

    static func width(for text: String) -> CGFloat {
        max(20, DesignTokens.textWidth(text, font: DesignTokens.digits()) + 12)
    }

    init(_ text: String, frame: CGRect) {
        field = label(text, font: DesignTokens.digits(),
                      frame: CGRect(x: 0, y: 2, width: frame.width, height: 16), alignment: .center)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = DesignTokens.badgeRadius
        layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.18).cgColor
        field.autoresizingMask = .width
        addSubview(field)
    }

    required init?(coder: NSCoder) { return nil }

    func setText(_ text: String) {
        if field.stringValue != text { field.stringValue = text }
    }

    func makeEditable(for action: Action, language: AppLanguage, onPress: @escaping () -> Void) {
        self.onPress = onPress
        self.language = language
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(language.title(action) + language.text("快捷键", " shortcut"))
        setAccessibilityHelp(language.shortcutHelp)
    }

    func setRecording(_ active: Bool) {
        layer?.borderWidth = active ? 1.5 : 0
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.backgroundColor = active ? NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            : NSColor.gray.withAlphaComponent(0.18).cgColor
        setAccessibilityValue(active ? language.text("正在录制", "Recording") : field.stringValue)
    }

    override func resetCursorRects() {
        if onPress != nil { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return onPress == nil ? hit : self
    }

    override func mouseDown(with event: NSEvent) { _ = accessibilityPerformPress() }
    override func accessibilityPerformPress() -> Bool {
        guard let onPress else { return false }
        onPress()
        return true
    }
}

// 工具条悬停提示和快捷键表共用同一行，给多修饰键组合留出空间。
final class ToolShortcutRow: NSView {
    let key: KeyBadge
    private let title: NSTextField
    private let gesture: NSTextField

    init(width: CGFloat) {
        let height = DesignTokens.shortcutHeight
        key = KeyBadge("", frame: CGRect(x: 0, y: 0, width: height, height: height))
        title = label("", font: .systemFont(ofSize: 13, weight: .medium),
                      frame: CGRect(x: 28, y: 0, width: 36, height: height))
        gesture = label("", font: .systemFont(ofSize: 12),
                        frame: CGRect(x: 72, y: 0, width: width - 72, height: height), alignment: .right)
        gesture.textColor = .secondaryLabelColor
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: height))
        addSubview(key)
        addSubview(title)
        addSubview(gesture)
    }

    required init?(coder: NSCoder) { return nil }

    func configure(_ tool: Tool, shortcut: String, minimumWidth: CGFloat = 20, language: AppLanguage) {
        key.setText(shortcut)
        let width = max(minimumWidth, KeyBadge.width(for: shortcut))
        key.frame.size.width = width
        title.stringValue = language.title(.tool(tool))
        let titleWidth = max(36, ceil(title.intrinsicContentSize.width / 4) * 4)
        title.frame = CGRect(x: width + 8, y: 0, width: titleWidth, height: bounds.height)
        let x = title.frame.maxX + 4
        gesture.frame = CGRect(x: x, y: 0, width: bounds.width - x, height: bounds.height)
        gesture.stringValue = language.gesture(tool)
    }
}

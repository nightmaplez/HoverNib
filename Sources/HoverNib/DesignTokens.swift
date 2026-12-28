import AppKit

enum Tool: Int, CaseIterable {
    // 顺序对应数字快捷键。椭圆复用框选位置，不改变原有 1–4 和胶囊宽度。
    case pen, box, arrow, text, ellipse
    static let toolbarSlots: [Tool] = [.pen, .box, .arrow, .text]

    var key: String { Action.tool(self).defaultKey.display }
    var title: String { AppLanguage.chinese.title(.tool(self)) }
    var gestureHint: String { AppLanguage.chinese.gesture(self) }

    var symbol: String? {
        switch self {
        case .pen: "pencil"
        case .box: "rectangle"
        case .arrow: "arrow.up.right"
        case .text: nil
        case .ellipse: "oval"
        }
    }

    var alternateShape: Tool? {
        switch self {
        case .box: .ellipse
        case .ellipse: .box
        default: nil
        }
    }
}

enum InkColor: Int, CaseIterable {
    case red, yellow, blue, green, white

    var nsColor: NSColor {
        let rgb = [0xFF394C, 0xFFB000, 0x1677FF, 0x00C580, 0xFFFFFF][rawValue]
        return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

@MainActor
enum DesignTokens {
    static let inset: CGFloat = 8
    static let control: CGFloat = 36
    static let toolSpacing: CGFloat = 40
    static let colorSpacing: CGFloat = 28
    static let dividerSpacing: CGFloat = 16
    static let gripWidth: CGFloat = 32
    static let height = control + 2 * inset
    static let radius = height / 2
    static let panelRadius: CGFloat = 20
    static let hintRadius: CGFloat = 12
    static let badgeRadius: CGFloat = 6
    static let shortcutHeight: CGFloat = 20
    static let shortcutSpacing: CGFloat = 28
    static let toolHintWidth: CGFloat = 224
    static let edge: CGFloat = 0.5
    static let duration: TimeInterval = 0.15
    static let hoverDelay = Duration.milliseconds(380)
    static let sizeDuration = Duration.milliseconds(720)
    static let avoidance: CGFloat = 28
    static let fadedAlpha: CGFloat = 0.16
    static let hoverAlpha: CGFloat = 0.08
    static let pressedAlpha: CGFloat = 0.15
    static let editorBackground = NSColor(srgbRed: 12 / 255, green: 16 / 255, blue: 21 / 255, alpha: 1)
    static let symbolSize: CGFloat = 16
    static let dotDiameter: CGFloat = 16
    static let ringDiameter: CGFloat = 24

    static var toolbarSize: CGSize {
        let tools = CGFloat(Tool.toolbarSlots.count) * toolSpacing
        let colors = CGFloat(InkColor.allCases.count) * colorSpacing
        let fixed = 2 * inset + gripWidth + 3 * dividerSpacing + 3 * control
        return CGSize(width: fixed + tools + colors, height: height)
    }

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func isDark(_ view: NSView) -> Bool {
        view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func ink(_ view: NSView) -> NSColor {
        NSColor(white: isDark(view) ? 0.98 : 0.08, alpha: 1)
    }

    static func digits(_ size: CGFloat = 12) -> NSFont {
        .monospacedDigitSystemFont(ofSize: size, weight: .medium)
    }

    static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width / 4) * 4
    }

    static func animate(_ changes: () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            changes()
        }
    }
}

@MainActor
enum Brand {
    static func template(size: CGFloat) -> NSImage {
        let image = NSImage(size: CGSize(width: size, height: size), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let offset = (size - 18) / 2
            context.translateBy(x: offset, y: offset)
            BrandMark.draw(in: context, color: .black, accent: .black)
            return true
        }
        image.isTemplate = true
        return image
    }

    static func about() -> NSImage {
        NSImage(named: "About") ?? template(size: 18)
    }
}

// 工具条、提示和小窗共用一层原生材质，边线随系统外观更新。
final class Surface: NSVisualEffectView {
    init(size: NSSize, radius: CGFloat, material: NSVisualEffectView.Material = .popover) {
        super.init(frame: CGRect(origin: .zero, size: size))
        self.material = material
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
        layer?.borderWidth = DesignTokens.edge
        refreshColors()
    }

    required init?(coder: NSCoder) { return nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        let dark = DesignTokens.isDark(self)
        layer?.borderColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.28 : 0.18).cgColor
        layer?.backgroundColor = NSColor(white: dark ? 0.09 : 1, alpha: 0.42).cgColor
    }
}

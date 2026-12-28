// 在仓库根目录执行 swift Scripts/GenerateBrand.swift
import CoreGraphics
import Foundation
import ImageIO

// 同一份绝对坐标路径驱动 SVG、像素输出和应用绘图代码，坐标原点在左上角。
struct Shape {
    let color: String
    let d: String

    var path: CGPath {
        let path = CGMutablePath()
        var tokens = d.split(whereSeparator: \.isWhitespace).makeIterator()
        func number() -> CGFloat {
            guard let token = tokens.next(), let value = Double(token), value.isFinite else {
                preconditionFailure("品牌路径缺少有效坐标")
            }
            return CGFloat(value)
        }
        func point() -> CGPoint { CGPoint(x: number(), y: number()) }
        while let command = tokens.next() {
            switch command {
            case "M": path.move(to: point())
            case "L": path.addLine(to: point())
            case "Q":
                let control = point()
                path.addQuadCurve(to: point(), control: control)
            case "C":
                let first = point(), second = point()
                path.addCurve(to: point(), control1: first, control2: second)
            case "Z": path.closeSubpath()
            default: preconditionFailure("未知路径指令 \(command)")
            }
        }
        return path
    }

    func draw(in context: CGContext) {
        guard color.count == 6, let rgb = UInt32(color, radix: 16) else {
            preconditionFailure("无效的品牌颜色 \(color)")
        }
        func channel(_ bit: Int) -> CGFloat { CGFloat(rgb >> bit & 255) / 255 }
        context.setFillColor(red: channel(16), green: channel(8), blue: channel(0), alpha: 1)
        context.addPath(path)
        context.fillPath()
    }

    var svg: String { "<path fill=\"#\(color)\" d=\"\(d)\"/>" }
}

// 1024 画布内留出 100 像素的 macOS 图标安全边距。
let tile = Shape(color: "111D2B", d: """
    M 386 100 L 638 100
    C 747 100 802 100 851 137 C 865 147 877 159 887 173 C 924 222 924 277 924 386
    L 924 638
    C 924 747 924 802 887 851 C 877 865 865 877 851 887 C 802 924 747 924 638 924
    L 386 924
    C 277 924 222 924 173 887 C 159 877 147 865 137 851 C 100 802 100 747 100 638
    L 100 386
    C 100 277 100 222 137 173 C 147 159 159 147 173 137 C 222 100 277 100 386 100 Z
    """)

let nibColor = "FFFFFF"

// 18 单位网格，笔尖和墨槽与左下角标沿同一条 45° 轴线对称。
func mark(template: Bool) -> [Shape] {
    let ink = template ? "000000" : nibColor
    return [
        Shape(color: template ? ink : "60F3C6", d: """
            M 2 10 C 2 8.67 4 8.67 4 10 L 4 12.5 C 4 13.33 4.67 14 5.5 14
            L 8 14 C 9.33 14 9.33 16 8 16 L 5.5 16 C 3.57 16 2 14.43 2 12.5 Z
            """),
        Shape(color: ink, d: """
            M 9.74 3.7 L 10.96 2.48 Q 11.92 1.52 12.88 2.48
            L 15.52 5.12 Q 16.48 6.08 15.52 7.04 L 14.3 8.26 Z
            """),
        Shape(color: ink, d: """
            M 8.84 4.6 L 13.4 9.16 L 12.07 11.32 Q 11.89 11.62 11.5 11.69
            L 6.37 12.68 L 8.878 10.172
            C 9.447 10.280 10.021 10.005 10.292 9.492 C 10.563 8.980 10.468 8.351 10.058 7.942
            C 9.649 7.532 9.020 7.437 8.508 7.708 C 7.995 7.979 7.720 8.553 7.828 9.122
            L 5.32 11.63 L 6.31 6.5 Q 6.38 6.11 6.68 5.93 Z
            """)
    ]
}

let output = URL(fileURLWithPath: "Assets/Brand", isDirectory: true)
let transform = CGAffineTransform(a: 38, b: 0, c: 0, d: 38, tx: 170, ty: 170)

// 展开为直接绘制的指令，菜单栏启动时不需要路径解析器或位图解码器。
func writeBrandSource() throws {
    let url = URL(fileURLWithPath: "Sources/HoverNib/BrandMark.swift")
    var commands: [String] = []
    for shape in mark(template: false) {
        let fill = shape.color == nibColor ? "color" : "accent"
        commands.append("setFillColor(\(fill))")
        shape.path.applyWithBlock { pointer in
            let element = pointer.pointee
            func point(_ i: Int) -> String {
                let p = element.points[i]
                return ".init(x: \(p.x), y: \(p.y))"
            }
            switch element.type {
            case .moveToPoint: commands.append("move(to: \(point(0)))")
            case .addLineToPoint: commands.append("addLine(to: \(point(0)))")
            case .addQuadCurveToPoint:
                commands.append("addQuadCurve(to: \(point(1)), control: \(point(0)))")
            case .addCurveToPoint:
                commands.append("addCurve(to: \(point(2)), control1: \(point(0)), control2: \(point(1)))")
            case .closeSubpath: commands.append("closePath()")
            @unknown default: preconditionFailure("未知路径类型")
            }
        }
        commands.append("fillPath()")
    }
    let source = """
        // 由 Scripts/GenerateBrand.swift 生成，请在脚本中修改原始路径。
        import CoreGraphics

        enum BrandMark {
            // 左上角为原点，18 × 18 点。模板图标的两种颜色应相同。
            static func draw(in context: CGContext, color: CGColor, accent: CGColor) {
                context.saveGState()
                context.beginPath()
                context.\(commands.joined(separator: "\n        context."))
                context.restoreGState()
            }
        }

        """
    if (try? String(contentsOf: url, encoding: .utf8)) != source {
        try source.write(to: url, atomically: true, encoding: .utf8)
    }
}

func svg(named name: String, template: Bool) throws {
    let size = template ? 18 : 1024
    let shapes = mark(template: template).map(\.svg).joined(separator: "\n")
    let body = template ? shapes :
        "\(tile.svg)\n<g transform=\"translate(\(transform.tx) \(transform.ty)) scale(\(transform.a))\">\n\(shapes)\n</g>"
    let document = """
        <svg xmlns="http://www.w3.org/2000/svg" width="\(size)" height="\(size)" viewBox="0 0 \(size) \(size)">
        \(body)
        </svg>

        """
    try document.write(to: output.appendingPathComponent(name), atomically: true, encoding: .utf8)
}

func png(_ url: URL, size: Int, templateGrid: Int? = nil) throws {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    let scale = CGFloat(size) / CGFloat(templateGrid ?? 1024)
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: scale, y: -scale)
    if let templateGrid {
        // 工具条微标只收窄留白，保留整数像素的角标和原始笔尖比例。
        let inset = CGFloat(templateGrid - 18) / 2
        context.translateBy(x: inset, y: inset)
    } else {
        tile.draw(in: context)
        // Finder 小图标放大主体，角标外沿对齐到 3 / 6 像素。
        if size <= 32 {
            context.translateBy(x: 512, y: 512)
            context.scaleBy(x: 640 / 14, y: 640 / 14)
            context.translateBy(x: -9, y: -9)
        } else {
            context.concatenate(transform)
        }
    }
    mark(template: templateGrid != nil).forEach { $0.draw(in: context) }
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

func generate() throws {
    let files = FileManager.default
    try files.createDirectory(at: output, withIntermediateDirectories: true)
    try writeBrandSource()
    try svg(named: "HoverNib-Logo.svg", template: false)
    try svg(named: "HoverNib-MenuBar.svg", template: true)
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".iconset")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: folder) }
    for scale in 1...2 {
        let suffix = scale == 1 ? ".png" : "@2x.png"
        for (name, grid) in [("MenuBar", 18), ("Mark", 16)] {
            try png(output.appendingPathComponent(name + suffix), size: grid * scale, templateGrid: grid)
        }
        try png(output.appendingPathComponent("About" + suffix), size: 96 * scale)
        for points in [16, 32, 128, 256, 512] {
            let name = "icon_\(points)x\(points)" + suffix
            try png(folder.appendingPathComponent(name), size: points * scale)
        }
    }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", folder.path, "-o", output.appendingPathComponent("AppIcon.icns").path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
}

try generate()

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HoverNib",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "HoverNib"),
        .testTarget(name: "HoverNibTests", dependencies: ["HoverNib"]),
    ]
)

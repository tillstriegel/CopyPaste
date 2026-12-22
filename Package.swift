// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "CopyPaste",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "CopyPaste"),
        .testTarget(name: "CopyPasteTests", dependencies: ["CopyPaste"])
    ]
)

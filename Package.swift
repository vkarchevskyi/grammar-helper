// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "GrammarHelper",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "GrammarCore"),
        .executableTarget(name: "GrammarHelper", dependencies: ["GrammarCore"]),
        .testTarget(name: "GrammarCoreTests", dependencies: ["GrammarCore"]),
    ]
)

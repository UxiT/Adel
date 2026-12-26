// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Adel",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Adel", targets: ["Adel"]),
        .executable(name: "artel-hook", targets: ["ArtelHook"]),
    ],
    dependencies: [
        .package(url: "https://github.com/Lakr233/libghostty-spm.git", from: "2.2.2026122402"),
        .package(url: "https://github.com/gonzalezreal/swift-markdown-ui", from: "2.4.1"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        .target(name: "ArtelCore"),
        .executableTarget(name: "ArtelHook", dependencies: ["ArtelCore"]),
        .executableTarget(
            name: "Adel",
            dependencies: [
                "ArtelCore",
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
                .product(name: "GhosttyTheme", package: "libghostty-spm"),
                .product(name: "MarkdownUI", package: "swift-markdown-ui"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/Artel",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "ArtelCoreTests", dependencies: ["ArtelCore"]),
    ]
)

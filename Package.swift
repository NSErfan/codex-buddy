// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CodexBuddy",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "CodexBuddyPlugin", targets: ["CodexBuddyPlugin"]),
        .library(name: "CodexBuddyCore", targets: ["CodexBuddyCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/jkrukowski/swift-embeddings.git", exact: "0.0.16"),
        .package(url: "https://github.com/huggingface/swift-transformers.git", exact: "0.1.20")
    ],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3"),
        .target(name: "CodexBuddyCore", dependencies: [
            "CSQLite",
            .product(name: "Embeddings", package: "swift-embeddings"),
            .product(name: "Transformers", package: "swift-transformers")
        ]),
        .executableTarget(name: "CodexBuddyPlugin", dependencies: ["CodexBuddyCore"], resources: [.process("Resources")]),
        .testTarget(name: "CodexBuddyCoreTests", dependencies: ["CodexBuddyCore"]),
        .testTarget(name: "CodexBuddyPluginTests", dependencies: ["CodexBuddyPlugin", "CodexBuddyCore"])
    ],
    swiftLanguageModes: [.v5]
)

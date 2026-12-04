// swift-tools-version: 6.2

import PackageDescription

// Pilcrow's own libankibridge.a, from bridge; scripts/build-core.sh builds it.
let bridgeLibDir = "\(Context.packageDirectory)/../bridge/target/release"

let package = Package(
    name: "Pilcrow",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Pilcrow", targets: ["Pilcrow"]),
    ],
    dependencies: [
        // Keep in step with the protoc-gen-swift that generates Sources/AnkiCore/Generated.
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.38.1"),
    ],
    targets: [
        .systemLibrary(name: "AnkiBridgeC", path: "Sources/AnkiBridgeC"),
        .target(
            name: "AnkiCore",
            dependencies: [
                "AnkiBridgeC",
                .product(name: "SwiftProtobuf", package: "swift-protobuf"),
            ],
            linkerSettings: [
                .unsafeFlags(["-L", bridgeLibDir]),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
        .executableTarget(
            name: "Pilcrow",
            dependencies: ["AnkiCore"]),
        // Checks IR2's documents and notes in a new collection, without the UI.
        .executableTarget(name: "ircheck", dependencies: ["AnkiCore"]),
        // DeckCopy on copies of the collections, without the UI.
        .executableTarget(name: "deckcopy", dependencies: ["AnkiCore"]),
    ]
)

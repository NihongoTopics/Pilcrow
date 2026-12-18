// swift-tools-version: 6.2

import PackageDescription

// Pilcrow's own libankibridge.a, from bridge; scripts/build-core.sh builds it.
// PILCROW_BRIDGE_DIR names another folder for it, as a Linux cross build for ARM does.
let bridgeLibDir = Context.environment["PILCROW_BRIDGE_DIR"] ?? "\(Context.packageDirectory)/../bridge/target/release"

#if os(Linux)
// Linux: the same AnkiCore, ircheck and deckcopy, and in place of the SwiftUI app, PilcrowLinux:
// the app's logic files from Sources/Pilcrow (shared with the Mac app), with a GTK 4 and WebKitGTK
// interface in Sources/PilcrowLinux and the interface code it shares in Sources/PilcrowDesktop. See linux/README.md.
let sharedLogic = [
    "BrowserItems.swift", "BrowserList.swift", "BrowserModel.swift", "CollectionModel.swift", "ReviewModel.swift",
    "DocumentInfoDraft.swift", "DocumentImport.swift", "IRPage.swift", "IRPageScript.swift", "Text.swift",
].map { "Pilcrow/\($0)" }
// The Mac app's SwiftUI views, which PilcrowLinux replaces.
let macViews = [
    "BrowserView.swift", "CardWebView.swift", "Citations.swift", "ContentView.swift", "DocumentBook.swift",
    "DocumentImage.swift", "DocumentInfo.swift", "DocumentWindow.swift", "PilcrowApp.swift", "ReviewView.swift",
    "SettingsView.swift", "StatisticsView.swift", "TierChart.swift",
].map { "Pilcrow/\($0)" }
let appTargets: [Target] = [
    .systemLibrary(name: "CGtk", path: "Sources/CGtk", pkgConfig: "gtk4 webkitgtk-6.0 libadwaita-1"),
    .systemLibrary(name: "CGdkPixbuf", path: "Sources/CGdkPixbuf", pkgConfig: "gdk-pixbuf-2.0"),
    .executableTarget(
        name: "PilcrowLinux", dependencies: ["AnkiCore", "CGtk", "CGdkPixbuf"], path: "Sources",
        exclude: ["AnkiBridgeC", "AnkiCore", "deckcopy", "ircheck", "SQLite3", "CGtk", "CGdkPixbuf"] + macViews,
        sources: sharedLogic + ["PilcrowDesktop", "PilcrowLinux"]),
    .systemLibrary(name: "SQLite3", path: "Sources/SQLite3"),
]
let appProducts: [Product] = [.executable(name: "PilcrowLinux", targets: ["PilcrowLinux"])]
let ircheckDependencies: [Target.Dependency] = ["AnkiCore", "SQLite3", "CGdkPixbuf"]
let coreDependencies: [Target.Dependency] = [
    "AnkiBridgeC", .product(name: "SwiftProtobuf", package: "swift-protobuf"),
    .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])), "CGdkPixbuf",
]
#else
let appTargets: [Target] = [.executableTarget(name: "Pilcrow", dependencies: ["AnkiCore"])]
let appProducts: [Product] = [.executable(name: "Pilcrow", targets: ["Pilcrow"])]
let ircheckDependencies: [Target.Dependency] = ["AnkiCore"]
let coreDependencies: [Target.Dependency] = ["AnkiBridgeC", .product(name: "SwiftProtobuf", package: "swift-protobuf")]
#endif

let package = Package(
    name: "Pilcrow",
    platforms: [.macOS(.v26)],
    products: appProducts,
    dependencies: [
        // Keep in step with the protoc-gen-swift that generates Sources/AnkiCore/Generated.
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.38.1"),
        // CryptoKit's SHA256 on Linux. Named on the Mac too, so that Package.resolved is the same on
        // both; the Mac app doesn't build or link it.
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
    ],
    targets: appTargets + [
        .systemLibrary(name: "AnkiBridgeC", path: "Sources/AnkiBridgeC"),
        .target(
            name: "AnkiCore",
            dependencies: coreDependencies,
            linkerSettings: [
                .unsafeFlags(["-L", bridgeLibDir]),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
                // Anki's native-tls is OpenSSL on Linux (Security.framework on macOS).
                .linkedLibrary("ssl", .when(platforms: [.linux])),
                .linkedLibrary("crypto", .when(platforms: [.linux])),
            ]
        ),
        // Checks IR2's documents and notes in a new collection, without the UI.
        .executableTarget(name: "ircheck", dependencies: ircheckDependencies),
        // DeckCopy on copies of the collections, without the UI.
        .executableTarget(name: "deckcopy", dependencies: ["AnkiCore"]),
    ]
)

// swift-tools-version: 6.2

import PackageDescription

// Pilcrow's own libankibridge.a (ankibridge.lib on Windows), from bridge; scripts/build-core.sh builds it
// (build-core-linux.sh on Linux, build-core-windows.ps1 on Windows).
// PILCROW_BRIDGE_DIR names another folder for it, as a Linux cross build for ARM does.
let bridgeLibDir = Context.environment["PILCROW_BRIDGE_DIR"] ?? "\(Context.packageDirectory)/../bridge/target/release"

#if os(Linux) || os(Windows)
// Linux and Windows: the same AnkiCore, ircheck and deckcopy, and in place of the SwiftUI app, PilcrowLinux
// (GTK 4 and WebKitGTK) or PilcrowWindows (Win32 and WebView2): the app's logic files from Sources/Pilcrow
// (shared with the Mac app), and the interface code the two share in Sources/PilcrowDesktop. See
// linux/README.md and windows/INSTALL.md.
let sharedLogic = [
    "BrowserItems.swift", "BrowserList.swift", "BrowserModel.swift", "CollectionModel.swift", "ReviewModel.swift",
    "DocumentInfoDraft.swift", "DocumentImport.swift", "IRPage.swift", "IRPageScript.swift", "Text.swift",
].map { "Pilcrow/\($0)" }
// The Mac app's SwiftUI views, which PilcrowLinux and PilcrowWindows replace.
let macViews = [
    "BrowserView.swift", "CardWebView.swift", "Citations.swift", "ContentView.swift", "DocumentBook.swift",
    "DocumentImage.swift", "DocumentInfo.swift", "DocumentWindow.swift", "PilcrowApp.swift", "ReviewView.swift",
    "SettingsView.swift", "StatisticsView.swift", "TierChart.swift",
].map { "Pilcrow/\($0)" }
#endif

#if os(Linux)
let appTargets: [Target] = [
    .systemLibrary(name: "CGtk", path: "Sources/CGtk", pkgConfig: "gtk4 webkitgtk-6.0 libadwaita-1"),
    .systemLibrary(name: "CGdkPixbuf", path: "Sources/CGdkPixbuf", pkgConfig: "gdk-pixbuf-2.0"),
    .executableTarget(
        name: "PilcrowLinux", dependencies: ["AnkiCore", "CGtk", "CGdkPixbuf"], path: "Sources",
        exclude: ["AnkiBridgeC", "AnkiCore", "deckcopy", "ircheck", "SQLite3", "CGtk", "CGdkPixbuf",
                  "PilcrowWindows", "CWindowsImage", "CPilcrowWebView", "SQLite3Windows"] + macViews,
        sources: sharedLogic + ["PilcrowDesktop", "PilcrowLinux"]),
    .systemLibrary(name: "SQLite3", path: "Sources/SQLite3"),
]
let appProducts: [Product] = [.executable(name: "PilcrowLinux", targets: ["PilcrowLinux"])]
let ircheckDependencies: [Target.Dependency] = ["AnkiCore", "SQLite3", "CGdkPixbuf"]
let coreDependencies: [Target.Dependency] = [
    "AnkiBridgeC", .product(name: "SwiftProtobuf", package: "swift-protobuf"),
    .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux])), "CGdkPixbuf",
]
#elseif os(Windows)
// The WebView2 SDK, which scripts/build-app-windows.ps1 downloads. PILCROW_WEBVIEW2_DIR names another folder for it.
let webViewSDK = Context.environment["PILCROW_WEBVIEW2_DIR"] ?? "\(Context.packageDirectory)/../build/windows/webview2"
#if arch(arm64)
let webViewArch = "arm64"
#else
let webViewArch = "x64"
#endif
let appTargets: [Target] = [
    .systemLibrary(name: "SQLite3", path: "Sources/SQLite3Windows"),
    .target(
        name: "CWindowsImage",
        linkerSettings: [.linkedLibrary("windowscodecs"), .linkedLibrary("ole32"), .linkedLibrary("uuid")]),
    .target(
        name: "CPilcrowWebView",
        cxxSettings: [.unsafeFlags(["-I", "\(webViewSDK)/build/native/include"])],
        linkerSettings: [
            .unsafeFlags(["-L", "\(webViewSDK)/build/native/\(webViewArch)"]),
            .linkedLibrary("WebView2LoaderStatic"), .linkedLibrary("msvcprt"), .linkedLibrary("version"),
            .linkedLibrary("shlwapi"), .linkedLibrary("ole32"), .linkedLibrary("advapi32"),
            .linkedLibrary("comctl32"), .linkedLibrary("shell32"), .linkedLibrary("uuid"), .linkedLibrary("user32"),
        ]),
    .executableTarget(
        name: "PilcrowWindows", dependencies: ["AnkiCore", "CPilcrowWebView"], path: "Sources",
        exclude: ["AnkiBridgeC", "AnkiCore", "deckcopy", "ircheck", "SQLite3", "SQLite3Windows", "CGtk",
                  "CGdkPixbuf", "PilcrowLinux", "CWindowsImage", "CPilcrowWebView"] + macViews,
        sources: sharedLogic + ["PilcrowDesktop", "PilcrowWindows"],
        linkerSettings: [
            .linkedLibrary("user32"), .linkedLibrary("gdi32"), .linkedLibrary("shell32"), .linkedLibrary("dwmapi"),
            .linkedLibrary("advapi32"), .linkedLibrary("ole32"),
            // Common Controls 6 (TaskDialogIndirect, themed controls), in the manifest embedded in the exe.
            .unsafeFlags(["-Xlinker", "/MANIFEST:EMBED", "-Xlinker",
                          "/MANIFESTDEPENDENCY:type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'"]),
        ]),
]
let appProducts: [Product] = [.executable(name: "PilcrowWindows", targets: ["PilcrowWindows"])]
let ircheckDependencies: [Target.Dependency] = ["AnkiCore", "SQLite3", "CWindowsImage"]
let coreDependencies: [Target.Dependency] = [
    "AnkiBridgeC", .product(name: "SwiftProtobuf", package: "swift-protobuf"),
    .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.windows])), "CWindowsImage",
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
        // CryptoKit's SHA256 on Linux and Windows. Named on the Mac too, so that Package.resolved is the same on
        // all three; the Mac app doesn't build or link it.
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
                // And Schannel on Windows. The system libraries ankibridge.lib needs: what
                // "cargo rustc -p ankibridge -- --print native-static-libs" lists (the windows.*.lib files it
                // names are inside ankibridge.lib), and crypt32, advapi32, secur32 and ncrypt for Schannel.
                .linkedLibrary("legacy_stdio_definitions", .when(platforms: [.windows])),
                .linkedLibrary("kernel32", .when(platforms: [.windows])),
                .linkedLibrary("ntdll", .when(platforms: [.windows])),
                .linkedLibrary("userenv", .when(platforms: [.windows])),
                .linkedLibrary("ws2_32", .when(platforms: [.windows])),
                .linkedLibrary("dbghelp", .when(platforms: [.windows])),
                .linkedLibrary("crypt32", .when(platforms: [.windows])),
                .linkedLibrary("advapi32", .when(platforms: [.windows])),
                .linkedLibrary("secur32", .when(platforms: [.windows])),
                .linkedLibrary("ncrypt", .when(platforms: [.windows])),
            ]
        ),
        // Checks IR2's documents and notes in a new collection, without the UI.
        .executableTarget(name: "ircheck", dependencies: ircheckDependencies),
        // DeckCopy on copies of the collections, without the UI.
        .executableTarget(name: "deckcopy", dependencies: ["AnkiCore"]),
    ],
    cxxLanguageStandard: .cxx17
)

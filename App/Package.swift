// swift-tools-version: 6.2

import Foundation
import PackageDescription

// Pilcrow's own libankibridge.a, from bridge; scripts/build-core.sh builds it.
let bridgeLibDir = "\(Context.packageDirectory)/../bridge/target/release"

let app = Target.executableTarget(name: "Pilcrow", dependencies: ["AnkiCore"])
let core = Target.target(
    name: "AnkiCore",
    dependencies: ["AnkiBridgeC", .product(name: "SwiftProtobuf", package: "swift-protobuf")],
    linkerSettings: [
        .unsafeFlags(["-L", bridgeLibDir]),
        .linkedFramework("CoreFoundation"),
        .linkedFramework("Security"),
        .linkedFramework("SystemConfiguration"),
    ])
// Checks IR2's documents and notes in a new collection, without the UI.
let ircheck = Target.executableTarget(name: "ircheck", dependencies: ["AnkiCore"])

let package = Package(
    name: "Pilcrow",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Pilcrow", targets: ["Pilcrow"])],
    dependencies: [
        // Keep in step with the protoc-gen-swift that generates Sources/AnkiCore/Generated.
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.38.1"),
    ],
    targets: [
        app,
        .systemLibrary(name: "AnkiBridgeC", path: "Sources/AnkiBridgeC"),
        core,
        ircheck,
        // DeckCopy on copies of the collections, without the UI.
        .executableTarget(name: "deckcopy", dependencies: ["AnkiCore"]),
    ],
    cxxLanguageStandard: .cxx17
)

// MARK: - Linux and Windows

// Everything above is the Mac app's. Linux and Windows change it here: their app is PilcrowLinux (GTK 4 and
// WebKitGTK) or PilcrowWindows (Win32 and WebView2), made of the Mac app's files below its views, the interface
// code the two share (Sources/PilcrowDesktop) and their own. Where a Mac file uses what they don't have, they
// have a file or a module of its name instead (AnkiCoreLinux, AnkiCoreWindows, StandIns), so the Mac's files
// say nothing of them. See linux/README.md and windows/INSTALL.md.
#if os(Linux) || os(Windows)
let sharedFiles: Set = [
    "BrowserItems.swift", "BrowserList.swift", "BrowserModel.swift", "CollectionModel.swift", "ReviewModel.swift",
    "DocumentInfoDraft.swift", "DocumentImport.swift", "IRPage.swift", "IRPageScript.swift", "MenuItems.swift", "Text.swift",
]

/// The folders and files in one of Sources' folders, but for some: a target made of several folders names
/// what it leaves out of them.
func contents(_ folder: String = "", except kept: Set<String>) -> [String] {
    let names = try! FileManager.default.contentsOfDirectory(atPath: "\(Context.packageDirectory)/Sources/\(folder)")
    return names.sorted().filter { !kept.contains($0) }.map { folder.isEmpty ? $0 : "\(folder)/\($0)" }
}

/// The core's library, or another folder's, as a Linux cross build for ARM needs.
let coreLibrary = LinkerSetting.unsafeFlags(["-L", Context.environment["PILCROW_BRIDGE_DIR"] ?? bridgeLibDir])

/// Makes the app and AnkiCore of the Mac's files and the platform's own.
@MainActor func use(app name: String, core coreName: String) {
    app.name = name
    app.path = "Sources"
    app.sources = sharedFiles.sorted().map { "Pilcrow/\($0)" } + ["PilcrowDesktop", name]
    app.exclude = contents(except: ["Pilcrow", "PilcrowDesktop", name]) + contents("Pilcrow", except: sharedFiles)
    app.dependencies += ["SwiftUI", "WebKit"]
    core.path = "Sources"
    core.sources = ["AnkiCore", coreName]
    core.exclude = contents(except: ["AnkiCore", coreName]) + ["AnkiCore/IRPicture.swift"]
    core.dependencies.append("CryptoKit")
    ircheck.dependencies.append("SQLite3")
    package.products = [.executable(name: name, targets: [name])]
    package.dependencies.append(.package(url: "https://github.com/apple/swift-crypto.git", exact: "4.5.2"))
    package.targets += [
        .target(name: "SwiftUI", path: "Sources/StandIns/SwiftUI"),
        .target(name: "WebKit", path: "Sources/StandIns/WebKit"),
        .target(
            name: "CryptoKit", dependencies: [.product(name: "Crypto", package: "swift-crypto")],
            path: "Sources/StandIns/CryptoKit"),
    ]
}
#endif

#if os(Linux)
use(app: "PilcrowLinux", core: "AnkiCoreLinux")
package.targets += [
    .systemLibrary(name: "CGtk", path: "Sources/CGtk", pkgConfig: "gtk4 webkitgtk-6.0 libadwaita-1"),
    .systemLibrary(name: "CGdkPixbuf", path: "Sources/CGdkPixbuf", pkgConfig: "gdk-pixbuf-2.0"),
    .systemLibrary(name: "SQLite3", path: "Sources/SQLite3"),
]
app.dependencies += ["CGtk", "CGdkPixbuf"]
core.dependencies.append("CGdkPixbuf")
core.linkerSettings = [
    coreLibrary,
    // Anki's native-tls is OpenSSL on Linux (Security.framework on macOS).
    .linkedLibrary("ssl"), .linkedLibrary("crypto"),
]
#elseif os(Windows)
use(app: "PilcrowWindows", core: "AnkiCoreWindows")
// The WebView2 SDK, which scripts/build-app-windows.ps1 downloads. PILCROW_WEBVIEW2_DIR names another folder for it.
let webViewSDK = Context.environment["PILCROW_WEBVIEW2_DIR"] ?? "\(Context.packageDirectory)/../build/windows/webview2"
#if arch(arm64)
let webViewArch = "arm64"
#else
let webViewArch = "x64"
#endif
package.targets += [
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
]
app.dependencies.append("CPilcrowWebView")
app.linkerSettings = [
    .linkedLibrary("user32"), .linkedLibrary("gdi32"), .linkedLibrary("shell32"), .linkedLibrary("dwmapi"),
    .linkedLibrary("advapi32"), .linkedLibrary("ole32"),
    // Common Controls 6 (TaskDialogIndirect, themed controls), in the manifest embedded in the exe.
    .unsafeFlags(["-Xlinker", "/MANIFEST:EMBED", "-Xlinker",
                  "/MANIFESTDEPENDENCY:type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'"]),
]
core.dependencies.append("CWindowsImage")
core.linkerSettings = [
    coreLibrary,
    // The system libraries ankibridge.lib needs: what "cargo rustc -p ankibridge -- --print native-static-libs"
    // lists (the windows.*.lib files it names are inside ankibridge.lib), and crypt32, advapi32, secur32 and
    // ncrypt for Schannel, which is Anki's native-tls on Windows.
    .linkedLibrary("legacy_stdio_definitions"), .linkedLibrary("kernel32"), .linkedLibrary("ntdll"),
    .linkedLibrary("userenv"), .linkedLibrary("ws2_32"), .linkedLibrary("dbghelp"), .linkedLibrary("crypt32"),
    .linkedLibrary("advapi32"), .linkedLibrary("secur32"), .linkedLibrary("ncrypt"),
]
#endif

import AnkiCore
import Foundation
import WinSDK

@main
struct PilcrowWindows {
    @MainActor static func main() {
        SavedDefaults.load()
        MessageLoop.run { App.shared.start() }
    }
}

/// The application (the Mac app's PilcrowApp): the menu bar, its shortcuts and the windows. The browser
/// is the main window, open from launch; the study window opens to study. One process runs at a time for
/// a collection folder: a second launch hands the files named on its command line to the first
/// (WM_COPYDATA) and ends.
@MainActor
final class App {
    static let shared = App()
    /// The release this is a port of (scripts/build-app.sh's release).
    static let version = "0.6"
    let collection = CollectionModel()

    var activeWindow: NativeWindow? { NativeWindow.active }
    var hasActiveWindow: Bool { activeWindow != nil }

    /// File ▸ Close Window.
    func closeActiveWindow() {
        activeWindow?.close()
    }

    /// The menu bar of every window.
    func setMenuBar(_ model: MenuModel) {
        PlatformActions.setMenuBar(model)
    }

    private init() {}

    func start() {
        let files = Self.launchFiles
        switch SingleInstance.claim(forwarding: files) {
        case .first: break
        case .forwarded:
            MessageLoop.quit()
            return
        case .unavailable:
            _ = MessageBoxW(nil, "Pilcrow couldn’t open this collection. Close any other copy of Pilcrow using it and try again.".wide,
                            "Pilcrow".wide, UINT(MB_OK | MB_ICONERROR))
            MessageLoop.quit()
            return
        }
        SingleInstance.onFiles = { [weak self] in self?.receive($0) }
        Commands.install()
        DialogPresenter.start()
        DocumentWindowController.start()
        BrowserWindow.shared.present()
        let collection = collection
        Task {
            await collection.openAtLaunch()
            if !files.isEmpty, collection.deck != nil { await collection.importDocuments(files) }
        }
    }

    /// Documents named on the command line (`Pilcrow article.html notes.pdf`), imported once the collection
    /// is open, as File ▸ Import Document… would import them. Options (starting with -) are ignored.
    static let launchFiles: [URL] = CommandLine.arguments.dropFirst()
        .filter { !$0.hasPrefix("-") }
        .map { URL(filePath: $0, relativeTo: URL(filePath: FileManager.default.currentDirectoryPath)).absoluteURL }

    /// Files sent by another launch of the app: the browser comes to the front and imports them.
    private func receive(_ files: [URL]) {
        BrowserWindow.shared.present()
        guard !files.isEmpty else { return }
        let collection = collection
        Task {
            while collection.deck == nil, collection.error == nil { try? await Task.sleep(for: .milliseconds(100)) }
            if collection.deck != nil { await collection.importDocuments(files) }
        }
    }

    /// File ▸ Quit: the collection is closed, so SQLite writes everything back, and every window goes.
    func quit() {
        if collection.studying { collection.studying = false }
        collection.close()
        SavedDefaults.save()
        SingleInstance.release()
        MessageLoop.quit()
    }

    /// Help ▸ About Pilcrow.
    func showAbout() {
        let website = URL(string: "https://github.com/NihongoTopics/Pilcrow")!
        Alert.show(
            "Pilcrow \(Self.version)",
            "A document manager with SRS, on Anki’s core. Windows port.\n\(website.absoluteString)\nLicense: GNU Affero General Public License, version 3.",
            over: activeWindow,
            choices: [
                .init(id: "website", title: "Website") { OpenURLAction()(website) },
                .init(id: "ok", title: "OK", suggested: true),
            ])
    }
}

/// One process for a collection folder. The first creates a message-only window named for the folder
/// (PILCROW_DATA, else the default) and holds a mutex; a later launch finds the window and sends the
/// files it was given as WM_COPYDATA, then the caller ends.
@MainActor
enum SingleInstance {
    enum Claim { case first, forwarded, unavailable }

    static var onFiles: ([URL]) -> Void = { _ in }

    private static let magic: ULONG_PTR = 0x5043_4F50
    private static let className = "Pilcrow.Instance".wide
    private static var mutex: HANDLE?
    private static var window: HWND?

    private static var key: String {
        let folder = URL.applicationSupportDirectory.standardizedFileURL.resolvingSymlinksInPath().nativePath
        return "Pilcrow-" + String(folder.lowercased().unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1.value) }, radix: 16)
    }

    static func claim(forwarding files: [URL]) -> Claim {
        let name = key
        guard let lock = CreateMutexW(nil, false, name.wide) else { return .unavailable }
        let message = HWND(bitPattern: -3)
        let result = className.withUnsafeBufferPointer { cls in
            name.wide.withUnsafeBufferPointer { title -> Claim in
                for _ in 0..<100 {
                    switch WaitForSingleObject(lock, 0) {
                    case DWORD(WAIT_OBJECT_0), DWORD(0x80) /* WAIT_ABANDONED_0 */:
                        guard let receiver = createWindow(name) else {
                            ReleaseMutex(lock)
                            return .unavailable
                        }
                        mutex = lock
                        window = receiver
                        return .first
                    case DWORD(WAIT_TIMEOUT):
                        if let target = FindWindowExW(message, nil, cls.baseAddress, title.baseAddress),
                           forward(files, to: target) { return .forwarded }
                        Sleep(50)
                    default: return .unavailable
                    }
                }
                return .unavailable
            }
        }
        if result != .first { CloseHandle(lock) }
        return result
    }

    private static func forward(_ files: [URL], to target: HWND) -> Bool {
        var pid: DWORD = 0
        GetWindowThreadProcessId(target, &pid)
        if pid != 0 { _ = AllowSetForegroundWindow(pid) }
        var payload = Array(files.map(\.nativePath).joined(separator: "\n").utf16) + [0]
        return payload.withUnsafeMutableBytes { bytes in
            var data = COPYDATASTRUCT(dwData: magic, cbData: DWORD(bytes.count), lpData: bytes.baseAddress)
            var reply: DWORD_PTR = 0
            let sent = withUnsafeMutablePointer(to: &data) {
                SendMessageTimeoutW(target, UINT(WM_COPYDATA), 0, LPARAM(Int(bitPattern: $0)),
                                    UINT(SMTO_ABORTIFHUNG | SMTO_ERRORONEXIT), 250, &reply)
            }
            return sent != 0 && reply == 1
        }
    }

    static func release() {
        if let window { DestroyWindow(window) }
        window = nil
        if let mutex {
            ReleaseMutex(mutex)
            CloseHandle(mutex)
        }
        mutex = nil
    }

    private static func createWindow(_ name: String) -> HWND? {
        var cls = WNDCLASSW()
        cls.hInstance = GetModuleHandleW(nil)
        cls.lpfnWndProc = { hwnd, message, wParam, lParam in
            if message == UINT(WM_COPYDATA) {
                guard let data = UnsafePointer<COPYDATASTRUCT>(bitPattern: Int(lParam)),
                      data.pointee.dwData == SingleInstance.magic,
                      (2...65_536).contains(data.pointee.cbData), data.pointee.cbData.isMultiple(of: 2),
                      let bytes = data.pointee.lpData else { return 0 }
                let count = Int(data.pointee.cbData) / MemoryLayout<UInt16>.size
                let units = UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt16.self), count: count)
                guard units.last == 0 else { return 0 }
                let text = String(decoding: units.dropLast(), as: UTF16.self)
                let files = text.split(separator: "\n").map { URL(filePath: String($0)) }
                MainActor.assumeIsolated { SingleInstance.onFiles(files) }
                return 1
            }
            return DefWindowProcW(hwnd, message, wParam, lParam)
        }
        return className.withUnsafeBufferPointer { cn in
            cls.lpszClassName = cn.baseAddress
            guard RegisterClassW(&cls) != 0 else { return nil }
            return name.wide.withUnsafeBufferPointer { title in
                CreateWindowExW(0, cn.baseAddress, title.baseAddress, 0, 0, 0, 0, 0, HWND(bitPattern: -3), nil, GetModuleHandleW(nil), nil)
            }
        }
    }
}

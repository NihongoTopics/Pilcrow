import CPilcrowWebView
import Foundation
import WinSDK

@MainActor
final class WebView {
    let widget = Pane()
    var decideNavigation: ((URL, _ linkClicked: Bool) -> Bool)?
    var onHistoryChanged: (() -> Void)?
    private(set) var loaded = false

    private var handle: OpaquePointer?
    private var readiness: Result<Void, WindowsFailure>?
    private var readyWaiters: [Foundation.UUID: CheckedContinuation<Void, any Error>] = [:]
    private var loadWaiters: [Foundation.UUID: CheckedContinuation<Void, any Error>] = [:]
    private var loadError: (any Error)?
    private var navigationID: UInt64?
    private var currentURL: URL?
    private var documents: [String: Data] = [:]
    private var trustedDocument: String?
    private var handlers: [String: (String) -> Void] = [:]
    private var scriptsAllowed = true
    private var backURL: URL?
    private var forwardURL: URL?
    private var historyGeneration: UInt64 = 0
    private var documentGeneration: UInt64 = 0
    private var isolatedContext: (generation: UInt64, id: Int)?
    private var evaluations: Set<UInt> = []
    private var keyHandler: ((String) -> Void)?
    private var keyScript: UInt32?
    private var interceptedKeys: Set<String> = []
    private var searchScript: UInt32?
    private var themeScript: UInt32?
    private let permitsBridge: Bool
    private var altAlone = false

    private static var nextDocument: UInt64 = 0
    private static var nextEvaluation: UInt = 0
    private static var responses: [UInt: CheckedContinuation<Data, any Error>] = [:]
    private static let configured: Void = {
        let folder = URL.applicationSupportDirectory.appending(path: "Pilcrow/WebView2", directoryHint: .isDirectory)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { PageLog.error(error.localizedDescription) }
        PilcrowWebView_Configure(folder.nativePath,
            "--disable-background-timer-throttling --disable-renderer-backgrounding --disable-backgrounding-occluded-windows",
            MediaFiles.scheme)
    }()

    convenience init() { self.init(permitsBridge: true) }

    /// A shortcut goes to the menus' actions. The page runs in WebView2's own process, so its window
    /// never passes Alt+letter, F10 or a lone Alt to the menu bar the way DefWindowProc would: they are
    /// sent to the top-level window as SC_KEYMENU, which opens the menu bar as for a native control.
    private func key(_ key: UInt32, kind: Int32) -> Bool {
        let menuKey = UInt32(VK_MENU)
        if kind == PILCROW_KEY_UP || kind == PILCROW_SYSTEM_KEY_UP {
            defer { altAlone = false }
            guard key == menuKey, altAlone else { return false }
            return keyMenu(0)
        }
        altAlone = key == menuKey
        if key == menuKey { return false }
        let modifiers = PlatformActions.currentModifiers
        if PlatformActions.handleKey(virtualKey: key, modifiers: modifiers) { return true }
        guard kind == PILCROW_SYSTEM_KEY_DOWN else { return false }
        if key == UInt32(VK_F10), modifiers == 0 { return keyMenu(0) }
        guard modifiers == PlatformActions.alt else { return false }
        // Menu mnemonics match either case, so the unshifted character the key types is enough.
        let character = MapVirtualKeyW(key, UINT(MAPVK_VK_TO_CHAR)) & 0x7FFF_FFFF
        guard character != 0, character <= 0xFFFF else { return false }
        return keyMenu(WCHAR(character))
    }

    private func keyMenu(_ character: WCHAR) -> Bool { widget.window?.openMenuBar(character) ?? false }

    fileprivate init(permitsBridge: Bool) {
        self.permitsBridge = permitsBridge
        _ = Self.configured
        var callbacks = PilcrowWebViewCallbacks()
        callbacks.context = Unmanaged.passUnretained(self).toOpaque()
        callbacks.on_ready = { context, status in
            MainActor.assumeIsolated { WebView.owner(context).didCreate(status) }
        }
        callbacks.on_message = { context, json, source, mainFrame in
            MainActor.assumeIsolated {
                guard let json, let source else { return }
                WebView.owner(context).receive(String(cString: json), source: String(cString: source), mainFrame: mainFrame != 0)
            }
        }
        callbacks.on_navigation_starting = { context, uri, id, mainFrame, clicked, own in
            MainActor.assumeIsolated {
                guard let uri, let url = URL(string: String(cString: uri)) else { return 0 }
                return WebView.owner(context).didStart(url, id: id, mainFrame: mainFrame != 0,
                                                     clicked: clicked != 0, own: own != 0) ? 1 : 0
            }
        }
        callbacks.on_navigation_completed = { context, id, success, status in
            MainActor.assumeIsolated { WebView.owner(context).didLoad(id: id, success: success != 0, status: status) }
        }
        callbacks.on_resource = { context, uri, responder in
            MainActor.assumeIsolated {
                guard let uri, let responder, let url = URL(string: String(cString: uri)) else { return }
                WebView.owner(context).serve(url, responder: responder)
            }
        }
        callbacks.on_history_changed = { context in
            MainActor.assumeIsolated { WebView.owner(context).refreshHistory() }
        }
        callbacks.on_key = { context, key, kind, _ in
            MainActor.assumeIsolated { WebView.owner(context).key(key, kind: kind) ? 1 : 0 }
        }
        callbacks.on_focus = { context in
            MainActor.assumeIsolated {
                let web = WebView.owner(context)
                web.widget.window?.rememberFocus(web.widget.handle)
            }
        }
        callbacks.on_console = { _, json in
            if let json { PageLog.error(String(cString: json)) }
        }
        callbacks.on_protocol_event = { context, method, json in
            MainActor.assumeIsolated {
                guard let method, let json, String(cString: method) == "Fetch.requestPaused" else { return }
                WebView.owner(context).continueDocumentResponse(String(cString: json))
            }
        }
        handle = PilcrowWebView_Create(widget.handle, &callbacks)
        if handle == nil { didCreate(Int32(bitPattern: 0x80004005)) }
        widget.onResize = { [weak self] in if let handle = self?.handle { PilcrowWebView_Resize(handle) } }
        widget.onVisibilityChanged = { [weak self] visible in
            if let handle = self?.handle { PilcrowWebView_SetVisible(handle, visible ? 1 : 0) }
        }
        widget.onFocus = { [weak self] in self?.focus() }
        widget.onTypeToSearchChanged = { [weak self] enabled in self?.setTypeToSearch(enabled) }
        if permitsBridge {
            addUserScript("""
                document.addEventListener('keydown', event => {
                  if (!window.__pilcrowSearchAvailable || !event.isTrusted || event.defaultPrevented ||
                      event.isComposing || event.key === 'Dead' || [...event.key].length !== 1 ||
                      event.ctrlKey || event.altKey || event.metaKey || event.key.charCodeAt(0) < 32) return;
                  const target = event.composedPath().find(node => node instanceof Element);
                  if (target?.closest('input,textarea,select,[contenteditable]:not([contenteditable="false"]),[role="textbox"]') || target?.isContentEditable) return;
                  event.preventDefault();
                  chrome.webview.postMessage({ pilcrow: 1, name: '__pilcrowSearch', value: event.key });
                }, true);
                """)
        }
        observe { [weak self] in self?.applyTheme() }
    }

    isolated deinit {
        if let handle { PilcrowWebView_Destroy(handle) }
        let error = CancellationError()
        for waiter in readyWaiters.values { waiter.resume(throwing: error) }
        for waiter in loadWaiters.values { waiter.resume(throwing: error) }
        for id in evaluations { Self.responses.removeValue(forKey: id)?.resume(throwing: error) }
    }

    func addMessageHandler(_ name: String, _ handler: @escaping (String) -> Void) {
        handlers[name] = handler
        guard permitsBridge else { return }
        addUserScript("""
            (() => {
              const handlers = (window.webkit ??= {}).messageHandlers ??= Object.create(null);
              const name = \(Self.literal(name));
              Object.defineProperty(handlers, name, { configurable: true, value: {
                postMessage: value => chrome.webview.postMessage({ pilcrow: 1, name, value })
              }});
            })();
            """)
    }

    func addUserScript(_ source: String, allFrames: Bool = false, atEnd: Bool = false) {
        guard let handle else { return }
        PilcrowWebView_AddUserScript(handle, source, allFrames ? 1 : 0, atEnd ? 1 : 0)
    }

    func load(html: String, baseURL: URL?) {
        Self.nextDocument += 1
        let fallback = URL(string: "\(MediaFiles.scheme)://app/page-\(Self.nextDocument).html")!
        let url: URL
        if let baseURL, ["http", "https", MediaFiles.scheme].contains(baseURL.scheme?.lowercased() ?? "") {
            url = Self.withoutFragment(baseURL)
        } else {
            url = fallback
        }
        var source = html
        if let baseURL, url != Self.withoutFragment(baseURL) {
            let base = baseURL.absoluteString.replacing("&", with: "&amp;").replacing("\"", with: "&quot;").replacing("<", with: "&lt;")
            source = "<base href=\"\(base)\">" + source
        }
        let key = Self.documentKey(url)
        documents[key] = Data(source.utf8)
        trustedDocument = permitsBridge ? key : nil
        beginLoad()
        currentURL = url
        if let handle { PilcrowWebView_Navigate(handle, url.absoluteString) }
    }

    func load(url: URL) {
        trustedDocument = nil
        beginLoad()
        currentURL = url
        if let handle { PilcrowWebView_Navigate(handle, url.absoluteString) }
    }

    func reload() {
        beginLoad()
        if let handle { PilcrowWebView_Reload(handle) }
    }

    func focus() {
        guard let handle else { return }
        widget.window?.focusChosen()
        PilcrowWebView_Focus(handle)
    }
    func historyURL(back: Bool) -> URL? { back ? backURL : forwardURL }
    func goHistory(back: Bool) { if let handle { PilcrowWebView_GoHistory(handle, back ? 1 : 0) } }

    func allowsPageScripts(_ allows: Bool) {
        scriptsAllowed = allows
        if let handle { PilcrowWebView_SetPageScripts(handle, allows ? 1 : 0) }
    }

    func waitForLoad() async throws {
        try await waitForReady()
        if loaded { return }
        if let loadError { throw loadError }
        let id = Foundation.UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in loadWaiters[id] = waiter }
        } onCancel: {
            Task { @MainActor [weak self] in self?.loadWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        }
    }

    func run(_ script: String) {
        if let handle { PilcrowWebView_ExecuteScript(handle, script, 0) }
    }

    func call(_ body: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await call(body, arguments, isolated: false)
    }

    fileprivate func call(_ body: String, _ arguments: [String: Any], isolated: Bool) async throws -> Any? {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self)
        let bindings = arguments.isEmpty ? "" : "const {\(arguments.keys.joined(separator: ","))} = JSON.parse(\(Self.literal(json)));\n"
        var parameters: [String: Any] = ["expression": "(async () => {\n\(bindings)\(body)\n})()", "awaitPromise": true, "returnByValue": true]
        if isolated { parameters["contextId"] = try await contextID() }
        let data = try await devTools("Runtime.evaluate", parameters)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WindowsFailure(message: "WebView2 returned an invalid script result.")
        }
        if let exception = object["exceptionDetails"] as? [String: Any] {
            let remote = exception["exception"] as? [String: Any]
            throw WindowsFailure(message: remote?["description"] as? String ?? exception["text"] as? String ?? "The page script failed.")
        }
        let result = object["result"] as? [String: Any]
        guard let value = result?["value"], !(value is NSNull) else { return nil }
        return value
    }

    func interceptKeys(_ keys: Set<String>, _ handler: @escaping (String) -> Void) {
        keyHandler = handler
        interceptedKeys = keys
        if let handle, let keyScript { PilcrowWebView_RemoveInitScript(handle, keyScript) }
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: keys.sorted()), as: UTF8.self)
        let source = """
            (() => {
              if (window.__pilcrowKeyListener) document.removeEventListener('keydown', window.__pilcrowKeyListener, true);
              const keys = new Set(\(json));
              window.__pilcrowKeyListener = event => {
                if (!event.isTrusted || event.isComposing || event.ctrlKey || event.altKey || event.metaKey || event.shiftKey || event.repeat || !keys.has(event.key)) return;
                const target = event.composedPath().find(node => node instanceof Element);
                if (target?.closest('input,textarea,select,[contenteditable]:not([contenteditable="false"]),[role="textbox"]') || target?.isContentEditable) return;
                event.preventDefault(); event.stopImmediatePropagation();
                chrome.webview.postMessage({ pilcrow: 1, name: '__pilcrowKey', value: event.key });
              };
              document.addEventListener('keydown', window.__pilcrowKeyListener, true);
            })();
            """
        if let handle {
            keyScript = PilcrowWebView_AddInitScript(handle, "(() => {\nif (window !== window.top) return;\n\(source)\n})();")
            PilcrowWebView_ExecuteScript(handle, source, 0)
        }
    }

    private func receive(_ json: String, source: String, mainFrame: Bool) {
        guard permitsBridge, mainFrame, let url = URL(string: source), let currentURL,
              Self.documentKey(url) == trustedDocument,
              Self.documentKey(url) == Self.documentKey(currentURL),
              let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              object["pilcrow"] as? Int == 1, let name = object["name"] as? String,
              let value = object["value"] else { return }
        if name == "__pilcrowSearch" {
            if let text = value as? String { widget.window?.typeToSearch(text) }
            return
        }
        if name == "__pilcrowKey" {
            if let key = value as? String, interceptedKeys.contains(key) { keyHandler?(key) }
            return
        }
        guard let handler = handlers[name] else { return }
        if let string = value as? String { handler(string) }
        else if let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]) {
            handler(String(decoding: data, as: UTF8.self))
        }
    }

    private func serve(_ url: URL, responder: OpaquePointer) {
        let csp = scriptsAllowed ? "" : "Content-Security-Policy: script-src 'none'\r\n"
        if let data = documents[Self.documentKey(url)] {
            let headers = "Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n" + csp
            data.withUnsafeBytes { bytes in
                PilcrowWebView_RespondData(responder, 200, "OK", headers, bytes.baseAddress, UInt64(bytes.count))
            }
            return
        }
        guard url.scheme?.lowercased() == MediaFiles.scheme, url.host()?.lowercased() == "media",
              let file = MediaFiles.file(for: url, in: CollectionModel.media.url) else { return }
        let headers = "Content-Type: \(MediaFiles.mimeType(file))\r\nAccess-Control-Allow-Origin: *\r\n" + csp
        _ = PilcrowWebView_RespondFile(responder, 200, "OK", headers, file.nativePath)
    }

    private func continueDocumentResponse(_ json: String) {
        guard let handle,
              let event = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let id = event["requestId"] as? String else { return }
        var parameters: [String: Any] = ["requestId": id]
        let method: String
        if let status = event["responseStatusCode"] as? Int {
            method = "Fetch.continueResponse"
            parameters["responseCode"] = status
            if let phrase = event["responseStatusText"] as? String, !phrase.isEmpty { parameters["responsePhrase"] = phrase }
            var headers = event["responseHeaders"] as? [[String: String]] ?? []
            if !scriptsAllowed { headers.append(["name": "Content-Security-Policy", "value": "script-src 'none'"]) }
            parameters["responseHeaders"] = headers
        } else {
            method = "Fetch.continueRequest"
        }
        guard let data = try? JSONSerialization.data(withJSONObject: parameters) else { return }
        PilcrowWebView_Call(handle, method, String(decoding: data, as: UTF8.self), { _, hr, _ in
            if hr < 0 { PageLog.error("Could not apply the page's script policy (\(hr)).") }
        }, nil)
    }

    private func didCreate(_ status: Int32) {
        let result: Result<Void, WindowsFailure> = status >= 0 ? .success(()) : .failure(
            WindowsFailure(message: "Could not start Microsoft Edge WebView2 (\(status)). Install or repair the Evergreen WebView2 Runtime."))
        readiness = result
        let waiters = readyWaiters.values
        readyWaiters = [:]
        for waiter in waiters { waiter.resume(with: result.mapError { $0 as any Error }) }
        if case .failure(let error) = result { finishLoad(.failure(error)) }
    }

    private func didStart(_ url: URL, id: UInt64, mainFrame: Bool, clicked: Bool, own: Bool) -> Bool {
        guard own || (decideNavigation?(url, clicked) ?? true) else { return false }
        if mainFrame {
            navigationID = id
            currentURL = url
            loaded = false
            loadError = nil
            documentGeneration &+= 1
            isolatedContext = nil
            if Self.documentKey(url) != trustedDocument { trustedDocument = nil }
        }
        return true
    }

    private func didLoad(id: UInt64, success: Bool, status: Int32) {
        guard id == navigationID || id == 0 else { return }
        navigationID = nil
        if success {
            loaded = true
            refreshHistory()
            // Chromium keeps the focus on its own window across a navigation, not in the new page; a view
            // that has the window's focus gives it to the page, for its keys (Space and 1–5 on a card).
            if let pane = widget.handle, let focused = GetFocus(), IsChild(pane, focused) { focus() }
            finishLoad(.success(()))
        } else {
            finishLoad(.failure(WindowsFailure(message: "Could not load the page (\(status)).")))
        }
    }

    private func beginLoad() {
        if !loadWaiters.isEmpty { finishLoad(.failure(CancellationError())) }
        loaded = false
        loadError = nil
        navigationID = nil
        isolatedContext = nil
    }

    private func finishLoad(_ result: Result<Void, any Error>) {
        if case .failure(let error) = result { loadError = error }
        let waiters = loadWaiters.values
        loadWaiters = [:]
        for waiter in waiters { waiter.resume(with: result) }
    }

    private func waitForReady() async throws {
        if let readiness { return try readiness.get() }
        guard handle != nil else { throw CancellationError() }
        let id = Foundation.UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in readyWaiters[id] = waiter }
        } onCancel: {
            Task { @MainActor [weak self] in self?.readyWaiters.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        }
    }

    private func devTools(_ method: String, _ parameters: [String: Any] = [:]) async throws -> Data {
        try await waitForReady()
        try Task.checkCancellation()
        let json = String(decoding: try JSONSerialization.data(withJSONObject: parameters), as: UTF8.self)
        Self.nextEvaluation &+= 1
        let id = Self.nextEvaluation
        evaluations.insert(id)
        defer { evaluations.remove(id) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Self.responses[id] = continuation
                PilcrowWebView_Call(handle, method, json, { context, status, json in
                    let id = UInt(bitPattern: context)
                    MainActor.assumeIsolated {
                        guard let continuation = WebView.responses.removeValue(forKey: id) else { return }
                        if status >= 0, let json { continuation.resume(returning: Data(String(cString: json).utf8)) }
                        else { continuation.resume(throwing: WindowsFailure(message: "Could not run a page command (\(status)).")) }
                    }
                }, UnsafeMutableRawPointer(bitPattern: id))
            }
        } onCancel: {
            Task { @MainActor in Self.responses.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        }
    }

    private func contextID() async throws -> Int {
        if let isolatedContext, isolatedContext.generation == documentGeneration { return isolatedContext.id }
        let generation = documentGeneration
        struct Frame: Decodable { let id: String }
        struct Tree: Decodable { let frame: Frame }
        struct FrameTree: Decodable { let frameTree: Tree }
        struct World: Decodable { let executionContextId: Int }
        let tree = try JSONDecoder().decode(FrameTree.self, from: try await devTools("Page.getFrameTree"))
        let world = try await devTools("Page.createIsolatedWorld", ["frameId": tree.frameTree.frame.id, "worldName": "Pilcrow Import"])
        guard generation == documentGeneration else { throw CancellationError() }
        let context = try JSONDecoder().decode(World.self, from: world).executionContextId
        isolatedContext = (generation, context)
        return context
    }

    private func refreshHistory() {
        historyGeneration &+= 1
        let generation = historyGeneration
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                struct Entry: Decodable { let url: String }
                struct History: Decodable { let currentIndex: Int; let entries: [Entry] }
                let history = try JSONDecoder().decode(History.self, from: try await devTools("Page.getNavigationHistory"))
                guard generation == historyGeneration else { return }
                let index = history.currentIndex
                let back = index > 0 ? URL(string: history.entries[index - 1].url) : nil
                let forward = index + 1 < history.entries.count ? URL(string: history.entries[index + 1].url) : nil
                if back != backURL || forward != forwardURL {
                    backURL = back
                    forwardURL = forward
                    onHistoryChanged?()
                }
            } catch is CancellationError {} catch { PageLog.error(error.localizedDescription) }
        }
    }

    private func setTypeToSearch(_ enabled: Bool) {
        guard permitsBridge, let handle else { return }
        let source = "window.__pilcrowSearchAvailable = \(enabled ? "true" : "false");"
        if let searchScript { PilcrowWebView_RemoveInitScript(handle, searchScript) }
        searchScript = PilcrowWebView_AddInitScript(handle, source)
        PilcrowWebView_ExecuteScript(handle, source, 0)
    }

    private func applyTheme() {
        let accent = Theme.accent
        let dark = Theme.dark
        let source = """
            (() => {
              const apply = () => {
                document.documentElement.style.setProperty('--pl-accent', \(Self.literal(accent)));
                document.documentElement.style.setProperty('--pl-accent-fg', '#ffffff');
              };
              if (document.documentElement) apply();
              else document.addEventListener('DOMContentLoaded', apply, { once: true });
            })();
            """
        if let handle {
            if let themeScript { PilcrowWebView_RemoveInitScript(handle, themeScript) }
            themeScript = PilcrowWebView_AddInitScript(handle, source)
            PilcrowWebView_ExecuteScript(handle, source, 1)
            PilcrowWebView_SetBackground(handle, dark ? 0xFF151515 : 0xFFFFFFFF)
        }
    }

    private static func literal(_ string: String) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: string, options: [.fragmentsAllowed]), as: UTF8.self)
    }

    private static func withoutFragment(_ url: URL) -> URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)!
        parts.fragment = nil
        if parts.path.isEmpty, parts.host != nil { parts.path = "/" }
        return parts.url!
    }

    private static func documentKey(_ url: URL) -> String { withoutFragment(url).absoluteString }
    private static func owner(_ context: UnsafeMutableRawPointer?) -> WebView {
        Unmanaged<WebView>.fromOpaque(context!).takeUnretainedValue()
    }
}

@MainActor
final class WebPage {
    enum ContentWorld { case page, defaultClient }
    let web = WebView(permitsBridge: false)
    private var startup: Task<Void, any Error>?

    init() {
        web.widget.isHidden = true
        web.addUserScript("""
            window.requestAnimationFrame = callback => setTimeout(() => callback(performance.now()), 16);
            window.cancelAnimationFrame = clearTimeout;
            """)
        web.load(html: "<!doctype html><meta charset=utf-8>", baseURL: nil)
        let web = web
        startup = Task { try await web.waitForLoad() }
    }

    func load(html: String, baseURL: URL) -> AsyncThrowingStream<Void, any Error> {
        AsyncThrowingStream { stream in
            let task = Task { @MainActor in
                do {
                    try await startup?.value
                    web.load(html: html, baseURL: baseURL)
                    try await web.waitForLoad()
                    stream.finish()
                } catch { stream.finish(throwing: error) }
            }
            stream.onTermination = { _ in task.cancel() }
        }
    }

    func callJavaScript(_ body: String, arguments: [String: Any] = [:], contentWorld: ContentWorld = .page) async throws -> Any? {
        try await startup?.value
        return try await web.call(body, arguments, isolated: contentWorld == .defaultClient)
    }
}

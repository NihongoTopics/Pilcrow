import AnkiCore
import CGtk
import Foundation

/// A WebKitGTK web view, with Pilcrow's message handlers, its ankimedia scheme and scripts that
/// return values, as WebKit's WebPage gives them to the Mac app.
@MainActor
final class WebView {
    let widget: UnsafeMutablePointer<GtkWidget>
    var view: UnsafeMutablePointer<WebKitWebView> { pl_webview(widget) }
    /// A link or a script that would take the page elsewhere, once it has loaded: true to let it.
    var decideNavigation: ((URL, _ linkClicked: Bool) -> Bool)?
    private(set) var loaded = false
    private var loadWaiters: [CheckedContinuation<Void, Error>] = []

    init() {
        WebView.registerSchemes()
        widget = webkit_web_view_new()
        g_object_ref_sink(widget)
        let settings = webkit_web_view_get_settings(view)
        webkit_settings_set_enable_developer_extras(settings, ProcessInfo.processInfo.environment["PILCROW_INSPECTOR"] != nil ? 1 : 0)
        webkit_settings_set_javascript_can_access_clipboard(settings, 1)
        webkit_settings_set_enable_back_forward_navigation_gestures(settings, 0)
        webkit_settings_set_enable_write_console_messages_to_stdout(settings, ProcessInfo.processInfo.environment["PILCROW_DEBUG"] != nil ? 1 : 0)
        Theme.attach(view)
        onSignalUInt(widget, "load-changed") { [weak self] event in
            // WEBKIT_LOAD_FINISHED is 3.
            guard event == 3, let self else { return }
            self.loaded = true
            let waiters = self.loadWaiters
            self.loadWaiters = []
            for waiter in waiters { waiter.resume() }
        }
        onSignalPointerInt(widget, "decide-policy") { [weak self] decision, type in
            self?.decide(decision, type) ?? false
        }
    }

    isolated deinit {
        Theme.detach(view)
        g_object_unref(widget)
    }

    /// Handles messages the page posts to window.webkit.messageHandlers.<name>, as JSON or a string.
    func addMessageHandler(_ name: String, _ handler: @escaping (String) -> Void) {
        let manager = webkit_web_view_get_user_content_manager(view)
        webkit_user_content_manager_register_script_message_handler(manager, name, nil)
        onSignal(UnsafeMutableRawPointer(manager), "script-message-received::\(name)") { value in
            let value = OpaquePointer(value)
            let text: String?
            if jsc_value_is_string(value) != 0 {
                text = String(gOwned: jsc_value_to_string(value))
            } else {
                text = String(gOwned: jsc_value_to_json(value, 0))
            }
            if let text { handler(text) }
        }
    }

    /// Adds a script that runs in every page loaded, at its start or end, in its top frame or in every frame.
    func addUserScript(_ source: String, allFrames: Bool = false, atEnd: Bool = false) {
        let manager = webkit_web_view_get_user_content_manager(view)
        let script = webkit_user_script_new(
            source, allFrames ? WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES : WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
            atEnd ? WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_END : WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, nil, nil)
        webkit_user_content_manager_add_script(manager, script)
        webkit_user_script_unref(script)
    }

    func addStyleSheet(_ css: String) {
        let manager = webkit_web_view_get_user_content_manager(view)
        let sheet = webkit_user_style_sheet_new(
            css, WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES, WEBKIT_USER_STYLE_LEVEL_USER, nil, nil)
        webkit_user_content_manager_add_style_sheet(manager, sheet)
        webkit_user_style_sheet_unref(sheet)
    }

    func load(html: String, baseURL: URL?) {
        loaded = false
        webkit_web_view_load_html(view, html, baseURL?.absoluteString)
    }

    func load(url: URL) {
        loaded = false
        webkit_web_view_load_uri(view, url.absoluteString)
    }

    /// Loads the page again from its source, not the cache.
    func reload() {
        loaded = false
        webkit_web_view_reload_bypass_cache(view)
    }

    /// The keyboard to the page.
    func focus() { gtk_widget_grab_focus(widget) }

    /// The address of the place before (or after) this one in the view's history, if there is one.
    func historyURL(back: Bool) -> URL? {
        guard let list = webkit_web_view_get_back_forward_list(view) else { return nil }
        let item = back ? webkit_back_forward_list_get_back_item(list) : webkit_back_forward_list_get_forward_item(list)
        guard let item, let uri = webkit_back_forward_list_item_get_uri(item) else { return nil }
        return URL(string: String(cString: uri))
    }

    func goHistory(back: Bool) {
        if back { webkit_web_view_go_back(view) } else { webkit_web_view_go_forward(view) }
    }

    /// Lets the pages loaded run their own scripts, or not (Pilcrow's own user scripts always run).
    func allowsPageScripts(_ allows: Bool) {
        webkit_settings_set_enable_javascript_markup(webkit_web_view_get_settings(view), allows ? 1 : 0)
    }

    /// Waits for the page being loaded to finish.
    func waitForLoad() async throws {
        if loaded { return }
        try await withCheckedThrowingContinuation { loadWaiters.append($0) }
    }

    /// Runs a script for its effect.
    func run(_ script: String) {
        webkit_web_view_evaluate_javascript(view, script, -1, nil, nil, nil, nil, nil)
    }

    /// Runs `body` as the body of an async function, with `arguments` as its variables (anything
    /// JSONSerialization takes, and NSNull), and returns its result as Foundation values.
    func call(_ body: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        var prefix = ""
        if !arguments.isEmpty {
            let json = try JSONSerialization.data(withJSONObject: arguments, options: [.fragmentsAllowed])
            prefix = "const {\(arguments.keys.joined(separator: ", "))} = JSON.parse(__pilcrowArguments);\n"
            return try await callFunction(prefix + body, argumentsJSON: String(decoding: json, as: UTF8.self))
        }
        return try await callFunction(body, argumentsJSON: nil)
    }

    private func callFunction(_ body: String, argumentsJSON: String?) async throws -> Any? {
        try await callFunctionResult(body, argumentsJSON: argumentsJSON).value
    }

    /// A script's result, which only Foundation's plain values make: safe to pass between tasks.
    struct JSResult: @unchecked Sendable { let value: Any? }

    private func callFunctionResult(_ body: String, argumentsJSON: String?) async throws -> JSResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSResult, Error>) in
            let arguments = argumentsJSON.flatMap { pl_one_string_dict("__pilcrowArguments", $0) }
            let (callback, data) = asyncCallback { source, result in
                var error: UnsafeMutablePointer<GError>?
                let value = webkit_web_view_call_async_javascript_function_finish(pl_webview(source), result, &error)
                guard let value else {
                    continuation.resume(throwing: GLibError(message: errorMessage(error)))
                    return
                }
                defer { g_object_unref(UnsafeMutableRawPointer(value)) }
                continuation.resume(returning: JSResult(value: WebView.foundationValue(value)))
            }
            webkit_web_view_call_async_javascript_function(view, body, -1, arguments, nil, nil, nil, callback, data)
        }
    }

    /// A JavaScript value as Foundation's: strings, numbers, booleans, arrays and dictionaries; nil for null and undefined.
    nonisolated static func foundationValue(_ value: OpaquePointer) -> Any? {
        if jsc_value_is_undefined(value) != 0 || jsc_value_is_null(value) != 0 { return nil }
        if jsc_value_is_string(value) != 0 { return String(gOwned: jsc_value_to_string(value)) }
        if jsc_value_is_boolean(value) != 0 { return jsc_value_to_boolean(value) != 0 }
        guard let json = String(gOwned: jsc_value_to_json(value, 0)) else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])
    }

    private func decide(_ decision: Pointer?, _ type: UInt32) -> Bool {
        // WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION 0, NEW_WINDOW_ACTION 1, RESPONSE 2.
        guard type == 0 || type == 1, let decision, let decideNavigation else { return false }
        let navigation = pl_navdecision(decision)
        guard let action = webkit_navigation_policy_decision_get_navigation_action(navigation),
            let request = webkit_navigation_action_get_request(action),
            let uri = webkit_uri_request_get_uri(request), let url = URL(string: String(cString: uri))
        else { return false }
        let linkClicked = webkit_navigation_action_get_navigation_type(action) == WEBKIT_NAVIGATION_TYPE_LINK_CLICKED
        // A new window is never opened in the app; a navigation that isn't a click (a frame loading) goes ahead
        // unless the page decides otherwise.
        if type == 1 || !decideNavigation(url, linkClicked) {
            webkit_policy_decision_ignore(pl_decision(decision))
            return true
        }
        return false
    }

    // MARK: - Schemes

    private static var registered = false

    /// ankimedia://media/<file> serves the collection's media folder, the card pages' base URL.
    private static func registerSchemes() {
        guard !registered else { return }
        registered = true
        let context = webkit_web_context_get_default()
        webkit_web_context_register_uri_scheme(context, MediaFiles.scheme, { request, _ in
            guard let request, let uri = webkit_uri_scheme_request_get_uri(request) else { return }
            let url = URL(string: String(cString: uri))
            let folder = MainActor.assumeIsolated { CollectionModel.media.url }
            guard let url, let file = MediaFiles.file(for: url, in: folder), let data = try? Data(contentsOf: file) else {
                let error = g_error_new_literal(g_io_error_quark(), Int32(G_IO_ERROR_NOT_FOUND.rawValue), "Not found")
                webkit_uri_scheme_request_finish_error(request, error)
                g_error_free(error)
                return
            }
            WebView.finish(request, data, MediaFiles.mimeType(file))
        }, nil, nil)
        let security = webkit_web_context_get_security_manager(context)
        webkit_security_manager_register_uri_scheme_as_secure(security, MediaFiles.scheme)
        webkit_security_manager_register_uri_scheme_as_cors_enabled(security, MediaFiles.scheme)
    }

    nonisolated static func finish(_ request: OpaquePointer, _ data: Data, _ mime: String) {
        let bytes = data.withUnsafeBytes { g_bytes_new($0.baseAddress, gsize($0.count)) }
        let stream = g_memory_input_stream_new_from_bytes(bytes)
        let response = webkit_uri_scheme_response_new(stream, gint64(data.count))
        webkit_uri_scheme_response_set_content_type(response, mime)
        webkit_uri_scheme_request_finish_with_response(request, response)
        g_object_unref(UnsafeMutableRawPointer(response))
        g_object_unref(stream)
        g_bytes_unref(bytes)
    }
}

/// WebKit's WebPage as the shared files use it (IRPage.rebase and paragraphs, DocumentImport): a page
/// with no window that loads HTML and runs scripts, on a WebKitGTK view that is never shown.
@MainActor
final class WebPage {
    enum ContentWorld { case page, defaultClient }

    let web = WebView()

    init() {
        // No page loaded runs scripts in about:blank, as WebPage() does.
    }

    /// Loads HTML; iterating the result waits for the load to finish.
    ///
    /// Only DocumentImport loads HTML in a WebPage, and on the Mac it loads a page whose HTML has no
    /// article in a page whose frames a timer stands in for (DocumentImport.pageWithFrames), as WebKit
    /// draws no frames for a page with no view and the article an X page draws at its next frame would
    /// never show. That page is made only where WebKit's WebPage is, so here the same test picks it:
    /// when Readability finds no article in the HTML, the same timer is put in before the page loads.
    /// WebKitGTK draws no frames for this view either, as it is never shown.
    func load(html: String, baseURL: URL) -> AsyncThrowingStream<Void, Error> {
        let web = web
        return AsyncThrowingStream { continuation in
            Task { @MainActor in
                do {
                    let url = baseURL.scheme == "http" || baseURL.scheme == "https" ? baseURL.absoluteString : ""
                    if try await web.call(
                        BundledScript.readability + BundledScript.importer + "\nreturn !!irReadArticle(source, url).error;",
                        ["source": html, "url": url]) as? Bool == true {
                        web.addUserScript(WebPage.frames)
                    }
                    web.load(html: html, baseURL: baseURL)
                    try await web.waitForLoad()
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    /// DocumentImport.pageWithFrames's stand-in for the frames.
    private static let frames = """
        window.requestAnimationFrame = (callback) => setTimeout(() => callback(performance.now()), 16);
        window.cancelAnimationFrame = clearTimeout;
        """

    func callJavaScript(_ body: String, arguments: [String: Any] = [:], contentWorld: ContentWorld = .page) async throws -> Any? {
        try await web.call(body, arguments)
    }
}

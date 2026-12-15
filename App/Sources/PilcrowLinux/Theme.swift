import CGtk
import Foundation

/// The system's style, as libadwaita's style manager has it: the accent color, given to Pilcrow's
/// web pages (the browser's lists, Tiers' chart, statistics) as the CSS variables --pl-accent and
/// --pl-accent-fg, so that what they select or highlight takes the accent the GTK widgets around
/// them take (the one picked in the desktop's settings, where the desktop and libadwaita have one).
@MainActor
enum Theme {
    /// The style sheet every web view has now; replaced in each when the accent changes.
    private static var sheet: OpaquePointer?
    private static var managers: [OpaquePointer] = []
    private static var started = false

    /// Gives a web view's pages the current accent, now and whenever it changes.
    static func attach(_ view: UnsafeMutablePointer<WebKitWebView>) {
        start()
        guard let manager = webkit_web_view_get_user_content_manager(view) else { return }
        g_object_ref(UnsafeMutableRawPointer(manager))
        managers.append(manager)
        if let sheet { webkit_user_content_manager_add_style_sheet(manager, sheet) }
    }

    /// Stops following a web view that is going away.
    static func detach(_ view: UnsafeMutablePointer<WebKitWebView>) {
        guard let manager = webkit_web_view_get_user_content_manager(view),
            let index = managers.firstIndex(of: manager) else { return }
        managers.remove(at: index)
        g_object_unref(UnsafeMutableRawPointer(manager))
    }

    private static func start() {
        guard !started else { return }
        started = true
        sheet = makeSheet()
        let styleManager = adw_style_manager_get_default()
        onSignal(styleManager, "notify::accent-color") { _ in Theme.changed() }
        onSignal(styleManager, "notify::dark") { _ in Theme.changed() }
    }

    private static func changed() {
        let new = makeSheet()
        for manager in managers {
            if let sheet { webkit_user_content_manager_remove_style_sheet(manager, sheet) }
            webkit_user_content_manager_add_style_sheet(manager, new)
        }
        if let sheet { webkit_user_style_sheet_unref(sheet) }
        sheet = new
    }

    private static func makeSheet() -> OpaquePointer {
        let css = ":root { --pl-accent: \(accent); --pl-accent-fg: #ffffff; }"
        return webkit_user_style_sheet_new(css, WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES, WEBKIT_USER_STYLE_LEVEL_USER, nil, nil)
    }

    /// The accent's background color as CSS: libadwaita's accent_bg_color, read from a label that
    /// is never shown, styled with it. Read from the style sheet because
    /// adw_style_manager_get_accent_color_rgba is only in libadwaita 1.6 and later (Ubuntu 24.04
    /// has 1.5), and because Ubuntu's libadwaita sets accent_bg_color from style sheets of its own.
    static var accent: String {
        var rgba = GdkRGBA()
        gtk_widget_get_color(probe, &rgba)
        func byte(_ value: Float) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return "rgb(\(byte(rgba.red)), \(byte(rgba.green)), \(byte(rgba.blue)))"
    }

    private static let probe: Widget = {
        let provider = gtk_css_provider_new()!
        gtk_css_provider_load_from_string(provider, ".pilcrow-accent-probe { color: @accent_bg_color; }")
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), pl_styleprovider(provider), UInt32(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION))
        let label = gtk_label_new(nil)!
        g_object_ref_sink(label)
        gtk_widget_add_css_class(label, "pilcrow-accent-probe")
        return label
    }()
}

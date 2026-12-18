import Foundation
import Observation
import WinSDK

@MainActor
@Observable
final class Theme {
    static let shared = Theme()
    static var accent: String { shared.accentColor }
    static var dark: Bool { shared.darkApps }

    private var accentColor = Theme.readAccent()
    private var darkApps = Theme.readDarkApps()

    private init() {}

    static func refresh() {
        let accent = readAccent()
        if shared.accentColor != accent { shared.accentColor = accent }
        let dark = readDarkApps()
        if shared.darkApps != dark { shared.darkApps = dark }
    }

    static func apply(to window: NativeWindow) {
        guard let handle = window.handle else { return }
        var dark: Int32 = Self.dark ? 1 : 0
        _ = DwmSetWindowAttribute(handle, 20, &dark, DWORD(MemoryLayout<Int32>.size))
    }

    private static func readDarkApps() -> Bool {
        let key = "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize".wide
        var light: DWORD = 1
        var size = DWORD(MemoryLayout<DWORD>.size)
        let result = RegGetValueW(HKEY_CURRENT_USER, key, "AppsUseLightTheme".wide, DWORD(RRF_RT_REG_DWORD),
                                  nil, &light, &size)
        return result == ERROR_SUCCESS && light == 0
    }

    private static func readAccent() -> String {
        var argb: DWORD = 0
        var opaque: WindowsBool = false
        if DwmGetColorizationColor(&argb, &opaque) >= 0 {
            return String(format: "#%06X", argb & 0xFFFFFF)
        }
        let bgr = GetSysColor(COLOR_HIGHLIGHT)
        return String(format: "#%02X%02X%02X", bgr & 0xFF, (bgr >> 8) & 0xFF, (bgr >> 16) & 0xFF)
    }
}

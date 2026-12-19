import Foundation
import WinSDK

struct WindowsFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor
final class NativeWindow: Pane {
    private(set) static var all: [NativeWindow] = []
    static var active: NativeWindow? {
        let foreground = GetForegroundWindow()
        return all.first { $0.handle == foreground && $0.isVisible }
    }

    let showsMenuBar: Bool
    let modal: Bool
    private(set) weak var owner: NativeWindow?
    private var ownerBlocked = false
    private var modalChildren = 0
    private var ownerWasEnabled = true
    private var closing = false
    private var lastFocus: HWND?
    private var menuKeyboard = false
    private var focusRequest = 0
    private weak var searchToolbar: ToolbarPane?

    var canTypeToSearch: Bool {
        isActive && searchToolbar?.isSearchEnabled == true && searchToolbar?.isEffectivelyVisible == true
    }

    func registerSearch(_ toolbar: ToolbarPane) {
        searchToolbar = toolbar
        refreshTypeToSearch()
    }

    @discardableResult
    func typeToSearch(_ text: String) -> Bool {
        guard canTypeToSearch, text.count == 1, !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return false }
        searchToolbar?.appendSearch(text)
        return true
    }
    var onCloseRequest: (() -> Bool)?
    var onActiveChanged: ((Bool) -> Void)?
    var title: String {
        didSet { if let handle { SetWindowTextW(handle, title.wide) } }
    }
    var content: Pane? {
        didSet {
            if oldValue !== content { oldValue?.detach() }
            content?.attach(to: self)
            layout()
        }
    }
    var isActive: Bool { Self.active === self }
    var isVisible: Bool { handle.map { IsWindowVisible($0) } ?? false }

    init(title: String, width: Int, height: Int, menuBar: Bool = true, owner: NativeWindow? = nil, modal: Bool = false) {
        self.title = title
        showsMenuBar = menuBar
        self.owner = owner
        self.modal = modal
        let style = DWORD(WS_OVERLAPPEDWINDOW) | DWORD(WS_CLIPCHILDREN)
        super.init(title: title, style: style, extendedStyle: modal ? DWORD(WS_EX_DLGMODALFRAME) : 0,
                   owner: owner?.handle, width: Int32(width), height: Int32(height))
        Self.all.append(self)
        PlatformActions.installMenu(on: self)
        var rect = RECT(left: 0, top: 0, right: Int32(width * dpi / 96), bottom: Int32(height * dpi / 96))
        AdjustWindowRectExForDpi(&rect, style, menuBar && GetMenu(handle) != nil, modal ? DWORD(WS_EX_DLGMODALFRAME) : 0, UINT(dpi))
        var x = Int32(CW_USEDEFAULT), y = Int32(CW_USEDEFAULT)
        if let parent = owner?.handle {
            var bounds = RECT()
            GetWindowRect(parent, &bounds)
            x = bounds.left + max(0, (bounds.right - bounds.left - (rect.right - rect.left)) / 2)
            y = bounds.top + max(0, (bounds.bottom - bounds.top - (rect.bottom - rect.top)) / 2)
        }
        SetWindowPos(handle, nil, x, y, rect.right - rect.left, rect.bottom - rect.top,
                     UINT(SWP_NOZORDER | SWP_NOACTIVATE | (owner == nil ? SWP_NOMOVE : 0)))
        Theme.apply(to: self)
    }

    func present() {
        guard let handle else { return }
        if let child = Self.all.last(where: { $0.owner === self && $0.modal && $0.isVisible }) {
            child.present()
            return
        }
        if modal, !ownerBlocked, let owner {
            ownerBlocked = true
            if owner.modalChildren == 0 {
                owner.ownerWasEnabled = IsWindowEnabled(owner.handle)
                EnableWindow(owner.handle, false)
            }
            owner.modalChildren += 1
        }
        setShown(true)
        ShowWindow(handle, IsIconic(handle) ? SW_RESTORE : SW_SHOW)
        SetForegroundWindow(handle)
        restoreFocus()
        refreshTypeToSearch()
    }

    func hide() {
        setShown(false)
        refreshTypeToSearch()
        releaseOwner()
    }

    func close() {
        guard handle != nil, !closing else { return }
        closing = true
        if onCloseRequest?() == false { closing = false; return }
        destroy()
    }

    override func destroy() {
        guard handle != nil else { return }
        for child in Self.all.filter({ $0.owner === self }) { child.destroy() }
        releaseOwner()
        PlatformActions.removeMenu(from: self)
        super.destroy()
        Self.all.removeAll { $0 === self }
        closing = false
    }

    private func releaseOwner() {
        guard ownerBlocked, let owner else { return }
        ownerBlocked = false
        owner.modalChildren -= 1
        if owner.modalChildren == 0, owner.ownerWasEnabled {
            EnableWindow(owner.handle, true)
            if owner.isVisible { SetForegroundWindow(owner.handle); owner.restoreFocus() }
        }
    }

    func rememberFocus(_ handle: HWND?) { lastFocus = handle }

    /// A focus given on purpose (Ctrl+F's search field) after a window was presented wins over the focus the
    /// window would restore.
    func focusChosen() { focusRequest += 1 }

    /// Opens the menu bar for a key a web page took: a mnemonic, or 0 for F10 and a lone Alt. The page's
    /// keyboard belongs to WebView2's process, so the window holds the focus until the menu loop ends,
    /// for the menus to get the arrow keys and Esc. A letter no menu has is left alone, as Windows does.
    func openMenuBar(_ character: WCHAR) -> Bool {
        guard showsMenuBar, let handle, let menu = GetMenu(handle) else { return false }
        if character != 0, !Self.menu(menu, hasMnemonic: character) { return false }
        menuKeyboard = true
        SetFocus(handle)
        PostMessageW(handle, UINT(WM_SYSCOMMAND), WPARAM(SC_KEYMENU), LPARAM(character))
        return true
    }

    private static func menu(_ menu: HMENU, hasMnemonic character: WCHAR) -> Bool {
        let wanted = String(utf16CodeUnits: [character], count: 1).lowercased()
        var text = [WCHAR](repeating: 0, count: 256)
        for index in 0..<max(0, GetMenuItemCount(menu)) {
            let length = GetMenuStringW(menu, UINT(index), &text, Int32(text.count), UINT(MF_BYPOSITION))
            let label = Array(String(decoding: text.prefix(Int(max(0, length))), as: UTF16.self))
            var position = 0
            while position + 1 < label.count {
                if label[position] == "&" {
                    if label[position + 1] != "&", String(label[position + 1]).lowercased() == wanted { return true }
                    position += 1
                }
                position += 1
            }
        }
        return false
    }

    /// The focus goes back once the current message is handled: a window is often presented from a
    /// WebView2 event (a page's button), and WebView2 ignores MoveFocus made inside its own events. A window
    /// no longer active by then is left alone.
    private func restoreFocus() {
        focusRequest += 1
        let request = focusRequest
        Task { @MainActor [weak self] in
            guard let self, request == focusRequest, isActive, !PlatformActions.showsPopup else { return }
            guard let lastFocus, IsWindow(lastFocus), IsWindowVisible(lastFocus), IsWindowEnabled(lastFocus),
                  let pane = Pane.owner(of: lastFocus), pane !== self
            else { content?.focus(); return }
            // A web view's pane gives the focus to its page; SetFocus on WebView2's own window would not.
            if pane.onFocus != nil { pane.focus() } else { SetFocus(lastFocus) }
        }
    }

    override func focus() { restoreFocus() }

    override func layout() {
        if let content {
            let size = clientSize
            place(content, width: size.width, height: size.height)
        }
        super.layout()
    }

    override func receive(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        if let result = PlatformActions.receive(message, wParam, lParam, in: self) { return result }
        switch message {
        case UINT(WM_CLOSE): close(); return 0
        case UINT(WM_ACTIVATE):
            let active = (wParam & 0xFFFF) != WPARAM(WA_INACTIVE)
            if !active { lastFocus = GetFocus() }
            onActiveChanged?(active)
            if active { restoreFocus() }
            refreshTypeToSearch()
            return 0
        case UINT(WM_SETFOCUS):
            if !menuKeyboard { restoreFocus() }
            return 0
        case UINT(WM_EXITMENULOOP):
            if menuKeyboard {
                menuKeyboard = false
                restoreFocus()
            }
        case UINT(WM_DPICHANGED):
            if let rect = UnsafePointer<RECT>(bitPattern: Int(lParam))?.pointee {
                SetWindowPos(handle, nil, rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top,
                             UINT(SWP_NOZORDER | SWP_NOACTIVATE))
                layout()
            }
            return 0
        case UINT(WM_GETMINMAXINFO):
            if let info = UnsafeMutablePointer<MINMAXINFO>(bitPattern: Int(lParam)) {
                let size = content?.requiredSize ?? minimumSize
                var rect = RECT(left: 0, top: 0, right: Int32(max(160, size.width) * dpi / 96), bottom: Int32(max(100, size.height) * dpi / 96))
                let style = DWORD(truncatingIfNeeded: GetWindowLongPtrW(handle, GWL_STYLE))
                let extended = DWORD(truncatingIfNeeded: GetWindowLongPtrW(handle, GWL_EXSTYLE))
                AdjustWindowRectExForDpi(&rect, style, GetMenu(handle) != nil, extended, UINT(dpi))
                info.pointee.ptMinTrackSize = POINT(x: rect.right - rect.left, y: rect.bottom - rect.top)
            }
            return 0
        case UINT(WM_SETTINGCHANGE), UINT(WM_THEMECHANGED), UINT(WM_DWMCOLORIZATIONCOLORCHANGED):
            Theme.refresh()
            Theme.apply(to: self)
        default: break
        }
        return super.receive(message, wParam, lParam)
    }
}

extension String {
    var wide: [WCHAR] { Array(utf16) + [0] }
}

extension URL {
    var nativePath: String { withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } ?? path } }
}

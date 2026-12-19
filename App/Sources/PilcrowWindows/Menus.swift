import Foundation
import WinSDK

@MainActor
private final class NativeMenu {
    struct Item {
        let menu: HMENU
        let position: UINT
        let target: String
    }
    let handle: HMENU
    private let isMenuBar: Bool
    private var items: [Item] = []
    /// A submenu's entry, with every item under it: it is grayed while none of them can be chosen.
    private var submenus: [(menu: HMENU, position: UINT, targets: [String])] = []

    init(_ model: MenuModel, menuBar: Bool) {
        guard let handle = menuBar ? CreateMenu() : CreatePopupMenu() else { fatalError("Could not create a Pilcrow menu.") }
        self.handle = handle
        isMenuBar = menuBar
        fill(handle, model)
        observe { [weak self] in self?.update() }
    }

    isolated deinit { DestroyMenu(handle) }

    private func fill(_ menu: HMENU, _ model: MenuModel) {
        var position: UINT = 0
        for (index, section) in model.sections.enumerated() {
            if index > 0 { AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil); position += 1 }
            for entry in section {
                switch entry {
                case let .item(label, target, accel):
                    let id = PlatformActions.commandID(target)
                    let shortcut = accel ?? Actions.shared.accels[target]?.first
                    let text = Self.mnemonic(label) + (shortcut.map { "\t" + PlatformActions.shortcutLabel($0) } ?? "")
                    AppendMenuW(menu, UINT(MF_STRING), UINT_PTR(id), text.wide)
                    items.append(Item(menu: menu, position: position, target: target))
                    let (name, _) = Actions.split(target)
                    if Actions.shared.items[name]?.selected != nil {
                        var info = MENUITEMINFOW()
                        info.cbSize = UINT(MemoryLayout<MENUITEMINFOW>.size)
                        info.fMask = UINT(MIIM_FTYPE)
                        info.fType = UINT(MFT_RADIOCHECK)
                        SetMenuItemInfoW(menu, position, true, &info)
                    }
                case let .submenu(label, model):
                    guard let child = CreatePopupMenu() else { fatalError("Could not create a Pilcrow submenu.") }
                    let first = items.count
                    fill(child, model)
                    AppendMenuW(menu, UINT(MF_POPUP | MF_STRING), UINT_PTR(UInt(bitPattern: child)), Self.mnemonic(label).wide)
                    // The bar's own menus are never grayed, as on Linux.
                    if menu != handle || !isMenuBar { submenus.append((menu, position, items[first...].map(\.target))) }
                }
                position += 1
            }
        }
    }

    func update() {
        let actions = Actions.shared
        var enabled: [String: Bool] = [:]
        for item in items {
            let (name, _) = Actions.split(item.target)
            let on = actions.isEnabled(name)
            enabled[item.target] = on
            EnableMenuItem(item.menu, item.position, UINT(MF_BYPOSITION) | UINT(on ? MF_ENABLED : MF_GRAYED))
            CheckMenuItem(item.menu, item.position, UINT(MF_BYPOSITION) | UINT(actions.isChecked(target: item.target) ? MF_CHECKED : MF_UNCHECKED))
        }
        for submenu in submenus {
            let on = submenu.targets.contains { enabled[$0] == true }
            EnableMenuItem(submenu.menu, submenu.position, UINT(MF_BYPOSITION) | UINT(on ? MF_ENABLED : MF_GRAYED))
        }
    }

    private static func mnemonic(_ label: String) -> String {
        var result = "", underscore = false
        for char in label {
            if char == "_" {
                if underscore { result += "_"; underscore = false }
                else { underscore = true }
            } else {
                if underscore { result += "&"; underscore = false }
                result += char == "&" ? "&&" : String(char)
            }
        }
        if underscore { result += "_" }
        return result
    }
}

@MainActor
enum PlatformActions {
    // Shared with WebView2's AcceleratorKeyPressed adapter.
    static let shift: UInt32 = 1
    static let control: UInt32 = 2
    static let alt: UInt32 = 4
    static let win: UInt32 = 8
    private struct Key: Hashable { let virtualKey: UInt32; let modifiers: UInt32 }
    private static var shortcuts: [Key: String] = [:]
    private static var model = MenuModel()
    private static var menus: [ObjectIdentifier: NativeMenu] = [:]
    private static var popups: [NativeMenu] = []
    /// Whether a context menu is open: a focus moved meanwhile would close it.
    static var showsPopup: Bool { !popups.isEmpty }
    /// A target's command ID, the same in every menu built since launch: the bar is built again when a label
    /// changes, and a command from a menu opened before that must still reach the item that was chosen.
    private static var commandIDs: [String: UINT] = [:]
    private static var commandTargets: [UINT: String] = [:]

    fileprivate static func commandID(_ target: String) -> UINT {
        if let id = commandIDs[target] { return id }
        let id = UINT(commandIDs.count + 1)
        precondition(id < 0xF000, "Too many Pilcrow menu commands")
        commandIDs[target] = id
        commandTargets[id] = target
        return id
    }
    // WinSDK's Bool overlay discards the command ID returned with TPM_RETURNCMD.
    private typealias TrackPopup = @convention(c) (UnsafeMutableRawPointer?, UInt32, Int32, Int32, UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Int32
    private static let trackPopup: TrackPopup = {
        guard let module = GetModuleHandleW("user32.dll".wide), let function = GetProcAddress(module, "TrackPopupMenuEx") else {
            fatalError("Could not load TrackPopupMenuEx.")
        }
        return unsafeBitCast(function, to: TrackPopup.self)
    }()

    static func start(_ actions: Actions) {
        rebuildShortcuts(actions)
    }

    private static func rebuildShortcuts(_ actions: Actions) {
        shortcuts.removeAll(keepingCapacity: true)
        for (target, values) in actions.accels.sorted(by: { $0.key < $1.key }) {
            for value in values {
                if let key = parse(value) { shortcuts[key] = target }
            }
        }
    }

    /// A menu of the bar is open: a new bar waits until it closes, as replacing the menu being shown would
    /// destroy it under the pointer and move its items.
    private static var menuLoops = 0
    private static var barPending = false

    static func setMenuBar(_ model: MenuModel) {
        self.model = model
        guard menuLoops == 0 else { barPending = true; return }
        for window in NativeWindow.all where window.showsMenuBar { installMenu(on: window) }
    }

    static func installMenu(on window: NativeWindow) {
        guard window.showsMenuBar, let handle = window.handle else { return }
        let menu = NativeMenu(model, menuBar: true)
        SetMenu(handle, menu.handle)
        menus[ObjectIdentifier(window)] = menu
        DrawMenuBar(handle)
        window.layout()
    }

    static func removeMenu(from window: NativeWindow) {
        if let handle = window.handle { SetMenu(handle, nil) }
        menus.removeValue(forKey: ObjectIdentifier(window))
    }

    static func popup(_ model: MenuModel, at widget: Widget, _ x: Double, _ y: Double) {
        // WebMessageReceived cannot enter a native modal loop on its callback stack.
        Task { @MainActor in
            guard let handle = widget.handle, let owner = widget.window?.handle, IsWindowVisible(handle) else { return }
            let menu = NativeMenu(model, menuBar: false)
            popups.append(menu)
            defer { popups.removeAll { $0 === menu } }
            var point = POINT(x: LONG(x * Double(widget.dpi) / 96), y: LONG(y * Double(widget.dpi) / 96))
            ClientToScreen(handle, &point)
            SetForegroundWindow(owner)
            // The focus is where the right-click was. A restore the activation scheduled would move it into
            // WebView2 while the menu is open, which closes the menu, or the next one.
            widget.window?.focusChosen()
            menu.update()
            let id = UINT(trackPopup(UnsafeMutableRawPointer(menu.handle), UINT(TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON),
                                     point.x, point.y, UnsafeMutableRawPointer(owner), nil))
            PostMessageW(owner, UINT(WM_NULL), 0, 0)
            if let target = commandTargets[id] { Actions.shared.activate(target: target) }
        }
    }

    static func receive(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM, in window: NativeWindow) -> LRESULT? {
        switch message {
        case UINT(WM_ENTERMENULOOP):
            menuLoops += 1
        case UINT(WM_EXITMENULOOP):
            menuLoops = max(0, menuLoops - 1)
            if menuLoops == 0, barPending {
                barPending = false
                // After the menu loop has ended, not inside the message that ends it.
                Task { @MainActor in setMenuBar(model) }
            }
        case UINT(WM_INITMENUPOPUP):
            menus[ObjectIdentifier(window)]?.update()
            for menu in popups { menu.update() }
            return 0
        case UINT(WM_COMMAND) where lParam == 0 && (wParam >> 16) <= 1:
            let id = UINT(wParam & 0xFFFF)
            if menus[ObjectIdentifier(window)] != nil, let target = commandTargets[id] {
                Task { @MainActor in Actions.shared.activate(target: target) }
                return 0
            }
        case UINT(WM_INPUTLANGCHANGE): rebuildShortcuts(Actions.shared)
        default: break
        }
        return nil
    }

    static func process(message: MSG) -> Bool {
        guard message.message == UINT(WM_KEYDOWN) || message.message == UINT(WM_SYSKEYDOWN) else { return false }
        return handleKey(virtualKey: UInt32(truncatingIfNeeded: message.wParam), modifiers: currentModifiers)
    }

    static var currentModifiers: UInt32 {
        var result: UInt32 = 0
        if GetKeyState(VK_SHIFT) < 0 { result |= shift }
        if GetKeyState(VK_CONTROL) < 0 { result |= control }
        if GetKeyState(VK_MENU) < 0 { result |= alt }
        if GetKeyState(VK_LWIN) < 0 || GetKeyState(VK_RWIN) < 0 { result |= win }
        return result
    }

    static func handleKey(virtualKey: UInt32, modifiers: UInt32) -> Bool {
        // A form or a native common dialog owns its keys, not the browser/study behind it.
        guard let window = NativeWindow.active, !window.modal, IsWindowEnabled(window.handle),
              let target = shortcuts[Key(virtualKey: virtualKey, modifiers: modifiers)],
              Actions.shared.isEnabled(Actions.split(target).name) else { return false }
        Task { @MainActor in
            guard NativeWindow.active === window, IsWindowEnabled(window.handle) else { return }
            Actions.shared.activate(target: target)
        }
        return true
    }

    private static func components(_ value: String) -> (UInt32, String)? {
        var remaining = value[...], modifiers: UInt32 = 0
        while remaining.first == "<" {
            guard let end = remaining.firstIndex(of: ">") else { return nil }
            let name = remaining[remaining.index(after: remaining.startIndex)..<end].lowercased()
            switch name {
            case "shift": modifiers |= shift
            case "control", "ctrl", "primary": modifiers |= control
            case "alt", "mod1": modifiers |= alt
            case "super", "meta", "mod4": modifiers |= win
            default: return nil
            }
            remaining = remaining[remaining.index(after: end)...]
        }
        return (modifiers, String(remaining))
    }

    private static let keyNames: [String: (UInt32, String)] = [
        "return": (UInt32(VK_RETURN), "Enter"), "kp_enter": (UInt32(VK_RETURN), "Enter"),
        "escape": (UInt32(VK_ESCAPE), "Esc"), "space": (UInt32(VK_SPACE), "Space"),
        "tab": (UInt32(VK_TAB), "Tab"), "backspace": (UInt32(VK_BACK), "Backspace"),
        "delete": (UInt32(VK_DELETE), "Delete"), "insert": (UInt32(VK_INSERT), "Insert"),
        "left": (UInt32(VK_LEFT), "Left"), "right": (UInt32(VK_RIGHT), "Right"),
        "up": (UInt32(VK_UP), "Up"), "down": (UInt32(VK_DOWN), "Down"),
        "home": (UInt32(VK_HOME), "Home"), "end": (UInt32(VK_END), "End"),
        "page_up": (UInt32(VK_PRIOR), "Page Up"), "page_down": (UInt32(VK_NEXT), "Page Down")
    ]
    private static let characters: [String: String] = [
        "comma": ",", "period": ".", "bracketleft": "[", "bracketright": "]", "backslash": "\\",
        "slash": "/", "semicolon": ";", "apostrophe": "'", "minus": "-", "equal": "=", "plus": "+", "grave": "`"
    ]

    private static func parse(_ value: String) -> Key? {
        guard var (modifiers, name) = components(value) else { return nil }
        let lower = name.lowercased()
        if let code = keyNames[lower]?.0 { return Key(virtualKey: code, modifiers: modifiers) }
        if lower.hasPrefix("f"), let number = UInt32(lower.dropFirst()), (1...24).contains(number) {
            return Key(virtualKey: UInt32(VK_F1) + number - 1, modifiers: modifiers)
        }
        name = characters[lower] ?? lower
        guard name.utf16.count == 1, let character = name.utf16.first else { return nil }
        let mapping = VkKeyScanW(character)
        guard mapping != -1 else { return nil }
        if mapping & 0x100 != 0 { modifiers |= shift }
        if mapping & 0x200 != 0 { modifiers |= control }
        if mapping & 0x400 != 0 { modifiers |= alt }
        return Key(virtualKey: UInt32(mapping & 0xFF), modifiers: modifiers)
    }

    static func shortcutLabel(_ value: String) -> String {
        guard let (modifiers, name) = components(value) else { return value }
        var parts: [String] = []
        if modifiers & control != 0 { parts.append("Ctrl") }
        if modifiers & alt != 0 { parts.append("Alt") }
        if modifiers & shift != 0 { parts.append("Shift") }
        if modifiers & win != 0 { parts.append("Win") }
        let lower = name.lowercased()
        parts.append(keyNames[lower]?.1 ?? characters[lower] ?? name.uppercased())
        return parts.joined(separator: "+")
    }
}

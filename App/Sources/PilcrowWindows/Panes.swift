import Foundation
import WinSDK

typealias Widget = Pane

enum Axis { case horizontal, vertical }
enum Size { case fixed(Int), fill }

@MainActor
class Pane {
    private(set) var handle: HWND?
    private(set) weak var parent: Pane?
    private var children: [Pane] = []
    private var shown = true
    private var effectiveVisibility = false
    private var nativeShown = false
    private var pendingSurrogate: UInt16?
    var onResize: (() -> Void)?
    var onFocus: (() -> Void)?
    var onVisibilityChanged: ((Bool) -> Void)?
    var onTypeToSearchChanged: ((Bool) -> Void)? {
        didSet { onTypeToSearchChanged?(window?.canTypeToSearch ?? false) }
    }
    var isEffectivelyVisible: Bool { effectiveVisibility }

    var isHidden: Bool = false {
        didSet {
            guard oldValue != isHidden else { return }
            updateVisibility()
            parent?.layout()
        }
    }
    var minimumSize: (width: Int, height: Int) = (0, 0) {
        didSet { parent?.layout() }
    }
    var requiredSize: (width: Int, height: Int) { minimumSize }
    var window: NativeWindow? { (self as? NativeWindow) ?? parent?.window }
    var dpi: Int { handle.map { max(96, Int(GetDpiForWindow($0))) } ?? 96 }
    var clientSize: (width: Int, height: Int) {
        var rect = RECT()
        guard let handle, GetClientRect(handle, &rect) else { return (0, 0) }
        return ((Int(rect.right) * 96 + dpi / 2) / dpi, (Int(rect.bottom) * 96 + dpi / 2) / dpi)
    }

    init() {
        create(title: "", style: DWORD(WS_POPUP) | DWORD(WS_CLIPCHILDREN) | DWORD(WS_CLIPSIBLINGS), extendedStyle: 0,
               parent: nil, x: 0, y: 0, width: 1, height: 1)
    }

    init(title: String, style: DWORD, extendedStyle: DWORD, owner: HWND?, width: Int32, height: Int32) {
        shown = false
        create(title: title, style: style, extendedStyle: extendedStyle, parent: owner,
               x: CW_USEDEFAULT, y: CW_USEDEFAULT, width: width, height: height)
    }

    isolated deinit {
        if let handle {
            SetWindowLongPtrW(handle, GWLP_USERDATA, 0)
            DestroyWindow(handle)
        }
    }

    private func create(title: String, style: DWORD, extendedStyle: DWORD, parent: HWND?,
                        x: Int32, y: Int32, width: Int32, height: Int32) {
        guard Self.registered else { fatalError("Could not register the Pilcrow window class.") }
        handle = Self.className.withUnsafeBufferPointer { name in
            CreateWindowExW(extendedStyle, name.baseAddress, title.wide, style, x, y, width, height,
                            parent, nil, GetModuleHandleW(nil), nil)
        }
        guard let handle else { fatalError("Could not create a Pilcrow window (\(GetLastError())).") }
        SetWindowLongPtrW(handle, GWLP_USERDATA, LONG_PTR(Int(bitPattern: Unmanaged.passUnretained(self).toOpaque())))
    }

    func attach(to parent: Pane) {
        precondition(self !== parent && !(self is NativeWindow))
        if self.parent === parent { return }
        self.parent?.children.removeAll { $0 === self }
        self.parent = parent
        parent.children.append(self)
        if let handle {
            let style = DWORD(truncatingIfNeeded: GetWindowLongPtrW(handle, GWL_STYLE))
            SetWindowLongPtrW(handle, GWL_STYLE, LONG_PTR((style & ~DWORD(WS_POPUP)) | DWORD(WS_CHILD)))
            SetParent(handle, parent.handle)
            SetWindowPos(handle, nil, 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED | SWP_NOACTIVATE))
        }
        updateVisibility()
        refreshTypeToSearch()
        parent.layout()
    }

    func detach() {
        parent?.children.removeAll { $0 === self }
        let oldParent = parent
        parent = nil
        if let handle {
            ShowWindow(handle, SW_HIDE)
            SetParent(handle, nil)
            let style = DWORD(truncatingIfNeeded: GetWindowLongPtrW(handle, GWL_STYLE))
            SetWindowLongPtrW(handle, GWL_STYLE, LONG_PTR((style & ~DWORD(WS_CHILD)) | DWORD(WS_POPUP)))
        }
        updateVisibility()
        refreshTypeToSearch()
        oldParent?.layout()
    }

    func focus() {
        if let onFocus { onFocus() }
        else if let child = children.first(where: { !$0.isHidden && $0.shown }) { child.focus() }
        else if let handle { SetFocus(handle) }
    }

    func refreshTypeToSearch() {
        onTypeToSearchChanged?(window?.canTypeToSearch ?? false)
        for child in children { child.refreshTypeToSearch() }
    }

    func layout() { onResize?() }

    func place(_ child: Pane, x: Int = 0, y: Int = 0, width: Int, height: Int) {
        guard let handle = child.handle else { return }
        let scale = dpi
        let left = (x * scale + 48) / 96, top = (y * scale + 48) / 96
        let right = ((x + max(0, width)) * scale + 48) / 96
        let bottom = ((y + max(0, height)) * scale + 48) / 96
        SetWindowPos(handle, nil, Int32(left), Int32(top), Int32(right - left), Int32(bottom - top),
                     UINT(SWP_NOZORDER | SWP_NOACTIVATE))
    }

    func setShown(_ value: Bool) {
        shown = value
        updateVisibility()
    }

    private func updateVisibility() {
        updateVisibilityTree()
        window?.refreshTypeToSearch()
    }

    private func updateVisibilityTree() {
        let nativeVisible = handle != nil && !isHidden && shown && (parent != nil || self is NativeWindow)
        if let handle, nativeShown != nativeVisible {
            nativeShown = nativeVisible
            ShowWindow(handle, nativeVisible ? SW_SHOWNA : SW_HIDE)
        }
        let visible = nativeVisible && (parent?.effectiveVisibility ?? (self is NativeWindow))
        if visible != effectiveVisibility {
            effectiveVisibility = visible
            onVisibilityChanged?(visible)
        }
        for child in children { child.updateVisibilityTree() }
    }

    func destroy() {
        guard let handle else { return }
        DestroyWindow(handle)
    }

    func receive(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        switch message {
        case UINT(WM_SIZE): layout(); return 0
        case UINT(WM_SETFOCUS):
            window?.rememberFocus(handle)
            onFocus?()
        case UINT(WM_NCDESTROY):
            handle = nil
            updateVisibility()
        case UINT(WM_CHAR):
            let unit = UInt16(truncatingIfNeeded: wParam)
            if (0xD800...0xDBFF).contains(unit) { pendingSurrogate = unit; return 0 }
            let text: String
            if let high = pendingSurrogate {
                pendingSurrogate = nil
                text = String(decoding: [high, unit], as: UTF16.self)
            } else { text = String(decoding: [unit], as: UTF16.self) }
            if PlatformActions.currentModifiers & (PlatformActions.control | PlatformActions.alt | PlatformActions.win) == 0 {
                if window?.typeToSearch(text) == true { return 0 }
            }
        case UINT(WM_ERASEBKGND): return 1
        default: break
        }
        return nil
    }

    /// The pane whose window is `handle` or holds it: WebView2 puts the focus in windows of its own, inside
    /// a pane, which take no keys from SetFocus.
    static func owner(of handle: HWND?) -> Pane? {
        var current = handle
        var name = [WCHAR](repeating: 0, count: 32)
        while let window = current {
            let length = Int(GetClassNameW(window, &name, Int32(name.count)))
            if name.prefix(length).elementsEqual(className.dropLast()),
               let pointer = UnsafeRawPointer(bitPattern: Int(GetWindowLongPtrW(window, GWLP_USERDATA))) {
                return Unmanaged<Pane>.fromOpaque(pointer).takeUnretainedValue()
            }
            current = GetParent(window)
        }
        return nil
    }

    private static let className = "Pilcrow.Pane".wide
    private static let registered: Bool = className.withUnsafeBufferPointer { name in
        var cls = WNDCLASSW()
        cls.hInstance = GetModuleHandleW(nil)
        cls.lpszClassName = name.baseAddress
        cls.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))
        cls.hbrBackground = HBRUSH(bitPattern: Int(COLOR_WINDOW + 1))
        cls.lpfnWndProc = { hwnd, message, wParam, lParam in
            if let hwnd, let pointer = UnsafeRawPointer(bitPattern: Int(GetWindowLongPtrW(hwnd, GWLP_USERDATA))) {
                let pane = Unmanaged<Pane>.fromOpaque(pointer).takeUnretainedValue()
                if let result = MainActor.assumeIsolated({ pane.receive(message, wParam, lParam) }) { return result }
            }
            return DefWindowProcW(hwnd, message, wParam, lParam)
        }
        return RegisterClassW(&cls) != 0
    }
}

@MainActor
final class BoxPane: Pane {
    let axis: Axis
    private let entries: [(Pane, Size)]

    init(_ axis: Axis, _ children: [(Pane, Size)]) {
        self.axis = axis
        entries = children
        super.init()
        for (pane, _) in children { pane.attach(to: self) }
    }

    override func focus() {
        for (pane, size) in entries where !pane.isHidden {
            if case .fill = size { pane.focus(); return }
        }
        super.focus()
    }

    override var requiredSize: (width: Int, height: Int) {
        var along = 0, across = 0
        for (pane, size) in entries where !pane.isHidden {
            let minimum = pane.requiredSize
            let a = axis == .horizontal ? minimum.width : minimum.height
            let b = axis == .horizontal ? minimum.height : minimum.width
            switch size { case .fixed(let value): along += max(a, value); case .fill: along += a }
            across = max(across, b)
        }
        return (max(minimumSize.width, axis == .horizontal ? along : across),
                max(minimumSize.height, axis == .horizontal ? across : along))
    }

    override func layout() {
        let size = clientSize
        let extent = axis == .horizontal ? size.width : size.height
        var reserved = 0, fills = 0
        for (pane, size) in entries where !pane.isHidden {
            let minimum = pane.requiredSize
            let along = axis == .horizontal ? minimum.width : minimum.height
            switch size { case .fixed(let value): reserved += max(along, value); case .fill: reserved += along; fills += 1 }
        }
        var extra = max(0, extent - reserved), offset = 0, remaining = fills
        for (pane, allocation) in entries where !pane.isHidden {
            let minimum = pane.requiredSize
            let along = axis == .horizontal ? minimum.width : minimum.height
            let length: Int
            switch allocation {
            case .fixed(let value): length = max(along, value)
            case .fill:
                let share = remaining > 0 ? extra / remaining : 0
                length = along + share
                extra -= share
                remaining -= 1
            }
            place(pane, x: axis == .horizontal ? offset : 0, y: axis == .vertical ? offset : 0,
                  width: axis == .horizontal ? length : size.width, height: axis == .vertical ? length : size.height)
            offset += length
        }
        super.layout()
    }
}

@MainActor
final class SplitPane: Pane {
    private let axis: Axis
    private let first: Pane
    private let second: Pane
    private let shrinkFirst: Bool
    private let shrinkSecond: Bool
    private let divider = 6
    private var allocatedPosition = 0
    private var dragOffset: Int?
    private var dragStart = 0
    private var previousExtent: Int?
    private var requestedPosition: Int
    var resizeFirst: Bool
    var position: Int {
        get { requestedPosition }
        set { requestedPosition = newValue; layout() }
    }

    init(_ axis: Axis, _ first: Pane, _ second: Pane, position: Int, shrinkFirst: Bool, shrinkSecond: Bool, resizeFirst: Bool = false) {
        self.axis = axis
        self.first = first
        self.second = second
        requestedPosition = position
        self.resizeFirst = resizeFirst
        self.shrinkFirst = shrinkFirst
        self.shrinkSecond = shrinkSecond
        super.init()
        first.attach(to: self)
        second.attach(to: self)
    }

    override func focus() {
        if !first.isHidden { first.focus() } else { second.focus() }
    }

    override var requiredSize: (width: Int, height: Int) {
        if first.isHidden { return second.requiredSize }
        if second.isHidden { return first.requiredSize }
        let a = first.requiredSize, b = second.requiredSize
        return (max(minimumSize.width, axis == .horizontal ? (shrinkFirst ? 0 : a.width) + divider + (shrinkSecond ? 0 : b.width) : max(a.width, b.width)),
                max(minimumSize.height, axis == .vertical ? (shrinkFirst ? 0 : a.height) + divider + (shrinkSecond ? 0 : b.height) : max(a.height, b.height)))
    }

    override func layout() {
        let size = clientSize
        if first.isHidden { place(second, width: size.width, height: size.height) }
        else if second.isHidden { place(first, width: size.width, height: size.height) }
        else {
            let extent = max(0, (axis == .horizontal ? size.width : size.height) - divider)
            if let previousExtent, resizeFirst { requestedPosition += extent - previousExtent }
            if window != nil && extent > 0 { previousExtent = extent }
            let a = first.requiredSize, b = second.requiredSize
            let lower = shrinkFirst ? 0 : (axis == .horizontal ? a.width : a.height)
            let trailing = shrinkSecond ? 0 : (axis == .horizontal ? b.width : b.height)
            allocatedPosition = max(0, min(extent, max(lower, min(position, extent - trailing))))
            place(first, width: axis == .horizontal ? allocatedPosition : size.width,
                  height: axis == .vertical ? allocatedPosition : size.height)
            place(second, x: axis == .horizontal ? allocatedPosition + divider : 0,
                  y: axis == .vertical ? allocatedPosition + divider : 0,
                  width: axis == .horizontal ? max(0, extent - allocatedPosition) : size.width,
                  height: axis == .vertical ? max(0, extent - allocatedPosition) : size.height)
        }
        if let handle { InvalidateRect(handle, nil, true) }
        super.layout()
    }

    override func receive(_ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT? {
        let point = axis == .horizontal ? Int(Int16(truncatingIfNeeded: lParam)) : Int(Int16(truncatingIfNeeded: lParam >> 16))
        switch message {
        case UINT(WM_SETCURSOR) where !first.isHidden && !second.isHidden:
            SetCursor(LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: axis == .horizontal ? 32644 : 32645)))
            return 1
        case UINT(WM_LBUTTONDOWN) where !first.isHidden && !second.isHidden:
            dragStart = position
            dragOffset = point * 96 / dpi - allocatedPosition
            SetCapture(handle)
            return 0
        case UINT(WM_MOUSEMOVE):
            if let dragOffset {
                position = point * 96 / dpi - dragOffset
                requestedPosition = allocatedPosition
                return 0
            }
        case UINT(WM_LBUTTONUP), UINT(WM_CANCELMODE):
            if dragOffset != nil { dragOffset = nil; ReleaseCapture(); return 0 }
        case UINT(WM_CAPTURECHANGED): dragOffset = nil
        case UINT(WM_KEYDOWN) where wParam == WPARAM(VK_ESCAPE) && dragOffset != nil:
            position = dragStart; dragOffset = nil; ReleaseCapture(); return 0
        case UINT(WM_PAINT):
            var paint = PAINTSTRUCT()
            let dc = BeginPaint(handle, &paint)
            FillRect(dc, &paint.rcPaint, GetSysColorBrush(COLOR_3DFACE))
            EndPaint(handle, &paint)
            return 0
        default: break
        }
        return super.receive(message, wParam, lParam)
    }
}

@MainActor
final class StackPane: Pane {
    private var pages: [String: Pane] = [:]
    var visible = "" { didSet { updatePages() } }

    func add(_ pane: Pane, name: String) {
        if let old = pages.removeValue(forKey: name) { old.detach() }
        pages[name] = pane
        pane.setShown(name == visible || visible.isEmpty)
        pane.attach(to: self)
        if visible.isEmpty { visible = name }
        updatePages()
    }

    func remove(name: String) {
        guard let pane = pages.removeValue(forKey: name) else { return }
        pane.detach()
        if visible == name { visible = pages.keys.sorted().first ?? "" }
        layout()
    }

    override var requiredSize: (width: Int, height: Int) {
        var result = minimumSize
        for pane in pages.values {
            let minimum = pane.requiredSize
            result.width = max(result.width, minimum.width)
            result.height = max(result.height, minimum.height)
        }
        return result
    }

    private func updatePages() {
        let focused = GetFocus()
        let transferFocus = pages.contains { name, pane in
            name != visible && pane.isEffectivelyVisible && (focused == pane.handle || IsChild(pane.handle, focused))
        }
        for (name, pane) in pages { pane.setShown(name == visible) }
        layout()
        if transferFocus { focus() }
    }

    override func focus() { pages[visible]?.focus() }

    override func layout() {
        if let pane = pages[visible] {
            let size = clientSize
            place(pane, width: size.width, height: size.height)
        }
        super.layout()
    }
}

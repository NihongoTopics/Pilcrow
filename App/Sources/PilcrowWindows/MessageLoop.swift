import Dispatch
import Foundation
import WinSDK

@_silgen_name("_dispatch_get_main_queue_handle_4CF")
private func dispatchMainQueueHandle() -> HANDLE?
@_silgen_name("_dispatch_main_queue_callback_4CF")
private func dispatchDrainMainQueue(_ unused: UnsafeMutableRawPointer?)

/// Runs on a thread-pool thread, so it must stay outside the main actor: a closure written in
/// MessageLoop would inherit its isolation and trap on the executor check.
private func postDispatch(_ context: UnsafeMutableRawPointer?, _: BOOLEAN) {
    guard let context else { return }
    PostMessageW(HWND(bitPattern: Int(bitPattern: context)), dispatchMessage, 0, 0)
}

private let dispatchMessage = UINT(WM_APP + 71)

@MainActor
enum MessageLoop {
    private static let className = "Pilcrow.Dispatch".wide
    private static var window: HWND?
    private static var wait: HANDLE?
    private static var queue: HANDLE?
    private static var quitting = false

    static func run(_ start: () -> Void) {
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))
        let com = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        defer { if com >= 0 { CoUninitialize() } }
        var controls = INITCOMMONCONTROLSEX(dwSize: DWORD(MemoryLayout<INITCOMMONCONTROLSEX>.size),
                                           dwICC: DWORD(ICC_STANDARD_CLASSES | ICC_WIN95_CLASSES))
        InitCommonControlsEx(&controls)
        do {
            try installDispatch()
            defer { uninstallDispatch() }
            quitting = false
            start()
            var message = MSG()
            while !quitting {
                if !GetMessageW(&message, nil, 0, 0) { break }
                if PlatformActions.process(message: message) { continue }
                TranslateMessage(&message)
                DispatchMessageW(&message)
            }
            for window in NativeWindow.all { window.destroy() }
        } catch {
            MessageBoxW(nil, error.localizedDescription.wide, "Pilcrow".wide, UINT(MB_OK | MB_ICONERROR))
        }
    }

    static func quit() {
        quitting = true
        PostQuitMessage(0)
    }

    private static func installDispatch() throws {
        var cls = WNDCLASSW()
        cls.hInstance = GetModuleHandleW(nil)
        cls.lpfnWndProc = { hwnd, message, wParam, lParam in
            if message == dispatchMessage {
                MainActor.assumeIsolated {
                    // Arm before draining: a dispatched block may itself enter a native modal loop.
                    // That loop must be able to receive the next dispatch notification.
                    if let wait = MessageLoop.wait { UnregisterWaitEx(wait, nil); MessageLoop.wait = nil }
                    MessageLoop.armDispatch()
                    dispatchDrainMainQueue(nil)
                }
                return 0
            }
            return DefWindowProcW(hwnd, message, wParam, lParam)
        }
        let atom = className.withUnsafeBufferPointer { name in
            cls.lpszClassName = name.baseAddress
            return RegisterClassW(&cls)
        }
        guard atom != 0 || GetLastError() == DWORD(ERROR_CLASS_ALREADY_EXISTS) else {
            throw WindowsFailure(message: "Could not register the Swift dispatch window.")
        }
        window = className.withUnsafeBufferPointer { name in
            CreateWindowExW(0, name.baseAddress, nil, 0, 0, 0, 0, 0, HWND(bitPattern: -3), nil, GetModuleHandleW(nil), nil)
        }
        queue = dispatchMainQueueHandle()
        guard window != nil, queue != nil else {
            uninstallDispatch()
            throw WindowsFailure(message: "Could not create the Swift dispatch window.")
        }
        guard armDispatch() else {
            uninstallDispatch()
            throw WindowsFailure(message: "Could not register the Swift main queue wait.")
        }
    }

    @discardableResult
    private static func armDispatch() -> Bool {
        guard let queue, let window else { return false }
        return RegisterWaitForSingleObject(&wait, queue, postDispatch, UnsafeMutableRawPointer(window), INFINITE,
                                           ULONG(WT_EXECUTEONLYONCE))
    }

    private static func uninstallDispatch() {
        if let wait { UnregisterWaitEx(wait, HANDLE(bitPattern: -1)) }
        wait = nil
        queue = nil
        if let window { DestroyWindow(window) }
        window = nil
    }
}

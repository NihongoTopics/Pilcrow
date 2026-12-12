import CGtk
import Dispatch
import Foundation

// GLib glue: Swift's main actor on GTK's main loop, and GObject signals as Swift closures.

enum MainLoop {
    /// Swift's main actor runs on libdispatch's main queue. GTK runs GLib's main loop instead of
    /// dispatchMain(), so the main queue is drained from GLib whenever its eventfd says it has work,
    /// as CoreFoundation's run loop drains it on Linux.
    static func attachDispatch() {
        DispatchQueue.main.async {}
        let fd = _dispatch_get_main_queue_handle_4CF()
        g_unix_fd_add(fd, G_IO_IN, { fd, _, _ in
            var value: UInt64 = 0
            _ = read(fd, &value, 8)
            _dispatch_main_queue_callback_4CF(nil)
            return 1
        }, nil)
    }
}

/// A closure kept alive by GLib for as long as the signal handler is connected.
private final class Box {
    let call: Any
    init(_ call: Any) { self.call = call }
}

private let releaseBox: GClosureNotify = { data, _ in
    if let data { Unmanaged<Box>.fromOpaque(data).release() }
}

private func retained(_ value: Any) -> gpointer { Unmanaged.passRetained(Box(value)).toOpaque() }
private func box(_ data: gpointer?) -> Any { Unmanaged<Box>.fromOpaque(data!).takeUnretainedValue().call }

typealias Pointer = UnsafeMutableRawPointer

/// A GObject instance, however the C library's header has it imported: a typed pointer, or an
/// opaque one for the types whose struct is private (GMenu, GSimpleAction, GtkGesture).
protocol GObjectPointer { var raw: UnsafeMutableRawPointer { get } }
extension OpaquePointer: GObjectPointer { var raw: UnsafeMutableRawPointer { UnsafeMutableRawPointer(self) } }
extension UnsafeMutablePointer: GObjectPointer { var raw: UnsafeMutableRawPointer { UnsafeMutableRawPointer(self) } }
extension UnsafeMutableRawPointer: GObjectPointer { var raw: UnsafeMutableRawPointer { self } }

/// Connects `handler` to the signal, for signals with no arguments beyond the instance.
@discardableResult
func onSignal(_ instance: (any GObjectPointer)?, _ name: String, _ handler: @escaping () -> Void) -> gulong {
    let trampoline: @convention(c) (gpointer?, gpointer?) -> Void = { _, data in (box(data) as! () -> Void)() }
    return pl_connect(instance?.raw, name, unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

/// Signals with one pointer argument.
@discardableResult
func onSignal(_ instance: (any GObjectPointer)?, _ name: String, _ handler: @escaping (Pointer?) -> Void) -> gulong {
    let trampoline: @convention(c) (gpointer?, gpointer?, gpointer?) -> Void = { _, a, data in
        (box(data) as! (Pointer?) -> Void)(a)
    }
    return pl_connect(instance?.raw, name, unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

/// Signals with one string argument (AdwAlertDialog's response).
@discardableResult
func onSignalString(_ instance: (any GObjectPointer)?, _ name: String, _ handler: @escaping (String) -> Void) -> gulong {
    let trampoline: @convention(c) (gpointer?, UnsafePointer<CChar>?, gpointer?) -> Void = { _, text, data in
        (box(data) as! (String) -> Void)(text.map { String(cString: $0) } ?? "")
    }
    return pl_connect(instance?.raw, name, unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

/// Signals with one pointer argument that return a boolean.
@discardableResult
func onSignalBool(_ instance: (any GObjectPointer)?, _ name: String, _ handler: @escaping (Pointer?) -> Bool) -> gulong {
    let trampoline: @convention(c) (gpointer?, gpointer?, gpointer?) -> gboolean = { _, a, data in
        (box(data) as! (Pointer?) -> Bool)(a) ? 1 : 0
    }
    return pl_connect(instance?.raw, name, unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

/// Signals with no arguments that return a boolean (GtkWindow's close-request).
@discardableResult
func onSignalBool(_ instance: (any GObjectPointer)?, _ name: String, _ handler: @escaping () -> Bool) -> gulong {
    let trampoline: @convention(c) (gpointer?, gpointer?) -> gboolean = { _, data in
        (box(data) as! () -> Bool)() ? 1 : 0
    }
    return pl_connect(instance?.raw, name, unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

/// Signals with a pointer and an integer (enum) argument that return a boolean (decide-policy).
@discardableResult
func onSignalPointerInt(_ instance: (any GObjectPointer)?, _ name: String, _ handler: @escaping (Pointer?, UInt32) -> Bool) -> gulong {
    let trampoline: @convention(c) (gpointer?, gpointer?, guint, gpointer?) -> gboolean = { _, a, b, data in
        (box(data) as! (Pointer?, UInt32) -> Bool)(a, b) ? 1 : 0
    }
    return pl_connect(instance?.raw, name, unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

/// GtkEventControllerKey's key-pressed: keyval, keycode, modifier state; true if handled.
@discardableResult
func onKeyPressed(_ controller: (any GObjectPointer)?, _ handler: @escaping (UInt32, UInt32, UInt32) -> Bool) -> gulong {
    let trampoline: @convention(c) (gpointer?, guint, guint, guint, gpointer?) -> gboolean = { _, keyval, keycode, state, data in
        (box(data) as! (UInt32, UInt32, UInt32) -> Bool)(keyval, keycode, state) ? 1 : 0
    }
    return pl_connect(controller?.raw, "key-pressed", unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

/// GSimpleAction's activate, with its parameter (may be nil).
@discardableResult
func onActivate(_ action: (any GObjectPointer)?, _ handler: @escaping (OpaquePointer?) -> Void) -> gulong {
    let trampoline: @convention(c) (gpointer?, OpaquePointer?, gpointer?) -> Void = { _, parameter, data in
        (box(data) as! (OpaquePointer?) -> Void)(parameter)
    }
    return pl_connect(action?.raw, "activate", unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

/// A GAsyncReadyCallback that calls a Swift closure once.
func asyncCallback(_ handler: @escaping (UnsafeMutablePointer<GObject>?, OpaquePointer?) -> Void) -> (GAsyncReadyCallback, gpointer) {
    let trampoline: GAsyncReadyCallback = { source, result, data in
        let call = Unmanaged<Box>.fromOpaque(data!).takeRetainedValue().call as! (UnsafeMutablePointer<GObject>?, OpaquePointer?) -> Void
        call(source, result)
    }
    return (trampoline, Unmanaged.passRetained(Box(handler)).toOpaque())
}

extension String {
    /// A C string GLib owns (g_free'd by the callee or here), as Swift's String.
    init?(gOwned pointer: UnsafeMutablePointer<gchar>?) {
        guard let pointer else { return nil }
        self = String(cString: pointer)
        g_free(pointer)
    }
}

/// GError's message, freeing it.
func errorMessage(_ error: UnsafeMutablePointer<GError>?) -> String {
    guard let error else { return "Unknown error" }
    defer { g_error_free(error) }
    return String(cString: error.pointee.message)
}

struct GLibError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Runs `body` on the main loop after `seconds`.
func after(_ seconds: Double, _ body: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(for: .seconds(seconds))
        body()
    }
}

/// GtkGestureClick's pressed: number of presses, x, y.
@discardableResult
func onSignalPressed(_ gesture: (any GObjectPointer)?, _ handler: @escaping (Int32, Double, Double) -> Void) -> gulong {
    let trampoline: @convention(c) (gpointer?, gint, gdouble, gdouble, gpointer?) -> Void = { _, count, x, y, data in
        (box(data) as! (Int32, Double, Double) -> Void)(count, x, y)
    }
    return pl_connect(gesture?.raw, "pressed", unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

/// Signals with one unsigned integer (enum) argument, such as WebKit's load-changed.
@discardableResult
func onSignalUInt(_ instance: (any GObjectPointer)?, _ name: String, _ handler: @escaping (UInt32) -> Void) -> gulong {
    let trampoline: @convention(c) (gpointer?, guint, gpointer?) -> Void = { _, value, data in
        (box(data) as! (UInt32) -> Void)(value)
    }
    return pl_connect(instance?.raw, name, unsafeBitCast(trampoline, to: GCallback.self), retained(handler), releaseBox)
}

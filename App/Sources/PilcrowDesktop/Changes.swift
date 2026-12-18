import Foundation

/// SwiftUI's onChange(of:) and task(id:) for the desktop windows: runs `action` when the value read
/// by `value` changes (and at once if `initial`), observing the models it reads.
@MainActor
func onChange<Value: Equatable>(of value: @escaping @MainActor () -> Value, initial: Bool = false,
                                _ action: @escaping @MainActor (Value) -> Void) {
    let last = LastValue<Value>()
    observe {
        let new = value()
        if !last.started {
            last.started = true
            last.value = new
            if initial { action(new) }
            return
        }
        guard last.value != new else { return }
        last.value = new
        action(new)
    }
}

/// task(id:): a task that starts again, the previous one cancelled, whenever the value changes.
@MainActor
func task<Value: Equatable>(id value: @escaping @MainActor () -> Value, _ body: @escaping @MainActor () async -> Void) {
    let running = RunningTask()
    onChange(of: value, initial: true) { _ in
        running.task?.cancel()
        running.task = Task { @MainActor in await body() }
    }
}

@MainActor final class LastValue<Value> { var value: Value?; var started = false }
@MainActor final class RunningTask { var task: Task<Void, Never>? }

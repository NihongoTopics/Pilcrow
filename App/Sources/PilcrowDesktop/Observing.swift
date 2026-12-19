import Foundation
import Observation

/// Runs `apply` now and again whenever an observable value it read changes (SwiftUI's view updates,
/// for the desktop windows): the change is applied on the main actor once the current work is done.
@MainActor
func observe(_ apply: @escaping @MainActor () -> Void) {
    withObservationTracking(apply) {
        Task { @MainActor in observe(apply) }
    }
}

/// Runs `body` on the main actor after `seconds`.
func after(_ seconds: Double, _ body: @escaping @MainActor () -> Void) {
    Task { @MainActor in
        try? await Task.sleep(for: .seconds(seconds))
        body()
    }
}

import CGtk
import Foundation

SavedDefaults.load()
MainLoop.attachDispatch()
MainActor.assumeIsolated {
    App.shared.run()
}

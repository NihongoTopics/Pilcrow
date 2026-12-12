import CGtk
import Foundation

MainLoop.attachDispatch()
MainActor.assumeIsolated {
    App.shared.run()
}

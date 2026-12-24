import Foundation

// WebKit's WebPage.Configuration, as DocumentImport uses it: a page with scripts of its own, run in each
// page it loads before the page's scripts.

struct WKUserScript {
    enum InjectionTime { case atDocumentStart }

    let source: String
    let injectionTime: InjectionTime
    let forMainFrameOnly: Bool
}

@MainActor
final class WKUserContentController {
    private(set) var scripts: [WKUserScript] = []
    func addUserScript(_ script: WKUserScript) { scripts.append(script) }
}

extension WebPage {
    @MainActor
    struct Configuration {
        let userContentController = WKUserContentController()
    }

    convenience init(configuration: Configuration) {
        self.init()
        for script in configuration.userContentController.scripts {
            web.addUserScript(script.source, allFrames: !script.forMainFrameOnly)
        }
    }
}

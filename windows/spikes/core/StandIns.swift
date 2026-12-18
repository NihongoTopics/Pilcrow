import Foundation

// Windows stand-ins for Apple types the reused Mac files name.
// IRPage.swift uses WebPage (WebKit) in rebase/paragraphs and CGFloat
// for the card page's body width. On Windows the real WebPage is
// WebView2, driven from C#; the spike stand-in answers nil, which
// IRPage already treats as "no result".

#if !canImport(CoreGraphics)
public typealias CGFloat = Double
#endif

public enum WebPageContentWorld {
    case page
    case defaultClient
}

public final class WebPage {
    public init() {}

    public func callJavaScript(
        _ script: String, arguments: [String: Any], contentWorld: WebPageContentWorld
    ) async throws -> Any? {
        nil
    }
}

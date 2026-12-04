import AnkiCore
import CoreGraphics
import Foundation
import ImageIO

/// A document's largest image, for the browser's header (IRStore.largestImage).
/// Choosing among images on the web goes to the web, so the choice, and the
/// image itself when it is on the web, are kept in the app's Caches folder:
/// an original doesn't change. A choice that couldn't be made (offline, say)
/// is tried again the next time.
enum DocumentImage {
    /// The image, read at most `maxPixels` on its longer side, and its color.
    struct Picture: Sendable {
        let image: CGImage
        /// The average color of the image, as MusicKit gives each artwork
        /// "the average background color of the image" for Music to set its
        /// pages and their text on (Artwork.backgroundColor): red, green and
        /// blue in sRGB, 0 to 1. A transparent part counts as white, as the
        /// page under it is in a document.
        let color: (red: Double, green: Double, blue: Double)

        /// Whether white text has more contrast on the color than black, by
        /// WCAG's contrast ratio, which the Human Interface Guidelines measure
        /// contrast with (Accessibility, Color and effects).
        var isDark: Bool {
            func linear(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue)
            return 1.05 / (luminance + 0.05) > (luminance + 0.05) / 0.05
        }
    }

    /// The document's picture, if it has an image that can be read.
    static func picture(for document: IRDocument, maxPixels: Int = 2400) async -> Picture? {
        guard let file = await file(for: document),
            let source = CGImageSourceCreateWithURL(file as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                ] as CFDictionary),
            let color = averageColor(image)
        else { return nil }
        return Picture(image: image, color: color)
    }

    /// The image drawn at 16 by 16 pixels on white, and those pixels averaged.
    private static func averageColor(_ image: CGImage) -> (red: Double, green: Double, blue: Double)? {
        let side = 16
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.interpolationQuality = .medium
        context.draw(image, in: rect)
        guard let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
        var sum = (0.0, 0.0, 0.0)
        for pixel in 0..<(side * side) {
            sum.0 += Double(bytes[pixel * 4])
            sum.1 += Double(bytes[pixel * 4 + 1])
            sum.2 += Double(bytes[pixel * 4 + 2])
        }
        let count = Double(side * side) * 255
        return (sum.0 / count, sum.1 / count, sum.2 / count)
    }

    /// The image's file: the document's own, or the copy of one on the web.
    private static func file(for document: IRDocument) async -> URL? {
        guard !document.images.isEmpty else { return nil }
        // Files alone are quick to compare, and nothing needs keeping.
        if document.images.allSatisfy(\.isFileURL) { return await IRStore.largestImage(document.images) }
        let chosen = folder.appending(path: "\(document.id).txt")
        let downloaded = folder.appending(path: document.id)
        if let source = (try? String(contentsOf: chosen, encoding: .utf8)).flatMap(URL.init(string:)) {
            let file = source.isFileURL ? source : downloaded
            if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { return file }
        }
        guard let source = await IRStore.largestImage(document.images) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !source.isFileURL {
            var request = URLRequest(url: source, timeoutInterval: 30)
            request.setValue(IRStore.webUserAgent, forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request), IRStore.isImage(response),
                (try? data.write(to: downloaded)) != nil
            else { return nil }
        }
        try? source.absoluteString.write(to: chosen, atomically: true, encoding: .utf8)
        return source.isFileURL ? source : downloaded
    }

    private static let folder = URL.cachesDirectory
        .appending(path: Bundle.main.bundleIdentifier ?? "local.ankimac.ir")
        .appending(path: "Document Images")
}

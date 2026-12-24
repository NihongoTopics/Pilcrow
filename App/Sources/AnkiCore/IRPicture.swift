import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What a document's pictures are read for, with ImageIO: their size on the
/// page, their format, and the PNG a pasted one is stored as. Nil for one
/// that can't be read.
public enum IRPicture {
    /// The picture as PNG, with its resolution and orientation.
    public static func png(_ data: Data) -> Data? {
        let png = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, CGImageSourceCopyPropertiesAtIndex(source, 0, nil))
        return CGImageDestinationFinalize(destination) ? png as Data : nil
    }

    /// The file extension of the picture's format.
    public static func fileExtension(_ data: Data) -> String? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType)
            .flatMap { UTType($0 as String)?.preferredFilenameExtension }
    }

    public static func size(of file: URL) -> [Int]? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap(size)
    }

    public static func size(of data: Data) -> [Int]? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(size)
    }

    /// Width and height as the picture is drawn, turned as its orientation says.
    private static func size(of source: CGImageSource) -> [Int]? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation) ? [height, width] : [width, height]
    }
}

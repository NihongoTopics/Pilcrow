#if os(Windows)
import CWindowsImage
import Foundation

/// Windows only: what ImageIO does for Pilcrow on the Mac (IRStore.storable, the pictures' sizes,
/// the type of fetched bytes), with the Windows Imaging Component.
public enum WindowsImage {
    /// The picture as PNG, turned as its EXIF orientation says; nil if WIC can't read it.
    public static func png(_ data: Data) -> Data? {
        var png = PilcrowImageBytes(bytes: nil, length: 0)
        let made = data.withUnsafeBytes { pilcrow_image_png($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &png) }
        guard made != 0 else { return nil }
        defer { pilcrow_image_free(png) }
        return Data(bytes: png.bytes, count: png.length)
    }

    /// Width and height as drawn (turned by its orientation), or nil.
    public static func size(of data: Data) -> [Int]? {
        var width: Int32 = 0, height: Int32 = 0
        let read = data.withUnsafeBytes {
            pilcrow_image_size($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &width, &height)
        }
        return read != 0 && width > 0 && height > 0 ? [Int(width), Int(height)] : nil
    }

    /// Width and height of a file, read from its header where WIC can.
    public static func size(of file: URL) -> [Int]? {
        var width: Int32 = 0, height: Int32 = 0
        guard pilcrow_image_file_size(file.path, &width, &height) != 0, width > 0, height > 0 else { return nil }
        return [Int(width), Int(height)]
    }

    /// A file extension for the bytes' picture format (png, jpg, ...), or nil.
    public static func fileExtension(_ data: Data) -> String? {
        var name = [CChar](repeating: 0, count: 16)
        let found = data.withUnsafeBytes {
            pilcrow_image_extension($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &name)
        }
        guard found != 0 else { return nil }
        return name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }
}
#endif

#if canImport(CGdkPixbuf) && !canImport(ImageIO)
import CGdkPixbuf
import Foundation

/// Linux only: what ImageIO does for Pilcrow on the Mac (IRStore.storable, the pictures' sizes,
/// the type of fetched bytes), with gdk-pixbuf.
public enum LinuxImage {
    private static func pixbuf(_ data: Data) -> OpaquePointer? {
        guard let loader = gdk_pixbuf_loader_new() else { return nil }
        defer { g_object_unref(loader) }
        let ok = data.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.bindMemory(to: guchar.self).baseAddress else { return false }
            return gdk_pixbuf_loader_write(loader, base, gsize(bytes.count), nil) != 0
        }
        let closed = gdk_pixbuf_loader_close(loader, nil) != 0
        guard ok, closed, let image = gdk_pixbuf_loader_get_pixbuf(loader) else { return nil }
        g_object_ref(UnsafeMutableRawPointer(image))
        return image
    }

    /// The picture as PNG, turned as its EXIF orientation says; nil if gdk-pixbuf can't read it.
    public static func png(_ data: Data) -> Data? {
        guard let image = pixbuf(data) else { return nil }
        defer { g_object_unref(UnsafeMutableRawPointer(image)) }
        let turned = gdk_pixbuf_apply_embedded_orientation(image) ?? image
        defer { if turned != image { g_object_unref(UnsafeMutableRawPointer(turned)) } }
        var buffer: UnsafeMutablePointer<gchar>?
        var size: gsize = 0
        let saved = "png".withCString { type in gdk_pixbuf_save_to_bufferv(turned, &buffer, &size, type, nil, nil, nil) }
        guard saved != 0, let buffer else { return nil }
        defer { g_free(buffer) }
        return Data(bytes: buffer, count: Int(size))
    }

    /// Width and height as drawn (turned by its orientation), or nil.
    public static func size(of data: Data) -> [Int]? {
        guard let image = pixbuf(data) else { return nil }
        defer { g_object_unref(UnsafeMutableRawPointer(image)) }
        return orientedSize(image, gdk_pixbuf_get_width(image), gdk_pixbuf_get_height(image))
    }

    /// Width and height of a file, read from its header where gdk-pixbuf can.
    public static func size(of file: URL) -> [Int]? {
        var width: gint = 0, height: gint = 0
        guard gdk_pixbuf_get_file_info(file.path, &width, &height) != nil, width > 0, height > 0 else {
            return (try? Data(contentsOf: file)).flatMap(size(of:))
        }
        // The orientation is in the image's options, so JPEGs are opened when they may be turned.
        if ["jpg", "jpeg"].contains(file.pathExtension.lowercased()), let data = try? Data(contentsOf: file) {
            return size(of: data)
        }
        return [Int(width), Int(height)]
    }

    /// A file extension for the bytes' picture format (png, jpg, ...), or nil.
    public static func fileExtension(_ data: Data) -> String? {
        guard let loader = gdk_pixbuf_loader_new() else { return nil }
        defer { g_object_unref(loader) }
        _ = data.withUnsafeBytes { bytes in
            gdk_pixbuf_loader_write(loader, bytes.bindMemory(to: guchar.self).baseAddress, gsize(min(bytes.count, 65536)), nil)
        }
        // The loader picks its format once it has 128 bytes, or when closed: a smaller picture has
        // none before.
        if gdk_pixbuf_loader_get_format(loader) == nil { gdk_pixbuf_loader_close(loader, nil) }
        guard let format = gdk_pixbuf_loader_get_format(loader), let name = gdk_pixbuf_format_get_name(format) else {
            gdk_pixbuf_loader_close(loader, nil)
            return nil
        }
        defer { g_free(name) }
        gdk_pixbuf_loader_close(loader, nil)
        let ext = String(cString: name)
        return ["jpeg": "jpg", "svg": "svg"][ext] ?? ext
    }

    private static func orientedSize(_ image: OpaquePointer, _ width: gint, _ height: gint) -> [Int]? {
        guard width > 0, height > 0 else { return nil }
        let orientation = gdk_pixbuf_get_option(image, "orientation").map { Int(String(cString: $0)) ?? 1 } ?? 1
        return (5...8).contains(orientation) ? [Int(height), Int(width)] : [Int(width), Int(height)]
    }
}
#endif

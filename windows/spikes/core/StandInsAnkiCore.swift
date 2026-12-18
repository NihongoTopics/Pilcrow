import Foundation

// Windows stand-in for LinuxImage (App/Sources/AnkiCore/LinuxImage.swift),
// which compiles to nothing without CGdkPixbuf. IRStore.storable calls
// LinuxImage.png when ImageIO is unavailable, so the name must exist.
// Spike version: no image conversion. The real one uses Windows Imaging
// Component; until then, non-web image formats are not stored, exactly
// as when ImageIO cannot read them.
public enum LinuxImage {
    public static func png(_ data: Data) -> Data? { nil }
    public static func size(of data: Data) -> [Int]? { nil }
    public static func size(of file: URL) -> [Int]? { nil }
    public static func fileExtension(_ data: Data) -> String? { nil }
}

import AnkiCore
import Foundation

// Spike façade: one synchronous entry point, UTF-8 JSON in and out.
// Request:  {"v":1,"op":"echo"|"bundle"|"script-load"|"open-collection"|
//            "largest-image"|"mainactor-probe"|"shutdown", ...}
// Reply:    {"v":1,"ok":true,...} or {"v":1,"ok":false,"error":"..."}
// The DLL exports pilcrow_spike_call/pilcrow_spike_free; the helper
// process calls SpikeFacade.handle per line on stdin.

public enum SpikeFacade {
    public static func handle(_ requestJSON: String) -> String {
        do {
            let request = try JSONSerialization.jsonObject(with: Data(requestJSON.utf8)) as? [String: Any] ?? [:]
            let op = request["op"] as? String ?? ""
            switch op {
            case "echo":
                return reply(["ok": true, "echo": request["value"] ?? NSNull()])
            case "bundle":
                return reply([
                    "ok": true,
                    "bundlePath": Bundle.main.bundlePath,
                    "resourceURL": Bundle.main.resourceURL?.path ?? NSNull(),
                    "executableURL": Bundle.main.executableURL?.path ?? NSNull(),
                    "currentDirectory": FileManager.default.currentDirectoryPath,
                ])
            case "script-load":
                // BundledScript.load fatalErrors if the script is not where
                // Bundle.main.resourceURL points. Hosts run this in a
                // separate process invocation so a crash is the answer.
                let importer = BundledScript.importer
                return reply(["ok": true, "importerBytes": importer.utf8.count])
            case "open-collection":
                guard let path = request["path"] as? String else { throw SpikeError("path missing") }
                let file = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                let backend = try Backend(preferredLanguages: ["en"])
                try backend.openCollection(at: file)
                try backend.closeCollection(Anki_Collection_CloseCollectionRequest())
                return reply(["ok": true, "collectionBytes": fileSize(file)])
            case "largest-image":
                let paths = request["paths"] as? [String] ?? []
                let urls = paths.map { URL(fileURLWithPath: $0) }
                let largest = awaitSync { await IRStore.largestImage(urls) }
                return reply(["ok": true, "largest": largest?.path ?? NSNull()])
            case "mainactor-probe":
                return reply(["ok": true, "mainActorExecuted": mainActorProbe()])
            case "shutdown":
                return reply(["ok": true, "shutdown": true])
            default:
                return reply(["ok": false, "error": "unknown op \(op)"])
            }
        } catch {
            return reply(["ok": false, "error": String(describing: error)])
        }
    }

    private struct SpikeError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private static func reply(_ object: [String: Any]) -> String {
        var object = object
        object["v"] = 1
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data(#"{"v":1,"ok":false}"#.utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func fileSize(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1
    }

    /// Runs async work to completion from a synchronous façade call.
    private static func awaitSync<T: Sendable>(_ work: @escaping @Sendable () async -> T) -> T {
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box<T>()
        Task {
            box.value = await work()
            semaphore.signal()
        }
        semaphore.wait()
        return box.value!
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T?
    }

    /// Whether @MainActor work executes in this hosting arrangement.
    /// Waits at most 3 seconds; a timeout is a "no", not a hang.
    private static func mainActorProbe() -> Bool {
        let semaphore = DispatchSemaphore(value: 0)
        Task { @MainActor in semaphore.signal() }
        return semaphore.wait(timeout: .now() + 3) == .success
    }
}

// MARK: - C entry points for the DLL host

@_cdecl("pilcrow_spike_call")
public func pilcrowSpikeCall(
    _ request: UnsafePointer<UInt8>?, _ requestLength: Int32,
    _ outReply: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?,
    _ outReplyLength: UnsafeMutablePointer<Int32>?
) -> Int32 {
    guard let request, let outReply, let outReplyLength else { return 2 }
    let json = String(decoding: UnsafeBufferPointer(start: request, count: Int(requestLength)), as: UTF8.self)
    let bytes = Array(SpikeFacade.handle(json).utf8)
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: max(bytes.count, 1))
    buffer.initialize(from: bytes, count: bytes.count)
    outReply.pointee = buffer
    outReplyLength.pointee = Int32(bytes.count)
    return 0
}

@_cdecl("pilcrow_spike_free")
public func pilcrowSpikeFree(_ buffer: UnsafeMutablePointer<UInt8>?, _ length: Int32) {
    guard let buffer else { return }
    buffer.deinitialize(count: Int(length))
    buffer.deallocate()
}

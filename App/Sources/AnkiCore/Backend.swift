import AnkiBridgeC
import Foundation
import SwiftProtobuf

/// An error reported by Anki's core, such as a locked database or a failed sync.
public struct BackendError: Error, LocalizedError {
    public let kind: Anki_Backend_BackendError.Kind
    /// Usually localised, and suitable for showing to the user.
    public let message: String
    public let context: String

    public var errorDescription: String? { message }
}

/// A failure in the bridge itself rather than in Anki.
public enum BridgeError: Error, LocalizedError {
    case openFailed(String)
    case panic(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let message): "Couldn’t start Anki’s core: \(message)"
        case .panic(let message): "Anki’s core hit an unexpected error: \(message)"
        }
    }
}

/// Runs work that blocks, as calls into Anki's core do, off the caller's actor, as part of the
/// caller's task: it has the task's priority, and the caller waits for it.
@concurrent public func inBackground<T: Sendable>(_ work: @Sendable () throws -> T) async rethrows -> T {
    try work()
}

/// Anki's Rust backend. Methods for each RPC are generated into
/// Generated/BackendServices.swift.
///
/// The backend guards the collection with its own lock, so one instance can be
/// shared across threads. Calls block, so run them off the main actor (inBackground).
public final class Backend: @unchecked Sendable {
    private let raw: OpaquePointer
    /// Held while a deck is made current and its queue read (queuedCards).
    let queueLock = NSLock()

    public init(preferredLanguages: [String] = Locale.preferredLanguages) throws {
        let initMessage = Anki_Backend_BackendInit.with {
            $0.preferredLangs = preferredLanguages
        }
        let bytes: [UInt8] = try initMessage.serializedBytes()
        var error = AnkiBuffer(ptr: nil, len: 0)
        let pointer = bytes.withUnsafeBufferPointer {
            anki_backend_open($0.baseAddress, $0.count, &error)
        }
        guard let pointer else {
            throw BridgeError.openFailed(String(decoding: Self.take(error), as: UTF8.self))
        }
        raw = pointer
    }

    deinit {
        anki_backend_free(raw)
    }

    func run<Output: SwiftProtobuf.Message>(
        service: Int, method: Int, input: some SwiftProtobuf.Message
    ) throws -> Output {
        try Output(serializedBytes: runRaw(service: service, method: method, input: input))
    }

    func runVoid(service: Int, method: Int, input: some SwiftProtobuf.Message) throws {
        _ = try runRaw(service: service, method: method, input: input)
    }

    private func runRaw(
        service: Int, method: Int, input: some SwiftProtobuf.Message
    ) throws -> [UInt8] {
        let inputBytes: [UInt8] = try input.serializedBytes()
        var output = AnkiBuffer(ptr: nil, len: 0)
        let code = inputBytes.withUnsafeBufferPointer {
            anki_backend_run(
                raw, UInt32(service), UInt32(method), $0.baseAddress, $0.count, &output)
        }
        return try Self.result(code: code, output: output)
    }

    /// Runs one request of Anki's database proxy (rslib/src/backend/dbproxy.rs),
    /// as Anki's Python code does with `col.db`, and returns its JSON result.
    func dbCommand(_ request: [String: Any]) throws -> Any {
        let inputBytes = [UInt8](try JSONSerialization.data(withJSONObject: request))
        var output = AnkiBuffer(ptr: nil, len: 0)
        let code = inputBytes.withUnsafeBufferPointer {
            anki_backend_db_command(raw, $0.baseAddress, $0.count, &output)
        }
        return try JSONSerialization.jsonObject(
            with: Data(Self.result(code: code, output: output)), options: .fragmentsAllowed)
    }

    /// The output of a bridge call, or the error it reports.
    private static func result(code: Int32, output: AnkiBuffer) throws -> [UInt8] {
        let outputBytes = take(output)
        switch Int(code) {
        case ANKI_RUN_OK:
            return outputBytes
        case ANKI_RUN_BACKEND_ERROR:
            let error = try Anki_Backend_BackendError(serializedBytes: outputBytes)
            throw BackendError(kind: error.kind, message: error.message, context: error.context)
        default:
            throw BridgeError.panic(String(decoding: outputBytes, as: UTF8.self))
        }
    }

    /// Copies a Rust-owned buffer into Swift and frees it.
    private static func take(_ buffer: AnkiBuffer) -> [UInt8] {
        defer { anki_buffer_free(buffer) }
        guard let pointer = buffer.ptr else { return [] }
        return Array(UnsafeBufferPointer(start: pointer, count: buffer.len))
    }
}

extension URL {
    /// A file URL's path as the system and Anki's core take it. On Windows, `path(percentEncoded: false)` has a
    /// slash before the drive ("/C:/Users"), which Windows rejects; `path` is "C:/Users".
    public var corePath: String {
        #if os(Windows)
        path
        #else
        path(percentEncoded: false)
        #endif
    }
}

extension Backend {
    /// Opens the collection at `file`, with its media folder and the media
    /// folder's database beside it, where Anki keeps them, unless given others.
    public func openCollection(at file: URL, mediaFolder: URL? = nil, mediaDatabase: URL? = nil) throws {
        let folder = file.deletingLastPathComponent()
        try openCollection(.with {
            $0.collectionPath = file.corePath
            $0.mediaFolderPath = (mediaFolder ?? folder.appending(path: "collection.media")).corePath
            $0.mediaDbPath = (mediaDatabase ?? folder.appending(path: "collection.media.db2")).corePath
        })
    }

    /// The IDs of the cards a search finds, in no order.
    public func cardIDs(matching search: String) throws -> [Int64] {
        try searchCards(.with {
            $0.search = search
            $0.order = .with { $0.none = .init() }
        }).ids
    }

    /// The cards a search finds, in the order they were made: card IDs are creation times.
    func cards(matching search: String) throws -> [Anki_Cards_Card] {
        try cardIDs(matching: search).sorted().map(card)
    }

    public func card(_ id: Int64) throws -> Anki_Cards_Card {
        try getCard(.with { $0.cid = id })
    }

    /// The IDs of the notes a search finds, in no order.
    func noteIDs(matching search: String) throws -> [Int64] {
        try searchNotes(.with {
            $0.search = search
            $0.order = .with { $0.none = .init() }
        }).ids
    }

    /// A value in the collection's config, where Anki keeps its own settings
    /// and add-ons keep theirs (Anki's get_config); nil if it has none.
    func config<Value: Decodable>(_ key: String, as type: Value.Type = Value.self) throws -> Value? {
        // Anki answers a key it doesn't have with an error.
        guard let json = try? getConfigJson(.with { $0.val = key }).json else { return nil }
        return try JSONDecoder().decode(Value.self, from: json)
    }

    /// Sets a value in the collection's config, with no undo step (Anki's set_config).
    func setConfig(_ key: String, _ value: some Encodable) throws {
        try setConfigJsonNoUndo(.with {
            $0.key = key
            $0.valueJson = try JSONEncoder().encode(value)
        })
    }

    /// The rows a query of Anki's database proxy returns, as an add-on's `col.db.all` does.
    func query(_ sql: String, _ arguments: [Any] = []) throws -> [[Any]] {
        try dbCommand(["kind": "query", "sql": sql, "args": arguments, "first_row_only": false]) as? [[Any]] ?? []
    }

    /// Runs a statement of Anki's database proxy once for each row of
    /// arguments, in one transaction, as an add-on's `col.db` does: if one
    /// fails, none is kept.
    func execute(_ sql: String, _ rows: [[Any]]) throws {
        _ = try dbCommand(["kind": "begin"])
        do {
            for arguments in rows { _ = try query(sql, arguments) }
            _ = try dbCommand(["kind": "commit"])
        } catch {
            _ = try? dbCommand(["kind": "rollback"])
            throw error
        }
    }

    /// Every deck's name and ID, the empty Default deck too; filtered decks only if asked for.
    public func deckNames(includingFiltered: Bool = false) throws -> [Anki_Decks_DeckNameId] {
        try getDeckNames(.with {
            $0.skipEmptyDefault = false
            $0.includeFiltered = includingFiltered
        }).entries
    }
}

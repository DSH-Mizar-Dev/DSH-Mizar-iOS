import Foundation
import MizarKit

/// A request object could not be produced by the Rust core.
///
/// There is deliberately no Swift-built fallback: a second encoder would let
/// a binding or version mismatch go out on the wire as subtly different JSON.
enum SessionWirePayloadError: Error, LocalizedError, Equatable {
    case invalidKernelJSON(source: String)
    case invalidUpdatedAt(Double)

    var errorDescription: String? {
        switch self {
        case .invalidKernelJSON(let source):
            "The Rust core returned invalid JSON for \(source)."
        case .invalidUpdatedAt(let value):
            "The coverage instant \(value) is not a finite whole millisecond."
        }
    }
}

/// Session-scoped request objects built in the Rust core.
///
/// Each helper decodes the kernel JSON back into ``JSONValue`` so the existing
/// call path still encodes the frame. A decode failure throws a diagnostic
/// instead of rebuilding the object in Swift.
enum SessionWirePayload {
    private static let core = CoreHandle()

    static func sessionId(_ sessionId: String) throws -> JSONValue {
        try decode(core.sessionIdJson(sessionId: sessionId), source: "sessionId")
    }

    static func sessionCatalog(cursor: String?) throws -> JSONValue {
        try decode(
            core.sessionCatalogJson(cursor: cursor ?? "", includeCursor: cursor != nil),
            source: "sessionCatalog",
        )
    }

    static func skillCatalog(_ known: [(id: String, fingerprint: String)]) throws -> JSONValue {
        let json = core.skillCatalogJson(known: known.map {
            SkillKnown(id: $0.id, fingerprint: $0.fingerprint)
        })
        return try decode(json, source: "skillCatalog")
    }

    static func relaySet(url: String) throws -> JSONValue {
        try decode(core.relaySetJson(url: url), source: "relaySet")
    }

    static func accountBalance(
        version: String,
        locale: String,
        timezoneOffsetSeconds: Int,
    ) throws -> JSONValue {
        let json = core.accountBalanceJson(client: BalanceClient(
            version: version,
            locale: locale,
            timezoneOffsetSeconds: Int64(timezoneOffsetSeconds),
        ))
        return try decode(json, source: "accountBalance")
    }

    static func durableCreate(cwd: String, operationId: String, engineId: String) throws -> JSONValue {
        try decode(
            core.durableSessionCreateJson(fields: DurableCreate(
                cwd: cwd,
                operationId: operationId,
                engineId: engineId,
            )),
            source: "durableCreate",
        )
    }

    static func workspaceCreate(name: String) throws -> JSONValue {
        try decode(core.workspaceCreateJson(name: name), source: "workspaceCreate")
    }

    /// One `session.messages` object, also one item inside `session.sync`.
    struct Page {
        var sessionId: String
        var parentSessionId: String?
        var beforeSeq: Int?
        var afterSeq: SessionMessagesCursor
        var maxMessages: Int
        var updatedAt: Double?
    }

    /// The `session.messages` object.
    ///
    /// `.unstated` omits `afterSeq`, `.empty` sends null, and `.after` sends the
    /// integer. A coverage instant that is not a finite whole millisecond is
    /// refused rather than rounded or sent through a Swift fallback, because
    /// the kernel stores `updatedAt` as an integer.
    static func messages(_ page: Page) throws -> JSONValue {
        let query = try query(page)
        return try decode(core.sessionMessagesJson(query: query), source: "messages")
    }

    /// The `session.messages` payload as a field map for the existing
    /// `JSONValue` call path.
    static func messageFields(_ page: Page) throws -> [String: JSONValue] {
        let value = try messages(page)
        guard let fields = value.objectValue else {
            throw SessionWirePayloadError.invalidKernelJSON(source: "messages object")
        }
        return fields
    }

    /// The `session.sync` object. `maxBytes` and `maxItems` are integers.
    static func sync(items: [Page], maxBytes: Int, maxItems: Int) throws -> JSONValue {
        let queries = try items.map { try query($0) }
        let json = core.sessionSyncJson(
            items: queries,
            maxBytes: Int64(maxBytes),
            maxItems: Int64(maxItems),
        )
        return try decode(json, source: "sync")
    }

    private static func query(_ page: Page) throws -> SessionMessagesQuery {
        let updatedMs: Int64
        let includeUpdated: Bool
        if let updatedAt = page.updatedAt {
            guard updatedAt.isFinite, let exact = Int64(exactly: updatedAt) else {
                throw SessionWirePayloadError.invalidUpdatedAt(updatedAt)
            }
            updatedMs = exact
            includeUpdated = true
        } else {
            updatedMs = 0
            includeUpdated = false
        }
        let afterIsNull: Bool
        let includeAfter: Bool
        let afterValue: Int64
        switch page.afterSeq {
        case .unstated:
            afterIsNull = false
            includeAfter = false
            afterValue = 0
        case .empty:
            afterIsNull = true
            includeAfter = false
            afterValue = 0
        case .after(let seq):
            afterIsNull = false
            includeAfter = true
            afterValue = Int64(seq)
        }
        return SessionMessagesQuery(
            sessionId: page.sessionId,
            parentSessionId: page.parentSessionId ?? "",
            includeParent: page.parentSessionId != nil,
            beforeSeq: page.beforeSeq.map { Int64($0) } ?? 0,
            includeBefore: page.beforeSeq != nil,
            afterSeq: afterValue,
            includeAfter: includeAfter,
            afterIsNull: afterIsNull,
            maxMessages: Int64(page.maxMessages),
            updatedAtMs: updatedMs,
            includeUpdatedAt: includeUpdated,
        )
    }

    private static func decode(_ json: String, source: String) throws -> JSONValue {
        do {
            return try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        } catch {
            throw SessionWirePayloadError.invalidKernelJSON(source: source)
        }
    }
}

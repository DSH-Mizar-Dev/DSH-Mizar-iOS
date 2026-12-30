import Foundation
import MizarKit

/// Session-scoped request objects built in the Rust core.
///
/// Each helper decodes the kernel JSON back into ``JSONValue`` so the existing
/// call path still encodes the frame. A decode failure keeps the previous
/// object, so a binding mismatch does not drop the request.
enum SessionWirePayload {
    static func sessionId(_ sessionId: String) -> JSONValue {
        decode(CoreHandle().sessionIdJson(sessionId: sessionId))
            ?? .object(["sessionId": .string(sessionId)])
    }

    static func sessionCatalog(cursor: String?) -> JSONValue {
        decode(CoreHandle().sessionCatalogJson(cursor: cursor ?? "", includeCursor: cursor != nil))
            ?? {
                if let cursor {
                    return .object(["cursor": .string(cursor)])
                }
                return .object([:])
            }()
    }

    static func skillCatalog(_ known: [(id: String, fingerprint: String)]) -> JSONValue {
        let json = CoreHandle().skillCatalogJson(known: known.map {
            SkillKnown(id: $0.id, fingerprint: $0.fingerprint)
        })
        if let value = decode(json) {
            return value
        }
        return .object([
            "known": .array(known.map {
                .object([
                    "id": .string($0.id),
                    "fingerprint": .string($0.fingerprint),
                ])
            }),
        ])
    }

    static func relaySet(url: String) -> JSONValue {
        decode(CoreHandle().relaySetJson(url: url))
            ?? .object(["url": .string(url)])
    }

    static func accountBalance(
        version: String,
        locale: String,
        timezoneOffsetSeconds: Int,
    ) -> JSONValue {
        let json = CoreHandle().accountBalanceJson(client: BalanceClient(
            version: version,
            locale: locale,
            timezoneOffsetSeconds: Int64(timezoneOffsetSeconds),
        ))
        if let value = decode(json) {
            return value
        }
        return .object([
            "client": .object([
                "version": .string(version),
                "locale": .string(locale),
                "timezoneOffsetSeconds": .number(Double(timezoneOffsetSeconds)),
            ]),
        ])
    }

    static func durableCreate(cwd: String, operationId: String, engineId: String) -> JSONValue {
        decode(CoreHandle().durableSessionCreateJson(fields: DurableCreate(
            cwd: cwd,
            operationId: operationId,
            engineId: engineId,
        ))) ?? .object([
            "cwd": .string(cwd),
            "operationId": .string(operationId),
            "engineId": .string(engineId),
        ])
    }

    static func workspaceCreate(name: String) -> JSONValue {
        decode(CoreHandle().workspaceCreateJson(name: name))
            ?? .object(["name": .string(name)])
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
    /// integer. A coverage instant that is not a finite whole millisecond keeps
    /// the previous object, because the kernel stores `updatedAt` as an integer.
    static func messages(_ page: Page) -> JSONValue {
        guard let query = query(page) else { return legacyMessages(page) }
        return decode(CoreHandle().sessionMessagesJson(query: query)) ?? legacyMessages(page)
    }

    /// The `session.sync` object. `maxBytes` and `maxItems` are integers.
    static func sync(items: [Page], maxBytes: Int, maxItems: Int) -> JSONValue {
        let legacy = legacySync(items: items, maxBytes: maxBytes, maxItems: maxItems)
        var queries: [SessionMessagesQuery] = []
        queries.reserveCapacity(items.count)
        for item in items {
            guard let built = query(item) else { return legacy }
            queries.append(built)
        }
        let json = CoreHandle().sessionSyncJson(
            items: queries,
            maxBytes: Int64(maxBytes),
            maxItems: Int64(maxItems),
        )
        return decode(json) ?? legacy
    }

    private static func query(_ page: Page) -> SessionMessagesQuery? {
        let updatedMs: Int64
        let includeUpdated: Bool
        if let updatedAt = page.updatedAt {
            guard updatedAt.isFinite, let exact = Int64(exactly: updatedAt) else { return nil }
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

    private static func legacyMessages(_ page: Page) -> JSONValue {
        var fields: [String: JSONValue] = [
            "sessionId": .string(page.sessionId),
            "maxMessages": .number(Double(page.maxMessages)),
        ]
        if let parent = page.parentSessionId {
            fields["parentSessionId"] = .string(parent)
        }
        if let before = page.beforeSeq {
            fields["beforeSeq"] = .integer(Int64(before))
        }
        if let cursor = page.afterSeq.fieldValue {
            fields["afterSeq"] = cursor
        }
        if let updatedAt = page.updatedAt {
            fields["updatedAt"] = .number(updatedAt)
        }
        return .object(fields)
    }

    private static func legacySync(items: [Page], maxBytes: Int, maxItems: Int) -> JSONValue {
        .object([
            "items": .array(items.map { legacyMessages($0) }),
            "maxBytes": .number(Double(maxBytes)),
            "maxItems": .number(Double(maxItems)),
        ])
    }

    private static func decode(_ json: String) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }
}

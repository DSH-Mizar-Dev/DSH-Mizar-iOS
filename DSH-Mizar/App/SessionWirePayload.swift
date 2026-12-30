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

    private static func decode(_ json: String) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }
}

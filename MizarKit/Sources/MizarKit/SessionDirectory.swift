//
//  SessionDirectory.swift
//  MizarKit
//
//  Durable merge rules for the host's session and workspace directory.
//

import Foundation

private func nonblank(_ value: String?) -> String? {
    guard let value else { return nil }
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
}

/// One `session.catalog` result.
public struct SessionCatalogResult: Codable, Sendable, Equatable {
    public let cursor: String?
    public let complete: Bool
    public let reset: Bool
    public let items: [SessionRow]
    public let workspaceItems: [WorkspaceRow]
    public let retiredSessionIds: [String]
    public let removedWorkspaceIds: [String]

    public init(
        cursor: String?,
        complete: Bool,
        reset: Bool,
        items: [SessionRow],
        workspaceItems: [WorkspaceRow],
        retiredSessionIds: [String],
        removedWorkspaceIds: [String],
    ) {
        self.cursor = cursor
        self.complete = complete
        self.reset = reset
        self.items = items
        self.workspaceItems = workspaceItems
        self.retiredSessionIds = retiredSessionIds
        self.removedWorkspaceIds = removedWorkspaceIds
    }

    private enum CodingKeys: String, CodingKey {
        case cursor
        case complete
        case reset
        case items
        case workspaceItems
        case retiredSessionIds
        case removedWorkspaceIds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedCursor = try container.decodeIfPresent(String.self, forKey: .cursor)
        cursor = nonblank(decodedCursor)
        complete = try container.decode(Bool.self, forKey: .complete)
        reset = try container.decode(Bool.self, forKey: .reset)
        items = try container.decode([SessionRow].self, forKey: .items)
        workspaceItems = try container.decode([WorkspaceRow].self, forKey: .workspaceItems)
        retiredSessionIds = try container.decode([String].self, forKey: .retiredSessionIds)
        removedWorkspaceIds = try container.decode(
            [String].self,
            forKey: .removedWorkspaceIds,
        )
        if complete, cursor == nil {
            throw DecodingError.dataCorruptedError(
                forKey: .cursor,
                in: container,
                debugDescription: "A complete session catalog needs a nonempty cursor.",
            )
        }
    }
}

/// Thin JSON bridge for the directory rules in `MizarCore`.
enum SessionDirectoryCoreBridge {
    static let encoder = JSONEncoder()
    static let decoder = JSONDecoder()
    static let core = CoreHandle()

    static func encode<T: Encodable>(_ value: T) -> String? {
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func decode<T: Decodable>(_ type: T.Type, from text: String) -> T? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    static func mergingLegacy(
        index: SessionIndex,
        legacy: [SessionRow],
        agentId: String?,
        at: Date,
    ) -> SessionIndex {
        guard let indexJson = encode(index),
              let legacyJson = encode(legacy),
              let result = try? core.sessionDirectoryMergeLegacyJson(
                  indexJson: indexJson,
                  legacyJson: legacyJson,
                  agentId: agentId,
                  atReferenceSeconds: at.timeIntervalSinceReferenceDate,
              ),
              let merged = decode(SessionIndex.self, from: result)
        else { return index }
        return merged
    }

    static func applyingLegacyList(
        index: SessionIndex,
        legacy: [SessionRow],
        agentId: String?,
        at: Date,
    ) -> SessionIndex {
        guard let indexJson = encode(index),
              let legacyJson = encode(legacy),
              let result = try? core.sessionDirectoryApplyLegacyListJson(
                  indexJson: indexJson,
                  legacyJson: legacyJson,
                  agentId: agentId,
                  atReferenceSeconds: at.timeIntervalSinceReferenceDate,
              ),
              let applied = decode(SessionIndex.self, from: result)
        else { return index }
        return applied
    }

    static func archiving(
        sessionId: String,
        index: SessionIndex,
        at: Date,
    ) -> SessionIndex {
        guard let indexJson = encode(index),
              let result = try? core.sessionDirectoryArchiveJson(
                  sessionId: sessionId,
                  indexJson: indexJson,
                  atReferenceSeconds: at.timeIntervalSinceReferenceDate,
              ),
              let archived = decode(SessionIndex.self, from: result)
        else { return index }
        return archived
    }

    static func applyingCatalog(
        _ result: SessionCatalogResult,
        to index: SessionIndex,
        agentId: String?,
        at: Date,
    ) -> SessionIndex {
        guard let resultJson = encode(result),
              let indexJson = encode(index),
              let output = try? core.sessionDirectoryApplyCatalogJson(
                  resultJson: resultJson,
                  indexJson: indexJson,
                  agentId: agentId,
                  atReferenceSeconds: at.timeIntervalSinceReferenceDate,
              ),
              let applied = decode(SessionIndex.self, from: output)
        else { return index }
        return applied
    }

    static func scoped(
        sessions: [SessionRow],
        to engine: String?,
    ) -> [SessionRow] {
        guard let rowsJson = encode(sessions),
              let output = try? core.workspaceCatalogScopeSessionsJson(
                  rowsJson: rowsJson,
                  engine: engine,
              ),
              let scoped = decode([SessionRow].self, from: output)
        else { return sessions }
        return scoped
    }

    static func scoped(
        workspaces: [WorkspaceRow],
        to engine: String?,
    ) -> [WorkspaceRow] {
        guard let rowsJson = encode(workspaces),
              let output = try? core.workspaceCatalogScopeWorkspacesJson(
                  rowsJson: rowsJson,
                  engine: engine,
              ),
              let scoped = decode([WorkspaceRow].self, from: output)
        else { return workspaces }
        return scoped
    }

    static func mergingLegacyWorkspaceMembership(
        _ fresh: [WorkspaceRow],
        into current: [WorkspaceRow]?,
        listedSessionIds: Set<String>,
        retainedSessionIds: Set<String>,
    ) -> [WorkspaceRow] {
        guard let freshJson = encode(fresh),
              let currentJson = current.flatMap { encode($0) },
              let listedJson = encode(listedSessionIds.sorted()),
              let retainedJson = encode(retainedSessionIds.sorted()),
              let output = try? core.workspaceMergeLegacyMembershipJson(
                  freshJson: freshJson,
                  currentJson: currentJson,
                  listedJson: listedJson,
                  retainedJson: retainedJson,
              ),
              let merged = decode([WorkspaceRow].self, from: output)
        else { return fresh }
        return merged
    }
}

/// Applies legacy rows, archives, and catalog changes to one durable index.
public enum SessionDirectory {
    public static func mergingLegacy(
        _ legacy: [SessionRow],
        into index: SessionIndex,
        agentId: String?,
        at: Date = Date(),
    ) -> SessionIndex {
        SessionDirectoryCoreBridge.mergingLegacy(
            index: index,
            legacy: legacy,
            agentId: agentId,
            at: at,
        )
    }

    public static func applyingLegacyList(
        _ legacy: [SessionRow],
        to index: SessionIndex,
        agentId: String?,
        at: Date = Date(),
    ) -> SessionIndex {
        SessionDirectoryCoreBridge.applyingLegacyList(
            index: index,
            legacy: legacy,
            agentId: agentId,
            at: at,
        )
    }

    public static func archiving(
        sessionId: String,
        in index: SessionIndex,
        at: Date = Date(),
    ) -> SessionIndex {
        SessionDirectoryCoreBridge.archiving(
            sessionId: sessionId,
            index: index,
            at: at,
        )
    }

    public static func applyingCatalog(
        _ result: SessionCatalogResult,
        to index: SessionIndex,
        agentId: String?,
        at: Date = Date(),
    ) -> SessionIndex {
        SessionDirectoryCoreBridge.applyingCatalog(
            result,
            to: index,
            agentId: agentId,
            at: at,
        )
    }
}

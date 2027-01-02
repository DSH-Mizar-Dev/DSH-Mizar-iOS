import Foundation
import MizarKit

/// Typed adapter for the directory state machine owned by `MizarCore`.
///
/// The model keeps observable mirrors for SwiftUI; every mutation goes through
/// `SessionDirectoryCore` and is projected back from its snapshot.
@MainActor
final class AppDirectoryCore {
    struct Snapshot {
        let hostId: String
        let hostSessions: [SessionRow]
        let historicalHostSessions: [SessionRow]
        let titles: [String: String]
        let workspaces: [WorkspaceRow]?
        let overlayEntries: [StashSessionOverlayEntry]
        let sessions: [SessionRow]
        let catalogCursor: String?
        let updatedAt: Date?
        let sessionsKnown: Bool
        let hasStoredIndex: Bool
    }

    private let core = SessionDirectoryCore()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private func encode<T: Encodable>(_ value: T) -> String? {
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func decode<T: Decodable>(_ type: T.Type, from json: String) -> T? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private func convert(_ info: DirectorySnapshotInfo) -> Snapshot? {
        guard let hostRows = decode([SessionRow].self, from: info.hostRowsJson),
              let historicalRows = decode([SessionRow].self, from: info.historicalRowsJson),
              let titles = decode([String: String].self, from: info.titlesJson),
              let overlayEntries = decode(
                  [StashSessionOverlayEntry].self,
                  from: info.overlayEntriesJson,
              ),
              let sessions = decode([SessionRow].self, from: info.sessionsJson)
        else { return nil }
        let workspaces: [WorkspaceRow]?
        if let json = info.workspacesJson {
            guard let decoded = decode([WorkspaceRow].self, from: json) else { return nil }
            workspaces = decoded
        } else {
            workspaces = nil
        }
        return Snapshot(
            hostId: info.hostId,
            hostSessions: hostRows,
            historicalHostSessions: historicalRows,
            titles: titles,
            workspaces: workspaces,
            overlayEntries: overlayEntries,
            sessions: sessions,
            catalogCursor: info.catalogCursor,
            updatedAt: info.updatedAtReference.map {
                Date(timeIntervalSinceReferenceDate: $0)
            },
            sessionsKnown: info.sessionsKnown,
            hasStoredIndex: info.hasStoredIndex,
        )
    }

    func snapshot() -> Snapshot? {
        convert(core.snapshot())
    }

    func clearAll() -> Snapshot? {
        convert(core.clearAll())
    }

    func setScope(engine: String?, surface: String?) -> Snapshot? {
        convert(core.setScope(engine: engine, surface: surface))
    }

    func adoptIndex(_ index: SessionIndex) -> Snapshot? {
        guard let json = encode(index) else { return nil }
        return (try? core.adoptIndex(
            indexJson: json,
            nowReference: Date().timeIntervalSinceReferenceDate,
        )).flatMap(convert)
    }

    func currentIndex(hostId: String) -> SessionIndex {
        let now = Date().timeIntervalSinceReferenceDate
        guard let json = try? core.currentIndexJson(hostId: hostId, nowReference: now),
              let index = decode(SessionIndex.self, from: json) else {
            return SessionIndex(hostId: hostId)
        }
        return index
    }

    func setHostRows(_ rows: [SessionRow]) -> Snapshot? {
        guard let json = encode(rows) else { return nil }
        return (try? core.setHostRows(rowsJson: json)).flatMap(convert)
    }

    func setWorkspaces(_ rows: [WorkspaceRow]?) -> Snapshot? {
        let json = rows.flatMap(encode)
        return (try? core.setWorkspaces(rowsJson: json)).flatMap(convert)
    }

    func setTitle(sessionId: String, title: String) -> Snapshot? {
        convert(core.setTitle(sessionId: sessionId, title: title))
    }

    func mergeTitles(rows: [SessionRow]) -> Snapshot? {
        guard let json = encode(rows) else { return nil }
        return (try? core.mergeTitles(rowsJson: json)).flatMap(convert)
    }

    func setRunning(sessionId: String, running: Bool) -> Snapshot? {
        (try? core.setRunning(sessionId: sessionId, running: running)).flatMap(convert)
    }

    func setOverlay(
        _ entries: [StashSessionOverlayEntry],
        markSessionsKnown: Bool,
    ) -> Snapshot? {
        guard let json = encode(entries) else { return nil }
        return (try? core.setOverlay(
            entriesJson: json,
            markSessionsKnown: markSessionsKnown,
        )).flatMap(convert)
    }

    func setSessionsKnown(_ known: Bool) -> Snapshot? {
        convert(core.setSessionsKnown(known: known))
    }

    func setHasStoredIndex(_ has: Bool) -> Snapshot? {
        convert(core.setHasStoredIndex(has: has))
    }

    func noteWritten(updatedAt: Date) -> Snapshot? {
        convert(core.noteWritten(updatedAtReference: updatedAt.timeIntervalSinceReferenceDate))
    }

    func isLegacyScope(scopeKey: String) -> Bool {
        core.isLegacyScope(scopeKey: scopeKey)
    }

    func noteLegacyScope(scopeKey: String) {
        core.noteLegacyScope(scopeKey: scopeKey)
    }

    func beginRequest(scopeKey: String, hostId: String) -> CatalogRequestInfo {
        core.beginRequest(scopeKey: scopeKey, hostId: hostId)
    }

    func prepareCatalog(
        requestId: UInt64,
        currentScopeKey: String?,
        result: SessionCatalogResult,
        allowCursorAdvance: Bool,
    ) -> SessionIndex? {
        guard let json = encode(result) else { return nil }
        let decision = core.prepareCatalog(
            requestId: requestId,
            currentScopeKey: currentScopeKey,
            resultJson: json,
            allowCursorAdvance: allowCursorAdvance,
            nowReference: Date().timeIntervalSinceReferenceDate,
        )
        guard decision.grant else {
            core.rejectPrepared(requestId: requestId)
            return nil
        }
        return decode(SessionIndex.self, from: decision.indexJson)
    }

    func prepareLegacyList(
        requestId: UInt64,
        currentScopeKey: String?,
        items: [SessionRow],
        workspaceItems: [WorkspaceRow]?,
        workspacesComplete: Bool,
    ) -> SessionIndex? {
        guard let itemsJson = encode(items) else { return nil }
        let workspaceJson = workspaceItems.flatMap(encode)
        let decision = core.prepareLegacyList(
            requestId: requestId,
            currentScopeKey: currentScopeKey,
            itemsJson: itemsJson,
            workspaceItemsJson: workspaceJson,
            workspacesComplete: workspacesComplete,
            nowReference: Date().timeIntervalSinceReferenceDate,
        )
        guard decision.grant else {
            core.rejectPrepared(requestId: requestId)
            return nil
        }
        return decode(SessionIndex.self, from: decision.indexJson)
    }

    func rejectPrepared(requestId: UInt64) {
        core.rejectPrepared(requestId: requestId)
    }

    func commitPrepared(requestId: UInt64, currentScopeKey: String?) -> Snapshot? {
        core.commitPrepared(
            requestId: requestId,
            currentScopeKey: currentScopeKey,
        ).flatMap(convert)
    }
}

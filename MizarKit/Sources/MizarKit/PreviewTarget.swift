//
//  PreviewTarget.swift
//  MizarKit
//
//  What each session's preview page is showing.
//
//  The preview page belongs to the drawer, and the drawer outlives the session
//  whose conversation is in front of it: switching conversations, closing the
//  drawer, even relaunching the app all pass through the same page. The rule the
//  operator asked for is the simple one — come back to the page and it shows the
//  last file you opened *in this conversation* — so the answer has to be kept per
//  session rather than in the view's own state.
//
//  It is written to disk for the same reason the conversation cache is: a phone
//  that was killed in the background should not come back to an empty preview
//  page for a file it still has on disk.
//

import Foundation

/// One session's preview: which file, from which computer.
public struct PreviewTarget: Codable, Sendable, Equatable, Identifiable {
    /// The conversation it belongs to.
    public let sessionId: String
    /// The computer it was read from: the same path on another machine is
    /// another file, and the cache is keyed the same way.
    public let hostId: String
    /// The file itself.
    public let file: DeliveredFile

    public var path: String { file.path }
    public var name: String { file.name }
    public var detail: String? { file.detail }
    public var kind: PreviewKind { file.kind }

    public var id: String { "\(hostId)|\(sessionId)|\(path)" }

    public init(sessionId: String, hostId: String, file: DeliveredFile) {
        self.sessionId = sessionId
        self.hostId = hostId
        self.file = file
    }

    /// The cache key this target reads through.
    public var cacheKey: PreviewCacheKey {
        PreviewCacheKey(hostId: hostId, sessionId: sessionId, path: path)
    }
}

/// One file the operator opened in a session, newest view first in the store.
public struct PreviewHistoryItem: Codable, Sendable, Equatable, Identifiable {
    public let target: PreviewTarget
    public let viewedAt: Date

    public var id: String { target.id }

    public init(target: PreviewTarget, viewedAt: Date) {
        self.target = target
        self.viewedAt = viewedAt
    }
}

/// The preview history per session, kept across launches.
///
/// Each conversation keeps an ordered list, newest `viewedAt` first, capped at
/// 50. A file opened again moves to the front; it does not become a second row.
/// Clearing a session removes that list only. The bytes in ``FilePreviewCache``
/// stay where the settings screen manages them.
public actor PreviewHistoryStore {
    /// How many opens one session remembers.
    public static let limit = Int(PreviewHistoryCore().limit())

    private struct ItemJSON: Decodable {
        let sessionId: String
        let hostId: String
        let path: String
        let detail: String?
        let viewedAtMs: Int64
    }

    private let file: URL
    private let core = PreviewHistoryCore()
    private var loaded = false

    /// - Parameter directory: where to keep the index. Defaults to Application
    ///   Support, beside the cache it describes.
    public init(directory: URL? = nil) {
        file = (directory ?? PreviewStore.directory).appendingPathComponent("index.json")
    }

    /// What a session was last showing.
    public func last(for sessionId: String) -> PreviewTarget? {
        list(for: sessionId).first?.target
    }

    /// The session's opens, newest first.
    public func list(for sessionId: String) -> [PreviewHistoryItem] {
        ensureLoaded()
        let json = core.listJson(sessionId: sessionId)
        guard let data = json.data(using: .utf8),
              let rows = try? JSONDecoder().decode([ItemJSON].self, from: data) else {
            return []
        }
        return rows.map { row in
            PreviewHistoryItem(
                target: PreviewTarget(
                    sessionId: row.sessionId,
                    hostId: row.hostId,
                    file: DeliveredFile(path: row.path, detail: row.detail),
                ),
                viewedAt: Date(timeIntervalSince1970: Double(row.viewedAtMs) / 1000),
            )
        }
    }

    /// Record that a file was opened.
    public func remember(_ target: PreviewTarget, at date: Date = .now) {
        ensureLoaded()
        core.remember(
            sessionId: target.sessionId,
            hostId: target.hostId,
            path: target.path,
            detail: target.detail,
            viewedAtMs: Self.milliseconds(date),
        )
        write()
    }

    /// Drop one remembered open. The cached bytes are left alone.
    public func remove(id: String, in sessionId: String) {
        ensureLoaded()
        guard core.remove(id: id, sessionId: sessionId) else { return }
        write()
    }

    /// Forget one session's preview history.
    public func clear(sessionId: String) {
        forget(sessionId: sessionId)
    }

    /// Forget one session's preview, for a conversation that no longer exists.
    public func forget(sessionId: String) {
        ensureLoaded()
        guard core.clearSession(sessionId: sessionId) else { return }
        write()
    }

    /// Forget every session's preview history.
    public func forgetAll() {
        ensureLoaded()
        core.forgetAll()
        try? FileManager.default.removeItem(at: file)
    }

    private static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        if let decoded = try? decoder.decode([String: [PreviewHistoryItem]].self, from: data) {
            for (sessionId, items) in decoded {
                for item in items.reversed() {
                    core.remember(
                        sessionId: sessionId,
                        hostId: item.target.hostId,
                        path: item.target.path,
                        detail: item.target.detail,
                        viewedAtMs: Self.milliseconds(item.viewedAt),
                    )
                }
            }
            return
        }
        // A build that stored one target per session wrote `[String: PreviewTarget]`.
        if let legacy = try? decoder.decode([String: PreviewTarget].self, from: data) {
            for (sessionId, target) in legacy {
                core.remember(
                    sessionId: sessionId,
                    hostId: target.hostId,
                    path: target.path,
                    detail: target.detail,
                    viewedAtMs: Self.milliseconds(.distantPast),
                )
            }
            write()
        }
    }

    private func write() {
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true,
            )
            let map = core.mapForSessionsJson(sessionIds: core.sessionIds())
            guard let data = map.data(using: .utf8) else { return }
            try data.write(to: file, options: .atomic)
        } catch {
            // An index that cannot be written is an index that does not exist,
            // not a failure the operator should see: the preview still works,
            // it just will not be remembered across launches.
        }
    }
}

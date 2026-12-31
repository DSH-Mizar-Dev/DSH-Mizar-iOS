//
//  SessionFiles.swift
//  MizarKit
//
//  One session's own files: what it delivered, what it wrote or edited, and
//  what the operator has already opened. The page that draws them is a view;
//  the decisions that would be wrong — which path is the same file, which row
//  wins, which history item is still on disk — live here as values.
//

import Foundation

/// One file this session produced or changed.
public struct SessionOutputFile: Identifiable, Equatable, Sendable {
    /// Normalized path, or a fallback key when a legacy host named only a basename.
    public let id: String
    /// The best known path for display.
    public let path: String
    /// A path `file.stat` / `file.read` can ask for.
    ///
    /// `nil` only for a basename-only modified action that matched neither a
    /// delivered file nor a single git path.
    public let previewPath: String?
    public let fileName: String
    public let directory: String?
    public let kind: PreviewKind
    public let delivered: DeliveredFile?
    public let isModified: Bool
    public let isCreated: Bool
    public let addedLines: Int
    public let deletedLines: Int
    public let latestTurn: Int?

    public var isDelivered: Bool { delivered != nil }
    public var detail: String? { delivered?.detail }

    public init(
        id: String,
        path: String,
        previewPath: String?,
        fileName: String,
        directory: String?,
        kind: PreviewKind,
        delivered: DeliveredFile?,
        isModified: Bool,
        isCreated: Bool,
        addedLines: Int,
        deletedLines: Int,
        latestTurn: Int?,
    ) {
        self.id = id
        self.path = path
        self.previewPath = previewPath
        self.fileName = fileName
        self.directory = directory
        self.kind = kind
        self.delivered = delivered
        self.isModified = isModified
        self.isCreated = isCreated
        self.addedLines = addedLines
        self.deletedLines = deletedLines
        self.latestTurn = latestTurn
    }
}

/// One remembered preview, plus whether its bytes are still on this phone.
public struct SessionPreviewRecord: Identifiable, Equatable, Sendable {
    public let item: PreviewHistoryItem
    public let isCachedOffline: Bool

    public var id: String { item.id }

    public init(item: PreviewHistoryItem, isCachedOffline: Bool) {
        self.item = item
        self.isCachedOffline = isCachedOffline
    }
}

/// The files page's model: outputs first, then the preview history.
public struct SessionFilesSnapshot: Equatable, Sendable {
    public let outputs: [SessionOutputFile]
    public let previewHistory: [SessionPreviewRecord]

    public init(outputs: [SessionOutputFile], previewHistory: [SessionPreviewRecord]) {
        self.outputs = outputs
        self.previewHistory = previewHistory
    }

    public static let empty = SessionFilesSnapshot(outputs: [], previewHistory: [])

    public var deliveredOutputs: [SessionOutputFile] { outputs.filter(\.isDelivered) }
    public var modifiedOutputs: [SessionOutputFile] {
        outputs.filter { $0.isModified || $0.isCreated }
    }

    public var deliveredCount: Int { deliveredOutputs.count }
    public var modifiedCount: Int { modifiedOutputs.count }
    public var previewCount: Int { previewHistory.count }
}

/// Pure folding of a session's turns, narrative, and preview history.
///
/// The folding rules live in `MizarCore` (`mizar-session`). The shell keeps the
/// public models and encodes them into the kernel's JSON inputs.
public enum SessionFilesAggregator {
    private static let core = CoreHandle()

    private struct DeliveredJSON: Decodable {
        let path: String
        let detail: String?
    }

    private struct OutputJSON: Decodable {
        let id: String
        let path: String
        let previewPath: String?
        let fileName: String
        let directory: String?
        let kind: String
        let delivered: DeliveredJSON?
        let isModified: Bool
        let isCreated: Bool
        let addedLines: Int
        let deletedLines: Int
        let latestTurn: Int?
    }

    /// A path the phone can compare across a delivered card, a narrative action,
    /// and a git entry.
    public static func normalizePath(_ raw: String, workspaceRoot: String? = nil) -> String {
        core.filesNormalizePath(raw: raw, workspaceRoot: workspaceRoot)
    }

    /// The git entry a preview path names, when it names one.
    public static func matchGitPath(
        _ previewPath: String,
        in entries: [WorkspaceGitFileEntry],
        workspaceRoot: String? = nil,
    ) -> WorkspaceGitFileEntry? {
        guard let data = try? JSONEncoder().encode(entries.map(\.path)),
              let json = String(data: data, encoding: .utf8),
              let index = try? core.filesMatchGitIndex(
                  previewPath: previewPath,
                  entriesJson: json,
                  workspaceRoot: workspaceRoot,
              ),
              index >= 0, Int(index) < entries.count else { return nil }
        return entries[Int(index)]
    }

    /// Fold one session into the files page's snapshot.
    public static func aggregate(
        turns: [ConversationTurn],
        narrative: NarrativeState?,
        previewHistory: [PreviewHistoryItem],
        cachedIds: Set<String>,
        workspaceRoot: String? = nil,
        gitPaths: [String] = [],
    ) -> SessionFilesSnapshot {
        let turnValues: [JSONValue] = turns.map { turn in
            .object([
                "turn": turn.turn.map { .integer(Int64($0)) } ?? .null,
                "lastTurn": turn.lastTurn.map { .integer(Int64($0)) } ?? .null,
                "files": .array(turn.files.map { file in
                    .object([
                        "path": .string(file.path),
                        "detail": file.detail.map { .string($0) } ?? .null,
                    ])
                }),
            ])
        }
        let encoder = JSONEncoder()
        guard let turnsData = try? encoder.encode(turnValues),
              let turnsJson = String(data: turnsData, encoding: .utf8),
              let gitData = try? encoder.encode(gitPaths),
              let gitJson = String(data: gitData, encoding: .utf8) else {
            return SessionFilesSnapshot(outputs: [], previewHistory: previewHistory.map {
                SessionPreviewRecord(item: $0, isCachedOffline: cachedIds.contains($0.id))
            })
        }
        let narrativeJson: String
        if let narrative,
           let data = try? encoder.encode(narrative.segments),
           let text = String(data: data, encoding: .utf8) {
            narrativeJson = text
        } else {
            narrativeJson = "null"
        }
        let outputsJson = (try? core.filesAggregateOutputsJson(
            turnsJson: turnsJson,
            narrativeJson: narrativeJson,
            workspaceRoot: workspaceRoot,
            gitPathsJson: gitJson,
        )) ?? "[]"
        let outputs: [SessionOutputFile]
        if let data = outputsJson.data(using: .utf8),
           let rows = try? JSONDecoder().decode([OutputJSON].self, from: data) {
            outputs = rows.map { row in
                SessionOutputFile(
                    id: row.id,
                    path: row.path,
                    previewPath: row.previewPath,
                    fileName: row.fileName,
                    directory: row.directory,
                    kind: PreviewKind(rawValue: row.kind) ?? .other,
                    delivered: row.delivered.map { DeliveredFile(path: $0.path, detail: $0.detail) },
                    isModified: row.isModified,
                    isCreated: row.isCreated,
                    addedLines: row.addedLines,
                    deletedLines: row.deletedLines,
                    latestTurn: row.latestTurn,
                )
            }
        } else {
            outputs = []
        }
        let history = previewHistory.map { item in
            SessionPreviewRecord(item: item, isCachedOffline: cachedIds.contains(item.id))
        }
        return SessionFilesSnapshot(outputs: outputs, previewHistory: history)
    }
}

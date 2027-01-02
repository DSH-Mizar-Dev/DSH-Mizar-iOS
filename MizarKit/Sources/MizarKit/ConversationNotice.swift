//
//  ConversationNotice.swift
//  MizarKit
//
//  A few events about the conversation itself arrive as `notice` records.
//  The phone draws a centred rule for exactly four of them: compaction
//  starting, compaction finished, a model change, and a reasoning-effort
//  change. Everything else — synthetic messages, background jobs, subagent
//  settlements, working-directory notes — is classified and then dropped.
//

import Foundation

/// What a `notice` record is about.
public enum ConversationNoticeKind: Sendable, Equatable {
    /// Compaction is in flight. Drawn until a later result retires it.
    case compacting
    /// The host abandoned an in-flight compaction. Never drawn; it only
    /// retires an earlier ``compacting`` line.
    case compactionCancelled
    /// History was replaced by a summary.
    case compacted
    /// The session's model changed.
    case modelChanged(model: String)
    /// The session's reasoning effort changed.
    case effortChanged(effort: String)
    /// Model and reasoning effort changed together.
    case modelAndEffortChanged(model: String, effort: String)
    /// Anything the stream must not draw as a rule.
    case other

    /// The family used when neighbouring notices fold.
    public enum Category: Sendable, Equatable {
        case compaction
        case model
        case effort
        case other
    }

    public var category: Category {
        switch self {
        case .compacting, .compactionCancelled, .compacted:
            .compaction
        case .modelChanged, .modelAndEffortChanged:
            .model
        case .effortChanged:
            .effort
        case .other:
            .other
        }
    }
}

/// Classify the harness's notice text.
///
/// The host's projection keeps only `data.text`. These prefixes are the
/// stable part of the four rules the stream is allowed to draw. An
/// unrecognised text is ``ConversationNoticeKind/other`` and is not drawn.
public enum ConversationNoticeClassifier {
    /// A turn body is re-evaluated many times while the page lays out.
    /// Classification lives in `MizarCore`; the cache keeps the FFI off the
    /// render path for repeated notice text.
    private final class CachedKind {
        let kind: ConversationNoticeKind
        init(_ kind: ConversationNoticeKind) { self.kind = kind }
    }

    nonisolated(unsafe) private static let cache: NSCache<NSString, CachedKind> = {
        let cache = NSCache<NSString, CachedKind>()
        cache.countLimit = 2048
        return cache
    }()

    public static func kind(of text: String) -> ConversationNoticeKind {
        let key = text as NSString
        if let cached = cache.object(forKey: key) { return cached.kind }
        let kind = map(CoreHandle().noticeClassify(text: text))
        cache.setObject(CachedKind(kind), forKey: key)
        return kind
    }

    /// Drop a leading `provider/` segment and the quotes a sentence wraps
    /// around a model id. `opencode-go/deepseek-v4` becomes `deepseek-v4`.
    public static func cleanModelName(_ raw: String) -> String {
        CoreHandle().noticeCleanModelName(raw: raw)
    }

    /// Canonical effort token. Unknown levels pass through trimmed.
    public static func normalizedEffort(_ raw: String) -> String {
        CoreHandle().noticeNormalizedEffort(raw: raw)
    }

    private static func map(_ kind: NoticeKind) -> ConversationNoticeKind {
        switch kind {
        case .compacting: return .compacting
        case .compactionCancelled: return .compactionCancelled
        case .compacted: return .compacted
        case .modelChanged(let model): return .modelChanged(model: model)
        case .effortChanged(let effort): return .effortChanged(effort: effort)
        case .modelAndEffortChanged(let model, let effort):
            return .modelAndEffortChanged(model: model, effort: effort)
        case .other: return .other
        }
    }
}

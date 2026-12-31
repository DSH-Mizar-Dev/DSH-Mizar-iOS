//
//  NarrativeReducer.swift
//  MizarKit
//
//  Pure narrative reductions: dance-B partitioning, same-target grouping,
//  live event application, and which segment hangs under which prompt.
//

import Foundation

/// Dance B and the lightweight same-target merge.
public enum NarrativeFlow {
    /// Short actions that finish inside this window keep their original order.
    public static let batchWindowMs: Int64 = 150

    /// Split settled rows from the ones still running.
    ///
    /// Settled rows stay above, in completion order. A burst of short actions
    /// that finish together keeps the order they appeared in, so the list does
    /// not jump. Running rows stay at the bottom, oldest start first.
    public static func partition(_ items: [NarrativeAction]) -> NarrativeFlowPartition {
        NarrativeCoreBridge.partition(items)
    }

    /// Fold repeated trivial work on one target into a single `.group`.
    ///
    /// Server-built groups, remote rows and sub-agent rows are left alone.
    /// Two inputs produce the same groups: the first child's index is where
    /// the group sits, and children keep their original order.
    public static func coalesce(_ items: [NarrativeAction]) -> [NarrativeAction] {
        NarrativeCoreBridge.coalesce(items)
    }

    /// Group, then partition. The order the drawer draws.
    public static func present(_ items: [NarrativeAction]) -> NarrativeFlowPartition {
        NarrativeCoreBridge.present(items)
    }

    /// One item the turn layout can place without knowing how it is drawn.
    public struct NarrativeTurnLayoutItem: Sendable, Equatable {
        public enum Role: Sendable, Equatable {
            case user
            case assistant
            case other
        }

        public var id: String
        public var seq: Int?
        public var role: Role

        public init(id: String, seq: Int?, role: Role) {
            self.id = id
            self.seq = seq
            self.role = role
        }
    }

    /// Reading order of one turn: user bubbles, the process row under each, then the answer.
    public struct NarrativeTurnLayout: Sendable, Equatable {
        public enum Row: Sendable, Equatable {
            case item(id: String)
            case narrative(id: String, segmentIds: [String])
        }

        public var rows: [Row]
        /// Every segment that belongs to this turn, including one not yet given its own row.
        public var ownedSegmentIds: Set<String>

        public init(rows: [Row], ownedSegmentIds: Set<String>) {
            self.rows = rows
            self.ownedSegmentIds = ownedSegmentIds
        }
    }

    /// One rendered entry used to decide which persisted and streamed answer to show.
    public enum AssistantContentEntry: Sendable, Equatable {
        case user
        case message(id: String, seq: Int?, text: String)
        case segment(TurnNarrativeSegment, answerText: String?)
    }

    /// Exact per-entry suppression decisions for a turn's assistant content.
    public struct AssistantContentVisibility: Sendable, Equatable {
        public var hiddenMessageIds: Set<String>
        public var hiddenAnswerSegmentIds: Set<String>

        public init(hiddenMessageIds: Set<String>, hiddenAnswerSegmentIds: Set<String>) {
            self.hiddenMessageIds = hiddenMessageIds
            self.hiddenAnswerSegmentIds = hiddenAnswerSegmentIds
        }
    }

    /// Suppress only the history item replaced by a segment answer, never all history for a turn.
    public static func assistantContentVisibility(
        in entries: [AssistantContentEntry],
        defendedTruncatedSegmentIds: Set<String> = [],
    ) -> AssistantContentVisibility {
        NarrativeCoreBridge.assistantContentVisibility(
            in: entries,
            defendedTruncatedSegmentIds: defendedTruncatedSegmentIds,
        )
    }



    /// Place each process row under the user bubble it belongs to, and never after the answer.
    ///
    /// Turn numbers win over log positions. A segment whose turn differs is not
    /// this turn's, even when a `Double`-rounded `orderSeq` puts its anchor
    /// inside this turn's window. A segment whose turn matches stays here even
    /// when the cached `orderSeq` or user `seq` was rounded upward past the
    /// anchor. Segments that still have no turn number keep the seq window,
    /// and the first user bubble's lower bound is the lesser of the turn start
    /// and that bubble's seq so a TurnStart anchor is not left over.
    ///
    /// Anything that belongs and was not placed under a bubble is inserted at
    /// the last user bubble's process slot, which is before that bubble's answer.
    public static func layoutTurn(
        turnNumber: Int?,
        orderSeq: Int?,
        items: [NarrativeTurnLayoutItem],
        segments: [TurnNarrativeSegment],
        nextAnchorSeq: Int?,
        claimsUnanchoredTail: Bool,
        turnStartedAt: Date?,
        isNoticeOnly: Bool,
    ) -> NarrativeTurnLayout {
        NarrativeCoreBridge.layoutTurn(
            turnNumber: turnNumber,
            orderSeq: orderSeq,
            items: items,
            segments: segments,
            nextAnchorSeq: nextAnchorSeq,
            claimsUnanchoredTail: claimsUnanchoredTail,
            turnStartedAt: turnStartedAt,
            isNoticeOnly: isNoticeOnly,
        )
    }

    private struct TurnTimelineEntry {
        enum Content {
            case item(String)
            case segment(TurnNarrativeSegment)
        }

        var seq: Int?
        var order: Int
        var content: Content

        static func precedes(_ lhs: TurnTimelineEntry, _ rhs: TurnTimelineEntry) -> Bool {
            switch (lhs.seq, rhs.seq) {
            case let (left?, right?) where left != right:
                return left < right
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            default:
                switch (lhs.content, rhs.content) {
                case (.segment, .item):
                    return true
                case (.item, .segment):
                    return false
                case (.segment(let left), .segment(let right)):
                    return TurnNarrativeSegment.readingOrder(left, right)
                case (.item, .item):
                    return lhs.order < rhs.order
                }
            }
        }
    }

    /// Segments that belong between this prompt and the next one.
    public static func segments(
        anchorSeq: Int?,
        nextAnchorSeq: Int?,
        in segments: [TurnNarrativeSegment],
    ) -> [TurnNarrativeSegment] {
        NarrativeCoreBridge.segments(
            anchorSeq: anchorSeq,
            nextAnchorSeq: nextAnchorSeq,
            in: segments,
        )
    }

    /// Merge two narrative lists. A segment id in `fresh` replaces the cached copy.
    ///
    /// `nil` on both sides stays `nil`. The rule lives in `Mizar-Core`.
    public static func union(
        _ cached: [TurnNarrativeSegment]?,
        _ fresh: [TurnNarrativeSegment]?,
    ) -> [TurnNarrativeSegment]? {
        NarrativeCoreBridge.union(cached, fresh)
    }

    /// Whether `narrativeText` is a truncated mid-stream prefix of a longer completed `historyText`.
    public static func isTruncatedPrefix(_ narrativeText: String, of historyText: String) -> Bool {
        NarrativeCoreBridge.isTruncatedPrefix(narrativeText, of: historyText)
    }

    /// Whether an unanchored (`anchorSeq == nil`) segment legitimately belongs to the tail turn.
    public static func claimsUnanchored(
        _ segment: TurnNarrativeSegment,
        forTurn turnNumber: Int?,
        turnStartedAt: Date?,
    ) -> Bool {
        NarrativeCoreBridge.claimsUnanchored(
            segment,
            forTurn: turnNumber,
            turnStartedAt: turnStartedAt,
        )
    }

    /// Whether the narrative state genuinely represents live in-flight work for the session.
    public static func isSessionLive(
        _ state: NarrativeState,
        latestTurn: ConversationTurn?,
        sessionRunning: Bool?,
    ) -> Bool {
        NarrativeCoreBridge.isSessionLive(
            state,
            latestTurn: latestTurn,
            sessionRunning: sessionRunning,
        )
    }

}

/// Applies narrative events onto one session.
public struct NarrativeStore: Sendable, Equatable {
    public private(set) var state: NarrativeState

    public init(state: NarrativeState) {
        self.state = state
    }

    public init(sessionId: String) {
        self.state = NarrativeState(sessionId: sessionId)
    }

    public mutating func apply(_ event: NarrativeEvent) {
        state = NarrativeReducer.reduce(state, event)
    }

    /// A dropped link keeps the list and says the row is interrupted.
    public mutating func markLinkInterrupted(focus: String) {
        state = NarrativeReducer.markLinkInterrupted(state, focus: focus)
    }
}

/// The pure event rules, executed in `Mizar-Core`.
public enum NarrativeReducer {
    public static func reduce(_ state: NarrativeState, _ event: NarrativeEvent) -> NarrativeState {
        NarrativeCoreBridge.reduce(state, event)
    }

    /// Decode one server event, or `nil` when the name is not a narrative event.
    public static func decode(name: String, data: JSONValue) -> NarrativeEvent? {
        NarrativeCoreBridge.decode(name: name, data: data)
    }

    public static func markLinkInterrupted(_ state: NarrativeState, focus: String) -> NarrativeState {
        NarrativeCoreBridge.markLinkInterrupted(state, focus: focus)
    }
}

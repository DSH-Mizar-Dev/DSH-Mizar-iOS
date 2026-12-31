import Foundation

/// Narrative event reduction, merging, and liveness run in the Rust core.
///
/// The app still owns the observable `NarrativeState` dictionary so SwiftUI sees
/// changes, but every rule that decides what an event does to that state lives
/// in `MizarCore`. The JSON shapes are the 1.0.4 cache shapes.
enum NarrativeCoreBridge {
    private static let core = CoreHandle()
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    private struct TaggedEvent<Payload: Encodable>: Encodable {
        let kind: String
        let event: Payload
    }

    private struct TaggedEventKind: Decodable {
        let kind: String
    }

    /// Decode one `narrative.update` / `narrative.answer` push.
    ///
    /// An unknown event name or malformed payload returns `nil`, so the caller
    /// ignores it rather than tearing down the connection.
    static func decode(name: String, data: JSONValue) -> NarrativeEvent? {
        guard let json = encode(data) else { return nil }
        let tagged = core.narrativeDecodeEventJson(name: name, dataJson: json)
        guard !tagged.isEmpty else { return nil }
        return decodeEvent(tagged)
    }

    /// Fold one event into the session state.
    static func reduce(_ state: NarrativeState, _ event: NarrativeEvent) -> NarrativeState {
        guard let stateJson = encode(state),
              let eventJson = encodeEvent(event),
              let reducedJson = try? core.narrativeReduceJson(
                  stateJson: stateJson,
                  eventJson: eventJson,
              ),
              let reduced = decode(NarrativeState.self, from: reducedJson) else {
            return state
        }
        return reduced
    }

    /// Keep the rows but mark live ones interrupted after the link drops.
    static func markLinkInterrupted(_ state: NarrativeState, focus: String) -> NarrativeState {
        guard let stateJson = encode(state),
              let nextJson = try? core.narrativeMarkLinkInterruptedJson(
                  stateJson: stateJson,
                  focus: focus,
              ),
              let next = decode(NarrativeState.self, from: nextJson) else {
            return state
        }
        return next
    }

    /// Merge two segment lists; a segment id in `fresh` replaces the cached copy.
    static func union(
        _ cached: [TurnNarrativeSegment]?,
        _ fresh: [TurnNarrativeSegment]?,
    ) -> [TurnNarrativeSegment]? {
        let cachedJson = encodeOptionalSegments(cached)
        let freshJson = encodeOptionalSegments(fresh)
        guard let mergedJson = try? core.narrativeUnionJson(
            cachedJson: cachedJson,
            freshJson: freshJson,
        ) else {
            return fresh ?? cached
        }
        if mergedJson == "null" { return nil }
        return decode([TurnNarrativeSegment].self, from: mergedJson) ?? (fresh ?? cached)
    }

    /// Whether the state still has genuine in-flight work for the session.
    static func isSessionLive(
        _ state: NarrativeState,
        latestTurn: ConversationTurn?,
        sessionRunning: Bool?,
    ) -> Bool {
        guard let stateJson = encode(state) else { return false }
        let turn = latestTurn.map { turn -> NarrativeTurnRef in
            let items = turn.prompts + turn.steps
            return NarrativeTurnRef(
                turn: turn.turn.map(Int64.init),
                lastTurn: turn.lastTurn.map(Int64.init),
                endedAtMs: turn.endedAt.map {
                    Int64(($0.timeIntervalSince1970 * 1000).rounded())
                },
                endInferred: turn.endInferred,
                firstSeq: turn.firstSeq.map(Int64.init),
                endSeq: turn.endSeq.map(Int64.init),
                itemSeqs: items.compactMap { $0.seq.map(Int64.init) },
            )
        }
        return (try? core.narrativeIsSessionLive(
            stateJson: stateJson,
            latestTurn: turn,
            sessionRunning: sessionRunning,
        )) ?? false
    }

    // MARK: - Flow

    struct PartitionJSON: Decodable {
        let completedFlow: [NarrativeAction]
        let activeCluster: [NarrativeAction]
    }

    static func partition(_ items: [NarrativeAction]) -> NarrativeFlowPartition {
        guard let json = encode(items),
              let text = try? core.narrativePartitionJson(itemsJson: json),
              let decoded = decode(PartitionJSON.self, from: text) else {
            return NarrativeFlowPartition(completedFlow: [], activeCluster: [])
        }
        return NarrativeFlowPartition(
            completedFlow: decoded.completedFlow,
            activeCluster: decoded.activeCluster,
        )
    }

    static func coalesce(_ items: [NarrativeAction]) -> [NarrativeAction] {
        guard let json = encode(items),
              let text = try? core.narrativeCoalesceJson(itemsJson: json),
              let decoded = decode([NarrativeAction].self, from: text) else {
            return []
        }
        return decoded
    }

    static func present(_ items: [NarrativeAction]) -> NarrativeFlowPartition {
        guard let json = encode(items),
              let text = try? core.narrativePresentJson(itemsJson: json),
              let decoded = decode(PartitionJSON.self, from: text) else {
            return NarrativeFlowPartition(completedFlow: [], activeCluster: [])
        }
        return NarrativeFlowPartition(
            completedFlow: decoded.completedFlow,
            activeCluster: decoded.activeCluster,
        )
    }

    private struct LayoutRowJSON: Decodable {
        let kind: String
        let id: String
        let segmentIds: [String]?
    }

    private struct LayoutJSON: Decodable {
        let rows: [LayoutRowJSON]
        let ownedSegmentIds: [String]
    }

    static func layoutTurn(
        turnNumber: Int?,
        orderSeq: Int?,
        items: [NarrativeFlow.NarrativeTurnLayoutItem],
        segments: [TurnNarrativeSegment],
        nextAnchorSeq: Int?,
        claimsUnanchoredTail: Bool,
        turnStartedAt: Date?,
        isNoticeOnly: Bool,
    ) -> NarrativeFlow.NarrativeTurnLayout {
        let encodedItems = items.map { item -> JSONValue in
            let role: String
            switch item.role {
            case .user: role = "user"
            case .assistant: role = "assistant"
            case .other: role = "other"
            }
            return .object([
                "id": .string(item.id),
                "seq": item.seq.map { .integer(Int64($0)) } ?? .null,
                "role": .string(role),
            ])
        }
        guard let itemsJson = encode(encodedItems),
              let segmentsJson = encode(segments),
              let text = try? core.narrativeLayoutTurnJson(
                  itemsJson: itemsJson,
                  segmentsJson: segmentsJson,
                  turnNumber: turnNumber.map(Int64.init),
                  orderSeq: orderSeq.map(Int64.init),
                  nextAnchorSeq: nextAnchorSeq.map(Int64.init),
                  claimsUnanchoredTail: claimsUnanchoredTail,
                  turnStartedAtMs: turnStartedAt.map {
                      Int64(($0.timeIntervalSince1970 * 1000).rounded())
                  },
                  isNoticeOnly: isNoticeOnly,
              ),
              let decoded = decode(LayoutJSON.self, from: text) else {
            return NarrativeFlow.NarrativeTurnLayout(rows: [], ownedSegmentIds: [])
        }
        let rows = decoded.rows.map { row -> NarrativeFlow.NarrativeTurnLayout.Row in
            if row.kind == "narrative" {
                return .narrative(id: row.id, segmentIds: row.segmentIds ?? [])
            }
            return .item(id: row.id)
        }
        return NarrativeFlow.NarrativeTurnLayout(
            rows: rows,
            ownedSegmentIds: Set(decoded.ownedSegmentIds),
        )
    }

    private struct VisibilityJSON: Decodable {
        let hiddenMessageIds: [String]
        let hiddenAnswerSegmentIds: [String]
    }

    static func assistantContentVisibility(
        in entries: [NarrativeFlow.AssistantContentEntry],
        defendedTruncatedSegmentIds: Set<String>,
    ) -> NarrativeFlow.AssistantContentVisibility {
        var encoded: [JSONValue] = []
        encoded.reserveCapacity(entries.count)
        for entry in entries {
            switch entry {
            case .user:
                encoded.append(.object(["kind": .string("user")]))
            case .message(let id, let seq, let text):
                encoded.append(.object([
                    "kind": .string("message"),
                    "id": .string(id),
                    "seq": seq.map { .integer(Int64($0)) } ?? .null,
                    "text": .string(text),
                ]))
            case .segment(let segment, let answerText):
                guard let segmentValue = jsonValue(segment) else {
                    return NarrativeFlow.AssistantContentVisibility(
                        hiddenMessageIds: [],
                        hiddenAnswerSegmentIds: [],
                    )
                }
                encoded.append(.object([
                    "kind": .string("segment"),
                    "segment": segmentValue,
                    "answerText": answerText.map { .string($0) } ?? .null,
                ]))
            }
        }
        guard let entriesJson = encode(encoded),
              let defendedJson = encode(Array(defendedTruncatedSegmentIds).sorted()),
              let text = try? core.narrativeAssistantVisibilityJson(
                  entriesJson: entriesJson,
                  defendedIdsJson: defendedJson,
              ),
              let decoded = decode(VisibilityJSON.self, from: text) else {
            return NarrativeFlow.AssistantContentVisibility(
                hiddenMessageIds: [],
                hiddenAnswerSegmentIds: [],
            )
        }
        return NarrativeFlow.AssistantContentVisibility(
            hiddenMessageIds: Set(decoded.hiddenMessageIds),
            hiddenAnswerSegmentIds: Set(decoded.hiddenAnswerSegmentIds),
        )
    }

    static func segments(
        anchorSeq: Int?,
        nextAnchorSeq: Int?,
        in segments: [TurnNarrativeSegment],
    ) -> [TurnNarrativeSegment] {
        guard let json = encode(segments),
              let text = try? core.narrativeSegmentsJson(
                  anchorSeq: anchorSeq.map(Int64.init),
                  nextAnchorSeq: nextAnchorSeq.map(Int64.init),
                  allJson: json,
              ),
              let decoded = decode([TurnNarrativeSegment].self, from: text) else {
            return []
        }
        return decoded
    }

    static func isTruncatedPrefix(_ narrativeText: String, of historyText: String) -> Bool {
        core.narrativeIsTruncatedPrefix(
            narrativeText: narrativeText,
            historyText: historyText,
        )
    }

    static func claimsUnanchored(
        _ segment: TurnNarrativeSegment,
        forTurn turnNumber: Int?,
        turnStartedAt: Date?,
    ) -> Bool {
        guard let json = encode(segment),
              let result = try? core.narrativeClaimsUnanchored(
                  segmentJson: json,
                  turnNumber: turnNumber.map(Int64.init),
                  turnStartedAtMs: turnStartedAt.map {
                      Int64(($0.timeIntervalSince1970 * 1000).rounded())
                  },
              ) else {
            return false
        }
        return result
    }

    private static func jsonValue<T: Encodable>(_ value: T) -> JSONValue? {
        guard let data = try? encoder.encode(value) else { return nil }
        return try? decoder.decode(JSONValue.self, from: data)
    }

    private static func encode<T: Encodable>(_ value: T) -> String? {
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func encodeOptionalSegments(_ segments: [TurnNarrativeSegment]?) -> String {
        guard let segments else { return "null" }
        return encode(segments) ?? "null"
    }

    private static func encodeEvent(_ event: NarrativeEvent) -> String? {
        switch event {
        case .update(let update):
            return encode(TaggedEvent(kind: "update", event: update))
        case .answer(let answer):
            return encode(TaggedEvent(kind: "answer", event: answer))
        case .snapshot(let snapshot):
            return encode(TaggedEvent(kind: "snapshot", event: snapshot))
        }
    }

    private static func decodeEvent(_ taggedJson: String) -> NarrativeEvent? {
        guard let kind = decode(TaggedEventKind.self, from: taggedJson) else { return nil }
        switch kind.kind {
        case "update":
            return decode(Envelope<NarrativeUpdateEvent>.self, from: taggedJson)
                .map { .update($0.event) }
        case "answer":
            return decode(Envelope<NarrativeAnswerEvent>.self, from: taggedJson)
                .map { .answer($0.event) }
        case "snapshot":
            return decode(Envelope<SessionNarrativeSnapshot>.self, from: taggedJson)
                .map { .snapshot($0.event) }
        default:
            return nil
        }
    }

    private struct Envelope<Payload: Decodable>: Decodable {
        let kind: String
        let event: Payload
    }

    private static func decode<Payload: Decodable>(
        _ type: Payload.Type,
        from text: String,
    ) -> Payload? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? decoder.decode(type, from: data)
    }
}

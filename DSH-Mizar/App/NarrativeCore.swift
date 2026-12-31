import Foundation
import MizarKit

/// Narrative event reduction, merging, and liveness run in the Rust core.
///
/// The app still owns the observable `NarrativeState` dictionary so SwiftUI sees
/// changes, but every rule that decides what an event does to that state lives
/// in `MizarCore`. The JSON shapes are the 1.0.4 cache shapes.
enum NarrativeCore {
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

    private struct TaggedEventValue: Decodable {
        let kind: String
        let event: JSONValue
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

import Foundation
import MizarKit

/// The app-side names for the narrative rules, which live in `Mizar-Core`.
enum NarrativeCore {
    static func decode(name: String, data: JSONValue) -> NarrativeEvent? {
        NarrativeReducer.decode(name: name, data: data)
    }

    static func reduce(_ state: NarrativeState, _ event: NarrativeEvent) -> NarrativeState {
        NarrativeReducer.reduce(state, event)
    }

    static func markLinkInterrupted(_ state: NarrativeState, focus: String) -> NarrativeState {
        NarrativeReducer.markLinkInterrupted(state, focus: focus)
    }

    static func union(
        _ cached: [TurnNarrativeSegment]?,
        _ fresh: [TurnNarrativeSegment]?,
    ) -> [TurnNarrativeSegment]? {
        NarrativeFlow.union(cached, fresh)
    }

    static func isSessionLive(
        _ state: NarrativeState,
        latestTurn: ConversationTurn?,
        sessionRunning: Bool?,
    ) -> Bool {
        NarrativeFlow.isSessionLive(state, latestTurn: latestTurn, sessionRunning: sessionRunning)
    }
}

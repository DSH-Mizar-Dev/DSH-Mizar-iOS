import Foundation

/// Thin Swift boundary for the conversation grouping and merge rules owned by
/// Mizar-Core.
///
/// Dates travel as JSON's default seconds-since-reference-date numbers, the
/// same shape the on-disk conversation cache already uses.
enum ConversationCoreBridge {
    private static func encode<T: Encodable>(_ value: T) -> String? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from text: String) -> T? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func items(from records: [SessionRecord]) -> [ConversationItem] {
        let payloads = records.map(\.payload)
        guard let input = encode(JSONValue.array(payloads)),
              let output = try? CoreHandle().conversationItemsJson(recordsJson: input),
              let items = decode([ConversationItem].self, from: output)
        else { return [] }
        return items
    }

    static func turns(from result: SessionMessagesResult) -> [ConversationTurn] {
        let object = JSONValue.object([
            "records": .array(result.records.map(\.payload)),
        ])
        guard let input = encode(object),
              let output = try? CoreHandle().conversationTurnsJson(resultJson: input),
              let turns = decode([ConversationTurn].self, from: output)
        else { return [] }
        return turns
    }

    static func mergeConversations(
        cached: [ConversationItem],
        fresh: [ConversationItem],
    ) -> [ConversationItem] {
        guard let cachedJSON = encode(cached),
              let freshJSON = encode(fresh),
              let output = try? CoreHandle().mergeConversationsJson(
                  cachedItemsJson: cachedJSON,
                  freshItemsJson: freshJSON,
              ),
              let merged = decode([ConversationItem].self, from: output)
        else { return cached }
        return merged
    }

    static func mergeTurns(
        cached: [ConversationTurn],
        fresh: [ConversationTurn],
        preservingKnownItems: Bool,
    ) -> [ConversationTurn] {
        guard let cachedJSON = encode(cached),
              let freshJSON = encode(fresh),
              let output = try? CoreHandle().mergeTurnsJson(
                  cachedTurnsJson: cachedJSON,
                  freshTurnsJson: freshJSON,
                  preservingKnownItems: preservingKnownItems,
              ),
              let merged = decode([ConversationTurn].self, from: output)
        else { return cached }
        return merged
    }

    static func mergeUnknownEcho(
        cached: [ConversationItem],
        fresh: [ConversationItem],
    ) -> [ConversationItem] {
        guard let cachedJSON = encode(cached),
              let freshJSON = encode(fresh),
              let output = try? CoreHandle().mergeUnknownEchoJson(
                  cachedItemsJson: cachedJSON,
                  freshItemsJson: freshJSON,
              ),
              let merged = decode([ConversationItem].self, from: output)
        else { return cached }
        return merged
    }

    private struct StaleResult: Decodable {
        let turn: ConversationTurn?
        let beforeSeq: Int?
    }

    static func staleRunningTurn(in turns: [ConversationTurn]) -> StaleRunningTurn? {
        guard let input = encode(turns),
              let output = try? CoreHandle().staleRunningTurnJson(turnsJson: input),
              let result = decode(StaleResult.self, from: output),
              let turn = result.turn
        else { return nil }
        return StaleRunningTurn(turn: turn, beforeSeq: result.beforeSeq)
    }

    static func settlingStaleRuns(in turns: [ConversationTurn]) -> [ConversationTurn] {
        guard let input = encode(turns),
              let output = try? CoreHandle().settlingStaleRunsJson(turnsJson: input),
              let settled = decode([ConversationTurn].self, from: output)
        else { return turns }
        return settled
    }

    static func settlingConfirmedRuns(
        in turns: [ConversationTurn],
        at end: Date,
    ) -> [ConversationTurn] {
        guard let input = encode(turns),
              let output = try? CoreHandle().settlingConfirmedRunsJson(
                  turnsJson: input,
                  endReferenceSeconds: end.timeIntervalSinceReferenceDate,
              ),
              let settled = decode([ConversationTurn].self, from: output)
        else { return turns }
        return settled
    }

    static func reclaimStrandedPrompts(in turns: [ConversationTurn]) -> [ConversationTurn] {
        guard let input = encode(turns),
              let output = try? CoreHandle().reclaimStrandedPromptsJson(turnsJson: input),
              let reclaimed = decode([ConversationTurn].self, from: output)
        else { return turns }
        return reclaimed
    }

    static func collapseContinuations(in turns: [ConversationTurn]) -> [ConversationTurn] {
        guard let input = encode(turns),
              let output = try? CoreHandle().collapseContinuationsJson(turnsJson: input),
              let collapsed = decode([ConversationTurn].self, from: output)
        else { return turns }
        return collapsed
    }

    static func repairingOverfoldedChains(in turns: [ConversationTurn]) -> [ConversationTurn] {
        guard let input = encode(turns),
              let output = try? CoreHandle().repairingOverfoldedChainsJson(turnsJson: input),
              let repaired = decode([ConversationTurn].self, from: output)
        else { return turns }
        return repaired
    }
}

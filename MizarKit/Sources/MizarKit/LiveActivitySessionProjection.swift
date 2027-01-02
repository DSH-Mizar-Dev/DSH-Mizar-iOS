//
//  LiveActivitySessionProjection.swift
//  MizarKit
//
//  App-side projections from the session directory and conversation cache into
//  Live Activity rows. Kept apart from the value types the widget extension
//  links so the extension never pulls the Rust-backed conversation stack.
//

import Foundation

extension RunningSession {
    /// The running sessions the island draws, from the session list and the
    /// phone's own cache.
    ///
    /// The one reading of "what is running", shared by the foreground refresh
    /// and the background one. It was the app's private method until the
    /// background sync needed the same answer: two readings of the same two
    /// sources are two readings that can disagree about which row is on the
    /// card, and the difference would only ever show up on a phone in a pocket.
    ///
    /// One per session whose row says it is running, with the operator's most
    /// recent instruction to it, its title when the host has named it, and the
    /// figure the running turn's own row is drawn from --
    /// `ConversationTurn.elapsed(asOf:)`, which is the clock behind
    /// "深度求索中，用时 xx 分 xx 秒".
    ///
    /// Two deliberate omissions, both of them things the app cannot answer:
    ///
    ///   - **Subagents are left out.** Their rows say `running` too, but the app
    ///     never syncs a subagent's conversation (`syncAllConversations` fetches
    ///     top-level sessions only), so a subagent has no prompt and no start
    ///     time here. It would arrive on the island as a row reading "0:03" for
    ///     work that has been going for ten minutes, and -- because the decision
    ///     layer keeps the four longest-running rows -- it could push the session
    ///     the operator is actually watching off the card. The test is
    ///     ``SessionRow/isLiveActivityCandidate``, the same one the background
    ///     refresh picks its reads with, and it keys on the host's `origin`
    ///     alone: a forked conversation carries a parent without that origin and
    ///     is a top-level session, so it belongs on the island like any other.
    ///   - **A session with nothing cached is seeded at zero.** The row says it is
    ///     running and the phone has not fetched its page yet, so there is no
    ///     figure to seed from; `RunningSession` says what to do about that, and
    ///     counting from the moment the app saw it is that answer.
    ///
    /// - Parameters:
    ///   - sessions: the session list as the host last gave it.
    ///   - conversations: the cache the prompts are read from.
    ///   - titles: the app's title list, keyed by session id. The list itself
    ///     does not carry titles -- they arrive with the usage frame -- so this
    ///     is the one place the two are joined. A session with no entry keeps
    ///     `nil` and the row falls back to its instruction.
    ///   - now: the instant the figures are measured to, and the instant they are
    ///     seeded from.
    /// - Returns: the sessions to hand to the decision layer, in the list's order.
    public static func running(
        in sessions: [SessionRow],
        conversations: any ConversationCache,
        titles: [String: String],
        now: Date,
    ) async -> [RunningSession] {
        var out: [RunningSession] = []
        for row in sessions where row.isLiveActivityCandidate {
            let cached = await conversations.load(sessionId: row.sessionId)
            // Settled first: a cache can hold a run a later turn has disproved,
            // and a card started from that would name the wrong turn's prompt
            // and count from the wrong start. The screen applies the same rule
            // before drawing, so card and screen agree about what is running.
            let turns = settlingStaleRuns(in: cached?.turns ?? [])
            let turn = turns.last { $0.isRunning }
            out.append(
                RunningSession(
                    id: row.sessionId,
                    prompt: prompt(of: turn, in: cached) ?? "",
                    title: titles[row.sessionId],
                    elapsedWhenSeeded: turn?.elapsed(asOf: now) ?? 0,
                    seededAt: now,
                ),
            )
        }
        return out
    }

    /// The operator's most recent instruction to a session.
    ///
    /// The running turn's last prompt, and when the cache holds no running turn
    /// -- a session that started since the last sync, whose `turn/start` is in a
    /// page the phone has not fetched -- the last thing the operator said in the
    /// conversation the phone does have. Both are their own words; nothing here
    /// makes one up. `nil` when the cache holds neither, and the row then draws a
    /// time and nothing else, which is true.
    ///
    /// - Parameters:
    ///   - turn: the running turn, when the cache has one.
    ///   - cached: the cached conversation.
    /// - Returns: the instruction, or `nil`.
    private static func prompt(of turn: ConversationTurn?, in cached: CachedConversation?) -> String? {
        if let asked = turn?.prompts.last?.words { return asked }
        return cached?.items.last { $0.role == .user }?.words
    }
}

extension SessionRow {
    /// Whether the island has anything to draw for this row.
    ///
    /// Running, and not a delegated child. The host's `origin` is the marker --
    /// a forked conversation has a parent but no subagent origin, and it is a
    /// top-level conversation the app syncs, so its clock belongs on the island.
    /// The app has never synced a subagent's page, which is what makes a row for
    /// one a clock started at zero rather than the work it is doing.
    var isLiveActivityCandidate: Bool { running && !isSubagent }
}

extension ConversationItem {
    /// The words of a message, and nothing for anything that is not one.
    var words: String? {
        if case .message(_, _, let text, _) = self { return text }
        return nil
    }

    /// Who said it, for the one question this file asks of the flat item list.
    var role: Role? {
        if case .message(_, let role, _, _) = self { return role }
        return nil
    }
}


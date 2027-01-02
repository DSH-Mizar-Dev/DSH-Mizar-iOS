//
//  NarrativeCoreTests.swift
//  DSH-MizarTests
//
//  The narrative state rules run in Mizar-Core. These pin the bridge: exact
//  large integer anchors survive the JSON round trip, union replaces by id with
//  null semantics, and liveness follows the session list's running flag.
//

import Foundation
import MizarKit
import Testing
@testable import DSH_Mizar

struct NarrativeCoreTests {
    private func value(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    @Test func reduceKeepsLargeIntegerAnchorAndRevision() throws {
        let data = try value("""
        {
          "sessionId": "s1",
          "revision": 3,
          "segment": {
            "segmentId": "seg-1",
            "anchorSeq": 1798025100803000001,
            "phase": "running",
            "focus": "Reading files",
            "startedAt": 1798025100803
          }
        }
        """)
        let event = try #require(NarrativeCore.decode(name: "narrative.update", data: data))
        let state = NarrativeState(sessionId: "s1")
        let next = NarrativeCore.reduce(state, event)
        #expect(next.revision == 3)
        #expect(next.segments.count == 1)
        #expect(next.segments.first?.anchorSeq == 1_798_025_100_803_000_001)
    }

    @Test func unionKeepsNullAndReplacesById() {
        let cached = [
            TurnNarrativeSegment(
                segmentId: "a",
                phase: .completed,
                focus: "old",
                startedAt: 1,
            ),
            TurnNarrativeSegment(
                segmentId: "b",
                phase: .completed,
                focus: "kept",
                startedAt: 2,
            ),
        ]
        let fresh = [
            TurnNarrativeSegment(
                segmentId: "a",
                phase: .completed,
                focus: "new",
                startedAt: 1,
            ),
        ]
        #expect(NarrativeCore.union(nil, nil) == nil)
        let merged = NarrativeCore.union(cached, fresh)
        #expect(merged?.map(\.segmentId) == ["a", "b"])
        #expect(merged?.first?.focus == "new")
        #expect(NarrativeCore.union(nil, fresh)?.count == 1)
    }

    @Test func livenessFollowsTheSessionList() {
        let state = NarrativeState(
            sessionId: "s1",
            revision: 1,
            segments: [
                TurnNarrativeSegment(
                    segmentId: "seg-1",
                    turn: 1,
                    phase: .running,
                    focus: "",
                    startedAt: 1,
                ),
            ],
        )
        let settled = ConversationTurn(
            turn: 2,
            prompts: [],
            steps: [],
            startedAt: Date(timeIntervalSince1970: 10),
            endedAt: Date(timeIntervalSince1970: 20),
            endedReason: "done",
            firstSeq: 20,
            endSeq: 30,
        )
        #expect(NarrativeCore.isSessionLive(state, latestTurn: settled, sessionRunning: false) == false)
        #expect(NarrativeCore.isSessionLive(state, latestTurn: settled, sessionRunning: true) == true)
    }
}

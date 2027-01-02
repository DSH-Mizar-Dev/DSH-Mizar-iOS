import Foundation
import MizarKit
import Testing
@testable import DSH_Mizar

@MainActor
@Suite("Prompt queue store")
struct PromptQueueStoreTests {
    @Test("holding, merging, taking and discarding round-trip through Mizar-Core")
    func holdMergeTakeDiscard() {
        var logs: [String] = []
        let store = PromptQueueStore(
            sendPrompt: { _, _, _ in false },
            onLog: { logs.append($0) },
            currentHostId: { "host-a" },
            sessionRows: { [] },
        )

        #expect(store.holdPrompt("  first line  ", for: "s1", historical: false))
        #expect(store.pendingPrompts["s1"]?.text == "first line")
        #expect(store.holdPrompt("second line", for: "s1", historical: false))
        #expect(store.pendingPrompts["s1"]?.text == "first line\nsecond line")
        #expect(!store.holdPrompt("ignored", for: "s1", historical: true))
        #expect(!store.holdPrompt("   ", for: "s1", historical: false))

        let taken = store.takePendingPrompt(for: "s1")
        #expect(taken?.text == "first line\nsecond line")
        #expect(store.pendingPrompts.isEmpty)
        #expect(logs.contains("held a prompt for s1 until its turn ends"))
        #expect(logs.contains("held another prompt for s1 until its turn ends"))
        #expect(logs.contains("held prompt for s1 taken back to the field"))

        #expect(store.holdPrompt("throw away", for: "s1", historical: false))
        store.discardPendingPrompt(for: "s1")
        #expect(store.pendingPrompts.isEmpty)
        #expect(logs.contains("held prompt for s1 discarded"))
    }

    @Test("a manual send delivers, records the moment and acknowledges once")
    func manualSendAndAcknowledge() async {
        var sent: [(text: String, sessionId: String, mode: PromptMode)] = []
        let store = PromptQueueStore(
            sendPrompt: { text, sessionId, mode in
                sent.append((text, sessionId, mode))
                return true
            },
            onLog: { _ in },
            currentHostId: { "host-a" },
            sessionRows: { [] },
        )

        #expect(store.holdPrompt("follow up", for: "s1", historical: false))
        let accepted = await store.sendPendingPrompt(for: "s1", as: .steer)
        #expect(accepted)
        #expect(sent.count == 1)
        #expect(sent.first?.text == "follow up")
        #expect(sent.first?.sessionId == "s1")
        #expect(sent.first?.mode == .steer)
        #expect(store.pendingPrompts.isEmpty)
        let delivered = store.deliveredPrompts["s1"]
        #expect(delivered?.text == "follow up")

        if let delivered {
            store.acknowledgeDeliveredPrompt(delivered)
            #expect(store.deliveredPrompts["s1"] == nil)
        }
    }

    @Test("a host switch drops held prompts and delivered moments")
    func hostSwitchClears() {
        var logs: [String] = []
        let store = PromptQueueStore(
            sendPrompt: { _, _, _ in false },
            onLog: { logs.append($0) },
            currentHostId: { "host-a" },
            sessionRows: { [] },
        )

        #expect(store.holdPrompt("for the old computer", for: "s1", historical: false))
        store.clearForHostSwitch()
        #expect(store.pendingPrompts.isEmpty)
        #expect(store.deliveredPrompts.isEmpty)
        #expect(logs.contains("1 held prompt(s) dropped with the computer they were for"))
    }
}

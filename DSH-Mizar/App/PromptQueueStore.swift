//
//  PromptQueueStore.swift
//  DSH-Mizar
//
//  Thin Swift adapter over Mizar-Core's PromptQueueCore. The core owns every
//  pending/delivered prompt, held-delivery token, attempt count and retry/stall
//  decision; this file keeps the two observable projection mirrors and the
//  Task handles the shell has to cancel.
//

import Foundation
import MizarKit
import Observation

@MainActor
@Observable
final class PromptQueueStore {
    @ObservationIgnored private let core = PromptQueueCore()
    @ObservationIgnored private static let decoder = JSONDecoder()
    @ObservationIgnored private static let encoder = JSONEncoder()

    private(set) var pendingPrompts: [String: PendingPrompt] = [:]
    private(set) var deliveredPrompts: [String: DeliveredPrompt] = [:]

    @ObservationIgnored private var deliveryTasks: [String: Task<Void, Never>] = [:]

    @ObservationIgnored private let sendPrompt: @MainActor (String, String, PromptMode) async -> Bool
    @ObservationIgnored private let onLog: @MainActor (String) -> Void
    @ObservationIgnored private let currentHostId: @MainActor () -> String?
    @ObservationIgnored private let sessionRows: @MainActor () -> [SessionRow]

    init(
        sendPrompt: @escaping @MainActor (String, String, PromptMode) async -> Bool,
        onLog: @escaping @MainActor (String) -> Void,
        currentHostId: @escaping @MainActor () -> String?,
        sessionRows: @escaping @MainActor () -> [SessionRow],
    ) {
        self.sendPrompt = sendPrompt
        self.onLog = onLog
        self.currentHostId = currentHostId
        self.sessionRows = sessionRows
    }

    func pendingPrompt(for sessionId: String) -> PendingPrompt? {
        pendingPrompts[sessionId]
    }

    @discardableResult
    func holdPrompt(_ text: String, for sessionId: String, historical: Bool) -> Bool {
        let input = HoldInput(sessionId: sessionId, text: text, historical: historical)
        guard let json = Self.encode(input),
              let text = try? core.holdJson(inputJson: json, nowMs: nowMs()),
              let result = decode(HoldResult.self, text)
        else { return false }
        apply(result.logs)
        refreshMirrors()
        return result.held
    }

    @discardableResult
    func takePendingPrompt(for sessionId: String) -> PendingPrompt? {
        guard let result = decode(
            TakeResult.self,
            core.takeJson(sessionId: sessionId),
        ) else { return nil }
        cancelTask(result.cancelledToken)
        apply(result.logs)
        refreshMirrors()
        return result.taken
    }

    func discardPendingPrompt(for sessionId: String) {
        guard let result = decode(
            DiscardResult.self,
            core.discardJson(sessionId: sessionId),
        ) else { return }
        cancelTask(result.cancelledToken)
        apply(result.logs)
        refreshMirrors()
    }

    func acknowledgeDeliveredPrompt(_ delivered: DeliveredPrompt) {
        let input = AcknowledgeInput(sessionId: delivered.sessionId, id: delivered.id.uuidString)
        guard let json = Self.encode(input),
              let text = try? core.acknowledgeDeliveredJson(inputJson: json),
              let result = decode(AcknowledgeResult.self, text)
        else { return }
        _ = result
        refreshMirrors()
    }

    @discardableResult
    func sendPendingPrompt(for sessionId: String, as mode: PromptMode) async -> Bool {
        let beginInput = ManualBeginInput(
            sessionId: sessionId,
            mode: mode.rawValue,
            hostId: currentHostId(),
        )
        guard let beginJson = Self.encode(beginInput),
              let beginText = try? core.manualDeliveryBeginJson(
                  inputJson: beginJson,
                  nowMs: nowMs(),
              ),
              let begin = decode(ManualBeginResult.self, beginText)
        else { return false }
        cancelTask(begin.cancelledToken)
        apply(begin.logs)
        refreshMirrors()
        guard begin.started,
              let deliveryId = begin.deliveryId,
              let text = begin.text
        else { return false }
        let accepted = await sendPrompt(text, sessionId, mode)
        let finishInput = ManualFinishInput(
            sessionId: sessionId,
            deliveryId: deliveryId,
            accepted: accepted,
            hostId: currentHostId(),
        )
        guard let finishJson = Self.encode(finishInput),
              let finishText = try? core.manualDeliveryFinishJson(
                  inputJson: finishJson,
                  nowMs: nowMs(),
              ),
              let finish = decode(ManualFinishResult.self, finishText)
        else { return accepted }
        apply(finish.logs)
        refreshMirrors()
        return accepted
    }

    /// Start automatic hand-overs for every due session.
    func deliverIfDue(ready: Bool, connected: Bool) {
        guard ready, connected, !pendingPrompts.isEmpty else { return }
        let env = DueEnv(
            ready: ready,
            connected: connected,
            sessions: sessionRows().map {
                DueEnv.Session(sessionId: $0.sessionId, running: $0.running)
            },
        )
        guard let envJson = Self.encode(env),
              let text = try? core.dueJson(envJson: envJson, nowMs: nowMs()),
              let result = decode(DueResult.self, text)
        else { return }
        for start in result.starts {
            startAutomaticDelivery(sessionId: start.sessionId, token: start.token)
        }
    }

    /// Drop all held prompts and cancel sleeping delivery tasks on host switch.
    func clearForHostSwitch() {
        guard let result = decode(
            ClearResult.self,
            core.clearForHostSwitchJson(),
        ) else { return }
        for token in result.cancelledTokens {
            cancelTask(token)
        }
        apply(result.logs)
        refreshMirrors()
    }

    // MARK: - Automatic delivery task

    private func startAutomaticDelivery(sessionId: String, token: String) {
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runAutomaticDelivery(sessionId: sessionId, token: token)
            self.deliveryTasks.removeValue(forKey: token)
        }
        deliveryTasks[token] = task
    }

    private func runAutomaticDelivery(sessionId: String, token: String) async {
        while !Task.isCancelled {
            let row = sessionRows().first { $0.sessionId == sessionId }
            let stepInput = AutoStepInput(
                sessionId: sessionId,
                token: token,
                row: row.map { AutoStepInput.Row(running: $0.running) },
                hostId: currentHostId(),
            )
            guard let stepJson = Self.encode(stepInput),
                  let stepText = try? core.automaticDeliveryStepJson(
                      inputJson: stepJson,
                      nowMs: nowMs(),
                  ),
                  let step = decode(AutoStepResult.self, stepText)
            else { return }
            apply(step.logs)
            refreshMirrors()
            switch step.action {
            case "stop":
                return
            case "sleep":
                let delay = step.delayMs ?? 0
                if delay > 0 {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                } else {
                    await Task.yield()
                }
                continue
            case "deliver":
                guard let deliveryId = step.deliveryId, let text = step.text else { return }
                let accepted = await sendPrompt(text, sessionId, .queue)
                let finishInput = AutoFinishInput(
                    sessionId: sessionId,
                    deliveryId: deliveryId,
                    accepted: accepted,
                    hostId: currentHostId(),
                )
                guard let finishJson = Self.encode(finishInput),
                      let finishText = try? core.automaticDeliveryFinishJson(
                          inputJson: finishJson,
                          nowMs: nowMs(),
                      ),
                      let finish = decode(AutoFinishResult.self, finishText)
                else { return }
                apply(finish.logs)
                refreshMirrors()
                if finish.retry == true {
                    if let delay = finish.retryAfterMs, delay > 0 {
                        do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                    }
                    continue
                }
                return
            default:
                return
            }
        }
    }

    private func cancelTask(_ token: String?) {
        guard let token else { return }
        deliveryTasks.removeValue(forKey: token)?.cancel()
    }

    private func apply(_ logs: [String]?) {
        for message in logs ?? [] {
            onLog(message)
        }
    }

    private func refreshMirrors() {
        if let data = core.pendingPromptsJson().data(using: .utf8),
           let decoded = try? Self.decoder.decode([String: PendingPrompt].self, from: data) {
            pendingPrompts = decoded
        }
        if let data = core.deliveredPromptsJson().data(using: .utf8),
           let decoded = try? Self.decoder.decode([String: DeliveredPrompt].self, from: data) {
            deliveredPrompts = decoded
        }
    }

    private func nowMs() -> Int64 {
        Int64((Date().timeIntervalSince1970 * 1000).rounded())
    }

    private static func encode<Value: Encodable>(_ value: Value) -> String? {
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func decode<Value: Decodable>(_ type: Value.Type, _ json: String?) -> Value? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? Self.decoder.decode(type, from: data)
    }

    // MARK: - Wire shapes

    private struct HoldInput: Encodable {
        let sessionId: String
        let text: String
        let historical: Bool
    }

    private struct HoldResult: Decodable {
        let held: Bool
        let logs: [String]?
    }

    private struct TakeResult: Decodable {
        let taken: PendingPrompt?
        let cancelledToken: String?
        let logs: [String]?
    }

    private struct DiscardResult: Decodable {
        let discarded: Bool?
        let cancelledToken: String?
        let logs: [String]?
    }

    private struct AcknowledgeInput: Encodable {
        let sessionId: String
        let id: String
    }

    private struct AcknowledgeResult: Decodable {
        let acknowledged: Bool
    }

    private struct ManualBeginInput: Encodable {
        let sessionId: String
        let mode: String?
        let hostId: String?
    }

    private struct ManualBeginResult: Decodable {
        let started: Bool
        let deliveryId: String?
        let text: String?
        let cancelledToken: String?
        let logs: [String]?
    }

    private struct ManualFinishInput: Encodable {
        let sessionId: String
        let deliveryId: String
        let accepted: Bool
        let hostId: String?
    }

    private struct ManualFinishResult: Decodable {
        let outcome: String?
        let accepted: Bool?
        let logs: [String]?
    }

    private struct DueEnv: Encodable {
        struct Session: Encodable {
            let sessionId: String
            let running: Bool
        }
        let ready: Bool
        let connected: Bool
        let sessions: [Session]
    }

    private struct DueStart: Decodable {
        let sessionId: String
        let token: String
    }

    private struct DueResult: Decodable {
        let starts: [DueStart]
    }

    private struct AutoStepInput: Encodable {
        struct Row: Encodable {
            let running: Bool
        }
        let sessionId: String
        let token: String
        let row: Row?
        let hostId: String?
    }

    private struct AutoStepResult: Decodable {
        let action: String
        let deliveryId: String?
        let text: String?
        let delayMs: Int64?
        let logs: [String]?
    }

    private struct AutoFinishInput: Encodable {
        let sessionId: String
        let deliveryId: String
        let accepted: Bool
        let hostId: String?
    }

    private struct AutoFinishResult: Decodable {
        let retry: Bool?
        let retryAfterMs: Int64?
        let logs: [String]?
    }

    private struct ClearResult: Decodable {
        let cancelledTokens: [String]
        let logs: [String]?
    }
}

//
//  SessionOperationOutbox.swift
//  MizarKit
//
//  Durable user intent for session creation, settings and messages.
//
//  The host remains authoritative for whether an operation was accepted,
//  executed or rejected. This journal is authoritative for what the operator
//  asked the app to do and has not finished doing. Every mutation is written
//  atomically before a transport may submit the returned operation.
//

import Foundation

/// The stable identity of one queued operation.
public struct SessionOperationID: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }

    public static func make() -> Self {
        Self(UUID().uuidString.lowercased())
    }
}

/// The local identity of a compose slot.
///
/// A draft has its own stable identity until the host assigns a session id.
public struct SessionDraftID: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }

    public static func make() -> Self {
        Self(UUID().uuidString.lowercased())
    }
}

/// The settings frozen for one operation or turn.
///
/// `ModelSelection` already contains provider, model and reasoning effort, so
/// the model and thinking-intensity choice cannot drift apart in the journal.
public struct SessionTurnConfiguration: Codable, Hashable, Sendable {
    /// `nil` means the host default applies or the agent has no model picker.
    public let model: ModelSelection?
    public let permissionPreset: String?

    public init(model: ModelSelection? = nil, permissionPreset: String? = nil) {
        self.model = model
        self.permissionPreset = permissionPreset
    }
}

/// Upload state for one app-owned attachment reference.
public enum SessionAttachmentUploadState: Codable, Hashable, Sendable {
    case pending
    case uploading
    case uploaded(attachmentId: String, byteSize: Int)
    case failed(code: String)
}

/// One attachment whose bytes remain owned by the app until the host verifies
/// an upload.
public struct SessionQueuedAttachment: Codable, Hashable, Sendable {
    public let id: String
    public let localReference: String
    public let kind: AttachmentKind
    public let name: String
    public let mediaType: String
    public let upload: SessionAttachmentUploadState

    public init(
        id: String,
        localReference: String,
        kind: AttachmentKind,
        name: String,
        mediaType: String,
        upload: SessionAttachmentUploadState = .pending,
    ) {
        self.id = id
        self.localReference = localReference
        self.kind = kind
        self.name = name
        self.mediaType = mediaType
        self.upload = upload
    }
}

/// How the app classified a permission change.
///
/// The outbox never ranks permission names. A caller that has host capability
/// information says whether the change is a known upgrade, a known downgrade,
/// or still needs verification after reconnecting.
public enum SessionPermissionChange: Codable, Hashable, Sendable {
    case unchanged
    case knownUpgrade
    case knownDowngrade
    case pendingVerification
}

/// The latest locally visible selection for one session.
public struct SessionSettingIntent: Codable, Hashable, Sendable {
    public let scope: RemoteSessionScope
    public let generation: Int
    public let configuration: SessionTurnConfiguration
    public let permissionChange: SessionPermissionChange
    public let settingOperationID: SessionOperationID
    public let boundMessageIDs: [SessionOperationID]
    public let createdAt: Date
    public let updatedAt: Date
}

/// A locally created compose slot.
public struct SessionDraft: Codable, Hashable, Sendable {
    public let id: SessionDraftID
    public let scope: RemoteSessionScope
    public let text: String
    public let workspacePath: String?
    public let createOperationID: SessionOperationID?
    public let createdAt: Date
    public let updatedAt: Date
}

/// What a queued operation asks the host to do.
public enum SessionQueuedOperationKind: Codable, Hashable, Sendable {
    case createSession
    case updateSettings(
        configuration: SessionTurnConfiguration,
        expectedRevision: String?,
    )
    case sendMessage(
        text: String,
        snapshot: SessionTurnConfiguration,
        expectedRevision: String?,
        expectedTurnConfig: SessionTurnConfiguration,
        attachments: [SessionQueuedAttachment],
        mode: PromptMode,
    )
    case stopRun(runId: String)
}

/// A conflict that a person or a later authoritative read must resolve.
public struct SessionOperationConflict: Codable, Hashable, Sendable {
    public let reason: String
    public let expectedRevision: String?
    public let observedRevision: String?
    public let expectedConfiguration: SessionTurnConfiguration?
    public let observedConfiguration: SessionTurnConfiguration?

    public init(
        reason: String,
        expectedRevision: String? = nil,
        observedRevision: String? = nil,
        expectedConfiguration: SessionTurnConfiguration? = nil,
        observedConfiguration: SessionTurnConfiguration? = nil,
    ) {
        self.reason = reason
        self.expectedRevision = expectedRevision
        self.observedRevision = observedRevision
        self.expectedConfiguration = expectedConfiguration
        self.observedConfiguration = observedConfiguration
    }
}

/// Why an unsubmitted operation is waiting.
public enum SessionOperationPauseReason: Codable, Hashable, Sendable {
    case permissionDowngraded(expected: String?, current: String?)
    case permissionVerificationRequired
    case dependencyCanceled(SessionOperationID)
    case dependencyBlocked(SessionOperationID)
}

/// The explicit acknowledgement needed before sending.
public enum SessionConfirmationReason: Codable, Hashable, Sendable {
    case unsubmittedLongerThan24Hours
}

/// The durable state of one operation.
public enum SessionOperationState: Codable, Hashable, Sendable {
    case localIntent
    case ready
    /// The journal has recorded that a request may leave, so no blind resend is
    /// allowed while this state is present.
    case submitting
    /// The request may have reached the host, but its response was lost.
    case awaitingQuery
    case accepted
    case executing
    case completed
    case rejected(reason: String)
    case conflict(SessionOperationConflict)
    case awaitingConfirmation(SessionConfirmationReason)
    case paused(SessionOperationPauseReason)
    case canceled

    public var isUnsubmitted: Bool {
        switch self {
        case .localIntent, .ready, .awaitingConfirmation, .paused:
            true
        case .submitting, .awaitingQuery, .accepted, .executing, .completed,
             .rejected, .conflict, .canceled:
            false
        }
    }

    public var isTerminal: Bool {
        switch self {
        case .completed, .canceled:
            true
        case .localIntent, .ready, .submitting, .awaitingQuery, .accepted,
             .executing, .rejected, .conflict, .awaitingConfirmation, .paused:
            false
        }
    }
}

/// One operation in the durable journal.
public struct SessionQueuedOperation: Codable, Hashable, Sendable {
    public let id: SessionOperationID
    public let scope: RemoteSessionScope
    public let kind: SessionQueuedOperationKind
    public let dependsOn: [SessionOperationID]
    public let createdAt: Date
    public let updatedAt: Date
    public let submissionCount: Int
    public let state: SessionOperationState
    public let confirmedAt: Date?

    public init(
        id: SessionOperationID,
        scope: RemoteSessionScope,
        kind: SessionQueuedOperationKind,
        dependsOn: [SessionOperationID],
        createdAt: Date,
        updatedAt: Date,
        submissionCount: Int,
        state: SessionOperationState,
        confirmedAt: Date? = nil,
    ) {
        self.id = id
        self.scope = scope
        self.kind = kind
        self.dependsOn = dependsOn
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.submissionCount = submissionCount
        self.state = state
        self.confirmedAt = confirmedAt
    }
}

/// A message that was atomically placed in the journal.
public struct SessionQueuedMessage: Codable, Hashable, Sendable {
    public let operationID: SessionOperationID
    public let draftID: SessionDraftID
    public let scope: RemoteSessionScope
    public let snapshot: SessionTurnConfiguration
    public let dependsOn: [SessionOperationID]
    public let attachments: [SessionQueuedAttachment]
    public let mode: PromptMode
}

/// The authoritative settings observed during a reconnect check.
public struct SessionObservedSettings: Codable, Hashable, Sendable {
    public let configuration: SessionTurnConfiguration
    public let revision: String
    public let permissionGeneration: String?

    public init(
        configuration: SessionTurnConfiguration,
        revision: String,
        permissionGeneration: String? = nil,
    ) {
        self.configuration = configuration
        self.revision = revision
        self.permissionGeneration = permissionGeneration
    }
}

/// A decision made after showing the current authoritative settings.
public enum SessionPermissionVerification: Codable, Hashable, Sendable {
    /// A person accepted the observed group as the settings for pending work.
    case confirmedAtObserved(SessionObservedSettings)
    case conflict(SessionOperationConflict)
}

public enum SessionPermissionResolutionAction: Hashable, Sendable {
    case acceptObserved(SessionObservedSettings)
    case keepLocalAtObservedRevision(String)
    case cancel
}

/// Host evidence for one operation.
///
/// A timeout is not a rejection. It is `.responseLost`, which moves the
/// operation to query-only and forbids submitting it again with a new identity.
public enum SessionHostResult: Codable, Hashable, Sendable {
    case accepted
    case executing
    case completed
    case rejected(reason: String)
    case responseLost
    case conflict(SessionOperationConflict)
}

/// Journal and state errors that callers must handle.
public enum SessionOperationOutboxError: Error, Equatable, Sendable {
    case notRestored
    case corruptJournal
    case persistenceFailed
    case duplicateIdentity
    case draftNotFound
    case operationNotFound
    case intentNotFound
    case invalidScope
    case scopeMismatch
    case agentMismatch
    case targetScopeOccupied
    case emptyMessage
    case revisionMissing
    case settingsDependencyConflict
    case attachmentsNotUploaded
    case attachmentNotFound
    case operationNotReady
    case dependencyNotComplete(SessionOperationID)
    case dependencyFailed(SessionOperationID)
    case responsePending
    case confirmationRequired
    case cannotCancelSubmitted
    case terminalOperation
    case invalidPermissionVerification
}

/// Internal storage seam used to prove write failure cannot advance memory.
protocol SessionOutboxStorage: Sendable {
    func load() throws -> Data?
    func save(_ data: Data) throws
}

struct FileSessionOutboxStorage: SessionOutboxStorage {
    let fileURL: URL

    func load() throws -> Data? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        return try Data(contentsOf: fileURL)
    }

    func save(_ data: Data) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
        )
        // The prior complete journal remains in place if this write fails.
        try data.write(to: fileURL, options: .atomic)
    }
}


/// The single writer for session operations in one journal.
///
/// `restore()` loads the journal once at launch. The journal's validation and
/// every transition run in Mizar-Core; this actor owns only the file write and
/// the typed Codable boundary the rest of MizarKit already speaks.
public actor SessionOperationOutbox {
    /// The explicit acknowledgement threshold from the product design.
    public static let staleUnsubmittedInterval: TimeInterval = 24 * 60 * 60

    private let storage: any SessionOutboxStorage
    private let clock: @Sendable () -> Date
    private var journalValue: JSONValue = .null
    private var journalJSON = ""
    private var restored = false

    /// Create a file-backed journal.
    ///
    /// - Parameter fileURL: The journal location. The default is under
    ///   Application Support.
    public init(fileURL: URL? = nil) {
        let url: URL
        if let fileURL {
            url = fileURL
        } else {
            let base = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
            ).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
            url = base
                .appendingPathComponent("MizarSessionOutbox", isDirectory: true)
                .appendingPathComponent("journal.json")
        }
        self.storage = FileSessionOutboxStorage(fileURL: url)
        self.clock = Date.init
    }

    init(
        storage: any SessionOutboxStorage,
        now: @escaping @Sendable () -> Date = Date.init,
    ) {
        self.storage = storage
        self.clock = now
    }

    /// Load the journal exactly once.
    ///
    /// A corrupt journal leaves the actor unrestored. Callers cannot continue
    /// with an imaginary empty queue.
    public func restore() throws {
        guard !restored else { return }
        let data = try storage.load()
        let stored = data.map { String(decoding: $0, as: UTF8.self) }
        let text = CoreHandle().outboxRestoreJson(stored: stored)
        guard let envelope = decodeEnvelope(text) else {
            throw SessionOperationOutboxError.corruptJournal
        }
        if envelope.error != nil {
            throw mapError(envelope.error ?? "corruptJournal", id: envelope.errorId)
        }
        guard let journal = envelope.journal, journal != .null,
              let normalized = encodeJSON(journal) else {
            throw SessionOperationOutboxError.corruptJournal
        }
        journalValue = journal
        journalJSON = normalized
        restored = true
    }

    /// The latest locally visible selection for a scope.
    public func latestIntent(
        for scope: RemoteSessionScope,
    ) throws -> SessionSettingIntent? {
        try decodeResult(
            try perform(LatestIntentCommand(scope: scope), now: clock()),
            as: SessionSettingIntent?.self,
        )
    }

    /// The editable draft for a scope.
    public func draft(
        for scope: RemoteSessionScope,
    ) throws -> SessionDraft? {
        try decodeResult(
            try perform(DraftCommand(scope: scope), now: clock()),
            as: SessionDraft?.self,
        )
    }

    /// Every draft in the journal, oldest first.
    public func drafts() throws -> [SessionDraft] {
        try decodeResult(
            try perform(DraftsCommand(), now: clock()),
            as: [SessionDraft].self,
        )
    }

    /// Every operation for a scope, oldest first.
    public func operations(
        for scope: RemoteSessionScope,
    ) throws -> [SessionQueuedOperation] {
        try decodeResult(
            try perform(OperationsCommand(scope: scope), now: clock()),
            as: [SessionQueuedOperation].self,
        )
    }

    /// Create a new-session compose slot and its pending operation chain.
    ///
    /// The returned draft scope uses `draft-<id>` as its session id. All later
    /// state stays under that stable scope until ``bindDraft(_:to:)`` succeeds.
    public func beginDraft(
        agent: RemoteAgentScope,
        text: String,
        configuration: SessionTurnConfiguration,
        expectedRevision: String? = nil,
        workspacePath: String? = nil,
    ) throws -> SessionDraft {
        try decodeResult(
            try perform(
                BeginDraftCommand(
                    agent: agent,
                    text: text,
                    configuration: configuration,
                    expectedRevision: expectedRevision,
                    workspacePath: workspacePath,
                    draftId: SessionDraftID.make().rawValue,
                    createOperationId: SessionOperationID.make().rawValue,
                    settingsOperationId: SessionOperationID.make().rawValue,
                ),
                now: clock(),
            ),
            as: SessionDraft.self,
        )
    }

    /// Atomically replace a draft-only scope with the host-assigned scope.
    public func bindDraft(
        _ draftID: SessionDraftID,
        to targetScope: RemoteSessionScope,
    ) throws -> SessionDraft {
        try decodeResult(
            try perform(
                BindDraftCommand(
                    draftId: draftID.rawValue,
                    targetScope: targetScope,
                ),
                now: clock(),
            ),
            as: SessionDraft.self,
        )
    }

    /// Record a locally visible model, thinking and permission choice.
    @discardableResult
    public func recordSelection(
        scope: RemoteSessionScope,
        configuration: SessionTurnConfiguration,
        permissionChange: SessionPermissionChange = .unchanged,
        expectedRevision: String? = nil,
    ) throws -> SessionSettingIntent {
        try decodeResult(
            try perform(
                RecordSelectionCommand(
                    scope: scope,
                    configuration: configuration,
                    permissionChange: permissionChange,
                    expectedRevision: expectedRevision,
                    operationId: SessionOperationID.make().rawValue,
                ),
                now: clock(),
            ),
            as: SessionSettingIntent.self,
        )
    }

    /// Persist a message and bind it to the current settings generation.
    public func queueMessage(
        scope: RemoteSessionScope,
        text: String,
        expectedRevision: String,
        expectedTurnConfig: SessionTurnConfiguration,
        attachments: [SessionQueuedAttachment] = [],
        mode: PromptMode = .queue,
    ) throws -> SessionQueuedMessage {
        try decodeResult(
            try perform(
                QueueMessageCommand(
                    scope: scope,
                    text: text,
                    expectedRevision: expectedRevision,
                    expectedTurnConfig: expectedTurnConfig,
                    attachments: attachments,
                    mode: mode,
                    operationId: SessionOperationID.make().rawValue,
                    draftId: SessionDraftID.make().rawValue,
                ),
                now: clock(),
            ),
            as: SessionQueuedMessage.self,
        )
    }

    /// Persist `submitting` and return the operation a transport may send.
    public func prepareSubmission(
        scope: RemoteSessionScope,
        operationID: SessionOperationID,
        now suppliedNow: Date? = nil,
    ) throws -> SessionQueuedOperation {
        try decodeResult(
            try perform(
                OperationCommand(
                    type: "prepareSubmission",
                    scope: scope,
                    operationId: operationID.rawValue,
                ),
                now: suppliedNow ?? clock(),
            ),
            as: SessionQueuedOperation.self,
        )
    }

    /// Explicitly acknowledge work that crossed the 24-hour threshold.
    @discardableResult
    public func confirmUnsubmitted(
        scope: RemoteSessionScope,
        operationID: SessionOperationID,
        now suppliedNow: Date? = nil,
    ) throws -> SessionQueuedOperation {
        try decodeResult(
            try perform(
                OperationCommand(
                    type: "confirmUnsubmitted",
                    scope: scope,
                    operationId: operationID.rawValue,
                ),
                now: suppliedNow ?? clock(),
            ),
            as: SessionQueuedOperation.self,
        )
    }

    /// Record explicit host evidence for an operation.
    public func recordHostResult(
        scope: RemoteSessionScope,
        operationID: SessionOperationID,
        result: SessionHostResult,
        now suppliedNow: Date? = nil,
    ) throws {
        _ = try perform(
            HostResultCommand(
                scope: scope,
                operationId: operationID.rawValue,
                result: result,
            ),
            now: suppliedNow ?? clock(),
        )
    }

    /// Atomically record the settings configuration and opaque revision that a
    /// completed authority operation confirmed.
    @discardableResult
    public func recordSettingsCompletion(
        scope: RemoteSessionScope,
        operationID: SessionOperationID,
        configuration: SessionTurnConfiguration,
        revision: String,
        now suppliedNow: Date? = nil,
    ) throws -> SessionQueuedOperation {
        try decodeResult(
            try perform(
                SettingsCompletionCommand(
                    scope: scope,
                    operationId: operationID.rawValue,
                    configuration: configuration,
                    revision: revision,
                ),
                now: suppliedNow ?? clock(),
            ),
            as: SessionQueuedOperation.self,
        )
    }

    /// Mark one app-owned attachment as currently uploading.
    @discardableResult
    public func markAttachmentUploading(
        scope: RemoteSessionScope,
        messageID: SessionOperationID,
        attachmentID: String,
        now suppliedNow: Date? = nil,
    ) throws -> SessionQueuedOperation {
        try decodeResult(
            try perform(
                AttachmentCommand(
                    type: "markAttachmentUploading",
                    scope: scope,
                    messageId: messageID.rawValue,
                    attachmentId: attachmentID,
                ),
                now: suppliedNow ?? clock(),
            ),
            as: SessionQueuedOperation.self,
        )
    }

    /// Persist the host's verified upload reference before dispatch is allowed.
    @discardableResult
    public func recordAttachmentUploaded(
        scope: RemoteSessionScope,
        messageID: SessionOperationID,
        attachmentID: String,
        ref: AttachmentRef,
        now suppliedNow: Date? = nil,
    ) throws -> SessionQueuedOperation {
        try decodeResult(
            try perform(
                UploadedAttachmentCommand(
                    scope: scope,
                    messageId: messageID.rawValue,
                    attachmentId: attachmentID,
                    ref: ref,
                ),
                now: suppliedNow ?? clock(),
            ),
            as: SessionQueuedOperation.self,
        )
    }

    /// Persist an upload failure while keeping the local attachment reference.
    @discardableResult
    public func recordAttachmentUploadFailure(
        scope: RemoteSessionScope,
        messageID: SessionOperationID,
        attachmentID: String,
        code: String,
        now suppliedNow: Date? = nil,
    ) throws -> SessionQueuedOperation {
        try decodeResult(
            try perform(
                AttachmentFailureCommand(
                    scope: scope,
                    messageId: messageID.rawValue,
                    attachmentId: attachmentID,
                    code: code,
                ),
                now: suppliedNow ?? clock(),
            ),
            as: SessionQueuedOperation.self,
        )
    }

    /// Resolve a permission choice that was waiting for an online check.
    public func resolvePermissionVerification(
        scope: RemoteSessionScope,
        generation: Int,
        verification: SessionPermissionVerification,
        now suppliedNow: Date? = nil,
    ) throws {
        _ = try perform(
            PermissionVerificationCommand(
                scope: scope,
                generation: Int64(generation),
                verification: verification,
            ),
            now: suppliedNow ?? clock(),
        )
    }

    /// Apply a person's explicit decision to a conflicted or paused setting or
    /// message. No authority read happens here.
    @discardableResult
    public func resolvePermissionAction(
        scope: RemoteSessionScope,
        operationID: SessionOperationID,
        action: SessionPermissionResolutionAction,
        now suppliedNow: Date? = nil,
    ) throws -> SessionQueuedOperation {
        try decodeResult(
            try perform(
                PermissionActionCommand(
                    scope: scope,
                    operationId: operationID.rawValue,
                    action: actionWire(action),
                ),
                now: suppliedNow ?? clock(),
            ),
            as: SessionQueuedOperation.self,
        )
    }

    /// Mark every operation older than 24 hours as awaiting confirmation.
    @discardableResult
    public func recoverUnsubmitted(
        now suppliedNow: Date? = nil,
    ) throws -> [SessionOperationID] {
        let ids: [String] = try decodeResult(
            try perform(EmptyCommand(type: "recoverUnsubmitted"), now: suppliedNow ?? clock()),
            as: [String].self,
        )
        return ids.map(SessionOperationID.init(rawValue:))
    }

    /// Cancel local work or enqueue a host stop request elsewhere.
    @discardableResult
    public func cancel(
        scope: RemoteSessionScope,
        operationID: SessionOperationID,
        now suppliedNow: Date? = nil,
    ) throws -> SessionQueuedOperation {
        try decodeResult(
            try perform(
                OperationCommand(
                    type: "cancel",
                    scope: scope,
                    operationId: operationID.rawValue,
                ),
                now: suppliedNow ?? clock(),
            ),
            as: SessionQueuedOperation.self,
        )
    }

    /// Persist a request to stop a running turn.
    public func requestStop(
        scope: RemoteSessionScope,
        runId: String,
    ) throws -> SessionQueuedOperation {
        try decodeResult(
            try perform(
                RequestStopCommand(
                    scope: scope,
                    runId: runId,
                    operationId: SessionOperationID.make().rawValue,
                ),
                now: clock(),
            ),
            as: SessionQueuedOperation.self,
        )
    }

    // MARK: - Core bridge

    private struct Envelope: Decodable {
        let journal: JSONValue?
        let result: JSONValue?
        let error: String?
        let errorId: String?
    }

    private func requireRestored() throws {
        guard restored else {
            throw SessionOperationOutboxError.notRestored
        }
    }

    private func perform(_ command: some Encodable, now date: Date) throws -> JSONValue? {
        try requireRestored()
        let commandEncoder = JSONEncoder()
        commandEncoder.dateEncodingStrategy = .iso8601
        let commandData = try commandEncoder.encode(command)
        let commandJSON = String(decoding: commandData, as: UTF8.self)
        let response = CoreHandle().outboxApplyJson(
            journalJson: journalJSON,
            commandJson: commandJSON,
            nowIso: Self.iso8601(date),
        )
        guard let envelope = decodeEnvelope(response) else {
            throw SessionOperationOutboxError.persistenceFailed
        }
        if let next = envelope.journal, next != .null, next != journalValue {
            guard let text = encodeJSON(next) else {
                throw SessionOperationOutboxError.persistenceFailed
            }
            do {
                try storage.save(Data(text.utf8))
            } catch {
                throw SessionOperationOutboxError.persistenceFailed
            }
            journalValue = next
            journalJSON = text
        }
        if let code = envelope.error {
            throw mapError(code, id: envelope.errorId)
        }
        return envelope.result
    }

    private func decodeEnvelope(_ text: String) -> Envelope? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Envelope.self, from: data)
    }

    private func encodeJSON(_ value: JSONValue) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private func decodeResult<Result: Decodable>(
        _ value: JSONValue?,
        as type: Result.Type,
    ) throws -> Result {
        guard let data = try? JSONEncoder().encode(value ?? .null) else {
            throw SessionOperationOutboxError.persistenceFailed
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Result.self, from: data)
    }

    private func actionWire(_ action: SessionPermissionResolutionAction) -> JSONValue {
        switch action {
        case .acceptObserved(let observed):
            let value = (try? JSONDecoder().decode(
                JSONValue.self,
                from: JSONEncoder().encode(observed),
            )) ?? .null
            return .object(["acceptObserved": value])
        case .keepLocalAtObservedRevision(let revision):
            return .object([
                "keepLocalAtObservedRevision": .object(["_0": .string(revision)]),
            ])
        case .cancel:
            return .object(["cancel": .object([:])])
        }
    }

    private static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    private func mapError(_ code: String, id: String?) -> SessionOperationOutboxError {
        switch code {
        case "notRestored": .notRestored
        case "corruptJournal": .corruptJournal
        case "persistenceFailed": .persistenceFailed
        case "duplicateIdentity": .duplicateIdentity
        case "draftNotFound": .draftNotFound
        case "operationNotFound": .operationNotFound
        case "intentNotFound": .intentNotFound
        case "invalidScope": .invalidScope
        case "scopeMismatch": .scopeMismatch
        case "agentMismatch": .agentMismatch
        case "targetScopeOccupied": .targetScopeOccupied
        case "emptyMessage": .emptyMessage
        case "revisionMissing": .revisionMissing
        case "settingsDependencyConflict": .settingsDependencyConflict
        case "attachmentsNotUploaded": .attachmentsNotUploaded
        case "attachmentNotFound": .attachmentNotFound
        case "operationNotReady": .operationNotReady
        case "dependencyNotComplete": .dependencyNotComplete(SessionOperationID(id ?? ""))
        case "dependencyFailed": .dependencyFailed(SessionOperationID(id ?? ""))
        case "responsePending": .responsePending
        case "confirmationRequired": .confirmationRequired
        case "cannotCancelSubmitted": .cannotCancelSubmitted
        case "terminalOperation": .terminalOperation
        case "invalidPermissionVerification": .invalidPermissionVerification
        default: .persistenceFailed
        }
    }
}

// MARK: - Commands

private struct LatestIntentCommand: Encodable {
    let type = "latestIntent"
    let scope: RemoteSessionScope
}

private struct DraftCommand: Encodable {
    let type = "draft"
    let scope: RemoteSessionScope
}

private struct DraftsCommand: Encodable {
    let type = "drafts"
}

private struct OperationsCommand: Encodable {
    let type = "operations"
    let scope: RemoteSessionScope
}

private struct BeginDraftCommand: Encodable {
    let type = "beginDraft"
    let agent: RemoteAgentScope
    let text: String
    let configuration: SessionTurnConfiguration
    let expectedRevision: String?
    let workspacePath: String?
    let draftId: String
    let createOperationId: String
    let settingsOperationId: String
}

private struct BindDraftCommand: Encodable {
    let type = "bindDraft"
    let draftId: String
    let targetScope: RemoteSessionScope
}

private struct RecordSelectionCommand: Encodable {
    let type = "recordSelection"
    let scope: RemoteSessionScope
    let configuration: SessionTurnConfiguration
    let permissionChange: SessionPermissionChange
    let expectedRevision: String?
    let operationId: String
}

private struct QueueMessageCommand: Encodable {
    let type = "queueMessage"
    let scope: RemoteSessionScope
    let text: String
    let expectedRevision: String
    let expectedTurnConfig: SessionTurnConfiguration
    let attachments: [SessionQueuedAttachment]
    let mode: PromptMode
    let operationId: String
    let draftId: String
}

private struct OperationCommand: Encodable {
    let type: String
    let scope: RemoteSessionScope
    let operationId: String
}

private struct HostResultCommand: Encodable {
    let type = "recordHostResult"
    let scope: RemoteSessionScope
    let operationId: String
    let result: SessionHostResult
}

private struct SettingsCompletionCommand: Encodable {
    let type = "recordSettingsCompletion"
    let scope: RemoteSessionScope
    let operationId: String
    let configuration: SessionTurnConfiguration
    let revision: String
}

private struct AttachmentCommand: Encodable {
    let type: String
    let scope: RemoteSessionScope
    let messageId: String
    let attachmentId: String
}

private struct UploadedAttachmentCommand: Encodable {
    let type = "recordAttachmentUploaded"
    let scope: RemoteSessionScope
    let messageId: String
    let attachmentId: String
    let ref: AttachmentRef
}

private struct AttachmentFailureCommand: Encodable {
    let type = "recordAttachmentUploadFailure"
    let scope: RemoteSessionScope
    let messageId: String
    let attachmentId: String
    let code: String
}

private struct PermissionVerificationCommand: Encodable {
    let type = "resolvePermissionVerification"
    let scope: RemoteSessionScope
    let generation: Int64
    let verification: SessionPermissionVerification
}

private struct PermissionActionCommand: Encodable {
    let type = "resolvePermissionAction"
    let scope: RemoteSessionScope
    let operationId: String
    let action: JSONValue
}

private struct EmptyCommand: Encodable {
    let type: String
}

private struct RequestStopCommand: Encodable {
    let type = "requestStop"
    let scope: RemoteSessionScope
    let runId: String
    let operationId: String
}

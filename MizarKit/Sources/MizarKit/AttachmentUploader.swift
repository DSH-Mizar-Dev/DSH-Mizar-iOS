//
//  AttachmentUploader.swift
//  MizarKit
//
//  Carrying a file to the host over the socket that is already open.
//
//  The Mizar protocol has no binary frame, so an attachment travels as four
//  unary calls: `upload.begin`, one `upload.chunk` per 128 KiB slice,
//  `upload.finish`, and `upload.abort` when something goes wrong. That is slower
//  than a second connection would be and it is the right trade: one socket means
//  the attachment shares the connection's authentication and its reconnect, and a
//  phone that moves from Wi-Fi to cellular mid-upload does not have two
//  credentials to keep in sync.
//
//  The uploader is deliberately mechanical. It slices, it sends, it reports
//  progress — it does not decide what is too large, what media type a file is,
//  or whether the account is allowed to attach anything. Those are product rules
//  and they live where the operator is, in the app. What lives here is the wire
//  sequence, and the one promise worth testing: a failed upload leaves no
//  half-open session on the host, because every failure path aborts.
//

import Foundation

/// What kind of attachment this is.
///
/// The host treats the two differently: an image is handed to the model as image
/// content, a file as an uploaded file the session can read. That difference is
/// the only reason the kind exists.
public enum AttachmentKind: String, Codable, Sendable, CaseIterable {
    /// A photo, normalised to JPEG or PNG before upload.
    case image
    /// Any file.
    case file
}

/// An attachment the host has finished receiving.
///
/// This is what `upload.finish` returns and what `session.prompt` takes in
/// `attachmentIds`. The size is the host's count of the bytes it stored, not the
/// phone's: the two disagree only when something went wrong, and the host's
/// answer is the authoritative one.
public struct AttachmentRef: Codable, Sendable, Equatable, Identifiable {
    /// The host's id for the stored attachment.
    public let attachmentId: String
    /// Image or file.
    public let kind: AttachmentKind
    /// The file name the host stored.
    public let name: String
    /// The media type.
    public let mediaType: String
    /// The stored byte size.
    public let byteSize: Int

    public init(
        attachmentId: String,
        kind: AttachmentKind,
        name: String,
        mediaType: String,
        byteSize: Int,
    ) {
        self.attachmentId = attachmentId
        self.kind = kind
        self.name = name
        self.mediaType = mediaType
        self.byteSize = byteSize
    }

    public var id: String { attachmentId }
}

/// A chunked upload over the authenticated socket.
///
/// The wire sequence is owned by Mizar-Core (`UploadCore`); this type performs
/// each returned bridge call and reports progress.
public struct AttachmentUploader: Sendable {
    /// The chunk size the protocol documents.
    public static let chunkBytes = 131_072

    /// Dispatch one bridge method.
    public typealias Call = @Sendable (_ method: String, _ payload: JSONValue) async throws -> JSONValue?

    private let call: Call

    /// - Parameter call: how to reach the host, injectable for tests.
    public init(call: @escaping Call) {
        self.call = call
    }

    /// Upload one file and return the host's record of it.
    public func upload(
        sessionId: String,
        kind: AttachmentKind,
        name: String,
        mediaType: String,
        data: Data,
        progress: (@Sendable (Double) -> Void)? = nil,
    ) async throws -> AttachmentRef {
        let core = UploadCore(
            sessionId: sessionId,
            kind: kind == .image ? .image : .file,
            name: name,
            mediaType: mediaType,
            data: data,
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        while true {
            try Task.checkCancellation()
            guard let pending = core.pendingCall() else {
                throw MizarError(
                    code: "UPLOAD_FAILED",
                    message: "the upload ended without a result",
                )
            }
            let payload = (try? decoder.decode(
                JSONValue.self,
                from: Data(pending.payloadJson.utf8),
            )) ?? .null
            let step: UploadStepInfo
            var callFailure: (any Error)?
            do {
                let result = try await call(pending.method, payload)
                let resultJson: String?
                if let result {
                    let encoded = try encoder.encode(result)
                    resultJson = String(decoding: encoded, as: UTF8.self)
                } else {
                    resultJson = nil
                }
                step = try core.handleResult(resultJson: resultJson)
            } catch let error as MizarError {
                callFailure = error
                step = try core.handleFailure(
                    method: pending.method,
                    code: error.code,
                    message: error.message,
                    retryable: error.retryable,
                )
            } catch {
                // A non-host failure (cancellation or transport) still aborts
                // best-effort, but the original error is the one reported.
                let failureStep = try? core.handleFailure(
                    method: pending.method,
                    code: "CANCELLED",
                    message: "the upload was cancelled",
                    retryable: false,
                )
                if let abort = failureStep?.call {
                    let abortPayload = (try? decoder.decode(
                        JSONValue.self,
                        from: Data(abort.payloadJson.utf8),
                    )) ?? .null
                    _ = try? await call(abort.method, abortPayload)
                }
                throw error
            }
            for value in step.progress { progress?(value) }
            if let attachment = step.attachment {
                return Self.attachment(attachment)
            }
            if let error = step.error {
                throw MizarError(code: error.code, message: error.message, retryable: error.retryable)
            }
            if step.call == nil {
                if let error = callFailure { throw error }
            }
        }
    }

    private static func attachment(_ info: AttachmentRefInfo) -> AttachmentRef {
        AttachmentRef(
            attachmentId: info.attachmentId,
            kind: info.kind == .image ? .image : .file,
            name: info.name,
            mediaType: info.mediaType,
            byteSize: Int(info.byteSize),
        )
    }
}

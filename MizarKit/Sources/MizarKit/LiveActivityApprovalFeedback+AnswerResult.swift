//
//  LiveActivityApprovalFeedback+AnswerResult.swift
//  MizarKit
//
//  App-side mapping from an approval answer to the presentation feedback. Kept
//  out of LiveActivityPresentation.swift so the widget extension does not link
//  the approval/network stack.
//

import Foundation

extension LiveActivityApprovalFeedback {
    public static func answerResult(
        _ result: LiveActivityAnswers.Result,
        outcome: ApprovalOutcome,
    ) -> Self {
        switch result {
        case .accepted:
            return .init(
                phase: outcome == .allowedOnce ? .accepted : .rejected,
                message: outcome == .allowedOnce ? String(localized: "Allowed once") : String(localized: "Rejected"),
            )
        case .unavailable:
            return .init(phase: .failed, message: String(localized: "Could not connect. Try again."))
        case .rejected:
            return .init(phase: .failed, message: String(localized: "Request changed. Open details."))
        case .unknown:
            return .init(phase: .unknown, message: String(localized: "Result unknown. Open details to check."))
        }
    }
}

import Foundation
import MizarKit

/// The `push.register` object, built in the Rust core.
///
/// The app registration omits `platform` and may include `mutedKinds`. The
/// multi-host monitor includes `platform` and never includes `mutedKinds`.
/// Optional tokens are omitted when absent. An empty muted list omits the key.
enum PushRegistrationPayload {
    /// One registration object, or `nil` when the observation time is not a
    /// whole millisecond that fits in an integer.
    static func object(
        token: String,
        includePlatform: Bool,
        environment: String,
        locale: String,
        deviceClass: String,
        liveActivityToken: String?,
        liveActivityStartToken: String?,
        mutedKinds: [String],
    ) -> JSONValue? {
        let observed = LiveActivityPushTokenStore.observedAt
        guard observed.isFinite, let observedAt = Int64(exactly: observed) else {
            return nil
        }
        let json = CoreHandle().pushRegisterJson(fields: PushRegister(
            token: token,
            includePlatform: includePlatform,
            environment: environment,
            locale: locale,
            deviceClass: deviceClass,
            liveActivityVersion: 2,
            observedAtMs: observedAt,
            liveActivityToken: liveActivityToken ?? "",
            includeLiveActivityToken: liveActivityToken != nil,
            liveActivityStartToken: liveActivityStartToken ?? "",
            includeStartToken: liveActivityStartToken != nil,
            mutedKinds: mutedKinds,
        ))
        return try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }
}

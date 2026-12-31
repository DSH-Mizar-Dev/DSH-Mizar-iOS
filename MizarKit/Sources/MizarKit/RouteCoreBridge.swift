import Foundation

/// Conversion between `PairedHost.Endpoint` and the Rust route enum.
enum RouteCoreBridge {
    static let core = CoreHandle()

    static func endpoint(_ endpoint: PairedHost.Endpoint) -> RouteEndpoint {
        switch endpoint {
        case .direct(let authority):
            return .direct(authority: authority)
        case .p2p(let relayBaseURL, let endpointId):
            return .p2p(relayBaseUrl: relayBaseURL, endpointId: endpointId)
        case .relay(let baseURL):
            return .relay(baseUrl: baseURL)
        }
    }

    static func endpoint(_ endpoint: RouteEndpoint) -> PairedHost.Endpoint {
        switch endpoint {
        case .direct(let authority):
            return .direct(authority: authority)
        case .p2p(let relayBaseUrl, let endpointId):
            return .p2p(relayBaseURL: relayBaseUrl, endpointId: endpointId)
        case .relay(let baseUrl):
            return .relay(baseURL: baseUrl)
        }
    }
}

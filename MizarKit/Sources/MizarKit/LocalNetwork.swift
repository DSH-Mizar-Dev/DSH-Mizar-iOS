//
//  LocalNetwork.swift
//  MizarKit
//
//  Whether a direct address is the operator's own network.
//
//  The app reaches a computer over one of two kinds of route: straight at an
//  address the pairing knows, or through the relay. The direct route costs the
//  operator nothing beyond their own network, and the relay is what a paid
//  account buys bandwidth on -- so "which of the two is in use" is the
//  difference between a feature that is free and one that is paid. That makes
//  this classification a product decision, not a networking detail, and it
//  belongs here where both the rule and its tests live rather than in a view.
//
//  Loopback is deliberately not local. On a phone it never appears at all; on
//  the simulator it is how the app talks to the test fixture running on the
//  Mac, and counting it would turn every UI test into a LAN-enabled account.
//  Everything else that is direct counts: a Wi-Fi address, a link-local
//  address, a `.local` name, a tailnet address. They all share the property
//  this rule is about -- the bytes do not pass through the relay.
//

import Foundation

/// The rule that says whether a direct address is on the operator's own network.
public enum LocalNetwork {
    private static let core = CoreHandle()

    /// Whether an authority is a local-network route.
    public static func isLocal(authority: String) -> Bool {
        core.localNetworkIsLocal(authority: authority)
    }

    /// Whether an authority dials this device itself.
    public static func isLoopback(authority: String) -> Bool {
        core.localNetworkIsLoopback(authority: authority)
    }

    /// Why an authority is not a local-network route, when it is not.
    public static func reasonNotLocal(authority: String) -> String? {
        core.localNetworkReasonNotLocal(authority: authority)
    }
}

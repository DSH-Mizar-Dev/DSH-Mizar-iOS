//
//  AgentTargetTests.swift
//  DSH-MizarTests
//
//  The phone's Agent picker has seven destinations: DSH, Claude Code,
//  Codex GUI, Codex CLI, OpenCode, Grok and Antigravity. The host scopes
//  by engine, so the Codex GUI/CLI bit is the phone's own filter over
//  `SessionRow.source`.
//

import Foundation
import MizarKit
import Testing
@testable import DSH_Mizar

@MainActor
struct AgentTargetTests {
    @Test func thePickerHasSevenDestinationsInOrder() {
        #expect(AgentTarget.all.map(\.title) == [
            "DSH", "Claude Code", "Codex GUI", "Codex CLI", "OpenCode", "Grok",
            "Antigravity",
        ])
        #expect(AgentTarget.all.map(\.id) == [
            "dsh", "claude", "codex-gui", "codex-cli", "opencode", "grok",
            "antigravity",
        ])
        #expect(AgentTarget.all.count == 7)
    }

    @Test func dshClaudeOpenCodeGrokAndAntigravityAreEnginesWithNoSurface() {
        #expect(
            AgentTarget.all.filter { $0.surface == nil }.map(\.engine)
                == [.dsh, .claude, .opencode, .grok, .antigravity]
        )
    }

    @Test func openCodeHasNoSurfaceAndIsAKnownAgentPrefix() {
        let opencode = AgentTarget(engine: .opencode, surface: nil)
        #expect(opencode.id == "opencode")
        #expect(opencode.surface == nil)
        #expect(opencode.isExperimental)
        #expect(!AgentEngine.opencode.hasSurfaces)
        #expect(AgentEngine.opencode.wireName == "opencode")
        // Only Codex splits into two rows; Claude Code is unified.
        #expect(!AgentEngine.claude.hasSurfaces)
        #expect(AgentEngine.codex.hasSurfaces)
        #expect(WorkspaceCatalog.knownAgents.contains("opencode"))
        #expect(WorkspaceCatalog.knownAgents.contains("grok"))
        #expect(WorkspaceCatalog.knownAgents.contains("antigravity"))
        #expect(!AgentEngine.grok.hasSurfaces)
        #expect(AgentEngine.grok.wireName == "grok")
        #expect(!AgentEngine.antigravity.hasSurfaces)
        #expect(AgentEngine.antigravity.wireName == "antigravity")
        #expect(AgentEngine.antigravity.title == "Antigravity")
        #expect(AgentEngine.antigravity.shortTitle == "AGY")
        #expect(AgentTarget(engine: .antigravity, surface: nil).shortTitle == "AGY")
        let session = SessionRow(
            sessionId: "opencode:s1", updatedAt: 1, running: false, blank: false,
            agentAvailable: true, cwd: "/tmp",
        )
        #expect(session.namedEngine == "opencode")
    }

    @Test func sixTargetsAreMarkedExperimental() {
        #expect(AgentTarget.all.filter(\.isExperimental).count == 6)
        #expect(AgentTarget.all.first?.isExperimental == false)
        let gui = AgentTarget(engine: .codex, surface: .gui)
        #expect(gui.experimentalTitle.contains(gui.experimentalSuffix))
        #expect(gui.experimentalTitle.hasPrefix("Codex GUI"))
        let claude = AgentTarget(engine: .claude, surface: nil)
        #expect(claude.title == "Claude Code")
        #expect(claude.shortTitle == "Claude")
        #expect(AgentTarget(engine: .claude, surface: .gui).title == "Claude Code")
        #expect(AgentTarget(engine: .claude, surface: .cli).shortTitle == "Claude")
        let opencode = AgentTarget(engine: .opencode, surface: nil)
        #expect(opencode.experimentalTitle.hasPrefix("OpenCode"))
        #expect(opencode.experimentalTitle.contains(opencode.experimentalSuffix))
        let antigravity = AgentTarget(engine: .antigravity, surface: nil)
        #expect(antigravity.experimentalTitle.hasPrefix("Antigravity"))
        #expect(antigravity.experimentalTitle.contains(antigravity.experimentalSuffix))
    }

    @Test func sourceDecodesFromTheHostRow() throws {
        let json = """
        {"sessionId":"claude:s1","updatedAt":1,"running":false,"blank":false,
         "agentAvailable":true,"cwd":"/tmp","origin":null,
         "engine":"claude","source":"claude_desktop"}
        """.data(using: .utf8)!
        let row = try JSONDecoder().decode(SessionRow.self, from: json)
        #expect(row.source == "claude_desktop")
        #expect(row.namedEngine == "claude")
    }

    @Test func theLampFollowsPersistentBridgeNotRunningTurns() {
        let target = AgentTarget(engine: .claude, surface: nil)
        let bridged = HostEngine(
            id: "claude",
            label: "Claude Code",
            connected: true,
            engaged: true,
            available: true,
            configured: true,
        )
        #expect(AppModel.agentAvailable(target, presence: bridged, choices: [.claude]))
        let idleButUnbridged = HostEngine(
            id: "claude",
            label: "Claude Code",
            connected: true,
            engaged: false,
            available: true,
            configured: true,
        )
        #expect(!AppModel.agentAvailable(target, presence: idleButUnbridged, choices: [.claude]))
        let missing = HostEngine(
            id: "claude",
            label: "Claude Code",
            connected: false,
            engaged: false,
            available: false,
            configured: true,
        )
        #expect(!AppModel.agentAvailable(target, presence: missing, choices: [.claude]))
    }

    @Test func anOlderHostWithoutBridgeFieldsKeepsTheMembershipFallback() {
        let target = AgentTarget(engine: .claude, surface: nil)
        let old = HostEngine(id: "claude", label: "Claude Code", connected: true)
        #expect(AppModel.agentAvailable(target, presence: old, choices: [.claude]))
        #expect(!AppModel.agentAvailable(target, presence: old, choices: [.dsh]))
    }

    @Test func guiAndCLISplitOneEnginesRows() {
        let rows = [
            SessionRow(
                sessionId: "codex:gui", updatedAt: 3, running: false, blank: false,
                agentAvailable: true, cwd: "/tmp", source: "codex_desktop",
            ),
            SessionRow(
                sessionId: "codex:cli", updatedAt: 2, running: false, blank: false,
                agentAvailable: true, cwd: "/tmp", source: nil,
            ),
            SessionRow(
                sessionId: "opencode:row", updatedAt: 1, running: false, blank: false,
                agentAvailable: true, cwd: "/tmp", source: nil,
            ),
        ]
        #expect(AppModel.surfaced(rows, to: .gui).map(\.sessionId) == [
            "codex:gui",
        ])
        #expect(AppModel.surfaced(rows, to: .cli).map(\.sessionId) == [
            "codex:cli", "opencode:row",
        ])
        #expect(AppModel.surfaced(rows, to: nil).count == 3)
    }

    @Test func disconnectedHostReportsEveryAgentOfflineAndStillSwitchesTargets() async throws {
        let hostId = "host-offline"
        let origin = "https://offline.example.test"
        let suite = "AgentTargetTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(storage: UserDefaultsSettingsStorage(defaults: defaults))
        settings.values.serverMode = .selfHosted
        settings.values.selfHostedOrigin = origin
        let model = AppModel(
            credentials: InMemoryCredentialStore(),
            conversations: InMemoryConversationCache(),
            index: InMemorySessionIndexStore(),
            settings: settings,
            accountStore: InMemoryAccountStore(),
        )
        RelayTier.setCustomOrigin(nil)
        defer { RelayTier.setCustomOrigin(nil) }
        let scope = try #require(RemoteAgentScope(
            serverMode: .selfHosted,
            canonicalOrigin: origin,
            hostId: hostId,
            agentId: "dsh",
        ))
        let snapshot = try #require(FirstScreenSnapshot(
            scope: scope,
            hostCapabilities: [],
            agents: [FirstScreenAgent(id: "dsh")],
            sessions: [],
            workspaces: [],
            usage: .unsupported,
            modelCatalog: nil,
            permissionsCatalog: nil,
            savedAt: Date(),
        ))
        let opened = await model.applyOnboardingFirstScreen(
            snapshot,
            host: PairedHost(
                hostId: hostId,
                hostName: "Mac",
                authority: nil,
                deviceId: hostId,
                deviceToken: "",
                baseURL: nil,
                engine: "dsh",
                knownEngines: ["dsh", "claude", "codex"],
            ),
        )
        try #require(opened)
        #expect(!model.isConnected)
        for target in AgentTarget.all {
            #expect(!model.isAgentAvailable(target))
        }
        let codexGUI = AgentTarget(engine: .codex, surface: .gui)
        await model.chooseAgent(codexGUI)
        #expect(model.agentTarget == codexGUI)
        #expect(model.browsingOfflineAgent)
        let codexCLI = AgentTarget(engine: .codex, surface: .cli)
        await model.chooseAgent(codexCLI)
        #expect(model.agentTarget == codexCLI)
    }

    @Test func offlineAgentSwitchOnlyLoadsTheExactDSHScope() async throws {
        let hostId = "host-offline"
        let origin = "https://offline.example.test"
        let suite = "AgentTargetTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        RelayTier.setCustomOrigin(nil)
        defer { RelayTier.setCustomOrigin(nil) }

        let server = try #require(RemoteServerScope(
            serverMode: .selfHosted,
            canonicalOrigin: origin,
        ))
        let openCodeScope = try #require(RemoteStorageScope(
            server: server,
            hostId: hostId,
            agentId: "opencode",
        ))
        let dshScope = try #require(RemoteStorageScope(
            server: server,
            hostId: hostId,
            agentId: "dsh",
        ))
        let foreignScope = try #require(RemoteStorageScope(
            server: server,
            hostId: hostId,
            agentId: "codex",
        ))
        let dsh = AgentTarget(engine: .dsh, surface: nil)
        let openCode = AgentTarget(engine: .opencode, surface: nil)
        let dshSessionId = "cached"
        let openCodeRow = SessionRow(
            sessionId: "opencode:visible",
            updatedAt: 2,
            running: false,
            blank: false,
            agentAvailable: true,
            cwd: "/tmp",
        )

        func openCodeModel() async throws -> (
            AppModel, InMemoryConversationCache, InMemorySessionIndexStore
        ) {
            let conversations = InMemoryConversationCache()
            let index = InMemorySessionIndexStore()
            let settings = AppSettings(storage: UserDefaultsSettingsStorage(defaults: defaults))
            settings.values.serverMode = .selfHosted
            settings.values.selfHostedOrigin = origin
            let model = AppModel(
                credentials: InMemoryCredentialStore(),
                conversations: conversations,
                index: index,
                settings: settings,
                accountStore: InMemoryAccountStore(),
            )
            let scope = try #require(RemoteAgentScope(
                serverMode: .selfHosted,
                canonicalOrigin: origin,
                hostId: hostId,
                agentId: "opencode",
            ))
            let snapshot = try #require(FirstScreenSnapshot(
                scope: scope,
                hostCapabilities: [],
                agents: [FirstScreenAgent(id: "opencode")],
                sessions: [openCodeRow],
                workspaces: [],
                usage: .unsupported,
                modelCatalog: nil,
                permissionsCatalog: nil,
                savedAt: Date(),
            ))
            let opened = await model.applyOnboardingFirstScreen(
                snapshot,
                host: PairedHost(
                    hostId: hostId,
                    hostName: "Mac",
                    authority: nil,
                    deviceId: hostId,
                    deviceToken: "",
                    baseURL: nil,
                    engine: "opencode",
                    knownEngines: ["dsh", "opencode", "codex"],
                ),
            )
            try #require(opened)
            #expect(model.agentTarget == openCode)
            #expect(!model.isConnected)
            let scoped = ScopedConversationCache(base: conversations, scope: openCodeScope)
            await scoped.save(CachedConversation(
                sessionId: openCodeRow.sessionId,
                items: [.message(
                    id: "opencode-message",
                    role: .user,
                    text: "OpenCode body",
                    at: Date(timeIntervalSince1970: 1),
                )],
                throughSeq: 1,
            ))
            return (model, conversations, index)
        }

        func seedDSHCache(
            scope: RemoteStorageScope,
            conversations: InMemoryConversationCache,
            index: InMemorySessionIndexStore,
            text: String,
        ) async throws {
            let scopedIndex = ScopedSessionIndexStore(base: index, scope: scope)
            let saved = await scopedIndex.saveChecked(SessionIndex(
                hostId: hostId,
                sessions: [SessionRow(
                    sessionId: dshSessionId,
                    updatedAt: 1,
                    running: false,
                    blank: false,
                    agentAvailable: true,
                    cwd: "/tmp",
                )],
                titles: [dshSessionId: "Cached DSH session"],
            ))
            try #require(saved == .persisted)
            let scopedConversations = ScopedConversationCache(
                base: conversations,
                scope: scope,
            )
            await scopedConversations.save(CachedConversation(
                sessionId: dshSessionId,
                items: [.message(
                    id: "dsh-message",
                    role: .user,
                    text: text,
                    at: Date(timeIntervalSince1970: 1),
                )],
                throughSeq: 1,
            ))
        }

        var fixture = try await openCodeModel()
        try await seedDSHCache(
            scope: dshScope,
            conversations: fixture.1,
            index: fixture.2,
            text: "exact DSH body",
        )
        fixture.0.beginAgentSwitch(dsh)
        try await waitForAgentSwitch(fixture.0)
        #expect(fixture.0.agentSwitchError == nil)
        #expect(fixture.0.agentTarget == dsh)
        #expect(fixture.0.browsingOfflineAgent)
        #expect(fixture.0.phase == .ready)
        #expect(!fixture.0.firstLoad)
        #expect(!fixture.0.isConnected)
        #expect(fixture.0.sessions.map(\.sessionId) == [dshSessionId])
        let cached = try #require(await fixture.0.cachedConversation(for: dshSessionId))
        #expect(cached.items.map(\.id) == ["dsh-message"])
        #expect(await fixture.0.cachedConversation(for: openCodeRow.sessionId) == nil)

        fixture = try await openCodeModel()
        fixture.0.beginAgentSwitch(dsh)
        try await waitForAgentSwitch(fixture.0)
        #expect(fixture.0.agentSwitchError != nil)
        #expect(fixture.0.agentTarget == openCode)
        #expect(fixture.0.phase == .ready)
        #expect(fixture.0.agentSwitchTarget == dsh)
        #expect(fixture.0.sessions.map(\.sessionId) == [openCodeRow.sessionId])

        fixture = try await openCodeModel()
        try await seedDSHCache(
            scope: foreignScope,
            conversations: fixture.1,
            index: fixture.2,
            text: "foreign scope body",
        )
        fixture.0.beginAgentSwitch(dsh)
        try await waitForAgentSwitch(fixture.0)
        #expect(fixture.0.agentSwitchError != nil)
        #expect(fixture.0.agentTarget == openCode)
        #expect(fixture.0.phase == .ready)
        #expect(fixture.0.agentSwitchTarget == dsh)
        #expect(fixture.0.sessions.map(\.sessionId) == [openCodeRow.sessionId])
        #expect(await fixture.0.cachedConversation(for: dshSessionId) == nil)
    }

    private func waitForAgentSwitch(_ model: AppModel) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while model.agentSwitchTarget != nil,
              model.agentSwitchError == nil,
              ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.agentSwitchTarget == nil || model.agentSwitchError != nil)
    }
}

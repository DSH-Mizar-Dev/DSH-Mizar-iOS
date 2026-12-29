//
//  AgentTargetScopeTests.swift
//  DSH-MizarTests
//

import Testing
@testable import DSH_Mizar

@Suite("Agent target scope")
struct AgentTargetScopeTests {
    @Test("engine and surface produce distinct durable scope keys")
    func engineAndSurfaceAreSeparate() {
        let codexGUI = AgentTarget(engine: .codex, surface: .gui)
        let codexCLI = AgentTarget(engine: .codex, surface: .cli)
        let claude = AgentTarget(engine: .claude, surface: nil)

        #expect(codexGUI.id == "codex-gui")
        #expect(codexCLI.id == "codex-cli")
        #expect(codexGUI.id != codexCLI.id)
        #expect(claude.id == "claude")
        #expect(claude.id != codexCLI.id)
    }

    @Test("an older target without a surface keeps the reliable engine fallback")
    func legacyTargetFallsBackToEngine() {
        #expect(AgentTarget(engine: .claude, surface: nil).id == "claude")
        #expect(AgentTarget(engine: .codex, surface: nil).id == "codex")
    }
}

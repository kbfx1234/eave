import XCTest
@testable import Eave
@testable import EaveCore

/// Two hosts whose integrated terminals were unreachable from the island:
/// Orca (#302) and Zed (#307). Both hand their PTY a rebuilt environment, so
/// bundle-id-based routing never fired and the click fell through to a generic
/// fallback — a blank Terminal.app window for Orca, nothing at all for Zed.
final class OrcaAndZedActivationTests: XCTestCase {

    // MARK: - Orca

    func testOrcaChatWithOnlyBundleIdSelectsItsWorktree() {
        var session = SessionSnapshot()
        session.source = "kiro"
        session.termBundleId = "com.stablyai.orca"
        session.cwd = "/Users/me/orca/workspaces/bucket/sabrefish"

        XCTAssertEqual(session.terminalName, "Orca")
        XCTAssertEqual(
            TerminalActivator.orcaTarget(for: session),
            .worktree("path:/Users/me/orca/workspaces/bucket/sabrefish")
        )
    }

    func testOrcaTerminalHandleTakesPriorityOverWorktree() {
        var session = SessionSnapshot()
        session.orcaWorktreeId = "repo-id::/Users/me/orca/workspaces/bucket/sabrefish"
        XCTAssertEqual(
            TerminalActivator.orcaTarget(for: session),
            .worktree("id:repo-id::/Users/me/orca/workspaces/bucket/sabrefish")
        )
        session.orcaTerminalHandle = "term_abc123"
        XCTAssertEqual(TerminalActivator.orcaTarget(for: session), .terminal("term_abc123"))
    }

    func testRexSessionWithAWorkingDirectoryIsNotRoutedToOrca() {
        var session = SessionSnapshot()
        session.termBundleId = "com.superlogical.rex"
        session.cwd = "/Users/me/orca/workspaces/bucket/sabrefish"

        XCTAssertNil(TerminalActivator.orcaTarget(for: session))
    }

    func testOrcaEnvIsCapturedFromTheHookPayload() throws {
        var sessions: [String: SessionSnapshot] = ["s": SessionSnapshot()]
        let event = try makeEvent([
            "_orca_terminal_handle": "term_abc123",
            "_orca_worktree_id": "wt_1on1",
            "_orca_agent_session_id": "50fde43c-c561-4ecf-a776-16709da3c17b",
        ])

        extractMetadata(into: &sessions, sessionId: "s", event: event)

        XCTAssertEqual(sessions["s"]?.orcaTerminalHandle, "term_abc123")
        XCTAssertEqual(sessions["s"]?.orcaWorktreeId, "wt_1on1")
        XCTAssertEqual(sessions["s"]?.orcaAgentSessionId, "50fde43c-c561-4ecf-a776-16709da3c17b")
    }

    func testOrcaWorktreeDisplayNameIncludesRepoAndWorktree() {
        var session = SessionSnapshot()
        session.cwd = "/Users/me/orca/workspaces/parkenvnl/kraken"
        XCTAssertEqual(session.displayName, "parkenvnl/kraken")

        session.cwd = "/Users/me/code/parkenvnl"
        XCTAssertEqual(session.displayName, "parkenvnl")
    }

    func testOrcaBotResolvesNameFromBotJsonAndRoutesAsBot() {
        let originalReader = SessionSnapshot.orcaBotConfigData
        defer {
            SessionSnapshot.orcaBotConfigData = originalReader
            SessionSnapshot.resetOrcaBotNameCache()
        }
        SessionSnapshot.resetOrcaBotNameCache()
        SessionSnapshot.orcaBotConfigData = { path in
            guard path == "/Users/me/.orca/bots/parktopo3d" else { return nil }
            return Data(#"{"id":"bot-1","name":"ParkTopo3D"}"#.utf8)
        }

        var session = SessionSnapshot()
        session.termBundleId = "com.stablyai.orca"
        session.orcaWorktreeId = "folder:e19933a8-9724-4d96-8f89-88ad2f83ef45"
        session.orcaAgentSessionId = "50fde43c-c561-4ecf-a776-16709da3c17b"
        session.cwd = "/Users/me/.orca/bots/parktopo3d"

        XCTAssertEqual(session.displayName, "ParkTopo3D")
        XCTAssertEqual(session.terminalName, "Orca Bot")
        XCTAssertEqual(
            TerminalActivator.orcaTarget(for: session),
            .bot(slug: "parktopo3d", chatId: "50fde43c-c561-4ecf-a776-16709da3c17b", displayName: "ParkTopo3D")
        )
    }

    func testParsePrimaryOrcaBotChatIdPrefersOpenMostRecentChat() {
        let json = """
        {
          "ok": true,
          "result": {
            "bot": "ParkTopo3D",
            "chats": [
              {"id": "closed-newer", "closed": true, "home": false, "lastActivityAt": 9000},
              {"id": "open-home", "closed": false, "home": true, "lastActivityAt": 5000},
              {"id": "open-latest", "closed": false, "home": false, "lastActivityAt": 7000}
            ]
          }
        }
        """
        XCTAssertEqual(
            TerminalActivator.parsePrimaryOrcaBotChatId(from: Data(json.utf8)),
            "open-latest"
        )
    }

    func testOrcaStructuredChatUsesAgentSessionIdWhenNoTerminalHandleOrGitWorktree() {
        var session = SessionSnapshot()
        session.termBundleId = "com.stablyai.orca"
        session.orcaAgentSessionId = "0c8346b7-1177-49a8-8263-b2b031779d73"
        session.cwd = "/Users/me/code/Demo/vpn"

        XCTAssertEqual(session.terminalName, "Orca")
        XCTAssertEqual(
            TerminalActivator.orcaTarget(for: session),
            .agentSession(id: "0c8346b7-1177-49a8-8263-b2b031779d73", fallbackCwd: "/Users/me/code/Demo/vpn")
        )
    }

    func testParseOrcaAgentPlaceExtractsWorktreeAndWorkspace() throws {
        let json = """
        {
          "ok": true,
          "result": {
            "orcaSessionId": "0c8346b7-1177-49a8-8263-b2b031779d73",
            "places": [{
              "worktreeId": "repo-1::/Users/me/code/Demo/vpn::workspace:8d5f",
              "workspace": "anchovy"
            }]
          }
        }
        """
        let place = try XCTUnwrap(TerminalActivator.parseOrcaAgentPlace(from: Data(json.utf8)))
        XCTAssertEqual(place.worktreeId, "repo-1::/Users/me/code/Demo/vpn::workspace:8d5f")
        XCTAssertEqual(place.workspace, "anchovy")
    }

    func testOrcaIsLabelledEvenWhenItStrippedTermProgram() {
        var session = SessionSnapshot()
        session.orcaTerminalHandle = "term_abc123"
        // Claude Agent Teams sessions arrive with neither TERM_PROGRAM nor a
        // bundle id; without the ORCA_* fallback this read as an unknown terminal.
        XCTAssertEqual(session.terminalName, "Orca")
    }

    func testTwoWorktreesOfOneRepoCarryDistinctTerminalHandles() throws {
        // The whole point of the handle: both cards share the repo name, so a
        // title match cannot tell them apart — only the handle can.
        var sessions: [String: SessionSnapshot] = [
            "main": SessionSnapshot(),
            "child": SessionSnapshot(),
        ]
        extractMetadata(
            into: &sessions,
            sessionId: "main",
            event: try makeEvent(["_orca_terminal_handle": "term_main", "cwd": "/Users/me/bucket"])
        )
        extractMetadata(
            into: &sessions,
            sessionId: "child",
            event: try makeEvent(["_orca_terminal_handle": "term_1on1", "cwd": "/Users/me/orca/workspaces/bucket/1on1"])
        )

        XCTAssertNotEqual(sessions["main"]?.orcaTerminalHandle, sessions["child"]?.orcaTerminalHandle)
    }

    // MARK: - Zed

    func testZedTerminalResolvesToItsBundleIdFromTermProgramAlone() {
        XCTAssertEqual(TerminalActivator.termProgramToIDEBundleId["zed"], "dev.zed.Zed")
    }

    func testZedSessionWithoutABundleIdStillCountsAsAnIDETerminal() {
        var session = SessionSnapshot()
        session.termApp = "zed"
        XCTAssertTrue(
            session.isIDETerminal,
            "Zed gives its terminal a rebuilt env with no __CFBundleIdentifier"
        )
    }

    func testAPlainTerminalWithoutABundleIdIsStillNotAnIDETerminal() {
        var session = SessionSnapshot()
        session.termApp = "Ghostty"
        XCTAssertFalse(session.isIDETerminal)
    }

    // MARK: - Helpers

    private func makeEvent(_ extra: [String: Any]) throws -> HookEvent {
        var payload: [String: Any] = [
            "hook_event_name": "SessionStart",
            "session_id": "s",
        ]
        for (key, value) in extra { payload[key] = value }
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try XCTUnwrap(HookEvent(from: data))
    }
}

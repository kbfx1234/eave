import XCTest
@testable import Eave
import EaveCore

/// "eave" is part of ordinary words, so nothing of the user's that merely
/// contains it may be taken for Eave's.
@MainActor
final class HookOwnershipTests: XCTestCase {
    private let foreign = [
        "/usr/local/bin/weave --hook",
        "~/bin/leave-hook.sh",
        "/opt/heaven/run.sh",
        "/Users/beaver/my-hook.sh",
        "/Users/x/.weave/weave-bridge --source claude",
        "python3 ~/tools/leave-remote-hook.py",
        "node /x/weave-opencode.js",
        "/x/plugins/weave.js",
        "/x/.kiro/hooks/weave.json",
        "my-eave-bridge --source claude",
    ]

    func testForeignCommandsAreNeverOurs() {
        for command in foreign {
            XCTAssertFalse(AppIdentity.ownSignature.matches(command), command)
            XCTAssertFalse(AppIdentity.legacySignature.matches(command), command)
            let hooks: [String: Any] = ["Stop": [["hooks": [["type": "command", "command": command]]]]]
            XCTAssertTrue(HookHealthInspector.extractOurHookCommands(from: hooks).isEmpty, command)
            XCTAssertEqual(ConfigInstaller.removeManagedHookEntries(from: hooks) as NSDictionary,
                           hooks as NSDictionary, command)
        }
    }

    func testOwnAndLegacyCommandsAreToldApart() {
        for command in ["~/.eave/eave-hook.sh", "\"/Users/a b/.eave/eave-bridge\" --source codex",
                        "python3 ~/.eave/eave-remote-hook.py", "file:///x/plugins/eave.js"] {
            XCTAssertTrue(AppIdentity.ownSignature.matches(command), command)
            XCTAssertFalse(AppIdentity.legacySignature.matches(command), command)
        }
        let old = "~/.\(AppIdentity.legacySlug)/\(AppIdentity.legacySlug)-hook.sh"
        XCTAssertTrue(AppIdentity.legacySignature.matches(old))
        XCTAssertFalse(AppIdentity.ownSignature.matches(old))
        // An install or uninstall of ours never takes CodeIsland's entry with it.
        let hooks: [String: Any] = ["Stop": [["hooks": [["type": "command", "command": old]]]]]
        XCTAssertEqual(ConfigInstaller.removeManagedHookEntries(from: hooks) as NSDictionary, hooks as NSDictionary)
    }

    func testCrashReportsOfOtherAppsAreNotExported() {
        for name in ["weaver.ips", "weaver-2026-01-01.ips", "Leave_2026.crash", "heaven.ips"] {
            XCTAssertFalse(DiagnosticsExporter.isOwnCrashReport(name), name)
        }
        XCTAssertTrue(DiagnosticsExporter.isOwnCrashReport("Eave-2026-01-01-120000.ips"))
        XCTAssertTrue(DiagnosticsExporter.isOwnCrashReport("eave-bridge-2026-01-01-120000.ips"))
    }

    func testForeignKimiBlockAndOpencodePluginSurvive() throws {
        let toml = "[[hooks]]\nevent = \"Stop\"\ncommand = \"/x/weave-bridge --source kimi\""
        XCTAssertEqual(ConfigInstaller.removeKimiHooks(from: toml), toml)

        let merged = try XCTUnwrap(ConfigInstaller.mergeOpencodePluginRef(
            originalContents: #"{"plugin":["weave","file:///x/leave.js"]}"#,
            pluginRef: "file:///x/plugins/eave.js", identifier: AppIdentity.slug))
        XCTAssertTrue(merged.contains("weave"))
        XCTAssertTrue(merged.contains("leave.js"))
    }

    func testRemoteInstallerRecognisesOnlyWholeNames() throws {
        let script = RemoteInstaller.configureRemoteHooksScript(
            host: RemoteHost(id: "h", name: "n", host: "example.com"), customCLIs: [])
        let start = try XCTUnwrap(script.range(of: "def is_our_command(c):"))
        let end = try XCTUnwrap(script.range(of: "re.search(r\"(?<![\\w-])(\" + \"|\".join(names)"))
        let tail = script[end.lowerBound...].prefix { $0 != "\n" }
        let program = """
        import re
        \(script[start.lowerBound..<end.lowerBound])\(tail)
        assert is_our_command("python3 ~/.eave/eave-remote-hook.py")
        assert not is_our_command("python3 ~/weave-remote-hook.py")
        assert is_our_plugin_ref("file:///h/.eave/eave-opencode-remote.js")
        for p in ["weave", "file:///x/leave.js", "/Users/beaver/heaven.js", "file:///x/weave-opencode.js"]:
            assert not is_our_plugin_ref(p), p
        """
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        python.arguments = ["python3", "-c", program]
        try python.run()
        python.waitUntilExit()
        XCTAssertEqual(python.terminationStatus, 0)
    }
}

@MainActor
final class LegacyMigrationTests: XCTestCase {
    private let old = AppIdentity.legacySlug
    private var home = ""
    private var suite = ""
    private var defaults: UserDefaults!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        home = NSTemporaryDirectory() + "legacy-migration-\(UUID())"
        try fm.createDirectory(atPath: home, withIntermediateDirectories: true)
        suite = "eave-tests-\(UUID())"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(atPath: home)
    }

    private func write(_ path: String, _ text: String) throws {
        let full = home + "/" + path
        try fm.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: full, atomically: true, encoding: .utf8)
    }

    private func read(_ path: String) -> String? {
        try? String(contentsOfFile: home + "/" + path, encoding: .utf8)
    }

    private func exists(_ path: String) -> Bool { fm.fileExists(atPath: home + "/" + path) }

    private func cli(_ source: String, _ path: String, _ format: HookFormat, key: String = "hooks",
                     events: [(String, Int, Bool)] = [("Stop", 5, false)]) -> CLIConfig {
        CLIConfig(name: source, source: source, configPath: home + "/" + path,
                  configKey: key, format: format, events: events)
    }

    private func environment(_ clis: [CLIConfig]) -> LegacyCodeIslandMigration.Environment {
        .init(home: home, clis: clis)
    }

    private func claudeSettings(_ commands: [String]) -> String {
        let entries = commands.map { #"{"matcher":"","hooks":[{"type":"command","command":"\#($0)"}]}"# }
        return #"{"model":"opus","hooks":{"Stop":[\#(entries.joined(separator: ","))]}}"#
    }

    private var oldCommand: String { "~/.\(old)/\(old)-hook.sh" }

    // MARK: Offer and preferences

    func testOfferedOnlyOnceAndOnlyWithSomethingToMove() {
        func offer(_ done: Bool, _ folder: Bool, _ prefs: Bool, _ hooks: Bool) -> Bool {
            LegacyCodeIslandMigration.shouldOffer(
                didOffer: done, hasHomeFolder: folder, hasPreferences: prefs, hasHooks: hooks)
        }
        XCTAssertFalse(offer(false, false, false, false))
        XCTAssertTrue(offer(false, true, false, false))
        XCTAssertTrue(offer(false, false, true, false))
        XCTAssertTrue(offer(false, false, false, true))
        XCTAssertFalse(offer(true, true, true, true))
    }

    func testImportTakesAllowedKeysSkipsTheRestAndRepeatsCleanly() {
        let allowed: [String: Any] = [
            "appLanguage": "ja", "displayChoice": "auto", "hoverExpandDelay": 0.4,
            "collapseOnMouseLeave": false, "autoCollapseAfterSessionJump": true,
            "soundEnabled": true, "soundVolume": 20, "soundTaskComplete": false,
            "soundCustomPath_8bit_start": "/x.wav", "shortcut_approve_keyCode": 5,
            "showUsageStats": false, "showClaudeQuota": true, "claudeQuotaChip": "auto",
            "quotaAlertsEnabled": false, "excludedHookCwdSubstrings": "tmp",
            "remoteHosts": Data("[]".utf8), SessionSnapshot.customCLIConfigsKey: Data("[]".utf8),
        ]
        let forbidden: [String: Any] = [
            "mascotSpeed": 10, "showMultiMascotSquad": false, "esp32Enabled": true,
            "buddyName": "x", "appleCompanionEnabled": true, "hasCompletedOnboarding": true,
            "SUEnableAutomaticChecks": true, "SULastCheckTime": 1, "cli_enabled_claude": false,
            "autoApproveTools": "Bash", "pushChannels": "[]", "webhookURL": "https://example.com",
        ]
        let legacy = allowed.merging(forbidden) { a, _ in a }

        for _ in 0..<2 {
            let imported = LegacyCodeIslandMigration.importPreferences(legacy, into: defaults)
            XCTAssertEqual(Set(imported), Set(allowed.keys))
            XCTAssertEqual(defaults.string(forKey: "appLanguage"), "ja")
            XCTAssertEqual(defaults.integer(forKey: "soundVolume"), 20)
        }
        let stored = defaults.persistentDomain(forName: suite) ?? [:]
        XCTAssertEqual(Set(stored.keys), Set(allowed.keys))
    }

    // MARK: Switching hooks

    func testSwitchBacksUpInstallsAndRemovesOnlyTheOldEntries() throws {
        let original = claudeSettings([oldCommand, "/Users/beaver/my-hook.sh"])
        try write(".claude/settings.json", original)
        try write(".claude/hooks/\(old)-hook.sh", "#!/bin/sh")
        let env = environment([cli("claude", ".claude/settings.json", .claude)])

        let ok = LegacyCodeIslandMigration.switchToEave(source: "claude", in: env, defaults: defaults) { _ in
            try? self.write(".claude/settings.json",
                            self.claudeSettings([self.oldCommand, "/Users/beaver/my-hook.sh", "~/.eave/eave-hook.sh"]))
            return true
        }

        XCTAssertTrue(ok)
        let after = try XCTUnwrap(read(".claude/settings.json")).replacingOccurrences(of: "\\/", with: "/")
        XCTAssertFalse(after.contains(old))
        XCTAssertTrue(after.contains("eave-hook.sh"))
        XCTAssertTrue(after.contains("/Users/beaver/my-hook.sh"))
        XCTAssertTrue(after.contains("opus"))
        XCTAssertFalse(exists(".claude/hooks/\(old)-hook.sh"))
        let backup = try XCTUnwrap(try fm.contentsOfDirectory(atPath: home + "/.claude")
            .first { $0.hasPrefix("settings.json.eave.bak.") })
        XCTAssertEqual(read(".claude/" + backup), original)
        XCTAssertEqual(ConfigInstaller.hookIntent(for: "claude", defaults: defaults), .installed)
    }

    func testFailedInstallLeavesTheOldHooksWorking() throws {
        let original = claudeSettings([oldCommand])
        try write(".claude/settings.json", original)
        let env = environment([cli("claude", ".claude/settings.json", .claude)])

        XCTAssertFalse(LegacyCodeIslandMigration.switchToEave(
            source: "claude", in: env, defaults: defaults) { _ in false })
        XCTAssertEqual(read(".claude/settings.json"), original)
        XCTAssertEqual(ConfigInstaller.hookIntent(for: "claude", defaults: defaults), .untouched)
    }

    func testRemovalCoversPluginAndNonJSONLayouts() throws {
        let bridge = "\(home)/.\(old)/\(old)-bridge"
        try write(".config/opencode/plugins/\(old).js", "// \(old)-opencode-plugin")
        try write(".config/opencode/opencode.json", #"{"plugin":["file:///h/plugins/\#(old).js","weave"]}"#)
        try write(".config/mimocode/plugins/\(old).js", "// \(old)-opencode-plugin")
        try write(".pi/agent/extensions/\(old).ts", "// CodeIsland pi extension".lowercased())
        try write(".openclaw/\(old)-plugin/index.ts", "// \(old) openclaw plugin")
        try write(".openclaw/openclaw.json",
                  #"{"plugins":{"load":{"paths":["\#(home)/.openclaw/\#(old)-plugin"]},"entries":{"\#(old)":{"enabled":true},"weave":{}}}}"#)
        try write(".kimi-code/config.toml",
                  "[[hooks]]\nevent = \"Stop\"\ncommand = \"\(bridge) --source kimi\"\n\n[[hooks]]\nevent = \"Stop\"\ncommand = \"/x/weave-bridge\"\n")
        try write(".hermes/config.yaml", "hooks:\n  stop:\n  - command: \(bridge) --source hermes\n  - command: /x/weave\n")
        try write(".trae/traecli.yaml", "hooks:\n  - type: command\n    command: '\(bridge) --source traecli'\n  - type: command\n    command: /x/weave\n")
        try write("cline/Stop", "\(bridge) --source cline")
        try write(".grok/hooks/\(old).json", #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\#(bridge) --source grok"}]}]}}"#)
        try write(".gemini/config/hooks.json", #"{"\#(old)":{"Stop":[{"type":"command","command":"\#(bridge) --source a"}]},"mine":{}}"#)
        try write(".minimax/plugins/\(old)/.claude-plugin/plugin.json", #"{"description":"\#(old) minimax code plugin"}"#)

        try write(".kiro/agents/\(old).json",
                  #"{"name":"\#(old)","hooks":{"stop":[{"command":"\#(bridge) --source kiro","matcher":"*"}]}}"#)
        try write(".kiro/hooks/\(old).json",
                  #"{"version":"v1","hooks":[{"name":"a","trigger":"Stop","action":{"type":"command","command":"\#(bridge) --source kiro"}}]}"#)

        let env = environment([
            cli("kiro", ".kiro/agents/eave.json", .kiroAgent),
            cli("pi", ".pi/agent/extensions/eave.ts", .none),
            cli("openclaw", ".openclaw/eave-plugin/index.ts", .none),
            cli("kimi", ".kimi-code/config.toml", .kimi),
            cli("hermes", ".hermes/config.yaml", .hermes),
            cli("traecli", ".trae/traecli.yaml", .traecli),
            cli("cline", "cline", .cline),
            cli("grok", ".grok/hooks/eave.json", .nested),
            cli("google-antigravity", ".gemini/config/hooks.json", .antigravityNamed, key: AppIdentity.slug),
            cli("minimax", ".minimax/plugins/eave/hooks/hooks.json", .minimaxPlugin),
        ])
        let sources = LegacyCodeIslandMigration.hookSources(of: old, in: env)
        XCTAssertEqual(Set(sources), Set(env.clis.map(\.source) + ["opencode", "mimo"]))

        for source in sources {
            XCTAssertTrue(LegacyCodeIslandMigration.removeLegacyHooks(source: source, in: env), source)
        }

        XCTAssertEqual(LegacyCodeIslandMigration.hookSources(of: old, in: env), [])
        for path in [".config/opencode/plugins/\(old).js", ".config/mimocode/plugins/\(old).js",
                     ".pi/agent/extensions/\(old).ts", ".openclaw/\(old)-plugin",
                     "cline/Stop", ".grok/hooks/\(old).json", ".minimax/plugins/\(old)"] {
            XCTAssertFalse(exists(path), path)
        }
        for path in [".config/opencode/opencode.json", ".openclaw/openclaw.json", ".kimi-code/config.toml",
                     ".hermes/config.yaml", ".trae/traecli.yaml"] {
            XCTAssertTrue(try XCTUnwrap(read(path)).contains("weave"), path)
        }
        XCTAssertFalse(exists(".kiro/hooks/\(old).json"))
        XCTAssertTrue(exists(".kiro/agents/\(old).json"), "a default agent may still name it")
        XCTAssertTrue(try XCTUnwrap(read(".gemini/config/hooks.json")).contains("mine"))
        XCTAssertTrue(exists(".eave/backups"), "plugin folders are backed up outside the plugin directories")
    }

    func testForeignFilesUnderTheOldNameAreLeftAlone() throws {
        try write(".config/mimocode/plugins/\(old).js", "// my own plugin")
        try write(".claude/settings.json", #"{"permissions":{"allow":["Bash(\#(old)-bridge)"]},"hooks":{}}"#)
        let env = environment([cli("claude", ".claude/settings.json", .claude)])
        XCTAssertEqual(LegacyCodeIslandMigration.hookSources(of: old, in: env), [])
    }

    func testLaunchInstallWaitsForTheUserWhileTheOldHooksAreThere() {
        let hooked: (String) -> Bool = { _ in true }
        XCTAssertFalse(ConfigInstaller.mayAutoInstall(source: "claude", defaults: defaults, legacyHooks: hooked))
        XCTAssertTrue(ConfigInstaller.mayAutoInstall(source: "claude", defaults: defaults) { _ in false })
        ConfigInstaller.setHookIntent(.installed, for: "claude", defaults: defaults)
        XCTAssertTrue(ConfigInstaller.mayAutoInstall(source: "claude", defaults: defaults, legacyHooks: hooked))
    }

    // MARK: Health check

    func testHealthCheckReportsCoexistenceAndFixesIt() throws {
        let env = environment([cli("claude", ".claude/settings.json", .claude)])
        let l10n = L10n.shared

        try write(".claude/settings.json", claudeSettings([oldCommand]))
        XCTAssertEqual(HookHealthInspector.inspectCodeIslandConflicts(in: env, l10n: l10n).severity, .ok,
                       "CodeIsland alone is not a conflict")

        try write(".claude/settings.json", claudeSettings([oldCommand, "~/.eave/eave-hook.sh"]))
        let check = HookHealthInspector.inspectCodeIslandConflicts(in: env, l10n: l10n)
        XCTAssertEqual(check.severity, .warning)
        XCTAssertEqual(check.affectedSources, ["claude"])
        XCTAssertTrue(check.canAutoFix)

        let report = HookHealthReport(checks: [check], activeCount: 1, userDisabledCount: 0, checkedAt: Date())
        XCTAssertTrue(HookHealthInspector.fix(
            .codeIslandConflicts, report: report, defaults: defaults, legacyEnvironment: env))
        XCTAssertEqual(HookHealthInspector.inspectCodeIslandConflicts(in: env, l10n: l10n).severity, .ok)
        XCTAssertTrue(try XCTUnwrap(read(".claude/settings.json")).contains("eave-hook.sh"))
    }

    // MARK: Strings and updates

    func testEveryLanguageHasTheSameKeys() throws {
        let english = Set(try XCTUnwrap(L10n.strings["en"]).keys)
        for (language, table) in L10n.strings {
            XCTAssertEqual(english.subtracting(table.keys), [], "\(language) is missing keys")
            XCTAssertEqual(Set(table.keys).subtracting(english), [], "\(language) has extra keys")
        }
        for key in english where key.hasPrefix("legacy_migration_") || key.hasPrefix("hook_health_coexist_") {
            XCTAssertNotEqual(L10n.strings["de"]?[key], L10n.strings["en"]?[key], key)
        }
    }

    func testSparkleNeedsAnUpdateKey() {
        XCTAssertFalse(UpdateChecker.hasUpdateKey(in: nil))
        XCTAssertFalse(UpdateChecker.hasUpdateKey(in: ["SUPublicEDKey": " "]))
        XCTAssertTrue(UpdateChecker.hasUpdateKey(in: ["SUPublicEDKey": "abc"]))
    }
}

import AppKit
import EaveCore
import Yams

/// Moving over from CodeIsland, the app Eave was before the rebrand.
///
/// Nothing here runs on its own: preferences are imported and hooks switched
/// only when the user asks (onboarding, Settings → Hooks, the health check).
/// Until then the installers leave a CLI that CodeIsland is hooked into alone
/// (`ConfigInstaller.mayAutoInstall`), so two apps never answer one approval.
/// CodeIsland's folder and preference file are read and never removed.
enum LegacyCodeIslandMigration {
    static let didOfferKey = "didOfferCodeIslandMigration"
    static let legacyBundleIdentifier = "com.\(AppIdentity.legacySlug).app"

    // MARK: - Detection

    static func shouldOffer(
        didOffer: Bool,
        hasHomeFolder: Bool,
        hasPreferences: Bool,
        hasHooks: Bool
    ) -> Bool {
        !didOffer && (hasHomeFolder || hasPreferences || hasHooks)
    }

    struct Detection: Equatable, Sendable {
        var hasHomeFolder = false
        var hasPreferences = false
        /// Sources whose config holds CodeIsland's hooks or plugin.
        var hookSources: [String] = []
    }

    /// What this Mac holds of CodeIsland. A test or isolated process finds
    /// nothing: the answer would depend on whose machine it runs on.
    static func detect() -> Detection {
        guard !RuntimeEnvironment.isIsolated, !RuntimeEnvironment.isRunningTests else { return Detection() }
        return Detection(
            hasHomeFolder: FileManager.default.fileExists(atPath: NSHomeDirectory() + "/." + AppIdentity.legacySlug),
            hasPreferences: legacyPreferences().keys.contains(where: isImportable),
            hookSources: hookSources(of: AppIdentity.legacySlug, in: .live())
        )
    }

    // MARK: - Preferences

    static func legacyPreferences(defaults: UserDefaults = .standard) -> [String: Any] {
        defaults.persistentDomain(forName: legacyBundleIdentifier) ?? [:]
    }

    /// Only these keys cross over. Left behind on purpose: onboarding and
    /// updater state, the removed mascot / hardware features, per-CLI switches,
    /// auto-approval lists and outbound push / webhook targets. Launch at Login
    /// is not a preference (macOS holds it per app).
    static let importableKeys: Set<String> = [
        SettingsKey.appLanguage,
        SettingsKey.displayChoice, SettingsKey.allowHorizontalDrag,
        SettingsKey.avoidMenuBarIcons, SettingsKey.panelHorizontalOffset,
        SettingsKey.hideInFullscreen, SettingsKey.hideWhenNoSession, SettingsKey.smartSuppress,
        SettingsKey.collapseOnMouseLeave, SettingsKey.notchAnimationSpeed,
        SettingsKey.autoCollapseAfterSessionJump, SettingsKey.autoExpandOnPermission,
        SettingsKey.autoExpandOnCompletion, SettingsKey.completionNotificationStyle,
        SettingsKey.autoExpandOnQuestion, SettingsKey.pluginSessionMode,
        SettingsKey.trackClaudeDesktopCowork, SettingsKey.hapticOnHover, SettingsKey.hapticIntensity,
        SettingsKey.hoverExpandDelay, SettingsKey.showProjectName, SettingsKey.sessionTimeout,
        SettingsKey.maxPanelHeight, SettingsKey.maxVisibleSessions, SettingsKey.sessionListDensity,
        SettingsKey.contentFontSize, SettingsKey.aiMessageLines, SettingsKey.showAgentDetails,
        SettingsKey.notchHeightMode, SettingsKey.customNotchHeight, SettingsKey.islandSurfaceStyle,
        SettingsKey.floatingPillOnExternalDisplay, SettingsKey.ambientGlowEnabled,
        SettingsKey.soundEnabled, SettingsKey.soundVolume, SettingsKey.soundSessionStart,
        SettingsKey.soundTaskComplete, SettingsKey.soundTaskError, SettingsKey.soundApprovalNeeded,
        SettingsKey.soundPromptSubmit, SettingsKey.soundBoot, SettingsKey.quietHoursEnabled,
        SettingsKey.quietHoursStart, SettingsKey.quietHoursEnd, SettingsKey.followUpReminderMinutes,
        SettingsKey.autoMuteWhenAway, SettingsKey.showGitBranch, SettingsKey.showSessionRecap,
        SettingsKey.showModelLabel, SettingsKey.showUsageStats, SettingsKey.showClaudeQuota,
        SettingsKey.claudeQuotaChip, SettingsKey.quotaAlertsEnabled, SettingsKey.rotationInterval,
        SettingsKey.maxToolHistory, SettingsKey.showTaskProgress, SettingsKey.sessionGroupingMode,
        SettingsKey.showToolStatus, SettingsKey.collapsedWidthScale, SettingsKey.defaultSource,
        SettingsKey.excludedHookCwdSubstrings, SettingsKey.claudeConfigDir, SettingsKey.extraConfigDirs,
        RemoteManager.hostsKey, SessionSnapshot.customCLIConfigsKey,
    ]

    static func isImportable(_ key: String) -> Bool {
        if importableKeys.contains(key) { return true }
        if key.hasPrefix(SettingsKey.soundCustomPath("")) { return true }
        return ShortcutAction.allCases.contains { action in
            key == SettingsKey.shortcutEnabled(action.rawValue)
                || key == SettingsKey.shortcutKeyCode(action.rawValue)
                || key == SettingsKey.shortcutModifiers(action.rawValue)
        }
    }

    /// Copies the allowed keys over, replacing what is there. Returns them.
    @discardableResult
    static func importPreferences(_ legacy: [String: Any], into defaults: UserDefaults = .standard) -> [String] {
        let keys = legacy.keys.filter(isImportable).sorted()
        for key in keys { defaults.set(legacy[key], forKey: key) }
        return keys
    }

    /// The import as the UI runs it: copied, then picked up by what had
    /// already read the old values.
    @MainActor
    static func importPreferencesAndReload() {
        importPreferences(legacyPreferences())
        if let language = UserDefaults.standard.string(forKey: SettingsKey.appLanguage) {
            L10n.shared.language = language
        }
        ClaudeConfigPaths.invalidateCache()
        RemoteManager.shared.reloadHosts()
        (NSApp.delegate as? AppDelegate)?.setupGlobalShortcut()
    }

    // MARK: - Hooks: what is installed

    /// Where the CLIs live. Tests point it at a temporary home.
    struct Environment {
        var home: String
        var clis: [CLIConfig]

        static func live() -> Environment {
            Environment(
                home: NSHomeDirectory(),
                clis: ConfigInstaller.allCLIs + ConfigInstaller.extraConfigDirCLIs(includeDisabled: true)
            )
        }
    }

    struct Change {
        enum Action {
            case rewrite(Data)
            case delete
            case deleteFolder
            /// Mentions the app but cannot be parsed, so it is not edited (#89).
            case manual
        }
        let path: String
        let action: Action
    }

    static func hookSources(of slug: String, in env: Environment) -> [String] {
        var seen: Set<String> = []
        return (env.clis.map(\.source) + ["opencode", "mimo"]).filter { source in
            seen.insert(source).inserted && !changes(removing: slug, source: source, in: env).isEmpty
        }
    }

    static func holdsLegacyHooks(source: String, in env: Environment) -> Bool {
        !changes(removing: AppIdentity.legacySlug, source: source, in: env).isEmpty
    }

    /// Sources hooked by both apps at once.
    static func coexistingSources(in env: Environment) -> [String] {
        let own = Set(hookSources(of: AppIdentity.slug, in: env))
        return hookSources(of: AppIdentity.legacySlug, in: env).filter(own.contains)
    }

    /// The edits that would take the hooks and plugins of the app called `slug`
    /// out of one source's files. Empty when it has none there. Reads only.
    static func changes(removing slug: String, source: String, in env: Environment) -> [Change] {
        let planner = Planner(signature: HookSignature(slug: slug), slug: slug, home: env.home)
        switch source {
        case "opencode": planner.openCode()
        case "mimo":
            planner.ownedFile(env.home + "/.config/mimocode/plugins/\(slug).js", marker: "\(slug)-opencode-plugin")
        default:
            for cli in env.clis where cli.source == source { planner.plan(cli) }
        }
        var seen: Set<String> = []
        return planner.changes.filter { seen.insert($0.path).inserted }
    }

    // MARK: - Hooks: removing and switching

    /// Copies what `changes` will touch: a file beside itself, a plugin folder
    /// under `~/.eave` (left beside itself it would load as a second plugin).
    @discardableResult
    static func backUp(_ changes: [Change], in env: Environment, stamp: String = timestamp()) -> Bool {
        let fm = FileManager.default
        for change in changes where fm.fileExists(atPath: change.path) {
            let target: String
            if case .deleteFolder = change.action {
                let dir = AppIdentity.homeDir(under: env.home) + "/backups/\(stamp)"
                PrivateFiles.prepareFolder(AppIdentity.homeDir(under: env.home))
                try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
                target = dir + "/" + (change.path as NSString).lastPathComponent
            } else {
                target = change.path + AppIdentity.backupSuffix + stamp
            }
            if fm.fileExists(atPath: target) { continue }
            do {
                // The contents, not a symlink pointing at the file about to change.
                try fm.copyItem(atPath: (change.path as NSString).resolvingSymlinksInPath, toPath: target)
            } catch {
                return false
            }
        }
        return true
    }

    private static func apply(_ changes: [Change]) -> Bool {
        let fm = FileManager.default
        var ok = true
        for change in changes {
            switch change.action {
            case .rewrite(let data):
                if !ConfigPathIdentity.write(data, to: change.path, fileManager: fm) { ok = false }
            case .delete, .deleteFolder:
                if (try? fm.removeItem(atPath: change.path)) == nil { ok = false }
            case .manual:
                ok = false
            }
        }
        return ok
    }

    /// Backs up, then takes CodeIsland's hooks out of one source.
    @discardableResult
    static func removeLegacyHooks(source: String, in env: Environment) -> Bool {
        let planned = changes(removing: AppIdentity.legacySlug, source: source, in: env)
        guard backUp(planned, in: env) else { return false }
        return apply(planned)
    }

    /// Back up, install Eave, then remove CodeIsland. When Eave does not
    /// install, CodeIsland's hooks stay, so the CLI keeps a working one.
    @discardableResult
    static func switchToEave(
        source: String,
        in env: Environment,
        defaults: UserDefaults = .standard,
        install: (String) -> Bool = { ConfigInstaller.setEnabled(source: $0, enabled: true) }
    ) -> Bool {
        let stamp = timestamp()
        guard backUp(changes(removing: AppIdentity.legacySlug, source: source, in: env), in: env, stamp: stamp)
        else { return false }
        let previous = ConfigInstaller.hookIntent(for: source, defaults: defaults)
        guard install(source) else {
            ConfigInstaller.setHookIntent(previous, for: source, defaults: defaults)
            return false
        }
        ConfigInstaller.setHookIntent(.installed, for: source, defaults: defaults)
        // Planned again: installing has just edited the same files.
        return apply(changes(removing: AppIdentity.legacySlug, source: source, in: env))
    }

    /// Switches each source; returns those that did not switch cleanly.
    static func switchToEave(sources: [String]) -> [String] {
        sources.filter { !switchToEave(source: $0, in: .live()) }
    }

    static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}

// MARK: - Planner

private final class Planner {
    let signature: HookSignature
    let slug: String
    let home: String
    var changes: [LegacyCodeIslandMigration.Change] = []
    private let fm = FileManager.default

    init(signature: HookSignature, slug: String, home: String) {
        self.signature = signature
        self.slug = slug
        self.home = home
    }

    private var bridge: String { slug + "-bridge" }

    private func read(_ path: String) -> String? {
        fm.contents(atPath: path).flatMap { String(data: $0, encoding: .utf8) }
    }

    private func add(_ path: String, _ action: LegacyCodeIslandMigration.Change.Action) {
        changes.append(.init(path: path, action: action))
    }

    private func rewrite(_ path: String, from old: String, to new: String) {
        if new != old { add(path, .rewrite(Data(new.utf8))) }
    }

    func plan(_ cli: CLIConfig) {
        let dir = cli.dirPath
        if cli.source == "traecli" {
            guard let text = read(cli.fullPath) else { return }
            rewrite(cli.fullPath, from: text, to: ConfigInstaller.removeManagedTraecliHooks(
                from: text, matching: signature.matches))
            return
        }
        switch cli.source {
        case "pi", "omp":
            let folder = cli.source == "pi" ? "/.pi" : "/.omp"
            ownedFile(home + folder + "/agent/extensions/\(slug).ts", marker: "\(slug) pi extension")
        case "openclaw":
            openClaw()
        case "claude" where cli.extraConfigDir == nil:
            json(cli.fullPath, key: cli.configKey)
            // Pre-#32 script location.
            if slug == AppIdentity.legacySlug {
                for path in [home + "/.claude/hooks/\(bridge)", home + "/.claude/hooks/\(slug)-hook.sh"]
                where fm.fileExists(atPath: path) {
                    add(path, .delete)
                }
            }
        case "copilot", "grok":
            json(dir + "/\(slug).json", key: cli.configKey, ownFile: true)
        case "kiro":
            // The agent file stays: the user's default agent may name it.
            json(dir + "/\(slug).json", key: cli.configKey)
            let hooks = ((dir as NSString).deletingLastPathComponent as NSString).appendingPathComponent("hooks")
            json(hooks + "/\(slug).json", key: "hooks", ownFile: true)
            json(hooks + "/\(slug)-approvals.json", key: "hooks", ownFile: true)
        default:
            plan(format: cli.format, cli: cli)
        }
    }

    private func plan(format: HookFormat, cli: CLIConfig) {
        switch format {
        case .none:
            return
        case .cline:
            for (event, _, _) in cli.events {
                let path = cli.fullPath + "/" + event
                if let text = read(path), HookSignature.text(text, mentions: bridge + " --source cline") {
                    add(path, .delete)
                }
            }
        case .kimi:
            var paths = [cli.fullPath, home + "/.kimi-code/config.toml", home + "/.kimi/config.toml"]
            if cli.extraConfigDir != nil { paths = [cli.fullPath] }
            for path in paths {
                guard let text = read(path), HookSignature.text(text, mentions: bridge) else { continue }
                rewrite(path, from: text, to: ConfigInstaller.removeKimiHooks(from: text, mentioning: bridge) + "\n")
            }
        case .hermes:
            guard let text = read(cli.fullPath) else { return }
            rewrite(cli.fullPath, from: text, to: ConfigInstaller.removeManagedHermesHooks(
                from: text, matching: signature.matches))
        case .minimaxPlugin:
            // …/plugins/<name>/hooks/hooks.json: the pack beside ours.
            let pack = ((cli.dirPath as NSString).deletingLastPathComponent as NSString)
                .deletingLastPathComponent + "/" + slug
            if let manifest = read(pack + "/.claude-plugin/plugin.json"),
               HookSignature.text(manifest, mentions: "\(slug) MiniMax Code plugin") {
                add(pack, .deleteFolder)
            }
        case .antigravityNamed:
            // The named-config wrapper is the app's own name.
            json(cli.fullPath, key: slug)
        case .zcode:
            zcode(cli.fullPath)
        case .claude, .nested, .flat, .traeIDE, .traecli, .copilot, .kiroAgent:
            json(cli.fullPath, key: cli.configKey)
        }
    }

    private func isOurListed(_ element: Any) -> Bool {
        guard let hook = element as? [String: Any] else { return false }
        let command = (hook["action"] as? [String: Any])?["command"] as? String ?? hook["command"] as? String
        return command.map(signature.matches) ?? false
    }

    /// Hooks under `key`, as an event map or (Kiro V3) a list. `ownFile` is one
    /// the app created under its own name: deleted once nothing else is in it.
    private func json(_ path: String, key: String, ownFile: Bool = false) {
        guard let text = read(path) else { return }
        guard let root = ConfigInstaller.parseJSONString(text) else {
            if signature.matches(text) { add(path, .manual) }
            return
        }
        let value: Any
        let isEmpty: Bool
        if let events = root[key] as? [String: Any] {
            let cleaned = ConfigInstaller.removingHookEntries(from: events, where: signature.matches)
            guard !NSDictionary(dictionary: cleaned).isEqual(to: events) else { return }
            (value, isEmpty) = (cleaned, cleaned.isEmpty)
        } else if let list = root[key] as? [Any] {
            let cleaned = list.filter { !isOurListed($0) }
            guard cleaned.count != list.count else { return }
            (value, isEmpty) = (cleaned, cleaned.isEmpty)
        } else {
            return
        }
        if ownFile, isEmpty, Set(root.keys).isSubset(of: [key, "name", "description", "version"]) {
            add(path, .delete)
            return
        }
        let merged = isEmpty
            ? JSONMinimalEditor.deleteTopLevelKey(in: text, key: key)
            : JSONMinimalEditor.setTopLevelValue(in: text, key: key, value: value)
        if let merged { rewrite(path, from: text, to: merged) } else { add(path, .manual) }
    }

    private func zcode(_ path: String) {
        guard let text = read(path) else { return }
        guard let root = ConfigInstaller.parseJSONString(text) else {
            if signature.matches(text) { add(path, .manual) }
            return
        }
        guard var hooks = root["hooks"] as? [String: Any],
              let events = hooks["events"] as? [String: Any] else { return }
        let cleaned = ConfigInstaller.removingHookEntries(from: events, where: signature.matches)
        guard !NSDictionary(dictionary: cleaned).isEqual(to: events) else { return }
        hooks["events"] = cleaned
        if let merged = JSONMinimalEditor.setTopLevelValue(in: text, key: "hooks", value: hooks) {
            rewrite(path, from: text, to: merged)
        }
    }

    /// A generated plugin / extension file, deleted only when its banner says
    /// it is the app's.
    func ownedFile(_ path: String, marker: String) {
        if let text = read(path), HookSignature.text(text, mentions: marker) { add(path, .delete) }
    }

    func openCode() {
        let dir = home + "/.config/opencode"
        ownedFile(dir + "/plugins/\(slug).js", marker: "\(slug)-opencode-plugin")
        for name in ["opencode.jsonc", "opencode.json", "config.json"] {
            let path = dir + "/" + name
            guard let text = read(path),
                  let cleaned = ConfigInstaller.removeOpencodePluginRef(originalContents: text, identifier: slug)
            else { continue }
            rewrite(path, from: text, to: cleaned)
        }
    }

    private func openClaw() {
        let pack = home + "/.openclaw/\(slug)-plugin"
        if let text = read(pack + "/index.ts"), HookSignature.text(text, mentions: "\(slug) OpenClaw plugin") {
            add(pack, .deleteFolder)
        }
        let configPath = home + "/.openclaw/openclaw.json"
        guard let data = fm.contents(atPath: configPath),
              var config = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var plugins = config["plugins"] as? [String: Any] else { return }
        var changed = false
        if var load = plugins["load"] as? [String: Any], var paths = load["paths"] as? [Any],
           paths.contains(where: { ($0 as? String) == pack }) {
            paths.removeAll { ($0 as? String) == pack }
            load["paths"] = paths
            plugins["load"] = load
            changed = true
        }
        if var entries = plugins["entries"] as? [String: Any], entries.removeValue(forKey: slug) != nil {
            plugins["entries"] = entries
            changed = true
        }
        guard changed else { return }
        config["plugins"] = plugins
        if let out = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]) {
            add(configPath, .rewrite(out))
        }
    }
}

import AppKit
import EaveCore
import SwiftUI

// MARK: - First-Launch Policy

enum OnboardingPolicy {
    static func shouldAutoPresent(
        defaults: UserDefaults = .standard,
        fm: FileManager = .default,
        isIsolated: Bool = RuntimeEnvironment.isIsolated,
        isRunningTests: Bool = RuntimeEnvironment.isRunningTests,
        hasPreviewArg: Bool = ProcessInfo.processInfo.arguments.contains("--preview")
    ) -> Bool {
        guard !isIsolated, !isRunningTests, !hasPreviewArg else { return false }
        if defaults.bool(forKey: SettingsKey.hasCompletedOnboarding) {
            return false
        }
        // Returning users who already have both bridge & persisted sessions on disk
        // won't be ambushed on upgrade; they can still open the wizard anytime from
        // Settings -> General or the menu bar.
        let home = NSHomeDirectory()
        let hasExistingInstall = fm.fileExists(atPath: AppIdentity.bridgePath(under: home))
            && fm.fileExists(atPath: AppIdentity.homeDir(under: home) + "/sessions.json")
        if hasExistingInstall {
            defaults.set(true, forKey: SettingsKey.hasCompletedOnboarding)
            return false
        }
        return true
    }
}

// MARK: - Window Controller

@MainActor
final class OnboardingWindowController {
    static let shared = OnboardingWindowController()
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?
    weak var appState: AppState?

    func show(appState: AppState?) {
        self.appState = appState ?? self.appState
        NSApp.setActivationPolicy(.regular)
        NSApp.applicationIconImage = SettingsWindowController.bundleAppIcon()

        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let content = OnboardingWizardView(appState: self.appState) { [weak self] in
            self?.close()
        }
        let hostingView = NSHostingView(rootView: content)
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.backgroundColor = .windowBackgroundColor
        win.contentView = hostingView
        win.center()
        win.isReleasedWhenClosed = false
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        clearCloseObserver()
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: win,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.appState?.clearOnboardingDemoSession()
                self?.window = nil
                self?.clearCloseObserver()
                DispatchQueue.main.async {
                    if NSApp.windows.filter({ $0.isVisible && $0.canBecomeMain }).isEmpty {
                        NSApp.setActivationPolicy(.accessory)
                    }
                }
            }
        }

        self.window = win
    }

    func close() {
        window?.close()
    }

    private func clearCloseObserver() {
        if let closeObserver {
            NotificationCenter.default.removeObserver(closeObserver)
            self.closeObserver = nil
        }
    }
}

// MARK: - 3-Step Onboarding Wizard View

private struct OnboardingToolChoice: Identifiable {
    var id: String { source }
    let source: String
    let name: String
    let configPath: String
    let detected: Bool
}

private struct OnboardingWizardView: View {
    var appState: AppState?
    let onFinish: () -> Void

    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.defaultSource) private var defaultSource = SettingsDefaults.defaultSource
    @AppStorage(SettingsKey.completionNotificationStyle) private var completionStyle = "expand"
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.showMultiMascotSquad) private var showMultiMascotSquad = SettingsDefaults.showMultiMascotSquad

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var tools: [OnboardingToolChoice] = []
    @State private var selectedSources: Set<String> = []
    @State private var applyingTools = false
    @State private var toolInstallFailed = false
    /// Non-nil while the move from the legacy app is on offer.
    @State private var migration: LegacyCodeIslandMigration.Detection?
    @State private var importLegacyPreferences = true
    @State private var switchLegacyHooks = true

    enum DemoState: Equatable {
        case idle
        case waiting
        case approved
        case denied
    }
    @State private var demoState: DemoState = .idle

    private let featuredProviders: [(source: String, name: String)] = [
        ("claude", "Claude Code"),
        ("codex", "Codex"),
        ("cursor", "Cursor"),
        ("gemini", "Gemini CLI"),
        ("kiro", "Kiro"),
        ("kimi", "Kimi Code"),
        ("qwen", "Qwen Code"),
        ("opencode", "OpenCode"),
        ("droid", "Factory"),
        ("cline", "Cline"),
        ("grok", "Grok CLI"),
        ("pi", "Pi"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // Top welcome banner & progress bar
            headerBar
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .padding(.bottom, 14)

            Divider()

            // Step content
            Group {
                switch step {
                case 0: toolsStep.disabled(applyingTools)
                case 1: styleStep
                default: demoStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)

            Divider()

            // Footer navigation
            footerBar
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
        }
        .frame(width: 600, height: 500)
        .tint(ObsidianPaper.precisionBlue)
        .onAppear {
            scanTools()
            offerMigration()
        }
    }

    // MARK: Header

    private var headerBar: some View {
        HStack(spacing: 14) {
            AppLogoView(size: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text(l10n["onboarding_title"])
                    .font(.system(size: 16, weight: .bold))
                Text(stepSubtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                stepBadge(index: 0, label: "1")
                stepConnector(active: step >= 1)
                stepBadge(index: 1, label: "2")
                stepConnector(active: step >= 2)
                stepBadge(index: 2, label: "3")
            }
        }
    }

    private var stepSubtitle: String {
        switch step {
        case 0: return l10n["onboarding_step1_subtitle"]
        case 1: return l10n["onboarding_step2_subtitle"]
        default: return l10n["onboarding_step3_subtitle"]
        }
    }

    private func stepBadge(index: Int, label: String) -> some View {
        let current = step == index
        let done = step > index
        return ZStack {
            Circle()
                .fill(done ? ObsidianPaper.statusGreen : (current ? ObsidianPaper.precisionBlue : Color.secondary.opacity(0.2)))
                .frame(width: 22, height: 22)
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
            } else {
                Text(label)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(current ? .white : .secondary)
            }
        }
    }

    private func stepConnector(active: Bool) -> some View {
        Capsule()
            .fill(active ? ObsidianPaper.statusGreen.opacity(0.75) : Color.secondary.opacity(0.25))
            .frame(width: 16, height: 2)
    }

    // MARK: Step 1 — Scan & Select AI Tools

    private var toolsStep: some View {
        let detected = tools.filter(\.detected)
        return VStack(alignment: .leading, spacing: 10) {
            if let migration {
                LegacyMigrationCard(
                    toolNames: migration.hookSources.map(toolName),
                    showsImport: migration.hasPreferences,
                    importPreferences: $importLegacyPreferences,
                    switchHooks: $switchLegacyHooks
                )
            }
            HStack {
                Text(String(format: l10n["onboarding_detected_count"], detected.count))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if !detected.isEmpty {
                    Button(l10n["onboarding_select_all"]) {
                        selectedSources = Set(detected.map(\.source))
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
            }

            if detected.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass.circle")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text(l10n["onboarding_none_detected"])
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(detected) { tool in
                            toolRow(tool)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Text(l10n["onboarding_step1_footer_hint"])
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            if toolInstallFailed {
                Text(l10n["install_failed"])
                    .font(.system(size: 11))
                    .foregroundStyle(ObsidianPaper.dangerRed)
            }
        }
    }

    private func toolRow(_ tool: OnboardingToolChoice) -> some View {
        let isOn = Binding<Bool>(
            get: { selectedSources.contains(tool.source) },
            set: { newValue in
                if newValue { selectedSources.insert(tool.source) }
                else { selectedSources.remove(tool.source) }
            }
        )
        return HStack(spacing: 10) {
            ProviderMark(source: tool.source, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(tool.name)
                    .font(.system(size: 12.5, weight: .medium))
                Text(tool.configPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.secondary.opacity(0.08))
        )
    }

    // MARK: Step 2 — Provider & Notification Style

    private var styleStep: some View {
        Form {
            Section {
                Picker(l10n["onboarding_pick_mascot"], selection: $defaultSource) {
                    ForEach(featuredProviders, id: \.source) { provider in
                        Label {
                            Text(provider.name)
                        } icon: {
                            ProviderMark(source: provider.source)
                        }
                        .tag(provider.source)
                    }
                    if !featuredProviders.contains(where: { $0.source == defaultSource }) {
                        Text(defaultSource).tag(defaultSource)
                    }
                }

                Picker(l10n["completion_notification"], selection: $completionStyle) {
                    Text(l10n["completion_style_expand"]).tag("expand")
                    Text(l10n["completion_style_glance"]).tag("glance")
                    Text(l10n["completion_style_off"]).tag("off")
                }
                Toggle(l10n["multi_mascot_squad_title"], isOn: $showMultiMascotSquad)
                Toggle(l10n["enable_sound"], isOn: $soundEnabled)
                    .onChange(of: soundEnabled) { _, on in
                        if on { SoundManager.shared.play(cue: "8bit_start") }
                    }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Step 3 — Live Simulated Approval Demo

    private var demoStep: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    let tint: Color = switch demoState {
                    case .waiting: ObsidianPaper.signalOrange
                    case .approved: ObsidianPaper.statusGreen
                    case .denied: ObsidianPaper.dangerRed
                    case .idle: ObsidianPaper.inkMuted
                    }
                    AgentStatusGlyph(color: tint)
                    Text(AppIdentity.demoSessionName)
                        .font(ObsidianPaper.title)
                    Spacer()
                    ProviderMark(source: defaultSource)
                }
                Text("npm test -- --watch=false")
                    .font(ObsidianPaper.code)
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .paperInset()
            }
            .foregroundStyle(ObsidianPaper.inkPrimary)
            .padding(ObsidianPaper.spaceMD)
            .paperCard()
            .padding(ObsidianPaper.spaceMD)
            .frame(width: 320)
            .background(ObsidianPaper.shellBackground, in: RoundedRectangle(cornerRadius: ObsidianPaper.shellBottomRadius))

            VStack(spacing: 6) {
                Text(l10n["onboarding_demo_title"])
                    .font(.system(size: 14, weight: .semibold))
                Text(l10n["onboarding_demo_desc"])
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 430)
            }

            Button {
                triggerSimulatedApproval()
            } label: {
                Label(
                    demoState == .waiting ? l10n["onboarding_demo_waiting"] : l10n["onboarding_demo_send"],
                    systemImage: demoState == .waiting ? "hourglass" : "sparkles"
                )
                .font(.system(size: 12.5, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(demoState == .waiting || appState == nil)

            if demoState == .approved || demoState == .denied {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(ObsidianPaper.statusGreen)
                    Text(demoState == .approved ? l10n["onboarding_demo_approved"] : l10n["onboarding_demo_denied"])
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ObsidianPaper.statusGreen)
                }
                .transition(.opacity.combined(with: .scale))
            }

            Spacer(minLength: 4)
        }
        .animation(ObsidianPaper.tabMotion(reduceMotion: reduceMotion), value: demoState)
    }

    // MARK: Footer

    private var footerBar: some View {
        HStack {
            if step > 0 {
                Button(l10n["onboarding_back"]) {
                    withAnimation(ObsidianPaper.tabMotion(reduceMotion: reduceMotion)) { step -= 1 }
                }
                .buttonStyle(.bordered)
            } else {
                Button(l10n["onboarding_skip"]) {
                    finishOnboarding()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            Spacer()

            if applyingTools {
                ProgressView().controlSize(.small)
            }
            if step < 2 {
                Button(l10n["onboarding_next"]) {
                    if step == 0 {
                        applySelectedTools()
                    } else {
                        withAnimation(ObsidianPaper.tabMotion(reduceMotion: reduceMotion)) { step += 1 }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            } else {
                Button(l10n["onboarding_finish"]) {
                    finishOnboarding()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .disabled(applyingTools)
    }

    // MARK: Actions

    private func toolName(_ source: String) -> String {
        tools.first { $0.source == source }?.name ?? source
    }

    private func offerMigration() {
        let defaults = UserDefaults.standard
        let found = LegacyCodeIslandMigration.detect()
        guard LegacyCodeIslandMigration.shouldOffer(
            didOffer: defaults.bool(forKey: LegacyCodeIslandMigration.didOfferKey),
            hasHomeFolder: found.hasHomeFolder,
            hasPreferences: found.hasPreferences,
            hasHooks: !found.hookSources.isEmpty
        ) else { return }
        migration = found
    }

    private func closeMigrationOffer() {
        guard migration != nil else { return }
        UserDefaults.standard.set(true, forKey: LegacyCodeIslandMigration.didOfferKey)
        migration = nil
    }

    private func scanTools() {
        var list: [OnboardingToolChoice] = ConfigInstaller.allCLIs.map { cli in
            OnboardingToolChoice(
                source: cli.source,
                name: cli.name,
                configPath: cli.displayConfigPath,
                detected: ConfigInstaller.cliExists(source: cli.source)
            )
        }
        let extras: [(String, String, String)] = [
            ("opencode", "OpenCode", "~/.config/opencode/config.json"),
            ("mimo", "MiMo Code / Xiaomi MiMo", "~/.config/mimocode/plugins/\(AppIdentity.slug).js"),
            ("aiwork", "AiWork", ConfigInstaller.aiworkDisplayConfigPath),
            ("aiwork-cli", "AiWork CLI", ConfigInstaller.aiworkCliDisplayConfigPath),
        ]
        for (source, name, path) in extras {
            list.append(OnboardingToolChoice(
                source: source,
                name: name,
                configPath: path,
                detected: ConfigInstaller.cliExists(source: source)
            ))
        }
        tools = list
        selectedSources = Set(
            list.filter { $0.detected && ConfigInstaller.hookIntent(for: $0.source) != .uninstalled }
                .map(\.source)
        )
    }

    private func applySelectedTools() {
        guard !applyingTools else { return }
        applyingTools = true
        toolInstallFailed = false
        var detected = tools.filter(\.detected).map(\.source)
        let chosen = selectedSources
        let offered = migration
        if let offered, offered.hasPreferences, importLegacyPreferences {
            // First: it can bring custom CLIs and config dirs with hooks to switch.
            LegacyCodeIslandMigration.importPreferencesAndReload()
        }
        let switching = switchLegacyHooks
        Task { @MainActor in
            var toSwitch: [String] = []
            // Checked with or without the card: the wizard can be reopened
            // after the offer was turned down, with every tool preselected.
            let hooked = LegacyCodeIslandMigration.detect().hookSources
            if switching, let offered {
                // Only what the card named, less what was switched off below it.
                toSwitch = offered.hookSources.filter {
                    hooked.contains($0) && (chosen.contains($0) || !detected.contains($0))
                }
            }
            // Never installed beside the legacy app: switched, or left to it.
            detected.removeAll { hooked.contains($0) && chosen.contains($0) }
            let applying = detected
            let switchList = toSwitch
            let succeeded = await Task.detached(priority: .userInitiated) {
                let failed = LegacyCodeIslandMigration.switchToEave(sources: switchList)
                let applied = ConfigInstaller.applyOnboardingSelection(detectedSources: applying, selectedSources: chosen)
                return applied && failed.isEmpty
            }.value
            if detected.contains("aiwork") || detected.contains("aiwork-cli") {
                appState?.pruneDisabledAiWorkSessions()
                appState?.startAiWorkWatcher()
            }
            applyingTools = false
            toolInstallFailed = !succeeded
            if succeeded {
                closeMigrationOffer()
                withAnimation(ObsidianPaper.tabMotion(reduceMotion: reduceMotion)) { step += 1 }
            }
        }
    }

    private func triggerSimulatedApproval() {
        guard let appState else { return }
        demoState = .waiting
        appState.triggerOnboardingSimulatedApproval(source: defaultSource) { approved in
            Task { @MainActor in
                demoState = approved ? .approved : .denied
            }
        }
    }

    private func finishOnboarding() {
        UserDefaults.standard.set(true, forKey: SettingsKey.hasCompletedOnboarding)
        closeMigrationOffer()
        appState?.clearOnboardingDemoSession()
        onFinish()
    }
}

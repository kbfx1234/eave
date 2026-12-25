import SwiftUI
import EaveCore

enum IslandTab: CaseIterable, Hashable {
    case all, active, usage

    var labelKey: String {
        switch self {
        case .all: return "island_tab_all"
        case .active: return "island_tab_active"
        case .usage: return "island_tab_usage"
        }
    }
}

struct IslandSegmentedControl<Selection: Hashable>: View {
    static var trackHeight: CGFloat { 26 }
    let options: [Selection]
    @Binding var selection: Selection
    var fillsWidth = false
    var selectionFill = ObsidianPaper.paperPrimary
    var selectionInk = ObsidianPaper.inkPrimary
    let title: (Selection) -> String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    withAnimation(ObsidianPaper.tabMotion(reduceMotion: reduceMotion)) { selection = option }
                } label: {
                    Text(title(option))
                        .font(ObsidianPaper.label)
                        .foregroundStyle(selected ? selectionInk : ObsidianPaper.shellTextPrimary)
                        .lineLimit(1)
                        .padding(.horizontal, fillsWidth ? 4 : 8)
                        .frame(maxWidth: fillsWidth ? .infinity : nil)
                        .frame(height: Self.trackHeight - 4)
                        .background(selected ? selectionFill : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(ObsidianPaper.shellControlFill, in: Capsule())
    }
}

struct NotchHeaderBar: View {
    var appState: AppState
    @Binding var tab: IslandTab
    let onRefresh: () -> Void
    let onCollapse: () -> Void
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var codexQuota = CodexQuotaStore.shared
    @ObservedObject private var kiroQuota = KiroAccountUsageStore.shared
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.sessionListDensity) private var density = SettingsDefaults.sessionListDensity
    @AppStorage(SettingsKey.sessionGroupingMode) private var grouping = SettingsDefaults.sessionGroupingMode
    @AppStorage(SettingsKey.showUsageStats) private var showUsageStats = SettingsDefaults.showUsageStats
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota

    private var needsApproval: Int {
        appState.sessions.values.filter { $0.status == .waitingApproval || !$0.kiroPendingApprovals.isEmpty }.count
    }

    private var latestSync: Date? {
        let dates = [
            showUsageStats ? appState.claudeUsage?.scannedAt : nil,
            showUsageStats ? appState.kiroUsage?.scannedAt : nil,
            showUsageStats ? codexQuota.localUsage?.scannedAt : nil,
            showUsageStats ? kiroQuota.snapshot?.fetchedAt : nil,
            showClaudeQuota ? appState.claudeQuota.snapshot?.fetchedAt : nil,
            codexQuota.lastSuccessfulFetch
        ]
        return dates.compactMap { $0 }.max()
    }

    var body: some View {
        switch appState.surface {
        case .approvalCard, .questionCard, .completionCard:
            HStack {
                Button {
                    tab = .all
                    appState.openSessionListFromCard()
                } label: {
                    Label(
                        "\(l10n["group_all"]) (\(appState.sessions.count))",
                        systemImage: "arrow.left"
                    )
                    .font(ObsidianPaper.label)
                    .foregroundStyle(ObsidianPaper.shellTextPrimary)
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                collapseButton
            }
            .padding(.horizontal, ObsidianPaper.spaceMD)
            .frame(height: 32)
        case .sessionList, .collapsed:
            HStack(spacing: ObsidianPaper.spaceSM) {
                title
                    .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
                IslandSegmentedControl(options: IslandTab.allCases, selection: $tab) { l10n[$0.labelKey] }
                    .fixedSize(horizontal: true, vertical: false)
                HStack(spacing: 4) {
                    if tab == .usage {
                        NotchIconButton(icon: "arrow.clockwise", tooltip: l10n["quota_panel_refresh"], action: onRefresh)
                    } else {
                        overflow
                    }
                    NotchIconButton(icon: "gearshape", tooltip: l10n["settings"]) {
                        SettingsWindowController.shared.show()
                    }
                    collapseButton
                }
                .frame(minWidth: 80, maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, ObsidianPaper.spaceMD)
            .frame(height: ObsidianPaper.headerHeight)
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                AgentStatusGlyph(
                    color: headerStatusColor,
                    size: 6
                )
                Text(l10n[tab == .usage ? "island_tab_usage" : "island_tasks"])
                    .font(ObsidianPaper.header)
                    .foregroundStyle(ObsidianPaper.shellTextPrimary)
            }
            Group {
                if tab == .usage {
                    if let latestSync {
                        TimelineView(.everyMinute) { _ in
                            let time = latestSync.formatted(
                                .relative(presentation: .named, unitsStyle: .abbreviated)
                                .locale(Locale(identifier: l10n.effectiveLanguage))
                            )
                            Text(String(format: l10n["island_synced"], time))
                                .help(latestSync.formatted(date: .abbreviated, time: .shortened))
                        }
                    } else {
                        Text(l10n["kiro_local_usage"])
                    }
                } else {
                    Text(String(format: l10n["island_active_count"], appState.activeSessionCount)
                         + (needsApproval > 0 ? " · " + String(format: l10n["island_approval_count"], needsApproval) : ""))
                }
            }
            .font(ObsidianPaper.timestamp)
            .foregroundStyle(ObsidianPaper.shellTextMuted)
            .monospacedDigit()
            .minimumScaleFactor(0.8)
        }
        .lineLimit(1)
    }

    private var headerStatusColor: Color {
        if tab == .usage { return ObsidianPaper.precisionBlue }
        if needsApproval > 0 { return ObsidianPaper.signalOrange }
        return appState.activeSessionCount > 0 ? ObsidianPaper.precisionBlue : ObsidianPaper.inkMuted
    }

    private var collapseButton: some View {
        NotchIconButton(icon: "chevron.up", tooltip: l10n["island_collapse"], action: onCollapse)
    }

    private var overflow: some View {
        Menu {
            Button(l10n[density == SessionListDensity.compact.rawValue
                        ? "density_toggle_to_comfortable" : "density_toggle_to_compact"]) {
                density = density == SessionListDensity.compact.rawValue
                    ? SessionListDensity.comfortable.rawValue : SessionListDensity.compact.rawValue
            }
            .accessibilityIdentifier("toggleListDensity")
            Picker(l10n["island_grouping"], selection: $grouping) {
                ForEach(SessionGroupingTab.all, id: \.tag) { option in
                    Text(l10n[option.nameKey]).tag(option.tag)
                }
            }
            Button(l10n[soundEnabled ? "mute" : "enable_sound_tooltip"]) { soundEnabled.toggle() }
            if appState.nextAttentionSessionId != nil {
                Button(l10n["shortcut_jumpToNextAttention"]) { appState.jumpToNextAttentionSession() }
            }
            if !appState.idleSessionRemovalSelection.isEmpty {
                Button(l10n["remove_idle_sessions"]) { appState.toggleIdleSessionRemovalRequest() }
                    .accessibilityIdentifier("removeIdleSessions")
            }
            Divider()
            Button(l10n["quit"], role: .destructive) { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: NotchIconButton.hitSize, height: NotchIconButton.hitSize)
        .background(ObsidianPaper.shellControlFill, in: Circle())
        .contentShape(Circle())
        .environment(\.colorScheme, .dark)
        .accessibilityLabel(l10n["island_more_actions"])
    }
}

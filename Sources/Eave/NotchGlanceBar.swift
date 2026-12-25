import SwiftUI
import EaveCore

struct NotchGlanceBar: View {
    let appState: AppState
    let width: CGFloat
    let clearance: CGFloat
    let showsTool: Bool
    let quota: ClaudeQuotaLimit?
    @ObservedObject private var l10n = L10n.shared
    @AppStorage(SettingsKey.showMultiMascotSquad) private var showProviders = SettingsDefaults.showMultiMascotSquad
    @AppStorage(SettingsKey.quietHoursEnabled) private var quietHoursEnabled = SettingsDefaults.quietHoursEnabled
    @AppStorage(SettingsKey.soundEnabled) private var soundEnabled = SettingsDefaults.soundEnabled
    @AppStorage(SettingsKey.defaultSource) private var defaultSource = SettingsDefaults.defaultSource
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName

    private var currentSession: SessionSnapshot? {
        let selected = appState.rotatingSessionId ?? appState.activeSessionId
        return selected.flatMap { appState.sessions[$0] } ?? appState.sessions.values.first
    }

    private var needsApproval: Bool { appState.status == .waitingApproval }
    private var needsAnswer: Bool { appState.status == .waitingQuestion }
    private var isWorking: Bool { appState.status == .running || appState.status == .processing }
    private var visibleQuota: ClaudeQuotaLimit? {
        needsApproval || needsAnswer || (isWorking && showsTool) ? nil : quota
    }

    var body: some View {
        let gap = min(width, clearance > 0 ? clearance : 8)
        let wing = (width - gap) / 2
        HStack(spacing: 0) {
            leftWing
                .padding(.leading, 10)
                .padding(.trailing, 4)
                .frame(width: wing, alignment: .leading)
                .clipped()
            Color.clear.frame(width: gap)
                .allowsHitTesting(false)
            rightWing
                .padding(.leading, 4)
                .padding(.trailing, 10)
                .frame(width: wing, alignment: .trailing)
                .clipped()
        }
        .font(ObsidianPaper.label)
        .foregroundStyle(ObsidianPaper.shellTextPrimary)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private var leftWing: some View {
        HStack(spacing: 5) {
            if needsApproval || needsAnswer {
                AgentStatusGlyph(color: ObsidianPaper.signalOrange, pulses: true)
                CompactContextLabel(text: attentionSource)
            } else if visibleQuota != nil {
                AgentStatusGlyph(color: ObsidianPaper.statusGreen, size: 6)
                Text("Claude")
            } else if isWorking {
                AgentActivityBars()
                CompactContextLabel(text: String(format: l10n["island_active_count"], appState.activeSessionCount))
                    .monospacedDigit()
            } else {
                AgentStatusGlyph(color: ObsidianPaper.inkMuted, size: 6)
                Text(l10n["idle"])
            }
        }
        .help(contextHelp)
    }

    private var rightWing: some View {
        HStack(spacing: 4) {
            if appState.glanceCompletionActive {
                AgentStatusGlyph(color: ObsidianPaper.statusGreen, size: 6)
                    .help(l10n["task_complete"])
            }
            if appState.followUps.hintActive && !needsAnswer {
                Image(systemName: "bell.badge")
                    .foregroundStyle(ObsidianPaper.signalOrange)
                    .help(l10n["follow_up_hint"])
            }
            if needsApproval || needsAnswer {
                Text(l10n[needsApproval ? "island_approve" : "question_answer"])
                    .foregroundStyle(ObsidianPaper.signalOrange)
                    .help(needsAnswer ? l10n["question_waiting_hint"] : "")
                    .layoutPriority(1)
            } else if let visibleQuota {
                let window = visibleQuota.kind == .session ? "5h"
                    : visibleQuota.kind == .weeklyAll ? "7d" : QuotaChip.label(for: visibleQuota, l10n: l10n)
                Text("\(ClaudeQuotaFormat.percent(visibleQuota.percent)) · \(window)")
                    .monospacedDigit()
                    .help(quotaHelp)
                    .layoutPriority(1)
            } else if isWorking && showsTool {
                Text(activity)
                    .help(currentSession?.toolDescription ?? currentSession?.currentTool ?? "")
                    .layoutPriority(1)
            } else {
                Text("\(appState.activeSessionCount)")
                    .monospacedDigit()
                    .foregroundStyle(ObsidianPaper.shellTextMuted)
                    .help("\(appState.totalSessionCount) \(l10n["n_sessions"])")
            }
            if isInQuietHours {
                Image(systemName: "moon")
                    .foregroundStyle(ObsidianPaper.shellTextMuted)
                    .help(l10n["quiet_hours"])
            }
            if showProviders && appState.activeSessionCount >= 2 && !showsTool && visibleQuota == nil {
                let providers = ActiveProviderSelection.select(from: appState.sessions)
                ActiveProviderStripView(members: providers.members, overflow: providers.overflow)
            }
        }
    }

    private var attentionSource: String {
        let targetStatus: AgentStatus = needsApproval ? .waitingApproval : .waitingQuestion
        let session = currentSession?.status == targetStatus ? currentSession
            : appState.sessions.values.first { $0.status == targetStatus }
        switch session?.source {
        case "claude": return "Claude"
        default: return session?.sourceLabel ?? currentSession?.sourceLabel ?? l10n["island_tasks"]
        }
    }

    private var contextHelp: String {
        guard let currentSession, currentSession.status != .idle else { return defaultSource.capitalized }
        let title = currentSession.headline(showProjectName: showProjectName).text
        let detail = SessionLiveOutputDisplay.summary(for: currentSession)
            ?? currentSession.toolDescription ?? currentSession.currentTool
        return [title, detail].compactMap { $0 }.joined(separator: " · ")
    }

    private var activity: String {
        guard let currentSession, let tool = currentSession.currentTool else { return l10n["processing"] }
        let name = tool.lowercased()
        if name.contains("test") || (currentSession.toolDescription?.localizedCaseInsensitiveContains("test") == true
                                    && (name.contains("bash") || name.contains("command"))) {
            return l10n["island_activity_testing"]
        }
        switch ApprovalCopy.action(for: tool) {
        case .change: return l10n["island_activity_editing"]
        case .read, .search: return l10n["island_activity_reading"]
        default: return l10n["island_activity_running"]
        }
    }

    private var quotaHelp: String {
        guard let snapshot = appState.claudeQuota.snapshot else { return "" }
        return UsageFooterText.limitsTooltip(snapshot, stale: appState.claudeQuota.lastError != nil,
                                             usage: nil, l10n: l10n, now: Date())
    }

    @AppStorage(SettingsKey.quietHoursStart) private var quietHoursStart = SettingsDefaults.quietHoursStart
    @AppStorage(SettingsKey.quietHoursEnd) private var quietHoursEnd = SettingsDefaults.quietHoursEnd

    private var isInQuietHours: Bool {
        guard soundEnabled, quietHoursEnabled else { return false }
        let time = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return SoundManager.isInQuietHours(
            minutesSinceMidnight: (time.hour ?? 0) * 60 + (time.minute ?? 0),
            start: quietHoursStart,
            end: quietHoursEnd
        )
    }
}

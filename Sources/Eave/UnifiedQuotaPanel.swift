import EaveCore
import Foundation
import SwiftUI

// MARK: - Unified Pace & Severity Helpers

enum QuotaPaceCalculator {
    static func elapsedFraction(
        resetsAt: Date?,
        windowSeconds: TimeInterval,
        now: Date = Date()
    ) -> Double? {
        guard let resetsAt, windowSeconds > 0 else { return nil }
        let remaining = resetsAt.timeIntervalSince(now)
        let elapsed = 1.0 - remaining / windowSeconds
        return min(max(elapsed, 0), 1)
    }

    static func pace(
        percent: Double,
        resetsAt: Date?,
        windowSeconds: TimeInterval,
        now: Date = Date()
    ) -> ClaudeQuotaLimit.Pace? {
        guard let resetsAt, resetsAt > now,
              let elapsed = elapsedFraction(resetsAt: resetsAt, windowSeconds: windowSeconds, now: now),
              elapsed >= ClaudeQuotaLimit.paceMinElapsed else { return nil }
        let points = percent - elapsed * 100
        let rounded = points.rounded()
        let tone: ClaudeQuotaLimit.Pace.Tone = abs(rounded) <= ClaudeQuotaLimit.paceNeutralPoints
            ? .neutral
            : (rounded > 0 ? .ahead : .behind)
        let projected = percent / elapsed
        var exhaustsIn: TimeInterval?
        if percent < 100, projected > 100 {
            let rate = percent / (elapsed * windowSeconds)
            if rate > 0 {
                exhaustsIn = (100 - percent) / rate
            }
        }
        return ClaudeQuotaLimit.Pace(
            points: points,
            duration: points / 100 * windowSeconds,
            projectedPercent: projected,
            exhaustsIn: exhaustsIn,
            tone: tone
        )
    }

    static func severityColor(percent: Double, explicitLevel: ClaudeQuotaLimit.Level? = nil) -> Color {
        if let explicitLevel {
            switch explicitLevel {
            case .critical: return ObsidianPaper.dangerRed
            case .warning: return ObsidianPaper.signalInk
            case .normal: break
            }
        }
        if percent >= 90 { return ObsidianPaper.dangerRed }
        if percent >= 80 { return ObsidianPaper.signalInk }
        return ObsidianPaper.inkSecondary
    }
}

// MARK: - Quota Threshold Alerts (80% / 90%)

struct QuotaThresholdAlert: Identifiable, Equatable, Sendable {
    enum Severity: Int, Comparable, Sendable {
        case warning = 80
        case critical = 90

        static func < (lhs: Severity, rhs: Severity) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    let id: String
    let providerId: String
    let providerName: String
    let windowKey: String
    let windowLabel: String
    let percent: Double
    let severity: Severity
    let resetsAt: Date?
    let triggeredAt: Date
}

/// Pure, deterministic threshold tracker that fires once per `(provider, window, resetCycle)`
/// when usage crosses 80% or 90%, and re-arms on window rollover or hysteresis drop (-5%).
struct QuotaThresholdAlertTracker: Sendable {
    struct WindowSample: Equatable, Sendable {
        let providerId: String
        let providerName: String
        let windowKey: String
        let windowLabel: String
        let percent: Double
        let resetsAt: Date?
    }

    static let hysteresisDrop: Double = 5.0

    private struct WindowState: Equatable, Sendable {
        var resetBucket: Int64?
        var highestAlertedThreshold: Int
    }

    private var states: [String: WindowState] = [:]

    /// Evaluates current quota samples and returns newly crossed alerts (at most one
    /// per window per evaluation — if usage jumps straight past 90%, only 90% fires).
    mutating func evaluate(
        samples: [WindowSample],
        now: Date = Date()
    ) -> [QuotaThresholdAlert] {
        var emitted: [QuotaThresholdAlert] = []
        for sample in samples {
            let key = "\(sample.providerId):\(sample.windowKey)"
            let bucket = sample.resetsAt.map { Int64(($0.timeIntervalSince1970 / 600.0).rounded()) }
            var state = states[key] ?? WindowState(resetBucket: bucket, highestAlertedThreshold: 0)

            // New reset window re-arms alerts cleanly.
            if state.resetBucket != bucket {
                state = WindowState(resetBucket: bucket, highestAlertedThreshold: 0)
            }

            // Hysteresis re-arm if usage fell meaningfully below the alerted threshold.
            if state.highestAlertedThreshold >= 90, sample.percent < 90 - Self.hysteresisDrop {
                state.highestAlertedThreshold = sample.percent >= 80 - Self.hysteresisDrop ? 80 : 0
            } else if state.highestAlertedThreshold >= 80, sample.percent < 80 - Self.hysteresisDrop {
                state.highestAlertedThreshold = 0
            }

            let crossed: QuotaThresholdAlert.Severity?
            if sample.percent >= 90 {
                crossed = .critical
            } else if sample.percent >= 80 {
                crossed = .warning
            } else {
                crossed = nil
            }

            if let severity = crossed, severity.rawValue > state.highestAlertedThreshold {
                state.highestAlertedThreshold = severity.rawValue
                let alert = QuotaThresholdAlert(
                    id: "\(key):\(severity.rawValue):\(bucket ?? 0)",
                    providerId: sample.providerId,
                    providerName: sample.providerName,
                    windowKey: sample.windowKey,
                    windowLabel: sample.windowLabel,
                    percent: sample.percent,
                    severity: severity,
                    resetsAt: sample.resetsAt,
                    triggeredAt: now
                )
                emitted.append(alert)
            }

            states[key] = state
        }
        return emitted
    }

    mutating func reset() {
        states.removeAll()
    }
}

/// Observable holder attached to `AppState` that surfaces active quota threshold alerts
/// without interrupting approvals or questions.
@MainActor
@Observable
final class QuotaAlertManager {
    private(set) var activeAlert: QuotaThresholdAlert?
    @ObservationIgnored private var tracker = QuotaThresholdAlertTracker()
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    func evaluate(
        claude: ClaudeQuotaSnapshot?,
        codex: CodexQuotaSnapshot?,
        kiro: KiroAccountUsageSnapshot?,
        enabled: Bool,
        now: Date = Date()
    ) {
        guard enabled else {
            dismiss()
            return
        }

        var samples: [QuotaThresholdAlertTracker.WindowSample] = []

        if let claude {
            for limit in claude.ordered where !limit.hasReset(now: now) {
                let label: String
                switch limit.kind {
                case .session: label = "5h"
                case .weeklyAll: label = "7d"
                case .weeklyScoped: label = limit.scopeLabel ?? "7d"
                }
                samples.append(.init(
                    providerId: "claude",
                    providerName: "Claude",
                    windowKey: limit.kind.rawValue,
                    windowLabel: label,
                    percent: limit.percent,
                    resetsAt: limit.resetsAt
                ))
            }
        }

        if let codex {
            if let pct = codex.fiveHour.usedPercent {
                samples.append(.init(
                    providerId: "codex",
                    providerName: "Codex",
                    windowKey: "fiveHour",
                    windowLabel: "5h",
                    percent: pct * 100.0,
                    resetsAt: codex.fiveHour.resetAt
                ))
            }
            if let pct = codex.weekly.usedPercent {
                samples.append(.init(
                    providerId: "codex",
                    providerName: "Codex",
                    windowKey: "weekly",
                    windowLabel: "7d",
                    percent: pct * 100.0,
                    resetsAt: codex.weekly.resetAt
                ))
            }
        }

        if let kiro {
            samples.append(.init(
                providerId: "kiro",
                providerName: "Kiro",
                windowKey: "account",
                windowLabel: "Credits",
                percent: kiro.percentageUsed,
                resetsAt: kiro.resetAt
            ))
        }

        let newAlerts = tracker.evaluate(samples: samples, now: now)
        guard let highest = newAlerts.max(by: {
            if $0.severity != $1.severity { return $0.severity < $1.severity }
            return $0.percent < $1.percent
        }) else { return }

        present(highest)
    }

    func present(_ alert: QuotaThresholdAlert, autoDismissAfter seconds: TimeInterval = 14) {
        activeAlert = alert
        dismissTask?.cancel()
        guard seconds > 0 else { return }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if self?.activeAlert?.id == alert.id {
                self?.activeAlert = nil
            }
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        activeAlert = nil
    }
}

// MARK: - Unified Multi-Provider Data Model

struct UnifiedQuotaWindow: Identifiable {
    let id: String
    let label: String
    let percent: Double
    let resetsAt: Date?
    let windowSeconds: TimeInterval?
    let explicitLevel: ClaudeQuotaLimit.Level?
    let isSurplus: Bool
    let customSubtitle: String?

    func elapsedFraction(now: Date) -> Double? {
        guard let windowSeconds else { return nil }
        return QuotaPaceCalculator.elapsedFraction(resetsAt: resetsAt, windowSeconds: windowSeconds, now: now)
    }

    func pace(now: Date) -> ClaudeQuotaLimit.Pace? {
        guard let windowSeconds else { return nil }
        return QuotaPaceCalculator.pace(percent: percent, resetsAt: resetsAt, windowSeconds: windowSeconds, now: now)
    }

    var accentColor: Color {
        if explicitLevel == .normal && isSurplus && percent < 80 {
            return ObsidianPaper.statusGreen
        }
        return QuotaPaceCalculator.severityColor(percent: percent, explicitLevel: explicitLevel)
    }
}

struct UnifiedQuotaProvider: Identifiable {
    let id: String
    let name: String
    let badge: String?
    let windows: [UnifiedQuotaWindow]
    let outerRingWindow: UnifiedQuotaWindow?
    let innerRingWindow: UnifiedQuotaWindow?
    let localSummary: String?
    let isStale: Bool
    let statusMessage: String?
    /// Explains `localSummary` on hover when its figures need it.
    var localSummaryHelp: String? = nil
    var history: UsageHistory? = nil

}

/// The Kiro 5-hour and today figures as text, shared by the footer and the
/// detail panel.
enum KiroUsageText {
    static func summary(_ usage: KiroUsageScanner.Snapshot, l10n: L10n) -> String {
        String(format: l10n["kiro_usage_local_5h"], KiroUsageScanner.formatWindow(usage.last5h, coverage: usage.last5hCoverage))
            + " · "
            + String(format: l10n["kiro_usage_local_today"], KiroUsageScanner.formatWindow(usage.today, coverage: usage.todayCoverage))
    }

    /// Where the figures come from and, when they are not exact, why.
    static func help(_ usage: KiroUsageScanner.Snapshot, l10n: L10n) -> String? {
        guard usage.source == .accountTotal else { return nil }
        var lines = [l10n["kiro_account_window_source"]]
        let coverages = [usage.last5hCoverage, usage.todayCoverage]
        if coverages.contains(.partial) { lines.append(l10n["kiro_window_partial_hint"]) }
        if coverages.contains(.pending) { lines.append(l10n["kiro_window_pending_hint"]) }
        return lines.joined(separator: "\n")
    }
}

enum UnifiedQuotaBuilder {
    private static func localTokenSummary(
        last5h: Int, today: Int, todayCacheReads: Int, cacheFormat: String, l10n: L10n
    ) -> String {
        let total = "5h \(ClaudeUsageScanner.formatTokens(last5h)) · \(l10n["usage_today"]) \(ClaudeUsageScanner.formatTokens(today))"
        guard todayCacheReads > 0 else { return total }
        let cached = String(format: cacheFormat, ClaudeUsageScanner.formatTokens(todayCacheReads))
        return "\(total) · \(cached)"
    }

    static func build(
        claudeSnapshot: ClaudeQuotaSnapshot?,
        claudeError: ClaudeQuotaClientError?,
        claudeUsage: ClaudeUsageScanner.Snapshot?,
        showClaudeQuota: Bool,
        showUsageStats: Bool,
        codexSnapshot: CodexQuotaSnapshot?,
        codexPlanType: String?,
        codexLocalUsage: CodexUsageScanner.Snapshot?,
        codexError: CodexQuotaFetchError?,
        kiroAccount: KiroAccountUsageSnapshot?,
        kiroIsUsingCache: Bool,
        kiroUsage: KiroUsageScanner.Snapshot?,
        l10n: L10n,
        now: Date = Date()
    ) -> [UnifiedQuotaProvider] {
        var providers: [UnifiedQuotaProvider] = []

        // 1. Claude
        let shownClaudeUsage = UsageFooterText.shownUsage(claudeUsage, enabled: showUsageStats)
        let claudeSummary = shownClaudeUsage.map { usage in
            localTokenSummary(
                last5h: usage.last5h.inputTokens + usage.last5h.cacheCreationTokens + usage.last5h.outputTokens,
                today: usage.today.inputTokens + usage.today.cacheCreationTokens + usage.today.outputTokens,
                todayCacheReads: usage.today.cacheReadTokens, cacheFormat: l10n["island_usage_plus_cache"], l10n: l10n
            )
        }
        let claudeSummaryHelp = shownClaudeUsage.map { UsageFooterText.usageTooltip($0, l10n: l10n) }
        let claudeHistory = showUsageStats ? claudeUsage?.history : nil
        let claudeContent = SessionListFooterContent.resolve(
            showClaudeQuota: showClaudeQuota,
            hasSnapshot: claudeSnapshot?.isEmpty == false,
            hasError: claudeError != nil,
            hasUsage: shownClaudeUsage != nil
        )
        if claudeContent.limits, let snap = claudeSnapshot {
            let windows = snap.ordered.map { limit -> UnifiedQuotaWindow in
                let label: String
                switch limit.kind {
                case .session: label = "5h"
                case .weeklyAll: label = l10n["quota_week"]
                case .weeklyScoped: label = limit.scopeLabel ?? l10n["quota_week"]
                }
                return UnifiedQuotaWindow(
                    id: "claude-\(limit.kind.rawValue)",
                    label: label,
                    percent: limit.percent,
                    resetsAt: limit.resetsAt,
                    windowSeconds: limit.kind.windowSeconds,
                    explicitLevel: limit.level,
                    isSurplus: ClaudeQuotaSelector.isSurplus(limit, now: now),
                    customSubtitle: nil
                )
            }
            let outer = windows.first { $0.id == "claude-session" } ?? windows.first
            let inner = windows.first { $0.id == "claude-weekly_all" }
                ?? windows.first { $0.id == "claude-weekly_scoped" }
            providers.append(UnifiedQuotaProvider(
                id: "claude",
                name: "Claude",
                badge: nil,
                windows: windows,
                outerRingWindow: outer,
                innerRingWindow: inner?.id == outer?.id ? nil : inner,
                localSummary: claudeSummary,
                isStale: claudeError != nil,
                statusMessage: claudeError != nil ? l10n["quota_stale"] : nil,
                localSummaryHelp: claudeSummaryHelp,
                history: claudeHistory
            ))
        } else if claudeContent.tokens || claudeHistory?.hasUsage == true {
            let errMsg = claudeContent.quotaMessage
                ? claudeError.map { UsageFooterText.quotaErrorMessage($0, l10n: l10n) } : nil
            providers.append(UnifiedQuotaProvider(
                id: "claude",
                name: "Claude",
                badge: nil,
                windows: [],
                outerRingWindow: nil,
                innerRingWindow: nil,
                localSummary: claudeSummary,
                isStale: false,
                statusMessage: errMsg,
                localSummaryHelp: claudeSummaryHelp,
                history: claudeHistory
            ))
        }

        // 2. Codex
        let codexSummary = codexLocalUsage.flatMap { usage -> String? in
            guard showUsageStats, usage.last5h.totalTokens > 0 || usage.today.totalTokens > 0 else { return nil }
            return localTokenSummary(
                last5h: usage.last5h.totalTokens, today: usage.today.totalTokens,
                todayCacheReads: usage.today.cachedInputTokens, cacheFormat: l10n["island_usage_includes_cache"], l10n: l10n
            )
        }
        let codexHistory = showUsageStats ? codexLocalUsage?.history : nil
        if let codex = codexSnapshot, (codex.fiveHour.hasReading || codex.weekly.hasReading) {
            var windows: [UnifiedQuotaWindow] = []
            if let pct = codex.fiveHour.usedPercent {
                windows.append(UnifiedQuotaWindow(
                    id: "codex-5h",
                    label: "5h",
                    percent: pct * 100.0,
                    resetsAt: codex.fiveHour.resetAt,
                    windowSeconds: CodexQuotaWindowKind.fiveHour.span,
                    explicitLevel: nil,
                    isSurplus: false,
                    customSubtitle: nil
                ))
            }
            if let pct = codex.weekly.usedPercent {
                windows.append(UnifiedQuotaWindow(
                    id: "codex-7d",
                    label: l10n["quota_week"],
                    percent: pct * 100.0,
                    resetsAt: codex.weekly.resetAt,
                    windowSeconds: CodexQuotaWindowKind.weekly.span,
                    explicitLevel: nil,
                    isSurplus: false,
                    customSubtitle: nil
                ))
            }
            let outer = windows.first { $0.id == "codex-5h" } ?? windows.first
            let inner = windows.first { $0.id == "codex-7d" }
            providers.append(UnifiedQuotaProvider(
                id: "codex",
                name: "Codex",
                badge: (codex.planType ?? codexPlanType)?.uppercased(),
                windows: windows,
                outerRingWindow: outer,
                innerRingWindow: inner?.id == outer?.id ? nil : inner,
                localSummary: codexSummary,
                isStale: codexError != nil,
                statusMessage: codexError != nil ? l10n["quota_stale"] : nil,
                history: codexHistory
            ))
        } else if codexSummary != nil || codexHistory?.hasUsage == true {
            providers.append(UnifiedQuotaProvider(
                id: "codex",
                name: "Codex",
                badge: codexPlanType?.uppercased(),
                windows: [],
                outerRingWindow: nil,
                innerRingWindow: nil,
                localSummary: codexSummary,
                isStale: false,
                statusMessage: nil,
                history: codexHistory
            ))
        }

        // 3. Kiro
        let hasKiroLocal = showUsageStats && kiroUsage?.hasDisplayableUsage == true
        let kiroLocalText = kiroUsage.map { KiroUsageText.summary($0, l10n: l10n) }
        let kiroLocalHelp = kiroUsage.flatMap { KiroUsageText.help($0, l10n: l10n) }
        if showUsageStats, let account = kiroAccount {
            let subtitle = String(
                format: l10n["kiro_usage_account"],
                String(format: "%.2f", account.currentUsage),
                String(format: "%.2f", account.usageLimit)
            )
            let win = UnifiedQuotaWindow(
                id: "kiro-account",
                label: l10n["quota_credits"],
                percent: account.percentageUsed,
                resetsAt: account.resetAt,
                windowSeconds: nil,
                explicitLevel: nil,
                isSurplus: false,
                customSubtitle: subtitle
            )
            let localText: String? = hasKiroLocal ? kiroLocalText : nil
            providers.append(UnifiedQuotaProvider(
                id: "kiro",
                name: "Kiro",
                badge: account.currentOverages > 0 ? "+\(String(format: "%.1f", account.currentOverages))" : nil,
                windows: [win],
                outerRingWindow: win,
                innerRingWindow: nil,
                localSummary: localText,
                isStale: kiroIsUsingCache,
                statusMessage: kiroIsUsingCache ? l10n["kiro_billing_cache"] : nil,
                localSummaryHelp: hasKiroLocal ? kiroLocalHelp : nil
            ))
        } else if hasKiroLocal, let localText = kiroLocalText {
            providers.append(UnifiedQuotaProvider(
                id: "kiro",
                name: "Kiro",
                badge: nil,
                windows: [],
                outerRingWindow: nil,
                innerRingWindow: nil,
                localSummary: localText,
                isStale: false,
                statusMessage: nil,
                localSummaryHelp: kiroLocalHelp
            ))
        }

        return providers
    }
}

// MARK: - Alert Banner View

/// Lightweight dismissible banner shown at the top of the expanded panel when
/// a provider crosses 80% or 90% quota usage.
struct QuotaThresholdAlertBanner: View {
    let alert: QuotaThresholdAlert
    let onInspect: () -> Void
    let onDismiss: () -> Void
    @ObservedObject private var l10n = L10n.shared

    private var accent: Color {
        alert.severity == .critical
            ? ObsidianPaper.dangerRed
            : ObsidianPaper.signalInk
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: alert.severity == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)

            VStack(alignment: .leading, spacing: 1) {
                Text(String(
                    format: l10n["quota_alert_title"],
                    alert.providerName,
                    alert.windowLabel,
                    Int(alert.percent.rounded())
                ))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(ObsidianPaper.inkPrimary)
                .lineLimit(1)

                if let resetsAt = alert.resetsAt,
                   let cd = ClaudeQuotaFormat.countdown(until: resetsAt) {
                    Text(String(format: l10n["quota_alert_resets_in"], cd))
                        .font(ObsidianPaper.label).monospacedDigit()
                        .foregroundStyle(ObsidianPaper.inkSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button(action: onInspect) {
                Text(l10n["quota_alert_details"])
                    .font(ObsidianPaper.label)
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(accent.opacity(0.18)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(ObsidianPaper.paperHairline))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(l10n["dismiss"])
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .paperCard()
        .padding(.horizontal, ObsidianPaper.spaceMD)
        .padding(.vertical, 4)
    }
}

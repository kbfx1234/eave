import SwiftUI
import EaveCore

@MainActor
enum IslandUsageRefresh {
    static func onExpansion(_ state: AppState, showUsage: Bool, showClaudeQuota: Bool) {
        guard (showUsage || showClaudeQuota),
              !RuntimeEnvironment.isIsolated, !RuntimeEnvironment.isRunningTests else { return }
        if showUsage {
            state.refreshClaudeUsageIfStale()
            state.refreshKiroUsage()
            KiroAccountUsageStore.shared.startAutoRefresh()
            KiroAccountUsageStore.shared.refreshOnExpansion()
        }
        if showUsage && ConfigInstaller.cliExists(source: "codex") {
            CodexQuotaStore.shared.startAutoRefresh()
        }
        state.evaluateQuotaAlerts()
    }

    static func refresh(_ state: AppState) {
        guard !RuntimeEnvironment.isIsolated, !RuntimeEnvironment.isRunningTests else { return }
        if UserDefaults.standard.bool(forKey: SettingsKey.showClaudeQuota) { state.claudeQuota.fetchNow() }
        if UserDefaults.standard.bool(forKey: SettingsKey.showUsageStats) {
            state.refreshClaudeUsageIfStale(force: true)
            state.refreshKiroUsage()
            KiroAccountUsageStore.shared.refresh()
        }
        if UserDefaults.standard.bool(forKey: SettingsKey.showUsageStats),
           ConfigInstaller.cliExists(source: "codex") {
            CodexQuotaStore.shared.refresh()
        }
    }
}

struct UsageDashboardView: View {
    let providers: [UnifiedQuotaProvider]
    var availableHeight: CGFloat
    @Binding var preferredProvider: String?
    let claudeError: ClaudeQuotaClientError?
    @ObservedObject private var l10n = L10n.shared
    @State private var contentHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let provider = providers.first(where: { $0.id == preferredProvider }) ?? providers.first {
            VStack(spacing: ObsidianPaper.spaceSM) {
                if providers.count > 1 {
                IslandSegmentedControl(
                    options: providers.map(\.id),
                    selection: Binding(get: { provider.id }, set: { preferredProvider = $0 }),
                    fillsWidth: true, selectionFill: ObsidianPaper.precisionBlue, selectionInk: .white
                ) { id in
                    providers.first(where: { $0.id == id })?.name ?? id
                }
                .padding(.horizontal, ObsidianPaper.spaceMD)
                .padding(.top, 4)
                }

                let history = provider.history
                let height = min(contentHeight > 0 ? contentHeight : 430, scrollBudget)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: ObsidianPaper.spaceSM) {
                        BentoQuotaCard(provider: provider, history: history, l10n: l10n)
                        if let history, !history.byModel.isEmpty {
                            ModelUsageCard(history: history, l10n: l10n)
                        }
                        if let history, history.hasUsage {
                            DailyActivityHeatmap(days: history.dailyBuckets, l10n: l10n)
                        }
                    }
                    .padding(.horizontal, ObsidianPaper.spaceMD)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                }
                .frame(height: height)
                .id(provider.id)
                .transition(.opacity)
            }
            .padding(.bottom, ObsidianPaper.spaceMD)
            .animation(ObsidianPaper.tabMotion(reduceMotion: reduceMotion), value: provider.id)
        } else {
            let message = claudeError.map { UsageFooterText.quotaErrorMessage($0, l10n: l10n) }
            Text(message ?? l10n["island_usage_empty"])
                .font(ObsidianPaper.body)
                .foregroundStyle(ObsidianPaper.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(ObsidianPaper.spaceMD)
                .paperCard()
                .padding(.horizontal, ObsidianPaper.spaceMD)
                .padding(.top, 4)
                .padding(.bottom, ObsidianPaper.spaceMD)
        }
    }

    private var scrollBudget: CGFloat {
        let controlsHeight = providers.count > 1 ? IslandSegmentedControl<String>.trackHeight + 4 : 0
        return max(0, (availableHeight > 0 ? availableHeight : 520)
                   - controlsHeight - ObsidianPaper.spaceSM - ObsidianPaper.spaceMD)
    }
}

private struct BentoQuotaCard: View {
    let provider: UnifiedQuotaProvider
    let history: UsageHistory?
    let l10n: L10n
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsQuotaDetails = false

    private struct Metric {
        let label: String
        let value: String
        var detail: String? = nil
        var progress: Double? = nil
        var help: String? = nil
    }

    private var leadQuota: UnifiedQuotaWindow? { provider.innerRingWindow ?? provider.outerRingWindow }
    private var locale: Locale { Locale(identifier: l10n.effectiveLanguage) }

    private var metrics: [Metric] {
        var values: [Metric] = []
        if let quota = leadQuota {
            let secondary = provider.outerRingWindow.flatMap { window in
                window.id == quota.id ? nil : "\(window.label) · \(percent(window.percent))"
            }
            values.append(Metric(
                label: quota.id == "claude-weekly_all" || quota.id == "codex-7d" ? l10n["island_usage_week_quota"] : quota.label,
                value: percent(quota.percent), detail: quota.customSubtitle ?? secondary,
                progress: quota.percent / 100
            ))
        }
        if let history, history.last7d.totalTokens > 0 {
            let period = history.last7d
            let previous = history.prev7d
            values.append(Metric(
                label: l10n["island_usage_week_tokens"], value: tokens(period.totalTokens),
                detail: comparison(Double(period.totalTokens), to: Double(previous.totalTokens), formatted: tokens(previous.totalTokens))
            ))
            if period.promptTokens > 0 {
                values.append(Metric(
                    label: l10n["island_usage_week_cache"], value: tokens(period.cacheReadTokens),
                    detail: period.cacheHitRate.map { String(format: l10n["island_usage_cache_hit"], percent($0 * 100)) }
                ))
            }
            if let cost = period.estimatedCost {
                let marker = period.unpricedTokens > 0 ? "≈" : ""
                values.append(Metric(
                    label: l10n["island_usage_cost"], value: marker + usd(cost, locale: locale),
                    detail: previous.estimatedCost.flatMap { comparison(cost, to: $0, formatted: usd($0, locale: locale)) },
                    help: period.unpricedTokens > 0 ? l10n["island_usage_partial_cost"] : l10n["island_usage_cost_help"]
                ))
            }
        }
        return values
    }

    var body: some View {
        TimelineView(.everyMinute) { clock in
            VStack(alignment: .leading, spacing: ObsidianPaper.spaceSM) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(provider.name)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(ObsidianPaper.inkPrimary)
                        if let quota = leadQuota, let reset = quota.resetsAt {
                            let resetTime = reset.formatted(.dateTime.weekday(.abbreviated).hour().minute().locale(locale))
                            Text("\(quota.label) · \(String(format: l10n["island_usage_resets"], resetTime))")
                                .font(ObsidianPaper.label)
                                .foregroundStyle(ObsidianPaper.inkSecondary)
                        }
                    }
                    Spacer(minLength: 4)
                    if let badge = provider.badge, !badge.isEmpty {
                        Text(badge)
                            .font(ObsidianPaper.label)
                            .lineLimit(1)
                            .foregroundStyle(ObsidianPaper.precisionBlue)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(ObsidianPaper.precisionBlue.opacity(0.11), in: Capsule())
                    }
                    if provider.isStale {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(ObsidianPaper.signalInk)
                            .help(l10n["quota_stale"])
                    }
                }
                let metrics = self.metrics
                ForEach(Array(stride(from: 0, to: metrics.count, by: 2)), id: \.self) { index in
                    Rectangle().fill(ObsidianPaper.paperHairline).frame(height: 1)
                    HStack(spacing: 8) {
                        metric(metrics[index])
                        if index + 1 < metrics.count {
                            Rectangle().fill(ObsidianPaper.paperHairline)
                                .frame(width: 1)
                            metric(metrics[index + 1])
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let localSummary = provider.localSummary {
                    Label(localSummary, systemImage: "internaldrive")
                        .font(ObsidianPaper.label)
                        .foregroundStyle(ObsidianPaper.inkSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .paperInset()
                        .help(provider.localSummaryHelp ?? "")
                }
                if provider.windows.contains(where: { $0.id != leadQuota?.id || $0.pace(now: clock.date) != nil }) {
                    DisclosureGroup(isExpanded: $showsQuotaDetails) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(provider.windows) { window in quotaDetail(window, now: clock.date) }
                        }
                        .padding(.top, 6)
                    } label: {
                        Text(l10n["quota_panel_title"])
                            .font(ObsidianPaper.label)
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                    }
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                }
                if let message = provider.statusMessage {
                    Label(message, systemImage: "exclamationmark.circle")
                        .font(ObsidianPaper.label)
                        .foregroundStyle(ObsidianPaper.signalInk)
                }
            }
            .padding(ObsidianPaper.spaceMD)
            .paperCard()
        }
    }

    private func metric(_ metric: Metric) -> some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                Text(metric.label)
                    .font(ObsidianPaper.label)
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                Text(metric.value)
                    .font(ObsidianPaper.hero)
                    .foregroundStyle(ObsidianPaper.inkPrimary)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .opacity : .numericText())
                    .animation(ObsidianPaper.tabMotion(reduceMotion: reduceMotion), value: metric.value)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let detail = metric.detail {
                    Text(detail)
                        .font(ObsidianPaper.label)
                        .foregroundStyle(ObsidianPaper.inkSecondary)
                        .monospacedDigit()
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if let progress = metric.progress {
                RadialTickGauge(progress: progress)
                    .frame(width: 42, height: 42)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(metric.help ?? "")
    }

    @ViewBuilder
    private func quotaDetail(_ window: UnifiedQuotaWindow, now: Date) -> some View {
        let pace = window.pace(now: now)
        let otherWindow = window.id != leadQuota?.id
        if otherWindow || pace != nil {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("\(window.label) · \(percent(window.percent))")
                        .foregroundStyle(window.accentColor)
                    Spacer(minLength: 8)
                    if let reset = window.resetsAt, let countdown = ClaudeQuotaFormat.countdown(until: reset, now: now) {
                        Text(String(format: l10n["quota_resets_in"], countdown))
                            .lineLimit(1)
                    }
                }
                if let pace {
                    Text(QuotaStyle.paceSentence(pace, l10n: l10n))
                        .foregroundStyle(pace.tone == .ahead ? ObsidianPaper.signalInk : ObsidianPaper.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if otherWindow {
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        ZStack(alignment: .leading) {
                            Capsule().fill(ObsidianPaper.paperHairline)
                            Capsule().fill(ObsidianPaper.precisionBlue)
                                .frame(width: max(0, min(1, window.percent / 100)) * width)
                            if let elapsed = window.elapsedFraction(now: now) {
                                Rectangle().fill(ObsidianPaper.inkPrimary).frame(width: 1, height: 7)
                                    .offset(x: elapsed * width)
                            }
                        }
                    }
                    .frame(height: 4)
                }
            }
            .font(ObsidianPaper.label)
            .foregroundStyle(ObsidianPaper.inkSecondary)
            .monospacedDigit()
        }
    }

    private func comparison(_ current: Double, to prior: Double, formatted: String) -> String? {
        guard prior > 0 else { return nil }
        let delta = ((current - prior) / prior).formatted(
            .percent.sign(strategy: .always(includingZero: false)).precision(.fractionLength(0))
        )
        return String(format: l10n["island_usage_previous"], formatted, delta)
    }
}

private struct RadialTickGauge: View {
    let progress: Double

    var body: some View {
        Canvas { context, size in
            let fraction = min(max(progress, 0), 1)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 3
            let start = Angle.degrees(135)
            let end = Angle.degrees(135 + 270 * fraction)
            func point(at angle: Angle, radius: CGFloat) -> CGPoint {
                CGPoint(x: center.x + cos(angle.radians) * radius, y: center.y + sin(angle.radians) * radius)
            }
            var ticks = Path()
            for i in 0...24 {
                let angle = Angle.degrees(135 + Double(i) * 270 / 24)
                ticks.move(to: point(at: angle, radius: radius))
                ticks.addLine(to: point(at: angle, radius: radius - 3))
            }
            context.stroke(ticks, with: .color(ObsidianPaper.inkMuted), lineWidth: 0.8)
            if fraction > 0 {
                var arc = Path()
                arc.addArc(center: center, radius: radius - 5, startAngle: start, endAngle: end, clockwise: false)
                context.stroke(arc, with: .color(ObsidianPaper.precisionBlue),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            var needle = Path()
            needle.move(to: center)
            needle.addLine(to: point(at: end, radius: radius - 2))
            context.stroke(needle, with: .color(ObsidianPaper.signalOrange),
                           style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)),
                         with: .color(ObsidianPaper.inkPrimary))
        }
        .accessibilityHidden(true)
    }
}

struct ModelUsageCard: View {
    let history: UsageHistory
    let l10n: L10n

    static func tokenBreakdown(_ total: UsageTokenTotals, l10n: L10n) -> String {
        String(format: l10n["island_usage_model_tokens"], tokens(total.inputTokens + total.cacheWriteTokens),
               tokens(total.cacheReadTokens), tokens(total.outputTokens))
    }

    var body: some View {
        let models = history.byModel.sorted { left, right in
            if left.value.totalTokens == right.value.totalTokens { return left.key < right.key }
            return left.value.totalTokens > right.value.totalTokens
        }
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n["island_usage_models"]).font(ObsidianPaper.title)
            ForEach(models.prefix(5), id: \.key) { model, total in
                VStack(spacing: 4) {
                    HStack {
                        Text(model == "unknown" ? l10n["island_usage_unknown_model"] : model)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(tokens(total.totalTokens)).monospacedDigit()
                    }
                    .font(.system(size: 11, weight: .bold))
                    SegmentedDotBar(fraction: Double(total.totalTokens) / Double(max(1, history.last7d.totalTokens)))
                    HStack {
                        Text(Self.tokenBreakdown(total, l10n: l10n))
                        Spacer(minLength: 4)
                        if let cost = total.estimatedCost {
                            let marker = total.unpricedTokens > 0 ? "≈" : ""
                            Text(String(format: l10n["island_usage_model_cost"], marker + usd(cost, locale: Locale(identifier: l10n.effectiveLanguage))))
                                .help(total.unpricedTokens > 0 ? l10n["island_usage_partial_cost"] : l10n["island_usage_cost_help"])
                        }
                    }
                    .font(ObsidianPaper.label)
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                    .monospacedDigit()
                }
            }
        }
        .foregroundStyle(ObsidianPaper.inkPrimary)
        .padding(ObsidianPaper.spaceMD)
        .paperCard()
    }
}

private struct SegmentedDotBar: View {
    let fraction: Double

    var body: some View {
        let filled = max(1, Int((min(1, fraction) * 18).rounded()))
        HStack(spacing: 2.5) {
            ForEach(0..<18) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(index < filled ? ObsidianPaper.precisionBlue : ObsidianPaper.inkPrimary.opacity(0.12))
                    .frame(height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct DailyActivityHeatmap: View {
    let days: [UsageHistory.Day]
    let l10n: L10n

    var body: some View {
        let locale = Locale(identifier: l10n.effectiveLanguage)
        let sorted = days.map(\.tokens).sorted()
        let peak = sorted.last ?? 0
        let p90 = sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count - 1) * 0.9)]
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(l10n["island_usage_activity"])
                    .font(ObsidianPaper.title)
                Spacer()
                Text(String(format: l10n["island_usage_days"], days.count))
                    .font(ObsidianPaper.label)
                    .foregroundStyle(ObsidianPaper.inkSecondary)
            }
            HStack(spacing: 10) {
                Text(days.first?.date.formatted(.dateTime.month(.abbreviated).day().locale(locale)) ?? "")
                Spacer()
                Label(l10n["island_usage_peak_legend"], systemImage: "circle.fill")
                    .foregroundStyle(ObsidianPaper.signalOrange)
                Text(l10n["usage_today"])
            }
            .font(ObsidianPaper.label)
            .foregroundStyle(ObsidianPaper.inkSecondary)
            HStack(spacing: 3) {
                ForEach(days) { day in
                    let label = "\(day.date.formatted(.dateTime.month().day().locale(locale))) · \(tokens(day.tokens))"
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color(day.tokens, peak: peak, p90: p90))
                        .aspectRatio(1, contentMode: .fit)
                        .help(label)
                        .accessibilityLabel(label)
                }
            }
        }
        .foregroundStyle(ObsidianPaper.inkPrimary)
        .padding(ObsidianPaper.spaceMD)
        .paperCard(ObsidianPaper.paperSecondary)
    }

    private func color(_ count: Int, peak: Int, p90: Int) -> Color {
        guard count > 0, peak > 0 else { return ObsidianPaper.inkPrimary.opacity(0.08) }
        if count > p90 { return ObsidianPaper.signalOrange }
        let level = min(3, Int(Double(count) / Double(peak) * 4))
        return ObsidianPaper.precisionBlue.opacity([0.22, 0.45, 0.68, 1][level])
    }
}

private func tokens(_ value: Int) -> String {
    ClaudeUsageScanner.formatTokens(value)
}

private func percent(_ value: Double) -> String {
    (value / 100).formatted(.percent.precision(.fractionLength(0...1)))
}

private func usd(_ value: Double, locale: Locale) -> String {
    value.formatted(.currency(code: "USD").precision(.fractionLength(2)).locale(locale))
}

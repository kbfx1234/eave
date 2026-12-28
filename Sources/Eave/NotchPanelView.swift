import SwiftUI
import EaveCore

/// Shared bounds for the collapsed-width scale setting — keeps the settings
/// slider and the width math in lockstep. Percent of the (simulated) notch width.
enum NotchWidthScale {
    static let min = 50
    static let max = 150
    static let step = 1
}

enum NotchWidthMetrics {
    static let windowWidthLimit: CGFloat = 620

    static func expandedWidth(screenWidth: CGFloat, reply: String? = nil, wide: Bool = false) -> CGFloat {
        let replyWide = reply.map { $0.contains("```") || $0.contains("| ---") || $0.contains("diff --git") } ?? false
        return min((wide || replyWide) ? ObsidianPaper.widePanelWidth : ObsidianPaper.panelWidth, max(0, screenWidth - 40))
    }

    static func collapsedWidth(
        clearance: CGFloat, screenWidth: CGFloat, hasNotch: Bool, isStandby: Bool, prehover: Bool
    ) -> CGFloat {
        let wings: CGFloat = isStandby ? 128 : 166
        let base = hasNotch ? clearance + wings : max(clearance + 36, wings + 8)
        let extra = prehover ? NotchHoverInteraction.prehoverWidthDelta : 0
        return min(base + extra, max(0, min(windowWidthLimit, screenWidth - 40)))
    }

    /// On notched displays the island can grow beyond the physical notch but never
    /// shrink under it — narrower would expose the bare hardware cutout (#268).
    static func effectiveNotchWidth(notchW: CGFloat, collapsedWidthScale: Int, hasNotch: Bool) -> CGFloat {
        let clampedScale = Swift.max(NotchWidthScale.min, Swift.min(collapsedWidthScale, NotchWidthScale.max))
        let scaled = notchW * CGFloat(clampedScale) / 100.0
        if hasNotch { return Swift.max(notchW, scaled) }
        return scaled
    }
}

// MARK: - Hover interaction state machine

/// Where the island is in its hover interaction. `prehover` is the immediate
/// lightweight acknowledgement (slight widen + scale) shown while the expand
/// delay is still running — a quick mouse pass-through only ever plays this
/// first stage and reverses, instead of popping the full panel open.
enum NotchHoverPhase {
    case collapsed
    case prehover
    case expanded
}

enum NotchHoverEvent {
    case mouseEntered
    case mouseExited
    case expandDelayElapsed
    case collapseDelayElapsed
}

enum NotchHoverInteraction {
    static let prehoverAnimationDuration: TimeInterval = 0.21
    static let expandDelay: TimeInterval = 0.5
    static let collapseDelay: TimeInterval = 0.5
    static let prehoverWidthDelta: CGFloat = 7
    static let prehoverScale: CGFloat = 1.004

    /// User-tunable range for `expandDelay` (Settings → Behavior). Below 0.1s
    /// every pass of the pointer toward the menu bar would pop the panel open;
    /// past 1s the island stops feeling like it responds to hover at all.
    static let expandDelayRange: ClosedRange<TimeInterval> = 0.1...1.0
    static let expandDelayStep: TimeInterval = 0.05

    /// The stored preference, clamped into `expandDelayRange`. A value written
    /// by hand (`defaults write`) or a corrupt one must never yield a zero or
    /// negative timer interval, so non-finite input falls back to the default.
    static func expandDelay(forSetting raw: Double) -> TimeInterval {
        guard raw.isFinite else { return expandDelay }
        return min(max(raw, expandDelayRange.lowerBound), expandDelayRange.upperBound)
    }

    /// Whether an elapsed hover delay may still open the session list. A card
    /// the island opened during the delay (an approval, or a question the user
    /// just clicked open) is waiting on the user; swapping it for the list
    /// would hide the one thing that needs an answer.
    static func hoverExpansionMayReplace(_ surface: IslandSurface) -> Bool {
        switch surface {
        case .approvalCard, .questionCard: return false
        default: return true
        }
    }

    static func nextPhase(from phase: NotchHoverPhase, event: NotchHoverEvent) -> NotchHoverPhase {
        switch (phase, event) {
        case (.collapsed, .mouseEntered):
            return .prehover
        case (.prehover, .mouseExited):
            return .collapsed
        case (.prehover, .expandDelayElapsed):
            return .expanded
        case (.expanded, .collapseDelayElapsed):
            return .collapsed
        default:
            return phase
        }
    }
}

enum ToolNameDisplay {
    static let compactMaxCharacters = 24
    static let compactMaxWidth: CGFloat = 120

    static func compact(_ tool: String, maxCharacters: Int = compactMaxCharacters) -> String {
        let trimmed = tool.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxCharacters > 3, trimmed.count > maxCharacters else { return trimmed }

        let components = trimmed.components(separatedBy: "__")
        let meaningfulSuffix: String?
        if components.count > 1, let last = components.last, !last.isEmpty {
            meaningfulSuffix = last
        } else {
            meaningfulSuffix = nil
        }
        let minimumPrefixCount = max(1, min(4, maxCharacters - 4))
        let suffixBudget = max(1, maxCharacters - minimumPrefixCount - 3)
        let suffixCount = meaningfulSuffix.map { min($0.count, suffixBudget) } ?? max(4, maxCharacters / 2)
        let prefixCount = max(1, maxCharacters - suffixCount - 3)
        return "\(trimmed.prefix(prefixCount))...\(trimmed.suffix(suffixCount))"
    }
}

struct NotchPanelView: View {
    var appState: AppState
    let hasNotch: Bool
    let notchHeight: CGFloat
    let notchW: CGFloat
    let screenWidth: CGFloat

    @AppStorage(SettingsKey.smartSuppress) private var smartSuppress = SettingsDefaults.smartSuppress
    @AppStorage(SettingsKey.hideWhenNoSession) private var hideWhenNoSession = SettingsDefaults.hideWhenNoSession
    @AppStorage(SettingsKey.showToolStatus) private var showToolStatus = SettingsDefaults.showToolStatus
    @AppStorage(SettingsKey.collapsedWidthScale) private var collapsedWidthScale = SettingsDefaults.collapsedWidthScale
    @AppStorage(SettingsKey.showUsageStats) private var showUsageStats = SettingsDefaults.showUsageStats
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota
    @AppStorage(SettingsKey.claudeQuotaChip) private var claudeQuotaChip = SettingsDefaults.claudeQuotaChip
    @AppStorage(SettingsKey.hapticOnHover) private var hapticOnHover = SettingsDefaults.hapticOnHover
    @AppStorage(SettingsKey.hapticIntensity) private var hapticIntensity = SettingsDefaults.hapticIntensity
    @AppStorage(SettingsKey.showSessionRecap) private var showSessionRecap = SettingsDefaults.showSessionRecap
    @AppStorage(SettingsKey.hoverExpandDelay) private var hoverExpandDelay = SettingsDefaults.hoverExpandDelay
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @AppStorage(SettingsKey.islandSurfaceStyle) private var islandSurfaceStyle = SettingsDefaults.islandSurfaceStyle
    @AppStorage(SettingsKey.floatingPillOnExternalDisplay) private var floatingPillOnExternalDisplay = SettingsDefaults.floatingPillOnExternalDisplay
    @AppStorage(SettingsKey.ambientGlowEnabled) private var ambientGlowEnabled = SettingsDefaults.ambientGlowEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Delayed hover: prevents accidental expansion when mouse passes through
    @State private var hoverTimer: Timer?
    @State private var isHovered = false
    @State private var idleHovered = false
    /// The remove-idle banner's height while it is up, which the session list
    /// gives up (its estimate until the first layout measures it).
    @State private var removalBannerHeight: CGFloat = 50
    @State private var quotaAlertBannerHeight: CGFloat = 46
    @State private var dropBannerHeight: CGFloat = 34
    @State private var isIslandDropTargeted = false
    /// Three-stage hover: collapsed → prehover (immediate ack) → expanded (after delay)
    @State private var hoverPhase: NotchHoverPhase = .collapsed
    @State private var taskTab: IslandTab = .all
    @State private var preferredProvider: String?
    @ObservedObject private var codexQuota = CodexQuotaStore.shared
    @ObservedObject private var kiroQuota = KiroAccountUsageStore.shared
    @ObservedObject private var l10n = L10n.shared
    /// Window height and card chrome for the completion card's reply area.
    @State private var cardSpace = CompletionCardSpace()
    /// Measured height of the visible black island (excluding the transparent
    /// spacer below it), used to verify whether the pointer actually left the
    /// island before collapsing on a spurious AppKit mouseExited.
    @State private var visibleIslandHeight: CGFloat = 0

    private var isActive: Bool { !appState.sessions.isEmpty }
    /// First launch / no-session state should still render a visible marker so the app
    /// doesn't disappear completely behind the physical notch.
    private var showIdleIndicator: Bool {
        !isActive && !hideWhenNoSession
    }
    /// Whether the bar content should be visible (respects hideWhenNoSession)
    private var showBar: Bool {
        isActive && !(hideWhenNoSession && appState.activeSessionCount == 0)
    }
    private var shouldShowExpanded: Bool {
        (showBar || showIdleIndicator) && appState.surface.isExpanded
    }
    /// Prehover acknowledgement is only rendered on the collapsed active bar —
    /// once the surface expands (from hover or any other path) it disappears.
    private var shouldShowPrehover: Bool {
        showBar && !shouldShowExpanded && hoverPhase == .prehover
    }

    /// On non-notched / external displays, render as a detached floating capsule
    /// a few points below the screen top edge (inspired by Alcove / DynamicLake).
    /// Physical-notch displays always stay anchored to the cutout.
    private var isFloatingPill: Bool {
        !hasNotch && floatingPillOnExternalDisplay
    }

    private var usesFrostedGlass: Bool {
        IslandSurfaceStyle(rawValue: islandSurfaceStyle) == .frostedGlass && (shouldShowExpanded || isFloatingPill)
    }

    private var attentionRim: Color? {
        guard ambientGlowEnabled, shouldShowExpanded else { return nil }
        switch appState.surface {
        case .approvalCard: return ObsidianPaper.signalOrange
        case .questionCard: return ObsidianPaper.precisionBlue
        default: return nil
        }
    }

    private var collapsedRecapTooltip: String {
        guard showSessionRecap, !shouldShowExpanded else { return "" }
        let sid = appState.rotatingSessionId ?? appState.activeSessionId ?? appState.sessions.keys.sorted().first
        return SessionMetadataStyle.collapsedRecapTooltip(
            for: sid.flatMap { appState.sessions[$0] },
            showProjectName: showProjectName
        )
    }

    private var effectiveNotchW: CGFloat {
        NotchWidthMetrics.effectiveNotchWidth(
            notchW: notchW, collapsedWidthScale: collapsedWidthScale, hasNotch: hasNotch
        )
    }

    private var tab: Binding<IslandTab> {
        Binding {
            appState.showQuotaDetailPanel && appState.surface == .sessionList ? .usage : taskTab
        } set: { selection in
            if selection != .usage { taskTab = selection }
            appState.showQuotaDetailPanel = selection == .usage
        }
    }

    private var providers: [UnifiedQuotaProvider] {
        UnifiedQuotaBuilder.build(
            claudeSnapshot: appState.claudeQuota.snapshot,
            claudeError: appState.claudeQuota.lastError,
            claudeUsage: appState.claudeUsage,
            showClaudeQuota: showClaudeQuota,
            showUsageStats: showUsageStats,
            codexSnapshot: codexQuota.snapshot,
            codexPlanType: codexQuota.snapshot?.planType ?? codexQuota.displayProvider,
            codexLocalUsage: codexQuota.localUsage,
            codexError: codexQuota.error,
            kiroAccount: kiroQuota.snapshot,
            kiroIsUsingCache: kiroQuota.isUsingCache,
            kiroUsage: appState.kiroUsage,
            l10n: l10n
        )
    }

    private var panelWidth: CGFloat {
        if shouldShowExpanded {
            let reply = appState.justCompletedSessionId.flatMap { appState.sessions[$0] }.map { session in
                session.recentMessages.last(where: { !$0.isUser })?.text ?? session.lastAssistantMessage ?? ""
            }
            let focusedApproval = appState.surface.approvalSessionId.flatMap { id in
                appState.pendingPermission(forSession: id)?.event.toolName
                    ?? appState.sessions[id]?.currentTool
            }?.lowercased()
            let approvalDiff = focusedApproval.map { tool in
                tool.contains("edit") || tool.contains("write") || tool.contains("patch") || tool.contains("diff")
            } == true
            return NotchWidthMetrics.expandedWidth(screenWidth: screenWidth, reply: reply, wide: approvalDiff)
        }
        guard showBar || showIdleIndicator else { return max(0, effectiveNotchW - (hasNotch ? 20 : 0)) }
        return NotchWidthMetrics.collapsedWidth(
            clearance: effectiveNotchW,
            screenWidth: screenWidth,
            hasNotch: hasNotch,
            isStandby: showIdleIndicator,
            prehover: shouldShowPrehover || idleHovered
        )
    }

    private var taskBodyHeight: CGFloat {
        SessionListMetrics.availableHeight(
            windowHeight: cardSpace.windowHeight,
            notchHeight: (hasNotch ? notchHeight : 0) + ObsidianPaper.headerHeight,
            isFloatingPill: isFloatingPill
        )
    }

    private var cardTransition: AnyTransition {
        reduceMotion ? .opacity.animation(.easeInOut(duration: 0.12))
            : .opacity.combined(with: .offset(y: -4))
    }

    private func openFromGlance() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        if appState.hiddenPendingQuestionSessionId != nil {
            appState.openPendingQuestionCard()
        } else {
            hoverPhase = .expanded
            appState.openSessionListFromCard()
        }
    }

    private func collapseFromHeader() {
        hoverTimer?.invalidate()
        hoverTimer = nil
        hoverPhase = .collapsed
        switch appState.surface {
        case .approvalCard(let id): appState.dismissPermissionPrompt(expectedSessionId: id)
        case .questionCard(let id): appState.dismissQuestion(expectedSessionId: id)
        default:
            appState.cancelCompletionQueue()
            withAnimation(reduceMotion ? nil : NotchAnimation.close) { appState.surface = .collapsed }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if shouldShowExpanded {
                    if hasNotch {
                        Color.clear.frame(height: notchHeight)
                    }
                    NotchHeaderBar(appState: appState, tab: tab, onRefresh: {
                        IslandUsageRefresh.refresh(appState)
                    }, onCollapse: collapseFromHeader)

                    switch appState.surface {
                    case .approvalCard(let sid):
                        // Card is addressed by session — render that session's
                        // request, not whatever is at the head of the queue. (#308)
                        if let pending = appState.pendingPermission(forSession: sid) {
                            let session = appState.sessions[sid]
                            ApprovalBar(
                                tool: pending.event.toolName ?? "Unknown",
                                toolInput: pending.event.toolInput,
                                queuePosition: appState.permissionQueuePosition(forSession: sid),
                                queueTotal: appState.approvalCardSessionIds.count,
                                session: session,
                                sessionId: sid,
                                appState: appState,
                                alwaysScope: pending.alwaysScope,
                                onAllow: { appState.approvePermission(always: false, expectedSessionId: sid) },
                                onAlwaysAllow: { appState.approvePermission(always: true, expectedSessionId: sid) },
                                onDeny: { appState.denyPermission(expectedSessionId: sid) },
                                onDismiss: { appState.dismissPermissionPrompt(expectedSessionId: sid) }
                            )
                            .id(pending.id)
                            .transition(cardTransition)
                        }
                    case .questionCard(let sid):
                        let session = appState.sessions[sid]
                        if let q = appState.pendingQuestion(forSession: sid) {
                            QuestionBar(
                                question: q.question.question,
                                options: q.question.options,
                                descriptions: q.question.descriptions,
                                allQuestions: q.askUserQuestionState?.items ?? [],
                                requestId: q.id,
                                sessionSource: session?.source,
                                sessionContext: session?.cwd,
                                session: session,
                                sessionId: sid,
                                appState: appState,
                                queuePosition: appState.questionQueuePosition(forSession: sid),
                                queueTotal: appState.questionCardSessionIds.count,
                                onAnswer: { appState.answerQuestion($0, expectedSessionId: sid) },
                                onAnswerMulti: { appState.answerQuestionMulti($0, expectedSessionId: sid) },
                                onSkip: { appState.skipQuestion(expectedSessionId: sid) },
                                onDismiss: { appState.dismissQuestion(expectedSessionId: sid) }
                            )
                            // One view per request. Answering a card promotes the
                            // next session's request into this same slot, and
                            // without a new identity SwiftUI hands it the previous
                            // card's @State — answers, selection and typed text
                            // included. (#333)
                            .id(q.id)
                            .transition(cardTransition)
                        } else if let preview = appState.previewQuestionPayload {
                            QuestionBar(
                                question: preview.question,
                                options: preview.options,
                                descriptions: preview.descriptions,
                                allQuestions: [],
                                requestId: nil,
                                sessionSource: session?.source,
                                sessionContext: session?.cwd,
                                session: session,
                                sessionId: sid,
                                appState: appState,
                                queuePosition: 1,
                                queueTotal: 1,
                                onAnswer: { _ in },
                                onAnswerMulti: { _ in },
                                onSkip: { },
                                onDismiss: { }
                            )
                            .transition(cardTransition)
                        }
                    case .completionCard:
                        if let id = appState.justCompletedSessionId {
                            SessionListView(appState: appState, onlySessionId: id)
                                .transition(cardTransition)
                        }
                    case .sessionList:
                        let providers = self.providers
                        Group {
                            if appState.showQuotaDetailPanel {
                                UsageDashboardView(
                                    providers: providers,
                                    availableHeight: taskBodyHeight,
                                    preferredProvider: $preferredProvider,
                                    claudeError: showClaudeQuota ? appState.claudeQuota.lastError : nil
                                )
                                    .transition(cardTransition)
                            } else {
                                // The panel window is clamped to the screen. Measure
                                // its height from the outer window container instead of
                                // a GeometryReader here — a GeometryReader would stretch
                                // the island's black background to fill the entire
                                // window even when only one card is shown.
                                VStack(spacing: 0) {
                                    // Only what is still removable as it was when the
                                    // button was clicked: the count follows, and the
                                    // banner goes once nothing is left to remove.
                                    let pending = appState.pendingIdleSessionRemoval
                                    let activeQuotaAlert = appState.quotaAlerts.activeAlert
                                    if let pending {
                                        IdleSessionRemovalBanner(
                                            count: pending.cardCount,
                                            onCancel: appState.cancelIdleSessionRemoval,
                                            onRemove: appState.confirmIdleSessionRemoval
                                        )
                                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { removalBannerHeight = $0 }
                                        .transition(cardTransition)
                                    }
                                    if let activeQuotaAlert {
                                        QuotaThresholdAlertBanner(
                                            alert: activeQuotaAlert,
                                            onInspect: {
                                                withAnimation(reduceMotion ? nil : NotchAnimation.micro) {
                                                    preferredProvider = activeQuotaAlert.providerId
                                                    tab.wrappedValue = .usage
                                                    appState.quotaAlerts.dismiss()
                                                }
                                            },
                                            onDismiss: {
                                                withAnimation(reduceMotion ? nil : NotchAnimation.micro) {
                                                    appState.quotaAlerts.dismiss()
                                                }
                                            }
                                        )
                                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { quotaAlertBannerHeight = $0 }
                                        .transition(cardTransition)
                                    }
                                    let dropText: String? = appState.dropFeedbackMessage
                                        ?? (appState.isDraggingFileOverIsland ? L10n.shared["drop_hint_banner"] : nil)
                                    if let dropText {
                                        NotchDropBanner(
                                            text: dropText,
                                            isFeedback: appState.dropFeedbackMessage != nil
                                        )
                                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dropBannerHeight = $0 }
                                        .transition(cardTransition)
                                    }
                                    let topBannerReserve = (pending == nil ? 0 : removalBannerHeight)
                                        + (activeQuotaAlert == nil ? 0 : quotaAlertBannerHeight)
                                        + (dropText == nil ? 0 : dropBannerHeight)
                                    SessionListView(
                                        appState: appState,
                                        onlySessionId: nil,
                                        reservedHeight: topBannerReserve,
                                        availableHeight: taskBodyHeight,
                                        activeOnly: taskTab == .active,
                                        providers: providers,
                                        onUsage: { tab.wrappedValue = .usage }
                                    )
                                }
                                .animation(reduceMotion ? nil : NotchAnimation.micro, value: appState.pendingIdleSessionRemoval != nil)
                                .animation(reduceMotion ? nil : NotchAnimation.micro, value: appState.quotaAlerts.activeAlert?.id)
                                .animation(reduceMotion ? nil : NotchAnimation.micro, value: appState.dropFeedbackMessage)
                                .animation(reduceMotion ? nil : NotchAnimation.micro, value: appState.isDraggingFileOverIsland)
                                .transition(cardTransition)
                            }
                        }
                        .onAppear {
                            IslandUsageRefresh.onExpansion(appState, showUsage: showUsageStats, showClaudeQuota: showClaudeQuota)
                        }
                        .onChange(of: kiroQuota.snapshot) { _, _ in
                            if showUsageStats { appState.refreshKiroUsage() }
                            appState.evaluateQuotaAlerts()
                        }
                        .onChange(of: codexQuota.snapshot) { _, _ in appState.evaluateQuotaAlerts() }
                    case .collapsed:
                        EmptyView()
                    }
                } else if showBar || showIdleIndicator {
                    Button(action: openFromGlance) {
                        NotchGlanceBar(
                            appState: appState,
                            width: panelWidth,
                            clearance: hasNotch ? effectiveNotchW : 0,
                            showsTool: showToolStatus,
                            quota: QuotaChip.limit(appState: appState, enabled: showClaudeQuota, modeRaw: claudeQuotaChip)
                        )
                        .frame(height: notchHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(collapsedRecapTooltip)
                } else {
                    Color.clear.frame(height: notchHeight)
                }
            }
            .recordsCompletionCardChrome(in: cardSpace)
            .frame(width: panelWidth)
            .animation(reduceMotion ? nil : NotchAnimation.open, value: panelWidth)
            .clipped()
            .foregroundStyle(ObsidianPaper.inkPrimary)
            .environment(\.colorScheme, .light)
            .background {
                let shape: AnyShape = isFloatingPill
                    ? AnyShape(RoundedRectangle(cornerRadius: shouldShowExpanded ? ObsidianPaper.shellBottomRadius : notchHeight / 2))
                    : AnyShape(NotchPanelShape(
                        topExtension: shouldShowExpanded ? 14 : 3,
                        bottomRadius: shouldShowExpanded ? ObsidianPaper.shellBottomRadius : 12,
                        minHeight: notchHeight
                    ))
                ZStack {
                    if usesFrostedGlass {
                        IslandVisualEffectView()
                            .overlay(ObsidianPaper.shellBackground.opacity(0.42))
                            .clipShape(shape)
                    } else {
                        shape.fill(ObsidianPaper.shellBackground)
                    }
                    if shouldShowExpanded || isFloatingPill {
                        let rimColor = attentionRim?.opacity(usesFrostedGlass ? 0.45 : 0.35)
                            ?? (usesFrostedGlass ? Color.white.opacity(0.16) : ObsidianPaper.shellBorder)
                        shape.stroke(rimColor, lineWidth: 0.75)
                            .clipShape(shape)
                            .allowsHitTesting(false)
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleIslandHeight = $0 }
            .padding(.top, isFloatingPill ? 5 : 0)
            .scaleEffect(shouldShowPrehover && !reduceMotion ? NotchHoverInteraction.prehoverScale : 1, anchor: .top)
            .contentShape(Rectangle())
            .onDrop(of: NotchFileDropHandler.supportedTypes, isTargeted: $isIslandDropTargeted) { providers in
                appState.isDraggingFileOverIsland = false
                // Dropped onto the notch bar itself (not a specific card) -> route to the active session.
                guard let targetId = appState.activeSessionId ?? appState.sessions.keys.sorted().first,
                      let targetSession = appState.sessions[targetId] else { return false }
                Task {
                    let urls = await NotchFileDropHandler.extractFileURLs(from: providers)
                    guard !urls.isEmpty else { return }
                    await MainActor.run {
                        NotchFileDropHandler.deliver(urls: urls, to: targetSession, sessionId: targetId, appState: appState)
                    }
                }
                return true
            }
            .onChange(of: isIslandDropTargeted) { _, targeted in
                appState.isDraggingFileOverIsland = targeted
                if targeted, !appState.sessions.isEmpty, appState.surface == .collapsed {
                    hoverTimer?.invalidate()
                    hoverTimer = nil
                    hoverPhase = .expanded
                    withAnimation(reduceMotion ? nil : NotchAnimation.open) {
                        appState.surface = .sessionList
                        appState.cancelCompletionQueue()
                    }
                }
            }
            .onHover { hovering in
                // The pointer is on the island itself — what follow-up
                // reminders count as "reading this card" — whatever the
                // hover then does to the surface below.
                appState.followUps.pointerOverIsland = hovering
                // Idle indicator hover — delay un-hover to prevent oscillation when
                // the animated width change crosses the mouse position (#52).
                if showIdleIndicator && !shouldShowExpanded {
                    if hovering {
                        hoverTimer?.invalidate()
                        hoverTimer = nil
                        withAnimation(reduceMotion ? nil : NotchAnimation.micro) { idleHovered = true }
                    } else {
                        hoverTimer?.invalidate()
                        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in
                            Task { @MainActor in
                                withAnimation(reduceMotion ? nil : NotchAnimation.micro) { idleHovered = false }
                            }
                        }
                    }
                    return
                }
                switch appState.surface {
                case .approvalCard, .questionCard: return
                case .completionCard:
                    // Completion card: mark entered on hover-in, block collapse until entered
                    if hovering {
                        appState.completionHasBeenEntered = true
                    } else if appState.completionHasBeenEntered || appState.deferCollapseOnMouseLeave {
                        // Mouse entered then left — allow collapse (immediate or deferred)
                        hoverTimer?.invalidate()
                        hoverTimer = nil
                        appState.deferCollapseOnMouseLeave = false
                        appState.cancelCompletionQueue()
                        withAnimation(reduceMotion ? nil : NotchAnimation.close) {
                            appState.surface = .collapsed
                        }
                    }
                    return
                default: break
                }
                // Never auto-collapse while dragging a file or screenshot over the island
                if !hovering && appState.isDraggingFileOverIsland { return }
                // Respect collapseOnMouseLeave setting
                if !hovering && !SettingsManager.shared.collapseOnMouseLeave { return }
                // Smart suppress: don't auto-expand when active session's terminal is foreground
                if hovering && smartSuppress {
                    if let delegate = NSApp.delegate as? AppDelegate,
                       let pc = delegate.panelController,
                       pc.isActiveTerminalForeground() {
                        return
                    }
                }

                isHovered = hovering
                if hovering {
                    // Immediate lightweight acknowledgement; a quick pass-through
                    // only ever plays this first stage and reverses.
                    withAnimation(reduceMotion ? nil : NotchAnimation.hoverPrehover) {
                        hoverPhase = NotchHoverInteraction.nextPhase(from: hoverPhase, event: .mouseEntered)
                    }
                    // Delay full expansion to avoid accidental triggers
                    hoverTimer?.invalidate()
                    hoverTimer = Timer.scheduledTimer(
                        withTimeInterval: NotchHoverInteraction.expandDelay(forSetting: hoverExpandDelay),
                        repeats: false
                    ) { _ in
                        Task { @MainActor in
                            // Guard: mouse may have left during the delay
                            guard isHovered else { return }
                            guard NotchHoverInteraction.hoverExpansionMayReplace(appState.surface) else { return }
                            if hapticOnHover {
                                let performer = NSHapticFeedbackManager.defaultPerformer
                                switch hapticIntensity {
                                case 3: // strong: two taps
                                    performer.perform(.levelChange, performanceTime: .now)
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                        performer.perform(.levelChange, performanceTime: .now)
                                    }
                                case 2: // medium
                                    performer.perform(.levelChange, performanceTime: .default)
                                default: // light
                                    performer.perform(.alignment, performanceTime: .default)
                                }
                            }
                            hoverPhase = NotchHoverInteraction.nextPhase(from: hoverPhase, event: .expandDelayElapsed)
                            withAnimation(reduceMotion ? nil : NotchAnimation.open) {
                                appState.surface = .sessionList
                                appState.cancelCompletionQueue()
                                if appState.activeSessionId == nil {
                                    appState.activeSessionId = appState.sessions.keys.sorted().first
                                }
                            }
                        }
                    }
                } else {
                    // Reverse the prehover acknowledgement right away…
                    withAnimation(reduceMotion ? nil : NotchAnimation.hoverPrehover) {
                        hoverPhase = NotchHoverInteraction.nextPhase(from: hoverPhase, event: .mouseExited)
                    }
                    // …and collapse an expanded panel after a grace delay so an
                    // accidental mouse-out doesn't flicker it shut.
                    scheduleHoverCollapseCheck(delay: NotchHoverInteraction.collapseDelay)
                }
            }
            .onChange(of: appState.surface) { _, newSurface in
                // The surface can change from outside the hover flow (auto-expand
                // cards, click-to-close, …) — keep the phase from going stale.
                if newSurface == .collapsed {
                    hoverTimer?.invalidate()
                    hoverTimer = nil
                    if !isHovered {
                        hoverPhase = .collapsed
                    }
                } else if newSurface.isExpanded && hoverPhase != .expanded {
                    hoverPhase = .expanded
                }
            }
            Spacer()
                .allowsHitTesting(false)
        }
        // minHeight 0: the frame is the window's height even when the content
        // runs taller (without it the frame grows with its content), so the
        // measurement below is the window, and any overflow runs off the
        // bottom instead of pushing the notch bar off the top.
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        // The hosting view fills the panel window, whose height is already
        // clamped to the screen.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardSpace.recordWindowHeight($0) }
        .environment(cardSpace)
        .transaction { transaction in
            if reduceMotion && transaction.animation != nil {
                transaction.animation = .easeInOut(duration: 0.12)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.12) : NotchAnimation.open, value: appState.surface)
        .animation(ObsidianPaper.tabMotion(reduceMotion: reduceMotion), value: appState.showQuotaDetailPanel)
    }

    /// Collapse an expanded panel after `delay`, unless SwiftUI's `onHover(false)`
    /// was a spurious AppKit tracking-area exit fired during a layout shift or
    /// drawer toggle while the hardware pointer is still physically on the island.
    private func scheduleHoverCollapseCheck(delay: TimeInterval) {
        hoverTimer?.invalidate()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
            Task { @MainActor in
                guard !isHovered else { return }
                guard appState.surface.isExpanded else { return }
                if let delegate = NSApp.delegate as? AppDelegate,
                   let pc = delegate.panelController,
                   pc.isPointerInsideVisibleIsland(
                       islandWidth: panelWidth,
                       islandHeight: visibleIslandHeight,
                       topInset: isFloatingPill ? 5 : 0
                   ) {
                    appState.followUps.pointerOverIsland = true
                    scheduleHoverCollapseCheck(delay: 0.25)
                    return
                }
                hoverPhase = NotchHoverInteraction.nextPhase(from: hoverPhase, event: .collapseDelayElapsed)
                withAnimation(reduceMotion ? nil : NotchAnimation.close) {
                    appState.surface = .collapsed
                }
            }
        }
    }
}


// MARK: - Session grouping

struct SessionGroupingTab {
    let tag: String
    let nameKey: String

    static let all = [
        SessionGroupingTab(tag: "all", nameKey: "group_all"),
        SessionGroupingTab(tag: "status", nameKey: "group_status"),
        SessionGroupingTab(tag: "cli", nameKey: "group_cli"),
    ]
}

enum SessionLiveOutputDisplay {
    static func summary(for session: SessionSnapshot?, maxCharacters: Int = 160) -> String? {
        guard maxCharacters > 0,
              let session,
              session.status != .idle,
              SessionSnapshot.normalizedSupportedSource(session.source) == "codex",
              let liveOutput = session.liveCodexOutput else { return nil }

        // Streamed replies are Markdown; flatten it so the one-line bar shows
        // words, not `##`, `**` or table pipes. Cached: the bar re-renders
        // far more often than the output changes.
        let flattened = ChatMessageTextFormatter.markdownPreview(liveOutput, singleLine: true)
        let normalized = String(flattened.characters)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !normalized.isEmpty else { return nil }
        guard normalized.count > maxCharacters else { return normalized }
        if maxCharacters == 1 { return "\u{2026}" }
        return String(normalized.prefix(maxCharacters - 1)) + "\u{2026}"
    }
}

// MARK: - Compact Tool Status (non-notch center area)

/// What the collapsed bar's centre leads with: the project folder, or the
/// session title when "Show project name" is off. Capped in width — an
/// AI-generated title runs to dozens of characters and would otherwise push
/// the tool and its description out of the bar. A short label still hugs its
/// text.
struct CompactContextLabel: View {
    let text: String

    static let fontSize: CGFloat = 10
    static let maxWidth: CGFloat = 120

    /// The label's widest extent: its text's width, up to `maxWidth`.
    static func width(for text: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        // A point of slack: Text truncates a label measured to the exact width.
        let ideal = (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 1
        return min(ideal, maxWidth)
    }

    var body: some View {
        Text(text)
            .font(ObsidianPaper.label)
            .foregroundStyle(ObsidianPaper.shellTextPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
            // minWidth 0 keeps it shrinkable when the bar is narrower still.
            .frame(minWidth: 0, maxWidth: Self.width(for: text), alignment: .leading)
    }
}

struct NotchIconButton: View {
    let icon: String
    var tint: Color = ObsidianPaper.shellTextPrimary
    var tooltip: String? = nil
    var accessibilityTitle: String? = nil
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    /// The circular hit target.
    static let hitSize: CGFloat = 24

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint.opacity(isEnabled ? (hovering ? 1.0 : 0.85) : 0.3))
                .frame(width: Self.hitSize, height: Self.hitSize)
                .background(
                    Circle()
                        .fill(isEnabled && hovering ? tint.opacity(0.18) : ObsidianPaper.shellControlFill)
                )
                .scaleEffect(isEnabled && hovering && !reduceMotion ? 1.1 : 1.0)
                .frame(width: Self.hitSize, height: Self.hitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .help(tooltip ?? "")
        // Icon-only: VoiceOver would otherwise read the symbol name
        // ("gearshape"), in English, instead of what the button does.
        .accessibilityLabel(accessibilityTitle ?? tooltip ?? icon)
    }
}

private struct ApprovalToolDetailView: View {
    let tool: String
    let toolInput: [String: Any]?
    var maxLines: Int? = nil
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize

    /// Follows Content Font Size, like the rest of the card (and the session
    /// list, which shows this view under "Details").
    private var type: NotchCardTypography { NotchCardTypography(contentFontSize: contentFontSize) }

    private var filePath: String? {
        toolInput?["file_path"] as? String
    }

    var body: some View {
        Group {
            switch tool {
            case "Bash", "exec_command", "run_command", "shell":
                VStack(alignment: .leading, spacing: 3) {
                    if let cmd = (toolInput?["command"] as? String) ?? (toolInput?["cmd"] as? String) {
                        HStack(alignment: .top, spacing: 4) {
                            Text("$")
                                .font(.system(size: type.secondary, weight: .bold, design: .monospaced))
                                .foregroundStyle(ObsidianPaper.inkSecondary)
                            Text(cmd)
                                .font(.system(size: type.secondary, design: .monospaced))
                                .foregroundStyle(ObsidianPaper.inkPrimary)
                                .lineLimit(maxLines)
                        }
                    }
                    if let desc = toolInput?["description"] as? String, !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: type.secondary, design: .monospaced))
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                            .lineLimit(maxLines)
                    }
                }

            case "Edit":
                let diff = ApprovalDiffBuilder.buildEditDiff(
                    oldString: toolInput?["old_string"] as? String,
                    newString: toolInput?["new_string"] as? String,
                    maxRenderedLines: maxLines.map { max(4, $0 * 2) } ?? 80
                )
                VStack(alignment: .leading, spacing: 4) {
                    if filePath != nil || diff.removedCount > 0 || diff.addedCount > 0 {
                        HStack(spacing: 6) {
                            if let fp = filePath {
                                Text(fp)
                                    .font(.system(size: type.caption, design: .monospaced))
                                    .foregroundStyle(ObsidianPaper.inkSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }
                            Spacer(minLength: 4)
                            if diff.removedCount > 0 {
                                Text("-\(diff.removedCount)")
                                    .font(.system(size: type.badge, weight: .bold, design: .monospaced))
                                    .foregroundStyle(ObsidianPaper.dangerRed)
                            }
                            if diff.addedCount > 0 {
                                Text("+\(diff.addedCount)")
                                    .font(.system(size: type.badge, weight: .bold, design: .monospaced))
                                    .foregroundStyle(ObsidianPaper.statusGreen)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(diff.lines) { line in
                            diffLineRow(line)
                        }
                    }
                    if diff.hiddenLineCount > 0 {
                        Text(String(format: L10n.shared["diff_more_lines"], diff.hiddenLineCount))
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                    }
                }

            case "Write":
                let content = toolInput?["content"] as? String ?? ""
                let preview = ApprovalDiffBuilder.buildWritePreview(
                    content: content,
                    maxRenderedLines: maxLines.map { max(4, $0) } ?? 60
                )
                VStack(alignment: .leading, spacing: 4) {
                    if filePath != nil || preview.addedCount > 0 {
                        HStack(spacing: 6) {
                            if let fp = filePath {
                                Text(fp)
                                    .font(.system(size: type.caption, design: .monospaced))
                                    .foregroundStyle(ObsidianPaper.inkSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                            }
                            Spacer(minLength: 4)
                            if preview.addedCount > 0 {
                                Text("+\(preview.addedCount)")
                                    .font(.system(size: type.badge, weight: .bold, design: .monospaced))
                                    .foregroundStyle(ObsidianPaper.statusGreen)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(preview.lines) { line in
                            diffLineRow(line)
                        }
                    }
                    if preview.hiddenLineCount > 0 {
                        Text(String(format: L10n.shared["diff_more_lines"], preview.hiddenLineCount))
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                    }
                }

            case "Read":
                VStack(alignment: .leading, spacing: 2) {
                    if let fp = filePath {
                        Text(fp)
                            .font(.system(size: type.secondary, design: .monospaced))
                            .foregroundStyle(ObsidianPaper.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    if let offset = toolInput?["offset"] as? Int,
                       let limit = toolInput?["limit"] as? Int {
                        Text("\(L10n.shared["lines"]) \(offset + 1)–\(offset + limit)")
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                            .lineLimit(1)
                    }
                }

            case "Grep":
                VStack(alignment: .leading, spacing: 2) {
                    if let pattern = toolInput?["pattern"] as? String {
                        HStack(alignment: .top, spacing: 4) {
                            Text("/")
                                .font(.system(size: type.secondary, weight: .bold, design: .monospaced))
                                .foregroundStyle(ObsidianPaper.inkSecondary)
                            Text(pattern)
                                .font(.system(size: type.secondary, design: .monospaced))
                                .foregroundStyle(ObsidianPaper.inkPrimary)
                                .lineLimit(maxLines ?? 2)
                        }
                    }
                    if let path = toolInput?["path"] as? String {
                        Text(path)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

            case "Glob":
                VStack(alignment: .leading, spacing: 2) {
                    if let pattern = toolInput?["pattern"] as? String {
                        Text(pattern)
                            .font(.system(size: type.secondary, design: .monospaced))
                            .foregroundStyle(ObsidianPaper.inkPrimary)
                            .lineLimit(maxLines ?? 2)
                    }
                    if let path = toolInput?["path"] as? String {
                        Text(path)
                            .font(.system(size: type.caption, design: .monospaced))
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }

            default:
                VStack(alignment: .leading, spacing: 2) {
                    if let input = toolInput {
                        ForEach(Array(input.keys.sorted().prefix(4)), id: \.self) { key in
                            let val = input[key].map { "\($0)" } ?? ""
                            HStack(alignment: .top, spacing: 4) {
                                Text(key)
                                    .font(.system(size: type.caption, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(ObsidianPaper.precisionBlue)
                                Text(String(val.prefix(160)))
                                    .font(.system(size: type.secondary, design: .monospaced))
                                    .foregroundStyle(ObsidianPaper.inkSecondary)
                                    .lineLimit(maxLines ?? 2)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func diffLineRow(_ line: ApprovalDiffLine) -> some View {
        let marker: String = switch line.kind {
        case .removed: "−"
        case .added: "+"
        case .context: " "
        }
        let markerColor: Color = switch line.kind {
        case .removed: ObsidianPaper.dangerRed
        case .added: ObsidianPaper.statusGreen
        case .context: ObsidianPaper.inkSecondary
        }
        let rowBg: Color = switch line.kind {
        case .removed: ObsidianPaper.dangerRed.opacity(0.08)
        case .added: ObsidianPaper.statusGreen.opacity(0.08)
        case .context: .clear
        }
        HStack(alignment: .top, spacing: 5) {
            Text(marker)
                .font(.system(size: type.secondary, weight: .bold, design: .monospaced))
                .foregroundStyle(markerColor)
                .frame(width: 9, alignment: .center)
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(size: type.secondary, design: .monospaced))
                .foregroundStyle(ObsidianPaper.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(rowBg))
    }
}

/// Tooltips for the approval buttons, shared by the card and the session
/// list's inline row.
enum ApprovalHints {
    /// What "Always" commits to differs by agent: Claude-style hooks add a
    /// rule for the rest of the session, Codex gets a rule saved to disk
    /// (CodexPermissionRules) for the sessions it starts from now on — for
    /// the commands that start with the words it names or, for an MCP tool,
    /// an approval in config.toml — and the island holds it for this one,
    /// which never reads it. Where Codex saves none (a remote Codex, a
    /// request no rule can describe), "Always" lasts the session
    /// (CodexPermissionRules.alwaysSavesRule).
    static func always(scope: ApprovalAlwaysScope) -> String {
        switch scope {
        case .session: return L10n.shared["always_hint_session"]
        case .codexRules(let patterns):
            return String(format: L10n.shared["always_hint_saved"], ApprovalCopy.commandWords(anyOf: patterns))
        case .codexMCPConfig: return L10n.shared["always_hint_saved_mcp"]
        }
    }
}

/// Where "Always allow" puts its rule — what the approval card's link says.
/// Worked out once, when the request is queued (``PermissionRequest``): the
/// card's words and what the click does come from the same value.
enum ApprovalAlwaysScope: Equatable {
    /// This tool, for the rest of the session. Claude Code keeps the rule
    /// itself; for an agent that keeps none, the island does
    /// (AppState.approvePermission) — a remote Codex (its rules are on its
    /// own host), a local Codex request no rule can describe.
    case session
    /// Codex: prefix rules in ~/.codex/rules for the commands that start
    /// with one of `patterns` — the words the link names are the words saved
    /// (CodexPermissionRules.prefixPatterns). Codex reads them in the
    /// sessions it starts from now on; the island holds them for this one.
    case codexRules(patterns: [[String]])
    /// Codex MCP tool: an approval in ~/.codex/config.toml
    /// (CodexPermissionRules.persistAlwaysAllowRule), for the sessions Codex
    /// starts from now on; the island holds it for this one.
    case codexMCPConfig

    /// Where "Always" puts the rule for `event`.
    init(for event: HookEvent) {
        guard CodexPermissionRules.alwaysSavesRule(for: event) else {
            self = .session
            return
        }
        if CodexPermissionRules.mcpToolApprovalTarget(for: event) != nil {
            self = .codexMCPConfig
        } else if let patterns = CodexPermissionRules.prefixPatterns(for: event) {
            self = .codexRules(patterns: patterns)
        } else {
            self = .session
        }
    }

    /// The file the rule is saved to, as the link shows it; nil for a
    /// session rule.
    var savedPath: String? {
        switch self {
        case .session: return nil
        case .codexRules: return "~/.codex/rules"
        case .codexMCPConfig: return "~/.codex/config.toml"
        }
    }
}

/// The approval card's words: its title ("Bash wants to run a command") and
/// the scope its "Always" link spells out.
enum ApprovalCopy {
    /// What a tool does, for the title's verb.
    enum Action: Equatable {
        case command, change, read, search, web, mcp, agent, other
    }

    /// `mcp__server__tool`, split; nil for anything else.
    static func mcpParts(_ tool: String) -> (server: String, tool: String)? {
        guard tool.hasPrefix("mcp__") else { return nil }
        let rest = tool.dropFirst("mcp__".count)
        guard let separator = rest.range(of: "__") else { return nil }
        let server = String(rest[..<separator.lowerBound])
        let name = String(rest[separator.upperBound...])
        guard !server.isEmpty, !name.isEmpty else { return nil }
        return (server, name)
    }

    static func action(for tool: String) -> Action {
        if mcpParts(tool) != nil { return .mcp }
        let name = tool.lowercased().replacingOccurrences(of: "-", with: "_")
        if name == "task" || name == "agent" || name.contains("subagent") || name.contains("spawn_agent") {
            return .agent
        }
        if name.contains("webfetch") || name.contains("websearch") || name.contains("web_fetch")
            || name.contains("web_search") || name.contains("fetch_url") {
            return .web
        }
        // Before "change": Codex's write_stdin feeds a running command.
        if name == "bash" || name == "command" || name.contains("shell") || name.contains("exec_command")
            || name.contains("write_stdin") || name.contains("run_command") || name.contains("execute_command")
            || name.contains("terminal") {
            return .command
        }
        if name.contains("edit") || name.contains("write") || name.contains("apply_patch")
            || name.contains("replace") || name.contains("create_file") || name.contains("delete_file")
            || name.contains("move_file") {
            return .change
        }
        if name == "read" || name.contains("read_file") || name.contains("view_file") || name.contains("list_dir") {
            return .read
        }
        if name == "grep" || name == "glob" || name == "find" || name.contains("search") {
            return .search
        }
        return .other
    }

    /// The tool as the card names it: an MCP tool by its own name, without
    /// the `mcp__server__` prefix.
    static func displayName(_ tool: String) -> String {
        if let mcp = mcpParts(tool) { return mcp.tool }
        return ToolNameDisplay.compact(tool, maxCharacters: 32)
    }

    /// The file a change or read is about, by name.
    static func fileName(_ toolInput: [String: Any]?) -> String? {
        for key in ["file_path", "notebook_path", "path"] {
            if let path = toolInput?[key] as? String {
                let name = (path as NSString).lastPathComponent
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    static func title(tool: String, toolInput: [String: Any]?) -> String {
        let l10n = L10n.shared
        let name = displayName(tool)
        switch action(for: tool) {
        case .command:
            return String(format: l10n["approval_title_command"], name)
        case .change:
            if let file = fileName(toolInput) {
                return String(format: l10n["approval_title_change_file"], name, file)
            }
            return String(format: l10n["approval_title_change"], name)
        case .read:
            if let file = fileName(toolInput) {
                return String(format: l10n["approval_title_read_file"], name, file)
            }
            return String(format: l10n["approval_title_read"], name)
        case .search:
            return String(format: l10n["approval_title_search"], name)
        case .web:
            return String(format: l10n["approval_title_web"], name)
        case .mcp:
            let parts = mcpParts(tool) ?? (server: tool, tool: tool)
            return String(format: l10n["approval_title_mcp"], parts.server, parts.tool)
        case .agent:
            return String(format: l10n["approval_title_agent"], name)
        case .other:
            return String(format: l10n["approval_title_generic"], name)
        }
    }

    /// "Always allow Bash this session", or where Codex saves the rule — and
    /// for a command's rules, the words they cover.
    static func alwaysLink(tool: String, scope: ApprovalAlwaysScope) -> String {
        if case .codexRules(let patterns) = scope, let path = scope.savedPath {
            return String(format: L10n.shared["card_always_saved_prefix"], commandWords(anyOf: patterns), path)
        }
        if let path = scope.savedPath {
            return String(format: L10n.shared["card_always_saved"], path)
        }
        return String(format: L10n.shared["card_always_session"], displayName(tool))
    }

    /// The session list's "Always" button: the tool, or the words Codex
    /// rules cover.
    static func inlineAlwaysTitle(tool: String, scope: ApprovalAlwaysScope) -> String {
        if case .codexRules(let patterns) = scope {
            // "git add -A … or git commit -m …": the format ends the last one.
            let words = patterns.map(commandWords)
                .joined(separator: " …" + L10n.shared["always_patterns_joiner"])
            return String(format: L10n.shared["session_inline_always_prefix"], words)
        }
        return String(format: L10n.shared["session_inline_always"], ToolNameDisplay.compact(tool))
    }

    /// A rule's pattern as the card spells it: the command's words, each one a
    /// shell would split or expand quoted, and control characters made
    /// visible — so the words shown are the words saved.
    static func commandWords(_ pattern: [String]) -> String {
        pattern.map(shellWord).joined(separator: " ")
    }

    /// Several rules' patterns, as the card names them: "git add -A or git
    /// commit -m".
    static func commandWords(anyOf patterns: [[String]]) -> String {
        patterns.map(commandWords).joined(separator: L10n.shared["always_patterns_joiner"])
    }

    private static let plainShellWordCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@%+=:,./_-"
    )

    private static func shellWord(_ word: String) -> String {
        if !word.isEmpty, word.unicodeScalars.allSatisfy(plainShellWordCharacters.contains) {
            return word
        }
        let visible = word
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "'", with: #"'\''"#)
        return "'" + visible + "'"
    }
}

/// Badge text for a global shortcut on a card's button, shown only when the
/// user has turned that shortcut on in Settings (they are all off but the
/// panel toggle by default) — the shortcut existed but nothing surfaced it
/// (#12 UX).
enum CardShortcutHint {
    static func text(for action: ShortcutAction) -> String? {
        guard action.isEnabled else { return nil }
        return action.binding.displayString
    }
}

/// Text sizes on the approval and question cards. They follow Settings ›
/// Content Font Size like the session list, from the setting clamped to the
/// sizes Settings offers: a hand-edited 40 would otherwise push the buttons
/// out of the window, and a 4 would be unreadable.
struct NotchCardTypography: Equatable {
    /// The clamped Content Font Size.
    let base: CGFloat

    init(contentFontSize: Int) {
        let smallest = ContentFontSize.choices.min() ?? 10
        let largest = ContentFontSize.choices.max() ?? 16
        base = CGFloat(min(max(contentFontSize, smallest), largest))
    }

    // The 11pt preference is the standard size. Keep existing font settings,
    // with a 10pt floor for labels and shortcut hints.
    var body: CGFloat { base }
    var title: CGFloat { body + 1 }
    var secondary: CGFloat { max(10, body - 1) }
    var caption: CGFloat { max(10, base - 2) }
    var badge: CGFloat { max(10, base - 2) }
    var button: CGFloat { min(body + 1, 15) }
    var link: CGFloat { max(10, body - 0.5) }
}

enum NotchCardButtonRole {
    case primary
    case secondary
    case quiet
}

private struct NotchCardButton: View {
    let label: String
    let role: NotchCardButtonRole
    let fontSize: CGFloat
    /// Keyboard-shortcut badge (e.g. "⌘⇧A"), only when the shortcut is on.
    var hint: String? = nil
    /// Tooltip spelling out what the short label does.
    var help: String? = nil
    var isEnabled = true
    /// Share a narrow row equally instead of hugging the label.
    var expands = false
    var systemImage: String? = nil
    let action: () -> Void
    @State private var hovering = false

    private var fill: Color {
        switch role {
        case .primary: return hovering ? ObsidianPaper.inkSecondary : ObsidianPaper.inkPrimary
        case .secondary: return ObsidianPaper.inkPrimary.opacity(hovering ? 0.14 : 0.08)
        case .quiet: return hovering ? ObsidianPaper.paperHairline : .clear
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: max(10, fontSize - 2), weight: .semibold))
                }
                Text(label)
                    .font(.system(size: fontSize, weight: role == .quiet ? .medium : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(10 / fontSize)
                if let hint {
                    Text(hint)
                        .font(.system(size: max(10, fontSize - 3), weight: .medium))
                        .opacity(0.85)
                        .fixedSize()
                }
            }
            .foregroundStyle(role == .primary ? ObsidianPaper.paperPrimary : ObsidianPaper.inkPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(minHeight: role == .quiet ? 24 : 30)
            .frame(maxWidth: expands ? .infinity : nil)
            .background(fill, in: RoundedRectangle(cornerRadius: ObsidianPaper.buttonRadius, style: .continuous))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.52)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h && isEnabled } }
        .help(help ?? "")
        .accessibilityLabel(label)
        .accessibilityHint(help ?? "")
    }
}

/// "Always allow Bash this session" — the approval card's leading link. A
/// link rather than a fourth button: it is the one answer that outlives the
/// request, so it says what it commits to and doesn't sit where a hand
/// reaching for Allow lands.
private struct NotchCardTextLink: View {
    let label: String
    let fontSize: CGFloat
    var hint: String? = nil
    var help: String? = nil
    var lineLimit = 1
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(label)
                    .font(.system(size: fontSize, weight: .medium))
                    .underline()
                    .lineLimit(lineLimit)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.leading)
                if let hint {
                    Text(hint)
                        .font(.system(size: max(10, fontSize - 2), weight: .medium))
                        .opacity(0.8)
                        .fixedSize()
                }
            }
            .foregroundStyle(hovering ? ObsidianPaper.inkPrimary : ObsidianPaper.precisionBlue)
            .padding(.vertical, 4)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .help(help ?? "")
        .accessibilityLabel(label)
        .accessibilityHint(help ?? "")
    }
}

/// Status label in a paper card header.
private struct NotchCardTag: View {
    let text: String
    let color: Color
    let fontSize: CGFloat
    var tint: Color? = nil

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background((tint ?? color).opacity(0.12), in: Capsule())
    }
}

/// A card's place among the requests waiting ("1 of 3"); nil when it is the
/// only one.
enum NotchCardQueueLabel {
    static func text(position: Int, total: Int) -> String? {
        guard total > 1 else { return nil }
        return String(format: L10n.shared["card_queue_position"], position, total)
    }
}

struct BranchPill: View {
    let branch: String
    var fontSize: CGFloat

    var body: some View {
        Text(branch)
            .font(.system(size: fontSize, design: .monospaced))
            .foregroundStyle(ObsidianPaper.inkSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(minWidth: BranchLabelMetrics.minimumWidth(for: branch, fontSize: fontSize))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(ObsidianPaper.paperHairline, in: Capsule())
            .help(branch)
    }
}

/// A request always names its owning session. The context jumps to the
/// terminal, while the queue buttons only move between pending requests.
private struct NotchCardContextRow: View {
    let source: String?
    let cwd: String?
    let session: SessionSnapshot?
    let canJump: Bool
    let queuePosition: Int
    let queueTotal: Int
    let onQueuePrev: (() -> Void)?
    let onQueueNext: (() -> Void)?
    let type: NotchCardTypography
    let isApproval: Bool
    var highRisk = false
    let onJump: () -> Void
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @AppStorage(SettingsKey.showGitBranch) private var showGitBranch = SettingsDefaults.showGitBranch
    @State private var hovering = false

    static func isShown(source: String?, cwd: String?, canJump: Bool, queueTotal: Int = 1) -> Bool {
        source != nil || cwd != nil || canJump || queueTotal > 1
    }

    var body: some View {
        let accent = isApproval ? ObsidianPaper.signalOrange : ObsidianPaper.precisionBlue
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                AgentStatusGlyph(color: highRisk ? ObsidianPaper.dangerRed : accent)
                let label = SessionHeadline.contextLabel(
                    projectName: cwd.map { ($0 as NSString).lastPathComponent },
                    sessionLabel: session?.sessionLabel,
                    showProjectName: showProjectName
                ) ?? session?.sourceLabel ?? source
                if let label {
                    Text(label)
                        .font(.system(size: max(12.5, type.title), weight: .semibold))
                        .tracking(-0.1)
                        .foregroundStyle(ObsidianPaper.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(2)
                }
                if showGitBranch, let branch = session?.gitBranch, !branch.isEmpty {
                    BranchPill(branch: session?.gitIsWorktree == true ? "\(branch) ⧉" : branch,
                               fontSize: type.secondary)
                        .layoutPriority(1)
                }
                if canJump {
                    Image(systemName: "arrow.up.forward.app")
                        .font(ObsidianPaper.label)
                        .foregroundStyle(hovering ? ObsidianPaper.precisionBlue : ObsidianPaper.inkSecondary)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 4)
                NotchCardTag(
                    text: L10n.shared[isApproval ? "card_permission_tag" : "island_question"],
                    color: isApproval ? ObsidianPaper.signalInk : accent,
                    fontSize: type.badge,
                    tint: accent
                )
                .fixedSize()
            }
            .contentShape(Rectangle())
            .onTapGesture { if canJump { onJump() } }
            .onHover { hovering = $0 && canJump }
            .help(canJump ? L10n.shared["card_jump_hint"] : "")
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(canJump ? .isButton : [])
            .accessibilityAction { if canJump { onJump() } }

            if let queue = NotchCardQueueLabel.text(position: queuePosition, total: queueTotal) {
                HStack(spacing: 6) {
                    if let onQueuePrev {
                        Button(action: onQueuePrev) { Image(systemName: "chevron.left") }
                            .help(L10n.shared["card_queue_prev"])
                            .accessibilityLabel(L10n.shared["card_queue_prev"])
                    }
                    Text(queue).monospacedDigit()
                    if let onQueueNext {
                        Button(action: onQueueNext) { Image(systemName: "chevron.right") }
                            .help(L10n.shared["card_queue_next"])
                            .accessibilityLabel(L10n.shared["card_queue_next"])
                    }
                }
                .buttonStyle(.plain)
                .font(ObsidianPaper.label)
                .foregroundStyle(ObsidianPaper.inkSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(ObsidianPaper.paperInset, in: Capsule())
            }
        }
    }
}

private struct ApprovalBar: View {
    let tool: String
    let toolInput: [String: Any]?
    let queuePosition: Int
    let queueTotal: Int
    let session: SessionSnapshot?
    let sessionId: String
    let appState: AppState
    /// Where "Always" puts its rule: a session one, or a Codex rule saved
    /// for the commands its link names.
    var alwaysScope: ApprovalAlwaysScope = .session
    let onAllow: () -> Void
    let onAlwaysAllow: () -> Void
    let onDeny: () -> Void
    let onDismiss: () -> Void

    // Jump validation state for click-to-jump functionality
    @State private var failureShakeOffset: CGFloat = 0
    @State private var jumpValidationTask: Task<Void, Never>?
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapseAfterSessionJump = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize

    private var serverName: String? {
        toolInput?["server_name"] as? String
    }

    /// Same rule as QuestionBar: no local terminal (remote, unknown harness)
    /// means no jump affordance.
    private var canJumpToTerminal: Bool { session?.canJumpFromNotch ?? false }

    var body: some View {
        let type = NotchCardTypography(contentFontSize: contentFontSize)
        let risk = BashCommandRisk.assess(tool: tool, toolInput: toolInput)
        let highRisk = risk?.severity == .high
        let title = ApprovalCopy.title(tool: tool, toolInput: toolInput)
        VStack(alignment: .leading, spacing: 8) {
            if NotchCardContextRow.isShown(source: session?.source, cwd: session?.cwd,
                                           canJump: canJumpToTerminal, queueTotal: queueTotal) {
                NotchCardContextRow(
                    source: session?.source,
                    cwd: session?.cwd,
                    session: session,
                    canJump: canJumpToTerminal,
                    queuePosition: queuePosition,
                    queueTotal: queueTotal,
                    onQueuePrev: queueTotal > 1 ? { appState.cycleApprovalCard(from: sessionId, step: -1) } : nil,
                    onQueueNext: queueTotal > 1 ? { appState.cycleApprovalCard(from: sessionId, step: 1) } : nil,
                    type: type,
                    isApproval: true,
                    highRisk: highRisk,
                    onJump: handleCardClick
                )
            }

            HStack(spacing: 4) {
                if let session {
                    Text(session.sourceLabel + " ·")
                } else {
                    NotchCardTag(text: L10n.shared["card_permission_tag"], color: ObsidianPaper.signalInk,
                                 fontSize: type.badge, tint: ObsidianPaper.signalOrange)
                }
                Text(title)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(tool == title ? title : "\(title)\n\(tool)")
                if let server = serverName { Text("(\(server))").lineLimit(1) }
            }
            .font(.system(size: type.body))
            .foregroundStyle(ObsidianPaper.inkSecondary)
            .contentShape(Rectangle())
            .onTapGesture { if canJumpToTerminal { handleCardClick() } }

            if let risk {
                let badgePrefix = L10n.shared[highRisk ? "risk_badge_high" : "risk_badge_caution"]
                Label("\(badgePrefix) · \(L10n.shared[risk.reasonKey])", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: type.badge, weight: .semibold))
                    .foregroundStyle(highRisk ? ObsidianPaper.dangerRed : ObsidianPaper.signalInk)
                    .help(risk.matchedToken)
            }

            // Scroll long commands and diffs inside the preview, keeping the
            // decision buttons and the scope of the saved rule in view.
            if toolInput != nil {
                PanelFittedScrollArea(minimumHeight: Self.detailMinimumHeight(type)) {
                    ApprovalToolDetailView(tool: tool, toolInput: toolInput)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .commandPreview(highRisk: highRisk)
            }

            actionRow(type)
        }
        .padding(ObsidianPaper.spaceMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
        .padding([.horizontal, .bottom], ObsidianPaper.spaceMD)
        .offset(x: failureShakeOffset)
        .onExitCommand { onDismiss() }
        .onDisappear {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
        }
    }

    /// Three lines of command, so a scrolled detail never shrinks to a sliver.
    static func detailMinimumHeight(_ type: NotchCardTypography) -> CGFloat {
        (type.body * 1.25 * 3 + 16).rounded(.up)
    }

    // MARK: - Actions

    private func actionRow(_ type: NotchCardTypography) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                NotchCardTextLink(
                    label: ApprovalCopy.alwaysLink(tool: tool, scope: alwaysScope),
                    fontSize: type.link,
                    hint: CardShortcutHint.text(for: .approveAlways),
                    help: ApprovalHints.always(scope: alwaysScope),
                    lineLimit: 2,
                    action: onAlwaysAllow
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                NotchCardButton(label: L10n.shared["card_hide"], role: .quiet, fontSize: type.button,
                                help: L10n.shared["dismiss_card_hint"], action: onDismiss)
            }
            HStack(spacing: 7) {
                NotchCardButton(label: L10n.shared["card_deny"], role: .secondary, fontSize: type.button,
                                hint: CardShortcutHint.text(for: .deny), expands: true, action: onDeny)
                NotchCardButton(label: L10n.shared["card_allow_once"], role: .primary, fontSize: type.button,
                                hint: CardShortcutHint.text(for: .approve), expands: true, action: onAllow)
            }
        }
    }

    // MARK: - Click-to-jump handling

    /// Handle click on the approval card to jump to the owning terminal.
    /// Behaviour lives in `startNotchCardJump`, shared with QuestionBar:
    /// - nil session: play error sound + shake animation
    /// - remote session: skip (no terminal to jump to)
    /// - valid local session: activate terminal + optionally auto-collapse
    private func handleCardClick() {
        jumpValidationTask?.cancel()
        jumpValidationTask = startNotchCardJump(
            kind: .approval,
            session: session,
            sessionId: sessionId,
            appState: appState,
            autoCollapseAfterJump: autoCollapseAfterSessionJump,
            shakeOffset: $failureShakeOffset
        )
    }
}

// MARK: - Question Bar (below notch, auto-expanded)

func makeQuestionBarFreeTextAnswer(
    question: String,
    text: String
) -> AskUserQuestionAnswer? {
    guard !text.isEmpty else { return nil }
    return AskUserQuestionAnswer(
        question: question,
        answer: text,
        selectedOptions: [],
        customInput: text
    )
}

/// Answer state of one question card: which question of the wizard is up,
/// the answers given so far, and the in-progress selection or text.
///
/// It belongs to one `QuestionRequest`. SwiftUI keeps a view's `@State` for
/// as long as the view keeps its identity, and the card slot keeps its
/// identity when one request replaces another in place — answering session
/// A's card promotes session B's straight into the same `QuestionBar`. The
/// answers collected for A then led B's submission, and since answers are
/// mapped onto questions by position, B's question was sent A's answer.
/// Recording against a different request therefore starts over. (#333)
struct QuestionWizardState: Equatable {
    private(set) var requestId: UUID?
    private(set) var currentQuestionIndex = 0
    private(set) var collectedAnswers: [AskUserQuestionAnswer] = []
    var selectedIndex: Int?
    var selectedIndices: Set<Int> = []
    var showOtherInput = false
    var otherText = ""
    var textInput = ""

    init(requestId: UUID? = nil) {
        self.requestId = requestId
    }

    /// Drop everything collected for any other request.
    mutating func bind(to requestId: UUID?) {
        guard self.requestId != requestId else { return }
        self = QuestionWizardState(requestId: requestId)
    }

    /// Record the answer to the current question of the request `requestId`,
    /// which asks `questionCount` questions. Returns the submission — one
    /// answer per question, all given on that request — once the last one is
    /// answered, and nil while more remain.
    ///
    /// The final answer is not kept: if the submission is refused, answering
    /// again must not append a second copy.
    mutating func record(
        _ answer: AskUserQuestionAnswer,
        for requestId: UUID?,
        questionCount: Int
    ) -> [AskUserQuestionAnswer]? {
        bind(to: requestId)
        guard currentQuestionIndex + 1 < questionCount else {
            return collectedAnswers + [answer]
        }
        collectedAnswers.append(answer)
        currentQuestionIndex += 1
        resetInput()
        return nil
    }

    mutating func goBack() {
        guard currentQuestionIndex > 0, !collectedAnswers.isEmpty else { return }
        collectedAnswers.removeLast()
        currentQuestionIndex -= 1
        resetInput()
    }

    mutating func resetInput() {
        selectedIndex = nil
        selectedIndices = []
        showOtherInput = false
        otherText = ""
        textInput = ""
    }

    // What the card's primary button would send. While it would send
    // nothing, the button shows as unavailable instead of doing nothing.

    /// Submit on a question answered by typing.
    var canSubmitText: Bool { !textInput.isEmpty }
    /// Submit under "Other" on a single-choice question.
    var canSubmitOther: Bool { !otherText.isEmpty }
    /// Confirm on a multiple-choice question: something ticked, or an
    /// "Other" answer typed.
    var canConfirmMultiSelect: Bool {
        !selectedIndices.isEmpty || (showOtherInput && !otherText.isEmpty)
    }
}

enum QuestionTextMetrics {
    /// Lines the question itself may take. At three, a question that sets out
    /// its options first lost the actual ask ("Which approach should I
    /// take?") to the ellipsis. The options scroll now, so the question gets
    /// the room; the tooltip has anything past this.
    static let lineLimit = 8
}

/// When a notch card may pull keyboard focus into its own text field (#297).
enum NotchCardFocusPolicy {
    /// The island is a non-activating overlay: a question card usually appears
    /// while the user is typing in their editor, or opens under a mouse that is
    /// only passing over to read it. Focusing the answer field then took the
    /// keystrokes meant for the editor. Only do it when the user is already
    /// working in the panel (it is key because they clicked into it); otherwise
    /// the field takes focus when clicked, like any text field.
    static func shouldFocusQuestionFieldOnAppear(panelIsKeyWindow: Bool) -> Bool {
        panelIsKeyWindow
    }
}

private struct QuestionBar: View {
    let question: String
    let options: [String]?
    let descriptions: [String]?
    /// All AskUserQuestion items (1-4). Empty for legacy Notification questions.
    let allQuestions: [AskUserQuestionItem]
    /// The `QuestionRequest` this card answers; nil for the debug preview.
    let requestId: UUID?
    let sessionSource: String?
    let sessionContext: String?
    /// Owning session, so the card can focus its terminal on click the same way
    /// ApprovalBar does. Optional: the session may be gone while the card is
    /// still on screen.
    let session: SessionSnapshot?
    let sessionId: String
    let appState: AppState
    let queuePosition: Int
    let queueTotal: Int
    let onAnswer: (String) -> Void
    let onAnswerMulti: ([AskUserQuestionAnswer]) -> Void
    let onSkip: () -> Void
    /// Close the card without answering; the request keeps waiting.
    let onDismiss: () -> Void

    @FocusState private var isFocused: Bool
    @FocusState private var optionsFocused: Bool

    // Click-to-jump state, mirroring ApprovalBar
    @State private var failureShakeOffset: CGFloat = 0
    @State private var jumpValidationTask: Task<Void, Never>?
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapseAfterSessionJump = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize

    // Multi-question wizard state, bound to `requestId` (#333)
    @State private var wizard = QuestionWizardState()
    @FocusState private var otherFocused: Bool

    private let accent = ObsidianPaper.precisionBlue
    /// The options never shrink below about two rows.
    static let optionsMinimumHeight: CGFloat = 72

    private var type: NotchCardTypography { NotchCardTypography(contentFontSize: contentFontSize) }

    private var currentItem: AskUserQuestionItem? {
        guard !allQuestions.isEmpty, wizard.currentQuestionIndex < allQuestions.count else { return nil }
        return allQuestions[wizard.currentQuestionIndex]
    }

    private var hasOptions: Bool {
        let visibleOptions = currentItem.map { $0.payload.options } ?? options
        return visibleOptions?.isEmpty == false
    }

    /// Remote sessions run on another machine — there is no local terminal to
    /// focus, so the affordance stays hidden rather than dead. Same for a
    /// harness-hosted session (T3 Code) whose harness URL is unknown (#321).
    private var canJumpToTerminal: Bool {
        guard let session else { return false }
        return session.canJumpFromNotch
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Session context — doubles as the click-to-jump target
            if NotchCardContextRow.isShown(source: sessionSource, cwd: sessionContext,
                                           canJump: canJumpToTerminal, queueTotal: queueTotal) {
                sessionContextRow
            }

            if let item = currentItem {
                multiQuestionContent(item)
            } else {
                legacyQuestionContent
            }
        }
        .padding(ObsidianPaper.spaceMD)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
        .padding([.horizontal, .bottom], ObsidianPaper.spaceMD)
        .offset(x: failureShakeOffset)
        .focusable(hasOptions)
        .focused($optionsFocused)
        .onExitCommand { onDismiss() }
        .onKeyPress(characters: .decimalDigits, phases: .down) { press in
            guard !isFocused, !otherFocused, press.modifiers.isEmpty,
                  let digit = Int(press.characters),
                  (1...9).contains(digit) else { return .ignored }
            let idx = digit - 1
            if let item = currentItem, !item.multiSelect,
               let opts = item.payload.options, opts.indices.contains(idx) {
                wizard.selectedIndex = idx
                wizard.showOtherInput = false
                advanceWithAnswer(opts[idx], selectedOptions: [opts[idx]])
                return .handled
            }
            if currentItem == nil, let opts = options, opts.indices.contains(idx) {
                wizard.selectedIndex = idx
                onAnswer(opts[idx])
                return .handled
            }
            return .ignored
        }
        .onAppear {
            let panelIsKey = (NSApp.delegate as? AppDelegate)?.panelController?.isPanelKeyWindow ?? false
            if NotchCardFocusPolicy.shouldFocusQuestionFieldOnAppear(panelIsKeyWindow: panelIsKey) {
                if hasOptions {
                    optionsFocused = true
                } else {
                    isFocused = true
                }
            }
        }
        .onChange(of: requestId, initial: true) { _, newId in
            // The caller keys this view by request, so a new request normally
            // gets a fresh view; this keeps the wizard honest if it does not.
            // A view rebuilt under the same request — the island moving to
            // another display, the displays changing — takes up what the user
            // had typed and picked there.
            if let newId, let draft = appState.questionDraft(for: newId) {
                wizard = draft
            } else {
                wizard.bind(to: newId)
            }
        }
        .onChange(of: wizard) { _, draft in
            appState.saveQuestionDraft(draft)
        }
        .onDisappear {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
        }
    }

    private var sessionContextRow: some View {
        NotchCardContextRow(
            source: sessionSource,
            cwd: sessionContext,
            session: session,
            canJump: canJumpToTerminal,
            queuePosition: queuePosition,
            queueTotal: queueTotal,
            onQueuePrev: queueTotal > 1 ? { appState.cycleQuestionCard(from: sessionId, step: -1) } : nil,
            onQueueNext: queueTotal > 1 ? { appState.cycleQuestionCard(from: sessionId, step: 1) } : nil,
            type: type,
            isApproval: false,
            onJump: handleCardClick
        )
    }

    // MARK: - Click-to-jump handling

    /// Focus the terminal that asked the question. Same contract as
    /// ApprovalBar.handleCardClick(): the question stays queued, so collapsing
    /// after a successful jump never discards it — unlike Skip, which denies.
    private func handleCardClick() {
        jumpValidationTask?.cancel()
        jumpValidationTask = startNotchCardJump(
            kind: .question,
            session: session,
            sessionId: sessionId,
            appState: appState,
            autoCollapseAfterJump: autoCollapseAfterSessionJump,
            shakeOffset: $failureShakeOffset
        )
    }

    // MARK: - Shared pieces

    /// "?" + optional header chip + the whole question (up to
    /// QuestionTextMetrics.lineLimit lines; the tooltip has the rest).
    private func questionHeader(_ text: String, header: String?, progress: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("?")
                .font(.system(size: type.title, weight: .bold))
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            if let header, !header.isEmpty {
                NotchCardTag(text: header, color: accent, fontSize: type.badge)
            }
            Text(text)
                .font(.system(size: type.title, weight: .medium))
                .foregroundStyle(ObsidianPaper.inkPrimary)
                .lineLimit(QuestionTextMetrics.lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .help(text)
            Spacer(minLength: 0)
            if let progress {
                Text(progress)
                    .font(.system(size: type.badge, weight: .semibold))
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                    .fixedSize()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(ObsidianPaper.paperHairline, in: Capsule())
            }
        }
    }

    private func answerField(_ text: Binding<String>, focus: FocusState<Bool>.Binding, onSubmit: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(">")
                    .font(.system(size: type.secondary, weight: .bold, design: .monospaced))
                    .foregroundStyle(ObsidianPaper.precisionBlue)
                    .accessibilityHidden(true)
                TextField(L10n.shared["type_answer"], text: text)
                    .textFieldStyle(.plain)
                    .font(.system(size: type.link))
                    .foregroundStyle(ObsidianPaper.inkPrimary)
                    .focused(focus)
                    .onSubmit(onSubmit)
                NativeDictationButton {
                    NSApp.activate(ignoringOtherApps: true)
                    focus.wrappedValue = true
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .paperInset()
            .environment(\.colorScheme, .light)

            QuestionQuickReplyStrip { phrase in
                let existing = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if existing.isEmpty {
                    text.wrappedValue = phrase
                } else {
                    text.wrappedValue = existing + " " + phrase
                }
                focus.wrappedValue = true
            }
        }
    }

    /// The card's one filled button, when the question needs one: a tap on
    /// a single-choice option already answers it.
    private struct PrimaryAction {
        let label: String
        let isEnabled: Bool
        let action: () -> Void
    }

    /// Back (later wizard steps) leading; Hide, Skip and the primary trailing
    /// — the approval card's order, Skip standing where Deny does.
    private func actionRow(showsBack: Bool, primary: PrimaryAction?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                if showsBack { backButton(expands: false) }
                Spacer(minLength: 12)
                trailingButtons(primary: primary, expands: false)
            }
            HStack(spacing: 6) {
                if showsBack { backButton(expands: false) }
                trailingButtons(primary: primary, expands: true)
            }
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
        }
    }

    private func backButton(expands: Bool) -> some View {
        NotchCardButton(label: L10n.shared["card_back"], role: .quiet, fontSize: type.button,
                        expands: expands, systemImage: "chevron.left", action: goBack)
    }

    @ViewBuilder
    private func trailingButtons(primary: PrimaryAction?, expands: Bool) -> some View {
        NotchCardButton(label: L10n.shared["card_hide"], role: .quiet, fontSize: type.button,
                        help: L10n.shared["dismiss_card_hint"], action: onDismiss)
        NotchCardButton(label: L10n.shared["card_skip"], role: .secondary, fontSize: type.button,
                        hint: CardShortcutHint.text(for: .skipQuestion),
                        help: L10n.shared["skip_question_hint"], expands: expands, action: onSkip)
        if let primary {
            NotchCardButton(label: primary.label, role: .primary, fontSize: type.button,
                            isEnabled: primary.isEnabled, expands: expands, action: primary.action)
        }
    }

    // MARK: - Multi-question content (AskUserQuestion)

    @ViewBuilder
    private func multiQuestionContent(_ item: AskUserQuestionItem) -> some View {
        // Header with the wizard's progress. Top-aligned: the question may wrap.
        questionHeader(
            item.payload.question,
            header: item.payload.header,
            progress: allQuestions.count > 1 ? "\(wizard.currentQuestionIndex + 1)/\(allQuestions.count)" : nil
        )

        // Options — scroll past what the window holds, so a long list never
        // pushes "Other" and the buttons out of reach.
        if let opts = item.payload.options, !opts.isEmpty {
            PanelFittedScrollArea(minimumHeight: Self.optionsMinimumHeight) {
                VStack(spacing: 4) {
                    ForEach(Array(opts.enumerated()), id: \.offset) { idx, option in
                        let desc = item.payload.descriptions?.indices.contains(idx) == true ? item.payload.descriptions?[idx] : nil
                        if item.multiSelect {
                            MultiSelectRow(index: idx + 1, label: option, description: desc,
                                           isChecked: wizard.selectedIndices.contains(idx), accent: accent, type: type) {
                                if wizard.selectedIndices.contains(idx) {
                                    wizard.selectedIndices.remove(idx)
                                } else {
                                    wizard.selectedIndices.insert(idx)
                                }
                            }
                        } else {
                            OptionRow(index: idx + 1, label: option, description: desc,
                                      isSelected: wizard.selectedIndex == idx, accent: accent, type: type) {
                                wizard.selectedIndex = idx
                                wizard.showOtherInput = false
                                advanceWithAnswer(option, selectedOptions: [option])
                            }
                        }
                    }

                    // "Other" option
                    otherOptionRow(isMultiSelect: item.multiSelect)

                    // "Other" text input, indented under its row
                    if wizard.showOtherInput {
                        answerField($wizard.otherText, focus: $otherFocused) {
                            if !item.multiSelect && wizard.canSubmitOther {
                                advanceWithAnswer(wizard.otherText, customInput: wizard.otherText)
                            }
                        }
                        .padding(.horizontal, 14)
                        .onAppear { otherFocused = true }
                    }
                }
            }
        } else {
            // No options — text input only
            answerField($wizard.textInput, focus: $isFocused, onSubmit: submitFreeText)
        }

        actionRow(showsBack: wizard.currentQuestionIndex > 0, primary: primaryAction(for: item))
    }

    private func primaryAction(for item: AskUserQuestionItem) -> PrimaryAction? {
        if item.payload.options?.isEmpty != false {
            return PrimaryAction(label: L10n.shared["card_submit"], isEnabled: wizard.canSubmitText, action: submitFreeText)
        }
        if item.multiSelect {
            return PrimaryAction(label: L10n.shared["card_confirm"], isEnabled: wizard.canConfirmMultiSelect,
                                 action: confirmMultiSelect)
        }
        if wizard.showOtherInput {
            return PrimaryAction(label: L10n.shared["card_submit"], isEnabled: wizard.canSubmitOther) {
                if wizard.canSubmitOther { advanceWithAnswer(wizard.otherText, customInput: wizard.otherText) }
            }
        }
        return nil
    }

    // MARK: - "Other" option row

    @ViewBuilder
    private func otherOptionRow(isMultiSelect: Bool) -> some View {
        if isMultiSelect {
            MultiSelectRow(index: -1, label: L10n.shared["other"], description: nil,
                           isChecked: wizard.showOtherInput, accent: accent, type: type) {
                wizard.showOtherInput.toggle()
                if !wizard.showOtherInput { wizard.otherText = "" }
            }
        } else {
            OptionRow(index: -1, label: L10n.shared["other"], description: nil,
                      isSelected: wizard.showOtherInput, accent: accent, type: type) {
                wizard.showOtherInput = true
                wizard.selectedIndex = nil
            }
        }
    }

    // MARK: - Navigation

    private func submitFreeText() {
        guard let item = currentItem,
              let answer = makeQuestionBarFreeTextAnswer(
                  question: item.payload.question,
                  text: wizard.textInput
              ) else { return }
        advance(with: answer)
    }

    private func advanceWithAnswer(
        _ answer: String,
        selectedOptions: [String] = [],
        customInput: String? = nil
    ) {
        guard let item = currentItem else { return }
        advance(with: AskUserQuestionAnswer(
            question: item.payload.question,
            answer: answer,
            selectedOptions: selectedOptions,
            customInput: customInput
        ))
    }

    private func advance(with answer: AskUserQuestionAnswer) {
        var next = wizard
        if let submission = next.record(answer, for: requestId, questionCount: allQuestions.count) {
            wizard = next
            onAnswerMulti(submission)
        } else {
            withAnimation(NotchAnimation.micro) {
                wizard = next
            }
        }
    }

    private func confirmMultiSelect() {
        guard let item = currentItem, let opts = item.payload.options else { return }
        let selectedOptions = wizard.selectedIndices.sorted().compactMap { idx in
            opts.indices.contains(idx) ? opts[idx] : nil
        }
        let customInput = wizard.showOtherInput && !wizard.otherText.isEmpty ? wizard.otherText : nil
        let parts = selectedOptions + (customInput.map { [$0] } ?? [])
        guard !parts.isEmpty else { return }
        advanceWithAnswer(
            parts.joined(separator: ", "),
            selectedOptions: selectedOptions,
            customInput: customInput
        )
    }

    private func goBack() {
        withAnimation(NotchAnimation.micro) {
            wizard.goBack()
        }
    }

    // MARK: - Legacy single-question content (Notification-based)

    @ViewBuilder
    private var legacyQuestionContent: some View {
        questionHeader(question, header: nil, progress: nil)

        if let options = options, !options.isEmpty {
            PanelFittedScrollArea(minimumHeight: Self.optionsMinimumHeight) {
                VStack(spacing: 4) {
                    ForEach(Array(options.enumerated()), id: \.offset) { idx, option in
                        let desc = descriptions?.indices.contains(idx) == true ? descriptions?[idx] : nil
                        OptionRow(index: idx + 1, label: option, description: desc,
                                  isSelected: wizard.selectedIndex == idx, accent: accent, type: type) {
                            wizard.selectedIndex = idx
                            onAnswer(option)
                        }
                    }
                }
            }
            actionRow(showsBack: false, primary: nil)
        } else {
            answerField($wizard.textInput, focus: $isFocused) {
                if wizard.canSubmitText { onAnswer(wizard.textInput) }
            }
            actionRow(showsBack: false, primary: PrimaryAction(
                label: L10n.shared["card_submit"], isEnabled: wizard.canSubmitText
            ) {
                if wizard.canSubmitText { onAnswer(wizard.textInput) }
            })
        }
    }
}

// MARK: - Multi-Select Row (checkbox style)

private struct MultiSelectRow: View {
    let index: Int
    let label: String
    let description: String?
    let isChecked: Bool
    let accent: Color
    let type: NotchCardTypography
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: type.body))
                    .foregroundStyle(isChecked ? accent : ObsidianPaper.inkSecondary)
                    .frame(width: type.body + 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: type.body, weight: hovering || isChecked ? .semibold : .regular))
                        .foregroundStyle(ObsidianPaper.inkPrimary)
                    if let description, !description.isEmpty {
                        Text(description)
                            .font(.system(size: type.caption))
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .questionOption(selected: isChecked, hovering: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .accessibilityAddTraits(isChecked ? .isSelected : [])
    }
}

// MARK: - Option Row

private struct OptionRow: View {
    let index: Int
    let label: String
    let description: String?
    let isSelected: Bool
    let accent: Color
    let type: NotchCardTypography
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Selector arrow
                Text(hovering ? "▸" : " ")
                    .font(.system(size: type.caption, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 10)
                    .accessibilityHidden(true)
                // Number (or ellipsis for "Other"), in a fixed column so the
                // labels line up whatever the digit ("1." is narrower than
                // "2.", "10." wider still).
                Text(index > 0 ? "\(index)." : "…")
                    .font(.system(size: type.secondary, weight: .semibold))
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                    .frame(minWidth: (type.secondary * 1.8).rounded(), alignment: .trailing)
                // Label + Description
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.system(size: type.body, weight: hovering ? .semibold : .regular))
                        .foregroundStyle(ObsidianPaper.inkPrimary)
                    if let description, !description.isEmpty {
                        Text(description)
                            .font(.system(size: type.caption))
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .questionOption(selected: isSelected, hovering: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Session List

/// When the expanded session list scrolls, and how tall it may get.
enum SessionListMetrics {
    /// The window budgets this much per visible session
    /// (PanelHeightMetrics.desiredHeight).
    static let heightPerSession: CGFloat = 90

    /// Breathing room kept below the expanded island inside its window so the
    /// bottom border never kisses or clips against the window edge.
    static let windowBottomMargin: CGFloat = 8

    static func scrollHeight(maxVisibleSessions: Int) -> CGFloat {
        CGFloat(maxVisibleSessions) * heightPerSession
    }

    /// Maximum height available to the session list (banners + cards + footer)
    /// inside a window of `windowHeight`, without forcing the view to expand.
    static func availableHeight(
        windowHeight: CGFloat,
        notchHeight: CGFloat,
        isFloatingPill: Bool
    ) -> CGFloat {
        guard windowHeight > 0 else { return 0 }
        let topChrome = (isFloatingPill ? 5 : 0) + notchHeight + 0.5
        return max(0, windowHeight - topChrome - windowBottomMargin)
    }

    /// Scroll once there are more sessions than the setting shows — or fewer,
    /// but taller than the room budgeted for them: cards with a task list, an
    /// approval row or a recap run well past 90pt each, and four of them used
    /// to push the list and its footer off the bottom of the window with no
    /// way to reach them.
    ///
    /// Compact rows go by height alone: the window is still sized for
    /// `maxVisibleSessions` cards, and one-line rows fill that room — eight
    /// fit where five cards did — before the list scrolls.
    static func needsScroll(
        isCompletionCard: Bool,
        sessionCount: Int,
        contentHeight: CGFloat,
        maxVisibleSessions: Int,
        density: SessionListDensity = .comfortable,
        availableHeight: CGFloat = 0,
        footerHeight: CGFloat = 0,
        reservedHeight: CGFloat = 0
    ) -> Bool {
        guard !isCompletionCard else { return false }
        let configuredHeight = scrollHeight(maxVisibleSessions: maxVisibleSessions) - reservedHeight
        let windowHeight = availableHeight > 0
            ? min(configuredHeight, max(0, availableHeight - footerHeight - reservedHeight))
            : configuredHeight
        let tooTall = contentHeight > windowHeight + 0.5
        switch density {
        case .comfortable: return sessionCount > maxVisibleSessions || tooTall
        case .compact: return tooTall
        }
    }
}

private struct SessionListView: View {
    var appState: AppState
    /// When set, only show this session (auto-expand on completion)
    var onlySessionId: String? = nil
    /// Height the panel shows above the list inside the window's budget (the
    /// remove-idle banner): the list scrolls that much sooner, so its footer
    /// and the panel's bottom stay in the window.
    var reservedHeight: CGFloat = 0
    @AppStorage(SettingsKey.sessionGroupingMode) private var groupingMode = SettingsDefaults.sessionGroupingMode
    @AppStorage(SettingsKey.maxVisibleSessions) private var maxVisibleSessions = SettingsDefaults.maxVisibleSessions
    @AppStorage(SettingsKey.showClaudeQuota) private var showClaudeQuota = SettingsDefaults.showClaudeQuota
    @AppStorage(SettingsKey.sessionListDensity) private var densityRaw = SettingsDefaults.sessionListDensity
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Natural height of the session cards, scrolling or not.
    @State private var contentHeight: CGFloat = 0
    /// The footer stays below the scrolling cards, so its measured height is
    /// part of the room the list can use.
    @State private var footerHeight: CGFloat = 0
    /// Keep open drawers and their tabs when the cards move into or out of the scroll view.
    @State private var historyTabs: [String: SessionHistoryDrawerView.Tab] = [:]
    /// The order on screen is held while the pointer is over the list.
    @State private var orderFreeze = SessionOrderFreeze()
    @State private var thawTask: Task<Void, Never>?
    /// Height available to this list and its footer inside the fixed panel
    /// window. Zero keeps standalone callers on the configured budget.
    var availableHeight: CGFloat = 0
    var activeOnly = false
    var providers: [UnifiedQuotaProvider] = []
    var onUsage: () -> Void = {}

    private var density: SessionListDensity {
        // The completion card is one full card whatever the setting.
        onlySessionId == nil ? SessionListDensity(storedValue: densityRaw) : .comfortable
    }

    /// Needs-you first, then working, then the rest by recent activity —
    /// held in place while the pointer is over the list.
    private var orderedSessionIds: [String] {
        let ordered = orderFreeze.apply(appState.sessionListOrder())
        guard activeOnly else { return ordered }
        return ordered.filter { id in
            guard let session = appState.sessions[id] else { return false }
            return session.status != .idle || !session.kiroPendingApprovals.isEmpty
        }
    }

    private var groupedSessions: [(header: String, source: String?, ids: [String])] {
        if let only = onlySessionId {
            // A card whose session is gone shows nothing (the AiWork
            // watchers drop sessions without moving the surface). Falling
            // through would render every session as a completion card, and
            // their replies size against each other without settling (#357).
            return appState.sessions[only] != nil ? [("", nil, [only])] : []
        }

        let sorted = orderedSessionIds

        switch groupingMode {
        case "status":
            // What waits on you heads the list here too (SessionListGrouping);
            // while the order is held, so is each card's section.
            let freeze = orderFreeze
            let sessions = appState.sessions
            return SessionListGrouping.byStatus(sorted) { id in
                freeze.status(of: id, live: sessions[id]?.status)
            }.map { group in
                ("\(L10n.shared[group.labelKey]) (\(group.ids.count))", nil, group.ids)
            }

        case "cli":
            let cliOrder = SessionListGrouping.cliSections
            var result: [(String, String?, [String])] = []
            var seen = Set<String>()
            for cli in cliOrder {
                let ids = sorted.filter { id in
                    guard let source = appState.sessions[id]?.source else { return false }
                    if source == cli.source { return true }
                    // Bundle promoted -cli variants with their IDE group (#248).
                    if cli.source == "cursor", source == "cursor-cli" { return true }
                    if cli.source == "qoder", source == "qoder-cli" { return true }
                    return false
                }
                ids.forEach { seen.insert($0) }
                if !ids.isEmpty {
                    result.append(("\(cli.name) (\(ids.count))", cli.source, ids))
                }
            }
            let remaining = sorted.filter { !seen.contains($0) }
            if !remaining.isEmpty {
                result.append(("\(L10n.shared["other"]) (\(remaining.count))", nil, remaining))
            }
            return result

        default: // "all"
            return [("", nil, sorted)]
        }
    }

    var body: some View {
        // Compute once per render — groupedSessions, totalCount, needsScroll
        let groups = groupedSessions
        let totalSessionCount = groups.reduce(0) { $0 + $1.ids.count }
        let density = self.density
        let needsScroll = SessionListMetrics.needsScroll(
            isCompletionCard: onlySessionId != nil,
            sessionCount: totalSessionCount,
            contentHeight: contentHeight,
            maxVisibleSessions: maxVisibleSessions,
            density: density,
            availableHeight: availableHeight,
            footerHeight: footerHeight,
            reservedHeight: reservedHeight
        )
        let configuredScrollHeight = SessionListMetrics.scrollHeight(maxVisibleSessions: maxVisibleSessions) - reservedHeight
        let scrollHeight = availableHeight > 0
            ? min(configuredScrollHeight, max(0, availableHeight - footerHeight - reservedHeight))
            : configuredScrollHeight
        // Compact rows share their column widths so the status words line up.
        let fontSize = max(10, contentFontSize == 11 ? 11.5 : CGFloat(contentFontSize))
        let compactColumns: (project: CGFloat, status: CGFloat) = density == .compact
            ? (
                CompactSessionRowMetrics.projectColumnWidth(
                    names: groups.flatMap(\.ids).compactMap {
                        appState.sessions[$0]?.headline(showProjectName: showProjectName).text
                    },
                    fontSize: fontSize,
                    cap: CompactSessionRowMetrics.projectColumnCap(fontSize: fontSize)
                ),
                CompactSessionRowMetrics.statusColumnWidth(fontSize: CompactSessionRowMetrics.statusFontSize(fontSize))
            )
            : (0, 0)
        // While the remove-idle banner asks, the cards it would take are marked.
        let markedForRemoval = onlySessionId == nil
            ? appState.pendingIdleSessionRemoval?.sessionIDs ?? []
            : []
        let content = VStack(spacing: ObsidianPaper.spaceSM) {
            if totalSessionCount == 0 && onlySessionId == nil {
                Text(L10n.shared[activeOnly ? "island_empty_active" : "island_empty_tasks"])
                    .font(ObsidianPaper.body)
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ObsidianPaper.spaceMD)
                    .paperCard(ObsidianPaper.paperSecondary)
                    .padding(.horizontal, ObsidianPaper.spaceMD)
            }
            ForEach(groups, id: \.header) { group in
                if !group.header.isEmpty {
                    HStack(spacing: 6) {
                        if let src = group.source {
                            ProviderMark(source: src, size: 14, color: ObsidianPaper.shellTextMuted)
                        }
                        Text(group.header)
                            .font(ObsidianPaper.label)
                            .foregroundStyle(ObsidianPaper.shellTextMuted)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                }

                ForEach(group.ids, id: \.self) { sessionId in
                    if let session = appState.sessions[sessionId] {
                        let marked = markedForRemoval.contains(sessionId)
                        SessionCard(
                            appState: appState,
                            sessionId: sessionId,
                            session: session,
                            historyTab: Binding(
                                get: { historyTabs[sessionId] },
                                set: { historyTabs[sessionId] = $0 }
                            ),
                            isCompletion: onlySessionId != nil,
                            density: density,
                            compactProjectWidth: compactColumns.project,
                            compactStatusWidth: compactColumns.status,
                            markedForRemoval: marked
                        )
                        .opacity(marked ? 0.6 : 1)
                        .accessibilityHint(marked ? Text(L10n.shared["remove_idle_sessions_marked"]) : Text(""))
                    }
                }
            }

        }
        .padding(.top, 4)
        .padding(.bottom, ObsidianPaper.spaceMD)
        // The same in both branches: inside the scroll view the content still
        // lays out at its natural height, so switching never flips it back.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        // Cards needing you sort to the top — but not while the pointer is on
        // the list, where a card moving would put another under the cursor
        // just as it clicks. The list re-sorts once the pointer leaves. The
        // whole area counts (gaps between cards included), and a brief exit
        // past the edge doesn't release the hold.
        .contentShape(Rectangle())
        .onHover { inside in
            guard onlySessionId == nil else { return }
            thawTask?.cancel()
            thawTask = nil
            if inside {
                orderFreeze.freeze(
                    appState.sessionListOrder(),
                    statuses: appState.sessions.mapValues(\.status)
                )
            } else {
                thawTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: SessionOrderFreeze.releaseDelay)
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : NotchAnimation.micro) { orderFreeze.thaw() }
                }
            }
        }

        VStack(spacing: 0) {
            if needsScroll {
                ThinScrollView(maxHeight: scrollHeight) {
                    content
                }
                .mask(
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(
                            colors: [.black, .black.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 16)
                    }
                )
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 0, bottomLeadingRadius: 20,
                        bottomTrailingRadius: 20, topTrailingRadius: 0,
                        style: .continuous
                    )
                )
            } else {
                content
            }

            // Full session list only — the completion card stays focused on
            // the finished session.
            if onlySessionId == nil {
                SessionListFooter(
                    providers: providers,
                    claudeError: showClaudeQuota ? appState.claudeQuota.lastError : nil,
                    onUsage: onUsage
                )
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
            }
        }
        .onChange(of: Set(appState.sessions.keys)) { _, sessionIDs in
            historyTabs = historyTabs.filter { sessionIDs.contains($0.key) }
        }
    }
}

// MARK: - Plan limits (Anthropic subscription windows)

enum QuotaStyle {
    /// "32 pts ahead of pace (≈1h36m) · runs out in 47m at this rate".
    static func paceSentence(_ pace: ClaudeQuotaLimit.Pace, l10n: L10n) -> String {
        let points = "\(abs(Int(pace.points.rounded())))"
        let span = ClaudeQuotaFormat.duration(pace.duration)
        var parts: [String]
        switch pace.tone {
        case .ahead: parts = [String(format: l10n["quota_pace_ahead"], points, span)]
        case .behind: parts = [String(format: l10n["quota_pace_behind"], points, span)]
        case .neutral: parts = [l10n["quota_pace_even"]]
        }
        if let exhaustsIn = pace.exhaustsIn {
            parts.append(String(format: l10n["quota_pace_exhausts"], ClaudeQuotaFormat.duration(exhaustsIn)))
        } else {
            parts.append(String(format: l10n["quota_pace_projected"], ClaudeQuotaFormat.percent(pace.projectedPercent)))
        }
        return parts.joined(separator: " · ")
    }

    static func label(_ limit: ClaudeQuotaLimit, l10n: L10n) -> String {
        switch limit.kind {
        case .session: return "5h"
        case .weeklyAll: return l10n["quota_week"]
        case .weeklyScoped: return limit.scopeLabel ?? l10n["quota_week"]
        }
    }

}

enum QuotaChip {
    /// Longest window label the chip shows. A model-scoped window is named by
    /// the server, and a long display name would push the bar past the panel
    /// window; the tooltip still shows it in full.
    static let maxLabelLength = 8

    static func label(for limit: ClaudeQuotaLimit, l10n: L10n) -> String {
        let full = QuotaStyle.label(limit, l10n: l10n)
        guard full.count > maxLabelLength else { return full }
        return full.prefix(maxLabelLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Resolve the configured quota window for the collapsed bar.
    @MainActor
    static func limit(appState: AppState, enabled: Bool, modeRaw: String) -> ClaudeQuotaLimit? {
        guard enabled, let mode = ClaudeQuotaChipMode(rawValue: modeRaw), mode != .off,
              let snapshot = appState.claudeQuota.snapshot else { return nil }
        return ClaudeQuotaSelector.pick(from: snapshot, mode: mode)
    }

}

// MARK: - Session list footer (plan limits, token usage)

/// Which lines the session list's footer shows.
struct SessionListFooterContent: Equatable {
    /// Plan limits on one line, the token totals in its tooltip.
    var limits = false
    /// The token totals in words, on a line of their own.
    var tokens = false
    /// "Plan limits: could not reach Anthropic" — limits on, nothing fetched.
    var quotaMessage = false

    /// With plan limits on and fetched, they lead and the tokens fold into
    /// their line; otherwise (setting off, first fetch pending or failed) the
    /// token line shows as before, with the fetch error under it.
    static func resolve(showClaudeQuota: Bool, hasSnapshot: Bool, hasError: Bool, hasUsage: Bool) -> Self {
        if showClaudeQuota && hasSnapshot { return Self(limits: true) }
        return Self(tokens: hasUsage, quotaMessage: showClaudeQuota && hasError)
    }
}

/// The footer's words: token totals ("last 5h: 422K in · 96K out") and the
/// plan-limit tooltip ("5h 64% · resets in 2h20m · …").
enum UsageFooterText {
    static func quotaErrorMessage(_ error: ClaudeQuotaClientError, l10n: L10n) -> String {
        switch error {
        case .unauthorized, .noCredential: return l10n["quota_login_needed"]
        default: return l10n["quota_unreachable"]
        }
    }

    /// A model-scoped window is named by the server; past this many
    /// characters the line shows it cut, the tooltip in full.
    static let maxWindowLabelLength = 10

    /// Token usage worth a footer: the setting is on and there is some.
    static func shownUsage(_ usage: ClaudeUsageScanner.Snapshot?, enabled: Bool) -> ClaudeUsageScanner.Snapshot? {
        guard enabled, let usage, !(usage.last5h.isEmpty && usage.today.isEmpty) else { return nil }
        return usage
    }

    static func localSummary(_ summary: String, providerCount: Int) -> String {
        let separator = " · "
        return summary.components(separatedBy: separator)
            .prefix(providerCount > 1 ? 1 : 2)
            .joined(separator: separator)
    }

    /// "422K in · 96K out". In is billed input: new input plus cache writes.
    static func inOut(_ totals: ClaudeUsageTotals, l10n: L10n) -> String {
        String(
            format: l10n["usage_in_out"],
            ClaudeUsageScanner.formatTokens(totals.inputTokens + totals.cacheCreationTokens),
            ClaudeUsageScanner.formatTokens(totals.outputTokens)
        )
    }

    /// "last 5h: 422K in · 96K out"
    static func last5h(_ usage: ClaudeUsageScanner.Snapshot, l10n: L10n) -> String {
        String(format: l10n["usage_span"], l10n["usage_last_5h"], inOut(usage.last5h, l10n: l10n))
    }

    /// "Today: 922K in · 233K out"
    static func today(_ usage: ClaudeUsageScanner.Snapshot, l10n: L10n) -> String {
        String(format: l10n["usage_span"], l10n["usage_today"], inOut(usage.today, l10n: l10n))
    }

    /// Capitalises a span that starts a line ("last 5h" → "Last 5h").
    static func leading(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Token totals for a tooltip: where they come from, then each window
    /// with what its "in" is made of.
    static func usageTooltip(_ usage: ClaudeUsageScanner.Snapshot, l10n: L10n) -> String {
        func breakdown(_ t: ClaudeUsageTotals) -> String {
            "  " + String(
                format: l10n["usage_tooltip_breakdown"],
                ClaudeUsageScanner.formatTokens(t.inputTokens),
                ClaudeUsageScanner.formatTokens(t.cacheCreationTokens),
                ClaudeUsageScanner.formatTokens(t.cacheReadTokens)
            )
        }
        return [
            l10n["usage_tooltip_title"],
            leading(last5h(usage, l10n: l10n)), breakdown(usage.last5h),
            today(usage, l10n: l10n), breakdown(usage.today),
        ].joined(separator: "\n")
    }

    /// The footer's name for a window: "5h", "Week", or the model's name, cut
    /// to `maxWindowLabelLength`.
    static func windowLabel(_ limit: ClaudeQuotaLimit, l10n: L10n) -> String {
        let full = QuotaStyle.label(limit, l10n: l10n)
        guard full.count > maxWindowLabelLength else { return full }
        return full.prefix(maxWindowLabelLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Colour level in the footer: the server's severity, raised to a warning
    /// near the cap (the alert threshold the chip's Auto mode uses) in case
    /// the server still calls it normal there.
    static func level(_ limit: ClaudeQuotaLimit) -> ClaudeQuotaLimit.Level {
        if limit.level == .normal, limit.percent >= ClaudeQuotaSelector.alertPercent { return .warning }
        return limit.level
    }

    /// "5h 64% · resets in 2h20m · 11 pts ahead of even pace (≈33m) · runs
    /// out in 1h40m at this rate".
    static func limitLine(_ limit: ClaudeQuotaLimit, l10n: L10n, now: Date) -> String {
        var parts = ["\(QuotaStyle.label(limit, l10n: l10n)) \(ClaudeQuotaFormat.percent(limit.percent))"]
        if let resetsAt = limit.resetsAt, let countdown = ClaudeQuotaFormat.countdown(until: resetsAt, now: now) {
            parts.append(String(format: l10n["quota_resets_in"], countdown))
        }
        if let pace = limit.pace(now: now) {
            parts.append(QuotaStyle.paceSentence(pace, l10n: l10n))
        }
        return parts.joined(separator: " · ")
    }

    /// The limit line's tooltip: every window with its reset and pace, a
    /// stale note, then the token totals the line no longer shows.
    static func limitsTooltip(
        _ snapshot: ClaudeQuotaSnapshot,
        stale: Bool,
        usage: ClaudeUsageScanner.Snapshot?,
        l10n: L10n,
        now: Date
    ) -> String {
        var lines = snapshot.ordered.map { limitLine($0, l10n: l10n, now: now) }
        if stale { lines.append(l10n["quota_stale"]) }
        if let usage { lines += ["", usageTooltip(usage, l10n: l10n)] }
        return lines.joined(separator: "\n")
    }
}

/// Show the available providers in one clickable row, including on a single-provider setup.
private struct SessionListFooter: View {
    let providers: [UnifiedQuotaProvider]
    let claudeError: ClaudeQuotaClientError?
    let onUsage: () -> Void
    @ObservedObject private var l10n = L10n.shared
    @State private var hovering = false

    var body: some View {
        if !providers.isEmpty || claudeError != nil {
            Button(action: onUsage) {
                HStack(spacing: 8) {
                    if providers.isEmpty, let claudeError {
                        Text(UsageFooterText.quotaErrorMessage(claudeError, l10n: l10n))
                            .foregroundStyle(ObsidianPaper.signalOrange)
                    } else {
                        ForEach(providers) { provider in
                            HStack(spacing: 5) {
                                let quota = provider.innerRingWindow ?? provider.outerRingWindow
                                AgentStatusGlyph(color: quota?.accentColor ?? ObsidianPaper.precisionBlue, size: 6)
                                Text(provider.name)
                                    .foregroundStyle(ObsidianPaper.shellTextPrimary)
                                if let quota {
                                    Text(ClaudeQuotaFormat.percent(quota.percent))
                                } else if let history = provider.history, history.last7d.totalTokens > 0 {
                                    Text(ClaudeUsageScanner.formatTokens(history.last7d.totalTokens))
                                } else if let summary = provider.localSummary {
                                    Text(UsageFooterText.localSummary(summary, providerCount: providers.count))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .minimumScaleFactor(0.75)
                            .help(provider.localSummaryHelp ?? provider.localSummary ?? "")
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(ObsidianPaper.shellTextPrimary)
                }
                .font(ObsidianPaper.label)
                .foregroundStyle(ObsidianPaper.shellTextMuted)
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .contentShape(Rectangle())
                .background(hovering ? ObsidianPaper.shellControlFill : .clear, in: Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .padding(.horizontal, ObsidianPaper.spaceMD)
            .padding(.bottom, ObsidianPaper.spaceMD)
            .help(l10n["island_tab_usage"])
        }
    }
}

/// Thin overlay scrollbar via NSScrollView — ignores system "show scrollbar" preference.
private struct ThinScrollView<Content: View>: NSViewRepresentable {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content

    /// The height cap, kept so it can follow `maxHeight` (the session list
    /// gives up room to the remove-idle banner while it is up).
    final class Coordinator {
        var maxHeightConstraint: NSLayoutConstraint?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// AppKit puts the system's preferred style back (legacy with a mouse
    /// attached or "Show scroll bars: Always") on its own schedule; a legacy
    /// scroller took 13pt off the session list's width until the next update.
    private final class OverlayScrollView: NSScrollView {
        override var scrollerStyle: NSScroller.Style {
            get { super.scrollerStyle }
            set { super.scrollerStyle = .overlay }
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = OverlayScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScroller?.controlSize = .mini
        scrollView.drawsBackground = false
        scrollView.scrollerKnobStyle = .light

        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = hosting

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let maxHeightConstraint = scrollView.heightAnchor.constraint(lessThanOrEqualToConstant: maxHeight)
        context.coordinator.maxHeightConstraint = maxHeightConstraint
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            maxHeightConstraint,
        ])

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        if let hosting = scrollView.documentView as? NSHostingView<Content> {
            hosting.rootView = content
        }
        if let constraint = context.coordinator.maxHeightConstraint, constraint.constant != maxHeight {
            constraint.constant = maxHeight
        }
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScroller?.controlSize = .mini
    }
}

/// The card header's git branch next to a long project name.
enum BranchLabelMetrics {
    /// Characters a squeezed branch keeps. The project name outranks it,
    /// and with no floor a long name left the branch an icon and "…".
    static let minimumCharacters = 12

    /// The branch's full width when it is short, else room for
    /// `minimumCharacters` (middle-truncated).
    static func minimumWidth(for label: String, fontSize: CGFloat) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)
        let glyph = ("M" as NSString).size(withAttributes: [.font: font]).width
        let full = (label as NSString).size(withAttributes: [.font: font]).width
        return (min(full, glyph * CGFloat(minimumCharacters)) + 1).rounded(.up)
    }
}

private struct SessionIdentityLine: View {
    let session: SessionSnapshot
    let sessionId: String
    let projectFontSize: CGFloat
    let projectColor: Color
    let sessionFontSize: CGFloat
    let sessionColor: Color
    let dividerColor: Color
    @AppStorage(SettingsKey.showGitBranch) private var showGitBranch = SettingsDefaults.showGitBranch
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName

    private var displaySessionId: String { session.displaySessionId(sessionId: sessionId) }

    var body: some View {
        // With the status chip beside it the row can run out of room at large
        // text sizes. The short id goes first then: a name read whole beats an
        // id. A name too long either way keeps the id and truncates, as before.
        ViewThatFits(in: .horizontal) {
            line(showsShortId: true)
            line(showsShortId: false)
            line(showsShortId: true)
        }
    }

    private func line(showsShortId: Bool) -> some View {
        let headline = session.headline(showProjectName: showProjectName)
        return HStack(spacing: 4) {
            if headline.kind == .project {
                ProjectNameLink(
                    name: headline.text,
                    cwd: session.cwd,
                    isInteractive: !session.isRemote,
                    fontSize: projectFontSize,
                    color: projectColor
                )
                .layoutPriority(2)
            } else {
                // Project name hidden: no folder link and no path tooltip either,
                // or hovering the card would still reveal it.
                Text(headline.text)
                    .font(.system(size: projectFontSize, weight: .semibold))
                    .foregroundStyle(projectColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(2)
            }

            if showGitBranch, let branch = session.gitBranch {
                let label = session.gitIsWorktree ? "\(branch) ⧉" : branch
                BranchPill(branch: label, fontSize: sessionFontSize)
                    .layoutPriority(1)
            }

            if let sessionLabel = headline.trailingSessionLabel {
                Text("#\(sessionLabel)")
                    .font(.system(size: sessionFontSize, weight: .medium))
                    .foregroundStyle(sessionColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)

                if showsShortId {
                    Text("·")
                        .font(.system(size: sessionFontSize, weight: .semibold, design: .monospaced))
                        .foregroundStyle(dividerColor)

                    Text("#\(shortSessionId(displaySessionId))")
                        .font(.system(size: sessionFontSize, weight: .medium))
                        .foregroundStyle(sessionColor.opacity(0.6))
                        .fixedSize()
                }
            } else if showsShortId {
                Text("#\(shortSessionId(displaySessionId))")
                    .font(.system(size: sessionFontSize, weight: .medium))
                    .foregroundStyle(sessionColor.opacity(0.6))
                    .fixedSize()
            }
        }
    }
}

private struct ProjectNameLink: View {
    let name: String
    let cwd: String?
    let isInteractive: Bool
    let fontSize: CGFloat
    let color: Color
    @State private var hovering = false

    private var canOpenFolder: Bool {
        isInteractive && cwd != nil
    }

    var body: some View {
        Text(name)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(canOpenFolder && hovering ? ObsidianPaper.precisionBlue : color)
            .underline(canOpenFolder && hovering, color: ObsidianPaper.precisionBlue)
            .lineLimit(1)
            .truncationMode(.tail)
            .onHover { h in
                guard canOpenFolder else { return }
                withAnimation(NotchAnimation.micro) { hovering = h }
            }
            .onTapGesture {
                if isInteractive, let cwd {
                    HookFolder.showInFinder(cwd)
                }
            }
            .help(canOpenFolder ? "\(L10n.shared["open_path"]) \(cwd ?? "")" : "")
    }
}

/// A folder a hook named (the session's cwd), as something safe to hand to
/// Finder.
enum HookFolder {
    static func showInFinder(_ path: String) {
        guard let folder = openableURL(path) else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
    }

    /// `path` when it is a folder Finder shows — nil for a file, an app or
    /// other package, or nothing at all. The path arrives in a hook payload,
    /// and opening an app bundle or a script launches it.
    static func openableURL(_ path: String, fileManager: FileManager = .default) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        let resolved = (path as NSString).resolvingSymlinksInPath
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: resolved, isDirectory: &isDirectory),
              isDirectory.boolValue,
              !NSWorkspace.shared.isFilePackage(atPath: resolved) else { return nil }
        return URL(fileURLWithPath: path)
    }
}

func shouldTriggerJumpFailureFeedback(_ jumpChecks: [Bool]) -> Bool {
    !jumpChecks.contains(true)
}

/// Namespace for jump animation utilities shared between ApprovalBar and SessionCard
enum JumpAnimationHelper {
    static let shakeSequence = [8, -8, 6, -6, 3, -3, 0]
    static let shakeStepDuration: UInt64 = 35_000_000

    @MainActor
    static func runShake(offset: Binding<CGFloat>) async {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for value in shakeSequence {
            withAnimation(.easeInOut(duration: 0.035)) {
                offset.wrappedValue = CGFloat(value)
            }
            try? await Task.sleep(nanoseconds: shakeStepDuration)
        }
    }
}

enum JumpValidationOutcome: Equatable {
    case success
    case failed
    case cancelled
}

func evaluateJumpValidation(
    delays: [UInt64],
    isCancelled: () -> Bool = { Task.isCancelled },
    sleep: (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) },
    checkSucceeded: () async -> Bool
) async -> JumpValidationOutcome {
    for delay in delays {
        await sleep(delay)
        if isCancelled() { return .cancelled }
        if await checkSucceeded() { return .success }
    }

    return isCancelled() ? .cancelled : .failed
}

/// Which notch card a click-to-jump was started from.
///
/// The jump validation runs asynchronously, so by the time it lands the panel
/// may already be showing a different card. Collapsing on a surface the jump
/// did not originate from would discard a live card the user never touched —
/// the same class of cross-card mix-up as #308.
enum NotchCardKind: Equatable {
    case approval
    case question

    /// Is `surface` still the card this jump started from?
    func matches(_ surface: IslandSurface) -> Bool {
        switch (self, surface) {
        case (.approval, .approvalCard), (.question, .questionCard):
            return true
        default:
            return false
        }
    }
}

/// Retry schedule for checking whether a click-to-jump actually landed.
let sessionJumpValidationDelays: [UInt64] = [120_000_000, 320_000_000, 640_000_000]

/// Did the terminal owning `session` come to the front, onto the session?
func sessionJumpSucceeded(_ session: SessionSnapshot) async -> Bool {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(returning: TerminalVisibilityDetector.didJumpLand(session))
        }
    }
}

/// Shared click-to-jump driver for the notch cards (approval + question).
///
/// Both cards behave identically on click: activate the owning terminal, then
/// poll a few times to see whether the jump landed — collapsing the notch on
/// success, error sound + shake on failure. Only the surface allowed to
/// collapse differs, which is what `kind` selects.
///
/// Returns the validation task so the caller can cancel it on disappear, or
/// nil when there is nothing to validate.
func startNotchCardJump(
    kind: NotchCardKind,
    session: SessionSnapshot?,
    sessionId: String,
    appState: AppState,
    autoCollapseAfterJump: Bool,
    shakeOffset: Binding<CGFloat>,
    delays: [UInt64] = sessionJumpValidationDelays
) -> Task<Void, Never>? {
    // Session may be nil if it was removed while the card is still visible
    guard let session else {
        return Task { @MainActor in
            SoundManager.shared.preview("8bit_error")
            await JumpAnimationHelper.runShake(offset: shakeOffset)
        }
    }

    // Remote sessions have no local terminal to focus; an unverified harness
    // (T3 Code server whose URL is unknown) has nowhere to go either.
    guard session.canJumpFromNotch else { return nil }

    TerminalActivator.activate(session: session, sessionId: sessionId)

    guard autoCollapseAfterJump else { return nil }

    // Validate jump: retry 3x with increasing delays (120ms, 320ms, 640ms)
    // Collapse on success; play error sound + shake on failure
    return Task {
        let outcome = await evaluateJumpValidation(
            delays: delays,
            checkSucceeded: { await sessionJumpSucceeded(session) }
        )

        switch outcome {
        case .success:
            guard !Task.isCancelled else { return }
            // Auto-collapse to collapsed surface on successful jump
            await MainActor.run {
                guard kind.matches(appState.surface) else { return }
                withAnimation(NotchAnimation.close) {
                    appState.surface = .collapsed
                }
            }
        case .failed:
            guard !Task.isCancelled else { return }
            await MainActor.run {
                SoundManager.shared.preview("8bit_error")
            }
            guard !Task.isCancelled else { return }
            await JumpAnimationHelper.runShake(offset: shakeOffset)
        case .cancelled:
            return
        }
    }
}

enum ApprovalInlineSummary: Equatable {
    case text(String)
    case bashCommand(String)
}

func approvalInlineSummary(tool: String, toolDescription: String?, toolInput: [String: Any]?) -> ApprovalInlineSummary? {
    let desc = toolDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let desc, !desc.isEmpty {
        return .text(desc)
    }
    if tool == "Bash", let cmd = toolInput?["command"] as? String {
        let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return .bashCommand(trimmed)
        }
    }
    return nil
}

private struct SessionCard: View {
    var appState: AppState
    let sessionId: String
    let session: SessionSnapshot
    @Binding var historyTab: SessionHistoryDrawerView.Tab?
    var isCompletion: Bool = false
    var density: SessionListDensity = .comfortable
    /// Compact rows: column widths every row shares, so the words line up.
    var compactProjectWidth: CGFloat = 150
    var compactStatusWidth: CGFloat = 64
    /// The remove-idle banner is up and would take this card.
    var markedForRemoval = false
    @State private var hovering = false
    @State private var failureShakeOffset: CGFloat = 0
    @State private var jumpValidationTask: Task<Void, Never>?
    @State private var showApprovalDetails = false
    @State private var isCardDropTargeted = false
    @AppStorage(SettingsKey.contentFontSize) private var contentFontSize = SettingsDefaults.contentFontSize
    @AppStorage(SettingsKey.aiMessageLines) private var aiMessageLines = SettingsDefaults.aiMessageLines
    @AppStorage(SettingsKey.showAgentDetails) private var showAgentDetails = SettingsDefaults.showAgentDetails
    @AppStorage(SettingsKey.autoCollapseAfterSessionJump) private var autoCollapseAfterSessionJump = SettingsDefaults.autoCollapseAfterSessionJump
    @AppStorage(SettingsKey.showTaskProgress) private var showTaskProgress = SettingsDefaults.showTaskProgress
    @AppStorage(SettingsKey.showSessionRecap) private var showSessionRecap = SettingsDefaults.showSessionRecap
    @AppStorage(SettingsKey.showModelLabel) private var showModelLabel = SettingsDefaults.showModelLabel
    @AppStorage(SettingsKey.showProjectName) private var showProjectName = SettingsDefaults.showProjectName
    private var fontSize: CGFloat { max(10, contentFontSize == 11 ? 11.5 : CGFloat(contentFontSize)) }
    private var aiLineLimit: Int? { aiMessageLines > 0 ? aiMessageLines : nil }
    private var approvalQueueIndex: Int? {
        appState.permissionQueue.firstIndex { ($0.event.sessionId ?? "default") == sessionId }
    }
    private var isActiveApproval: Bool { approvalQueueIndex == 0 }
    /// Cursor is blocked on a question answered inside its own UI (#265) —
    /// a display-only wait with no in-panel answer flow.
    private var showsExternalCursorQuestion: Bool {
        session.status == .waitingQuestion && session.cursorPendingQuestion != nil
    }
    /// A question waiting on this session that is not on screen (auto-expand
    /// off, Smart Suppress, or queued behind another card): the card itself
    /// cannot answer it, so it offers the way to its card rather than only a
    /// jump to the terminal.
    private var showsQuestionWaitingRow: Bool {
        session.status == .waitingQuestion
            && !showsExternalCursorQuestion
            && appState.pendingQuestion(forSession: sessionId) != nil
            && appState.surface.questionSessionId != sessionId
    }
    private var cardStatus: SessionCardStatus { SessionCardStatus(session) }
    /// The completion card is a full card whatever the density.
    private var isCompactRow: Bool { density == .compact && !isCompletion }
    private var chipFontSize: CGFloat { SessionStatusChip.fontSize(content: fontSize) }
    private var buttonFontSize: CGFloat { max(10, fontSize) }
    private var showHistoryDrawer: Bool { historyTab != nil }
    private var hasInspectableHistory: Bool {
        !session.toolHistory.isEmpty
            || !session.messageHistory.isEmpty
            || !session.recentMessages.isEmpty
            || session.lastAssistantMessage != nil
    }
    private var hasToolFailures: Bool {
        session.toolHistory.contains { !$0.success }
    }

    /// What the card's live row shows: the running tool, or that the model is
    /// thinking. A card waiting on you shows its request instead, so only a
    /// tool that is not already on an approval row appears there.
    private enum LiveRow: Equatable {
        case tool(String)
        case thinking
    }

    private var liveRow: LiveRow? {
        switch cardStatus {
        case .working, .thinking:
            return session.currentTool.map(LiveRow.tool) ?? .thinking
        case .needsYou:
            guard !showsExternalCursorQuestion,
                  !(session.status == .waitingApproval && (approvalQueueIndex != nil || !session.kiroPendingApprovals.isEmpty)),
                  let tool = session.currentTool else { return nil }
            return .tool(tool)
        case .done, .idle, .unconfirmed, .stopped, .error:
            return nil
        }
    }

    var body: some View {
        Group {
            if isCompactRow {
                compactBody
            } else {
                comfortableBody
            }
        }
        .modifier(ReplyLinks())
        .offset(x: failureShakeOffset)
        .contentShape(Rectangle())
        .onTapGesture { handleSessionClick() }
        .accessibilityAction(named: Text(L10n.shared["session_focus_terminal"])) {
            if session.canJumpFromNotch { handleSessionClick() }
        }
        .onHover { h in withAnimation(NotchAnimation.micro) { hovering = h } }
        .onDrop(of: NotchFileDropHandler.supportedTypes, isTargeted: $isCardDropTargeted) { providers in
            appState.isDraggingFileOverIsland = false
            Task {
                let urls = await NotchFileDropHandler.extractFileURLs(from: providers)
                guard !urls.isEmpty else { return }
                await MainActor.run {
                    NotchFileDropHandler.deliver(urls: urls, to: session, sessionId: sessionId, appState: appState)
                }
            }
            return true
        }
        .contextMenu {
            if session.canJumpFromNotch {
                Button {
                    handleSessionClick()
                } label: {
                    Label(L10n.shared["session_focus_terminal"], systemImage: "arrow.up.forward.app")
                }
            }
            if !session.isRemote, let cwd = session.cwd, HookFolder.openableURL(cwd) != nil {
                Button {
                    HookFolder.showInFinder(cwd)
                } label: {
                    Label(L10n.shared["session_open_folder"], systemImage: "folder")
                }
            }
            if let cwd = session.cwd, !cwd.isEmpty {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cwd, forType: .string)
                } label: {
                    Label(L10n.shared["session_copy_path"], systemImage: "doc.on.doc")
                }
            }
            if !isCompletion, hasInspectableHistory {
                Button(action: toggleHistoryDrawer) {
                    Label(
                        L10n.shared[showHistoryDrawer ? "history_drawer_hide" : "history_drawer_show"],
                        systemImage: "clock.arrow.circlepath"
                    )
                }
            }
            if !isCompletion, appState.canRemoveSingleCard(sessionId) {
                Divider()
                Button(role: .destructive) {
                    withAnimation(NotchAnimation.micro) {
                        appState.removeSingleIdleSession(sessionId)
                    }
                } label: {
                    Label(L10n.shared["session_remove_card"], systemImage: "trash")
                }
            }
        }
        .onDisappear {
            jumpValidationTask?.cancel()
            jumpValidationTask = nil
        }
    }

    // MARK: Comfortable card

    private var comfortableBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            comfortableHeader

            // Inline approval controls (when user keeps panel in session list)
            if session.status == .waitingApproval, let idx = approvalQueueIndex {
                approvalBlock(queueIndex: idx)
            } else if let approval = session.kiroPendingApprovals.first {
                kiroApprovalBlock(approval)
            }

            if showsExternalCursorQuestion {
                cursorQuestionBlock
            }

            // Agent checklist progress (TaskCreate / TodoWrite / update_plan).
            if showTaskProgress && !session.agentTasks.isEmpty {
                AgentTaskProgressView(tasks: session.agentTasks, fontSize: fontSize, agentIsIdle: session.status == .idle)
            }

            if showsQuestionWaitingRow {
                questionWaitingRow
            }

            // Session title: first user prompt (hide when detailed mode shows chat history)
            if let prompt = session.lastUserPrompt, session.recentMessages.isEmpty {
                SessionGlyphLine(kind: .prompt, text: prompt, fontSize: fontSize)
            }

            chatAndLiveRows

            // Claude Code's idle recap — the newest thing in an idle session,
            // so it sits under the chat rows. visibleRecap is nil while working.
            if showSessionRecap, let recap = session.visibleRecap {
                SessionRecapRow(
                    text: recap.text,
                    fontSize: fontSize,
                    lineLimit: isCompletion
                        ? CompletionReplyMetrics.recapLineLimit
                        : aiLineLimit.map { max($0, 2) }
                )
                .equatable()
                // On the completion card the reply's scroll area is sized
                // around this row; squeezed to one line it would be measured
                // short and never get its second line back.
                .fixedSize(horizontal: false, vertical: isCompletion)
            }

            historyDrawer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ObsidianPaper.spaceMD)
        .background(cardBackground)
        .padding(.horizontal, ObsidianPaper.spaceMD)
    }

    @ViewBuilder
    private var agentDetails: some View {
        if showAgentDetails && !session.subagents.isEmpty {
            let sorted = session.subagents.values.sorted { $0.startTime < $1.startTime }
            let columns = [GridItem(.adaptive(minimum: 12, maximum: 12), spacing: 4)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                ForEach(sorted, id: \.agentId) { sub in
                    AgentStatusGlyph(color: sub.status == .idle ? ObsidianPaper.inkMuted : ObsidianPaper.precisionBlue, size: 6)
                        .frame(width: 12, height: 12)
                        .help(subagentTooltipText(sub, showModel: showModelLabel))
                }
            }
        }
    }

    /// Extra metadata badges that can crowd the top row when several appear together.
    private var extraHeaderTagCount: Int {
        var count = 0
        if session.remoteDisplayName != nil { count += 1 }
        if !session.subagents.isEmpty { count += 1 }
        if session.isYoloMode == true { count += 1 }
        if showModelLabel, session.modelLabel != nil { count += 1 }
        return count
    }

    @ViewBuilder
    private var extraHeaderTags: some View {
        if let remote = session.remoteDisplayName {
            SessionTag("@\(remote)", color: ObsidianPaper.precisionBlue, maxWidth: 110)
                .help("@\(remote)")
        }
        if !session.subagents.isEmpty {
            SessionTag("+\(session.subagents.count) Sub", color: ObsidianPaper.inkSecondary)
        }
        if session.isYoloMode == true {
            SessionTag("YOLO", color: ObsidianPaper.dangerRed)
        }
        if showModelLabel, let modelLabel = session.modelLabel {
            SessionTag(modelLabel, color: SessionMetadataStyle.modelTagColor, maxWidth: 120)
                .help(session.model ?? modelLabel)
        }
    }

    /// Status word, project name + optional session label + short ID, tags.
    /// When multiple metadata badges appear at once (e.g. remote + subagents + model),
    /// spill them onto a quiet second pill row so the project name and branch keep room.
    private var comfortableHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                if isApproval {
                    AgentStatusGlyph(color: isHighRisk ? ObsidianPaper.dangerRed : ObsidianPaper.signalOrange)
                } else {
                    SessionActivityGlyph(status: cardStatus)
                }
                if session.hasUnreadCompletion { unreadCompletionIndicator }
                SessionIdentityLine(
                    session: session,
                    sessionId: sessionId,
                    projectFontSize: max(12.5, fontSize + 1),
                    projectColor: ObsidianPaper.inkPrimary,
                    sessionFontSize: max(10, fontSize - 1),
                    sessionColor: ObsidianPaper.inkSecondary,
                    dividerColor: ObsidianPaper.inkMuted
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                if isApproval {
                    NotchCardTag(text: L10n.shared["card_permission_tag"], color: ObsidianPaper.signalInk,
                                 fontSize: 10, tint: ObsidianPaper.signalOrange)
                } else if cardStatus == .working || cardStatus == .thinking {
                    TimelineView(.everyMinute) { _ in
                        Text(timeAgo(session.startTime))
                            .monospacedDigit()
                            .font(ObsidianPaper.label)
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                    }
                } else {
                    SessionStatusChip(status: cardStatus, fontSize: chipFontSize)
                        .help(session.statusIsUnconfirmed ? L10n.shared["session_status_unconfirmed_help"] : "")
                }
                if !isCompletion && hasInspectableHistory {
                    historyDrawerToggleButton
                }
                if hovering && !isCompletion && appState.canRemoveSingleCard(sessionId) {
                    Button {
                        withAnimation(NotchAnimation.micro) { appState.removeSingleIdleSession(sessionId) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(ObsidianPaper.label)
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                            .frame(width: 17, height: 17)
                            .background(Circle().fill(ObsidianPaper.paperHairline))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.shared["session_remove_card"])
                    .accessibilityLabel(L10n.shared["session_remove_card"])
                    .transition(.opacity)
                }
            }
            HStack(spacing: 5) {
                ProviderMark(source: session.mascotSource, size: 13)
                Text(session.sourceLabel)
                    .lineLimit(1)
                    .layoutPriority(1)
                if let tool = session.currentTool, isApproval {
                    Text("· " + ApprovalCopy.displayName(tool))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if !isApproval, !isCompletion, let liveRow {
                    MorphText(
                        text: "· " + liveSummary(liveRow),
                        font: .system(size: fontSize),
                        color: ObsidianPaper.inkSecondary,
                        lineLimit: 2,
                        streamsRapidly: SessionSnapshot.rapidStreamingSources.contains(session.source)
                    )
                    .truncationMode(.tail)
                }
                Spacer(minLength: 0)
                extraHeaderTags
                TerminalBadge(session: session)
            }
            .font(.system(size: fontSize))
            .foregroundStyle(ObsidianPaper.inkSecondary)
            agentDetails
        }
    }

    private var isApproval: Bool {
        session.status == .waitingApproval && (approvalQueueIndex != nil || !session.kiroPendingApprovals.isEmpty)
    }

    private var isHighRisk: Bool {
        guard let index = approvalQueueIndex else { return false }
        let event = appState.permissionQueue[index].event
        return BashCommandRisk.assess(tool: event.toolName ?? "", toolInput: event.toolInput)?.severity == .high
    }

    private func liveSummary(_ row: LiveRow) -> String {
        switch row {
        case .tool(let tool):
            let name = ToolNameDisplay.compact(tool)
            guard let detail = session.toolDescription, !detail.isEmpty else { return name }
            return "\(name) · \(detail)"
        case .thinking:
            return L10n.shared["typing_thinking"]
        }
    }

    /// Chat history + live status.
    @ViewBuilder
    private var chatAndLiveRows: some View {
        if !session.recentMessages.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                // Chat messages (detailed mode only)
                let visibleMessages = session.status != .idle
                    ? Array(session.recentMessages.suffix(2))
                    : session.recentMessages
                let fullReplyId = CompletionReplyMetrics.fullReplyId(in: visibleMessages, isCompletionCard: isCompletion)
                let olderReplyLimit = isCompletion
                    ? CompletionReplyMetrics.olderReplyLineLimit(aiLineLimit)
                    : aiLineLimit
                ForEach(visibleMessages) { msg in
                    // Extracted to separate view so SwiftUI skips re-rendering
                    // when only the parent's hover state changes (#52 perf).
                    ChatMessageRow(
                        text: msg.text,
                        isUser: msg.isUser,
                        fontSize: fontSize,
                        aiLineLimit: olderReplyLimit,
                        isCompletionReply: msg.id == fullReplyId,
                        pinsHeight: isCompletion
                    )
                }
            }
        }
    }

    // MARK: Requests (approval, questions)

    private func kiroApprovalBlock(_ approval: KiroHookPayload.NativeApproval) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if let tool = approval.tool {
                    SessionToolChip(tool: tool, color: cardStatus.color, fontSize: fontSize)
                        .accessibilityLabel(Text(verbatim: tool))
                }
                Spacer(minLength: 4)
                if session.canJumpFromNotch {
                    SessionInlineButton(
                        title: L10n.shared["session_approve_in_terminal"],
                        style: .primary,
                        fontSize: min(14, buttonFontSize),
                        action: handleSessionClick
                    )
                }
            }
            if let parameters = approval.parameters {
                ScrollView {
                    Text(verbatim: parameters)
                        .font(.system(size: max(10.5, fontSize - 1), design: .monospaced))
                        .foregroundStyle(ObsidianPaper.inkSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 96)
                .fixedSize(horizontal: false, vertical: true)
                .padding(ObsidianPaper.spaceSM)
                .paperInset()
            }
        }
    }

    @ViewBuilder
    private func approvalBlock(queueIndex idx: Int) -> some View {
        let request = appState.permissionQueue[idx]
        let event = request.event
        let tool = event.toolName ?? session.currentTool ?? "Unknown"
        let input = event.toolInput
        let risk = BashCommandRisk.assess(tool: tool, toolInput: input)
        if let risk {
            let badgePrefix = L10n.shared[isHighRisk ? "risk_badge_high" : "risk_badge_caution"]
            Label("\(badgePrefix) · \(L10n.shared[risk.reasonKey])", systemImage: "exclamationmark.triangle.fill")
                .font(ObsidianPaper.label)
                .foregroundStyle(isHighRisk ? ObsidianPaper.dangerRed : ObsidianPaper.signalInk)
                .help(risk.matchedToken)
        }
        VStack(alignment: .leading, spacing: 5) {
            approvalRequestLine(tool: tool, input: input, position: idx + 1, total: appState.permissionQueue.count)
            if showApprovalDetails {
                ApprovalToolDetailView(tool: tool, toolInput: input, maxLines: 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .commandPreview(highRisk: isHighRisk)
        inlineApprovalActions(tool: tool, alwaysScope: request.alwaysScope)
    }

    private func approvalRequestLine(tool: String, input: [String: Any]?, position: Int, total: Int) -> some View {
        let summary = Self.summaryText(approvalInlineSummary(tool: tool, toolDescription: session.toolDescription, toolInput: input))
        return HStack(alignment: .center, spacing: 6) {
            if let summary {
                Text(summary)
                    .font(.system(size: max(10.5, fontSize - 1), design: .monospaced))
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if total > 1 {
                Text("\(position)/\(total)")
                    .font(.system(size: max(10, fontSize - 2), weight: .bold, design: .monospaced))
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(ObsidianPaper.paperHairline))
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            String(format: L10n.shared["approval_queue_label"], position, total, tool)
                + (summary.map { ", \($0)" } ?? "")
        )
    }

    private static func summaryText(_ summary: ApprovalInlineSummary?) -> String? {
        switch summary {
        case .text(let text): return text
        case .bashCommand(let command): return command
        case nil: return nil
        }
    }

    private func inlineApprovalActions(tool: String, alwaysScope: ApprovalAlwaysScope) -> some View {
        let enabled = isActiveApproval
        let queuedHint = enabled ? nil : L10n.shared["session_inline_queued_hint"]
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                SessionInlineButton(
                    title: ApprovalCopy.inlineAlwaysTitle(tool: tool, scope: alwaysScope),
                    style: .link,
                    fontSize: min(14, buttonFontSize),
                    enabled: enabled,
                    help: queuedHint ?? ApprovalHints.always(scope: alwaysScope),
                    action: { appState.approvePermission(always: true, expectedSessionId: sessionId) }
                )
                Spacer(minLength: 4)
                SessionInlineButton(
                    title: L10n.shared[showApprovalDetails ? "approval_details_collapse" : "approval_details_expand"],
                    style: .quiet,
                    fontSize: min(14, buttonFontSize),
                    action: { withAnimation(NotchAnimation.micro) { showApprovalDetails.toggle() } }
                )
            }
            HStack(spacing: 7) {
                SessionInlineButton(
                    title: L10n.shared["session_inline_deny"],
                    style: .destructive,
                    fontSize: min(14, buttonFontSize),
                    enabled: enabled,
                    help: queuedHint,
                    action: { appState.denyPermission(expectedSessionId: sessionId) }
                )
                SessionInlineButton(
                    title: L10n.shared["session_inline_allow_once"],
                    style: .primary,
                    fontSize: min(14, buttonFontSize),
                    enabled: enabled,
                    help: queuedHint,
                    action: { appState.approvePermission(always: false, expectedSessionId: sessionId) }
                )
            }
        }
    }

    /// Cursor asked a question in its own UI (#265). There is no hook
    /// channel to answer from here, so show the question plus a hint
    /// instead of an endless "thinking" indicator.
    private var cursorQuestionBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let question = session.cursorPendingQuestion, !question.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Text("?")
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(SessionCardStatus.needsYou.color)
                    Text(question)
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(ObsidianPaper.inkSecondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                }
            }
            Text(L10n.shared["cursor_question_answer_hint"])
                .font(.system(size: max(10, fontSize - 1)))
                .foregroundStyle(SessionCardStatus.needsYou.color.opacity(0.85))
        }
    }

    private var questionWaitingRow: some View {
        HStack(spacing: 8) {
            Text(L10n.shared["question_waiting_inline"])
                .font(.system(size: fontSize, weight: .medium))
                .foregroundStyle(SessionCardStatus.needsYou.color.opacity(0.85))
                .lineLimit(1)
            Spacer(minLength: 8)
            SessionInlineButton(
                title: L10n.shared["question_answer"],
                style: .primary,
                fontSize: min(14, buttonFontSize),
                action: { appState.openPendingQuestionCard(sessionId: sessionId) }
            )
        }
    }

    // MARK: Compact row

    /// Opens up under the row only for a session that needs you, and only
    /// when there is something to show there.
    private var compactExpands: Bool {
        guard cardStatus == .needsYou else { return false }
        return (session.status == .waitingApproval && approvalQueueIndex != nil)
            || !session.kiroPendingApprovals.isEmpty
            || showsExternalCursorQuestion
            || showsQuestionWaitingRow
            || session.currentTool != nil
    }

    private var compactBody: some View {
        let status = cardStatus
        let expands = compactExpands
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                SessionActivityGlyph(status: status)
                    .frame(width: 14)
                    .overlay(alignment: .bottomTrailing) {
                        if session.hasUnreadCompletion { unreadCompletionIndicator }
                    }
                Text(session.headline(showProjectName: showProjectName).text)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(ObsidianPaper.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: compactProjectWidth, alignment: .leading)
                Text(status.label)
                    .font(.system(size: CompactSessionRowMetrics.statusFontSize(fontSize), weight: .semibold))
                    .foregroundStyle(status.color)
                    .lineLimit(1)
                    .frame(width: compactStatusWidth, alignment: .leading)
                HStack(spacing: 0) { compactActivity }
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !isCompletion && hasInspectableHistory {
                    historyDrawerToggleButton
                }
            }
            .frame(minHeight: CompactSessionRowMetrics.rowHeight)

            if expands {
                VStack(alignment: .leading, spacing: 5) {
                    compactRequest
                }
                .padding(.bottom, 8)
            }

            historyDrawer
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .help(compactTooltip)
        .padding(.horizontal, ObsidianPaper.spaceMD)
    }

    /// One line. A session that needs you shows its prompt here and its
    /// request below; a working one its tool; a resting one the newest of
    /// recap / reply / prompt.
    @ViewBuilder
    private var compactActivity: some View {
        if cardStatus == .needsYou {
            if let prompt = session.lastUserPrompt {
                SessionGlyphLine(kind: .prompt, text: prompt, fontSize: max(10, fontSize - 1))
            }
        } else if case .tool(let tool)? = liveRow {
            HStack(spacing: 6) {
                SessionToolChip(tool: tool, color: cardStatus.color, fontSize: fontSize)
                if let detail = session.toolDescription, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: max(10, fontSize - 1)))
                        .foregroundStyle(ObsidianPaper.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        } else if cardStatus == .working || cardStatus == .thinking {
            if let prompt = session.lastUserPrompt {
                SessionGlyphLine(kind: .prompt, text: prompt, fontSize: max(10, fontSize - 1))
            } else if liveRow == .thinking {
                TypingIndicator(fontSize: max(10, fontSize - 1), label: L10n.shared["typing_thinking"])
            }
        } else if showSessionRecap, let recap = session.visibleRecap {
            // Written after the reply, as a summary of where things stand.
            SessionGlyphLine(kind: .recap, text: recap.text, fontSize: max(10, fontSize - 1))
        } else if let reply = session.lastAssistantMessage {
            SessionGlyphLine(kind: .reply, text: reply, fontSize: max(10, fontSize - 1))
        } else if let prompt = session.lastUserPrompt {
            SessionGlyphLine(kind: .prompt, text: prompt, fontSize: max(10, fontSize - 1))
        }
    }

    @ViewBuilder
    private var compactRequest: some View {
        if session.status == .waitingApproval, let idx = approvalQueueIndex {
            approvalBlock(queueIndex: idx)
        } else if let approval = session.kiroPendingApprovals.first {
            kiroApprovalBlock(approval)
        } else if showsExternalCursorQuestion {
            cursorQuestionBlock
        } else if showsQuestionWaitingRow {
            questionWaitingRow
        } else if let tool = session.currentTool {
            HStack(spacing: 6) {
                SessionToolChip(tool: tool, color: SessionCardStatus.needsYou.color, fontSize: fontSize)
                if let detail = session.toolDescription, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: fontSize))
                        .foregroundStyle(ObsidianPaper.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }

    /// The row keeps one line; the hover shows who it is and the latest reply.
    private var compactTooltip: String {
        let detail = CompactSessionRowMetrics.tooltip(
            name: session.headline(showProjectName: showProjectName).text,
            latest: session.lastAssistantMessage.map(stripDirectives)
                ?? session.visibleRecap?.text
                ?? session.lastUserPrompt
        )
        return session.statusIsUnconfirmed ? "\(L10n.shared["session_status_unconfirmed_help"])\n\(detail)" : detail
    }

    // MARK: Shared

    @ViewBuilder
    private var historyDrawer: some View {
        if let historyTab, !isCompletion {
            SessionHistoryDrawerView(session: session, fontSize: fontSize, selectedTab: historyTab) {
                self.historyTab = $0
            }
            .padding(isCompactRow ? .bottom : .top, isCompactRow ? 8 : 2)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func toggleHistoryDrawer() {
        withAnimation(NotchAnimation.micro) {
            historyTab = showHistoryDrawer ? nil : (session.toolHistory.isEmpty ? .replies : .tools)
        }
    }

    /// Lightweight inline trigger to expand/collapse the tool timeline & full
    /// Markdown reply history drawer directly inside this session card.
    private var historyDrawerToggleButton: some View {
        let toolCount = session.toolHistory.count
        let tint: Color = hasToolFailures
            ? ObsidianPaper.dangerRed
            : ObsidianPaper.inkSecondary
        return Button(action: toggleHistoryDrawer) {
            HStack(spacing: 3) {
                if toolCount > 0 {
                    Image(systemName: hasToolFailures ? "exclamationmark.circle.fill" : "wrench.and.screwdriver")
                        .font(.system(size: 10, weight: .semibold))
                    Text("\(toolCount)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                } else {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 10, weight: .semibold))
                }
                Image(systemName: showHistoryDrawer ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 2.5)
            .background(
                Capsule().fill(
                    showHistoryDrawer
                        ? ObsidianPaper.paperHairline
                        : (hasToolFailures
                            ? ObsidianPaper.dangerRed.opacity(0.14)
                            : ObsidianPaper.inkPrimary.opacity(hovering ? 0.10 : 0.05))
                )
            )
            .overlay(
                Capsule().strokeBorder(
                    ObsidianPaper.paperHairline,
                    lineWidth: 0.6
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L10n.shared[showHistoryDrawer ? "history_drawer_hide" : "history_drawer_show"])
        .accessibilityLabel(L10n.shared[showHistoryDrawer ? "history_drawer_hide" : "history_drawer_show"])
    }

    private var unreadCompletionIndicator: some View {
        Circle()
            .fill(ObsidianPaper.statusGreen)
            .frame(width: 5, height: 5)
            .help(L10n.shared["session_completion_unread"])
            .accessibilityLabel(L10n.shared["session_completion_unread"])
    }

    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: ObsidianPaper.cardRadius, style: .continuous)
        let active = isCompletion || cardStatus == .needsYou || hovering
        return shape.fill(active ? ObsidianPaper.paperPrimary : ObsidianPaper.paperSecondary)
        .overlay {
            if isCardDropTargeted {
                shape.strokeBorder(ObsidianPaper.precisionBlue,
                                   style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .overlay(alignment: .topTrailing) {
                        Text(String(format: L10n.shared["drop_onto_card_badge"], session.displayName))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(ObsidianPaper.paperPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(ObsidianPaper.precisionBlue))
                            .padding(6)
                    }
            } else if markedForRemoval {
                shape.strokeBorder(IdleSessionRemovalBanner.tint.opacity(0.8),
                                   style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            } else {
                shape.strokeBorder(
                    ObsidianPaper.inkPrimary.opacity(hovering ? 0.14 : 0.06),
                    lineWidth: 0.75
                )
            }
        }
        .accessibilityHidden(true)
    }

    private func handleSessionClick() {
        TerminalActivator.activate(session: session, sessionId: sessionId)

        guard autoCollapseAfterSessionJump, session.canJumpFromNotch else { return }

        jumpValidationTask?.cancel()
        jumpValidationTask = Task {
            let delays: [UInt64] = [120_000_000, 320_000_000, 640_000_000]
            let outcome = await evaluateJumpValidation(
                delays: delays,
                checkSucceeded: { await checkJumpSucceeded() }
            )

            switch outcome {
            case .success:
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    switch appState.surface {
                    case .sessionList, .completionCard:
                        withAnimation(NotchAnimation.close) {
                            appState.surface = .collapsed
                        }
                    default:
                        break
                    }
                }
            case .failed:
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    SoundManager.shared.preview("8bit_error")
                }
                guard !Task.isCancelled else { return }
                await runJumpFailureShakeAnimation()
            case .cancelled:
                return
            }
        }
    }

    private func checkJumpSucceeded() async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: TerminalVisibilityDetector.didJumpLand(session))
            }
        }
    }

    @MainActor
    private func runJumpFailureShakeAnimation() async {
        await JumpAnimationHelper.runShake(offset: $failureShakeOffset)
    }

    private func timeAgo(_ date: Date) -> String {
        let seconds = Int(-date.timeIntervalSinceNow)
        if seconds < 60 { return "<1m" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        if seconds < 86400 { return "\(seconds / 3600)h" }
        return "\(seconds / 86400)d"
    }
}

// MARK: - Session card parts

/// The card's status word: NEEDS YOU, WORKING, DONE … in its status colour.
/// Also drawn by the Appearance settings preview.
struct SessionStatusChip: View {
    let status: SessionCardStatus
    let fontSize: CGFloat

    static func fontSize(content: CGFloat) -> CGFloat { 10 }

    var body: some View {
        Text(status.label)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(status.color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(status.color.opacity(0.12), in: Capsule())
    }
}

/// `▸ Bash` — the running (or requested) tool, set apart from the chat lines.
struct SessionToolChip: View {
    let tool: String
    let color: Color
    let fontSize: CGFloat

    var body: some View {
        Text("▸ \(ToolNameDisplay.compact(tool))")
            .font(.system(size: max(10, fontSize - 1), weight: .bold, design: .monospaced))
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.10), in: Capsule())
            // VoiceOver would read the triangle's Unicode name.
            .accessibilityLabel(String(format: L10n.shared["session_a11y_running_tool"], ToolNameDisplay.compact(tool)))
    }
}

/// The glyphs that tell chat lines apart: `›` your prompt, `●` the agent's
/// reply, `↻` a recap. Each sits in a box one monospaced character wide, so
/// the text after it starts at the same x whatever the glyph.
enum SessionGlyph {
    static let prompt = "›"
    static let recap = "↻"
    static let promptColor = ObsidianPaper.inkSecondary
    /// Your own words, a step quieter than the agent's.
    static let promptTextColor = ObsidianPaper.inkSecondary

    /// Centre the dot in the first line's box, even if the reply wraps.
    static func replyMarker(fontSize: CGFloat) -> some View {
        Circle()
            .fill(ObsidianPaper.precisionBlue)
            .frame(width: 5.5, height: 5.5)
            .frame(width: columnWidth(fontSize), height: IslandMarkdownStyle.lineHeight(fontSize))
            .accessibilityLabel(L10n.shared["session_a11y_reply"])
    }

    /// One monospaced character: the glyph column's width. `↻` has no glyph
    /// in SF Mono and falls back to a narrower font.
    static func columnWidth(_ fontSize: CGFloat) -> CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
        return ("M" as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }

    /// What VoiceOver says for each glyph instead of its Unicode name.
    static var promptSpoken: String { L10n.shared["session_a11y_prompt"] }
    static var recapSpoken: String { L10n.shared["session_recap"] }
}

/// One line led by a glyph — the prompt line on a full card, and the latest
/// activity on a compact row.
private struct SessionGlyphLine: View {
    enum Kind { case prompt, reply, recap }
    let kind: Kind
    let text: String
    let fontSize: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            glyph
            switch kind {
            case .prompt:
                Text(ChatMessageTextFormatter.literalText(text))
                    .font(.system(size: fontSize))
                    .foregroundStyle(SessionGlyph.promptTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            case .reply:
                AssistantReplyText(text: stripDirectives(text), fontSize: fontSize, lineLimit: 1)
            case .recap:
                Text(text)
                    .font(.system(size: fontSize))
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private var glyph: some View {
        let font = Font.system(size: fontSize, weight: .semibold)
        return Group {
            switch kind {
            case .prompt:
                Text(SessionGlyph.prompt).font(font).foregroundStyle(SessionGlyph.promptColor)
                    .accessibilityLabel(SessionGlyph.promptSpoken)
            case .reply:
                SessionGlyph.replyMarker(fontSize: fontSize)
            case .recap:
                Text(SessionGlyph.recap).font(font).foregroundStyle(SessionMetadataStyle.recapAccent)
                    .accessibilityLabel(SessionGlyph.recapSpoken)
            }
        }
        .frame(width: SessionGlyph.columnWidth(fontSize))
    }
}

/// The session card's inline buttons, in the approval card's hierarchy:
/// one filled primary, a secondary decision, quiet controls and a
/// link. At least 24pt tall.
private struct SessionInlineButton: View {
    enum Style {
        case primary
        case destructive
        /// Low-key fill (Details).
        case quiet
        /// Underlined text (Always allow …): gives way first when the row is tight.
        case link
    }

    static let minHeight: CGFloat = 26

    let title: String
    let style: Style
    let fontSize: CGFloat
    var enabled = true
    var help: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) { label }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .help(help ?? "")
            .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var label: some View {
        let text = Text(title)
            .font(.system(size: fontSize, weight: .semibold))
            .lineLimit(1)
        let shape = RoundedRectangle(cornerRadius: ObsidianPaper.buttonRadius, style: .continuous)
        let lit = hovering && enabled
        switch style {
        case .primary, .destructive:
            let primary = style == .primary
            let fill = primary
                ? (lit ? ObsidianPaper.inkSecondary : ObsidianPaper.inkPrimary)
                : ObsidianPaper.inkPrimary.opacity(lit ? 0.14 : 0.08)
            text
                .foregroundStyle(primary ? ObsidianPaper.paperPrimary : ObsidianPaper.inkPrimary)
                .frame(maxWidth: .infinity, minHeight: Self.minHeight)
                .background(shape.fill(fill))
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.5)
        case .quiet:
            text
                .foregroundStyle(ObsidianPaper.inkSecondary)
                .fixedSize()
                .padding(.horizontal, 8)
                .frame(minHeight: Self.minHeight)
                .background(shape.fill(ObsidianPaper.inkPrimary.opacity(lit ? 0.14 : 0.08)))
        case .link:
            Text(title)
                .font(.system(size: max(10, fontSize - 0.5), weight: .medium))
                .underline()
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(ObsidianPaper.precisionBlue.opacity(enabled ? (lit ? 1 : 0.9) : 0.5))
                .frame(minHeight: Self.minHeight)
                .contentShape(Rectangle())
        }
    }
}

private struct IslandVisualEffectView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .hudWindow
        nsView.blendingMode = .behindWindow
        nsView.state = .active
        nsView.appearance = NSAppearance(named: .darkAqua)
    }
}

// MARK: - Notch Panel Shape (inverse radius at top, regular radius at bottom)

private struct NotchPanelShape: Shape {
    var topExtension: CGFloat
    var bottomRadius: CGFloat
    /// Fixed minimum height — NOT animated, prevents spring overshoot from exposing the notch
    var minHeight: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topExtension, bottomRadius) }
        set {
            topExtension = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let ext = topExtension
        let maxY = max(rect.maxY, rect.minY + minHeight)
        let br = min(bottomRadius, rect.width / 4, (maxY - rect.minY) / 2)
        // Smoothness factor for continuous-curvature corners (superellipse approximation).
        // 0.5523 = perfect circle; higher values tighten the curve for an Apple squircle feel.
        let k: CGFloat = 0.62

        var p = Path()
        // Top edge (extends into notch area via wings)
        p.move(to: CGPoint(x: rect.minX - ext, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX + ext, y: rect.minY))
        // Right shoulder: cubic bezier tangent to top line (horizontal) and right side (vertical)
        p.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + ext),
            control1: CGPoint(x: rect.maxX + ext * 0.35, y: rect.minY),
            control2: CGPoint(x: rect.maxX, y: rect.minY + ext * 0.35)
        )
        // Right side down to bottom-right corner
        p.addLine(to: CGPoint(x: rect.maxX, y: maxY - br))
        // Bottom-right: cubic bezier for continuous-curvature corner
        p.addCurve(
            to: CGPoint(x: rect.maxX - br, y: maxY),
            control1: CGPoint(x: rect.maxX, y: maxY - br * (1 - k)),
            control2: CGPoint(x: rect.maxX - br * (1 - k), y: maxY)
        )
        // Bottom edge
        p.addLine(to: CGPoint(x: rect.minX + br, y: maxY))
        // Bottom-left: cubic bezier for continuous-curvature corner
        p.addCurve(
            to: CGPoint(x: rect.minX, y: maxY - br),
            control1: CGPoint(x: rect.minX + br * (1 - k), y: maxY),
            control2: CGPoint(x: rect.minX, y: maxY - br * (1 - k))
        )
        // Left side up to shoulder
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + ext))
        // Left shoulder: cubic bezier tangent to left side (vertical) and top line (horizontal)
        p.addCurve(
            to: CGPoint(x: rect.minX - ext, y: rect.minY),
            control1: CGPoint(x: rect.minX, y: rect.minY + ext * 0.35),
            control2: CGPoint(x: rect.minX - ext * 0.35, y: rect.minY)
        )
        p.closeSubpath()
        return p
    }
}

/// Terminal icon + name badge (display only, not a button)
private struct TerminalBadge: View {
    let session: SessionSnapshot

    /// The card header keeps its tags at full size, so a long terminal or
    /// host name is cut here rather than squeezing the project name.
    static let labelMaxWidth: CGFloat = 96

    private var badgeLabel: String? {
        session.terminalBadgeLabel
    }

    private let remoteColor = ObsidianPaper.statusGreen

    /// Small chip naming the multiplexer the CLI sits in (tmux, zellij), shown
    /// next to — never instead of — the terminal it runs inside. Same chip
    /// vocabulary as the queue counter and the AskUserQuestion header.
    @ViewBuilder
    private func multiplexerChip(fg: Color, bg: Color) -> some View {
        if let mux = session.multiplexerLabel {
            Text(mux)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(fg)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(bg)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
    }

    /// Same chip for the UI harness that spawned the CLI (T3 Code): the
    /// terminal badge still names where the harness server runs, the chip
    /// says the conversation itself lives in the harness (#321).
    @ViewBuilder
    private func hostHarnessChip(fg: Color, bg: Color) -> some View {
        if let harness = session.hostHarnessLabel {
            Text(harness)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(fg)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(bg)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .help(String(format: L10n.shared["hosted_by_harness_hint"], harness))
        }
    }

    var body: some View {
        Group {
            if session.isRemote {
                HStack(spacing: 4) {
                    Image(systemName: "network")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(remoteColor)
                    if let term = session.terminalName {
                        Text(term)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(remoteColor)
                            .lineLimit(1)
                            .hugWidth(of: term, fontSize: 10, upTo: Self.labelMaxWidth)
                    }
                    multiplexerChip(fg: remoteColor, bg: remoteColor.opacity(0.16))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(remoteColor.opacity(0.08))
                )
            } else {
                HStack(spacing: 3) {
                    if let term = badgeLabel {
                        Text(term)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(ObsidianPaper.inkSecondary)
                            .lineLimit(1)
                            .hugWidth(of: term, fontSize: 10, upTo: Self.labelMaxWidth)
                    }
                    multiplexerChip(fg: ObsidianPaper.inkSecondary, bg: ObsidianPaper.paperHairline)
                    hostHarnessChip(fg: ObsidianPaper.inkSecondary, bg: ObsidianPaper.paperHairline)
                }
            }
        }
    }
}

// MARK: - Shared Helpers

private let cliIconFiles: [String: String] = [
    "claude": "claude",
    "codex": "codex",
    "gemini": "gemini",
    "antigravity": "antigravity",
    "google-antigravity": "gemini",
    "cursor": "cursor",
    "cursor-cli": "cursor",
    "trae": "trae",
    "traecn": "trae",
    "traecli": "trae",
    "traecli-next": "trae",
    "copilot": "copilot",
    "qoder": "qoder",
    "qoder-cli": "qoder",
    "qoderwork": "qoder",
    "droid": "factory",
    "codebuddy": "codebuddy",
    "codybuddycn": "codebuddy",
    "stepfun": "stepfun",
    "workbuddy": "workbuddy",
    "hermes": "hermes",
    "grok": "grok",
    "qwen": "qwen",
    "kimi": "kimi",
    "pi": "pi",
    "omp": "pi",
    "opencode": "opencode",
    "cline": "cline",
    "dsh": "dsh",
    // AiWork (formerly DTCoder). GUI and CLI share one asset, as qoder/qoder-cli
    // and cursor/cursor-cli do; the NSWorkspace branch in cliIcon() prefers the
    // installed app's own icon and falls back to this when AiWork is absent.
    "aiwork": "aiwork",
    "aiwork-cli": "aiwork",
    // Static PNGs originally rendered from the retired pixel mascots.
    "kiro": "kiro",
    "openclaw": "openclaw",
    "minimax": "minimax",
    "mimo": "mimo",
]

private var cliIconCache: [String: NSImage] = [:]

func cliIcon(source: String, size: CGFloat = 16) -> NSImage? {
    let key = "\(source)_\(Int(size))"
    if let cached = cliIconCache[key] { return cached }

    // AiWork (formerly DTCoder): prefer the installed app's own icon, falling
    // back to the bundled aiwork.png below when AiWork is not installed.
    if source == "aiwork" || source == "aiwork-cli",
       let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.alipay.dtcoder.ide") {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: size, height: size)
        cliIconCache[key] = icon
        return icon
    }

    guard let filename = cliIconFiles[source],
          let url = Bundle.appModule.url(forResource: filename, withExtension: "png", subdirectory: "Resources/cli-icons"),
          let image = NSImage(contentsOf: url)
    else {
        // No asset (new integrations, custom CLIs): draw a monogram tile so
        // every row in the settings CLI list still gets an icon.
        let fallback = monogramIcon(for: source, size: size)
        cliIconCache[key] = fallback
        return fallback
    }
    image.size = NSSize(width: size, height: size)
    cliIconCache[key] = image
    return image
}

/// Rounded tile with the source's first letter; hue derived from the source
/// name so distinct CLIs get stable, distinct colors.
private func monogramIcon(for source: String, size: CGFloat) -> NSImage {
    let letter = String(source.trimmingCharacters(in: CharacterSet(charactersIn: ".")).prefix(1)).uppercased()
    // Deterministic hash — Swift's hashValue is seeded per launch and would
    // repaint the tile a different color every run.
    let stableHash = source.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
    let hue = Double(stableHash % 360) / 360.0
    let scale: CGFloat = 4  // draw at 4x so small sizes stay crisp
    let px = size * scale
    let image = NSImage(size: NSSize(width: px, height: px), flipped: false) { rect in
        let bg = NSColor(hue: hue, saturation: 0.55, brightness: 0.72, alpha: 1)
        NSBezierPath(roundedRect: rect.insetBy(dx: px * 0.02, dy: px * 0.02),
                     xRadius: px * 0.22, yRadius: px * 0.22).addClip()
        bg.setFill()
        rect.fill()
        let font = NSFont.systemFont(ofSize: px * 0.58, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
        ]
        let text = NSAttributedString(string: letter, attributes: attrs)
        let textSize = text.size()
        text.draw(at: NSPoint(x: (px - textSize.width) / 2, y: (px - textSize.height) / 2))
        return true
    }
    image.size = NSSize(width: size, height: size)
    return image
}

private struct SessionTag: View {
    let text: String
    var color: Color = ObsidianPaper.inkSecondary
    /// Widest the tag gets (host names, model labels); it still hugs a
    /// short text and gives way when the header runs out of room.
    var maxWidth: CGFloat?

    static let fontSize: CGFloat = 10

    init(_ text: String, color: Color = ObsidianPaper.inkSecondary, maxWidth: CGFloat? = nil) {
        self.text = text
        self.color = color
        self.maxWidth = maxWidth
    }

    var body: some View {
        Text(text)
            .font(.system(size: Self.fontSize, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .hugWidth(of: text, fontSize: Self.fontSize, upTo: maxWidth.map { $0 - 12 })
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(color.opacity(0.12))
            )
    }
}

private extension View {
    /// Label that hugs its text up to `cap` and truncates below
    /// that only when its row runs out of room. `.frame(maxWidth:)` alone
    /// would stretch a short label to the cap.
    @ViewBuilder
    func hugWidth(of text: String, fontSize: CGFloat, upTo cap: CGFloat?) -> some View {
        if let cap {
            let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
            let width = min(((text as NSString).size(withAttributes: [.font: font]).width + 1).rounded(.up), cap)
            frame(minWidth: 0, idealWidth: width, maxWidth: width, alignment: .leading)
        } else {
            self
        }
    }
}

private struct TypingIndicator: View {
    let fontSize: CGFloat
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: fontSize))
            .foregroundStyle(ObsidianPaper.inkSecondary)
    }
}

private func shortSessionId(_ id: String) -> String {
    let clean = id.replacingOccurrences(of: "-", with: "")
    if clean.count >= 8 {
        return String(clean.suffix(4))
    }
    return String(id.prefix(4))
}

/// Build the help-tooltip string for a subagent mini-icon. Lives outside
/// the SwiftUI ViewBuilder so the body stays trivial — complex inline
/// expressions in ForEach were measurably slowing the hover-expand
/// animation per #141 review.
private func subagentTooltipText(_ sub: SubagentState, showModel: Bool = false) -> String {
    var typeLabel = sub.agentType.isEmpty ? "Subagent" : sub.agentType
    // The subagent's own model — it often differs from the parent card's tag.
    if showModel, let model = sub.modelLabel {
        typeLabel += " · \(model)"
    }
    var detail = ""
    if let tool = sub.currentTool, !tool.isEmpty {
        detail = tool
        if let desc = sub.toolDescription, !desc.isEmpty {
            detail += " " + desc
        }
    }
    return detail.isEmpty ? typeLabel : "\(typeLabel) — \(detail)"
}

// MARK: - Session metadata (recap + model tag)

enum SessionMetadataStyle {
    static let modelTagColor = ObsidianPaper.precisionBlue
    /// Recap glyph tint — distinct from the green ">" user and orange "$"
    /// reply markers so a recap never reads as the agent speaking.
    static let recapAccent = ObsidianPaper.precisionBlue

    /// Tooltip for the collapsed bar: the displayed idle session's recap,
    /// headed like its card — so with "Show project name" off it names the
    /// session title (or the agent), never the folder.
    static func collapsedRecapTooltip(for session: SessionSnapshot?, showProjectName: Bool) -> String {
        guard let session, let recap = session.visibleRecap else { return "" }
        return "↻ \(session.headline(showProjectName: showProjectName).text)\n\(recap.text)"
    }
}

/// Claude Code's "while you were away" recap on an idle card: a ↻ marker and
/// secondary-colored text, set apart from the "●" reply rows.
private struct SessionRecapRow: View, Equatable {
    let text: String
    let fontSize: CGFloat
    let lineLimit: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            Text(SessionGlyph.recap)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(SessionMetadataStyle.recapAccent)
                .frame(width: SessionGlyph.columnWidth(fontSize))
            Text(text)
                .font(.system(size: fontSize))
                .foregroundStyle(ObsidianPaper.inkSecondary)
                .lineLimit(lineLimit)
                .truncationMode(.tail)
        }
        .help(text)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(L10n.shared["session_recap"]): \(text)")
    }
}

/// Strip internal directives (::code-comment{}, ::git-*{}, etc.) from message text
/// so they don't leak into the UI preview.
// MARK: - Chat Message Row (extracted for render-skip optimization)

/// Separate view so SwiftUI skips body re-evaluation when only the parent's
/// hover state changes — avoids expensive text processing on every hover.
private struct ChatMessageRow: View, Equatable {
    let text: String
    let isUser: Bool
    let fontSize: CGFloat
    let aiLineLimit: Int?
    /// The finished reply on the completion card: rendered in full, ignoring
    /// aiLineLimit.
    var isCompletionReply = false
    /// Keep a capped reply at its full height (up to the cap) instead of
    /// letting a crowded card squeeze it — on the completion card, where the
    /// reply's scroll area is sized around these rows.
    var pinsHeight = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text && lhs.isUser == rhs.isUser
        && lhs.fontSize == rhs.fontSize && lhs.aiLineLimit == rhs.aiLineLimit
        && lhs.isCompletionReply == rhs.isCompletionReply && lhs.pinsHeight == rhs.pinsHeight
    }

    var body: some View {
        // `›` your prompt, `●` the agent's reply — the running tool has its
        // own `▸` chip, so no glyph means two things any more.
        if isUser {
            HStack(alignment: .top, spacing: 5) {
                Text(SessionGlyph.prompt)
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(SessionGlyph.promptColor)
                    .frame(width: SessionGlyph.columnWidth(fontSize))
                    .accessibilityLabel(SessionGlyph.promptSpoken)
                Text(ChatMessageTextFormatter.literalText(text))
                    .font(.system(size: fontSize))
                    .foregroundStyle(SessionGlyph.promptTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        } else {
            HStack(alignment: .top, spacing: 5) {
                SessionGlyph.replyMarker(fontSize: fontSize)
                // Block Markdown when uncapped or on the completion card, a
                // marker-free preview under the reply-line cap
                // (MarkdownReplyView.swift).
                AssistantReplyText(
                    text: stripDirectives(text),
                    fontSize: fontSize,
                    lineLimit: aiLineLimit,
                    isCompletionReply: isCompletionReply
                )
                .fixedSize(horizontal: false, vertical: pinsHeight && !isCompletionReply)
            }
        }
    }
}

private func stripDirectives(_ text: String) -> String {
    // Match ::directive-name{...} patterns (may span multiple lines)
    // Use a simple approach: remove lines that start with ::word{ or are continuation of a directive
    var result: [String] = []
    var inDirective = false
    var braceDepth = 0

    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
        if inDirective {
            for ch in line {
                if ch == "{" { braceDepth += 1 }
                if ch == "}" { braceDepth -= 1 }
            }
            if braceDepth <= 0 {
                inDirective = false
                braceDepth = 0
            }
            continue
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("::") && trimmed.contains("{") {
            // Count braces to handle single-line vs multi-line directives
            braceDepth = 0
            for ch in line {
                if ch == "{" { braceDepth += 1 }
                if ch == "}" { braceDepth -= 1 }
            }
            if braceDepth > 0 {
                inDirective = true
            }
            // Either way, skip this line
            continue
        }
        result.append(String(line))
    }

    let cleaned = result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned
}

import AppKit
import EaveCore
import SwiftUI

/// A consecutive run of calls to the same tool inside a session's trajectory
/// (e.g. `Edit × 3`), tracking whether any call in the run failed.
struct ToolTrajectoryGroup: Identifiable, Equatable {
    let id: Int
    let tool: String
    let count: Int
    let failureCount: Int
    let latestDescription: String?

    var allSucceeded: Bool { failureCount == 0 }

    var pillLabel: String {
        count > 1 ? "\(tool) ×\(count)" : tool
    }
}

/// Pure helpers for collapsing raw `ToolHistoryEntry` arrays into a scannable
/// trajectory chain (`Read → Grep → Edit × 3 → Bash`).
enum ToolTrajectoryBuilder {
    static func summarize(_ entries: [ToolHistoryEntry]) -> [ToolTrajectoryGroup] {
        guard !entries.isEmpty else { return [] }
        var groups: [ToolTrajectoryGroup] = []
        for entry in entries {
            let normalizedTool = entry.tool.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = normalizedTool.isEmpty ? "Tool" : normalizedTool
            if let last = groups.last, last.tool == name {
                groups[groups.count - 1] = ToolTrajectoryGroup(
                    id: last.id,
                    tool: last.tool,
                    count: last.count + 1,
                    failureCount: last.failureCount + (entry.success ? 0 : 1),
                    latestDescription: entry.description ?? last.latestDescription
                )
            } else {
                groups.append(ToolTrajectoryGroup(
                    id: groups.count,
                    tool: name,
                    count: 1,
                    failureCount: entry.success ? 0 : 1,
                    latestDescription: entry.description
                ))
            }
        }
        return groups
    }

    static func compactChainText(_ entries: [ToolHistoryEntry], maxGroups: Int = 8) -> String {
        let groups = summarize(entries)
        guard !groups.isEmpty else { return "" }
        let tail = groups.suffix(max(1, maxGroups))
        let prefix = groups.count > tail.count ? "… → " : ""
        return prefix + tail.map { group in
            let suffix = group.allSucceeded ? "" : " !"
            return group.pillLabel + suffix
        }.joined(separator: " → ")
    }
}

/// Resolves the richest available conversation history for a session drawer.
enum SessionHistoryMessages {
    static func resolve(
        session: SessionSnapshot,
        transcriptMessages: [ChatMessage] = []
    ) -> [ChatMessage] {
        var result: [ChatMessage]
        if transcriptMessages.count >= max(session.messageHistory.count, session.recentMessages.count),
           !transcriptMessages.isEmpty {
            result = transcriptMessages
        } else if session.messageHistory.count >= session.recentMessages.count,
                  !session.messageHistory.isEmpty {
            result = session.messageHistory
        } else {
            result = session.recentMessages
        }

        // Ensure the latest live prompt / reply is never missing when a transcript
        // hasn't flushed yet or a hook-only session only populated scalar fields.
        if result.isEmpty {
            if let prompt = session.lastUserPrompt, !prompt.isEmpty {
                result.append(ChatMessage(isUser: true, text: prompt))
            }
            if let reply = session.lastAssistantMessage, !reply.isEmpty {
                result.append(ChatMessage(isUser: false, text: reply))
            }
        } else if let reply = session.lastAssistantMessage, !reply.isEmpty,
                  let lastAssistant = result.last(where: { !$0.isUser }),
                  lastAssistant.text != reply {
            result.append(ChatMessage(isUser: false, text: reply))
        } else if let reply = session.lastAssistantMessage, !reply.isEmpty,
                  !result.contains(where: { !$0.isUser }) {
            result.append(ChatMessage(isUser: false, text: reply))
        }

        return result
    }

    /// Reads up to `limit` messages from a local transcript file off the main thread.
    static func loadFromTranscript(
        path: String?,
        source: String,
        isRemote: Bool,
        limit: Int = 16
    ) async -> [ChatMessage] {
        guard !isRemote, let path, !path.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            if source == "cursor" || source == "cursor-cli" {
                return CursorDiscovery.readRecentFromCursorTranscript(path: path, limit: limit).1
            } else if source == "codex" {
                return CodexDiscovery.readRecentFromCodexTranscript(path: path, limit: limit).1
            } else {
                return ClaudeDiscovery.readRecentFromTranscript(path: path, limit: limit).1
            }
        }.value
    }
}

/// Inline expandable drawer rendered inside `SessionCard` showing the session's
/// recent tool-call trajectory (`Read → Grep → Edit × 3 → Bash`) and full
/// uncapped Markdown reply history.
struct SessionHistoryDrawerView: View {
    enum Tab: String {
        case tools
        case replies
    }

    let session: SessionSnapshot
    let fontSize: CGFloat
    let selectedTab: Tab
    let onSelectTab: (Tab) -> Void
    @ObservedObject private var l10n = L10n.shared
    @State private var loadedTranscriptMessages: [ChatMessage] = []
    @State private var copiedMessageId: UUID?

    private var messages: [ChatMessage] {
        SessionHistoryMessages.resolve(
            session: session,
            transcriptMessages: loadedTranscriptMessages
        )
    }

    private var trajectoryGroups: [ToolTrajectoryGroup] {
        ToolTrajectoryBuilder.summarize(session.toolHistory)
    }

    private var failureCount: Int {
        session.toolHistory.reduce(0) { $0 + ($1.success ? 0 : 1) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            drawerHeader

            switch selectedTab {
            case .tools:
                toolsContent
            case .replies:
                repliesContent
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ObsidianPaper.paperPrimary)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(ObsidianPaper.paperHairline, lineWidth: 0.75)
                )
        )
        .task(id: "\(session.transcriptPath ?? "")-\(session.lastActivity.timeIntervalSince1970)") {
            let loaded = await SessionHistoryMessages.loadFromTranscript(
                path: session.transcriptPath,
                source: session.source,
                isRemote: session.isRemote,
                limit: 16
            )
            if !loaded.isEmpty {
                loadedTranscriptMessages = loaded
            }
        }
    }

    // MARK: Header

    private var drawerHeader: some View {
        HStack(spacing: 6) {
            tabPill(
                tab: .tools,
                icon: "wrench.and.screwdriver",
                title: l10n["history_drawer_tools"],
                count: session.toolHistory.count
            )
            tabPill(
                tab: .replies,
                icon: "text.bubble",
                title: l10n["history_drawer_replies"],
                count: messages.count
            )

            Spacer(minLength: 4)

            if selectedTab == .tools {
                if failureCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10))
                        Text(String(format: l10n["history_drawer_failures"], failureCount))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(ObsidianPaper.dangerRed)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(ObsidianPaper.dangerRed.opacity(0.16)))
                }
                if session.totalToolCallCount > session.toolHistory.count {
                    Text(String(format: l10n["history_drawer_showing_recent"], session.toolHistory.count, session.totalToolCallCount))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ObsidianPaper.inkSecondary)
                }
            }
        }
    }

    private func tabPill(tab: Tab, icon: String, title: String, count: Int) -> some View {
        let active = selectedTab == tab
        return Button {
            withAnimation(NotchAnimation.micro) {
                onSelectTab(tab)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: max(9.5, fontSize - 1), weight: active ? .semibold : .medium))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 0.5)
                        .background(
                            active ? ObsidianPaper.paperPrimary.opacity(0.18) : ObsidianPaper.inkPrimary.opacity(0.08),
                            in: Capsule()
                        )
                }
            }
            .foregroundStyle(active ? ObsidianPaper.paperPrimary : ObsidianPaper.inkSecondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(
                Capsule().fill(active ? ObsidianPaper.inkPrimary : ObsidianPaper.inkPrimary.opacity(0.04))
            )
            .overlay(
                Capsule().strokeBorder(ObsidianPaper.inkPrimary.opacity(active ? 0.16 : 0.06), lineWidth: 0.75)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: Tools Tab

    @ViewBuilder
    private var toolsContent: some View {
        if session.toolHistory.isEmpty {
            Text(l10n["history_drawer_no_tools"])
                .font(.system(size: max(10, fontSize - 0.5)))
                .foregroundStyle(ObsidianPaper.inkSecondary)
                .padding(.vertical, 4)
        } else {
            // Run-length trajectory summary strip: Read → Grep → Edit ×3 → Bash
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(trajectoryGroups.enumerated()), id: \.element.id) { idx, group in
                        if idx > 0 {
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(ObsidianPaper.inkSecondary)
                        }
                        trajectoryPill(group)
                    }
                }
                .padding(.vertical, 1)
            }

            Divider().overlay(ObsidianPaper.paperHairline)

            // Chronological step timeline (capped height so card stays inside panel)
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(session.toolHistory.enumerated()), id: \.element.id) { idx, entry in
                        toolStepRow(index: idx + 1, entry: entry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 1)
            }
            .frame(maxHeight: 190)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func trajectoryPill(_ group: ToolTrajectoryGroup) -> some View {
        let accent = group.allSucceeded
            ? toolTint(for: group.tool)
            : ObsidianPaper.dangerRed
        return HStack(spacing: 3) {
            Circle()
                .fill(group.allSucceeded ? ObsidianPaper.statusGreen : ObsidianPaper.dangerRed)
                .frame(width: 4.5, height: 4.5)
            Text(group.pillLabel)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .fill(accent.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .strokeBorder(accent.opacity(0.24), lineWidth: 0.6)
                )
        )
        .help(group.latestDescription ?? group.pillLabel)
    }

    private func toolStepRow(index: Int, entry: ToolHistoryEntry) -> some View {
        let tint = entry.success ? toolTint(for: entry.tool) : ObsidianPaper.dangerRed
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: "%02d", index))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(ObsidianPaper.inkSecondary)
                .frame(width: 15, alignment: .trailing)

            Image(systemName: entry.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(entry.success
                    ? ObsidianPaper.statusGreen.opacity(0.9)
                    : ObsidianPaper.dangerRed)

            Text(entry.tool)
                .font(.system(size: max(9.5, fontSize - 1), weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .fixedSize()

            if let agentType = entry.agentType, !agentType.isEmpty {
                Text(agentType)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(ObsidianPaper.precisionBlue)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 3).fill(ObsidianPaper.precisionBlue.opacity(0.18)))
                    .lineLimit(1)
            }

            if let desc = entry.description, !desc.isEmpty {
                Text(desc)
                    .font(.system(size: max(9.5, fontSize - 1), design: .monospaced))
                    .foregroundStyle(ObsidianPaper.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(desc)
            }

            Spacer(minLength: 4)

            Text(Self.shortTimeFormatter.string(from: entry.timestamp))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(ObsidianPaper.inkSecondary)
                .fixedSize()
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(entry.success ? Color.clear : ObsidianPaper.dangerRed.opacity(0.08))
        )
    }

    // MARK: Replies Tab

    @ViewBuilder
    private var repliesContent: some View {
        if messages.isEmpty {
            Text(l10n["history_drawer_no_replies"])
                .font(.system(size: max(10, fontSize - 0.5)))
                .foregroundStyle(ObsidianPaper.inkSecondary)
                .padding(.vertical, 4)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(messages) { msg in
                        replyRow(msg)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 240)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func replyRow(_ msg: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: msg.isUser ? "person.fill" : "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(msg.isUser
                        ? ObsidianPaper.precisionBlue
                        : ObsidianPaper.statusGreen)
                Text(msg.isUser ? l10n["history_drawer_role_you"] : session.sourceLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ObsidianPaper.inkSecondary)
                Spacer(minLength: 4)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(msg.text, forType: .string)
                    copiedMessageId = msg.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        if copiedMessageId == msg.id { copiedMessageId = nil }
                    }
                } label: {
                    Image(systemName: copiedMessageId == msg.id ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10))
                        .foregroundStyle(copiedMessageId == msg.id ? ObsidianPaper.statusGreen : ObsidianPaper.inkSecondary)
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(l10n["history_drawer_copy_reply"])
            }

            if msg.isUser {
                Text(msg.text)
                    .font(.system(size: fontSize))
                    .foregroundStyle(ObsidianPaper.inkPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                AssistantReplyText(
                    text: msg.text,
                    fontSize: fontSize,
                    lineLimit: nil,
                    isCompletionReply: false
                )
                .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(msg.isUser
                    ? ObsidianPaper.precisionBlue.opacity(0.08)
                    : ObsidianPaper.inkPrimary.opacity(0.04))
        )
    }

    private func toolTint(for tool: String) -> Color {
        let lower = tool.lowercased()
        if lower.contains("edit") || lower.contains("write") || lower.contains("patch") {
            return ObsidianPaper.signalInk
        }
        if lower.contains("bash") || lower.contains("shell") || lower.contains("exec") || lower.contains("command") {
            return ObsidianPaper.precisionBlue
        }
        if lower.contains("read") || lower.contains("grep") || lower.contains("glob") || lower.contains("search") {
            return ObsidianPaper.statusGreen
        }
        if lower.contains("agent") || lower.contains("task") {
            return ObsidianPaper.inkPrimary
        }
        return ObsidianPaper.inkSecondary
    }

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

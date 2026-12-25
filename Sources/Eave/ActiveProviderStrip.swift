import EaveCore
import SwiftUI

// MARK: - Collapsed Active Provider Strip

struct ActiveProviderMember: Identifiable, Equatable {
    let id: String
    let source: String
    let status: AgentStatus
    let projectName: String
}

/// Pure selector picking up to `maxVisible` active sessions for the collapsed
/// bar's provider strip, ordered by urgency then recency.
enum ActiveProviderSelection {
    static let defaultMaxVisible = 3

    static func select(
        from sessions: [String: SessionSnapshot],
        maxVisible: Int = defaultMaxVisible
    ) -> (members: [ActiveProviderMember], overflow: Int) {
        let active = sessions.compactMap { (id, snap) -> (member: ActiveProviderMember, priority: Int, lastActivity: Date)? in
            guard snap.status != .idle else { return nil }
            let priority: Int
            switch snap.status {
            case .waitingApproval: priority = 0
            case .waitingQuestion: priority = 1
            case .running: priority = 2
            case .processing: priority = 3
            case .idle: priority = 4
            }
            let member = ActiveProviderMember(
                id: id,
                source: snap.mascotSource,
                status: snap.status,
                projectName: snap.displayName
            )
            return (member, priority, snap.lastActivity)
        }
        .sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            if lhs.lastActivity != rhs.lastActivity { return lhs.lastActivity > rhs.lastActivity }
            return lhs.member.id < rhs.member.id
        }

        let cap = max(1, maxVisible)
        let visible = Array(active.prefix(cap).map(\.member))
        let overflow = max(0, active.count - visible.count)
        return (visible, overflow)
    }
}

/// Provider marks in the collapsed island, ordered by urgency and recency.
struct ActiveProviderStripView: View {
    let members: [ActiveProviderMember]
    let overflow: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(members) { member in
                ProviderMark(source: member.source, size: 12, color: ObsidianPaper.shellTextPrimary)
            }
            if overflow > 0 {
                Text("+\(overflow)")
                    .font(ObsidianPaper.label)
                    .monospacedDigit()
                    .foregroundStyle(ObsidianPaper.shellTextMuted)
            }
        }
        .help(members.map { "\($0.projectName) (\($0.source))" }.joined(separator: " · "))
    }
}

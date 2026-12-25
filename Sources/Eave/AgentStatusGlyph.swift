import SwiftUI
import EaveCore

struct AgentStatusGlyph: View {
    var color: Color
    var size: CGFloat = 7
    var pulses = false
    @ObservedObject private var gate = PanelActivityGate.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.mascotSpeed) private var speed = SettingsDefaults.mascotSpeed

    var body: some View {
        if pulses && gate.animationsActive && !reduceMotion && speed > 0 {
            FrameClock(interval: 0.1) { time in
                dot.opacity(0.84 + 0.16 * cos(time * Double(speed) / 20))
            }
        } else {
            dot
        }
    }

    private var dot: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct AgentActivityBars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var gate = PanelActivityGate.shared
    @AppStorage(SettingsKey.mascotSpeed) private var speed = SettingsDefaults.mascotSpeed
    var color = ObsidianPaper.precisionBlue
    var alwaysVisible = false

    var body: some View {
        if reduceMotion || !gate.isAwake || (!alwaysVisible && !gate.animationsActive) || speed == 0 {
            bars(phase: 0)
        } else {
            FrameClock(interval: 0.1) { time in
                bars(phase: time * Double(speed) * 0.07)
            }
        }
    }

    private func bars(phase: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<3) { index in
                let height = 7 + 3 * sin(phase + Double(index) * 1.3)
                Capsule().fill(color).frame(width: 2, height: height)
            }
        }
        .frame(width: 10, height: 12)
        .accessibilityHidden(true)
    }
}

struct ProviderMark: View {
    let source: String
    var size: CGFloat = 16
    var color = ObsidianPaper.inkSecondary

    private var symbol: String {
        switch source {
        case "claude", "claude-code": return "sun.max"
        case "codex": return "terminal"
        case "kiro": return "command"
        case "cursor", "cursor-cli": return "cursorarrow"
        case "gemini": return "sparkle"
        default: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: max(10, size * 0.77), weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct SessionActivityGlyph: View {
    let status: SessionCardStatus

    var body: some View {
        if status == .working || status == .thinking {
            AgentActivityBars()
        } else {
            AgentStatusGlyph(color: status == .needsYou ? ObsidianPaper.signalOrange : status.color)
                .frame(width: 10)
        }
    }
}

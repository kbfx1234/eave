import AppKit
import SwiftUI
import XCTest
@testable import Eave
import EaveCore

final class QuotaChipLayoutTests: XCTestCase {
    private let notch: CGFloat = 185

    private func width(standby: Bool = false, hasNotch: Bool = true, screenWidth: CGFloat = 1512,
                       prehover: Bool = false) -> CGFloat {
        NotchWidthMetrics.collapsedWidth(clearance: notch, screenWidth: screenWidth, hasNotch: hasNotch,
                                         isStandby: standby, prehover: prehover)
    }

    func testChipLeavesEqualRoomOnBothSidesOfTheNotch() {
        XCTAssertEqual((width() - notch) / 2, 83)
    }

    func testStandbyKeepsRoomForIdleAndTheCount() {
        XCTAssertEqual((width(standby: true) - notch) / 2, 64)
    }

    func testPrehoverWidensTheBarByTheConfiguredAmount() {
        XCTAssertEqual(width(prehover: true) - width(), NotchHoverInteraction.prehoverWidthDelta)
    }

    func testChipFitsOnAnExternalScreen() {
        XCTAssertEqual(width(hasNotch: false), notch + 36)
    }

    func testExternalBarStopsAtTheScreenMargin() {
        XCTAssertEqual(width(hasNotch: false, screenWidth: 245), 205)
    }

    func testWideNotchReserveStopsAtThePanelWindow() {
        XCTAssertEqual(NotchWidthMetrics.collapsedWidth(clearance: 560, screenWidth: 1500, hasNotch: true,
                                                        isStandby: false, prehover: true), 620)
    }

    // MARK: - Chip content

    func testLongModelNameIsCutShortOnTheChip() {
        let l10n = L10n.shared
        let long = ClaudeQuotaLimit(kind: .weeklyScoped, percent: 48, scopeLabel: "Claude Fable 5 Extended")
        let label = QuotaChip.label(for: long, l10n: l10n)
        XCTAssertEqual(label, "Claude…")
        XCTAssertLessThanOrEqual(label.count, QuotaChip.maxLabelLength)
        // Short labels are untouched.
        XCTAssertEqual(QuotaChip.label(for: ClaudeQuotaLimit(kind: .weeklyScoped, percent: 1, scopeLabel: "Fable"), l10n: l10n), "Fable")
        XCTAssertEqual(QuotaChip.label(for: ClaudeQuotaLimit(kind: .session, percent: 1), l10n: l10n), "5h")
    }

    func testPaceIsAvailableInTheQuotaTooltip() {
        let now = Date()
        let limit = ClaudeQuotaLimit(kind: .session, percent: 79, resetsAt: now.addingTimeInterval(3 * 3600))
        let snapshot = ClaudeQuotaSnapshot(limits: [limit], fetchedAt: now)
        let pace = limit.pace(now: now)!
        XCTAssertTrue(UsageFooterText.limitsTooltip(snapshot, stale: false, usage: nil, l10n: .shared, now: now)
            .contains(QuotaStyle.paceSentence(pace, l10n: .shared)))
    }

    @MainActor
    func testRenderedChipClearsTheNotchAndStaysInsideTheWindow() throws {
        let cases: [(mode: ClaudeQuotaChipMode, label: String?, working: Bool, toolStatus: Bool)] = [
            (.auto, "Fable", false, false),
            (.auto, "Fable", true, true),
            (.weeklyScoped, "Fable", false, true),
            // A long server-provided model name used to push the bar's left
            // end past the window, mascot and all.
            (.weeklyScoped, "Claude Fable 5 Extended Thinking", false, false),
            (.weeklyScoped, "Claude Fable 5 Extended Thinking", true, true),
        ]
        for c in cases {
            let g = try renderedGeometry(mode: c.mode, scopeLabel: c.label, working: c.working, toolStatus: c.toolStatus)
            let name = "\(c.mode) \(c.label ?? "-") working=\(c.working) toolStatus=\(c.toolStatus)"
            XCTAssertGreaterThan(g.barLeft, 0, "\(name): the bar runs past the panel window")
            XCTAssertFalse(g.drawsUnderNotch, "\(name): the chip reaches under the notch")
        }
    }

    /// Read both wings around the physical notch from the hosted view.
    @MainActor
    private func renderedGeometry(
        mode: ClaudeQuotaChipMode, scopeLabel: String?, working: Bool, toolStatus: Bool
    ) throws -> (barLeft: CGFloat, drawsUnderNotch: Bool) {
        _ = NSApplication.shared
        // The panel's @AppStorage reads this suite; the AppState's monitor
        // keeps reading the (disabled) standard defaults, so nothing fetches.
        let suiteName = "QuotaChipLayoutTests"
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        suite.removePersistentDomain(forName: suiteName)
        defer { suite.removePersistentDomain(forName: suiteName) }
        suite.set(true, forKey: SettingsKey.showClaudeQuota)
        suite.set(mode.rawValue, forKey: SettingsKey.claudeQuotaChip)
        suite.set(toolStatus, forKey: SettingsKey.showToolStatus)
        PanelActivityGate.shared.setPanelVisible(false)
        defer { PanelActivityGate.shared.setPanelVisible(true) }

        let state = AppState()
        var session = SessionSnapshot()
        session.source = "claude"
        session.cwd = "/Users/dev/code/web-app"
        session.status = working ? .running : .idle
        state.sessions = ["s1": session]
        state.activeSessionId = "s1"
        state.refreshDerivedState()
        let now = Date()
        state.claudeQuota.applyPreview(ClaudeQuotaSnapshot(limits: [
            ClaudeQuotaLimit(kind: .session, percent: 8, resetsAt: now.addingTimeInterval(4 * 3600)),
            ClaudeQuotaLimit(kind: .weeklyAll, percent: 20, resetsAt: now.addingTimeInterval(86_400)),
            ClaudeQuotaLimit(kind: .weeklyScoped, percent: 100, severity: "critical",
                             resetsAt: now.addingTimeInterval(86_400), scopeLabel: scopeLabel),
        ], fetchedAt: now))

        let windowWidth: CGFloat = 620, height: CGFloat = 64
        let view = NotchPanelView(appState: state, hasNotch: true, notchHeight: 32, notchW: notch, screenWidth: 1512)
            .defaultAppStorage(suite)
            .background(Color(red: 1, green: 0, blue: 0))
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: windowWidth, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil }
        // Let SwiftUI place the wings before sampling the notch gap.
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let image = try XCTUnwrap(rep.cgImage)
        let w = image.width, h = image.height
        let scale = CGFloat(w) / windowWidth
        let context = try XCTUnwrap(CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        func rgb(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let p = px + (y * w + x) * 4
            return (Int(p[0]), Int(p[1]), Int(p[2]))
        }
        func isBackdrop(_ c: (Int, Int, Int)) -> Bool { c.0 > 200 && c.1 < 60 && c.2 < 60 }
        func isBlack(_ c: (Int, Int, Int)) -> Bool { c.0 < 12 && c.1 < 12 && c.2 < 12 }
        let barRows = 0..<Int(32 * scale)
        let mid = Int(16 * scale)
        let left = try XCTUnwrap((0..<w).first { !isBackdrop(rgb($0, mid)) }, "no bar rendered")
        let halfNotch = Int(notch * scale / 2)
        let gap = (w / 2 - halfNotch + 2)..<(w / 2 + halfNotch - 2)
        let drawsUnderNotch = gap.contains { x in
            barRows.contains { y in
                let color = rgb(x, y)
                return !isBlack(color) && !isBackdrop(color)
            }
        }
        return (CGFloat(left) / scale, drawsUnderNotch)
    }
}

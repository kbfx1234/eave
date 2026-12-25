import XCTest
@testable import Eave

@MainActor
final class PanelActivityGateTests: XCTestCase {
    func testShouldAnimateOnlyWhenVisibleAndAwake() {
        XCTAssertTrue(PanelActivityGate.shouldAnimate(isVisible: true, isAwake: true))
        XCTAssertFalse(PanelActivityGate.shouldAnimate(isVisible: false, isAwake: true))
        XCTAssertFalse(PanelActivityGate.shouldAnimate(isVisible: true, isAwake: false))
        XCTAssertFalse(PanelActivityGate.shouldAnimate(isVisible: false, isAwake: false))
    }

    func testHidingPanelStopsAnimationsWithoutBumpingEpoch() {
        let gate = PanelActivityGate.shared
        gate.setPanelVisible(true)
        let baseEpoch = gate.epoch

        gate.setPanelVisible(false)
        XCTAssertFalse(gate.animationsActive)
        // Hiding must not re-anchor — only re-showing/waking does.
        XCTAssertEqual(gate.epoch, baseEpoch)
    }

    func testReShowingPanelBumpsEpochToReAnchorSchedules() {
        let gate = PanelActivityGate.shared
        gate.setPanelVisible(false)
        let hiddenEpoch = gate.epoch

        gate.setPanelVisible(true)
        XCTAssertTrue(gate.animationsActive)
        XCTAssertEqual(gate.epoch, hiddenEpoch + 1)
    }

    func testRepeatedSameVisibilityIsIdempotent() {
        let gate = PanelActivityGate.shared
        gate.setPanelVisible(true)
        let epoch = gate.epoch
        gate.setPanelVisible(true)
        XCTAssertEqual(gate.epoch, epoch)
    }

    /// #299 — a live TimelineView keeps SwiftUI's update machinery on a display
    /// link and re-runs the panel's whole layout pass every cycle, which is the
    /// bulk of the idle CPU baseline. A collapsed island with nothing running
    /// holds a static frame instead.
    func testSettledIslandStopsAnimationsEvenWhileVisibleAndAwake() {
        XCTAssertFalse(
            PanelActivityGate.shouldAnimate(isVisible: true, isAwake: true, isIdleSettled: true)
        )
        XCTAssertTrue(
            PanelActivityGate.shouldAnimate(isVisible: true, isAwake: true, isIdleSettled: false)
        )
    }

    func testLeavingTheSettledStateReAnchorsSchedules() {
        let gate = PanelActivityGate.shared
        gate.setPanelVisible(true)
        gate.setIdleSettled(true)
        XCTAssertFalse(gate.animationsActive)
        let settledEpoch = gate.epoch

        gate.setIdleSettled(false)
        XCTAssertTrue(gate.animationsActive)
        XCTAssertEqual(
            gate.epoch,
            settledEpoch + 1,
            "resuming must re-anchor, or SwiftUI replays every tick missed while settled"
        )
    }

    func testReduceMotionHoldsTheIslandStill() {
        XCTAssertFalse(PanelActivityGate.shouldAnimate(isVisible: true, isAwake: true, reduceMotion: true))
        let gate = PanelActivityGate.shared
        gate.setPanelVisible(true)
        gate.setIdleSettled(false)
        defer { gate.setReduceMotion(false) }
        gate.setReduceMotion(true)
        XCTAssertFalse(gate.animationsActive)
        let stillEpoch = gate.epoch
        gate.setReduceMotion(false)
        XCTAssertTrue(gate.animationsActive)
        XCTAssertEqual(gate.epoch, stillEpoch + 1, "resuming must re-anchor the schedules")
    }

    func testSettlingDoesNotReAnchor() {
        let gate = PanelActivityGate.shared
        gate.setIdleSettled(false)
        let epoch = gate.epoch
        gate.setIdleSettled(true)
        XCTAssertEqual(gate.epoch, epoch)
        gate.setIdleSettled(false)
    }
}

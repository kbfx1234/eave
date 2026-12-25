import AppKit
import SwiftUI

/// Central gate that decides whether the island's continuous motion (activity
/// bars, status pulses) should run, and whether the Mac is awake at all.
///
/// Left unchecked, a hidden or occluded panel keeps redrawing forever and pins
/// a CPU core (issue #225). `animationsActive` is false while the panel is
/// hidden or the machine is asleep, so views render a static frame instead of
/// looping.
@MainActor
final class PanelActivityGate: ObservableObject {
    static let shared = PanelActivityGate()

    /// Bumped whenever animations resume (wake, panel re-shown, island no
    /// longer settled). FrameClock re-anchors itself, so no view reads this.
    @Published private(set) var epoch: Int = 0

    /// True while the panel window is on-screen / not occluded.
    @Published private(set) var isPanelVisible: Bool = true

    /// True while the display/system is awake.
    @Published private(set) var isAwake: Bool = true

    /// True when the island is collapsed and every session is idle — nothing is
    /// happening in the ~20pt strip.
    @Published private(set) var isIdleSettled: Bool = false

    /// System Settings › Accessibility › Display › Reduce motion. Read in
    /// `start()`, so a test process (which never starts the gate) keeps
    /// animating whatever the machine running it is set to.
    @Published private(set) var reduceMotion: Bool = false

    /// Whether continuous animations should run right now.
    var animationsActive: Bool {
        Self.shouldAnimate(isVisible: isPanelVisible, isAwake: isAwake, isIdleSettled: isIdleSettled,
                           reduceMotion: reduceMotion)
    }

    private var observers: [NSObjectProtocol] = []

    private init() {}

    /// Pure decision used by `animationsActive` and unit tests. Animations only
    /// run while the panel is visible *and* the machine is awake — there is no
    /// point burning frames behind a hidden panel or during sleep.
    ///
    /// The third condition is the expensive one. A live `TimelineView` does not
    /// merely run its own schedule: it keeps SwiftUI's update machinery on a
    /// display link, and every cycle re-runs the whole panel's layout pass. That
    /// measured at ~7.6% CPU forever on an idle Mac, against ~2% with no live
    /// timeline — and *slowing* the schedule barely helped (4 fps still cost
    /// ~6.2%), because the cost is per display cycle, not per drawn frame.
    /// So when the island is collapsed and nothing is running, it holds a static
    /// frame instead. Any state change — a session waking, the panel expanding
    /// on hover — re-enables it immediately. (#299)
    ///
    /// (A TimelineView whose entries are under about a quarter second apart
    /// updates on every display frame, whatever its schedule says. Continuous
    /// motion has since moved to FrameClock, which updates the island 20 times a
    /// second however many things move (#381); a settled island still runs no
    /// clock at all.)
    ///
    /// With Reduce Motion on, the indicators hold still instead of looping
    /// forever next to whatever the user is reading.
    static func shouldAnimate(isVisible: Bool, isAwake: Bool, isIdleSettled: Bool = false,
                              reduceMotion: Bool = false) -> Bool {
        isVisible && isAwake && !isIdleSettled && !reduceMotion
    }

    /// Begin observing system sleep/wake and the Reduce Motion setting. Idempotent.
    func start() {
        guard observers.isEmpty else { return }
        let wsCenter = NSWorkspace.shared.notificationCenter

        let sleepNames: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
        ]
        let wakeNames: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
        ]

        for name in sleepNames {
            observers.append(wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.setAwake(false) }
            })
        }
        for name in wakeNames {
            observers.append(wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.setAwake(true) }
            })
        }

        setReduceMotion(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        observers.append(wsCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.setReduceMotion(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
        })
    }

    /// Follow the Reduce Motion setting. Turning it off re-anchors the
    /// schedules like any other resume.
    func setReduceMotion(_ reduce: Bool) {
        guard reduceMotion != reduce else { return }
        reduceMotion = reduce
        if !reduce { epoch &+= 1 }
    }

    /// Report the panel's current on-screen visibility (called from the
    /// window controller whenever it orders the panel in or out).
    func setPanelVisible(_ visible: Bool) {
        guard isPanelVisible != visible else { return }
        isPanelVisible = visible
        // Coming back on-screen behaves like a wake for the render layer:
        // re-anchor so we don't replay frames accumulated while hidden.
        if visible { epoch &+= 1 }
    }

    /// Report whether the island is collapsed with nothing running. Coming back
    /// out of that state re-anchors the schedules, exactly like a wake.
    func setIdleSettled(_ settled: Bool) {
        guard isIdleSettled != settled else { return }
        isIdleSettled = settled
        if !settled { epoch &+= 1 }
    }

    private func setAwake(_ awake: Bool) {
        guard isAwake != awake else { return }
        isAwake = awake
        // On wake, bump the epoch so schedules anchored to the old reference
        // date are discarded instead of catching up every missed periodic tick.
        if awake { epoch &+= 1 }
    }

    deinit {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in observers {
            wsCenter.removeObserver(observer)
        }
    }
}

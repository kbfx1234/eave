import AppKit
import EaveCore

extension UserDefaults {
    @objc dynamic var hideWhenNoSession: Bool {
        bool(forKey: SettingsKey.hideWhenNoSession)
    }
}

@MainActor
final class StatusItemController: NSObject {
    static let shared = StatusItemController()

    private var statusItem: NSStatusItem?
    private var observation: NSKeyValueObservation?
    private lazy var menu: NSMenu = makeMenu()

    func startObserving() {
        syncVisibility()
        observation = UserDefaults.standard.observe(
            \.hideWhenNoSession, options: [.new]
        ) { [weak self] _, _ in
            Task { @MainActor in self?.syncVisibility() }
        }
    }

    private func syncVisibility() {
        if SettingsManager.shared.hideWhenNoSession {
            showStatusItem()
        } else {
            hideStatusItem()
        }
    }

    private func showStatusItem() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item.button {
                button.image = Self.menuBarIcon()
                button.imageScaling = .scaleProportionallyDown
                button.toolTip = AppIdentity.displayName
            }
            item.menu = menu
            statusItem = item
        }
    }

    /// Menu-bar art is a *template* image by macOS convention (#313): alpha-only
    /// artwork that AppKit tints itself, so it tracks light/dark, the menu bar's
    /// own tint over a wallpaper, and the pressed/highlighted state. The
    /// full-colour app icon can do none of that and reads as a foreign sticker
    /// next to every system item.
    ///
    /// Monochrome silhouette of the Eave mark: an overhanging eave with a single
    /// knocked-out beacon dot above a crisp `>_` terminal prompt, tuned for 18pt.
    static func menuBarIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current else { return false }
            NSColor.black.setFill()
            NSColor.black.setStroke()

            // Top overhanging eave (AppKit coordinates: y = 0 is bottom)
            let eave = NSBezierPath()
            eave.move(to: NSPoint(x: 2.0, y: 15.6))
            eave.line(to: NSPoint(x: 16.0, y: 15.6))
            eave.appendArc(from: NSPoint(x: 14.8, y: 9.8), to: NSPoint(x: 3.2, y: 9.8), radius: 2.0)
            eave.appendArc(from: NSPoint(x: 3.2, y: 9.8), to: NSPoint(x: 2.0, y: 15.6), radius: 2.0)
            eave.close()
            eave.fill()

            // Knocked-out beacon dot on the right side of the eave
            ctx.saveGraphicsState()
            ctx.compositingOperation = .destinationOut
            let dot = CGFloat(2.4)
            NSBezierPath(ovalIn: NSRect(
                x: 11.4 - dot / 2,
                y: 12.6 - dot / 2,
                width: dot,
                height: dot
            )).fill()
            ctx.restoreGraphicsState()

            // Sheltered `>` chevron below the eave
            let chevron = NSBezierPath()
            chevron.lineWidth = 1.75
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            chevron.move(to: NSPoint(x: 4.5, y: 7.4))
            chevron.line(to: NSPoint(x: 7.5, y: 5.0))
            chevron.line(to: NSPoint(x: 4.5, y: 2.6))
            chevron.stroke()

            // Sheltered `_` underscore cursor
            let cursor = NSRect(x: 9.2, y: 2.0, width: 4.6, height: 1.75)
            NSBezierPath(roundedRect: cursor, xRadius: cursor.height / 2, yRadius: cursor.height / 2).fill()

            return true
        }
        image.isTemplate = true
        return image
    }

    private func hideStatusItem() {
        guard let statusItem else { return }
        NSStatusBar.system.removeStatusItem(statusItem)
        self.statusItem = nil
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self

        let toggleItem = NSMenuItem(
            title: L10n.shared["toggle_island"],
            action: #selector(toggleIsland),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let soundItem = NSMenuItem(
            title: L10n.shared["sound_enabled_menu"],
            action: #selector(toggleSound),
            keyEquivalent: ""
        )
        soundItem.target = self
        soundItem.tag = Self.soundItemTag
        menu.addItem(soundItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: L10n.shared["settings_ellipsis"],
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let onboardingItem = NSMenuItem(
            title: L10n.shared["onboarding_menu_item"],
            action: #selector(openOnboarding),
            keyEquivalent: ""
        )
        onboardingItem.target = self
        menu.addItem(onboardingItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: L10n.shared["quit"],
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private static let soundItemTag = 1001

    @objc private func toggleIsland() {
        Task { @MainActor in
            guard let delegate = NSApp.delegate as? AppDelegate else { return }
            let away = delegate.panelController?.isIslandAwayFromUser ?? false
            if delegate.appState.togglePanelFromShortcut(islandAway: away) != .collapsed {
                delegate.panelController?.bringIslandIntoSight()
            }
        }
    }

    @objc private func toggleSound() {
        let current = UserDefaults.standard.bool(forKey: SettingsKey.soundEnabled)
        UserDefaults.standard.set(!current, forKey: SettingsKey.soundEnabled)
    }

    @objc private func openSettings() {
        Task { @MainActor in
            SettingsWindowController.shared.show()
        }
    }

    @objc private func openOnboarding() {
        Task { @MainActor in
            OnboardingWindowController.shared.show(appState: SettingsWindowController.shared.appState)
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

extension StatusItemController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        if let soundItem = menu.item(withTag: Self.soundItemTag) {
            soundItem.state = UserDefaults.standard.bool(forKey: SettingsKey.soundEnabled) ? .on : .off
        }
    }
}

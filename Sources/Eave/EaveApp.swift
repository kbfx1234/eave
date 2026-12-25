import SwiftUI

@main
struct EaveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject private var l10n = L10n.shared

    var body: some Scene {
        Settings {
            SettingsView(appState: appDelegate.appState)
        }
        .commands {
            // Reuse the same window as the island and menu-bar settings actions.
            CommandGroup(replacing: .appSettings) {
                Button(l10n["settings_ellipsis"]) {
                    SettingsWindowController.shared.show()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

import SwiftUI
import EaveCore

/// The two choices of a move from the legacy app, shown on onboarding's first page
/// and at the top of Settings → Hooks. It only collects them.
struct LegacyMigrationCard: View {
    /// Names of the tools whose legacy hooks a switch would replace.
    let toolNames: [String]
    /// Offered only when there is something to import.
    let showsImport: Bool
    @Binding var importPreferences: Bool
    @Binding var switchHooks: Bool
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(l10n["legacy_migration_title"])
                    .font(.system(size: 12.5, weight: .semibold))
                Text(l10n["legacy_migration_desc"])
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if showsImport {
                choice("legacy_migration_import", detail: l10n["legacy_migration_import_desc"], isOn: $importPreferences)
            }
            if !toolNames.isEmpty {
                choice(
                    "legacy_migration_switch",
                    detail: String(format: l10n["legacy_migration_switch_desc"], toolNames.joined(separator: ", ")),
                    isOn: $switchHooks
                )
            }
            Text(l10n["legacy_migration_keep_folder"])
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(ObsidianPaper.signalOrange.opacity(0.6))
        )
    }

    private func choice(_ titleKey: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(l10n[titleKey])
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
    }
}

import SwiftUI

/// iCloud sync is a Monthlio Pro feature. Installs from before Pro keep
/// it free; everyone else sees the unlock row until they buy. The
/// container's CloudKit option is fixed at launch, so changes apply on
/// the next launch and the footer says so.
struct SyncSection: View {
    @Environment(ProStore.self) private var pro
    @Environment(LaunchState.self) private var launch
    /// Owned by SettingsView, which mirrors the preference again after the
    /// paywall or a grandfathering check turns sync on.
    @Binding var syncEnabled: Bool
    /// Opens the paywall for sync.
    var onUnlock: () -> Void
    /// What CloudKit has been doing; read in the body so the footer
    /// updates as imports and exports finish.
    private let syncStatus = SyncStatusMonitor.shared

    init(syncEnabled: Binding<Bool>, onUnlock: @escaping () -> Void) {
        _syncEnabled = syncEnabled
        self.onUnlock = onUnlock
    }

    var body: some View {
        let signedIn = ICloudAccount.shared.isSignedIn
        let canSync = pro.canSync
        Section {
            if canSync {
                Toggle("iCloud sync", isOn: $syncEnabled)
                    .onChange(of: syncEnabled) { _, enabled in
                        SyncPreference.setEnabled(enabled)
                        Haptics.selection()
                    }
            } else {
                ProLockedRow(title: "iCloud sync", systemImage: "icloud", action: onUnlock)
                    .accessibilityIdentifier("sync-unlock")
            }
        } header: {
            Text("Sync")
        } footer: {
            Text(footer(canSync: canSync, signedIn: signedIn))
        }
    }

    private func footer(canSync: Bool, signedIn: Bool) -> String {
        guard canSync else {
            return String(localized: "Monthlio Pro syncs your expenses privately through iCloud to your other devices. One-time purchase, no subscription.")
        }
        var lines: [String] = []
        let applied = launch.isCloudSyncEnabled
        if !signedIn {
            lines.append(String(localized: "Sign in to iCloud in the Settings app to sync across devices."))
        } else if syncEnabled, applied {
            // The last sync or the last failure comes first, so a sync
            // that never works is never described as working.
            if let status = syncStatus.summary() {
                lines.append(status)
            }
            if syncStatus.lastError == nil {
                lines.append(String(localized: "Your expenses sync privately through your iCloud account to your other devices."))
            }
        } else if syncEnabled, let failure = launch.cloudOpenFailure {
            lines.append(String(localized: "iCloud couldn't be opened when Monthlio launched (\(failure)), so this device is using its own copy of your data. Quit Monthlio from the app switcher and reopen it to try again."))
        } else if syncEnabled {
            lines.append(String(localized: "Quit Monthlio from the app switcher and reopen it to start syncing."))
        } else if applied {
            lines.append(String(localized: "Quit Monthlio from the app switcher and reopen it to stop syncing. Your data stays on this device."))
        } else {
            lines.append(String(localized: "Your data stays on this device."))
        }
        if pro.isGrandfathered, !pro.isEntitled {
            lines.append(String(localized: "Sync is free for you because you downloaded Monthlio before Pro existed."))
        }
        return lines.joined(separator: " ")
    }
}

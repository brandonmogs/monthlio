import SwiftUI

/// The app lock and its grace period: device settings, so they live in
/// `SyncPreference.standard` and never sync.
struct SecuritySection: View {
    @Environment(AppLockService.self) private var lock
    @AppStorage(DeviceSettings.lockGraceKey, store: SyncPreference.standard) private var lockGraceSeconds = DeviceSettings.LockGrace.default.rawValue
    /// What the toggle shows while the system prompt is up; without this
    /// the knob flips on, snaps off, prompts, flips on.
    @State private var pendingLock: Bool?

    var body: some View {
        Section {
            Toggle("Require \(lock.biometryName) to open", isOn: lockBinding)
                .disabled(!lock.canAuthenticate)
            if lock.isEnabled {
                Picker("Lock after", selection: graceBinding) {
                    ForEach(DeviceSettings.LockGrace.allCases) { grace in
                        Text(grace.title).tag(grace)
                    }
                }
            }
        } header: {
            Text("Security")
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        guard lock.canAuthenticate else {
            return String(localized: "Set up Face ID, Touch ID or a device passcode first.")
        }
        let grace = DeviceSettings.LockGrace(rawValue: lockGraceSeconds) ?? .default
        let lockLine = grace == .immediately
            ? String(localized: "Monthlio locks whenever you leave the app.")
            : String(localized: "Monthlio locks when you leave the app; coming back within \(grace.title) skips \(lock.biometryName).")
        return lockLine + " " + String(localized: "This setting stays on this device.")
    }

    private var lockBinding: Binding<Bool> {
        Binding(
            get: { pendingLock ?? lock.isEnabled },
            set: { enabled in
                pendingLock = enabled
                Task {
                    await setLock(enabled)
                    pendingLock = nil
                }
            }
        )
    }

    private func setLock(_ enabled: Bool) async {
        if enabled {
            guard await lock.verify(reason: String(localized: "Confirm to require \(lock.biometryName) when opening Monthlio")) else { return }
        }
        DeviceSettings.setLockEnabled(enabled)
        lock.isEnabled = enabled
        Haptics.selection()
    }

    private var graceBinding: Binding<DeviceSettings.LockGrace> {
        Binding(
            get: { DeviceSettings.LockGrace(rawValue: lockGraceSeconds) ?? .default },
            set: { grace in
                lockGraceSeconds = grace.rawValue
                lock.gracePeriod = grace.seconds
                Haptics.selection()
            }
        )
    }
}

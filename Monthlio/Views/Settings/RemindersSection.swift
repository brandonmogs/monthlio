import SwiftUI

/// The day-before reminder and its hour, and the Sunday-evening digest:
/// device settings, so they live in `SyncPreference.standard` and never
/// sync.
struct RemindersSection: View {
    @AppStorage(DeviceSettings.remindersEnabledKey, store: SyncPreference.standard) private var remindersEnabled = false
    @AppStorage(DeviceSettings.reminderHourKey, store: SyncPreference.standard) private var reminderHour = DeviceSettings.defaultReminderHour
    @AppStorage(DeviceSettings.weeklyDigestKey, store: SyncPreference.standard) private var weeklyDigest = false
    @State private var notificationsDenied = false
    /// What a toggle shows while the system prompt is up; without this
    /// the knob flips on, snaps off, prompts, flips on.
    @State private var pendingReminders: Bool?
    @State private var pendingDigest: Bool?

    var body: some View {
        Section {
            Toggle("Remind me the day before a charge", isOn: notificationsBinding)
                .task { await NotificationScheduler.shared.refreshAuthorization() }
            if remindersEnabled {
                Picker("Remind me at", selection: $reminderHour) {
                    ForEach(DeviceSettings.reminderHours, id: \.self) { hour in
                        Text(DeviceSettings.hourLabel(hour)).tag(hour)
                    }
                }
            }
            Toggle("A look at the week ahead", isOn: digestBinding)
                .accessibilityIdentifier("reminders-digest")
            if remindersDenied {
                NotificationsDeniedFooter(message: "Notifications are turned off for Monthlio, so reminders can't be delivered.")
            }
        } header: {
            Text("Reminders")
        } footer: {
            Text("A local notification at \(DeviceSettings.hourLabel(reminderHour)) the day before each upcoming charge, and on Sunday evenings how many charges the coming week holds and what they add up to. Nothing leaves your device, and these settings stay on it.")
        }
        .clearsNotificationsDenied($notificationsDenied)
    }

    /// Reminders are on here but the system permission is missing: either
    /// the request was just refused or it was revoked in the Settings app.
    private var remindersDenied: Bool {
        notificationsDenied || ((remindersEnabled || weeklyDigest) && NotificationScheduler.shared.authorization == .denied)
    }

    private var notificationsBinding: Binding<Bool> {
        Binding(
            get: { pendingReminders ?? remindersEnabled },
            set: { enabled in
                pendingReminders = enabled
                Task {
                    remindersEnabled = await turn(enabled)
                    pendingReminders = nil
                }
            }
        )
    }

    private var digestBinding: Binding<Bool> {
        Binding(
            get: { pendingDigest ?? weeklyDigest },
            set: { enabled in
                pendingDigest = enabled
                Task {
                    weeklyDigest = await turn(enabled)
                    pendingDigest = nil
                }
            }
        )
    }

    /// Turning a notification on asks for the permission; what it returns
    /// is what the setting becomes.
    private func turn(_ enabled: Bool) async -> Bool {
        var result = false
        if enabled {
            result = await NotificationScheduler.shared.requestAuthorization()
            notificationsDenied = !result
        } else {
            notificationsDenied = false
        }
        Haptics.selection()
        return result
    }
}

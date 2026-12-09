import SwiftUI

/// The day-before reminder and its hour: device settings, so they live in
/// `SyncPreference.standard` and never sync.
struct RemindersSection: View {
    @AppStorage(DeviceSettings.remindersEnabledKey, store: SyncPreference.standard) private var remindersEnabled = false
    @AppStorage(DeviceSettings.reminderHourKey, store: SyncPreference.standard) private var reminderHour = DeviceSettings.defaultReminderHour
    @State private var notificationsDenied = false
    /// What the toggle shows while the system prompt is up; without this
    /// the knob flips on, snaps off, prompts, flips on.
    @State private var pendingReminders: Bool?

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
            if remindersDenied {
                NotificationsDeniedFooter(message: "Notifications are turned off for Monthlio, so reminders can't be delivered.")
            }
        } header: {
            Text("Reminders")
        } footer: {
            Text("A local notification at \(DeviceSettings.hourLabel(reminderHour)) the day before each upcoming charge. Nothing leaves your device, and this setting stays on it.")
        }
        .clearsNotificationsDenied($notificationsDenied)
    }

    /// Reminders are on here but the system permission is missing: either
    /// the request was just refused or it was revoked in the Settings app.
    private var remindersDenied: Bool {
        notificationsDenied || (remindersEnabled && NotificationScheduler.shared.authorization == .denied)
    }

    private var notificationsBinding: Binding<Bool> {
        Binding(
            get: { pendingReminders ?? remindersEnabled },
            set: { enabled in
                pendingReminders = enabled
                Task {
                    await setNotifications(enabled)
                    pendingReminders = nil
                }
            }
        )
    }

    private func setNotifications(_ enabled: Bool) async {
        if enabled {
            let granted = await NotificationScheduler.shared.requestAuthorization()
            remindersEnabled = granted
            notificationsDenied = !granted
        } else {
            remindersEnabled = false
            notificationsDenied = false
        }
        Haptics.selection()
    }
}

import Foundation

/// Settings that belong to this device and never sync. The app lock depends
/// on this device's passcode and biometrics, and reminders are local
/// notifications, one set per device. Both used to live on the synced
/// `AppSettings` row, which could lock a passcode-less iPad out of the app
/// or turn reminders on where they were never allowed.
///
/// The views write these keys through `@AppStorage(…, store:
/// SyncPreference.standard)`, so this type holds the keys, the readers the
/// app needs at launch, and the one-time migration. The lock switch is the
/// exception: `resolveLock` has to turn it off, so it keeps a setter.
enum DeviceSettings {
    /// Same store as `SyncPreference`, so UI tests get a throwaway suite.
    static var standard: UserDefaults { SyncPreference.standard }

    static let lockEnabledKey = "lock.enabled"
    static let lockGraceKey = "lock.graceSeconds"
    static let remindersEnabledKey = "reminders.enabled"
    static let reminderHourKey = "reminders.hour"
    /// The Sunday-evening look at the week ahead.
    static let weeklyDigestKey = "reminders.weeklyDigest"
    /// The tint the controls take (`AppTint`).
    static let tintKey = "appearance.tint"
    /// The period the dashboard headline is shown per (`TotalPeriod`).
    static let totalPeriodKey = "dashboard.period"
    static let migrationKey = "device.migrationVersion"
    static let currentMigration = 1
    static let defaultReminderHour = 9
    /// Hours offered for the reminder time, 6 AM to 9 PM.
    static let reminderHours = Array(6...21)

    /// How long after leaving the app a return skips authentication.
    enum LockGrace: Int, CaseIterable, Identifiable {
        case immediately = 0
        case oneMinute = 60
        case fiveMinutes = 300
        case fifteenMinutes = 900

        static let `default` = LockGrace.oneMinute

        var id: Int { rawValue }
        var seconds: TimeInterval { TimeInterval(rawValue) }

        var title: String {
            switch self {
            case .immediately: String(localized: "Immediately")
            case .oneMinute: String(localized: "1 minute")
            case .fiveMinutes: String(localized: "5 minutes")
            case .fifteenMinutes: String(localized: "15 minutes")
            }
        }
    }

    // MARK: Lock

    static func isLockEnabled(_ defaults: UserDefaults = standard) -> Bool {
        defaults.bool(forKey: lockEnabledKey)
    }

    static func setLockEnabled(_ enabled: Bool, _ defaults: UserDefaults = standard) {
        defaults.set(enabled, forKey: lockEnabledKey)
    }

    /// Whether the lock engages at launch. A lock turned on while the device
    /// had a passcode must not keep the app shut after the passcode is
    /// removed: every unlock would fail with "set a passcode", and the switch
    /// to turn the lock off sits behind it. Removing a passcode needed the
    /// old one, so the lock is turned off and the user is told.
    static func resolveLock(canAuthenticate: Bool, _ defaults: UserDefaults = standard) -> (enabled: Bool, turnedOffForMissingPasscode: Bool) {
        guard isLockEnabled(defaults) else { return (false, false) }
        guard canAuthenticate else {
            setLockEnabled(false, defaults)
            return (false, true)
        }
        return (true, false)
    }

    static func lockGrace(_ defaults: UserDefaults = standard) -> LockGrace {
        guard defaults.object(forKey: lockGraceKey) != nil else { return .default }
        return LockGrace(rawValue: defaults.integer(forKey: lockGraceKey)) ?? .default
    }

    // MARK: Reminders

    static func isWeeklyDigestEnabled(_ defaults: UserDefaults = standard) -> Bool {
        defaults.bool(forKey: weeklyDigestKey)
    }

    static func reminderHour(_ defaults: UserDefaults = standard) -> Int {
        guard defaults.object(forKey: reminderHourKey) != nil else { return defaultReminderHour }
        return validReminderHour(defaults.integer(forKey: reminderHourKey))
    }

    /// Views read the hour through `@AppStorage`, which skips the check above.
    static func validReminderHour(_ hour: Int) -> Int {
        (0...23).contains(hour) ? hour : defaultReminderHour
    }

    /// "9:00 AM" or "09:00", following the locale.
    static func hourLabel(_ hour: Int, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let date = calendar.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: hour, minute: 0)) ?? .now
        return date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute().locale(locale))
    }

    // MARK: Migration

    /// Runs once per install: adopts the values the synced settings row
    /// carried before these became device settings. The lock is adopted
    /// only when this device can open it; a lock synced from an iPhone
    /// must never lock out an iPad without a passcode.
    static func migrateIfNeeded(lockWasEnabled: Bool, remindersWereEnabled: Bool, canAuthenticate: Bool, _ defaults: UserDefaults = standard) {
        guard defaults.integer(forKey: migrationKey) < currentMigration else { return }
        if lockWasEnabled, canAuthenticate { defaults.set(true, forKey: lockEnabledKey) }
        if remindersWereEnabled { defaults.set(true, forKey: remindersEnabledKey) }
        defaults.set(currentMigration, forKey: migrationKey)
    }
}

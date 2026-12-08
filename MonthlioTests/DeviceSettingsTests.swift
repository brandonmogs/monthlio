import XCTest
@testable import Monthlio

final class DeviceSettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "DeviceSettingsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testDefaults() {
        XCTAssertFalse(DeviceSettings.isLockEnabled(defaults))
        XCTAssertEqual(DeviceSettings.lockGrace(defaults), .oneMinute)
        XCTAssertFalse(defaults.bool(forKey: DeviceSettings.remindersEnabledKey))
        XCTAssertEqual(DeviceSettings.reminderHour(defaults), 9)
    }

    func testReadersFollowWhatTheViewsStore() {
        // The views write these keys through @AppStorage; the readers the
        // app needs at launch see the same values and tolerate junk.
        defaults.set(DeviceSettings.LockGrace.fiveMinutes.rawValue, forKey: DeviceSettings.lockGraceKey)
        defaults.set(18, forKey: DeviceSettings.reminderHourKey)
        XCTAssertEqual(DeviceSettings.lockGrace(defaults), .fiveMinutes)
        XCTAssertEqual(DeviceSettings.reminderHour(defaults), 18)

        defaults.set(99, forKey: DeviceSettings.reminderHourKey)
        XCTAssertEqual(DeviceSettings.reminderHour(defaults), 9, "an impossible hour falls back")
        defaults.set(42, forKey: DeviceSettings.lockGraceKey)
        XCTAssertEqual(DeviceSettings.lockGrace(defaults), .oneMinute, "an unknown grace falls back")
    }

    func testMigrationAdoptsTheLockOnlyWhereThisDeviceCanOpenIt() {
        DeviceSettings.migrateIfNeeded(lockWasEnabled: true, remindersWereEnabled: true, canAuthenticate: false, defaults)

        XCTAssertFalse(DeviceSettings.isLockEnabled(defaults), "a synced lock must not lock out a device without a passcode")
        XCTAssertTrue(defaults.bool(forKey: DeviceSettings.remindersEnabledKey))

        DeviceSettings.migrateIfNeeded(lockWasEnabled: true, remindersWereEnabled: true, canAuthenticate: true, defaults)
        XCTAssertFalse(DeviceSettings.isLockEnabled(defaults), "migration runs once")
    }

    func testMigrationAdoptsTheLockWhenAuthenticationIsAvailable() {
        DeviceSettings.migrateIfNeeded(lockWasEnabled: true, remindersWereEnabled: false, canAuthenticate: true, defaults)
        XCTAssertTrue(DeviceSettings.isLockEnabled(defaults))
        XCTAssertFalse(defaults.bool(forKey: DeviceSettings.remindersEnabledKey))
    }

    func testALockWithoutAPasscodeIsTurnedOffAndReported() {
        DeviceSettings.setLockEnabled(true, defaults)
        let kept = DeviceSettings.resolveLock(canAuthenticate: true, defaults)
        XCTAssertEqual(kept.enabled, true)
        XCTAssertFalse(kept.turnedOffForMissingPasscode)

        let dropped = DeviceSettings.resolveLock(canAuthenticate: false, defaults)
        XCTAssertFalse(dropped.enabled)
        XCTAssertTrue(dropped.turnedOffForMissingPasscode, "the user is told why")
        XCTAssertFalse(DeviceSettings.isLockEnabled(defaults), "and the setting follows, so Settings shows it off")

        let off = DeviceSettings.resolveLock(canAuthenticate: false, defaults)
        XCTAssertFalse(off.turnedOffForMissingPasscode, "nothing to report when the lock was already off")
    }

    func testHourLabelUsesTheCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        XCTAssertEqual(DeviceSettings.hourLabel(9, calendar: calendar, locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{202F}", with: " "), "9:00 AM")
    }
}

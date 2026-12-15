import XCTest

/// Smoke tests that drive the real app. They launch with an in-memory store
/// so nothing on the simulator is touched, and save a screenshot of each
/// screen they reach to a folder printed as UI_SHOT_DIR in the log.
@MainActor
final class MonthlioUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // The figures asserted below are formatted for en_US; pinning the
        // locale keeps a runner set to another region from failing the suite.
        app.launchArguments = [LaunchArgument.inMemory, "-AppleLocale", "en_US", "-AppleLanguages", "(en)"] + arguments
        app.launch()
        return app
    }

    private func saveScreenshot(_ app: XCUIApplication, name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let directory = FileManager.default.temporaryDirectory.appending(path: "monthlio-ui")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? screenshot.pngRepresentation.write(to: directory.appending(path: "\(name).png"))
        print("UI_SHOT_DIR=\(directory.path)")
    }

    func testDashboardShowsTheSeededTotal() {
        // SampleDataTests asserts that the DEBUG seed adds up to these
        // figures, so a changed sample row fails both suites, with the
        // arithmetic over there.
        let app = launch()
        XCTAssertTrue(app.staticTexts["$3,459.29"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["13 active expenses"].exists)
        saveScreenshot(app, name: "dashboard")
    }

    func testAddingAnExpenseUpdatesTheTotal() {
        let app = launch([LaunchArgument.skipSeed])
        let addButton = app.buttons["Add an expense"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 15))
        addButton.tap()

        let name = app.textFields["expense-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Rent")
        let amount = app.textFields["expense-amount"]
        amount.tap()
        // One key at a time. Typed text reaches the app through the
        // hardware-keyboard path, and the formatted text field this used to
        // be committed "1" as "$1.00" whenever the simulator paused between
        // keys, so CI saved $1.01 on every run since 13 Nov. The field now
        // keeps the text as typed until focus leaves; this checks it.
        for key in ["1", "5", "0", "0"] { amount.typeText(key) }
        XCTAssertEqual(amount.value as? String, "1500")
        saveScreenshot(app, name: "expense-form")
        app.buttons["Save"].tap()

        // Save dismisses the sheet and the dashboard renders the first row;
        // a freshly booted CI simulator takes several seconds for that
        // where a warm Mac takes one.
        XCTAssertTrue(app.staticTexts["$1,500.00"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["1 active expense"].waitForExistence(timeout: 5))
    }

    func testSettingsOffersBackupRestoreAndImport() {
        let app = launch([LaunchArgument.settings])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        let form = app.collectionViews.firstMatch
        let importButton = app.buttons["data-import"]
        for _ in 0..<5 where !importButton.exists {
            form.swipeUp()
        }
        saveScreenshot(app, name: "settings-data")
        XCTAssertTrue(importButton.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["data-backup"].exists)
        XCTAssertTrue(app.buttons["data-restore"].exists)
    }

    func testCSVExportIsAProFeature() {
        let app = launch([LaunchArgument.settings, LaunchArgument.freshInstall])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        let form = app.collectionViews.firstMatch
        let export = app.buttons["data-export"]
        for _ in 0..<5 where !export.exists {
            form.swipeUp()
        }
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        export.tap()

        XCTAssertTrue(app.staticTexts["Monthlio Pro"].waitForExistence(timeout: 5), "a free user lands on the Pro page")
        XCTAssertTrue(app.staticTexts["CSV export"].waitForExistence(timeout: 5), "and sees the export listed as a benefit")
        saveScreenshot(app, name: "csv-export-pro")
        app.buttons["Close"].firstMatch.tap()
    }

    func testSettingsOffersTheProPageWithEveryBenefit() {
        let app = launch([LaunchArgument.settings, LaunchArgument.freshInstall])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        let upgrade = app.buttons["pro-upgrade"]
        XCTAssertTrue(upgrade.waitForExistence(timeout: 5), "free users get a Pro entry at the top of Settings")
        upgrade.tap()

        XCTAssertTrue(app.staticTexts["Monthlio Pro"].waitForExistence(timeout: 10))
        for benefit in ["iCloud sync", "Colors, icons and tints", "CSV export", "Family Sharing", "Private by design", "Buy once, keep forever"] {
            XCTAssertTrue(app.staticTexts[benefit].waitForExistence(timeout: 5), "\(benefit) is listed")
        }
        XCTAssertTrue(app.buttons["Restore Purchases"].exists)
        saveScreenshot(app, name: "pro-page")
        app.buttons["Close"].tap()
        XCTAssertTrue(upgrade.waitForExistence(timeout: 5))
    }

    func testFreshInstallOffersProForSyncAndLoadsThePrice() {
        let app = launch([LaunchArgument.settings, LaunchArgument.freshInstall])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        let form = app.collectionViews.firstMatch
        let unlock = app.buttons["sync-unlock"]
        for _ in 0..<5 where !unlock.exists {
            form.swipeUp()
        }
        XCTAssertTrue(unlock.waitForExistence(timeout: 5))
        unlock.tap()
        saveScreenshot(app, name: "after-unlock-tap")

        XCTAssertTrue(app.staticTexts["Monthlio Pro"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Restore Purchases"].waitForExistence(timeout: 5))
        // The price comes from the scheme's StoreKit configuration, which
        // only reaches the simulator when the run starts from the Xcode IDE
        // on iOS 26.3+ runtimes; from xcodebuild the button offers a retry
        // instead. Either proves the paywall is wired up.
        let priced = app.buttons["Unlock for $9.99"].waitForExistence(timeout: 15)
        XCTAssertTrue(priced || app.buttons["Try Again"].exists, "price button or retry expected")
        saveScreenshot(app, name: priced ? "paywall" : "paywall-no-storekit")
    }

    func testColorRowOpensTheProPageAndItStaysOpenForAnEarlySupporter() {
        // The 1.4 paywall closed itself for anyone whose iCloud sync was
        // already free, so the Color row flashed the Pro page and lost it.
        let app = launch([LaunchArgument.skipSeed, LaunchArgument.freshInstall, LaunchArgument.grandfathered])
        let addButton = app.buttons["Add an expense"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 15))
        addButton.tap()
        XCTAssertTrue(app.textFields["expense-name"].waitForExistence(timeout: 5))
        let done = app.toolbars.buttons["Done"]
        if done.waitForExistence(timeout: 2) { done.tap() }

        let color = app.buttons["expense-color"]
        let form = app.collectionViews.firstMatch
        for _ in 0..<5 where !color.isHittable {
            form.swipeUp()
        }
        XCTAssertTrue(color.waitForExistence(timeout: 5))
        color.tap()

        let title = app.staticTexts["Monthlio Pro"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the Color row opens the Pro page")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'iCloud sync is already yours'")).firstMatch.waitForExistence(timeout: 5), "an early supporter is told sync is free")
        XCTAssertFalse(title.waitForNonExistence(timeout: 3), "the Pro page stays open for an early supporter")
        XCTAssertTrue(app.staticTexts["Colors, icons and tints"].exists)
        saveScreenshot(app, name: "color-pro-page")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(color.waitForExistence(timeout: 5), "back on the form")
    }

    func testUnlockingProFromTheColorRowTurnsSyncOn() {
        // Every way into the Pro page must leave the same state behind;
        // buying from the expense form used to leave iCloud sync off.
        let app = launch([LaunchArgument.skipSeed, LaunchArgument.freshInstall])
        let addButton = app.buttons["Add an expense"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 15))
        addButton.tap()
        XCTAssertTrue(app.textFields["expense-name"].waitForExistence(timeout: 5))
        let done = app.toolbars.buttons["Done"]
        if done.waitForExistence(timeout: 2) { done.tap() }
        let color = app.buttons["expense-color"]
        let form = app.collectionViews.firstMatch
        for _ in 0..<5 where !color.isHittable {
            form.swipeUp()
        }
        XCTAssertTrue(color.waitForExistence(timeout: 5))
        color.tap()

        let title = app.staticTexts["paywall-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.press(forDuration: 2)
        let field = app.textFields["paywall-code"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("mogz")
        app.buttons["paywall-redeem"].tap()
        XCTAssertTrue(app.buttons["Auto"].waitForExistence(timeout: 10), "the page closes and the color swatches appear")
        app.buttons["Cancel"].tap()

        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
        let settings = app.collectionViews.firstMatch
        let toggle = app.switches["iCloud sync"]
        for _ in 0..<5 where !toggle.exists {
            settings.swipeUp()
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "a Pro owner gets the sync toggle")
        let control = toggle.switches.firstMatch.exists ? toggle.switches.firstMatch : toggle
        XCTAssertEqual(control.value as? String, "1", "sync was turned on by the unlock, as it is from Settings")
    }

    func testACodeUnlocksMonthlioPro() {
        let app = launch([LaunchArgument.settings, LaunchArgument.freshInstall])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        let upgrade = app.buttons["pro-upgrade"]
        XCTAssertTrue(upgrade.waitForExistence(timeout: 5))
        upgrade.tap()
        let title = app.staticTexts["paywall-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["paywall-code"].exists, "the code field is not shown until the title gesture")
        // A long press on the title reveals the field (five quick taps do too).
        title.press(forDuration: 2)
        let field = app.textFields["paywall-code"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let page = app.scrollViews.firstMatch
        for _ in 0..<5 where !field.isHittable {
            page.swipeUp()
        }
        field.tap()
        field.typeText("nope")
        app.buttons["paywall-redeem"].tap()
        XCTAssertTrue(app.staticTexts["That code didn't work. Check it and try again."].waitForExistence(timeout: 5), "a wrong code is explained")
        saveScreenshot(app, name: "paywall-wrong-code")

        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "mogz")
        app.buttons["paywall-redeem"].tap()
        XCTAssertTrue(app.staticTexts["pro-unlocked"].waitForExistence(timeout: 10), "the right code closes the page and Settings shows Pro as unlocked")
        saveScreenshot(app, name: "pro-unlocked-by-code")
    }

    func testAnExpenseCanNotifyOnItsOwnDate() {
        // Through the add flow: XCUITest taps on plain-style list row buttons
        // don't open the editor on the simulator, though fingers do.
        let app = launch([LaunchArgument.skipSeed])
        let addButton = app.buttons["Add an expense"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 15))
        addButton.tap()
        let name = app.textFields["expense-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Gym")
        let amount = app.textFields["expense-amount"]
        amount.tap()
        amount.typeText("40")
        let done = app.toolbars.buttons["Done"]
        if done.waitForExistence(timeout: 2) { done.tap() }

        let toggle = app.switches["expense-reminder"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let form = app.collectionViews.firstMatch
        for _ in 0..<3 where !toggle.isHittable {
            form.swipeUp()
        }
        // The identifier covers the whole row; only its trailing control flips it.
        let control = toggle.switches.firstMatch
        if control.exists {
            control.tap()
        } else {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        XCTAssertTrue(app.datePickers["expense-reminder-date"].waitForExistence(timeout: 5), "a date and time appear once it's on")
        saveScreenshot(app, name: "expense-notification")
        app.buttons["Save"].tap()

        XCTAssertTrue(app.staticTexts["1 active expense"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Expenses"].tap()
        let notifies = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gym' AND label CONTAINS 'Notifies'"))
        XCTAssertTrue(notifies.firstMatch.waitForExistence(timeout: 5), "the row says when it notifies")
    }

    func testTappingTheMiddleOfAnExpensesRowOpensTheEditor() {
        // Plain-style row buttons used to hit-test only their text, so a tap
        // in the gap between a short name and its amount did nothing. XCUITest
        // taps the element centre, which is exactly that gap.
        let app = launch([LaunchArgument.tab, "expenses"])
        XCTAssertTrue(app.navigationBars["Expenses"].waitForExistence(timeout: 15))
        // Transport sits well below the fold; rows off screen don't exist yet.
        let gas = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gas'")).firstMatch
        let rows = app.collectionViews.firstMatch
        for _ in 0..<8 where !gas.exists {
            rows.swipeUp()
        }
        XCTAssertTrue(gas.waitForExistence(timeout: 5))
        gas.tap()
        XCTAssertTrue(app.navigationBars["Edit Expense"].waitForExistence(timeout: 5), "the editor opens from the middle of the row")
        app.buttons["Cancel"].tap()

        // Gas has no charge date, so Upcoming lists it under "Needs a date".
        app.tabBars.buttons["Upcoming"].tap()
        let needsDate = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Gas'")).firstMatch
        let list = app.collectionViews.firstMatch
        for _ in 0..<6 where !needsDate.isHittable {
            list.swipeUp()
        }
        XCTAssertTrue(needsDate.waitForExistence(timeout: 10))
        needsDate.tap()
        XCTAssertTrue(app.navigationBars["Edit Expense"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
    }

    func testSwipeToDeleteCanBeUndone() {
        let app = launch([LaunchArgument.tab, "expenses"])
        // Rows are single accessibility elements labelled "Rent, Due on the
        // 1st, $1,850.00/mo"; Rent heads the list, so it is always on screen.
        let rentRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rent'"))
        XCTAssertTrue(rentRow.firstMatch.waitForExistence(timeout: 15))
        rentRow.firstMatch.swipeLeft()
        let delete = app.buttons["Delete"]
        if delete.waitForExistence(timeout: 3) {
            delete.tap()
        } // otherwise the swipe went all the way and deleted on its own

        let undo = app.buttons["undo-delete"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertFalse(rentRow.firstMatch.exists)
        saveScreenshot(app, name: "undo-delete")
        undo.tap()
        XCTAssertTrue(rentRow.firstMatch.waitForExistence(timeout: 5))
    }

    func testLockedLaunchShowsTheLockScreenAndHidesAmounts() {
        let app = launch([LaunchArgument.locked])
        XCTAssertTrue(app.staticTexts["Monthlio is locked"].waitForExistence(timeout: 15))
        // XCUITest still lists accessibility-hidden elements, so check that
        // the amount can't be reached: covered by the shield and disabled.
        let amount = app.staticTexts["$3,459.29"]
        XCTAssertFalse(amount.isHittable, "amounts must not be reachable behind the lock")
        XCTAssertFalse(amount.isEnabled)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unlock with'")).firstMatch.exists)
        saveScreenshot(app, name: "locked-launch")
    }

    func testADeepLinkClosesAnOpenSheetFirst() {
        // A widget tap used to switch tabs underneath whatever sheet was up.
        let app = launch([LaunchArgument.settings])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
        app.open(URL(string: "monthlio://upcoming")!)
        XCTAssertTrue(app.staticTexts["Next 30 days"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.navigationBars["Settings"].waitForNonExistence(timeout: 5), "the Settings sheet is gone")
    }

    func testLeavingAndReturningWithinTheGraceAsksForNothing() {
        // The state machine is unit-tested; this drives the real scene phases.
        let app = launch([LaunchArgument.lockEnabled, LaunchArgument.lockGrace, "60"])
        XCTAssertTrue(app.staticTexts["$3,459.29"].waitForExistence(timeout: 15))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["$3,459.29"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Monthlio is locked"].exists, "a quick hop to another app and back skips the prompt")
    }

    func testLeavingAfterTheGraceLocksAndHidesAmounts() {
        let app = launch([LaunchArgument.lockEnabled, LaunchArgument.lockGrace, "0"])
        XCTAssertTrue(app.staticTexts["$3,459.29"].waitForExistence(timeout: 15))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["Monthlio is locked"].waitForExistence(timeout: 10), "with no grace the return is locked")
        XCTAssertFalse(app.staticTexts["$3,459.29"].isHittable, "amounts sit behind the shield")
        saveScreenshot(app, name: "locked-after-return")
    }

    /// Presenting a Files picker moves the scene to inactive, and with the
    /// lock on the blur used to come up over the picker and drop its
    /// keyboard. The picker must stay usable and the app unlocked after it.
    /// A simulator that never presents the picker (CI's iOS 26.5 one did
    /// not in 15 seconds) is told from a shield over it by opening the
    /// picker once with the lock off first.
    func testAFilesPickerIsUsableWithTheLockOn() throws {
        let plain = launch([LaunchArgument.settings])
        guard openBackupPicker(in: plain, timeout: 30) else {
            throw XCTSkip("this simulator doesn't present the Files picker")
        }
        plain.buttons["Cancel"].firstMatch.tap()
        plain.terminate()

        let app = launch([LaunchArgument.lockEnabled, LaunchArgument.lockGrace, "60", LaunchArgument.settings])
        XCTAssertTrue(openBackupPicker(in: app, timeout: 30), "the Files picker is up")
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertFalse(app.staticTexts["Monthlio is locked"].exists, "no lock screen over the picker")
        XCTAssertTrue(cancel.isHittable, "nothing covers the picker")
        saveScreenshot(app, name: "picker-with-lock-on")
        cancel.tap()
        XCTAssertTrue(app.buttons["data-backup"].waitForExistence(timeout: 10), "back in Settings")
        XCTAssertFalse(app.staticTexts["Monthlio is locked"].exists, "back from the picker, still unlocked")
    }

    /// Scrolls Settings to "Back Up to File…", taps it and waits for the
    /// picker's Cancel.
    private func openBackupPicker(in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        guard app.navigationBars["Settings"].waitForExistence(timeout: 15) else { return false }
        let form = app.collectionViews.firstMatch
        let backUp = app.buttons["data-backup"]
        for _ in 0..<5 where !backUp.exists {
            form.swipeUp()
        }
        guard backUp.waitForExistence(timeout: 5) else { return false }
        backUp.tap()
        return app.buttons["Cancel"].firstMatch.waitForExistence(timeout: timeout)
    }

    func testDeepLinkOpensTheUpcomingTab() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["$3,459.29"].waitForExistence(timeout: 15))
        app.open(URL(string: "monthlio://upcoming")!)
        XCTAssertTrue(app.staticTexts["Next 30 days"].waitForExistence(timeout: 10))
        saveScreenshot(app, name: "upcoming-via-deep-link")
    }
}

import SwiftUI
import XCTest
@testable import Monthlio

private final class FakeAuthenticator: Authenticating {
    var biometryName = "Face ID"
    var canAuthenticate = true
    var outcome: AuthenticationOutcome = .success
    var shouldSucceed: Bool {
        get { outcome == .success }
        set { outcome = newValue ? .success : .failed("Couldn't verify it's you. Try again.") }
    }
    var attempts = 0

    func authenticate(reason: String) async -> AuthenticationOutcome {
        attempts += 1
        return outcome
    }
}

@MainActor
final class AppLockServiceTests: XCTestCase {
    func testDisabledLockStartsUnlockedAndIgnoresBackground() {
        let lock = AppLockService(isEnabled: false, authenticator: FakeAuthenticator())
        XCTAssertFalse(lock.isLocked)
        lock.handleScenePhase(.background)
        XCTAssertFalse(lock.isLocked)
    }

    func testEnabledLockStartsLocked() {
        let lock = AppLockService(isEnabled: true, authenticator: FakeAuthenticator())
        XCTAssertTrue(lock.isLocked)
    }

    func testSuccessfulUnlockClearsLockAndError() async {
        let auth = FakeAuthenticator()
        let lock = AppLockService(isEnabled: true, authenticator: auth)
        await lock.unlock()
        XCTAssertFalse(lock.isLocked)
        XCTAssertNil(lock.lastError)
        XCTAssertEqual(auth.attempts, 1)
    }

    func testFailedUnlockStaysLockedWithError() async {
        let auth = FakeAuthenticator()
        auth.shouldSucceed = false
        let lock = AppLockService(isEnabled: true, authenticator: auth)
        await lock.unlock()
        XCTAssertTrue(lock.isLocked)
        XCTAssertNotNil(lock.lastError)
    }

    func testBackgroundRelocksAfterUnlock() async {
        let lock = AppLockService(isEnabled: true, authenticator: FakeAuthenticator())
        await lock.unlock()
        XCTAssertFalse(lock.isLocked)
        lock.handleScenePhase(.background)
        XCTAssertTrue(lock.isLocked)
    }

    func testDisablingUnlocksImmediately() {
        let lock = AppLockService(isEnabled: true, authenticator: FakeAuthenticator())
        lock.isEnabled = false
        XCTAssertFalse(lock.isLocked)
    }

    func testCancelledPromptLeavesNoErrorAndDoesNotRePrompt() async {
        let auth = FakeAuthenticator()
        auth.outcome = .cancelled
        let lock = AppLockService(isEnabled: true, authenticator: auth)

        // Launch: the first activation auto-prompts once.
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value
        XCTAssertEqual(auth.attempts, 1)
        XCTAssertTrue(lock.isLocked)
        XCTAssertNil(lock.lastError, "a cancel is not an error")

        // The system prompt bounces the scene inactive → active. No re-prompt.
        lock.handleScenePhase(.inactive)
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value
        XCTAssertEqual(auth.attempts, 1)

        // The manual button still works.
        auth.outcome = .success
        await lock.unlock()
        XCTAssertFalse(lock.isLocked)
    }

    func testBackgroundReArmsTheAutoPrompt() async {
        let auth = FakeAuthenticator()
        auth.outcome = .cancelled
        let lock = AppLockService(isEnabled: true, authenticator: auth)
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value
        XCTAssertEqual(auth.attempts, 1)

        lock.handleScenePhase(.background)
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value
        XCTAssertEqual(auth.attempts, 2)
    }

    func testPasscodeNotSetMessageSurfaces() async {
        let auth = FakeAuthenticator()
        auth.outcome = .failed("Set a device passcode in Settings to unlock Monthlio.")
        let lock = AppLockService(isEnabled: true, authenticator: auth)
        await lock.unlock()
        XCTAssertEqual(lock.lastError, "Set a device passcode in Settings to unlock Monthlio.")
    }

    func testReturnWithinGracePeriodSkipsThePrompt() async {
        let auth = FakeAuthenticator()
        let lock = AppLockService(isEnabled: true, gracePeriod: 60, authenticator: auth)
        var clock = ContinuousClock.now
        lock.monotonicNow = { clock }
        await lock.unlock()
        XCTAssertEqual(auth.attempts, 1)

        lock.handleScenePhase(.background)
        XCTAssertTrue(lock.isLocked, "the app switcher snapshot must not show data")
        clock = clock.advanced(by: .seconds(30))
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value

        XCTAssertFalse(lock.isLocked)
        XCTAssertEqual(auth.attempts, 1, "back within a minute: no prompt")
    }

    func testReturnAfterGracePeriodPromptsAgain() async {
        let auth = FakeAuthenticator()
        let lock = AppLockService(isEnabled: true, gracePeriod: 60, authenticator: auth)
        var clock = ContinuousClock.now
        lock.monotonicNow = { clock }
        await lock.unlock()

        lock.handleScenePhase(.background)
        clock = clock.advanced(by: .seconds(61))
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value

        XCTAssertEqual(auth.attempts, 2)
        XCTAssertFalse(lock.isLocked)
    }

    func testLeavingWhileLockedGivesNoGracePeriod() async {
        let auth = FakeAuthenticator()
        auth.outcome = .cancelled
        let lock = AppLockService(isEnabled: true, gracePeriod: 60, authenticator: auth)
        var clock = ContinuousClock.now
        lock.monotonicNow = { clock }
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value
        XCTAssertTrue(lock.isLocked, "the prompt was cancelled")

        lock.handleScenePhase(.background)
        clock = clock.advanced(by: .seconds(10))
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value

        XCTAssertTrue(lock.isLocked, "a return within the grace period must not skip authentication when the app never unlocked")
        XCTAssertEqual(auth.attempts, 2, "it prompts again instead")
    }

    /// Someone holding the already-unlocked phone set the clock back ten
    /// minutes and came back: the elapsed time read negative, which was
    /// "within the grace", and the data showed without a prompt. The real
    /// clock here only moves forward; an injected one that goes backwards
    /// stands in for any way the elapsed time could come out negative.
    func testAClockThatRunsBackwardsDoesNotSkipThePrompt() async {
        let auth = FakeAuthenticator()
        let lock = AppLockService(isEnabled: true, gracePeriod: 60, authenticator: auth)
        var clock = ContinuousClock.now
        lock.monotonicNow = { clock }
        await lock.unlock()
        XCTAssertEqual(auth.attempts, 1)

        lock.handleScenePhase(.background)
        clock = clock.advanced(by: .seconds(-600))
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value

        XCTAssertEqual(auth.attempts, 2, "a negative elapsed time is an expired grace, not a short one")
        XCTAssertFalse(lock.isLocked, "the prompt succeeded")
    }

    /// With Immediately, a quick return used to be let in when the clock
    /// had gone back even a little: anything negative was less than zero.
    func testImmediatelyNeverSkipsThePromptWhateverTheClockDoes() async {
        let auth = FakeAuthenticator()
        let lock = AppLockService(isEnabled: true, gracePeriod: 0, authenticator: auth)
        var clock = ContinuousClock.now
        lock.monotonicNow = { clock }
        await lock.unlock()

        lock.handleScenePhase(.background)
        clock = clock.advanced(by: .seconds(-1))
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value

        XCTAssertEqual(auth.attempts, 2)
    }

    func testColdStartPromptsRegardlessOfGracePeriod() async {
        let auth = FakeAuthenticator()
        let lock = AppLockService(isEnabled: true, gracePeriod: 300, authenticator: auth)
        lock.handleScenePhase(.active)
        await lock.autoPrompt?.value
        XCTAssertEqual(auth.attempts, 1)
    }

    func testUnlockIsNoOpWhenNotLocked() async {
        let auth = FakeAuthenticator()
        let lock = AppLockService(isEnabled: false, authenticator: auth)
        await lock.unlock()
        XCTAssertEqual(auth.attempts, 0)
    }
}

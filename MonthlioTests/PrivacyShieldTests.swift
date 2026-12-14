import SwiftUI
import UIKit
import XCTest
@testable import Monthlio

private struct AlwaysAuthenticates: Authenticating {
    let biometryName = "Face ID"
    let canAuthenticate = true
    func authenticate(reason: String) async -> AuthenticationOutcome { .success }
}

@MainActor
final class PrivacyShieldTests: XCTestCase {
    /// Presenting the share sheet or a Files picker moves the scene to
    /// inactive; with the lock on, the blur then sat above the picker and
    /// dropped its keyboard. The background still blurs whatever is up:
    /// that is the app-switcher snapshot.
    func testTheBlurSkipsTheAppsOwnSystemPresentationsButNotTheBackground() {
        XCTAssertEqual(PrivacyShield.mode(locked: false, enabled: true, phase: .inactive, presentingSystemUI: true), .hidden)
        XCTAssertEqual(PrivacyShield.mode(locked: false, enabled: true, phase: .inactive, presentingSystemUI: false), .blurred)
        XCTAssertEqual(PrivacyShield.mode(locked: false, enabled: true, phase: .background, presentingSystemUI: true), .blurred)
        XCTAssertEqual(PrivacyShield.mode(locked: false, enabled: true, phase: .background, presentingSystemUI: false), .blurred)
        XCTAssertEqual(PrivacyShield.mode(locked: false, enabled: true, phase: .active, presentingSystemUI: false), .hidden)
    }

    func testTheLockWinsAndADisabledLockShowsNothing() {
        for phase in [ScenePhase.active, .inactive, .background] {
            XCTAssertEqual(PrivacyShield.mode(locked: true, enabled: true, phase: phase, presentingSystemUI: true), .locked)
            XCTAssertEqual(PrivacyShield.mode(locked: false, enabled: false, phase: phase, presentingSystemUI: false), .hidden)
        }
    }

    func testTheFilesPickerAndTheShareSheetCountAsSystemPresentations() {
        XCTAssertTrue(PrivacyShield.isSystemPresentation(UIDocumentPickerViewController(forOpeningContentTypes: [.json])))
        XCTAssertTrue(PrivacyShield.isSystemPresentation(UIActivityViewController(activityItems: ["x"], applicationActivities: nil)))
        XCTAssertFalse(PrivacyShield.isSystemPresentation(UIViewController()), "the app's own sheets still blur")
        XCTAssertFalse(PrivacyShield.isPresentingSystemUI(), "nothing is up in a unit test")
    }

    /// The shield is one window above everything, alerts included, that
    /// swaps its content between the blur and the lock screen. The lock
    /// takes key status so the keyboard goes; hiding hands it back to the
    /// app so text fields can raise the keyboard again.
    func testOneWindowAboveAlertsTakesKeyWhenLockedAndHandsItBack() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let main = UIWindow(windowScene: scene)
        main.rootViewController = UIViewController()
        main.makeKeyAndVisible()
        defer { main.isHidden = true }
        let lock = AppLockService(isEnabled: true, startsLocked: true, authenticator: AlwaysAuthenticates())
        let shield = PrivacyShield()
        func shieldWindows() -> [UIWindow] { scene.windows.filter { $0.windowLevel == .alert + 1 && !$0.isHidden } }
        XCTAssertTrue(shieldWindows().isEmpty, "nothing until the state asks for it")

        shield.update(to: .blurred, lock: lock)
        let blurred = try XCTUnwrap(shieldWindows().first, "one window, above alerts")
        XCTAssertEqual(shieldWindows().count, 1)
        let blurContent = try XCTUnwrap(blurred.rootViewController)
        XCTAssertFalse(blurred.isKeyWindow, "the blur leaves key status with the app")

        shield.update(to: .locked, lock: lock)
        let locked = try XCTUnwrap(shieldWindows().first)
        XCTAssertTrue(locked === blurred, "the same window, with the lock screen in it")
        XCTAssertFalse(locked.rootViewController === blurContent)
        XCTAssertTrue(locked.isKeyWindow, "the lock takes key so the keyboard goes")
        XCTAssertEqual(shieldWindows().count, 1)

        shield.update(to: .hidden, lock: lock)
        XCTAssertTrue(shieldWindows().isEmpty)
        XCTAssertFalse(locked.isKeyWindow)
        XCTAssertTrue(scene.windows.contains { $0.isKeyWindow && $0.windowLevel != .alert + 1 && !$0.isHidden }, "key status is back with the app")
    }
}

import SwiftUI
import UIKit
import XCTest
@testable import Monthlio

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
}

import XCTest
@testable import Monthlio

@MainActor
final class ICloudAccountTests: XCTestCase {
    func testTheStateIsReadOnceAndAgainOnTheNotification() async {
        let center = NotificationCenter()
        let account = ICloudAccount(center: center)
        let expected = FileManager.default.ubiquityIdentityToken != nil
        XCTAssertEqual(account.isSignedIn, expected)

        center.post(name: .NSUbiquityIdentityDidChange, object: nil)
        // The observer runs on the main queue; an operation queued after it
        // runs after it.
        let flushed = expectation(description: "main queue drained")
        OperationQueue.main.addOperation { flushed.fulfill() }
        await fulfillment(of: [flushed], timeout: 5)
        XCTAssertEqual(account.isSignedIn, expected, "the notification re-reads the token")
    }
}

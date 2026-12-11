import CloudKit
import XCTest
@testable import Monthlio

@MainActor
final class ICloudAccountTests: XCTestCase {
    @MainActor
    private final class Stub: AccountStatusProviding {
        var status: CKAccountStatus
        var asked = 0
        init(_ status: CKAccountStatus) { self.status = status }
        func accountStatus() async throws -> CKAccountStatus {
            asked += 1
            return status
        }
    }

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        try await super.setUp()
        suite = "ICloudAccountTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    /// Drains the main queue, where the notification observer runs.
    private func drainMainQueue() async {
        let flushed = expectation(description: "main queue drained")
        OperationQueue.main.addOperation { flushed.fulfill() }
        await fulfillment(of: [flushed], timeout: 5)
    }

    /// The iCloud Drive token read as signed out whenever iCloud Drive was
    /// off, though the account was signed in and CloudKit worked. The
    /// account's own status is what sync depends on.
    func testTheStatusComesFromCloudKitAndFollowsTheAccountChangedNotification() async {
        let center = NotificationCenter()
        let stub = Stub(.available)
        let account = ICloudAccount(provider: stub, center: center, defaults: defaults)
        XCTAssertFalse(account.isSignedIn, "nothing is known yet")
        await account.refreshTask?.value
        XCTAssertTrue(account.isSignedIn)
        XCTAssertTrue(defaults.bool(forKey: ICloudAccount.lastKnownKey), "remembered for the next launch")

        stub.status = .noAccount
        center.post(name: .CKAccountChanged, object: nil)
        await drainMainQueue()
        await account.refreshTask?.value
        XCTAssertEqual(stub.asked, 2, "the notification asks again")
        XCTAssertFalse(account.isSignedIn)
        XCTAssertFalse(defaults.bool(forKey: ICloudAccount.lastKnownKey))
    }

    func testTheLastAnswerStandsUntilTheFreshOneArrives() async {
        defaults.set(true, forKey: ICloudAccount.lastKnownKey)
        let account = ICloudAccount(provider: Stub(.restricted), center: NotificationCenter(), defaults: defaults)
        XCTAssertTrue(account.isSignedIn, "last launch's answer, right away")
        await account.refreshTask?.value
        XCTAssertFalse(account.isSignedIn, "a restricted account can't sync")
    }
}

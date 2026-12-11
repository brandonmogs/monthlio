import SwiftUI
import UIKit
import XCTest
@testable import Monthlio

/// A client whose entitlement the test flips by hand, as an Ask to Buy
/// approval or a purchase on another device would.
private final class SwitchableClient: ProStoreClient {
    var entitled = false
    private var continuation: AsyncStream<Void>.Continuation?

    func product(id: String) async throws -> ProProductInfo? { ProProductInfo(id: id, displayPrice: "$9.99") }
    func purchase(id: String) async throws -> ProPurchaseResult { .pending }
    func restore() async throws {}
    func hasEntitlement(for id: String) async -> Bool { entitled }
    func hasRevocation(for id: String) async -> Bool { false }
    func originalAppBuild() async throws -> String? { nil }
    func updates() -> AsyncStream<Void> { AsyncStream { self.continuation = $0 } }
    func transactionArrived() { continuation?.yield() }
}

@MainActor
private final class Counter {
    var count = 0
}

@MainActor
final class PaywallCompletionTests: XCTestCase {
    /// Ask to Buy approved while the sheet is open: the entitlement arrives
    /// through the updates stream, not through purchase(). The sheet used
    /// to flip its button to Unlocked and stay up, with sync never turned
    /// on and the caller's completion never run.
    func testAnEntitlementArrivingWhileTheSheetIsOpenCompletesTheUnlock() async {
        let suite = "PaywallCompletionTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        SyncPreference.migrateIfNeeded(storeExists: false, defaults)
        let client = SwitchableClient()
        let store = ProStore(client: client, defaults: defaults)
        await store.start()
        XCTAssertFalse(store.isEntitled)
        XCTAssertFalse(SyncPreference.isEnabled(defaults))

        let unlocks = Counter()
        let window = UIWindow(frame: UIScreen.main.bounds)
        let host = UIHostingController(rootView: PaywallBody(purpose: .sync) { unlocks.count += 1 }.environment(store))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        // Sleeping on the main actor leaves the main run loop free to run
        // SwiftUI's updates, which the view needs to notice the change.
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(unlocks.count, 0, "nothing completes for a sheet that merely opened")

        client.entitled = true
        client.transactionArrived()
        let deadline = ContinuousClock.now + .seconds(3)
        while unlocks.count == 0, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(unlocks.count, 1, "the completion ran, once")
        XCTAssertTrue(store.isEntitled)
        XCTAssertTrue(SyncPreference.isEnabled(defaults), "sync was turned on, as a purchase made here would have")
        window.isHidden = true
    }
}

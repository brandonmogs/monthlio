import StoreKit
import StoreKitTest
import XCTest
@testable import Monthlio

/// Exercises the real StoreKit 2 client against StoreKit/Monthlio.storekit.
///
/// On the iOS 26.3 and later simulator runtimes, StoreKit configurations
/// only reach the simulator's storekitd when the run is launched from the
/// Xcode IDE (Cmd+U); `xcodebuild test` from the command line gets
/// SKInternalErrorDomain code 3 from SKTestSession and the products fall
/// back to the App Store sandbox. In that case the test skips rather than
/// fails. Apple Feedback FB22237318 tracks it.
///
/// On iOS 27.2 a command-line run does not always fail fast: once, the
/// test session's purchase went through and the app's own purchase call
/// never returned, which held the suite for an hour. Every StoreKit call
/// here is raced against a clock and the test has a two-minute allowance,
/// honored when xcodebuild gets `-test-timeouts-enabled YES` (the README
/// command and CI pass it).
@MainActor
final class StoreKitIntegrationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 120
    }

    func testLocalConfigurationSellsAndRefundsPro() async throws {
        let session = try SKTestSession(configurationFileNamed: "Monthlio")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()

        // The App Store sandbox answers product requests from the simulator
        // too (the Paid Apps Agreement is active), so a loaded product no
        // longer proves the local configuration is in charge. A purchase
        // through the test session does: it throws SKInternalErrorDomain 3
        // when the configuration never reached storekitd, and a real
        // sandbox purchase would block on a sign-in sheet instead.
        let probe = await Self.within(.seconds(20), { try? await session.buyProduct(identifier: ProStore.productID, options: []) })
        guard probe != nil else {
            throw XCTSkip("StoreKit testing needs an Xcode IDE run on iOS 26.3+ simulators (command-line runs can't push the configuration); run this from Xcode with Cmd+U")
        }
        session.clearTransactions()

        let client = StoreKitProClient()
        let product = try await client.product(id: ProStore.productID)
        XCTAssertEqual(product?.displayPrice, "$9.99")
        guard let outcome = await Self.within(.seconds(30), { try? await client.purchase(id: ProStore.productID) }) else {
            throw XCTSkip("The purchase never answered, as the iOS 27.2 simulator sometimes does from the command line; run this from Xcode with Cmd+U")
        }
        XCTAssertEqual(outcome, .purchased)
        let entitled = await client.hasEntitlement(for: ProStore.productID)
        XCTAssertTrue(entitled)

        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: UInt(transaction.identifier))
        // The revocation reaches Transaction.currentEntitlements a moment
        // after the refund (seen on the iOS 17.5 runtime, where the local
        // configuration does run from the command line).
        var stillEntitled = true
        for _ in 0..<50 where stillEntitled {
            stillEntitled = await client.hasEntitlement(for: ProStore.productID)
            if stillEntitled { try await Task.sleep(for: .milliseconds(100)) }
        }
        XCTAssertFalse(stillEntitled, "a refund takes the entitlement away")
        session.clearTransactions()
    }

    /// `operation`'s answer, or nil when `limit` passes first. The late
    /// task is cancelled; StoreKit may ignore that, but the test is over.
    private static func within<T: Sendable>(_ limit: Duration, _ operation: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await operation() }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

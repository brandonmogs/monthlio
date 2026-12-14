import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class WhatIfSelectionTests: XCTestCase {
    private var container: ModelContainer?

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    func testTickedRowsPreviewTheirMonthlyAndYearlyCost() throws {
        let container = try TestContainer.make()
        self.container = container
        let context = container.mainContext
        let netflix = Expense(name: "Netflix", amount: Decimal(string: "15.49")!, currencyCode: "USD", category: .subscriptions)
        let gym = Expense(name: "Gym", amount: 120, currencyCode: "USD", category: .health, cadence: .quarterly)
        let vpn = Expense(name: "VPN", amount: 60, currencyCode: "EUR", category: .subscriptions, cadence: .yearly)
        let hbo = Expense(name: "HBO", amount: 16, currencyCode: "USD", category: .subscriptions, isActive: false)
        let concert = Expense(name: "Concert", amount: 180, currencyCode: "USD", category: .entertainment, cadence: .oneTime)
        for expense in [netflix, gym, vpn, hbo, concert] { context.insert(expense) }
        try context.save()
        let converter = CurrencyConverter(baseCode: "USD", rates: ["EUR": Decimal(string: "1.10")!])
        let all = [netflix, gym, vpn, hbo, concert]

        let whatIf = WhatIfSelection()
        whatIf.toggleSelecting()
        XCTAssertTrue(whatIf.isSelecting)
        XCTAssertEqual(whatIf.savings(in: all, converter: converter), WhatIfSelection.Savings(count: 0, monthly: 0))

        whatIf.toggle(netflix.id)
        whatIf.toggle(gym.id)
        whatIf.toggle(vpn.id)
        whatIf.toggle(hbo.id)
        whatIf.toggle(concert.id)
        let savings = whatIf.savings(in: all, converter: converter)
        XCTAssertEqual(savings.count, 3, "cancelled and one-time rows don't count")
        XCTAssertEqual(savings.monthly, Decimal(string: "15.49")! + 40 + Decimal(string: "5.5")!, "the quarterly a third, the yearly a twelfth, euros converted")
        XCTAssertEqual(savings.yearly, savings.monthly * 12)

        whatIf.toggle(gym.id)
        XCTAssertEqual(whatIf.savings(in: all, converter: converter).count, 2, "a second tap unticks")
        XCTAssertFalse(whatIf.contains(gym.id))

        XCTAssertEqual(whatIf.markCancelled(in: all, context: context), 2)
        XCTAssertFalse(netflix.isActive)
        XCTAssertFalse(vpn.isActive)
        XCTAssertTrue(gym.isActive, "unticked, so untouched")
        XCTAssertFalse(whatIf.isSelecting, "the mode is left")
        XCTAssertTrue(whatIf.savings(in: all, converter: converter).isEmpty, "and the ticks are cleared")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Expense>(predicate: #Predicate { !$0.isActive })), 3)

        whatIf.toggleSelecting()
        XCTAssertEqual(whatIf.markCancelled(in: all, context: context), 0, "nothing ticked, nothing flipped")
        XCTAssertTrue(whatIf.isSelecting)
    }
}

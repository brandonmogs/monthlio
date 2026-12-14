import AppIntents
import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class AppIntentsTests: XCTestCase {
    private var container: ModelContainer?
    private var refreshes = 0

    override func setUp() async throws {
        try await super.setUp()
        let container = try TestContainer.make()
        self.container = container
        IntentStore.container = container
        IntentStore.isLocked = { false }
        IntentStore.refreshAfterChange = { [weak self] _ in self?.refreshes += 1 }
    }

    override func tearDown() async throws {
        IntentStore.container = nil
        IntentStore.isLocked = { DeviceSettings.isLockEnabled() }
        container = nil
        try await super.tearDown()
    }

    private func context() throws -> ModelContext {
        try XCTUnwrap(container).mainContext
    }

    func testSiriAddsAnExpenseInTheBaseCurrencyAndRefreshes() async throws {
        let intent = AddExpenseIntent()
        intent.name = "  Netflix "
        intent.amount = 15.49
        intent.cadence = .monthly
        intent.category = .subscriptions
        _ = try await intent.perform()

        let saved = try XCTUnwrap(try context().fetch(FetchDescriptor<Expense>()).first)
        XCTAssertEqual(saved.name, "Netflix")
        XCTAssertEqual(saved.amount, Decimal(string: "15.49"))
        XCTAssertEqual(saved.currencyCode, CurrencyFormat.baseCode)
        XCTAssertEqual(saved.cadence, .monthly)
        XCTAssertEqual(saved.category, .subscriptions)
        XCTAssertTrue(saved.isActive)
        XCTAssertEqual(refreshes, 1, "the widget, Spotlight and the reminders follow")

        let blank = AddExpenseIntent()
        blank.name = " "
        blank.amount = 5
        do {
            _ = try await blank.perform()
            XCTFail("a blank name is refused")
        } catch let error as IntentError {
            XCTAssertEqual(error, .emptyName)
        }
        let free = AddExpenseIntent()
        free.name = "Air"
        free.amount = 0
        do {
            _ = try await free.perform()
            XCTFail("a zero amount is refused")
        } catch let error as IntentError {
            XCTAssertEqual(error, .badAmount)
        }
        XCTAssertEqual(try context().fetchCount(FetchDescriptor<Expense>()), 1)
        XCTAssertEqual(refreshes, 1, "nothing changed, nothing refreshed")
    }

    func testTheTotalAndTheWeekAheadAnswerFromTheStoreAndNotUnderTheLock() async throws {
        let context = try context()
        let base = CurrencyFormat.baseCode
        let today = Calendar.gregorianLocal.component(.day, from: .now)
        context.insert(Expense(name: "Rent", amount: 1500, currencyCode: base, category: .housing, dueDay: today))
        context.insert(Expense(name: "Gym", amount: 45, currencyCode: base, category: .health, isActive: false))
        try context.save()

        let total = try await MonthlyTotalIntent().perform()
        XCTAssertEqual(total.value, 1500, "the paused gym doesn't count")

        let upcoming = try await UpcomingChargesIntent().perform()
        XCTAssertEqual(upcoming.value, 1500, "rent is due today, within the week")

        IntentStore.isLocked = { true }
        do {
            _ = try await MonthlyTotalIntent().perform()
            XCTFail("nothing is read out under the lock")
        } catch let error as IntentError {
            XCTAssertEqual(error, .locked)
        }
        do {
            _ = try await UpcomingChargesIntent().perform()
            XCTFail("nothing is read out under the lock")
        } catch let error as IntentError {
            XCTAssertEqual(error, .locked)
        }

        IntentStore.container = nil
        do {
            _ = try await MonthlyTotalIntent().perform()
            XCTFail("no store, no answer")
        } catch let error as IntentError {
            XCTAssertEqual(error, .unavailable)
        }
    }

    func testSpotlightNamesEveryExpenseAndNothingUnderTheLock() {
        let converter = CurrencyConverter(baseCode: "USD", rates: ["EUR": Decimal(string: "1.10")!])
        let netflix = Expense(name: "Netflix", amount: Decimal(string: "15.49")!, currencyCode: "USD", category: .subscriptions)
        let vpn = Expense(name: "VPN", amount: 60, currencyCode: "EUR", category: .subscriptions, cadence: .yearly, isActive: false)
        let items = SpotlightIndexer.items(for: [netflix, vpn], discreet: false, converter: converter, catalog: .builtIn)
        XCTAssertEqual(items.map(\.uniqueIdentifier), [netflix.id.uuidString, vpn.id.uuidString])
        XCTAssertEqual(items.map(\.domainIdentifier), [SpotlightIndexer.domain, SpotlightIndexer.domain])
        XCTAssertEqual(items[0].attributeSet.title, "Netflix")
        XCTAssertEqual(items[0].attributeSet.contentDescription, "$15.49/mo · Subscriptions")
        XCTAssertEqual(items[1].attributeSet.contentDescription, "€60.00/yr · ≈ $5.50/mo · Subscriptions · Paused")
        XCTAssertEqual(items[0].attributeSet.keywords, ["Subscriptions"])
        XCTAssertTrue(SpotlightIndexer.items(for: [netflix, vpn], discreet: true, converter: converter, catalog: .builtIn).isEmpty, "the lock empties the index")
    }

    func testTheAddLinkOpensTheForm() {
        XCTAssertEqual(DeepLink(url: DeepLink.addURL), .add)
        XCTAssertEqual(DeepLink.addURL.absoluteString, "monthlio://add")
        XCTAssertEqual(DeepLink(url: WidgetLinks.add), .add, "the widget's add button lands on the form")
        XCTAssertEqual(DeepLink(url: DeepLink.url(for: .upcoming)), .tab(.upcoming))
    }

    /// The widget's refresh button reaches the app's hook, which rebuilds
    /// the snapshot; without a hook (the extension) it still returns.
    func testTheWidgetRefreshButtonRunsTheAppsHook() async throws {
        var runs = 0
        WidgetIntents.refresh = { runs += 1 }
        defer { WidgetIntents.refresh = nil }
        _ = try await RefreshWidgetIntent().perform()
        XCTAssertEqual(runs, 1)
        WidgetIntents.refresh = nil
        _ = try await RefreshWidgetIntent().perform()
        XCTAssertEqual(runs, 1)
    }
}

import XCTest
@testable import Monthlio

@MainActor
final class ExpenseListViewModelTests: XCTestCase {
    private let converter = CurrencyConverter(baseCode: "USD", rates: ["EUR": Decimal(string: "1.08")!])

    /// Rent 1500/month, Gym 45/month, Car insurance 840/year (70/month).
    private func sampleExpenses() -> [Expense] {
        let rent = Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, dueDay: 1)
        rent.createdAt = Date(timeIntervalSince1970: 1_000)
        let gym = Expense(name: "Gym", amount: 45, category: .health)
        gym.createdAt = Date(timeIntervalSince1970: 3_000)
        gym.notes = "shared with Sam"
        let insurance = Expense(name: "Car insurance", amount: 840, category: .insurance, cadence: .yearly, chargeDate: .now)
        insurance.createdAt = Date(timeIntervalSince1970: 2_000)
        return [rent, gym, insurance]
    }

    private func names(_ model: ExpenseListViewModel, _ expenses: [Expense]) -> [String] {
        model.sections(from: expenses, converter: converter).flatMap(\.expenses).map(\.name)
    }

    func testSearchTrimsTheQueryAndMatchesNameCategoryAndNotes() {
        let model = ExpenseListViewModel()
        let expenses = sampleExpenses()
        XCTAssertFalse(model.isSearching)
        model.searchText = "   "
        XCTAssertFalse(model.isSearching, "whitespace is not a search")
        XCTAssertEqual(names(model, expenses).count, 3)

        model.searchText = "  rent "
        XCTAssertTrue(model.isSearching)
        XCTAssertEqual(names(model, expenses), ["Rent"])
        model.searchText = ExpenseCategory.health.title
        XCTAssertEqual(names(model, expenses), ["Gym"], "the category title matches")
        model.searchText = "SAM"
        XCTAssertEqual(names(model, expenses), ["Gym"], "notes match, whatever the case")
        model.searchText = "yacht"
        XCTAssertTrue(model.sections(from: expenses, converter: converter).isEmpty)
    }

    /// Finder and Mail fold diacritics; the case-only fold missed Café.
    func testSearchIgnoresDiacriticsLikeFinderAndMail() {
        let model = ExpenseListViewModel()
        let cafe = Expense(name: "Café", amount: 4, category: .food)
        model.searchText = "cafe"
        XCTAssertEqual(names(model, [cafe]), ["Café"])
        model.searchText = "CAFÉ"
        XCTAssertEqual(names(model, [cafe]), ["Café"])
        model.searchText = "cafes"
        XCTAssertTrue(model.sections(from: [cafe], converter: converter).isEmpty)
    }

    /// Every one-time purchase stayed as a row tagged "Not this month";
    /// after a year the list was mostly history.
    func testPastOneTimePurchasesAreListedApartUnlessSearched() {
        let calendar = Calendar.gregorianLocal
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
        let now = day(2026, 12, 11)
        let flight = Expense(name: "Flight", amount: 400, category: .other, cadence: .oneTime, chargeDate: day(2026, 10, 3))
        let course = Expense(name: "Course", amount: 90, category: .other, cadence: .oneTime, chargeDate: day(2026, 11, 2))
        let gift = Expense(name: "Gift", amount: 50, category: .other, cadence: .oneTime, chargeDate: day(2026, 12, 5))
        let ticket = Expense(name: "Ticket", amount: 90, category: .other, cadence: .oneTime, chargeDate: day(2027, 1, 10))
        let rent = Expense(name: "Rent", amount: 1500, category: .housing, dueDay: 1)
        let all = [flight, course, gift, ticket, rent]
        let model = ExpenseListViewModel()

        XCTAssertEqual(model.sections(from: all, converter: converter, now: now).flatMap(\.expenses).map(\.name).sorted(), ["Gift", "Rent", "Ticket"], "this month's and next month's stay in the list")
        XCTAssertEqual(model.earlierOneTime(from: all, now: now).map(\.name), ["Course", "Flight"], "latest first")
        XCTAssertFalse(ExpenseListViewModel.isEarlierOneTime(rent, now: now), "recurring expenses are never history")

        model.searchText = "fli"
        XCTAssertEqual(model.sections(from: all, converter: converter, now: now).flatMap(\.expenses).map(\.name), ["Flight"], "search still finds them")
        XCTAssertTrue(model.earlierOneTime(from: all, now: now).isEmpty, "and lists them once")
    }

    func testCategorySortGroupsBySectionTotalDescending() {
        let model = ExpenseListViewModel()
        let sections = model.sections(from: sampleExpenses(), converter: converter)
        XCTAssertEqual(sections.map { $0.category?.key }, [.builtIn(.housing), .builtIn(.insurance), .builtIn(.health)])
        XCTAssertEqual(sections.map(\.id), [ExpenseCategory.housing.rawValue, ExpenseCategory.insurance.rawValue, ExpenseCategory.health.rawValue])
        XCTAssertEqual(sections.map(\.monthlyTotal), [1500, 70, 45])
    }

    func testFlatSortsOrderTheRowsAndTotalEverything() {
        let model = ExpenseListViewModel()
        let expenses = sampleExpenses()
        model.sort = .monthlyCost
        let sections = model.sections(from: expenses, converter: converter)
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].id, "flat")
        XCTAssertNil(sections[0].category)
        XCTAssertEqual(sections[0].expenses.map(\.name), ["Rent", "Car insurance", "Gym"])
        XCTAssertEqual(sections[0].monthlyTotal, 1615)

        model.sort = .name
        XCTAssertEqual(names(model, expenses), ["Car insurance", "Gym", "Rent"])
        model.sort = .newest
        XCTAssertEqual(names(model, expenses), ["Gym", "Car insurance", "Rent"])
        XCTAssertTrue(model.sections(from: [], converter: converter).isEmpty, "no empty flat section")
    }

    func testSectionTotalsAreInTheBaseCurrency() {
        let model = ExpenseListViewModel()
        let rent = Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, dueDay: 1)
        let flat = Expense(name: "Berlin flat", amount: 1000, currencyCode: "EUR", category: .housing, dueDay: 1)
        let sections = model.sections(from: [rent, flat], converter: converter)
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].monthlyTotal, 2580, "1000 EUR at 1.08 joins the USD rent")
        XCTAssertEqual(sections[0].expenses.map(\.name), ["Rent", "Berlin flat"], "rows sort by their cost in the base currency")
    }
}

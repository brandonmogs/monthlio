import XCTest
@testable import Monthlio

@MainActor
final class DashboardViewModelTests: XCTestCase {
    private let converter = CurrencyConverter(baseCode: "USD")

    /// Housing 1500, health 45, subscriptions 15: slices in that order.
    private func expenses() -> [Expense] {
        [
            Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, dueDay: 1),
            Expense(name: "Gym", amount: 45, category: .health),
            Expense(name: "Netflix", amount: 15, category: .subscriptions),
        ]
    }

    func testTheSummaryTotalsTheMonth() {
        let summary = DashboardViewModel().summary(for: expenses(), converter: converter)
        XCTAssertEqual(summary.total, 1560)
        XCTAssertEqual(summary.activeCount, 3)
        XCTAssertEqual(summary.slices.map(\.category), [.builtIn(.housing), .builtIn(.health), .builtIn(.subscriptions)])
    }

    func testAnAngleSelectsTheSliceThatCoversIt() {
        let model = DashboardViewModel()
        let slices = model.summary(for: expenses(), converter: converter).slices
        model.selectedAngle = 10
        model.handleAngleSelection(10, slices: slices)
        XCTAssertEqual(model.selectedCategory, .builtIn(.housing), "0 to 1500 is housing")
        XCTAssertNil(model.selectedAngle, "the raw angle is reset once handled")

        model.handleAngleSelection(1530, slices: slices)
        XCTAssertEqual(model.selectedCategory, .builtIn(.health), "1500 to 1545 is health")
        model.handleAngleSelection(1530, slices: slices)
        XCTAssertNil(model.selectedCategory, "tapping the selected slice again clears it")

        model.handleAngleSelection(9_999, slices: slices)
        XCTAssertEqual(model.selectedCategory, .builtIn(.subscriptions), "past the end lands on the last slice")
        model.handleAngleSelection(nil, slices: slices)
        XCTAssertEqual(model.selectedCategory, .builtIn(.subscriptions), "a nil angle changes nothing")
    }

    func testTheSelectionTogglesAndClearsWhenItsSliceDisappears() {
        let model = DashboardViewModel()
        model.toggle(.builtIn(.health))
        XCTAssertEqual(model.selectedCategory, .builtIn(.health))
        model.toggle(.builtIn(.health))
        XCTAssertNil(model.selectedCategory)

        model.toggle(.builtIn(.housing))
        let slices = model.summary(for: expenses(), converter: converter).slices
        model.reconcileSelection(with: slices)
        XCTAssertEqual(model.selectedCategory, .builtIn(.housing), "a slice that is still there keeps its selection")
        model.reconcileSelection(with: slices.filter { $0.category != .builtIn(.housing) })
        XCTAssertNil(model.selectedCategory, "the last housing expense was deleted")
    }

    func testVisibleExpensesFollowTheSelectionAndSortByCost() {
        let model = DashboardViewModel()
        let all = expenses()
        XCTAssertEqual(model.visibleExpenses(from: all, converter: converter).map(\.name), ["Rent", "Gym", "Netflix"])
        model.selectedCategory = .builtIn(.health)
        XCTAssertEqual(model.visibleExpenses(from: all, converter: converter).map(\.name), ["Gym"])
    }
}

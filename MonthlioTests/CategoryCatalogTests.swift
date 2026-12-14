import SwiftData
import SwiftUI
import XCTest
@testable import Monthlio

@MainActor
final class CategoryCatalogTests: XCTestCase {
    private let converter = CurrencyConverter(baseCode: "USD")
    private let churchID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!

    private var catalog: CategoryCatalog {
        CategoryCatalog(entries: [
            CategoryCatalog.Entry(id: churchID, name: "Church", symbol: "building.columns.fill", colorHex: "#5856D6", sortOrder: 1),
            CategoryCatalog.Entry(id: UUID(), name: "Alimony", symbol: "person.2.fill", colorHex: "#FF9500", sortOrder: 0),
        ])
    }

    func testAnExpenseCountsUnderItsCustomCategoryWhileItExists() {
        let tithe = Expense(name: "Tithe", amount: 200, category: .other, dueDay: 1, customCategoryID: churchID)
        XCTAssertEqual(catalog.key(for: tithe), .custom(churchID))
        XCTAssertEqual(catalog.display(for: tithe).title, "Church")
        XCTAssertEqual(catalog.display(for: tithe).symbol, "building.columns.fill")
        XCTAssertEqual(catalog.color(of: tithe), Color(hex: "#5856D6"))
        XCTAssertEqual(catalog.ordered.map(\.name), ["Alimony", "Church"], "the user's order")

        XCTAssertEqual(CategoryCatalog.builtIn.key(for: tithe), .builtIn(.other), "a category this device doesn't have falls back to the built-in one")
        XCTAssertEqual(CategoryCatalog.builtIn.display(for: tithe).title, ExpenseCategory.other.title)
        tithe.colorHex = "#FF3B30"
        XCTAssertEqual(catalog.color(of: tithe), Color(hex: "#FF3B30"), "the expense's own colour wins")
    }

    func testTheBreakdownAndTheListGroupByTheCustomCategory() {
        let tithe = Expense(name: "Tithe", amount: 200, category: .other, dueDay: 1, customCategoryID: churchID)
        let rent = Expense(name: "Rent", amount: 1500, category: .housing, dueDay: 1)
        let gift = Expense(name: "Gift", amount: 50, category: .other)

        let slices = ExpenseCalculator.categoryBreakdown([tithe, rent, gift], converter: converter, catalog: catalog)
        XCTAssertEqual(slices.map(\.category), [.builtIn(.housing), .custom(churchID), .builtIn(.other)])
        XCTAssertEqual(slices[1].display.title, "Church")
        XCTAssertEqual(slices[1].amount, 200)
        XCTAssertEqual(ExpenseCalculator.categoryBreakdown([tithe, rent, gift], converter: converter).map(\.category), [.builtIn(.housing), .builtIn(.other)], "without the catalog the tithe is Other")

        let model = ExpenseListViewModel()
        let sections = model.sections(from: [tithe, rent, gift], converter: converter, catalog: catalog)
        XCTAssertEqual(sections.map(\.id), ["housing", "custom:" + churchID.uuidString, "other"])
        XCTAssertEqual(sections[1].category?.title, "Church")
        model.searchText = "chur"
        XCTAssertEqual(model.sections(from: [tithe, rent, gift], converter: converter, catalog: catalog).flatMap(\.expenses).map(\.name), ["Tithe"], "search finds the custom category's name")

        let dashboard = DashboardViewModel()
        dashboard.selectedCategory = .custom(churchID)
        XCTAssertEqual(dashboard.visibleExpenses(from: [tithe, rent, gift], converter: converter, catalog: catalog).map(\.name), ["Tithe"])
    }

    func testBudgetsKeyByCustomCategoryAndOldBuildsReadThemAsOther() throws {
        let budget = CategoryBudget(key: .custom(churchID), cap: 250)
        XCTAssertEqual(budget.categoryRaw, "custom:" + churchID.uuidString)
        XCTAssertEqual(budget.key, .custom(churchID))
        XCTAssertEqual(budget.category, .other, "a 1.7 build reads the row as Other")
        let food = CategoryBudget(category: .food, cap: 500)
        XCTAssertEqual([budget, food].byKey, [.custom(churchID): 250, .builtIn(.food): 500])
        XCTAssertEqual([budget, food].byCategory, [.food: 500], "the built-in lookup leaves custom budgets out")

        let container = try TestContainer.make()
        let context = container.mainContext
        XCTAssertEqual(try RowCommit.budget(cap: 300, key: .custom(churchID), rows: [], in: context), .written)
        XCTAssertEqual(try context.fetch(FetchDescriptor<CategoryBudget>()).first?.key, .custom(churchID))
    }

    func testCategoryKeysRoundTripThroughTheirRawValues() {
        for category in ExpenseCategory.allCases {
            XCTAssertEqual(CategoryKey(rawValue: category.rawValue), .builtIn(category))
        }
        XCTAssertEqual(CategoryKey(rawValue: "custom:" + churchID.uuidString), .custom(churchID))
        XCTAssertNil(CategoryKey(rawValue: "custom:nope"))
        XCTAssertNil(CategoryKey(rawValue: "miscellaneous"))
        XCTAssertEqual(CategoryKey.custom(churchID).customID, churchID)
        XCTAssertNil(CategoryKey.builtIn(.food).customID)
        XCTAssertEqual(catalog.allDisplays.count, 2 + ExpenseCategory.allCases.count)
        XCTAssertEqual(catalog.allDisplays.first?.title, "Alimony", "the user's own first")
    }

    func testTheCSVCarriesACustomCategoryByNameAndReadsItBack() throws {
        let tithe = Expense(name: "Tithe", amount: 200, currencyCode: "USD", category: .other, dueDay: 1, customCategoryID: churchID)
        let rent = Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, dueDay: 1)
        let csv = CSVExporter.csv(from: [tithe, rent], converter: converter, catalog: catalog)
        let lines = csv.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines[1].contains(",Church,"), lines[1])
        XCTAssertTrue(lines[2].contains(",housing,"), lines[2])

        let preview = try CSVImporter.preview(csv, baseCurrency: "USD", categories: catalog.ordered)
        XCTAssertEqual(preview.expenses.map(\.customCategoryID), [churchID, nil])
        XCTAssertEqual(preview.expenses.map(\.category), [.other, .housing])

        let elsewhere = try CSVImporter.preview(csv, baseCurrency: "USD")
        XCTAssertEqual(elsewhere.expenses.map(\.customCategoryID), [nil, nil], "a device without the category keeps the row as Other")
        XCTAssertEqual(elsewhere.expenses[0].category, .other)

        // The container must outlive the context it hands out.
        let container = try TestContainer.make()
        let context = container.mainContext
        try CSVImporter.commit(preview, into: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.name == "Tithe" })).first?.customCategoryID, churchID)
    }

    func testTheWidgetSnapshotCarriesTheCustomSymbolAndColour() {
        let tithe = Expense(name: "Tithe", amount: 200, currencyCode: "USD", category: .other, dueDay: 1, customCategoryID: churchID)
        let open = WidgetSnapshotWriter.snapshot(expenses: [tithe], discreet: false, converter: converter, catalog: catalog)
        XCTAssertEqual(open.charges.first?.symbol, "building.columns.fill")
        XCTAssertEqual(open.charges.first?.colorHex, "#5856D6", "the category's colour stands in for a row without its own")
        XCTAssertEqual(open.charges.first?.symbolName, "building.columns.fill")
        XCTAssertEqual(open.charges.first?.category, ExpenseCategory.other.rawValue, "the built-in underneath still travels")

        tithe.colorHex = "#FF3B30"
        XCTAssertEqual(WidgetSnapshotWriter.snapshot(expenses: [tithe], discreet: false, converter: converter, catalog: catalog).charges.first?.colorHex, "#FF3B30")
        let discreet = WidgetSnapshotWriter.snapshot(expenses: [tithe], discreet: true, converter: converter, catalog: catalog)
        XCTAssertNil(discreet.charges.first?.symbol)
        XCTAssertNil(discreet.charges.first?.colorHex)
        XCTAssertEqual(discreet.charges.first?.symbolName, ExpenseCategory.other.symbol)
        let plain = WidgetSnapshotWriter.snapshot(expenses: [tithe], discreet: false, converter: converter)
        XCTAssertNil(plain.charges.first?.symbol, "no catalog, no custom symbol")
    }

    func testEveryOfferedSymbolExists() {
        XCTAssertEqual(Set(CustomCategory.symbols).count, CustomCategory.symbols.count, "no symbol twice")
        XCTAssertTrue(CustomCategory.symbols.contains(CustomCategory.defaultSymbol))
        for symbol in CustomCategory.symbols {
            XCTAssertNotNil(UIImage(systemName: symbol), "no SF Symbol named \(symbol)")
        }
    }

    func testTheCatalogReadsTheRowsInTheUsersOrderAndOnceEach() throws {
        let container = try TestContainer.make()
        let context = container.mainContext
        context.insert(CustomCategory(id: churchID, name: "Church", sortOrder: 2))
        context.insert(CustomCategory(id: churchID, name: "Church", sortOrder: 2))
        context.insert(CustomCategory(name: "Pets", sortOrder: 1))
        context.insert(CustomCategory(name: "Alimony", sortOrder: 1))
        try context.save()
        let catalog = CategoryCatalog(try context.fetch(FetchDescriptor<CustomCategory>()))
        XCTAssertEqual(catalog.ordered.map(\.name), ["Alimony", "Pets", "Church"])
        XCTAssertEqual(CustomCategory.all(in: context).map(\.name), ["Alimony", "Pets", "Church"])
    }
}

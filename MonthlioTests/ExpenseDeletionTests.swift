import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class ExpenseDeletionTests: XCTestCase {
    func testADeletedExpenseIsRememberedForUndoAndGone() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: MonthlioApp.schema, configurations: config)
        let context = container.mainContext
        let expense = Expense(name: "Rent", amount: 1500, currencyCode: "USD", category: .housing, dueDay: 1)
        context.insert(expense)
        try context.save()
        let buffer = DeletedExpenseBuffer()

        let notice = ExpenseDeletion.perform(expense, in: context, buffer: buffer)

        XCTAssertNil(notice, "a saved deletion has nothing to report")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Expense>()), 0)
        XCTAssertEqual(buffer.pending.count, 1, "the undo bar offers it")
        XCTAssertEqual(buffer.undo(in: context).count, 1, "and undo brings it back")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Expense>()), 1)
    }
}

import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class FieldDraftTests: XCTestCase {
    private var container: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let container = try TestContainer.make()
        self.container = container
        return container.mainContext
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    /// Base USD, 1 EUR = 1.08 USD. The base becomes GBP: the EUR row's rows
    /// are now the GBP ones (none), its state still 1.08. Leaving the
    /// screen used to write 1 EUR = 1.08 GBP. A seed is not an edit.
    func testASeedIsNeverWrittenSoABaseSwitchLeavesTheNewBaseAlone() throws {
        let context = try makeContext()
        var draft = FieldDraft<Decimal?>(stored: Decimal(string: "1.08"))
        XCTAssertFalse(draft.isEdited)

        // The base switched: the row now holds GBP rows, which are empty.
        draft.storeChanged(to: nil, editing: false)

        XCTAssertNil(draft.value, "the field shows the new base's rate, which is none")
        XCTAssertFalse(draft.isEdited)
        if draft.isEdited {
            _ = try RowCommit.rate(draft.value, code: "EUR", base: "GBP", rows: [], in: context)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExchangeRate>()), 0, "nothing written for the new base")
    }

    /// Category budgets open showing Food 500; the other device saves 600
    /// and the import lands. The field used to keep 500 and write it back
    /// when the row scrolled off, undoing the other device's edit.
    func testAStoreChangeWhileNotEditingReplacesTheValueAndIsNotAnEdit() {
        var draft = FieldDraft<Decimal?>(stored: 500)
        draft.storeChanged(to: 600, editing: false)
        XCTAssertEqual(draft.value, 600)
        XCTAssertFalse(draft.isEdited, "nothing to write back")
    }

    func testAValueBeingTypedOutlivesAStoreChange() {
        var draft = FieldDraft<Decimal?>(stored: 500)
        draft.typed(550)
        XCTAssertTrue(draft.isEdited)
        draft.storeChanged(to: 600, editing: true)
        XCTAssertEqual(draft.value, 550, "the user's figure stays while they type")
        XCTAssertTrue(draft.isEdited, "and is written when the field is left")
    }

    func testCommittingOrResettingForgetsTheEdit() {
        var draft = FieldDraft<Decimal?>(stored: 500)
        draft.typed(nil)
        XCTAssertNil(draft.value, "clearing the field is an edit too")
        XCTAssertTrue(draft.isEdited)
        draft.committed()
        XCTAssertFalse(draft.isEdited)

        draft.typed(-1)
        draft.reset(to: 500)
        XCTAssertEqual(draft.value, 500, "a refused write shows the stored value again")
        XCTAssertFalse(draft.isEdited)
    }
}

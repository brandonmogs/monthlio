import SwiftData
import SwiftUI

/// The one way a view deletes an expense: remembered for undo, removed,
/// saved. A refused save takes the undo offer back, warns, and hands back
/// the notice to show, so the dashboard, the list and the form keep only
/// their animation and where the notice goes.
@MainActor
enum ExpenseDeletion {
    static func perform(_ expense: Expense, in context: ModelContext, buffer: DeletedExpenseBuffer) -> DataNotice? {
        // The history goes with the expense, and comes back with an undo.
        let history = PriceHistory.changes(for: expense.id, in: context)
        buffer.remember(expense, priceChanges: history)
        for change in history { context.delete(change) }
        context.delete(expense)
        if let error = context.saveReporting("the expense deletion") {
            buffer.dismiss()
            Haptics.warning()
            return DataNotice(title: String(localized: "Couldn't delete"), message: Text(error.localizedDescription))
        }
        Haptics.impact()
        return nil
    }
}

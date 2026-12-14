import AppIntents
import SwiftUI
import WidgetKit

/// A Control Center and Lock Screen button that opens Monthlio on a new
/// expense. Controls are iOS 18; the bundle adds it only there.
@available(iOS 18.0, *)
struct MonthlioAddControl: ControlWidget {
    static let kind = "MonthlioAddControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenAddExpenseIntent()) {
                Label("Add Expense", systemImage: "plus")
            }
        }
        .displayName("Add Expense")
        .description("Opens Monthlio on a new expense.")
    }
}

/// Opens the app on the add form through `monthlio://add`.
@available(iOS 18.0, *)
struct OpenAddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Expense"
    static let description = IntentDescription("Opens Monthlio on a new expense.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "monthlio://add")!))
    }
}

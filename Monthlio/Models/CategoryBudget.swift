import Foundation
import SwiftData

/// Optional monthly cap for one category. Absence means "no budget".
extension MonthlioSchemaV1 {
    @Model
    final class CategoryBudget {
        var categoryRaw: String = ExpenseCategory.other.rawValue
        var cap: Decimal = 0

        init(category: ExpenseCategory, cap: Decimal) {
            self.categoryRaw = category.rawValue
            self.cap = cap
        }

        /// A budget for one of the user's own categories keeps its key in
        /// the same string column ("custom:<uuid>"), so it needs no field
        /// of its own; a build from before custom categories reads such a
        /// row as Other.
        init(key: CategoryKey, cap: Decimal) {
            self.categoryRaw = key.rawValue
            self.cap = cap
        }

        var category: ExpenseCategory {
            get { ExpenseCategory(rawValue: categoryRaw) ?? .other }
            set { categoryRaw = newValue.rawValue }
        }

        var key: CategoryKey {
            CategoryKey(rawValue: categoryRaw) ?? .builtIn(.other)
        }
    }
}

typealias CategoryBudget = MonthlioSchemaV1.CategoryBudget

extension Array where Element == CategoryBudget {
    /// Quick lookup keyed by built-in category. Duplicates (possible after
    /// a sync merge) resolve to the larger cap.
    var byCategory: [ExpenseCategory: Decimal] {
        Dictionary(filter { $0.key.builtIn != nil }.map { ($0.category, $0.cap) }, uniquingKeysWith: { Swift.max($0, $1) })
    }

    /// Every budget, the user's own categories included, by key.
    var byKey: [CategoryKey: Decimal] {
        Dictionary(map { ($0.key, $0.cap) }, uniquingKeysWith: { Swift.max($0, $1) })
    }

    /// The row `byCategory` takes its cap from when duplicates exist, so
    /// the editor edits what the dashboard shows.
    var primary: CategoryBudget? {
        self.max { $0.cap < $1.cap }
    }
}

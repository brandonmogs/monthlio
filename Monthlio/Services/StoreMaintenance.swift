import Foundation
import SwiftData

/// Collapses rows that CloudKit merges can duplicate. Nothing is `.unique`
/// in a CloudKit-backed store, so two devices that insert before their
/// first sync, or two devices restoring the same backup, leave two rows
/// per identity. Runs at launch and whenever a row count changes.
///
/// Every rule is device-independent: the survivor is chosen by a synced
/// value (older creation, larger cap, newer update), never by local row
/// order, and ties are left alone. A local tie-break would make each
/// device keep its own copy and delete the other's, and once both deletes
/// sync the row is gone everywhere.
///
/// Timestamps within `timestampTolerance` of each other count as a tie:
/// a backup writes dates with millisecond precision while `Date.now`
/// carries more, so a restored copy of a row is a hair "older" than its
/// original. Without the tolerance the live row would lose to its own
/// backup copy the moment sync carried both, and that delete would sync.
@MainActor
enum StoreMaintenance {
    nonisolated static let timestampTolerance: TimeInterval = 0.001

    struct Report: Equatable {
        var expensesRemoved = 0
        var budgetsRemoved = 0
        var snapshotsRemoved = 0
        var settingsRemoved = 0
        var ratesRemoved = 0
        var categoriesRemoved = 0
        var priceChangesRemoved = 0

        var isEmpty: Bool {
            expensesRemoved == 0 && budgetsRemoved == 0 && snapshotsRemoved == 0 && settingsRemoved == 0 && ratesRemoved == 0
                && categoriesRemoved == 0 && priceChangesRemoved == 0
        }
    }

    @discardableResult
    static func deduplicate(in context: ModelContext) -> Report {
        var report = Report()

        // Expenses: one row per UUID; the oldest creation (the original)
        // stays and copies created clearly later go.
        if let expenses = try? context.fetch(FetchDescriptor<Expense>()) {
            for rows in Dictionary(grouping: expenses, by: \.id).values where rows.count > 1 {
                guard let oldest = rows.map(\.createdAt).min() else { continue }
                for row in rows where row.createdAt.timeIntervalSince(oldest) > timestampTolerance {
                    context.delete(row)
                    report.expensesRemoved += 1
                }
            }
        }

        // Budgets: one row per category, keeping the cap the dashboard
        // shows; strictly smaller caps go.
        if let budgets = try? context.fetch(FetchDescriptor<CategoryBudget>()) {
            for rows in Dictionary(grouping: budgets, by: \.categoryRaw).values where rows.count > 1 {
                guard let largest = rows.map(\.cap).max() else { continue }
                for row in rows where row.cap < largest {
                    context.delete(row)
                    report.budgetsRemoved += 1
                }
            }
        }

        // Snapshots: one row per month. Two devices that ran alone before
        // their first sync hold different partial totals for the same past
        // month; the larger one came from the device that knew more
        // expenses, so it stays. Equal totals keep the newest update, with
        // near-identical timestamps a tie. Totals compare in minor units:
        // a row that was just written and its copy read back from SQLite
        // differ past the 15th digit and are the same figure.
        if let snapshots = try? context.fetch(FetchDescriptor<MonthSnapshot>()) {
            for rows in Dictionary(grouping: snapshots, by: \.key).values where rows.count > 1 {
                guard let best = rows.max(by: { ($0.roundedTotal, $0.updatedAt) < ($1.roundedTotal, $1.updatedAt) }) else { continue }
                for row in rows where row.roundedTotal < best.roundedTotal || (row.roundedTotal == best.roundedTotal && best.updatedAt.timeIntervalSince(row.updatedAt) > timestampTolerance) {
                    context.delete(row)
                    report.snapshotsRemoved += 1
                }
            }
        }

        // Rates: one row per code and base, keeping the most recent edit,
        // which is the row the converter uses (`CurrencyStore.update`);
        // rows edited clearly earlier go, near-identical timestamps a tie.
        if let rates = try? context.fetch(FetchDescriptor<ExchangeRate>()) {
            for rows in Dictionary(grouping: rates, by: { "\($0.code)|\($0.baseCode)" }).values where rows.count > 1 {
                guard let newest = rows.newest else { continue }
                for row in rows where newest.updatedAt.timeIntervalSince(row.updatedAt) > timestampTolerance {
                    context.delete(row)
                    report.ratesRemoved += 1
                }
            }
        }

        // Custom categories: one row per UUID, as expenses.
        if let categories = try? context.fetch(FetchDescriptor<CustomCategory>()) {
            for rows in Dictionary(grouping: categories, by: \.id).values where rows.count > 1 {
                guard let oldest = rows.map(\.createdAt).min() else { continue }
                for row in rows where row.createdAt.timeIntervalSince(oldest) > timestampTolerance {
                    context.delete(row)
                    report.categoriesRemoved += 1
                }
            }
        }

        // Price changes: one row per UUID, and one row per change. Two
        // devices that each turned a legacy `previousAmount` into history
        // wrote the same change under two ids; the row with the smaller id
        // stays, a choice every device makes the same way from synced
        // values. Rows are never edited, so any copy is as good as another.
        if let changes = try? context.fetch(FetchDescriptor<PriceChange>()) {
            var kept: [String: PriceChange] = [:]
            for row in changes.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
                let key = "\(row.expenseID)|\(row.changedAt.timeIntervalSince1970)|\(row.previousAmount)|\(row.newAmount)|\(row.currencyCode)"
                if kept[key] == nil {
                    kept[key] = row
                } else {
                    context.delete(row)
                    report.priceChangesRemoved += 1
                }
            }
        }

        let settingsRows = (try? context.fetchCount(FetchDescriptor<AppSettings>())) ?? 0
        if settingsRows > 1 {
            AppSettings.deduplicate(in: context)
            report.settingsRemoved = settingsRows - ((try? context.fetchCount(FetchDescriptor<AppSettings>())) ?? settingsRows)
        }

        if !report.isEmpty { context.saveReporting("the duplicate clean-up") }
        return report
    }
}

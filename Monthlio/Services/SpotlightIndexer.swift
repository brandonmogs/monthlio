import CoreSpotlight
import Foundation
import UniformTypeIdentifiers
import os

private let log = Logger(subsystem: "com.monthlio.app", category: "spotlight")

/// Every expense as a Spotlight result, "Netflix · $15.49/mo · Subscriptions",
/// refreshed from the same sync pass as the widget snapshot and opened
/// through the expense link. With the lock on the index is emptied: a
/// search field is not behind Face ID.
@MainActor
enum SpotlightIndexer {
    nonisolated static let domain = "com.monthlio.expense"
    /// What was last indexed, so an unchanged list is not re-sent.
    private static var lastFingerprint: Int?

    /// Pure: the items for the expenses; none under the lock.
    nonisolated static func items(for expenses: [Expense], discreet: Bool, converter: CurrencyConverter, catalog: CategoryCatalog) -> [CSSearchableItem] {
        guard !discreet else { return [] }
        return expenses.map { expense in
            let attributes = CSSearchableItemAttributeSet(contentType: .text)
            attributes.title = expense.name
            attributes.contentDescription = description(of: expense, converter: converter, catalog: catalog)
            attributes.keywords = [catalog.display(for: expense).title]
            let item = CSSearchableItem(uniqueIdentifier: expense.id.uuidString, domainIdentifier: domain, attributeSet: attributes)
            item.expirationDate = .distantFuture
            return item
        }
    }

    /// "$15.49/mo · Subscriptions", with "≈ $17.04/mo" for another
    /// currency and "Paused" for a cancelled one.
    nonisolated static func description(of expense: Expense, converter: CurrencyConverter, catalog: CategoryCatalog) -> String {
        var parts = [expense.amount.currencyString(in: expense.currencyCode) + expense.cadence.shortSuffix]
        if expense.cadence.isRecurring, expense.currencyCode != converter.baseCode, converter.hasRate(for: expense.currencyCode) {
            parts.append("≈ \(converter.monthlyCostInBase(of: expense).roundedForBase.currencyString)/mo")
        }
        parts.append(catalog.display(for: expense).title)
        if !expense.isActive { parts.append(String(localized: "Paused")) }
        return parts.joined(separator: " · ")
    }

    /// Replaces the index with the expenses as they are now, when they
    /// changed since the last pass. Nothing is indexed on a UI test run.
    static func update(expenses: [Expense], discreet: Bool, converter: CurrencyConverter, catalog: CategoryCatalog) {
        guard !SyncPreference.isThrowawayRun, CSSearchableIndex.isIndexingAvailable() else { return }
        let items = items(for: expenses, discreet: discreet, converter: converter, catalog: catalog)
        var hasher = Hasher()
        for item in items {
            hasher.combine(item.uniqueIdentifier)
            hasher.combine(item.attributeSet.title)
            hasher.combine(item.attributeSet.contentDescription)
        }
        let fingerprint = hasher.finalize()
        guard fingerprint != lastFingerprint else { return }
        lastFingerprint = fingerprint
        let index = CSSearchableIndex.default()
        Task {
            do {
                try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
                if !items.isEmpty { try await index.indexSearchableItems(items) }
            } catch {
                lastFingerprint = nil
                log.error("Couldn't update the Spotlight index: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

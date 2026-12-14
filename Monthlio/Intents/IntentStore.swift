import Foundation
import SwiftData

/// What the intents work on: the container the app opened at launch, the
/// lock, and what to refresh after a change made without the root view
/// up (Siri adding an expense while the app is in the background). The
/// hooks are variables so the tests can stand in for the store and the
/// side effects.
@MainActor
enum IntentStore {
    /// Set by `MonthlioApp.init`; an intent runs in the app's process, so
    /// the app's own container is the store.
    static var container: ModelContainer?
    /// Whether the app lock is on: nothing is read out loud then.
    static var isLocked: () -> Bool = { DeviceSettings.isLockEnabled() }
    /// Runs after an intent changed the store: the widget snapshot, the
    /// Spotlight index and the reminders, as `RootTabView.sync` would.
    static var refreshAfterChange: @MainActor (ModelContext) async -> Void = { await refresh(in: $0) }

    static func context() throws -> ModelContext {
        guard let container else { throw IntentError.unavailable }
        return container.mainContext
    }

    /// The converter the app would use: the base currency and its rates.
    static func converter(in context: ModelContext) -> CurrencyConverter {
        let store = CurrencyStore()
        store.update(settings: AppSettings.existing(in: context), rates: (try? context.fetch(FetchDescriptor<ExchangeRate>())) ?? [])
        return store.converter
    }

    static func catalog(in context: ModelContext) -> CategoryCatalog {
        CategoryCatalog(CustomCategory.all(in: context))
    }

    private static func refresh(in context: ModelContext) async {
        guard let expenses = try? context.fetch(FetchDescriptor<Expense>()) else { return }
        let converter = converter(in: context)
        let catalog = catalog(in: context)
        let discreet = isLocked()
        WidgetSnapshotWriter.update(expenses: expenses, discreet: discreet, converter: converter, catalog: catalog)
        // The process may be suspended as soon as the intent returns.
        WidgetSnapshotWriter.flush()
        SpotlightIndexer.update(expenses: expenses, discreet: discreet, converter: converter, catalog: catalog)
        let defaults = DeviceSettings.standard
        await NotificationScheduler.shared.reschedule(
            for: expenses,
            enabled: defaults.bool(forKey: DeviceSettings.remindersEnabledKey),
            discreet: discreet,
            hour: DeviceSettings.reminderHour(),
            digest: DeviceSettings.isWeeklyDigestEnabled(),
            converter: converter
        )
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case unavailable
    case locked
    case emptyName
    case badAmount

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .unavailable: "Monthlio couldn't open its data. Open the app once and try again."
        case .locked: "Monthlio is locked. Open the app to see this."
        case .emptyName: "The expense needs a name."
        case .badAmount: "The amount has to be more than zero."
        }
    }
}

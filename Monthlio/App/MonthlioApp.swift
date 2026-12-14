import SwiftData
import SwiftUI
import os

private let log = Logger(subsystem: "com.monthlio.app", category: "store")

@main
struct MonthlioApp: App {
    private let container: ModelContainer
    @State private var lock: AppLockService
    @State private var pro: ProStore
    /// What launch found out; the views read it from the environment.
    @State private var launch: LaunchState

    static let schema = Schema(versionedSchema: MonthlioSchemaV6.self)

    init() {
        let options = LaunchOptions.current
        let launch = LaunchState()
        // UI tests pass -MonthlioInMemory and must leave the device's stores alone.
        if !options.inMemory {
            let adoption = MonthlioApp.adoptGroupStoreIfNeeded()
            launch.mergedLegacyFlags = (adoption.legacyLock, adoption.legacyReminders)
            launch.groupMergeFailure = adoption.mergeFailure
        }
        var storeExists = MonthlioApp.defaultStoreExists
        #if DEBUG
        // A throwaway run (-MonthlioInMemory or -MonthlioFreshInstall) gets
        // its fresh preference suite from SyncPreference.standard; it also
        // keeps the widget snapshot out of the App Group and its automatic
        // backups out of Documents, and counts as a new install.
        if SyncPreference.isThrowawayRun {
            WidgetSnapshotWriter.storeURL = FileManager.default.temporaryDirectory.appending(path: "monthlio-test-widget-snapshot.json")
            AutomaticBackups.directory = FileManager.default.temporaryDirectory.appending(path: "monthlio-test-backups")
            storeExists = false
        }
        #endif
        SyncPreference.migrateIfNeeded(storeExists: storeExists)
        // Before the container: its first CloudKit import can start as it
        // comes up, and the monitor must see that start to hold off
        // recording the month until the import ends.
        SyncStatusMonitor.shared.start()
        container = MonthlioApp.makeContainer(cloud: SyncPreference.isEnabled(), launch: launch)
        _pro = State(initialValue: ProStore())
        // Reminders are shown while the app is open and a tap opens the
        // expense; installed before launch finishes so a tap that starts
        // the app is delivered too. Mark Cancelled reaches the store
        // through this closure, with or without a scene up.
        NotificationRouter.shared.install()
        // Siri and the Shortcuts app run the intents in this process, on
        // this container; the widget's refresh button lands here too.
        IntentStore.container = container
        let mainContext = container.mainContext
        WidgetIntents.refresh = { await IntentStore.refreshAfterChange(mainContext) }
        NotificationRouter.shared.performAction = { action, expenseID in
            NotificationRouter.perform(action, on: expenseID, in: mainContext)
        }

        #if DEBUG
        SampleData.seedIfNeeded(in: container.mainContext)
        #endif

        // Read-only: creating the row here would race the first CloudKit
        // import on a new device and leave two settings rows.
        let settings = AppSettings.existing(in: container.mainContext)
        let baseCode = settings?.resolvedBaseCurrencyCode ?? CurrencyFormat.localeCode
        CurrencyFormat.baseCode = baseCode
        Expense.backfillCurrencyCodes(in: container.mainContext, base: baseCode)
        Expense.adoptCivilChargeDays(in: container.mainContext)
        ExchangeRate.backfillBaseCodes(in: container.mainContext, base: baseCode)
        PriceHistory.adoptLegacyChanges(in: container.mainContext)

        // The lock and reminders are device settings; adopt what the synced
        // row carried (on either store, if a 1.3 group store was merged),
        // once, and only a lock this device can open. Remove this adoption,
        // LaunchState.mergedLegacyFlags and migrateIfNeeded one release after
        // 1.5 has reached every active device; the AppSettings fields stay.
        let canAuthenticate = DeviceAuthenticator().canAuthenticate
        DeviceSettings.migrateIfNeeded(
            lockWasEnabled: (settings?.requireAuthentication ?? false) || launch.mergedLegacyFlags.lock,
            remindersWereEnabled: (settings?.notificationsEnabled ?? false) || launch.mergedLegacyFlags.reminders,
            canAuthenticate: canAuthenticate
        )
        let lockState = DeviceSettings.resolveLock(canAuthenticate: canAuthenticate)
        launch.lockTurnedOffForMissingPasscode = lockState.turnedOffForMissingPasscode
        var lockEnabled = lockState.enabled
        var startsLocked = true
        var grace = DeviceSettings.lockGrace().seconds
        // -MonthlioLocked starts locked; -MonthlioLockEnabled starts unlocked
        // with the lock on, and -MonthlioLockGrace <seconds> sets its grace,
        // so a UI test can leave and return without a biometric prompt.
        if options.locked { lockEnabled = true }
        if options.lockEnabled {
            lockEnabled = true
            startsLocked = false
        }
        if let seconds = options.lockGrace { grace = seconds }
        _lock = State(initialValue: AppLockService(isEnabled: lockEnabled, gracePeriod: grace, startsLocked: startsLocked))
        _launch = State(initialValue: launch)
    }

    /// The store's location: the app's own Application Support folder, as in
    /// 1.0 through 1.2. SwiftData's default configuration moves the store
    /// into the App Group container as soon as an app has that entitlement,
    /// which 1.3 added for widgets; without this explicit URL, every user
    /// updating from 1.2 would have opened a new, empty store while their
    /// data sat untouched in the old file.
    nonisolated static var storeURL: URL {
        URL.applicationSupportDirectory.appending(path: "default.store")
    }

    /// Where SwiftData's default configuration put the store on builds that
    /// carried the App Group entitlement (the 1.3 builds before this fix).
    nonisolated static var groupStoreURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.appGroup)?
            .appending(path: "Library/Application Support/default.store")
    }

    /// The store any earlier version will have created.
    private static var defaultStoreExists: Bool {
        FileManager.default.fileExists(atPath: storeURL.path)
    }

    /// A device that ran a 1.3 build wrote to the group store. When the
    /// pinned location has no store yet, that store and its journal move
    /// over so nothing is lost. When both exist (a 1.2 install that ran
    /// 1.3 for a while), the rows only the group store has are merged into
    /// the app's own store and the group store is set aside, so neither
    /// the 1.2 data nor what was added since is lost.
    /// What adopting a 1.3 group store found.
    struct GroupStoreAdoption: Equatable {
        /// Whether a group store was moved or merged into the app's store.
        var adopted = false
        /// The lock and reminder flags a merged store carried.
        var legacyLock = false
        var legacyReminders = false
        /// Why a merge failed, when it did. The group store stays where it
        /// is and the merge is tried again at the next launch.
        var mergeFailure: String?
    }

    @MainActor
    @discardableResult
    static func adoptGroupStoreIfNeeded(appURL: URL = storeURL, groupURL: URL? = groupStoreURL) -> GroupStoreAdoption {
        let files = FileManager.default
        guard let groupURL, files.fileExists(atPath: groupURL.path) else { return GroupStoreAdoption() }
        guard !files.fileExists(atPath: appURL.path) else {
            return mergeGroupStore(at: groupURL, into: appURL)
        }
        do {
            try moveStoreFiles(from: groupURL, to: appURL)
            log.notice("Adopted the group container store")
            return GroupStoreAdoption(adopted: true)
        } catch {
            log.fault("Couldn't adopt the group store: \(error.localizedDescription, privacy: .public)")
            return GroupStoreAdoption()
        }
    }

    /// Moves a store's files, the journals first and the database last.
    /// iOS never closes a store cleanly, so the `-wal` journal holds the
    /// last committed rows; the database's presence is what says the move
    /// happened. Moved database-first, a kill between two renames left the
    /// database at its destination and the journal stranded at the source,
    /// and the next launch opened the database without those rows and never
    /// looked back. Journals-first, the same kill leaves the database where
    /// it was and the next attempt finishes the move. A journal the source
    /// has replaces a stale one at the destination; a journal already there
    /// that the source lacks is the one an interrupted attempt moved and
    /// stays. A database already at the destination is never touched.
    static func moveStoreFiles(from source: URL, to destination: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        for suffix in ["-wal", "-shm", ""] {
            let from = URL(fileURLWithPath: source.path + suffix)
            let to = URL(fileURLWithPath: destination.path + suffix)
            guard files.fileExists(atPath: from.path) else { continue }
            if !suffix.isEmpty, files.fileExists(atPath: to.path) {
                try files.removeItem(at: to)
            }
            try files.moveItem(at: from, to: to)
        }
    }

    /// Opens the store through `StoreOpener` (the iCloud-backed container
    /// when sync is on and CloudKit agrees, a local one otherwise, a set-aside
    /// file when it can't be opened) and records what happened in `launch`
    /// for Settings and the root view.
    private static func makeContainer(cloud wantsCloud: Bool, launch: LaunchState) -> ModelContainer {
        #if DEBUG
        // UI tests pass -MonthlioInMemory so nothing on the device is touched.
        if LaunchOptions.current.inMemory {
            let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            if let container = try? ModelContainer(for: schema, configurations: memory) {
                return container
            }
        }
        #endif
        let result = StoreOpener.open(at: storeURL, cloud: wantsCloud, schema: schema)
        launch.isCloudSyncEnabled = result.isCloud
        launch.cloudOpenFailure = result.cloudFailure
        launch.storeRecoveryNotice = result.recoveryNotice
        return result.container
    }

    /// Copies every row the group store has and the app store lacks (same
    /// UUID, category, rate or month) into the app store, then renames the
    /// group store so this runs once. Both stores are opened through the
    /// opener's ladder (with the migration plan, then without) and never
    /// through CloudKit: an app store from 1.0 build 1 matches no version in
    /// the plan, and opened with the plan alone it made the merge fail, and
    /// be retried, at every launch while the 1.3 rows sat in the group file.
    /// The app store syncs the merged rows afterwards, and the launch dedupe
    /// collapses any copy iCloud sends back.
    @MainActor
    private static func mergeGroupStore(at groupURL: URL, into appURL: URL) -> GroupStoreAdoption {
        var adoption = GroupStoreAdoption(adopted: true)
        do {
            let source = try openForMerge(at: groupURL)
            let document = try BackupService.document(from: source.mainContext)
            if let settings = document.settings {
                adoption.legacyLock = settings.requireAuthentication
                adoption.legacyReminders = settings.notificationsEnabled
            }
            let target = try openForMerge(at: appURL)
            let summary = try BackupService.restore(document, into: target.mainContext, mode: .merge)
            log.notice("Merged the group store into the app store: \(summary.expensesAdded) expenses, \(summary.budgetsAdded) budgets, \(summary.ratesAdded) rates, \(summary.snapshotsAdded) months")
        } catch {
            log.fault("Couldn't merge the group store: \(error.localizedDescription, privacy: .public)")
            return GroupStoreAdoption(mergeFailure: error.localizedDescription)
        }
        setAsideStore(in: groupURL.deletingLastPathComponent(), label: "merged")
        return adoption
    }

    private static func openForMerge(at url: URL) throws -> ModelContainer {
        let attempt = StoreOpener.openStore(at: url, cloud: false, schema: schema)
        if let container = attempt.container { return container }
        throw attempt.error ?? CocoaError(.fileReadUnknown)
    }

    /// The timestamp in a kept file's name: local time to the second, in
    /// characters a file name allows.
    nonisolated static func fileStamp(_ now: Date) -> String {
        now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().time(includingFractionalSeconds: false).dateSeparator(.dash).timeSeparator(.omitted))
    }

    /// Renames `default.store` and its journal files to a timestamped
    /// `.broken` (or other `label`) name so a fresh store can be created
    /// next to them. The notice names the kept database, or nothing when
    /// there was none to move or the move failed.
    @discardableResult
    static func setAsideStore(in directory: URL, label: String = "broken", now: Date = .now) -> StoreRecoveryNotice? {
        let files = FileManager.default
        let source = directory.appending(path: "default.store")
        let target = directory.appending(path: "default.store.\(label)-\(fileStamp(now))")
        let hadDatabase = files.fileExists(atPath: source.path)
        do {
            try moveStoreFiles(from: source, to: target)
        } catch {
            // Never delete: the file is the user's only copy. The open
            // fails again and the app runs in memory until it is sorted out.
            log.fault("Couldn't set aside \(source.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
        let kept = hadDatabase && files.fileExists(atPath: target.path)
        return StoreRecoveryNotice(keptFileName: kept ? target.lastPathComponent : nil)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(lock)
                .environment(pro)
                .environment(launch)
                .task {
                    DiagnosticsLog.shared.start()
                    await pro.start()
                }
        }
        .modelContainer(container)
    }
}

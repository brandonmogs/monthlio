import Combine
import CoreSpotlight
import SwiftData
import SwiftUI

struct RootTabView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var expenses: [Expense]
    @Query(sort: \AppSettings.createdAt) private var settingsRows: [AppSettings]
    @Query private var rates: [ExchangeRate]
    @Query private var budgets: [CategoryBudget]
    @Query private var snapshots: [MonthSnapshot]
    @Query private var customCategories: [CustomCategory]
    @Query private var priceChanges: [PriceChange]
    @Environment(AppLockService.self) private var lock
    @State private var currencyStore = CurrencyStore()
    @State private var shield = PrivacyShield()
    @State private var deleted = DeletedExpenseBuffer()
    @State private var selectedTab = Tab.initial
    @Environment(LaunchState.self) private var launch
    @State private var showingRecoveryNotice = false
    @State private var showingMergeNotice = false
    @State private var showingLockNotice = false
    /// A backup file opened from Mail, Messages, AirDrop or Files, waiting
    /// on replace or merge, and the outcome.
    @State private var pendingRestore: BackupDocument?
    @State private var lockedRestore: Data?
    @State private var dataNotice: DataNotice?
    /// The expense a tapped reminder asked for.
    @State private var linkedExpense: Expense?
    /// `monthlio://add`, from the Control Center button.
    @State private var showingAddSheet = false
    private let syncStatus = SyncStatusMonitor.shared
    @AppStorage(DeviceSettings.remindersEnabledKey, store: SyncPreference.standard) private var remindersEnabled = false
    @AppStorage(DeviceSettings.reminderHourKey, store: SyncPreference.standard) private var reminderHour = DeviceSettings.defaultReminderHour
    @AppStorage(DeviceSettings.weeklyDigestKey, store: SyncPreference.standard) private var weeklyDigest = false
    @AppStorage(DeviceSettings.tintKey, store: SyncPreference.standard) private var tintValue = AppTint.green.rawValue

    enum Tab: String, CaseIterable {
        case dashboard, expenses, subscriptions, upcoming

        /// DEBUG builds honour `-MonthlioTab <name>` so screenshots can target a tab.
        static var initial: Tab {
            LaunchOptions.current.startTab.flatMap(Tab.init(rawValue:)) ?? .dashboard
        }
    }

    var body: some View {
        tabs
            // The undo strip must sit inside the environment modifiers
            // below, or it can't find the buffer.
            .modifier(UndoBarPlacement())
            // A tapped reminder opens its expense here, on the root, so it
            // works whichever tab or sheet was up. Inside the environment
            // modifiers below, like the undo bar, for the same reason.
            .sheet(item: $linkedExpense) { ExpenseFormView(expense: $0) }
            .sheet(isPresented: $showingAddSheet) { ExpenseFormView() }
            // A Spotlight result: the expense's editor.
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                guard let id = (activity.userInfo?[CSSearchableItemActivityIdentifier] as? String).flatMap(UUID.init(uuidString:)) else { return }
                openDeepLink(DeepLink.url(for: id))
            }
            .motionAnimation(.snappy, value: deleted.pending)
            .environment(currencyStore)
            .environment(deleted)
            .environment(\.categoryCatalog, catalog)
            // The chosen tint, for the controls and the few painted accents.
            .tint(tint.color)
            .environment(\.monthlioTint, tint.color)
            // The shield window covers the screen, but assistive tech and
            // keyboard focus can still reach views underneath it.
            .accessibilityHidden(lock.isLocked)
            .disabled(lock.isLocked)
            .onChange(of: shieldMode, initial: true) { _, mode in
                shield.update(to: mode, lock: lock)
            }
            .onChange(of: rowCounts, initial: true) {
                // Sync merges can duplicate any of these; collapse them at
                // launch and whenever a count changes (an import landing).
                StoreMaintenance.deduplicate(in: modelContext)
            }
            .task(id: syncFingerprint) { await sync() }
            // An import that just finished may have changed this month's
            // total while recording was held off; record it now.
            .onChange(of: syncStatus.lastSynced) { Task { await sync() } }
            .onChange(of: currencyFingerprint, initial: true) {
                currencyStore.update(settings: settingsRows.first, rates: rates)
            }
            .onChange(of: scenePhase) { _, phase in
                lock.handleScenePhase(phase)
                // A shield whose window lookup failed gets another go on
                // every activation, not only when the mode changes.
                shield.update(to: shieldMode, lock: lock)
                // Month rollover and permission changes happen while the app
                // is away; the scheduler serializes this with the task above.
                if phase == .active { Task { await sync() } }
                // A snapshot still waiting on its quiet time goes out now,
                // before the app is suspended.
                if phase == .background { WidgetSnapshotWriter.flush() }
            }
            .onOpenURL { url in
                if url.isFileURL {
                    openBackupFile(url)
                } else {
                    openDeepLink(url)
                }
            }
            // A tapped reminder, delivered by the notification delegate.
            .onChange(of: NotificationRouter.shared.pendingLink, initial: true) { _, link in
                guard let link else { return }
                NotificationRouter.shared.pendingLink = nil
                openDeepLink(link)
            }
            // Reminder triggers carry the time zone they were made in; after
            // a move they are rebuilt in the new one as soon as the app runs.
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                Task { await sync() }
            }
            // What launch found out is told once, when the root first appears.
            .onAppear {
                showingRecoveryNotice = launch.storeRecoveryNotice != nil
                showingMergeNotice = launch.groupMergeFailure != nil
                showingLockNotice = launch.lockTurnedOffForMissingPasscode
            }
            .alert("Monthlio couldn't open your data", isPresented: $showingRecoveryNotice) {
                Button("OK") {}
            } message: {
                Text(launch.storeRecoveryNotice?.message ?? "")
            }
            .alert("Some of your data couldn't be merged", isPresented: $showingMergeNotice) {
                Button("OK") {}
            } message: {
                Text("Expenses added while Monthlio 1.3 was installed are in a second data file on this device that couldn't be read (\(launch.groupMergeFailure ?? "")). Nothing was deleted; Monthlio will try again the next time it opens.")
            }
            .alert("The app lock is off", isPresented: $showingLockNotice) {
                Button("OK") {}
            } message: {
                Text("This device has no passcode, so Monthlio can't lock. Set a passcode in the Settings app, then turn the lock back on in Monthlio's Settings.")
            }
            .restoreBackupFlow(pending: $pendingRestore, locked: $lockedRestore, notice: $dataNotice)
            .dataNoticeAlert($dataNotice)
    }

    /// Widgets open `monthlio://upcoming` or `monthlio://dashboard`; a
    /// tapped reminder opens `monthlio://expense/<id>` (see `DeepLink`).
    private func openDeepLink(_ url: URL) {
        guard let link = DeepLink(url: url) else { return }
        // A sheet (Settings, an expense) would otherwise stay on top of the
        // tab the link asked for.
        let hadSheet = Self.dismissPresentedSheets()
        switch link {
        case .tab(let tab):
            selectedTab = tab
        case .add:
            selectedTab = .expenses
            Task {
                if hadSheet { try? await Task.sleep(for: .milliseconds(600)) }
                showingAddSheet = true
            }
        case .expense(let id):
            selectedTab = .expenses
            // Deleted since the reminder was scheduled: the list is as
            // close as the link can get.
            guard let expense = expenses.first(where: { $0.id == id }) else { return }
            Task {
                // The editor can't be presented while a sheet is still going away.
                if hadSheet { try? await Task.sleep(for: .milliseconds(600)) }
                linkedExpense = expense
            }
        }
    }

    /// A backup file opened in Monthlio from Mail, Messages, AirDrop or
    /// Files (Info.plist declares the type). The restore question is asked
    /// here, on the root, so it works whichever tab or sheet was up.
    private func openBackupFile(_ url: URL) {
        let hadSheet = Self.dismissPresentedSheets()
        Task {
            // The dialog can't be presented while a sheet is still going away.
            if hadSheet { try? await Task.sleep(for: .milliseconds(600)) }
            apply(BackupRestore.offer(url, in: modelContext, syncing: launch.isCloudSyncEnabled), pending: $pendingRestore, locked: $lockedRestore, notice: $dataNotice)
        }
    }

    /// SwiftUI sheets are UIKit presentations; dismissing the top one from
    /// the window resets their bindings the way a swipe down does. Returns
    /// whether anything was dismissed.
    @discardableResult
    private static func dismissPresentedSheets() -> Bool {
        var dismissed = false
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where !window.isHidden {
                guard let presented = window.rootViewController?.presentedViewController else { continue }
                presented.dismiss(animated: true)
                dismissed = true
            }
        }
        return dismissed
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            DashboardView()
                .tabItem { Label("Dashboard", systemImage: "chart.pie.fill") }
                .tag(Tab.dashboard)

            ExpenseListView()
                .tabItem { Label("Expenses", systemImage: "list.bullet.rectangle.fill") }
                .tag(Tab.expenses)

            // Every recurring expense, rent and utilities included; the tab
            // was called Subscriptions, and Rent heading it read like a bug.
            SubscriptionsView()
                .tabItem { Label("Recurring", systemImage: "arrow.triangle.2.circlepath") }
                .tag(Tab.subscriptions)

            UpcomingView()
                .tabItem { Label("Upcoming", systemImage: "calendar") }
                .tag(Tab.upcoming)
        }
    }

    /// The user's own categories, as every row and picker resolves them.
    private var catalog: CategoryCatalog { CategoryCatalog(customCategories) }

    private var tint: AppTint { AppTint(rawValue: tintValue) ?? .green }

    private var rowCounts: String {
        "\(expenses.count)|\(settingsRows.count)|\(budgets.count)|\(snapshots.count)|\(rates.count)|\(customCategories.count)|\(priceChanges.count)"
    }

    private var currencyFingerprint: String {
        let base = settingsRows.first?.resolvedBaseCurrencyCode ?? ""
        return base + "#" + rates.map { "\($0.code)=\($0.rateToBase)" }.sorted().joined(separator: ",")
    }

    /// What the privacy shield window should show right now.
    private var shieldMode: PrivacyShield.Mode {
        PrivacyShield.mode(locked: lock.isLocked, enabled: lock.isEnabled, phase: scenePhase, presentingSystemUI: PrivacyShield.isPresentingSystemUI())
    }

    /// Changes whenever anything that affects snapshots or reminders changes.
    /// Reading these properties in the body also subscribes to their updates.
    /// A hash rather than a string: a few hundred expenses would otherwise
    /// build tens of kilobytes of text on every evaluation of this body.
    private var syncFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(remindersEnabled)
        hasher.combine(reminderHour)
        hasher.combine(weeklyDigest)
        hasher.combine(lock.isEnabled)
        hasher.combine(currencyFingerprint)
        hasher.combine(expenses.count)
        for expense in expenses {
            hasher.combine(expense.id)
            hasher.combine(expense.amount)
            hasher.combine(expense.currencyCode)
            hasher.combine(expense.cadenceRaw)
            hasher.combine(expense.dueDay)
            hasher.combine(expense.chargeDate)
            hasher.combine(expense.categoryRaw)
            hasher.combine(expense.isActive)
            hasher.combine(expense.name)
            hasher.combine(expense.colorHex)
            hasher.combine(expense.reminderDate)
            hasher.combine(expense.customCategoryID)
            hasher.combine(expense.trialEndsAt)
        }
        // A renamed or recoloured custom category changes the widget too.
        for category in customCategories {
            hasher.combine(category.id)
            hasher.combine(category.symbol)
            hasher.combine(category.colorHex)
        }
        return hasher.finalize()
    }

    /// Records this month's total, refreshes local reminders and hands the
    /// widgets a fresh snapshot.
    private func sync() async {
        let converter = currencyStore.converter
        let total = ExpenseCalculator.monthlyTotal(expenses, converter: converter)
        // Past months freeze, so never record a total that is known to be
        // wrong: an empty store (a new device before its first iCloud
        // import) or a currency still counting 1:1 for want of a rate.
        let recordable = !expenses.isEmpty && !syncStatus.isImporting
        if recordable, ExpenseCalculator.missingRateCodes(expenses, converter: converter).isEmpty {
            SnapshotService.record(total: total, currencyCode: converter.baseCode, in: modelContext)
        }
        // Months the app was not opened in have no row; the data to
        // reckon them is still here. Rates are checked month by month.
        if recordable {
            SnapshotService.backfill(expenses: expenses, snapshots: snapshots, converter: converter, in: modelContext)
            // Once a week, a copy of what is here goes to Documents/Backups,
            // where Files shows it; not mid-import, when it would be partial.
            AutomaticBackups.writeIfDue(from: modelContext)
        }
        // With the lock on, widgets and reminders hide names and amounts.
        let discreet = lock.isEnabled
        WidgetSnapshotWriter.update(expenses: expenses, discreet: discreet, converter: converter, catalog: catalog)
        SpotlightIndexer.update(expenses: expenses, discreet: discreet, converter: converter, catalog: catalog)
        // A reminder set on another device arrives by sync and never asked
        // this device for the permission; ask once, the first time one is seen.
        // An expense's own notification, or a trial's reminder before its
        // first charge, needs the permission this device may never have
        // been asked for.
        if expenses.contains(where: { $0.isActive && ($0.reminderDate != nil || $0.isOnTrial()) }) {
            await NotificationScheduler.shared.requestAuthorizationIfUndetermined()
        }
        await NotificationScheduler.shared.reschedule(for: expenses, enabled: remindersEnabled, discreet: discreet, hour: DeviceSettings.validReminderHour(reminderHour), digest: weeklyDigest, converter: converter)
    }
}

/// Where the undo strip goes. From iOS 26 the tab bar floats and has a
/// slot above it for exactly this, the bottom accessory, which follows
/// the bar as it minimises; the overlay with a fixed 60 points of padding,
/// tuned for the old bar, sat just clear of the floating one on the
/// simulator, but as a second pill of its own. The accessory is shown
/// through `isEnabled`, which is iOS 26.1: an empty accessory on 26.0 is
/// not reliably hidden, so 26.0 keeps the overlay with iOS 17 and 18. An
/// iPad draws its tabs at the top only from iOS 18, so on iOS 17 the
/// overlay needs the same room as on an iPhone.
private struct UndoBarPlacement: ViewModifier {
    @Environment(DeletedExpenseBuffer.self) private var deleted
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: !deleted.pending.isEmpty) {
                UndoDeleteBar(inAccessory: true)
            }
        } else {
            content.overlay(alignment: .bottom) {
                UndoDeleteBar()
                    .padding(.bottom, overlayBottomPadding)
            }
        }
    }

    private var overlayBottomPadding: CGFloat {
        if #available(iOS 18, *), sizeClass == .regular { return 16 }
        return 60
    }
}

#if DEBUG
#Preview {
    RootTabView()
        .modelContainer(PreviewContainer.shared)
        .environment(CurrencyStore())
        .environment(DeletedExpenseBuffer())
        .environment(AppLockService(isEnabled: false))
        .environment(ProStore(defaults: UserDefaults(suiteName: "preview")!))
        .environment(LaunchState())
}
#endif

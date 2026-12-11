import SwiftData
import XCTest
@testable import Monthlio

/// The store must stay in the app's own container: SwiftData's default
/// moves it into the App Group container once that entitlement exists,
/// which would strand every updating user's data.
@MainActor
final class StoreLocationTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "location-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    private func write(_ name: String, in folder: URL, contents: String? = nil) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data((contents ?? name).utf8).write(to: folder.appending(path: name))
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func contents(of name: String, in folder: URL) throws -> String {
        try String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }

    func testTheStoreLivesInTheAppContainer() {
        XCTAssertTrue(MonthlioApp.storeURL.path.hasSuffix("/Library/Application Support/default.store"))
        XCTAssertFalse(MonthlioApp.storeURL.path.contains("AppGroup"))
    }

    func testAGroupStoreMovesIntoTheAppLocationWhenNoneExists() throws {
        let group = directory.appending(path: "group")
        let app = directory.appending(path: "app")
        for suffix in ["", "-wal", "-shm"] { try write("default.store" + suffix, in: group) }

        let adopted = MonthlioApp.adoptGroupStoreIfNeeded(appURL: app.appending(path: "default.store"), groupURL: group.appending(path: "default.store")).adopted

        XCTAssertTrue(adopted)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: app.path).sorted(), ["default.store", "default.store-shm", "default.store-wal"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: group.path), [])
        XCTAssertEqual(try String(contentsOf: app.appending(path: "default.store-wal"), encoding: .utf8), "default.store-wal")
    }

    /// Moved database-first, a kill after the first rename left the journal
    /// (the last committed rows) stranded at the source and the database
    /// opened without them. Journals go first now: the same kill leaves the
    /// database at the source, and the next launch finishes the move.
    func testAnInterruptedMoveFinishesOnTheNextLaunchWithTheJournalIntact() throws {
        let group = directory.appending(path: "group")
        let app = directory.appending(path: "app")
        try write("default.store", in: group)
        try write("default.store-shm", in: group)
        // The first attempt moved the journal and was killed.
        try write("default.store-wal", in: app, contents: "committed rows")

        let adopted = MonthlioApp.adoptGroupStoreIfNeeded(appURL: app.appending(path: "default.store"), groupURL: group.appending(path: "default.store")).adopted

        XCTAssertTrue(adopted)
        XCTAssertEqual(try names(in: app), ["default.store", "default.store-shm", "default.store-wal"])
        XCTAssertEqual(try contents(of: "default.store-wal", in: app), "committed rows", "the journal moved by the interrupted attempt is kept")
        XCTAssertEqual(try names(in: group), [])
    }

    func testAStaleJournalAtTheDestinationIsReplacedNotTrippedOver() throws {
        let group = directory.appending(path: "group")
        let app = directory.appending(path: "app")
        for suffix in ["", "-wal", "-shm"] { try write("default.store" + suffix, in: group) }
        try write("default.store-wal", in: app, contents: "stale")

        let adopted = MonthlioApp.adoptGroupStoreIfNeeded(appURL: app.appending(path: "default.store"), groupURL: group.appending(path: "default.store")).adopted

        XCTAssertTrue(adopted)
        XCTAssertEqual(try names(in: app), ["default.store", "default.store-shm", "default.store-wal"])
        XCTAssertEqual(try contents(of: "default.store-wal", in: app), "default.store-wal", "the store's own journal came with it")
        XCTAssertEqual(try names(in: group), [])
    }

    func testTheMoveOrderIsJournalsFirstDatabaseLast() throws {
        // A journal that can't be moved stops the move before the database
        // goes, so nothing is ever half moved with the database ahead.
        let group = directory.appending(path: "group")
        let app = directory.appending(path: "app")
        for suffix in ["", "-wal", "-shm"] { try write("default.store" + suffix, in: group) }
        try FileManager.default.createDirectory(at: app.appending(path: "default.store-shm"), withIntermediateDirectories: true)
        try write("blocker", in: app.appending(path: "default.store-shm"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: app.appending(path: "default.store-shm").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.appending(path: "default.store-shm").path) }

        let adopted = MonthlioApp.adoptGroupStoreIfNeeded(appURL: app.appending(path: "default.store"), groupURL: group.appending(path: "default.store")).adopted

        XCTAssertFalse(adopted)
        XCTAssertTrue(FileManager.default.fileExists(atPath: group.appending(path: "default.store").path), "the database stays until its journals have moved")
    }

    /// The app store a 1.0 build 1 install wrote matches no version in the
    /// migration plan. Opened with the plan alone, the merge failed and was
    /// retried at every launch while the 1.3 rows sat in the group file.
    func testAnUnversionedAppStoreStillTakesTheMerge() throws {
        let group = directory.appending(path: "group")
        let app = directory.appending(path: "app")
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let appURL = app.appending(path: "default.store")
        let groupURL = group.appending(path: "default.store")
        do {
            let plain = Schema([MonthlioSchemaV1.Expense.self, MonthlioSchemaV1.AppSettings.self, MonthlioSchemaV1.CategoryBudget.self, MonthlioSchemaV1.MonthSnapshot.self, MonthlioSchemaV1.ExchangeRate.self])
            let old = try ModelContainer(for: plain, configurations: [ModelConfiguration(url: appURL, cloudKitDatabase: .none)])
            old.mainContext.insert(MonthlioSchemaV1.Expense(name: "Rent", amount: 1850, category: .housing))
            try old.mainContext.save()
        }
        do {
            let container = try ModelContainer(for: MonthlioApp.schema, configurations: [ModelConfiguration(url: groupURL, cloudKitDatabase: .none)])
            container.mainContext.insert(Expense(name: "Gym", amount: 45, category: .health))
            try container.mainContext.save()
        }

        let adoption = MonthlioApp.adoptGroupStoreIfNeeded(appURL: appURL, groupURL: groupURL)

        XCTAssertTrue(adoption.adopted)
        XCTAssertNil(adoption.mergeFailure)
        let merged = StoreOpener.open(at: appURL, cloud: false, schema: MonthlioApp.schema)
        XCTAssertEqual(try merged.container.mainContext.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.name)])).map(\.name), ["Gym", "Rent"])
        XCTAssertTrue(try names(in: group).contains { $0.hasPrefix("default.store.merged-") })
    }

    func testAGroupStoreThatCannotBeReadIsReportedAndLeftForNextLaunch() throws {
        let group = directory.appending(path: "group")
        let app = directory.appending(path: "app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let appURL = app.appending(path: "default.store")
        do {
            let container = try ModelContainer(for: MonthlioApp.schema, configurations: [ModelConfiguration(url: appURL, cloudKitDatabase: .none)])
            container.mainContext.insert(Expense(name: "Rent", amount: 1850, category: .housing))
            try container.mainContext.save()
        }
        try write("default.store", in: group, contents: "not a database")

        let adoption = MonthlioApp.adoptGroupStoreIfNeeded(appURL: appURL, groupURL: group.appending(path: "default.store"))

        XCTAssertFalse(adoption.adopted)
        XCTAssertNotNil(adoption.mergeFailure, "the user is told")
        XCTAssertEqual(try names(in: group), ["default.store"], "nothing is moved or deleted")
    }

    func testBothStoresMergeIntoTheAppStore() throws {
        let group = directory.appending(path: "group")
        let app = directory.appending(path: "app")
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let appURL = app.appending(path: "default.store")
        let groupURL = group.appending(path: "default.store")
        let shared = UUID()
        do {
            // The 1.2 store: rent and an income.
            let container = try ModelContainer(for: MonthlioApp.schema, configurations: [ModelConfiguration(url: appURL, cloudKitDatabase: .none)])
            container.mainContext.insert(Expense(id: shared, name: "Rent", amount: 1850, category: .housing, dueDay: 1))
            AppSettings.current(in: container.mainContext).monthlyIncome = 5200
            try container.mainContext.save()
        }
        do {
            // The 1.3 group store: the same rent (synced back) plus a new gym.
            let container = try ModelContainer(for: MonthlioApp.schema, configurations: [ModelConfiguration(url: groupURL, cloudKitDatabase: .none)])
            container.mainContext.insert(Expense(id: shared, name: "Rent", amount: 1850, category: .housing, dueDay: 1))
            container.mainContext.insert(Expense(name: "Gym", amount: 45, category: .health, colorHex: "#FF3B30"))
            container.mainContext.insert(CategoryBudget(category: .food, cap: 500))
            try container.mainContext.save()
        }

        let adopted = MonthlioApp.adoptGroupStoreIfNeeded(appURL: appURL, groupURL: groupURL).adopted

        XCTAssertTrue(adopted)
        let merged = try ModelContainer(for: MonthlioApp.schema, configurations: [ModelConfiguration(url: appURL, cloudKitDatabase: .none)])
        let names = try merged.mainContext.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.name)])).map(\.name)
        XCTAssertEqual(names, ["Gym", "Rent"], "the gym came over, the rent was not duplicated")
        XCTAssertEqual(try merged.mainContext.fetch(FetchDescriptor<Expense>()).first { $0.name == "Gym" }?.colorHex, "#FF3B30")
        XCTAssertEqual(try merged.mainContext.fetchCount(FetchDescriptor<CategoryBudget>()), 1)
        XCTAssertEqual(AppSettings.existing(in: merged.mainContext)?.monthlyIncome, 5200, "the app store's own values stay")
        let groupFiles = try FileManager.default.contentsOfDirectory(atPath: group.path).sorted()
        XCTAssertFalse(groupFiles.contains("default.store"), "the group store is set aside so the merge runs once: \(groupFiles)")
        XCTAssertTrue(groupFiles.contains { $0.hasPrefix("default.store.merged-") })
    }

    func testNothingToAdopt() {
        let app = directory.appending(path: "app/default.store")
        XCTAssertFalse(MonthlioApp.adoptGroupStoreIfNeeded(appURL: app, groupURL: nil).adopted)
        XCTAssertFalse(MonthlioApp.adoptGroupStoreIfNeeded(appURL: app, groupURL: directory.appending(path: "missing/default.store")).adopted)
    }
}

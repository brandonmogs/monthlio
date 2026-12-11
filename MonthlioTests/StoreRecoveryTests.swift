import SwiftData
import XCTest
@testable import Monthlio

/// The data files the app kept instead of deleting, and the Settings
/// action that reads one again.
@MainActor
final class StoreRecoveryTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    private func write(_ name: String, _ contents: String, modified: Date) throws {
        let url = directory.appending(path: name)
        try Data(contents.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    func testKeptFilesAreListedNewestFirstWithTheirJournals() throws {
        try write("default.store.broken-2026-12-01T090000", "abc", modified: Date(timeIntervalSince1970: 2_000))
        try write("default.store.broken-2026-12-01T090000-wal", "ab", modified: Date(timeIntervalSince1970: 2_000))
        try write("default.store.merged-2026-11-01T090000", "x", modified: Date(timeIntervalSince1970: 1_000))
        try write("default.store", "live", modified: Date(timeIntervalSince1970: 3_000))
        try write("default.store-wal", "live", modified: Date(timeIntervalSince1970: 3_000))

        let kept = StoreRecovery.keptFiles(in: [directory, directory.appending(path: "missing")])

        XCTAssertEqual(kept.map(\.label), ["broken", "merged"], "the live store is not a kept file")
        XCTAssertEqual(kept.map(\.bytes), [5, 1])
        XCTAssertEqual(kept.map(\.isRecoverable), [true, false])
        XCTAssertEqual(kept.first?.modified, Date(timeIntervalSince1970: 2_000))
    }

    /// A store an earlier build set aside for a passing failure: healthy,
    /// with rows the fresh store never had.
    func testRecoveringAKeptFileAddsItsRowsAndRenamesIt() throws {
        let keptURL = directory.appending(path: "default.store.broken-2026-12-01T090000")
        let shared = UUID()
        do {
            let old = try ModelContainer(for: MonthlioApp.schema, configurations: [ModelConfiguration(url: keptURL, cloudKitDatabase: .none)])
            old.mainContext.insert(Expense(id: shared, name: "Rent", amount: 1850, category: .housing, dueDay: 1))
            old.mainContext.insert(Expense(name: "Gym", amount: 45, category: .health))
            AppSettings.current(in: old.mainContext).monthlyIncome = 5200
            try old.mainContext.save()
        }
        let current = try TestContainer.make()
        current.mainContext.insert(Expense(id: shared, name: "Rent", amount: 1900, category: .housing, dueDay: 1))
        try current.mainContext.save()
        let file = try XCTUnwrap(StoreRecovery.keptFiles(in: [directory]).first)

        let summary = try StoreRecovery.recover(file, into: current.mainContext, now: Date(timeIntervalSince1970: 1_800_000_000))

        XCTAssertEqual(summary.expensesAdded, 1)
        XCTAssertEqual(summary.expensesSkipped, 1, "the rent already here is left as it is")
        let rows = try current.mainContext.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.name)]))
        XCTAssertEqual(rows.map(\.name), ["Gym", "Rent"])
        XCTAssertEqual(rows.last?.amount, 1900)
        XCTAssertEqual(AppSettings.existing(in: current.mainContext)?.monthlyIncome, 5200, "an income the store lacked comes over")
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertFalse(names.contains { $0.hasPrefix("default.store.broken-") }, "\(names)")
        XCTAssertTrue(names.contains { $0.hasPrefix("default.store.recovered-") }, "\(names)")
        XCTAssertEqual(StoreRecovery.keptFiles(in: [directory]).map(\.isRecoverable), [false], "it isn't offered again")
    }

    func testDeletingKeptFilesRemovesTheirJournalsAndNothingElse() throws {
        for name in ["default.store.broken-2026-12-01T090000", "default.store.broken-2026-12-01T090000-wal", "default.store.broken-2026-12-01T090000-shm", "default.store.merged-2026-11-01T090000", "default.store", "default.store-wal"] {
            try write(name, "x", modified: .now)
        }
        let kept = StoreRecovery.keptFiles(in: [directory])
        XCTAssertEqual(kept.count, 2)
        XCTAssertEqual(StoreRecovery.totalBytes(kept), 4)

        try StoreRecovery.delete(kept)

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), ["default.store", "default.store-wal"], "the live store is untouched")
        XCTAssertEqual(StoreRecovery.keptFiles(in: [directory]), [])
    }

    func testAKeptFileThatIsNotADatabaseIsReportedAndLeft() throws {
        try write("default.store.broken-2026-12-01T090000", "not a database", modified: .now)
        let current = try TestContainer.make()
        let file = try XCTUnwrap(StoreRecovery.keptFiles(in: [directory]).first)

        XCTAssertThrowsError(try StoreRecovery.recover(file, into: current.mainContext)) { error in
            XCTAssertTrue(error.localizedDescription.contains("can't be read"), error.localizedDescription)
        }

        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(names.contains("default.store.broken-2026-12-01T090000"))
        XCTAssertFalse(names.contains { $0.hasPrefix("default.store.recovered-") })
        XCTAssertEqual(try current.mainContext.fetchCount(FetchDescriptor<Expense>()), 0)
    }
}

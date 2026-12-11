import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class AutomaticBackupsTests: XCTestCase {
    private var containers: [ModelContainer] = []
    private var directory: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appending(path: "backups-\(UUID().uuidString)")
        suite = "AutomaticBackupsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        containers = []
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    private func makeContext(expenses: Int = 0) throws -> ModelContext {
        let container = try TestContainer.make()
        containers.append(container)
        for index in 0..<expenses {
            container.mainContext.insert(Expense(name: "Row \(index)", amount: 10, category: .other))
        }
        try container.mainContext.save()
        return container.mainContext
    }

    /// Backups were manual and sync is paid; a lost phone without either
    /// was a total loss.
    func testAWeeklyBackupIsWrittenWhenDueAndNotBefore() throws {
        let context = try makeContext(expenses: 1)
        let monday = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(AutomaticBackups.isDue(now: monday, defaults: defaults), "never backed up")

        let file = try XCTUnwrap(AutomaticBackups.writeIfDue(from: context, now: monday, defaults: defaults, directory: directory))

        XCTAssertEqual(file.url.pathExtension, BackupDocument.fileExtension)
        XCTAssertEqual(file.url.deletingLastPathComponent().standardizedFileURL, directory.standardizedFileURL)
        XCTAssertEqual(defaults.object(forKey: AutomaticBackups.lastWeeklyKey) as? Date, monday)
        XCTAssertEqual(try BackupService.decode(try Data(contentsOf: file.url)).expenses.count, 1, "it restores")
        XCTAssertNil(AutomaticBackups.writeIfDue(from: context, now: monday.addingTimeInterval(6 * 86_400), defaults: defaults, directory: directory), "six days on, nothing")
        XCTAssertNotNil(AutomaticBackups.writeIfDue(from: context, now: monday.addingTimeInterval(7 * 86_400), defaults: defaults, directory: directory))
        XCTAssertTrue(AutomaticBackups.isDue(now: monday.addingTimeInterval(-86_400), defaults: defaults), "a clock set back past the last one counts as due")
        XCTAssertEqual(AutomaticBackups.files(in: directory).count, 2)
    }

    func testAnEmptyStoreWritesNothingAndStaysDue() throws {
        let context = try makeContext()
        XCTAssertNil(try AutomaticBackups.write(from: context, reason: .weekly, directory: directory))
        XCTAssertNil(AutomaticBackups.writeIfDue(from: context, defaults: defaults, directory: directory))
        XCTAssertNil(defaults.object(forKey: AutomaticBackups.lastWeeklyKey), "still due once there is something to save")
        XCTAssertEqual(AutomaticBackups.files(in: directory), [])
    }

    func testOnlyTheLastTenAreKeptAndListedNewestFirst() throws {
        let context = try makeContext(expenses: 2)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for day in 0..<12 {
            try AutomaticBackups.write(from: context, reason: .weekly, now: start.addingTimeInterval(Double(day) * 86_400), directory: directory)
        }

        let files = AutomaticBackups.files(in: directory)

        XCTAssertEqual(files.count, AutomaticBackups.keepCount)
        XCTAssertEqual(files.first?.modified, start.addingTimeInterval(11 * 86_400))
        XCTAssertEqual(files.last?.modified, start.addingTimeInterval(2 * 86_400), "the two oldest went")
        XCTAssertTrue(files.allSatisfy { $0.bytes > 0 })
        XCTAssertEqual(files.map(\.url.lastPathComponent).count, Set(files.map(\.url.lastPathComponent)).count, "the time in the name keeps same-day backups apart")

        try AutomaticBackups.delete(files[0])
        XCTAssertEqual(AutomaticBackups.files(in: directory).count, 9)
    }

    func testTheNameCarriesTheMomentAndTheType() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 9, day: 24, hour: 19, minute: 45, second: 3))!
        XCTAssertEqual(BackupDocument.fileName(for: date), "Monthlio Backup 2026-09-24.monthliobackup")
        XCTAssertEqual(BackupDocument.fileName(for: date, withTime: true), "Monthlio Backup 2026-09-24 19-45-03.monthliobackup")
    }
}

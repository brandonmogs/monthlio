import SwiftData
import XCTest
@testable import Monthlio

/// The shape of a store from before the schema was versioned, cut down:
/// no currency, no price history, no other models. Its hashes match no
/// version in the plan, which is the case the no-plan rung exists for.
enum BuildOneSchema: VersionedSchema {
    static let versionIdentifier = Schema.Version(0, 1, 0)

    static var models: [any PersistentModel.Type] { [Expense.self] }

    @Model
    final class Expense {
        var id: UUID = UUID()
        var name: String = ""
        var amount: Decimal = 0
        var categoryRaw: String = ExpenseCategory.other.rawValue
        var cadenceRaw: String = Cadence.monthly.rawValue
        var dueDay: Int?
        var isActive: Bool = true
        var createdAt: Date = Date.now

        init(name: String, amount: Decimal) {
            self.name = name
            self.amount = amount
        }
    }
}

/// The ladder the app climbs at launch, run against a temporary folder.
@MainActor
final class StoreOpenerTests: XCTestCase {
    private var directory: URL!
    private var storeURL: URL { directory.appending(path: "default.store") }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "opener-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try await super.tearDown()
    }

    func testAFreshFolderGetsANewLocalStoreThatReopens() throws {
        let first = StoreOpener.open(at: storeURL, cloud: false, schema: MonthlioApp.schema)
        XCTAssertFalse(first.isCloud)
        XCTAssertNil(first.cloudFailure)
        XCTAssertNil(first.recoveryNotice, "nothing was set aside")
        first.container.mainContext.insert(Expense(name: "Rent", amount: 1850, category: .housing, dueDay: 1))
        try first.container.mainContext.save()
        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path))

        let second = StoreOpener.open(at: storeURL, cloud: false, schema: MonthlioApp.schema)
        XCTAssertEqual(try second.container.mainContext.fetch(FetchDescriptor<Expense>()).map(\.name), ["Rent"])
        XCTAssertNil(second.recoveryNotice)
    }

    /// A store written without a versioned schema (a 1.0 build 1 file never
    /// opened since) matches no version in the plan; the ladder tries once
    /// more without the plan, which infers the migration, rather than
    /// setting the file aside. The fixture used to be built from the V1
    /// classes, whose hashes are V1's, so the plan rung took it and the
    /// no-plan rung never ran.
    func testAStoreWhoseShapeMatchesNoVersionStillOpensAndKeepsItsRows() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let old = try ModelContainer(for: Schema(versionedSchema: BuildOneSchema.self), configurations: [ModelConfiguration(url: storeURL, cloudKitDatabase: .none)])
            old.mainContext.insert(BuildOneSchema.Expense(name: "Rent", amount: 1850))
            try old.mainContext.save()
        }
        XCTAssertEqual(StoreFileCondition.inspect(storeURL, versions: MonthlioMigrationPlan.schemas), .readable(knownVersion: false), "no version in the plan knows this shape")

        let result = StoreOpener.open(at: storeURL, cloud: false, schema: MonthlioApp.schema)

        XCTAssertNil(result.recoveryNotice, "the file was opened, not set aside")
        let rent = try XCTUnwrap(try result.container.mainContext.fetch(FetchDescriptor<Expense>()).first)
        XCTAssertEqual(rent.name, "Rent")
        XCTAssertEqual(rent.amount, 1850)
        XCTAssertEqual(rent.currencyCode, "", "a field the old shape lacked is at its default, for the launch backfill")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.contains(".broken-") })
        XCTAssertEqual(StoreFileCondition.inspect(storeURL, versions: MonthlioMigrationPlan.schemas), .readable(knownVersion: true), "migrated in place to the current version")
    }

    /// Any failure to open set the file aside as broken, so a file that was
    /// unreadable for a moment (protected before the first unlock after a
    /// reboot, a full disk) started the app empty for good, with the data in
    /// a file the app never offered to read again. The file is looked at
    /// first now and left where it is unless it is not a database.
    func testAFileThatCannotBeReadRightNowIsLeftAloneAndTheAppRunsInMemory() throws {
        let first = StoreOpener.open(at: storeURL, cloud: false, schema: MonthlioApp.schema)
        first.container.mainContext.insert(Expense(name: "Rent", amount: 1850, category: .housing, dueDay: 1))
        try first.container.mainContext.save()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: storeURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: storeURL.path) }

        let locked = StoreOpener.open(at: storeURL, cloud: false, schema: MonthlioApp.schema)

        let notice = try XCTUnwrap(locked.recoveryNotice)
        XCTAssertTrue(notice.isTemporary)
        XCTAssertNil(notice.keptFileName)
        XCTAssertTrue(notice.message.contains("nothing you enter now will be kept"), notice.message)
        XCTAssertTrue(notice.message.contains("Your data is untouched"), notice.message)
        XCTAssertFalse(locked.isCloud)
        locked.container.mainContext.insert(Expense(name: "Gym", amount: 45, category: .health))
        try locked.container.mainContext.save()
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertFalse(files.contains { $0.hasPrefix("default.store.broken-") }, "the file was left alone: \(files)")
        XCTAssertTrue(files.contains("default.store"))

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: storeURL.path)
        let again = StoreOpener.open(at: storeURL, cloud: false, schema: MonthlioApp.schema)
        XCTAssertNil(again.recoveryNotice)
        XCTAssertEqual(try again.container.mainContext.fetch(FetchDescriptor<Expense>()).map(\.name), ["Rent"], "the data is where it was; the in-memory session was not kept")
    }

    func testTheFileIsInspectedBeforeAnythingIsDoneToIt() throws {
        let versions = MonthlioMigrationPlan.schemas
        XCTAssertEqual(StoreFileCondition.inspect(storeURL, versions: versions), .missing)
        XCTAssertFalse(StoreFileCondition.missing.callsForSettingAside)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not a database".utf8).write(to: storeURL)
        XCTAssertEqual(StoreFileCondition.inspect(storeURL, versions: versions), .corrupt)
        XCTAssertTrue(StoreFileCondition.corrupt.callsForSettingAside)

        try FileManager.default.removeItem(at: storeURL)
        _ = StoreOpener.open(at: storeURL, cloud: false, schema: MonthlioApp.schema)
        XCTAssertEqual(StoreFileCondition.inspect(storeURL, versions: versions), .readable(knownVersion: true))
        XCTAssertFalse(StoreFileCondition.readable(knownVersion: true).callsForSettingAside, "a healthy file that failed to open for another reason stays")
        XCTAssertEqual(StoreFileCondition.inspect(storeURL, versions: [MonthlioSchemaV1.self]), .readable(knownVersion: false), "a build that knows only V1 can't read a V4 file")
        XCTAssertTrue(StoreFileCondition.readable(knownVersion: false).callsForSettingAside)

        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: storeURL.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: storeURL.path) }
        let condition = StoreFileCondition.inspect(storeURL, versions: versions)
        guard case .unreadable = condition else { return XCTFail("\(condition)") }
        XCTAssertFalse(condition.callsForSettingAside)
    }

    func testACorruptFileIsSetAsideOnceAndAFreshStoreOpens() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            try Data("not a database".utf8).write(to: directory.appending(path: "default.store" + suffix))
        }

        let result = StoreOpener.open(at: storeURL, cloud: false, schema: MonthlioApp.schema)

        let notice = try XCTUnwrap(result.recoveryNotice)
        XCTAssertNotNil(notice.keptFileName)
        XCTAssertTrue(notice.message.contains("kept on this device"))
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertTrue(files.contains { $0.hasPrefix("default.store.broken-") }, "\(files)")
        XCTAssertEqual(try String(contentsOf: directory.appending(path: files.first { $0.hasPrefix("default.store.broken-") && !$0.hasSuffix("-wal") && !$0.hasSuffix("-shm") }!), encoding: .utf8), "not a database", "the user's only copy is kept intact")
        result.container.mainContext.insert(Expense(name: "Gym", amount: 45, category: .health))
        try result.container.mainContext.save()
        XCTAssertEqual(try result.container.mainContext.fetchCount(FetchDescriptor<Expense>()), 1)

        let again = StoreOpener.open(at: storeURL, cloud: false, schema: MonthlioApp.schema)
        XCTAssertNil(again.recoveryNotice, "the fresh store opens normally next time")
        XCTAssertEqual(try again.container.mainContext.fetchCount(FetchDescriptor<Expense>()), 1)
    }
}

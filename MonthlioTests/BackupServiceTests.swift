import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class BackupServiceTests: XCTestCase {
    private var containers: [ModelContainer] = []

    override func tearDown() async throws {
        containers = []
        try await super.tearDown()
    }

    private func makeContext() throws -> ModelContext {
        let container = try TestContainer.make()
        containers.append(container)
        return container.mainContext
    }

    private func seed(_ context: ModelContext) throws {
        let settings = AppSettings.current(in: context)
        settings.monthlyIncome = 5200
        settings.baseCurrencyCode = "USD"
        settings.notificationsEnabled = true
        settings.requireAuthentication = true
        let rent = Expense(name: "Rent", amount: 1850, currencyCode: "USD", category: .housing, cadence: .monthly, dueDay: 1, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        rent.updateAmount(1900, at: Date(timeIntervalSince1970: 1_750_000_000))
        rent.colorHex = "#FF3B30"
        rent.reminderDate = Date(timeIntervalSince1970: 1_800_000_000)
        context.insert(rent)
        context.insert(Expense(name: "VPN", amount: Decimal(string: "59.88")!, currencyCode: "EUR", category: .subscriptions, cadence: .yearly, dueDay: 14, notes: "renews May", createdAt: Date(timeIntervalSince1970: 1_700_000_100)))
        context.insert(Expense(name: "Ticket", amount: 180, currencyCode: "USD", category: .entertainment, cadence: .oneTime, chargeDate: Date(timeIntervalSince1970: 1_760_000_000), isActive: false, createdAt: Date(timeIntervalSince1970: 1_700_000_200)))
        context.insert(CategoryBudget(category: .food, cap: 550))
        context.insert(ExchangeRate(code: "EUR", rateToBase: Decimal(string: "1.08")!, baseCode: "USD", updatedAt: Date(timeIntervalSince1970: 1_700_000_300)))
        context.insert(MonthSnapshot(year: 2026, month: 8, total: 3410, updatedAt: Date(timeIntervalSince1970: 1_700_000_400)))
        try context.save()
    }

    func testBackupKeepsSubSecondDates() throws {
        let source = try makeContext()
        let created = Date(timeIntervalSince1970: 1_700_000_000.75)
        source.insert(Expense(name: "Gym", amount: 45, category: .health, createdAt: created))
        try source.save()

        let data = try BackupService.data(from: source)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("T22:13:20.750Z"), "fractional seconds are written")
        let target = try makeContext()
        try BackupService.restore(try BackupService.decode(data), into: target, mode: .replace)
        XCTAssertEqual(try target.fetch(FetchDescriptor<Expense>()).first?.createdAt, created)

        // A file written before fractional seconds still decodes.
        let legacy = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "T22:13:20.750Z", with: "T22:13:20Z")
        let document = try BackupService.decode(Data(legacy.utf8))
        XCTAssertEqual(document.expenses.first?.createdAt, Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testABackupCarryingADuplicatedExpenseRestoresItOnce() throws {
        let source = try makeContext()
        try seed(source)
        var document = try BackupService.document(from: source)
        document.expenses.append(document.expenses[0])

        let target = try makeContext()
        let summary = try BackupService.restore(document, into: target, mode: .replace)

        XCTAssertEqual(summary.expensesAdded, 3)
        XCTAssertEqual(summary.expensesSkipped, 1)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<Expense>()), 3)
    }

    func testRoundTripThroughJSONReproducesEverything() throws {
        let source = try makeContext()
        try seed(source)
        let data = try BackupService.data(from: source)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"format\" : \"monthlio-backup\""))
        XCTAssertTrue(json.contains("\"amount\" : \"59.88\""), "money is written as a string")

        let target = try makeContext()
        let summary = try BackupService.restore(try BackupService.decode(data), into: target, mode: .replace)

        XCTAssertEqual(summary, RestoreSummary(expensesAdded: 3, expensesSkipped: 0, budgetsAdded: 1, ratesAdded: 1, snapshotsAdded: 1))
        var original = try BackupService.document(from: source)
        var restored = try BackupService.document(from: target)
        original.exportedAt = restored.exportedAt
        // Reminders and the lock are device settings and are not restored.
        original.settings?.notificationsEnabled = false
        original.settings?.requireAuthentication = false
        XCTAssertEqual(restored, original)
        XCTAssertEqual(restored.settings?.monthlyIncome, "5200")

        let rent = try XCTUnwrap(try target.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.name == "Rent" })).first)
        XCTAssertEqual(rent.previousAmount, 1850)
        XCTAssertEqual(rent.colorHex, "#FF3B30")
        XCTAssertEqual(rent.reminderDate, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(rent.hasPriceIncrease(asOf: Date(timeIntervalSince1970: 1_751_000_000)))
        restored = try BackupService.document(from: target)
        XCTAssertEqual(restored.expenses.count, 3)
    }

    /// Custom categories go before the expenses that point at them, a
    /// price change for an expense the backup doesn't carry is dropped,
    /// and a backup from before version 6 carries neither and restores.
    func testCustomCategoriesAndPriceHistoryTravelThroughABackup() throws {
        let source = try makeContext()
        let church = CustomCategory(name: "Church", symbol: "building.columns.fill", colorHex: "#5856D6", sortOrder: 2, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        source.insert(church)
        let tithe = Expense(name: "Tithe", amount: 200, currencyCode: "USD", category: .other, dueDay: 1, createdAt: Date(timeIntervalSince1970: 1_700_000_000), trialEndsAt: ChargeDay.stored(Date(timeIntervalSince1970: 1_800_000_000)), customCategoryID: church.id)
        source.insert(tithe)
        source.insert(PriceChange(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, expenseID: tithe.id, previousAmount: 150, newAmount: 200, currencyCode: "USD", changedAt: Date(timeIntervalSince1970: 1_750_000_000)))
        source.insert(PriceChange(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, expenseID: UUID(), previousAmount: 1, newAmount: 2, currencyCode: "USD"))
        try source.save()
        let data = try BackupService.data(from: source)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"customCategories\""))
        XCTAssertTrue(json.contains("\"previousAmount\" : \"150\""), "history money is written as a string")

        let target = try makeContext()
        let summary = try BackupService.restore(try BackupService.decode(data), into: target, mode: .replace)
        XCTAssertEqual(summary.categoriesAdded, 1)
        XCTAssertEqual(summary.priceChangesAdded, 1, "the change for an expense nobody has is dropped")
        XCTAssertEqual(CustomCategory.all(in: target).map(\.name), ["Church"])
        let restored = try XCTUnwrap(try target.fetch(FetchDescriptor<Expense>()).first)
        XCTAssertEqual(restored.customCategoryID, church.id)
        XCTAssertEqual(restored.trialEndsAt, ChargeDay.stored(Date(timeIntervalSince1970: 1_800_000_000)))
        XCTAssertEqual(try target.fetch(FetchDescriptor<PriceChange>()).map(\.newAmount), [200])
        let exported = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(try BackupService.document(from: target, now: exported), try BackupService.document(from: source, now: exported), "the orphan change is not exported either")

        let again = try BackupService.restore(try BackupService.decode(data), into: target, mode: .merge)
        XCTAssertEqual(again.categoriesAdded, 0, "a category already there is kept")
        XCTAssertEqual(again.priceChangesAdded, 0)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<CustomCategory>()), 1)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<PriceChange>()), 1)

        // A 1.7 backup: no categories, no history, no trial.
        var legacy = try BackupService.decode(data)
        legacy.customCategories = nil
        legacy.priceChanges = nil
        legacy.expenses[0].trialEndsAt = nil
        legacy.expenses[0].customCategoryID = nil
        let old = try BackupService.decode(BackupDocument.makeEncoder().encode(legacy))
        XCTAssertNil(old.customCategories)
        let replaced = try BackupService.restore(old, into: target, mode: .replace)
        XCTAssertEqual(replaced.expensesAdded, 1)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<CustomCategory>()), 0, "replace removes what the backup doesn't know")
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<PriceChange>()), 0)
        XCTAssertNil(try target.fetch(FetchDescriptor<Expense>()).first?.customCategoryID)
    }

    func testReplaceClearsExistingRowsAndMergeKeepsThem() throws {
        let source = try makeContext()
        try seed(source)
        let document = try BackupService.document(from: source)

        let target = try makeContext()
        let local = Expense(name: "Local only", amount: 10, category: .other)
        target.insert(local)
        AppSettings.current(in: target).monthlyIncome = 100
        target.insert(CategoryBudget(category: .food, cap: 999))
        try target.save()

        let merged = try BackupService.restore(document, into: target, mode: .merge)
        XCTAssertEqual(merged.expensesAdded, 3)
        XCTAssertEqual(merged.budgetsAdded, 0, "an existing food budget is kept")
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<Expense>()), 4)
        XCTAssertEqual(AppSettings.current(in: target).monthlyIncome, 100, "merge keeps local income")

        let again = try BackupService.restore(document, into: target, mode: .merge)
        XCTAssertEqual(again.expensesAdded, 0)
        XCTAssertEqual(again.expensesSkipped, 3, "same ids are not imported twice")

        let replaced = try BackupService.restore(document, into: target, mode: .replace)
        XCTAssertEqual(replaced.expensesAdded, 3)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<Expense>()), 3)
        XCTAssertEqual(AppSettings.current(in: target).monthlyIncome, 5200, "replace takes the backup's income")
        XCTAssertEqual(try target.fetch(FetchDescriptor<CategoryBudget>()).first?.cap, 550)
    }

    func testMonthsCarryTheirCurrencyThroughABackup() throws {
        let source = try makeContext()
        try seed(source)
        source.insert(MonthSnapshot(year: 2026, month: 7, total: 2800, updatedAt: Date(timeIntervalSince1970: 1_700_000_500), currencyCode: "EUR"))
        try source.save()

        var document = try BackupService.document(from: source)
        XCTAssertEqual(document.snapshots.map(\.currencyCode), ["EUR", "USD"], "a month without a currency of its own is written in the backup's base")

        // A backup from before months knew their currency.
        document.snapshots[1].currencyCode = nil
        let target = try makeContext()
        try BackupService.restore(document, into: target, mode: .replace)
        let restored = try target.fetch(FetchDescriptor<MonthSnapshot>(sortBy: [SortDescriptor(\.key)]))
        XCTAssertEqual(restored.map(\.currencyCode), ["EUR", "USD"], "an old record takes the backup's base, so a USD backup never charts as EUR months on a EUR device")
        let november = Calendar.gregorianLocal.date(from: DateComponents(year: 2026, month: 11, day: 12))!
        XCTAssertEqual(SnapshotService.history(from: restored, months: 12, now: november, base: "EUR").map(\.key), ["2026-07"], "only the EUR month charts under a EUR base")
        XCTAssertEqual(SnapshotService.history(from: restored, months: 12, now: november, base: "USD").map(\.key), ["2026-08"])
    }

    func testReplaceRewritesRowsInPlaceInsteadOfReinsertingThem() throws {
        // A delete-then-insert of the same identity would reach other
        // devices as an original beside a restored copy; rewriting the row
        // keeps one identity per id, category, rate and month.
        let source = try makeContext()
        try seed(source)
        let document = try BackupService.document(from: source)
        let rentRecord = try XCTUnwrap(document.expenses.first { $0.name == "Rent" })

        let target = try makeContext()
        let staleRent = Expense(id: rentRecord.id, name: "Rent (old)", amount: 1000, category: .housing)
        let localOnly = Expense(name: "Local only", amount: 10, category: .other)
        let staleBudget = CategoryBudget(category: .food, cap: 999)
        let staleSnapshot = MonthSnapshot(year: 2026, month: 8, total: 1, updatedAt: Date(timeIntervalSince1970: 1))
        let staleRate = ExchangeRate(code: "EUR", rateToBase: 2, baseCode: "USD", updatedAt: Date(timeIntervalSince1970: 1))
        for row in [staleRent, localOnly] { target.insert(row) }
        target.insert(staleBudget); target.insert(staleSnapshot); target.insert(staleRate)
        try target.save()

        let summary = try BackupService.restore(document, into: target, mode: .replace)

        XCTAssertEqual(summary, RestoreSummary(expensesAdded: 3, expensesSkipped: 0, budgetsAdded: 1, ratesAdded: 1, snapshotsAdded: 1))
        let rent = try XCTUnwrap(try target.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.name == "Rent" })).first)
        XCTAssertTrue(rent === staleRent, "the existing row was rewritten, not replaced by a copy")
        XCTAssertEqual(rent.amount, 1900)
        XCTAssertEqual(rent.createdAt, rentRecord.createdAt)
        XCTAssertEqual(try target.fetchCount(FetchDescriptor<Expense>()), 3)
        XCTAssertTrue(try target.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.name == "Local only" })).isEmpty, "a row the backup doesn't know goes")
        XCTAssertTrue(try XCTUnwrap(try target.fetch(FetchDescriptor<CategoryBudget>()).first) === staleBudget)
        XCTAssertEqual(staleBudget.cap, 550)
        XCTAssertTrue(try XCTUnwrap(try target.fetch(FetchDescriptor<MonthSnapshot>()).first) === staleSnapshot)
        XCTAssertEqual(staleSnapshot.total, 3410)
        XCTAssertTrue(try XCTUnwrap(try target.fetch(FetchDescriptor<ExchangeRate>()).first) === staleRate)
        XCTAssertEqual(staleRate.rateToBase, Decimal(string: "1.08"))
    }

    /// decode read the whole file before looking at format and version, so
    /// a version-2 file that drops a field the current struct needs was
    /// reported as "not a Monthlio backup" instead of as needing a newer app.
    func testANewerBackupWithAChangedShapeIsReportedAsNewer() throws {
        let newer = Data(#"{"format": "monthlio-backup", "version": 2, "expenses": [], "categories": []}"#.utf8)
        XCTAssertThrowsError(try BackupService.decode(newer)) { XCTAssertEqual($0 as? BackupError, .unsupportedVersion(2)) }

        let damaged = Data(#"{"format": "monthlio-backup", "version": 1, "expenses": []}"#.utf8)
        XCTAssertThrowsError(try BackupService.decode(damaged)) { error in
            guard case .damaged(let detail) = error as? BackupError else { return XCTFail("\(error)") }
            XCTAssertEqual(detail, "the exportedAt field is missing")
            XCTAssertEqual(error.localizedDescription, "This Monthlio backup is damaged: the exportedAt field is missing.")
        }
        XCTAssertThrowsError(try BackupService.decode(Data("[1, 2]".utf8))) { XCTAssertEqual($0 as? BackupError, .notABackup) }
    }

    func testDecodeRejectsForeignFilesAndNewerVersions() throws {
        XCTAssertThrowsError(try BackupService.decode(Data("not json".utf8))) { XCTAssertEqual($0 as? BackupError, .unreadable) }
        XCTAssertThrowsError(try BackupService.decode(Data("{\"hello\": 1}".utf8))) { XCTAssertEqual($0 as? BackupError, .notABackup) }

        let source = try makeContext()
        var document = try BackupService.document(from: source)
        document.format = "other-app"
        XCTAssertThrowsError(try BackupService.decode(try BackupDocument.makeEncoder().encode(document))) { XCTAssertEqual($0 as? BackupError, .notABackup) }
        document.format = BackupDocument.format
        document.version = BackupDocument.currentVersion + 1
        XCTAssertThrowsError(try BackupService.decode(try BackupDocument.makeEncoder().encode(document))) {
            XCTAssertEqual($0 as? BackupError, .unsupportedVersion(BackupDocument.currentVersion + 1))
        }
    }

    func testRestoreSkipsCorruptRecordsInsteadOfFailing() throws {
        let target = try makeContext()
        let document = BackupDocument(
            exportedAt: .now,
            appVersion: nil,
            settings: nil,
            expenses: [
                .init(id: UUID(), name: "  ", amount: "10", currencyCode: "USD", category: "food", cadence: "monthly", dueDay: nil, chargeDate: nil, isActive: true, notes: nil, createdAt: .now, previousAmount: nil, amountChangedAt: nil),
                .init(id: UUID(), name: "Bad amount", amount: "lots", currencyCode: "USD", category: "food", cadence: "monthly", dueDay: nil, chargeDate: nil, isActive: true, notes: nil, createdAt: .now, previousAmount: nil, amountChangedAt: nil),
                .init(id: UUID(), name: "Odd enums", amount: "12", currencyCode: "USD", category: "spaceships", cadence: "hourly", dueDay: 40, chargeDate: nil, isActive: true, notes: nil, createdAt: .now, previousAmount: nil, amountChangedAt: nil),
            ],
            budgets: [.init(category: "food", cap: "-5")],
            exchangeRates: [],
            snapshots: [.init(year: 2026, month: 13, total: "1", updatedAt: .now)]
        )

        let summary = try BackupService.restore(document, into: target, mode: .replace)

        XCTAssertEqual(summary.expensesAdded, 1)
        XCTAssertEqual(summary.expensesSkipped, 2)
        XCTAssertEqual(summary.budgetsAdded, 0)
        XCTAssertEqual(summary.snapshotsAdded, 0)
        let odd = try XCTUnwrap(try target.fetch(FetchDescriptor<Expense>()).first)
        XCTAssertEqual(odd.category, .other)
        XCTAssertEqual(odd.cadence, .monthly)
        XCTAssertNil(odd.dueDay)
    }

    func testIsEmptyOnlyBeforeAnythingIsEntered() throws {
        let context = try makeContext()
        XCTAssertTrue(BackupService.isEmpty(context))
        context.insert(Expense(name: "Rent", amount: 1, category: .housing))
        XCTAssertFalse(BackupService.isEmpty(context))
    }

    func testDecimalBackupStringsRoundTrip() {
        for value in [Decimal(0), Decimal(1500), Decimal(string: "15.49")!, Decimal(string: "606.6666666666666667")!, MoneyLimits.maxAmount] {
            XCTAssertEqual(Decimal(backupString: value.backupString), value)
        }
        XCTAssertNil(Decimal(backupString: "abc"))
        XCTAssertNil(Decimal(backupString: ""))
    }
}

import XCTest
@testable import Monthlio

@MainActor
final class WidgetSnapshotWriterTests: XCTestCase {
    private let converter = CurrencyConverter(baseCode: "USD")

    override func tearDown() async throws {
        WidgetSnapshotWriter.storeURL = WidgetSnapshotStore.fileURL
        WidgetSnapshotWriter.clock = ContinuousClock()
        try await super.tearDown()
    }

    func testADiscreetSnapshotFileCarriesNoNamesOrAmounts() throws {
        let rent = Expense(name: "Rent", amount: 1850, currencyCode: "USD", category: .housing, dueDay: 1, colorHex: "#FF3B30")
        let snapshot = WidgetSnapshotWriter.snapshot(expenses: [rent], discreet: true, converter: converter)

        XCTAssertTrue(snapshot.discreet)
        XCTAssertEqual(snapshot.monthlyTotal, "")
        XCTAssertEqual(snapshot.recurringMonthlyTotal, "")
        XCTAssertFalse(snapshot.charges.isEmpty)
        XCTAssertTrue(snapshot.charges.allSatisfy { $0.name.isEmpty && $0.amount.isEmpty && $0.colorHex == nil && $0.category == ExpenseCategory.other.rawValue })
        let encoded = try JSONEncoder().encode(snapshot)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("Rent"), "the file on disk never holds the name")

        let content = WidgetTimelineBuilder.content(from: snapshot, at: .now)
        XCTAssertNil(content.monthlyTotal)
        XCTAssertTrue(content.isDiscreet)
        XCTAssertNotNil(content.daysUntilNext, "the countdown still works")

        let open = WidgetSnapshotWriter.snapshot(expenses: [rent], discreet: false, converter: converter)
        XCTAssertEqual(open.charges.first?.name, "Rent")
        XCTAssertEqual(open.charges.first?.amount, "1850")
    }

    /// No App Group container (a build without the entitlement), a full
    /// disk or a sandbox change: the app carries on, and the failure is
    /// counted so a test or a log can see it instead of lost.
    func testAWriteThatFailsIsCountedAndTheAppCarriesOn() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "widget-not-a-folder-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        WidgetSnapshotWriter.storeURL = file.appending(path: "snapshot.json")
        let writes = WidgetSnapshotWriter.writes
        let failures = WidgetSnapshotWriter.writeFailures

        WidgetSnapshotWriter.update(expenses: [Expense(name: "Rent", amount: 1850, currencyCode: "USD", category: .housing, dueDay: 1)], discreet: false, converter: converter)
        WidgetSnapshotWriter.flush()

        XCTAssertEqual(WidgetSnapshotWriter.writes, writes, "nothing was written")
        XCTAssertEqual(WidgetSnapshotWriter.writeFailures, failures + 1)
        XCTAssertNil(WidgetSnapshotStore.load(from: WidgetSnapshotWriter.storeURL))
    }

    func testABurstOfEditsWritesOnceAndLeavingTheAppWritesAtOnce() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "widget-\(UUID().uuidString).json")
        let clock = TestClock()
        WidgetSnapshotWriter.storeURL = url
        WidgetSnapshotWriter.clock = clock
        let before = WidgetSnapshotWriter.writes
        let rent = Expense(name: "Rent", amount: 1850, currencyCode: "USD", category: .housing, dueDay: 1)

        WidgetSnapshotWriter.update(expenses: [rent], discreet: false, converter: converter)
        rent.amount = 1900
        WidgetSnapshotWriter.update(expenses: [rent], discreet: false, converter: converter)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "nothing is written during the burst")

        let write = try XCTUnwrap(WidgetSnapshotWriter.pending?.task)
        await clock.waitForSleepers()
        clock.advance(by: WidgetSnapshotWriter.debounce)
        await write.value
        XCTAssertEqual(WidgetSnapshotWriter.writes, before + 1, "one write for the burst")
        XCTAssertEqual(WidgetSnapshotStore.load(from: url)?.charges.first?.amount, "1900", "the last edit wins")

        rent.amount = 1950
        WidgetSnapshotWriter.update(expenses: [rent], discreet: false, converter: converter)
        WidgetSnapshotWriter.flush()
        XCTAssertEqual(WidgetSnapshotWriter.writes, before + 2)
        XCTAssertEqual(WidgetSnapshotStore.load(from: url)?.charges.first?.amount, "1950")

        WidgetSnapshotWriter.update(expenses: [rent], discreet: false, converter: converter)
        WidgetSnapshotWriter.flush()
        XCTAssertEqual(WidgetSnapshotWriter.writes, before + 2, "an unchanged snapshot is not rewritten")
    }
}

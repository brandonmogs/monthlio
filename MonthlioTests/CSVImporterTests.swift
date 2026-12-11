import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class CSVImporterTests: XCTestCase {
    private var container: ModelContainer?

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    private func makeContext() throws -> ModelContext {
        let container = try TestContainer.make()
        self.container = container
        return container.mainContext
    }

    func testRoundTripsMonthliosOwnExport() throws {
        let expenses = [
            Expense(name: "Rent, downtown", amount: 1850, currencyCode: "USD", category: .housing, cadence: .monthly, dueDay: 1),
            Expense(name: "VPN", amount: Decimal(string: "59.88")!, currencyCode: "EUR", category: .subscriptions, cadence: .yearly, dueDay: 14, notes: "renews in May"),
            Expense(name: "HBO Max", amount: Decimal(string: "15.99")!, currencyCode: "USD", category: .subscriptions, cadence: .monthly, dueDay: 9, isActive: false),
            Expense(name: "=Concert", amount: 180, currencyCode: "USD", category: .entertainment, cadence: .oneTime, chargeDate: Calendar.current.date(byAdding: .day, value: 40, to: .now)),
        ]
        let csv = CSVExporter.csv(from: expenses, converter: CurrencyConverter(baseCode: "USD"))

        let preview = try CSVImporter.preview(csv, baseCurrency: "USD")

        XCTAssertTrue(preview.hadHeader)
        XCTAssertTrue(preview.skipped.isEmpty)
        XCTAssertEqual(preview.expenses.count, 4)
        XCTAssertEqual(preview.expenses.map(\.name), ["Rent, downtown", "VPN", "HBO Max", "=Concert"])
        XCTAssertEqual(preview.expenses.map(\.amount), [1850, Decimal(string: "59.88")!, Decimal(string: "15.99")!, 180])
        XCTAssertEqual(preview.expenses.map(\.currencyCode), ["USD", "EUR", "USD", "USD"])
        XCTAssertEqual(preview.expenses.map(\.cadence), [.monthly, .yearly, .monthly, .oneTime])
        XCTAssertEqual(preview.expenses.map(\.category), [.housing, .subscriptions, .subscriptions, .entertainment])
        XCTAssertEqual(preview.expenses.map(\.dueDay), [1, 14, 9, nil])
        XCTAssertEqual(preview.expenses.map(\.isActive), [true, true, false, true])
        XCTAssertEqual(preview.expenses[1].notes, "renews in May")
        XCTAssertNotNil(preview.expenses[0].createdAt)
        let chargeDate = try XCTUnwrap(preview.expenses[3].chargeDate)
        XCTAssertTrue(ChargeDay.isCivil(chargeDate), "charge dates are stored as civil days")
        XCTAssertTrue(Calendar.current.isDate(ChargeDay.local(chargeDate), inSameDayAs: expenses[3].chargeDate!), "a one-time expense keeps its charge day")
    }

    func testEuropeanExportsWithSemicolonsAndDotThousandsImportCorrectly() throws {
        let csv = """
        Name;Amount;Cadence
        Miete;1.850;monthly
        Strom;49,90;monthly
        Auto;1.234.567;yearly
        """
        let preview = try CSVImporter.preview(csv, baseCurrency: "EUR")
        XCTAssertTrue(preview.hadHeader)
        XCTAssertEqual(preview.expenses.map(\.amount), [1850, Decimal(string: "49.90")!, 1234567])
        XCTAssertEqual(preview.expenses.map(\.cadence), [.monthly, .monthly, .yearly])
    }

    func testADotWithThreeDigitsStaysADecimalWithoutCommaEvidence() throws {
        let preview = try CSVImporter.preview("Name,Amount\nRent,1.850\n", baseCurrency: "USD")
        XCTAssertEqual(preview.expenses.first?.amount, Decimal(string: "1.85"), "no comma-decimal amount in the file, so the dot stays a decimal")
    }

    func testScientificNotationIsNotAnAmount() throws {
        let preview = try CSVImporter.preview("Name,Amount\nRent,1.5e3\n", baseCurrency: "USD")
        XCTAssertTrue(preview.expenses.isEmpty)
        XCTAssertEqual(preview.skipped.first?.reason, "No usable amount")
    }

    func testAHeaderlessRowWhoseNameIsAnAliasIsStillData() throws {
        XCTAssertNil(CSVImporter.detectColumns(in: ["Service", "12.99", "monthly"]))
        XCTAssertNil(CSVImporter.detectColumns(in: ["Netflix", "15.49"]))
        XCTAssertNotNil(CSVImporter.detectColumns(in: ["Amount", "Currency"]))
        XCTAssertNotNil(CSVImporter.detectColumns(in: ["Name", "Amount"]))
        let preview = try CSVImporter.preview("Service,12.99,monthly\n", baseCurrency: "USD")
        XCTAssertFalse(preview.hadHeader)
        XCTAssertEqual(preview.expenses.map(\.name), ["Service"])
    }

    func testARowRepeatedInsideTheFileImportsOnce() throws {
        let csv = """
        Name,Amount,Cadence
        Netflix,15.49,monthly
        Netflix,15.49,monthly
        Spotify,10.99,monthly
        """
        let preview = try CSVImporter.preview(csv, baseCurrency: "USD")
        XCTAssertEqual(preview.expenses.map(\.name), ["Netflix", "Spotify"])
        XCTAssertEqual(preview.duplicates, 1, "the second Netflix line is a duplicate of the first")
    }

    func testMapsLooseHeadersAndValuesFromOtherApps() throws {
        let csv = """
        Service,Price,Billing Cycle,Type,Next Payment,Status
        Netflix,"$15.49",Monthly,Streaming,2026-10-12,Active
        Car insurance,"€420,00",quarterly,Insurance,15,active
        Gym,45,every month,Fitness,,cancelled
        Prime,139.00,annual,Shopping,8th,yes
        """
        let preview = try CSVImporter.preview(csv, baseCurrency: "USD")

        XCTAssertEqual(preview.expenses.count, 4)
        let netflix = preview.expenses[0]
        XCTAssertEqual(netflix.amount, Decimal(string: "15.49")!)
        XCTAssertEqual(netflix.currencyCode, "USD")
        XCTAssertEqual(netflix.cadence, .monthly)
        XCTAssertEqual(netflix.category, .subscriptions)
        XCTAssertEqual(netflix.dueDay, 12)

        let insurance = preview.expenses[1]
        XCTAssertEqual(insurance.amount, 420)
        XCTAssertEqual(insurance.currencyCode, "EUR")
        XCTAssertEqual(insurance.cadence, .quarterly)
        XCTAssertEqual(insurance.category, .insurance)
        XCTAssertEqual(insurance.dueDay, 15)

        XCTAssertEqual(preview.expenses[2].category, .health)
        XCTAssertFalse(preview.expenses[2].isActive)
        XCTAssertEqual(preview.expenses[3].cadence, .yearly)
        XCTAssertEqual(preview.expenses[3].dueDay, 8)
    }

    func testANextPaymentDateAnchorsRecurringCharges() throws {
        let preview = try CSVImporter.preview("Name,Amount,Billing,Next Payment\nInsurance,420,quarterly,2026-10-15\nTicket,30,once,2026-10-20\n", baseCurrency: "USD")
        XCTAssertEqual(preview.expenses[0].dueDay, 15)
        let anchor = try XCTUnwrap(preview.expenses[0].chargeDate)
        XCTAssertTrue(ChargeDay.isCivil(anchor))
        XCTAssertEqual(Calendar.current.dateComponents([.year, .month, .day], from: ChargeDay.local(anchor)).day, 15)
        XCTAssertNil(preview.expenses[1].dueDay)
        XCTAssertNotNil(preview.expenses[1].chargeDate)
    }

    func testADueDayBesideAChargeDateTakesTheDateDay() throws {
        let preview = try CSVImporter.preview("Name,Amount,Cadence,Due Day,Charge Date\nGym,40,monthly,5,2026-12-20\nInsurance,420,quarterly,5,2026-12-20\n", baseCurrency: "USD")
        XCTAssertEqual(preview.expenses[0].dueDay, 20, "the full date is the more exact of the two")
        let anchor = try XCTUnwrap(preview.expenses[0].chargeDate)
        XCTAssertEqual(Calendar.gregorianLocal.dateComponents([.year, .month, .day], from: ChargeDay.local(anchor)), DateComponents(year: 2026, month: 12, day: 20))
        XCTAssertEqual(preview.expenses[1].dueDay, 5, "a date-stepped cadence keeps the day as the hint it is")
    }

    func testHeaderlessFileUsesNameThenAmountThenGuesses() throws {
        let preview = try CSVImporter.preview("Rent,1850,USD,monthly,housing\nSpotify,10.99\nBooks,25,yearly\n", baseCurrency: "GBP")

        XCTAssertFalse(preview.hadHeader)
        XCTAssertEqual(preview.expenses.map(\.name), ["Rent", "Spotify", "Books"])
        XCTAssertEqual(preview.expenses.map(\.currencyCode), ["USD", "GBP", "GBP"])
        XCTAssertEqual(preview.expenses.map(\.cadence), [.monthly, .monthly, .yearly])
        XCTAssertEqual(preview.expenses.map(\.category), [.housing, .other, .other])
    }

    func testSkipsRowsWithoutNameOrAmountAndReportsLines() throws {
        let preview = try CSVImporter.preview("Name,Amount\n,12\nRent,abc\nOK,5\nNeg,-3\n", baseCurrency: "USD")

        XCTAssertEqual(preview.expenses.map(\.name), ["OK"])
        XCTAssertEqual(preview.skipped.map(\.line), [2, 3, 5])
    }

    /// "line N" counted the kept rows, so a blank line or a multi-line
    /// quoted field above a bad row shifted its number.
    func testSkippedRowsAreNamedByTheLineTheFileShows() throws {
        let preview = try CSVImporter.preview("Name,Amount\n\n\"Multi\nline\",abc\nOK,5\nBad,x\n", baseCurrency: "USD")

        XCTAssertEqual(preview.expenses.map(\.name), ["OK"])
        XCTAssertEqual(preview.skipped.map(\.line), [3, 6])
    }

    /// Excel's "Unicode Text" export is UTF-16 with a byte-order mark; it
    /// failed UTF-8, was read as Latin-1 into junk headers, and refused.
    func testExcelsUnicodeTextExportReads() throws {
        let text = "Name\tAmount\nCafé\t12,50\n"
        var little = Data([0xFF, 0xFE])
        little.append(try XCTUnwrap(text.data(using: .utf16LittleEndian)))
        var big = Data([0xFE, 0xFF])
        big.append(try XCTUnwrap(text.data(using: .utf16BigEndian)))
        for data in [little, big] {
            let preview = try CSVImporter.preview(try XCTUnwrap(CSVImporter.text(from: data)), baseCurrency: "EUR")
            XCTAssertEqual(preview.expenses.map(\.name), ["Café"])
            XCTAssertEqual(preview.expenses.first?.amount, Decimal(string: "12.5"))
        }
        var marked = Data([0xEF, 0xBB, 0xBF])
        marked.append(Data(text.utf8))
        XCTAssertEqual(try CSVImporter.preview(try XCTUnwrap(CSVImporter.text(from: marked)), baseCurrency: "EUR").expenses.map(\.name), ["Café"], "a UTF-8 mark is skipped by the parser")
        XCTAssertEqual(CSVImporter.text(from: try XCTUnwrap(text.data(using: .isoLatin1))), text, "Latin-1 still reads")
    }

    /// Numbers and Excel write U+2212 for a minus in several locales, and
    /// accounting formats wrap a negative in parentheses; both imported as
    /// charges of the amount instead of being refused like "-12.50".
    func testAUnicodeMinusAndAccountingParenthesesAreRefusedLikeAMinus() {
        XCTAssertNil(CSVImporter.parseAmount("\u{2212}12.50").amount)
        XCTAssertNil(CSVImporter.parseAmount("(12.50)").amount)
        XCTAssertNil(CSVImporter.parseAmount("($12.50)").amount)
        XCTAssertNil(CSVImporter.parseAmount("'\u{2212}12.50").amount)
        XCTAssertEqual(CSVImporter.parseAmount("(12.50").amount, Decimal(string: "12.5"), "only a closed pair means negative")
    }

    /// In a file sniffed as comma-decimal, thousands take a dot, so the one
    /// comma in "4,005" (a KWD price) is the decimal whatever the digit count.
    func testOneCommaIsTheDecimalInACommaDecimalFile() throws {
        XCTAssertEqual(CSVImporter.parseAmount("4,005", style: .commaDecimal).amount, Decimal(string: "4.005"))
        XCTAssertEqual(CSVImporter.parseAmount("4,005", style: .dotDecimal).amount, 4005, "a dot-decimal file groups thousands with it")
        XCTAssertEqual(CSVImporter.parseAmount("1,234,567", style: .commaDecimal).amount, 1234567, "two commas can only group")
        let preview = try CSVImporter.preview("Name;Amount\nCoffee;12,50\nDinar;4,005\n", baseCurrency: "KWD")
        XCTAssertEqual(preview.expenses.map(\.amount), [Decimal(string: "12.5"), Decimal(string: "4.005")])
    }

    func testDetectsDuplicatesAgainstExistingExpenses() throws {
        let existing = [Expense(name: "Netflix", amount: Decimal(string: "15.49")!, category: .subscriptions, cadence: .monthly)]
        let preview = try CSVImporter.preview("Name,Amount,Cadence\n netflix ,15.49,monthly\nNetflix,15.49,yearly\n", baseCurrency: "USD", existing: existing)

        XCTAssertEqual(preview.duplicates, 1)
        XCTAssertEqual(preview.expenses.map(\.cadence), [.yearly])
    }

    func testRejectsFilesWithoutUsableColumns() {
        XCTAssertThrowsError(try CSVImporter.preview("", baseCurrency: "USD")) { XCTAssertEqual($0 as? CSVImportError, .empty) }
        XCTAssertThrowsError(try CSVImporter.preview("Date,Payee\n2026-01-01,Rent\n", baseCurrency: "USD")) { XCTAssertEqual($0 as? CSVImportError, .noUsableColumns) }
        XCTAssertThrowsError(try CSVImporter.preview("just,words,here\n", baseCurrency: "USD")) { XCTAssertEqual($0 as? CSVImportError, .noUsableColumns) }
    }

    func testAmountParsingVariants() {
        XCTAssertEqual(CSVImporter.parseAmount("$1,850.00").amount, 1850)
        XCTAssertEqual(CSVImporter.parseAmount("1.234,56").amount, Decimal(string: "1234.56")!)
        XCTAssertEqual(CSVImporter.parseAmount("12,5").amount, Decimal(string: "12.5")!)
        XCTAssertEqual(CSVImporter.parseAmount("1,234,567").amount, 1234567)
        XCTAssertEqual(CSVImporter.parseAmount("'15.49").amount, Decimal(string: "15.49")!)
        XCTAssertEqual(CSVImporter.parseAmount("€59.88").currency, "EUR")
        XCTAssertEqual(CSVImporter.parseAmount("£9").amount, 9)
        XCTAssertNil(CSVImporter.parseAmount("'-12.50").amount)
        XCTAssertNil(CSVImporter.parseAmount("free").amount)
    }

    func testCadenceAndCategoryAliases() {
        XCTAssertEqual(CSVImporter.parseCadence("Bi-weekly"), .biweekly)
        XCTAssertEqual(CSVImporter.parseCadence("every 2 weeks"), .biweekly)
        XCTAssertEqual(CSVImporter.parseCadence("Weekly"), .weekly)
        XCTAssertEqual(CSVImporter.parseCadence("Annually"), .yearly)
        XCTAssertEqual(CSVImporter.parseCadence("One-time"), .oneTime)
        XCTAssertEqual(CSVImporter.parseCadence("per month"), .monthly)
        XCTAssertNil(CSVImporter.parseCadence("sometimes"))

        XCTAssertEqual(CSVImporter.parseCategory("Car insurance"), .insurance)
        XCTAssertEqual(CSVImporter.parseCategory("Student loan"), .loan)
        XCTAssertEqual(CSVImporter.parseCategory("Groceries"), .food)
        XCTAssertEqual(CSVImporter.parseCategory("Utilities"), .utilities)
        XCTAssertEqual(CSVImporter.parseCategory("subscriptions"), .subscriptions)
        XCTAssertNil(CSVImporter.parseCategory("miscellaneous"))
    }

    func testCommitInsertsExpensesIntoTheStore() throws {
        let context = try makeContext()
        let preview = try CSVImporter.preview("Name,Amount,Cadence,Category,Due Day\nRent,1850,monthly,housing,1\nTicket,80,once,entertainment,\n", baseCurrency: "USD")

        let count = try CSVImporter.commit(preview, into: context)

        XCTAssertEqual(count, 2)
        let stored = try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.name)]))
        XCTAssertEqual(stored.map(\.name), ["Rent", "Ticket"])
        XCTAssertEqual(stored[0].dueDay, 1)
        XCTAssertEqual(stored[1].cadence, .oneTime)
        XCTAssertNotNil(stored[1].chargeDate)
    }
}

import SwiftData
import XCTest
@testable import Monthlio

@MainActor
final class StatementImporterTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }

    private let statement = """
    Date,Description,Amount
    2026-09-12,NETFLIX.COM 866-579-7172 CA,-15.49
    2026-10-12,NETFLIX.COM 866-579-7172 CA,-15.49
    2026-11-12,NETFLIX.COM 866-579-7172 CA,-17.99
    2026-09-03,PAYPAL *SPOTIFY,-10.99
    2026-10-03,PAYPAL *SPOTIFY,-10.99
    2026-11-03,PAYPAL *SPOTIFY,-10.99
    2026-09-02,STARBUCKS #1234 SEATTLE WA,-5.40
    2026-09-19,STARBUCKS #1234 SEATTLE WA,-6.10
    2026-10-28,STARBUCKS #1234 SEATTLE WA,-5.40
    2026-11-30,STARBUCKS #1234 SEATTLE WA,-4.95
    2026-10-05,PLANET FITNESS,-24.99
    2026-11-05,PLANET FITNESS,-24.99
    2026-11-02,TRADER JOE'S #512,-84.10
    2026-11-09,TRADER JOE'S #512,-91.30
    2026-11-16,TRADER JOE'S #512,-77.25
    2026-11-23,TRADER JOE'S #512,-88.00
    2026-11-30,TRADER JOE'S #512,-90.15
    2025-11-20,AMAZON PRIME MEMBERSHIP,-139.00
    2026-11-20,AMAZON PRIME MEMBERSHIP,-139.00
    2026-11-15,PAYROLL ACME CORP,4200.00
    2026-11-18,REFUND NETFLIX.COM,15.49
    2026-11-19,,-12.00
    not a date,SOMETHING,-3.00
    """

    func testAStatementYieldsTheChargesThatRepeat() throws {
        let preview = try StatementImporter.preview(statement, baseCurrency: "USD", calendar: calendar)
        XCTAssertEqual(preview.transactions, 19, "the charges; the payroll, the refund and the two bad rows are not")
        XCTAssertEqual(preview.skipped, 4)
        XCTAssertEqual(preview.candidates.map(\.name), ["Trader Joe's", "Netflix.com", "Amazon Prime Membership", "Spotify"], "by monthly cost: weekly 90 is 390 a month, yearly 139 is 11.58")

        let netflix = try XCTUnwrap(preview.candidates.first { $0.name == "Netflix.com" })
        XCTAssertEqual(netflix.cadence, .monthly)
        XCTAssertEqual(netflix.amount, Decimal(string: "17.99"), "the latest charge, after the price rise")
        XCTAssertEqual(netflix.dueDay, 12)
        XCTAssertNil(netflix.chargeDate)
        XCTAssertEqual(netflix.count, 3)
        XCTAssertEqual(netflix.category, .subscriptions)
        XCTAssertTrue(netflix.isSelected)
        XCTAssertFalse(netflix.amountVaries, "17.99 against 15.49 is a price rise, not a varying bill")

        let groceries = try XCTUnwrap(preview.candidates.first { $0.name == "Trader Joe's" })
        XCTAssertEqual(groceries.cadence, .weekly)
        XCTAssertNil(groceries.dueDay)
        XCTAssertEqual(groceries.chargeDate.map { ChargeDay.local($0, calendar: calendar) }, calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12)))
        XCTAssertEqual(groceries.category, .food)
        XCTAssertTrue(groceries.amountVaries)

        XCTAssertEqual(preview.candidates.first { $0.name == "Amazon Prime Membership" }?.cadence, .yearly, "two charges a year apart are enough for a yearly one")
        XCTAssertEqual(preview.candidates.first { $0.name == "Planet Fitness" }?.cadence, nil, "two monthly charges are not yet a pattern")
        XCTAssertFalse(preview.candidates.contains { $0.name.hasPrefix("Starbucks") }, "irregular coffee is not a subscription")
        XCTAssertEqual(preview.candidates.first { $0.name == "Spotify" }?.category, .subscriptions)
    }

    func testTheSheetTicksOffWhatIsAlreadyTrackedAndCommitsTheRest() throws {
        let netflix = Expense(name: "Netflix.com", amount: Decimal(string: "17.99")!, currencyCode: "USD", category: .subscriptions)
        let preview = try StatementImporter.preview(statement, baseCurrency: "USD", existing: [netflix], calendar: calendar)
        let tracked = try XCTUnwrap(preview.candidates.first { $0.name == "Netflix.com" })
        XCTAssertTrue(tracked.alreadyTracked)
        XCTAssertFalse(tracked.isSelected, "unticked, so it isn't added twice")
        XCTAssertEqual(preview.selected.count, 3)

        let container = try TestContainer.make()
        let context = container.mainContext
        XCTAssertEqual(try StatementImporter.commit(preview.candidates, into: context), 3)
        let saved = try context.fetch(FetchDescriptor<Expense>(sortBy: [SortDescriptor(\.name)]))
        XCTAssertEqual(saved.map(\.name), ["Amazon Prime Membership", "Spotify", "Trader Joe's"])
        let spotify = try XCTUnwrap(saved.first { $0.name == "Spotify" })
        XCTAssertEqual(spotify.cadence, .monthly)
        XCTAssertEqual(spotify.dueDay, 3)
        XCTAssertEqual(spotify.amount, Decimal(string: "10.99"))
        XCTAssertTrue(spotify.notes?.contains("3 charges") ?? false, spotify.notes ?? "")
        let prime = try XCTUnwrap(saved.first { $0.name == "Amazon Prime Membership" })
        XCTAssertEqual(prime.cadence, .yearly)
        XCTAssertNotNil(prime.chargeDate, "a yearly schedule steps from the last charge")
        XCTAssertTrue(UpcomingChargeCalculator.canPlace(prime))
    }

    func testBankLayoutsWithDebitColumnsAndDayFirstDates() throws {
        let bank = """
        Booking Date;Details;Debit;Credit
        14/09/2026;VODAFONE GMBH;29,99;
        14/10/2026;VODAFONE GMBH;29,99;
        14/11/2026;VODAFONE GMBH;29,99;
        25/09/2026;SALARY;;3.100,00
        01/10/2026;MIETE WOHNUNG;1.250,00;
        01/11/2026;MIETE WOHNUNG;1.250,00;
        01/12/2026;MIETE WOHNUNG;1.250,00;
        """
        let preview = try StatementImporter.preview(bank, baseCurrency: "EUR", calendar: calendar)
        XCTAssertEqual(preview.transactions, 6)
        XCTAssertEqual(preview.skipped, 1, "the salary is a credit")
        XCTAssertEqual(preview.candidates.map(\.name), ["Miete Wohnung", "Vodafone Gmbh"])
        XCTAssertEqual(preview.candidates[0].amount, 1250)
        XCTAssertEqual(preview.candidates[0].dueDay, 1)
        XCTAssertEqual(preview.candidates[1].amount, Decimal(string: "29.99"))
        XCTAssertEqual(preview.candidates[1].dueDay, 14, "14/09 is the fourteenth of September, not a fourteenth month")
        XCTAssertEqual(preview.candidates[1].category, .phone)
    }

    func testMerchantNamesAmountsAndDatesAreRead() {
        XCTAssertEqual(StatementImporter.displayName("NETFLIX.COM 866-579-7172 CA"), "Netflix.com")
        XCTAssertEqual(StatementImporter.displayName("PAYPAL *SPOTIFY"), "Spotify")
        XCTAssertEqual(StatementImporter.displayName("STARBUCKS #1234 SEATTLE WA"), "Starbucks")
        XCTAssertEqual(StatementImporter.displayName("Trader Joe's #512"), "Trader Joe's")
        XCTAssertEqual(StatementImporter.merchantKey("NETFLIX.COM 866-579-7172 CA"), StatementImporter.merchantKey("Netflix.com"))
        XCTAssertEqual(StatementImporter.merchantKey("POS PURCHASE AMAZON PRIME MEMBERSHIP"), "amazon prime")

        XCTAssertEqual(StatementImporter.parseSignedAmount("-15.49")?.negative, true)
        XCTAssertEqual(StatementImporter.parseSignedAmount("(15.49)")?.negative, true)
        XCTAssertEqual(StatementImporter.parseSignedAmount("15.49-")?.negative, true)
        XCTAssertEqual(StatementImporter.parseSignedAmount("-$15.49")?.amount, Decimal(string: "15.49"))
        XCTAssertEqual(StatementImporter.parseSignedAmount("$-15.49")?.negative, true)
        XCTAssertEqual(StatementImporter.parseSignedAmount("15.49 DR")?.negative, true)
        XCTAssertEqual(StatementImporter.parseSignedAmount("15.49 CR")?.negative, false)
        XCTAssertEqual(StatementImporter.parseSignedAmount("€9,99", style: .commaDecimal)?.currency, "EUR")
        XCTAssertNil(StatementImporter.parseSignedAmount("abc"))

        XCTAssertTrue(StatementImporter.datesAreDayFirst(["14/09/2026", "01/10/2026"]))
        XCTAssertFalse(StatementImporter.datesAreDayFirst(["09/14/2026"]))
        XCTAssertFalse(StatementImporter.datesAreDayFirst(["01/02/2026"]), "no evidence: the month first")
        let noon = calendar.date(from: DateComponents(year: 2026, month: 9, day: 14, hour: 12))
        XCTAssertEqual(StatementImporter.parseDate("14/09/2026", dayFirst: true, calendar: calendar), noon)
        XCTAssertEqual(StatementImporter.parseDate("09/14/2026", dayFirst: false, calendar: calendar), noon)
        XCTAssertEqual(StatementImporter.parseDate("Sep 14, 2026", dayFirst: false, calendar: calendar), noon)
        XCTAssertEqual(StatementImporter.parseDate("14 Sep 2026", dayFirst: true, calendar: calendar), noon)
        XCTAssertEqual(StatementImporter.parseDate("2026-09-14", dayFirst: false, calendar: calendar), noon)
        XCTAssertEqual(StatementImporter.parseDate("14.09.2026", dayFirst: true, calendar: calendar), noon)
        XCTAssertNil(StatementImporter.parseDate("yesterday", dayFirst: false, calendar: calendar))

        XCTAssertEqual(StatementImporter.guessCategory("Geico Insurance"), .insurance)
        XCTAssertEqual(StatementImporter.guessCategory("Planet Fitness"), .health)
        XCTAssertEqual(StatementImporter.guessCategory("Acme Widgets"), .other)
    }

    func testIntervalsNameTheCadence() {
        func dates(_ days: [Int]) -> [Date] {
            days.map { calendar.date(from: DateComponents(year: 2026, month: 1, day: 1 + $0))! }
        }
        XCTAssertEqual(StatementImporter.cadence(for: dates([0, 7, 14, 21]), calendar: calendar), .weekly)
        XCTAssertEqual(StatementImporter.cadence(for: dates([0, 14, 28, 43]), calendar: calendar), .biweekly)
        XCTAssertEqual(StatementImporter.cadence(for: dates([0, 31, 59, 90]), calendar: calendar), .monthly)
        XCTAssertEqual(StatementImporter.cadence(for: dates([0, 91]), calendar: calendar), .quarterly)
        XCTAssertEqual(StatementImporter.cadence(for: dates([0, 365]), calendar: calendar), .yearly)
        XCTAssertNil(StatementImporter.cadence(for: dates([0, 7]), calendar: calendar), "two weekly charges are not yet a pattern")
        XCTAssertNil(StatementImporter.cadence(for: dates([0, 3, 40, 41, 90]), calendar: calendar), "no steady gap")
        XCTAssertNil(StatementImporter.cadence(for: dates([0, 30, 33, 36, 60]), calendar: calendar), "half the gaps disagree")
        XCTAssertNil(StatementImporter.cadence(for: [], calendar: calendar))
    }

    func testFilesWithoutTheColumnsAreRefused() {
        XCTAssertThrowsError(try StatementImporter.preview("", baseCurrency: "USD")) { XCTAssertEqual($0 as? StatementImporter.Error, .empty) }
        XCTAssertThrowsError(try StatementImporter.preview("Name,Amount\nNetflix,15.49", baseCurrency: "USD")) { XCTAssertEqual($0 as? StatementImporter.Error, .noUsableColumns) }
    }
}

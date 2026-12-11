import XCTest
@testable import Monthlio

final class CSVParserTests: XCTestCase {
    func testSplitsFieldsAndRows() {
        XCTAssertEqual(CSVParser.parse("a,b,c\n1,2,3\n"), [["a", "b", "c"], ["1", "2", "3"]])
    }

    func testQuotedFieldsKeepCommasQuotesAndNewlines() {
        let text = "name,notes\n\"Rent, downtown\",\"say \"\"hi\"\"\"\n\"multi\nline\",x\n"
        XCTAssertEqual(CSVParser.parse(text), [
            ["name", "notes"],
            ["Rent, downtown", "say \"hi\""],
            ["multi\nline", "x"],
        ])
    }

    func testHandlesCRLFAndByteOrderMark() {
        XCTAssertEqual(CSVParser.parse("\u{FEFF}a,b\r\n1,2\r\n"), [["a", "b"], ["1", "2"]])
    }

    func testSkipsBlankLinesAndMissingTrailingNewline() {
        XCTAssertEqual(CSVParser.parse("a,b\n\n1,2"), [["a", "b"], ["1", "2"]])
        XCTAssertEqual(CSVParser.parse(""), [])
    }

    func testRowsKnowTheLineTheyStartOn() {
        let rows = CSVParser.parseRows("a,b\n\n\"x\ny\",2\r\nz,3")
        XCTAssertEqual(rows.map(\.line), [1, 3, 5], "a blank line and a line break inside quotes count")
        XCTAssertEqual(rows.map(\.fields), [["a", "b"], ["x\ny", "2"], ["z", "3"]])
        XCTAssertEqual(CSVParser.parse("a,b\n\n\"x\ny\",2\r\nz,3"), rows.map(\.fields))
    }

    func testEmptyFieldsSurvive() {
        XCTAssertEqual(CSVParser.parse("a,,c\n,,\n"), [["a", "", "c"], ["", "", ""]])
    }
}

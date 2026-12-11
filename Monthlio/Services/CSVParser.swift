import Foundation

/// RFC 4180 reader: quoted fields, doubled quotes, newlines inside quotes,
/// CRLF or LF line endings, and a leading byte-order mark. Swift treats
/// "\r\n" as one Character, so line endings are matched with `isNewline`.
/// The delimiter is a comma unless the file says otherwise (Excel writes
/// semicolons or tabs in many European locales).
enum CSVParser {
    /// The delimiter the first line uses most; a comma wins ties.
    static func sniffDelimiter(_ text: String) -> Character {
        let firstLine = text.split(omittingEmptySubsequences: true, whereSeparator: { $0.isNewline }).first.map(String.init) ?? ""
        var best: (Character, Int) = (",", firstLine.filter { $0 == "," }.count)
        for candidate: Character in [";", "\t"] {
            let count = firstLine.filter { $0 == candidate }.count
            if count > best.1 { best = (candidate, count) }
        }
        return best.0
    }

    /// A row and the line it starts on, counted through blank lines and
    /// the line breaks inside quoted fields, so a skipped row can be named
    /// by the line the file shows. The importer counted rows after
    /// filtering, so every blank line or multi-line field above a bad row
    /// shifted its number.
    struct Row: Equatable {
        let line: Int
        let fields: [String]
    }

    static func parse(_ text: String, delimiter: Character = ",") -> [[String]] {
        parseRows(text, delimiter: delimiter).map(\.fields)
    }

    static func parseRows(_ text: String, delimiter: Character = ",") -> [Row] {
        var input = Substring(text)
        if input.hasPrefix("\u{FEFF}") { input = input.dropFirst() }

        var rows: [Row] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var index = input.startIndex
        var line = 1
        var rowStart = 1

        func endField() {
            row.append(field)
            field = ""
        }
        func endRow() {
            endField()
            if !(row.count == 1 && row[0].isEmpty) { rows.append(Row(line: rowStart, fields: row)) }
            row = []
        }

        while index < input.endIndex {
            let character = input[index]
            if inQuotes {
                if character == "\"" {
                    let next = input.index(after: index)
                    if next < input.endIndex, input[next] == "\"" {
                        field.append("\"")
                        index = next
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(character)
                    if character.isNewline { line += 1 }
                }
            } else {
                switch character {
                case "\"":
                    inQuotes = true
                case delimiter:
                    endField()
                case _ where character.isNewline:
                    endRow()
                    line += 1
                    rowStart = line
                default:
                    field.append(character)
                }
            }
            index = input.index(after: index)
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}

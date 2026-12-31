import Foundation

/// Parses quoted comma-separated fields, including doubled quotes and multiline records.
enum RolanCSVRows {
    private enum FieldState { case start, bare, quoted, endQuote }

    static func read(_ input: String, row: (Int, [String]) -> Void) throws {
        var state: FieldState = .start
        var field = ""
        var fields: [String] = []
        var number = 1

        for character in input {
            let newline = character == "\n" || character == "\r\n" || character == "\r"
            switch state {
            case .quoted:
                if character == "\"" { state = .endQuote }
                else { field.append(character) }
                continue
            case .endQuote where character == "\"":
                field.append(character)
                state = .quoted
                continue
            case .start where character == "\"":
                state = .quoted
                continue
            case .start where character == " " || character == "\t":
                continue
            case .endQuote where character != "," && !newline:
                throw RolanMigrationPreview.Failure.invalidCSV
            default:
                break
            }
            if character == "," || newline {
                fields.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
                field.removeAll(keepingCapacity: true)
                state = .start
                if newline {
                    row(number, fields)
                    fields.removeAll(keepingCapacity: true)
                    number += 1
                }
            } else {
                guard character != "\"" else { throw RolanMigrationPreview.Failure.invalidCSV }
                field.append(character)
                state = .bare
            }
        }
        guard state != .quoted else { throw RolanMigrationPreview.Failure.invalidCSV }
        if !fields.isEmpty || !field.isEmpty || state == .endQuote {
            fields.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
            row(number, fields)
        }
    }
}

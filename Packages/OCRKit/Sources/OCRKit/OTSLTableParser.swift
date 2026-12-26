// Packages/OCRKit/Sources/OCRKit/OTSLTableParser.swift
import Foundation

/// Reads PaddleOCR-VL's table output, where cell markers (`<fcel>`, `<ecel>`,
/// `<lcel>`, `<ucel>`, `<xcel>`) each start a cell and `<nl>` ends a row.
/// Follows Glyphnip's `TableParser` for these markers.
enum OTSLTableParser {
    private static let names = ["fcel", "ecel", "lcel", "ucel", "xcel", "nl"]

    /// Tables in output order. Text between rows splits tables and is dropped,
    /// like text before the first marker and after the last row. Tables with
    /// fewer than two columns or without any text are dropped too.
    static func tables(in output: String) -> [RecognizedTable] {
        let output = removingUnfinishedMarker(output)
        let pattern = try! Regex("<(" + names.joined(separator: "|") + ")>")
        let markers = output.matches(of: pattern)
        var tables: [[[String]]] = []
        var rows: [[String]] = []
        var row: [String]?
        var textAfterRow = ""
        for (index, marker) in markers.enumerated() {
            let end = index + 1 < markers.count ? markers[index + 1].range.lowerBound : output.endIndex
            let text = String(output[marker.range.upperBound..<end])
            if output[marker.range] == "<nl>" {
                if let finished = row { rows.append(finished) }
                row = nil
                textAfterRow += text
                continue
            }
            if row == nil {
                if !textAfterRow.allSatisfy(\.isWhitespace) {
                    tables.append(rows)
                    rows = []
                }
                textAfterRow = ""
            }
            row = (row ?? []) + [text]
        }
        if let row { rows.append(row) }
        tables.append(rows)
        return tables.compactMap(table(from:))
    }

    /// Merged cells keep their text in the top-left slot; their other slots
    /// carry no text, which `MarkdownTable` leaves empty.
    private static func table(from rows: [[String]]) -> RecognizedTable? {
        let cells = rows.enumerated().flatMap { row, texts in
            texts.enumerated().map { column, text in
                RecognizedTable.Cell(
                    rows: row...row, columns: column...column,
                    text: HTMLEntities.decode(text.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        let width = rows.map(\.count).max() ?? 0
        // The model also marks plain paragraphs as single-column tables.
        guard width > 1, cells.contains(where: { !$0.text.isEmpty }) else { return nil }
        return RecognizedTable(cells: cells)
    }

    /// Output cut at the length limit may end inside a marker, e.g. `<fc`.
    private static func removingUnfinishedMarker(_ output: String) -> String {
        guard let start = output.lastIndex(of: "<"),
            let match = output[start...].wholeMatch(of: /<([a-z]*)/),
            names.contains(where: { $0.hasPrefix(match.output.1) })
        else { return output }
        return String(output[..<start])
    }
}

// Packages/OCRKit/Sources/OCRKit/MarkdownTable.swift
import Foundation

/// Converts recognized tables into Markdown tables.
public enum MarkdownTable {
    /// Returns `nil` when no table has any text to output.
    /// - Parameter primaryLanguage: The user's primary OCR language, `nil` for automatic.
    public static func format(_ tables: [RecognizedTable], primaryLanguage: String?) -> String? {
        let formatted = tables.compactMap { format($0, primaryLanguage: primaryLanguage) }
        return formatted.isEmpty ? nil : formatted.joined(separator: "\n\n")
    }

    private static func format(_ table: RecognizedTable, primaryLanguage: String?) -> String? {
        let grid = grid(of: table, primaryLanguage: primaryLanguage)
        guard grid.contains(where: { $0.contains { !$0.isEmpty } }) else { return nil }

        let separator = Array(repeating: "---", count: grid[0].count)
        let rows = [grid[0], separator] + grid.dropFirst()
        return rows.map { "| " + $0.joined(separator: " | ") + " |" }.joined(separator: "\n")
    }

    /// Each cell's text goes in the top-left slot of its range. Overlapping
    /// ranges let the earlier cell keep a slot; a later one only fills a slot
    /// that is still empty.
    private static func grid(of table: RecognizedTable, primaryLanguage: String?) -> [[String]] {
        let rowCount = (table.cells.map(\.rows.upperBound).max() ?? -1) + 1
        let columnCount = (table.cells.map(\.columns.upperBound).max() ?? -1) + 1
        var grid = Array(repeating: Array(repeating: "", count: columnCount), count: rowCount)
        for cell in table.cells {
            let (row, column) = (cell.rows.lowerBound, cell.columns.lowerBound)
            guard row >= 0, column >= 0, grid[row][column].isEmpty else { continue }
            grid[row][column] = text(of: cell, primaryLanguage: primaryLanguage)
        }
        return grid
    }

    private static func text(of cell: RecognizedTable.Cell, primaryLanguage: String?) -> String {
        cell.text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { RecognizedTextCleanup.clean(String($0), primaryLanguage: primaryLanguage) }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            // Escaped last, so pipes restored from fullwidth are escaped too.
            .replacingOccurrences(of: "|", with: "\\|")
    }
}

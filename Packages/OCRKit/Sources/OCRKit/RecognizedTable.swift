// Packages/OCRKit/Sources/OCRKit/RecognizedTable.swift
import Foundation

/// A table found in an image, independent of Vision so the Markdown
/// conversion can be tested without it.
public struct RecognizedTable: Equatable, Sendable {
    public struct Cell: Equatable, Sendable {
        /// Zero-based rows the cell spans.
        public let rows: ClosedRange<Int>
        /// Zero-based columns the cell spans.
        public let columns: ClosedRange<Int>
        /// Recognized text; line breaks inside the cell are kept as "\n".
        public let text: String

        public init(rows: ClosedRange<Int>, columns: ClosedRange<Int>, text: String) {
            self.rows = rows
            self.columns = columns
            self.text = text
        }
    }

    public let cells: [Cell]

    public init(cells: [Cell]) {
        self.cells = cells
    }
}

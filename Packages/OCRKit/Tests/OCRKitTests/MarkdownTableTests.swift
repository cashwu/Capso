import Testing
@testable import OCRKit

private typealias Cell = RecognizedTable.Cell

private func cell(_ row: Int, _ column: Int, _ text: String) -> Cell {
    Cell(rows: row...row, columns: column...column, text: text)
}

private func format(_ tables: [RecognizedTable], primaryLanguage: String? = nil) -> String? {
    MarkdownTable.format(tables, primaryLanguage: primaryLanguage)
}

@Test func firstRowBecomesTheHeader_E2() {
    let table = RecognizedTable(cells: [
        cell(0, 0, "名稱"), cell(0, 1, "數量"),
        cell(1, 0, "蘋果"), cell(1, 1, "3"),
    ])
    #expect(format([table]) == """
        | 名稱 | 數量 |
        | --- | --- |
        | 蘋果 | 3 |
        """)
}

@Test func mergedCellsPutTheirTextInTheTopLeftSlot_E3() {
    let table = RecognizedTable(cells: [
        Cell(rows: 0...1, columns: 0...0, text: "項目"),
        Cell(rows: 0...0, columns: 1...2, text: "成本"),
        cell(1, 1, "一月"), cell(1, 2, "二月"),
    ])
    #expect(format([table]) == """
        | 項目 | 成本 |  |
        | --- | --- | --- |
        |  | 一月 | 二月 |
        """)
}

@Test func sizeComesFromTheLargestRangesAndMissingSlotsStayEmpty_R5() {
    let table = RecognizedTable(cells: [cell(0, 0, "a"), cell(2, 1, "b")])
    #expect(format([table]) == """
        | a |  |
        | --- | --- |
        |  |  |
        |  | b |
        """)
}

@Test func aSpanReachingPastEveryOtherCellSetsTheSize_R5() {
    let table = RecognizedTable(cells: [
        cell(0, 0, "a"),
        Cell(rows: 0...1, columns: 1...2, text: "span"),
    ])
    #expect(format([table]) == """
        | a | span |  |
        | --- | --- | --- |
        |  |  |  |
        """)
}

@Test func anEarlierCellWinsItsTopLeftSlotAndALaterOneFillsOnlyEmptySlots_R6() {
    let table = RecognizedTable(cells: [
        Cell(rows: 0...0, columns: 0...1, text: "first"),
        cell(0, 0, "dropped"),
        cell(0, 1, "second"),
    ])
    #expect(format([table]) == """
        | first | second |
        | --- | --- |
        """)
}

@Test func pipesAreEscapedAfterCleanupAndLinesAreJoined_E4() {
    let table = RecognizedTable(cells: [
        cell(0, 0, "a|b"),
        cell(0, 1, "a\u{FF5C}b"),
        cell(0, 2, "第一行\n第二行"),
    ])
    #expect(format([table]) == #"""
        | a\|b | a\|b | 第一行 第二行 |
        | --- | --- | --- |
        """#)
}

@Test func eachLineIsCleanedOnItsOwn_R7() {
    // Cleaned as one line, the CJK on the first line would keep the comma fullwidth.
    let table = RecognizedTable(cells: [cell(0, 0, "中文\na\u{FF0C}")])
    #expect(format([table]) == """
        | 中文 a, |
        | --- |
        """)
}

@Test func cellTextIsTrimmed_R7() {
    let table = RecognizedTable(cells: [cell(0, 0, "  x \n"), cell(0, 1, "y")])
    #expect(format([table]) == """
        | x | y |
        | --- | --- |
        """)
}

@Test func traditionalChinesePrimaryRestoresHalfwidthAndConvertsSimplified_E5() {
    let table = RecognizedTable(cells: [cell(0, 0, "f\u{FF08}x\u{FF09}"), cell(0, 1, "复制")])
    #expect(format([table], primaryLanguage: "zh-Hant") == """
        | f(x) | 複製 |
        | --- | --- |
        """)
}

@Test func otherPrimaryLanguagesKeepSimplifiedText_E5() {
    let table = RecognizedTable(cells: [cell(0, 0, "复制")])
    #expect(format([table], primaryLanguage: nil) == """
        | 复制 |
        | --- |
        """)
}

@Test func noTablesGiveNil_E6() {
    #expect(format([]) == nil)
    #expect(format([RecognizedTable(cells: [])]) == nil)
}

@Test func tablesWithOnlyBlankCellsGiveNil_E6() {
    let blank = RecognizedTable(cells: [cell(0, 0, " "), cell(0, 1, "\n"), cell(1, 0, "")])
    #expect(format([blank]) == nil)
}

@Test func blankTablesAreSkippedAmongOthers_E6() {
    let blank = RecognizedTable(cells: [cell(0, 0, " ")])
    let table = RecognizedTable(cells: [cell(0, 0, "x")])
    #expect(format([blank, table, blank]) == """
        | x |
        | --- |
        """)
}

@Test func tablesAreSeparatedByABlankLineInOrder_E7() {
    let first = RecognizedTable(cells: [cell(0, 0, "A")])
    let second = RecognizedTable(cells: [cell(0, 0, "B")])
    #expect(format([first, second]) == """
        | A |
        | --- |

        | B |
        | --- |
        """)
}

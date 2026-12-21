import CoreGraphics
import CoreText
import Foundation
import Testing
import Vision
@testable import OCRKit

@available(macOS 26, *)
@Test func traditionalChinesePrimaryRequestsItsLanguagesWithoutDetection_E14() {
    let languages = TextRecognizer.recognitionLanguages(primary: "zh-Hant", supported: [])
    let options = TableRecognizer.request(languages: languages).textRecognitionOptions
    #expect(options.recognitionLanguages == [Locale.Language(identifier: "zh-Hant"), Locale.Language(identifier: "en-US")])
    #expect(options.automaticallyDetectLanguage == false)
}

@available(macOS 26, *)
@Test func automaticPrimaryLetsVisionDetectTheLanguage_E14() {
    let languages = TextRecognizer.recognitionLanguages(primary: nil, supported: [])
    let options = TableRecognizer.request(languages: languages).textRecognitionOptions
    #expect(options.automaticallyDetectLanguage == true)
}

// Real Vision: the first document recognition in a new process identity can
// take about a minute while the text model compiles.
@available(macOS 26, *)
@Test func gridTableIsRecognizedWithItsCells() async throws {
    let image = try #require(drawImage(rows: [["Name", "Qty"], ["Apple", "42"]]))
    let tables = try await TableRecognizer.recognize(image: image, languages: ["en-US"])

    let table = try #require(tables.first)
    #expect(tables.count == 1)
    let slots = table.cells.map { [$0.rows.lowerBound, $0.rows.upperBound, $0.columns.lowerBound, $0.columns.upperBound] }
    #expect(Set(slots) == [[0, 0, 0, 0], [0, 0, 1, 1], [1, 1, 0, 0], [1, 1, 1, 1]])
    #expect(MarkdownTable.format(tables, primaryLanguage: nil) == """
        | Name | Qty |
        | --- | --- |
        | Apple | 42 |
        """)
}

@available(macOS 26, *)
@Test func plainTextHasNoTable() async throws {
    let image = try #require(drawImage(rows: [["Just a sentence without any table."]], gridLines: false))
    let tables = try await TableRecognizer.recognize(image: image, languages: ["en-US"])
    #expect(MarkdownTable.format(tables, primaryLanguage: nil) == nil)
}

/// Draws black text on white, one slot per string, with grid lines around
/// every slot when `gridLines` is true.
private func drawImage(rows: [[String]], gridLines: Bool = true) -> CGImage? {
    let columnCount = rows.map(\.count).max() ?? 0
    let slot = CGSize(width: gridLines ? 320 : 1200, height: 120)
    let margin: CGFloat = 40
    let size = CGSize(
        width: slot.width * CGFloat(columnCount) + margin * 2,
        height: slot.height * CGFloat(rows.count) + margin * 2
    )
    guard let context = CGContext(
        data: nil,
        width: Int(size.width),
        height: Int(size.height),
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(origin: .zero, size: size))

    let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    let font = CTFontCreateWithName("Helvetica" as CFString, 44, nil)
    for (rowIndex, row) in rows.enumerated() {
        // Core Graphics counts from the bottom; row 0 is the top row.
        let originY = size.height - margin - slot.height * CGFloat(rowIndex + 1)
        for (columnIndex, text) in row.enumerated() {
            let frame = CGRect(
                x: margin + slot.width * CGFloat(columnIndex),
                y: originY,
                width: slot.width,
                height: slot.height
            )
            if gridLines {
                context.setStrokeColor(black)
                context.setLineWidth(3)
                context.stroke(frame)
            }
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): black,
                ]
            ))
            let bounds = CTLineGetBoundsWithOptions(line, [])
            context.textPosition = CGPoint(x: frame.minX + 24 - bounds.minX, y: frame.midY - bounds.midY)
            CTLineDraw(line, context)
        }
    }
    return context.makeImage()
}

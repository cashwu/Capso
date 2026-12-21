import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import OCRKit

/// Never launches Ollama; the suite only runs when Ollama already answers.
private struct NoLauncher: OllamaLaunching {
    func launch() async throws { throw OllamaOCRError.failed("tests do not launch Ollama") }
}

/// Uses the real Ollama on this Mac with the shipped address, model and options.
/// Skipped, with the reason in the output, when Ollama is not running or the
/// model is missing (always the case on CI). Images are self-made.
///
/// Model output may vary slightly, so only what the examples require is checked.
/// Serialized so the runs do not slow each other past the time limit.
@Suite(
    .serialized,
    .enabled("needs Ollama running on 127.0.0.1:11434 with PaddleOCR-VL 1.5 downloaded") {
        await OllamaOCR(launcher: NoLauncher()).modelState() == .installed
    })
struct OllamaRealTests {
    let ocr = OllamaOCR(launcher: NoLauncher())

    private func image(_ name: String) throws -> CGImage {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Resources"))
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func tables(_ image: CGImage) async throws -> [[[String]]] {
        let result = try await ocr.recognizeTables(in: image, onPhase: { _ in })
        #expect(result.isComplete)
        return result.value.map(grid)
    }

    // MARK: Positive

    /// E1 (P1): mixed Chinese and English text keeps its three lines.
    @Test func textKeepsItsThreeLines_E1() async throws {
        let result = try await ocr.recognizeLines(in: try image("text"), onPhase: { _ in })
        #expect(result.isComplete)
        try #require(result.value.count == 3, "\(result.value)")
        #expect(result.value[0].contains("cargo build --release"))
        #expect(result.value[1].contains("429"))
        #expect(result.value[2].contains("Redis"))
    }

    /// E2's model part (P3): all 25 cells land in their columns.
    @Test func tableCellsLandInTheirColumns_E2() async throws {
        let tables = try await tables(try image("table"))
        try #require(tables.count == 1)
        let rows = tables[0]
        try #require(rows.count == 5 && rows.allSatisfy { $0.count == 5 }, "\(rows)")
        // One hard-to-misread part per cell, so swapped columns still fail.
        let expected = [
            ["", "錯字", "耗時", "記憶體", "換行"],
            ["PaddleOCR", "0", "0.3", "0.8", "Spotting"],
            ["GLM", "2", "0.2", "1.3", "有時"],
            ["Qwen3", "0", "0.5", "2.1", "一行"],
            ["Apple Vision", "3", "0.1", "沒測", "沒測"],
        ]
        for (row, parts) in zip(rows, expected) {
            #expect(row[0].isEmpty == parts[0].isEmpty, "\(row)")
            // Time and memory also hold these digits, so the typo column checks its start.
            #expect(row[1].hasPrefix(parts[1]) && !row[1].contains("秒"), "\(row)")
            for (cell, part) in zip(row, parts) where !part.isEmpty {
                #expect(cell.contains(part), "\(row)")
            }
        }
    }

    /// Monospaced English that Vision misread (`cLippy`, `carso`) comes out exact.
    @Test func monospacedEnglishIsExact() async throws {
        let rows = [
            ["Step", "Command"],
            ["lint", "cargo clippy --all-targets"],
            ["build", "cargo build --release"],
            ["secrets", "gitleaks detect"],
        ]
        let image = renderTable(rows, font: .monospacedSystemFont(ofSize: 26, weight: .regular))
        #expect(try await tables(image) == [rows])
    }

    /// R4 (the merged-cell output design §6 records as verified here): a header
    /// spanning two columns keeps its text in the left slot and leaves the other one empty.
    @Test func spanningHeaderKeepsItsTextInTheLeftSlot_R4() async throws {
        let rows = [["Name", "Score", ""], ["Alice", "90", "85"], ["Bob", "70", "60"]]
        let image = renderTable(
            rows, font: .systemFont(ofSize: 26), spans: [(row: 0, column: 1, count: 2)])
        #expect(try await tables(image) == [rows])
    }

    // MARK: Negative

    /// E11: a model Ollama does not have; `/api/chat` answers 404 (R10).
    @Test func missingModelIsReported_E11() async throws {
        let missing = OllamaOCR(
            launcher: NoLauncher(), baseURL: OllamaOCR.defaultBaseURL,
            modelName: "capso-missing:latest", limits: .init())
        await #expect(throws: OllamaOCRError.modelMissing) {
            try await missing.recognizeTables(in: try image("table"), onPhase: { _ in })
        }
    }

    /// R16: downloading a model that does not exist fails with Ollama's reason
    /// (without downloading the real 1.8 GB model).
    @Test func downloadingAMissingModelFailsWithOllamasReason_R16() async throws {
        let missing = OllamaOCR(
            launcher: NoLauncher(), baseURL: OllamaOCR.defaultBaseURL,
            modelName: "capso-missing:latest", limits: .init())
        do {
            for try await _ in missing.downloadModel() {}
            Issue.record("expected the download to fail")
        } catch OllamaOCRError.failed(let reason) {
            #expect(reason.hasPrefix("Ollama reported an error: "), "\(reason)")
        }
    }

    /// R6 (Glyphnip P5): a blank image in table mode repeats until stopped.
    @Test func blankImageInTableModeIsRepetitive_R6() async throws {
        await #expect(throws: OllamaOCRError.repetitive) {
            try await ocr.recognizeTables(in: try image("blank"), onPhase: { _ in })
        }
    }

    /// E1 (P5): a blank image in text mode gives no text, not repetition.
    @Test func blankImageInTextModeIsEmpty_E1() async throws {
        let result = try await ocr.recognizeLines(in: try image("blank"), onPhase: { _ in })
        #expect(result.value.isEmpty)
        #expect(result.isComplete)
    }
}

/// Draws a bordered table, black on white, at 2× so the model reads it like a screenshot.
private func renderTable(
    _ rows: [[String]], font: NSFont, spans: [(row: Int, column: Int, count: Int)] = []
) -> CGImage {
    let columns = rows.map(\.count).max() ?? 0
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
    let padding: CGFloat = 24
    let widths = (0..<columns).map { column in
        rows.map { $0.indices.contains(column) ? $0[column].size(withAttributes: attributes).width : 0 }
            .max()! + padding * 2
    }
    let rowHeight = font.boundingRectForFont.height + padding
    let size = CGSize(width: widths.reduce(0, +) + 2, height: rowHeight * CGFloat(rows.count) + 2)

    let context = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(.white)
    context.fill(CGRect(origin: .zero, size: size))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    defer { NSGraphicsContext.restoreGraphicsState() }

    context.setStrokeColor(.black)
    context.setLineWidth(2)
    for (row, texts) in rows.enumerated() {
        let top = size.height - 1 - rowHeight * CGFloat(row)
        var column = 0
        var x: CGFloat = 1
        while column < columns {
            let span = spans.first { $0.row == row && $0.column == column }?.count ?? 1
            let width = widths[column..<column + span].reduce(0, +)
            let cell = CGRect(x: x, y: top - rowHeight, width: width, height: rowHeight)
            context.stroke(cell)
            let text = texts.indices.contains(column) ? texts[column] : ""
            NSAttributedString(string: text, attributes: attributes)
                .draw(at: CGPoint(x: cell.minX + padding, y: cell.minY + padding / 2))
            x += width
            column += span
        }
    }
    return context.makeImage()!
}

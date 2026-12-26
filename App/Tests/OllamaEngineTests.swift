import AppKit
import CoreImage.CIFilterBuiltins
import OCRKit
import SharedKit
import XCTest
@testable import Capso

/// Capture Text and Capture Table with PaddleOCR-VL: results, notices and progress.
@MainActor
final class OllamaEngineTests: XCTestCase {
    private var events: [String] = []

    // MARK: - OCRContent.recognize

    /// E1, the app's part: lines are cleaned per line and joined.
    func testLinesAreCleanedAndJoined_E1() async throws {
        let ollama = FakeOllama(lines: ["第一行", "f（x）；", "复制 数据"])
        let traditional = try await OCRContent.recognize(
            image: Self.image(), engine: .paddleOCRVL(ollama), detectURLs: false, primaryLanguage: "zh-Hant",
            onPhase: { _ in }
        )
        XCTAssertEqual(OCRContent.joinedText(traditional.value, separator: "\n"), "第一行\nf(x);\n複製 數據")
        XCTAssertTrue(traditional.isComplete)

        let automatic = try await OCRContent.recognize(
            image: Self.image(), engine: .paddleOCRVL(ollama), detectURLs: false, primaryLanguage: nil,
            preferredLanguages: ["en-US"], onPhase: { _ in }
        )
        XCTAssertEqual(OCRContent.joinedText(automatic.value, separator: " "), "第一行 f(x); 复制 数据")
    }

    /// Text accuracy E16: automatic follows the user's first language, for text and tables.
    func testAutomaticBecomesTraditionalForTraditionalChineseUsers_E16() async throws {
        let ollama = FakeOllama(lines: ["资料夹同步"], tables: [Self.table(["名称", "结果"])])
        for (preferred, text, header) in [
            (["zh-Hant-TW"], "資料夾同步", "| 名稱 | 結果 |"),
            (["en-US", "zh-Hant-TW"], "资料夹同步", "| 名称 | 结果 |"),
        ] {
            let lines = try await OCRContent.recognize(
                image: Self.image(), engine: .paddleOCRVL(ollama), detectURLs: false, primaryLanguage: nil,
                preferredLanguages: preferred, onPhase: { _ in }
            )
            XCTAssertEqual(lines.value.map(\.text), [text])

            guard #available(macOS 26, *) else { continue }
            let table = try await OCRContent.recognizeTable(
                image: Self.image(), engine: .paddleOCRVL(ollama), primaryLanguage: nil,
                preferredLanguages: preferred, onPhase: { _ in }
            )
            XCTAssertEqual(table.value, header + "\n| --- | --- |")
        }
    }

    /// E19: lines have no position, so text where the code is stays.
    func testCodePayloadFollowsTheTextWithoutDroppingIt_E19() async throws {
        let image = try Self.image(code: "https://x.test")
        for (lines, expected) in [
            (["ABC"], "ABC\nhttps://x.test"),
            (["see https://x.test"], "see https://x.test"),
            ([], "https://x.test"),
        ] {
            let outcome = try await OCRContent.recognize(
                image: image, engine: .paddleOCRVL(FakeOllama(lines: lines)), detectURLs: false,
                primaryLanguage: nil, onPhase: { _ in }
            )
            XCTAssertEqual(OCRContent.joinedText(outcome.value, separator: "\n"), expected)
        }
    }

    /// E12: a PaddleOCR-VL failure is reported even when a code was found.
    func testFailureWinsOverACode_E12() async throws {
        let ollama = FakeOllama(error: OllamaOCRError.modelMissing)
        do {
            _ = try await OCRContent.recognize(
                image: Self.image(code: "https://x.test"), engine: .paddleOCRVL(ollama), detectURLs: false,
                primaryLanguage: nil, onPhase: { _ in }
            )
            XCTFail("Expected modelMissing")
        } catch {
            XCTAssertEqual(error as? OllamaOCRError, .modelMissing)
        }
    }

    /// R5, R14: an unfinished result and the phases reach the caller.
    func testUnfinishedResultAndPhasesArePassedOn_R5() async throws {
        let ollama = FakeOllama(lines: ["a"], tables: [Self.table(["a", "b"])], isComplete: false, phases: [.launchingOllama, .recognizing])
        let phases = Phases()
        let text = try await OCRContent.recognize(
            image: Self.image(), engine: .paddleOCRVL(ollama), detectURLs: false, primaryLanguage: nil,
            onPhase: { phases.append($0) }
        )
        XCTAssertFalse(text.isComplete)
        XCTAssertEqual(phases.all, [.launchingOllama, .recognizing])

        guard #available(macOS 26, *) else { return }
        let table = try await OCRContent.recognizeTable(
            image: Self.image(), engine: .paddleOCRVL(ollama), primaryLanguage: nil, onPhase: { _ in }
        )
        XCTAssertFalse(table.isComplete)
        XCTAssertEqual(table.value, "| a | b |\n| --- | --- |")
    }

    // MARK: - OCRContent.recognizeTable

    /// R4: Markdown with the primary language's cleanup; no table is `nil`.
    func testTablesBecomeMarkdown_R4() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Capture Table needs macOS 26") }
        let ollama = FakeOllama(tables: [Self.table(["名称", "结果"]), Self.table(["a", "b"])])
        let markdown = try await OCRContent.recognizeTable(
            image: Self.image(), engine: .paddleOCRVL(ollama), primaryLanguage: "zh-Hant", onPhase: { _ in }
        )
        XCTAssertEqual(markdown.value, "| 名稱 | 結果 |\n| --- | --- |\n\n| a | b |\n| --- | --- |")
        XCTAssertTrue(markdown.isComplete)

        let none = try await OCRContent.recognizeTable(
            image: Self.image(), engine: .paddleOCRVL(FakeOllama(tables: [])), primaryLanguage: nil, onPhase: { _ in }
        )
        XCTAssertNil(none.value)
    }

    // MARK: - OCRCoordinator

    /// R1
    func testEngineFollowsTheSetting_R1() {
        let ollama = FakeOllama()
        guard case .paddleOCRVL = OCRCoordinator.engine(for: .paddleOCRVL, ollama: ollama) else {
            return XCTFail("Expected PaddleOCR-VL")
        }
        guard case .vision = OCRCoordinator.engine(for: .vision, ollama: ollama) else {
            return XCTFail("Expected Vision")
        }
    }

    /// E10, E11, E14, E15 and R11.
    func testNoticesForFailures() {
        let cases: [(any Error, String, Bool)] = [
            (OllamaOCRError.notInstalled, "Ollama isn't installed", true),
            (OllamaOCRError.modelMissing, "The PaddleOCR-VL model isn't downloaded", true),
            (OllamaOCRError.notResponding, "Ollama isn't responding", false),
            (OllamaOCRError.timedOut, "Recognition timed out", false),
            (OllamaOCRError.repetitive, "The output kept repeating. Try a smaller area.", false),
            (OllamaOCRError.failed("Lost connection"), "OCR: Lost connection", false),
            (CocoaError(.featureUnsupported), "OCR: \(CocoaError(.featureUnsupported).localizedDescription)", false),
        ]
        for (error, message, opensSettings) in cases {
            XCTAssertEqual(
                OCRCoordinator.notice(for: error),
                OCRCoordinator.OCRNotice(message: message, style: .failure, opensSettings: opensSettings),
                "\(error)"
            )
        }
    }

    /// R5: an unfinished result is copied with a warning instead of the usual message.
    func testUnfinishedResultIsCopiedWithAWarning_R5() {
        XCTAssertEqual(
            OCRCoordinator.copiedNotice("Copied table", isComplete: true),
            OCRCoordinator.OCRNotice(message: "Copied table", style: .success, opensSettings: false)
        )
        XCTAssertEqual(
            OCRCoordinator.copiedNotice("Copied table", isComplete: false),
            OCRCoordinator.OCRNotice(
                message: "Copied, but the result may be incomplete", style: .warning, opensSettings: false
            )
        )
    }

    /// E13
    func testSettingsStayClosedWhileTheAreaSelectionIsOpen_E13() {
        let missing = OCRCoordinator.notice(for: OllamaOCRError.modelMissing)
        XCTAssertTrue(OCRCoordinator.opensSettings(missing, overlayOpen: false))
        XCTAssertFalse(OCRCoordinator.opensSettings(missing, overlayOpen: true))
        let timedOut = OCRCoordinator.notice(for: OllamaOCRError.timedOut)
        XCTAssertFalse(OCRCoordinator.opensSettings(timedOut, overlayOpen: false))
    }

    // MARK: - OCRRequestRunner

    /// R14: starting Ollama shows at once, then recognizing replaces it.
    func testStartingOllamaIsShownAtOnce_R14() async throws {
        let runner = makeRunner(delay: .seconds(5))
        let (launch, recognition) = (Gate(), Gate())
        var report: (@Sendable (OllamaPhase) -> Void)?
        runner.run(on: nil, capture: { try Self.image() }, recognize: { _, phase in
            report = phase
            phase(.launchingOllama)
            await launch.value()
            phase(.recognizing)
            await recognition.value()
            return "a"
        }, completion: record("A"))
        try await wait { self.events == ["show launchingOllama"] }
        launch.finish()
        try await wait { self.events == ["show launchingOllama", "show recognizing"] }

        recognition.finish()
        try await wait { self.events.count >= 4 }
        try await Task.sleep(for: .milliseconds(100))
        report?(.launchingOllama)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(events, ["show launchingOllama", "show recognizing", "hide", "A: a"])
    }

    /// R14: recognizing alone still waits for the delay.
    func testRecognizingAloneWaitsForTheDelay_R14() async throws {
        let runner = makeRunner(delay: .milliseconds(300))
        let recognition = Gate()
        runner.run(on: nil, capture: { try Self.image() }, recognize: { _, phase in
            phase(.recognizing)
            await recognition.value()
            return "a"
        }, completion: record("A"))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(events, [])
        try await wait { self.events == ["show recognizing"] }
        recognition.finish()
        try await wait { self.events.count >= 3 }
        XCTAssertEqual(events, ["show recognizing", "hide", "A: a"])
    }

    /// E16: a new capture cancels the waiting one, whose late reports change nothing.
    func testNewCaptureCancelsTheWaitingOne_E16() async throws {
        let runner = makeRunner(delay: .seconds(5))
        let older = Gate()
        var olderCancelled = false
        runner.run(on: nil, capture: { try Self.image() }, recognize: { _, phase in
            do {
                try await Task.sleep(for: .seconds(10))
            } catch {
                olderCancelled = error is CancellationError
                await older.value()
                phase(.launchingOllama)
                throw error
            }
            return "a"
        }, completion: record("A"))
        try await Task.sleep(for: .milliseconds(50))

        let newer = Gate()
        runner.run(on: nil, capture: { try Self.image() }, recognize: { _, _ in
            await newer.value()
            return "b"
        }, completion: record("B"))
        try await wait { olderCancelled }
        older.finish()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(events, [], "the older report must not show progress")

        newer.finish()
        try await wait { !self.events.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(events, ["B: b"])
    }

    // MARK: - Real Ollama

    /// E3, the app's part: a simplified header becomes traditional. Also shows the
    /// app can reach 127.0.0.1.
    func testRealOllamaTableUsesThePrimaryLanguage() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Capture Table needs macOS 26") }
        let ollama = try await Self.realOllama()
        let image = try Self.tableImage([["名称", "结果"], ["clippy", "通过"], ["cargo", "失败"]])
        let markdown = try await OCRContent.recognizeTable(
            image: image, engine: .paddleOCRVL(ollama), primaryLanguage: "zh-Hant", onPhase: { _ in }
        ).value
        let header = try XCTUnwrap(markdown?.components(separatedBy: "\n").first)
        XCTAssertEqual(header, "| 名稱 | 結果 |")
        XCTAssertTrue(markdown?.contains("clippy") == true, markdown ?? "nil")
    }

    /// R4: a one-column list is not a table.
    func testRealOllamaOneColumnListIsNoTable() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Capture Table needs macOS 26") }
        let ollama = try await Self.realOllama()
        let image = try Self.tableImage([["apple"], ["banana"], ["cherry"]])
        let markdown = try await OCRContent.recognizeTable(
            image: image, engine: .paddleOCRVL(ollama), primaryLanguage: nil, onPhase: { _ in }
        ).value
        XCTAssertNil(markdown)
    }

    /// E10, the launcher's part.
    func testLauncherReportsAMissingApp_E10() async {
        do {
            try await OllamaAppLauncher(bundleIdentifier: "com.example.capso-tests.missing").launch()
            XCTFail("Expected notInstalled")
        } catch {
            XCTAssertEqual(error as? OllamaOCRError, .notInstalled)
        }
    }

    // MARK: - Helpers

    /// A recognizer that never touches Ollama.
    struct FakeOllama: OllamaRecognizing {
        var lines: [String] = []
        var tables: [RecognizedTable] = []
        var isComplete = true
        var phases: [OllamaPhase] = []
        var error: (any Error & Sendable)?

        init(
            lines: [String] = [], tables: [RecognizedTable] = [], isComplete: Bool = true,
            phases: [OllamaPhase] = [], error: (any Error & Sendable)? = nil
        ) {
            self.lines = lines
            self.tables = tables
            self.isComplete = isComplete
            self.phases = phases
            self.error = error
        }

        func recognizeLines(
            in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void
        ) async throws -> OllamaResult<[String]> {
            phases.forEach(onPhase)
            if let error { throw error }
            return OllamaResult(value: lines, isComplete: isComplete)
        }

        func recognizeTables(
            in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void
        ) async throws -> OllamaResult<[RecognizedTable]> {
            phases.forEach(onPhase)
            if let error { throw error }
            return OllamaResult(value: tables, isComplete: isComplete)
        }
    }

    final class Phases: @unchecked Sendable {
        private let lock = NSLock()
        private var phases: [OllamaPhase] = []
        var all: [OllamaPhase] { lock.withLock { phases } }
        func append(_ phase: OllamaPhase) { lock.withLock { phases.append(phase) } }
    }

    @MainActor
    private final class Gate {
        private var isFinished = false
        private var waiting: CheckedContinuation<Void, Never>?

        func value() async {
            if isFinished { return }
            await withCheckedContinuation { waiting = $0 }
        }

        func finish() {
            isFinished = true
            waiting?.resume()
            waiting = nil
        }
    }

    /// The real Ollama with the model, or a skip. Never launches Ollama.
    private static func realOllama() async throws -> OllamaOCR {
        let ollama = OllamaOCR(launcher: OllamaAppLauncher(bundleIdentifier: "com.example.capso-tests.missing"))
        let state = await ollama.modelState()
        try XCTSkipUnless(
            state == .installed,
            "needs Ollama running at 127.0.0.1:11434 with \(OllamaOCR.displayName) (state: \(state))"
        )
        return ollama
    }

    private static func table(_ row: [String]) -> RecognizedTable {
        RecognizedTable(cells: row.enumerated().map { RecognizedTable.Cell(rows: 0...0, columns: $0.offset...$0.offset, text: $0.element) })
    }

    private func makeRunner(delay: Duration) -> OCRRequestRunner {
        OCRRequestRunner(
            progressDelay: delay,
            showProgress: { _, phase in self.events.append("show \(phase)") },
            hideProgress: { self.events.append("hide") }
        )
    }

    private func record(_ name: String) -> (Result<String, any Error>) -> Void {
        { result in
            switch result {
            case .success(let value): self.events.append("\(name): \(value)")
            case .failure: self.events.append("\(name): failed")
            }
        }
    }

    /// White canvas with an optional QR code in the top-left corner.
    private static func image(code: String? = nil) throws -> CGImage {
        let context = try canvas(width: 600, height: 400)
        if let code {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(code.utf8)
            let output = try XCTUnwrap(filter.outputImage)
            let qr = try XCTUnwrap(CIContext().createCGImage(output, from: output.extent))
            context.interpolationQuality = .none
            context.draw(qr, in: CGRect(x: 20, y: 160, width: 220, height: 220))
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// A ruled table, one string per cell.
    private static func tableImage(_ rows: [[String]]) throws -> CGImage {
        let (cellWidth, cellHeight) = (260.0, 70.0)
        let columns = rows.map(\.count).max() ?? 0
        let (width, height) = (Double(columns) * cellWidth + 80, Double(rows.count) * cellHeight + 80)
        let context = try canvas(width: Int(width), height: Int(height))
        context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.setLineWidth(2)
        for row in 0...rows.count {
            let y = height - 40 - Double(row) * cellHeight
            context.strokeLineSegments(between: [CGPoint(x: 40, y: y), CGPoint(x: width - 40, y: y)])
        }
        for column in 0...columns {
            let x = 40 + Double(column) * cellWidth
            context.strokeLineSegments(between: [CGPoint(x: x, y: 40), CGPoint(x: x, y: height - 40)])
        }
        for (row, cells) in rows.enumerated() {
            for (column, text) in cells.enumerated() {
                let line = CTLineCreateWithAttributedString(NSAttributedString(
                    string: text, attributes: [.font: NSFont.systemFont(ofSize: 32)]
                ))
                context.textPosition = CGPoint(
                    x: 40 + Double(column) * cellWidth + 20,
                    y: height - 40 - Double(row + 1) * cellHeight + 22
                )
                CTLineDraw(line, context)
            }
        }
        return try XCTUnwrap(context.makeImage())
    }

    private static func canvas(width: Int, height: Int) throws -> CGContext {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    private func wait(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", file: file, line: line)
    }
}

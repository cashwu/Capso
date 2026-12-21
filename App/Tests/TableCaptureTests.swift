import AppKit
import OCRKit
import XCTest
@testable import Capso

/// Capture Table in the app: clipboard results and sharing the runner with Capture Text.
@MainActor
final class TableCaptureTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private var events: [String] = []
    private let earlierImage = NSPasteboard.PasteboardType("com.example.TableCaptureTests.image")

    override func setUp() async throws {
        pasteboard = NSPasteboard(name: NSPasteboard.Name("TableCaptureTests.\(UUID().uuidString)"))
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)
        pasteboard.setData(Data([1]), forType: earlierImage)
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
    }

    // MARK: - deliverTable

    /// R10
    func testTableReplacesTheClipboard() {
        let markdown = "| 名稱 | 數量 |\n| --- | --- |\n| 蘋果 | 3 |"
        XCTAssertEqual(OCRCoordinator.deliverTable(markdown, to: pasteboard), .copied)
        XCTAssertEqual(pasteboard.string(forType: .string), markdown)
        XCTAssertNil(pasteboard.data(forType: earlierImage), "replaces, not adds to, the clipboard")
    }

    /// E6, R9
    func testNoTableLeavesTheClipboardAlone() {
        XCTAssertEqual(OCRCoordinator.deliverTable(nil, to: pasteboard), .noTable)
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
        XCTAssertEqual(pasteboard.data(forType: earlierImage), Data([1]))
    }

    // MARK: - Shared runner

    /// E8
    func testCaptureTextReplacesAWaitingTableCapture() async throws {
        let runner = makeRunner()
        let table = Gate<String?>()
        runner.run(on: nil, capture: { try Self.image() }, recognize: { _, _ in
            try await table.value()
        }, completion: { (result: Result<String?, any Error>) in
            self.events.append("table: \((try? result.get()).flatMap { $0 } ?? "failed")")
        })
        try await wait { self.events == ["show"] }

        runner.run(on: nil, capture: { try Self.image() }, recognize: { _, _ in
            [TextRegion(text: "text", boundingBox: .zero, confidence: 1)]
        }, completion: { (result: Result<[TextRegion], any Error>) in
            self.events.append("text: \((try? result.get())?.map(\.text).joined() ?? "failed")")
        })
        try await wait { self.events.count >= 3 }
        table.finish(.success("| a |\n| --- |"))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(events, ["show", "hide", "text: text"])
    }

    /// E9, the runner's part: a failed recognition reaches the completion as an error.
    /// The `OCR: <reason>` toast and leaving the clipboard alone are checked by review.
    func testFailedTableRecognitionIsReported() async throws {
        let runner = makeRunner()
        var received: Result<String?, any Error>?
        runner.run(on: nil, capture: { try Self.image() }, recognize: { _, _ -> String? in
            throw CocoaError(.featureUnsupported)
        }, completion: { received = $0 })
        try await wait { received != nil }
        XCTAssertThrowsError(try received?.get()) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .featureUnsupported)
        }
    }

    // MARK: - Recognition languages

    /// R3: the same languages as Capture Text.
    func testRecognitionLanguagesFollowThePrimaryLanguage() {
        XCTAssertNil(OCRContent.recognitionLanguages(primary: nil))
        XCTAssertEqual(OCRContent.recognitionLanguages(primary: "zh-Hant"), ["zh-Hant", "en-US"])
        XCTAssertEqual(OCRContent.recognitionLanguages(primary: "en-US"), ["en-US"])
    }

    // MARK: - Helpers

    @MainActor
    private final class Gate<Value: Sendable> {
        private var result: Result<Value, any Error>?
        private var waiting: CheckedContinuation<Value, any Error>?

        func value() async throws -> Value {
            if let result { return try result.get() }
            return try await withCheckedThrowingContinuation { waiting = $0 }
        }

        func finish(_ result: Result<Value, any Error>) {
            self.result = result
            waiting?.resume(with: result)
            waiting = nil
        }
    }

    private func makeRunner() -> OCRRequestRunner {
        OCRRequestRunner(
            progressDelay: .milliseconds(20),
            showProgress: { _, _ in self.events.append("show") },
            hideProgress: { self.events.append("hide") }
        )
    }

    private static func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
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

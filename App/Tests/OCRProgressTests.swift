import OCRKit
import SharedKit
import XCTest
@testable import Capso

/// Progress message and latest-capture-only rules of Capture Text (R3–R5).
@MainActor
final class OCRProgressTests: XCTestCase {
    private var events: [String] = []
    private var shownOn: [NSScreen?] = []
    private var settingsSuite: String?

    override func tearDown() async throws {
        if let settingsSuite { UserDefaults.standard.removePersistentDomain(forName: settingsSuite) }
    }

    // MARK: - OCRRequestRunner

    /// E4
    func testFastCaptureReportsOnceWithoutProgress() async throws {
        let runner = makeRunner(delay: .milliseconds(200))
        start("A", on: runner) { [Self.region("a")] }
        try await wait { !self.events.isEmpty }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(events, ["A: a"])
    }

    /// E5, with the app's own delay
    func testSlowCaptureShowsProgressAfterHalfASecondUntilItSucceeds() async throws {
        let screen = try XCTUnwrap(NSScreen.screens.last)
        let recognition = Gate()
        let runner = OCRRequestRunner(
            showProgress: { screen, _ in self.shownOn.append(screen); self.events.append("show") },
            hideProgress: { self.events.append("hide") }
        )
        let clock = ContinuousClock()
        let began = clock.now
        start("A", on: runner, screen: screen) { try await recognition.value() }
        try await wait { !self.events.isEmpty }
        let delay = clock.now - began
        XCTAssertGreaterThanOrEqual(delay, .milliseconds(500))
        XCTAssertLessThan(delay, .seconds(1))
        XCTAssertEqual(shownOn, [screen])

        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(events, ["show"], "stays, and is shown only once")
        recognition.finish(.success([Self.region("a")]))
        try await wait { self.events.count >= 3 }
        XCTAssertEqual(events, ["show", "hide", "A: a"])
    }

    /// E6
    func testSlowCaptureHidesProgressBeforeReportingTheError() async throws {
        let recognition = Gate()
        start("A", on: makeRunner(delay: .milliseconds(20))) { try await recognition.value() }
        try await wait { self.events == ["show"] }
        recognition.finish(.failure(CocoaError(.featureUnsupported)))
        try await wait { self.events.count >= 3 }
        XCTAssertEqual(events, ["show", "hide", "A: failed"])
    }

    /// E7: the older capture finishes after, or fails before, the newer one.
    func testNewerCaptureReplacesTheOlderOne() async throws {
        for olderFailsFirst in [false, true] {
            events = []
            let (older, newer) = (Gate(), Gate())
            let runner = makeRunner(delay: .milliseconds(20))
            start("A", on: runner) { try await older.value() }
            try await wait { self.events == ["show"] }

            start("B", on: runner) { try await newer.value() }
            XCTAssertEqual(events, ["show", "hide"], "hidden as soon as B starts")
            try await wait { self.events == ["show", "hide", "show"] }

            if olderFailsFirst {
                older.finish(.failure(CocoaError(.featureUnsupported)))
                try await Task.sleep(for: .milliseconds(100))
                XCTAssertEqual(events, ["show", "hide", "show"], "A must not hide B's progress")
            }
            newer.finish(.success([Self.region("b")]))
            try await wait { self.events.count >= 5 }
            if !olderFailsFirst { older.finish(.success([Self.region("a")])) }
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(events, ["show", "hide", "show", "hide", "B: b"])
        }
    }

    func testCaptureReplacedBeforeItsDelayNeverShowsProgress() async throws {
        let older = Gate()
        let runner = makeRunner(delay: .milliseconds(100))
        start("A", on: runner) { try await older.value() }
        await Task.yield()
        start("B", on: runner) { [Self.region("b")] }
        try await wait { !self.events.isEmpty }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(events, ["B: b"])
        older.finish(.success([]))
    }

    /// R4: the older screenshot arrives after the newer capture has finished.
    func testCaptureReplacedDuringItsScreenshotIsDropped() async throws {
        let screenshot = Gate()
        let runner = makeRunner(delay: .milliseconds(20))
        let image = try Self.image(text: nil)
        var recognizedOlder = false
        runner.run(on: nil, capture: {
            _ = try await screenshot.value()
            return image
        }, recognize: { _, _ in
            recognizedOlder = true
            try await Task.sleep(for: .milliseconds(100))
            return []
        }, completion: record("A"))
        try await Task.sleep(for: .milliseconds(20))
        start("B", on: runner) { [Self.region("b")] }
        try await wait { !self.events.isEmpty }

        screenshot.finish(.success([]))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(events, ["B: b"])
        XCTAssertFalse(recognizedOlder)
    }

    /// R3: progress must not appear while the screen is still being captured,
    /// but that time counts, so a slow screenshot is followed by it at once.
    func testProgressWaitsForTheScreenshot() async throws {
        let screenshot = Gate()
        let recognition = Gate()
        let runner = makeRunner(delay: .milliseconds(500))
        let image = try Self.image(text: nil)
        runner.run(on: nil, capture: {
            _ = try await screenshot.value()
            return image
        }, recognize: { _, _ in try await recognition.value() }, completion: record("A"))

        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(events, [])
        screenshot.finish(.success([]))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(events, ["show"])
        recognition.finish(.success([]))
        try await wait { self.events.count >= 3 }
        XCTAssertEqual(events, ["show", "hide", "A: "])
    }

    func testFailedScreenshotIsReported() async throws {
        let runner = makeRunner(delay: .milliseconds(20))
        runner.run(on: nil, capture: { throw CocoaError(.featureUnsupported) }, recognize: { _, _ in
            XCTFail("Nothing to recognize")
            return []
        }, completion: record("A"))
        try await wait { !self.events.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(events, ["A: failed"])
    }

    // MARK: - ToastWindow

    /// E11
    func testProgressToastStaysWhileOtherToastsDismissThemselves() async throws {
        let progress = ToastWindow.showProgress(message: "Working", screen: nil)
        let other = ToastWindow(message: "Done")
        defer { progress.orderOut(nil); other.orderOut(nil) }
        other.show()
        XCTAssertTrue(progress.isVisible)
        XCTAssertTrue(other.isVisible)

        try await Task.sleep(for: .milliseconds(2500))
        XCTAssertTrue(progress.isVisible)
        XCTAssertEqual(progress.alphaValue, 1)
        XCTAssertFalse(other.isVisible)

        XCTAssertEqual(progress.sharingType, .none)
        XCTAssertTrue(progress.ignoresMouseEvents)
        XCTAssertEqual(progress.animationBehavior, .none)
        for toast in [progress, other] {
            XCTAssertTrue(toast.collectionBehavior.contains(.fullScreenAuxiliary), toast.message)
        }
    }

    // MARK: - OCRCoordinator

    /// E12: real Vision. The first run for an app identity can take over a minute.
    /// Visual OCR uses Vision whatever the engine setting is (PaddleOCR-VL E18).
    func testVisualOCRShowsResultsOrSaysThereIsNoText() async throws {
        let suite = temporaryDefaultsSuite("OCRProgressTests")
        settingsSuite = suite
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        settings.ocrOnboardingShown = true
        XCTAssertEqual(settings.ocrEngine, .paddleOCRVL)
        let coordinator = OCRCoordinator(
            settings: settings,
            ollama: UnusedOllama(),
            ocrPrewarmer: OCRPrewarmer(
                settings: settings, helper: { true }, otherScriptsHelper: {}, prewarm: { true }
            )
        )
        func results() -> [NSWindow] { NSApp.windows.filter { $0 is OCROverlayWindow && $0.isVisible } }
        func messages() -> [String] {
            NSApp.windows.compactMap { $0 as? ToastWindow }.filter(\.isVisible).map(\.message)
        }
        XCTAssertEqual(results(), [])

        coordinator.startVisualOCR(image: try Self.image(text: "Capture text"))
        try await wait(seconds: 180) { !results().isEmpty || messages().contains { $0 != "Recognizing text…" } }
        XCTAssertEqual(results().count, 1)
        XCTAssertEqual(messages(), [])
        results().forEach { $0.close() }

        coordinator.startVisualOCR(image: try Self.image(text: nil))
        try await wait(seconds: 180) { !results().isEmpty || messages().contains { $0 != "Recognizing text…" } }
        XCTAssertEqual(messages(), ["No text detected"])
        XCTAssertEqual(results(), [])
        try await wait { messages().isEmpty }
    }

    // MARK: - Helpers

    /// Fails the test if Visual OCR asks PaddleOCR-VL.
    private struct UnusedOllama: OllamaRecognizing {
        func recognizeLines(
            in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void
        ) async throws -> OllamaResult<[String]> {
            XCTFail("Visual OCR must not use PaddleOCR-VL")
            throw OllamaOCRError.notResponding
        }

        func recognizeTables(
            in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void
        ) async throws -> OllamaResult<[RecognizedTable]> {
            XCTFail("Visual OCR must not use PaddleOCR-VL")
            throw OllamaOCRError.notResponding
        }
    }

    /// Holds one step until the test finishes it.
    @MainActor
    private final class Gate {
        private var result: Result<[TextRegion], any Error>?
        private var waiting: CheckedContinuation<[TextRegion], any Error>?

        func value() async throws -> [TextRegion] {
            if let result { return try result.get() }
            return try await withCheckedThrowingContinuation { waiting = $0 }
        }

        func finish(_ result: Result<[TextRegion], any Error>) {
            self.result = result
            waiting?.resume(with: result)
            waiting = nil
        }
    }

    private func makeRunner(delay: Duration) -> OCRRequestRunner {
        OCRRequestRunner(
            progressDelay: delay,
            showProgress: { _, _ in self.events.append("show") },
            hideProgress: { self.events.append("hide") }
        )
    }

    private func start(
        _ name: String,
        on runner: OCRRequestRunner,
        screen: NSScreen? = nil,
        recognize: @escaping @MainActor () async throws -> [TextRegion]
    ) {
        runner.run(
            on: screen,
            capture: { try Self.image(text: nil) },
            recognize: { _, _ in try await recognize() },
            completion: record(name)
        )
    }

    private func record(_ name: String) -> (Result<[TextRegion], any Error>) -> Void {
        { result in
            switch result {
            case .success(let regions): self.events.append("\(name): \(regions.map(\.text).joined())")
            case .failure: self.events.append("\(name): failed")
            }
        }
    }

    private static func region(_ text: String) -> TextRegion {
        TextRegion(text: text, boundingBox: .zero, confidence: 1)
    }

    private static func image(text: String?) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 600, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 120))
        if let text {
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text, attributes: [.font: NSFont.systemFont(ofSize: 48)]
            ))
            context.textPosition = CGPoint(x: 40, y: 40)
            CTLineDraw(line, context)
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func wait(
        seconds: Double = 3, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out", file: file, line: line)
    }
}

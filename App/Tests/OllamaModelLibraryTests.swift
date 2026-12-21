import OCRKit
import Synchronization
import XCTest
@testable import Capso

/// The model section of the text recognition settings (R15–R17, E20).
@MainActor
final class OllamaModelLibraryTests: XCTestCase {
    /// R15: opening the page only asks; it never starts Ollama or downloads.
    func testRefreshShowsTheStateWithoutStartingOllama_E20() async {
        let provider = FakeProvider(.missing)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        XCTAssertNil(library.status, "loading until the first answer")
        await library.refresh()
        XCTAssertEqual(library.status, .missing)

        provider.set(.unknown)
        await library.refresh()
        XCTAssertEqual(library.status, .unknown)
        XCTAssertEqual(provider.startCount, 0)
        XCTAssertEqual(provider.downloadCount, 0)
    }

    /// R15: checked again once Ollama is ready.
    func testStartingOllamaRefreshesTheState_E20() async {
        let provider = FakeProvider(.unknown)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        await library.refresh()
        await library.startOllama()
        XCTAssertEqual(library.status, .installed)
        XCTAssertNil(library.startFailure)
        XCTAssertFalse(library.isStartingOllama)
        XCTAssertEqual(provider.startCount, 1)
    }

    /// R15: the reason shows by the button, and goes once Ollama answers.
    func testStartFailureShowsItsReason_E20() async {
        for (error, reason) in [
            (OllamaOCRError.notInstalled, "Ollama isn't installed"),
            (OllamaOCRError.notResponding, "Ollama isn't responding"),
            (OllamaOCRError.failed("Ollama reported an error: permission denied"), "Ollama reported an error: permission denied"),
        ] {
            let provider = FakeProvider(.unknown)
            provider.failStart(with: error)
            let library = OllamaModelLibrary(provider: provider, isOffline: false)
            await library.refresh()
            await library.startOllama()
            XCTAssertEqual(library.startFailure, reason)
            XCTAssertEqual(library.status, .unknown)
            XCTAssertFalse(library.isStartingOllama)

            provider.set(.installed)
            await library.refresh()
            XCTAssertNil(library.startFailure)
        }
    }

    /// R16
    func testDownloadShowsProgressThenInstalled_E20() async throws {
        let provider = FakeProvider(.missing)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        await library.refresh()
        library.download()
        XCTAssertEqual(library.status, .downloading(0))
        try await eventually { provider.downloadCount == 1 }
        provider.report(0.3)
        try await eventually { library.status == .downloading(0.3) }

        // A refresh while downloading keeps the progress; pressing again does not start another.
        await library.refresh()
        library.download()
        XCTAssertEqual(library.status, .downloading(0.3))

        provider.succeed()
        try await eventually { library.status == .installed }
        XCTAssertEqual(provider.downloadCount, 1)
        XCTAssertNil(library.downloadFailure)
    }

    /// R16
    func testDownloadFailureShowsItsReasonAndCanBeRetried() async throws {
        let provider = FakeProvider(.missing)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        library.download()
        try await eventually { provider.downloadCount == 1 }
        provider.fail(OllamaOCRError.failed("Ollama reported an error: max retries exceeded"))
        try await eventually { library.status == .missing }
        XCTAssertEqual(library.downloadFailure, "Ollama reported an error: max retries exceeded")

        library.download()
        XCTAssertNil(library.downloadFailure)
        try await eventually { provider.downloadCount == 2 }
        provider.succeed()
        try await eventually { library.status == .installed }
    }

    /// R16: once the model is installed some other way (e.g. `ollama pull`),
    /// the earlier failure no longer shows beside "Installed".
    func testInstalledElsewhereClearsTheDownloadFailure() async throws {
        let provider = FakeProvider(.missing)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        library.download()
        try await eventually { provider.downloadCount == 1 }
        provider.fail(OllamaOCRError.notResponding)
        try await eventually { library.downloadFailure != nil }

        provider.set(.installed)
        await library.refresh()
        // The refresh after the failure may run instead, so wait for the state.
        try await eventually { library.status == .installed }
        XCTAssertNil(library.downloadFailure)
    }

    /// E20: cancelling stops the download, is not a failure, and the next download continues.
    func testCancelStopsTheDownloadAndAllowsAnother_E20() async throws {
        let provider = FakeProvider(.missing)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        library.download()
        try await eventually { provider.downloadCount == 1 }
        provider.holdQueries()
        library.cancelDownload()
        try await eventually { provider.heldCount == 1 }
        XCTAssertEqual(library.status, .missing)
        XCTAssertTrue(provider.stopped)
        // The refresh after cancelling must finish even though the download task was cancelled.
        provider.releaseQueries(1)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(library.status, .missing)
        XCTAssertNil(library.downloadFailure)

        library.download()
        XCTAssertEqual(library.status, .downloading(0))
        try await eventually { provider.downloadCount == 2 }
    }

    /// R15: no query while downloading, e.g. when the page opens again.
    func testNoQueryWhileDownloading() async throws {
        let provider = FakeProvider(.missing)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        library.download()
        try await eventually { provider.downloadCount == 1 }
        provider.holdQueries()
        let pageQuery = Task { await library.refresh() }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(provider.heldCount, 0)
        provider.releaseQueries(provider.heldCount)
        await pageQuery.value
        XCTAssertEqual(library.status, .downloading(0))
    }

    /// R15: leaving the page mid-query is not Ollama failing to answer, so the
    /// next visit must not show "Can't Check".
    func testCancelledQueryKeepsTheKnownState() async throws {
        let provider = FakeProvider(.missing)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        await library.refresh()
        provider.holdQueries()
        let pageQuery = Task { await library.refresh() }
        try await eventually { provider.heldCount == 1 }
        pageQuery.cancel()
        provider.releaseQueries(1)
        await pageQuery.value
        XCTAssertEqual(library.status, .missing)
    }

    /// R15: a later query that was cancelled must not throw away an earlier
    /// answer, e.g. after Start Ollama while the user flips tabs.
    func testCancelledLaterQueryKeepsTheEarlierAnswer() async throws {
        let provider = FakeProvider(.unknown)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        await library.refresh()
        provider.set(.installed)
        provider.holdQueries()
        let afterStart = Task { await library.refresh() }
        try await eventually { provider.heldCount == 1 }
        let pageQuery = Task { await library.refresh() }
        try await eventually { provider.heldCount == 2 }
        pageQuery.cancel()
        provider.releaseQueries(2)
        await afterStart.value
        await pageQuery.value
        XCTAssertEqual(library.status, .installed)
    }

    /// R15: a query sent before the download finished must not undo it.
    func testOlderQueryDoesNotOverwriteTheDownloadResult() async throws {
        let provider = FakeProvider(.missing)
        let library = OllamaModelLibrary(provider: provider, isOffline: false)
        provider.holdQueries()
        let oldQuery = Task { await library.refresh() }
        try await eventually { provider.heldCount == 1 }

        library.download()
        try await eventually { provider.downloadCount == 1 }
        provider.succeed()
        // The refresh after finishing is held too, so the download has been handled.
        try await eventually { provider.heldCount == 2 }
        provider.releaseQueries(1)
        await oldQuery.value
        XCTAssertEqual(library.status, .installed)
        provider.releaseQueries(1)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(library.status, .installed)
    }

    /// R17: no download in Offline Mode; checking the state still works.
    func testOfflineModeDoesNotDownload_E20() async throws {
        let provider = FakeProvider(.missing)
        let library = OllamaModelLibrary(provider: provider, isOffline: true)
        XCTAssertTrue(library.isOffline)
        await library.refresh()
        XCTAssertEqual(library.status, .missing)
        library.download()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(library.status, .missing)
        XCTAssertEqual(provider.downloadCount, 0)
    }

    /// R15 against the real Ollama: a downloaded model reads as installed.
    func testRealOllamaShowsTheModelAsInstalled() async throws {
        let ollama = OllamaOCR(launcher: OllamaAppLauncher(bundleIdentifier: "com.example.capso-tests.missing"))
        let state = await ollama.modelState()
        try XCTSkipUnless(
            state == .installed,
            "needs Ollama running at 127.0.0.1:11434 with \(OllamaOCR.displayName) (state: \(state))"
        )
        let library = OllamaModelLibrary(provider: ollama, isOffline: false)
        await library.refresh()
        XCTAssertEqual(library.status, .installed)
    }

    // MARK: - Helpers

    /// Each operation finishes when, and how, the test says.
    private final class FakeProvider: OllamaModelProviding {
        private struct State {
            var model: OllamaModelState
            var heldQueries: [CheckedContinuation<Void, Never>]?
            var startError: (any Error & Sendable)?
            var startCount = 0
            var download: AsyncThrowingStream<Double, any Error>.Continuation?
            var downloadCount = 0
            var stopped = false
        }
        private let state: Mutex<State>

        init(_ model: OllamaModelState) {
            state = Mutex(State(model: model))
        }

        var startCount: Int { state.withLock { $0.startCount } }
        var downloadCount: Int { state.withLock { $0.downloadCount } }
        var stopped: Bool { state.withLock { $0.stopped } }
        var heldCount: Int { state.withLock { $0.heldQueries?.count ?? 0 } }

        func set(_ model: OllamaModelState) { state.withLock { $0.model = model } }
        func failStart(with error: any Error & Sendable) { state.withLock { $0.startError = error } }

        /// Later queries note the state, then wait for `releaseQueries`.
        func holdQueries() { state.withLock { $0.heldQueries = [] } }
        /// Releases the oldest `count` queries.
        func releaseQueries(_ count: Int) {
            let released = state.withLock {
                let released = $0.heldQueries!.prefix(count)
                $0.heldQueries!.removeFirst(count)
                return released
            }
            for query in released { query.resume() }
        }

        func modelState() async -> OllamaModelState {
            let result = state.withLock { $0.model }
            await withCheckedContinuation { continuation in
                let isHeld = state.withLock {
                    guard $0.heldQueries != nil else { return false }
                    $0.heldQueries!.append(continuation)
                    return true
                }
                if !isHeld { continuation.resume() }
            }
            // Like the real query, a cancelled caller gets no answer.
            return Task.isCancelled ? .unknown : result
        }

        func start() async throws {
            let error = state.withLock {
                $0.startCount += 1
                return $0.startError
            }
            if let error { throw error }
            set(.installed)
        }

        func downloadModel() -> AsyncThrowingStream<Double, any Error> {
            AsyncThrowingStream { continuation in
                continuation.onTermination = { [self] reason in
                    guard case .cancelled = reason else { return }
                    state.withLock { $0.stopped = true }
                }
                state.withLock {
                    $0.downloadCount += 1
                    $0.download = continuation
                }
            }
        }

        func report(_ fraction: Double) {
            _ = state.withLock { $0.download?.yield(fraction) }
        }

        func succeed() {
            set(.installed)
            report(1)
            state.withLock { $0.download }?.finish()
        }

        func fail(_ error: any Error) {
            state.withLock { $0.download }?.finish(throwing: error)
        }
    }

    private func eventually(
        _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out", file: file, line: line)
    }
}

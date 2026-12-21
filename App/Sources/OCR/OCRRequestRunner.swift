// App/Sources/OCR/OCRRequestRunner.swift
import AppKit
import OCRKit

/// Runs text and table captures so that only the latest one reports back, and asks for a
/// progress message while that capture is taking long. A new run cancels the previous one.
@MainActor
final class OCRRequestRunner {
    private let progressDelay: Duration
    private let showProgress: (NSScreen?, OllamaPhase) -> Void
    private let hideProgress: () -> Void

    private var latestRun = 0
    /// The latest run while it has not reported back.
    private var activeRun: Int?
    private var runTask: Task<Void, Never>?
    private var progressTask: Task<Void, Never>?
    private var progressScreen: NSScreen?
    private var phase = OllamaPhase.recognizing
    private var isShowingProgress = false

    init(
        progressDelay: Duration = .milliseconds(500),
        showProgress: @escaping (NSScreen?, OllamaPhase) -> Void,
        hideProgress: @escaping () -> Void
    ) {
        self.progressDelay = progressDelay
        self.showProgress = showProgress
        self.hideProgress = hideProgress
    }

    /// Calls `completion` at most once, and never after a newer run started.
    /// Progress stays hidden until `capture` finishes, so it can't end up in
    /// the screenshot. The delay still counts from the start of the run.
    /// Capture Text and Capture Table share one runner, so either replaces the other.
    /// `recognize` reports its phases through its second argument.
    func run<Value>(
        on screen: NSScreen?,
        capture: @escaping @MainActor () async throws -> CGImage,
        recognize: @escaping @MainActor (CGImage, _ phase: @escaping @Sendable (OllamaPhase) -> Void) async throws -> Value,
        completion: @escaping (Result<Value, any Error>) -> Void
    ) {
        latestRun += 1
        let run = latestRun
        activeRun = run
        let progressTime = ContinuousClock.now + progressDelay
        // Ollama handles one request at a time, so the old one must stop
        // before the new one can start.
        runTask?.cancel()
        endProgress()
        progressScreen = screen
        phase = .recognizing

        runTask = Task {
            let result: Result<Value, any Error>
            do {
                let image = try await capture()
                guard run == latestRun else { return }
                scheduleProgress(at: progressTime)
                let report: @Sendable (OllamaPhase) -> Void = { phase in
                    Task { @MainActor in self.report(phase, of: run) }
                }
                result = .success(try await recognize(image, report))
            } catch {
                result = .failure(error)
            }
            guard run == latestRun else { return }
            activeRun = nil
            endProgress()
            completion(result)
        }
    }

    /// Starting Ollama is shown at once; the switch back to recognizing replaces
    /// it. Reports from replaced or finished runs change nothing.
    private func report(_ newPhase: OllamaPhase, of run: Int) {
        guard run == activeRun, newPhase != phase else { return }
        phase = newPhase
        guard newPhase == .launchingOllama || isShowingProgress else { return }
        progressTask?.cancel()
        progressTask = nil
        isShowingProgress = true
        showProgress(progressScreen, newPhase)
    }

    private func scheduleProgress(at time: ContinuousClock.Instant) {
        progressTask = Task {
            try? await Task.sleep(until: time, clock: .continuous)
            guard !Task.isCancelled, !isShowingProgress else { return }
            isShowingProgress = true
            showProgress(progressScreen, phase)
        }
    }

    private func endProgress() {
        progressTask?.cancel()
        progressTask = nil
        if isShowingProgress {
            isShowingProgress = false
            hideProgress()
        }
    }
}

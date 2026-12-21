// App/Sources/OCR/OCRRequestRunner.swift
import AppKit

/// Runs text and table captures so that only the latest one reports back, and asks for a
/// progress message while that capture is taking long.
@MainActor
final class OCRRequestRunner {
    private let progressDelay: Duration
    private let showProgress: (NSScreen?) -> Void
    private let hideProgress: () -> Void

    private var latestRun = 0
    private var progressTask: Task<Void, Never>?
    private var isShowingProgress = false

    init(
        progressDelay: Duration = .milliseconds(500),
        showProgress: @escaping (NSScreen?) -> Void,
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
    func run<Value>(
        on screen: NSScreen?,
        capture: @escaping @MainActor () async throws -> CGImage,
        recognize: @escaping @MainActor (CGImage) async throws -> Value,
        completion: @escaping (Result<Value, any Error>) -> Void
    ) {
        latestRun += 1
        let run = latestRun
        let progressTime = ContinuousClock.now + progressDelay
        endProgress()

        Task {
            let result: Result<Value, any Error>
            do {
                let image = try await capture()
                guard run == latestRun else { return }
                scheduleProgress(at: progressTime, on: screen)
                result = .success(try await recognize(image))
            } catch {
                result = .failure(error)
            }
            guard run == latestRun else { return }
            endProgress()
            completion(result)
        }
    }

    private func scheduleProgress(at time: ContinuousClock.Instant, on screen: NSScreen?) {
        progressTask = Task {
            try? await Task.sleep(until: time, clock: .continuous)
            guard !Task.isCancelled else { return }
            isShowingProgress = true
            showProgress(screen)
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

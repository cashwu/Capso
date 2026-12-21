import Observation
import OCRKit

/// What the model section needs from Ollama; tests replace it.
protocol OllamaModelProviding: Sendable {
    func modelState() async -> OllamaModelState
    func start() async throws
    func downloadModel() -> AsyncThrowingStream<Double, any Error>
}

extension OllamaOCR: OllamaModelProviding {}

/// State, refresh and download of the model section. The app owns it, so a
/// download continues after the settings window closes.
@MainActor
@Observable
final class OllamaModelLibrary {
    enum Status: Equatable {
        case installed
        case missing
        case unknown
        case downloading(Double)
    }

    /// `nil` until the first answer.
    private(set) var status: Status?
    private(set) var downloadFailure: String?
    private(set) var isStartingOllama = false
    private(set) var startFailure: String?
    /// Offline Mode as of launch; downloads are off.
    let isOffline: Bool

    private let provider: any OllamaModelProviding
    private var downloadTask: Task<Void, Never>?
    private var latestRefresh = 0
    /// Answers to queries sent up to this one are out of date.
    private var outdatedRefresh = 0

    init(provider: any OllamaModelProviding, isOffline: Bool) {
        self.provider = provider
        self.isOffline = isOffline
    }

    /// Asks again. Never starts Ollama, and not while downloading: the download decides the state.
    func refresh() async {
        guard downloadTask == nil else { return }
        latestRefresh += 1
        let refresh = latestRefresh
        let state = await provider.modelState()
        // A cancelled query (the page closed) reads as unknown although
        // Ollama may be fine, so it is dropped without outdating earlier ones.
        guard !Task.isCancelled, refresh > outdatedRefresh, downloadTask == nil else { return }
        outdatedRefresh = refresh
        status = Status(state)
        if state == .installed { downloadFailure = nil }
        if state != .unknown { startFailure = nil }
    }

    func startOllama() async {
        guard !isStartingOllama else { return }
        isStartingOllama = true
        startFailure = nil
        do {
            try await provider.start()
        } catch {
            startFailure = Self.reason(for: error)
        }
        await refresh()
        isStartingOllama = false
    }

    func download() {
        guard !isOffline, downloadTask == nil else { return }
        downloadFailure = nil
        status = .downloading(0)
        downloadTask = Task {
            var result = Status.missing
            do {
                for try await fraction in provider.downloadModel() {
                    result = fraction < 1 ? .missing : .installed
                    status = .downloading(fraction)
                }
            } catch {
                // Cancelling ends the stream without an error, so it is not a failure.
                downloadFailure = Self.reason(for: error)
            }
            downloadTask = nil
            status = result
            outdatedRefresh = latestRefresh
            // A failure may mean Ollama quit, so check again. This task may be
            // cancelled, which would end a query inside it at once.
            Task { await refresh() }
        }
    }

    /// Stops the download; the next one continues where it stopped.
    func cancelDownload() {
        downloadTask?.cancel()
    }

    /// The reason by itself; the settings page already says what failed.
    private static func reason(for error: any Error) -> String {
        if case .failed(let reason) = error as? OllamaOCRError { return reason }
        guard error is OllamaOCRError else { return error.localizedDescription }
        return OCRCoordinator.notice(for: error).message
    }
}

extension OllamaModelLibrary.Status {
    fileprivate init(_ state: OllamaModelState) {
        switch state {
        case .installed: self = .installed
        case .missing: self = .missing
        case .unknown: self = .unknown
        }
    }
}

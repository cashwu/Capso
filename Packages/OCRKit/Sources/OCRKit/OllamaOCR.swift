// Packages/OCRKit/Sources/OCRKit/OllamaOCR.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Opens the Ollama app. The app layer implements it, keeping NSWorkspace out of OCRKit.
public protocol OllamaLaunching: Sendable {
    /// Returns once the launch is requested. Throws `OllamaOCRError.notInstalled`
    /// when the Ollama app cannot be found.
    func launch() async throws
}

public enum OllamaPhase: Sendable {
    case launchingOllama
    case recognizing
}

public enum OllamaModelState: Equatable, Sendable {
    case installed
    case missing
    /// Ollama did not answer, or answered abnormally (an error status, an
    /// unreadable list or a redirect).
    case unknown
}

public enum OllamaOCRError: Error, Equatable, Sendable {
    case notInstalled
    case notResponding
    case modelMissing
    case timedOut
    /// The model kept repeating the same output.
    case repetitive
    /// Ollama's or the connection's reason, ready to show as is.
    case failed(String)
}

public struct OllamaResult<Value: Sendable>: Sendable {
    public let value: Value
    /// `false` when the output or time limit cut the result short.
    public let isComplete: Bool

    public init(value: Value, isComplete: Bool) {
        self.value = value
        self.isComplete = isComplete
    }
}

/// Recognition through PaddleOCR-VL; the app depends on this so tests can replace Ollama.
public protocol OllamaRecognizing: Sendable {
    /// Lines in reading order, trimmed, without empty lines.
    func recognizeLines(
        in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void
    ) async throws -> OllamaResult<[String]>
    /// Tables with at least two columns and some text.
    func recognizeTables(
        in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void
    ) async throws -> OllamaResult<[RecognizedTable]>
}

/// Recognizes images with PaddleOCR-VL through the Ollama running on this Mac.
/// Ported from Glyphnip's `OllamaService`.
public final class OllamaOCR: OllamaRecognizing {
    struct Limits: Sendable {
        var state: Duration = .seconds(2)
        var launch: Duration = .seconds(30)
        var recognition: Duration = .seconds(60)
        var launchPollInterval: Duration = .milliseconds(250)
        var downloadIdle: Duration = .seconds(60)
    }

    public static let displayName = "PaddleOCR-VL 1.5"
    /// Always local, so screenshots never leave this Mac.
    static let defaultBaseURL = URL(string: "http://127.0.0.1:11434")!
    static let defaultModelName = "hf.co/PaddlePaddle/PaddleOCR-VL-1.5-GGUF:latest"
    /// Bytes of every file of the model, for download progress.
    static let modelSize: Int64 = 1_817_540_299

    private let launcher: any OllamaLaunching
    private let baseURL: URL
    private let modelName: String
    private let limits: Limits
    private let modelSize: Int64

    public convenience init(launcher: any OllamaLaunching) {
        self.init(
            launcher: launcher, baseURL: Self.defaultBaseURL, modelName: Self.defaultModelName,
            limits: Limits())
    }

    /// For tests: a fake server, another model name and shorter limits.
    init(
        launcher: any OllamaLaunching, baseURL: URL, modelName: String, limits: Limits,
        modelSize: Int64 = OllamaOCR.modelSize
    ) {
        self.launcher = launcher
        self.baseURL = baseURL
        self.modelName = modelName
        self.limits = limits
        self.modelSize = modelSize
    }

    public func modelState() async -> OllamaModelState {
        (try? await installedModels(limit: limits.state)).map(state(in:)) ?? .unknown
    }

    /// Launches Ollama and waits until it answers. An Ollama that already
    /// answers is not launched again; one that answers with an error throws
    /// its reason, since launching would not help.
    public func start() async throws {
        do {
            if try await installedModels(limit: limits.state) != nil { return }
            // A cancelled query also looks like no answer; it must not launch Ollama.
            try Task.checkCancellation()
            try await launchAndWait()
        } catch {
            // Whatever a cancelled launch throws, the caller stopped waiting.
            try Task.checkCancellation()
            throw error
        }
    }

    /// Downloads the model. Progress runs from 0 to 0.99, then 1 once Ollama
    /// reports `success`. Stopping the iteration closes the connection; asking
    /// again resumes. Cancelling the caller's task also ends the stream
    /// without an error, so only a final 1 means the model is installed.
    public func downloadModel() -> AsyncThrowingStream<Double, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await pull { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func recognizeLines(
        in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void
    ) async throws -> OllamaResult<[String]> {
        try await recognize(image, prompt: "Spotting:", onPhase: onPhase) { output in
            output
                .split(whereSeparator: { $0 == "\n" || $0 == "\r\n" })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map(HTMLEntities.decode)
        }
    }

    public func recognizeTables(
        in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void
    ) async throws -> OllamaResult<[RecognizedTable]> {
        try await recognize(image, prompt: "Table Recognition:", onPhase: onPhase) {
            OTSLTableParser.tables(in: $0)
        }
    }

    // MARK: - Recognition

    private func recognize<Value: Collection & Sendable>(
        _ image: CGImage, prompt: String, onPhase: @Sendable (OllamaPhase) -> Void,
        parse: (String) -> Value
    ) async throws -> OllamaResult<Value> {
        do {
            let png = try Self.png(image)
            // The list only shows whether Ollama answers. Whether the model is
            // missing is left to `/api/chat`, which may accept a name the list
            // spells differently.
            let answers = try await installedModels(limit: limits.state) != nil
            // A cancelled query also looks like no answer; it must not launch Ollama.
            try Task.checkCancellation()
            if !answers {
                onPhase(.launchingOllama)
                try await launchAndWait()
            }

            onPhase(.recognizing)
            let output = try await generate(png, prompt: prompt)
            let value = parse(output.text)
            if value.isEmpty, output.ending == .timeLimit { throw OllamaOCRError.timedOut }
            // Cancelled after all content arrived gives no error; still drop the result.
            try Task.checkCancellation()
            return OllamaResult(value: value, isComplete: output.ending == .finished)
        } catch {
            // Each step throws something different when cancelled (e.g. a lost
            // connection); report cancellation so a replaced capture shows no failure.
            try Task.checkCancellation()
            throw error
        }
    }

    private struct Output {
        enum Ending {
            case finished
            case outputLimit
            case timeLimit
        }

        var text = ""
        var ending = Ending.finished
    }

    private func generate(_ png: Data, prompt: String) async throws -> Output {
        let body = ChatRequest(
            model: modelName,
            messages: [.init(content: prompt, images: [png.base64EncodedString()])])
        var output = Output()
        do {
            output.ending = try await stream(
                "api/chat", body: body,
                configuration: Self.configuration(
                    idle: limits.recognition, total: limits.recognition),
                notFound: .modelMissing
            ) { try read($0, into: &output.text) }
        } catch let error as URLError where error.code == .timedOut {
            output.ending = .timeLimit
        } catch {
            throw Self.ollamaError(error)
        }
        return output
    }

    /// Reads one stream line; `nil` until the response is done.
    private func read(_ line: Data, into text: inout String) throws -> Output.Ending? {
        guard let response = try? JSONDecoder().decode(ChatResponse.self, from: line) else {
            throw Self.unreadableResponse
        }
        if let error = response.error { throw Self.reported(error) }
        if let content = response.message?.content, !content.isEmpty {
            text += content
            if RepetitionDetector.isRepetitive(text) { throw OllamaOCRError.repetitive }
        }
        guard response.done == true else { return nil }
        switch response.doneReason {
        case "stop": return .finished
        case "length": return .outputLimit
        default: throw Self.unfinished
        }
    }

    private static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data, UTType.png.identifier as CFString, 1, nil)
        else { throw unencodableImage }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw unencodableImage }
        return data as Data
    }

    // MARK: - Model state and launching

    private func state(in installed: Set<String>?) -> OllamaModelState {
        guard let installed else { return .unknown }
        // Ollama matches model names case-insensitively.
        let isInstalled = installed.contains { $0.caseInsensitiveCompare(modelName) == .orderedSame }
        return isInstalled ? .installed : .missing
    }

    /// `nil` when Ollama does not answer. Throws when it answers abnormally,
    /// because launching it again would not help.
    private func installedModels(limit: Duration) async throws -> Set<String>? {
        struct Models: Decodable {
            struct Model: Decodable { let name: String }
            let models: [Model]
        }
        let session = URLSession(configuration: Self.configuration(idle: limit, total: limit))
        defer { session.invalidateAndCancel() }
        let request = URLRequest(url: baseURL.appending(path: "api/tags"))
        guard
            let (data, response) = try? await session.data(for: request, delegate: NoRedirects())
        else { return nil }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Self.failure(status: status, body: data) }
        guard let installed = try? JSONDecoder().decode(Models.self, from: data) else {
            throw Self.unreadableResponse
        }
        return Set(installed.models.map(\.name))
    }

    /// Launches Ollama and waits until it answers.
    private func launchAndWait() async throws {
        do {
            try await launcher.launch()
        } catch let error as OllamaOCRError {
            throw error
        } catch {
            throw OllamaOCRError.failed(
                String(localized: "Couldn't launch Ollama: \(error.localizedDescription)"))
        }
        // Timed from the launch call's return, so a slow call still gets a query.
        let deadline = ContinuousClock.now + limits.launch
        while true {
            let remaining = deadline - ContinuousClock.now
            guard remaining > .zero else { throw OllamaOCRError.notResponding }
            if try await installedModels(limit: min(limits.state, remaining)) != nil { return }
            try await Task.sleep(for: limits.launchPollInterval)
        }
    }

    // MARK: - Download

    private func pull(onProgress: @Sendable (Double) -> Void) async throws {
        var completed: [String: Int64] = [:]
        var highest = 0.0
        do {
            try await stream(
                "api/pull", body: PullRequest(model: modelName),
                configuration: Self.configuration(idle: limits.downloadIdle, total: nil)
            ) { line in
                guard let response = try? JSONDecoder().decode(PullResponse.self, from: line) else {
                    throw Self.unreadableResponse
                }
                if let error = response.error { throw Self.reported(error) }
                if response.status == "success" { return () }
                if let digest = response.digest { completed[digest] = response.completed ?? 0 }
                // Verifying and writing follow, so 100% waits for `success`.
                let fraction = min(Double(completed.values.reduce(0, +)) / Double(modelSize), 0.99)
                if fraction > highest {
                    highest = fraction
                    onProgress(fraction)
                }
                return nil
            }
        } catch let error as URLError where error.code == .cannotConnectToHost {
            throw OllamaOCRError.notResponding
        } catch let error as URLError where error.code == .timedOut {
            throw OllamaOCRError.failed(String(localized: "Ollama stopped reporting download progress"))
        } catch {
            throw Self.ollamaError(error)
        }
        onProgress(1)
    }

    // MARK: - Errors

    /// Shown on screen, so it never includes the unreadable content.
    private static var unreadableResponse: OllamaOCRError {
        .failed(String(localized: "Couldn't read Ollama's response"))
    }

    private static var unfinished: OllamaOCRError {
        .failed(String(localized: "Ollama ended without finishing"))
    }

    private static var unencodableImage: OllamaOCRError {
        .failed(String(localized: "Couldn't prepare the image for Ollama"))
    }

    private static func failure(status: Int, body: Data) -> OllamaOCRError {
        let reason = (try? JSONDecoder().decode(ChatResponse.self, from: body))?.error
        return reported(reason ?? "HTTP \(status)")
    }

    private static func reported(_ reason: String) -> OllamaOCRError {
        .failed(String(localized: "Ollama reported an error: \(reason)"))
    }

    private static func ollamaError(_ error: any Error) -> OllamaOCRError {
        error as? OllamaOCRError
            ?? .failed(String(localized: "Lost connection to Ollama: \(error.localizedDescription)"))
    }

    // MARK: - Connection

    /// POSTs `body` and hands the response to `onLine` line by line until it returns a result.
    ///
    /// Connection problems are thrown as is (usually `URLError`) so callers decide
    /// what a timeout means; other failures throw `OllamaOCRError`.
    private func stream<Result>(
        _ path: String, body: some Encodable, configuration: URLSessionConfiguration,
        notFound: OllamaOCRError? = nil, onLine: (Data) throws -> Result?
    ) async throws -> Result {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let session = URLSession(configuration: configuration)
        // Cancel the request as soon as we leave (repetition, timeout,
        // cancellation) rather than when the byte stream happens to be
        // released, and free the session, which keeps its delegate alive.
        defer { session.invalidateAndCancel() }

        let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404, let notFound { throw notFound }

        // Not `bytes.lines`: it also breaks at U+0085 and U+2028, which may appear in JSON strings.
        var line = Data()
        for try await byte in bytes {
            guard byte == UInt8(ascii: "\n") else {
                line.append(byte)
                continue
            }
            guard status == 200 else { break }
            if let result = try onLine(line) { return result }
            line.removeAll(keepingCapacity: true)
        }
        guard status == 200 else { throw Self.failure(status: status, body: line) }
        // The last line may have no line break.
        if !line.isEmpty, let result = try onLine(line) { return result }
        throw Self.unfinished
    }

    /// `idle` is how long without new data before giving up; `total` caps the
    /// whole request even while data keeps coming, `nil` for no cap.
    static func configuration(idle: Duration, total: Duration?) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = idle / .seconds(1)
        // The system default is 7 days; 0 means no limit.
        configuration.timeoutIntervalForResource = total.map { $0 / .seconds(1) } ?? 0
        // An empty dictionary disables proxies; `nil` would use the system's,
        // which could send the image elsewhere.
        configuration.connectionProxyDictionary = [:]
        configuration.urlCache = nil
        return configuration
    }
}

/// Refuses redirects so the image never reaches another host.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

private struct ChatRequest: Encodable {
    struct Message: Encodable {
        let role = "user"
        let content: String
        let images: [String]
    }

    struct Options: Encodable {
        let contextLength = 16_384
        let maximumOutput = 8_000
        let temperature = 0

        enum CodingKeys: String, CodingKey {
            case contextLength = "num_ctx"
            case maximumOutput = "num_predict"
            case temperature
        }
    }

    let model: String
    let messages: [Message]
    let options = Options()
    let stream = true
    let keepAlive = "30m"

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case options
        case stream
        case keepAlive = "keep_alive"
    }
}

private struct PullRequest: Encodable {
    let model: String
    let stream = true
}

private struct PullResponse: Decodable {
    let status: String?
    /// One per file, so progress is summed per file.
    let digest: String?
    /// Bytes downloaded; Ollama omits it before a file starts.
    let completed: Int64?
    let error: String?
}

private struct ChatResponse: Decodable {
    struct Message: Decodable { let content: String }

    let message: Message?
    let done: Bool?
    let doneReason: String?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case message
        case done
        case doneReason = "done_reason"
        case error
    }
}

import CoreGraphics
import Darwin
import Foundation
import ImageIO
import OCRKit
import UniformTypeIdentifiers

/// Retries Vision OCR in a clean Capso process when the OS's in-process
/// TextRecognition service has entered its broken Neural Engine state.
///
/// Some macOS preview builds return `TextRecognition.CRImageReaderError` for
/// every recognition after the first one in a process. A new process uses the
/// model's initial-load path and succeeds, so this is deliberately a fallback
/// rather than Capso's normal OCR path.
enum OCRProcessFallback {
    private static let helperArgument = "--capso-ocr-helper"
    private static let automaticLanguagesArgument = "auto"
    private static let prewarmArgument = "--capso-ocr-prewarm"
    private static let prewarmOtherScriptsArgument = "--capso-ocr-prewarm-other-scripts"
    private static let prewarmTimeout: TimeInterval = 180
    private static let router = OCRFallbackRouter()

    static func recognize(
        image: CGImage,
        languages: [String]? = nil,
        level: RecognitionLevel = .accurate,
        detectURLs: Bool = true,
        usesLanguageCorrection: Bool = true
    ) async throws -> [TextRegion] {
        try await recognize(
            image: image,
            languages: languages,
            level: level,
            detectURLs: detectURLs,
            usesLanguageCorrection: usesLanguageCorrection,
            run: TextRecognizer.recognize,
            retry: recognizeInFreshProcess,
            router: router
        )
    }

    /// Injectable runners use an isolated router unless one is explicitly shared.
    static func recognize(
        image: CGImage,
        languages: [String]?,
        level: RecognitionLevel,
        detectURLs: Bool,
        usesLanguageCorrection: Bool = true,
        run: @Sendable (CGImage, [String]?, RecognitionLevel, Bool, Bool) async throws -> [TextRegion],
        retry: @escaping @Sendable (CGImage, [String]?, RecognitionLevel, Bool, Bool) async throws -> [TextRegion] = recognizeInFreshProcess,
        router: OCRFallbackRouter = OCRFallbackRouter(),
        waitForHelper: @Sendable () async throws -> Void = { try await OCRPrewarmer.shared.waitForHelper() }
    ) async throws -> [TextRegion] {
        if level == .accurate { try await waitForHelper() }
        return try await router.recognize(
            primary: { try await run(image, languages, level, detectURLs, usesLanguageCorrection) },
            fallback: {
                let task = Task.detached(priority: .userInitiated) {
                    try await retry(image, languages, level, detectURLs, usesLanguageCorrection)
                }
                return try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: {
                    task.cancel()
                }
            }
        )
    }

    /// One helper invocation, as passed on the command line.
    struct HelperRequest: Equatable {
        let inputURL: URL
        let outputURL: URL
        let languages: [String]?
        let level: RecognitionLevel
        let detectURLs: Bool
        var usesLanguageCorrection = true
    }

    /// Arguments after the executable path. Languages travel as one
    /// comma-separated value, or `auto` for automatic detection; language
    /// correction follows as `1` or `0`.
    static func helperArguments(for request: HelperRequest) -> [String] {
        [
            helperArgument,
            request.inputURL.absoluteString,
            request.outputURL.absoluteString,
            request.level == .fast ? "fast" : "accurate",
            request.detectURLs ? "1" : "0",
            request.languages.map { $0.joined(separator: ",") } ?? automaticLanguagesArgument,
            request.usesLanguageCorrection ? "1" : "0"
        ]
    }

    /// Parses a full command line, executable path first.
    static func helperRequest(from arguments: [String]) -> HelperRequest? {
        guard arguments.count == 8, arguments[1] == helperArgument,
              let inputURL = URL(string: arguments[2]),
              let outputURL = URL(string: arguments[3]),
              let level = recognitionLevel(for: arguments[4]) else {
            return nil
        }
        let languages = arguments[6] == automaticLanguagesArgument
            ? nil
            : arguments[6].split(separator: ",").map(String.init)
        return HelperRequest(
            inputURL: inputURL,
            outputURL: outputURL,
            languages: languages,
            level: level,
            detectURLs: arguments[5] == "1",
            usesLanguageCorrection: arguments[7] == "1"
        )
    }

    static func prewarmInFreshProcess(
        executableURL: URL? = Bundle.main.executableURL,
        arguments: [String] = [prewarmArgument],
        timeout: TimeInterval = prewarmTimeout
    ) async -> Bool {
        guard let executableURL else { return false }
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            return false
        }

        let deadline = DispatchTime.now() + timeout
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let timedOut = exited.wait(timeout: deadline) == .timedOut
                if timedOut && process.isRunning {
                    process.terminate()
                    if exited.wait(timeout: .now() + 0.5) == .timedOut && process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                        _ = exited.wait(timeout: .now() + 1)
                    }
                }
                continuation.resume(returning: !timedOut
                    && process.terminationReason == .exit && process.terminationStatus == 0)
            }
        }
    }

    static func prewarmOtherScriptsInFreshProcess() async {
        _ = await prewarmInFreshProcess(arguments: [prewarmOtherScriptsArgument])
    }

    /// Runs before normal Capso startup when this executable was launched by
    /// `recognizeInFreshProcess`. It intentionally performs only one direct
    /// Vision request, then exits without creating windows or registering
    /// shortcuts.
    static func runHelperIfRequested() -> Bool {
        let arguments = CommandLine.arguments
        if arguments.count == 2, [prewarmArgument, prewarmOtherScriptsArgument].contains(arguments[1]) {
            // The app enforces this limit too, but it may have quit.
            DispatchQueue.global().asyncAfter(deadline: .now() + prewarmTimeout) { _exit(1) }
            Task.detached(priority: .utility) {
                if arguments[1] == prewarmOtherScriptsArgument {
                    await TextRecognizer.prewarmOtherScripts()
                    exit(0)
                }
                exit(await TextRecognizer.prewarm() ? 0 : 1)
            }
            dispatchMain()
        }
        guard let request = helperRequest(from: arguments) else {
            return false
        }

        let semaphore = DispatchSemaphore(value: 0)
        let exitCode = ExitCodeBox()

        Task.detached(priority: .userInitiated) {
            defer { semaphore.signal() }
            do {
                let regions = try await recognizeImageFile(
                    at: request.inputURL,
                    languages: request.languages,
                    level: request.level,
                    detectURLs: request.detectURLs,
                    usesLanguageCorrection: request.usesLanguageCorrection
                )
                let data = try JSONEncoder().encode(regions.map(EncodedRegion.init))
                try data.write(to: request.outputURL, options: .atomic)
                exitCode.value = 0
            } catch {
                fputs("Capso OCR helper failed: \(error.localizedDescription)\n", stderr)
            }
        }
        semaphore.wait()
        exit(exitCode.value)
    }

    private static func recognizeInFreshProcess(
        image: CGImage,
        languages: [String]?,
        level: RecognitionLevel,
        detectURLs: Bool,
        usesLanguageCorrection: Bool
    ) async throws -> [TextRegion] {
        guard let executableURL = Bundle.main.executableURL else {
            throw OCRProcessFallbackError.executableNotFound
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CapsoOCR-\(UUID().uuidString)", isDirectory: true)
        let inputURL = directory.appendingPathComponent("input.png")
        let outputURL = directory.appendingPathComponent("regions.json")
        let child = ChildProcessExit()
        defer { child.removeAfterExit(directory) }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try writePNG(image, to: inputURL)

        let process = child.process
        process.executableURL = executableURL
        process.arguments = helperArguments(for: HelperRequest(
            inputURL: inputURL,
            outputURL: outputURL,
            languages: languages,
            level: level,
            detectURLs: detectURLs,
            usesLanguageCorrection: usesLanguageCorrection
        ))
        try await runRecognitionHelper(child)
        let data = try Data(contentsOf: outputURL)
        let regions = try JSONDecoder().decode([EncodedRegion].self, from: data)
        return regions.map(TextRegion.init)
    }

    // Allow a cold model compile as well as recognition, excluding system sleep.
    static func runRecognitionHelper(_ child: ChildProcessExit, timeout: Duration = .seconds(300)) async throws {
        try Task.checkCancellation()
        let process = child.process
        try process.run()
        let confirmed = await child.wait(timeout: timeout)
        try Task.checkCancellation()
        guard confirmed else { throw OCRProcessFallbackError.helperFailed(ETIMEDOUT) }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            throw OCRProcessFallbackError.helperFailed(process.terminationStatus)
        }
    }

    private static func recognizeImageFile(
        at url: URL,
        languages: [String]?,
        level: RecognitionLevel,
        detectURLs: Bool,
        usesLanguageCorrection: Bool
    ) async throws -> [TextRegion] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw OCRProcessFallbackError.invalidInputImage
        }
        return try await TextRecognizer.recognize(
            image: image,
            languages: languages,
            level: level,
            detectURLs: detectURLs,
            usesLanguageCorrection: usesLanguageCorrection
        )
    }

    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw OCRProcessFallbackError.cannotEncodeImage
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw OCRProcessFallbackError.cannotEncodeImage
        }
    }

    private static func recognitionLevel(for value: String) -> RecognitionLevel? {
        switch value {
        case "fast": .fast
        case "accurate": .accurate
        default: nil
        }
    }
}

private struct EncodedRegion: Codable {
    let text: String
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat
    let confidence: Float
    let isURL: Bool

    init(_ region: TextRegion) {
        text = region.text
        x = region.boundingBox.origin.x
        y = region.boundingBox.origin.y
        width = region.boundingBox.width
        height = region.boundingBox.height
        confidence = region.confidence
        isURL = region.isURL
    }

    func makeTextRegion() -> TextRegion {
        TextRegion(
            text: text,
            boundingBox: CGRect(x: x, y: y, width: width, height: height),
            confidence: confidence,
            isURL: isURL
        )
    }
}

private extension TextRegion {
    init(_ encoded: EncodedRegion) {
        self = encoded.makeTextRegion()
    }
}

private enum OCRProcessFallbackError: LocalizedError {
    case executableNotFound
    case invalidInputImage
    case cannotEncodeImage
    case helperFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .executableNotFound: "Could not find Capso's executable."
        case .invalidInputImage: "Could not read the temporary OCR image."
        case .cannotEncodeImage: "Could not prepare the image for OCR retry."
        case .helperFailed(let status): "OCR retry process exited with status \(status)."
        }
    }
}

private final class ExitCodeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: Int32 = 1

    var value: Int32 {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedValue
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            storedValue = newValue
        }
    }
}

/// Remembers a confirmed process-local Vision failure for this app lifetime.
actor OCRFallbackRouter {
    private var prefersFreshProcess = false

    func recognize(
        primary: @Sendable () async throws -> [TextRegion],
        fallback: @Sendable () async throws -> [TextRegion]
    ) async throws -> [TextRegion] {
        try Task.checkCancellation()
        if prefersFreshProcess {
            let regions = try await fallback()
            try Task.checkCancellation()
            return regions
        }
        do {
            return try await primary()
        } catch {
            try Task.checkCancellation()
            guard error.localizedDescription.contains("TextRecognition.CRImageReaderError")
                    || String(describing: error).contains("CRImageReaderError") else {
                throw error
            }
            let regions = try await fallback()
            try Task.checkCancellation()
            prefersFreshProcess = true
            return regions
        }
    }
}

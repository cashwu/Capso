// Packages/OCRKit/Sources/OCRKit/TextRecognizer.swift
import Foundation
import CoreGraphics
import CoreText
import os
import Vision

private let logger = Logger(subsystem: "com.awesomemacapps.capso", category: "OCRKit")

/// Recognition accuracy level.
public enum RecognitionLevel: Sendable {
    case fast
    case accurate
}

/// Core OCR engine using Apple Vision framework.
public enum TextRecognizer {

    /// Recognize text regions in a CGImage.
    /// Returns regions sorted top-to-bottom, left-to-right.
    /// Bounding boxes are in image coordinates (top-left origin, pixel dimensions).
    ///
    /// The `.accurate` level runs Vision's neural network on the Apple Neural
    /// Engine. When that system runtime is degraded — a macOS-wide condition
    /// that shows up as `E5RT … Code: 13` in the unified log — every accurate
    /// request fails with `TextRecognition.CRImageReaderError error 1`, while
    /// the `.fast` level (no neural network) keeps working. Rather than fail
    /// the whole capture, fall back to `.fast` for that call — but only when
    /// `.fast` supports the requested (or, when automatic, the user's preferred)
    /// languages, since it turns CJK into garbage.
    public static func recognize(
        image: CGImage,
        languages: [String]? = nil,
        level: RecognitionLevel = .accurate,
        detectURLs: Bool = true
    ) async throws -> [TextRegion] {
        try await recognize(
            image: image,
            languages: languages,
            level: level,
            detectURLs: detectURLs,
            allowsFastFallback: {
                fastFallbackAllowed(
                    explicit: languages,
                    preferred: Locale.preferredLanguages,
                    fastLanguages: fastLanguages()
                )
            },
            run: recognizeWithVision
        )
    }

    /// Recognition with an injectable runner, so the neural-engine fallback
    /// below can be exercised without a real (and non-reproducible) ANE fault.
    static func recognize(
        image: CGImage,
        languages: [String]?,
        level: RecognitionLevel,
        detectURLs: Bool,
        allowsFastFallback: () -> Bool = { true },
        run: @Sendable (CGImage, [String]?, RecognitionLevel, Bool) async throws -> [TextRegion]
    ) async throws -> [TextRegion] {
        try await withFastFallback(level: level, allowsFastFallback: allowsFastFallback) { level in
            try await run(image, languages, level, detectURLs)
        }
    }

    static func withFastFallback<Region: Sendable>(
        level: RecognitionLevel,
        allowsFastFallback: () -> Bool,
        run: @Sendable (RecognitionLevel) async throws -> [Region]
    ) async throws -> [Region] {
        do {
            return try await run(level)
        } catch let accurateError {
            // Only `.accurate` has a fallback; an explicit `.fast` failure is
            // the underlying error and must propagate unchanged.
            guard level == .accurate, allowsFastFallback() else { throw accurateError }

            logger.warning("""
                Accurate OCR failed, retrying with the fast level: \
                \(accurateError.localizedDescription, privacy: .public)
                """)
            do {
                return try await run(.fast)
            } catch {
                throw accurateError
            }
        }
    }

    static func fastReadsPreferredLanguages() -> Bool {
        fastSupports(Locale.preferredLanguages, fastLanguages: fastLanguages())
    }

    /// True when every preferred language is one the `.fast` level can read.
    static func fastSupports(_ preferredLanguages: [String], fastLanguages: [String]) -> Bool {
        let supported = Set(fastLanguages.compactMap { Locale.Language(identifier: $0).languageCode })
        return preferredLanguages.allSatisfy { identifier in
            Locale.Language(identifier: identifier).languageCode.map(supported.contains) ?? false
        }
    }

    private static func fastLanguages() -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        return (try? request.supportedRecognitionLanguages()) ?? []
    }

    private static func recognizeWithVision(
        image: CGImage,
        languages: [String]?,
        level: RecognitionLevel,
        detectURLs: Bool
    ) async throws -> [TextRegion] {
        let imageSize = CGSize(width: image.width, height: image.height)
        return try await performRequest(image: image, languages: languages, level: level) { observations in
            let urlPattern = try? NSRegularExpression(
                pattern: #"https?://[^\s]+"#,
                options: .caseInsensitive
            )

            var regions: [TextRegion] = []
            for observation in observations {
                guard let candidate = observation.topCandidates(1).first else { continue }

                let text = candidate.string
                var isURL = false
                if detectURLs, let urlPattern {
                    let range = NSRange(text.startIndex..., in: text)
                    isURL = urlPattern.firstMatch(in: text, range: range) != nil
                }

                regions.append(TextRegion(
                    text: text,
                    boundingBox: pixelRect(fromVision: observation.boundingBox, imageSize: imageSize),
                    confidence: candidate.confidence,
                    isURL: isURL
                ))
            }

            // Sort top-to-bottom, then left-to-right
            regions.sort { a, b in
                if abs(a.boundingBox.minY - b.boundingBox.minY) < 10 {
                    return a.boundingBox.minX < b.boundingBox.minX
                }
                return a.boundingBox.minY < b.boundingBox.minY
            }
            return regions
        }
    }

    /// Converts Vision's bottom-left normalized coords to top-left image coords.
    static func pixelRect(fromVision box: CGRect, imageSize: CGSize) -> CGRect {
        CGRect(
            x: box.origin.x * imageSize.width,
            y: (1 - box.origin.y - box.height) * imageSize.height,
            width: box.width * imageSize.width,
            height: box.height * imageSize.height
        )
    }

    /// Runs one Vision text request and maps its observations.
    static func performRequest<Region: Sendable>(
        image: CGImage,
        languages: [String]?,
        level: RecognitionLevel,
        usesLanguageCorrection: Bool = true,
        transform: @escaping @Sendable ([VNRecognizedTextObservation]) -> [Region]
    ) async throws -> [Region] {
        try await withCheckedThrowingContinuation { continuation in
            let oneShot = OneShotContinuation(continuation)
            nonisolated(unsafe) let request = VNRecognizeTextRequest { request, error in
                if let error {
                    oneShot.resume(throwing: error)
                    return
                }
                oneShot.resume(returning: transform(request.results as? [VNRecognizedTextObservation] ?? []))
            }

            request.recognitionLevel = level == .fast
                ? .fast : .accurate
            if let languages {
                request.recognitionLanguages = languages
            }
            request.automaticallyDetectsLanguage = languages == nil
            request.usesLanguageCorrection = usesLanguageCorrection

            nonisolated(unsafe) let handler = VNImageRequestHandler(cgImage: image, options: [:])
            // perform blocks; keep it off the Swift concurrency thread pool.
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try handler.perform([request])
                } catch {
                    oneShot.resume(throwing: error)
                }
            }
        }
    }

    /// Makes the Vision models that text captures use ready, so the first real
    /// OCR request doesn't wait for them.
    ///
    /// Vision compiles its models per app and macOS build, in three groups it
    /// picks by the script in the image: Chinese/Japanese, English, and others
    /// such as Arabic. A blank image only reaches the first group, so this
    /// recognizes one image of text per group, with the settings of a real call.
    ///
    /// Captures also look for QR codes. The first detection returns quickly but
    /// leaves Vision compiling that model for about a second, which slows down
    /// any recognition meanwhile. Detecting first lets that overlap with
    /// compiling the text models.
    ///
    /// Must run in the process that does the OCR and not in a helper: when two
    /// processes compile at the same time, both fail, and every later
    /// recognition in those processes fails too.
    ///
    /// Safe to call from a background task at app launch; errors are ignored.
    public static func prewarm() async {
        await prewarm(detectQRCodes: BarcodeRecognizer.detectQRCodes, run: recognizeWithVision)
    }

    /// Prewarming with injectable runners, so a failing step can be exercised
    /// without a real Vision fault.
    static func prewarm(
        detectQRCodes: @Sendable (CGImage) async throws -> [TextRegion],
        run: @Sendable (CGImage, [String]?, RecognitionLevel, Bool) async throws -> [TextRegion]
    ) async {
        let images = ["擷取文字", "Capture text", "التقاط النص"].compactMap(makeTextImage)
        if let image = images.first {
            _ = try? await detectQRCodes(image)
        }
        for image in images {
            _ = try? await run(image, nil, .accurate, false)
        }
    }

    private static func makeTextImage(_ text: String) -> CGImage? {
        let font = CTFontCreateUIFontForLanguage(.system, 48, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: text,
            attributes: font.map { [NSAttributedString.Key(kCTFontAttributeName as String): $0] }
        ))
        let margin: CGFloat = 24
        let textBounds = CTLineGetBoundsWithOptions(line, [])
        let size = CGSize(width: ceil(textBounds.width) + margin * 2, height: ceil(textBounds.height) + margin * 2)
        guard let context = CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.textPosition = CGPoint(x: margin - textBounds.minX, y: margin - textBounds.minY)
        CTLineDraw(line, context)
        return context.makeImage()
    }

    /// Convenience: recognize and return joined text string.
    public static func recognizeText(
        image: CGImage,
        keepLineBreaks: Bool = true,
        languages: [String]? = nil
    ) async throws -> String {
        let regions = try await recognize(
            image: image,
            languages: languages,
            level: .accurate,
            detectURLs: false
        )
        let separator = keepLineBreaks ? "\n" : " "
        return regions.map(\.text).joined(separator: separator)
    }
}

final class OneShotContinuation<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?

    init(_ continuation: CheckedContinuation<Value, Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func resume(returning value: Value) -> Bool {
        guard let continuation = takeContinuation() else { return false }
        continuation.resume(returning: value)
        return true
    }

    @discardableResult
    func resume(throwing error: Error) -> Bool {
        guard let continuation = takeContinuation() else { return false }
        continuation.resume(throwing: error)
        return true
    }

    private func takeContinuation() -> CheckedContinuation<Value, Error>? {
        lock.lock()
        defer { lock.unlock() }

        let continuation = continuation
        self.continuation = nil
        return continuation
    }
}

import CoreGraphics
import Foundation
import OCRKit

/// Printed text and QR codes read from one image.
enum OCRContent {
    /// Which recognizer reads printed text and tables.
    enum Engine {
        case vision
        case paddleOCRVL(any OllamaRecognizing)
    }

    /// A result and whether it is whole; Vision results always are.
    struct OCROutcome<Value: Sendable>: Sendable {
        let value: Value
        /// `false` when PaddleOCR-VL stopped at its output or time limit.
        let isComplete: Bool
    }

    /// Reads both at once. With Vision, a failure on one side is only reported when the
    /// other found nothing; a PaddleOCR-VL failure is always reported.
    /// - Parameters:
    ///   - primaryLanguage: The user's primary OCR language; `nil` lets Vision detect it.
    ///   - preferredLanguages: Decide how text is cleaned when `primaryLanguage` is `nil`.
    static func recognize(
        image: CGImage, engine: Engine, detectURLs: Bool, primaryLanguage: String?,
        preferredLanguages: [String] = Locale.preferredLanguages,
        onPhase: @escaping @Sendable (OllamaPhase) -> Void
    ) async throws -> OCROutcome<[TextRegion]> {
        let cleanupLanguage = RecognizedTextCleanup.language(
            primary: primaryLanguage, preferredLanguages: preferredLanguages)
        async let detectedCodes = try? BarcodeRecognizer.detectQRCodes(in: image)
        let text: [TextRegion]
        switch engine {
        case .vision:
            do {
                text = try await OCRProcessFallback.recognize(
                    image: image,
                    languages: recognitionLanguages(primary: primaryLanguage),
                    detectURLs: detectURLs
                )
            } catch {
                guard let codes = await detectedCodes, !codes.isEmpty else { throw error }
                return OCROutcome(value: merge(text: [], codes: codes), isComplete: true)
            }
            let regions = merge(text: text, codes: await detectedCodes ?? [])
            return OCROutcome(value: cleaned(regions, primaryLanguage: cleanupLanguage), isComplete: true)
        case .paddleOCRVL(let ollama):
            let lines = try await ollama.recognizeLines(in: image, onPhase: onPhase)
            let printed = lines.value
                .map { RecognizedTextCleanup.clean($0, primaryLanguage: cleanupLanguage) }
                .filter { !$0.isEmpty }
                .map { TextRegion(text: $0, boundingBox: .zero, confidence: 1) }
            // Lines have no position, so no text is dropped as noise inside a code.
            var payloads = Set<String>()
            let codes = (await detectedCodes ?? []).filter { payloads.insert($0.text).inserted }
            return OCROutcome(value: printed + codes, isComplete: lines.isComplete)
        }
    }

    /// Tables as Markdown, or `nil` when there is none.
    @available(macOS 26, *)
    static func recognizeTable(
        image: CGImage, engine: Engine, primaryLanguage: String?,
        preferredLanguages: [String] = Locale.preferredLanguages,
        onPhase: @escaping @Sendable (OllamaPhase) -> Void
    ) async throws -> OCROutcome<String?> {
        let cleanupLanguage = RecognizedTextCleanup.language(
            primary: primaryLanguage, preferredLanguages: preferredLanguages)
        switch engine {
        case .vision:
            let tables = try await TableRecognizer.recognize(
                image: image, languages: recognitionLanguages(primary: primaryLanguage)
            )
            return OCROutcome(value: MarkdownTable.format(tables, primaryLanguage: cleanupLanguage), isComplete: true)
        case .paddleOCRVL(let ollama):
            let tables = try await ollama.recognizeTables(in: image, onPhase: onPhase)
            return OCROutcome(
                value: MarkdownTable.format(tables.value, primaryLanguage: cleanupLanguage),
                isComplete: tables.isComplete
            )
        }
    }

    /// Languages for Vision, shared by Capture Text and Capture Table; `nil` lets Vision detect them.
    /// PaddleOCR-VL takes no language.
    static func recognitionLanguages(primary: String?) -> [String]? {
        // Asking Vision for its language list is skipped for automatic
        // detection, where the answer can't change the result.
        primary == nil ? nil : TextRecognizer.recognitionLanguages(
            primary: primary,
            supported: TextRecognizer.supportedLanguages
        )
    }

    /// Text first, then one region per distinct payload. Text "read" from the modules
    /// of a code is noise and is dropped.
    static func merge(text: [TextRegion], codes: [TextRegion]) -> [TextRegion] {
        let printed = text.filter { line in
            let center = CGPoint(x: line.boundingBox.midX, y: line.boundingBox.midY)
            return !codes.contains { code in
                code.boundingBox.contains(center) && line.boundingBox.width <= code.boundingBox.width * 1.1
            }
        }
        var payloads = Set<String>()
        return printed + codes.filter { payloads.insert($0.text).inserted }
    }

    /// Cleans recognized printed text; QR code payloads are data and stay exact.
    static func cleaned(_ regions: [TextRegion], primaryLanguage: String?) -> [TextRegion] {
        regions.map { region in
            region.isQRCode ? region : TextRegion(
                text: RecognizedTextCleanup.clean(region.text, primaryLanguage: primaryLanguage),
                boundingBox: region.boundingBox,
                confidence: region.confidence,
                isURL: region.isURL
            )
        }
    }

    /// Text for the clipboard. Payloads that are also printed in the image appear once.
    static func joinedText(_ regions: [TextRegion], separator: String) -> String {
        let printed = regions.filter { !$0.isQRCode }.map(\.text).joined(separator: separator)
        let payloads = regions.filter { $0.isQRCode && !printed.contains($0.text) }.map(\.text)
        return ([printed] + payloads).filter { !$0.isEmpty }.joined(separator: separator)
    }
}

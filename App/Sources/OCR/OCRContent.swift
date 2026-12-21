import CoreGraphics
import Foundation
import OCRKit

/// Printed text and QR codes read from one image.
enum OCRContent {
    /// Reads both at once. A failure on one side is only reported when the other found nothing.
    /// - Parameter primaryLanguage: The user's primary OCR language; `nil` lets Vision detect it.
    static func recognize(image: CGImage, detectURLs: Bool, primaryLanguage: String?) async throws -> [TextRegion] {
        async let detectedCodes = try? BarcodeRecognizer.detectQRCodes(in: image)
        let text: [TextRegion]
        do {
            text = try await OCRProcessFallback.recognize(
                image: image,
                languages: recognitionLanguages(primary: primaryLanguage),
                detectURLs: detectURLs
            )
        } catch {
            guard let codes = await detectedCodes, !codes.isEmpty else { throw error }
            return merge(text: [], codes: codes)
        }
        return cleaned(merge(text: text, codes: await detectedCodes ?? []), primaryLanguage: primaryLanguage)
    }

    /// Languages for Vision, shared by Capture Text and Capture Table; `nil` lets Vision detect them.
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

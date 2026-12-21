// Packages/OCRKit/Sources/OCRKit/TextRecognizer+Languages.swift
import Foundation
import Vision

extension TextRecognizer {
    /// Languages to hand to Vision for the user's primary language, or `nil`
    /// for Vision's automatic detection.
    ///
    /// Automatic detection often picks the wrong script for mixed Chinese and
    /// English lines, so a chosen language is always paired with English.
    /// A stored value Vision no longer supports falls back to automatic; when
    /// the supported list itself is unavailable (`supported` is empty), the
    /// stored value is kept rather than silently switching modes.
    public static func recognitionLanguages(primary: String?, supported: [String]) -> [String]? {
        guard let primary, !primary.isEmpty else { return nil }
        guard supported.isEmpty || supported.contains(primary) else { return nil }
        return primary == english ? [primary] : [primary, english]
    }

    /// Languages Vision's `.accurate` level can recognize; empty when Vision
    /// can't report them.
    public static var supportedLanguages: [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return (try? request.supportedRecognitionLanguages()) ?? []
    }

    /// The languages the `.fast` fallback has to be able to read: the explicit
    /// recognition languages when given, otherwise the user's preferred ones.
    static func fastFallbackLanguages(explicit: [String]?, preferred: [String]) -> [String] {
        explicit ?? preferred
    }

    /// Whether a failed `.accurate` call may retry at `.fast`.
    static func fastFallbackAllowed(explicit: [String]?, preferred: [String], fastLanguages: [String]) -> Bool {
        fastSupports(fastFallbackLanguages(explicit: explicit, preferred: preferred), fastLanguages: fastLanguages)
    }

    private static let english = "en-US"
}

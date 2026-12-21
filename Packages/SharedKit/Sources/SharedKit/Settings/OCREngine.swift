import Foundation

/// How Instant OCR and Capture Table recognize text. Visual OCR, translation,
/// annotation and auto-redaction always use Vision.
public enum OCREngine: String, CaseIterable, Sendable {
    /// PaddleOCR-VL run by the local Ollama.
    case paddleOCRVL
    case vision
}

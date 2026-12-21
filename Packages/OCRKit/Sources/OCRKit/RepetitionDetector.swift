// Packages/OCRKit/Sources/OCRKit/RepetitionDetector.swift
import Foundation

/// Detects a model stuck repeating itself. Same thresholds as Glyphnip.
enum RepetitionDetector {
    /// The rule also asks for at least 8 repeats. The check rounds 1,500 up to
    /// whole units (1,600 for a 200-character unit), and with units of at most
    /// 200 characters that is always at least 8 of them, so it needs no
    /// separate check; recheck when changing either number.
    private static let maximumUnitLength = 200
    private static let minimumLength = 1_500

    /// `output` is everything so far. Only a fixed-size tail is examined, so it
    /// can be called after every piece.
    static func isRepetitive(_ output: String) -> Bool {
        let tail = Array(output.suffix(minimumLength + maximumUnitLength).reversed())
        return (1...maximumUnitLength).contains { unit in
            // Only whole units count, so take the smallest multiple reaching the threshold.
            let length = (minimumLength + unit - 1) / unit * unit
            return length <= tail.count
                && (unit..<length).allSatisfy { tail[$0] == tail[$0 - unit] }
        }
    }
}

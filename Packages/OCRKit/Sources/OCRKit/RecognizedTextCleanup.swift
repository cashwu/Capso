// Packages/OCRKit/Sources/OCRKit/RecognizedTextCleanup.swift
import Foundation

/// Post-processing for recognized printed text (not QR code payloads).
public enum RecognizedTextCleanup {
    /// The language to clean results with. Automatic becomes Traditional
    /// Chinese for users whose first language it is, because PaddleOCR-VL often
    /// writes traditional text in simplified glyphs.
    /// - Parameters:
    ///   - primary: The user's primary OCR language, `nil` or empty for automatic.
    ///   - preferredLanguages: The user's languages, most preferred first.
    public static func language(primary: String?, preferredLanguages: [String]) -> String? {
        if let primary, !primary.isEmpty { return primary }
        guard let first = preferredLanguages.first.map(Locale.Language.init(identifier:)),
            first.languageCode == .chinese, first.script == .hanTraditional
        else { return nil }
        return "zh-Hant"
    }

    /// Cleans one recognized line.
    /// - Parameter primaryLanguage: The user's primary OCR language, `nil` for automatic.
    public static func clean(_ text: String, primaryLanguage: String?) -> String {
        let restored = HalfwidthRestorer.restore(text)
        // Only verified on Traditional Chinese text, so other traditional
        // scripts such as yue-Hant are left alone.
        return primaryLanguage == "zh-Hant" ? SimplifiedConverter.traditional(restored) : restored
    }
}

/// Turns fullwidth ASCII variants (U+FF01–U+FF5E) back into ASCII where they
/// sit in ASCII context, e.g. code that Vision read with Chinese enabled.
///
/// Neighbors are the nearest characters on each side, skipping whitespace and
/// other candidates. In a line with CJK both neighbors must be ASCII, because
/// Chinese prose often ends a clause with "English word + fullwidth comma";
/// otherwise neither may be CJK and at least one must be ASCII. Fullwidth
/// brackets that pair up change together or not at all.
enum HalfwidthRestorer {
    static func restore(_ line: String) -> String {
        var scalars = Array(line.unicodeScalars)
        guard scalars.contains(where: isCandidate) else { return line }
        let lineHasCJK = scalars.contains(where: isCJK)

        var converts = scalars.indices.map { index in
            isCandidate(scalars[index]) && qualifies(index, in: scalars, lineHasCJK: lineHasCJK)
        }
        for (open, close) in bracketPairs(in: scalars) {
            let both = converts[open] && converts[close]
            converts[open] = both
            converts[close] = both
        }

        for index in scalars.indices where converts[index] {
            scalars[index] = Unicode.Scalar(scalars[index].value - fullwidthOffset)!
        }
        var result = String.UnicodeScalarView()
        result.append(contentsOf: scalars)
        return String(result)
    }

    private enum Neighbor { case ascii, cjk, other, none }

    private static let fullwidthOffset: UInt32 = 0xFEE0
    private static let brackets: [UInt32: UInt32] = [0xFF08: 0xFF09, 0xFF3B: 0xFF3D, 0xFF5B: 0xFF5D]

    private static func isCandidate(_ scalar: Unicode.Scalar) -> Bool {
        (0xFF01...0xFF5E).contains(scalar.value)
    }

    private static func qualifies(_ index: Int, in scalars: [Unicode.Scalar], lineHasCJK: Bool) -> Bool {
        let left = neighbor(of: index, in: scalars, step: -1)
        let right = neighbor(of: index, in: scalars, step: 1)
        if lineHasCJK {
            return left == .ascii && right == .ascii
        }
        return left != .cjk && right != .cjk && (left == .ascii || right == .ascii)
    }

    private static func neighbor(of index: Int, in scalars: [Unicode.Scalar], step: Int) -> Neighbor {
        var position = index + step
        while scalars.indices.contains(position) {
            let scalar = scalars[position]
            if scalar.properties.isWhitespace || isCandidate(scalar) {
                position += step
                continue
            }
            if (0x21...0x7E).contains(scalar.value) { return .ascii }
            return isCJK(scalar) ? .cjk : .other
        }
        return .none
    }

    /// Matches each closing bracket with the innermost open bracket of the same
    /// kind; other kinds in between don't block it.
    private static func bracketPairs(in scalars: [Unicode.Scalar]) -> [(Int, Int)] {
        let openers = Dictionary(uniqueKeysWithValues: brackets.map { ($1, $0) })
        var open: [UInt32: [Int]] = [:]
        var pairs: [(Int, Int)] = []
        for (index, scalar) in scalars.enumerated() {
            if brackets[scalar.value] != nil {
                open[scalar.value, default: []].append(index)
            } else if let opener = openers[scalar.value], let last = open[opener]?.popLast() {
                pairs.append((last, index))
            }
        }
        return pairs
    }

    private static let cjkRanges: [ClosedRange<UInt32>] = [
        0x1100...0x11FF,  // Hangul Jamo
        0x3001...0x303F,  // CJK punctuation
        0x3040...0x309F,  // Hiragana
        0x30A0...0x30FF,  // Katakana
        0x3100...0x312F,  // Bopomofo
        0x3130...0x318F,  // Hangul compatibility Jamo
        0x31A0...0x31BF,  // Bopomofo extended
        0x31F0...0x31FF,  // Katakana phonetic extensions
        0xAC00...0xD7AF,  // Hangul syllables
        0xFF65...0xFF9F,  // Halfwidth Katakana
    ]

    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isIdeographic || cjkRanges.contains { $0.contains(scalar.value) }
    }
}

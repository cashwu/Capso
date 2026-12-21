// Packages/OCRKit/Sources/OCRKit/SimplifiedConverter.swift
import Foundation

/// Converts simplified Chinese glyphs to traditional ones without touching
/// characters that traditional text also uses (e.g. 干擾, 范先生, 管制).
/// Glyphs only — vocabulary stays as recognized.
///
/// Ported from Glyphnip, where the rule was checked against about 316,000
/// characters of traditional Chinese documents.
enum SimplifiedConverter {
    /// Simplified characters that Big5 contains but traditional text hardly
    /// ever uses on its own.
    private static let alwaysSimplified = Set(
        "万与么价优体儿党厂吨听坏复宁岭异怀怜惊扑扰据机极构柜气洁确离种网胜虫蚕触赶适荐圣蜡".unicodeScalars)

    private static let big5 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosChineseTrad.rawValue)))

    static func traditional(_ text: String) -> String {
        // Convert the whole text at once: the system picks characters from
        // context, e.g. 头发 → 頭髮 but 发现 → 發現.
        guard
            let converted = text.applyingTransform(
                StringTransform("Simplified-Traditional"), reverse: false)
        else { return text }
        let original = Array(text.unicodeScalars)
        let candidates = Array(converted.unicodeScalars)
        // The transform currently keeps the length. If it ever doesn't, the
        // characters can't be compared one by one; leave the text unchanged
        // rather than risk wrong characters.
        guard original.count == candidates.count else { return text }

        let isSimplified = original.indices.map { index in
            original[index] != candidates[index]
                && (alwaysSimplified.contains(original[index])
                    || !String(original[index]).canBeConverted(to: big5))
        }
        var result = String.UnicodeScalarView()
        for index in original.indices {
            let followsSimplified = index > 0 && isSimplified[index - 1]
            let precedesSimplified = index + 1 < original.count && isSimplified[index + 1]
            let converts = isSimplified[index] || followsSimplified || precedesSimplified
            result.append(converts ? candidates[index] : original[index])
        }
        return String(result)
    }
}

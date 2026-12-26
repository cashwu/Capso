import Foundation

/// PaddleOCR-VL writes some characters as HTML entities (e.g. `>` as `&gt;`).
/// Decodes the five XML names and numeric references once; anything else,
/// including `&nbsp;` and invalid code points, stays as written.
enum HTMLEntities {
    private static let names: [Substring: Character] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
    ]

    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = text[...]
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            let afterAmp = rest.index(after: amp)
            if let semicolon = rest[afterAmp...].prefix(10).firstIndex(of: ";"),
                let character = character(for: rest[afterAmp..<semicolon])
            {
                result.append(character)
                rest = rest[rest.index(after: semicolon)...]
            } else {
                result.append("&")
                rest = rest[afterAmp...]
            }
        }
        return result + rest
    }

    private static func character(for name: Substring) -> Character? {
        if let character = names[name] { return character }
        guard name.first == "#" else { return nil }
        var digits = name.dropFirst()
        var radix = 10
        if digits.first == "x" || digits.first == "X" {
            digits = digits.dropFirst()
            radix = 16
        }
        guard !digits.isEmpty, digits.first != "+", let value = UInt32(digits, radix: radix), value != 0,
            let scalar = Unicode.Scalar(value)
        else { return nil }
        return Character(scalar)
    }
}

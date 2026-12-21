import Testing
@testable import OCRKit

private let supported = ["en-US", "fr-FR", "zh-Hans", "zh-Hant", "ja-JP", "ko-KR"]

@Test(arguments: [nil, "", "xx-YY", "zh-Hant-TW"] as [String?])
func automaticOrUnsupportedPrimaryKeepsAutomaticDetection_E2(primary: String?) {
    #expect(TextRecognizer.recognitionLanguages(primary: primary, supported: supported) == nil)
}

@Test func primaryLanguageComesFirstFollowedByEnglish_E3() {
    #expect(TextRecognizer.recognitionLanguages(primary: "zh-Hant", supported: supported) == ["zh-Hant", "en-US"])
    #expect(TextRecognizer.recognitionLanguages(primary: "ja-JP", supported: supported) == ["ja-JP", "en-US"])
}

@Test func englishPrimaryIsNotRepeated_E3() {
    #expect(TextRecognizer.recognitionLanguages(primary: "en-US", supported: supported) == ["en-US"])
}

@Test func unknownSupportListKeepsTheStoredPrimary_E3() {
    #expect(TextRecognizer.recognitionLanguages(primary: "zh-Hant", supported: []) == ["zh-Hant", "en-US"])
}

@Test func supportedLanguagesComeFromVision() {
    #expect(TextRecognizer.supportedLanguages.contains("zh-Hant"))
    #expect(TextRecognizer.supportedLanguages.contains("en-US"))
}

@Test func fastFallbackFollowsExplicitLanguages_E6() {
    let fast = ["en-US", "fr-FR", "de-DE"]
    let chinese = TextRecognizer.fastFallbackLanguages(explicit: ["zh-Hant", "en-US"], preferred: ["en-US"])
    #expect(chinese == ["zh-Hant", "en-US"])
    #expect(!TextRecognizer.fastSupports(chinese, fastLanguages: fast))

    let english = TextRecognizer.fastFallbackLanguages(explicit: ["en-US"], preferred: ["zh-Hant-TW"])
    #expect(english == ["en-US"])
    #expect(TextRecognizer.fastSupports(english, fastLanguages: fast))
}

@Test func fastFallbackUsesPreferredLanguagesWhenAutomatic_E6() {
    #expect(TextRecognizer.fastFallbackLanguages(explicit: nil, preferred: ["zh-Hant-TW", "en-US"]) == ["zh-Hant-TW", "en-US"])
}

@Test func fastFallbackIgnoresPreferredLanguagesWhenLanguagesAreExplicit_E6() {
    let fast = ["en-US", "fr-FR", "de-DE"]
    #expect(!TextRecognizer.fastFallbackAllowed(explicit: ["zh-Hant", "en-US"], preferred: ["en-US"], fastLanguages: fast))
    #expect(TextRecognizer.fastFallbackAllowed(explicit: ["en-US"], preferred: ["zh-Hant-TW"], fastLanguages: fast))
    #expect(!TextRecognizer.fastFallbackAllowed(explicit: nil, preferred: ["zh-Hant-TW"], fastLanguages: fast))
    #expect(TextRecognizer.fastFallbackAllowed(explicit: nil, preferred: ["en-GB"], fastLanguages: fast))
}

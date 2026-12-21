import Testing
@testable import OCRKit

@Test func codeBracketsAndSemicolonBecomeHalfwidth_E7() {
    #expect(HalfwidthRestorer.restore("let user_id = req.headers（）.get（\"X-User-Id\"）；// 取得使用者編號")
        == "let user_id = req.headers().get(\"X-User-Id\");// 取得使用者編號")
}

@Test(arguments: [
    "請先執行 cargo build --release，再把 binary 複製到 /usr/local/bin。",
    "錯字（共529字）",
    "若API回傳 HTTP 429，代表",
    "（見附錄 A）",
    "函式 foo（）會回傳",
    "請先安裝 Xcode，",
    "我很喜歡 macOS！",
    "print（\"你好\"）；",
])
func chinesePunctuationStaysFullwidth_E8(line: String) {
    #expect(HalfwidthRestorer.restore(line) == line)
}

@Test func punctuationBetweenEnglishWordsInChineseIsAKnownLimitation_E8a() {
    #expect(HalfwidthRestorer.restore("支援 Swift，Kotlin 與 Rust") == "支援 Swift,Kotlin 與 Rust")
}

@Test func lineWithoutChineseNeedsEnglishOnOneSide_E9() {
    #expect(HalfwidthRestorer.restore("（optional）") == "(optional)")
    #expect(HalfwidthRestorer.restore("ＡＢＣ") == "ＡＢＣ")
}

@Test func squareAndCurlyBracketsPairLikeParentheses() {
    #expect(HalfwidthRestorer.restore("let a = ［1，2］") == "let a = [1,2]")
    #expect(HalfwidthRestorer.restore("map｛ x in x ｝") == "map{ x in x }")
    #expect(HalfwidthRestorer.restore("陣列［見下方 a］") == "陣列［見下方 a］")
}

@Test func ideographicSpaceIsSkippedLikeASpace() {
    #expect(HalfwidthRestorer.restore("a\u{3000}；\u{3000}b 註解") == "a\u{3000};\u{3000}b 註解")
}

@Test func cleanRestoresHalfwidthForEveryLanguageSetting() {
    for language in [nil, "zh-Hant", "en-US"] as [String?] {
        #expect(RecognizedTextCleanup.clean("f（x）；", primaryLanguage: language) == "f(x);")
    }
}

@Test func pairedSquareBracketsStayTogetherWhenOneEndFails() {
    #expect(HalfwidthRestorer.restore("取 arr［i］") == "取 arr［i］")
}

@Test func nestedAndUnpairedBrackets() {
    #expect(HalfwidthRestorer.restore("foo（（a））") == "foo((a))")
    #expect(HalfwidthRestorer.restore("a（b") == "a(b")
}

@Test func interleavedBracketsPairWithinTheirOwnKind() {
    // （ pairs with ）, ［ with ］; both pairs have a failing end, so nothing changes.
    #expect(HalfwidthRestorer.restore("見 f（a［0）］") == "見 f（a［0）］")
}

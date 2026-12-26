import Testing
@testable import OCRKit

/// R8: changes glyphs only, and never a character Traditional Chinese text already uses correctly.
struct SimplifiedConverterTests {
    private func convert(_ raw: String) -> String {
        SimplifiedConverter.traditional(raw)
    }

    @Test func simplifiedBecomesTraditionalAndTraditionalStays() {
        #expect(convert("刚才 复制 数据 价格 干净") == "剛才 複製 數據 價格 乾淨")
        let traditional = "干擾 皇后 范先生 公里 管制作業"
        #expect(convert(traditional) == traditional)
    }

    /// Big5 has these characters, so each one has to be listed or it stays simplified.
    @Test(
        arguments: """
            万萬 与與 么麼 价價 优優 体體 儿兒 党黨 厂廠 吨噸 听聽 坏壞 复復 宁寧 岭嶺 异異 怀懷 怜憐 惊驚 \
            扑撲 扰擾 据據 机機 极極 构構 柜櫃 气氣 洁潔 确確 离離 种種 网網 胜勝 虫蟲 蚕蠶 触觸 赶趕 适適 \
            荐薦 圣聖 蜡蠟
            """.split(separator: " ").map(String.init))
    func listedCharacterConvertsOnItsOwn(pair: String) {
        #expect(convert(String(pair.first!)) == String(pair.last!))
    }

    /// Traditional Chinese uses these too, and the system's whole-text conversion changes them.
    @Test func charactersTraditionalAlsoUsesStay() {
        let raw = "一只手錶 前仆後繼 占用 杰倫 恒春 晒太陽 丰采 并且 征求 家伙 采風"
        #expect(convert(raw) == raw)
    }

    /// Only direct neighbors of a surely-simplified character follow it, and they don't spread further.
    @Test func onlyDirectNeighborsFollow() {
        #expect(convert("头发") == "頭髮")
        #expect(convert("头 发") == "頭 發")
        #expect(convert("净 干") == "淨 干")
        #expect(convert("净干干") == "淨乾干")
    }

    @Test func lengthAndOtherCharactersAreKept() {
        let raw = "let x = \"复制\" 👩‍👩‍👧\r\n\te\u{301} 𠮷"
        #expect(convert(raw) == "let x = \"複製\" 👩‍👩‍👧\r\n\te\u{301} 𠮷")
    }
}

@Test func cleanConvertsSimplifiedForTraditionalChinese_E11() {
    #expect(RecognizedTextCleanup.clean("刚才 复制 数据 价格 干净", primaryLanguage: "zh-Hant") == "剛才 複製 數據 價格 乾淨")
    let traditional = "干擾 皇后 范先生 公里 管制作業"
    #expect(RecognizedTextCleanup.clean(traditional, primaryLanguage: "zh-Hant") == traditional)
}

@Test(arguments: [nil, "zh-Hans", "en-US", "yue-Hant"] as [String?])
func cleanKeepsSimplifiedForOtherLanguages_E12(language: String?) {
    #expect(RecognizedTextCleanup.clean("刚才 复制", primaryLanguage: language) == "刚才 复制")
}

@Test func cleanRestoresHalfwidthBeforeConverting_R9() {
    #expect(RecognizedTextCleanup.clean("f（x）； // 复制", primaryLanguage: "zh-Hant") == "f(x); // 複製")
}

@Test(arguments: [nil, ""] as [String?], ["zh-Hant", "zh-Hant-TW", "zh-TW", "zh-HK"])
func automaticCleansAsTraditionalWhenItIsTheFirstPreferredLanguage_E16(primary: String?, preferred: String) {
    #expect(RecognizedTextCleanup.language(primary: primary, preferredLanguages: [preferred, "en-US"]) == "zh-Hant")
}

@Test(arguments: [["en-US", "zh-Hant-TW"], ["zh-Hans-TW"], ["zh-CN"], ["ja-JP"], ["yue-Hant-HK"], []])
func automaticStaysAutomaticForOtherFirstLanguages_E16(preferred: [String]) {
    #expect(RecognizedTextCleanup.language(primary: nil, preferredLanguages: preferred) == nil)
}

@Test(arguments: ["zh-Hans", "en-US", "ja-JP", "zh-Hant"])
func chosenLanguageWinsOverPreferredLanguages_E16(primary: String) {
    #expect(RecognizedTextCleanup.language(primary: primary, preferredLanguages: ["zh-Hant-TW"]) == primary)
}

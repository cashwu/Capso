# 擷取文字的準確度：設計

任務見 [task 文件](../plans/archive/2026-12-21-ocr-text-accuracy.md)，用語見[術語表](glossary.md)，測試與驗證見 [tdd.md](../../tdd.md)。程式碼現況以 `419d44a` 為準。

## 1. 問題與成功條件

「擷取文字」的結果常常不能直接使用：中英混合的句子出現亂碼、程式碼的括號與分號變成全形、偶爾出現簡體字。使用者因此另外開發了 Glyphnip（本機 Ollama 辨識），希望 Capso 修好後就不必再用它。

成功條件：

1. 主要語言設為繁體中文時，中英混合文字與程式碼的辨識結果和原文一致（E1、E7）。
2. 繁體中文文章裡的全形標點、括號不被改掉（E8），R7 的已知限制除外（E8a）。
3. 辨識結果出現簡體字時，換成繁體字形，繁體文章本身不受影響（E11）。
4. 預熱後第一次擷取仍在 1 秒內完成（E15）。

### 原因

- Capso 呼叫 Vision 時一律自動偵測語言（`languages: nil`）。自動偵測對中英混合的句子常選錯語言：`text.png` 第一行變成 `‡15 cargo build - release • FIE binary EU`，程式碼註解變成 `// #*`（P1）。
- 設定頁原本有「主要語言」，但沒有接到辨識流程，上游已把介面註解掉（`OCRSettingsView` 的 TODO）。
- 指定 `zh-Hant` 後中文正確，但程式碼的 `()`、`;` 會變成全形 `（）`、`；`（P1）。
- 簡體字：自動偵測選到簡體中文時出現。指定 `zh-Hant` 後三張測試圖都沒有出現，但樣本少，保留繁體化作為保險。

## 2. 不做清單

| 項目 | 原因 |
|---|---|
| 表格模式（Markdown 表格） | `VNRecognizeTextRequest` 沒有表格結構；macOS 26 的 `RecognizeDocumentsRequest` 有，但單獨的數字格會漏掉、跨行儲存格會錯欄（P3），也需要新的擷取模式與介面。文字的問題修好後另案規劃 |
| 整合 Ollama 或 Glyphnip | 問題出在語言設定與後處理，Vision 本身在指定語言後已正確（P1）；Ollama 需要另外安裝並下載約 1.8 GB 的模型 |
| 翻譯、自動塗銷、標註文字偵測套用主要語言 | 會改變其他功能的結果，先在「擷取文字」驗證 |
| 預熱改用指定語言 | 用自動偵測預熱後，指定語言的辨識已在 0.2 秒內完成（P2） |
| 多選辨識語言 | 主要語言加英文已涵蓋使用者的情況；Vision 的語言順序會影響結果，多選要另外驗證 |
| 半形還原與繁體化各自的開關 | 繁體化依主要語言決定（R8），不要時選「簡體中文」等其他語言；半形還原只改緊鄰英數、不靠中日韓字元的全形符號（R7）。少兩個設定與翻譯 |
| 還原全形空白、「」、“” | 這些是中文標點；Vision 對程式碼的引號已輸出半形（P1） |
| 簡轉繁時換用語 | 只換字形，沿用 Glyphnip R15 |
| 調整排序、合併同一行的多段文字 | 不是這次的問題 |

## 3. 要做的內容

| 內容 | 對應 |
|---|---|
| 主要語言設定接到「擷取文字」，helper 也支援指定語言 | 條件 1、4 |
| 半形還原 | 條件 1、2 |
| 繁體化（移植 Glyphnip 的 `SimplifiedConverter` 與測試） | 條件 3 |
| 建置、安裝並實機驗收 | 使用者實際用到修正 |

### 行為規則

**辨識語言**

- **R1 設定**：設定頁「文字辨識」群組加入「主要語言」，選項是「自動」（預設）與 Vision `.accurate` 支援的語言。名稱用 `Locale.current.localizedString(forIdentifier:)` 顯示，繁體與簡體中文才分得出來。存下的值不在支援清單裡時視為「自動」，選單也顯示「自動」。拿不到支援清單時（Vision 回傳錯誤或空清單），照用存下的值，不悄悄退回自動偵測；選單除了「自動」也列出存下的值並選取它，畫面與實際辨識語言一致。
- **R2 辨識語言**：主要語言是「自動」時維持 Vision 自動偵測（現況）。選了語言 L 時，辨識語言依序是 `[L, "en-US"]`；L 是 `en-US` 時只有 `[L]`。只適用 Vision：PaddleOCR-VL 不收語言，主要語言只用在整理（[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R3）。
- **R3 適用範圍**：Instant OCR 與 Visual OCR（經 `OCRContent`）；辨識語言只在引擎是 Vision 時適用，整理（R7–R9）兩種引擎都適用。翻譯、自動塗銷、標註文字偵測維持自動偵測。
- **R4 helper**：helper 使用和主程序相同的辨識語言。現在 helper 遇到指定語言時直接失敗，改成支援。改用 helper 的條件不變，但不再區分自動偵測與指定語言。
- **R5 `.fast` 備援**：指定語言時，以辨識語言判斷 `.fast` 能不能讀，不看系統偏好語言。`zh-Hant` 不在 `.fast` 的支援清單內，所以不改用 `.fast`。
- **R6 預熱**：不變，仍用自動偵測（P2）。

**整理結果**

套用在辨識到的文字上，不套用在 QR 碼內容。Instant OCR 的剪貼簿與 Visual OCR 視窗顯示同一份整理後的文字。

- **R7 半形還原**：只處理 U+FF01–U+FF5E 的全形英數與符號（候選字元），每一段文字（Vision 的一行）各自判斷，以 Unicode scalar 為單位。
  - 找出候選字元左右兩側最近的字元，跳過空白（含全形空白 U+3000）與其他候選字元。字元分成三類：
    - 英數：U+0021–U+007E；
    - 中日韓：`properties.isIdeographic` 為真的字，以及平假名、片假名（含半形片假名 U+FF65–U+FF9F）、韓文、注音與 U+3001–U+303F 的中日韓標點；
    - 其他。
    沒有字元時視為「沒有」。
  - 該段含中日韓字元時，兩側都是英數才換；不含時，兩側都不是中日韓、而且至少一側是英數就換。換成對應的半形字元。原因：中文段落的行尾、句尾常是「英文字＋全形標點」，例如 `請先安裝 Xcode，`、`我很喜歡 macOS！`，不能改。
  - 成對的 `（）`、`［］`、`｛｝` 兩端都符合才一起換，有一端不符合就都不換，避免出現 `（見附錄 A)`。成對的意思是同一段文字中、同一種括號由內而外配對，中間夾著其他種類的括號不影響；沒有配對的照單一字元判斷。
  - 例子：`req.headers（）.get（"X-User-Id"）；// 取得使用者編號` 全部換；`binary，再把`、`錯字（共529字）`、`函式 foo（）會回傳`、`請先安裝 Xcode，` 不換。
  - 已知限制：中文段落裡兩側都是英文的標點會被換，例如 `支援 Swift，Kotlin 與 Rust` 變成 `Swift,Kotlin`，因為無法和程式碼裡的 `foo（a，b）` 區分。行尾沒有註解、字串含中文的程式碼不會換，例如 `print（"你好"）；`。找鄰居時一律跳過其他候選字元，所以同一段可能半形與全形混雜，例如 `print（"你好"）；x` 變成 `print（"你好"）;x`、`配列［0］＝1` 變成 `配列［0］=1`。
- **R8 繁體化**：主要語言是 `zh-Hant`，或主要語言是「自動」（沒有值或空字串）而使用者的第一個偏好語言是繁體中文（`zh-Hant`、`zh-TW`、`zh-HK` 等）時套用。偏好語言取 `Locale.preferredLanguages`，在 Capso 另外選了介面語言時，以該語言為第一個。「自動」只改變整理，交給 Vision 的語言仍是自動偵測（R2）。原因：PaddleOCR-VL 常把繁體字輸出成簡體，沒選主要語言的使用者也會遇到。代價：「自動」時擷取簡體中文也會換成繁體，要保留就把主要語言設成簡體中文（使用者選定）。已知限制：日文漢字也會被換（例如「会社の机」變「會社の機」），要保留就把主要語言設成日文。存下的語言不受 Vision 支援時，整理仍依存下的值，不當成「自動」。

  只換字形、不換用語。以系統的 `Simplified-Traditional` 轉換結果為對照，依序判斷每個字：
  1. Big5 沒有收錄的字，以及固定清單「万与么价优体儿党厂吨听坏复宁岭异怀怜惊扑扰据机极构柜气洁确离种网胜虫蚕触赶适荐圣蜡」中的字，採用轉換結果；
  2. 其他字只有緊鄰第 1 類已轉換的字時才採用，例如「复制」的「制」；
  3. 其餘不變，所以「管制作業」「干擾」「范先生」不受影響。轉換前後長度不同時整段不轉。
  緊鄰簡體字的姓氏仍可能誤轉，例如「请范先生」，接受這個限制（同 Glyphnip R15）。其他繁體語言（例如 `yue-Hant`）不套用，因為規則只在繁體中文文件上驗證過。
- **R9 順序**：先做半形還原，再做繁體化。
- **R10 其他行為不變**：排序、「保留換行」設定、QR 碼內容、URL 偵測、toast 文字、進度提示與「只採用最新一次」都不變，只是新的一次開始時也取消前一次的工作（[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R13，兩種引擎都適用）。引擎是 PaddleOCR-VL 時，提示與進度依[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R5–R11、R14。URL 偵測使用整理前的文字。剪貼簿去除重複的 QR 碼內容時，比對的是整理後的文字：內容是半形、印出來被讀成全形時現在能去重；內容本身含全形符號、印出來的被還原成半形時，或內容是簡體字、印出來的被繁體化時，會多出一份 QR 碼內容。

## 4. 模組與介面變更

| 模組 | 變更 |
|---|---|
| OCRKit `TextRecognizer.recognitionLanguages(primary:supported:)`（新增，新檔案） | `public static func recognitionLanguages(primary: String?, supported: [String]) -> [String]?`，實作 R1 的「不在支援清單視為自動」與 R2；`supported` 為空時照用 `primary`。另有 `public static var supportedLanguages: [String]`，回傳 Vision `.accurate` 的清單，失敗時為空。支援清單用參數傳入，測試不依賴 macOS 版本 |
| OCRKit `TextRecognizer.recognize` | 公開簽章不變。`.fast` 備援改看 internal 的 `fastFallbackAllowed(explicit:preferred:fastLanguages:)`：以 `fastFallbackLanguages(explicit:preferred:)` 選出語言（`explicit` 不是 `nil` 時用它，否則用系統偏好語言），再交給既有的 `fastSupports`（R5） |
| OCRKit `RecognizedTextCleanup`（新增，新檔案） | `public static func clean(_ text: String, primaryLanguage: String?) -> String`，依序呼叫 internal 的 `HalfwidthRestorer`（R7）與 `SimplifiedConverter`（R8）。`public static func language(primary: String?, preferredLanguages: [String]) -> String?` 決定整理用的語言（R8 的「自動」） |
| App `OCRContent.recognize` | 加上 `primaryLanguage: String?`，把辨識語言交給 `OCRProcessFallback.recognize`。整理由新的 `OCRContent.cleaned(_ regions: [TextRegion], primaryLanguage: String?) -> [TextRegion]` 負責，對 `merge` 的結果呼叫，跳過 `isQRCode` 的區域；測試直接對它驗證。`recognize` 與 `recognizeTable` 另有 `preferredLanguages: [String] = Locale.preferredLanguages`，只用來決定整理用的語言（R8） |
| App `OCRCoordinator` | Instant OCR 與 Visual OCR 傳入 `settings.ocrPrimaryLanguage` |
| App `OCRProcessFallback` | helper 多一個參數傳遞辨識語言（`auto` 或以逗號分隔），參數數量由 6 個改為 7 個。參數的組成與解析抽成 internal 函式，供往返測試。刪除 `explicitLanguagesUnsupported`（含 enum case）與說明 helper 不支援指定語言的註解 |
| App `OCRFallbackRouter` | 刪除 `automaticLanguages` 參數與對應的文件註解，指定語言時也記住「改用 helper」（R4） |
| App `OCRSettingsView` | 主要語言的 `Picker` 移到「文字辨識」群組，恢復 `loadSupportedLanguages()`，名稱改用 `localizedString(forIdentifier:)`，選取值經 `recognitionLanguages` 同一套判斷（不支援的值顯示「自動」）；刪除 TODO 註解 |
| `Localizable.xcstrings` | 沿用 `Primary Language`、`Auto-detect if unset`、`Auto`，補上缺少的 `tr` 翻譯 |

```swift
// OCRCoordinator
let primary = settings.ocrPrimaryLanguage
runner.run(on: screen, capture: { … }, recognize: { image in
    try await OCRContent.recognize(image: image, detectURLs: false, primaryLanguage: primary)
}, completion: { … })

// OCRContent
let languages = primaryLanguage == nil ? nil : TextRecognizer.recognitionLanguages(
    primary: primaryLanguage, supported: TextRecognizer.supportedLanguages)
let text = try await OCRProcessFallback.recognize(image: image, languages: languages, detectURLs: detectURLs)
return cleaned(merge(text: text, codes: codes), primaryLanguage: RecognizedTextCleanup.language(
    primary: primaryLanguage, preferredLanguages: preferredLanguages))

static func cleaned(_ regions: [TextRegion], primaryLanguage: String?) -> [TextRegion] {
    regions.map { region in
        region.isQRCode ? region : TextRegion(
            text: RecognizedTextCleanup.clean(region.text, primaryLanguage: primaryLanguage),
            boundingBox: region.boundingBox, confidence: region.confidence, isURL: region.isURL)
    }
}
```

- **落選：在 `TextRecognizer.recognize` 內整理文字**。自動塗銷與標註文字偵測也呼叫它，會改變它們的結果（R3）。
- **落選：整理放在 App**。半形還原與繁體化是純文字規則，放在 OCRKit 才能不開 app 就測試。
- **落選：指定語言時不使用 helper**。現況就是這樣，Vision 進入故障狀態後指定語言的擷取會一直失敗。
- **取捨**：`SimplifiedConverter` 從 Glyphnip 複製一份，不共用程式碼，換取兩個 repo 各自獨立。

### 受影響的消費者

| 消費者 | 處理 |
|---|---|
| `OCRCoordinator` 的 Instant OCR、Visual OCR | T1 傳入主要語言 |
| `TranslationCoordinator`、`AutoRedactor`、三處標註文字偵測 | 不改，仍以 `languages: nil` 呼叫 `OCRProcessFallback.recognize` |
| `OCRFallbackRoutingTests` | T1 依 R4 修改指定語言的案例 |
| `OCRProcessFallbackTests` | T1 新增指定語言的案例（目前沒有）：retry 收到同一組語言，以及 helper 參數的往返 |
| `OCROverlayView` | 不改，顯示整理後的 `region.text` |
| `PreferencesViewModel.ocrPrimaryLanguage`、`AppSettings.ocrPrimaryLanguage` | 沿用，鍵名不變 |
| `TextRecognizer.prewarm()` | 不改（R6） |

## 5. 驗收範例

| # | 前提與操作 | 預期 |
|---|---|---|
| E1 | 主要語言為繁體中文，擷取 Glyphnip `text.png` 的第一行「請先執行 cargo build --release，再把 binary 複製到 /usr/local/bin。」 | 得到同一句（Vision 可能少掉中英之間的空格，不算錯）。實機驗收，見 T4 |
| E2 | 主要語言為「自動」或存了不支援的值 | 辨識語言為 `nil`，和現況相同；選單顯示「自動」 |
| E3 | 主要語言分別為 `en-US`、`ja-JP`、`zh-Hant`；支援清單為空時主要語言為 `zh-Hant` | `["en-US"]`、`["ja-JP", "en-US"]`、`["zh-Hant", "en-US"]`；後者仍為 `["zh-Hant", "en-US"]` |
| E4 | 打開設定的主要語言選單 | 有「自動」，繁體與簡體中文名稱不同；選了之後下一次擷取就生效 |
| E5 | 指定語言時主程序丟出 `CRImageReaderError` | helper 以同一組語言辨識並回傳結果；之後的擷取直接用 helper |
| E6 | 主要語言 `zh-Hant`、`.accurate` 失敗；主要語言 `en-US`、`.accurate` 失敗 | 前者不改用 `.fast`，丟出原本的錯誤；後者改用 `.fast` |
| E7 | 半形還原 `let user_id = req.headers（）.get（"X-User-Id"）；// 取得使用者編號` | `let user_id = req.headers().get("X-User-Id");// 取得使用者編號` |
| E8 | 半形還原 `請先執行 cargo build --release，再把 binary 複製到 /usr/local/bin。`、`錯字（共529字）`、`若API回傳 HTTP 429，代表`、`（見附錄 A）`、`函式 foo（）會回傳`、`請先安裝 Xcode，`、`我很喜歡 macOS！`、`print（"你好"）；` | 都不變 |
| E8a | 半形還原 `支援 Swift，Kotlin 與 Rust` | 變成 `支援 Swift,Kotlin 與 Rust`（R7 的已知限制） |
| E9 | 半形還原單獨一段的 `（optional）`、`ＡＢＣ` | 前者變成 `(optional)`；後者兩側沒有英數，不變 |
| E10 | 圖中有 QR 碼，內容含全形字元或簡體字 | QR 碼內容原樣複製 |
| E11 | 主要語言 `zh-Hant`，辨識結果是「刚才 复制 数据 价格 干净」與「干擾 皇后 范先生 公里 管制作業」 | 前者變成「剛才 複製 數據 價格 乾淨」，後者不變 |
| E12 | 同 E11，主要語言為 `zh-Hans`，或為「自動」且第一個偏好語言不是繁體中文 | 原樣輸出 |
| E13 | Visual OCR 辨識 E7 的程式碼圖 | 視窗顯示的文字和 Instant OCR 複製的相同 |
| E14 | 實機：主要語言設為繁體中文，用 Instant OCR 框選畫面上的 Glyphnip `text.png`、`code.png` | 剪貼簿分別符合 E1 與 E7 的原文 |
| E15 | 實機：開啟 Capso 等 30 秒後，主要語言為繁體中文，擷取中文與英文 | 1 秒內出現結果 |
| E16 | 主要語言為「自動」，PaddleOCR-VL 輸出「资料夹同步」，偏好語言分別是 `["zh-Hant-TW"]` 與 `["en-US", "zh-Hant-TW"]` | 前者得到「資料夾同步」，後者原樣輸出；擷取表格相同。選了主要語言時不看偏好語言 |

## 6. 探針結果與待驗證

環境：Apple M2 Max、macOS 27.3（26C62）、2026-12-21。探針是 repo 外的命令列程式，不開視窗；測試圖來自 Glyphnip 的 `Tests/IntegrationTests/Fixtures`。

| # | 問題 | 結論 |
|---|---|---|
| P1 | 自動偵測與指定語言的差異 | 自動偵測：`text.png` 第一行變成亂碼，`code.png` 的中文註解變成 `// #*`。指定 `zh-Hant`、`en-US` 後三行中英文都正確，但程式碼變成 `req.headers（）.get（"X-User-Id"）；`；中文句子的「，」維持全形是對的。關閉語言修正（`usesLanguageCorrection`）結果相同 |
| P2 | 預熱是否涵蓋指定語言 | 新的程式身分以自動偵測預熱三組（29.6、22.8、26.0 秒）後，以 `zh-Hant`、`en-US` 辨識兩張測試圖分別用 0.22、0.10 秒，西里爾文 0.03 秒，沒有重新編譯 |
| P3 | 表格 | `VNRecognizeTextRequest` 把每一格拆成一行。`RecognizeDocumentsRequest` 有 5 欄的表格結構，但單獨的「0」「3」漏掉，跨兩行的儲存格會錯欄 |

Glyphnip 的相關依據：它的 P3（5 張圖共 529 字，Apple Vision 3 個錯字）與 P6（繁體化規則在約 31.6 萬字的繁體文件上沒有改錯任何字）。

待驗證：

- 指定 `zh-Hant` 後是否仍會出現簡體字。探針的三張圖與 T4 的四次擷取都沒有出現，R8 是保險，平常使用時再觀察。
- Vision 會不會輸出其他全形符號，例如 `＝`、`＂`。R7 已涵蓋整個區段；T4 只看到 `;` 被讀成冒號，平常使用時再觀察。
- 程式碼的字元誤讀（例如 `let` 讀成 `Iet`）不在本設計範圍，常出現時另案處理。

## 7. 順序

T1 主要語言 → T3 繁體化（需要 T1 的主要語言）。T2 半形還原和 T1 互不依賴。T1–T3 都完成後做 T4 安裝與實機驗收。

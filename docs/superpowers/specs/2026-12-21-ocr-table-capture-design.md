# 擷取表格：設計

任務見 [task 文件](../plans/archive/2026-12-21-ocr-table-capture.md)，用語見[術語表](glossary.md)，測試與驗證見 [tdd.md](../../tdd.md)。程式碼現況以 `c88c917` 為準，擷取文字的語言與整理規則見[擷取文字的準確度](2026-12-21-ocr-text-accuracy-design.md)（以下稱「文字準確度設計」）。

## 1. 問題與成功條件

使用者擷取表格時仍要開 Glyphnip。Capso 的「擷取文字」逐行輸出，表格的欄列結構會消失。

成功條件：

1. 框選只有表格的區域，剪貼簿得到欄列正確的 Markdown 表格（E1）。
2. 不需要另外安裝程式或下載模型。
3. 預熱後第一次擷取表格在 1 秒內完成（E12）。
4. 實際使用一段時間後，使用者能判斷 Vision 是否夠用，再決定要不要改用 PaddleOCR-VL（task T4、T5）。

### 依據

- macOS 26 起，Vision 的 `RecognizeDocumentsRequest` 會回傳表格結構，每一格有所在的列與欄範圍（`rowRange`、`columnRange`），合併儲存格也看得出來。
- 指定繁體中文＋英文時，Glyphnip 的 `table.png`（5×5）每一格都正確，0.43 秒完成；自動偵測語言時漏掉第 2 欄單獨的「0」「0」「3」（P1）。
- 文件辨識沿用文字辨識的模型：擷取文字的預熱完成後，第一次文件辨識只要 0.19 秒，不需要另外預熱（P3）。

## 2. 不做清單

| 項目 | 原因 |
|---|---|
| 輸出框選範圍內表格以外的文字 | 和 Glyphnip 一樣只框表格本身；文字用「擷取文字」 |
| 沒有表格時改成複製文字 | 使用者選的是擷取表格，結果不是表格時應該說明，而不是給另一種格式 |
| Visual OCR 與截圖卡片的表格辨識 | 先驗證 Instant 流程夠不夠用 |
| URL 自動化動作 | 其他自動化動作是上游的介面，等確定保留這個功能再加 |
| HTML 或 CSV 輸出 | Markdown 能直接貼進使用者常用的筆記與文件 |
| `OCRProcessFallback` 的 helper 重試 | helper 只支援文字辨識；文件辨識失敗時直接顯示錯誤 |
| 另外預熱文件辨識 | 擷取文字的預熱已涵蓋（P3） |
| macOS 15–25 的替代做法 | 沒有表格結構的 API；這台 Mac 是 macOS 27 |
| PaddleOCR-VL（Ollama） | 由 T4 的試用結果決定，要做時另寫設計（T5） |

## 3. 要做的內容

| 內容 | 對應 |
|---|---|
| OCRKit 的表格辨識與 Markdown 轉換 | 條件 1、2 |
| 選單項目、快捷鍵、進度提示與結果提示 | 條件 1、3 |
| 安裝並以真實表格試用、決定是否改用 PaddleOCR-VL | 條件 4 |

### 行為規則

**觸發與流程**

- **R1 觸發**：選單在「擷取文字（OCR）」下方加入「擷取表格」。快捷鍵 `captureTable` 預設不設定，在設定的快捷鍵頁可以錄製，選單打開時顯示目前的快捷鍵。macOS 26 以前的系統不產生這個選單項目，快捷鍵不作用，快捷鍵頁也不顯示這一列。
- **R2 框選**：和 Instant OCR 相同：第一次使用時先顯示 OCR 的介紹視窗（`ocrOnboardingShown`），框選畫面相同，按 Esc 取消時不顯示提示、不改剪貼簿。
- **R3 辨識語言**：和擷取文字相同，由 `TextRecognizer.recognitionLanguages(primary:supported:)` 以文字辨識的支援清單計算。`nil` 時讓 Vision 自動偵測；否則把每個代碼轉成 `Locale.Language` 交給 `textRecognitionOptions.recognitionLanguages`，並關閉自動偵測。Vision 不接受這組語言而丟出錯誤時，依 R10 顯示錯誤。只適用 Vision：PaddleOCR-VL 不收語言（[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R4）。
- **R4 進度與最新一次**：和擷取文字共用同一個 `OCRRequestRunner`：0.5 秒後仍沒有結果就顯示「正在辨識文字…」；新的擷取文字或擷取表格開始時，丟棄前一次的結果。「開始」和擷取文字相同，指完成框選；只開啟框選或按 Esc 取消，不影響前一次。新的一次開始時也取消前一次的工作；PaddleOCR-VL 啟動 Ollama 時立即顯示「正在啟動 Ollama…」（[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R13、R14）。

**轉換成 Markdown**

- **R5 欄列**：每個表格的欄數是所有儲存格欄範圍的最大值加一，列數同理（索引從 0 起算）。第一列當表頭，下面接分隔列。每一列的欄數相同，缺的格子留空。
- **R6 合併儲存格**：內容放在範圍左上角那一格，範圍內其他格留空。兩個儲存格的範圍重疊時，先出現的優先，後面的只填還空著的格子。「空著」指還沒有文字的格子，包括先前儲存格範圍內、不是左上角的格子，所以後面的儲存格仍可以把內容填進去。
- **R7 儲存格文字**：依序處理：
  1. 格內每一行各自以 `RecognizedTextCleanup.clean` 整理（半形還原與繁體化，文字準確度設計的 R7–R9）；
  2. 以一個空格連接各行；
  3. 去掉前後空白；
  4. 最後把 `|` 寫成 `\|`，所以半形還原產生的 `|` 也會被跳脫。
- **R8 多個表格**：依 Vision 回傳的順序輸出，中間空一行。
- **R9 沒有表格**：整理後每一格都是空白的表格不輸出。一個表格都沒有輸出時，提示「沒有偵測到表格」，不改剪貼簿。

**結果**

- **R10 結果**：剪貼簿寫入 Markdown 純文字，取代原內容，提示「已複製表格」。辨識失敗時提示錯誤，格式和擷取文字相同（`OCR: <原因>`），不改剪貼簿。新的提示文字一律以 `String(localized:)` 取得，才會套用翻譯。PaddleOCR-VL 的失敗提示、結果不完整的警告依[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R5–R11。
- **R11 其他行為不變**：Visual OCR、翻譯、預熱的結果與流程都不變，只是完成框選時會取消進行中的 Visual OCR（[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R13）；擷取文字依辨識引擎（[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R1）。

## 4. 模組與介面變更

| 模組 | 變更 |
|---|---|
| OCRKit `RecognizedTable`（新增，新檔案） | 不依賴 Vision 的表格模型，供轉換與測試使用 |
| OCRKit `TableRecognizer`（新增，新檔案，macOS 26） | 呼叫 `RecognizeDocumentsRequest`，把結果轉成 `[RecognizedTable]`。建立請求的部分抽成 internal 的 `request(languages:)`，供測試檢查語言設定 |
| OCRKit `MarkdownTable`（新增，新檔案） | R5–R9 的轉換，純函式 |
| App `OCRRequestRunner` | `run` 改成泛型，結果型別由呼叫端決定。這是本 fork 新增的檔案，不影響上游 |
| App `OCRContent` | 新增 `recognitionLanguages(primary:)`，擷取文字與擷取表格共用 R3 的辨識語言計算 |
| App `OCRCoordinator` | 新增 `startTableOCR()`，和 Instant OCR 共用框選與同一個 `runner`；新增 `deliverTable(_:to:)`，把轉換結果寫進剪貼簿並回傳要顯示的提示 |
| App `KeyboardShortcuts.Name.captureTable` | 新增名稱，預設不設定；加入 `allCapso` |
| App `AppDelegate` | 註冊快捷鍵（macOS 26 以後才呼叫 `startTableOCR`） |
| App `MenuBarItem`、`MenuBarController` | `MenuBarItem` 新增 `captureTable`，放在「工具」群組的擷取文字之後，可在設定中隱藏或調整順序；`MenuContent` 每次開啟選單時重建項目並帶上快捷鍵，macOS 26 以前不產生這個項目 |
| App `ShortcutSettingsView` | 新增快捷鍵列（macOS 26 以後） |
| `Localizable.xcstrings` | 新增「Capture Table」「Copied table」「No table detected」，補齊該檔已支援的所有語言 |

```swift
public struct RecognizedTable: Equatable, Sendable {
    public struct Cell: Equatable, Sendable {
        public let rows: ClosedRange<Int>
        public let columns: ClosedRange<Int>
        public let text: String          // 格內換行以 "\n" 保留，由 MarkdownTable 處理
    }
    public let cells: [Cell]
}

@available(macOS 26, *)
public enum TableRecognizer {
    /// `languages` 與 `TextRecognizer.recognize` 相同；`nil` 表示自動偵測
    public static func recognize(image: CGImage, languages: [String]?) async throws -> [RecognizedTable]
}

public enum MarkdownTable {
    /// 沒有可輸出的表格時回傳 nil（R9）
    public static func format(_ tables: [RecognizedTable], primaryLanguage: String?) -> String?
}

// OCRRequestRunner
func run<Value>(on screen: NSScreen?,
                capture: @escaping @MainActor () async throws -> CGImage,
                recognize: @escaping @MainActor (CGImage) async throws -> Value,
                completion: @escaping (Result<Value, any Error>) -> Void)

// OCRCoordinator
enum TableDelivery: Equatable { case copied, noTable }
static func deliverTable(_ markdown: String?, to pasteboard: NSPasteboard) -> TableDelivery
```

- **落選：在 App 直接呼叫 Vision**。轉換規則要能不開 app 就測試，而且 App 是薄殼。
- **落選：擷取表格用自己的 runner**。兩個 runner 會讓文字與表格的結果互相蓋掉剪貼簿，違反 R4。
- **取捨**：`RecognizedTable` 多一層轉換，換取 `MarkdownTable` 的測試不依賴 Vision 與 macOS 26。

### 受影響的消費者

| 消費者 | 處理 |
|---|---|
| `OCRCoordinator` 的 Instant OCR、Visual OCR | 改用泛型的 `run`，行為不變 |
| `OCRProgressTests` 等 `OCRRequestRunner` 的測試 | 呼叫端型別推導不變；需要時補上型別標註 |
| `SystemScreenshotShortcutsCard.capsoUsesAnySystemKey`（唯一使用 `allCapso` 的地方） | 加入 `captureTable` 後，判斷 Capso 是否用到 ⇧⌘3/4/5 時也會算到它 |
| `MenuBarItemsTests.testDefaultGroupsAndOrder` | 預設順序在 macOS 26 以後包含 `captureTable` |

## 5. 驗收範例

| # | 前提與操作 | 預期 |
|---|---|---|
| E1 | 實機：主要語言為繁體中文，擷取 Glyphnip 的 `table.png` | 5 欄 5 列的 Markdown 表格，表頭是「（空）、錯字（共529字）、每次耗時、記憶體、換行」，每格內容在對應欄位，格內換行變成空格 |
| E2 | 2×2 表格「名稱、數量／蘋果、3」 | 見下方 E2 輸出 |
| E3 | 表頭「項目」跨兩列、「成本」跨兩欄，第二列是「一月、二月」 | 每列 3 欄；第一列「項目、成本、空」，第二列「空、一月、二月」 |
| E4 | 三個儲存格，內容見下方 E4 輸入 | 見下方 E4 輸出 |
| E5 | 主要語言 `zh-Hant`，儲存格 `f（x）` 與「复制」 | `f(x)` 與「複製」 |
| E6 | 沒有表格；所有格子都是空白；兩個表格中一個全部空白 | 前兩者回傳 `nil`，App 提示「沒有偵測到表格」，剪貼簿不變；第三者只輸出非空白的表格 |
| E7 | 兩個表格 | 兩段 Markdown，中間空一行 |
| E8 | 擷取表格等待中，開始擷取文字 | 只採用擷取文字的結果 |
| E9 | 辨識丟出錯誤 | 提示 `OCR: <原因>`，剪貼簿不變 |
| E10 | 實機：選單 | 「擷取文字（OCR）」下方有「擷取表格」；在設定錄製快捷鍵後，選單顯示該快捷鍵，按下會開始框選 |
| E11 | 實機：框選時按 Esc | 沒有提示，剪貼簿不變 |
| E12 | 實機：開啟 Capso 等 90 秒後擷取表格（只適用 Vision；PaddleOCR-VL 見[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) E21） | 1 秒內出現結果 |
| E13 | 實機：使用者平常擷取 5 個以上的真實表格 | 記錄每個表格是否需要手動修正，作為 T4 的依據 |
| E14 | 主要語言 `zh-Hant` 時建立的文件辨識請求 | 辨識語言是 `zh-Hant`、`en-US`，自動偵測關閉；主要語言「自動」時自動偵測開啟 |

E2 輸出（實際字串）：

```text
| 名稱 | 數量 |
| --- | --- |
| 蘋果 | 3 |
```

E4 輸入（三格各自的內容；第二格是全形直線 U+FF5C，兩側英數；第三格含換行）：

```text
a|b
a｜b
第一行
第二行
```

E4 輸出（實際字串，三格各自的內容）：

```text
a\|b
a\|b
第一行 第二行
```

## 6. 探針結果與待驗證

環境：Apple M2 Max、macOS 27.3（26C62）、2026-12-21，repo 外的命令列程式，不開視窗。

| # | 問題 | 結論 |
|---|---|---|
| P1 | `RecognizeDocumentsRequest` 的表格品質 | Glyphnip `table.png`：自動偵測時 5×5 結構正確，但第 2 欄的「0」「0」「3」是空的；指定 `zh-Hant`、`en-US` 後 25 格全部正確。格內換行以 `\n` 回傳。行內程式碼「Spotting:」讀成「SSpotting：」 |
| P2 | 全新程式身分第一次文件辨識 | 54.1 秒，第二次 0.43 秒 |
| P3 | 文件辨識是否另有模型要編譯，編譯時會不會卡住擷取文字 | 新的程式身分先依擷取文字的方式預熱三組（37.3、25.4、30.1 秒），之後第一次文件辨識（文字圖）0.19 秒，期間送出的文字辨識 0.08 秒，接著辨識 `table.png` 0.42 秒；這三次都用自動偵測。P2 的第二次（0.43 秒）是在自動偵測編譯之後指定 `zh-Hant`、`en-US`，所以指定語言也不用另外編譯。P2 的 54 秒是文字模型的編譯 |

待驗證：

- 真實截圖的表格品質，例如沒有格線、斑馬紋、深色背景、跨欄表頭（E13，T3、T4）。

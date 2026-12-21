# 擷取文字的準確度：task 文件

規格以[設計文件](../../specs/2026-12-21-ocr-text-accuracy-design.md)為準（R＝規則、E＝驗收範例、P＝探針），用語見[術語表](../../specs/glossary.md)。

每個 task 做完時都要符合[完成條件](../../../tdd.md#6-完成條件)，並執行[驗證指令](../../../tdd.md#4-驗證指令)中的建置、`OCRKit` 測試與 app 測試。執行 app 測試前，先取得使用者同意，並由使用者結束正式版、備份資料（tdd.md §4、§5）。

- [x] **T1** 主要語言接到擷取文字
  - 狀態：已完成；必要。2026-12-21 `OCRKit` 測試（XCTest 30 個、Swift Testing 8 個）與 `CapsoTests`（562 個）全部通過；E5 的 4 個新測試先在修改前的程式上以預期原因失敗
  - 範圍：
    - [x] OCRKit 新增 `TextRecognizer.recognitionLanguages(primary:supported:)` 與 `supportedLanguages`（新檔案）
    - [x] `TextRecognizer.recognize` 指定語言時，以那組語言判斷 `.fast` 備援，判斷抽成 `fastFallbackLanguages(explicit:preferred:)` 與 `fastFallbackAllowed(explicit:preferred:fastLanguages:)`（R5）
    - [x] `OCRContent.recognize` 加上 `primaryLanguage`，`OCRCoordinator` 的 Instant OCR、Visual OCR 傳入 `settings.ocrPrimaryLanguage`
    - [x] helper 支援指定語言，參數的組成與解析抽成 internal 函式；`OCRFallbackRouter` 刪除 `automaticLanguages`；刪除 `explicitLanguagesUnsupported` 與相關註解（R4）
    - [x] 設定頁的主要語言移到「文字辨識」群組，名稱分得出繁簡，刪除 TODO 註解；`Localizable.xcstrings` 補上 `Primary Language`、`Auto-detect if unset` 的 `tr`
  - 不含：半形還原、繁體化、預熱，以及翻譯、自動塗銷、標註文字偵測的語言
  - 介面變更：設計第 4 節的 `recognitionLanguages(primary:supported:)`、`OCRContent.recognize`、`OCRProcessFallback`、`OCRFallbackRouter`、`OCRSettingsView`
  - 依賴：無
  - 驗收：R1–R6、E2、E3、E5、E6
  - 驗證層級：`OCRKit` 測試新增 E2、E3（注入支援清單）與 E6（對 `fastFallbackLanguages` 與 `fastFallbackAllowed`）。`CapsoTests` 修改 `OCRFallbackRoutingTests` 的指定語言案例，`OCRProcessFallbackTests` 新增 retry 收到同一組語言與 helper 參數往返的案例（E5）。E1 不寫成真實 Vision 測試：程式畫出的清晰文字在自動偵測下未必會錯，無法先以預期原因失敗，`swift test` 又是新的程式身分，每組模型要先編譯 20–30 秒；改由 T4 的 E14 實機驗收。E4 的選單由 T4 實機確認

- [x] **T2** 半形還原
  - 狀態：已完成；必要。2026-12-21 `OCRKit` 測試（XCTest 30 個、Swift Testing 18 個）與 `CapsoTests`（563 個）全部通過；E10 先在空殼上以預期原因失敗
  - 範圍：
    - [x] OCRKit 新增 `RecognizedTextCleanup` 與 internal 的 `HalfwidthRestorer`（新檔案）
    - [x] 新增 `OCRContent.cleaned(_:primaryLanguage:)`，`recognize` 對 merge 的結果呼叫，跳過 QR 碼區域
  - 不含：繁體化、全形空白與中文引號
  - 介面變更：設計第 4 節的 `RecognizedTextCleanup`、`OCRContent.cleaned`；T1 已完成時沿用 `OCRContent` 的 `primaryLanguage`，未完成時先不傳
  - 依賴：無
  - 驗收：R7、R9、R10、E7–E10、E8a
  - 驗證層級：`OCRKit` 測試新增 E7–E9、E8a。`CapsoTests` 對 `OCRContent.cleaned` 驗證 E10：輸入含全形字元的 QR 碼區域與一般文字區域，只有後者被整理。E13 由 T4 實機驗收

- [x] **T3** 繁體化
  - 狀態：已完成；必要。2026-12-21 `OCRKit` 測試（XCTest 30 個、Swift Testing 26 個）與 `CapsoTests`（564 個）全部通過；E10 的簡體字案例先在空殼上以預期原因失敗
  - 範圍：
    - [x] 由 Glyphnip `Sources/GlyphnipCore/SimplifiedConverter.swift` 移植 `SimplifiedConverter`，放在 OCRKit（新檔案）
    - [x] 以 Swift Testing 移植 Glyphnip `OutputFormatterTests` 裡繁體化的全部案例，包含固定清單逐字轉換與「繁體也使用的字不變」；Glyphnip 的 E5、E6 對應本設計的 E11、E12
    - [x] `RecognizedTextCleanup.clean` 在主要語言是 `zh-Hant` 時套用（R8、R9）
  - 不含：換用語、繁體化開關
  - 介面變更：無新增公開介面
  - 依賴：T1（主要語言）、T2（`RecognizedTextCleanup`）
  - 驗收：R8、R9、E10（簡體字部分）、E11、E12
  - 驗證層級：`OCRKit` 測試；`CapsoTests` 在 `OCRContent.cleaned` 的測試補上含簡體字的 QR 碼區域與一般文字區域，主要語言為 `zh-Hant` 時只有後者被轉換

- [x] **T4** 安裝到本機並實機驗收
  - 狀態：已完成；必要
  - 範圍：
    - [x] Claude 以[擷取文字首次等待的 T4 指令](2026-12-20-ocr-first-use-wait.md#t4-指令)的建置部分建置並簽章。安裝改成先把目前的自建版與資料備份到 `~/Applications-backup/capso-<日期>-<時間>`，再換上新版，不重設授權：這台 Mac 沒有官方版備份，照原指令會把自建版當成官方版備份；憑證相同，授權會保留
    - [x] 使用者開啟 Capso；憑證相同，不需要重新授權
    - [x] 依「實機步驟」驗收，把日期、環境與結果記在本文件
  - 不含：公證、發佈、改 bundle id
  - 介面變更：無
  - 依賴：T1–T3。開工條件：使用者在場
  - 驗收：E1、E4、E13、E14、E15，以及設計第 6 節的待驗證項目
  - 驗證層級：外部環境（使用者的 Mac），使用者操作，Claude 核對剪貼簿內容
  - 結果（2026-12-21，macOS 27.3（26C62），`06f27fa` 的 Release 建置）：
    - 安裝前 `ocrPrimaryLanguage` 沒有值；舊版與資料備份在 `~/Applications-backup/capso-20261221-1602`。
    - E4：使用者確認選單有「自動」，並選到「繁體中文」（設定存成 `zh-Hant`）；繁簡名稱是否分得出來不驗證（使用者決定）。使用者回報選「自動」時辨識不好，符合 P1。
    - E15：中文、英文的擷取都約 1 秒內出現結果（使用者目測）。
    - E1、E14 的 `text.png`：三行文字與全形標點都和原文相同，只少了部分中英之間的空格，依 E1 不算錯。
    - E7、E14 的 `code.png`（兩次）：括號與引號還原成半形，中文標點維持全形。和原文仍有差異，都是 Vision 讀錯：`let` 讀成 `Iet`，`;` 讀成冒號（剪貼簿是 `:`；探針時同一張圖讀成 `；`），`//` 與「後」前的空格時有時無。
    - E13：Visual OCR 視窗的文字和 Instant OCR 一樣是半形括號，使用者複製後 Claude 核對剪貼簿。
    - 待驗證：四次擷取都沒有出現簡體字；全形符號只看到上述的冒號。

## 實機步驟

1. 安裝前，Claude 用 `defaults read com.awesomemacapps.capso ocrPrimaryLanguage` 確認現有的值。上游以前開放過這個選單，已存的語言會在新版直接生效；有值時告訴使用者。
2. 使用者開啟 Capso 後等 30 秒，讓預熱完成。
3. **E4**：使用者打開設定的「文字辨識」，確認主要語言選單有「自動」、繁體與簡體中文分得出來，選「繁體中文」。
4. **E15**：使用者分別擷取一段中文與一段英文，1 秒內出現結果。
5. **E1、E14**：使用者用預覽程式打開 Glyphnip 的 `Tests/IntegrationTests/Fixtures/text.png` 與 `code.png`，分別以 Instant OCR 框選，每次完成後告訴 Claude，Claude 讀剪貼簿比對 E1、E7 的原文。
6. **E13**：使用者對 `code.png` 的截圖執行 Visual OCR，複製視窗中的程式碼那一行後告訴 Claude，Claude 比對和第 5 步的剪貼簿相同。
7. 使用者回報平常使用時是否仍出現簡體字或其他全形符號（設計第 6 節的待驗證項目）。

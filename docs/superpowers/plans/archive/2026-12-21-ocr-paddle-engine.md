# PaddleOCR-VL 辨識引擎：task 文件

規格以[設計文件](../../specs/2026-12-21-ocr-paddle-engine-design.md)為準（R＝規則、E＝驗收範例、P＝探針），用語見[術語表](../../specs/glossary.md)。承接[擷取表格](2026-12-21-ocr-table-capture.md)的 T5。

每個 task 做完時都要符合[完成條件](../../../tdd.md#6-完成條件)，並執行[驗證指令](../../../tdd.md#4-驗證指令)中適用的建置與測試。執行 app 測試前，先取得使用者同意，並由使用者結束正式版、備份資料（tdd.md §4、§5）。

真實 Ollama 測試：連 `127.0.0.1:11434`，沒有回應或缺模型時略過並在輸出註明原因，所以 CI 一律略過；本機的完成條件要在 Ollama 執行、模型已下載時跑過一次，結果記在回報。

- [x] **T1** OCRKit 的 Ollama 用戶端
  - 狀態：完成（2026-12-21）；必要
  - 範圍：
    - [x] SharedKit 新增 `OCREngine` 與 `AppSettings.ocrEngine`（R1 的儲存、預設與無效值）
    - [x] OCRKit 新增 `OllamaOCR` 與介面型別（新檔案）：辨識文字與表格（R3 的切行、R4 的 OTSL 轉換與分表、單欄、R5（含去掉沒寫完的標記）–R8、R10、R11、R13 的取消、R18）、`modelState`、`start`、`downloadModel`（R16）
    - [x] OCRKit 的 `Package.swift` 測試 target 加 `resources`；Glyphnip 的 `table.png`、`text.png`、`blank.png` 複製進測試資源
    - [x] tdd.md 加上真實 Ollama 測試的前提、略過條件與執行方式
    - [x] `OllamaOCR` 產生的失敗原因（R11 的 `OCR: <原因>` 會顯示）加進 `Localizable.xcstrings`，補齊 11 種語言
  - 不含：App 的流程、提示與設定頁；`OllamaLaunching` 的實作（App 的 `OllamaAppLauncher`，T2）
  - 介面變更：設計第 4 節的 `OCREngine`、`AppSettings.ocrEngine`、`OllamaOCR` 與其介面型別、OCRKit `Package.swift`
  - 依賴：無
  - 驗收：R1（儲存）、R3–R8、R10、R11、R13、R16、R18；E4–E8、E11、E14、E15，以及 E1、E2 的模型部分
  - 驗證層級：
    - `OCRKit` 測試，以測試內的本機 HTTP 伺服器代替 Ollama（同 Glyphnip 的 `FakeOllama`），以 internal init 縮短時間上限：E4–E8、E11、E14、E15、E1 的切行；R7 的啟動與等待就緒（假的 `OllamaLaunching`，含 `notInstalled` 與 30 秒逾時）；取消時連線關閉；R16 的進度、接續、串流錯誤與 60 秒停滯。
    - 真實串接層（本機 Ollama）：正向：`table.png` 的表格得到 P3 的 25 格（E2 的模型部分）；`text.png` 的 `Spotting:` 得到 P1 的三行（E1）；程式以等寬字型畫出的 2 欄表格（含 `clippy`、`cargo`、`gitleaks`）英文全對。負向：以不存在的模型名稱辨識得到 `modelMissing`（E11）；以不存在的模型名稱下載得到失敗與 Ollama 的原因（R16，不必下載 1.8 GB）；`blank.png` 的表格模式得到 `repetitive`（R6，Glyphnip P5）；`blank.png` 的文字模式得到空結果、不是 `repetitive`（E1、P5）。另加一張有跨欄表頭的圖，確認符合 R4（設計第 6 節待驗證）。
    - `SharedKit` 測試：`ocrEngine` 沒有值與無效值時是 `.paddleOCRVL`。

- [x] **T2** App 依引擎切換 Instant OCR 與擷取表格
  - 狀態：完成（2026-12-21）；必要
  - 範圍：
    - [x] `OllamaAppLauncher`（新檔案，bundle id 可傳入）
    - [x] `OCRContent`：`Engine`、`OCROutcome`、`recognize` 與 `recognizeTable`（R3 的整理、QR 碼合併與失敗優先）
    - [x] `OCRRequestRunner`：回報階段、帶階段的 `showProgress`、取消前一次（R13、R14）
    - [x] `OCRCoordinator`：`init(settings:ollama:)` 與 `AppDelegate` 建立共用的 `OllamaOCR`；`engine(for:ollama:)`；Visual OCR 固定 Vision；`notice(for:)`、`opensSettings(_:overlayOpen:)` 與不完整警告
    - [x] `Localizable.xcstrings` 新增提示並補齊 11 種語言
    - [x] 同步擷取表格設計 R3、R4、R10、R11、E12，首次等待設計 R3、R4、R6，文字準確度設計 R2、R3、R10，以及術語表（設計第 4 節「受影響的消費者」）
  - 不含：設定頁（T3）
  - 介面變更：設計第 4 節的 `OllamaAppLauncher`、`OCRContent`、`OCRRequestRunner`、`OCRCoordinator`、`AppDelegate` 建立 `OCRCoordinator` 處；消費者 `OCRProgressTests`、`TableCaptureTests`、`OCRContentTests`
  - 依賴：T1
  - 驗收：R1（流程）、R2、R3、R5–R14；E1、E9、E10、E12、E13、E16–E19，以及 E2、E3 的 App 部分
  - 驗證層級：
    - `CapsoTests`：以假的 `OllamaRecognizing` 驗 `OCRContent` 的 E1 整理與連接、E19、E12 的失敗優先、`isComplete`；`engine(for:ollama:)` 驗 R1 的對應；`notice(for:)` 驗 E10、E11、E14、E15 的提示文字與是否打開設定頁；`opensSettings(_:overlayOpen:)` 驗 E13；runner 驗 E16 的取消與舊回報、R14 的「正在啟動 Ollama…」立即顯示與切換；E17 既有測試全部通過；E18 把呼叫就失敗的假 `OllamaRecognizing` 傳給 `OCRCoordinator`，呼叫 `startVisualOCR`。
    - 真實串接層：`CapsoTests` 以真實 `OllamaOCR` 呼叫 `OCRContent.recognizeTable(engine: .paddleOCRVL)`（沒有回應時略過並註明）。正向：程式畫出、表頭是簡體「结果」的 2 欄表格，主要語言 `zh-Hant` 得到表頭「結果」的 Markdown。負向：程式畫出的單欄清單得到 `nil`（沒有表格）；`OllamaAppLauncher` 傳入不存在的 bundle id 時回報找不到 app（E10 的 launcher 部分）。這同時確認 app 內可以連 `127.0.0.1`（ATS 待驗證項目）。
    - E9 由 T4 實機確認；啟動與等待本身由 T1 驗證。E10 的「找不到 app」無法在使用者的 Mac 實機重現（不能移除 Ollama），以上面的 launcher 測試、`notice(for:)` 與 T1 的假 launcher 驗證。

- [x] **T3** 設定頁的引擎選項與模型區
  - 狀態：完成（2026-12-21）；必要
  - 範圍：
    - [x] `TextAndTranslationSettingsView`（檔案 `OCRSettingsView.swift`）加辨識引擎選項與說明（R1），`PreferencesViewModel` 加 `ocrEngine` 繫結
    - [x] `OllamaModelLibrary`（新檔案）與模型區（R15–R17），由 `AppDelegate` 持有，經 `PreferencesWindow`、`PreferencesView` 傳入
    - [x] `Localizable.xcstrings` 新增介面文字並補齊 11 種語言
  - 不含：刪除模型、自訂位址（不做清單）
  - 介面變更：設計第 4 節的 `OllamaModelLibrary`、`AppDelegate`、`PreferencesWindow`、`PreferencesView`、`PreferencesViewModel`、`TextAndTranslationSettingsView`
  - 依賴：T1、T2（共用 `OllamaAppLauncher`）
  - 驗收：R1（設定）、R15–R17；E20
  - 驗證層級：`CapsoTests` 對 `OllamaModelLibrary` 以 T1 的本機 HTTP 伺服器做法無法使用（internal init 不能從 App 呼叫），所以 `OllamaModelLibrary` 依賴一個 App 內的小協定（`modelState`、`start`、`downloadModel`，設計第 4 節），測試用假的實作驗 E20 的各狀態、重查時機與先後、取消後接續、失敗與離線模式。真實串接層只有正向：`OllamaModelLibrary` 接真實 `OllamaOCR` 查詢已下載的模型得到「已安裝」。負向不在真實串接層：缺模型與下載失敗需要不存在的模型名稱，只能經 OCRKit 的 internal init，已由 T1 的真實負向案例涵蓋；離線模式的判斷在 `OllamaModelLibrary` 內，不會走到 `OllamaOCR`。畫面由 T4 實機確認

- [x] **T4** 安裝並實機驗收
  - 狀態：完成（2026-12-21）；必要
  - 範圍：
    - [x] Claude 依[擷取文字準確度 T4](2026-12-21-ocr-text-accuracy.md) 的方式建置、備份並安裝（同一張憑證，不重設授權）
    - [x] 依「實機步驟」驗收，把日期、環境與結果記在本文件
  - 不含：公證、發佈
  - 介面變更：無
  - 依賴：T1–T3。開工條件：使用者在場
  - 驗收：E1 的實機抽查、E2、E3、E9、E20 的畫面、E21
  - 驗證層級：外部環境（使用者的 Mac），使用者操作，Claude 核對剪貼簿。E10（找不到 Ollama app）不在實機驗，原因見 T2
  - 結果（2026-12-21，macOS 27.3（26C62），`5c966f8` 的 Release 建置 1.4.1；舊版與資料備份在 `~/Applications-backup/capso-20261221-2243`；安裝前 `ocrEngine` 沒有值、`ocrPrimaryLanguage` 是 `zh-Hant`）：
    - 步驟 1：引擎顯示 PaddleOCR-VL、模型「已安裝」。
    - E21：卸載模型後第一次擷取表格，使用者目測 3–4 秒（Ollama 端 3.23 秒）；之後的擷取約 3 秒（3.34、2.82 秒）。比原預期的 1–2 秒慢：探針中同一張新圖第一次送 2.5–3 秒、重送 0.6 秒，實際每次擷取都是新圖。使用者決定把設計的成功條件 5 與 E21 改成約 3–4 秒。
    - E2：第一次是 5 欄 5 列，內容與原圖相同，含「用 Spotting: 提示詞時全對」；少了「共 529 字」「PaddleOCR-VL 1.5」中的空格。模型的原始輸出依圖的大小有時有、有時沒有這些空格（探針：寬 885、1106 有，1327 以上沒有），Capso 沒有刪空格。第二次擷取同一張圖時結構錯成 4 欄，第 1、2 欄合併（如 `PaddleOCR-VL01.5`）；把原圖放大 2 倍送兩次都是 5 欄，沒有存下實際截圖，無法重現。
    - E3：`ci-shot.png` 10 列 2 欄，`clippy`、`cargo`、`gitleaks` 正確，表頭「結果」（模型輸出「结果」）；「（只有警告）」還原成半形括號（既有的半形還原規則）。
    - E9：結束 Ollama 後擷取表格，Capso 以 `--fast-startup` 啟動 Ollama，依序顯示「正在啟動 Ollama…」與「正在辨識文字…」，各約 1–2 秒，全程約 3–4 秒，結果完整。
    - E20：結束 Ollama 後設定頁顯示「無法確認」、說明、「啟動 Ollama」與「下載 Ollama」；按「啟動 Ollama」後變成「已安裝」。
    - E1：Glyphnip `code.png` 三行 Instant OCR 與原文完全相同（`let`、`;` 都正確），Ollama 端 2.15 秒。
    - 決定（使用者，2026-12-21）：E2 算通過，E2 的預期改成允許空格差異；結構偶爾出錯記為設計第 6 節的已知限制。
    - E17 抽查：引擎切到 Vision 擷取 `table-shot.png`，沒有連 Ollama，結果是 Vision 的輸出（「全 對」、全形冒號）。

## 實機步驟（T4）

1. Claude 安裝後，使用者開啟 Capso，打開設定的「文字與翻譯」頁，確認辨識引擎是 PaddleOCR-VL、模型顯示「已安裝」。
2. **E21**：Claude 執行 `ollama stop hf.co/PaddlePaddle/PaddleOCR-VL-1.5-GGUF:latest` 卸載模型。使用者對 `table-shot.png` 擷取表格，目測時間；再擷取一次 `table-shot.png` 與 `ci-shot.png`（兩張圖由 Claude 提供路徑，不在 repo 裡）。
3. **E2、E3**：每次擷取後 Claude 讀剪貼簿核對。
4. **E9**：使用者從選單列結束 Ollama app 後擷取表格，確認先顯示「正在啟動 Ollama…」，之後出現結果。
5. **E20 畫面**：使用者結束 Ollama app，打開設定頁，確認顯示「無法確認」「啟動 Ollama」「下載 Ollama」；按「啟動 Ollama」後變成「已安裝」。
6. **E1**：使用者對一張程式碼或中英混排的圖做 Instant OCR，Claude 讀剪貼簿核對每一行。
7. 引擎切到 Vision，擷取表格一次，結果和 Vision 以前相同（E17 的實機抽查），再切回 PaddleOCR-VL。

# 擷取表格：task 文件

規格以[設計文件](../../specs/2026-12-21-ocr-table-capture-design.md)為準（R＝規則、E＝驗收範例、P＝探針），用語見[術語表](../../specs/glossary.md)。

每個 task 做完時都要符合[完成條件](../../../tdd.md#6-完成條件)，並執行[驗證指令](../../../tdd.md#4-驗證指令)中適用的建置與測試。執行 app 測試前，先取得使用者同意，並由使用者結束正式版、備份資料（tdd.md §4、§5）。

- [x] **T1** OCRKit 的表格辨識與 Markdown 轉換
  - 狀態：完成（2026-12-21）；必要
  - 範圍：
    - [x] 新增 `RecognizedTable`、`MarkdownTable`（新檔案）
    - [x] 新增 `TableRecognizer`（新檔案，macOS 26），含 internal 的 `request(languages:)`
  - 不含：App 的選單、快捷鍵與流程；主要語言的選擇（T2）
  - 介面變更：設計第 4 節的 `RecognizedTable`、`TableRecognizer`、`MarkdownTable`
  - 依賴：無
  - 驗收：R5–R9、E2–E7、E14
  - 驗證層級：`OCRKit` 測試。E2–E7 對 `MarkdownTable` 用手寫的 `RecognizedTable`，不依賴 Vision。E14 檢查 `request(languages:)` 的設定。`TableRecognizer.recognize` 以真實 Vision 測一個程式畫出的 2×2 格線表格，只驗證欄列數與文字；`swift test` 是新的程式身分，第一次約 1 分半（P3），遇到 `e5rtError` 時依 tdd.md 重跑並在回報說明。測試函式加上 `@available(macOS 26, *)`

- [x] **T2** App 的擷取表格流程
  - 狀態：完成（2026-12-21）；必要
  - 範圍：
    - [x] `OCRRequestRunner.run` 改成泛型，Instant OCR、Visual OCR 改用新版
    - [x] `OCRCoordinator.startTableOCR()` 與 `deliverTable(_:to:)`；辨識語言依 R3 由主要語言計算
    - [x] `KeyboardShortcuts.Name.captureTable` 加入 `allCapso`；選單項目與 `menuWillOpen` 的刷新、快捷鍵設定列、全域快捷鍵（R1）
    - [x] `Localizable.xcstrings` 新增 3 個字串並補齊所有語言；提示一律用 `String(localized:)`
  - 不含：Visual OCR 表格、URL 自動化動作、helper 重試
  - 介面變更：設計第 4 節的 `OCRRequestRunner`、`OCRCoordinator`、`KeyboardShortcuts.Name.captureTable`、`AppDelegate`、`MenuBarController`、`ShortcutSettingsView`
  - 依賴：T1
  - 驗收：R3、R4、R9–R11、E6（App 部分）、E8、E9；R1、R2 的程式在這裡完成，行為由 T3 的 E10、E11 驗證
  - 驗證層級：`CapsoTests`。E8、E9 用 `OCRRequestRunner` 的可控制替身，結果型別是 Markdown 字串；既有的 runner 測試都要通過。E9 的提示文字與剪貼簿不變、R3 的語言接線（`startTableOCR` 把主要語言交給 `TableRecognizer`）由 review 確認，語言接線另由 T3 的 E1 實機驗到。`deliverTable` 以自建名稱的 `NSPasteboard` 驗證 R9、R10。`startTableOCR` 和 Instant OCR 共用同一個 `runner`、走同一個介紹視窗入口，由 review 確認（使用者的介紹視窗早已看過，實機看不到）；選單與快捷鍵由 T3 實機確認

- [x] **T3** 安裝並實機驗收
  - 狀態：完成（2026-12-21）；必要
  - 範圍：
    - [x] Claude 依[擷取文字準確度 T4](2026-12-21-ocr-text-accuracy.md) 的方式建置、備份並安裝（同一張憑證，不重設授權）
    - [x] 依「實機步驟」驗收，把日期、環境與結果記在本文件
  - 不含：公證、發佈
  - 介面變更：無
  - 依賴：T1、T2。開工條件：使用者在場
  - 驗收：R1、R2、E1、E10、E11、E12
  - 驗證層級：外部環境（使用者的 Mac），使用者操作，Claude 核對剪貼簿
  - 結果（2026-12-21，macOS 27.3（26C62），`6ce75e8` 的 Release 建置，主要語言 `zh-Hant`）：
    - 舊版與資料備份在 `~/Applications-backup/capso-20261221-1832`；憑證相同，沒有重設授權。
    - E10、E11：使用者確認通過。
    - E12：使用者目測每次都在 1 秒內出現結果。
    - E1：擷取 4 次，5 列資料每次都正確，但有 3 次表頭的「記憶體」「換行」併成一格（`記憶體換行` 或 `記憶體 換行`），右邊多一個空白欄。輸出符合 Vision 把這格判成跨第 3–4 欄的合併儲存格（R6）。Claude 以使用者用 Capso 截下的同一範圍截圖跑探針，指定 `zh-Hant`、`en-US` 時 25 格全對，改 90 種框選邊界也沒有出現併欄，app 內實際辨識的影像有什麼不同沒有查明。使用者決定記為已知限制，列入 T4 的試用案例（案例 1）。
    - 已知誤讀：`Spotting:` 有時讀成 `SSpotting：`（同 P1）；格內換行依 R7 變成空格，所以中文會出現「全 對」。

- [x] **T4** 試用並決定是否改用 PaddleOCR-VL
  - 狀態：完成（2026-12-21）；必要
  - 範圍：
    - [x] 使用者平常擷取至少 5 個真實表格，遇到需要手動修正的表格時，保留截圖並告訴 Claude（只收集到 2 個；使用者看過和 Glyphnip 的比較後決定提早結束）
    - [x] Claude 把每個案例的問題記在本文件（例如漏字、錯欄、合併儲存格、沒有偵測到表格），需要時以同一張截圖和 Glyphnip 比較
    - [x] 使用者依記錄決定：Vision 夠用（T5 標為不做），或改用 PaddleOCR-VL（開始 T5）
  - 不含：修改程式。試用期間發現的 bug 另開 task
  - 介面變更：無
  - 依賴：T3
  - 驗收：E13；決定與原因記在本文件
  - 驗證層級：外部環境，使用者日常使用
  - 決定（2026-12-21，使用者）：改用 PaddleOCR-VL，開始 T5。原因：「試用案例（T4）」的兩個案例中，Vision 有表頭併欄與等寬字型英文誤讀，Glyphnip 的 PaddleOCR-VL 同一張截圖幾乎全對。T5 設計的前提：
    - 在設定加引擎選項，預設 PaddleOCR-VL；Ollama 不可用時的處理參考 Glyphnip
    - 擷取文字與擷取表格一起切換
    - 模型下載的方式和 Glyphnip 類似
    - 程式放在哪個 package 由 Claude 在設計中提出

- [x] **T5** PaddleOCR-VL 表格引擎（視 T4 決定）
  - 狀態：改由新計畫承接（2026-12-21）：設計見 [PaddleOCR-VL 辨識引擎設計](../../specs/2026-12-21-ocr-paddle-engine-design.md)，實作 task 見 [PaddleOCR-VL 辨識引擎 task 文件](../2026-12-21-ocr-paddle-engine.md)。下方範圍的決定都寫在該設計；本 task 不再有實作
  - 範圍：
    - [x] 先寫設計並取得使用者確認。至少要決定：
      - 和 Vision 的關係：取代、在設定中切換，或 Vision 沒有偵測到表格時才改用
      - Ollama 的連線、啟動與模型下載要搬多少 Glyphnip 的做法（Glyphnip 計畫 R3、R8–R12、R21、R22）
      - 程式放在哪個 package：AGENTS.md 不允許新增功能 package 之間的依賴；依賴 Ollama 這個外部程式屬於引入第三方，要先問使用者
      - 截圖會送到本機的 Ollama，只連 `127.0.0.1`
    - [x] 依設計拆出實作 task
  - 不含：在 T4 決定之前做任何實作
  - 介面變更：由 T5 的設計決定
  - 依賴：T4
  - 驗收：由 T5 的設計決定
  - 驗證層級：由 T5 的設計決定

## 實機步驟（T3）

1. Claude 安裝後，使用者開啟 Capso，等 90 秒讓預熱完成（macOS 更新後要重新編譯文字模型，約 1.5 分鐘）。
2. **E10**：使用者確認選單的「擷取文字（OCR）」下方有「擷取表格」；在設定的快捷鍵頁錄製一組快捷鍵，確認選單顯示該快捷鍵，按下會開始框選。
3. **E11**：使用者開始擷取表格後按 Esc，沒有提示。
4. **E12、E1**：使用者用預覽程式打開 Glyphnip 的 `Tests/IntegrationTests/Fixtures/table.png`，擷取表格，結果 1 秒內出現。完成後告訴 Claude，Claude 讀剪貼簿核對 E1。

## 試用案例（T4）

| # | 日期 | 表格 | 問題 | 備註 |
|---|---|---|---|---|
| 1 | 2026-12-21 | Glyphnip `table.png`（深色背景、有格線） | 表頭兩格偶爾併成一格（4 次中 3 次），右邊多一個空白欄 | 見 T3 結果；用截圖檔無法重現。Glyphnip（PaddleOCR-VL）擷取同一張：25 格全對，`Spotting:` 也正確 |
| 2 | 2026-12-21 | 使用者的 CI 結果表（淺色背景、橫線，第一欄與英文是等寬程式碼字型） | 欄列正確；英文誤讀：`clippy`→`cLippy`、`cargo`→`carso`、`gitleaks`→`sitleaks`、`edge`→`edse`（擷取時），`cluster 的` 漏字 | 探針比較：自動偵測時英文大多正確，但中文幾乎全錯（「通過」讀成 `B`、`E`、`3830`），所以指定 `zh-Hant` 仍較好。Glyphnip（PaddleOCR-VL）擷取同一張：10 列全對，只有 `sqlx prepare --check` 多了一個空格（`-- check`） |

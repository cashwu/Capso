# 術語表

| 術語 | 定義 | 程式碼名稱 | 備註 |
|---|---|---|---|
| 系統分享 | 把圖片檔交給 macOS 分享面板，由使用者選擇 AirDrop、訊息等目的地 | `SystemShareButton`、`SystemShareSession`、`.systemShare` | 程式碼一律用 `systemShare` 開頭，單用 `share` 的既有名稱指雲端分享；介面文字顯示「分享」 |
| 雲端分享 | 上傳到使用者設定的雲端空間並取得公開連結 | `ShareCoordinator`、`ShareKit`、`sharingAvailable` | 既有功能（Cloud Share） |
| 分享面板 | macOS 列出分享目的地的系統介面 | `SystemSharePicker`、`NSSharingServicePicker` | 不叫分享選單 |
| 截圖卡片 | 截圖後出現在螢幕角落的浮動視窗 | `QuickAccessWindow`、`QuickAccessView` | 既有功能（Quick Access，快速存取）；錄影的是 `RecordingPreviewWindow`，不同 |
| 分享檔 | 為系統分享產生、已交給分享面板的暫存圖片檔 | `systemShareFiles` | 格式與拖曳檔（`dragFileURL`）相同，但交出後不隨來源刪除。歷史的存放在獨立目錄 `SystemShareFiles`，卡片的和拖曳檔同目錄 |
| 自動關閉 | 截圖卡片在設定秒數後自行關閉 | `quickAccessAutoClose`、`isAutoDismissHeld` | 程式內部也稱 auto-dismiss |
| 擷取文字 | 框選畫面後辨識文字，包含 Instant OCR 與 Visual OCR | `OCRCoordinator` | 選單為「擷取文字（OCR）」；Instant OCR 依辨識引擎，Visual OCR 一律 Vision |
| Instant OCR | 框選後直接把文字複製到剪貼簿 | `startInstantOCR` | |
| Visual OCR | 對既有截圖辨識，以視窗顯示各段文字 | `startVisualOCR` | |
| 模型組 | Vision 依文字種類載入的一組模型：中日文（含文字偵測）、英文、其他（例如阿拉伯文） | 無（系統內部） | 由探針觀察得出，Apple 沒有公開文件 |
| 編譯 | Vision 第一次使用某個模型組時，為目前的 app 與 macOS build 產生可執行模型，約 20–28 秒 | 無（系統內部） | 不指編譯 Capso |
| 模型快取 | 編譯結果的存放處，依 bundle id 與 macOS build 區分 | `~/Library/Caches/<bundle id>/com.apple.e5rt.e5bundlecache` | 系統另有一份共用快取，只刪這裡時重新編譯約 3 秒 |
| 預熱 | 在 helper 程序先用到每個模型組，讓編譯在背景完成 | `OCRPrewarmer`、`TextRecognizer.prewarm()` | |
| helper | `OCRProcessFallback` 啟動的另一個 Capso 程序，用於 Vision 失敗後重試與預熱 | `--capso-ocr-helper`、`--capso-ocr-prewarm` | |
| 進度提示 | 辨識超過 0.5 秒時顯示的 toast | `ToastWindow.showProgress`（建立視窗）、`OCRRequestRunner`（決定何時顯示） | 文字為「正在辨識文字…」 |
| 只採用最新一次 | 新的一次開始（Instant OCR／擷取表格完成框選、Visual OCR 開始辨識）後，丟棄前一次的結果並取消它的請求 | `OCRRequestRunner.run` | |
| 主要語言 | 使用者在設定指定的辨識語言，「自動」表示由 Vision 自動偵測，整理時依偏好語言決定是否繁體化 | `ocrPrimaryLanguage` | 套用在擷取文字與擷取表格；PaddleOCR-VL 只用在整理（半形還原、繁體化） |
| 辨識語言 | 交給 Vision 的語言清單：主要語言加上英文；主要語言是英文時只有英文 | `TextRecognizer.recognitionLanguages(primary:supported:)` | 主要語言是「自動」時為 `nil`；只適用 Vision |
| 半形還原 | 把緊鄰英數、不靠中日韓字元的全形符號換成半形 | `HalfwidthRestorer` | 由 `RecognizedTextCleanup` 呼叫 |
| 繁體化 | 把辨識結果中的簡體字換成繁體字形，不換用語 | `SimplifiedConverter` | 移植自 Glyphnip；主要語言是繁體中文，或「自動」且第一個偏好語言是繁體中文時套用 |
| 擷取表格 | 框選畫面上的表格，以 Markdown 表格複製到剪貼簿 | `OCRCoordinator.startTableOCR`、`captureTable` | 選單為「擷取表格」；只支援 macOS 26 以後 |
| 文件辨識 | Vision 辨識整份文件結構（段落、表格）的功能 | `RecognizeDocumentsRequest`、`TableRecognizer` | 沿用文字辨識的模型，擷取文字的預熱已涵蓋 |
| 辨識引擎 | Instant OCR 與擷取表格用來辨識的方式：PaddleOCR-VL 或 Vision | `OCREngine`、`AppSettings.ocrEngine`、`OCRContent.Engine` | 預設 PaddleOCR-VL；Visual OCR 等其他功能一律 Vision |
| PaddleOCR-VL | 在本機 Ollama 執行的 OCR 模型，Ollama 名稱 `hf.co/PaddlePaddle/PaddleOCR-VL-1.8-GGUF:latest` | `OllamaOCR`、`OllamaOCR.displayName` | 介面顯示「PaddleOCR-VL 1.8」；Ollama 名稱只用在請求，不顯示 |
| Ollama | 在本機執行模型的第三方程式，Capso 只連 `127.0.0.1:11434` | `OllamaOCR`、`OllamaRecognizing` | 使用者自行安裝 |
| 啟動 Ollama | 連不上 Ollama 時在背景開啟 Ollama app 並等待就緒 | `OllamaLaunching`、`OllamaAppLauncher`、`OllamaPhase` | 最多等 30 秒 |
| 儲存格標記 | PaddleOCR-VL 表格輸出的 OTSL 標記：`<fcel>`、`<ecel>`、`<lcel>`、`<ucel>`、`<xcel>`、`<nl>` | `OTSLTableParser`（OCRKit 內部） | 不叫 HTML 表格 |
| 不完整結果 | 輸出到上限或時間上限時已有的內容，照樣複製並警告「結果可能不完整」 | `OllamaResult.isComplete`、`OCROutcome.isComplete` | Vision 一律完整 |
| 重複輸出 | 模型不斷輸出同一段內容，達門檻即停止並失敗 | `OllamaOCRError.repetitive` | 門檻同 Glyphnip R12 |
| 模型區 | 設定「文字與翻譯」頁「文字辨識」群組內，顯示 PaddleOCR-VL 狀態、下載與進度的區塊 | `OllamaModelLibrary`、`OllamaModelState`、`OllamaModelProviding` | 由 `AppDelegate` 持有；`OllamaModelProviding` 是它依賴的 App 內協定，`OllamaOCR` 符合，測試以假的實作代替 |
| OCR 提示 | 擷取失敗時顯示的訊息，以及是否打開設定頁 | `OCRNotice`、`OCRCoordinator.notice(for:)`、`OCRCoordinator.opensSettings(_:overlayOpen:)` | 不完整結果的警告由 `OCROutcome.isComplete` 決定 |
| 項目卡片 | 歷史視窗中代表一張截圖、一段錄影或一頁 PDF 的卡片 | `HistoryItemView` | 和「截圖卡片」（Quick Access）不同 |
| PDF 集合卡片 | 歷史視窗中代表一個 PDF 集合的卡片 | `HistoryCollectionCard` | 打開後的每一頁是項目卡片 |
| 資訊列 | 卡片圖片下方顯示名稱、時間與尺寸（或頁數）的區域 | `HistoryCardFooter` 的 `info` | |
| 工具列 | 游標在卡片上時，取代資訊列的一排操作圖示 | `HistoryCardFooter` 的 `toolbar`、`HistoryItemActions`、`HistoryToolbarCell`（一格） | 和歷史視窗頂列的分享圖示（`HistorySelectionShareButton`）、截圖卡片的工具列（`QuickAccessView.toolbar`）不同 |
| 預覽 | 在截圖歷史按空白鍵開啟的 macOS Quick Look 視窗 | `HistoryQuickLook`、`HistoryQuickLookPanel`、`QLPreviewPanel` | 一次只顯示一個項目。不指錄影完成後的 `RecordingPreviewWindow`，也不指卡片預覽 |
| 卡片預覽 | 在截圖卡片按空白鍵或點兩下，放大顯示該張截圖的視窗 | `QuickAccessPreviewWindow`、`openQuickAccessPreview` | 只有取得鍵盤焦點的卡片會收到空白鍵；再按一次關閉 |
| 預覽項目 | 預覽目前要顯示的那一個歷史項目 | `HistoryQuickLook.previewID` | |
| 基準項目 | 縮圖格中方向鍵移動與 ⇧ 選取的起點，通常是最後點選的項目 | `anchorID` | 可能已被 ⌘ 點掉而不在選取中 |

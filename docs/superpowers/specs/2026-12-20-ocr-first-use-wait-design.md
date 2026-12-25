# 擷取文字首次等待：設計

任務見 [task 文件](../plans/archive/2026-12-20-ocr-first-use-wait.md)，用語見[術語表](glossary.md)，測試與驗證見 [tdd.md](../../tdd.md)。程式碼現況以上游 `v1.4.0`（`90ed6fd`）為準。

## 1. 問題與成功條件

macOS 更新後，或第一次遇到某類文字時，「擷取文字」要等 20–50 秒，期間沒有任何提示，看起來像沒反應。

實際案例：2026-12-19 09:44:13 出現框選視窗，09:44:46 才辨識完，其中約 27 秒在編譯第三組模型（P7）。期望：1 秒內有結果；做不到時，1 秒內看得到「正在辨識文字…」。

成功條件（使用者已確認）：

1. 預熱完成後，中文、英文與其他文字的第一次擷取都在 1 秒內有結果。
2. 還沒預熱完就擷取時，1 秒內看得到進度提示，並持續到有結果。

### 原因

- Vision 為每個 app 身分、每個 macOS build 編譯辨識模型，依文字種類分成三個模型組，第一次用到才編譯（P1）。平常的辨識只要 0.05–0.5 秒。
- 編譯期間，同一程序的所有辨識都會等待，包含 `.fast` 與已編譯好的模型組（P4、P6）。
- `OCRProcessFallback.shouldSkipPrewarm` 在 macOS 27 停用預熱；`TextRecognizer.prewarm()` 又用空白圖，只會編譯到中日文組。
- `OCRCoordinator` 的 Instant OCR 與 Visual OCR 等待時都沒有提示。

## 2. 不做清單

| 項目 | 原因 |
|---|---|
| 改用 CPU、GPU 避開編譯 | 一樣要編譯（P3） |
| 改用 Ollama 或整合 Glyphnip | 已編譯的 Vision 0.5 秒內完成，問題在首次編譯 |
| 固定辨識語言，略過第三組模型 | 會改變其他語言的結果 |
| 逾時與取消 | Vision 的 `perform` 無法中斷；編譯途中放棄，下次仍要等 |
| 說明「系統更新後首次較久」的文案、進度百分比 | 成功條件只要求看得到辨識中；預熱後很少出現 |
| 耗時記錄、診斷介面 | 使用者確認問題就是首次等待 |
| 改良 `OCRFallbackRouter` 與 helper | 觸發它的故障可由 P5 解釋，本次設計不會製造這個條件；保留作為備援 |
| 自動塗銷、標註文字偵測、翻譯的提示 | 會受惠於預熱。翻譯已有「正在辨識文字…」視窗，其餘不是「擷取文字」 |
| 送 PR 給上游、安裝腳本 | 使用者選擇只改 fork 自用；安裝步驟寫在任務 T4 |

## 3. 要做的內容

| 內容 | 對應 |
|---|---|
| 預熱改用上游的 `OCRPrewarmer`：在 helper 程序預熱中日文與英文組，再於背景預熱其他文字組 | 條件 1 |
| Instant OCR、Visual OCR 的進度提示 | 條件 2 |
| 只採用最新一次（使用者選定） | 等待時重複擷取，剪貼簿不會留下較早的結果 |
| 同步上游、建置並安裝 | 使用者實際用到修正 |

### 行為規則

- **R1 預熱**：沿用上游的 `OCRPrewarmer`（使用者在合併上游時選定，取代 fork 原本的主程序預熱）。用過擷取文字或翻譯後，啟動時在 helper 程序依序預熱中日文與英文組；成功後記下 macOS build（`ocrPrewarmSystemBuild`），同一個 build 不再預熱。成功後另開 helper 在背景用阿拉伯文與天城文樣本預熱其他文字組，沒有辨識會等它：Vision 偶爾會把圖示認成這些文字，會觸發該組編譯（P7）。單元測試的 host 在 `AppDelegate` 提早返回，不預熱。開啟框選時，距上次成功超過 60 秒就再預熱一次：這個 build 還沒預熱過時用 helper，否則在主程序執行。
- **R2 避免同時編譯**：`.accurate` 辨識在 helper 預熱完成前會等待，主程序不會和 helper 同時編譯（P5）。helper 失敗時記錄次數並在 60 秒後重試，不顯示訊息。QR 碼偵測不再預熱，P11 的約 1 秒延遲可能在第一次擷取時出現。
- **R3 進度提示**：Instant OCR 從框選完成、Visual OCR 從開始辨識起算，0.5 秒後仍沒有結果，就在該螢幕顯示「正在辨識文字…」，持續到成功、沒有文字或失敗，再由原有的結果畫面取代。0.5 秒內完成時不顯示。Instant OCR 在截圖完成前不顯示；截圖超過 0.5 秒時，完成後立即顯示。PaddleOCR-VL 啟動 Ollama 時例外：立即顯示「正在啟動 Ollama…」（[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R14）。
- **R3a 進度提示不干擾擷取**：不會出現在任何截圖或錄影中，不接收點擊，收起時立即消失、沒有淡出。
- **R4 只採用最新一次**：Instant OCR 與 Visual OCR 共用。新的一次開始（Instant OCR 完成框選、Visual OCR 開始辨識）時，立即收起前一次的進度提示；前一次之後的成功、沒有文字或失敗都丟棄，不寫剪貼簿、不顯示。只有開啟框選或按 Esc 取消，不影響前一次。新的一次開始時也取消前一次的工作（[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md) R13）。
- **R5 全螢幕**：其他 app 全螢幕時，`ToastWindow` 的進度提示與結果訊息都看得到。
- **R6 其他行為不變**：結果文字、剪貼簿內容、錯誤訊息、`OCRProcessFallback` 的重試條件都不變。引擎是 PaddleOCR-VL 時，結果與提示依[PaddleOCR-VL 辨識引擎設計](2026-12-21-ocr-paddle-engine-design.md)。

## 4. 模組與介面變更

| 模組 | 變更 |
|---|---|
| OCRKit `TextRecognizer.prewarm()`、`prewarmOtherScripts()` | 沿用上游：回傳中日文與英文組是否成功；另一個方法預熱其他文字組 |
| App `OCRPrewarmer`（上游） | 決定何時在 helper 預熱，並讓 `OCRProcessFallback.recognize` 的 `.accurate` 辨識等待 helper（R1、R2） |
| App `ToastWindow` | `show(autoDismissAfter:)` 的參數改為 `TimeInterval?`，預設仍是 1.5；`nil` 表示不自動關閉。`collectionBehavior` 加上 `.fullScreenAuxiliary`（R5），和框選視窗相同。訊息文字改為可讀取的 `message`，供測試分辨是哪個提示 |
| App `ToastWindow.showProgress(message:screen:)`（新增 static 方法） | 建立、顯示並回傳進度提示，不自動關閉；設定 `sharingType = .none`、`ignoresMouseEvents = true`、`animationBehavior = .none`（R3a）。呼叫端用 `orderOut` 收起。設定集中在這裡，呼叫端不會漏掉 |
| App `OCRRequestRunner`（新增，internal） | 見下 |

`OCRRequestRunner` 藏住三件事：哪一次是最新、何時顯示進度提示、何時收起。呼叫端只提供工作與結果處理。

```swift
// OCRCoordinator 持有一個 runner（@Observable 的 class 內，lazy 屬性要標 @ObservationIgnored）
@ObservationIgnored private lazy var runner = OCRRequestRunner(
    showProgress: { [weak self] screen in self?.showProgressToast(screen: screen) },
    hideProgress: { [weak self] in self?.hideProgressToast() }
)

// Instant OCR：截圖與辨識都算在同一次
runner.run(on: screen, capture: {
    try await ScreenCaptureManager.captureArea(rect: screenRect, displayID: displayID).image
}, recognize: {
    try await OCRContent.recognize(image: $0, detectURLs: false)
}, completion: { result in /* 原有的複製與 toast */ })

// Visual OCR：圖片已經有了
runner.run(on: anchorScreen, capture: { image }, recognize: {
    try await OCRContent.recognize(image: $0, detectURLs: detectLinks)
}, completion: { result in /* 原有的 overlay 與 toast */ })
```

```swift
@MainActor
final class OCRRequestRunner {
    init(progressDelay: Duration = .milliseconds(500),
         showProgress: @escaping (NSScreen?) -> Void,
         hideProgress: @escaping () -> Void)

    /// completion 在 main actor 上最多呼叫一次；被較新的 run 取代時不呼叫。
    /// capture 完成前不顯示進度提示，避免提示被截進圖片。
    func run(on screen: NSScreen?,
             capture: @escaping @MainActor () async throws -> CGImage,
             recognize: @escaping @MainActor (CGImage) async throws -> [TextRegion],
             completion: @escaping (Result<[TextRegion], any Error>) -> Void)
}
```

- **落選：在 `OCRCoordinator` 兩個方法內各自比對 `TranslationRequestGeneration`**。計時、收起與比對要在兩處各寫一次，而且要開真的視窗才能測。
- **落選：把進度與最新判斷放進 `OCRProcessFallback`**。標註與自動塗銷也呼叫它，會互相取代。
- **取捨**：接受多一個小型別，換取不開視窗就能測 R3、R4。

### 受影響的消費者

| 消費者 | 處理 |
|---|---|
| `AppDelegate`（預熱） | T2 改 |
| `OCRKitTests.testPrewarmCompletes` | 已由上游的 `testPrewarmRecognizesChineseAndEnglish` 取代；E1、E3 的測試隨 fork 的預熱一起移除，改由上游的 `OCRPrewarmerTests` 涵蓋 R1、R2 |
| `OCRCoordinator` 的 Instant OCR、Visual OCR | T3 改 |
| `CaptureCoordinator`、`TranslationCoordinator`、`AutoRedactor` 的 `ToastWindow.show()` | 不改，沿用預設值；一併適用 R5 |
| `CaptureCoordinator` 呼叫 `startVisualOCR` 的三處 | 不改，簽章不變 |
| `OCRContent`、`OCRProcessFallback.recognize`、`AutoRedactor`、三處標註文字偵測、`TranslationCoordinator` | 不改。預熱期間仍會等待，和現況相同 |
| `Localizable.xcstrings` 的 `Recognizing text…` | 沿用既有 key，繁中為「正在辨識文字…」 |
| Vision 的模型快取 | 由系統管理，沿用同一個 bundle id，不需轉移 |

## 5. 驗收範例

| # | 前提與操作 | 預期 |
|---|---|---|
| E1 | 辨識 `prewarm()` 使用的三張圖 | 分別含有可辨識的漢字、拉丁字母、阿拉伯字母。是否真的編譯到三個模型組由 E2 證明 |
| E2 | 全新 app 身分，`prewarm()` 完成後，依序辨識和預熱用圖不同的中文、英文、阿拉伯文圖各一次 | 每次 ≤ 1 秒。基準（未預熱）：22.4、21.4、24.7 秒 |
| E3 | 預熱的 QR 碼偵測與第一組都丟出錯誤 | QR 碼偵測最先執行，之後仍執行三組，`prewarm()` 正常結束 |
| E4 | 辨識 0.5 秒內完成 | 不顯示進度提示，結果處理一次 |
| E5 | 辨識超過 0.5 秒後成功 | 顯示一次進度提示，完成時收起，結果處理一次 |
| E6 | 辨識超過 0.5 秒後失敗 | 收起進度提示，顯示原有錯誤 |
| E7 | A 等待中，B 開始；A 較晚完成，或 A 先失敗 | 只處理 B；A 的提示在 B 開始時收起 |
| E8 | A 等待中，按快捷鍵後以 Esc 取消 | A 完成後照常複製 |
| E9 | macOS 27，安裝後的 app，刪除模型快取後重開，立刻擷取中文 | 1 秒內出現「正在辨識文字…」，持續到出現「Copied N characters」，剪貼簿內容正確 |
| E10 | 預熱結束後分別擷取中文、英文、阿拉伯文 | 1 秒內顯示結果 |
| E11 | 用 `showProgress` 顯示進度提示；另一個 toast 用預設值顯示。等 2.5 秒 | 前者仍在，而且不會被截圖、不接收點擊、沒有收起動畫；後者已消失 |
| E12 | 以含文字的圖呼叫 `startVisualOCR`；以空白圖呼叫 | 前者出現辨識結果視窗，後者出現「No text detected」且沒有結果視窗 |
| E13 | 進度提示顯示時，對它所在的位置截圖 | 圖中沒有進度提示 |
| E14 | 其他 app 全螢幕時擷取文字 | 看得到結果訊息 |

E2 的量測方式：repo 外建立依賴 `Packages/OCRKit` 的 release 執行檔，先 `await TextRecognizer.prewarm()`，再對每張圖同時呼叫 `TextRecognizer.recognize` 與 `BarcodeRecognizer.detectQRCodes`（和 `OCRContent` 相同），印出兩者都完成的耗時。程序名稱就是快取身分，每次換新名稱，共 3 次；每次、每張都 ≤ 1 秒才算達標。量完刪除 `~/Library/Caches/<名稱>`。

## 6. 探針結果與待驗證

環境：Apple M2 Max、macOS 27.3（26C62）、2026-12-20。

| # | 問題 | 結論 |
|---|---|---|
| P1 | 何時編譯 | 全新身分：中日文組 22–24 秒、英文組 21–22 秒、其他組 25–28 秒。空白圖只編譯中日文組；俄文、韓文在前兩組之後不再編譯，阿拉伯文會；泰文沒有單獨測過。圖片大小不影響 |
| P2 | app 更新會不會失效 | 重編同名執行檔後 0.23 秒，沒有重新編譯 |
| P3 | CPU、GPU | 仍編譯相同模型，21–46 秒 |
| P4 | 編譯中再辨識 | 四個請求（含一個 `.fast`）都在 46 秒左右才一起完成。之後連續 150 次沒有失敗 |
| P5 | 兩個程序同時編譯 | 兩次實驗中兩邊都失敗（`CRImageReaderError`／`e5rt … 13`），之後同程序每次都失敗；新程序正常。編譯中強制結束不留下壞快取 |
| P6 | 依序預熱時插隊 | 總長 71.9 秒；插隊的請求等目前那組編譯完。已編譯時三組共 0.3 秒。只刪 app 的快取目錄時，每組約 3 秒 |
| P7 | 使用者的 Capso | 12/15 升級後首次編譯三個模型約 52 秒（代號 `E654`、`C923` 屬中日文組，`1EEB` 屬英文組）；12/19 第三組 `68B6` 27 秒。P1 的探針也產生同樣四個代號 |
| P8 | 能否自行建置 | `v1.4.0` 以 T4 的完整指令建置成功，簽章驗證通過，沒有 `get-task-allow`。沒有啟動過 |
| P9 | 進度提示會不會被截進圖片 | 一般視窗會。`sharingType = .none` 的視窗不會；`orderOut` 後立刻截圖也沒有殘留。測試視窗沒有設定收起動畫 |
| P11 | 預熱三組後，第一次同時辨識文字與 QR 碼 | QR 偵測的呼叫最多 0.07 秒，但系統會在背景編譯它的模型（`E693`）約 1 秒，期間的文字辨識一起變慢：沒有預熱 QR 偵測時，全新身分 7 次中有 6 次出現一次 0.83–1.23 秒的辨識；不偵測 QR 碼時都在 0.09 秒內。預熱三組之前先偵測一次 QR 碼後，全新身分 5 次、每次五張圖，都在 0.3 秒內 |

待驗證（T4）：

- 換簽章身分後重新授權的實際步驟、鑰匙圈會不會要求允許存取（雲端分享憑證），以及自建版能否正常啟動。規劃時不動已安裝的 app，所以沒有跑。失敗時依 task 文件的還原步驟裝回官方版。
- 全螢幕時目前的 toast 是否真的看不到。`.fullScreenAuxiliary` 是依 Capso 其他浮動視窗的做法補上；E14 不通過時，調整視窗層級後重驗。
- 下一次 macOS 更新後的實際體驗，只能等更新時觀察。

系統 log 只留幾天，能證實的是 P7 兩次。平常日子若仍常等待，代表另有原因，要重新調查。

## 7. 順序

T1 同步上游 → T2 預熱、T3 進度提示（互不依賴）→ T4 安裝與實機驗收。

`shouldSkipPrewarm` 當初是因為部分 macOS 27 預覽版在同一程序的第二次辨識起都失敗。27.3 上連續 150 次沒有失敗（P4）；萬一再發生，既有的 helper 備援仍會處理。

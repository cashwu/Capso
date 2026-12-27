# PaddleOCR-VL 辨識引擎：設計

任務見 [task 文件](../plans/archive/2026-12-21-ocr-paddle-engine.md)，用語見[術語表](glossary.md)，測試與驗證見 [tdd.md](../../tdd.md)。程式碼現況以 `62dd5d7` 為準。這份設計承接[擷取表格的 task 文件](../plans/archive/2026-12-21-ocr-table-capture.md) T5；做法參考 Glyphnip（`~/Github/Glyphnip/docs/plan.md`，以下以「Glyphnip R<n>／P<n>」引用）。其他設計以「擷取表格設計」「文字準確度設計」「首次等待設計」稱呼。

## 1. 問題與成功條件

Capso 的擷取文字與擷取表格用 Vision。等寬字型的英文、中英混排與表頭常要手動修正：`clippy` 讀成 `cLippy`、`cargo` 讀成 `carso`，表頭兩格偶爾併成一格（擷取表格 task 文件「試用案例（T4）」）。同兩張圖，Glyphnip 的 PaddleOCR-VL 幾乎全對。

成功條件（使用者已確認）：

1. 設定可以選辨識引擎（PaddleOCR-VL／Vision），預設 PaddleOCR-VL，Instant OCR 與擷取表格一起切換。
2. 用 PaddleOCR-VL 時，T4 兩個案例的表格內容和 Glyphnip 相同，再經 Capso 的整理（繁體化等，E2、E3）。
3. Ollama 沒開時自動啟動；沒裝 Ollama 或缺模型時提示並打開設定頁，不自動改用 Vision。設定頁可以下載模型、看進度、取消。
4. 截圖只送到本機 `127.0.0.1:11434`。
5. 速度：每次擷取約 3–4 秒，模型未載入的第一次也差不多；Ollama 未啟動時另加啟動時間（P2、P4、P6）。T4 實機量到約 3 秒，比 P4、P6 慢：探針中同一張圖第二次送只要 0.6 秒，第一次 2.5–3 秒，P4、P6 可能量到快取後的時間，而實際每次擷取都是新圖（2026-12-21，使用者選定改成這個預期）。擷取表格設計的 E12（1 秒內）只適用 Vision。

## 2. 不做清單

| 項目 | 原因 |
|---|---|
| Ollama 不可用時改用 Vision | 使用者選定照 Glyphnip：提示原因並打開設定頁 |
| Visual OCR、翻譯、標註、自動遮蔽改用 PaddleOCR-VL | 這些要每段文字的位置，PaddleOCR-VL 經 Ollama 只回傳文字（P1）；使用者選定 Visual OCR 一律用 Vision |
| 文字與表格各自選引擎 | 使用者選定一起切換 |
| 框選前先查模型狀態（Glyphnip R3） | 缺模型時 `/api/generate` 回 404（Glyphnip P7），框選後一樣能提示並打開設定頁；不必在上游的框選流程前加一段最多 2 秒的等待。代價是缺模型時白框選一次（Claude 決定） |
| 啟動 Capso 時預先啟動 Ollama 或載入模型 | 每次開 Capso 都會連帶開 Ollama；模型未載入的第一次只多約 3 秒（P2） |
| 選其他模型、改提示詞或參數 | 同 Glyphnip：已實測選定，開放後每種組合都要重驗 |
| 自訂 Ollama 位址 | 固定 `127.0.0.1:11434` 才能保證成功條件 4 |
| 安裝或更新 Ollama、刪除模型 | 同 Glyphnip：只給下載連結；`ollama rm` 已能處理 |
| 解析 HTML 表格 | PaddleOCR-VL 輸出 OTSL 儲存格標記（P3）；HTML 是 Glyphnip 為 GLM-OCR 做的 |
| 擷取表格時輸出表格以外的文字 | 擷取表格設計的不做清單 |
| macOS 26 以前開放擷取表格 | 擷取表格設計 R1 的選單與快捷鍵限制不變；這台 Mac 是 macOS 27 |
| `OCRProcessFallback` 的 helper 重試 | helper 只跑 Vision |
| PaddleOCR-VL 的預熱 | 同「預先載入模型」；Vision 的預熱照舊，Visual OCR 等功能仍要用 |

## 3. 要做的內容

| 內容 | 對應 |
|---|---|
| OCRKit 的 Ollama 用戶端：辨識文字與表格、啟動並等待、查模型、下載模型 | 條件 1、2、4 |
| App 依引擎設定切換 Instant OCR 與擷取表格、啟動 Ollama、失敗提示 | 條件 1、3、5 |
| 設定頁的引擎選項與模型區 | 條件 1、3 |
| 安裝與實機驗收 | 條件 2、5 |

設定頁指「文字與翻譯」頁（`PreferencesTab.ocr`）裡的「文字辨識」群組，以下簡稱「文字辨識群組」。

### 行為規則

**引擎**

- **R1 引擎設定**：文字辨識群組加「辨識引擎」選項：PaddleOCR-VL（預設）、Vision。存在 `ocrEngine`；沒有值或不是這兩個值時都當成 PaddleOCR-VL，所以升級後的既有使用者也會改用 PaddleOCR-VL。只影響之後開始的 Instant OCR 與擷取表格。Visual OCR、翻譯、標註與自動遮蔽一律用 Vision，選項下方註明。
- **R2 Vision 不變**：引擎是 Vision 時，Instant OCR 與擷取表格的結果、提示與流程和現在相同；唯一的差別是 R13 的取消。

**PaddleOCR-VL 的結果**

- **R3 Instant OCR**：送出提示詞 `Spotting:`。輸出依換行（`\n`、`\r\n`）切成行，去掉每行前後空白，丟掉空行；剩下的每一行依主要語言整理（文字準確度設計 R7–R9：半形還原、繁體化；主要語言是「自動」時依偏好語言決定是否繁體化），再依「保留換行」以換行或空格連接。主要語言只用在整理，不交給模型。
  - QR 碼：同時照舊用 Vision 偵測。因為行沒有位置，不做「QR 碼範圍內的文字是雜訊」的過濾；QR 碼內容附在文字後面，已經印在文字裡的不重複（`OCRContent.joinedText` 的規則）。只有 QR 碼、沒有文字時提示「Copied QR code」，同現在。
  - 失敗優先：PaddleOCR-VL 失敗（R6–R11）時一律依該規則提示並不寫剪貼簿，即使偵測到 QR 碼也一樣。原因：使用者選定不改用其他方式，缺模型時要讓使用者知道。
  - 整理後沒有文字也沒有 QR 碼時提示「No text detected」，同現在。
- **R4 擷取表格**：送出提示詞 `Table Recognition:`，把 OTSL 儲存格標記轉成 `RecognizedTable`，再交給 `MarkdownTable.format`（擷取表格設計 R5–R7、R9 照用）。
  - 標記：`<fcel>`、`<ecel>`、`<lcel>`、`<ucel>`、`<xcel>` 各開始一格，到下一個標記為止的文字是這格的內容（`<ecel>` 等通常沒有文字）；`<nl>` 結束一列。內容非空的格子以它所在的列與欄當範圍；`<lcel>`、`<ucel>`、`<xcel>` 不另外延伸範圍，內容空的就是空格。結果和 Glyphnip `TableParser` 相同，合併儲存格的內容在左上角、其餘留空，符合擷取表格設計 R6（E5）。
  - 分表：兩列之間出現標記以外的非空白文字時，前後分成兩個表格，依序輸出，中間空一行（擷取表格設計 R8），那段文字本身不輸出。第一個標記之前與最後一個 `<nl>` 之後的文字也不輸出。
  - 單欄：最多只有一欄的表格不輸出（使用者選定）。原因：模型會把一般段落標成單欄表格（Glyphnip P4），Vision 對這類圖提示「沒有偵測到表格」。
  - 沒有任何可輸出的表格時提示「沒有偵測到表格」，同擷取表格設計 R9。
- **R5 停在中途**：輸出到上限（8,000 token）或時間上限時已有內容，照樣寫剪貼簿，提示改成警告「結果可能不完整」。表格停在一列中途時保留已有的格子，缺的留空（擷取表格設計 R5）；結尾沒寫完的標記（例如 `<fc`）去掉，同 Glyphnip `TableParser`。時間到時還沒有任何內容，依 R8 逾時失敗。
- **R6 重複輸出**：同 Glyphnip R12：輸出結尾由同一段不超過 200 字元的內容連續重複至少 8 次，而且重複部分總長至少 1,500 字元時，立刻停止並失敗，提示「輸出不斷重複，請縮小範圍再試」。優先於 R5。原因：模型可能一直重複到上限，例如 1.5 的空白圖表格模式（Glyphnip P5）；1.8 的空白圖回傳空字串（P7），其他圖仍可能重複。

**Ollama**

- **R7 啟動 Ollama**：框選完成後連不上 Ollama 時，在背景啟動 Ollama app（隱藏、不搶焦點，同 Glyphnip P13），進度提示立即改成「正在啟動 Ollama…」，最多等 30 秒；就緒後換成「正在辨識文字…」並辨識同一張圖。30 秒仍連不上時提示「Ollama 沒有回應」。Ollama 有回應但回報錯誤時不啟動，依 R11。
- **R8 時間上限**：從送出圖片起最多 60 秒，不含 R7 的啟動時間；時間到時沒有任何內容，提示「辨識逾時」。擷取表格時，已收到的輸出組不成可輸出的表格（例如只有 `<fcel>a`）也算沒有內容。原因：模型還沒寫完，提示「沒有偵測到表格」會誤導。
- **R9 沒有安裝 Ollama**：連不上、也找不到 Ollama app 時，提示「尚未安裝 Ollama」並打開文字辨識群組所在的設定頁。用其他方式安裝、已在 `127.0.0.1:11434` 執行的 Ollama 可以正常使用。
- **R10 缺模型**：`/api/generate` 回 404 時，提示「尚未下載 PaddleOCR-VL 模型」並打開設定頁，不自動下載。
- **R11 其他失敗**：連線中斷、Ollama 回報錯誤時提示 `OCR: <原因>`（同現在的格式）。R6–R11 都不寫剪貼簿，也不改用 Vision。
- **R12 打開設定頁的時機**：R9、R10 要打開設定頁時，以既有的 `.openPreferencesTab`（`PreferencesTab.ocr`）打開。如果 `OCRCoordinator` 的框選畫面（`overlayWindows` 不是空的）正開著，只顯示提示、不打開設定頁。原因：打開設定視窗會讓 Capso 成為前景，蓋住框選畫面。截圖的框選畫面與 OCR 引導面板不在此列：它們屬於其他 coordinator，而且使用者在擷取文字之後立刻開始截圖的情況少，接受這時設定頁蓋住它。

**進度與最新一次**

- **R13 最新一次與取消**：沿用 `OCRRequestRunner`。新的一次開始（Instant OCR／擷取表格完成框選、Visual OCR 開始辨識，同首次等待設計 R4）時，丟棄前一次的結果，並取消前一次的工作；PaddleOCR-VL 的請求被取消時連線關閉，Ollama 停止生成（Glyphnip P8）。原因：Ollama 預設一次處理一個請求，舊的不停，新的要排隊。Vision 的工作也會收到取消，結果照舊丟棄。
- **R14 進度提示的文字**：0.5 秒的規則不變，顯示「正在辨識文字…」。R7 的「正在啟動 Ollama…」例外，收到時立即顯示（不等 0.5 秒），之後改回「正在辨識文字…」。進度階段的回報只對最新一次有效，晚到的舊回報不改變提示；完成或失敗之後才到的回報忽略。

**設定頁的模型區**

- **R15 模型狀態**：文字辨識群組在引擎選項下方顯示 PaddleOCR-VL 模型的狀態：已安裝、未安裝、下載中（百分比）或無法確認；查到結果前顯示載入圖示。引擎是 Vision 時也顯示。Ollama 沒有回應時顯示「無法確認」、「啟動 Ollama」按鈕與「下載 Ollama」連結（`https://ollama.com/download`），同 Glyphnip 的設定頁。只打開這一頁不會啟動 Ollama。
  - 重查時機：打開這一頁時、按「啟動 Ollama」且 Ollama 就緒後、下載結束（完成、失敗或取消）後。
  - 先後：下載中不重查；查詢結果比下載結束晚回來時，以下載的結果為準（已收到 `success` 就是已安裝）。
  - 按「啟動 Ollama」後等待就緒，最多 30 秒；失敗時在按鈕旁顯示原因（找不到 app、沒有回應，或 Ollama 回報的錯誤）。
  - Ollama 有回應但回報錯誤（例如 HTTP 500、無法解讀的清單）時也顯示「無法確認」；按「啟動 Ollama」時 Ollama 已在執行、不會重開，查詢仍回錯誤，按鈕旁顯示 Ollama 回報的原因（使用者選定，2026-12-21）。
  - 已安裝與否以模型名稱比對，不分大小寫，和 Ollama 一致。
- **R16 下載**：同 Glyphnip R22：按「下載」才開始，可以取消，再按會接續；進度是各檔案已下載位元組總和除以模型大小（1,817,539,783 bytes），收到 `success` 前最多 99%；串流中的 `error`、沒收到 `success` 就結束、連續 60 秒沒有新回報都算失敗，顯示原因，之後重查確認已安裝（例如改用 `ollama pull` 裝好）時清掉原因；總時間沒有上限。關閉設定視窗後下載繼續；結束 Capso 時停止，下次可接續。
- **R17 離線模式**：依啟動時的離線模式（`NetworkPolicy`），開啟時「下載」按鈕停用並說明「離線模式下無法下載模型」。辨識與狀態查詢只連本機，照常可用（使用者選定）。在設定裡切換離線模式要重新開啟 Capso 才生效，已在下載的不停止，同翻譯與雲端分享（`offlineModeRequiresRelaunch`）。
- **R18 本機**：只連 `http://127.0.0.1:11434`，模型 `hf.co/PaddlePaddle/PaddleOCR-VL-1.8-GGUF:latest`，以 `/api/generate` 辨識；請求參數同 Glyphnip（`temperature` 0、`num_ctx` 16384、`num_predict` 8000、`keep_alive` 30m）。不用 `/api/chat`：1.8 的 GGUF 附的 template 在該端點不會依 `Table Recognition:` 輸出儲存格標記（P7）。
- **R19 HTML 實體**：模型會把部分字元寫成 HTML 實體（例如 `>` 寫成 `&gt;`）。Instant OCR 在切行、去空白後，擷取表格在讀完儲存格標記、去空白後，把 `&amp;`、`&lt;`、`&gt;`、`&quot;`、`&apos;` 與數字參照（`&#39;`、`&#x41;`）轉回字元，只轉一次（`&amp;gt;` 變成 `&gt;`）；其他名稱（包括 `&nbsp;`）與無效的數字照原樣保留。原因：先讀標記，`&lt;nl&gt;` 才不會被當成換列。

## 4. 模組與介面變更

| 模組 | 變更 |
|---|---|
| SharedKit `OCREngine`（新增）、`AppSettings.ocrEngine`（新增屬性） | 鍵 `ocrEngine`，預設與無效值都是 `.paddleOCRVL`（R1） |
| OCRKit `OllamaOCR`（新增，新檔案）與介面型別 | R3–R11、R13、R16、R18 的 Ollama 部分。藏住 HTTP 串流、逾時、重複偵測、OTSL 解析、啟動後等待就緒 |
| OCRKit `Package.swift` | 測試 target 加 `resources`（真實 Ollama 測試用的圖） |
| App `OllamaAppLauncher`（新增） | 用 `NSWorkspace` 在背景開 Ollama app（R7、R9）；已在執行時不再開啟。bundle id 預設 `com.electron.ollama`，init 可傳入其他值供測試。系統邊界留在 App，同 Glyphnip |
| App `OCRContent` | `recognize` 改收 `OCRContent.Engine`；新增 `recognizeTable`。兩者都回傳 `OCROutcome`（含 `isComplete`）；R3 的 PaddleOCR-VL 行與 QR 碼合併 |
| App `OCRRequestRunner` | `recognize` 閉包收到回報階段的函式；`showProgress` 改成帶 `OllamaPhase`；新的 run 取消前一次的 task（R13、R14） |
| App `OCRCoordinator` | `init(settings:ollama:)` 收 `OllamaRecognizing`；`engine(for:ollama:)` 把 `ocrEngine` 對應到 `OCRContent.Engine`，Instant OCR 與擷取表格共用，Visual OCR 固定 Vision；`notice(for:)` 把錯誤對應到提示與是否打開設定頁（R6–R11）；`opensSettings(_:overlayOpen:)` 決定 R12；不完整結果的警告由 `isComplete` 決定（R5）。三者都可直接測試 |
| App `OllamaModelLibrary`（新增） | 模型區的狀態、重查與下載（R15–R17）；由 `AppDelegate` 持有，關閉設定視窗後下載繼續 |
| App `AppDelegate`、`PreferencesWindow`、`PreferencesView`、`PreferencesViewModel`、`TextAndTranslationSettingsView`（檔案 `OCRSettingsView.swift`） | `AppDelegate` 建立一個 `OllamaOCR`，交給 `OCRCoordinator` 與 `OllamaModelLibrary` 共用，並把 library 經 `PreferencesWindow` → `PreferencesView`（`PreferencesView.swift:142` 建立 view 處）傳入；`PreferencesViewModel` 加 `ocrEngine` 繫結（同 `ocrKeepLineBreaks`）；view 加引擎選項與模型區。上游檔案只加參數與一段 view |
| `Localizable.xcstrings` | 新增的介面文字，補齊該檔支援的 11 種語言 |

```swift
// SharedKit
public enum OCREngine: String, CaseIterable, Sendable { case paddleOCRVL, vision }
extension AppSettings { public var ocrEngine: OCREngine { get set } }

// OCRKit
public protocol OllamaLaunching: Sendable {
    /// 送出啟動要求就返回；找不到 app 時丟出 `OllamaOCRError.notInstalled`。
    func launch() async throws
}
public enum OllamaPhase: Sendable { case launchingOllama, recognizing }
public enum OllamaModelState: Equatable, Sendable { case installed, missing, unknown }
public enum OllamaOCRError: Error, Equatable, Sendable {
    case notInstalled, notResponding, modelMissing, timedOut, repetitive
    case failed(String)      // Ollama 或連線的原因，原文顯示
}
public struct OllamaResult<Value: Sendable>: Sendable {
    public let value: Value
    public let isComplete: Bool      // false：R5 停在中途
}
/// App 依賴這個協定，測試以假的實作代替 Ollama。
public protocol OllamaRecognizing: Sendable {
    func recognizeLines(in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void) async throws -> OllamaResult<[String]>
    func recognizeTables(in image: CGImage, onPhase: @escaping @Sendable (OllamaPhase) -> Void) async throws -> OllamaResult<[RecognizedTable]>
}
public final class OllamaOCR: OllamaRecognizing {
    public static let displayName: String        // "PaddleOCR-VL 1.8"
    public init(launcher: any OllamaLaunching)   // 固定 127.0.0.1:11434 與 R18 的模型
    public func modelState() async -> OllamaModelState
    /// 啟動 Ollama 並等到它有回應（R15 的按鈕）。
    public func start() async throws
    /// 進度 0...0.99，收到 `success` 時送出 1 再結束。
    public func downloadModel() -> AsyncThrowingStream<Double, any Error>
    // internal，測試用：init(launcher:baseURL:modelName:limits:modelSize:)，limits 含 R7、R8、R16 的時間上限，modelSize 用於下載進度
}

// App
enum OCRContent {
    enum Engine { case vision; case paddleOCRVL(any OllamaRecognizing) }
    struct OCROutcome<Value: Sendable>: Sendable { let value: Value; let isComplete: Bool }  // Vision 一律 true
    static func recognize(image: CGImage, engine: Engine, detectURLs: Bool, primaryLanguage: String?,
                          onPhase: @escaping @Sendable (OllamaPhase) -> Void) async throws -> OCROutcome<[TextRegion]>
    @available(macOS 26, *)
    static func recognizeTable(image: CGImage, engine: Engine, primaryLanguage: String?,
                               onPhase: @escaping @Sendable (OllamaPhase) -> Void) async throws -> OCROutcome<String?>
}
// OCRRequestRunner
init(progressDelay: Duration = .milliseconds(500),
     showProgress: @escaping (NSScreen?, OllamaPhase) -> Void, hideProgress: @escaping () -> Void)
func run<Value>(on screen: NSScreen?,
                capture: @escaping @MainActor () async throws -> CGImage,
                recognize: @escaping @MainActor (CGImage, _ phase: @escaping @Sendable (OllamaPhase) -> Void) async throws -> Value,
                completion: @escaping (Result<Value, any Error>) -> Void)
// OCRCoordinator
struct OCRNotice: Equatable { let message: String; let style: Style; let opensSettings: Bool }   // Style：成功、警告、失敗
init(settings: AppSettings, ollama: any OllamaRecognizing)
static func engine(for engine: OCREngine, ollama: any OllamaRecognizing) -> OCRContent.Engine
static func notice(for error: any Error) -> OCRNotice          // R6–R11
static func opensSettings(_ notice: OCRNotice, overlayOpen: Bool) -> Bool   // R12：notice.opensSettings 再加上框選畫面沒開；呼叫端只用它判斷
```

呼叫端用法：

- Instant OCR：`runner.run(on:capture:recognize: { image, phase in try await OCRContent.recognize(image:, engine: Self.engine(for: settings.ocrEngine, ollama: ollama), …, onPhase: phase) })`；完成時 `isComplete == false` 改顯示警告；失敗時顯示 `notice(for:)`，`opensSettings(_:overlayOpen: !overlayWindows.isEmpty)` 為真時 post `.openPreferencesTab`（R12）。
- Visual OCR：`OCRContent.recognize(image:, engine: .vision, …)`，不讀設定（R1）。
- 設定頁：`OllamaModelLibrary` 呼叫 `modelState()`、`start()` 與 `downloadModel()`，依 `NetworkPolicy` 停用下載（R17）。它依賴 App 內的小協定（這三個方法，`OllamaOCR` 以 extension 符合），測試以假的實作代替；協定不放進 OCRKit，因為只有 App 的設定頁用。
- `OCROutcome` 和 OCRKit 的 `OllamaResult` 形狀相同，但 Vision 的結果也要用它表示，Vision 不經 OCRKit 的 Ollama 型別，所以 App 另有一個型別。
- 測試：OCRKit 以 `@testable` 的 internal init 指向測試內的本機 HTTP 伺服器（同 Glyphnip 的 `FakeOllama`），縮短時間上限、換模型名稱；`CapsoTests` 以假的 `OllamaRecognizing` 驗 App 的合併、提示與取消；把呼叫就讓測試失敗的假實作傳給 `OCRCoordinator(settings:ollama:)`，再呼叫 `startVisualOCR`（同 `OCRProgressTests.swift:184` 現在的做法），驗 E18。

- **落選：新增 `OllamaKit` package**。辨識結果要用 OCRKit 的 `RecognizedTable` 與 `RecognizedTextCleanup`，會新增功能 package 之間的依賴（AGENTS.md 不允許）。
- **落選：在 OCRKit 定義兩種引擎共用的辨識協定**。Vision 的文字辨識經 App 的 `OCRProcessFallback`（helper 重試）呼叫，協定的 Vision 實作要放回 App，多一層純轉發。
- **取捨**：`OCRContent` 有兩個引擎分支，接受這一處 `switch`，換取 OCRKit 不依賴 App 的 helper、Vision 路徑不動（R2）。

### 受影響的消費者

| 消費者 | 處理 |
|---|---|
| `OCRCoordinator` 的 Instant OCR、擷取表格、Visual OCR | 依 R1 傳 `engine`；Visual OCR 固定 `.vision`（T2） |
| `OCRProgressTests`、`TableCaptureTests`、`OCRContentTests` 的 runner 與 `OCRContent` 呼叫；`OCRProgressTests` 的 `OCRCoordinator(settings:)` | 新的閉包與 `showProgress` 簽名、`OCROutcome`、`init(settings:ollama:)`（T2） |
| `AppDelegate.swift:59` 建立 `OCRCoordinator(settings:)` | 改成傳入共用的 `OllamaOCR`（T2） |
| `AppSettings` 的使用者資料 | 新鍵 `ocrEngine`，舊資料沒有值，讀成 PaddleOCR-VL（R1） |
| `PreferencesWindow`、`PreferencesView` 建立設定畫面 | `OllamaModelLibrary` 由 `AppDelegate` 持有，因為它和 `OCRCoordinator` 共用同一個 `OllamaOCR`，而且下載要在設定視窗關閉後繼續；經 `PreferencesWindow` → `PreferencesView` 傳到 `TextAndTranslationSettingsView`，不放進 view model（T3） |
| 翻譯、標註、自動遮蔽、`TextRecognizer.prewarm` | 直接呼叫 `OCRProcessFallback`／`TextRecognizer`，不經 `OCRContent.recognize`，不受影響（`OCRProcessFallback.recognize` 的呼叫端：`AutoRedactor.swift:101`、`TranslationCoordinator.swift:191`、`AnnotationEditorView.swift:580`、`InlineAnnotationEditorWindow.swift:379`、`CaptureAllInOneAnnotationOverlay.swift:244`） |
| 擷取表格設計 R3、R4、R10、R11、E12 | R3 辨識語言只適用 Vision；R4 加上取消（R13）；R10 的失敗提示加上本設計 R6–R11 的提示；R11「擷取文字不變」改成依辨識引擎；E12 註明只適用 Vision（T2） |
| 首次等待設計 R3、R4、R6 | R3 的進度文字加上「正在啟動 Ollama…」的例外（R14）；R4 加上取消；R6「錯誤訊息不變」註明 PaddleOCR-VL 的提示依本設計（T2） |
| 文字準確度設計 R2、R3、R10 | 辨識語言只適用 Vision；R10「提示文字、進度與最新一次不變」註明 PaddleOCR-VL 的提示、進度與取消依本設計（R5–R11、R13、R14）（T2） |
| 術語表「擷取文字」「主要語言」「辨識語言」「只採用最新一次」 | 見術語表的修改（T2） |

## 5. 驗收範例

| # | 前提與操作 | 預期 |
|---|---|---|
| E1 | 引擎 PaddleOCR-VL、保留換行開啟，Instant OCR，模型輸出 `第一行\r\n\n  第二行  \n` | 剪貼簿 `第一行\n第二行`；Glyphnip `text.png` 實際辨識時得到 P1 的三行；`blank.png` 文字模式得到空結果、不是重複輸出（P5） |
| E2 | 引擎 PaddleOCR-VL、主要語言 `zh-Hant`，擷取表格 `table-shot.png`（T4 案例 1） | 和 P3 的輸出轉成的 Markdown 內容相同：5 欄 5 列，表頭「（空）、錯字（共 529 字）、每次耗時、記憶體、換行」，含 `用 Spotting: 提示詞時全對`；CJK 與數字之間、格內換行處的空格依截圖大小可能沒有（模型的輸出，T4 實機，使用者決定算通過） |
| E3 | 同上，擷取表格 `ci-shot.png`（T4 案例 2） | 10 列 2 欄，`clippy`、`cargo`、`gitleaks` 正確；表頭「結果」（模型輸出「结果」，經繁體化） |
| E4 | OTSL `<fcel>名稱<fcel>數量<nl><fcel>蘋果<fcel>3<nl>` | 和擷取表格設計 E2 的 Markdown 相同 |
| E5 | OTSL `<fcel>項目<fcel>成本<lcel><nl><ucel><fcel>一月<fcel>二月<nl>` | 和擷取表格設計 E3 相同：第一列「項目、成本、空」，第二列「空、一月、二月」 |
| E6 | OTSL `<ecel><ecel><nl><ecel><ecel><nl>`；沒有任何標記的一段文字；`<fcel>甲<nl><fcel>乙<nl>`（單欄） | 都是沒有表格：提示「沒有偵測到表格」，剪貼簿不變 |
| E7 | OTSL `<fcel>a<fcel>b<nl>說明<fcel>c<fcel>d<nl>` | 兩個表格（`a、b` 與 `c、d` 各一列），中間空一行，「說明」不輸出 |
| E8 | 輸出 `<fcel>a<fcel>b<nl><fcel>c` 或 `<fcel>a<fcel>b<nl><fcel>c<fc` 時達到輸出上限 | 兩者剪貼簿都是 2 欄表格，第二列「c、空」；提示「結果可能不完整」 |
| E9 | Ollama 已安裝但沒有執行，擷取表格 | 立即顯示「正在啟動 Ollama…」，就緒後顯示「正在辨識文字…」，之後出現結果 |
| E10 | 找不到 Ollama app 且連不上 | 提示「尚未安裝 Ollama」，打開設定頁，剪貼簿不變 |
| E11 | `/api/generate` 回 404 | 提示「尚未下載 PaddleOCR-VL 模型」，打開設定頁，剪貼簿不變 |
| E12 | 同 E11，但圖上有 QR 碼 | 同 E11，不複製 QR 碼內容（R3 失敗優先） |
| E13 | E11 的失敗發生時，使用者正開著下一次的框選畫面 | 只顯示提示，不打開設定頁（R12） |
| E14 | 串流持續輸出同一段 100 字元的內容 | 重複部分到 1,500 字元時停止；提示「輸出不斷重複，請縮小範圍再試」，剪貼簿不變 |
| E15 | 送出後 60 秒沒有任何輸出 | 提示「辨識逾時」，剪貼簿不變 |
| E16 | 第一次擷取等待中，完成第二次框選 | 第一次的連線被關閉；只採用第二次的結果；第一次晚到的階段回報不改變提示 |
| E17 | 引擎 Vision | 既有的擷取文字與擷取表格測試全部通過，沒有連 Ollama |
| E18 | 引擎 PaddleOCR-VL，Visual OCR | 用 Vision，沒有連 Ollama |
| E19 | 引擎 PaddleOCR-VL，Instant OCR，模型輸出 `ABC`，QR 碼內容 `https://x.test`，QR 碼在圖左上角 | 剪貼簿 `ABC` 加上 `https://x.test`（以保留換行的分隔連接）；文字不因 QR 碼位置被丟掉 |
| E20 | 引擎 PaddleOCR-VL，Instant OCR，模型輸出 `Worked for 16s &gt;` | 剪貼簿 `Worked for 16s >`（R19） |
| E20 | 設定頁：Ollama 沒回應／缺模型／下載中取消再下載／下載完成／離線模式 | 依序顯示「無法確認」與「啟動 Ollama」「下載 Ollama」、「下載」、從已下載的進度接續、「已安裝」、「下載」停用並說明 |
| E21 | 實機：開 Capso 後第一次擷取表格（模型未載入）與之後的擷取 | 第一次與之後都約 3–4 秒（新圖每次都要重新編碼；同一張圖重送約 0.6 秒，不代表實際擷取） |

## 6. 探針結果與待驗證

環境：Apple M2 Max、macOS 27.3（26C62）、2026-12-21，P1–P6 用 PaddleOCR-VL 1.5，P7、P8 於 2026-12-27 比較 1.5 與 1.8；本機 Ollama，repo 外的一次性腳本，請求參數同 R18。

| # | 問題 | 結論 |
|---|---|---|
| P1 | `Spotting:` 有沒有位置資訊 | 沒有：Glyphnip `text.png` 回傳三行純文字（0.58 秒）。`OCR:` 會把三行併成一行 |
| P2 | 模型未載入時的第一次 | 卸載後送 `table-shot.png` 的 `Table Recognition:`：2.96 秒 |
| P3 | 表格輸出格式 | OTSL 儲存格標記（`<fcel>`、`<ecel>`、`<nl>`），`table-shot.png` 5×5 全對 |
| P4 | 大表格與用字 | `ci-shot.png` 10 列，模型已載入 1.65 秒；英文全對，「結果」輸出成簡體「结果」 |
| P5 | 空白圖的文字模式 | `blank.png` 的 `Spotting:` 0.50 秒回傳空字串 |
| P6 | 一般表格、模型已載入 | Glyphnip 計畫 3.1 節與 P3：`table.png` 每次 0.3–0.6 秒（使用者在 Glyphnip 的量測，未在 Capso 重跑） |
| P7 | 從 1.5 換成 1.8（2026-12-27，Ollama 0.40.26） | `/api/chat`：1.8 的 `Table Recognition:` 只回傳純文字，沒有儲存格標記；改用 `/api/generate` 後 `table.png` 5×5 全對，1.5 在兩個端點的表格輸出相同。空白圖兩種模式都回傳空字串 |
| P8 | 1.5 與 1.8 的準確度（自製圖，忽略空白、全形標點視同半形） | 中英混合 60 張（10 段文字 × 2 種字型 × 3 種樣式）共 4,398 字：1.5 錯 65 字、全對 34 張；1.8 錯 46 字、全對 41 張，平均都約 0.4 秒。純指令為主的 48 張共 1,944 字：1.5 全對；1.8 把 `pytest` 讀成 `bytest`（4 張）。1.8 也曾把 `kubectl` 讀成 `kub�ctl` |

Glyphnip 的 P5、P7、P8、P10、P12、P13（空白圖在表格模式重複（只適用 1.5，1.8 見 P7）、404 與串流錯誤、取消與接續、重複偵測不誤判、URLSession 串流、背景啟動 Ollama）沿用，未在 Capso 重跑；T1、T2 的測試與 T4 的實機驗收涵蓋。

待驗證：

- 合併儲存格的實際輸出：已驗證（T1，2026-12-21）。`OllamaRealTests` 以自製的跨欄表頭圖辨識，表頭得到「Name、Score、空」，符合 R4 與擷取表格設計 R6；Glyphnip 的真實輸出 `merged-paddle.txt` 也以 `<lcel>`、`<ucel>` 佔位，轉換結果相同（OCRKit 測試 `realMergedCellOutputKeepsEveryColumn_R4`）。
- 自建 app 連 `http://127.0.0.1:11434` 是否受 ATS 阻擋：Capso 沒有沙盒、有 `network.client`，Glyphnip P2 在 app bundle 內實測可連；T2 的 `CapsoTests` 真實 Ollama 測試在 app 內執行即可確認。
- 表格結構偶爾出錯：T4 實機第二次擷取 `table-shot.png` 得到 4 欄，第 1、2 欄合併（如 `PaddleOCR-VL01.5`）；原圖放大 2 倍送兩次都對，未存下實際截圖，無法重現。接受為已知限制（使用者決定，2026-12-21）；之後要處理時再研究縮小截圖，或各列欄數不一致時提示結果可能不完整。
- 單欄過濾擋不住所有誤判：Glyphnip P14 觀察到模型也會把一般段落標成兩欄表格，這種情況會被當成表格複製。接受；實機遇到時再決定是否加規則。
- R13 的「Ollama 一次處理一個請求」依 Ollama 的預設（`OLLAMA_NUM_PARALLEL`）；取消在平行處理時一樣成立，只是理由變弱。

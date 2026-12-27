# 系統分享：設計

相關文件：[task 文件](../plans/archive/2026-12-20-system-share.md)、[術語表](glossary.md)。基準 commit：`a644e16`。

## 1. 要解決的問題與成功條件

截圖後要傳給別人或其他 app 時，目前得先存檔，再到 Finder 分享。

成功條件：左下角的截圖卡片、歷史記錄的單張截圖、歷史記錄選取的多張截圖，三處都能按分享圖示直接開啟 macOS 分享面板；多張一次一起分享。

## 2. 不做清單

| 項目 | 原因 |
|---|---|
| 錄影與 GIF 的分享 | 使用者決定。歷史裡存的可能是原始影片檔，要先轉檔並處理進度與取消 |
| 錄影結束後的預覽卡片（`RecordingPreviewWindow`） | 同上 |
| 把 PDF 集合分享成 PDF；PDF 集合內頁面的分享圖示 | 使用者要的是截圖。內頁沿用現有拖曳按鈕的條件，不顯示 |
| 右鍵選單的「分享」、快捷鍵 | 使用者要的是圖示；三個圖示已解決問題 |
| 設定項（是否顯示、分享後是否關閉卡片） | 行為已由使用者決定，不需要選項 |
| 追蹤 AirDrop／Mail 是否真的送達 | 卡片保留，不需要知道結果 |
| 更換 PDF 集合「Export PDF」的圖示 | 它目前也用 `square.and.arrow.up`，會和分享圖示長得一樣，但功能沒有壞；要改另開工作 |
| 修正歷史視窗縮到比預設寬度窄時，頂列放不下既有按鈕 | 現況問題（見 P3），這次只確保預設寬度放得下 |

## 3. 要做的內容與行為規則

### 共用規則

- **R1** 分享的是圖片檔，格式、品質與檔名規則和現有「拖曳截圖」相同（`screenshotOutputOptions`、`screenshotFilenameTemplate`、原圖 pixel scale）。不上傳到雲端空間，與 Cloud Share 是否設定無關；離線模式也可使用，因為 Capso 本身不連線。
- **R2** 已交給分享面板的檔案，不因卡片關閉、歷史項目被刪除、被編輯或清空歷史而刪除；從交出時起算，至少保留 24 小時，之後由暫存檔既有的逾期清理移除。原因：AirDrop、Mail 可能在面板關閉後才讀檔，而卡片的檔案在卡片出現時就已產生。
- **R3** 任何一張無法準備（檔案遺失、讀不到、寫不出暫存檔）時，整批都不分享，不開面板（使用者決定）。每張都試過後才回報失敗總數，以既有的 `ToastWindow` 顯示在來源視窗所在的螢幕，和卡片儲存失敗的提示方式一致。
- **R4** 準備檔案期間不可凍結畫面，卡片的檔案還沒備妥就按分享時也一樣。這段期間所有分享圖示變淡並停用，再按不會有任何作用。
- **R5** 準備結束時（不論成功或失敗），來源視窗已關閉、隱藏或正在播放關閉動畫，就不開面板，也不提示。擷取新截圖時卡片會短暫隱藏，把圖片拖到其他 app 時卡片會變透明，剛好在此時備妥也照此規則取消。
- **R6** 面板一旦開啟，游標移開、圖示消失、清單捲動或來源視窗關閉，都不主動關閉面板。面板開著時再按任何一處的分享（包含同一張卡片），在按下當時就關閉舊面板並結束前一次分享，再開始新的一次。

### 左下角截圖卡片

- **R7** 圖示固定顯示在「儲存」之後、雲端上傳之前；大、小兩種卡片都有。
- **R8** 從按下圖示到面板關閉，卡片不會自動關閉，也不會跟著游標換螢幕。之後依現有規則重新計時：沒開自動關閉就一直保留。選了項目或取消都一樣，分享本身不關閉卡片。（使用者決定）

### 歷史記錄

- **R9** 單張：游標移到截圖上時，圖示出現在「儲存」之後。只分享那一張，即使它在多選範圍內，和同一排的複製、儲存一致。錄影、GIF 與 PDF 集合內頁面不顯示。
- **R10** 所有按鈕排成一排，尺寸與位置見[歷史卡片工具列設計](2026-12-20-history-card-toolbar-design.md)的 R3。
- **R11** 多張：頂列在「Export PDF」左邊顯示分享圖示（只有圖示，張數寫在提示文字與輔助使用標籤）。顯示條件和 Export PDF 相同：選取內容至少有一張截圖，選 1 張也顯示。同時選到錄影時只分享截圖。
- **R12** 多張依拍攝時間由舊到新排列，和 Export PDF 相同。以按下當時的選取為準，之後改選不影響。
- **R13** 歷史視窗的預設寬度沿用上游的 940 pt。上游 1.5.0 起頂列依寬度改用 `ViewThatFits` 切換精簡版面，分享圖示放在 Export PDF 左邊，不再需要另外加寬視窗。原本為了放下分享圖示而把 760 pt 加寬為 800 pt（見 P3）。

## 4. 模組與介面變更

### 4.1 新增 `App/Sources/SystemShare/`

呼叫端只用 `SystemShareButton`：

```swift
// 左下角卡片
SystemShareButton(files: { try await systemShareFiles() }, onActiveChanged: onSystemShareActiveChanged) {
    toolFace(.systemShare, icon: "square.and.arrow.up", isPrimary: false)
}
.buttonStyle(.plain)   // 外觀由呼叫端決定，停用時的變淡也來自按鈕樣式
// 歷史單張
SystemShareButton(files: { try await coordinator.systemShareFiles(for: [entry]) }) {
    HistoryToolbarCell { Image(systemName: "square.and.arrow.up") }
}
.buttonStyle(.plain)
// 歷史多張：files 在按下時取 selectedScreenshots
```

```swift
struct SystemShareButton<Label: View>: View {
    init(files: @escaping @MainActor () async throws -> [URL],
         onActiveChanged: @escaping @MainActor (Bool) -> Void = { _ in },
         @ViewBuilder label: () -> Label)
}

struct SystemShareError: Error, Equatable { let failedCount: Int }

@MainActor @Observable final class SystemShareSession {
    static let shared: SystemShareSession
    private(set) var isPreparing: Bool
    var picker: SystemSharePicker            // 預設 .live；測試替換後還原
    init(picker: SystemSharePicker = .live)
    func share(from anchor: NSView,
               files: @escaping @MainActor () async throws -> [URL],
               onActiveChanged: @escaping @MainActor (Bool) -> Void)
}

/// 測試替身的接點，比照 HistoryCoordinator.savePanelPresentation
struct SystemSharePicker {
    /// 開面板；onEnd 在選了項目或取消時呼叫。回傳值用來關閉這個面板
    var present: @MainActor (_ files: [URL], _ rect: NSRect, _ view: NSView, _ onEnd: @escaping @MainActor () -> Void) -> @MainActor () -> Void
    var reportFailure: @MainActor (_ failedCount: Int, _ screen: NSScreen?) -> Void
    static let live: SystemSharePicker
}
```

藏住的複雜度：系統面板的 delegate 與生命週期、以視窗 content view 的座標定位（R6）、準備中的重複按（R4）、視窗消失（R5）、失敗提示（R3）。`onActiveChanged` 的約定：

- 有效的按下立即收到一次 `true`，之後不論選取、取消、失敗、R5，或被另一次分享取代，都恰好收到一次 `false`。
- 取代前一次分享時，順序固定為：關閉舊面板、對舊的送 `false`、對新的送 `true`、開始準備。舊面板之後才到的 `onEnd` 一律忽略。
- 準備期間被忽略的按下，完全不呼叫。
- `files` 丟出 `SystemShareError` 以外的錯誤時，以失敗 1 張回報。

按鈕以 `SystemShareSession.shared` 執行，並觀察 `isPreparing` 來停用自己。按鈕內含一個定位用的 `SystemShareAnchorView`（`NSView`），按鈕與測試都透過它的 `share()` 觸發，測試比照現有的 `dragSourceView(in:)` 在視窗內找到它。`SystemShareSession` 只給按鈕與測試使用；它不放在按鈕的 view state，因為歷史的圖示在游標移開後就會消失。

### 4.2 修改既有介面

| 位置 | 變更 |
|---|---|
| `SharedKit.QuickAccessActionKind` | 新增 `systemShare` |
| `QuickAccessActionLayout.visibleActions(sharingAvailable:)` | `.save` 之後固定加入 `.systemShare`。參數名稱不變，指的仍是雲端 |
| `QuickAccessView` | 新增參數 `onSystemShareActiveChanged: @MainActor (Bool) -> Void`，由視窗內部處理，比照 `onDragStarted`。`toolbar`、`compactToolbar` 由 private 改為 internal，供版面測試量測 |
| `QuickAccessWindow` | 內部新增獨立的「分享中」狀態，納入 `isAutoDismissHeld`。不共用 `suspendAutoDismiss()`，否則分享結束會解除另存新檔的暫停。`isClosing` 改為 `private(set)`，供 session 判斷 R5 |
| `HistoryCoordinator` | 新增 `func systemShareFiles(for entries: [HistoryEntry]) async throws -> [URL]`：只取截圖、由舊到新、在背景逐張產生。每張都試過後若有失敗，移除這批已產生的檔案並丟出帶總數的 `SystemShareError`。`isScreenshot(_:)` 由 private 改為 internal，供懸停按鈕列與頂列判斷要不要顯示分享 |
| `HistoryItemView`、`HistoryView` | 把懸停按鈕列與頂列的分享圖示抽成測試可建立的 internal view（`HistoryItemActions`、`HistorySelectionShareButton`）；分享圖示接收完整選取，自行篩出截圖，沒有截圖時不顯示。`HistoryItemView.isHovered` 由 private 改為 internal，供測試建立懸停中的卡片 |
| `HistoryWindow` | 預設寬度沿用上游的 940 pt（R13） |
| `Localizable.xcstrings` | 新增圖示標籤、多張標籤與失敗提示，補齊現有 11 個翻譯語言 |

分享檔由 `QuickAccessDragFileStore` 產生，卡片的沿用預設目錄：

- 歷史：先等待該項目編輯後的存檔（E16）再寫檔。存放在拖曳檔目錄旁的 `SystemShareFiles`，不和拖曳檔共用目錄：拖曳檔依路徑刪除，逾期的拖曳檔被清掉後，同目錄的分享檔可能用到它的檔名，之後隨項目一起刪除（違反 R2）。全部備妥時更新檔案的修改時間（R2 的 24 小時由此起算），逾期的檔案在下次從歷史分享時清除。每批建立新的 store 實例，不登記到 `dragFileURLs`。不可沿用 `HistoryCoordinator.dragFileStore`：它依項目 ID 快取，編輯截圖或改輸出格式後會交出舊檔。
- 卡片：`systemShareFiles()` 等待進行中的拖曳檔準備工作，沒有檔案，或檔案逾期清理後同一路徑已是別張卡片的檔案時，才在背景產生；等待期間卡片已關閉並清掉檔案時，不再重新產生。不走會在主執行緒編碼的 `dragFileURL()` 備援。交給面板前更新檔案的修改時間（R2 的 24 小時由此起算），並標記為「已交出」，走現有「拖曳成功後不刪檔」的路徑。

### 4.3 設計取捨

- 落選 A：SwiftUI `ShareLink`。沒有面板開啟與關閉的通知，無法做到 R8；也無法在開面板前整批擋下並提示（R3）。
- 落選 B：由 `CaptureCoordinator` 與 `HistoryCoordinator` 各自開面板。定位、重複按、失敗提示要在兩處各寫一次，且 view 仍得把 `NSView` 往外傳。
- 落選 C：直接分享歷史裡的原檔。多張的檔名全是 `capture.png`，也不符合使用者設定的格式。
- 接受同一時間只能準備一批分享，換取不必處理多個面板的先後。
- 接受取消分享，或依 R5 取消後，留下暫存檔（會被逾期清理），換取不必判斷檔案何時讀完，也不必回報面板有沒有開啟。

### 4.4 受影響的消費者

| 消費者 | 要改嗎 | Task |
|---|---|---|
| `QuickAccessActionLayoutTests` 寫死的按鈕順序 | 要 | T2 |
| `QuickAccessView` 內對 `QuickAccessActionKind` 與 `HoverAction` 的各個 `switch` | 要 | T2 |
| `QuickAccessWindow` 建立 `QuickAccessView` 的唯一一處 | 要 | T2 |
| `HistoryCollectionDetailView` 使用 `HistoryItemView` | 不改，用既有 `onRemoveFromCollection == nil` 條件隱藏 | T3 |
| `CaptureCoordinator`、`AnnotationEditorView` | 不受影響，未使用變更的介面 | — |
| 歷史資料庫、設定鍵、`capso://` 指令 | 不受影響，沒有新增持久化資料 | — |

## 5. 驗收範例

| 編號 | 前提與操作 | 預期結果 |
|---|---|---|
| E1 | 輸出格式設為 JPEG，歷史有 A（較舊）、B（較新）兩張截圖，分享 [B, A] | 面板收到 2 個可讀的 JPEG，順序 A、B，檔名符合檔名範本且互不相同 |
| E2 | 選取 5 張，其中 2 張的原圖已刪除，按分享 | 不開面板，提示失敗 2 張，這批不留下檔案 |
| E3 | 選取 2 張截圖與 1 個錄影 | 頂列分享標籤為 2 張，面板收到 2 個圖片檔 |
| E4 | 只選取錄影 | 頂列沒有分享圖示；錄影與 GIF 卡片也沒有 |
| E5 | 3 張都在選取中，按其中一張卡片上的分享 | 只分享那一張 |
| E6 | 分享面板開啟後，刪除該歷史項目 | 已交出的檔案仍可讀 |
| E7 | 自動關閉設為 1 秒，按卡片的分享，面板開著超過 1 秒 | 卡片還在；面板結束、游標在卡片外，1 秒後才自動關閉 |
| E8 | 自動關閉未開啟，分享後選 AirDrop，或按空白處取消 | 兩種情況卡片都保留 |
| E9 | 卡片開過分享面板後被關閉 | 交出的檔案仍可讀；沒分享也沒拖曳過的卡片，關閉後暫存檔照舊刪除 |
| E10 | 自動關閉設為 1 秒，準備檔案期間在同一張卡片再按一次分享 | 只開一次面板；第二次按下不會讓卡片恢復自動關閉 |
| E11 | 準備檔案期間關閉歷史視窗 | 不開面板、沒有提示；之後仍可正常分享 |
| E12 | 沒設定雲端時歷史單張有 5 顆按鈕；有設定時 6 顆 | 一排（寬 128、154 pt），在 165 pt 寬的卡片內完整顯示 |
| E13 | 大、小卡片，有無設定雲端共四種 | 所有按鈕完整顯示，小卡片不和關閉鈕重疊 |
| E14 | （已移除）上游 1.5.0 起頂列依寬度自動切換精簡版面，不再以固定寬度驗證 | — |
| E15 | 分享進行中又開始另存新檔 | 分享結束不會讓卡片在另存面板開啟時自動關閉 |
| E16 | 從歷史分享 A，編輯 A 後再分享 | 第二次收到編輯後的圖 |
| E17 | 卡片 A 的面板開著時，按卡片 B 的分享 | A 恢復自動關閉的計時，面板改為分享 B；若再按的是 A 自己，A 維持不自動關閉，直到新面板結束 |
| E18 | 準備檔案期間關閉卡片，檔案在關閉動畫中備妥 | 不開面板、沒有提示 |
| E19 | 卡片的拖曳檔已產生 25 小時，分享後再出現一張新卡片 | 剛分享的檔案仍在 |

## 6. 探針結果與實機確認

探針目錄：`/tmp/capso-share-probe.B60j`（暫存，不進 repo）。環境：macOS 27.3、Xcode 27.3。

| 編號 | 問題 | 觀察到的結果 |
|---|---|---|
| P1 | 分享面板能否從不啟用 app 的浮動面板開啟 | `./picker`：能開啟，`show` 立即返回、不阻塞。單張可用 AirDrop、Mail、Messages、Notes 等；多張可用 AirDrop、Mail、Messages 等。當時程式處於 active 狀態，沒有驗到非 active 的情況 |
| P2 | 面板結束有沒有通知；來源視窗關閉後會怎樣 | 以程式呼叫 `close()` 後收到 `didChoose(nil)`（1 次）。第一次開啟時面板上的 AirDrop 被選取，這不是腳本操作，因此後續畫面混有 AirDrop 視窗；來源視窗關閉後 1 秒內沒有收到通知，AirDrop 視窗仍在 |
| P3 | 按鈕放不放得下 | `./layout`：卡片工具列加一顆，無雲端 223 pt、有雲端 257 pt，可用 268 pt；歷史 5 顆 166 pt、6 顆 200 pt。`./bar2`（App 內的真實字串、歷史 530 筆、選取 12 張）：目前最寬是法文 743、西文 742、德文 727 pt；加上只有圖示的分享鈕後是 784、783、768 pt，其餘語言 750 pt 以下，英文 715、繁中 657 pt。筆數或選取張數的位數增加時頂列會變寬，法文、西文在千筆以上可能超過 800 pt。`./bar`：帶文字的分享鈕在英文就要 781 pt，所以只用圖示 |
| P4 | 這台機器能否建置與測試 | `build-for-testing`（CI 的免簽章參數）成功。`swift test --package-path Packages/SharedKit` 315 個測試跑 3 次，前 2 次有 2 個 OCR 相關測試因系統 `e5rt` 錯誤失敗，第 3 次全過，與本計畫無關 |

以下由 T4 使用者操作確認，2026-12-20 回報正常，`SystemSharePicker.live` 不必修改：

- 使用者點空白處取消時，系統有送出通知（R8 依賴它）。沒有送出時，改以面板視窗關閉判斷，只改 `SystemSharePicker.live`。
- Capso 不是目前 app 時，從卡片開啟面板並實際傳送（P1 沒驗到）。開不了時，在 `live` 內先啟用 Capso 再開面板，比照 `SavePanelPresentation.prepareForModalSession()`。
- 面板開著時擷取新截圖，卡片會短暫隱藏。面板若因此關閉，系統有送出通知（R8 依賴它）。沒有送出時，同樣改以面板視窗關閉判斷，只改 `SystemSharePicker.live`。

## 7. 實作順序

T1 共用元件 → T2 卡片、T3 歷史（可任意順序）→ T4 實機驗收。沒有未完成的外部前置工作。

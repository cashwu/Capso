# 歷史預覽換張：設計

任務見 [task 文件](../plans/archive/2026-12-20-history-quick-look-navigation.md)，用語見[術語表](glossary.md)，測試與驗證見 [tdd.md](../../tdd.md)。程式碼現況以 `0df97af` 為準。

## 1. 問題與成功條件

在截圖歷史選一張、按空白鍵開啟預覽後，方向鍵沒有作用；要看下一張得先關掉預覽、移動選取、再按一次空白鍵。

原因：

- `HistoryView` 與 `HistoryCollectionDetailView` 按空白鍵時只交出目前選取的項目。只選一張時，預覽裡沒有下一張。
- 預覽開啟後成為接收按鍵的視窗，方向鍵不會回到縮圖格。`HistoryNSWindow` 沒有設定 `QLPreviewPanel.delegate`，這些按鍵就沒有人處理（P1）。

成功條件（使用者已確認）：不關預覽，用方向鍵就能連續看歷史中的項目，縮圖格的選取一起移動。PDF 集合內頁相同。

## 2. 不做清單

| 項目 | 原因 |
|---|---|
| 選多張時在選取的項目間切換、預覽的「索引表」按鈕 | 使用者選擇離開多選。預覽改為一次一張，索引表按鈕因此消失（使用者已知） |
| 到最後一張後循環到第一張 | 縮圖格目前停在頭尾 |
| 自動跳過檔案遺失的項目 | 使用者選擇關閉預覽；這種情況少見 |
| 修正 ↑ ↓ 在日期分組交界處的落點 | 縮圖格既有行為，預覽沿用（R2）。改它會動到縮圖格本身 |
| 在預覽中按 Delete 刪除 | 不影響換張 |
| 編輯並儲存預覽中的截圖後，自動更新預覽畫面 | 現況就不會更新；不影響換張 |
| 預覽開著時開啟編輯視窗的處理 | 沿用現況；不影響換張 |
| 預覽開關時從縮圖放大、縮回的動畫 | 不影響換張 |
| 把兩個畫面重複的選取程式碼合併 | 會大改上游檔案，增加同步時的衝突 |

## 3. 行為規則

適用於截圖歷史與 PDF 集合內頁，包含截圖、錄影、GIF 與 PDF 頁面。

- **R1 換張**：預覽開著時，不論接收按鍵的是預覽還是歷史視窗，按方向鍵都會移動縮圖格的選取，預覽換成新的項目，縮圖格捲動到看得見它。關閉預覽後，選取停在最後看的項目。
- **R2 移動方式和縮圖格相同**：← → 移動一個項目；↑ ↓ 移動一排的張數。超出範圍時停在第一個或最後一個。縮圖格不分辨 ⌘、⌥，按著它們時結果相同。不另外定義預覽專用的規則。↑ ↓ 是依項目順序加減一排的張數，所以跨日期分組時不一定落在正上方或正下方。
- **R3 預覽項目**：預覽一次只顯示一個項目。基準項目在清單中而且有被選取時就是它，否則是清單中有被選取、排在最前面的一個；都沒有就沒有預覽項目。例如依序 ⌘ 點第 2、5、9 張，顯示第 9 張；點第 3 張再 ⇧ 點第 7 張，顯示第 3 張，因為 ⇧ 選取以最先點的為起點（使用者已確認）。
- **R4 離開多選**：預覽開著時，方向鍵一律從預覽項目移動，並變成只選新的那一張。按著 ⇧ 時沿用縮圖格的行為：保留原本的選取並加入新的項目，預覽顯示新的項目。
- **R5 預覽跟著選取**：預覽開著時，選取改變使預覽項目不同，預覽就跟著換，不改變接收按鍵的視窗。例如在歷史視窗點另一張，或按 Delete 鍵刪除後選取移到下一個項目。⇧ 點選的範圍沿用縮圖格，從基準項目算起，預覽也換成基準項目；基準項目原本就在預覽時，預覽不變。預覽沒開時，改變選取不會開啟它。
- **R6 關閉預覽**：下列情況關閉預覽。
  - 新的預覽項目原始檔不存在。選取停在該項目。
  - 沒有預覽項目：取消所有選取；換篩選條件後，選取的項目都不在清單中；選取的項目被移除而沒有新的選取，例如用卡片右鍵選單刪除，或在 PDF 集合內頁移除頁面。
  - 進入或離開 PDF 集合。
  - 歷史視窗關閉、隱藏（包含全域快捷鍵）或縮到 Dock。
- **R7 空白鍵**：開啟與關閉預覽，和現況相同。上游讓空白鍵先交給取得焦點的卡片按鈕（`historyQuickLook`）的做法不採用；歷史視窗本來就不讓 Tab 移到卡片按鈕，取消上傳或匯出用滑鼠。沒有預覽項目，或它的原始檔不存在時，不開啟。後者在選取多張時和現況不同：目前會開啟其餘存在的檔案。
- **R8 其他按鍵**：預覽中方向鍵以外的按鍵仍由預覽自己處理。
- **R9 歷史視窗的 Esc**：預覽開著時，在歷史視窗按 Esc 只關閉預覽，PDF 集合內頁也不離開集合；預覽沒開時維持原本的行為。原因：在歷史視窗點過縮圖後，按鍵由歷史視窗接收，Esc 送不到預覽（T2 實機回報）。

## 4. 模組與介面變更

| 模組（`App/Sources/History/`） | 變更 |
|---|---|
| `HistoryQuickLook.swift`（新增） | `HistoryQuickLook`：記住預覽中的檔案，決定何時開啟、換檔與關閉，並判斷預覽項目（R3）。它是這些狀態唯一的寫入者。`HistoryQuickLookPanel`：系統預覽視窗的可替換介面，作法同 `SystemSharePicker`，測試不開出真的預覽。`followSelection`：兩個畫面共用的 view modifier |
| `HistoryWindow` | `init` 增加 `quickLookPanel`，預設 `.live`。`HistoryNSWindow` 不再自己存 URL 與開關預覽，只從 `HistoryQuickLook.url` 提供內容；成為預覽的 delegate，把預覽沒有處理的方向鍵以 `sendEvent` 交給自己，由縮圖格既有的 `onKeyPress` 處理；關閉、隱藏或縮到 Dock 時關閉預覽 |
| `HistoryView`、`HistoryCollectionDetailView` | `onQuickLook: ([URL]) -> Void` 改為 `quickLook: HistoryQuickLook` |

```swift
@MainActor
final class HistoryQuickLook {
    init(panel: HistoryQuickLookPanel)
    /// The file in the preview.
    private(set) var url: URL?
    var isOpen: Bool { get }
    /// Space: closes an open preview, else opens `url` if there is one.
    func toggle(_ url: URL?)
    /// Escape in the history window: closes an open preview and returns whether there was one.
    func close() -> Bool
    /// Shows `url` in an open preview, or closes it when `url` is nil. Does nothing while closed.
    func update(_ url: URL?)

    /// The anchor when it is selected and listed, else the first listed selection.
    static func previewID(selection: Set<UUID>, anchorID: UUID?, entries: [HistoryEntry]) -> UUID?
}

/// The system preview panel. Tests replace it so no real preview opens.
struct HistoryQuickLookPanel {
    var isVisible: @MainActor () -> Bool   // live: check sharedPreviewPanelExists() first
    var open: @MainActor () -> Void
    var reload: @MainActor () -> Void
    var close: @MainActor () -> Void
    static let live: HistoryQuickLookPanel
}

extension View {
    /// Keeps an open preview on the item `previewID` returns, and closes it when this view goes away.
    func followSelection(_ previewID: @escaping @MainActor () -> UUID?, in quickLook: HistoryQuickLook,
                         url: @escaping @MainActor (UUID) -> URL?) -> some View
}
```

呼叫端（兩個畫面相同）：

```swift
// 方向鍵的既有處理之前加一行：預覽開著時，從預覽項目移動（R4）
if quickLook.isOpen, let previewID { anchorID = previewID }
moveSelection(press.key, extending: press.modifiers.contains(.shift))

// 空白鍵
quickLook.toggle(previewURL)

// Esc：主畫面沒有預覽時不處理；PDF 集合內頁沒有預覽時離開集合
quickLook.close()

// 畫面最外層的 VStack
.followSelection({ previewID }, in: quickLook) { id in /* 該項目的 fullImageURL */ }
```

`followSelection` 不用 `onChange`：預覽開著時，每次畫面更新都排一次 `update` 到下一輪 run loop，執行時才讀當下的預覽項目，所以 SwiftUI 以較舊的預覽項目重算時也不會套用舊值；`update` 遇到已在預覽的檔案不動作（P7、P8、P9）。預覽關著時不做任何事。不在畫面更新當中直接呼叫，因為那時不能更動預覽視窗。

`followSelection` 掛在 `HistoryView.mainBrowserView` 與 `HistoryCollectionDetailView.body` 各自最外層的 `VStack`：

- 不掛在 `HistoryView.body` 的 `Group`：進入 PDF 集合時它不會消失，主畫面會繼續控制預覽。
- 不掛在縮圖格的 `ScrollView`：清單變空時它會被移除。

- **落選：把選取狀態移到獨立的 model，由視窗直接移動選取**。不必轉送按鍵，但要改寫兩個上游畫面的選取程式碼，合併衝突多。
- **落選：把整個清單交給預覽，由它自己換張**。← → 由預覽自行處理，不通知 delegate（P3），縮圖格的選取要另外輪詢；↑ ↓ 仍要自己做。
- **落選：轉送給 `firstResponder.keyDown`**。SwiftUI 收不到（P2）。
- **落選：`onChange` 或 `.task(id:)` 跟隨預覽項目**。會漏掉變化（P7、P8）。
- **落選：方向鍵處理中把捲動延到下一輪 run loop**。可避開 P7 的捲動情況，但 P8 與刪除後的漏失仍在，而且要改上游的捲動程式碼。
- **取捨**：接受依賴「SwiftUI 在非按鍵視窗仍處理 `sendEvent` 送來的按鍵」，這沒有文件保證，換取只改少量上游程式碼並保證規則和縮圖格一致。macOS 更新後若這點失效，E1 的測試會失敗；預覽不再把按鍵交給 delegate 時，只有實機才看得出來。

### 受影響的消費者

| 消費者 | 處理 |
|---|---|
| `HistoryView` 傳給 `HistoryCollectionDetailView` 的 `onQuickLook` | T1 改為傳 `quickLook` |
| `HistoryCoordinator.showWindow()` | 不改，使用 `.live` |
| `HistorySystemShareTests`、`HistoryWindowShortcutToggleTests` | 不改。它們使用 `.live`，會查詢預覽是否開啟，所以 `.live.isVisible` 要先看 `sharedPreviewPanelExists()`，避免平白建立預覽視窗 |
| `HistoryCollectionDetailView.insertIndexAfterSelection`（讀取 `anchorID` 決定新頁面插入的位置） | 不改。只有按方向鍵會多改 `anchorID`，而方向鍵原本就會改它 |
| 其他使用 `QLPreviewPanel` 的程式碼 | 沒有，只有 `HistoryWindow.swift` |
| [歷史卡片工具列](2026-12-20-history-card-toolbar-design.md) | 沒有先後。兩者都改 `HistoryView.swift`，但它只改 `HistoryCollectionCard`，這裡只改縮圖格的按鍵與狀態 |
| 介面文字、設定、資料庫、package | 沒有變更 |

## 5. 驗收範例

除非另外註明，清單有 10 個項目，一排 4 個，編號是清單中的順序。「預覽 n」表示預覽顯示第 n 個。

| # | 前提與操作 | 預期 |
|---|---|---|
| E1 | 選 3、開預覽，在預覽按 → | 預覽 4，只選 4 |
| E2 | 選 3、開預覽，在預覽按 ↓，再按 ↑ | 預覽 7，再回到預覽 3 |
| E3 | 選 1 按 ←；選 10 按 → | 預覽與選取不變，預覽仍開著 |
| E4 | 選取 2、5、9，基準 9；選取 2、5，基準 9（⌘ 點掉 9）；選取 2、5，基準 2，但清單中沒有 2；沒有選取 | 預覽項目分別是 9、2、5、沒有 |
| E5 | 選 3，⇧→ 兩次成為 3、4、5，開預覽，按 → | 先預覽 5，再預覽 6，而且只選 6 |
| E6 | 選 3、開預覽，在預覽按 ⇧→ | 預覽 4，選取 3、4 |
| E7 | 開著預覽 3，在歷史視窗點 6 | 預覽 6，只更換內容，沒有重新開啟預覽；歷史視窗仍接收按鍵 |
| E8 | 開著預覽 3，在歷史視窗按 → | 預覽 4 |
| E9 | 4 的原始檔不存在；開著預覽 3，按 →；再按 →、空白鍵 | 預覽關閉，只選 4；之後預覽 5 |
| E10 | 沒開預覽，點 6 或按 → | 不開啟預覽 |
| E11 | 選一張截圖、開預覽，換成 Recordings 篩選 | 預覽關閉 |
| E12 | PDF 集合內頁選第 1 頁、開預覽，按 → | 預覽第 2 頁，只選第 2 頁 |
| E13 | 開著預覽，進入或離開 PDF 集合 | 預覽關閉 |
| E14 | 開著預覽 3，在預覽按方向鍵以外的鍵（例如 Delete） | 選取不變，沒有刪除確認視窗；按鍵回報為未處理 |
| E15 | 截圖歷史開著預覽 3，在歷史視窗按 Delete 鍵並確認；另一次改用卡片右鍵選單刪除 | 前者預覽原本的第 4 個；後者預覽關閉 |
| E16 | 以真實鍵盤在截圖、錄影、GIF 之間連續換張，並按住 → 不放 | 每次都換張，預覽不關閉，縮圖格捲動到目前的項目 |
| E17 | 選 2，⇧→ 成為 2、3，開預覽（顯示 3）；3 被刪除；按 → | 刪除後預覽 2；按 → 後預覽原本的第 4 個 |
| E18 | 點 5，⌘ 點 2，開預覽（顯示 2）；在歷史視窗 ⌘ 點掉 5；按 → | ⌘ 點掉 5 後仍預覽 2；按 → 後預覽 3 |
| E19 | 選 3、4，預覽項目是 4，4 的原始檔不存在；按空白鍵 | 不開啟預覽 |
| E20 | 開著預覽，以全域快捷鍵隱藏歷史視窗；關閉歷史視窗；縮到 Dock | 預覽都關閉 |
| E21 | 開著預覽 3，在歷史視窗點 4 再按 Esc；PDF 集合內頁開著預覽，在歷史視窗按 Esc 兩次 | 前者預覽關閉，只選 4；後者第一次只關閉預覽，第二次離開集合 |

## 6. 探針結果與待驗證

環境：macOS 27.3，2026-12-20。探針是獨立的小 app，縮圖格的結構和 `HistoryView` 相同（`focusable`、`onKeyPress`、`@State` 選取），按鍵由程式送出。腳本與輸出在 `/tmp/capso-ql-probe`，不保留。

| # | 問題 | 結論 |
|---|---|---|
| P1 | 預覽只有一個項目時，方向鍵去哪裡 | 四個方向鍵都交給 delegate 的 `previewPanel(_:handle:)` |
| P2 | 如何把按鍵交回 SwiftUI 縮圖格 | 對原視窗呼叫 `sendEvent`，`onKeyPress` 收得到，即使它不是接收按鍵的視窗；呼叫 `firstResponder.keyDown` 收不到 |
| P3 | 預覽有多個項目時 | ← → 由預覽自行換張，不通知 delegate；↑ ↓ 仍交給 delegate |
| P4 | 完整流程：轉送、移動選取、`onChange` 換 URL 並 `reloadData` | 預覽與選取同步，涵蓋 PNG、MP4、GIF 與連續 6 次快速按鍵。接收按鍵的視窗每次換張後 1.2 秒取樣一次：一輪 11 次都是預覽；另一輪有 10 次不是，當時沒有記錄是哪個視窗 |
| P5 | 歷史視窗接收按鍵時更換預覽內容 | 預覽會更新，不搶走按鍵 |
| P6 | 預覽的項目變成 0 個 | 預覽不會自己關閉，所以 R6 要主動關閉 |
| P7 | `onChange(of: previewID)` 能不能跟上選取 | 不能。方向鍵處理中的 `proxy.scrollTo` 要捲動時，畫面已用新選取重算，`onChange` 卻沒有執行，之後也不再觸發（T1 的 `CapsoTests`：E2、E5 每次失敗；刪除後按 →，E17 約 1/10 失敗）。改成 `.task(id:)` 一樣 |
| P8 | 空白鍵開啟的項目和畫面上次重算時不同 | ⇧→ 後立刻按空白鍵，預覽開在 3，畫面還沒以 3 重算；刪除 3 後預覽項目回到 2，`onChange` 視為沒有變化，預覽停在已刪除的項目（E17 每次失敗） |
| P9 | 重算時就取下預覽項目的檔案，排到下一輪套用 | 偶爾套用到舊值：⇧→ 後立刻按空白鍵，預覽 3 被換回 2（E17 30 次失敗 1 次）。改成執行時才讀預覽項目後，E17 40 次全過 |

待驗證（T2）：

- 真實鍵盤的按鍵。探針的按鍵由程式指定送到預覽視窗，證明不了換張後預覽是否一直接收按鍵（P4 兩輪不同），也證明不了預覽影片時 ← → 會不會先被播放器用掉。
- 換張後按鍵跑到歷史視窗時，方向鍵與空白鍵仍有作用（R1、E8）；Esc 由 R9 處理。2026-12-21 以真的預覽視窗與程式送出的按鍵探測：空白鍵開啟後、連續換張 3 次的期間，接收按鍵的一直是預覽，Esc 能關閉。實機回報 Esc 關不掉時沒有記下操作，推測是點過歷史視窗，因此加上 R9，而不是讓預覽重新接收按鍵。
- 在預覽中按著 ⌘、⌥ 的方向鍵會不會交給 delegate。不會時維持系統行為，不另外處理。
- ← → 被播放器用掉時，Claude 先說明情況，由使用者決定是否接受。

## 7. 順序

T1 實作 → T2 實機驗收。

# 歷史卡片工具列：設計

相關文件：[task 文件](../plans/archive/2026-12-20-history-card-toolbar.md)、[術語表](glossary.md)。基準 commit：`398271b`。

## 1. 要解決的問題與成功條件

歷史記錄的操作圖示浮在圖片正中央，底色是半透明黑。深色底加淺色文字的截圖（終端機、編輯器）上，圖示和內容混在一起看不清楚，也擋住圖片；純黑圖上圖示還看得到，但按鈕外框幾乎消失（P1）。

成功條件：游標移到任何卡片上，都能一眼認出每個操作圖示，而且操作圖示不蓋住圖片。（使用者確認）

## 2. 不做清單

| 項目 | 原因 |
|---|---|
| 把操作移到視窗右上角 | 見 4.2 落選 A |
| 常駐顯示的工具列 | 見 4.2 落選 B |
| 圖片上的類型標籤、PDF 頁碼與頁數標籤 | 不是操作圖示，有自己的底色，而且在角落 |
| 上傳失敗提示的位置 | 只在失敗時出現 4 秒，有不透明度足夠的材質底色 |
| 增減操作、調整順序、更換圖示 | 問題在位置與底色，不在有哪些操作 |
| 左下角截圖卡片（Quick Access） | 使用者提的是歷史記錄 |
| 設定項（選擇工具列位置） | 擺法已由使用者決定 |

## 3. 要做的內容與行為規則

適用歷史視窗的兩種卡片：項目卡片（截圖、錄影、GIF，以及 PDF 集合內頁）與 PDF 集合卡片。

- **R1** 游標在卡片上時，圖片下方的資訊列換成工具列；游標離開後恢復資訊列。切換動畫結束後，兩者不同時顯示。圖片上不再有操作圖示。
- **R2** 切換時卡片的版面寬高不變，清單不跳動。高度一律由資訊列決定。卡片底色、懸停時既有的 1.02 倍放大與淡入動畫都不變。
- **R3** 所有操作排成一排並置中。每顆 24 × 28 pt、間隔 2 pt；最多 6 顆時寬 154 pt，放得進最窄 165 pt 的卡片（P2）。
- **R4** 圖示直接畫在卡片底色上，顏色跟著系統的深色或淺色外觀。游標所指的圖示顯示淡底色，包含拖曳圖示；不能按的不顯示（上傳中的轉圈、分享準備中的圖示）。
- **R5** 每顆按鈕的 24 × 28 pt 整格都可以按，不是只有圖形的線條。原因：PDF 集合卡片的其他位置按下去會打開集合，按偏時會變成另一個動作。
- **R6** 有哪些操作、順序、提示文字，以及分享準備中的變淡，都和現在相同。上傳中改用上游的進度按鈕（顯示實際進度，按下取消），放在工具列的雲端位置、沒有黑色底；上傳進行中工具列保持顯示。卡片上的上傳等待提示沿用上游。
- **R7** 圖片區域按下去和現在卡片的其他位置一樣：項目卡片是選取（集合內頁按兩下是編輯），PDF 集合卡片是打開集合。

## 4. 模組與介面變更

全部在 `App/Sources/History`，不動任何 package，也不動資料庫、設定與翻譯。

### 4.1 介面

新檔案 `HistoryCardFooter.swift`，供兩種卡片使用：

```swift
// 項目卡片；PDF 集合卡片用法相同，toolbar 放自己的三顆按鈕
HistoryCardFooter(showsToolbar: isHovered) {
    infoRow                       // 既有的資訊列，內容不變
} toolbar: {
    HistoryItemActions(entry: entry, coordinator: coordinator, thumbnail: thumbnailImage, …)
}

// 每一格的外觀，取代 actionButtonFace 與 cardActionButton 內的外觀
Button(action: action) {
    HistoryToolbarCell { Image(systemName: "doc.on.doc") }
}
.buttonStyle(.plain)
// 拖曳：AppKit 的拖曳來源蓋在圖示上，一起放進格子
HistoryToolbarCell {
    ZStack { Image(systemName: "hand.draw"); QuickAccessDragSourceView(…) }
}
// 上傳中
HistoryToolbarCell { ProgressView().controlSize(.small) }.disabled(true)
```

```swift
struct HistoryCardFooter<Info: View, Toolbar: View>: View {
    init(showsToolbar: Bool, @ViewBuilder info: () -> Info, @ViewBuilder toolbar: () -> Toolbar)
}

struct HistoryToolbarCell<Content: View>: View {
    init(@ViewBuilder content: () -> Content)
}
```

`HistoryCardFooter` 負責 R1、R2 的切換與高度；`HistoryToolbarCell` 負責 R3 的格子尺寸、圖示字型（沿用現在的 12 pt medium）、R4 的顏色與游標底色、R5 的可按範圍。游標偵測放在格子最外層，不放在圖示上：拖曳圖示上蓋著 AppKit view，既有的截圖卡片也是這樣做（`QuickAccessView` 的 `.onHover` 在拖曳來源外層）。

| 既有位置 | 變更 |
|---|---|
| `HistoryItemView` | 操作圖示由圖片上移到 `HistoryCardFooter` |
| `HistoryItemActions` | 參數不變。刪除 `rows` 的兩排邏輯與 `actionButtonFace`，改為一排 |
| `HistoryCollectionCard` | 同樣改用 `HistoryCardFooter`。型別與 `isHovered` 由 private 改為 internal，供測試建立懸停中的卡片，比照 `HistoryItemView.isHovered` |

### 4.2 設計取捨

- 落選 A：移到右上角頂列。每次要先選取再移動游標；法文頂列已用到 784／800 pt（系統分享設計 P3），放不下更多按鈕；PDF 集合內頁是另一個頂列，要再做一次。（使用者選擇不採用）
- 落選 B：資訊列下方常駐一排。卡片會增高約 29 pt，同一畫面看到的截圖變少；而且拖曳按鈕一出現就在背景產生拖曳檔（`prepareDragFile`），常駐會讓捲動時每張可見截圖都編碼一次。（使用者選擇不採用）
- 落選 C：圖示留在圖片上，只把底色改成不透明。看得清楚，但仍擋住圖片。
- 落選 D：兩種卡片各自寫切換。高度與外觀的規則要在兩處各維護一份，現況的兩份按鈕外觀已經有些微差異。
- 接受懸停時暫時看不到該張的名稱、時間、尺寸與雲端標記（VoiceOver 此時也可能讀不到），換取卡片大小不變、平常畫面不變。

### 4.3 受影響的消費者

| 消費者 | 要改嗎 | Task |
|---|---|---|
| `HistorySystemShareTests.testMoreThanFourItemButtonsWrapIntoRowsOfThree` 寫死兩排與 30 pt | 要，改成一排的尺寸與位置 | T1 |
| `HistorySystemShareTests` 其他案例（懸停才有分享、按卡片選取） | 不改，當迴歸 | T1 |
| [系統分享設計](2026-12-20-system-share-design.md) 的 R10、E12，以及 4.1 歷史單張範例中的 `actionButtonFace` | 要，改為一排並連到本文件 R3，範例改用 `HistoryToolbarCell` | T1 |
| `HistoryCollectionDetailView` 使用 `HistoryItemView` | 不改，內頁自動套用；拖曳排序掛在整張卡片上，不受影響 | T1 |
| 已封存的系統分享 task 文件 | 不改，保留當時的紀錄 | — |
| `AddScreenshotsToCollectionSheet` 的縮圖 | 不受影響，沒有操作圖示 | — |

## 5. 驗收範例

| 編號 | 前提與操作 | 預期結果 |
|---|---|---|
| E1 | 165 pt 寬的截圖卡片，游標在卡片上 | 操作圖示整排在圖片下緣以下，沒有任何一顆和圖片重疊 |
| E2 | 同一張卡片，寬 165 與 300 pt，各比較懸停與未懸停；兩種卡片都比 | 寬高相同 |
| E3 | 項目卡片有 4、5、6 顆操作（錄影已設雲端／截圖未設雲端／截圖已設雲端，後者含上傳中） | 都是一排，寬 102、128、154 pt，高 28 pt |
| E4 | 游標不在卡片上 | 只有資訊列，沒有操作圖示 |
| E5 | 懸停中的截圖卡片，按分享按鈕那一格的角落（圖形線條以外） | 開啟分享，收到那一張 |
| E6 | 懸停中、未設雲端且縮圖已載入的截圖卡片，按分享圖示原本的位置（圖片中心往左 17 pt、往下 17 pt） | 不開啟分享，也不執行其他操作；在清單中只會選取卡片 |
| E7 | 懸停中的 PDF 集合卡片，按匯出按鈕那一格的角落 | 出現該集合的 PDF 儲存面板，集合沒有被打開 |
| E8 | 懸停中的 PDF 集合卡片，按封面正中央 | 打開集合，沒有出現儲存面板 |
| E9 | 深色與淺色外觀各一次，游標移到終端機截圖、白底截圖上 | 每個圖示都清楚可辨，游標所指的圖示有淡底色，移開後恢復名稱與時間，動畫結束後兩者不重疊 |

## 6. 探針結果與實機確認

探針目錄：`/tmp/capso-probe`（暫存，不進 repo）。環境：macOS 27.3。畫面以現有尺寸重畫，離螢幕算圖，不是實際 app 畫面；視窗材質以單色代替。

| 編號 | 問題 | 觀察到的結果 |
|---|---|---|
| P1 | 現在的按鈕在什麼圖上看不清 | `./p1` 產生 `p1.png`：純黑圖上圖示可見、外框幾乎消失；深色底加淺色文字時，圖示和文字混在一起；白底與彩色圖可辨識 |
| P2 | 一排放不放得下，切換時高度會不會變 | `./p3`：3、4、5、6 顆寬 76、102、128、154 pt，高 28 pt；卡片寬 165 pt 時懸停前後都是 147 pt 高，300 pt 時都是 231 pt，含中文、泰文與阿拉伯文混合的名稱。`./p4` 把卡片底色換成實際的值（懸停時白色 6%），尺寸相同，圖示在深淺兩種外觀都可辨識（`p4.png`） |

由 T3 實機確認：R4 的游標底色（探針是寫死的，沒有驗到游標偵測，拖曳圖示尤其要看），以及在實際視窗材質上的清晰度。既有測試註記 SwiftUI 在完整測試後段會忽略模擬的懸停事件，所以不在自動測試驗證。2026-12-21 使用者回報正常，`HistoryToolbarCell` 不必修改。

## 7. 實作順序

T1 共用元件與項目卡片 → T2 PDF 集合卡片 → T3 實機驗收。沒有未完成的外部前置工作。

# 歷史預覽換張：task 文件

規格以[設計文件](../../specs/2026-12-20-history-quick-look-navigation-design.md)為準（R＝規則、E＝驗收範例、P＝探針），用語見[術語表](../../specs/glossary.md)。

T1 做完時要符合[完成條件](../../../tdd.md#6-完成條件)，執行[驗證指令](../../../tdd.md#4-驗證指令)中的建置與 app 測試。沒有修改 package，不必執行 package 測試。執行 app 測試前，由使用者結束正式版並備份資料（tdd.md §4、§5）。

- [x] **T1** 預覽開著時用方向鍵換張
  - 狀態：完成（2026-12-21）；必要
  - 範圍：
    - [x] 新增 `App/Sources/History/HistoryQuickLook.swift`（設計第 4 節），並執行 `xcodegen generate`
    - [x] `HistoryWindow` 接收可替換的預覽視窗；`HistoryNSWindow` 轉送方向鍵、一次提供一個項目，取得預覽控制權時設定 delegate、失去時清除，並在視窗關閉、隱藏或縮到 Dock 時關閉預覽
    - [x] `HistoryView` 與 `HistoryCollectionDetailView` 改用 `quickLook`，預覽跟著選取
    - [x] 把術語表「預覽」「預覽項目」備註中的「尚未實作」拿掉
  - 不含：設計第 2 節各項；縮圖格 `moveSelection`、`select` 的規則
  - 介面變更：設計第 4 節全部。兩個畫面共用同一個 `HistoryQuickLook`，所以放在同一個 task
  - 依賴：無
  - 驗收：R1–R9、E1–E14、E17、E19–E21。R9、E21 是 T2 實機回報後補上（2026-12-21）
  - 驗證層級：`CapsoTests` 新增案例，它在真正的 Capso app 內執行，是自動測試能到的最接近真實的一層。用暫存目錄的 `HistoryStore(directory:)` 與替身 `HistoryQuickLookPanel` 建立 `HistoryWindow`，在視窗內點選縮圖（做法見 `testSelectingAScreenshotInTheWindowOffersToShareIt`）並送出按鍵；預覽中的按鍵直接呼叫視窗的 `previewPanel(_:handle:)`，預覽內容從視窗的 data source 讀取。正向：E1、E2、E5–E8、E12、E17。負向：E3、E9–E11、E13、E14、E19、E20。E21 先點縮圖讓歷史視窗接收按鍵，再送出 Esc。E17 以 `HistoryCoordinator.deleteEntry` 刪除。E7 以替身的呼叫次數判斷有沒有重新開啟。E4 是 `previewID` 的單元測試，因為測試無法模擬按著 ⌘ 點選。選取狀態在 SwiftUI 內讀不到，以預覽內容與後續按鍵的結果判斷；E1、E5、E6 的選取張數看頂列分享按鈕交給替身面板的檔案數；E12 換頁後送出 Delete 鍵，確認集合只少了第 2 頁
  - 自動測試到不了的部分：真的預覽視窗與鍵盤（E16）、`NSAlert` 刪除確認（E15）、⌘ 點選後的按鍵（E18），以及預覽真的把按鍵交給歷史視窗（delegate 有沒有設定），由 T2 驗收。失去控制權時清除 delegate 由 review 檢查

- [x] **T2** 實機驗收
  - 狀態：已完成；必要
  - 範圍：
    - [x] Claude 建置測試版並提供完整的 fish 指令（2026-12-21，`ed17708` 加上 T1 尚未 commit 的修改，Release，以 Apple Development 憑證簽章）
    - [x] 使用者操作下列項目並告訴 Claude 結果，Claude 記錄在本文件
  - 介面變更：無
  - 依賴：T1
  - 開始前：使用者結束正式版並備份資料（tdd.md §5）；測試版可能要重新授權螢幕錄製
  - 驗收（外部環境，使用者執行）：
    1. E16：在預覽中用四個方向鍵連續看截圖、錄影與 GIF，包含影片播放中按 ← →；按住 → 不放；關閉預覽後選取停在最後看的項目。換張幾次後按空白鍵與 Esc，都只關閉預覽
    2. 依序 ⌘ 點三張再按空白鍵，先看到最後點的那張；按 → 後只選取下一張。另外 ⌘ 點掉最後點的那張，預覽換成剩下的第一張，按 → 從它往下走。再照 E18 操作一次
    3. 預覽開著時，點歷史視窗的另一張縮圖，預覽跟著換；接著在歷史視窗按方向鍵也會換；再按 Delete 會出現確認視窗（證明按鍵仍在歷史視窗），按取消
    4. E15 的 Delete 鍵與右鍵選單各一次；用測試截圖操作，不刪除要保留的資料
    5. PDF 集合內頁換頁，按 Esc 只關閉預覽、不離開集合；再開預覽後按返回，預覽關閉
    6. E20：預覽開著時以快捷鍵隱藏、關閉、縮小歷史視窗，預覽都關閉，再次顯示歷史後可正常開啟預覽
    7. E21：預覽開著時點歷史視窗的縮圖再按 Esc，預覽關閉；PDF 集合內頁同樣操作，第一次 Esc 只關閉預覽
  - 結果（2026-12-21，macOS 27.3，`main` 的 `ed17708` 加上 T1 尚未 commit 的修改，Release 建置，以 Apple Development 憑證簽章並安裝到 `/Applications`）：第一次測試時使用者回報換張正常，但預覽中按 Esc 有時關不掉，沒有記下當時的操作。Claude 以真的預覽視窗與程式送出的按鍵探測，開啟後與連續換張後 Esc 都能關閉，推測是點過歷史視窗後按鍵改由歷史視窗接收，因此補上 R9、E21（`CapsoTests` 549 個通過）。重建後使用者回報 Esc 與其他項目都正常，沒有逐項描述

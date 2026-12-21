# 歷史卡片工具列：task 文件

規格以[設計文件](../../specs/2026-12-20-history-card-toolbar-design.md)為準（R＝規則、E＝驗收範例、P＝探針），用語見[術語表](../../specs/glossary.md)。

每個 task 做完時都要符合[完成條件](../../../tdd.md#6-完成條件)，執行[驗證指令](../../../tdd.md#4-驗證指令)中的建置與 app 測試。沒有修改 package，不必執行 package 測試。執行 app 測試前，由使用者結束正式版並備份資料（tdd.md §4、§5）。

`CapsoTests` 在真正的 Capso app 內執行，是自動測試能到的最接近真實的一層。測試直接建立懸停中的卡片（`isHovered: true`），不模擬懸停事件；歷史資料用暫存目錄的 `HistoryStore(directory:)`，分享面板與儲存面板用替身。

- [x] **T1** 截圖與錄影卡片改用圖片下方的工具列
  - 狀態：已完成；必要
  - 範圍：
    - [x] 新增 `App/Sources/History/HistoryCardFooter.swift`（設計 4.1），並執行 `xcodegen generate`
    - [x] `HistoryItemView` 把操作圖示移到資訊列的位置；`HistoryItemActions` 改為一排，拖曳來源與上傳轉圈改用新尺寸
    - [x] 改寫 `testMoreThanFourItemButtonsWrapIntoRowsOfThree`，更新系統分享設計的 R10、E12 與 4.1 的歷史單張範例
    - [x] 把術語表的「資訊列」「工具列」備註中的「尚未實作」拿掉
  - 不含：PDF 集合卡片、類型標籤與頁碼、上傳失敗提示、操作的增減與順序
  - 介面變更：設計 4.1 的 `HistoryCardFooter`、`HistoryToolbarCell`、`HistoryItemView`、`HistoryItemActions`；負責的消費者是設計 4.3 標 T1 的各項
  - 依賴：無
  - 驗收：R1–R7（項目卡片）、E1–E6
  - 驗證層級：`CapsoTests` 新增案例。正向：E5，點擊按鈕角落後替身面板收到該張圖片。負向：E6，修改前先確認同一個測試會因為開啟分享而失敗；不點複製的舊位置，它會覆寫真實剪貼簿。E1、E4 以分享按鈕的定位 view 判斷位置與有無；E2、E3 量 `fittingSize`，E2 的 PDF 集合卡片由 T2 補。點擊類測試的視窗要比卡片高（165 pt 寬的卡片高 147 pt，現有 `makeWindow()` 只有 100 pt）。E9，以及資訊列與工具列不同時顯示（R1），由 T3 驗證

- [x] **T2** PDF 集合卡片改用同一種工具列
  - 狀態：已完成；必要
  - 範圍：
    - [x] `HistoryCollectionCard` 改用 `HistoryCardFooter` 與 `HistoryToolbarCell`，刪除 `cardActionButton` 內重複的外觀
    - [x] `HistoryCollectionCard` 與 `isHovered` 改為 internal
  - 不含：更換匯出圖示、右鍵選單、刪除確認
  - 介面變更：設計 4.1 的 `HistoryCollectionCard`
  - 依賴：T1（共用元件）
  - 驗收：R1–R7（PDF 集合卡片）、E2、E7、E8
  - 驗證層級：`CapsoTests` 新增案例，以 `HistoryCoordinator.savePanelPresentation` 的替身判斷儲存面板有沒有被要求。正向：E7。負向：E8，先只把型別改為 internal，確認它會因為要求儲存面板而失敗，再改版面。替身的 `chooseURL` 回傳 `nil`，而且 `schedule` 一定要執行收到的工作，否則共用的 `isPresenting` 不會復原。集合至少要有一頁圖檔存在，否則匯出會直接返回。匯出按鈕沒有可找的定位 view，以版面計算位置：三格共寬 76 pt 置中，匯出在中間。不點刪除按鈕，它會開啟 `NSAlert` 擋住測試，由 T3 驗證

- [x] **T3** 實機驗收
  - 狀態：已完成；必要
  - 範圍：
    - [x] Claude 建置測試版並提供完整的 fish 指令
    - [x] 使用者操作下列項目並告訴 Claude 結果，Claude 記錄在本文件
  - 介面變更：無；圖示不夠清楚或游標底色沒出現時，只改 `HistoryToolbarCell`，並重跑 app 測試
  - 依賴：T1、T2
  - 開始前：使用者結束正式版並備份資料（tdd.md §5）；測試版可能要重新授權螢幕錄製
  - 驗收（外部環境，使用者執行）：
    1. E9：深色與淺色外觀各看一次終端機截圖與白底截圖，游標逐一移過每個圖示（包含拖曳）
    2. 游標在卡片間移動時，清單不跳動
    3. 從工具列拖曳截圖到其他 app，以及複製、儲存、分享、編輯各一次
    4. PDF 集合卡片的開啟與匯出各一次；按刪除，出現確認視窗後按取消，集合仍在。集合內頁的工具列與拖曳排序正常，在圖片中央按兩下會開啟編輯
  - 結果（2026-12-21，macOS 27.3，`main` 的 `b657ddd` 加上 T1、T2 尚未 commit 的修改，Release 建置，以 Apple Development 憑證簽章並安裝到 `/Applications`）：使用者回報工具列沒有問題，沒有需要調整的項目。沒有逐項描述

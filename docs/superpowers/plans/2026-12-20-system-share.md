# 系統分享：task 文件

規格以[設計文件](../specs/2026-12-20-system-share-design.md)為準（R＝規則、E＝驗收範例），用語見[術語表](../specs/glossary.md)。

每個 task 做完時都要通過：

```fish
xcodegen generate
xcodebuild -project Capso.xcodeproj -scheme Capso -configuration Debug CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build
swift test --package-path Packages/SharedKit
xcodebuild test -project Capso.xcodeproj -scheme Capso -configuration Debug CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO -only-testing:CapsoTests
```

最後一項會在螢幕上短暫顯示測試視窗，執行前先告知使用者。`CapsoTests` 在真正的 Capso app 內執行，是自動測試能到的最接近真實的一層；macOS 分享面板本身到不了，測試把 `SystemShareSession.shared.picker` 換成替身（結束後還原），再從視窗內的 `SystemShareAnchorView` 觸發，不會開出真的面板。面板由 T4 驗收（使用者已確認）。測試用的歷史資料一律用暫存目錄的 `HistoryStore(directory:)`，不讀寫使用者的歷史。

- [ ] **T1** 共用的系統分享按鈕
  - 狀態：待實作；必要
  - 範圍：
    - [ ] `SystemShareButton`、`SystemShareSession`、`SystemSharePicker`、`SystemShareError`（設計 4.1）
    - [ ] `QuickAccessWindow.isClosing` 改為 `private(set)`，供 session 判斷 R5
    - [ ] 失敗提示的文字與 11 個語言的翻譯
  - 不含：任何畫面上的圖示
  - 介面變更：設計 4.1，以及 4.2 的 `isClosing`
  - 依賴：無
  - 驗收：R3–R6、E10、E11、E17；`onActiveChanged` 符合設計 4.1 的約定
  - 驗證層級：`CapsoTests` 新增案例。正向：檔案備妥後替身面板收到同一批檔案。負向：`files` 丟出錯誤時不開面板，並回報張數；準備期間的第二次按下不呼叫 `onActiveChanged`（E10）；準備期間隱藏視窗（E11）。另確認 `isPreparing` 在準備期間為 true、結束後為 false；取代分享時的回呼順序（E17 兩種情況）。按鈕本身還沒放上畫面，以測試視窗承載

- [ ] **T2** 左下角截圖卡片的分享圖示
  - 狀態：受 T1 阻擋；必要
  - 範圍：
    - [ ] `QuickAccessActionKind.systemShare` 與按鈕順序，更新 `QuickAccessActionLayoutTests`
    - [ ] 卡片圖示、標籤、輔助說明與 11 個語言的翻譯
    - [ ] 分享期間暫停自動關閉，且不影響另存新檔的暫停
    - [ ] 交給面板的檔案不隨卡片關閉刪除
  - 不含：錄影預覽卡片、右鍵選單、快捷鍵
  - 介面變更：設計 4.2 的 `QuickAccess*` 四項（`isClosing` 已在 T1 完成）
  - 依賴：T1
  - 驗收：R1–R5、R7、R8、E7–E10、E13、E15、E17–E19
  - 驗證層級：SharedKit 單元測試修改按鈕順序；`CapsoTests` 新增案例。正向：E7、E9 的已分享情況、E17、E19。負向：E9 的未分享情況、E10、E15、E18。E13 量 `toolbar`、`compactToolbar` 的 `fittingSize` 是否小於可用寬度，不量整張卡片，因為它的尺寸固定；E8 的真實面板由 T4 驗收

- [ ] **T3** 歷史記錄的單張與多張分享
  - 狀態：受 T1 阻擋；必要
  - 範圍：
    - [ ] `HistoryCoordinator.systemShareFiles(for:)`
    - [ ] 單張圖示與兩排版面（R9、R10）
    - [ ] 頂列圖示（R11、R12）、標籤與 11 個語言的翻譯
    - [ ] 歷史視窗預設寬度（R13）
  - 不含：錄影與 GIF、PDF 集合、頂列在窄視窗的既有問題
  - 介面變更：設計 4.2 的 `HistoryCoordinator`、`HistoryItemView`、`HistoryView`、`HistoryWindow`
  - 依賴：T1；和 T2 沒有先後
  - 驗收：R1–R4、R9–R13、E1–E6、E12、E14、E16
  - 驗證層級：`CapsoTests` 新增案例，使用真實的 `HistoryStore` 與圖檔。正向：E1、E3、E5、E6、E16。負向：E2、E4。E12、E14 量 `HistoryItemActions`、`HistoryFilterBar` 的 `fittingSize`。E14 以 `.environment(\.locale, …)` 逐一切換語言，並先確認法文寬度大於英文，證明語言真的有切換；Export PDF 與 Import PDF 目前沒有翻譯，各語言寬度相同

- [ ] **T4** 實機驗收
  - 狀態：受 T2、T3 阻擋；必要
  - 範圍：
    - [ ] Claude 建置測試版並提供完整的 fish 指令
    - [ ] 使用者操作下列項目並告訴 Claude 結果，Claude 記錄在本文件
  - 介面變更：無；驗收推翻假設時，依設計第 6 節只改 `SystemSharePicker.live`，並重跑完整測試
  - 依賴：T2、T3
  - 開始前：測試版和正式版使用相同的 bundle ID、設定與歷史資料夾。使用者先結束正式版，再備份 `~/Library/Application Support/com.awesomemacapps.capso`；測試版可能要重新授權螢幕錄製，換回正式版時可能要再授權一次。E2 的檔案遺失不在實機操作，避免動到真實歷史
  - 驗收（外部環境，使用者執行）：
    1. 在其他 app 工作時截圖，從左下角卡片分享到訊息或 AirDrop，對方收到正確圖片，卡片保留
    2. 開啟自動關閉，打開面板後按空白處取消：面板開著時卡片還在，取消後照設定秒數關閉
    3. 歷史單張分享；開面板後把游標移開，面板仍在
    4. 歷史選 3 張一起分享，對方收到 3 張
    5. 選取多張大圖分享時，畫面不凍結，準備期間分享圖示變淡
    6. 大、小卡片與歷史兩排按鈕看起來正常

# 術語表

| 術語 | 定義 | 程式碼名稱 | 備註 |
|---|---|---|---|
| 系統分享 | 把圖片檔交給 macOS 分享面板，由使用者選擇 AirDrop、訊息等目的地 | `SystemShareButton`、`SystemShareSession`、`.systemShare` | 程式碼一律用 `systemShare` 開頭，單用 `share` 的既有名稱指雲端分享；介面文字顯示「分享」 |
| 雲端分享 | 上傳到使用者設定的雲端空間並取得公開連結 | `ShareCoordinator`、`ShareKit`、`sharingAvailable` | 既有功能（Cloud Share） |
| 分享面板 | macOS 列出分享目的地的系統介面 | `SystemSharePicker`、`NSSharingServicePicker` | 不叫分享選單 |
| 截圖卡片 | 截圖後出現在螢幕角落的浮動視窗 | `QuickAccessWindow`、`QuickAccessView` | 既有功能（Quick Access，快速存取）；錄影的是 `RecordingPreviewWindow`，不同 |
| 分享檔 | 為系統分享產生、已交給分享面板的暫存圖片檔 | `systemShareFiles` | 與拖曳檔（`dragFileURL`）格式與存放目錄相同，但交出後不隨來源刪除 |
| 自動關閉 | 截圖卡片在設定秒數後自行關閉 | `quickAccessAutoClose`、`isAutoDismissHeld` | 程式內部也稱 auto-dismiss |

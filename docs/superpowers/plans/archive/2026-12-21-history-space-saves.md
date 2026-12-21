# 歷史空白鍵誤觸儲存：task 文件

用語見[術語表](../../specs/glossary.md)。這是 bug 修正，沒有獨立的設計文件，規則與驗收範例寫在本文件。

每個 task 做完時都要符合[完成條件](../../../tdd.md#6-完成條件)，執行[驗證指令](../../../tdd.md#4-驗證指令)中的建置與 app 測試。沒有修改 package，不必執行 package 測試。執行 app 測試前，由使用者結束正式版並備份資料（tdd.md §4、§5）。

## 問題

在截圖歷史選取項目後按空白鍵，有時不是開啟預覽，而是出現儲存面板。

2026-12-21 的調查結果：

- 空白鍵在縮圖格只綁定預覽。會開儲存面板的按鈕有卡片工具列的 ⬇（`HistoryItemView`）、日期分組標題右邊的「Export Screenshots as PDF」（`doc.richtext`）與頂列的匯出 PDF，另外還有右鍵選單的「Save to...」。
- 使用者的 Mac 開著鍵盤導覽（`AppleKeyboardUIMode=2`），歷史視窗的按鈕可以取得鍵盤焦點，空白鍵會按下有焦點的按鈕。
- 用滑鼠點按鈕不會把焦點從縮圖格移走（探針點過 ⬇ 與日期標題的匯出）。
- 隱藏再顯示、關閉再顯示歷史視窗後，焦點仍在縮圖格。
- 原因（T1）：在縮圖格按 Tab，第一站是日期分組標題的「Export Screenshots as PDF」，這時按空白鍵就開出「Capso <日期>.pdf」的儲存面板。之後的 Tab 依序經過篩選、頂列分享、匯出、匯入、清除歷史，再回到縮圖格；在 PDF 集合內頁，Tab 後按空白鍵會按下返回並離開集合。
- 另外，第一次開啟歷史視窗時，焦點在第一個篩選按鈕「All」，空白鍵按下它，不會開啟預覽。
- ⌃Tab、⌥Tab 也會把焦點移到按鈕上（review 重現）。
- 打開 PDF 集合、還沒點頁面時，沒有 view 接收按鍵，方向鍵沒有作用。
- 使用者不記得看到的檔名，所以沒有排除工具列 ⬇ 的可能；修正後所有按鈕都不會從 Tab 取得焦點，兩種都涵蓋。
- 不涵蓋：VoiceOver 的游標，或系統設定「全鍵盤控制」（Full Keyboard Access）仍可能把焦點放到按鈕上。使用者用的是鍵盤導覽（`AppleKeyboardUIMode`）。
- T3 實機驗收時仍重現（2026-12-21）：點到別的 app 再點回來，焦點落在頂列的「Export PDF」，空白鍵開出儲存面板。測試裡切換 app 沒有重現這段焦點移動，所以 T4 改成不論焦點在哪，空白鍵都由視窗攔下來開預覽。
- 儲存面板以 `runModal()` 開啟，開著時整個 app 只處理它的事件；面板被擋到其他視窗後面時，區域與視窗擷取都沒有反應（使用者在上游 1.4.1 版本驗證；裝了 T4 的測試版後也遇到，當時開著儲存面板）。T5 把歷史視窗的儲存面板改成附在歷史視窗上的 sheet。
- 同一個焦點問題也造成：焦點不在縮圖格時，預覽中按方向鍵沒有作用（[預覽換張](2026-12-20-history-quick-look-navigation.md)的 review 項目 F2）。

## 規則與驗收範例

- R1：歷史視窗（含 PDF 集合內頁）中，Tab 不論按著哪些修飾鍵（⇧、⌃、⌥）都不移動鍵盤焦點，空白鍵與方向鍵留在縮圖格。代價：開著鍵盤導覽時，不能用 Tab 走到歷史視窗的按鈕，只能用滑鼠（使用者已確認，2026-12-21）。
- R2：卡片工具列的 ⬇、日期標題與頂列的匯出，以及右鍵選單「Save to...」，用滑鼠操作時仍然開啟儲存面板。
- R3：縮圖格出現時取得鍵盤焦點：開啟歷史視窗、打開 PDF 集合、離開集合回到主畫面。目前的篩選沒有任何項目時沒有縮圖格，焦點仍在第一個篩選按鈕「All」，空白鍵會把篩選改成 All；不會開儲存面板，所以不另外處理。
- R4：歷史視窗收到不帶 ⌘、⌃、⌥ 的空白鍵時，一律開關目前畫面（主畫面或 PDF 集合內頁）選取項目的預覽，不交給有焦點的 view。代價：開著鍵盤導覽時，空白鍵不能按下歷史視窗的任何按鈕（篩選、匯出、分享、集合卡片），只能用滑鼠或 Return；VoiceOver 的 VO-Space 帶 ⌃⌥，不受影響。按住空白鍵的自動重複不切換預覽。
- R5：歷史視窗要求的儲存面板（「Save to...」、日期標題與頂列的匯出、集合匯出）以 sheet 附在歷史視窗上，開著時 Capso 不進入 modal，擷取照常可用。沒有可見的歷史視窗時照舊以 `runModal` 開啟。其他地方的儲存面板不變。sheet 開著時不佔住 `SavePanelPresentation.isPresenting`，其他地方仍可開儲存與開啟面板（review 項目）。
- E1：選第 3 張後按 Tab 再按空白鍵，開啟預覽 3，沒有要求儲存面板；⇧Tab、⌃Tab、⌥Tab 也一樣。PDF 集合內頁點第 1 頁後按 Tab 再按空白鍵，預覽第 1 頁，仍在集合內。
- E2：預覽 3 開著時按 Tab 再按 →，預覽換成 4。
- E3：點 ⬇ 與右鍵選單「Save to...」各一次，都要求儲存面板。
- E4：篩選為 Screenshots 時開啟歷史視窗，不點選就按空白鍵，篩選不變；再按 → 與空白鍵，預覽第 1 張。
- E5：打開 PDF 集合，不點頁面就按 → 與空白鍵，預覽第 1 頁，仍在集合內。
- E6：選第 3 張後把焦點移到按鈕上，按空白鍵，開啟預覽 3，沒有要求儲存面板。PDF 集合內頁點第 1 頁後清掉焦點，按空白鍵預覽第 1 頁。
- E7：歷史視窗開著時匯出 PDF，儲存面板是歷史視窗的 sheet，`NSApp.modalWindow` 為 nil；sheet 開著時另一個儲存請求仍會開面板；按取消後不再有待處理的請求。

## Task

- [x] **T1** 重現焦點離開縮圖格的操作
  - 狀態：已完成（2026-12-21）；必要
  - 範圍：
    - [x] 使用者在開著鍵盤導覽的情況下，回報出現儲存面板前的操作。使用者沒有記下，改由 Claude 用探針找出路徑
    - [x] Claude 用探針重現，記下操作步驟與當時取得焦點的 view（見「問題」）
  - 介面變更：無
  - 依賴：無
  - 驗收：`CapsoTests` 穩定重現：Tab 後按空白鍵，替身儲存面板收到 PDF 的檔名（修正前的失敗輸出是「Capso 2023-11-15.pdf」；日期依本機時區，UTC+8）
  - 結果：探針在真的 `HistoryWindow` 上執行（暫存資料、替身預覽與 `savePanelPresentation`），記錄每一步的 `firstResponder`。螢幕鎖定時跑的兩次結果不採用

- [x] **T2** 空白鍵與方向鍵交給縮圖格
  - 狀態：已完成（2026-12-21）；必要
  - 範圍：
    - [x] 先寫重現測試（E1、E2、E4、E5），確認它以預期原因失敗
    - [x] `HistoryNSWindow.sendEvent` 丟掉所有 Tab 的 keyDown；縮圖格出現時取得焦點（`HistoryView`、`HistoryCollectionDetailView`）
  - 不含：縮圖格的選取規則；預覽換張的行為；按鈕在滑鼠操作下的行為
  - 介面變更：無對外介面。`HistoryNSWindow` 新增 `sendEvent` 覆寫；`HistoryView` 與 `HistoryCollectionDetailView` 的縮圖格各加上 `onAppear`（上游檔案，各 1 行加 1 行註解）。⌘Tab 由系統處理，送不到這個視窗。`selectNextKeyView` 的覆寫與 `.defaultFocus` 試過無效：SwiftUI 自己移動焦點，`.defaultFocus` 沒有改變開啟時的焦點
  - 依賴：T1；預覽換張的 T1 已 commit（兩者都改 `HistoryView.swift`）
  - 驗收：R1–R3、E1、E2、E4、E5；E3 的滑鼠路徑不經過這次修改，由 T3 驗收
  - 驗證層級：`CapsoTests`。前提：系統設定開著鍵盤導覽（沒開時按鈕拿不到焦點，測試會略過），視窗要先成為 key window，Tab 才會移動焦點（螢幕鎖定時無法執行）。以 `HistoryCoordinator.savePanelPresentation` 的替身判斷有沒有要求儲存面板，預覽用替身 `HistoryQuickLookPanel`

- [x] **T4** 空白鍵由視窗攔下
  - 狀態：已完成（2026-12-21）；必要
  - 範圍：
    - [x] 先寫重現測試（E6），確認它以預期原因失敗：修正前開出「Capso 2023-11-15.pdf」的儲存面板，集合內頁沒有開預覽
    - [x] `HistoryNSWindow.sendEvent` 攔下空白鍵，呼叫 `HistoryQuickLook.space`；目前畫面的縮圖格經由 `followSelection` 設定它。縮圖格原本的 `onKeyPress(.space)` 移除
  - 介面變更：`HistoryQuickLook` 新增 `space`；`HistoryView` 與 `HistoryCollectionDetailView` 各移除 `onKeyPress(.space)`（上游檔案）
  - 依賴：T2
  - 驗收：R4、E6，以及原有的 E1、E4、E5
  - 驗證層級：`CapsoTests`

- [x] **T5** 儲存面板不讓 Capso 進入 modal
  - 狀態：已完成（2026-12-21）；必要
  - 範圍：
    - [x] 先寫重現測試（E7），確認它以預期原因失敗（修正前以 `runModal` 開啟）
    - [x] `SavePanelPresentation` 新增 `begin`（上游檔案，設定時取代 `chooseURL`）；`HistoryWindow.swift` 新增 `SavePanelPresentation.historySheet`；`HistoryCoordinator.savePanelPresentation` 預設改用它（上游檔案，1 行）
  - 不含：其他視窗的儲存與開啟面板（Quick Access、編輯器、偏好設定、匯入 PDF）
  - 介面變更：`SavePanelPresentation.begin`、`SavePanelPresentation.historySheet`
  - 依賴：T4
  - 驗收：R5、E7
  - 驗證層級：`CapsoTests`（測試開真的儲存面板 sheet，再以取消關閉）

- [x] **T3** 實機驗收
  - 狀態：已完成（2026-12-21）；必要
  - 範圍：
    - [x] Claude 建置測試版並提供完整的 fish 指令（2026-12-21，`d479216` 加上 T2 尚未 commit 的修改，Release，以 Apple Development 憑證簽章）
    - [x] 第一次驗收（2026-12-21）：點到別的 app 再點回來，空白鍵仍開出儲存面板，改由 T4 處理
    - [x] Claude 建置含 T4 的測試版（2026-12-21，`46badaa` 加上 T4 尚未 commit 的修改）
    - [x] Claude 建置含 T5 的測試版（2026-12-21）
    - [x] 使用者操作下列項目並告訴 Claude 結果，Claude 記錄在本文件
  - 介面變更：無
  - 依賴：T2、T4、T5
  - 開始前：使用者結束正式版並備份資料（tdd.md §5）；測試版可能要重新授權螢幕錄製
  - 驗收（外部環境，使用者執行）：
    1. 開著鍵盤導覽，點一張縮圖後按幾次 Tab、⇧Tab、⌃Tab，再按空白鍵，只開關預覽，不出現儲存面板；按方向鍵會換張
    2. PDF 集合內頁同樣操作，空白鍵只開關預覽，不離開集合；剛打開集合、不點頁面就按 →，選取第 1 頁
    3. 從選單列開啟歷史視窗，不點選就按 →，選取第一張（焦點在縮圖格）
    4. 點 ⬇、日期標題的匯出與右鍵選單「Save to...」各一次，都出現儲存面板，按取消
    5. 選一張縮圖，點到別的 app 再點回歷史視窗（包括點在頂列附近），按空白鍵，只開關預覽
    6. 按日期標題的匯出，儲存面板從歷史視窗標題列下方展開；不關面板，點別的 app 後做一次區域擷取與視窗擷取，都正常；回到歷史視窗按取消
  - 結果：使用者在含 T4、T5 的測試版上驗收，回報正常（2026-12-21）

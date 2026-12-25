# Capso：TDD 與驗證

> 各功能的規則與驗收範例見 [specs/](superpowers/specs/)，任務見 [plans/](superpowers/plans/)。

## 1. 適用範圍

- `Packages/` 的邏輯，以及 `App/` 中決定行為的部分（coordinator、視窗狀態、檔案準備、送出條件）依本文件的 TDD 循環開發。
- 純視覺排版不強制 TDD。會造成按鈕被裁切的尺寸問題要有測試，量測內層 view 的 `fittingSize`，不量固定尺寸的外框。
- macOS 系統介面（分享面板、權限視窗、真實的螢幕擷取）自動測試到不了，以 §5 的實機驗證為準。
- 問題只能在實機重現時，先記下重現步驟，修完照同樣步驟確認。

## 2. 開發循環

1. **Red**：先寫描述預期行為的測試，實際執行並確認它因為還沒實作而失敗。型別還沒定義、無法編譯時，先補最小的空殼，讓測試能編譯但斷言失敗。
2. **Green**：只寫足以通過測試的最小實作。
3. **Refactor**：測試保持通過，只整理這次新增或修改的程式碼。

每個循環只處理一個小而明確的行為。測試名稱要寫出情境和預期結果。

## 3. 測試規則

- package 的新測試用 Swift Testing，`App/Tests` 用 XCTest。修改既有測試檔時沿用該檔的寫法，少數 package 測試檔用的是 XCTest。
- 不依賴測試順序、外部網路或其他測試留下的狀態。
- 新測試使用下列隔離方式：

  | 邊界 | 測試時的做法 |
  |---|---|
  | 截圖歷史 | `HistoryStore(directory:)` 指向暫存目錄，並傳入 `HistoryCoordinator(settings:store:)`。省略 `store` 會開啟使用者真實的歷史 |
  | 設定 | `AppSettings(defaults:)` 搭配 `UserDefaults(suiteName: temporaryDefaultsSuite("測試名稱"))`。不直接用 UUID 當 suite 名稱：plist 會寫進 `~/Library/Preferences`，`removePersistentDomain` 只清空內容，空檔會一直累積 |
  | 剪貼簿 | 自建名稱的 `NSPasteboard`，不用 `.general` |
  | 系統面板 | 可替換的呈現介面，例如 `SavePanelPresentation`；不開出真的面板 |
  | 游標位置 | 注入 `pointerLocation`，不移動真實游標 |
  | 檔案 | 測試自己建立的暫存目錄，結束後移除 |

- 例外：經由真實截圖卡片流程的測試，檔案會寫進系統暫存區的 `com.lifeisgoodlabs.Capso/QuickAccessDragFiles`，正式版也使用這個目錄，產生檔案時還會清掉其中超過 24 小時的檔案。這類測試以 UUID 當檔名，結束後只刪除自己的檔案。原因：要換掉目錄得在三個上游檔案加參數，而正式版每次產生拖曳檔也會做同樣的清理。要完全隔離時，在 repo 外的副本把 `QuickAccessDragFileStore` 的目錄名稱換掉再執行。
- 用到共用物件的替身時，測試結束後還原。
- 非同步與檔案流程要涵蓋成功、失敗，以及進行中被取消或視窗關閉的情況。
- 設計文件的驗收範例要有對應測試，測試名稱或註解標出編號，例如 `E2`。只能實機驗證的範例依 task 文件處理。
- 不能用刪除、略過或放寬有效斷言的方式讓實作通過。

## 4. 驗證指令

在專案根目錄執行（fish 也能直接用）。新增、刪除原始碼檔案或修改 `project.yml` 後，先重新產生專案：

```sh
xcodegen generate
```

建置 app：

```sh
xcodebuild -project Capso.xcodeproj -scheme Capso -configuration Debug CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build
```

測試有修改的 package，以及依賴它的 package，把 `SharedKit` 換成對應名稱：

```sh
swift test --package-path Packages/SharedKit
```

測試 app。執行前先取得使用者同意（AGENTS.md「開發流程」），並由使用者結束正式版、備份資料（範圍見 §5）：

```sh
xcodebuild test -project Capso.xcodeproj -scheme Capso -configuration Debug CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO -testLanguage en -only-testing:CapsoTests
```

- `-testLanguage en` 不能省略：部分上游測試直接比對英文介面文字，在中文系統上會失敗。
- app 測試會在螢幕上顯示視窗。部分上游測試沒有隔離資料，會開啟真實的截圖歷史，或暫時改寫真實設定後還原；中途中斷時可能來不及還原。
- 螢幕鎖定時不執行 app 測試。原因：測試 app 無法成為前景，需要鍵盤焦點的上游測試會大量失敗或略過（「The test host could not be activated」），結果不能採用。執行前用 `ioreg -n Root -d1 | grep CGSSessionScreenIsLocked` 確認沒有 `=Yes`。
- 歷史視窗鍵盤焦點的測試（`HistoryQuickLookTests` 中用 `showKeyWindow` 的），以及截圖卡片的 `testSpacePreviewsWhicheverButtonOfTheCardHasTheKeys`，需要系統設定開著鍵盤導覽，沒開時略過。原因：沒開時按鈕拿不到焦點，測試不論有沒有修正都會通過。執行期間不要操作這台 Mac：焦點被搶走時 `showKeyWindow` 會逾時，預覽相關的測試也可能失敗，這樣的結果不採用，要重跑。
- `ShareKit` 的測試會覆寫系統剪貼簿，單獨執行或測試全部 package 前，都要先告知使用者。
- 關閉簽章的參數和 CI 相同；專案預設的簽章憑證屬於上游作者，本機沒有。
- 修改 `SharedKit` 或同步上游後，測試全部 package（fish）：

  ```fish
  for p in Packages/*; swift test --package-path $p; or break; end
  ```

- CI 只測試部分 package，不能以 CI 通過代替本機檢查。
- `OCRKit` 的 `OllamaRealTests` 連這台 Mac 上的真實 Ollama（`127.0.0.1:11434`）。Ollama 沒有執行或還沒下載 PaddleOCR-VL 1.5 時，整組略過並在輸出註明原因，所以 CI 一律略過。修改 Ollama 相關程式時，本機要在 Ollama 執行、模型已下載的狀態下跑一次，並確認輸出不是 skipped：

  ```fish
  swift test --package-path Packages/OCRKit --filter OllamaRealTests
  ```

  測試不會啟動 Ollama，也不會真的下載模型；用到的圖片在 `Packages/OCRKit/Tests/OCRKitTests/Resources`，都是自製內容。其中下載失敗的案例要求 Ollama 下載一個不存在的模型名稱，Ollama 會因此向模型網站查詢；沒有網路時一樣會失敗並帶出原因，所以結果不受網路影響。
- `SharedKit` 的 `ClipboardPinContentReaderTests` 以系統文字辨識檢查結果，偶爾會以 `e5rtError` 失敗。只有這個錯誤時可以重跑，並在回報中說明；其他失敗要查明原因。

## 5. 需要使用者配合的驗證

實機驗證的項目、步驟與執行的人寫在各功能的 task 文件，結果（日期、環境、觀察到的現象）也記在那裡。

- 執行前先說明範圍和需要使用者做的事，取得同意後才開始。
- 自己建置的 app 和正式版共用設定與歷史資料，也可能需要重新授權螢幕錄製。開始前由使用者結束正式版，並備份 `~/Library/Application Support/com.awesomemacapps.capso` 與 `~/Library/Preferences/com.awesomemacapps.capso.plist`。
- 沒有執行的項目在收尾時列在「未執行或未同步」，不能寫成通過。

## 6. 完成條件

一項修改至少符合以下條件才算完成：

- 新增或調整的行為有測試，而且這些測試先以預期原因失敗過。
- §4 適用的建置與測試都通過，沒有新增編譯警告。只改文件時不必執行。
- 對應的驗收範例已有測試或實機驗證結果；還沒驗證的項目明確列出。
- 新增或修改的測試沒有讀寫使用者的歷史、設定或剪貼簿。
- sub-agent review 成立的問題都已修正。
- 設計、task 與術語文件已同步。

## 7. 安裝版本的版本號與 tag

建置要安裝到 `/Applications` 的版本時適用；平常驗證用的 Debug 建置不用。

| 項目 | 格式 | 範例 |
|---|---|---|
| 版本號 | 沿用 `project.yml` 的 `MARKETING_VERSION` | `1.4.1` |
| build 號 | `<CURRENT_PROJECT_VERSION>.<建置日期>` | `78.20261221` |
| git tag | `cash-<版本號>-<建置日期>` | `cash-1.4.1-20261221` |

同一天的第二版起，build 號與 tag 都在最後加上 `.2`、`.3`，例如 `78.20261221.2`、`cash-1.4.1-20261221.2`。

- build 號在建置時以參數傳入，不寫進 `project.yml`。原因：上游每次發版都會改這個檔案的版本欄位，寫進去會讓每次合併都衝突。在 Release 建置的 `xcodebuild` 指令加上這個參數（fish）：

  ```fish
  CURRENT_PROJECT_VERSION=(string match -rg 'CURRENT_PROJECT_VERSION: "([^"]+)"' < project.yml).(date +%Y%m%d)
  ```

- 從已 commit、沒有未提交修改的狀態建置，安裝後在該 commit 打附註 tag（`git tag -a`）。原因：tag 要能對應到實際安裝的程式碼。
- tag 不用 `v` 開頭。原因：push `v*` 會觸發上游的發版流程（`.github/workflows/build-release.yml`），也會和官方的 tag 混淆。
- push tag 和 `git push` 一樣，要先取得使用者同意。
- 更新版本不能改掉使用者的快捷鍵與設定。在 app 測試之前、app 測試之後，以及安裝並啟動新版本之後，各匯出一次設定並逐項比對；有任何一項不同就停下來問使用者，不自行還原或繼續安裝。系統權限被重設不在此限。原因：自建版和正式版共用同一份設定，部分上游測試會碰到真實設定，換簽章也可能讓設定讀不到；分段比對才能知道是哪一步造成的。匯出指令（fish）：

  ```fish
  defaults export com.awesomemacapps.capso /tmp/capso-prefs-(date +%H%M%S).plist
  ```

  比對前先排除 `NS`、`SU` 開頭的鍵，以及 `lastCaptureSelection`、`lastRecordingArea`：這些是視窗位置、更新檢查和上次選取的範圍，平常使用就會變動。

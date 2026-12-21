# 擷取文字首次等待：task 文件

規格以[設計文件](../../specs/2026-12-20-ocr-first-use-wait-design.md)為準（R＝規則、E＝驗收範例、P＝探針），用語見[術語表](../../specs/glossary.md)。

每個 task 做完時都要符合[完成條件](../../../tdd.md#6-完成條件)，並執行[驗證指令](../../../tdd.md#4-驗證指令)中的建置、`OCRKit` 測試與 app 測試。執行 app 測試前，由使用者結束正式版並備份資料（tdd.md §4、§5）。macOS 剛更新時先等正式版預熱或編譯完，避免兩個程序同時編譯（P5）。

- [x] **T1** 同步上游 `v1.4.0`
  - 狀態：已完成；必要。`v1.4.0` 由 `b486b12` 合入；2026-12-20 測試 12 個 package 與 app（510 個，2 個因為需要兩個螢幕而略過）全部通過
  - 範圍：
    - [x] 依 AGENTS.md「與上游同步」，以 merge 合入 `v1.4.0`，獨立成一個 commit
    - [x] 測試全部 package 與 app，記下結果
  - 不含：任何功能修改。衝突牽涉行為取捨時由使用者決定
  - 介面變更：無
  - 依賴：無。開工條件：工作目錄乾淨、沒有其他 session 正在這個 repo 實作，使用者同意加入 `upstream` remote 並同意 merge commit
  - 驗收：`git merge-base --is-ancestor v1.4.0 HEAD` 成功；全部測試通過，或失敗項目已確認是上游既有問題並告訴使用者
  - 驗證層級：package 測試與 `CapsoTests`，只當迴歸

- [x] **T2** 啟動時預熱 QR 碼偵測與三個模型組
  - 狀態：已完成；必要。E2 在 2026-12-20 量測 3 次，每張圖 0.05–0.15 秒
  - 範圍：
    - [x] `TextRecognizer.prewarm()` 先偵測一次 QR 碼，再依序辨識中日文、英文、阿拉伯文三張圖，刪除 `makeBlankImage`
    - [x] 刪除 `shouldSkipPrewarm`，`AppDelegate` 一律預熱；測試 host 仍不預熱
    - [x] `prewarm()` 的註解寫明為什麼用文字圖，以及為什麼不能在另一個程序預熱（P5）
  - 不含：`OCRFallbackRouter`、helper 與辨識設定
  - 介面變更：設計第 4 節的 `prewarm()`、`shouldSkipPrewarm`；負責的消費者是 `AppDelegate`
  - 依賴：T1
  - 驗收：R1、R2、E1、E2、E3
  - 驗證層級：`OCRKit` 測試新增案例。正向：E1，使用真實 Vision。負向：E3，注入錯誤。E2 以 repo 外的執行檔量測。`AppDelegate` 的接線由 T4 的 E9、E10 驗證，因為測試 host 不會執行到

- [x] **T3** 進度提示與只採用最新一次
  - 狀態：已完成；必要
  - 範圍：
    - [x] 新增 `App/Sources/OCR/OCRRequestRunner.swift`
    - [x] `ToastWindow` 新增 `showProgress`，並能顯示在全螢幕 app 上
    - [x] `performInstantOCR`、`beginVisualOCR` 共用一個 runner，進度文字沿用 `Recognizing text…`
  - 不含：其他 toast 的文字與時間、逾時、翻譯流程
  - 介面變更：設計第 4 節的 `OCRRequestRunner`、`ToastWindow`、`OCRCoordinator`
  - 依賴：T1
  - 驗收：R3–R6、E4–E7、E11、E12；截圖完成前不顯示進度提示（R3）
  - 驗證層級：`CapsoTests` 新增案例。E4–E7 用可控制完成時間的替身，不依賴真實辨識速度。真實 Vision 的正向與負向是 E12，只驗結果，不驗時間，並以 `ToastWindow.message` 分辨進度提示與結果；測試結束前等所有辨識完成。框選到剪貼簿需要螢幕錄製授權，沒有自動化測試層，由 T4 驗證

- [x] **T4** 安裝到本機並實機驗收
  - 狀態：已完成；必要
  - 範圍：
    - [x] Claude 建置並簽章
    - [x] 使用者在設定關閉「自動檢查更新項目」與「自動安裝更新項目」，否則官方版會蓋掉自建版，然後結束 Capso
    - [x] Claude 備份、安裝並重設授權
    - [x] 使用者開啟 Capso，重新授權螢幕錄製；用到輔助使用、輸入監控、攝影機或麥克風時再授權
    - [x] 依「實機步驟」驗收，把日期、環境與結果記在本文件
  - 不含：公證、發佈、改 bundle id
  - 介面變更：無
  - 依賴：T2、T3。開工條件：使用者在場
  - 驗收：E8、E9、E10、E13、E14
  - 驗證層級：外部環境（使用者的 Mac），使用者操作，Claude 檢查快取
  - 結果（2026-12-21，macOS 27.3（26C62））：安裝在 `/Applications` 的是 2026-12-21 08:14 的建置，含 T2、T3 的程式碼，以 Apple Development 憑證簽章、沒有 `get-task-allow`。使用者確認首次擷取時看得到「正在辨識文字…」、結果正常，沒有需要調整的項目；沒有逐項描述 E8、E13、E14。Claude 確認模型快取有 `E654`、`C923`、`1EEB`、`68B6` 與 `E693`（E10）。`~/Applications-backup/capso-official` 沒有官方版備份

## 實機步驟

E8 與 E9 各自準備一次：

1. 使用者結束 Capso，Claude 用 `pgrep -x Capso` 確認已結束。
2. Claude 刪除 `~/Library/Caches/com.awesomemacapps.capso/com.apple.e5rt.e5bundlecache`。只刪這裡時每組約重新編譯 3 秒，共約 8 秒（P6）。
3. 使用者開啟 Capso，立刻操作。

- **E9**：擷取一段中文。出現「正在辨識文字…」並持續到結果出現，剪貼簿內容正確。結果在 0.5 秒內出現，代表剛好錯過編譯，重做一次。
- **E8**：擷取一段中文，看到提示後再次啟動擷取文字，按 Esc。第一次的結果仍會複製。按 Esc 前結果已出現時重做一次。
- **E10**：開啟 Capso 後等 30 秒讓預熱完成，Claude 確認快取目錄有 P7 的四個代號（`E654`、`C923`、`1EEB`、`68B6`；macOS build 不同時代號可能不同），再分別擷取中文、英文、阿拉伯文。`E693` 是 QR 碼偵測，也應該存在。
- **E13**：在 E9 的等待期間，用 Capso 截取含提示的區域，圖中沒有提示。來不及時另做一次準備。
- **E14**：Safari 進入全螢幕後擷取一段文字，看得到結果訊息。

## T4 指令

存成 repo 外的 fish 檔案執行，任何一步失敗就停止。建置只接受剛好一張未撤銷的 Apple Development 憑證；`CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO` 避免帶入除錯用的 `get-task-allow`：

```fish
set id (security find-identity -v -p codesigning | string match -rg '^\s*\d+\) ([0-9A-F]{40}) "Apple Development: [^"]*"$')
test (count $id) -eq 1; or begin; echo "需要剛好一張可用憑證"; exit 1; end
set team (security find-certificate -a -Z -p | awk -v id=$id '/SHA-1/{h=$3} /BEGIN/{f=(h==id)} f' | openssl x509 -noout -subject | string match -rg 'OU ?= ?([A-Z0-9]+)')
test (count $team) -eq 1; or begin; echo "讀不到憑證的 Team ID"; exit 1; end
xcodegen generate; or exit 1
xcodebuild -project Capso.xcodeproj -scheme Capso -configuration Release -derivedDataPath build CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=$id DEVELOPMENT_TEAM=$team CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build; or exit 1
codesign --verify --strict --deep build/Build/Products/Release/Capso.app; or exit 1
```

安裝。已有官方版備份時代表是重裝，只取代自建版，不動備份：

```fish
pgrep -x Capso; and begin; echo "請先結束 Capso"; exit 1; end
set backup ~/Applications-backup/capso-official
pgrep -f 'Sparkle.*(Updater|Autoupdate)|Autoupdate'; and begin; echo "更新程式還在執行，請稍後再試"; exit 1; end
if not test -d $backup
    echo "備份官方版 "(defaults read /Applications/Capso.app/Contents/Info CFBundleShortVersionString)
    mkdir -p $backup; or exit 1
    ditto ~/Library/"Application Support"/com.awesomemacapps.capso $backup/ApplicationSupport; or exit 1
    cp ~/Library/Preferences/com.awesomemacapps.capso.plist $backup/; or exit 1
    mv /Applications/Capso.app $backup/Capso.app; or exit 1
else
    test -d $backup/Capso.app; or begin; echo "備份不完整，請先檢查 $backup"; exit 1; end
    rm -rf /Applications/Capso.app
end
ditto build/Build/Products/Release/Capso.app /Applications/Capso.app; or exit 1
for service in ScreenCapture Accessibility ListenEvent
    tccutil reset $service com.awesomemacapps.capso
end
```

還原成官方版。只在 1.4.0 的設定或歷史無法使用時才還原資料，因為會失去安裝後新增的截圖歷史：

```fish
pgrep -x Capso; and begin; echo "請先結束 Capso"; exit 1; end
set backup ~/Applications-backup/capso-official
test -d $backup/Capso.app; or exit 1
rm -rf /Applications/Capso.app
ditto $backup/Capso.app /Applications/Capso.app; or exit 1
for service in ScreenCapture Accessibility ListenEvent
    tccutil reset $service com.awesomemacapps.capso
end
# 需要還原資料時再執行：
# defaults import com.awesomemacapps.capso $backup/com.awesomemacapps.capso.plist
# mv ~/Library/"Application Support"/com.awesomemacapps.capso $backup/ApplicationSupport-1.4.0
# ditto $backup/ApplicationSupport ~/Library/"Application Support"/com.awesomemacapps.capso
```

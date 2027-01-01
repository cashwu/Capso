# AGENTS.md

本文件提供 AI coding agent 在這個 Capso repository 工作時共用的背景與規則。

這裡是 [lzhgus/Capso](https://github.com/lzhgus/Capso)（以下稱「上游」）的個人 fork：只加使用者自己要的功能，不送 PR 回上游，並定期把上游的更新合併進來。

文件：

- [docs/tdd.md](docs/tdd.md)：TDD 循環、測試隔離規則、驗證指令與完成條件。
- [docs/superpowers/specs/](docs/superpowers/specs/)：各功能的設計，包含不做清單、行為規則、介面變更與驗收範例。
- [docs/superpowers/plans/](docs/superpowers/plans/)：各功能的 task，包含範圍、依賴、驗收條件與完成狀態。全部完成的移到 [archive/](docs/superpowers/plans/archive/)。
- [glossary.md](docs/superpowers/specs/glossary.md)：術語與對應的程式碼名稱，命名衝突時以它為準。
- [README.md](README.md)、[CONTRIBUTING.md](CONTRIBUTING.md)：上游的產品介紹、架構與環境安裝說明。

## 專案概觀

Capso 是原生 macOS 截圖與螢幕錄影工具（SwiftUI + AppKit，Swift 6，最低支援 macOS 15），以選單列 app 執行。`project.yml` 由 XcodeGen 產生 Xcode 專案，`Capso.xcodeproj` 不進版控。

設計文件描述的是目標，不是現況；進度以 task 文件的勾選狀態為準。不要假設還沒實作的元件已經存在，也不要在沒被要求時做超出目前 task 範圍的功能。

## Repository 結構

```text
Capso/
├── project.yml            # XcodeGen 專案定義
├── App/
│   ├── Sources/           # 依功能分目錄：coordinator、視窗與 SwiftUI view
│   ├── Resources/         # Info.plist、圖示與翻譯（Localizable.xcstrings）
│   └── Tests/             # CapsoTests（XCTest），在 Capso app 內執行
├── Packages/<Kit>/        # 核心邏輯的 Swift package，各自有測試
└── docs/                  # 這個 fork 的開發文件
```

各 package 的用途見 README.md 的 Architecture。

## 與上游同步

- 新功能優先放在新檔案，對上游既有檔案只做必要的最小修改。不順手重構、改名、搬移檔案或重新排版，也不加入格式化工具。原因：和上游的差異越大，每次合併的衝突越多。
- 不修改上游的 README、CONTRIBUTING 與 `.github/`。這個 fork 自己的說明寫在 `docs/`。原因：這些檔案上游常更新，改了每次同步都要解衝突。
- 只在使用者要求時同步。以 `git cherry-pick -x` 依序帶入上游尚未帶入的 commit，預設帶到最新正式版的 tag，不用 merge。上游的 commit 不和自己的功能修改混在一起，也不改寫已 push 的歷史，這樣出問題時能分清是上游還是自己的修改。cherry-pick 不會移動 merge base，起點要看 `git log` 裡最後一個 `cherry picked from commit` 標註的上游 commit。上游的 remote 名稱是 `upstream`（`https://github.com/lzhgus/Capso.git`），不存在時先取得使用者同意再加入。帶入後執行 tdd.md 的完整驗證。
- 保持自動更新停用（`AppDelegate.updateManager` 為 `nil`），不改 Sparkle 的其他程式碼。原因：更新來源是上游的正式版，安裝後會蓋掉這個 fork 的功能；要更新就合併上游後重新建置。
- 衝突牽涉行為取捨時，說明兩邊的差異並由使用者決定。上游若修改了這裡已刪除的文件，維持刪除。

## 開發流程

- 依 [tdd.md](docs/tdd.md) 的 Red／Green／Refactor 開發，修 bug 前先寫能重現問題的測試。原因：先看到測試以預期原因失敗，才能確認它真的驗到新行為。
- 在這台電腦上實際執行、會開啟視窗或搶走鍵盤焦點的測試（`CapsoTests` 等 app 測試）、探針與 app，執行前先說明要跑什麼、大約多久，取得使用者同意才開始。同意只涵蓋當時說明的範圍；換別的測試、加跑探針，或交給 sub-agent（含 reviewer）另外執行時，要再問一次。原因：執行期間使用者不能用電腦，當下的點擊或按鍵也可能落到測試視窗上，讓結果作廢。
- 每個 task 完成實作與檢查後，交給 sub-agent review，修正成立的問題。原因：實作的人容易漏看自己的假設。只改動回報指出的句子時不必重審，動到行為或介面時重審。
- 目前 task 範圍內、不需要使用者決定的步驟直接繼續。引入第三方套件、修改「不可違反的設計約束」、commit、push，或需求牴觸該約束時，先問使用者。

## 不可違反的設計約束

- **App 是薄殼**：可獨立測試的核心邏輯放在對應的 package，`App/` 負責流程、視窗與畫面（CONTRIBUTING.md）。package 之間的依賴以各自的 `Package.swift` 為準，不新增功能 package 之間的依賴。
- **嚴格並行檢查**：遵守 Swift 6 strict concurrency。UI coordinator 為 `@MainActor`，跨 actor 的型別符合 `Sendable`，不為了通過編譯關閉檢查，否則資料競爭要到執行時才會出現。
- **不碰使用者的真實資料**：自己建置的 app 和正式版共用 bundle ID、設定與截圖歷史，所以新增或修改的測試一律使用隔離的儲存位置。部分上游測試仍會碰到真實資料，執行前的準備見 tdd.md §4。啟動自己建置的 app 前，先告知使用者要結束正式版並備份資料。
- **系統分享與雲端分享分開**：系統分享只把圖片檔交給 macOS 分享面板，不上傳；程式碼一律用 `systemShare` 命名，既有的 `share` 名稱指雲端分享（系統分享設計的 R1 與術語表）。
- **介面文字要有翻譯**：新增的介面文字加進 `Localizable.xcstrings`，並補齊該檔已支援的所有語言，避免其他語言的介面夾雜英文。

需求和上述約束衝突時，先停下來問使用者，不要自行放寬。

## 文件同步

行為變更要在同一次修改中同步文件：

- 規則、介面或驗收範例改變 → 更新該功能的設計文件。
- task 範圍、依賴或狀態改變 → 更新該功能的 task 文件。
- 新增或改名的概念 → 更新 glossary.md。
- 驗證指令或測試規則改變 → 更新 tdd.md。
- 頂層目錄改變 → 更新本文件的「Repository 結構」。
- 給使用者自己執行的指令用 fish 語法。

## 收尾回報

task 收尾依序使用以下標題，沒有內容時寫「無」：

1. **需要你決定**：例如是否 commit、push，並附上建議的 commit message；以及需要使用者配合的實機驗證。
2. **變更**：修改內容與同步的文件。
3. **檢查結果**：sub-agent review，以及 tdd.md 完成條件各項指令的實際結果。
4. **未執行或未同步**：略過的檢查、沒做的實機驗證與沒同步的文件。

## Commit 慣例

Conventional Commits，描述用繁體中文。scope 用功能名稱，例如 `quick-access`、`history`、`capture`、`recording`、`editor`；只改文件時用 `docs`，不帶 scope。

```text
feat(quick-access): 截圖卡片加入系統分享圖示
feat(history): 支援一次分享多張選取的截圖
test(history): 補齊圖檔遺失時整批不分享的案例
docs: 建立 tdd.md 與 AGENTS.md
```

- 每次 commit 前都要先取得使用者同意。task 完成後保留修改，附上建議的 commit message 等使用者決定。
- 每個 task 獨立 commit，不混入不屬於該 task 的修改。
- 每次 `git push` 前都要另外取得使用者同意。原因：GitHub 上的這個 repo 是公開的。

## 維護本文件

本文件每個 session 都會完整載入，只放跨 task 穩定、而且無法從程式碼或其他文件直接取得的資訊。規格放設計文件，任務放 task 文件，測試細節放 tdd.md，這裡只用連結指過去。新增規則時附上原因，寫成現行規則，不寫修改歷史、task 編號或驗證證據。

## 語言

文件、commit message 與對使用者的回覆使用繁體中文。程式碼註解使用英文，和上游既有程式碼一致；註解只說明程式碼無法表達的原因、限制與邊界。程式碼識別字和技術名詞維持英文。

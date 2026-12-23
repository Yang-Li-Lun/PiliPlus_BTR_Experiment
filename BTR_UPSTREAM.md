# BTR 上游同步

**後續更新一律從 `codex/btr-development` 建立獨立候選。** 開發線已包含 PiliPlus 2.2.1（`217fb54f5`）、BTR、音畫同步、快速起播、拖曳預載及連續播放的緩衝與恢復邏輯。首次取得完整開發歷史可用 PowerShell 7 執行下列指令。已有此工作樹時只需執行最後一行。

~~~powershell
git clone --single-branch --branch codex/btr-development https://github.com/Yang-Li-Lun/PiliPlus_BTR_Experiment.git
Set-Location PiliPlus_BTR_Experiment
pwsh -NoProfile -File .\tool\btr_sync_upstream.ps1 -PlanOnly
~~~

`-PlanOnly` 只讀取本機 Git，列出來源提交、接受與穩定基準及上游位置。它不檢查遠端是否有新版本。並行使用其他電腦時，先在開發分支執行 `git fetch --no-tags origin`，確認本機與 `origin/codex/btr-development` 的差異。落後時可用 `git merge --ff-only origin/codex/btr-development`，有分歧則人工審查。

## 分支用途

| 來源 | 用途 |
| --- | --- |
| `codex/btr-development` | 持續開發，保留已整合的自訂程式碼。每次合併須保留本分支最新提交與已接受歷史。 |
| 官方 [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) 的 `main` | 唯一同步的上游。純上游鏡像 `codex/upstream-piliplus` 只允許快轉。此儲存庫的 `main` 已含 BTR。 |
| `codex/btr-update-<RunId>` | 新候選，與開發線及穩定版分開。 |
| 本機 `codex/btr-accepted`、`codex/btr-stable` | 分別記錄使用者接受的維護來源與穩定 APK 建置來源。詳見[接受紀錄](BTR_STABLE_ACCEPTANCE_20261106.md)及[版本清單](tool/btr_current_recommendation.json)。 |

[設定檔](tool/btr_upstream.json)固定保留完整 BTR 基準及分離後的開發基準。只下載開發分支時，以歷史提交辨識穩定與接受基準，無須建立舊分支或標籤。缺少開發分支、本機落後已抓取的開發遠端、來源缺少必要歷史或指定舊分支均會停止。請保留歷史工作樹、標籤、APK、簽章及驗證資料。

## 自訂程式碼與共用接線

| 功能 | 集中維護位置 | 上游更新時核對 |
| --- | --- | --- |
| 選源與快速起播 | [影片頁整合](lib/services/btr/video_detail_integration.dart) | 影片頁控制器傳入影音候選和碼率，延後補查畫質時須核對影片與請求版本。更新網址須保留原畫質、編碼和語言。[預取結果](lib/services/btr/source_prefetch.dart)只供同一次選取使用，換片、離頁和重新查詢須使舊回應失效。 |
| Seek、重新開啟及救援 | [播放器整合](lib/services/btr/player_integration.dart) | 播放器控制器保留公開方法、來源切換和事件訂閱。核對兩處拖曳預載、播放意圖及先停止原生播放器再釋放舊請求的順序。 |
| 倍速緩衝與傳輸 | [BTR 模組](lib/services/btr/) 中的 `buffer_plan.dart`、`playback.dart`、`scheduler.dart`、`transport.dart` | 核對碼率、倍速、mpv 設定寫入及回讀、單來源 Range 驗證及容量上限。分軌餘量與倍速由 `playback.dart` 傳給排程器，Seek 時重設觀測。下載視窗與分段共用同一容量和佇列深度，維持在 BTR 模組內。保留 MIT notices，不自動移植其他 BTR 專案。 |
| 音畫同步 | [獨立模組](lib/services/audio_sync/)及[說明](AUDIO_SYNC.md) | 播放器建立與釋放、換片及設定入口。模組不依賴 BTR。 |
| Android 畫面更新 | [VideoOutput 覆寫](android/media-kit-video/)、[Gradle 接線](android/build.gradle.kts) | 核對 Flutter 畫面通知、影格進度、JNI 與混淆保留規則。三個 media-kit 鎖定提交任一變更即停止，審查相容性後才更新 [檢查腳本](tool/btr_verify_features.ps1) 的對應版本。 |

兩個整合檔透過 Dart 私有 extension 共用原控制器狀態。原生播放、生命週期、設定與畫面仍須審查共用檔案。上游也有改動的自訂檔案會列入 `features.log`，即使 Git 自動合併成功也應逐一比對。

## 建立候選

確認開發分支已提交要保留的修改，先讀 `AGENTS.md`、[實驗說明](BTR_EXPERIMENT.md)、[開發資料索引](BTR_DEVELOPMENT_INDEX.md)及 Git 狀態。每次使用新的短名稱，或省略 `-RunId` 讓工具產生時間戳記。

~~~powershell
pwsh -NoProfile -File .\tool\btr_sync_upstream.ps1 -RunId update-01
~~~

工具僅抓取官方 main，保留 `btr-pre-sync-<RunId>`，在同一儲存庫的 `.btr-wt/<RunId>` 建立候選。報告保存在執行工具的工作樹 `evidence/upstream-sync/<RunId>/sync.json`。接續其他候選須明確指定 `-SourceRef`，且它須包含完整開發歷史。

- 無衝突時自動合併、核對雙方祖先及功能接線。檢查失敗會保留候選與報告，等待處理。
- 發生衝突時保留 index 和 MERGE_HEAD。比對基準、本機及上游三方內容，逐檔處理並提交。再用報告中的兩個 SHA 執行下方檢查。
- 在候選工作樹完成必要驗證與 ARM64 DEV APK，檢查共用檔案及既有未解問題。確認要納入開發線後，回到乾淨的 `codex/btr-development` 工作樹執行 `git merge --ff-only codex/btr-update-<RunId>`。如開發線已前進，重新整合最新來源。這一步不調整穩定版。

## 驗證與工具鏈

~~~powershell
pwsh -NoProfile -File .\tool\btr_verify_features.ps1 -BtrRef <sourceCommit> -UpstreamRef <upstreamCommit>
pwsh -NoProfile -File .\tool\btr_candidate_setup.ps1 -SeedRoot <本專案種子工作樹>
~~~

verify 僅為結構警報；沒被上游修改的 BTR 檔案須等同來源。架構整理先獨立提交，再用其 SHA 作同步來源。
CDN 審查追蹤選定 DASH representation → 原始完整 URL 候選 → NetworkSource → BtrPlayback → 單一驗證來源。
不得把改寫 host 後的簽章當成內容身分證明，不放寬 Range、ETag 或單來源固定規則。

setup 僅在 .fvmrc、pubspec、lock 與 patches 一致時重用 SDK/cache。
不同時在候選 .toolchain 準備獨立 SDK/Pub cache，依新上游 Android patch 清單核對並使用 btr_prepare.ps1。
不得修改種子 SDK、全域設定、既有依賴 checkout 或原 PiliPlus 目錄；保留既有 DEV key，缺 key 時建置停止。
只複製候選需要的快取，記錄來源版本，不執行會 reset SDK 的上游 helper。

~~~powershell
$env:PUB_CACHE = Join-Path (Get-Location) '.toolchain/pub-cache'
$env:CI = 'true'
& .\.toolchain\flutter\bin\flutter.bat pub get --enforce-lockfile
pwsh -NoProfile -File .\tool\btr_test.ps1
& .\.toolchain\flutter\bin\flutter.bat analyze --no-pub --no-fatal-infos lib test
& .\.toolchain\flutter\bin\flutter.bat test --no-pub test/btr/audio_task_removed_flutter.dart
pwsh -NoProfile -File .\tool\btr_diagnostics_flutter_test.ps1
pwsh -NoProfile -File .\tool\btr_verified_write_test.ps1 -JavaHome <JDK>
pwsh -NoProfile -File .\tool\btr_build.ps1 -AndroidSdk <SDK> -JavaHome <JDK> -DeviceTest -BuildId <RunId>
~~~

DeviceTest 僅啟用 55fd 既有 DEV 診斷編譯旗標，不操作裝置。
僅遇 Unable to establish loopback connection、PipeImpl、UnixDomainSockets 或 Invalid argument: connect 時，先用 -ShortIpcPath 依專案位置設定短路徑 jdk.net.unixdomain.tmpdir，重試並另存日誌。不先改 TEMP/TMP、Android 原始碼、依賴、hosts 或 JDK。
不改 TEMP/TMP、hosts、Android source 或 JDK。cnativeapi/MSVC 阻擋留失敗日誌，不記 PASS。
用 aapt dump badging、apksigner verify --print-certs 核對 DEV applicationId、ARM64、既有 certificate。
交付至候選 build/btr-candidates/<RunId>/，記錄 SHA-256、大小、build/source/upstream SHA；不覆寫舊 APK。

## 接受與後續使用

只有使用者另行明確接受後，從乾淨、已審查候選 checkout 執行：

~~~powershell
pwsh -NoProfile -File .\tool\btr_sync_upstream.ps1 -AcceptCandidate <完整候選SHA> -AcceptanceNote '<使用者接受範圍>' -RunId <唯一名稱>
~~~

以 compare-and-swap 前進 codex/btr-accepted，保留 evidence/source-acceptance 收據；不變更建議版本、穩定分支或裝置。
ref 已 checkout、歷史缺前一接受來源、未提交、或 SHA 不等於 HEAD 時停止。
若接受提交領先開發分支，須先在開發工作樹審查並快轉至該提交，後續同步才可繼續。
本機安全回歸：pwsh -NoProfile -File .\tool\btr_sync_tests.ps1（只用 disposable Git fixtures）。
保留原始 evidence、候選、分支與 APK；不 push、不建 PR、不發布、不自動裝機。
歷史同步報告為 BTR_UPSTREAM_RESULT_20261016.md；驗收缺口見 BTR_DEVELOPMENT_INDEX.md。

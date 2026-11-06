# Audio Sync Compensation 候選交付紀錄

日期：2026-11-06（Asia/Taipei）。本機 Windows 工作樹 `.btr-wt/as-1106-01`，分支 `codex/audio-sync-20261106-01`，基準為已接受的 `184c1fe8ea5649593d0dcedda1b420e101bcc2b4`。未同步上游，未移動 `codex/btr-accepted` 或 `codex/btr-stable`。交付提交及建置來源收據保存在下列 `artifact.json`。

## 已完成行為

- 獨立 `lib/services/audio_sync/` 模組，僅四個上游接線檔：播放器 controller、view、更多設定、播放設定。
- −2000～+2000 ms、50 ms 一格；滑桿、增減、重設、目前補償及方向、明確儲存預設。
- 修改只同步設定 mpv `audio-delay`，不重開媒體、不呼叫播放／暫停／Seek／倍速。原始及 BTR 模式共用相同接線。
- 依 cid／影片身份區分畫質切換與換片；同片載入與播放器重建保留記憶體值，換片使用已儲存預設；沒有儲存則 0 ms。
- 非零值在播放畫面持續可見且不攔截手勢；原生拒絕套用與設定儲存失敗會顯示錯誤。載入回呼有 attachment 世代保護，舊播放器回呼失效。
- `AUDIO_SYNC.md` 定義目前契約與模組邊界；上游保留檢查納入模組／測試／接線。沒有藍牙偵測、自動量測或各設備設定。

## 驗證

| 項目 | 結果與界線 | 證據（相對本候選） |
| --- | --- | --- |
| 模組、Hive 磁碟重開、widget | **20/20 PASS**。81 格方向／秒數換算、值域、重設、同步 property callback、畫質身份、換片、重建、舊回呼、明確儲存／失敗／待完成保存、320×640／640×320 與 1.5 倍文字 | `evidence/audio-sync-20261106-01/module-tests-final.log` |
| 全專案靜態分析 | **0 errors / 0 warnings**，有 info 提示；本功能的新提示已修正後在修改範圍復驗 | `evidence/audio-sync-20261106-01/analyze-01.log` |
| 所有修改的 Dart 檔與新測試分析 | **No issues found** | `evidence/audio-sync-20261106-01/analyze-changed-final.log` |
| 上游結構保留 | **PASS**；僅為結構警報，不等於語義／實機驗收 | `evidence/audio-sync-20261106-01/structure.log`、`features-final.log` |
| ARM64 DEV release 建置 | **PASS**，最終建置 129.3 秒；建置前凍結的 8 個程式檔 SHA-256 與交付來源一致 | `evidence/audio-sync-20261106-01/build-final.log`、`build-inputs.json` |
| APK package／ABI／簽章 | **PASS**，DEV package、僅 ARM64、既有 DEV certificate、v2 驗章通過 | `evidence/audio-sync-20261106-01/apk-badging.txt`、`apk-signature.txt` |
| 既有 BTR、Android、鎖定依賴、Seek／source state machine | **113 個檔案與接受來源相同**；既有 BTR 168/168 為歷史結果，本次未重跑／未改寫 | `evidence/audio-sync-20261106-01/preservation.json` |
| Android 安裝、實際音畫效果、播放／Seek／倍速／畫質實機回歸 | **NOT RUN／未驗收**；未使用 ADB，未安裝 APK | 本次授權範圍 |
| 完整應用 Flutter/native suite | 本次未執行；既有 cnativeapi／Windows MSVC **BLOCKED** 紀錄保留。上述隔離 widget harness 不會解除該阻擋 | `BTR_DEVELOPMENT_INDEX.md` |

首次 Gradle 的 `Unable to establish loopback connection` 原始日誌保留於 `build-01.log`；依專案規則改用候選推導的 `.ipc`／`jdk.net.unixdomain.tmpdir` 後成功。未改 TEMP/TMP、hosts、JDK、Android source 或全域設定。Flutter 3.47.8、lock 及 patches 經 setup 比對後重用本專案種子 SDK/cache，沒有執行 SDK patch helper。`BTR_DEVICE_TEST=true` 僅為既有 DEV 編譯旗標，不代表裝置測試。

## APK

- 路徑：`build/btr-candidates/audio-sync-20261106-01/PiliPlus-AudioSync-20261106-01-dev-arm64-v8a.apk`
- SHA-256：`77f4c24c3b825153dd241be0b70e16a23611c2739c202454ca785075bdad901d`
- 大小：24,807,942 bytes；package：`com.example.piliplus.btr.experiment.dev`；ABI：`arm64-v8a`。
- versionName：2.1.6；versionCode：1；minSdk：24；targetSdk：37。
- DEV certificate SHA-256：`fc32b2cbc48673d7f110c98acfcf360bb9a0d5bc166ecfeeeb2bd33935c22264`。
- Build ID：`audio-sync-20261106-01`；收據：同資料夾 `artifact.json`。APK 與 evidence 是本機 Git 忽略產物，不能只依 commit 恢復。

## 保留與未解項目

`codex/btr-accepted` 維持 `184c1fe8ea5649593d0dcedda1b420e101bcc2b4`；`codex/btr-stable` 維持 `790e357f661b935b5eb064d9affa54279b0c51a9`。既有穩定 APK SHA-256 仍為 `4b70a98ea4dd6ab8a4cc17b3586cec855796029188fb9b64bf6f554811b05a5d`。根工作樹的既存修改／未追蹤檔案、其他候選、歷史 evidence 與 APK 均保留。

音畫同步效果尚須獲授權後，在 Android 原始／BTR 兩模式實測。既有 BTR 原生資源、ffmpeg／ImageReader 成因、長時間播放、完整效能與速度優勢等 UNRESOLVED 不變。本次沒有 push、PR、發布、接受提升或穩定版提升。

清理本候選 `.dart_tool/audio-sync-tests/build` 與空 Hive fixture 目錄的命令被自動核准審查拒絕，只回傳 `blocked by policy`，未提供詳細原因；命令未執行，未改用替代刪除方式。約 79 MB 的隔離測試產物及可重用 Android 建置快取保留，見 `evidence/audio-sync-20261106-01/generated-inventory.json` 與 `cleanup-blocked.json`。

# 2026-10-26 已中斷 HTTP 回應續播候選：實機結果

## 決定

本次實際來源為 **`5531143751c3cc78a85f42756a9dd0feec5a6b8b`**，Build ID `resume-response-20261026-01`。本候選沒有通過整體續播改善驗收，不建議取代既有快速 Seek 版本。手機已安裝回 `4a806ca3b9dd63dac1508d8aa6f7b25dace1a576`，裝置 base.apk SHA-256 與保存 APK 相符，未清除資料。回退後沒有重新開片測試，沿用同 APK 既有實機證據。

穩定基準 `788faa8abee2ff325205d89a9fa24869821685e3` 未修改或提升；本候選分支與 APK 保留，沒有推送、PR 或正式發布。

## 實機短測

唯一指定 POCO M2012K11AG／[redacted]，DEV 套件 `com.example.piliplus.btr.experiment.dev`。影片由使用者手動開啟，沒有重試或替代先前遭 policy 拒絕的開片操作。畫質頁確認 4K 超高清、HEVC，使用者確認 1.0X；影音大小為 6,507,038,367／45,633,327 bytes，選源 ALI-OV、strong ETag。保留原有 128 MB／60 秒播放器設定、8 回應／4 執行槽／16 上游限制及 15 秒本機寫入逾時。

證據位於專案 `evidence/resume-response-20261026-01/`。`resume-device.ps1` 自動重載既有影片、約 10 秒播放後暫停，等待 40 秒再進入監控匯出，確認影音最新 GET 均已中斷後續播。含介面與匯出時間，兩次暫停／續播命令完成間隔約 60.6 秒，不能稱為精確 40 秒暫停。續播後約 2 秒與約 10 秒截圖，隨後再次暫停匯出。

| 項目 | 續播前 | 續播後 |
| --- | --- | --- |
| playerErrors | 3 | 3 |
| 額外緩衝 | 0 | 1 |
| 容量 503 | 0 | 0 |
| playerOpenCount | 1 | 2 |
| 影片位置，秒 | 288.417 | 298.710 |
| audio PTS，秒 | 288.608979 | 298.916979 |

`resumeRequiresPlayerRetirement=true` 實際命中；事件 72,320 ms 以 `resume-interrupted-response` 從 288,417 ms 重開，72,662 ms 命令完成。這個 342 ms 是命令耗時，不能當第一幀恢復時間。續播區間沒有新增 player-error，但約 2 秒截圖仍黑畫面，約 10 秒才確認有實際影片；並新增一次緩衝。因此不能只憑錯誤增量為零判定改善或將本候選提升。

前三次 player-error 發生於此 session 起始 1／294／295 ms，早於本輪續播。跨重載原生訊息或其他原因尚未直接歸因；不重設計數、不從整段測試刪除，也不將續播增量零擴大成整段零錯誤。續播後另有兩筆未分類 ffmpeg 原生錯誤，仍保留未確認狀態。

末端音軌為單一選中、48 kHz／兩聲道／opensles，取樣 AV sync 0.001212 秒，取樣掉幀為零。沒有這輪人工可聽確認、第一幀精確量測或全程音畫同步證據。R1 三次 PSS 取樣為 548,014／784,344／752,549 KiB，未達既定 1 GiB 停測門檻；不是全程序峰值或無洩漏證明。

正常返回關閉影片後，`post-close.json` current=null，兩筆已結束 BTR session 的回應、執行槽、上游連線、兩軌 demand 與有序保留均為零。完整 selectedSettings 與開測前一致。因候選已在續播 gate 失敗，沒有再對此 APK 執行快速／一般 Seek 回歸或真實 CDN 故障測試，不能宣稱這些項目通過。

## 已有比較與剩餘證據缺口

既有 4a806ca3b 的原始模式／BTR 同時段自動三次快速 Seek 對照為 2,425／1,648 ms，最後恢復低約 32.0%，兩輪均零 playerErrors／額外緩衝；BTR 零容量拒絕。不是本候選的測量，也不是與穩定基準 788faa8 的直接對照。詳見既有 `cr-1023-01/BTR_MODE_AB_RESULT_20261026.md`。

原容量拒絕已有拒絕瞬間快照證明：openResponses=8、activeHandlers=3、parkedWriters=5、pendingAdmissions=0、admissionWaitMs=0，reason=response-limit，並非執行槽等待逾時。4a 的 stop 完成後 retire 舊 GET 修正已通過三／六次快速 Seek 與一般 Seek 短測，限制未提高；不能由此推論所有暫停續播問題已解決。

本輪修正能避開已中斷 body 的直接續用，但 stop/reopen 丟失可用的原生緩衝，已觀察到黑畫面與額外緩衝代價。其對播放器內部 cache 的完整影響未量測。現有資料不足以安全決定更改寫入逾時、認定停滯 GET 已無有效消費者，或改寫 native cache／重連政策；不再憑猜測調整參數。暫停後中斷、起始錯誤與高記憶體舊情境仍 UNRESOLVED。

## 離線與 APK 交付

本候選完整 BTR suite 149／149、控制器 56 子情境、HTTP lifecycle 19／19 PASS；四修改 Dart 檔靜態分析 No issues found。相關紀錄及失敗反證保留。這些不取代實機驗收。

候選修改：`lib/services/btr/transport.dart`、`lib/plugin/pl_player/controller.dart`、`test/btr/controller_recovery_test.dart`、`test/btr/demand_lifecycle_test.dart`，以及候選說明文件。沒有修改 CDN／Range／來源完整性、播放器設定或容量限制。

候選 APK：`build/btr-candidates/resume-response-20261026-01/PiliPlus-BTR-ResumeResponse-20261026-01-dev-arm64-v8a.apk`（相對本工作樹），SHA-256 `da6a2c2762fadea7d864c07c7974ccd68c32ac2a4d88a4f88f2d73fa2a71b07c`。DEV 套件、ARM64、既有簽章及權限已核對，mpv／Flutter 位元組一致；libdartjni 僅 GNU build ID 的 20 bytes 不同，正規化後完全一致。

建議保留並使用先前實機通過的 4a806ca3b DEV APK，其 SHA-256 `8991facdf7778859fba9142c9ea5196768c132818e440875040d59b238b69260`。手機已回退此 APK。新候選只供研究，完整專案目標尚未全部驗收，不能宣稱正式穩定版。

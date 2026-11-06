# Audio Sync Compensation

本候選從已接受維護來源 `184c1fe8ea5649593d0dcedda1b420e101bcc2b4` 分出。功能集中於 `lib/services/audio_sync/`，適用於原始 PiliPlus 與 BTR 整合加速的共用 mpv 播放器，不依賴 BTR 模式或傳輸實作。

## 使用與狀態

- 播放器「更多設定」→「音畫同步調整」：即時改變目前補償；滑桿與增減按鈕支援 −2000～+2000 ms、50 ms 一格，可重設為 0 ms。
- 正值延後聲音，負值延後畫面。傳入 mpv `audio-delay` 前由毫秒除以 1000，例：+150 ms → `0.150`。方向與單位依 [mpv 官方 audio-delay 文件](https://mpv.io/manual/stable/#options-audio-delay)。
- 僅修改 `audio-delay`；不呼叫 open、stop、seek、play、pause 或 rate，不改 autosync、video-sync、音訊輸出、濾鏡或 BTR 設定。原生回傳負值時顯示「未套用」，不宣稱補償成功。
- 非零值持續顯示於播放器右下方；指示不接收觸控，控制列隱藏時仍可辨識。零值若套用失敗也顯示錯誤。
- 預設為 0 ms。只有「儲存目前值為預設」會寫入既有 Hive setting box 的獨立鍵 `audioSyncDefaultMsV1`。未儲存的調整或重設不寫入全域設定。
- 「播放設定」→「音畫同步調整」編輯預設草稿，仍須明確儲存；不改變目前影片的補償。
- 影片身份優先使用 cid（含分 P／集數），再依 epid、bvid、aid、原始來源識別。同影片畫質、CDN URL 或音質變動不換身份；無 ID 的來源以原始來源字串辨識，不使用 BTR 代理 URL。
- 記憶體只保留最近一部影片及當前值，原生 player 或 PlPlayerController 重建可續用。同影片重新載入從 onLoad hook 重套最新值；切至其他影片使用當時已儲存預設。A→B→A 不恢復 A 的未儲存值。程序重新啟動只恢復已儲存預設，沒有影片歷史補償表。
- 不實作藍牙偵測、自動量測或設備設定。

## 模組與必要接線

| 檔案 | 責任 |
| --- | --- |
| `settings.dart` | 值域、50 ms 正規化、秒數換算、顯示與獨立持久化鍵 |
| `controller.dart` | 當前／預設分離、影片識別、最近影片記憶體、同步套用與錯誤狀態 |
| `playback.dart` | Hive 與 mpv adapter、load hook／解除、檢查原生設定回傳碼 |
| `widgets.dart` | 播放中對話框、預設設定頁、共用調整控制及被動指示 |
| `lib/plugin/pl_player/controller.dart` | 來源確認後 selectMedia、有效 player 開啟前 attach、資源釋放時 dispose |
| `lib/plugin/pl_player/view/view.dart` | 被動 AudioSyncIndicator |
| `lib/pages/video/widgets/header_control.dart` | 更多設定入口與目前值 |
| `lib/pages/setting/models/play_settings.dart` | 播放設定入口 |

mpv setter 是同步呼叫，拖曳不產生異步寫入重排。每個 native player 只註冊一次 load hook；detach／dispose 以 attachment 世代使舊回呼失效並解除 setter 原生引用，避免改動 media_kit 正在異步遍歷的 hook 清單。hook 隨其 player 釋放；重建使用保留的記憶體值。這不更動既有來源序號、Seek 意圖或 BTR 生命週期。

## 維護與驗證

上游合併仍使用 `BTR_UPSTREAM.md` 的獨立候選機制。來源包含本模組時，`btr_verify_features.ps1` 會納入 `test/audio_sync` 並執行 `audio_sync_verify.ps1` 結構警報；合併後仍須三方審查上述四個上游接線檔，確認身份在開啟前選定、每次載入重套、清理解除，以及兩個入口與指示保留。

```powershell
pwsh -NoProfile -File tool/audio_sync_verify.ps1
pwsh -NoProfile -File tool/audio_sync_test.ps1
```

測試 harness 直接引用 production 模組與 widgets，使用匹配應用鎖定版本的 Flutter/material_ui/Hive，排除與本功能無關的桌面 native assets。測試涵蓋全部 81 格換算、符號、範圍、重設、即時 property callback、身份／重建／換片、明確儲存、磁碟重開、錯誤、UI 與窄螢幕布局。這些是程式與 widget 驗證，不是 Android 原生播放、可聽音訊或實際音畫同步驗收。

本候選的建置與驗證紀錄見 `AUDIO_SYNC_RESULT_20261106.md`。既有 BTR UNRESOLVED／BLOCKED 與歷史 evidence 保留；本功能不提升接受／穩定分支。另行授權的實機驗收須在原始／BTR 兩模式測試正負補償、播放中調整、Seek、倍速、畫質／音質切換、重建、換片與 app 重啟。

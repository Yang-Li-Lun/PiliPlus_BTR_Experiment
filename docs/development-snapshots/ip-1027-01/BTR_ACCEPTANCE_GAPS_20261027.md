# 快速 Seek 驗收缺口與修正停止條件

## 版本與驗收範圍

本文件依現存程式碼、原始 JSON 與驗證報告核對，沒有新增播放、APK 安裝或 runtime 修改。建議版本仍為 `55fd75e41ae518c0330a11ea646ddf8b8b2bcae2`；最新實機回退確認在 `preview-owner-probe-20261027-01/device-result.json`，手機 APK SHA-256 為 `7045264a52354ef213332d495a81b84003466c40aedb4817ea48b10a691579cf`。這是該次回退的量測，不宣稱本文件建立時另查手機。

| 原目標 | 現有證據 | 判定／限制 |
| --- | --- | --- |
| 找出 503 實際觸發條件 | 容量控制對照 C1 的拒絕快照 open/tracked=8、active=4、parked=3、pendingAdmissions=0、wait=0 | 已確認該次為 response-limit，並非執行槽逾時；不是以 demand-started 數量代替有效回應數 |
| 有效 GET 不被任意取消 | 控制器先 await native stop，再 retirePlayerRequests／settled，再 open；HTTP consumerValidity 明確 unobservable；離線控制器契約保留 stop 失敗不退休 | 已測契約成立，不以 generation／backpressure 推定消費者失效 |
| 快速 Seek 不再容量拒絕 | 55fd 兩輪人工短測及 b195 診斷短測，全部實際三目標、零容量拒絕／playerErrors／額外緩衝 | 已測短時範圍通過，不能外推所有網路與長時間模式 |
| 聲畫與 4K | 55fd 兩輪各自人工確認恢復、無察覺不同步或提示；準備畫面核對 4K／1.0X，HEVC 與已知媒體表示沿用 | 這兩輪主觀驗收通過；不是每個中間 Seek 第一幀時間或客觀全程同步量測 |
| 相對原始模式效能 | 同 ALI-OV 的 A6／B6 最後時間軸恢復 1069／1960 ms | 該單次 BTR 慢 891 ms；未證明一般情況較原始模式快，不將新兩輪數字與 A6 混算改善百分比 |
| 原生錯誤與資源上界 | 多輪仍有原生 vo／ffmpeg error；b195 四個預覽 image handles 都觀測到 dispose、閒置後 Graphics 降至 156164 KiB | 不能證明所有原生異常無害、GPU 所有者或 session 內穩定上界；未完成 |
| 一般 Seek／完整性／安全回退 | 既有有效離線核心與控制器回歸；未改 Range／ETag／來源驗證、8／4／16 限制或備援程式 | 沿用已測範圍，不宣稱新做了 Android 實際 CDN 故障注入或完整網路故障矩陣 |
| 可安裝產物與回退 | 55fd 唯一封存 DEV APK、手機雜湊回退紀錄；穩定基準與獨立候選保留 | 已具備，未推送／正式發布／提升穩定基準 |

依據：`BTR_CAPACITY_ABLATION_RESULT_20261027.md`、`BTR_MATCHED_SOURCE_AB_20261027.md`、`BTR_RAPID_SEEK_HUMAN_CONFIRM_20261027.md`（前三份在 `.btr-wt/sp-1026-01`）、本工作樹 `BTR_PREVIEW_OWNER_PROBE_RESULT_20261027.md`，以及各報告指向的原始 evidence。測試條件未變的離線結果不重跑。

## 原生中斷可否安全修正

實際 package_config 指定 media_kit Git revision `73771ec38176be2d984a3049c28177bce23b54a0`。其 native/player/real.dart 的 stop 等待 stop、playlist-clear、playlist-play-index none 三個命令，重設播放器狀態，但保留可重用 Player；這不等於所有 GPU 資源立即歸還。

同一檔 MPV_EVENT_LOG_MESSAGE 分支向 log stream 輸出 prefix／level／text；僅固定根 prefix 的 error 才另向 error stream 輸出純文字。該 error stream 沒有產生訊息時的 load ID／GET ID，child ffmpeg/video 與根 ffmpeg 的行為也不同。因此不能只用收到事件時的 `_reopening`、播放器 generation、surface-unload 同毫秒或 `Immediate exit requested` 字樣，斷言它必定屬於已停止的舊載入。

目前 `_handleBtrNativeError` 對終止資料錯誤與受分類的讀取失敗保留原路徑；沒有將所有中斷／原生 error 消音。`BtrReadRecovery` 也沒有把任意中斷視為可安全重試。缺少 producer-level 身分或可重現的精確故障條件時，新增忽略／重試規則可能掩蓋有效載入失敗，或者製造額外重開。故本次不修改。

本輪核對檔案 SHA-256：

- controller.dart：`4ecf68c469d71d15a5c3f98d83e0adc445b2d24295050401026d6d545139efa4`
- btr/playback.dart：`1e5d52f6942664dc7f8882d037f5846ac935b90e7c7277f2b97e92b5ceda23ee`
- btr/read_recovery.dart：`930ccee16f30c385e685d479de69d2100c8293a8198e8e206e483568612cd884`
- 解析到的 media_kit native/player/real.dart：`c19b7312cbd65bed0e73d46fbb29e3a29089a7ed652a8616791e298405b884d5`

## 決策

停止縮圖快取／GPU 參數方向的重複迭代，不重跑條件未改的相同短測。有限回應候選有既知反例、縮圖候選沒有充分的整體改善證據，均保留但不採用。b195 只補到 image handle 觀測，無法替代 native/GPU 所有權或原生訊息來源證據；不把診斷進展記為功能修復。

整體目標仍 NOT ACHIEVED。剩餘工作需要能區分原生舊／新載入訊息及實際原生分配所有者的新證據；在取得這類證據前，沒有足以支持安全功能修改的方案。不提高容量、不取消可能有效的 GET、不調低安全驗證、不以去除錯誤訊息取代修正。長時間播放沒有授權，本次未執行；也不以長測本身當成根因證明。

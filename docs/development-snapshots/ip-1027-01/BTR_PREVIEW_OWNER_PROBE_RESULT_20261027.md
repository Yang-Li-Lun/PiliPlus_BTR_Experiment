# 4K 快速 Seek 影像生命週期診斷

## 結論與版本

本輪是獨立診斷，不是新的效能修正。建議繼續使用已完成兩輪人工聲畫確認的 `55fd75e41ae518c0330a11ea646ddf8b8b2bcae2`，Build ID `http-stop-diag-20261027-01`，APK SHA-256 `7045264a52354ef213332d495a81b84003466c40aedb4817ea48b10a691579cf`。本輪結束已重新安裝該 APK 並核對手機雜湊，未清除資料。

診斷來源 `b195327e45259d34978577c0a3c6102af2566a34`，分支 `codex/btr-preview-owner-probe-20261027-01`。只在指定 DEV Build ID 啟用弱參照影像觀測，不調整播放、GPU、CDN、執行緒或容量策略。穩定基準與先前候選保留。

## 本輪實機證據

- 操作前確認序號 `[redacted]` 唯一對應 POCO `M2012K11AG`；另一台 SM-T720 未操作。僅操作 DEV 套件。
- 指定 `BV1kUpsedE4R`，沿用上一輪已核對的 4K／HEVC／1.0X 設定；本輪未另開畫質選單。來源 video 6507038367 bytes、audio 45633327 bytes，均 ALIOV／strong ETag，與前輪一致。
- 一組三次 Seek，實際間隔 744、739 ms，目標 809872、3099524、1912297 ms，全數保留；時間軸恢復 1882 ms，session 19.625 秒，開片至關片壁鐘 25.763 秒。這是診斷版本，不能將耗時視為較原版改善。
- playerErrors、額外緩衝、容量拒絕、本機回應失敗、requestFailures、terminalFailures 均為零。關片後回應／執行槽／上游連線均為零。保留 8／4／16 限制。
- 原生紀錄仍有 vo 1、ffmpeg 4；vo 是 `android-image-acquire`／`-30001`。本輪無人工聲畫觀察，不將前兩輪人工確認外推至本輪；不刪除或忽略原生 error。
- PSS／Graphics（KiB）：播放前 466313／195728；Seek 後 779384／470776；關片後、導覽設定前 616409／290448；其後閒置取樣 358238／156164。未執行 GC、trim 或記憶體警告。不同取樣時間與導覽活動存在，不能將下降歸因於單一資源釋放機制。

## 影像控制代碼

關片匯出在探針 51407 ms，第二份在 69617 ms，兩份是相同已結束 session。兩次 `counterComplete=true`、`observersIntact=true`、trackingDropped=0、observerErrors=0。

兩次 decodedPreviews 均為 created=4、disposeObserved=4、gcWithoutDisposeObserved=0、reachableHandles=0；存活清單沒有寬或高超過 1000 的影像。全 App 峰值為 87 個控制代碼；兩次匯出仍可達 63 個其他 UI 影像控制代碼。這支持本輪已觀測的預覽影像呼叫過 dispose，沒有在兩次快照中留下大尺寸可達控制代碼，不能證明底層 GPU 分配已歸還。

全域 UI 建立／釋放事件淹沒 128 筆事件環，分別淘汰 1309／1373 筆。計數器完整性與事件歷史完整性是不同欄位；無法據此重建每次 `_clearPreview` 與 dispose 的精確先後，亦不能排除短暫的延後釋放。RGBA8 equivalent 不是實測配置，clone 可能共享底層影像。

## 離線與 APK 檢查

6 個追蹤器測試與 1 個實際橋接器契約測試通過；橋接器涵蓋三種獨立 Build ID／DEV gate、既有 callback 例外保持、探針例外隔離、observer 替換偵測。調整既有 callback 例外處理後針對橋接器復測通過。靜態分析零 error／warning，新增檔案資訊修正後 No issues。這些是離線／替身測試，不是原生記憶體驗收。

ARM64 DEV APK 已建置、簽章及包名核對。原生逐檔嚴格雜湊初次檢查失敗；後續 ELF 區段與整份位元比較證明唯一差異是 `libdartjni.so` 的 `.note.gnu.build-id`。僅將這個區段歸零後整份檔案相同，其餘原生檔案逐位元一致；權限相同。沒有將初次失敗改記為嚴格雜湊通過。

診斷 APK：`build/btr-candidates/preview-owner-probe-20261027-01/PiliPlus-BTR-PreviewOwnerProbe-20261027-01-dev-arm64-v8a.apk`，SHA-256 `b9a84510704d0d3d2a932548159907b017521cb2e33c7074e1f2faaa837fa779`，DEV certificate SHA-256 `fc32b2cbc48673d7f110c98acfcf360bb9a0d5bc166ecfeeeb2bd33935c22264`。僅供診斷，未建議取代已驗證版本。

## 剩餘問題與決策

固定 Flutter engine 原始碼顯示低記憶體通知同時涉及 Dart 與 rasterizer；因此先前 trim 後下降不能單獨歸因於 GPU cache。圖片 dispose 也不等於立即釋放所有原生分配。本輪自然閒置回落進一步反對直接宣稱永久洩漏，但單輪不足以排除重複 Seek 下的資源問題。完整來源連結與 SDK 雜湊見 evidence/source-audit.json。

本輪不採用全域 GPU cache 限額、強制 GC／trim、提高容量或取消有效 GET。尚缺原生分配所有者與有界重複操作的穩定證據，故不新增推測性修正。HTTP 503 的容量管理修正已有先前受控反證與短測支持；整體「無原生異常／無資源洩漏」驗收仍未完成，長時間測試未執行。

原始證據位於專案根 `evidence/preview-owner-probe-20261027-01/`，verify.py 僅驗證本輪證據一致性；PASS 不代表整體目標完成。人眼兩輪確認的完整結果另見既有 `BTR_RAPID_SEEK_HUMAN_CONFIRM_20261027.md`。

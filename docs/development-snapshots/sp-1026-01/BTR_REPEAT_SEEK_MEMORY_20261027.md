# 更快連續 Seek 與記憶體取證

本報告補存先前已完成、尚未封存的短測與記憶體證據，不代表新增驗收通過。APK／播放實作為 55fd75e41（http-stop-diag-20261027-01），指定 POCO M2012K11AG／[redacted]、DEV 套件及 BV1kUpsedE4R，沿用 4K HEVC／1.0X。來源與 8 回應／4 執行槽／16 上游上限未調整。

| 輪次 | 實際組數 | Seek 時間軸恢復 ms | playerErrors | 額外緩衝／容量 503 | PSS KiB |
| --- | --- | --- | --- | --- | --- |
| attempt1，新程序 | 1 組三次 | 1832 | 1 | 0／0 | 517005 → 752489 |
| attempt2，同一暖程序、新播放 session | 2 組三次 | 2009、1750 | 1 | 0／0 | 584019 → 768790 → 993992 |

手勢 120 ms，命令間等待 100 ms；實際 Seek 事件約 0.77–0.88 秒間隔。attempt1 開片至關閉約 34.227 秒，因預定短測剩餘時間不足跳過第二組。attempt2 約 33.726 秒，第三組未執行；沒有提高 1048576 KiB 硬停止門檻。第二組繼續條件額外保留 65536 KiB 空間，並不是放寬驗收標準。

attempt1 三目標完整保留；attempt2 一般事件淘汰 25 筆，只保留五個 Seek 目標，不能宣稱六筆實際目標全部獨立核對。兩輪 raw playerErrors=1 全數保留，沒有因發生於原生停止期間而刪除。已知 hint 為 http-response-interrupted、transportTerminal=false；它與 stop／重開接近，不足以直接證明對使用者無害。attempt1 使用者回覆沒有觀察、無法判斷，不能沿用 H1 的聲畫確認當作本輪驗收。

attempt2 第一組後至第二組後 Graphics 從 407492 增至 614016 KiB；主要為 Gfx dev，EGL／GL 大致固定。正常關閉後 PSS 480745、Graphics 296248 KiB，後續閒置沒有自行明顯下降。唯讀 media.resource_manager 的目標 PID 現行區塊沒有註冊 codec client；這不是所有原生或 GPU 配置都已釋放的證明。

在影片關閉、同一 DEV PID 閒置時，僅向此 App 送 RUNNING_LOW 記憶體壓力通知：PSS 479610 → 269398 KiB，Gfx dev 233812 → 23908 KiB，EGL／GL 不變。這證明有可回收的圖形／配置記憶體，不能區分 GPU 快取、GC／finalizer 或其他所有者。沒有把定期 trim、強制 GC 或提高記憶體門檻加入產品。

證據目錄：evidence/repeat-seek-memory-20261027-01/。兩份 JSON 已核對手機 SHA-256；verify.py 重新檢查原始錯誤、容量、關閉狀態及 trim 數值。verification=PASS 只代表證據一致，acceptance=NOT ACHIEVED。

本輪不能證明無記憶體洩漏或建立 session 內上界；更快 Seek 的原生中斷仍未排除。後續預覽開關及隔離候選結果見 BTR_PREVIEW_MEMORY_CANDIDATE_20261027.md。

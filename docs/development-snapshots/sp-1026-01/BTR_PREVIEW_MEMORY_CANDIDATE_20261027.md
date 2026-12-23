# Seek 預覽圖片生命週期候選與停止決策

結論：保存隔離候選，不採用為已驗收版本。手機已用 install -r 還原 55fd75e41 的 http-stop-diag-20261027-01 DEV APK，核對 base.apk SHA-256 為 7045264a52354ef213332d495a81b84003466c40aedb4817ea48b10a691579cf，影片關閉、使用者資料保留。穩定基準 788faa8a、先前候選、APK 與歷史證據未覆寫。原工作區 AGENTS.md 及 .codex-remote-attachments/ 保持原樣。

## 證據與比較限制

只操作唯一確認的 POCO M2012K11AG／[redacted] 與 com.example.piliplus.btr.experiment.dev。原始模式及 503 因果對照已在既有報告完成，本次不重跑或把 main 當原始上游。先前 C1 控制版 503=2、playerErrors=13、最後恢復 5219 ms；還原 S1 為 0／0、1814 ms。拒絕快照實際 open/tracked=8、active=4、parked=3、pendingAdmissions=0、wait=0，確定是 response-limit，不是執行槽等待逾時。消費者有效性仍不可由 HTTP 直接判斷，沿用原生 stop 完成後才退休 GET 的策略。

本次先在同一 55fd APK 比較「滑动跳转预览视频缩略图」開／關。兩輪前約 30 秒樣本：

| 輪次 | 開始／第一組後／第二組後 PSS KiB | 第二組後 Graphics KiB |
| --- | --- | --- |
| 預覽 ON | 528909／862032／988044 | 610836 |
| 預覽 OFF | 500870／577340／578278 | 192336 |
| e674 候選 ON 第一次 | 467909／651061／805899 | 468180 |
| e674 候選 ON 第二次 | 477125／673330／811097 | 468336 |
| 3e45 descriptor 候選 ON | 454054／654219／822203 | 468368 |

預覽 ON／OFF 的 Gfx dev 差異支持預覽圖片是主要增長來源，但不等同於已證明所有記憶體均為圖片洩漏。未控制所有快取、啟動位置與實時網路條件，不報正式改善百分比。預覽開關已核對還原 ON；沒有以永久停用預覽作為修正。

探索輪發生兩項流程問題，完整保留於 protocol-deviations.json：
- ON 最後的操作紀錄寫入遇自動核准審查逾時，缺少 actions JSON；App session 為 32.315 秒，六目標仍保留，但第六筆間隔 1968 ms，非全程等間隔。
- OFF 關閉條件誤把換行的 dumpsys 當成非目標 App，未如期返回。之後未確認已回首頁便進行導覽，誤觸播放頁，產生兩個額外 session，其中一個媒體流與指定 4K 流不同、影片身分未核對。原 OFF session 64.169 秒，額外 19.042／33.587 秒；這些超出預定流程，不作受控短測或 AV 驗收。沒有刪改播放歷史。已返回關閉影片，修正目標 App 比對並加入關閉後 BV 消失檢查。

另一次 baseline-on 為 42 秒內正常關閉，但中途 UI 擷取讓控制列消失，實際目標不符，排除速度／記憶體正式 A/B。其 actions.preview=false 是當時標籤推導錯誤，實際開關 ON；沒有改寫原紀錄。後續移除該控制列擷取，候選兩組六個目標均核對 809872／3099524／1912297 ms。所有失敗／偏離輪次均保留。

## 隔離實作

分支 codex/btr-preview-cache-20261027-01，既有獨立工作樹 .btr-wt/sp-1026-01。runtime 改動僅：
- lib/services/preview_image_cache.dart：兩張 LRU 原圖、一個進行中載入、最新一個等待者；回傳獨立 ui.Image clone。淘汰快取不銷毀仍在顯示的 handle。UI 等待最多 10 秒；不可取消的 CacheManager 載入未結束時不另開重疊載入，晚到且過期的圖片釋放。
- controller.dart：使用上述快取，清除時遞增 revision；舊影片 videoshot metadata 不得回填新來源。
- view/widgets.dart、view/view.dart：對過期／卸載的非同步結果釋放 handle，避免舊 URL 覆蓋新預覽；保留仍被本幀 render object 使用的圖片至幀結束。
- utils/video_shot_image.dart：保留相同 CacheManager、safeThumbnailUrl、key、headers、原始圖片尺寸。最後候選使用顯式 ImageDescriptor API，在成功與錯誤路徑釋放 codec、descriptor、buffer。

e83e8a101a6b4aa1269d73675356dc318f87c26d 為快取及 UI 所有權修正；e674fff04a6be6ffe1a4a7aeeb97b9828e4db343 補有限等待；3e45cb1a0311084c7682c7b3579a51d1ec3beab2 補 descriptor 釋放。Flutter SDK 實際 painting.dart 的便利函式沒有顯式 descriptor.dispose；這支持確定性釋放的修改，不是 Gfx dev 增長根因已確認。

沒有改影片 GET、8／4／16 上限、多線程數、CDN、播放器／解碼設定、媒體 Range、來源身分或完整性；沒有修改 SDK、全域 Git、TEMP／TMP 或系統安全設定。兩份候選 APK 與 55fd 的原生函式庫及權限完全相同，DEV 包名及簽章一致。

## 測試及實機結果

7 項純 Dart 圖片快取測試 PASS；包含 100 個快速目標、單一載入、LRU／clone 所有權、clear 後同 key 晚到、載入失敗及有限等待。實際 loader 函式擷取 fixture 1 項 PASS，覆蓋成功及 file／buffer／descriptor／codec／frame 六個情境。既有實際控制器 fixture 1 項、45 個 Seek／停止／退休契約情境 PASS；後續未改控制器。受影響 runtime 靜態分析 No issues，新增測試唯一 cascade 格式提示修正後 No issues。這些不是原生解碼／渲染或實機 AV 驗收。

| 候選短測 | 開片至關閉 | 組數／目標 | Seek 時間軸恢復 ms | playerErrors／緩衝／503 |
| --- | --- | --- | --- | --- |
| e674 第一次 | 33.603 秒 | 2 組／六目標核對 | 1760、1646 | 0／0／0 |
| e674 第二次 | 44.506 秒 | 2 組／六目標核對 | 2010、2141 | 0／0／0 |
| 3e45 | 35.734 秒 | 2 組／六目標核對 | 1665、1568 | 1／0／0 |

實際組內間隔約 0.69–0.87 秒。e674 第二輪名稱 candidate-three 只是原訂三組，第三組因時間 guard 跳過，不能聲稱完成九次。raw 一般事件有淘汰，六筆 Seek 均保留；不宣稱完整 lifecycle。兩軌每輪為 ALI-OV、6507038367／45633327 bytes、single-origin-strong-etag；對應既有指定 4K HEVC 媒體流，未以影片標題中的 4K 字樣當作畫質證明。關閉後代理與上游資源歸零，消費者有效性仍為 unobservable。

3e45 的 raw player-error 在第一次 seek-capacity 重開期間、open-ended 前，hint=http-response-interrupted，transportTerminal=false。這與先前 55fd 更快 Seek 的既有症狀相符，但不能宣稱已無害或證明由 descriptor 修正引起。vo／ffmpeg native error 仍保留。使用者目前不方便觀察；本輪聲音、同步及預覽觀感均未確認。一般 Seek／正常播放未因這些候選新增宣稱通過。

## 產物、剩餘風險與決策

e674 DEV APK：build/btr-candidates/preview-cache-20261027-01/PiliPlus-BTR-PreviewCache-20261027-01-dev-arm64-v8a.apk，SHA-256 424dae33f5dd11771031e546af43c7e293b1583abbe531ffe0f27e1c9ba5e457，最終建置 63.7 秒。
3e45 DEV APK：build/btr-candidates/preview-descriptor-20261027-01/PiliPlus-BTR-PreviewDescriptor-20261027-01-dev-arm64-v8a.apk，SHA-256 52a2aef7f5800d83802febdda5168196c47fc892b0b7a0193c6648121d9dffbb，建置 76.9 秒。中間未安裝的 e83 APK 不保留大型副本。檔案相對此工作樹。

保留兩份具唯一名稱的候選 APK；本輪新生成、雜湊與 3e45 archive 完全相同的兩份預設 build APK，已逐項核對絕對路徑與 SHA 後刪除，避免誤裝未採用候選。沒有清理其他歷史產物。

兩次 e674 均較探索 ON 樣本低，但逐組 Graphics 仍增長；3e45 未建立額外改善。快取物件數上界不等同總 PSS／GPU 上界，也未確認原生視訊錯誤原因。既有 CacheManager 的底層不可取消下載何時結束，未做斷線／慢速實機驗證；UI 等待雖有期限，不能宣稱所有縮圖網路資源已可即時釋放。沒有採用全域 GPU 快取限制、定期 trim 或放寬安全條件。

依使用者要求，證據不足且此方向沒有進一步可驗證改善時停止迭代。保留獨立候選供後續有觀察者的同條件 A/B，不建議直接取代現有 55fd；暫不建議擴大測試或宣稱總體完成。驗證證據在 evidence/preview-memory-control-20261027-01/；verify.py 分開驗證證據一致性與 acceptance=NOT ACHIEVED。正式／長時間驗收未執行。

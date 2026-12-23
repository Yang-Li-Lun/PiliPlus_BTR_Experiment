# 容量退休策略因果對照結果

本輪比較同一份現行 BTR 程式在「指定 DEV 控制版略過容量退休策略」及「還原既有修正版」的行為。控制版不是歷史穩定基準 788faa8a、不是原始 PiliPlus、也不是新的改善候選。所有結果與前次 ALI-OV 原始模式對照分開解讀。

## 版本與操作

- 修正版程式 55fd75e41ae518c0330a11ea646ddf8b8b2bcae2／Build ID http-stop-diag-20261027-01，APK SHA-256 7045264a52354ef213332d495a81b84003466c40aedb4817ea48b10a691579cf。
- 隔離控制分支 codex/btr-capacity-ablation-20261027-01，提交 063da6010f89d7720e854cb1ff539567fe77f10c。控制條件只在 BTR_DEVICE_TEST=true 且 Build ID=capacity-ablation-20261027-01 時略過 seek 的 stop／retire／open 分支，改為 player.seek，並記錄固定控制事件。其他錯誤恢復仍保留。其他 Build ID／非 DEV 不停用策略。
- 控制版只有此控制條件與說明文件差異；來源身分、Range／完整性、75 秒本機寫入期限、CDN／解碼、8 回應／4 執行槽／16 上游保持不變。控制建置 68.6 秒成功，APK SHA-256 ac8697b8200f49c5feec3510da0e11f9827f24912cb0ba496f7ac0eff0fba805，明確標記 CONTROL-NOT-FOR-USE。
- 兩版 DEV 包名、簽章、權限與 libmpv／libflutter 核對；唯一確認 POCO M2012K11AG／[redacted]。僅操作 DEV com.example.piliplus.btr.experiment.dev，指定 BV1kUpsedE4R，沿用 4K HEVC／1.0X。

操作前確認還原 APK 雜湊。控制版安裝、開片、前置健康判斷、短測、關閉、診斷匯出及 finally 還原在同一次工具執行完成。還原以 install -r 保留資料，手機 base.apk 雜湊確認為修正版。隨後工作樹也切回 codex/btr-http-stop-diag-20261027-01，再用修正版做 S1 短測；沒有把控制版留在手機上。未清除資料、變更其他裝置／App 或推送發布。

## 量測

| 指標 | C1 控制版 | S1 還原修正版 |
| --- | --- | --- |
| 前置播放緩衝 | 51.0 秒 | 55.5 秒 |
| Session／開片至關閉壁鐘 | 30.681／35.967 秒 | 29.631／34.239 秒 |
| 最後 Seek 時間軸恢復指標 | 5219 ms | 1814 ms |
| 容量 503 | 2，影音各一次 | 0 |
| playerErrors／額外緩衝 | 13／0 | 0／0 |
| 一般事件丟棄 | 35 | 0 |
| lifecycle 丟棄 | 8 | 8 |
| Seek 後 PSS | 963426 KiB | 923043 KiB |

兩輪均送出三個相同手勢（目標 x=250／790／510），約 1.3–1.4 秒間隔。C1 因後續錯誤及恢復事件使一般環形紀錄淘汰 35 筆，只保留後兩個實際目標 3099524／1912297 ms 與兩筆控制事件；不能聲稱獨立確認了第一個目標或全部三次控制事件。S1 完整保存 809872／3099524／1912297 ms，沒有控制事件。

最後兩輪目標同為 1912297 ms，時間軸指標觀察值由 5219 降至 1814 ms。但這是一次順序控制實驗，C1 首筆 Seek 未完整留存，起始歷史播放位置、實時供應速率及快取沒有完全控制，不作正式三目標速度百分比驗收。兩軌均實際 ALI-OV，影音總長 6507038367／45633327 bytes、single-origin-strong-etag；沒有藉提高容量、改畫質或放寬驗證取得結果。

## 拒絕瞬間的實際狀態

C1 的獨立拒絕快照完整保存兩筆，沒有丟棄拒絕紀錄：video 22065 ms、audio 22070 ms，capacityCause=response-limit、openResponses=8、trackedResponses=8、activeHandlers=4、parkedWriters=3、pendingAdmissions=0、admissionWaitMs=0。兩次均有八筆 responseDone=pending，tokenCancelled=false。這是入場回應容量拒絕，不是執行槽等候逾時；當時執行槽亦滿額不改變實際拒絕分支。

有效消費者仍無法由 HTTP 直接判斷；pending 或未取消都不是有效性的證明。本輪沒有據此提前取消 GET。控制版在拒絕之後，保留的其他錯誤恢復於 25089 ms 記錄 seek-read-error 重開，最終恢復；其 13 筆播放器錯誤全部保留，不只挑兩筆 503 報告。

S1 在容量不足的 Seek 先等原生停止，再退休八筆舊 GET，記錄一次 seek-capacity 重開，沒有經過 503。兩輪正常關閉後 current=null，代理 active／open／waiting／parked、上游連線及每軌保留均歸零。兩輪皆未達 1048576 KiB 記憶體停止門檻，未做長測。S1 關閉後 PSS 279642／Graphics 87296 KiB；這不是記憶體改善的因果證明，也未建立 session 內長期上界。

## 驗證及結論

控制器靜態分析通過，18 項容量／Seek 意圖測試 PASS，從實際控制器擷取方法的 fixture 45 個契約情境 PASS。後者在非控制條件下驗證 stop 未完成或失敗時不取消有效 GET，不能當成實機控制分支本身的驗收。實機控制 Build ID、保留控制事件及 503 快照則確認本輪控制實際生效。

本輪提供容量退休策略避免實際回應拒絕及後續播放器錯誤的直接對照證據。沒有新增播放修正。原始 JSON 已比對手機雜湊：C1 c5bf21508fe01ee46cd248483e4ee365331f7cd6bea057bd17cec2ead5da202f；S1 af61cbf8d782b50d4a901fd3ebe31461dcf5e500968ade5d822bc6ea7a80104f。證據在 evidence/capacity-ablation-20261027-01/。

標記控制 APK 及控制分支保留供重現；兩份本輪新產生、雜湊相同的預設 build 輸出副本已逐項刪除，避免誤裝控制版，保留修正版與所有歷史 APK／證據。工作樹與手機均為原修正版，影片已關閉，combined／自動線程／preferredCdn=null。

整體驗收仍未完成：一般／正常播放既有證據仍有效，H1 同一修正版已有使用者確認短時聲畫正常，但本輪 S1 未追加主觀音訊回覆。原生視訊解碼兩則訊息內容、session 內記憶體成長界限及精確第一幀仍未確認；本次不提升正式穩定版本。

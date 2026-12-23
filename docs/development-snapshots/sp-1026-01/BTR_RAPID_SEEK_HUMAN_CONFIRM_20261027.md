# 55fd 快速 Seek：兩輪人工聲畫確認

本輪新增的是既有 55fd75e41 DEV APK 的有限實機驗收證據，沒有修改播放程式或安裝新 APK。兩輪三次 Seek 都獲得使用者回覆「聲畫恢復，未察覺不同步或錯誤提示」。這補上本輪人工觀察，不回填先前未被觀察的中斷或未採用候選；整體目標尚未完成。

## 裝置、版本與條件

- ADB 唯一確認 POCO M2012K11AG／POCO、序號 [redacted]；全部目標命令指定此序號及 DEV com.example.piliplus.btr.experiment.dev。沒有操作另一台 SM-T720 或其他 App。
- 手機 base.apk SHA-256 7045264a52354ef213332d495a81b84003466c40aedb4817ea48b10a691579cf，對應來源 55fd75e41ae518c0330a11ea646ddf8b8b2bcae2、Build ID http-stop-diag-20261027-01。
- BV1kUpsedE4R。先開啟並暫停，從實際全螢幕控制列核對「4K」及「1.0倍速」，保存 UI JSON 與截圖，再返回直向、關閉設定用 session。不是以影片標題中的 4K 當作畫質證明。
- 每輪使用新的 DEV 程序，先處理實際出現的更新提示，再開指定影片；確認 BV、播放中及緩衝至少十秒才送手勢。BTR combined／自動線程／preferredCdn=null；CDN、解碼及緩衝設定未更改。
- 保留 8 回應／4 執行槽／16 上游限制與 1048576 KiB PSS 停止門檻。每輪只有一組三次 Seek，最後約五秒觀察等待、量測及正常關閉，確認回到首頁且指定 BV 消失後才導覽匯出。

## 量測

| 指標 | R1 rapid-observed | R2 rapid-denser |
| --- | --- | --- |
| 手勢／額外命令間隔 | 120／100 ms | 60／0 ms |
| 實際 Seek 事件間隔 | 897、978 ms | 559、583 ms |
| 三個實際目標 ms | 809872、3099524、1912297 | 同左，全部保留 |
| 最後 Seek 時間軸恢復 | 1876 ms | 2203 ms |
| session／開片至關閉壁鐘 | 21.509／28.168 秒 | 21.514／26.942 秒 |
| playerErrors／額外緩衝 | 0／0 | 0／0 |
| 容量／退休／無效請求拒絕 | 0／0／0 | 0／0／0 |
| 本機回應／上游請求／終止失敗 | 全零 | 全零 |
| 原生 error 訊息 | ffmpeg 4 | vo 1、ffmpeg 2 |
| 一般事件淘汰／lifecycle 淘汰 | 0／2 | 0／8 |
| PSS：開始 → Seek 後 | 506157 → 843738 KiB | 470840 → 742188 KiB |
| Graphics：開始 → Seek 後 | 194924 → 468028 KiB | 195540 → 401808 KiB |
| 關閉後 PSS／Graphics | 604150／290616 KiB | 614141／290476 KiB |

時間軸恢復是既有前進樣本指標，不是精確第一幀或聲音開始時間。R2 手勢較密，但時間軸恢復觀察值較慢；不能由兩個順序樣本推導速度曲線或穩定百分比。

兩輪實際影音來源均 ALI-OV，總長 6507038367／45633327 bytes，single-origin-strong-etag，符合既有指定 4K HEVC 表示。來源檢查、Range 與資料完整性保護沒有調整。關閉後 current=null，代理 active／open／waiting／parked、上游與每軌保留歸零；不因有淘汰的 lifecycle 就宣稱保存了所有 GET 歷史。

末端原生樣本為 OpenSL ES／gpu／MediaCodec、未靜音、未等候快取、非 idle，末端 frame-drop、decoder-frame-drop、vo-delayed-frame 計數為零。最後 avsync 樣本分別 -0.000766／0.001097 秒；這些是末端樣本，不代表整輪同步上界或人耳證明。可聽聲音及畫面恢復另以使用者實際觀察記錄。

## 人工與原生訊息分開驗收

使用者在兩輪各自結束、影片關閉後，均獨立回覆「聲畫恢復，未察覺不同步或錯誤提示」。R1、R2 均可記為這一組三次 Seek 後的主觀恢復確認通過，不宣稱每次中間 Seek 都量到第一幀或全程沒有任何短暫卡頓。

R1 四筆未分類 ffmpeg 訊息在 10795 ms，原生 surface-unload 為 10794 ms、open-ended 為 10833 ms。R2 的 ImageReader -30001 訊息在第一次 Seek 後 105 ms；另兩筆 ffmpeg-video 未分類訊息與 surface-unload 同在 8858 ms。原始訊息與數量完整保留，沒有修改或消音指標。

本輪在這些原生訊息存在時，使用者未觀察到聲畫未恢復或錯誤提示。但這仍不是它們普遍無害的根因證明，也不能替先前 player-error=http-response-interrupted、未被觀察的 session 作主觀判定。

## 結論與回退

55fd 在這兩個有限短測下，三次快速 Seek 正確恢復，沒有任何本機拒絕、播放器錯誤或額外緩衝，且聲畫由使用者確認。仍建議保留這個已安裝版本；不把未採用的 e674／3e45 縮圖候選或 4d0812b1b 有限回應實驗升為已驗收版本。

本輪沒有重跑穩定基準 788faa8a 或原始 PiliPlus，不能提出對它們的新改善百分比。先前 C1／S1 容量控制對照及原始模式同主機比較仍依各自報告解讀，不能混成同一組 A/B。已通過且未受修改影響的離線測試未重跑。

整體仍有缺口：先前偶發停止中斷的分類、原生視訊訊息成因，以及 session 內圖形／原生記憶體的上界與所有權。PSS 未越過門檻和 HTTP 資源歸零，不能等同原生／GPU 無洩漏。本輪人工確認已補齊，沒有再把「使用者不方便觀察」列為這兩輪的阻礙。

證據：evidence/rapid-seek-human-confirm-20261027-01/，兩份診斷 JSON 已核對手機 SHA-256；verify.py 同時檢查實際目標、所有拒絕／失敗計數、資源上限、來源身分、正常關閉及兩份獨立人工回覆。證據一致性 PASS 與整體目標 NOT ACHIEVED 分開標示。沒有清除資料、修改系統安全設定、長時間播放、推送、PR 或正式發布。

建議 APK：build/btr-candidates/http-stop-diag-20261027-01/PiliPlus-BTR-HttpStopDiag-20261027-01-dev-arm64-v8a.apk（相對本工作樹）。本報告所在分支保留其他未採用實驗；本輪實際測試來源明確為 55fd，並非該分支最新 runtime 提交。

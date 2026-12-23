# 已截斷媒體回應的續播候選

## 問題與範圍

來源基準為 `565178e3babf180acb903f2d731f9a0296b242e8`，其 APK 實作仍是已通過快速 Seek 短測的 4a806ca3b。實機 `evidence/paired-memory-20261026-01/B2-resumed.json` 在較長暫停後續播出現一次 network player-error；先前影音最新 GET 已因既有寫入逾時截斷，之後原生播放器另開 Range。畫面仍前進，不能把該項視為零錯誤驗收通過。

本候選只處理已有明確中斷紀錄的最新媒體 GET 在使用者續播時的生命週期。不改動播放器緩衝設定、CDN／Range／來源身分驗證、8 回應／4 執行槽／16 上游上限、15 秒寫入逾時或自動讀取恢復的重試預算。

## 實作

- 每軌記錄最新有效 Range GET 的識別與已截斷狀態。只在媒體資料已送出、仍未完成宣告 body、且該最新 GET 因本機寫入／關閉失敗套用 deadline 時標記；HEAD、完整 flush 的 body、較舊 metadata 失敗不標記新回應。
- 新有效 GET 開始即清除該軌標記；不因 Seek 通知或另一軌成功而假設中斷的 HTTP body 已修復。這些標記不取消任何 GET，也不代表對消費者意圖的判斷。
- 暫停狀態的明確續播，若最新回應仍有中斷紀錄，沿用來源序列執行 native stop、等待完成後才 retire、從目前位置重新開啟。佇列期間已由新 GET 修復時跳過重開。
- 同來源、同播放器與 generation 的連按續播共用一次恢復 future，避免 stop 完成前產生新消費者。新 Seek／pause／來源切換／關閉保留最新意圖；stop 失敗不釋放回應、不繼續播放已知中斷串流。
- 自然 EOF 保留原生重播行為；續播重建使用目前位置，不沿用舊 read-recovery 的位置提示。原始模式及已在播放的路徑不進入本修正。

診斷增加有界純量 `resumeRequiresPlayerRetirement` 與每軌 latest GET 狀態；錯誤、緩衝與恢復計數沒有過濾或重設。

## 已完成的離線驗證

- 完整 BTR suite：149／149 PASS（`evidence/resume-response-20261026-01/full-final.log`）。
- 控制器實際方法編譯契約：56 個情境 PASS；含連按續播、停止中暫停／Seek／來源切換／關閉、已修復回應不回收、stop 失敗、自然 EOF 與舊位置提示。
- HTTP 生命週期測試：19／19 PASS；新增真實 loopback headers/body 邊界的中斷、較舊失敗／較新有效消費者、HEAD、完整 body 的 close failure、retire 後來源身分與資料一致性。
- 修改四檔 Flutter 靜態分析：No issues found。兩個 production 檔案格式檢查沒有額外變更；diff --check 通過。
- SDK／lock／patches 與既有隔離種子一致，重用私有 SDK/cache；沒有修改種子 SDK 或全域 Git 設定。

## 待驗收與風險

此文件建立時尚未建置或安裝本候選，沒有修正後的實機結果。預定 DEV Build ID：`resume-response-20261026-01`。

需要驗證已中斷 GET 的續播錯誤是否消失，以及停止重開是否增加可見延遲或緩衝；不得只憑錯誤計數改善判定成功。較長正常播放仍可能暴露原有 15 秒寫入逾時與播放器緩衝滯後的互動，本候選未改動該政策。

需回歸快速 Seek、一般 Seek、健康回應的續播、音訊、自然 EOF 與關閉後資源清理。只有離線 EOF 契約通過，不宣稱完整影片自然 EOF 已實機驗收。

保留 4a806ca3b 及其 APK 作為回退；不提升穩定基準，不推送、建立 PR 或正式發布。

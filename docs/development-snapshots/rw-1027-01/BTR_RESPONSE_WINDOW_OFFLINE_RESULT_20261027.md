# 有限 HTTP 回應離線反例：不採用

結論：512 KiB 的有限 206 回應可以完整續接資料，但不能保證釋放背壓中的八個有效回應，也不能取代現有 stop／retire 安全回退。此方向在離線門檻即未通過，停止修改；沒有建置 APK、安裝或操作手機。上一輪已還原的 55fd DEV APK 沒有被本輪替換。整體播放目標仍未達成。

## 問題與規格依據

既有修正以原生 stop 完成後才退休 GET，避免取消仍有有效消費者的資料。研究問題是：若代理以較小、完整且正確宣告的 206 回應自然結束，能否減少必須停止並重開播放器的情況。

[RFC 9110 §15.3.7](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.3.7) 允許服務端以自描述的 206 回應滿足請求資料的一部分；客戶端須依 Content-Range 判斷是否續取。[FFmpeg n9.0.1 http.c](https://github.com/FFmpeg/FFmpeg/blob/n9.0.1/libavformat/http.c) 的 parse_content_range／http_buf_read／http_read_stream 路徑會記錄回應結尾，到達此邊界而未到完整表示結尾時再請求後續資料。這只確認上游原始碼行為，沒有將它當作本專案 Android 原生庫的執行驗收。

## 隔離範圍

工作樹 .btr-wt/rw-1027-01；分支 codex/btr-response-window-20261027-01，從 edaf13a62（55fd 播放實作及既有報告）建立，不含縮圖候選。SDK 3.47.7、lock、patch 輸入經既有 setup 核對後重用同專案私有 cache；套件以私有 PUB_CACHE 離線解析，不更改全域設定或種子 SDK。

- policy.dart 新增開放尾段請求的回應邊界計算；不改 Range 語法驗證。
- transport.dart 僅在 threaded 且有強 ETag 身分時，讓 bytes=N- 回應最多 524288 bytes。Content-Length／Content-Range 都宣告實際回應區間，完整表示長度及 ETag 不變。
- 無 Range 的完整 200、HEAD、明確尾端、suffix 及無強身分的 direct 路徑維持原契約；上游 Range／來源／長度／ETag／編碼及 body 檢查完全保留。
- 預設停用；只有 BTR_DEVICE_TEST 且 Build ID=response-window-20261027-01 的特定 DEV 建置才預設啟用。離線測試透過建構參數啟用。未修改控制器 stop／retire、CDN、播放器設定、多線程或 8／4／16 上限。

這不是採用中的修正。獨立分支保留已失敗的成功假設測試，方便重現否決結果；不要把此分支的測試集或候選視為全數通過。

## 實際離線證據

只使用 FakeCdn／loopback；測試 URL 經 fixture 映射，未接觸真實 CDN 或裝置。資料為 12 MiB + 133 bytes 的確定性序列。

| 情境 | 結果 |
| --- | --- |
| 開放尾段分 25 個 206 回應續接至自然 EOF | 每個位元組、Range、Content-Length、總長、ETag 核對通過；越界請求 416 |
| HEAD／完整 200／明確尾端／suffix | 原契約及資料通過 |
| 無強 ETag | 不縮短 direct 回應，資料通過 |
| 下一個區間 ETag 改變 | fail closed，拒絕回傳錯誤資料 |
| 完整尾段、八個有效但暫停讀取的消費者 | 第九個請求實際 503，控制情境通過 |
| 512 KiB 回應應自行清空八份容量的假設 | 失敗：四秒內沒有歸零，原失敗測試保留 |
| 失敗後的專用取證 probe | 拒絕快照、所有消費者的後續資料及資源釋放均核對 |

專用 probe 的第九個拒絕瞬間，獨立 rejections 快照為：capacityCause=response-limit、openResponses=trackedResponses=8、activeHandlers=0、parkedWriters=8、pendingAdmissions=0、admissionWaitMs=0、upstreamConnections=0。八份 responseDone 均 pending、tokenCancelled=false，實際處於 proxy-write／backpressured；已交付計數介於 65536–327680 bytes，尚未完成 524288-byte 回應。

因此本例在執行槽與上游皆空閒時仍發生容量拒絕，直接排除執行槽等待逾時作為這筆拒絕原因。這些消費者的有效性也不只靠事件或 pending 推測：probe 隨後恢復八個讀者，每個都完整讀回其宣告的 512 KiB 並逐位元組核對，正常取消數為零。讀取後 open／active／parked／上游歸零，下一個 GET 成功。這是有效消費者背壓的真實離線反例，不能外推實機先前八個 GET 全部有效或全部已失效。

去重後八個情境中七個達到各自預期，一個原成功假設失敗；不是候選 8/8 PASS。最初另有測試編譯 const 錯誤及 raw HTTP 客戶端 Host 缺少埠號造成 403，均修正後針對性復測，原日誌保留；沒有放寬代理 Host／capability 驗證。最終受影響檔案靜態分析 No issues。因實驗已被反例否決，不再重跑無關完整測試、建置或實機。

可針對 response_window_test.dart 的 probe: 情境重現；測試預設不寫檔。若需保存新的快照，BTR_RESPONSE_WINDOW_PROBE_OUT 須指定另一個專案內新路徑，已存在時拒絕覆寫，避免重跑修改本次封存證據。

## 對完整目標的核對

| 要求 | 現有權威證據與狀態 |
| --- | --- |
| 503 的真正觸發與消費者管理 | 既有 C1 實機 response-limit 快照、原生停止後才退休的控制器 fixture，以及本次八個已確認有效讀者的反例；禁止從背壓推斷可取消 |
| 快速 Seek 不再因代理管理而 503 | 55fd 已測 S1／H1 無 503；本次方案不能代替既有回退，未新增實機通過範圍 |
| 無播放器錯誤、異常緩衝、洩漏及不同步 | 更快 Seek 仍有 http-response-interrupted、原生視訊訊息、session 內圖形記憶體增長；較新候選人工觀察不可用，未達成 |
| 一般 Seek、正常播放及 4K 音訊不退化 | 沿用既有範圍的報告；不把純 Dart 或原始碼續接路徑升格為新的 Android 聲畫證據 |
| CDN 備援、Range／身分與資料完整性 | 本次 ETag／Range／位元組離線情境通過；未新增實機故障切換證據或放寬安全檢查 |
| 安裝產物、回退與隔離 | 既有 55fd APK 與穩定基準保留；本次為未建置、未安裝的否決候選，不推送或發布 |

下一步必須有能區分原生停止預期中斷、實際播放失敗及 GPU／原生資源所有權的證據，並補可觀察的同條件聲畫驗收。不能以更小回應、提高容量、提前取消有效 GET、消音錯誤計數或反覆同條件重跑代替。證據不足時依使用者停止規則保留最佳已驗證版本。

原始資料與日誌：evidence/response-window-offline-20261027-01/。此前的縮圖候選與還原報告仍保存在 sp-1026-01 工作樹，未覆寫其封存證據。

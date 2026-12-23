# HTTP 停止階段診斷

延續 f39804c91 的證據：一則 vo error 已識別為 AImageReader -30001，兩則 FFmpeg error 仍未知，且發生於 native unload、早於代理回應退休。查核 transport.dart 已有 response.done 的錯誤取消監聽；沒有以新 GET、Seek generation 或寫入背壓推定舊消費者失效，也未改動取消規則。

本候選只擴充 native_failure_hint.dart 的 HTTP 固定階段，以及 metrics.dart 的三個固定 libav namespace 列舉，測試位於 native_failure_hint_test.dart。HTTP 來源為實際套件對應 [FFmpeg n9.0.1 libavformat/http.c](https://github.com/FFmpeg/FFmpeg/blob/n9.0.1/libavformat/http.c)，元件來源為 [mpv v0.41.0 common/av_log.c](https://github.com/mpv-player/mpv/blob/v0.41.0/common/av_log.c)。11 個靜態訊息前綴／組成字串已在已安裝 APK 的 libmpv.so 核對。

診斷區分讀取中斷、提前結束、offset／chunk／method／version 等 HTTP 階段，不推定具體 HTTP 狀態、不保存 offset、任意元件、完整 URL 或訊息後綴。固定元件僅 ffmpeg/audio、video、demuxer，輸出列舉名稱；不輸出 codec 名稱。保留原生 error 與 playerErrors 計數，不將取消相關文字視為已確認無害或自動抑制。

沒有修改播放器、CDN、Range、身分與完整性驗證、回應取消或 8／4／16 限制。17 項相關離線測試 PASS，三個修改 Dart 檔靜態分析通過；最後僅將等價 null 條件改為 null-aware map 元素並復查該檔。未重跑未受影響的完整測試。

## 實機短測與人員觀察

程式提交 55fd75e41ae518c0330a11ea646ddf8b8b2bcae2，Build ID http-stop-diag-20261027-01。ARM64 DEV 建置 76.4 秒成功，APK SHA-256 7045264a52354ef213332d495a81b84003466c40aedb4817ea48b10a691579cf；DEV 包名、原簽章、權限、AOT Build ID 核對通過，libmpv／libflutter 與前版相同。install -r 成功，手機 APK 雜湊相同，未清除資料。

唯一確認 POCO M2012K11AG／[redacted]，僅 DEV com.example.piliplus.btr.experiment.dev。使用者先確認在手機旁可觀察；開始前明確通知。H1 以指定 BV1kUpsedE4R、既有 4K／HEVC／1.0X 設定測試，在同一次有界工具執行完成開片、健康判斷、三次快速 Seek、取樣與正常關閉；沒有跨模型回合持續播放。前置確認播放中、緩衝 54.7 秒；實際目標 809872／3099524／1912297 ms，約 1.37–1.40 秒間隔。

Session 27.112 秒，開片至關閉壁鐘 31.305 秒；最後 Seek 時間軸恢復指標 2001 ms。playerErrors／額外緩衝／容量 503／requestFailures／terminalFailures 均零。使用者即時回覆：「Seek 後聲音恢復、畫面持續前進，未察覺不同步」。這是本次短測的人耳與畫面主觀驗收，不等同聲學儀器、精確每次第一幀或長時間同步證明；回覆與範圍保存在 human-observation.json。

vo 仍有一則 android-image-acquire／-30001。兩則未知 error 現已確認 component=ffmpeg-video，來源為視訊解碼 AVCodecContext，而不是本次 HTTP 階段分類；內容仍未知，不因沒有命中 HTTP 提示就排除上游資料的間接影響。兩則事件在 18584 ms，native unload 18582 ms，八筆 player-stopped 回應釋放於 18737 ms。這反對直接將它們歸因為本次代理退休後才截斷回應，但不能僅憑時間宣稱是無害的停止訊息。

一次 seek-capacity 重開，八筆舊 GET 有 released／player-stopped 紀錄，consumerValidity 仍 unobservable。關閉後 current=null，active／open／waiting／parked、上游及各軌保留歸零。一般事件未丟棄；lifecycle 丟棄八筆，不宣稱保存全部請求歷史。兩軌均 ALI-OV，影音表示 6507038367／45633327 bytes，single-origin-strong-etag。

PSS 533771→999195 KiB，Graphics 193296→605352 KiB，未達 1048576 KiB 停止門檻。關閉後 PSS 358095／Graphics 156460 KiB。沒有因此證明 session 內記憶體峰值受控、沒有 native／GPU 洩漏或 BTR 比健康原始模式快。

原始 JSON 手機與本機 SHA-256 相同：aad4533ffb0e1cf7615716bd0c619ae5865875774a3915470129fe69bebd975b。手機目前安裝本診斷版、combined／自動線程／preferredCdn=null，影片已關閉。所有舊候選與證據保留。整體驗收仍未達成：視訊解碼訊息內容與原因、記憶體成長界限、相對效能及精確第一幀仍未解決；不提升正式穩定版本。

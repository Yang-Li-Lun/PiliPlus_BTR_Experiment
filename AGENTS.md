# PiliPlus BTR｜Android DEV

Windows 本機，檔案限專案。根工作樹維護，開發建置用 `codex/btr-development` 或獨立候選。保留原始播放、BTR、快速起播、拖曳預載、音畫同步與緩衝恢復。
- 同步前核對 Git 狀態，讀開發樹 AGENTS.md、BTR_UPSTREAM.md、tool/btr_upstream.json、BTR_EXPERIMENT.md。由 tool/btr_sync_upstream.ps1 同步官方 main（本機 main 含 BTR）。衝突三方比對、精確 stage，測試並建 ARM64 DEV。重用前核對 SDK、lock、patches，不改種子 SDK 或全域 Git。短路徑重試依開發樹 BTR_UPSTREAM.md「驗證與工具鏈」。
- 保留功能、穩定與接受分支、tags、舊 APK、evidence、UNRESOLVED／BLOCKED。禁改寫歷史、建 PR、自動升穩定版或發布。
- 實測須明確授權。ADB 前唯一確認 POCO F8 Ultra `$env:BTR_DEVICE_SERIAL`（`25102PCBEG`），否則停止。只准此機 `com.example.piliplus.btr.experiment.dev` 安裝、播放、Seek、介面操作、截圖及唯讀診斷。禁操作其他裝置或 App、清資料、改系統安全設定或 Root。Git、離線測試、APK、實機分列，實機驗收、長播、效能、升穩定版與發布須實證。
- 開發樹執行 `pwsh -File tool/btr_contract_tests.ps1`。實質開發成功交付前按臺北實際完成日（禁依檔案時間）合併維護根 DEVLOG.md，保留人工與歷史內容，記決策、結果、失敗、未驗證項、後續及已知 SHA／非敏感證據。日誌維護不授權變更歷史工作樹、封存 APK、DEV 簽章、驗證封存或 Git 遠端。

## 開發資產同步

- 每次交付必須將本次無法靠公開資源或編譯還原的程式、測試與開發文件同步至 Yang-Li-Lun/PiliPlus_BTR_Experiment。開發版推送 codex/btr-development，維護文件與歷史工作樹差異保存在 codex/btr-maintenance 的 docs/development-snapshots。以遠端分支為基準，逐檔審查並移除私人資訊。禁直接推送含裝置序號、使用者路徑、私人紀錄、簽章資料、金鑰或憑證的本機歷史，不更動 main、穩定分支與標籤。只同步授權的開發資產，禁止強制推送。同步後核對遠端提交與檔案。可見性異常、衝突、驗證失敗或無法安全排除私人資訊時，停止相關推送並明列尚未同步項目。

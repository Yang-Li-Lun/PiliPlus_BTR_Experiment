# BTR 上游同步入口

本機開發分支是 `codex/btr-development`。它已整合 PiliPlus 2.2.1、BTR、音畫同步、快速起播、拖曳預載及中途緩衝恢復。版本與來源保護規則由該分支的 [維護指南](https://github.com/Yang-Li-Lun/PiliPlus_BTR_Experiment/blob/codex/btr-development/BTR_UPSTREAM.md) 和 `tool/btr_upstream.json` 管理。

在此根目錄使用 PowerShell 7。第一行列出工作樹，第二行只查看本機預定來源，均不抓取更新或建立候選。

~~~powershell
git worktree list
pwsh -NoProfile -File .\tool\btr_sync_upstream.ps1 -PlanOnly
~~~

要求同步 PiliPlus 時，先讀開發工作樹的 `AGENTS.md`、`BTR_UPSTREAM.md`、`BTR_EXPERIMENT.md` 和 `tool/btr_upstream.json`，再檢查 Git 狀態。根目錄同一指令移除 `-PlanOnly` 後會轉交開發工作樹的同步工具。找不到開發工作樹、工具有未提交變更或來源缺少開發歷史時，工具會停止。

保留根工作樹 `codex/btr-maintenance` 的舊應用程式與本機檔案。往後的程式修改與建置使用開發分支或其獨立候選。`main` 已含 BTR，純上游為官方 PiliPlus 的 `main`。

[穩定使用版接受紀錄](.btr-wt/up-1027-01/BTR_STABLE_ACCEPTANCE_20261106.md)及[版本清單](tool/btr_current_recommendation.json)保留原有定位。本機穩定建置為 `790e357f661b935b5eb064d9affa54279b0c51a9`，`codex/btr-accepted` 保留接受紀錄。一般同步不移動穩定或接受分支，既有 UNRESOLVED／BLOCKED 仍保留。

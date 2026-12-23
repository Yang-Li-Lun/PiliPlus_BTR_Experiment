# PiliPlus BTR — 歷史 Worktree 退役前置審查交接

**審查日期**：2026-10-30（臺灣）
**範圍**：本機 `<BTR_ROOT>`，唯讀；未讀取其他專案。
**執行狀態**：僅完成檔案、Git、APK SHA-256、證據與 Junction 依賴調查；沒有複製、移動、刪除或修改本機檔案，也沒有執行 APK 建置或實機測試。

## 1. 專案定位與保留政策

專案用途：將 Bilibili-thread-ripper 的多 Range／多 CDN 加速能力整合到 PiliPlus Android DEV 版本，同時保留播放穩定性、上游同步與版本回退。

- 主工作樹：`<BTR_ROOT>`
- 主維護分支：`codex/btr-maintenance`
- 主 HEAD：`5f1d067c176cd1d81202e69e67631619e705f539`
- 主工作樹既有未提交狀態：` M AGENTS.md`，另有未追蹤 `.codex-remote-attachments/`。必須保留，不得覆寫。
- 暫用建議原始碼：`55fd75e41ae518c0330a11ea646ddf8b8b2bcae2`；標籤 `btr-user-trial-20261027-55fd75e41` 存在。
- 暫用 APK：`.btr-wt/sp-1026-01/build/btr-candidates/http-stop-diag-20261027-01/PiliPlus-BTR-HttpStopDiag-20261027-01-dev-arm64-v8a.apk`。先前已核對存在、大小 24,539,943 bytes 與 SHA-256 `7045264a52354ef213332d495a81b84003466c40aedb4817ea48b10a691579cf`。
- 歷史穩定基準：`788faa8abee2ff325205d89a9fa24869821685e3`；不自動提升。
- `AGENTS.md`、`BTR_UPSTREAM.md` 及 `BTR_DEVELOPMENT_INDEX.md` 現行政策要求保留候選 Worktree、回退 Commit、tag、DEV APK 與 evidence。退役前需要明確調整保留決策並取得授權；不得僅憑本交接啟動刪除。

## 2. 全案占用與已完成調查

早前唯讀掃描的專案總邏輯大小：18,431,430,155 bytes，約 17.17 GiB；`.btr-wt` 約 7.96 GiB、主 `.toolchain` 約 7.50 GiB。

Git 共登錄 22 個 Worktree（主 1、額外 21）。21 個附加工作樹均無已追蹤檔案的未提交修改。一般未追蹤檔案為零，但 Git 忽略的 APK、證據、工具鏈與產生檔不在此判定內。

原先選出的 13 個優先候選逐檔統計：
- 合計 3,323.56 MiB，共 88,728 個一般檔案；跳過 546 個 Reparse Point。
- 一般建置中間產物 2,167.63 MiB。
- `build/btr-candidates` 420.82 MiB（含 18 份 APK、16 種不同 SHA-256）。
- Flutter／Gradle 等產生資料 414.01 MiB。
- `evidence` 2.34 MiB、284 個檔案（分布於 7 個工作樹）。
- 其他檔案 318.72 MiB，包含 Git 已追蹤內容。
- 各候選 `.toolchain/btr-debug.keystore` 雜湊與主工具鏈種子檔一致。
- 主維護線已追蹤的文件及程式沒有直接以這 13 個 Worktree 名稱引用路徑；這不等於所有非 Git 檔案都無引用。

## 3. 重要：Junction 跨 Worktree 依賴

已實讀 Windows Junction 實際 Target。三種路徑 `flutter`、`pub-cache`、`gradle-home` 在下列鏈路上具有同樣的依賴：

`ip-1027-01`、`rw-1027-01`
→ `sp-1026-01`
→ `wi-1026-01`
→ `sc-1026-01`
→ `rp-1026-01`
→ `cr-1023-01`
→ `cap-1022-01`
→ `pf-1018-08`
→ `diagnostics-export-1018-01`
→ 主 `.toolchain`

**因此 `wi-1026-01`、`sc-1026-01`、`rp-1026-01`、`cr-1023-01`、`cap-1022-01` 這 5 個工作樹全部暫緩退役（合計 1,240.63 MiB）**。在重新建立、精確驗證下游 Junction 與 SDK/patch/lock 相容性以前，不得刪除它們；直接刪除會破壞保留工作樹的路徑。

其他相關依賴：
- `pf-1017-06 → pf-1017-05 → pf-1017-04 → pf-1017-03 → 主工具鏈`。
- `fix-1017-01 → 20261016-01 → 主工具鏈`，其中 `20261016-01` 因文件仍引用而保留。
- `dv-1022-01 → pf-1018-08 → diagnostics-export-1018-01 → 主工具鏈`。
- `up-1027-01` 使用獨立 Flutter 與 Pub cache（本輪不退役）。

任何未來 Worktree 退役都必須避免沿 Junction 遞迴清理，且不能使用未驗證會如何處理 Reparse Point 的強制遞迴命令。

## 4. 目前剩餘 8 個可進一步審查的 Worktree

| Worktree | HEAD（前 10 字） | 邏輯占用 |
|---|---|---:|
| `pf-1017-02` | `f764b9ce6d` | 272.7 MiB |
| `pf-1017-03` | `326bf3872e` | 272.0 MiB |
| `pf-1017-04` | `2e896d6e9b` | 245.4 MiB |
| `pf-1017-05` | `103a207e76` | 245.7 MiB |
| `pf-1017-06` | `e41269c0d8` | 245.8 MiB |
| `pf-1018-07` | `03804e1e61` | 248.5 MiB |
| `fix-1017-01` | `d0b600e9b8` | 271.7 MiB |
| `dv-1022-01` | `08020b4dfe` | 281.1 MiB |

八個合計約 **2,082.93 MiB**，組成：
- `build` 非 `btr-candidates` 中間產物：**1,333.36 MiB**
- `build/btr-candidates` 歷史交付資料：**280.44 MiB**
- 可重建的其它產生資料：**271.42 MiB**
- `evidence` 原始資料：**2.34 MiB**
- 其他（主要為 Git 工作副本）：**195.35 MiB**

若正式保留 280.44 MiB 候選交付檔與 2.34 MiB 證據、保留 Git 分支/Commit 後退役這 8 個工作目錄，概算可不再常駐的邏輯占用約 **1,800.15 MiB**。尚未核算 NTFS 實際配置量與硬連結影響，不可將此數值視為已釋出的空間。

## 5. APK 與證據完整性

對上述 8 個工作樹已逐一計算所有 APK、`btr-candidates` 非 APK 檔、全部 evidence 檔的 SHA-256（僅在審查輸出中呈現，**尚未持久化為正式保全清冊**）。

- 共 **28 份 APK 檔**，但只有 **10 種不同 SHA-256**。
- 其中 `build/btr-candidates` 有 **12 份 APK、10 種 SHA-256**。
- 其餘 `build/app/outputs` 的 **16 份 APK 均與某份 `build/btr-candidates` APK 的 SHA-256 完全相同**，沒有發現只存在於 `build/app/outputs` 的獨立 APK 內容。
- `pf-1017-02`、`fix-1017-01` 各有一組 `btr-candidates` 內的完全相同 APK 副本。
- 284 個 evidence 檔案分布：
  - `pf-1017-02`：41
  - `pf-1017-03`：49
  - `pf-1017-04`：36
  - `pf-1017-05`：33
  - `pf-1017-06`：45
  - `pf-1018-07`：57
  - `fix-1017-01`：23
  - `dv-1022-01`：0

**尚未完成獨立保全或替代路徑驗證**：目前所有歷史 APK、證據仍位於各自工作樹，不能直接移除。

## 6. 後續步驟與授權邊界

1. 由 Codex 在本機真實 repository 建立**持久化的逐檔 SHA-256 清冊**，涵蓋 8 個工作樹的所有 `build/btr-candidates` 檔案、284 個 evidence 檔、引用它們的報告，並核對 Git 分支/HEAD、標籤與種子簽章。
2. 先擬定不破壞歷史引用且符合新的明確保留授權的保存方案；在未取得該授權前不可移動、刪除原件，也不可改寫現況文件假稱已退役。
3. 在方案確認後，使用受控、逐工作樹的退役流程。不得跟隨 Junction、不得刪 Git refs/Commit/tag 或 `sp-1026-01`/`ip-1027-01`/`rw-1027-01`/`mt-1027-01`/`up-1027-01` 以及上述五個工具鏈中繼工作樹。
4. 使用者尚未明確指定 MCP 寫入或正式永久刪除的執行授權；依專案規則，未來本機修改交由 Codex 執行。正式清理需另行確認刪除名單、保全收據與不可逆影響。
5. 更新期間不得讀取或修改 `<BTR_ROOT>` 以外的資料夾，不得 push、建 PR、操作 Android 裝置、DEV 簽章內容或敏感資料。

此交接只記錄已驗證的前置審查，不宣稱保全、退役或磁碟釋放已完成。

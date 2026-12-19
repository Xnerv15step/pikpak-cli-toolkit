# PikPak CLI Toolkit

一套以 Windows CMD 與 PowerShell 為基礎的 PikPak 檔案整理工具。適合需要管理大量雲端影片、整理多層資料夾，以及清除內容重複檔案的使用者。

所有操作均透過已登入的 PikPak CLI 完成，不需要下載影片到本機，不需要 Python、rclone 或額外的圖形介面，也不需要在腳本中填寫帳號、密碼或 Token。本專案為非官方工具，與 PikPak 無隸屬關係。

## 功能總覽

| 功能 | 啟動檔 | 操作範圍 | 是否修改雲端 |
| --- | --- | --- | --- |
| 批次改名 | [pikpak_rename.bat](rename/pikpak_rename.bat) | 指定資料夾第一層的影片 | 確認後改名 |
| 影片扁平化 | [PikPakVideoFlatten.bat](flatten/PikPakVideoFlatten.bat) | 指定資料夾及其所有子資料夾 | 確認後搬移，空資料夾另行確認 |
| 重複檔案掃描與清理 | [PikPakDuplicateAuto.bat](auto/PikPakDuplicateAuto.bat) | 雲端根目錄及可存取的子資料夾 | 可唯讀掃描；兩次確認後才移至回收桶 |

## 安裝與準備

### 環境需求

- Windows 10 或 11，能執行 Windows PowerShell（`powershell.exe`）。
- 已安裝 PikPak CLI，並完成登入。
- CLI 已加入 PATH，且支援 `ls --raw --limit --token`。
- 根據功能需要支援 `rename`、`mv`、`rm`；使用清理功能前必須確認 `rm` 預設移至回收桶。

在 CMD 中執行以下指令，確認環境正常：

```cmd
where pikpak
pikpak --version
pikpak auth status
pikpak ls --raw
```

如果尚未登入，使用 `pikpak auth login`。若 CMD 找不到 `pikpak`，請先確認執行檔和 PATH 設定，不必修改腳本內的程式碼。

### 下載與啟動

從 GitHub 點選 **Code > Download ZIP**，解壓縮後保留每組 BAT 和 PS1 在同一個資料夾。雙擊 BAT，或在 CMD 切換至工具所在目錄執行即可。

```text
pikpak-cli-toolkit/
├── rename/
│   ├── pikpak_rename.bat
│   └── pikpak_rename.ps1
├── flatten/
│   ├── PikPakVideoFlatten.bat
│   └── PikPakVideoFlatten.ps1
├── auto/
│   ├── PikPakDuplicateAuto.bat
│   └── PikPakDuplicateAuto.ps1
├── README.md
├── .gitignore
└── .gitattributes
```

### 如何取得資料夾 ID

批次改名與影片扁平化都需要 PikPak 的資料夾 ID，不是資料夾名稱、分享連結，也不是 Windows 本機路徑。

```cmd
pikpak ls --raw
pikpak ls FOLDER_ID --raw
```

第一行列出根目錄；第二行列出指定資料夾內容，將 `FOLDER_ID` 替換成實際 ID。JSON 中尋找 `kind` 為 `drive#folder` 的項目，核對 `name` 後複製其 `id`。資料量大時列表可能分頁，可透過 `pikpak ls --help` 查看 `--token` 的用法。ID 區分大小寫。

---

## 1. 批次改名

適合清除影片檔名開頭的廣告、網站名稱、亂碼或無關前綴。輸入一段關鍵字，工具會找到第一次出現的位置，移除其前面所有字元，保留關鍵字本身、後續文字與影片副檔名。

例如，輸入關鍵字 `DEMO`：

| 原始名稱 | 處理結果 |
| --- | --- |
| `upload_042 DEMO-001.mp4` | `DEMO-001.mp4` |
| `example.com demo-002.mkv` | `demo-002.mkv` |
| `DEMO-003.mp4` | 不變 |
| `other-004.mp4` | 跳過 |

搜尋不區分大小寫，不會強制修改原本關鍵字的大小寫，也不使用正規表達式。

### 操作步驟

1. 執行 `rename/pikpak_rename.bat`。
2. 在 `PikPak Folder ID` 輸入目標資料夾 ID。
3. 在 `Keyword` 輸入要保留的起始文字。
4. 查看 `[OLD]`、`[NEW]` 對照及 `Matched`、`Ready` 統計。
5. 確認無誤後輸入 `Y` 或 `YES`（大小寫不限）執行；其他輸入則取消。

### 處理規則與限制

- 僅處理指定資料夾的第一層，不會遞迴改名或改資料夾名稱。
- 依影片 MIME 類型或副檔名辨識影片。常見格式包含 MP4、MKV、AVI、MOV、WMV、FLV、WEBM、M4V、TS、MPEG、MPG、3GP。
- 找不到關鍵字、不需改名、與現有檔案撞名，或本次改名產生重複目標名稱的項目會略過。
- 依 CLI 回傳的副檔名欄位重組新名稱。若該欄位不正常，請依預覽判斷，不要直接確認。
- 執行時逐筆顯示 `[SUCCESS]` 或 `[FAILED]`。目前不會產生獨立的改名紀錄，也沒有一鍵還原功能。

---

## 2. 影片扁平化

將指定資料夾底下所有層級的影片集中到該資料夾的第一層。適合已依主題、來源或類型分類，但不希望每部影片再被包在多層資料夾中的情況。

整理前：

```text
Archive/
├── A/
│   ├── movie01.mp4
│   └── cover.jpg
├── B/
│   └── More/
│       └── movie02.mkv
└── movie03.mp4
```

搬移並清理已確認為空的資料夾後，可能成為：

```text
Archive/
├── movie01.mp4
├── movie02.mkv
├── movie03.mp4
├── A/
│   └── cover.jpg
└── B/
```

`A` 含有圖片，因此保留。原本含有子資料夾的 `B` 可能在移除深層空資料夾後才變空，目前不保證一次清除所有新形成的空資料夾。

### 操作步驟

1. 執行 `flatten/PikPakVideoFlatten.bat`。
2. 輸入要整理的最上層資料夾 ID，而非個別子資料夾或影片 ID。
3. 等待遞迴掃描完成，核對 `Videos found to move`、`Ready to move`、`Skipped` 和 `Subfolders scanned`。
4. 輸入 `Y` 或 `YES` 確認搬移。其他輸入取消。
5. 搬移完成後，如有已驗證為空的子資料夾，工具會再次詢問是否移除。先確認 `pikpak rm --help` 說明預設使用回收桶；不確定就拒絕第二次確認。

### 處理規則與限制

- 僅掃描使用者指定的資料夾及其後代，不會掃描整個雲端空間。
- 只搬移影片，不下載、不改名，也不搬移圖片、字幕、文件或其他非影片檔案。
- 影片辨識使用 MIME 類型、CLI 副檔名欄位或檔名副檔名。除了改名工具的常見格式，也包含 M2TS、MTS、VOB、OGV、HEVC。
- 已在目標第一層的影片不搬移；遇到現有同名檔案或多部影片將產生同一目標名稱，會跳過衝突項目。
- 若部分子資料夾掃描失敗，仍可能搬移已成功掃描的影片，但會停用空資料夾清理。
- 不會為了移除子資料夾而刪除其中的圖片或其他檔案；確認空資料夾後，移除前還會重新讀取內容。
- 如沒有影片需要搬移，工具會直接結束，因此不適合單獨作為通用空資料夾清理器。

搬移紀錄輸出至工具所在目錄的 `VideoFlatten_Log_*.csv`，包含檔名、檔案 ID、來源及目標資料夾 ID、狀態。

---

## 3. 重複檔案掃描與清理

整合原本的獨立掃描器與清理預覽功能。掃描從 PikPak 根目錄開始，遞迴查詢可存取的資料夾，涵蓋影片、圖片、文件等所有檔案類型，不需要輸入資料夾 ID，也不需要舊 CSV。

### 如何判斷重複

| 判斷方式 | 說明 | 是否納入自動清理 |
| --- | --- | --- |
| Same filename | 完整檔名相同，不分大小寫 | 否，僅供參考 |
| Same hash | PikPak 回傳的非空 Hash 相同 | 需進一步驗證 |
| Eligible hash group | Hash 為 40 位十六進位字元，且組內所有檔案大小均有效且一致 | 是 |

Hash 是服務端提供的檔案內容識別資訊，不是工具下載檔案後自行計算的結果。相同檔名可能是完全不同的內容；Hash 缺失或格式不符、檔案大小無效或不一致的群組不會自動清理。經重新壓縮或轉檔的影片，即使畫面相同，也可能有不同的 Hash。

### 保留策略

每組依當次掃描順序保留編號 1，其餘列為待移除副本。例如：

```text
Group 1 [1] KEEP /Collection A/movie.mp4
Group 1 [2] TRASH /Collection B/movie_backup.mp4
Group 1 [3] TRASH /Downloads/movie.mp4
```

`KEEP` 是保留的檔案，`TRASH` 是待移至回收桶的副本。排序不依檔名、建立日期或資料夾重要程度；同內容在不同分類各保留一份的需求，請不要直接確認此自動計畫。每次重新掃描也可能產生不同的編號 1。

### 操作步驟

1. 執行 `auto/PikPakDuplicateAuto.bat`。掃描期間會顯示已讀取的資料夾、檔案及待掃描資料夾數量。
2. 掃描完成後，查看同名群組、Hash 群組及符合清理條件的群組數量。若沒有符合清理條件的檔案，程式會直接結束。
3. 打開同目錄的 `CleanupPreview_*.txt` 或 `CleanupPlan_*.csv`，檢查完整保留與待移除路徑。
4. **只想掃描或預覽時，直接按 Enter 結束**。報告會留在本機，不修改雲端。
5. 確定要清理才輸入 `2`，查看 `pikpak rm --help` 的回收桶說明。再輸入 `YES`（大小寫不限）才會真正開始移除；其他輸入取消。
6. 等待操作完成。查看 `Removed`、`Skipped` 及清理紀錄。若發生錯誤，請先檢查紀錄，不要假設所有副本都已處理。

預覽統計範例（示意資料）：

```text
Folders scanned: 12 | Files scanned: 800
Same-name groups: 20 | Same-hash groups: 6 | Eligible hash groups: 5
KEEP: 5 | TRASH: 7 | Logical GB: 2.35
```

### 安全檢查

- 掃描會處理分頁，File ID 及分頁 Token 使用區分大小寫的比對。
- 列表格式不完整、重複 ID、父資料夾不符或掃描指令失敗時停止，不建立可執行的清理流程。
- 清理前重新比對保留檔與目標檔的 ID、Hash、大小、檔名、父資料夾及回收狀態。驗證不符時跳過，不會僅憑檔名清理。
- 每次移除後重新確認目標已不在作用中的資料夾，且保留的檔案仍符合計畫。
- 遇到清理指令失敗或無法驗證結果時停止後續操作，已完成的移除不會自動回復。
- 只呼叫 `pikpak rm <id>`，不使用永久刪除或清空回收桶指令。若 CLI 說明不符合已知的回收桶提示，阻止清理。

### 報表及紀錄

以下檔案產生在 `auto/` 目錄，每次掃描使用時間戳區分：

| 檔案 | 內容 |
| --- | --- |
| `PikPak_Duplicate_Report_*.csv` | 同名與相同 Hash 的群組、完整路徑、檔名、大小、Hash、File ID、父資料夾 ID。兩類群組可能重疊；沒有重複項目時不產生。 |
| `CleanupPreview_*.txt` | 符合清理條件的群組、編號、KEEP/TRASH、完整路徑，適合記事本直接查看。 |
| `CleanupPlan_*.csv` | 清理計畫及對應檔案資訊；不會因為輸出此檔而執行清理。 |
| `CleanupLog_*.csv` | 實際嘗試、移除、跳過、失敗及錯誤紀錄；清理時才會寫入。 |

`Logical GB` 是待移除副本的檔案大小總和（1 GB = 1,000,000,000 bytes），不代表移至回收桶後一定立即釋放相同雲端配額。

### 復原及限制

依目前已確認的 CLI 指令說明，可用回收桶查詢與復原：

```cmd
pikpak trash ls
pikpak trash restore FILE_ID
```

將 `FILE_ID` 替換為實際待復原的檔案 ID，並在回收期限前處理。回收桶不是永久備份。

整合版每次啟動皆重新掃描，不支援從舊掃描 CSV 匯入或接續既有計畫；不支援逐組指定不同保留策略。若中途停止，請核對清理紀錄後重新掃描。

---

## 資料安全與使用注意事項

- 所有報表只在本機產生，不會由本工具傳送至其他服務；PikPak CLI 本身仍需連線至 PikPak。
- 請勿將私人檔名、路徑、ID、帳號資料或憑證提交到公開儲存庫。`.gitignore` 已排除 CSV、清理預覽、常見設定檔與壓縮檔，但不應依賴忽略規則取代人工檢查。
- 操作時請停止其他正在對同一批雲端檔案執行改名、移動、刪除或寫入的程式。
- 預覽與實際操作之間仍可能有時間差；批次工具不能保證原子性，也沒有全域復原功能。
- 批次改名或影片扁平化建議先使用少量測試檔案；全域重複工具建議首次只掃描。
- BAT 使用 `-ExecutionPolicy Bypass` 啟動該次 PowerShell 程序，不會永久變更全系統的執行原則。請先確認下載來源與腳本內容。

## 版本整理與驗證狀態

目前只維護上述三項工具。獨立 `scan/` 和 `plan/` 已由 `auto/` 取代；原先從 CSV 離線產生預覽的流程不再單獨維護。

改名、扁平化、重複掃描與預覽曾在 Windows 使用。此版整合掃描報表與唯讀結束選項，尚未在 Windows 或真實 PikPak 帳號重新測試整合後的清理流程。請先唯讀掃描並核對報表，再決定是否執行。

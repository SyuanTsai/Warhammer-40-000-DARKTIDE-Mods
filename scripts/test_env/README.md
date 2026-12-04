# LuaJIT 本機安裝收據

使用本存放庫的 `scripts/test_env/Install-LuaJIT.ps1` 安裝 LuaJIT。Skill 的 `scripts/Install-LuaJit.ps1` 自 PR #76 起提供，目前固定於 `config/skill-pin.json` 的 Skill 版本已含該安裝腳本與選用的 `-LuaJitReceiptPath`（PR #80），所以本機有收據時自動傳遞會啟用。CI 由 `.github/actions/setup-luajit` 把建置好的 LuaJIT 發佈到 `${{ runner.temp }}/ai-test-environment/luajit/<commit>/`，以 `scripts/test_env/write_receipt.py` 從實際執行檔計算 SHA-256 寫出同格式收據，並匯出 `AI_TEST_ENV_ROOT`，因此 CI 也會傳遞收據（SYP-743）。

只有從 `<ToolRoot>/luajit/<commit>/luajit[.exe]` 選到受管理的執行檔、實際目錄名稱與 commit 完全相符，且 `<ToolRoot>/install-receipt.json` 是一般檔案時，協調器才考慮傳遞收據。自動傳遞需要 `PATH` 上有 `pwsh`，由 PowerShell 查詢目標入口的參數中繼資料。當入口宣告 `-LuaJitReceiptPath`（Skill PR #80）時，協調器會傳入收據。入口未宣告參數或查詢失敗時，協調器會記錄略過完整性檢查的原因。

`python -m scripts.test_env` 在找到可用的本機收據時會回報收據路徑和 `receipt available (not verified by this check)`。沒有收據時（例如未經受管理安裝），會回報 `receipt: null` 和 `no receipt (no integrity evidence)`。透過有效的 `LUAJIT` 覆寫選擇執行檔時也會回報這兩個值，即使覆寫指向受管理的同一個執行檔。Skill 收到收據後，會比對收據記錄的雜湊，驗證 LuaJIT 自該次安裝以來的完整性。

## SYP-743 四筆樣本重跑

`replay_samples` 會先把 NEW／OLD 原壓縮檔複製到本輪 repo 外的隔離工作目錄，再對副本驗證 SHA256，且只解壓已驗證的副本。工作集一律使用目前 repo HEAD 的 OLD 繁中；樣本 OLD 與 repo `.hash` 不同只會記錄在結果，不會中止重跑。它不執行翻譯、Apply、Receipt、Git 寫入或 GitHub／Drive 寫入。樣本與輸出目錄都必須位於 repo 外。

```powershell
# 使用 repo 目前固定的 Skill commit；預設讀取 %LOCALAPPDATA%\Temp\syp743-samples
python -m scripts.test_env.replay_samples

# 指定另一個完整 Skill commit、單一樣本、輸出與每 MOD timeout
$otherSkillSha = '<40 位小寫十六進位 commit SHA>'
python -m scripts.test_env.replay_samples `
  --skill-ref $otherSkillSha `
  --only markers-improved-aio `
  --samples-root "$env:LOCALAPPDATA\Temp\syp743-samples" `
  --out "$env:LOCALAPPDATA\Temp\syp743-replay\candidate" `
  --timeout-minutes 60

# 使用本機 Skill worktree，並與另一輪結果做 A/B 對照
python -m scripts.test_env.replay_samples `
  --skill-path E:\path\to\Skill-Darktide-Translate `
  --compare "$env:LOCALAPPDATA\Temp\syp743-replay\old\results.json"
```

輸出為 `results.json` 與逐 MOD 表格 `results.md`，包含 repo OLD 基準版本／SHA、樣本是否相符，以及 `pr_path`：`pr-ready`、`needs-translation`、`technical-block`、`needs-human` 或 `error`。阻擋分類直接使用 `scripts/mod_update_orchestrate/blocking.py` 的正式 `classify_workset_result`、ready／blocked 判斷與 `headline`，JSON／Markdown 會保留其 reason 結構及必要決策，不再使用暫行原因映射。只有 `pr-ready` 的 `would_create_pr` 為 `true`；`needs-translation` 為 `null`，Markdown 顯示「待翻譯」，表示 P3 必須先完成翻譯才可能建立 PR。

每筆樣本會比照 P3，在 repo root 建立一個 `.p3-localization-*` 暫存 run 目錄；成功、例外或逾時後只清除本輪記錄的該目錄。刪除前會把 `localization-workset.json` 複製到 `--out/<MOD>/`，第三方 NEW Lua 不會複製，只在結果 JSON 保留 SHA-256。結果若仍偵測到本輪 run 目錄，會加入警告。

RAR 樣本仍優先使用可由 `PATH` 找到的 7-Zip（`7zz` 或 `7z`）。只有 Windows 找不到 7-Zip 時，才改用 `%SystemRoot%\System32\tar.exe` 的 libarchive：先以 `-tf` 純檔名清單驗證路徑，再以 `-tvf` 固定 ASCII 欄位驗證項目類型與宣告大小，在解壓前拒絕連結、裝置檔、超量與高壓縮比項目；解壓後仍掃描實際類型、連結與大小。結果會記錄 `7z`、`tar` 或 `zip`，且 7z magic 不會誤標成 ZIP。工具不會自行下載或安裝；非 Windows、內建 tar 不存在，或其他不支援情況仍回報「缺 7-Zip，無法解壓 rar」。

`--skill-ref` 只接受完整 commit SHA，會用 git CLI 取得並驗證後快取於 `%LOCALAPPDATA%\Temp\syp743-skill\<sha>`。`--skill-path` 會記錄絕對路徑與 HEAD SHA；若 checkout 含已追蹤或未追蹤異動，版本顯示為 `<sha>+dirty(<內容雜湊前12碼>)`。兩者不可並用，未指定時採用 `config/skill-pin.json` 的固定 SHA，並透過共用讀取函式驗證。

# LuaJIT 本機安裝收據

使用本存放庫的 `scripts/test_env/Install-LuaJIT.ps1` 安裝 LuaJIT。Skill 的 `scripts/Install-LuaJit.ps1` 自 PR #76 起提供，目前固定的 Skill 版本 `c04621f` 已含該安裝腳本與選用的 `-LuaJitReceiptPath`（PR #80），所以本機有收據時自動傳遞會啟用；CI 沒有本機收據，行為不變。

只有從 `<ToolRoot>/luajit/<commit>/luajit[.exe]` 選到受管理的執行檔、實際目錄名稱與 commit 完全相符，且 `<ToolRoot>/install-receipt.json` 是一般檔案時，協調器才考慮傳遞收據。自動傳遞需要 `PATH` 上有 `pwsh`，由 PowerShell 查詢目標入口的參數中繼資料。當入口宣告 `-LuaJitReceiptPath`（Skill PR #80）時，協調器會傳入收據。入口未宣告參數或查詢失敗時，協調器會記錄略過完整性檢查的原因。

`python -m scripts.test_env` 在找到可用的本機收據時會回報收據路徑和 `receipt available (not verified by this check)`。CI 沒有本機收據時，會回報 `receipt: null` 和 `no receipt (no integrity evidence)`。透過有效的 `LUAJIT` 覆寫選擇執行檔時也會回報這兩個值，即使覆寫指向受管理的同一個執行檔。Skill 收到收據後，會比對收據記錄的雜湊，驗證 LuaJIT 自該次安裝以來的完整性。

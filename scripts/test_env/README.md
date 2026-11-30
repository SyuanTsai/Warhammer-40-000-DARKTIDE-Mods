# LuaJIT 本機安裝收據

使用本存放庫的 `scripts/test_env/Install-LuaJIT.ps1` 或 Skill 的 `scripts/Install-LuaJit.ps1` 安裝 LuaJIT。更新協調器只會在本機從 `<ToolRoot>/luajit/<commit>/luajit[.exe]` 選到受管理的執行檔，而且 `<ToolRoot>/install-receipt.json` 是一般檔案時，才考慮傳遞收據。

固定的 Skill 版本納入 PR #80 並在目標入口宣告 `-LuaJitReceiptPath` 後，協調器會自動傳入收據。舊版入口會記錄略過完整性檢查。CI 沒有本機安裝收據，預檢仍會回報 `no receipt (no integrity evidence)`。

`python -m scripts.test_env` 回報收據是否存在。Skill 收到收據後才會驗證 LuaJIT 自安裝以來的完整性。這項驗證不證明二進位檔的來源，存放庫也沒有固定全域二進位檔雜湊。

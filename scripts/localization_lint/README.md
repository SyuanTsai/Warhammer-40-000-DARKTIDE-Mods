# 繁中本地化檢查

執行 `python -m scripts.localization_lint --diff BASE HEAD`，以 Git 合併基準比對
PR 的 localization 檔案。自動更新流程透過 `lint_changes(git, base)` 比對暫存
內容。兩種模式的 Git 路徑均以儲存庫根目錄為準，並使用 `-M20%` 門檻辨識改名。
Git 留下新增與刪除記錄時，兩個 localization 檔案必須位於同一個完整父目錄或同一個
MOD 根目錄（`Warhammer 40,000 DARKTIDE/mods/<ModName>/`），且共同的回傳詞條 key
至少占舊檔與新檔各自的 50%，才以舊檔為基準。任一端有多個合格配對時，檢查會失敗並列出相關路徑。
Git 的 NUL 分隔清單先以位元組篩選，其他檔案名稱的編碼不影響檢查。

- 翻譯覆蓋率只檢查 Lua 回傳表可達的詞條，包括迴圈生成的詞條和巢狀具名詞條。
  `mod:add_global_localize_strings` 註冊的詞條也會納入，診斷使用 `return[global]` 開頭。
  未模擬的呼叫若收到含 `en` 欄位的詞條表，會在 stderr 列出呼叫名稱並標記 `NOT VERIFIED`。
  繁中存續檢查也會檢查區域輔助表及繁中映射。
- 新增詞條或修改英文時，`["zh-tw"]` 字串至少須含一個可見字元。比對英文異動時
  忽略字串邊緣的空白，並以同一方式比對具名 `en` 和位置式第一欄的英文。
  英文未異動時，新增或替換的繁中字串仍須含可見字元。
- 位置式第一欄可搭配具名 `["zh-tw"]`。現有格式沒有固定的純位置式繁中欄位，
  新增詞條或修改第一欄英文時，如果沒有具名繁中欄位，會回報「無法判定繁中欄位（位置式）」。
- 明示的 `["zh-tw"]` 欄位先檢查型別與可見性，靜態值須為字串。新增詞條若缺少英文、
  英文為空白或英文欄位型別有誤，會在 stderr 列為 `NOT CHECKED` 並略過英文覆蓋率檢查。
- 新增詞條的英文若是 proxy，會在 stderr 標記 `NOT VERIFIED`。若該詞條缺少 `["zh-tw"]`，
  檢查會回報缺譯並失敗。
- `Localize("loc_x")` 可用於英文或繁中欄位，兩欄可共用相同遊戲詞條。若英文只包含一個
  遊戲詞條且未指定繁中，檢查會放行並在 stderr 標記 `NOT VERIFIED`，實際譯文由遊戲解析。
- 可見性檢查會略過 Unicode 17.0 的 `Default_Ignorable_Code_Point`、空白、控制字元、
  格式字元、非間距組合字元、點字空白、未指派字元（`Cn`）及樣式標記（如 `{#color(255,0,0)}`
  和 `{#reset()}`）。比對英文原文前，兩個字串皆會移除預設可忽略字元、
  不具空白作用的控制與格式字元、點字空白及邊緣空白。處理後若相同且仍有 ASCII 字母，
  會判定為缺譯。
  檢查字母時略過格式指令（如 `%d`、`%s`）、佔位符（如 `{count}`、`{0}`）、樣式標記
  及遊戲詞條標記（如 `<localize:loc_x>`）。

## 允許沿用英文原文

品牌名稱等確定可沿用的詞條，請列入 `scripts/localization_lint/english_ok.json`。
`schemaVersion` 為整數 `1`。`entries` 的索引是相對於儲存庫根目錄的
localization 路徑，使用 `/` 分隔。每個路徑對應完整詞條 key 的清單，可從 lint
診斷複製 key。

~~~json
{
  "schemaVersion": 1,
  "entries": {
    "Warhammer 40,000 DARKTIDE/mods/Example/scripts/mods/Example/Example_localization.lua": [
      "return[\"brand_name\"]"
    ]
  }
}
~~~

例外只允許繁中沿用英文原文。清單、路徑及 key 以同一份 PR 或 index 快照驗證。
重複的 JSON 物件成員、找不到的路徑或回傳詞條 key 都會使檢查失敗。改名或刪除已列入清單的檔案或詞條時，
須一併更新清單。只修改清單也會觸發 PR 的 lint 工作。

## KNOWN LIMITATIONS（已知限制）

- 透過 `pairs(proxy)`、`#proxy`、`ipairs(proxy)` 或 `io_dofile` 載入的輔助檔案合併迴圈，
  可能靜默產生零列。這些動態來源屬於 `NOT VERIFIED`，由 SYP-718 項目 7 處理。
- `*_localization.lua` 以外的本地化資料不在檢查範圍內。
- 名為 `en` 的巢狀位置式子詞條仍可能與容器混淆，P2 尚未處理。
- 既有繁中存續檢查會拒絕衍生 key 集合發生變動，沿用 #438 的行為。註解中的
  `["prefix"..id]` 也可能觸發此規則。
- 大於 1e14 的不同數字 key 可能在攤平時合併。
- 無法載入或結構無效的基準檔案會阻擋比對，例如 `["zh-tw"] = false`。須透過另一項變更
  先修復基準。
- 遠端分支的必須通過檢查（required check）設定尚未驗證。

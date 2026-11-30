# 繁中本地化檢查

執行 `python -m scripts.localization_lint --diff BASE HEAD`，以 Git 合併基準比對
PR 的 localization 檔案。自動更新流程透過 `lint_changes(git, base)` 比對暫存
內容。兩種模式皆使用 Git 的 `-M20%` 門檻辨識改名。Git 留下新增與刪除記錄時，
若兩個 localization 檔案的直接父目錄名稱或檔名主體相同，且新檔仍有至少 50% 的舊
回傳詞條 key，就以舊檔為基準。任一端有多個合格配對時，檢查會失敗並列出相關路徑。
Git 的 NUL 分隔清單先以位元組篩選，其他檔案名稱的編碼不影響檢查。

- 翻譯覆蓋率只檢查 Lua 回傳表可達的詞條，包括迴圈生成的詞條和巢狀具名詞條。
  繁中存續檢查也會檢查區域輔助表及繁中映射。
- 新增詞條或修改英文時，`["zh-tw"]` 字串至少須含一個可見字元。比對英文異動時
  忽略字串邊緣的空白，並以同一方式比對具名 `en` 和位置式第一欄的英文。
  英文未異動時，新增或替換的繁中字串仍須含可見字元。
- 位置式第一欄可搭配具名 `["zh-tw"]`。現有格式沒有固定的純位置式繁中欄位，
  新增詞條或修改第一欄英文時，如果沒有具名繁中欄位，會回報「無法判定繁中欄位（位置式）」。
- 明示的 `["zh-tw"]` 欄位先檢查型別，靜態值須為字串。新增詞條若缺少英文、
  英文為空白或英文欄位型別有誤，會在 stderr 列為 `NOT CHECKED` 並略過英文覆蓋率檢查。
- 可見性檢查會略過 Unicode 17.0 的 `Default_Ignorable_Code_Point`、空白、控制字元、
  格式字元、非間距組合字元及點字空白。比對英文原文前，兩個字串皆會移除預設可忽略字元、
  不具空白作用的控制與格式字元、點字空白及邊緣空白。處理後若相同且仍有 ASCII 字母，
  會判定為缺譯。
  檢查字母時略過格式指令（如 `%d`、`%s`）、佔位符（如 `{count}`、`{0}`）
  和標記（如 `{#color(255,0,0)}`）。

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

- 依賴遊戲 API 或 proxy 產生的動態詞條屬於 `NOT VERIFIED`。若 `ipairs` 走訪
  proxy 時沒有產生任何列，lint 會靜默略過。SYP-718 項目 7 另行處理 proxy 政策。
- 既有繁中存續檢查會拒絕衍生 key 集合發生變動，沿用 #438 的行為。
- 大於 1e14 的不同數字 key 可能在攤平時合併。
- 基準檔案若有無效欄位，例如 `["zh-tw"] = false`，會阻擋比對，須透過另一項變更
  先修復基準。

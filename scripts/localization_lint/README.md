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

## 存續驗證結果

每次檢查都在 stderr 輸出摘要，包括沒有符合條件的檔案時。摘要首行格式為
`存續驗證摘要：已驗證 N 個欄位；NOT VERIFIED M 項；失敗 K 項`。
「已驗證」計入通過靜態覆蓋率或存續檢查的欄位，同一欄位只計一次。直接傳入檔案路徑時，
未提供 Git 基準，因此只計入通過載入型別檢查的靜態繁中欄位。「失敗」按錯誤項目計數。
回傳表與區域變數共用同一張表時，欄位與動態 key 都使用回傳路徑。載入失敗時，摘要會保留
中止前已收集的錯誤和動態診斷。

`NOT VERIFIED` 表示該項檢查已略過，繁中存續仍待確認。它涵蓋候選 proxy 欄位和動態 key、
受 proxy 影響而無法比對的舊英文、遊戲詞條回退，以及無法驗證對詞條表有何影響的呼叫，
包括接收 proxy 參數的 `table.merge`、`table.merge_recursive`、`table.add_missing` 和
`table.append`。對 proxy 執行
`pairs`、`ipairs` 或 `next` 時，原生迭代仍會讀取表中實際存放的資料。
依 Lua 的規則，`ipairs` 從索引 `1` 開始，遇到缺項即停止。只有無法得知的動態資料會標記為未驗證。
逐項格式為 `NOT VERIFIED <路徑> <key 或來源>：<原因>`。基準版本的動態診斷在路徑前標記 `OLD`，
與候選版本分開計數。一般及嚴格模式的未驗證明細各列至多 50 項，
超出時會列出總數與省略數。預設僅有 `NOT VERIFIED` 項目時仍以狀態碼 `0` 結束。

GitHub Actions 中，最多 50 個未驗證項目會各發出一個標題為 `NOT VERIFIED` 的 warning annotation，
內容包含 key 或呼叫位置。若 stdout 編碼無法表示某個字元，會輸出該字元的跳脫形式。
有設定 `GITHUB_STEP_SUMMARY` 時，三項計數也會附加到步驟摘要的 Markdown 表格。

可使用 `python -m scripts.localization_lint --diff BASE HEAD --strict-dynamic`，或設定
`LOCALIZATION_LINT_STRICT_DYNAMIC=1`。嚴格模式在 PR 比對和暫存區比對中，會將新增、修改或改名且修改的
localization 內所有未驗證項目計為失敗，包含檔案只調整格式的情況。未變更的檔案及純改名不納入動態檢查。
直接傳入檔案路徑時，指定檔案內的所有未驗證項目都計為失敗。有任何失敗時，命令以狀態碼 `1` 結束。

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

例外只允許繁中沿用英文原文。每次 PR 或 index 比對都以該次快照驗證整份清單的路徑及 key。
重複的 JSON 物件成員、找不到的路徑或回傳詞條 key 都會使檢查失敗。改名或刪除已列入清單的檔案或詞條時，
須一併更新清單。只修改清單也會觸發 PR 的 lint 工作。

## KNOWN LIMITATIONS（已知限制）

- 以 `iter ~= next` 等方式判別迭代器身分的程式，可能因載入器包裝 `next` 而走不同分支。
  直接把 proxy 當作原生迭代器的資料表參數，或傳給 `table.foreach`、`table.foreachi`，
  也可能略過動態診斷。
- Lua 5.1／LuaJIT 對表格的 `#proxy` 無法攔截，沙盒內一律得到 `0`。lint 另以語法層掃描
  （`dynamic_length_sites`）找出這類位置，記為 `NOT VERIFIED`，嚴格模式下失敗；掃描器本身
  發生例外時同樣記為 `NOT VERIFIED`，不會當成沒有命中。見下方「語法層掃描的已知限制」。
- `io_dofile` 讀取的輔助產生器不會執行。若沒有可觀察的 proxy 欄位、迭代或呼叫，
  這些來源產生的詞條可能略過且不出現在摘要中。
- `Mods.lua.io.open` 在受控載入中一律回傳 `nil`，並將呼叫位置標記為 `NOT VERIFIED`。
  依賴讀檔結果的分支可能略過。由於 proxy 本身是表格，像 `type(value) == "table"`
  這類型別判斷也可能讓程式短路或走不同分支。
- 對含有動態來源標記的字串使用 `:gsub` 或 `:match` 等方法語法時，可能移除來源標記，
  使處理後的結果失去動態來源資訊。
- `*_localization.lua` 以外的本地化資料不在檢查範圍內。
- 名為 `en` 的巢狀位置式子詞條仍可能與容器混淆，P2 尚未處理。
- 既有繁中存續檢查會拒絕衍生 key 集合發生變動，沿用 #438 的行為。註解中的
  `["prefix"..id]` 已不會觸發此規則（SYP-739）。
- 大於 1e14 的不同數字 key 可能在攤平時合併。
- 基準檔案的繁中欄位畸形（例如 `["zh-tw"] = false`）不再阻擋修復它的候選（SYP-739）；
  無法載入的基準檔案仍會阻擋比對。
- 遠端分支的必須通過檢查（required check）設定尚未驗證。

### 語法層掃描的已知限制

`dynamic_length_sites` 是語法層的保守判斷，不是完整的 Lua 語意分析。涵蓋範圍：直接繫結
（`local`、全域、多重賦值）、別名與成員存取（含建構後寫入的成員）、分支與 `repeat` 作用域、
遮蔽宣告。範圍內的漏報或誤報視為缺陷。

以下寫法不在涵蓋範圍內，可能漏報，登記為 `lint-length-scan-out-of-scope-flows`
（Skill `docs/known-gap-register.json`）。自動更新路徑由 Skill 掃描器獨立擋下，各類都有
最小重現實證：

- `rawset(t, k, loader())` 寫入的成員。
- `setmetatable(t, {__index = loader()})` 經由 metatable 取得的成員。
- 函式回傳值的流向，例如 `local function load() return mod:io_dofile(...) end`。
- 跨函式的別名，例如以參數傳入後在函式內寫入成員。

## PR 缺譯的 Skill 判定

GitHub Actions 先以 `--skill-request-out` 執行 lint 預檢，只把結構化的「缺少繁中翻譯」鍵寫入請求檔；語法、空白譯文、型別、舊譯文存續等其他錯誤仍會使預檢失敗。沒有請求時不 checkout Skill。

有請求時，workflow checkout `config/skill-pin.json` 固定的 Skill 版本，使用 LuaJIT 安裝收據，並以 PR base/head 的 merge-base 和 head MOD archive 呼叫 `New-LocalizationWorkset.ps1`。只有 workset 為 ready、無 blockers、coverage 為 `document-proof-v2`，且請求鍵精確對應到唯一 Skill unit 時，分類結果才會交給最終 lint。

最終 lint 只略過精確匹配的 `changeType=localized_source`、`action=NONE`。分類 JSON、OID、Skill pin、鍵對應、workset 狀態或 coverage 證據有任何問題時，保留原缺譯錯誤並以失敗結束。Workset 暫存資料會在 checkout 內建立並於分類後清除。

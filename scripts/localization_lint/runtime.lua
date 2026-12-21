-- 僅由 Python 啟動的受控載入器；chunk 無法取得主機 IO、debug、ffi 或套件載入器。
local source = assert(io.stdin:read('*a'))
local chunk, diagnostic = load(source, '=stdin', 't')
if not chunk then error(diagnostic, 0) end
jit.off()

local function copy(t)
    local result = {}
    for k, v in pairs(t) do result[k] = v end
    return result
end
-- Provenance is kept outside sandbox tables. String markers survive tostring and
-- concatenation; the wire format exports the source, never a guessed game value.
local proxy_sources, proxy_cache, marker_sources = {}, {}, {}
local global_entries, unverified_calls, proxy_iterations = {}, {}, {}
local function site_line(level)
    level = level or 2
    while true do
        local frame = debug.getinfo(level, 'Sl')
        if not frame then return -1 end
        if frame.source == '=stdin' then return frame.currentline end
        level = level + 1
    end
end

local function record_site(sites, name, line)
    if not sites[name] then sites[name] = {} end
    sites[name][line] = true
end

-- LuaJIT 每個行程的字串雜湊種子不同，原生 pairs 的順序會跨行程改變；MOD 依迭代順序
-- 留下的 local（例如迴圈最後一個值）也會跟著變。沙盒改以排序後的固定順序迭代，
-- 讓同一份原始碼每次產生相同的診斷（SYP-736 增量 strict 需要可重現的集合）。
-- Lua 本來就不保證 pairs 順序，排序後的順序仍是其中一種合法順序。
local key_rank = {number = 1, string = 2, boolean = 3}
local function key_before(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return (key_rank[ta] or 4) < (key_rank[tb] or 4) end
    if ta == 'number' or ta == 'string' then return a < b end
    if ta == 'boolean' then return (not a) and b end
    return tostring(a) < tostring(b)
end
local function ordered_next(state)
    while true do
        state.position = state.position + 1
        local key = state.keys[state.position]
        if key == nil then return nil end
        local value = rawget(state.target, key)
        -- 迭代中被移除的 key 不再出現，與原生 pairs 一致。
        if value ~= nil then return key, value end
    end
end
local function safe_pairs(t)
    local origin = proxy_sources[t]
    if origin then record_site(proxy_iterations, 'pairs(' .. origin .. ')', site_line()) end
    if type(t) ~= 'table' then return pairs(t) end
    local keys = {}
    for key in next, t do keys[#keys + 1] = key end
    table.sort(keys, key_before)
    return ordered_next, {target = t, keys = keys, position = 0}, nil
end
local function safe_ipairs(t)
    local origin = proxy_sources[t]
    if origin then record_site(proxy_iterations, 'ipairs(' .. origin .. ')', site_line()) end
    return ipairs(t)
end
local function safe_next(t, key)
    local origin = proxy_sources[t]
    if origin then record_site(proxy_iterations, 'next(' .. origin .. ')', site_line()) end
    return next(t, key)
end
local function provenance(value)
    if type(value) == 'table' then return proxy_sources[value] end
    if type(value) == 'string' then
        local sources = {}
        for id in value:gmatch('\030(%d+)\031') do
            if marker_sources[tonumber(id)] then sources[#sources + 1] = marker_sources[tonumber(id)] end
        end
        if #sources > 0 then return table.concat(sources, '; ') end
    end
end
local proxy
local function describe(value) return provenance(value) or tostring(value) end
local function contains_localization(value, seen)
    if type(value) ~= 'table' or proxy_sources[value] or seen[value] then return false end
    if rawget(value, 'en') ~= nil then return true end
    seen[value] = true
    for _, child in pairs(value) do
        if contains_localization(child, seen) then return true end
    end
    return false
end
local function check_call(name, value)
    if type(value) ~= 'table' or proxy_sources[value] then return end
    -- 略過載入器的兩層呼叫，從呼叫端所在的堆疊框架開始找。
    local line = site_line(4)
    -- 表格可被修改，只略過已成功回報的呼叫位置。
    local reported = unverified_calls[name]
    if reported and reported[line] then return end
    if contains_localization(value, {}) then
        record_site(unverified_calls, name, line)
    end
end
local modeled_members = {}
local proxy_mt = {
    __index = function(t, key) return proxy(proxy_sources[t] .. '.' .. describe(key)) end,
    __call = function(t, ...)
        local name = proxy_sources[t]
        local args = {}
        for i = 1, select('#', ...) do
            local value = select(i, ...)
            local kind = type(value)
            local origin = provenance(value)
            -- proxy 回呼無法得知呼叫端是否使用回傳值，保守回報可能的副作用。
            if kind == 'table' and not origin then check_call(name, value) end
            args[i] = origin or
                ((kind == 'string' or kind == 'number' or kind == 'boolean') and tostring(value) or kind)
        end
        return proxy(name .. '(' .. table.concat(args, ', ') .. ')')
    end,
    __tostring = function(t)
        marker_sources[#marker_sources + 1] = proxy_sources[t]
        return '\030' .. #marker_sources .. '\031'
    end,
    __concat = function(a, b)
        local left, right = provenance(a), provenance(b)
        return proxy(left and right and left ~= right and (left .. '; ' .. right) or left or right)
    end,
}
for _, op in ipairs({'__add', '__sub', '__mul', '__div', '__mod', '__pow', '__unm'}) do
    proxy_mt[op] = function(a, b) return proxy(describe(a) .. ' ' .. op .. ' ' .. describe(b)) end
end
local modeled_proxy_mt = copy(proxy_mt)
modeled_proxy_mt.__index = function(t, key)
    return modeled_members[proxy_sources[t]][key] or proxy_mt.__index(t, key)
end
proxy = function(origin)
    assert(#origin <= 1000000, 'proxy source exceeds limit')
    if not proxy_cache[origin] then
        local value = setmetatable({}, modeled_members[origin] and modeled_proxy_mt or proxy_mt)
        proxy_sources[value], proxy_cache[origin] = origin, value
    end
    return proxy_cache[origin]
end
local function is_color_byte(value)
    return type(value) == 'number' and value >= 0 and value <= 255 and value % 1 == 0
end

-- Game RGB values from scripts/foundation/utilities/color.lua (Darktide 1.14.1).
-- Model only the array form of these colors. Unsupported calls remain proxies.
local game_palette = {
    blue_violet = {138, 43, 226},
    citadel_dorn_yellow = {255, 242, 0},
    citadel_nurgling_green = {132, 156, 99},
    citadel_ogryn_camo = {157, 169, 75},
    dodger_blue = {30, 144, 255},
    item_rarity_5 = {208, 136, 48},
    light_salmon = {255, 160, 122},
    lime = {0, 255, 0},
    olive = {128, 128, 0},
    terminal_corner_selected = {250, 189, 73},
    terminal_text_warning_light = {255, 170, 30},
    ui_red_light = {255, 54, 36},
    yellow_green = {154, 205, 50},
}
local color_members = {}
for name, rgb in pairs(game_palette) do
    local origin = 'global.Color.' .. name
    color_members[name] = function(alpha, as_array)
        if as_array == true and (alpha == nil or is_color_byte(alpha)) then
            return {alpha or 255, rgb[1], rgb[2], rgb[3]}
        end
        return proxy(origin)(alpha, as_array)
    end
end
modeled_members['global.Color'] = color_members

local input_utils_origin = 'require(scripts/managers/input/input_utils)'
modeled_members[input_utils_origin] = {
    apply_color_to_input_text = function(text, color)
        if type(text) == 'string' and not provenance(text) and type(color) == 'table' and not provenance(color) then
            local r, g, b = rawget(color, 2), rawget(color, 3), rawget(color, 4)
            if is_color_byte(r) and is_color_byte(g) and is_color_byte(b) then
                return string.format('{#color(%d,%d,%d)}%s{#reset()}', r, g, b, text)
            end
        end
        return proxy(input_utils_origin .. '.apply_color_to_input_text')(text, color)
    end,
}
local function fallback(t, name)
    return setmetatable(t, {__index = function(_, key) return proxy(name .. '.' .. describe(key)) end})
end
local function propagate(fn, name)
    return function(...)
        local sources = {}
        for i = 1, select('#', ...) do
            local origin = provenance(select(i, ...))
            if origin then sources[#sources + 1] = origin end
        end
        if #sources > 0 then return proxy(name .. '(' .. table.concat(sources, '; ') .. ')') end
        return fn(...)
    end
end
local moods = {}
for name in string.gmatch(arg[1] or '', '[^,]+') do
    moods[name] = fallback({}, 'MoodSettings.mood_types.' .. name)
end
local function localize(key) return '<localize:' .. tostring(key) .. '>' end
local mods = {}
local function require_stub(name)
    if name == 'scripts/settings/camera/mood/mood_settings' then
        return fallback({mood_types = copy(moods)}, 'MoodSettings')
    end
    if name == 'scripts/managers/ui/ui_renderer' then
        -- Deterministic layout-only width: lets padding loops terminate without a
        -- renderer. This does not supply or validate any translated text.
        return fallback({text_size = function(_, text) return #text end}, 'UIRenderer')
    end
    if name == 'scripts/ui/hud/elements/combat_feed/hud_element_combat_feed_settings' then
        -- Game settings supply concrete ARGB components for the ammo pickup highlight.
        local colors = fallback({elite = {255, 238, 221, 136}}, 'HudElementCombatFeedSettings.colors_by_enemy_type')
        return fallback({colors_by_enemy_type = colors}, 'HudElementCombatFeedSettings')
    end
    return proxy('require(' .. describe(name) .. ')')
end
local safe_table = fallback(copy(table), 'table')
safe_table.clone = function(t) return proxy_sources[t] and t or copy(t) end
local function check_table_operation(name, target, source)
    local target_origin, source_origin = proxy_sources[target], proxy_sources[source]
    if target_origin then
        record_site(unverified_calls, name .. '(' .. target_origin .. ')', site_line())
    end
    if source_origin and source_origin ~= target_origin then
        record_site(unverified_calls, name .. '(' .. source_origin .. ')', site_line())
    end
end
safe_table.append = function(t, other)
    check_table_operation('table.append', t, other)
    local length = #t
    for i = 1, #other do t[length + i] = other[i] end
    return t
end
local function merge(a, b)
    check_table_operation('table.merge', a, b)
    for key, value in pairs(b) do a[key] = value end
    return a
end
safe_table.merge = merge
local function merge_recursive(dst, src)
    check_table_operation('table.merge_recursive', dst, src)
    for key, value in pairs(src) do
        if value == src then
            dst[key] = dst
        elseif type(value) == 'table' then
            local current = rawget(dst, key)
            if type(current) == 'table' then
                merge_recursive(current, value)
            elseif proxy_sources[value] then
                dst[key] = value
            else
                dst[key] = merge_recursive({}, value)
            end
        else
            dst[key] = value
        end
    end
    return dst
end
safe_table.merge_recursive = merge_recursive
safe_table.add_missing = function(dst, src)
    check_table_operation('table.add_missing', dst, src)
    for key, value in pairs(src) do
        if dst[key] == nil then dst[key] = value end
    end
    return dst
end
safe_table.concat = function(t, separator, first, last)
    if provenance(t) then return t end
    local sources = {}
    for i = first or 1, last or #t do
        local origin = provenance(t[i])
        if origin then sources[#sources + 1] = origin end
    end
    if provenance(separator) then sources[#sources + 1] = provenance(separator) end
    if #sources > 0 then return proxy('table.concat(' .. table.concat(sources, '; ') .. ')') end
    return table.concat(t, separator, first, last)
end
local safe_string = fallback({}, 'string')
for name, fn in pairs(string) do
    if name ~= 'dump' then safe_string[name] = propagate(fn, 'string.' .. name) end
end
local safe_math = fallback({}, 'math')
for name, fn in pairs(math) do
    safe_math[name] = type(fn) == 'function' and propagate(fn, 'math.' .. name) or fn
end
safe_string.rep = function(value, count)
    if provenance(value) or provenance(count) then return proxy('string.rep(' .. describe(value) .. ')') end
    assert(#value * count <= 1000000, 'string.rep 超出限制')
    return string.rep(value, count)
end
local env = {
    assert = assert, error = error, ipairs = safe_ipairs, pairs = safe_pairs, next = safe_next, pcall = pcall,
    tonumber = tonumber, tostring = tostring, type = type, select = select,
    unpack = unpack, math = safe_math, string = safe_string, table = safe_table,
    Localize = localize,
    Application = fallback({user_setting = function(key)
        if key == 'language_id' then return 'en' end
        return proxy('Application.user_setting(' .. describe(key) .. ')')
    end}, 'Application'),
    Mods = fallback({lua = fallback({io = fallback({open = function()
        record_site(unverified_calls, 'Mods.lua.io.open', site_line())
        return nil
    end}, 'Mods.lua.io')}, 'Mods.lua')}, 'Mods'),
    require = require_stub,
    get_mod = function(name)
        if not mods[name] then
            local origin = 'get_mod(' .. describe(name) .. ')'
            mods[name] = proxy(origin)
            mods[name].localize = function(_, key)
                check_call(origin .. '.localize', key)
                return localize(key)
            end
            mods[name].original_require = function(_, path)
                check_call(origin .. '.original_require', path)
                return require_stub(path)
            end
            mods[name].io_dofile = function(_, path)
                check_call(origin .. '.io_dofile', path)
                return proxy('io_dofile(' .. describe(path) .. ')')
            end
            mods[name].add_global_localize_strings = function(_, entries)
                if type(entries) == 'table' and not proxy_sources[entries] then
                    merge(global_entries, entries)
                else
                    record_site(unverified_calls, origin .. '.add_global_localize_strings', site_line())
                end
            end
        end
        return mods[name]
    end,
}
-- No fallback ever consults the host _G, package loaders, IO or native modules.
setmetatable(env, {__index = function(_, key) return proxy('global.' .. describe(key)) end})
setfenv(chunk, env)

local lines, total, nodes = {}, 0, 0
local function hex(s)
    return (string.gsub(tostring(s), '.', function(c) return string.format('%02x', string.byte(c)) end))
end
local function emit(path, key, value, kind_override)
    local origin = provenance(value)
    local kind = kind_override or (origin and 'proxy' or type(value))
    local text = origin or (kind == 'table' and '' or value)
    local line = hex(path) .. '\t' .. hex(key) .. '\t' .. kind .. '\t' .. hex(text)
    total = total + #line
    assert(total <= 16000000, '攤平結果超出限制')
    lines[#lines + 1] = line
end
local function component(key)
    if provenance(key) then return '[proxy:' .. provenance(key) .. ']' end
    if type(key) == 'number' then return '[' .. key .. ']' end
    assert(type(key) == 'string', '不支援的表格 key 型別')
    return '[' .. string.format('%q', key) .. ']'
end
local function is_nested_entry(t)
    if rawget(t, 'en') ~= nil or rawget(t, 'zh-tw') ~= nil then return true end
    for _, value in pairs(t) do
        if type(value) == 'table' and not provenance(value) then return true end
    end
    return false
end
local function flatten(t, path, positional_only, ancestors, depth, returned_tables)
    if proxy_sources[t] or (positional_only and returned_tables[t]) then return end
    nodes = nodes + 1
    assert(nodes <= 100000, '表格數量超出限制')
    assert(depth < 40 and not ancestors[t], '循環表格或巢狀深度超出限制：' .. path)
    ancestors[t] = true
    if not positional_only then returned_tables[t] = true end
    -- 巢狀詞條可使用 en 作為名稱；已具名繁中的詞條則把 en 表格視為型別不符。
    local en = rawget(t, 'en')
    local english_table = not positional_only and depth > 0 and type(en) == 'table' and not provenance(en)
        and (rawget(t, 'zh-tw') ~= nil or not is_nested_entry(en))
    local leaf = english_table
    for k, v in pairs(t) do
        local origin = provenance(k)
        if origin then emit(path .. component(k), '', origin, 'proxy_key') end
        if k == 'zh-tw' or type(v) ~= 'table' or provenance(v) then leaf = true end
    end
    -- 非回傳的 local 輔助表可用 zh-tw 存放具體子表（例如引號對），改為向下展開保護，不視為譯文欄位。
    local tw = rawget(t, 'zh-tw')
    local nested_tw = positional_only and type(tw) == 'table' and not provenance(tw)
    if (not positional_only and (leaf or next(t) == nil))
        or (positional_only and (rawget(t, 'zh-tw') ~= nil or
            type(t[1]) == 'string')) then
        emit(path, '', '')
        for k, v in pairs(t) do
            -- 語系欄位的型別交由 Python 分類，以便彙整同檔案的診斷。
            if (k == 'zh-tw' and not nested_tw) or (k == 'en' and english_table) then
                emit(path, component(k), v)
            elseif type(v) ~= 'table' or provenance(v) then
                assert(type(v) == 'string' or type(v) == 'number' or type(v) == 'boolean' or provenance(v),
                       '不支援的欄位型別：' .. path .. component(k))
                emit(path, component(k), v)
            end
        end
    end
    for k, v in pairs(t) do
        if (k ~= 'zh-tw' or nested_tw) and not (k == 'en' and english_table) and type(v) == 'table' and not proxy_sources[v] then
            flatten(v, path .. component(k), positional_only, ancestors, depth + 1, returned_tables)
        end
    end
    ancestors[t] = nil
end

local ticks, locals = 0, {}
local runtime_main = debug.getinfo(1, 'f').func
debug.sethook(function()
    local current = debug.getinfo(2, 'f').func
    -- 原生迭代只多了一層固定分派。主程式也須在達到上限後清掉 hook 並輸出診斷。
    if current == safe_next or current == safe_pairs or current == safe_ipairs or current == runtime_main
        or current == ordered_next or current == key_before then
        return
    end
    ticks = ticks + 1
    if ticks > 1000000 then error('Lua 執行指令超出限制', 0) end
    -- 指令事件也觀察 locals，避免單行宣告緊接 return 時沒有下一個行事件。
    if current == chunk then
        local i = 1
        while true do
            local name, value = debug.getlocal(2, i)
            if not name then break end
            if type(value) == 'table' and not proxy_sources[value] and string.sub(name, 1, 1) ~= '(' then
                locals[name] = value
            end
            i = i + 1
        end
    end
end, '', 1)
local ok, result = pcall(chunk)
debug.sethook()
local function flatten_result(result)
    if result == nil and next(global_entries) then result = {} end
    assert(type(result) == 'table' and not proxy_sources[result], 'localization 必須回傳 table')
    local returned_tables = {}
    flatten(result, 'return', false, {}, 0, returned_tables)
    if next(global_entries) then flatten(global_entries, 'return[global]', false, {}, 0, returned_tables) end
    for name, value in pairs(locals) do
        flatten(value, 'local' .. component(name), true, {}, 0, returned_tables)
        -- 名稱明示繁中的標籤映射也需保護，否則英文 fallback 會掩蓋缺譯。
        if string.find(name, 'zh_tw') then
            for key, label in pairs(value) do
                if type(key) == 'string' and type(label) == 'string' then
                    local path = 'mapping' .. component(name) .. component(key)
                    emit(path, '["en"]', key)
                    emit(path, '["zh-tw"]', label)
                end
            end
        end
    end
end
local function emit_sites(kind, sites)
    for name, locations in pairs(sites) do
        for line in pairs(locations) do emit('', line, name, kind) end
    end
end
emit_sites('unverified_call', unverified_calls)
emit_sites('proxy_iteration', proxy_iterations)
if ok then ok, result = pcall(flatten_result, result) end
io.stdout:write(table.concat(lines, '\n'))
if not ok then error(result, 0) end

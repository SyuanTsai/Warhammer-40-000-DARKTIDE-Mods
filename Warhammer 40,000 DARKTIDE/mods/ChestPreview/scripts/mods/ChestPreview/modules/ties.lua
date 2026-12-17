-- The server's order of tied pickup spawners, computed (tools/tie_start.py, DESIGN.md Open items 2026-12-15). The
-- server walks its spawner map with pairs() into an array and sorts it by percentage with table.sort
-- (pickup_system.lua:275-283); the sort is not stable, so spawners at one percentage keep what the walk and the
-- sort's swaps leave. A unit key is light userdata holding a handle, 0x80001 + 4 * slot; LuaJIT puts it at
-- hashrot(handle, handle + HASH_BIAS) under the table's mask (lj_tab.c). The walk is simulated node by node; the
-- sort is this LuaJIT's own table.sort, the same function the server runs. Pure: plain tables in.
local bit = bit
local band, bxor, rol, tobit = bit.band, bit.bxor, bit.rol, bit.tobit
local BIAS = -0x04c11db7
local ties = {}

local function hash(handle)
    local lo, hi = tobit(handle), tobit(handle + BIAS)
    lo = bxor(lo, hi)
    hi = rol(hi, 14)
    lo = tobit(lo - hi)
    hi = rol(hi, 5)
    hi = bxor(hi, lo)
    return tobit(hi - rol(lo, 13))
end

-- lj_tab_newkey: the key's main node, else the highest free node, a squatter outside its own main node moved there;
-- a full table is rebuilt at the next power of two, its keys put back in node order.
local insert

local function rehash(t, key)
    local old = {}
    for i = 1, t.size do if t.nodes[i] then old[#old + 1] = t.nodes[i] end end
    local size = 2
    while size < #old + 1 do size = size * 2 end
    t.size, t.nodes, t.nxt, t.free = size, {}, {}, size
    for i = 1, #old do insert(t, old[i]) end
    insert(t, key)
end

-- Nodes are 1-based here (node n of LuaJIT is index n + 1); nxt holds those indexes.
insert = function(t, key)
    local size = t.size
    if size == 0 then return rehash(t, key) end
    local nodes, nxt = t.nodes, t.nxt
    local n = band(t.hash[key], size - 1) + 1
    if not nodes[n] then
        nodes[n] = key
        return
    end
    local free = t.free
    repeat
        if free == 0 then return rehash(t, key) end
        free = free - 1
    until not nodes[free + 1]
    t.free = free
    free = free + 1
    local collide = band(t.hash[nodes[n]], size - 1) + 1
    if collide ~= n then
        local p = collide
        while nxt[p] ~= n do p = nxt[p] end
        nxt[p] = free
        nodes[free], nxt[free] = nodes[n], nxt[n]
        nodes[n], nxt[n] = key, nil
    else
        nxt[free], nxt[n] = nxt[n], free
        nodes[free] = key
    end
end

-- The order pairs() gives an empty table that got these handles in this order.
function ties.walk(handles)
    local t = { size = 0, nodes = {}, nxt = {}, free = 0, hash = {} }
    for i = 1, #handles do t.hash[handles[i]] = hash(handles[i]) end
    for i = 1, #handles do insert(t, handles[i]) end
    local out = {}
    for i = 1, t.size do if t.nodes[i] then out[#out + 1] = t.nodes[i] end end
    return out
end

-- A spawner's slot: start + its level index; one outside the main level's own units (runs: level.unit_counts) was
-- spawned with its nested level, before the main level, at its index less the main level's count less 1 plus the
-- slots the nested levels' borders took before its run (tools/tie_start.server_order).
local function slot(li, start, runs)
    local main = runs and runs[2] and runs[2][1] - 1
    if not main or li <= main then return start + li end
    local offset = runs[2][2]
    for i = 2, #runs do if runs[i][1] <= li then offset = runs[i][2] end end
    return li - main - 1 + offset - runs[2][2]
end

-- spawners: { li, pct } of the level, extensions added in level order. The server's sorted list of them.
function ties.server_order(spawners, start, runs)
    local by_li, lis, handles, back = {}, {}, {}, {}
    for _, s in ipairs(spawners) do by_li[s.li] = s lis[#lis + 1] = s.li end
    table.sort(lis)
    for i, li in ipairs(lis) do
        local h = 0x80001 + 4 * slot(li, start, runs)
        handles[i], back[h] = h, by_li[li]
    end
    local array = ties.walk(handles)
    for i = 1, #array do array[i] = back[array[i]] end
    table.sort(array, function(a, b) return a.pct < b.pct end)
    return array
end

-- L.ties for the capture's spawners under a start: every percentage two or more spawners share, its members in the
-- server's order, each of their distribution types flagged likely (c = 1): the order is computed, not learned.
function ties.compute(cap, start, runs)
    local count = {}
    for _, s in ipairs(cap.sp) do count[s.pk] = (count[s.pk] or 0) + 1 end
    local out = {}
    for _, s in ipairs(ties.server_order(cap.sp, start, runs)) do
        if count[s.pk] > 1 then
            local group = out[s.pk] or { c = {} }
            group[#group + 1] = s.li
            for _, comp in ipairs(s.comps or {}) do group.c[comp.dt] = 1 end
            out[s.pk] = group
        end
    end
    return out
end

return ties

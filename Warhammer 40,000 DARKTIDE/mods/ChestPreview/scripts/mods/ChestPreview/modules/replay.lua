-- Replay of the server's pickup placement at mission start (PickupSystem._populate_pickups, pickup_system.lua:270-340,
-- 589-913), searched over the string-key pairs() orders a client cannot see and checked against the floor pickups.
-- Pure: plain tables in, the game's own RNG pieces through ctx.
-- Game files this module, tracker.lua and the tools copy rather than call, named by require path so that
-- tools/game-update-impact.py lists Chest Preview when a patch changes one (TESTING.md, After a game patch):
-- scripts/extension_systems/pickups/pickup_system, scripts/settings/pickup/pickup_settings,
-- scripts/settings/pickup/pickup_pools, scripts/foundation/utilities/math, scripts/foundation/utilities/table,
-- scripts/utilities/pocketable.
local SIM_CAP, GAP_MAX, BEAM_MAX = 20000, 40, 2000
local SELECTED = {
    syringe_generic_pocketable = { "syringe_ability_boost_pocketable", "syringe_power_boost_pocketable", "syringe_speed_boost_pocketable" },
}

local function copy(t)
    local c = {}
    for i = 1, #t do c[i] = t[i] end
    return c
end

local function sorted_keys(t)
    local k = {}
    for key in pairs(t) do k[#k + 1] = key end
    table.sort(k)
    return k
end

local function add(t, k)
    t[k] = (t[k] or 0) + 1
end

local function sub(t, k)
    t[k] = t[k] or {}
    return t[k]
end

local function dist(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- _check_spawn (pickup_system.lua:895-913), recording the placement: the first entry of list that accepts a remaining
-- item takes it, and leaves list.
local function take(list, to_spawn, out)
    for m = 1, #list do
        local e = list[m]
        for i = 1, #to_spawn do
            if e.all or e.set[to_spawn[i]] then
                out[#out + 1] = { s = e.s, comp = e.index, name = table.remove(to_spawn, i), chest = e.chest }
                return table.remove(list, m)
            end
        end
    end
end

-- _spawn_linear_pickup_category (pickup_system.lua:717-860) with an explicit name order. The server's percentages
-- differ from a client's by a few bits, so whether the spawners at the last percentage fall inside the last section
-- is forced by edge; natural is what this machine's arithmetic says (nil when no such spawner is evaluated).
local function run_category(ctx, order, amounts, usable, seed, out, edge)
    local to_spawn = {}
    for _, name in ipairs(order) do
        for _ = 1, amounts[name] do
            local selected = name
            if ctx.selector[name] then selected, seed = ctx.selector[name](seed) end
            to_spawn[#to_spawn + 1] = selected
        end
    end
    seed = ctx.shuffle(to_spawn, seed)
    local n = #to_spawn
    local size, start, debt, edge_pct, natural, first, last = 1 / n, 0, 0, -math.huge, nil, nil, nil
    for j = 1, #usable do edge_pct = math.max(edge_pct, usable[j].s.pct) end
    if #usable >= 2 then
        first, last = usable[1].s, usable[#usable].s
        size = (1 - first.pct - (1 - last.pct)) / n
        start, edge_pct = first.pct, last.pct
    end
    for i = 1, n do
        local section, used, stop = {}, {}, start + size
        for j = 1, #usable do
            local p = usable[j].s.pct
            local inside = start <= p and p < stop or n == i and p == 1
            if n == i and p == edge_pct then natural, inside = inside, edge end
            section[#section + 1] = inside and usable[j] or nil
        end
        start = stop
        if #section > 0 and debt >= 0 then
            local k, spawned, prev = math.min(1 + math.ceil(debt / (n - i + 1)), #section), 0, nil
            seed = ctx.shuffle(section, seed)
            for _ = 1, k do
                if prev then
                    local pp = prev.s.pct
                    table.sort(section, function(a, b) return math.abs(pp - a.s.pct) < math.abs(pp - b.s.pct) end)
                end
                local e = take(section, to_spawn, out)
                if e then prev, spawned, used[#used + 1] = e, spawned + 1, e end
            end
            debt = debt - (spawned - 1)
        else
            debt = debt + 1
        end
        for j = 1, #used do
            for m = 1, #usable do
                if usable[m] == used[j] then table.remove(usable, m) break end
            end
        end
    end
    if debt > 0 and #usable > 0 then
        seed = ctx.shuffle(usable, seed)
        for _ = 1, #to_spawn do take(usable, to_spawn, out) end
    end
    return seed, natural, first, last, n
end

-- Floor check per tie class (one percentage within the type): every observed item the category can produce must be
-- one it placed there. obs: pk -> { name = count } at the type's floor spawners.
local function check(pl, obs)
    local pred, matched = {}, 0
    for i = 1, #pl do add(sub(pred, pl[i].s.pk), pl[i].name) end
    for pk, counts in pairs(obs) do
        for name, k in pairs(counts) do
            if k > (pred[pk] and pred[pk][name] or 0) then return false end
            matched = matched + k
        end
    end
    return true, matched
end

local M = {}

-- cap: I1, L: I2 level tables, orders: { [key set] = { ["a<b"] = true } } with the same of each earlier build's walk
-- in its array part. Returns I3; capped = true past SIM_CAP.
function M.run(cap, L, orders, ctx)
    local sims, capped, use_known, known_applied, memo, active, walk = 0, false, true, 0, {}, orders, 0
    local spawners, rank, at, count_at, ties_used, obs_at, obs = copy(cap.sp), {}, {}, {}, {}, {}, {}
    -- A learned tie order sorts a percentage only when the spawners there are exactly its members.
    for _, s in ipairs(spawners) do
        sub(at, s.pk)[s.li] = s
        add(count_at, s.pk)
    end
    for pk, group in pairs(L.ties) do
        local complete = count_at[pk] == #group
        for i = 1, #group do complete = complete and at[pk][group[i]] ~= nil end
        for i = 1, complete and #group or 0 do rank[at[pk][group[i]]] = i end
        ties_used[pk] = complete or nil
    end
    table.sort(spawners, function(a, b)
        if a.pct == b.pct and rank[a] and rank[b] then return rank[a] < rank[b] end
        return a.pct < b.pct
    end)
    -- Floor items: the nearest spawner within 3 m, and every spawner within 0.05 m of it (spawn nodes vary).
    for _, o in ipairs(cap.floor) do
        local best, best_d = nil, math.huge
        for _, s in ipairs(spawners) do
            local d = dist(s, o)
            if d < best_d then best, best_d = s, d end
        end
        for _, s in ipairs(best and best_d < 3 and spawners or {}) do
            if dist(s, best) < 0.05 then
                local list = sub(obs_at, s)
                list[#list + 1] = o
                add(sub(obs, s.li), o.name)
            end
        end
        ctx.budget()
    end
    -- The pool without zero amounts or the rubberband pool; key sets keep every key, since the order pairs() walks
    -- a table in goes with its whole key set.
    local pool, ks_cat, ks_names = {}, {}, {}
    local ks_types = "types||" .. table.concat(sorted_keys(cap.pool), ",")
    for dtype, cats in pairs(cap.pool) do
        ks_cat[dtype], ks_names[dtype] = "categories|" .. dtype .. "|" .. table.concat(sorted_keys(cats), ","), {}
        for cat, names in pairs(cats) do
            ks_names[dtype][cat] = "names|" .. dtype .. "/" .. cat .. "|" .. table.concat(sorted_keys(names), ",")
            for name, n in pairs(names) do
                if dtype ~= "rubberband_pool" and n > 0 then sub(sub(pool, dtype), cat)[name] = n end
            end
        end
    end
    -- A learned pair "other<key" refuses key while other is still to come (tools/live_replay.lua:52-66).
    local function refused(ks, key, list, from, used)
        local known = use_known and active[ks]
        for j = from, known and #list or 0 do
            local other = list[j]
            if other ~= key and not (used and used[other]) and known[other .. "<" .. key] then
                known_applied = known_applied + 1
                return true
            end
        end
    end
    -- Guaranteed pass on the sorted spawners, through the game's own function on a stub (pickup_system.lua:589-631).
    local stub, gplace = { _seed = cap.seed, _guaranteed_spawned_pickups = {} }, {}
    for _, s in ipairs(spawners) do
        for index, c in ipairs(s.comps) do
            if c.dt == "guaranteed" and not c.all and #c.list > 0 then
                local name = ctx.guaranteed(stub, c.list)
                gplace[#gplace + 1] = s.chest and { s = s, comp = index, name = name, chest = true } or nil
            end
        end
    end
    local types, T = sorted_keys(pool), {}
    for _, dtype in ipairs(types) do
        local t = { cats = sorted_keys(pool[dtype]), usable = {}, count = 0, perms = {}, obs = {} }
        for _, s in ipairs(spawners) do
            for index, c in ipairs(s.comps) do
                if c.dt == dtype then
                    t.usable[#t.usable + 1] = { s = s, index = index, chest = s.chest, all = c.all, set = c.set }
                end
            end
        end
        for _, cat in ipairs(t.cats) do
            local names, seen, o = {}, {}, {}
            for name, n in pairs(pool[dtype][cat]) do
                t.count = t.count + n
                for _, selected in ipairs(SELECTED[name] or { name }) do names[selected] = true end
            end
            -- Observed items the category explains, once per item and class, at floor spawners of the type.
            for _, u in ipairs(t.usable) do
                for _, item in ipairs(not u.s.chest and obs_at[u.s] or {}) do
                    if names[item.name] and not sub(seen, u.s.pk)[item] then
                        seen[u.s.pk][item] = true
                        add(sub(o, u.s.pk), item.name)
                    end
                end
            end
            local list = sorted_keys(pool[dtype][cat])
            t.perms[cat], t.obs[cat] = {}, o
            for i, pm in ipairs(ctx.perms(#list)) do
                local order = {}
                for j = 1, #list do order[j] = list[pm[j]] end
                t.perms[cat][i] = order
            end
        end
        T[dtype] = t
    end
    -- Every result of one type from one seed: a pure function, so memoised for this replay.
    local function search_type(dtype, seed_in)
        local mk = dtype .. "|" .. seed_in .. "|" .. (use_known and walk or -1)
        if memo[mk] then return memo[mk] end
        local t, results, used, chests = T[dtype], {}, {}, 0
        local usable, ratio = copy(t.usable), cap.ratios[dtype] or 0
        for _, u in ipairs(usable) do chests = chests + (u.chest and 1 or 0) end
        -- Chest-favouring trim (pickup_system.lua:653-687).
        if t.count / #usable < ratio and chests > 0 then
            local initial, options = #usable, {}
            local remove = math.min(initial - math.floor(t.count / ratio), initial - t.count)
            for i = 1, initial do options[#options + 1] = not usable[i].chest and i or nil end
            seed_in = ctx.shuffle(options, seed_in)
            for i = remove + 1, initial do options[i] = nil end
            table.sort(options)
            for i = #options, 1, -1 do table.remove(usable, options[i]) end
        end
        local function rec(seed, u0, node, matched, depth)
            if depth == #t.cats then
                local free = 0
                for _, e in ipairs(u0) do free = free + (e.chest and 1 or 0) end
                results[#results + 1] = { seed = seed, node = node, free = free, matched = matched, dtype = dtype }
                return
            end
            for _, cat in ipairs(t.cats) do
                if not used[cat] and not refused(ks_cat[dtype], cat, t.cats, 1, used) then
                    for _, order in ipairs(t.perms[cat]) do
                        local allowed = true
                        for i = 1, #order do allowed = allowed and not refused(ks_names[dtype][cat], order[i], order, i + 1) end
                        for e = 1, allowed and 2 or 0 do
                            sims = sims + 1
                            capped = sims > SIM_CAP
                            if capped then return end
                            local u, pl = copy(u0), {}
                            local s, natural, first, last, n = run_category(ctx, order, pool[dtype][cat], u, seed, pl, e == 1)
                            local ok, m = check(pl, t.obs[cat])
                            ctx.budget()
                            if ok then
                                used[cat] = true
                                rec(s, u, { prev = node, pl = pl, edge = e == 1, natural = natural, first = first, last = last, n = n, cat = cat, order = order, dtype = dtype }, matched + m, depth + 1)
                                used[cat] = nil
                            end
                            if capped then return end
                        end
                    end
                end
            end
        end
        rec(seed_in, usable, nil, 0, 0)
        memo[mk] = results
        return results
    end
    local beam
    local function run_beam(allow_gap)
        beam = { { seed = stub._seed, free = 0, gap = 0, used = {}, segs = {}, matched = 0 } }
        for _ = 1, #types do
            local nb = {}
            for _, st in ipairs(beam) do
                for _, dtype in ipairs(types) do
                    local start = st.seed
                    for gap = 0, (not st.used[dtype] and not refused(ks_types, dtype, types, 1, st.used)) and (allow_gap and st.gap == 0 and GAP_MAX or 0) or -1 do
                        start = gap > 0 and ctx.next_random(start) or start
                        local results = search_type(dtype, start)
                        if capped then return end
                        for _, r in ipairs(results) do
                            local used, segs = { [dtype] = true }, copy(st.segs)
                            for k in pairs(st.used) do used[k] = true end
                            segs[#segs + 1] = r
                            nb[#nb + 1] = { seed = r.seed, free = st.free + r.free, gap = st.gap + gap, used = used, segs = segs, matched = st.matched + r.matched }
                        end
                    end
                end
            end
            beam = nb
            if #beam == 0 then return end
            if #beam > BEAM_MAX then
                table.sort(beam, function(a, b) return a.matched > b.matched end)
                for i = #beam, BEAM_MAX + 1, -1 do beam[i] = nil end
            end
        end
    end
    -- Pass 1 with the learned orders; pass 2 without them only if they refused something; pass 3 lets one type start
    -- up to GAP_MAX draws late (draws the server spends that no client can see).
    run_beam(false)
    local walk_found = #beam > 0 and 0 or nil ---@type integer|string|nil
    local tested = #beam > 0 and known_applied > 0
    if #beam == 0 and known_applied > 0 and not capped then
        -- Not this server's walk: each earlier build's orders in turn (a build can bring a walk back, as the update
        -- of 2026-12-15 did), then every order (tools/live_replay.lua).
        for i = 1, #orders do
            active, walk = orders[i], i
            run_beam(false)
            if #beam > 0 then walk_found, tested = i, true end
            if #beam > 0 or capped then break end
        end
        if #beam == 0 and not capped then
            use_known = false
            run_beam(false)
            walk_found = #beam > 0 and "free" or nil
        end
    end
    if #beam == 0 and not capped then run_beam(true) end
    -- walk: which set of learned orders the candidates came under (0 the first, i the array's i-th, "free" none);
    -- tested: that set refused something on the way, so the landing speaks for it (learn.lua).
    local result = { sims = sims, ties_used = ties_used, obs = obs, cands = {}, capped = capped or nil, walk = walk_found, tested = tested or nil }
    if capped then ctx.log("simulation cap") return result end
    -- One candidate per seed, free spots and placements: the one with the fewest edges against the arithmetic.
    local function keep()
        table.sort(beam, function(a, b) return a.matched > b.matched end)
        local kept, index_of = {}, {}
        for _, b in ipairs(beam) do
            if b.matched == beam[1].matched then
                local parts = {}
                b.place, b.cats, b.unnatural = copy(gplace), {}, 0
                for _, r in ipairs(b.segs) do
                    local chain, node = {}, r.node
                    while node do chain[#chain + 1], node = node, node.prev end
                    for i = #chain, 1, -1 do
                        node = chain[i]
                        b.cats[#b.cats + 1] = node
                        b.unnatural = b.unnatural + ((node.natural ~= nil and node.natural ~= node.edge) and 1 or 0)
                        for _, p in ipairs(node.pl) do b.place[#b.place + 1] = p end
                    end
                end
                for i, p in ipairs(b.place) do parts[i] = p.s.li .. ":" .. p.comp .. ":" .. p.name end
                table.sort(parts)
                local key = b.seed .. "|" .. b.free .. "|" .. table.concat(parts, ",")
                local index = index_of[key]
                if not index then
                    kept[#kept + 1] = b
                    index_of[key] = #kept
                elseif b.unnatural < kept[index].unnatural then
                    kept[index] = b
                end
            end
        end
        return kept
    end
    local kept = keep()
    -- After a free search: the key-order pairs every kept candidate walked, per key set, as learn_orders.py takes them
    -- from a mission's true candidates (learn.lua keeps them across landings).
    if walk_found == "free" then
        local shown
        for _, b in ipairs(kept) do
            local mine, types, cats = {}, {}, {}
            for _, r in ipairs(b.segs) do types[#types + 1] = r.dtype end
            for _, node in ipairs(b.cats) do
                local dt = node.dtype
                cats[dt] = cats[dt] or {}
                cats[dt][#cats[dt] + 1] = node.cat
                local names = {}
                for i = 1, #node.order do names[i] = node.order[i] end
                mine[ks_names[dt][node.cat]] = names
            end
            mine[ks_types] = types
            for dt, list in pairs(cats) do mine[ks_cat[dt]] = list end
            local pairs_of = {}
            for ks, list in pairs(mine) do
                local set = {}
                for i = 1, #list do for j = i + 1, #list do set[list[i] .. "<" .. list[j]] = true end end
                pairs_of[ks] = set
            end
            if not shown then
                shown = pairs_of
            else
                for ks, set in pairs(shown) do
                    for pair in pairs(set) do if not (pairs_of[ks] and pairs_of[ks][pair]) then set[pair] = nil end end
                end
            end
        end
        result.shown = {}
        for ks, set in pairs(shown or {}) do
            local list = {}
            for pair in pairs(set) do list[#list + 1] = pair end
            table.sort(list)
            result.shown[ks] = #list > 0 and list or nil
        end
    end
    for i, b in ipairs(kept) do
        local c = { seed = b.seed, free = b.free, gap = b.gap, unnatural = b.unnatural, res = {}, edges = {}, placed = {}, placed_at = {}, in_chests = {} }
        for _, node in ipairs(b.cats) do
            if node.natural ~= nil and node.first then
                c.edges[#c.edges + 1] = { key = node.first.pk .. ":" .. node.last.pk .. ":" .. node.n, include = node.edge, natural = node.natural,
                    a = node.first.pct, b = node.last.pct, n = node.n, same = node.first.pk == node.last.pk }
            end
        end
        for _, p in ipairs(b.place) do
            local ck = p.s.pk .. "|" .. p.s.comps[p.comp].dt
            add(sub(c.placed, ck), p.name)
            if p.chest then
                sub(c.res, p.s.li)[p.comp] = p.name
                add(c.in_chests, ck)
            else
                add(sub(sub(c.placed_at, ck), p.s.li), p.name)
            end
        end
        result.cands[i] = c
    end
    -- What the floor alone allows: every order of the tables that fits it, the learned orders set aside, as each
    -- candidate's reserved chest slots (result.free; nil when the candidates came from such a search already, when no
    -- learned pair refused anything, or when the search hit the cap). A chest that one of these fills otherwise
    -- than every candidate does rests on the learned orders alone, which about one server in a hundred does not
    -- walk (tracker.lua, unsettle).
    if walk_found ~= "free" and known_applied > 0 and kept[1] then
        local gapped = kept[1].gap > 0
        use_known, sims = false, 0
        run_beam(false)
        if #beam == 0 and not capped and gapped then run_beam(true) end
        if not capped and #beam > 0 then
            result.free = {}
            for i, b in ipairs(keep()) do
                local res = {}
                for _, p in ipairs(b.place) do
                    if p.chest then sub(res, p.s.li)[p.comp] = p.name end
                end
                result.free[i] = res
            end
        end
        capped = false
    end
    return result
end

return M

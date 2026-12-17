-- Follows the server's chest stream through the openings: paths, tie classes, rolls and readings (a port of
-- tools/track2.py as tools/mod_profile.py runs it). Pure: plain tables and the injected ctx only.
-- A team is the 7 server sums { n, ammo, grenades, health, permanent, pocket, pocket_small }.
local tracker = {}

local WIDTH = 50
local log, exp, sqrt, abs, min, max = math.log, math.exp, math.sqrt, math.abs, math.min, math.max
local LOG_MAYBE, LOG_AGAINST, EDGE_FLOOR = log(0.5), log(0.02), 0.02
-- A spawner's server float is the client's or one 32-bit step off (tools/edge_model.py: OFF, STEPS).
local OFF = 0.15
local STEPS = { { 0, 1 - OFF }, { -1, OFF / 2 }, { 1, OFF / 2 } }
local CATS, REM = { "ammo", "grenade", "health", "wounds", "stimms" }, { "ra", "rg", "rh", "rw", "rs" }
local CATEGORY = { small_clip = 1, large_clip = 1, ammo_cache_pocketable = 1, small_grenade = 2, medical_crate_pocketable = 3,
    syringe_corruption_pocketable = 4, syringe_ability_boost_pocketable = 5, syringe_power_boost_pocketable = 5,
    syringe_speed_boost_pocketable = 5, ["-"] = 0 }
-- Per category: the item of a one-item category, and the field holding where the last one came (special blocks).
local ONLY = { [2] = "small_grenade", [3] = "medical_crate_pocketable", [4] = "syringe_corruption_pocketable" }
local LAST = { "sc", "sg", "sh", "sw", "ss" }
local AMMO = { small_clip = "small", large_clip = "large", ammo_cache_pocketable = "cache" }
local SPECIAL = { sg = "small_grenade", sh = "medical_crate_pocketable", sw = "syringe_corruption_pocketable",
    ss = "syringe_stimm_pocketable", sc = "ammo_cache_pocketable" }
local FIELDS = { "seed", "free", "ra", "rg", "rh", "rw", "rs", "small", "large", "cache", "sg", "sh", "sw", "ss", "sc", "cand", "score" }
local ALL_TAILS, EMPTY, PERMS = {}, {}, {}
for tail = 0, 40 do ALL_TAILS[tail + 1] = tail end

-- The server's math.lerp (foundation/utilities/math.lua:72-74), term for term.
local function lerp(a, b, p)
    return a * (1 - p) + b * p
end

local function clone(s, into)
    local c = into or {}
    for i = 1, #FIELDS do c[FIELDS[i]] = s[FIELDS[i]] end
    return c
end

local function count(t)
    local n = 0
    for _, c in pairs(t) do n = n + c end
    return n
end

local function expand(t)
    local out = {}
    for name, n in pairs(t) do for _ = 1, n do out[#out + 1] = name end end
    table.sort(out)
    return out
end

local function has(list, x)
    for _, v in ipairs(list) do if v == x then return true end end
    return false
end

-- Every ordering of 1..n, in itertools.permutations order.
local function perms(n)
    if PERMS[n] then return PERMS[n] end
    local out, cur, used = {}, {}, {}
    local function walk(d)
        if d > n then out[#out + 1] = { unpack(cur, 1, n) } return end
        for i = 1, n do
            if not used[i] then
                used[i], cur[d] = true, i
                walk(d + 1)
                used[i] = false
            end
        end
    end
    walk(1)
    PERMS[n] = out
    return out
end

local function ammo_weights(s, ammo, pct, pw, block)
    local cache = (not s.sc or pct >= s.sc + block) and sqrt(s.cache) * ammo * pw or 0
    return sqrt(s.small) / (ammo + 0.01), sqrt(s.large), cache
end

-- PickupSystem.get_rubberband_pickup (pickup_system.lua:371-585) on path s, which it advances. forced: the observed
-- outcome. Returns name ("-" for nothing, nil when the path cannot give it), margin (nil without a draw), agrees.
local function roll(T, s, dtype, pct, team, forced)
    local rb = T.ctx.rb
    local status, plain = rb.status_weight[dtype], forced == nil or forced == "-"
    if not status then return "-", nil, plain end
    local lo, hi, n, ammo, dw, start = status[1], status[2], team[1], team[2], rb.distribution_type_weight, T.start
    local long, short, sh, sw = rb.special_block_distance, rb.special_block_distance_short, s.sh, s.sw
    local pw = lerp(rb.pocketable_weight.min, rb.pocketable_weight.max, team[6] / 4)
    local psw = lerp(rb.pocketable_small_weight.min, rb.pocketable_small_weight.max, team[7] / 4)
    local g_ok = s.rg > 0 and (not s.sg or pct >= s.sg + short)
    local h_ok = s.rh > 0 and not (sh and pct < sh + long or sw and pct < sw + short)
    local w_ok = s.rw > 0 and not (sw and pct < sw + long or sh and pct < sh + short)
    local s_ok = s.rs > 0 and (not s.ss or pct >= s.ss + short)
    local size = max(s.ra, 0) + (g_ok and s.rg or 0) + (h_ok and s.rh or 0) + (w_ok and s.rw or 0) + (s_ok and s.rs or 0)
    if size <= 0 then return "-", nil, plain end
    local b1 = s.ra > 0 and s.ra / start.ammo * (dw.ammo[dtype] or 1) * lerp(lo, hi, ammo / n) or 0
    local b2 = b1 + (g_ok and s.rg / start.grenade * (dw.grenade[dtype] or 1) * lerp(lo, hi, team[3] / n) or 0)
    local b3 = b2 + (h_ok and s.rh / start.health * (dw.health[dtype] or 1) * lerp(lo, hi, team[4] / n) * pw or 0)
    local b4 = b3 + (w_ok and s.rw / start.wounds * (dw.wounds[dtype] or 1) * lerp(lo, hi, team[5] / n) * psw or 0)
    local b5 = b4 + (s_ok and s.rs / start.stimms * (dw.stimms[dtype] or 1) * lerp(lo, hi, 0.5) * psw or 0)
    local scale = max(s.free / size / rb.base_spawn_rate, 1)
    local seed, rnd = T.ctx.next_random(s.seed)
    s.free, s.seed = s.free - 1, seed
    local x = rnd * scale
    local natural = x <= b1 and 1 or x <= b2 and 2 or x <= b3 and 3 or x <= b4 and 4 or x <= b5 and 5 or 0
    local margin = min(abs(x - b1), abs(x - b2), abs(x - b3), abs(x - b4), abs(x - b5))
    local cat = forced and CATEGORY[forced] or natural
    local agrees = forced == nil or cat == natural
    local a1, a2, a3
    if cat == 1 or forced == "-" and natural == 1 then
        a1, a2, a3 = ammo_weights(s, ammo, pct, pw, long)
        -- The server returns nil after this draw when the ammo weights sum to zero or less (pickup_system.lua:532-534).
        agrees = agrees or cat == 0 and a1 + a2 + a3 <= 0
    end
    if cat == 0 then return "-", margin, agrees end
    if s[REM[cat]] <= 0 then return nil, margin, false end
    local name = ONLY[cat]
    if cat == 1 then
        local total = a1 + a2 + a3
        if total <= 0 then return "-", margin, plain end
        s.seed, rnd = T.ctx.next_random(s.seed)
        rnd = rnd * total
        name = rnd <= a1 and "small_clip" or rnd <= a1 + a2 and "large_clip" or "ammo_cache_pocketable"
    elseif cat == 5 then
        name, s.seed = T.ctx.selector.syringe_generic_pocketable(s.seed)
    end
    -- A one-item category's forced outcome is its item, so this changes only ammo and stimms.
    if forced then agrees, name = agrees and name == forced, forced end
    s[REM[cat]] = s[REM[cat]] - 1
    if cat == 1 then
        local field = AMMO[name]
        if s[field] <= 0 then return nil, margin, false end
        s[field] = s[field] - 1
        if field ~= "cache" then return name, margin, agrees end
    end
    s[LAST[cat]] = pct
    return name, margin, agrees
end

local function wrong(T, m)
    return T.rbase + (0.5 - T.rbase) * exp(-m / T.scale)
end

-- Rewrites candidate c's reserved slots from its tie classes (track2.settle_classes); opened, seen: an opening and
-- the items its best path read as placed.
local function settle(T, c, opened, seen)
    local doubtful, likely, res = {}, {}, T.res[c]
    for _, cls in ipairs(T.classes[c]) do
        local closed, left = cls.chests, cls.left
        if opened and has(closed, opened) then
            for i = #closed, 1, -1 do if closed[i] == opened then table.remove(closed, i) end end
            for _, name in ipairs(seen) do left[name] = left[name] and left[name] > 1 and left[name] - 1 or nil end
        end
        local decided = not cls.stuck and (next(left) == nil or #closed == 1)
        if not decided and cls.likely then
            for _, li in ipairs(closed) do likely[li] = true end
        else
            local names = decided and expand(left) or EMPTY
            for _, li in ipairs(closed) do
                local mine, k = res[li] or {}, 0
                res[li] = mine
                for i, dt in ipairs(T.chests[li].slots) do
                    if dt == cls.dt then k, mine[i] = k + 1, names[k + 1] end
                end
                if not decided then doubtful[li] = true end
            end
        end
    end
    for li in pairs(doubtful) do likely[li] = nil end
    T.doubtful[c], T.likely[c] = doubtful, likely
end

-- Items the undecided classes of chest li still hold, as counts (track2.Tracker.maybe).
local function maybe_of(T, c, li)
    local out = {}
    if not T.doubtful[c][li] then return out end
    for _, cls in ipairs(T.classes[c]) do
        if #cls.chests > 1 and has(cls.chests, li) then
            for name, n in pairs(cls.left) do out[name] = (out[name] or 0) + n end
        end
    end
    return out
end

-- Every way to read an opening (track2.interpretations without unseen or neighbour items): which seen items were
-- reserved, which rolled, into which free slots.
local function readings(T, chest, predicted, items, maybe)
    local slots, k, want, out, done, pick = chest.slots, #items, {}, {}, {}, {}
    for _, name in pairs(predicted) do want[name] = (want[name] or 0) + 1 end
    local function take(r)
        local res, rest, got, chosen, j = {}, {}, {}, {}, 1
        for i = 1, k do
            if j <= r and i == pick[j] then
                res[j], j, got[items[i]] = items[i], j + 1, (got[items[i]] or 0) + 1
            elseif not CATEGORY[items[i]] then
                return
            else
                rest[#rest + 1] = items[i]
            end
        end
        local free, key = #slots - r, table.concat(res, ",")
        if free < #rest or done[key] then return end
        done[key] = true
        local extra, from_class, gone = 0, 0, 0
        for name, n in pairs(got) do
            local over = n - (want[name] or 0)
            if over > 0 then extra, from_class = extra + over, from_class + min(over, maybe[name] or 0) end
        end
        for name, n in pairs(want) do gone = gone + max(0, n - (got[name] or 0)) end
        -- Free slots: the unreserved ones first, then the reserved ones, as far as needed, in slot order.
        for i = 1, #slots do if not predicted[i] then chosen[#chosen + 1] = i end end
        for i = 1, #slots do if predicted[i] and #chosen < free then chosen[#chosen + 1] = i end end
        for i = #chosen, free + 1, -1 do chosen[i] = nil end
        table.sort(chosen)
        local o = { cost = -(from_class * LOG_MAYBE + (extra - from_class) * T.log_rw + gone * T.log_rw), dtypes = {},
            outcomes = {}, placed = res }
        for i = 1, free do o.dtypes[i], o.outcomes[i] = slots[chosen[i]], rest[i] or "-" end
        out[#out + 1] = o
    end
    local function walk(r, d, start)
        if d > r then return take(r) end
        for i = start, k - (r - d) do
            pick[d] = i
            walk(r, d + 1, i + 1)
        end
    end
    for r = 0, k do walk(r, 1, 1) end
    return out
end

-- Best first; equal scores keep their order (Python's stable sort).
local function sort_beam(list)
    for i, p in ipairs(list) do p.ix = i end
    table.sort(list, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.ix < b.ix
    end)
end

local function same(a, b)
    return a.cand == b.cand and a.seed == b.seed and a.free == b.free and a.ra == b.ra and a.rg == b.rg and a.rh == b.rh
        and a.rw == b.rw and a.rs == b.rs
end

local function new_path(T, seed, free, cand, pool, counts)
    local ammo, p = pool and pool.ammo or EMPTY, { seed = seed, free = free, cand = cand, score = 0 }
    for i, cat in ipairs(CATS) do T.start[cat], p[REM[i]] = counts[cat] or 0, counts[cat] or 0 end
    p.small, p.large, p.cache = ammo.small_clip or 0, ammo.large_clip or 0, ammo.ammo_cache_pocketable or 0
    for field in pairs(SPECIAL) do p[field] = false end
    return p
end

local function base(cap, calib, ctx)
    local T = { ctx = ctx, scale = calib[1], rbase = calib[2], log_rw = log(calib[3]), chests = {}, start = {}, res = {},
        classes = {}, doubtful = {}, likely = {}, unsettled = {}, gapped = {}, beam = {}, tail_settled = false }
    for _, sp in ipairs(cap.sp) do
        if sp.chest then
            local slots = {}
            for i, comp in ipairs(sp.comps) do slots[i] = comp.dt end
            T.chests[sp.li] = { pct = sp.pct, slots = slots }
        end
    end
    T.reserved_for = function(path, li) return T.res[path.cand][li] or EMPTY end
    T.maybe = function(path, li) return expand(maybe_of(T, path.cand, li)) end
    -- The plain count over the undecided classes of chest li (track2.Tracker.class_vote without a vote):
    -- { { share = s, res = { [slot] = name }, key }, ... } likeliest first, or nil when li is not doubtful.
    T.class_vote = function(path, li)
        if not T.doubtful[path.cand][li] then return nil end
        local slots, reserved, shares, nothing = T.chests[li].slots, T.reserved_for(path, li), {}, 1.0
        local function add(slot, name, share)
            local mine, parts = {}, {}
            for i, n in pairs(reserved) do mine[i] = n end
            if slot then mine[slot] = name end
            for i = 1, #slots do if mine[i] then parts[#parts + 1] = i .. ":" .. mine[i] end end
            local key = table.concat(parts, ",")
            shares[key] = shares[key] or { share = 0, res = mine, key = key }
            shares[key].share = shares[key].share + share
        end
        for _, cls in ipairs(T.classes[path.cand]) do
            if #cls.chests > 1 and next(cls.left) and not cls.likely and has(cls.chests, li) then
                local total, room, first = count(cls.left), 0, nil
                for _, other in ipairs(cls.chests) do
                    for _, dt in ipairs(T.chests[other].slots) do room = room + (dt == cls.dt and 1 or 0) end
                end
                for i, dt in ipairs(slots) do first = first or dt == cls.dt and i or nil end
                local here = min(1.0, total / room)
                nothing = min(nothing, 1.0 - here)
                for name, n in pairs(cls.left) do add(first, name, here * n / total) end
            end
        end
        if nothing > 0 then add(nil, nil, nothing) end
        local ranked = {}
        for _, v in pairs(shares) do ranked[#ranked + 1] = v end
        table.sort(ranked, function(a, b)
            if a.share ~= b.share then return a.share > b.share end
            return a.key < b.key
        end)
        return ranked
    end
    return T
end

-- The 32-bit float one above (d = 1) or below (d = -1) v, which is one itself (edge_model.step32).
local function step32(v, d)
    if d == 0 then return v end
    if v == 0 then return d * 2 ^ -149 end
    local size, unit = abs(v), 1
    while unit > size do unit = unit / 2 end
    while unit * 2 <= size do unit = unit * 2 end
    local gap = unit * 2 ^ -23
    if size == unit and (d > 0) ~= (v > 0) then gap = gap / 2 end
    return v + d * gap
end

-- Whether the spawners at `last` fall inside the last of n sections from `first` (pickup_system.lua:735-769, as
-- replay.run_category works it out; edge_model.edge).
local function edge_inside(first, last, n)
    local size, start, stop = (1 - first - (1 - last)) / n, first, first
    for _ = 1, n do start, stop = stop, stop + size end
    return start <= last and last < stop or last == 1
end

-- The share of the single float steps of an edge's two ends that give the candidate's edge (edge_model.alone: the
-- same sums in the same order). 1 or 0 for most edges: no step turns them.
local function edge_chance(e)
    local total, hit = 0.0, 0.0
    for i = 1, 3 do
        local first, ca = step32(e.a, STEPS[i][1]), STEPS[i][2]
        for j = 1, e.same and 1 or 3 do
            local weight = ca * (e.same and 1.0 or STEPS[j][2])
            total = total + weight
            if edge_inside(first, e.same and first or step32(e.b, STEPS[j][1]), e.n) == e.include then hit = hit + weight end
        end
    end
    return hit / total
end

-- The log chance of a candidate's unsettled edges taken together (edge_model.together: the same sums in the same
-- order). Edges that share a percentage hang on the same server float, so one step turns them both: they are
-- grouped by the percentages they share, each group's chance is the weight of the steps of its percentages that give
-- every one of its edges (no less than 0.02), and the groups multiply. More than 7 percentages: edge by edge.
local MAX_TOGETHER = 7
local function together(edges)
    local vals, of, parent, n = {}, {}, {}, 0
    local function find(i)
        while parent[i] ~= i do i = parent[i] end
        return i
    end
    for _, e in ipairs(edges) do
        if of[e.a] == nil then n = n + 1; of[e.a], vals[n], parent[n] = n, e.a, n end
        if of[e.b] == nil then n = n + 1; of[e.b], vals[n], parent[n] = n, e.b, n end
        local ra, rb = find(of[e.a]), find(of[e.b])
        parent[max(ra, rb)] = min(ra, rb)
    end
    local total = 0.0
    for root = 1, n do
        if find(root) == root then
            local members, mine = {}, {}
            for i = 1, n do if find(i) == root then members[#members + 1] = i end end
            for _, e in ipairs(edges) do if find(of[e.a]) == root then mine[#mine + 1] = e end end
            if #members > MAX_TOGETHER then
                for _, e in ipairs(mine) do total = total + log(max(edge_chance(e), EDGE_FLOOR)) end
            else
                local moved, choice, at, all, hit = {}, {}, {}, 0.0, 0.0
                for k, i in ipairs(members) do
                    moved[k], choice[k] = { step32(vals[i], STEPS[1][1]), step32(vals[i], STEPS[2][1]), step32(vals[i], STEPS[3][1]) }, 1
                end
                local m = #members
                while true do
                    local weight = 1.0
                    for k = 1, m do
                        weight = weight * STEPS[choice[k]][2]
                        at[members[k]] = moved[k][choice[k]]
                    end
                    all = all + weight
                    local ok = true
                    for _, e in ipairs(mine) do
                        if edge_inside(at[of[e.a]], at[of[e.b]], e.n) ~= e.include then ok = false; break end
                    end
                    if ok then hit = hit + weight end
                    -- The next choice, the last percentage turning fastest (itertools.product).
                    local k = m
                    while k >= 1 and choice[k] == 3 do choice[k], k = 1, k - 1 end
                    if k < 1 then break end
                    choice[k] = choice[k] + 1
                end
                total = total + log(max(hit / all, EDGE_FLOOR))
            end
        end
    end
    return total
end

-- A candidate's edges (edge_model.log_prior): a settled key the data file lists scores log 1 or log 0.02; an edge no
-- float step can turn log 1, or log 0.02 against it; the rest are taken together. The data file lists only the settled
-- edges a float step could turn: the others come out the same here.
local function prior(L, cand)
    local total, loose = 0.0, {}
    for _, e in ipairs(cand.edges) do
        local settled = L.edges[e.key]
        if settled ~= nil then
            total = total + (settled == e.include and 0.0 or LOG_AGAINST)
        else
            local chance = edge_chance(e)
            if chance == 0.0 then
                total = total + LOG_AGAINST
            elseif chance ~= 1.0 then
                loose[#loose + 1] = e
            end
        end
    end
    return total + together(loose)
end

-- Tie classes of one candidate (track2.load): members at one pk with one dtype, 2 or more, a chest among them.
local function classes_of(cap, result, L, cand, members, order)
    local list, shift = {}, 0
    for _, ck in ipairs(order) do
        local m, chests, all = members[ck], {}, 0
        for _, sp in ipairs(m) do
            if sp.chest then all, chests[#chests + 1] = all + 1, not cap.open[sp.li] and sp.li or nil end
        end
        if #m >= 2 and all > 0 then
            -- Floor check: at each place of the class's floor spawners the replay put what the dump shows there.
            local placed, at, clusters, agrees, left = cand.placed[ck] or EMPTY, cand.placed_at[ck] or EMPTY, {}, true, {}
            for _, sp in ipairs(m) do
                if not sp.chest then
                    local key = string.format("%.2f,%.2f,%.2f", sp.x, sp.y, sp.z)
                    clusters[key] = clusters[key] or {}
                    table.insert(clusters[key], sp.li)
                end
            end
            for _, cluster in pairs(clusters) do
                local got, shown = {}, result.obs[cluster[1]] or EMPTY
                for _, li in ipairs(cluster) do
                    for name, n in pairs(at[li] or EMPTY) do got[name] = (got[name] or 0) + n end
                end
                for name, n in pairs(got) do agrees = agrees and n == (shown[name] or 0) end
                for name, n in pairs(shown) do agrees = agrees and (not placed[name] or n == (got[name] or 0)) end
            end
            local tie = L.ties[m.pk]
            local flag = result.ties_used[m.pk] and agrees and tie and tie.c and tie.c[m.dt]
            if flag ~= 2 then
                for name, n in pairs(placed) do left[name] = n end
                for _, sp in ipairs(m) do
                    if not sp.chest then
                        for name, n in pairs(result.obs[sp.li] or EMPTY) do left[name] = left[name] and left[name] - n end
                    end
                end
                for name, n in pairs(left) do left[name] = n > 0 and n or nil end
                list[#list + 1] = { dt = m.dt, chests = chests, left = left, likely = flag == 1, stuck = #chests < all }
                -- Free spots are the chest slots no item took (pickup_system.lua:697-701), counted for the replay's order.
                shift = shift + (cand.in_chests[ck] or 0) - count(left)
            end
        end
    end
    return list, shift
end

-- The chests the floor does not settle (T.unsettled): one of the floor's own candidates, found with the learned table
-- orders set aside (result.free), fills the chest otherwise than every candidate the learned orders left. Such a
-- chest is right only if this server walked its tables as the learned orders say; about one in a hundred does not,
-- and the end chests of one came out wrong under green rows (2026-12-15), so its row is likely at best. Each
-- opening drops the candidates of both kinds that reserved something the chest did not give, so one opened chest
-- can settle the rest (tools/track2.py, Tracker._unsettle).
local function fit_of(res)
    local key, names = {}, {}
    for li, slots in pairs(res) do
        local parts, list = {}, {}
        for i, name in pairs(slots) do parts[#parts + 1], list[#list + 1] = i .. ":" .. name, name end
        table.sort(parts)
        key[li], names[li] = table.concat(parts, ","), list
    end
    return { key = key, names = names }
end

local function unsettle(T)
    local out = {}
    for li in pairs(T.fit_free and T.chests or EMPTY) do
        local known = {}
        for _, k in ipairs(T.fit_known) do known[k.key[li] or ""] = true end
        for _, f in ipairs(T.fit_free) do
            if not known[f.key[li] or ""] then out[li] = true break end
        end
    end
    T.unsettled = out
end

local function narrow(T, li, items)
    if not T.fit_free then return end
    local function fits(c)
        local have = {}
        for _, name in ipairs(items) do have[name] = (have[name] or 0) + 1 end
        for _, name in ipairs(c.names[li] or EMPTY) do
            if not have[name] then return false end
            have[name] = have[name] > 1 and have[name] - 1 or nil
        end
        return true
    end
    for _, list in ipairs({ T.fit_known, T.fit_free }) do
        for i = #list, 1, -1 do if not fits(list[i]) then table.remove(list, i) end end
    end
    unsettle(T)
end

-- A late join (chests open at the capture): the server sends nothing of what those openings rolled, so each path is
-- replaced by one path per way they can have left the stream and the pool. Every rolled slot of an open chest took
-- one draw and one free spot, an ammo or stimm outcome one more draw, and each item one of its kind from the pool; a
-- given special's last place is taken as the furthest open chest. A path's score gets the chance of such a run of
-- rolls (LATE_P, how often a rolled slot gave each thing over the archive), and the player's own openings then tell
-- the paths apart as they do candidates and tails (DESIGN.md, 2026-12-16; analysis/late_join_2026-12-16/). The beam is
-- LATE_WIDTH wide for such a mission.
local LATE_WIDTH = 300
local LATE_P = { none = log(0.62), small = log(0.09), large = log(0.10), cache = log(0.02), rg = log(0.05), rh = log(0.03),
    rw = log(0.04), rs = log(0.05) }
local LOG_FACT = { [0] = 0 }
for i = 1, 400 do LOG_FACT[i] = LOG_FACT[i - 1] + log(i) end

local function late_paths(T, cap, paths)
    local opened, frontier, out, ctx = {}, 0, {}, T.ctx
    for li in pairs(cap.open) do
        if T.chests[li] then opened[#opened + 1], frontier = li, max(frontier, T.chests[li].pct) end
    end
    table.sort(opened)
    for _, p in ipairs(paths) do
        local R, seeds = 0, { [0] = p.seed }
        for _, li in ipairs(opened) do R = R + tracker.rolls(T, p, li) end
        for d = 1, 2 * R do seeds[d] = ctx.next_random(seeds[d - 1]) end
        for small = 0, min(p.small, R) do
            for large = 0, min(p.large, R - small) do
                for cache = 0, min(p.cache, R - small - large) do
                    local ammo = small + large + cache
                    for g = 0, min(p.rg, R - ammo) do
                        for h = 0, min(p.rh, R - ammo - g) do
                            for w = 0, min(p.rw, R - ammo - g - h) do
                                for s = 0, min(p.rs, R - ammo - g - h - w) do
                                    local given, q = ammo + g + h + w + s, clone(p)
                                    q.seed, q.free = seeds[R + ammo + s], p.free - R
                                    q.ra, q.rg, q.rh, q.rw, q.rs = p.ra - ammo, p.rg - g, p.rh - h, p.rw - w, p.rs - s
                                    q.small, q.large, q.cache = p.small - small, p.large - large, p.cache - cache
                                    q.sc, q.sg, q.sh = cache > 0 and frontier or false, g > 0 and frontier or false, h > 0 and frontier or false
                                    q.sw, q.ss = w > 0 and frontier or false, s > 0 and frontier or false
                                    q.score = p.score + LOG_FACT[R] - LOG_FACT[R - given] + (R - given) * LATE_P.none
                                        + small * LATE_P.small - LOG_FACT[small] + large * LATE_P.large - LOG_FACT[large]
                                        + cache * LATE_P.cache - LOG_FACT[cache] + g * LATE_P.rg - LOG_FACT[g]
                                        + h * LATE_P.rh - LOG_FACT[h] + w * LATE_P.rw - LOG_FACT[w] + s * LATE_P.rs - LOG_FACT[s]
                                    out[#out + 1] = q
                                end
                            end
                        end
                    end
                end
                ctx.budget()
            end
        end
    end
    return out
end

function tracker.new(cap, result, L, calib, ctx)
    local T, pool, members, order, counts = base(cap, calib, ctx), cap.pool.rubberband_pool, {}, {}, {}
    local paths, tails = {}, L.tails[cap.tail_key]
    T.late, T.width = next(cap.open) ~= nil, WIDTH
    for _, cat in ipairs(CATS) do counts[cat] = count(pool and pool[cat] or EMPTY) end
    for _, sp in ipairs(cap.sp) do
        for _, comp in ipairs(sp.comps) do
            local ck = sp.pk .. "|" .. comp.dt
            if not members[ck] then members[ck], order[#order + 1] = { pk = sp.pk, dt = comp.dt }, ck end
            local m = members[ck]
            if m[#m] ~= sp then m[#m + 1] = sp end
        end
    end
    -- Before settle rewrites the reserved slots: what each candidate reserved, and what the floor's own did.
    if result.free then
        T.fit_known, T.fit_free = {}, {}
        for c, cand in ipairs(result.cands) do T.fit_known[c] = fit_of(cand.res) end
        for i, res in ipairs(result.free) do T.fit_free[i] = fit_of(res) end
        unsettle(T)
    end
    for c, cand in ipairs(result.cands) do
        T.res[c] = cand.res
        local list, shift = classes_of(cap, result, L, cand, members, order)
        T.classes[c] = list
        settle(T, c)
        local p = new_path(T, cand.seed, max(0, cand.free + shift), c, pool, counts)
        p.score = prior(L, cand)
        if cand.gap > 0 then
            T.gapped[c], T.tail_settled = true, tails ~= nil and tails.s == true
            for _, tail in ipairs(tails or ALL_TAILS) do
                local q = clone(p)
                for _ = 1, tail do q.seed = ctx.next_random(q.seed) end
                paths[#paths + 1] = q
            end
        else
            paths[#paths + 1] = p
        end
        ctx.budget()
    end
    if T.late then
        paths, T.width = late_paths(T, cap, paths), LATE_WIDTH
    end
    sort_beam(paths)
    for i = #paths, T.late and T.width + 1 or #paths + 1, -1 do paths[i] = nil end
    T.beam = paths
    return T
end

-- One opening: items is what came out of chest li, team the sums read in its frame. No path explaining it, or a
-- chest open at capture, means lost mode: every seen item then counts as placed.
function tracker.observe(T, li, items, team)
    local chest = T.chests[li]
    if not chest or T.server then return end
    table.sort(items)
    narrow(T, li, items)
    if not T.lost then
        local next_beam, placed, options = {}, {}, {}
        for _, s in ipairs(T.beam) do
            options[s.cand] = options[s.cand] or readings(T, chest, T.res[s.cand][li] or EMPTY, items, maybe_of(T, s.cand, li))
            for _, o in ipairs(options[s.cand]) do
                local n, tried = #o.outcomes, {}
                for _, pm in ipairs(perms(n)) do
                    local key = ""
                    for j = 1, n do key = key .. o.outcomes[pm[j]] .. "," end
                    if not tried[key] then
                        local c, gained, valid = clone(s), 0.0, true
                        tried[key] = true
                        for j = 1, n do
                            local name, m, agrees = roll(T, c, o.dtypes[j], chest.pct, team, o.outcomes[pm[j]])
                            if name == nil then valid = false break end
                            local w = wrong(T, m or 9)
                            gained = gained + (agrees and log(1 - w) or log(w))
                        end
                        if valid then
                            c.score = s.score + gained - o.cost
                            next_beam[#next_beam + 1], placed[c] = c, o.placed
                        end
                    end
                end
            end
            T.ctx.budget()
        end
        -- Keep the best paths; identical stream states are the same future.
        sort_beam(next_beam)
        local kept, by_cand = {}, {}
        for _, b in ipairs(next_beam) do
            by_cand[b.cand] = by_cand[b.cand] or placed[b]
            local new = true
            for _, k in ipairs(kept) do new = new and not same(k, b) end
            if new then kept[#kept + 1] = b end
            if #kept >= (T.width or WIDTH) then break end
        end
        if kept[1] then
            T.beam = kept
            for c = 1, #T.classes do settle(T, c, li, by_cand[c] or EMPTY) end
            return
        end
        T.lost = true
    end
    for c = 1, #T.classes do settle(T, c, li, items) end
end

-- Rolled slots of chest li on path's candidate.
function tracker.rolls(T, path, li)
    local status, reserved, n = T.ctx.rb.status_weight, T.reserved_for(path, li), 0
    for i, dt in ipairs(T.chests[li].slots) do n = n + ((status[dt] and not reserved[i]) and 1 or 0) end
    return n
end

tracker.roll, tracker.clone, tracker.perms = roll, clone, perms
tracker.reliability = function(T, m) return m == nil and 1.0 or 1 - wrong(T, m) end

-- Server mode: one path read from the live PickupSystem and the chests' reserved items, all read only:
-- snap = { seed, free, pool, start, remaining, special, res = { [li] = { [slot] = name } } }. Pass T to refresh it.
function tracker.server(cap, snap, calib, ctx, T)
    T = T or base(cap, calib, ctx)
    T.server, T.res[1], T.classes[1], T.doubtful[1], T.likely[1] = true, snap.res, EMPTY, EMPTY, EMPTY
    local p, rem = new_path(T, snap.seed, snap.free, 1, snap.pool, snap.start or EMPTY), snap.remaining or EMPTY
    for i, cat in ipairs(CATS) do p[REM[i]] = snap.pool and rem[cat] or 0 end
    for field, name in pairs(SPECIAL) do p[field] = (snap.special or EMPTY)[name] or false end
    T.beam[1] = p
    return T
end

return tracker

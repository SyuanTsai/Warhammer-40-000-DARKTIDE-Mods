-- Follows the server's chest stream through the openings: paths, tie classes, rolls and readings (a port of
-- tools/track2.py as tools/mod_profile.py runs it). Pure: plain tables and the injected ctx only.
-- A team is the 7 server sums { n, ammo, grenades, health, permanent, pocket, pocket_small }.
local tracker = {}

local WIDTH = 50
local log, exp, sqrt, abs, min, max = math.log, math.exp, math.sqrt, math.abs, math.min, math.max
local LOG_MAYBE, LOG_AGAINST, LOG_NATURAL, LOG_UNNATURAL = log(0.5), log(0.02), log(0.92), log(0.08)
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
        classes = {}, doubtful = {}, likely = {}, gapped = {}, beam = {}, tail_settled = false }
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

-- A settled edge key scores log 1 or log 0.02; any other log 0.92 when it is this machine's arithmetic, else log 0.08.
local function prior(L, cand)
    local total = 0.0
    for _, e in ipairs(cand.edges) do
        local settled = L.edges[e.key]
        if settled ~= nil then
            total = total + (settled == e.include and 0.0 or LOG_AGAINST)
        else
            total = total + (e.include == e.natural and LOG_NATURAL or LOG_UNNATURAL)
        end
    end
    return total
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

function tracker.new(cap, result, L, calib, ctx)
    local T, pool, members, order, counts = base(cap, calib, ctx), cap.pool.rubberband_pool, {}, {}, {}
    local paths, tails = {}, L.tails[cap.tail_key]
    T.lost = next(cap.open) ~= nil
    for _, cat in ipairs(CATS) do counts[cat] = count(pool and pool[cat] or EMPTY) end
    for _, sp in ipairs(cap.sp) do
        for _, comp in ipairs(sp.comps) do
            local ck = sp.pk .. "|" .. comp.dt
            if not members[ck] then members[ck], order[#order + 1] = { pk = sp.pk, dt = comp.dt }, ck end
            local m = members[ck]
            if m[#m] ~= sp then m[#m + 1] = sp end
        end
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
    sort_beam(paths)
    T.beam = paths
    return T
end

-- One opening: items is what came out of chest li, team the sums read in its frame. No path explaining it, or a
-- chest open at capture, means lost mode: every seen item then counts as placed.
function tracker.observe(T, li, items, team)
    local chest = T.chests[li]
    if not chest or T.server then return end
    table.sort(items)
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
            if #kept >= WIDTH then break end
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

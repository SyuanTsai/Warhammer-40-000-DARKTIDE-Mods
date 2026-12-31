-- What a chest gives if opened next, as a row of icons and marks (tools/live_predict.predict as tools/mod_profile.py
-- runs it). Pure: the tracker's state, plain tables and numbers. Loaded as load("modules/rows")(tracker).
-- A multiset of items is one number: item k (ITEMS order) adds 8^(k-1), so its count is floor(key / 8^(k-1)) % 8.
return function(tracker)
    local rows = {}
    rows.ITEMS = { "medical_crate_pocketable", "ammo_cache_pocketable", "syringe_ability_boost_pocketable",
        "syringe_power_boost_pocketable", "syringe_speed_boost_pocketable", "small_grenade", "syringe_corruption_pocketable",
        "large_clip", "small_clip", "large_platinum", "small_platinum", "large_metal", "small_metal" }
    local N, INDEX, POW = #rows.ITEMS, {}, {}
    for k, name in ipairs(rows.ITEMS) do INDEX[name], POW[k] = k, 8 ^ (k - 1) end
    local PATHS, CUT, DECIDED, LIKELY, MAYBE, VOTE, FILLER = 80, 1e-4, 0.95, 0.80, 0.15, 0.5, 14
    local VARIANTS = { { 0.8, 0.0 }, { 1.25, 0.0 }, { 1.0, 0.1 }, { 1.0, -0.1 } }
    -- A client gets each player's damage and corruption as whole hit points and the server adds them unrounded, so the
    -- server's health and corruption sums may each be one hit point per player off (of 150, the smallest health): the
    -- four corners (tools/live_predict.py health_variants).
    local HEALTH_SLACK, CORNERS = 1 / 150, { { -1, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 } }
    local floor, exp, min, max = math.floor, math.exp, math.min, math.max
    local scratch, variant, keys, weight, others, cvs, have, extra, parts, placed_n = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}

    local function cnt(key, k) return floor(key / POW[k]) % 8 end
    -- Opens chest li on a scratch copy of path with `placed` ({ [slot] = name }) in its slots: the items as a key and
    -- the smallest margin of a draw (nil without one). Lost mode rolls nothing.
    local function open_on(T, path, li, team, placed)
        local chest, s, m, key = T.chests[li], tracker.clone(path, scratch), nil, 0
        for _, name in pairs(placed) do key = key + POW[INDEX[name]] end
        for i, dt in ipairs(chest.slots) do
            if not placed[i] and not T.lost then
                local name, margin = tracker.roll(T, s, dt, chest.pct, team)
                if margin then m = m and min(m, margin) or margin end
                if name and name ~= "-" then key = key + POW[INDEX[name]] end
            end
        end
        return key, m
    end
    -- Whether the chest gives `key` on this path whatever the server's health and corruption sums are within what a
    -- client cannot see: then its rolls are sure however near a boundary they fall (live_predict.steady).
    local function steady(T, path, li, team, placed, key)
        local d = team[1] * HEALTH_SLACK
        variant[1], variant[2], variant[3], variant[6], variant[7] = team[1], team[2], team[3], team[6], team[7]
        for c = 1, 4 do
            variant[4], variant[5] = max(team[4] + CORNERS[c][1] * d, 0.0), max(team[5] + CORNERS[c][2] * d, 0.0)
            if open_on(T, path, li, variant, placed) ~= key then return false end
        end
        return true
    end
    -- Votes keep their first-seen order: the first of equal answers wins, as in the tools.
    local function vote(key, w)
        if not weight[key] then keys[#keys + 1], weight[key] = key, 0 end
        weight[key] = weight[key] + w
    end
    local function add(out, k, share, kind, solid)
        local n = out.ni + 1
        local it = out.items[n] or {}
        out.items[n], out.ni, it.k, it.share, it.kind, it.solid = it, n, k, share, kind, solid
        have[k] = have[k] + 1
    end
    local function slot(out, n, icon, alpha, mark)
        local s = out[n] or {}
        out[n], s.icon, s.alpha, s.mark = s, icon, alpha, mark
        return n
    end

    -- out: chest li's reused row with, beside it, items[1..ni] = { k, share (nil when dim), kind 1 sure | 2 likely |
    -- 3 uncertain, solid } and answer, the voted multiset. gen: the opening count it is made at.
    function rows.predict(T, li, team, gen, out)
        local beam, total, doubt, best = T.beam, 0.0, 0.0, T.beam[1]
        for i = #keys, 1, -1 do weight[keys[i]], keys[i] = nil, nil end
        for c in pairs(cvs) do cvs[c] = nil end
        for p = 1, min(#beam, PATHS) do
            local path = beam[p]
            local w = exp(path.score - best.score)
            if w < CUT then break end
            if cvs[path.cand] == nil then cvs[path.cand] = T.class_vote(path, li) or false end
            local cv = cvs[path.cand]
            local own = cv and cv[1].share > VOTE and cv[1].res or T.reserved_for(path, li)
            local key, m = open_on(T, path, li, team, own)
            local sure = tracker.reliability(T, m)
            if sure < 0.99 and steady(T, path, li, team, own, key) then sure = 1.0 end
            vote(key, w * sure)
            total = total + w
            -- Near a boundary the rest of the weight goes to what a slightly better or worse team would get.
            if sure < 0.99 then
                local n = 0
                for v = 1, 4 do
                    local scale, shift = VARIANTS[v][1], VARIANTS[v][2]
                    variant[1], variant[2], variant[6], variant[7] = team[1], max(team[2] * scale + shift, -1.0), team[6], team[7]
                    for j = 3, 5 do variant[j] = max(team[j] * scale + shift, 0.0) end
                    local o, new = open_on(T, path, li, variant, own), true
                    for j = 1, n do new = new and others[j] ~= o end
                    if o ~= key and new then n, others[n + 1] = n + 1, o end
                end
                for j = 1, n do vote(others[j], w * (1 - sure) / n) end
            end
            if T.doubtful[path.cand][li] then doubt = doubt + w end
        end
        local answer, top = 0, -1
        for _, key in ipairs(keys) do if weight[key] > top then answer, top = key, weight[key] end end
        local confidence, undecided = top / total, doubt / total > 0.05
        -- unconfirmed: a game build the data file was not learned on, not yet confirmed by this player's landings (learn.lua).
        local likely = T.unconfirmed or T.likely[best.cand][li] or (T.gapped[best.cand] and not T.tail_settled)
            or T.unsettled[li]
        -- After a late join the stream is found from the player's own openings but the pool is not (which items the
        -- unseen openings gave): a rolled item is then likely at best, a placed one keeps its own certainty. Measured on
        -- late joins made up from 31 played recordings: every wrong green row had the stream right and the pool one
        -- item off (analysis/late_join_2026-12-16/).
        local rolls = tracker.rolls(T, best, li) > 0
        local late = T.late and rolls
        out.items, out.ni = out.items or {}, 0
        for k = 1, N do have[k], extra[k], placed_n[k] = 0, 0, 0 end
        if late then
            for _, name in pairs(T.reserved_for(best, li)) do placed_n[INDEX[name]] = placed_n[INDEX[name]] + 1 end
        end
        -- Item by item: the share of the weight with at least c of item k.
        for k = 1, N do
            local most = 0
            for _, key in ipairs(keys) do most = max(most, cnt(key, k)) end
            for c = 1, most do
                local share = 0
                for _, key in ipairs(keys) do if cnt(key, k) >= c then share = share + weight[key] end end
                share = share / total
                if share < MAYBE then break end
                add(out, k, share, undecided and 3 or share >= DECIDED and ((likely or late and c > placed_n[k]) and 2 or 1)
                    or share >= LIKELY and 2 or 3, share >= 0.5)
            end
        end
        -- Dim: what the chest's undecided tie classes still hold, and what their other placements would add.
        for _, name in ipairs(T.maybe(best, li)) do extra[INDEX[name]] = extra[INDEX[name]] + 1 end
        for k = 1, N do
            for _ = 1, extra[k] - have[k] do add(out, k, nil, 3, false) end
            extra[k] = 0
        end
        local cv = cvs[best.cand]
        if cv then
            local reserved, n = T.reserved_for(best, li), 0
            for i = 1, #T.chests[li].slots do if reserved[i] then n, parts[n + 1] = n + 1, i .. ":" .. reserved[i] end end
            local own = cv[1].share > VOTE and cv[1].key or table.concat(parts, ",", 1, n)
            for _, v in ipairs(cv) do
                if v.key ~= own then
                    local key = open_on(T, best, li, team, v.res)
                    for k = 1, N do extra[k] = max(extra[k], cnt(key, k) - cnt(answer, k)) end
                end
            end
            for k = 1, N do for _ = 1, extra[k] - max(0, have[k] - cnt(answer, k)) do add(out, k, nil, 3, false) end end
        end
        local code = (undecided or confidence < LIKELY or T.lost and rolls) and 0.0
            or (confidence >= DECIDED and not likely and not late) and 0.99 or 0.1
        out.li, out.code, out.answer, out.rolls, out.gen = li, code, answer, rolls, gen
        -- The row, uncut (display.lua shows four): solid items first, then dim ones, each in ITEMS order; the filler for
        -- "nothing" or "more may come".
        local mark, n, all_sure = code >= 0.25 and 1 or code >= 0.08 and 2 or 3, 0, true
        for pass = 1, 2 do
            for k = 1, N do
                for i = 1, out.ni do
                    local it = out.items[i]
                    if it.k == k and it.solid == (pass == 1) then
                        n, all_sure = slot(out, n + 1, k, it.solid and 255 or 105, it.kind), all_sure and it.kind == 1 and it.solid
                    end
                end
            end
        end
        if n == 0 or mark ~= 1 and (all_sure or T.lost and rolls) then
            n = slot(out, n + 1, FILLER, 90, (n == 0 and mark == 1) and 4 or mark)
        end
        out.n = n
        return out
    end

    -- Copy the full row before HUD filtering. A stale grey blank turns orange, so it no longer means empty.
    local CONFIDENCE = { "sure", "likely", "uncertain" }
    function rows.contents(row, gen, out)
        out = out or {}
        local items, n = out.items or {}, 0
        local stale = row.rolls and row.gen < gen
        out.items, out.stale, out.empty, out.more = items, stale, false, false
        for i = 1, row.n do
            local slot = row[i]
            if slot.icon == FILLER then
                out.empty = not stale and slot.mark == 4
                out.more = not out.empty
            else
                n = n + 1
                local item = items[n] or {}
                item.name = rows.ITEMS[slot.icon]
                item.confidence = CONFIDENCE[stale and 3 or slot.mark]
                item.possible_only = slot.alpha < 255
                items[n] = item
            end
        end
        for i = #items, n + 1, -1 do items[i] = nil end
        return out
    end

    return rows
end

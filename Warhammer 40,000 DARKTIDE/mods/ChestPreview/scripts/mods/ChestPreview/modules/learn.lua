-- What the mod learns by itself on a game build its data file was not learned on (DESIGN.md, Open items 2026-12-15).
-- A build can change the order the server walks its pickup tables in, the same on every level, and the data file then
-- leaves no candidate until a new one is released. So on such a build every row that rests on learned orders is shown
-- as likely (yellow), never sure, until NEED landings have found candidates under a set of orders that refused
-- something on the way (confirm); and the key-order pairs a free search showed are counted per landing, a pair NEED
-- landings showed and none showed the other way is used, as the first set the replay tries. The state is the
-- player's own, kept in the mod's settings under one build; another build starts it again. Pure: tables in and out.
local learn = { NEED = 2 }

-- The state for this build from the saved one (learn.pack): its counts when it is this build's, else empty.
function learn.state(saved, build)
    local state = { build = build, confirm = 0, pairs = {} }
    if type(saved) ~= "table" or saved.build ~= build then return state end
    state.confirm = tonumber(saved.confirm) or 0
    for _, line in ipairs(type(saved.seen) == "table" and saved.seen or {}) do
        local ks, pair, n = tostring(line):match("^(.-)~(.-)~(%d+)$")
        if ks then
            state.pairs[ks] = state.pairs[ks] or {}
            state.pairs[ks][pair] = tonumber(n)
        end
    end
    return state
end

-- The state as the mod's settings keep it: DMF saves numbers, strings and tables that are all array or all map
-- (dmf core/settings.lua), so the counts go as one array of "key set~pair~count" lines (no key set, item or category name holds a ~).
function learn.pack(state)
    local seen = {}
    for ks, counts in pairs(state.pairs) do
        for pair, n in pairs(counts) do seen[#seen + 1] = ks .. "~" .. pair .. "~" .. n end
    end
    table.sort(seen)
    return { build = state.build, confirm = state.confirm, seen = seen }
end

-- Whether this build is one the data file was not learned on. Unknown either way (no stamp in the data, no version
-- read in the game) counts as known: the mod behaves as before.
function learn.unknown(data, build)
    return build ~= nil and data.build ~= nil and build ~= data.build
end

-- The orders this build's landings taught: { [key set] = { ["a<b"] = true } }, or nil while none is settled.
function learn.orders(state)
    local out, any = {}, false
    for ks, counts in pairs(state.pairs) do
        for pair, n in pairs(counts) do
            local a, b = pair:match("^(.-)<(.-)$")
            if a and n >= learn.NEED and not counts[b .. "<" .. a] then
                out[ks] = out[ks] or {}
                out[ks][pair] = true
                any = true
            end
        end
    end
    return any and out or nil
end

-- After a replay on an unknown build: a free search adds what it showed, a set that was tested confirms the build.
-- Returns whether the state changed.
function learn.after(state, result)
    if result.walk == "free" then
        for ks, list in pairs(result.shown or {}) do
            local counts = state.pairs[ks] or {}
            state.pairs[ks] = counts
            for _, pair in ipairs(list) do counts[pair] = (counts[pair] or 0) + 1 end
        end
        return result.shown ~= nil and next(result.shown) ~= nil
    end
    if result.walk ~= nil and result.tested then
        state.confirm = state.confirm + 1
        return true
    end
    return false
end

function learn.confirmed(state)
    return state.confirm >= learn.NEED
end

return learn

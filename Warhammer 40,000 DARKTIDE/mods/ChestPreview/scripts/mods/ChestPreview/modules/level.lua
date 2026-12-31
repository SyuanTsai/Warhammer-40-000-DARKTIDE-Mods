-- Engine reads, all read only: the gate and the capture at landing (DESIGN.md, Runtime), the team as the server's roll reads
-- it, the level's shipped tables and, when this peer is the server, its live chest stream.
local Health = require("scripts/utilities/health")
local Pickups = require("scripts/settings/pickup/pickups")
local level = {}
local EMPTY = {}
-- The weapon slots Ammo.current_total_percentage sums; a husk has no slot_timed component (read_component gives nil).
local AMMO_SLOTS = { "slot_primary", "slot_secondary", "slot_timed" }
-- The hub and the onboarding modes (Psykanium, prologue): their templates set no path_type, so the path reads linear.
local OFF_MODES = { hub = true, prologue_hub = true, prologue = true, training_grounds = true, shooting_range = true }

-- Positions as the archived dumps hold them (tools/probe_dump2.lua), so distances match what the data was learned on.
local function at(unit)
    local p = Unit.world_position(unit, 1)
    local f = string.format
    return tonumber(f("%.2f", p.x)), tonumber(f("%.2f", p.y)), tonumber(f("%.2f", p.z))
end

-- nil while the mission is still loading, "off" for a mission without a prediction, else true.
function level.ready()
    local s = Managers.state
    local gm, em, path = s.game_mode, s.extension, s.main_path
    if not (gm and em and path and s.unit_spawner) then return nil end
    if OFF_MODES[gm:game_mode_name()] then return "off" end
    if not (em:has_system("pickup_system") and em:has_system("chest_system") and em:has_system("component_system")) then
        return nil
    end
    if path:path_type() ~= "linear" then return "off" end
    if not (s.unit_spawner:is_hot_join_sync_complete() and Managers.time:has_timer("gameplay")) then return nil end
    -- A host has all of the above while it still loads: its spawners learn that they are chests, and its pickups are
    -- placed, in the systems' post-init (pickup_system.lua:179-185, GameplayInitStepFinalizeExtensions).
    if not em._extension_system_holder:is_post_init_ready() then return nil end
    local player = Managers.player:local_player_safe(1)
    return player and player.player_unit and true or nil
end

function level.pickup_system()
    local em = Managers.state and Managers.state.extension
    return em and em:has_system("pickup_system") and em:system("pickup_system") or nil
end

-- The game build as the game's own version check names it (backend/version_check.lua:13-21): game_version and the
-- content revision, "1.14.0-b842021/143716". nil when the settings are not there (offline tests).
function level.build()
    local settings = rawget(_G, "APPLICATION_SETTINGS")
    local version = type(settings) == "table" and rawget(settings, "game_version")
    if not version then return nil end
    return tostring(version) .. "/" .. tostring(rawget(settings, "content_revision") or rawget(_G, "LOCAL_CONTENT_REVISION") or "")
end

-- The level's units as UnitSpawnerManager numbers them (_level_unit_array up to _next_level_unit_index,
-- unit_spawner_manager.lua:78-83, 392-410): { total, main (the main level's own, the first run), runs = { { first
-- level index, slot less index } } } from each unit's handle (0x80001 + 4 * slot, its %p), as tools/probe_dump2.lua
-- writes the N line; nil when the array is not there or does not start with the main level spawned after the nested
-- ones (tools/tie_start.counts).
function level.unit_counts(us, ctx)
    local array, top = us._level_unit_array, (tonumber(us._next_level_unit_index) or 1) - 1
    if type(array) ~= "table" then return nil end
    local runs, last, f = {}, nil, string.format
    for i = 1, top do
        local unit = array[i]
        if unit ~= nil then
            local offset = (tonumber(f("%p", unit)) - 0x80001) / 4 - i
            if offset ~= last then
                last = offset
                runs[#runs + 1] = { i, offset }
            end
        end
        if i % 2048 == 0 then ctx.budget() end
    end
    if not (runs[2] and runs[1][1] == 1 and runs[1][2] > runs[2][2]) then return nil end
    return { total = top, main = runs[2][1] - 1, runs = runs }
end

function level.is_server()
    local session = Managers.state.game_session
    return session ~= nil and session:is_server()
end

-- The pool in the archived dumps' shape: they hold one line per name (tools/probe_dump2.lua), so a type or category
-- with no names (operations_distribution_pool's empty mid_event, pickup_pools.lua:282-283) is not in its key sets.
local function names_only(pools)
    local out = {}
    for dtype, cats in pairs(pools) do
        for cat, names in pairs(cats) do
            for name, n in pairs(names) do
                out[dtype] = out[dtype] or {}
                out[dtype][cat] = out[dtype][cat] or {}
                out[dtype][cat][name] = n
            end
        end
    end
    return out
end

-- Chests are read last, with no yield after them, so an opening during the capture shows as is_open (lost mode).
function level.capture(ps, ctx)
    local s = Managers.state
    local em, us, difficulty, circumstance = s.extension, s.unit_spawner, s.difficulty, s.circumstance
    local havoc, tpl = difficulty:get_parsed_havoc_data(), circumstance:template()
    local cap = { seed = em:system("component_system"):get_level_seed(), mission = s.mission:mission_name(),
        challenge = difficulty:get_initial_challenge(), circumstance = circumstance:circumstance_name() or "default",
        pool = names_only(ps:_fetch_settings()), ratios = ps._min_chest_spawner_ratios or EMPTY, sp = {}, floor = {}, chests = {}, open = {} }
    cap.theme = havoc and havoc.theme ~= nil and havoc.theme ~= "" and havoc.theme or tpl and tpl.theme_tag or "default"
    cap.tail_key = cap.circumstance .. "|" .. tostring(cap.challenge)
    for unit, ext in pairs(ps:unit_to_extension_map()) do
        local x, y, z = at(unit)
        local pct = ext:percentage_through_level() or -1
        local sp = { li = us:level_index(unit), pct = pct, pk = string.format("%.17g", pct), chest = ext:is_chest(),
            x = x, y = y, z = z, comps = {} }
        for i, c in ipairs(ext._components) do
            local items = c.spawnable_pickups
            local comp = { dt = c.distribution_type, all = items == "all", set = {}, list = {} }
            for j, name in ipairs(type(items) == "table" and items or EMPTY) do comp.set[name], comp.list[j] = true, name end
            sp.comps[i] = comp
        end
        cap.sp[#cap.sp + 1] = sp
        if #cap.sp % 32 == 0 then ctx.budget() end
    end
    cap.build, cap.units = level.build(), level.unit_counts(us, ctx)
    -- A pocketable a player swapped or dropped lies on the floor like a placed one (Pocketable.equip_pocketable,
    -- pocketable.lua:105-115, spawns it where the taken one lay), so it would refuse the true replay. Pocketables of a
    -- slot count only while nobody holds one and the team is as it lands (a late join or a played mission is not).
    local team = level.team({})
    local played = math.abs(team[2]) + team[3] + team[4] + team[5] > 1e-4
    local held = { slot_pocketable = played or team[6] < team[1], slot_pocketable_small = played or team[7] < team[1] }
    for unit in pairs(em:get_entities("PickupAnimationExtension")) do
        local name = Unit.has_data(unit, "pickup_type") and Unit.get_data(unit, "pickup_type")
        local settings = name and Pickups.by_name[name]
        if name and not (settings and held[settings.inventory_slot_name]) then
            local x, y, z = at(unit)
            cap.floor[#cap.floor + 1] = { name = name, x = x, y = y, z = z }
        end
    end
    ctx.budget()
    cap.chest_index = {}
    for unit, ext in pairs(em:system("chest_system"):unit_to_extension_map()) do
        local x, y, z = at(unit)
        local li = us:level_index(unit)
        cap.chest_index[unit] = li
        cap.chests[#cap.chests + 1] = { li = li, unit = unit, x = x, y = y, z = z }
        cap.open[li] = ext:is_open() or nil
    end
    return cap
end

-- The 7 sums get_rubberband_pickup reads (pickup_system.lua:387-421) into out: { n, ammo, grenades, health,
-- permanent, pocket, pocket_small }. Ammo sums the slots itself: Ammo.current_total_percentage needs the visual
-- loadout, which a husk lacks.
function level.team(out)
    local n, ammo, grenades, health, permanent, pocket, small = 0, 0, 0, 0, 0, 0, 0
    for _, player in pairs(Managers.player:players()) do
        local unit = player.player_unit
        local data = unit and ScriptUnit.has_extension(unit, "unit_data_system")
        if data then
            local reserve, most = 0, 0
            for i = 1, #AMMO_SLOTS do
                local slot = data:read_component(AMMO_SLOTS[i])
                if slot then
                    reserve, most = reserve + (slot.current_ammunition_reserve or 0), most + (slot.max_ammunition_reserve or 0)
                end
            end
            local ability, g = ScriptUnit.has_extension(unit, "ability_system"), 1
            if ability and ability:ability_is_equipped("grenade_ability") then
                local m = ability:max_ability_charges("grenade_ability")
                if m > 0 then g = ability:remaining_ability_charges("grenade_ability") / m end
            end
            local inventory = data:read_component("inventory")
            n, ammo, grenades = n + 1, ammo + 1 - (most > 0 and reserve / most or 1), grenades + 1 - g
            health = health + 1 - Health.current_health_percent(unit)
            permanent = permanent + Health.permanent_damage_taken_percent(unit)
            pocket = pocket + (inventory.slot_pocketable == "not_equipped" and 1 or 0)
            small = small + (inventory.slot_pocketable_small == "not_equipped" and 1 or 0)
        end
    end
    out[1], out[2], out[3], out[4], out[5], out[6], out[7] = n, ammo, grenades, health, permanent, pocket, small
    return out
end

local function pair_sets(walk)
    local out = {}
    for set, text in pairs(walk) do
        out[set] = {}
        for pair in text:gmatch("%S+") do out[set][pair] = true end
    end
    return out
end

-- The spawners the server spreads its pickups over and this client does not have (a level's absent[theme], from the
-- tools' absent.py: The Orthus Offensive's chests of guaranteed forge material near its end, which a client does not
-- always have while the server populates them every time), each as "li|pct|chest|x,y,z|dt:item+item;...".
-- Those the capture lacks are added to cap.sp, once, so the replay places their items and the tie orders count their
-- keys; they are not in cap.chests, so no row is drawn for them.
local function add_absent(cap, lines)
    if #lines == 0 then return end
    local have = {}
    for _, s in ipairs(cap.sp) do have[s.li] = true end
    for _, line in ipairs(lines) do
        local li, pk, chest, x, y, z, comps = line:match("^(%d+)|([^|]*)|([01])|([^,|]*),([^,|]*),([^,|]*)|(.*)$")
        li = tonumber(li)
        if li and not have[li] then
            local sp = { li = li, pct = tonumber(pk), pk = pk, chest = chest == "1", x = tonumber(x), y = tonumber(y),
                z = tonumber(z), comps = {}, absent = true }
            for c in comps:gmatch("[^;]+") do
                local dt, items = c:match("^([^:]*):(.*)$")
                local comp = { dt = dt, all = items == "all", set = {}, list = {} }
                for name in (comp.all and "" or items):gmatch("[^+]+") do comp.set[name], comp.list[#comp.list + 1] = true, name end
                sp.comps[#sp.comps + 1] = comp
            end
            cap.sp[#cap.sp + 1] = sp
        end
    end
end

-- I2 from the shipped data: the theme's tie groups, settled edges by key, tails; orders as pair sets.
-- learned: the orders this build's own landings taught (learn.orders), tried first; compute: ties.compute. When the
-- level's units are not those its tie orders were learned with (lv.units[theme] = { total, main, start less the
-- nested count }), a game build changed the level and its learned orders are another start's: they are computed
-- again under the same distance above the new nested count, as likely (L.recomputed).
function level.tables(cap, data, learned, compute)
    local make = data.levels[cap.mission]
    local lv = make and make() or EMPTY
    add_absent(cap, lv.absent and lv.absent[cap.theme] or EMPTY)
    local L, p, e = { ties = lv.ties and lv.ties[cap.theme] or {}, edges = {}, tails = lv.tails or {} }, lv.p, lv.edges
    local u, n = lv.units and lv.units[cap.theme], cap.units
    if compute and u and n and (u[1] ~= n.total or u[2] ~= n.main) then
        L.ties, L.recomputed = compute(cap, n.total - n.main + u[3], n.runs), true
    end
    for i = 1, p and e and #e or 0, 4 do L.edges[p[e[i]] .. ":" .. p[e[i + 1]] .. ":" .. e[i + 2]] = e[i + 3] == 1 end
    -- The current build's orders in the hash part, earlier builds' walks in the array part: the replay tries them in
    -- turn when the first leave no candidate (replay.lua, run). Orders this build taught go first.
    local orders, list = pair_sets(data.orders), {}
    for i, walk in ipairs(data.older or EMPTY) do list[i] = pair_sets(walk) end
    if learned then
        table.insert(list, 1, orders)
        orders = learned
    end
    for i = 1, #list do orders[i] = list[i] end
    return L, orders
end

-- Server mode (tracker.server): the live stream state, and each closed chest's reserved items copied into snap.res.
-- The pool tables are passed as they are; tracker.server copies their numbers at once and writes none.
function level.server_snapshot(ps, cap, snap)
    local map = Managers.state.extension:system("chest_system"):unit_to_extension_map()
    snap.seed, snap.free, snap.pool = ps._seed, ps._rubberband_free_spots, ps._rubberband_pool
    snap.start, snap.remaining = ps._rubberband_pool_start_count, ps._rubberband_pool_remaining
    snap.special, snap.res = ps._rubberband_pool_special_spawned, snap.res or {}
    for _, chest in ipairs(cap.chests) do
        local ext, res = map[chest.unit], snap.res[chest.li] or {}
        for i in pairs(res) do res[i] = nil end
        for i, name in pairs(ext and ext._containing_pickups or EMPTY) do res[i] = name end
        snap.res[chest.li] = res
    end
    return snap
end

return level

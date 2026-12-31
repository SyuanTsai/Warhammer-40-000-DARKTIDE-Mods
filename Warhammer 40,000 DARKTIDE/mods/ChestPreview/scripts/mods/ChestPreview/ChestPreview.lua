---@class ChestPreviewMod: DMFMod
local mod = get_mod("ChestPreview")

local ROOT = "ChestPreview/scripts/mods/ChestPreview/"
local VERSION = "1.2.0"
local BUDGET_MS, TEAM_PERIOD, NEAR = 1.0, 0.25, 3 * 3

-- io_dofile logs a load error and returns false (DMF core/io.lua), which would surface later as "attempt to call".
local function load(path)
    return mod:io_dofile(ROOT .. path) or error("ChestPreview: failed to load " .. path)
end

local PickupSettings = require("scripts/settings/pickup/pickup_settings")
local level, replay, tracker = load("modules/level"), load("modules/replay"), load("modules/tracker")
local ties, learn = load("modules/ties"), load("modules/learn")
local rows, display = load("modules/rows")(tracker), load("modules/display")()
local data = mod:io_dofile(ROOT .. "ChestPreview_tables")
if not data or data.v ~= 2 then
    mod:error("ChestPreview: the prediction tables did not load; chests get no rows")
    data = nil
end

-- The checkbox that shows each item, by icon index (rows.ITEMS order). DMF sets every option's default before this file
-- runs (dmf_mod_manager.lua:121-125, core/options.lua:716-721) and calls on_setting_changed from Mod Options
-- (mod_options.lua:128, :222).
local SHOW = { "show_medical", "show_ammo_crates", "show_stimms", "show_stimms", "show_stimms", "show_grenades",
    "show_corruption", "show_ammo", "show_ammo", "show_diamantine", "show_diamantine", "show_plasteel", "show_plasteel" }

local function configure()
    local hidden = {}
    for k, id in ipairs(SHOW) do hidden[k] = mod:get(id) == false end
    display.configure(hidden, mod:get("marker_scale") / 100, mod:get("max_distance"))
end
mod.on_setting_changed = configure
configure()

-- One mission's state, dropped whole: nothing refers to systems, units or marker ids across missions.
local M = nil ---@type any

-- Optional DMF integration (ChestPreview-API.md). The caller owns its snapshot and decides what to draw.
mod.chest_contents_api_version = 1
function mod:get_chest_contents(unit, out)
    if not M or M.off or not M.cap or not self:is_enabled() then return nil end
    local li = M.cap.chest_index[unit]
    local row = li and M.rows[li]
    if not row or not ALIVE or not ALIVE[unit] then return nil end
    return rows.contents(row, M.gen, out)
end

local ctx = { next_random = math.next_random, shuffle = table.shuffle, selector = PickupSettings.pickup_selector,
    pool_value = PickupSettings.pickup_pool_value, rb = PickupSettings.rubberband, perms = tracker.perms }

-- Called inside the worker only: hands the rest of the work to the next frame once this one has had its share.
function ctx.budget()
    if Application.time_since_query(M.t0) >= BUDGET_MS then coroutine.yield() end
end

function ctx.log(reason)
    mod:info("ChestPreview: %s, no rows this mission", reason)
end

-- Every closed chest, or with only_rolling those whose row rolls; a row with no player unit to read is kept.
local function sweep(only_rolling)
    local T, team = M.T, level.team(M.row_team)
    if T.server then tracker.server(M.cap, level.server_snapshot(M.ps, M.cap, M.snap), data.calib, ctx, T) end
    if team[1] == 0 then return end
    for _, chest in ipairs(M.cap.chests) do
        local li, row = chest.li, M.rows[chest.li]
        if not (M.taken[li] or M.cap.open[li]) and (not only_rolling or row and row.rolls) then
            M.rows[li] = rows.predict(T, li, team, M.gen, row or {})
            display.set_row(chest, M.rows[li])
            ctx.budget()
        end
    end
end

local function work()
    ctx.guaranteed = M.ps.get_guaranteed_pickup
    local cap = level.capture(M.ps, ctx)
    M.cap, M.server = cap, level.is_server()
    display.package_load()
    if M.server then
        M.T = tracker.server(cap, level.server_snapshot(M.ps, cap, M.snap), data.calib, ctx)
    else
        -- A game build the data file was not learned on: this player's own landings teach and confirm it (learn.lua).
        local state = learn.unknown(data, cap.build) and learn.state(mod:get("learned"), cap.build) or nil
        local L, orders = level.tables(cap, data, state and learn.orders(state), ties.compute)
        if L.recomputed then mod:info("ChestPreview: this level's units changed since the tables were learned; its tie orders are computed again") end
        local result = replay.run(cap, L, orders, ctx)
        if state and learn.after(state, result) then mod:set("learned", learn.pack(state)) end
        if result.capped then M.off = true return end
        if not result.cands[1] then ctx.log("no candidate") M.off = true return end
        M.T = tracker.new(cap, result, L, data.calib, ctx)
        if state and not learn.confirmed(state) then
            M.T.unconfirmed = true
            mod:info("ChestPreview: game build %s is newer than the prediction tables (%s); rows show as likely until %d landings confirm it (%d so far)",
                cap.build, data.build, learn.NEED, state.confirm)
        end
    end
    M.dirty = "all"
    while true do
        local job = table.remove(M.inbox, 1)
        if job then
            tracker.observe(M.T, job.li, job.items, job.team or M.now)
            M.dirty = "all"
        elseif M.dirty then
            local only = M.dirty == "rolling"
            M.dirty = nil
            sweep(only)
        else
            M.idle = true
            coroutine.yield()
            M.idle = false
        end
    end
end

local function changed(a, b)
    for i = 1, 7 do if math.abs(a[i] - b[i]) > 1e-4 then return true end end
    return false
end

-- Installed only while the mod is enabled; DMF calls update for disabled mods too.
local function update(dt)
    local ps = data and level.pickup_system()
    if M and M.ps ~= ps then
        display.clear()
        M = nil
    end
    if not ps then return end
    M = M or { ps = ps, tick = 0, gen = 0, clock = 0, spawns = {}, queue = {}, inbox = {}, taken = {}, rows = {},
        snap = {}, now = { 0, 0, 0, 0, 0, 0, 0 }, row_team = { 0, 0, 0, 0, 0, 0, 0 } }
    M.tick = M.tick + 1
    display.tick(M.gen)
    if M.off then return end
    if not M.co then
        local ready = level.ready()
        if ready == "off" then M.off = true return end
        -- One more update after the gate, so commit_and_remove_pending_units has registered every husk.
        if not (ready and M.armed) then M.armed = ready return end
        M.co = coroutine.create(work)
    end
    -- Openings stamped before this tick, in hook order, each with the spawns of its own tick at its chest.
    local queue, spawns = M.queue, M.spawns
    for i = 1, #queue do
        local entry, items = queue[i], {}
        for _, s in ipairs(spawns) do
            if s.li == entry.li and s.tick == entry.tick then items[#items + 1] = s.name end
        end
        M.inbox[#M.inbox + 1], queue[i] = { li = entry.li, items = items, team = entry.team }, nil
    end
    for i = #spawns, 1, -1 do spawns[i] = nil end
    M.clock = M.clock + dt
    if M.T and M.clock >= TEAM_PERIOD then
        M.clock = 0
        if level.team(M.now)[1] > 0 and changed(M.now, M.row_team) then M.dirty = M.dirty or "rolling" end
    end
    if not M.idle or M.inbox[1] or M.dirty then
        M.t0 = Application.query_performance_counter()
        local ok, err = coroutine.resume(M.co)
        if not ok then
            mod:error("ChestPreview stopped for this mission: %s", debug.traceback(M.co, err))
            display.clear()
            M.off, M.co = true, nil
        end
    end
end

local function spawned(_, _, unit)
    if not (M and M.cap and not M.off and not M.server) then return end
    local p, best, best_d = Unit.world_position(unit, 1), nil, NEAR
    for _, c in ipairs(M.cap.chests) do
        local dx, dy, dz = c.x - p.x, c.y - p.y, c.z - p.z
        local d = dx * dx + dy * dy + dz * dz
        if d < best_d then best, best_d = c.li, d end
    end
    if best then M.spawns[#M.spawns + 1] = { li = best, tick = M.tick, name = Unit.get_data(unit, "pickup_type") } end
end

local function state_set(self, state)
    if state ~= "opened" or not (M and M.cap and not M.off) then return end
    local li = Managers.state.unit_spawner:level_index(self._unit)
    if not li or M.taken[li] or M.cap.open[li] then return end
    M.taken[li], M.rows[li], M.gen = true, nil, M.gen + 1
    display.remove(li)
    if M.server then M.dirty = M.dirty or "rolling" return end
    local entry = { li = li, tick = M.tick }
    M.queue[#M.queue + 1] = entry
    -- Queued first: should the team read fail, DMF logs it and the take-in uses the last periodic team.
    entry.team = level.team({})
end

-- DMF runs a hook_require callback again whenever the file is required later; hook each class once.
local hooked = setmetatable({}, { __mode = "k" })
local function hook_once(path, method, handler)
    mod:hook_require(path, function(class)
        if hooked[class] then return end
        hooked[class] = true
        mod:hook_safe(class, method, handler)
    end)
end

hook_once("scripts/extension_systems/pickup_animation/pickup_animation_extension", "init", spawned)
hook_once("scripts/extension_systems/chest/chest_extension", "set_current_state", state_set)
mod:info("ChestPreview %s loaded", VERSION)

function mod.on_game_state_changed(status, state_name)
    if status == "exit" and state_name == "StateGameplay" then
        display.forget()
        M = nil
    end
end

function mod.on_enabled()
    mod.update = update
end

local function shut_down()
    mod.update = nil
    display.clear()
    display.package_release()
    M = nil
end

mod.on_disabled, mod.on_unload = shut_down, shut_down

-- File: uptime/scripts/mods/uptime/tracking/uptime_grudge_tracking.lua
local mod = get_mod("uptime"); if not mod then return end

local BuffTemplates = mod:original_require("scripts/settings/buff/buff_templates")
local GrudgeSettings = mod:original_require("scripts/settings/boss/grudge_marks/grudge_marks_settings")
local GrudgeUtils = mod:original_require("scripts/settings/boss/grudge_marks/grudge_marks_utils")
local AttackSettings = mod:original_require("scripts/settings/damage/attack_settings")
local BuffSettings = mod:original_require("scripts/settings/buff/buff_settings")
local results = AttackSettings.attack_results
local ON_DAMAGE = BuffSettings.proc_events.on_minion_damage_taken

local FLESH = "grudge_mark_shared_flesh"
local SACRIFICER = "grudge_mark_sacrificial_link"
local PULSE = "grudge_mark_sacrificial_link_pulse"
local GIB = "grudge_mark_sacrificial_link_gib"
local REDIRECT_MATCH_WINDOW = 0.5
local MAX_PENDING_HITS = 64
local weak_keys = { __mode = "k" }

local function factor(name)
    local settings = GrudgeSettings.buffs[name]
    local multiplier = settings and settings.damage_taken_multiplier
    return multiplier and multiplier > 0 and (1 / multiplier - 1) or 0
end

local flesh_factor, sacrifice_factor = factor(FLESH), factor(SACRIFICER)
local links = setmetatable({}, weak_keys)
local sacrifice_settings = GrudgeSettings.buffs[SACRIFICER]
local sacrifice_radius_sq = sacrifice_settings.radius * sacrifice_settings.radius
local sacrifice_height = sacrifice_settings.max_height_difference
local pending = setmetatable({}, weak_keys)
local marks = setmetatable({}, weak_keys)
local sacrificers = setmetatable({}, weak_keys)
local gib_hints = setmetatable({}, weak_keys)
local recent_redirects = setmetatable({}, weak_keys)
local event_sources = setmetatable({}, weak_keys)
local proc_source, direct_target, damage_source
local mark_entry

function mod.reset_grudge_tracking()
    table.clear(links)
    table.clear(pending)
    table.clear(marks)
    table.clear(sacrificers)
    table.clear(gib_hints)
    table.clear(recent_redirects)
    table.clear(event_sources)
    proc_source, direct_target, damage_source = nil, nil, nil
end

-- Damage.deal_damage queues on_minion_damage_taken for later processing.
-- Store the source against the exact param table, not against the victim or
-- a timestamp. Both marks can consume it, and the game reuses param tables.
function mod.grudge_begin_host_damage(unit, acc_id, profile, attack_type, companion)
    local previous = damage_source
    local entry = mark_entry(unit)
    -- Marks are static and cached. Do not allocate a provenance record for
    -- ordinary boss hits that cannot generate either redirect proc.
    if entry and (entry[FLESH] or entry[SACRIFICER]) then
        damage_source = { unit = unit, acc_id = acc_id, profile = profile, attack_type = attack_type, companion = companion }
    else
        damage_source = nil
    end
    return previous
end

function mod.grudge_end_host_damage(previous)
    if damage_source then damage_source.unit = nil end
    damage_source = previous
end

function mod.grudge_capture_host_event(self, event, params)
    if event ~= ON_DAMAGE or not params then return end
    local source = damage_source
    if source and source.unit == params.attacked_unit then
        event_sources[params] = source
    else
        -- Clear any old entry when the engine recycles this param table.
        event_sources[params] = nil
    end
end

-- Host: retain the source attack's metadata only while the vanilla redirect
-- proc and direct-damage helper run. Credit the actual Damage.deal_damage
-- return in the central hook; do not invent a second attack report.
local function hook_redirect(name)
    local template = BuffTemplates[name]
    if not template or type(template.proc_func) ~= "function" then return end
    mod:hook(template, "proc_func", function(func, params, data, context, ...)
        if not mod.scoreboard_observing() or not context.is_server then
            return func(params, data, context, ...)
        end
        local source = event_sources[params]
        if not source then
            local owner = params.attacking_unit_owner_unit or params.attacking_unit
            local acc_id, companion = mod.scoreboard_damage_owner(params.attacked_unit, owner,
                params.attacking_unit, params.damage_profile_name, params.attack_type)
            source = { acc_id = acc_id, profile = params.damage_profile_name or "", attack_type = params.attack_type, companion = companion }
        end
        local previous = proc_source
        proc_source = source
        func(params, data, context, ...)
        proc_source = previous
    end)
end

hook_redirect(FLESH)
hook_redirect(SACRIFICER)

mod:hook(GrudgeUtils, "deal_direct_minion_damage", function(func, unit, amount, attacker, ...)
    if not proc_source then return func(unit, amount, attacker, ...) end
    local previous = direct_target
    direct_target = unit
    func(unit, amount, attacker, ...)
    direct_target = previous
end)

function mod.grudge_host_source(unit)
    if proc_source and direct_target == unit then
        return true, proc_source.acc_id, proc_source.profile, proc_source.attack_type, proc_source.companion
    end
    return false
end

mark_entry = function(unit)
    local entry = marks[unit]
    if not entry or not entry.scanned then
        local extension = ScriptUnit.has_extension(unit, "buff_system")
        if not extension then return entry end
        if not entry then entry = {}; marks[unit] = entry end
        local stacking = extension._stacking_buffs
        if stacking then
            entry[FLESH] = entry[FLESH] or stacking[FLESH]
            entry[SACRIFICER] = entry[SACRIFICER] or stacking[SACRIFICER]
        end
        if not entry[FLESH] or not entry[SACRIFICER] then
            local buffs = extension._buffs
            for i = 1, buffs and #buffs or 0 do
                local buff = buffs[i]
                local name = buff:template_name()
                if (name == FLESH or name == SACRIFICER) and not entry[name] then entry[name] = buff end
                if entry[FLESH] and entry[SACRIFICER] then break end
            end
        end
        entry.scanned = true
        if entry[SACRIFICER] then sacrificers[unit] = true end
    end
    return entry
end

local function recent(entry, now)
    return entry and now >= entry.t and now - entry.t <= REDIRECT_MATCH_WINDOW
end

local function credit_sacrifice(boss, target, acc_id, profile, attack_type, amount, now, companion)
    mod.scoreboard_credit_redirect(acc_id, target, profile, attack_type, amount, now, companion)
    local last = recent_redirects[boss]
    if last then last.unit, last.t = target, now
    else recent_redirects[boss] = { unit = target, t = now } end
    gib_hints[boss] = nil
end

-- A bounded reusable ring: expire the oldest records without shifting the
-- whole queue. Discard future entries if the gameplay clock moves backwards.
-- Keep individual events (never aggregate them) for unique-gib recovery.
local function queue_index(head, offset)
    local index = head + offset
    return index > MAX_PENDING_HITS and index - MAX_PENDING_HITS or index
end

local function prune_pending(queue, now)
    local head, count = queue.head, queue.count
    while count > 0 and queue[queue_index(head, count - 1)].t > now do
        count = count - 1
    end
    while count > 0 and not recent(queue[head], now) do
        head = queue_index(head, 1)
        count = count - 1
    end
    queue.head, queue.count = head, count
end

local function clear_pending(boss)
    local queue = pending[boss]
    if queue then queue.head, queue.count = 1, 0 end
end

local function resolve_pending(boss, target, now)
    local queue = pending[boss]
    if not queue then return end
    prune_pending(queue, now)
    local head, count = queue.head, queue.count
    queue.head, queue.count = 1, 0
    if not target or not ALIVE[target] then return end
    for i = 0, count - 1 do
        local entry = queue[queue_index(head, i)]
        credit_sacrifice(boss, target, entry.acc_id, entry.profile, entry.attack_type, entry.amount, now, entry.companion)
    end
end

local function enqueue(boss, acc_id, profile, attack_type, amount, now, companion)
    local queue = pending[boss]
    if not queue then
        queue = { head = 1, count = 0 }
        pending[boss] = queue
    end
    prune_pending(queue, now)
    if queue.count >= MAX_PENDING_HITS then return end
    local index = queue_index(queue.head, queue.count)
    local entry = queue[index]
    if entry then
        entry.acc_id, entry.profile, entry.attack_type = acc_id, profile, attack_type
        entry.amount, entry.t, entry.companion = amount, now, companion
    else
        queue[index] = { acc_id = acc_id, profile = profile, attack_type = attack_type, amount = amount, t = now, companion = companion }
    end
    queue.count = queue.count + 1
end

-- Gib notifications can arrive in network_receive_function before the
-- PositionLookupManager refreshes its temporary Vector3 values. Read a fresh
-- root position and immediately extract numbers; never dereference old vectors.
local function current_position_components(unit)
    if not Unit.alive(unit) then return nil end
    local position = Unit.world_position(unit, 1)
    if position and Vector3.is_valid(position) then
        return Vector3.to_elements(position)
    end
end

-- A gib has no owner identifying the boss. Rule out other active Sacrificers
-- using the same radius and height as the vanilla target selection. Missing
-- positions count as uncertainty, not evidence to eliminate a boss.
local function gib_source(target)
    if not ALIVE or not target or not ALIVE[target] then return nil end
    local tx, ty, tz = current_position_components(target)
    if tx == nil then return nil end
    local breed = mod.scoreboard_breed(target)
    if not breed or breed.is_boss then return nil end
    local state = Managers.state
    local extension = state and state.extension
    local sides = extension and extension:system("side_system")
    local boss_system = extension and extension:system("boss_system")
    -- First-use discovery also covers bosses already spawned when tracking
    -- starts, or newly registered bosses whose buff event was missed.
    -- Only inspect unscanned entries; the second pass is Sacrificers only.
    if boss_system then
        for boss in pairs(boss_system:unit_to_extension_map()) do
            local entry = marks[boss]
            if ALIVE[boss] and (not entry or not entry.scanned) then mark_entry(boss) end
        end
    end
    local matched
    for boss in pairs(sacrificers) do
        if ALIVE[boss] and boss ~= target
            and (not sides or sides:is_ally(boss, target)) then
            local bx, by, bz = current_position_components(boss)
            if bx == nil then return nil end
            local dx, dy, dz = tx - bx, ty - by, tz - bz
            if dx * dx + dy * dy <= sacrifice_radius_sq and math.abs(dz) <= sacrifice_height then
                if matched then return nil end
                matched = boss
            end
        end
    end
    return matched
end

local function could_gib(target, amount)
    local health = ScriptUnit.has_extension(target, "health_system")
    return health and amount >= health:current_health()
end

local function on_gib(target, now)
    local boss = gib_source(target)
    if not boss then return end
    local queue = pending[boss]
    if queue then prune_pending(queue, now) end
    -- No fan-out of a killing recipient across uncertain attacks.
    if queue and queue.count > 1 then return end
    local single = queue and queue.count == 1 and queue[queue.head]
    if single then
        if could_gib(target, single.amount) then
            clear_pending(boss)
            credit_sacrifice(boss, target, single.acc_id, single.profile, single.attack_type, single.amount, now, single.companion)
        end
    else
        local last = recent_redirects[boss]
        if recent(last, now) and last.unit == target then return end
        -- RPCs can precede the attack report. Remember one killing recipient
        -- briefly, but consume it at most once and recheck uniqueness.
        local hint = gib_hints[boss]
        if hint then hint.unit, hint.t = target, now
        else gib_hints[boss] = { unit = target, t = now } end
    end
end

function mod.grudge_tracks_mark(name)
    return name == FLESH or name == SACRIFICER
end

function mod.grudge_tracks_template(name)
    return name == PULSE or name == GIB or name == FLESH or name == SACRIFICER
end

function mod.grudge_buff_added(unit, instance, name)
    if name == FLESH or name == SACRIFICER then
        -- Track every observed mark, not only bosses already attacked.
        local entry = marks[unit]
        if not entry then entry = {}; marks[unit] = entry end
        entry[name] = instance
        if name == SACRIFICER then sacrificers[unit] = true end
        return
    end
    if mod.scoreboard_is_server() then return end
    local now = mod:now()
    if name == PULSE then
        local context = instance:template_context()
        local target = context and context.owner_unit
        if target and type(target) == "userdata" and ALIVE[target] then
            local old = links[unit]
            local changed_target = old and old.unit ~= target
            if old then old.unit, old.t = target, now
            else links[unit] = { unit = target, t = now } end
            local hint = gib_hints[unit]
            if hint and hint.unit ~= target then gib_hints[unit] = nil end
            -- If the link switched, reports queued against the previous
            -- link cannot safely be assigned to the new one.
            if changed_target then clear_pending(unit) else resolve_pending(unit, target, now) end
        end
    else
        on_gib(unit, now)
    end
end

function mod.grudge_buff_removed(unit, instance, name)
    local entry = marks[unit]
    if entry and entry[name] == instance then entry[name] = nil end
    if name == SACRIFICER then
        if not entry or not entry[SACRIFICER] then sacrificers[unit] = nil end
        links[unit], pending[unit], gib_hints[unit], recent_redirects[unit] = nil, nil, nil, nil
    end
end

local function capped_damage(unit, breed, damage)
    local cap = breed and breed.clamp_health_percent_damage
    if cap then
        local health = ScriptUnit.has_extension(unit, "health_system")
        if not health then return nil end
        return math.min(damage, health:max_health() * cap)
    end
    return damage
end

local function redirect_sacrifice(boss, acc_id, profile, attack_type, damage, now, companion)
    local amount = damage * sacrifice_factor
    if amount <= 0 then return end
    local hint = gib_hints[boss]
    local recent_hint = recent(hint, now)
    if recent_hint and ALIVE[hint.unit] and could_gib(hint.unit, amount)
        and gib_source(hint.unit) == boss then
        credit_sacrifice(boss, hint.unit, acc_id, profile, attack_type, amount, now, companion)
        return
    elseif hint and not recent_hint then
        gib_hints[boss] = nil
    end
    local link = links[boss]
    if recent(link, now) and ALIVE[link.unit] then
        credit_sacrifice(boss, link.unit, acc_id, profile, attack_type, amount, now, companion)
    else
        enqueue(boss, acc_id, profile, attack_type, amount, now, companion)
    end
end

function mod.grudge_client_attack(acc_id, boss, breed, profile, attack_type, damage, result, now, companion)
    if (result ~= results.damaged and result ~= results.died and result ~= results.shield_absorbed)
        or damage <= 0 then return end
    local entry = mark_entry(boss)
    if not entry then return end
    local flesh, sacrifice = entry[FLESH], entry[SACRIFICER]
    if not flesh and not sacrifice then return end
    damage = capped_damage(boss, breed, damage)
    if not damage or damage <= 0 then return end
    if flesh then
        local data = flesh._template_data
        local linked_boss_unit = data and data.has_partner and data.partner_cache and data.partner_cache.unit
        if linked_boss_unit and linked_boss_unit ~= boss and ALIVE[linked_boss_unit] then
            local amount = damage * flesh_factor
            local effective_damage = mod.scoreboard_credit_redirect(acc_id, linked_boss_unit, profile, attack_type, amount, now, companion)
            -- Flesh-Bound cannot bounce back to the original twin, but the
            -- recipient's own Sacrificer proc can redirect the hit again.
            if effective_damage and effective_damage > 0 then
                local partner_marks = mark_entry(linked_boss_unit)
                if partner_marks and partner_marks[SACRIFICER] then
                    local linked_boss_breed = mod.scoreboard_breed(linked_boss_unit)
                    local input = linked_boss_breed and capped_damage(linked_boss_unit, linked_boss_breed, amount)
                    if input then redirect_sacrifice(linked_boss_unit, acc_id, profile, attack_type, input, now, companion) end
                end
            end
        end
    end
    if sacrifice then
        redirect_sacrifice(boss, acc_id, profile, attack_type, damage, now, companion)
    end
end

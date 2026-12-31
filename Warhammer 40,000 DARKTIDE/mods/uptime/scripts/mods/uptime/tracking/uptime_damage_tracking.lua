-- File: uptime/scripts/mods/uptime/tracking/uptime_damage_tracking.lua
local mod = get_mod("uptime"); if not mod then return end

local damage_categories = mod:io_dofile("uptime/scripts/mods/uptime/libs/damage_categories")
local Breed = mod:original_require("scripts/utilities/breed")
local Damage = mod:original_require("scripts/utilities/attack/damage")
local InteractionSettings = mod:original_require("scripts/settings/interaction/interaction_settings")
local AttackSettings = mod:original_require("scripts/settings/damage/attack_settings")
local AssistSettings = mod:original_require("scripts/settings/character_state/character_state_assist_settings")

local math_max, math_min, math_abs = math.max, math.min, math.abs
local weak_keys = { __mode = "k" }
local attack_results = AttackSettings.attack_results
local buff_attack = AttackSettings.attack_types.buff
local HEALTH_RESYNC_INTERVAL = 1
local ASSIST_DURATION_EPSILON = 0.02
local ASSIST_STATE_RECOVERY = { knocked_down = "walking", hogtied = "walking", netted = "walking", ledge_hanging = "ledge_hanging_pull_up" }
local ASSIST_INTERACTIONS = { pull_up = "ledge_hanging", remove_net = "netted", revive = "knocked_down", rescue = "hogtied" }

local damage_tracking = {}
local enemy_health = setmetatable({}, weak_keys)
local player_samples = setmetatable({}, weak_keys)
local assist_episodes = setmetatable({}, weak_keys)
local ritualist_bosses = setmetatable({}, weak_keys)
local departed_owners = setmetatable({}, weak_keys)
local companion_classes = setmetatable({}, weak_keys)

mod.scoreboard_revision = 0

function mod.scoreboard_observing()
    return mod.scoreboard_tracking_enabled() and mod:tracking_in_progress()
end

function mod.scoreboard_is_server()
    local state = Managers.state
    local session = state and state.game_session
    return session and session:is_server() or false
end

local function live_owner(unit)
    if not unit then return nil end
    local player
    if type(unit) == "table" then
        -- A few vanilla talent procs pass a Player instead of a Unit.
        -- Only accept actual Player objects belonging to the player manager.
        local manager = Managers.player
        local players = manager and manager:players()
        if players then
            for _, candidate in pairs(players) do
                if candidate == unit then
                    player = candidate
                    break
                end
            end
        end
    elseif type(unit) == "userdata" then
        local state = Managers.state
        local spawn = state and state.player_unit_spawn
        player = spawn and spawn:owner(unit)
    end
    -- PlayerManager removes ownership after deleting the object.
    return player and not rawget(player, "__deleted") and player or nil
end

-- Resolve the registration once. A live bot also blocks a departed snapshot.
-- Returns human player, disconnected source, registered player, snapshot companion.
function mod.scoreboard_owner_info(unit)
    local registered = live_owner(unit)
    if registered then
        return registered:is_human_controlled() and registered or nil, nil, registered
    end
    local entry = unit and departed_owners[unit]
    if entry then return nil, entry.source, nil, entry.companion end
end

function mod.scoreboard_player_from_unit(unit)
    local player = mod.scoreboard_owner_info(unit)
    return player
end

function mod.scoreboard_departed_owner(unit)
    local entry = unit and departed_owners[unit]
    if entry and not live_owner(unit) then return entry.source, entry.companion end
end

function mod.scoreboard_owner_missing(unit)
    return not live_owner(unit)
end

local function get_p_data(account_id, player)
    local data = damage_tracking[account_id]
    if not data and player then
        data = {
            name = player:name(), archetype = player:archetype_name(),
            melee = 0, ranged = 0, blitz = 0, dot = 0,
            horde = 0, elite = 0, special = 0, boss = 0,
            total = 0, damage_taken = 0, times_assisted = 0,
        }
        damage_tracking[account_id] = data
        mod.scoreboard_revision = mod.scoreboard_revision + 1
    end
    return data
end

local function account_for_human(player)
    local acc_id = player:account_id() or player:name()
    if acc_id then get_p_data(acc_id, player) end
    return acc_id
end

function mod.scoreboard_account_for_player(player)
    if not player or rawget(player, "__deleted") or not player:is_human_controlled() then return nil end
    return account_for_human(player)
end

function mod.scoreboard_account_for_unit(unit)
    local player, disconnected = mod.scoreboard_owner_info(unit)
    return player and account_for_human(player) or disconnected and disconnected.acc_id
end

function mod:get_current_damage_tracking()
    return damage_tracking
end

function mod.scoreboard_breed(unit)
    if not unit or type(unit) ~= "userdata" or not ALIVE[unit] then return nil end
    local extension = ScriptUnit.has_extension(unit, "unit_data_system")
    return extension and extension:breed()
end

-- Cache only successful breed classification; nil means the extension is
-- unavailable (e.g. an incoming spawn RPC). Never use a dead unit's cache.
local function companion_class(unit)
    if not unit or type(unit) ~= "userdata" or not ALIVE[unit] then return nil end
    local cached = companion_classes[unit]
    if cached ~= nil then return cached end
    local breed = mod.scoreboard_breed(unit)
    if breed then
        cached = Breed.is_companion(breed) or false
        companion_classes[unit] = cached
        return cached
    end
end

function mod.scoreboard_is_companion(unit)
    local companion = companion_class(unit)
    if companion ~= nil then return companion end
    local _, snapshot_companion = mod.scoreboard_departed_owner(unit)
    return snapshot_companion
end

-- Buff recovery needs account, companion provenance and real registration.
-- Avoid re-querying the owner when the unit's registration is missing.
function mod.scoreboard_unit_source(unit)
    local player, disconnected, registered, snapshot_companion = mod.scoreboard_owner_info(unit)
    local acc_id = player and account_for_human(player) or disconnected and disconnected.acc_id
    local companion = companion_class(unit)
    if companion == nil then companion = snapshot_companion end
    return acc_id, companion, player, disconnected, registered
end

-- Snapshot only stable facts, before PlayerManager deletes the player and
-- releases ownership of grenades, companions and other still-existing units.
mod:hook("PlayerManager", "remove_player", function(func, self, peer_id, local_player_id, ...)
    if mod.scoreboard_observing() then
        local player = self:player(peer_id, local_player_id)
        local acc_id = mod.scoreboard_account_for_player(player)
        if acc_id then
            local source = mod.dot_departure_snapshot(player)
            mod.invalidate_dot_player(player.player_unit)
            source.acc_id = acc_id
            departed_owners[player] = { source = source, companion = false }
            local player_unit = player.player_unit
            if player_unit then
                departed_owners[player_unit] = { source = source, companion = false }
            end
            for unit in pairs(player.owned_units or {}) do
                -- Only retain the departing player's current registrations.
                if live_owner(unit) == player then
                    departed_owners[unit] = { source = source, companion = companion_class(unit) or false }
                end
            end
        end
    end
    return func(self, peer_id, local_player_id, ...)
end)

mod:hook_safe("PlayerUnitSpawnManager", "assign_unit_ownership", function(self, unit, player, is_player_unit)
    departed_owners[unit] = nil
    companion_classes[unit] = nil
    if is_player_unit then mod.invalidate_dot_player(unit) end
end)

-- Ritualists are ordinary minions unless their replicated chanting target
-- identifies a Hexbound Daemonhost. Cache only a confirmed association.
local function target_category(unit, breed)
    if breed.name == "chaos_mutator_ritualist" then
        local boss = ritualist_bosses[unit]
        if boss then return "boss" end
        local state = Managers.state
        local session_manager = state and state.game_session
        local spawner = state and state.unit_spawner
        local session = session_manager and session_manager:game_session()
        local id = spawner and spawner:game_object_id(unit)
        if session and id and GameSession.game_object_exists(session, id) then
            local boss_unit_id = GameSession.game_object_field(session, id, "level_unit_id")
            if boss_unit_id and spawner:valid_unit_id(boss_unit_id, false) then
                boss = spawner:unit(boss_unit_id, false)
                local boss_breed = mod.scoreboard_breed(boss)
                if boss_breed and boss_breed.name == "chaos_mutator_daemonhost" then
                    ritualist_bosses[unit] = true
                    return "boss"
                end
            end
        end
    end
    return damage_categories.target_category(breed)
end

local function credit_damage(acc_id, unit, breed, profile_name, attack_type, effective_damage, companion)
    if not acc_id or not effective_damage or effective_damage <= 0 then return end
    local data = damage_tracking[acc_id]
    if not data then return end
    data.total = data.total + effective_damage
    local category = damage_categories.damage_category(attack_type, profile_name, companion)
    data[category] = data[category] + effective_damage
    local target = target_category(unit, breed)
    data[target] = data[target] + effective_damage
    mod.scoreboard_revision = mod.scoreboard_revision + 1
end

local function seed_health(unit, extension)
    local health = extension:current_health()
    local max_health = extension:max_health()
    if max_health > 0 then
        enemy_health[unit] = {
            remaining = math_max(health, 0), max_health = max_health,
            first = true, sample_t = 0, replicated = health,
        }
    end
end

-- Attack reports can precede health replication; debit a running balance
-- for every damaging report, including reports without a player owner.
-- Do not assume "died" is authoritative for capped/scripted-death breeds.
local function client_actual_damage(unit, breed, damage, attack_result, now, redirected)
    if damage <= 0 then return 0 end
    local health = enemy_health[unit]
    local extension
    if not health or health.first then
        extension = ScriptUnit.has_extension(unit, "health_system")
        if not health then
            if not extension then return 0 end
            local maximum = extension:max_health()
            local replicated = extension:current_health()
            if maximum <= 0 then return 0 end
            -- An unobserved existing unit may have replicated the hit already.
            -- Never use an unbounded reported killing blow as its initial HP.
            local amount = breed.clamp_health_percent_damage
                and math_min(damage, maximum * breed.clamp_health_percent_damage) or damage
            health = {
                remaining = math_min(maximum, math_max(0, replicated) + amount),
                max_health = maximum, replicated = replicated, sample_t = now,
            }
            enemy_health[unit] = health
        else
            health.first = nil
            if extension then
                local maximum = extension:max_health()
                if maximum > 0 and maximum ~= health.max_health then
                    -- Recheck post-spawn scaling, preserving existing missing HP.
                    health.remaining = math_max(0, math_min(maximum, health.remaining + maximum - health.max_health))
                    health.max_health = maximum
                end
                health.replicated = extension:current_health()
            end
            health.sample_t = now
        end
    end

    local cap = breed.clamp_health_percent_damage
    local capped = cap and math_min(damage, health.max_health * cap) or damage

    -- Reconcile healing conservatively. A repeated replicated value can be
    -- stale; never overwrite the running balance just because it is higher.
    -- The Prophet's unreplicated phase floor cannot be reconstructed exactly.
    local can_heal = breed.is_boss and breed.name ~= "renegade_wizard"
    local exhausted = (attack_result == attack_results.damaged or attack_result == attack_results.shield_absorbed)
        and capped > health.remaining
    if not redirected and (exhausted or can_heal and now - health.sample_t >= HEALTH_RESYNC_INTERVAL) then
        extension = extension or ScriptUnit.has_extension(unit, "health_system")
        if extension then
            local replicated = extension:current_health()
            local maximum = extension:max_health()
            if maximum > 0 then
                if maximum ~= health.max_health then
                    health.remaining = math_max(0, math_min(maximum, health.remaining + maximum - health.max_health))
                    health.max_health = maximum
                end
                if breed.name ~= "renegade_wizard" and replicated > 0
                    and replicated > health.replicated and replicated > health.remaining then
                    -- Observed positive movement is evidence of healing.
                    -- The current report may already be included in replication.
                    health.remaining = math_min(maximum, replicated)
                end
                health.replicated = replicated
            end
        end
        health.sample_t = now
    end

    if cap then damage = math_min(damage, health.max_health * cap) end
    local effective_damage = math_min(damage, health.remaining)
    health.remaining = math_max(0, health.remaining - effective_damage)
    return effective_damage
end

-- Redirects are additional client-side damage events, not synthetic attack
-- reports: they must not enter the combat timer or DoT candidate tracker.
function mod.scoreboard_credit_redirect(acc_id, target, profile_name, attack_type, amount, now, companion)
    local breed = mod.scoreboard_breed(target)
    if not Breed.is_minion(breed) or not amount or amount <= 0 then return end
    local effective_damage = client_actual_damage(target, breed, amount, attack_results.damaged, now, true)
    credit_damage(acc_id, target, breed, profile_name, attack_type, effective_damage, companion)
    return effective_damage
end

-- The two modules are observers; all MinionBuffExtension hooks live here.
mod:io_dofile("uptime/scripts/mods/uptime/tracking/uptime_dot_ownership")
mod:io_dofile("uptime/scripts/mods/uptime/tracking/uptime_grudge_tracking")

function mod.reset_damage_observation()
    table.clear(enemy_health)
    table.clear(player_samples)
    table.clear(assist_episodes)
    table.clear(ritualist_bosses)
    table.clear(departed_owners)
    table.clear(companion_classes)
    mod.reset_dot_ownership()
    mod.reset_grudge_tracking()
    mod.scoreboard_revision = mod.scoreboard_revision + 1
end

function mod:start_damage_tracking()
    damage_tracking = {}
    mod.reset_damage_observation()
end

function mod:end_damage_tracking()
    return damage_tracking
end

mod:hook_safe(CLASS.HuskHealthExtension, "init", function(self, context, unit)
    if mod.scoreboard_observing() and unit then seed_health(unit, self) end
end)

mod:hook_safe(CLASS.MinionBuffExtension, "_on_add_buff", function(self, instance)
    if not mod.scoreboard_observing() then return end
    local name = instance:template_name()
    if mod.dot_tracks_template(name) then
        mod.dot_buff_added(self._unit, instance, name)
    elseif mod.grudge_tracks_template(name) then
        mod.grudge_buff_added(self._unit, instance, name)
    end
end)

mod:hook_safe(CLASS.MinionBuffExtension, "_on_remove_buff", function(self, instance)
    if not mod.scoreboard_observing() then return end
    local name = instance:template_name()
    if mod.dot_tracks_template(name) then
        mod.dot_buff_removed(self._unit, instance, name)
    elseif mod.grudge_tracks_mark(name) then
        mod.grudge_buff_removed(self._unit, instance, name)
    end
end)

-- Keep the exact provenance of a host damage event until its queued vanilla
-- proc events are processed. This also covers two marks consuming one event.
mod:hook_safe(CLASS.MinionBuffExtension, "add_proc_event", mod.grudge_capture_host_event)

-- Resolve ownership and provenance together. On the host the real attacker
-- is available; on clients companion-specific profiles and tracked buff
-- provenance supply the information omitted by replicated attack reports.
function mod.scoreboard_damage_owner(unit, owner, attacker, profile_name, attack_type, owner_checked, player, disconnected_owner, registered, snapshot_companion, known_account)
    if not owner_checked then
        player, disconnected_owner, registered, snapshot_companion = mod.scoreboard_owner_info(owner)
    end
    local acc_id = known_account or player and account_for_human(player) or disconnected_owner and disconnected_owner.acc_id
    attacker = attacker or owner
    local companion
    local missing_owner = not acc_id and (not owner or owner == unit
        or type(owner) == "userdata" and not ALIVE[owner] or type(owner) == "table" and not registered)
    if attacker and (not player or attacker ~= player.player_unit) then
        if attacker == owner then
            companion = companion_class(attacker)
            if companion == nil then companion = snapshot_companion end
        else
            companion = mod.scoreboard_is_companion(attacker)
        end
    end
    if attacker and attacker ~= owner then
        if companion then
            -- The registered companion owner is authoritative if available.
            acc_id = mod.scoreboard_account_for_unit(attacker) or acc_id
        elseif not acc_id and missing_owner then
            acc_id = mod.scoreboard_account_for_unit(attacker)
        end
    end
    if acc_id and companion then return acc_id, true end
    -- Normal attacks and untracked interval profiles cannot have tracked
    -- DoT provenance. No need to enter the recovery path.
    if (attack_type ~= buff_attack and attack_type ~= nil) or not mod.dot_tracks_profile(profile_name) then
        return acc_id, companion
    end
    if acc_id then
        local _, dot_companion = mod.resolve_dot_owner(unit, profile_name, attack_type, nil, acc_id)
        return acc_id, dot_companion
    end
    -- Do not steal damage from a valid explicit non-player owner.
    local dot_aid, dot_companion
    if missing_owner then
        dot_aid, dot_companion = mod.resolve_dot_owner(unit, profile_name, attack_type)
    else
        dot_aid, dot_companion = mod.resolve_dot_owner(unit, profile_name, attack_type, attacker or owner)
    end
    return dot_aid, companion or dot_companion
end

-- Host: the return value is after all health caps, phase floors and overkill.
-- Reports are still observed for combat time, but never credited a second time.
mod:hook(Damage, "deal_damage", function(func, unit, breed, attacker, owner, result, attack_type, profile, ...)
    if not mod.scoreboard_observing() or not Breed.is_minion(breed) or not mod.scoreboard_is_server() then
        return func(unit, breed, attacker, owner, result, attack_type, profile, ...)
    end
    local profile_name = profile and profile.name or ""
    local redirected, acc_id, source_profile, source_type, companion = mod.grudge_host_source(unit)
    local credit_profile, credit_type = profile_name, attack_type
    if redirected then
        credit_profile, credit_type = source_profile, source_type
    else
        acc_id, companion = mod.scoreboard_damage_owner(unit, owner, attacker, profile_name, attack_type)
    end
    local previous
    if breed.is_boss then
        previous = mod.grudge_begin_host_damage(unit, acc_id, credit_profile, credit_type, companion)
    end
    local effective_damage = func(unit, breed, attacker, owner, result, attack_type, profile, ...)
    if breed.is_boss then mod.grudge_end_host_damage(previous) end
    credit_damage(acc_id, unit, breed, credit_profile, credit_type, effective_damage, companion)
    if not redirected and acc_id and effective_damage and effective_damage > 0
        and (attack_type == buff_attack or attack_type == nil) then
        mod.dot_commit(unit, profile_name, attack_type, acc_id)
    end
    return effective_damage
end)

function mod:add_damage_result(profile, unit, attacker, damage, result, attack_type, hit_weakspot)
    if not mod.scoreboard_observing() or not unit then return end
    local breed = mod.scoreboard_breed(unit)
    -- Player damage can only contribute to the victim-based candidate path.
    if not Breed.is_minion(breed) then
        if attacker and Breed.is_player(breed) then mod.dot_note_victim(unit, attacker, damage, result) end
        return
    end
    local profile_name = profile and profile.name or ""
    local player, disconnected_owner, registered, snapshot_companion = mod.scoreboard_owner_info(attacker)
    local candidate_account
    if player or disconnected_owner then
        candidate_account = mod.dot_note_attack(unit, player, profile_name, damage, result, attack_type, hit_weakspot, disconnected_owner)
    end
    if mod.scoreboard_is_server() then return end
    damage = tonumber(damage) or 0
    if damage <= 0 then return end
    local acc_id, companion = mod.scoreboard_damage_owner(unit, attacker, attacker, profile_name, attack_type, true,
        player, disconnected_owner, registered, snapshot_companion, candidate_account)
    local now = breed.is_boss and mod:now() or 0
    local effective_damage = client_actual_damage(unit, breed, damage, result, now)
    credit_damage(acc_id, unit, breed, profile_name, attack_type, effective_damage, companion)
    if acc_id and effective_damage > 0 and (attack_type == buff_attack or attack_type == nil) then
        mod.dot_commit(unit, profile_name, attack_type, acc_id)
    end
    if breed.is_boss and effective_damage > 0 then
        mod.grudge_client_attack(acc_id, unit, breed, profile_name, attack_type, damage, result, now, companion)
    end
end

local function count_assist(acc_id, assist_record)
    if not acc_id or assist_record.counted then return end
    local data = damage_tracking[acc_id]
    if not data then return end
    assist_record.counted = true
    data.times_assisted = data.times_assisted + 1
    mod.scoreboard_revision = mod.scoreboard_revision + 1
end

-- Each help-state episode can be counted only once, regardless of whether
-- the successful interaction or replicated recovery arrives first.
local function update_assist(unit, acc_id, state_name, health_extension, is_husk)
    if not state_name then return end
    local assist_record = assist_episodes[unit]
    if ASSIST_STATE_RECOVERY[state_name] then
        if not assist_record or assist_record.state ~= state_name or assist_record.finished then
            assist_record = { state = state_name, counted = false, finished = false }
            assist_episodes[unit] = assist_record
        end
        if is_husk and not assist_record.forced and not assist_record.counted then
            local session, id = health_extension._game_session, health_extension._game_object_id
            if session and id then
                local duration = GameSession.game_object_field(session, id, "assist_interaction_duration")
                if type(duration) == "number" and math_abs(duration - AssistSettings.force_assist_duration) <= ASSIST_DURATION_EPSILON then
                    assist_record.forced = true
                end
            end
        end
    elseif assist_record and not assist_record.finished then
        if assist_record.forced and ASSIST_STATE_RECOVERY[assist_record.state] == state_name then
            count_assist(acc_id, assist_record)
        end
        assist_record.finished = true
    end
end

local function sample_player(self, unit, is_husk)
    if not mod.scoreboard_observing() then return end
    local player = mod.scoreboard_player_from_unit(unit)
    local acc_id = mod.scoreboard_account_for_player(player)
    if not acc_id then return end
    local current = self._damage
    local sample = player_samples[self]
    if not sample or sample.acc_id ~= acc_id then
        player_samples[self] = { acc_id = acc_id, damage = current }
    elseif current ~= sample.damage then
        local previous = sample.damage
        sample.damage = current
        if previous and current and current > previous then
            local data = damage_tracking[acc_id]
            data.damage_taken = data.damage_taken + current - previous
            mod.scoreboard_revision = mod.scoreboard_revision + 1
        end
    end
    local state = is_husk and self._character_state_read_component or self._character_state_component
    update_assist(unit, acc_id, state and state.state_name, self, is_husk)
end

mod:hook_safe(CLASS.PlayerUnitHealthExtension, "fixed_update", function(self, unit)
    sample_player(self, unit, false)
end)

mod:hook_safe(CLASS.PlayerHuskHealthExtension, "fixed_update", function(self, unit)
    sample_player(self, unit, true)
end)

mod:hook(CLASS.PlayerInteracteeExtension, "stopped", function(func, self, result, ...)
    if mod.scoreboard_observing() and result == InteractionSettings.results.success then
        local help_state = ASSIST_INTERACTIONS[self:interaction_type()]
        if help_state then
            local unit = self._unit
            local acc_id = mod.scoreboard_account_for_unit(unit)
            if acc_id then
                local assist_record = assist_episodes[unit]
                if not assist_record or assist_record.state ~= help_state then
                    assist_record = { state = help_state, counted = false }
                    assist_episodes[unit] = assist_record
                end
                count_assist(acc_id, assist_record)
            end
        end
    end
    return func(self, result, ...)
end)

-- The force flag is consumed inside Assist.update. The confirmed completion
-- is visible on the host, no need to guess who used a talent or ability.
local Assist = mod:original_require("scripts/extension_systems/character_state_machine/character_states/utilities/assist")
mod:hook(Assist, "update", function(func, self, dt, t, ...)
    local forced = mod.scoreboard_observing() and self._is_server
        and self._assisted_state_input_component.force_assist
    local done = func(self, dt, t, ...)
    if forced and done then
        local unit = self._unit
        local acc_id = mod.scoreboard_account_for_unit(unit)
        if acc_id then
            local assist_record = assist_episodes[unit]
            local data = ScriptUnit.has_extension(unit, "unit_data_system")
            local component = data and data:read_component("character_state")
            local state = component and component.state_name
            if not assist_record or assist_record.state ~= state then
                assist_record = { state = state, counted = false }
                assist_episodes[unit] = assist_record
            end
            count_assist(acc_id, assist_record)
        end
    end
    return done
end)

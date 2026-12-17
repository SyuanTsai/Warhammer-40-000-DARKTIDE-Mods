-- File: uptime/scripts/mods/uptime/tracking/uptime_damage_tracking.lua
local mod = get_mod("uptime"); if not mod then return end

local damage_categories = mod:io_dofile("uptime/scripts/mods/uptime/libs/damage_categories")
local Breed = mod:original_require("scripts/utilities/breed")
local InteractionSettings = mod:original_require("scripts/settings/interaction/interaction_settings")
local BuffSettings = mod:original_require("scripts/settings/buff/buff_settings")
local AttackSettings = mod:original_require("scripts/settings/damage/attack_settings")

local math_max = math.max
local math_min = math.min
local pairs = pairs
local tonumber = tonumber
local type = type

local weak_key_table = { __mode = "k" }

-- flamer_assault shares one stacking instance and retains its first owner's data.
-- Fire and Fury omits owner_unit; the Dauntless melee talent supplies a Player
-- instead of a Unit. Recover attribution without changing the game buff itself.
local FIRE_AND_FURY_TALENT = "zealot_resist_death_fire"
local DAUNTLESS_BURN_TALENT = "dauntless_passive_burn_on_melee_hit"
local FLAMER_ASSAULT_BUFF = "flamer_assault"
local BURNING_DAMAGE_PROFILE = "burning"
local MAUL_SPECIAL_PROFILE = "maul_2h_p1_m1_special_shout"
local MAUL_MELEE_PROFILES = {
    maul_2h_light_tank = true,
    maul_2h_heavy_tank = true,
    maul_2h_light_smiter = true,
    maul_2h_heavy_smiter = true,
    maul_2h_light_pushfollow = true,
}
local MAUL_MIN_BURN_CHARGES = 40
local BURN_CANDIDATE_LIFETIME = 2
local attack_types = AttackSettings.attack_types
local attack_results = AttackSettings.attack_results
local unkillable_keyword = BuffSettings.keywords.unkillable

local damage_tracking = {}
local previous_damage_taken = {}
local enemy_health = setmetatable({}, weak_key_table)
local burn_talents = setmetatable({}, weak_key_table)
local burn_buff_instances = setmetatable({}, weak_key_table)
local burn_instance_times = setmetatable({}, weak_key_table)
local burn_owners = setmetatable({}, weak_key_table)
local burn_candidate_owners = setmetatable({}, weak_key_table)
local burn_candidate_times = setmetatable({}, weak_key_table)

local function scoreboard_tracking_enabled()
    if type(mod.scoreboard_tracking_enabled) ~= "function" then
        return false
    end

    return mod.scoreboard_tracking_enabled()
end

function mod:get_current_damage_tracking()
    return damage_tracking
end

local function is_human_player(player)
    if player and type(player.is_human_controlled) == "function" then
        return player:is_human_controlled()
    end

    return false
end

local function player_from_unit(unit)
    if not unit then
        return nil
    end

    local player_manager = Managers.player
    local players = player_manager and player_manager:players()

    if not players then
        return nil
    end

    for _, player in pairs(players) do
        if player.player_unit == unit and is_human_player(player) then
            return player
        end
    end

    return nil
end


-- An engine Unit is userdata. A malformed owner may instead be a Player table.
-- Only recover a Player object if it is an actual member of the player manager.
local function resolve_owner_unit(owner)
    local owner_type = type(owner)
    if owner_type == "userdata" then
        return owner
    end

    if owner_type == "table" then
        local player_manager = Managers.player
        local players = player_manager and player_manager:players()
        if players then
            for _, player in pairs(players) do
                if player == owner then
                    return player.player_unit
                end
            end
        end
    end

    return nil
end

local function player_has_burn_talent(player, player_unit, talent_name)
    local cached = burn_talents[player_unit]
    if cached ~= nil then
        return cached == talent_name
    end

    local profile = player._profile
    if not profile and type(player.profile) == "function" then
        profile = player:profile()
    end
    if not profile then
        return false
    end

    local talents = profile.talents
    if mod.get_profile_talent_data then
        local _, selected_talents = mod.get_profile_talent_data(profile)
        talents = selected_talents
    end
    if type(talents) ~= "table" then
        return false
    end

    local has_talent = talents[talent_name] ~= nil and talents[talent_name] ~= false
    -- Avoid caching an absent talent while the remote profile is incomplete.
    if has_talent or next(talents) ~= nil then
        burn_talents[player_unit] = has_talent and talent_name or false
    end

    return has_talent
end

local function get_flame_buff_instance(unit)
    local buff_extension = ScriptUnit.has_extension(unit, "buff_system")
    local stacking_buffs = buff_extension and buff_extension._stacking_buffs

    return stacking_buffs and stacking_buffs[FLAMER_ASSAULT_BUFF] or nil
end

local function get_buff_owner(instance)
    local context = instance:template_context()
    return context and resolve_owner_unit(context.owner_unit) or nil
end

local function clear_burn_candidate(unit)
    burn_candidate_owners[unit] = nil
    burn_candidate_times[unit] = nil
end

local function get_burn_candidate(unit, now)
    local owner = burn_candidate_owners[unit]
    local candidate_time = burn_candidate_times[unit]
    if owner and candidate_time and now - candidate_time <= BURN_CANDIDATE_LIFETIME then
        return owner
    end

    clear_burn_candidate(unit)
    return nil
end

local function clear_burn_instance(unit)
    burn_buff_instances[unit] = nil
    burn_instance_times[unit] = nil
    burn_owners[unit] = nil
end

local function observe_burn_instance(unit, instance, now)
    -- Only called on creation, never on stack additions or duration refreshes.
    burn_buff_instances[unit] = instance
    burn_instance_times[unit] = now
    burn_owners[unit] = get_buff_owner(instance) or get_burn_candidate(unit, now)
    clear_burn_candidate(unit)
end

-- Both the host and the client create minion buff instances through this callback.
-- Observing creation prevents a later qualifying hit from claiming an old,
-- unidentified ownerless burn. Existing valid vanilla owners always take precedence.
mod:hook_safe(CLASS.MinionBuffExtension, "_on_add_buff", function(self, instance)
    if instance:template_name() ~= FLAMER_ASSAULT_BUFF
        or not scoreboard_tracking_enabled()
        or not mod:tracking_in_progress() then
        return
    end

    observe_burn_instance(self._unit, instance, mod:now())
end)

mod:hook_safe(CLASS.MinionBuffExtension, "_on_remove_buff", function(self, instance)
    local unit = self._unit
    if burn_buff_instances[unit] == instance then
        clear_burn_instance(unit)
        clear_burn_candidate(unit)
    end
end)

local function maul_can_apply_melee_burn(unit)
    local unit_data = ScriptUnit.has_extension(unit, "unit_data_system")
    local slot = unit_data and unit_data:read_component("slot_primary")
    local charges = slot and slot.num_special_charges

    -- Charge data is replicated, but can be absent or late. Unknown charges
    -- are only a candidate: the actual creation of flamer_assault is required.
    return charges == nil or charges >= MAUL_MIN_BURN_CHARGES
end

local function is_burn_candidate(player, attacking_unit, profile_name, damage, attack_result, attack_type)
    if attack_result == attack_results.died then
        return false
    end

    local archetype = player:archetype_name()
    if archetype == "zealot" then
        if attack_type ~= attack_types.melee and attack_type ~= attack_types.ranged then
            return false
        end
        if not player_has_burn_talent(player, attacking_unit, FIRE_AND_FURY_TALENT) then
            return false
        end

        local buff_extension = ScriptUnit.has_extension(attacking_unit, "buff_system")
        return buff_extension and buff_extension:has_keyword(unkillable_keyword)
    elseif archetype == "dauntless" then
        -- The shout applies Burn even when it only staggers the target.
        if profile_name == MAUL_SPECIAL_PROFILE then
            return true
        end
        if attack_type ~= attack_types.melee or damage <= 0 then
            return false
        end
        if player_has_burn_talent(player, attacking_unit, DAUNTLESS_BURN_TALENT) then
            return true
        end

        return attack_result == attack_results.damaged
            and MAUL_MELEE_PROFILES[profile_name] == true
            and maul_can_apply_melee_burn(attacking_unit)
    end

    return false
end

local function record_burn_fallback_owner(player, attacked_unit, attacking_unit, profile_name, damage, attack_result, attack_type)
    if not attacked_unit or not attacking_unit
        or not is_burn_candidate(player, attacking_unit, profile_name, damage, attack_result, attack_type) then
        return
    end

    local now = mod:now()
    local instance = get_flame_buff_instance(attacked_unit)
    if not instance then
        clear_burn_instance(attacked_unit)
        -- Report before replication: keep the first non-expired candidate.
        if not get_burn_candidate(attacked_unit, now) then
            burn_candidate_owners[attacked_unit] = attacking_unit
            burn_candidate_times[attacked_unit] = now
        end
        return
    end

    -- Buff before report: only claim a newly observed instance, never an
    -- existing instance whose creation was not observed by this tracker.
    if burn_buff_instances[attacked_unit] ~= instance then
        clear_burn_candidate(attacked_unit)
        return
    end

    if not burn_owners[attacked_unit] then
        local owner = get_buff_owner(instance)
        local created = burn_instance_times[attacked_unit]
        if owner then
            burn_owners[attacked_unit] = owner
        elseif created and now - created <= BURN_CANDIDATE_LIFETIME then
            burn_owners[attacked_unit] = get_burn_candidate(attacked_unit, now) or attacking_unit
        end
    end

    clear_burn_candidate(attacked_unit)
end

local function burn_fallback_owner(attacked_unit)
    if not attacked_unit then
        return nil
    end

    local instance = get_flame_buff_instance(attacked_unit)
    if not instance then
        clear_burn_instance(attacked_unit)
        get_burn_candidate(attacked_unit, mod:now())
        return nil
    end

    -- Explicit ownership, including a recoverable malformed Player object,
    -- takes priority over inferred ownership. Never replace a valid non-player owner.
    local owner = get_buff_owner(instance)
    if owner then
        return owner
    end

    if burn_buff_instances[attacked_unit] == instance then
        return burn_owners[attacked_unit]
    end

    return nil
end

local function get_p_data(account_id, player)
    if not damage_tracking[account_id] then
        damage_tracking[account_id] = {
            name = player:name(),
            archetype = player:archetype_name(),
            melee = 0,
            ranged = 0,
            blitz = 0,
            dot = 0,
            horde = 0,
            elite = 0,
            special = 0,
            boss = 0,
            total = 0,
            damage_taken = 0,
            times_assisted = 0
        }
    end

    return damage_tracking[account_id]
end

local function get_current_health_from_extension(health_extension)
    if health_extension and type(health_extension.current_health) == "function" then
        return tonumber(health_extension:current_health())
    end

    return nil
end

local function get_current_health(unit)
    if not unit then
        return nil
    end

    local health_extension = ScriptUnit.has_extension(unit, "health_system")

    return get_current_health_from_extension(health_extension)
end

local function calculate_actual_damage(attacked_unit, damage, attack_result)
    local reported_damage = tonumber(damage) or 0

    if reported_damage <= 0 then
        return 0
    end

    if not attacked_unit then
        return reported_damage
    end

    local current_health = get_current_health(attacked_unit)
    local previous_health = enemy_health[attacked_unit]

    if previous_health == nil then
        if current_health ~= nil and attack_result ~= "died" then
            previous_health = current_health + reported_damage
        else
            previous_health = reported_damage
        end
    end

    local actual_damage = math_min(reported_damage, previous_health)

    if attack_result == "died" then
        enemy_health[attacked_unit] = nil
    elseif current_health ~= nil then
        enemy_health[attacked_unit] = current_health
    else
        enemy_health[attacked_unit] = math_max(previous_health - actual_damage, 0)
    end

    return math_max(actual_damage, 0)
end

function mod:start_damage_tracking()
    damage_tracking = {}
    previous_damage_taken = {}
    enemy_health = setmetatable({}, weak_key_table)
    burn_talents = setmetatable({}, weak_key_table)
    burn_buff_instances = setmetatable({}, weak_key_table)
    burn_instance_times = setmetatable({}, weak_key_table)
    burn_owners = setmetatable({}, weak_key_table)
    burn_candidate_owners = setmetatable({}, weak_key_table)
    burn_candidate_times = setmetatable({}, weak_key_table)
end

function mod:end_damage_tracking()
    return damage_tracking
end

local function update_damage_taken(player, damage)
    if not player or not damage then
        return
    end

    local account_id = player:account_id() or player:name()
    local current_damage = tonumber(damage) or 0
    local previous_damage = previous_damage_taken[account_id] or 0
    local delta = current_damage - previous_damage

    if delta > 0 then
        local p_data = get_p_data(account_id, player)
        p_data.damage_taken = p_data.damage_taken + delta
    end

    previous_damage_taken[account_id] = current_damage
end

-- Hook for Local Player Damage Taken
mod:hook_safe(CLASS.PlayerUnitHealthExtension, "fixed_update", function(self, unit, dt, t, ...)
    if not scoreboard_tracking_enabled() then
        return
    end

    local player = self._player or player_from_unit(unit or self._unit)
    update_damage_taken(player, self._damage)
end)

-- Hook for Teammate Damage Taken
mod:hook_safe(CLASS.PlayerHuskHealthExtension, "fixed_update", function(self, unit, dt, t, ...)
    if not scoreboard_tracking_enabled() then
        return
    end

    local player = player_from_unit(unit or self._unit)
    update_damage_taken(player, self._damage)
end)

-- Hook for enemy health snapshots used by damage dealt accounting.
mod:hook_safe(CLASS.HuskHealthExtension, "init",
    function(self, extension_init_context, unit, extension_init_data, game_session, game_object_id, owner_id)
        if not scoreboard_tracking_enabled() or not unit then
            return
        end

        local current_health = get_current_health_from_extension(self)

        if current_health then
            enemy_health[unit] = current_health
        end
    end)

-- Hook for Times Assisted
mod:hook_safe(CLASS.PlayerInteracteeExtension, "stopped", function(self, result, ...)
    if not scoreboard_tracking_enabled() then
        return
    end

    local interaction_type = self:interaction_type() or ""

    if result == InteractionSettings.results.success then
        if interaction_type == "pull_up" or interaction_type == "remove_net" or interaction_type == "revive" or interaction_type == "rescue" then
            -- self._unit is the interactee (the person being helped)
            local assisted_player = player_from_unit(self._unit)

            if assisted_player then
                local account_id = assisted_player:account_id() or assisted_player:name()
                local p_data = get_p_data(account_id, assisted_player)
                p_data.times_assisted = p_data.times_assisted + 1
            end
        end
    end
end)

function mod:add_damage_result(damage_profile, attacked_unit, attacking_unit, damage, attack_result, attack_type)
    if not scoreboard_tracking_enabled() then
        return
    end

    local profile_name = damage_profile and damage_profile.name or ""
    local is_burn_tick = profile_name == BURNING_DAMAGE_PROFILE and attack_type == attack_types.buff
    local owner = attacking_unit
    if is_burn_tick then
        owner = resolve_owner_unit(attacking_unit)
    end
    local player = player_from_unit(owner)

    if is_burn_tick then
        if not player and not owner then
            player = player_from_unit(burn_fallback_owner(attacked_unit))
        end
    elseif player then
        record_burn_fallback_owner(player, attacked_unit, attacking_unit, profile_name,
            tonumber(damage) or 0, attack_result, attack_type)
    end

    if not player then
        return
    end

    local unit_data_ext = attacked_unit and ScriptUnit.has_extension(attacked_unit, "unit_data_system")
    local breed = unit_data_ext and unit_data_ext:breed()

    if not breed or not Breed.is_minion(breed) then
        return
    end

    local actual_damage = calculate_actual_damage(attacked_unit, damage, attack_result)

    if actual_damage <= 0 then
        return
    end

    local account_id = player:account_id() or player:name()
    local p_data = get_p_data(account_id, player)

    p_data.total = p_data.total + actual_damage

    if damage_categories.is_dot(profile_name) then
        p_data.dot = p_data.dot + actual_damage
    elseif damage_categories.is_blitz(attack_type, profile_name) then
        p_data.blitz = p_data.blitz + actual_damage
    elseif damage_categories.is_melee(attack_type, profile_name) then
        p_data.melee = p_data.melee + actual_damage
    else
        p_data.ranged = p_data.ranged + actual_damage
    end

    local target_category = damage_categories.target_category(breed)

    if p_data[target_category] ~= nil then
        p_data[target_category] = p_data[target_category] + actual_damage
    else
        p_data.horde = p_data.horde + actual_damage
    end
end

---@type AnotherScoreboardMod
local mod = get_mod("AnotherScoreboard")
local External = mod.external_stats

local pairs              = pairs
local ipairs             = ipairs
local type               = type
local table_clear        = table.clear
local math_max           = math.max
local math_min           = math.min
local math_floor         = math.floor
local math_huge          = math.huge

local ScriptUnit         = ScriptUnit

local Breed = mod:original_require("scripts/utilities/breed")
local EnemyCatalog = mod:io_dofile("AnotherScoreboard/scripts/mods/AnotherScoreboard/AnotherScoreboard_enemies")
local engine_text = mod:io_dofile("AnotherScoreboard/scripts/mods/AnotherScoreboard/AnotherScoreboard_engine_text")

-- The Grudge Marks a boss can carry (game 1.14): { buff_name, loc_string, ... } per mark.
local GrudgeMarksTemplates = {}
do
    local ok, templates = pcall(mod.original_require, mod, "scripts/settings/boss/grudge_marks/grudge_marks_templates")
    if ok and type(templates) == "table" then
        GrudgeMarksTemplates = templates
    end
end
local BOSS_MARKS_SEPARATOR = "|"
local BOSS_MARKS_SCANS = 5

local ENEMY_BY_BREED = {}
local ENEMY_DETAIL_STATS = {}

for _, category in ipairs({ "lesser", "specials", "elites" }) do
    for _, enemy in ipairs(EnemyCatalog[category]) do
        enemy.category = category
        ENEMY_DETAIL_STATS[enemy.stat_id] = true

        for _, breed_name in ipairs(enemy.breeds) do
            ENEMY_BY_BREED[breed_name] = enemy
        end
    end
end

local MELEE_ELITES = {
    cultist_berzerker = true, renegade_berzerker = true, renegade_executor = true,
    chaos_ogryn_bulwark = true, chaos_ogryn_executor = true,
}

local RANGED_ELITES = {
    cultist_gunner = true, renegade_gunner = true,
    cultist_shocktrooper = true, renegade_shocktrooper = true,
    chaos_ogryn_gunner = true, renegade_plasma_gunner = true,
    renegade_radio_operator = true,
}

local BOSSES = {
    chaos_beast_of_nurgle = true, chaos_daemonhost = true, chaos_spawn = true,
    chaos_plague_ogryn = true, chaos_plague_ogryn_sprayer = true,
    renegade_captain = true, renegade_twin_captain = true, renegade_twin_captain_two = true,
    cultist_captain = true, chaos_mutator_daemonhost = true, chaos_ogryn_houndmaster = true,
    chaos_daemonhost_torment = true, renegade_wizard = true,
}

-- Overdamage protection (damage.lua:66-76) is set by the Prophet's boss script only.
local NO_HEALTH_RESYNC = {
    renegade_wizard = true,
}

local TWIN_BREEDS = {
    renegade_twin_captain = true,
    renegade_twin_captain_two = true,
}

local BOSS_GROUP_BY_BREED = {
    chaos_plague_ogryn_sprayer = "chaos_plague_ogryn",
    renegade_captain = "captain",
    cultist_captain = "captain",
}

local BOSS_TYPE_LABELS = {
    captain = "row_boss_captain",
    renegade_twin_captain = "row_boss_twins",
}

local BOSS_BREED_LABELS = {
    chaos_beast_of_nurgle = "row_boss_beast_of_nurgle",
    chaos_daemonhost = "row_boss_daemonhost",
    chaos_spawn = "row_boss_chaos_spawn",
    chaos_plague_ogryn = "row_boss_plague_ogryn",
    renegade_captain = "row_boss_scab_captain",
    cultist_captain = "row_boss_dreg_captain",
    chaos_mutator_daemonhost = "row_boss_hexbound_daemonhost",
    chaos_ogryn_houndmaster = "row_boss_ogryn_houndmaster",
    renegade_wizard = "row_boss_prophet_of_decay",
}

local DOT_PROFILES = {
    bleeding = "dot_bleeding_damage",
    burning = "dot_burning_damage",
    flame_grenade_liquid_area_fire_burning = "dot_burning_damage",
    liquid_area_fire_burning_barrel = "dot_burning_damage",
    liquid_area_fire_burning = "dot_burning_damage",
    phosphor_burning = "dot_burning_damage",
    warpfire = "dot_soulblaze_damage",
    toxin_variant_1 = "dot_toxin_damage",
    toxin_variant_2 = "dot_toxin_damage",
    toxin_variant_3 = "dot_toxin_damage",
    horde_mode_self_propagating_toxin = "dot_toxin_damage",
    -- Dauntless holy fire (the `holy` debuff, weapon_buff_templates.lua), reported as a buff tick.
    dauntless_holy_damage = "dot_holy_damage",
}

local DOT_DETAIL_STATS = {
    dot_bleeding_damage = true,
    dot_soulblaze_damage = true,
    dot_burning_damage = true,
    dot_toxin_damage = true,
    dot_holy_damage = true,
}

local OTHER_DAMAGE_BY_ATTACK_TYPE = {
    explosion = "other_explosion_damage",
    arc = "other_arc_damage",
    companion_dog = "other_companion_damage",
    buff = "other_electrocution_damage",
}

-- The game reports barrel and Poxburster explosions without an attack type: hazard_prop_extension.lua
-- reads explosion_settings.explosion, which hazard_prop_settings.lua does not define, and
-- bt_chaos_poxwalker_explode_action.lua never sets one. Without this they would look like damage ticks.
-- nurgle_head_parasite is the Poxwalker Spewer's blast, from the same action.
local UNTYPED_EXPLOSION_PROFILES = {
    nurgle_head_parasite = true,
    barrel_explosion = true,
    barrel_explosion_close = true,
    fire_barrel_explosion = true,
    fire_barrel_explosion_close = true,
    poxwalker_explosion = true,
    poxwalker_explosion_close = true,
}

-- Weapon hits the game reports without a melee attack type: the 2h maul special's shockwave
-- (its weapon_shout actions set no attack_type, maul_2h_p1_m1.lua) and the sword and shield's
-- perfect-block counter, dealt as a buff hit (weapon_traits_bespoke_combatsword_shield_p1).
local MELEE_PROFILES = {
    maul_2h_p1_m1_special_shout = true,
    dauntless_holy_stun = true,
}

local FIXED_MELEE_ZONE = { id = "fixed_zone_melee", kind = "melee", accum = "add", ranked = false, hidden = true, sparse = true }
local FIXED_ZONE = { id = "fixed_zone_ranged", kind = "ranged", accum = "add", ranked = false, hidden = true, sparse = true }
local FIXED_MELEE_CRIT = { id = "fixed_crit_melee", kind = "melee", accum = "add", ranked = false, hidden = true, sparse = true }
local FIXED_RANGED_CRIT = { id = "fixed_crit_ranged", kind = "ranged", accum = "add", ranked = false, hidden = true, sparse = true }
local BOTH_RANGED = { kind = "ranged", both = true }
local BOTH_MELEE = { kind = "melee", both = true }

-- Movement impacts and automatic hits still deal damage and can set Highest hit.
local EXCLUDE_FROM_HIT_RATES = {
    ogryn_charge_impact = true,
    ogryn_charge_impact_damage = true,
    adamant_charge_impact = true,
    zealot_dash_impact = true,
    slide_knockdown = true,
    ogryn_dodge_impact = true,
    dauntless_whip = true,
    dauntless_whip_flay = true,
    maul_2h_p1_m1_special_shout = true,
    dauntless_holy_stun = true,
    psyker_smite_kill = true,
    force_sword_push_followup_fling = true,
    psyker_protectorate_channel_chain_lightning_activated = true,
    psyker_protectorate_spread_chain_lightning_interval = true,
    default_chain_lighting_interval = true,
    -- Keep counts for targeting, shock ticks, dodge pushes and grenade contacts.
    psyker_smite_stagger = BOTH_RANGED,
    psyker_heavy_swings_shock = BOTH_RANGED,
    -- Follow-up damage reuses the original contact. The game flags most of it sticky_attack
    -- (see Stats.handle_attack), but not these.
    sticky_dodge_push = BOTH_MELEE,
    chordclaw_sticky = BOTH_MELEE,
    chordclaw_sticky_dodge = BOTH_MELEE,
    light_shovel_sticky = BOTH_MELEE,
    heavy_shovel_sticky = BOTH_MELEE,
    light_crowbar_sticky = BOTH_MELEE,
    heavy_crowbar_sticky = BOTH_MELEE,
    -- Opening hits that carry the flag.
    light_chainaxe_active = false,
    heavy_force_sword_flat = false,
    frag_grenade_impact = BOTH_RANGED,
    fire_grenade_impact = BOTH_RANGED,
    krak_grenade_impact = BOTH_RANGED,
    adamant_grenade_impact = BOTH_RANGED,
    broker_flash_grenade_impact = BOTH_RANGED,
    expedition_artillery_strike_grenade_impact = BOTH_RANGED,
    ogryn_grenade_impact = BOTH_RANGED,
    -- These profiles exclude just one rate. Keep both hit counts.
    default_flamer_assault = FIXED_ZONE,
    default_flamer_assault_burst = FIXED_ZONE,
    default_flamer_pistol_assault = FIXED_ZONE,
    default_flamer_pistol_assault_double = FIXED_ZONE,
    default_flamer_pistol_assault_burst = FIXED_ZONE,
    default_flamer_pistol_assault_burst_double = FIXED_ZONE,
    default_warpfire_assault = FIXED_ZONE,
    default_warpfire_assault_burst = FIXED_ZONE,
    default_chain_lighting_attack = FIXED_ZONE,
    forcesword_force_slash_low = FIXED_ZONE,
    forcesword_force_slash_middle = FIXED_ZONE,
    forcesword_force_slash_high = FIXED_ZONE,
    chordclaw_main = FIXED_MELEE_CRIT,
    chordclaw_stab_bleed = FIXED_MELEE_CRIT,
    chordclaw_horizontal = FIXED_MELEE_CRIT,
    ogryn_friendly_rock_impact = FIXED_RANGED_CRIT,
    ogryn_grenade_box_impact = FIXED_RANGED_CRIT,
    ogryn_grenade_box_cluster_impact = FIXED_RANGED_CRIT,
    broker_missile_launcher_impact = FIXED_RANGED_CRIT,
}

local function _reported_attack_type(damage_profile, attack_type)
    local profile_name = damage_profile and damage_profile.name
    if profile_name and MELEE_PROFILES[profile_name] then
        return "melee"
    end
    if attack_type == nil and profile_name and UNTYPED_EXPLOSION_PROFILES[profile_name] then
        return "explosion"
    end

    return attack_type
end

local OTHER_DETAIL_STATS = {
    other_dot_damage = true,
    other_explosion_damage = true,
    other_arc_damage = true,
    other_companion_damage = true,
    other_electrocution_damage = true,
    other_misc_damage = true,
}

-- The melee and ranged rows under Weakspot hits and Critical hits (shown with the damage
-- details): their parent row and the hit count their rate is taken of.
local HIT_DETAIL_STATS = {
    headshots_melee = { parent = "headshots", denominator = "melee_hits" },
    headshots_ranged = { parent = "headshots", denominator = "ranged_hits" },
    critical_hits_melee = { parent = "critical_hits", denominator = "melee_hits" },
    critical_hits_ranged = { parent = "critical_hits", denominator = "ranged_hits" },
}

local COMPANION_DAMAGE_PROFILES = {
    default_companion_servo_skull_lasgun_killshot = true,
    improved_companion_servo_skull_lasgun_killshot = true,
    companion_servo_skull_flamer = true,
}

local NON_HIT_ATTACK_RESULTS = {
    dodged = true,
    blocked = true,
    shield_blocked = true,
    -- A Vanguard's shield; a Bulwark's reports shield_blocked.
    shield_absorbed = true,
    redirected = true,
}

-- Results that take health without telling whether the enemy survived. A hit that breaks a Vanguard's
-- shield at once also deals half the shield's health to the Vanguard, and is reported as absorbed even
-- when that kills (damage_taken_calculation.lua, shield_breaker). "redirected" is the mod's own: the
-- damage a Grudge Mark moved to another enemy (AnotherScoreboard_sourceless.lua).
local UNCONFIRMED_HEALTH_RESULTS = {
    shield_absorbed = true,
    redirected = true,
}

local TOUGHNESS_ATTACK_RESULTS = {
    toughness_absorbed = true,
    toughness_absorbed_melee = true,
    toughness_broken = true,
}

local function is_companion_attack(damage_profile, attack_type)
    return attack_type == "companion_dog"
        or damage_profile and COMPANION_DAMAGE_PROFILES[damage_profile.name] == true
end

local Stats = {}

-- Attack reports and the death manager can both report the same kill.
local _killed_units = {}
local _companion_killed_units = {}
-- Breeds with a scripted death sequence (Prophet of Decay) report their killing blow as
-- "damaged" (attack.lua:539-541) and never reach set_dead (bt_wizard_die_action.lua):
-- enemy unit to the last account that damaged it, until its health reaches zero.
local _scripted_death_hitters = setmetatable({}, { __mode = "k" })

local _boss_damage = {}
local _boss_max_health = {}
local _boss_damage_by_type = {}
local _boss_identities = {}

local function _boss_identity(boss_unit, breed)
    local identity = _boss_identities[boss_unit]
    if identity then
        return identity
    end

    local boss_extension = ScriptUnit.has_extension(boss_unit, "boss_system")
    local localization_key = boss_extension and boss_extension:display_name()

    if type(localization_key) ~= "string" or localization_key == "" then
        localization_key = breed.display_name
    end

    if TWIN_BREEDS[breed.name] then
        identity = {
            type_name = "renegade_twin_captain",
            localization_key = localization_key,
            breed_localization_key = breed.display_name,
        }
    else
        identity = {
            type_name = BOSS_GROUP_BY_BREED[breed.name] or breed.name,
            localization_key = localization_key,
            breed_localization_key = breed.display_name,
        }
    end

    _boss_identities[boss_unit] = identity

    return identity
end

-- The localization keys of the boss's Grudge Marks, joined, or "". The marks are buffs on the
-- boss, read as the game's boss bar reads them (hud_element_boss_health.lua:584-624).
local function _boss_marks(boss_unit)
    local buff_extension = ScriptUnit.has_extension(boss_unit, "buff_system")
    if not buff_extension or not buff_extension.has_buff_using_buff_template then
        return ""
    end

    local keys = nil
    for i = 1, #GrudgeMarksTemplates do
        local template = GrudgeMarksTemplates[i]
        if type(template.loc_string) == "string"
            and buff_extension:has_buff_using_buff_template(template.buff_name) then
            keys = keys or {}
            keys[#keys + 1] = template.loc_string
        end
    end

    return keys and table.concat(keys, BOSS_MARKS_SEPARATOR) or ""
end

-- Each boss gets one entry in its type's marks list, in the order the bosses were first hurt.
-- The twins share an entry when their marks are the same. The buffs can reach a client after the
-- boss, so an empty entry is read again on the next few hits.
local function _record_boss_marks(boss_unit, identity, data)
    local scans = identity.marks_scans or 0
    if scans >= BOSS_MARKS_SCANS or identity.marks and identity.marks ~= "" then
        return
    end

    identity.marks_scans = scans + 1

    local marks = _boss_marks(boss_unit)
    local list = data.marks
    if not list then
        list = {}
        data.marks = list
    end

    local index = identity.marks_index
    if not index or not list[index] then
        if identity.type_name == "renegade_twin_captain" and marks ~= "" then
            for i = 1, #list do
                if list[i] == marks then
                    identity.marks, identity.marks_index = marks, i
                    return
                end
            end
        end
        index = #list + 1
        identity.marks_index = index
    end

    identity.marks = marks
    list[index] = marks
end

local function _record_boss_type_damage(boss_unit, breed, aid, actual)
    local identity = _boss_identity(boss_unit, breed)
    local data = _boss_damage_by_type[identity.type_name]

    if not data then
        data = {
            localization_key = identity.localization_key,
            breed_localization_key = identity.breed_localization_key,
            count = 0,
            values = {},
        }
        _boss_damage_by_type[identity.type_name] = data
    end

    _record_boss_marks(boss_unit, identity, data)

    data.values[aid] = (data.values[aid] or 0) + actual
end

-- The row count is bosses killed; a boss that is only damaged, or leaves by despawning, adds none.
local function _count_boss_kill(boss_unit)
    local identity = _boss_identities[boss_unit]
    if not identity or identity.counted then
        return
    end

    local data = _boss_damage_by_type[identity.type_name]
    if not data then
        return
    end

    data.count = (data.count or 0) + 1
    identity.counted = true

    if data.count > 1 and data.breed_localization_key then
        data.localization_key = data.breed_localization_key
    end
end

local function _hexbound_boss_for_ritualist(ritualist_unit)
    local state = Managers.state
    local game_session_manager = state and state.game_session
    local unit_spawner = state and state.unit_spawner

    if not game_session_manager or not unit_spawner then
        return
    end

    local game_session = game_session_manager:game_session()
    local ritualist_id = unit_spawner:game_object_id(ritualist_unit)

    if not game_session or not ritualist_id
        or not GameSession.game_object_exists(game_session, ritualist_id) then
        return
    end

    local boss_id = GameSession.game_object_field(game_session, ritualist_id, "level_unit_id")
    if type(boss_id) ~= "number" or not unit_spawner:valid_unit_id(boss_id, false) then
        return
    end

    local boss_unit = unit_spawner:unit(boss_id, false)
    local boss_unit_data = boss_unit and ScriptUnit.has_extension(boss_unit, "unit_data_system")
    local boss_breed = boss_unit_data and boss_unit_data:breed()

    if boss_breed and boss_breed.name == "chaos_mutator_daemonhost" then
        return boss_unit, boss_breed
    end
end

function Stats.record_boss_damage(boss_unit, aid, actual)
    local identity = _boss_identities[boss_unit]
    if identity and identity.finalized then
        return
    end

    if not _boss_damage[boss_unit] then
        _boss_damage[boss_unit] = {}
        local hp_ext = ScriptUnit.has_extension(boss_unit, "health_system")
        _boss_max_health[boss_unit] = hp_ext and hp_ext:max_health() or 0
    end
    local d = _boss_damage[boss_unit]
    d[aid] = (d[aid] or 0) + actual
end

function Stats.finalize_boss_encounter(boss_unit)
    _count_boss_kill(boss_unit)

    local damage_data = _boss_damage[boss_unit]
    if not damage_data then return nil end

    local max_hp = _boss_max_health[boss_unit] or 0
    local total_damage = 0
    for _, d in pairs(damage_data) do total_damage = total_damage + d end

    local players = {}
    for aid, dmg in pairs(damage_data) do
        players[#players + 1] = {
            aid = aid,
            damage = math_floor(dmg),
            pct = total_damage > 0 and math_floor(dmg / total_damage * 100 + 0.5) or 0,
        }
    end
    table.sort(players, function(a, b) return a.damage > b.damage end)

    local ud = ScriptUnit.has_extension(boss_unit, "unit_data_system")
    local breed = ud and ud:breed()
    local breed_name = breed and breed.name or "unknown"
    local identity = _boss_identities[boss_unit]
    local localization_key = identity and identity.localization_key or breed and breed.display_name
    local display_name = engine_text(localization_key) or breed_name

    _boss_damage[boss_unit] = nil
    _boss_max_health[boss_unit] = nil
    -- Keep the identity: a death can be seen before the killing blow's attack report,
    -- and a new identity for the same unit would count the boss twice.
    if identity then
        identity.finalized = true
    end

    return {
        breed_name = breed_name,
        display_name = display_name,
        max_health = max_hp,
        total_damage = total_damage,
        players = players,
        marks = identity and identity.marks ~= "" and identity.marks or nil,
    }
end

function Stats.clear_boss_data()
    _boss_damage = {}
    _boss_max_health = {}
    _boss_damage_by_type = {}
    _boss_identities = {}
end

local STAT_DEFS = {
    { id = "total_kills",          label = "row_total_kills",          cat = "combat",       dir = "asc",  accum = "add", style = "main" },
    { id = "lesser_enemies_killed", label = "row_lesser_enemies_killed", cat = "combat",      dir = "asc",  accum = "add", parent = "total_kills", style = "sub" },
    { id = "specials_killed",      label = "row_specials_killed",      cat = "combat",       dir = "asc",  accum = "add", parent = "total_kills", style = "sub" },
    { id = "elites_killed",        label = "row_elites_killed",        cat = "combat",       dir = "asc",  accum = "add", parent = "total_kills", style = "sub" },
    { id = "ranged_elites_killed", label = "row_ranged_elites_killed", cat = "combat",       dir = "asc",  accum = "add", parent = "elites_killed", hidden = true, style = "sub" },
    { id = "melee_elites_killed",  label = "row_melee_elites_killed",  cat = "combat",       dir = "asc",  accum = "add", parent = "elites_killed", hidden = true, style = "sub" },
    { id = "companion_kills",      label = "row_companion_kills",      cat = "combat",       dir = "asc",  accum = "add", parent = "total_kills", style = "sub" },

    { id = "damage_dealt",         label = "row_damage_dealt",         cat = "combat",       dir = "asc",  accum = "add", style = "main" },
    { id = "melee_damage",         label = "row_melee_damage",         cat = "combat",       dir = "asc",  accum = "add", parent = "damage_dealt", style = "sub" },
    { id = "ranged_damage",        label = "row_ranged_damage",        cat = "combat",       dir = "asc",  accum = "add", parent = "damage_dealt", style = "sub" },
    { id = "other_damage",         label = "row_other_damage",         cat = "combat",       dir = "asc",  accum = "add", parent = "damage_dealt", style = "sub" },
    { id = "other_dot_damage",       label = "row_other_dot_damage",       cat = "combat",     dir = "asc",  accum = "add", parent = "other_damage", style = "sub" },
    { id = "other_explosion_damage", label = "row_other_explosion_damage", cat = "combat",     dir = "asc",  accum = "add", parent = "other_damage", style = "sub" },
    { id = "other_arc_damage",       label = "row_other_arc_damage",       cat = "combat",     dir = "asc",  accum = "add", parent = "other_damage", style = "sub" },
    { id = "other_companion_damage", label = "row_other_companion_damage", cat = "combat",     dir = "asc",  accum = "add", parent = "other_damage", style = "sub" },
    { id = "other_electrocution_damage", label = "row_other_electrocution_damage", cat = "combat",     dir = "asc",  accum = "add", parent = "other_damage", style = "sub" },
    { id = "other_misc_damage",      label = "row_other_misc_damage",      cat = "combat",     dir = "asc",  accum = "add", parent = "other_damage", style = "sub" },

    { id = "damage_details",       label = "row_damage_details",       cat = "combat",       dir = "asc",  accum = "set", style = "main", no_values = true },
    { id = "dot_damage",           label = "row_dot_damage",           cat = "combat",       dir = "asc",  accum = "add", parent = "damage_details", style = "sub" },
    { id = "dot_bleeding_damage",  label = "row_dot_bleeding_damage",  cat = "combat",       dir = "asc",  accum = "add", parent = "dot_damage", style = "sub" },
    { id = "dot_soulblaze_damage", label = "row_dot_soulblaze_damage", cat = "combat",       dir = "asc",  accum = "add", parent = "dot_damage", style = "sub" },
    { id = "dot_burning_damage",   label = "row_dot_burning_damage",   cat = "combat",       dir = "asc",  accum = "add", parent = "dot_damage", style = "sub" },
    { id = "dot_toxin_damage",     label = "row_dot_toxin_damage",     cat = "combat",       dir = "asc",  accum = "add", parent = "dot_damage", style = "sub" },
    { id = "dot_holy_damage",      label = "row_dot_holy_damage",      cat = "combat",       dir = "asc",  accum = "add", parent = "dot_damage", style = "sub" },
    { id = "companion_damage",     label = "row_companion_damage",     cat = "combat",       dir = "asc",  accum = "add", parent = "damage_details", hidden = true, style = "sub" },
    { id = "damage_to_bosses",     label = "row_damage_to_bosses",     cat = "combat",       dir = "asc",  accum = "add", parent = "damage_details", style = "sub" },

    { id = "combat_utility",       label = "row_utility",              cat = "combat",       dir = "asc",  accum = "set", style = "main", no_values = true },
    { id = "headshots",            label = "row_headshots",            cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", style = "sub" },
    { id = "headshots_melee",      label = "row_hits_melee",           cat = "combat",       dir = "asc",  accum = "add", parent = "headshots", style = "sub", exclude = { FIXED_MELEE_ZONE } },
    { id = "headshots_ranged",     label = "row_hits_ranged",          cat = "combat",       dir = "asc",  accum = "add", parent = "headshots", style = "sub", exclude = { FIXED_ZONE } },
    { id = "weakspot_ratio_hits",  label = "row_headshots",            cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", hidden = true, ranked = false, style = "sub", exclude = { FIXED_MELEE_ZONE, FIXED_ZONE } },
    { id = "melee_ranged_hits",    label = "row_headshots",            cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", hidden = true, ranked = false, style = "sub" },
    { id = "critical_hits",        label = "row_critical_hits",        cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", style = "sub" },
    { id = "critical_hits_melee",  label = "row_hits_melee",           cat = "combat",       dir = "asc",  accum = "add", parent = "critical_hits", style = "sub", exclude = { FIXED_MELEE_CRIT } },
    { id = "critical_hits_ranged", label = "row_hits_ranged",          cat = "combat",       dir = "asc",  accum = "add", parent = "critical_hits", style = "sub", exclude = { FIXED_RANGED_CRIT } },
    { id = "melee_hits",           label = "row_headshots",            cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", hidden = true, ranked = false, style = "sub" },
    { id = "ranged_hits",          label = "row_headshots",            cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", hidden = true, ranked = false, style = "sub" },
    { id = "critical_ratio_hits",  label = "row_critical_hits",        cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", hidden = true, ranked = false, style = "sub", exclude = { FIXED_MELEE_CRIT, FIXED_RANGED_CRIT } },
    FIXED_MELEE_ZONE, FIXED_ZONE, FIXED_MELEE_CRIT, FIXED_RANGED_CRIT,
    { id = "enemies_staggered",    label = "row_enemies_staggered",    cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", style = "sub" },
    { id = "debuffs_applied",      label = "row_debuffs_applied",      cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", style = "sub" },
    { id = "enemies_staggered_weighted", label = "row_enemies_staggered", cat = "combat",       dir = "asc",  accum = "add", parent = "combat_utility", hidden = true, style = "sub" },

    { id = "survivability",        label = "row_survivability",        cat = "survival",     dir = "asc",  accum = "set", style = "main", no_values = true },
    { id = "damage_taken",         label = "row_damage_taken",         cat = "survival",     dir = "desc", accum = "diff", parent = "survivability", style = "sub" },
    { id = "melee_attacks_blocked", label = "row_melee_attacks_blocked", cat = "survival",   dir = "asc",  accum = "add",  parent = "survivability", style = "sub" },
    { id = "downs_and_deaths",     label = "row_downs_and_deaths",     cat = "survival",     dir = "desc", accum = "add",  parent = "survivability", style = "sub" },
    { id = "downs",                label = "row_downs",                 cat = "survival",     dir = "desc", accum = "add",  parent = "downs_and_deaths", style = "sub" },
    { id = "deaths",               label = "row_deaths",                cat = "survival",     dir = "desc", accum = "add",  parent = "downs_and_deaths", style = "sub" },
    { id = "revives_and_rescues",  label = "row_revives_and_rescues",   cat = "survival",     dir = "asc",  accum = "add",  parent = "downs_and_deaths", style = "sub" },
    { id = "times_disabled",       label = "row_times_disabled",       cat = "survival",     dir = "desc", accum = "add",  parent = "survivability", style = "sub" },
    { id = "disabled_helped",      label = "row_disabled_helped",       cat = "survival",     dir = "asc",  accum = "add",  parent = "times_disabled", style = "sub" },
    { id = "healthstation_uses",   label = "row_healthstation_uses",   cat = "survival",     dir = "desc", accum = "add",  parent = "survivability", style = "sub" },
    { id = "ammo_pickups",         label = "row_ammo_pickups",         cat = "survival",     dir = "asc",  accum = "add", style = "main", ranked = false },
    { id = "ammo_collected",       label = "row_ammo_collected",       cat = "survival",     dir = "asc",  accum = "add", parent = "ammo_pickups", style = "sub", ranked = false },

    { id = "survival_utility",     label = "row_utility",              cat = "survival",     dir = "asc",  accum = "set", style = "main", no_values = true },
    { id = "combat_ability_uses",  label = "row_combat_ability_uses",  cat = "survival",     dir = "asc",  accum = "add", parent = "survival_utility", style = "sub" },
    { id = "enemies_aggroed",      label = "row_enemies_aggroed",      cat = "survival",     dir = "asc",  accum = "add", parent = "survival_utility", style = "sub" },
    { id = "coherency_uptime",     label = "row_coherency_uptime",     cat = "survival",     dir = "asc",  accum = "set", parent = "survival_utility", style = "sub" },

    { id = "hits_taken",           label = "row_hits_taken",           cat = "fun_facts",    dir = "desc", accum = "add", style = "sub" },
    { id = "highest_hit",          label = "row_highest_hit",          cat = "fun_facts",    dir = "asc",  accum = "max", style = "sub" },
    { id = "teammates_hurt",       label = "row_teammates_hurt",       cat = "fun_facts",    dir = "desc", accum = "add", style = "sub" },

}

for _, category in ipairs({ "lesser", "specials", "elites" }) do
    local parent = category == "lesser" and "lesser_enemies_killed"
        or category == "specials" and "specials_killed"
        or "elites_killed"

    for _, enemy in ipairs(EnemyCatalog[category]) do
        STAT_DEFS[#STAT_DEFS + 1] = {
            id = enemy.stat_id,
            label = enemy.label,
            cat = "combat",
            dir = "asc",
            accum = "add",
            parent = parent,
            style = "sub",
            show_total = true,
        }
    end
end

-- Damage to the enemies each kill row counts, shown beside the kills when enabled in mod options.
local KILL_DAMAGE_STAT_BY_KILL_STAT = {}
local KILL_DAMAGE_STAT_BY_CATEGORY = {}

local function _add_kill_damage_def(kill_stat_id, label)
    local damage_stat_id = kill_stat_id .. "_damage"
    KILL_DAMAGE_STAT_BY_KILL_STAT[kill_stat_id] = damage_stat_id
    STAT_DEFS[#STAT_DEFS + 1] = {
        id = damage_stat_id,
        label = label,
        cat = "combat",
        dir = "asc",
        accum = "add",
        parent = kill_stat_id,
        hidden = true,
        ranked = false,
        style = "sub",
    }

    return damage_stat_id
end

for _, category in ipairs({ "lesser", "specials", "elites" }) do
    local kill_stat_id = category == "lesser" and "lesser_enemies_killed"
        or category == "specials" and "specials_killed"
        or "elites_killed"
    KILL_DAMAGE_STAT_BY_CATEGORY[category] = _add_kill_damage_def(kill_stat_id, "row_" .. kill_stat_id)

    for _, enemy in ipairs(EnemyCatalog[category]) do
        _add_kill_damage_def(enemy.stat_id, enemy.label)
    end
end

local _kill_damage_enabled = false

local CATEGORIES = {
    { key = "combat",       label = "cat_combat"       },
    { key = "survival",     label = "cat_survival"     },
    { key = "fun_facts",    label = "cat_fun_facts"    },
}

local ACCUMULATORS = {
    add  = function(entry, raw) entry.score = entry.score + raw; entry.value = entry.value + raw end,
    diff = function(entry, raw) entry.score = entry.score + math_max(raw - entry.value, 0); entry.value = raw end,
    set  = function(entry, raw) entry.score = raw; entry.value = raw end,
    max  = function(entry, raw) entry.score = math_max(entry.score, raw); entry.value = entry.score end,
}

-- Marks the best and worst scores of the accounts; lower_better ranks the lowest score best.
local function _validate(data, accounts, lower_better)
    local scores, all_same = {}, true
    local first_score = nil
    for aid in pairs(accounts) do
        local s = data[aid] and data[aid].score or 0
        scores[aid] = s
        if first_score == nil then first_score = s
        elseif s ~= first_score then all_same = false end
    end
    if all_same then
        for aid in pairs(accounts) do
            if data[aid] then data[aid].best = false; data[aid].worst = false end
        end
        return
    end
    local high, low = first_score, first_score
    for _, s in pairs(scores) do
        if s > high then high = s end
        if s < low then low = s end
    end
    local best, worst = high, low
    if lower_better then best, worst = low, high end
    for aid, s in pairs(scores) do
        if data[aid] then
            data[aid].best  = (s == best)
            data[aid].worst = (s == worst)
        end
    end
end

local VALIDATORS = {
    asc  = function(data, accounts) _validate(data, accounts, false) end,
    desc = function(data, accounts) _validate(data, accounts, true) end,
}

local _data = {}

local _def_by_id = {}

local _cat_stats = {}

local function _safe_number(value)
    if type(value) ~= "number" then
        return nil
    end

    if value ~= value or value == math_huge or value == -math_huge or value < 0 then
        return nil
    end

    return value
end

local function _copy_data_entry(entry)
    if type(entry) ~= "table" then
        return nil
    end

    local value = _safe_number(entry.value)
    local score = _safe_number(entry.score)

    if not value or not score then
        return nil
    end

    return {
        value = value,
        score = score,
    }
end

local function _copy_stat_table(source)
    if type(source) ~= "table" then
        return nil
    end

    local copy = {}

    for aid, entry in pairs(source) do
        if type(aid) ~= "string" then
            return nil
        end

        local copied_entry = _copy_data_entry(entry)
        if not copied_entry then
            return nil
        end

        copy[aid] = copied_entry
    end

    return copy
end

local function _copy_boss_damage_by_type(source)
    if source == nil then
        return {}
    elseif type(source) ~= "table" then
        return nil
    end

    local copy = {}

    for boss_type, data in pairs(source) do
        if type(boss_type) ~= "string" or type(data) ~= "table" or type(data.values) ~= "table" then
            return nil
        end

        local values = {}
        for aid, damage in pairs(data.values) do
            damage = _safe_number(damage)
            if type(aid) ~= "string" or not damage then
                return nil
            end
            values[aid] = damage
        end

        local count = data.count == nil and 1 or _safe_number(data.count)
        if not count or count < 0 or count ~= math_floor(count) then
            return nil
        end

        local marks = nil
        if type(data.marks) == "table" then
            marks = {}
            for i = 1, #data.marks do
                marks[i] = type(data.marks[i]) == "string" and data.marks[i] or ""
            end
        end

        copy[boss_type] = {
            localization_key = type(data.localization_key) == "string" and data.localization_key or nil,
            breed_localization_key = type(data.breed_localization_key) == "string" and data.breed_localization_key or nil,
            count = count,
            values = values,
            marks = marks,
        }
    end

    return copy
end

function Stats.init()
    for _, def in ipairs(STAT_DEFS) do
        _def_by_id[def.id] = def
        _data[def.id] = {}
        def.children = nil
    end

    for _, def in ipairs(STAT_DEFS) do
        if def.parent then
            local parent = _def_by_id[def.parent]
            if parent then
                parent.children = parent.children or {}
                parent.children[#parent.children + 1] = def
                def.depth = (parent.depth or 0) + 1
            end
        else
            def.depth = 0
        end
    end

    for _, cat in ipairs(CATEGORIES) do
        local list = {}
        for _, def in ipairs(STAT_DEFS) do
            if def.cat == cat.key and not def.parent then
                list[#list + 1] = def
            end
        end
        _cat_stats[cat.key] = list
    end
end

function Stats.record(stat_id, aid, raw)
    if type(raw) ~= "number" or raw < 0 then return end
    local d = _data[stat_id]
    if not d then return end
    local def = _def_by_id[stat_id]
    local entry = d[aid] or { value = 0, score = 0 }
    ACCUMULATORS[def.accum](entry, raw)
    d[aid] = entry
end

function Stats.rebaseline_diff(stat_id, aid, raw)
    local def = _def_by_id[stat_id]
    local data = _data[stat_id]
    raw = _safe_number(raw)
    if not def or def.accum ~= "diff" or not data or type(aid) ~= "string" or not raw then
        return false
    end

    local entry = data[aid] or { value = 0, score = 0 }
    entry.value = raw
    data[aid] = entry

    return true
end

function Stats.ensure_entries(account_ids)
    for _, def in ipairs(STAT_DEFS) do
        if not def.sparse then
            local d = _data[def.id]
            for aid in pairs(account_ids) do
                if not d[aid] then d[aid] = { value = 0, score = 0 } end
            end
        end
    end
end

function Stats.validate(account_ids)
    External.validate(account_ids)
    for _, def in ipairs(STAT_DEFS) do
        if def.ranked ~= false then
            VALIDATORS[def.dir](_data[def.id], account_ids)
        end
    end
end

function Stats.clear()
    External.reset()
    for _, def in ipairs(STAT_DEFS) do
        table_clear(_data[def.id])
    end
    table_clear(_killed_units)
    table_clear(_companion_killed_units)
    table_clear(_scripted_death_hitters)
    Stats.clear_boss_data()
end

function Stats.has_active_run_data()
    if External.has_data() then return true end
    for _, def in ipairs(STAT_DEFS) do
        for _, entry in pairs(_data[def.id]) do
            if entry and ((entry.value or 0) ~= 0 or (entry.score or 0) ~= 0) then
                return true
            end
        end
    end

    return false
end

function Stats.export_active_run()
    local stats = {}

    for _, def in ipairs(STAT_DEFS) do
        local copied = _copy_stat_table(_data[def.id])
        if copied then
            stats[def.id] = copied
        end
    end

    return {
        version = 1,
        stats = stats,
        external = External.export(),
        boss_damage_by_type = _copy_boss_damage_by_type(_boss_damage_by_type) or {},
    }
end

-- Copies a snapshot's stat tables, or nil when one is invalid. Runs saved before Other damage
-- existed derive it from the damage split.
local function _copy_snapshot_stats(saved)
    local copied = {}

    for _, def in ipairs(STAT_DEFS) do
        local source = saved[def.id]
        if source ~= nil then
            source = _copy_stat_table(source)
            if not source then return nil end
        else
            source = {}
        end
        copied[def.id] = source
    end

    if saved.other_damage == nil then
        for aid, damage_entry in pairs(copied.damage_dealt) do
            local melee_entry = copied.melee_damage[aid]
            local ranged_entry = copied.ranged_damage[aid]
            local other = math_max(damage_entry.score
                - (melee_entry and melee_entry.score or 0)
                - (ranged_entry and ranged_entry.score or 0), 0)
            copied.other_damage[aid] = { value = other, score = other }
        end
    end

    return copied
end

function Stats.import_active_run(snapshot)
    if type(snapshot) ~= "table" or snapshot.version ~= 1 or type(snapshot.stats) ~= "table" then
        return false
    end

    if not External.validate_snapshot(snapshot.external) then return false end

    local imported = _copy_snapshot_stats(snapshot.stats)
    if not imported then
        return false
    end

    local boss_damage_by_type = _copy_boss_damage_by_type(snapshot.boss_damage_by_type)
    if not boss_damage_by_type then
        return false
    end

    Stats.clear()

    for _, def in ipairs(STAT_DEFS) do
        local target = _data[def.id]
        for aid, entry in pairs(imported[def.id]) do
            target[aid] = entry
        end
    end

    _boss_damage_by_type = boss_damage_by_type
    External.restore(snapshot.external)

    return true
end

local function _safe_sum(a, b)
    return _safe_number((a or 0) + (b or 0))
end

function Stats.merged_active_run(snapshot)
    if type(snapshot) ~= "table" or snapshot.version ~= 1 or type(snapshot.stats) ~= "table" then
        return false
    end

    local merged_external = External.merge_snapshot(snapshot.external)
    if not merged_external then return false end

    local saved_stats = _copy_snapshot_stats(snapshot.stats)
    if not saved_stats then return false end

    local merged = Stats.export_active_run()
    merged.external = merged_external

    for _, def in ipairs(STAT_DEFS) do
        local target = merged.stats[def.id]
        for aid, saved in pairs(saved_stats[def.id]) do
            local current = target[aid]
            if not current then
                target[aid] = saved
            elseif def.accum == "add" then
                local value = _safe_sum(saved.value, current.value)
                local score = _safe_sum(saved.score, current.score)
                if not value or not score then return false end
                target[aid] = { value = value, score = score }
            elseif def.accum == "diff" then
                local score = _safe_sum(saved.score, current.score)
                if not score then return false end
                target[aid] = { value = current.value, score = score }
            elseif def.accum == "max" and saved.score > current.score then
                target[aid] = saved
            end
        end
    end

    local saved_bosses = _copy_boss_damage_by_type(snapshot.boss_damage_by_type)
    if not saved_bosses then return false end
    for boss_type, saved in pairs(saved_bosses) do
        local current = merged.boss_damage_by_type[boss_type]
        if not current then
            merged.boss_damage_by_type[boss_type] = saved
        else
            current.localization_key = current.localization_key or saved.localization_key
            current.breed_localization_key = current.breed_localization_key or saved.breed_localization_key
            current.count = math_max(current.count, saved.count)
            -- The saved bosses first; a boss in both lists stays once when its marks are the same.
            if saved.marks then
                local marks = saved.marks
                for i = 1, current.marks and #current.marks or 0 do
                    local entry, known = current.marks[i], false
                    for j = 1, #marks do
                        known = known or marks[j] == entry
                    end
                    if not known then
                        marks[#marks + 1] = entry
                    end
                end
                current.marks = marks
            end
            for aid, damage in pairs(saved.values) do
                local total = _safe_sum(damage, current.values[aid])
                if not total then return false end
                current.values[aid] = total
            end
        end
    end

    return merged
end

function Stats.merge_active_run(snapshot)
    local merged = Stats.merged_active_run(snapshot)

    return type(merged) == "table" and Stats.import_active_run(merged) or false
end


local function _boss_breakdown_rows()
    local rows = {}
    local boss_types = {}

    for boss_type in pairs(_boss_damage_by_type) do
        boss_types[#boss_types + 1] = boss_type
    end
    table.sort(boss_types)

    for _, boss_type in ipairs(boss_types) do
        local source = _boss_damage_by_type[boss_type]
        local special_label = BOSS_TYPE_LABELS[boss_type]
        local label = special_label or BOSS_BREED_LABELS[boss_type]
        local values = {}
        local account_ids = {}

        for aid in pairs(_data.damage_to_bosses) do
            local damage = source.values[aid] or 0
            values[aid] = { value = damage, score = damage }
            account_ids[aid] = true
        end

        VALIDATORS.asc(values, account_ids)
        rows[#rows + 1] = {
            id = "boss_damage_type_" .. boss_type,
            parent = "damage_to_bosses",
            depth = 2,
            style = "sub",
            boss_detail = true,
            boss_type = boss_type,
            count = not special_label and source.count or nil,
            label = label,
            engine_localization_key = not label and source.localization_key or nil,
            values = values,
        }

        -- One row per boss that carried Grudge Marks, numbered when the type has several bosses.
        local marks = source.marks
        for i = 1, marks and #marks or 0 do
            if marks[i] ~= "" then
                rows[#rows + 1] = {
                    id = "boss_marks_" .. boss_type .. "_" .. i,
                    parent = "boss_damage_type_" .. boss_type,
                    depth = 3,
                    style = "sub",
                    boss_detail = true,
                    no_values = true,
                    ranked = false,
                    boss_marks = marks[i],
                    boss_marks_index = #marks > 1 and i or nil,
                }
            end
        end
    end

    return rows
end

function Stats.sections()
    local result = {}

    local function append_row(rows, row)
        if not row.hidden then
            rows[#rows + 1] = row

            if row.id == "damage_to_bosses" then
                local boss_rows = _boss_breakdown_rows()
                for i = 1, #boss_rows do
                    rows[#rows + 1] = boss_rows[i]
                end
            end
        end

        for _, child in ipairs(row.children or {}) do
            append_row(rows, child)
        end
    end

    for _, cat in ipairs(CATEGORIES) do
        local parents = _cat_stats[cat.key]
        local rows = {}

        for _, p in ipairs(parents) do
            append_row(rows, p)
        end

        if #rows > 0 then
            result[#result + 1] = { category = cat, rows = rows }
        end
    end
    return External.inject(result)
end

function Stats.data_for(stat_id)
    return _data[stat_id]
end

function Stats.set_kill_damage_enabled(enabled)
    _kill_damage_enabled = enabled == true
end

function Stats.kill_damage_values(stat_id)
    local damage_stat_id = _kill_damage_enabled and KILL_DAMAGE_STAT_BY_KILL_STAT[stat_id]
    if not damage_stat_id then
        return nil
    end

    local values = {}
    for aid, entry in pairs(_data[damage_stat_id]) do
        values[aid] = entry.score or 0
    end

    return values
end

function Stats.hit_percentage(numerator_id, denominator_id, aid)
    local numerator, denominator = _data[numerator_id][aid], _data[denominator_id][aid]
    if not numerator or not denominator or numerator.score == 0 then return 0 end
    local matches, hits = numerator.score, denominator.score
    local excluded = _def_by_id[numerator_id].exclude
    if excluded then
        for i = 1, #excluded do
            local entry = _data[excluded[i].id][aid]
            if entry then hits, matches = hits - entry.value, matches - entry.score end
        end
    end
    return hits > 0 and matches / hits * 100 or 0
end

function Stats.hit_percentage_values(stat_id)
    local detail = HIT_DETAIL_STATS[stat_id]
    local numerator_id = detail and stat_id or stat_id == "headshots" and "weakspot_ratio_hits"
        or stat_id == "critical_hits" and "critical_ratio_hits"
    if not numerator_id then
        return nil
    end

    local values = {}
    local denominator_id = detail and detail.denominator or "melee_ranged_hits"
    for aid in pairs(_data[denominator_id]) do
        values[aid] = Stats.hit_percentage(numerator_id, denominator_id, aid)
    end

    return values
end

-- Row fields a saved scoreboard keeps.
local SNAPSHOT_ROW_FIELDS = {
    "id", "label", "label_text", "engine_localization_key", "boss_detail", "boss_type", "boss_marks",
    "boss_marks_index", "count", "parent", "depth",
    "style", "show_total", "ranked", "no_values", "suffix", "decimals", "external", "external_group", "placement",
    "group", "value_type", "accumulation", "ranking", "collapsible", "collapsed_by_default", "full_width",
    "height_scale", "font_scale",
}

function Stats.snapshot_sections(account_ids, sections)
    local result = {}
    sections = sections or Stats.sections()

    for _, section in ipairs(sections) do
        local snapshot_rows = {}

        for _, row in ipairs(section.rows) do
            local snapshot_row = { values = {} }
            for i = 1, #SNAPSHOT_ROW_FIELDS do
                local field = SNAPSHOT_ROW_FIELDS[i]
                snapshot_row[field] = row[field]
            end
            local percentage_values = Stats.hit_percentage_values(row.id)
            if percentage_values then
                snapshot_row.percentage_values = {}
            end
            local kill_damage_values = not row.values and Stats.kill_damage_values(row.id)
            if kill_damage_values then
                snapshot_row.damage_values = {}
            end

            for aid in pairs(row.external and row.values or account_ids) do
                local row_value = nil

                if row.values then
                    local value = row.values[aid]

                    if type(value) == "table" then
                        row_value = {
                            score = value.score or value.value or 0,
                            best = value.best or value.is_best or false,
                            worst = value.worst or value.is_worst or false,
                        }
                    elseif value ~= nil or not row.external then
                        row_value = {
                            score = value or 0,
                            best = false,
                            worst = false,
                        }
                    end
                elseif row.id and _data[row.id] then
                    local data = _data[row.id][aid]

                    row_value = {
                        score = data and data.score or 0,
                        best = data and data.best or false,
                        worst = data and data.worst or false,
                    }
                end

                if row_value then
                    snapshot_row.values[aid] = row_value
                end
                if percentage_values then
                    snapshot_row.percentage_values[aid] = percentage_values[aid] or 0
                end
                if kill_damage_values then
                    snapshot_row.damage_values[aid] = kill_damage_values[aid] or 0
                end
            end

            snapshot_rows[#snapshot_rows + 1] = snapshot_row
        end

        result[#result + 1] = {
            category = {
                key = section.category.key,
                label = section.category.label,
                label_text = section.category.label_text,
                uppercase = section.category.uppercase,
            },
            rows = snapshot_rows,
        }
    end

    return result
end

function Stats.is_enemy_detail(stat_id)
    return ENEMY_DETAIL_STATS[stat_id] == true
end

-- The parent row's id for a melee or ranged hit row, else nil.
function Stats.hit_detail_parent(stat_id)
    local detail = HIT_DETAIL_STATS[stat_id]
    return detail and detail.parent or nil
end

function Stats.is_dot_detail(stat_id)
    return DOT_DETAIL_STATS[stat_id] == true
end

-- The names of a joined marks text, in the game's language. A text that is no localization key
-- (a mark the backend named) is shown as it is.
function Stats.boss_marks_names(marks)
    local names = {}
    if type(marks) ~= "string" then
        return names
    end

    for key in string.gmatch(marks, "[^" .. BOSS_MARKS_SEPARATOR .. "]+") do
        local name = key
        if string.sub(key, 1, 4) == "loc_" then
            name = engine_text(key) or string.gsub(string.gsub(key, "^loc_grudge_marks_", ""), "_", " ")
        end
        names[#names + 1] = name
    end

    return names
end

function Stats.is_other_detail(stat_id)
    return OTHER_DETAIL_STATS[stat_id] == true
end

function Stats.seed_enemy_health(unit, max_health)
    if not unit or not max_health or max_health <= 0 then return end
    local enemy_health = mod._enemy_health
    if not enemy_health[unit] then
        enemy_health[unit] = max_health
    end
end

function Stats.classify_kill(breed_name, aid)
    local enemy = ENEMY_BY_BREED[breed_name]

    if BOSSES[breed_name] then
        return false
    elseif enemy and enemy.category == "lesser" then
        Stats.record("lesser_enemies_killed", aid, 1)
        Stats.record(enemy.stat_id, aid, 1)
    elseif enemy and enemy.category == "specials" then
        Stats.record("specials_killed", aid, 1)
        Stats.record(enemy.stat_id, aid, 1)
    elseif enemy and enemy.category == "elites" then
        Stats.record("elites_killed", aid, 1)
        Stats.record(enemy.stat_id, aid, 1)
        if RANGED_ELITES[breed_name] then
            Stats.record("ranged_elites_killed", aid, 1)
        elseif MELEE_ELITES[breed_name] then
            Stats.record("melee_elites_killed", aid, 1)
        end
    elseif RANGED_ELITES[breed_name] then
        -- An elite without its own row (the Radio Operator).
        Stats.record("elites_killed", aid, 1)
        Stats.record("ranged_elites_killed", aid, 1)
    end
    return true
end

function Stats.record_kill_from_death(attacked_unit, last_hitter_account_id)
    if not attacked_unit then return end

    local ud = ScriptUnit.has_extension(attacked_unit, "unit_data_system")
    local breed = ud and ud:breed()
    if not breed or not Breed.is_minion(breed) then return end

    local aid = last_hitter_account_id
    if not aid then return end

    if _killed_units[attacked_unit] then return end

    _killed_units[attacked_unit] = true
    Stats.record("total_kills", aid, 1)
    Stats.classify_kill(breed.name, aid)
end

function Stats.clear_scripted_deaths()
    table_clear(_scripted_death_hitters)
end

-- Calls on_death(unit, account_id) once for each watched unit whose health reached zero.
function Stats.update_scripted_deaths(on_death)
    if next(_scripted_death_hitters) == nil then
        return
    end

    for unit, aid in pairs(_scripted_death_hitters) do
        if _killed_units[unit] or not Unit.alive(unit) then
            _scripted_death_hitters[unit] = nil
        else
            local hp_ext = ScriptUnit.has_extension(unit, "health_system")
            if hp_ext and hp_ext:current_health_percent() <= 0 then
                _scripted_death_hitters[unit] = nil
                on_death(unit, aid)
            end
        end
    end
end

-- Attack RPCs can arrive before client health replication; keep a local balance
-- so a stale health value cannot turn the killing blow into extra damage.
-- Returns the damage that came off the unit's health. Non-player hits also call this.
function Stats.apply_enemy_damage(attacked_unit, damage, attack_result, enemy_health, breed)
    local actual = damage or 0
    if attack_result ~= "damaged" and attack_result ~= "died"
        and not (actual > 0 and UNCONFIRMED_HEALTH_RESULTS[attack_result]) then
        return actual
    end

    -- The report carries the damage before the server's per-hit clamp (attack.lua:512,
    -- damage.lua:58-64): the Prophet of Decay takes at most 2.5 % of its health per hit, the twin
    -- captains 20 %. Unclamped, the first big hits would use up the whole balance.
    local hit_clamp = breed and breed.clamp_health_percent_damage
    if hit_clamp then
        local hp_ext = ScriptUnit.has_extension(attacked_unit, "health_system")
        local max_health = hp_ext and hp_ext:max_health()
        if max_health then
            actual = math_min(actual, max_health * hit_clamp)
        end
    end

    local current_health = enemy_health[attacked_unit]
    if not current_health then
        local hp_ext = ScriptUnit.has_extension(attacked_unit, "health_system")
        local max_health = hp_ext and hp_ext:max_health()
        local replicated_health = hp_ext and hp_ext:current_health()
        current_health = replicated_health and replicated_health + actual or max_health or actual
        if max_health then
            current_health = math_min(current_health, max_health)
        end
    elseif attack_result == "damaged" and actual > current_health and breed
        and not NO_HEALTH_RESYNC[breed.name] then
        -- The unit survived more than its balance, so the server healed it: resync.
        -- Bosses heal too (the Grudge Marks life steal and health regeneration). The Prophet
        -- of Decay is left out: its phase floors apply less than the report carries.
        -- Zero replicated health keeps the balance.
        local hp_ext = ScriptUnit.has_extension(attacked_unit, "health_system")
        local replicated_health = hp_ext and hp_ext:current_health()
        if replicated_health and replicated_health > 0 then
            current_health = math_min(replicated_health + actual, hp_ext:max_health() or math_huge)
        end
    end

    actual = math_min(actual, current_health)
    enemy_health[attacked_unit] = attack_result == "died" and nil or current_health - actual
    return actual
end

-- Only these hidden pairs use value for excluded attempts and score for excluded successes.
local function _exclude_from_rate(def, aid, matched)
    local data = _data[def.id]
    local entry = data[aid] or { value = 0, score = 0 }
    entry.value = entry.value + 1
    if matched then entry.score = entry.score + 1 end
    data[aid] = entry
end

-- known_breed: the attacked unit's breed when the caller already read it.
function Stats.handle_attack(aid, damage_profile, attacked_unit, hit_weakspot, damage, attack_result, attack_type, enemy_health, is_critical_strike, known_breed)
    if not attacked_unit then
        return
    end

    attack_type = _reported_attack_type(damage_profile, attack_type)

    -- Haymaker and Hyper-Critical report a second hit for the enemy's full health.
    -- Keep its damage and kill credit. Hyper-Critical shares the default profile.
    local profile_name = damage_profile and damage_profile.name
    local execute = attack_type == "melee" and (profile_name == "killing_blow"
        or (profile_name == "default" and is_critical_strike and attack_result == "died"))
    if hit_weakspot and not execute then
        Stats.record("headshots", aid, 1)
    end

    local breed = known_breed
    if breed == nil then
        local ud = ScriptUnit.has_extension(attacked_unit, "unit_data_system")
        breed = ud and ud:breed()
    end
    if not breed or not Breed.is_minion(breed) then
        return
    end

    -- The servo skull's shots and flames are reported as ranged; they count as companion
    -- damage, not as the player's own ranged hits.
    local companion_attack = is_companion_attack(damage_profile, attack_type)
    local melee_or_ranged = not companion_attack and (attack_type == "melee" or attack_type == "ranged")
    local weapon_hit = melee_or_ranged and not execute
    if weapon_hit and (damage or 0) > 0 and attack_result ~= "redirected" then
        -- The reported damage, overkill included.
        Stats.record("highest_hit", aid, damage)
    end
    local eligible = weapon_hit and not NON_HIT_ATTACK_RESULTS[attack_result]
    ---@type table|boolean|nil
    local skipped = eligible and EXCLUDE_FROM_HIT_RATES[profile_name]
    if skipped == nil and damage_profile and damage_profile.sticky_attack then
        skipped = BOTH_MELEE
    end
    if eligible and skipped ~= true then
        local melee = attack_type == "melee"
        Stats.record("melee_ranged_hits", aid, 1)
        Stats.record(melee and "melee_hits" or "ranged_hits", aid, 1)
        if hit_weakspot then
            Stats.record("weakspot_ratio_hits", aid, 1)
            Stats.record(melee and "headshots_melee" or "headshots_ranged", aid, 1)
        end
        local crit = is_critical_strike and (damage or 0) > 0
        if crit then
            Stats.record("critical_ratio_hits", aid, 1)
            Stats.record(melee and "critical_hits_melee" or "critical_hits_ranged", aid, 1)
        end
        if skipped and skipped.kind == attack_type then
            if skipped == FIXED_ZONE or skipped.both then
                _exclude_from_rate(melee and FIXED_MELEE_ZONE or FIXED_ZONE, aid, hit_weakspot)
            end
            if skipped ~= FIXED_ZONE then
                _exclude_from_rate(melee and FIXED_MELEE_CRIT or FIXED_RANGED_CRIT, aid, crit)
            end
        end
    end

    if is_critical_strike and not execute and (damage or 0) > 0 then
        Stats.record("critical_hits", aid, 1)
    end

    local bn = breed.name

    if breed.has_scripted_death_sequence and (damage or 0) > 0 and not _killed_units[attacked_unit] then
        _scripted_death_hitters[attacked_unit] = aid
    end

    local actual = Stats.apply_enemy_damage(attacked_unit, damage, attack_result, enemy_health, breed)

    local boss_result = nil
    local dot_stat_id = DOT_PROFILES[profile_name]
    Stats.record("damage_dealt", aid, actual)
    if melee_or_ranged and attack_type == "ranged" then
        Stats.record("ranged_damage", aid, actual)
    elseif melee_or_ranged then
        Stats.record("melee_damage", aid, actual)
    else
        Stats.record("other_damage", aid, actual)
        local other_stat_id = dot_stat_id and "other_dot_damage"
            or companion_attack and "other_companion_damage"
            or OTHER_DAMAGE_BY_ATTACK_TYPE[attack_type]
            or "other_misc_damage"
        Stats.record(other_stat_id, aid, actual)
    end
    if dot_stat_id then
        Stats.record("dot_damage", aid, actual)
        Stats.record(dot_stat_id, aid, actual)
    end
    if companion_attack then
        Stats.record("companion_damage", aid, actual)
    end
    if bn == "chaos_mutator_ritualist" and actual > 0 then
        local boss_unit, boss_breed = _hexbound_boss_for_ritualist(attacked_unit)
        if boss_unit then
            Stats.record("damage_to_bosses", aid, actual)
            Stats.record_boss_damage(boss_unit, aid, actual)
            _record_boss_type_damage(boss_unit, boss_breed, aid, actual)
        end
    end
    if BOSSES[bn] then
        Stats.record("damage_to_bosses", aid, actual)
        Stats.record_boss_damage(attacked_unit, aid, actual)
        _record_boss_type_damage(attacked_unit, breed, aid, actual)
    elseif _kill_damage_enabled and actual > 0 then
        local enemy = ENEMY_BY_BREED[bn]
        if enemy then
            Stats.record(KILL_DAMAGE_STAT_BY_CATEGORY[enemy.category], aid, actual)
            Stats.record(KILL_DAMAGE_STAT_BY_KILL_STAT[enemy.stat_id], aid, actual)
        elseif RANGED_ELITES[bn] then
            Stats.record(KILL_DAMAGE_STAT_BY_CATEGORY.elites, aid, actual)
        end
    end

    if attack_result == "died" then
        if companion_attack and not _companion_killed_units[attacked_unit] then
            _companion_killed_units[attacked_unit] = true
            Stats.record("companion_kills", aid, 1)
        end

        if _killed_units[attacked_unit] then
            return boss_result
        end
        _killed_units[attacked_unit] = true

        Stats.record("total_kills", aid, 1)
        if BOSSES[bn] then
            boss_result = Stats.finalize_boss_encounter(attacked_unit)
        else
            Stats.classify_kill(bn, aid)
        end
    end

    return boss_result
end

-- An attack report on a player. Its damage is health and corruption only; toughness is not in it.
-- Damage over time and area ticks (no attack type, or buff) are not hits.
function Stats.handle_player_attacked(attacker_aid, attacked_aid, damage, attack_result, attack_type, damage_profile)
    attack_type = _reported_attack_type(damage_profile, attack_type)
    if attack_type == nil or attack_type == "buff" then
        return
    end

    local hurt_health = (damage or 0) > 0
    if hurt_health then
        Stats.record("hits_taken", attacked_aid, 1)
    end

    -- Players can only hurt each other with profiles that allow friendly fire: barrels, and
    -- a poxburster explosion credited to the player who pushed or killed it.
    if attacker_aid and attacker_aid ~= attacked_aid
            and (hurt_health or TOUGHNESS_ATTACK_RESULTS[attack_result]) then
        Stats.record("teammates_hurt", attacker_aid, 1)
    end
end

return Stats

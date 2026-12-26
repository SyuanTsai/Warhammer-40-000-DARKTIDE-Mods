-- Damage and debuffs the game does not name a player for.
--
-- Ownerless debuffs: some talents add a debuff to an enemy with no usable owner, so a client sees no
-- player behind it and its ticks arrive with no attacker. It goes to the player whose attack report on
-- that enemy is closest in time to the debuff (or, for a debuff a talent puts on whoever hits its
-- player, whom the enemy hit). The debuff and the report can arrive in either order.
-- Owner gone: a debuff keeps ticking after its owner unit is destroyed (a dead player's body is removed
-- after 5 s, a player leaves, a grenade's cloud ends), and the server then sends the ticks with no
-- attacker (attack.lua, ALIVE[attacking_unit]). They go to the player behind the debuff's instance.
-- Grudge Marks: Flesh-Bound and Sacrificer move half of a boss's damage to another enemy without an
-- attack report; see on_boss_hit.
local pairs = pairs
local next = next
local math_abs = math.abs
local math_min = math.min
local string_sub = string.sub

-- Key prefix for a player whom the enemy hit; without it the player attacked the enemy.
local VICTIM = "victim:"
-- The reports that can have added a talent's debuff: any, or a hit of that attack type that the enemy
-- survived (the talents' check_proc_func).
local ANY = {}
local MELEE, RANGED, MELEE_OR_RANGED = { melee = true }, { ranged = true }, { melee = true, ranged = true }

-- template name -> {
--     ownerless = candidates when the game passed no owner_unit,
--     foreign = candidates when it passed one that is no player's,
-- }
-- candidates: archetype name -> true, or { [talent] = reports } of which one talent is enough.
local SOURCELESS_DEBUFFS = {
    -- Skitarii servo skull hack.
    cryptic_servo_skull_debuff = {
        ownerless = { cryptic = true },
        foreign = { cryptic = true },
    },
    flamer_assault = {
        ownerless = {
            -- Zealot Fire and Fury: game 1.13.0 adds the burn with no owner_unit
            -- (zealot_buff_templates, zealot_resist_death_fire).
            zealot = { zealot_resist_death_fire = MELEE_OR_RANGED },
            -- Dauntless: Purifying Flame (dauntless_passive_burn_on_melee_hit) and Burning Fury
            -- (dauntless_passive_first_target_hit_gets_burn) pass the Player, not its unit, as
            -- owner_unit (`local player_unit = template_context.player`, dauntless_buff_templates),
            -- which no client can resolve; a ranged hit on a burning enemy adds a burn stack
            -- with no owner_unit at all (dauntless_passive_shooting_burning_enemy_gives_burn).
            dauntless = {
                dauntless_passive_burn_on_melee_hit = MELEE,
                dauntless_passive_first_target_hit_gets_burn = MELEE,
                dauntless_passive_shooting_burning_enemy_gives_burn = RANGED,
            },
        },
        -- Skitarii servo skull flamer: the owner is the skull. Its burns always have an owner
        -- (bt_shoot_flames_action, cryptic_servo_skull_order), so an ownerless one is never a Skitarii's.
        foreign = { cryptic = true },
    },
    holy = {
        -- Dauntless: an enemy that damages her gets holy stacks with the talent buff's own
        -- owner_unit, which a talent buff does not have (player_unit_talent_extension adds it
        -- with from_talent only; dauntless_passive_sanctification_toughness_damage_taken).
        ownerless = {
            [VICTIM .. "dauntless"] = { dauntless_passive_sanctification_toughness_damage_taken = ANY },
        },
    },
}

-- Every damage over time a player puts on an enemy: template name -> damage profile of its ticks
-- (weapon_buff_templates, hordes_buff_templates, hordes_legendary_broker_buff_templates).
-- The holy grenade's cloud adds `holy` with the cloud unit as owner (smoke_fog_extension on_unit_enter),
-- which is destroyed and gives up its player when the cloud ends (smoke_fog_unit_template).
local OWNED_DOT_PROFILES = {
    holy = "dauntless_holy_damage",
    flamer_assault = "burning",
    hordes_ailment_minion_burning = "burning",
    phosphor_burn = "phosphor_burning",
    warp_fire = "warpfire",
    bleed = "bleeding",
    bleed_long = "bleeding",
    dauntless_holy_grenade_dot = "bleeding",
    hordes_ailment_minion_bleed = "bleeding",
    hordes_ailment_infinite_minion_bleed = "bleeding",
    neurotoxin_interval_buff = "toxin_variant_1",
    neurotoxin_interval_buff2 = "toxin_variant_2",
    neurotoxin_interval_buff3 = "toxin_variant_3",
    exploding_toxin_interval_buff = "toxin_variant_3",
    hordes_buff_broker_self_propagating_toxin_debuff = "horde_mode_self_propagating_toxin",
}

-- The proc adds the debuff in the hit's fixed frame or the next, and the reports follow at most 64 a
-- frame (attack_report_manager MAX_UPDATES_PER_FRAME), so in a big fight the report can come well after.
local ATTRIBUTION_WINDOW = 0.5

local DOT_TEMPLATES_BY_PROFILE = {}
for template_name, profile_name in pairs(OWNED_DOT_PROFILES) do
    local templates = DOT_TEMPLATES_BY_PROFILE[profile_name] or {}
    DOT_TEMPLATES_BY_PROFILE[profile_name] = templates
    templates[#templates + 1] = template_name
end

local TRACKED_ARCHETYPES = {}
local TRACKED_VICTIMS = {} -- archetype name -> its candidate key
local TALENTS_BY_KEY = {}
for _, entry in pairs(SOURCELESS_DEBUFFS) do
    for _, candidates in pairs(entry) do
        for key, requirement in pairs(candidates) do
            if requirement ~= true then
                TALENTS_BY_KEY[key] = requirement
            end
            if string_sub(key, 1, #VICTIM) == VICTIM then
                TRACKED_VICTIMS[string_sub(key, #VICTIM + 1)] = key
            else
                TRACKED_ARCHETYPES[key] = true
            end
        end
    end
end

local Sourceless = {}

-- enemy unit -> candidate key -> account id -> last report time, tie order and last hit per talent.
-- A RemotePlayer can be deleted before the debuff arrives, even inside the attribution window.
local _recent_attacks = setmetatable({}, { __mode = "k" })
local _pending = setmetatable({}, { __mode = "k" })         -- enemy unit -> template name -> pending debuff
local _dot_owners = setmetatable({}, { __mode = "k" })      -- enemy unit -> template name -> account id
local _report_order = 0
local _recorder

local function _clear(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

-- The time of the last report in record that can have added the debuff, or nil.
local function _qualifying_time(requirement, record)
    if requirement == true then
        return record.t
    end

    local latest
    for talent in pairs(requirement) do
        local t = record[talent]
        if t and (not latest or t > latest) then
            latest = t
        end
    end

    return latest
end

local function _apply(unit, template_name, pending, aid)
    if pending.counts_debuff and _recorder then
        _recorder("debuffs_applied", aid, 1)
    end

    if pending.owns_dot then
        local owners = _dot_owners[unit]
        if not owners then
            owners = {}
            _dot_owners[unit] = owners
        end
        owners[template_name] = aid
    end
end

-- The candidate whose report is closest to t, of two at the same time the first, and the time between.
local function _closest_candidate(unit, candidates, t)
    local attacks = _recent_attacks[unit]
    if not attacks then
        return nil
    end

    local best_aid, best_gap, best_order
    for key, requirement in pairs(candidates) do
        local records = attacks[key]
        if records then
            for aid, record in pairs(records) do
                local report_t = t - record.t <= ATTRIBUTION_WINDOW and _qualifying_time(requirement, record)
                local gap = report_t and math_abs(t - report_t)
                if gap and gap <= ATTRIBUTION_WINDOW
                        and (not best_gap or gap < best_gap or gap == best_gap and record.order < best_order) then
                    best_aid, best_gap, best_order = aid, gap, record.order
                end
            end
        end
    end

    return best_aid, best_gap
end

function Sourceless.set_recorder(recorder)
    _recorder = recorder
end

-- Only attacks by a listed archetype can attribute a debuff; others need not be recorded.
function Sourceless.tracks_archetype(archetype_name)
    return archetype_name ~= nil and TRACKED_ARCHETYPES[archetype_name] == true
end

-- Only an enemy's hits on a listed archetype can attribute a debuff put on that enemy.
function Sourceless.tracks_victim(archetype_name)
    return archetype_name ~= nil and TRACKED_VICTIMS[archetype_name] ~= nil
end

function Sourceless.is_sourceless(template_name)
    return template_name ~= nil and SOURCELESS_DEBUFFS[template_name] ~= nil
end

function Sourceless.is_owned_dot(template_name)
    return template_name ~= nil and OWNED_DOT_PROFILES[template_name] ~= nil
end

-- A new instance of an owned debuff was created on an enemy. aid: the player behind its owner
-- unit, or nil when the owner is no player's; the previous instance's player is forgotten.
function Sourceless.on_dot_created(unit, template_name, aid)
    if not unit or not OWNED_DOT_PROFILES[template_name] then
        return
    end

    local owners = _dot_owners[unit]
    if not owners then
        if not aid then
            return
        end
        owners = {}
        _dot_owners[unit] = owners
    end
    owners[template_name] = aid
end

-- A debuff was added to an enemy without a player owner.
-- created: the add created a new buff instance rather than a stack on an existing one.
-- ownerless: the game passed no owner_unit, so the debuff's ticks have no attacker.
-- counts_debuff: the add counts toward Debuffs applied once attributed.
-- Returns the account id when it can be attributed now.
function Sourceless.on_debuff_added(unit, template_name, created, ownerless, counts_debuff, t)
    local entry = SOURCELESS_DEBUFFS[template_name]
    local candidates = entry and (ownerless and entry.ownerless or not ownerless and entry.foreign)
    if not candidates or not unit or not t then
        return nil
    end

    local owns_dot = created and ownerless and OWNED_DOT_PROFILES[template_name] ~= nil
    if owns_dot then
        -- A new instance replaces the previous one; its ticks must not go to the old owner.
        local owners = _dot_owners[unit]
        if owners then
            owners[template_name] = nil
        end
    end

    if not counts_debuff and not owns_dot then
        return nil
    end

    local pending = {
        candidates = candidates,
        counts_debuff = counts_debuff,
        owns_dot = owns_dot,
        t = t,
    }

    local aid, gap = _closest_candidate(unit, candidates, t)
    if aid then
        _apply(unit, template_name, pending, aid)
        if not owns_dot or gap == 0 then
            return aid
        end
        -- An earlier hit for now: the report of the hit that added it may still come, and is closer.
        pending.counts_debuff = false
        pending.gap = gap
    end

    local pending_by_template = _pending[unit]
    if not pending_by_template then
        pending_by_template = {}
        _pending[unit] = pending_by_template
    end

    local previous = pending_by_template[template_name]
    if not aid and previous and previous.candidates == candidates and t - previous.t <= ATTRIBUTION_WINDOW then
        previous.counts_debuff = previous.counts_debuff or counts_debuff
        previous.owns_dot = previous.owns_dot or owns_dot
    else
        pending_by_template[template_name] = pending
    end

    return aid
end

-- A player and an enemy met in an attack report; key says which way (VICTIM).
local function _note(unit, key, aid, talents, t, survived_hit)
    local attacks = _recent_attacks[unit]
    if not attacks then
        attacks = {}
        _recent_attacks[unit] = attacks
    end

    local records = attacks[key]
    if not records then
        records = {}
        attacks[key] = records
    end

    local record = records[aid]
    if not record then
        record = {}
        records[aid] = record
    end
    if record.t ~= t then
        _report_order = _report_order + 1
        record.order = _report_order
    end
    record.t = t
    local requirements = TALENTS_BY_KEY[key]
    if requirements and talents then
        for talent, reports in pairs(requirements) do
            if (reports == ANY or reports[survived_hit]) and talents[talent] ~= nil then
                record[talent] = t
            end
        end
    end

    local pending_by_template = _pending[unit]
    if not pending_by_template then
        return
    end

    for template_name, pending in pairs(pending_by_template) do
        local gap = t - pending.t
        local requirement = pending.candidates[key]
        if gap > (pending.gap or ATTRIBUTION_WINDOW) then
            pending_by_template[template_name] = nil
        elseif requirement and gap ~= pending.gap and _qualifying_time(requirement, record) == t then
            pending_by_template[template_name] = nil
            _apply(unit, template_name, pending, aid)
        end
    end

    if next(pending_by_template) == nil then
        _pending[unit] = nil
    end
end

-- A player's attack report on an enemy. survived_hit: its attack type when the enemy survived it.
function Sourceless.on_attack(unit, aid, archetype_name, talents, t, survived_hit)
    if unit and aid and archetype_name and t then
        _note(unit, archetype_name, aid, talents, t, survived_hit)
    end
end

-- An enemy's attack report on a player.
function Sourceless.on_victim(unit, aid, archetype_name, talents, t)
    local key = archetype_name and TRACKED_VICTIMS[archetype_name]
    if unit and aid and key and t then
        _note(unit, key, aid, talents, t)
    end
end

-- Account id owning a damage tick that arrived with no attacker on an enemy, or nil.
function Sourceless.dot_owner(unit, damage_profile_name)
    local templates = damage_profile_name and DOT_TEMPLATES_BY_PROFILE[damage_profile_name]
    local owners = templates and unit and _dot_owners[unit]
    if not owners then
        return nil
    end

    -- Only a debuff that still runs: hostile fire ticks with the same profile and no attacker. The last
    -- tick can be reported after its debuff ended, so an ended one is good for one more.
    local buff_extension = ScriptUnit.has_extension(unit, "buff_system")
    local ended
    for i = 1, #templates do
        local template_name = templates[i]
        local aid = owners[template_name]
        if aid then
            if buff_extension and buff_extension:has_buff_using_buff_template(template_name) then
                return aid
            end
            ended = template_name
        end
    end

    local last_aid = ended and owners[ended] or nil
    if ended then
        owners[ended] = nil
    end

    return last_aid
end

-- Grudge Marks (game 1.14.2, grudge_marks_buff_templates.lua): the marked boss takes half damage and
-- the same amount goes to the other twin (Flesh-Bound) or to the closest enemy that is no boss
-- (Sacrificer). GrudgeMarksUtils.deal_direct_minion_damage deals it straight through
-- Damage.deal_damage, and only Attack.execute makes attack reports, so it is worked out here from the
-- report of the hit on the boss. Flesh-Bound's partner is worked out on every machine. Only the host
-- knows Sacrificer's target; a client learns it from the pulse the game adds on the boss (owner: the
-- target; at most every 0.4 s, right after a redirect) and from the gib buff added on a target just
-- before a redirect kills it.
local SHARED_FLESH = "grudge_mark_shared_flesh"
local SACRIFICIAL_LINK = "grudge_mark_sacrificial_link"
local SACRIFICIAL_PULSE = "grudge_mark_sacrificial_link_pulse"
local SACRIFICIAL_GIB = "grudge_mark_sacrificial_link_gib"
-- How long a pulse vouches for its target, and how long a hit waits for one.
local LINK_WINDOW = 0.5

local _links = setmetatable({}, { __mode = "k" })     -- client: boss unit -> { unit, t }
local _unlinked = setmetatable({}, { __mode = "k" })  -- client: boss unit -> list of hits with no known target
local _redirector

-- redirector(aid, target_unit, amount, damage_profile, attack_type): counts moved damage.
function Sourceless.set_redirector(redirector)
    _redirector = redirector
end

local function _mark(unit, name)
    local buff_extension = ScriptUnit.has_extension(unit, "buff_system")
    local stacking_buffs = buff_extension and buff_extension._stacking_buffs

    return stacking_buffs and stacking_buffs[name]
end

-- The mark moves what the boss lost, after the per-hit cap some breeds have (damage.lua).
local function _moved_damage(mark, unit, breed, damage)
    local cap = breed.clamp_health_percent_damage
    local health_extension = cap and ScriptUnit.has_extension(unit, "health_system")
    if health_extension then
        damage = math_min(damage, health_extension:max_health() * cap)
    end

    return damage * (1 / mark:template().conditional_stat_buffs.damage_taken_multiplier - 1)
end

local function _give_unlinked(boss, target, t)
    local hits = _unlinked[boss]
    _unlinked[boss] = nil
    for i = 1, hits and #hits or 0 do
        local hit = hits[i]
        if t - hit.t <= LINK_WINDOW then
            _redirector(hit.aid, target, hit.amount, hit.damage_profile, hit.attack_type)
        end
    end
end

local function _redirect_sacrifice(boss, breed, aid, damage, damage_profile, attack_type, t)
    local mark = _mark(boss, SACRIFICIAL_LINK)
    if not mark then
        return
    end

    local amount = _moved_damage(mark, boss, breed, damage)
    if mark:template_context().is_server then
        local data = mark:template_data()
        if data.has_link then
            _redirector(aid, data.link_cache.unit, amount, damage_profile, attack_type)
        end
        return
    end

    local link = _links[boss]
    if link and t - link.t <= LINK_WINDOW and HEALTH_ALIVE[link.unit] then
        _redirector(aid, link.unit, amount, damage_profile, attack_type)
        return
    end

    local hits = _unlinked[boss]
    if not hits or t - hits[#hits].t > LINK_WINDOW then
        hits = {}
        _unlinked[boss] = hits
    end
    hits[#hits + 1] = { aid = aid, amount = amount, damage_profile = damage_profile, attack_type = attack_type, t = t }
end

-- A player's attack report on a boss that took health.
function Sourceless.on_boss_hit(boss, breed, aid, damage, damage_profile, attack_type, t)
    if not _redirector or not t then
        return
    end

    local flesh = _mark(boss, SHARED_FLESH)
    local data = flesh and flesh:template_data()
    local partner = data and data.has_partner and data.partner_cache.unit
    if partner and HEALTH_ALIVE[partner] then
        local amount = _moved_damage(flesh, boss, breed, damage)
        local partner_breed = ScriptUnit.has_extension(partner, "unit_data_system"):breed()
        _redirector(aid, partner, amount, damage_profile, attack_type)
        -- The partner's own Sacrificer mark moves what it took on.
        _redirect_sacrifice(partner, partner_breed, aid, amount, damage_profile, attack_type, t)
    end

    _redirect_sacrifice(boss, breed, aid, damage, damage_profile, attack_type, t)
end

-- A buff was added on an enemy; Sacrificer's pulse and gib tell a client who its target is.
function Sourceless.on_minion_buff(unit, template_name, owner_unit, t)
    if template_name == SACRIFICIAL_PULSE then
        if owner_unit and t then
            _links[unit] = { unit = owner_unit, t = t }
            _give_unlinked(unit, owner_unit, t)
        end
    elseif template_name == SACRIFICIAL_GIB and t then
        for boss in pairs(_unlinked) do
            _give_unlinked(boss, unit, t)
        end
    end
end

function Sourceless.reset()
    _clear(_recent_attacks)
    _clear(_pending)
    _clear(_dot_owners)
    _clear(_links)
    _clear(_unlinked)
end

return Sourceless

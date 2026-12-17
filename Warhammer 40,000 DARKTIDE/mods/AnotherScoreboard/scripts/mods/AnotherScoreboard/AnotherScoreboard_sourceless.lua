-- Attributes enemy debuffs whose applying player the game does not replicate.
-- Clients see such a buff with no player owner. It goes to the most recent attacker of a
-- listed archetype on that enemy, or for a debuff a player's talent puts on whoever hits them,
-- to the player that enemy hit most recently. The buff and the attack report can arrive in
-- either order, so an unmatched buff waits for an attack report within the window.
-- A debuff the game adds with no owner at all also deals its damage ticks with no attacker;
-- those ticks go to the player the debuff was attributed to.
-- The same happens to a debuff whose owner unit is gone while it still ticks: the server sends
-- the tick with no attacker (AttackReportManager, game_object_id of a destroyed unit). Those ticks
-- go to the player who was behind the instance when it was created (OWNED_DOT_PROFILES).
local pairs = pairs
local next = next
local math_abs = math.abs

-- template name -> {
--     archetypes = { [archetype name] = requirement },  -- a player of the class who attacked the enemy
--     victims = { [archetype name] = requirement },    -- a player of the class whom the enemy hit
--     dot_profile = damage profile of the debuff's ticks when the game adds it with no owner,
-- }
-- requirement: true, a talent name, or a list of talent names of which one is enough.
local SOURCELESS_DEBUFFS = {
    -- Skitarii servo skull hack; the owner is the skull, not the player.
    cryptic_servo_skull_debuff = {
        archetypes = { cryptic = true },
    },
    flamer_assault = {
        archetypes = {
            -- Skitarii servo skull flamer; the owner is the skull, not the player.
            cryptic = true,
            -- Zealot Fire and Fury: game 1.13.0 adds the burn with no owner_unit, so its
            -- ticks also have no attacker (zealot_buff_templates, zealot_resist_death_fire).
            zealot = "zealot_resist_death_fire",
            -- Dauntless: Purifying Flame (dauntless_passive_burn_on_melee_hit) and Burning Fury
            -- (dauntless_passive_first_target_hit_gets_burn) pass the Player, not its unit, as
            -- owner_unit (`local player_unit = template_context.player`, dauntless_buff_templates),
            -- which no client can resolve; a ranged hit on a burning enemy adds a burn stack
            -- with no owner_unit at all (dauntless_passive_shooting_burning_enemy_gives_burn).
            dauntless = {
                "dauntless_passive_burn_on_melee_hit",
                "dauntless_passive_first_target_hit_gets_burn",
                "dauntless_passive_shooting_burning_enemy_gives_burn",
            },
        },
        dot_profile = "burning",
    },
    holy = {
        -- Dauntless: an enemy that damages her gets holy stacks with the talent buff's own
        -- owner_unit, which a talent buff does not have (player_unit_talent_extension adds it
        -- with from_talent only; dauntless_passive_sanctification_toughness_damage_taken).
        victims = { dauntless = "dauntless_passive_sanctification_toughness_damage_taken" },
        dot_profile = "dauntless_holy_damage",
    },
}

-- Debuffs whose instance remembers the player behind it: template name -> damage profile of its
-- ticks. The Dauntless holy grenade's vapour adds `holy` with the vapour unit as owner
-- (smoke_fog_extension.lua on_unit_enter, weapon_buff_templates.lua dauntless_in_holy_vapor); the
-- unit is destroyed when the cloud ends and gives up its player ownership
-- (smoke_fog_unit_template.lua pre_unit_destroyed), while the stacks tick on. A burn or holy
-- instance of a player whose unit is gone (dead, left) loses its attacker the same way.
local OWNED_DOT_PROFILES = {
    holy = "dauntless_holy_damage",
    flamer_assault = "burning",
}

-- Game 1.13.0: the on-hit proc adds the debuff in the same fixed frame as the hit,
-- and the attack report follows in the same frame's update.
local ATTRIBUTION_WINDOW = 0.5

local VICTIM_KEY_PREFIX = "victim:"
local DOT_TEMPLATE_BY_PROFILE = {}
local TRACKED_ARCHETYPES = {}
local TRACKED_VICTIMS = {}
for template_name, profile_name in pairs(OWNED_DOT_PROFILES) do
    DOT_TEMPLATE_BY_PROFILE[profile_name] = template_name
end
for template_name, entry in pairs(SOURCELESS_DEBUFFS) do
    if entry.dot_profile then
        DOT_TEMPLATE_BY_PROFILE[entry.dot_profile] = template_name
    end
    -- record key -> requirement: the archetype name for an attacker, prefixed for a victim.
    entry.requirements = {}
    for archetype_name, requirement in pairs(entry.archetypes or {}) do
        TRACKED_ARCHETYPES[archetype_name] = true
        entry.requirements[archetype_name] = requirement
    end
    for archetype_name, requirement in pairs(entry.victims or {}) do
        TRACKED_VICTIMS[archetype_name] = true
        entry.requirements[VICTIM_KEY_PREFIX .. archetype_name] = requirement
    end
end

local Sourceless = {}

local _recent_attacks = setmetatable({}, { __mode = "k" })  -- enemy unit -> record key -> account id -> { player, t }
local _pending = setmetatable({}, { __mode = "k" })         -- enemy unit -> template name -> pending debuff
local _dot_owners = setmetatable({}, { __mode = "k" })      -- enemy unit -> template name -> account id
local _recorder

local function _clear(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

local function _player_qualifies(requirement, player)
    if requirement == true then
        return true
    end

    local profile = player and player.profile and player:profile()
    local talents = profile and profile.talents
    if talents == nil then
        return false
    end
    if type(requirement) ~= "table" then
        return talents[requirement] ~= nil
    end

    for i = 1, #requirement do
        if talents[requirement[i]] ~= nil then
            return true
        end
    end

    return false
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

local function _recent_attacker(unit, entry, t)
    local attacks = _recent_attacks[unit]
    if not attacks then
        return nil
    end

    local best_aid, best_t = nil, nil
    for key, requirement in pairs(entry.requirements) do
        local records = attacks[key]
        for aid, record in pairs(records or {}) do
            if math_abs(t - record.t) <= ATTRIBUTION_WINDOW
                    and (not best_t or record.t > best_t)
                    and _player_qualifies(requirement, record.player) then
                best_aid, best_t = aid, record.t
            end
        end
    end

    return best_aid
end

function Sourceless.set_recorder(recorder)
    _recorder = recorder
end

function Sourceless.reset()
    _clear(_recent_attacks)
    _clear(_pending)
    _clear(_dot_owners)
end

-- Only attacks by a listed archetype can attribute a debuff; others need not be recorded.
function Sourceless.tracks_archetype(archetype_name)
    return archetype_name ~= nil and TRACKED_ARCHETYPES[archetype_name] == true
end

-- Only an enemy's hits on a listed archetype can attribute a debuff put on that enemy.
function Sourceless.tracks_victim(archetype_name)
    return archetype_name ~= nil and TRACKED_VICTIMS[archetype_name] == true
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
    if not entry or not unit or not t then
        return nil
    end

    local owns_dot = created and ownerless and entry.dot_profile ~= nil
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
        counts_debuff = counts_debuff,
        owns_dot = owns_dot,
        t = t,
    }

    local aid = _recent_attacker(unit, entry, t)
    if aid then
        _apply(unit, template_name, pending, aid)
        return aid
    end

    local pending_by_template = _pending[unit]
    if not pending_by_template then
        pending_by_template = {}
        _pending[unit] = pending_by_template
    end

    local previous = pending_by_template[template_name]
    if previous and t - previous.t <= ATTRIBUTION_WINDOW then
        previous.counts_debuff = previous.counts_debuff or counts_debuff
        previous.owns_dot = previous.owns_dot or owns_dot
    else
        pending_by_template[template_name] = pending
    end

    return nil
end

-- A player and an enemy met in an attack report; key says which way (see entry.requirements).
local function _note(unit, key, aid, player, t)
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
    if record then
        record.player = player
        record.t = t
    else
        records[aid] = { player = player, t = t }
    end

    local pending_by_template = _pending[unit]
    if not pending_by_template then
        return
    end

    for template_name, pending in pairs(pending_by_template) do
        local requirement = SOURCELESS_DEBUFFS[template_name].requirements[key]

        if t - pending.t > ATTRIBUTION_WINDOW then
            pending_by_template[template_name] = nil
        elseif requirement and _player_qualifies(requirement, player) then
            pending_by_template[template_name] = nil
            _apply(unit, template_name, pending, aid)
        end
    end

    if next(pending_by_template) == nil then
        _pending[unit] = nil
    end
end

-- A player's attack report on an enemy.
function Sourceless.on_attack(unit, aid, archetype_name, player, t)
    if unit and aid and archetype_name and t then
        _note(unit, archetype_name, aid, player, t)
    end
end

-- An enemy's attack report on a player.
function Sourceless.on_victim(unit, aid, archetype_name, player, t)
    if unit and aid and archetype_name and t then
        _note(unit, VICTIM_KEY_PREFIX .. archetype_name, aid, player, t)
    end
end

-- Account id owning a damage tick that arrived with no attacker on an enemy, or nil.
function Sourceless.dot_owner(unit, damage_profile_name)
    local template_name = damage_profile_name and DOT_TEMPLATE_BY_PROFILE[damage_profile_name]
    local owners = template_name and unit and _dot_owners[unit]

    return owners and owners[template_name] or nil
end

return Sourceless

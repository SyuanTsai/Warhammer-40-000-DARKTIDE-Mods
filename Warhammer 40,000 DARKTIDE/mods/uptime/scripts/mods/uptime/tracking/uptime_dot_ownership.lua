-- File: uptime/scripts/mods/uptime/tracking/uptime_dot_ownership.lua
local mod = get_mod("uptime"); if not mod then return end

local Breed = mod:original_require("scripts/utilities/breed")
local BuffTemplates = mod:original_require("scripts/settings/buff/buff_templates")
local BuffSettings = mod:original_require("scripts/settings/buff/buff_settings")
local AttackSettings = mod:original_require("scripts/settings/damage/attack_settings")
local results, types = AttackSettings.attack_results, AttackSettings.attack_types
local weak_keys = { __mode = "k" }

local FLAME, HOLY = "flamer_assault", "holy"
local SKULL_ORDER, SKULL_MARKER = "cryptic_servo_skull_order", "cryptic_servo_skull_debuff"
local FIRE_FURY = "zealot_resist_death_fire"
local MELEE_BURN = "dauntless_passive_burn_on_melee_hit"
local WEAKSPOT_BURN = "dauntless_passive_first_target_hit_gets_burn"
local RANGED_BURN = "dauntless_passive_shooting_burning_enemy_gives_burn"
local SANCTIFICATION = "dauntless_passive_sanctification_toughness_damage_taken"
local MAUL_SHOUT = "maul_2h_p1_m1_special_shout"
local MAUL_PROFILES = {
    maul_2h_light_tank = true, maul_2h_heavy_tank = true,
    maul_2h_light_smiter = true, maul_2h_heavy_smiter = true,
    maul_2h_light_pushfollow = true,
}
local MAUL_MIN_BURN_CHARGES = 40
local CANDIDATE_WINDOW = 0.5
local REMOVED_WINDOW = 0.25

-- Only templates known to use these profiles. Several distinct instances can
-- produce the same damage profile; unknown/ambiguous ownership stays unknown.
local DOT_TEMPLATE_DAMAGE_PROFILES = {
    [FLAME] = "burning",
    [HOLY] = "dauntless_holy_damage",
    hordes_ailment_minion_burning = "burning",
    warp_fire = "warpfire",
    phosphor_burn = "phosphor_burning",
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
local PROFILE_TEMPLATES = {}
for name, profile in pairs(DOT_TEMPLATE_DAMAGE_PROFILES) do
    local names = PROFILE_TEMPLATES[profile]
    if not names then names = {}; PROFILE_TEMPLATES[profile] = names end
    names[#names + 1] = name
end

local ownership = setmetatable({}, weak_keys)
local candidates = setmetatable({}, weak_keys)
local eligibility_cache = setmetatable({}, weak_keys)
local skull_markers = setmetatable({}, weak_keys)
local recovered_profiles = setmetatable({}, weak_keys)
local scoped_source

function mod.reset_dot_ownership()
    table.clear(ownership)
    table.clear(candidates)
    table.clear(eligibility_cache)
    table.clear(skull_markers)
    table.clear(recovered_profiles)
    scoped_source = nil
end

local function consume_candidate(unit, name, now)
    local by_name = candidates[unit]
    local candidate = by_name and by_name[name]
    if candidate and candidate.t then
        local acc_id, t = candidate.acc_id, candidate.t
        candidate.acc_id, candidate.t = nil, nil
        if now >= t and now - t <= CANDIDATE_WINDOW then
            return acc_id, now - t
        end
    end
end

local function record_for(unit, name)
    local by_name = ownership[unit]
    return by_name and by_name[name]
end

local function is_burning(unit)
    local extension = ScriptUnit.has_extension(unit, "buff_system")
    if not extension then return false end
    if extension:has_keyword(BuffSettings.keywords.burning) then return true end
    -- Buff keywords are batched. A newly created other burn may already
    -- exist before the keyword table is next rebuilt.
    local stacking = extension._stacking_buffs
    return stacking and (stacking[FLAME] or stacking.warp_fire or stacking.phosphor_burn
        or stacking.hordes_ailment_minion_burning) ~= nil or false
end

local function can_infer(record)
    return not record or record.ended or not record.raw_owner
        and not record.locked and (not record.acc_id or record.candidate_gap ~= nil)
end

function mod.dot_tracks_template(name)
    return name == SKULL_MARKER or DOT_TEMPLATE_DAMAGE_PROFILES[name] ~= nil
end

function mod.dot_tracks_profile(profile)
    return PROFILE_TEMPLATES[profile] ~= nil
end

function mod.invalidate_dot_player(unit)
    if unit then eligibility_cache[unit] = nil end
end

-- set_profile can be called with the same profile table (loadout changes).
local function on_profile_changed(player)
    mod.invalidate_dot_player(player.player_unit)
end
mod:hook_safe("HumanPlayer", "set_profile", on_profile_changed)
mod:hook_safe("RemotePlayer", "set_profile", on_profile_changed)

function mod.dot_buff_added(unit, instance, name)
    if name == SKULL_MARKER then
        -- The order proc applies this unique marker immediately before its
        -- player-owned burn. Only associate a newly created burn on clients;
        -- never relabel an existing stack or a later unrelated application.
        if not mod.scoreboard_is_server() then
            local record = record_for(unit, FLAME)
            local extension = ScriptUnit.has_extension(unit, "buff_system")
            local stacking = extension and extension._stacking_buffs
            if not (record and not record.ended) and not (stacking and stacking[FLAME]) then
                skull_markers[unit] = mod:now()
            end
        end
        return
    end
    if not DOT_TEMPLATE_DAMAGE_PROFILES[name] then return end
    local now = mod:now()
    local context = instance:template_context()
    local raw_owner = context and context.owner_unit
    local acc_id, companion, owner_player, disconnected_owner = mod.scoreboard_unit_source(raw_owner)
    companion = companion or false
    local source = scoped_source
    local scoped = source and source.unit == unit and source.name == name
    if scoped then
        if not acc_id or acc_id == source.acc_id then
            acc_id = acc_id or source.acc_id
            companion = companion or source.companion or false
        end
    end
    if name == FLAME then
        local marker = skull_markers[unit]
        skull_markers[unit] = nil
        if marker and now >= marker and now - marker <= REMOVED_WINDOW
            and (owner_player and owner_player:archetype_name() == "cryptic"
                or disconnected_owner and disconnected_owner.archetype == "cryptic") then
            companion = true
        end
    end
    local candidate, candidate_gap = consume_candidate(unit, name, now)
    local inferred_gap
    local prior_burning = name == FLAME and not raw_owner and not acc_id and is_burning(unit)
    -- Explicit non-player owners (including bots) never acquire a guessed owner.
    -- Source-scoped host observations are authoritative.
    if not scoped and not acc_id and not raw_owner and (name == FLAME or name == HOLY) then
        acc_id, inferred_gap = candidate, candidate_gap
    end
    local by_name = ownership[unit]
    if not by_name then by_name = {}; ownership[unit] = by_name end
    local record = by_name[name]
    if record and record.instance == instance and not record.ended then return end
    local previous_ended = record and record.ended
        and now >= record.ended and now - record.ended <= REMOVED_WINDOW and record.ended or nil
    by_name[name] = {
        instance = instance, acc_id = acc_id, raw_owner = raw_owner, created = now, companion = companion,
        candidate_gap = inferred_gap, prior_burning = prior_burning, locked = scoped or false,
        previous_ended = previous_ended, previous_aid = previous_ended and record.acc_id or nil,
        previous_companion = previous_ended and record.companion or false,
    }
end

function mod.dot_buff_removed(unit, instance, name)
    if name == SKULL_MARKER then
        skull_markers[unit] = nil
        return
    end
    if not DOT_TEMPLATE_DAMAGE_PROFILES[name] then return end
    local record = record_for(unit, name)
    if record and record.instance == instance then
        -- A last client tick may arrive after the removal RPC. Retain the
        -- identity for a bounded grace interval, not indefinitely.
        record.ended = mod:now()
        record.instance = nil
        record.raw_owner = nil
        local by_name = candidates[unit]
        local candidate = by_name and by_name[name]
        if candidate then candidate.acc_id, candidate.t = nil, nil end
    end
end

local function has_talent(talents, name)
    return talents and talents[name] ~= nil and talents[name] ~= false and talents[name] ~= 0
end

-- Talent selections are stable during a mission. Cache just the five
-- eligibility flags, not the whole selected talent tree. Check profile and
-- selection identities, and invalidate on explicit profile/ownership changes.
local function player_eligibility(player, unit)
    local profile = player:profile()
    local cached = unit and eligibility_cache[unit]
    if cached and cached.player == player and cached.profile == profile
        and cached.raw == profile.talents and cached.nodes == profile.selected_nodes then
        return cached.archetype, cached.talents
    end
    local archetype = player:archetype_name()
    local flags
    if archetype == "zealot" or archetype == "dauntless" then
        if profile then
            local _, talents = mod.get_profile_talent_data(profile)
            -- An empty/unresolved remote profile may be populated later.
            if talents and next(talents) then
                flags = {
                    [FIRE_FURY] = has_talent(talents, FIRE_FURY),
                    [MELEE_BURN] = has_talent(talents, MELEE_BURN),
                    [WEAKSPOT_BURN] = has_talent(talents, WEAKSPOT_BURN),
                    [RANGED_BURN] = has_talent(talents, RANGED_BURN),
                    [SANCTIFICATION] = has_talent(talents, SANCTIFICATION),
                }
            end
        end
    end
    if unit and profile and archetype and (flags or archetype ~= "zealot" and archetype ~= "dauntless") then
        eligibility_cache[unit] = {
            player = player, profile = profile, raw = profile.talents, nodes = profile.selected_nodes,
            archetype = archetype, talents = flags,
        }
    end
    return archetype, flags
end

local function unkillable(unit)
    local extension = unit and ALIVE[unit] and ScriptUnit.has_extension(unit, "buff_system")
    return extension and extension:has_keyword(BuffSettings.keywords.unkillable) or false
end

local function maul_charges(unit)
    local extension = unit and ALIVE[unit] and ScriptUnit.has_extension(unit, "unit_data_system")
    local slot = extension and extension:has_component("slot_primary") and extension:read_component("slot_primary")
    return slot and slot.num_special_charges
end

function mod.dot_departure_snapshot(player)
    local unit = player.player_unit
    local archetype, talents = player_eligibility(player, unit)
    if archetype ~= "zealot" and archetype ~= "dauntless" then
        return { archetype = archetype }
    end
    return {
        archetype = archetype,
        talents = talents,
        unkillable = archetype == "zealot" and unkillable(unit) or false,
        maul_charges = archetype == "dauntless" and maul_charges(unit) or nil,
    }
end

-- A locked/authoritative record or a worse/equal timestamp cannot be
-- improved. Check before evaluating dynamic talents, keywords or charges.
-- For pre-creation candidates, defer the clock read until a hit qualifies.
local function candidate_can_win(record)
    if not can_infer(record) then return false end
    if record and not record.ended then
        local now = mod:now()
        local delay = now - record.created
        if delay < 0 or delay > CANDIDATE_WINDOW
            or record.candidate_gap and delay >= record.candidate_gap then return false end
        return true, now
    end
    return true
end

local function note_candidate(unit, name, acc_id, now, record)
    if not acc_id then return end
    if record and not record.ended then
        local application_delay = now - record.created
        if can_infer(record) and application_delay >= 0 and application_delay <= CANDIDATE_WINDOW
            and (not record.candidate_gap or application_delay < record.candidate_gap) then
            -- Only provisional, uncredited ownership may be corrected.
            -- Equal gaps retain the earlier candidate.
            record.acc_id, record.candidate_gap = acc_id, application_delay
        end
        return
    end
    local by_name = candidates[unit]
    if not by_name then by_name = {}; candidates[unit] = by_name end
    local candidate = by_name[name]
    -- Keep the closest pre-creation report. Equal times retain the first.
    if not candidate then
        by_name[name] = { acc_id = acc_id, t = now }
    elseif now ~= candidate.t then
        candidate.acc_id, candidate.t = acc_id, now
    end
end

function mod.dot_note_attack(unit, player, profile, damage, result, attack_type, weakspot, disconnected_owner)
    if result == results.died or (attack_type ~= types.melee and attack_type ~= types.ranged and profile ~= MAUL_SHOUT) then return end
    local record = record_for(unit, FLAME)
    if not can_infer(record) then return end
    local player_unit = player and player.player_unit
    if not player_unit and not disconnected_owner then return end
    local archetype, talents
    if disconnected_owner then
        archetype, talents = disconnected_owner.archetype, disconnected_owner.talents
    else
        archetype, talents = player_eligibility(player, player_unit)
    end
    if archetype ~= "zealot" and archetype ~= "dauntless" then return end
    -- Static eligibility first, including the talent-independent Maul.
    local melee_maul = archetype == "dauntless" and attack_type == types.melee
        and (damage or 0) > 0 and result == results.damaged and MAUL_PROFILES[profile]
    local qualifying
    if archetype == "zealot" then
        if (attack_type ~= types.melee and attack_type ~= types.ranged) or not (talents and talents[FIRE_FURY]) then return end
    elseif profile == MAUL_SHOUT then
        qualifying = true
    elseif attack_type == types.melee then
        qualifying = talents and ((damage or 0) > 0 and talents[MELEE_BURN]
            or weakspot and talents[WEAKSPOT_BURN])
        if not qualifying and not melee_maul then return end
    elseif attack_type == types.ranged then
        if not (talents and talents[RANGED_BURN]) then return end
    end
    local can_win, now = candidate_can_win(record)
    if not can_win then return end
    if archetype == "zealot" then
        qualifying = disconnected_owner and disconnected_owner.unkillable or not disconnected_owner and unkillable(player_unit)
    elseif not qualifying and attack_type == types.melee and melee_maul then
        local charges
        if disconnected_owner then charges = disconnected_owner.maul_charges else charges = maul_charges(player_unit) end
        qualifying = charges == nil or charges >= MAUL_MIN_BURN_CHARGES
    elseif not qualifying and attack_type == types.ranged then
        -- Creation may precede the report; do not use the new fire itself.
        if record and not record.ended then qualifying = record.prior_burning
        else qualifying = is_burning(unit) end
    end
    if qualifying then
        local acc_id = disconnected_owner and disconnected_owner.acc_id or mod.scoreboard_account_for_player(player)
        note_candidate(unit, FLAME, acc_id, now or mod:now(), record)
        return acc_id
    end
end

function mod.dot_note_victim(victim, attacker, damage, result)
    if type(attacker) ~= "userdata" then return end
    if (damage or 0) <= 0 and result ~= results.toughness_absorbed
        and result ~= results.toughness_absorbed_melee and result ~= results.toughness_broken then return end
    local record = record_for(attacker, HOLY)
    if not can_infer(record) then return end
    local player, disconnected_owner = mod.scoreboard_owner_info(victim)
    local archetype, talents
    if disconnected_owner then
        archetype, talents = disconnected_owner.archetype, disconnected_owner.talents
    elseif player then
        archetype, talents = player_eligibility(player, victim)
    end
    if archetype ~= "dauntless" or not (talents and talents[SANCTIFICATION]) then return end
    local can_win, now = candidate_can_win(record)
    if not can_win or not Breed.is_minion(mod.scoreboard_breed(attacker)) then return end
    local acc_id = disconnected_owner and disconnected_owner.acc_id or mod.scoreboard_account_for_player(player)
    note_candidate(attacker, HOLY, acc_id, now or mod:now(), record)
end

-- Lock a provisional creator only after positive damage has actually been
-- credited. A later stack application or delayed report cannot move it.
function mod.dot_commit(unit, profile, attack_type, acc_id)
    if attack_type ~= types.buff and attack_type ~= nil then return end
    local names = PROFILE_TEMPLATES[profile]
    local by_name = names and ownership[unit]
    if not by_name then return end
    for i = 1, #names do
        local record = by_name[names[i]]
        if record and record.acc_id == acc_id and record.candidate_gap ~= nil then
            record.locked = true
            record.candidate_gap = nil
        end
    end
end

function mod.resolve_dot_owner(unit, profile, attack_type, explicit_owner, expected_aid)
    if attack_type ~= types.buff and attack_type ~= nil then return nil end
    local names = PROFILE_TEMPLATES[profile]
    if not names or not unit or not ALIVE[unit] then return nil end
    local by_name = ownership[unit]
    local recovered = recovered_profiles[unit]
    if not recovered or not recovered[profile] then
        -- Tracking may start after a buff was created, even when another
        -- buff with the same profile was subsequently observed. Scan once.
        local extension = ScriptUnit.has_extension(unit, "buff_system")
        local stacking = extension and extension._stacking_buffs
        if stacking then
            if not recovered then recovered = {}; recovered_profiles[unit] = recovered end
            recovered[profile] = true
            for i = 1, #names do
                local name = names[i]
                local instance = stacking[name]
                if instance and not (by_name and by_name[name]) then
                    local context = instance:template_context()
                    local owner = context and context.owner_unit
                    if not by_name then by_name = {}; ownership[unit] = by_name end
                    local acc_id, companion = mod.scoreboard_unit_source(owner)
                    by_name[name] = {
                        instance = instance, raw_owner = owner,
                        acc_id = acc_id, created = -math.huge, companion = companion or false,
                    }
                end
            end
        end
    end
    if not by_name then return nil end
    local now -- Only removal/replacement grace periods need the clock.
    local acc_id, found, ended, companion, unresolved_companion, provisional_owner
    for i = 1, #names do
        local name = names[i]
        local record = by_name[name]
        if record and not record.ended then
            local registered
            -- Replicated owner registration can be later than buff creation.
            -- An explicit owner overrides an inferred candidate, but never
            -- discard a known account merely because its unit has gone.
            if not record.raw_owner and record.instance then
                local context = record.instance:template_context()
                local raw_owner = context and context.owner_unit
                if raw_owner then
                    record.raw_owner = raw_owner
                    local explicit_aid, raw_companion, _, _, raw_registered = mod.scoreboard_unit_source(raw_owner)
                    registered = raw_registered
                    if explicit_aid then
                        if record.acc_id ~= explicit_aid then record.companion = false end
                        record.acc_id = explicit_aid
                        record.candidate_gap = nil
                        record.companion = record.companion or raw_companion or false
                    elseif type(raw_owner) == "userdata" and ALIVE[raw_owner] then
                        record.acc_id, record.candidate_gap = nil, nil
                        record.companion = raw_companion or false
                    end
                end
            elseif not record.acc_id and record.raw_owner then
                local owner_account, raw_companion, _, _, raw_registered = mod.scoreboard_unit_source(record.raw_owner)
                registered = raw_registered
                record.acc_id = owner_account
                record.companion = record.companion or raw_companion or false
            end
            -- With an explicit player account, ignore instances known to
            -- belong to other players. Unknown ownership stays ambiguous.
            if explicit_owner and explicit_owner ~= record.raw_owner then return nil end
            local provisional = expected_aid and record.acc_id and expected_aid ~= record.acc_id
                and record.candidate_gap ~= nil and not record.locked and not record.raw_owner
            if not expected_aid or not record.acc_id or expected_aid == record.acc_id or provisional then
                local record_companion = record.companion
                if record.previous_ended then
                    now = now or mod:now()
                    if now - record.previous_ended <= REMOVED_WINDOW and not explicit_owner then
                        if not expected_aid and record.previous_aid ~= record.acc_id then return nil end
                        if not expected_aid or not record.previous_aid or expected_aid == record.previous_aid then
                            record_companion = record_companion and record.previous_companion
                        end
                    else
                        record.previous_ended, record.previous_aid, record.previous_companion = nil, nil, nil
                    end
                end
                if provisional then
                    -- Another inferred account is not strong evidence against
                    -- the explicit attack report. Correct it only if this is
                    -- the sole plausible instance, never after credited damage.
                    if found or unresolved_companion or provisional_owner or record.previous_ended then return nil end
                    provisional_owner = record
                elseif not record.acc_id then
                    -- The client knows the attack-report owner, and this
                    -- instance names a real companion, but registration can
                    -- be missing. Only infer when no other source could match.
                    if expected_aid and record_companion and record.raw_owner
                        and not unresolved_companion and not provisional_owner and not found
                        and not mod.scoreboard_is_server()
                        and not registered
                        and not record.previous_ended then
                        unresolved_companion = record
                    else
                        return nil
                    end
                else
                    if unresolved_companion or provisional_owner or found and acc_id ~= record.acc_id then return nil end
                    if found then companion = companion and record_companion
                    else companion = record_companion end
                    acc_id, found = record.acc_id, true
                end
            end
        elseif record then
            if explicit_owner then return nil end
            now = now or mod:now()
            if now >= record.ended and now - record.ended <= REMOVED_WINDOW then
                if not expected_aid or not record.acc_id or expected_aid == record.acc_id then
                    if ended then ended = false elseif ended ~= false then ended = record end
                end
            else
                by_name[name] = nil
            end
        end
    end
    if provisional_owner then
        if found or unresolved_companion or ended ~= nil then return nil end
        provisional_owner.acc_id, provisional_owner.candidate_gap = expected_aid, nil
        return expected_aid, provisional_owner.companion
    end
    if unresolved_companion then
        if found or ended ~= nil then return nil end
        unresolved_companion.acc_id = expected_aid
        return expected_aid, true
    end
    if found then
        -- A just-ended instance may also have generated this same profile.
        if ended == false or ended and ended.acc_id ~= acc_id then return nil end
        if ended then companion = companion and ended.companion end
        return acc_id, companion
    end
    if ended then
        -- At most one late tick; do not allow this ownership to survive a
        -- fresh instance or another unrelated damage source.
        local names = PROFILE_TEMPLATES[profile]
        for i = 1, #names do
            if by_name[names[i]] == ended then by_name[names[i]] = nil; break end
        end
        return ended.acc_id, ended.companion
    end
end

-- Exact source of ownerless applications on the host. These wrappers do not
-- change the game buff, its owner argument, or the number of stacks.
local function hook_talent(name, dot, victim_based, companion)
    local template = BuffTemplates[name]
    if not template or type(template.proc_func) ~= "function" then return end
    mod:hook(template, "proc_func", function(func, params, data, context, ...)
        if not mod.scoreboard_observing() or not context.is_server then
            return func(params, data, context, ...)
        end
        local unit = victim_based and params.attacking_unit or params.attacked_unit
        local acc_id = mod.scoreboard_account_for_unit(context.unit)
        local previous = scoped_source
        scoped_source = unit and { unit = unit, name = dot, acc_id = acc_id, companion = companion } or nil
        func(params, data, context, ...)
        scoped_source = previous
    end)
end

hook_talent(FIRE_FURY, FLAME, false)
hook_talent(MELEE_BURN, FLAME, false)
hook_talent(WEAKSPOT_BURN, FLAME, false)
hook_talent(RANGED_BURN, FLAME, false)
hook_talent(SANCTIFICATION, HOLY, true)

-- The skull order proc deliberately passes the player, not the attacking
-- skull, as the owner of its burn. Preserve this provenance at creation.
hook_talent(SKULL_ORDER, FLAME, false, true)

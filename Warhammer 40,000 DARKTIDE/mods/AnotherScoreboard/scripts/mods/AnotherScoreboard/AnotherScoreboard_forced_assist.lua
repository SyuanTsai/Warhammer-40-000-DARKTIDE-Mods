-- Observes revives and rescues that no player interaction performs: the Skitarii medicae
-- servo skull (bt_inject_syringe), the Veteran shout talent (shout_ability), the Dauntless
-- Prayer of Healing, the Dauntless Chirurgeon's Tool (dauntless_syringe) and the Dauntless
-- passive that saves nearby allies after a save. All set
-- assisted_state_input.force_assist on the server; clients only see their consequences.
-- Attributed assists are passed to the recorder set by the main module.
local pairs = pairs
local math_huge = math.huge

local HELP_STATES = {
    knocked_down = true,
    hogtied = true,
    netted = true,
    ledge_hanging = true,
}
local SKULL_EFFECT = "companion_servo_skull_heal_effect"
local VETERAN_REVIVE_TALENT = "veteran_combat_ability_revive_nearby_allies"
-- Dauntless prayer with Prayer of Healing: allies within 12.5 m (a near half circle in front)
-- knocked down at most 2 s before the prayer get force_assist when it starts
-- (action_dauntless_prayer.lua, dauntless_buff_templates.lua _dauntless_prayer_healing_try_revive,
-- talent_settings_dauntless.lua prayer.radius and prayer_healing.revive_window).
local PRAYER_REVIVE_TALENT = "dauntless_ability_prayer_healing"
local PRAYER_RADIUS = 12.5
local PRAYER_REVIVE_WINDOW = 2
local PRAYER_REVIVE_SLACK = 0.5
-- Dauntless passive: completing a save (revive, net, ledge) gives force_assist to every other
-- knocked down, ledge hanging or netted ally within 10 m (dauntless_buff_templates.lua,
-- dauntless_passive_assist_nearby_players_on_assist_player; assist.lua on_player_assist_done).
local PASSIVE_SAVE_TALENT = "dauntless_passive_assist_nearby_players_on_assist_player"
local PASSIVE_SAVE_RADIUS = 10
-- Dauntless Chirurgeon's Tool: the injected ally, and with the group talent every ally within
-- 5 m of that ally, gets force_assist when knocked down, hogtied, netted or ledge hanging
-- (dauntless_syringe.lua _give_golden_health_to_unit, talent_settings_dauntless.lua
-- syringe_group_heal.radius). The Dauntless stands at the injected ally, so one radius from the
-- Dauntless covers both.
local SYRINGE_RADIUS = 8

-- Timing from source: skull effect start -> 1 s delay -> 1.5 s forced assist.
local SKULL_MATCH_RADIUS = 4
local SKULL_MATCH_WINDOW = 6
local SHOUT_RADIUS = 10
local SHOUT_BEFORE_PROGRESS = 1.0
local SHOUT_AFTER_PROGRESS = 0.4
local SHOUT_BEFORE_COMPLETION = 3.5
local INTERACTION_GRACE = 1.0
-- State replication and interaction RPCs can arrive in either order; decide after this delay.
local FINISH_DELAY = 0.5

local Observer = {}

local _episodes = {}      -- target account id -> current help-state episode
local _skull_claims = {}  -- target account id -> { owner_aid, owner_name, t }
local _ability_uses = {}  -- account id -> last combat ability use time
local _save_uses = {}     -- account id -> last time that player completed a save interaction
local _syringe_uses = {}  -- account id -> last Chirurgeon's Tool use time
local _recorder
local _pending = {}       -- target account id -> finished episode awaiting a decision
local _players = {}

local function _now()
    local time_manager = Managers.time
    return time_manager and time_manager:has_timer("gameplay") and time_manager:time("gameplay") or nil
end

local function _account_id(player)
    if not player or rawget(player, "__deleted") then return nil end
    return player:account_id() or player:name()
end

local function _position(unit)
    if not unit or not Unit.alive(unit) then
        return nil
    end
    return Unit.world_position(unit, 1)
end

local function _distance(a, b)
    local pa, pb = _position(a), _position(b)
    if not pa or not pb then
        return math_huge
    end
    return Vector3.distance(pa, pb)
end

local function _player_from_unit(unit)
    local spawn = unit and Managers.state and Managers.state.player_unit_spawn
    return spawn and spawn:owner(unit) or nil
end

local function _has_talent(talents, talent_name)
    return talents and talents[talent_name] ~= nil and talents[talent_name] ~= 0 or false
end

-- A helper can disconnect before recovery or during FINISH_DELAY. Keep the last
-- valid distance and talent checks, never the player object.
local function _remember_helpers(episode, only_aid)
    for _, player in pairs(_players) do
        local aid = _account_id(player)
        if aid and (not only_aid or only_aid == aid) then
            local distance = _distance(player.player_unit, episode.unit)
            if distance < math_huge then
                local profile = player:profile()
                local talents = profile and profile.talents
                local helper = episode.helpers[aid] or {}
                helper.distance = distance
                helper.shout = _has_talent(talents, VETERAN_REVIVE_TALENT)
                helper.prayer = _has_talent(talents, PRAYER_REVIVE_TALENT)
                helper.passive = _has_talent(talents, PASSIVE_SAVE_TALENT)
                episode.helpers[aid] = helper
            end
        end
    end
end

local function _remember_use(uses, aid, t)
    if not aid or not t then return end
    uses[aid] = t
    for _, episode in pairs(_episodes) do
        _remember_helpers(episode, aid)
    end
end

function Observer.reset()
    _players = {}
    table.clear(_episodes)
    table.clear(_pending)
    table.clear(_skull_claims)
    table.clear(_ability_uses)
    table.clear(_save_uses)
    table.clear(_syringe_uses)
end

function Observer.set_players(players)
    _players = players or {}
end

-- recorder(kind, helper_account_id), kind: "revives_and_rescues" or "disabled_helped".
function Observer.set_recorder(recorder)
    _recorder = recorder
end

function Observer.on_ability_used(_, aid, t)
    _remember_use(_ability_uses, aid, t)
end

function Observer.on_syringe_used(aid, t)
    _remember_use(_syringe_uses, aid, t)
end

-- A player completed a revive, net removal or ledge pull-up (the game's "saved" assists).
function Observer.on_save_done(aid, t)
    _remember_use(_save_uses, aid, t)
end

function Observer.on_interaction_success(target_unit)
    local target = _player_from_unit(target_unit)
    local aid = target and _account_id(target)
    if aid then
        local episode = _episodes[aid] or _pending[aid]
        if episode then
            episode.interaction_success_t = _now()
        end
    end
end

-- The servo skull starts its heal effect when it reaches the ally it is about to inject.
function Observer.on_effect_started(template_name, unit)
    if template_name ~= SKULL_EFFECT or not unit then
        return
    end

    local t = _now()
    local owner_aid = _account_id(_player_from_unit(unit))
    if not t or not owner_aid then
        return
    end

    local best_aid, best_distance
    for aid, episode in pairs(_episodes) do
        local distance = _distance(unit, episode.unit)
        if distance <= SKULL_MATCH_RADIUS and (not best_distance or distance < best_distance) then
            best_aid, best_distance = aid, distance
        end
    end

    if best_aid then
        _skull_claims[best_aid] = { owner_aid = owner_aid, t = t }
    end
end

-- A force_assist starts the assist at once: its progress starts right after the trigger, or,
-- when the start was not sampled, the episode ends within SHOUT_BEFORE_COMPLETION of it.
local function _in_trigger_window(episode, t, used_t)
    local progress_t = episode.progress_start_t
    if progress_t then
        return used_t >= progress_t - SHOUT_BEFORE_PROGRESS and used_t <= progress_t + SHOUT_AFTER_PROGRESS
    end
    return used_t >= t - SHOUT_BEFORE_COMPLETION and used_t <= t
end

-- uses: account id -> trigger time; accepts(helper, used_t, aid) -> whether this player's trigger
-- could have assisted the episode. The trigger closest to the episode's progress start wins.
local function _helper_for(episode, t, uses, accepts)
    local best_aid, best_gap
    local reference_t = episode.progress_start_t or t
    for aid, used_t in pairs(uses) do
        if _in_trigger_window(episode, t, used_t) then
            local helper = episode.helpers[aid]
            if helper and accepts(helper, used_t, aid) then
                local gap = math.abs(reference_t - used_t)
                if not best_gap or gap < best_gap then
                    best_aid, best_gap = aid, gap
                end
            end
        end
    end
    return best_aid
end

local function _ability_helper_for(episode, t)
    return _helper_for(episode, t, _ability_uses, function(helper, used_t)
        if helper.shout and helper.distance <= SHOUT_RADIUS then
            return true
        end
        return helper.prayer and helper.distance <= PRAYER_RADIUS
            and episode.start_t ~= nil
            and episode.start_t >= used_t - PRAYER_REVIVE_WINDOW - PRAYER_REVIVE_SLACK
    end)
end

local function _syringe_helper_for(episode, t, aid)
    return _helper_for(episode, t, _syringe_uses, function(helper, _, helper_aid)
        return helper_aid ~= aid and helper.distance <= SYRINGE_RADIUS
    end)
end

local function _save_helper_for(episode, t, aid)
    return _helper_for(episode, t, _save_uses, function(helper, _, helper_aid)
        return helper_aid ~= aid and helper.passive and helper.distance <= PASSIVE_SAVE_RADIUS
    end)
end

local function _finish_episode(aid, episode, new_state, t)
    local by_interaction = episode.interaction_success_t
        and math.abs(episode.end_t - episode.interaction_success_t) <= INTERACTION_GRACE
    -- A claim belongs to this episode only, however it ended.
    local claim = _skull_claims[aid]
    _skull_claims[aid] = nil

    if new_state == "dead" then
        return
    end

    if by_interaction then
        return
    end

    local helper_aid
    if claim and t - claim.t <= SKULL_MATCH_WINDOW then
        helper_aid = claim.owner_aid
    else
        -- Use current positions for helpers still present, as before.
        _remember_helpers(episode)
        helper_aid = _syringe_helper_for(episode, t, aid)
        if not helper_aid and episode.state == "knocked_down" then
            helper_aid = _ability_helper_for(episode, t)
        end
    end
    if not helper_aid and episode.state ~= "hogtied" then
        helper_aid = _save_helper_for(episode, t, aid)
    end

    if not helper_aid then
        return
    end

    local kind = episode.state == "netted" and "disabled_helped"
        or episode.state == "ledge_hanging" and "ledge_pull_up"
        or "revives_and_rescues"
    if _recorder and kind ~= "ledge_pull_up" then
        _recorder(kind, helper_aid)
    end
end

-- Called from the player health fixed_update hooks for every player unit (local and husk).
function Observer.sample(unit, player, state_name, unit_data_extension, known_aid)
    local aid = known_aid or _account_id(player)
    if not aid or not state_name then
        return
    end

    local episode = _episodes[aid]
    if episode and episode.unit ~= unit then
        _episodes[aid] = nil
        episode = nil
    end

    if HELP_STATES[state_name] then
        local t = _now()
        if not t then
            return
        end

        if not episode or episode.state ~= state_name then
            episode = { unit = unit, state = state_name, helpers = {}, start_t = t }
            _episodes[aid] = episode
            _remember_helpers(episode)
        end

        if unit_data_extension and unit_data_extension:has_component("assisted_state_input") then
            local assisted = unit_data_extension:read_component("assisted_state_input")
            local in_progress = assisted.in_progress
            if in_progress and not episode.in_progress then
                episode.progress_start_t = t
            end
            episode.in_progress = in_progress
        end
    elseif episode then
        _episodes[aid] = nil
        local t = _now()
        if t then
            _remember_helpers(episode)
            episode.end_t = t
            episode.new_state = state_name
            _pending[aid] = episode
        end
    end
end

function Observer.update()
    local t = _now()
    if not t then
        return
    end
    for aid, episode in pairs(_pending) do
        if t - episode.end_t >= FINISH_DELAY then
            _pending[aid] = nil
            _finish_episode(aid, episode, episode.new_state, episode.end_t)
        end
    end
end

return Observer

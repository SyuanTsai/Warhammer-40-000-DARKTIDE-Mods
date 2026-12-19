
--------------------------------------
--------------------------------------
-- Created by Leer
-- Fixed by Xiao
--------------------------------------
--------------------------------------

local mod = get_mod("clear_smoke")

local NetworkLookup = require("scripts/network_lookup/network_lookup")

local TalentSettings = require("scripts/settings/talent/talent_settings")
local holy_grenade_settings = TalentSettings.dauntless.abilities.holy_grenade

local active_decals = mod:persistent_table("smoke_active_decals")

local DECAL_UNIT_NAME = "content/levels/training_grounds/fx/decal_aoe_indicator"
local PACKAGE_NAME = "content/levels/training_grounds/missions/mission_tg_basic_combat_01"

local BASE_RADIUS = 10
local BASE_DURATION = 15
local EXTENDED_DURATION = 30

local HOLY_GRENADE_DIAMETER = holy_grenade_settings.radius * 2
local HOLY_GRENADE_DURATION = holy_grenade_settings.duration

local SMOKE_EFFECT_DURATION = 4
local DELETE_AFTER_DURATION_TIMER = 8

local SMOKE_FOG_TEMPLATE = "smoke_grenade_smoke_fog"
local HOLY_FOG_TEMPLATE = "holy_grenade_smoke_fog"


-- =========================================================
-- TIME
-- =========================================================

local function get_current_time()
    return Managers.time:time("main")
end


-- =========================================================
-- NETWORK FOG IDENTIFICATION
-- =========================================================

local FOG_TYPE_BY_TEMPLATE = {
    ["smoke_grenade_smoke_fog"] = "smoke",
    ["holy_grenade_smoke_fog"] = "holy",
}


local function get_fog_grenade_type(extension)
    -- First: local template identification.
    local template_name = extension._smoke_fog_template_name

    if template_name then
        local grenade_type = FOG_TYPE_BY_TEMPLATE[template_name]

        if grenade_type then
            return grenade_type
        end
    end

    -- Fallback: network husk identification.
    local session = extension._game_session
    local object_id = extension._game_object_id

    if session and object_id then
        local name_id = GameSession.game_object_field(
            session,
            object_id,
            "unit_name_id"
        )

        local unit_name = name_id
            and NetworkLookup.smoke_fog_unit[name_id]

        if type(unit_name) == "string" then
            if string.find(unit_name, "holy_grenade", 1, true) then
                return "holy"

            elseif string.find(unit_name, "smoke_grenade", 1, true) then
                return "smoke"
            end
        end
    end

    return nil
end

-- =========================================================
-- GRENADE TALENT
-- =========================================================

local function has_grenade_tinkerer_talent(unit)
    if not Unit.alive(unit) then
        return false
    end

    local player = Managers.state.player_unit_spawn:owner(unit)

    if player then
        local profile = player:profile()

        if profile and profile.archetype and profile.archetype.name == "veteran" then
            return profile.talents and profile.talents["veteran_improved_grenades"]
        end
    end

    return false
end


-- =========================================================
-- DECAL COLOR
-- =========================================================

local function set_decal_color(decal_unit, color_prefix)
    local r = (mod:get(color_prefix .. "_r") or 255) / 255
    local g = (mod:get(color_prefix .. "_g") or 255) / 255
    local b = (mod:get(color_prefix .. "_b") or 255) / 255

    local identity_value = Quaternion.identity()
    Quaternion.set_xyzw(identity_value, r, g, b, 0.5)

    Unit.set_vector4_for_material(
        decal_unit,
        "projector",
        "particle_color",
        identity_value,
        true
    )

    Unit.set_scalar_for_material(
        decal_unit,
        "projector",
        "color_multiplier",
        0.05
    )
end


-- =========================================================
-- SPAWN DECAL
-- =========================================================

local function spawn_radius_decal(
    position,
    world,
    duration,
    diameter,
    color_prefix,
    pulse_setting
)
    if not position then
        return
    end

    diameter = diameter or BASE_RADIUS

    local decal_unit = World.spawn_unit_ex(
        world,
        DECAL_UNIT_NAME,
        nil,
        position + Vector3(0, 0, 0.1)
    )

    if not Unit.alive(decal_unit) then
        return
    end

    Unit.set_local_scale(
        decal_unit,
        1,
        Vector3(diameter, diameter, diameter)
    )

    set_decal_color(decal_unit, color_prefix)

    table.insert(active_decals, {
        unit = decal_unit,
        world = world,
        diameter = diameter,
        pulse_setting = pulse_setting,
        destroy_time = get_current_time() + duration
    })
end


-- =========================================================
-- CREATE RADIUS DECAL
-- =========================================================

local function create_radius_decal(self, diameter, duration, grenade_type)
    local is_holy = grenade_type == "holy"

    local radius_setting = is_holy
        and "holy_show_radius"
        or "show_radius"

    if not mod:get(radius_setting) then
        return
    end

    local unit = self._unit

    if not Unit.alive(unit) then
        return
    end

    local world = self._world or Managers.world:world("level_world")

    local decal_diameter = diameter or BASE_RADIUS
    local decal_duration = duration

    -- Regular smoke grenade duration.
    if not decal_duration then
        decal_duration = has_grenade_tinkerer_talent(unit)
            and EXTENDED_DURATION
            or BASE_DURATION
    end

    -- Independent settings for each grenade.
    local color_prefix = is_holy and "holy_color" or "color"

    local pulse_setting = is_holy
        and "holy_pulse_effect"
        or "pulse_effect"

    local position = Unit.local_position(unit, 1)

    if not Managers.package:has_loaded(PACKAGE_NAME) then
        local position_box = Vector3Box(position)

        Managers.package:load(PACKAGE_NAME, "clear_smoke", function()
            spawn_radius_decal(
                position_box:unbox(),
                world,
                decal_duration,
                decal_diameter,
                color_prefix,
                pulse_setting
            )
        end)
    else
        spawn_radius_decal(
            position,
            world,
            decal_duration,
            decal_diameter,
            color_prefix,
            pulse_setting
        )
    end
end


-- =========================================================
-- PROJECTILE DETECTION
-- =========================================================

mod:hook_safe("ProjectileFxExtension", "destroy", function(self)
    local projectile_template = self._projectile_template

    if not projectile_template then
        return
    end

    local template_name = projectile_template.name

    -- Regular smoke grenade.
    if template_name == "smoke_grenade" then
        create_radius_decal(
            self,
            nil,
            nil,
            "smoke"
        )

    -- Sanctification / Holy Grenade.
    elseif template_name == "holy_grenade" then
        create_radius_decal(
            self,
            HOLY_GRENADE_DIAMETER,
            HOLY_GRENADE_DURATION,
            "holy"
        )
    end
end)


-- =========================================================
-- DECAL UPDATE
-- =========================================================

mod.update = function(self, dt)
    if not Managers.time then
        return
    end

    local t = get_current_time()

    if not t then
        return
    end

    for i = #active_decals, 1, -1 do
        local data = active_decals[i]

        if t >= data.destroy_time then
            if Unit.alive(data.unit) then
                World.destroy_unit(data.world, data.unit)
            end

            table.remove(active_decals, i)

        else
            if data.pulse_setting
                and mod:get(data.pulse_setting)
                and Unit.alive(data.unit)
            then
                local time_left = data.destroy_time - t

                if time_left <= 5 then
                    local pulse = math.sin(t * 12) * 0.5
                    local diameter = (data.diameter or BASE_RADIUS) + pulse

                    Unit.set_local_scale(
                        data.unit,
                        1,
                        Vector3(diameter, diameter, diameter)
                    )
                end
            end
        end
    end
end


-- =========================================================
-- STATE CLEANUP
-- =========================================================

function mod.on_game_state_changed(status, state_name)
    if state_name == "StateLoading" then
        for _, data in pairs(active_decals) do
            if Unit.alive(data.unit) then
                World.destroy_unit(data.world, data.unit)
            end
        end

        table.clear(active_decals)
    end
end


function mod.on_unload()
    for _, data in pairs(active_decals) do
        if Unit.alive(data.unit) then
            World.destroy_unit(data.world, data.unit)
        end
    end

    table.clear(active_decals)
end


-- =========================================================
-- SMOKE FOG SYSTEM
-- =========================================================

mod:hook("SmokeFogSystem", "update", function(func, self, context, dt, t, ...)
    local is_server = self._is_server
    local unit_to_extension_map = self._unit_to_extension_map
    local stopped_particles_map = self._stopped_particles_map

    for unit, extension in pairs(unit_to_extension_map) do
        local remaining_duration = extension:remaining_duration(t)
        local remaining_effect_duration = remaining_duration - SMOKE_EFFECT_DURATION

        -- Identify grenade type, including network husks.
        local grenade_type = get_fog_grenade_type(extension)

        -- Select independent smoke removal setting.
        local remove_setting = grenade_type == "holy"
            and "holy_remove_smoke"
            or "remove_smoke"

        local remove_smoke = mod:get(remove_setting)

        -- Particle control.
        if not remove_smoke then
            if remaining_effect_duration <= 0 and not stopped_particles_map[unit] then
                Unit.flow_event(unit, "lua_stop_spawning_particles")

            elseif remaining_effect_duration > 0 and stopped_particles_map[unit] then
                Unit.flow_event(unit, "lua_start_spawning_particles")
            end
        else
            Unit.flow_event(unit, "lua_stop_spawning_particles")
        end

        -- Expiration tracking.
        if remaining_duration <= 0 and not extension.is_expired then
            stopped_particles_map[unit] = true
            extension.is_expired = true

        elseif remaining_duration > 0 and extension.is_expired then
            stopped_particles_map[unit] = nil
            extension.is_expired = false
        end

        -- Server-side cleanup.
        if is_server
            and remaining_duration <= -DELETE_AFTER_DURATION_TIMER
            and not extension.marked_for_deletion
        then
            Managers.state.unit_spawner:mark_for_deletion(unit)
            extension.marked_for_deletion = true
        end
    end

    if is_server then
        self:_check_unit_collisions(t)
    end

    SmokeFogSystem.super.update(self, context, dt, t, ...)
end)

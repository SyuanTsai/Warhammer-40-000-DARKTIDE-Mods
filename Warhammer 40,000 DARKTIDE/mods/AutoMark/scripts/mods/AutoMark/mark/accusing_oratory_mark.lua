---@class AutoMarkMod:DMFMod
local mod                       = get_mod("AutoMark")
local context                   = mod.context
local TAG_NAMES                 = mod.TAG_NAMES

-- Imports
local TalentSettings            = require("scripts/settings/talent/talent_settings")
local dauntless_talent_settings = TalentSettings.dauntless

-- Global Cache
local Managers                  = Managers
local callback                  = callback

function mod:can_accusing_oratory()
    local ability_extension = context.player_ability_extension
    if not ability_extension then
        return false
    end

    return ability_extension:has_enough_ability_resource("combat_ability", dauntless_talent_settings.dauntless_passive_double_tag_taunt.ability_resource_cost)
end

local function accusing_oratory_mark_callback()
    if not mod:can_accusing_oratory() then
        return
    end

    local target_unit = mod:find_target_unit()
    if not target_unit then
        return
    end

    if mod:is_dormant_daemonhost(target_unit) then
        return
    end

    local tag_name = TAG_NAMES.SISTER_TAG
    mod:set_manual_mark(tag_name, target_unit)
end

mod.accusing_oratory_mark = function()
    if not context.mod_enabled or not context.game_mode_valid or context.class_name ~= "dauntless" or not context.has_accusing_oratory then
        return
    end

    local companion_command_tap = context.companion_command_tap
    if companion_command_tap == "double" then
        local cb = callback(accusing_oratory_mark_callback)
        Managers.state.game_mode:register_physics_safe_callback(cb)
    elseif companion_command_tap == "single" then
        local cb = callback(mod.enemy_mark_callback)
        Managers.state.game_mode:register_physics_safe_callback(cb)
    end
end

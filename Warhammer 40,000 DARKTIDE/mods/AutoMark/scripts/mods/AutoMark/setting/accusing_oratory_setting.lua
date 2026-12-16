---@class AutoMarkMod:DMFMod
local mod                                = get_mod("AutoMark")
local accusing_oratory_breed_settings    = mod.accusing_oratory_breed_settings

local ACCUSING_ORATORY_BREED_SETTING_IDS = {
    accusing_oratory_breed_override = true,
    accusing_oratory_mark_faith_threshold_breed = true,
}

function mod:is_accusing_oratory_breed_setting_id(setting_id)
    return ACCUSING_ORATORY_BREED_SETTING_IDS[setting_id]
end

function mod:set_menu_accusing_oratory_breed_settings(breed_name)
    local breed_settings = accusing_oratory_breed_settings[breed_name]
    mod:set("accusing_oratory_breed_override", breed_settings and breed_settings.override or false, false)
    mod:set("accusing_oratory_mark_faith_threshold_breed", breed_settings and breed_settings.faith_threshold or 0, false)
end

function mod:set_accusing_oratory_breed_setting(breed_name, setting_id, value)
    if accusing_oratory_breed_settings[breed_name] == nil then
        ---@class AutoMarkAccusingOratoryBreedSetting
        accusing_oratory_breed_settings[breed_name] = { override = false, faith_threshold = 0, faith_threshold_negative_zero = false }
    end
    if setting_id == "accusing_oratory_breed_override" then
        accusing_oratory_breed_settings[breed_name].override = value
    elseif setting_id == "accusing_oratory_mark_faith_threshold_breed" then
        accusing_oratory_breed_settings[breed_name].faith_threshold = value
        if value == -0 and 1 / value < 0 then
            accusing_oratory_breed_settings[breed_name].faith_threshold_negative_zero = true
        else
            accusing_oratory_breed_settings[breed_name].faith_threshold_negative_zero = false
        end
    end
    mod:set("accusing_oratory_breed_settings", accusing_oratory_breed_settings, false)
end

mod.reset_all_accusing_oratory_breed_settings = function()
    table.clear(accusing_oratory_breed_settings)
    mod:set("accusing_oratory_breed_settings", accusing_oratory_breed_settings, false)
    mod:set("accusing_oratory_breed_name", mod:get("accusing_oratory_breed_name"), true)
end

-- File: uptime\scripts\mods\uptime\libs\items.lua
local mod = get_mod("uptime"); if not mod then return end
local ItemUtils = mod:original_require("scripts/utilities/items")
local MasterItems = mod:original_require("scripts/backend/master_items")

function is_weapon(item)
    return ItemUtils.is_weapon(item)
end

-- Some wieldable ability items have empty weapon lore localisation keys.
local ability_item_names = {
    ["content/items/weapons/player/dauntless_whip"] = "loc_dauntless_ability_whip_name",
    ["content/items/weapons/player/grenade_holy"] = "loc_dauntless_ability_holy_grenade_name",
    ["content/items/weapons/player/dauntless_syringe_p1_m1"] = "loc_dauntless_ability_syringe_name",
    ["content/items/weapons/player/dauntless_beads"] = "loc_dauntless_ability_prayer_name",
    ["content/items/weapons/player/dauntless_banner"] = "loc_dauntless_ability_banner_name",
    ["content/items/weapons/player/dauntless_drone_area_buff"] = "loc_dauntless_ability_buff_drone_name",
}

local function nonempty_string(value)
    return type(value) == "string" and value ~= "" and value or nil
end

local function localize_valid_key(key)
    local localization = Managers.localization
    if nonempty_string(key) and localization and localization:exists(key) then
        return nonempty_string(Localize(key))
    end
end

local function localize_lore_name(field)
    return field and localize_valid_key(field.loc_id)
end

local function get_recorded_name(name)
    if nonempty_string(name) then
        -- Older records contain the actual error text, not the original item id.
        if string.find(name, "<", 1, true) then
            name = string.gsub(name, "<[^>]*>", function(part)
                local lower = string.lower(part)
                if string.find(lower, "<unlocalized", 1, true)
                    and string.find(lower, "string not found", 1, true) then
                    return ""
                end
                return part
            end)
            name = string.gsub(name, "^%s*(.-)%s*$", "%1")
            name = string.gsub(name, "%s%s+", " ")
        end
        if name ~= "" then
            return name
        end
    end
    return mod:localize("loc_loading_unknown")
end

local function get_item_name(item)
    if not item or not ItemUtils.is_weapon(item.item_type) then
        return ItemUtils.display_name(item)
    end

    local family = localize_lore_name(item.weapon_family_display_name)
    local pattern = localize_lore_name(item.weapon_pattern_display_name)
    local mark = localize_lore_name(item.weapon_mark_display_name)
    if family and pattern and mark then
        return string.format("%s %s %s", family, pattern, mark)
    end

    local item_name = nonempty_string(item.name)
    local display_name = localize_valid_key(item.display_name)
        or localize_valid_key(ability_item_names[item_name])
    if display_name then
        return display_name
    end

    if family or pattern or mark then
        local lore_name = family or ""
        if pattern then
            lore_name = lore_name ~= "" and lore_name .. " " .. pattern or pattern
        end
        if mark then
            lore_name = lore_name ~= "" and lore_name .. " " .. mark or mark
        end
        return lore_name
    end

    -- Keep unidentified items distinct rather than grouping them under one name.
    return item_name or nonempty_string(item.weapon_template) or get_recorded_name(nil)
end

function get_blessing_name(trait)
    if trait then
        local trait_id = trait.id
        local trait_item = MasterItems.get_item(trait_id)
        local desc = Localize(trait_item.display_name)
        -- local desc2 = Localize(trait_item.description, true, {power_level=1,time=2,stacks=3})
        return desc
    end
end

function get_blessing_description(trait)
    if trait then
        local trait_item = MasterItems.get_item(trait.id)
        return ItemUtils.trait_description(trait_item, trait.rarity or 4, 0)
    end
end

mod.items = {
    is_weapon = is_weapon,
    get_name = get_item_name,
    get_recorded_name = get_recorded_name,
    get_blessing_name = get_blessing_name,
    get_blessing_description = get_blessing_description,
}

return mod.items

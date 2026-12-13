local mod = get_mod("AnotherScoreboard")
local Archetypes = mod:original_require("scripts/settings/archetype/archetypes")
local Items = mod:original_require("scripts/utilities/items")
local ItemSlotSettings = mod:original_require("scripts/settings/item/item_slot_settings")
local InventorySettings = mod:original_require("scripts/ui/views/inventory_background_view/inventory_background_view_settings")
local PresetSettings = mod:original_require("scripts/ui/view_elements/view_element_profile_presets/view_element_profile_presets_settings")
local SaveData = mod:original_require("scripts/managers/save/save_data")
local TalentLayoutParser = mod:original_require("scripts/ui/views/talent_builder_view/utilities/talent_layout_parser")

-- Copies a player's build from a loadout snapshot into one of the game's own build presets
-- (local save data) on the local account's character of the same class. Nothing is equipped
-- here: the game applies the preset when the player selects it in the inventory.
local BuildCopy = {}
local WEAPON_SLOTS = { "slot_primary", "slot_secondary" }
local CURIO_SLOTS = { "slot_attachment_1", "slot_attachment_2", "slot_attachment_3" }
local LAYOUT_KEYS = { "talent_layout_file_path", "specialization_talent_layout_file_path" }
local copied_snapshots = setmetatable({}, { __mode = "k" })
local busy = false

-- "content/items/weapons/player/melee/combataxe_p1_m2" -> ".../combataxe_p1": every mark of one weapon.
function BuildCopy.weapon_family(item_name)
    if type(item_name) ~= "string" then
        return nil
    end

    return (item_name:gsub("_m%d+$", ""))
end

-- Points for every wanted trait the owned item also has, more when its tier is at least as high.
local function trait_score(wanted, owned, id_points, tier_points)
    local score, matched = 0, 0
    local used = {}
    for i = 1, #(wanted or {}) do
        local wanted_trait = wanted[i]
        for j = 1, #(owned or {}) do
            local owned_trait = owned[j]
            if not used[j] and owned_trait.id == wanted_trait.id then
                used[j] = true
                matched = matched + 1
                score = score + id_points
                if (owned_trait.rarity or 0) >= (wanted_trait.rarity or 0) then
                    score = score + tier_points
                end
                break
            end
        end
    end

    return score, matched
end

-- wanted: a snapshot weapon. candidates: { id, name, traits, perks, level } the character can equip
-- in that slot. Returns the best candidate of the same mark ("exact") or the same weapon ("family")
-- with the number of matching blessings, or nil when the character owns neither.
function BuildCopy.pick_weapon(wanted, candidates)
    local wanted_name = wanted and wanted.master_item_name
    local wanted_family = BuildCopy.weapon_family(wanted_name)
    if not wanted_family then
        return nil
    end

    local best, best_score, best_quality, best_blessings
    for i = 1, #candidates do
        local candidate = candidates[i]
        local quality = candidate.name == wanted_name and "exact"
            or BuildCopy.weapon_family(candidate.name) == wanted_family and "family" or nil
        if quality then
            local blessing_score, blessings = trait_score(wanted.blessings, candidate.traits, 20, 5)
            local perk_score = trait_score(wanted.perks, candidate.perks, 4, 1)
            local score = (quality == "exact" and 1000 or 0) + blessing_score + perk_score
                + (candidate.level or 0) * 0.001
            if not best or score > best_score then
                best, best_score, best_quality, best_blessings = candidate, score, quality, blessings
            end
        end
    end

    return best, best_quality, best_blessings
end

-- wanted: the snapshot's curios in order. candidates: { id, main, perks, level } owned curios.
-- current: the gear id now in each curio slot. Returns the gear id per slot (never one curio twice)
-- and how many slots got a curio of the wanted type. A slot without a match keeps its curio, or
-- takes any other one when that curio went to another slot.
function BuildCopy.pick_curios(wanted, candidates, current)
    local picks, used, matched = {}, {}, 0
    local by_id = {}
    for i = 1, #candidates do
        by_id[candidates[i].id] = candidates[i]
    end

    for slot = 1, #CURIO_SLOTS do
        local wanted_curio = wanted and wanted[slot]
        local wanted_main = wanted_curio and wanted_curio.main and wanted_curio.main.id
        local best, best_score
        for i = 1, #candidates do
            local candidate = candidates[i]
            if wanted_main and not used[candidate.id] and candidate.main == wanted_main then
                local score = trait_score(wanted_curio.perks, candidate.perks, 10, 2) + (candidate.level or 0) * 0.001
                if not best or score > best_score then
                    best, best_score = candidate, score
                end
            end
        end
        if best then
            picks[slot] = best.id
            used[best.id] = true
            matched = matched + 1
        end
    end

    for slot = 1, #CURIO_SLOTS do
        local current_id = current and current[slot]
        if not picks[slot] and current_id and by_id[current_id] and not used[current_id] then
            picks[slot] = current_id
            used[current_id] = true
        end
    end

    for slot = 1, #CURIO_SLOTS do
        if not picks[slot] then
            local best
            for i = 1, #candidates do
                local candidate = candidates[i]
                if not used[candidate.id] and (not best or (candidate.level or 0) > (best.level or 0)) then
                    best = candidate
                end
            end
            if best then
                picks[slot] = best.id
                used[best.id] = true
            end
        end
    end

    return picks, matched
end

-- The snapshot's selected nodes as a preset stores them (node name -> { tier, choice }), or nil and a reason:
-- "tree_changed" when a talent tree has another version or lacks a node, "no_talents" when the
-- snapshot has no selected node.
function BuildCopy.talent_nodes(snapshot, layouts)
    local by_name = {}
    for i = 1, #layouts do
        by_name[layouts[i].name] = layouts[i]
    end

    local nodes, count = {}, 0
    local captured_layouts = snapshot.layouts or {}
    for i = 1, #captured_layouts do
        local captured = captured_layouts[i]
        local captured_nodes = captured.nodes or {}
        if #captured_nodes > 0 then
            local layout = by_name[captured.name]
            if not layout or layout.version ~= captured.version then
                return nil, "tree_changed"
            end
            local known = {}
            for j = 1, #layout.nodes do
                known[layout.nodes[j].widget_name] = true
            end
            for j = 1, #captured_nodes do
                local record = captured_nodes[j]
                if not known[record.id] or type(record.tier) ~= "number" then
                    return nil, "tree_changed"
                end
                nodes[record.id] = { tier = record.tier, choice = record.choice or 0 }
                count = count + 1
            end
        end
    end

    if count == 0 then
        return nil, "no_talents"
    end

    return nodes
end

-- The local player's character when it has the class, otherwise the account's first one that does.
function BuildCopy.pick_character(characters, archetype_name, local_character_id)
    local found
    for i = 1, #(characters or {}) do
        local character = characters[i]
        if character.archetype == archetype_name then
            if character.id == local_character_id then
                return character
            end
            found = found or character
        end
    end

    return found
end

-- The slots InventoryBackgroundView._valid_slot_for_archetype accepts.
local function valid_slot(slot_name, archetype_name)
    local settings = ItemSlotSettings[slot_name]
    local ignored = InventorySettings.ignored_validation_slots
    if not settings or not settings.equipped_in_inventory or ignored and ignored[slot_name] then
        return false
    end

    local restrictions = settings.archetype_restrictions
    if not restrictions then
        return true
    end
    for i = 1, #restrictions do
        if restrictions[i] == archetype_name then
            return true
        end
    end

    return false
end

local function equipped_loadout(character, archetype_name)
    local loadout = {}
    for slot_name, item_id in pairs(character.inventory or {}) do
        if type(item_id) == "string" and valid_slot(slot_name, archetype_name) then
            loadout[slot_name] = item_id
        end
    end

    return loadout
end

-- The character's talents as selected nodes: the local player's live profile, or the backend
-- record unpacked the way ProfileUtils does it.
local function equipped_talents(character, archetype, local_player)
    local nodes = {}
    local profile = { archetype = archetype }
    if local_player and local_player:character_id() == character.id then
        local selected_nodes = local_player:profile().selected_nodes or {}
        for i = 1, #LAYOUT_KEYS do
            TalentLayoutParser.filter_layout_talents(profile, LAYOUT_KEYS[i], selected_nodes, nodes)
        end
    else
        local vocation = character.vocation or {}
        local packed = { vocation.talents or "", vocation.expertise or "" }
        for i = 1, #LAYOUT_KEYS do
            local path = archetype[LAYOUT_KEYS[i]]
            if path then
                TalentLayoutParser.unpack_backend_data(mod:original_require(path), packed[i], nodes)
            end
        end
    end
    for name, selection in pairs(nodes) do
        local tier = type(selection) == "table" and selection.tier
        if type(tier) ~= "number" or tier <= 0 then
            nodes[name] = nil
        end
    end

    return nodes
end

local function add_preset(presets, loadout, talents, talents_version)
    local icon_keys = PresetSettings.optional_preset_icon_reference_keys
    local index = #presets + 1
    local preset = {
        loadout = loadout,
        talents = talents,
        talents_version = talents_version,
        custom_icon_key = icon_keys[(index - 1) % #icon_keys + 1],
        id = math.uuid(),
    }
    presets[index] = preset

    return preset, index
end

local function item_candidate(gear_id, item)
    local main = item.traits and item.traits[1]

    return {
        id = gear_id,
        name = item.name,
        traits = item.traits,
        perks = item.perks,
        main = main and main.id,
        level = item.baseItemLevel,
    }
end

local function has_slot(item, slot_name)
    local slots = item.slots
    for i = 1, #(slots or {}) do
        if slots[i] == slot_name then
            return true
        end
    end

    return false
end

-- Writes the preset. Returns the lines to show the player, or nil and a failure key.
local function write_preset(snapshot, source_name, archetype, talents, character, items, local_player)
    local archetype_name = archetype.name
    local character_data = Managers.save:character_data(character.id)
    if not character_data then
        return nil, "build_copy_failed"
    end
    local presets = character_data.profile_presets
    if not presets then
        presets = { profile_presets_version = SaveData.default_character_data.profile_presets.profile_presets_version }
        character_data.profile_presets = presets
    end
    if #presets >= PresetSettings.max_profile_presets then
        return nil, "build_copy_presets_full"
    end

    local active_preset
    for i = 1, #presets do
        if presets[i].id == character_data.active_profile_preset_id then
            active_preset = presets[i]
        end
    end
    local equipped = equipped_loadout(character, archetype_name)
    local loadout = active_preset and active_preset.loadout and table.clone(active_preset.loadout)
        or table.clone(equipped)
    local profile = { archetype = archetype, gender = character.gender }
    local talents_version = TalentLayoutParser.talents_version(profile)
    local lines = {}

    local curio_candidates = {}
    local weapon_candidates = { slot_primary = {}, slot_secondary = {} }
    for gear_id, item in pairs(items) do
        if item.item_type == "GADGET" then
            curio_candidates[#curio_candidates + 1] = item_candidate(gear_id, item)
        elseif Items.is_item_compatible_with_profile(item, profile) then
            for i = 1, #WEAPON_SLOTS do
                if has_slot(item, WEAPON_SLOTS[i]) then
                    local list = weapon_candidates[WEAPON_SLOTS[i]]
                    list[#list + 1] = item_candidate(gear_id, item)
                end
            end
        end
    end

    for i = 1, #(snapshot.weapons or {}) do
        local wanted = snapshot.weapons[i]
        local candidates = weapon_candidates[wanted.slot]
        if candidates then
            local pick, quality, blessings = BuildCopy.pick_weapon(wanted, candidates)
            local name = wanted.name or wanted.template_name or wanted.slot
            if pick then
                loadout[wanted.slot] = pick.id
                lines[#lines + 1] = mod:localize("build_copy_weapon_" .. quality, name, blessings,
                    #(wanted.blessings or {}))
            else
                lines[#lines + 1] = mod:localize("build_copy_weapon_missing", name)
            end
        end
    end

    local wanted_curios = snapshot.curios or {}
    if #wanted_curios > 0 then
        local current = {}
        for i = 1, #CURIO_SLOTS do
            current[i] = loadout[CURIO_SLOTS[i]]
        end
        local picks, matched = BuildCopy.pick_curios(wanted_curios, curio_candidates, current)
        for i = 1, #CURIO_SLOTS do
            loadout[CURIO_SLOTS[i]] = picks[i]
        end
        lines[#lines + 1] = mod:localize("build_copy_curios", matched, #wanted_curios)
    end

    -- A character without presets gets its equipped build as the first, active one, as the game does
    -- when the player adds the first preset; selecting the copy would otherwise leave no way back.
    if #presets == 0 then
        local current_preset = add_preset(presets, equipped, equipped_talents(character, archetype, local_player),
            talents_version)
        character_data.active_profile_preset_id = current_preset.id
    end
    local _, index = add_preset(presets, loadout, talents, talents_version)
    Managers.save:queue_save()

    table.insert(lines, 1, mod:localize("build_copy_done", source_name, character.name or archetype_name, index))

    return lines
end

local function report(lines)
    mod:notify("%s", lines[1])
    for i = 1, #lines do
        mod:echo("%s", lines[i])
    end
end

local function fail(key, ...)
    busy = false
    report({ mod:localize(key, ...) })
end

-- snapshot: a player's loadout snapshot (AnotherScoreboard_loadout.lua). source_name: that player's name.
function BuildCopy.copy(snapshot, source_name)
    if busy then
        return
    end
    local archetype = snapshot and Archetypes[snapshot.archetype]
    if not archetype then
        return fail("build_copy_no_build")
    end
    if copied_snapshots[snapshot] then
        return fail("build_copy_already")
    end
    local talents, reason = BuildCopy.talent_nodes(snapshot, TalentLayoutParser.archetype_layouts(archetype))
    if not talents then
        return fail(reason == "tree_changed" and "build_copy_tree_changed" or "build_copy_no_build")
    end

    local backend = Managers.backend
    local characters_interface = backend and backend.interfaces and backend.interfaces.characters
    local gear_service = Managers.data_service and Managers.data_service.gear
    if not characters_interface or not gear_service then
        return fail("build_copy_failed")
    end

    busy = true
    source_name = source_name or "?"
    characters_interface:fetch():next(function(characters)
        local local_player = Managers.player and Managers.player:local_player(1)
        local character = BuildCopy.pick_character(characters, archetype.name,
            local_player and local_player:character_id())
        if not character then
            return fail("build_copy_no_character", Localize(archetype.archetype_name))
        end

        local slots = { WEAPON_SLOTS[1], WEAPON_SLOTS[2], CURIO_SLOTS[1], CURIO_SLOTS[2], CURIO_SLOTS[3] }
        return gear_service:fetch_inventory(character.id, slots):next(function(items)
            if not items then
                return fail("build_copy_failed")
            end
            -- An error inside a promise callback would otherwise reach the game's update.
            local ok, lines, failure = pcall(write_preset, snapshot, source_name, archetype, talents, character,
                items, local_player)
            if not ok then
                mod:warning("Build copy failed: %s", tostring(lines))
                return fail("build_copy_failed")
            end
            if not lines then
                return fail(failure)
            end
            busy = false
            copied_snapshots[snapshot] = true
            report(lines)
        end)
    end):catch(function()
        fail("build_copy_failed")
    end)
end

return BuildCopy

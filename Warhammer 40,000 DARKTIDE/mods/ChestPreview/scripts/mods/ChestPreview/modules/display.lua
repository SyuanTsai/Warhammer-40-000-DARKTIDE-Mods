-- Draws the rows modules/rows.lua finished: icons above each closed chest, a mark under each in the colour of how sure it is.
local UIWidget = require("scripts/managers/ui/ui_widget")

local TEMPLATE_NAME, MAX_ICONS, ICON_SIZE, BAR_HEIGHT = "ChestPreview_chest_contents", 4, 30, 4
-- Screen pixels from the marker node up to the bottom of the row, clear of the game's and LightweightMarkers' own marker
-- there; a larger size grows the row upwards.
local BOTTOM, STEP = -25, ICON_SIZE + 4
-- LightweightMarkers' icons and tints (categories.lua), { a, r, g, b }, in rows.ITEMS order; 14 is the filler for
-- "empty" and "more may come". Large ammo takes the loadout-preset icon once its package is in.
local I = "content/ui/materials/hud/interactions/icons/"
local PLAIN, DIAMANTINE, PLASTEEL = { 255, 216, 237, 190 }, { 255, 140, 200, 255 }, { 255, 255, 190, 120 }
local ICONS = {
    { I .. "pocketable_medkit", PLAIN }, { I .. "pocketable_ammo", PLAIN },
    { I .. "pocketable_syringe_ability", { 255, 255, 255, 30 } },
    { I .. "pocketable_syringe_power", { 255, 255, 30, 30 } },
    { I .. "pocketable_syringe_speed", { 255, 30, 150, 255 } }, { I .. "grenade", PLAIN },
    { I .. "pocketable_syringe_corruption", { 255, 30, 255, 30 } }, { I .. "ammunition", PLAIN },
    { I .. "ammunition", PLAIN }, { I .. "environment_generic", DIAMANTINE },
    { I .. "environment_generic", DIAMANTINE }, { I .. "environment_generic", PLASTEEL },
    { I .. "environment_generic", PLASTEEL }, { I .. "default", { 255, 255, 255, 255 } },
}
local FILLER, LARGE_CLIP = 14, 8
local PRESET_ICON = "content/ui/materials/icons/presets/preset_16"
local PRESET_PACKAGE = "packages/ui/view_elements/view_element_profile_presets/view_element_profile_presets"
-- Green, yellow, orange (also every mark of a stale rolling row), grey.
local MARKS = { { 40, 230, 70 }, { 255, 215, 40 }, { 255, 120, 30 }, { 120, 120, 120 } }
local STALE = 3
local ICON_IDS, MARK_IDS, shown = {}, {}, {}
-- Mod options (Display.configure): hidden icon indices, the size factor.
local hidden, scale = {}, 1
for i = 1, MAX_ICONS do
    ICON_IDS[i], MARK_IDS[i] = "icon_" .. i, "mark_" .. i
end

-- Seconds a row takes to fade in or out behind a wall.
local FADE_S = 0.2
local template = { name = TEMPLATE_NAME, unit_node = "ui_interaction_marker", max_distance = 60,
    check_line_of_sight = true, size = { ICON_SIZE, ICON_SIZE } }

-- Without see-through-walls a row shows only while its marker's raycast finds the chest clear: the element raycasts a
-- drawn marker whose copy of the template checks line of sight, sets raycast_result from the hit and calls this after
-- deciding draw (hud_element_world_markers.lua:289, :441-458, :467-470, :721, :791). The row fades through the widget's
-- own alpha_multiplier (ui_widget.lua:341), which stays between frames, so a frame that draws it anyway shows nothing.
template.update_function = function(_, _, widget, marker, self, dt)
    local alpha = 1
    if self.check_line_of_sight then
        local step = (dt or 0) / FADE_S
        alpha = math.max(0, math.min(1, (widget.alpha_multiplier or 0) + (marker.raycast_result == false and step or -step)))
    end
    widget.alpha_multiplier = alpha
    if alpha == 0 then marker.draw = false end
end

template.create_widget_defintion = function(_, scenegraph_id)
    local passes = {}
    for i = 1, MAX_ICONS do
        passes[#passes + 1] = { pass_type = "rect", style_id = MARK_IDS[i], style = { visible = false,
            horizontal_alignment = "center", vertical_alignment = "center", size = { ICON_SIZE, BAR_HEIGHT },
            offset = { 0, 0, 1 }, color = { 255, 255, 255, 255 } } }
        passes[#passes + 1] = { pass_type = "texture", style_id = ICON_IDS[i], value_id = ICON_IDS[i],
            value = ICONS[FILLER][1], style = { visible = false, horizontal_alignment = "center",
            vertical_alignment = "center", size = { ICON_SIZE, ICON_SIZE }, offset = { 0, 0, 2 },
            color = { 255, 255, 255, 255 } } }
    end
    return UIWidget.create_definition(passes, scenegraph_id)
end

-- The first MAX_ICONS items of the row that are not hidden; none draws nothing.
local function apply(widget, row, stale, ready)
    local style, content, n = widget.style, widget.content, 0
    for j = 1, row.n do
        if n < MAX_ICONS and not hidden[row[j].icon] then n, shown[n + 1] = n + 1, row[j] end
    end
    local size, bar = ICON_SIZE * scale, BAR_HEIGHT * scale
    for i = 1, MAX_ICONS do
        local icon_style, mark_style, item = style[ICON_IDS[i]], style[MARK_IDS[i]], shown[i]
        icon_style.visible, mark_style.visible = i <= n, i <= n
        if i <= n then
            local index = item.icon
            local tint, mark = ICONS[index][2], MARKS[stale and STALE or item.mark]
            local color, mark_color, alpha = icon_style.color, mark_style.color, item.alpha
            content[ICON_IDS[i]] = index == LARGE_CLIP and ready and PRESET_ICON or ICONS[index][1]
            color[1], color[2], color[3], color[4] = alpha, tint[2], tint[3], tint[4]
            mark_color[1], mark_color[2], mark_color[3], mark_color[4] = alpha, mark[1], mark[2], mark[3]
            icon_style.size[1], icon_style.size[2], mark_style.size[1], mark_style.size[2] = size, size, size, bar
            icon_style.offset[1], icon_style.offset[2] = (i - (n + 1) * 0.5) * STEP * scale, BOTTOM - 1.5 * bar - size * 0.5
            mark_style.offset[1], mark_style.offset[2] = icon_style.offset[1], BOTTOM - 0.5 * bar
        end
    end
end

local function current_element()
    local hud = Managers.ui and Managers.ui:get_hud()
    return hud and hud:element("HudElementWorldMarkers")
end

return function()
    local Display = {}
    -- The world markers element the ids belong to; another HUD's ids mean nothing there. Per chest level index:
    -- the capture chest ({ li, unit, ... }), its row and its marker id.
    local element, chests, rows, ids = nil, {}, {}, {}
    local gen, package_id, ready, added = 0, nil, false, nil
    local function on_added(id) added = id end

    local function show(li, markers_by_id)
        local unit = chests[li].unit
        if not ALIVE[unit] then return Display.remove(li) end
        local marker = ids[li] and markers_by_id[ids[li]]
        if not marker then
            added = nil
            Managers.event:trigger("add_world_marker_unit", TEMPLATE_NAME, unit, on_added)
            ids[li], marker = added, added and markers_by_id[added]
        end
        local row = rows[li]
        -- The element draws a clone of the template (hud_element_world_markers.lua:77-78) and reads its max_distance
        -- and check_line_of_sight every frame (:282, :289).
        if marker then
            marker.template.max_distance = template.max_distance
            marker.template.check_line_of_sight = template.check_line_of_sight
            apply(marker.widget, row, row.rolls and row.gen < gen, ready)
        end
    end

    local function show_all(markers_by_id)
        for li in pairs(rows) do show(li, markers_by_id) end
    end

    -- Follows the current element: a new one forgets the old one's ids and gets every row again.
    local function sync()
        local now = current_element()
        if now == element then return false end
        element, ids = now, {}
        if now then
            now._marker_templates[TEMPLATE_NAME] = template
            show_all(now._markers_by_id)
        end
        return true
    end

    function Display.set_row(chest, row)
        chests[chest.li], rows[chest.li] = chest, row
        if not sync() and element then show(chest.li, element._markers_by_id) end
    end

    function Display.remove(li)
        sync()
        if element and ids[li] and element._markers_by_id[ids[li]] then
            Managers.event:trigger("remove_world_marker", ids[li])
        end
        chests[li], rows[li], ids[li] = nil, nil, nil
    end

    -- Every update: follows the HUD element, the preset package and the newest opening (gen); no garbage when
    -- nothing changed.
    function Display.tick(new_gen)
        local redraw = new_gen ~= gen
        gen = new_gen
        if package_id and not ready and Managers.package:has_loaded_id(package_id) then ready, redraw = true, true end
        if not sync() and redraw and element then show_all(element._markers_by_id) end
    end

    -- Mod options: hidden icon indices ({ [index] = true }), size factor, view distance, see through walls; the rows on
    -- screen are drawn again (none while disabled or before a mission's first row).
    function Display.configure(new_hidden, new_scale, distance, walls)
        hidden, scale, template.max_distance, template.check_line_of_sight = new_hidden, new_scale, distance, not walls
        if element and element == current_element() then show_all(element._markers_by_id) end
    end

    -- After the HUD is gone (mission exit): its markers went with it.
    function Display.forget()
        element, chests, rows, ids, gen = nil, {}, {}, {}, 0
    end

    -- While the HUD may still exist (disable, unload, a new mission, a stood-down mission).
    function Display.clear()
        if element and element == current_element() then
            for _, id in pairs(ids) do Managers.event:trigger("remove_world_marker", id) end
            element._marker_templates[TEMPLATE_NAME] = nil
        end
        Display.forget()
    end

    function Display.package_load()
        package_id = package_id or Managers.package:load(PRESET_PACKAGE, "ChestPreview")
    end

    function Display.package_release()
        if package_id then Managers.package:release(package_id) end
        package_id, ready = nil, false
    end

    return Display
end

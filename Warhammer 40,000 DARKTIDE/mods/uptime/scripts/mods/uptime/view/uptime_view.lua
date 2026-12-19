-- File: uptime/scripts/mods/uptime/view/uptime_view.lua
local mod = get_mod("uptime"); if not mod then return end
local DMF = get_mod("DMF")

local UIRenderer = mod:original_require("scripts/managers/ui/ui_renderer")
local UIWidget = mod:original_require("scripts/managers/ui/ui_widget")
local UIWidgetGrid = mod:original_require("scripts/ui/widget_logic/ui_widget_grid")
local renderer = mod:io_dofile("uptime/scripts/mods/uptime/view/uptime_row_v1")
local Definitions = mod:io_dofile("uptime/scripts/mods/uptime/view/uptime_view_definitions")
mod:io_dofile("uptime/scripts/mods/uptime/view/uptime_view_data_handler")
local tooltip_definition = mod:io_dofile("uptime/scripts/mods/uptime/view/tooltip_definition")
local uptime_mission_overview = mod:io_dofile("uptime/scripts/mods/uptime/view/uptime_mission_overview")
local get_scoreboard_widgets = mod:io_dofile("uptime/scripts/mods/uptime/view/uptime_scoreboard")

local UptimeView = class("UptimeView", "BaseView")

-- Asset packages from the Options view do not necessarily include every
-- material used by the detail view (notably in tg_shooting_range).
-- Request independently packaged assets before drawing the view.
local DETAIL_VIEW_MATERIALS = {
    "content/ui/materials/frames/dropshadow_heavy",
    "content/ui/materials/frames/inner_shadow_medium",
    "content/ui/materials/backgrounds/terminal_basic",
    "content/ui/materials/dividers/horizontal_frame_big_upper",
    "content/ui/materials/dividers/horizontal_frame_big_lower",
    "content/ui/materials/icons/buffs/hud/buff_container_with_background",
    "content/ui/materials/frames/talents/talent_icon_container",
    "content/ui/materials/base/ui_gradient_color_base",
    "content/ui/materials/backgrounds/default_square",
    "content/ui/materials/gradients/gradient_vertical",
    "content/ui/materials/frames/dropshadow_medium",
    "content/ui/materials/frames/frame_tile_2px",
    "content/ui/materials/frames/frame_corner_2px",
}

local show_mission_overview = true
local VIEW_COMBINED = 1
local VIEW_UPTIME = 2
local VIEW_SCOREBOARD = 3
local HISTORY_CARD_SCENE = "history_scoreboard_cards"

local function scoreboard_tracking_enabled()
    if type(mod.scoreboard_tracking_enabled) ~= "function" then
        return false
    end

    return mod.scoreboard_tracking_enabled()
end

function UptimeView:init(settings, context)
    self._definitions = Definitions
    local mission_secene = self._definitions.mission_section_scene_graph_id
    if not show_mission_overview then
        local row_scene = self._definitions.row_grid_scene_graph_id
        local mission_height = self._definitions.scenegraph_definition[mission_secene].size[2]
        self._definitions.scenegraph_definition[mission_secene].size[2] = 0
        self._definitions.scenegraph_definition[row_scene].position[2] = self._definitions.scenegraph_definition
            [row_scene].position[2] - mission_height
    end
    self._mission_scene = self._definitions.scenegraph_definition[mission_secene]
    self._history_entry_file = context.entry.file
    self.display_values = mod:generate_display_values(context.entry)
    self._widgets, self._widgets_by_name = {}, {}
    self._row_content_widgets = {}
    self._row_alignment_widgets = {}
    self._row_extra_widgets_by_row = {}
    self._scoreboard_widgets = {}
    self._scoreboard_alignment_widgets = {}
    self._history_card_widgets = {}
    self._history_view_mode = VIEW_COMBINED

    UptimeView.super.init(self, self._definitions, settings)
    self._pass_input = true
end

function UptimeView:on_enter()
    self._uptime_icon_packages_unloaded = false
    self._uptime_resource_ids = {}
    self._uptime_resources_ready = false

    local resource_ids = self._uptime_resource_ids
    local seen = {}
    local function request_resource(name)
        if type(name) ~= "string" or name == "" or seen[name] then
            return
        end

        seen[name] = true
        local id = mod.packages.load_resource(name)
        if id then
            resource_ids[#resource_ids + 1] = id
        end
    end

    self:for_all_icons(request_resource)
    for i = 1, #DETAIL_VIEW_MATERIALS do
        request_resource(DETAIL_VIEW_MATERIALS[i])
    end

    if show_mission_overview then
        self:create_mission_section(self.display_values.mission)
    end
    self:create_rows(self.display_values.buffs, self.display_values.weapons)

    self._uptime_panel_width = self:_scenegraph_size("container")
    self._has_scoreboard = self.display_values.damage ~= nil and scoreboard_tracking_enabled()
        and type(mod.create_history_scoreboard_cards) == "function"

    local cycle_button = self._widgets_by_name.history_view_cycle
    if self.display_values.damage and scoreboard_tracking_enabled() then
        self:create_scoreboard_section(self.display_values.damage)
    end
    if self._has_scoreboard then
        self:_create_history_scoreboard(self.display_values.damage)
        local mode = mod.history_detail_mode or VIEW_COMBINED
        self:_apply_history_view_mode(mode)
        local hotspot = cycle_button.content.hotspot
        local function queue_cycle()
            -- The hotspot callback runs during UI drawing. Change the layout
            -- on the next update, not in the middle of an active renderer pass.
            self._history_cycle_requested = true
        end
        hotspot.pressed_callback = queue_cycle
        hotspot.double_click_callback = queue_cycle
    else
        cycle_button.visible = false
        self._widgets_by_name.scoreboard_scrollbar.visible = self._scoreboard_grid ~= nil
    end

    UptimeView.super.on_enter(self)
    mod.active_uptime_log_file = self._history_entry_file
end

function UptimeView:create_mission_section(mission)
    local widgets = uptime_mission_overview(self, mission, renderer.get_width(self))
    for _, widget in pairs(widgets) do
        self._widgets[#self._widgets + 1] = widget
    end
end

function UptimeView:create_scoreboard_section(damage)
    local sb_width = 250

    local current_width, current_height = self:_scenegraph_size("container")

    -- Expand container so the background stretches to fit the scoreboard
    local padding = 40
    local new_width = current_width + sb_width + padding
    self:_set_scenegraph_size("container", new_width, current_height)

    -- Position the scoreboard section to the right of the main uptime rows
    local row_y = self._definitions.scenegraph_definition[self._definitions.row_grid_scene_graph_id].position[2]
    self:_set_scenegraph_position("scoreboard_grid_base", current_width, row_y, 0)

    -- Preserve the existing 75px bottom margin as the mission section grows.
    local sb_height = current_height - row_y - 75
    if sb_height < 400 then sb_height = 400 end

    self:_set_scenegraph_size("scoreboard_grid_base", sb_width, sb_height)
    self:_set_scenegraph_size("scoreboard_scrollbar", nil, sb_height)

    -- Fetch the array of individual row widgets
    local widgets = get_scoreboard_widgets(self, damage, sb_width)

    for _, widget in ipairs(widgets) do
        self._scoreboard_widgets[#self._scoreboard_widgets + 1] = widget
        self._scoreboard_alignment_widgets[#self._scoreboard_alignment_widgets + 1] = {
            name = widget.name,
            size = widget.content.size,
        }
        self._widgets_by_name[widget.name] = widget
    end

    self:_setup_scoreboard_grid()
end

function UptimeView:_create_history_scoreboard(damage)
    local cards, width, height = mod.create_history_scoreboard_cards(self, damage, HISTORY_CARD_SCENE)
    self._history_card_widgets = cards
    self._history_cards_width = width
    self:_set_scenegraph_size(HISTORY_CARD_SCENE, width, height)

    -- Preserve the local player's damage-type breakdown from the list view.
    -- It is separate from the seven team metrics in the tactical cards.
    local local_player = damage.local_player
    if local_player then
        local fields = {
            { "loc_damage_melee", local_player.melee_str },
            { "loc_damage_ranged", local_player.ranged_str },
            { "loc_damage_blitz", local_player.blitz_str },
            { "loc_damage_dot", local_player.dot_str },
            { "loc_damage_total", local_player.total_str },
        }
        local passes = {
            { pass_type = "rect", style = { color = Color.black(150, true), offset = { 0, 0, 10 } } },
            {
                pass_type = "text", value = mod:localize("loc_scoreboard_local_player"),
                style = {
                    font_type = "machine_medium", font_size = 18,
                    text_color = Color.ui_terminal(255, true),
                    text_horizontal_alignment = "center", text_vertical_alignment = "center",
                    size = { width, 20 }, offset = { 0, 0, 30 },
                },
            },
        }
        local cell_width = width / #fields
        for i = 1, #fields do
            local field = fields[i]
            local x = (i - 1) * cell_width
            passes[#passes + 1] = {
                pass_type = "text", value = mod:localize(field[1]),
                style = {
                    font_type = "machine_medium", font_size = 16,
                    text_color = Color.terminal_text_header(255, true),
                    text_horizontal_alignment = "center", text_vertical_alignment = "center",
                    size = { cell_width, 19 }, offset = { x, 20, 30 },
                },
            }
            passes[#passes + 1] = {
                pass_type = "text", value = field[2] or "0",
                style = {
                    font_type = "machine_medium", font_size = 16,
                    text_color = i == #fields and Color.ui_orange_light(255, true) or Color.ui_grey_light(255, true),
                    text_horizontal_alignment = "center", text_vertical_alignment = "center",
                    size = { cell_width, 20 }, offset = { x, 39, 30 },
                },
            }
        end
        local definition = UIWidget.create_definition(passes, HISTORY_CARD_SCENE, nil, { width, 60 })
        local widget = self:_create_widget("uptime_history_local_damage", definition)
        widget.offset = { 0, height + 10, 20 }
        cards[#cards + 1] = widget
    end

    for i = 1, #cards do
        self._widgets[#self._widgets + 1] = cards[i]
    end

    -- Keep the panel and button stationary in all three modes. Widen only
    -- if the configured uptime columns would otherwise leave too little room
    -- for two full-size tactical cards.
    local width_now = self:_scenegraph_size("container")
    self._history_panel_width = math.max(width_now, width + 75)
    self:_set_scenegraph_size("container", self._history_panel_width, nil)
end

local function clear_widget_hover(widgets)
    for i = 1, #widgets do
        local widget = widgets[i]
        local content = widget.content
        if content.hotspot then
            content.hotspot.is_hover = false
        end
        local ids = widget.loadout_hotspot_ids or {}
        for j = 1, #ids do
            if content[ids[j]] then
                content[ids[j]].is_hover = false
            end
        end
    end
end

function UptimeView:_apply_history_view_mode(mode)
    if not self._has_scoreboard then
        return
    end
    if mode ~= VIEW_COMBINED and mode ~= VIEW_UPTIME and mode ~= VIEW_SCOREBOARD then
        mode = VIEW_COMBINED
    end

    self._history_view_mode = mode
    mod.history_detail_mode = mode
    local show_rows = mode ~= VIEW_SCOREBOARD
    local show_list = mode == VIEW_COMBINED
    local show_cards = mode == VIEW_SCOREBOARD

    self._widgets_by_name.scrollbar.visible = show_rows
    self._widgets_by_name.scoreboard_scrollbar.visible = show_list
    self._widgets_by_name.history_view_cycle.content.mode_index = tostring(mode) .. "/3"
    self._widgets_by_name.tooltip.visible = false

    local cards = self._history_card_widgets
    for i = 1, #cards do
        cards[i].visible = show_cards
    end
    clear_widget_hover(self._row_content_widgets)
    clear_widget_hover(self._scoreboard_widgets)
    clear_widget_hover(cards)

    local width = self._history_panel_width
    local row_x = show_list and 25 or 25 + (width - self._uptime_panel_width) * 0.5
    self:_set_scenegraph_position(self._definitions.row_grid_scene_graph_id, row_x, nil, nil)
    self:_set_scenegraph_position(self._definitions.mission_section_scene_graph_id, row_x, nil, nil)
    self:_set_scenegraph_position(HISTORY_CARD_SCENE, (width - self._history_cards_width) * 0.5, nil, nil)
end

function UptimeView:on_exit(...)
    mod.active_uptime_log_file = nil
    UptimeView.super.on_exit(self, ...)
end

function UptimeView:destroy(...)
    UptimeView.super.destroy(self, ...)

    if not self._uptime_icon_packages_unloaded then
        self._uptime_icon_packages_unloaded = true
        self:for_all_icons(mod.packages.unload_resource)
    end
end

function UptimeView:for_all_icons(func)
    if not func then
        return
    end

    local display_values = self.display_values or {}
    local buffs = display_values.buffs or {}

    for _, buff in pairs(buffs) do
        func(buff.icon)
        if buff.tracking_type == "proc" then
            func(buff.gradient_map)
        end
    end

    local weapons = display_values.weapons or {}

    for _, weapon_entry in pairs(weapons) do
        local weapon_buffs = weapon_entry.buffs or {}

        for _, buff in pairs(weapon_buffs) do
            func(buff.icon)
        end
    end

    local damage = display_values.damage
    local team = damage and damage.team or {}

    for i = 1, #team do
        local loadout_icons = team[i].loadout_icons or {}
        for j = 1, #loadout_icons do
            local icon_data = loadout_icons[j]
            if icon_data then
                func(icon_data.icon)
                func(icon_data.gradient_map)
            end
        end

        local loadout_weapons = team[i].loadout_weapons or {}
        for j = 1, #loadout_weapons do
            local weapon_data = loadout_weapons[j]
            if weapon_data then
                func(weapon_data.icon)
            end
        end
    end
end

function UptimeView:_add_row_content_widget(widget, height, extra_widgets)
    if not widget then
        return
    end

    local row_width = renderer.get_width(self)
    widget.content.size = widget.content.size or { row_width, height }
    widget.content.size[1] = row_width
    widget.content.size[2] = height

    local row_content_widgets = self._row_content_widgets
    local row_alignment_widgets = self._row_alignment_widgets

    row_content_widgets[#row_content_widgets + 1] = widget
    row_alignment_widgets[#row_alignment_widgets + 1] = {
        name = widget.name,
        size = widget.content.size,
    }

    self._row_extra_widgets_by_row[widget] = extra_widgets or {}
end

function UptimeView:create_rows(buffs, weapons)
    self._row_content_widgets = {}
    self._row_alignment_widgets = {}
    self._row_extra_widgets_by_row = {}

    local sorted_buffs = {}
    for _, buff in pairs(buffs) do
        table.insert(sorted_buffs, buff)
    end
    table.sort(sorted_buffs, function(a, b)
        local a_proc = a.tracking_type == "proc"
        local b_proc = b.tracking_type == "proc"
        if a_proc ~= b_proc then return not a_proc end
        if a_proc then
            if a.proc_count ~= b.proc_count then return a.proc_count > b.proc_count end
            return (a.talent_id or "") < (b.talent_id or "")
        end
        return a.uptime_combat > b.uptime_combat
    end)

    local header_row = renderer.create_header_row(self)
    self:_add_row_content_widget(header_row, renderer.row_height * 2)

    local index = 2 -- header row is double height

    for _, buff in ipairs(sorted_buffs) do
        local widgets = renderer.create_row(self, buff, index)
        local row_widget = widgets[1]
        local extra_widgets = {}

        for i = 2, #widgets do
            extra_widgets[#extra_widgets + 1] = widgets[i]
        end

        self:_add_row_content_widget(row_widget, renderer.row_height, extra_widgets)
        index = index + 1
    end

    for weapon_name, weapon_entry in pairs(weapons or {}) do
        local weapon_widget = renderer.create_weapon_row(self, weapon_name, weapon_entry, index)
        self:_add_row_content_widget(weapon_widget, renderer.row_height)
        index = index + 1

        for _, buff in pairs(weapon_entry.buffs) do
            local widgets = renderer.create_row(self, buff, index)
            local row_widget = widgets[1]
            local extra_widgets = {}

            for i = 2, #widgets do
                extra_widgets[#extra_widgets + 1] = widgets[i]
            end

            self:_add_row_content_widget(row_widget, renderer.row_height, extra_widgets)
            index = index + 1
        end
    end

    local horizontal_margins_for_border = 75
    local final_width = renderer.get_width(self) + horizontal_margins_for_border

    local vertical_margins_for_border = 250
    local rows_height = index * renderer.row_height
    local mission_height = self._mission_scene and self._mission_scene.size[2] or 0
    local max_panel_height = self._definitions.max_panel_height or 1040
    local max_rows_height = math.max(max_panel_height - mission_height - vertical_margins_for_border, renderer
        .row_height)
    local visible_rows_height = max_rows_height
    local final_height = max_panel_height
    local row_grid_scene_graph_id = self._definitions.row_grid_scene_graph_id

    self:_set_scenegraph_size("container", final_width, final_height)
    self:_set_scenegraph_size(row_grid_scene_graph_id, renderer.get_width(self), visible_rows_height)
    self:_set_scenegraph_size("scrollbar", nil, visible_rows_height)

    self:_setup_row_grid()
end

function UptimeView:_setup_row_grid()
    local widgets_by_name = self._widgets_by_name
    local scrollbar_widget = widgets_by_name and widgets_by_name.scrollbar
    local row_grid_scene_graph_id = self._definitions.row_grid_scene_graph_id
    local row_scene_graph_id = self._definitions.row_scene_graph_id

    if not (scrollbar_widget and row_grid_scene_graph_id and row_scene_graph_id and self._row_content_widgets) then
        return
    end

    local grid = UIWidgetGrid:new(
        self._row_content_widgets,
        self._row_alignment_widgets,
        self._ui_scenegraph,
        row_grid_scene_graph_id,
        "down",
        { 0, 0 },
        nil,
        false
    )

    grid:set_render_scale(self._render_scale)
    grid:assign_scrollbar(scrollbar_widget, row_scene_graph_id, row_grid_scene_graph_id)
    grid:set_scrollbar_progress(0)
    grid:set_scroll_step_length(100)

    if DMF and DMF.get and scrollbar_widget.content then
        local scroll_speed = DMF:get("dmf_options_scrolling_speed")
        if scroll_speed then
            scrollbar_widget.content.scroll_speed = scroll_speed
        end
    end

    if scrollbar_widget.content then
        scrollbar_widget.content.visible = grid:can_scroll()
    end

    self._row_content_grid = grid
end

function UptimeView:_setup_scoreboard_grid()
    local scrollbar_widget = self._widgets_by_name.scoreboard_scrollbar

    if not (scrollbar_widget and self._scoreboard_widgets and #self._scoreboard_widgets > 0) then
        return
    end

    local grid = UIWidgetGrid:new(
        self._scoreboard_widgets,
        self._scoreboard_alignment_widgets,
        self._ui_scenegraph,
        "scoreboard_grid_base",
        "down",
        { 0, 0 },
        nil,
        false
    )

    grid:set_render_scale(self._render_scale)
    grid:assign_scrollbar(scrollbar_widget, "scoreboard_grid_content", "scoreboard_grid_base")
    grid:set_scrollbar_progress(0)
    grid:set_scroll_step_length(100)

    if DMF and DMF.get and scrollbar_widget.content then
        local scroll_speed = DMF:get("dmf_options_scrolling_speed")
        if scroll_speed then
            scrollbar_widget.content.scroll_speed = scroll_speed
        end
    end

    if scrollbar_widget.content then
        scrollbar_widget.content.visible = grid:can_scroll()
    end

    self._scoreboard_grid = grid
end

function UptimeView:_scenegraph_position_relative_to_container(scenegraph_id)
    local x = 0
    local y = 0
    local current_id = scenegraph_id
    local scenegraph_definition = self._definitions and self._definitions.scenegraph_definition
    local ui_scenegraph = self._ui_scenegraph
    local visited = {}

    while current_id and current_id ~= "container" and not visited[current_id] do
        visited[current_id] = true

        local scene = ui_scenegraph and ui_scenegraph[current_id]
        local position = scene and scene.position

        if position then
            x = x + (position[1] or 0)
            y = y + (position[2] or 0)
        end

        local definition = scenegraph_definition and scenegraph_definition[current_id]
        current_id = definition and definition.parent
    end

    return x, y
end

function UptimeView:_get_hovered_loadout_tooltip(widget)
    if not widget then
        return nil
    end

    local loadout_tooltips = widget.loadout_tooltips
    local loadout_hotspot_ids = widget.loadout_hotspot_ids

    if not loadout_tooltips or not loadout_hotspot_ids then
        return nil
    end

    for i = 1, #loadout_hotspot_ids do
        local hotspot_id = loadout_hotspot_ids[i]
        local hotspot_content = widget.content and widget.content[hotspot_id]
        local tooltip = loadout_tooltips[i]

        if hotspot_content and hotspot_content.is_hover and tooltip then
            local hotspot_style = widget.style and widget.style[hotspot_id]
            local hotspot_offset = hotspot_style and hotspot_style.offset

            return tooltip, hotspot_offset
        end
    end

    return nil
end

function UptimeView:update(dt, t, input_service, ...)
    if self._history_cycle_requested then
        self._history_cycle_requested = false
        self:_apply_history_view_mode(self._history_view_mode % 3 + 1)
    end

    local mode = self._history_view_mode
    local row_grid = mode ~= VIEW_SCOREBOARD and self._row_content_grid
    local sb_grid = mode == VIEW_COMBINED and self._scoreboard_grid
    if row_grid then
        row_grid:update(dt, t, input_service)
    end
    if sb_grid then
        sb_grid:update(dt, t, input_service)
    end

    local show_tooltip = false
    if mode ~= VIEW_SCOREBOARD then
        local row_widgets = self._row_content_widgets
        for i = 1, #row_widgets do
            local widget = row_widgets[i]
            if (not row_grid or row_grid:is_widget_visible(widget, renderer.row_height)) and (widget.content.hotspot or {}).is_hover and widget.buff and widget.buff.tooltip then
                show_tooltip = true
                self:setup_tooltip(widget.buff.tooltip, widget)
            end
        end
    end

    local sb_widgets = mode == VIEW_SCOREBOARD and self._history_card_widgets
        or mode == VIEW_COMBINED and self._scoreboard_widgets
    if sb_widgets then
        for i = 1, #sb_widgets do
            local widget = sb_widgets[i]
            if widget and (not sb_grid or sb_grid:is_widget_visible(widget)) then
                local tooltip, hotspot_offset = self:_get_hovered_loadout_tooltip(widget)
                if tooltip then
                    show_tooltip = true
                    self:setup_tooltip(tooltip, widget, hotspot_offset)
                end
            end
        end
    end

    self._widgets_by_name.tooltip.visible = show_tooltip
    return UptimeView.super.update(self, dt, t, input_service, ...)
end

function UptimeView:draw(dt, t, input_service, layer)
    -- Managers.package:load is asynchronous. An ID being returned does not
    -- mean its material is available to the renderer yet.
    if not self._uptime_resources_ready then
        local resource_ids = self._uptime_resource_ids
        for i = 1, #resource_ids do
            if not Managers.package:has_loaded_id(resource_ids[i]) then
                return
            end
        end
        self._uptime_resources_ready = true
    end

    local mode = self._history_view_mode
    if mode ~= VIEW_SCOREBOARD then
        self:_draw_row_grid(dt, t, input_service)
    end
    if mode == VIEW_COMBINED then
        self:_draw_scoreboard_grid(dt, t, input_service)
    end
    return UptimeView.super.draw(self, dt, t, input_service, layer)
end

function UptimeView:_draw_row_grid(dt, t, input_service)
    local row_grid = self._row_content_grid
    local row_widgets = self._row_content_widgets

    if not (row_grid and row_widgets and self._ui_renderer and self._ui_scenegraph) then
        return
    end

    local ui_renderer = self._ui_renderer
    local render_settings = self._render_settings

    UIRenderer.begin_pass(ui_renderer, self._ui_scenegraph, input_service, dt, render_settings)

    for i = 1, #row_widgets do
        local widget = row_widgets[i]

        if widget and row_grid:is_widget_visible(widget, renderer.row_height) then
            UIWidget.draw(widget, ui_renderer)

            local extra_widgets = self._row_extra_widgets_by_row and self._row_extra_widgets_by_row[widget]
            if extra_widgets then
                for j = 1, #extra_widgets do
                    local extra_widget = extra_widgets[j]
                    if extra_widget then
                        UIWidget.draw(extra_widget, ui_renderer)
                    end
                end
            end
        end
    end

    UIRenderer.end_pass(ui_renderer)
end

function UptimeView:_draw_scoreboard_grid(dt, t, input_service)
    local sb_grid = self._scoreboard_grid
    local sb_widgets = self._scoreboard_widgets

    if not (sb_grid and sb_widgets and self._ui_renderer and self._ui_scenegraph) then
        return
    end

    UIRenderer.begin_pass(self._ui_renderer, self._ui_scenegraph, input_service, dt, self._render_settings)

    for i = 1, #sb_widgets do
        local widget = sb_widgets[i]

        if widget and sb_grid:is_widget_visible(widget) then
            UIWidget.draw(widget, self._ui_renderer)
        end
    end

    UIRenderer.end_pass(self._ui_renderer)
end

function UptimeView:setup_tooltip(tooltip_data, hovered_widget, hotspot_offset)
    if not tooltip_data or not hovered_widget then
        return false
    end

    local widget = self._widgets_by_name.tooltip

    if not widget then
        return false
    end

    local content = widget.content
    content.title = tooltip_data.title
    content.description = tooltip_data.description
    tooltip_definition.resize_tooltip(self, widget, self._ui_renderer)

    local hovered_scene_x, hovered_scene_y = self:_scenegraph_position_relative_to_container(hovered_widget
        .scenegraph_id)
    local tooltip_scene_x, tooltip_scene_y = self:_scenegraph_position_relative_to_container(widget.scenegraph_id)

    local hovered_offset = hovered_widget.offset or { 0, 0, 0 }
    local hotspot_x = hotspot_offset and hotspot_offset[1] or 0
    local hotspot_y = hotspot_offset and hotspot_offset[2] or 0
    local is_hotspot_tooltip = hotspot_offset ~= nil

    local tooltip_width = 400
    local tooltip_size = widget.content and widget.content.size

    if tooltip_size and tooltip_size[1] then
        tooltip_width = tooltip_size[1]
    else
        local scene_width = self:_scenegraph_size(widget.scenegraph_id)
        if scene_width then
            tooltip_width = scene_width
        end
    end

    local tooltip_offset = widget.offset
    local anchor_x = hovered_scene_x + hovered_offset[1] + hotspot_x - tooltip_scene_x
    local anchor_y = hovered_scene_y + hovered_offset[2] + hotspot_y - tooltip_scene_y

    if is_hotspot_tooltip then
        tooltip_offset[1] = anchor_x - tooltip_width - 8
        tooltip_offset[2] = anchor_y
    else
        tooltip_offset[1] = anchor_x + 36
        tooltip_offset[2] = anchor_y
    end

    return true
end

return UptimeView

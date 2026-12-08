-- File: uptime/scripts/mods/uptime/view/uptime_view_definitions.lua
local mod = get_mod("uptime"); if not mod then return end

local UIWorkspaceSettings = mod:original_require("scripts/settings/ui/ui_workspace_settings")
local UIWidget = mod:original_require("scripts/managers/ui/ui_widget")
local ScrollbarPassTemplates = mod:original_require("scripts/ui/pass_templates/scrollbar_pass_templates")
local UISoundEvents = mod:original_require("scripts/settings/ui/ui_sound_events")
local background_definition = mod:io_dofile("uptime/scripts/mods/uptime/view/background_definition")
local tooltip_definition = mod:io_dofile("uptime/scripts/mods/uptime/view/tooltip_definition")
local UptimeHistoryViewSettings = mod:io_dofile("uptime/scripts/mods/uptime/history/uptime_history_view_settings")

local base_z = 100
local size = { 1000, 900 }
local max_panel_height = 1040
local row_grid_scene_graph_id = "uptime_rows_grid"
local row_scene_graph_id = "uptime_rows"
local mission_section_scene_graph_id = "mission_section"
local mission_section_y = 100
local mission_section_height = 95
local detail_content_y = mission_section_y + mission_section_height

local history_panel_x = 45
local history_panel_width = UptimeHistoryViewSettings.grid_size[1]
local history_scrollbar_width = UptimeHistoryViewSettings.scrollbar_width
local history_scrollbar_right_offset = 50
local uptime_panel_x = history_panel_x + history_panel_width + history_scrollbar_right_offset + history_scrollbar_width

local scenegraph_definition = {
    screen = UIWorkspaceSettings.screen,
    container = {
        parent = "screen",
        vertical_alignment = "center",
        horizontal_alignment = "left",
        size = { 600, 400 },
        position = { uptime_panel_x, -20, base_z }
    },
    [mission_section_scene_graph_id] = {
        parent = "container",
        vertical_alignment = "top",
        horizontal_alignment = "left",
        size = { nil, mission_section_height },
        position = { 25, mission_section_y, base_z + 1 }
    },
    [row_grid_scene_graph_id] = {
        parent = "container",
        vertical_alignment = "top",
        horizontal_alignment = "left",
        size = { 600, 400 },
        position = { 25, detail_content_y, base_z + 1 }
    },
    [row_scene_graph_id] = {
        parent = row_grid_scene_graph_id,
        vertical_alignment = "top",
        horizontal_alignment = "left",
        size = { 0, 0 },
        position = { 0, 0, 0 }
    },
    scoreboard_grid_base = {
        parent = "container",
        vertical_alignment = "top",
        horizontal_alignment = "left",
        size = { 250, 400 },
        position = { 0, detail_content_y, base_z + 1 }
    },
    scoreboard_grid_content = {
        parent = "scoreboard_grid_base",
        vertical_alignment = "top",
        horizontal_alignment = "left",
        size = { 250, 400 },
        position = { 0, 0, 0 }
    },
    scoreboard_scrollbar = {
        parent = "scoreboard_grid_base",
        vertical_alignment = "center",
        horizontal_alignment = "right",
        size = { 10, 400 },
        position = { 25, 0, base_z + 2 }
    },
    scrollbar = {
        parent = row_grid_scene_graph_id,
        vertical_alignment = "center",
        horizontal_alignment = "right",
        size = { 10, 400 },
        position = { 25, 0, base_z + 2 }
    },
    history_scoreboard_cards = {
        parent = "container",
        vertical_alignment = "top",
        horizontal_alignment = "left",
        size = { 0, 0 },
        position = { 25, detail_content_y, base_z + 1 },
    },
    history_view_cycle = {
        parent = "container",
        vertical_alignment = "top",
        horizontal_alignment = "right",
        size = { 64, 36 },
        position = { -25, 54, base_z + 20 },
    },
    tooltip = tooltip_definition.scene
}

local cycle_button = UIWidget.create_definition({
    {
        pass_type = "hotspot",
        content_id = "hotspot",
        style_id = "hotspot",
        style = { on_hover_sound = UISoundEvents.default_mouse_hover, on_pressed_sound = UISoundEvents.default_click },
    },
    {
        pass_type = "rect",
        style = { color = Color.black(220, true), offset = { 0, 0, 1 } },
    },
    {
        pass_type = "rect",
        style = { color = Color.terminal_frame(220, true), size = { 64, 2 }, offset = { 0, 34, 2 } },
        change_function = function(content, style)
            style.color[1] = content.hotspot.is_hover and 255 or 160
        end,
    },
    {
        pass_type = "text",
        value = "",
        style = {
            font_type = "proxima_nova_bold",
            font_size = 26,
            text_color = Color.ui_terminal(255, true),
            text_horizontal_alignment = "center",
            text_vertical_alignment = "center",
            size = { 40, 36 },
            offset = { 0, 0, 3 },
        },
    },
    {
        pass_type = "text",
        value_id = "mode_index",
        value = "1/3",
        style = {
            font_type = "machine_medium",
            font_size = 14,
            text_color = Color.ui_grey_light(255, true),
            text_horizontal_alignment = "center",
            text_vertical_alignment = "center",
            size = { 24, 36 },
            offset = { 38, 0, 3 },
        },
    },
}, "history_view_cycle")

local widget_definitions = {
    history_view_cycle = cycle_button,
    background = background_definition(size[1], size[2], base_z),
    scrollbar = UIWidget.create_definition(ScrollbarPassTemplates.default_scrollbar, "scrollbar"),
    scoreboard_scrollbar = UIWidget.create_definition(ScrollbarPassTemplates.default_scrollbar, "scoreboard_scrollbar"),
    tooltip = tooltip_definition.widget_definition
}

local legend_inputs = {
    {
        input_action = "hotkey_menu_special_1",
        on_pressed_callback = "cb_on_save_pressed",
        display_name = "loc_uptime_save",
        alignment = "left_alignment"
    },
}

local UptimeViewDefinitions = {
    legend_inputs = legend_inputs,
    widget_definitions = widget_definitions,
    scenegraph_definition = scenegraph_definition,
    max_panel_height = max_panel_height,
    row_grid_scene_graph_id = row_grid_scene_graph_id,
    row_scene_graph_id = row_scene_graph_id,
    mission_section_scene_graph_id = mission_section_scene_graph_id,
}

return settings("UptimeViewDefinitions", UptimeViewDefinitions)

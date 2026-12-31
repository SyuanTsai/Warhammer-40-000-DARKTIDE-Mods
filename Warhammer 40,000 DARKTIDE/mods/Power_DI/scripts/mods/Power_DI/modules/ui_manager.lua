local mod = get_mod("Power_DI")
local time_since_launch = Application.time_since_launch
local start_counter, counter_ms = Application.query_performance_counter, Application.time_since_query

local view_templates = mod:io_dofile([[Power_DI\scripts\mods\Power_DI\templates\view_templates]])
local renderer_templates = mod:io_dofile([[Power_DI\scripts\mods\Power_DI\templates\renderer_templates]])

local UIScenegraph = require("scripts/managers/ui/ui_scenegraph")
local UIRenderer = require("scripts/managers/ui/ui_renderer")
local UIWidget = require("scripts/managers/ui/ui_widget")
local UIWidgetGrid = require("scripts/ui/widget_logic/ui_widget_grid")
local WorldRenderUtils = require("scripts/utilities/world_render")
local ScriptWorld = require("scripts/foundation/utilities/script_world")
local PlayerInfo = require("scripts/managers/data_service/services/social/player_info")

local DangerSettings = require("scripts/settings/difficulty/danger_settings")
local danger_levels = DangerSettings.danger_levels

local BrokerArchetype = require("scripts/settings/archetype/archetypes/broker_archetype")

local input_manager = Managers.input

local state = {
    input_service = input_manager and input_manager:get_input_service("View"),
    renderers = {},
    scenegraphs_data = {},
    date_format = mod:get("date_format"),
    deletion_pending = false,
}

local UIManager = Managers.ui
local packages_loaded, main_view_instance
local widget_tools
local sessions, reports, pivot, editor
local force_report_generation = false
local view_stamp, load_stamp, report_stamp = 0, 0, 0
local displayed_generation, displayed_locale
local ui_manager = {}

local renderer_order = {"offscreen_renderer_1", "offscreen_renderer_2", "offscreen_renderer_3", "default_renderer"}

local layout = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/layout")
local theme = layout.theme
local font_size = theme.font_size
local font_type = theme.font_type
local font_color = theme.font_color
local circumstance_color = theme.circumstance_color
local terminal_green_color = theme.terminal_green_color
local gold_color = theme.gold_color
local disabled_color = theme.disabled_color
local delete_color = theme.delete_color
local delete_color_background = theme.delete_color_background
local gold_highlight_color = theme.gold_highlight_color
local padding = theme.padding

local view_name = "pdi_main_view"

local packages_array = {
    "packages/ui/views/mission_board_view/mission_board_view",
    "packages/ui/views/crafting_view/crafting_view",
    "packages/ui/views/store_view/store_view",
    "packages/ui/hud/mission_objective_popup/mission_objective_popup",
    "packages/ui/hud/interaction/interaction",
    "packages/ui/views/main_menu_view/main_menu_view",
    "packages/ui/views/store_item_detail_view/store_item_detail_view",
    "packages/ui/hud/mission_objective_feed/mission_objective_feed",
}

--Function that sets/updates the render settings
local function set_render_settings()
    state.render_settings = {
        world_target_position = false,
        color_intensity_multiplier = 1,
        start_layer = 900,
        scale = RESOLUTION_LOOKUP.scale,
        inverse_scale = RESOLUTION_LOOKUP.inverse_scale,
        material_flags = 0,
        alpha_multiplier = 1
    }
end
--Function to register the main view
local function register_views()
    for _, view_template in pairs(view_templates) do
        local path = view_template.view_settings.path
        mod:add_require_path(path)
        mod:register_view(view_template)
    end
end
--Function to load all necessary packages
local function load_packages()
    packages_loaded = false
    for _, package_name in ipairs(packages_array) do
        Managers.package:load(package_name, "PDI")
    end
end
--Function to check if all packages have been loaded
local function update_packages_loaded()
    if packages_loaded then
        return packages_loaded
    end
    for _, package in ipairs(packages_array) do
        if not Managers.package:has_loaded(package) then
            return packages_loaded
        end
    end
    packages_loaded = true
    return packages_loaded
end
--Function to create the different renderers needed for rendering widgets
local function create_renderers()
    for _, renderer_name in pairs(renderer_order) do
        local renderer_template = renderer_templates[renderer_name]
        local ui_manager = Managers.ui
        local class_name = "PDI"
        local view_name = "pdi_main_view"
        local timer_name = "ui"
        local renderer_template_name = renderer_template.name
        local renderer_name = class_name..".."..renderer_template_name
        local world_name = renderer_name.."_world"
        local world_layer = renderer_template.world_layer
        local viewport_name = renderer_name.."_viewport"
        local viewport_type = renderer_template.viewport_type
        local viewport_layer = renderer_template.viewport_layer
        local shading_environment = renderer_template.shading_environment
        local shading_callback = renderer_template.shading_callback

        local world = ui_manager:create_world(world_name, world_layer, timer_name, view_name)
        local viewport = ui_manager:create_viewport(world, viewport_name, viewport_type, viewport_layer, shading_environment, shading_callback)
        local renderer = ui_manager:create_renderer(renderer_name, world)

        local temp_table = {}

        temp_table.world = world
        temp_table.world_name = world_name

        temp_table.viewport = viewport
        temp_table.viewport_name = viewport_name

        temp_table.renderer = renderer
        temp_table.renderer_name = renderer_name

        temp_table.scenegraphs = {}

        state.renderers[renderer_template_name] = temp_table
    end
end
--Function to create the renderer for the background blur effect
local function create_background_renderer()
    -- if UIManager:view_instance("main_menu_view") then
    --     return
    -- end
    local renderer_template = renderer_templates["background_renderer"]
    local ui_manager = Managers.ui
    local class_name = "PDI"
    local view_name = "pdi_main_view"
    local timer_name = "ui"
    local renderer_template_name = renderer_template.name
    local renderer_name = class_name..".."..renderer_template_name
    local world_name = renderer_name.."_world"
    local world_layer = renderer_template.world_layer
    local viewport_name = renderer_name.."_viewport"
    local viewport_type = renderer_template.viewport_type
    local viewport_layer = renderer_template.viewport_layer
    local shading_environment = renderer_template.shading_environment
    local shading_callback = renderer_template.shading_callback

    local world = ui_manager:create_world(world_name, world_layer, timer_name, view_name)
    local viewport = ui_manager:create_viewport(world, viewport_name, viewport_type, viewport_layer, shading_environment, shading_callback)
    local renderer = ui_manager:create_renderer(renderer_name, world)

    local temp_table = {}

    temp_table.world = world
    temp_table.world_name = world_name

    temp_table.viewport = viewport
    temp_table.viewport_name = viewport_name

    temp_table.renderer = renderer
    temp_table.renderer_name = renderer_name

    temp_table.scenegraphs = {}

    state.renderers[renderer_template_name] = temp_table

    WorldRenderUtils.enable_world_fullscreen_blur(world_name, viewport_name, 0.75)
end
--Function to destroy all renderers used for drawing widgets
local function destroy_renderers()
    for _, renderer_name in pairs(renderer_order) do
        local renderer_settings = state.renderers[renderer_name]
        local renderer_name = renderer_settings.renderer_name
        Managers.ui:destroy_renderer(renderer_name)

		local world = renderer_settings.world
		local viewport_name = renderer_settings.viewport_name

		ScriptWorld.destroy_viewport(world, viewport_name)
		Managers.ui:destroy_world(world)

        renderer_settings.renderer = nil
        renderer_settings.renderer_name = nil

        renderer_settings.viewport = nil
        renderer_settings.viewport_name = nil

        renderer_settings.world = nil
        renderer_settings.world_name = nil
    end
end
--Function to destroy the renderer used for the background blur effect
local function destroy_background_renderer()
 
    local renderer_settings = state.renderers.background_renderer

    if not renderer_settings then
        return
    end

    WorldRenderUtils.disable_world_fullscreen_blur(renderer_settings.world_name, renderer_settings.viewport_name)

    local renderer_name = renderer_settings.renderer_name
    Managers.ui:destroy_renderer(renderer_name)

    local world = renderer_settings.world
    local viewport_name = renderer_settings.viewport_name

    ScriptWorld.destroy_viewport(world, viewport_name)
    Managers.ui:destroy_world(world)

    renderer_settings.renderer = nil
    renderer_settings.renderer_name = nil

    renderer_settings.viewport = nil
    renderer_settings.viewport_name = nil

    renderer_settings.world = nil
    renderer_settings.world_name = nil
end
--Function to check if the user pressed back/esc
local function check_back_pressed()
    if not main_view_instance or Managers.ui:active_top_view() ~= view_name then
        return
    end

    if state.input_service:get("back_released") then
        if state.active_scenegraph == "sessions" and sessions.back() then return end
        ui_manager.toggle_view()
    end
end
--Function to destroy all widgets
local function destroy_all_widgets()
    for renderer_name, renderer_settings in pairs(state.renderers) do
        renderer_settings.scenegraphs = {}
    end
end
--Function to generate the scenegraphs for all the different UI components
local function generate_scenegraph (scenegraph_name, widgets, widgets_by_name)
    local definition = layout.definition(scenegraph_name, state.sizes)
    local scenegraph = UIScenegraph.init_scenegraph(definition, state.render_settings.scale)

    state.renderers.default_renderer.scenegraphs[scenegraph] = widgets

    state.scenegraphs_data[scenegraph_name] = {
        scenegraph = scenegraph,
        widgets = widgets,
        widgets_by_name = widgets_by_name,
        grids = {}
    }
    return scenegraph
end

--Function to destroy a scenegraph
local function destroy_scenegraph(scenegraph_name)
    local scenegraph_settings = state.scenegraphs_data[scenegraph_name]
    if not scenegraph_settings then
        return
    end
    if scenegraph_name == "sessions" then
        sessions.cancel_discard()
    end
    local scenegraph = scenegraph_settings.scenegraph
    for _, renderer_name in ipairs(renderer_order) do
        local renderer_settings = state.renderers[renderer_name]
        renderer_settings.scenegraphs[scenegraph] = nil
    end
    state.scenegraphs_data[scenegraph_name] = nil
end

local function clear_pivot()
    state.loaded_report, displayed_generation, displayed_locale = nil, nil, nil
    destroy_scenegraph("pivot_table")
end

local function current_report_source(session, generation, fingerprint)
    return state.PDI.dataset_manager.publication_state(session) == generation
        and state.PDI.report_manager.locale_fingerprint() == fingerprint
end
--Function to facilitate transitions between UI components
local function destroy_scenegraphs_for_transition_to(scenegraph_name)
    if state.active_scenegraph == "sessions" and scenegraph_name ~= "sessions" then
        sessions.reset()
        state.session_action = nil
    end
    if state.active_scenegraph == "reports" and scenegraph_name ~= "reports" then
        report_stamp = report_stamp + 1
        state.loading = false
        if scenegraph_name == "edit_report_settings" then
            load_stamp = load_stamp + 1
        end
    end
    local scenegraph_array_lookup = {}
    scenegraph_array_lookup.reports = {"sessions", "edit_report_settings", "edit_pivot_table"}
    scenegraph_array_lookup.sessions = {"reports", "report_rows_order", "pivot_table"}
    scenegraph_array_lookup.edit_report_settings = {"reports", "report_rows_order", "pivot_table"}

    local scenegraph_array = scenegraph_array_lookup[scenegraph_name]

    for _, scenegraph_name in ipairs(scenegraph_array) do
        if scenegraph_name == "pivot_table" then clear_pivot() else destroy_scenegraph(scenegraph_name) end
    end

    state.focussed_hotspot = nil
    state.error_message = nil
    state.load_report = false
    state.load_session = false
    state.active_scenegraph = scenegraph_name
end
--Function to create a grid
local function generate_grid(grid_name, scenegraph_name, widgets, widgets_by_name, grid_scenegraph_id, grid_direction, grid_padding_size, optional_scrollbar_name, pivot_scenegraph_id, optional_scroll_area_scenegraph_id)
    
    local scenegraph_data = state.scenegraphs_data[scenegraph_name]
    local scenegraph = scenegraph_data.scenegraph
    local grid = UIWidgetGrid:new(widgets, widgets, scenegraph, grid_scenegraph_id, grid_direction, grid_padding_size)
    local scrollbar = scenegraph_data.widgets_by_name[optional_scrollbar_name]
    if optional_scrollbar_name then
        optional_scroll_area_scenegraph_id = optional_scroll_area_scenegraph_id or grid_scenegraph_id
        local scrollbar = scenegraph_data.widgets_by_name[optional_scrollbar_name]
        grid:assign_scrollbar(scrollbar, pivot_scenegraph_id, optional_scroll_area_scenegraph_id)
    end
    
    local scenegraph_grids = scenegraph_data.grids
    local temp_table = {}

    temp_table.grid = grid
    temp_table.widgets_by_name = widgets_by_name
    temp_table.widgets = widgets

    scenegraph_grids[grid_name] = temp_table

    return grid
end
--Function to check if widgets are visible when scrolling horizontally
local function is_widget_visible_horizontal (self, widget, extra_margin)
	if self._horizontal_scrollbar_active then
		local scroll_progress = self._horizontal_scrollbar_widget.content.value or 0

        local total_grid_length = self._total_grid_length
        local area_size_x = self._area_size[1]
		local scroll_length = math.max(total_grid_length - area_size_x, 0)
		local scrolled_length = scroll_length * scroll_progress
		local draw_start_length = scrolled_length
		local draw_end_length = draw_start_length + area_size_x
		local content = widget.content
		local offset = widget.offset
		local size = content.size
		local size_length = size[1]
		local start_position_start = math.abs(offset[1])
		local start_position_end = start_position_start + size_length

		if draw_end_length < start_position_start then
			return false
		elseif start_position_end < draw_start_length then
			return false
		end
	end

	return true
end

--Function to update all grids
local function update_grids(dt, t)
    for scenegraph_name, scenegraph_data in pairs(state.scenegraphs_data) do
        local scenegraph_grids = scenegraph_data.grids
        for grid_name, grid_settings in pairs(scenegraph_grids) do
            local grid = grid_settings.grid
            local widgets = grid_settings.widgets
            grid:update(dt, t, state.input_service)
            grid.scrollbar_active = true
            for _, widget in ipairs(widgets) do
                local is_visible_vertical = grid:is_widget_visible(widget)
                local is_visible_horizontal = is_widget_visible_horizontal(grid, widget)

                local is_visible = is_visible_vertical and is_visible_horizontal

                if grid_name == "values" then
                    widget.content.hotspot.visible = is_visible
                else
                    widget.visible = is_visible
                end
            end
        end
    end
end
--Function to create a temporary report template
local function select_session(id)
    if id ~= state.selected_session_id then
        load_stamp = load_stamp + 1
        report_stamp = report_stamp + 1
        state.selected_session_id = id
        state.load_session = true
    end
end

local function invalidate_report()
    report_stamp = report_stamp + 1
end

local function reset_editor()
    editor.reset()
end

local function generate_temp_report_template()
    local saved_template = state.user_reports[state.selected_report_id]
    local effective = state.PDI.report_manager.effective_template(state.loaded_session, saved_template)
    local temp_report_template = state.PDI.utilities.safe_clone(effective)
    local rows = reports.ordered_row_names()
    if rows then
        temp_report_template.rows = rows
    end
    return temp_report_template
end

local function format_report_phase(phase)
    return string.format("cache=%s wall=%.2f queue=%.2f work=%.2f peak_slice=%.2f slices=%d",
        phase.cache_hit and "hit" or "miss", phase.wall_ms or 0, phase.queue_ms or 0,
        phase.work_ms or 0, phase.peak_ms or 0, phase.slices or 0)
end

local function replace_deleted_selection(id, load_replacement)
    local data = state.PDI.data.save_data
    local previous = state.history_index
    local replacement
    for i, previous_id in ipairs(previous) do
        if previous_id == id then
            for distance = 1, #previous do
                local newer, older = previous[i + distance], previous[i - distance]
                if newer and data.sessions[newer] then replacement = newer; break end
                if older and data.sessions[older] then replacement = older; break end
            end
            break
        end
    end
    replacement = replacement or data.sessions_index[#data.sessions_index]
    load_stamp = load_stamp + 1
    report_stamp = report_stamp + 1
    state.selected_session_id = replacement
    state.loaded_session = nil
    state.loading, state.load_report = false, false
    state.load_session = load_replacement and replacement ~= nil
    clear_pivot()
end

local function reconcile_session_history()
    if not main_view_instance or state.deletion_pending then return end
    local data = state.PDI.data.save_data
    if state.history_headers == data.sessions then return end
    local id = state.selected_session_id
    if id and state.history_headers[id] and not data.sessions[id] then
        replace_deleted_selection(id, state.active_scenegraph == "reports")
        if state.active_scenegraph == "reports" and not state.selected_session_id then ui_manager.setup_reports() end
    end
    state.history_headers, state.history_index = data.sessions, data.sessions_index
end

local function submit_session_action(plan)
    if not state.deletion_pending then state.session_action = plan end
end

--Function that handles loading and transitioning
local function handle_changes()
    if state.load_session then
        state.load_session = false
        local id = state.selected_session_id
        if not id then
            return
        end
        if state.loaded_session and state.loaded_session.info.session_id == id then
            ui_manager.setup_reports()
            return
        end

        load_stamp = load_stamp + 1
        report_stamp = report_stamp + 1
        local view, request = view_stamp, load_stamp
        state.loaded_session, state.error_message = nil, nil
        clear_pivot()
        state.loading = true
        local function current()
            return view == view_stamp and request == load_stamp and id == state.selected_session_id
        end
        state.PDI.session_manager.load_session(id, current):next(function(session)
            if not current() then
                return
            end
            if not session then state.loading = false; return end
            state.loaded_session = session
            state.loading = false
            if state.active_scenegraph == "sessions" or state.active_scenegraph == "reports" then
                ui_manager.setup_reports()
            end
        end, function(err)
            if not current() then
                return
            end
            state.PDI.debug("handle_changes_load_session", err)
            state.loading = false
            if state.active_scenegraph == "sessions" then
                ui_manager.setup_reports()
            end
            state.error_message = err
        end)
    elseif state.session_action then
        local plan = state.session_action
        state.session_action = nil
        local view = view_stamp
        state.deletion_pending = true
        state.error_message = nil
        state.PDI.session_manager.apply_session_action(plan):next(function(result)
            state.deletion_pending = false
            if result.cleanup_failures > 0 then
                mod:notify(mod:localize("mloc_session_cleanup_failed", result.cleanup_failures))
            end
            if view == view_stamp then reconcile_session_history() end
        end, function(err)
            state.deletion_pending = false
            mod:error("Power DI could not change session history: %s", tostring(err))
            if view == view_stamp then
                state.error_message = err
                mod:notify(mod:localize("mloc_history_action_failed"))
            end
        end)
    elseif state.delete_session then
        local id, position = state.delete_session.id, state.delete_session.position
        state.delete_session = nil
        local view = view_stamp
        state.deletion_pending = true
        state.PDI.session_manager.delete_session(id):next(function()
            state.deletion_pending = false
            if view ~= view_stamp then
                return
            end
            if state.selected_session_id == id then
                load_stamp = load_stamp + 1
                report_stamp = report_stamp + 1
                state.loaded_session = nil
                clear_pivot()
                local index = state.PDI.data.save_data.sessions_index
                local next_position = math.min(position, #index)
                state.selected_session_id = next_position > 0 and index[#index - next_position + 1] or nil
                state.load_session = state.selected_session_id ~= nil
            end
            if state.active_scenegraph == "sessions" then
                local pending_load = state.load_session
                ui_manager.setup_sessions()
                state.load_session = pending_load
            end
        end, function(err)
            state.deletion_pending = false
            if view == view_stamp then
                state.error_message = err
            end
        end)
    elseif state.load_report then
        if not state.loaded_session or not state.selected_report_id then
            state.load_report = false
            return
        end
        state.load_report = false
        clear_pivot()
        state.loading = true
        state.error_message = nil
        report_stamp = report_stamp + 1
        local view, request = view_stamp, report_stamp
        local session, id, report_id = state.loaded_session, state.selected_session_id, state.selected_report_id
        local indexed = state.PDI.data.save_data.sessions[id] ~= nil
        local force = force_report_generation or state.in_game
        local timing = mod:get("report_timing") and {started = time_since_launch(), dataset = {}, pivot = {}}
        local function current()
            return view == view_stamp and request == report_stamp and state.active_scenegraph == "reports"
                and state.selected_session_id == id and state.selected_report_id == report_id and state.loaded_session == session
                and (not indexed or state.PDI.data.save_data.sessions[id] ~= nil)
        end
        local function refresh()
            state.loading = false
            state.load_report = true
        end
        local generation, fingerprint, template
        state.PDI.session_manager.await_recovery(session):next(function()
            if not current() then return end
            if timing then timing.recovery_ms = (time_since_launch() - timing.started) * 1000 end
            template = generate_temp_report_template()
            generation = state.PDI.dataset_manager.publication_state(session)
            fingerprint = state.PDI.report_manager.locale_fingerprint()
            return state.PDI.report_manager.generate_report(session, template, force, timing, current)
        end):next(function(data)
            if not data or not current() then return end
            local function coherent()
                return current_report_source(session, data.source_generation, data.locale_fingerprint)
            end
            if data.stale or not coherent() then refresh(); return end
            local report, cache_hit = data[1], data[2]
            state.loaded_report = report
            local widget_counter = timing and start_counter()
            ui_manager.setup_pivot_table(session)
            local widgets_ms = widget_counter and counter_ms(widget_counter)
            displayed_generation, displayed_locale = data.source_generation, data.locale_fingerprint
            state.loading = false
            if timing then
                Log.info("Power_DI", "Report timing [%s / %s / %s] (ms): forced=%s total=%.2f recovery=%.2f widgets=%.2f dataset[%s] pivot[%s]",
                    id, report_id, template.dataset_name, tostring(not not force), (time_since_launch() - timing.started) * 1000,
                    timing.recovery_ms, widgets_ms, format_report_phase(timing.dataset), format_report_phase(timing.pivot))
            end
            local cache_key = session.report_template_hash_lookup[report_id]
            if not force and not cache_hit and cache_key and session.reports[report_id] == report then
                state.PDI.session_manager.queue_report_cache_save(session, report_id, function()
                    return coherent() and session.reports[report_id] == report
                        and session.report_template_hash_lookup[report_id] == cache_key
                end)
            end
        end):catch(function(err)
            if current() then
                if generation and not current_report_source(session, generation, fingerprint) then
                    refresh()
                else
                    state.PDI.debug("handle_changes_load_report", err)
                    state.error_message = err
                    state.loading = false
                end
            end
        end)
    elseif state.load_edit then
        editor.open(state.load_edit)
        state.load_edit = nil
    end
end

--Function to initialize the manager
ui_manager.init = function (input_table)
    state.PDI = input_table
    state.localize = state.PDI.utilities.localize
    state.sizes = layout.default_sizes()
    widget_tools = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/widgets").new(state, theme)

    local scene = {
        generate_scenegraph = generate_scenegraph,
        generate_grid = generate_grid,
        destroy_scenegraph = destroy_scenegraph,
        destroy_scenegraphs_for_transition_to = destroy_scenegraphs_for_transition_to,
    }
    local function show_reports()
        ui_manager.setup_reports()
        if not state.loaded_session and state.selected_session_id then state.load_session = true end
    end
    local function show_sessions()
        ui_manager.setup_sessions()
    end

    ui_manager.setup_main_window = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/shell").new(
        state, layout, widget_tools, scene, ui_manager.toggle_view)
    sessions = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/sessions").new(
        state, layout, widget_tools, scene, show_reports, select_session, submit_session_action)
    reports = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/reports").new(
        state, layout, widget_tools, scene, show_sessions, reset_editor, invalidate_report)
    pivot = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/pivot").new(
        state, layout, widget_tools, scene, ui_manager.view_player_profile)
    local controls = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/editor_controls").new(state, layout, widget_tools)
    local settings_build = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/editor_settings").new(
        state, layout, widget_tools, scene, controls)
    local pivot_build = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/editor_pivot").new(
        state, layout, widget_tools, scene, controls)
    editor = mod:io_dofile("Power_DI/scripts/mods/Power_DI/modules/ui/editor").new(state, scene, settings_build, pivot_build, show_reports)

    ui_manager.setup_sessions = sessions.setup
    ui_manager.setup_reports = reports.setup
    ui_manager.setup_report_rows_order = reports.setup_order

    register_views()
    load_packages()
end
--Update function
ui_manager.update = function(dt, t)
    if not update_packages_loaded() then
        return
    end
    check_back_pressed()
    reconcile_session_history()
    handle_changes()
    editor.update()
    if state.active_scenegraph == "reports" and displayed_generation
        and not current_report_source(state.loaded_session, displayed_generation, displayed_locale) then
        clear_pivot()
        state.error_message = nil
        state.load_report = true
    end
    if state.active_scenegraph == "sessions" and not state.deletion_pending and not sessions.discard_pending() then
        local scene = state.scenegraphs_data.sessions
        local limit = mod:get("session_history_limit_enabled") and mod:get("session_history_limit") or false
        if sessions.refresh_pending() or scene.headers ~= state.PDI.data.save_data.sessions
            or scene.date_format ~= state.date_format or scene.limit_setting ~= limit then
            local pending_load, err = state.load_session, state.error_message
            local scroll = scene.grids.sessions.grid:scrollbar_progress()
            ui_manager.setup_sessions()
            state.scenegraphs_data.sessions.grids.sessions.grid:set_scrollbar_progress(scroll)
            state.load_session, state.error_message = pending_load, err
        end
    end
    update_grids(dt, t)
    editor.tick(dt)
    sessions.tick(dt)
end

--Function to draw all widgets
ui_manager.draw_widgets = function(dt, t)
    if not main_view_instance or not packages_loaded then
        return
    end
    for _, renderer_name in ipairs(renderer_order) do
        local renderer_settings = state.renderers[renderer_name]
        local renderer = renderer_settings.renderer
        local scenegraphs = renderer_settings.scenegraphs
        if scenegraphs and next(scenegraphs) then
            for scenegraph, widgets in pairs(scenegraphs) do
                if widgets and next(widgets) then
                    UIRenderer.begin_pass(renderer, scenegraph, state.input_service, dt, state.render_settings)
                    for _, widget in ipairs(widgets) do
                        if widget.visible then
                            UIWidget.draw(widget, renderer)
                        end
                    end
                    UIRenderer.end_pass(renderer)
                end
            end
        end
    end
    if state.active_scenegraph == "sessions" then
        sessions.after_draw(state.scenegraphs_data.sessions)
    end
end
--Function to check if it's possible to open the view
local function restricted_views_check()
    local restricted_views = {
        "title_view",
        "loading_view",
        "inventory_view",
    }
    for _, view_name in ipairs(restricted_views) do
        if UIManager:view_active(view_name) then
            return false
        end
    end
    return true
end
--Open is idempotent; toggle is reserved for manual input.
ui_manager.open_view = function()
    if not state.PDI.bootstrap_complete or UIManager:view_instance("pdi_main_view") then
        return
    end
    if restricted_views_check() and not UIManager:chat_using_input() then
        set_render_settings()
        Managers.ui:open_view("pdi_main_view", nil,nil,nil,nil, state.PDI)
    end
end
ui_manager.toggle_view = function()
    if UIManager:view_instance("pdi_main_view") then
        Managers.ui:close_view("pdi_main_view")
    else
        ui_manager.open_view()
    end
end
--Function to toggle force report generation, avoiding cache
ui_manager.toggle_force_report_generation = function()
    local new_state = not force_report_generation
    force_report_generation = new_state
    return new_state
end
--Function to handle starting the UI
ui_manager.open_ui = function(instance)
    view_stamp = view_stamp + 1
    create_renderers()
    create_background_renderer()
    state.in_game = state.PDI.utilities.in_game()
    main_view_instance = instance

    state.user_reports = state.PDI.report_manager.get_user_reports()

    local session = state.PDI.data.session_data
    state.loaded_session = session
    state.selected_session_id = session and session.info.session_id or "local"
    local data = state.PDI.data.save_data
    state.history_headers, state.history_index = data.sessions, data.sessions_index

    ui_manager.setup_main_window()
    ui_manager.setup_reports()
    if state.selected_session_id == "local" and not state.in_game then
        local sessions_index = state.PDI.data.save_data.sessions_index
        local most_recent_session_id = sessions_index[#sessions_index]
        if most_recent_session_id then
            state.selected_session_id = most_recent_session_id
            state.load_session = true
        end
    end
end
ui_manager.report_requests_pending = function()
    return state.loading or state.load_session or state.load_report
end

--Function to handle closing the UI
ui_manager.close_ui = function()
    view_stamp = view_stamp + 1
    load_stamp = load_stamp + 1
    report_stamp = report_stamp + 1
    state.load_session, state.load_report, state.delete_session, state.load_edit = false, false, nil, nil
    clear_pivot()
    state.loaded_session, state.error_message = nil, nil
    state.loading, state.focussed_hotspot = false, nil
    editor.close()
    sessions.reset()
    state.session_action = nil
    state.history_headers, state.history_index = nil, nil
    state.active_scenegraph = nil
    main_view_instance = nil
    state.scenegraphs_data = {}
    destroy_all_widgets()
    destroy_renderers()
    destroy_background_renderer()
end
--Function to view a player's profile
ui_manager.view_player_profile = function(player_profile)

    if player_profile and player_profile.archetype and player_profile.archetype.name == "broker" then
        player_profile.archetype.conditional_base_talent_funcs = BrokerArchetype.conditional_base_talent_funcs
    end
    
    for _, value in pairs(player_profile.loadout) do
        state.PDI.utilities.set_master_item_meta_table(value)
    end

    local local_player = Managers.player:local_player(1)
    local local_player_peer_id = local_player:peer_id()
    local local_player_account_id = local_player:account_id()
    local player_info = PlayerInfo:new()
    player_info:set_account(local_player_account_id)

    player_info.local_player_id = function()
        return 1
    end
    player_info.peer_id = function()
        return local_player_peer_id
    end
    player_info.profile = function()
        return player_profile
    end
    player_info.name = function()
        return player_profile.name
    end

    Managers.ui:open_view("inventory_background_view",nil, nil, nil, nil, {
        is_readonly = true,
        player = player_info
    })
end
--Function to set the date format uses by the UI
ui_manager.set_date_format = function(value)
    state.date_format = value
end
ui_manager.setup_pivot_table = function(session)
    return pivot.build(state.loaded_report, session)
end

return ui_manager
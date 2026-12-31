local UIScenegraph = require("scripts/managers/ui/ui_scenegraph")
local UISoundEvents = require("scripts/settings/ui/ui_sound_events")
local mod = get_mod("Power_DI")

local function new(state, layout, widget_tools, scene, view_player_profile)
    local theme = layout.theme
    local font_size = theme.font_size
    local font_type = theme.font_type
    local font_color = theme.font_color
    local terminal_green_color = theme.terminal_green_color
    local gold_color = theme.gold_color
    local padding = theme.padding

    --Function to get the custom horizontal scrollbar template
    local function get_custom_horizontal_scrollbar_template()

        local function horizontal_scrollbar_logic_function(pass, ui_renderer, ui_style, content, position, size)

            local grid = content.grid
            local scrollbar_scenegraph_id = content.scrollbar_scenegraph_id
            local pivot_scenegraph_id_array = content.pivot_scenegraph_id
            if not grid or not scrollbar_scenegraph_id or not pivot_scenegraph_id_array then
                return
            end

            local initialized = content.initialized
            local force_update = content.force_update

            if not initialized or force_update then
                local scenegraph = grid._scenegraph
                local scrollbar = scenegraph[scrollbar_scenegraph_id]
                local scrollbar_size = scrollbar.size
                local style = ui_style.parent

                local texture_pivot = {0.5*scrollbar_size[2],0.5*scrollbar_size[2]}

                local track_background_style = style.track_background
                track_background_style.size = {scrollbar_size[2],scrollbar_size[1]}
                track_background_style.pivot = texture_pivot
                local track_frame_style = style.track_frame
                track_frame_style.size = {scrollbar_size[2],scrollbar_size[1]}
                track_frame_style.pivot = texture_pivot
                local area_scenegraph_id  = grid._area_scenegraph_id
                local area_scenegraph = scenegraph[area_scenegraph_id]
                local visible_x = area_scenegraph.size[1]
                local total_x = grid._total_grid_length
                local thumb_ratio = visible_x/total_x

                if thumb_ratio >= 1 then
                    content.visible = false
                end

                local thumb_size = {scrollbar_size[2], scrollbar_size[1] * thumb_ratio}
                content.max_thumb_offset = (scrollbar_size[1] - thumb_size[2])
                local thumb_style = style.thumb
                thumb_style.size = thumb_size
                thumb_style.pivot = texture_pivot
                local hotspot_style = style.hotspot
                hotspot_style.size = {thumb_size[2],thumb_size[1]}

                content.max_scroll_amount = total_x - visible_x

                local pivot_position_array = {}
                for _, pivot_scenegraph_id in ipairs(pivot_scenegraph_id_array) do
                    local pivot_scenegraph = scenegraph[pivot_scenegraph_id]
                    pivot_position_array[#pivot_position_array+1] = pivot_scenegraph.position
                end

                content.pivot_position_array = pivot_position_array

                content.initialized = true
            end

            local hotspot = content.hotspot
            local on_pressed = hotspot.on_pressed
            local left_hold = state.input_service:get("left_hold")
            local current_cursor_position_x = state.input_service:get("cursor")[1]
            local current_thumb_offset_x = ui_style.parent.thumb.offset[1]

            if on_pressed then
                content.start_cursor_position_x= current_cursor_position_x
                content.start_thumb_offset_x = current_thumb_offset_x
            end

            local drag_active = on_pressed or content.drag_active and left_hold
            content.drag_active = drag_active

            if drag_active then
            local start_cursor_position_x = content.start_cursor_position_x
            local start_thumb_offset_x = content.start_thumb_offset_x
            local inverse_scale = state.render_settings.inverse_scale
            local cursor_offset_x = (current_cursor_position_x - start_cursor_position_x) * inverse_scale

            local max_thumb_offset = content.max_thumb_offset

            local new_thumb_offset = math.clamp(start_thumb_offset_x+cursor_offset_x, 0, max_thumb_offset)

            local style = ui_style.parent
            local thumb_style = style.thumb
            thumb_style.offset[1] = new_thumb_offset
            local hotspot_style = style.hotspot
            hotspot_style.offset[1] = new_thumb_offset

            local scroll_percent = math.auto_lerp(0, max_thumb_offset, 0, 1, new_thumb_offset)
            content.value = scroll_percent

            local max_scroll_amount = content.max_scroll_amount

            local new_pivot_position_x = max_scroll_amount * scroll_percent

            local pivot_position_array = content.pivot_position_array

            for _, pivot_position in ipairs(pivot_position_array) do
                pivot_position[1] = -1 * new_pivot_position_x
            end

            local scenegraph = grid._scenegraph
            local render_scale = state.render_settings.scale

            UIScenegraph.update_scenegraph(scenegraph, render_scale)

            else
                content.cursor_x_start = nil
                content.thumb_x_start = nil
            end
        end

        local scrollbar_template = {
            {   style_id = "track_background",
                pass_type = "rotated_texture",
                value = "content/ui/materials/scrollbars/scrollbar_thumb_default",
                style = {
                    vertical_alignment = "top",
                    horizontal_alignment = "left",
                    angle = math.rad(90),
                    color = Color.black(255, true),
                    size = {0,0},
                    offset = {0,0,0}
                },
            },
            {   style_id = "track_frame",
                pass_type = "rotated_texture",
                value = "content/ui/materials/scrollbars/scrollbar_frame_default",
                style = {
                    vertical_alignment = "top",
                    horizontal_alignment = "left",
                    angle = math.rad(90),
                    size = {0,0},
                    offset = {0,0,3},
                    color = Color.terminal_frame(255, true)
                },
            },
            {   style_id = "thumb",
                pass_type = "rotated_texture",
                value = "content/ui/materials/scrollbars/scrollbar_thumb_default",
                style = {
                    vertical_alignment = "top",
                    horizontal_alignment = "left",
                    angle = math.rad(90),
                    size = {0,0},
                    offset = {0,0,2},
                    color = terminal_green_color,
                },
            },
            {   content_id = "hotspot",
                style_id = "hotspot",
                pass_type = "hotspot",
                content = {
                    use_is_focused = true,
                },
                style = {
                    vertical_alignment = "top",
                    horizontal_alignment = "left",
                    size = {0,0},
                    offset = {0,0,10},
                    color = {255,255,0,0}
                }
            },
            {   value_id = "horizontal_scrollbar_logic",
                pass_type = "logic",
                value = horizontal_scrollbar_logic_function
            },
        }

        return scrollbar_template
    end

    --Function that sets up the pivot table component
    local function build(report, session)
        local scenegraph_name = "pivot_table"
        scene.destroy_scenegraph("pivot_table")
        local widget_templates = {
            columns_frame = {
                passes = {
                    {   content_id = "columns_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_thin_detailed_02",
                        pass_type = "texture",
                        style_id = "columns_frame",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = terminal_green_color,
                            offset = {0,0,0}
                        },
                    },
                },
                scenegraph_id = "columns_inner"
            },
            columns_mask = {
                passes = {
                    {   style_id = "mask",
                        value_id = "material_name",
                        value = "content/ui/materials/offscreen_masks/ui_overlay_offscreen_straight_blur",
                        pass_type = "texture",
                        style = {
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            color = {255,255,255,255},
                            offset = {0,0,0},
                            size_addition = {10,20}
                        },
                    },
                },
                scenegraph_id = "columns_inner"
            },
            rows_frame = {
                passes = {
                    {   content_id = "rows_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_thin_detailed_02",
                        pass_type = "texture",
                        style_id = "rows_frame",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = terminal_green_color,
                            offset = {0,0,0}
                        },
                    },
                },
                scenegraph_id = "rows_inner"
            },
            rows_mask = {
                passes = {
                    {   style_id = "mask",
                        value_id = "material_name",
                        value = "content/ui/materials/offscreen_masks/ui_overlay_offscreen_straight_blur_viewport_2",
                        pass_type = "texture",
                        style = {
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            color = {255,255,255,255},
                            offset = {0,0,0},
                            size_addition = {10,10}
                        },
                    },
                },
                scenegraph_id = "rows_grid"
            },
            values_frame = {
                passes = {
                    {   content_id = "values_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_thin_detailed_02",
                        pass_type = "texture",
                        style_id = "values_frame",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = terminal_green_color,
                            offset = {0,0,0}
                        },
                    },
                },
                scenegraph_id = "values_inner"
            },
            values_mask = {
                passes = {
                    {   style_id = "mask",
                        value_id = "material_name",
                        value = "content/ui/materials/offscreen_masks/ui_overlay_offscreen_straight_blur_viewport_3",
                        pass_type = "texture",
                        style = {
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            color = {255,255,255,255},
                            offset = {0,0,0},
                            size_addition = {20,10}
                        },
                    },
                },
                scenegraph_id = "values_grid"
            },
            rows_values_vertical_scrollbar = {
                passes = widget_tools.get_custom_scrollbar_template(),
                scenegraph_id = "rows_values_vertical_scrollbar"
            },
            columns_values_horizontal_scrollbar = {
                passes = get_custom_horizontal_scrollbar_template(),
                scenegraph_id = "columns_values_horizontal_scrollbar"
            },
        }
        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

        local columns_values_horizontal_scrollbar_widget = widgets_by_name.columns_values_horizontal_scrollbar

        local scenegraph = scene.generate_scenegraph(scenegraph_name, widgets, widgets_by_name)

        local function build_columns()
            local function get_columns_item_template()
                local item_template = {
                    passes = {
                        {   content_id = "column_title",
                            value_id = "text",
                            value = "temp",
                            pass_type = "text",
                            style_id = "column_title",
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "center",
                                offset = {0,0,2},
                                font_type = font_type,
                                font_size = font_size*2,
                                default_font_size = font_size*2,
                                text_color = gold_color,
                            },
                        },
                        {   value_id = "divider",
                            style_id = "divider",
                            pass_type = "texture",
                            value = "content/ui/materials/dividers/skull_center_02",
                            style = {
                                size = {state.sizes.pt_columns_item[1]*1.25, state.sizes.pt_columns_item[2]*0.33},
                                offset = {0,state.sizes.pt_columns_item[2]*0.75},
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                scale_to_material = true,
                                color = gold_color
                            },
                        },
                    },
                    scenegraph_id = "columns_item",
                }
                return item_template
            end

            local function player_item_change_fuction(index)
                local widgets = state.scenegraphs_data.pivot_table.grids.pt_columns.widgets
                local widget = widgets[index]
                local hotspot = widget.content.hotspot
                local is_hover = hotspot.is_hover
                local previous_frame_is_hover = hotspot.previous_frame_is_hover
                if is_hover == previous_frame_is_hover then
                    return
                end
                hotspot.previous_frame_is_hover = is_hover
                local player_name = widget.content.column_title.text
                local column_title_style = widget.style.column_title
                local default_font_size = column_title_style.default_font_size
                local target_font_size = is_hover and (default_font_size*1.25) or default_font_size
                local new_width = widget_tools.get_text_size(player_name, target_font_size, font_type)
                column_title_style.font_size = target_font_size
                column_title_style.text_color[1] = is_hover and 255 or 200

                local padding = state.sizes.padding
                local column_icon_style = widget.style.class_icon
                local default_icon_width = state.sizes.pt_columns_item_player_icon[1]
                local new_icon_width = is_hover and (default_icon_width + padding) or default_icon_width
                column_icon_style.size_addition = is_hover and {padding,padding} or {0,0}
                column_icon_style.offset[1] = -0.5 * (new_width + new_icon_width)
                column_icon_style.color[1] = is_hover and 255 or 200
            end

            local function get_player_columns_item_template()
                local item_template = {
                    passes = {
                        {   content_id = "column_title",
                            value_id = "text",
                            value = "temp",
                            pass_type = "text",
                            style_id = "column_title",
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "center",
                                offset = {0,0,2},
                                font_type = font_type,
                                font_size = font_size*2,
                                default_font_size = font_size*2,
                                text_color = gold_color,
                            },
                        },
                        {   content_id = "class_icon",
                            pass_type = "texture",
                            style_id = "class_icon",
                            value_id = "material_name",
                            value = "content/ui/materials/icons/classes/veteran",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = gold_color,
                                offset = {0,0,0},
                            },
                            scenegraph_id = "columns_item_player_icon"
                        },
                        {   content_id = "hotspot",
                            style_id = "hotspot",
                            pass_type = "hotspot",
                            content = {
                                use_is_focused = true,
                            }
                        },
                        {   value_id = "divider",
                            style_id = "divider",
                            pass_type = "texture",
                            value = "content/ui/materials/dividers/skull_center_02",
                            style = {
                                size = {state.sizes.pt_columns_item[1]*1.25, state.sizes.pt_columns_item[2]*0.33},
                                offset = {0,state.sizes.pt_columns_item[2]*0.75},
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                scale_to_material = true,
                                color = gold_color
                            },
                        },
                    },
                    scenegraph_id = "columns_item",
                }
                return item_template
            end

            local columns_array = report.columns

            local column_widget_templates = {}

            local is_player_column

            for index, column_settings in ipairs(columns_array) do
                local column_name = column_settings.name
                local is_player = column_settings.type == "player"
                local item_template, player_profile
                local max_item_width
                if is_player then
                    if not type(is_player_column) then
                        is_player_column = true
                    end
                    local player_profiles = session.datasources.PlayerProfiles or {}
                    for player_unit_uuid, profile in pairs(player_profiles) do
                        if profile.character_id == column_name then
                            player_profile = state.PDI.utilities.safe_clone(profile)
                        end
                    end
                    column_name = player_profile and player_profile.name or column_settings.player_name or column_name
                    item_template = get_player_columns_item_template()
                    max_item_width = scenegraph.columns_item_player_name.size[1] - 0.5*(scenegraph.columns_item_player_name.size[2]) - state.sizes.padding
                    local columns_font_size, column_name_text_width = widget_tools.adjusted_font_size(column_name, font_size*2, font_type, max_item_width)
                    item_template.passes[1].value = column_name
                    item_template.passes[1].style.font_size = columns_font_size
                    item_template.passes[1].style.default_font_size = columns_font_size
                    item_template.passes[1].change_function = callback(player_item_change_fuction, index)
                    item_template.passes[2].style.offset[1] = -0.5 * (column_name_text_width + state.sizes.pt_columns_item_player_icon[1])
                    item_template.passes[2].value = player_profile and player_profile.archetype.archetype_icon_large

                    if not player_profile then
                        item_template.passes[2].style.visible = false
                    end

                    if player_profile then
                        local view_profile_callback = callback(view_player_profile, player_profile)
                        item_template.passes[3].change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function,view_profile_callback)
                    end

                else
                    item_template = get_columns_item_template()
                    max_item_width = scenegraph.columns_item.size[1]- state.sizes.padding
                    item_template.passes[1].value = column_name
                    item_template.passes[1].style.font_size = font_size * 2
                    item_template.passes[1].style.default_font_size = font_size * 2
                end
                item_template.name = "pivot_column_" .. column_settings.key
                column_widget_templates[#column_widget_templates+1] = item_template
            end

            local widgets, widgets_by_name = widget_tools.generate_widgets(column_widget_templates)

            for _, widget in ipairs(widgets) do
                widget.content.size = scenegraph.columns_item.size
            end

            if not is_player_column then
                widget_tools.update_font_sizes(widgets, scenegraph_name)
            end

            state.renderers.offscreen_renderer_1.scenegraphs[scenegraph] = widgets

            local grid = scene.generate_grid("pt_columns", scenegraph_name, widgets, widgets_by_name, "columns_inner", "right", {0,state.sizes.padding_half})

            local columns_values_horizontal_scrollbar_widget_content = columns_values_horizontal_scrollbar_widget.content

            columns_values_horizontal_scrollbar_widget_content.grid = grid
            columns_values_horizontal_scrollbar_widget_content.scrollbar_scenegraph_id = "columns_values_horizontal_scrollbar"
            columns_values_horizontal_scrollbar_widget_content.pivot_scenegraph_id = {"values_pivot","columns_pivot"}

            grid._horizontal_scrollbar_widget = columns_values_horizontal_scrollbar_widget
            grid._horizontal_scrollbar_active = true
        end

        build_columns()

        local values_as_rows_array = report.values_as_rows

        local row_widget_templates = {}
        local index_to_children_index = {}
        local index_to_last_grandchild_index = {}

        local function toggle_row(index)
            local child_index_array = index_to_children_index[index]
            if not next(child_index_array) then
                return
            end

            local pivot_table_grids = state.scenegraphs_data.pivot_table.grids

            local row_grid_settings = pivot_table_grids.pt_rows
            local value_grid_settings = pivot_table_grids.pt_values
            local row_widgets = row_grid_settings.widgets
            local value_widgets = value_grid_settings.widgets
            local row_widget = row_widgets[index]
            local value_widget = value_widgets[index]

            local is_expanded = not row_widget.is_expanded
            row_widget.is_expanded = is_expanded
            value_widget.is_expanded = is_expanded

            local child_item_height = is_expanded and scenegraph.rows_item.size[2] or 0

            local function update_child(child_index)
                local child_row_widget = row_widgets[child_index]
                local child_value_widget = value_widgets[child_index]
                child_row_widget.content.size[2] = child_item_height
                child_value_widget.content.size[2] = child_item_height
                child_row_widget.content.visible = is_expanded
                child_value_widget.content.visible = is_expanded
                child_row_widget.visible = is_expanded
                child_value_widget.visible = is_expanded
                child_row_widget.is_expanded = false
                child_value_widget.is_expanded = false
            end

            if is_expanded then
                for _, child_widget_index in ipairs(child_index_array) do
                    update_child(child_widget_index)
                end
            else
                local last_grand_child_index = index_to_last_grandchild_index[index]
                for i = index+1, last_grand_child_index, 1 do
                    update_child(i)
                end
            end

            return true
        end

        local function refresh_pivot_rows()
            local grids = state.scenegraphs_data.pivot_table.grids
            local row_grid = grids.pt_rows.grid
            local value_grid = grids.pt_values.grid
            local grid_pivot = scenegraph.rows_pivot

            local previous_pivot_y = math.abs(grid_pivot.position[2])
            row_grid:force_update_list_size()

            local total_grid_height= row_grid._total_grid_length
            local visible_grid_height = scenegraph.rows_inner.size[2]

            local scrollable_height = total_grid_height - visible_grid_height
            local new_scrollbar_progress = scrollable_height > 0 and math.clamp01(previous_pivot_y / scrollable_height) or 0
            row_grid:set_scrollbar_progress(new_scrollbar_progress)
            value_grid:force_update_list_size()
        end

        local function on_toggle_row(index)
            if toggle_row(index) then refresh_pivot_rows() end
        end

        local normal_green = Color.terminal_text_body(200, true)
        local highlight_green = Color.terminal_text_body(255, true)
        local highlight_gold = {255,238,186,74}
        local expanded_gold = {200,238,186,74}

        local normal_green_background = Color.terminal_background_gradient(0, true)
        local highlight_green_background = Color.terminal_background_gradient(100, true)
        local highlight_gold_background = Color.terminal_background_gradient_selected(150, true)
        local expanded_gold_background = Color.terminal_background_gradient_selected(100, true)

        local function pivot_table_item_change_function (widget_index, content, style)
            local widget = state.scenegraphs_data.pivot_table.grids.pt_rows.widgets[widget_index]
            local hotspot = widget.content.hotspot or widget.content.parent.hotspot
            local is_expanded = widget.is_expanded
            local is_hover = hotspot.is_hover
            local default_font_size = style.default_font_size
            if is_expanded and is_hover then
                style.color = highlight_gold
                style.text_color = highlight_gold
                style.font_size = default_font_size * 1.25
            elseif is_expanded then
                style.color = expanded_gold
                style.text_color = expanded_gold
                style.font_size = default_font_size
            elseif  is_hover then
                style.color = highlight_green
                style.text_color = highlight_green
                style.font_size = default_font_size * 1.25
            else
                style.color = normal_green
                style.text_color = normal_green
                style.font_size = default_font_size
            end
        end
        local function pivot_table_icon_change_function (widget_index, content, style)
            local widget = state.scenegraphs_data.pivot_table.grids.pt_rows.widgets[widget_index]
            local hotspot = widget.content.hotspot or widget.content.parent.hotspot
            local is_expanded = widget.is_expanded
            local is_hover = hotspot.is_hover
            if is_expanded and is_hover then
                style.color = highlight_gold
                style.text_color = highlight_gold
                style.size_addition = {state.sizes.padding,state.sizes.padding}
            elseif is_expanded then
                style.color = expanded_gold
                style.text_color = expanded_gold
                style.size_addition = {0,0}
            elseif  is_hover then
                style.color = highlight_green
                style.text_color = highlight_green
                style.size_addition = {state.sizes.padding,state.sizes.padding}
            else
                style.color = normal_green
                style.text_color = normal_green
                style.size_addition = {0,0}
            end
        end
        local function pivot_table_item_background_change_function(widget_index, content, style)
            local widget = state.scenegraphs_data.pivot_table.grids.pt_rows.widgets[widget_index]
            local hotspot = widget.content.hotspot or widget.content.parent.hotspot
            local is_expanded = widget.is_expanded
            local is_hover = hotspot.is_hover

            if is_expanded and is_hover then
                style.color = highlight_gold_background
            elseif is_expanded then
                style.color = expanded_gold_background
            elseif  is_hover then
                style.color = highlight_green_background
            else
                style.color = normal_green_background
            end
        end
        local function build_row_labels()
            local function get_rows_item_template()
                local item_template = {
                    passes = {
                        {   content_id = "hotspot",
                            style_id = "hotspot",
                            pass_type = "hotspot",
                            content = {
                                use_is_focused = true,
                                on_hover_sound = UISoundEvents.default_mouse_hover,
                                on_complete_sound = UISoundEvents.default_click
                            },
                            style = {
                                size_addition = {state.sizes.report_inner[1]-state.sizes.pt_rows_item[1] - state.sizes.scrollbar_width - 2*state.sizes.padding,0}
                            },
                        },
                        {   content_id = "row_title",
                            value_id = "text",
                            value = "temp",
                            pass_type = "text",
                            style_id = "row_title",
                            change_function = widget_tools.item_standard_change_function,
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "left",
                                offset = {state.sizes.header_3_height,0,2},
                                font_type = font_type,
                                font_size = font_size,
                                default_font_size = font_size,
                                text_color = font_color,
                            },
                        },
                        {   value_id = "icon",
                            style_id = "icon",
                            pass_type = "texture",
                            value = "content/ui/materials/hud/interactions/icons/objective_side",
                            style = {
                                offset = {-0.5*state.sizes.pt_rows_item[1] + (state.sizes.padding*2),0,1},
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                size = {state.sizes.header_3_height,state.sizes.header_3_height},
                                scale_to_material = true,
                                color = terminal_green_color
                            },
                        },
                        {   style_id = "highlight",
                            pass_type = "rect",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                size_addition = {0,-1*state.sizes.padding}
                            },
                        },
                    },
                    scenegraph_id = "rows_item",
                }
                return item_template
            end

            local function create_row_widget_templates(input_table, level)
                level = level or 0
                local current_level_index_array = {}
                local last_child_index

                local utilities_localize = state.PDI.utilities.localize

                for index, value in ipairs(input_table) do
                    local current_index = #row_widget_templates+1
                    last_child_index = current_index
                    current_level_index_array[#current_level_index_array+1] = current_index
                    local item_template = get_rows_item_template()
                    local row_name = utilities_localize(value.name)

                    local toggle_row_callback = callback(on_toggle_row, current_index)

                    item_template.passes[1].change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, toggle_row_callback)

                    item_template.passes[2].value = row_name
                    item_template.passes[2].style.offset[1] = item_template.passes[2].style.offset[1] + (20*level)
                    item_template.passes[2].change_function = callback(pivot_table_item_change_function, current_index)
                    item_template.passes[3].style.offset[1] = item_template.passes[3].style.offset[1] + (20*level)
                    item_template.passes[3].change_function = callback(pivot_table_icon_change_function, current_index)
                    item_template.passes[4].change_function = callback(pivot_table_item_background_change_function, current_index)
                    row_widget_templates[current_index] = item_template
                    local children = value.children
                    local children_index_array = {}
                    if children and next(children) then
                        children_index_array, last_child_index = create_row_widget_templates(children, level+1)
                    else
                        item_template.passes[3].value = "content/ui/materials/hud/interactions/icons/objective_secondary"
                    end
                    index_to_children_index[current_index] = children_index_array
                    index_to_last_grandchild_index[current_index] = last_child_index
                end
                return current_level_index_array, last_child_index
            end

            index_to_children_index[0] = create_row_widget_templates(values_as_rows_array)

            local widgets, widgets_by_name = widget_tools.generate_widgets(row_widget_templates)


            for _, widget in ipairs(widgets) do
                widget.content.size = {scenegraph.rows_item.size[1],0}
                widget.content.visible = false
                widget.is_expanded = false
            end

            for _, widget_index in ipairs(index_to_children_index[0]) do
                local widget = widgets[widget_index]
                widget.scenegraph_id = "rows_item"
                widget.content.size = scenegraph.rows_item.size
                widget.content.visible = true
            end

            widget_tools.update_font_sizes(widgets, scenegraph_name)


            state.renderers.offscreen_renderer_2.scenegraphs[scenegraph] = widgets

            local grid = scene.generate_grid("pt_rows", scenegraph_name, widgets, widgets_by_name, "rows_grid", "down", nil, "rows_values_vertical_scrollbar", "rows_pivot", "report_inner")
        end

        build_row_labels()

        local function build_cells()
            local function get_value_item_template()
                local item_template = {
                    passes = {
                        {   style_id = "highlight",
                            pass_type = "rect",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                size_addition = {0,-1*state.sizes.padding}
                            },
                        },
                    },
                    scenegraph_id = "values_item",
                }
                return item_template
            end
            local function get_value_item_pass()
                local pass =
                {
                value = "temp",
                pass_type = "text",
                style = {
                    text_vertical_alignment = "center",
                    text_horizontal_alignment = "center",
                    offset = {0,0,2},
                    size_addition = {0,0},
                    font_type = font_type,
                    font_size = font_size,
                    default_font_size = font_size,
                    text_color = font_color,
                },
                scenegraph_id = "values_item"
                }
                return pass
            end

            local value_widget_templates = {}
            local function create_value_widget_templates(input_table)
                 for index, value in ipairs(input_table) do
                    local current_index = #value_widget_templates+1
                    local item_template = get_value_item_template()

                    item_template.passes[1].change_function = callback(pivot_table_item_background_change_function, current_index)

                    local value_name = "value_row_"..current_index
                    local values = value.values
                    for index, value in ipairs(values) do
                        local pass = get_value_item_pass()
                        pass.value = value
                        pass.change_function = callback(pivot_table_item_change_function, current_index)
                        pass.style.offset[1] = state.sizes.padding_half + (state.sizes.pt_columns_item[1] * (index-1))
                        item_template.passes[#item_template.passes+1] = pass
                    end
                    value_widget_templates[current_index] = item_template
                    local children = value.children
                    if children and next(children) then
                        create_value_widget_templates(children)
                    end
                end
            end
            create_value_widget_templates(values_as_rows_array)
            local widgets, widgets_by_name = widget_tools.generate_widgets(value_widget_templates)

            local number_of_columns = #report.columns

            local value_item_width = (scenegraph.values_item.size[1] + state.sizes.padding_half) * (number_of_columns*2)
            local value_item_height = scenegraph.values_item.size[2]

            for _, widget in ipairs(widgets) do
                widget.content.size = {value_item_width,0}
                widget.content.visible = false
                widget.is_expanded = false
            end

            for _, widget_index in ipairs(index_to_children_index[0]) do
                local widget = widgets[widget_index]
                widget.content.size = {value_item_width,value_item_height}
                widget.content.visible = true
            end

            state.renderers.offscreen_renderer_3.scenegraphs[scenegraph] = widgets

            scene.generate_grid("pt_values", scenegraph_name, widgets, widgets_by_name, "values_grid", "down", nil, "rows_values_vertical_scrollbar", "values_pivot", "report_inner")
        end

        build_cells()

        local auto_expand = mod:get("auto_expand_report") or "single"
        local headings = index_to_children_index[0]
        if auto_expand == "all" or (auto_expand == "single" and #headings == 1) then
            local changed
            for _, index in ipairs(headings) do changed = toggle_row(index) or changed end
            if changed then refresh_pivot_rows() end
        end
    end

    return { build = build }
end

return { new = new }

local mod = get_mod("Power_DI")
local UIWidget = require("scripts/managers/ui/ui_widget")
local CustomMultiLineTextInput = mod:io_dofile("Power_DI/scripts/mods/Power_DI/templates/widgets/custom_multi_line_text_input")

local renderer_name_lookup = {
    default = "default_renderer",
    column = "offscreen_renderer_1",
    rows = "offscreen_renderer_2",
    values = "offscreen_renderer_3",
}

--function to change the grid index of a widget
local function change_grid_index(widget, grid, offset)
    local current_grid_index = widget.content.current_grid_index
    local new_grid_index = current_grid_index + offset
    local widgets = grid._widgets
    if new_grid_index < 1 or new_grid_index > #widgets then
        return
    end
    table.remove(widgets,current_grid_index)
    table.insert(widgets,new_grid_index,widget)

    grid:force_update_list_size()

    for index, widget in ipairs(widgets) do
        widget.content.current_grid_index = index
    end
end

local function new(state, layout, widget_tools, scene, controls)
    local theme = layout.theme
    local font_size = theme.font_size
    local font_type = theme.font_type
    local font_color = theme.font_color
    local terminal_green_color = theme.terminal_green_color
    local gold_color = theme.gold_color
    local gold_highlight_color = theme.gold_highlight_color

    --Function that sets up the edit pivot table component
    local function build(draft)
        local ops = {}
        local scenegraph_name = "edit_pivot_table"
        scene.destroy_scenegraph(scenegraph_name)
        local scenegraph_id_lookup = {
            column = "column_item",
            rows = "rows_item",
            values = "values_item",
        }

        -- Pane chrome and drop zones.
        local function get_widget_templates()
            local widget_templates = {
                dataset_fields_title = {
                    passes = {
                        {   content_id = "title",
                            value_id = "text",
                            value = mod:localize("mloc_dataset_fields"),
                            pass_type = "text",
                            style_id = "title",
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "left",
                                offset = {0,0,0},
                                font_type = font_type,
                                font_size = font_size*1.75,
                                default_font_size = font_size*1.75,
                                text_color = gold_color,
                            },
                        },
                        },
                        scenegraph_id = "dataset_fields_header_inner"
                },
                dataset_fields_frame = {
                    passes = {
                        {   content_id = "frame",
                            value_id = "material_name",
                            value = "content/ui/materials/frames/line_thin_detailed_02",
                            pass_type = "texture",
                            style_id = "frame",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = terminal_green_color,
                                offset = {0,0,0},
                                size_addition = {0,0},
                            },
                        },
                    },
                    scenegraph_id = "dataset_fields_frame"
                },
                dataset_fields_mask = {
                    passes = {
                        {   style_id = "mask",
                            value_id = "material_name",
                            value = "content/ui/materials/offscreen_masks/ui_overlay_offscreen_straight_blur",
                            pass_type = "texture",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = {255,255,255,255},
                                offset = {0,0,0},
                                size_addition = {state.sizes.padding,state.sizes.padding}
                            },
                        },
                    },
                    scenegraph_id = "dataset_fields_grid"
                },
                dataset_fields_scrollbar = {
                    passes = widget_tools.get_custom_scrollbar_template(),
                    scenegraph_id = "dataset_fields_scrollbar"
                },
                column_title = {
                    passes = {
                        {   content_id = "title",
                            value_id = "text",
                            value = mod:localize("mloc_column"),
                            pass_type = "text",
                            style_id = "title",
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "left",
                                offset = {0,0,0},
                                font_type = font_type,
                                font_size = font_size*1.75,
                                default_font_size = font_size*1.75,
                                text_color = gold_color,
                            },
                        },
                        },
                        scenegraph_id = "column_header_inner"
                },
                column_frame = {
                    passes = {
                        {   content_id = "frame_1",
                            value_id = "material_name",
                            value = "content/ui/materials/frames/line_thin_detailed_02",
                            pass_type = "rotated_texture",
                            style_id = "frame_1",
                            style = {
                                angle = math.rad(180),
                                vertical_alignment = "top",
                                horizontal_alignment = "center",
                                color = terminal_green_color,
                                offset = {0,0,0},
                                size_addition = {0,-0.5*state.sizes.header_3_height},
                            },
                        },
                        {   content_id = "frame_2",
                            value_id = "material_name",
                            value = "content/ui/materials/frames/line_thin_detailed_02",
                            pass_type = "texture",
                            style_id = "frame_2",
                            style = {
                                vertical_alignment = "bottom",
                                horizontal_alignment = "center",
                                color = terminal_green_color,
                                offset = {0,0,0},
                                size_addition = {0,-0.5*state.sizes.header_3_height},
                            },
                        },
                        {   content_id = "hotspot",
                            style_id = "hotspot",
                            pass_type = "hotspot",
                            content = {
                                zone = "column",
                                use_is_focused = true,
                            },
                            change_function = ops.drop_zones_hotspot_change_function
                        },
                    },
                    scenegraph_id = "column_frame"
                },
                column_mask = {
                    passes = {
                        {   style_id = "mask",
                            value_id = "material_name",
                            value = "content/ui/materials/offscreen_masks/ui_overlay_offscreen_straight_blur",
                            pass_type = "texture",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = {255,255,255,255},
                                offset = {0,0,0},
                                size_addition = {state.sizes.padding,state.sizes.padding}
                            },
                        },
                    },
                    scenegraph_id = "column_grid"
                },
                rows_title = {
                    passes = {
                        {   content_id = "title",
                            value_id = "text",
                            value = mod:localize("mloc_rows"),
                            pass_type = "text",
                            style_id = "title",
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "left",
                                offset = {0,0,0},
                                font_type = font_type,
                                font_size = font_size*1.75,
                                default_font_size = font_size*1.75,
                                text_color = gold_color,
                            },
                        },
                        },
                        scenegraph_id = "rows_header_inner"
                },
                rows_frame = {
                    passes = {
                        {   content_id = "frame",
                            value_id = "material_name",
                            value = "content/ui/materials/frames/line_thin_detailed_02",
                            pass_type = "texture",
                            style_id = "frame",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = terminal_green_color,
                                offset = {0,0,0},
                                size_addition = {0,0},
                            },
                        },
                        {   content_id = "hotspot",
                            style_id = "hotspot",
                            pass_type = "hotspot",
                            content = {
                                zone = "rows",
                                use_is_focused = true,
                            },
                            change_function = ops.drop_zones_hotspot_change_function
                        },
                    },
                    scenegraph_id = "rows_frame"
                },
                rows_mask = {
                    passes = {
                        {   style_id = "mask",
                            value_id = "material_name",
                            value = "content/ui/materials/offscreen_masks/ui_overlay_offscreen_straight_blur_viewport_2",
                            pass_type = "texture",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = {255,255,255,255},
                                offset = {0,0,0},
                                size_addition = {state.sizes.padding,state.sizes.padding}
                            },
                        },
                    },
                    scenegraph_id = "rows_grid"
                },
                rows_scrollbar = {
                    passes = widget_tools.get_custom_scrollbar_template(),
                    scenegraph_id = "rows_scrollbar"
                },
                values_title = {
                    passes = {
                        {   content_id = "title",
                            value_id = "text",
                            value = mod:localize("mloc_values"),
                            pass_type = "text",
                            style_id = "title",
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "left",
                                offset = {0,0,0},
                                font_type = font_type,
                                font_size = font_size*1.75,
                                default_font_size = font_size*1.75,
                                text_color = gold_color,
                            },
                        },
                        },
                        scenegraph_id = "values_header_inner"
                },
                values_frame = {
                    passes = {
                        {   content_id = "frame",
                            value_id = "material_name",
                            value = "content/ui/materials/frames/line_thin_detailed_02",
                            pass_type = "texture",
                            style_id = "frame",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = terminal_green_color,
                                offset = {0,0,0},
                                size_addition = {0,0},
                            },
                        },
                        {   content_id = "hotspot",
                            style_id = "hotspot",
                            pass_type = "hotspot",
                            content = {
                                zone = "values",
                                use_is_focused = true,
                            },
                            change_function = ops.drop_zones_hotspot_change_function
                        },
                    },
                    scenegraph_id = "values_frame"
                },
                values_mask = {
                    passes = {
                        {   style_id = "mask",
                            value_id = "material_name",
                            value = "content/ui/materials/offscreen_masks/ui_overlay_offscreen_straight_blur_viewport_3",
                            pass_type = "texture",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = {255,255,255,255},
                                offset = {0,0,0},
                                size_addition = {2*state.sizes.padding,2*state.sizes.padding}
                            },
                        },
                    },
                    scenegraph_id = "values_grid"
                },
                values_scrollbar = {
                    passes = widget_tools.get_custom_scrollbar_template(),
                    scenegraph_id = "values_scrollbar"
                },
                values_add_calculated_field = {
                    passes = {
                        {   content_id = "frame",
                            value_id = "material_name",
                            value = "content/ui/materials/frames/line_light",
                            pass_type = "texture",
                            style_id = "frame",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = terminal_green_color,
                                offset = {0,0,0},
                                size_addition = {0,0},
                            },
                            change_function = widget_tools.item_standard_change_function,
                        },
                        {   content_id = "title",
                            value_id = "text",
                            value = mod:localize("mloc_add_calculated_field"),
                            pass_type = "text",
                            style_id = "title",
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "center",
                                offset = {0,0,0},
                                font_type = font_type,
                                font_size = font_size,
                                default_font_size = font_size,
                                text_color = font_color,
                            },
                            change_function = widget_tools.item_standard_change_function,
                        },
                        {   content_id = "hotspot",
                            style_id = "hotspot",
                            pass_type = "hotspot",
                            content = {
                                use_is_focused = true,
                            },
                            change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function,ops.create_calculated_field_edit_item_widget)
                        },
                        {   value_id = "background_gradient",
                            style_id = "background_gradient",
                            pass_type = "texture",
                            value = "content/ui/materials/masks/gradient_horizontal_sides_dynamic_02",
                            change_function = widget_tools.item_gradient_standard_change_function,
                            style = {
                                scale_to_material = true,
                                color = {0,0,0,0},
                                offset = {0,0,-2},
                            },
                        },
                    },
                    scenegraph_id = "values_add_calculated_field"
                },
                data_filter_title = {
                    passes = {
                        {   content_id = "title",
                            value_id = "text",
                            value = mod:localize("mloc_data_filter"),
                            pass_type = "text",
                            style_id = "title",
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "left",
                                offset = {0,0,0},
                                font_type = font_type,
                                font_size = font_size*1.75,
                                default_font_size = font_size*1.75,
                                text_color = gold_color,
                            },
                        },
                        },
                        scenegraph_id = "data_filter_header_inner"
                },
                data_filter_frame = {
                    passes = {
                        {   content_id = "frame",
                            value_id = "material_name",
                            value = "content/ui/materials/frames/line_thin_detailed_02",
                            pass_type = "texture",
                            style_id = "frame",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = terminal_green_color,
                                offset = {0,0,0},
                                size_addition = {0,0},
                            },
                        },
                    },
                    scenegraph_id = "data_filter_frame"
                },
                data_filter_input = {
                    passes = CustomMultiLineTextInput,
                    scenegraph_id = "data_filter_input",
                },
                pivot_table_settings_title = {
                    passes = {
                        {   content_id = "title",
                            value_id = "text",
                            value = mod:localize("mloc_pivot_table_settings"),
                            pass_type = "text",
                            style_id = "title",
                            style = {
                                text_vertical_alignment = "center",
                                text_horizontal_alignment = "left",
                                offset = {0,0,0},
                                font_type = font_type,
                                font_size = font_size*1.75,
                                default_font_size = font_size*1.75,
                                text_color = gold_color,
                            },
                        },
                        },
                        scenegraph_id = "pivot_table_settings_header_inner"
                },
                pivot_table_settings_frame = {
                    passes = {
                        {   content_id = "frame",
                            value_id = "material_name",
                            value = "content/ui/materials/frames/line_thin_detailed_02",
                            pass_type = "texture",
                            style_id = "frame",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = terminal_green_color,
                                offset = {0,0,0},
                                size_addition = {0,0},
                            },
                        },
                    },
                    scenegraph_id = "pivot_table_settings_frame"
                }
            }

            return widget_templates
        end
        -- Dragging moves a widget between both renderer lists and grids.
        ops.drop_zones_hotspot_change_function = function(content, style)
            local is_hover = content.is_hover
            local zone = content.zone
            if is_hover then
                draft.active_zone = zone
            elseif draft.active_zone == zone then
                draft.active_zone = nil
            end
        end
        ops.remove_widget = function(widget)
            local content = widget.content
            local current_renderer_name = content.current_renderer_name
            local current_renderer_index = content.current_renderer_index
            local scenegraph = ops.get_scenegraph()

            local current_grid_name = content.current_grid_name

            if current_grid_name then
                return
            end
            if current_renderer_name ~= "default_renderer" then
                return
            end
            if not current_renderer_index then
                return
            end

            local offscreen_renderer_3_widgets = state.renderers.offscreen_renderer_3.scenegraphs[scenegraph]
            local child_widgets = content.child_widgets
            for _, child_widget in pairs(child_widgets) do
                local child_widget_content = child_widget.content
                local current_renderer_index = child_widget_content.current_renderer_index
                table.remove(offscreen_renderer_3_widgets, current_renderer_index)
                for index, widget in ipairs(offscreen_renderer_3_widgets) do
                    widget.content.current_renderer_index = index
                end
            end

            local default_renderer_widgets = state.renderers.default_renderer.scenegraphs[scenegraph]
            table.remove(default_renderer_widgets, current_renderer_index)
            for index, widget in ipairs(default_renderer_widgets) do
                widget.content.current_renderer_index = index
            end
        end
        ops.change_widget_renderer = function(widget, new_renderer_name)
            local content = widget.content
            local current_renderer_name = content.current_renderer_name
            local scenegraph = ops.get_scenegraph()

            if current_renderer_name == new_renderer_name then
                return
            end

            local current_renderer_index = content.current_renderer_index
            local current_renderer_settings = state.renderers[current_renderer_name]
            local current_renderer_widgets = current_renderer_settings.scenegraphs[scenegraph]

            table.remove(current_renderer_widgets, current_renderer_index)
            for index, widget in ipairs(current_renderer_widgets) do
                widget.content.current_renderer_index = index
            end

            local new_renderer_settings = state.renderers[new_renderer_name]
            local new_renderer_widgets = new_renderer_settings.scenegraphs[scenegraph]
            local new_renderer_index = #new_renderer_widgets+1

            new_renderer_widgets[new_renderer_index] = widget
            content.current_renderer_name = new_renderer_name
            content.current_renderer_index = new_renderer_index
        end
        ops.change_widget_scenegraph_id = function(widget, new_scenegraph_id)
            local content = widget.content
            local scenegraph = ops.get_scenegraph()
            local current_scenegraph_id = widget.scenegraph_id

            if current_scenegraph_id == new_scenegraph_id then
                return
            end

            local current_scenegraph_item = scenegraph[current_scenegraph_id]
            local current_scenegraph_item_world_position = current_scenegraph_item.world_position
            local new_scenegraph_item = scenegraph[new_scenegraph_id]
            local new_scenegraph_item_world_position = new_scenegraph_item.world_position

            local widget_start = content.widget_start or {0,0}
            local new_widget_x_offset = widget_start[1] + (current_scenegraph_item_world_position[1] - new_scenegraph_item_world_position[1])
            local new_widget_y_offset = widget_start[2] + (current_scenegraph_item_world_position[2] - new_scenegraph_item_world_position[2])
            content.widget_start = {new_widget_x_offset, new_widget_y_offset}
            widget.scenegraph_id = new_scenegraph_id
        end
        ops.change_widget_grid = function(widget, new_zone)
            local content = widget.content
            local current_grid_name = content.current_grid_name
            local grids = state.scenegraphs_data.edit_pivot_table.grids

            if current_grid_name then
                local current_grid_settings = grids[current_grid_name]
                local current_grid = current_grid_settings.grid
                local current_grid_widgets = current_grid_settings.widgets
                local current_grid_index = content.current_grid_index
                table.remove(current_grid_widgets, current_grid_index)
                for index, widget in ipairs(current_grid_widgets) do
                    widget.content.current_grid_index = index
                end
                content.current_grid_name = nil
                content.current_grid_index = nil
                current_grid:force_update_list_size()
            end

            if new_zone then
                local widget_name = widget.name
                local new_grid_settings = grids[new_zone]
                local new_grid = new_grid_settings.grid
                local new_grid_widgets = new_grid_settings.widgets

                local is_calculated_field = content.value_template.type == "calculated_field"

                if is_calculated_field and new_zone ~= "values" then
                    return
                elseif not is_calculated_field then
                    for _, widget in ipairs(new_grid_widgets) do
                        if widget.name == widget_name then
                            return
                        end
                    end
                end

                local new_grid_index = #new_grid_widgets+1

                local new_scenegraph_id = scenegraph_id_lookup[new_zone]
                ops.change_widget_scenegraph_id(widget, new_scenegraph_id)

                new_grid_widgets[new_grid_index] = widget
                content.current_grid_name = new_zone
                content.current_grid_index = new_grid_index
                new_grid:force_update_list_size()
            else
                ops.change_widget_scenegraph_id(widget, "edit_item")
            end
        end
        ops.get_default_edit_item_size = function()
            local scenegraph = ops.get_scenegraph()
            return table.clone(scenegraph.values_item.size)
        end
        ops.edit_item_drag_function = function(widget, pass, ui_renderer, ui_style, content, position, size)
            local hotspot = content.hotspot
            local on_pressed = hotspot.on_pressed
            local cursor = state.input_service:get("cursor")
            local item_size = ops.get_default_edit_item_size()

            if on_pressed then
                widget.size = item_size
                content.drag_active = true
                if content.is_expanded then
                    content.is_expanded = false
                    local values_grid_settings = state.scenegraphs_data.edit_pivot_table.grids.values
                    local values_grid = values_grid_settings.grid
                    values_grid:force_update_list_size()
                end
                content.cursor_start = Vector3.to_array(cursor)
                content.widget_start = table.clone(widget.offset)
                ops.change_widget_renderer(widget, "default_renderer")
            end

            local drag_active = content.drag_active
            local left_released = state.input_service:get("left_released")
            local current_grid_name = content.current_grid_name
            local active_zone = draft.active_zone

            if drag_active and left_released then
                content.drag_active = false

                if current_grid_name == "column" then
                    local widget_name = widget.name
                    local column_widgets = state.scenegraphs_data.edit_pivot_table.grids.column.widgets
                    for index, widget in ipairs(column_widgets) do
                        if widget.name ~= widget_name then
                            ops.change_widget_grid(widget)
                            ops.change_widget_renderer(widget, "default_renderer")
                            ops.remove_widget(widget)
                        end
                    end
                end

                if not current_grid_name then
                    ops.remove_widget(widget)
                else
                    local new_renderer_name = renderer_name_lookup[current_grid_name]
                    ops.change_widget_renderer(widget, new_renderer_name)
                    local grid = state.scenegraphs_data.edit_pivot_table.grids[current_grid_name].grid
                    grid:force_update_list_size()
                end

            elseif drag_active then

                if current_grid_name ~= active_zone then
                    ops.change_widget_grid(widget, active_zone)
                end

                local cursor_x_start = content.cursor_start[1]
                local cursor_y_start = content.cursor_start[2]
                local widget_x_start = content.widget_start[1]
                local widget_y_start = content.widget_start[2]

                local inverse_scale = state.render_settings.inverse_scale
                local cursor_x_offset = (cursor[1] - cursor_x_start) * inverse_scale
                local cursor_y_offset = (cursor[2] - cursor_y_start) * inverse_scale

                widget.offset[1] = widget_x_start + cursor_x_offset
                local y_offset = widget_y_start + cursor_y_offset
                widget.offset[2] = y_offset
                widget.offset[3] = 5

                local current_grid_index = content.current_grid_index
                local current_grid_name = content.current_grid_name

                if not current_grid_index or not current_grid_name then
                    return
                end

                local total_height_per_index = item_size[2] + 5
                local total_offset_at_index = (current_grid_index-1) * total_height_per_index

                local adjusted_y_offset = y_offset - total_offset_at_index

                local round_function = adjusted_y_offset > 0 and math.floor or math.ceil

                local grid_settings = state.scenegraphs_data.edit_pivot_table.grids[current_grid_name]
                local grid_widgets = grid_settings.widgets
                local grid_widgets_count = #grid_widgets
                local grid = grid_settings.grid

                local max_negative_index_offset = -1*(current_grid_index-1)
                local max_positive_index_offset = grid_widgets_count-current_grid_index

                local index_offset = round_function(adjusted_y_offset / total_height_per_index)
                index_offset = math.clamp(index_offset,max_negative_index_offset, max_positive_index_offset)

                if math.abs(index_offset) > 0 then
                    change_grid_index(widget, grid, index_offset)
                end
            else
                content.cursor_start = nil
                content.widget_start = nil
                widget.offset[3] = 0
            end
        end
        -- Field and value widgets, including expanded editor controls.
        ops.in_values_grid_visibility_function = function(content)
            local content = content.parent or content
            return not content.drag_active and content.current_grid_name == "values"
        end
        ops.expand_icon_change_function = function(content, style)
            local content = content.parent or content
            local hotspot = content.expand_hotspot
            local is_hover = hotspot.is_hover
            local is_expanded = content.is_expanded
            if is_expanded and is_hover then
                style.color = gold_highlight_color
                style.size_addition = {state.sizes.padding, state.sizes.padding}
            elseif is_expanded then
                style.color = gold_color
                style.size_addition = {0,0}
            elseif is_hover then
                style.color = Color.terminal_corner_hover(255, true)
                style.size_addition = {state.sizes.padding, state.sizes.padding}
            else
                style.color = terminal_green_color
                style.size_addition = {0,0}
            end
        end
        ops.edit_item_hotspot_change_function = function(content, style)
            local content = content.parent
            if not content.drag_active and content.current_grid_name == "values" then
                style.size_addition[1] = -1* (state.sizes.header_3_height + state.sizes.padding)
            else
                style.size_addition[1] = 0
            end
        end
        ops.toggle_expand_item_function = function(widget)
            local content = widget.content
            local new_expanded_state = not content.is_expanded
            content.is_expanded = new_expanded_state
            local new_scenegraph_id = new_expanded_state and "values_item_expanded" or "values_item"
            local scenegraph_settings = state.scenegraphs_data.edit_pivot_table
            local scenegraph_item = scenegraph_settings.scenegraph[new_scenegraph_id]
            local new_size = table.clone(scenegraph_item.size)
            if new_expanded_state and not content.child_widgets.type_input_widget then
                new_size[2] = new_size[2] - state.sizes.header_3_height - state.sizes.padding_half
            end
            widget.size = new_size

            local scenegraph = ops.get_scenegraph()
            local values_grid_pivot = scenegraph.values_pivot
            local previous_pivot_y = math.abs(values_grid_pivot.position[2])
            local values_grid = scenegraph_settings.grids.values.grid

            values_grid:force_update_list_size()

            local total_grid_height= values_grid._total_grid_length
            local visible_grid_height = scenegraph.values_grid.size[2]

            local new_scrollbar_progress = math.clamp01(previous_pivot_y/(total_grid_height-visible_grid_height))
            values_grid:set_scrollbar_progress(new_scrollbar_progress)
        end
        ops.expanded_visibility_function = function(content)
            local content = content.parent or content
            return content.is_expanded
        end
        ops.expanded_calculated_field_visibility_function = function(content)
            local content = content.parent or content
            local is_expanded = content.is_expanded
            local field_type = content.value_template.type
            local is_calculated_field = field_type == "calculated_field"
            return is_expanded and is_calculated_field
        end
        ops.expanded_normal_field_visibility_function = function(content)
            local content = content.parent or content
            local is_expanded = content.is_expanded
            local field_type = content.value_template.type
            local is_normal_field = field_type ~= "calculated_field"
            return is_expanded and is_normal_field
        end
        ops.edit_item_title_change_function = function(content, style)
            local content = content.parent or content
            local current_crid_name = content.current_grid_name

            if current_crid_name == "values" then
                content.title.text = content.child_widgets.label_input_widget.content.input_text
            else
                content.title.text = content.title.default_text
            end

            widget_tools.item_drag_change_function(content, style)
        end
        ops.child_widget_logic_function = function(parent_widget, child_widget, pass, ui_renderer, ui_style, content, position, size)

            local content = parent_widget.content
            local is_expanded = content.is_expanded

            if is_expanded then
                child_widget.visible = true
                child_widget.offset[2] = child_widget.default_offset[2] + parent_widget.offset[2]
            else
                child_widget.visible = false
            end
        end
        ops.get_edit_item_passes_template = function()
            local item_size = ops.get_default_edit_item_size()
            local item_passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = "temp",
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,0,2},
                            default_offset = {state.sizes.padding,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = font_color,
                        },
                        content = {
                            default_text = "temp"
                        },
                        change_function = ops.edit_item_title_change_function,
                    },
                    {   content_id = "left_bar",
                        pass_type = "rect",
                        style_id = "left_bar",
                        style = {
                            vertical_alignment = {"center"},
                            horizontal_alignment = {"left"},
                            size = {state.sizes.padding_half, state.sizes.header_3_height},
                            color = font_color,
                            offset = {0,0,0},
                            default_offset = {0,0,0},
                        },
                        change_function = widget_tools.item_drag_change_function,
                    },
                    {   content_id = "hotspot",
                        style_id = "hotspot",
                        pass_type = "hotspot",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "left",
                            size_addition = {0,0},
                        },
                        content = {
                            use_is_focused = true,
                        },
                        change_function = ops.edit_item_hotspot_change_function
                    },
                    {   value_id = "background_gradient",
                        style_id = "background_gradient",
                        pass_type = "texture",
                        value = "content/ui/materials/masks/gradient_horizontal_sides_dynamic_02",
                        change_function = widget_tools.item_gradient_drag_change_function,
                        style = {
                            color = {0,0,0,0},
                            offset = {0,0,-2},
                            default_offset = {0,0,-2},
                        },
                    },
                    {   value_id = "frame",
                        style_id = "frame",
                        pass_type = "texture",
                        value = "content/ui/materials/frames/frame_tile_2px",
                        change_function = widget_tools.item_drag_change_function,
                        style = {
                            color = {0,0,0,0},
                            offset = {0,0,0},
                            default_offset = {0,0,0},
                        },
                    },
                    {   value_id = "drag_logic",
                        pass_type = "logic",
                    },
                    {   content_id = "background",
                        pass_type = "rect",
                        style_id = "background",
                        style = {
                            color = {255,0,10,0},
                            offset = {0,0,-3},
                            default_offset = {0,0,-3},
                        },
                        visibility_function = function(content) return content.parent.drag_active end,
                    },
                    {   value_id = "expand_icon",
                        style_id = "expand_icon",
                        pass_type = "texture",
                        value = "content/ui/materials/buttons/dropdown_line",
                        change_function = ops.expand_icon_change_function,
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            size = {state.sizes.header_3_height - 2*state.sizes.padding, state.sizes.header_3_height - 2*state.sizes.padding},
                            color = terminal_green_color,
                            default_color = terminal_green_color,
                            offset = {0.5*(item_size[1]-state.sizes.header_3_height) - state.sizes.padding_half,0,0},
                            default_offset = {0,0,0},
                        },
                        visibility_function = ops.in_values_grid_visibility_function,
                    },
                    {   content_id = "expand_hotspot",
                        style_id = "expand_hotspot",
                        pass_type = "hotspot",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "right",
                            size = {state.sizes.header_3_height - state.sizes.padding, state.sizes.header_3_height - state.sizes.padding},
                            size_addition = {0,0},
                        },
                        content = {
                            use_is_focused = true,
                        },
                        visibility_function = ops.in_values_grid_visibility_function,
                    },
                    {   value_id = "expanded_frame",
                        style_id = "expanded_frame",
                        pass_type = "texture",
                        value = "content/ui/materials/frames/line_thin_detailed_02",
                        change_function = widget_tools.item_drag_change_function,
                        style = {
                            color = gold_color,
                            vertical_alignment = "top",
                            offset = {0,0,0},
                            default_offset = {0,0,0},
                        },
                        visibility_function = ops.expanded_visibility_function,
                        scenegraph_id = "values_item_settings"
                    },
                    {   content_id = "label_title",
                        value_id = "label_title",
                        value = mod:localize("mloc_edit_item_label"),
                        pass_type = "text",
                        style_id = "label_title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,0,2},
                            default_offset = {state.sizes.padding,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                        visibility_function = ops.expanded_visibility_function,
                        scenegraph_id  ="values_item_setting_header"
                    },
                    {   value_id = "label_input_logic",
                        pass_type = "logic",
                    },
                    {   value_id = "label_input_logic_2",
                        pass_type = "logic",
                    },
                    {   content_id = "field_title",
                        value_id =  "field_title",
                        value = mod:localize("mloc_edit_item_field"),
                        pass_type = "text",
                        style_id = "field_title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,state.sizes.header_3_height+state.sizes.padding_half,2},
                            default_offset = {state.sizes.padding,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                        visibility_function = ops.expanded_normal_field_visibility_function,
                        scenegraph_id  ="values_item_setting_header"
                    },
                    {   content_id = "field_input",
                        value_id = "text",
                        value = "temp",
                        pass_type = "text",
                        style_id = "field_input",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {3,state.sizes.header_3_height+state.sizes.padding_half,2},
                            default_offset = {3,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = font_color,
                        },
                        visibility_function = ops.expanded_normal_field_visibility_function,
                        scenegraph_id  ="values_item_setting_input"
                    },
                    {   content_id = "formula_title",
                        value_id =  "field_title",
                        value = mod:localize("mloc_edit_item_formula"),
                        pass_type = "text",
                        style_id = "formula_title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,state.sizes.header_3_height+state.sizes.padding_half,2},
                            default_offset = {state.sizes.padding,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                        visibility_function = ops.expanded_calculated_field_visibility_function,
                        scenegraph_id  ="values_item_setting_header"
                    },
                    {   value_id = "formula_input_logic",
                        pass_type = "logic",
                    },
                    {   value_id = "formula_input_logic_2",
                        pass_type = "logic",
                    },
                    {   content_id = "format_title",
                        value_id = "format_title",
                        value = mod:localize("mloc_edit_item_format"),
                        pass_type = "text",
                        style_id = "format_title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,2*(state.sizes.header_3_height+state.sizes.padding_half),2},
                            default_offset = {state.sizes.padding,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                        visibility_function = ops.expanded_visibility_function,
                        scenegraph_id  ="values_item_setting_header"
                    },
                    {   value_id = "format_input_logic",
                        pass_type = "logic",
                    },
                    {   content_id = "visible_title",
                        value_id = "visible_title",
                        value = mod:localize("mloc_edit_item_visible"),
                        pass_type = "text",
                        style_id = "visible_title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,3*(state.sizes.header_3_height+state.sizes.padding_half),2},
                            default_offset = {state.sizes.padding,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                        visibility_function = ops.expanded_visibility_function,
                        scenegraph_id  ="values_item_setting_header"
                    },
                    {   value_id = "visible_input_logic",
                        pass_type = "logic",
                    },
                    {   content_id = "type_title",
                        value_id = "text",
                        value = mod:localize("mloc_edit_item_type"),
                        pass_type = "text",
                        style_id = "type_title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,4*(state.sizes.header_3_height+state.sizes.padding_half),2},
                            default_offset = {state.sizes.padding,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                        visibility_function = function(content)
                            local parent = content.parent or content
                            return parent.is_expanded and parent.child_widgets.type_input_widget ~= nil
                        end,
                        scenegraph_id = "values_item_setting_header"
                    },
                    {   value_id = "type_input_logic",
                        pass_type = "logic",
                    },
            }
            return item_passes
        end
        ops.add_edit_widget_to_renderer = function(widget, renderer_name)
            local scenegraph = ops.get_scenegraph()
            local renderer_settings = state.renderers[renderer_name]
            local renderer_widgets = renderer_settings.scenegraphs[scenegraph]
            local renderer_index = #renderer_widgets+1
            local content = widget.content

            content.current_renderer_name = renderer_name
            content.current_renderer_index = renderer_index
            renderer_widgets[renderer_index] = widget
        end
        ops.create_edit_item_child_widgets = function(parent_widget, field_type)
            local scenegraph = ops.get_scenegraph()
            local parent_widget_content = parent_widget.content
            local base_offset_y = state.sizes.header_3_height + state.sizes.padding_half
            local child_widgets = {}

            local label_input_passes = controls.get_custom_text_input_template()
            local label_input_definition = UIWidget.create_definition(label_input_passes, "values_item_setting_input")

            local label_input_widget = UIWidget.init("label_input", label_input_definition)
            local label_input_widget_content = label_input_widget.content
            label_input_widget_content.input_text = parent_widget.content.title.default_text
            label_input_widget.offset = {0,0}
            label_input_widget.default_offset = {0,0}

            child_widgets.label_input_widget = label_input_widget
            parent_widget_content.label_input_logic = callback(ops.child_widget_logic_function, parent_widget, label_input_widget)

            local label_input_logic_2_function = function(parent_widget, label_input_widget)
                local value_template = parent_widget.content.value_template
                local label_input_text = label_input_widget.content.input_text
                value_template.label = label_input_text
            end

            parent_widget_content.label_input_logic_2 = callback(label_input_logic_2_function, parent_widget, label_input_widget)

            if field_type == "calculated_field" then
                parent_widget.content.value_template.type = "calculated_field"
                local formula_input_passes = controls.get_custom_text_input_template()
                local formula_input_definition = UIWidget.create_definition(formula_input_passes, "values_item_setting_input")
                local formula_input_widget = UIWidget.init("formula_input", formula_input_definition)
                formula_input_widget.offset = {0,base_offset_y}
                formula_input_widget.default_offset = {0,base_offset_y}
                child_widgets.formula_input_widget = formula_input_widget
                parent_widget_content.formula_input_logic = callback(ops.child_widget_logic_function, parent_widget, formula_input_widget)

                local formula_input_logic_2_function = function(parent_widget, formula_input_widget)
                    local value_template = parent_widget.content.value_template
                    local formula_input_text = formula_input_widget.content.input_text
                    value_template.function_string = formula_input_text
                end
                parent_widget_content.formula_input_logic_2 = callback(formula_input_logic_2_function, parent_widget, formula_input_widget)

            else
                parent_widget.content.value_template.type = (field_type == "number") and "sum" or "count"
            end

            local format_input_options = controls.get_dropdown_options("value_formats")

            local format_input_changed_callback_function = function(widget, option_id)
                widget.content.value_template.format = option_id
            end

            local format_input_widget = controls.generate_horizontal_options_widget("edit_pivot_table", "values_item_setting_input", format_input_options, callback(format_input_changed_callback_function, parent_widget), false)

            format_input_widget.offset = {0,2*base_offset_y}
            format_input_widget.default_offset = {0,2*base_offset_y}

            format_input_widget.content.selected_id = "none"
            parent_widget.content.value_template.format = "none"

            child_widgets.format_input_widget = format_input_widget
            parent_widget_content.format_input_logic = callback(ops.child_widget_logic_function, parent_widget, format_input_widget)

            local visible_input_options = controls.get_dropdown_options("boolean")
            local visible_input_changed_callback_function = function(widget, option_id)
                widget.content.value_template.visible = option_id
            end

            local visible_input_widget = controls.generate_horizontal_options_widget("edit_pivot_table", "values_item_setting_input", visible_input_options, callback(visible_input_changed_callback_function, parent_widget), false)

            visible_input_widget.offset = {0,3*base_offset_y}
            visible_input_widget.default_offset = {0,3*base_offset_y}

            visible_input_widget.content.selected_id = true
            parent_widget.content.value_template.visible = true

            child_widgets.visible_input_widget = visible_input_widget
            parent_widget_content.visible_input_logic = callback(ops.child_widget_logic_function, parent_widget, visible_input_widget)

            if field_type == "number" then
                local function type_changed(option_id)
                    parent_widget_content.value_template.type = option_id
                end
                local type_input = controls.generate_horizontal_options_widget("edit_pivot_table", "values_item_setting_input",
                    controls.get_dropdown_options("value_types"), type_changed, false)
                type_input.offset = {0,4*base_offset_y}
                type_input.default_offset = {0,4*base_offset_y}
                type_input.content.selected_id = parent_widget_content.value_template.type
                child_widgets.type_input_widget = type_input
                parent_widget_content.type_input_logic = callback(ops.child_widget_logic_function, parent_widget, type_input)
            else
                parent_widget.style.expanded_frame.size_addition = {0,-base_offset_y}
            end

            local renderer_widgets = state.renderers.offscreen_renderer_3.scenegraphs[scenegraph]

            for _, child_widget in pairs(child_widgets) do
                child_widget.visible = false
                local renderer_index = #renderer_widgets+1
                renderer_widgets[renderer_index] = child_widget
                child_widget.content.current_renderer_index = renderer_index
            end

            parent_widget_content.child_widgets = child_widgets
        end
        ops.create_edit_item_widget = function(widget_name, scenegraph_id, field_type)
            local scenegraph = ops.get_scenegraph()
            local scenegraph_item_size = scenegraph[scenegraph_id].size
            local edit_widget_pass_template = ops.get_edit_item_passes_template()
            local edit_widget_definition = UIWidget.create_definition(edit_widget_pass_template, scenegraph_id)

            local edit_widget = UIWidget.init(widget_name, edit_widget_definition)
            local edit_widget_content = edit_widget.content

            edit_widget_content.title.default_text = widget_name
            edit_widget_content.field_input.text = widget_name
            edit_widget_content.drag_logic = callback(ops.edit_item_drag_function, edit_widget)
            edit_widget_content.size = {scenegraph_item_size[1],scenegraph_item_size[2]}
            edit_widget_content.value_template = {}

            if field_type ~= "calculated_field" then
                edit_widget_content.value_template.field_name = widget_name
            end

            local toggle_expand_callback = callback(ops.toggle_expand_item_function, edit_widget)
            local edit_widget_passes = edit_widget.passes
            edit_widget_passes[9].change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, toggle_expand_callback)

            widget_tools.update_font_sizes({edit_widget}, "edit_pivot_table")

            ops.create_edit_item_child_widgets(edit_widget, field_type)

            return edit_widget
        end
        ops.create_edit_item_widget_from_dataset_widget = function(widget)
            local field_type = widget.content.field_type.value_id

            local edit_widget = ops.create_edit_item_widget(widget.name, "edit_item", field_type)
            local edit_widget_content = edit_widget.content

            local scenegraph = ops.get_scenegraph()
            local cursor = state.input_service:get("cursor")
            local pivot_scenegraph_position = scenegraph.dataset_fields_pivot.position
            local widget_x = widget.offset[1] + pivot_scenegraph_position[1]
            local widget_y = widget.offset[2] + pivot_scenegraph_position[2]

            edit_widget.offset = {widget_x, widget_y}
            edit_widget_content.widget_start = {widget_x, widget_y}
            edit_widget_content.cursor_start = Vector3.to_array(cursor)
            edit_widget_content.drag_active = true

            local renderer_name = "default_renderer"
            ops.add_edit_widget_to_renderer(edit_widget, renderer_name)

            return edit_widget
        end
        ops.create_calculated_field_edit_item_widget = function()
            local widget_name = "calculated_field_"..state.PDI.utilities.uuid()
            local widget_label = "calculated_field"
            local scenegraph_id = "values_item"

            local edit_widget = ops.create_edit_item_widget(widget_name,scenegraph_id, "calculated_field")

            local edit_widget_content = edit_widget.content
            edit_widget_content.title.default_text = widget_label

            local label_input_widget = edit_widget_content.child_widgets.label_input_widget
            local label_input_widget_content = label_input_widget.content
            label_input_widget_content.input_text = widget_label

            local renderer_name = "offscreen_renderer_3"
            ops.add_edit_widget_to_renderer(edit_widget, renderer_name)

            local grid_name = "values"
            ops.change_widget_grid(edit_widget, grid_name)
            return edit_widget
        end
        ops.dataset_field_item_hotspot_change_function = function(widget, content, style)
            local on_pressed = content.on_pressed
            if on_pressed then
                ops.create_edit_item_widget_from_dataset_widget(widget)
            end
        end
        ops.get_scenegraph = function()
            return state.scenegraphs_data.edit_pivot_table.scenegraph
        end
        ops.get_dataset_field_item_template = function()
            local item_template = {
                passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = "temp",
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,0,2},
                            default_offset = {state.sizes.padding,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = font_color,
                        },
                        change_function = widget_tools.item_drag_change_function,
                    },
                    {   content_id = "field_type",
                        value_id = "text",
                        value = "temp",
                        pass_type = "text",
                        style_id = "field_type",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "right",
                            offset = {state.sizes.padding,0,2},
                            default_offset = {state.sizes.padding,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = font_color,
                        },
                        content = {},
                        change_function = widget_tools.item_drag_change_function,
                    },
                    {   content_id = "left_bar",
                        pass_type = "rect",
                        style_id = "left_bar",
                        style = {
                            vertical_alignment = {"center"},
                            horizontal_alignment = {"left"},
                            size = {state.sizes.padding_half, state.sizes.header_3_height},
                            color = font_color,
                            offset = {0,0,0},
                            default_offset = {0,0,0},
                        },
                        change_function = widget_tools.item_drag_change_function,
                    },
                    {   content_id = "hotspot",
                        style_id = "hotspot",
                        pass_type = "hotspot",
                        content = {
                            use_is_focused = true,
                        }
                    },
                    {   value_id = "background_gradient",
                        style_id = "background_gradient",
                        pass_type = "texture",
                        value = "content/ui/materials/masks/gradient_horizontal_sides_dynamic_02",
                        change_function = widget_tools.item_gradient_drag_change_function,
                        style = {
                            color = {0,0,0,0},
                            offset = {0,0,-2},
                            default_offset = {0,0,-2},
                        },
                    },
                    {   value_id = "frame",
                        style_id = "frame",
                        pass_type = "texture",
                        value = "content/ui/materials/frames/frame_tile_2px",
                        change_function = widget_tools.item_drag_change_function,
                        style = {
                            color = {0,0,0,0},
                            offset_offset = {0,0,0},
                            default_offset = {0,0,0},
                        },
                    },
                    {   value_id = "drag_logic",
                        pass_type = "logic",
                    },
                    {   content_id = "background",
                        pass_type = "rect",
                        style_id = "background",
                        style = {
                            color = {255,0,10,0},
                            offset = {0,0,-3},
                            default_offset = {0,0,-3},
                        },
                        visibility_function = function(content) return content.parent.drag_active end,
                    },
                },
                scenegraph_id = "dataset_fields_item",
            }
            return item_template
        end
        local function create_dataset_field_widgets(dataset_name)
            local scenegraph = ops.get_scenegraph()
            local dataset_template = state.PDI.dataset_manager.get_dataset_template(dataset_name)
            local dataset_legend = dataset_template.legend

            local widget_templates = {}

            for dataset_field_name, dataset_field_type in pairs(dataset_legend) do
                local item_template = ops.get_dataset_field_item_template()
                item_template.name = dataset_field_name
                item_template.passes[1].value = dataset_field_name
                local localized_dataset_field_type = mod:localize("mloc_field_type_"..dataset_field_type)
                item_template.passes[2].value = "("..localized_dataset_field_type..")"
                item_template.passes[2].style.offset[1] = -1*state.sizes.padding
                item_template.passes[2].content.value_id = dataset_field_type

                widget_templates[#widget_templates+1] = item_template
            end

            table.sort(widget_templates, function(v1,v2) return v1.name < v2.name end)

            local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

            widget_tools.update_font_sizes(widgets, scenegraph_name)

            for index, widget in ipairs(widgets) do
                widget.content.size = scenegraph.dataset_fields_item.size
                widget.passes[4].change_function = callback(ops.dataset_field_item_hotspot_change_function, widget)
                widget.current_grid_index = index
            end

            local dataset_fields_grid = scene.generate_grid("dataset_fields", scenegraph_name, widgets, widgets_by_name, "dataset_fields_grid", "down", {0,state.sizes.padding_half}, "dataset_fields_scrollbar", "dataset_fields_pivot")

            state.renderers.offscreen_renderer_1.scenegraphs[scenegraph] = widgets
        end
        -- Hydrate the live pane from a saved report or preset.
        local function load_report_template_to_edit(template)
            if not draft then
                return
            end

            local template_name = template.template_name or 1
            local widgets_by_name = state.scenegraphs_data.edit_report_settings.widgets_by_name
            local name_input_widget = widgets_by_name.name_input
            local template_dropdown_widget = widgets_by_name.template_input
            local dataset_dropdown_widget = widgets_by_name.dataset_input
            local report_type_dropdown_widget = widgets_by_name.report_type_input

            name_input_widget.content.input_text = template.name

            local template_widget_content = template_dropdown_widget.content
            local template_options_by_id = template_widget_content.options_by_id
            local template_option = template_options_by_id[template_name]
            local template_index = template_option and template_option.index
            local template_id = template_option and template_option.id
            template_widget_content.selected_index = template_index
            if draft.mode == "edit" then
                template_widget_content.set_disabled = true
            end


            local dataset_name = template.dataset_name
            local dataset_widget_content = dataset_dropdown_widget.content
            local dataset_options_by_id = dataset_widget_content.options_by_id
            local dataset_option = dataset_options_by_id[dataset_name]
            local dataset_index = dataset_option and dataset_option.index
            local dataset_id = dataset_option and dataset_option.id
            dataset_widget_content.selected_index = dataset_index
            dataset_widget_content.set_disabled = true


            local report_type_name = "mloc_report_type_pivot_table"
            local report_type_widget_content = report_type_dropdown_widget.content
            local report_type_options_by_id = report_type_widget_content.options_by_id
            local report_type_option = report_type_options_by_id[report_type_name]
            local report_type_index = report_type_option and report_type_option.index
            local report_type_id = report_type_option and report_type_option.id
            report_type_widget_content.selected_index = report_type_index
            report_type_widget_content.set_disabled = true


            local dataset_template = state.PDI.dataset_manager.get_dataset_template(dataset_name)
            local dataset_legend = dataset_template.legend
            local column_name = template.columns[1]
            local column_scenegraph_id = "column_item"
            local column_type = dataset_legend[column_name]
            local column_widget = ops.create_edit_item_widget(column_name, column_scenegraph_id, column_type)
            local column_grid_name = "column"
            local column_renderer_name = renderer_name_lookup[column_grid_name]
            ops.add_edit_widget_to_renderer(column_widget, column_renderer_name)
            ops.change_widget_grid(column_widget, column_grid_name)

            local rows = template.rows
            local rows_scenegraph_id = "rows_item"
            local rows_grid_name = "rows"
            local rows_renderer_name = renderer_name_lookup[rows_grid_name]

            for _, row_name in ipairs(rows) do
                local row_type = dataset_legend[row_name]
                local rows_widget = ops.create_edit_item_widget(row_name, rows_scenegraph_id, row_type)
                ops.add_edit_widget_to_renderer(rows_widget, rows_renderer_name)
                ops.change_widget_grid(rows_widget, rows_grid_name)
            end

            local values = template.values
            local values_scenegraph_id = "values_item"
            local values_grid_name = "values"
            local values_renderer_name = renderer_name_lookup[values_grid_name]

            local values_grid_settings = state.scenegraphs_data.edit_pivot_table.grids[values_grid_name]
            local values_grid = values_grid_settings.grid

            for _, value_template in ipairs(values) do
                local calculated_field_uuid = "calculated_field_"..state.PDI.utilities.uuid()
                local value_name = value_template.field_name or calculated_field_uuid
                local value_type = dataset_legend[value_name] or "calculated_field"
                local values_widget = ops.create_edit_item_widget(value_name, values_scenegraph_id, value_type)

                local values_widget_content = values_widget.content
                values_widget_content.value_template = value_template

                local child_widgets = values_widget_content.child_widgets
                child_widgets.label_input_widget.content.input_text = value_template.label
                if value_type == "calculated_field" then
                    child_widgets.formula_input_widget.content.input_text = value_template.function_string
                end
                child_widgets.format_input_widget.content.selected_id = value_template.format
                child_widgets.visible_input_widget.content.selected_id = value_template.visible
                if child_widgets.type_input_widget then child_widgets.type_input_widget.content.selected_id = value_template.type end

                ops.add_edit_widget_to_renderer(values_widget, values_renderer_name)
                ops.change_widget_grid(values_widget, values_grid_name)
            end
            values_grid:force_update_list_size()

            local data_filter_input_widget = state.scenegraphs_data.edit_pivot_table.widgets_by_name.data_filter_input
            local data_filter_input_widget_content = data_filter_input_widget.content
            local predicates = {}
            for _, predicate in ipairs(template.filters or {}) do
                if predicate ~= "" then
                    predicates[#predicates + 1] = "(" .. predicate .. "\n)"
                end
            end
            local filter_string = table.concat(predicates, " and\n")
            draft.original_filter_text = filter_string
            draft.filter_baseline = template
            local new_caret_position = Utf8.string_length(filter_string)+1
            data_filter_input_widget_content.input_text = filter_string
            data_filter_input_widget_content.caret_position = new_caret_position
            data_filter_input_widget_content.force_caret_update = true
        end

        -- Register the pane before the controller populates the grids.
        local widget_templates = get_widget_templates()
        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)
        local scenegraph = scene.generate_scenegraph(scenegraph_name, widgets, widgets_by_name)
        widget_tools.update_font_sizes(widgets, scenegraph_name)

        state.renderers.offscreen_renderer_1.scenegraphs[scenegraph] = {}
        state.renderers.offscreen_renderer_2.scenegraphs[scenegraph] = {}
        state.renderers.offscreen_renderer_3.scenegraphs[scenegraph] = {}

        scene.generate_grid("dataset_fields", scenegraph_name, {}, {}, "dataset_fields_grid", "down", {0,state.sizes.padding_half}, "dataset_fields_scrollbar", "dataset_fields_pivot")

        scene.generate_grid("column", scenegraph_name, {}, {}, "column_grid", "down", {0,state.sizes.padding_half})

        scene.generate_grid("rows", scenegraph_name, {}, {}, "rows_grid", "down", {0,state.sizes.padding_half}, "rows_scrollbar", "rows_pivot")

        scene.generate_grid("values", scenegraph_name, {}, {}, "values_grid", "down", {0,state.sizes.padding_half}, "values_scrollbar", "values_pivot")

        return {
            create_dataset_field_widgets = create_dataset_field_widgets,
            load_report_template_to_edit = load_report_template_to_edit,
        }
    end

    return build
end

return { new = new }

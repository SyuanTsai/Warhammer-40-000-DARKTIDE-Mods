local mod = get_mod("Power_DI")

local function new(state, layout, widget_tools, scene, show_sessions, reset_editor, invalidate_report)
    local theme = layout.theme
    local font_size = theme.font_size
    local font_type = theme.font_type
    local font_color = theme.font_color
    local terminal_green_color = theme.terminal_green_color
    local gold_color = theme.gold_color

    local function display_error(err)
        if type(err) == "table" then
            local message = err.error or err.message or tostring(err)
            return tostring(message) .. (err.stacktrace and "\n\n" .. tostring(err.stacktrace) or "")
        end
        return tostring(err)
    end

    --Function that sets up the reports row order component
    local function setup_order()
        local scenegraph_name = "report_rows_order"
        scene.destroy_scenegraph("report_rows_order")
        local widget_templates = {
            report_rows_header = {
                passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = mod:localize("mloc_report_rows"),
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding_half,0,0},
                            font_type = font_type,
                            font_size = font_size*2,
                            default_font_size = font_size*2,
                            text_color = gold_color,
                        },
                    },
                },
                scenegraph_id = "report_rows_header_inner"
            },
            report_rows_frame = {
                passes = {
                    {   content_id = "report_rows_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_thin_detailed_02",
                        pass_type = "texture",
                        style_id = "report_rows_frame",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            offset = {0,0,0}
                        },
                    },
                },
                scenegraph_id = "report_rows_outer"
            },
            report_rows_mask = {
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
                            size_addition = {20,5}
                        },
                    },
                },
                scenegraph_id = "report_rows_outer"
            },
            report_rows_scrollbar = {
                passes = widget_tools.get_custom_scrollbar_template(),
                scenegraph_id = "report_rows_scrollbar"
            },
        }
        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

        local scenegraph = scene.generate_scenegraph(scenegraph_name, widgets, widgets_by_name)

        widget_tools.update_font_sizes(widgets, scenegraph_name)

        local function get_item_template()
            local item_template = {
                passes = {
                    {   content_id = "row_name",
                        value_id = "text",
                        value = "temp",
                        pass_type = "text",
                        style_id = "report_name",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,0,2},
                            default_offset = {state.sizes.padding,0,2},
                            size_addition = {-1*state.sizes.padding,0},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = font_color,
                        },
                        change_function = widget_tools.item_drag_change_function,
                    },
                    {   content_id = "left_bar",
                        pass_type = "rect",
                        style_id = "left_bar",
                        style = {
                            color = font_color,
                            offset = {0,0,0},
                            default_offset = {0,0,0},
                        },
                        change_function = widget_tools.item_drag_change_function,
                        scenegraph_id = "report_rows_item_left_bar"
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
                            scale_to_material = true,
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
                            scale_to_material = true,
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
                scenegraph_id = "report_rows_item",
            }
            return item_template
        end

        if not state.selected_report_id then
            return
        end

        local user_report_template = state.user_reports[state.selected_report_id]
        local effective = state.PDI.report_manager.effective_template(state.loaded_session, user_report_template)
        local report_template_rows = effective.rows

        local widget_templates = {}

        for _, row_name in ipairs(report_template_rows) do
            local item_template = get_item_template()
            item_template.name = row_name
            item_template.passes[1].value = state.PDI.utilities.localize(row_name)
            widget_templates[#widget_templates+1] = item_template
        end

        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

        widget_tools.update_font_sizes(widgets, scenegraph_name)

        local function change_rows_item_index(widget, grid, offset)
            local current_grid_index = widget.current_grid_index
            local new_grid_index = current_grid_index + offset
            local widgets = grid._widgets
            if new_grid_index < 1 or new_grid_index > #widgets then
                return
            end
            table.remove(widgets,current_grid_index)
            table.insert(widgets,new_grid_index,widget)

            grid:force_update_list_size()

            for index, widget in ipairs(widgets) do
                widget.current_grid_index = index
            end
        end

        local function rows_item_drag_function(widget, widget_count, grid, pass, ui_renderer, ui_style, content, position, size)
            local left_released = state.input_service:get("left_released")

            if left_released and content.drag_active then
                grid:force_update_list_size()
                invalidate_report()
                state.load_report = true
                return
            end

            local hotspot = content.hotspot
            local on_pressed = hotspot.on_pressed
            local left_hold = state.input_service:get("left_hold")
            local cursor = state.input_service:get("cursor")

            if on_pressed then
                invalidate_report()
                content.cursor_start = Vector3.to_array(cursor)
                content.widget_start = table.clone(widget.offset)
            end

            content.drag_active = on_pressed or content.drag_active and left_hold
            local drag_active = content.drag_active

            if drag_active then
                local current_grid_index = widget.current_grid_index
                local cursor_y_start = content.cursor_start[2]
                local widget_y_start = content.widget_start[2]

                local max_negative_offset = -1 * (current_grid_index) * (state.sizes.header_3_height + 5) + (state.sizes.header_3_height*0.25)
                max_negative_offset = current_grid_index == 1 and 0 or max_negative_offset
                local max_positive_offset = (widget_count - current_grid_index) * (state.sizes.header_3_height + 5) + (state.sizes.header_3_height*0.25)
                max_positive_offset = current_grid_index == widget_count and 0 or max_positive_offset

                local inverse_scale = state.render_settings.inverse_scale
                local cursor_y_offset = (cursor[2] - cursor_y_start) * inverse_scale
                local y_offset = math.clamp(cursor_y_offset, max_negative_offset, max_positive_offset)
                widget.offset[2] = widget_y_start + y_offset
                widget.offset[3] = 5

                local round_function = y_offset > 0 and math.floor or math.ceil

                local index_offset = round_function(y_offset / (state.sizes.header_3_height + 5))

                if math.abs(index_offset) > 0 then
                    change_rows_item_index(widget, grid, index_offset)
                    content.cursor_start = Vector3.to_array(cursor)
                    content.widget_start = table.clone(widget.offset)
                end
            else
                content.cursor_start = nil
                content.widget_start = nil
                widget.offset[3] = 0
            end
        end

        state.renderers.offscreen_renderer_2.scenegraphs[scenegraph] = widgets

        local grid = scene.generate_grid(scenegraph_name, scenegraph_name, widgets, widgets_by_name, "report_rows_inner", "down", {0,state.sizes.padding_half}, "report_rows_scrollbar", "report_rows_pivot")

        local widget_count = #widgets
        for index, widget in ipairs(widgets) do
            widget.content.size = scenegraph.report_rows_item.size
            widget.content.drag_logic = callback(rows_item_drag_function, widget, widget_count, grid)
            widget.current_grid_index = index
        end
    end

    local function ordered_row_names()
        local order_scene = state.scenegraphs_data.report_rows_order
        local grid = order_scene and order_scene.grids.report_rows_order
        if not grid then
            return nil
        end

        local rows = {}
        for i, widget in ipairs(grid.widgets) do
            rows[i] = widget.name
        end
        return rows
    end

    --Function that sets up the reports component
    local function setup()
        local scenegraph_name = "reports"
        scene.destroy_scenegraphs_for_transition_to(scenegraph_name)
        scene.destroy_scenegraph(scenegraph_name)
        reset_editor()

        local function error_message_change_function(content,style)
            if state.error_message then
                content.text = "error:\n\t"..display_error(state.error_message)
            else
                content.text = ""
            end
        end

        local loading_frames_delay = 2
        local loading_frame_counter = 0
        local function loading_icon_visibility_function(content)
            if not state.loading then
                loading_frame_counter = 0
                return false
            elseif loading_frame_counter < loading_frames_delay then
                loading_frame_counter = loading_frame_counter + 1
                return false
            end
            return true
        end

        local widget_templates = {
            reports_tab = {
                passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = mod:localize("mloc_reports"),
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "center",
                            offset = {0,0,0},
                            font_type = font_type,
                            font_size = font_size*2.5,
                            default_font_size = font_size*2.5,
                            text_color = gold_color,
                        },
                    },
                    {
                        pass_type = "rect",
                        style_id = "frame_t",
                        style = {
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            size = {state.sizes.header_tab[1],2},
                            color = terminal_green_color,
                            offset = {0,-1,0}
                        },
                    },
                    {   style_id = "frame_b",
                        pass_type = "rect",
                        style = {
                            vertical_alignment = "bottom",
                            horizontal_alignment = "center",
                            size = {state.sizes.header_tab[1],2},
                            color = terminal_green_color,
                            offset = {state.sizes.header_tab[1],1,0}
                        },
                    },
                    {
                        pass_type = "rect",
                        style_id = "frame_l",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "left",
                            size = {2, state.sizes.header_tab[2]},
                            color = terminal_green_color,
                            offset = {-1,0,0}
                        },
                    },
                    {
                        pass_type = "rect",
                        style_id = "frame_r",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "right",
                            size = {2, state.sizes.header_tab[2]},
                            color = terminal_green_color,
                            offset = {1,0,0}
                        },
                    },
                },
                scenegraph_id = "reports_tab"
            },
            sessions_tab = {
                passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = mod:localize("mloc_sessions"),
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "center",
                            offset = {0,0,0},
                            font_type = font_type,
                            default_font_size = font_size * 1.9,
                            font_size = font_size * 1.9,
                            text_color = font_color,
                        },
                        change_function = widget_tools.item_standard_change_function
                    },
                    {   style_id = "frame_t",
                        pass_type = "rect",
                        style = {
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            size = {state.sizes.header_tab[1],2},
                            color = terminal_green_color,
                            offset = {0,-1,0}
                        },
                    },
                    {   style_id = "frame_r",
                        pass_type = "rect",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "right",
                            size = {2, state.sizes.header_tab[2]-state.sizes.padding},
                            color = terminal_green_color,
                            offset = {1,0,0}
                        },
                    },
                    {   content_id = "hotspot",
                        style_id = "hotspot",
                        pass_type = "hotspot",
                        content = {
                            use_is_focused = true,
                        },
                        change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, show_sessions)
                    },
                },
                scenegraph_id = "sessions_tab"
            },
            report_title = {
                passes = {
                    {   content_id = "report_title_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_thin_detailed_02",
                        pass_type = "texture",
                        style_id = "report_title_frame",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = terminal_green_color,
                            offset = {0,0,0}
                        },
                        scenegraph_id = "report_title_inner"
                    },
                    {   content_id = "title",
                        value_id = "text",
                        value = "",
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {0,0,0},
                            font_type = font_type,
                            font_size = font_size*2,
                            default_font_size = font_size*2,
                            text_color = gold_color,
                        },
                    },
                    },
                    scenegraph_id = "report_title_item"
            },
            report_edit = {
                passes = {
                    {   content_id = "edit_icon",
                        value_id = "material_name",
                        value = "content/ui/materials/icons/mission_types/mission_type_07",
                        pass_type = "texture",
                        style_id = "edit_icon",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = gold_color,
                            offset = {0,0,0}
                        },
                        change_function = widget_tools.item_alpha_change_function
                    },
                    {   content_id = "hotspot",
                        style_id = "hotspot",
                        pass_type = "hotspot",
                        content = {
                            use_is_focused = true,
                        },
                        change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, function()state.load_edit = "edit" end)
                    },
                },
                scenegraph_id = "edit_button_inner"
            },
            reports_mask = {
                passes = {
                    {   style_id = "mask",
                        value_id = "material_name",
                        value = "content/ui/materials/offscreen_masks/ui_overlay_offscreen_vertical_blur",
                        pass_type = "texture",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = {255,255,255,255},
                            offset = {0,0,0},
                            size_addition = {20,5}
                        },
                    },
                },
                scenegraph_id = "reports_outer"
            },
            reports_frame = {
                passes = {
                    {   content_id = "reports_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_thin_detailed_02",
                        pass_type = "texture",
                        style_id = "reports_frame",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            offset = {0,0,0}
                        },
                    },
                },
                scenegraph_id = "reports_outer"
            },
            create_report = {
                passes = {
                    {   content_id = "create_report_icon_1",
                        pass_type = "rect",
                        style_id = "create_report_icon_1",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            offset = {0,-6,0},
                            size = {6,6}
                        },
                        change_function = widget_tools.item_standard_change_function,
                    },
                    {   content_id = "create_report_icon_2",
                        pass_type = "rect",
                        style_id = "create_report_icon_2",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            offset = {0,0,0},
                            size = {18,6}
                        },
                        change_function = widget_tools.item_standard_change_function,
                    },
                    {   content_id = "create_report_icon_3",
                        pass_type = "rect",
                        style_id = "create_report_icon_3",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            offset = {0,6,0},
                            size = {6,6}
                        },
                        change_function = widget_tools.item_standard_change_function,
                    },
                    {   content_id = "hotspot",
                        style_id = "hotspot",
                        pass_type = "hotspot",
                        content = {
                            use_is_focused = true,
                        },
                        change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, function()state.load_edit = "new" end)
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
                    {   value_id = "frame",
                        style_id = "frame",
                        pass_type = "texture",
                        value = "content/ui/materials/frames/line_light",
                        change_function = widget_tools.item_standard_change_function,
                        style = {
                            scale_to_material = true,
                            color = {0,0,0,0}
                        },
                    },
                },
                scenegraph_id = "create_report_inner",
            },
            reports_scrollbar = {
                passes = widget_tools.get_custom_scrollbar_template(),
                scenegraph_id = "reports_scrollbar"
            },
            loading_icon = {
                passes = {
                    {   style_id = "loading_icon",
                        value_id = "material_name",
                        value = "content/ui/materials/loading/loading_icon",
                        pass_type = "texture",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            offset = {0,-20,0},
                        },
                        visibility_function = loading_icon_visibility_function
                    },
                },
                scenegraph_id = "loading_icon"
            },
            error_message = {
                passes = {
                    {   style_id = "error_message",
                        value_id = "text",
                        value = "",
                        pass_type = "text",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {0,0,0},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = font_color,
                        },
                        change_function = error_message_change_function
                    },
                    },
                    scenegraph_id = "error_message"
            },
        }
        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

        if state.in_game then
            widgets_by_name.sessions_tab.visible = false
        end

        local function set_report_title(report_id)
            local report_name = state.user_reports[report_id].name
            local report_title_widget = widgets_by_name.report_title
            report_title_widget.content.title.text = report_name
            local max_width = state.scenegraphs_data.reports.scenegraph.report_title_item.size[1] - state.sizes.padding
            local title_font_size = widget_tools.adjusted_font_size(report_name, font_size*2, font_type, max_width)
            report_title_widget.style.title.font_size = title_font_size
        end

        local scenegraph = scene.generate_scenegraph(scenegraph_name, widgets, widgets_by_name)

        widget_tools.update_font_sizes(widgets, scenegraph_name)

        local function get_item_template()
            local item_template = {
                passes = {
                    {   content_id = "report_name",
                        value_id = "text",
                        value = "temp",
                        pass_type = "text",
                        style_id = "report_name",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {state.sizes.padding,0,2},
                            size_addition = {-1*state.sizes.padding,0},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = font_color,
                        },
                        change_function = widget_tools.item_standard_change_function,
                    },
                    {   content_id = "left_bar",
                        pass_type = "rect",
                        style_id = "left_bar",
                        style = {
                            color = font_color
                        },
                        change_function = widget_tools.item_standard_change_function,
                        scenegraph_id = "reports_item_left_bar"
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
                        change_function = widget_tools.item_gradient_standard_change_function,
                        style = {
                            scale_to_material = true,
                            color = {0,0,0,0},
                            offset = {0,0,-2},
                        },
                    },
                    {   value_id = "frame",
                        style_id = "frame",
                        pass_type = "texture",
                        value = "content/ui/materials/frames/frame_tile_2px",
                        change_function = widget_tools.item_standard_change_function,
                        style = {
                            scale_to_material = true,
                            color = {0,0,0,0}
                        },
                    },
                },
                scenegraph_id = "reports_item",
            }
            return item_template
        end

        local temp_user_reports_array = {}

        if next(state.user_reports) == nil then
            local edit_report_button_widget = widgets_by_name.report_edit
            edit_report_button_widget.visible = false
            local report_title_widget = widgets_by_name.report_title
            report_title_widget.visible = false
            state.loading = false
            return
        end

        for _, report_template in pairs(state.user_reports) do
            temp_user_reports_array[#temp_user_reports_array+1] = report_template
        end

        table.sort(temp_user_reports_array,function (v1,v2) return v1.name < v2.name end)

        local function select_report(widget_index, report_id)
            if report_id == state.selected_report_id then
                if not state.loading and not state.loaded_report then state.load_report = true end
                return
            end
            local grid = state.scenegraphs_data.reports.grids.reports.grid
            grid:select_grid_index(widget_index)
        end

        local function report_selected_callback(report_id)
            if report_id == state.selected_report_id then
                return
            end

            set_report_title(report_id)

            invalidate_report()
            state.selected_report_id = report_id

            setup_order()
            state.load_report = true
        end

        local widget_templates = {}
        local widget_lookup = {}

        for index, report_template in ipairs(temp_user_reports_array) do
            local item_template = get_item_template()
            local report_name = report_template.name
            local report_id = report_template.id
            item_template.name = report_id
            item_template.passes[1].value = report_name

            local select_report_callback = callback(select_report, index, report_id)
            item_template.passes[3].change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, select_report_callback)
            item_template.passes[3].content.selected_callback = callback(report_selected_callback, report_id)

            widget_templates[#widget_templates+1] = item_template
            widget_lookup[report_id] = index
            widget_lookup[index] = report_id
        end

        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

        for _, widget in ipairs(widgets) do
            widget.content.size = scenegraph.reports_item.size
        end

        widget_tools.update_font_sizes(widgets, scenegraph_name)

        state.renderers.offscreen_renderer_1.scenegraphs[scenegraph] = widgets

        local grid = scene.generate_grid(scenegraph_name, scenegraph_name, widgets, widgets_by_name, "reports_inner", "down", {0,state.sizes.padding_half}, "reports_scrollbar", "reports_pivot")

        local widget_index
        if state.selected_report_id then
            widget_index = widget_lookup[state.selected_report_id]
        else
            widget_index = 1
            state.selected_report_id = widget_lookup[1]
        end
        set_report_title(state.selected_report_id)
        local scroll_percentage = grid:get_scrollbar_percentage_by_index(widget_index)
        grid:select_grid_index(widget_index, scroll_percentage, true)
        setup_order()
        state.load_report = true
    end

    return {
        setup = setup,
        setup_order = setup_order,
        ordered_row_names = ordered_row_names,
    }
end

return { new = new }

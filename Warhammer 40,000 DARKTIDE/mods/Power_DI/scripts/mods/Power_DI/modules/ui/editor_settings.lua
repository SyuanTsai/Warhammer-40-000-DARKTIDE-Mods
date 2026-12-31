local mod = get_mod("Power_DI")

local function new(state, layout, widget_tools, scene, controls)
    local theme = layout.theme
    local font_size = theme.font_size
    local font_type = theme.font_type
    local font_color = theme.font_color
    local terminal_green_color = theme.terminal_green_color
    local gold_color = theme.gold_color
    local delete_color_background = theme.delete_color_background

    --Function that sets up the edit report settings component
    local function build(draft, delete_timer)
        local scenegraph_name = "edit_report_settings"
        scene.destroy_scenegraphs_for_transition_to(scenegraph_name)

        local edit_mode = draft.mode

        local edit_tab_title = edit_mode == "edit" and mod:localize("mloc_edit_report") or mod:localize("mloc_new_report")

        local function set_save_disabled(content, disabled)
            content.disabled = disabled
            content.hotspot.disabled = disabled
        end

        local function save_button_disabled_logic_function(pass, ui_renderer, ui_style, content, position, size)
            set_save_disabled(content, not draft.save_check)
        end

        local function delete_button_logic_function(pass, ui_renderer, ui_style, content, position, size)
            local hotspot = content.hotspot
            local on_pressed = hotspot.on_pressed
            local is_hover = hotspot.is_hover
            local left_hold = state.input_service:get("left_hold")
            local animation_time = 1
            local timer_background_style = ui_style.parent.timer_background
            local default_size_addition_x = timer_background_style.default_size_addition[1]

            if on_pressed then
                content.deleting_active = true
                delete_timer.remaining = animation_time
                timer_background_style.size_addition[1] = default_size_addition_x
                timer_background_style.visible = true
            end

            if content.deleting_active and is_hover and left_hold then
                if delete_timer.remaining <= 0 then
                    delete_timer.remaining = nil
                    content.is_active = false
                    draft.delete_report = true
                    return
                end

                local size_addition_multiplier = delete_timer.remaining /  animation_time
                timer_background_style.size_addition[1] = default_size_addition_x * size_addition_multiplier
            else
                delete_timer.remaining = nil
                content.deleting_active = nil
                timer_background_style.visible = false
            end
        end

        local widget_templates = {
            edit_tab = {
                 passes = {
                     {   content_id = "title",
                         value_id = "text",
                         value = edit_tab_title,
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
                 scenegraph_id = "edit_tab"
            },
            report_settings_frame = {
                passes = {
                    {   content_id = "report_settings_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_thin_detailed_02",
                        pass_type = "texture",
                        style_id = "report_settings_frame",
                        style = {
                            vertical_alignment = "top",
                            horizontal_alignment = "left",
                            color = terminal_green_color,
                            offset = {0,0,0},
                            size_addition = {0,0},
                        },
                    },
                },
                scenegraph_id = "report_settings_frame"
            },
            report_settings_title = {
                passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = mod:localize("mloc_report_settings"),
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
                    scenegraph_id = "report_settings_header_inner"
            },
            name_title = {
                passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = mod:localize("mloc_report_name"),
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {0,0,0},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                    },
                    },
                    scenegraph_id = "name_title"
            },
            name_input = {
                passes = controls.get_custom_text_input_template(),
                scenegraph_id = "name_input",
            },
            template_title = {
                passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = mod:localize("mloc_template_name"),
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {0,0,0},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                    },
                    },
                    scenegraph_id = "template_title"
            },
            dataset_title = {
                passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = mod:localize("mloc_dataset_name"),
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {0,0,0},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                    },
                    },
                    scenegraph_id = "dataset_title"
            },
            report_type_title = {
                passes = {
                    {   content_id = "title",
                        value_id = "text",
                        value = mod:localize("mloc_report_type_name"),
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            offset = {0,0,0},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = gold_color,
                        },
                    },
                    },
                    scenegraph_id = "report_type_title"
            },
            delete_button = {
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
                        value = mod:localize("mloc_delete_report"),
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
                    {   value_id = "timer_background",
                        style_id = "timer_background",
                        pass_type = "rect",
                        style = {
                            color = delete_color_background,
                            offset = {0,0,-1},
                            size_addition = {-1*layout.block_size(state.sizes.workspace_inner, 4, 1, 1)[1],0},
                            default_size_addition = {-1*layout.block_size(state.sizes.workspace_inner, 4, 1, 1)[1],0},
                            visible = false
                        },
                    },
                    {   value_id = "delete_button_logic",
                        pass_type = "logic",
                        value = delete_button_logic_function,
                    },
                },
                scenegraph_id = "delete_row"
            },
            exit_button = {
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
                        value = mod:localize("mloc_exit_without_saving"),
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
                        change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, function()draft.exit = true end)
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
                scenegraph_id = "exit_row"
            },
            save_button = {
                passes = widget_tools.framed_button_passes(mod:localize("mloc_save_and_exit"), function()
                    draft.save_report = true
                end),
                scenegraph_id = "save_row",
            },
        }
        local save_passes = widget_templates.save_button.passes
        save_passes[#save_passes + 1] = {
            value_id = "disabled_logic", pass_type = "logic", value = save_button_disabled_logic_function,
        }
        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

        if edit_mode == "new" then
            local delete_button_widget = widgets_by_name.delete_button
            delete_button_widget.visible = false
            local frame_widget = widgets_by_name.report_settings_frame
            frame_widget.style.report_settings_frame.size_addition[2] = state.sizes.header_3_height + state.sizes.padding_half
        end

        set_save_disabled(widgets_by_name.save_button.content, true)

        local select_text = mod:localize("mloc_select")
        local template_dropdown_callback_function = function(option_id)
            local scenegraph_settings = state.scenegraphs_data.edit_report_settings
            local widgets_by_name = scenegraph_settings.widgets_by_name
            local template_dropdown_widget = widgets_by_name.template_input
            local dataset_dropdown_widget = widgets_by_name.dataset_input
            local report_type_dropdown_widget = widgets_by_name.report_type_input

            local dataset_content = dataset_dropdown_widget.content
            local report_type_content = report_type_dropdown_widget.content

            if option_id == 1 then
                dataset_content.selected_index = nil
                dataset_content.disabled = false
                dataset_content.value_text = select_text

                report_type_content.selected_index = nil
                report_type_content.disabled = false
                report_type_content.value_text = select_text

                draft.setting_changed = true

                return
            end

            local report_template = state.PDI.report_manager.get_report_template(option_id)
            local dataset_name =  report_template.dataset_name
            local report_type = "mloc_report_type_pivot_table"

            local dataset_options_by_id = dataset_content.options_by_id
            local dataset_option = dataset_options_by_id[dataset_name]
            local dataset_option_index = dataset_option.index
            dataset_content.selected_index = dataset_option_index
            dataset_content.disabled = true


            local report_type_options_by_id = report_type_content.options_by_id
            local report_type_option = report_type_options_by_id[report_type]
            local report_type_option_index = report_type_option.index
            report_type_content.selected_index = report_type_option_index
            report_type_content.disabled = true


            draft.setting_changed = true

        end
        local function settings_changed()
            draft.setting_changed = true
        end

        scene.generate_scenegraph(scenegraph_name, widgets, widgets_by_name)

        widget_tools.update_font_sizes(widgets, scenegraph_name)

        local template_options = controls.get_dropdown_options("templates")
        controls.generate_dropdown_widget(scenegraph_name, "template_input", template_options, 6, template_dropdown_callback_function, select_text, true)

        local dataset_options = controls.get_dropdown_options("datasets")
        controls.generate_dropdown_widget(scenegraph_name, "dataset_input", dataset_options, 5, settings_changed, select_text, true)

        local report_type_options = controls.get_dropdown_options("report_types")
        controls.generate_dropdown_widget(scenegraph_name, "report_type_input", report_type_options, 5, settings_changed, select_text, true)
    end

    return build
end

return { new = new }

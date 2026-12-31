local mod = get_mod("Power_DI")
local UIAnimation = require("scripts/managers/ui/ui_animation")

local function new(state, layout, widget_tools, scene, toggle_view)
    local theme = layout.theme
    local font_type = theme.font_type
    local font_color = theme.font_color
    local terminal_green_color = theme.terminal_green_color
    local gold_color = theme.gold_color

    --Function that sets up the main window
    local function setup_main_window()

        local widget_templates = {
            main_window = {
                passes = {
                    {   pass_type = "rect",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = {255,0,10,0,},
                            size = state.sizes.main_view,
                            offset = {0,0,-10}
                        }
                    },
                    {   content_id = "animated_line",
                        value_id = "material_name",
                        value = "content/ui/materials/background/blurred_rectangle",
                        pass_type = "texture",
                        style_id = "animated_line",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = {150,50,75,50},
                            size = {state.sizes.main_view[1], 20},
                            offset = {0,0,-9}
                        },
                    },
                    {   conten_id = "skull_icon",
                        value_id = "material_name",
                        value = "content/ui/vector_textures/symbols/cog_skull_01",
                        pass_type = "slug_icon",
                        style_id = "skull_icon",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            size = {state.sizes.workspace_outer[2],state.sizes.workspace_outer[2]},
                            offset = {0,0,-6},
                            color = {75,0,0,0}
                        },
                        scenegraph_id = "main_workspace_inner"
                    },
                    {   content_id = "terminal",
                        value_id = "material_name",
                        value = "content/ui/materials/backgrounds/terminal_basic",
                        pass_type = "texture",
                        style_id = "terminal",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            scale_to_material = true,
                            color = {100,49,56,49},
                            size = state.sizes.main_view,
                            size_addition = {25,25},
                            offset = {0,0,-7}
                        },
                    },
                    {   content_id = "glow",
                        value_id = "material_name",
                        value = "content/ui/materials/effects/terminal_header_glow",
                        pass_type = "texture",
                        style_id = "glow",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = {150,50,75,50},
                            size = {state.sizes.main_view[1]*0.75,state.sizes.main_view[2]},
                            offset = {0,(state.sizes.header_1[2]*0.5)-(state.sizes.main_footer[2]*0.5),-8}
                        },
                    },
                    {   content_id = "terminal_noise",
                        value_id = "material_name",
                        value = "content/ui/materials/buttons/background_selected_edge",
                        pass_type = "texture",
                        style_id = "terminal_noise",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            scale_to_material = true,
                            color = {100,15,25,15},
                            size = state.sizes.main_view,
                            offset = {0,0,10}
                        },
                    },
                    {   content_id = "frame_upper",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/premium_store/tabs",
                        pass_type = "texture",
                        style_id = "frame_upper",
                        style = {
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            size = {state.sizes.header_1[1]+10, state.sizes.header_1[2]*1.2 - state.sizes.padding},
                            offset = {0,-5,19}
                        },
                    },
                    {   content_id = "frame_lower",
                        value_id = "material_name",
                        value = "content/ui/materials/dividers/horizontal_frame_big_lower",
                        pass_type = "texture",
                        style_id = "frame_lower",
                        style = {
                            vertical_alignment = "bottom",
                            horizontal_alignment = "center",
                            size = {state.sizes.main_view[1]+5, 40},
                            offset = {0,20,11}
                        }
                    },
                    {   content_id = "frame_lower_skull",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/premium_store/currency_lower",
                        pass_type = "texture",
                        style_id = "frame_lower_skull",
                        style = {
                            vertical_alignment = "bottom",
                            horizontal_alignment = "center",
                            size = {200, 50},
                            offset = {0,50,20}
                        },
                    },
                    {   content_id = "title",
                        value_id = "text",
                        value = "Power DI",
                        pass_type = "text",
                        style_id = "title",
                        style = {
                            size = state.sizes.header_1,
                            material = "content/ui/materials/font_gradients/slug_font_gradient_gold",
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "center",
                            offset = {0,-0.5*state.sizes.padding,20},
                            font_type = "machine_medium",
                            default_font_size = 80,
                            font_size = 80,
                            text_color = {255,255,255,255},
                        },
                    },
                    {   content_id = "text_mask",
                        pass_type = "rect",
                        style_id = "text_mask",
                        style = {
                            color = {200,15,25,15},
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            size = {state.sizes.header_1[1]*0.14,state.sizes.header_1[2]*0.6},
                            offset = {0,state.sizes.header_1[2]*0.2,19}
                        },
                    },
                    {   content_id = "header_numbers",
                        value_id = "material_name",
                        value = "content/ui/materials/hud/backgrounds/objective_update_effect",
                        pass_type = "texture",
                        style_id = "header_numbers",
                        style = {
                            color = Color.terminal_text_body(175, true),
                            scale_to_material = true,
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            size = {state.sizes.header_1[1]*0.8,state.sizes.header_1[2]},
                            offset = {0,-0.5*state.sizes.padding,1}
                        },
                    },
                    {   content_id = "version",
                        value_id = "text",
                        value = "v"..mod.version,
                        pass_type = "text",
                        style_id = "version",
                        style = {
                            text_vertical_alignment = "bottom",
                            text_horizontal_alignment = "center",
                            offset = {0,0,20},
                            font_type = font_type,
                            font_size = 16,
                            default_font_size = 16,
                            text_color = font_color,
                        },
                    },
                    {   content_id = "exit_icon",
                        value_id = "material_name",
                        value = "content/ui/materials/icons/system/settings/category_interface",
                        pass_type = "texture",
                        style_id = "exit_icon",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            offset = {0,0,0},
                            color = gold_color,
                        },
                        change_function = widget_tools.item_alpha_change_function,
                        scenegraph_id = "exit_inner",
                    },
                    {   content_id = "hotspot",
                        style_id = "hotspot",
                        pass_type = "hotspot",
                        content = {
                            use_is_focused = true,
                        },
                        change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, toggle_view),
                        scenegraph_id = "exit_inner",
                    },
                    {   style_id = "frame_b",
                        pass_type = "rect",
                        style = {
                            vertical_alignment = "bottom",
                            horizontal_alignment = "center",
                            size = {state.sizes.workspace_middle[1],2},
                            color = terminal_green_color,
                            offset = {0,1,0}
                        },
                        scenegraph_id = "main_workspace_middle"
                    },
                    {   style_id = "frame_t",
                        pass_type = "rect",
                        style = {
                            vertical_alignment = "top",
                            horizontal_alignment = "right",
                            size = {state.sizes.workspace_middle[1] - (2*state.sizes.header_tab[1]),2},
                            color = terminal_green_color,
                            offset = {0,-1,0}
                        },
                        scenegraph_id = "main_workspace_middle"
                    },
                    {   style_id = "frame_l",
                        pass_type = "rect",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "left",
                            size = {2, state.sizes.workspace_middle[2]},
                            color = terminal_green_color,
                            offset = {-1,0,0}
                        },
                        scenegraph_id = "main_workspace_middle"
                    },
                    {   style_id = "frame_r",
                        pass_type = "rect",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "right",
                            size = {2, state.sizes.workspace_middle[2]},
                            color = terminal_green_color,
                            offset = {1,0,0}
                        },
                        scenegraph_id = "main_workspace_middle"
                    },
                },
                scenegraph_id = "main_window",
            },
        }
        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

        local scenegraph_name = "main_window"
        local scenegraph = scene.generate_scenegraph(scenegraph_name, widgets, widgets_by_name)

        local function set_main_view_animations()
            local widget = state.scenegraphs_data.main_window.widgets_by_name.main_window
            widget.animations = {}
            local animation_time = 5
            local wait_time = 5
            local total_time = animation_time + wait_time
            local min_height = 20
            local max_height = 40
            local max_height_factor = min_height/max_height

            --Vertical scroll animation--
            local animation_type = UIAnimation.update_function_by_time
            local target = widget.style.animated_line.offset
            local target_index = 2
            local from = -0.5 * state.sizes.main_view[2] + (min_height*0.5)
            local to = 0.5 * state.sizes.main_view[2] - (min_height*0.5)

            local vertical_scroll_func = function(time)
                local modulus = time % total_time

                if modulus < wait_time then
                    return 0
                else
                    local lerp = math.auto_lerp(wait_time, total_time, 0, 1, modulus)
                    return lerp
                end
            end
            local animation = UIAnimation.init(animation_type, target, target_index, from, to, math.huge, vertical_scroll_func)
            widget.animations[animation] = true

            --Height animation--
            local animation_type = UIAnimation.update_function_by_time
            local target = widget.style.animated_line.size
            local target_index = 2
            local from = 0
            local to = max_height

            local height_func = function(time)
                local modulus = time % total_time
                if modulus < wait_time then
                    return 0
                else
                    local lerp = math.auto_lerp(wait_time, total_time, 0, math.pi, modulus)
                    lerp = math.auto_lerp(0, 1, max_height_factor, 1, math.sin(lerp))
                    return lerp
                end
            end
            local animation = UIAnimation.init(animation_type, target, target_index, from, to, math.huge, height_func)
            widget.animations[animation] = true

            --Brightness animation--
            local animation_type = UIAnimation.update_function_by_time
            local target = widget.style.animated_line.color
            local target_index = 1
            local from = 0
            local to = 175

            local brightness_func = function(time)
                local modulus = time % total_time
                if modulus < wait_time then
                    return 0
                else
                    local lerp = math.auto_lerp(wait_time, total_time, 0, 1, modulus)
                    lerp = math.auto_lerp(0, 1, max_height_factor, 1, math.sin(math.pi*lerp))
                    return lerp
                end
            end
            local animation = UIAnimation.init(animation_type, target, target_index, from, to, math.huge, brightness_func)
            widget.animations[animation] = true
        end

        set_main_view_animations()
    end

    return setup_main_window
end

return { new = new }

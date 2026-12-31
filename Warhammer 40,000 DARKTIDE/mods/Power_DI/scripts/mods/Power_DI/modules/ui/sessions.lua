local UISoundEvents = require("scripts/settings/ui/ui_sound_events")
local mod = get_mod("Power_DI")
local circumstance_templates = require("scripts/settings/circumstance/circumstance_templates")
local DangerSettings = require("scripts/settings/difficulty/danger_settings")
local danger_levels = DangerSettings.danger_levels

 local function new(state, layout, widget_tools, scene, show_reports, select_session, submit)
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

    local session_discard_widget, session_discard_remaining
    local favourites_only, selecting, selected, confirmation = false, false, {}, nil
    local refresh_pending = false

    local function rebuild()
        -- Hotspot callbacks run inside renderer iteration. Rebuild on update.
        refresh_pending = true
    end

     local function selected_ids()
         local ids = {}
         for _, id in ipairs(state.PDI.data.save_data.sessions_index) do
             if selected[id] then ids[#ids + 1] = id end
         end
         return ids
     end

     local function request_action(kind, ids, favourite, confirm)
         if state.deletion_pending or confirmation then return end
         local plan, err = state.PDI.session_manager.plan_session_action(kind, ids, favourite)
         if not plan then
             state.error_message = err
             mod:error("Power DI could not prepare a history action: %s", tostring(err))
             mod:notify(mod:localize("mloc_history_action_failed"))
             return
         end
         if confirm or #plan.victims > 0 then
             confirmation = plan
             rebuild()
         else
             submit(plan)
         end
     end

     local function reset()
         favourites_only, selecting, selected, confirmation, refresh_pending = false, false, {}, nil, false
         if session_discard_widget then
             session_discard_widget.content.deleting_active = nil
             session_discard_widget.style.timer_background.visible = false
             session_discard_widget, session_discard_remaining = nil, nil
         end
     end

     local function back()
         if confirmation then
             confirmation = nil
             rebuild()
             return true
         elseif selecting then
             selecting, selected = false, {}
             rebuild()
             return true
         end
         return false
     end

    local function cancel_session_discard()
        if session_discard_widget then
            session_discard_widget.content.deleting_active = nil
            session_discard_widget.style.timer_background.visible = false
            session_discard_widget, session_discard_remaining = nil, nil
        end
    end

    local function is_session_card_hovered(widget)
        local hotspot = widget.content.hotspot
        local favourite = widget.content.history_marker_hotspot
        return widget.visible and hotspot.is_hover and hotspot.cursor_hover
            and not (favourite and favourite.cursor_hover)
    end

    local function cursor_in_viewport(scene_data)
        local cursor = state.input_service:get("cursor")
        if not cursor then return false end

        local viewport = scene_data.scenegraph.workspace_inner
        local origin, size = viewport.world_position, viewport.size
        local inverse_scale = state.render_settings.inverse_scale
        local x, y = cursor[1] * inverse_scale, cursor[2] * inverse_scale
        return x >= origin[1] and x <= origin[1] + size[1]
            and y >= origin[2] and y <= origin[2] + size[2]
    end

    local function clipped_card_hotspot(change_function)
        return function(hotspot, style)
            -- The offscreen mask clips rendering, not the native hotspot's cursor hit test.
            if hotspot.cursor_hover and (hotspot.on_pressed or hotspot.last_frame_press_active)
                and not cursor_in_viewport(state.scenegraphs_data.sessions) then
                hotspot.last_frame_press_active = nil
                return
            end
            change_function(hotspot, style)
        end
    end

     local function after_draw(scene_data)
         if state.delete_session or state.deletion_pending or selecting or confirmation then
             cancel_session_discard()
             return
         end

        local pressed = state.input_service:get("hotkey_item_discard_pressed")
        local held = state.input_service:get("hotkey_item_discard")
        if not held then
            cancel_session_discard()
            return
        end
        if not pressed and not session_discard_widget then
            return
        end

        if not cursor_in_viewport(scene_data) then
            cancel_session_discard()
            return
        end

        if pressed then
            cancel_session_discard()
            for _, widget in ipairs(scene_data.grids.sessions.widgets) do
                if is_session_card_hovered(widget) then
                    session_discard_widget, session_discard_remaining = widget, 1
                    widget.content.deleting_active = true
                    local timer = widget.style.timer_background
                    timer.size_addition[1] = timer.default_size_addition[1]
                    timer.visible = true
                    return
                end
            end
            return
        end

        local widget = session_discard_widget
        if not is_session_card_hovered(widget) then
            cancel_session_discard()
        elseif session_discard_remaining <= 0 then
            state.delete_session = {id = widget.name, position = widget.content.current_grid_index}
            cancel_session_discard()
        else
            local timer = widget.style.timer_background
            timer.size_addition[1] = timer.default_size_addition[1] * session_discard_remaining
        end
    end

    local function tick(dt)
        if session_discard_widget then
            session_discard_remaining = session_discard_remaining - dt
        end
    end

    local function discard_pending()
        return session_discard_widget ~= nil
    end

    local mission_category_labels = {
        story = "loc_player_journey_campaign",
        maelstrom = "loc_mission_board_maelstrom_header",
        event = "loc_mission_board_mission_category_event",
        horde = "loc_horde_title",
    }

    local function match_danger(challenge, resistance)
        for _, danger in ipairs(danger_levels) do
            if challenge == danger.challenge and (resistance == nil or resistance == danger.resistance) then
                return danger
            end
        end
    end

    local function session_danger(session)
        local mission_data = session.mission_data
        if mission_data and mission_data.category == "auric" then
            return DangerSettings.danger_levels_by_name.auric
        end
        local danger = session.resistance ~= nil and match_danger(session.difficulty, session.resistance)
        if danger then return danger end
        if mission_data and mission_data.resistance ~= nil then
            return match_danger(mission_data.challenge, mission_data.resistance)
        end
    end

    local function session_category(session, fallback, danger)
        local mission_data = session.mission_data
        local category = mission_data and mission_data.category
        if category == "auric" then
            return mod:localize("mloc_session_auric")
        end
        local category_label = mission_category_labels[category]
        if category_label then
            return Localize(category_label)
        end
        if type(category) == "string" and category ~= "" and category ~= "undefined"
            and category ~= "common" and category ~= "standard" then
            return state.localize(category)
        end

        if danger then
            return mod:localize(danger.is_auric and "mloc_session_auric" or "mloc_session_standard")
        end
        if category == "common" or category == "standard" then
            return mod:localize("mloc_session_standard")
        end
        return fallback
    end

    local function session_details_text(session, danger)
        local n_a = mod:localize("mloc_n_a")
        local start_time, end_time = session.start_time, session.end_time
        local has_start = type(start_time) == "number"
        local duration = n_a
        if has_start and type(end_time) == "number" and end_time >= start_time then
            local elapsed = math.floor(end_time - start_time)
            duration = string.format("%02d:%02d:%02d", math.floor(elapsed / 3600), math.floor(elapsed / 60) % 60, elapsed % 60)
        end
        local outcomes = {won = "mloc_session_won", lost = "mloc_session_lost"}
        local outcome = outcomes[session.outcome] or outcomes[session.status]

        return table.concat({
            mod:localize("mloc_session_category") .. session_category(session, n_a, danger),
            mod:localize("mloc_session_date") .. (has_start and os.date(state.date_format, start_time) or n_a),
            mod:localize("mloc_session_start_time") .. (has_start and os.date("%X", start_time) or n_a),
            mod:localize("mloc_session_duration") .. duration,
            mod:localize("mloc_session_outcome") .. (outcome and mod:localize(outcome) or n_a),
            mod:localize("mloc_session_resumed") .. (session.resumed == nil and n_a
                or mod:localize(session.resumed and "mloc_true" or "mloc_false")),
        }, "\n")
    end

     --Function that sets up the sessions component
    local function setup()
        refresh_pending = false
        local scenegraph_name = "sessions"
        scene.destroy_scenegraphs_for_transition_to(scenegraph_name)
        scene.destroy_scenegraph(scenegraph_name)
         local sessions_index = state.PDI.data.save_data.sessions_index
         local sessions_data = state.PDI.data.save_data.sessions
         local victims
         if confirmation then
             victims = {}
             for _, id in ipairs(confirmation.victims) do victims[id] = true end
         end
         for id in pairs(selected) do
             if not sessions_data[id] or (favourites_only and not sessions_data[id].favourite) then
                 selected[id] = nil
             end
         end

        local function report_type_logic_function(pass, ui_renderer, ui_style, content, position, size)
            if state.active_scenegraph ~= "sessions" then
                return
            end
            local hotspot = content.hotspot
            local is_hover = hotspot.is_hover
            state.focussed_hotspot = is_hover and hotspot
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
                            font_size = font_size * 2,
                            default_font_size = font_size * 2,
                            text_color = font_color,
                        },
                        change_function = widget_tools.item_standard_change_function
                    },
                    {
                        pass_type = "rect",
                        style_id = "frame_t",
                        style = {
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            size = {state.sizes.header_tab[1]-state.sizes.padding,2},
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
                            offset = {-0.5*state.sizes.padding,1,0}
                        },
                    },
                    {   style_id = "frame_l",
                        pass_type = "rect",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "left",
                            size = {2, state.sizes.header_tab[2] - state.sizes.padding},
                            color = terminal_green_color,
                            offset = {-1,0,0}
                        },
                    },
                    {   content_id = "hotspot",
                        style_id = "hotspot",
                        pass_type = "hotspot",
                        content = {
                            use_is_focused = true,
                            test = true
                        },
                        change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, show_reports)
                    },
                    {
                        value_id = "report_tab_logic",
                        pass_type  = "logic",
                        value = report_type_logic_function
                    }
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
                            default_font_size = font_size * 2.5,
                            font_size = font_size * 2.5,
                            text_color = gold_color,
                        },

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
                    {   style_id = "frame_r",
                        pass_type = "rect",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "right",
                            size = {2, state.sizes.header_tab[2]},
                            color = terminal_green_color,
                            offset = {1,0,0}
                        },
                    },
                },
                scenegraph_id = "sessions_tab"
            },
            sessions_mask = {
                passes = {
                    {   style_id = "mask",
                        value_id = "material_name",
                        value = "content/ui/materials/offscreen_masks/ui_overlay_offscreen_straight_blur_viewport_2",
                        pass_type = "texture",
                        scenegraph_id = "workspace_inner",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = {255,255,255,255},
                            offset = {0,0,0},
                            size_addition = {0,0}
                        },
                        {   content_id = "frame",
                            value_id = "material_name",
                            value = "content/ui/materials/frames/line_thin_detailed_02",
                            pass_type = "texture",
                            style_id = "frame",
                            style = {
                                vertical_alignment = "center",
                                horizontal_alignment = "center",
                                color = font_color,
                                offset = {0,0,0}
                            },
                        },
                    },
                },
                scenegraph_id = "workspace_outer"
            },
            sessions_scrollbar = {
                passes = widget_tools.get_custom_scrollbar_template(),
                scenegraph_id = "sessions_scrollbar"
            }
        }
         local checked_count = selecting and #selected_ids() or 0
         local function label_width(text)
             return math.ceil(widget_tools.get_text_size(text, font_size, font_type)) + 2 * state.sizes.padding
         end
         local function toggle_checked(id)
             if selected[id] then
                 selected[id] = nil
                 checked_count = checked_count - 1
             else
                 selected[id] = true
                 checked_count = checked_count + 1
             end
             local data = state.scenegraphs_data.sessions
             local card = data.grids.sessions.widgets_by_name[id]
             card.style.history_checkmark.visible = selected[id] == true
             data.widgets_by_name.history_selection_count.content.title.text =
                 mod:localize("mloc_history_selected", checked_count)
         end

         local toolbar_x = 0
         local function toolbar_button(name, label, action, fixed_width)
             local width = fixed_width or (action and 150 or label_width(label))
             local x = toolbar_x
             toolbar_x = x + width + state.sizes.padding_half
             local size = {width}
             local passes = widget_tools.framed_button_passes(label, action, {
                 horizontal_alignment = "left", size = size, offset = {x, 0, 20},
             })
             if not action then
                 passes[#passes + 1] = {
                     pass_type = "texture", style_id = "label_frame",
                     value = "content/ui/materials/frames/line_thin_detailed_02",
                     style = {horizontal_alignment = "left", vertical_alignment = "center",
                         size = size, offset = {x, 0, 20}, color = terminal_green_color},
                 }
             end
             widget_templates[name] = {scenegraph_id = "sessions_toolbar", passes = passes}
         end

         local regular, favourites, limit = state.PDI.session_manager.session_summary()
         if confirmation then
             local plan = confirmation
             local message = mod:localize("mloc_history_confirm_detail", #plan.victims, plan.favourite_count)
             toolbar_button("history_confirm_detail", message)
             toolbar_button("history_cancel", mod:localize("mloc_history_cancel"), function()
                 if confirmation == plan then confirmation = nil; rebuild() end
             end)
             toolbar_button("history_confirm", mod:localize("mloc_history_confirm"), function()
                 if confirmation == plan and not state.deletion_pending then
                     confirmation = nil
                     selecting, selected = false, {}
                     submit(plan)
                     rebuild()
                 end
             end)
         else
             toolbar_button("history_filter", mod:localize(favourites_only and "mloc_history_favourites" or "mloc_history_all"), function()
                 favourites_only = not favourites_only
                 selected = {}
                 rebuild()
             end)
             toolbar_button("history_select", mod:localize(selecting and "mloc_history_done" or "mloc_history_select"), function()
                 selecting, selected = not selecting, {}
                 cancel_session_discard()
                 rebuild()
             end)
             if selecting then
                 toolbar_button("history_selection_count", mod:localize("mloc_history_selected", checked_count), nil, 150)
                 toolbar_button("history_favourite", mod:localize("mloc_history_favourite"), function()
                     if checked_count > 0 then request_action("favourite", selected_ids(), true, false) end
                 end)
                 toolbar_button("history_unfavourite", mod:localize("mloc_history_unfavourite"), function()
                     if checked_count > 0 then request_action("favourite", selected_ids(), false, false) end
                 end)
                 toolbar_button("history_delete", mod:localize("mloc_history_delete"), function()
                     if checked_count > 0 then request_action("delete", selected_ids(), nil, true) end
                 end)
             else
                 local total = #sessions_index
                 local usage = limit and mod:localize("mloc_history_usage_limited", total, favourites, regular, limit)
                     or mod:localize("mloc_history_usage", total, favourites)
                 toolbar_button("history_usage", usage)
                 if limit and regular > limit then
                     toolbar_button("history_cleanup", mod:localize("mloc_history_cleanup"), function()
                         request_action("cleanup", nil, nil, true)
                     end)
                 end
             end
         end
        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

        local scenegraph = scene.generate_scenegraph(scenegraph_name, widgets, widgets_by_name)

        widget_tools.update_font_sizes(widgets, scenegraph_name)

        local item_size = layout.block_size(state.sizes.workspace_inner, 6,2,1,state.sizes.scrollbar_width,state.sizes.header_2_height)

        local function delete_session_terminal_green_change_function (content, style)
            local content = content.parent or content
            local default_font_size = style.default_font_size
            local deleting_active = content.deleting_active

            if deleting_active then
                style.color = delete_color
                style.text_color = delete_color
                style.font_size = default_font_size
            else
                style.color = terminal_green_color
                style.text_color = font_color
                style.font_size = default_font_size
            end
        end

         local session_item_size = scenegraph.sessions_item_inner.size
         local title_height = scenegraph.sessions_item_header.size[2]
         local marker_inset = state.sizes.padding
         local marker_top = title_height + state.sizes.padding_half
         local marker_size = 30

        local function get_item_template(session)
            local danger = session_danger(session)
            local mission_data = session.mission_data
            -- Legacy archives can lack resistance. Use the standard tier for that challenge,
            -- like the mission board; in particular, challenge 5 alone does not imply Auric.
            local tier = danger or match_danger(session.difficulty)
                or (mission_data and match_danger(mission_data.challenge))
            local difficulty = tier and tier.index or 0
            local item_template = {
                passes = {
                    {   value_id = "location_image",
                        style_id = "location_image",
                        pass_type = "texture",
                        value = "content/ui/materials/mission_board/texture_with_grid_effect",
                        scenegraph_id = "sessions_item_location",
                        style = {
                            material_values = {
                                texture_map = "content/ui/textures/missions/cm_habs_big",
                            },
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = {255,255,255,255},
                            offset = {0,0,0},
                        },
                    },
                    {   content_id = "frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_light",
                        pass_type = "texture",
                        style_id = "frame",
                        style = {
                            scale_to_material = true,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            offset = {0,0,3}
                        },
                        change_function = widget_tools.item_standard_change_function
                    },
                    {   content_id = "header_background",
                        pass_type = "rect",
                        style_id = "header_background",
                        scenegraph_id = "sessions_item_header",
                        style = {
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = {200,0,0,0},
                            offset = {0,0,1},
                        },
                    },
                    {   content_id = "header_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_light",
                        scenegraph_id = "sessions_item_header",
                        pass_type = "texture",
                        style_id = "header_frame",
                        style = {
                            scale_to_material = true,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            offset = {0,0,3},
                        },
                        change_function = widget_tools.item_standard_change_function
                    },
                    {   content_id = "header_title",
                        value_id = "text",
                        value = "temp",
                        pass_type = "text",
                        style_id = "header_title",
                        scenegraph_id = "sessions_item_header",
                        style = {
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "center",
                            offset = {0,0,2},
                            font_type = font_type,
                            font_size = font_size,
                            default_font_size = font_size,
                            text_color = font_color,
                            fit_hover = true,
                        },
                        change_function = widget_tools.item_standard_change_function
                    },
                    {   content_id = "circumstance_background",
                        pass_type = "rect",
                        style_id = "circumstance_background",
                        style = {
                            visible = false,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = {200,0,0,0},
                            offset = {0,0,1},
                        },
                        scenegraph_id = "sessions_item_circumstance",
                    },
                    {   content_id = "circumstance_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_light",
                        pass_type = "texture",
                        style_id = "circumstance_frame",
                        style = {
                            visible = false,
                            scale_to_material = true,
                            vertical_alignment = "top",
                            horizontal_alignment = "center",
                            color = circumstance_color,
                            offset = {0,0,3},
                        },
                        scenegraph_id = "sessions_item_circumstance",
                    },
                    {   content_id = "circumstance_frame_left",
                        pass_type = "rect",
                        style_id = "circumstance_frame_left",
                        style = {
                            visible = false,
                            vertical_alignment = "top",
                            horizontal_alignment = "left",
                            color = circumstance_color,
                            offset = {0,0,3},
                        },
                        scenegraph_id = "sessions_item_circumstance_left_bar"
                    },
                    {   content_id = "circumstance_title",
                        value_id = "text",
                        value = "temp",
                        pass_type = "text",
                        style_id = "circumstance_title",
                        style = {
                            visible = false,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "left",
                            font_type = font_type,
                            font_size = font_size*0.75,
                            default_font_size = font_size*0.75,
                            text_color = circumstance_color,
                            offset = {0,0,2},
                        },
                        scenegraph_id = "sessions_item_circumstance_title"
                    },
                    {   content_id = "circumstance_icon",
                        value_id = "material_name",
                        value = "content/ui/materials/icons/circumstances/more_resistance_01",
                        pass_type = "texture",
                        style_id = "circumstance_icon",
                        style = {
                            visible = false,
                            scale_to_material = true,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = circumstance_color,
                            offset = {0,0,2},
                            size_addition = {-10,-10}
                        },
                        scenegraph_id = "sessions_item_circumstance_icon"
                    },
                    {   content_id = "difficulty_icon",
                        value_id = "material_name",
                        value = "content/ui/materials/icons/generic/danger",
                        pass_type = "texture",
                        style_id = "difficulty_icon",
                        style = {
                            scale_to_material = true,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            size_addition = {-10,-10}
                        },
                        change_function = delete_session_terminal_green_change_function,
                        scenegraph_id = "sessions_item_difficulty_icon"
                    },
                    {   content_id = "difficulty_bar_1",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_light",
                        pass_type = difficulty >= 1 and "rect" or "texture",
                        style_id = "difficulty_bar_1",
                        style = {
                            scale_to_material = true,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            size_addition = {0,-10}
                        },
                        change_function = delete_session_terminal_green_change_function,
                        scenegraph_id = "sessions_item_difficulty_bar"
                    },
                    {   content_id = "difficulty_bar_2",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_light",
                        pass_type = difficulty >= 2 and "rect" or "texture",
                        style_id = "difficulty_bar_2",
                        style = {
                            scale_to_material = true,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            size_addition = {0,-10},
                            offset = {20,0}
                        },
                        change_function = delete_session_terminal_green_change_function,
                        scenegraph_id = "sessions_item_difficulty_bar"
                    },
                    {   content_id = "difficulty_bar_3",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_light",
                        pass_type = difficulty >= 3 and "rect" or "texture",
                        style_id = "difficulty_bar_3",
                        style = {
                            scale_to_material = true,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            size_addition = {0,-10},
                            offset = {40,0}
                        },
                        change_function = delete_session_terminal_green_change_function,
                        scenegraph_id = "sessions_item_difficulty_bar"
                    },
                    {   content_id = "difficulty_bar_4",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_light",
                        pass_type = difficulty >= 4 and "rect" or "texture",
                        style_id = "difficulty_bar_4",
                        style = {
                            scale_to_material = true,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            size_addition = {0,-10},
                            offset = {60,0}
                        },
                        change_function = delete_session_terminal_green_change_function,
                        scenegraph_id = "sessions_item_difficulty_bar"
                    },
                    {   content_id = "difficulty_bar_5",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_light",
                        pass_type = difficulty >= 5 and "rect" or "texture",
                        style_id = "difficulty_bar_5",
                        style = {
                            scale_to_material = true,
                            vertical_alignment = "center",
                            horizontal_alignment = "center",
                            color = font_color,
                            size_addition = {0,-10},
                            offset = {80,0}
                        },
                        change_function = delete_session_terminal_green_change_function,
                        scenegraph_id = "sessions_item_difficulty_bar"
                    },
                    {   content_id = "session_info",
                        value_id = "text",
                        value = session_details_text(session, danger),
                        pass_type = "text",
                        style_id = "session_info",
                        style = {
                            text_vertical_alignment = "top",
                            text_horizontal_alignment = "left",
                            font_type = font_type,
                            font_size = font_size*0.75,
                            default_font_size = font_size*0.75,
                            text_color = font_color,
                            offset = {0,0,10},
                        },
                        change_function = delete_session_terminal_green_change_function,
                        scenegraph_id = "sessions_item_info"
                    },
                    {   content_id = "session_id_frame",
                        value_id = "material_name",
                        value = "content/ui/materials/frames/line_light",
                        pass_type = "texture",
                        style_id = "session_id_frame",
                        style = {
                            scale_to_material = true,
                            vertical_alignment = "bottom",
                            horizontal_alignment = "center",
                            color = font_color,
                            offset = {0,0,3},
                            size = {item_size[1],20}
                        },
                        change_function = widget_tools.item_standard_change_function,
                    },
                    {   content_id = "session_id",
                        value_id = "text",
                        value = "temp",
                        pass_type = "text",
                        style_id = "session_id",
                        style = {
                            vertical_alignment = "bottom",
                            horizontal_alignment = "center",
                            text_vertical_alignment = "center",
                            text_horizontal_alignment = "center",
                            offset = {0,0,2},
                            font_type = font_type,
                            font_size = 12,
                            default_font_size = 12,
                            text_color = font_color,
                            size = {item_size[1],20}
                        },
                        change_function = widget_tools.item_no_font_size_change_function,
                    },
                    {   content_id = "hotspot",
                        pass_type = "hotspot",
                        style_id = "hotspot",
                        style = {
                            offset = {0,0,10},
                        },
                        content = {
                            on_hover_sound = UISoundEvents.default_mouse_hover,
                            on_complete_sound = UISoundEvents.default_click
                        },
                        visibility_function = function() return state.focussed_hotspot ~= true end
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
                            size_addition = {-1* session_item_size[1],0},
                            default_size_addition = {-1* session_item_size[1],0},
                            visible = false
                        },
                    },
                },
                scenegraph_id = "sessions_item_inner",
            }
            return item_template
        end

         local scene_data = state.scenegraphs_data[scenegraph_name]
        scene_data.headers = sessions_data
        scene_data.date_format = state.date_format
         scene_data.limit_setting = mod:get("session_history_limit_enabled") and mod:get("session_history_limit") or false

        local widget_templates = {}
        local widget_lookup = {}

        for i = #sessions_index, 1, -1 do
            local widget_index = #widget_templates+1
             local session_id = sessions_index[i]
             local session = sessions_data[session_id]
             if session and ((victims and victims[session_id]) or (not victims and (not favourites_only or session.favourite))) then
                 local item_template = get_item_template(session)

                local mission = session.mission
                if mission and mission.texture_big then
                    item_template.passes[1].style.material_values.texture_map =
                        string.gsub(mission.texture_big, "content/ui/textures/pj_missions/", "content/ui/textures/missions/")
                end
                item_template.passes[5].value = mission and mission.mission_name and Localize(mission.mission_name)
                    or mod:localize("mloc_n_a")
                item_template.passes[5].style.font_size = font_size * 0.9
                item_template.passes[5].style.default_font_size = font_size * 0.9

                local circumstance = session.mission_data and session.mission_data.circumstance

                if circumstance then
                    local circumstance_template = circumstance_templates[circumstance]
                    local circumstance_template_ui = circumstance_template and circumstance_template.ui
                    if circumstance_template_ui then
                        local display_name = circumstance_template_ui.display_name
                        local icon = circumstance_template_ui.icon
                        item_template.passes[6].style.visible = true
                        item_template.passes[7].style.visible = true
                        item_template.passes[8].style.visible = true
                        item_template.passes[9].style.visible = true
                        item_template.passes[9].value = Localize(display_name)
                        item_template.passes[10].style.visible = true
                        item_template.passes[10].value = icon
                    end
                end
                item_template.passes[19].value = session_id

                 local session_on_clicked_callback = function(hotspot)
                     if confirmation or state.deletion_pending then return end
                     local favourite = hotspot.parent.history_marker_hotspot
                     if favourite and (favourite.cursor_hover or favourite.is_hover) then return end
                     if selecting then
                         toggle_checked(session_id)
                         return
                     end
                     if session_id ~= state.selected_session_id then
                        local grid = state.scenegraphs_data.sessions.grids.sessions.grid
                        local scroll_percentage = grid:get_scrollbar_percentage_by_index(widget_index)
                        grid:select_grid_index(widget_index, scroll_percentage, true)
                    elseif not state.loaded_session then
                        state.load_session = true
                    end
                end

                 item_template.passes[20].change_function = clipped_card_hotspot(
                     callback(widget_tools.on_clicked_callback_hotspot_change_function, session_on_clicked_callback))
                 item_template.passes[20].content.selected_callback = function()
                     if not selecting and not confirmation then select_session(session_id) end
                 end
                local passes = item_template.passes
                passes[#passes + 1] = {
                    pass_type = "rect", style_id = "history_badge_background",
                    style = {horizontal_alignment = "right", size = {marker_size, marker_size},
                        color = {240,0,0,0}, offset = {-marker_inset,marker_top,4}},
                }
                passes[#passes + 1] = {
                    pass_type = "texture", style_id = "history_badge",
                    value = "content/ui/materials/symbols/character_level",
                    style = {horizontal_alignment = "right",
                        size = {marker_size, marker_size}, offset = {-marker_inset,marker_top,6},
                        color = session.favourite and gold_color or disabled_color},
                }

                if selecting then
                    local inset, top = marker_inset, marker_top
                    passes[#passes + 1] = {
                        pass_type = "rect", style_id = "history_checkbox_background",
                        style = {size = {30,30}, offset = {inset,top,4}, color = {240,0,0,0}},
                    }
                    passes[#passes + 1] = {
                        pass_type = "texture", style_id = "history_checkbox_frame",
                        value = "content/ui/materials/frames/line_light",
                        style = {size = {30,30}, offset = {inset,top,5}, color = font_color},
                    }
                    passes[#passes + 1] = {
                        pass_type = "texture", style_id = "history_checkmark",
                        value = "content/ui/materials/icons/generic/checkmark",
                        style = {size = {22,22}, offset = {inset+4,top+4,6}, color = gold_color,
                            visible = selected[session_id] == true},
                    }
                elseif not confirmation then
                    local badge = widget_tools.framed_button_passes(nil, function()
                        request_action("favourite", {session_id}, not session.favourite, false)
                    end, {horizontal_alignment = "right", vertical_alignment = "top",
                        size = {marker_size, marker_size}, offset = {-marker_inset,marker_top,7}}, "history_marker")
                    -- Update the badge hotspot before the overlapping card hotspot.
                    local hotspot = table.remove(badge)
                    hotspot.change_function = clipped_card_hotspot(hotspot.change_function)
                    table.insert(passes, 20, hotspot)
                    for _, pass in ipairs(badge) do passes[#passes + 1] = pass end
                end

                item_template.name = session.session_id

                widget_templates[widget_index] = item_template
                widget_lookup[widget_index] = session_id
                widget_lookup[session_id] = widget_index
            end
        end

        local widgets, widgets_by_name = widget_tools.generate_widgets(widget_templates)

        widget_tools.update_font_sizes(widgets, scenegraph_name)

        state.renderers.offscreen_renderer_2.scenegraphs[scenegraph] = widgets

        local grid = scene.generate_grid(scenegraph_name, scenegraph_name, widgets, widgets_by_name, "workspace_inner", "down", {state.sizes.padding,state.sizes.padding}, "sessions_scrollbar", "sessions_pivot")

        for index, widget in ipairs(widgets) do
            widget.content.size = scenegraph.sessions_item_inner.size
            widget.content.current_grid_index = index
        end

        local widget_index = widget_lookup[state.selected_session_id]

        if widget_index then
            local scroll_percentage = grid:get_scrollbar_percentage_by_index(widget_index)
            grid:select_grid_index(widget_index, scroll_percentage, true)
        end
    end

    return {
        setup = setup,
        after_draw = after_draw,
        tick = tick,
        cancel_discard = cancel_session_discard,
        discard_pending = discard_pending,
        reset = reset,
        back = back,
        refresh_pending = function() return refresh_pending end,
    }
end

return { new = new }

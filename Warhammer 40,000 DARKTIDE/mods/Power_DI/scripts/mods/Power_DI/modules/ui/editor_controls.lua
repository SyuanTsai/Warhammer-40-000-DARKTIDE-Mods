local mod = get_mod("Power_DI")
local UIRenderer = require("scripts/managers/ui/ui_renderer")
local UIWidget = require("scripts/managers/ui/ui_widget")
local DropdownPassTemplates = require("scripts/ui/pass_templates/dropdown_pass_templates")
local TextInputPassTemplates = require("scripts/ui/pass_templates/text_input_pass_templates")

local function new(state, layout, widget_tools)
    local theme = layout.theme
    local font_size = theme.font_size
    local font_type = theme.font_type
    local font_color = theme.font_color
    local terminal_green_color = theme.terminal_green_color
    local gold_color = theme.gold_color
    local gold_highlight_color = theme.gold_highlight_color

    --Function to get a modified text input template
    local function get_custom_text_input_template()
        local function text_input_hotspot_change_function(hotspot_content, style)
            local content = hotspot_content.parent

            if content.last_frame_left_pressed and hotspot_content.on_pressed then
                local is_writing = not content.is_writing

                if is_writing then
                    local input_text = content.input_text
                    local text_length = input_text and Utf8.string_length(input_text) or 0
                    content.caret_position = text_length+1
                    content.force_caret_update = true

                    -- if input_text and text_length > 0 and not content.selected_text then
                    --     content.input_text = ""
                    --     content.selected_text = input_text
                    -- end
                end

                content.is_writing = true
            elseif content.last_frame_left_pressed then
                content.is_writing = false
            end

            content.last_frame_left_pressed = state.input_service:get("left_pressed")
        end
        local template = table.clone(TextInputPassTemplates.terminal_input_field)

        template[1].change_function = text_input_hotspot_change_function

        template[1].visibility_function = function(content)
            if not state.focussed_hotspot then
                return true
            else
                return false
            end
        end

        template[8].style.color[1] = 50
        template[10].style.text_color = font_color
        template[10].style.default_text_color = font_color
        template[10].style.font_size = font_size
        template[10].style.default_font_size = font_size
        template[11].style.color = font_color

        table.remove(template,9)

        return template
    end
    --Function to get the options for dropdown widgets
    local function get_dropdown_options(dropdown_name)
        local function convert_array_to_options(input_array)
            local options = {}
            for _, option_name in ipairs(input_array) do
                local temp_table = {}
                temp_table.id = option_name
                temp_table.display_name = state.localize(option_name)
                options[#options+1] = temp_table
            end
            table.sort(options,function(v1,v2)return v1.display_name < v2.display_name end)
            return options
        end
        local options_lookup = {}

        local templates_array = state.PDI.report_manager.get_available_reports()
        options_lookup.templates = convert_array_to_options(templates_array)
        local none_option = {
            id = 1,
            display_name = mod:localize("mloc_none")
        }
        table.insert(options_lookup.templates,1,none_option)

        local dataset_array = state.PDI.dataset_manager.get_available_datasets()
        options_lookup.datasets = convert_array_to_options(dataset_array)

        local report_type_array = {"mloc_report_type_pivot_table"}
        options_lookup.report_types = convert_array_to_options(report_type_array)

        options_lookup.value_types = {
            {
                id = "sum",
                display_name = mod:localize("mloc_edit_item_type_sum")
            },
            {
                id = "count",
                display_name = mod:localize("mloc_edit_item_type_count")
            },
            {
                id = "max",
                display_name = mod:localize("mloc_edit_item_type_max")
            },
        }

        options_lookup.value_formats = {
            {
                id = "none",
                display_name = mod:localize("mloc_edit_item_format_none")
            },
            {
                id = "number",
                display_name = mod:localize("mloc_edit_item_format_number")
            },
            {
                id = "percentage",
                display_name = mod:localize("mloc_edit_item_format_percent")
            },
            {
                id = "duration",
                display_name = mod:localize("mloc_edit_item_format_duration")
            },
        }

        options_lookup.boolean = {
            {
                id = true,
                display_name = mod:localize("mloc_true")
            },
            {
                id = false,
                display_name = mod:localize("mloc_false")
            },
        }

        return options_lookup[dropdown_name]
    end

    --Function to generate a dropdown widget
    local function generate_dropdown_widget(scenegraph_name, scenegraph_id, options, max_visible_options, on_changed_callback, nothing_selected_text, add_to_renderer)
        local function clamp_string_length(input_string, max_length, font_name, font_size)
            local ui_renderer_instance = Managers.ui:ui_constant_elements():ui_renderer()
            local text_size = UIRenderer.text_size(ui_renderer_instance, input_string, font_name, font_size)

            local max_length = max_length * 0.99

            if text_size < max_length then
                return input_string
            else
                local output_string = ""
                for i = string.len(input_string), 1, -1 do
                    local temp_string = string.sub(input_string, 1, i)
                    temp_string = temp_string ..".."
                    local temp_string_length = UIRenderer.text_size(ui_renderer_instance, temp_string, font_name, font_size)
                    if temp_string_length < max_length then
                        return temp_string
                    end
                end
                return output_string
            end
        end

        nothing_selected_text = nothing_selected_text or "Select..."
        local options_by_id = {}

        for index, option in ipairs(options) do
            options_by_id[option.id] = option
            options_by_id[option.id].index = index
        end

        local scenegraph_settings = state.scenegraphs_data[scenegraph_name]
        local scenegraph = scenegraph_settings.scenegraph
        local size = scenegraph[scenegraph_id].size
        local num_options = #options
        local num_visible_options = math.min(num_options, max_visible_options)
        local widget_definition = UIWidget.create_definition(DropdownPassTemplates.settings_dropdown(size[1], size[2], size[1], num_visible_options, true), scenegraph_id, nil, size)

        widget_definition.passes[#widget_definition.passes+1] = {
            pass_type = "logic",
            value_id = "update_logic",
            style_id = "update_logic"
        }

        for i = 1, num_visible_options, 1 do
            local style = widget_definition.style["outline_"..i]
            style.size[1] = style.size[1]-10
            local style = widget_definition.style["option_text_"..i]
            style.text_color = font_color
            style.font_size = font_size
            style.default_font_size = font_size

        end
        local text_style = widget_definition.style.text
        text_style.text_color = font_color
        text_style.default_text_color = font_color
        text_style.font_size = font_size
        text_style.default_font_size = font_size

        widget_definition.content.update_logic = function(pass, ui_renderer, logic_style, content, position, size) end
        widget_definition.style.update_logic = {}

        local widget = UIWidget.init(scenegraph_id, widget_definition)
        local content = widget.content

        content.options_by_id = options_by_id
        content.options = options
        content.grow_downwards = true

        content.entry = {}
        local entry = content.entry
        entry.options = options
        entry.widget_type = "dropdown"
        entry.widget = widget

        content.num_visible_options = num_visible_options

        content.hotspot.pressed_callback = function ()
            local is_disabled = content.entry.disabled or false

            if is_disabled then
                return
            end
            content.exclusive_focus = true
            local hotspot = content.hotspot or content.button_hotspot

            if hotspot then
                hotspot.is_selected = true
            end
        end

        local hotspot_pass = widget.passes[1]

        hotspot_pass.visibility_function = function(content)
            local parent_content = content.parent
            if parent_content.disabled then
                return false
            end

            local hotspot_content = parent_content.hotspot

            if not hotspot_content.not_first_frame then
                hotspot_content.not_first_frame = true
                return true
            end
            if not state.focussed_hotspot then
                return true
            else
                return hotspot_content == state.focussed_hotspot
            end
        end

        content.area_length = size[2] * num_visible_options
        local scroll_length = math.max(size[2] * num_options - content.area_length, 0)
        content.scroll_length = scroll_length
        local spacing = 0
        local scroll_amount = scroll_length > 0 and (size[2] + spacing) / scroll_length or 0
        content.scroll_amount = scroll_amount

        local function update_logic(pass, ui_renderer, logic_style, content)
            local content = widget.content
            local entry = content.entry

            if content.set_disabled then
                content.set_disabled = nil
                content.disabled = true
            end

            if content.hotspot.is_selected then
                state.focussed_hotspot = content.hotspot
            elseif state.focussed_hotspot == content.hotspot then
                state.focussed_hotspot = nil
            end

            local style = widget.style
            local options_by_id = content.options_by_id
            local options = content.options
            local num_options = #options
            local num_visible_options = content.num_visible_options
            local selected_index = content.selected_index
            local selected_option

            if not selected_index then
                content.value_text = nothing_selected_text
            else
                local selected_option = options[selected_index]
                content.value_text = selected_option and clamp_string_length(selected_option.display_name, style.text.size[1], style.text.font_type, style.text.font_size) or nothing_selected_text
            end

            if content.close_next_frame then
                content.close_next_frame = nil
                content.exclusive_focus = false
                local hotspot = content.hotspot or content.button_hotspot
                if hotspot then
                    hotspot.is_selected = false
                end
                return
            end

            if (state.input_service:get("left_pressed") or state.input_service:get("confirm_pressed") or state.input_service:get("back")) and content.open_setting then
                content.close_next_frame = true
            end

            if content.exclusive_focus then
                content.open_setting = true
            else
                content.open_setting = false
            end

            local start_index = content.start_index or 1
            local end_index = start_index + math.min(num_visible_options, num_options)

            local scroll_percentage = content.scroll_percentage

            if scroll_percentage then
                local step_size = 1 / (num_options - (num_visible_options - 1))
                local start_index = math.max(1, math.ceil(scroll_percentage / step_size))
                content.start_index = start_index
            end

            for i = 1, num_visible_options, 1 do
                local option_index = start_index + i -1
                local option = options[option_index]

                local option_text_id = "option_text_" .. i
                local option_hotspot_id = "option_hotspot_" .. i
                local outline_style_id = "outline_" .. i
                local option_hotspot = content[option_hotspot_id]
                local option_display_name = option.display_name
                local option_style = style[option_text_id]

                content[option_text_id] = clamp_string_length(option_display_name, option_style.size[1]-math.abs(option_style.size_addition[1])-math.abs(option_style.offset[1]), option_style.font_type, option_style.font_size)
                if option_hotspot.on_pressed and content.selected_index ~= option_index then
                    content.selected_index = option_index
                    selected_option =  options[option_index]
                    content.value_text = selected_option and clamp_string_length(selected_option.display_name, style.text.size[1], style.text.font_type, style.text.font_size)
                    if on_changed_callback then
                        on_changed_callback(option.id)
                    end
                end
            end
        end

        content.update_logic = update_logic

        if add_to_renderer then
            scenegraph_settings.widgets_by_name[scenegraph_id] = widget
            scenegraph_settings.widgets[#scenegraph_settings.widgets+1] = widget
        end

        return widget
    end

    --function to generate a custom horizontal option selection widget
    local function generate_horizontal_options_widget(scenegraph_name, scenegraph_id, options, on_changed_callback, add_to_renderer)
        local function get_option_passes()
            local passes = {
                {   pass_type = "hotspot",
                    content = {
                        use_is_focused = true,
                    },
                    style = {
                        vertical_alignment = "center",
                        horizontal_alignment = "left",
                        size = {0,0},
                        offset = {0,0,0},
                    }
                },
                {   value = "temp",
                    pass_type = "text",
                    style = {
                        vertical_alignment = "center",
                        horizontal_alignment = "left",
                        text_vertical_alignment = "center",
                        text_horizontal_alignment = "center",
                        font_type = font_type,
                        font_size = font_size,
                        default_font_size = font_size,
                        text_color = font_color,
                        default_text_color = font_color,
                        size = {0,0},
                        offset = {0,0,0},
                    },
                },
                {   value = "content/ui/materials/frames/line_light",
                    pass_type = "texture",
                    style = {
                        vertical_alignment = "center",
                        horizontal_alignment = "left",
                        color = terminal_green_color,
                        size = {0,0},
                        offset = {0,0,0},
                    },
                },

                {   pass_type = "texture",
                    value = "content/ui/materials/masks/gradient_horizontal_sides_dynamic_02",
                    style = {
                        vertical_alignment = "center",
                        horizontal_alignment = "left",
                        color = {0,0,0,0},
                        size = {0,0},
                        offset = {0,0,0},
                    },
                },
            }
            return passes
        end
        local scenegraph_settings = state.scenegraphs_data[scenegraph_name]
        local scenegraph = scenegraph_settings.scenegraph
        local scenegraph_item = scenegraph[scenegraph_id]
        local scenegraph_item_size = scenegraph_item.size

        local option_count = #options
        local option_size_x = (scenegraph_item_size[1] - ((option_count+1)*state.sizes.padding_half)) / option_count
        local option_size_y = scenegraph_item_size[2] - state.sizes.padding
        local renderer = state.renderers.default_renderer.renderer
        local scale = state.render_settings.scale
        -- word_wrap scales the width itself, but expects the font size in pixels.
        local wrap_width = (option_size_x - state.sizes.padding_half) * scale / (renderer.scale or 1)

        local function hotspot_function(option_id, content, style)
            local content = content.parent or content
            content.selected_id = option_id

            if on_changed_callback then
                on_changed_callback(option_id, content, style)
            end

        end
        local function standard_change_function (option_id, content, style)
            if state.focussed_hotspot then
                return
            end

            local content = content.parent or content
            local hotspot_content_id = "hotspot_"..tostring(option_id)
            local hotspot = content[hotspot_content_id]

            local is_hover = hotspot.is_hover
            local is_selected = content.selected_id == option_id
            style.font_size = is_hover and style.hover_font_size or style.default_font_size

            if is_selected and is_hover then
                style.color = gold_highlight_color
                style.text_color = gold_highlight_color
            elseif is_selected then
                style.color = gold_color
                style.text_color = gold_color
            elseif is_hover then
                style.color = Color.terminal_corner_hover(255, true)
                style.text_color = Color.terminal_corner_hover(255, true)
            else
                style.color = terminal_green_color
                style.text_color = font_color
            end
        end
        local function gradient_standard_change_function(option_id, content, style)
            if state.focussed_hotspot then
                return
            end

            local content = content.parent or content
            local hotspot_content_id = "hotspot_"..tostring(option_id)
            local hotspot = content[hotspot_content_id]

            local is_hover = hotspot.is_hover
            local is_selected = content.selected_id == option_id

            if is_selected and is_hover then
                style.color = Color.terminal_background_gradient_selected(255, true)
            elseif is_selected then
                style.color = Color.terminal_background_gradient_selected(150, true)
            elseif  is_hover then
                style.color = Color.terminal_background_gradient(200, true)
            else
                style.color = Color.terminal_background_gradient(0, true)
            end
        end

        local widget_passes = {}

        for index, option in ipairs(options) do
            local option_id = option.id
            local option_display_name = option.display_name
            local option_passes = get_option_passes()
            option_passes[1].content_id = "hotspot_"..tostring(option_id)
            option_passes[1].style_id = "hotspot_"..tostring(option_id)
            local hotspot_function_callback = callback(hotspot_function, option_id)
            option_passes[1].change_function = callback(widget_tools.on_clicked_callback_hotspot_change_function, hotspot_function_callback)
            option_passes[1].style.size = {option_size_x, option_size_y}
            option_passes[1].style.offset[1] = state.sizes.padding_half + ((index-1)*(option_size_x + state.sizes.padding_half))
            option_passes[2].value = option_display_name
            option_passes[2].change_function = callback(standard_change_function, option_id)
            option_passes[2].style.size = {option_size_x, option_size_y}
            option_passes[2].style.offset[1] = state.sizes.padding_half + ((index-1)*(option_size_x + state.sizes.padding_half))
            -- Fit the enlarged label with the game's line breaker, once at construction.
            local text_style = option_passes[2].style
            local hover_size = font_size * 1.25
            while hover_size > 1 and #UIRenderer.word_wrap(renderer, option_display_name, font_type, hover_size * scale, wrap_width) > 1 do
                hover_size = math.max(1, hover_size - 0.5)
            end
            text_style.hover_font_size = hover_size
            text_style.default_font_size = hover_size / 1.25
            text_style.font_size = text_style.default_font_size
            option_passes[3].change_function = callback(standard_change_function, option_id)
            option_passes[3].style.size = {option_size_x, option_size_y}
            option_passes[3].style.offset[1] = state.sizes.padding_half + ((index-1)*(option_size_x + state.sizes.padding_half))
            option_passes[4].change_function = callback(gradient_standard_change_function, option_id)
            option_passes[4].style.size = {option_size_x, option_size_y}
            option_passes[4].style.offset[1] = state.sizes.padding_half + ((index-1)*(option_size_x + state.sizes.padding_half))

            for _, pass in ipairs(option_passes) do
                widget_passes[#widget_passes+1] = pass
            end
        end

        local widget_definition = UIWidget.create_definition(widget_passes, scenegraph_id)
        local widget = UIWidget.init(scenegraph_id, widget_definition)

        if add_to_renderer then
            scenegraph_settings.widgets_by_name[scenegraph_id] = widget
            scenegraph_settings.widgets[#scenegraph_settings.widgets+1] = widget
        end

        return widget
    end

    return {
        get_custom_text_input_template = get_custom_text_input_template,
        get_dropdown_options = get_dropdown_options,
        generate_dropdown_widget = generate_dropdown_widget,
        generate_horizontal_options_widget = generate_horizontal_options_widget,
    }
end

return { new = new }

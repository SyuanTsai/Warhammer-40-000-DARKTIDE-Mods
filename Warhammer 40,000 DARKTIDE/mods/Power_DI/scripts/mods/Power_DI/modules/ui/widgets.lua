local UIRenderer = require("scripts/managers/ui/ui_renderer")
local UIWidget = require("scripts/managers/ui/ui_widget")
local ScrollbarPassTemplates = require("scripts/ui/pass_templates/scrollbar_pass_templates")

local function new(state, theme)
    local font_type = theme.font_type
    local font_color = theme.font_color
    local terminal_green_color = theme.terminal_green_color
    local gold_color = theme.gold_color
    local disabled_color = theme.disabled_color
    local delete_color = theme.delete_color
    local gold_highlight_color = theme.gold_highlight_color

    --Function to generate the widgets
    local function generate_widgets(templates)
        local widgets = {}
        local widgets_by_name = {}
        for widget_name, widget_template in pairs(templates) do
            if type(widget_name) == "number" then
                widget_name = widget_template.name or widget_name
            end
            local passes = widget_template.passes
            local scenegraph_id = widget_template.scenegraph_id
            local widget_definition = UIWidget.create_definition(passes, scenegraph_id)
            local widget = UIWidget.init(widget_name, widget_definition)
            widgets[#widgets+1] = widget
            widgets_by_name[widget_name] = widget

        end
        return widgets, widgets_by_name
    end

    --Function to get a modified scrollbar template
    local function get_custom_scrollbar_template()
        local template = table.clone(ScrollbarPassTemplates.terminal_scrollbar)

        local thumb_pass = template[8]
        thumb_pass.style.idle_color = terminal_green_color
        thumb_pass.style.highlight_color = terminal_green_color

        return template
    end

    --Function for handeling the color/size changes of passes when hovering etc, used by most normal passes
    local function item_standard_change_function (content, style)
        local content = content.parent or content
        local hotspot = content[style.hotspot_id or "hotspot"]

        if state.focussed_hotspot and state.focussed_hotspot ~= hotspot then
            return
        end

        local is_disabled = content.parent and content.parent.disabled or content.disabled

        local default_font_size = style.default_font_size

        if is_disabled then
            style.color = disabled_color
            style.text_color = disabled_color
            style.font_size = default_font_size
            return
        end

        local is_hover = hotspot.is_hover
        local is_selected  = hotspot.is_selected
        local deleting_active = content.deleting_active

        if deleting_active then
            style.color = delete_color
            style.text_color = delete_color
            style.font_size = default_font_size and default_font_size * 1.25
        elseif is_selected and is_hover then
            style.color = gold_highlight_color
            style.text_color = gold_highlight_color
            style.font_size = default_font_size and default_font_size * 1.25
        elseif is_selected then
            style.color = gold_color
            style.text_color = gold_color
            style.font_size = default_font_size
        elseif  is_hover then
            style.color = Color.terminal_corner_hover(255, true)
            style.text_color = Color.terminal_corner_hover(255, true)
            style.font_size = default_font_size and default_font_size * 1.25
        else
            style.color = terminal_green_color
            style.text_color = font_color
            style.font_size = default_font_size
        end
    end
    --Function for handeling the changes for the dragable items
    local function item_drag_change_function (content, style)
        if state.focussed_hotspot then
            return
        end
        local content = content.parent or content
        local hotspot = content.hotspot
        if not hotspot then
            return
        end

        local is_drag = content.parent and content.parent.drag_active or content.drag_active
        local is_hover = hotspot.is_hover
        local is_selected  = hotspot.is_selected
        local is_expanded = content.is_expanded
        local default_font_size = style.default_font_size
        if (is_drag or is_expanded) and is_hover then
            style.color = gold_highlight_color
            style.text_color = gold_highlight_color
            style.font_size = default_font_size and default_font_size * 1.25
        elseif is_drag or is_expanded then
            style.color = gold_color
            style.text_color = gold_color
            style.font_size = default_font_size
        elseif is_hover then
            style.color = Color.terminal_corner_hover(255, true)
            style.text_color = Color.terminal_corner_hover(255, true)
            style.font_size = default_font_size and default_font_size * 1.25
        else
            style.color = terminal_green_color
            style.text_color = font_color
            style.font_size = default_font_size
        end
    end
    --Function for handeling changes, which doesn't change the font size, used by a few passes
    local function item_no_font_size_change_function (content, style)
        if state.focussed_hotspot then
            return
        end

        local content = content.parent or content
        local hotspot = content.hotspot
        if not hotspot then
            return
        end
        local is_hover = hotspot.is_hover
        local is_selected  = hotspot.is_selected
        local deleting_active = content.deleting_active
        if deleting_active then
            style.color = delete_color
            style.text_color = delete_color
            style.font_size = style.default_font_size
        elseif is_selected and is_hover then
            style.color = gold_highlight_color
            style.text_color = gold_highlight_color
        elseif is_selected then
            style.color = gold_color
            style.text_color = gold_color
        elseif  is_hover then
            style.color = Color.terminal_corner_hover(255, true)
            style.text_color = Color.terminal_corner_hover(255, true)
        else
            style.color = terminal_green_color
            style.text_color = font_color
        end
    end
    --Function for handeling changes, but only changes the alpha
    local function item_alpha_change_function (content, style)
        if state.focussed_hotspot then
            return
        end

        local hotspot = content.hotspot or content.parent.hotspot
        if not hotspot then
            return
        end
        local is_hover = hotspot.is_hover
        local color = style.color or style.text_color
        color[1] = is_hover and 255 or 200
        style.size_addition = is_hover and {state.sizes.padding,state.sizes.padding} or {0,0}
        local default_font_size = style.default_font_size
        if not default_font_size then
            return
        end
        local hover_font_size = default_font_size*1.25
        style.font_size = is_hover and hover_font_size or default_font_size

    end
    --Function for handeling changes for the gradient passes
    local function item_gradient_standard_change_function(content, style)
        local content = content.parent or content
        local hotspot = content[style.hotspot_id or "hotspot"]
        local is_selected  = hotspot.is_selected

        if state.focussed_hotspot and state.focussed_hotspot ~= hotspot then
            if not is_selected then
                style.color = Color.terminal_background_gradient(0, true)
            end
            return
        end

        local is_disabled = content.disabled

        if is_disabled or state.focussed_hotspot then
            return
        end

        local is_hover = hotspot.is_hover

        local deleting_active = content.deleting_active

        if deleting_active then
            style.color = delete_color
        elseif is_selected and is_hover then
            style.color = Color.terminal_background_gradient_selected(255, true)
        elseif is_selected then
            style.color = Color.terminal_background_gradient_selected(150, true)
        elseif  is_hover then
            style.color = Color.terminal_background_gradient(200, true)
        else
            style.color = Color.terminal_background_gradient(0, true)
        end
    end
    --Function for handeling changes for the gradient passes of dragable items
    local function item_gradient_drag_change_function(content, style)
        if state.focussed_hotspot then
            return
        end

        local hotspot = content.hotspot
        local is_hover = hotspot.is_hover
        local is_drag = content.drag_active

        if is_drag and is_hover then
            style.color = Color.terminal_background_gradient_selected(255, true)
        elseif is_drag then
            style.color = Color.terminal_background_gradient_selected(150, true)
        elseif  is_hover then
            style.color = Color.terminal_background_gradient(200, true)
        else
            style.color = Color.terminal_background_gradient(0, true)
        end
    end

    --Function that returns the maximum font size so a text fits
    local function adjusted_font_size(input_text, input_font_size, font_type, max_width)
        local renderer_instance = state.renderers.default_renderer.renderer
        local output_font_size = input_font_size
        local text_size = UIRenderer.text_size(renderer_instance, input_text, font_type, output_font_size)
        while text_size > max_width do
            output_font_size = output_font_size - 0.1
            text_size = UIRenderer.text_size(renderer_instance, input_text, font_type, output_font_size)
        end
        return output_font_size, text_size
    end
    --Function that returns the size of a text when rendered
    local function get_text_size(input_text, font_size, font_type)
        local renderer_instance = state.renderers.default_renderer.renderer
        return UIRenderer.text_size(renderer_instance, input_text, font_type, font_size)
    end
    --Function that updates the font size of all text passes that would exceed the width of the scenegraph item
    local function update_font_sizes(widgets, scenegraph_name)
        local scenegraph = state.scenegraphs_data[scenegraph_name].scenegraph
        for _, widget in pairs(widgets) do
            local widget_scenegraph_id = widget.scenegraph_id
            for _, pass in ipairs(widget.passes) do
                if pass.pass_type == "text" then
                    local scenegraph_id = pass.scenegraph_id or widget_scenegraph_id
                    local scenegraph_item = scenegraph[scenegraph_id]
                    local scenegraph_item_size = scenegraph_item.size
                    local style_id = pass.style_id
                    local content_id = pass.content_id
                    local value_id = pass.value_id
                    local style = widget.style[style_id]
                    local size_addition = style.size_addition or {0,0}
                    local offset = style.offset
                    local max_width = scenegraph_item_size[1] + size_addition[1] - offset[1] - 2*state.sizes.padding
                    local current_font_size = style.font_size
                    local content = widget.content
                    local text_value = content_id and content[content_id][value_id] or content[value_id]

                    local new_font_size = current_font_size
                    if style.fit_hover then
                        local renderer = state.renderers.default_renderer.renderer
                        local scale = state.render_settings.scale
                        local width = (style.fit_hover_width or scenegraph_item_size[1]) - state.sizes.padding
                        local wrap_width = width * scale / (renderer.scale or 1)
                        while new_font_size > 1 and #UIRenderer.word_wrap(renderer, text_value, style.font_type,
                            new_font_size * 1.25 * scale, wrap_width) > 1 do
                            new_font_size = math.max(1, new_font_size - 0.5)
                        end
                    else
                        new_font_size = adjusted_font_size(text_value, current_font_size, font_type, max_width)
                        if pass.change_function and current_font_size ~= new_font_size then
                            new_font_size = new_font_size * 0.8
                        end
                    end
                    style.font_size = new_font_size
                    style.default_font_size = new_font_size
                end
            end
        end
    end
    --Function to create on click events
    local function on_clicked_callback_hotspot_change_function (callback_function, content, style)
        if content.disabled or (content.parent and content.parent.disabled) then
            content.last_frame_press_active = nil
            return
        end
        if state.focussed_hotspot and state.focussed_hotspot ~= content then
            return
        end

        local is_hover = content.is_hover
        local last_frame_press_active = content.last_frame_press_active

        if not last_frame_press_active then
            local on_pressed = content.on_pressed
            content.last_frame_press_active = on_pressed
            return
        end

        local input_released = state.input_service and state.input_service:get("left_released")

        if not input_released then
            return
        end

        if is_hover then
            callback_function(content, style)
        end

        content.last_frame_press_active = nil
    end

    local function framed_button_passes(label, action, placement, id)
        local function style_at(z)
            local offset = placement and placement.offset
            return {
                vertical_alignment = placement and placement.vertical_alignment or "center",
                horizontal_alignment = placement and placement.horizontal_alignment or "center",
                size = placement and placement.size,
                offset = {offset and offset[1] or 0, offset and offset[2] or 0, (offset and offset[3] or 0) + z},
            }
        end
        local passes = {}
        local hotspot_id = id and id .. "_hotspot" or "hotspot"
        if action then
            local frame_id = id and id .. "_frame" or "frame"
            local frame = style_at(0)
            frame.color = terminal_green_color
            frame.hotspot_id = id and hotspot_id
            passes[1] = {
                pass_type = "texture", content_id = frame_id, value_id = "material_name", style_id = frame_id,
                value = "content/ui/materials/frames/line_light", style = frame,
                change_function = item_standard_change_function,
            }
        end
        if label then
            local title = style_at(0)
            title.text_vertical_alignment, title.text_horizontal_alignment = "center", "center"
            title.font_type, title.font_size, title.default_font_size = font_type, theme.font_size, theme.font_size
            title.text_color = font_color
            title.fit_hover = placement ~= nil and action ~= nil
            title.fit_hover_width = placement and placement.size[1]
            passes[#passes + 1] = {
                pass_type = "text", content_id = "title", value_id = "text", style_id = "title",
                value = label, style = title, change_function = action and item_standard_change_function,
            }
        end
        if action then
            local gradient_id = id and id .. "_gradient" or "background_gradient"
            local gradient = style_at(-2)
            gradient.scale_to_material, gradient.color = true, {0,0,0,0}
            gradient.hotspot_id = id and hotspot_id
            passes[#passes + 1] = {
                pass_type = "texture", value_id = gradient_id, style_id = gradient_id,
                value = "content/ui/materials/masks/gradient_horizontal_sides_dynamic_02",
                style = gradient, change_function = item_gradient_standard_change_function,
            }
            passes[#passes + 1] = {
                pass_type = "hotspot", content_id = hotspot_id, style_id = hotspot_id,
                content = {use_is_focused = true}, style = style_at(0),
                change_function = callback(on_clicked_callback_hotspot_change_function, action),
            }
        end
        return passes
    end

    return {
        generate_widgets = generate_widgets,
        framed_button_passes = framed_button_passes,
        get_custom_scrollbar_template = get_custom_scrollbar_template,
        item_standard_change_function = item_standard_change_function,
        item_drag_change_function = item_drag_change_function,
        item_no_font_size_change_function = item_no_font_size_change_function,
        item_alpha_change_function = item_alpha_change_function,
        item_gradient_standard_change_function = item_gradient_standard_change_function,
        item_gradient_drag_change_function = item_gradient_drag_change_function,
        adjusted_font_size = adjusted_font_size,
        get_text_size = get_text_size,
        update_font_sizes = update_font_sizes,
        on_clicked_callback_hotspot_change_function = on_clicked_callback_hotspot_change_function,
    }
end

return { new = new }

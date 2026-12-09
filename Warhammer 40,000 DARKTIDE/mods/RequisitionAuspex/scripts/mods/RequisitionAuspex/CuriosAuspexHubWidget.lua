local mod = get_mod("RequisitionAuspex")

local UIWorkspaceSettings = require("scripts/settings/ui/ui_workspace_settings")
local UIWidget = require("scripts/managers/ui/ui_widget")
local UIFontSettings = require("scripts/managers/ui/ui_font_settings")
local UISoundEvents = require("scripts/settings/ui/ui_sound_events")

local PANEL_WIDTH = 360
local PANEL_HEIGHT = 96
local MAX_EXTRA_ROWS = 30
local EXTRA_HEADER_Y = 96
local EXTRA_HEADER_HEIGHT = 18
local EXTRA_ROW_START_Y = 114
local EXTRA_ROW_HEIGHT = 24

local COLOR_BG = { 215, 8, 14, 11 }
local COLOR_FRAME = { 190, 118, 126, 103 }
local COLOR_GOLD = { 255, 214, 180, 74 }
local COLOR_TEXT = { 255, 216, 224, 205 }
local COLOR_MUTED = { 255, 150, 160, 145 }
local COLOR_MATCH = { 255, 237, 197, 74 }
local COLOR_ERROR = { 255, 232, 93, 82 }
local COLOR_SCAN = { 255, 190, 201, 182 }
local COLOR_BUY_BG = { 245, 34, 55, 32 }
local COLOR_BUY_FRAME = { 255, 216, 196, 90 }
local COLOR_CONFIRM_BG = { 250, 86, 60, 22 }
local COLOR_CONFIRM_FRAME = { 255, 255, 204, 96 }

local function clamp(value, min_value, max_value)
    if value < min_value then
        return min_value
    elseif value > max_value then
        return max_value
    end
    return value
end

local function rounded(value)
    return math.floor(value + 0.5)
end

local function custom_hud_controls_position()
    if mod:get("hub_widget_custom_hud") ~= true then
        return false
    end

    local ok, custom_hud = pcall(get_mod, "custom_hud")
    if not ok or not custom_hud then
        return false
    end

    if type(custom_hud.is_enabled) == "function" then
        local enabled_ok, enabled = pcall(custom_hud.is_enabled, custom_hud)
        if enabled_ok then
            return enabled == true
        end
    end

    -- Older/continued builds may not expose is_enabled; a resolved mod instance
    -- is enough to hand positioning over rather than fighting its scenegraph edits.
    return true
end

local body_font = UIFontSettings.hud_body or UIFontSettings.body_small
local header_font = UIFontSettings.hud_body or UIFontSettings.header_2

local function text_style(x, y, width, height, font_size, color, horizontal)
    return {
        font_type = body_font.font_type,
        font_size = font_size,
        text_color = color,
        default_text_color = color,
        text_horizontal_alignment = horizontal or "left",
        text_vertical_alignment = "center",
        horizontal_alignment = "left",
        vertical_alignment = "top",
        size = { width, height },
        offset = { x, y, 4 },
    }
end

local function buy_visual_change(content, style)
    local style_id = style and style.ca_role
    local text = tostring(content and content[style.ca_text_id] or "")
    local hotspot = content and content[style.ca_hotspot_id]
    local hovered = hotspot and (hotspot.ca_manual_hover or hotspot.is_hover or hotspot.is_focused)
    local confirming = text == "CONFIRM"

    if style_id == "background" then
        local source = confirming and COLOR_CONFIRM_BG or COLOR_BUY_BG
        style.color[1] = hovered and 255 or source[1]
        style.color[2] = source[2] + (hovered and 18 or 0)
        style.color[3] = source[3] + (hovered and 18 or 0)
        style.color[4] = source[4] + (hovered and 18 or 0)
    elseif style_id == "frame" then
        local source = confirming and COLOR_CONFIRM_FRAME or COLOR_BUY_FRAME
        style.color[1] = 255
        style.color[2] = math.min(source[2] + (hovered and 22 or 0), 255)
        style.color[3] = math.min(source[3] + (hovered and 22 or 0), 255)
        style.color[4] = math.min(source[4] + (hovered and 22 or 0), 255)
    elseif style_id == "text" then
        style.text_color[1] = 255
        style.text_color[2] = 255
        style.text_color[3] = confirming and 236 or 255
        style.text_color[4] = confirming and 176 or 255
    end
end

local scenegraph_definition = {
    screen = UIWorkspaceSettings.screen,
    panel = {
        parent = "screen",
        horizontal_alignment = "left",
        vertical_alignment = "top",
        size = { PANEL_WIDTH, PANEL_HEIGHT },
        position = { 0, 0, 100 },
    },
}

local panel_passes = {
        {
            pass_type = "texture",
            style_id = "background",
            value = "content/ui/materials/backgrounds/default_square",
            style = {
                horizontal_alignment = "left",
                vertical_alignment = "top",
                size = { PANEL_WIDTH, PANEL_HEIGHT },
                offset = { 0, 0, 0 },
                color = COLOR_BG,
            },
        },
        {
            pass_type = "texture",
            style_id = "frame_top",
            value = "content/ui/materials/backgrounds/default_square",
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { PANEL_WIDTH, 1 }, offset = { 0, 0, 2 }, color = COLOR_FRAME },
        },
        {
            pass_type = "texture",
            style_id = "frame_bottom",
            value = "content/ui/materials/backgrounds/default_square",
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { PANEL_WIDTH, 1 }, offset = { 0, PANEL_HEIGHT - 1, 2 }, color = COLOR_FRAME },
        },
        {
            pass_type = "texture",
            style_id = "frame_left",
            value = "content/ui/materials/backgrounds/default_square",
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { 1, PANEL_HEIGHT }, offset = { 0, 0, 2 }, color = COLOR_FRAME },
        },
        {
            pass_type = "texture",
            style_id = "frame_right",
            value = "content/ui/materials/backgrounds/default_square",
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { 1, PANEL_HEIGHT }, offset = { PANEL_WIDTH - 1, 0, 2 }, color = COLOR_FRAME },
        },
        {
            pass_type = "texture",
            style_id = "accent",
            value = "content/ui/materials/backgrounds/default_square",
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { 3, PANEL_HEIGHT - 2 }, offset = { 1, 1, 3 }, color = COLOR_GOLD },
        },
        {
            pass_type = "texture",
            style_id = "divider",
            value = "content/ui/materials/backgrounds/default_square",
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { PANEL_WIDTH - 24, 1 }, offset = { 12, 34, 3 }, color = { 105, 118, 126, 103 } },
        },
        {
            pass_type = "text",
            value_id = "title",
            value = "CURIOS AUSPEX",
            style_id = "title",
            style = {
                font_type = header_font.font_type,
                font_size = 15,
                text_color = COLOR_TEXT,
                default_text_color = COLOR_TEXT,
                text_horizontal_alignment = "left",
                text_vertical_alignment = "center",
                horizontal_alignment = "left",
                vertical_alignment = "top",
                size = { PANEL_WIDTH - 24, 26 },
                offset = { 12, 5, 4 },
            },
        },
        {
            pass_type = "text",
            style_id = "armoury_label",
            value = "ARMOURY",
            visibility_function = function(content) return content.refresh_active ~= true end,
            style = text_style(12, 39, 76, 22, 11, COLOR_GOLD, "left"),
        },
        {
            pass_type = "text",
            value_id = "armoury_detail",
            value = "Scanning...",
            style_id = "armoury_detail",
            visibility_function = function(content) return content.refresh_active ~= true end,
            style = text_style(92, 39, 155, 22, 11, COLOR_MUTED, "left"),
        },
        {
            pass_type = "text",
            value_id = "armoury_timer",
            value = "--",
            style_id = "armoury_timer",
            visibility_function = function(content) return content.refresh_active ~= true and content.armoury_buy_visible ~= true end,
            style = text_style(246, 39, 102, 22, 11, COLOR_TEXT, "right"),
        },
        {
            pass_type = "text",
            value_id = "armoury_timer",
            value = "--",
            style_id = "armoury_timer_buy",
            visibility_function = function(content) return content.refresh_active ~= true and content.armoury_buy_visible == true end,
            -- Keep the countdown visible beside BUY / CONFIRM instead of replacing it.
            -- Right edge = 276, leaving a 6 px gutter before the button at x=282.
            style = text_style(196, 39, 80, 22, 10, COLOR_TEXT, "right"),
        },
        {
            pass_type = "text",
            style_id = "melk_label",
            value = "SIRE MELK'S",
            visibility_function = function(content) return content.refresh_active ~= true end,
            style = text_style(12, 65, 82, 22, 11, COLOR_GOLD, "left"),
        },
        {
            pass_type = "text",
            value_id = "melk_detail",
            value = "Scanning...",
            style_id = "melk_detail",
            visibility_function = function(content) return content.refresh_active ~= true end,
            style = text_style(98, 65, 149, 22, 11, COLOR_MUTED, "left"),
        },
        {
            pass_type = "text",
            value_id = "melk_timer",
            value = "--",
            style_id = "melk_timer",
            visibility_function = function(content) return content.refresh_active ~= true and content.melk_buy_visible ~= true end,
            style = text_style(246, 65, 102, 22, 11, COLOR_TEXT, "right"),
        },
        {
            pass_type = "text",
            value_id = "melk_timer",
            value = "--",
            style_id = "melk_timer_buy",
            visibility_function = function(content) return content.refresh_active ~= true and content.melk_buy_visible == true end,
            -- Match the Armoury row: countdown stays readable immediately left of BUY.
            style = text_style(196, 65, 80, 22, 10, COLOR_TEXT, "right"),
        },
        {
            pass_type = "text",
            value_id = "refresh_line1",
            value = "",
            style_id = "refresh_line1",
            visibility_function = function(content) return content.refresh_active == true and content.refresh_line1 ~= "" end,
            style = text_style(12, 39, 260, 22, 10, COLOR_MATCH, "left"),
        },
        {
            pass_type = "text",
            value_id = "refresh_line2",
            value = "",
            style_id = "refresh_line2",
            visibility_function = function(content) return content.refresh_active == true and content.refresh_line2 ~= "" end,
            style = text_style(12, 65, 260, 22, 10, COLOR_MATCH, "left"),
        },
        {
            pass_type = "hotspot",
            content_id = "refresh_buy1_hotspot",
            style_id = "refresh_buy1_hotspot",
            content = { use_is_focused = false },
            visibility_function = function(content) return (content.refresh_active == true and content.refresh_buy1_visible == true) or (content.refresh_active ~= true and content.armoury_buy_visible == true) end,
            style = {
                horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, 39, 8 },
                anim_focus_speed = 8, anim_hover_speed = 8, anim_input_speed = 8, anim_select_speed = 8,
                on_hover_sound = UISoundEvents.default_mouse_hover, on_pressed_sound = UISoundEvents.default_click,
            },
        },
        {
            pass_type = "texture", style_id = "refresh_buy1_bg", value = "content/ui/materials/backgrounds/default_square",
            visibility_function = function(content) return (content.refresh_active == true and content.refresh_buy1_visible == true) or (content.refresh_active ~= true and content.armoury_buy_visible == true) end,
            change_function = buy_visual_change,
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, 39, 5 }, color = { 245, 34, 55, 32 }, ca_role = "background", ca_text_id = "refresh_buy1_text", ca_hotspot_id = "refresh_buy1_hotspot" },
        },
        {
            pass_type = "texture", style_id = "refresh_buy1_frame", value = "content/ui/materials/frames/frame_tile_2px",
            visibility_function = function(content) return (content.refresh_active == true and content.refresh_buy1_visible == true) or (content.refresh_active ~= true and content.armoury_buy_visible == true) end,
            change_function = buy_visual_change,
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, 39, 6 }, color = { 255, 216, 196, 90 }, ca_role = "frame", ca_text_id = "refresh_buy1_text", ca_hotspot_id = "refresh_buy1_hotspot" },
        },
        {
            pass_type = "text", value_id = "refresh_buy1_text", value = "BUY", style_id = "refresh_buy1_text",
            visibility_function = function(content) return (content.refresh_active == true and content.refresh_buy1_visible == true) or (content.refresh_active ~= true and content.armoury_buy_visible == true) end,
            change_function = buy_visual_change,
            style = { font_type = body_font.font_type, font_size = 9, text_color = { 255, 255, 255, 255 }, default_text_color = { 255, 255, 255, 255 }, text_horizontal_alignment = "center", text_vertical_alignment = "center", horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, 39, 7 }, ca_role = "text", ca_text_id = "refresh_buy1_text", ca_hotspot_id = "refresh_buy1_hotspot" },
        },
        {
            pass_type = "hotspot",
            content_id = "refresh_buy2_hotspot",
            style_id = "refresh_buy2_hotspot",
            content = { use_is_focused = false },
            visibility_function = function(content) return (content.refresh_active == true and content.refresh_buy2_visible == true) or (content.refresh_active ~= true and content.melk_buy_visible == true) end,
            style = {
                horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, 65, 8 },
                anim_focus_speed = 8, anim_hover_speed = 8, anim_input_speed = 8, anim_select_speed = 8,
                on_hover_sound = UISoundEvents.default_mouse_hover, on_pressed_sound = UISoundEvents.default_click,
            },
        },
        {
            pass_type = "texture", style_id = "refresh_buy2_bg", value = "content/ui/materials/backgrounds/default_square",
            visibility_function = function(content) return (content.refresh_active == true and content.refresh_buy2_visible == true) or (content.refresh_active ~= true and content.melk_buy_visible == true) end,
            change_function = buy_visual_change,
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, 65, 5 }, color = { 245, 34, 55, 32 }, ca_role = "background", ca_text_id = "refresh_buy2_text", ca_hotspot_id = "refresh_buy2_hotspot" },
        },
        {
            pass_type = "texture", style_id = "refresh_buy2_frame", value = "content/ui/materials/frames/frame_tile_2px",
            visibility_function = function(content) return (content.refresh_active == true and content.refresh_buy2_visible == true) or (content.refresh_active ~= true and content.melk_buy_visible == true) end,
            change_function = buy_visual_change,
            style = { horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, 65, 6 }, color = { 255, 216, 196, 90 }, ca_role = "frame", ca_text_id = "refresh_buy2_text", ca_hotspot_id = "refresh_buy2_hotspot" },
        },
        {
            pass_type = "text", value_id = "refresh_buy2_text", value = "BUY", style_id = "refresh_buy2_text",
            visibility_function = function(content) return (content.refresh_active == true and content.refresh_buy2_visible == true) or (content.refresh_active ~= true and content.melk_buy_visible == true) end,
            change_function = buy_visual_change,
            style = { font_type = body_font.font_type, font_size = 9, text_color = { 255, 255, 255, 255 }, default_text_color = { 255, 255, 255, 255 }, text_horizontal_alignment = "center", text_vertical_alignment = "center", horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, 65, 7 }, ca_role = "text", ca_text_id = "refresh_buy2_text", ca_hotspot_id = "refresh_buy2_hotspot" },
        },
}

-- Reserve a generous number of lightweight row passes, but only reveal the rows
-- that actually exist. This lets the Mourningstar panel show every operative/store
-- with an actionable Curio at once instead of paging two results at a time.
panel_passes[#panel_passes + 1] = {
    pass_type = "text",
    value_id = "extra_header",
    value = "AVAILABLE TO BUY",
    style_id = "extra_header",
    visibility_function = function(content) return (tonumber(content.extra_row_count) or 0) > 0 end,
    style = text_style(12, EXTRA_HEADER_Y, PANEL_WIDTH - 24, EXTRA_HEADER_HEIGHT, 9, COLOR_GOLD, "left"),
}

for i = 1, MAX_EXTRA_ROWS do
    local row_y = EXTRA_ROW_START_Y + (i - 1) * EXTRA_ROW_HEIGHT
    local prefix = "extra_row" .. i
    local line_id = prefix .. "_line"
    local hotspot_id = prefix .. "_hotspot"
    local text_id = prefix .. "_buy_text"

    panel_passes[#panel_passes + 1] = {
        pass_type = "text",
        value_id = line_id,
        value = "",
        style_id = line_id,
        visibility_function = function(content) return content[prefix .. "_visible"] == true end,
        style = text_style(12, row_y, 260, 22, 9, COLOR_MATCH, "left"),
    }
    panel_passes[#panel_passes + 1] = {
        pass_type = "hotspot",
        content_id = hotspot_id,
        style_id = hotspot_id,
        content = { use_is_focused = false },
        visibility_function = function(content) return content[prefix .. "_buy_visible"] == true end,
        style = {
            horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, row_y, 8 },
            anim_focus_speed = 8, anim_hover_speed = 8, anim_input_speed = 8, anim_select_speed = 8,
            on_hover_sound = UISoundEvents.default_mouse_hover, on_pressed_sound = UISoundEvents.default_click,
        },
    }
    panel_passes[#panel_passes + 1] = {
        pass_type = "texture", style_id = prefix .. "_bg", value = "content/ui/materials/backgrounds/default_square",
        visibility_function = function(content) return content[prefix .. "_buy_visible"] == true end,
        change_function = buy_visual_change,
        style = { horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, row_y, 5 }, color = { 245, 34, 55, 32 }, ca_role = "background", ca_text_id = text_id, ca_hotspot_id = hotspot_id },
    }
    panel_passes[#panel_passes + 1] = {
        pass_type = "texture", style_id = prefix .. "_frame", value = "content/ui/materials/frames/frame_tile_2px",
        visibility_function = function(content) return content[prefix .. "_buy_visible"] == true end,
        change_function = buy_visual_change,
        style = { horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, row_y, 6 }, color = { 255, 216, 196, 90 }, ca_role = "frame", ca_text_id = text_id, ca_hotspot_id = hotspot_id },
    }
    panel_passes[#panel_passes + 1] = {
        pass_type = "text", value_id = text_id, value = "BUY", style_id = text_id,
        visibility_function = function(content) return content[prefix .. "_buy_visible"] == true end,
        change_function = buy_visual_change,
        style = { font_type = body_font.font_type, font_size = 9, text_color = { 255, 255, 255, 255 }, default_text_color = { 255, 255, 255, 255 }, text_horizontal_alignment = "center", text_vertical_alignment = "center", horizontal_alignment = "left", vertical_alignment = "top", size = { 66, 22 }, offset = { 282, row_y, 7 }, ca_role = "text", ca_text_id = text_id, ca_hotspot_id = hotspot_id },
    }
end

local widget_definitions = {
    panel = UIWidget.create_definition(panel_passes, "panel"),
}

local Definitions = {
    scenegraph_definition = scenegraph_definition,
    widget_definitions = widget_definitions,
}

local CuriosAuspexHubWidget = class("CuriosAuspexHubWidget", "HudElementBase")

function CuriosAuspexHubWidget:init(parent, draw_layer, start_scale)
    CuriosAuspexHubWidget.super.init(self, parent, draw_layer, start_scale, Definitions)
    self._ca_visible = false
    self._ca_position_seeded = false
    self._ca_custom_hud_owned = false
    self._ca_last_manual_x = nil
    self._ca_last_manual_y = nil
    self._ca_last_position_scale = nil
    self._ca_widget_scale = nil
    self._ca_panel_width = PANEL_WIDTH
    self._ca_panel_height = PANEL_HEIGHT

    local widget = self._widgets_by_name.panel
    local content = widget and widget.content
    if content and content.refresh_buy1_hotspot and content.refresh_buy2_hotspot then
        content.refresh_buy1_hotspot.pressed_callback = function()
            if content.refresh_active == true then
                mod:_handle_hub_buy_press(1)
            else
                mod:_handle_hub_live_buy_press("A")
            end
        end
        content.refresh_buy2_hotspot.pressed_callback = function()
            if content.refresh_active == true then
                mod:_handle_hub_buy_press(2)
            else
                mod:_handle_hub_live_buy_press("M")
            end
        end
        content.refresh_buy1_hotspot.disabled = true
        content.refresh_buy2_hotspot.disabled = true
    end

    self._ca_cursor_pushed = false
    for i = 1, MAX_EXTRA_ROWS do
        local index = i
        local hotspot = content and content["extra_row" .. index .. "_hotspot"]
        if hotspot then
            hotspot.pressed_callback = function()
                if content.refresh_active == true then
                    mod:_handle_hub_buy_press(index + 2)
                else
                    mod:_handle_hub_roster_buy_press(content["extra_row" .. index .. "_target"])
                end
            end
            hotspot.disabled = true
        end
    end
end

function CuriosAuspexHubWidget:_set_interaction_cursor(active)
    active = active == true
    if active == self._ca_cursor_pushed then
        return
    end

    local hud = self._parent

    if active then
        -- A visible OS/Stingray cursor is not enough for Darktide UI hotspots.
        -- The HUD renderer reads the View input service, and that service only
        -- starts producing cursor/hotspot presses after Managers.input's native
        -- cursor stack is pushed. UIHud owns the canonical wrapper for that path.
        if not hud or type(hud._activate_mouse_cursor) ~= "function" then
            mod:warning("[CA] Mourningstar widget cannot acquire interactive HUD cursor: UIHud cursor API unavailable")
            return
        end

        local already_owned = hud._using_cursor == true
        if not already_owned then
            local ok, err = pcall(hud._activate_mouse_cursor, hud)
            if not ok or hud._using_cursor ~= true then
                mod:warning("[CA] Mourningstar widget could not push Darktide's interactive HUD cursor: %s", tostring(err or "unknown"))
                return
            end
            self._ca_parent_cursor_owned = true
        else
            -- Never pop a cursor that another HUD system already owned.
            self._ca_parent_cursor_owned = false
        end

        self._ca_cursor_pushed = true
        Managers.event:trigger("event_set_communication_wheel_state", "camera_lock")
        mod:info("[CA] Mourningstar widget interactive HUD cursor ACTIVE")
    else
        if self._ca_cursor_pushed then
            Managers.event:trigger("event_set_communication_wheel_state", "inactive")

            if self._ca_parent_cursor_owned and hud and type(hud._deactivate_mouse_cursor) == "function" then
                local ok, err = pcall(hud._deactivate_mouse_cursor, hud)
                if not ok then
                    mod:warning("[CA] Mourningstar widget could not pop Darktide's HUD cursor cleanly: %s", tostring(err or "unknown"))
                end
            end

            mod:info("[CA] Mourningstar widget interactive HUD cursor INACTIVE")
        end

        self._ca_parent_cursor_owned = false
        self._ca_cursor_pushed = false
        self._ca_pointer_probe_logged = false
    end
end

-- Tell UIHud that this element owns input while the hold key is active. This is
-- deliberately redundant with UIHud._using_cursor so gameplay input stays gated
-- even across the frame where the cursor stack changes state.
function CuriosAuspexHubWidget:using_input()
    return self._ca_cursor_pushed == true
end

function CuriosAuspexHubWidget:destroy(ui_renderer)
    self:_set_interaction_cursor(false)
    CuriosAuspexHubWidget.super.destroy(self, ui_renderer)
end

local function detail_color(state, match)
    if match then
        return COLOR_MATCH
    elseif state == "error" then
        return COLOR_ERROR
    elseif state == "scanning" then
        return COLOR_SCAN
    end
    return COLOR_MUTED
end

local BASE_LAYOUT = {
    background = { size = { 360, 96 }, offset = { 0, 0, 0 } },
    frame_top = { size = { 360, 1 }, offset = { 0, 0, 2 } },
    frame_bottom = { size = { 360, 1 }, offset = { 0, 95, 2 } },
    frame_left = { size = { 1, 96 }, offset = { 0, 0, 2 } },
    frame_right = { size = { 1, 96 }, offset = { 359, 0, 2 } },
    accent = { size = { 3, 94 }, offset = { 1, 1, 3 } },
    divider = { size = { 336, 1 }, offset = { 12, 34, 3 } },
    title = { size = { 336, 26 }, offset = { 12, 5, 4 }, font_size = 15 },
    armoury_label = { size = { 76, 22 }, offset = { 12, 39, 4 }, font_size = 11 },
    armoury_detail = { size = { 155, 22 }, offset = { 92, 39, 4 }, font_size = 11 },
    armoury_timer = { size = { 102, 22 }, offset = { 246, 39, 4 }, font_size = 11 },
    armoury_timer_buy = { size = { 80, 22 }, offset = { 196, 39, 4 }, font_size = 10 },
    melk_label = { size = { 82, 22 }, offset = { 12, 65, 4 }, font_size = 11 },
    melk_detail = { size = { 149, 22 }, offset = { 98, 65, 4 }, font_size = 11 },
    melk_timer = { size = { 102, 22 }, offset = { 246, 65, 4 }, font_size = 11 },
    melk_timer_buy = { size = { 80, 22 }, offset = { 196, 65, 4 }, font_size = 10 },
    refresh_line1 = { size = { 260, 22 }, offset = { 12, 39, 4 }, font_size = 10 },
    refresh_line2 = { size = { 260, 22 }, offset = { 12, 65, 4 }, font_size = 10 },
    refresh_buy1_hotspot = { size = { 66, 22 }, offset = { 282, 39, 8 } },
    refresh_buy1_bg = { size = { 66, 22 }, offset = { 282, 39, 5 } },
    refresh_buy1_frame = { size = { 66, 22 }, offset = { 282, 39, 6 } },
    refresh_buy1_text = { size = { 66, 22 }, offset = { 282, 39, 7 }, font_size = 9 },
    refresh_buy2_hotspot = { size = { 66, 22 }, offset = { 282, 65, 8 } },
    refresh_buy2_bg = { size = { 66, 22 }, offset = { 282, 65, 5 } },
    refresh_buy2_frame = { size = { 66, 22 }, offset = { 282, 65, 6 } },
    refresh_buy2_text = { size = { 66, 22 }, offset = { 282, 65, 7 }, font_size = 9 },
    extra_header = { size = { 336, EXTRA_HEADER_HEIGHT }, offset = { 12, EXTRA_HEADER_Y, 4 }, font_size = 9 },
}

for i = 1, MAX_EXTRA_ROWS do
    local row_y = EXTRA_ROW_START_Y + (i - 1) * EXTRA_ROW_HEIGHT
    local prefix = "extra_row" .. i
    BASE_LAYOUT[prefix .. "_line"] = { size = { 260, 22 }, offset = { 12, row_y, 4 }, font_size = 9 }
    BASE_LAYOUT[prefix .. "_hotspot"] = { size = { 66, 22 }, offset = { 282, row_y, 8 } }
    BASE_LAYOUT[prefix .. "_bg"] = { size = { 66, 22 }, offset = { 282, row_y, 5 } }
    BASE_LAYOUT[prefix .. "_frame"] = { size = { 66, 22 }, offset = { 282, row_y, 6 } }
    BASE_LAYOUT[prefix .. "_buy_text"] = { size = { 66, 22 }, offset = { 282, row_y, 7 }, font_size = 9 }
end

local function apply_scaled_style(style, base, scale)
    if not style or not base then
        return
    end

    if base.size then
        style.size[1] = math.max(1, rounded(base.size[1] * scale))
        style.size[2] = math.max(1, rounded(base.size[2] * scale))
    end

    if base.offset then
        style.offset[1] = rounded(base.offset[1] * scale)
        style.offset[2] = rounded(base.offset[2] * scale)
        style.offset[3] = base.offset[3]
    end

    if base.font_size then
        style.font_size = math.max(8, rounded(base.font_size * scale))
    end
end

function CuriosAuspexHubWidget:_read_widget_scale()
    local percent = clamp(tonumber(mod:get("hub_widget_scale")) or 100, 50, 150)
    return percent * 0.01
end

function CuriosAuspexHubWidget:_apply_widget_scale(scale)
    if self._ca_widget_scale == scale then
        return
    end

    local scaled_width = math.max(1, rounded(PANEL_WIDTH * scale))
    local scaled_height = math.max(1, rounded(PANEL_HEIGHT * scale))

    -- Keep the root scenegraph node at its original size. Custom HUD persists the
    -- element position through that node, and resizing it caused Darktide to rebuild
    -- the node transform and lose Custom HUD's saved placement on Mourningstar entry.
    -- Only the widget passes are scaled; visually the whole panel still resizes.
    local widget = self._widgets_by_name.panel
    local style = widget and widget.style
    if style then
        for style_id, base in pairs(BASE_LAYOUT) do
            apply_scaled_style(style[style_id], base, scale)
        end
        widget.dirty = true
    end

    self._ca_widget_scale = scale
    self._ca_panel_width = scaled_width
    self._ca_panel_height = scaled_height
end

function CuriosAuspexHubWidget:_apply_dynamic_height(row_count, scale)
    row_count = math.max(0, math.min(tonumber(row_count) or 0, MAX_EXTRA_ROWS))
    local base_height = PANEL_HEIGHT
    local visual_height = base_height
    if row_count > 0 then
        visual_height = EXTRA_ROW_START_Y + row_count * EXTRA_ROW_HEIGHT + 4
    end

    local scaled_height = math.max(1, rounded(visual_height * scale))
    local widget = self._widgets_by_name.panel
    local style = widget and widget.style
    if style then
        if style.background and style.background.size then style.background.size[2] = scaled_height end
        if style.frame_bottom then style.frame_bottom.offset[2] = math.max(0, scaled_height - 1) end
        if style.frame_left and style.frame_left.size then style.frame_left.size[2] = scaled_height end
        if style.frame_right and style.frame_right.size then style.frame_right.size[2] = scaled_height end
        if style.accent and style.accent.size then style.accent.size[2] = math.max(1, scaled_height - 2) end
        widget.dirty = true
    end

    self._ca_panel_height = scaled_height
end

function CuriosAuspexHubWidget:_update_position(x_value, y_value)
    local screen_size = self:scenegraph_size("screen")
    if not screen_size then
        return false
    end

    local x_percent = clamp(tonumber(x_value) or tonumber(mod:get("hub_widget_x")) or 82, 0, 100) * 0.01
    local y_percent = clamp(tonumber(y_value) or tonumber(mod:get("hub_widget_y")) or 12, 0, 100) * 0.01
    local max_x = math.max((screen_size[1] or 1920) - (self._ca_panel_width or PANEL_WIDTH), 0)
    local max_y = math.max((screen_size[2] or 1080) - (self._ca_panel_height or PANEL_HEIGHT), 0)

    self:set_scenegraph_position("panel", math.floor(max_x * x_percent + 0.5), math.floor(max_y * y_percent + 0.5))
    return true
end

function CuriosAuspexHubWidget:_update_position_owner(scale)
    local custom_hud_owned = custom_hud_controls_position()
    local manual_x = clamp(tonumber(mod:get("hub_widget_x")) or 82, 0, 100)
    local manual_y = clamp(tonumber(mod:get("hub_widget_y")) or 12, 0, 100)

    if custom_hud_owned then
        -- Custom HUD owns the root position completely. Do not even seed a default
        -- position here: on a recreated Mourningstar HUD, seeding can run after
        -- Custom HUD restores its saved coordinates and overwrite them for the session.
        -- The scenegraph definition supplies the initial fallback for first-time users.
        self._ca_position_seeded = true
    else
        -- No Custom HUD handoff: our own X/Y settings remain the fallback. Recalculate
        -- after a scale change because the usable screen bounds changed with the panel.
        local needs_manual_update = not self._ca_position_seeded
            or self._ca_custom_hud_owned
            or self._ca_last_manual_x ~= manual_x
            or self._ca_last_manual_y ~= manual_y
            or self._ca_last_position_scale ~= scale

        if needs_manual_update then
            self._ca_position_seeded = self:_update_position(manual_x, manual_y)
        end
    end

    self._ca_custom_hud_owned = custom_hud_owned
    self._ca_last_manual_x = manual_x
    self._ca_last_manual_y = manual_y
    self._ca_last_position_scale = scale
end

-- The Mourningstar HUD can own/show Darktide's cursor while its View input
-- service still reports no usable cursor position to a HudElement hotspot.  In that
-- state the stock hotspot pass can never become hovered, so beta-test13 keeps the
-- native cursor stack for safe camera/input gating but performs the tiny Curios
-- Auspex button hit-test directly from Stingray's mouse device.  Purchase callbacks
-- still enter the exact same BUY -> CONFIRM validation path used everywhere else.
local function ca_pointer_xy(value)
    if not value then
        return nil, nil
    end

    local ok, x, y = pcall(function()
        return value[1], value[2]
    end)
    if ok and type(x) == "number" and type(y) == "number" then
        return x, y
    end

    if Vector3 and type(Vector3.to_elements) == "function" then
        local vec_ok, vx, vy = pcall(Vector3.to_elements, value)
        if vec_ok and type(vx) == "number" and type(vy) == "number" then
            return vx, vy
        end
    end

    return nil, nil
end

local function ca_mouse_device_state(input_service, inverse_scale)
    local candidates = {}
    local pressed = false

    -- Keep the View-service cursor as the first candidate when Darktide happens to
    -- provide one. This exactly mirrors the coordinate transform used by UIPasses.
    if input_service and type(input_service.get) == "function" then
        local ok_cursor, cursor = pcall(input_service.get, input_service, "cursor")
        if ok_cursor then
            local x, y = ca_pointer_xy(cursor)
            if x and y then
                candidates[#candidates + 1] = { x * inverse_scale, y * inverse_scale, "view" }
            end
        end

        local ok_pressed, view_pressed = pcall(input_service.get, input_service, "left_pressed")
        if ok_pressed and view_pressed == true then
            pressed = true
        end
    end

    -- Direct Stingray mouse state is the fallback that remains available even when
    -- the HUD View service has no cursor action bound for a gameplay HUD element.
    local mouse = rawget(_G, "Mouse")
    if mouse and type(mouse.axis_id) == "function" and type(mouse.axis) == "function" then
        local id_ok, cursor_axis = pcall(mouse.axis_id, "cursor")
        if id_ok and cursor_axis ~= nil then
            local pos_ok, pos
            if mouse.RAW ~= nil then
                pos_ok, pos = pcall(mouse.axis, cursor_axis, mouse.RAW, 3)
            end
            if not pos_ok or not pos then
                pos_ok, pos = pcall(mouse.axis, cursor_axis)
            end

            if pos_ok and pos then
                local x, y = ca_pointer_xy(pos)
                if x and y then
                    candidates[#candidates + 1] = { x * inverse_scale, y * inverse_scale, "mouse" }
                    -- Some engine/build combinations already expose cursor coordinates
                    -- in UI-space. Keeping the unscaled candidate costs almost nothing
                    -- and makes the fallback resolution-safe across those builds.
                    if inverse_scale ~= 1 then
                        candidates[#candidates + 1] = { x, y, "mouse_unscaled" }
                    end
                end
            end
        end

        if type(mouse.button_id) == "function" and type(mouse.pressed) == "function" then
            local button_ok, left_button = pcall(mouse.button_id, "left")
            if button_ok and left_button ~= nil then
                local press_ok, raw_pressed = pcall(mouse.pressed, left_button)
                if press_ok and raw_pressed == true then
                    pressed = true
                end
            end
        end
    end

    return candidates, pressed
end

local function ca_inside_button(panel_x, panel_y, button_style, pointer_x, pointer_y)
    if not button_style or not button_style.offset or not button_style.size then
        return false
    end

    local left = panel_x + (button_style.offset[1] or 0)
    local top = panel_y + (button_style.offset[2] or 0)
    local width = button_style.size[1] or 0
    local height = button_style.size[2] or 0

    return pointer_x >= left and pointer_x <= left + width
        and pointer_y >= top and pointer_y <= top + height
end

function CuriosAuspexHubWidget:_clear_manual_buy_hover(content)
    if not content then
        return
    end

    if content.refresh_buy1_hotspot then content.refresh_buy1_hotspot.ca_manual_hover = false end
    if content.refresh_buy2_hotspot then content.refresh_buy2_hotspot.ca_manual_hover = false end
    for i = 1, MAX_EXTRA_ROWS do
        local hotspot = content["extra_row" .. i .. "_hotspot"]
        if hotspot then hotspot.ca_manual_hover = false end
    end
end

function CuriosAuspexHubWidget:_manual_buy_input(ui_renderer, input_service, snapshot, extra_rows, wants_cursor)
    local widget = self._widgets_by_name.panel
    local content = widget and widget.content
    local style = widget and widget.style
    if not content or not style then
        return
    end

    self:_clear_manual_buy_hover(content)
    if not wants_cursor then
        self._ca_manual_hover_id = nil
        return
    end

    local inverse_scale = tonumber(ui_renderer and ui_renderer.inverse_scale)
        or tonumber(RESOLUTION_LOOKUP and RESOLUTION_LOOKUP.inverse_scale)
        or 1
    local candidates, pressed = ca_mouse_device_state(input_service, inverse_scale)
    if #candidates == 0 then
        if not self._ca_pointer_warning_emitted then
            self._ca_pointer_warning_emitted = true
            mod:warning("[CA] Mourningstar cursor is visible but no pointer coordinates are available for BUY hit-testing")
        end
        return
    end

    local panel_position = self:scenegraph_world_position("panel")
    local panel_x = panel_position and panel_position[1] or 0
    local panel_y = panel_position and panel_position[2] or 0
    local hovered_id, hovered_action, hovered_payload, hovered_source

    if not self._ca_pointer_probe_logged then
        local pointer = candidates[1]
        local probe_style = style.refresh_buy1_hotspot
        local probe_left = panel_x + (probe_style and probe_style.offset and probe_style.offset[1] or 0)
        local probe_top = panel_y + (probe_style and probe_style.offset and probe_style.offset[2] or 0)
        local probe_width = probe_style and probe_style.size and probe_style.size[1] or 0
        local probe_height = probe_style and probe_style.size and probe_style.size[2] or 0
        mod:info("[CA] Mourningstar pointer probe source=%s pointer=(%.1f,%.1f) panel=(%.1f,%.1f) primary_button=(%.1f,%.1f %.1fx%.1f) inverse_scale=%.4f",
            tostring(pointer[3] or "unknown"), tonumber(pointer[1]) or -1, tonumber(pointer[2]) or -1, panel_x, panel_y,
            probe_left, probe_top, probe_width, probe_height, inverse_scale)
        self._ca_pointer_probe_logged = true
    end

    local function try_button(hotspot_id, visible, disabled, action, payload)
        if hovered_id or visible ~= true or disabled == true then
            return
        end
        local button_style = style[hotspot_id]
        for index = 1, #candidates do
            local pointer = candidates[index]
            if ca_inside_button(panel_x, panel_y, button_style, pointer[1], pointer[2]) then
                hovered_id = hotspot_id
                hovered_action = action
                hovered_payload = payload
                hovered_source = pointer[3]
                break
            end
        end
    end

    if snapshot.refresh_active == true then
        try_button("refresh_buy1_hotspot", snapshot.refresh_buy1_visible == true, snapshot.refresh_buy1_disabled ~= false, "refresh", 1)
        try_button("refresh_buy2_hotspot", snapshot.refresh_buy2_visible == true, snapshot.refresh_buy2_disabled ~= false, "refresh", 2)
    else
        try_button("refresh_buy1_hotspot", snapshot.armoury_buy_visible == true, snapshot.armoury_buy_disabled ~= false, "live", "A")
        try_button("refresh_buy2_hotspot", snapshot.melk_buy_visible == true, snapshot.melk_buy_disabled ~= false, "live", "M")
    end

    if not hovered_id then
        for i = 1, math.min(#extra_rows, MAX_EXTRA_ROWS) do
            local row = extra_rows[i]
            try_button("extra_row" .. i .. "_hotspot", row and row.buy_visible == true, not row or row.buy_disabled ~= false,
                snapshot.refresh_active == true and "refresh" or "roster",
                snapshot.refresh_active == true and (i + 2) or row)
            if hovered_id then break end
        end
    end

    if hovered_id then
        local hotspot = content[hovered_id]
        if hotspot then hotspot.ca_manual_hover = true end
    end

    if hovered_id ~= self._ca_manual_hover_id then
        if hovered_id then
            self:_play_sound(UISoundEvents.default_mouse_hover)
        end
        self._ca_manual_hover_id = hovered_id
    end

    if not hovered_id or not pressed then
        return
    end

    self:_play_sound(UISoundEvents.default_click)
    mod:info("[CA] Mourningstar manual BUY click accepted button=%s pointer=%s", tostring(hovered_id), tostring(hovered_source or "unknown"))

    if hovered_action == "refresh" then
        mod:_handle_hub_buy_press(hovered_payload)
    elseif hovered_action == "live" then
        mod:_handle_hub_live_buy_press(hovered_payload)
    elseif hovered_action == "roster" then
        mod:_handle_hub_roster_buy_press(hovered_payload)
    end
end

function CuriosAuspexHubWidget:update(dt, t, ui_renderer, render_settings, input_service)
    local snapshot = mod:get_hub_widget_snapshot()
    self._ca_visible = snapshot ~= nil

    if not snapshot then
        self:_set_interaction_cursor(false)
        CuriosAuspexHubWidget.super.update(self, dt, t, ui_renderer, render_settings, input_service)
        return
    end

    local widget_scale = self:_read_widget_scale()
    self:_apply_widget_scale(widget_scale)

    local extra_rows = type(snapshot.extra_rows) == "table" and snapshot.extra_rows or {}
    local row_count = math.min(#extra_rows, MAX_EXTRA_ROWS)
    self:_apply_dynamic_height(row_count, widget_scale)
    self:_update_position_owner(widget_scale)

    local wants_cursor = mod._ca_hub_interact_held == true and snapshot.has_buy_buttons == true
    self:_set_interaction_cursor(wants_cursor)

    local widget = self._widgets_by_name.panel
    local content = widget.content
    local style = widget.style
    content.extra_row_count = row_count
    content.extra_header = snapshot.refresh_active == true and "MORE REFRESH RESULTS • HOLD INTERACT KEY" or "OTHER OPERATIVES • HOLD INTERACT KEY"

    content.refresh_active = snapshot.refresh_active == true
    if content.refresh_active then
        content.title = tostring(snapshot.refresh_title or "CURIOS AUSPEX • REFRESH RESULT")
        content.refresh_line1 = tostring(snapshot.refresh_line1 or "")
        content.refresh_line2 = tostring(snapshot.refresh_line2 or "")
        content.armoury_buy_visible = false
        content.melk_buy_visible = false
        content.refresh_buy1_visible = snapshot.refresh_buy1_visible == true
        content.refresh_buy1_text = tostring(snapshot.refresh_buy1_text or "")
        content.refresh_buy2_visible = snapshot.refresh_buy2_visible == true
        content.refresh_buy2_text = tostring(snapshot.refresh_buy2_text or "")
        if content.refresh_buy1_hotspot then
            content.refresh_buy1_hotspot.disabled = true
        end
        if content.refresh_buy2_hotspot then
            content.refresh_buy2_hotspot.disabled = true
        end

        style.title.text_color = COLOR_MATCH
        style.title.default_text_color = COLOR_MATCH
        style.refresh_line1.text_color = COLOR_MATCH
        style.refresh_line1.default_text_color = COLOR_MATCH
        style.refresh_line2.text_color = COLOR_MATCH
        style.refresh_line2.default_text_color = COLOR_MATCH
    else
        content.title = string.format("CURIOS AUSPEX  •  %s", tostring(snapshot.operative or "Operative"))
        content.refresh_line1 = ""
        content.refresh_line2 = ""
        content.refresh_buy1_visible = false
        content.refresh_buy2_visible = false
        content.armoury_buy_visible = snapshot.armoury_buy_visible == true
        content.melk_buy_visible = snapshot.melk_buy_visible == true
        content.refresh_buy1_text = tostring(snapshot.armoury_buy_text or "")
        content.refresh_buy2_text = tostring(snapshot.melk_buy_text or "")
        if content.refresh_buy1_hotspot then content.refresh_buy1_hotspot.disabled = true end
        if content.refresh_buy2_hotspot then content.refresh_buy2_hotspot.disabled = true end
        content.armoury_detail = tostring(snapshot.armoury_detail or "--")
        content.armoury_timer = tostring(snapshot.armoury_timer or "--")
        content.melk_detail = tostring(snapshot.melk_detail or "--")
        content.melk_timer = tostring(snapshot.melk_timer or "--")

        style.title.text_color = COLOR_TEXT
        style.title.default_text_color = COLOR_TEXT
        local a_color = detail_color(snapshot.armoury_state, snapshot.armoury_match)
        local m_color = detail_color(snapshot.melk_state, snapshot.melk_match)
        style.armoury_detail.text_color = a_color
        style.armoury_detail.default_text_color = a_color
        style.melk_detail.text_color = m_color
        style.melk_detail.default_text_color = m_color
    end

    for i = 1, MAX_EXTRA_ROWS do
        local prefix = "extra_row" .. i
        local row = extra_rows[i]
        local visible = row ~= nil
        content[prefix .. "_visible"] = visible
        content[prefix .. "_line"] = visible and tostring(row.line or "") or ""
        content[prefix .. "_buy_visible"] = visible and row.buy_visible == true
        content[prefix .. "_buy_text"] = visible and tostring(row.buy_text or "") or ""
        content[prefix .. "_target"] = visible and row or nil
        local hotspot = content[prefix .. "_hotspot"]
        if hotspot then
            hotspot.disabled = true
        end
    end

    widget.dirty = true
    CuriosAuspexHubWidget.super.update(self, dt, t, ui_renderer, render_settings, input_service)
    self:_manual_buy_input(ui_renderer, input_service, snapshot, extra_rows, wants_cursor)
end

function CuriosAuspexHubWidget:_draw_widgets(dt, t, input_service, ui_renderer, render_settings)
    if not self._ca_visible then
        return
    end

    CuriosAuspexHubWidget.super._draw_widgets(self, dt, t, input_service, ui_renderer, render_settings)
end

return CuriosAuspexHubWidget

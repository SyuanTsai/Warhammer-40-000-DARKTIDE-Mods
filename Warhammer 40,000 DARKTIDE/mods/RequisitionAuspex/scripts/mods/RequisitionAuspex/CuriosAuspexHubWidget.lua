local mod = get_mod("RequisitionAuspex")

local UIWorkspaceSettings = require("scripts/settings/ui/ui_workspace_settings")
local UIWidget = require("scripts/managers/ui/ui_widget")
local UIFontSettings = require("scripts/managers/ui/ui_font_settings")
local UISoundEvents = require("scripts/settings/ui/ui_sound_events")

local PANEL_WIDTH = 360
local PANEL_HEIGHT = 96 -- preserve Custom HUD's root size
local PAGE_SIZE = 4
local ROW_START = 148
local ROW_HEIGHT = 36
local EXPANDED_HEIGHT = ROW_START + PAGE_SIZE * ROW_HEIGHT + 4
local COLOR_BG = { 235, 8, 14, 11 }
local COLOR_FRAME = { 190, 118, 126, 103 }
local COLOR_GOLD = { 255, 214, 180, 74 }
local COLOR_TEXT = { 255, 216, 224, 205 }
local COLOR_MUTED = { 255, 150, 160, 145 }
local COLOR_UPGRADE = { 255, 153, 220, 171 }
local COLOR_ERROR = { 255, 232, 93, 82 }
local COLOR_BUTTON = { 245, 34, 55, 32 }
local COLOR_BUTTON_ACTIVE = { 250, 86, 60, 22 }
local COLOR_BUTTON_DISABLED = { 180, 28, 35, 29 }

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

local panel_passes, BASE_LAYOUT = {}, {}
local function add_texture(id, material, x, y, w, h, color, z, visible)
    local style = { horizontal_alignment = "left", vertical_alignment = "top", size = { w, h }, offset = { x, y, z }, color = color }
    panel_passes[#panel_passes + 1] = { pass_type = "texture", style_id = id, value = material, style = style, visibility_function = visible }
    BASE_LAYOUT[id] = { size = { w, h }, offset = { x, y, z } }
end
local function add_text(id, x, y, w, h, font, color, alignment, visible)
    panel_passes[#panel_passes + 1] = { pass_type = "text", value_id = id, value = "", style_id = id,
        style = text_style(x, y, w, h, font, color, alignment), visibility_function = visible }
    BASE_LAYOUT[id] = { size = { w, h }, offset = { x, y, 4 }, font_size = font }
end
local square = "content/ui/materials/backgrounds/default_square"
local frame = "content/ui/materials/frames/frame_tile_2px"
local function expanded(c) return c.expanded == true end
add_texture("background", square, 0, 0, 360, 96, COLOR_BG, 0)
add_texture("frame", frame, 0, 0, 360, 96, COLOR_FRAME, 2)
add_texture("divider", square, 12, 29, 336, 1, COLOR_FRAME, 3)
add_text("title", 12, 4, 336, 24, 14, COLOR_GOLD)
add_text("armoury", 12, 32, 162, 19, 11, COLOR_TEXT)
add_text("melk", 186, 32, 162, 19, 11, COLOR_TEXT)
add_text("summary", 12, 51, 336, 19, 12, COLOR_UPGRADE)
add_text("status", 12, 71, 336, 19, 10, COLOR_MUTED)

local function add_button(id, x, y, w, h, visible)
    add_texture(id .. "_bg", square, x, y, w, h, COLOR_BUTTON, 3, visible)
    add_texture(id .. "_frame", frame, x, y, w, h, COLOR_FRAME, 4, visible)
    add_text(id, x, y, w, h, 10, COLOR_TEXT, "center", visible)
    -- Text above frame; hit-test the same scaled background rectangle.
    local pass = panel_passes[#panel_passes]
    pass.style.offset[3] = 5
    BASE_LAYOUT[id].offset[3] = 5
end
add_button("all", 12, 99, 104, 23, expanded)
add_button("upgrades", 128, 99, 104, 23, expanded)
add_button("wishlist", 244, 99, 104, 23, expanded)
add_button("prev", 12, 125, 62, 20, expanded)
add_button("next", 286, 125, 62, 20, expanded)
add_text("page", 80, 125, 200, 20, 10, COLOR_MUTED, "center", expanded)
for i = 1, PAGE_SIZE do
    local prefix = "row" .. i
    local y = ROW_START + (i - 1) * ROW_HEIGHT
    local function visible(c) return c.expanded and c[prefix .. "_visible"] == true end
    add_texture(prefix .. "_divider", square, 12, y, 336, 1, COLOR_FRAME, 3, visible)
    add_text(prefix .. "_title", 12, y + 1, 250, 15, 10, COLOR_TEXT, "left", visible)
    add_text(prefix .. "_detail", 12, y + 16, 250, 17, 10, COLOR_MUTED, "left", visible)
    add_button(prefix .. "_buy", 268, y + 5, 80, 26, visible)
end
local Definitions = {
    scenegraph_definition = scenegraph_definition,
    widget_definitions = { panel = UIWidget.create_definition(panel_passes, "panel") },
}
local CuriosAuspexHubWidget = class("CuriosAuspexHubWidget", "HudElementBase")
function CuriosAuspexHubWidget:init(parent, draw_layer, start_scale)
    CuriosAuspexHubWidget.super.init(self, parent, draw_layer, start_scale, Definitions)
    self._ca_visible = false
    self._ca_cursor_pushed = false
    self._ca_panel_width = PANEL_WIDTH
    self._ca_panel_height = PANEL_HEIGHT
    self._ca_filter = "all"
    self._ca_page = 1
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

-- Reapply offsets from immutable bases: expansion cannot accumulate drift.
function CuriosAuspexHubWidget:_apply_panel_geometry(expanded_now, scale)
    local height = rounded((expanded_now and EXPANDED_HEIGHT or PANEL_HEIGHT) * scale)
    self._ca_panel_height = height
    self:_update_position_owner(scale)
    local dx, dy = 0, 0
    if expanded_now and self._ca_custom_hud_owned then
        local pos = self:scenegraph_world_position("panel")
        local origin = self:scenegraph_world_position("screen")
        local size = self:scenegraph_size("screen")
        if pos and origin and size then
            local x, y = pos[1] - origin[1], pos[2] - origin[2]
            dx = rounded(clamp(x, 0, math.max(size[1] - self._ca_panel_width, 0)) - x)
            dy = rounded(clamp(y, 0, math.max(size[2] - height, 0)) - y)
        end
    end
    local style = self._widgets_by_name.panel.style
    if self._ca_geometry_scale ~= scale or self._ca_geometry_height ~= height or self._ca_dx ~= dx or self._ca_dy ~= dy then
        for id, base in pairs(BASE_LAYOUT) do
            local st = style[id]
            apply_scaled_style(st, base, scale)
            st.offset[1] = st.offset[1] + dx
            st.offset[2] = st.offset[2] + dy
        end
        style.background.size[2] = height
        style.frame.size[2] = height
        self._ca_geometry_scale, self._ca_geometry_height, self._ca_dx, self._ca_dy = scale, height, dx, dy
    end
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
            or self._ca_last_position_height ~= self._ca_panel_height

        if needs_manual_update then
            self._ca_position_seeded = self:_update_position(manual_x, manual_y)
        end
    end

    self._ca_custom_hud_owned = custom_hud_owned
    self._ca_last_manual_x = manual_x
    self._ca_last_manual_y = manual_y
    self._ca_last_position_scale = scale
    self._ca_last_position_height = self._ca_panel_height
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

-- Return one deterministic page, without altering the cached match array.
local function page_rows(rows, filter, page)
    local filtered = {}
    for _, row in ipairs(rows) do
        if filter == "all" or (filter == "upgrades" and row.upgrade) or (filter == "wishlist" and not row.upgrade) then
            filtered[#filtered + 1] = row
        end
    end
    local pages = math.max(1, math.ceil(#filtered / PAGE_SIZE))
    page = clamp(page, 1, pages)
    local visible = {}
    for i = (page - 1) * PAGE_SIZE + 1, math.min(page * PAGE_SIZE, #filtered) do
        visible[#visible + 1] = filtered[i]
    end
    return visible, page, pages, #filtered
end

local function row_signature(row)
    if not row then return "" end
    return table.concat({ tostring(row.character_id), tostring(row.source), tostring(row.offer_id), tostring(row.stat), tostring(row.roll), tostring(row.upgrade_from), tostring(row.cost), tostring(row.wallet_type), tostring(row.buy_text), tostring(row.buy_disabled) }, "\31")
end

function CuriosAuspexHubWidget:_manual_panel_input(ui_renderer, input_service, buttons, previous)
    if not self._ca_cursor_pushed then return end
    local style = self._widgets_by_name.panel.style
    local inv = tonumber(ui_renderer and ui_renderer.inverse_scale) or tonumber(RESOLUTION_LOOKUP and RESOLUTION_LOOKUP.inverse_scale) or 1
    local candidates, pressed = ca_mouse_device_state(input_service, inv)
    local pos = self:scenegraph_world_position("panel")
    if not pos then return end
    local hovered
    -- Prefer the established View cursor, then the existing raw mouse fallback.
    for _, pointer in ipairs(candidates) do
        for _, button in ipairs(buttons) do
            if not button.disabled and ca_inside_button(pos[1], pos[2], style[button.id .. "_bg"], pointer[1], pointer[2]) then
                hovered = button
                break
            end
        end
        if hovered then break end
    end
    if hovered then style[hovered.id .. "_bg"].color = COLOR_BUTTON_ACTIVE end
    local id = hovered and hovered.id
    if id ~= self._ca_hover_id and id then self:_play_sound(UISoundEvents.default_mouse_hover) end
    self._ca_hover_id = id
    if not hovered or not pressed then return end
    -- Ignore any click if the visible target changed since the last drawn frame.
    if not previous or previous[id] ~= hovered.signature then return end
    self:_play_sound(UISoundEvents.default_click)
    if hovered.row then
        mod:_handle_hub_roster_buy_press(hovered.row)
        self._ca_snapshot_at = nil
    elseif id == "prev" then self._ca_page = self._ca_page - 1
    elseif id == "next" then self._ca_page = self._ca_page + 1
    else self._ca_filter, self._ca_page = id, 1 end
    self._ca_drawn_buttons = nil
    self._ca_clicked = true
end

function CuriosAuspexHubWidget:update(dt, t, ui_renderer, render_settings, input_service)
    local now = Application.time_since_launch()
    local held = mod._ca_hub_interact_held == true
    if not self._ca_snapshot_at or now - self._ca_snapshot_at >= 0.2 or self._ca_last_held ~= held or mod._ca_runtime_enabled == false or mod:get("hub_widget_enabled") == false then
        self._ca_snapshot = mod:get_hub_widget_snapshot()
        self._ca_snapshot_at = now
    end
    self._ca_last_held = held
    local snapshot = self._ca_snapshot
    self._ca_visible = snapshot ~= nil
    if not snapshot then
        self:_set_interaction_cursor(false)
        self._ca_drawn_buttons = nil
        self._ca_frame_buttons = nil
        self._ca_expanded = false
        CuriosAuspexHubWidget.super.update(self, dt, t, ui_renderer, render_settings, input_service)
        return
    end
    local expanded_now = held and (#snapshot.rows > 0 or self._ca_expanded == true)
    self._ca_expanded = expanded_now
    self:_set_interaction_cursor(expanded_now)
    local scale = self:_read_widget_scale()
    self:_apply_widget_scale(scale)
    self:_apply_panel_geometry(expanded_now, scale)
    local widget = self._widgets_by_name.panel
    local c, st = widget.content, widget.style
    c.expanded = expanded_now
    c.title = "CURIOS AUSPEX"
    c.armoury = "ARMOURY: " .. tostring(snapshot.armoury_timer or "--")
    c.melk = "MELK: " .. tostring(snapshot.melk_timer or "--")
    c.summary = string.format("%d matches  /  %d upgrades", #snapshot.rows, snapshot.upgrades)
    c.status = snapshot.status
    local status_color = snapshot.status_kind == "success" and COLOR_UPGRADE or snapshot.status_kind == "warning" and COLOR_ERROR or COLOR_MUTED
    st.status.text_color, st.status.default_text_color = status_color, status_color
    local buttons, signatures = {}, {}
    local pos = self:scenegraph_world_position("panel")
    local geometry = tostring(pos and pos[1]) .. ":" .. tostring(pos and pos[2]) .. ":" .. tostring(scale) .. ":" .. tostring(self._ca_dx) .. ":" .. tostring(self._ca_dy)
    local function button(id, text, disabled, selected, row)
        c[id] = text
        st[id .. "_bg"].color = disabled and COLOR_BUTTON_DISABLED or selected and COLOR_BUTTON_ACTIVE or COLOR_BUTTON
        local color = disabled and COLOR_MUTED or COLOR_TEXT
        st[id].text_color, st[id].default_text_color = color, color
        local sig = geometry .. ":" .. self._ca_filter .. ":" .. self._ca_page .. ":" .. id .. ":" .. tostring(disabled) .. ":" .. row_signature(row)
        buttons[#buttons + 1] = { id = id, disabled = disabled, signature = sig, row = row }
        signatures[id] = sig
    end
    if expanded_now then
        local visible, page, pages, count = page_rows(snapshot.rows, self._ca_filter, self._ca_page)
        self._ca_page = page
        c.status = snapshot.status == "Hold interact key for matches" and "Release key to collapse" or snapshot.status
        button("all", "ALL (" .. #snapshot.rows .. ")", false, self._ca_filter == "all")
        button("upgrades", "UPGRADES (" .. snapshot.upgrades .. ")", false, self._ca_filter == "upgrades")
        button("wishlist", "WISHLIST (" .. (#snapshot.rows - snapshot.upgrades) .. ")", false, self._ca_filter == "wishlist")
        button("prev", "PREV", page <= 1)
        button("next", "NEXT", page >= pages)
        c.page = count == 0 and "No matches in filter" or string.format("%d / %d  (%d offers)", page, pages, count)
        for i = 1, PAGE_SIZE do
            local row, prefix = visible[i], "row" .. i
            c[prefix .. "_visible"] = row ~= nil
            if row then
                c[prefix .. "_title"] = row.title
                c[prefix .. "_detail"] = row.detail .. " / " .. row.price
                local color = row.upgrade and COLOR_UPGRADE or COLOR_TEXT
                st[prefix .. "_detail"].text_color, st[prefix .. "_detail"].default_text_color = color, color
                button(prefix .. "_buy", row.buy_text, row.buy_disabled, row.buy_text == "CONFIRM", row)
            end
        end
    else
        self._ca_drawn_buttons = nil
        self._ca_hover_id = nil
    end
    widget.dirty = true
    CuriosAuspexHubWidget.super.update(self, dt, t, ui_renderer, render_settings, input_service)
    self._ca_clicked = false
    self:_manual_panel_input(ui_renderer, input_service, buttons, self._ca_drawn_buttons)
    self._ca_frame_buttons = expanded_now and not self._ca_clicked and signatures or nil
end

function CuriosAuspexHubWidget:_draw_widgets(dt, t, input_service, ui_renderer, render_settings)
    if not self._ca_visible then return end
    CuriosAuspexHubWidget.super._draw_widgets(self, dt, t, input_service, ui_renderer, render_settings)
    self._ca_drawn_buttons = self._ca_frame_buttons
end

return CuriosAuspexHubWidget

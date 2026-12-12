local mod = get_mod("Replays")

local W = {}

W.CLASS_NAME = "HudElementSmartTagging"

W.ORDER = { "swap", "thirdperson", "fwd10", "hud", "cursor", "outlines", "back10", "freecam" }

W.ANGLES = {
	swap = math.pi,
	thirdperson = math.pi * 0.75,
	fwd10 = math.pi * 0.5,
	hud = math.pi * 0.25,
	cursor = 0,
	outlines = -math.pi * 0.25,
	back10 = -math.pi * 0.5,
	freecam = -math.pi * 0.75,
}

W.SAFE_ICON = "content/ui/materials/hud/communication_wheel/icons/for_the_emperor"

W.ICONS = {
	swap = "content/ui/materials/icons/system/escape/social",
	thirdperson = "content/ui/materials/icons/item_types/poses",
	hud = "content/ui/materials/icons/system/escape/credits",
	outlines = "content/ui/materials/icons/system/escape/social_empty",
	freecam = "content/ui/materials/icons/throwables/hud/cryptic_servo_skull_order_shooting",
	cursor = "content/ui/materials/buttons/double_arrow",
	back10 = "content/ui/materials/buttons/double_arrow",
	fwd10 = "content/ui/materials/buttons/double_arrow",
}

W.ARROW_UVS = {
	back10 = { { 0, 0 }, { 1, 1 } },
	fwd10 = { { 1, 0 }, { 0, 1 } },
}

W.SKIPS = { back10 = true, fwd10 = true }

W.LABEL_KEYS = {
	swap = "wheel_player_swap",
	thirdperson = "menu_thirdperson",
	hud = "bar_hud",
	outlines = "menu_outlines",
	freecam = "free_cam_keybind",
	cursor = "toggle_cursor_keybind",
	back10 = "back_10_keybind",
	fwd10 = "forward_10_keybind",
}

W.SKIP_SIGNS = { back10 = "-", fwd10 = "+" }

W.GLYPHS = { cursor = "\238\129\163" }

W.LABELLED = { swap = true, back10 = true, fwd10 = true }

W.L = {
	icon_size = 60,
	icon_offset = -16,
	arrow_width = 46,
	arrow_height = 40,
	text_width = 128,
	text_height = 26,
	text_offset = 30,
	font_size = 20,
	glyph_font_size = 56,
	center_width = 230,
	center_font_size = 28,
}

W.state = {
	options = nil,
	options_ready = false,
	labels = {},
	held = nil,
	repeat_at = nil,
	clicked = false,
}

function W.bar()
	return mod.rec.bar
end

function W.play()
	return mod.rec.playback
end

function W.icons_ready()
	local UI = mod.rec.ui

	for i = 1, #W.ORDER do
		if not UI.picture_ready("material", W.ICONS[W.ORDER[i]]) then
			return false
		end
	end

	return true
end

function W.options()
	local st = W.state

	if st.options and (st.options_ready or not W.icons_ready()) then
		return st.options
	end

	local UI = mod.rec.ui
	local ready = true
	local options = {}

	for i = 1, #W.ORDER do
		local id = W.ORDER[i]
		local icon = W.ICONS[id]
		local loaded = UI.picture_ready("material", icon)

		ready = ready and loaded
		options[i] = {
			replays_id = id,
			icon = loaded and icon or W.SAFE_ICON,
			display_name = W.LABEL_KEYS[id],
			start_angle = W.ANGLES[id] - (i - 1) * math.pi / 4,
		}
	end

	st.options = options
	st.options_ready = ready

	return options
end

function W.localized(key)
	local labels = W.state.labels
	local text = labels[key]

	if not text then
		text = mod:localize(key)
		labels[key] = text
	end

	return text
end

function W.label(id)
	if id == "swap" then
		local M = mod.rec.menu

		return M and M.view_name() or ""
	end

	local key = W.LABEL_KEYS[id]

	if id == "thirdperson" then
		local play = W.play()
		local bar = W.bar()

		if play and play.view_style == "maya" and not (bar and bar.in_free_cam(play)) then
			key = "menu_mayamode"
		end
	end

	return W.localized(key)
end

function W.slice_label(id)
	local sign = W.SKIP_SIGNS[id]

	if sign then
		return sign .. W.localized("wheel_ten_seconds")
	end

	if id == "swap" then
		return W.label(id)
	end

	return W.GLYPHS[id] or ""
end

function W.pass_style(widget, value_id)
	local passes = widget.passes

	if type(passes) ~= "table" then
		return nil
	end

	for i = 1, #passes do
		local pass = passes[i]

		if pass.value_id == value_id and pass.style_id then
			return widget.style[pass.style_id]
		end
	end

	return nil
end

function W.adopt(element)
	local options = W.options()

	if rawget(element, "replays_wheel") == options then
		return false
	end

	element:_populate_wheel(options)
	rawset(element, "replays_wheel", options)

	local entries = rawget(element, "_entries")
	local L = W.L
	local UIFontSettings = require("scripts/managers/ui/ui_font_settings")

	for i = 1, #entries do
		local entry = entries[i]
		local widget = entry.widget
		local option = entry.option
		local icon = W.pass_style(widget, "icon")
		local text = W.pass_style(widget, "text")

		if option and icon then
			local size = (W.SKIPS[option.replays_id] or W.GLYPHS[option.replays_id] or option.icon == W.SAFE_ICON) and 0 or L.icon_size

			icon.size = { size, size }
			icon.offset = { 0, W.LABELLED[option.replays_id] and L.icon_offset or 0, 3 }
		end

		if option and text then
			text.size = { L.text_width, W.GLYPHS[option.replays_id] and L.icon_size or L.text_height }
			text.horizontal_alignment = "center"
			text.vertical_alignment = "center"
			text.text_horizontal_alignment = "center"
			text.text_vertical_alignment = "center"
			text.offset = { 0, W.GLYPHS[option.replays_id] and 0 or L.text_offset, 5 }
			text.font_type = UIFontSettings.hud_body.font_type
			text.font_size = L.font_size
		end

		entry.replays_text = nil
	end

	W.state.held = nil
	W.state.clicked = false

	return true
end

function W.fit(ui_renderer, style, text, font_size, width)
	local UI = mod.rec.ui

	style.font_size = UI.fitted_size(ui_renderer, text, style.font_type, font_size, width)
end

function W.refresh_texts(element, ui_renderer)
	local entries = rawget(element, "_entries")

	if type(entries) ~= "table" then
		return false
	end

	local L = W.L

	for i = 1, #entries do
		local entry = entries[i]
		local option = entry.option

		if option then
			local text = W.slice_label(option.replays_id)
			local widget = entry.widget

			if entry.replays_text ~= text then
				local style = W.pass_style(widget, "text")

				entry.replays_text = text
				widget.content.text = text
				widget.dirty = true

				if style then
					W.fit(ui_renderer, style, text, W.GLYPHS[option.replays_id] and L.glyph_font_size or L.font_size, L.text_width)
				end
			end
		end
	end

	return true
end

function W.is_open()
	local element = W.state.element

	return element ~= nil and not element.destroyed and rawget(element, "_wheel_active") == true
end

function W.hovered_option(element)
	local entries = rawget(element, "_entries")

	for i = 1, #entries do
		local entry = entries[i]

		if entry.option and entry.widget.content.hotspot.force_hover then
			return entry.option
		end
	end

	return nil
end

function W.click(id, pressed, held, now)
	local st = W.state
	local bar = W.bar()

	if pressed and id and W.SKIPS[id] then
		bar.act_now(id)

		st.clicked = true
		st.held = id
		st.repeat_at = now + bar.REPEAT_DELAY

		return true
	end

	if not held then
		st.held = nil

		return false
	end

	if st.held and st.held == id and now >= st.repeat_at then
		bar.act_now(id)

		st.repeat_at = now + bar.REPEAT_SKIP_EVERY

		return true
	end

	return false
end

function W.present(element, ui_renderer, input_service)
	local hovered = W.hovered_option(element)
	local id = hovered and hovered.replays_id
	local pressed = input_service and input_service:get("left_pressed")
	local held = input_service and input_service:get("left_hold")

	W.click(id, pressed, held, Application.time_since_launch())

	if not hovered then
		return nil
	end

	local center = rawget(element, "_widgets_by_name").wheel_background
	local text = W.label(id)

	center.content.text = text

	local style = W.pass_style(center, "text")

	if style then
		W.fit(ui_renderer, style, text, W.L.center_font_size, W.L.center_width)
	end

	return id
end

function W.release(element, t)
	local st = W.state
	local entry = rawget(element, "_wheel_active") and element:_is_wheel_entry_hovered(t)
	local option = entry and entry.option
	local context = rawget(element, "_com_wheel_context")
	local clicked = st.clicked

	st.held = nil
	st.clicked = false

	if context then
		context.input_start_time = nil
		context.is_double_tap = nil
		context.instant_drew = nil
		context.camera_still_on_tag = nil
		context.simultaneous_press = nil
		context.single_tap_location_tag = nil
	end

	if not option then
		return false
	end

	local id = option.replays_id

	if W.SKIPS[id] and clicked then
		return false
	end

	if id == "swap" then
		return W.bar().act_now("next")
	end

	return W.bar().act_now(id)
end

W.arrow_color = { 255, 255, 255, 255 }

function W.draw_arrows(element, ui_renderer, render_settings)
	local progress = rawget(element, "_wheel_active_progress") or 0

	if progress <= 0 then
		return false
	end

	local UIRenderer = require("scripts/managers/ui/ui_renderer")
	local entries = rawget(element, "_entries")
	local L = W.L
	local inverse = render_settings.inverse_scale or 1
	local cx = RESOLUTION_LOOKUP.width * 0.5 * inverse
	local cy = RESOLUTION_LOOKUP.height * 0.5 * inverse
	local drawn = false

	for i = 1, #entries do
		local entry = entries[i]
		local option = entry.option
		local uvs = option and W.ARROW_UVS[option.replays_id]

		if uvs and option.icon ~= W.SAFE_ICON then
			local widget = entry.widget
			local icon = W.pass_style(widget, "icon")
			local offset = widget.offset
			local position = Vector3(cx + offset[1] - L.arrow_width * 0.5, cy + offset[2] + L.icon_offset - L.arrow_height * 0.5, (offset[3] or 0) + 10)
			local color = W.arrow_color
			local from = icon and icon.color or color

			color[1] = (from[1] or 255) * progress
			color[2], color[3], color[4] = from[2], from[3], from[4]

			UIRenderer.draw_texture_uv(ui_renderer, W.ICONS[option.replays_id], position, Vector2(L.arrow_width, L.arrow_height), uvs, color)

			drawn = true
		end
	end

	return drawn
end

function W.install()
	if W.installed then
		return
	end

	W.installed = true

	local play = W.play()
	local wheel_class = CLASS[W.CLASS_NAME]

	play.replay_hook(wheel_class, "update", function(func, self, dt, t, ui_renderer, render_settings, input_service, ...)
		W.adopt(self)
		W.refresh_texts(self, ui_renderer)

		W.state.element = self

		return func(self, dt, t, ui_renderer, render_settings, input_service, ...)
	end)

	play.replay_hook(wheel_class, "_update_wheel_presentation", function(func, self, dt, t, ui_renderer, render_settings, input_service, ...)
		func(self, dt, t, ui_renderer, render_settings, input_service, ...)

		if rawget(self, "replays_wheel") then
			W.present(self, ui_renderer, input_service)
		end
	end)

	play.replay_hook(wheel_class, "_on_com_wheel_stop_callback", function(func, self, t, ...)
		if not rawget(self, "replays_wheel") then
			return func(self, t, ...)
		end

		if self.destroyed then
			return
		end

		W.release(self, t)
	end)

	play.replay_hook(wheel_class, "_draw_widgets", function(func, self, dt, t, input_service, ui_renderer, render_settings, ...)
		func(self, dt, t, input_service, ui_renderer, render_settings, ...)

		if rawget(self, "replays_wheel") then
			W.draw_arrows(self, ui_renderer, render_settings)
		end
	end)
end

return W

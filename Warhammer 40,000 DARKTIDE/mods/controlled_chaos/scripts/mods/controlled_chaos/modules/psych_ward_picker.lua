local mod = get_mod("controlled_chaos")
local cc = mod.cc

local PsychWardPicker = {}

local MAX_VANILLA = 5
local HAVOC = MAX_VANILLA + 1
local PIP_PICKER = "difficulty_picker"
local STEPPER = "difficulty_stepper"
local STEPPER_HOTSPOTS = { "hotspot_1", "hotspot_2", "hotspot_3", "hotspot_4", "hotspot_5", "hotspot_6" }
local STEPPER_BARS = {
	difficulty_bar_1 = true,
	difficulty_bar_2 = true,
	difficulty_bar_3 = true,
	difficulty_bar_4 = true,
	difficulty_bar_5 = true,
}
local STEPPER_PIP_OFFSETS = { -40, -16, 8, 32, 56, 80 }

local _havoc_selected = false
local _active = nil

--------------------------------------------------------------------------------
-- SHARED
--------------------------------------------------------------------------------

local function _psych_ward()
	if not mod:is_enabled() then
		return nil
	end

	local psych_ward = get_mod("psych_ward")

	if psych_ward and psych_ward:is_enabled() then
		return psych_ward
	end

	return nil
end

local function _vanilla_levels()
	local levels = cc.danger_levels()

	if levels and #levels == MAX_VANILLA then
		return levels
	end

	return nil
end

local function _text_for(level)
	if level == HAVOC then
		return cc.havoc.label()
	end

	local levels = _vanilla_levels()
	local danger = levels and levels[level]

	return danger and Localize(danger.display_name) or tostring(level)
end

local function _color_for(level)
	if level == HAVOC then
		return cc.havoc.COLOR
	end

	local levels = _vanilla_levels()
	local danger = levels and levels[level]

	return danger and danger.color or nil
end

local function _tint(style_color, color)
	style_color[2] = color[2]
	style_color[3] = color[3]
	style_color[4] = color[4]
end

local function _init_last_pass(widget, ...)
	local UIPasses = cc.require("scripts/managers/ui/ui_passes")
	local pass = widget.passes[#widget.passes]
	local ui_pass = UIPasses and UIPasses[pass.pass_type]

	if ui_pass and ui_pass.init then
		local ok, data = pcall(ui_pass.init, pass, ...)

		pass.data = ok and data or {}
	else
		pass.data = pass.data or {}
	end
end

--------------------------------------------------------------------------------
-- PIP PICKER
--------------------------------------------------------------------------------

local function _pip_level(psych_ward)
	if _havoc_selected then
		return HAVOC
	end

	local level = tonumber(psych_ward:get("selected_difficulty")) or 3

	if level < 1 then
		return 1
	elseif level > MAX_VANILLA then
		return MAX_VANILLA
	end

	return level
end

local function _apply_pip(widget, level)
	local content, style = widget.content, widget.style
	local color = _color_for(level)

	content.difficulty_text = _text_for(level)
	content.current_level = level

	if color then
		content.level_color = color

		if style.difficulty_text then
			style.difficulty_text.text_color = { color[1], color[2], color[3], color[4] }
		end

		if style.accent_bar then
			style.accent_bar.color = { color[1], color[2], color[3], color[4] }
		end
	end
end

local function _havoc_pip_change(content, style)
	local active = HAVOC <= (content.current_level or 1)
	local color = active and content.level_color

	style.color[1] = active and 255 or 40

	if color then
		_tint(style.color, color)
	elseif not active then
		style.color[2] = 100
		style.color[3] = 100
		style.color[4] = 100
	end
end

local function _add_havoc_pip(widget)
	if not widget.passes or widget.style.pip_6 then
		return
	end

	local first, second = widget.style.pip_1, widget.style.pip_2

	if not first or not first.offset or not first.size or not second or not second.offset then
		return
	end

	local UIWidget = cc.require("scripts/managers/ui/ui_widget")

	if not UIWidget then
		return
	end

	local step = second.offset[1] - first.offset[1]
	local start = first.offset[1] - step / 2

	for i = 1, MAX_VANILLA do
		local pip = widget.style["pip_" .. i]

		if pip and pip.offset then
			pip.offset[1] = start + (i - 1) * step
		end
	end

	UIWidget.add_definition_pass(widget, {
		pass_type = "rect",
		style_id = "pip_6",
		change_function = _havoc_pip_change,
		style = {
			horizontal_alignment = "left",
			vertical_alignment = "top",
			size = { first.size[1], first.size[2] },
			offset = { start + MAX_VANILLA * step, first.offset[2], first.offset[3] or 2 },
			color = { 255, 100, 100, 100 },
		},
	})
	_init_last_pass(widget)

	widget.dirty = true
end

local function _setup_pip(psych_ward, widget)
	_add_havoc_pip(widget)
	_apply_pip(widget, _pip_level(psych_ward))

	widget.content.hotspot.pressed_callback = function()
		local level = _pip_level(psych_ward) % HAVOC + 1

		_havoc_selected = level == HAVOC

		psych_ward:set("selected_difficulty", _havoc_selected and MAX_VANILLA or level)
		_apply_pip(widget, level)
	end

	_active = { widget = widget, kind = "pip" }
end

--------------------------------------------------------------------------------
-- STEPPER
--------------------------------------------------------------------------------

local function _stepper_logic(pass, ui_renderer, logic_style, content, position, size)
	if content.disabled then
		return
	end

	local min_danger, max_danger = 1, HAVOC

	content.min_danger = min_danger
	content.max_danger = max_danger

	if not content.danger or content.danger < min_danger then
		content.danger = min_danger
	end

	if content.danger > max_danger then
		content.danger = max_danger
	end

	local danger = content.danger
	local input_service = ui_renderer.input_service
	local left = (content.hotspot_left and content.hotspot_left.on_released) or input_service:get("navigate_primary_left_pressed")
	local right = (content.hotspot_right and content.hotspot_right.on_released) or input_service:get("navigate_primary_right_pressed")

	if left and min_danger < danger then
		danger = danger - 1
	elseif right and danger < max_danger then
		danger = danger + 1
	end

	local hover_index = content.danger

	for i = min_danger, max_danger do
		local hotspot = content[STEPPER_HOTSPOTS[i]]

		if hotspot then
			if hotspot.on_pressed then
				danger = i

				break
			elseif hotspot.is_hover then
				hover_index = i
			end
		end
	end

	if content.last_danger ~= danger then
		content.difficulty_text = _text_for(danger)
		content.last_danger = danger
		content.danger = danger

		local on_changed = content.on_changed_callback

		if on_changed then
			on_changed()
		end
	end

	content._hover_index_1 = math.min(hover_index, danger)
	content._hover_index_2 = math.max(hover_index, danger)
	content.hover_danger = hover_index
end

local function _havoc_bar_change(content, style)
	local min_danger = content.min_danger or 1
	local max_danger = content.max_danger or HAVOC

	if min_danger > HAVOC or max_danger < HAVOC then
		style.color[1] = 127
		style.size[1] = 10
		style.size[2] = 10
	else
		if HAVOC <= (content._hover_index_1 or 0) then
			style.color[1] = 255
		elseif HAVOC <= (content._hover_index_2 or 0) then
			style.color[1] = 127
		else
			style.color[1] = 64
		end

		style.size[1] = 18
		style.size[2] = 36
	end

	_tint(style.color, cc.havoc.COLOR)
end

local function _tint_bars_on_havoc(widget)
	for i = 1, #widget.passes do
		local pass = widget.passes[i]

		if pass.style_id and STEPPER_BARS[pass.style_id] and not pass.__cc_havoc then
			local original = pass.change_function

			pass.change_function = function(content, style, animations, dt)
				if original then
					original(content, style, animations, dt)
				end

				if (content.hover_danger or content.danger) == HAVOC then
					_tint(style.color, cc.havoc.COLOR)
				end
			end

			pass.__cc_havoc = true
		end
	end
end

local function _add_havoc_bar(widget)
	if not widget.passes or widget.style.difficulty_bar_6 then
		return
	end

	local UIWidget = cc.require("scripts/managers/ui/ui_widget")

	if not UIWidget then
		return
	end

	UIWidget.add_definition_pass(widget, {
		pass_type = "rect",
		style_id = "difficulty_bar_6",
		change_function = _havoc_bar_change,
		style = {
			horizontal_alignment = "center",
			vertical_alignment = "center",
			color = { 255, 255, 255, 255 },
			size = { 18, 36 },
			offset = { STEPPER_PIP_OFFSETS[HAVOC], 15, 2 },
		},
	})
	_init_last_pass(widget, widget.content, widget.style)

	UIWidget.add_definition_pass(widget, {
		content_id = "hotspot_6",
		pass_type = "hotspot",
		style = {
			horizontal_alignment = "center",
			vertical_alignment = "center",
			size = { 24, 36 },
			offset = { STEPPER_PIP_OFFSETS[HAVOC], 15, 2 },
		},
	})
	_init_last_pass(widget, widget.content.hotspot_6, widget.style)

	for i = 1, MAX_VANILLA do
		local bar = widget.style["difficulty_bar_" .. i]

		if bar and bar.offset then
			bar.offset[1] = STEPPER_PIP_OFFSETS[i]
		end
	end

	local center = (STEPPER_PIP_OFFSETS[1] + STEPPER_PIP_OFFSETS[HAVOC]) / 2

	for i = 1, #widget.passes do
		local pass = widget.passes[i]
		local hotspot_index = pass.content_id and string.match(pass.content_id, "^hotspot_(%d)$")
		local style = pass.style_id and widget.style[pass.style_id]

		if style and style.offset then
			if hotspot_index then
				style.offset[1] = STEPPER_PIP_OFFSETS[tonumber(hotspot_index)]
			elseif pass.value_id == "difficulty_text" then
				style.offset[1] = center
			end
		end
	end

	widget.dirty = true
end

local function _setup_stepper(widget)
	local content = widget.content

	if type(content.value_id_1) == "function" and not content.__cc_havoc then
		content.value_id_1 = _stepper_logic

		if widget.passes then
			_tint_bars_on_havoc(widget)
		end

		content.__cc_havoc = true
	end

	_add_havoc_bar(widget)

	content.last_danger = nil
	content.difficulty_text = _text_for(content.danger or 1)
	_active = { widget = widget, kind = "stepper" }
end

--------------------------------------------------------------------------------
-- INTEGRATION
--------------------------------------------------------------------------------

local function _setup_picker(view)
	local psych_ward = _psych_ward()
	local widgets = view._widgets_by_name

	if not psych_ward or type(widgets) ~= "table" or not _vanilla_levels() then
		return
	end

	local pip = widgets[PIP_PICKER]
	local stepper = widgets[STEPPER]

	if pip and pip.content and pip.content.hotspot and pip.style then
		_setup_pip(psych_ward, pip)
	elseif stepper and stepper.content and stepper.style then
		_setup_stepper(stepper)
	end
end

PsychWardPicker.refresh_label = function()
	local widget = _active and _active.widget

	if not widget or not widget.content then
		return
	end

	if _active.kind == "pip" then
		if _havoc_selected then
			_apply_pip(widget, HAVOC)
		end
	elseif widget.content.danger == HAVOC then
		widget.content.difficulty_text = cc.havoc.label()
	end
end

PsychWardPicker.launch_request = function(context)
	if (Managers.state and Managers.state.game_mode) or not _psych_ward() or not _vanilla_levels() then
		return nil
	end

	return _havoc_selected or tonumber(context.challenge_level) == HAVOC
end

PsychWardPicker.register_hooks = function()
	mod:hook_safe("MainMenuView", "_setup_interactions", function(self)
		_setup_picker(self)
	end)

	mod:hook_safe("MainMenuView", "on_exit", function()
		_active = nil
	end)
end

return PsychWardPicker

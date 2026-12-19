local mod = get_mod("Replays")
local dmf = get_mod("DMF")

local UIRenderer = require("scripts/managers/ui/ui_renderer")
local UIWidget = require("scripts/managers/ui/ui_widget")
local UIResolution = require("scripts/managers/ui/ui_resolution")
local InputUtils = require("scripts/managers/input/input_utils")

local K = {}

local MOD_NAME = mod:get_name()
local OPTIONS_VIEW = "dmf_options_view"
local GRID = "settings_grid_background"
local CONTENT = "settings_grid_content_pivot"
local GROUP = "group_keybinds"
local CONTROLLER_PREFIX = "controller "
local WIDTH = 1000
local PAD = 12
local CAPTION = 34
local KEYBOARD_SPAN_W = 23
local PAD_SPAN_W = 26.25
local SPAN_H = 6.5
local HEIGHT = math.ceil(math.floor((WIDTH - PAD * 2) / KEYBOARD_SPAN_W) * SPAN_H) + PAD * 2 + CAPTION
local GAP = 20
local RESERVE = HEIGHT + GAP * 2
local FRAME = 2
local KEY_GAP = 4
local FONT = "proxima_nova_bold"
local KEY_FONT_SIZE = 16
local GLYPH_FONT_SIZE = 24
local CAPTION_FONT_SIZE = 20
local LINE_HEIGHT = 1.3
local LIST_X = 13.5

local COLOR_FRAME = { 255, 70, 76, 66 }
local COLOR_BACK = { 255, 10, 11, 12 }
local COLOR_SHELL = { 255, 22, 24, 22 }
local COLOR_KEY = { 255, 34, 37, 34 }
local COLOR_HOVER = { 255, 70, 76, 66 }
local COLOR_LIT = { 255, 226, 199, 126 }
local COLOR_LIT_HOVER = { 255, 255, 238, 190 }
local COLOR_TEXT = { 255, 140, 140, 140 }
local COLOR_LIT_TEXT = { 255, 16, 16, 16 }
local COLOR_CAPTION = { 255, 216, 216, 216 }

local KEYBOARD = {}

local function keys(y, x, list)
	for i = 1, #list do
		local item = list[i]
		local w = item[2] or 1

		if item[1] then
			KEYBOARD[#KEYBOARD + 1] = {
				name = "keyboard_" .. item[1],
				device_name = item[1],
				x = x,
				y = y,
				w = w,
				h = item[3] or 1,
				label = item[4],
			}
		end

		x = x + w
	end
end

keys(0, 0, { { "esc" }, { false, 1 }, { "f1" }, { "f2" }, { "f3" }, { "f4" }, { false, 0.5 }, { "f5" }, { "f6" }, { "f7" }, { "f8" }, { false, 0.5 }, { "f9" }, { "f10" }, { "f11" }, { "f12" } })
keys(0, 15.5, { { "print screen", 1, 1, "PrtSc" }, { "scroll lock", 1, 1, "ScrLk" }, { "pause", 1, 1, "Pause" } })
keys(1.5, 0, { { "oem_3 (~ `)" }, { "1" }, { "2" }, { "3" }, { "4" }, { "5" }, { "6" }, { "7" }, { "8" }, { "9" }, { "0" }, { "oem_minus (_ -)" }, { "oem_plus (+ =)" }, { "backspace", 2 } })
keys(1.5, 15.5, { { "insert", 1, 1, "Ins" }, { "home", 1, 1, "Home" }, { "page up", 1, 1, "PgUp" } })
keys(1.5, 19, { { "num lock", 1, 1, "Num" }, { "numpad /", 1, 1, "/" }, { "numpad *", 1, 1, "*" }, { "num -", 1, 1, "-" } })
keys(2.5, 0, { { "tab", 1.5 }, { "q" }, { "w" }, { "e" }, { "r" }, { "t" }, { "y" }, { "u" }, { "i" }, { "o" }, { "p" }, { "oem_4 ({ [)" }, { "oem_6 (} ])" }, { "oem_5 (| )", 1.5 } })
keys(2.5, 15.5, { { "delete", 1, 1, "Del" }, { "end", 1, 1, "End" }, { "page down", 1, 1, "PgDn" } })
keys(2.5, 19, { { "numpad 7", 1, 1, "7" }, { "numpad 8", 1, 1, "8" }, { "numpad 9", 1, 1, "9" }, { "numpad +", 1, 2, "+" } })
keys(3.5, 0, { { "caps lock", 1.75 }, { "a" }, { "s" }, { "d" }, { "f" }, { "g" }, { "h" }, { "j" }, { "k" }, { "l" }, { "oem_1 (: ;)" }, { "oem_7 (\" ')" }, { "enter", 2.25 } })
keys(3.5, 19, { { "numpad 4", 1, 1, "4" }, { "numpad 5", 1, 1, "5" }, { "numpad 6", 1, 1, "6" } })
keys(4.5, 0, { { "left shift", 2.25 }, { "z" }, { "x" }, { "c" }, { "v" }, { "b" }, { "n" }, { "m" }, { "oem_comma (< ,)" }, { "oem_period (> .)" }, { "oem_2 (? /)" }, { "right shift", 2.75 } })
keys(4.5, 16.5, { { "up", 1, 1, "Up" } })
keys(4.5, 19, { { "numpad 1", 1, 1, "1" }, { "numpad 2", 1, 1, "2" }, { "numpad 3", 1, 1, "3" }, { "numpad enter", 1, 2, "Enter" } })
keys(5.5, 0, { { "left ctrl", 1.25 }, { "left win", 1.25, 1, "Win" }, { "left alt", 1.25 }, { "space", 6.25 }, { "right alt", 1.25 }, { "right win", 1.25, 1, "Win" }, { "context menu", 1.25, 1, "Menu" }, { "right ctrl", 1.25 } })
keys(5.5, 15.5, { { "left", 1, 1, "Left" }, { "down", 1, 1, "Down" }, { "right", 1, 1, "Right" } })
keys(5.5, 19, { { "numpad 0", 2, 1, "0" }, { "numpad .", 1, 1, "." } })

local PAD_KEYS = {
	{ name = "left_trigger", ps4 = "l2", x = 1, y = 0, w = 2.5, h = 0.8 },
	{ name = "right_trigger", ps4 = "r2", x = 9.5, y = 0, w = 2.5, h = 0.8 },
	{ name = "left_shoulder", ps4 = "l1", x = 1, y = 0.9, w = 2.5, h = 0.7 },
	{ name = "right_shoulder", ps4 = "r1", x = 9.5, y = 0.9, w = 2.5, h = 0.7 },
	{ name = "left_thumb", ps4 = "l3", x = 1.5, y = 2.2, w = 1.6, h = 1.6 },
	{ name = "back", ps4 = "touch", x = 5, y = 2.4, w = 1.2, h = 0.7 },
	{ name = "start", ps4 = "options", x = 6.8, y = 2.4, w = 1.2, h = 0.7 },
	{ name = "y", ps4 = "triangle", x = 10, y = 2, w = 0.9, h = 0.9 },
	{ name = "x", ps4 = "square", x = 9.1, y = 2.9, w = 0.9, h = 0.9 },
	{ name = "b", ps4 = "circle", x = 10.9, y = 2.9, w = 0.9, h = 0.9 },
	{ name = "a", ps4 = "cross", x = 10, y = 3.8, w = 0.9, h = 0.9 },
	{ name = "d_up", ps4 = "d_up", x = 3.6, y = 3.9, w = 0.9, h = 0.9 },
	{ name = "d_left", ps4 = "d_left", x = 2.7, y = 4.8, w = 0.9, h = 0.9 },
	{ name = "d_right", ps4 = "d_right", x = 4.5, y = 4.8, w = 0.9, h = 0.9 },
	{ name = "d_down", ps4 = "d_down", x = 3.6, y = 5.7, w = 0.9, h = 0.8 },
	{ name = "right_thumb", ps4 = "r3", x = 7.4, y = 4.3, w = 1.6, h = 1.6 },
}
local PAD_SHELLS = {
	{ 0.5, 1.8, 12, 4.7 },
}

local SLOTS = {}

for i = 1, #PAD_KEYS do
	local key = PAD_KEYS[i]

	SLOTS[key.name] = key.name
	SLOTS[key.ps4] = key.name
end

K.binds = nil
K.first = nil
K.shown = false
K.pad = nil
K.dirty = true
K.hover = nil
K.boards = {}
K.captions = {}
K.lines = {}
K.origin = { 0, 0 }

local function paint(color, source)
	color[1] = source[1]
	color[2] = source[2]
	color[3] = source[3]
	color[4] = source[4]
end

function K.load_binds()
	local binds, first = {}, nil
	local data = dmf.options_widgets_data

	for _, list in pairs(data or {}) do
		if type(list) == "table" and list[1] and list[1].mod_name == MOD_NAME then
			local group

			for i = 1, #list do
				local entry = list[i]

				if entry.type == "group" and entry.setting_id == GROUP then
					group = i
				elseif entry.type == "keybind" then
					binds[#binds + 1] = entry.setting_id

					if group and entry.parent_index == group and not first then
						first = entry.setting_id
					end
				end
			end
		end
	end

	K.binds = binds
	K.first = first
end

function K.make_room(view)
	local categories = view._settings_category_widgets
	local list = categories and categories[view._selected_category]

	if not list then
		return
	end

	if not K.binds then
		K.load_binds()
	end

	for i = 1, #list do
		local data = list[i]
		local item = data.entry

		if item and item.mod_name == MOD_NAME and item.setting_id == K.first then
			local alignment = data.alignment_widget

			if not alignment.replays_keys then
				alignment.replays_keys = true
				alignment.size = { alignment.size[1], alignment.size[2] + RESERVE }
				alignment.vertical_alignment = "bottom"
			end

			return
		end
	end
end

function K.anchor(view)
	local entry = view._selected_category_entry
	local widgets = entry and entry.mod_name == MOD_NAME and view._settings_content_widgets
	local row

	if widgets and not K.binds then
		K.load_binds()
	end

	for i = 1, widgets and #widgets or 0 do
		local content = widgets[i].content
		local item = content and content.entry

		if item and item.mod_name == MOD_NAME and item.setting_id == K.first then
			row = widgets[i]

			break
		end
	end

	local shown = row ~= nil

	if shown ~= K.shown then
		K.shown = shown
		K.dirty = true
	end

	return row
end

local function slot_name(key)
	return SLOTS[string.gsub(string.sub(key, #CONTROLLER_PREFIX + 1), " ", "_")]
end

local function pad_global(slot)
	local device = InputUtils.last_gamepad_device_type()
	local name = slot

	if device == "ps4_controller" then
		for i = 1, #PAD_KEYS do
			if PAD_KEYS[i].name == slot then
				name = PAD_KEYS[i].ps4

				break
			end
		end
	end

	return InputUtils.local_to_global_name(name, device)
end

local function pad_glyph(slot)
	return (InputUtils.key_axis_locale(pad_global(slot)))
end

local function key_label(key)
	if key.label ~= nil then
		return key.label or nil
	end

	local index = Keyboard.button_index(key.device_name)
	local text = index and Keyboard.button_locale_name(index)

	if not text or text == "" then
		text = string.upper(key.device_name)
	end

	return text
end

local function build(pad, ui_renderer)
	local UI = mod.rec.ui
	local list = pad and PAD_KEYS or KEYBOARD
	local span = pad and PAD_SPAN_W or KEYBOARD_SPAN_W
	local unit = math.floor(math.min((WIDTH - PAD * 2) / span, (HEIGHT - PAD * 2 - CAPTION) / SPAN_H))
	local left = -span * unit * 0.5
	local passes = {
		{
			pass_type = "rect",
			style = {
				color = COLOR_FRAME,
				offset = { -WIDTH * 0.5 - FRAME, -FRAME, 0 },
				size = { WIDTH + FRAME * 2, HEIGHT + FRAME * 2 },
			},
		},
		{
			pass_type = "rect",
			style = {
				color = COLOR_BACK,
				offset = { -WIDTH * 0.5, 0, 1 },
				size = { WIDTH, HEIGHT },
			},
		},
	}
	for i = 1, pad and #PAD_SHELLS or 0 do
		local shell = PAD_SHELLS[i]

		passes[#passes + 1] = {
			pass_type = "rect",
			style = {
				color = COLOR_SHELL,
				offset = { left + shell[1] * unit, PAD + shell[2] * unit, 2 },
				size = { shell[3] * unit, shell[4] * unit },
			},
		}
	end

	local boxes, labels = {}, {}

	for i = 1, #list do
		local key = list[i]

		key.slot = pad and key.name or Keyboard.button_index(key.device_name)

		local x = left + key.x * unit + KEY_GAP * 0.5
		local y = PAD + key.y * unit + KEY_GAP * 0.5
		local w = key.w * unit - KEY_GAP
		local h = key.h * unit - KEY_GAP
		local label = not pad and key_label(key) or nil

		boxes[i] = { x, y, x + w, y + h }
		passes[#passes + 1] = {
			pass_type = "rect",
			style_id = "key_" .. i,
			style = {
				color = table.clone(COLOR_KEY),
				offset = { x, y, 3 },
				size = { w, h },
			},
		}

		if pad or label then
			labels[i] = "label_" .. i
			passes[#passes + 1] = {
				pass_type = "text",
				value_id = labels[i],
				value = label or "",
				style_id = labels[i],
				style = {
					font_type = FONT,
					font_size = label and UI.fitted_size(ui_renderer, label, FONT, KEY_FONT_SIZE, w - 4) or GLYPH_FONT_SIZE,
					text_horizontal_alignment = "center",
					text_vertical_alignment = "center",
					text_color = table.clone(COLOR_TEXT),
					offset = { x, y, 4 },
					size = { w, h },
				},
			}
		end
	end

	local text_x = pad and left + LIST_X * unit or -WIDTH * 0.5 + PAD
	local text_y = pad and PAD or HEIGHT - PAD - CAPTION
	local text_w = pad and (PAD_SPAN_W - LIST_X) * unit or WIDTH - PAD * 2
	local text_h = pad and HEIGHT - PAD * 2 or CAPTION

	passes[#passes + 1] = {
		pass_type = "text",
		value_id = "caption",
		value = "",
		style_id = "caption",
		style = {
			font_type = FONT,
			font_size = CAPTION_FONT_SIZE,
			text_horizontal_alignment = pad and "left" or "center",
			text_vertical_alignment = "center",
			text_color = COLOR_CAPTION,
			offset = { text_x, text_y, 4 },
			size = { text_w, text_h },
		},
	}

	local board = {
		widget = UIWidget.init(CONTENT, UIWidget.create_definition(passes, CONTENT)),
		list = list,
		boxes = boxes,
		labels = labels,
		pad = pad,
		text_width = text_w,
		text_height = text_h,
	}

	K.boards[pad and "pad" or "keyboard"] = board

	return board
end

local function pad_combo(keys)
	local text = pad_glyph(slot_name(keys[1]))

	for i = 2, #keys do
		local key = keys[i]

		if type(key) == "string" and string.sub(key, 1, #CONTROLLER_PREFIX) == CONTROLLER_PREFIX and slot_name(key) then
			text = pad_glyph(slot_name(key)) .. "+" .. text
		end
	end

	return text
end

local function set_caption(board, text, ui_renderer)
	local widget = board.widget

	widget.content.caption = text
	widget.style.caption.font_size = mod.rec.ui.fitted_size(ui_renderer, text, FONT, CAPTION_FONT_SIZE, board.text_width)
end

local function color_key(board, i, hovered)
	local style = board.widget.style
	local lit = K.captions[board.list[i].slot] ~= nil

	paint(style["key_" .. i].color, lit and (hovered and COLOR_LIT_HOVER or COLOR_LIT) or (hovered and COLOR_HOVER or COLOR_KEY))

	local label = board.labels[i]

	if label then
		paint(style[label].text_color, lit and COLOR_LIT_TEXT or COLOR_TEXT)
	end
end

function K.refresh(board, ui_renderer)
	local UI = mod.rec.ui
	local captions, lines = K.captions, K.lines
	local pad = board.pad

	K.dirty = false
	K.hover = nil

	if not K.binds then
		K.load_binds()
	end

	for name in pairs(captions) do
		captions[name] = nil
	end

	for i = #lines, 1, -1 do
		lines[i] = nil
	end

	local binds = K.binds

	for i = 1, #binds do
		local id = binds[i]
		local keys = mod:get(id)
		local first = type(keys) == "table" and keys[1]

		if type(first) == "string" then
			local is_pad = string.sub(first, 1, #CONTROLLER_PREFIX) == CONTROLLER_PREFIX
			local name, combo

			if is_pad and pad then
				name = slot_name(first)
				combo = name and pad_combo(keys)
			elseif not is_pad and not pad then
				local key_info = dmf.local_keys_to_keywatch_result(keys)

				name = key_info and Keyboard.button_index(first)
				combo = name and InputUtils.localized_string_from_key_info(key_info)
			end

			if name then
				local text = combo .. ": " .. mod:localize(id)

				captions[name] = captions[name] and captions[name] .. "    " .. text or text
				lines[#lines + 1] = text
			end
		end
	end

	local widget = board.widget
	local list = board.list

	for i = 1, #list do
		color_key(board, i, false)

		if pad then
			local label = board.labels[i]
			local glyph = pad_glyph(list[i].name)

			widget.content[label] = glyph
			widget.style[label].font_size = UI.fitted_size(ui_renderer, glyph, FONT, GLYPH_FONT_SIZE, board.boxes[i][3] - board.boxes[i][1] - 4)
		end
	end

	if not pad or #lines == 0 then
		widget.content.caption = ""

		return
	end

	local size = math.floor(board.text_height / (#lines * LINE_HEIGHT))

	for i = 1, #lines do
		size = math.min(size, UI.fitted_size(ui_renderer, lines[i], FONT, CAPTION_FONT_SIZE, board.text_width))
	end

	widget.content.caption = table.concat(lines, "\n")
	widget.style.caption.font_size = math.max(1, size)
end

local function hovered_key(board, origin, input_service, ui_renderer)
	local cursor = input_service and input_service:get("cursor")

	if not cursor then
		return nil
	end

	local position = UIResolution.inverse_scale_vector(cursor, ui_renderer.inverse_scale)
	local cx = position[1] - origin[1]
	local cy = position[2] - origin[2]
	local boxes = board.boxes

	for i = 1, #boxes do
		local box = boxes[i]

		if cx >= box[1] and cx <= box[3] and cy >= box[2] and cy <= box[4] then
			return i
		end
	end

	return nil
end

function K.draw(view, row, input_service, ui_renderer)
	local pad = InputDevice.gamepad_active and true or false

	if pad ~= K.pad then
		K.pad = pad
		K.dirty = true
	end

	local board = K.boards[pad and "pad" or "keyboard"] or build(pad, ui_renderer)

	if K.dirty then
		K.refresh(board, ui_renderer)
	end

	local widget = board.widget
	local pivot = view._ui_scenegraph[CONTENT].world_position
	local origin = K.origin

	widget.offset[1] = WIDTH * 0.5
	widget.offset[2] = row.offset[2] - HEIGHT - GAP
	origin[1] = pivot[1] + widget.offset[1]
	origin[2] = pivot[2] + widget.offset[2]

	if not pad then
		local hotspot = view._widgets_by_name.settings_grid_interaction.content.hotspot
		local hover = hotspot.is_hover and hovered_key(board, origin, input_service, ui_renderer) or nil

		if hover ~= K.hover then
			if K.hover then
				color_key(board, K.hover, false)
			end

			if hover then
				color_key(board, hover, true)
			end

			K.hover = hover
			local text = hover and K.captions[board.list[hover].slot]

			if text then
				set_caption(board, text, ui_renderer)
			else
				board.widget.content.caption = ""
			end
		end
	end

	UIWidget.draw(widget, ui_renderer)
end

function K.changed()
	K.dirty = true
end

mod:hook_safe(CLASS.BaseView, "_set_scenegraph_position", function(self, id)
	if id == GRID and self.view_name == OPTIONS_VIEW then
		K.make_room(self)
	end
end)

mod:hook_safe(CLASS.BaseView, "draw", function(self, dt, t, input_service)
	if self.view_name ~= OPTIONS_VIEW then
		return
	end

	local row = K.anchor(self)

	if not row then
		return
	end

	local renderer = self._ui_offscreen_renderer

	UIRenderer.begin_pass(renderer, self._ui_scenegraph, input_service, dt, self._render_settings)
	K.draw(self, row, input_service, renderer)
	UIRenderer.end_pass(renderer)
end)

return K

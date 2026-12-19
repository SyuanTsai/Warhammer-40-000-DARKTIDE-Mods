local mod = get_mod("Replays")

local B = {}

B.CURSOR_NAME = "ReplaysBar"
B.FONT = "mono_tide_bold"
B.CORNER_FONT = "proxima_nova_medium"
B.NAME_FONT = "rexlia"
B.KEY_FONT = "proxima_nova_medium"
B.LAYER = 905
B.FADE_AFTER = 5
B.FADE_SPEED = 5
B.DIM_ALPHA = 0.2
B.KEY_REFRESH = 1
B.REPEAT_DELAY = 0.35
B.REPEAT_EVERY = 0.05
B.REPEAT_SKIP_EVERY = 0.25
B.CLICKABLE_ALPHA = 0.5
B.SUBTITLE_GAP = 12
B.DRAWN_WITHIN = 0.5

B.L = {
	bar_height = 164,
	margin = 40,
	icon_row = 8,
	icon_size = 30,
	tick_width = 3,
	track_y = 46,
	track_height = 20,
	line_height = 6,
	track_frame = 3,
	cut_size = 22,
	playhead = 32,
	row_center = 106,
	small_button = 34,
	small_height = 36,
	skip_width = 66,
	skip_height = 50,
	play_size = 60,
	play_bracket = 6,
	play_icon = 22,
	play_slices = 24,
	play_nudge = 0.12,
	button_gap = 8,
	transport_gap = 8,
	transport_min_gap = 20,
	group_gap = 20,
	toggle_height = 40,
	toggle_left = 10,
	toggle_right = 12,
	button_icon = 24,
	toggle_icon_gap = 7,
	toggle_font_size = 14,
	bookmark_icon = 24,
	bookmark_width = 48,
	arrow_width = 9,
	arrow_height = 14,
	single_arrow_width = 11,
	single_arrow_height = 18,
	double_arrow_width = 65,
	double_arrow_height = 32,
	skip_glyph_rise = 8,
	skip_caption_drop = 6,
	skip_caption_height = 18,
	skip_font_size = 13,
	view_width = 180,
	view_height = 40,
	name_padding = 5,
	name_font_size = 17,
	pick_width = 280,
	pick_height = 34,
	pick_gap = 3,
	pick_padding = 10,
	pick_font_size = 17,
	time_width = 200,
	time_gap = 16,
	time_height = 40,
	time_rise = 2,
	time_font_size = 28,
	total_height = 34,
	total_drop = 2,
	total_gap = 8,
	total_font_size = 18,
	sign_font_size = 22,
	speed_font_size = 17,
	small_font_size = 13,
	caption_font_size = 12,
	caption_height = 14,
	caption_rise = 36,
	cap_height = 16,
	cap_gap = 1,
	play_cap_gap = 8,
	speed_track_width = 98,
	speed_line = 2,
	speed_tick = 12,
	speed_tick_width = 2,
	speed_handle_width = 24,
	speed_label_width = 60,
	corner_top = 150,
	corner_row_height = 30,
	corner_row_gap = 8,
	corner_font_size = 19,
	corner_label_width = 320,
	corner_back_width = 370,
	corner_back_pad = 2,
	corner_hit_pad = 10,
	tip_height = 28,
	tip_padding = 12,
	tip_gap = 8,
	tip_font_size = 18,
	jump_width = 84,
	jump_height = 34,
	jump_font_size = 18,
	trim_width = 176,
	trim_height = 56,
	trim_icon = 40,
	trim_pad = 8,
	trim_label_height = 16,
	trim_label_font_size = 13,
	trim_box_height = 24,
	trim_box_font_size = 17,
	action_height = 40,
	action_pad = 14,
	action_font_size = 15,
	handle_width = 6,
	handle_grip = 2,
	handle_height = 30,
	handle_hit = 12,
	band_pad = 5,
	band_edge = 2,
	select_pad = 3,
	caret_width = 2,
	caret_gap = 2,
}

B.COLORS = {
	background = { 250, 14, 17, 14 },
	scanlines = { 58, 101, 133, 96 },
	edge = { 255, 60, 78, 57 },
	frame = { 255, 60, 78, 57 },
	frame_hover = { 255, 113, 126, 103 },
	corner = { 255, 121, 136, 109 },
	corner_hover = { 255, 169, 191, 153 },
	gold = { 255, 250, 189, 73 },
	button = { 110, 49, 56, 49 },
	button_glow = { 110, 101, 133, 96 },
	button_glow_hover = { 190, 101, 133, 96 },
	lit = { 130, 167, 129, 64 },
	lit_glow = { 200, 167, 129, 64 },
	text = { 255, 216, 229, 207 },
	text_bright = { 255, 255, 242, 230 },
	body = { 255, 169, 191, 153 },
	dim = { 255, 113, 126, 103 },
	key = { 255, 226, 199, 126 },
	rail = { 255, 24, 29, 24 },
	rail_hover = { 255, 52, 64, 50 },
	knob = { 255, 14, 17, 14 },
	play = { 240, 12, 14, 12 },
	play_grain = { 50, 250, 189, 73 },
	play_glow = { 110, 250, 189, 73 },
	play_glow_hover = { 170, 250, 189, 73 },
	name_box = { 200, 8, 10, 8 },
	tip = { 245, 11, 13, 11 },
	corner_back = { 170, 0, 0, 0 },
	corner_back_hover = { 230, 0, 0, 0 },
	trim_band = { 110, 255, 214, 122 },
	trim_edge = { 255, 255, 214, 122 },
	box = { 230, 6, 8, 6 },
	selection = { 150, 167, 129, 64 },
	bad = { 255, 222, 84, 64 },
	white = { 255, 255, 255, 255 },
}

B.BUTTON_KEYS = {
	back60 = "back_60_keybind",
	back10 = "back_10_keybind",
	pause = "pause_keybind",
	fwd10 = "forward_10_keybind",
	fwd60 = "forward_60_keybind",
	speed_minus = "speed_down_keybind",
	speed_plus = "speed_up_keybind",
	bm_prev = "previous_bookmark_keybind",
	bm_toggle = "bookmark_keybind",
	bm_next = "next_bookmark_keybind",
	outlines = "toggle_outlines_keybind",
	hud = "toggle_hud_keybind",
	prev = "previous_player_keybind",
	next = "next_player_keybind",
	cursor = "toggle_cursor_keybind",
	freecam = "free_cam_keybind",
	thirdperson = "third_person_keybind",
	menu = "playback_menu_keybind",
	clip = "clip_keybind",
	jump1 = "jump_player_1_keybind",
	jump2 = "jump_player_2_keybind",
	jump3 = "jump_player_3_keybind",
	jump4 = "jump_player_4_keybind",
}

B.JUMP_TAGS = { "jump1", "jump2", "jump3", "jump4" }

B.JUMP_KEYS = {
	{ "jump_player_1_keybind", "playback_jump_player_1" },
	{ "jump_player_2_keybind", "playback_jump_player_2" },
	{ "jump_player_3_keybind", "playback_jump_player_3" },
	{ "jump_player_4_keybind", "playback_jump_player_4" },
}

B.JUMP_KEY_SETS = {
	{ "1", "2", "3", "4" },
	{ "f1", "f2", "f3", "f4" },
}

B.PICK_IDS = { "pick1", "pick2", "pick3", "pick4", "pick5", "pick6", "pick7", "pick8" }
B.PICK_INDEX = { pick1 = 1, pick2 = 2, pick3 = 3, pick4 = 4, pick5 = 5, pick6 = 6, pick7 = 7, pick8 = 8 }

B.KEY_NAMES = {
	["page up"] = "PGUP",
	["page down"] = "PGDN",
	["left shift"] = "SHIFT",
	["right shift"] = "RSHIFT",
	["left ctrl"] = "CTRL",
	["right ctrl"] = "RCTRL",
	["left alt"] = "ALT",
	["right alt"] = "RALT",
	["caps lock"] = "CAPS",
	["backspace"] = "BKSP",
	["print screen"] = "PRTSC",
	["scroll lock"] = "SCRLK",
	["num lock"] = "NUMLK",
	["numpad enter"] = "NUM ENTER",
	["oem_5 (| )"] = "\\",
}

B.LABELS = {
	speed_minus = "-",
	speed_plus = "+",
	outlines = mod:localize("bar_outlines"),
	hud = mod:localize("bar_hud"),
	thirdperson = mod:localize("bar_third_person"),
	trim_cancel = mod:localize("bar_clip_cancel"),
	trim_save = mod:localize("bar_clip_save"),
}

B.TRIM_TEXT = {
	trim_from = mod:localize("bar_clip_start"),
	trim_to = mod:localize("bar_clip_end"),
}

B.JUMP_CAPTION = mod:localize("bar_jump_to")

B.BOX_TYPE = { jump_box = "jump", from_box = "from", to_box = "to" }
B.TYPE_BOX = { jump = "jump_box", from = "from_box", to = "to_box" }
B.TRIM_ACTIONS = { trim_cancel = true, trim_save = true }
B.TRIM_BUTTONS = { trim_from = true, trim_to = true }
B.DRAG_HANDLES = { handle_from = true, handle_to = true }
B.END_PREVIEW = 3

B.TRIM_ICON = "content/ui/materials/icons/weapons/actions/melee"

B.SKIP_TEXT = {
	back60 = mod:localize("bar_minute"),
	back10 = mod:localize("bar_ten_seconds"),
	fwd10 = mod:localize("bar_ten_seconds"),
	fwd60 = mod:localize("bar_minute"),
}

B.BACK_ARROWS = { bm_prev = true, prev = true }

B.MATERIALS = {
	square = "content/ui/materials/backgrounds/default_square",
	scanlines = "content/ui/materials/backgrounds/terminal_basic",
	frame = "content/ui/materials/frames/frame_tile_1px",
	frame_thick = "content/ui/materials/frames/frame_tile_2px",
	corners = "content/ui/materials/frames/frame_corner_2px",
	brackets = "content/ui/materials/frames/hover",
	glow_down = "content/ui/materials/gradients/gradient_vertical",
	fade_left = "content/ui/materials/gradients/gradient_horizontal",
	glow_up = "content/ui/materials/effects/wide_upward_glow",
	grain = "content/ui/materials/buttons/background_selected_edge",
	diamond = "content/ui/materials/buttons/slider_handle_fill",
	diamond_line = "content/ui/materials/buttons/slider_handle_line",
	arrow = "content/ui/materials/buttons/arrow_01",
	double_arrow = "content/ui/materials/buttons/double_arrow",
}

B.FLIP = { { 1, 0 }, { 0, 1 } }
B.MEASURE_TEXT = "0000000000"
B.CHAR_FACTOR = 0.6

B.SKIP_BUTTONS = { back60 = true, back10 = true, fwd10 = true, fwd60 = true }

B.ICONS = {
	outlines = "content/ui/materials/icons/system/escape/social_empty",
	hud = "content/ui/materials/icons/system/escape/credits",
	thirdperson = "content/ui/materials/icons/item_types/poses",
}

B.SPEED_CAPTION = mod:localize("bar_speed")

B.CORNER = {
	{ "cursor", mod:localize("toggle_cursor_keybind") },
	{ "freecam", mod:localize("free_cam_keybind") },
	{ "menu", mod:localize("playback_menu_keybind") },
	{ "clip", mod:localize("clip_keybind") },
}

B.REPEATING = {
	speed_minus = B.REPEAT_EVERY,
	speed_plus = B.REPEAT_EVERY,
	back10 = B.REPEAT_SKIP_EVERY,
	fwd10 = B.REPEAT_SKIP_EVERY,
	back60 = B.REPEAT_SKIP_EVERY,
	fwd60 = B.REPEAT_SKIP_EVERY,
}

B.AUTO_KEYS = {
	{ "toggle_cursor_keybind", "j", "playback_toggle_cursor" },
	{ "free_cam_keybind", "h", "playback_toggle_free_cam" },
	{ "playback_menu_keybind", "oem_2 (? /)", "playback_toggle_menu" },
}

B.CLIP_KEY = { "clip_keybind", "k", "playback_clip" }

B.AUTO_KEY_ORDER = {
	"j", "k", "l", "u", "i", "o", "p", "h", "n", "m", "y", "b", "g", "t", "v", "x", "z", "f",
	"oem_2 (? /)", "oem_period (> .)", "oem_comma (< ,)", "oem_1 (: ;)", "oem_7 (\" ')", "oem_4 ({ [)", "oem_6 (} ])",
	"oem_5 (| )", "oem_minus (_ -)", "oem_plus (+ =)",
	"f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12",
	"insert", "home", "end", "page up", "page down", "delete",
}

B.KEY_SERVICES = { "Ingame", "View" }

B.state = {
	cursor = false,
	cursor_pushed = false,
	hidden = false,
	alpha = 0,
	t = 0,
	touch = -math.huge,
	hover = nil,
	hover_marker = nil,
	hover_chapter = nil,
	hover_frac = nil,
	pressed = nil,
	pressed_marker = nil,
	dragging = nil,
	seek_frac = nil,
	repeat_at = nil,
	was_playing = false,
	keys_wait = 0,
	keys = {},
	icon_ok = {},
	mat_ok = {},
	tags = {},
	corner_text = {},
	picker = false,
	picks = {},
	pick_list = {},
	corner_len = {},
	corner_w = {},
	corner_measured = {},
	char_factor = nil,
	label_w = {},
	label_scale = nil,
	chapters = nil,
	chapters_from = nil,
	chapters_duration = nil,
	bar_top = nil,
	drawn_at = -math.huge,
	typing = nil,
	type_digits = "",
	type_all = false,
	typed_for = nil,
	typed_text = "",
	typed_prefix = "",
	enter_used = false,
	trim_icon_ok = false,
}

B.type_keys = nil
B.TIME_MASK = "00:00"

function B.clip()
	return mod.rec.clip
end

function B.trimming()
	local CL = B.clip()

	return CL ~= nil and CL.active()
end

function B.menu()
	return mod.rec.menu
end

function B.play()
	return mod.rec.playback
end

function B.in_free_cam(play)
	return play.pov_mode == "free" and play.dog_eid == nil
end

function B.mode()
	local settings = mod.settings
	local mode = settings and settings.playback_menu_mode

	if mode == "legacy" or mode == "off" then
		return mode
	end

	return "new"
end

function B.is_new()
	return B.mode() == "new"
end

function B.playing()
	local play = B.play()

	return play ~= nil and play.state == "playing"
end

function B.active()
	return B.is_new() and B.playing()
end

function B.cursor_on()
	return B.state.cursor == true and B.active()
end

function B.key_text(name)
	if type(name) ~= "string" or name == "" then
		return nil
	end

	local known = B.KEY_NAMES[name]

	if known then
		return known
	end

	local inside = string.match(name, "%((.+)%)%s*$")

	if inside then
		local last = nil

		for part in string.gmatch(inside, "%S+") do
			last = part
		end

		return last or string.upper(name)
	end

	return string.upper(name)
end

function B.setting_label(setting_id)
	local keys = mod.get and mod:get(setting_id)

	if type(keys) ~= "table" or type(keys[1]) ~= "string" then
		return nil
	end

	local parts = {}

	for i = #keys, 2, -1 do
		parts[#parts + 1] = B.key_text(keys[i])
	end

	parts[#parts + 1] = B.key_text(keys[1])

	return table.concat(parts, "+")
end

function B.refresh_keys(dt)
	local st = B.state

	st.keys_wait = st.keys_wait - (tonumber(dt) or 0)

	if st.keys_wait > 0 then
		return
	end

	st.keys_wait = B.KEY_REFRESH

	local keys = st.keys

	for id, setting_id in pairs(B.BUTTON_KEYS) do
		local label = B.setting_label(setting_id)

		keys[id] = label
		st.tags[id] = label and "[" .. label .. "]" or nil
	end

	for i = 1, #B.CORNER do
		local id, name = B.CORNER[i][1], B.CORNER[i][2]
		local key = keys[id] or "-"

		st.corner_text[id] = "{#color(226,199,126)}[" .. key .. "]{#reset()} " .. name
		st.corner_len[id] = #key + 3 + #name
	end

	local UI = mod.rec.ui

	for id, material in pairs(B.ICONS) do
		st.icon_ok[id] = UI.picture_held(material) and Application.can_get_resource("material", material) == true
	end

	for id, material in pairs(B.MATERIALS) do
		st.mat_ok[id] = UI.picture_held(material) and Application.can_get_resource("material", material) == true
	end

	st.trim_icon_ok = UI.picture_held(B.TRIM_ICON) and Application.can_get_resource("material", B.TRIM_ICON) == true
end

function B.measure_labels(ui_renderer, inverse_scale)
	local st = B.state
	local font_scale = ui_renderer.scale or 1

	st.renderer = ui_renderer

	if st.label_scale == font_scale * inverse_scale then
		B.measure_corner(ui_renderer, inverse_scale)

		return
	end

	local UIRenderer = require("scripts/managers/ui/ui_renderer")
	local size = math.max(1, B.L.toggle_font_size * font_scale)
	local probe = 100 * font_scale

	st.label_scale = font_scale * inverse_scale
	st.char_factor = UIRenderer.text_size(ui_renderer, B.MEASURE_TEXT, B.FONT, probe) * inverse_scale / (100 * #B.MEASURE_TEXT)

	for id in pairs(B.ICONS) do
		st.label_w[id] = UIRenderer.text_size(ui_renderer, B.LABELS[id], B.FONT, size) * inverse_scale
	end

	st.label_w.thirdperson = math.max(st.label_w.thirdperson, UIRenderer.text_size(ui_renderer, B.MAYA_LABEL, B.FONT, size) * inverse_scale)

	local action_size = math.max(1, B.L.action_font_size * font_scale)

	for id in pairs(B.TRIM_ACTIONS) do
		st.label_w[id] = UIRenderer.text_size(ui_renderer, B.LABELS[id], B.FONT, action_size) * inverse_scale
	end

	st.corner_measured = {}
	B.measure_corner(ui_renderer, inverse_scale)
end

function B.measure_corner(ui_renderer, inverse_scale)
	local st = B.state
	local UIRenderer = require("scripts/managers/ui/ui_renderer")
	local size = math.max(1, B.L.corner_font_size * (ui_renderer.scale or 1))

	for i = 1, #B.CORNER do
		local id = B.CORNER[i][1]
		local text = st.corner_text[id]

		if text and st.corner_measured[id] ~= text then
			st.corner_measured[id] = text
			st.corner_w[id] = UIRenderer.text_size(ui_renderer, (string.gsub(text, "{#[^}]*}", "")), B.CORNER_FONT, size) * inverse_scale
		end
	end
end

function B.text_width(count, size)
	return count * size * (B.state.char_factor or B.CHAR_FACTOR)
end

function B.measured_width(text, size)
	local renderer = B.state.renderer

	if renderer then
		return mod.rec.ui.width_per_point(renderer, text, B.FONT) * size
	end

	return B.text_width(#text, size)
end

function B.set_cursor(on)
	local st = B.state

	st.cursor = on and true or false
	st.hover = nil
	st.hover_marker = nil
	st.hover_chapter = nil
	st.pressed = nil
	st.pressed_marker = nil
	st.dragging = nil
	st.seek_frac = nil
	st.repeat_at = nil
end

function B.sync_cursor()
	local st = B.state
	local wheel = mod.rec.wheel
	local want = B.cursor_on() and not (wheel and wheel.is_open())

	if want == st.cursor_pushed then
		return
	end

	local input = Managers.input

	if not input then
		return
	end

	if want then
		input:push_cursor(B.CURSOR_NAME)
	else
		input:pop_cursor(B.CURSOR_NAME)
	end

	st.cursor_pushed = want
end

function B.wake()
	B.state.touch = B.state.t
end

function B.toggle_cursor()
	if not B.active() then
		return false
	end

	B.set_cursor(not B.state.cursor)

	local play = B.play()

	if not play then
		return true
	end

	if not B.state.cursor and play.view_style == "third" then
		play.set_view_style("maya")
	elseif B.state.cursor and play.view_style == "maya" then
		play.set_view_style("third")
	end

	return true
end

function B.menu_key()
	local st = B.state

	if not B.active() then
		return false
	end

	if st.hidden then
		st.hidden = false

		B.wake()
	else
		st.hidden = true
	end

	return true
end

function B.toggle_free_cam()
	local play = B.play()

	if not play then
		return false
	end

	if not B.in_free_cam(play) then
		B.set_cursor(false)
	end

	play.toggle_free_cam()

	return true
end

function B.toggle_third_person()
	local play = B.play()

	if not play then
		return false
	end

	local style = B.cursor_on() and "third" or "maya"

	if B.in_free_cam(play) then
		play.toggle_free_cam()
		play.set_view_style(style)

		return true
	end

	play.set_view_style(play.view_style == nil and style or nil)

	return true
end

function B.switch_player(direction)
	local play = B.play()

	if not play then
		return false
	end

	if B.in_free_cam(play) then
		play.toggle_free_cam()
	end

	play.cycle_pov(direction)

	return true
end

function B.act(id)
	local X = mod.rec.compat

	if X and X.as_game then
		return X.as_game(B.act_now, id)
	end

	return B.act_now(id)
end

function B.act_now(id)
	if id == "cursor" then
		return B.toggle_cursor()
	elseif id == "freecam" then
		return B.toggle_free_cam()
	elseif id == "thirdperson" then
		return B.toggle_third_person()
	elseif id == "menu" then
		return B.menu_key()
	elseif id == "prev" then
		return B.switch_player(-1)
	elseif id == "next" then
		return B.switch_player(1)
	elseif id == "marker" then
		return B.menu().jump_to_marker(B.state.acting_marker)
	elseif id == "view" then
		return B.toggle_picker()
	elseif B.PICK_INDEX[id] then
		return B.pick(B.PICK_INDEX[id])
	elseif id == "clip" then
		return B.clip_key()
	elseif id == "trim_from" then
		return B.clip().set_from(B.menu().current_time())
	elseif id == "trim_to" then
		return B.clip().set_to(B.menu().current_time())
	elseif id == "trim_cancel" then
		return B.clip_key()
	elseif id == "trim_save" then
		return B.save_clip()
	end

	return B.menu().act_now(id)
end

function B.clip_key()
	local CL = B.clip()

	if not CL or not B.playing() then
		return false
	end

	B.finish_typing(false)

	B.state.picker = false

	CL.toggle()

	return true
end

function B.save_clip()
	local CL = B.clip()
	local settings = mod.settings

	B.finish_typing(false)

	return CL ~= nil and settings ~= nil and CL.save(settings.dir)
end

function B.jump_to(seconds)
	local play = B.play()
	local M = B.menu()

	if not play or type(seconds) ~= "number" then
		return false
	end

	local target = M.offset() + math.max(0, math.min(seconds, M.duration()))

	play.skip(target - (play.wanted_time or play.time))

	return true
end

function B.end_preview(trim)
	return math.max(trim.from, trim.to - B.END_PREVIEW)
end

function B.release_handle(handle)
	local trim = B.clip().trim
	local now = B.menu().current_time()

	if not trim or (now >= trim.from and now <= trim.to) then
		return false
	end

	return B.jump_to(handle == "handle_from" and trim.from or B.end_preview(trim))
end

function B.typing()
	return B.state.typing ~= nil
end

function B.holds_keys()
	local st = B.state

	if st.typing then
		return true
	end

	if st.enter_used then
		local keys = B.type_keys

		if Keyboard.pressed(keys.enter) or Keyboard.pressed(keys.numpad_enter) then
			return true
		end

		st.enter_used = false
	end

	return false
end

function B.start_typing(kind)
	local st = B.state

	st.typing = kind
	st.type_digits = ""
	st.type_all = true

	if not B.type_keys then
		B.type_keys = {
			enter = Keyboard.button_index("enter"),
			numpad_enter = Keyboard.button_index("numpad enter"),
			esc = Keyboard.button_index("esc"),
		}
	end

	return true
end

function B.finish_typing(apply)
	local st = B.state
	local kind, digits, all = st.typing, st.type_digits, st.type_all

	if not kind then
		return false
	end

	st.typing = nil
	st.type_digits = ""
	st.type_all = false

	local CL = B.clip()
	local seconds = apply and not all and CL and CL.parse_time(digits)

	if not seconds then
		return false
	end

	if kind == "jump" then
		return B.jump_to(seconds)
	elseif kind == "from" then
		return CL.set_from(seconds) and B.release_handle("handle_from")
	elseif kind == "to" then
		return CL.set_to(seconds) and B.release_handle("handle_to")
	end

	return false
end

function B.typing_allowed()
	local st = B.state
	local kind = st.typing

	if not kind or not B.active() or st.hidden or not st.cursor then
		return false
	end

	if kind == "jump" then
		return not B.trimming()
	end

	return B.trimming()
end

function B.type_input()
	local st = B.state
	local keys = B.type_keys

	if not st.typing then
		return
	end

	if Keyboard.pressed(keys.enter) or Keyboard.pressed(keys.numpad_enter) then
		st.enter_used = true

		B.finish_typing(true)

		return
	end

	if Keyboard.pressed(keys.esc) then
		B.finish_typing(false)

		return
	end

	local strokes = Keyboard.keystrokes()

	for i = 1, #strokes do
		local stroke = strokes[i]

		if type(stroke) == "string" then
			if string.find(stroke, "^%d$") then
				if st.type_all then
					st.type_digits = ""
					st.type_all = false
				end

				if #st.type_digits < B.clip().MAX_DIGITS then
					st.type_digits = st.type_digits .. stroke
				end
			end
		elseif stroke == Keyboard.BACKSPACE then
			if st.type_all then
				st.type_digits = ""
				st.type_all = false
			else
				st.type_digits = string.sub(st.type_digits, 1, -2)
			end
		elseif stroke == Keyboard.DELETE then
			st.type_digits = ""
			st.type_all = false
		end
	end
end

function B.typed_text()
	local st = B.state
	local digits = st.type_digits

	if st.typed_for ~= digits then
		local typed = #digits >= 2 and string.sub(digits, 1, 2) .. ":" .. string.sub(digits, 3) or digits

		st.typed_for = digits
		st.typed_prefix = typed
		st.typed_text = typed .. string.sub(B.TIME_MASK, #typed + 1)
	end

	return st.typed_text, st.typed_prefix
end

function B.slot_label(slot, twice)
	local key = B.state.keys[B.JUMP_TAGS[slot]]

	if not key then
		return ""
	end

	local tag = "[" .. key .. "]"

	return "{#color(226,199,126)}" .. (twice and tag .. tag or tag) .. "{#reset()} "
end

function B.build_picks()
	local st = B.state

	return B.collect_picks(st.picks, st.pick_list)
end

function B.collect_picks(picks, scratch)
	local play = B.play()

	for i = #picks, 1, -1 do
		picks[i] = nil
	end

	if not play then
		return 0
	end

	local list = play.pov_cycle_list(scratch)
	local slot = 0

	for i = 1, #list do
		local eid = list[i]
		local dog = i > 1 and play.is_dog(eid)

		if not dog then
			slot = slot + 1
		end

		if #picks < #B.PICK_IDS and (eid ~= 0 or play.own_body_present()) then
			local name

			if dog then
				name = B.menu().with_class(eid, play.dog_name(eid))
			elseif eid == 0 then
				name = B.menu().with_class(0, tostring(play.viewer_name and play.viewer_name() or ""))
			else
				name = B.menu().with_class(eid, tostring(play.follow_name(eid)))
			end

			picks[#picks + 1] = { eid = eid, label = B.slot_label(slot, dog) .. tostring(name or "") }
		end
	end

	return #picks
end

function B.toggle_picker()
	local st = B.state

	if st.picker then
		st.picker = false

		return true
	end

	st.picker = B.build_picks() > 0

	return st.picker
end

function B.picked_eid(play)
	if play.dog_eid then
		return play.dog_eid
	elseif play.pov_mode == "follow" then
		return play.follow_eid
	elseif play.pov_mode == "first_person" then
		return 0
	end

	return nil
end

function B.pick(index)
	local st = B.state

	st.picker = false

	return B.watch_pick(st.picks[index])
end

function B.watch_pick(entry)
	local play = B.play()

	if not entry or not play then
		return false
	end

	if B.in_free_cam(play) then
		play.toggle_free_cam()
	end

	return play.watch_entry(entry.eid)
end

function B.reset()
	local st = B.state

	B.set_cursor(true)

	st.picker = false

	st.hidden = false
	st.alpha = 1
	st.touch = st.t
	st.keys_wait = 0
	st.chapters = nil
	st.name_text = nil
	st.typing = nil
end

function B.tick(dt)
	local st = B.state
	local active = B.active()

	st.t = st.t + (tonumber(dt) or 0)

	if st.typing and not B.typing_allowed() then
		B.finish_typing(false)
	end

	if active and not st.was_playing then
		B.reset()
		B.menu().pin_packages()
	elseif not active and st.was_playing then
		B.set_cursor(false)
	end

	st.was_playing = active

	B.sync_cursor()
end

function B.chapters(marks, duration)
	local st = B.state

	if st.chapters and st.chapters_from == marks and st.chapters_duration == duration then
		return st.chapters
	end

	local MK = B.menu().markers()
	local starts = {}

	for i = 1, #marks do
		local marker = marks[i]

		if marker.kind == MK.KIND.OBJECTIVE and marker.t > 0 and marker.t < duration then
			starts[#starts + 1] = marker
		end
	end

	table.sort(starts, function(a, b)
		return a.t < b.t
	end)

	local list = {}
	local from, from_marker = 0, nil

	for i = 1, #starts do
		list[#list + 1] = { from, starts[i].t, from_marker }

		from, from_marker = starts[i].t, starts[i]
	end

	list[#list + 1] = { from, duration, from_marker }

	st.chapters = list
	st.chapters_from = marks
	st.chapters_duration = duration

	return list
end

B.MAYA_LABEL = mod:localize("bar_mayamode")

function B.label_text(id, play)
	if id == "thirdperson" and play and play.view_style == "maya" and not B.in_free_cam(play) then
		return B.MAYA_LABEL
	end

	return B.LABELS[id]
end

function B.label_width(id)
	local chars = id == "thirdperson" and math.max(#B.LABELS[id], #B.MAYA_LABEL) or #B.LABELS[id]

	return B.state.label_w[id] or B.text_width(chars, B.L.toggle_font_size)
end

function B.toggle_width(id)
	local L = B.L

	return L.toggle_left + L.button_icon + L.toggle_icon_gap + B.label_width(id) + L.toggle_right
end

B.geo = { buttons = {}, caps = {}, cap_boxes = {}, corner = {}, pick_boxes = {} }

local function box(r, x, y, w, h)
	r[1], r[2], r[3], r[4] = x, y, w, h

	return r
end

local function box_at(list, key, x, y, w, h)
	local r = list[key]

	if not r then
		r = {}
		list[key] = r
	end

	return box(r, x, y, w, h)
end

local function place(g, id, x, w, h, mid, gap)
	box_at(g.buttons, id, x, mid - h / 2, w, h).on = true

	return x + w + (gap or B.L.button_gap)
end

local function place_left(g, id, right, w, h, mid)
	right = right - w
	box_at(g.buttons, id, right, mid - h / 2, w, h).on = true

	return right - B.L.button_gap
end

function B.action_width(id)
	local L = B.L

	return L.action_pad * 2 + (B.state.label_w[id] or B.text_width(#B.LABELS[id], L.action_font_size))
end

function B.normal_right(g, screen_w, top, mid)
	local L = B.L
	local st = B.state
	local right = place_left(g, "next", screen_w - L.margin, L.small_button, L.small_height, mid)

	right = right - L.view_width
	box_at(g, "view", right, mid - L.view_height / 2, L.view_width, L.view_height)

	if st.picker then
		local picks = g.pick_boxes
		local count = #st.picks
		local pick_x = math.min(right + L.view_width, screen_w - L.margin) - L.pick_width
		local pick_y = top - L.pick_gap

		for i = count, 1, -1 do
			pick_y = pick_y - L.pick_height
			box_at(picks, i, pick_x, pick_y, L.pick_width, L.pick_height)
			pick_y = pick_y - L.pick_gap
		end

		for i = #picks, count + 1, -1 do
			picks[i] = nil
		end

		g.picks = picks
	else
		g.picks = nil
	end

	right = place_left(g, "prev", right - L.button_gap, L.small_button, L.small_height, mid)
	right = right - L.group_gap + L.button_gap
	right = place_left(g, "thirdperson", right, B.toggle_width("thirdperson"), L.toggle_height, mid)
	right = place_left(g, "hud", right, B.toggle_width("hud"), L.toggle_height, mid)

	return place_left(g, "outlines", right, B.toggle_width("outlines"), L.toggle_height, mid) + L.button_gap
end

function B.trim_right(g, screen_w, mid)
	local L = B.L
	local right = place_left(g, "trim_save", screen_w - L.margin, B.action_width("trim_save"), L.action_height, mid)

	right = place_left(g, "trim_cancel", right, B.action_width("trim_cancel"), L.action_height, mid)
	right = right - L.group_gap + L.button_gap
	right = place_left(g, "trim_to", right, L.trim_width, L.trim_height, mid)
	right = place_left(g, "trim_from", right, L.trim_width, L.trim_height, mid)

	B.trim_inner(g, "trim_from", "from_label", "from_box")
	B.trim_inner(g, "trim_to", "to_label", "to_box")

	g.picks = nil

	return right + L.button_gap
end

function B.trim_inner(g, id, label_key, box_key)
	local L = B.L
	local r = g.buttons[id]
	local x = r[1] + L.trim_pad * 2 + L.trim_icon
	local w = r[1] + r[3] - L.trim_pad - x
	local y = r[2] + (r[4] - L.trim_label_height - L.trim_box_height) / 2

	box_at(g, label_key, x, y, w, L.trim_label_height)
	box_at(g, box_key, x, y + L.trim_label_height, w, L.trim_box_height)
end

function B.trim_handles(g, trim, duration)
	local L = B.L
	local track = g.track
	local mid = track[2] + track[4] / 2
	local from_x = track[1] + trim.from / duration * track[3]
	local to_x = track[1] + trim.to / duration * track[3]

	box_at(g, "handle_from", from_x - L.handle_hit, mid - L.handle_height / 2, L.handle_hit * 2, L.handle_height)
	box_at(g, "handle_to", to_x - L.handle_hit, mid - L.handle_height / 2, L.handle_hit * 2, L.handle_height)
end

function B.geometry(screen_w, screen_h)
	local L = B.L
	local st = B.state
	local g = B.geo
	local top = screen_h - L.bar_height
	local mid = top + L.row_center
	local CL = B.clip()
	local trimming = B.trimming()

	for _, r in pairs(g.buttons) do
		r.on = false
	end

	g.trimming = trimming

	box_at(g, "bar", 0, top, screen_w, L.bar_height)
	box_at(g, "track", L.margin, top + L.track_y, screen_w - L.margin * 2, L.track_height)
	box_at(g, "icons", L.margin, top + L.icon_row, g.track[3], L.icon_size)

	local x = L.margin

	box_at(g, "time", x, mid - L.time_height / 2 - L.time_rise, L.time_width, L.time_height)
	box_at(g, "total", x, mid - L.total_height / 2 + L.total_drop, L.time_width, L.total_height)
	x = x + L.time_width + L.time_gap
	x = place(g, "speed_minus", x, L.small_button, L.small_height, mid)
	box_at(g, "speed_track", x, mid - L.small_height / 2, L.speed_track_width, L.small_height)
	box_at(g, "speed_caption", x + L.speed_handle_width / 2, mid - L.caption_rise, L.speed_track_width - L.speed_handle_width, L.caption_height)
	x = x + L.speed_track_width + L.button_gap
	x = place(g, "speed_plus", x, L.small_button, L.small_height, mid)
	box_at(g, "speed_label", x, mid - L.small_height / 2, L.speed_label_width, L.small_height)
	x = x + L.speed_label_width

	local left_end, right_start

	if trimming then
		left_end = x
		right_start = B.trim_right(g, screen_w, mid)

		local duration = B.menu().duration()

		if duration > 0 then
			B.trim_handles(g, CL.trim, duration)
		end
	else
		x = x + L.group_gap
		x = place(g, "bm_prev", x, L.small_button, L.small_height, mid)
		x = place(g, "bm_toggle", x, L.bookmark_width, L.small_height, mid)
		x = place(g, "bm_next", x, L.small_button, L.small_height, mid)
		x = x - L.button_gap + L.group_gap
		box_at(g, "jump_box", x, mid - L.jump_height / 2, L.jump_width, L.jump_height)
		box_at(g, "jump_caption", x, mid - L.caption_rise, L.jump_width, L.caption_height)
		left_end = x + L.jump_width
		right_start = B.normal_right(g, screen_w, top, mid)
	end

	local wide = L.skip_width * 4 + L.play_size + L.transport_gap * 4
	local low = left_end + L.transport_min_gap
	local high = right_start - L.transport_min_gap - wide

	x = (screen_w - wide) / 2

	if low > high then
		x = (left_end + right_start - wide) / 2
	else
		x = math.max(low, math.min(high, x))
	end

	x = place(g, "back60", x, L.skip_width, L.skip_height, mid, L.transport_gap)
	x = place(g, "back10", x, L.skip_width, L.skip_height, mid, L.transport_gap)
	x = place(g, "pause", x, L.play_size, L.play_size, mid, L.transport_gap)
	x = place(g, "fwd10", x, L.skip_width, L.skip_height, mid, L.transport_gap)
	place(g, "fwd60", x, L.skip_width, L.skip_height, mid)

	for id, r in pairs(g.buttons) do
		local tag = r.on and st.tags[id]

		if tag then
			local w = math.max(r[3], B.text_width(#tag, L.small_font_size))
			local gap = id == "pause" and L.play_cap_gap or L.cap_gap

			g.caps[id] = box_at(g.cap_boxes, id, r[1] + r[3] / 2 - w / 2, r[2] + r[4] + gap, w, L.cap_height)
		else
			g.caps[id] = nil
		end
	end

	local edge = screen_w - L.margin
	local row_y = L.corner_top

	for i = 1, #B.CORNER do
		local id = B.CORNER[i][1]
		local w = math.min(st.corner_w[id] or B.text_width(st.corner_len[id] or 0, L.corner_font_size), L.corner_label_width)
		local row = g.corner[id]

		if not row then
			row = { back = {}, label = {}, hit = {} }
			g.corner[id] = row
		end

		box(row.back, screen_w - L.corner_back_width, row_y - L.corner_back_pad, L.corner_back_width, L.corner_row_height + L.corner_back_pad * 2)
		box(row.label, edge - L.corner_label_width, row_y, L.corner_label_width, L.corner_row_height)
		box(row.hit, edge - w - L.corner_hit_pad, row_y - L.corner_back_pad, w + L.corner_hit_pad * 2, L.corner_row_height + L.corner_back_pad * 2)

		row_y = row_y + L.corner_row_height + L.corner_row_gap
	end

	return g
end

function B.inside(r, cx, cy)
	return cx >= r[1] and cx <= r[1] + r[3] and cy >= r[2] and cy <= r[2] + r[4]
end

function B.marker_at(g, marks, duration, cx, cy)
	local L = B.L
	local row = g.icons

	if duration <= 0 or cy < row[2] - 2 or cy > row[2] + row[4] + 4 then
		return nil
	end

	local best, best_gap = nil, L.icon_size * 0.6

	for i = 1, #marks do
		local marker = marks[i]

		if marker.t <= duration then
			local gap = math.abs(row[1] + marker.t / duration * row[3] - cx)

			if gap <= best_gap then
				best, best_gap = marker, gap
			end
		end
	end

	return best
end

function B.hud_shown()
	local ui = mod.rec.ui

	return not (ui and ui.hud_hidden == true)
end

function B.corner_visible()
	return B.hud_shown()
end

function B.hit(g, cx, cy, bar_usable)
	if g.picks then
		for i = 1, #g.picks do
			if B.inside(g.picks[i], cx, cy) then
				return B.PICK_IDS[i]
			end
		end
	end

	if B.corner_visible() then
		for i = 1, #B.CORNER do
			local id = B.CORNER[i][1]

			if B.inside(g.corner[id].hit, cx, cy) then
				return id
			end
		end
	end

	if not bar_usable then
		return nil
	end

	if g.trimming then
		if B.inside(g.from_box, cx, cy) then
			return "from_box"
		elseif B.inside(g.to_box, cx, cy) then
			return "to_box"
		end

		local on_from = g.handle_from and B.inside(g.handle_from, cx, cy)
		local on_to = g.handle_to and B.inside(g.handle_to, cx, cy)

		if on_from and on_to then
			local from_x = g.handle_from[1] + g.handle_from[3] / 2
			local to_x = g.handle_to[1] + g.handle_to[3] / 2

			return (math.abs(cx - from_x) < math.abs(cx - to_x) or (from_x == to_x and cx < from_x)) and "handle_from" or "handle_to"
		elseif on_from then
			return "handle_from"
		elseif on_to then
			return "handle_to"
		end
	elseif B.inside(g.jump_box, cx, cy) then
		return "jump_box"
	end

	for id, r in pairs(g.buttons) do
		if r.on and B.inside(r, cx, cy) then
			return id
		end
	end

	if not g.trimming and B.inside(g.view, cx, cy) then
		return "view"
	end

	if B.inside(g.speed_track, cx, cy) then
		return "speed_track"
	end

	if B.inside(g.track, cx, cy) then
		return "track"
	end

	return nil
end

function B.handle_input(dt, g, cx, cy, pressed, held, released, right_pressed)
	local st = B.state
	local M = B.menu()
	local play = B.play()
	local duration = M.duration()
	local marks = M.marks()
	local over_bar = false

	st.hover = nil
	st.hover_marker = nil
	st.hover_chapter = nil
	st.hover_frac = nil

	if st.cursor and cx then
		over_bar = not st.hidden and B.inside(g.bar, cx, cy)

		local usable = over_bar and st.alpha >= B.CLICKABLE_ALPHA

		st.hover = B.hit(g, cx, cy, usable)

		if usable then
			st.hover_marker = B.marker_at(g, marks, duration, cx, cy)

			if st.hover_marker then
				st.hover = "marker"
			end
		end

		local track = g.track

		if track[3] > 0 and (st.hover == "track" or st.dragging == "seek" or B.DRAG_HANDLES[st.hover or ""] or B.DRAG_HANDLES[st.dragging or ""]) then
			st.hover_frac = math.max(0, math.min(1, (cx - track[1]) / track[3]))
		end

		if st.hover == "track" and duration > 0 then
			local at = st.hover_frac * duration
			local list = B.chapters(marks, duration)

			for i = 1, #list do
				if at >= list[i][1] and at <= list[i][2] then
					st.hover_chapter = list[i]

					break
				end
			end
		end
	end

	if st.picker and (not st.cursor or (pressed and st.hover ~= "view" and not B.PICK_INDEX[st.hover or ""])) then
		st.picker = false
	end

	if (pressed and over_bar) or st.dragging or st.pressed or st.picker or st.typing then
		B.wake()
	end

	if pressed and st.typing and st.hover ~= B.TYPE_BOX[st.typing] then
		B.finish_typing(true)
	end

	if right_pressed and st.hover_marker and st.hover_marker.kind == M.BOOKMARK_KIND then
		M.remove_bookmark(st.hover_marker.t)

		st.hover_marker = nil
		st.hover = nil
	end

	if pressed and st.hover then
		local id = st.hover

		if id == "marker" then
			st.pressed = "marker"
			st.pressed_marker = st.hover_marker
		elseif id == "track" then
			st.dragging = "seek"
			st.seek_frac = st.hover_frac
		elseif id == "speed_track" then
			st.dragging = "speed"
		elseif B.BOX_TYPE[id] then
			B.start_typing(B.BOX_TYPE[id])
		elseif B.DRAG_HANDLES[id] then
			st.dragging = id
		elseif B.REPEATING[id] then
			B.act(id)

			st.pressed = id
			st.repeat_at = st.t + B.REPEAT_DELAY
		else
			st.pressed = id
		end
	end

	if held and st.repeat_at and st.pressed and st.hover == st.pressed and st.t >= st.repeat_at then
		B.act(st.pressed)

		st.repeat_at = st.t + B.REPEATING[st.pressed]
	end

	if held and st.dragging == "speed" and cx and play then
		local track = g.speed_track
		local frac = math.max(0, math.min(1, (cx - track[1] - B.L.speed_handle_width / 2) / (track[3] - B.L.speed_handle_width)))
		local wanted = M.speed_from_frac(frac)

		if wanted ~= play.speed() then
			play.set_speed(wanted)
		end
	elseif held and st.dragging == "seek" then
		st.seek_frac = st.hover_frac or st.seek_frac
	elseif held and B.DRAG_HANDLES[st.dragging or ""] and st.hover_frac and duration > 0 then
		local CL = B.clip()

		if st.dragging == "handle_from" then
			CL.set_from(st.hover_frac * duration)
		else
			CL.set_to(st.hover_frac * duration)
		end
	end

	if released or ((st.dragging or st.pressed) and not held and not pressed) then
		local dragging = st.dragging
		local pressed_id = st.pressed
		local pressed_marker = st.pressed_marker
		local repeated = st.repeat_at ~= nil

		st.dragging = nil
		st.pressed = nil
		st.pressed_marker = nil
		st.repeat_at = nil

		if dragging == "seek" then
			local frac = st.seek_frac

			st.seek_frac = nil

			if frac then
				B.jump_to(frac * duration)
			end
		elseif B.DRAG_HANDLES[dragging or ""] then
			B.release_handle(dragging)
		elseif pressed_id == "marker" then
			if pressed_marker and st.hover_marker == pressed_marker then
				st.acting_marker = pressed_marker

				B.act("marker")

				st.acting_marker = nil
			end
		elseif pressed_id and not repeated and st.hover == pressed_id then
			B.act(pressed_id)
		end
	end

	local want = B.DIM_ALPHA

	if st.hidden then
		want = 0
	elseif over_bar or st.t - st.touch < B.FADE_AFTER then
		want = 1
	end

	local step = B.FADE_SPEED * (tonumber(dt) or 0)

	if st.alpha < want then
		st.alpha = math.min(want, st.alpha + step)
	else
		st.alpha = math.max(want, st.alpha - step)
	end
end

function B.lit(id)
	local play = B.play()

	if id == "cursor" then
		return B.state.cursor
	elseif id == "thirdperson" then
		return play ~= nil and play.view_style ~= nil and not B.in_free_cam(play)
	elseif id == "clip" then
		return B.trimming()
	elseif id == "pause" or id == "prev" or id == "next" then
		return false
	end

	return B.menu().button_lit(play, id)
end

B.bar_items = {}
B.corner_items = {}
B.spare_items = {}
B.text_cache = { now = {}, total = {}, tip = {}, speed = {}, from = {}, to = {} }

local filling = nil

local function begin_items(list)
	local spare = B.spare_items

	for i = #list, 1, -1 do
		spare[#spare + 1] = list[i]
		list[i] = nil
	end

	filling = list

	return list
end

local function put(kind, x, y, w, h, color, layer, a, b, c, d)
	local spare = B.spare_items
	local n = #spare
	local it = spare[n]

	if it then
		spare[n] = nil
	else
		it = {}
	end

	it[1], it[2], it[3], it[4], it[5], it[6], it[7], it[8], it[9], it[10], it[11] = kind, x, y, w, h, color, layer, a, b, c, d
	filling[#filling + 1] = it
end

local function rect(x, y, w, h, color, layer)
	put("rect", x, y, w, h, color, layer)
end

local function tex(name, x, y, w, h, color, layer)
	if B.state.mat_ok[name] then
		put("icon", x, y, w, h, color, layer, B.MATERIALS[name])
	end
end

local function flipped(name, x, y, w, h, color, layer)
	if B.state.mat_ok[name] then
		put("uv", x, y, w, h, color, layer, B.MATERIALS[name], B.FLIP)
	end
end

local function icon(x, y, w, h, color, layer, material)
	put("icon", x, y, w, h, color, layer, material)
end

local function text(x, y, w, h, s, color, size, layer, align, font)
	put("text", x, y, w, h, color, layer, s, size, align or "center", font)
end

local function button(r, look, layer)
	local c = B.COLORS
	local lit, hovered = look == "lit", look == "hover"

	tex("square", r[1], r[2], r[3], r[4], lit and c.lit or c.button, layer)
	tex("glow_down", r[1], r[2], r[3], r[4], lit and c.lit_glow or hovered and c.button_glow_hover or c.button_glow, layer + 1)
	tex("frame_thick", r[1], r[2], r[3], r[4], hovered and c.frame_hover or c.frame, layer + 2)
	tex("corners", r[1], r[2], r[3], r[4], lit and c.gold or hovered and c.corner_hover or c.corner, layer + 3)
end

local function diamond(cx, cy, size, line_color, layer, fill_color)
	tex("diamond", cx - size / 2, cy - size / 2, size, size, fill_color or B.COLORS.knob, layer)
	tex("diamond_line", cx - size / 2, cy - size / 2, size, size, line_color, layer + 1)
end

local function arrow(name, back, cx, cy, w, h, color)
	if back then
		flipped(name, cx - w / 2, cy - h / 2, w, h, color, 9)
	else
		tex(name, cx - w / 2, cy - h / 2, w, h, color, 9)
	end
end

local function play_glyph(play, cx, cy, color)
	local L = B.L
	local size = L.play_icon

	if play and play.paused then
		local slices = L.play_slices
		local step = size / slices

		for i = 0, slices - 1 do
			local h = size * 1.15 * (1 - i / slices)

			rect(cx - size / 2 + size * L.play_nudge + i * step, cy - h / 2, step + 0.5, h, color, 9)
		end
	else
		local w = size * 0.3

		rect(cx - w * 1.35, cy - size / 2, w, size, color, 9)
		rect(cx + w * 0.35, cy - size / 2, w, size, color, 9)
	end
end

local function clock_text(whole)
	return B.menu().format_time(whole)
end

local function total_text(whole)
	return "/ " .. B.menu().format_time(whole)
end

local function speed_text(speed)
	return B.menu().format_speed(speed)
end

function B.cached_text(slot, value, make)
	local cached = B.text_cache[slot]

	if cached.value ~= value then
		cached.value = value
		cached.text = make(value)
	end

	return cached.text
end

function B.whole_seconds(seconds)
	return math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))
end

function B.view_name(play)
	local st = B.state
	local mode = play and (play.dog_eid and "dog" or play.pov_mode) or nil
	local eid = play and (play.dog_eid or play.follow_eid) or nil

	if st.name_text == nil or st.name_mode ~= mode or st.name_eid ~= eid or st.t >= st.name_due then
		st.name_mode, st.name_eid = mode, eid
		st.name_due = st.t + B.KEY_REFRESH
		st.name_text = B.menu().view_name()
	end

	return st.name_text
end

local function time_box(r, shown, kind, hovered, layer)
	local L, c = B.L, B.COLORS
	local st = B.state
	local typing = st.typing == kind
	local size = kind == "jump" and L.jump_font_size or L.trim_box_font_size
	local value = shown

	tex("square", r[1], r[2], r[3], r[4], c.box, layer)
	tex("frame", r[1], r[2], r[3], r[4], typing and c.gold or hovered and c.frame_hover or c.frame, layer + 1)

	if typing and not st.type_all then
		local typed

		value, typed = B.typed_text()

		local w = math.min(r[3] - L.select_pad * 2, B.measured_width(value, size))
		local x = r[1] + (r[3] - w) / 2
		local color = st.type_digits ~= "" and not B.clip().parse_time(st.type_digits) and c.bad or c.text_bright

		text(x, r[2], r[1] + r[3] - x, r[4], value, c.dim, size, layer + 3, "left")
		text(x, r[2], r[1] + r[3] - x, r[4], typed, color, size, layer + 4, "left")

		if st.t % 1 < 0.5 then
			rect(x + B.measured_width(typed, size) + L.caret_gap, r[2] + L.select_pad * 2, L.caret_width, r[4] - L.select_pad * 4, c.gold, layer + 4)
		end

		return
	end

	local w = math.min(r[3] - L.select_pad * 2, B.measured_width(value, size))

	if typing then
		rect(r[1] + (r[3] - w) / 2 - L.select_pad, r[2] + L.select_pad, w + L.select_pad * 2, r[4] - L.select_pad * 2, c.selection, layer + 2)
	end

	text(r[1], r[2], r[3], r[4], value, typing and c.text_bright or c.text, size, layer + 3)
end

local function trim_handle(x, mid, color, layer)
	local L, c = B.L, B.COLORS

	rect(x - L.handle_width / 2, mid - L.handle_height / 2, L.handle_width, L.handle_height, color, layer)
	rect(x - L.handle_grip / 2, mid - L.handle_height / 4, L.handle_grip, L.handle_height / 2, c.knob, layer + 1)
end

function B.normal_track(g, duration, now, marks, track, line_y, track_mid, thick)
	local L, c = B.L, B.COLORS
	local st = B.state
	local list = B.chapters(marks, duration)
	local px = track[1] + math.max(0, math.min(1, now / duration)) * track[3]

	for i = 1, #list do
		local chapter = list[i]
		local x0 = track[1] + chapter[1] / duration * track[3]
		local x1 = track[1] + chapter[2] / duration * track[3]
		local w = math.max(1, x1 - x0)
		local part = math.max(0, math.min(1, (now - chapter[1]) / math.max(0.001, chapter[2] - chapter[1])))

		rect(x0, line_y, w, thick, st.hover_chapter == chapter and c.rail_hover or c.rail, 3)

		if part > 0 then
			rect(x0, line_y, w * part, thick, c.gold, 4)
		end

		if i > 1 then
			diamond(x0, track_mid, L.cut_size, c.gold, 6, x0 <= px and c.gold or nil)
		end
	end
end

function B.trim_track(g, duration, track, line_y, track_mid, thick)
	local L, c = B.L, B.COLORS
	local st = B.state
	local trim = B.clip().trim
	local from_x = track[1] + trim.from / duration * track[3]
	local to_x = track[1] + trim.to / duration * track[3]
	local band_w = math.max(1, to_x - from_x)
	local band_y = line_y - L.band_pad
	local band_h = thick + L.band_pad * 2

	rect(from_x, band_y, band_w, band_h, c.trim_band, 5)
	rect(from_x, band_y, band_w, L.band_edge, c.trim_edge, 6)
	rect(from_x, band_y + band_h - L.band_edge, band_w, L.band_edge, c.trim_edge, 6)

	local from_lit = st.hover == "handle_from" or st.dragging == "handle_from"
	local to_lit = st.hover == "handle_to" or st.dragging == "handle_to"

	trim_handle(from_x, track_mid, from_lit and c.text_bright or c.trim_edge, 6)
	trim_handle(to_x, track_mid, to_lit and c.text_bright or c.trim_edge, 6)
end

function B.bar_model(g)
	local L, c = B.L, B.COLORS
	local st = B.state
	local M = B.menu()
	local play = B.play()
	local items = begin_items(B.bar_items)
	local bar = g.bar
	local trimming = g.trimming

	rect(bar[1], bar[2], bar[3], bar[4], c.background, 0)
	tex("scanlines", bar[1], bar[2], bar[3], bar[4], c.scanlines, 1)
	rect(bar[1], bar[2], bar[3], 2, c.edge, 2)

	local duration = M.duration()
	local now = st.seek_frac and st.seek_frac * duration or M.current_time()
	local track = g.track
	local marks = M.marks()
	local thick = L.line_height
	local line_y = track[2] + (track[4] - thick) / 2
	local track_mid = track[2] + track[4] / 2
	local f = L.track_frame

	tex("frame", track[1] - f, line_y - f, track[3] + f * 2, thick + f * 2, c.frame, 2)

	if duration > 0 then
		local px = track[1] + math.max(0, math.min(1, now / duration)) * track[3]

		B.normal_track(g, duration, now, marks, track, line_y, track_mid, thick)

		if trimming then
			B.trim_track(g, duration, track, line_y, track_mid, thick)
		end

		tex("diamond", px - L.playhead / 2, track_mid - L.playhead / 2, L.playhead, L.playhead, c.knob, 8)
		tex("diamond_line", px - L.playhead / 2, track_mid - L.playhead / 2, L.playhead, L.playhead, c.gold, 9)

		local row = g.icons
		local colors = M.layout()

		for i = 1, #marks do
			local marker = marks[i]

			if marker.t <= duration then
				local mx = row[1] + marker.t / duration * row[3]
				local color = M.marker_color(colors, marker)
				local on_top = marker == st.hover_marker
				local size = on_top and L.icon_size * M.MARKER_HOVER_GROW or L.icon_size

				rect(mx - L.tick_width / 2, row[2] + row[4] - 2, L.tick_width, line_y - row[2] - row[4] + 2, color, on_top and 8 or 5)

				if M.state.icon_ok[marker.kind] then
					local drawn = size * (M.MARKER_ICON_SCALE[marker.kind] or 1)
					local layer = on_top and 10 or M.MARKER_BEHIND[marker.kind] and 6 or 7

					icon(mx - drawn / 2, row[2] + row[4] / 2 - drawn / 2, drawn, drawn, color, layer, M.MARKER_ICONS[marker.kind])
				else
					rect(mx - size / 4, row[2] + row[4] / 2 - size / 4, size / 2, size / 2, color, on_top and 10 or 7)
				end
			end
		end
	else
		rect(track[1], line_y, track[3], thick, c.rail, 3)
	end

	local now_text = B.cached_text("now", B.whole_seconds(now), clock_text)
	local tr, to = g.time, g.total

	text(tr[1], tr[2], tr[3], tr[4], now_text, c.text, L.time_font_size, 4, "left")
	text(to[1] + B.text_width(#now_text, L.time_font_size) + L.total_gap, to[2], to[3], to[4], B.cached_text("total", B.whole_seconds(duration), total_text), c.dim, L.total_font_size, 4, "left")

	for id, r in pairs(g.buttons) do
		if r.on then
			B.button_model(g, id, r, play)
		end
	end

	local speed = play and play.speed() or 1
	local strack = g.speed_track
	local hw = L.speed_handle_width
	local rail_x, rail_w = strack[1] + hw / 2, strack[3] - hw
	local smid = strack[2] + strack[4] / 2
	local kx = rail_x + M.frac_from_speed(speed) * rail_w
	local tick = L.speed_tick
	local sl, sc = g.speed_label, g.speed_caption

	rect(rail_x, smid - L.speed_line / 2, rail_w, L.speed_line, c.dim, 4)
	rect(rail_x, smid - tick / 2, L.speed_tick_width, tick, c.dim, 4)
	rect(rail_x + rail_w - L.speed_tick_width, smid - tick / 2, L.speed_tick_width, tick, c.dim, 4)
	rect(rail_x, smid - L.speed_line / 2, kx - rail_x, L.speed_line, c.gold, 5)
	diamond(kx, smid, hw, (st.dragging == "speed" or st.hover == "speed_track") and c.gold or c.text, 6)
	text(sl[1], sl[2], sl[3], sl[4], B.cached_text("speed", speed, speed_text), c.text, L.speed_font_size, 4, "left")
	text(sc[1], sc[2], sc[3], sc[4], B.SPEED_CAPTION, c.dim, L.caption_font_size, 4, "left")

	if trimming then
		local trim = B.clip().trim

		time_box(g.from_box, B.cached_text("from", B.whole_seconds(trim.from), clock_text), "from", st.hover == "from_box", 10)
		time_box(g.to_box, B.cached_text("to", B.whole_seconds(trim.to), clock_text), "to", st.hover == "to_box", 10)
	else
		local jc = g.jump_caption

		text(jc[1], jc[2], jc[3], jc[4], B.JUMP_CAPTION, c.dim, L.caption_font_size, 4)
		time_box(g.jump_box, now_text, "jump", st.hover == "jump_box", 4)

		local view = g.view

		tex("square", view[1], view[2], view[3], view[4], c.name_box, 4)
		tex("frame", view[1], view[2], view[3], view[4], (st.picker or st.hover == "view") and c.frame_hover or c.frame, 5)
		text(view[1] + L.name_padding, view[2], view[3] - L.name_padding * 2, view[4], B.view_name(play), c.text, L.name_font_size, 9, nil, B.NAME_FONT)
	end

	if g.picks and play then
		local watched = B.picked_eid(play)

		for i = 1, #g.picks do
			local r = g.picks[i]
			local entry = st.picks[i]
			local look = entry.eid == watched and "lit" or st.hover == B.PICK_IDS[i] and "hover" or nil

			button(r, look, 14)
			text(r[1] + L.pick_padding, r[2], r[3] - L.pick_padding * 2, r[4], entry.label, c.text, L.pick_font_size, 18, "left", B.NAME_FONT)
		end
	end

	local tip = nil
	local tip_x = nil

	if st.hover_marker and duration > 0 then
		local marker = st.hover_marker

		if st.tip_marker ~= marker then
			local plain, rich = M.marker_text(M.layout(), marker)
			local at = M.format_time(marker.t)

			st.tip_marker = marker
			st.tip_rich = at .. "  " .. rich
			st.tip_marker_plain = at .. "  " .. plain
		end

		tip = st.tip_rich
		tip_x = g.icons[1] + marker.t / duration * g.icons[3]
		st.tip_plain = st.tip_marker_plain
	elseif trimming and duration > 0 and (B.DRAG_HANDLES[st.dragging or ""] or B.DRAG_HANDLES[st.hover or ""]) then
		local trim = B.clip().trim
		local at = (st.dragging or st.hover) == "handle_from" and trim.from or trim.to

		tip = B.cached_text("tip", B.whole_seconds(at), clock_text)
		tip_x = track[1] + at / duration * track[3]
		st.tip_plain = tip
	elseif (st.hover == "track" or st.dragging == "seek") and st.hover_frac and duration > 0 then
		tip = B.cached_text("tip", B.whole_seconds(st.hover_frac * duration), clock_text)
		tip_x = track[1] + st.hover_frac * track[3]
		st.tip_plain = tip
	end

	if tip then
		local w = B.measured_width(st.tip_plain, L.tip_font_size) + L.tip_padding * 2
		local x = math.max(L.margin, math.min(bar[3] - L.margin - w, tip_x - w / 2))
		local y = bar[2] - L.tip_gap - L.tip_height

		rect(x, y, w, L.tip_height, c.tip, 11)
		tex("frame", x, y, w, L.tip_height, c.frame_hover, 12)
		text(x, y, w, L.tip_height, tip, c.text, L.tip_font_size, 13)
	end

	return items
end

function B.button_model(g, id, r, play)
	local L, c = B.L, B.COLORS
	local st = B.state
	local M = B.menu()
	local hovered = st.hover == id
	local held = hovered and st.pressed == id
	local look = (held or B.lit(id) == true) and "lit" or hovered and "hover" or "idle"
	local mx, my = r[1] + r[3] / 2, r[2] + r[4] / 2

	if id == "pause" then
		local b = L.play_bracket

		tex("square", r[1], r[2], r[3], r[4], c.play, 4)
		tex("grain", r[1], r[2], r[3], r[4], c.play_grain, 5)
		tex("glow_up", r[1], r[2], r[3], r[4], hovered and c.play_glow_hover or c.play_glow, 5)
		tex("frame", r[1], r[2], r[3], r[4], c.frame, 6)
		tex("brackets", r[1] - b, r[2] - b, r[3] + b * 2, r[4] + b * 2, c.gold, 7)
		play_glyph(play, mx, my, held and c.key or hovered and c.text_bright or c.gold)
	elseif B.SKIP_BUTTONS[id] then
		local color = look == "idle" and c.text or c.text_bright
		local gy = my - L.skip_glyph_rise

		button(r, look, 4)

		if id == "back60" or id == "fwd60" then
			arrow("double_arrow", id == "fwd60", mx, gy, L.double_arrow_width, L.double_arrow_height, color)
		else
			arrow("arrow", id == "back10", mx, gy, L.single_arrow_width, L.single_arrow_height, color)
		end

		text(r[1], my + L.skip_caption_drop, r[3], L.skip_caption_height, B.SKIP_TEXT[id], c.body, L.skip_font_size, 9)
	elseif B.ICONS[id] then
		local color = look == "idle" and c.body or c.text_bright
		local x = r[1] + L.toggle_left

		button(r, look, 4)

		if st.icon_ok[id] then
			icon(x, my - L.button_icon / 2, L.button_icon, L.button_icon, color, 9, B.ICONS[id])
		end

		x = x + L.button_icon + L.toggle_icon_gap

		text(x, r[2], r[1] + r[3] - x, r[4], B.label_text(id, play), color, L.toggle_font_size, 9, "left")
	elseif B.TRIM_BUTTONS[id] then
		local color = look == "idle" and c.body or c.text_bright
		local label = id == "trim_from" and g.from_label or g.to_label

		button(r, look, 4)

		if st.trim_icon_ok then
			icon(r[1] + L.trim_pad, my - L.trim_icon / 2, L.trim_icon, L.trim_icon, color, 9, B.TRIM_ICON)
		end

		text(label[1], label[2], label[3], label[4], B.TRIM_TEXT[id], color, L.trim_label_font_size, 9, "left")
	elseif B.TRIM_ACTIONS[id] then
		local ready = id ~= "trim_save" or B.clip().can_save()
		local color = not ready and c.dim or (id == "trim_save" or look ~= "idle") and c.text_bright or c.text

		button(r, ready and id == "trim_save" and "lit" or ready and look or "idle", 4)
		text(r[1], r[2], r[3], r[4], B.LABELS[id], color, L.action_font_size, 9)
	else
		local color = look == "idle" and c.text or c.text_bright

		button(r, look, 4)

		if id == "bm_toggle" then
			local size = L.bookmark_icon

			if M.state.icon_ok[M.BOOKMARK_KIND] then
				icon(mx - size / 2, my - size / 2, size, size, color, 9, M.MARKER_ICONS[M.BOOKMARK_KIND])
			else
				text(r[1], r[2], r[3], r[4], "+", color, L.sign_font_size, 9)
			end
		elseif B.LABELS[id] then
			text(r[1], r[2], r[3], r[4], B.LABELS[id], color, L.sign_font_size, 9)
		else
			arrow("arrow", B.BACK_ARROWS[id], mx, my, L.arrow_width, L.arrow_height, color)
		end
	end

	local cap = g.caps[id]

	if cap then
		text(cap[1], cap[2], cap[3], cap[4], st.tags[id], c.key, L.small_font_size, 9, nil, B.KEY_FONT)
	end
end

function B.corner_model(g)
	local L, c = B.L, B.COLORS
	local st = B.state
	local items = begin_items(B.corner_items)

	for i = 1, #B.CORNER do
		local id = B.CORNER[i][1]
		local row = g.corner[id]
		local hovered = st.hover == id
		local back, label = row.back, row.label

		tex("fade_left", back[1], back[2], back[3], back[4], hovered and c.corner_back_hover or c.corner_back, 0)
		text(label[1], label[2], label[3], label[4], st.corner_text[id] or B.CORNER[i][2], hovered and c.text_bright or B.lit(id) == true and c.gold or c.text, L.corner_font_size, 2, "right", B.CORNER_FONT)
	end

	return items
end

B.text_options = {}

function B.options(align)
	local options = B.text_options[align]

	if not options then
		local UIFonts = require("scripts/managers/ui/ui_fonts")

		options = UIFonts.get_font_options_by_style({
			text_horizontal_alignment = align,
			text_vertical_alignment = "center",
		})
		B.text_options[align] = options
	end

	return options
end

function B.render(ui_renderer, render_settings, items, alpha)
	local Vector3, Vector2 = Vector3, Vector2
	local UIRenderer = require("scripts/managers/ui/ui_renderer")
	local UI = mod.rec.ui
	local previous_alpha = render_settings.alpha_multiplier
	local previous_flags = render_settings.material_flags
	local font_scale = ui_renderer.scale or 1

	render_settings.alpha_multiplier = (previous_alpha or 1) * alpha
	render_settings.material_flags = previous_flags or 0

	for i = 1, #items do
		local it = items[i]
		local z = B.LAYER + it[7]

		local kind = it[1]

		if kind == "rect" then
			UIRenderer.draw_rect(ui_renderer, Vector3(it[2], it[3], z), Vector2(it[4], it[5]), it[6])
		elseif kind == "icon" then
			UIRenderer.draw_texture(ui_renderer, it[8], Vector3(it[2], it[3], z), Vector2(it[4], it[5]), it[6])
		elseif kind == "uv" then
			UIRenderer.draw_texture_uv(ui_renderer, it[8], Vector3(it[2], it[3], z), Vector2(it[4], it[5]), it[9], it[6])
		else
			local font = it[11] or B.FONT
			local size = UI.fitted_size(ui_renderer, it[8], font, it[9], it[4])

			UIRenderer.draw_text(ui_renderer, it[8], math.max(1, size * font_scale), font, Vector3(it[2], it[3], z), Vector2(it[4], it[5]), it[6], B.options(it[10]))
		end
	end

	render_settings.alpha_multiplier = previous_alpha
	render_settings.material_flags = previous_flags
end

function B.element_frame(element, dt, ui_renderer, render_settings, input_service)
	local st = B.state
	local M = B.menu()

	if not B.active() then
		return false
	end

	B.sync_cursor()
	B.refresh_keys(dt)
	M.refresh_icons(dt)
	B.measure_labels(ui_renderer, render_settings.inverse_scale or 1)

	local inverse_scale = render_settings.inverse_scale or 1
	local screen_w = RESOLUTION_LOOKUP.width * inverse_scale
	local screen_h = RESOLUTION_LOOKUP.height * inverse_scale
	local g = B.geometry(screen_w, screen_h)
	local cx, cy = nil, nil
	local pressed, held, released, right_pressed = false, false, false, false

	if st.cursor then
		cx, cy = M.cursor_ui(input_service, inverse_scale)
		pressed = input_service:get("left_pressed")
		held = input_service:get("left_hold")
		released = input_service:get("left_released")
		right_pressed = input_service:get("right_pressed")
	end

	B.type_input()
	B.handle_input(dt, g, cx, cy, pressed, held, released, right_pressed)

	if B.trimming() ~= g.trimming then
		g = B.geometry(screen_w, screen_h)
	end

	st.bar_top = g.bar[2]
	st.drawn_at = Application.time_since_launch()

	if st.alpha > 0.01 then
		B.render(ui_renderer, render_settings, B.bar_model(g), st.alpha)
	end

	if B.corner_visible() then
		B.render(ui_renderer, render_settings, B.corner_model(g), 1)
	end

	return true
end

function B.subtitle_lift(bottom)
	local st = B.state
	local top = st.bar_top

	if not top or st.hidden or not B.active() or Application.time_since_launch() - st.drawn_at > B.DRAWN_WITHIN then
		return 0
	end

	local over = bottom + B.SUBTITLE_GAP - top
	local solid = (st.alpha - B.DIM_ALPHA) / (1 - B.DIM_ALPHA)

	if over <= 0 or solid <= 0 then
		return 0
	end

	return over * math.min(solid, 1)
end

function B.subtitles_bottom(element)
	local scenegraph = element._ui_scenegraph
	local node = scenegraph and scenegraph.subtitles
	local lines = element._letterbox_lines_width

	if not node or not node.world_position or not node.size or not lines or #lines == 0 then
		return nil
	end

	local height = element._letterbox_height or 0
	local spacing = element._letterbox_spacing or 0
	local bottom = node.world_position[2] + node.size[2] / 2 + (#lines * (height + spacing) - spacing) / 2

	if element._secondary_letterbox_added then
		bottom = bottom + #element._secondary_letterbox_lines_width * (height + (element._secondary_letterbox_spacing or 0)) / 2
	end

	return bottom
end

function B.draw_subtitles(func, element, ...)
	if not B.hud_shown() then
		return
	end

	local bottom = B.subtitles_bottom(element)
	local lift = bottom and B.subtitle_lift(bottom) or 0

	if lift <= 0 then
		return func(element, ...)
	end

	local scenegraph = element._ui_scenegraph
	local main = scenegraph.subtitles.world_position
	local second = scenegraph.secondary_subtitles and scenegraph.secondary_subtitles.world_position

	main[2] = main[2] - lift

	if second then
		second[2] = second[2] - lift
	end

	func(element, ...)

	main[2] = main[2] + lift

	if second then
		second[2] = second[2] + lift
	end
end

function B.install()
	if B.installed then
		return
	end

	B.installed = true

	B.play().replay_hook(CLASS.ConstantElementSubtitles, "_draw_widgets", B.draw_subtitles)
end

function B.mod_keys()
	local used = {}
	local saved = Application.user_setting("mods_settings")

	if type(saved) == "table" then
		for _, mod_settings in pairs(saved) do
			if type(mod_settings) == "table" then
				for _, value in pairs(mod_settings) do
					if type(value) == "table" and type(value[1]) == "string" and #value <= 4 then
						used[value[1]] = true
					end
				end
			end
		end
	end

	return used
end

function B.used_keys()
	local used = B.mod_keys()
	local input = Managers.input
	local InputUtils = require("scripts/managers/input/input_utils")

	for s = 1, #B.KEY_SERVICES do
		local alias = input and input:alias_object(B.KEY_SERVICES[s])
		local rows = alias and alias:alias_table()

		if type(rows) == "table" then
			for _, row in pairs(rows) do
				for i = 1, #row do
					local main = InputUtils.split_key(row[i])
					local device = type(main) == "string" and InputUtils.key_device_type(main)

					if device == "keyboard" then
						local name = InputUtils.local_key_name(main, device)

						if name then
							used[name] = true
						end
					end
				end
			end
		end
	end

	return used
end

function B.free_key(wanted, used)
	if not used[wanted] then
		return wanted
	end

	for i = 1, #B.AUTO_KEY_ORDER do
		local key = B.AUTO_KEY_ORDER[i]

		if not used[key] then
			return key
		end
	end

	return nil
end

function B.auto_keys_ready()
	local input = Managers.input
	local save = Managers.save

	return input ~= nil and save ~= nil and input:alias_object("Ingame") ~= nil and Managers.player ~= nil and Managers.player:local_player_safe(1) ~= nil
end

function B.give_key(dmf, setting_id, key, function_name)
	local keys = { key }
	local watch = dmf.local_keys_to_keywatch_result(keys)

	mod:set(setting_id, keys, false)

	if watch and watch.main then
		dmf.add_mod_keybind(mod, setting_id, {
			trigger = "pressed",
			type = "function_call",
			main = watch.main,
			enablers = watch.enablers,
			disablers = watch.disablers,
			function_name = function_name,
		})
	end
end

function B.jump_key_set(used)
	for i = 1, #B.JUMP_KEY_SETS do
		local set = B.JUMP_KEY_SETS[i]
		local free = true

		for k = 1, #set do
			if used[set[k]] then
				free = false
			end
		end

		if free then
			return set
		end
	end

	return nil
end

function B.bind_jump_keys(dmf)
	local set = B.jump_key_set(B.mod_keys())

	if set then
		for i = 1, #B.JUMP_KEYS do
			local setting_id, function_name = B.JUMP_KEYS[i][1], B.JUMP_KEYS[i][2]
			local current = mod:get(setting_id)

			if type(current) ~= "table" or current[1] == nil then
				B.give_key(dmf, setting_id, set[i], function_name)
			end
		end
	end

	mod:set("jump_keys_done", true, false)
end

function B.bind_clip_key(dmf)
	local setting_id, wanted, function_name = B.CLIP_KEY[1], B.CLIP_KEY[2], B.CLIP_KEY[3]
	local current = mod:get(setting_id)

	if type(current) ~= "table" or current[1] == nil then
		local key = B.free_key(wanted, B.used_keys())

		if key then
			B.give_key(dmf, setting_id, key, function_name)
		end
	end

	mod:set("clip_key_done", true, false)
end

function B.bind_auto_keys()
	if B.state.keys_bound then
		return false
	end

	local auto_done = mod:get("auto_keys_done") == true
	local jump_done = mod:get("jump_keys_done") == true
	local clip_done = mod:get("clip_key_done") == true

	if auto_done and jump_done and clip_done then
		B.state.keys_bound = true

		return false
	end

	if not B.auto_keys_ready() then
		return false
	end

	local dmf = get_mod("DMF")

	if not jump_done then
		B.bind_jump_keys(dmf)
	end

	if not auto_done then
		local used = B.used_keys()

		for i = 1, #B.AUTO_KEYS do
			local setting_id, wanted, function_name = B.AUTO_KEYS[i][1], B.AUTO_KEYS[i][2], B.AUTO_KEYS[i][3]
			local current = mod:get(setting_id)

			if type(current) ~= "table" or current[1] == nil then
				local key = B.free_key(wanted, used)

				if key then
					used[key] = true

					B.give_key(dmf, setting_id, key, function_name)
				end
			end
		end

		mod:set("auto_keys_done", true, false)
	end

	if not clip_done then
		B.bind_clip_key(dmf)
	end

	B.state.keys_bound = true
	B.state.keys_wait = 0

	return true
end

return B

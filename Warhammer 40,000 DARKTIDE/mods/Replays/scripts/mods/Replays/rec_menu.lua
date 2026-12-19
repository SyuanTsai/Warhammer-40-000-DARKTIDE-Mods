local mod = get_mod("Replays")
local FS = mod.rec.fs
local S = mod.rec.serialize

local M = {}

M.CLASS_NAME = "HudElementReplaysMenu"
M.FILENAME = "Replays/scripts/mods/Replays/rec_menu_element"
M.SPEED_MIN = 0.05
M.SPEED_MAX = 6
M.SPEED_STEP = 0.05
M.SIZE_MIN = 0.6
M.EDGE = 8
M.CORNER_GRAB = 16
M.REPEAT_DELAY = 0.35
M.REPEAT_EVERY = 0.05
M.MARKER_LEAD = 3
M.ICON_CHECK_EVERY = 1
M.POLL_EVERY = 0.25
M.LAYOUT_FILE = "playback_menu_layout.lua"
M.TITLE_FONT = "arial"
M.TIP_ROWS = 4
M.tips = {}
M.MARKER_HOVER_GROW = 1.3
M.MARKER_ICON_SCALE = { 2, 1.3 / 1.15 * M.MARKER_HOVER_GROW, 1.3 / 1.15 * M.MARKER_HOVER_GROW, 1, 1.3 / 1.15 * M.MARKER_HOVER_GROW }
M.MARKER_BEHIND = { true }
M.HIDDEN_IN_GROUPS = {
	disabled = true,
	popup = true,
	prologue_cutscene = true,
	cutscene = true,
	in_hub_view = true,
	in_view = true,
	testify = true,
}

M.PACKAGES = {
	"packages/ui/views/penance_overview_view/penance_overview_view",
	"packages/ui/views/group_finder_view/group_finder_view",
}

M.BOOKMARK_KIND = 6
M.MARKER_ICONS = {
	"content/ui/materials/hud/interactions/icons/objective_side",
	"content/ui/materials/hud/interactions/icons/environment_alert",
	"content/ui/materials/icons/player_states/dead",
	"content/ui/materials/icons/generic/danger",
	"content/ui/materials/icons/difficulty/flat/difficulty_skull_auric",
	"content/ui/materials/icons/generic/bookmark",
	"content/ui/materials/icons/circumstances/havoc/havoc_mutator_heinous_rituals",
	"content/ui/materials/icons/circumstances/havoc/havoc_mutator_heinous_rituals",
}

M.MARKER_COLORS = {
	"marker_objective",
	"marker_player",
	"marker_player",
	"marker_boss",
	"marker_twins",
	"marker_bookmark",
	"marker_hexbound",
	"marker_daemonhost",
}

M.DEFAULTS = {
	width = 490,
	padding = 23,
	title_height = 34,
	row_height = 33,
	row_gap = 16,
	border = 2,
	accent_height = 2,
	button_border = 1,
	layer = 909,
	font_type = "arial",
	font_size = 16,
	title_font_size = 20,
	title_text = mod:localize("menu_title"),
	close_size = 22,
	speed_button_width = 22,
	speed_track_width = 160,
	speed_label_width = 46,
	speed_handle_width = 12,
	speed_track_height = 9,
	progress_height = 8.4,
	progress_segments = 1,
	progress_gap = 2,
	playhead_width = 3,
	marker_size = 18.4,
	marker_gap = 3,
	marker_tick_width = 2,
	button_width = 70,
	pause_width = 106,
	button_gap = 9,
	arrow_width = 56,
	bookmark_button_width = 40,
	grip_size = 14,
	idle_alpha = 0.3,
	idle_delay = 7.0909,
	fade_speed = 4,
	tooltip_width = 83,
	tooltip_height = 28,
	tooltip_padding = 12,
	colors = {
		background = { 238, 20, 22, 26 },
		border = { 255, 74, 70, 58 },
		accent = { 255, 226, 199, 126 },
		title_bar = { 248, 28, 30, 36 },
		title_text = { 255, 226, 199, 126 },
		text = { 255, 233, 228, 214 },
		button = { 255, 36, 39, 46 },
		button_border = { 255, 78, 74, 60 },
		button_hover = { 255, 60, 58, 50 },
		button_pressed = { 255, 126, 110, 66 },
		button_text = { 255, 233, 228, 214 },
		button_active = { 255, 96, 84, 48 },
		close_hover = { 255, 150, 40, 40 },
		track = { 255, 46, 48, 54 },
		handle = { 255, 226, 199, 126 },
		progress_empty = { 255, 58, 58, 60 },
		progress_fill = { 255, 226, 199, 126 },
		playhead = { 255, 255, 243, 207 },
		tooltip_background = { 242, 14, 15, 18 },
		tooltip_border = { 255, 141, 132, 104 },
		tooltip_text = { 255, 233, 228, 214 },
		marker_objective = { 255, 226, 199, 126 },
		marker_player = { 255, 233, 228, 214 },
		marker_boss = { 255, 235, 96, 84 },
		marker_twins = { 255, 255, 196, 64 },
		marker_bookmark = { 255, 255, 255, 255 },
		marker_hexbound = { 255, 233, 228, 214 },
		marker_daemonhost = { 255, 202, 62, 255 },
		grip = { 255, 141, 132, 104 },
	},
}

M.SIZED_WIDE = {
	"speed_button_width", "speed_track_width", "speed_label_width", "button_width", "pause_width", "button_gap",
	"arrow_width", "bookmark_button_width", "tooltip_width",
}

M.SIZED_TALL = { "title_height", "row_gap", "progress_height" }

M.SIZED_BOTH = {
	"padding", "border", "accent_height", "button_border", "font_size", "title_font_size", "close_size",
	"speed_handle_width", "speed_track_height", "progress_gap", "playhead_width", "marker_size", "marker_gap",
	"marker_tick_width", "grip_size", "tooltip_height", "tooltip_padding",
}

M.state = {
	open = false,
	dragging = nil,
	pressed = nil,
	pressed_marker = nil,
	hover = nil,
	hover_marker = nil,
	over_window = false,
	alpha = 1,
	last_click = -math.huge,
	t = 0,
	x = nil,
	y = nil,
	w = nil,
	h = nil,
	drag_dx = 0,
	drag_dy = 0,
	anchor = { 0, 0, 0, 0, 0, 0 },
	seek_frac = nil,
	hover_frac = nil,
	repeat_at = nil,
	cursor_pushed = false,
	poll_wait = 0,
	layout_text = nil,
	layout = nil,
	scaled = nil,
	scaled_from = nil,
	scaled_w = nil,
	scaled_h = nil,
	was_playing = false,
	was_legacy = false,
	icon_wait = 0,
	icon_ok = {},
	marks = nil,
	marks_shown = nil,
	marks_books = nil,
	marks_count = -1,
}

function M.play()
	return mod.rec.playback
end

function M.markers()
	return mod.rec.markers
end

function M.merge(base, over)
	local out = {}

	for k, v in pairs(base) do
		if type(v) == "table" then
			local copy = {}

			for i, c in pairs(v) do
				copy[i] = c
			end

			out[k] = copy
		else
			out[k] = v
		end
	end

	if type(over) ~= "table" then
		return out
	end

	for k, v in pairs(over) do
		local default = base[k]

		if k == "colors" and type(v) == "table" then
			for name, color in pairs(v) do
				if out.colors[name] and M.is_color(color) then
					out.colors[name] = { color[1], color[2], color[3], color[4] }
				end
			end
		elseif default ~= nil and type(v) == type(default) and type(v) ~= "table" and (k ~= "font_type" or Managers.font:data_by_type(v) ~= nil) then
			out[k] = v
		end
	end

	return out
end

function M.is_color(c)
	return type(c) == "table" and #c == 4 and type(c[1]) == "number" and type(c[2]) == "number" and type(c[3]) == "number" and type(c[4]) == "number"
end

function M.layout()
	local layout = M.state.layout

	if not layout then
		layout = M.merge(M.DEFAULTS, nil)
		M.state.layout = layout
	end

	return layout
end

function M.base_height(L)
	return L.title_height + L.padding * 2 + L.row_height * 6 + L.row_gap * 5
end

function M.clamp_size(base, w, h, screen_w, screen_h)
	local min_w = base.width * M.SIZE_MIN
	local min_h = M.base_height(base) * M.SIZE_MIN

	w = tonumber(w) or base.width
	h = tonumber(h) or M.base_height(base)

	if w ~= w then
		w = base.width
	end

	if h ~= h then
		h = M.base_height(base)
	end

	w = math.max(min_w, math.min(w, math.max(min_w, screen_w or w)))
	h = math.max(min_h, math.min(h, math.max(min_h, screen_h or h)))

	return w, h
end

function M.size(screen_w, screen_h)
	local st = M.state
	local base = M.layout()

	if not st.w then
		local saved = mod.get and mod:get("playback_menu_size")

		if type(saved) == "table" then
			st.w, st.h = saved[1], saved[2]
		end
	end

	st.w, st.h = M.clamp_size(base, st.w, st.h, screen_w, screen_h)

	return st.w, st.h
end

function M.set_size(w, h)
	local st = M.state

	if w ~= st.w or h ~= st.h then
		st.w, st.h = w, h
		st.scaled = nil
	end
end

function M.sized_layout(layout, w, h)
	local out = {}
	local sx = w / layout.width
	local sy = h / M.base_height(layout)
	local sf = math.min(sx, sy)

	for k, v in pairs(layout) do
		out[k] = v
	end

	for i = 1, #M.SIZED_WIDE do
		out[M.SIZED_WIDE[i]] = layout[M.SIZED_WIDE[i]] * sx
	end

	for i = 1, #M.SIZED_TALL do
		out[M.SIZED_TALL[i]] = layout[M.SIZED_TALL[i]] * sy
	end

	for i = 1, #M.SIZED_BOTH do
		out[M.SIZED_BOTH[i]] = layout[M.SIZED_BOTH[i]] * sf
	end

	out.border = math.max(1, out.border)
	out.button_border = math.max(1, out.button_border)
	out.marker_tick_width = math.max(1, out.marker_tick_width)
	out.width = w
	out.height = h
	out.row_height = (h - out.title_height - out.padding * 2 - out.row_gap * 5) / 6

	return out
end

function M.scaled_layout()
	local st = M.state
	local layout = M.layout()
	local w = st.w or layout.width
	local h = st.h or M.base_height(layout)

	if not st.scaled or st.scaled_from ~= layout or st.scaled_w ~= w or st.scaled_h ~= h then
		st.scaled = M.sized_layout(layout, w, h)
		st.scaled_from = layout
		st.scaled_w = w
		st.scaled_h = h
	end

	return st.scaled
end

function M.layout_path()
	local base = FS and FS.appdata_dir and FS.appdata_dir()

	if not base then
		return nil
	end

	return base .. "/replays/" .. M.LAYOUT_FILE
end

function M.read_layout_file(text)
	if text == M.state.layout_text then
		return false
	end

	M.state.layout_text = text

	local over = text and S and S.decode(text) or nil

	M.state.layout = M.merge(M.DEFAULTS, type(over) == "table" and over or nil)

	return true
end

function M.poll_layout(dt)
	local st = M.state

	st.poll_wait = st.poll_wait - (tonumber(dt) or 0)

	if st.poll_wait > 0 then
		return false
	end

	st.poll_wait = M.POLL_EVERY

	local path = M.layout_path()

	if not path then
		return false
	end

	return M.read_layout_file(FS.read_all(path))
end

function M.round_speed(v)
	v = math.floor(v / M.SPEED_STEP + 0.5) * M.SPEED_STEP

	return math.max(M.SPEED_MIN, math.min(M.SPEED_MAX, v))
end

function M.speed_from_frac(frac)
	frac = math.max(0, math.min(1, frac))

	return M.round_speed(M.SPEED_MIN + frac * (M.SPEED_MAX - M.SPEED_MIN))
end

function M.frac_from_speed(speed)
	return (speed - M.SPEED_MIN) / (M.SPEED_MAX - M.SPEED_MIN)
end

function M.format_time(seconds)
	seconds = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))

	local h = math.floor(seconds / 3600)
	local m = math.floor((seconds % 3600) / 60)
	local s = seconds % 60

	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s)
	end

	return string.format("%02d:%02d", m, s)
end

function M.format_speed(speed)
	return tostring(math.floor(speed * 100 + 0.5)) .. " %"
end

function M.height(L)
	return L.height or M.base_height(L)
end

function M.default_position(L, screen_w, screen_h)
	return math.floor((screen_w - L.width) / 2), 80
end

function M.clamp_position(L, x, y, screen_w, screen_h)
	local h = M.height(L)

	x = math.max(0, math.min(x, screen_w - L.width))
	y = math.max(0, math.min(y, screen_h - h))

	return x, y
end

function M.geometry(L, x, y)
	local g = {}
	local w = L.width
	local pad = L.padding
	local rh = L.row_height
	local inner = w - pad * 2
	local h = M.height(L)

	g.window = { x, y, w, h }
	g.title = { x, y, w, L.title_height }
	g.accent = { x, y, w, L.accent_height }
	g.close = { x + w - pad - L.close_size, y + (L.title_height - L.close_size) / 2, L.close_size, L.close_size }
	g.resize = { x + w - L.grip_size, y + h - L.grip_size, L.grip_size, L.grip_size }

	local e, c = M.EDGE, math.max(M.CORNER_GRAB, L.grip_size)
	local half = e / 2

	g.resize_nw = { x - half, y - half, c, c }
	g.resize_ne = { x + w - c + half, y - half, c, c }
	g.resize_sw = { x - half, y + h - c + half, c, c }
	g.resize_se = { x + w - c + half, y + h - c + half, c, c }
	g.resize_n = { x, y - half, w, e }
	g.resize_s = { x, y + h - half, w, e }
	g.resize_w = { x - half, y, e, h }
	g.resize_e = { x + w - half, y, e, h }

	local row = y + L.title_height + pad
	local speed_block = L.speed_button_width * 2 + L.speed_track_width + L.speed_label_width + L.button_gap * 3
	local right = x + w - pad

	g.time_text = { x + pad, row, inner - speed_block - L.button_gap, rh }
	g.speed_label = { right - L.speed_label_width, row, L.speed_label_width, rh }
	g.speed_plus = { g.speed_label[1] - L.button_gap - L.speed_button_width, row, L.speed_button_width, rh }
	g.speed_track = { g.speed_plus[1] - L.button_gap - L.speed_track_width, row, L.speed_track_width, rh }
	g.speed_minus = { g.speed_track[1] - L.button_gap - L.speed_button_width, row, L.speed_button_width, rh }

	row = row + rh + L.row_gap

	local stack = L.marker_size + L.marker_gap + L.progress_height
	local top = row + (rh - stack) / 2

	g.marker_row = { x + pad, top, inner, L.marker_size }
	g.progress = { x + pad, top + L.marker_size + L.marker_gap, inner, L.progress_height }
	g.progress_hit = { x + pad, row, inner, rh }

	row = row + rh + L.row_gap

	local transport = L.button_width * 4 + L.pause_width + L.button_gap * 4
	local tx = x + (w - transport) / 2

	g.back60 = { tx, row, L.button_width, rh }
	g.back10 = { tx + L.button_width + L.button_gap, row, L.button_width, rh }
	g.pause = { g.back10[1] + L.button_width + L.button_gap, row, L.pause_width, rh }
	g.fwd10 = { g.pause[1] + L.pause_width + L.button_gap, row, L.button_width, rh }
	g.fwd60 = { g.fwd10[1] + L.button_width + L.button_gap, row, L.button_width, rh }

	row = row + rh + L.row_gap
	g.bm_prev = { x + pad, row, L.arrow_width, rh }
	g.bm_toggle = { right - L.bookmark_button_width, row, L.bookmark_button_width, rh }
	g.bm_next = { g.bm_toggle[1] - L.button_gap - L.arrow_width, row, L.arrow_width, rh }
	g.bm_label = { g.bm_prev[1] + L.arrow_width + L.button_gap, row, g.bm_next[1] - L.button_gap - (g.bm_prev[1] + L.arrow_width + L.button_gap), rh }

	row = row + rh + L.row_gap
	g.prev = { x + pad, row, L.arrow_width, rh }
	g.next = { right - L.arrow_width, row, L.arrow_width, rh }
	g.name = { g.prev[1] + L.arrow_width + L.button_gap, row, g.next[1] - L.button_gap - (g.prev[1] + L.arrow_width + L.button_gap), rh }

	row = row + rh + L.row_gap

	local toggles = #M.TOGGLES
	local toggle_w = (inner - L.button_gap * (toggles - 1)) / toggles

	for i = 1, toggles do
		g[M.TOGGLES[i]] = { x + pad + (i - 1) * (toggle_w + L.button_gap), row, toggle_w, rh }
	end

	return g
end

M.TOGGLES = { "freecam", "thirdperson", "hud", "outlines" }

M.HIT_ORDER = {
	"resize_nw", "resize_ne", "resize_sw", "resize_se", "resize_n", "resize_s", "resize_w", "resize_e",
	"close",
	"speed_minus", "speed_track", "speed_plus",
	"progress_hit",
	"back60", "back10", "pause", "fwd10", "fwd60",
	"bm_prev", "bm_next", "bm_toggle",
	"prev", "next",
	"freecam", "thirdperson", "hud", "outlines",
	"title",
}

M.BUTTONS = {
	close = true,
	back60 = true,
	back10 = true,
	pause = true,
	fwd10 = true,
	fwd60 = true,
	bm_prev = true,
	bm_next = true,
	bm_toggle = true,
	freecam = true,
	prev = true,
	next = true,
	thirdperson = true,
	hud = true,
	outlines = true,
}

M.REPEATING = {
	speed_minus = true,
	speed_plus = true,
}

function M.inside(rect, cx, cy)
	return rect ~= nil and cx >= rect[1] and cx <= rect[1] + rect[3] and cy >= rect[2] and cy <= rect[2] + rect[4]
end

function M.hit(g, cx, cy)
	for i = 1, #M.HIT_ORDER do
		local id = M.HIT_ORDER[i]

		if M.inside(g[id], cx, cy) then
			return id
		end
	end

	return nil
end

function M.offset()
	local play = M.play()

	return play and play.window_from or 0
end

function M.duration()
	local play = M.play()
	local reader = play and play.reader
	local ticks = reader and reader.tick_count or 0

	return math.max(0, ticks * (play and play.tick_period or 0) - M.offset())
end

function M.current_time()
	local play = M.play()

	return play and math.max(0, play.time - M.offset()) or 0
end

function M.view_name()
	local play = M.play()

	if not play then
		return ""
	end

	if play.dog_eid then
		return M.with_class(play.dog_eid, play.dog_name(play.dog_eid))
	end

	if play.pov_mode == "free" then
		return mod:localize("free_cam_keybind")
	end

	if play.pov_mode == "follow" and play.follow_eid and play.follow_name then
		return M.with_class(play.follow_eid, tostring(play.follow_name(play.follow_eid)))
	end

	if play.viewer_name then
		local name = play.viewer_name()

		if name then
			return M.with_class(0, tostring(name))
		end
	end

	return ""
end

function M.with_class(eid, name)
	local play = M.play()
	local icon = play and play.class_icon and play.class_icon(eid)

	if not icon then
		return name
	end

	local tag, rest = string.match(name, "^({#color%([^)]*%)})(.*)$")

	if tag then
		return tag .. icon .. " " .. rest
	end

	return icon .. " " .. name
end

function M.replay_file()
	local play = M.play()
	local settings = mod.settings

	if not play or not settings or not settings.dir or not play.filename then
		return nil, nil
	end

	return M.file_dir(play.path, play.filename) or settings.dir, play.filename
end

function M.file_dir(path, file)
	if type(path) ~= "string" or type(file) ~= "string" or #path <= #file + 1 or string.sub(path, -#file) ~= file then
		return nil
	end

	return string.sub(path, 1, #path - #file - 1)
end

function M.bookmark_list()
	local MK = M.markers()
	local dir, file = M.replay_file()

	if not MK or not dir then
		return {}
	end

	return MK.bookmarks(dir, file)
end

function M.toggle_bookmark()
	local MK = M.markers()
	local dir, file = M.replay_file()
	local play = M.play()

	if not MK or not dir or not play or play.state ~= "playing" then
		return nil
	end

	local added = MK.toggle_bookmark(dir, file, M.current_time() + M.offset())

	M.state.marks = nil

	return added
end

function M.remove_bookmark(time)
	local MK = M.markers()
	local dir, file = M.replay_file()

	if not MK or not dir then
		return false
	end

	local removed = MK.remove_bookmark(dir, file, time + M.offset())

	M.state.marks = nil

	return removed
end

function M.jump_bookmark(direction)
	local MK = M.markers()
	local play = M.play()

	if not MK or not play or play.state ~= "playing" then
		return false
	end

	local list = M.bookmark_list()
	local now = M.current_time() + M.offset()
	local index = MK.bookmark_step(list, now, direction)

	if not index then
		return false
	end

	play.skip(list[index] - now)

	return true
end

function M.jump_to_marker(marker)
	local MK = M.markers()
	local play = M.play()

	if not MK or not play or not marker then
		return false
	end

	local lead = marker.kind == MK.KIND.BOOKMARK and 0 or M.MARKER_LEAD

	play.skip(math.max(0, marker.t - lead) - M.current_time())

	return true
end

function M.marks()
	local st = M.state
	local MK = M.markers()

	if not MK then
		return {}
	end

	local shown = MK.shown()
	local books = M.bookmark_list()
	local offset = M.offset()

	if st.marks and st.marks_shown == shown and st.marks_books == books and st.marks_count == #books and st.marks_offset == offset then
		return st.marks
	end

	local out = {}

	for i = 1, #shown do
		local marker = shown[i]

		if offset <= 0 then
			out[#out + 1] = marker
		elseif marker.t >= offset then
			local moved = {}

			for key, value in pairs(marker) do
				moved[key] = value
			end

			moved.t = marker.t - offset
			out[#out + 1] = moved
		end
	end

	for i = 1, #books do
		if books[i] >= offset then
			out[#out + 1] = { t = books[i] - offset, kind = MK.KIND.BOOKMARK }
		end
	end

	st.marks = out
	st.marks_shown = shown
	st.marks_books = books
	st.marks_count = #books
	st.marks_offset = offset

	return out
end

function M.player_color(marker)
	local play = M.play()
	local info = play and play.roster_entry and play.roster_entry(marker.roster, marker.slot)

	return mod.rec.hudlink.player_color(info, marker.slot)
end

function M.marker_color(L, marker)
	local MK = M.markers()

	if marker.kind == MK.KIND.DOWN or marker.kind == MK.KIND.DEATH then
		return M.player_color(marker) or L.colors.marker_player
	end

	return L.colors[M.MARKER_COLORS[marker.kind]] or L.colors.text
end

function M.colored(text, color)
	return string.format("{#color(%d,%d,%d)}%s{#reset()}", color[2], color[3], color[4], text)
end

function M.marker_text(L, marker)
	local KIND = M.markers().KIND
	local kind = marker.kind

	if kind == KIND.OBJECTIVE then
		local text = type(marker.header) == "string" and Localize(marker.header) or ""

		if text == "" or string.find(text, "^<unlocalized") then
			text = mod:localize("marker_objective")
		end

		return text, text
	elseif kind == KIND.DOWN or kind == KIND.DEATH then
		local label = mod:localize(kind == KIND.DOWN and "marker_downed" or "marker_died")
		local name = marker.name ~= "" and marker.name or "?"

		return string.format("%s (%s)", label, name), string.format("%s (%s)", label, M.colored(name, M.marker_color(L, marker)))
	elseif kind == KIND.BOSS then
		local text = string.format("%s (%s)", mod:localize("marker_boss"), marker.name ~= "" and marker.name or "?")

		return text, text
	elseif kind == KIND.TWINS or kind == KIND.HEXBOUND or kind == KIND.DAEMONHOST then
		local text = mod:localize(M.MARKER_COLORS[kind])

		return text, text
	end

	local text = mod:localize("bookmark_keybind")

	return text, text
end

function M.marker_at(L, g, marks, duration, cx, cy)
	if duration <= 0 or not cx then
		return nil
	end

	local row, bar = g.marker_row, g.progress

	if cy < row[2] or cy > bar[2] + bar[4] or cx < bar[1] - L.marker_size or cx > bar[1] + bar[3] + L.marker_size then
		return nil
	end

	local best, best_gap = nil, L.marker_size / 2

	for i = 1, #marks do
		local marker = marks[i]

		if marker.t <= duration then
			local gap = math.abs(bar[1] + marker.t / duration * bar[3] - cx)

			if gap <= best_gap then
				best, best_gap = marker, gap
			end
		end
	end

	return best
end

function M.act(id)
	local X = mod.rec.compat

	if X and X.as_game then
		return X.as_game(M.act_now, id)
	end

	return M.act_now(id)
end

function M.act_now(id)
	local play = M.play()

	if not play then
		return false
	end

	if id == "close" then
		M.close_with_notice()
	elseif id == "speed_minus" then
		play.set_speed(play.speed() - M.SPEED_STEP)
	elseif id == "speed_plus" then
		play.set_speed(play.speed() + M.SPEED_STEP)
	elseif id == "back60" then
		play.skip(-60)
	elseif id == "back10" then
		play.skip(-10)
	elseif id == "fwd10" then
		play.skip(10)
	elseif id == "fwd60" then
		play.skip(60)
	elseif id == "pause" then
		play.toggle_pause()
	elseif id == "bm_prev" then
		M.jump_bookmark(-1)
	elseif id == "bm_next" then
		M.jump_bookmark(1)
	elseif id == "bm_toggle" then
		M.toggle_bookmark()
	elseif id == "marker" then
		M.jump_to_marker(M.state.acting_marker)
	elseif id == "freecam" then
		if not M.in_free_cam(play) then
			M.close_with_notice()
		end

		play.toggle_free_cam()
	elseif id == "thirdperson" then
		play.cycle_view_style()
	elseif id == "hud" then
		local ui = mod.rec.ui

		if ui then
			ui.toggle_hud()
		end
	elseif id == "outlines" then
		mod.flip_outlines()
	elseif id == "prev" then
		play.cycle_pov(-1)
	elseif id == "next" then
		play.cycle_pov(1)
	else
		return false
	end

	return true
end

function M.set_open(open)
	local st = M.state

	open = open and true or false

	if st.open == open then
		return false
	end

	st.open = open
	st.dragging = nil
	st.pressed = nil
	st.pressed_marker = nil
	st.hover_marker = nil
	st.seek_frac = nil
	st.hover_frac = nil
	st.repeat_at = nil
	st.alpha = 1
	st.last_click = st.t
	st.poll_wait = 0

	if open then
		M.pin_packages()
	end

	return true
end

function M.pin_packages()
	local packages = Managers.package

	if not packages then
		return false
	end

	local pins = mod:persistent_table("replays_menu_pins")

	for i = 1, #M.PACKAGES do
		local name = M.PACKAGES[i]

		if pins[name] == nil then
			pins[name] = packages:load(name, "Replays", nil)
		end
	end

	return true
end

function M.packages_ready()
	local packages = Managers.package

	if not packages then
		return false
	end

	for i = 1, #M.PACKAGES do
		if not packages:has_loaded(M.PACKAGES[i]) then
			return false
		end
	end

	return true
end

function M.refresh_icons(dt)
	local st = M.state

	st.icon_wait = st.icon_wait - (tonumber(dt) or 0)

	if st.icon_wait > 0 then
		return
	end

	st.icon_wait = M.ICON_CHECK_EVERY

	local ready = M.packages_ready()
	local UI = mod.rec.ui

	for kind = 1, #M.MARKER_ICONS do
		local icon = M.MARKER_ICONS[kind]

		st.icon_ok[kind] = ready and UI.picture_held(icon) and Application.can_get_resource("material", icon) == true
	end
end

function M.toggle()
	local play = M.play()

	if not play or play.state ~= "playing" then
		return false
	end

	local settings = mod.settings

	if settings and settings.playback_menu == false then
		return false
	end

	return M.set_open(not M.state.open)
end

function M.menu_key_bound()
	local keys = mod.get and mod:get("playback_menu_keybind")

	return type(keys) == "table" and keys[1] ~= nil
end

function M.close_with_notice()
	local was_open = M.state.open

	M.set_open(false)

	if was_open and not M.menu_key_bound() then
		mod:notify(mod:localize("menu_key_unbound"))
	end
end

function M.legacy_mode()
	local settings = mod.settings

	return not settings or settings.playback_menu ~= false
end

function M.tick(dt)
	local st = M.state
	local play = M.play()
	local playing = play ~= nil and play.state == "playing"

	st.t = st.t + (tonumber(dt) or 0)

	if playing and not st.was_playing then
		local settings = mod.settings

		st.marks = nil
		st.icon_wait = 0

		M.set_open(not settings or settings.playback_menu ~= false)
	elseif not playing and st.was_playing then
		M.set_open(false)
	end

	local legacy = M.legacy_mode()

	if playing then
		if not legacy and st.open then
			M.set_open(false)
		elseif legacy and not st.was_legacy and st.was_playing then
			M.set_open(true)
		end
	end

	st.was_legacy = legacy

	if not (st.open and playing) then
		M.pop_cursor()
	end

	st.was_playing = playing
end

function M.saved_position()
	local saved = mod.get and mod:get("playback_menu_position")

	if type(saved) == "table" and type(saved[1]) == "number" and type(saved[2]) == "number" then
		return saved[1], saved[2]
	end

	return nil, nil
end

function M.save_position(x, y)
	if mod.set then
		mod:set("playback_menu_position", { math.floor(x), math.floor(y) })
	end
end

function M.save_size()
	local st = M.state

	if mod.set and st.w and st.h then
		mod:set("playback_menu_size", { math.floor(st.w + 0.5), math.floor(st.h + 0.5) })
	end
end

function M.is_resize(id)
	return type(id) == "string" and string.sub(id, 1, 7) == "resize_"
end

function M.resize_to(id, cx, cy, screen_w, screen_h)
	local a = M.state.anchor
	local side = string.sub(id, 8)
	local base = M.layout()
	local dx, dy = cx - a[1], cy - a[2]
	local x, y, w, h = a[3], a[4], a[5], a[6]

	if string.find(side, "e", 1, true) then
		w = math.min(a[5] + dx, screen_w - a[3])
	elseif string.find(side, "w", 1, true) then
		w = math.min(a[5] - dx, a[3] + a[5])
	end

	if string.find(side, "s", 1, true) then
		h = math.min(a[6] + dy, screen_h - a[4])
	elseif string.find(side, "n", 1, true) then
		h = math.min(a[6] - dy, a[4] + a[6])
	end

	w, h = M.clamp_size(base, w, h, screen_w, screen_h)

	if string.find(side, "w", 1, true) then
		x = a[3] + a[5] - w
	end

	if string.find(side, "n", 1, true) then
		y = a[4] + a[6] - h
	end

	return x, y, w, h
end

function M.position(L, screen_w, screen_h)
	local st = M.state

	if not st.x then
		local x, y = M.saved_position()

		if not x then
			x, y = M.default_position(L, screen_w, screen_h)
		end

		st.x, st.y = x, y
	end

	st.x, st.y = M.clamp_position(L, st.x, st.y, screen_w, screen_h)

	return st.x, st.y
end

function M.handle_input(dt, cx, cy, pressed, held, released, screen_w, screen_h, right_pressed)
	local st = M.state

	M.size(screen_w, screen_h)

	local L = M.scaled_layout()
	local x, y = M.position(L, screen_w, screen_h)
	local g = M.geometry(L, x, y)
	local play = M.play()
	local duration = M.duration()
	local moved = false

	st.hover = cx and M.hit(g, cx, cy) or nil
	st.over_window = cx ~= nil and M.inside(g.window, cx, cy)
	st.hover_frac = nil
	st.hover_marker = nil

	if cx and st.hover == "progress_hit" and st.dragging ~= "seek" then
		st.hover_marker = M.marker_at(L, g, M.marks(), duration, cx, cy)
	end

	local over = st.hover_marker

	if right_pressed and over and over.kind == M.BOOKMARK_KIND then
		M.remove_bookmark(over.t)

		st.hover_marker = nil
		st.pressed_marker = nil
	end

	if cx and (st.hover == "progress_hit" or st.dragging == "seek") and not st.hover_marker then
		st.hover_frac = math.max(0, math.min(1, (cx - g.progress[1]) / g.progress[3]))
	end

	if pressed and cx then
		if st.over_window then
			st.last_click = st.t
		end

		local id = st.hover

		st.pressed = id
		st.pressed_marker = nil
		st.repeat_at = nil

		if id == "title" then
			st.dragging = "window"
			st.drag_dx = cx - x
			st.drag_dy = cy - y
		elseif M.is_resize(id) then
			local a = st.anchor

			st.dragging = id
			a[1], a[2], a[3], a[4], a[5], a[6] = cx, cy, x, y, L.width, M.height(L)
		elseif id == "speed_track" then
			st.dragging = "speed"
		elseif id == "progress_hit" and st.hover_marker then
			st.pressed = "marker"
			st.pressed_marker = st.hover_marker
		elseif id == "progress_hit" then
			st.dragging = "seek"
			st.seek_frac = st.hover_frac
		elseif id and M.REPEATING[id] then
			M.act(id)

			st.repeat_at = st.t + M.REPEAT_DELAY
		elseif not id and not st.over_window and play and play.view_style == "maya" then
			st.dragging = "orbit"
		end
	end

	if held and st.repeat_at and st.pressed and st.hover == st.pressed and st.t >= st.repeat_at then
		M.act(st.pressed)

		st.repeat_at = st.t + M.REPEAT_EVERY
		st.last_click = st.t
	end

	if st.dragging and cx then
		if st.dragging == "window" then
			st.x, st.y = M.clamp_position(L, cx - st.drag_dx, cy - st.drag_dy, screen_w, screen_h)
			moved = true
		elseif M.is_resize(st.dragging) then
			local nx, ny, nw, nh = M.resize_to(st.dragging, cx, cy, screen_w, screen_h)

			M.set_size(nw, nh)

			st.x, st.y = nx, ny
			moved = true
		elseif st.dragging == "speed" and play then
			local frac = (cx - g.speed_track[1]) / g.speed_track[3]
			local wanted = M.speed_from_frac(frac)

			if wanted ~= play.speed() then
				play.set_speed(wanted)
			end
		elseif st.dragging == "seek" then
			st.seek_frac = st.hover_frac
		end
	end

	if released or ((st.dragging or st.pressed) and not held and not pressed) then
		local dragging = st.dragging
		local pressed_id = st.pressed
		local pressed_marker = st.pressed_marker

		st.dragging = nil
		st.pressed = nil
		st.pressed_marker = nil
		st.repeat_at = nil

		if dragging == "window" then
			M.save_position(st.x, st.y)
		elseif M.is_resize(dragging) then
			M.save_size()
			M.save_position(st.x, st.y)
		elseif dragging == "seek" then
			local frac = st.seek_frac

			st.seek_frac = nil

			if frac and play then
				play.skip(frac * duration - M.current_time())
			end
		elseif pressed_id == "marker" then
			if pressed_marker and st.hover_marker == pressed_marker then
				st.acting_marker = pressed_marker

				M.act("marker")

				st.acting_marker = nil
			end
		elseif pressed_id and M.BUTTONS[pressed_id] and st.hover == pressed_id then
			M.act(pressed_id)
		end
	end

	if moved then
		L = M.scaled_layout()
		st.x, st.y = M.clamp_position(L, st.x, st.y, screen_w, screen_h)
		g = M.geometry(L, st.x, st.y)
	end

	local want = 1

	if not st.over_window and not st.dragging and st.t - st.last_click >= L.idle_delay then
		want = L.idle_alpha
	end

	local step = L.fade_speed * (tonumber(dt) or 0)

	if st.alpha < want then
		st.alpha = math.min(want, st.alpha + step)
	else
		st.alpha = math.max(want, st.alpha - step)
	end

	return g, L
end

function M.button_color(L, id)
	local st = M.state
	local c = L.colors

	if st.pressed == id and st.hover == id then
		return c.button_pressed
	elseif st.hover == id then
		return id == "close" and c.close_hover or c.button_hover
	end

	return c.button
end

function M.bookmark_label(now)
	local MK = M.markers()
	local list = M.bookmark_list()

	if not MK or #list == 0 then
		return mod:localize("bookmark_keybind")
	end

	local offset = M.offset()
	local index = MK.bookmark_index(list, now + offset)

	if index == 0 then
		return string.format("%s - / %d", mod:localize("bookmark_keybind"), #list)
	end

	return string.format("%s %d / %d   %s", mod:localize("bookmark_keybind"), index, #list, M.format_time(math.max(0, list[index] - offset)))
end

function M.on_bookmark(now)
	local MK = M.markers()

	return MK ~= nil and MK.bookmark_at(M.bookmark_list(), now + M.offset()) ~= nil
end

function M.estimate_width(text, size)
	return #text * size * 0.52
end

function M.draw_model(L, g, measure)
	local play = M.play()
	local st = M.state
	local MK = M.markers()
	local items = {}
	local c = L.colors

	measure = measure or M.estimate_width

	local function rect(r, color, layer)
		items[#items + 1] = { "rect", r[1], r[2], r[3], r[4], color, layer or 0 }
	end

	local function text(r, s, color, size, layer, font)
		items[#items + 1] = { "text", r[1], r[2], r[3], r[4], color, layer or 2, s, size or L.font_size, font }
	end

	local function icon(x, y, w, h, color, layer, material)
		items[#items + 1] = { "icon", x, y, w, h, color, layer, material }
	end

	local function button(id, label, lit, base)
		local r = g[id]
		local bb = L.button_border
		local color = M.button_color(L, id)

		base = base or 2

		if lit and st.hover ~= id then
			color = c.button_active
		end

		rect(r, lit and c.accent or c.button_border, base)
		rect({ r[1] + bb, r[2] + bb, r[3] - bb * 2, r[4] - bb * 2 }, color, base + 1)

		if label then
			text(r, label, c.button_text, L.font_size, base + 2)
		end
	end

	local win = g.window
	local b = L.border

	rect({ win[1] - b, win[2] - b, win[3] + b * 2, win[4] + b * 2 }, c.border, 0)
	rect(win, c.background, 1)
	rect(g.title, c.title_bar, 2)
	rect(g.accent, c.accent, 3)
	text({ g.title[1] + L.padding, g.title[2], g.title[3] - L.padding * 2 - L.close_size, g.title[4] }, L.title_text, c.title_text, L.title_font_size, 3, M.TITLE_FONT)
	button("close", "x", false, 4)

	local grip = g.resize
	local dot = grip[3] / 5

	for i = 0, 2 do
		for j = 0, i do
			rect({ grip[1] + grip[3] - dot * (1.5 + j * 1.5), grip[2] + grip[4] - dot * (1.5 + (i - j) * 1.5), dot, dot }, M.is_resize(st.hover) and c.accent or c.grip, 3)
		end
	end

	local duration = M.duration()
	local now = st.seek_frac and st.seek_frac * duration or M.current_time()

	text(g.time_text, mod:localize("menu_time", M.format_time(now), M.format_time(duration)), c.text, L.font_size, 3)

	local speed = play and play.speed() or 1

	button("speed_minus", "<")
	button("speed_plus", ">")

	local track = g.speed_track
	local ty = track[2] + (track[4] - L.speed_track_height) / 2

	rect({ track[1], ty, track[3], L.speed_track_height }, c.track, 2)

	local hx = track[1] + M.frac_from_speed(speed) * (track[3] - L.speed_handle_width)

	rect({ hx, track[2] + track[4] * 0.1, L.speed_handle_width, track[4] * 0.8 }, st.dragging == "speed" and c.button_pressed or c.handle, 3)
	text(g.speed_label, M.format_speed(speed), c.text, L.font_size, 3)

	local p = g.progress
	local frac = duration > 0 and math.max(0, math.min(1, M.current_time() / duration)) or 0
	local marks = M.marks()
	local bar = mod.rec.bar
	local chapters = duration > 0 and bar and bar.chapters(marks, duration) or nil

	if chapters then
		local played = M.current_time()

		for i = 1, #chapters do
			local chapter = chapters[i]
			local x0 = p[1] + chapter[1] / duration * p[3]
			local x1 = p[1] + chapter[2] / duration * p[3]
			local w = math.max(1, x1 - x0 - (i < #chapters and L.progress_gap or 0))
			local part = math.max(0, math.min(1, (played - chapter[1]) / math.max(0.001, chapter[2] - chapter[1])))

			rect({ x0, p[2], w, p[4] }, c.progress_empty, 2)

			if part > 0 then
				rect({ x0, p[2], w * part, p[4] }, c.progress_fill, 3)
			end
		end
	else
		rect(p, c.progress_empty, 2)
	end

	local hovered = st.hover_marker
	local size = L.marker_size
	local row = g.marker_row
	local tick = L.marker_tick_width

	if duration > 0 then
		for i = 1, #marks do
			local marker = marks[i]

			if marker.t <= duration then
				local mx = p[1] + marker.t / duration * p[3]
				local color = M.marker_color(L, marker)
				local on_top = marker == hovered
				local layer = on_top and 6 or 4
				local shown_size = on_top and size * M.MARKER_HOVER_GROW or size

				rect({ mx - tick / 2, p[2] - L.marker_gap, tick, p[4] + L.marker_gap }, color, layer)

				if st.icon_ok[marker.kind] then
					local drawn = shown_size * (M.MARKER_ICON_SCALE[marker.kind] or 1)
					local icon_layer = on_top and 7 or M.MARKER_BEHIND[marker.kind] and 4 or 5

					icon(mx - drawn / 2, row[2] + size - shown_size / 2 - drawn / 2, drawn, drawn, color, icon_layer, M.MARKER_ICONS[marker.kind])
				else
					rect({ mx - size / 6, row[2] + size / 3, size / 3, size / 3 }, color, layer + 1)
				end
			end
		end
	end

	rect({ p[1] + frac * p[3] - L.playhead_width / 2, p[2] - L.marker_gap / 2, L.playhead_width, p[4] + L.marker_gap }, c.playhead, 8)

	local tips, tip_at = M.tips, nil
	local tip_count, tip_width = 0, L.tooltip_width

	if hovered and duration > 0 and MK then
		local reach = size / 2 / p[3] * duration

		tip_at = hovered.t / duration

		for i = 1, #marks do
			local marker = marks[i]

			if tip_count < M.TIP_ROWS and marker.t <= duration and math.abs(marker.t - hovered.t) <= reach then
				local plain, tagged = M.marker_text(L, marker)
				local stamp = "   " .. M.format_time(marker.t)

				tip_count = tip_count + 1
				tips[tip_count] = tagged .. stamp
				tip_width = math.max(tip_width, measure(plain .. stamp, L.font_size) + L.tooltip_padding * 2)
			end
		end
	elseif (st.seek_frac or st.hover_frac) and duration > 0 then
		tip_at = st.seek_frac or st.hover_frac
		tip_count = 1
		tips[1] = M.format_time(tip_at * duration)
		tip_width = math.max(tip_width, measure(tips[1], L.font_size) + L.tooltip_padding * 2)
	end

	if tip_count > 0 then
		local tw = tip_width
		local th = L.tooltip_height * tip_count
		local tx = p[1] + tip_at * p[3] - tw / 2
		local tr = { math.max(win[1], math.min(tx, win[1] + win[3] - tw)), row[2] - th - L.marker_gap, tw, th }
		local bb = L.button_border

		rect({ tr[1] - bb, tr[2] - bb, tr[3] + bb * 2, tr[4] + bb * 2 }, c.tooltip_border, 9)
		rect(tr, c.tooltip_background, 10)

		for i = 1, tip_count do
			text({ tr[1], tr[2] + (i - 1) * L.tooltip_height, tw, L.tooltip_height }, tips[i], c.tooltip_text, L.font_size, 11)
		end
	end

	button("back60", "<<")
	button("back10", "<")
	button("pause", play and play.paused and M.TEXT.resume or M.TEXT.pause)
	button("fwd10", ">")
	button("fwd60", ">>")

	local list = M.bookmark_list()
	local on_bookmark = M.on_bookmark(M.current_time())

	button("bm_prev", "<")
	button("bm_next", ">")
	rect(g.bm_label, c.track, 2)
	text(g.bm_label, M.bookmark_label(M.current_time()), #list > 0 and c.text or c.button_border, L.font_size, 3)
	button("bm_toggle", nil, on_bookmark)

	local bt = g.bm_toggle
	local bs = math.min(bt[3], bt[4]) * 0.62
	local bookmark_kind = MK and MK.KIND.BOOKMARK or 6

	if st.icon_ok[bookmark_kind] then
		icon(bt[1] + (bt[3] - bs) / 2, bt[2] + (bt[4] - bs) / 2, bs, bs, on_bookmark and c.accent or c.button_text, 4, M.MARKER_ICONS[bookmark_kind])
	else
		text(bt, on_bookmark and "-" or "+", c.button_text, L.font_size, 4)
	end

	button("prev", "<")
	button("next", ">")
	rect(g.name, c.track, 2)
	text(g.name, M.view_name(), c.text, L.font_size, 3)

	button("freecam", M.TEXT.freecam, M.button_lit(play, "freecam"))
	button("thirdperson", M.third_person_label(play), M.button_lit(play, "thirdperson"))
	button("hud", M.TEXT.hud, M.button_lit(play, "hud"))
	button("outlines", M.TEXT.outlines, M.button_lit(play, "outlines"))

	return items
end

M.TEXT = {
	resume = mod:localize("menu_resume"),
	pause = mod:localize("pause_keybind"),
	freecam = mod:localize("free_cam_keybind"),
	hud = mod:localize("bar_hud"),
	outlines = mod:localize("menu_outlines"),
}

M.THIRD_PERSON_LABELS = {
	third = mod:localize("menu_thirdperson"),
	maya = mod:localize("menu_mayamode"),
}

function M.third_person_label(play)
	return play and M.THIRD_PERSON_LABELS[play.view_style] or M.THIRD_PERSON_LABELS.third
end

function M.in_free_cam(play)
	return play.pov_mode == "free" and play.dog_eid == nil
end

function M.button_lit(play, id)
	if not play then
		return false
	end

	if id == "freecam" then
		return M.in_free_cam(play)
	elseif id == "thirdperson" then
		return play.view_style ~= nil and not M.in_free_cam(play)
	elseif id == "hud" then
		local ui = mod.rec.ui

		return ui ~= nil and ui.hud_hidden ~= true
	elseif id == "outlines" then
		local settings = mod.settings

		return settings ~= nil and settings.player_outlines == true
	end

	return false
end

function M.render(ui_renderer, render_settings, items, layer)
	local Vector3, Vector2 = Vector3, Vector2
	local UIRenderer = require("scripts/managers/ui/ui_renderer")
	local UIFonts = require("scripts/managers/ui/ui_fonts")
	local UI = mod.rec.ui
	local L = M.scaled_layout()
	local style = {
		text_horizontal_alignment = "center",
		text_vertical_alignment = "center",
	}
	local options = UIFonts.get_font_options_by_style(style)
	local previous_alpha = render_settings.alpha_multiplier
	local previous_flags = render_settings.material_flags
	local font_scale = ui_renderer.scale or 1

	render_settings.alpha_multiplier = (previous_alpha or 1) * M.state.alpha
	render_settings.material_flags = previous_flags or 0

	for i = 1, #items do
		local it = items[i]
		local z = layer + it[7]

		if it[1] == "rect" then
			UIRenderer.draw_rect(ui_renderer, Vector3(it[2], it[3], z), Vector2(it[4], it[5]), it[6])
		elseif it[1] == "icon" then
			UIRenderer.draw_texture(ui_renderer, it[8], Vector3(it[2], it[3], z), Vector2(it[4], it[5]), it[6])
		else
			local font = it[10] or L.font_type
			local size = UI.fitted_size(ui_renderer, it[8], font, it[9], it[4])

			UIRenderer.draw_text(ui_renderer, it[8], math.max(1, size * font_scale), font, Vector3(it[2], it[3], z), Vector2(it[4], it[5]), it[6], options)
		end
	end

	render_settings.alpha_multiplier = previous_alpha
	render_settings.material_flags = previous_flags
end

function M.cursor_ui(input_service, inverse_scale)
	local cursor = input_service:get("cursor")

	if not cursor then
		return nil, nil
	end

	return cursor.x * inverse_scale, cursor.y * inverse_scale
end

function M.push_cursor()
	local st = M.state

	if st.cursor_pushed then
		return
	end

	local input = Managers.input

	if input then
		input:push_cursor(M.CLASS_NAME)

		st.cursor_pushed = true
	end
end

function M.pop_cursor()
	local st = M.state

	if not st.cursor_pushed then
		return
	end

	st.cursor_pushed = false

	local input = Managers.input

	if input then
		input:pop_cursor(M.CLASS_NAME)
	end
end

function M.element_frame(element, dt, ui_renderer, render_settings, input_service)
	local bar = mod.rec.bar

	if bar and bar.active() then
		M.pop_cursor()

		return bar.element_frame(element, dt, ui_renderer, render_settings, input_service)
	end

	local st = M.state
	local play = M.play()
	local active = st.open and play ~= nil and play.state == "playing"

	if not active then
		M.pop_cursor()

		return false
	end

	M.push_cursor()
	M.refresh_icons(dt)

	if not st.dragging then
		M.poll_layout(dt)
	end

	local UIRenderer = require("scripts/managers/ui/ui_renderer")
	local inverse_scale = render_settings.inverse_scale or 1
	local screen_w = RESOLUTION_LOOKUP.width * inverse_scale
	local screen_h = RESOLUTION_LOOKUP.height * inverse_scale
	local cx, cy = M.cursor_ui(input_service, inverse_scale)
	local pressed = input_service:get("left_pressed")
	local held = input_service:get("left_hold")
	local released = input_service:get("left_released")
	local right_pressed = input_service:get("right_pressed")
	local g, L = M.handle_input(dt, cx, cy, pressed, held, released, screen_w, screen_h, right_pressed)
	local font_scale = ui_renderer.scale or 1

	local function measure(text, size)
		return UIRenderer.text_size(ui_renderer, text, L.font_type, math.max(1, size * font_scale)) * inverse_scale
	end

	M.render(ui_renderer, render_settings, M.draw_model(L, g, measure), L.layer)

	return true
end

function M.element_definition(visibility_groups)
	local names = {}

	for i = 1, #visibility_groups do
		local name = visibility_groups[i].name

		if name and not M.HIDDEN_IN_GROUPS[name] then
			names[#names + 1] = name
		end
	end

	return {
		class_name = M.CLASS_NAME,
		filename = M.FILENAME,
		use_hud_scale = false,
		visibility_groups = names,
	}
end

function M.add_element(elements, visibility_groups)
	for i = 1, #elements do
		if elements[i].class_name == M.CLASS_NAME then
			return false
		end
	end

	elements[#elements + 1] = M.element_definition(visibility_groups)

	return true
end

return M

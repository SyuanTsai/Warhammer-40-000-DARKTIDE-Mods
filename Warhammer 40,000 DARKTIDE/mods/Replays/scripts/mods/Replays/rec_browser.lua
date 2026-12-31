local mod = get_mod("Replays")
local C = mod.rec.const
local FS = mod.rec.fs
local S = mod.rec.serialize

local BR = {}

BR.CACHE_FILE = "browser_cache.lua"
BR.LAYOUT_FILE = "browser_layout.lua"
BR.CATALOG_FILE = "browser_catalog.lua"
BR.POLL_EVERY = 0.5

local HEADER = { 255, 216, 229, 207 }
local HEADER_SELECTED = { 255, 255, 242, 230 }
local BODY = { 255, 169, 191, 153 }

BR.LAYOUT_DEFAULTS = {
	backdrop = {
		x = 14,
		y = 58,
		w = 1304,
		h = 892,
		color = { 120, 0, 0, 0 },
	},
	title = {
		text = "REPLAYS",
		x = 80,
		y = 62,
		w = 1150,
		h = 60,
		font_size = 40,
		count_font_size = 18,
		color = HEADER,
		count_color = BODY,
	},
	list = {
		x = 80,
		y = 252,
		w = 1150,
		h = 688,
		spacing = 12,
	},
	tabs = {
		y = 64,
		h = 110,
		gap = 10,
		font_size = 28,
		art = "content/ui/materials/buttons/mb_play_button",
		art_lit = "content/ui/materials/buttons/mb_play_button_selected",
		art_w = 752,
		art_h = 216,
		art_cut = 120,
		text_color = { 255, 144, 238, 144 },
	},
	folder = {
		w = 130,
		h = 22,
		gap = 12,
		font_size = 14,
	},
	filters = {
		x = 80,
		y = 184,
		w = 140,
		h = 34,
		gap = 8,
		menu_w = 320,
		suggestions_w = 520,
		row_h = 30,
		rows = 14,
		world_layer = 150,
		font_size = 16,
		background = { 255, 0, 10, 3 },
		frame = { 255, 40, 165, 75 },
		frame_hover = { 255, 90, 255, 140 },
		glow = { 130, 60, 235, 110 },
		glow_hover = { 255, 60, 235, 110 },
		glow_size = 16,
		gradient_alpha = 70,
		gradient_hover_alpha = 170,
		row_hover = { 255, 45, 90, 55 },
		row_selected = { 255, 30, 60, 37 },
		text_color = BODY,
		text_hover = HEADER,
	},
	card = {
		height = 116,
		background = { 170, 0, 0, 0 },
		frame = { 255, 60, 78, 57 },
		frame_hover = { 255, 113, 126, 103 },
		frame_selected = { 150, 167, 129, 64 },
		corner = { 255, 121, 136, 109 },
		corner_hover = { 255, 169, 191, 153 },
		corner_selected = { 255, 250, 189, 73 },
		map_x = 10,
		map_w = 136,
		map_h = 96,
		modifier_icon_x = 112,
		modifier_icon_y = 70,
		modifier_icon_size = 42,
		modifier_icon_gradient = "content/ui/textures/mission_board/gradient_digital_circumnstance_default",
		havoc_icon = "content/ui/materials/hud/interactions/icons/havoc",
		havoc_icon_color = { 255, 230, 190, 70 },
		type_icon_x = 14,
		type_icon_y = 14,
		type_icon_size = 34,
		type_icon_color = HEADER,
		text_x = 162,
		text_w = 574,
		title_y = 12,
		title_size = 26,
		title_color = HEADER,
		title_hover = HEADER_SELECTED,
		subtitle_y = 46,
		subtitle_size = 18,
		info_y = 76,
		info_size = 18,
		text_color = BODY,
		text_hover = HEADER,
		players_x = 760,
		players_w = 200,
		players_size = 17,
		class_icon_right = 66,
		class_icon_size = 110,
		class_icon_color = { 255, 60, 78, 57 },
		class_icon_hover = { 255, 113, 126, 103 },
		play_right = 12,
		play_size = 46,
		play_background = { 220, 22, 44, 27 },
		play_hover = { 255, 45, 90, 55 },
		play_icon = "content/ui/materials/buttons/triangle",
		play_icon_size = 22,
		play_icon_angle = 0,
		play_icon_color = HEADER,
	},
	sidebar = {
		right = 15,
		y = 60,
		w = 560,
		h = 820,
		background = { 200, 0, 0, 0 },
		map_h = 250,
		title_y = 272,
		title_size = 28,
		zone_y = 308,
		zone_size = 16,
		details_y = 356,
		details_size = 18,
		stats_y = 462,
		stats_size = 18,
		stat_h = 50,
		stat_gap = 4,
		stat_label_size = 15,
		stat_value_size = 22,
		squad_y = 606,
		squad_size = 20,
		squad_row_h = 42,
		squad_gap = 4,
		squad_button_w = 124,
		squad_button_h = 30,
		squad_button_size = 16,
		tile_color = { 90, 30, 40, 30 },
		header_color = HEADER,
		text_color = BODY,
		play_w = 375,
		play_h = 110,
		play_y = 140,
	},
	modifiers = {
		separator = "  ·  ",
		havoc_full = mod:localize("browser_havoc_rank"),
		havoc_short = mod:localize("browser_havoc_short"),
		havoc_color = { 255, 230, 110, 90 },
		abbreviation_color = BODY,
	},
	results = {
		won = { 255, 120, 220, 120 },
		lost = { 255, 230, 90, 80 },
		unfinished = { 255, 180, 180, 180 },
	},
	abbreviations = {
		bolstering_minions_01 = {
			text = "Rampaging",
			color = { 255, 248, 199, 97 },
		},
		darkness_01 = {
			text = "PSI",
			color = { 255, 117, 117, 117 },
		},
		darkness_expedition_lightning_storm_01 = {
			text = "PSI",
			color = { 255, 117, 117, 117 },
		},
		dummy_more_resistance_01 = {
			text = "HEG",
			color = { 255, 255, 130, 47 },
		},
		ember_01 = {
			text = "Inferno",
			color = { 255, 238, 116, 34 },
		},
		ember_01_havoc = {
			text = "Inferno",
			color = { 255, 238, 116, 34 },
		},
		exp_hunting_grounds = {
			text = "Rot Armor",
			color = { 255, 117, 174, 40 },
		},
		exp_rotten_armor = {
			text = "Rot Armor",
			color = { 255, 117, 174, 40 },
		},
		lightning_storm = {
			text = "PSI",
			color = { 255, 117, 117, 117 },
		},
		min_challenge_max_resistance_01 = {
			text = "HEG",
			color = { 255, 255, 130, 47 },
		},
		min_resistance_max_challenge_01 = {
			text = "HEG",
			color = { 255, 255, 130, 47 },
		},
		monster_specials_01 = {
			text = "HSTG",
			color = { 255, 234, 6, 0 },
		},
		monster_specials_more_specials_more_resistance_01 = {
			text = "HSTG",
			color = { 255, 234, 6, 0 },
		},
		more_resistance_01 = {
			text = "HEG",
			color = { 255, 255, 130, 47 },
		},
		mutator_encroaching_garden = {
			text = "Encroaching Garden",
		},
		mutator_havoc_chaos_rituals = {
			text = "Rituals",
			color = { 255, 128, 255, 0 },
		},
		mutator_havoc_enemies_corrupted = {
			text = "Blight",
			color = { 255, 154, 198, 147 },
		},
		mutator_havoc_enemies_parasite_headshot = {
			text = "Cranial",
		},
		mutator_havoc_enraged = {
			text = "Final Toll",
			color = { 255, 183, 0, 0 },
		},
		mutator_havoc_rotten_armor = {
			text = "Rot Armor",
			color = { 255, 117, 174, 40 },
		},
		mutator_havoc_thorny_armor = {
			text = "Encroaching Garden",
		},
		mutator_havoc_tougher_skin = {
			text = "Pus",
			color = { 255, 241, 251, 68 },
		},
		mutator_stimmed_minions = {
			text = "Stimms",
			color = { 255, 89, 94, 255 },
		},
		rotten_armor = {
			text = "Rot Armor",
			color = { 255, 117, 174, 40 },
		},
		solo_mode_01 = {
			text = "HEG",
			color = { 255, 255, 130, 47 },
		},
		speedrun_challenge_01 = {
			text = "HEG",
			color = { 255, 255, 130, 47 },
		},
		toxic_gas_01 = {
			text = "Poxgas",
			color = { 255, 61, 239, 1 },
		},
		toxic_gas_cultist_grenadier = {
			text = "Poxgas",
			color = { 255, 134, 237, 41 },
		},
		ventilation_purge_01 = {
			text = "Vent Purge",
			color = { 255, 197, 197, 197 },
		},
		ventilation_purge_with_snipers_01 = {
			text = "Vent Purge",
			color = { 255, 172, 172, 172 },
		},
		waves_of_specials_01 = {
			text = "STG",
			color = { 255, 244, 89, 89 },
		},
		waves_of_specials_more_resistance_01 = {
			text = "HSTG",
			color = { 255, 234, 6, 0 },
		},
	},
}

BR.HIDDEN_MODIFIERS = {
	mutator_increased_difficulty = true,
	mutator_highest_difficulty = true,
}

BR.layout_state = {
	text = nil,
	layout = nil,
	wait = 0,
	version = 0,
}

function BR.is_color(v)
	return type(v) == "table" and #v == 4 and type(v[1]) == "number" and type(v[2]) == "number" and type(v[3]) == "number" and type(v[4]) == "number"
end

function BR.merge_layout(base, over)
	local out = {}

	for k, v in pairs(base) do
		local o = type(over) == "table" and over[k] or nil

		if BR.is_color(v) then
			local c = BR.is_color(o) and o or v

			out[k] = { c[1], c[2], c[3], c[4] }
		elseif k == "abbreviations" then
			local map = {}

			local source = type(o) == "table" and o or v

			if type(source) == "table" then
				for name, entry in pairs(source) do
					if type(name) == "string" and type(entry) == "table" then
						map[name] = {
							text = type(entry.text) == "string" and entry.text or nil,
							color = BR.is_color(entry.color) and { entry.color[1], entry.color[2], entry.color[3], entry.color[4] } or nil,
						}
					end
				end
			end

			out[k] = map
		elseif type(v) == "table" then
			out[k] = BR.merge_layout(v, o)
		elseif o ~= nil and type(o) == type(v) then
			out[k] = o
		else
			out[k] = v
		end
	end

	return out
end

function BR.layout()
	local st = BR.layout_state

	if not st.layout then
		st.layout = BR.merge_layout(BR.LAYOUT_DEFAULTS, nil)
	end

	return st.layout
end

function BR.appdata_file(name)
	local base = FS.appdata_dir and FS.appdata_dir()

	return base and (base .. "/replays/" .. name) or nil
end

function BR.read_layout_text(text)
	local st = BR.layout_state

	if text == st.text and st.layout then
		return false
	end

	st.text = text

	local over = text and S.decode(text) or nil

	st.layout = BR.merge_layout(BR.LAYOUT_DEFAULTS, type(over) == "table" and over or nil)
	st.version = st.version + 1

	return true
end

function BR.poll_layout(dt)
	local st = BR.layout_state

	st.wait = st.wait - (tonumber(dt) or 0)

	if st.wait > 0 and st.layout then
		return false
	end

	st.wait = BR.POLL_EVERY

	local path = BR.appdata_file(BR.LAYOUT_FILE)

	return BR.read_layout_text(path and FS.read_all(path) or nil)
end

function BR.name_color(name)
	local r, g, b = string.match(tostring(name or ""), "^{#color%((%d+),%s*(%d+),%s*(%d+)")

	if not r then
		return nil
	end

	return { 255, math.min(255, tonumber(r)), math.min(255, tonumber(g)), math.min(255, tonumber(b)) }
end

function BR.colored(text, color)
	if not BR.is_color(color) then
		return text
	end

	return string.format("{#color(%d,%d,%d)}", color[2], color[3], color[4]) .. text .. "{#reset()}"
end

BR.CATALOG_VERSION = 2

function BR.catalog_entries(templates, localize, seen)
	local by_display = {}
	local list = {}

	for name, template in pairs(templates) do
		local ui = type(template) == "table" and rawget(template, "ui")
		local key = type(ui) == "table" and rawget(ui, "display_name")
		local icon = type(ui) == "table" and rawget(ui, "icon")
		local placeholder = type(icon) == "string" and string.find(icon, "/placeholder$") ~= nil
		local shown = type(key) == "string" and not placeholder and not BR.HIDDEN_MODIFIERS[name] and localize(key) or nil

		if shown then
			local entry = by_display[shown]

			if not entry then
				entry = { display = shown, names = {}, seen = false }
				by_display[shown] = entry
				list[#list + 1] = entry
			end

			entry.names[#entry.names + 1] = name
			entry.seen = entry.seen or (seen and seen[name]) == true
		end
	end

	for i = 1, #list do
		table.sort(list[i].names)
	end

	table.sort(list, function(a, b)
		return a.display < b.display
	end)

	return list
end

function BR.seen_modifiers()
	local seen = {}
	local st = BR.state
	local cache = st.cache or (st.dir and BR.load_cache(st.dir))

	for _, row in pairs(cache and cache.files or {}) do
		local info = type(row) == "table" and row.info

		if type(info) == "table" then
			if type(info.circumstance_name) == "string" then
				seen[info.circumstance_name] = true
			end

			for _, name in ipairs(type(info.havoc_circumstances) == "table" and info.havoc_circumstances or {}) do
				seen[name] = true
			end
		end
	end

	return seen
end

function BR.write_catalog()
	local path = BR.appdata_file(BR.CATALOG_FILE)

	if not path or BR.tab ~= "replays" then
		return false
	end

	local templates = require("scripts/settings/circumstance/circumstance_templates")
	local list = BR.catalog_entries(templates, BR.default_lookups().localize, BR.seen_modifiers())
	local f = FS.open_write(path)

	if not f then
		return false
	end

	f:write(S.encode({ version = BR.CATALOG_VERSION, modifiers = list }))
	f:close()

	return true
end
BR.CACHE_VERSION = 16
BR.COUNTED_VERSION = 2
BR.STEP_BUDGET = 0.004

BR.state = {
	dir = nil,
	items = {},
	queue = {},
	cache = nil,
	cache_dirty = false,
	scanning = false,
	generation = 0,
}

local lua_os = Mods and Mods.lua and Mods.lua.os
local clock = lua_os and lua_os.clock or function() return 0 end

function BR.reader()
	return mod.rec.reader
end

function BR.cache_path(dir)
	return FS.join(dir, BR.CACHE_FILE)
end

function BR.load_cache(dir)
	local blob = FS.read_all(BR.cache_path(dir))
	local data = blob and S.decode(blob) or nil

	if type(data) ~= "table" or data.version ~= BR.CACHE_VERSION or type(data.files) ~= "table" then
		return { version = BR.CACHE_VERSION, files = {} }
	end

	return data
end

function BR.save_cache(dir, cache)
	local f = FS.open_write(BR.cache_path(dir))

	if not f then
		return false
	end

	f:write(S.encode(cache))
	f:close()

	return true
end

function BR.result_of(closing)
	local result = closing.mission_result

	if result == "won" or result == "lost" then
		return result
	end

	local stop = type(closing.stop_reason) == "string" and closing.stop_reason or ""

	if stop:find("won", 1, true) then
		return "won"
	elseif stop:find("lost", 1, true) or stop:find("fail", 1, true) then
		return "lost"
	end

	return nil
end

function BR.squad_from_roster(roster)
	local by_slot = {}
	local own = nil

	for i = 1, #roster do
		local entry = roster[i]

		if type(entry) == "table" then
			if entry.is_local then
				own = entry
			end

			if entry.slot then
				by_slot[entry.slot] = entry
			end
		end
	end

	if own and own.slot then
		by_slot[own.slot] = own
	end

	local out = {}
	local has_own = false

	for _, entry in pairs(by_slot) do
		out[#out + 1] = entry
		has_own = has_own or entry == own
	end

	if own and not has_own then
		out[#out + 1] = own
	end

	return out
end

function BR.squad_source(meta, closing)
	local function list(t)
		return type(t) == "table" and #t > 0 and t or nil
	end

	local squad = list(closing.squad)

	if squad then
		return squad
	end

	local players = list(closing.players)
	local ended = BR.result_of(closing) ~= nil

	if players and (ended or #players > 1) then
		return players
	end

	local roster = list(closing.roster)

	if roster then
		return BR.squad_from_roster(roster)
	end

	return players or list(meta.players) or {}
end

BR.WEAPON_KINDS = { melee = true, ranged = true }

function BR.plain(text)
	return (string.gsub(tostring(text or ""), "{#[^}]*}", ""))
end

function BR.weapons_of(profile_json, out, seen)
	if type(profile_json) ~= "string" then
		return out
	end

	for kind, name in string.gmatch(profile_json, 'weapons\\?/player\\?/(%a+)\\?/([%w_]+)"') do
		local id = "content/items/weapons/player/" .. kind .. "/" .. name

		if BR.WEAPON_KINDS[kind] and not seen[id] then
			seen[id] = true
			out[#out + 1] = id
		end
	end

	return out
end

BR.kinds = {}

function BR.talent_kinds(archetype)
	local kinds = BR.kinds[archetype]

	if not kinds then
		kinds = {}

		local a = rawget(require("scripts/settings/archetype/archetypes"), archetype)
		local path = a and rawget(a, "talent_layout_file_path")
		local nodes = path and require(path).nodes or {}
		local node_kinds = mod.rec.search.NODE_KINDS

		for i = 1, #nodes do
			local node = nodes[i]

			if node.talent and node_kinds[node.type] then
				kinds[node.talent] = node_kinds[node.type]
			end
		end

		BR.kinds[archetype] = kinds
	end

	return kinds
end

function BR.talents_of(profile_json, out, seen)
	if type(profile_json) ~= "string" then
		return out
	end

	local archetype = string.match(profile_json, '"archetype"%s*:%s*"(%a+)"')
	local _, open = string.find(profile_json, '"talents"%s*:%s*{')

	if not archetype or not open then
		return out
	end

	local kinds = BR.talent_kinds(archetype)
	local slot_kinds = mod.rec.search.SLOT_KINDS
	local at = open + 1

	while true do
		local id, body, after = string.match(profile_json, '^%s*,?%s*"([%w_]+)"%s*:%s*(%b{})()', at)

		if not id then
			return out
		end

		local kind = kinds[id] or slot_kinds[string.match(body, '"target_slot"%s*:%s*"([%w_]+)"')]

		if kind and not seen[id] then
			seen[id] = true
			out[#out + 1] = kind .. "|" .. archetype .. "|" .. id
		end

		at = after
	end
end

BR.EXTRA_COLORS = {
	{ 255, 110, 200, 95 },
	{ 255, 60, 200, 185 },
	{ 255, 255, 80, 80 },
	{ 255, 240, 150, 200 },
	{ 255, 150, 215, 250 },
	{ 255, 210, 210, 210 },
}

function BR.extra_color(index)
	local colors = BR.EXTRA_COLORS

	return colors[(index - 1) % #colors + 1]
end

function BR.everyone(meta, closing, players)
	local known = {}
	local others = {}

	for i = 1, #players do
		known[BR.plain(players[i].name)] = true
	end

	local function add(list)
		for i = 1, #(type(list) == "table" and list or {}) do
			local p = list[i]
			local name = type(p) == "table" and p.is_human ~= false and BR.plain(p.name) or ""

			if name ~= "" and not known[name] then
				known[name] = true
				others[#others + 1] = { name = name, archetype = p.archetype }
			end
		end
	end

	add(closing.roster)
	add(closing.players)
	add(meta.players)

	return others
end

function BR.compact(summary, file, size)
	local meta = type(summary.meta) == "table" and summary.meta or {}
	local closing = type(summary.closing) == "table" and summary.closing or {}
	local counted = type(summary.counted) == "table" and summary.counted.version == BR.COUNTED_VERSION and summary.counted or nil
	local closing_counts = (tonumber(meta.capture_version) or 0) >= BR.KILL_TALLY_CAPTURE and closing.player_stats or nil
	local mission = type(meta.mission) == "table" and meta.mission or {}
	local source = BR.squad_source(meta, closing)
	local players = {}

	for i = 1, #source do
		local p = source[i]

		if type(p) == "table" then
			players[#players + 1] = {
				name = p.name,
				slot = p.slot,
				archetype = p.archetype,
				is_local = p.is_local == true,
				is_human = p.is_human ~= false,
			}
		end
	end

	local weapons, seen_weapons = {}, {}
	local talents, seen_talents = {}, {}

	for i = 1, #(type(meta.players) == "table" and meta.players or {}) do
		local p = meta.players[i]
		local json = type(p) == "table" and p.profile_json or nil

		BR.weapons_of(json, weapons, seen_weapons)
		BR.talents_of(json, talents, seen_talents)
	end

	local others = BR.everyone(meta, closing, players)

	table.sort(players, function(a, b)
		return (a.slot or 99) < (b.slot or 99)
	end)

	local rate = tonumber(meta.sample_rate) or 30
	local duration = tonumber(closing.duration_s)
	local clip = type(closing.clip) == "table" and closing.clip or nil
	local saved_at = clip and tonumber(clip.saved_at)

	if clip and tonumber(clip.to) and tonumber(clip.from) then
		duration = math.max(0, tonumber(clip.to) - tonumber(clip.from))
	end

	if not duration and rate > 0 then
		duration = (tonumber(summary.tick_count) or 0) / rate
	end

	return {
		file = file,
		size = size,
		recorded_at = tonumber(meta.recorded_at),
		recorded_at_str = meta.recorded_at_str,
		saved_at_str = saved_at and FS.date("%Y-%m-%d %H:%M:%S", saved_at) or nil,
		mission_name = mission.mission_name,
		side_mission = mission.side_mission,
		circumstance_name = mission.circumstance_name,
		challenge = tonumber(mission.challenge),
		resistance = tonumber(mission.resistance),
		havoc_rank = tonumber(mission.havoc_rank),
		havoc_circumstances = type(mission.havoc_circumstances) == "table" and mission.havoc_circumstances or nil,
		duration_s = duration,
		result = BR.result_of(closing),
		finalized = summary.finalized == true,
		players = players,
		others = others,
		weapons = weapons,
		talents = talents,
		stats = BR.clean_stats(counted and counted.stats or closing.stats),
		extras = BR.clean_extras(counted and counted.extras or closing.extras),
		player_stats = BR.clean_player_stats(counted and counted.player_stats or closing_counts),
		saved = counted ~= nil or nil,
		clip = clip ~= nil or nil,
	}
end

BR.EXTRA_KEYS = { "account_name", "progression", "havoc", "character_id", "platform", "shown_name", "shown_name_color" }

function BR.with_closing_extras(extras, closing)
	local final = BR.clean_extras(closing)

	if not final then
		return extras
	end

	for name, values in pairs(final) do
		local mine = extras[name]

		if mine then
			for key, value in pairs(values) do
				mine[key] = value
			end
		else
			extras[name] = values
		end
	end

	return extras
end

function BR.clean_extras(extras)
	if type(extras) ~= "table" then
		return nil
	end

	local out = {}

	for name, values in pairs(extras) do
		if type(name) == "string" and name ~= "" and type(values) == "table" then
			local kept = {}

			for i = 1, #BR.EXTRA_KEYS do
				local key = BR.EXTRA_KEYS[i]

				if type(values[key]) == "string" and values[key] ~= "" then
					kept[key] = values[key]
				end
			end

			out[name] = kept
		end
	end

	return out
end

function BR.extras_by_name(roster, by_index)
	local out = {}

	for index, values in pairs(by_index) do
		local entry = type(roster) == "table" and roster[index]
		local name = type(entry) == "table" and type(entry.name) == "string" and (string.gsub(entry.name, "{#[^}]*}", "")) or ""

		if name ~= "" then
			out[name] = values
		end
	end

	return BR.clean_extras(out)
end

function BR.clean_player_stats(by_name)
	if type(by_name) ~= "table" then
		return nil
	end

	local out = {}

	for name, counts in pairs(by_name) do
		if type(name) == "string" and name ~= "" and type(counts) == "table" then
			local kept = {}

			for i = 1, #C.PLAYER_STATS do
				local key = C.PLAYER_STATS[i]
				local value = tonumber(counts[key])

				if not value then
					return nil
				end

				kept[key] = math.max(0, math.floor(value))
			end

			local companion = tonumber(counts.companion)

			if companion and companion > 0 then
				kept.companion = math.floor(companion)
			end

			out[name] = kept
		end
	end

	return out
end

local function roster_name(roster, index)
	local entry = type(roster) == "table" and roster[index]

	return type(entry) == "table" and type(entry.name) == "string" and (string.gsub(entry.name, "{#[^}]*}", "")) or ""
end

function BR.rejoined_names(roster)
	local seen, out = {}, {}

	if type(roster) ~= "table" then
		return out
	end

	for index in pairs(roster) do
		local name = roster_name(roster, index)

		if name ~= "" then
			out[name] = seen[name] or nil
			seen[name] = true
		end
	end

	return out
end

function BR.player_stats_by_name(roster, by_index, rate)
	local sums = {}

	for index, counts in pairs(by_index) do
		local name = roster_name(roster, index)

		if name ~= "" then
			local sum = sums[name]

			if not sum then
				sum = { damage = 0, standing = 0 }
				sums[name] = sum
			end

			for i = 1, #C.PLAYER_STATS do
				local key = C.PLAYER_STATS[i]

				sum[key] = (sum[key] or 0) + (tonumber(counts[key]) or 0)
			end

			sum.standing = sum.standing + (tonumber(counts.standing) or 0)
		end
	end

	local out = {}

	for name, sum in pairs(sums) do
		out[name] = {
			kills = sum.kills,
			elites = sum.elites,
			specials = sum.specials,
			damage = math.floor(sum.damage / 10),
			seconds = math.floor(sum.standing / rate),
			revives = sum.revives,
			rescues = sum.rescues,
			medicae = sum.medicae,
			ammo = sum.ammo,
			downs = sum.downs,
			deaths = sum.deaths,
		}
	end

	return BR.clean_player_stats(out)
end

function BR.keep_recorded_stats(counted, recorded, skip, recounted, adds)
	if type(counted) ~= "table" or type(recorded) ~= "table" then
		return counted
	end

	for name, mine in pairs(counted) do
		local live = not (recounted and recounted[name]) and recorded[name]
		local extra = adds and adds[name]

		if type(live) == "table" then
			for key in pairs(mine) do
				local value = not (skip and skip[key]) and tonumber(live[key])

				if value then
					mine[key] = math.max(0, math.floor(value)) + (extra and extra[key] or 0)
				end
			end

			local companion = tonumber(live.companion)

			if companion then
				mine.companion = companion > 0 and math.floor(companion) or nil
			end
		end
	end

	return counted
end

function BR.clean_stats(stats)
	if type(stats) ~= "table" then
		return nil
	end

	local out = {}

	for i = 1, #C.MATCH_STATS do
		local key = C.MATCH_STATS[i]
		local value = tonumber(stats[key])

		if not value then
			return nil
		end

		out[key] = math.max(0, math.floor(value))
	end

	return out
end

BR.COUNT_BUDGET = 0.01
BR.breed_kinds = {}
BR.GARDEN_EYES = "content/fx/particles/enemies/red_glowing_eyes"
BR.EYE_COLOR_VARIABLE = "trail_color"
BR.STIMM_HEALS = {
	["content/fx/particles/enemies/buff_stimmed_heal"] = true,
	["content/fx/particles/enemies/buff_stimmed_ogryn_heal"] = true,
}
BR.HEAL_REACH = 1.5
BR.EYES_PER_ENEMY = 2
BR.HEAL_BELOW = 1
BR.HEAL_ABOVE = 4
BR.COLOR_MATCH = 0.01
BR.HEALED_TALLY_CAPTURE = 56
BR.REJOIN_TALLY_CAPTURE = 55
BR.KILL_TALLY_CAPTURE = 57
BR.UNHEALED_TALLY = { damage = true }
BR.UNKILLED_TALLY = { kills = true, elites = true, specials = true }
BR.UNKILLED_UNHEALED_TALLY = { kills = true, elites = true, specials = true, damage = true }
BR.scripted_deaths = {}

function BR.scripted_death(name)
	if type(name) ~= "string" then
		return false
	end

	local known = BR.scripted_deaths[name]

	if known == nil then
		local breed = require("scripts/settings/breed/breeds")[name]

		known = type(breed) == "table" and breed.has_scripted_death_sequence == true
		BR.scripted_deaths[name] = known
	end

	return known
end

function BR.tally_skip(capture, unhealed)
	if capture < BR.KILL_TALLY_CAPTURE then
		return unhealed and BR.UNKILLED_UNHEALED_TALLY or BR.UNKILLED_TALLY
	end

	return unhealed and BR.UNHEALED_TALLY or nil
end

function BR.unreported_by_name(roster, by_index)
	local out = {}

	for index, counts in pairs(by_index) do
		local name = roster_name(roster, index)
		local tenths = tonumber(counts.unreported)

		if name ~= "" and tenths and tenths > 0 then
			out[name] = (out[name] or 0) + tenths
		end
	end

	for name, tenths in pairs(out) do
		out[name] = { damage = math.floor(tenths / 10) }
	end

	return out
end

function BR.enemies_heal(meta)
	local mission = type(meta) == "table" and meta.mission
	local list = type(mission) == "table" and mission.havoc_circumstances

	if type(list) ~= "table" then
		return false
	end

	for i = 1, #list do
		if C.HEALING_MUTATORS[list[i]] then
			return true
		end
	end

	return false
end

local function dig(t, ...)
	for i = 1, select("#", ...) do
		if type(t) ~= "table" then
			return nil
		end

		t = rawget(t, (select(i, ...)))
	end

	return t
end

function BR.hit_takes_health(detail)
	if type(detail) ~= "number" or detail < C.HIT_DETAIL_PRESENT then
		return true
	end

	local result = C.ATTACK_RESULTS[detail % 16]

	return not result or C.HEALTH_RESULTS[result] == true
end

function BR.heal_rules(meta)
	local mission = type(meta) == "table" and meta.mission
	local list = type(mission) == "table" and mission.havoc_circumstances
	local challenge = type(mission) == "table" and tonumber(mission.challenge)

	if type(list) ~= "table" or not challenge then
		return nil
	end

	local garden, stimms = false, false

	for i = 1, #list do
		garden = garden or list[i] == "mutator_encroaching_garden"
		stimms = stimms or list[i] == "mutator_stimmed_minions"
	end

	if not garden and not stimms then
		return nil
	end

	local settings = require("scripts/settings/havoc/havoc_mutator_local_settings")
	local Breeds = require("scripts/settings/breed/breeds")
	local rules = {}

	if garden then
		rules.garden_color = dig(settings, "mutator_encroaching_garden", "buff_settings", "havoc_encroaching_garden_color")
		rules.garden_heal = dig(settings, "mutator_encroaching_garden", "buff_settings", "healing_amount_by_armor_type")
	end

	if stimms then
		local multipliers = dig(settings, "mutator_stimmed_minions", "buff_settings", "green_stimm_settings", "heal_multipliers")

		rules.stimm_pool = type(multipliers) == "table" and #multipliers > 0 and multipliers[math.min(#multipliers, challenge)] or nil
	end

	if type(rules.garden_color) ~= "table" or type(rules.garden_heal) ~= "table" then
		rules.garden_color, rules.garden_heal = nil, nil
	end

	if not rules.garden_heal and not rules.stimm_pool then
		return nil
	end

	rules.armor_of = function(name)
		return dig(Breeds, name, "armor_type")
	end

	return rules
end

local function havoc_values(modifiers)
	local settings = require("scripts/settings/havoc_settings")
	local negative = rawget(settings, "modifier_templates") or {}
	local positive = rawget(settings, "positive_modifier_templates") or {}
	local values = {}

	for i = 1, #modifiers do
		local modifier = modifiers[i]
		local name = type(modifier) == "table" and modifier.name
		local level = type(modifier) == "table" and tonumber(modifier.level)
		local levels = name and (rawget(negative, name) or rawget(positive, name))
		local template = type(levels) == "table" and level and levels[level]

		if type(template) == "table" then
			for key, value in pairs(template) do
				if type(key) == "string" and type(value) == "number" then
					values[key] = value
				end
			end
		end
	end

	return values
end

function BR.health_rules(meta)
	local mission = type(meta) == "table" and meta.mission
	local challenge = type(mission) == "table" and tonumber(mission.challenge)

	if not challenge then
		return nil
	end

	local steps_of = rawget(require("scripts/settings/difficulty/minion_difficulty_settings"), "health")
	local Breeds = require("scripts/settings/breed/breeds")
	local values = havoc_values(type(mission.havoc_modifiers) == "table" and mission.havoc_modifiers or {})
	local circumstance = type(mission.circumstance_name) == "string"
		and rawget(require("scripts/settings/circumstance/circumstance_templates"), mission.circumstance_name)
	local replaced = mission.game_mode_name == "coop_complete_objective" and type(circumstance) == "table"
		and circumstance.minion_health_modifier

	if type(replaced) == "table" then
		replaced = replaced[math.min(#replaced, challenge)]
	end

	local known = {}

	return function(name)
		local health = known[name]

		if health == nil then
			local steps = type(steps_of) == "table" and rawget(steps_of, name)
			local breed = rawget(Breeds, name)

			health = false

			if type(steps) == "table" and #steps > 0 and type(breed) == "table" then
				local tags = type(breed.tags) == "table" and breed.tags or {}
				local added = 0

				if tags.elite then
					added = added + (values.modify_elite_health or 0)
				end

				if tags.special then
					added = added + (values.modify_special_health or 0)
				end

				if tags.interrupter then
					added = added + (values.modify_special_health or 0)
				end

				if tags.monster then
					added = added + (values.modify_monster_health or 0)
				end

				if tags.horde then
					added = added + (values.modify_horde_health or 0)
				end

				if type(replaced) == "number" then
					added = replaced
				end

				health = steps[math.min(#steps, challenge)] * (1 + added) * 10
			end

			known[name] = health
		end

		return health or nil
	end
end

function BR.breed_kind(name)
	if type(name) ~= "string" then
		return false
	end

	local known = BR.breed_kinds[name]

	if known ~= nil then
		return known
	end

	local Breeds = require("scripts/settings/breed/breeds")
	local breed = Breeds[name]
	local tags = type(breed) == "table" and breed.tags
	local kind = false

	if type(tags) == "table" then
		for i = 1, #C.MATCH_STAT_TAGS do
			local rule = C.MATCH_STAT_TAGS[i]

			if tags[rule[1]] then
				kind = rule[2]

				break
			end
		end
	end

	BR.breed_kinds[name] = kind

	return kind
end

BR.count = {
	file = nil,
	reader = nil,
	cursor = nil,
	sink = nil,
	stats = nil,
	fraction = 0,
}

local function ignore() end

local COUNT_SINK_MT = {
	__index = function()
		return ignore
	end,
}

BR.HEAL_RECORDS = { "on_move", "on_move_abs", "on_particle", "on_particle_material", "on_particle_stop" }

BR.INTERACT_STATS = {
	revive = "revives",
	pull_up = "rescues",
	remove_net = "rescues",
	rescue = "rescues",
	health_station = "medicae",
	ammunition = "ammo",
}
BR.SAVED_FROM = { knocked_down = "revives", netted = "rescues", hogtied = "rescues", ledge_hanging = "rescues" }
BR.NOT_SAVED = {
	dead = true,
	hogtied = true,
	warp_grabbed = true,
	knocked_down = true,
	netted = true,
	ledge_hanging = true,
	ledge_hanging_falling = true,
	falling = true,
}
BR.REVIVE_BY = {
	ability = { talents = { "veteran_combat_ability_revive_nearby_allies" }, lead = 1.5, earliest = 3, latest = 0, saves = { knocked_down = true } },
	blitz = {
		talents = { "cryptic_servo_skull_inject_ally" },
		lead = 3.5,
		earliest = 6,
		latest = 1.5,
		saves = { knocked_down = true, netted = true, hogtied = true },
	},
	syringe = {
		talents = { "dauntless_ability_syringe" },
		lead = 1.9,
		earliest = 4,
		latest = 0.5,
		saves = { knocked_down = true, netted = true, hogtied = true, ledge_hanging = true },
	},
	prayer = { talents = { "dauntless_ability_prayer_healing" }, lead = 1.9, earliest = 4, latest = 0.5, saves = { knocked_down = true } },
	hand_save = {
		talents = { "dauntless_passive_assist_nearby_players_on_assist_player", "dauntless_passive_improved_revives" },
		lead = 1.9,
		earliest = 4,
		latest = 0.5,
		saves = { knocked_down = true, netted = true, ledge_hanging = true },
	},
}
BR.SAVE_ACTIONS = {
	dauntless_syringe = { action_use_syringe = "syringe" },
	dauntless_prayer = { action_pray = "prayer" },
}
BR.HAND_SAVES = { revive = true, pull_up = true, remove_net = true }
BR.REVIVE_MATCH = 0.5
BR.ABILITY_CD_JUMP = 100

function BR.revive_talents(reader, roster)
	local out = {}
	local CARD = mod.rec.card
	local summary = { meta = reader.meta, closing = reader.closing_meta, strings = reader.strings }

	for index, entry in pairs(type(roster) == "table" and roster or {}) do
		local json = type(entry) == "table" and CARD.find_json(summary, entry.name)

		if json then
			local has = {}

			for use, rule in pairs(BR.REVIVE_BY) do
				for i = 1, #rule.talents do
					has[use] = has[use] or string.find(json, "\"" .. rule.talents[i] .. "\":", 1, true) ~= nil
				end
			end

			out[index] = has
		end
	end

	return out
end

function BR.count_sink(stats, extras, counts, rate)
	local sink = setmetatable({}, COUNT_SINK_MT)
	local MINION = C.ETYPE.MINION
	local BIND, LEAVE = C.ROSTER_OP.BIND, C.ROSTER_OP.LEAVE
	local KILL, DAMAGE, BOSS_START = C.GEV.KILL, C.GEV.DAMAGE, C.GEV.BOSS_START
	local STARTED, STOPPED = C.INTERACT_OP.STARTED, C.INTERACT_OP.STOPPED
	local INTERACT_TYPES, INTERACT_STATS, SAVE_ACTIONS = C.INTERACT_TYPES, BR.INTERACT_STATS, BR.SAVE_ACTIONS
	local NOT_STANDING, SAVED_FROM, NOT_SAVED = C.NOT_STANDING, BR.SAVED_FROM, BR.NOT_SAVED
	local breed_of, state_of, player_of = {}, {}, {}
	local hurt, killed_breed, kill_hit, killer = {}, {}, {}, {}
	local last_by, last_tick, died_at, died_breed, died_list = {}, {}, {}, {}, {}
	local most_hurt, least_to_kill, boss_health = {}, {}, {}
	local px, py, pz, healed, heal_next, heal_eyes, eye_of, eye_pending, pool, pool_of = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
	local EYES, STIMM_HEALS, COLOR_VARIABLE = BR.GARDEN_EYES, BR.STIMM_HEALS, BR.EYE_COLOR_VARIABLE
	local interaction_stat, interaction_type, ability_cd, ability_charges = {}, {}, {}, {}
	local blitz_count = {}
	local kill_at = {}
	local hand_ticks, up_ticks, up_players, up_stats, up_from = { revives = {}, rescues = {} }, {}, {}, {}, {}
	local spend_ticks, spend_players, spend_uses = {}, {}, {}

	sink.tick = 0
	sink.from_tick = 0

	local function counts_for(index)
		local mine = counts[index]

		if not mine then
			mine = {
				kills = 0,
				elites = 0,
				specials = 0,
				damage = 0,
				standing = 0,
				revives = 0,
				rescues = 0,
				medicae = 0,
				ammo = 0,
				downs = 0,
				deaths = 0,
			}
			counts[index] = mine
		end

		return mine
	end

	local function revived_by(at, revived, talents, stat, from)
		local by_hand = hand_ticks[stat]

		for i = 1, #by_hand do
			if math.abs(by_hand[i] - at) <= BR.REVIVE_MATCH * rate then
				return nil
			end
		end

		local by, miss = nil, nil

		for i = 1, #spend_ticks do
			local index, use = spend_players[i], spend_uses[i]
			local rule = BR.REVIVE_BY[use]
			local has = talents[index]
			local lead = (at - spend_ticks[i]) / rate

			if has and has[use] and rule.saves[from] and index ~= revived and lead >= rule.latest and lead <= rule.earliest then
				local off = math.abs(lead - rule.lead)

				if not miss or off < miss then
					by, miss = index, off
				end
			end
		end

		return by
	end

	local function spent(index, use)
		spend_ticks[#spend_ticks + 1] = sink.tick
		spend_players[#spend_players + 1] = index
		spend_uses[#spend_uses + 1] = use
	end

	local function set_standing(index, standing)
		local mine = counts_for(index)

		if standing then
			mine.standing_since = mine.standing_since or sink.tick
		elseif mine.standing_since then
			mine.standing = mine.standing + sink.tick - mine.standing_since
			mine.standing_since = nil
		end
	end

	local function health_of(victim, breed)
		return boss_health[victim] or sink.health_of and sink.health_of(breed) or math.max(most_hurt[breed] or 0, least_to_kill[breed] or 0)
	end

	local function nearest(x, y, z, taken, most)
		local reach = BR.HEAL_REACH * BR.HEAL_REACH
		local best = nil
		local scale = C.POS_SCALE

		for eid in pairs(px) do
			if not killed_breed[eid] and (taken[eid] or 0) < most then
				local dx, dy = px[eid] / scale - x, py[eid] / scale - y
				local up = z - pz[eid] / scale
				local d = dx * dx + dy * dy

				if d < reach and up >= -BR.HEAL_BELOW and up <= BR.HEAL_ABOVE then
					best, reach = eid, d
				end
			end
		end

		return best
	end

	local function heal_until(victim, at)
		local due = heal_next[victim]
		local rules = rawget(sink, "heal_rules")

		if not due or killed_breed[victim] or not rules then
			return
		end

		local amount = (rules.garden_heal[rules.armor_of(breed_of[victim])] or 0) * 10

		while due <= at do
			healed[victim] = math.min(hurt[victim] or 0, (healed[victim] or 0) + amount)
			due = due + rate
		end

		heal_next[victim] = due
	end

	local function same_color(color, r, g, b)
		local near = BR.COLOR_MATCH

		return math.abs((color[1] or -1) - r) <= near and math.abs((color[2] or -1) - g) <= near and math.abs((color[3] or -1) - b) <= near
	end

	function sink:on_spawn(eid, etype, name, x, y, z)
		if etype == MINION then
			breed_of[eid] = name

			if rawget(sink, "heal_rules") then
				px[eid], py[eid], pz[eid] = x, y, z
			end
		end
	end

	function sink:on_despawn(eid)
		breed_of[eid] = nil
		state_of[eid] = nil
		px[eid], py[eid], pz[eid] = nil, nil, nil
	end

	function sink:on_move_abs(eid, x, y, z)
		if px[eid] then
			px[eid], py[eid], pz[eid] = x, y, z
		end
	end

	function sink:on_move(eid, dx, dy, dz)
		local x = px[eid]

		if x then
			px[eid], py[eid], pz[eid] = x + dx, py[eid] + dy, pz[eid] + dz
		end
	end

	function sink:on_particle(pid, name, x, y, z)
		local rules = rawget(sink, "heal_rules")

		if not rules then
			return
		end

		if name == EYES and rules.garden_heal then
			eye_pending[pid] = { x, y, z }
		elseif STIMM_HEALS[name] and rules.stimm_pool then
			local eid = nearest(x, y, z, pool, 1)

			if eid and not pool[eid] then
				pool[eid] = health_of(eid, breed_of[eid]) * rules.stimm_pool
				pool_of[pid] = eid
			end
		end
	end

	function sink:on_particle_material(pid, kind, cloud, variable, r, g, b)
		local at = eye_pending[pid]

		if not at or variable ~= COLOR_VARIABLE then
			return
		end

		eye_pending[pid] = nil

		if not same_color(rawget(sink, "heal_rules").garden_color, r, g, b) then
			return
		end

		local eid = nearest(at[1], at[2], at[3], heal_eyes, BR.EYES_PER_ENEMY)

		if not eid then
			return
		end

		eye_of[pid] = eid
		heal_eyes[eid] = (heal_eyes[eid] or 0) + 1
		heal_next[eid] = heal_next[eid] or sink.tick + rate
	end

	function sink:on_particle_stop(pid)
		eye_pending[pid] = nil

		local eid = eye_of[pid]

		if eid then
			eye_of[pid] = nil
			heal_until(eid, sink.tick)

			local open = (heal_eyes[eid] or 1) - 1

			heal_eyes[eid] = open > 0 and open or nil

			if open <= 0 then
				heal_next[eid] = nil
			end
		end

		eid = pool_of[pid]

		if eid then
			pool_of[pid] = nil
			pool[eid] = 0
		end
	end

	function sink:on_minion_death(eid)
		local breed = breed_of[eid]

		if died_at[eid] or BR.scripted_death(breed) then
			return
		end

		died_at[eid] = sink.tick
		died_breed[eid] = breed
		died_list[#died_list + 1] = eid
		stats.kills = stats.kills + 1

		local kind = BR.breed_kind(breed)

		if kind then
			stats[kind] = stats[kind] + 1
		end
	end

	function sink:on_roster(kind, index, value)
		if kind == BIND then
			if player_of[value] ~= index then
				player_of[value] = index
				set_standing(index, true)
			end
		elseif kind == LEAVE then
			set_standing(index, false)
		end
	end

	function sink:on_game_event(kind, attacker, victim, packed, _, detail)
		if kind == BOSS_START then
			if type(packed) == "number" and packed > 0 then
				boss_health[attacker] = packed * 10
			end

			return
		end

		if kind ~= KILL and kind ~= DAMAGE then
			return
		end

		local breed = breed_of[victim]

		if not breed or killed_breed[victim] then
			return
		end

		if heal_next[victim] then
			heal_until(victim, sink.tick)
		end

		local hit = packed % 1000000
		local after = (hurt[victim] or 0) + hit
		local index = player_of[attacker]

		last_by[victim] = index or false
		last_tick[victim] = sink.tick
		local mine = index and counts_for(index)

		if kind == DAMAGE and not BR.hit_takes_health(detail) then
			if mine then
				mine.damage = mine.damage + hit
			end

			return
		end

		if kind == DAMAGE then
			hurt[victim] = after

			local left = pool[victim]

			if left and left > 0 then
				local back = math.min(left, hit)

				healed[victim] = (healed[victim] or 0) + back
				pool[victim] = left - back
			end

			if after > (most_hurt[breed] or 0) then
				most_hurt[breed] = after
			end

			if mine then
				mine.damage = mine.damage + hit
			end

			return
		end

		killed_breed[victim] = breed
		kill_hit[victim] = hit
		killer[victim] = index
		kill_at[victim] = sink.tick

		if not least_to_kill[breed] or after < least_to_kill[breed] then
			least_to_kill[breed] = after
		end

		if mine then
			mine.kills = mine.kills + 1

			local kill_kind = BR.breed_kind(breed)

			if kill_kind and mine[kill_kind] then
				mine[kill_kind] = mine[kill_kind] + 1
			end
		end
	end

	function sink:on_interact(kind, unit_id, is_level_unit, value, eid)
		local key = is_level_unit and -1 - unit_id or unit_id

		if kind == STARTED then
			interaction_stat[key] = INTERACT_STATS[INTERACT_TYPES[value]] or false
			interaction_type[key] = value
		elseif kind == STOPPED and value == 1 then
			local stat = interaction_stat[key]
			local index = player_of[eid]

			local by_hand = stat and hand_ticks[stat]

			if by_hand then
				by_hand[#by_hand + 1] = sink.tick
			end

			if index and BR.HAND_SAVES[INTERACT_TYPES[interaction_type[key]]] then
				spent(index, "hand_save")
			end

			if stat and index then
				local mine = counts_for(index)

				mine[stat] = mine[stat] + 1
			end
		end
	end

	function sink:on_player_hud(eid, health, toughness, wounds, clip, reserve, cd, charges, blitz)
		local index = player_of[eid]
		local before = ability_cd[eid]

		if index and before then
			if charges < ability_charges[eid] or cd > before + BR.ABILITY_CD_JUMP then
				spent(index, "ability")
			end

			if blitz < blitz_count[eid] then
				spent(index, "blitz")
			end
		end

		ability_cd[eid] = cd
		ability_charges[eid] = charges
		blitz_count[eid] = blitz
	end

	function sink:on_player_action(eid, template, action)
		local uses = SAVE_ACTIONS[template]
		local use = uses and uses[action]
		local index = use and player_of[eid]

		if index then
			spent(index, use)
		end
	end

	function sink:settle(talents)
		local from = sink.from_tick

		for index, mine in pairs(counts) do
			if mine.standing_since then
				mine.standing = mine.standing + sink.tick - mine.standing_since
				mine.standing_since = nil
			end
		end

		for i = 1, #up_ticks do
			local stat = up_stats[i]
			local by = up_ticks[i] >= from and revived_by(up_ticks[i], up_players[i], talents or {}, stat, up_from[i])

			if by then
				local mine = counts_for(by)

				mine[stat] = mine[stat] + 1
			end
		end

		for victim, breed in pairs(killed_breed) do
			local index = killer[victim]

			if index and kill_at[victim] >= from then
				local left = math.max(0, health_of(victim, breed) - (hurt[victim] or 0) + (healed[victim] or 0))

				local mine = counts[index]

				mine.damage = mine.damage + math.min(kill_hit[victim], left)
			end
		end

		local window = C.LAST_HIT_SECONDS * (rate or C.FALLBACK_SAMPLE_RATE)

		for i = 1, #died_list do
			local victim = died_list[i]
			local index = last_by[victim]

			if index and not killed_breed[victim] and died_at[victim] >= from and died_at[victim] - last_tick[victim] <= window then
				local breed = died_breed[victim]
				local left = math.max(0, health_of(victim, breed) - (hurt[victim] or 0) + (healed[victim] or 0))
				local mine = counts_for(index)

				killed_breed[victim] = breed
				mine.kills = mine.kills + 1
				mine.damage = mine.damage + left
				mine.unreported = (mine.unreported or 0) + left

				local kill_kind = BR.breed_kind(breed)

				if kill_kind and mine[kill_kind] then
					mine[kill_kind] = mine[kill_kind] + 1
				end
			end
		end
	end

	function sink:on_player_extra(index, key, value)
		if not extras or type(key) ~= "string" or type(value) ~= "string" then
			return
		end

		local values = extras[index]

		if not values then
			values = {}
			extras[index] = values
		end

		values[key] = value
	end

	function sink:on_player_state(eid, state)
		local before = state_of[eid]

		if before == state then
			return
		end

		state_of[eid] = state

		local index = player_of[eid]

		if index then
			set_standing(index, not NOT_STANDING[state])
		end

		local saved = SAVED_FROM[before]

		if saved and not NOT_SAVED[state] then
			up_ticks[#up_ticks + 1] = sink.tick
			up_players[#up_players + 1] = index or false
			up_stats[#up_stats + 1] = saved
			up_from[#up_from + 1] = before
		end

		local mine = index and counts_for(index)

		if state == "knocked_down" then
			stats.downs = stats.downs + 1

			if mine then
				mine.downs = mine.downs + 1
			end
		elseif state == "dead" then
			stats.deaths = stats.deaths + 1

			if mine then
				mine.deaths = mine.deaths + 1
			end
		end
	end

	return sink
end

BR.count_queue = {}

function BR.stop_count()
	local queue = BR.count_queue

	for i = #queue, 1, -1 do
		queue[i] = nil
	end

	BR.close_count_job()
end

function BR.close_count_job()
	local job = BR.count

	if job.reader then
		BR.reader().close(job.reader)
	end

	job.file = nil
	job.dir = nil
	job.from_tick = nil
	job.snapshot = nil
	job.background = nil
	job.reader = nil
	job.cursor = nil
	job.sink = nil
	job.skip = nil
	job.stats = nil
	job.extras = nil
	job.counts = nil
	job.fraction = 0
end

function BR.start_count(file)
	local job = BR.count

	if job.file == file then
		return true
	end

	if not BR.state.dir or type(file) ~= "string" then
		return false
	end

	if job.background then
		BR.close_count_job()
	end

	if job.file then
		local queue = BR.count_queue

		for i = 1, #queue do
			if queue[i] == file then
				table.remove(queue, i)

				break
			end
		end

		table.insert(queue, 1, file)

		return true
	end

	return BR.begin_count(file)
end

function BR.next_count()
	local queue = BR.count_queue

	while #queue > 0 do
		if BR.begin_count(table.remove(queue, 1)) then
			return true
		end
	end

	return false
end

function BR.begin_count(file)
	local st = BR.state
	local job = BR.count

	BR.close_count_job()

	if not st.dir or type(file) ~= "string" then
		return false
	end

	local R = BR.reader()
	local reader = R.open(FS.join(st.dir, file))

	if not reader then
		return false
	end

	local cursor = R.cursor(reader, reader.stream_offset)

	cursor.level_object_ids = {}

	local stats = {}

	for i = 1, #C.MATCH_STATS do
		stats[C.MATCH_STATS[i]] = 0
	end

	job.file = file
	job.reader = reader
	job.cursor = cursor
	job.stats = stats
	job.extras = {}
	job.counts = {}
	job.sink = BR.count_sink(stats, job.extras, job.counts, tonumber(reader.meta and reader.meta.sample_rate) or 30)
	job.sink.health_of = BR.health_rules(reader.meta)

	local heal_rules = BR.heal_rules(reader.meta)

	job.sink.heal_rules = heal_rules

	if not heal_rules then
		for i = 1, #BR.HEAL_RECORDS do
			job.sink[BR.HEAL_RECORDS[i]] = nil
		end
	end

	job.skip = R.unheard(cursor, job.sink)
	job.ticks = reader.tick_count or 0
	job.dir = st.dir
	job.from_tick = BR.clip_from_tick(reader)
	job.sink.from_tick = job.from_tick or 0

	return true
end

function BR.counting(file)
	if BR.count.file ~= nil and BR.count.file == file then
		return true
	end

	local queue = BR.count_queue

	for i = 1, #queue do
		if queue[i] == file then
			return true
		end
	end

	return false
end

function BR.store_stats(file, stats, extras, player_stats)
	local st = BR.state

	for i = 1, #st.items do
		local item = st.items[i]

		if item.file == file and type(item.info) == "table" then
			item.info.stats = stats
			item.info.extras = extras or item.info.extras
			item.info.player_stats = player_stats or item.info.player_stats
		end
	end

	local entry = st.cache and st.cache.files[file]

	if entry and type(entry.info) == "table" then
		entry.info.stats = stats
		entry.info.extras = extras or entry.info.extras
		entry.info.player_stats = player_stats or entry.info.player_stats
		st.cache_dirty = true
	end
end

function BR.step_count(budget)
	local job = BR.count

	if not job.file then
		return nil
	end

	local R = BR.reader()
	local cursor, sink, skip = job.cursor, job.sink, job.skip
	local started = clock()
	local finished = false
	local tick = nil

	repeat
		local w, frame_end, _

		tick, _, w, frame_end = R.next_frame(cursor)

		if tick then
			sink.tick = tick

			if job.from_tick and not job.snapshot and tick >= job.from_tick then
				job.snapshot = BR.count_snapshot(job.stats, job.counts, tick)
			end
		end

		if not tick or not R.dispatch(cursor, w, frame_end, sink, skip) then
			finished = true

			break
		end
	until clock() - started > (budget or BR.COUNT_BUDGET)

	if tick and job.ticks > 0 then
		job.fraction = math.min(0.99, tick / job.ticks)
	end

	if not finished then
		return false
	end

	local file, stats, dir = job.file, job.stats, job.dir
	local finalized = job.reader.finalized
	local roster = job.reader.closing_meta and job.reader.closing_meta.roster

	job.sink:settle(BR.revive_talents(job.reader, roster))

	if job.snapshot then
		BR.count_subtract(stats, job.counts, job.snapshot)
	end

	local extras = BR.with_closing_extras(BR.extras_by_name(roster, job.extras or {}), job.reader.closing_meta and job.reader.closing_meta.extras)
	local meta = job.reader.meta
	local capture = tonumber(job.reader.capture_version) or 0
	local unhealed = BR.enemies_heal(meta) and capture < BR.HEALED_TALLY_CAPTURE
	local counts = job.counts or {}
	local player_stats = BR.keep_recorded_stats(BR.player_stats_by_name(roster, counts, tonumber(meta and meta.sample_rate) or 30),
		job.reader.closing_meta and job.reader.closing_meta.player_stats, BR.tally_skip(capture, unhealed),
		capture < BR.REJOIN_TALLY_CAPTURE and BR.rejoined_names(roster) or nil,
		capture < BR.KILL_TALLY_CAPTURE and not unhealed and BR.unreported_by_name(roster, counts) or nil)

	BR.close_count_job()

	if BR.state.dir == dir then
		BR.store_stats(file, stats, extras, player_stats)
	end

	BR.drop_after_match(file)

	if finalized then
		BR.save_counted(file, { stats = stats, extras = extras, player_stats = player_stats }, dir)
	end

	if BR.state.dir and BR.state.cache and BR.state.cache_dirty then
		BR.state.cache_dirty = false

		BR.save_cache(BR.state.dir, BR.state.cache)
	end

	BR.next_count()

	return true, file, stats, extras, player_stats
end

function BR.save_counted(file, counted, dir)
	local st = BR.state

	dir = dir or st.dir

	if not dir then
		return false
	end

	local path = FS.join(dir, file)
	local before = FS.size(path)

	if not before then
		return false
	end

	counted.version = BR.COUNTED_VERSION

	if not mod.rec.writer.append_counted(path, counted) then
		return false
	end

	local after = FS.size(path)

	mod.rec.markers.resize(dir, file, before, after)

	if st.dir ~= dir then
		return true
	end

	for i = 1, #st.items do
		local item = st.items[i]

		if item.file == file then
			item.size = after

			if type(item.info) == "table" then
				item.info.size = after
				item.info.saved = true
			end
		end
	end

	local entry = st.cache and st.cache.files[file]

	if type(entry) == "table" then
		entry.size = after

		if type(entry.info) == "table" then
			entry.info.size = after
			entry.info.saved = true
		end

		st.cache_dirty = true
	end

	return true
end

BR.BACKGROUND_BUDGET = 0.002
BR.after_match = mod:persistent_table("replays_after_match")
BR.unsaved = { dir = nil, files = nil }

function BR.count_after_match(dir, file)
	if type(dir) == "string" and type(file) == "string" then
		local queue = BR.after_match

		queue[#queue + 1] = { dir = dir, file = file }
	end
end

function BR.drop_after_match(file)
	local queue = BR.after_match

	for i = #queue, 1, -1 do
		if queue[i].file == file then
			table.remove(queue, i)
		end
	end
end

function BR.use_dir(dir)
	local st = BR.state

	if st.dir ~= dir then
		st.dir = dir
		st.items = {}
		st.queue = {}
		st.cache = nil
		st.cache_dirty = false
	end
end

function BR.background_count(dir)
	local job = BR.count

	if job.file then
		BR.step_count(BR.BACKGROUND_BUDGET)

		return
	end

	local next_up = BR.after_match[1]

	if next_up then
		BR.use_dir(next_up.dir)

		if BR.begin_count(next_up.file) then
			job.background = true
		else
			table.remove(BR.after_match, 1)
		end

		return
	end

	local file = BR.next_backlog(dir)

	if file then
		BR.use_dir(dir)

		BR.state.cache = BR.state.cache or BR.load_cache(dir)

		if BR.begin_count(file) then
			job.background = true
		end

		return
	end

	BR.save_cached_counts(dir)
end

function BR.save_cached_counts(dir)
	local st = BR.state
	local unsaved = BR.unsaved

	if st.dir ~= dir or not st.cache then
		return
	end

	if unsaved.dir ~= dir then
		unsaved.dir = dir
		unsaved.files = {}

		for file, entry in pairs(st.cache.files) do
			local info = type(entry) == "table" and entry.info

			if type(info) == "table" and info.finalized and not info.saved and info.stats and info.extras and info.player_stats then
				unsaved.files[#unsaved.files + 1] = file
			end
		end
	end

	local file = table.remove(unsaved.files)

	if not file then
		return
	end

	local entry = st.cache.files[file]
	local info = type(entry) == "table" and entry.info

	if type(info) == "table" and not info.saved and FS.size(FS.join(dir, file)) == entry.size then
		BR.save_counted(file, { stats = info.stats, extras = info.extras, player_stats = info.player_stats })
	end

	if #unsaved.files == 0 and st.cache_dirty then
		st.cache_dirty = false

		BR.save_cache(dir, st.cache)
	end
end

BR.PIN_FILE = "pinned.lua"
BR.pins = { dir = nil, files = {} }

function BR.pins_path(dir)
	return FS.join(dir, BR.PIN_FILE)
end

function BR.load_pins(dir, fresh)
	local pins = BR.pins

	if pins.dir == dir and not fresh then
		return pins.files
	end

	pins.dir = dir
	pins.files = {}

	local blob = dir and FS.read_all(BR.pins_path(dir))
	local data = blob and S.decode(blob) or nil

	if type(data) == "table" and type(data.files) == "table" then
		for name, on in pairs(data.files) do
			if type(name) == "string" and on == true then
				pins.files[name] = true
			end
		end
	end

	return pins.files
end

function BR.save_pins(dir)
	local pins = BR.pins

	if not dir or pins.dir ~= dir then
		return false
	end

	local f = FS.open_write(BR.pins_path(dir))

	if not f then
		return false
	end

	f:write(S.encode({ version = 1, files = pins.files }))
	f:close()

	return true
end

function BR.is_pinned(file)
	return BR.pins.files[file] == true
end

function BR.set_pinned(file, on)
	local st = BR.state

	if type(file) ~= "string" or file == "" or not st.dir then
		return false
	end

	local files = BR.load_pins(st.dir)

	files[file] = on and true or nil

	if not BR.save_pins(st.dir) then
		files[file] = (not on) and true or nil

		return false
	end

	BR.sort_items(st.items)

	return true
end

function BR.folder_cap_mb(value)
	local n = nil

	if type(value) == "string" then
		n = tonumber(string.match(value, "%d+"))
	elseif type(value) == "number" then
		n = value
	end

	if not n or n ~= n or n <= 0 then
		return 0
	end

	return math.floor(n)
end

function BR.folder_cap_text(value)
	local mb = BR.folder_cap_mb(value)

	if mb <= 0 then
		return ""
	end

	return string.format("%dMB", mb)
end

function BR.forget_extras(dir, file)
	local markers = mod.rec.markers

	if markers and dir then
		markers.forget(dir, file)
	end
end

function BR.forget(file)
	local st = BR.state

	for i = #st.items, 1, -1 do
		if st.items[i].file == file then
			table.remove(st.items, i)
		end
	end

	for i = #st.queue, 1, -1 do
		if st.queue[i].file == file then
			table.remove(st.queue, i)
		end
	end

	if st.cache and st.cache.files[file] then
		st.cache.files[file] = nil

		if st.dir then
			BR.save_cache(st.dir, st.cache)
		end
	end
end

function BR.file_stamp(dir, name, size, cache)
	local cached = cache and cache.files and cache.files[name]
	local info = type(cached) == "table" and cached.size == size and cached.info or nil

	if type(info) ~= "table" then
		local summary = BR.reader().summary(FS.join(dir, name))

		info = summary and BR.compact(summary, name, size) or nil
	end

	local stamp = type(info) == "table" and (info.saved_at_str or info.recorded_at_str)

	return type(stamp) == "string" and stamp or ""
end

function BR.enforce_folder_cap(dir, cap_mb, keep)
	local removed = {}

	if type(dir) ~= "string" or dir == "" or type(cap_mb) ~= "number" or cap_mb <= 0 then
		return removed, 0
	end

	local files = FS.list(dir, C.DEMO_EXT)
	local pinned = BR.load_pins(dir, true)
	local total = 0

	for i = 1, #files do
		local f = files[i]

		if (f.size or 0) <= 0 then
			f.size = FS.size(FS.join(dir, f.name)) or 0
		end

		total = total + f.size
	end

	local limit = cap_mb * 1048576

	if total <= limit then
		return removed, total
	end

	local cache = BR.state.dir == dir and BR.state.cache or BR.load_cache(dir)
	local stamps = {}

	for i = 1, #files do
		local f = files[i]

		stamps[f.name] = BR.file_stamp(dir, f.name, f.size, cache)
	end

	table.sort(files, function(a, b)
		local sa, sb = stamps[a.name], stamps[b.name]

		if sa ~= sb then
			return sa < sb
		end

		return string.lower(tostring(a.name)) < string.lower(tostring(b.name))
	end)

	for i = 1, #files do
		if total <= limit then
			break
		end

		local f = files[i]

		if not pinned[f.name] and not (keep and keep[f.name]) then
			local path = FS.join(dir, f.name)

			FS.remove(path)

			if not FS.exists(path) then
				total = total - f.size
				removed[#removed + 1] = f.name

				BR.forget_extras(dir, f.name)

				if BR.state.dir == dir then
					BR.forget(f.name)
				end
			end
		end
	end

	return removed, total
end

function BR.clip_from_tick(reader)
	local closing = reader and reader.closing_meta
	local clip = type(closing) == "table" and closing.clip
	local tick = type(clip) == "table" and tonumber(clip.from_tick) or nil

	if not tick or tick ~= tick or tick <= 0 then
		return nil
	end

	return math.floor(tick)
end

function BR.count_snapshot(stats, counts, tick)
	local snap = { stats = {}, counts = {} }

	for key, value in pairs(stats) do
		if type(value) == "number" then
			snap.stats[key] = value
		end
	end

	for index, mine in pairs(counts) do
		local copy = {}

		for key, value in pairs(mine) do
			if type(value) == "number" and key ~= "standing_since" then
				copy[key] = value
			end
		end

		if mine.standing_since then
			copy.standing = (copy.standing or 0) + tick - mine.standing_since
		end

		snap.counts[index] = copy
	end

	return snap
end

function BR.count_subtract(stats, counts, snap)
	for key, value in pairs(snap.stats) do
		if type(stats[key]) == "number" then
			stats[key] = math.max(0, stats[key] - value)
		end
	end

	for index, before in pairs(snap.counts) do
		local mine = counts[index]

		if mine then
			for key, value in pairs(before) do
				if type(mine[key]) == "number" then
					mine[key] = math.max(0, mine[key] - value)
				end
			end
		end
	end
end

BR.SORT_KINDS = { "date", "map", "length", "kills", "damage", "dps", "downs", "revives", "difficulty" }
BR.SORT_TEXT = {
	date = "browser_sort_date",
	map = "browser_sort_map",
	length = "browser_sort_length",
	kills = "browser_sort_kills",
	damage = "browser_sort_damage",
	dps = "browser_sort_dps",
	downs = "browser_sort_downs",
	revives = "browser_sort_revives",
	difficulty = "browser_filter_difficulty",
}
BR.sort = { kind = "date", ascending = false }

function BR.reset_sort()
	BR.sort.kind = "date"
	BR.sort.ascending = false
end

function BR.pick_sort(kind)
	local sort = BR.sort

	if sort.kind == kind then
		sort.ascending = not sort.ascending
	else
		sort.kind = kind
		sort.ascending = false
	end
end

local function player_sum(info, a, b)
	local by_name = info.player_stats

	if type(by_name) ~= "table" then
		return nil
	end

	local total, any = 0, false

	for _, p in pairs(by_name) do
		total = total + (tonumber(p[a]) or 0) + (b and tonumber(p[b]) or 0)
		any = true
	end

	return any and total or nil
end

local function recorder_dps(info)
	local by_name = info.player_stats
	local players = info.players

	if type(by_name) ~= "table" or type(players) ~= "table" then
		return nil
	end

	local CARD = mod.rec.card

	for i = 1, #players do
		local p = players[i]

		if p.is_local then
			return CARD.stat_value(by_name[BR.plain(p.name)] or CARD.NO_STATS, "dps")
		end
	end

	return nil
end

function BR.sort_value(kind, item, card)
	local info = item.info

	if type(info) ~= "table" then
		return nil
	end

	if kind == "date" then
		local stamp = info.saved_at_str or info.recorded_at_str

		return type(stamp) == "string" and stamp ~= "" and stamp or nil
	end

	local stats = info.stats

	if kind == "map" then
		local title = card and (card.map_title or card.title)

		return type(title) == "string" and title ~= "" and BR.lower(title) or nil
	elseif kind == "length" then
		return tonumber(info.duration_s)
	elseif kind == "kills" then
		return stats and stats.kills
	elseif kind == "damage" then
		return player_sum(info, "damage")
	elseif kind == "dps" then
		return recorder_dps(info)
	elseif kind == "downs" then
		return stats and (tonumber(stats.downs) or 0) + (tonumber(stats.deaths) or 0)
	elseif kind == "revives" then
		return player_sum(info, "revives", "rescues")
	elseif kind == "difficulty" then
		if card and card.is_havoc then
			return 1000 + (info.havoc_rank or 0)
		end

		return info.challenge and card and card.difficulty_order or nil
	end

	return nil
end

function BR.sorted_order(items, cards, order)
	local sort = BR.sort
	local kind, ascending = sort.kind, sort.ascending
	local pinned = BR.pins.files
	local values, names = {}, {}

	for i = 1, #items do
		order[i] = i
		values[i] = BR.sort_value(kind, items[i], cards[i])
		names[i] = string.lower(tostring(items[i].file))
	end

	for i = #order, #items + 1, -1 do
		order[i] = nil
	end

	table.sort(order, function(a, b)
		local a_pinned, b_pinned = pinned[items[a].file] == true, pinned[items[b].file] == true

		if a_pinned ~= b_pinned then
			return a_pinned
		end

		local va, vb = values[a], values[b]

		if va == nil or vb == nil then
			if va ~= vb then
				return vb == nil
			end
		elseif va ~= vb then
			if ascending then
				return va < vb
			end

			return va > vb
		end

		return names[a] > names[b]
	end)

	return order
end

BR.tab = "replays"
BR.TABS = { "replays", "clips" }

function BR.tab_dir(replays_dir)
	if BR.tab == "clips" then
		return mod.rec.clip.dir(replays_dir)
	end

	return replays_dir
end

function BR.total_bytes()
	local items = BR.state.items
	local total = 0

	for i = 1, #items do
		total = total + (tonumber(items[i].size) or 0)
	end

	return total
end

function BR.size_text(bytes)
	local mb = bytes / 1048576

	if mb >= 1024 then
		return string.format("%.1f GB", mb / 1024)
	end

	return string.format("%d MB", math.floor(mb + 0.5))
end

function BR.size_of_text(bytes, cap_mb)
	if type(cap_mb) ~= "number" or cap_mb <= 0 then
		return BR.size_text(bytes)
	end

	local mb = bytes / 1048576

	if mb >= 1024 and cap_mb >= 1024 then
		local cap = string.gsub(string.format("%.1f", cap_mb / 1024), "%.0$", "")

		return string.format("%.1f/%s GB", mb / 1024, cap)
	end

	return BR.size_text(bytes) .. "/" .. BR.size_text(cap_mb * 1048576)
end

BR.backlog = { dir = nil, files = nil }

function BR.next_backlog(dir)
	local backlog = BR.backlog

	if backlog.dir ~= dir then
		local st = BR.state
		local cache = st.dir == dir and st.cache or BR.load_cache(dir)
		local files = {}

		for file, entry in pairs(cache.files) do
			local info = type(entry) == "table" and entry.info

			if type(info) == "table" and info.finalized and not info.saved and not info.player_stats then
				files[#files + 1] = file
			end
		end

		table.sort(files)

		backlog.dir = dir
		backlog.files = files
	end

	local files = backlog.files

	while #files > 0 do
		local file = table.remove(files)
		local cache = BR.state.dir == dir and BR.state.cache
		local entry = cache and cache.files[file]
		local info = type(entry) == "table" and entry.info

		if not (type(info) == "table" and (info.saved or info.player_stats)) then
			return file
		end
	end

	return nil
end

function BR.sort_items(items)
	local pinned = BR.pins.files

	table.sort(items, function(a, b)
		local a_pinned, b_pinned = pinned[a.file] == true, pinned[b.file] == true

		if a_pinned ~= b_pinned then
			return a_pinned
		end

		return string.lower(tostring(a.file)) > string.lower(tostring(b.file))
	end)
end

function BR.refresh(dir)
	local st = BR.state

	st.dir = dir
	st.items = {}
	st.queue = {}
	st.generation = st.generation + 1

	if not dir then
		return st.items
	end

	st.cache = BR.load_cache(dir)

	BR.load_pins(dir, true)

	local files = FS.list(dir, C.DEMO_EXT)
	local seen = {}

	for i = 1, #files do
		local f = files[i]
		local name = f.name

		if type(name) == "string" and not seen[name] then
			seen[name] = true

			local cached = st.cache.files[name]
			local item = { file = name, size = f.size or 0 }

			if cached and cached.size == item.size and type(cached.info) == "table" then
				item.info = cached.info
			else
				st.queue[#st.queue + 1] = item
			end

			st.items[#st.items + 1] = item
		end
	end

	for name in pairs(st.cache.files) do
		if not seen[name] then
			st.cache.files[name] = nil
			st.cache_dirty = true
		end
	end

	BR.sort_items(st.items)
	st.scanning = #st.queue > 0

	return st.items
end

function BR.delete(file)
	local st = BR.state

	if type(file) ~= "string" or file == "" or not st.dir then
		return false, "no_file"
	end

	local path = FS.join(st.dir, file)

	if FS.exists(path) then
		FS.remove(path)

		if FS.exists(path) then
			return false, "still_there"
		end
	end

	BR.forget(file)
	BR.forget_extras(st.dir, file)

	if BR.pins.dir == st.dir and BR.pins.files[file] then
		BR.pins.files[file] = nil

		BR.save_pins(st.dir)
	end

	return true
end

function BR.summarize(item)
	local st = BR.state
	local R = BR.reader()
	local summary = R.summary(FS.join(st.dir, item.file))

	if summary then
		item.info = BR.compact(summary, item.file, item.size)
	else
		item.info = { file = item.file, size = item.size, unreadable = true, players = {} }
	end

	st.cache.files[item.file] = { size = item.size, info = item.info }
	st.cache_dirty = true

	return item.info
end

function BR.read_summary(file)
	local st = BR.state

	if not st.dir or type(file) ~= "string" then
		return nil
	end

	return BR.reader().summary(FS.join(st.dir, file))
end

function BR.step()
	local st = BR.state

	if #st.queue == 0 then
		if st.cache_dirty and st.dir then
			st.cache_dirty = false

			BR.save_cache(st.dir, st.cache)
		end

		if st.scanning then
			st.scanning = false

			BR.sort_items(st.items)

			return true
		end

		return false
	end

	local started = clock()

	repeat
		local item = table.remove(st.queue, 1)

		BR.summarize(item)
	until #st.queue == 0 or clock() - started > BR.STEP_BUDGET

	if #st.queue == 0 then
		BR.sort_items(st.items)
	end

	return true
end

function BR.format_duration(seconds)
	seconds = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))

	local h = math.floor(seconds / 3600)
	local m = math.floor((seconds % 3600) / 60)
	local s = seconds % 60

	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s)
	end

	return string.format("%d:%02d", m, s)
end

BR.weapon_names = {}

BR.ABBREVIATION_TEXT = {
	Rampaging = mod:localize("abbr_rampaging"),
	Inferno = mod:localize("abbr_inferno"),
	["Rot Armor"] = mod:localize("abbr_rot_armor"),
	["Encroaching Garden"] = mod:localize("abbr_encroaching_garden"),
	Rituals = mod:localize("abbr_rituals"),
	Blight = mod:localize("abbr_blight"),
	Cranial = mod:localize("abbr_cranial"),
	["Final Toll"] = mod:localize("abbr_final_toll"),
	Pus = mod:localize("abbr_pus"),
	Stimms = mod:localize("abbr_stimms"),
	Poxgas = mod:localize("abbr_poxgas"),
	["Vent Purge"] = mod:localize("abbr_vent_purge"),
}

BR.MONTHS = {}

for month in string.gmatch(mod:localize("browser_months"), "[^,]+") do
	BR.MONTHS[#BR.MONTHS + 1] = month
end

BR.DATE_FORMAT = mod:localize("browser_date")

function BR.format_date(str)
	local y, mo, d, h, mi = string.match(tostring(str or ""), "^(%d+)%-(%d+)%-(%d+) (%d+):(%d+)")

	if not y then
		return ""
	end

	local parts = { y = y, m = tostring(tonumber(mo)), mon = BR.MONTHS[tonumber(mo)] or mo, d = tostring(tonumber(d)), h = h, mi = mi }

	return (string.gsub(BR.DATE_FORMAT, "{(%a+)}", parts))
end

function BR.default_lookups()
	local L = {}

	L.localize = function(key)
		if type(key) ~= "string" or key == "" then
			return nil
		end

		local text = Localize(key)

		if text ~= "" and not text:find("^<unlocalized") then
			return text
		end

		return nil
	end

	L.mission_template = function(name)
		return name and rawget(require("scripts/settings/mission/mission_templates"), name) or nil
	end

	L.mission_type = function(name)
		return name and rawget(require("scripts/settings/mission/mission_types"), name) or nil
	end

	L.zone = function(name)
		return name and rawget(require("scripts/settings/zones/zones"), name) or nil
	end

	L.danger = function()
		local levels = rawget(require("scripts/settings/difficulty/danger_settings"), "danger_levels")

		return type(levels) == "table" and levels or {}
	end

	L.circumstance = function(name)
		return name and rawget(require("scripts/settings/circumstance/circumstance_templates"), name) or nil
	end

	L.side_mission_header = function(name)
		local side = rawget(require("scripts/settings/mission_objective/mission_objective_templates"), "side_mission")
		local objectives = side and rawget(side, "objectives")
		local objective = objectives and name and rawget(objectives, name)

		return objective and rawget(objective, "header") or nil
	end

	L.slot_color = function(slot)
		return require("scripts/settings/ui/ui_settings").player_slot_colors[slot]
	end

	L.archetype_icon = function(archetype)
		local a = archetype and rawget(require("scripts/settings/archetype/archetypes"), archetype)

		return a and rawget(a, "archetype_icon_selection_large_unselected") or nil
	end

	L.archetype_name = function(archetype)
		local a = archetype and rawget(require("scripts/settings/archetype/archetypes"), archetype)

		return a and L.localize(rawget(a, "archetype_name")) or nil
	end

	L.archetype_glyph = function(archetype)
		return archetype and require("scripts/settings/ui/ui_settings").archetype_font_icon[archetype] or ""
	end

	L.weapon_name = function(id)
		local names = BR.weapon_names
		local name = names[id]

		if name == nil then
			local MasterItems = require("scripts/backend/master_items")
			local item = MasterItems.item_exists(id) and MasterItems.get_item(id)

			name = item and require("scripts/utilities/items").display_name(item) or false
			names[id] = name
		end

		return name or nil
	end

	L.weapon_family = function(id)
		local MasterItems = require("scripts/backend/master_items")
		local item = MasterItems.item_exists(id) and MasterItems.get_item(id)

		return item and require("scripts/utilities/items").weapon_lore_family_name(item) or nil
	end

	L.talent_name = function(archetype, id)
		local talents = rawget(require("scripts/settings/ability/archetype_talents/archetype_talents"), archetype)
		local talent = talents and rawget(talents, id)

		return talent and L.localize(talent.display_name) or nil
	end

	L.known_names = function()
		local names = {}
		local Items = require("scripts/utilities/items")

		for id, item in pairs(require("scripts/backend/master_items").get_cached()) do
			if string.find(id, "^content/items/weapons/player/") and string.find(id, "_m%d+$") then
				names[string.lower(Items.weapon_lore_family_name(item))] = true
			end
		end

		for archetype in pairs(require("scripts/settings/archetype/archetypes")) do
			for id in pairs(BR.talent_kinds(archetype)) do
				local name = L.talent_name(archetype, id)

				if name then
					names[string.lower(name)] = true
				end
			end
		end

		return names
	end

	return L
end

function BR.difficulty(L, challenge, resistance)
	local danger = L.danger()
	local best = nil

	for i = 1, #danger do
		local d = danger[i]

		if d.challenge == challenge and d.resistance == resistance then
			return d
		end

		if d.challenge == challenge and not best then
			best = d
		end
	end

	return best
end

function BR.circumstance_name(L, name)
	if type(name) ~= "string" or name == "" or name == "default" then
		return nil
	end

	local template = L.circumstance(name)
	local ui = template and rawget(template, "ui")
	local key = ui and rawget(ui, "display_name")

	return key and L.localize(key) or nil
end

function BR.describe(info, L, layout)
	L = L or BR.default_lookups()
	layout = layout or BR.layout()

	local out = {}
	local template = L.mission_template(info.mission_name)

	out.stats = info.stats
	out.extras = info.extras
	out.player_stats = info.player_stats
	out.unreadable = info.unreadable == true
	out.saved = info.saved == true

	out.title = template and L.localize(template.mission_name) or tostring(info.mission_name or info.file)

	local zone = template and L.zone(template.zone_id)

	out.zone = zone and L.localize(zone.name) or ""
	out.map_small = template and template.texture_small or nil
	out.map_medium = template and template.texture_medium or out.map_small

	local mission_type = template and L.mission_type(template.mission_type)

	out.type_icon = mission_type and (mission_type.mission_board_icon or mission_type.icon) or nil
	out.type_name = mission_type and L.localize(mission_type.name) or ""

	local danger = info.challenge and BR.difficulty(L, info.challenge, info.resistance)

	out.difficulty = danger and L.localize(danger.display_name) or ""
	local M = layout.modifiers
	local rank = info.havoc_rank and info.havoc_rank > 0 and tostring(info.havoc_rank) or nil

	out.havoc = rank and (string.gsub(M.havoc_full, "{rank}", rank)) or nil
	out.is_havoc = rank ~= nil
	out.difficulty_order = (info.challenge or 0) * 10 + (info.resistance or 0)

	if not out.is_havoc then
		local circumstance = type(info.circumstance_name) == "string" and info.circumstance_name ~= "default" and L.circumstance(info.circumstance_name)
		local ui = circumstance and rawget(circumstance, "ui")

		out.modifier_icon = ui and rawget(ui, "mission_board_icon") or nil
	end
	out.havoc_short = rank and (string.gsub(M.havoc_short, "{rank}", rank)) or nil

	local modifiers = {}
	local shown = {}
	local seen = {}
	local function add(name)
		if BR.HIDDEN_MODIFIERS[name] then
			return
		end

		local text = BR.circumstance_name(L, name)

		if text and not seen[text] then
			seen[text] = true
			modifiers[#modifiers + 1] = text

			local custom = layout.abbreviations[name]
			local abbreviation = custom and type(custom.text) == "string" and custom.text ~= "" and custom.text or nil

			abbreviation = abbreviation and BR.ABBREVIATION_TEXT[abbreviation] or abbreviation

			shown[#shown + 1] = abbreviation and BR.colored(abbreviation, custom.color or M.abbreviation_color) or text
		end
	end

	add(info.circumstance_name)

	for i = 1, #(info.havoc_circumstances or {}) do
		add(info.havoc_circumstances[i])
	end

	out.modifiers = modifiers

	local side_key = L.side_mission_header(info.side_mission)

	out.side_mission = side_key and L.localize(side_key) or nil

	local parts = {}

	if out.difficulty ~= "" then
		parts[#parts + 1] = out.difficulty
	end

	if out.havoc_short then
		parts[#parts + 1] = BR.colored(out.havoc_short, M.havoc_color)
	end

	for i = 1, #shown do
		parts[#parts + 1] = shown[i]
	end

	out.subtitle = table.concat(parts, M.separator)

	local full = {}

	if out.difficulty ~= "" then
		full[#full + 1] = out.difficulty
	end

	if out.havoc then
		full[#full + 1] = BR.colored(out.havoc, M.havoc_color)
	end

	for i = 1, #modifiers do
		full[#full + 1] = modifiers[i]
	end

	out.full_subtitle = table.concat(full, M.separator)
	out.date = BR.format_date(info.saved_at_str or info.recorded_at_str)
	out.duration = BR.format_duration(info.duration_s)
	out.result = info.result
	out.result_text = info.result == "won" and mod:localize("browser_won") or info.result == "lost" and mod:localize("browser_lost") or mod:localize("browser_unfinished")
	out.result_color = layout.results[info.result == "won" and "won" or info.result == "lost" and "lost" or "unfinished"]

	local players = {}
	local class_names = {}
	local classes = {}
	local class_seen = {}
	local keys = {}
	local function add_class(archetype)
		local name = L.archetype_name and L.archetype_name(archetype) or nil

		if name and not class_seen[name] then
			class_seen[name] = true
			class_names[#class_names + 1] = name
			classes[#classes + 1] = { archetype = archetype, name = name }
			keys["c:" .. tostring(archetype)] = true
		end
	end

	for i = 1, #(info.players or {}) do
		local p = info.players[i]

		if p.is_human ~= false or p.is_local then
			players[#players + 1] = {
				name = tostring(p.name or "?"),
				slot = p.slot,
				color = BR.name_color(p.name) or L.slot_color(p.slot),
				glyph = L.archetype_glyph(p.archetype),
				is_local = p.is_local,
			}

			add_class(p.archetype)
		end

		if p.is_local then
			out.class_icon = L.archetype_icon and L.archetype_icon(p.archetype) or nil
			out.class_name = L.archetype_name and L.archetype_name(p.archetype) or nil
		end
	end

	out.players = players

	local other_names = {}
	local others = {}

	for i = 1, #(info.others or {}) do
		local p = info.others[i]
		local name = tostring(p.name or "")

		other_names[#other_names + 1] = name
		others[#others + 1] = {
			name = name,
			glyph = L.archetype_glyph(p.archetype),
			color = BR.extra_color(i),
			extra = true,
		}

		add_class(p.archetype)
	end

	out.other_names = other_names
	out.others = others
	out.class_names = class_names
	out.classes = classes

	local weapons = {}
	local weapon_list = {}

	for i = 1, #(info.weapons or {}) do
		local id = info.weapons[i]
		local name = L.weapon_name and L.weapon_name(id) or nil
		local item = string.match(id, "([^/]+)$")

		if name then
			weapons[#weapons + 1] = name
			weapon_list[#weapon_list + 1] = { item = item, name = name, family = L.weapon_family and L.weapon_family(id) or nil }
		end

		mod.rec.search.weapon_keys(item, keys)
	end

	out.weapons = weapons
	out.weapon_list = weapon_list

	local talents = {}
	local talent_names = {}

	for i = 1, #(info.talents or {}) do
		local kind, archetype, id = string.match(info.talents[i], "^(%a+)|(%a+)|([%w_]+)$")
		local name = id and L.talent_name and L.talent_name(archetype, id) or nil

		if id then
			keys["t:" .. id] = true
		end

		if name then
			talents[#talents + 1] = { id = id, kind = kind, name = name }
			talent_names[#talent_names + 1] = name
		end
	end

	out.talents = talents
	out.talent_names = talent_names
	out.keys = keys

	return out
end

BR.search = ""

function BR.lower(text)
	local utf8 = rawget(_G, "Utf8")

	return utf8 and utf8.lower(text) or string.lower(text)
end

function BR.search_words(text, terms)
	return mod.rec.search.query(text, terms)
end

function BR.known_phrases()
	BR.phrases = BR.phrases or BR.default_lookups().known_names()

	return BR.phrases
end

function BR.search_text(card, file)
	local parts = {}
	local function add(text)
		if type(text) == "string" and text ~= "" then
			parts[#parts + 1] = BR.plain(text)
		end
	end
	local function add_all(list)
		for i = 1, #(list or {}) do
			add(list[i])
		end
	end

	add(card.custom_title)
	add(card.map_title or card.title)
	add(card.zone)
	add(card.type_name)
	add(card.side_mission)
	add(card.subtitle)
	add(card.full_subtitle)
	add(card.havoc_short)
	add(card.date)
	add(card.result_text)
	add(file)
	add_all(card.class_names)
	add_all(card.other_names)
	add_all(card.weapons)
	add_all(card.talent_names)

	for i = 1, #(card.players or {}) do
		add(card.players[i].name)
	end

	local text = BR.lower(table.concat(parts, "\n"))
	local marked = mod.rec.search.marks(text)

	return marked ~= text and text .. "\n" .. marked or text
end

function BR.card_matches(card, words)
	return mod.rec.search.card_matches(card, words)
end

BR.FILTER_KINDS = { "difficulty", "modifier", "result", "class" }
BR.RESULT_ORDER = { won = 1, lost = 2 }
BR.filters = {}

function BR.card_filter_values(card, labels)
	local values = { modifier = {} }

	if card.is_havoc then
		values.difficulty = labels.havoc
		values.difficulty_order = 1000
	elseif card.difficulty and card.difficulty ~= "" then
		values.difficulty = card.difficulty
		values.difficulty_order = card.difficulty_order or 0
	end

	local modifiers = card.modifiers or {}

	for i = 1, #modifiers do
		values.modifier[i] = modifiers[i]
	end

	if #modifiers == 0 and card.result_text then
		values.modifier[1] = labels.none
	end

	values.result = card.result_text
	values.result_order = BR.RESULT_ORDER[card.result] or 3
	values.class = card.class_name

	return values
end

function BR.filter_options(cards, labels)
	local options = { difficulty = {}, modifier = {}, result = {}, class = {} }
	local order = { difficulty = {}, modifier = {}, result = {}, class = {} }

	local function add(kind, text, rank)
		if type(text) ~= "string" or text == "" then
			return
		end

		local held = order[kind][text]

		if held == nil then
			options[kind][#options[kind] + 1] = text
		end

		if held == nil or rank < held then
			order[kind][text] = rank
		end
	end

	for i = 1, #cards do
		local values = BR.card_filter_values(cards[i], labels)

		add("difficulty", values.difficulty, values.difficulty_order or 0)
		add("result", values.result, values.result_order)
		add("class", values.class, 0)

		for j = 1, #values.modifier do
			add("modifier", values.modifier[j], values.modifier[j] == labels.none and -1 or 0)
		end
	end

	for kind, list in pairs(options) do
		local ranks = order[kind]

		table.sort(list, function(a, b)
			if ranks[a] ~= ranks[b] then
				return ranks[a] < ranks[b]
			end

			return a < b
		end)
	end

	return options
end

function BR.card_passes(card, filters, labels)
	if not filters.difficulty and not filters.modifier and not filters.result and not filters.class then
		return true
	end

	local values = BR.card_filter_values(card, labels)

	if filters.difficulty and values.difficulty ~= filters.difficulty then
		return false
	end

	if filters.result and values.result ~= filters.result then
		return false
	end

	if filters.class and values.class ~= filters.class then
		return false
	end

	if filters.modifier then
		local found = false

		for i = 1, #values.modifier do
			if values.modifier[i] == filters.modifier then
				found = true
			end
		end

		if not found then
			return false
		end
	end

	return true
end

function BR.drop_missing_filters(filters, options)
	for i = 1, #BR.FILTER_KINDS do
		local kind = BR.FILTER_KINDS[i]
		local wanted = filters[kind]

		if wanted then
			local found = false

			for j = 1, #options[kind] do
				if options[kind][j] == wanted then
					found = true
				end
			end

			if not found then
				filters[kind] = nil
			end
		end
	end
end

return BR

local mod = get_mod("Replays")

local C = mod.rec.const
local FS = mod.rec.fs
local S = mod.rec.serialize

local lua_os = Mods and Mods.lua and Mods.lua.os
local clock = lua_os and lua_os.clock or function() return 0 end

local MK = {}

MK.CACHE_FILE = "timeline_cache.lua"
MK.CACHE_VERSION = 4
MK.BOOKMARK_FILE = "bookmarks.lua"
MK.TITLE_FILE = "titles.lua"
MK.PLAY_BUDGET = 0.003
MK.LOAD_BUDGET = 0.012
MK.TWIN_WINDOW = 30
MK.EVENT_GAP = 240
MK.EVENT_STEP = 60
MK.BOOKMARK_REACH = 3
MK.TITLE_MAX = 60

MK.KIND = {
	OBJECTIVE = 1,
	DOWN = 2,
	DEATH = 3,
	BOSS = 4,
	TWINS = 5,
	BOOKMARK = 6,
	HEXBOUND = 7,
	DAEMONHOST = 8,
}

MK.DAEMONHOST_KINDS = {
	chaos_mutator_daemonhost = MK.KIND.HEXBOUND,
	chaos_daemonhost = MK.KIND.DAEMONHOST,
}

MK.TWIN_BREEDS = {
	renegade_twin_captain = true,
	renegade_twin_captain_two = true,
}

MK.state = {
	dir = nil,
	file = nil,
	size = 0,
	raw = {},
	shown = nil,
	job = nil,
	done = false,
	rate = C.DEFAULT_TICK_RATE,
	cache = nil,
	bookmarks = nil,
	bookmark_dir = nil,
	titles = nil,
	title_dir = nil,
}

local function noop() end

local SINK_MT = {
	__index = function()
		return noop
	end,
}

function MK.plain_name(name)
	if type(name) ~= "string" then
		return ""
	end

	return (string.gsub(name, "{#[^}]*}", ""))
end

function MK.load_table(dir, file_name, version)
	local blob = dir and FS.read_all(FS.join(dir, file_name))
	local data = blob and S.decode(blob) or nil

	if type(data) ~= "table" or data.version ~= version or type(data.files) ~= "table" then
		return { version = version, files = {} }
	end

	return data
end

function MK.save_table(dir, file_name, data)
	if not dir then
		return false
	end

	local f = FS.open_write(FS.join(dir, file_name))

	if not f then
		return false
	end

	f:write(S.encode(data))
	f:close()

	return true
end

function MK.new_sink(job)
	local sink = setmetatable({}, SINK_MT)
	local KIND = MK.KIND
	local PLAYER, PLAYER_LOCAL, MINION = C.ETYPE.PLAYER, C.ETYPE.PLAYER_LOCAL, C.ETYPE.MINION
	local BIND = C.ROSTER_OP.BIND
	local BOSS_START, BOSS_END = C.GEV.BOSS_START, C.GEV.BOSS_END
	local slot_of, roster_of, state_of = job.slot_of, job.roster_of, job.state_of
	local breed_of, boss_of = job.breed_of, job.boss_of
	local objective_seen = job.objective_seen
	local raw = job.raw

	local function add(kind, a, b)
		raw[#raw + 1] = { job.tick, kind, a, b }
	end

	function sink:on_spawn(eid, etype, name)
		if etype == PLAYER or etype == PLAYER_LOCAL then
			slot_of[eid] = tonumber(string.match(tostring(name or ""), "slot(%d+)")) or slot_of[eid]
		elseif etype == MINION then
			if breed_of[eid] ~= name then
				breed_of[eid] = name
				boss_of[eid] = nil

				if MK.DAEMONHOST_KINDS[name] == KIND.HEXBOUND then
					add(KIND.HEXBOUND)
				end
			end
		end
	end

	function sink:on_despawn(eid)
		slot_of[eid] = nil
		roster_of[eid] = nil
		state_of[eid] = nil
		breed_of[eid] = nil
		boss_of[eid] = nil
	end

	function sink:on_roster(kind, index, value)
		if kind == BIND then
			roster_of[value] = index
		end
	end

	function sink:on_player_state(eid, state)
		if state_of[eid] == state then
			return
		end

		state_of[eid] = state

		if state == "knocked_down" then
			add(KIND.DOWN, roster_of[eid] or 0, slot_of[eid] or 0)
		elseif state == "dead" then
			add(KIND.DEATH, roster_of[eid] or 0, slot_of[eid] or 0)
		end
	end

	function sink:on_game_event(kind, a, _, _, text)
		if kind == BOSS_START then
			if boss_of[a] then
				return
			end

			boss_of[a] = true

			local daemonhost = MK.DAEMONHOST_KINDS[breed_of[a]]

			if daemonhost then
				if daemonhost == KIND.DAEMONHOST then
					add(KIND.DAEMONHOST)
				end
			elseif MK.TWIN_BREEDS[breed_of[a]] then
				if job.tick < job.twins_until then
					return
				end

				job.twins_until = job.tick + MK.TWIN_WINDOW * job.rate

				add(KIND.TWINS)
			else
				add(KIND.BOSS, type(text) == "string" and text or "", breed_of[a] or "")
			end
		elseif kind == BOSS_END then
			if MK.TWIN_BREEDS[breed_of[a]] then
				boss_of[a] = nil
			end
		end
	end

	function sink:on_objective(name)
		if type(name) == "string" and not objective_seen[name] then
			objective_seen[name] = true

			add(KIND.OBJECTIVE, name)
		end
	end

	return sink
end

function MK.new_job(reader)
	local R = mod.rec.reader
	local cursor = R.cursor(reader, reader.stream_offset)

	cursor.level_object_ids = {}

	local job = {
		cursor = cursor,
		tick = 0,
		rate = reader.meta and reader.meta.sample_rate or C.DEFAULT_TICK_RATE,
		twins_until = -1,
		slot_of = {},
		roster_of = {},
		state_of = {},
		breed_of = {},
		boss_of = {},
		objective_seen = {},
		raw = {},
	}

	job.sink = MK.new_sink(job)
	job.skip = R.unheard(cursor, job.sink)

	return job
end

function MK.begin(reader, file, dir, roster_name)
	local st = MK.state

	st.dir = dir
	st.file = file
	st.size = reader.file_size or 0
	st.rate = reader.meta and reader.meta.sample_rate or C.DEFAULT_TICK_RATE
	st.shown = nil
	st.job = nil
	st.done = false
	st.raw = {}
	st.roster_name = roster_name
	st.mission_name = reader.meta and reader.meta.mission and reader.meta.mission.mission_name or nil
	st.cache = MK.load_table(dir, MK.CACHE_FILE, MK.CACHE_VERSION)

	local cached = st.cache.files[file]

	if type(cached) == "table" and cached.size == st.size and type(cached.raw) == "table" then
		st.raw = cached.raw
		st.done = true

		return true
	end

	st.job = MK.new_job(reader)
	st.raw = st.job.raw

	return false
end

function MK.finish()
	local st = MK.state

	st.job = nil
	st.file = nil
	st.raw = {}
	st.shown = nil
	st.done = false
	st.roster_name = nil
end

function MK.resolve_names(raw, roster_name)
	local KIND = MK.KIND

	for i = 1, #raw do
		local m = raw[i]

		if (m[2] == KIND.DOWN or m[2] == KIND.DEATH) and type(m[3]) == "number" then
			m[5] = m[3]
			m[3] = MK.plain_name(roster_name and roster_name(m[3], m[4]) or "")
		end
	end
end

function MK.step(budget)
	local st = MK.state
	local job = st.job

	if not job then
		return false
	end

	local R = mod.rec.reader
	local cursor, sink, skip = job.cursor, job.sink, job.skip
	local started = clock()
	local finished = false
	local before = #job.raw

	repeat
		local tick, _, w, frame_end = R.next_frame(cursor)

		if not tick then
			finished = true

			break
		end

		job.tick = tick

		if not R.dispatch(cursor, w, frame_end, sink, skip) then
			finished = true

			break
		end
	until clock() - started > budget

	if #job.raw ~= before then
		MK.resolve_names(job.raw, st.roster_name)

		st.shown = nil
	end

	if finished then
		st.job = nil
		st.done = true

		MK.resolve_names(st.raw, st.roster_name)

		st.cache.files[st.file] = { size = st.size, raw = st.raw }

		MK.save_table(st.dir, MK.CACHE_FILE, st.cache)
	end

	return true
end

MK.objective_defs = nil

function MK.objective_def(name)
	local defs = MK.objective_defs

	if not defs then
		defs = {}
		MK.objective_defs = defs

		local templates = require("scripts/settings/mission_objective/mission_objective_templates")

		for _, template in pairs(templates) do
			local objectives = type(template) == "table" and rawget(template, "objectives")

			if type(objectives) == "table" then
				for objective_name, def in pairs(objectives) do
					if type(def) == "table" then
						defs[objective_name] = def
					end
				end
			end
		end
	end

	return defs[name]
end

function MK.objective_event(name)
	local def = MK.objective_def(name)
	local event_type = def and rawget(def, "event_type")

	return event_type, def and rawget(def, "header") or nil
end

function MK.build_shown(raw, rate, lookup)
	local KIND = MK.KIND
	local out = {}
	local last_type, last_header, last_t, shown_t = nil, nil, -math.huge, -math.huge

	for i = 1, #raw do
		local m = raw[i]
		local t = m[1] / rate
		local kind = m[2]

		if kind == KIND.OBJECTIVE then
			local event_type, header = lookup(m[3])

			if event_type then
				local renamed = header ~= last_header and t - shown_t > MK.EVENT_STEP

				if event_type ~= last_type or renamed or t - last_t > MK.EVENT_GAP then
					out[#out + 1] = { t = t, kind = kind, header = header, name = m[3] }
					shown_t = t
				end

				last_type, last_header, last_t = event_type, header, t
			end
		elseif kind == KIND.DOWN or kind == KIND.DEATH then
			out[#out + 1] = { t = t, kind = kind, name = type(m[3]) == "string" and m[3] or "", slot = m[4], roster = m[5] }
		elseif kind == KIND.BOSS then
			out[#out + 1] = { t = t, kind = kind, name = m[3], breed = m[4] }
		elseif kind == KIND.TWINS or kind == KIND.HEXBOUND or kind == KIND.DAEMONHOST then
			out[#out + 1] = { t = t, kind = kind }
		end
	end

	return out
end

function MK.shown()
	local st = MK.state

	if not st.shown then
		st.shown = MK.build_shown(st.raw, st.rate, MK.objective_event)
	end

	return st.shown
end

function MK.resize(dir, file, before, after)
	local st = MK.state
	local cache = st.dir == dir and st.cache or MK.load_table(dir, MK.CACHE_FILE, MK.CACHE_VERSION)
	local entry = cache.files[file]

	if st.dir == dir and st.file == file and st.size == before then
		st.size = after
	end

	if type(entry) ~= "table" or entry.size ~= before then
		return false
	end

	entry.size = after

	return MK.save_table(dir, MK.CACHE_FILE, cache)
end

function MK.forget(dir, file)
	local changed = false
	local cache = MK.load_table(dir, MK.CACHE_FILE, MK.CACHE_VERSION)

	if cache.files[file] then
		cache.files[file] = nil
		changed = MK.save_table(dir, MK.CACHE_FILE, cache)
	end

	local marks = MK.load_bookmarks(dir)

	if marks[file] then
		marks[file] = nil

		MK.save_bookmarks(dir)
	end

	local titles = MK.load_titles(dir)

	if titles[file] then
		titles[file] = nil

		MK.save_titles(dir)
	end

	return changed
end

function MK.load_bookmarks(dir, fresh)
	local st = MK.state

	if st.bookmarks and st.bookmark_dir == dir and not fresh then
		return st.bookmarks
	end

	local data = MK.load_table(dir, MK.BOOKMARK_FILE, 1)
	local files = {}

	for file, list in pairs(data.files) do
		if type(file) == "string" and type(list) == "table" then
			local clean = {}

			for i = 1, #list do
				if type(list[i]) == "number" and list[i] == list[i] and list[i] >= 0 then
					clean[#clean + 1] = list[i]
				end
			end

			table.sort(clean)

			if #clean > 0 then
				files[file] = clean
			end
		end
	end

	st.bookmarks = files
	st.bookmark_dir = dir

	return files
end

function MK.save_bookmarks(dir)
	local st = MK.state

	if not st.bookmarks or st.bookmark_dir ~= dir then
		return false
	end

	return MK.save_table(dir, MK.BOOKMARK_FILE, { version = 1, files = st.bookmarks })
end

MK.NO_BOOKMARKS = {}

function MK.bookmarks(dir, file)
	if not dir or not file then
		return MK.NO_BOOKMARKS
	end

	return MK.load_bookmarks(dir)[file] or MK.NO_BOOKMARKS
end

function MK.bookmark_at(list, time)
	local best, best_gap = nil, MK.BOOKMARK_REACH

	for i = 1, #list do
		local gap = math.abs(list[i] - time)

		if gap <= best_gap then
			best, best_gap = i, gap
		end
	end

	return best
end

function MK.toggle_bookmark(dir, file, time)
	if not dir or not file or type(time) ~= "number" then
		return nil
	end

	local files = MK.load_bookmarks(dir)
	local list = files[file] or {}
	local at = MK.bookmark_at(list, time)
	local added = at == nil

	if at then
		table.remove(list, at)
	else
		list[#list + 1] = math.floor(time * 10 + 0.5) / 10

		table.sort(list)
	end

	files[file] = #list > 0 and list or nil

	MK.save_bookmarks(dir)

	return added
end

function MK.remove_bookmark(dir, file, time)
	if not dir or not file then
		return false
	end

	local files = MK.load_bookmarks(dir)
	local list = files[file] or {}

	for i = 1, #list do
		if list[i] == time then
			table.remove(list, i)

			files[file] = #list > 0 and list or nil

			MK.save_bookmarks(dir)

			return true
		end
	end

	return false
end

function MK.bookmark_step(list, time, direction)
	if direction > 0 then
		for i = 1, #list do
			if list[i] > time + 0.5 then
				return i
			end
		end

		return nil
	end

	for i = #list, 1, -1 do
		if list[i] < time - MK.BOOKMARK_REACH then
			return i
		end
	end

	return nil
end

function MK.bookmark_index(list, time)
	local at = MK.bookmark_at(list, time)

	if at then
		return at
	end

	local index = 0

	for i = 1, #list do
		if list[i] <= time then
			index = i
		end
	end

	return index
end

function MK.load_titles(dir, fresh)
	local st = MK.state

	if st.titles and st.title_dir == dir and not fresh then
		return st.titles
	end

	local data = MK.load_table(dir, MK.TITLE_FILE, 1)
	local files = {}

	for file, title in pairs(data.files) do
		if type(file) == "string" and type(title) == "string" and title ~= "" then
			files[file] = title
		end
	end

	st.titles = files
	st.title_dir = dir

	return files
end

function MK.save_titles(dir)
	local st = MK.state

	if not st.titles or st.title_dir ~= dir then
		return false
	end

	return MK.save_table(dir, MK.TITLE_FILE, { version = 1, files = st.titles })
end

function MK.clean_title(text)
	if type(text) ~= "string" then
		return ""
	end

	text = string.gsub(text, "{#[^}]*}", "")
	text = string.gsub(text, "[%c{}]", "")
	text = string.gsub(text, "^%s+", "")
	text = string.gsub(text, "%s+$", "")

	return text
end

function MK.title(dir, file)
	if not dir or not file then
		return nil
	end

	return MK.load_titles(dir)[file]
end

function MK.set_title(dir, file, text)
	if not dir or not file then
		return false
	end

	local titles = MK.load_titles(dir)
	local clean = MK.clean_title(text)

	titles[file] = clean ~= "" and clean or nil

	return MK.save_titles(dir)
end

return MK

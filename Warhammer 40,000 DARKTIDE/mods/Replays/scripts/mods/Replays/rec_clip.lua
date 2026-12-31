local mod = get_mod("Replays")

local C = mod.rec.const
local B = mod.rec.buffer
local FS = mod.rec.fs
local S = mod.rec.serialize

local CL = {}

CL.LENGTH = 30
CL.MIN_LENGTH = 1
CL.FOLDER = "clips"
CL.PART_EXT = "part"
CL.COPY_BYTES = 1048576
CL.FIND_FRAMES = 400
CL.STRING_FRAMES = 120
CL.MAX_DIGITS = 4

CL.trim = nil
CL.jobs = {}
CL.job = nil
CL.marks = {}
CL.after = {}

local function noop() end

CL.NULL_SINK = setmetatable({}, {
	__index = function()
		return noop
	end,
})

function CL.play()
	return mod.rec.playback
end

function CL.menu()
	return mod.rec.menu
end

function CL.reader()
	return mod.rec.reader
end

function CL.dir(replays_dir)
	if type(replays_dir) ~= "string" or replays_dir == "" then
		return nil
	end

	return FS.join(replays_dir, CL.FOLDER)
end

function CL.can_clip()
	local play = CL.play()

	return play ~= nil and play.state == "playing" and play.reader ~= nil and type(play.path) == "string" and CL.menu().duration() > 0
end

function CL.active()
	local trim = CL.trim

	if not trim then
		return false
	end

	local play = CL.play()

	if not play or play.state ~= "playing" or play.path ~= trim.path then
		CL.trim = nil

		return false
	end

	return true
end

function CL.begin()
	if CL.active() or not CL.can_clip() then
		return false
	end

	local M = CL.menu()
	local play = CL.play()
	local duration = M.duration()
	local from = math.max(0, math.min(M.current_time(), duration - CL.MIN_LENGTH))

	CL.trim = {
		from = from,
		to = math.min(from + CL.LENGTH, duration),
		path = play.path,
		file = play.filename,
	}

	return true
end

function CL.cancel()
	CL.trim = nil
end

function CL.toggle()
	if CL.active() then
		CL.cancel()

		return false
	end

	return CL.begin()
end

function CL.set_from(seconds)
	local trim = CL.trim

	if not trim or type(seconds) ~= "number" or seconds ~= seconds then
		return false
	end

	trim.from = math.max(0, math.min(seconds, trim.to - CL.MIN_LENGTH))

	return true
end

function CL.set_to(seconds)
	local trim = CL.trim

	if not trim or type(seconds) ~= "number" or seconds ~= seconds then
		return false
	end

	trim.to = math.max(trim.from, math.min(CL.menu().duration(), math.max(seconds, trim.from + CL.MIN_LENGTH)))

	return true
end

function CL.can_save()
	local trim = CL.trim

	return trim ~= nil and trim.to - trim.from >= CL.MIN_LENGTH
end

function CL.save(replays_dir)
	if not CL.active() or not CL.can_save() then
		return false
	end

	local trim = CL.trim
	local dir = CL.dir(replays_dir)

	if not dir then
		return false
	end

	local offset = CL.menu().offset()

	CL.jobs[#CL.jobs + 1] = {
		path = trim.path,
		file = trim.file,
		from = offset + trim.from,
		to = offset + trim.to,
		dir = dir,
	}
	CL.trim = nil

	return true
end

function CL.length_seconds(text)
	local digits = type(text) == "string" and string.match(text, "^%s*(%d+)%s*$")
	local seconds = digits and tonumber(digits)

	if not seconds or seconds < CL.MIN_LENGTH then
		return CL.LENGTH
	end

	return seconds
end

function CL.mark(rec, replays_dir, length)
	local dir = CL.dir(replays_dir)

	if not rec or not rec.active or type(rec.path) ~= "string" or not dir then
		return nil
	end

	local to = rec.tick * (rec.effective_period or rec.sample_period)

	if to < CL.MIN_LENGTH then
		return nil
	end

	local marks = CL.marks
	local second = math.floor(to)

	for i = 1, #marks do
		if marks[i].path == rec.path and math.floor(marks[i].to) == second then
			return nil
		end
	end

	local from = math.max(0, to - length)
	local mark = {
		path = rec.path,
		file = rec.filename,
		from = from,
		to = to,
		dir = dir,
		name = CL.clip_name(dir, rec.filename, from),
		saved_at = FS.time(),
		quiet = true,
	}

	marks[#marks + 1] = mark

	return mark
end

function CL.queue_marks(path)
	local marks = CL.marks
	local kept = {}
	local queued = 0

	for i = 1, #marks do
		local mark = marks[i]

		if mark.path == path then
			CL.jobs[#CL.jobs + 1] = mark
			queued = queued + 1
		else
			kept[#kept + 1] = mark
		end
	end

	CL.marks = kept

	return queued
end

function CL.when_cut(path, done)
	CL.after[path] = { done = done, failed = false }
end

function CL.has_jobs_for(path)
	local jobs = CL.jobs

	for i = 1, #jobs do
		if jobs[i].path == path then
			return true
		end
	end

	return false
end

function CL.parse_time(text)
	if type(text) ~= "string" then
		return nil
	end

	local digits = string.match(text, "^%s*(%d+)%s*$")

	if not digits or #digits > CL.MAX_DIGITS then
		return nil
	end

	digits = digits .. string.rep("0", CL.MAX_DIGITS - #digits)

	local minutes = tonumber(string.sub(digits, 1, 2))
	local seconds = tonumber(string.sub(digits, 3, 4))

	if seconds > 59 then
		return nil
	end

	return minutes * 60 + seconds
end

function CL.clip_name(dir, file, from)
	local base = string.gsub(tostring(file or "replay"), "%.rec$", "")

	base = string.gsub(base, "_clip_.*$", "")
	base = string.gsub(base, "^%d+%-%d+%-%d+_%d+_", "")

	local whole = math.max(0, math.floor(from))
	local stem = string.format("%s_%s_clip_%dm%02ds", FS.date("%Y-%m-%d_%H%M%S", FS.time()), base, math.floor(whole / 60), whole % 60)
	local name = stem .. "." .. C.DEMO_EXT
	local n = 1

	while FS.exists(FS.join(dir, name)) do
		n = n + 1
		name = string.format("%s_%d.%s", stem, n, C.DEMO_EXT)
	end

	return name
end

function CL.clear_parts(dir)
	local parts = FS.list(dir, CL.PART_EXT)

	for i = 1, #parts do
		FS.remove(FS.join(dir, parts[i].name))
	end
end

function CL.busy()
	return CL.job ~= nil or #CL.jobs > 0
end

function CL.update()
	local job = CL.job

	if not job then
		job = table.remove(CL.jobs, 1)

		if not job then
			return
		end

		CL.job = job
		job.step = "open"
	end

	local step = job.step

	if step == "open" then
		CL.open_job(job)
	elseif step == "strings" then
		CL.collect_strings(job)
	elseif step == "find" then
		CL.find_cut(job)
	elseif step == "copy" then
		CL.copy_part(job)
	elseif step == "finish" then
		CL.finish_job(job)
	end

	if job.step == "done" or job.step == "failed" then
		CL.close_job(job)

		CL.job = nil

		local after = CL.after[job.path]

		if after then
			after.failed = after.failed or job.step == "failed"

			if not CL.has_jobs_for(job.path) then
				CL.after[job.path] = nil

				after.done(not after.failed)
			end
		end
	end
end

function CL.open_job(job)
	local R = CL.reader()

	if not job.dir or not FS.make_dir(job.dir) or not FS.exists(job.path) then
		job.step = "failed"

		return
	end

	local reader = R.open(job.path)

	if not reader then
		job.step = "failed"

		return
	end

	job.reader = reader
	job.period = 1 / (tonumber(reader.meta and reader.meta.sample_rate) or 30)
	job.from_tick = math.max(0, math.floor(job.from / job.period + 0.5))
	job.to_tick = math.floor(job.to / job.period + 0.5)
	job.name = job.name or CL.clip_name(job.dir, job.file, job.from)
	job.part = FS.join(job.dir, string.gsub(job.name, "%.[^%.]+$", "") .. "." .. CL.PART_EXT)

	CL.clear_parts(job.dir)

	if R.needs_inline_strings(reader) then
		job.cursor = R.cursor(reader, reader.stream_offset)
		job.skip = R.unheard(job.cursor, CL.NULL_SINK)
		job.step = "strings"
	else
		CL.start_find(job)
	end
end

function CL.collect_strings(job)
	local R = CL.reader()
	local cursor = job.cursor

	for _ = 1, CL.STRING_FRAMES do
		local tick, _, w, frame_end = R.next_frame(cursor)

		if not tick or tick > job.to_tick then
			CL.start_find(job)

			return
		end

		R.dispatch(cursor, w, frame_end, CL.NULL_SINK, job.skip)
	end
end

function CL.start_find(job)
	local R = CL.reader()
	local reader = job.reader
	local key = R.keyframe_before(reader, job.to_tick)

	job.cursor = R.cursor(reader, key and key.offset or reader.stream_offset)
	job.cut = nil
	job.last_tick = nil
	job.step = "find"
end

function CL.find_cut(job)
	local R = CL.reader()
	local cursor = job.cursor

	for _ = 1, CL.FIND_FRAMES do
		local at = R.tell(cursor)
		local tick = R.next_frame(cursor)

		if not tick or tick > job.to_tick then
			job.cut = at

			CL.start_copy(job)

			return
		end

		job.last_tick = tick
	end
end

function CL.start_copy(job)
	local reader = job.reader

	if not job.last_tick or job.last_tick <= job.from_tick or job.cut <= reader.stream_offset then
		job.step = "failed"

		return
	end

	local head = FS.read_range(job.path, 0, 10)

	if not head or #head < 10 then
		job.step = "failed"

		return
	end

	local out = FS.open_write(job.part)

	if not out then
		job.step = "failed"

		return
	end

	local keys = {}
	local source_keys = reader.keyframes

	for i = 1, #source_keys do
		local key = source_keys[i]

		if key.tick <= job.last_tick and key.offset < job.cut then
			keys[#keys + 1] = key
		end
	end

	local h = B.writer()

	for i = 1, 10 do
		B.u8(h, string.byte(head, i))
	end

	B.u16(h, 1)
	B.u32(h, reader.meta_len)
	B.u32(h, job.cut)
	B.u32(h, #keys)
	B.u32(h, job.last_tick)
	B.u32(h, 0)

	job.out = out
	job.keys = keys
	job.at = C.HEADER_SIZE

	if not out:write(B.tostring(h)) then
		job.step = "failed"

		return
	end

	job.step = "copy"
end

function CL.copy_part(job)
	local length = math.min(CL.COPY_BYTES, job.cut - job.at)

	if length > 0 then
		local data = FS.read_range(job.path, job.at, length)

		if not data or #data ~= length or not job.out:write(data) then
			job.step = "failed"

			return
		end

		job.at = job.at + length
	end

	if job.at >= job.cut then
		job.step = "finish"
	end
end

function CL.closing_meta(job)
	local closing = {}
	local source = job.reader.closing_meta

	if type(source) == "table" then
		for key, value in pairs(source) do
			closing[key] = value
		end
	end

	closing.stats = nil
	closing.player_stats = nil
	closing.stop_reason = "clip"
	closing.duration_ticks = job.last_tick
	closing.duration_s = job.last_tick * job.period
	closing.clip = {
		file = job.file,
		from = job.from_tick * job.period,
		to = job.last_tick * job.period,
		from_tick = job.from_tick,
		to_tick = job.last_tick,
		saved_at = job.saved_at or FS.time(),
	}

	return closing
end

function CL.finish_job(job)
	local reader = job.reader
	local t = B.writer()
	local kinds, strings = reader.string_kind, reader.strings
	local ids = {}

	for id in pairs(kinds) do
		if strings[id] then
			ids[#ids + 1] = id
		end
	end

	table.sort(ids)

	B.u16(t, #ids)

	for i = 1, #ids do
		local id = ids[i]

		B.u16(t, id)
		B.u8(t, kinds[id])
		B.str8(t, strings[id])
	end

	local keys = job.keys

	B.u32(t, #keys)

	for i = 1, #keys do
		B.u32(t, keys[i].tick)
		B.u32(t, keys[i].offset)
	end

	local blob = S.encode(CL.closing_meta(job))

	if #blob > 65535 then
		job.step = "failed"

		return
	end

	B.str16(t, blob)

	local objects = reader.level_object_ids
	local indices = {}

	for level_index in pairs(objects) do
		indices[#indices + 1] = level_index
	end

	table.sort(indices)

	B.u32(t, #indices)

	for i = 1, #indices do
		local level_index = indices[i]
		local ids4 = objects[level_index]

		B.u32(t, level_index)
		B.u16(t, ids4[1])
		B.u16(t, ids4[2])
		B.u16(t, ids4[3])
		B.u16(t, ids4[4])
	end

	local ok = job.out:write(B.tostring(t))

	job.out:close()
	job.out = nil

	local final = FS.join(job.dir, job.name)

	if not ok or not FS.rename(job.part, final) then
		job.step = "failed"

		return
	end

	job.saved = final
	job.step = "done"

	if not job.quiet then
		mod:notify(mod:localize("notify_clip_saved"))
	end

	local browser = mod.rec.browser

	if browser then
		browser.count_after_match(job.dir, job.name)
	end

	if mod.trim_clips_folder then
		mod.trim_clips_folder(job.name)
	end
end

function CL.close_job(job)
	if job.out then
		job.out:close()
		job.out = nil
	end

	if job.step == "failed" and job.part and FS.exists(job.part) then
		FS.remove(job.part)
	end

	if job.reader then
		CL.reader().close(job.reader)

		job.reader = nil
	end

	job.cursor = nil
end

return CL

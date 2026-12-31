local mod = get_mod("Replays")

local C = mod.rec.const
local W = mod.rec.writer

local ffi = Mods.lua.ffi

local V = {}

local FLAG = C.VOICE_FLAG
local KIND = C.VOICE_KIND
local RATE = C.VOICE_RATE
local BLOCK = C.VOICE_BLOCK_SAMPLES
local PACKED = C.VOICE_BLOCK_BYTES

ffi.cdef([[
	typedef struct {
		uint16_t tag;
		uint16_t channels;
		uint32_t rate;
		uint32_t bytes_per_second;
		uint16_t align;
		uint16_t bits;
		uint16_t extra;
		uint16_t block_samples;
	} REPLAYS_WAVE_FORMAT;
	typedef struct {
		void* data;
		uint32_t length;
		uint32_t recorded;
		uintptr_t user;
		uint32_t flags;
		uint32_t loops;
		void* next;
		uintptr_t reserved;
	} REPLAYS_WAVE_HEADER;
	typedef struct {
		uint32_t size;
		uint32_t status;
		uintptr_t user;
		void* source;
		uint32_t source_length;
		uint32_t source_used;
		uintptr_t source_user;
		void* target;
		uint32_t target_length;
		uint32_t target_used;
		uintptr_t target_user;
		uint32_t reserved[20];
	} REPLAYS_CODEC_HEADER;
	void* replays_module_handle(const char* name) __asm__("GetModuleHandleA");
	void* replays_load_library(const char* path) __asm__("LoadLibraryA");
	void* replays_proc_address(void* module, const char* name) __asm__("GetProcAddress");
	uint32_t replays_system_directory(char* buffer, uint32_t size) __asm__("GetSystemDirectoryA");
]])

V.CHAT_LIBRARY = "vivoxsdk.dll"
V.CHAT_CALLS = {
	tap_teammate = { "vxunity_register_for_participant_audio", "int (*)(int, const char*, const char*, bool)" },
	tap_microphone = { "vxunity_register_for_capture_source", "int (*)(int, const char*)" },
	read_teammate = { "vxunity_get_participant_audio_for_id", "int (*)(int, float*, int, int, int)" },
	read_microphone = { "vxunity_get_capture_audio_for_id", "int (*)(int, float*, int, int, int)" },
	untap = { "vxunity_unregister_tap", "int (*)(int)" },
}
V.CODEC_LIBRARY = "msacm32.dll"
V.CODEC_CALLS = {
	open = { "acmStreamOpen", "uint32_t (*)(void**, void*, REPLAYS_WAVE_FORMAT*, REPLAYS_WAVE_FORMAT*, void*, uintptr_t, uintptr_t, uint32_t)" },
	prepare = { "acmStreamPrepareHeader", "uint32_t (*)(void*, REPLAYS_CODEC_HEADER*, uint32_t)" },
	convert = { "acmStreamConvert", "uint32_t (*)(void*, REPLAYS_CODEC_HEADER*, uint32_t)" },
	unprepare = { "acmStreamUnprepareHeader", "uint32_t (*)(void*, REPLAYS_CODEC_HEADER*, uint32_t)" },
	close = { "acmStreamClose", "uint32_t (*)(void*, uint32_t)" },
}
V.SPEAKER_LIBRARY = "winmm.dll"
V.SPEAKER_CALLS = {
	open = { "waveOutOpen", "uint32_t (*)(void**, uint32_t, REPLAYS_WAVE_FORMAT*, uintptr_t, uintptr_t, uint32_t)" },
	prepare = { "waveOutPrepareHeader", "uint32_t (*)(void*, REPLAYS_WAVE_HEADER*, uint32_t)" },
	write = { "waveOutWrite", "uint32_t (*)(void*, REPLAYS_WAVE_HEADER*, uint32_t)" },
	unprepare = { "waveOutUnprepareHeader", "uint32_t (*)(void*, REPLAYS_WAVE_HEADER*, uint32_t)" },
	pause = { "waveOutPause", "uint32_t (*)(void*)" },
	restart = { "waveOutRestart", "uint32_t (*)(void*)" },
	reset = { "waveOutReset", "uint32_t (*)(void*)" },
	close = { "waveOutClose", "uint32_t (*)(void*)" },
}

V.CODEC_WHOLE_BLOCKS = 4
V.TAP_MICROSECONDS = 2000000
V.READ_SAMPLES = 128
V.DRAIN_SAMPLES = 2048
V.SYNC_FRAMES = 30
V.QUIET_PEAK = 30
V.QUIET_BLOCKS = 8
V.STALE_FRAMES = 12
V.PREROLL_BLOCKS = 14

V.OUTPUTS = 4
V.DEFAULT_DEVICE = 4294967295
V.LEAD_SECONDS = 0.08
V.HEADER_DONE = 1
V.HEADER_PREPARED = 2
V.UNITY_VOLUME = 50

V.libraries = {}
V.taps = {}
V.sync_in = 0
V.speaking = {}
V.persist = mod:persistent_table("replays_voice")

function V.bind(module, calls)
	if module == nil then
		return nil
	end

	local bound = {}

	for name, call in pairs(calls) do
		local address = ffi.C.replays_proc_address(module, call[1])

		if address == nil then
			return nil
		end

		bound[name] = ffi.cast(call[2], address)
	end

	return bound
end

function V.system_library(name, calls)
	if not V.libraries[name] then
		local path = ffi.new("char[?]", 260)
		local length = ffi.C.replays_system_directory(path, 260)

		if length == 0 or length >= 260 then
			return nil
		end

		V.libraries[name] = V.bind(ffi.C.replays_load_library(ffi.string(path, length) .. "\\" .. name), calls)
	end

	return V.libraries[name]
end

function V.chat_library()
	local name = V.CHAT_LIBRARY

	if not V.libraries[name] then
		V.libraries[name] = V.bind(ffi.C.replays_module_handle(name), V.CHAT_CALLS)
	end

	return V.libraries[name]
end

function V.plain_format()
	return ffi.new("REPLAYS_WAVE_FORMAT", { 1, 1, RATE, RATE * 2, 2, 16, 0, 0 })
end

function V.packed_format()
	return ffi.new("REPLAYS_WAVE_FORMAT", { 17, 1, RATE, math.floor(RATE * PACKED / BLOCK), PACKED, 4, 2, BLOCK })
end

function V.open_codec(from, to, source_bytes, target_bytes)
	local calls = V.system_library(V.CODEC_LIBRARY, V.CODEC_CALLS)

	if not calls then
		return nil
	end

	local stream = ffi.new("void*[1]")

	if calls.open(stream, nil, from, to, nil, 0, 0, 4) ~= 0 then
		return nil
	end

	local codec = {
		calls = calls,
		stream = stream,
		source = ffi.new("uint8_t[?]", source_bytes),
		target = ffi.new("uint8_t[?]", target_bytes),
		header = ffi.new("REPLAYS_CODEC_HEADER"),
		source_bytes = source_bytes,
	}
	local header = codec.header

	header.size = ffi.sizeof("REPLAYS_CODEC_HEADER")
	header.source = codec.source
	header.source_length = source_bytes
	header.target = codec.target
	header.target_length = target_bytes

	if calls.prepare(stream[0], header, 0) ~= 0 then
		calls.close(stream[0], 0)

		return nil
	end

	return codec
end

function V.run_codec(codec)
	local header = codec.header

	header.source_length = codec.source_bytes
	header.target_used = 0

	if codec.calls.convert(codec.stream[0], header, V.CODEC_WHOLE_BLOCKS) ~= 0 then
		return 0
	end

	return header.target_used
end

function V.close_codec(codec)
	codec.header.source_length = codec.source_bytes
	codec.calls.unprepare(codec.stream[0], codec.header, 0)
	codec.calls.close(codec.stream[0], 0)
end

function V.start_recording()
	V.stop_recording()

	V.floats = V.floats or ffi.new("float[?]", V.DRAIN_SAMPLES)
	V.sync_in = 0
end

function V.stop_recording()
	local taps = V.taps

	for i = #taps, 1, -1 do
		V.drop_tap(i, nil)
	end
end

function V.finish_recording(w)
	local taps = V.taps

	for i = #taps, 1, -1 do
		V.drop_tap(i, w)
	end
end

function V.new_tap(id, key, account_id, own, participant, packer)
	local calls = V.chat_library()

	return {
		id = id,
		key = key,
		account_id = account_id,
		own = own,
		participant = participant,
		packer = packer,
		read = own and calls.read_microphone or calls.read_teammate,
		samples = ffi.new("int16_t[?]", BLOCK),
		n = 0,
		peak = 0,
		stale = 0,
		quiet = 0,
		open = false,
		live = false,
		held = {},
	}
end

function V.find_tap(key)
	local taps = V.taps

	for i = 1, #taps do
		if taps[i].key == key then
			return taps[i]
		end
	end

	return nil
end

function V.drop_tap(index, w)
	local tap = table.remove(V.taps, index)

	if w then
		V.flush_block(w, tap)
		V.close_speech(w, tap)
	end

	V.chat_library().untap(tap.id)
	V.close_codec(tap.packer)
end

function V.own_channel(channels)
	local party = nil

	for handle, channel in pairs(channels) do
		if channel.tag == "MISSION" then
			return handle, channel
		elseif channel.tag == "PARTY" then
			party = handle
		end
	end

	return party, party and channels[party]
end

function V.keep_tap(key, account_id, participant, own, handle, uri)
	local tap = V.find_tap(key)

	if not tap then
		local packer = V.open_codec(V.plain_format(), V.packed_format(), BLOCK * 2, PACKED * 2)

		if not packer then
			return
		end

		local calls = V.chat_library()
		local id

		if own then
			id = calls.tap_microphone(V.TAP_MICROSECONDS, handle)
		else
			id = calls.tap_teammate(V.TAP_MICROSECONDS, uri, handle, false)
		end

		if id < 0 then
			V.close_codec(packer)

			return
		end

		tap = V.new_tap(id, key, account_id, own, participant, packer)
		V.taps[#V.taps + 1] = tap
	end

	tap.participant = participant
	tap.seen = true
end

function V.sync_taps(w)
	local chat = Managers.chat

	if not chat or not V.chat_library() then
		return
	end

	local taps = V.taps

	for i = 1, #taps do
		taps[i].seen = false
	end

	local channels = chat:connected_voip_channels()
	local own_handle = V.own_channel(channels)

	for handle, channel in pairs(channels) do
		for uri, participant in pairs(channel.participants) do
			local account_id = participant.account_id

			if type(account_id) == "string" and account_id ~= "" then
				if not participant.is_current_user then
					V.keep_tap(handle .. "|" .. uri, account_id, participant, false, handle, uri)
				elseif handle == own_handle then
					V.keep_tap(handle, account_id, participant, true, handle)
				end
			end
		end
	end

	for i = #taps, 1, -1 do
		if not taps[i].seen then
			V.drop_tap(i, w)
		end
	end
end

function V.voice_mode()
	return Application.user_setting("sound_settings", "voice_chat")
end

function V.microphone_open()
	local chat = Managers.chat
	local info = chat and rawget(chat, "_local_audio_info")

	return info ~= nil and info.is_mic_muted == false and chat:is_connected() and V.voice_mode() ~= 0
end

function V.sent_by_speech()
	return V.voice_mode() == 1
end

function V.pack(tap)
	local packer = tap.packer
	local samples, n = tap.samples, tap.n

	if n < BLOCK then
		ffi.fill(samples + n, (BLOCK - n) * 2)
	end

	tap.n = 0
	tap.peak = 0

	ffi.copy(packer.source, samples, BLOCK * 2)

	local length = V.run_codec(packer)

	return length > 0 and ffi.string(packer.target, length) or nil
end

function V.write(w, tap, flags, data)
	if tap.own then
		flags = flags + FLAG.OWN
	end

	W.voice(w, W.strid(w, C.STRK.MISC, tap.account_id), flags, KIND.ADPCM, data)
end

function V.write_speech(w, tap, data)
	V.write(w, tap, tap.open and 0 or FLAG.START, data)

	tap.open = true
end

function V.close_speech(w, tap)
	if tap.open then
		tap.open = false

		V.write(w, tap, FLAG.STOP, "")
	end

	tap.quiet = 0

	if #tap.held > 0 then
		tap.held = {}
	end
end

function V.hold_block(tap, data)
	local held = tap.held

	if #held >= V.PREROLL_BLOCKS then
		table.remove(held, 1)
	end

	held[#held + 1] = data
end

function V.flush_block(w, tap)
	if tap.n == 0 then
		return
	end

	local loud = tap.peak >= V.QUIET_PEAK

	if tap.own and V.sent_by_speech() then
		local data = V.pack(tap)

		if not data then
			return
		end

		if tap.participant.is_speaking then
			local held = tap.held

			for i = 1, #held do
				V.write_speech(w, tap, held[i])
			end

			if #held > 0 then
				tap.held = {}
			end

			V.write_speech(w, tap, data)
		else
			if tap.open then
				V.close_speech(w, tap)
			end

			V.hold_block(tap, data)
		end

		return
	end

	if loud then
		tap.quiet = 0
	else
		tap.quiet = tap.quiet + 1

		if not tap.open or tap.quiet > V.QUIET_BLOCKS then
			tap.n = 0
			tap.peak = 0

			V.close_speech(w, tap)

			return
		end
	end

	local data = V.pack(tap)

	if data then
		V.write_speech(w, tap, data)
	end
end

function V.pull(w, tap)
	local floats, step = V.floats, V.READ_SAMPLES
	local got = false

	while tap.read(tap.id, floats, step, 1, RATE) == 0 do
		local samples, n, peak = tap.samples, tap.n, tap.peak

		got = true

		for i = 0, step - 1 do
			local value = floats[i] * 32767

			if value > peak then
				peak = value
			end

			samples[n] = value
			n = n + 1

			if n == BLOCK then
				tap.n, tap.peak = n, peak

				V.flush_block(w, tap)

				n, peak = 0, 0
			end
		end

		tap.n, tap.peak = n, peak
	end

	return got
end

function V.drain(tap)
	local floats = V.floats
	local step = V.DRAIN_SAMPLES

	while step >= 16 do
		while tap.read(tap.id, floats, step, 1, 48000) == 0 do
		end

		step = step / 4
	end
end

function V.pull_teammate(w, tap)
	if tap.participant.is_muted_for_me then
		V.drain(tap)
		V.flush_block(w, tap)
		V.close_speech(w, tap)

		return
	end

	if V.pull(w, tap) then
		tap.stale = 0
	elseif tap.open or tap.n > 0 then
		tap.stale = tap.stale + 1

		if tap.stale >= V.STALE_FRAMES then
			tap.stale = 0

			V.flush_block(w, tap)
			V.close_speech(w, tap)
		end
	end
end

function V.pull_microphone(w, tap)
	local open = V.microphone_open()

	if open and tap.live then
		V.pull(w, tap)

		return
	end

	V.drain(tap)

	if tap.live then
		V.flush_block(w, tap)
		V.close_speech(w, tap)
	end

	tap.live = open
end

function V.record(w)
	if not w or w.closed then
		return
	end

	V.sync_in = V.sync_in - 1

	if V.sync_in < 0 then
		V.sync_in = V.SYNC_FRAMES

		V.sync_taps(w)
	end

	local taps = V.taps

	for i = 1, #taps do
		local tap = taps[i]

		if tap.own then
			V.pull_microphone(w, tap)
		else
			V.pull_teammate(w, tap)
		end
	end
end

function V.has_voice(meta)
	return type(meta) == "table" and (tonumber(meta.capture_version) or 0) >= C.VOICE_CAPTURE_VERSION
end

function V.begin_playback(meta)
	V.end_playback()

	if not V.has_voice(meta) then
		return false
	end

	V.unpacker = V.open_codec(V.packed_format(), V.plain_format(), PACKED, BLOCK * 4)

	if not V.unpacker then
		return false
	end

	V.persist.unpacker = V.unpacker
	V.persist.outputs = {}
	V.outputs = V.persist.outputs

	for _ = 1, V.OUTPUTS do
		V.open_output()
	end

	return true
end

function V.end_playback()
	V.hush()

	local persist = V.persist
	local outputs = persist.outputs

	if outputs then
		for i = 1, #outputs do
			V.close_output(outputs[i])
		end
	end

	if persist.unpacker then
		V.close_codec(persist.unpacker)
	end

	persist.outputs = nil
	persist.unpacker = nil
	V.outputs = nil
	V.unpacker = nil
end

function V.open_output()
	local calls = V.system_library(V.SPEAKER_LIBRARY, V.SPEAKER_CALLS)

	if not calls then
		return nil
	end

	local handle = ffi.new("void*[1]")

	if calls.open(handle, V.DEFAULT_DEVICE, V.plain_format(), 0, 0, 0) ~= 0 then
		return nil
	end

	local output = {
		calls = calls,
		handle = handle,
		headers = {},
		pending = 0,
		position = 0,
		last = 0,
		idle = 0,
		paused = false,
	}

	V.outputs[#V.outputs + 1] = output

	return output
end

function V.close_output(output)
	local calls, handle, headers = output.calls, output.handle[0], output.headers

	calls.reset(handle)

	for i = 1, #headers do
		local entry = headers[i]

		if bit.band(entry.header.flags, V.HEADER_PREPARED) ~= 0 then
			calls.unprepare(handle, entry.header, ffi.sizeof("REPLAYS_WAVE_HEADER"))
		end
	end

	calls.close(handle)
end

function V.output_of(account_id)
	local outputs = V.outputs
	local idle = nil

	for i = 1, #outputs do
		local output = outputs[i]

		if output.account_id == account_id then
			return output
		elseif not output.account_id or (output.pending == 0 and not V.speaking[output.account_id]) then
			idle = idle or output
		end
	end

	idle = idle or V.open_output()

	if idle then
		idle.account_id = account_id
		idle.position = 0
		idle.last = 0
	end

	return idle
end

function V.free_header(output, samples)
	local headers = output.headers

	for i = 1, #headers do
		local entry = headers[i]

		if not entry.busy and entry.capacity >= samples then
			return entry
		end
	end

	local entry = {
		header = ffi.new("REPLAYS_WAVE_HEADER"),
		data = ffi.new("int16_t[?]", samples),
		capacity = samples,
		busy = false,
	}

	headers[#headers + 1] = entry

	return entry
end

function V.reclaim(output)
	local headers = output.headers
	local size = ffi.sizeof("REPLAYS_WAVE_HEADER")

	for i = 1, #headers do
		local entry = headers[i]

		if entry.busy and bit.band(entry.header.flags, V.HEADER_DONE) ~= 0 then
			output.calls.unprepare(output.handle[0], entry.header, size)

			entry.busy = false
			output.pending = output.pending - 1
		end
	end
end

function V.submit(output, entry, samples)
	local header = entry.header
	local calls, handle = output.calls, output.handle[0]
	local size = ffi.sizeof("REPLAYS_WAVE_HEADER")

	header.data = entry.data
	header.length = samples * 2
	header.flags = 0
	header.loops = 0

	if calls.prepare(handle, header, size) ~= 0 then
		return false
	end

	if calls.write(handle, header, size) ~= 0 then
		calls.unprepare(handle, header, size)

		return false
	end

	entry.busy = true
	output.pending = output.pending + 1

	return true
end

function V.volume()
	local slider = Application.user_setting("sound_settings", "options_voip_volume_slider_v2")

	if type(slider) ~= "number" then
		return 1
	end

	if slider <= 0.01 then
		return 0
	end

	return 10 ^ ((math.lerp(25, 75, slider / 100) - V.UNITY_VOLUME) / 20)
end

function V.render(output, source, count, speed, volume, target)
	if speed == 1 and volume == 1 then
		ffi.copy(target, source, count * 2)

		output.position = 0
		output.last = source[count - 1]

		return count
	end

	local floor = math.floor
	local position, last = output.position, output.last
	local n = 0

	while position < count do
		local index = floor(position)
		local before = index == 0 and last or source[index - 1]
		local value = (before + (source[index] - before) * (position - index)) * volume

		if value > 32767 then
			value = 32767
		elseif value < -32768 then
			value = -32768
		end

		target[n] = value
		n = n + 1
		position = position + speed
	end

	output.position = position - count
	output.last = source[count - 1]

	return n
end

function V.lead_in(output)
	local samples = math.floor(RATE * V.LEAD_SECONDS)
	local entry = V.free_header(output, samples)

	ffi.fill(entry.data, samples * 2)

	V.submit(output, entry, samples)
end

function V.unpack(data, from, length)
	local unpacker = V.unpacker

	ffi.copy(unpacker.source, ffi.cast("const char*", data) + from, length)

	return math.floor(V.run_codec(unpacker) / 2)
end

function V.play(account_id, flags, kind, data, from, length, speed)
	if not V.unpacker or type(account_id) ~= "string" then
		return false
	end

	if bit.band(flags, FLAG.STOP) ~= 0 then
		V.ending(account_id)

		return false
	end

	if kind ~= KIND.ADPCM or length ~= PACKED then
		return false
	end

	local output = V.output_of(account_id)

	if not output then
		return false
	end

	V.reclaim(output)

	local count = V.unpack(data, from, length)

	if count == 0 then
		return false
	end

	if output.pending == 0 then
		V.lead_in(output)
	end

	local entry = V.free_header(output, math.ceil(count / speed) + 1)
	local samples = V.render(output, ffi.cast("int16_t*", V.unpacker.target), count, speed, V.volume(), entry.data)

	if samples > 0 then
		V.submit(output, entry, samples)
	end

	output.stopping = false

	V.set_speaking(account_id, true)

	return true
end

function V.ending(account_id)
	local outputs = V.outputs

	for i = 1, #outputs do
		if outputs[i].account_id == account_id then
			outputs[i].stopping = true
		end
	end
end

function V.set_speaking(account_id, on)
	if (V.speaking[account_id] or false) == on then
		return
	end

	V.speaking[account_id] = on or nil

	Managers.event:trigger("chat_manager_participant_update", "replays", {
		account_id = account_id,
		is_speaking = on,
		is_muted_for_me = false,
		is_text_muted_for_me = false,
	})
end

function V.is_player_speaking(player)
	if not player or player.__deleted or next(V.speaking) == nil then
		return false
	end

	local account_id = player:account_id()

	return account_id ~= nil and V.speaking[account_id] == true
end

function V.update_playback(paused)
	local outputs = V.outputs

	if not outputs then
		return
	end

	for i = 1, #outputs do
		local output = outputs[i]

		if output.paused ~= paused then
			output.paused = paused

			if paused then
				output.calls.pause(output.handle[0])
			else
				output.calls.restart(output.handle[0])
			end
		end

		if output.pending > 0 then
			V.reclaim(output)
		end

		if output.pending > 0 then
			output.idle = 0
		elseif output.account_id and V.speaking[output.account_id] then
			output.idle = output.idle + 1

			if output.stopping or output.idle > V.STALE_FRAMES then
				output.stopping = false

				V.set_speaking(output.account_id, false)
			end
		end
	end
end

function V.hush()
	local outputs = V.outputs

	if not outputs then
		return
	end

	for i = 1, #outputs do
		local output = outputs[i]

		output.calls.reset(output.handle[0])

		if output.paused then
			output.calls.restart(output.handle[0])

			output.paused = false
		end

		V.reclaim(output)

		output.position = 0
		output.last = 0
		output.stopping = false

		if output.account_id then
			V.set_speaking(output.account_id, false)
		end
	end
end

function V.release()
	V.stop_recording()
	V.end_playback()
end

return V

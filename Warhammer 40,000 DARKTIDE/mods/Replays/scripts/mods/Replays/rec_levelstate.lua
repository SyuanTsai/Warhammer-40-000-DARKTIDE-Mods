local mod = get_mod("Replays")

local C = mod.rec.const
local R = mod.rec.reader

local LS = {}

local lua_os = Mods and Mods.lua and Mods.lua.os
local clock = lua_os and lua_os.clock or nil

if not clock then
	clock = rawget(_G, "Application") and Application.time_since_launch or function() return 0 end
end

LS.clock = clock
LS.budget = 0.003
LS.settled_s = 5
LS.period = 1 / 30
LS.index = nil
LS.groups = {}
LS.applied = {}
LS.flows = {}
LS.holding = false
LS.play_count = { tick = nil, n = 0 }

LS.transient = {
	rpc_destructible_damage_taken = true,
	rpc_health_station_use = true,
}

LS.destroys = {
	rpc_destructible_last_destruction = "rpc_sync_destructible",
}

LS.fx_follow_ups = {
	"on_particle_link",
	"on_particle_link_pose",
	"on_particle_piece",
	"on_particle_move",
	"on_particle_var",
	"on_particle_material",
	"on_particle_surface",
}
LS.fx_min_life = 0.25
LS.fx_horizon = 120
LS.fx_more_cap = 6

function LS.fx_new()
	return { open_tick = {}, open_at = {}, open_more = {}, spans = {} }
end

LS.fx = LS.fx_new()

function LS.tags_new()
	return { open = {}, spans = {} }
end

LS.tags = LS.tags_new()

LS.sound_proof_s = 20

function LS.snd_new()
	return { open = {}, by_owner = {}, by_pid = {}, by_eid = {}, spans = {}, params = {}, switches = {} }
end

LS.snd = LS.snd_new()

function LS.history_new()
	return { open = {}, spans = {} }
end

LS.history = LS.history_new()

function LS.history_opened(eid, tick)
	local history = LS.history

	if history.open[eid] then
		return
	end

	local span = { from = tick }
	local list = history.spans[eid]

	if not list then
		list = {}
		history.spans[eid] = list
	end

	list[#list + 1] = span
	history.open[eid] = span
end

function LS.history_before(eid, tick, apply)
	local list = LS.history.spans[eid]
	local span = nil

	for i = 1, list and #list or 0 do
		if list[i].from <= tick then
			span = list[i]
		end
	end

	local n = 0

	for i = 1, span and #span or 0, 2 do
		if span[i] >= tick then
			break
		end

		apply(eid, span[i + 1], span[i])

		n = n + 1
	end

	return n
end

LS.stance_lookahead_s = 90
LS.stance_regen_gap_s = 2
LS.stance_regen_max = 300
LS.stance_round = 2

function LS.stance_new()
	return { last = {}, full = {}, open = {}, spans = {} }
end

LS.stances = LS.stance_new()

function LS.stance_full(eid, full)
	local st = LS.stances
	local old = st.full[eid]

	st.full[eid] = full

	if not old or old <= 0 or full <= 0 or old == full then
		return
	end

	local scale = full / old
	local last = st.last[eid]

	if last then
		st.last[eid] = last * scale
	end

	local open = st.open[eid]

	if open then
		open.cd = open.cd * scale

		if open.pending_drop then
			open.pending_drop = open.pending_drop * scale
		end
	end
end

function LS.stance_seen(tick, eid, cd)
	local st = LS.stances
	local before = st.last[eid]

	st.last[eid] = cd

	local open = st.open[eid]

	if open then
		if cd < open.cd - LS.stance_round then
			local pending = open.pending_tick
			local gap = pending and (tick - pending) * LS.period

			if gap and gap <= LS.stance_regen_gap_s then
				local slope = (open.cd - cd) / gap

				if slope <= LS.stance_regen_max then
					local start = math.floor(pending - open.pending_drop / slope / LS.period + 0.5)

					open.to = math.max(open.from + 1, math.min(pending, start))
					st.open[eid] = nil

					return
				end
			end

			open.pending_tick = tick
			open.pending_drop = open.cd - cd
			open.cd = cd
		elseif cd > open.cd + LS.stance_round then
			open.from = tick
			open.cd = cd
			open.pending_tick = nil
		end

		return
	end

	if before and cd > before + LS.stance_round then
		local list = st.spans[eid]

		if not list then
			list = {}
			st.spans[eid] = list
		end

		open = { from = tick, cd = cd }
		list[#list + 1] = open
		st.open[eid] = open
	end
end

function LS.stance_at(eid, tick)
	local list = LS.stances.spans[eid]

	if not list then
		return nil
	end

	for i = #list, 1, -1 do
		local span = list[i]

		if span.from <= tick then
			if span.to == nil then
				local state = LS.index
				local limit = span.from + LS.stance_lookahead_s / LS.period

				if state and not state.done then
					local live = state.live_tick

					state.live_tick = tick

					while span.to == nil and not state.done and state.tick < limit do
						LS.step(state)
					end

					state.live_tick = live
				end
			end

			if span.to ~= nil and tick < span.to then
				return span.from, span.to
			end

			return nil
		end
	end

	return nil
end

function LS.sound_seen(state, name, flags, eid, x, y, z, playing_id, source_key)
	local play = mod.rec.playback

	if type(name) ~= "string" or not play then
		return
	end

	local kind, base = play.sound_name(name)

	if kind ~= "stop" and not (kind == "play" and play.name_loops(base)) then
		return
	end

	local snd = LS.snd
	local _, key = play.sound_key(name, eid, source_key, x, y, z)
	local owner = play.owner_token(base, eid)

	if kind == "stop" then
		LS.sound_closed(state, snd.open[key] and key or snd.by_owner[owner])

		return
	end

	snd.open[key] = { key, state.tick, state.frame_at, eid or false, playing_id or 0, nil }
	snd.by_owner[owner] = key

	if playing_id and playing_id ~= 0 then
		snd.by_pid[playing_id] = key
	end

	if eid and eid ~= C.INVALID_ID then
		local keys = snd.by_eid[eid]

		if not keys then
			keys = {}
			snd.by_eid[eid] = keys
		end

		keys[key] = true
	end
end

function LS.dressing_seen(by_key, state, key, name, value)
	local names = by_key[key]

	if not names then
		names = {}
		by_key[key] = names
	end

	local list = names[name]
	local stretch = state.key_tick or -1

	if not list then
		names[name] = { stretch, value }

		return
	end

	local n = #list

	if list[n - 1] == stretch then
		list[n] = value
	else
		list[n + 1] = stretch
		list[n + 2] = value
	end
end

function LS.dressing_before(by_key, key_tick, target, apply)
	for key, names in pairs(by_key) do
		for name, list in pairs(names) do
			for i = #list - 1, 1, -2 do
				if list[i] < key_tick then
					apply(target, key, name, list[i + 1])

					break
				end
			end
		end
	end
end

function LS.sound_closed(state, key)
	local snd = LS.snd
	local open = key and snd.open[key]

	if not open then
		return
	end

	local spans = snd.spans

	snd.open[key] = nil
	open[6] = state.tick
	spans[#spans + 1] = open
end

function LS.sound_stopped(state, playing_id)
	local snd = LS.snd
	local key = snd.by_pid[playing_id]

	if not key then
		return
	end

	snd.by_pid[playing_id] = nil

	local open = snd.open[key]

	if open and open[5] == playing_id then
		LS.sound_closed(state, key)
	end
end

function LS.sounds_gone(eid)
	local snd = LS.snd
	local keys = snd.by_eid[eid]

	if not keys then
		return
	end

	local open = snd.open

	snd.by_eid[eid] = nil

	for key in pairs(keys) do
		if open[key] and open[key][4] == eid then
			open[key] = nil
		end
	end
end

function LS.sounds_running(target_tick)
	local state = LS.index

	if state then
		LS.read_until(state.sounds, target_tick + math.floor(LS.sound_proof_s / LS.period))
	end

	local spans = LS.snd.spans
	local wanted, frames, seen = {}, {}, {}

	for i = 1, #spans do
		local span = spans[i]

		if span[2] <= target_tick and target_tick < span[6] then
			wanted[span[1]] = span[2]

			if not seen[span[3]] then
				seen[span[3]] = true
				frames[#frames + 1] = span[3]
			end
		end
	end

	table.sort(frames)

	return frames, wanted
end

function LS.tag_seen(tick, tag_id, added, template, tagger, target, x, y, z)
	local tags = LS.tags
	local open = tags.open[tag_id]

	if open then
		tags.open[tag_id] = nil
		open.ends = tick
		tags.spans[#tags.spans + 1] = open
	end

	if added then
		tags.open[tag_id] = { id = tag_id, born = tick, ends = math.huge, template = template, tagger = tagger, target = target, x = x, y = y, z = z }
	end
end

function LS.tags_running(target_tick)
	LS.build_until(target_tick)

	local tags = LS.tags
	local out = {}

	for i = 1, #tags.spans do
		local span = tags.spans[i]

		if span.born <= target_tick and target_tick < span.ends then
			out[#out + 1] = span
		end
	end

	for _, span in pairs(tags.open) do
		if span.born <= target_tick then
			out[#out + 1] = span
		end
	end

	table.sort(out, function(a, b)
		if a.born ~= b.born then
			return a.born < b.born
		end

		return a.id < b.id
	end)

	return out
end

function LS.fx_born(state, pid)
	local fx = LS.fx

	fx.open_tick[pid] = state.tick
	fx.open_at[pid] = state.frame_at
	fx.open_more[pid] = nil
end

function LS.fx_touched(state, pid)
	local fx = LS.fx
	local at = state.frame_at

	if not fx.open_tick[pid] or fx.open_at[pid] == at then
		return
	end

	local more = fx.open_more[pid]

	if not more then
		more = {}
		fx.open_more[pid] = more
	end

	local n = #more

	if n >= LS.fx_more_cap or more[n] == at then
		return
	end

	more[n + 1] = at
end

function LS.fx_stopped(state, pid)
	local fx = LS.fx
	local born = fx.open_tick[pid]

	if not born then
		return
	end

	local at, more = fx.open_at[pid], fx.open_more[pid]

	fx.open_tick[pid] = nil
	fx.open_at[pid] = nil
	fx.open_more[pid] = nil

	if not at or (state.tick - born) * LS.period < LS.fx_min_life then
		return
	end

	local spans = fx.spans

	spans[#spans + 1] = { pid, born, state.tick, at, more or false }
end

function LS.chat_until(target_tick)
	LS.build_until(target_tick)

	local chat = LS.chat
	local count = #chat

	while count > 0 and chat[count].tick > target_tick do
		count = count - 1
	end

	return chat, count
end

function LS.fx_running(target_tick)
	LS.build_until(target_tick + math.ceil(LS.fx_horizon / LS.period))

	local spans = LS.fx.spans
	local wanted, frames, seen, count = {}, {}, {}, 0

	for i = 1, #spans do
		local span = spans[i]

		if span[2] <= target_tick and target_tick < span[3] then
			wanted[span[1]] = span[2]
			count = count + 1

			if not seen[span[4]] then
				seen[span[4]] = true
				frames[#frames + 1] = span[4]
			end

			local more = span[5]

			for k = 1, more and #more or 0 do
				if not seen[more[k]] then
					seen[more[k]] = true
					frames[#frames + 1] = more[k]
				end
			end
		end
	end

	table.sort(frames)

	return frames, wanted, count
end

LS.transient_events = {
	on_hit = true,
	create_particle = true,
}

LS.stories = {
	rpc_flow_state_story_played = "played",
	rpc_flow_state_story_stopped = "stopped",
}

LS.platform_msgs = {
	rpc_moveable_platform_set_direction = true,
}

LS.platform_baseline = {}
LS.platform_stories = {}
LS.anim_baseline = {}
LS.pose_baseline = {}
LS.door_baseline = {}
LS.state_baseline = {}
LS.story_holds = {}
LS.frame = 0
LS.anims = nil
LS.anim_scan_chunk = 2048
LS.anim_checks = 4
LS.anim_scratch = {}
LS.anim_keys = {}
LS.anim_holds = {}
LS.hold_list = {}
LS.hold_next = 1
LS.hold_checks = 4
LS.hold_delay = 1.5
LS.hold_window = 6
LS.hold_busy = 20
LS.hold_until = nil
LS.refire_seq = -1

LS.baseline_readers = {
	rpc_set_corruptor_eye_active = { arg = 2, field = "_eye_is_active", default = false },
	rpc_set_corruptor_eye_hidden = { arg = 2, field = "_eye_is_hidden", default = false },
	rpc_luggable_socket_set_visibility = { arg = 3, field = "_visible", default = false, level_arg = 2 },
	rpc_chest_set_state = { arg = 2, field = "_current_state", lookup = "chest_states" },
	rpc_light_controller_set_enabled = { arg = 2, field = "_enabled", default = false },
	rpc_set_animation_target = { arg = 2, field = "_animation_target", default = 0, same_arg = 4 },
	rpc_health_station_sync_charges = { arg = 2, field = "_charge_amount", default = 0 },
	rpc_moveable_platform_set_story = { arg = 2, field = "_story_name" },
	rpc_event_synchronizer_demolition_target_override = { arg = 2, field = "_override_objective_markers", present = true },
	rpc_prop_anim_set_variable = { arg = 4, variable = 3, level_arg = 2 },
	rpc_prop_anim_event_variable_float = { arg = 5, variable = 4, level_arg = 2 },
}

LS.restorable_interacts = {}
LS.interact_fields = {}

for name, field in pairs({ SET_ACTIVE = "_active", SET_MISSING = false, ELECTRIFIED = "_is_electrified" }) do
	local kind = C.INTERACT_OP and C.INTERACT_OP[name]

	if kind then
		LS.restorable_interacts[kind] = true
		LS.interact_fields[kind] = field
	end
end

LS.spec_index = {}

for index, spec in ipairs(C.LEVEL_MSG) do
	LS.spec_index[spec[2]] = index
end

function LS.class_of(index)
	local spec = C.LEVEL_MSG[index]

	if not spec then
		return nil
	end

	if spec.minigame then
		return "minigame"
	end

	if LS.transient[spec[2]] then
		return "transient"
	end

	if LS.stories[spec[2]] then
		return "story"
	end

	if LS.platform_msgs[spec[2]] then
		return "platform"
	end

	if spec[3] == "networked_timer_system" then
		return "timer"
	end

	if spec[3] == "decoder_device_system" then
		return "decoder"
	end

	return "state"
end

LS.grouped = {
	state = true,
	story = true,
	timer = true,
	decoder = true,
	platform = true,
}

function LS.msg_group(index, args)
	local class = LS.class_of(index)

	if not LS.grouped[class] then
		return nil
	end

	local spec = C.LEVEL_MSG[index]
	local name = spec[2]

	if class == "story" then
		return "story|" .. tostring(args[1]), "story", class
	end

	if class == "platform" then
		return "platform|" .. tostring(args[1]), index, class
	end

	if class == "timer" or class == "decoder" then
		return class .. "|" .. tostring(args[1]), index, class
	end

	local system = spec[3]
	local unit = tostring(args[spec.unit_arg or 1])

	if system == "component" then
		return "component|" .. unit .. "|" .. tostring(args[3]), index .. "|" .. tostring(args[4]), class
	elseif system == "flow_state" then
		return "flow|" .. unit .. "|" .. tostring(args[2]) .. "|" .. tostring(args[5]), index, class
	elseif name == "rpc_prop_anim_set_variable" then
		return "prop_var|" .. unit .. "|" .. tostring(args[3]), index, class
	elseif name == "rpc_prop_anim_event_variable_float" then
		return "prop_var|" .. unit .. "|" .. tostring(args[4]), index, class
	end

	if LS.destroys[name] then
		return system .. "|" .. unit, LS.spec_index[LS.destroys[name]], class
	end

	return system .. "|" .. unit, index, class
end

function LS.door_group(level_index)
	return "door|" .. tostring(level_index), "door", "door"
end

function LS.interact_group(kind, unit_id, is_level_unit)
	if not is_level_unit or not LS.restorable_interacts[kind] then
		return nil
	end

	return "interact|" .. tostring(unit_id), kind, "interact"
end

function LS.anim_group(level_index, event_index)
	return "anim|" .. tostring(level_index), event_index or "anim", "anim"
end

function LS.simple_group(level_index, eid, flags)
	if eid ~= nil and eid ~= C.INVALID_ID or level_index == nil or level_index == 0xFFFFFFFF or bit.band(flags or 0, C.SIMPLE_ANIM_FLAG.RESTATE) ~= 0 then
		return nil
	end

	return "simple|" .. tostring(level_index), "simple", "simple"
end

function LS.count_next(counter, tick)
	if counter.tick ~= tick then
		counter.tick = tick
		counter.n = 0
	end

	counter.n = counter.n + 1

	return (tick or 0) * 65536 + counter.n
end

function LS.next_seq(tick)
	return LS.count_next(LS.play_count, tick)
end

function LS.ready()
	return LS.index ~= nil
end

function LS.holds(index)
	local class = LS.class_of(index)
	local spec = C.LEVEL_MSG[index]

	if class == "transient" or (spec and LS.destroys[spec[2]]) then
		return true
	end

	return LS.holding and LS.index ~= nil and class ~= "minigame"
end

function LS.holds_other()
	return LS.holding and LS.index ~= nil
end

function LS.note(group, seq)
	if group then
		LS.applied[group] = seq
	end
end

function LS.note_msg(index, args, seq)
	LS.note(LS.msg_group(index, args), seq)
end

function LS.add(tick, seq, group, rkey, class, kind, args, n)
	if not group then
		return
	end

	local entry = LS.groups[group]

	if not entry then
		entry = { key = group, class = class, records = {} }
		LS.groups[group] = entry
	end

	local records = entry.records

	records[#records + 1] = { seq = seq, tick = tick, rkey = rkey, kind = kind, args = args, n = n }
end

function LS.event_group(kind, args)
	if kind == "door" then
		return LS.door_group(args[1])
	elseif kind == "interact" then
		return LS.interact_group(args[1], args[2], true)
	elseif kind == "anim" then
		return LS.anim_group(args[1], args[2])
	elseif kind == "anim_state" then
		local group, _, class = LS.anim_group(args[1])

		return group, "state", class
	elseif kind == "simple" then
		return LS.simple_group(args[1], nil, args[5])
	end

	return LS.msg_group(kind, args)
end

function LS.level_event(state, kind, args, n)
	local tick = state.tick
	local event = { kind = kind, args = args, n = n, tick = tick, seq = LS.count_next(state.counter, tick) }
	local waiting = state.waiting

	if waiting then
		waiting[#waiting + 1] = event
	else
		LS.file_event(event)
		LS.remember_event(state, event)
	end
end

function LS.file_event(event)
	local kind, args = event.kind, event.args
	local group, rkey, class = LS.event_group(kind, args)

	LS.add(event.tick, event.seq, group, rkey, class, kind, args, event.n)
end

function LS.remember_event(state, event)
	if not LS.ahead(state, event.tick) then
		return
	end

	local kind, args = event.kind, event.args

	if type(kind) == "number" then
		LS.remember_state(kind, args)
	elseif kind == "interact" then
		local extension = LS.interactee(args[2])

		if extension then
			LS.remember_interact(args[1], args[2], true, extension)
		end
	elseif kind ~= "simple" and not LS.anim_baseline[args[1]] then
		LS.remember_anim(args[1], mod.rec.world.level_unit(args[1]))
	end
end

function LS.remap_event(event, remap)
	local kind, args = event.kind, event.args

	if type(kind) == "number" then
		R.remap_args(kind, args, remap)
	elseif kind == "interact" then
		args[2] = remap(args[2])
	else
		args[1] = remap(args[1])
	end
end

function LS.file_waiting(state)
	local at = state.filed + 1
	local event = state.waiting[at]

	if not event then
		state.unseen = state.waiting
		state.seen = 0
		state.waiting = nil

		if state.reader then
			state.reader.level_remap = state.remap
		end

		return
	end

	state.filed = at

	if state.remap then
		LS.remap_event(event, state.remap)
	end

	LS.file_event(event)
end

function LS.remember_unseen(state)
	local at = state.seen + 1
	local event = state.unseen[at]

	if not event then
		state.unseen = nil

		return
	end

	state.unseen[at] = false
	state.seen = at

	LS.remember_event(state, event)
end

function LS.index_sink(index_state)
	local sink = setmetatable({}, { __index = function() return LS.noop end })

	function sink.on_level_msg(_, index, args, n)
		if LS.grouped[LS.class_of(index)] then
			LS.level_event(index_state, index, args, n)
		else
			LS.count_next(index_state.counter, index_state.tick)
		end
	end

	function sink.on_tag(_, tag_id, added, template, tagger, target, x, y, z)
		LS.tag_seen(index_state.tick, tag_id, added, template, tagger, target, x, y, z)
	end

	function sink.on_door(_, level_index, state_id)
		LS.level_event(index_state, "door", { level_index, state_id }, 2)
	end

	function sink.on_interact(_, kind, unit_id, is_level_unit, value)
		if is_level_unit and LS.restorable_interacts[kind] then
			LS.level_event(index_state, "interact", { kind, unit_id, value }, 3)
		else
			LS.count_next(index_state.counter, index_state.tick)
		end
	end

	function sink.on_level_anim_state(_, level_index, state)
		if LS.pose_restore_allowed then
			LS.level_event(index_state, "anim_state", { level_index, state }, 2)
		end
	end

	function sink.on_level_anim(_, level_index, event_index, name)
		LS.level_event(index_state, "anim", { level_index, event_index, name }, 3)
	end

	function sink.on_simple_anim(_, level_index, eid, from, to, speed, flags, identity)
		if LS.simple_group(level_index, eid, flags) then
			LS.level_event(index_state, "simple", { level_index, from, to, speed, flags, identity }, 6)
		else
			LS.count_next(index_state.counter, index_state.tick)
		end
	end

	function sink.on_particle(_, pid)
		LS.fx_born(index_state, pid)
	end

	function sink.on_sound_param(_, key, name, value)
		if key ~= 0 and type(name) == "string" and value == value then
			LS.dressing_seen(LS.snd.params, index_state, key, name, value)
		end
	end

	function sink.on_sound_switch(_, key, group, value)
		if key ~= 0 and type(group) == "string" and type(value) == "string" then
			LS.dressing_seen(LS.snd.switches, index_state, key, group, value)
		end
	end

	if not LS.pose_restore_allowed then
		function sink.on_despawn(_, eid)
			LS.history.open[eid] = nil
		end

		function sink.on_spawn(_, eid, etype)
			if etype == C.ETYPE.MINION then
				LS.history_opened(eid, index_state.tick)
			end
		end

		function sink.on_anim_event(_, eid, index, is_first_person, name)
			local span = not is_first_person and LS.history.open[eid]

			if span then
				span[#span + 1] = index_state.tick
				span[#span + 1] = name or index
			end
		end
	end

	function sink.on_game_event(_, kind, eid, full)
		if kind == C.GEV.ABILITY_FULL then
			LS.stance_full(eid, full)
		end
	end

	function sink.on_player_hud(_, eid, _, _, _, _, _, ability_cd)
		LS.stance_seen(index_state.tick, eid, ability_cd)
	end

	function sink.on_particle_stop(_, pid)
		LS.fx_stopped(index_state, pid)
	end

	function sink.on_level_flow(_, level_id, name)
		if name then
			LS.flows[#LS.flows + 1] = { index_state.tick, level_id, name }
		end
	end

	function sink.on_chat(_, sender, text, tag, shown)
		LS.chat[#LS.chat + 1] = { tick = index_state.tick, sender = sender, text = text, tag = tag, shown = shown }
	end

	local function touched(_, pid)
		LS.fx_touched(index_state, pid)
	end

	for i = 1, #LS.fx_follow_ups do
		sink[LS.fx_follow_ups[i]] = touched
	end

	return sink
end

function LS.sound_job(reader)
	local job = { reader = R.cursor(reader, reader.stream_offset), tick = -1, done = false }
	local sink = setmetatable({}, { __index = function() return LS.noop end })

	function sink.on_sound(_, name, flags, eid, x, y, z, playing_id, source_key)
		LS.sound_seen(job, name, flags, eid, x, y, z, playing_id, source_key)
	end

	function sink.on_sound_stop(_, playing_id)
		LS.sound_stopped(job, playing_id)
	end

	function sink.on_despawn(_, eid)
		LS.sounds_gone(eid)
	end

	job.sink = sink
	job.skip = R.unheard(reader, sink)

	return job
end

function LS.noop() end

function LS.ahead(state, tick)
	local live = state.live_tick

	return live ~= nil and live >= 0 and tick > live
end

function LS.interactee(unit_id)
	local play = mod.rec.playback
	local system = play and play.interactee_system()
	local unit = system and mod.rec.world.level_unit(unit_id)

	return unit and system._unit_to_extension_map[unit] or nil
end

function LS.begin(path, period, before_level)
	LS.reset()

	if type(path) ~= "string" then
		return false
	end

	local reader = R.open(path)

	if not reader then
		return false
	end

	reader.ending_tick = R.ending_tick(reader)

	R.seek_offset(reader, reader.stream_offset)

	local state = { reader = reader, tick = -1, done = false, counter = { tick = nil, n = 0 } }

	if before_level then
		state.waiting = {}
		state.filed = 0
	else
		reader.level_remap = mod.rec.world.level_remap
	end

	state.sink = LS.index_sink(state)
	state.skip = R.unheard(reader, state.sink)
	state.sounds = LS.sound_job(reader)

	LS.index = state
	LS.period = period or LS.period
	LS.anims = { scan_at = 1, list = {}, next = 1, base = {}, poses = {}, last = {}, changes = {}, skip = {}, tick = nil, jump_left = 0 }

	return true
end

function LS.enter_level()
	local state = LS.index

	if state and state.waiting then
		state.level = true
		state.remap = mod.rec.world.level_remap
	end
end

function LS.reset()
	local state = LS.index

	if state and state.reader then
		R.close(state.reader)
	end

	LS.index = nil
	LS.groups = {}
	LS.applied = {}
	LS.flows = {}
	LS.chat = {}
	LS.fx = LS.fx_new()
	LS.tags = LS.tags_new()
	LS.snd = LS.snd_new()
	LS.stances = LS.stance_new()
	LS.history = LS.history_new()
	LS.holding = false
	LS.play_count = { tick = nil, n = 0 }
	LS.platform_baseline = {}
	LS.platform_stories = {}
	LS.anim_baseline = {}
	LS.pose_baseline = {}
	LS.door_baseline = {}
	LS.state_baseline = {}
	LS.story_holds = {}
	LS.anims = nil
	LS.anim_holds = {}
	LS.hold_list = {}
	LS.hold_next = 1
	LS.hold_until = nil
end

function LS.finish_index(state)
	state.done = true

	if LS.index == state then
		for _, span in pairs(LS.stances.open) do
			span.to = span.pending_tick or state.tick + 1
		end

		LS.stances.open = {}
		LS.fx.open_tick = {}
		LS.fx.open_at = {}
		LS.fx.open_more = {}
	end

	if state.reader then
		R.close(state.reader)
	end

	state.reader = nil
end

function LS.step(state)
	state.frame_at = R.tell(state.reader)

	local tick, is_key, w, frame_end = R.next_frame(state.reader)

	if not tick then
		LS.finish_index(state)

		return false
	end

	state.tick = tick

	if is_key then
		state.key_tick = tick
	end

	R.dispatch(state.reader, w, frame_end, state.sink, state.skip)

	return true
end

function LS.begin_catch_up()
	LS.holding = true
	LS.play_count = { tick = nil, n = 0 }
end

function LS.end_catch_up()
	LS.holding = false
end

function LS.build_until(tick)
	local state = LS.index

	if not state then
		return false
	end

	while state.waiting and state.level do
		LS.file_waiting(state)
	end

	return LS.read_until(state, tick)
end

function LS.read_until(state, tick)
	while not state.done and state.tick < tick do
		LS.step(state)
	end

	return state.done or state.tick >= tick
end

function LS.prepare(budget)
	local state = LS.index

	if not state or state.done then
		return false
	end

	local stop_at = clock() + budget

	repeat
		if not LS.step(state) then
			break
		end
	until clock() >= stop_at

	return true
end

function LS.work(state)
	if state.waiting then
		LS.file_waiting(state)

		return true
	end

	if state.unseen and state.settled_at and clock() >= state.settled_at then
		LS.remember_unseen(state)

		return true
	end

	if not state.done then
		LS.step(state)

		return true
	end

	local sounds = state.sounds

	if sounds.done or not mod.rec.playback.sound_banks_ready() then
		return false
	end

	return LS.step(sounds)
end

function LS.update(live_tick)
	LS.frame = LS.frame + 1

	LS.release_stories()
	LS.watch_anims(live_tick)
	LS.check_holds(live_tick)

	local state = LS.index

	if not state or state.done and not state.waiting and not state.unseen and state.sounds.done then
		return
	end

	local stop_at = clock() + LS.budget

	state.live_tick = live_tick

	if live_tick >= 0 and not state.settled_at then
		state.settled_at = clock() + LS.settled_s
	end

	repeat
		if not LS.work(state) then
			break
		end
	until clock() >= stop_at

	state.live_tick = nil
end

function LS.copy(args, n)
	local copy = {}

	for i = 1, n do
		copy[i] = args[i]
	end

	return copy
end

function LS.story_time(start, elapsed)
	local time = (type(start) == "number" and start or 0) + math.max(elapsed, 0)
	local max = require("scripts/network_lookup/network_constants").story_time.max

	if time > max then
		time = max
	end

	return time
end

function LS.stop_story(story_id, time)
	local world = mod.rec.world

	world.keep_units = true

	LS.apply_msg(LS.spec_index.rpc_flow_state_story_stopped, { story_id, time }, 2)

	world.keep_units = false
end

function LS.play_story(story_id, time)
	LS.stop_story(story_id, time)

	return LS.apply_msg(LS.spec_index.rpc_flow_state_story_played, { story_id, time }, 2)
end

function LS.hold_story(story_id, time, key, seq)
	LS.story_holds[story_id] = { time = time, key = key, seq = seq, frame = LS.frame }

	return LS.play_story(story_id, time)
end

function LS.release_stories()
	for story_id, hold in pairs(LS.story_holds) do
		if LS.frame - hold.frame >= 2 then
			if LS.applied[hold.key] == hold.seq then
				LS.stop_story(story_id, hold.time)
			end

			LS.story_holds[story_id] = nil
		end
	end
end

function LS.timer_extension(unit_id)
	local world = mod.rec.world
	local unit = world and world.level_unit(unit_id)

	if not unit then
		return nil
	end

	return ScriptUnit.has_extension(unit, "networked_timer_system")
end

function LS.timer_state(records, last, target_tick, extension)
	local max = rawget(extension, "_max_speed_modifier") or 1
	local reset = rawget(extension, "_reset_speed_modifier_on_state_change") ~= false
	local duration = rawget(extension, "_duration") or 0
	local s = { active = false, counting = false, total = 0, speed = 1, duration = nil }
	local last_time = nil
	local period = LS.period

	local function advance(time)
		if last_time and s.active and s.counting and s.total < duration then
			s.total = math.min(s.total + (time - last_time) * s.speed, duration)
		end

		last_time = time
	end

	for i = 1, last do
		local record = records[i]
		local spec = C.LEVEL_MSG[record.kind]
		local name = spec and spec[2]
		local args = record.args

		advance(record.tick * period)

		if name == "rpc_networked_timer_sync_state" then
			s.active = args[2] == true
			s.counting = args[3] == true
			s.total = type(args[4]) == "number" and args[4] or 0
			s.speed = max * math.min(math.max(type(args[5]) == "number" and args[5] or 0, 0), 1)
		elseif name == "rpc_networked_timer_start" then
			s.active, s.counting = true, true

			if reset then
				s.speed = 1
			end
		elseif name == "rpc_networked_timer_pause" then
			s.counting = false

			if reset then
				s.speed = 1
			end
		elseif name == "rpc_networked_timer_stop" then
			s.active, s.counting, s.total = false, false, 0

			if reset then
				s.speed = 1
			end
		elseif name == "rpc_networked_timer_finished" then
			s.active, s.counting, s.total = false, false, 0
		elseif name == "rpc_networked_timer_fast_forward" then
			s.speed = math.min(math.max(s.speed, 1) + 1, max)
		elseif name == "rpc_networked_timer_set_speed_modifier" then
			s.speed = max * math.min(math.max(type(args[2]) == "number" and args[2] or 0, 0), 1)
		elseif name == "rpc_networked_timer_set_duration" and type(args[2]) == "number" then
			duration = args[2]
			s.duration = args[2]
		end
	end

	advance(target_tick * period)

	s.normalized = max > 0 and s.speed / max or 0

	return s
end

function LS.apply_msg(index, args, n)
	local world = mod.rec.world

	if not world then
		return false
	end

	LS.remember_state(index, args)

	return world.on_level_msg(index, args, n) == true
end

function LS.apply_timer(group, last, target_tick)
	local records = group.records
	local unit_id = records[last].args[1]
	local extension = LS.timer_extension(unit_id)

	if not extension then
		return false
	end

	local s = LS.timer_state(records, last, target_tick, extension)

	if s.duration then
		LS.apply_msg(LS.spec_index.rpc_networked_timer_set_duration, { unit_id, s.duration }, 2)
	end

	return LS.apply_msg(LS.spec_index.rpc_networked_timer_sync_state, { unit_id, s.active, s.counting, s.total, s.normalized }, 5)
end

function LS.decoder_state(records, last)
	local s = { enabled = false, placed = false, started = false, interrupted = false, finished = false }

	for i = 1, last do
		local spec = C.LEVEL_MSG[records[i].kind]
		local name = spec and spec[2]
		local args = records[i].args

		if name == "rpc_decoder_device_hot_join" then
			s.enabled, s.placed, s.started, s.interrupted, s.finished = args[2] == true, args[3] == true, args[4] == true, args[5] == true, args[6] == true
		elseif name == "rpc_decoder_device_enable_unit" then
			s.enabled = true
		elseif name == "rpc_decoder_device_place_unit" then
			s.placed = true
		elseif name == "rpc_decoder_device_start_decode" then
			s.started, s.interrupted = true, false
		elseif name == "rpc_decoder_device_decode_interrupt" then
			s.interrupted = true
		elseif name == "rpc_decoder_device_finished" then
			s.finished = true
		end
	end

	return s
end

function LS.apply_decoder(group, last)
	local unit_id = group.records[last].args[1]
	local s = LS.decoder_state(group.records, last)
	local ok = LS.apply_msg(LS.spec_index.rpc_decoder_device_hot_join, { unit_id, s.enabled, s.placed, s.started, s.interrupted, s.finished }, 6)

	if s.finished then
		LS.apply_msg(LS.spec_index.rpc_decoder_device_finished, { unit_id }, 1)
	end

	return ok
end

function LS.timer_running(group, last, target_tick)
	local extension = LS.timer_extension(group.records[last].args[1])

	if not extension then
		return false
	end

	local s = LS.timer_state(group.records, last, target_tick, extension)

	return s.active and s.counting
end

function LS.event_name(event_id)
	return require("scripts/utilities/component").event_lookup[event_id]
end

function LS.apply_break(index, args, seconds)
	local ok = LS.apply_msg(index, args, 5)

	if ok and args[3] == 0 then
		mod.rec.world.age_break(args[1], seconds)
	end

	return ok
end

function LS.apply_record(record, target_tick)
	local kind = record.kind
	local play = mod.rec.playback

	if kind == "door" then
		return play and play.apply_door(record.args[1], record.args[2], false) or false
	elseif kind == "interact" then
		return play and play.apply_interact(record.args[1], record.args[2], true, record.args[3]) or false
	elseif kind == "anim" then
		return play and play.apply_level_anim(record.args[1], record.args[2], record.args[3]) or false
	elseif kind == "simple" then
		local a = record.args

		return play and play.apply_simple_anim(a[1], a[2], a[3], a[4], a[5], a[6], (target_tick - record.tick) * LS.period) or false
	end

	local spec = C.LEVEL_MSG[kind]

	if not spec then
		return false
	end

	local name = spec[2]
	local args = LS.copy(record.args, record.n)

	if spec[3] == "component" and LS.transient_events[LS.event_name(args[4]) or ""] then
		return false
	end

	if LS.destroys[name] then
		local world = mod.rec.world
		local visible = true

		if world and world.destructible_visible then
			visible = world.destructible_visible(args[1]) ~= false
		end

		return LS.apply_break(LS.spec_index[LS.destroys[name]], { args[1], args[2], 0, visible, true }, (target_tick - record.tick) * LS.period)
	end

	if spec[3] == "flow_state" and not LS.stories[name] then
		args[4] = true
	elseif name == "rpc_sync_destructible" then
		args[5] = true

		return LS.apply_break(kind, args, (target_tick - record.tick) * LS.period)
	elseif name == "rpc_flow_state_story_played" then
		return LS.play_story(args[1], LS.story_time(args[2], (target_tick - record.tick) * LS.period))
	elseif name == "rpc_flow_state_story_stopped" then
		return LS.hold_story(args[1], args[2], (LS.msg_group(kind, args)), record.seq)
	elseif name == "rpc_set_animation_target" and type(args[2]) == "number" then
		args[4] = args[2]

		return LS.apply_msg(kind, args, math.max(record.n or 0, 4))
	end

	return LS.apply_msg(kind, args, record.n)
end

function LS.platform_story(unit_id)
	local unit = mod.rec.world.level_unit(unit_id)
	local extension = unit and ScriptUnit.has_extension(unit, "moveable_platform_system")

	if not extension then
		return nil
	end

	local manager = Managers.state.network_story
	local name, level = rawget(extension, "_story_name"), rawget(extension, "_level")
	local stories = rawget(manager, "_levels")[level]
	local story = stories and stories[name]

	if not story then
		return nil
	end

	local p = LS.platform_stories[unit_id]

	if not p then
		p = {}
		LS.platform_stories[unit_id] = p
	end

	p.extension = extension
	p.manager = manager
	p.story = story
	p.name = name
	p.level = level
	p.storyteller = rawget(manager, "_storyteller")

	return p
end

function LS.read_platform(p)
	local states = p.manager.NETWORK_STORY_STATES
	local time = 0

	if p.story.state ~= states.not_created then
		time = p.storyteller:time(p.story.id)
	end

	return {
		time = time,
		speed = p.story.speed or 0,
		state = p.story.state,
		direction = rawget(p.extension, "_story_direction"),
	}
end

function LS.set_platform(p, time, speed, state, direction)
	local manager = p.manager
	local states = manager.NETWORK_STORY_STATES

	if state == states.not_created then
		return false
	end

	if p.story.state == states.not_created then
		manager:_create_story(p.name, p.level)
	end

	local story = p.story

	p.storyteller:set_time(story.id, time)
	p.storyteller:set_speed(story.id, speed)

	story.speed = speed

	manager:_change_state(story, state)

	local extension = p.extension
	local before = rawget(extension, "_story_direction")

	extension._story_direction = direction

	if before ~= direction and before ~= "none" and before ~= nil then
		local unit = rawget(extension, "_unit")

		extension._play_end_sound = false

		if unit and Unit.alive(unit) then
			Unit.flow_event(unit, "lua_moveable_platform_end_move")
		end
	end

	return true
end

function LS.show_platform_parts(p)
	local unit = rawget(p.extension, "_unit")

	if not unit or not Unit.alive(unit) then
		return 0
	end

	local shown = 0

	for i = 1, Unit.data_table_size(unit, "attached_items") or 0 do
		local part = Unit.get_data(unit, "attached_items", i)

		if part and Unit.alive(part) then
			Unit.set_unit_visibility(part, true)

			shown = shown + 1
		end
	end

	return shown
end

LS.platform_direction = { "none", "forward", "backward" }

function LS.platform_at(group, last, target_tick, length, speed_forward, speed_backward)
	local move = nil

	for i = last or 0, 1, -1 do
		local direction = LS.platform_direction[group.records[i].args[2]]

		if direction == "forward" or direction == "backward" then
			move = group.records[i]

			break
		end
	end

	if not move then
		return nil
	end

	local elapsed = math.max(0, (target_tick - move.tick) * LS.period)

	if LS.platform_direction[move.args[2]] == "forward" then
		local time = elapsed * speed_forward

		if time >= length then
			return length, 0, "pause_at_end", "none"
		end

		return time, speed_forward, "playing", "forward"
	end

	local time = length - elapsed * speed_backward

	if time <= 0 then
		return 0, 0, "pause_at_start", "none"
	end

	return time, -speed_backward, "playing", "backward"
end

function LS.apply_platform(group, last, target_tick)
	local records = group.records
	local unit_id = records[1] and records[1].args[1]
	local p = unit_id and LS.platform_story(unit_id)

	if not p then
		return false
	end

	LS.remember_platform(unit_id)

	local baseline = LS.platform_baseline[unit_id]
	local length = p.manager:get_story_length(p.name, p.level)
	local speed_forward = rawget(p.extension, "_story_speed_forward") or 1
	local speed_backward = rawget(p.extension, "_story_speed_backward") or 1
	local time, speed, state, direction = LS.platform_at(group, last, target_tick, length, speed_forward, speed_backward)

	if not time then
		return LS.set_platform(p, baseline.time, baseline.speed, baseline.state, baseline.direction)
	end

	LS.show_platform_parts(p)

	return LS.set_platform(p, time, speed, state, direction)
end

function LS.remember_anim(level_index, unit)
	if LS.anim_baseline[level_index] or not unit or not Unit.alive(unit) or not Unit.has_animation_state_machine(unit) then
		return false
	end

	local state = Unit.animation_get_state(unit)

	if #state == 0 then
		return false
	end

	local copy = {}

	for i = 1, #state do
		copy[i] = state[i]
	end

	LS.anim_baseline[level_index] = copy
	LS.pose_baseline[level_index] = LS.read_poses(unit)

	return true
end

function LS.remember_door(level_index, state)
	if LS.door_baseline[level_index] == nil and type(state) == "string" and state ~= "none" then
		LS.door_baseline[level_index] = state
	end
end

function LS.revert_door(level_index)
	local state = LS.door_baseline[level_index]
	local state_id = state and NetworkLookup.door_states[state]
	local play = mod.rec.playback

	if not state_id or not play then
		return false
	end

	return play.apply_door(level_index, state_id, false)
end

function LS.snap_door(level_index)
	local play = mod.rec.playback

	if not play then
		return false
	end

	LS.rewind_anim(level_index)

	return play.snap_door(level_index)
end

function LS.read_poses(unit)
	local poses = {}

	for i = 2, Unit.num_scene_graph_items(unit) do
		poses[i - 1] = Matrix4x4Box(Unit.local_pose(unit, i))
	end

	return poses
end

function LS.set_poses(unit, poses)
	for i = 1, #poses do
		Unit.set_local_pose(unit, i + 1, poses[i]:unbox())
	end
end

function LS.rewind_anim(level_index, state)
	if state and not LS.pose_restore_allowed then
		state = nil
	end

	local unit = mod.rec.world.level_unit(level_index)

	LS.remember_anim(level_index, unit)

	local baseline = state or LS.anim_baseline[level_index]

	if not baseline then
		return false
	end

	if not unit or not Unit.has_animation_state_machine(unit) then
		return false
	end

	if #Unit.animation_get_state(unit) ~= #baseline then
		return false
	end

	Unit.animation_set_state(unit, unpack(baseline))

	if not state then
		LS.set_poses(unit, LS.pose_baseline[level_index])
	end

	return true
end

function LS.copy_state(state, n)
	local copy = {}

	for i = 1, n do
		copy[i] = state[i]
	end

	return copy
end

function LS.same_state(a, state, n)
	if #a ~= n then
		return false
	end

	for i = 1, n do
		if a[i] ~= state[i] then
			return false
		end
	end

	return true
end

function LS.scan_anim_units(w, units)
	local stop = math.min(w.scan_at + LS.anim_scan_chunk - 1, #units)

	for i = w.scan_at, stop do
		local unit = units[i]

		if unit and Unit.alive(unit) and Unit.has_animation_state_machine(unit) then
			local state, n = Unit.animation_get_state(unit, LS.anim_scratch)

			if n > 0 then
				local base = LS.copy_state(state, n)

				w.list[#w.list + 1] = i
				w.base[i] = base
				w.last[i] = base
				w.poses[i] = LS.read_poses(unit)
			end
		end
	end

	w.scan_at = stop + 1
end

function LS.check_anim_unit(w, units, i)
	local unit = units[i]

	if w.skip[i] or not unit or not Unit.alive(unit) then
		return
	end

	local state, n = Unit.animation_get_state(unit, LS.anim_scratch)

	if n == 0 or LS.same_state(w.last[i], state, n) then
		return
	end

	local copy = LS.copy_state(state, n)

	w.last[i] = copy

	if w.jump_left > 0 then
		return
	end

	LS.add_anim_change(w, i, w.tick, copy)
end

function LS.add_anim_change(w, i, tick, state)
	local changes = w.changes[i]

	if not changes then
		changes = {}
		w.changes[i] = changes
	end

	local at = #changes + 1

	while at > 1 and changes[at - 1].tick > tick do
		at = at - 1
	end

	table.insert(changes, at, { tick = tick, state = state })
end

function LS.date_flow_anims(tick)
	local w = LS.anims
	local units = w and rawget(Managers.state.unit_spawner, "_level_unit_array")

	if not units then
		return
	end

	local list = w.list

	for k = 1, #list do
		local i = list[k]

		if not w.skip[i] and LS.recorded_anim(i) then
			w.skip[i] = true
			w.changes[i] = nil
		end

		local unit = units[i]

		if not w.skip[i] and unit and Unit.alive(unit) then
			local state, n = Unit.animation_get_state(unit, LS.anim_scratch)

			if n > 0 and not LS.same_state(w.last[i], state, n) then
				local copy = LS.copy_state(state, n)

				w.last[i] = copy

				LS.add_anim_change(w, i, tick, copy)
			end
		end
	end
end

function LS.watch_anims(live_tick)
	local w = LS.anims
	local units = w and rawget(Managers.state.unit_spawner, "_level_unit_array")

	if not units then
		return
	end

	w.tick = live_tick

	if w.scan_at <= #units then
		LS.scan_anim_units(w, units)

		return
	end

	local list = w.list

	for _ = 1, math.min(LS.anim_checks, #list) do
		if w.next > #list then
			w.next = 1
		end

		LS.check_anim_unit(w, units, list[w.next])

		w.next = w.next + 1

		if w.jump_left > 0 then
			w.jump_left = w.jump_left - 1
		end
	end
end

function LS.unit_keys(i)
	local keys = LS.anim_keys[i]

	if not keys then
		keys = { "anim|" .. i, "door|" .. i, "simple|" .. i, "platform|" .. i }
		LS.anim_keys[i] = keys
	end

	return keys
end

function LS.recorded_anim(i)
	local keys = LS.unit_keys(i)
	local groups = LS.groups

	return groups[keys[1]] ~= nil or groups[keys[2]] ~= nil or groups[keys[3]] ~= nil or groups[keys[4]] ~= nil
end

function LS.door_unit(i)
	return LS.groups[LS.unit_keys(i)[2]] ~= nil
end

function LS.holdable(i)
	local keys = LS.unit_keys(i)
	local groups = LS.groups

	return LS.pose_restore_allowed == true and groups[keys[2]] == nil and groups[keys[3]] == nil and groups[keys[4]] == nil
end

function LS.force_anim(unit, state)
	if not unit or not Unit.alive(unit) or not Unit.has_animation_state_machine(unit) then
		return false
	end

	local live, n = Unit.animation_get_state(unit, LS.anim_scratch)

	if n ~= #state or LS.same_state(state, live, n) then
		return false
	end

	Unit.animation_set_state(unit, unpack(state))

	return true
end

function LS.hold_anim(level_index, state)
	if not LS.holdable(level_index) then
		return
	end

	local hold = LS.anim_holds[level_index]

	if not hold then
		hold = {}
		LS.anim_holds[level_index] = hold
		LS.hold_list[#LS.hold_list + 1] = level_index
	end

	hold.state = state
	hold.since = nil
	hold.seen = nil
	hold.on = true
end

function LS.release_anim(level_index)
	local hold = LS.anim_holds[level_index]

	if hold then
		hold.on = false
	end
end

function LS.check_holds(live_tick)
	if not LS.hold_until or live_tick > LS.hold_until then
		return
	end

	local list = LS.hold_list
	local count = #list

	for _ = 1, math.min(LS.hold_checks, count) do
		if LS.hold_next > count then
			LS.hold_next = 1
		end

		local index = list[LS.hold_next]
		local hold = LS.anim_holds[index]

		LS.hold_next = LS.hold_next + 1

		if hold.on then
			LS.check_hold(index, hold, live_tick)
		end
	end
end

function LS.check_hold(index, hold, live_tick)
	local unit = mod.rec.world.level_unit(index)

	if not unit or not Unit.alive(unit) or not Unit.has_animation_state_machine(unit) then
		return
	end

	local live, n = Unit.animation_get_state(unit, LS.anim_scratch)

	if LS.same_state(hold.state, live, n) then
		hold.since = nil
	elseif not hold.since or hold.since > live_tick or not LS.same_state(hold.seen, live, n) then
		hold.since = live_tick
		hold.seen = LS.copy_state(live, n)
	elseif (live_tick - hold.since) * LS.period >= LS.hold_delay then
		hold.since = nil

		LS.force_anim(unit, hold.state)
	end
end

function LS.anim_busy(records, last, target_tick)
	local state = records[last].args[2]
	local n = #state
	local reach = LS.hold_busy / LS.period

	for i = last - 1, 1, -1 do
		local record = records[i]

		if target_tick - record.tick > reach then
			break
		end

		if record.kind ~= "anim_state" or not LS.same_state(record.args[2], state, n) then
			return true
		end
	end

	for i = last + 1, #records do
		local record = records[i]

		if record.tick - target_tick > reach then
			break
		end

		if record.kind ~= "anim_state" or not LS.same_state(record.args[2], state, n) then
			return true
		end
	end

	return false
end

function LS.hold_recorded_anims(target_tick)
	local fixed = 0

	LS.build_until(target_tick + math.ceil(LS.hold_busy / LS.period))
	LS.hold_until = target_tick + math.ceil(LS.hold_window / LS.period)

	for _, group in pairs(LS.groups) do
		if group.class == "anim" then
			local records = group.records
			local last = LS.last_at(records, target_tick)
			local record = last and records[last]
			local index = records[1].args[1]

			if record and record.kind == "anim_state" and LS.holdable(index) then
				if LS.force_anim(mod.rec.world.level_unit(index), record.args[2]) then
					fixed = fixed + 1
				end

				if LS.anim_busy(records, last, target_tick) then
					LS.release_anim(index)
				else
					LS.hold_anim(index, record.args[2])
				end
			else
				LS.release_anim(index)
			end
		end
	end

	return fixed
end

function LS.rewind_flow_anims(target_tick)
	local w = LS.anims
	local units = w and w.tick and rawget(Managers.state.unit_spawner, "_level_unit_array")

	if not units then
		return false
	end

	w.jump_left = #w.list

	if target_tick >= w.tick then
		return false
	end

	local reset = false

	for i = 1, #w.list do
		local index = w.list[i]
		local unit = units[index]

		if not w.skip[index] and LS.recorded_anim(index) then
			w.skip[index] = true
			w.changes[index] = nil
		end

		if not w.skip[index] and unit and Unit.alive(unit) then
			local changes = w.changes[index]
			local keep = changes and #changes or 0

			while keep > 0 and changes[keep].tick > target_tick do
				changes[keep] = nil
				keep = keep - 1
			end

			local wanted = keep > 0 and changes[keep].state or w.base[index]
			local state, n = Unit.animation_get_state(unit, LS.anim_scratch)

			if n == #wanted and not LS.same_state(wanted, state, n) then
				Unit.animation_set_state(unit, unpack(wanted))

				if keep == 0 then
					LS.set_poses(unit, w.poses[index])
				end

				reset = true
			end

			w.last[index] = wanted
		end
	end

	w.tick = target_tick

	return reset
end

function LS.refire_flow_states()
	for key, group in pairs(LS.groups) do
		local first = group.records[1]
		local spec = first and C.LEVEL_MSG[first.kind]

		if group.class == "state" and spec and spec[3] == "flow_state" and LS.applied[key] ~= nil then
			LS.applied[key] = LS.refire_seq
		end
	end
end

function LS.read_baseline(index, args)
	local spec = C.LEVEL_MSG[index]
	local reader = spec and LS.baseline_readers[spec[2]]

	if not reader or type(args) ~= "table" then
		return nil
	end

	local is_level = true

	if reader.level_arg then
		is_level = args[reader.level_arg] == true
	end

	local unit = is_level and mod.rec.world.level_unit(args[1]) or nil
	local value = nil

	if reader.variable then
		if not unit or not Unit.has_animation_state_machine(unit) or not mod.rec.world.level_anim_fits(args[1]) then
			return nil
		end

		value = Unit.animation_get_variable(unit, args[reader.variable])
	else
		local system = unit and Managers.state.extension:system(spec[3])
		local map = system and rawget(system, "_unit_to_extension_map")
		local extension = map and map[unit]

		if not extension then
			return nil
		end

		value = rawget(extension, reader.field)

		if reader.lookup then
			value = require("scripts/network_lookup/network_lookup")[reader.lookup][value]
		elseif reader.present then
			value = value ~= nil
		elseif value == nil then
			value = reader.default
		end
	end

	local copy = LS.copy(args, #args)

	copy[reader.arg] = value

	if reader.same_arg then
		copy[reader.same_arg] = value
	end

	return copy
end

function LS.remember_interact(kind, unit_id, is_level_unit, extension)
	local group, rkey = LS.interact_group(kind, unit_id, is_level_unit)
	local key = group and group .. "|" .. tostring(rkey)

	if not key or LS.state_baseline[key] then
		return false
	end

	local field = LS.interact_fields[kind]
	local value = field and rawget(extension, field) or false

	LS.state_baseline[key] = { interact = true, args = { kind, unit_id, value and 1 or 0 }, n = 3 }

	return true
end

function LS.remember_platform(unit_id)
	if LS.platform_baseline[unit_id] then
		return false
	end

	local p = LS.platform_story(unit_id)

	if not p then
		return false
	end

	LS.platform_baseline[unit_id] = LS.read_platform(p)

	return true
end

function LS.remember_state(index, args)
	local group, rkey, class = LS.msg_group(index, args)

	if class == "platform" and type(args) == "table" then
		return LS.remember_platform(args[1])
	end

	if class ~= "state" or not group then
		return false
	end

	local key = group .. "|" .. tostring(rkey)

	if LS.state_baseline[key] then
		return false
	end

	local baseline = LS.read_baseline(index, args)

	if not baseline then
		return false
	end

	LS.state_baseline[key] = { index = index, args = baseline, n = #baseline }

	return true
end

function LS.apply_baseline(entry)
	if entry.interact then
		local play = mod.rec.playback

		return play and play.apply_interact(entry.args[1], entry.args[2], true, entry.args[3]) or false
	end

	return LS.apply_msg(entry.index, LS.copy(entry.args, entry.n), entry.n)
end

function LS.baselines_missing(group, present)
	local list = {}
	local done = {}
	local records = group.records

	for i = 1, #records do
		local rkey = records[i].rkey

		if not present[rkey] and not done[rkey] then
			done[rkey] = true

			local entry = LS.state_baseline[group.key .. "|" .. tostring(rkey)]

			if entry then
				list[#list + 1] = entry
			end
		end
	end

	return list
end

function LS.last_at(records, target_tick)
	for i = #records, 1, -1 do
		if records[i].tick <= target_tick then
			return i
		end
	end

	return nil
end

function LS.flow_default(group)
	local first = group.records[1]
	local args = first and first.args

	if not args then
		return nil
	end

	local unit = not args[5] and mod.rec.world.level_unit(args[1]) or nil
	local unit_states = rawget(Managers.state.networked_flow_state, "_object_states")[unit]
	local state_name = unit_states and unit_states.lookup[args[2]]
	local state = state_name and unit_states.states[state_name]
	local default = state and state.default_value

	if default == nil then
		return nil
	end

	return { args[1], args[2], default, true, args[5] }
end

function LS.earliest_tick()
	local earliest = nil

	for _, group in pairs(LS.groups) do
		local first = group.records[1]

		if first and (earliest == nil or first.tick < earliest) then
			earliest = first.tick
		end
	end

	return earliest
end

function LS.infer_start_states(current_tick)
	local inferred = 0

	for _, group in pairs(LS.groups) do
		local first = group.records[1]
		local spec = first and C.LEVEL_MSG[first.kind]
		local args = first and first.args

		if group.class == "state" and spec and spec[2] == "rpc_flow_state_bool_changed" and type(args[3]) == "boolean" and args[4] ~= true then
			local default = LS.flow_default(group)

			if default and default[3] == args[3] then
				local start = { args[1], args[2], not args[3], true, args[5] }

				table.insert(group.records, 1, { seq = 0, tick = 0, rkey = first.rkey, kind = first.kind, args = start, n = 5 })

				if first.tick > (current_tick or 0) and LS.apply_msg(first.kind, start, 5) then
					LS.applied[group.key] = 0
				end

				inferred = inferred + 1
			end
		end
	end

	return inferred
end

function LS.revert(group)
	local class = group.class
	local first = group.records[1]

	if class == "state" and first and C.LEVEL_MSG[first.kind] and C.LEVEL_MSG[first.kind][3] == "flow_state" then
		local args = LS.flow_default(group)

		if args then
			return LS.apply_msg(first.kind, args, 5)
		end
	elseif class == "story" and first then
		return LS.hold_story(first.args[1], 0, group.key, nil)
	elseif class == "anim" and first then
		return LS.rewind_anim(first.args[1])
	elseif class == "door" and first then
		return LS.revert_door(first.args[1])
	elseif class == "simple" and first then
		local play = mod.rec.playback
		local a = first.args

		return play and play.apply_simple_anim(a[1], a[2], a[3], a[4], a[5], a[6], nil) or false
	elseif class == "state" or class == "interact" then
		local reverted = 0
		local list = LS.baselines_missing(group, {})

		for i = 1, #list do
			if LS.apply_baseline(list[i]) then
				reverted = reverted + 1
			end
		end

		if reverted > 0 then
			return true
		end
	end

	return false
end

function LS.plan(target_tick)
	local plan = {}

	for key, group in pairs(LS.groups) do
		local records = group.records
		local last = LS.last_at(records, target_tick)
		local class = group.class
		local applied = LS.applied[key]

		if last then
			local wanted = records[last].seq
			local stale = applied ~= wanted

			if class == "platform" then
				plan[#plan + 1] = { seq = wanted, group = group, last = last, wanted = wanted, platform = true, late = true }
			elseif class == "timer" then
				if stale or LS.timer_running(group, last, target_tick) then
					plan[#plan + 1] = { seq = wanted, group = group, last = last, wanted = wanted, timer = true }
				end
			elseif class == "decoder" then
				if stale then
					plan[#plan + 1] = { seq = wanted, group = group, last = last, wanted = wanted, decoder = true }
				end
			elseif class == "story" then
				local spec = C.LEVEL_MSG[records[last].kind]

				if stale or (spec and LS.stories[spec[2]] == "played") then
					plan[#plan + 1] = { seq = wanted, group = group, record = records[last], wanted = wanted }
				end
			elseif stale and class == "anim" and LS.door_unit(records[1].args[1]) then
				plan[#plan + 1] = { seq = wanted, group = group, wanted = wanted, door_snap = records[1].args[1], late = true }
			elseif stale then
				local seen = {}
				local first_seq = wanted
				local pose = nil

				for i = last, 1, -1 do
					local record = records[i]

					if class == "anim" and record.kind == "anim_state" then
						if LS.pose_restore_allowed then
							pose = record

							break
						end
					elseif not seen[record.rkey] then
						seen[record.rkey] = true
						plan[#plan + 1] = { seq = record.seq, group = group, record = record, wanted = wanted }

						if record.seq < first_seq then
							first_seq = record.seq
						end
					end
				end

				if class == "anim" then
					plan[#plan + 1] = {
						seq = math.min(first_seq, pose and pose.seq or first_seq) - 0.5,
						group = group,
						anim_rewind = records[1].args[1],
						pose = pose and pose.args[2] or nil,
						wanted = wanted,
					}
				elseif class == "state" or class == "interact" then
					local list = LS.baselines_missing(group, seen)

					for i = 1, #list do
						plan[#plan + 1] = { seq = first_seq - 0.5, group = group, baseline = list[i] }
					end
				end
			end
		elseif class == "platform" then
			plan[#plan + 1] = { seq = records[1].seq, group = group, platform = true, late = true }
		elseif applied then
			plan[#plan + 1] = { seq = records[1].seq, group = group, revert = true }
		end
	end

	table.sort(plan, function(a, b)
		if (a.late == true) ~= (b.late == true) then
			return b.late == true
		end

		return a.seq < b.seq
	end)

	return plan
end

function LS.restore(target_tick)
	if not LS.index then
		return 0
	end

	LS.hold_until = nil
	LS.build_until(target_tick)

	if LS.rewind_flow_anims(target_tick) then
		LS.refire_flow_states()
	end

	local plan = LS.plan(target_tick)
	local applied = 0

	for i = 1, #plan do
		local step = plan[i]
		local ok = false

		if step.anim_rewind then
			ok = LS.rewind_anim(step.anim_rewind, step.pose)
			LS.applied[step.group.key] = step.wanted
		elseif step.baseline then
			ok = LS.apply_baseline(step.baseline)
		elseif step.platform then
			ok = LS.apply_platform(step.group, step.last, target_tick)
			LS.applied[step.group.key] = step.wanted
		elseif step.door_snap then
			ok = LS.snap_door(step.door_snap)
			LS.applied[step.group.key] = step.wanted
		elseif step.revert then
			ok = LS.revert(step.group)
			LS.applied[step.group.key] = nil
		elseif step.timer then
			ok = LS.apply_timer(step.group, step.last, target_tick)
			LS.applied[step.group.key] = step.wanted
		elseif step.decoder then
			ok = LS.apply_decoder(step.group, step.last)
			LS.applied[step.group.key] = step.wanted
		else
			ok = LS.apply_record(step.record, target_tick)
			LS.applied[step.group.key] = step.wanted
		end

		if ok then
			applied = applied + 1
		end
	end

	applied = applied + LS.hold_recorded_anims(target_tick)

	return applied
end

return LS

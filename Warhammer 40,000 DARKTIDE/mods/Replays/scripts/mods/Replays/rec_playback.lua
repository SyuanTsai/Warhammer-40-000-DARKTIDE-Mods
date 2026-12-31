local mod = get_mod("Replays")

local C = mod.rec.const
local R = mod.rec.reader
local P = mod.rec.puppets
local D = mod.rec.debug
local HL = mod.rec.hudlink
local SP = mod.rec.spectate

local ETYPE = C.ETYPE
local GEV = C.GEV
local POS_INV = C.POS_INV_SCALE
local ANG_INV = C.ANGLE_INV_SCALE

local PLAY = {}

PLAY.state = "idle"
PLAY.reader = nil
PLAY.path = nil
PLAY.window_from = 0
PLAY.filename = nil
PLAY.meta = nil
PLAY.time = 0
PLAY.tick = -1
PLAY.tick_period = 1 / 30
PLAY.paused = false
PLAY.silent = false
PLAY.pov_mode = "free"
PLAY.free_cam = false
PLAY.pov = nil
PLAY.boss_eids = {}
PLAY.simple_anim_at = setmetatable({}, { __mode = "k" })

local RESYNC_DELAY = 0.5

local FLOW_GUARDED = {
	"player_fx",
	"player_voice",
	"player_footstep",
	"player_material_fx",
	"player_inventory_fx",
	"player_inventory_event",
	"companion_footstep",
	"companion_inventory_fx",
	"minion_fx",
	"minion_material_fx",
	"play_npc_foley",
	"play_npc_vce",
	"anim_callback",
	"call_anim_event",
	"set_unit_voice_profile",
	"delete_impact_fx_unit",
	"blood_ball_collision",
	"delete_extension_registered_unit",
}

local FLOW_NEEDS = {
	delete_extension_registered_unit = "not_ritual_shield",
	player_fx = "player_owner",
	player_voice = "player_owner",
	player_inventory_fx = "player_owner",
	player_inventory_event = "player_owner",
	player_footstep = "player",
	player_material_fx = "player",
	minion_fx = "minion",
	minion_material_fx = "minion",
	anim_callback = "blackboard",
}

local function flow_unit_ready(name, params)
	local need = FLOW_NEEDS[name]

	if not need then
		return true
	end

	local unit = params.unit

	if need == "blackboard" then
		return BLACKBOARDS[unit] ~= nil
	end

	if need == "minion" then
		return not ScriptUnit.has_extension(unit, "unit_data_system") or ScriptUnit.has_extension(unit, "legacy_v2_proximity_system") ~= nil
	end

	if need == "not_ritual_shield" then
		return #Managers.state.extension:system("component_system"):get_components(unit, "RitualShield") == 0
	end

	if need == "player_owner" and params.first_person_unit then
		unit = Unit.get_data(params.first_person_unit, "owner_unit")
	end

	return ScriptUnit.has_extension(unit, "first_person_system") ~= nil
end

local flow_persist = mod:persistent_table("replays_flow")
local profile_persist = mod:persistent_table("replays_profile")

flow_persist.originals = flow_persist.originals or {}

local K = {}

K.pi = math.pi
K.two_pi = math.pi * 2

K.loop_life = 120
K.entity_sound_ring = 48
K.entity_sound_probe = 8

K.sound_dressing_cap = 2 * C.MAX_SOUND_SOURCES
K.impact_close_range = 4
K.impact_cone_dot = 0.97
K.impact_shot_range = 150

K.character_actions = nil

local pending_boot = nil
local suppression_installed = false
local suppress_active = false
local particle_map = {}
local SND = { map = {}, old = {}, map_n = 0, sources = {}, n = 0, names = {}, loops = {}, loops_n = 0,
	stop_names = {}, loop_names = {}, started = {}, started_at = 0, to_husk = {}, to_plain = {},
	src_switch = {}, src_param = {}, dressed_n = 0, live_source = {}, source_owner = {},
	loop_by_owner = {}, owner_plays = {}, owner_plays_n = 0, beeps = {} }
local RS = { list = {}, bind = {}, fallback = {}, utils = nil }
local player_eids = {}
local entity_meta = {}
local wwise_world = nil
local SU = {}
local spectator_camera

local function camera_utils()
	if not SU.camera then
		SU.camera = require("scripts/foundation/utilities/script_camera")
		SU.world = require("scripts/foundation/utilities/script_world")
		SU.viewport = require("scripts/foundation/utilities/script_viewport")
	end

	return true
end

local function remove_flow_guards()
	local saved = flow_persist.originals

	if type(rawget(_G, "FlowCallbacks")) == "table" then
		for i = #saved, 1, -1 do
			local entry = saved[i]

			if FlowCallbacks[entry[1]] == entry[3] then
				FlowCallbacks[entry[1]] = entry[2]
			end

			saved[i] = nil
		end
	end

	for i = #saved, 1, -1 do
		saved[i] = nil
	end
end

if #flow_persist.originals > 0 then
	remove_flow_guards()
end

local function trace(msg)
	mod:info("[playback] " .. msg)
end

function PLAY.configure(settings)
	P.outline_enabled = settings.player_outlines ~= false
	K.dogs_allowed = settings.companion_spectating ~= false
	K.free_cam_scale = tonumber(settings.free_cam_speed) or 1
	K.wheel_zoom["in"] = PLAY.wheel_binding(settings.zoom_in_keys, K.wheel_defaults["in"])
	K.wheel_zoom.out = PLAY.wheel_binding(settings.zoom_out_keys, K.wheel_defaults.out)

	if not K.dogs_allowed and PLAY.dog_eid then
		PLAY.leave_gone_dog()
	end

	if PLAY.state ~= "idle" then
		P.refresh_outlines()
	end
end

function PLAY.is_active()
	return PLAY.state ~= "idle" or PLAY.sealed == true
end

function PLAY.is_suppressing()
	return suppress_active == true
end

K.replay_hooks = {}
K.replay_hooks_on = false

function PLAY.replay_hook_entry(obj, method)
	local entry = { obj = obj, method = method, live = type(obj) == "table" }

	K.replay_hooks[#K.replay_hooks + 1] = entry

	return entry
end

function PLAY.replay_hook_handler(entry, handler)
	return function(...)
		if not entry.live or not K.replay_hooks_on then
			entry.live = true

			PLAY.switch_replay_hook(entry, K.replay_hooks_on)
		end

		return handler(...)
	end
end

function PLAY.switch_replay_hook(entry, on)
	if not entry.live then
		return
	end

	if on then
		mod:hook_enable(entry.obj, entry.method)
	else
		mod:hook_disable(entry.obj, entry.method)
	end
end

function PLAY.replay_hook(obj, method, handler)
	local entry = PLAY.replay_hook_entry(obj, method)

	mod:hook(obj, method, PLAY.replay_hook_handler(entry, handler))
	PLAY.switch_replay_hook(entry, K.replay_hooks_on)
end

function PLAY.replay_hook_safe(obj, method, handler)
	local entry = PLAY.replay_hook_entry(obj, method)

	mod:hook_safe(obj, method, PLAY.replay_hook_handler(entry, handler))
	PLAY.switch_replay_hook(entry, K.replay_hooks_on)
end

function PLAY.set_replay_hooks(on)
	local hooks = K.replay_hooks

	K.replay_hooks_on = on

	table.clear(K.unit_machines)

	for i = 1, #hooks do
		PLAY.switch_replay_hook(hooks[i], on)
	end
end

function PLAY.install_uptime_guard()
	local uptime = get_mod("uptime")

	if not uptime or type(rawget(uptime, "try_start_tracking")) ~= "function" or PLAY.uptime_guarded == uptime then
		return false
	end

	PLAY.uptime_guarded = uptime

	mod:hook(uptime, "try_start_tracking", function(func, self, ...)
		if PLAY.is_active() then
			return true
		end

		return func(self, ...)
	end)

	return true
end

PLAY.speed_value = 1
K.speed_min = 0.05
K.speed_max = 6
K.speed_step = 0.05

function PLAY.speed()
	return PLAY.speed_value or 1
end

function PLAY.set_speed(value)
	value = tonumber(value) or 1
	value = math.floor(value / K.speed_step + 0.5) * K.speed_step
	value = math.max(K.speed_min, math.min(K.speed_max, value))

	PLAY.speed_value = value

	return value
end

K.speed_key_step = 0.25

function PLAY.step_speed(direction)
	local steps = PLAY.speed() / K.speed_key_step
	local target

	if direction > 0 then
		target = math.floor(steps + 1e-6) + 1
	else
		target = math.ceil(steps - 1e-6) - 1
	end

	return PLAY.set_speed(math.max(1, target) * K.speed_key_step)
end

function PLAY.keys_ready()
	if PLAY.state ~= "playing" then
		return false
	end

	local ui = Managers.ui

	return not ui or not PLAY.ui_busy(ui)
end

function PLAY.ui_busy(ui)
	if ui:chat_using_input() then
		return true
	end

	local top = ui:active_top_view()
	local world = mod.rec.world

	return top ~= nil and not (top == "scanner_display_view" and world and world.minigame_view ~= nil)
end

function PLAY.viewer_name()
	local entry = PLAY.local_roster_entry()

	return entry and entry.name or nil
end

K.clock_scale = 1
K.clock_scale_max = 16
K.max_frame_dt = 1 / 30

K.frozen_world = nil

function PLAY.freeze_world(frozen)
	local world = P.world
	local target = frozen and world or nil

	if K.frozen_world == target then
		return true
	end

	if K.frozen_world and K.frozen_world == world then
		World.set_data(world, "paused", false)
	end

	K.frozen_world = nil

	if target then
		World.set_data(target, "paused", true)
		K.frozen_world = target
	end

	return K.frozen_world == target
end

function PLAY.set_clock_scale(scale)
	PLAY.freeze_world(scale == K.pause_clock_scale)

	if scale == K.clock_scale then
		return true
	end

	local time = Managers.time

	if not time:has_timer("gameplay") then
		return false
	end

	time:set_local_scale("gameplay", scale)
	K.clock_scale = scale

	return true
end

K.pause_clock_scale = 0.001

function PLAY.wanted_clock_scale()
	if PLAY.state ~= "playing" or PLAY.at_end then
		return 1
	end

	if PLAY.paused then
		return K.pause_clock_scale
	end

	return math.min(PLAY.speed(), K.clock_scale_max)
end

function PLAY.frame_step(dt)
	if K.clock_scale ~= 1 and type(dt) == "number" and dt > K.max_frame_dt then
		return K.max_frame_dt
	end

	return dt
end

function PLAY.replay_step(dt)
	if PLAY.state ~= "playing" or PLAY.at_end then
		return dt
	end

	if PLAY.paused then
		return 0
	end

	return PLAY.frame_step(dt) * PLAY.speed()
end

function PLAY.speed_over_clock()
	local clock = K.clock_scale

	if type(clock) ~= "number" or clock <= 0 then
		clock = 1
	end

	return PLAY.speed() / clock
end

function PLAY.same_build(meta)
	local current = rawget(_G, "BUILD_IDENTIFIER")
	local recorded = type(meta) == "table" and meta.game_build

	return type(current) == "string" and current ~= "" and current == recorded
end

local function upgrade_node_list(list)
	if type(list) ~= "table" then
		return false
	end

	local changed = false

	for name, value in pairs(list) do
		if type(value) == "number" then
			list[name] = { tier = value, choice = 0 }
			changed = true
		end
	end

	return changed
end

function PLAY.upgrade_talents(data)
	if type(data) ~= "table" then
		return false
	end

	local talents = upgrade_node_list(data.talents)
	local nodes = upgrade_node_list(data.selected_nodes)

	return talents or nodes
end

function PLAY.unpack_profile(utils, json)
	local data = cjson.decode(json)

	if PLAY.upgrade_talents(data) then
		json = cjson.encode(data)
	end

	local profile = utils.unpack_profile(json)

	profile.runtime_talents = profile.runtime_talents or {}

	return profile
end

function PLAY.build_roster(reader)
	local list = {}
	local utils = require("scripts/utilities/profile_utils")

	local function unpack_json(json)
		if type(json) ~= "string" or json == "" then
			return nil
		end

		return PLAY.unpack_profile(utils, json)
	end

	local function from_stream(entries, strings, header)
		for i = 1, #entries do
			local e = entries[i]
			local json = nil

			if type(e.chunks) == "table" then
				local parts = {}

				for c = 1, #e.chunks do
					local part = strings[e.chunks[c]]

					if type(part) ~= "string" then
						parts = nil

						break
					end

					parts[c] = part
				end

				json = parts and table.concat(parts) or nil
			end

			if not json and header then
				for h = 1, #header do
					if header[h].unique_id == e.uid or (e.uid == nil and header[h].slot == e.slot) then
						json = header[h].profile_json

						break
					end
				end
			end

			list[i] = {
				index = i,
				uid = e.uid,
				name = e.name,
				slot = e.slot,
				archetype = e.archetype,
				breed = e.breed,
				is_local = e.is_local,
				is_human = e.is_human,
				profile = unpack_json(json),
			}
		end
	end

	local function from_snapshots(meta, closing)
		local sources = { meta.players, closing and closing.players }
		local by_slot = {}

		for l = 1, 2 do
			local entries = sources[l] or {}

			for i = 1, #entries do
				local entry = entries[i]

				if entry.slot then
					local index = by_slot[entry.slot]
					local profile = unpack_json(entry.profile_json)

					if not index then
						index = #list + 1
						by_slot[entry.slot] = index
						list[index] = { index = index, slot = entry.slot }
					end

					local info = list[index]

					info.uid = entry.unique_id or info.uid
					info.name = entry.name or info.name
					info.archetype = entry.archetype or info.archetype
					info.breed = entry.breed or info.breed
					info.is_local = entry.is_local or info.is_local
					info.profile = profile or info.profile
				end
			end
		end
	end

	local meta = reader.meta or {}
	local closing = reader.closing_meta or {}
	local recorded = closing.roster

	if type(recorded) == "table" and #recorded > 0 then
		PLAY.roster_channel = true

		from_stream(recorded, reader.strings, meta.players)
	else
		PLAY.roster_channel = false

		from_snapshots(meta, closing)
	end

	RS.bind = {}
	RS.utils = utils

	if PLAY.roster_channel then
		RS.list = list
		RS.fallback = {}
	else
		RS.list = {}
		RS.fallback = list
	end
end

function PLAY.most_players()
	local most = 0

	for l = 1, 2 do
		local list = l == 1 and RS.list or RS.fallback

		for i = 1, #list do
			most = math.max(most, list[i].slot or 0)
		end
	end

	return most
end

function PLAY.unpack_roster_profile(chunks)
	local utils = RS.utils

	if not utils or type(chunks) ~= "table" or #chunks == 0 then
		return nil
	end

	local parts = {}

	for i = 1, #chunks do
		if type(chunks[i]) ~= "string" then
			return nil
		end

		parts[i] = chunks[i]
	end

	return PLAY.unpack_profile(utils, table.concat(parts))
end

K.intro_scan_seconds = 90
K.intro_eye_gap = 0.6
K.intro_settle_ticks = 10
K.intro_walk_limit = 3

K.scan_noop = function() end

K.intro_scan = {}

setmetatable(K.intro_scan, { __index = function(_, key)
	if type(key) == "string" and string.sub(key, 1, 3) == "on_" then
		return K.scan_noop
	end

	return nil
end })

function K.intro_scan.reset(self)
	self.eid = nil
	self.x = nil
	self.y = nil
	self.ox = nil
	self.oy = nil
	self.walked = 0
	self.cx = nil
	self.cy = nil
end

function K.intro_scan.on_spawn(self, eid, etype, name, x, y, z)
	if etype ~= ETYPE.PLAYER_LOCAL then
		return
	end

	self.eid = eid
	self.x = x * POS_INV
	self.y = y * POS_INV
end

function K.intro_scan.on_move(self, eid, dx, dy)
	if eid ~= self.eid or not self.x then
		return
	end

	self.x = self.x + dx * POS_INV
	self.y = self.y + dy * POS_INV
end

function K.intro_scan.on_move_abs(self, eid, x, y)
	if eid ~= self.eid then
		return
	end

	self.x = x * POS_INV
	self.y = y * POS_INV
end

function K.intro_scan.on_pov(self, eid, px, py)
	self.cx = px
	self.cy = py
end

function PLAY.detect_intro_end(reader)
	if not reader or (reader.tick_count or 0) <= 0 then
		return 0
	end

	local rate = 1 / (PLAY.tick_period > 0 and PLAY.tick_period or (1 / 30))
	local limit = math.floor(K.intro_scan_seconds * rate)
	local scan = K.intro_scan
	local skip = R.unheard(reader, scan)

	scan:reset()

	local resume = R.tell(reader)

	R.seek_offset(reader, reader.stream_offset)

	local gap = K.intro_eye_gap
	local settled, found = 0, 0

	while found == 0 do
		local tick, _, w, frame_end = R.next_frame(reader)

		if not tick or tick > limit then
			break
		end

		R.dispatch(reader, w, frame_end, scan, skip)

		if scan.x and scan.cx then
			if not scan.ox then
				scan.ox = scan.x
				scan.oy = scan.y
			end

			local mx, my = scan.x - scan.ox, scan.y - scan.oy
			local moved = math.sqrt(mx * mx + my * my)

			if moved > scan.walked then
				scan.walked = moved
			end

			local dx, dy = scan.cx - scan.x, scan.cy - scan.y

			if dx * dx + dy * dy < gap * gap then
				settled = settled + 1

				if settled >= K.intro_settle_ticks then
					found = tick - (K.intro_settle_ticks - 1)
				end
			else
				settled = 0
			end
		end
	end

	R.seek_offset(reader, resume)

	if found <= 1 or scan.walked > K.intro_walk_limit then
		return 0
	end

	return found
end

function PLAY.request(path, filename)
	if PLAY.state ~= "idle" then
		return
	end

	local reader = R.open(path)

	if not reader then
		return
	end

	if R.needs_inline_strings(reader) then
		R.collect_strings(reader)
	end

	local meta = reader.meta
	local mission = meta.mission

	if not mission or not mission.mission_name then
		R.close(reader)

		return
	end

	local template = require("scripts/settings/mission/mission_templates")[mission.mission_name]

	if not template then
		R.close(reader)

		return
	end

	PLAY.reader = reader
	PLAY.path = path
	PLAY.filename = filename
	K.objectives = {}
	K.cooldowns_seen = {}
	PLAY.return_to = PLAY.current_origin()
	PLAY.meta = meta
	P.pose_restore_allowed = PLAY.same_build(meta)
	mod.rec.levelstate.pose_restore_allowed = P.pose_restore_allowed

	PLAY.tick_period = 1 / (meta.sample_rate or 30)

	mod.rec.levelstate.begin(path, PLAY.tick_period, true)

	P.tick_period = PLAY.tick_period
	PLAY.time = 0
	PLAY.tick = -1
	PLAY.speed_value = 1
	PLAY.paused = false
	PLAY.silent = false
	PLAY.pov_mode = "first_person"
	PLAY.free_cam = false
	PLAY.local_unit = nil
	K.free_cam_return = nil
	K.bodies_prefetched = nil
	PLAY.view_yaw = nil
	PLAY.view_pitch = nil

	PLAY.reset_own_gone()
	PLAY.build_roster(reader)

	HL.ensure_panel_slots(PLAY.most_players() + 1)

	PLAY.intro_end_tick = PLAY.detect_intro_end(reader)
	PLAY.window_from = PLAY.clip_start(reader)

	if PLAY.window_from > 0 then
		PLAY.intro_end_tick = math.floor(PLAY.window_from / PLAY.tick_period)
	end

	PLAY.set_replay_hooks(true)
	mod.rec.world.watch_hums()
	PLAY.install_profile_hooks()
	PLAY.install_crit_answer()
	PLAY.install_body_action_guard()
	PLAY.install_aim_trail()
	PLAY.install_intro_hooks()
	PLAY.install_objective_hooks()
	PLAY.install_scan_zone_hook()
	PLAY.install_beacon_list_hook()
	PLAY.install_account_name_hook()
	PLAY.install_havoc_rank_hook()
	PLAY.install_presence_profile_hook()

	PLAY.state = "booting"

	pending_boot = {
		template = template,
		mission = mission,
		attempts = 0,
	}
end

local function can_boot(boot)
	if not Managers.multiplayer_session or not Managers.mechanism then
		return false
	end

	local state = Managers.state

	if not state or not state.game_mode then
		return false
	end

	if boot and boot.switching then
		return true
	end

	local name = state.game_mode:game_mode_name()

	return name == "hub" or name == "prologue_hub" or name == "shooting_range" or name == "training_grounds" or name == "coop_complete_objective"
end

local function local_player_safe()
	local pm = Managers.player

	if not pm or not pm.local_player_safe then
		return nil
	end

	local player = pm:local_player_safe(1)

	if player and player.set_profile and player.profile then

		return player
	end

	return nil
end

K.own_profile_shown = false

function PLAY.show_own_profile(on)
	local original = profile_persist.original
	local player = PLAY.viewer_player

	if not original or not player then
		K.own_profile_shown = false

		return false
	end

	if on then
		PLAY.write_profile(player, original)
		K.own_profile_shown = true

		return true
	end

	if not K.own_profile_shown then
		return true
	end

	K.own_profile_shown = false

	local info = PLAY.local_roster_entry()
	local blended = info and PLAY.blend_profile(info.profile, original) or PLAY.recorded_profile

	if blended then
		PLAY.write_profile(player, blended)
		PLAY.recorded_profile = blended
	end

	return true
end

function PLAY.restore_profile()
	K.own_profile_shown = false

	local original = profile_persist.original

	if not original then
		return
	end

	local player = local_player_safe()

	if not player then
		return
	end

	PLAY.recorded_profile = nil
	PLAY.viewer_player = nil

	PLAY.write_profile(player, original)
	profile_persist.original = nil

	PLAY.refresh_portrait(original)
end

function PLAY.refresh_portrait(profile)
	if type(profile) ~= "table" or type(rawget(profile, "character_id")) ~= "string" then
		return false
	end

	Managers.ui:event_player_profile_character_appearance_update(profile)

	return true
end

function PLAY.write_profile(player, profile)
	player._profile = profile
end

function PLAY.blend_profile(recorded, own)
	local blended = {}

	for key, value in pairs(recorded) do
		blended[key] = value
	end

	blended.character_id = own.character_id

	return blended
end

function PLAY.local_roster_entry()
	local lists = { RS.list, RS.fallback }

	for l = 1, 2 do
		local list = lists[l]

		for i = 1, #list do
			local entry = list[i]

			if entry.is_local and entry.profile then
				return entry
			end
		end
	end

	return nil
end

K.body_release_kinds = { spawn_projectile = true, place_force_field = true, place_deployable = true }

function PLAY.install_body_action_guard()
	if K.body_action_guard_installed then
		return false
	end

	K.body_action_guard_installed = true

	PLAY.replay_hook(CLASS.ActionHandler, "_validate_chain_action", function(func, self, ...)
		local validated, action_name, action_settings, reset_combo = func(self, ...)

		if validated and action_settings and K.body_release_kinds[action_settings.kind] then
			return false
		end

		return validated, action_name, action_settings, reset_combo
	end)

	return true
end

K.aim_trail = {
	alternate = { is_active = true, start_t = 0 },
	action = { current_action_name = "none" },
	slot = { current_ammunition_clip = { 0 }, current_ammunition_clips_in_use = { true }, current_ammunition_reserve = 0 },
}

function PLAY.aim_trail_meta(script)
	local pov = PLAY.pov

	if PLAY.state == "idle" or not pov or PLAY.pov_mode ~= "first_person" or rawget(script, "_owner_unit") ~= PLAY.local_unit then
		return nil
	end

	local meta = entity_meta[pov.eid]

	return meta and meta.alt_fire == true and meta or nil
end

function PLAY.aim_trail_settings(func, script, t, ...)
	local meta = PLAY.aim_trail_meta(script)

	if not meta then
		return func(script, t, ...)
	end

	local stand = K.aim_trail
	local ammo = meta.slot_ammo and meta.slot_ammo[meta.wielded_slot]

	stand.alternate.start_t = t - math.max(0, PLAY.time - (meta.alt_fire_since or PLAY.time))
	stand.action.current_action_name = meta.action_name
	stand.slot.current_ammunition_clip[1] = ammo and ammo.clip or 1
	stand.slot.current_ammunition_reserve = ammo and ammo.reserve or 0

	local alternate, action, slot = script._alternate_fire_component, script._weapon_action_component, script._inventory_slot_component

	script._alternate_fire_component, script._weapon_action_component, script._inventory_slot_component = stand.alternate, stand.action, stand.slot

	local draw, settings = func(script, t, ...)

	script._alternate_fire_component, script._weapon_action_component, script._inventory_slot_component = alternate, action, slot

	return draw, settings
end

K.throw_arc = {
	action = { current_action_name = "none", start_t = 0 },
	aim = {},
}

function PLAY.throw_arc_meta(script)
	local pov = PLAY.pov
	local unit = PLAY.local_unit

	if PLAY.state == "idle" or not pov or PLAY.pov_mode ~= "first_person" or not unit or not rawget(script, "_is_local_unit") then
		return nil
	end

	if rawget(script, "_first_person_unit") ~= ScriptUnit.extension(unit, "first_person_system"):first_person_unit() then
		return nil
	end

	return entity_meta[pov.eid]
end

function PLAY.throw_arc_template(script, action)
	local name = action.projectile_locomotion_template

	if name then
		return K.throw_arc_templates[name]
	end

	local projectile = script._weapon_template.projectile_template

	return projectile and projectile.locomotion_template or nil
end

function PLAY.fill_throw_aim(script, action, template, aim, charge)
	local first_person = script._first_person_unit
	local rotation = Unit.world_rotation(first_person, 1)
	local parameters = K.throw_arc_aim.aim_parameters(Unit.world_position(first_person, 1), rotation, rotation, template, action.throw_type, charge)
	local momentum = template.trajectory_parameters[action.throw_type].momentum

	aim.rotation = parameters.rotation
	aim.speed = parameters.speed
	aim.momentum = momentum and momentum:unbox() or Vector3.zero()
end

function PLAY.throw_arc_settings(func, script, t, ...)
	local meta = PLAY.throw_arc_meta(script)
	local action = meta and script._weapon_actions[meta.action_name]
	local kind = action and action.kind

	if kind ~= "aim_projectile" and kind ~= "throw_grenade" then
		return func(script, t, ...)
	end

	local template = PLAY.throw_arc_template(script, action)

	if not template or not template.trajectory_parameters[action.throw_type] then
		return func(script, t, ...)
	end

	local stand = K.throw_arc
	local elapsed = math.max(0, PLAY.time - (meta.action_since or PLAY.time))

	if kind == "aim_projectile" then
		meta.throw_charge = elapsed
	end

	stand.action.current_action_name = meta.action_name
	stand.action.start_t = t - elapsed

	PLAY.fill_throw_aim(script, action, template, stand.aim, meta.throw_charge or 0)

	local held_action, held_aim = script._weapon_action_component, script._action_aim_projectile_component

	script._weapon_action_component, script._action_aim_projectile_component = stand.action, stand.aim

	local draw, settings = func(script, t, ...)

	script._weapon_action_component, script._action_aim_projectile_component = held_action, held_aim

	return draw, settings
end

K.shell_carrier = { num_special_charges = 0, max_num_special_charges = 0 }

function PLAY.script_owner_meta(script)
	local unit = rawget(script, "_owner_unit")

	if PLAY.state == "idle" or not unit then
		return nil
	end

	local eid = nil

	if unit == PLAY.local_unit then
		local pov = PLAY.pov

		eid = pov and PLAY.pov_mode == "first_person" and pov.eid or nil
	elseif SP then
		eid = SP.eid_of(unit)
	end

	return eid and entity_meta[eid] or nil
end

function PLAY.script_slot_special(script, meta)
	local specials = meta.specials
	local unit_data = specials and ScriptUnit.has_extension(script._owner_unit, "unit_data_system")

	if not unit_data then
		return nil
	end

	local component = script._inventory_slot_component

	for slot, held in pairs(specials) do
		if unit_data:read_component(slot) == component then
			return held
		end
	end

	return nil
end

function PLAY.shell_carrier_count(func, script, ...)
	local meta = PLAY.script_owner_meta(script)
	local held = meta and PLAY.script_slot_special(script, meta)
	local charges = held and held.charges

	if not charges then
		return func(script, ...)
	end

	local real = script._inventory_slot_component
	local stand = K.shell_carrier
	local max = real.max_num_special_charges

	stand.max_num_special_charges = max
	stand.num_special_charges = charges < max and charges or max
	script._inventory_slot_component = stand

	func(script, ...)

	script._inventory_slot_component = real
end

function PLAY.install_aim_trail()
	if K.aim_trail_installed then
		return false
	end

	K.aim_trail_installed = true

	require("scripts/extension_systems/visual_loadout/wieldable_slot_scripts/aim_projectile_ads_effects")
	require("scripts/extension_systems/visual_loadout/wieldable_slot_scripts/aim_projectile_effects")
	require("scripts/extension_systems/visual_loadout/wieldable_slot_scripts/shotgun_special_shell_carrier")

	K.throw_arc_aim = require("scripts/utilities/aim_projectile")
	K.throw_arc_templates = require("scripts/settings/projectile_locomotion/projectile_locomotion_templates")

	PLAY.replay_hook(CLASS.AimProjectileAdsEffects, "_trajectory_settings", PLAY.aim_trail_settings)
	PLAY.replay_hook(CLASS.AimProjectileEffects, "_trajectory_settings", PLAY.throw_arc_settings)
	PLAY.replay_hook(CLASS.ShotgunSpecialShellCarrier, "_update_ammo_count", PLAY.shell_carrier_count)

	return true
end

function PLAY.install_profile_hooks()
	if K.profile_hooks_installed then
		return
	end

	K.profile_hooks_installed = true

	PLAY.replay_hook(CLASS.HumanPlayer, "profile", function(func, self, ...)
		if PLAY.recorded_profile and PLAY.state ~= "idle" and not K.own_profile_shown and PLAY.owns_profile_of(self) then
			return PLAY.recorded_profile
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.HumanPlayer, "set_profile", function(func, self, profile, ...)
		if PLAY.recorded_profile and PLAY.state ~= "idle" and PLAY.owns_profile_of(self) then
			if K.own_profile_shown then
				profile_persist.original = profile

				return func(self, profile, ...)
			end

			PLAY.write_profile(self, PLAY.recorded_profile)

			return
		end

		return func(self, profile, ...)
	end)
end

function PLAY.needs_followed_marker(unit)
	if not unit or not Unit.alive(unit) then
		return false
	end

	local alive = rawget(_G, "ALIVE")

	return not (alive and alive[unit])
end

function PLAY.add_followed_objective_marker(element, unit)
	local marker_type = rawget(element, "_marker_type") or rawget(element, "_default_marker_type") or "objective"
	local position = Unit.world_position(unit, 1)
	local placed = nil

	Managers.event:trigger("add_world_marker_position", marker_type, position, function(id)
		placed = id
	end, { hud_element = element, ui_target_type = "default" })

	if not placed then
		return false
	end

	local marker = PLAY.marker_by_id(placed)

	if marker then
		marker.unit = unit
	end

	K.objective_follow[placed] = unit

	element:_cb_on_marker_spawned(unit, placed)

	return true
end

K.pickup_marks = {}
K.pickup_by_unit = nil
K.pickup_marker_node = "ui_interaction_marker"
K.pickup_marker_range = math.sqrt(1000)
K.pickup_check_every = 15
K.pickup_default_icon = "content/ui/materials/hud/interactions/icons/default"
K.pickup_unit_interactions = {
	["content/pickups/pocketables/medical_crate/deployable_medical_crate"] = "deployable_marker",
}
K.pickup_unit_contexts = {
	["content/pickups/pocketables/medical_crate/deployable_medical_crate"] = {
		description = "loc_pickup_deployable_medical_crate_01",
		interaction_icon = "content/ui/materials/hud/interactions/icons/pocketable_medkit",
	},
}
K.no_context = {}
K.interactee_reads = {
	interaction_type = true,
	interaction_length = true,
	infinite_interaction = true,
	hold_required = true,
	display_start_event = true,
	is_electrified = true,
	interaction_priority = true,
	interaction_input = true,
	action_text = true,
	block_text = true,
	description = true,
	extra_description = true,
	missing_players_text = true,
	ui_interaction = true,
	used = true,
	interactor_item_to_equip = true,
}
K.pickup_interactee_meta = {
	__index = function(_, key)
		local method = PLAY.interactee_class()[key]

		if type(method) ~= "function" then
			return nil
		end

		return K.interactee_reads[key] and method or PLAY.answer_nothing
	end,
}

function PLAY.interactee_class()
	K.interactee_class = K.interactee_class or require("scripts/extension_systems/interaction/interactee_extension")

	return K.interactee_class
end

function PLAY.pickups_by_model()
	if K.pickup_by_unit == nil then
		local map = {}

		local pickups = require("scripts/settings/pickup/pickups")

		for _, data in pairs(rawget(pickups, "by_name") or {}) do
			local model = type(data) == "table" and rawget(data, "unit_name")

			if type(model) == "string" then
				local list = map[model]

				if not list then
					list = {}
					map[model] = list
				end

				list[#list + 1] = data
			end
		end

		K.pickup_by_unit = map
	end

	return K.pickup_by_unit
end

function PLAY.interaction_template(interaction_type)
	return rawget(require("scripts/settings/interaction/interaction_templates"), interaction_type or "")
end

function PLAY.pickup_marker_look(name, pickup_name)
	local list = type(name) == "string" and PLAY.pickups_by_model()[name]

	if not list then
		return nil
	end

	local own = K.pickup_unit_interactions[name]

	if own then
		local template = PLAY.interaction_template(own)

		return (template and rawget(template, "interaction_icon")) or K.pickup_default_icon, (template and rawget(template, "ui_interaction_type")) or "pickup", own, K.pickup_unit_contexts[name]
	end

	local pickup = #list == 1 and list[1] or nil

	if not pickup and pickup_name then
		for i = 1, #list do
			if rawget(list[i], "name") == pickup_name then
				pickup = list[i]
			end
		end
	end

	local interaction_type = pickup and rawget(pickup, "interaction_type") or rawget(list[1], "interaction_type")

	if not pickup then
		for i = 2, #list do
			if rawget(list[i], "interaction_type") ~= interaction_type then
				interaction_type = nil
			end
		end
	end

	local template = PLAY.interaction_template(interaction_type)
	local icon = pickup and rawget(pickup, "interaction_icon") or (template and rawget(template, "interaction_icon")) or K.pickup_default_icon
	local kind = (template and rawget(template, "ui_interaction_type")) or "pickup"

	local context = pickup and {
		description = rawget(pickup, "description"),
		extra_description = rawget(pickup, "extra_description"),
		interaction_icon = rawget(pickup, "interaction_icon"),
	} or nil

	return icon, kind, interaction_type, context
end

function PLAY.fill_pickup_interactee(data, entry)
	local interaction_type = entry.interaction
	local template = PLAY.interaction_template(interaction_type)
	local class_name = template and rawget(template, "interaction_class_name")
	local interaction_class = class_name and rawget(require("scripts/settings/interaction/interactions"), class_name)

	if not interaction_class then
		data._active_interaction_type = nil

		return
	end

	data._active_interaction_type = interaction_type
	data._interactions[interaction_type] = data._interactions[interaction_type] or interaction_class:new(template)
	data._override_contexts[interaction_type] = entry.context or K.no_context
end

function PLAY.pickup_marker_data(entry)
	local data = setmetatable({
		_used = false,
		_active = true,
		_is_electrified = false,
		_is_being_used = false,
		_interactions = {},
		_override_contexts = {},
		_registered_block_functions = {},
		ui_interaction_type = function()
			return entry.kind
		end,
		interaction_icon = function()
			return entry.icon
		end,
		show_marker = function()
			return true
		end,
		can_interact = function()
			return false
		end,
		active = function()
			return true
		end,
	}, K.pickup_interactee_meta)

	entry.data = data
	PLAY.fill_pickup_interactee(data, entry)

	return data
end

function PLAY.note_pickup_prop(eid, name)
	if not PLAY.pickups_by_model()[name] then
		return false
	end

	PLAY.drop_pickup_marker(eid)

	K.pickup_marks[eid] = { name = name }

	return true
end

function PLAY.refresh_pickup_look(eid, entry)
	local meta = entity_meta[eid]
	local pickup_name = meta and meta.pickup

	if entry.icon and entry.looked_for == pickup_name then
		return
	end

	entry.icon, entry.kind, entry.interaction, entry.context = PLAY.pickup_marker_look(entry.name, pickup_name)
	entry.icon = entry.icon or K.pickup_default_icon
	entry.kind = entry.kind or "pickup"
	entry.looked_for = pickup_name

	if entry.data then
		PLAY.fill_pickup_interactee(entry.data, entry)
	end
end

function PLAY.pickup_marker_position(unit)
	local node = Unit.has_node(unit, K.pickup_marker_node) and Unit.node(unit, K.pickup_marker_node) or 1

	return Unit.world_position(unit, node)
end

function PLAY.drop_pickup_marker(eid)
	local entry = K.pickup_marks[eid]

	if not entry then
		return
	end

	K.pickup_marks[eid] = nil

	PLAY.remove_pickup_marker(entry)
end

function PLAY.remove_pickup_marker(entry)
	local id = entry.id

	entry.id = nil
	entry.marker = nil

	if id then
		Managers.event:trigger("remove_world_marker", id)
	end
end

function PLAY.clear_pickup_markers()
	for eid in pairs(K.pickup_marks) do
		PLAY.drop_pickup_marker(eid)
	end
end

function PLAY.marker_camera_position()
	local hud = Managers.ui:get_hud()
	local camera = hud and hud:player_camera()

	return camera and Camera.local_position(camera) or nil
end

K.live_marker_ids = {}

function K.collect_marker_ids(markers)
	local ids = K.live_marker_ids

	for i = 1, #markers do
		ids[markers[i].id] = markers[i]
	end
end

function PLAY.live_marker_ids()
	local ids = K.live_marker_ids

	for id in pairs(ids) do
		ids[id] = nil
	end

	Managers.event:trigger("request_world_markers_list", K.collect_marker_ids)

	return ids
end

function PLAY.update_pickup_markers()
	if next(K.pickup_marks) == nil then
		return
	end

	local check = (PLAY.frames_applied or 0) % K.pickup_check_every == 0
	local live = check and PLAY.live_marker_ids() or nil
	local camera = check and PLAY.marker_camera_position() or nil
	local range = K.pickup_marker_range
	local now = PLAY.time or 0

	for eid, entry in pairs(K.pickup_marks) do
		local unit = P.unit_of(eid)
		local position = unit and Unit.alive(unit) and PLAY.pickup_marker_position(unit)

		if not position then
			PLAY.drop_pickup_marker(eid)
		else
			if check then
				local puppet = P.get(eid)
				local wanted = not (puppet and puppet.visible == false)

				if wanted and camera then
					wanted = Vector3.distance_squared(position, camera) <= range * range
				end

				if entry.id and live[entry.id] ~= entry.marker then
					entry.marker = nil
				end

				if not wanted then
					if entry.id then
						PLAY.remove_pickup_marker(entry)
					end
				elseif not entry.marker and (not entry.retry_at or now >= entry.retry_at or now < entry.retry_at - 2) then
					PLAY.remove_pickup_marker(entry)
					PLAY.refresh_pickup_look(eid, entry)

					entry.retry_at = now + 1

					Managers.event:trigger("add_world_marker_position", "interaction", position, function(id)
						entry.id = id
					end, PLAY.pickup_marker_data(entry))

					entry.marker = entry.id and PLAY.marker_by_id(entry.id) or nil
				elseif entry.marker then
					PLAY.refresh_pickup_look(eid, entry)
				end
			end

			local marker = entry.marker

			if marker then
				marker.unit = unit

				local box = marker.world_position

				if box then
					box.store(box, position)
				end
			end
		end
	end
end

function PLAY.update_objective_markers()
	local follow = K.objective_follow

	if next(follow) == nil then
		return
	end

	for id, unit in pairs(follow) do
		local marker = PLAY.marker_by_id(id)

		if not marker or not Unit.alive(unit) then
			follow[id] = nil
		else
			local box = marker.world_position

			if box then
				box.store(box, Unit.world_position(unit, 1))
			end
		end
	end
end

function PLAY.device_handed_out()
	for i = 1, #player_eids do
		local meta = entity_meta[player_eids[i]]
		local carried = meta and meta.carried

		if carried and carried.slot_device then
			return true
		end
	end

	return false
end

function PLAY.install_scan_zone_hook()
	if K.scan_zone_hook_installed then
		return
	end

	K.scan_zone_hook_installed = true

	PLAY.replay_hook(CLASS.MissionObjectiveZoneSystem, "any_active_scanning_zone", function(func, self, ...)
		if func(self, ...) then
			return true
		end

		if PLAY.state == "playing" and PLAY.device_handed_out() then
			return true
		end

		return false
	end)
end

function PLAY.install_beacon_list_hook()
	if K.beacon_list_hook_installed then
		return
	end

	K.beacon_list_hook_installed = true

	PLAY.replay_hook_safe(CLASS.RespawnBeaconSystem, "_create_respawn_beacons", function(self)
		self._sorted_beacons = nil
	end)
end

function PLAY.install_objective_hooks()
	if K.objective_hooks_installed then
		return
	end

	K.objective_hooks_installed = true

	PLAY.replay_hook(CLASS.HudElementMissionObjective, "_add_unit_marker", function(func, self, unit, ...)
		if suppress_active and PLAY.needs_followed_marker(unit) and PLAY.add_followed_objective_marker(self, unit) then
			return
		end

		return func(self, unit, ...)
	end)

	PLAY.replay_hook(CLASS.HudElementMissionObjectivePopup, "update", function(func, self, dt, ...)
		return func(self, PLAY.replay_step(dt), ...)
	end)

	for i = 1, #K.popup_events do
		PLAY.replay_hook(CLASS.HudElementMissionObjectivePopup, K.popup_events[i], function(func, self, ...)
			if K.popups_muted or PLAY.foreign_objective(...) then
				return
			end

			return func(self, ...)
		end)
	end
end

K.popup_events = {
	"event_mission_objective_start",
	"event_mission_objective_update",
	"event_mission_objective_complete",
}

function PLAY.foreign_objective(objective)
	return PLAY.state == "playing" and not K.objective_applying and type(objective) == "table" and not K.objective_owned[objective]
end

function PLAY.present_objective_popup(objective)
	local hud = Managers.ui and Managers.ui:get_hud()
	local element = hud and hud:element("HudElementMissionObjectivePopup")

	if element then
		element:event_mission_objective_start(objective)
	end
end

function PLAY.clear_objective_popups()
	local hud = Managers.ui and Managers.ui:get_hud()
	local element = hud and hud:element("HudElementMissionObjectivePopup")

	if not element then
		return
	end

	local animation_id = rawget(element, "_popup_animation_id")

	if animation_id then
		element:_stop_animation(animation_id)
	end

	table.clear(element._popup_queue)

	element._popup_animation_id = nil
	element._active_popup_widget = nil
end

function PLAY.show_recorded_popup(text)
	local title, subtitle, sound, style = string.match(text, "^([^|]*)|([^|]*)|([^|]*)|([^|]*)$")

	if not title then
		return
	end

	Managers.event:trigger("event_show_objective_popup", title ~= "" and title or nil, subtitle ~= "" and subtitle or nil,
		sound ~= "" and sound or nil, style ~= "" and style or nil)
end

function PLAY.notify_player(eid)
	if eid == nil or eid == C.INVALID_ID then
		return nil
	end

	local spectate = mod.rec.spectate
	local bot = spectate and spectate.bots[eid]

	if bot and bot.player then
		return bot.player
	end

	local meta = entity_meta[eid]

	if meta and meta.is_viewer then
		return Managers.player:local_player_safe(1)
	end

	return nil
end

function PLAY.show_recorded_notification(player_eid, other_eid, text)
	local sep = C.NOTIFY_SEP
	local parts = {}
	local from = 1

	while true do
		local at = string.find(text, sep, from, true)

		parts[#parts + 1] = string.sub(text, from, at and at - 1 or nil)

		if not at then
			break
		end

		from = at + 1
	end

	local message_type = parts[1]

	if not C.NOTIFY_TYPES[message_type] then
		return false
	end

	local data = {
		player = PLAY.notify_player(player_eid),
		other_player = PLAY.notify_player(other_eid),
	}
	local needs = C.NOTIFY_NEEDS[message_type]

	if needs and (needs.player and not data.player or needs.other_player and not data.other_player) then
		return false
	end

	for i = 3, #parts do
		local key, kind, value = string.match(parts[i], "^([^=]+)=(%a)(.*)$")

		if key then
			if kind == "n" then
				data[key] = tonumber(value)
			elseif kind == "b" then
				data[key] = value == "true"
			else
				data[key] = value
			end
		end
	end

	Managers.event:trigger("event_add_notification_message", message_type, data, nil, nil, nil, tonumber(parts[2]))

	return true
end

function PLAY.install_intro_hooks()
	if K.intro_hooks_installed then
		return
	end

	K.intro_hooks_installed = true

	PLAY.replay_hook_safe(CLASS.CinematicSceneSystem, "init", function(self, ...)
		if PLAY.state == "idle" then
			return
		end

		self._intro_played = true
		self._skip_intro_cinematic = true
	end)

	PLAY.replay_hook(CLASS.CutsceneCharacterSystem, "_player_loadouts", function(func, self, ...)
		local loadouts, sorted = func(self, ...)

		if not suppress_active or type(loadouts) ~= "table" or type(sorted) ~= "table" then
			return loadouts, sorted
		end

		return PLAY.drop_cutscene_bots(loadouts, sorted)
	end)
end

function PLAY.intro_scene_system()
	local extension = Managers.state and Managers.state.extension

	return extension and extension:system("cinematic_scene_system") or nil
end

function PLAY.intro_camera_live()
	local cinematic = Managers.state and Managers.state.cinematic

	return cinematic ~= nil and cinematic:active_camera() ~= nil
end

function PLAY.intro_in_progress()
	if PLAY.intro_camera_live() then
		return true
	end

	local system = PLAY.intro_scene_system()

	if system and system:is_cinematic_active("intro_abc") then
		return true
	end

	local cinematic = Managers.state and Managers.state.cinematic

	return cinematic ~= nil and cinematic:is_loading_cinematic_levels()
end

function PLAY.drop_cutscene_bots(loadouts, sorted)
	local bots = Managers.player:bot_players()
	local kept = 0

	for i = 1, #sorted do
		local unique_id = sorted[i]

		if bots[unique_id] then
			loadouts[unique_id] = nil
		else
			kept = kept + 1
			sorted[kept] = unique_id
		end
	end

	for i = #sorted, kept + 1, -1 do
		sorted[i] = nil
	end

	return loadouts, sorted
end

function PLAY.owns_profile_of(player)
	if PLAY.viewer_player then
		return player == PLAY.viewer_player
	end

	return player == local_player_safe()
end

function PLAY.apply_recorded_profile()
	if profile_persist.original then
		return
	end

	local info = PLAY.local_roster_entry()

	if not info then
		trace("no recorded profile for the local player - keeping your own character")

		return
	end

	local player = local_player_safe()

	if not player then
		return
	end

	local current = player:profile()

	if not current then
		return
	end

	local blended = PLAY.blend_profile(info.profile, current)

	PLAY.write_profile(player, blended)

	profile_persist.original = current

	PLAY.recorded_profile = blended
	PLAY.viewer_player = player

	PLAY.refresh_portrait(blended)
end

function PLAY.circumstance_pacing(circumstance_name)
	local chain = {}
	local circumstances = require("scripts/settings/circumstance/circumstance_templates")
	local mutators = require("scripts/settings/mutator/mutator_templates")
	local circumstance = type(circumstance_name) == "string" and rawget(circumstances, circumstance_name)
	local names = type(circumstance) == "table" and rawget(circumstance, "mutators")

	if type(names) ~= "table" then
		return chain
	end

	for _, field in ipairs({ "init_modify_pacing", "modify_pacing" }) do
		for i = 1, #names do
			local template = rawget(mutators, names[i])
			local settings = type(template) == "table" and rawget(template, field)

			if type(settings) == "table" then
				chain[#chain + 1] = settings
			end
		end
	end

	return chain
end

function PLAY.apply_pacing(chain, challenge, resistance)
	for i = 1, #chain do
		local s = chain[i]
		local set_resistance = tonumber(rawget(s, "set_resistance"))
		local set_challenge = tonumber(rawget(s, "set_challenge"))
		local modify_resistance = tonumber(rawget(s, "modify_resistance"))
		local modify_challenge = tonumber(rawget(s, "modify_challenge"))
		local scale = rawget(s, "modify_challenge_resistance_scale")

		if set_resistance then
			resistance = set_resistance
		end

		if set_challenge then
			challenge = set_challenge
		end

		if modify_resistance then
			resistance = math.max(1, resistance + modify_resistance)
		end

		if modify_challenge then
			challenge = math.max(1, challenge + modify_challenge)
		end

		if scale ~= nil then
			local row = type(scale) == "table" and rawget(scale, challenge)

			if type(row) ~= "table" or not tonumber(row[1]) or not tonumber(row[2]) then
				return nil
			end

			challenge, resistance = tonumber(row[1]), tonumber(row[2])
		end
	end

	return challenge, resistance
end

function PLAY.replay_difficulty(mission)
	local challenge = tonumber(mission.challenge) or 3
	local resistance = tonumber(mission.resistance) or 3
	local hosted = mission.is_server == true
	local chain = PLAY.circumstance_pacing(mission.circumstance_name)

	local function final(c, r)
		local fc, fr = PLAY.apply_pacing(chain, c, r)

		if not fc then
			return nil
		end

		local level = math.floor((fc + fr) / 2)

		if level < 1 or level > C.DIFFICULTY_LEVELS then
			return nil
		end

		return fc, fr
	end

	if not hosted and final(challenge, resistance) then
		return challenge, resistance
	end

	local best_c, best_r, best_primary, best_secondary = nil, nil, nil, nil

	for c = 1, C.BASE_DIFFICULTY_MAX do
		for r = 1, C.BASE_DIFFICULTY_MAX do
			local fc, fr = final(c, r)

			if fc then
				local secondary = math.abs(c - challenge) + math.abs(r - resistance)
				local primary = hosted and (math.abs(fc - challenge) + math.abs(fr - resistance)) or secondary

				if not best_primary or primary < best_primary or (primary == best_primary and secondary < best_secondary) then
					best_c, best_r, best_primary, best_secondary = c, r, primary, secondary
				end
			end
		end
	end

	if best_c then
		return best_c, best_r
	end

	return math.min(math.max(challenge, 1), C.BASE_DIFFICULTY_MAX), math.min(math.max(resistance, 1), C.BASE_DIFFICULTY_MAX)
end

function PLAY.boot_context(boot)
	local mission = boot.mission
	local template = boot.template
	local challenge, resistance = PLAY.replay_difficulty(mission)

	local mission_context = {
		mission_name = mission.mission_name,
		challenge = challenge,
		resistance = resistance,
		circumstance_name = mission.circumstance_name or "default",
		side_mission = mission.side_mission,
		mission_giver_vo_override = "none",
	}

	K.boot_level_seed = mission.level_seed
	K.boot_mission_seed = mission.mission_seed
	K.boot_theme_tag = mission.havoc_theme

	PLAY.state = "loading"

	PLAY.install_suppression()
	PLAY.apply_recorded_profile()

	return mission_context, template.mechanism_name or "adventure"
end

function PLAY.main_menu_transition(state)
	local boot = pending_boot

	if not boot or PLAY.state ~= "booting" or not (PLAY.return_to and PLAY.return_to.main_menu) then
		return nil
	end

	local profiles_syncing, character_syncing = state:waiting_for_profile_synchronization()

	if profiles_syncing or character_syncing then
		return nil
	end

	pending_boot = nil

	local mission_context, mechanism_name = PLAY.boot_context(boot)

	Managers.multiplayer_session:boot_singleplayer_session()
	Managers.mechanism:change_mechanism(mechanism_name, mission_context)
	Managers.mechanism:trigger_event("all_players_ready")

	local next_state, next_context = Managers.mechanism:wanted_transition()

	if not next_state then
		PLAY.stop("boot_failed")

		return nil
	end

	return next_state, next_context
end

local function do_boot()
	local boot = pending_boot

	if not boot then
		return
	end

	boot.attempts = boot.attempts + 1

	if boot.attempts > 1800 then
		PLAY.stop("boot_timeout")

		return
	end

	if mod.in_main_menu then
		return
	end

	if not can_boot(boot) then
		return
	end

	pending_boot = nil

	local mission_context, mechanism_name = PLAY.boot_context(boot)
	local Promise = require("scripts/foundation/utilities/promise")

	Managers.multiplayer_session:reset("Replays playback")
	Managers.multiplayer_session:boot_singleplayer_session()

	Promise.until_true(function()
		local session_boot = Managers.multiplayer_session._session_boot

		if not session_boot or not session_boot.leaving_game_session then
			return false
		end

		return true
	end):next(function()
		Managers.mechanism:change_mechanism(mechanism_name, mission_context)
		Managers.mechanism:trigger_event("all_players_ready")
	end)
end

local function forget_boot_world()
	K.boot_level_seed = nil
	K.boot_mission_seed = nil
	K.boot_theme_tag = nil
end

function PLAY.is_replay_unit(unit)
	if unit == nil then
		return false
	end

	if unit == PLAY.local_unit then
		return true
	end

	return SP ~= nil and SP.is_our_unit(unit) == true
end

K.watched_interaction = {}

function PLAY.teammate_regen_progress(self, ...)
	return CLASS.PlayerHuskAbilityExtension.get_ability_resource_regen_progress(self, ...)
end

function PLAY.watched_stand_in()
	local eid = PLAY.pov_mode == "follow" and PLAY.follow_eid or nil
	local meta = eid and entity_meta[eid]

	if not meta or meta.is_viewer or not SP or not SP.unit_for then
		return nil
	end

	return SP.unit_for(eid)
end

function PLAY.note_watched_interaction(extension, unit)
	local watched = K.watched_interaction

	if unit ~= PLAY.watched_stand_in() then
		if watched.unit == unit then
			watched.unit = nil
		end

		return false
	end

	local target, target_node, focus, focus_node = extension:_find_interaction_object(unit)

	watched.unit = unit
	watched.target = target
	watched.target_node = target_node or 0
	watched.focus = focus
	watched.focus_node = focus_node or 0

	return true
end

function PLAY.watched_interaction_type(unit)
	local interactee = unit and ScriptUnit.has_extension(unit, "interactee_system")
	local interaction_type = interactee and interactee:interaction_type()

	if interaction_type == "none" then
		return nil
	end

	return interaction_type
end

K.prompt_methods = {
	"target_unit",
	"focus_unit",
	"show_interaction_ui",
	"show_counter_ui",
	"hud_description",
	"hud_extra_description",
	"hud_block_text",
	"interaction_progress",
}

K.shadow = {}

K.shadow_methods = {
	target_unit = function()
		return K.shadow.target
	end,
	focus_unit = function()
		return K.shadow.focus
	end,
	show_interaction_ui = function()
		return K.shadow.target ~= nil
	end,
	show_counter_ui = function()
		return false
	end,
	interaction_progress = function()
		return 0, 0, 0
	end,
	hud_description = function(self)
		local shadow = K.shadow
		local shown, interaction_type = shadow.shown, shadow.interaction_type

		if not shown or not interaction_type then
			return nil
		end

		return self:interaction(interaction_type):hud_description(self._unit, shown, shadow.node)
	end,
	hud_extra_description = function(self)
		local shadow = K.shadow
		local shown, interaction_type = shadow.shown, shadow.interaction_type
		local interaction = shown and interaction_type and self:interaction(interaction_type)

		if not interaction or not interaction.hud_extra_description then
			return nil
		end

		return interaction:hud_extra_description(self._unit, shown, shadow.node)
	end,
	hud_block_text = function(self)
		local shadow = K.shadow
		local shown, interaction_type = shadow.shown, shadow.interaction_type

		if not shown or not interaction_type then
			return nil
		end

		return self:interaction(interaction_type):hud_block_text(self._unit, shown)
	end,
}

function PLAY.shadow_interactor(extension, watched)
	local shadow = K.shadow
	local shown = watched.target or watched.focus

	shadow.target = watched.target
	shadow.focus = watched.focus
	shadow.shown = shown
	shadow.node = watched.target and watched.target_node or watched.focus_node
	shadow.interaction_type = PLAY.watched_interaction_type(shown)

	local methods, names = K.shadow_methods, K.prompt_methods

	for i = 1, #names do
		local name = names[i]

		rawset(extension, name, methods[name])
	end
end

function PLAY.unshadow_interactor(extension)
	for i = 1, #K.prompt_methods do
		rawset(extension, K.prompt_methods[i], nil)
	end
end

function PLAY.prompt_proxy(parent, owner)
	local proxy = K.prompt_proxy

	if proxy and K.prompt_proxy_parent == parent and K.prompt_proxy_owner == owner then
		return proxy
	end

	proxy = setmetatable({ player = function() return owner end }, { __index = function(self, key)
		local value = parent[key]

		if type(value) == "function" then
			local bound = function(_, ...)
				return parent[key](parent, ...)
			end

			rawset(self, key, bound)

			return bound
		end

		return value
	end })

	K.prompt_proxy, K.prompt_proxy_parent, K.prompt_proxy_owner = proxy, parent, owner

	return proxy
end

function PLAY.watched_interaction_prompt(func, element, ...)
	local stand_in = PLAY.watched_stand_in()

	if not stand_in then
		return func(element, ...)
	end

	local extension = ScriptUnit.has_extension(stand_in, "interactor_system")
	local watched = K.watched_interaction
	local owner = Managers.state.player_unit_spawn:owner(stand_in)

	if not extension or not owner or watched.unit ~= stand_in then
		element._show_interaction_hud = false

		return
	end

	local parent = element._parent
	local proxy = PLAY.prompt_proxy(parent, owner)

	PLAY.shadow_interactor(extension, watched)
	element._parent = proxy

	func(element, ...)

	element._parent = parent
	PLAY.unshadow_interactor(extension)
end

function PLAY.step_off_platform(unit)
	local locomotion = ScriptUnit.has_extension(unit, "locomotion_system")

	if locomotion and locomotion:get_parent_unit() ~= nil then
		locomotion:set_parent_unit(nil)

		return true
	end

	return false
end

function PLAY.drop_replay_passengers(units)
	if type(units) ~= "table" then
		return 0
	end

	local dropped = 0

	for unit in pairs(units) do
		if PLAY.is_replay_unit(unit) then
			units[unit] = nil
			dropped = dropped + 1
		end
	end

	return dropped
end

function PLAY.park_stray_bodies()
	local movement = SP.player_movement()
	local own = PLAY.local_unit

	if own and Unit.alive(own) then
		SP.park(movement, own, nil)
	else
		own = nil
	end

	for _, bot in pairs(SP.bots) do
		local unit = bot.unit

		if unit and Unit.alive(unit) then
			SP.park(movement, unit, own)
		end
	end
end

function PLAY.install_suppression()
	if suppression_installed then
		return
	end

	suppression_installed = true

	if mod.rec.world then
		mod.rec.world.install()
	end

	PLAY.replay_hook_safe(CLASS.PlayerUnitCameraExtension, "_evaluate_camera_tree", function(self)
		if suppress_active then
			PLAY.override_camera_node(self)
		end
	end)

	PLAY.replay_hook(CLASS.CameraHandler, "_update_follow", function(func, self, ...)
		if suppress_active then
			PLAY.refresh_camera_tree(rawget(self, "_camera_follow_unit"))
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.StateGameplay, "on_enter", function(func, self, parent, params, ...)
		if PLAY.state == "loading" and K.boot_level_seed then
			params.mechanism_data.level_seed = K.boot_level_seed
		end

		return func(self, parent, params, ...)
	end)

	PLAY.replay_hook_safe(CLASS.LoadingHost, "generate_mission_seed", function(self)
		if PLAY.state == "loading" and K.boot_mission_seed then
			self._mission_seed = K.boot_mission_seed
		end
	end)

	PLAY.replay_hook(require("scripts/foundation/managers/package/utilities/theme_package"), "level_resource_dependency_packages", function(func, level_name, theme_tag, ...)
		if PLAY.state == "loading" and K.boot_theme_tag then
			return func(level_name, K.boot_theme_tag, ...)
		end

		return func(level_name, theme_tag, ...)
	end)

	PLAY.replay_hook(CLASS.CameraHandler, "_camera_root_orientation", function(func, self, ...)
		if suppress_active and PLAY.maya_active() then
			return PLAY.maya_orientation()
		end

		if suppress_active and K.view_exit then
			return PLAY.view_exit_orientation(func(self, ...))
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.PlayerUnitFxExtension, "run_looping_sound", function(func, self, ...)
		if PLAY.own_body_hushed(rawget(self, "_unit")) then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.HudElementPlayerAbility, "_play_sound", function(func, self, ...)
		if suppress_active or PLAY.sealed then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook_safe(CLASS.PlayerUnitAbilityExtension, "init", function(self)
		if PLAY.state ~= "idle" then
			self.get_ability_resource_regen_progress = PLAY.teammate_regen_progress
		end
	end)

	local recharge = get_mod("audible_ability_recharge")

	if recharge and type(recharge.play_charge_sound) == "function" then
		PLAY.replay_hook(recharge, "play_charge_sound", function(func, ...)
			if suppress_active then
				return
			end

			return func(...)
		end)
	end

	PLAY.replay_hook(CLASS.InteracteeExtension, "show_marker", function(func, self, ...)
		if suppress_active and K.swept_pickups[rawget(self, "_unit")] then
			return false
		end

		return func(self, ...)
	end)

	PLAY.replay_hook_safe(CLASS.InteractorExtension, "fixed_update", function(self, unit)
		if suppress_active then
			PLAY.note_watched_interaction(self, unit)
		end
	end)

	PLAY.replay_hook(CLASS.HudElementInteraction, "_update_can_interact_target", function(func, self, ...)
		if suppress_active then
			return PLAY.watched_interaction_prompt(func, self, ...)
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.PacingManager, "update", function(func, self, ...)
		if suppress_active or PLAY.sealed then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.OutOfBoundsManager, "post_update", function(func, self, shared_state, ...)
		if suppress_active then
			PLAY.park_stray_bodies()
		end

		return func(self, shared_state, ...)
	end)

	PLAY.replay_hook(CLASS.Timer, "update", function(func, self, dt, ...)
		if K.clock_scale ~= 1 and rawget(self, "_name") == "gameplay" then
			return func(self, PLAY.frame_step(dt), ...)
		end

		return func(self, dt, ...)
	end)

	PLAY.replay_hook(CLASS.PlayerUnitLocomotionExtension, "set_parent_unit", function(func, self, unit, ...)
		if suppress_active and unit ~= nil and PLAY.is_replay_unit(rawget(self, "_unit")) then
			return
		end

		return func(self, unit, ...)
	end)

	PLAY.replay_hook(CLASS.MoveablePlatformExtension, "add_passenger", function(func, self, unit, ...)
		if suppress_active and PLAY.is_replay_unit(unit) then
			return
		end

		return func(self, unit, ...)
	end)

	PLAY.replay_hook(CLASS.MoveablePlatformExtension, "_add_bots_to_passengers", function(func, self, units, ...)
		if suppress_active then
			PLAY.drop_replay_passengers(units)
		end

		return func(self, units, ...)
	end)

	PLAY.replay_hook(CLASS.MoveablePlatformExtension, "_update_passengers", function(func, self, ...)
		if not suppress_active then
			return func(self, ...)
		end

		PLAY.drop_replay_passengers(rawget(self, "_passenger_units"))
		func(self, ...)
		PLAY.drop_replay_passengers(rawget(self, "_passenger_units"))
	end)

	PLAY.replay_hook(CLASS.MoveablePlatformExtension, "teleport_bots_to_node", function(func, self, ...)
		if suppress_active then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.HordeManager, "update", function(func, self, ...)
		if suppress_active or PLAY.sealed then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.TerrorEventManager, "update", function(func, self, ...)
		if suppress_active or PLAY.sealed then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.MinionSpawnerExtension, "update", function(func, self, ...)
		if suppress_active or PLAY.sealed then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.LuggableSynchronizerExtension, "fixed_update", function(func, self, ...)
		if suppress_active then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.HudElementWorldMarkers, "_calculate_markers", function(func, self, ...)
		if PLAY.attach_tag_units() then
			func(self, ...)
			PLAY.detach_tag_units()
		else
			func(self, ...)
		end

		HL.hide_watched_body_markers(self)
	end)

	PLAY.replay_hook(CLASS.HudElementSmartTagging, "_find_best_smart_tag_interaction", function(func, self, ...)
		local marker, unit, position = func(self, ...)

		if marker and PLAY.owns_marker(marker.id) then
			return nil, unit, position
		end

		return marker, unit, position
	end)

	PLAY.replay_hook_safe(CLASS.HumanInputHandler, "fixed_update", function(self, dt, t, frame)
		if not suppress_active then
			return
		end

		PLAY.drive_local_player(dt)

		if SP then
			SP.drive()
		end

		local cache = self._input_cache
		local lookup = self._action_lookup

		if not cache or not lookup then
			return
		end

		local index = self:_buffer_index(frame)

		PLAY.neutral_input(cache, lookup, index)

		if PLAY.pov_mode == "first_person" then
			PLAY.hold_recorded_orientation(self, cache, index)
		end
	end)

	PLAY.replay_hook(CLASS.ConstantElementChat, "update", PLAY.update_chat)
	PLAY.replay_hook(os, "date", PLAY.chat_date)
	PLAY.replay_hook(os, "time", PLAY.chat_time)

	PLAY.replay_hook(CLASS.PackageManager, "release", function(func, self, id, ...)
		if PLAY.state ~= "idle" then
			PLAY.hold_released_package(self, id)
		end

		return func(self, id, ...)
	end)

	PLAY.replay_hook_safe(require("scripts/extension_systems/animation/utilities/player_unit_animation_state"), "set_anim_state_machine", function(player_unit, first_person_unit, weapon_template)
		K.body_graph[player_unit] = weapon_template

		PLAY.note_unit_machines(player_unit, first_person_unit, weapon_template)
	end)

	PLAY.replay_hook(require("scripts/utilities/orientation"), "look_delta", function(func, ...)
		if suppress_active and PLAY.state == "playing" then
			func(...)

			return Vector3(0, 0, 0)
		end

		return func(...)
	end)

	PLAY.replay_hook_safe(CLASS.PlayerUnitLocomotionExtension, "fixed_update", function(self, unit, dt, t, frame)
		if not suppress_active then
			return
		end

		PLAY.apply_recorded_velocity(self, unit)
		PLAY.apply_recorded_body_yaw(self, unit)
	end)

	PLAY.replay_hook(CLASS.PlayerUnitLocomotionExtension, "post_update", function(func, self, unit, ...)
		if suppress_active then
			PLAY.hold_drawn_position(self, unit)
		end

		return func(self, unit, ...)
	end)

	PLAY.replay_hook(CLASS.PlayerUnitFirstPersonExtension, "update", function(func, self, unit, ...)
		if suppress_active and PLAY.third_person and unit == PLAY.local_unit and rawget(self, "_force_third_person_mode") ~= true then
			self._force_third_person_mode = true
		end

		return func(self, unit, ...)
	end)

	PLAY.replay_hook(CLASS.PlayerUnitHealthExtension, "add_damage", function(func, self, ...)
		if suppress_active and PLAY.is_replay_unit(self._unit) then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.PlayerUnitToughnessExtension, "add_damage", function(func, self, ...)
		if suppress_active and PLAY.is_replay_unit(self._unit) then
			return
		end

		return func(self, ...)
	end)

	local PlayerDeath = require("scripts/utilities/player_death")

	for _, method in ipairs({ "die", "knock_down" }) do
		PLAY.replay_hook(PlayerDeath, method, function(func, unit, ...)
			if (suppress_active and PLAY.is_replay_unit(unit)) or (unit ~= nil and unit == PLAY.left_body) then
				return
			end

			return func(unit, ...)
		end)
	end

	local RitualShield = require("scripts/components/ritual_shield")

	PLAY.replay_hook(RitualShield, "start_pulse", function(func, self, ...)
		self.replay_tick = PLAY.flow_tick or PLAY.tick
		self.replay_undone = nil

		return func(self, ...)
	end)

	PLAY.replay_hook(RitualShield, "start_dissolve", function(func, self, ...)
		if self.replay_undone then
			return
		end

		return func(self, ...)
	end)

	for method, call in pairs(K.guarded_anim_calls) do
		PLAY.replay_hook("AuthoritativePlayerUnitAnimationExtension", method, function(func, self, event_name, ...)
			if suppress_active and not PLAY.player_anim_allowed(self, call, event_name, ...) then
				return
			end

			return func(self, event_name, ...)
		end)
	end

	PLAY.replay_hook(CLASS.ChunkLodManager, "_get_raycast_parameters", function(func, self, ...)
		if not suppress_active or PLAY.state ~= "playing" then
			return func(self, ...)
		end

		local camera = spectator_camera()

		if not camera then
			return func(self, ...)
		end

		return SU.camera.position(camera), SU.camera.rotation(camera), self._raycast_lengths and self._raycast_lengths.free_flight or 10
	end)

	PLAY.replay_hook(CLASS.CharacterStateMachine, "_change_state", function(func, self, unit, dt, t, next_state, params, ...)
		if suppress_active and K.pinned_out_states[next_state]
			and (unit == PLAY.local_unit or (SP and SP.is_our_unit(unit))) then
			local current = self._state_current
			local current_name = current and current.name

			if current_name and current_name ~= "dummy" then
				if params then
					table.clear(params)
				end

				return
			end
		end

		return func(self, unit, dt, t, next_state, params, ...)
	end)

	PLAY.replay_hook(CLASS.PlayerUnitSpawnManager, "_on_player_soft_oob", function(func, self, unit, ...)
		if suppress_active and (unit == PLAY.local_unit or (SP and SP.is_our_unit(unit))) then
			return
		end

		return func(self, unit, ...)
	end)

	PLAY.replay_hook(CLASS.CompanionSpawnerExtension, "should_have_companion", function(func, self, ...)
		if PLAY.in_replay_world() then
			return false
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.CameraManager, "set_camera_node", function(func, self, viewport_name, tree_id, node_name, force_instant_transition, ...)
		if not force_instant_transition and PLAY.camera_cut_wanted() then
			return func(self, viewport_name, tree_id, node_name, true, ...)
		end

		return func(self, viewport_name, tree_id, node_name, force_instant_transition, ...)
	end)

	PLAY.replay_hook(CLASS.FadeSystem, "update", function(func, self, ...)
		local fade_system = PLAY.in_replay_world() and rawget(self, "_fade_system")

		if fade_system then
			Fade.update(fade_system, Vector3(0, 0, K.no_fade_height))

			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.DoorExtension, "close", function(func, self, ...)
		if suppress_active then
			return
		end

		return func(self, ...)
	end)

	PLAY.replay_hook(CLASS.DoorExtension, "open", function(func, self, ...)
		if suppress_active then
			return
		end

		return func(self, ...)
	end)
end

function PLAY.install_end_condition_hooks()
	local done = K.end_conditions_hooked

	if not done then
		done = {}
		K.end_conditions_hooked = done
	end

	for i = 1, #K.end_condition_classes do
		local class_name = K.end_condition_classes[i]
		local class_table = not done[class_name] and rawget(_G, "CLASS") and CLASS[class_name] or nil

		if type(class_table) == "table" and type(class_table.evaluate_end_conditions) == "function" then
			done[class_name] = true

			PLAY.replay_hook(class_table, "evaluate_end_conditions", function(func, self, ...)
				if suppress_active or PLAY.sealed then
					return false
				end

				return func(self, ...)
			end)
		end
	end
end

local function install_flow_guards()
	if type(rawget(_G, "FlowCallbacks")) ~= "table" then
		trace("FlowCallbacks is not available - puppet flow events cannot be guarded")

		return
	end

	local saved = flow_persist.originals

	if #saved > 0 then
		return
	end

	for i = 1, #FLOW_GUARDED do
		local name = FLOW_GUARDED[i]
		local orig = FlowCallbacks[name]

		if type(orig) == "function" then
			local wrapper

			wrapper = function(...)
				local params = ...

				if not flow_unit_ready(name, params) then
					FlowCallbacks.clear_return_value()

					return nil
				end

				return orig(...)
			end

			saved[#saved + 1] = { name, orig, wrapper }
			FlowCallbacks[name] = wrapper
		end
	end
end

local function begin_suppression()
	suppress_active = true

	local hooks = mod.rec.hooks

	if hooks then
		hooks.piece_gate = PLAY.piece_gate
	end

	install_flow_guards()

	local world = mod.rec.world

	if world then
		world.begin()
	end
	PLAY.install_flow_sound_watch()

	if HL then
		HL.configure(PLAY.hud_focus, function(eid)
			return entity_meta[eid]
		end, function(index)
			return RS.list[index]
		end, PLAY.hud_rows, P.unit_of)
		HL.install()
		HL.set_active(true)
	end

	if mod.rec.bar then
		mod.rec.bar.install()
	end

	if mod.rec.wheel then
		mod.rec.wheel.install()
	end

	Managers.state.pacing:set_enabled(false)

	PLAY.set_live_dialogue(false)

	P.slot_resolver = PLAY.slot_of_eid
	P.breed_looks = PLAY.header_looks(PLAY.meta and PLAY.meta.mission)
	P.look_applied_fn = PLAY.on_look_applied

	P.prepare_looks()

	Managers.state.minion_spawn:despawn_all_minions()

	local game_mode = Managers.state and Managers.state.game_mode

	if game_mode and game_mode.set_wants_single_threaded_physics then
		game_mode:set_wants_single_threaded_physics(true, "Replays")
	end

	local spawn_manager = Managers.state.player_unit_spawn

	if rawget(spawn_manager, "_num_available_bot_slots") == nil then
		PLAY.bot_slots_patched = spawn_manager

		spawn_manager._num_available_bot_slots = function()
			return 0
		end

		spawn_manager._queued_bots_n = 0
	end

	spawn_manager:remove_all_bots()

	local BotSpawning = require("scripts/managers/bot/bot_spawning")
	local synchronizer = Managers.bot:synchronizer_host()
	local num_bots = synchronizer and synchronizer:num_bots() or 0

	for _ = 1, num_bots do
		BotSpawning.despawn_best_bot()
	end
end

local function end_suppression()
	PLAY.set_clock_scale(1)

	local game_mode = Managers.state and Managers.state.game_mode

	if game_mode and game_mode.set_wants_single_threaded_physics then
		game_mode:set_wants_single_threaded_physics(false, "Replays")
	end

	suppress_active = false

	local hooks = mod.rec.hooks

	if hooks and hooks.piece_gate == PLAY.piece_gate then
		hooks.piece_gate = nil
	end

	K.driven_pieces = {}

	PLAY.unguard_crit_element()

	if HL then
		HL.set_active(false)
	end

	K.companion_tag_hud = nil
	PLAY.dog_eid = nil
	K.dog_hidden = nil

	PLAY.reset_view_style()
	PLAY.set_third_person(false)
	local world = mod.rec.world

	if world then
		world.finish()
	end

	remove_flow_guards()
	PLAY.remove_flow_sound_watch()

	if not PLAY.sealed and Managers.state and Managers.state.pacing then
		Managers.state.pacing:set_enabled(true)
	end

	if not PLAY.sealed then
		PLAY.set_live_dialogue(true)
	end

	local spawn_manager = PLAY.bot_slots_patched

	if spawn_manager then
		PLAY.bot_slots_patched = nil
		spawn_manager._num_available_bot_slots = nil
	end
end

local Sink = {}
Sink.__index = Sink

function PLAY.roster_name(index, slot)
	local info = PLAY.roster_entry(index, slot)

	return info and info.name or nil
end

function PLAY.roster_entry(index, slot)
	local info = index and RS.list[index]

	if info or not slot or slot <= 0 then
		return info
	end

	for i = 1, #RS.list do
		if RS.list[i].slot == slot then
			return RS.list[i]
		end
	end

	for i = 1, #RS.fallback do
		if RS.fallback[i].slot == slot then
			return RS.fallback[i]
		end
	end

	return nil
end

function PLAY.roster_of(meta)
	if not meta then
		return nil
	end

	local info = meta.roster_index and RS.list[meta.roster_index]

	if info then
		return info
	end

	if not meta.slot then
		return nil
	end

	for l = 1, 2 do
		local list = l == 1 and RS.list or RS.fallback

		for i = 1, #list do
			if list[i].slot == meta.slot then
				return list[i]
			end
		end
	end

	return nil
end

function Sink:on_player_info(index, slot, flags, name, archetype, breed, uid, chunks)
	local existing = RS.list[index]

	if existing and existing.uid == uid and existing.profile then
		if existing.name_slot == nil or (name and name ~= existing.name) then
			existing.name = name or existing.name
			existing.name_slot = slot ~= 0 and slot or existing.slot
		end

		return
	end

	local info = existing

	if not info then
		info = { index = index }
		RS.list[index] = info
	end

	if info.name_slot == nil or (name and name ~= info.name) then
		info.name_slot = slot ~= 0 and slot or info.slot
	end

	info.uid = uid
	info.name = name or info.name
	info.slot = slot ~= 0 and slot or info.slot
	info.archetype = archetype or info.archetype
	info.breed = breed or info.breed
	info.is_local = bit.band(flags, C.ROSTER_FLAG.LOCAL) ~= 0
	info.is_human = bit.band(flags, C.ROSTER_FLAG.HUMAN) ~= 0
	info.profile = info.profile or PLAY.unpack_roster_profile(chunks)

	PLAY.roster_channel = true
end

function Sink:on_player_account(index, account_id)
	local info = RS.list[index]

	if not info then
		info = { index = index }
		RS.list[index] = info
	end

	info.account_id = account_id

	if info.extras then
		PLAY.apply_player_extras(info)
	end
end

function Sink:on_player_crit(eid, value, shown)
	local meta = entity_meta[eid]

	if not meta then
		return
	end

	meta.crit = (value or 0) / 10000
	meta.crit_shown = shown == true
end

function PLAY.names_restated()
	local meta = PLAY.meta

	return type(meta) == "table" and (tonumber(meta.capture_version) or 0) >= C.NAME_RESTATED_SINCE
end

function PLAY.watched_crit()
	if PLAY.state ~= "playing" or PLAY.pov_mode == "free" then
		return nil
	end

	local meta = entity_meta[PLAY.view_eid() or -1]

	if not meta or meta.crit == nil or not meta.crit_shown then
		return nil
	end

	return meta.crit
end

function PLAY.install_crit_guard()
	local crit_mod = get_mod("show_crit_chance")

	if not crit_mod or PLAY.crit_guarded == crit_mod then
		return false
	end

	PLAY.crit_guarded = crit_mod

	return true
end

function PLAY.install_crit_answer()
	if K.crit_answer_hooked or not PLAY.crit_guarded then
		return false
	end

	K.crit_answer_hooked = true

	PLAY.replay_hook(require("scripts/utilities/attack/critical_strike"), "chance", function(func, ...)
		local chance = K.crit_answer

		if chance ~= nil then
			return chance
		end

		return func(...)
	end)

	return true
end

function PLAY.settle_crit_player()
	local crit_mod = PLAY.crit_guarded
	local player = local_player_safe()

	if not crit_mod or not player then
		return nil
	end

	if rawget(crit_mod, "_player") ~= player then
		crit_mod._player = player
	end

	return player
end

function PLAY.crit_let_go(player)
	local crit_mod = PLAY.crit_guarded

	if not crit_mod or rawget(crit_mod, "_player") ~= player then
		return false
	end

	local own = local_player_safe()
	local unit = own and own ~= player and own.player_unit

	crit_mod._player = unit and Unit.alive(unit) and own or {}

	return true
end

function PLAY.crit_guard(func, self, ...)
	local player = PLAY.settle_crit_player()

	if not PLAY.is_active() then
		return func(self, ...)
	end

	local unit = player and player.player_unit

	if not unit or not Unit.alive(unit) or not ScriptUnit.has_extension(unit, "buff_system") then
		PLAY.hide_crit(self)

		return
	end

	local chance = PLAY.watched_crit()

	if chance == nil then
		local result = func(self, ...)

		PLAY.hide_crit(self)

		return result
	end

	K.crit_answer = chance

	func(self, ...)

	K.crit_answer = nil
end

function K.crit_wrapper(self, ...)
	local class_table = getmetatable(self)
	local update = type(class_table) == "table" and rawget(class_table, "update") or nil

	if type(update) ~= "function" then
		return
	end

	return PLAY.crit_guard(update, self, ...)
end

function PLAY.guard_crit_element()
	local crit_mod = PLAY.crit_guarded

	if not crit_mod or type(crit_mod.get_hud_element) ~= "function" then
		return false
	end

	local element = crit_mod.get_hud_element()

	if type(element) ~= "table" or rawget(element, "__deleted") then
		return false
	end

	if rawget(element, "update") == K.crit_wrapper then
		return true
	end

	PLAY.unguard_crit_element()

	rawset(element, "update", K.crit_wrapper)

	K.crit_element = element

	return true
end

function PLAY.unguard_crit_element()
	local element = K.crit_element

	K.crit_element = nil

	PLAY.settle_crit_player()

	if type(element) == "table" and rawget(element, "update") == K.crit_wrapper then
		rawset(element, "update", nil)
	end
end

function PLAY.hide_crit(element)
	local widgets = rawget(element, "_widgets_by_name")
	local widget = widgets and widgets.crit_chance_indicator

	if widget and widget.style and widget.style.crit_chance_indicator_text then
		widget.style.crit_chance_indicator_text.visible = false
		widget.content.crit_chance_indicator_text = ""
	end
end

function Sink:on_player_action(eid, template, action, flags)
	local meta = entity_meta[eid]

	if not meta or type(template) ~= "string" then
		return
	end

	local ACTION_FLAG = C.ACTION_FLAG

	local name = type(action) == "string" and action or "none"

	if meta.action_name ~= name then
		meta.action_since = PLAY.time
	end

	meta.action_template = template
	meta.action_name = name

	local aiming = bit.band(flags or 0, ACTION_FLAG.ALT_FIRE) ~= 0

	if aiming and meta.alt_fire ~= true then
		meta.alt_fire_since = PLAY.time
	end

	meta.alt_fire = aiming
	meta.crouching = bit.band(flags or 0, ACTION_FLAG.CROUCHING) ~= 0
end

function Sink:on_player_extra(index, key, value)
	if type(key) ~= "string" or type(value) ~= "string" then
		return
	end

	local info = RS.list[index]

	if not info then
		info = { index = index }
		RS.list[index] = info
	end

	local extras = info.extras

	if not extras then
		extras = {}
		info.extras = extras
	end

	if extras[key] == value then
		return
	end

	extras[key] = value

	PLAY.apply_player_extras(info)
end

function PLAY.parse_true_level(text)
	if type(text) ~= "string" then
		return nil
	end

	local levels = nil

	for key, value in string.gmatch(text, "([%w_]+)=([%-%d%.e]+)") do
		local number = tonumber(value)

		if number then
			levels = levels or {}
			levels[key] = number
		end
	end

	return levels
end

K.platform_applied = {}
K.progression_delivered = {}
K.account_names = {}
K.havoc_ranks = {}
K.havoc_rank_keys = { "havoc_rank_cadence_high", "havoc_rank_all_time_high" }
K.presence_profiles = {}
K.presence_fills = {}

function PLAY.apply_player_extras(info)
	local extras = info.extras

	if not extras then
		return
	end

	local account_id = info.account_id

	if account_id and extras.platform and extras.platform_user_id
		and K.platform_applied[account_id] ~= extras.platform_user_id then
		local social = Managers.data_service and Managers.data_service.social
		local player_info = social and social:get_player_info_by_account_id(account_id)

		if player_info then
			player_info:set_platform(extras.platform)
			player_info:set_platform_user_id(extras.platform_user_id)

			K.platform_applied[account_id] = extras.platform_user_id
		end
	end

	if account_id and extras.havoc then
		PLAY.set_havoc_ranks(account_id, string.match(extras.havoc, "^(%d+);(%d+)$"))
	end

	local character_id = extras.character_id
	local progression = extras.progression or PLAY.progression_from_levels(extras.true_level)

	if character_id and progression then
		PLAY.deliver_progression(info, character_id, progression)
	end

	if account_id and extras.account_name then
		K.account_names[account_id] = extras.account_name
	end
end

function PLAY.set_havoc_ranks(account_id, weekly, all_time)
	weekly, all_time = tonumber(weekly), tonumber(all_time)
	weekly = weekly and weekly > 0 and weekly or nil
	all_time = all_time and all_time > 0 and all_time or nil

	if not weekly and not all_time then
		K.havoc_ranks[account_id] = nil

		return nil
	end

	local ranks = K.havoc_ranks[account_id]

	if not ranks then
		ranks = {}
		K.havoc_ranks[account_id] = ranks
	end

	ranks.havoc_rank_cadence_high = weekly
	ranks.havoc_rank_all_time_high = all_time

	return ranks
end

function PLAY.recorded_havoc_rank(entry, key)
	local own = rawget(entry, "_immaterium_entry")
	local account_id = type(own) == "table" and own.account_id
	local ranks = account_id and K.havoc_ranks[account_id]

	return ranks and ranks[key] or nil
end

function PLAY.install_havoc_rank_hook()
	if K.havoc_rank_hook_installed then
		return
	end

	K.havoc_rank_hook_installed = true

	for i = 1, #K.havoc_rank_keys do
		local key = K.havoc_rank_keys[i]

		PLAY.replay_hook(CLASS.PresenceEntryImmaterium, key, function(func, self, ...)
			local rank = func(self, ...)

			if rank ~= nil or next(K.havoc_ranks) == nil then
				return rank
			end

			local recorded = PLAY.recorded_havoc_rank(self, key)

			return recorded
		end)
	end
end

function PLAY.answer_recorded_profile(entry, account_id)
	local recorded = K.presence_profiles[account_id]
	local own = recorded and rawget(entry, "_immaterium_entry")
	local key_values = type(own) == "table" and own.key_values

	if type(key_values) ~= "table" or key_values.character_profile == recorded.key then
		return
	end

	if entry:is_myself() or entry:character_id() == recorded.character_id then
		return
	end

	K.presence_fills[entry] = { key_values = key_values, original = key_values.character_profile, mine = recorded.key }
	key_values.character_profile = recorded.key
end

function PLAY.install_presence_profile_hook()
	if K.presence_profile_hook_installed then
		return
	end

	K.presence_profile_hook_installed = true

	PLAY.replay_hook(CLASS.PresenceManager, "get_presence", function(func, self, account_id, ...)
		local entry, promise = func(self, account_id, ...)

		if entry and K.presence_profiles[account_id] then
			PLAY.answer_recorded_profile(entry, account_id)
		end

		return entry, promise
	end)
end

function PLAY.rank_text(rank)
	return rank and rank > 0 and tostring(rank) or "none"
end

function PLAY.plain_account_name(name)
	return (string.gsub(name, "^[\238\239][\128-\191][\128-\191] ", ""))
end

function PLAY.recorded_display_name(player_info, name, no_platform_icon)
	local plain = type(name) == "string" and PLAY.plain_account_name(name) or ""

	if plain ~= "" and plain ~= "N/A" and not string.find(plain, "[unknown]", 1, true) then
		return nil
	end

	local account_id = rawget(player_info, "_account_id")
	local recorded = account_id and K.account_names[account_id]

	if not recorded then
		return nil
	end

	return no_platform_icon and PLAY.plain_account_name(recorded) or recorded
end

function PLAY.install_account_name_hook()
	if K.account_name_hook_installed then
		return
	end

	K.account_name_hook_installed = true

	PLAY.replay_hook(CLASS.PlayerInfo, "user_display_name", function(func, self, use_stale, no_platform_icon, ...)
		local name, color = func(self, use_stale, no_platform_icon, ...)

		if next(K.account_names) == nil then
			return name, color
		end

		local recorded = PLAY.recorded_display_name(self, name, no_platform_icon)

		if recorded then
			return recorded, color
		end

		return name, color
	end)
end

function PLAY.parse_progression(text)
	if type(text) ~= "string" then
		return nil
	end

	local level, xp, in_level, needed, rank = string.match(text, "^(%-?%d+);(%-?%d+);(%-?%d+);(%-?%d+);(%-?%d+)$")

	level, xp = tonumber(level), tonumber(xp)

	if not level or not xp then
		return nil
	end

	return {
		currentLevel = level,
		currentXp = xp,
		currentXpInLevel = tonumber(in_level) or 0,
		neededXpForNextLevel = tonumber(needed) or 0,
	}, tonumber(rank) or 0
end

K.match_levels = {}
K.match_levels_n = -1

function PLAY.level_from_progression(progression, xp_table)
	local level, xp = progression.currentLevel, progression.currentXp
	local max_level = type(xp_table) == "table" and #xp_table or 0

	if max_level < 2 or level < max_level then
		return level
	end

	local top, below = tonumber(xp_table[max_level]), tonumber(xp_table[max_level - 1])

	if not top or not below or top <= below then
		return level
	end

	return max_level + math.floor(math.max(xp - top, 0) / (top - below))
end

function PLAY.match_level(character_id, xp_table)
	if character_id == nil then
		return nil
	end

	local levels = K.match_levels

	if K.match_levels_n ~= #RS.list or K.match_levels_xp ~= xp_table then
		K.match_levels_n = #RS.list
		K.match_levels_xp = xp_table

		for key in pairs(levels) do
			levels[key] = nil
		end

		for i = 1, #RS.list do
			local info = RS.list[i]
			local extras = info.extras
			local progression = extras and PLAY.parse_progression(extras.progression)

			if progression then
				local level = PLAY.level_from_progression(progression, xp_table)

				if extras.character_id then
					levels[extras.character_id] = level
				end

				if info.is_local then
					levels.own = level
				end
			end
		end

		local player = Managers.player:local_player_safe(1)
		local profile = player and player:profile()

		levels.own_id = profile and profile.character_id or nil
	end

	local level = levels[character_id]

	if level == nil and character_id == levels.own_id then
		return levels.own
	end

	return level
end

function PLAY.progression_from_levels(text)
	local levels = PLAY.parse_true_level(text)

	if not levels or not levels.current_level or not levels.current_xp then
		return nil
	end

	return string.format("%d;%d;%d;%d;%d", math.floor(levels.current_level), math.floor(levels.current_xp),
		math.floor(levels.remaining_xp or 0), math.floor(levels.needed_xp or -1), math.floor(levels.havoc_rank or 0))
end

function PLAY.live_progression(account_id, character_id)
	return mod.rec.recorder.progression_of(account_id, character_id)
end

function PLAY.live_havoc_ranks(account_id, weekly, all_time)
	local text = mod.rec.recorder.havoc_ranks_of(account_id)

	if type(text) ~= "string" then
		return weekly, all_time
	end

	local live_weekly, live_all_time = string.match(text, "^(%d+);(%d+)$")

	live_weekly, live_all_time = tonumber(live_weekly), tonumber(live_all_time)

	return live_weekly and live_weekly > 0 and live_weekly or weekly,
		live_all_time and live_all_time > 0 and live_all_time or all_time
end

function PLAY.deliver_profile(character, progression)
	local ProfileUtils = require("scripts/utilities/profile_utils")

	return ProfileUtils.backend_profile_data_to_profile({ character = character, progression = progression })
end

function PLAY.deliver_presence(account_id, character, progression, rank, all_time)
	local key_values = {
		character_id = { value = character.id },
		character_profile = {
			value = cjson.encode({ character = character, _embedded = { progression = progression } }),
			hash = "replay",
		},
		havoc_rank_cadence_high = { value = PLAY.rank_text(rank) },
		havoc_rank_all_time_high = { value = PLAY.rank_text(all_time) },
	}

	if account_id ~= "" then
		K.presence_profiles[account_id] = { character_id = character.id, key = key_values.character_profile }
	end

	local entry = CLASS.PresenceEntryImmaterium:new("", "", account_id)
	local own = rawget(entry, "_immaterium_entry")

	own.last_update = math.huge
	own.key_values = key_values

	entry:update_with({
		account_id = account_id,
		account_name = "",
		last_update = 0,
		platform = "",
		platform_user_id = "",
		status = "ONLINE",
		key_values = key_values,
	})
end

function PLAY.deliver_progression(info, character_id, text)
	if K.progression_delivered[character_id] == text then
		return false
	end

	local progression, rank = PLAY.parse_progression(text)

	if not progression then
		return false
	end

	K.progression_delivered[character_id] = text

	local account_id = info.account_id

	if account_id and not (info.extras and info.extras.havoc) then
		PLAY.set_havoc_ranks(account_id, rank, nil)
	end

	local ranks = account_id and K.havoc_ranks[account_id]
	local weekly = ranks and ranks.havoc_rank_cadence_high or nil
	local all_time = ranks and ranks.havoc_rank_all_time_high or nil
	local live = PLAY.parse_progression(PLAY.live_progression(account_id, character_id))

	if live then
		progression = live
		weekly, all_time = PLAY.live_havoc_ranks(account_id, weekly, all_time)
	end

	progression.id = character_id
	progression.type = "character"

	local character = { id = character_id, name = type(info.name) == "string" and info.name or "" }

	PLAY.deliver_profile(character, progression)
	PLAY.deliver_presence(account_id or "", character, progression, weekly, all_time)

	return true
end

function PLAY.forget_deliveries()
	for character_id in pairs(K.progression_delivered) do
		K.progression_delivered[character_id] = nil
	end

	for account_id in pairs(K.account_names) do
		K.account_names[account_id] = nil
	end

	for account_id in pairs(K.havoc_ranks) do
		K.havoc_ranks[account_id] = nil
	end

	for account_id in pairs(K.presence_profiles) do
		K.presence_profiles[account_id] = nil
	end

	for entry, fill in pairs(K.presence_fills) do
		if fill.key_values.character_profile == fill.mine then
			fill.key_values.character_profile = fill.original
		end

		K.presence_fills[entry] = nil
	end
end

function Sink:on_roster(kind, index, value)
	if kind == C.ROSTER_OP.BIND then
		if not RS.list[index] then
			return
		end

		RS.bind[value] = index

		local meta = entity_meta[value]

		if meta then
			meta.roster_index = index
		end
	elseif kind == C.ROSTER_OP.LEAVE then
		for i = 1, #player_eids do
			local eid = player_eids[i]
			local meta = entity_meta[eid]

			if meta and meta.gone then
				local by_index = meta.roster_index ~= nil and meta.roster_index == index
				local by_slot = meta.roster_index == nil and meta.slot == value

				if by_index or by_slot then
					entity_meta[eid] = nil
				end
			end
		end
	end
end

function PLAY.apply_history(eid, event, tick)
	if type(event) == "string" then
		P.anim_event(eid, nil, event)
	else
		P.anim_event(eid, event)
	end

	P.puppets[eid].event_tick = tick
end

function PLAY.last_anim_tick(meta)
	return meta.last_anim and meta.last_anim_tick or meta.restate_tick or P.tick
end

function PLAY.age_bodies()
	for eid, puppet in pairs(P.puppets) do
		if puppet.unit and (puppet.etype == ETYPE.MINION or puppet.etype == ETYPE.COMPANION) then
			local meta = entity_meta[eid]
			local pose = puppet.posed and meta and meta.pose
			local since = math.max(puppet.event_tick or -1, pose and pose.tick or -1)

			if since >= 0 then
				P.age_body(puppet, (P.tick - since) * PLAY.tick_period)
			end
		end
	end
end

function PLAY.replay_history(eid)
	local LS = mod.rec.levelstate

	if not PLAY.silent or P.pose_restore_allowed or not LS then
		return
	end

	LS.build_until(P.tick)

	P.puppets[eid].caught_up = LS.history_before(eid, P.tick, PLAY.apply_history) > 0
end

function Sink:on_spawn(eid, etype, name, x, y, z, yaw, pitch, roll)
	local px, py, pz = x * POS_INV, y * POS_INV, z * POS_INV
	local pyaw = yaw * ANG_INV
	local meta = entity_meta[eid]

	if not meta then
		meta = { etype = etype, name = name }
		entity_meta[eid] = meta

		if etype == ETYPE.PLAYER or etype == ETYPE.PLAYER_LOCAL then
			meta.roster_index = RS.bind[eid]
			meta.slot = tonumber(string.match(tostring(name or ""), "slot(%d+)"))

			local info = PLAY.roster_of(meta)

			for i = 1, #player_eids do
				local other = player_eids[i]
				local other_meta = other ~= eid and entity_meta[other] or nil

				if other_meta and other_meta.gone and other_meta.slot == meta.slot then
					entity_meta[other] = nil
				end
			end

			player_eids[#player_eids + 1] = eid
			meta.is_player = true
			meta.slot = meta.slot or (info and info.slot)
			meta.player_name = info and info.name
			meta.is_local = etype == ETYPE.PLAYER_LOCAL
			meta.is_viewer = ((meta.is_local or (info and info.is_local)) and profile_persist.original ~= nil) or nil

			if meta.is_viewer and not PLAY.silent then
				PLAY.fresh_own_graph()
			end
		end
	end

	if etype == ETYPE.PROP and type(name) == "string" and string.find(name, K.smoke_cloud_name, 1, true) then
		if K.smoke_heights[eid] == nil then
			K.smoke_heights_n = K.smoke_heights_n + 1
		end

		K.smoke_heights[eid] = pz

		PLAY.note_cloud(eid)
	end

	if meta.is_player and PLAY.height_repair_wanted() then
		meta.raw_z = pz
		pz = PLAY.repaired_height(meta, px, py, pz)
	end

	meta.fx_x = px
	meta.fx_y = py
	meta.fx_z = pz
	meta.fx_yaw = pyaw

	local existing = P.get(eid)

	if existing then
		meta.snapshot_tick = P.tick

		if PLAY.silent then
			P.snap(eid, px, py, pz, pyaw)
		else
			P.set_target(eid, px, py, pz, pyaw)
		end

		return
	end

	if etype == ETYPE.COMPANION then
		P.spawn_companion(eid, name, px, py, pz, pyaw)
	elseif etype == ETYPE.MINION then
		if P.spawn_minion(eid, name, px, py, pz, pyaw) then
			PLAY.replay_history(eid)

			if meta.look then
				P.set_minion_look(eid, meta.look)
			end

			if meta.mats or meta.ailment or meta.wounds then
				PLAY.reapply_body_effects(eid, meta)
			end
		end
	elseif etype == ETYPE.PROP or etype == ETYPE.PICKUP or etype == ETYPE.PROJECTILE then
		if PLAY.prop_is_ours(name) then
			P.spawn_prop(eid, name, px, py, pz, pyaw)
			PLAY.note_pickup_prop(eid, name)
		end

		if etype == ETYPE.PROP and PLAY.luggable_pickups()[name] then
			K.luggable_eids[eid] = name
		end
	elseif etype == ETYPE.PLAYER or etype == ETYPE.PLAYER_LOCAL then
		local info = PLAY.roster_of(meta)

		P.spawn_player(eid, info and info.profile, px, py, pz, pyaw, info and info.breed, meta.is_viewer)
	end
end

K.smoke_cloud_name = "smoke_fog"
K.smoke_heights = {}
K.smoke_heights_n = 0
K.smoke_height_slack = 0.0015
K.smoke_reach = 2
K.height_repair_before = 44

function PLAY.height_repair_wanted()
	local meta = PLAY.meta
	local mission = type(meta) == "table" and meta.mission

	return type(mission) == "table" and mission.is_server == true
		and (tonumber(meta.capture_version) or 0) < K.height_repair_before
end

function PLAY.walkable_height(x, y, z)
	local half = K.smoke_reach * 0.5
	local nav_world = Managers.state.nav_mesh:nav_world()
	local altitude = GwNavQueries.triangle_from_position(nav_world, Vector3(x, y, z + half), half + 0.25, half + 0.2)

	return type(altitude) == "number" and altitude == altitude and altitude or nil
end

function PLAY.repaired_height(meta, x, y, z)
	local flattened = false

	if K.smoke_heights_n > 0 then
		local slack = K.smoke_height_slack

		for _, cloud_z in pairs(K.smoke_heights) do
			if math.abs(z - cloud_z) < slack then
				flattened = true

				break
			end
		end
	end

	if not flattened then
		meta.height_fix = nil

		return z
	end

	local ground = PLAY.walkable_height(x, y, z)

	if ground then
		meta.height_fix = ground - z

		return ground
	end

	return z + (meta.height_fix or 0)
end

K.clouds = {}
K.cloud_units = {}
K.cloud_stopped = {}
K.cloud_context = {}
K.cloud_constants = {}
K.cloud_search_keys = 64
K.cloud_stand_in = {}
K.cloud_stand_in.__index = K.cloud_stand_in
K.cloud_system = {
	_is_server = false,
	_unit_to_extension_map = K.cloud_units,
	_stopped_particles_map = K.cloud_stopped,
	_unit_has_buff_list = {},
	_unit_los_blocking_list = {},
	_has_los_blocker = false,
	_extensions = {},
	_update_list = {},
	_profiler_names = {},
	_staggered_update_iterators = {},
}

function K.cloud_stand_in:remaining_duration()
	local fade_at = self.fade_at

	if not fade_at then
		return math.huge
	end

	return fade_at - PLAY.time
end

function K.cloud_stand_in:effect_remaining_duration()
	return self:remaining_duration() - self.effect_fade
end

K.cloud_effect_fade_default = 4

function PLAY.note_cloud_spawn(map, spawn)
	local unit_name = type(spawn) == "table" and rawget(spawn, "unit_name")

	if type(unit_name) == "string" then
		local parameters = rawget(spawn, "unit_template_parameters")

		map[unit_name] = type(parameters) == "table" and rawget(parameters, "effect_fade_duration") or nil
	end
end

function PLAY.cloud_effect_fade(name)
	local map = K.cloud_effect_fades

	if not map then
		map = {}

		for _, template in pairs(require("scripts/settings/projectile/player_projectile_templates")) do
			local damage = type(template) == "table" and rawget(template, "damage")

			if type(damage) == "table" then
				for _, kind in pairs(damage) do
					PLAY.note_cloud_spawn(map, type(kind) == "table" and rawget(kind, "spawn_unit"))
				end
			end
		end

		for _, template in pairs(require("scripts/settings/equipment/weapon_templates/weapon_templates")) do
			local shout = type(template) == "table" and rawget(template, "weapon_shout_spawn_unit")

			PLAY.note_cloud_spawn(map, type(shout) == "table" and rawget(shout, "spawn_unit"))
		end

		K.cloud_effect_fades = map
	end

	return map[name] or K.cloud_effect_fade_default
end

function PLAY.note_cloud(eid)
	local cloud = K.clouds[eid]

	if not cloud then
		local meta = entity_meta[eid]

		cloud = setmetatable({ is_expired = false, seen_tick = P.tick or 0, effect_fade = PLAY.cloud_effect_fade(meta and meta.name) }, K.cloud_stand_in)
		K.clouds[eid] = cloud
	end

	return cloud
end

function PLAY.forget_cloud(eid)
	local cloud = K.clouds[eid]

	if not cloud then
		return
	end

	K.clouds[eid] = nil

	local unit = cloud.unit

	if unit ~= nil then
		K.cloud_units[unit] = nil
		K.cloud_stopped[unit] = nil
	end
end

function PLAY.reset_clouds()
	for eid in pairs(K.clouds) do
		K.clouds[eid] = nil
	end

	for unit in pairs(K.cloud_units) do
		K.cloud_units[unit] = nil
	end

	for unit in pairs(K.cloud_stopped) do
		K.cloud_stopped[unit] = nil
	end
end

function Sink:on_cloud(eid, tick)
	local cloud = PLAY.note_cloud(eid)

	cloud.fade_at = tick == C.CLOUD_ENDLESS and math.huge or tick * PLAY.tick_period
	cloud.searched = true
end

function PLAY.named_upvalue(fn, name, depth)
	local inner = nil
	local i = 1

	while true do
		local key, value = debug.getupvalue(fn, i)

		if key == nil then
			break
		end

		if key == name then
			return value
		end

		if type(value) == "function" then
			inner = inner or {}
			inner[#inner + 1] = value
		end

		i = i + 1
	end

	if inner and depth < 2 then
		for j = 1, #inner do
			local value = PLAY.named_upvalue(inner[j], name, depth + 1)

			if value ~= nil then
				return value
			end
		end
	end

	return nil
end

function PLAY.cloud_constant(name)
	local known = K.cloud_constants[name]

	if known ~= nil then
		return known or nil
	end

	local value = false

	local class = CLASS.SmokeFogSystem
	local found = type(class) == "table" and PLAY.named_upvalue(class.update, name, 0)

	if type(found) == "number" then
		value = found
	end

	K.cloud_constants[name] = value

	return value or nil
end

function K.cloud_probe_skip()
end

K.cloud_probe = setmetatable({
	eid = 0,
	tick = 0,
	from_tick = 0,
	found = false,
	despawn_tick = false,
	on_spawn = function(self, eid, etype, name)
		if eid == self.eid and type(name) == "string" and string.find(name, K.smoke_cloud_name, 1, true) then
			self.found = true
		end
	end,
	on_despawn = function(self, eid)
		if eid == self.eid and not self.despawn_tick and self.tick >= self.from_tick then
			self.despawn_tick = self.tick
		end
	end,
}, {
	__index = function()
		return K.cloud_probe_skip
	end,
})

function PLAY.find_cloud_fade(eid, cloud)
	local reader = PLAY.reader
	local keys = reader and reader.keyframes
	local delay = PLAY.cloud_constant("DELETE_AFTER_DURATION_TIMER")

	if not delay or type(keys) ~= "table" then
		return false
	end

	local now_tick = PLAY.tick or 0
	local first = nil

	for i = 1, #keys do
		if keys[i].tick > now_tick then
			first = i

			break
		end
	end

	if not first then
		return false
	end

	local probe = K.cloud_probe
	local cursor = R.cursor(reader, first > 1 and keys[first - 1].offset or reader.stream_offset)
	local skip = R.unheard(cursor, probe)

	probe.eid = eid
	probe.from_tick = cloud.seen_tick or 0
	probe.despawn_tick = false

	if not R.next_frame(cursor) then
		return false
	end

	local gone = nil

	for i = first, math.min(#keys, first + K.cloud_search_keys - 1) do
		probe.found = false
		probe.tick = keys[i].tick
		cursor.pos = keys[i].offset

		local tick, _, w, frame_end = R.next_frame(cursor)

		if not tick or not R.dispatch(cursor, w, frame_end, probe, skip) then
			return false
		end

		if not probe.found then
			gone = i

			break
		end
	end

	if not gone then
		return false
	end

	local limit = keys[gone].tick

	probe.despawn_tick = false
	cursor.pos = gone > 1 and keys[gone - 1].offset or reader.stream_offset

	while not probe.despawn_tick do
		local tick, _, w, frame_end = R.next_frame(cursor)

		if not tick or tick > limit then
			break
		end

		probe.tick = tick

		if not R.dispatch(cursor, w, frame_end, probe, skip) then
			break
		end
	end

	if not probe.despawn_tick then
		return false
	end

	cloud.fade_at = probe.despawn_tick * PLAY.tick_period - delay

	return true
end

function PLAY.update_clouds()
	local clouds = K.clouds
	local map = K.cloud_units
	local stopped = K.cloud_stopped

	for eid, cloud in pairs(clouds) do
		local unit = P.unit_of(eid)

		if not unit or not Unit.alive(unit) then
			unit = nil
		end

		if cloud.unit ~= unit then
			if cloud.unit ~= nil then
				map[cloud.unit] = nil
				stopped[cloud.unit] = nil
			end

			cloud.unit = unit
			cloud.is_expired = false

			if unit ~= nil then
				map[unit] = cloud
			end
		end

		if unit ~= nil and not cloud.searched then
			cloud.searched = true

			PLAY.find_cloud_fade(eid, cloud)
		end
	end

	CLASS.SmokeFogSystem.update(K.cloud_system, K.cloud_context, 0, PLAY.time)
end

function PLAY.projectile_template_for(unit_name)
	local lookup = K.projectile_templates

	if not lookup then
		lookup = {}
		K.projectile_templates = lookup

		local templates = require("scripts/settings/projectile/projectile_templates")
		local MasterItems = require("scripts/backend/master_items")
		local claimed = {}

		for _, template in pairs(templates) do
			local unit = rawget(template, "unit_name")
			local item_name = rawget(template, "item_name")

			if not unit and item_name then
				local item = MasterItems.get_item(item_name)

				unit = item and rawget(item, "base_unit") or nil
			end

			if type(unit) == "string" then
				claimed[unit] = (claimed[unit] or 0) + 1
				lookup[unit] = template
			end
		end

		for unit, count in pairs(claimed) do
			if count > 1 then
				lookup[unit] = false
			end
		end
	end

	return lookup[unit_name] or nil
end

function PLAY.end_projectile(eid, unit_name)
	local template = PLAY.projectile_template_for(unit_name)

	if not template then
		return false
	end

	local unit = P.unit_of(eid)

	if not unit or not Unit.alive(unit) then
		return false
	end

	rawget(CLASS.ProjectileFxExtension, "destroy")({
		_unit = unit,
		_world = P.world,
		_projectile_template = template,
		_effects = {},
		_detached_particles = {},
		_looping_playing_ids = {},
	})

	return true
end

function Sink:on_despawn(eid)
	local ended = entity_meta[eid]

	if ended and (ended.etype == ETYPE.PROJECTILE or ended.etype == ETYPE.PROP) and not PLAY.silent then
		PLAY.end_projectile(eid, ended.name)
	end

	if K.smoke_heights[eid] ~= nil then
		K.smoke_heights[eid] = nil
		K.smoke_heights_n = K.smoke_heights_n - 1
	end

	PLAY.forget_cloud(eid)

	local meta = entity_meta[eid]

	if K.orphan_fx_n > 0 then
		for pid, entry in pairs(K.orphan_fx) do
			if entry.eid == eid then
				PLAY.drop_orphan_fx(pid)
			end
		end
	end

	PLAY.stop_loops_for_entity(eid)

	if not (meta and meta.is_player and meta.state == "dead") then
		PLAY.silence_entity_sounds(eid)
	end

	if meta and meta.killed and not PLAY.silent then
		if P.make_corpse(eid, PLAY.time, meta.death) then
			entity_meta[eid] = nil

			return
		end
	end

	P.despawn(eid)

	if meta and meta.is_player then
		meta.gone = true
		meta.state = "dead"

		return
	end

	entity_meta[eid] = nil
end

function Sink:on_move(eid, dx, dy, dz, yaw)
	local meta = entity_meta[eid]

	if meta and meta.fx_x then
		meta.fx_x = meta.fx_x + dx * POS_INV
		meta.fx_y = meta.fx_y + dy * POS_INV
		meta.fx_z = meta.fx_z + dz * POS_INV
		meta.fx_yaw = yaw * ANG_INV
	end

	local raw_z = meta and meta.raw_z

	if raw_z then
		raw_z = raw_z + dz * POS_INV
		meta.raw_z = raw_z
	end

	local puppet = P.get(eid)

	if not puppet then
		return
	end

	local tx, ty, tz = puppet.tx + dx * POS_INV, puppet.ty + dy * POS_INV, puppet.tz + dz * POS_INV

	if raw_z then
		tz = PLAY.repaired_height(meta, tx, ty, raw_z)
	end

	P.set_target(eid, tx, ty, tz, yaw * ANG_INV)
end

function Sink:on_move_abs(eid, x, y, z, yaw)
	local px, py, pz = x * POS_INV, y * POS_INV, z * POS_INV
	local meta = entity_meta[eid]

	if meta and meta.raw_z then
		meta.raw_z = pz
		pz = PLAY.repaired_height(meta, px, py, pz)
	end

	P.set_target(eid, px, py, pz, yaw * ANG_INV)

	if meta then
		meta.fx_x = px
		meta.fx_y = py
		meta.fx_z = pz
		meta.fx_yaw = yaw * ANG_INV
	end
end

function PLAY.door_system()
	local cached = K.door_system

	if cached == nil then
		cached = Managers.state.extension:system("door_system") or false
		K.door_system = cached
	end

	return cached or nil
end

function PLAY.door_pose(door, extension, animate)
	local anim = extension._anim_data[extension._current_state]
	local event = anim and anim.event

	if not event or not Unit.has_animation_state_machine(door) or not Unit.has_animation_event(door, event) then
		return
	end

	local variable = Unit.animation_find_variable(door, "anim_duration")

	if variable then
		Unit.animation_set_variable(door, variable, animate and anim.duration or 0.1)
	end

	Unit.animation_event(door, event)
end

function PLAY.snap_door(level_index)
	local system = PLAY.door_system()
	local door = system and mod.rec.world.level_unit(level_index)
	local extension = door and system._unit_to_extension_map[door]

	if not extension then
		return false
	end

	PLAY.door_pose(door, extension, false)

	return true
end

function PLAY.apply_door(level_index, state_id, animate)
	local system = PLAY.door_system()
	local door = system and mod.rec.world.level_unit(level_index)
	local extension = door and system._unit_to_extension_map[door]

	if not extension then
		return false
	end

	local LS = mod.rec.levelstate

	if LS then
		LS.remember_door(level_index, extension._current_state ~= "none" and extension._current_state or extension._start_state)
	end

	if LS and P.tick > 0 then
		LS.remember_anim(level_index, door)
	end

	system:rpc_sync_door_state(nil, level_index, state_id, animate == true)
	PLAY.door_pose(door, extension, animate == true)

	return true
end

function Sink:on_door(level_index, state_id, animate)
	local LS = mod.rec.levelstate
	local seq = LS and LS.next_seq(P.tick)

	if PLAY.silent and LS and LS.holds_other() then
		return
	end

	if LS then
		LS.note((LS.door_group(level_index)), seq)
	end

	PLAY.apply_door(level_index, state_id, not PLAY.silent and animate or false)
end

function PLAY.interactee_system()
	local cached = K.interactee_system

	if cached == nil then
		cached = Managers.state.extension:system("interactee_system") or false
		K.interactee_system = cached
	end

	return cached or nil
end

function PLAY.local_object_id()
	local unit = PLAY.local_unit

	return unit and Unit.alive(unit) and Managers.state.unit_spawner:game_object_id(unit) or nil
end

function Sink:on_interact(kind, unit_id, is_level_unit, value, eid)
	PLAY.note_interactor(kind, unit_id, is_level_unit, value, eid)

	local LS = mod.rec.levelstate
	local seq = LS and LS.next_seq(P.tick)

	if PLAY.silent and (kind == C.INTERACT_OP.STARTED or (LS and LS.holds_other())) then
		return
	end

	if LS then
		LS.note((LS.interact_group(kind, unit_id, is_level_unit)), seq)
	end

	PLAY.apply_interact(kind, unit_id, is_level_unit, value)
end

K.interactors = { [true] = {}, [false] = {} }

function PLAY.set_interaction(eid, interaction)
	local meta = eid and entity_meta[eid]

	if meta then
		meta.interaction = interaction
	end
end

function PLAY.note_interactor(kind, unit_id, is_level_unit, value, eid)
	local by_unit = K.interactors[is_level_unit == true]

	if kind == C.INTERACT_OP.STARTED then
		if entity_meta[eid] then
			by_unit[unit_id] = eid

			PLAY.set_interaction(eid, C.INTERACT_TYPES[value])
		end
	elseif kind == C.INTERACT_OP.STOPPED then
		local known = by_unit[unit_id]

		by_unit[unit_id] = nil

		PLAY.set_interaction(eid, nil)
		PLAY.set_interaction(known, nil)
	end
end

function PLAY.apply_interact(kind, unit_id, is_level_unit, value)
	local system = PLAY.interactee_system()
	local unit = system and is_level_unit and mod.rec.world.level_unit(unit_id)

	if not unit or not system._unit_to_extension_map[unit] then
		return false
	end

	local LS = mod.rec.levelstate

	if LS then
		LS.remember_interact(kind, unit_id, is_level_unit, system._unit_to_extension_map[unit])
	end

	if kind == C.INTERACT_OP.STARTED then
		local interactor = PLAY.local_object_id()

		if not interactor then
			return false
		end

		system:rpc_interaction_started(nil, unit_id, true, interactor)
	elseif kind == C.INTERACT_OP.STOPPED then
		system:rpc_interaction_stopped(nil, unit_id, true, -1, value)
	elseif kind == C.INTERACT_OP.SET_ACTIVE then
		system:rpc_interaction_set_active(nil, unit_id, true, value == 1)
	elseif kind == C.INTERACT_OP.SET_MISSING then
		system:rpc_interaction_set_missing_player(nil, unit_id, true, value == 1)
	elseif kind == C.INTERACT_OP.ELECTRIFIED then
		system:rpc_interaction_set_electrified(nil, unit_id, true, value == 1)
	else
		return false
	end

	return true
end

function PLAY.hazard_extension(level_index)
	local unit = mod.rec.world.level_unit(level_index)

	return unit and ScriptUnit.has_extension(unit, "hazard_prop_system") or nil
end

function PLAY.as_client(extension, fn, ...)
	local was = rawget(extension, "_is_server")

	extension._is_server = false

	fn(extension, ...)

	extension._is_server = was
end

function Sink:on_hazard(level_index, kind, value)
	if type(value) ~= "string" then
		return
	end

	local extension = PLAY.hazard_extension(level_index)

	if not extension then
		return
	end

	if kind == C.HAZARD.STATE then
		if extension:current_state() ~= value then
			PLAY.as_client(extension, extension.set_current_state, value)
		end
	elseif kind == C.HAZARD.CONTENT then
		if extension:content() ~= value then
			PLAY.as_client(extension, extension.set_content, value)
		end
	end
end

K.flows_fired = {}
K.shown_shields = {}

function PLAY.fire_level_flow(tick, level_id, name)
	local key = tick .. ":" .. level_id .. ":" .. name

	if K.flows_fired[key] then
		return
	end

	K.flows_fired[key] = tick

	local spawner = Managers.state.unit_spawner
	local level = spawner and spawner.level_by_index and spawner:level_by_index(level_id)

	if level then
		PLAY.flow_tick = tick

		Level.trigger_event(level, name)

		PLAY.flow_tick = nil

		mod.rec.levelstate.date_flow_anims(tick)
	end
end

function PLAY.ritual_raised(tick)
	for key, at in pairs(K.flows_fired) do
		if at <= tick and string.find(key, ":heresy_event_start", 1, true) then
			return true
		end
	end

	return false
end

function PLAY.rebuild_ritual_shields(tick)
	local system = Managers.state.extension:system("component_system")
	local units = system:get_units_from_component_name("RitualShield")
	local raised = nil

	for i = 1, #units do
		local unit = units[i]
		local shield = system:get_components(unit, "RitualShield")[1]

		if shield and shield.replay_tick and shield.replay_tick > tick then
			local stopped = shield._pulse_done and shield._dissolve_done
			local slot = shield._material_slot_name

			shield.replay_tick = nil
			shield.replay_undone = true
			shield._pulse_timer = nil
			shield._pulse_done = false
			shield._dissolve_timer = nil
			shield._dissolve_done = false

			Unit.set_scalar_for_material(unit, slot, "pulse_on_off", 0)
			Unit.set_scalar_for_material(unit, slot, shield._pulse_variable_name, 0)
			Unit.set_scalar_for_material(unit, slot, shield._dissolve_variable_name, math.ease_in_exp(-1))

			if stopped then
				ScriptUnit.extension(unit, "component_system"):enable_component_update(shield.guid)
			end
		end

		if shield and shield.replay_undone then
			if raised == nil then
				raised = PLAY.ritual_raised(tick)
			end

			K.shown_shields[unit] = raised and shield or nil

			Unit.set_unit_visibility(unit, raised)
		end
	end
end

function PLAY.hold_ritual_shields()
	for unit, shield in pairs(K.shown_shields) do
		if shield.replay_undone then
			Unit.set_unit_visibility(unit, true)
		else
			K.shown_shields[unit] = nil
		end
	end
end

function PLAY.fire_skipped_flows(LS, tick)
	local fired = K.flows_fired

	PLAY.rebuild_ritual_shields(tick)

	for key, at in pairs(fired) do
		if at > tick then
			fired[key] = nil
		end
	end

	LS.build_until(tick)

	local flows = LS.flows

	for i = 1, #flows do
		local flow = flows[i]

		if flow[1] > tick then
			return
		end

		PLAY.fire_level_flow(flow[1], flow[2], flow[3])
	end
end

function Sink:on_level_flow(level_id, name)
	if not name then
		return
	end

	PLAY.fire_level_flow(P.tick, level_id, name)
end

function Sink:on_anim_restate(eid, index)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	if meta.restate_anim ~= index then
		meta.restate_tick = P.tick
	end

	meta.restate_anim = index
end

function PLAY.head_source()
	local unit = PLAY.local_unit
	local rig = unit and Unit.alive(unit) and PLAY.first_person_unit(unit) or nil

	if not rig or not wwise_world then
		return nil
	end

	local node = Unit.has_node(rig, K.head_source_node) and Unit.node(rig, K.head_source_node) or 1

	return WwiseWorld.make_auto_source(wwise_world, rig, node)
end

K.head_source_node = "ap_camera_node"

function PLAY.vo_routes()
	local routes = K.vo_route_forms

	if routes then
		return routes
	end

	routes = { to_local = {}, to_outside = {}, key_of = {} }

	local settings = require("scripts/settings/dialogue/wwise_vo_routing_settings")
	local keys = {}

	for key in pairs(settings) do
		if type(key) == "number" then
			keys[#keys + 1] = key
		end
	end

	table.sort(keys)

	for i = 1, #keys do
		local route = rawget(settings, keys[i])
		local own_key = type(route) == "table" and rawget(route, "local_player_routing_key")
		local own = own_key ~= nil and rawget(settings, own_key) or nil
		local outside_event = type(route) == "table" and rawget(route, "wwise_event_path")
		local own_event = type(own) == "table" and rawget(own, "wwise_event_path")

		if type(outside_event) == "string" and routes.key_of[outside_event] == nil then
			routes.key_of[outside_event] = keys[i]
		end

		if type(outside_event) == "string" and type(own_event) == "string" then
			if not routes.to_local[outside_event] then
				routes.to_local[outside_event] = { own_event, rawget(own, "wwise_sound_source") }
			end

			if not routes.to_outside[own_event] then
				routes.to_outside[own_event] = { outside_event, rawget(route, "wwise_sound_source") }
			end
		end
	end

	K.vo_route_forms = routes

	return routes
end

function PLAY.vo_is_vox(event_name)
	local base = string.match(event_name, "([^/]+)$") or event_name

	return string.find(base, "mission_giver", 1, true) ~= nil
end

function PLAY.vo_is_radio(event_name)
	local base = string.match(event_name, "([^/]+)$") or event_name

	return PLAY.vo_is_vox(event_name) or string.find(base, "_2d", 1, true) ~= nil
end

function PLAY.vo_owner(eid, event_name, source_key)
	if eid ~= nil and eid ~= C.INVALID_ID then
		return eid
	end

	local by_source = source_key and source_key ~= 0 and SND.source_owner[source_key] or nil

	if by_source then
		return by_source
	end

	if PLAY.pov and PLAY.vo_routes().to_outside[event_name] then
		return PLAY.pov.eid
	end

	return nil
end

function PLAY.vo_form(eid, event_name, source_name)
	if not PLAY.is_player_eid(eid) then
		return event_name, source_name
	end

	local routes = PLAY.vo_routes()
	local view_eid = PLAY.pov_mode ~= "free" and PLAY.view_eid() or nil
	local form = nil

	if view_eid == eid then
		form = routes.to_local[event_name]
	else
		form = routes.to_outside[event_name]
	end

	if not form then
		return event_name, source_name
	end

	return form[1], form[2] or source_name
end

K.vo_recent = {}

function PLAY.apply_voice_effects(eid, source)
	local info = eid and PLAY.recorded_identity(eid)
	local profile = info and info.profile
	local archetype = type(profile) == "table" and rawget(profile, "archetype") or nil
	local effects = archetype and rawget(profile, "voice_effects")

	if type(archetype) ~= "table" or archetype.name ~= "cryptic" or type(effects) ~= "table" then
		return
	end

	for name, value in pairs(effects) do
		WwiseWorld.set_source_parameter(wwise_world, source, name, value)
	end
end

function PLAY.vo_still_playing(entry)
	if not entry or not entry.id or not wwise_world then
		return false
	end

	return WwiseWorld.is_playing(wwise_world, entry.id) == true
end

function PLAY.adopt_recorded_vo(file_path)
	local entry = type(file_path) == "string" and K.vo_recent[file_path] or nil

	if entry and not entry.live and PLAY.vo_still_playing(entry) then
		return entry.id
	end

	return nil
end

function PLAY.note_live_vo(file_path, id, ...)
	if type(file_path) == "string" and id then
		K.vo_recent[file_path] = { id = id, live = true }
	end

	return id, ...
end

function PLAY.live_dialogue_system()
	local extension = Managers.state and Managers.state.extension

	if not extension or not extension:has_system("dialogue_system") then
		return nil
	end

	return extension:system("dialogue_system")
end

function PLAY.set_live_dialogue(enabled)
	local system = PLAY.live_dialogue_system()

	if not system then
		return false
	end

	if enabled then
		system:enable()
	else
		system:disable()
	end

	return true
end

K.vox_lines = {}

function PLAY.vox_speaker(file_name)
	local base = string.match(file_name, "([^/]+)$") or file_name
	local speaker = string.match(base, "^loc_(.-)__")
	local settings = speaker and rawget(require("scripts/settings/dialogue/dialogue_speaker_voice_settings"), speaker)

	return settings and speaker or nil, base, settings
end

function PLAY.speaking_unit(eid)
	if PLAY.pov and PLAY.pov.eid == eid then
		return PLAY.local_unit
	end

	return eid and SP and SP.unit_for(eid) or nil
end

function PLAY.show_vox_line(event_name, file_name, id, eid)
	if not id then
		return false
	end

	local route = PLAY.vo_routes().key_of[event_name]
	local speaker, subtitle, settings = PLAY.vox_speaker(file_name)
	local system = PLAY.live_dialogue_system()

	if not route or not speaker or not system then
		return false
	end

	local vox = PLAY.vo_is_vox(event_name)

	if not vox and rawget(settings, "player_voice") ~= true then
		return false
	end

	local line = { is_audible = true, currently_playing_subtitle = subtitle, speaker_name = speaker, wwise_route = route }

	if vox then
		table.insert(system:playing_dialogues_array(), 1, line)
	else
		line.currently_playing_unit = PLAY.speaking_unit(eid)
		line.replay_speaker, line.replay_class_name = eid, settings.short_name
	end

	system:dialogue_system_subtitle():add_playing_localized_dialogue(speaker, line)

	K.vox_lines[#K.vox_lines + 1] = { id = id, line = line }

	return true
end

function PLAY.hide_vox_line(shown)
	local system = PLAY.live_dialogue_system()

	if not system then
		return false
	end

	local playing = system:playing_dialogues_array()

	for i = #playing, 1, -1 do
		if playing[i] == shown.line then
			table.remove(playing, i)
		end
	end

	system:dialogue_system_subtitle():remove_localized_dialogue(shown.line)

	return true
end

function PLAY.update_vox_lines()
	local lines = K.vox_lines

	for i = #lines, 1, -1 do
		if not PLAY.vo_still_playing(lines[i]) then
			PLAY.hide_vox_line(table.remove(lines, i))
		end
	end
end

function PLAY.clear_vox_lines()
	local lines = K.vox_lines

	for i = #lines, 1, -1 do
		PLAY.hide_vox_line(table.remove(lines, i))
	end
end

function Sink:on_vo(eid, event_name, source_name, file_name, playing_id, source_key, x, y, z)
	if PLAY.silent or not wwise_world then
		return
	end

	if not event_name or not file_name or event_name == "" or file_name == "" then
		return
	end

	local recent = K.vo_recent[file_name]

	if recent and PLAY.vo_still_playing(recent) then
		if playing_id and playing_id ~= 0 then
			PLAY.remember_playing(playing_id, recent.id)
		end

		return
	end

	eid = PLAY.vo_owner(eid, event_name, source_key)

	local source = nil

	if eid then
		event_name, source_name = PLAY.vo_form(eid, event_name, source_name)

		local unit = P.unit_of(eid)

		if not unit and PLAY.pov and PLAY.pov.eid == eid then
			unit = PLAY.local_unit
		end

		if unit and Unit.alive(unit) then
			source = WwiseWorld.make_auto_source(wwise_world, unit, 1)
		else
			local puppet = P.get(eid)

			if puppet and puppet.tx then
				source = WwiseWorld.make_auto_source(wwise_world, Vector3(puppet.tx, puppet.ty, puppet.tz))
			end
		end
	end

	if not source and x then
		source = WwiseWorld.make_auto_source(wwise_world, Vector3(x, y, z))
	end

	if not source and PLAY.vo_is_radio(event_name) then
		local unit = PLAY.local_unit

		if unit and Unit.alive(unit) then
			source = WwiseWorld.make_auto_source(wwise_world, unit, 1)
		end
	end

	if not source then
		return
	end

	PLAY.dress_source(source_key, source)
	PLAY.apply_voice_effects(eid, source)

	local id = C.handoff(WwiseWorld.trigger_resource_external_event, wwise_world, event_name,
		source_name ~= "" and source_name or nil, file_name, 4, source)

	if id then
		K.vo_recent[file_name] = { id = id, live = false }

		PLAY.show_vox_line(event_name, file_name, id, eid)
	end

	if id and playing_id and playing_id ~= 0 then
		PLAY.remember_playing(playing_id, id)
	end
end

K.level_owned_prop = {}

function PLAY.prop_is_ours(name)
	if not name then
		return false
	end

	local cached = K.level_owned_prop[name]

	if cached ~= nil then
		return not cached
	end

	local level_owned = string.find(name, "content/environment/", 1, true) ~= nil
		or string.find(name, "content/liquid_area/", 1, true) ~= nil
		or string.find(name, "content/vo/", 1, true) ~= nil

	K.level_owned_prop[name] = level_owned

	return not level_owned
end

function Sink:on_respawn(eid, deciseconds)
	local meta = entity_meta[eid]

	if not meta then
		meta = PLAY.waiting_player(eid)
		entity_meta[eid] = meta
	end

	meta.respawn_in = deciseconds ~= 65535 and deciseconds * 0.1 or nil
end

function Sink:on_aim(eid, dx, dy, dz)
	P.set_aim_offset(eid, dx * POS_INV, dy * POS_INV, dz * POS_INV)
end

function Sink:on_minion_aim(eid, x, y, z)
	P.set_minion_aim(eid, x, y, z)
end

function Sink:on_objective(name, group, progression, second, increment, max_increment, stage, index, count, extra)
	if index == 0 then
		K.objective_pending = {}
		K.objective_dirty = true
		K.objective_heard = true

		return
	end

	if not name then
		return
	end

	local pending = K.objective_pending

	if not pending or index == 1 then
		pending = {}
		K.objective_pending = pending
	end

	pending[#pending + 1] = {
		name = name,
		group = group,
		progression = progression * 0.001,
		second = second * 0.001,
		increment = increment,
		max_increment = max_increment,
		stage = stage,
		extra = extra,
	}

	K.objective_dirty = true
	K.objective_heard = true
end

K.anim_queue = {}
K.anim_queue_n = 0
K.anim_queue_cap = 2048

function Sink:on_anim_machine(eid, machine_name, is_first_person)
	if is_first_person then
		PLAY.queue_wield(eid, true)

		return
	end

	local puppet = P.get(eid)
	local before = puppet and puppet.machine
	local meta = entity_meta[eid]
	local restart = before == machine_name and meta ~= nil and meta.is_player == true and meta.snapshot_tick ~= P.tick

	local restarted = P.set_recorded_machine(eid, machine_name, restart) and restart

	if puppet and (puppet.machine ~= before or restarted) then
		local state = meta and meta.state

		if state and K.state_anim_events[state] then
			PLAY.queue_state_anim(eid, state)
		end
	end
end

function Sink:on_anim_event(eid, index, is_first_person, name)
	local n = K.anim_queue_n

	if n >= K.anim_queue_cap then
		return
	end

	local slot = K.anim_queue[n + 1]

	if not slot then
		slot = {}
		K.anim_queue[n + 1] = slot
	end

	slot[1] = eid
	slot[2] = index
	slot[3] = is_first_person
	slot[4] = name
	slot[5] = nil
	slot[6] = nil
	K.anim_queue_n = n + 1
end

function PLAY.queue_wield(eid, slot_name)
	local n = K.anim_queue_n

	if n >= K.anim_queue_cap then
		return false
	end

	local slot = K.anim_queue[n + 1]

	if not slot then
		slot = {}
		K.anim_queue[n + 1] = slot
	end

	slot[1] = eid
	slot[2] = nil
	slot[3] = false
	slot[4] = nil
	slot[5] = nil
	slot[6] = slot_name
	K.anim_queue_n = n + 1

	return true
end

function PLAY.apply_queued_wield(eid, slot_name)
	if PLAY.silent then
		return
	end

	PLAY.update_carried_for(eid)
	PLAY.update_luggable_for(eid, slot_name)

	if PLAY.pov and PLAY.pov.eid == eid then
		local unit = PLAY.local_unit

		if unit and Unit.alive(unit) then
			PLAY.pending_wield = slot_name

			PLAY.mirror_wield(unit)
		end
	end

	if SP then
		SP.wield_now(eid, slot_name)
	end
end

K.move_names_1p = { "idle", "move_fwd", "move_bwd", "sprint" }
K.body_stances = { to_ironsight = "aim", to_unaim_ironsight = "aim", to_crouch = "crouch", to_uncrouch = "crouch" }
K.body_stance_on = { to_ironsight = true, to_crouch = true }

function PLAY.note_body_move(eid, name, meta)
	if not meta or type(name) ~= "string" then
		return
	end

	if K.move_set_1p[name] then
		meta.body_move = name

		return
	end

	local stance = K.body_stances[name]

	if not stance then
		return
	end

	meta["body_" .. stance] = K.body_stance_on[name] == true

	if PLAY.silent then
		return
	end

	local move = meta.body_move or PLAY.body_move_from_motion()

	if move then
		PLAY.replay_third_person_anim(eid, nil, move)
	end
end

K.body_moving_speed = 0.3

function PLAY.body_move_from_motion()
	local unit = PLAY.local_unit

	if not unit or not Unit.alive(unit) then
		return nil
	end

	local move = nil

	local velocity = ScriptUnit.extension(unit, "unit_data_system"):read_component("locomotion").velocity_current
	local flat = Vector3.flat(velocity)

	if Vector3.length(flat) < K.body_moving_speed then
		move = "idle"
	elseif Vector3.dot(flat, Quaternion.forward(Unit.local_rotation(unit, 1))) < 0 then
		move = "move_bwd"
	else
		move = "move_fwd"
	end

	return move
end

function PLAY.reassert_body_stance()
	local pov = PLAY.pov
	local meta = pov and entity_meta[pov.eid]

	if not meta or PLAY.silent then
		return false
	end

	local crouch, aim = meta.body_crouch, meta.body_aim

	if crouch == nil then
		crouch = meta.crouching == true
	end

	if aim == nil then
		aim = meta.alt_fire == true
	end

	if crouch then
		PLAY.replay_third_person_anim(pov.eid, nil, "to_crouch")
	end

	if aim then
		PLAY.replay_third_person_anim(pov.eid, nil, "to_ironsight")
	end

	local move = meta.body_move or PLAY.body_move_from_motion()

	if move then
		PLAY.replay_third_person_anim(pov.eid, nil, move)
	end

	return true
end
K.move_set_1p = { idle = true, move_fwd = true, move_bwd = true, sprint = true }
K.fp_history_cap = 32
K.no_fp_events = {}

function PLAY.restore_first_person_moves()
	local restored = 0

	for i = 1, #player_eids do
		if PLAY.restore_first_person_move(player_eids[i]) then
			restored = restored + 1
		end
	end

	return restored
end

function PLAY.note_first_person_event(eid, index, name)
	local meta = entity_meta[eid]

	if not meta or type(index) ~= "number" then
		return
	end

	local indices, names = meta.fp_indices, meta.fp_names

	if not indices then
		indices, names = {}, {}
		meta.fp_indices, meta.fp_names = indices, names
	end

	if #indices >= K.fp_history_cap then
		table.remove(indices, 1)
		table.remove(names, 1)
	end

	indices[#indices + 1] = index
	names[#names + 1] = type(name) == "string" and name ~= "" and name or false
end

function PLAY.forget_first_person_events(eid, slot_name)
	local meta = entity_meta[eid]

	if not meta then
		return
	end

	if slot_name ~= true and slot_name == meta.fp_slot then
		return
	end

	meta.fp_slot = slot_name ~= true and slot_name or nil
	meta.fp_indices, meta.fp_names = nil, nil
end

function PLAY.restore_first_person_move(eid)
	local meta = eid and entity_meta[eid]

	if not meta then
		return false
	end

	local indices = meta.fp_indices or K.no_fp_events
	local names = meta.fp_names or K.no_fp_events
	local sprinting = meta.state == "sprinting"

	if PLAY.silent or (#indices == 0 and not sprinting) then
		return false
	end

	local rig = nil

	if meta.is_viewer then
		if PLAY.pov_mode ~= "first_person" then
			return false
		end

		rig = PLAY.local_unit and Unit.alive(PLAY.local_unit) and PLAY.first_person_unit(PLAY.local_unit) or nil
	elseif SP then
		local bot = SP.bots[eid]

		rig = bot and SP.first_person_rig(bot) or nil
	end

	if not rig then
		return false
	end

	local by_index = {}

	for i = 1, #K.move_names_1p do
		local move = K.move_names_1p[i]
		if Unit.has_animation_event(rig, move) then
			by_index[Unit.index_by_animation_event(rig, move)] = move
		end
	end

	local restored = nil

	if sprinting and Unit.has_animation_event(rig, "sprint") then
		restored = "sprint"
	end

	for i = #indices, 1, -1 do
		if restored then
			break
		end

		local name = names[i]
		local move = nil

		if name then
			move = K.move_set_1p[name] and name or nil
		else
			move = by_index[indices[i]]
		end

		if move ~= "sprint" or meta.state == nil then
			restored = move
		end
	end

	if restored then
		if meta.is_viewer then
			PLAY.replay_first_person_anim(eid, nil, restored)
		else
			SP.apply_first_person_anim(eid, nil, restored)
		end
	end

	PLAY.restore_first_person_action(eid, meta, indices, names, by_index)

	return restored ~= nil, restored
end

K.sustained_actions = { "block", "_start", "zoom", "brace", "charge", "aim", "vent" }

function PLAY.action_is_sustained(action)
	if type(action) ~= "string" then
		return false
	end

	for i = 1, #K.sustained_actions do
		if string.find(action, K.sustained_actions[i], 1, true) then
			return true
		end
	end

	return false
end

function PLAY.alternate_fire_event(template_name)
	if type(template_name) ~= "string" then
		return nil
	end

	local template = rawget(require("scripts/settings/equipment/weapon_templates/weapon_templates"), template_name)
	local settings = type(template) == "table" and rawget(template, "alternate_fire_settings")
	local name = type(settings) == "table" and rawget(settings, "start_anim_event")

	return type(name) == "string" and name or nil
end

function PLAY.restore_alternate_fire(eid, meta)
	if meta.alt_fire ~= true then
		return false
	end

	local name = PLAY.alternate_fire_event(meta.action_template)

	if not name then
		return false
	end

	if meta.is_viewer then
		PLAY.replay_first_person_anim(eid, nil, name)
	elseif SP then
		SP.apply_first_person_anim(eid, nil, name)
	end

	return true
end

function PLAY.restore_first_person_action(eid, meta, indices, names, move_by_index)
	if PLAY.restore_alternate_fire(eid, meta) then
		return true
	end

	if not PLAY.action_is_sustained(meta.action_name) then
		return false
	end

	for i = #indices, 1, -1 do
		local name = names[i]
		local is_move = false

		if name then
			is_move = K.move_set_1p[name] == true
		else
			is_move = move_by_index[indices[i]] ~= nil
		end

		if not is_move then
			if meta.is_viewer then
				PLAY.replay_first_person_anim(eid, indices[i], name or nil)
			else
				SP.apply_first_person_anim(eid, indices[i], name or nil)
			end

			return true
		end
	end

	return false
end

K.body_keep_every = 60

function PLAY.keep_bodies()
	if not PLAY.spectate_bodies_wanted() or PLAY.silent or PLAY.intro_skip_pending or PLAY.intro_in_progress() then
		return false
	end

	SP.reap(P.get)
	SP.prefetch(PLAY.spectate_identities())

	return true
end

function PLAY.flush_anim_events()
	local n = K.anim_queue_n

	K.anim_queue_n = 0

	for i = 1, n do
		local slot = K.anim_queue[i]
		local eid, index, is_first_person, name, pose, wield = slot[1], slot[2], slot[3], slot[4], slot[5], slot[6]
		local speed = slot[7]

		slot[4] = nil
		slot[5] = nil
		slot[6] = nil
		slot[7] = nil

		if speed ~= nil then
			PLAY.apply_anim_speed(eid, is_first_person, name, speed)
		elseif wield then
			local wanted = wield

			PLAY.forget_first_person_events(eid, wield)

			if wanted == true then
				wanted = PLAY.recorded_slot_of(eid)
			end

			if wanted then
				PLAY.apply_queued_wield(eid, wanted)
			end
		elseif pose and pose.snap then
			PLAY.apply_anim_snap(eid, is_first_person, pose)
		elseif pose then
			PLAY.note_pose(eid, pose)
			P.anim_state(eid, pose.state, pose.seeds, pose.machine)
		elseif is_first_person then
			PLAY.note_first_person_event(eid, index, name)
			PLAY.replay_first_person_anim(eid, index, name)

			if SP and not PLAY.silent then
				SP.apply_first_person_anim(eid, index, name)
			end
		else
			local meta = entity_meta[eid]

			if PLAY.pov and PLAY.pov.eid == eid then
				PLAY.replay_third_person_anim(eid, index, name)
				PLAY.note_body_move(eid, name, meta)
			end

			if meta then
				meta.last_anim = index
				meta.last_anim_tick = P.tick
			end

			P.anim_event(eid, index, name)
		end
	end

	PLAY.flush_state_anims()
end

K.state_queue = {}
K.state_queue_n = 0
K.state_queue_cap = 16

function PLAY.queue_state_anim(eid, state)
	if not eid or not state then
		return
	end

	local queue = K.state_queue

	for i = 1, K.state_queue_n do
		local slot = queue[i]

		if slot[1] == eid then
			slot[2] = state

			return
		end
	end

	local n = K.state_queue_n + 1

	if n > K.state_queue_cap then
		return
	end

	K.state_queue_n = n

	local slot = queue[n]

	if slot then
		slot[1], slot[2] = eid, state
	else
		queue[n] = { eid, state }
	end
end

function PLAY.flush_state_anims()
	local n = K.state_queue_n

	if n == 0 then
		return
	end

	K.state_queue_n = 0

	for i = 1, n do
		local slot = K.state_queue[i]

		PLAY.play_state_anim(slot[1], slot[2])
	end
end

function Sink:on_anim_var(eid, index, value)
	P.anim_var(eid, index, value)
end

function Sink:on_anim_state(eid, state, seeds, machine)
	local n = K.anim_queue_n

	if n >= K.anim_queue_cap then
		return
	end

	local slot = K.anim_queue[n + 1]

	if not slot then
		slot = {}
		K.anim_queue[n + 1] = slot
	end

	slot[1] = eid
	slot[2] = nil
	slot[3] = false
	slot[4] = nil
	slot[5] = { state = state, seeds = seeds, machine = machine }
	slot[6] = nil
	K.anim_queue_n = n + 1
end

function Sink:on_pov(eid, px, py, pz, yaw, pitch, roll)
	PLAY.pov = PLAY.pov or {}
	PLAY.pov.eid = eid
	PLAY.pov.x = px
	PLAY.pov.y = py
	PLAY.pov.z = pz
	PLAY.pov.yaw = yaw
	PLAY.pov.pitch = pitch
	PLAY.pov.roll = roll

	PLAY.pov_push(PLAY.pov, P.tick, yaw, pitch)
end

K.sound_source_cap = 640
K.sound_map_cap = 1024

function PLAY.sound_event_name(name)
	local cached = SND.names[name]

	if cached ~= nil then
		return cached
	end

	local result = name
	local base = string.match(name, "([^/]+)$")
	if base and #base > 5 and string.sub(base, -5) == "_husk" and not Wwise.has_event(base) and Wwise.has_event(string.sub(base, 1, -6)) then
		result = string.sub(name, 1, #name - 5)
	end

	SND.names[name] = result

	return result
end

function PLAY.note_listener(x, y, z, fx, fy, fz)
	K.listener_x = x
	K.listener_y = y
	K.listener_z = z
	K.listener_fx = fx
	K.listener_fy = fy
	K.listener_fz = fz
end

function PLAY.watch_listener()
	if PLAY.listener_hooked then
		return
	end

	local original = rawget(WwiseWorld, "set_listener")

	if type(original) ~= "function" then
		return
	end

	PLAY.listener_original = original
	PLAY.listener_hooked = true

	WwiseWorld.set_listener = function(...)
		local _, _, pose = ...

		local at = Matrix4x4.translation(pose)
		local fwd = Matrix4x4.forward(pose)

		PLAY.note_listener(Vector3.x(at), Vector3.y(at), Vector3.z(at),
			Vector3.x(fwd), Vector3.y(fwd), Vector3.z(fwd))

		return original(...)
	end
end

function PLAY.unwatch_listener()
	if PLAY.listener_hooked and PLAY.listener_original then
		WwiseWorld.set_listener = PLAY.listener_original
	end

	PLAY.listener_hooked = false
	PLAY.listener_original = nil
	K.listener_x = nil
end

function PLAY.name_is_impact(name)
	local base = string.match(name, "([^/]+)$") or name

	return string.find(base, "hits", 1, true) ~= nil
		or string.find(base, "impact", 1, true) ~= nil
end

function PLAY.name_is_melee_impact(name)
	local base = string.match(name, "([^/]+)$") or name

	return string.find(base, "melee_hits", 1, true) ~= nil
end

function PLAY.in_view_cone(x, y, z)
	if not x or not K.listener_x or not K.listener_fx then
		return false
	end

	local dx = x - K.listener_x
	local dy = y - K.listener_y
	local dz = z - K.listener_z
	local far = dx * dx + dy * dy + dz * dz

	if far < 0.0001 or far > K.impact_shot_range * K.impact_shot_range then
		return false
	end

	local length = math.sqrt(far)
	local along = dx * K.listener_fx + dy * K.listener_fy + dz * K.listener_fz

	return along / length >= K.impact_cone_dot
end

function PLAY.near_listener(x, y, z)
	if not x or not K.listener_x then
		return false
	end

	local dx = x - K.listener_x
	local dy = y - K.listener_y
	local dz = z - K.listener_z
	local limit = K.impact_close_range

	return dx * dx + dy * dy + dz * dz <= limit * limit
end

function PLAY.impact_is_theirs(name, x, y, z)
	if PLAY.name_is_melee_impact(name) then
		return PLAY.near_listener(x, y, z)
	end

	return PLAY.in_view_cone(x, y, z)
end

function PLAY.sound_first_person_form(eid, flags)
	return bit.band(flags or 0, C.SOUND_FLAG.FIRST_PERSON) ~= 0
end

function PLAY.sound_route(name, eid, view_eid, x, y, z, flags)
	local owned = eid ~= nil and eid ~= C.INVALID_ID

	if not owned and view_eid ~= nil and PLAY.name_is_impact(name) and PLAY.name_is_husk(name)
		and not (PLAY.pov and view_eid == PLAY.pov.eid) and PLAY.impact_is_theirs(name, x, y, z) then
		local close = PLAY.sound_variant(name, false)

		if close ~= name then
			return "world", close
		end
	end

	if owned and view_eid ~= nil and eid == view_eid then
		if not PLAY.pov or view_eid == PLAY.pov.eid then
			return "head", PLAY.sound_variant(name, false)
		end

		local close = PLAY.sound_variant(name, false)

		return "world", close
	end

	if not owned and not PLAY.name_is_husk(name)
		and not (view_eid ~= nil and PLAY.pov and view_eid == PLAY.pov.eid) then
		local husk = PLAY.sound_variant(name, true)

		if husk ~= name then
			return "world", husk
		end
	end

	if owned and PLAY.is_recorder_companion(eid) and not (view_eid ~= nil and PLAY.pov and view_eid == PLAY.pov.eid) then
		local husk = PLAY.sound_variant(name, true)

		return "world", husk
	end

	if owned and PLAY.is_player_eid(eid) then
		local husk = PLAY.sound_variant(name, true)

		if not PLAY.sound_first_person_form(eid, flags) then
			return "world", husk
		end

		if husk == name and not PLAY.name_is_husk(name) then
			return "drop", name
		end

		return "world", husk
	end

	return "world", name
end

function PLAY.name_is_husk(name)
	local base = string.match(name, "([^/]+)$") or name

	return #base > 5 and string.sub(base, -5) == "_husk"
end

function PLAY.is_player_eid(eid)
	local meta = eid and entity_meta[eid]

	return (meta and meta.is_player) == true
end

function PLAY.is_recorder_companion(eid)
	local puppet = eid and P.get(eid)
	local own = PLAY.pov and PLAY.pov.eid

	if puppet == nil or own == nil or puppet.etype ~= ETYPE.COMPANION then
		return false
	end

	if puppet.owner_slot == nil then
		return puppet.owner_eid == own
	end

	local recorder = P.get(own)

	return recorder ~= nil and P.slot_of(recorder) == puppet.owner_slot
end

SND.owner_repair = {}

function PLAY.repair_sound_owner(name, flags, eid)
	if eid == nil or eid == C.INVALID_ID or bit.band(flags, C.SOUND_FLAG.SOURCE) == 0
		or bit.band(flags, C.SOUND_FLAG.FIRST_PERSON) ~= 0 then
		return eid
	end

	local own = PLAY.pov and PLAY.pov.eid

	if not own or own == eid then
		return eid
	end

	local meta = entity_meta[eid]

	if not meta or not rawget(meta, "is_player") then
		return eid
	end

	local info = PLAY.roster_of(meta)

	if not info or info.is_local ~= false then
		return eid
	end

	local answer = SND.owner_repair[name]

	if answer == nil then
		local base = string.match(name, "([^/]+)$") or name

		answer = false

		if not (#base > 5 and string.sub(base, -5) == "_husk") then
			answer = Wwise.has_event(base .. "_husk") == true
		end

		SND.owner_repair[name] = answer
	end

	if not answer then
		return eid
	end

	return own
end

function PLAY.sound_variant(name, want_husk)
	local base = string.match(name, "([^/]+)$")

	if not base then
		return name
	end

	local is_husk = #base > 5 and string.sub(base, -5) == "_husk"

	if want_husk == is_husk then
		return name
	end

	local cache = want_husk and SND.to_husk or SND.to_plain
	local cached = cache[name]

	if cached ~= nil then
		return cached or name
	end

	local wanted_base = want_husk and (base .. "_husk") or string.sub(base, 1, -6)
	local result = false

	if Wwise.has_event(wanted_base) == true then
		result = string.sub(name, 1, #name - #base) .. wanted_base
	end

	cache[name] = result

	return result or name
end

function PLAY.release_sound_source(key)
	local entry = SND.sources[key]

	if not entry then
		return
	end

	SND.sources[key] = nil
	SND.n = SND.n - 1

	if wwise_world then
		WwiseWorld.destroy_manual_source(wwise_world, entry.source)
	end
end

function PLAY.reap_sound_source()
	local oldest_key, oldest_at = nil, nil

	for key, entry in pairs(SND.sources) do
		if not oldest_at or (entry.last or 0) < oldest_at then
			oldest_key = key
			oldest_at = entry.last or 0
		end
	end

	if oldest_key then
		PLAY.release_sound_source(oldest_key)
	end
end

function Sink:on_player_slot_ammo(eid, slot, clip, reserve)
	local meta = entity_meta[eid]

	if not meta or type(slot) ~= "string" then
		return
	end

	local by_slot = meta.slot_ammo

	if not by_slot then
		by_slot = {}
		meta.slot_ammo = by_slot
	end

	local record = by_slot[slot]

	if not record then
		record = {}
		by_slot[slot] = record
	end

	record.clip = clip or 0
	record.reserve = reserve or 0

	PLAY.note_autofire_ammo(eid, record.clip)
end

function Sink:on_player_slot_max(eid, slot, max_clip, max_reserve)
	local meta = entity_meta[eid]

	if not meta or type(slot) ~= "string" then
		return
	end

	local by_slot = meta.slot_ammo

	if not by_slot then
		by_slot = {}
		meta.slot_ammo = by_slot
	end

	local record = by_slot[slot]

	if not record then
		record = { clip = 0, reserve = 0 }
		by_slot[slot] = record
	end

	record.max_clip = max_clip or 0
	record.max_reserve = max_reserve or 0
end

function Sink:on_player_carried(eid, slot, item_name)
	local meta = entity_meta[eid]

	if not meta or type(slot) ~= "string" then
		return
	end

	local held = meta.carried

	if not held then
		held = {}
		meta.carried = held
	end

	held[slot] = (type(item_name) == "string" and item_name ~= "") and item_name or nil
end

function Sink:on_sound_switch(key, group, state)
	if not key or key == 0 or type(group) ~= "string" or type(state) ~= "string" then
		return
	end

	local held = SND.src_switch[key]

	if not held then
		if SND.dressed_n >= K.sound_dressing_cap then
			return
		end

		held = {}
		SND.src_switch[key] = held
		SND.dressed_n = SND.dressed_n + 1
	end

	held[group] = state

	local live = SND.live_source[key]

	if live and wwise_world then
		WwiseWorld.set_switch(wwise_world, group, state, live)
	end
end

K.weapon_sound_values = {
	charge_level = "charge_sound",
	overheat_plasma_gun = "heat_sound",
}

function PLAY.charge_recorded()
	local meta = PLAY.meta

	return type(meta) == "table" and (tonumber(meta.capture_version) or 0) >= C.CHARGE_RECORDED_SINCE
end

K.stamina_refresh = 0.5

function PLAY.body_stamina_max(eid, meta)
	local unit = SP and SP.unit_for(eid)

	if not unit then
		return meta.stamina_max
	end

	local age = PLAY.time - (meta.stamina_read_at or -math.huge)

	if meta.stamina_body ~= unit or age < 0 or age >= K.stamina_refresh then
		local unit_data = ScriptUnit.extension(unit, "unit_data_system")
		local template = unit_data:archetype().stamina
		local _, max = require("scripts/utilities/attack/stamina").current_and_max_value(unit, unit_data:read_component("stamina"), template)

		meta.stamina_body = unit
		meta.stamina_read_at = PLAY.time
		meta.stamina_body_max = math.floor(max + 0.5)
	end

	return meta.stamina_body_max
end

function PLAY.note_charge_peak(meta, charges)
	local holder = PLAY.roster_of(meta) or meta

	if type(charges) == "number" and charges > (holder.charges_peak or 0) then
		holder.charges_peak = charges
	end
end

function PLAY.max_ability_charges(meta)
	if meta.ability_max then
		return meta.ability_max
	end

	local holder = PLAY.roster_of(meta) or meta

	return holder.charges_peak
end

function PLAY.waiting_player(eid)
	local index = RS.bind[eid]
	local info = index and RS.list[index]

	if not info then
		return {}
	end

	player_eids[#player_eids + 1] = eid

	return { is_player = true, gone = true, state = "dead", roster_index = index, slot = info.slot, player_name = info.name }
end

K.cooldowns_seen = {}

function PLAY.cooldown_exact()
	local meta = PLAY.meta

	return type(meta) == "table" and (tonumber(meta.capture_version) or 0) >= C.COOLDOWN_EXACT_SINCE
end

function PLAY.base_cooldown(meta)
	local info = PLAY.roster_of(meta)
	local profile = info and info.profile

	if not profile then
		return 0
	end

	return HL.cooldown_value(HL.teammate_abilities(profile).combat_ability, profile) * 100
end

K.cooldown_tail_limit = 0.24

function PLAY.repaired_cooldown(meta, cd, charges)
	local key = meta.roster_index or meta.slot

	if not key then
		return cd, 0
	end

	local seen = K.cooldowns_seen[key]

	if not seen then
		seen = { peak = 0 }
		K.cooldowns_seen[key] = seen
	end

	local before = meta.ability_cd_recorded

	meta.ability_cd_recorded = cd

	if charges == 0 and before == 0 and cd > 0 then
		seen.peak = cd
	end

	if meta.is_local then
		return cd, seen.peak
	end

	local base = PLAY.base_cooldown(meta)

	if cd == 0 and before and before > 0 and before <= base * K.cooldown_tail_limit then
		seen.tail = before
	end

	local full = seen.peak

	if seen.tail then
		full = (base + math.sqrt(base * base - 4 * base * seen.tail)) / 2
	end

	if cd <= 0 or full <= 0 or base <= full then
		return cd, full
	end

	local left = (1 + charges) * (full - base) + base * cd / full

	if left <= 0 then
		return 0, full
	end

	return left < full and left or full, full
end

function PLAY.row_charge(meta)
	if PLAY.charge_recorded() then
		return meta.charge
	end

	return meta.charge_sound
end

function PLAY.forget_weapon_values()
	for _, meta in pairs(entity_meta) do
		meta.charge = nil
		meta.charge_max = nil
		meta.charge_sound = nil
		meta.heat_sound = nil
		meta.spread_pitch = nil
		meta.spread_yaw = nil
		meta.recoil_pitch = nil
		meta.recoil_yaw = nil
		meta.sway_x = nil
		meta.sway_y = nil
		meta.suppression = nil
		meta.recoil_template = nil
		meta.sway_template = nil
		meta.rdodge_used = nil
		meta.rdodge_until = nil
		meta.rdodge_slide_cooldown = nil
	end
end

K.dodge_default_max = 2
K.dodge_default_reset = 0.85

function PLAY.dodge_body(eid)
	return SP.unit_for(eid)
end

function PLAY.read_dodge_reset_base(unit)
	local weapon_template = ScriptUnit.extension(unit, "weapon_system"):dodge_template()
	local archetype = ScriptUnit.extension(unit, "unit_data_system"):archetype()
	local base = archetype and archetype.dodge

	return (base and base.consecutive_dodges_reset or K.dodge_default_reset)
		+ (weapon_template and weapon_template.consecutive_dodges_reset or 0)
end

function PLAY.read_dodge_reset_modifier(unit)
	return ScriptUnit.extension(unit, "buff_system"):stat_buffs().dodge_cooldown_reset_modifier
end

function PLAY.dodge_max(eid)
	local unit = PLAY.dodge_body(eid)
	if unit then
		return math.floor(require("scripts/extension_systems/character_state_machine/character_states/utilities/dodge").num_effective_dodges(unit))
	end

	return K.dodge_default_max
end

function PLAY.dodge_reset(eid)
	local unit = PLAY.dodge_body(eid)

	if not unit then
		return K.dodge_default_reset
	end

	return PLAY.read_dodge_reset_base(unit) * PLAY.read_dodge_reset_modifier(unit)
end

function PLAY.note_dodge_state(eid, meta, previous, state)
	if meta.dodge_recorded then
		return
	end

	local t = PLAY.event_time()

	if state == "dodging" then
		local used = meta.rdodge_used or 0

		if t > (meta.rdodge_until or -math.huge) then
			used = 1
		else
			used = used + 1
		end

		meta.rdodge_used = math.min(used, 255)
	end

	if previous == "dodging" then
		meta.rdodge_until = t + PLAY.dodge_reset(eid)

		if state == "sliding" and (meta.rdodge_used or 0) <= PLAY.dodge_max(eid) then
			meta.rdodge_used = math.min((meta.rdodge_used or 0) + 1, 255)
		end
	end

	if state == "sliding" then
		meta.rdodge_slide_cooldown = t < (meta.rdodge_until or -math.huge)
	end

	if previous == "sliding" and meta.rdodge_slide_cooldown then
		meta.rdodge_until = t + PLAY.dodge_reset(eid)
	end
end

function PLAY.rebuilt_dodge(eid, meta)
	local max = PLAY.dodge_max(eid)
	local used = meta.rdodge_used or 0
	local state = meta.state

	return math.max(math.floor(max - used), 0), max, PLAY.time <= (meta.rdodge_until or -math.huge) or nil,
		(state == "dodging" or state == "sliding") or nil, state == "sliding" or nil
end

function PLAY.aim_recorded()
	local meta = PLAY.meta

	return type(meta) == "table" and (tonumber(meta.capture_version) or 0) >= C.AIM_RECORDED_SINCE
end

function PLAY.hit_detail_recorded()
	local meta = PLAY.meta

	return type(meta) == "table" and (tonumber(meta.capture_version) or 0) >= C.HIT_DETAIL_RECORDED_SINCE
end

function PLAY.unpack_aim_pair(packed)
	local low = packed % 65536
	local high = math.floor(packed / 65536) % 65536

	return (low - C.AIM_OFFSET_BIAS) / C.AIM_OFFSET_SCALE, (high - C.AIM_OFFSET_BIAS) / C.AIM_OFFSET_SCALE
end

function PLAY.event_time()
	return (tonumber(P.tick) or tonumber(PLAY.tick) or 0) * (tonumber(PLAY.tick_period) or 0)
end

function PLAY.note_suppression(meta, age_ms, packed, decay_ms)
	if type(decay_ms) ~= "number" or decay_ms <= 0 or type(packed) ~= "number" then
		meta.suppression = nil

		return
	end

	local held = meta.suppression

	if not held then
		held = {}
		meta.suppression = held
	end

	held.pitch = (packed % 65536) / C.SPREAD_SCALE
	held.yaw = (math.floor(packed / 65536) % 65536) / C.SPREAD_SCALE
	held.decay = decay_ms / C.SUPPRESSION_TIME_SCALE
	held.started = PLAY.event_time() - (tonumber(age_ms) or 0) / C.SUPPRESSION_TIME_SCALE
end

K.hit = {}

function PLAY.crosshair_hit(kind, packed, detail, detailed)
	if type(packed) ~= "number" then
		return nil
	end

	local hit = K.hit
	local flags = math.floor(packed / 1000000)

	hit.weakspot = flags % 2 == 1
	hit.crit = flags >= 2
	hit.efficiency = nil

	if detailed then
		if type(detail) ~= "number" or detail < C.HIT_DETAIL_PRESENT then
			return nil
		end

		hit.result = C.ATTACK_RESULTS[detail % 16]
		hit.efficiency = C.DAMAGE_EFFICIENCIES[math.floor(detail / 16) % 8]
		hit.positioned = math.floor(detail / C.HIT_DETAIL_POSITION) % 2 == 1
		hit.did_damage = math.floor(detail / C.HIT_DETAIL_DID_DAMAGE) % 2 == 1
	elseif kind == GEV.KILL then
		hit.result = "died"
		hit.positioned = false
		hit.did_damage = true
	else
		return nil
	end

	if not hit.result or not (hit.positioned or hit.result == "died") then
		return nil
	end

	return hit
end

function PLAY.nameless_hit(detail)
	return type(detail) == "number" and detail >= C.HIT_DETAIL_PRESENT and math.floor(detail / C.HIT_DETAIL_NAMELESS) % 2 == 1
end

function PLAY.hit_position(eid)
	local unit = P.unit_of(eid)

	if not unit or not Unit.alive(unit) then
		return nil
	end

	return Unit.world_position(unit, 1)
end

function PLAY.report_crosshair_hit(kind, attacker, victim, packed, detail)
	if attacker == nil or attacker == C.INVALID_ID or PLAY.pov_mode == "free" or attacker ~= PLAY.view_eid() then
		return false
	end

	local hit = PLAY.crosshair_hit(kind, packed, detail, PLAY.hit_detail_recorded())

	if not hit then
		return false
	end

	local position = hit.positioned and PLAY.hit_position(victim) or nil
	Managers.event:trigger("event_crosshair_hit_report", hit.weakspot, hit.result, hit.did_damage, position, hit.efficiency, hit.crit)

	return true
end

function PLAY.note_weapon_sound_value(key, name, value)
	local field = K.weapon_sound_values[name]

	if not field or value ~= value then
		return false
	end

	local owner = SND.source_owner[key]
	local meta = owner and entity_meta[owner]

	if not meta then
		return false
	end

	meta[field] = math.max(0, math.min(value, 1))

	return true
end

function Sink:on_sound_param(key, name, value)
	if not key or key == 0 or type(name) ~= "string" or type(value) ~= "number" then
		return
	end

	PLAY.note_weapon_sound_value(key, name, value)

	local held = SND.src_param[key]

	if not held then
		if SND.dressed_n >= K.sound_dressing_cap then
			return
		end

		held = {}
		SND.src_param[key] = held
		SND.dressed_n = SND.dressed_n + 1
	end

	held[name] = value

	local live = SND.live_source[key]

	if live and wwise_world then
		WwiseWorld.set_source_parameter(wwise_world, live, name, value)
	end
end

function PLAY.restore_source_dressing(LS, key_tick)
	if not LS.index then
		return
	end

	LS.build_until(key_tick - 1)
	LS.dressing_before(LS.snd.switches, key_tick, Sink, Sink.on_sound_switch)
	LS.dressing_before(LS.snd.params, key_tick, Sink, Sink.on_sound_param)
end

function PLAY.first_person_value(key)
	local owner = SND.source_owner[key]

	if owner == nil then
		return nil
	end

	local view_eid = PLAY.pov_mode ~= "free" and PLAY.view_eid() or nil

	if view_eid == nil then
		return 0
	end

	return owner == view_eid and 1 or 0
end

function PLAY.dress_source(key, source)
	if not key or key == 0 or not source or not wwise_world then
		return
	end

	local switches = SND.src_switch[key]

	if switches then
		for group, state in pairs(switches) do
			WwiseWorld.set_switch(wwise_world, group, state, source)
		end
	end

	local params = SND.src_param[key]

	if params then
		for name, value in pairs(params) do
			WwiseWorld.set_source_parameter(wwise_world, source, name, value)
		end
	end

	local first_person = PLAY.first_person_value(key)

	if first_person ~= nil then
		WwiseWorld.set_source_parameter(wwise_world, source, "first_person_mode", first_person)
	end
end

function PLAY.redress_for_view()
	if not wwise_world then
		return
	end

	for key, source in pairs(SND.live_source) do
		local first_person = PLAY.first_person_value(key)

		if first_person ~= nil then
			WwiseWorld.set_source_parameter(wwise_world, source, "first_person_mode", first_person)
		end
	end
end

function PLAY.sound_source_for(key, x, y, z)
	if not x then
		return nil
	end

	local entry = SND.sources[key]

	if not entry then
		while SND.n >= K.sound_source_cap do
			local before = SND.n

			PLAY.reap_sound_source()

			if SND.n >= before then
				break
			end
		end

		local made = WwiseWorld.make_manual_source(wwise_world, Vector3(x, y, z))

		if not made then
			return nil
		end

		entry = { source = made }
		SND.sources[key] = entry
		SND.n = SND.n + 1
	else
		WwiseWorld.set_source_position(wwise_world, entry.source, Vector3(x, y, z))
	end

	entry.last = PLAY.time

	return entry.source
end

function PLAY.remember_playing(playing_id, id)
	if SND.map_n >= K.sound_map_cap then
		local discarding = SND.old
		local kept = {}
		local kept_n = 0

		if wwise_world then
			for recorded, live in pairs(discarding) do
				if WwiseWorld.is_playing(wwise_world, live) == true then
					kept[recorded] = live

					kept_n = kept_n + 1
				end
			end
		end

		SND.old = SND.map
		SND.map = kept
		SND.map_n = kept_n
	end

	SND.map[playing_id] = id
	SND.map_n = SND.map_n + 1
end

function PLAY.remember_started(id)
	local n = SND.started_at + 1

	if n > K.started_cap then
		n = 1
	end

	SND.started[n] = id
	SND.started_at = n
end

K.sound_bank_ids = {}

function PLAY.recorded_sound_packages()
	local wanted = {}
	local client = Managers.package_synchronization:synchronizer_client()

	if not client then
		return wanted
	end

	local lists = { RS.list, RS.fallback }

	for l = 1, 2 do
		local list = lists[l]

		for i = 1, #list do
			local profile = list[i].profile

			if profile then
				PLAY.collect_sound_packages(client:_resolve_profile_packages(profile), wanted)
			end
		end
	end

	return wanted
end

function PLAY.collect_sound_packages(packages, wanted)
	for _, chunk in pairs(packages) do
		local dependencies = type(chunk) == "table" and chunk.dependencies or nil

		if type(dependencies) == "table" then
			for name in pairs(dependencies) do
				if type(name) == "string" and string.sub(name, 1, 6) == "wwise/" then
					wanted[name] = true
				end
			end
		end
	end

	return wanted
end

function PLAY.load_recorded_sound_banks()
	local manager = Managers.package
	local held = K.sound_bank_ids
	local loading = {}

	for name in pairs(PLAY.recorded_sound_packages()) do
		held[#held + 1] = manager:load(name, "Replays", nil)
		loading[#loading + 1] = name
	end

	K.sound_banks_loading = loading
end

function PLAY.sound_banks_ready()
	local loading = K.sound_banks_loading

	if not loading then
		return true
	end

	local manager = Managers.package

	for i = #loading, 1, -1 do
		if not manager:has_loaded(loading[i]) then
			return false
		end

		loading[i] = nil
	end

	K.sound_banks_loading = nil
	SND.loop_names = {}

	return true
end

function PLAY.release_recorded_sound_banks()
	local held = K.sound_bank_ids

	if #held == 0 then
		return
	end

	local manager = Managers.package

	for i = 1, #held do
		if manager and manager.release then
			manager.release(manager, held[i])
		end
	end

	K.sound_bank_ids = {}
end

function PLAY.stop_all_sounds()
	if wwise_world then
		for i = 1, K.started_cap do
			local id = SND.started[i]

			if id then
				WwiseWorld.stop_event(wwise_world, id)
			end
		end

		for _, live in pairs(SND.map) do
			WwiseWorld.stop_event(wwise_world, live)
		end

		for _, live in pairs(SND.old) do
			WwiseWorld.stop_event(wwise_world, live)
		end

		for key in pairs(SND.sources) do
			PLAY.release_sound_source(key)
		end
	end

	for _, entry in pairs(SND.loops) do
		if wwise_world then
			WwiseWorld.stop_event(wwise_world, entry.id)
		end
	end

	SND.map = {}
	SND.old = {}
	SND.map_n = 0
	SND.sources = {}
	SND.n = 0
	SND.loops = {}
	SND.loops_n = 0
	SND.loop_by_owner = {}
	SND.owner_plays = {}
	SND.owner_plays_n = 0
	SND.started = {}
	SND.started_at = 0
	SND.beeps = {}
end

K.loop_cap = 128
K.started_cap = 2048
K.own_sound_range = 35

function PLAY.camera_position()
	if PLAY.pov_mode == "first_person" then
		return nil
	end

	local camera = spectator_camera()

	if not camera then
		return nil
	end

	local position = SU.camera.position(camera)

	return position.x, position.y, position.z
end

function PLAY.own_sound_is_audible(eid, x, y, z)
	if eid == nil or not PLAY.pov or PLAY.pov.eid ~= eid or not x or PLAY.pov_mode == "free" then
		return true
	end

	local cx, cy, cz = PLAY.camera_position()

	if not cx and PLAY.pov_mode == "follow" and PLAY.follow_eid then
		cx, cy, cz = P.interpolated_position(PLAY.follow_eid, PLAY.alpha or 0)
	end

	if not cx then
		return true
	end

	local dx, dy, dz = x - cx, y - cy, z - cz
	local limit = K.own_sound_range

	if dx * dx + dy * dy + dz * dz <= limit * limit then
		return true
	end

	return false
end

K.sound_kinds = {}
K.sound_bases = {}

function PLAY.sound_name(name)
	local base = K.sound_bases[name]

	if base then
		return K.sound_kinds[name], base
	end

	base = string.match(name, "([^/]+)$") or name

	if string.sub(base, -5) == "_husk" then
		base = string.sub(base, 1, -6)
	end

	local prefix = string.sub(base, 1, 5)
	local kind = nil

	if prefix == "play_" then
		kind = "play"
		base = string.sub(base, 6)
	elseif prefix == "stop_" then
		kind = "stop"
		base = string.sub(base, 6)
	end

	K.sound_kinds[name] = kind
	K.sound_bases[name] = base

	return kind, base
end

function PLAY.sound_key(name, eid, source_key, x, y, z)
	local kind, base = PLAY.sound_name(name)
	local token

	if source_key and source_key ~= 0 then
		token = "s" .. tostring(source_key)
	elseif eid and eid ~= C.INVALID_ID then
		token = "e" .. tostring(eid)
	elseif x then
		token = string.format("p%d.%d.%d", x, y, z)
	else
		token = "g"
	end

	return kind, base .. "|" .. token, base
end

function PLAY.name_loops(base)
	if SND.stop_names[base] then
		return true
	end

	local cached = SND.loop_names[base]

	if cached ~= nil then
		return cached
	end

	local answer = string.sub(base, -5) == "_loop" or Wwise.has_event("stop_" .. base) == true

	SND.loop_names[base] = answer

	return answer
end

function PLAY.owner_token(base, eid)
	if eid and eid ~= C.INVALID_ID then
		return base .. "|e" .. tostring(eid)
	end

	return base .. "|g"
end

function PLAY.remember_loop(key, id, eid, base)
	if not key or not id then
		return
	end

	if base then
		SND.loop_by_owner[PLAY.owner_token(base, eid)] = key
	end

	local loops = SND.loops
	local entry = loops[key]

	if entry then
		if entry.id ~= id and wwise_world then
			WwiseWorld.stop_event(wwise_world, entry.id)
		end
	else
		SND.loops_n = SND.loops_n + 1
	end

	loops[key] = { id = id, eid = eid, at = PLAY.time, base = base }

	if SND.loops_n > K.loop_cap then
		local oldest_key, oldest_at = nil, nil

		for k, e in pairs(loops) do
			if not oldest_at or e.at < oldest_at then
				oldest_key = k
				oldest_at = e.at
			end
		end

		if oldest_key then
			PLAY.stop_loop(oldest_key)
		end
	end
end

function PLAY.stop_loop(key)
	local entry = SND.loops[key]

	if not entry then
		return false
	end

	SND.loops[key] = nil
	SND.loops_n = SND.loops_n - 1

	if entry.base then
		local owner = PLAY.owner_token(entry.base, entry.eid)

		if SND.loop_by_owner[owner] == key then
			SND.loop_by_owner[owner] = nil
		end
	end

	if wwise_world then
		WwiseWorld.stop_event(wwise_world, entry.id)
	end

	return true
end

K.owner_plays_cap = 4096
K.ownerless_plays_cap = 512

function PLAY.owner_bucket(eid)
	if eid and eid ~= C.INVALID_ID then
		return eid
	end

	return "g"
end

function PLAY.remember_recent_play(base, eid, id)
	if not base or not id then
		return
	end

	local owner = PLAY.owner_bucket(eid)
	local plays = SND.owner_plays[owner]

	if not plays then
		if SND.owner_plays_n >= K.owner_plays_cap then
			SND.owner_plays = {}
			SND.owner_plays_n = 0
		end

		plays = { n = 0 }
		SND.owner_plays[owner] = plays
		SND.owner_plays_n = SND.owner_plays_n + 1
	end

	if plays[base] == nil then
		if owner == "g" and plays.n >= K.ownerless_plays_cap then
			plays = { n = 0 }
			SND.owner_plays[owner] = plays
		end

		plays.n = plays.n + 1
	end

	plays[base] = id
end

function PLAY.stop_all_for_owner(eid)
	local owner = PLAY.owner_bucket(eid)
	local plays = SND.owner_plays[owner]

	if not plays or owner == "g" then
		return 0
	end

	SND.owner_plays[owner] = nil
	SND.owner_plays_n = SND.owner_plays_n - 1

	if not wwise_world then
		return 0
	end

	local stopped = 0

	for base, id in pairs(plays) do
		if base ~= "n" then
			if WwiseWorld.is_playing(wwise_world, id) then
				WwiseWorld.stop_event(wwise_world, id)

				stopped = stopped + 1
			end
		end
	end

	return stopped
end

function PLAY.stop_by_owner(base, eid)
	local key = SND.loop_by_owner[PLAY.owner_token(base, eid)]

	if key and PLAY.stop_loop(key) then
		return true
	end

	local plays = SND.owner_plays[PLAY.owner_bucket(eid)]
	local id = plays and plays[base]

	if not id then
		return false
	end

	plays[base] = nil
	plays.n = plays.n - 1

	if not wwise_world or not WwiseWorld.is_playing(wwise_world, id) then
		return false
	end

	WwiseWorld.stop_event(wwise_world, id)

	return true
end

function PLAY.stop_loops_for_entity(eid)
	if SND.loops_n == 0 then
		return 0
	end

	local stopped = 0

	for key, entry in pairs(SND.loops) do
		if entry.eid == eid then
			PLAY.stop_loop(key)

			stopped = stopped + 1
		end
	end

	return stopped
end

function PLAY.note_flight_sound(base, source_key, id)
	if string.find(base, "_throw_beep", 1, true) then
		SND.beeps[source_key] = id

		return
	end

	local beep = SND.beeps[source_key]

	if beep and string.find(base, "impact", 1, true) then
		SND.beeps[source_key] = nil

		if wwise_world then
			WwiseWorld.stop_event(wwise_world, beep)
		end
	end
end

function PLAY.reap_loops()
	if SND.loops_n == 0 then
		return
	end

	local cutoff = PLAY.time - K.loop_life

	for key, entry in pairs(SND.loops) do
		if entry.at < cutoff then
			PLAY.stop_loop(key)
		end
	end
end

function Sink:on_sound(name, flags, eid, x, y, z, playing_id, source_key)
	if not name or PLAY.on_own_sound(name, flags, eid) then
		return
	end

	if PLAY.silent then
		return
	end

	eid = PLAY.repair_sound_owner(name, flags, eid)

	if bit.band(flags, C.SOUND_FLAG.EXCLUSIVE) ~= 0 then
		PLAY.track_view_loop(name, flags, eid, x, y, z, source_key)
		PLAY.play_exclusive(name, eid, x, y, z)
		PLAY.stand_in_shot(self, name, eid)

		return
	end

	if not wwise_world then
		return
	end

	PLAY.note_shot(name, eid)

	local unit = nil
	local placed = bit.band(flags, C.SOUND_FLAG.POSITIONAL) ~= 0 and x ~= nil

	if bit.band(flags, C.SOUND_FLAG.UNIT) ~= 0 and not placed then
		unit = P.unit_of(eid)

		if not unit or not Unit.alive(unit) then
			local puppet = P.get(eid)

			unit = nil

			if not puppet and string.sub(string.match(name, "([^/]+)$") or name, 1, 5) == "stop_" then
				PLAY.silence_entity_sounds(eid)

				return
			end

			if puppet and puppet.tx then
				x, y, z = puppet.tx, puppet.ty, puppet.tz
			else
				local meta = entity_meta[eid]

				if meta and meta.fx_x then
					x, y, z = meta.fx_x, meta.fx_y, meta.fx_z
				else
					return
				end
			end
		end
	end

	local view_eid = PLAY.pov_mode ~= "free" and PLAY.view_eid() or nil
	local watched = view_eid ~= nil and eid == view_eid
	local kind, key, base = PLAY.sound_key(name, eid, source_key, x, y, z)
	local owner_eid = (eid ~= nil and eid ~= C.INVALID_ID) and eid or nil

	local mode

	PLAY.track_view_loop(name, flags, eid, x, y, z, source_key)

	mode, name = PLAY.sound_route(name, eid, view_eid, x, y, z, flags)

	if mode == "drop" then
		if kind == "stop" and not PLAY.stop_loop(key) then
			PLAY.stop_by_owner(base, owner_eid)
		end

		return
	end

	local own_view = mode == "head"

	local source = nil

	if own_view then
		if source_key and source_key ~= 0 and SND.src_switch[source_key] then
			source = PLAY.head_source()
		end
	else
		if not PLAY.own_sound_is_audible(eid, x, y, z) then
			return
		end

		if unit then
			source = WwiseWorld.make_auto_source(wwise_world, unit, 1)
		elseif source_key and source_key ~= 0 then
			source = PLAY.sound_source_for(source_key, x, y, z)
		end

		if not source and x then
			source = WwiseWorld.make_auto_source(wwise_world, Vector3(x, y, z))
		end

		if not source and PLAY.is_player_eid(eid) then
			return
		end
	end

	if source_key and source_key ~= 0 and eid ~= nil and eid ~= C.INVALID_ID
		and PLAY.is_player_eid(eid) then
		SND.source_owner[source_key] = eid
	end

	if source and source_key and source_key ~= 0 then
		PLAY.dress_source(source_key, source)

		SND.live_source[source_key] = source
	end

	local event = PLAY.sound_event_name(name)
	local id

	if source then
		id = C.handoff(WwiseWorld.trigger_resource_event, wwise_world, event, source)
	else
		id = C.handoff(WwiseWorld.trigger_resource_event, wwise_world, event)
	end

	if id then
		PLAY.remember_started(id)

		if watched then
			PLAY.remember_view_sound(id)
		end

		if playing_id and playing_id ~= 0 then
			PLAY.remember_playing(playing_id, id)
		end
	end

	if kind == "stop" then
		SND.stop_names[base] = true

		if not PLAY.stop_loop(key) then
			PLAY.stop_by_owner(base, owner_eid)
		end
	elseif kind == "play" and id then
		PLAY.remember_recent_play(base, owner_eid, id)

		if PLAY.name_loops(base) then
			PLAY.remember_loop(key, id, owner_eid, base)
		end

		if source_key and source_key ~= 0 then
			PLAY.note_flight_sound(base, source_key, id)
		end
	end

	if id and eid and eid ~= C.INVALID_ID then
		PLAY.remember_entity_sound(eid, id)
	end

	if eid and eid ~= C.INVALID_ID then
		PLAY.maybe_start_autofire(name, eid, source)
	end
end

K.view_loops = {}
K.loop_view_eid = false
K.view_sounds = {}
K.view_sounds_n = 0
K.view_sounds_cap = 128

function PLAY.remember_view_sound(id)
	local held = K.view_sounds

	if held[id] then
		return
	end

	held[id] = true
	K.view_sounds_n = K.view_sounds_n + 1

	if K.view_sounds_n > K.view_sounds_cap then
		local left = 0

		for held_id in pairs(held) do
			if wwise_world and WwiseWorld.is_playing(wwise_world, held_id) then
				left = left + 1
			else
				held[held_id] = nil
			end
		end

		K.view_sounds_n = left
	end
end

function PLAY.stop_view_sounds()
	local held = K.view_sounds
	local stopped = 0

	for id in pairs(held) do
		if wwise_world and WwiseWorld.is_playing(wwise_world, id) then
			WwiseWorld.stop_event(wwise_world, id)

			stopped = stopped + 1
		end

		held[id] = nil
	end

	K.view_sounds_n = 0

	return stopped
end

function PLAY.track_view_loop(name, flags, eid, x, y, z, source_key)
	if not PLAY.is_player_eid(eid) then
		return
	end

	local kind, _, base = PLAY.sound_key(name, eid, source_key, x, y, z)

	if kind == "stop" then
		local loops = K.view_loops[eid]

		if loops then
			loops[base] = nil
		end

		return
	end

	if kind ~= "play" or not PLAY.name_loops(base) then
		return
	end

	local loops = K.view_loops[eid]

	if not loops then
		loops = {}
		K.view_loops[eid] = loops
	end

	local entry = loops[base]

	if not entry then
		entry = {}
		loops[base] = entry
	end

	entry.name, entry.flags, entry.x, entry.y, entry.z, entry.source_key = name, flags, x, y, z, source_key
end

function PLAY.reroute_view_loops(eid)
	local loops = eid and K.view_loops[eid]

	if not loops then
		return 0
	end

	local n = 0

	for base, entry in pairs(loops) do
		local _, key = PLAY.sound_key(entry.name, eid, entry.source_key, entry.x, entry.y, entry.z)

		PLAY.stop_loop(key)
		PLAY.stop_by_owner(base, eid)
		PLAY.sink:on_sound(entry.name, entry.flags, eid, entry.x, entry.y, entry.z, 0, entry.source_key)

		n = n + 1
	end

	return n
end

function PLAY.check_view_loops()
	local view = PLAY.pov_mode ~= "free" and PLAY.view_eid() or nil

	if view == K.loop_view_eid then
		return
	end

	local old = K.loop_view_eid

	K.loop_view_eid = view

	PLAY.stop_view_sounds()

	if K.autofire.eid and K.autofire.eid ~= view then
		PLAY.stop_autofire("the watched player changed", true)
	end

	local n = 0

	if old then
		n = n + PLAY.reroute_view_loops(old)
	end

	if view then
		n = n + PLAY.reroute_view_loops(view)
	end
end

function PLAY.remember_entity_sound(eid, id)
	local meta = entity_meta[eid]

	if not meta then
		return
	end

	local ring = meta.snd_ring

	if not ring then
		ring = { n = 0 }
		meta.snd_ring = ring
	end

	local size = K.entity_sound_ring
	local slot = ring.n % size + 1

	if ring[slot] and wwise_world then
		for i = 0, K.entity_sound_probe - 1 do
			local probe = (ring.n + i) % size + 1
			local held = ring[probe]

			if not held then
				slot = probe

				break
			end

			if not WwiseWorld.is_playing(wwise_world, held) then
				slot = probe

				break
			end
		end
	end

	ring[slot] = id
	ring.n = ring.n + 1
end

function PLAY.silence_entity_sounds(eid)
	local meta = entity_meta[eid]
	local ring = meta and meta.snd_ring

	if not ring or not wwise_world then
		return 0
	end

	local silenced = 0

	for i = 1, K.entity_sound_ring do
		local id = ring[i]

		if id then
			ring[i] = nil

			if WwiseWorld.is_playing(wwise_world, id) then
				WwiseWorld.stop_event(wwise_world, id)

				silenced = silenced + 1
			end
		end
	end

	ring.n = 0

	return silenced
end

function Sink:on_sound_stop(playing_id)
	local live = SND.map[playing_id]

	if live then
		SND.map[playing_id] = nil
	else
		live = SND.old[playing_id]

		if live then
			SND.old[playing_id] = nil
		end
	end

	if not live or not wwise_world then
		return
	end

	WwiseWorld.stop_event(wwise_world, live)
end

K.orphan_fx = {}
K.orphan_fx_n = 0
K.orphan_fx_cap = 384
K.orphan_fx_life = 2.5
K.view_local_fx = {}

function PLAY.fx_is_view_local(name)
	local cached = K.view_local_fx[name]

	if cached ~= nil then
		return cached
	end

	local hit = string.find(name, "/screenspace/", 1, true) ~= nil
		or string.sub(name, -3) == "_1p" and string.find(name, "/enemies/", 1, true) == nil

	K.view_local_fx[name] = hit

	return hit
end

function PLAY.drop_orphan_fx(pid)
	local entry = K.orphan_fx[pid]

	if not entry then
		return
	end

	K.orphan_fx[pid] = nil
	K.orphan_fx_n = K.orphan_fx_n - 1

	local live = particle_map[pid]

	if live and P.world then
		particle_map[pid] = nil

		World.destroy_particles(P.world, live)
	end
end

function PLAY.adopt_orphan_fx(pid, eid)
	local entry = K.orphan_fx[pid]

	if entry then
		entry.eid = eid
		entry.deadline = PLAY.time + K.orphan_fx_life

		return
	end

	if K.orphan_fx_n >= K.orphan_fx_cap then
		local live = particle_map[pid]

		if live and P.world then
			particle_map[pid] = nil

			World.destroy_particles(P.world, live)
		end

		return
	end

	K.orphan_fx[pid] = { eid = eid, deadline = PLAY.time + K.orphan_fx_life }
	K.orphan_fx_n = K.orphan_fx_n + 1
end

function PLAY.forget_orphan_fx(pid)
	if K.orphan_fx[pid] then
		K.orphan_fx[pid] = nil
		K.orphan_fx_n = K.orphan_fx_n - 1
	end
end

function PLAY.clear_orphan_fx()
	K.orphan_fx = {}
	K.orphan_fx_n = 0
end

function PLAY.update_orphan_fx()
	if K.orphan_fx_n == 0 or not P.world then
		return
	end

	local now = PLAY.time
	local alpha = PLAY.alpha or 0

	for pid, entry in pairs(K.orphan_fx) do
		local eid = entry.eid
		local live = particle_map[pid]

		if not live then
			PLAY.forget_orphan_fx(pid)
		elseif eid then
			local meta = entity_meta[eid]

			if not meta then
				PLAY.drop_orphan_fx(pid)
			else
				local x, y, z = P.interpolated_position(eid, alpha)

				x = x or meta.fx_x
				y = y or meta.fx_y
				z = z or meta.fx_z

				if x then
					World.move_particles(P.world, live, Vector3(x, y, z), Quaternion.axis_angle(Vector3.up(), meta.fx_yaw or 0))

				end
			end
		elseif now >= entry.deadline then
			PLAY.drop_orphan_fx(pid)
		end
	end
end

K.screen_fx = {}

function PLAY.update_viewer_peril()
	local world = mod.rec.world

	if not world or not wwise_world then
		return
	end

	local eid = world.close_up_eid()
	local meta = eid and entity_meta[eid]
	local peril = meta and tonumber(meta.peril) or 0

	world.update_viewer_peril(wwise_world, peril / 1000)
end

function PLAY.through_recorders_eyes()
	local world = mod.rec.world
	local eid = world and world.close_up_eid()
	local meta = eid and entity_meta[eid]

	return meta ~= nil and meta.is_viewer == true
end

function PLAY.plays_recorded_screen_fx(name)
	if string.find(name, "/screenspace/", 1, true) == nil then
		return false
	end

	local world = mod.rec.world

	if not world or world.mood_particles()[name] then
		return false
	end

	return PLAY.through_recorders_eyes()
end

function PLAY.update_screen_fx()
	local keep = PLAY.through_recorders_eyes()
	local was = K.screen_fx_view

	K.screen_fx_view = keep

	if keep and was == false and not PLAY.silent then
		PLAY.restore_screen_fx(PLAY.tick)
	end

	if next(K.screen_fx) == nil then
		return
	end

	for pid in pairs(K.screen_fx) do
		local live = particle_map[pid]

		if not live then
			K.screen_fx[pid] = nil
		elseif not keep then
			K.screen_fx[pid] = nil
			particle_map[pid] = nil

			if P.world then
				World.destroy_particles(P.world, live)
			end
		end
	end
end

function Sink:on_particle(pid, name, x, y, z, yaw, pitch, roll, scale)
	if PLAY.silent or not P.world or not name then
		return
	end

	local screen = false

	K.fp_linked[pid] = nil
	K.glow_names[pid] = K.third_person_only_fx[name] and name or nil

	if PLAY.fx_is_view_local(name) and not K.view_local_beams[name] then
		if not PLAY.plays_recorded_screen_fx(name) then
			particle_map[pid] = nil

			return
		end

		screen = true
	end

	PLAY.forget_orphan_fx(pid)

	if not Application.can_get_resource("particles", name) then
		particle_map[pid] = nil

		return
	end

	local id = World.create_particles(P.world, name, Vector3(x, y, z), PLAY.particle_rotation(yaw, pitch, roll))

	if id then
		particle_map[pid] = id

		if screen then
			K.screen_fx[pid] = true
		end

		PLAY.pin_fx_package(name)
		PLAY.note_fresh_particle(pid, name, x, y, z)

		if K.view_local_beams[name] or K.beam_core_units[name] then
			PLAY.note_beam(pid, id, name, x, y, z, yaw, pitch, roll)
		end
	else
		particle_map[pid] = nil
	end
end

K.beam_fx = {}
K.beam_core_units = {
	["content/fx/particles/weapons/rifles/meltagun/meltagun_beam_1p"] = "content/fx/meshes/weapons/meltagun_beam_core_1p",
	["content/fx/particles/weapons/rifles/meltagun/meltagun_beam_3p"] = "content/fx/meshes/weapons/meltagun_beam_core",
}
K.view_local_beams = {
	["content/fx/particles/weapons/rifles/meltagun/meltagun_beam_1p"] = true,
	["content/fx/particles/weapons/rifles/meltagun/meltagun_beam_muzzle_1p"] = true,
}
K.beam_max_length = 20
K.beam_grow_length = 0.3
K.beam_grow_width = 0.1
K.beam_width_start = 1.5
K.beam_width = 2
K.beam_width_wobble = 0.9

function PLAY.note_beam(pid, live, name, x, y, z, yaw, pitch, roll)
	local beam = K.beam_fx[pid]

	if beam then
		PLAY.drop_beam_core(beam)
	else
		beam = {}
		K.beam_fx[pid] = beam
	end

	beam.live = live
	beam.first_person = string.sub(name, -3) == "_1p"
	beam.custom_fov = false
	beam.born = PLAY.time or 0
	beam.recorded = false
	beam.x, beam.y, beam.z = x, y, z
	beam.yaw, beam.pitch, beam.roll = yaw, pitch, roll
	beam.length = 0
	beam.length_index = nil

	local unit_name = K.beam_core_units[name]

	if unit_name and Application.can_get_resource("unit", unit_name) then
		beam.length_index = World.find_particles_variable(P.world, name, "hit_distance")
		beam.unit = World.spawn_unit_ex(P.world, unit_name, nil, Vector3(x, y, z))
	end
end

function PLAY.drop_beam_core(beam)
	local unit = beam.unit

	beam.unit = nil

	if unit and P.world then
		World.destroy_unit(P.world, unit)
	end
end

function PLAY.clear_beams()
	for _, beam in pairs(K.beam_fx) do
		PLAY.drop_beam_core(beam)
	end

	K.beam_fx = {}
end

function PLAY.beam_core_scale(age, length)
	local length_scale = length * math.easeOutCubic(math.clamp01(age / K.beam_grow_length))
	local width

	if age <= K.beam_grow_width then
		width = math.lerp(K.beam_width_start, K.beam_width, math.ease_in_out_elastic(math.clamp01(age / K.beam_grow_width)))
	else
		width = math.lerp(K.beam_width, K.beam_width * K.beam_width_wobble, math.ease_in_out_cubic(math.abs(math.sin((age - K.beam_grow_width) * 2))))
	end

	return length_scale, width
end

function PLAY.place_beam_core(world, beam)
	local length_scale, width, length

	if beam.recorded then
		width, length_scale, length = beam.width, beam.length_scale, beam.core_length
	else
		length = beam.length
		length_scale, width = PLAY.beam_core_scale((PLAY.time or 0) - beam.born, length)
	end

	local unit = beam.unit
	local pose = Matrix4x4.from_quaternion_position_scale(PLAY.particle_rotation(beam.yaw, beam.pitch, beam.roll), Vector3(beam.x, beam.y, beam.z), Vector3(width, length_scale, width))

	Unit.set_local_pose(unit, 1, pose)
	World.update_unit(world, unit)
	Unit.set_scalar_for_materials(unit, "beam_length", length, true)
	Unit.set_scalar_for_materials(unit, "max_length", K.beam_max_length, true)
end

function PLAY.update_beams()
	local beams = K.beam_fx

	if next(beams) == nil then
		return
	end

	local world = P.world
	local eyes = PLAY.through_recorders_eyes()

	for pid, beam in pairs(beams) do
		if not world or particle_map[pid] ~= beam.live then
			PLAY.drop_beam_core(beam)

			beams[pid] = nil
		else
			local fov = beam.first_person and eyes
			local unit = beam.unit

			if fov and not beam.custom_fov then
				World.set_particles_use_custom_fov(world, beam.live, true)
			end

			if unit then
				if fov ~= beam.custom_fov then
					Unit.set_shader_pass_flag_for_meshes_in_unit_and_childs(unit, "custom_fov", fov)
				end

				PLAY.place_beam_core(world, beam)
			end

			beam.custom_fov = fov
		end
	end
end

K.fx_pins = {}
K.fx_pin_recheck = 10
K.fresh_particles = { tick = -1, list = {} }

function PLAY.note_fresh_particle(pid, name, x, y, z)
	local fresh = K.fresh_particles

	if fresh.tick ~= P.tick then
		fresh.tick = P.tick

		local list = fresh.list

		for i = #list, 1, -1 do
			list[i] = nil
		end
	end

	local list = fresh.list

	list[#list + 1] = pid
	list[#list + 1] = name
	list[#list + 1] = x or 0
	list[#list + 1] = y or 0
	list[#list + 1] = z or 0
end

function PLAY.fresh_particle_at(pid)
	local fresh = K.fresh_particles

	if fresh.tick ~= P.tick then
		return nil
	end

	local list = fresh.list

	for i = 1, #list - 4, 5 do
		if list[i] == pid then
			return list[i + 1], list[i + 2], list[i + 3], list[i + 4]
		end
	end

	return nil
end

K.gib_chunks = {}
K.gib_chunk_window = 1
K.gib_chunk_reach = 3

function PLAY.hold_gib_chunk(eid)
	local puppet = P.puppets[eid]
	local chunk = puppet and puppet.last_gib

	if not chunk then
		return false
	end

	puppet.last_gib = nil

	local vfx = chunk.vfx

	if type(vfx) ~= "table" or vfx.linked == false or not chunk.unit then
		return false
	end

	local names = {}
	local effect = vfx.particle_effect

	if type(effect) == "table" then
		for i = 1, #effect do
			names[effect[i]] = true
		end
	elseif type(effect) == "string" then
		names[effect] = true
	else
		return false
	end

	local chunks = K.gib_chunks

	chunks[#chunks + 1] = {
		unit = chunk.unit,
		names = names,
		node_name = vfx.node_name,
		policy = vfx.orphaned_policy or "destroy",
		deadline = (PLAY.time or 0) + K.gib_chunk_window,
	}

	return true
end

function PLAY.gib_chunk_position(unit)
	local p = Unit.world_position(unit, 1)

	return p.x, p.y, p.z
end

function PLAY.attach_to_gib_chunk(pid, live, node)
	local chunks = K.gib_chunks

	if #chunks == 0 then
		return false
	end

	local now = PLAY.time or 0

	for i = #chunks, 1, -1 do
		local chunk = chunks[i]

		if chunk.deadline < now or not Unit.alive(chunk.unit) then
			table.remove(chunks, i)
		end
	end

	local name, x, y, z = PLAY.fresh_particle_at(pid)

	if not name then
		return false
	end

	local best, best_d = nil, K.gib_chunk_reach * K.gib_chunk_reach

	for i = 1, #chunks do
		local chunk = chunks[i]

		if chunk.names[name] then
			local px, py, pz = PLAY.gib_chunk_position(chunk.unit)
			local dx, dy, dz = px - x, py - y, pz - z
			local d = dx * dx + dy * dy + dz * dz

			if d <= best_d then
				best, best_d = i, d
			end
		end
	end

	if not best then
		return false
	end

	local chunk = table.remove(chunks, best)
	local unit = chunk.unit
	local link_node = node

	if not PLAY.node_in_range(unit, link_node) then
		link_node = 1

		if type(chunk.node_name) == "string" and chunk.node_name ~= "" then
			if Unit.has_node(unit, chunk.node_name) then
				link_node = Unit.node(unit, chunk.node_name)
			end
		end
	end

	World.link_particles(P.world, live, unit, link_node, Matrix4x4.identity(), chunk.policy)
	PLAY.forget_orphan_fx(pid)

	return true
end

function PLAY.attach_stump_fx(eid)
	local puppet = P.puppets[eid]
	local stump = puppet and puppet.last_stump

	if not stump then
		return 0
	end

	puppet.last_stump = nil

	local vfx = stump.vfx
	local unit = stump.unit

	if type(vfx) ~= "table" or vfx.linked == false or not unit or not Unit.alive(unit) then
		return 0
	end

	local names = {}
	local effect = vfx.particle_effect

	if type(effect) == "table" then
		for i = 1, #effect do
			names[effect[i]] = true
		end
	elseif type(effect) == "string" then
		names[effect] = true
	end

	local fresh = K.fresh_particles

	if fresh.tick ~= P.tick then
		return 0
	end

	local node = 1

	if type(vfx.node_name) == "string" and vfx.node_name ~= "" then
		if Unit.has_node(unit, vfx.node_name) then
			node = Unit.node(unit, vfx.node_name)
		end
	end

	local attached = 0
	local list = fresh.list

	for i = 1, #list - 4, 5 do
		local pid, name = list[i], list[i + 1]
		local live = particle_map[pid]

		if live and names[name] and K.orphan_fx[pid] then
			World.link_particles(P.world, live, unit, node, Matrix4x4.identity(), vfx.orphaned_policy or "destroy")
			PLAY.forget_orphan_fx(pid)

			attached = attached + 1
		end
	end

	return attached
end

function PLAY.pin_fx_package(name)
	local pin = K.fx_pins[name]
	local now = PLAY.time or 0

	if pin and pin.id then
		return true
	end

	if pin and now >= pin.checked and now - pin.checked < K.fx_pin_recheck then
		return false
	end

	local manager = Managers.package

	if not manager:has_loaded(name) then
		K.fx_pins[name] = { checked = now }

		return false
	end

	local id = manager:load(name, "Replays_fx", nil)

	K.fx_pins[name] = { id = id, checked = now }

	return true
end

K.fx_pins_retiring = {}

function PLAY.hold_released_package(manager, id)
	local data = rawget(manager, "_load_call_data")
	local item = data and data[id]

	if not item or item.reference_name ~= "PackageSynchronizer" then
		return false
	end

	local name = item.package_name
	local pin = name and K.fx_pins[name]

	if not name or (pin and pin.id) then
		return false
	end

	K.fx_pins[name] = { id = manager:load(name, "Replays_hold", nil), checked = PLAY.time or 0 }

	return true
end

function PLAY.retire_fx_pins(world)
	local retiring = K.fx_pins_retiring

	for _, pin in pairs(K.fx_pins) do
		if pin.id then
			retiring[#retiring + 1] = { id = pin.id, world = world }
		end
	end

	K.fx_pins = {}
end

function PLAY.retire_icon_claims(world)
	local retiring = K.fx_pins_retiring

	for _, id in pairs(HL.take_icon_claims()) do
		if id then
			retiring[#retiring + 1] = { id = id, world = world }
		end
	end
end

function PLAY.world_exists(world)
	return world ~= nil and Managers.world:world_name(world) ~= nil
end

function PLAY.tick_fx_pins()
	local retiring = K.fx_pins_retiring

	if #retiring == 0 then
		return 0
	end

	local manager = Managers.package
	local alive = {}
	local released = 0

	for i = #retiring, 1, -1 do
		local entry = retiring[i]
		local world = entry.world

		if world ~= nil and alive[world] == nil then
			alive[world] = PLAY.world_exists(world)
		end

		if world == nil or not alive[world] then
			table.remove(retiring, i)

			manager:release(entry.id)

			released = released + 1
		end
	end

	return released
end

K.particle_pieces = {}

K.flashlights_lit = {}

function PLAY.special_slot_of(meta)
	local specials = meta and meta.specials

	if not specials then
		return nil
	end

	local wielded = meta.wielded_slot

	if wielded and specials[wielded] then
		return wielded
	end

	return meta.special_slot
end

function PLAY.flashlight_settings(eid)
	local meta = entity_meta[eid]
	local slot = PLAY.special_slot_of(meta)
	local template = slot and meta.templates and PLAY.weapon_template(meta.templates[slot])
	local flashlight = template and rawget(template, "flashlight_template")

	if type(flashlight) ~= "table" or type(flashlight.light) ~= "table" then
		return nil
	end

	return flashlight.light, slot
end

K.light_targets = {}

function K.light_target(out, n, unit, component, first_person)
	local entry = out[n]

	if not entry then
		entry = {}
		out[n] = entry
	end

	entry.unit, entry.component, entry.first_person = unit, component, first_person
end

function PLAY.flashlight_targets(eid, slot)
	local out = K.light_targets
	local n = 0
	local component_api = require("scripts/utilities/component")

	for pass = 1, 2 do
		local first_person = pass == 1
		local base, list, _, is_puppet = PLAY.slot_pieces(eid, slot, first_person)

		if base then
			local count = list and #list or 0

			for i = 0, count do
				local piece = i == 0 and base or list[i]

				if piece and Unit.alive(piece) then
					if is_puppet then
						if Unit.num_lights(piece) > 0 then
							n = n + 1

							K.light_target(out, n, piece, nil, false)
						end
					else
						local found = component_api.get_components_by_name(piece, "WeaponFlashlight")

						for j = 1, #found do
							n = n + 1

							K.light_target(out, n, piece, found[j], first_person)
						end
					end
				end
			end
		end
	end

	for i = #out, n + 1, -1 do
		out[i] = nil
	end

	return out
end

function PLAY.flashlight_seen_in_first_person(eid)
	local meta = entity_meta[eid]

	if meta and meta.is_viewer then
		return PLAY.pov_mode == "first_person" and SP ~= nil and SP.in_first_person(PLAY.local_unit)
	end

	return PLAY.pov_mode == "follow" and PLAY.follow_eid == eid and SP ~= nil and SP.target_eid == eid and SP.in_first_person(SP.wanted_unit)
end

function PLAY.set_light_template(light, settings)
	Light.set_ies_profile(light, settings.ies_profile)
	Light.set_correlated_color_temperature(light, settings.color_temperature)
	Light.set_intensity(light, settings.intensity)
	Light.set_volumetric_intensity(light, settings.volumetric_intensity)
	Light.set_casts_shadows(light, settings.cast_shadows)
	Light.set_spot_angle_start(light, settings.spot_angle.min)
	Light.set_spot_angle_end(light, settings.spot_angle.max)
	Light.set_spot_reflector(light, settings.spot_reflector)
	Light.set_falloff_start(light, settings.falloff.near)
	Light.set_falloff_end(light, settings.falloff.far)
end

function PLAY.switch_flashlight(target, settings, on)
	local unit = target.unit
	local was = K.flashlights_lit[unit]

	if target.component then
		if on then
			if not was then
				target.component.set_template(target.component, unit, settings)
			end

			target.component.enable(target.component, unit)
		elseif was then
			target.component.disable(target.component, unit)
		end
	elseif on ~= (was ~= nil) then
		local light = Unit.num_lights(unit) > 0 and Unit.light(unit, 1)

		if light then

			if on then
				PLAY.set_light_template(light, settings)
				Light.set_enabled(light, true)
				Unit.set_vector3_for_materials(unit, "light_color", Light.color_with_intensity(light))
			else
				Light.set_enabled(light, false)
				Unit.set_vector3_for_materials(unit, "light_color", Vector3(0, 0, 0))
			end
		end
	end

	if not on then
		K.flashlights_lit[unit] = nil

		return
	end

	if not was then
		was = {}
		K.flashlights_lit[unit] = was
	end

	was.unit, was.component, was.first_person = unit, target.component, target.first_person
end

function PLAY.update_flashlights()
	for i = 1, #player_eids do
		local eid = player_eids[i]
		local meta = entity_meta[eid]

		if meta and meta.specials then
			local light, slot = PLAY.flashlight_settings(eid)

			if light then
				local held = meta.specials[slot]
				local on = held ~= nil and held.active == true and meta.wielded_slot == slot

				if on or meta.flashlight_on then
					local in_first_person = on and PLAY.flashlight_seen_in_first_person(eid)
					local targets = PLAY.flashlight_targets(eid, slot)

					for j = 1, #targets do
						local target = targets[j]
						local lit = on and target.first_person == (in_first_person == true)

						PLAY.switch_flashlight(target, target.first_person and light.first_person or light.third_person, lit)
					end

					meta.flashlight_on = on or nil
				end
			end
		end
	end
end

K.piece_looks = {}
K.looks_applied = setmetatable({}, { __mode = "k" })
K.piece_declared = setmetatable({}, { __mode = "k" })
K.driven_pieces = {}
K.applying_look = false
K.gated_slots = { "slot_primary", "slot_secondary" }
K.look_members = {
	"start_time_variable_name",
	"stop_time_variable_name",
	"on_off_variable_name",
	"charge_level_variable_name",
	"intensity_variable_name",
	"direction_variable_name",
	"stance_trigger_variable_name",
}
K.coil_default_variable = "external_overheat_glow"
K.ammo_display_variables = { "frame_enabled", "charge", "warning", "steps", "color" }
K.heat_display_pair = "display_01|charge_warning"
K.trail_pairs = {
	{ "critical_material_slot_name", "critical_strike_variable_name" },
	{ "powered_material_slot_name", "powered_variable_name" },
}

function PLAY.look_key(eid, slot, first_person, index, kind, name)
	return string.format("%d|%s|%d|%d|%s|%s", eid or 0, slot, first_person and 1 or 0, index or 0, kind, name)
end

function PLAY.look_time_now()
	local t = World.time(P.world)

	return type(t) == "number" and t == t and t or nil
end

function PLAY.store_piece_look(key, look)
	K.piece_looks[key] = look

	return PLAY.apply_piece_look(key, look)
end

function Sink:on_piece_flow(eid, slot, flags, index, event)
	local group = type(event) == "string" and C.PIECE_FLOW_GROUP[event]

	if type(slot) ~= "string" or not group or index == C.PIECE_RIG then
		return
	end

	local first_person = bit.band(flags or 0, C.PIECE_FLAG.FIRST_PERSON) ~= 0

	if group == "special" then
		PLAY.store_piece_flow(eid, slot, not first_person, index, group, event)
	elseif first_person then
		return
	else
		local meta = entity_meta[eid]

		if not meta or meta.is_viewer then
			return
		end
	end

	PLAY.store_piece_flow(eid, slot, first_person, index, group, event)
end

function PLAY.store_piece_flow(eid, slot, first_person, index, group, event)
	local key = PLAY.look_key(eid, slot, first_person, index, "f", group)
	local look = {
		eid = eid,
		slot = slot,
		first_person = first_person,
		index = index,
		kind = "f",
		group = group,
		value = event,
	}

	if PLAY.silent then
		K.piece_looks[key] = look

		return false
	end

	return PLAY.store_piece_look(key, look)
end

function Sink:on_piece_visibility(eid, slot, flags, index, group, visible)
	if type(slot) ~= "string" or type(group) ~= "string" or group == "" or index == C.PIECE_RIG then
		return
	end

	local first_person = bit.band(flags or 0, C.PIECE_FLAG.FIRST_PERSON) ~= 0

	PLAY.store_piece_look(PLAY.look_key(eid, slot, first_person, index, "v", group), {
		eid = eid,
		slot = slot,
		first_person = first_person,
		index = index,
		kind = "v",
		group = group,
		value = visible == true,
	})
end

function Sink:on_piece_light(eid, slot, flags, index, light, kind, a, b, c)
	if type(slot) ~= "string" or index == C.PIECE_RIG then
		return
	end

	local first_person = bit.band(flags or 0, C.PIECE_FLAG.FIRST_PERSON) ~= 0
	local look = {
		eid = eid,
		slot = slot,
		first_person = first_person,
		index = index,
		kind = "l",
		light = light,
		light_kind = kind,
		a = a,
		b = b,
		c = c,
	}

	look.value = look

	PLAY.store_piece_look(PLAY.look_key(eid, slot, first_person, index, "l", light .. ":" .. kind), look)
end

function Sink:on_piece_material(eid, slot, flags, index, material, variable, value)
	if type(slot) ~= "string" or index == C.PIECE_RIG or type(value) ~= "number" or value ~= value then
		return
	end

	if type(material) ~= "string" or material == "" or type(variable) ~= "string" or variable == "" then
		return
	end

	if bit.band(flags or 0, C.PIECE_FLAG.TIME) ~= 0 then
		local now = PLAY.look_time_now()

		if not now then
			return
		end

		value = now - value
	end

	local first_person = bit.band(flags or 0, C.PIECE_FLAG.FIRST_PERSON) ~= 0

	PLAY.store_piece_look(PLAY.look_key(eid, slot, first_person, index, "m", material .. "|" .. variable), {
		eid = eid,
		slot = slot,
		first_person = first_person,
		index = index,
		kind = "m",
		material = material,
		variable = variable,
		value = value,
	})
end

function Sink:on_piece_materials(eid, slot, flags, index, variable, value, recursive)
	if type(slot) ~= "string" or index == C.PIECE_RIG or type(variable) ~= "string" or variable == "" then
		return
	end

	if type(value) ~= "number" or value ~= value then
		return
	end

	local first_person = bit.band(flags or 0, C.PIECE_FLAG.FIRST_PERSON) ~= 0

	PLAY.store_piece_look(PLAY.look_key(eid, slot, first_person, index, "p", variable), {
		eid = eid,
		slot = slot,
		first_person = first_person,
		index = index,
		kind = "p",
		variable = variable,
		value = value,
		recursive = recursive == true,
	})
end

function Sink:on_piece_vector(eid, slot, flags, index, kind, material, variable, x, y, z, recursive)
	if type(slot) ~= "string" or index == C.PIECE_RIG or type(variable) ~= "string" or variable == "" then
		return
	end

	if kind == C.PIECE_VECTOR_KIND.SINGLE3 and (type(material) ~= "string" or material == "") then
		return
	end

	if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then
		return
	end

	local first_person = bit.band(flags or 0, C.PIECE_FLAG.FIRST_PERSON) ~= 0

	PLAY.store_piece_look(PLAY.look_key(eid, slot, first_person, index, "w" .. tostring(kind), (material or "") .. "|" .. variable), {
		eid = eid,
		slot = slot,
		first_person = first_person,
		index = index,
		kind = "w",
		vector_kind = kind,
		material = material,
		variable = variable,
		x = x,
		y = y,
		z = z,
		recursive = recursive == true,
		value = string.format("%.5f|%.5f|%.5f", x, y, z),
	})
end

function Sink:on_decal(...)
	local world = mod.rec.world

	if world then
		world.on_decal(...)
	end
end

function Sink:on_level_msg(index, args, n)
	local world = mod.rec.world
	local LS = mod.rec.levelstate

	if LS then
		local seq = LS.next_seq(P.tick)

		if PLAY.silent and LS.holds(index) then
			return
		end

		LS.note_msg(index, args, seq)
		LS.remember_state(index, args)
	end

	if world then
		world.on_level_msg(index, args, n)
	end
end

function Sink:on_music(kind, name, value)
	local world = mod.rec.world

	if world then
		world.on_music(kind, name, value)
	end
end

function Sink:on_mood(eid, mood, status, age)
	local world = mod.rec.world

	if world then
		world.on_mood(eid, mood, status, age)
	end
end

function Sink:on_minion_seed(eid, seed, template, zone)
	local world = mod.rec.world

	if world then
		world.on_minion_seed(eid, seed, template, zone)
	end
end

function Sink:on_entity_flow(eid, event)
	local world = mod.rec.world

	if K.clouds[eid] then
		return
	end

	if world and not PLAY.silent then
		world.on_entity_flow(eid, event)
	end
end

function Sink:on_impact(name, attacker, target, px, py, pz, dx, dy, dz, nx, ny, nz, flags)
	local world = mod.rec.world

	if world then
		world.on_impact(name, attacker, target, px, py, pz, dx, dy, dz, nx, ny, nz, flags)
	end
end

function Sink:on_anim_speed(eid, first_person, name, value)
	local n = K.anim_queue_n

	if n >= K.anim_queue_cap then
		return
	end

	local slot = K.anim_queue[n + 1]

	if not slot then
		slot = {}
		K.anim_queue[n + 1] = slot
	end

	slot[1] = eid
	slot[2] = nil
	slot[3] = first_person == true
	slot[4] = name
	slot[5] = nil
	slot[6] = nil
	slot[7] = value
	K.anim_queue_n = n + 1
end

function PLAY.set_anim_speed(unit, name, value)
	if not unit or not Unit.alive(unit) or type(name) ~= "string" or type(value) ~= "number" or value ~= value or not Unit.has_animation_state_machine(unit) then
		return false
	end

	local index = Unit.animation_find_variable(unit, name)

	if not index then
		return false
	end

	Unit.animation_set_variable(unit, index, value)

	return true
end

function PLAY.apply_anim_speed(eid, first_person, name, value)
	local applied = false
	local pov = PLAY.pov
	local local_unit = pov and pov.eid == eid and PLAY.local_unit or nil

	if first_person then
		if local_unit and Unit.alive(local_unit) and PLAY.set_anim_speed(PLAY.first_person_unit(local_unit), name, value) then
			applied = true
		end

		local bot = SP and SP.bots and SP.bots[eid]
		local rig = bot and SP.first_person_rig and SP.first_person_rig(bot)

		if rig and PLAY.set_anim_speed(rig, name, value) then
			applied = true
		end
	else
		if local_unit and PLAY.set_anim_speed(local_unit, name, value) then
			applied = true
		end

		if PLAY.set_anim_speed(P.unit_of(eid), name, value) then
			applied = true
		end
	end

	return applied
end

function Sink:on_minigame(eid, level_index, active, progression)
	local world = mod.rec.world
	local meta = entity_meta[eid]

	if world then
		world.on_minigame(eid, level_index, active, progression, meta and meta.is_viewer == true)
	end
end

function PLAY.watched_is_viewer()
	local meta = PLAY.pov and entity_meta[PLAY.pov.eid]

	return meta and meta.is_viewer == true or false
end

function PLAY.listening_eid()
	if PLAY.pov_mode == "free" then
		return nil, false
	end

	local eid = PLAY.view_eid()
	local meta = eid and entity_meta[eid]

	return eid, meta ~= nil and meta.is_local == true
end

function PLAY.player_wwise_state(eid)
	local states = K.player_wwise_states

	if not states then
		states = require("scripts/settings/wwise_game_sync/wwise_game_sync_settings").state_groups.player_state
		K.player_wwise_states = states
	end

	local meta = eid and entity_meta[eid]

	if not meta then
		return states.none
	end

	local state = meta.state and states.character_state[meta.state]

	if not state and meta.corruption and meta.wounds and meta.wounds - math.floor(meta.corruption / 1000 * meta.wounds) == 1 then
		state = states.character_status.last_wound
	end

	return state or states.none
end

function Sink:on_entity_light(eid, index, kind, a, b, c)
	local world = mod.rec.world

	if world then
		world.on_entity_light(eid, index, kind, a, b, c)
	end
end

function Sink:on_piece_vector4(eid, slot, flags, index, variable, x, y, z, a, recursive)
	if type(slot) ~= "string" or index == C.PIECE_RIG or type(variable) ~= "string" or variable == "" then
		return
	end

	local first_person = bit.band(flags or 0, C.PIECE_FLAG.FIRST_PERSON) ~= 0

	PLAY.store_piece_look(PLAY.look_key(eid, slot, first_person, index, "4", variable), {
		eid = eid,
		slot = slot,
		first_person = first_person,
		index = index,
		kind = "4",
		variable = variable,
		x = x,
		y = y,
		z = z,
		a = a,
		recursive = recursive == true,
		value = string.format("%.5f|%.5f|%.5f|%.5f", x, y, z, a),
	})
end

function Sink:on_piece_vector2(eid, slot, flags, index, material, variable, x, y)
	if type(slot) ~= "string" or index == C.PIECE_RIG or type(x) ~= "number" or type(y) ~= "number" or x ~= x or y ~= y then
		return
	end

	if type(material) ~= "string" or material == "" or type(variable) ~= "string" or variable == "" then
		return
	end

	local first_person = bit.band(flags or 0, C.PIECE_FLAG.FIRST_PERSON) ~= 0

	PLAY.store_piece_look(PLAY.look_key(eid, slot, first_person, index, "2", material .. "|" .. variable), {
		eid = eid,
		slot = slot,
		first_person = first_person,
		index = index,
		kind = "2",
		material = material,
		variable = variable,
		x = x,
		y = y,
		value = x * 65536 + y,
	})
end

function PLAY.component_field(unit, guid, component_name, field)
	local value = Unit.get_data(unit, "components", guid, "component_data", field)

	if value ~= nil then
		return value
	end

	local registry = rawget(_G, "Components")
	local definition = type(registry) == "table" and rawget(registry, component_name)
	local data = type(definition) == "table" and rawget(definition, "component_data")
	local entry = type(data) == "table" and rawget(data, field)

	return type(entry) == "table" and rawget(entry, "value") or nil
end

function PLAY.piece_declared(unit)
	local cached = K.piece_declared[unit]

	if cached then
		return cached
	end

	local declared = {}
	local get, has = Unit.get_data, Unit.has_data

	for g = 1, 64 do
		local guid = get(unit, "component_guids", g)

		if not guid then
			break
		end

		local name = get(unit, "components", guid, "name")

		if name == "WeaponMaterialVariables" then
			for j = 1, 64 do
				if not has(unit, "components", guid, "component_data", "material_variables", j) then
					break
				end

				local material = get(unit, "components", guid, "component_data", "material_variables", j, "material_slot_name")

				if type(material) == "string" and material ~= "" then
					for m = 1, #K.look_members do
						local variable = get(unit, "components", guid, "component_data", "material_variables", j, K.look_members[m])

						if type(variable) == "string" and variable ~= "" then
							declared[material .. "|" .. variable] = true
						end
					end
				end
			end
		elseif name == "PlasmaCoil" then
			local material = get(unit, "components", guid, "component_data", "coil_material_slot_name")
			local variable = get(unit, "components", guid, "component_data", "coil_variable_name")

			if type(variable) ~= "string" or variable == "" then
				variable = K.coil_default_variable
			end

			if type(material) == "string" and material ~= "" then
				declared[material .. "|" .. variable] = true
			end
		elseif name == "OverheatDisplay" then
			declared[K.heat_display_pair] = true
		elseif name == "AmmoDisplay" then
			local material = PLAY.component_field(unit, guid, name, "material_slot_name")

			if type(material) == "string" and material ~= "" then
				for v = 1, #K.ammo_display_variables do
					declared[material .. "|" .. K.ammo_display_variables[v]] = true
				end
			end
		elseif name == "WeaponSpecialDisplay" then
			local material = PLAY.component_field(unit, guid, name, "material_slot_name")
			local variable = PLAY.component_field(unit, guid, name, "material_variable_name")

			if type(material) == "string" and material ~= "" and type(variable) == "string" and variable ~= "" then
				declared[material .. "|" .. variable] = true
			end
		elseif name == "SweepTrail" then
			for p = 1, #K.trail_pairs do
				local pair = K.trail_pairs[p]
				local variable = get(unit, "components", guid, "component_data", pair[2])

				if type(variable) == "string" and variable ~= "" then
					for j = 1, 64 do
						if not has(unit, "components", guid, "component_data", pair[1], j) then
							break
						end

						local material = get(unit, "components", guid, "component_data", pair[1], j, "slot_name")

						if type(material) == "string" and material ~= "" then
							declared[material .. "|" .. variable] = true
						end
					end
				end
			end
		end
	end

	K.piece_declared[unit] = declared

	return declared
end

function PLAY.apply_piece_look(key, look)
	local piece = PLAY.piece_unit(look.eid, look.slot, look.first_person, look.index)

	if not piece then
		return false
	end

	local applied = K.looks_applied[piece]

	if applied and applied[key] == look.value then
		return true
	end

	local ok = false

	K.applying_look = true

	if look.kind == "v" then
		ok = Unit.has_visibility_group(piece, look.group)

		if ok then
			Unit.set_visibility(piece, look.group, look.value)
		end
	elseif look.kind == "f" then
		Unit.flow_event(piece, look.value)

		ok = true
	elseif look.kind == "l" then
		ok = mod.rec.world.apply_light(piece, look.light, look.light_kind, look.a, look.b, look.c)
	elseif look.kind == "p" then
		Unit.set_scalar_for_materials(piece, look.variable, look.value, look.recursive)

		ok = true
	elseif look.kind == "4" then
		Unit.set_vector4_for_materials(piece, look.variable, Quaternion.from_elements(look.x, look.y, look.z, look.a), look.recursive)

		ok = true
	elseif look.kind == "w" and look.vector_kind ~= C.PIECE_VECTOR_KIND.SINGLE3 then
		if look.vector_kind == C.PIECE_VECTOR_KIND.ALL3 then
			Unit.set_vector3_for_materials(piece, look.variable, Vector3(look.x, look.y, look.z), look.recursive)
		else
			Unit.set_vector2_for_materials(piece, look.variable, Vector2(look.x, look.y), look.recursive)
		end

		ok = true
	elseif PLAY.piece_declared(piece)[look.material .. "|" .. look.variable] then
		ok = true

		if look.kind == "2" then
			Unit.set_vector2_for_material(piece, look.material, look.variable, Vector2(look.x, look.y))
		elseif look.kind == "m" then
			Unit.set_scalar_for_material(piece, look.material, look.variable, look.value)
		elseif look.kind == "w" then
			Unit.set_vector3_for_material(piece, look.material, look.variable, Vector3(look.x, look.y, look.z))
		else
			ok = false
		end
	end

	K.applying_look = false

	if not applied then
		applied = {}
		K.looks_applied[piece] = applied
	end

	applied[key] = look.value

	return ok
end

function PLAY.update_piece_looks()
	for key, look in pairs(K.piece_looks) do
		PLAY.apply_piece_look(key, look)
	end
end

function PLAY.clear_piece_looks()
	for piece, applied in pairs(K.looks_applied) do
		for _, value in pairs(applied) do
			local undo = type(value) == "string" and C.PIECE_FLOW_RESET[value]

			if undo and Unit.alive(piece) then
				Unit.flow_event(piece, undo)
			end
		end
	end

	K.piece_looks = {}
	K.looks_applied = setmetatable({}, { __mode = "k" })
	K.piece_declared = setmetatable({}, { __mode = "k" })
end

function PLAY.piece_gate(unit)
	return not K.applying_look and K.driven_pieces[unit] == true
end

function PLAY.refresh_driven_pieces()
	local set = {}
	local owners = {}
	local viewer = PLAY.local_unit

	if viewer and Unit.alive(viewer) then
		owners[#owners + 1] = viewer
	end

	if SP and type(SP.bots) == "table" then
		for _, bot in pairs(SP.bots) do
			local unit = bot.unit

			if unit and Unit.alive(unit) then
				owners[#owners + 1] = unit
			end
		end
	end

	for i = 1, #owners do
		local loadout = ScriptUnit.has_extension(owners[i], "visual_loadout_system")
		local equipment = loadout and rawget(loadout, "_equipment")

		if type(equipment) == "table" then
			for s = 1, #K.gated_slots do
				local slot = equipment[K.gated_slots[s]]

				if type(slot) == "table" then
					for pass = 1, 2 do
						local base = pass == 1 and slot.unit_1p or slot.unit_3p

						if base then
							set[base] = true

							local map = pass == 1 and slot.attachments_by_unit_1p or slot.attachments_by_unit_3p
							local list = type(map) == "table" and map[base] or nil

							if type(list) == "table" then
								for j = 1, #list do
									set[list[j]] = true
								end
							end
						end
					end
				end
			end
		end
	end

	K.driven_pieces = set
end

function PLAY.clear_flashlights()
	for unit, target in pairs(K.flashlights_lit) do
		if Unit.alive(unit) then
			PLAY.switch_flashlight(target, nil, false)
		end
	end

	K.flashlights_lit = {}
end

K.particle_poses = {}
K.fp_linked = {}

function Sink:on_particle_link_pose(pid, tx, ty, tz, qx, qy, qz, qw, sx, sy, sz)
	K.particle_poses[pid] = { tx, ty, tz, qx, qy, qz, qw, sx, sy, sz }
end

function PLAY.take_link_pose(pid)
	local held = K.particle_poses[pid]

	K.particle_poses[pid] = nil

	return held
end

function PLAY.link_pose(held)
	if not held then
		return Matrix4x4.identity()
	end

	local pose = Matrix4x4.from_quaternion_position(Quaternion.from_elements(held[4], held[5], held[6], held[7]), Vector3(held[1], held[2], held[3]))

	Matrix4x4.set_scale(pose, Vector3(held[8], held[9], held[10]))

	return pose
end

function Sink:on_particle_piece(pid, eid, slot, flags, index, node)
	K.particle_pieces[pid] = {
		eid = eid,
		slot = slot,
		first_person = bit.band(flags or 0, C.PIECE_FLAG.FIRST_PERSON) ~= 0,
		index = index,
		node = node,
	}
end

function PLAY.weapon_template(name)
	if type(name) ~= "string" then
		return nil
	end

	local short = string.match(name, "([^/]+)$") or name
	local template = rawget(require("scripts/settings/equipment/weapon_templates/weapon_templates"), short)

	return type(template) == "table" and template or nil
end

function PLAY.piece_owner(eid, first_person)
	local meta = entity_meta[eid]

	if meta and meta.is_viewer then
		local unit = PLAY.local_unit

		return unit and Unit.alive(unit) and unit or nil, false
	end

	if first_person then
		local unit = SP and SP.unit_for(eid)

		return unit and Unit.alive(unit) and unit or nil, false
	end

	local puppet = P.puppets[eid]
	local unit = puppet and puppet.unit

	return unit and Unit.alive(unit) and unit or nil, true
end

function PLAY.slot_pieces(eid, slot_name, first_person)
	local owner, is_puppet = PLAY.piece_owner(eid, first_person)

	if not owner or type(slot_name) ~= "string" then
		return nil
	end

	local slot = nil

	if is_puppet then
		local puppet = P.puppets[eid]
		local spawner = puppet and puppet.spawner
		local data = spawner and rawget(spawner, "_character_spawn_data")
		local slots = data and data.slots

		slot = type(slots) == "table" and slots[slot_name] or nil

		if not slot then
			local gear = puppet and type(puppet.slots) == "table" and puppet.slots[slot_name]

			if type(gear) == "table" and gear.unit and not first_person then
				return gear.unit, type(gear.attachments) == "table" and gear.attachments or nil, owner, is_puppet
			end
		end
	else
		local loadout = ScriptUnit.has_extension(owner, "visual_loadout_system")
		local equipment = loadout and rawget(loadout, "_equipment")

		slot = type(equipment) == "table" and equipment[slot_name] or nil
	end

	if type(slot) ~= "table" then
		return nil
	end

	local use_1p = first_person
	local base = use_1p and slot.unit_1p or slot.unit_3p
	local map = use_1p and slot.attachments_by_unit_1p or slot.attachments_by_unit_3p
	local list = base and type(map) == "table" and map[base] or nil

	return base, type(list) == "table" and list or nil, owner, is_puppet
end

function PLAY.piece_unit(eid, slot_name, first_person, index)
	if index == C.PIECE_RIG then
		local owner = PLAY.piece_owner(eid, true)
		local fp = owner and ScriptUnit.has_extension(owner, "first_person_system")

		local rig = fp and fp:first_person_unit()

		return rig and Unit.alive(rig) and rig or nil
	end

	local base, list = PLAY.slot_pieces(eid, slot_name, first_person)
	local unit = nil

	if index == 0 then
		unit = base
	elseif list then
		unit = list[index]
	end

	return unit and Unit.alive(unit) and unit or nil
end

function PLAY.node_in_range(unit, node)
	if type(node) ~= "number" or node < 1 then
		return false
	end

	return unit ~= nil and Unit.alive(unit) and node <= Unit.num_scene_graph_items(unit)
end

function PLAY.link_to_piece_node(pid, live, unit, node, pose)
	if not unit or not PLAY.node_in_range(unit, node) then
		return false
	end

	World.link_particles(P.world, live, unit, node, PLAY.link_pose(pose), "destroy")
	PLAY.forget_orphan_fx(pid)

	return true
end

function PLAY.watching_through(eid)
	if eid == nil or PLAY.watched_body_eid ~= eid then
		return false
	end

	local meta = entity_meta[eid]

	return meta ~= nil and not meta.is_viewer
end

function PLAY.viewer_seen_from_outside(eid)
	local meta = entity_meta[eid]

	if not meta or not meta.is_viewer then
		return false
	end

	local unit = PLAY.local_unit
	local fp = unit and Unit.alive(unit) and ScriptUnit.has_extension(unit, "first_person_system")

	if not fp then
		return false
	end

	return fp:is_in_first_person_mode() == false
end

function Sink:on_particle_link(pid, name, eid, node)
	local live = particle_map[pid]
	local piece = K.particle_pieces[pid]
	local pose = PLAY.take_link_pose(pid)

	K.particle_pieces[pid] = nil
	K.fp_linked[pid] = nil

	if not live or not P.world then
		return
	end

	if piece then
		local first_person = piece.first_person

		if first_person and PLAY.viewer_seen_from_outside(piece.eid) then
			first_person = false
		end

		local into_eyes = not first_person and PLAY.watching_through(piece.eid)
		local unit = PLAY.piece_unit(piece.eid, piece.slot, first_person or into_eyes, piece.index)

		if into_eyes and PLAY.link_to_piece_node(pid, live, unit, piece.node, pose) then
			K.fp_linked[pid] = true

			World.set_particles_use_custom_fov(P.world, live, true)

			return
		end

		if into_eyes then
			unit = PLAY.piece_unit(piece.eid, piece.slot, false, piece.index)
		end

		if PLAY.link_to_piece_node(pid, live, unit, piece.node, pose) then
			if first_person then
				K.fp_linked[pid] = true
			end

			return
		end

		PLAY.adopt_orphan_fx(pid, piece.eid ~= C.INVALID_ID and piece.eid or nil)

		return
	end

	local unit = P.unit_of(eid)

	if unit and Unit.alive(unit) then
		PLAY.forget_orphan_fx(pid)

		World.link_particles(P.world, live, unit, node or 1, PLAY.link_pose(pose), "destroy")

		local glow_name = K.glow_names[pid]

		if glow_name then
			K.body_glows[pid] = { name = glow_name, eid = eid, node = node or 1 }

			PLAY.update_body_glow(pid, K.body_glows[pid])
		end

		return
	end

	local meta = eid ~= C.INVALID_ID and entity_meta[eid] or nil

	if meta then
		PLAY.adopt_orphan_fx(pid, eid)
	else
		if PLAY.attach_to_gib_chunk(pid, live, node) then
			return
		end

		PLAY.adopt_orphan_fx(pid, nil)
	end
end

K.third_person_only_fx = {
	["content/fx/particles/player_buffs/buff_dauntless_banner_blessed"] = true,
	["content/fx/particles/player_buffs/buff_preacher_holy_light"] = true,
}
K.body_glows = {}
K.glow_names = {}

function PLAY.update_body_glow(pid, glow)
	local live = particle_map[pid]

	if PLAY.watched_body_eid == glow.eid then
		if live and P.world then
			particle_map[pid] = nil

			World.destroy_particles(P.world, live)
		end

		return
	end

	local unit = not live and P.world and P.unit_of(glow.eid)

	if not unit or not PLAY.node_in_range(unit, glow.node) then
		return
	end

	live = World.create_particles(P.world, glow.name, Unit.world_position(unit, glow.node))

	if live then
		particle_map[pid] = live

		World.link_particles(P.world, live, unit, glow.node, Matrix4x4.identity(), "destroy")
	end
end

function PLAY.update_body_glows()
	for pid, glow in pairs(K.body_glows) do
		PLAY.update_body_glow(pid, glow)
	end
end

function Sink:on_particle_stop(pid, mode)
	PLAY.forget_orphan_fx(pid)

	K.particle_poses[pid] = nil
	K.fp_linked[pid] = nil
	K.body_glows[pid] = nil
	K.glow_names[pid] = nil

	K.particle_pieces[pid] = nil

	local live = particle_map[pid]

	if not live or not P.world then
		return
	end

	particle_map[pid] = nil

	if mode == C.PARTICLE_STOP_MODE.STOP_SPAWNING then
		World.stop_spawning_particles(P.world, live)
	else
		World.destroy_particles(P.world, live)
	end
end

function PLAY.particle_rotation(yaw, pitch, roll)
	return Quaternion.from_yaw_pitch_roll((yaw or 0) * ANG_INV, (pitch or 0) * ANG_INV, (roll or 0) * ANG_INV)
end

function Sink:on_particle_move(pid, x, y, z, yaw, pitch, roll)
	local live = particle_map[pid]

	if not live or not P.world then
		return
	end

	World.move_particles(P.world, live, Vector3(x, y, z), PLAY.particle_rotation(yaw, pitch, roll))

	local beam = K.beam_fx[pid]

	if beam then
		beam.x, beam.y, beam.z = x, y, z
		beam.yaw, beam.pitch, beam.roll = yaw, pitch, roll
	end
end

function Sink:on_particle_var(pid, index, x, y, z)
	if PLAY.silent or not P.world then
		return
	end

	local live = particle_map[pid]

	if not live then
		return
	end

	local beam = K.beam_fx[pid]

	if beam and index == beam.length_index then
		beam.length = x
	end

	local playing = World.are_particles_playing(P.world, live) == true

	if not playing then
		return
	end

	World.set_particles_variable(P.world, live, index, Vector3(x, y, z))
end

function PLAY.set_particle_material(world, live, kind, cloud, variable, a, b, c, d)
	local KIND = C.PARTICLE_MATERIAL_KIND

	if kind == KIND.EMIT_RATE then
		if cloud then
			World.set_particles_emit_rate_multiplier(world, live, a, cloud)
		else
			World.set_particles_emit_rate_multiplier(world, live, a)
		end

		return true
	end

	if type(cloud) ~= "string" or type(variable) ~= "string" then
		return false
	end

	if not World.has_particles_material(world, live, cloud) then
		return false
	end

	if kind == KIND.SCALAR then
		World.set_particles_material_scalar(world, live, cloud, variable, a)
	elseif kind == KIND.VECTOR2 then
		World.set_particles_material_vector2(world, live, cloud, variable, Vector2(a, b))
	elseif kind == KIND.VECTOR3 then
		World.set_particles_material_vector3(world, live, cloud, variable, Vector3(a, b, c))
	elseif kind == KIND.VECTOR4 then
		World.set_particles_material_vector4(world, live, cloud, variable, Quaternion.from_elements(a, b, c, d))
	else
		return false
	end

	return true
end

function Sink:on_particle_material(pid, kind, cloud, variable, a, b, c, d)
	if PLAY.silent or not P.world then
		return
	end

	local live = particle_map[pid]

	if not live then
		return
	end

	if kind == C.PARTICLE_MATERIAL_KIND.BEAM_CORE then
		local beam = K.beam_fx[pid]

		if beam then
			beam.recorded = true
			beam.width, beam.length_scale, beam.core_length = a, b, c
		end

		return
	end

	local world = P.world
	local playing = World.are_particles_playing(world, live) == true

	if not playing then
		return
	end

	if kind == C.PARTICLE_MATERIAL_KIND.CUSTOM_FOV then
		if a == 0 or not K.fp_linked[pid] then
			return
		end

		World.set_particles_use_custom_fov(world, live, true)

		return
	end

	PLAY.set_particle_material(world, live, kind, cloud, variable, a, b, c, d)
end

function Sink:on_particle_surface(pid, eid)
	local live = particle_map[pid]

	if not live or not P.world then
		return
	end

	local unit = P.unit_of(eid)

	if unit and Unit.alive(unit) then
		PLAY.forget_orphan_fx(pid)

		World.set_particles_surface_effect(P.world, live, unit, nil, nil, true)

		return
	end

	PLAY.adopt_orphan_fx(pid, eid ~= C.INVALID_ID and entity_meta[eid] and eid or nil)
end

function PLAY.apply_material(eid, name, x, y, z, tree)
	local unit = P.unit_of(eid)

	if not unit or not Unit.alive(unit) then
		return false
	end

	if tree then
		Unit.set_vector3_for_materials_in_unit_and_childs(unit, name, Vector3(x, y, z))

		return true
	end

	Unit.set_vector3_for_materials(unit, name, Vector3(x, y, z), true)

	return true
end

function Sink:on_material(eid, name, x, y, z, tree)
	local meta = entity_meta[eid]

	if not meta or not name then
		return
	end

	local mats = meta.mats

	if x == 0 and y == 0 and z == 0 then
		if mats then
			mats[name] = nil
		end
	else
		if not mats then
			mats = {}
			meta.mats = mats
		end

		mats[name] = { x, y, z, tree }
	end

	PLAY.apply_material(eid, name, x, y, z, tree)
end

function Sink:on_material_tree(eid, name, x, y, z)
	self:on_material(eid, name, x, y, z, true)
end

function PLAY.ailment_modules()
	if K.ailment == nil then
		K.ailment = { require("scripts/utilities/ailment"), require("scripts/settings/ailments/ailment_settings").effect_templates }
	end

	if K.ailment then
		return K.ailment[1], K.ailment[2]
	end

	return nil
end

function PLAY.ailment_textures_ready(template)
	local textures = template.material_textures

	if not textures then
		return true
	end

	for _, data in pairs(textures) do
		if not Application.can_get_resource("texture", data.resource) then
			return false
		end
	end

	return true
end

function PLAY.apply_ailment(eid, meta)
	local name = meta.ailment
	local unit = name and P.unit_of(eid)

	if not unit or not Unit.alive(unit) then
		return false
	end

	local Ailment, templates = PLAY.ailment_modules()
	local template = templates and templates[name]

	if not template then
		return false
	end

	if not PLAY.ailment_textures_ready(template) then
		return false
	end

	Ailment.play_ailment_effect_template(unit, name, true)

	local age = ((PLAY.tick or 0) - (meta.ailment_tick or PLAY.tick or 0)) * PLAY.tick_period

	if age > 0.05 then
		Unit.set_vector3_for_materials(unit, C.AILMENT_MATERIAL_KEY,
			Vector3(template.offset_time, World.time(P.world) - age, template.duration), true)
	end

	return true
end

function Sink:on_ailment(eid, name, age)
	local meta = entity_meta[eid]

	if not meta or not name then
		return
	end

	meta.ailment = name
	meta.ailment_tick = (P.tick or 0) - math.floor((age or 0) / PLAY.tick_period + 0.5)

	if PLAY.silent then
		meta.ailment_pending = true

		return
	end

	meta.ailment_pending = nil

	PLAY.apply_ailment(eid, meta)
end

function PLAY.reapply_body_effects(eid, meta)
	local mats = meta.mats

	if mats then
		for name, v in pairs(mats) do
			PLAY.apply_material(eid, name, v[1], v[2], v[3], v[4])
		end
	end

	if meta.ailment and not PLAY.silent then
		meta.ailment_pending = nil

		PLAY.apply_ailment(eid, meta)
	end

	if meta.wounds then
		if PLAY.silent then
			meta.wounds_pending = true
		else
			meta.wounds_pending = nil

			PLAY.apply_wounds(eid, meta)
		end
	end
end

function PLAY.wound_materials()
	if K.wound_materials == nil then
		K.wound_materials = require("scripts/extension_systems/wounds/utilities/wound_materials")
	end

	return K.wound_materials
end

function PLAY.wounds_shown()
	local shown = Application.user_setting("gore_settings", "minion_wounds_enabled")

	if shown == nil then
		shown = GameParameters.minion_wounds_enabled
	end

	if not shown then
		return false
	end

	if K.region_constants == nil then
		K.region_constants = require("scripts/settings/region/region_constants")
	end

	local account = Managers.account

	return not (account and account:region_has_restriction(K.region_constants.restrictions.visible_minion_wounds))
end

function PLAY.time_wound(wounds, index, now)
	local born = wounds.born[index]

	if born then
		wounds.data[index].color_time_duration:store(Vector2(now - ((PLAY.tick or 0) - born) * PLAY.tick_period, wounds.glow[index]))
	end
end

function PLAY.apply_wounds(eid, meta, only_index)
	local wounds = meta.wounds
	local unit = wounds and P.world and P.unit_of(eid)

	if not unit or not Unit.alive(unit) then
		return false
	end

	local data = wounds.data
	local now = World.time(P.world)

	for index = only_index or 1, only_index or data.num_wounds do
		PLAY.time_wound(wounds, index, now)
	end

	local slots = P.slots_of(eid)

	if PLAY.wounds_shown() then
		PLAY.wound_materials().apply(unit, data, only_index, slots)
	end

	local flesh = type(slots) == "table" and slots.slot_flesh

	if type(flesh) == "table" and not flesh.visible and flesh.unit and Unit.alive(flesh.unit) then
		Unit.set_unit_visibility(flesh.unit, true, true)

		flesh.visible = true
	end

	return true
end

function PLAY.wound_piece(wounds, piece, pose, only_index)
	if not wounds or wounds.data.num_wounds == 0 or not Unit.alive(piece) or not PLAY.wounds_shown() then
		return false
	end

	local now = World.time(P.world)

	for index = 1, wounds.data.num_wounds do
		PLAY.time_wound(wounds, index, now)
	end

	PLAY.wound_materials().apply(piece, wounds.data, only_index, nil, pose:unbox())

	return true
end

function PLAY.on_gib_piece(eid, piece, pose, is_stump)
	local meta = entity_meta[eid]

	if not meta then
		return
	end

	if not is_stump then
		local fresh = meta.fresh_gibs

		if not fresh or fresh.tick ~= P.tick then
			fresh = { tick = P.tick }
			meta.fresh_gibs = fresh
		end

		fresh[#fresh + 1] = { piece, pose }
	end

	PLAY.wound_piece(meta.wounds, piece, pose)
end

function Sink:on_wound(eid, index, flags, template, hx, hy, hz, radius, mask_u, mask_v, color_x, color_y, duration, age)
	local meta = entity_meta[eid]

	if not meta or type(index) ~= "number" then
		return
	end

	local wounds = meta.wounds

	if not wounds then
		local data, most = PLAY.wound_materials().create_data()

		wounds = { data = data, most = most, born = {}, glow = {} }
		meta.wounds = wounds
	end

	local data = wounds.data
	local wound = index >= 1 and index <= wounds.most and data[index]

	if not wound then
		return
	end

	wound.hit_shader_vector:store(Vector3(hx, hy, hz))
	wound.radii[wound.radius_index] = radius
	wound.shape_mask_uv_offset:store(Vector2(mask_u, mask_v))
	wound.shape_scales[wound.shape_scale_index] = bit.band(flags, C.WOUND_FLAG.SHAPE_SCALING) ~= 0 and 1 or 0
	wound.dissolve_enable[wound.dissolve_enable_index] = bit.band(flags, C.WOUND_FLAG.DISSOLVE) ~= 0 and 1 or 0
	wound.color_brightness_value:store(Vector2(color_x, color_y))

	wounds.born[index] = (P.tick or 0) - (age or 0) / PLAY.tick_period
	wounds.glow[index] = duration
	data.num_wounds = math.max(data.num_wounds, index)
	data.last_write_index = index

	local fresh = meta.fresh_gibs

	if fresh and fresh.tick == P.tick then
		for i = 1, #fresh do
			PLAY.wound_piece(wounds, fresh[i][1], fresh[i][2], index)
		end
	end

	if PLAY.silent then
		meta.wounds_pending = true

		return
	end

	PLAY.apply_wounds(eid, meta, index)
end

function Sink:on_wield(eid, slot_name, item_name)
	if slot_name then
		local meta = entity_meta[eid]

		if meta then
			meta.wielded_slot = slot_name
		end

		if meta and (slot_name == "slot_primary" or slot_name == "slot_secondary") then
			meta.wielded = slot_name
			meta.wielded_template = item_name

			local templates = meta.templates

			if not templates then
				templates = {}
				meta.templates = templates
			end

			templates[slot_name] = item_name
		end

		if PLAY.pov and PLAY.pov.eid == eid then
			PLAY.pending_wield = slot_name
		end

		PLAY.queue_wield(eid, slot_name)

		P.wield(eid, slot_name, item_name)
	end
end

function Sink:on_health(eid, permille)
	return
end

K.guarded_anim_calls = {
	anim_event = { first_person = false, variable = false },
	anim_event_with_variable_float = { first_person = false, variable = true },
	anim_event_with_variable_floats = { first_person = false, variable = false },
	anim_event_with_variable_int = { first_person = false, variable = true },
	anim_event_1p = { first_person = true, variable = false },
	anim_event_with_variable_float_1p = { first_person = true, variable = true },
	anim_event_with_variable_floats_1p = { first_person = true, variable = false },
}

function PLAY.player_anim_allowed(extension, call, event_name, variable_name)
	local unit = rawget(extension, call.first_person and "_first_person_unit" or "_unit")

	if not unit or not Unit.alive(unit) or not Unit.has_animation_state_machine(unit) or not Unit.has_animation_event(unit, event_name) then
		return false
	end

	return not call.variable or Unit.animation_find_variable(unit, variable_name) ~= nil
end

K.pinned_out_states = {
	consumed = true,
	dead = true,
	falling = true,
	grabbed = true,
	hogtied = true,
	knocked_down = true,
	ledge_hanging = true,
	ledge_hanging_falling = true,
	mutant_charged = true,
	netted = true,
	pounced = true,
	warp_grabbed = true,
	catapulted = true,
}

K.end_condition_classes = {
	"GameModeCoopCompleteObjective",
	"GameModeSurvival",
	"GameModeExpedition",
}

K.player_links = {}
K.applied_links = {}

function PLAY.link_body(eid)
	local meta = entity_meta[eid]
	local unit = nil

	if meta and meta.is_viewer then
		unit = PLAY.local_unit
	else
		unit = P.unit_of(eid)
	end

	if unit and Unit.alive(unit) then
		return unit
	end

	return nil
end

function PLAY.wanted_link(eid)
	local link = K.player_links[eid]

	if link then
		return link.parent, link.parent_node, link.node
	end

	return nil
end

function PLAY.remove_link(child)
	local applied = K.applied_links[child]

	if not applied then
		return false
	end

	K.applied_links[child] = nil

	if Unit.alive(child) and P.world then
		World.unlink_unit(P.world, child, false)

		if applied.restore then
			Unit.scene_graph_link(child, applied.node, applied.restore)
		end
	end

	return true
end

function PLAY.apply_link(eid, child, parent_unit, parent_node_name, node_name)
	local applied = K.applied_links[child]

	if applied and applied.parent_unit == parent_unit and applied.parent_node_name == parent_node_name and applied.node_name == node_name then
		return true
	end

	if applied then
		PLAY.remove_link(child)
	end

	if not Unit.has_node(child, node_name) or not Unit.has_node(parent_unit, parent_node_name) or not P.world then
		return false
	end

	local node = Unit.node(child, node_name)
	local parent_node = Unit.node(parent_unit, parent_node_name)
	local restore = Unit.scene_graph_parent(child, node)

	World.link_unit(P.world, child, node, parent_unit, parent_node, false, false)

	K.applied_links[child] = {
		eid = eid,
		node = node,
		restore = restore,
		parent_unit = parent_unit,
		parent_node_name = parent_node_name,
		node_name = node_name,
	}

	return true
end

K.linking_states = {
	grabbed = true,
	consumed = true,
	mutant_charged = true,
}

K.link_seen = {}

function PLAY.update_player_links()
	local seen = K.link_seen

	for child in pairs(seen) do
		seen[child] = nil
	end

	for i = 1, #player_eids do
		local eid = player_eids[i]
		local child = PLAY.link_body(eid)
		local meta = entity_meta[eid]

		if child and meta and K.linking_states[meta.state] then
			local parent_eid, parent_node_name, node_name = PLAY.wanted_link(eid)
			local parent_unit = parent_eid and P.unit_of(parent_eid)

			if parent_unit and Unit.alive(parent_unit) and parent_unit ~= child then
				if PLAY.apply_link(eid, child, parent_unit, parent_node_name, node_name) then
					seen[child] = true
				end
			end
		end
	end

	for child in pairs(K.applied_links) do
		if not seen[child] then
			PLAY.remove_link(child)
		end
	end
end

function PLAY.unlink_involving(unit)
	if not unit or next(K.applied_links) == nil then
		return 0
	end

	local n = 0

	for child, applied in pairs(K.applied_links) do
		if child == unit or applied.parent_unit == unit then
			PLAY.remove_link(child)

			n = n + 1
		end
	end

	return n
end

function PLAY.clear_player_links()
	for child in pairs(K.applied_links) do
		PLAY.remove_link(child)
	end

	K.player_links = {}
end

K.body_fades = {}
K.fade_defaults = { min_distance = 0.5, max_distance = 0.7, max_height_difference = 1, node_name = "j_spine" }

function PLAY.fade_handle()
	return rawget(Managers.state.extension:system("fade_system"), "_fade_system")
end

function PLAY.body_fade_setup(eid, body)
	local puppet = P.get(eid)
	local breed = require("scripts/settings/breed/breeds")[puppet.breed_name]
	local fade = type(breed) == "table" and rawget(breed, "fade") or {}
	local defaults = K.fade_defaults
	local node = fade.node_name or defaults.node_name
	if not Unit.has_node(body, node) then
		return nil
	end

	return fade.min_distance or defaults.min_distance, fade.max_distance or defaults.max_distance,
		fade.max_height_difference or defaults.max_height_difference, node
end

function PLAY.set_body_fade(eid, body, value)
	local entry = K.body_fades[body]

	if entry then
		if entry.value ~= value then
			Fade.set_min_fade(entry.handle, body, value)

			entry.value = value
		end

		return true
	end

	if value == 0 then
		return false
	end

	local handle = PLAY.fade_handle()

	if not handle then
		return false
	end

	local registered = false

	if not ScriptUnit.has_extension(body, "fade_system") then
		local min_distance, max_distance, max_height, node = PLAY.body_fade_setup(eid, body)

		if not node then
			return false
		end

		Fade.register_unit(handle, body, min_distance, max_distance, max_height, node)

		registered = true
	end

	Fade.set_min_fade(handle, body, value)

	K.body_fades[body] = { handle = handle, value = value, registered = registered }

	return true
end

function PLAY.update_body_fades()
	for i = 1, #player_eids do
		local eid = player_eids[i]
		local meta = entity_meta[eid]

		if meta and not meta.gone then
			local body = PLAY.link_body(eid)

			if body then
				PLAY.set_body_fade(eid, body, meta.min_fade or 0)
			end
		end
	end
end

function PLAY.drop_body_fade(body)
	local entry = body and K.body_fades[body]

	if not entry then
		return false
	end

	K.body_fades[body] = nil

	if Unit.alive(body) then
		Fade.set_min_fade(entry.handle, body, 0)

		if entry.registered then
			Fade.unregister_unit(entry.handle, body)
		end
	end

	return true
end

function PLAY.clear_body_fades()
	for body in pairs(K.body_fades) do
		PLAY.drop_body_fade(body)
	end

	K.body_fades = {}
end

K.carried_on = setmetatable({}, { __mode = "k" })

function PLAY.net_item(name)
	if type(name) ~= "string" or name == "" then
		return nil
	end

	local cached = require("scripts/backend/master_items").get_cached()
	local item = cached and rawget(cached, name)

	return type(item) == "table" and item or nil
end

K.item_pins = {}
K.item_pins_retiring = {}
K.item_retire_seconds = 5

function PLAY.item_packages(item)
	local packages = {}

	local ItemPackage = require("scripts/foundation/managers/package/utilities/item_package")
	local MasterItems = require("scripts/backend/master_items")

	ItemPackage.compile_item_instance_dependencies(item, MasterItems.get_cached(), packages)

	return packages
end

function PLAY.hold_item(item)
	local packages = PLAY.item_packages(item)

	if next(packages) == nil then
		return true
	end

	local managers = rawget(_G, "Managers")
	local manager = managers and managers.package

	if not manager then
		return false
	end

	local ready = true

	for name in pairs(packages) do
		local pin = K.item_pins[name]

		if pin == nil then
			pin = Application.can_get_resource("package", name) and manager:load(name, "Replays_items", nil) or false
			K.item_pins[name] = pin
		end

		if not manager:has_loaded(name) then
			ready = false
		end
	end

	return ready
end

function PLAY.retire_item_pins()
	local retiring = K.item_pins_retiring

	for _, id in pairs(K.item_pins) do
		if id then
			retiring[#retiring + 1] = { id = id, left = K.item_retire_seconds }
		end
	end

	K.item_pins = {}

	for _, id in pairs(P.machine_pins) do
		if id then
			retiring[#retiring + 1] = { id = id, left = K.item_retire_seconds }
		end
	end

	P.machine_pins = {}
end

function PLAY.tick_item_pins(dt)
	local retiring = K.item_pins_retiring

	if #retiring == 0 then
		return
	end

	local managers = rawget(_G, "Managers")
	local manager = managers and managers.package
	local step = tonumber(dt) or 0

	for i = #retiring, 1, -1 do
		local entry = retiring[i]

		entry.left = entry.left - step

		if entry.left <= 0 then
			table.remove(retiring, i)

			if manager then
				manager.release(manager, entry.id)
			end
		end
	end
end

function PLAY.ability_slot_item(unit, slot)
	local ext = ScriptUnit.has_extension(unit, "ability_system")
	local equipped = ext and rawget(ext, "_equipped_abilities")

	if type(equipped) ~= "table" then
		return nil
	end

	local config = K.ability_slots

	if not config then
		config = require("scripts/settings/player_character/player_character_constants").ability_configuration
		K.ability_slots = config
	end

	for ability_type, ability in pairs(equipped) do
		if config[ability_type] == slot and type(ability) == "table" then
			local item_name = rawget(ability, "inventory_item_name")

			if item_name then
				return item_name
			end
		end
	end

	return nil
end

function PLAY.body_slot_item(unit, slot)
	local name = ScriptUnit.extension(unit, "unit_data_system"):read_component("inventory")[slot]

	if type(name) ~= "string" then
		return false
	end

	if name == "not_equipped" then
		return nil
	end

	return name
end

function PLAY.wield_after_unequip(loadout, unit, t)
	local inventory = ScriptUnit.extension(unit, "unit_data_system"):read_component("inventory")

	if inventory.wielded_slot ~= "none" or not PLAY.weapon_ready(unit, inventory.previously_wielded_weapon_slot) then
		return
	end

	loadout.wield_previous_weapon_slot(inventory, unit, t)
end

function PLAY.set_body_carried(eid, unit, slot, name, driven)
	local held = K.carried_on[unit]

	if driven then
		local real = PLAY.body_slot_item(unit, slot)

		if real == nil and held and held[slot] then
			held[slot] = nil
		elseif real and real == name and not (held and held[slot] == name) then
			if not held then
				held = {}
				K.carried_on[unit] = held
			end

			held[slot] = name
		end
	end

	if (held and held[slot] or nil) == name then
		return true
	end

	if driven and not name then
		if PLAY.ability_slot_item(unit, slot) then
			if held then
				held[slot] = nil
			end

			return true
		end
	end

	local item = name and PLAY.net_item(name)

	if name and not item then
		return false
	end

	if item and not PLAY.hold_item(item) then
		return false
	end

	if driven then
		local loadout = require("scripts/extension_systems/visual_loadout/utilities/player_unit_visual_loadout")
		local t = Managers.time:time("gameplay")

		if item then
			loadout.equip_item_to_slot(unit, item, slot, nil, t)
		else
			loadout.unequip_item_from_slot(unit, slot, t)
			PLAY.wield_after_unequip(loadout, unit, t)
		end
	else
		local puppet = P.puppets[eid]
		local spawner = puppet and puppet.spawner
		local data = spawner and rawget(spawner, "_character_spawn_data")
		local slots = data and data.slots

		if type(slots) ~= "table" or not slots[slot] or type(spawner._equip_item_for_spawned_character) ~= "function" then
			return false
		end

		local ignored = rawget(spawner, "_ignored_slots")

		if item and type(ignored) == "table" then
			ignored[slot] = true
		end

		spawner:_equip_item_for_spawned_character(slot, item, item)

		if not item and type(ignored) == "table" then
			ignored[slot] = nil
		end
	end

	if not held then
		held = {}
		K.carried_on[unit] = held
	end

	held[slot] = name

	return true
end

K.carry_units = {}
K.carry_driven = {}

function PLAY.carried_bodies(eid)
	local units, driven = K.carry_units, K.carry_driven
	local meta = entity_meta[eid]
	local n = 0

	if meta and meta.is_viewer then
		local unit = PLAY.local_unit

		if unit and Unit.alive(unit) then
			n = 1
			units[1], driven[1] = unit, true
		end
	elseif meta then
		local body = P.unit_of(eid)

		if body and Unit.alive(body) then
			n = 1
			units[1], driven[1] = body, false
		end

		local stand_in = SP and SP.unit_for and SP.unit_for(eid)

		if stand_in and Unit.alive(stand_in) then
			n = n + 1
			units[n], driven[n] = stand_in, true
		end
	end

	for i = n + 1, 2 do
		units[i], driven[i] = nil, nil
	end

	return n
end

function PLAY.update_carried_for(eid)
	local meta = entity_meta[eid]

	if not meta then
		return
	end

	local carried = meta.carried
	local count = PLAY.carried_bodies(eid)
	local units, driven_of = K.carry_units, K.carry_driven
	local slots = C.CARRY_SLOTS

	for b = 1, count do
		local unit, driven = units[b], driven_of[b]
		local held = K.carried_on[unit]

		for s = 1, #slots do
			local slot = slots[s]
			local name = carried and carried[slot] or nil

			if name or (held and held[slot]) then
				local before = held and held[slot] or nil

				PLAY.set_body_carried(eid, unit, slot, name, driven)

				held = K.carried_on[unit]

				if driven and name and before ~= name and held and held[slot] == name and meta.wielded_slot == slot then
					PLAY.rewield_carried(eid, unit, slot)
				end
			end
		end
	end
end

function PLAY.rewield_carried(eid, unit, slot)
	if PLAY.silent then
		return
	end

	if unit == PLAY.local_unit then
		if PLAY.pov and PLAY.pov.eid == eid then
			PLAY.pending_wield = slot

			PLAY.mirror_wield(unit)
		end
	elseif SP and SP.wield_now then
		SP.wield_now(eid, slot)
	end
end

function PLAY.update_carried()
	for i = 1, #player_eids do
		PLAY.update_carried_for(player_eids[i])
	end
end

function PLAY.clear_carried()
	local viewer = PLAY.local_unit
	local held = viewer and K.carried_on[viewer]

	if held and Unit.alive(viewer) then
		for i = 1, #player_eids do
			local eid = player_eids[i]
			local meta = entity_meta[eid]

			if meta and meta.is_viewer then
				for slot, name in pairs(held) do
					if name then
						PLAY.set_body_carried(eid, viewer, slot, nil, true)
					end
				end
			end
		end
	end

	K.carried_on = setmetatable({}, { __mode = "k" })
end

K.luggables = setmetatable({}, { __mode = "k" })
K.luggable_slot = "slot_luggable"
K.luggable_reach = 2
K.luggable_eids = {}

function PLAY.luggable_pickups()
	local map = K.luggable_pickups

	if map then
		return map
	end

	map = {}

	for key, data in pairs(require("scripts/settings/pickup/pickups").by_name) do
		local unit_name = rawget(data, "unit_name")

		if rawget(data, "group") == "luggable" and type(unit_name) == "string" and type(rawget(data, "inventory_item")) == "string" then
			map[unit_name] = { name = rawget(data, "name") or key, item = rawget(data, "inventory_item") }
		end
	end

	K.luggable_pickups = map

	return map
end

function PLAY.luggable_prop_near(unit)
	local position = Unit.world_position(unit, 1)
	local pickups = PLAY.luggable_pickups()
	local best_eid, best_unit, best_pickup, best_distance = nil, nil, nil, K.luggable_reach * K.luggable_reach

	for eid, name in pairs(K.luggable_eids) do
		local meta = entity_meta[eid]
		local pickup = meta and meta.name == name and pickups[name]
		local prop = pickup and P.unit_of(eid)

		if prop and Unit.alive(prop) then
			local distance = Vector3.distance_squared(position, Unit.world_position(prop, 1))

			if distance < best_distance then
				best_eid, best_unit, best_pickup, best_distance = eid, prop, pickup, distance
			end
		end
	end

	return best_eid, best_unit, best_pickup
end

function PLAY.gameplay_t()
	return Managers.time:time("gameplay") or 0
end

function PLAY.carry_luggable(body, prop_eid, prop, pickup, eid)
	local system = Managers.state.extension:system("pickup_system")
	local luggable = system:spawn_pickup(pickup.name, Unit.world_position(prop, 1), Unit.world_rotation(prop, 1))
	local item = rawget(require("scripts/backend/master_items").get_cached(), pickup.item)

	K.hidden_pickups[luggable] = true

	ScriptUnit.extension(luggable, "locomotion_system"):switch_to_carried(body)
	require("scripts/extension_systems/visual_loadout/utilities/player_unit_visual_loadout").equip_item_to_slot(body, item, K.luggable_slot, luggable, PLAY.gameplay_t())

	K.luggables[body] = { luggable = luggable, prop_eid = prop_eid, system = system, eid = eid }

	P.set_visible(prop_eid, false)

	return true
end

function PLAY.drop_carried_luggable(body)
	local held = K.luggables[body]

	if not held then
		return false
	end

	K.luggables[body] = nil
	K.hidden_pickups[held.luggable] = nil

	if Unit.alive(body) then
		local luggable_api = require("scripts/utilities/luggable")
		local inventory = ScriptUnit.extension(body, "unit_data_system"):read_component("inventory")

		luggable_api.drop_luggable(PLAY.gameplay_t(), body, inventory, ScriptUnit.extension(body, "visual_loadout_system"), false)
	end

	if Unit.alive(held.luggable) then
		require("scripts/utilities/luggable").unlink_from_player_unit(P.world, held.luggable)
		held.system.despawn_pickup(held.system, held.luggable)
	end

	if P.get(held.prop_eid) then
		P.set_visible(held.prop_eid, true)
	end

	return true
end

function PLAY.update_luggable_for(eid, slot_name)
	if PLAY.silent then
		return
	end

	PLAY.hold_on_body(eid, slot_name)

	local count = PLAY.carried_bodies(eid)
	local units, driven_of = K.carry_units, K.carry_driven

	for i = 1, count do
		local body = units[i]

		if driven_of[i] then
			if slot_name == K.luggable_slot then
				if not K.luggables[body] then
					local prop_eid, prop, pickup = PLAY.luggable_prop_near(body)

					if prop then
						PLAY.carry_luggable(body, prop_eid, prop, pickup, eid)
					end
				end
			elseif K.luggables[body] then
				PLAY.drop_carried_luggable(body)
			end
		end
	end
end

K.platform_drive = {}

function PLAY.drive_platforms(dt)
	local LS = mod.rec.levelstate

	if PLAY.silent or not LS or not LS.index or not P.last_td then
		return
	end

	for key, group in pairs(LS.groups) do
		if group.class == "platform" then
			PLAY.drive_platform(LS, key, group, dt)
		end
	end
end

function PLAY.drive_platform(LS, key, group, dt)
	local td = P.last_td
	local last = LS.last_at(group.records, td)
	local drive = K.platform_drive[key]

	if not last then
		K.platform_drive[key] = nil

		return false
	end

	local p = LS.platform_story(group.records[1].args[1])

	if not p then
		return false
	end

	local length = p.manager:get_story_length(p.name, p.level)
	local speed_forward = rawget(p.extension, "_story_speed_forward") or 1
	local speed_backward = rawget(p.extension, "_story_speed_backward") or 1
	local time, speed, state, direction = LS.platform_at(group, last, td, length, speed_forward, speed_backward)

	if not time or state ~= "playing" then
		if drive then
			K.platform_drive[key] = nil

			if time then
				LS.set_platform(p, time, speed, state, direction)
			end
		end

		return false
	end

	if not drive then
		drive = { t = time, v = speed }
		K.platform_drive[key] = drive

		LS.show_platform_parts(p)
	elseif dt > 0 then
		drive.t, drive.v = P.smooth_axis(drive.t, drive.v, time, 2 / P.smooth_time, dt)
	end

	LS.set_platform(p, drive.t, 0, "playing", direction)
	PLAY.note_platform_lead(LS, group, drive, p, length, speed_forward, speed_backward)

	return true
end

function PLAY.note_platform_lead(LS, group, drive, p, length, speed_forward, speed_backward)
	local unit = rawget(p.extension, "_unit")

	drive.unit = unit

	if not unit or not Unit.alive(unit) then
		return
	end

	local pos = Unit.world_position(unit, 1)
	local shown_t = drive.set_t

	if shown_t and drive.px and drive.shown_t and math.abs(shown_t - drive.shown_t) > 1e-4 then
		local k = 1 / (shown_t - drive.shown_t)

		drive.vx, drive.vy, drive.vz = (pos.x - drive.px) * k, (pos.y - drive.py) * k, (pos.z - drive.pz) * k
	end

	drive.px, drive.py, drive.pz = pos.x, pos.y, pos.z
	drive.shown_t = shown_t
	drive.set_t = drive.t
	drive.ls, drive.group, drive.length = LS, group, length
	drive.speed_forward, drive.speed_backward = speed_forward, speed_backward
end

function PLAY.platform_lead(drive, viewer_tick)
	local LS, group = drive.ls, drive.group

	if not LS or not group or not drive.vz then
		return nil
	end

	local delay = P.render_delay + P.smooth_time / P.tick_period
	local now = LS.platform_at(group, LS.last_at(group.records, viewer_tick), viewer_tick, drive.length, drive.speed_forward, drive.speed_backward)
	local shown_tick = viewer_tick - delay
	local shown = LS.platform_at(group, LS.last_at(group.records, shown_tick), shown_tick, drive.length, drive.speed_forward, drive.speed_backward)

	if not now or not shown then
		return nil
	end

	return now - shown
end

function PLAY.box_holds(unit, x, y, z)
	local box, half = Unit.box(unit)

	return math.point_in_box(Vector3(x, y, z), box, half)
end

function PLAY.carry_on_platforms(x, y, z, viewer_tick)
	for _, drive in pairs(K.platform_drive) do
		local unit = drive.unit

		if drive.vz and unit and Unit.alive(unit) then
			local lead = PLAY.box_holds(unit, x, y, z + 0.3) and PLAY.platform_lead(drive, viewer_tick)

			if lead then
				return x - drive.vx * lead, y - drive.vy * lead, z - drive.vz * lead
			end
		end
	end

	return x, y, z
end

function PLAY.luggable_settled(eid)
	local count = PLAY.carried_bodies(eid)

	if count == 0 then
		return false
	end

	local units, driven_of = K.carry_units, K.carry_driven

	for i = 1, count do
		if driven_of[i] and not K.luggables[units[i]] then
			return false
		end
	end

	return entity_meta[eid].is_viewer == true or K.held_props[eid] ~= nil
end

function PLAY.reconcile_luggables()
	for i = 1, #player_eids do
		local eid = player_eids[i]
		local meta = entity_meta[eid]

		if meta and meta.wielded_slot == K.luggable_slot and not PLAY.luggable_settled(eid) then
			PLAY.update_luggable_for(eid, K.luggable_slot)

			if PLAY.luggable_settled(eid) then
				PLAY.apply_queued_wield(eid, K.luggable_slot)
			end
		end
	end
end

function PLAY.sync_luggables()
	PLAY.reconcile_luggables()

	local own = PLAY.local_unit
	local own_fp = own and Unit.alive(own) and ScriptUnit.has_extension(own, "first_person_system")
	local own_outside = own_fp and own_fp:is_in_first_person_mode() == false

	for body, held in pairs(K.luggables) do
		local luggable_shown = body == own and own_outside == true
		local prop_shown = body ~= own and PLAY.watched_body_eid ~= held.eid

		if held.luggable_shown ~= luggable_shown and Unit.alive(held.luggable) then
			held.luggable_shown = luggable_shown

			Unit.set_unit_visibility(held.luggable, luggable_shown, true)
		end

		if held.prop_shown ~= prop_shown and P.get(held.prop_eid) then
			held.prop_shown = prop_shown

			P.set_visible(held.prop_eid, prop_shown)
		end
	end
end

function PLAY.clear_luggables()
	for body in pairs(K.luggables) do
		PLAY.drop_carried_luggable(body)
	end

	for eid in pairs(K.held_props) do
		PLAY.release_held(eid)
	end
end

K.held_props = {}

function PLAY.held_luggable_item(eid)
	local prop_eid = K.held_props[eid]

	if not prop_eid then
		for _, held in pairs(K.luggables) do
			if held.eid == eid then
				prop_eid = held.prop_eid
			end
		end
	end

	local meta = prop_eid and entity_meta[prop_eid]
	local pickup = meta and meta.name and PLAY.luggable_pickups()[meta.name]

	return pickup and rawget(require("scripts/backend/master_items").get_cached(), pickup.item) or nil
end

function PLAY.luggable_attach_node(pickup, breed_name)
	local item = rawget(require("scripts/backend/master_items").get_cached(), pickup.item)

	if type(item) ~= "table" then
		return nil
	end

	local by_breed = rawget(item, "breed_attach_node")

	return type(by_breed) == "table" and by_breed[breed_name] or rawget(item, "attach_node")
end

function PLAY.release_held(eid)
	local prop_eid = K.held_props[eid]

	if not prop_eid then
		return false
	end

	K.held_props[eid] = nil

	return P.release_prop(prop_eid)
end

function PLAY.hold_on_body(eid, slot_name)
	local meta = entity_meta[eid]

	if not meta or meta.is_viewer then
		return false
	end

	if slot_name ~= K.luggable_slot then
		return PLAY.release_held(eid)
	end

	if K.held_props[eid] then
		return true
	end

	local body = P.unit_of(eid)

	if not body or not Unit.alive(body) then
		return false
	end

	local prop_eid, _, pickup = PLAY.luggable_prop_near(body)

	if not prop_eid then
		return false
	end

	local puppet = P.puppets[eid]
	local node_name = PLAY.luggable_attach_node(pickup, puppet and puppet.breed_name or "human")
	if not Unit.has_node(body, node_name) then
		return false
	end

	if P.hold_prop(prop_eid, body, Unit.node(body, node_name)) then
		K.held_props[eid] = prop_eid

		return true
	end

	return false
end

function PLAY.on_puppet_unit_destroyed(unit)
	PLAY.unlink_involving(unit)
	PLAY.drop_body_fade(unit)

	K.carried_on[unit] = nil

	for eid, prop_eid in pairs(K.held_props) do
		local prop = P.puppets[prop_eid]

		if P.unit_of(eid) == unit or (prop and (prop.unit == unit or prop.held_by == unit)) then
			PLAY.release_held(eid)
		end
	end

	return PLAY.stop_unit_loops(unit)
end

K.camera_node_objects = {
	consumed = "j_hips",
}

K.show_weapon_after = 0.65

function PLAY.recorded_view_of(eid)
	local meta = eid and entity_meta[eid]

	if not meta then
		return nil
	end

	return meta.third_person == true
end

function PLAY.recorded_camera_node(eid)
	local meta = eid and entity_meta[eid]

	if not meta then
		return nil
	end

	if meta.camera_tree and meta.camera_node then
		return meta.camera_tree, meta.camera_node
	end

	return nil
end

function PLAY.camera_eid_for(unit)
	if not unit then
		return nil
	end

	if PLAY.pov_mode == "first_person" and unit == PLAY.local_unit then
		return PLAY.pov and PLAY.pov.eid or nil
	end

	if PLAY.pov_mode == "follow" and SP and PLAY.follow_eid and SP.target_eid == PLAY.follow_eid and SP.wanted_unit == unit then
		return PLAY.follow_eid
	end

	return nil
end

function PLAY.forced_third_person(unit)
	return rawget(ScriptUnit.extension(unit, "first_person_system"), "_force_third_person_mode") == true
end

function PLAY.requested_third_person()
	local other = get_mod("Perspectives")

	if not other or not other:is_enabled() or type(other.is_requesting_third_person) ~= "function" then
		return false
	end

	return other.is_requesting_third_person() == true
end

function PLAY.spectated_camera_node(unit, tree, node)
	local spectated_tree, spectated_node = CLASS.PlayerHuskCameraExtension.camera_tree_node({
		_unit = unit,
		_camera_tree_component = { tree = tree, node = node },
	})

	return spectated_tree == tree and spectated_node or nil
end

function PLAY.apply_spectated_third_person(extension, unit)
	if PLAY.pov_mode ~= "follow" or unit == PLAY.local_unit then
		return false
	end

	if rawget(extension, "_tree") ~= "third_person" or rawget(extension, "_node") ~= "third_person" or not PLAY.forced_third_person(unit) then
		return false
	end

	local node = PLAY.spectated_camera_node(unit, "third_person", "third_person")

	if not node or node == "third_person" then
		return false
	end

	extension._node = node
	extension._object = nil

	local component = rawget(extension, "_camera_tree_component")

	if component then
		component.node = node
	end

	return true
end

K.camera_nodes_known = {}

function PLAY.camera_node_known(tree, node)
	local key = tostring(tree) .. "/" .. tostring(node)
	local known = K.camera_nodes_known[key]

	if known ~= nil then
		return known
	end

	local ready = false

	known = false

	local player = Managers.player:local_player_safe(1)
	local trees = rawget(Managers.state.camera, "_node_trees")[player.viewport_name]
	local loaded = trees and trees[tree]

	ready = loaded ~= nil
	known = ready and loaded.nodes[node] ~= nil

	if not ready then
		return false
	end

	K.camera_nodes_known[key] = known

	return known
end

function PLAY.override_camera_node(extension)
	local unit = rawget(extension, "_unit")
	local eid = PLAY.camera_eid_for(unit)

	if not eid then
		return false
	end

	if PLAY.apply_spectated_third_person(extension, unit) then
		return true
	end

	local tree, node = PLAY.recorded_camera_node(eid)

	if not node or tree ~= rawget(extension, "_tree") or not PLAY.camera_node_known(tree, node) then
		return false
	end

	extension._node = node

	local object = nil
	local object_name = K.camera_node_objects[node]

	if object_name then
		if Unit.has_node(unit, object_name) then
			object = Unit.node(unit, object_name)
		end
	end

	extension._object = object

	local component = rawget(extension, "_camera_tree_component")

	if component then
		component.node = node
	end

	local ignore_offset = node == "consumed" or nil

	if rawget(extension, "_ignore_offset") ~= ignore_offset then
		extension._ignore_offset = ignore_offset

		if unit == PLAY.local_unit then
			local player = Managers.player:local_player_safe(1)

			Managers.state.camera:set_variable(player.viewport_name, "ignore_offset", ignore_offset)
		end
	end

	return true
end

function PLAY.set_wants_first_person(unit, wanted, show_after)
	local data = unit and ScriptUnit.has_extension(unit, "unit_data_system")
	local component = data and data.write_component and data:write_component("first_person_mode")

	if not component or component.wants_1p_camera == wanted then
		return false
	end

	component.wants_1p_camera = wanted

	if wanted and show_after then
		component.show_1p_equipment_at_t = Managers.time:time("gameplay") + show_after
	end

	return true
end

function PLAY.delay_first_person_equipment(unit)
	local data = unit and ScriptUnit.has_extension(unit, "unit_data_system")
	local component = data and data.write_component and data:write_component("first_person_mode")

	if component and component.wants_1p_camera then
		component.show_1p_equipment_at_t = (Managers.time:time("gameplay") or 0) + K.show_weapon_after
	end
end

function PLAY.apply_watched_view()
	if PLAY.pov_mode ~= "follow" or not SP or not PLAY.follow_eid or SP.target_eid ~= PLAY.follow_eid then
		return false
	end

	local unit = SP.wanted_unit

	if not unit or not Unit.alive(unit) then
		return false
	end

	local third = PLAY.recorded_view_of(PLAY.follow_eid)

	if third == nil then
		return false
	end

	PLAY.set_wants_first_person(unit, not third)

	return true
end

K.own_aim_unit = nil
K.own_aim = nil

function PLAY.slot_can_aim(unit, slot)
	if not slot or slot == "none" then
		return false
	end

	local loadout = ScriptUnit.has_extension(unit, "visual_loadout_system")
	local template = loadout and loadout:weapon_template_from_slot(slot)

	return template ~= nil and template.alternate_fire_settings ~= nil
end

function PLAY.sync_own_aim()
	local unit = PLAY.local_unit

	if unit ~= K.own_aim_unit then
		K.own_aim_unit = unit
		K.own_aim = nil
		K.own_aim_slot = nil
	end

	if not unit or not Unit.alive(unit) then
		return
	end

	local data = ScriptUnit.has_extension(unit, "unit_data_system")
	local inventory = data and data:read_component("inventory")
	local slot = inventory and inventory.wielded_slot

	if slot ~= K.own_aim_slot then
		K.own_aim_slot = slot
		K.own_aim = nil
	end

	local pov = PLAY.pov
	local meta = PLAY.pov_mode == "first_person" and pov and entity_meta[pov.eid] or nil
	local aiming = meta ~= nil and meta.alt_fire == true and PLAY.slot_can_aim(unit, slot)

	if aiming == K.own_aim then
		return
	end

	if PLAY.write_aim(data, aiming, meta) then
		K.own_aim = aiming
	end
end

function PLAY.write_aim(data, aiming, meta)
	local component = data and data.write_component and data:write_component("alternate_fire")

	if not component then
		return false
	end

	component.is_active = aiming

	if aiming then
		component.start_t = Managers.time:time("gameplay") - math.max(0, PLAY.time - (meta.alt_fire_since or PLAY.time))
	end

	return true
end

function PLAY.sync_watched_aim()
	local eid = PLAY.pov_mode == "follow" and PLAY.follow_eid or nil
	local unit = eid and SP and SP.target_eid == eid and SP.wanted_unit or nil

	if unit ~= K.mate_aim_unit then
		local old = K.mate_aim_unit

		if old and K.mate_aim and Unit.alive(old) then
			PLAY.write_aim(ScriptUnit.has_extension(old, "unit_data_system"), false)
		end

		K.mate_aim_unit = unit
		K.mate_aim = nil
		K.mate_aim_slot = nil
	end

	if not unit or not Unit.alive(unit) then
		return
	end

	local data = ScriptUnit.has_extension(unit, "unit_data_system")
	local inventory = data and data:read_component("inventory")
	local slot = inventory and inventory.wielded_slot

	if slot ~= K.mate_aim_slot then
		K.mate_aim_slot = slot
		K.mate_aim = nil
	end

	local meta = entity_meta[eid]
	local aiming = meta ~= nil and meta.alt_fire == true and PLAY.slot_can_aim(unit, slot)

	if aiming == K.mate_aim then
		return
	end

	if PLAY.write_aim(data, aiming, meta) then
		K.mate_aim = aiming
	end
end

function PLAY.viewed_unit_and_eid()
	if PLAY.pov_mode == "follow" and PLAY.follow_eid and SP and SP.target_eid == PLAY.follow_eid then
		local meta = entity_meta[PLAY.follow_eid]

		if meta and not meta.is_viewer then
			return SP.wanted_unit, PLAY.follow_eid
		end
	end

	if PLAY.pov_mode == "first_person" and PLAY.pov then
		return PLAY.local_unit, PLAY.pov.eid
	end

	return nil
end

function PLAY.next_follow_after(gone)
	local order = PLAY.followable_eids(K.follow_scratch)

	if #order == 0 then
		return nil
	end

	local gone_meta = gone and entity_meta[gone]
	local gone_slot = gone_meta and gone_meta.slot
	local best, best_slot, lowest, lowest_slot = nil, nil, nil, nil

	for i = 1, #order do
		local eid = order[i]

		if eid ~= gone then
			local meta = entity_meta[eid]
			local slot = meta and meta.slot or math.huge

			if not lowest_slot or slot < lowest_slot then
				lowest, lowest_slot = eid, slot
			end

			if gone_slot and slot > gone_slot and (not best_slot or slot < best_slot) then
				best, best_slot = eid, slot
			end
		end
	end

	return best or lowest
end

function PLAY.leave_gone_follow()
	if PLAY.pov_mode ~= "follow" or not PLAY.follow_eid or P.get(PLAY.follow_eid) then
		return false
	end

	local gone = PLAY.follow_eid
	local nxt = PLAY.next_follow_after(gone)

	if nxt and PLAY.set_pov("follow", nxt) then
		return true
	end

	PLAY.set_pov("first_person")

	return true
end

K.own_gone_grace = 20
K.own_gone_retry = 30
K.own_gone_frames = 0
K.own_gone_follow = false

function PLAY.own_body_present()
	local pov = PLAY.pov
	local eid = pov and pov.eid

	if not eid then
		return false
	end

	local meta = entity_meta[eid]

	if not meta or meta.gone then
		return false
	end

	return P.get(eid) ~= nil
end

function PLAY.own_body_hushed(unit)
	if unit == nil or unit ~= PLAY.local_unit or PLAY.state ~= "playing" then
		return false
	end

	local own = PLAY.pov and PLAY.pov.eid

	return own ~= nil and mod.rec.world.close_up_eid() ~= own
end

function PLAY.update_viewer_corpses()
	for i = 1, #player_eids do
		local eid = player_eids[i]
		local meta = entity_meta[eid]
		local puppet = meta and meta.is_viewer and P.puppets[eid]

		if puppet then
			local dead = meta.state == "dead" and not meta.gone

			if dead and puppet.track_only then
				P.give_body(eid)
			elseif not dead and puppet.lent_body then
				P.take_body(eid)
			end

			if puppet.lent_body and puppet.unit and not puppet.fallen and puppet.machine then
				puppet.fallen = PLAY.play_state_anim(eid, "dead")
			end
		end
	end
end

function PLAY.hide_bodiless_viewer()
	local unit = PLAY.local_unit
	local visibility = unit and Unit.alive(unit) and ScriptUnit.has_extension(unit, "player_visibility_system")

	if not visibility then
		return
	end

	local pov = PLAY.pov
	local meta = pov and entity_meta[pov.eid]
	local hide = not PLAY.own_body_present() or meta.state == "dead"

	if hide and visibility:visible() then
		visibility:hide()
	elseif not hide and not visibility:visible() then
		visibility:show()
	end
end

function PLAY.reset_own_gone()
	K.own_gone_frames = 0
	K.own_gone_follow = false
end

function PLAY.follow_while_gone()
	if PLAY.silent then
		return false
	end

	if PLAY.own_body_present() then
		K.own_gone_frames = 0

		if not K.own_gone_follow then
			return false
		end

		K.own_gone_follow = false

		if PLAY.pov_mode ~= "follow" then
			return false
		end

		PLAY.set_pov("first_person")

		return true
	end

	K.own_gone_frames = K.own_gone_frames + 1

	local waited = K.own_gone_frames - K.own_gone_grace

	if PLAY.pov_mode ~= "first_person" or waited < 0 or waited % K.own_gone_retry ~= 0 then
		return false
	end

	local pov = PLAY.pov
	local nxt = PLAY.next_follow_after(pov and pov.eid)

	if nxt and PLAY.set_pov("follow", nxt) then
		K.own_gone_follow = true

		return true
	end

	return false
end

K.rescue_plate_range = 30
K.rescue_plate_every = 10
K.rescue_wait_state = "hogtied"

function PLAY.waits_for_rescue(unit)
	if not unit then
		return false
	end

	if unit == PLAY.local_unit then
		local pov = PLAY.pov
		local meta = pov and entity_meta[pov.eid]

		return meta ~= nil and not meta.gone and meta.state == K.rescue_wait_state
	end

	if not SP then
		return false
	end

	for eid, bot in pairs(SP.bots) do
		if bot.unit == unit then
			local meta = entity_meta[eid]

			return meta ~= nil and meta.state == K.rescue_wait_state
		end
	end

	return false
end

function PLAY.limit_rescue_plates()
	local hud = Managers.ui and Managers.ui:get_hud()
	local element = hud and hud:element("HudElementWorldMarkers")
	local by_type = element and rawget(element, "_markers_by_type")

	if type(by_type) ~= "table" then
		return 0
	end

	local limited = 0

	for _, markers in pairs(by_type) do
		for i = 1, #markers do
			local marker = markers[i]
			local template = marker.template
			local unit = marker.unit

			if unit and type(template) == "table" then
				local full = rawget(template, "replays_full_distance")

				if PLAY.waits_for_rescue(unit) then
					local range = template.max_distance

					if full == nil and (range == nil or range > K.rescue_plate_range) then
						template.replays_full_distance = range or false
						template.max_distance = K.rescue_plate_range
					end

					limited = limited + 1
				elseif full ~= nil then
					template.max_distance = full or nil
					template.replays_full_distance = nil
				end
			end
		end
	end

	return limited
end

K.state_anim_events = {
	knocked_down = "knockdown_fall_front",
	hogtied = "captured_idle",
	dead = "ragdoll",
	ledge_hanging = "ledge_enter",
	ledge_vaulting = "ledge_enter",
	pounced = "to_pounced",
	netted = "to_netted",
	grabbed = "to_chaos_spawn",
	warp_grabbed = "to_grabbed",
	mutant_charged = "to_charger",
	consumed = "to_beast_of_nurgle",
}

K.state_anim_events_1p = {
	netted = "netted",
}

K.viewer_state_anim_skip = {
	dead = true,
}

function Sink:on_player_state(eid, state)
	if not state then
		return
	end

	local meta = entity_meta[eid] or {}

	entity_meta[eid] = meta

	local previous = meta.state

	meta.state = state

	if previous ~= state then
		meta.state_tick = P.tick
		meta.state_time = PLAY.time

		PLAY.note_dodge_state(eid, meta, previous, state)
	end

	if previous == state or PLAY.silent then
		return
	end

	PLAY.queue_state_anim(eid, state)
end

K.state_assists = {
	ledge_hanging = "pull_up",
	knocked_down = "revive",
	hogtied = "rescue",
	netted = "remove_net",
}
K.assist_variable = "assist_interaction_duration"
K.assist_durations = {}

function PLAY.assist_duration(state)
	local name = state and K.state_assists[state]

	if not name then
		return nil
	end

	local cached = K.assist_durations[name]

	if cached ~= nil then
		return cached or nil
	end

	local duration = false

	local templates = require("scripts/settings/interaction/interaction_templates")
	local template = rawget(templates, name)
	local value = type(template) == "table" and rawget(template, "duration")

	if type(value) == "number" and value > 0 then
		duration = value
	end

	K.assist_durations[name] = duration

	return duration or nil
end

function PLAY.play_state_anim(eid, state)
	local event = state and K.state_anim_events[state]

	if not event then
		return false
	end

	local assist = PLAY.assist_duration(state)

	if assist then
		PLAY.apply_anim_speed(eid, false, K.assist_variable, assist)
	end

	local hands = K.state_anim_events_1p[state]

	if hands then
		PLAY.replay_first_person_anim(eid, nil, hands)

		if SP and not PLAY.silent then
			SP.apply_first_person_anim(eid, nil, hands)
		end
	end

	if P.named_anim_event(eid, event) then
		return true
	end

	local puppet = P.get(eid)

	if puppet and puppet.track_only and PLAY.pov and PLAY.pov.eid == eid
		and not K.viewer_state_anim_skip[state] then
		if P.fire_named_event(PLAY.local_unit, event) then
			return true
		end

		return false
	end

	return false
end

function PLAY.note_pose(eid, pose)
	local meta = entity_meta[eid]

	if meta then
		pose.tick = P.tick
		meta.pose = pose
	end
end

K.body_graph = setmetatable({}, { __mode = "k" })

function PLAY.own_machine(unit)
	local template = K.body_graph[unit]

	if not template then
		return nil
	end

	local machine = require("scripts/utilities/weapon/weapon_template").state_machines(template, ScriptUnit.extension(unit, "unit_data_system"):breed_name())

	return type(machine) == "string" and machine or nil
end

K.own_pose_body = {}

function PLAY.pose_own_body(pose, quiet)
	local unit = PLAY.local_unit

	if not unit or not Unit.alive(unit) or type(pose.machine) ~= "string" or pose.machine == "" then
		return false
	end

	if PLAY.own_machine(unit) ~= pose.machine then
		return false
	end

	local body = K.own_pose_body

	body.unit = unit
	body.posed = nil

	P.apply_pose(body, pose.state, pose.seeds, P.invalid_pose_value())

	body.unit = nil

	if body.posed then
		return true
	end

	return false
end

function PLAY.fresh_own_graph()
	local unit = PLAY.local_unit
	local template = unit and K.body_graph[unit]
	local animation = template and Unit.alive(unit) and ScriptUnit.has_extension(unit, "animation_system")

	if not animation or not animation.inventory_slot_wielded then
		return false
	end

	animation:inventory_slot_wielded(template, PLAY.time)

	return true
end

K.own_pose_wait_frames = 30

function PLAY.restore_own_pose()
	local pov = PLAY.pov
	local meta = pov and entity_meta[pov.eid]

	K.own_pose_wait = nil

	if not meta then
		return false
	end

	local puppet = P.puppets[pov.eid]
	local pose = meta.pose

	if not pose or not puppet or puppet.track_only ~= true or puppet.unit or K.viewer_state_anim_skip[meta.state] then
		meta.own_posed = false

		return false
	end

	meta.own_posed = PLAY.pose_own_body(pose)

	if not meta.own_posed and type(pose.machine) == "string" and pose.machine ~= ""
		and PLAY.local_unit and PLAY.own_machine(PLAY.local_unit) ~= pose.machine then
		K.own_pose_wait = { eid = pov.eid, frames = K.own_pose_wait_frames }
	end

	return meta.own_posed
end

function PLAY.update_own_pose_wait()
	local wait = K.own_pose_wait

	if not wait or PLAY.silent then
		return false
	end

	local meta = entity_meta[wait.eid]
	local pose = meta and meta.pose

	if not pose or not PLAY.pov or PLAY.pov.eid ~= wait.eid or PLAY.state ~= "playing" then
		K.own_pose_wait = nil

		return false
	end

	local unit = PLAY.local_unit
	local arrived = unit ~= nil and Unit.alive(unit) and PLAY.own_machine(unit) == pose.machine

	wait.frames = wait.frames - 1

	if not arrived and wait.frames > 0 then
		return false
	end

	K.own_pose_wait = nil

	if arrived and PLAY.pose_own_body(pose, true) then
		meta.own_posed = true
	end

	if meta.state and K.state_anim_events[meta.state] then
		if meta.own_posed and (meta.state_tick or -1) <= (pose.tick or -1) then
			local assist = PLAY.assist_duration(meta.state)

			if assist then
				PLAY.apply_anim_speed(wait.eid, false, K.assist_variable, assist)
			end
		else
			PLAY.play_state_anim(wait.eid, meta.state)
		end
	end

	return true
end

function PLAY.pose_holds_state(eid, meta)
	local pose = meta.pose
	local puppet = P.puppets[eid]

	if not pose or not puppet then
		return false
	end

	if K.own_pose_wait and K.own_pose_wait.eid == eid and not puppet.unit then
		return PLAY.pov ~= nil and PLAY.pov.eid == eid
	end

	if (meta.state_tick or -1) > (pose.tick or -1) then
		return false
	end

	if puppet.unit then
		return puppet.posed == true
	end

	return meta.own_posed == true and PLAY.pov ~= nil and PLAY.pov.eid == eid
end

function PLAY.replay_state(eid, meta, after_jump)
	if after_jump and K.state_anim_events[meta.state] and PLAY.pose_holds_state(eid, meta) then
		local assist = PLAY.assist_duration(meta.state)

		if assist then
			PLAY.apply_anim_speed(eid, false, K.assist_variable, assist)
		end
	else
		PLAY.play_state_anim(eid, meta.state)
	end
end

K.settle_seconds = 0.15

function PLAY.settle_body(eid, meta, puppet, move, crouch, aim)
	if not crouch and not puppet.posed and meta.crouching then
		crouch = "to_crouch"
	end

	if crouch then
		P.anim_event(eid, nil, crouch)
	end

	if aim then
		P.anim_event(eid, nil, aim)
	end

	if meta.state == "sprinting" then
		move = (not puppet.posed or (meta.state_tick or -1) > (meta.pose and meta.pose.tick or -1)) and "sprint" or nil
	elseif move == "sprint" then
		move = nil
	end

	if move then
		P.anim_event(eid, nil, move)
	elseif not puppet.posed then
		puppet.body_move = nil
		puppet.settle_tick = P.tick
		puppet.settle_x = puppet.tx
		puppet.settle_y = puppet.ty
	end
end

function PLAY.settle_moves()
	for i = 1, #player_eids do
		local eid = player_eids[i]
		local meta = entity_meta[eid]
		local puppet = P.puppets[eid]
		local since = puppet and puppet.settle_tick
		local seconds = since and (P.tick - since) * PLAY.tick_period

		if seconds and seconds >= K.settle_seconds then
			puppet.settle_tick = nil

			if meta and not puppet.body_move and (meta.state == nil or meta.state == "walking") then
				P.anim_event(eid, nil, PLAY.move_of(puppet.tx - puppet.settle_x, puppet.ty - puppet.settle_y, seconds, puppet.tyaw))
			end
		end
	end
end

function PLAY.move_of(dx, dy, seconds, yaw)
	local moved = Vector3(dx, dy, 0)

	if Vector3.length(moved) < K.body_moving_speed * seconds then
		return "idle"
	end

	local facing = Quaternion.forward(Quaternion.axis_angle(Vector3.up(), yaw))

	return Vector3.dot(moved, facing) < 0 and "move_bwd" or "move_fwd"
end

function PLAY.restore_late_body(eid)
	local meta = entity_meta[eid]
	local puppet = P.get(eid)

	if not meta then
		return
	end

	local pose = meta.pose

	if pose then
		P.anim_state(eid, pose.state, pose.seeds, pose.machine)
	end

	if puppet.etype ~= ETYPE.PLAYER then
		local index = meta.last_anim or meta.restate_anim

		if index and not puppet.posed then
			P.anim_event(eid, index)
			P.age_body(puppet, (P.tick - PLAY.last_anim_tick(meta)) * PLAY.tick_period)
		end

		return
	end

	local move, crouch, aim = P.take_missed(puppet, puppet.posed and pose.tick or -1)

	if meta.state and K.state_anim_events[meta.state] then
		PLAY.replay_state(eid, meta, true)
	else
		PLAY.settle_body(eid, meta, puppet, move, crouch, aim)
	end
end

function PLAY.settle_kept_bodies()
	for i = 1, #player_eids do
		local eid = player_eids[i]
		local meta = entity_meta[eid]
		local puppet = P.puppets[eid]

		if meta and puppet and puppet.unit and not puppet.posed and not K.state_anim_events[meta.state or ""] then
			PLAY.settle_body(eid, meta, puppet, puppet.body_move)
		end
	end
end

function PLAY.replay_states(after_jump)
	for i = 1, #player_eids do
		local eid = player_eids[i]
		local meta = entity_meta[eid]

		if meta and meta.state then
			PLAY.replay_state(eid, meta, after_jump)
		end
	end

	for eid, meta in pairs(entity_meta) do
		local index = meta.last_anim or meta.restate_anim
		local puppet = index and P.puppets[eid]

		if puppet and not puppet.posed and not puppet.caught_up then
			P.anim_event(eid, index)

			puppet.event_tick = PLAY.last_anim_tick(meta)
		end

		if meta.ailment_pending then
			meta.ailment_pending = nil

			PLAY.apply_ailment(eid, meta)
		end

		if meta.wounds_pending then
			meta.wounds_pending = nil

			PLAY.apply_wounds(eid, meta)
		end
	end
end

function PLAY.update_resync(dt)
	if PLAY.speed() > 1 then
		PLAY.was_fast = true
		PLAY.resync_in = nil

		return
	end

	if not PLAY.was_fast or PLAY.paused or PLAY.at_end then
		return
	end

	if PLAY.resync_in == nil then
		PLAY.resync_in = RESYNC_DELAY

		return
	end

	if type(dt) ~= "number" or dt ~= dt then
		return
	end

	PLAY.resync_in = PLAY.resync_in - dt

	if PLAY.resync_in > 0 then
		return
	end

	PLAY.was_fast = nil
	PLAY.resync_in = nil

	PLAY.replay_states()
end

function Sink:on_player_corruption(eid, permille)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	meta.corruption = permille
end

function Sink:on_player_peril(eid, permille)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	meta.peril = permille
end

function Sink:on_player_coherency(eid, list, n)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	local eids = meta.coherency_eids

	if not eids then
		eids = {}
		meta.coherency_eids = eids
	end

	for i = 1, n do
		eids[i] = list[i]
	end

	for i = #eids, n + 1, -1 do
		eids[i] = nil
	end
end

function Sink:on_player_stamina(eid, permille, max_chunks, flags)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	meta.stamina = permille
	meta.stamina_max = max_chunks
	meta.stamina_blocking = flags % 2 == 1 or nil
	meta.stamina_sprinting = math.floor(flags / 2) % 2 == 1 or nil
end

function Sink:on_player_dodge(eid, left, max, flags)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	local DODGE_FLAG = C.DODGE_FLAG

	meta.dodge_recorded = true
	meta.dodge_left = left
	meta.dodge_max = max
	meta.dodge_cooldown = bit.band(flags, DODGE_FLAG.COOLDOWN) ~= 0 or nil
	meta.dodge_dodging = bit.band(flags, DODGE_FLAG.DODGING) ~= 0 or nil
	meta.dodge_sliding = bit.band(flags, DODGE_FLAG.SLIDING) ~= 0 or nil
end

function Sink:on_buff(eid, op, instance, template, stacks, flags, progress)
	local BUFF_OP = C.BUFF_OP

	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	local held = meta.buffs

	if not held then
		held = {}
		meta.buffs = held
	end

	if op == BUFF_OP.CLEAR then
		for k in pairs(held) do
			held[k] = nil
		end

		meta.buffs_revision = (meta.buffs_revision or 0) + 1

		return
	end

	if op == BUFF_OP.REMOVE then
		if held[instance] then
			held[instance] = nil
			meta.buffs_revision = (meta.buffs_revision or 0) + 1
		end

		return
	end

	if op == BUFF_OP.ADD then
		if type(template) ~= "string" or template == "" then
			return
		end

		local existing = held[instance]

		if existing and existing.template == template then
			PLAY.note_buff_shown(existing, flags)

			existing.stacks = stacks
			existing.flags = flags
			existing.progress = progress
			existing.key_tick = PLAY.frame_key_tick

			return
		end

		local entry = { template = template, stacks = stacks, flags = flags, progress = progress, key_tick = PLAY.frame_key_tick }

		PLAY.note_buff_shown(entry, flags)

		held[instance] = entry
		meta.buffs_revision = (meta.buffs_revision or 0) + 1

		return
	end

	local entry = held[instance]

	if not entry then
		return
	end

	PLAY.note_buff_shown(entry, flags)

	entry.stacks = stacks
	entry.flags = flags
	entry.progress = progress
end

function PLAY.drop_unrestated_buffs(tick)
	for _, meta in pairs(entity_meta) do
		local held = meta.buffs

		if held then
			local dropped = false

			for instance, entry in pairs(held) do
				if entry.key_tick ~= tick then
					held[instance] = nil
					dropped = true
				end
			end

			if dropped then
				meta.buffs_revision = (meta.buffs_revision or 0) + 1
			end
		end
	end
end

function PLAY.note_buff_shown(entry, flags)
	local SHOW = C.BUFF_FLAG.SHOW
	local is_shown = bit.band(flags or 0, SHOW) ~= 0

	if not is_shown then
		entry.shown_at = nil
	elseif not entry.shown_at then
		entry.shown_at = (P.tick or 0) * PLAY.tick_period
	end
end

function Sink:on_voice(speaker, flags, kind, data, from, length)
	if not PLAY.silent then
		mod.rec.voice.play(speaker, flags, kind, data, from, length, PLAY.speed())
	end
end

K.chat_lines = {}
K.chat_clock = nil

function PLAY.recorded_clock(tick)
	local recorded_at = tonumber(PLAY.reader.meta.recorded_at)

	return recorded_at and recorded_at + math.floor(tick * PLAY.tick_period)
end

function PLAY.chat_date(func, format, time)
	return func(format, time or K.chat_clock)
end

function PLAY.chat_time(func, date)
	return date == nil and K.chat_clock or func(date)
end

function PLAY.chat_element()
	local ui = Managers.ui
	local constants = ui and ui:ui_constant_elements()

	return constants and constants:element("ConstantElementChat")
end

function PLAY.add_chat_widget(element, sender, text, tag, shown)
	local widget = require("scripts/managers/ui/ui_widget").init(sender .. "-" .. text, element._message_widget_blueprints.chat_message)

	widget.content.message_format = shown
	widget.content.message = shown
	widget.alpha_multiplier = element._alpha

	element:_add_message_widget_to_message_list({ author_name = sender, message_text = text, channel_tag = tag }, widget)
	element:_cancel_animations_if_necessary()
end

function PLAY.print_chat_line(tick, sender, text, tag, shown)
	local lines = K.chat_lines
	local line = { tick = tick }

	lines[#lines + 1] = line

	local element = PLAY.chat_element()

	if not element or type(text) ~= "string" or text == "" then
		return
	end

	local widgets = element._message_widgets
	local newest = widgets[element._last_message_index]
	local idle_time = element._time_since_last_update

	sender = type(sender) == "string" and sender or "?"
	tag = type(tag) == "string" and tag or "MISSION"

	if shown then
		PLAY.add_chat_widget(element, sender, text, tag, shown)
	else
		sender = mod.rec.compat.chat_name(element, sender, PLAY.local_roster_entry())
		K.chat_clock = PLAY.recorded_clock(tick)

		element:_add_message(text, sender, { tag = tag })

		K.chat_clock = nil
	end

	element._time_since_last_update = idle_time

	local widget = widgets[element._last_message_index]

	line.widget = widget ~= newest and widget or nil
end

function PLAY.clear_chat(keep)
	local lines = K.chat_lines
	local gone = {}

	for i = #lines, keep + 1, -1 do
		local widget = lines[i].widget

		if widget then
			gone[widget] = true
		end

		lines[i] = nil
	end

	local element = next(gone) and PLAY.chat_element()

	if not element then
		return
	end

	local widgets, messages = element._message_widgets, element._messages
	local total, last = #widgets, element._last_message_index
	local spacing = require("scripts/ui/constant_elements/elements/chat/constant_element_chat_settings").message_spacing
	local kept_widgets, kept_messages = {}, {}

	for i = 1, total do
		local at = math.index_wrapper(last + i, total)
		local widget = widgets[at]
		local size = widget.content.size

		if not gone[widget] then
			kept_widgets[#kept_widgets + 1] = widget
			kept_messages[#kept_messages + 1] = messages[at]
		elseif size then
			element._total_chat_height = element._total_chat_height - size[2] - spacing
		end
	end

	for i = 1, total do
		widgets[i], messages[i] = kept_widgets[i], kept_messages[i]
	end

	element._last_message_index = #kept_widgets
	element:_scroll_to_latest_message()
end

function PLAY.restore_chat(target_tick)
	local LS = mod.rec.levelstate

	if not LS or not LS.index or PLAY.silent then
		return
	end

	local recorded, count = LS.chat_until(target_tick)

	PLAY.clear_chat(count)

	for i = #K.chat_lines + 1, count do
		local line = recorded[i]

		PLAY.print_chat_line(line.tick, line.sender, line.text, line.tag, line.shown)
	end
end

function PLAY.update_chat(func, self, dt, ...)
	local line = K.chat_lines[#K.chat_lines]

	if not line or PLAY.state ~= "playing" then
		return func(self, dt, ...)
	end

	local idle_time = self._time_since_last_update
	local shown_time = math.min(idle_time, math.max(PLAY.time - line.tick * PLAY.tick_period, 0))

	self._time_since_last_update = shown_time

	func(self, dt, ...)

	local passed = self._time_since_last_update - shown_time

	if passed >= 0 and not self:using_input() then
		self._time_since_last_update = idle_time + passed
	end
end

function Sink:on_chat(sender, text, tag, shown)
	if not PLAY.silent then
		PLAY.print_chat_line(P.tick, sender, text, tag, shown)
	end
end

K.tags = {}
K.tag_stacks = {}
K.tag_layout_host = { _all_tags = {} }
K.tag_layout_target = { tag_ids = function(self) return self.ids end }
K.tag_attached = {}
K.tag_templates = nil
K.tag_slot_players = {}
K.tag_marker_ids = {}
K.hidden_pickups = setmetatable({}, { __mode = "k" })
K.swept_pickups = setmetatable({}, { __mode = "k" })

function PLAY.owns_marker(marker_id)
	if not marker_id then
		return false
	end

	return K.tag_marker_ids[marker_id] ~= nil
end

function PLAY.tag_template(name)
	if K.tag_templates == nil then
		K.tag_templates = require("scripts/settings/smart_tag/smart_tag_settings").templates
	end

	if not K.tag_templates then
		return nil
	end

	return K.tag_templates[name]
end

function PLAY.tag_slot_stand_in(eid)
	local meta = eid and eid ~= C.INVALID_ID and entity_meta[eid] or nil
	local slot = meta and meta.slot

	if not slot then
		return nil
	end

	local cached = K.tag_slot_players[slot]

	if not cached then
		local unique_id = "replays_tagger_" .. tostring(slot)

		cached = HL.player_stand_in(unique_id, {
			unique_id = function()
				return unique_id
			end,
			peer_id = function()
				return unique_id
			end,
			account_id = function()
				local info = cached.replays_info

				return info and info.account_id or unique_id
			end,
			slot = function()
				return slot
			end,
			name = function()
				local info = cached.replays_info

				return info and info.name or ""
			end,
			profile = function()
				local info = cached.replays_info

				return info and info.profile or nil
			end,
			archetype_name = function()
				local info = cached.replays_info

				return info and info.archetype
			end,
			breed_name = function()
				local info = cached.replays_info

				return info and info.breed or "human"
			end,
			is_human_controlled = function()
				local info = cached.replays_info

				return not (info and info.is_human == false)
			end,
			is_player_blocked = function()
				return false
			end,
		})

		K.tag_slot_players[slot] = cached
	end

	cached.replays_info = PLAY.recorded_identity(eid)

	return cached
end

function PLAY.tag_outline(instance, eid)
	local name = instance._target_unit_outline
	local puppet = P.puppets[eid]
	local unit = puppet and puppet.unit
	local class = CLASS.OutlineSystem

	if type(name) ~= "string" or not unit or not Unit.alive(unit) or type(class) ~= "table" then
		return false
	end

	local setting = P.outline_setting(puppet.etype, name)

	if not setting then
		return false
	end

	local extension = {
		settings = { [name] = setting },
		outlines = {},
	}
	local system = setmetatable({
		_unit_extension_data = { [unit] = extension },
		_total_num_outlines = 0,
		_is_server = false,
	}, { __index = class })
	local tag = setmetatable({ _target_unit = unit }, { __index = instance })

	system:_event_smart_tag_created(tag, false)

	local outlines = extension.outlines

	for i = 1, #outlines do
		local outline = outlines[i]

		if outline.name == name then
			return P.set_outline_look(eid, name, {
				priority = outline.priority,
				color = outline.color,
				material_layers = outline.material_layers,
			})
		end
	end

	return false
end

function K.find_marker(markers)
	local wanted = K.find_marker_id

	for i = 1, #markers do
		if markers[i].id == wanted then
			K.found_marker = markers[i]

			return
		end
	end
end

function PLAY.marker_by_id(marker_id)
	K.find_marker_id = marker_id
	K.found_marker = nil

	Managers.event:trigger("request_world_markers_list", K.find_marker)

	local found = K.found_marker

	K.find_marker_id, K.found_marker = nil, nil

	return found
end

function PLAY.drop_tag(tag_id)
	local entry = K.tags[tag_id]

	if not entry then
		return
	end

	K.tags[tag_id] = nil

	if entry.eid then
		PLAY.unstack_tag(entry.eid, tag_id)
	end

	if entry.marker_id then
		K.tag_marker_ids[entry.marker_id] = nil

		Managers.event:trigger("remove_world_marker", entry.marker_id)
	end
end

function PLAY.smart_tag_system_class()
	K.smart_tag_system_class = K.smart_tag_system_class or require("scripts/extension_systems/smart_tag/smart_tag_system")

	return K.smart_tag_system_class
end

function PLAY.layout_tag_stack(stack)
	local target = K.tag_layout_target

	target.ids = stack

	PLAY.smart_tag_system_class()._calculate_tag_ids_offsets(K.tag_layout_host, target)

	target.ids = nil
end

function PLAY.stack_tag(eid, tag_id, instance)
	local stack = K.tag_stacks[eid]

	if not stack then
		stack = {}
		K.tag_stacks[eid] = stack
	end

	stack[#stack + 1] = tag_id
	K.tag_layout_host._all_tags[tag_id] = instance

	PLAY.layout_tag_stack(stack)
end

function PLAY.unstack_tag(eid, tag_id)
	local stack = K.tag_stacks[eid]

	K.tag_layout_host._all_tags[tag_id] = nil

	if not stack then
		return
	end

	local index = table.index_of(stack, tag_id)

	if index < 1 then
		return
	end

	table.remove(stack, index)

	if #stack == 0 then
		K.tag_stacks[eid] = nil
	else
		PLAY.layout_tag_stack(stack)
	end
end

function PLAY.attach_tag_units()
	local attached = K.tag_attached

	for eid, stack in pairs(K.tag_stacks) do
		local unit = P.unit_of(eid)

		if unit and Unit.alive(unit) then
			for i = 1, #stack do
				local entry = K.tags[stack[i]]
				local marker = entry and entry.marker

				if marker and marker.unit == nil then
					marker.unit = unit
					attached[#attached + 1] = marker
				end
			end
		end
	end

	return #attached > 0
end

function PLAY.detach_tag_units()
	local attached = K.tag_attached

	for i = #attached, 1, -1 do
		attached[i].unit = nil
		attached[i] = nil
	end
end

function PLAY.clear_tags()
	for tag_id in pairs(K.tags) do
		PLAY.drop_tag(tag_id)
	end
end

function PLAY.update_tags()
	for _, entry in pairs(K.tags) do
		local eid = entry.eid
		local marker = eid and entry.marker

		if marker then
			local meta = entity_meta[eid]
			local box = marker.world_position

			if meta and meta.fx_x and box then
				local x, y, z = meta.fx_x, meta.fx_y, meta.fx_z
				local unit = P.unit_of(eid)

				if unit and Unit.alive(unit) then
					local node_name = marker.template and marker.template.unit_node
					local node = node_name and Unit.has_node(unit, node_name) and Unit.node(unit, node_name) or 1
					local pos = Unit.world_position(unit, node)

					x, y, z = pos.x, pos.y, pos.z
				end

				box.store(box, Vector3(x, y, z))
			end
		end
	end
end

K.scan_glows = {}
K.scan_system = "mission_objective_zone_scannable_system"

function PLAY.set_scan_glow(index, flags)
	local world = mod.rec.world
	local unit = world and world.level_unit(index)
	local extension = unit and ScriptUnit.has_extension(unit, K.scan_system)

	if not extension then
		return false
	end

	extension:set_scanning_outline(flags % 2 == 1)
	extension:set_scanning_highlight(flags >= 2)

	K.scan_glows[index] = flags ~= 0 and flags or nil

	return true
end

function PLAY.clear_scan_glows()
	for index in pairs(K.scan_glows) do
		PLAY.set_scan_glow(index, 0)

		K.scan_glows[index] = nil
	end
end

function Sink:on_scan_glow(index, flags)
	if K.scan_glows[index] == (flags ~= 0 and flags or nil) then
		return
	end

	PLAY.set_scan_glow(index, flags)
end

function Sink:on_outline(eid, name, on)
	if P.is_companion_outline(name) or K.live_outlines[name] then
		return
	end

	P.set_named_outline(eid, name, on, K.live_outlines)
end

K.live_outlines = {}
K.outline_eids = {}

function PLAY.draw_outlines_live(names)
	K.live_outlines = names

	for eid, puppet in pairs(P.puppets) do
		local active = puppet.named_outlines

		if active then
			for name in pairs(active) do
				if names[name] then
					P.set_named_outline(eid, name, false)
				end
			end
		end
	end
end

function PLAY.outline_targets(units, breeds)
	if PLAY.state ~= "playing" then
		return nil
	end

	local n = 0

	for eid, puppet in pairs(P.puppets) do
		local unit = puppet.unit
		local meta = entity_meta[eid]

		if puppet.etype == ETYPE.MINION and unit and puppet.visible ~= false and not (meta and meta.killed) then
			n = n + 1
			units[n] = unit
			breeds[n] = puppet.breed.name
			K.outline_eids[unit] = eid
		end
	end

	return n
end

local function outline_puppet(unit)
	local eid = K.outline_eids[unit]
	local puppet = eid and P.puppets[eid]

	return puppet and puppet.unit == unit and puppet or nil, eid
end

function PLAY.outline_names(unit)
	local puppet = outline_puppet(unit)

	return puppet and puppet.named_outlines or nil
end

function PLAY.set_outline(unit, name, on)
	local puppet, eid = outline_puppet(unit)

	if puppet then
		P.set_named_outline(eid, name, on)
	end
end

function PLAY.view_position()
	local camera = PLAY.pov_mode ~= "first_person" and spectator_camera() or nil

	if camera then
		return SU.camera.position(camera)
	end

	local player = Managers.player:local_player_safe(1)
	local camera_manager = Managers.state.camera

	return player and camera_manager and camera_manager:camera_position(player.viewport_name) or nil
end

K.ping_meta = {
	__index = function(_, key)
		return PLAY.smart_tag_class()[key]
	end,
}

function PLAY.smart_tag_class()
	K.smart_tag_class = K.smart_tag_class or require("scripts/extension_systems/smart_tag/smart_tag")

	return K.smart_tag_class
end

function PLAY.ping_display_name(self)
	local breed = self._breed

	if breed and breed.display_name then
		return breed.display_name
	end

	local mark = self._replays_eid and K.pickup_marks[self._replays_eid]
	local description = mark and mark.data and mark.data:description()

	return description or self._template.display_name
end

function PLAY.ping_instance(tag_id, template, stand_in, eid, location, age)
	local puppet = eid and P.get(eid)
	local breed_name = puppet and puppet.breed_name
	local lifetime = template.lifetime

	return setmetatable({
		_id = tag_id,
		_template = template,
		_tagger_unit = rawget(stand_in, "player_unit"),
		_tagger_player = stand_in,
		_target_unit_outline = template.target_unit_outline,
		_replies = {},
		_is_server = false,
		_breed = breed_name and require("scripts/settings/breed/breeds")[breed_name] or nil,
		_target_location = location and Vector3Box(location) or nil,
		_marker_offset = Vector3Box(Vector3.zero()),
		_marker_size_multiplier = 1,
		_is_cluster_primary = true,
		_expire_time = lifetime and Managers.time:time("gameplay") + lifetime - (age or 0) or nil,
		_replays_eid = eid,
		display_name = PLAY.ping_display_name,
	}, K.ping_meta)
end

function Sink:on_tag(tag_id, added, template_name, tagger_eid, target_eid, x, y, z, age)
	if not added then
		PLAY.drop_tag(tag_id)

		return
	end

	PLAY.drop_tag(tag_id)

	if PLAY.silent then
		return
	end

	local template = PLAY.tag_template(template_name)
	local marker_type = template and template.marker_type

	if not marker_type then
		return
	end

	local eid = target_eid

	if eid == C.INVALID_ID then
		eid = nil
	end

	local px, py, pz = nil, nil, nil
	local height = 0

	if x then
		px, py, pz = x * POS_INV, y * POS_INV, z * POS_INV
	elseif eid then
		local meta = entity_meta[eid]

		if meta and meta.fx_x then
			px, py, pz = meta.fx_x, meta.fx_y, meta.fx_z
			height = P.marker_height(eid)
		end
	end

	if not px then
		return
	end

	local viewer = local_player_safe()

	if not viewer then
		return
	end

	local stand_in = PLAY.tag_slot_stand_in(tagger_eid) or viewer
	local entry = { eid = eid, height = height }
	local instance = PLAY.ping_instance(tag_id, template, stand_in, eid, x and Vector3(px, py, pz) or nil, age)

	if eid then
		PLAY.tag_outline(instance, eid)
	end

	local data = {
		spawned = true,
		tag_id = tag_id,
		tag_template = template,
		tag_instance = instance,
		player = viewer,
		tagger_player = stand_in,
		is_my_tag = false,
	}

	Managers.event:trigger("add_world_marker_position", marker_type, Vector3(px, py, pz + height), function(marker_id)
		entry.marker_id = marker_id
	end, data)

	if not entry.marker_id then
		return
	end

	local marker = PLAY.marker_by_id(entry.marker_id)

	entry.marker = eid and marker or nil
	K.tags[tag_id] = entry
	K.tag_marker_ids[entry.marker_id] = tag_id

	if marker and marker.template then
		marker.template.using_smart_tag_system = false
	end

	if eid then
		PLAY.stack_tag(eid, tag_id, instance)
	end
end

local function slot_ammo_record(meta)
	local slot = meta.wielded_slot

	if slot ~= "slot_primary" and slot ~= "slot_secondary" then
		return nil
	end

	local by_slot = meta.slot_ammo

	if not by_slot then
		by_slot = {}
		meta.slot_ammo = by_slot
	end

	local record = by_slot[slot]

	if not record then
		record = { clip = 0, reserve = 0 }
		by_slot[slot] = record
	end

	return record
end

function Sink:on_player_hud(eid, health, toughness, wounds, clip, reserve, ability_cd, ability_charges, grenade_charges)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	meta.health = health
	meta.toughness = toughness
	meta.wounds = wounds
	meta.clip = clip
	meta.reserve = reserve
	if PLAY.cooldown_exact() then
		meta.ability_cd = ability_cd
	else
		meta.ability_cd, meta.ability_full = PLAY.repaired_cooldown(meta, ability_cd, ability_charges)
	end

	meta.ability_charges = ability_charges
	meta.grenade_charges = grenade_charges

	PLAY.note_charge_peak(meta, ability_charges)

	local record = slot_ammo_record(meta)

	if record then
		record.clip = clip
		record.reserve = reserve
	end
end

function Sink:on_player_ammo(eid, max_clip, max_reserve)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	local record = slot_ammo_record(meta)

	if record then
		record.max_clip = max_clip
		record.max_reserve = max_reserve
	end
end

function Sink:on_level_anim_state(level_index, state)
	local LS = mod.rec.levelstate

	if not (LS and LS.pose_restore_allowed) then
		return
	end

	local seq = LS.next_seq(P.tick)

	if PLAY.silent then
		return
	end

	LS.note((LS.anim_group(level_index)), seq)
end

function Sink:on_level_anim(level_index, event_index, name)
	local LS = mod.rec.levelstate
	local seq = LS and LS.next_seq(P.tick)

	if PLAY.silent then
		return
	end

	if LS then
		LS.note((LS.anim_group(level_index)), seq)
	end

	PLAY.apply_level_anim(level_index, event_index, name)
end

function PLAY.apply_level_anim(level_index, event_index, name)
	local world = mod.rec.world
	local unit = world.level_unit(level_index)

	if not unit then
		PLAY.level_anim_misses = (PLAY.level_anim_misses or 0) + 1

		if PLAY.level_anim_misses == 1 then
			trace("level unit " .. tostring(level_index) .. " not found - level animation cannot replay")
		end

		return false
	end

	if not world.level_anim_fits(level_index) then
		event_index = name and Unit.has_animation_state_machine(unit) and P.resolve_anim_index(unit, event_index, name)

		if not event_index then
			return false
		end
	end

	local LS = mod.rec.levelstate

	if LS then
		LS.remember_anim(level_index, unit)
	end

	P.anim_event_on_unit(unit, event_index)

	return true
end

function Sink:on_simple_anim(level_index, eid, from, to, speed, flags, identity)
	local LS = mod.rec.levelstate
	local seq = LS and LS.next_seq(P.tick)

	if PLAY.silent then
		return
	end

	if LS then
		LS.note((LS.simple_group(level_index, eid, flags)), seq)
	end

	local unit = nil
	local placed = false

	if eid ~= nil and eid ~= C.INVALID_ID then
		unit = P.unit_of(eid)
	elseif level_index ~= 0xFFFFFFFF then
		unit = mod.rec.world.level_unit(level_index)
		placed = true
	end

	if not unit or not Unit.alive(unit) or placed and Unit.id_string(unit) ~= identity then
		return
	end

	local restate = bit.band(flags or 0, C.SIMPLE_ANIM_FLAG.RESTATE) ~= 0
	local target = to

	if bit.band(flags or 0, C.SIMPLE_ANIM_FLAG.NO_TARGET) ~= 0 then
		target = nil
	end

	if restate then
		if PLAY.simple_anim_at[unit] == to then
			return
		end

		speed = C.SIMPLE_ANIM_SNAP_SPEED
	end

	Unit.play_simple_animation(unit, from, target, false, speed)

	PLAY.simple_anim_at[unit] = to
end

function PLAY.apply_simple_anim(level_index, from, to, speed, flags, identity, elapsed)
	local unit = mod.rec.world.level_unit(level_index)

	if not unit or not Unit.alive(unit) or Unit.id_string(unit) ~= identity then
		return false
	end

	if not elapsed then
		Unit.play_simple_animation(unit, from, nil, false, 0)

		PLAY.simple_anim_at[unit] = nil

		return true
	end

	local has_target = bit.band(flags or 0, C.SIMPLE_ANIM_FLAG.NO_TARGET) == 0
	local at = from + elapsed * math.abs(speed) * (to < from and -1 or 1)

	if not has_target then
		Unit.play_simple_animation(unit, from, nil, false, speed == 0 and 0 or C.SIMPLE_ANIM_SNAP_SPEED)
	elseif speed ~= 0 and (to < from and at > to or to >= from and at < to) then
		Unit.play_simple_animation(unit, at, to, false, speed)
	else
		Unit.play_simple_animation(unit, speed == 0 and from or to, nil, false, 0)
	end

	PLAY.simple_anim_at[unit] = to

	return true
end

function Sink:on_visibility(eid, visible)
	if eid == PLAY.hidden_pov_eid then
		return
	end

	if eid == K.dog_hidden then
		K.dog_shown = visible

		return
	end

	P.set_visible(eid, visible)
end

function Sink:on_minion_death(eid, hit_zone, damage_profile, flags, dx, dy, dz, speed)
	local meta = entity_meta[eid]

	if not meta then
		return
	end

	meta.killed = true
	meta.death = {
		hit_zone = hit_zone,
		damage_profile = damage_profile,
		push = flags == 1,
		dx = dx * C.DIR_INV_SCALE,
		dy = dy * C.DIR_INV_SCALE,
		dz = dz * C.DIR_INV_SCALE,
		speed = (speed or 0) > 0 and speed * 0.01 or nil,
	}

	PLAY.retire_entity_effects(eid)
end

K.flow_loops_by_unit = setmetatable({}, { __mode = "k" })
K.flow_source_units = setmetatable({}, { __mode = "v" })
K.flow_source_makers = { "wwise_make_auto_source", "wwise_make_manual_source" }
K.flow_source_origs = {}

function PLAY.flow_args_alive(t)
	if type(t) ~= "table" then
		return t
	end

	local unit = rawget(t, "Unit") or rawget(t, "unit")

	if unit == nil then
		return t
	end

	if Unit.alive(unit) ~= false then
		return t
	end

	local copy = {}

	for k, v in pairs(t) do
		copy[k] = v
	end

	copy.Unit = nil
	copy.unit = nil
	copy.Unit_Node = nil
	copy.unit_node = nil

	if not (copy.Position or copy.position or copy.Source_Id or copy.source_id) then
		copy.Position = Vector3.zero()
	end

	return copy
end
K.flow_source_wrappers = {}

function PLAY.note_flow_source(t, result)
	local unit = t.Unit or t.unit
	local id = result.source_id or result.Source_Id

	if unit and id then
		K.flow_source_units[id] = unit
	end
end

function PLAY.flow_sound_unit(t)
	local unit = t.Unit or t.unit

	if unit then
		return unit
	end

	local source = t.Existing_Source_Id or t.existing_source_id

	return source and K.flow_source_units[source]
end

function PLAY.note_flow_sound(t, result)
	local name = t.Event_resource or t.event_resource
	local unit = PLAY.flow_sound_unit(t)
	local id = result.playing_id

	if type(name) ~= "string" or not unit or not id or not string.find(name, "_loop", 1, true) then
		return
	end

	local list = K.flow_loops_by_unit[unit]

	if not list then
		list = {}
		K.flow_loops_by_unit[unit] = list
	end

	list[#list + 1] = id
end

K.seek_hush = false
PLAY.seek_serial = 0

function PLAY.flow_sounds_hushed()
	if K.seek_hush then
		return true
	end

	local LS = mod.rec.levelstate

	return LS ~= nil and next(LS.story_holds) ~= nil
end

function PLAY.flow_sound_skipped(t)
	if not PLAY.flow_sounds_hushed() then
		return false
	end

	local name = t.Event_resource or t.event_resource

	if type(name) ~= "string" then
		return true
	end

	local base = string.match(name, "([^/]+)$") or name

	return string.sub(base, 1, 5) ~= "stop_"
end

function PLAY.skip_flow_sound(result)
	local id = result.playing_id

	if id and id ~= 0 and wwise_world then
		WwiseWorld.stop_event(wwise_world, id)

		return true
	end

	return false
end

function PLAY.install_flow_sound_watch()
	local callbacks = rawget(_G, "WwiseFlowCallbacks")

	if type(callbacks) ~= "table" or K.flow_sound_wrapper then
		return false
	end

	local orig = rawget(callbacks, "wwise_trigger_event")

	if type(orig) ~= "function" then
		return false
	end

	K.flow_sound_orig = orig
	K.flow_sound_wrapper = function(t, ...)
		t = PLAY.flow_args_alive(t)

		local result = orig(t, ...)

		if suppress_active and type(t) == "table" and type(result) == "table" then
			if PLAY.flow_sound_skipped(t) then
				PLAY.skip_flow_sound(result)
			else
				PLAY.note_flow_sound(t, result)
			end
		end

		return result
	end

	callbacks.wwise_trigger_event = K.flow_sound_wrapper

	for i = 1, #K.flow_source_makers do
		local key = K.flow_source_makers[i]
		local maker = rawget(callbacks, key)

		if type(maker) == "function" then
			local wrapper = function(t, ...)
				t = PLAY.flow_args_alive(t)

				local result = maker(t, ...)

				if suppress_active and type(t) == "table" and type(result) == "table" then
					PLAY.note_flow_source(t, result)
				end

				return result
			end

			K.flow_source_origs[key] = maker
			K.flow_source_wrappers[key] = wrapper
			callbacks[key] = wrapper
		end
	end

	return true
end

function PLAY.remove_flow_sound_watch()
	local callbacks = rawget(_G, "WwiseFlowCallbacks")
	local wrapper = K.flow_sound_wrapper

	if wrapper and type(callbacks) == "table" and rawget(callbacks, "wwise_trigger_event") == wrapper then
		callbacks.wwise_trigger_event = K.flow_sound_orig
	end

	K.flow_sound_wrapper = nil
	K.flow_sound_orig = nil

	for i = 1, #K.flow_source_makers do
		local key = K.flow_source_makers[i]
		local maker_wrapper = K.flow_source_wrappers[key]

		if maker_wrapper and type(callbacks) == "table" and rawget(callbacks, key) == maker_wrapper then
			callbacks[key] = K.flow_source_origs[key]
		end

		K.flow_source_wrappers[key] = nil
		K.flow_source_origs[key] = nil
	end

	for unit in pairs(K.flow_loops_by_unit) do
		K.flow_loops_by_unit[unit] = nil
	end

	for id in pairs(K.flow_source_units) do
		K.flow_source_units[id] = nil
	end
end

function PLAY.stop_unit_loops(unit)
	local list = unit and K.flow_loops_by_unit[unit]

	if not list then
		return 0
	end

	K.flow_loops_by_unit[unit] = nil

	if not wwise_world then
		return 0
	end

	for i = 1, #list do
		WwiseWorld.stop_event(wwise_world, list[i])
	end

	return #list
end

P.on_destroy_unit = function(unit)
	return PLAY.on_puppet_unit_destroyed(unit)
end

P.on_retire_unit = function(unit)
	return PLAY.drop_body_fade(unit)
end

P.on_body_ready = function(eid)
	return PLAY.restore_late_body(eid)
end

P.on_gib_piece = function(eid, piece, pose, is_stump)
	return PLAY.on_gib_piece(eid, piece, pose, is_stump)
end

function PLAY.stop_flow_loops(eid)
	local unit = P.unit_of(eid)
	local list = unit and K.flow_loops_by_unit[unit]

	if not list then
		return 0
	end

	K.flow_loops_by_unit[unit] = nil

	if not wwise_world then
		return 0
	end

	for i = 1, #list do
		WwiseWorld.stop_event(wwise_world, list[i])
	end

	return #list
end

function PLAY.retire_entity_effects(eid)
	K.view_loops[eid] = nil

	P.set_named_outline(eid, "", false)

	PLAY.stop_flow_loops(eid)

	PLAY.stop_loops_for_entity(eid)

	PLAY.silence_entity_sounds(eid)

	PLAY.stop_all_for_owner(eid)
end

function Sink:on_gib(eid, hit_zone, gib_type, damage_profile, dx, dy, dz)
	if not SU.damage_profiles then
		SU.damage_profiles = require("scripts/settings/damage/damage_profile_templates")
	end

	local profile = SU.damage_profiles and damage_profile and SU.damage_profiles[damage_profile] or nil

	P.gib(eid, hit_zone, gib_type, profile, dx * C.DIR_INV_SCALE, dy * C.DIR_INV_SCALE, dz * C.DIR_INV_SCALE,
		PLAY.silent)

	if not PLAY.silent then
		PLAY.attach_stump_fx(eid)
		PLAY.hold_gib_chunk(eid)
	end
end

function Sink:on_boss_grudge(eid, names)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	meta.boss_grudge = names
end

function Sink:on_anim_snap(eid, first_person, machine, states, count)
	local n = K.anim_queue_n

	if n >= K.anim_queue_cap or type(machine) ~= "string" then
		return
	end

	local slot = K.anim_queue[n + 1]

	if not slot then
		slot = {}
		K.anim_queue[n + 1] = slot
	end

	slot[1] = eid
	slot[2] = nil
	slot[3] = first_person
	slot[4] = nil
	slot[5] = { snap = true, machine = machine, states = states, count = count }
	slot[6] = nil
	slot[7] = nil
	K.anim_queue_n = n + 1
end

K.unit_machines = setmetatable({}, { __mode = "k" })
K.snap_live = {}

function PLAY.note_unit_machines(player_unit, first_person_unit, weapon_template)
	local unit_data = player_unit and ScriptUnit.has_extension(player_unit, "unit_data_system")

	if not unit_data or type(weapon_template) ~= "table" then
		return
	end

	SU.weapon_template = SU.weapon_template or require("scripts/utilities/weapon/weapon_template")

	local sm_3p, sm_1p = SU.weapon_template.state_machines(weapon_template, unit_data:breed_name())

	K.unit_machines[player_unit] = sm_3p

	if first_person_unit then
		K.unit_machines[first_person_unit] = sm_1p
	end
end

function PLAY.snap_unit(unit, current_machine, machine, states, count)
	if current_machine ~= machine or not unit or not Unit.alive(unit) or not Unit.has_animation_state_machine(unit) then
		return false
	end

	local live = K.snap_live

	table.clear(live)

	local _, live_count = Unit.animation_get_state(unit, live)

	if live_count ~= count then
		return false
	end

	Unit.animation_set_state(unit, unpack(states, 1, count))

	return true
end

function PLAY.apply_anim_snap(eid, first_person, snap)
	if PLAY.silent then
		return
	end

	local machine, states, count = snap.machine, snap.states, snap.count
	local pov = PLAY.pov
	local watched = pov ~= nil and pov.eid == eid
	local unit = PLAY.local_unit

	if first_person then
		if watched and PLAY.pov_mode == "first_person" and unit and Unit.alive(unit) then
			local rig = PLAY.first_person_unit(unit)

			if rig then
				PLAY.snap_unit(rig, K.unit_machines[rig], machine, states, count)
			end
		end

		local bot = SP and SP.bots[eid]
		local bot_rig = bot and SP.first_person_rig(bot)

		if bot_rig then
			PLAY.snap_unit(bot_rig, K.unit_machines[bot_rig], machine, states, count)
		end

		return
	end

	if watched and unit then
		PLAY.snap_unit(unit, K.unit_machines[unit], machine, states, count)
	end

	local puppet = P.puppets[eid]

	if puppet and puppet.unit then
		PLAY.snap_unit(puppet.unit, puppet.machine, machine, states, count)
	end
end

function Sink:on_monster(eid, health, toughness)
	local meta = entity_meta[eid]

	if not meta then
		meta = {}
		entity_meta[eid] = meta
	end

	meta.boss_health = health
	meta.boss_toughness = toughness
end

function PLAY.unpack_slot_heat(packed)
	if type(packed) ~= "number" or packed % 2 ~= 1 then
		return nil, nil
	end

	local step = math.floor(packed / 2) % 2048
	local state = C.OVERHEAT_STATES[math.floor(packed / 4096)]

	return math.min(step, C.OVERHEAT_STEPS) / C.OVERHEAT_STEPS, state or "idle"
end

function Sink:on_game_event(kind, a, b, c, text, raw)
	if kind == GEV.KILL then
		local victim = entity_meta[b]

		if victim then
			victim.killed = true
		end
	elseif kind == GEV.BOSS_START then
		local meta = entity_meta[a]

		if not meta then
			meta = {}
			entity_meta[a] = meta
		end

		meta.boss = true
		meta.boss_name = text or meta.boss_name
		meta.boss_max_health = c
		meta.boss_max_toughness = b

		PLAY.boss_eids[a] = true
	elseif kind == GEV.VIEW then
		local meta = entity_meta[a]

		if not meta then
			meta = {}
			entity_meta[a] = meta
		end

		meta.third_person = b == 1
	elseif kind == GEV.PICKUP_TYPE then
		local meta = entity_meta[a]

		if meta and type(text) == "string" then
			meta.pickup = text
		end
	elseif kind == GEV.WEAPON_SPECIAL then
		local meta = entity_meta[a]

		if meta and type(text) == "string" and type(b) == "number" then
			local specials = meta.specials

			if not specials then
				specials = {}
				meta.specials = specials
			end

			local held = specials[text]

			if not held then
				held = {}
				specials[text] = held
			end

			local active = b % 2 == 1

			if active and not held.active then
				held.since = PLAY.time
			end

			held.active = active
			held.charges = math.floor(b / 2)
			held.heat, held.heat_state = PLAY.unpack_slot_heat(c)
			meta.special_slot = text
		end
	elseif kind == GEV.WEAPON_CHARGE then
		local meta = entity_meta[a]

		if meta and type(b) == "number" then
			meta.charge = math.min(b, C.CHARGE_STEPS) / C.CHARGE_STEPS
			meta.charge_max = type(c) == "number" and c > 0 and math.min(c - 1, C.CHARGE_STEPS) / C.CHARGE_STEPS or nil
		end
	elseif kind == GEV.AIM_SPREAD then
		local meta = entity_meta[a]

		if meta and type(b) == "number" and type(c) == "number" then
			meta.spread_pitch = b / C.SPREAD_SCALE
			meta.spread_yaw = c / C.SPREAD_SCALE
		end
	elseif kind == GEV.AIM_RECOIL then
		local meta = entity_meta[a]

		if meta and type(c) == "number" then
			meta.recoil_pitch, meta.recoil_yaw = PLAY.unpack_aim_pair(c)
		end
	elseif kind == GEV.AIM_SWAY then
		local meta = entity_meta[a]

		if meta and type(c) == "number" then
			meta.sway_x, meta.sway_y = PLAY.unpack_aim_pair(c)
		end
	elseif kind == GEV.SUPPRESSION then
		local meta = entity_meta[a]

		if meta then
			PLAY.note_suppression(meta, b, c, raw)
		end
	elseif kind == GEV.AIM_TEMPLATE then
		local meta = entity_meta[a]

		if meta and type(text) == "string" then
			if b == C.AIM_TEMPLATE_KIND.recoil then
				meta.recoil_template = text
			elseif b == C.AIM_TEMPLATE_KIND.sway then
				meta.sway_template = text
			end
		end
	elseif kind == GEV.POPUP then
		if not PLAY.silent and type(text) == "string" then
			PLAY.show_recorded_popup(text)
		end
	elseif kind == GEV.NOTIFY then
		if not PLAY.silent and type(text) == "string" then
			PLAY.show_recorded_notification(a, b, text)
		end
	elseif kind == GEV.PLAYER_LOOK then
		if type(b) == "number" and type(c) == "number" then
			P.set_look(a, c / C.LOOK_SCALE - C.LOOK_BIAS, b / C.LOOK_SCALE - C.LOOK_BIAS)
		end
	elseif kind == GEV.MIN_FADE then
		local meta = entity_meta[a]

		if meta and type(b) == "number" then
			meta.min_fade = math.min(b, C.MIN_FADE_SCALE) / C.MIN_FADE_SCALE
		end
	elseif kind == GEV.COMPANION_OWNER then
		P.set_companion_owner_slot(a, b)
	elseif kind == GEV.COMPANION_TYPE then
		if type(text) == "string" then
			P.set_companion_type(a, text)
		end
	elseif kind == GEV.MINION_LOOK then
		local meta = entity_meta[a]

		if meta and type(text) == "string" then
			meta.look = text

			P.set_minion_look(a, text)
		end
	elseif kind == GEV.PLAYER_LINK then
		local parent_node, node = nil, nil

		if type(text) == "string" then
			parent_node, node = string.match(text, "^([^|]+)|(.+)$")
		end

		if b ~= C.INVALID_ID and parent_node and node then
			K.player_links[a] = { parent = b, parent_node = parent_node, node = node }
		else
			K.player_links[a] = nil
		end
	elseif kind == GEV.ABILITY_FULL then
		local meta = entity_meta[a]

		if meta then
			meta.ability_full = b
			meta.ability_max = type(c) == "number" and c > 0 and c or nil
		end
	elseif kind == GEV.ABILITY_FAITH then
		local meta = entity_meta[a]

		if meta then
			local costs = type(c) == "number" and c or 0

			meta.faith_max = b > 0 and b / C.FAITH_SCALE or nil
			meta.faith_cost = costs % C.FAITH_COST_SHIFT / C.FAITH_SCALE
			meta.faith_grenade_cost = math.floor(costs / C.FAITH_COST_SHIFT) / C.FAITH_SCALE
		end
	elseif kind == GEV.GOLDEN_HEALTH then
		local meta = entity_meta[a]

		if not meta then
			meta = {}
			entity_meta[a] = meta
		end

		meta.golden_health = b / C.GOLDEN_HEALTH_SCALE
		meta.max_golden_health = c / C.GOLDEN_HEALTH_SCALE
	elseif kind == GEV.TOUGHNESS then
		local meta = entity_meta[a]

		if meta and type(b) == "number" and b > 0 then
			meta.max_toughness = b / C.TOUGHNESS_SCALE
			meta.max_toughness_visual = (type(c) == "number" and c > 0 and c or b) / C.TOUGHNESS_SCALE
			meta.max_health = type(raw) == "number" and raw > 0 and raw or nil
		end
	elseif kind == GEV.CAMERA then
		local tree = C.CAMERA_TREE_NAME[b]

		if tree and type(text) == "string" and text ~= "" then
			local meta = entity_meta[a]

			if not meta then
				meta = {}
				entity_meta[a] = meta
			end

			meta.camera_tree = tree
			meta.camera_node = text
		end
	elseif kind == GEV.BOSS_END then
		local meta = entity_meta[a]

		if meta then
			meta.boss = nil
		end

		PLAY.boss_eids[a] = nil

		if HL then
			HL.drop_boss(a)
		end
	end

	if PLAY.silent then
		return
	end

	if kind == GEV.KILL and HL and not PLAY.nameless_hit(raw) then
		HL.report_kill(a, b)
	end

	if kind == GEV.KILL or kind == GEV.DAMAGE then
		PLAY.report_crosshair_hit(kind, a, b, c, raw)
	end
end

function PLAY.sound_world()
	return wwise_world
end

K.sound_props = setmetatable({}, { __mode = "k" })
K.sound_events = {}

local function field(t, key)
	if type(t) ~= "table" then
		return nil
	end

	return t[key]
end

function PLAY.character_sounds()
	if K.character_sounds == nil then
		K.character_sounds = require("scripts/settings/sound/player_character_sounds")
	end

	return K.character_sounds or nil
end

function PLAY.profile_sound_properties(profile, wielded_slot)
	if type(profile) ~= "table" then
		return nil
	end

	local held = K.sound_props[profile]

	if held and held.slot == wielded_slot then
		return held.props
	end

	local archetype = field(profile, "archetype")

	if type(archetype) ~= "table" then
		return nil
	end

	local props = {
		breed = field(archetype, "breed"),
		companion_breed = field(archetype, "companion_breed"),
		archetype = field(archetype, "name"),
		selected_voice = field(profile, "selected_voice"),
	}

	local item = wielded_slot and field(field(profile, "loadout"), wielded_slot)

	if type(item) == "table" then
		local template = field(item, "weapon_template")

		if template then
			props.wielded_weapon_template = template
		end

		local own = field(item, "profile_properties")

		if type(own) == "table" then
			for name, value in pairs(own) do
				if value ~= "" then
					props[name] = value
				end
			end
		end
	end

	K.sound_props[profile] = { slot = wielded_slot, props = props }

	return props
end

function PLAY.resolve_weapon_sound(alias, profile, wielded_slot)
	local sounds = PLAY.character_sounds()

	if not sounds or type(alias) ~= "string" then
		return nil
	end

	local props = PLAY.profile_sound_properties(profile, wielded_slot)

	if not props then
		return nil
	end

	local key = alias .. "|" .. tostring(props.wielded_weapon_template) .. "|" .. tostring(props.archetype)
	local cached = K.sound_events[key]

	if cached ~= nil then
		return cached or nil
	end

	local resolved, event = sounds.resolve_sound(alias, props)

	local answer = (resolved and type(event) == "string") and event or false

	if answer and string.find(answer, "weapon_silence", 1, true) then
		answer = false
	end

	K.sound_events[key] = answer

	return answer or nil
end

K.autofire = { eid = nil, id = nil, stop_event = nil, until_t = -1, clip = nil }
K.autofire_hold = 0.35

function PLAY.autofire_names(profile, slot)
	local first = PLAY.resolve_weapon_sound("ranged_pre_loop_shot", profile, slot)

	if not first then
		return nil
	end

	local loop = PLAY.resolve_weapon_sound("play_ranged_shooting", profile, slot)

	if not loop then
		return nil
	end

	return first, loop, PLAY.resolve_weapon_sound("stop_ranged_shooting", profile, slot)
end

function PLAY.stop_autofire(reason, quiet)
	local held = K.autofire

	if not held.id and not held.stop_event then
		held.eid = nil

		return
	end

	local world = PLAY.sound_world()

	if world then
		if held.stop_event and not quiet then
			C.handoff(WwiseWorld.trigger_resource_event, world, held.stop_event)
		end

		if held.id then
			WwiseWorld.stop_event(world, held.id)
		end
	end

	held.eid, held.id, held.stop_event, held.clip = nil, nil, nil, nil
	held.until_t = -1
end

function PLAY.note_autofire_ammo(eid, clip)
	local held = K.autofire

	if held.eid ~= eid or type(clip) ~= "number" or type(PLAY.time) ~= "number" then
		return
	end

	if held.clip == nil or clip < held.clip then
		held.until_t = PLAY.time + K.autofire_hold
	end

	held.clip = clip
end

function PLAY.update_autofire()
	local held = K.autofire

	if not held.eid then
		return
	end

	if type(PLAY.time) ~= "number" or PLAY.time > held.until_t then
		PLAY.stop_autofire("burst ended")
	end
end

K.shot_tail_prefix = "wwise/events/weapon/play_player_wpn_refl_"
K.shot_standing_in = false

function PLAY.shot_names(meta)
	if meta.shot_for == meta.wielded and meta.shot_roster == meta.roster_index then
		return meta.shot_single, meta.shot_pre
	end

	local info = meta.roster_index and RS.list[meta.roster_index]
	local profile = info and info.profile
	local single = profile and PLAY.resolve_weapon_sound("ranged_single_shot", profile, meta.wielded)
	local pre = profile and PLAY.resolve_weapon_sound("ranged_pre_loop_shot", profile, meta.wielded)

	meta.shot_for, meta.shot_roster = meta.wielded, meta.roster_index
	meta.shot_single, meta.shot_single_husk = single, single and single .. "_husk"
	meta.shot_pre, meta.shot_pre_husk = pre, pre and pre .. "_husk"

	return single, pre
end

function PLAY.note_shot(name, eid)
	local meta = not K.shot_standing_in and eid and entity_meta[eid]

	if not meta or not meta.is_player then
		return
	end

	local single, pre = PLAY.shot_names(meta)

	if single and (name == single or name == meta.shot_single_husk) then
		meta.shots_heard = meta.shots_heard or {}
		meta.shots_heard[single] = true
	elseif pre and (name == pre or name == meta.shot_pre_husk) then
		meta.shots_heard = meta.shots_heard or {}
		meta.shots_heard[pre] = true
	end
end

function PLAY.stand_in_shot(sink, name, eid)
	local meta = eid and entity_meta[eid]

	if not meta or not meta.is_player or string.find(name, K.shot_tail_prefix, 1, true) ~= 1 then
		return
	end

	local single, pre = PLAY.shot_names(meta)
	local heard = meta.shots_heard

	if not single or (heard and (heard[single] or (pre and heard[pre]))) then
		return
	end

	K.shot_standing_in = true

	Sink.on_sound(sink, single, C.SOUND_FLAG.UNIT, eid)

	K.shot_standing_in = false
end

K.state_loop = { eid = nil, alias = nil, id = nil, stop_event = nil }
K.state_loop_aliases = { knocked_down = "knocked_down", netted = "netted", catapulted = "catapulted" }

function PLAY.stop_state_loop()
	local held = K.state_loop
	local world = (held.id or held.stop_event) and PLAY.sound_world()

	if world then
		if held.stop_event then
			C.handoff(WwiseWorld.trigger_resource_event, world, held.stop_event)
		end

		if held.id then
			WwiseWorld.stop_event(world, held.id)
		end
	end

	held.eid, held.alias, held.id, held.stop_event = nil, nil, nil, nil
end

function PLAY.update_state_loop()
	local held = K.state_loop
	local eid = PLAY.state == "playing" and PLAY.pov_mode == "follow" and PLAY.follow_eid or nil
	local meta = eid and entity_meta[eid]
	local alias = meta and not meta.is_local and K.state_loop_aliases[meta.state] or nil

	if held.eid == eid and held.alias == alias then
		local world = held.id and PLAY.sound_world()

		if not world or WwiseWorld.is_playing(world, held.id) then
			return
		end
	end

	PLAY.stop_state_loop()

	if not alias then
		return
	end

	held.eid, held.alias = eid, alias

	local info = meta.roster_index and RS.list[meta.roster_index]
	local profile = info and info.profile
	local start = profile and PLAY.resolve_weapon_sound("play_" .. alias, profile, meta.wielded)
	local world = start and PLAY.sound_world()
	local x, y, z = P.interpolated_position(eid, PLAY.alpha or 0)

	if not world or not x then
		return
	end

	held.id = C.handoff(WwiseWorld.trigger_resource_event, world, start, WwiseWorld.make_auto_source(world, Vector3(x, y, z)))
	held.stop_event = PLAY.resolve_weapon_sound("stop_" .. alias, profile, meta.wielded)
end

K.own_sounds = { active = {}, playing = {}, heard = false, dirty = false }

function PLAY.note_own_sound(kinds, name, kind)
	if type(name) == "string" then
		kinds[name] = kind
	end
end

function PLAY.note_own_loops(kinds, starts, stops)
	if type(starts) ~= "table" then
		return
	end

	for i = 1, #starts do
		PLAY.note_own_sound(kinds, starts[i], { start = starts[i] })

		if type(stops) == "table" then
			PLAY.note_own_sound(kinds, stops[i], { stop = starts[i] })
		end
	end
end

function PLAY.own_sound_kinds()
	local kinds = K.own_sound_kinds

	if kinds then
		return kinds
	end

	kinds = {}

	local once = { once = true }

	for _, mood in pairs(require("scripts/settings/camera/mood/mood_settings").moods) do
		PLAY.note_own_sound(kinds, rawget(mood, "sound_start_event"), once)
		PLAY.note_own_sound(kinds, rawget(mood, "sound_stop_event"), once)
		PLAY.note_own_loops(kinds, rawget(mood, "looping_sound_start_events"), rawget(mood, "looping_sound_stop_events"))
	end

	for _, template in pairs(require("scripts/settings/buff/buff_templates")) do
		local effects = type(template) == "table" and rawget(template, "player_effects")

		if type(effects) == "table" then
			local start = rawget(effects, "looping_wwise_start_event")

			PLAY.note_own_sound(kinds, rawget(effects, "on_add_wwise_event"), once)
			PLAY.note_own_sound(kinds, start, start and { start = start })
			PLAY.note_own_sound(kinds, start and rawget(effects, "looping_wwise_stop_event"), { stop = start })
		end
	end

	K.own_sound_kinds = kinds

	return kinds
end

function PLAY.on_own_sound(name, flags, eid)
	if (eid ~= nil and eid ~= C.INVALID_ID) or bit.band(flags, C.SOUND_FLAG.TWO_D) == 0 then
		return false
	end

	local kind = PLAY.own_sound_kinds()[name]

	if not kind then
		return false
	end

	local held = K.own_sounds

	if kind.start then
		held.active[kind.start] = true
		held.dirty = true

		return true
	end

	if kind.stop then
		held.active[kind.stop] = nil
		held.playing[kind.stop] = nil
	end

	local world = held.heard and not PLAY.silent and PLAY.sound_world()

	if world then
		local id = C.handoff(WwiseWorld.trigger_resource_event, world, name)

		if id then
			PLAY.remember_started(id)
		end
	end

	return true
end

function PLAY.update_own_sounds()
	local held = K.own_sounds
	local world = PLAY.sound_world()
	local own = PLAY.pov and PLAY.pov.eid
	local heard = own ~= nil and world ~= nil and PLAY.state == "playing"
		and mod.rec.world ~= nil and mod.rec.world.close_up_eid() == own

	if heard == held.heard and not held.dirty then
		return
	end

	held.heard, held.dirty = heard, false

	if not heard then
		for start, id in pairs(held.playing) do
			if world and WwiseWorld.is_playing(world, id) then
				WwiseWorld.stop_event(world, id)
			else
				held.active[start] = nil
			end

			held.playing[start] = nil
		end

		return
	end

	for start in pairs(held.active) do
		if not held.playing[start] then
			local id = C.handoff(WwiseWorld.trigger_resource_event, world, start)

			if id then
				held.playing[start] = id
				PLAY.remember_started(id)
			end
		end
	end
end

function PLAY.stop_own_sounds()
	local held = K.own_sounds
	local world = PLAY.sound_world()

	for start, id in pairs(held.playing) do
		if world then
			WwiseWorld.stop_event(world, id)
		end

		held.playing[start] = nil
	end

	table.clear(held.active)

	held.heard, held.dirty = false, false
end

function PLAY.names_match(base, event)
	local want = string.match(event, "([^/]+)$") or event

	return base == want or base == want .. "_husk"
end

function PLAY.maybe_start_autofire(name, eid, source)
	local view_eid = PLAY.pov_mode ~= "free" and PLAY.view_eid() or nil

	if view_eid == nil or eid ~= view_eid or (PLAY.pov and view_eid == PLAY.pov.eid) then
		return
	end

	local meta = entity_meta[eid]
	local info = meta and meta.roster_index and RS.list[meta.roster_index]
	local profile = info and info.profile

	if not profile then
		return
	end

	local first, loop, stop_event = PLAY.autofire_names(profile, meta and meta.wielded)

	if not first then
		return
	end

	local base = string.match(name, "([^/]+)$") or name

	if PLAY.names_match(base, loop) then
		meta.autofire_recorded = true

		if K.autofire.eid == eid then
			PLAY.stop_autofire("the recording carries the real loop", true)
		end

		return
	end

	if meta.autofire_recorded or not PLAY.names_match(base, first) then
		return
	end

	if K.autofire.eid == eid and K.autofire.id then
		K.autofire.until_t = PLAY.time + K.autofire_hold

		return
	end

	PLAY.stop_autofire("new burst")

	local world = PLAY.sound_world()

	if not world then
		return
	end

	local id

	if source then
		id = C.handoff(WwiseWorld.trigger_resource_event, world, loop, source)
	else
		id = C.handoff(WwiseWorld.trigger_resource_event, world, loop)
	end

	K.autofire.eid = eid
	K.autofire.id = id
	K.autofire.stop_event = stop_event
	K.autofire.clip = nil
	K.autofire.until_t = PLAY.time + K.autofire_hold
end

function PLAY.exclusive_audible(eid)
	if eid == nil or eid == C.INVALID_ID or PLAY.pov_mode == "free" then
		return false
	end

	return eid == PLAY.view_eid()
end

function PLAY.play_exclusive(name, eid, x, y, z)
	local world = PLAY.sound_world()

	if not world then
		return false
	end

	if not PLAY.exclusive_audible(eid) then
		return false
	end

	local source = nil

	if x then
		source = WwiseWorld.make_auto_source(world, Vector3(x, y, z))
	end

	local event = PLAY.sound_event_name(name)
	local id

	if source then
		id = C.handoff(WwiseWorld.trigger_resource_event, world, event, source)
	else
		id = C.handoff(WwiseWorld.trigger_resource_event, world, event)
	end

	if id then
		PLAY.remember_started(id)
		PLAY.remember_view_sound(id)
	end

	return true
end

local sink = setmetatable({}, Sink)

PLAY.sink = sink

local function clear_playback_scene()
	PLAY.clear_luggables()
	PLAY.clear_vox_lines()
	K.vo_recent = {}
	K.screen_fx = {}
	K.particle_poses = {}
	K.fp_linked = {}
	K.body_glows = {}
	K.glow_names = {}
	K.gib_chunks = {}
	K.platform_drive = {}
	K.state_queue_n = 0
	K.anim_queue_n = 0
	PLAY.clear_beams()
	for pid, live in pairs(particle_map) do
		if P.world then
			World.destroy_particles(P.world, live)
		end
	end

	PLAY.stop_all_sounds()
	PLAY.stop_state_loop()
	PLAY.stop_own_sounds()

	particle_map = {}
	entity_meta = {}
	player_eids = {}
	K.luggable_eids = {}
	K.match_levels = {}
	K.match_levels_n = -1
	K.hud_row_tables = {}
	K.smoke_heights = {}
	K.smoke_heights_n = 0
	K.view_loops = {}
	K.loop_view_eid = false
	K.view_sounds = {}
	K.view_sounds_n = 0
	K.outline_eids = {}
	RS.bind = {}

	PLAY.reset_clouds()
	PLAY.clear_scan_glows()

	PLAY.clear_orphan_fx()
	PLAY.clear_tags()
	PLAY.clear_pickup_markers()

	K.player_links = {}
	K.particle_pieces = {}

	PLAY.clear_flashlights()
	PLAY.clear_piece_looks()

	if mod.rec.world then
		mod.rec.world.clear_scene()
	end

	for unit in pairs(K.hidden_pickups) do
		K.hidden_pickups[unit] = nil
	end

	for unit in pairs(K.swept_pickups) do
		K.swept_pickups[unit] = nil
	end

	PLAY.forget_objectives()

	K.anim_queue_n = 0

	K.door_system = nil
	K.interactee_system = nil
	K.interactors = { [true] = {}, [false] = {} }

	PLAY.hidden_pov_eid = nil
	PLAY.watched_body_eid = nil
	PLAY.pending_wield = nil
	PLAY.boss_eids = {}

	if HL then
		HL.clear_bosses()
	end

	P.clear_scene()
end

function PLAY.header_looks(mission)
	local looks = {}

	if type(mission) ~= "table" then
		return looks
	end

	local circumstances = require("scripts/settings/circumstance/circumstance_templates")
	local mutators = require("scripts/settings/mutator/mutator_templates")
	local names = { mission.circumstance_name }
	local havoc = mission.havoc_circumstances

	for i = 1, type(havoc) == "table" and #havoc or 0 do
		names[#names + 1] = havoc[i]
	end

	for i = 1, #names do
		local circumstance = type(names[i]) == "string" and rawget(circumstances, names[i]) or nil
		local list = type(circumstance) == "table" and rawget(circumstance, "mutators") or nil

		for m = 1, type(list) == "table" and #list or 0 do
			local template = rawget(mutators, list[m])
			local look = type(template) == "table" and rawget(template, "class") == C.LOOK_MUTATOR_CLASS and rawget(template, "template_name") or nil
			local random = look and rawget(template, "random_spawn_buff_templates") or nil
			local chances = type(random) == "table" and rawget(random, "breed_chances") or nil

			if type(look) == "string" and type(chances) == "table" then
				for breed_name, chance in pairs(chances) do
					if type(chance) == "number" and chance >= 1 then
						looks[breed_name] = look
					end
				end
			end
		end
	end

	return looks
end

function PLAY.on_look_applied(eid)
	local meta = entity_meta[eid]
	local mats = meta and meta.mats

	if mats then
		for name, v in pairs(mats) do
			PLAY.apply_material(eid, name, v[1], v[2], v[3], v[4])
		end
	end

	if meta and meta.wounds then
		if PLAY.silent then
			meta.wounds_pending = true
		else
			PLAY.apply_wounds(eid, meta)
		end
	end
end

function PLAY.slot_of_eid(eid)
	local meta = entity_meta[eid]
	local info = PLAY.roster_of(meta)

	return meta and meta.slot or (info and info.slot) or nil
end

K.companion_tags = {}
K.companion_wanted = {}
K.companion_tag_every = 30

function PLAY.companion_uses_tag(breed_name)
	local breed = require("scripts/settings/breed/breeds")[breed_name]

	return breed ~= nil and rawget(breed, "use_nameplate") == true
end

function PLAY.answer_nothing()
	return nil
end

function PLAY.companion_tag_owner(owner_eid)
	local info = PLAY.roster_of(entity_meta[owner_eid])
	local profile = info and info.profile
	local companion = type(profile) == "table" and rawget(profile, "companion") or nil
	local name = type(companion) == "table" and rawget(companion, "name") or nil
	local unique_id = "replay_companion_owner_" .. tostring(owner_eid)

	return HL.player_stand_in(unique_id, {
		unique_id = function()
			return unique_id
		end,
		account_id = function()
			return info and info.account_id or unique_id
		end,
		name = function()
			return info and info.name or ""
		end,
		profile = function()
			return type(profile) == "table" and profile or nil
		end,
		archetype_name = function()
			return info and info.archetype
		end,
		is_human_controlled = function()
			return not (info and info.is_human == false)
		end,
		peer_id = function()
			local world = mod.rec.world
			local close = world and world.close_up_eid()
			local meta = entity_meta[owner_eid]

			if close == owner_eid or (close == nil and meta and meta.is_viewer) then
				return Network.peer_id()
			end

			return "replay_companion_owner"
		end,
		slot = function()
			return info and info.slot or 1
		end,
		companion_name = function()
			return type(name) == "string" and name or nil
		end,
		is_player_blocked = function()
			return false
		end,
	})
end

K.no_fade_height = 100000
K.camera_cut_frames = 8
K.camera_cut_seconds = 0.3
K.camera_cut = { frames = 0, seconds = 0 }

function PLAY.begin_camera_cut()
	local cut = K.camera_cut

	cut.frames = K.camera_cut_frames
	cut.seconds = K.camera_cut_seconds
end

function PLAY.tick_camera_cut(dt)
	local cut = K.camera_cut

	if cut.frames > 0 then
		cut.frames = cut.frames - 1
	end

	if cut.seconds > 0 then
		cut.seconds = cut.seconds - (dt or 0)
	end
end

function PLAY.camera_cut_wanted()
	local cut = K.camera_cut

	return suppress_active and (cut.frames > 0 or cut.seconds > 0)
end

function PLAY.refresh_own_camera()
	local unit = PLAY.local_unit

	if not unit or not Unit.alive(unit) then
		return false
	end

	local first_person = ScriptUnit.has_extension(unit, "first_person_system")
	local camera = ScriptUnit.has_extension(unit, "camera_system")

	if not first_person or not camera then
		return false
	end

	first_person._show_1p_equipment, first_person._wants_1p_camera = first_person:_update_first_person_mode(Managers.time:time("gameplay"))
	camera:_evaluate_camera_tree()

	return true
end

function PLAY.refresh_camera_tree(unit)
	if K.clock_scale >= 1 or not unit or not Unit.alive(unit) then
		return false
	end

	local camera = ScriptUnit.has_extension(unit, "camera_system")
	local evaluate = camera and camera._evaluate_camera_tree

	if type(evaluate) ~= "function" then
		return false
	end

	evaluate(camera)

	return true
end

function PLAY.in_replay_world()
	if suppress_active then
		return true
	end

	if PLAY.state ~= "loading" then
		return false
	end

	local wanted = PLAY.meta and PLAY.meta.mission and PLAY.meta.mission.mission_name

	return wanted ~= nil and PLAY.loaded_mission_name() == wanted
end

function PLAY.update_companion_tags()
	local hud = Managers.ui and Managers.ui:get_hud() or nil

	if K.companion_tag_hud ~= hud then
		K.companion_tag_hud = hud

		for unit in pairs(K.companion_tags) do
			K.companion_tags[unit] = nil
		end
	end

	if not hud then
		return
	end

	local wanted = K.companion_wanted

	for unit in pairs(wanted) do
		wanted[unit] = nil
	end

	for eid, puppet in pairs(P.puppets) do
		local unit = puppet.etype == ETYPE.COMPANION and puppet.unit or nil

		if unit and puppet.visible ~= false and Unit.alive(unit) and PLAY.companion_uses_tag(puppet.breed_name) then
			wanted[unit] = puppet.owner_eid
		end
	end

	for unit, tag in pairs(K.companion_tags) do
		local kept = PLAY.marker_by_id(tag.id) == tag.marker

		if wanted[unit] ~= tag.owner or not kept then
			K.companion_tags[unit] = nil

			if kept then
				Managers.event:trigger("remove_world_marker", tag.id)
			end
		end
	end

	for unit, owner in pairs(wanted) do
		if not K.companion_tags[unit] then
			local tag = { owner = owner }

			Managers.event:trigger("add_world_marker_position", "nameplate_companion", PLAY.companion_tag_position(unit), function(id)
				tag.id = id
			end, PLAY.companion_tag_owner(owner))

			tag.marker = tag.id and PLAY.marker_by_id(tag.id) or nil

			if tag.marker then
				K.companion_tags[unit] = tag

				PLAY.move_companion_tag(unit, tag)
			end
		end
	end
end

function PLAY.companion_tag_position(unit, marker)
	local template = marker and marker.template
	local node_name = template and template.unit_node
	local node = 1

	if node_name and Unit.has_node(unit, node_name) then
		node = Unit.node(unit, node_name)
	end

	return Unit.world_position(unit, node)
end

function PLAY.move_companion_tag(unit, tag)
	local marker = tag.marker
	local box = marker and marker.world_position

	if not box or not Unit.alive(unit) then
		return false
	end

	box:store(PLAY.companion_tag_position(unit, marker))

	return true
end

function PLAY.move_companion_tags()
	for unit, tag in pairs(K.companion_tags) do
		PLAY.move_companion_tag(unit, tag)
	end
end

function PLAY.clear_companion_tags()
	local same_hud = K.companion_tag_hud == Managers.ui:get_hud()

	for unit, tag in pairs(K.companion_tags) do
		K.companion_tags[unit] = nil

		if same_hud then
			Managers.event.trigger(Managers.event, "remove_world_marker", tag.id)
		end
	end
end

local function teardown_playback_scene()
	PLAY.freeze_world(false)
	PLAY.clear_local_outline()
	PLAY.clear_companion_tags()
	PLAY.clear_player_links()
	PLAY.clear_body_fades()
	PLAY.clear_carried()
	clear_playback_scene()
	PLAY.clear_chat(0)
	PLAY.forget_deliveries()

	K.prompt_proxy, K.prompt_proxy_parent, K.prompt_proxy_owner = nil, nil, nil

	if SP then
		SP.teardown()
	end

	PLAY.rewield_local()

	local fx_world = P.world

	P.clear()
	PLAY.retire_fx_pins(fx_world)

	if HL then
		PLAY.retire_icon_claims(fx_world)
	end

	PLAY.retire_item_pins()
	PLAY.release_recorded_sound_banks()
	mod.rec.voice.end_playback()

	local world = mod.rec.world

	if world then
		world.teardown()
	end
end

local function apply_frames_until(target_tick)
	local reader = PLAY.reader

	if not reader then
		return
	end

	local guard = 0

	while PLAY.tick < target_tick do
		local tick, is_key, w, frame_end = R.next_frame(reader)

		if not tick then
			PLAY.at_end = true

			if not PLAY.end_notified then
				PLAY.end_notified = true

				mod:notify(mod:localize("replay_end_reached"))
			end

			return
		end

		P.tick = tick
		PLAY.frame_key_tick = is_key and tick or nil

		if not R.dispatch(reader, w, frame_end, sink) then
			if not PLAY.undecodable_logged then
				PLAY.undecodable_logged = true

				trace(string.format("tick %d contains a message this build cannot read; the rest of that frame is skipped", tick))
			end
		end

		PLAY.flush_anim_events()

		if is_key then
			PLAY.drop_unrestated_buffs(tick)
		end

		PLAY.frame_key_tick = nil

		PLAY.tick = tick
		guard = guard + 1

		if guard > 20000 then
			return
		end
	end
end

local function seek_to(seconds)
	local reader = PLAY.reader

	if not reader then
		return
	end

	if seconds < (PLAY.window_from or 0) then
		seconds = PLAY.window_from or 0
	end

	local target_tick = math.floor(seconds / PLAY.tick_period)
	local key = R.keyframe_before(reader, target_tick)

	K.seek_hush = true
	PLAY.seek_serial = PLAY.seek_serial + 1

	mod.rec.voice.hush()

	clear_playback_scene()
	PLAY.clear_objective_popups()

	PLAY.pov = nil
	PLAY.at_end = false
	K.objective_jumped = true

	if key then
		R.seek_offset(reader, key.offset)
		PLAY.tick = key.tick - 1
	else
		R.seek_offset(reader, reader.stream_offset)
		PLAY.tick = -1
	end

	P.tick = PLAY.tick

	K.coherency_reset = true

	for _, meta in pairs(entity_meta) do
		meta.coherency_eids = nil
		meta.pose = nil
		meta.state_tick = nil
		meta.state_time = nil
		meta.own_posed = nil
		meta.last_anim = nil
	end

	PLAY.forget_weapon_values()

	local LS = mod.rec.levelstate
	local world = mod.rec.world

	if LS then
		LS.begin_catch_up()
		PLAY.fire_skipped_flows(LS, PLAY.tick)

		if key then
			PLAY.restore_source_dressing(LS, key.tick)
		end
	end

	if world then
		world.begin_music_catch_up()
	end

	PLAY.silent = true

	apply_frames_until(target_tick)

	PLAY.silent = false

	if LS then
		LS.end_catch_up()
	end

	if world then
		world.end_music_catch_up()
	end

	PLAY.time = target_tick * PLAY.tick_period
	PLAY.drive_offset = 0

	P.retire_unconfirmed(entity_meta)

	if SP then
		SP.reap(P.get)
	end

	PLAY.restore_own_pose()
	PLAY.replay_states(true)
	PLAY.age_bodies()
	PLAY.settle_kept_bodies()
	PLAY.reassert_body_stance()
	PLAY.restore_first_person_moves()

	if LS then
		LS.restore(PLAY.tick)
		PLAY.restore_running_fx(PLAY.tick)
		PLAY.restore_tags(PLAY.tick)
	end

	PLAY.restore_chat(PLAY.tick)

	K.loop_view_eid = PLAY.pov_mode ~= "free" and PLAY.view_eid() or nil

	PLAY.restore_running_sounds(PLAY.tick)

	K.seek_hush = false
	PLAY.was_fast = nil
	PLAY.resync_in = nil
end

K.fx_restore_msgs = {
	"on_particle",
	"on_particle_link",
	"on_particle_link_pose",
	"on_particle_piece",
	"on_particle_move",
	"on_particle_var",
	"on_particle_material",
	"on_particle_surface",
}

function PLAY.fx_restore_sink(wanted)
	local filter = setmetatable({ tick = 0 }, { __index = function()
		return mod.rec.levelstate.noop
	end })

	for i = 1, #K.fx_restore_msgs do
		local name = K.fx_restore_msgs[i]

		filter[name] = function(self, pid, ...)
			local born = wanted[pid]

			if born and self.tick >= born then
				return sink[name](sink, pid, ...)
			end
		end
	end

	return filter
end

function PLAY.read_frames(reader, frames, target_tick, filter)
	local cursor = R.cursor(reader, 0)
	local skip = R.unheard(cursor, filter)

	for i = 1, #frames do
		cursor.pos = frames[i]

		local tick, _, w, frame_end = R.next_frame(cursor)

		if tick and tick <= target_tick then
			filter.tick = tick

			R.dispatch(cursor, w, frame_end, filter, skip)
		end
	end
end

function PLAY.restore_running_fx(target_tick)
	local LS = mod.rec.levelstate
	local reader = PLAY.reader

	if not LS or not LS.index or not reader or PLAY.silent then
		return 0
	end

	local frames, wanted, count = LS.fx_running(target_tick)

	if count == 0 then
		return 0
	end

	local filter = PLAY.fx_restore_sink(wanted)
	PLAY.read_frames(reader, frames, target_tick, filter)

	return count
end

function PLAY.restore_running_sounds(target_tick)
	local LS = mod.rec.levelstate
	local reader = PLAY.reader

	if not LS or not LS.index or not reader or PLAY.silent then
		return 0
	end

	local frames, wanted = LS.sounds_running(target_tick)

	if #frames == 0 then
		return 0
	end

	local restored = 0
	local filter = setmetatable({ tick = 0 }, { __index = function()
		return LS.noop
	end })

	function filter.on_sound(self, name, flags, eid, x, y, z, playing_id, source_key)
		local _, key = PLAY.sound_key(name, eid, source_key, x, y, z)

		if wanted[key] == self.tick then
			wanted[key] = nil
			restored = restored + 1

			sink:on_sound(name, flags, eid, x, y, z, playing_id, source_key)
		end
	end

	PLAY.read_frames(reader, frames, target_tick, filter)

	return restored
end

function PLAY.restore_screen_fx(target_tick)
	local LS = mod.rec.levelstate
	local reader = PLAY.reader

	if not LS or not LS.index or not reader or PLAY.silent then
		return 0
	end

	local frames, wanted, count = LS.fx_running(target_tick)

	if count == 0 then
		return 0
	end

	local screen = {}
	local restored = 0
	local filter = setmetatable({ tick = 0 }, { __index = function()
		return LS.noop
	end })

	function filter.on_particle(self, pid, name, ...)
		local born = wanted[pid]

		if born and self.tick >= born and particle_map[pid] == nil and type(name) == "string" and string.find(name, "/screenspace/", 1, true) then
			screen[pid] = true
			restored = restored + 1

			return sink:on_particle(pid, name, ...)
		end
	end

	for i = 1, #K.fx_restore_msgs do
		local msg = K.fx_restore_msgs[i]

		if msg ~= "on_particle" then
			filter[msg] = function(self, pid, ...)
				if screen[pid] and self.tick >= wanted[pid] then
					return sink[msg](sink, pid, ...)
				end
			end
		end
	end

	PLAY.read_frames(reader, frames, target_tick, filter)

	return restored
end

function PLAY.tag_target_present(eid)
	local puppet = P.puppets[eid]
	local meta = entity_meta[eid]
	local unit = puppet and puppet.unit

	return unit ~= nil and Unit.alive(unit) and puppet.visible ~= false and meta ~= nil and not meta.killed and meta.fx_x ~= nil
end

function PLAY.restore_tags(target_tick)
	local LS = mod.rec.levelstate

	if not LS or not LS.index or PLAY.silent then
		return 0
	end

	local running = LS.tags_running(target_tick)
	local restored = 0

	for i = 1, #running do
		local span = running[i]
		local eid = span.target
		local template = PLAY.tag_template(span.template)

		if template and (not eid or PLAY.tag_target_present(eid)) then
			local outline = eid and template.target_unit_outline

			if type(outline) == "string" and not K.live_outlines[outline] then
				P.set_named_outline(eid, outline, true)
			end

			sink:on_tag(span.id, true, span.template, span.tagger, eid, span.x, span.y, span.z, (target_tick - span.born) * PLAY.tick_period)

			restored = restored + 1
		end
	end

	return restored
end

function PLAY.skip_recorded_intro()
	local tick = PLAY.intro_end_tick or 0

	if tick <= 0 or PLAY.state ~= "playing" or not PLAY.reader then
		return false
	end

	seek_to(tick * PLAY.tick_period)

	return true
end

PLAY.intro_wait_recorders = { ["1.99.15"] = true, ["1.99.16"] = true, ["0.1.0"] = true }

function PLAY.recorded_without_start_state(meta)
	return type(meta) == "table" and meta.start_snapshot ~= true and PLAY.intro_wait_recorders[tostring(meta.mod_version)] == true
end

function PLAY.announce_intro_played()
	local system = Managers.state.extension:system("cinematic_scene_system")
	local cinematics = system and rawget(system, "_cinematics")

	if type(cinematics) ~= "table" or not cinematics.intro_abc then
		return false
	end

	system:_store_intro_units()

	local origin_id, destination_id = system:intro_played_unit_ids()

	system:rpc_cinematic_intro_played(nil, origin_id, destination_id)

	return true
end

function PLAY.begin_level_state()
	PLAY.announce_intro_played()

	local LS = mod.rec.levelstate

	if not (LS and LS.index and PLAY.recorded_without_start_state(PLAY.meta)) then
		return 0
	end

	LS.build_until(math.huge)

	local earliest = LS.earliest_tick()

	if earliest and earliest * PLAY.tick_period < 1 then
		return 0
	end

	return LS.infer_start_states(math.max(PLAY.tick, 0))
end

function PLAY.loaded_mission_name()
	return Managers.state.mission:mission_name()
end

function PLAY.on_gameplay_enter()
	PLAY.seal(false)

	if PLAY.state == "idle" then
		PLAY.left_body = nil
		PLAY.set_replay_hooks(false)
	end

	if PLAY.state ~= "loading" then
		return
	end

	local loaded = PLAY.loaded_mission_name()
	local wanted = PLAY.meta and PLAY.meta.mission and PLAY.meta.mission.mission_name

	if loaded ~= wanted then
		trace("gameplay enter ignored, the level is " .. tostring(loaded) .. " and the recording's is " .. tostring(wanted))

		return
	end

	D.reset()

	PLAY.install_suppression()
	PLAY.install_end_condition_hooks()
	begin_suppression()

	local world = Managers.world:world("level_world")

	if not world then
		PLAY.stop("no_world")

		return
	end

	wwise_world = Managers.world:wwise_world(world)

	K.body_fades = {}
	P.init(world)

	mod.rec.world.begin_level_objects(not PLAY.same_build(PLAY.meta) and R.level_objects(PLAY.reader) or nil)

	PLAY.reader.level_remap = mod.rec.world.level_remap
	PLAY.reader.ending_tick = R.ending_tick(PLAY.reader)

	mod.rec.levelstate.enter_level()

	PLAY.load_recorded_sound_banks()
	mod.rec.voice.begin_playback(PLAY.meta)

	PLAY.state = "playing"
	PLAY.level_state_begun = nil
	PLAY.time = 0
	PLAY.wanted_time = nil
	PLAY.tick = -1
	PLAY.at_end = false
	PLAY.end_notified = false
	PLAY.paused = false
	PLAY.local_unit = nil
	PLAY.frames_applied = 0
	K.coherency_reset = true
	PLAY.level_anim_misses = 0
	K.flows_fired = {}
	K.shown_shields = {}

	R.seek_offset(PLAY.reader, PLAY.reader.stream_offset)

	PLAY.viewport_world = nil
	PLAY.viewport_world_name = nil
	PLAY.viewport_notice = nil
	PLAY.hidden_pov_eid = nil
	PLAY.watched_body_eid = nil
	PLAY.drive_alpha = 0
	PLAY.view_forward_held = false
	PLAY.view_back_held = false
	K.mouse_index = {}
	PLAY.pending_wield = nil
	PLAY.drive_velocity_unit = nil
	PLAY.drive_body_unit = nil
	PLAY.drive_body_yaw = nil
	K.body_yaw_previous = nil
	PLAY.drive_position_warned = nil
	PLAY.drive_had_position = nil
	PLAY.drive_held_x, PLAY.drive_held_y, PLAY.drive_held_z = nil, nil, nil
	PLAY.drive_offset = 0
	PLAY.third_person = nil
	K.camera_nodes_known = {}
	PLAY.dog_eid = nil
	K.dog_hidden = nil
	K.dog_owner = nil
	K.dog_names = {}
	K.free_cam_return_dog = nil
	K.cam_zoom = 1
	K.zoom_held = {}
	PLAY.reset_view_style()
	PLAY.free_cam = false
	PLAY.fp_move_scale = nil
	PLAY.boss_eids = {}
	PLAY.simple_anim_at = setmetatable({}, { __mode = "k" })
	PLAY.was_fast = nil
	PLAY.resync_in = nil
	PLAY.boss_bars_shown = nil
	PLAY.free_cam_speed = nil
	K.free_cam_lift.up = nil
	K.free_cam_lift.down = nil
	PLAY.intro_skip_pending = (PLAY.intro_end_tick or 0) > 0
	PLAY.undecodable_logged = nil

	SND.names = {}
	SND.loop_names = {}
	SND.stop_names = {}
	SND.to_husk = {}
	SND.to_plain = {}
	SND.src_switch = {}
	SND.src_param = {}
	SND.dressed_n = 0
	SND.live_source = {}
	SND.source_owner = {}

	PLAY.watch_listener()
	PLAY.redress_for_view()
end

K.pickup_sweep_interval = 30

function PLAY.sweep_real_pickups()
	if not suppress_active then
		return
	end

	local due = (PLAY.frames_applied or 0) % K.pickup_sweep_interval

	if due ~= 0 then
		return
	end

	local system = Managers.state.extension:system("pickup_system")
	local spawned = system and rawget(system, "_spawned_pickups")
	local n = spawned and #spawned or 0

	if n == 0 then
		return
	end

	local hidden = K.hidden_pickups

	for i = 1, n do
		local unit = spawned[i]

		if unit and not hidden[unit] then
			hidden[unit] = true

			if Unit.alive(unit) then
				Unit.set_unit_visibility(unit, false, true)

				K.swept_pickups[unit] = true
			end
		end
	end
end

function PLAY.sweep_real_minions()
	local spawn_manager = Managers.state and Managers.state.minion_spawn

	if not spawn_manager then
		return
	end

	if spawn_manager:num_spawned_minions() <= 0 then
		return
	end

	spawn_manager.despawn_all_minions(spawn_manager)
end

K.free_cam_rotation_speed = 0.003

K.free_cam_keys = {
	forward = "keyboard_move_forward",
	back = "keyboard_move_backward",
	left = "keyboard_move_left",
	right = "keyboard_move_right",
	fast = "sprinting",
	slow = "crouching",
}

K.free_cam_lift = {}

function PLAY.set_free_cam_lift(direction, held)
	K.free_cam_lift[direction] = held and true or nil
end

function PLAY.free_cam_lift_axis()
	local lift = K.free_cam_lift

	return (lift.up and 1 or 0) - (lift.down and 1 or 0)
end

function PLAY.read_binding(service, action)
	local rule = service._actions[action]

	if rule.filter then
		return rule.eval_func(rule.eval_obj, rule.eval_param)
	end

	local combine = CLASS.InputService.ACTION_TYPES[rule.type].combine_func
	local out = rule.default_func()

	for _, read in ipairs(rule.callbacks) do
		out = combine(out, read())
	end

	return out
end

function PLAY.key_down(action)
	local input = Managers.input
	local service = input and input:get_input_service("Ingame")

	if not service then
		return 0
	end

	local value = PLAY.read_binding(service, action)

	if (value == true or (type(value) == "number" and value > 0.5)) then
		return 1
	end

	return 0
end

function PLAY.cursor_shown()
	local bar = mod.rec.bar

	return bar ~= nil and bar.cursor_on() == true
end

function PLAY.free_cam_frozen()
	local ui = Managers.ui

	if PLAY.cursor_shown() then
		return true
	end

	return ui ~= nil and PLAY.ui_busy(ui)
end

function PLAY.free_cam_step_speed(frozen)
	local speed = PLAY.free_cam_speed or 8
	local fast = PLAY.key_down(K.free_cam_keys.fast) == 1
	local wheel = 0

	if fast and not frozen then
		wheel = Vector3.y(Mouse.axis(Mouse.axis_index("wheel")))
	end

	if wheel ~= 0 then
		speed = speed * (wheel > 0 and 1.4 or 0.71)

		if speed < 0.25 then
			speed = 0.25
		elseif speed > 120 then
			speed = 120
		end

		PLAY.free_cam_speed = speed
	end

	if fast then
		speed = speed * 4
	end

	if PLAY.key_down(K.free_cam_keys.slow) == 1 then
		speed = speed * 0.25
	end

	return speed * (K.free_cam_scale or 1)
end

function PLAY.drive_free_cam(dt)
	local world = PLAY.viewport_world

	if not world or not SU.camera then
		return
	end

	local viewport = SU.world.global_free_flight_viewport(world)

	if not viewport then
		return
	end

	local cam = SU.viewport.camera(viewport)
	local pose = Camera.local_pose(cam)
	local translation = Matrix4x4.translation(pose)
	local frozen = PLAY.free_cam_frozen()
	local look = Mouse.axis(0)

	if frozen or (mod.rec.menu and mod.rec.menu.state.open) then
		look = Vector3(0, 0, 0)
	end

	PLAY.apply_cam_zoom(cam, K.cam_zoom)
	Matrix4x4.set_translation(pose, Vector3(0, 0, 0))

	local turn = K.free_cam_rotation_speed / K.cam_zoom
	local yaw = Quaternion(Vector3(0, 0, 1), -Vector3.x(look) * turn)
	local pitch = Quaternion(Matrix4x4.x(pose), -Vector3.y(look) * turn)

	pose = Matrix4x4.multiply(pose, Matrix4x4.from_quaternion(Quaternion.multiply(yaw, pitch)))

	local keys = K.free_cam_keys
	local move_x = frozen and 0 or PLAY.key_down(keys.right) - PLAY.key_down(keys.left)
	local move_y = frozen and 0 or PLAY.key_down(keys.forward) - PLAY.key_down(keys.back)
	local move_z = frozen and 0 or PLAY.free_cam_lift_axis()
	local speed = PLAY.free_cam_step_speed(frozen)

	if move_x ~= 0 or move_y ~= 0 then
		translation = Vector3.add(translation,
			Matrix4x4.transform(pose, Vector3(move_x, move_y, 0) * speed * dt))
	end

	if move_z ~= 0 then
		translation = Vector3.add(translation, Vector3(0, 0, move_z * speed * dt))
	end

	Matrix4x4.set_translation(pose, translation)
	SU.camera.set_local_pose(cam, pose)

	local rotation = Matrix4x4.rotation(pose)

	if PLAY.terrain_observer then
		TerrainDecoration.move_observer(world, PLAY.terrain_observer, translation)
	end

	if PLAY.scatter_observer then
		ScatterSystem.move_observer(World.scatter_system(world), PLAY.scatter_observer, translation, rotation)
	end

	local ww = Managers.world:wwise_world(world)

	if ww then
		WwiseWorld.set_listener(ww, 0, pose)
	end
end

function PLAY.followable_eids(out)
	for i = #out, 1, -1 do
		out[i] = nil
	end

	local rows = PLAY.hud_rows()

	for i = 1, #rows do
		local r = rows[i]
		local eid = r.eid

		if eid and not r.is_viewer and P.unit_of(eid) then
			out[#out + 1] = eid
		end
	end

	return out
end

K.companion_glyph = "\238\129\145"

function PLAY.class_icon(eid)
	local info

	if PLAY.is_dog(eid) then
		return K.companion_glyph
	end

	if eid == 0 then
		info = PLAY.local_roster_entry()
	else
		info = PLAY.roster_of(entity_meta[eid])
	end

	local archetype = info and info.archetype

	if type(archetype) ~= "string" then
		return nil
	end

	local UISettings = require("scripts/settings/ui/ui_settings")

	return UISettings.archetype_font_icon[archetype]
end

function PLAY.follow_name(eid)
	local meta = entity_meta[eid]

	return (meta and meta.player_name) or mod:localize("player_fallback", tostring(meta and meta.slot or "?"))
end

K.third_person_settle = 3

function PLAY.watched_view_is_third_person()
	local unit = SP and PLAY.follow_eid and SP.target_eid == PLAY.follow_eid and SP.wanted_unit or nil

	if not unit or not Unit.alive(unit) or SP.in_first_person(unit) then
		K.third_person_frames = 0

		return false
	end

	K.third_person_frames = (K.third_person_frames or 0) + 1

	return K.third_person_frames >= K.third_person_settle
end

function PLAY.update_watched_body()
	if PLAY.pov_mode == "follow" and PLAY.follow_eid and not PLAY.watched_view_is_third_person() then
		PLAY.hide_watched_body(PLAY.follow_eid)
	else
		PLAY.show_watched_body()
	end
end

function PLAY.hide_watched_body(eid)
	if PLAY.watched_body_eid and PLAY.watched_body_eid ~= eid then
		PLAY.show_watched_body()
	end

	if not eid then
		return
	end

	if P.set_visible(eid, false) then
		PLAY.watched_body_eid = eid
	end
end

function PLAY.show_watched_body()
	local eid = PLAY.watched_body_eid

	if not eid then
		return
	end

	PLAY.watched_body_eid = nil

	P.set_visible(eid, true)
end

function PLAY.drive_follow_cam()
	local eid = PLAY.follow_eid

	if not eid then
		return
	end

	if not P.get(eid) then
		PLAY.leave_gone_follow()

		return
	end

	local world = PLAY.viewport_world

	if not world or not SU.camera then
		return
	end

	local x, y, z = P.interpolated_position(eid, PLAY.alpha or 0)

	if not x then
		return
	end

	local dx, dy, dz, height = P.look_direction(eid)

	if not dx then
		return
	end

	local viewport = SU.world.global_free_flight_viewport(world)

	if not viewport then
		return
	end

	local cam = SU.viewport.camera(viewport)

	PLAY.apply_cam_zoom(cam, 1)
	PLAY.place_spectator_camera(world, cam, Vector3(x, y, z + height), Quaternion.look(Vector3(dx, dy, dz), Vector3.up()))
end

function PLAY.place_spectator_camera(world, cam, position, rotation)
	local pose = Matrix4x4.from_quaternion_position(rotation, position)

	SU.camera.set_local_pose(cam, pose)

	if PLAY.terrain_observer then
		TerrainDecoration.move_observer(world, PLAY.terrain_observer, position)
	end

	if PLAY.scatter_observer then
		ScatterSystem.move_observer(World.scatter_system(world), PLAY.scatter_observer, position, rotation)
	end

	local ww = Managers.world:wwise_world(world)

	if ww then
		WwiseWorld.set_listener(ww, 0, pose)
	end
end

function PLAY.apply_cam_zoom(cam, zoom)
	local base = K.cam_base_fov

	if not base then
		base = math.rad(Application.user_setting("render_settings", "vertical_fov") or GameParameters.vertical_fov)
		K.cam_base_fov = base
	end

	local fov = base

	if zoom ~= 1 then
		fov = 2 * math.atan(math.tan(base / 2) / zoom)
	end

	if K.cam_fov ~= fov then
		K.cam_fov = fov

		Camera.set_vertical_fov(cam, fov)
	end
end

function PLAY.seed_free_cam(viewport, world)
	local pov = PLAY.pov
	local start = K.free_cam_start
	local cam = SU.viewport.camera(viewport)
	local position, rotation

	if start then
		position = Vector3(start.x, start.y, start.z)
		rotation = Quaternion.from_yaw_pitch_roll(start.yaw, start.pitch, 0)
	elseif pov and pov.x then
		position = Vector3(pov.x, pov.y, pov.z)
		rotation = Quaternion.from_yaw_pitch_roll(pov.yaw, pov.pitch, 0)
	else
		local unit = PLAY.local_unit

		if unit and Unit.alive(unit) then
			position = Unit.world_position(unit, 1) + Vector3(0, 0, 1.6)
			rotation = Unit.world_rotation(unit, 1)
		end
	end

	if not position then
		return false
	end

	SU.camera.set_local_pose(cam, Matrix4x4.from_quaternion_position(rotation, position))

	if rawget(_G, "TerrainDecoration") then
		PLAY.terrain_observer = TerrainDecoration.create_observer(world, position)
	end

	PLAY.scatter_observer = ScatterSystem.make_observer(World.scatter_system(world), position, rotation)

	return true
end

function PLAY.ensure_spectator_viewport()
	if PLAY.free_cam then
		return true
	end

	local function defer(message)
		if PLAY.viewport_notice ~= message then
			PLAY.viewport_notice = message

			trace(message)
		end

		return false
	end

	camera_utils()

	local world = P.world

	if not world then
		return defer("no playback world yet - spectator camera deferred")
	end

	local viewport = SU.world.global_free_flight_viewport(world) or SU.world.create_global_free_flight_viewport(world, "default")

	if not viewport then
		return defer("could not open the spectator viewport in the playback world")
	end

	local world_name = SU.world.name(world) or "level_world"

	PLAY.viewport_world = world
	PLAY.viewport_world_name = world_name
	PLAY.viewport_notice = nil
	PLAY.free_cam = true
	PLAY.free_cam_speed = PLAY.free_cam_speed or 8
	K.cam_base_fov = nil
	K.cam_fov = nil

	local seeded = PLAY.seed_free_cam(viewport, world)

	if not seeded then
		trace("could not place the free camera at the recorded view - it starts at the level origin")
	end

	if HL then
		HL.set_spectator_camera(SU.viewport.camera(viewport))
	end

	return true
end

function PLAY.close_spectator_viewport()
	if HL then
		HL.set_spectator_camera(nil)
	end

	local world = PLAY.viewport_world
	local world_name = PLAY.viewport_world_name

	PLAY.viewport_world = nil
	PLAY.viewport_world_name = nil
	PLAY.free_cam = false

	if world_name and Managers.world and not Managers.world:has_world(world_name) then
		world = nil
	end

	if world then
		if PLAY.terrain_observer then
			TerrainDecoration.destroy_observer(world, PLAY.terrain_observer)
		end

		if PLAY.scatter_observer then
			ScatterSystem.destroy_observer(World.scatter_system(world), PLAY.scatter_observer)
		end
	end

	PLAY.terrain_observer = nil
	PLAY.scatter_observer = nil

	if not world or not SU.world then
		return
	end

	if SU.world.global_free_flight_viewport(world) then
		SU.world.destroy_global_free_flight_viewport(world)
	end
end

function PLAY.resolve_local_unit()
	if PLAY.local_unit and Unit.alive(PLAY.local_unit) then
		return PLAY.local_unit
	end

	local pm = Managers.player

	if not pm or not pm.local_player_safe then
		return nil
	end

	local player = pm:local_player_safe(1)
	local unit = player and player.player_unit

	if unit and Unit.alive(unit) then
		PLAY.local_unit = unit

		return unit
	end

	return nil
end

function PLAY.on_gameplay_exit()
	PLAY.seal(false)
	PLAY.set_clock_scale(1)

	if PLAY.state == "idle" then
		return
	end

	if PLAY.state == "booting" or PLAY.state == "loading" then
		return
	end

	teardown_playback_scene()
	end_suppression()
	PLAY.exit_free_cam()
	PLAY.restore_profile()

	if HL then
		HL.restore_hud()
	end

	PLAY.state = "idle"
	PLAY.local_unit = nil

	PLAY.unwatch_listener()

	wwise_world = nil

	if PLAY.reader then
		R.close(PLAY.reader)

		PLAY.reader = nil
	end

	if mod.rec.levelstate then
		mod.rec.levelstate.reset()
	end

	mod.rec.world.begin_level_objects(nil)

	forget_boot_world()
end

PLAY.sealed = false
PLAY.seal_left = 0
PLAY.seal_seconds = 10

function PLAY.seal(on)
	PLAY.sealed = on and true or false
	PLAY.seal_left = on and PLAY.seal_seconds or 0
end

function PLAY.stop(reason)
	if PLAY.state == "idle" then
		return
	end

	pending_boot = nil

	local leaving = reason == "command" or reason == "end_of_recording"

	if leaving then
		PLAY.seal(true)
	end

	teardown_playback_scene()
	end_suppression()
	PLAY.exit_free_cam()
	PLAY.restore_profile()

	if HL then
		HL.restore_hud()
	end

	if PLAY.reader then
		R.close(PLAY.reader)

		PLAY.reader = nil
	end

	if mod.rec.levelstate then
		mod.rec.levelstate.reset()
	end

	mod.rec.world.begin_level_objects(nil)

	PLAY.state = "idle"
	PLAY.left_body = leaving and PLAY.local_unit or nil
	PLAY.local_unit = nil

	PLAY.unwatch_listener()

	wwise_world = nil

	forget_boot_world()

	if leaving then
		local next_replay = PLAY.next_replay

		PLAY.next_replay = nil

		if not (next_replay and PLAY.start_next(next_replay)) then
			PLAY.leave_to_origin()
		end

		if HL and HL.drop_all_nameplates then
			HL.drop_all_nameplates()
		end
	end
end

function PLAY.leave_to_origin()
	if PLAY.return_to and PLAY.return_to.psykanium then
		PLAY.go_to_psykanium(PLAY.return_to.challenge)
	elseif PLAY.return_to and PLAY.return_to.main_menu then
		Managers.multiplayer_session:leave("exit_to_main_menu")
	else
		Managers.multiplayer_session:leave("leave_mission_stay_in_party")
	end
end

function PLAY.start_next(next_replay)
	local origin = PLAY.return_to

	PLAY.request(next_replay.path, next_replay.file)

	if PLAY.state ~= "booting" then
		return false
	end

	PLAY.return_to = origin
	pending_boot.switching = true

	return true
end

K.psykanium_modes = { shooting_range = true, training_grounds = true }

function PLAY.current_origin()
	local origin = { psykanium = false, main_menu = mod.in_main_menu == true }

	local game_mode = Managers.state.game_mode

	origin.psykanium = game_mode ~= nil and K.psykanium_modes[game_mode:game_mode_name()] == true

	if origin.psykanium then
		origin.challenge = Managers.state.difficulty:get_challenge()
	end

	return origin
end

function PLAY.go_to_psykanium(challenge)
	local MissionTemplates = require("scripts/settings/mission/mission_templates")
	local Promise = require("scripts/foundation/utilities/promise")
	local mission_name = "tg_shooting_range"
	local template = MissionTemplates[mission_name]
	local mechanism_context = {
		mission_name = mission_name,
		challenge_level = type(challenge) == "number" and challenge or 1,
	}

	Managers.multiplayer_session:reset("Replays back to the Psykanium")
	Managers.multiplayer_session:boot_singleplayer_session()

	Promise.until_true(function()
		local session_boot = Managers.multiplayer_session._session_boot

		return session_boot ~= nil and session_boot.leaving_game_session == true
	end):next(function()
		if Managers.connection:is_host() then
			Managers.connection:reset_seed()
		end

		Managers.mechanism:change_mechanism(template.mechanism_name, mechanism_context)
		Managers.mechanism:trigger_event("all_players_ready")
	end)
end

function PLAY.end_replay()
	if PLAY.state == "idle" then
		return false
	end

	PLAY.stop("command")

	return true
end

K.local_outline_unit = nil
K.local_outline_every = 2
K.local_outline_wait = 0

function PLAY.clear_local_outline()
	local current = K.local_outline_unit

	K.local_outline_unit = nil

	if current and Unit.alive(current) then
		P.outline_unit(current, false)
	end
end

function PLAY.update_local_outline(dt)
	local unit = PLAY.local_unit
	local want = P.outline_enabled and PLAY.state == "playing" and unit ~= nil and Unit.alive(unit)
	local current = K.local_outline_unit

	if current and (not want or current ~= unit) then
		if Unit.alive(current) then
			P.outline_unit(current, false)
		end

		K.local_outline_unit = nil
	end

	if not want then
		return false
	end

	K.local_outline_wait = K.local_outline_wait - (tonumber(dt) or 0)

	if K.local_outline_unit == unit and K.local_outline_wait > 0 then
		return true
	end

	K.local_outline_wait = K.local_outline_every
	K.local_outline_unit = unit

	P.outline_unit(unit, true)

	return true
end

function PLAY.tick_outside_gameplay(dt)
	PLAY.tick_item_pins(dt)
	PLAY.tick_fx_pins()

	if PLAY.state ~= "playing" and K.clock_scale ~= 1 then
		PLAY.set_clock_scale(1)
	end

	if PLAY.sealed then
		PLAY.seal_left = PLAY.seal_left - (tonumber(dt) or 0)

		if PLAY.seal_left <= 0 then
			PLAY.seal(false)
		end
	end

	if PLAY.state == "booting" and pending_boot then
		do_boot()
	end
end

function spectator_camera()
	local world = PLAY.viewport_world

	if not world then
		return nil
	end

	camera_utils()

	local viewport = SU.world.global_free_flight_viewport(world)

	return viewport and SU.viewport.camera(viewport) or nil
end

PLAY.spectator_camera = spectator_camera

function PLAY.pov_push(pov, t, yaw, pitch)
	local rt = pov.rt

	if not rt then
		rt = {}
		pov.rt = rt
		pov.ryaw = {}
		pov.rpitch = {}
		pov.rn = 0
	end

	local n = pov.rn

	if n > 0 and t < rt[n] then
		n = 0
		pov.syaw = nil
	end

	if n > 0 and rt[n] == t then
		pov.ryaw[n], pov.rpitch[n] = yaw, pitch

		return
	end

	if n >= P.ring_size then
		for i = 1, n - 1 do
			rt[i], pov.ryaw[i], pov.rpitch[i] = rt[i + 1], pov.ryaw[i + 1], pov.rpitch[i + 1]
		end
	else
		n = n + 1
	end

	rt[n], pov.ryaw[n], pov.rpitch[n] = t, yaw, pitch
	pov.rn = n
end

function PLAY.pov_eval(pov, td)
	local n = pov.rn

	if not n or n == 0 then
		return pov.yaw, pov.pitch
	end

	local rt = pov.rt

	if td >= rt[n] then
		return pov.ryaw[n], pov.rpitch[n]
	end

	for j = n, 2, -1 do
		local t0 = rt[j - 1]

		if t0 <= td then
			local f = (td - t0) / (rt[j] - t0)

			return PLAY.lerp_angle(pov.ryaw[j - 1], pov.ryaw[j], f), PLAY.lerp_angle(pov.rpitch[j - 1], pov.rpitch[j], f)
		end
	end

	return pov.ryaw[1], pov.rpitch[1]
end

function PLAY.pov_angles(pov, alpha, now)
	local yaw, pitch = PLAY.pov_eval(pov, (P.tick or 0) + alpha - P.render_delay)

	if type(yaw) ~= "number" or type(pitch) ~= "number" then
		return yaw, pitch
	end

	local last = pov.s_at
	local dt = last and now - last or 0

	if not pov.syaw or dt > 0.5 or dt < -0.5 then
		pov.s_at = now
		pov.syaw, pov.spitch = yaw, pitch

		return yaw, pitch
	end

	if dt <= 0 then
		return pov.syaw, pov.spitch
	end

	pov.s_at = now

	local f = 1 - math.exp(-dt / P.yaw_smooth_time)

	pov.syaw = PLAY.lerp_angle(pov.syaw, yaw, f)
	pov.spitch = PLAY.lerp_angle(pov.spitch, pitch, f)

	return pov.syaw, pov.spitch
end

function PLAY.lerp_angle(from, to, alpha)
	if type(to) ~= "number" or to ~= to then
		return to
	end

	if type(from) ~= "number" or from ~= from then
		return to
	end

	local d = to - from

	while d > K.pi do
		d = d - K.two_pi
	end

	while d < -K.pi do
		d = d + K.two_pi
	end

	return from + d * alpha
end

local function player_movement()
	if not SU.movement then
		SU.movement = require("scripts/utilities/player_movement")
	end

	return SU.movement
end

function PLAY.drive_local_player(dt)
	PLAY.drive_velocity_unit = nil
	PLAY.drive_body_unit = nil
	PLAY.drive_body_yaw = nil
	PLAY.drive_yaw = nil
	PLAY.drive_pitch = nil

	if PLAY.state ~= "playing" then
		return
	end

	if type(dt) == "number" and dt == dt then
		PLAY.drive_offset = (PLAY.drive_offset or 0) + dt * PLAY.speed_over_clock()
	end

	local pov = PLAY.pov

	if not pov or not pov.x then
		return
	end

	local unit = PLAY.resolve_local_unit()

	if not unit or not Unit.alive(unit) then
		return
	end

	local movement = player_movement()

	if not movement then
		return
	end

	local elapsed = (PLAY.time or 0) + (PLAY.drive_offset or 0) - (PLAY.tick or 0) * PLAY.tick_period
	local alpha = elapsed / PLAY.tick_period

	if alpha ~= alpha or alpha < 0 then
		alpha = 0
	elseif alpha > 1 then
		alpha = 1
	end

	local x, y, z = P.interpolated_position(pov.eid, alpha)

	if not x then
		if PLAY.drive_had_position and not PLAY.drive_position_warned then
			PLAY.drive_position_warned = true

			trace("your recorded body position stopped arriving - your character is held where it was until it returns")
		end

		PLAY.hold_body(movement, unit)

		return
	end

	PLAY.drive_had_position = true

	if not P.drawn_position(pov.eid) then
		x, y, z = PLAY.carry_on_platforms(x, y, z, (PLAY.tick or 0) + alpha)
	end

	local yaw, pitch = PLAY.view_yaw, PLAY.view_pitch

	if yaw == nil or pitch == nil then
		yaw, pitch = PLAY.pov_angles(pov, alpha, (PLAY.time or 0) + (PLAY.drive_offset or 0))
	end

	if x ~= x or y ~= y or z ~= z or yaw ~= yaw or pitch ~= pitch then
		return
	end

	PLAY.drive_yaw = yaw
	PLAY.drive_pitch = pitch

	movement.teleport_fixed_update(unit, Vector3(x, y, z), Quaternion.from_yaw_pitch_roll(yaw, pitch, 0))
	PLAY.step_off_platform(unit)

	PLAY.drive_held_x, PLAY.drive_held_y, PLAY.drive_held_z = x, y, z
	PLAY.drive_body_unit = unit
	PLAY.drive_body_yaw = P.interpolated_yaw(pov.eid, alpha)

	PLAY.apply_camera_height(unit, pov.eid)
	PLAY.mirror_wield(unit)
	PLAY.note_recorded_velocity(unit)
	PLAY.drive_alpha = alpha
end

function PLAY.update_drawn_view(alpha)
	PLAY.view_yaw = nil
	PLAY.view_pitch = nil

	local pov = PLAY.pov

	if not pov or not pov.x then
		return false
	end

	local yaw, pitch = PLAY.pov_angles(pov, alpha, PLAY.time or 0)

	if type(yaw) ~= "number" or type(pitch) ~= "number" or yaw ~= yaw or pitch ~= pitch then
		return false
	end

	PLAY.view_yaw = yaw
	PLAY.view_pitch = pitch

	local unit = PLAY.local_unit

	if not unit or unit ~= PLAY.drive_body_unit then
		return false
	end

	local player = local_player_safe()

	if not player or not player.set_orientation then
		return false
	end

	player:set_orientation(yaw, pitch, 0)

	return true
end

function PLAY.drawn_eid(unit)
	if unit == PLAY.drive_body_unit then
		local pov = PLAY.pov

		return pov and pov.eid or nil
	end

	return SP and SP.driven_eid(unit) or nil
end

function PLAY.hold_body(movement, unit)
	local x, y, z = PLAY.drive_held_x, PLAY.drive_held_y, PLAY.drive_held_z

	if not x then
		local position = Unit.world_position(unit, 1)

		if SP and not SP.within_bounds(position.x, position.y, position.z) then
			return false
		end

		x, y, z = position.x, position.y, position.z
		PLAY.drive_held_x, PLAY.drive_held_y, PLAY.drive_held_z = x, y, z
	end

	movement.teleport_fixed_update(unit, Vector3(x, y, z), Quaternion.from_yaw_pitch_roll(PLAY.drive_yaw or 0, PLAY.drive_pitch or 0, 0))

	return true
end

function PLAY.hold_drawn_position(extension, unit)
	if PLAY.state ~= "playing" or not unit or K.applied_links[unit] then
		return false
	end

	local eid = PLAY.drawn_eid(unit)

	if not eid then
		return false
	end

	local x, y, z = P.drawn_position(eid)

	if not x or x ~= x or y ~= y or z ~= z then
		return false
	end

	local shift = PLAY.platform_shift(extension)
	local position = shift and Vector3(x - shift.x, y - shift.y, z - shift.z) or Vector3(x, y, z)

	extension._old_position:store(position)
	extension._latest_simulated_position:store(position)

	return true
end

function PLAY.platform_shift(extension)
	local parent = extension._locomotion_component.parent_unit
	local platform = parent and ScriptUnit.has_extension(parent, "moveable_platform_system")

	return platform and platform:movement_since_last_fixed_update() or nil
end

function PLAY.character_actions()
	local names = K.character_actions

	if names then
		return names
	end

	names = {}

	local settings = require("scripts/managers/player/player_game_states/input_handler_settings")
	local groups = { settings.actions, settings.ephemeral_actions, settings.ui_interaction_actions }

	for i = 1, #groups do
		local group = groups[i]

		for j = 1, #group do
			names[#names + 1] = group[j]
		end
	end

	K.character_actions = names

	return names
end

function PLAY.neutral_input(cache, lookup, index)
	local names = PLAY.character_actions()

	for i = 1, #names do
		local action_index = lookup[names[i]]
		local slot = action_index and cache[action_index]

		if slot then
			slot[index] = type(slot[index]) == "number" and 0 or false
		end
	end
end

function PLAY.hold_recorded_orientation(handler, cache, index)
	local yaw = PLAY.drive_yaw
	local pitch = PLAY.drive_pitch

	if yaw == nil or pitch == nil then
		return
	end

	local yaw_index = handler._yaw_index
	local pitch_index = handler._pitch_index
	local roll_index = handler._roll_index

	if not yaw_index or not pitch_index then
		return
	end

	local yaw_slot = cache[yaw_index]
	local pitch_slot = cache[pitch_index]

	if not yaw_slot or not pitch_slot then
		return
	end

	yaw_slot[index] = yaw
	pitch_slot[index] = pitch

	local roll_slot = roll_index and cache[roll_index]

	if roll_slot then
		roll_slot[index] = 0
	end
end

function PLAY.note_recorded_velocity(unit)
	local pov = PLAY.pov

	if not pov then
		return
	end

	if PLAY.recorded_third_person() then
		PLAY.drive_vx = 0
		PLAY.drive_vy = 0
		PLAY.drive_vz = 0

		return
	end

	local dx, dy, dz = P.tick_delta(pov.eid)

	if not dx or not dy or not dz then
		return
	end

	local period = PLAY.tick_period

	if not period or period <= 0 then
		return
	end

	local scale = PLAY.speed_over_clock() / period

	dx, dy, dz = dx * scale, dy * scale, dz * scale

	if dx ~= dx or dy ~= dy or dz ~= dz then
		return
	end

	PLAY.drive_velocity_unit = unit
	PLAY.drive_vx = dx
	PLAY.drive_vy = dy
	PLAY.drive_vz = dz
end

K.body_velocity = setmetatable({}, { __mode = "k" })

function PLAY.apply_recorded_body_yaw(extension, unit)
	if PLAY.state ~= "playing" or not unit or unit ~= PLAY.drive_body_unit then
		return
	end

	local yaw = PLAY.drive_body_yaw

	if type(yaw) ~= "number" or yaw ~= yaw then
		return
	end

	if K.applied_links[unit] then
		K.body_yaw_previous = nil

		return
	end

	local previous = K.body_yaw_previous

	local up = Vector3.up()
	local rotation = Quaternion.axis_angle(up, yaw)
	local old = type(previous) == "number" and Quaternion.axis_angle(up, previous) or rotation

	extension._locomotion_component.rotation = rotation
	extension._old_rotation:store(old)
	extension._latest_simulated_rotation:store(rotation)

	K.body_yaw_previous = yaw
end

function PLAY.note_body_velocity(unit, eid)
	if not unit then
		return
	end

	local dx, dy, dz = P.tick_delta(eid)
	local period = PLAY.tick_period

	if not dx or not dy or not dz or not period or period <= 0 then
		K.body_velocity[unit] = nil

		return
	end

	local scale = PLAY.speed_over_clock() / period

	dx, dy, dz = dx * scale, dy * scale, dz * scale

	if dx ~= dx or dy ~= dy or dz ~= dz then
		K.body_velocity[unit] = nil

		return
	end

	local held = K.body_velocity[unit]

	if not held then
		held = {}
		K.body_velocity[unit] = held
	end

	held[1], held[2], held[3] = dx, dy, dz
end

function PLAY.apply_recorded_velocity(extension, unit)
	if PLAY.state ~= "playing" then
		return
	end

	local vx, vy, vz

	if unit == PLAY.drive_velocity_unit then
		vx, vy, vz = PLAY.drive_vx, PLAY.drive_vy, PLAY.drive_vz
	else
		local held = K.body_velocity[unit]

		if not held then
			return
		end

		vx, vy, vz = held[1], held[2], held[3]
	end

	local component = extension._locomotion_component

	if not component then
		return
	end

	local current = component.velocity_current

	component.velocity_current = Vector3(vx, vy, current and current.z or vz)
end

function PLAY.rewield_local()
	local unit = PLAY.local_unit

	if not unit or not Unit.alive(unit) then
		return
	end

	local api = SU.wield or require("scripts/extension_systems/visual_loadout/utilities/player_unit_visual_loadout")

	SU.wield = api

	local data = ScriptUnit.has_extension(unit, "unit_data_system")
	local inventory = data and data.read_component and data:read_component("inventory")
	local slot = inventory and inventory.wielded_slot

	if not slot or slot == "none" then
		return
	end

	api.wield_slot(slot, unit, Managers.time:time("gameplay") or 0)
end

function PLAY.local_wielded_template(unit, slot_name)
	local loadout = ScriptUnit.has_extension(unit, "visual_loadout_system")

	if not loadout or not loadout.weapon_template_from_slot or not slot_name then
		return nil
	end

	local template = loadout:weapon_template_from_slot(slot_name)

	if type(template) == "table" and type(template.name) == "string" then
		return template.name
	end

	return nil
end

function PLAY.first_person_unit(unit)
	local fp = ScriptUnit.has_extension(unit, "first_person_system")

	local fp_unit = fp and fp:first_person_unit()

	if fp_unit and Unit.alive(fp_unit) then
		return fp_unit
	end

	return nil
end

function PLAY.recorded_host_challenge()
	local mission = PLAY.meta and PLAY.meta.mission
	local challenge = type(mission) == "table" and tonumber(mission.challenge)

	if not challenge then
		return nil
	end

	if mission.is_server == true then
		return challenge
	end

	local final = PLAY.apply_pacing(PLAY.circumstance_pacing(mission.circumstance_name), challenge, tonumber(mission.resistance) or 3)

	return tonumber(final) or challenge
end

function PLAY.breed_max_toughness(breed)
	local template = type(breed) == "table" and rawget(breed, "toughness_template")
	local max = type(template) == "table" and rawget(template, "max")

	if type(max) ~= "table" or #max == 0 then
		return nil
	end

	local challenge = PLAY.recorded_host_challenge() or #max
	local value = max[math.min(#max, math.max(1, challenge))]

	if type(value) ~= "number" or value <= 0 then
		return nil
	end

	return value
end

function PLAY.boss_max_toughness(eid, meta)
	local recorded = meta.boss_max_toughness

	if type(recorded) == "number" and recorded > 0 then
		return recorded
	end

	if meta.boss_toughness == nil or meta.boss_toughness == C.NO_VALUE then
		return recorded
	end

	local known = meta.boss_breed_toughness

	if known == nil then
		local breed = P.breed_of(eid)

		if not breed then
			return recorded
		end

		known = PLAY.breed_max_toughness(breed) or false
		meta.boss_breed_toughness = known
	end

	return known or recorded
end

function PLAY.refresh_bosses()
	if not HL then
		return
	end

	local any = false

	for eid in pairs(PLAY.boss_eids) do
		local meta = entity_meta[eid]

		if meta and meta.boss then
			any = true

			HL.set_boss(eid, meta.boss_name, P.unit_of(eid), meta.boss_health, meta.boss_toughness,
				meta.boss_max_health, PLAY.boss_max_toughness(eid, meta), P.breed_of(eid), meta.boss_grudge)
		else
			PLAY.boss_eids[eid] = nil

			HL.drop_boss(eid)
		end
	end

	if any or PLAY.boss_bars_shown then
		PLAY.boss_bars_shown = any

		HL.refresh_bosses()
	end
end

function PLAY.character_move_speed()
	if not SU.character_constants then
		SU.character_constants = require("scripts/settings/player_character/player_character_constants")
	end

	local constants = SU.character_constants

	return constants and constants.move_speed or 4.8
end

function PLAY.first_person_move_limit(unit)
	local pov = PLAY.pov
	local meta = pov and entity_meta[pov.eid]

	if not meta or meta.state ~= "sprinting" then
		return PLAY.character_move_speed()
	end

	local loadout = ScriptUnit.has_extension(unit, "visual_loadout_system")
	local limit = nil

	if loadout and loadout.weapon_template_from_slot and meta.wielded then
		local template = loadout:weapon_template_from_slot(meta.wielded)

		limit = template and template.max_first_person_anim_movement_speed
	end

	return limit or PLAY.character_move_speed()
end

function PLAY.drive_first_person_move_anim(dt)
	local unit = PLAY.local_unit

	if not unit or not Unit.alive(unit) or PLAY.pov_mode ~= "first_person" then
		return
	end

	local fp_unit = PLAY.first_person_unit(unit)

	if not fp_unit then
		return
	end

	local index = Unit.animation_find_variable(fp_unit, "run_speed_scale")

	if not index then
		return
	end

	local vx, vy = PLAY.drive_vx, PLAY.drive_vy
	local speed = 0

	if vx and vy and vx == vx and vy == vy then
		speed = math.sqrt(vx * vx + vy * vy)
	end

	local limit = PLAY.first_person_move_limit(unit)
	local target = 0

	if limit and limit > 0 then
		local ratio = speed / limit

		if ratio >= 0.8 then
			target = ratio < 1.2 and ratio or 1.2
		elseif ratio >= 0.19 then
			target = 0.8
		elseif ratio >= 0.1 then
			target = ratio
		end
	end

	local previous = PLAY.fp_move_scale or 0
	local blend = dt * 10

	if blend > 1 then
		blend = 1
	end

	local value = previous + (target - previous) * blend

	if value < 0.001 then
		value = 0
	end

	PLAY.fp_move_scale = value

	Unit.animation_set_variable(fp_unit, index, value)
end

function PLAY.wielded_match(eid)
	local meta = entity_meta[eid]
	local recorded = meta and meta.wielded_template

	if not recorded then
		return nil
	end

	local unit = PLAY.local_unit

	if not unit or not Unit.alive(unit) then
		return nil
	end

	local mine = PLAY.local_wielded_template(unit, meta.wielded)
	local mine_key = mine and string.match(mine, "([^/]+)$")
	local recorded_key = string.match(recorded, "([^/]+)$")

	if not mine_key or mine_key ~= recorded_key then
		return nil
	end

	return unit
end

K.viewer_anim_refused = {
	ragdoll = true,
}

function PLAY.replay_third_person_anim(eid, index, name)
	if PLAY.silent then
		return
	end

	local unit

	if type(name) == "string" and name ~= "" then
		if K.viewer_anim_refused[name] then
			return
		end

		unit = PLAY.local_unit

		if not unit or not Unit.alive(unit) then
			return
		end

		index = P.resolve_anim_index(unit, index, name)

		if not index then
			return
		end
	else
		unit = PLAY.wielded_match(eid)

		if not unit then
			return
		end
	end

	if not Unit.has_animation_state_machine(unit) or index < 1 or index > Unit.animation_event_count(unit) then
		return
	end

	Unit.animation_event_by_index(unit, index)
end

function PLAY.replay_first_person_anim(eid, index, name)
	if PLAY.silent or PLAY.pov_mode ~= "first_person" then
		return
	end

	local pov = PLAY.pov

	if not pov or pov.eid ~= eid then
		return
	end

	local named = type(name) == "string" and name ~= ""
	local unit

	if named then
		unit = PLAY.local_unit

		if not unit or not Unit.alive(unit) then
			return
		end
	else
		unit = PLAY.wielded_match(eid)

		if not unit then
			return
		end
	end

	local fp_unit = PLAY.first_person_unit(unit)

	if not fp_unit then
		return
	end

	if named then
		index = P.resolve_anim_index(fp_unit, index, name)

		if not index then
			return
		end
	end

	if not Unit.has_animation_state_machine(fp_unit) or index < 1 or index > Unit.animation_event_count(fp_unit) then
		return
	end

	Unit.animation_event_by_index(fp_unit, index)
end

K.camera_heights = setmetatable({}, { __mode = "k" })
K.camera_height_blend = 0.2
K.state_heights = { sliding = "slide", ledge_vaulting = "vault" }

function PLAY.wanted_camera_height(eid)
	local meta = eid and entity_meta[eid]

	if not meta then
		return nil
	end

	return K.state_heights[meta.state] or (meta.crouching and "crouch") or "default"
end

function PLAY.apply_camera_height(unit, eid)
	local wanted = PLAY.wanted_camera_height(eid)

	if not wanted or not unit or K.camera_heights[unit] == wanted then
		return false
	end

	local extension = ScriptUnit.has_extension(unit, "first_person_system")

	if not extension or not extension.set_wanted_player_height then
		return false
	end

	extension:set_wanted_player_height(wanted, PLAY.paused and 0 or K.camera_height_blend)

	K.camera_heights[unit] = wanted

	return true
end

function PLAY.settle_camera_height(unit)
	local extension = unit and ScriptUnit.has_extension(unit, "first_person_system")

	if not extension or not extension.reset_height_change then
		return false
	end

	extension:reset_height_change(0)

	return true
end

function PLAY.weapon_ready(unit, slot)
	local weapons = rawget(ScriptUnit.extension(unit, "weapon_system"), "_weapons")

	return type(weapons) == "table" and weapons[slot] ~= nil
end

function PLAY.mirror_wield(unit)
	local slot = PLAY.pending_wield

	if not slot then
		return
	end

	SU.wield = SU.wield or require("scripts/extension_systems/visual_loadout/utilities/player_unit_visual_loadout")

	if ScriptUnit.extension(unit, "unit_data_system"):read_component("inventory").wielded_slot == slot then
		PLAY.pending_wield = nil

		return
	end

	local loadout = ScriptUnit.has_extension(unit, "visual_loadout_system")
	local has_it = false

	if loadout and loadout.weapon_template_from_slot then
		has_it = type(loadout:weapon_template_from_slot(slot)) == "table"
	end

	if not has_it then
		PLAY.pending_wield = nil

		return
	end

	if not PLAY.weapon_ready(unit, slot) then
		return
	end

	local t = Managers.time:time("gameplay") or 0

	SU.wield.wield_slot(slot, unit, t)

	PLAY.pending_wield = nil
end

local function update_local_pov()
	local pov = PLAY.pov

	if not pov or not pov.x then
		return
	end

	PLAY.resolve_local_unit()
	PLAY.hide_pov_body(pov.eid)

	if PLAY.pov_mode ~= "first_person" then
		PLAY.set_third_person(true)

		return
	end

	if PLAY.view_style then
		PLAY.set_third_person(true)

		if PLAY.free_cam then
			PLAY.close_spectator_viewport()
		end

		return
	end

	PLAY.set_third_person(false)
	PLAY.set_wants_first_person(PLAY.local_unit, not PLAY.recorded_third_person(), K.show_weapon_after)

	if PLAY.free_cam then
		PLAY.close_spectator_viewport()
	end
end

function PLAY.hide_pov_body(eid)
	local meta = entity_meta[eid]

	if meta and meta.is_viewer then
		return
	end

	if PLAY.hidden_pov_eid ~= eid then
		if PLAY.hidden_pov_eid then
			P.set_visible(PLAY.hidden_pov_eid, true)
		end

		PLAY.hidden_pov_eid = eid
	end

	P.set_visible(eid, false)
end

function PLAY.show_pov_body()
	if not PLAY.hidden_pov_eid then
		return
	end

	P.set_visible(PLAY.hidden_pov_eid, true)

	PLAY.hidden_pov_eid = nil
end

function PLAY.recorded_third_person()
	local pov = PLAY.pov
	local meta = pov and entity_meta[pov.eid]

	if not meta then
		return false
	end

	return meta.third_person == true
end

function PLAY.third_person_holds(unit)
	local fp = ScriptUnit.has_extension(unit, "first_person_system")

	return not fp or rawget(fp, "_force_third_person_mode") == true
end

function PLAY.set_third_person(on)
	local unit = PLAY.local_unit

	if not unit or not Unit.alive(unit) then
		return
	end

	if PLAY.third_person == on then
		if not on or PLAY.third_person_holds(unit) then
			return
		end
	end

	PLAY.third_person = on

	local fp = ScriptUnit.has_extension(unit, "first_person_system")

	if fp then
		local wanted = on or PLAY.requested_third_person()

		if fp._force_third_person_mode ~= wanted then
			fp._force_third_person_mode = wanted
		end
	end

	if not on then
		local data = ScriptUnit.has_extension(unit, "unit_data_system")
		local component = data and data.write_component and data:write_component("first_person_mode")

		if component and component.wants_1p_camera ~= true then
			component.wants_1p_camera = true
		end
	end
end

K.objectives = {}

function PLAY.objective_system()
	local cached = K.objective_system

	if cached ~= nil then
		return cached or nil
	end

	local system = Managers.state.extension:system("mission_objective_system") or false

	K.objective_system = system

	return system or nil
end

K.objective_reconcile_period = 0.5
K.objective_owned = setmetatable({}, { __mode = "k" })
K.objective_bar_closed = setmetatable({}, { __mode = "k" })
K.objective_strings = setmetatable({}, { __mode = "k" })
K.objective_follow = {}

function PLAY.forget_objectives()
	K.objective_system = nil
	K.objective_pending = nil
	K.objective_dirty = nil
	K.objective_last = nil
	K.objective_heard = nil
	K.objective_reconciled_at = nil
	K.objective_owned = setmetatable({}, { __mode = "k" })
	K.objective_bar_closed = setmetatable({}, { __mode = "k" })
	K.objective_strings = setmetatable({}, { __mode = "k" })
	K.objective_follow = {}
end

function PLAY.mute_foreign_objectives(system)
	if not K.objective_heard then
		return
	end

	local active = system:active_objectives()

	for objective in pairs(active) do
		if not K.objective_owned[objective] then
			if objective:use_hud() then
				objective:set_use_ui(false)
			end

			if not K.objective_bar_closed[objective] and objective:large_progress_bar() then
				K.objective_bar_closed[objective] = true

				Managers.event:trigger("objective_progress_bar_close", objective)
			end
		end
	end
end

function PLAY.objective_mark_unit(kind, id)
	if kind == C.OBJ_MARK.LEVEL then
		return mod.rec.world.level_unit(id)
	elseif kind == C.OBJ_MARK.ENTITY then
		return P.unit_of(id)
	end

	return nil
end

function PLAY.apply_objective_marks(objective, marks)
	local wanted = {}

	for i = 1, #marks - 1, 2 do
		local unit = PLAY.objective_mark_unit(marks[i], marks[i + 1])

		if unit and Unit.alive(unit) then
			wanted[unit] = true
		end
	end

	local current = objective:marked_units()

	local drop = {}

	for unit in pairs(current) do
		if not wanted[unit] then
			drop[#drop + 1] = unit
		end
	end

	for i = 1, #drop do
		objective:remove_marker(drop[i])
	end

	for unit in pairs(wanted) do
		if not current[unit] then
			objective:add_marker(unit)
		end
	end
end

function PLAY.apply_objective_strings(system, objective, row)
	local extra = row.extra
	local applied = K.objective_strings[objective]

	if not applied then
		applied = {}
		K.objective_strings[objective] = applied
	end

	if not applied.header_done or applied.header ~= extra.header then
		applied.header_done = true
		applied.header = extra.header

		if extra.header then
			system:_change_active_objective_ui_string(row.name, row.group, true, extra.header)
		else
			objective:set_header(nil)
		end
	end

	if not applied.description_done or applied.description ~= extra.description then
		applied.description_done = true
		applied.description = extra.description

		if extra.description then
			system:_change_active_objective_ui_string(row.name, row.group, false, extra.description)
		else
			objective:set_description(nil)
		end
	end
end

function PLAY.apply_objective_extra(system, objective, row)
	local extra = row.extra

	if not extra then
		return
	end

	local flags = extra.flags or 0
	local F = C.OBJ_FLAG

	local function has(flag)
		return bit.band(flags, flag) ~= 0
	end

	local show = has(F.SHOW_UI)

	if (objective:use_hud() and true or false) ~= show then
		objective:set_use_ui(show)
	end

	local counter = has(F.COUNTER)

	if (rawget(objective, "_use_counter") and true or false) ~= counter then
		objective:set_use_counter(counter)
	end

	local bar = has(F.BAR)

	if (objective:progress_bar() and true or false) ~= bar then
		objective:set_progress_bar(bar)
	end

	local timer = has(F.TIMER)

	if (objective:progress_timer() and true or false) ~= timer then
		objective:set_progress_timer(timer)
	end

	if extra.ui_state and objective:ui_state() ~= extra.ui_state then
		objective:set_ui_state(extra.ui_state)
	end

	PLAY.apply_objective_strings(system, objective, row)

	if has(F.MARKERS) and type(extra.marks) == "table" then
		PLAY.apply_objective_marks(objective, extra.marks)
	end
end

function PLAY.apply_objectives()
	local system = nil
	local pending = nil
	local jumped = K.objective_jumped

	K.objective_jumped = nil

	if K.objective_dirty then
		K.objective_dirty = nil
		pending = K.objective_pending or {}
		K.objective_pending = nil
		K.objective_last = pending
	elseif K.objective_last then
		local now = PLAY.time or 0
		local last = K.objective_reconciled_at

		if last and now >= last and now - last < K.objective_reconcile_period then
			system = PLAY.objective_system()

			if system then
				PLAY.mute_foreign_objectives(system)
			end

			return
		end

		pending = K.objective_last
	else
		return
	end

	K.objective_reconciled_at = PLAY.time or 0

	system = system or PLAY.objective_system()

	if not system then
		return
	end

	local seen = {}
	local owned = setmetatable({}, { __mode = "k" })
	local owned_before = K.objective_owned

	K.objective_owned = owned
	K.objective_applying = true
	K.popups_muted = jumped

	for i = 1, #pending do
		local row = pending[i]
		local key = row.name .. "/" .. tostring(row.group)

		seen[key] = true

		local objective = system:active_objective(row.name, row.group)
		local adopted = false

		if objective then
			adopted = not owned_before[objective]
		else
			objective = system:start_mission_objective(row.name, row.group, row.progression, row.second,
				row.increment, row.max_increment > 0 and row.max_increment or nil, row.stage)
		end

		if objective then
			K.objectives[key] = row
			owned[objective] = true

			objective:set_updated_externally(true)

			objective:set_progression(row.progression)
			objective:set_second_progression(row.second)
			objective:set_increment(row.increment)

			if row.max_increment > 0 then
				objective:set_max_increment(row.max_increment)
			end

			objective:set_stage(row.stage)

			PLAY.apply_objective_extra(system, objective, row)

			if adopted then
				PLAY.present_objective_popup(objective)
			end
		end
	end

	for key, row in pairs(K.objectives) do
		if not seen[key] then
			K.objectives[key] = nil

			local objective = system:active_objective(row.name, row.group)

			if objective then
				objective:set_updated_externally(false)
			end

			system:end_mission_objective(row.name, row.group)
		end
	end

	K.popups_muted = nil
	K.objective_applying = nil

	PLAY.mute_foreign_objectives(system)
end

function PLAY.update(dt, t)
	if PLAY.state ~= "playing" then
		return
	end

	local wanted_time = PLAY.wanted_time

	if wanted_time then
		PLAY.wanted_time = nil

		seek_to(wanted_time)
	end

	PLAY.tick_camera_cut(dt)
	PLAY.resolve_local_unit()
	PLAY.sweep_real_minions()
	PLAY.sweep_real_pickups()
	P.update_profile_spawners(dt, t)
	P.retry_machines()
	PLAY.settle_moves()
	P.update_corpses(PLAY.time)

	if PLAY.free_cam and PLAY.in_free_cam() then
		PLAY.drive_free_cam(dt)
	end

	if PLAY.intro_skip_pending then
		PLAY.intro_skip_pending = nil

		PLAY.skip_recorded_intro()
	end

	if not PLAY.level_state_begun then
		PLAY.level_state_begun = true

		PLAY.begin_level_state()
	end

	local time_before = PLAY.time

	PLAY.set_clock_scale(PLAY.wanted_clock_scale())
	PLAY.hold_ritual_shields()

	if not PLAY.paused and not PLAY.at_end then
		PLAY.time = PLAY.time + PLAY.frame_step(dt) * PLAY.speed()

		local target_tick = math.floor(PLAY.time / PLAY.tick_period)

		if target_tick > PLAY.tick then
			apply_frames_until(target_tick)
		end

		PLAY.drive_offset = 0
	end

	local alpha = (PLAY.time - PLAY.tick * PLAY.tick_period) / PLAY.tick_period

	PLAY.alpha = alpha

	PLAY.update_autofire()
	PLAY.update_state_loop()
	PLAY.update_own_sounds()
	P.apply(alpha, PLAY.time - time_before)
	PLAY.drive_platforms(PLAY.time - time_before)
	PLAY.update_drawn_view(alpha)
	PLAY.update_own_pose_wait()
	update_local_pov()
	PLAY.update_orphan_fx()
	PLAY.update_clouds()
	PLAY.sync_luggables()

	if HL then
		HL.set_spectating(PLAY.pov_mode == "free")
		HL.refresh()

		HL.apply_spectator_hud()
	end

	PLAY.frames_applied = (PLAY.frames_applied or 0) + 1

	PLAY.leave_gone_follow()
	PLAY.follow_while_gone()
	PLAY.update_viewer_corpses()
	PLAY.hide_bodiless_viewer()
	PLAY.update_player_links()
	PLAY.update_body_fades()
	PLAY.update_carried()
	PLAY.update_flashlights()

	if mod.rec.levelstate then
		mod.rec.levelstate.update(PLAY.tick)
	end

	PLAY.update_screen_fx()
	PLAY.update_beams()
	PLAY.update_viewer_peril()

	if PLAY.frames_applied % 6 == 1 and mod.rec.world then
		mod.rec.world.update_minigame_view()
	end

	if PLAY.frames_applied % 60 == 3 then
		PLAY.refresh_driven_pieces()

		if mod.rec.world then
			mod.rec.world.update_lights()
		end
	end

	if PLAY.frames_applied % 30 == 7 then
		PLAY.update_piece_looks()
	end

	if PLAY.frames_applied % K.rescue_plate_every == 4 then
		PLAY.limit_rescue_plates()
	end

	PLAY.update_zoom(dt)
	PLAY.apply_watched_view()
	PLAY.update_view_style(dt)
	PLAY.guard_crit_element()
	PLAY.sync_own_aim()
	PLAY.sync_watched_aim()
	PLAY.update_watched_body()
	PLAY.update_body_glows()

	if SP then
		SP.update()
		PLAY.take_over_with_body()
	end

	if PLAY.free_cam and PLAY.pov_mode == "follow" then
		PLAY.drive_follow_cam()
	end

	if PLAY.dog_eid then
		PLAY.drive_dog_cam(dt)
	end

	PLAY.update_dog_body()
	PLAY.drive_first_person_move_anim(dt)
	PLAY.refresh_bosses()
	PLAY.apply_objectives()
	PLAY.update_objective_markers()
	PLAY.update_pickup_markers()
	PLAY.move_companion_tags()
	PLAY.update_vox_lines()

	if PLAY.frames_applied % K.body_keep_every == 7 then
		PLAY.keep_bodies()
	end

	if PLAY.frames_applied % K.companion_tag_every == 11 then
		PLAY.update_companion_tags()

		P.own_eid = PLAY.pov and PLAY.pov.eid or nil

		P.sync_companion_outlines()
	end

	if PLAY.frames_applied % 300 == 1 then
		PLAY.reap_loops()

		if SP then
			SP.reap(P.get)
		end
	end

	PLAY.poll_view_buttons()
	PLAY.check_view_loops()
	PLAY.update_resync(dt)
	PLAY.update_tags()
	PLAY.update_local_outline(dt)
	mod.rec.voice.update_playback(PLAY.paused)
end

function PLAY.toggle_pause()
	if PLAY.state ~= "playing" then
		return
	end

	PLAY.paused = not PLAY.paused

	if PLAY.paused then
		PLAY.settle_camera_height(PLAY.resolve_local_unit())
	end
end

function PLAY.skip(seconds)
	if PLAY.state ~= "playing" then
		return
	end

	PLAY.wanted_time = math.max(PLAY.window_from or 0, (PLAY.wanted_time or PLAY.time) + seconds)
end

function PLAY.clip_start(reader)
	local closing = reader and reader.closing_meta
	local clip = type(closing) == "table" and closing.clip
	local from = type(clip) == "table" and tonumber(clip.from) or 0
	local period = 1 / ((reader and reader.meta and reader.meta.sample_rate) or 30)
	local last = (tonumber(reader and reader.tick_count) or 0) * period

	if from ~= from or from <= 0 or from >= last then
		return 0
	end

	return from
end

K.follow_scratch = {}

function PLAY.in_free_cam()
	return PLAY.pov_mode == "free" and PLAY.dog_eid == nil
end

function PLAY.set_pov(mode, eid)
	if mode == "dog" and not K.dogs_allowed then
		return false
	end

	if mode ~= PLAY.pov_mode or (mode == "follow" and eid ~= PLAY.follow_eid) then
		PLAY.begin_camera_cut()
	end

	if mode ~= "free" then
		K.free_cam_return = nil
		K.free_cam_return_dog = nil
	end

	if mode ~= "follow" and SP then
		SP.clear_target()
	end

	if mode ~= "dog" or eid ~= PLAY.dog_eid then
		PLAY.leave_dog()
	end

	if mode == "dog" then
		if not PLAY.ensure_spectator_viewport() then
			return false
		end

		local puppet = P.get(eid)

		PLAY.pov_mode = "free"
		PLAY.follow_eid = nil
		PLAY.dog_eid = eid
		K.dog_owner = puppet and puppet.owner_eid or nil
		K.dog_view.ready = false

		PLAY.show_watched_body()
		PLAY.redress_for_view()

		return true
	end

	if mode == "first_person" then
		PLAY.pov_mode = "first_person"
		PLAY.follow_eid = nil

		PLAY.show_watched_body()
		update_local_pov()
		PLAY.refresh_own_camera()
		PLAY.redress_for_view()
		PLAY.restore_first_person_move(PLAY.pov and PLAY.pov.eid)

		return true
	end

	if mode == "follow" and eid and PLAY.spectate_bodies_wanted() then
		SP.ensure(eid, PLAY.spectate_identities())

		if not K.bodies_prefetched then
			K.bodies_prefetched = true

			SP.prefetch(PLAY.spectate_identities())
		end

		if SP.set_target(eid) then
			PLAY.pov_mode = mode
			PLAY.follow_eid = eid

			PLAY.close_spectator_viewport()
			PLAY.redress_for_view()

			return true
		end
	end

	if SP and SP.target_eid ~= eid then
		SP.clear_target()
	end

	if not PLAY.ensure_spectator_viewport() then
		return false
	end

	PLAY.pov_mode = mode
	PLAY.follow_eid = mode == "follow" and eid or nil

	if mode ~= "follow" then
		PLAY.show_watched_body()
	end

	PLAY.redress_for_view()

	return true
end

K.pov_cycle = {}
K.spectate_ids = {}

function PLAY.view_eid()
	if PLAY.pov_mode == "follow" and PLAY.follow_eid then
		return PLAY.follow_eid
	end

	return PLAY.pov and PLAY.pov.eid or nil
end

function PLAY.recorded_slot_of(eid)
	local meta = entity_meta[eid]

	return meta and meta.wielded_slot or nil
end

function PLAY.spectate_identities()
	local out = K.spectate_ids

	for i = #out, 1, -1 do
		out[i] = nil
	end

	for i = 1, #player_eids do
		local eid = player_eids[i]
		local meta = entity_meta[eid]

		if meta and not meta.is_viewer and P.get(eid) then
			local info = PLAY.roster_of(meta)

			if info and info.profile then
				out[#out + 1] = { eid = eid, profile = info.profile, name = info.name or meta.player_name, account_id = info.account_id }
			end
		end
	end

	return out
end

function PLAY.recorded_identity(eid)
	local meta = eid and entity_meta[eid]

	return meta and PLAY.roster_of(meta) or nil
end

function PLAY.spectate_bodies_wanted()
	return SP ~= nil
end

function PLAY.take_over_with_body()
	if not PLAY.spectate_bodies_wanted() or PLAY.pov_mode ~= "follow" or not PLAY.follow_eid then
		return
	end

	if not SP.bots[PLAY.follow_eid] then
		PLAY.body_retry = (PLAY.body_retry or 0) + 1

		if PLAY.body_retry % 15 == 1 then
			SP.ensure(PLAY.follow_eid, PLAY.spectate_identities())
		end
	end

	if not SP.set_target(PLAY.follow_eid) then
		return
	end

	if PLAY.free_cam then
		PLAY.close_spectator_viewport()
	end
end

function PLAY.pov_cycle_list(out)
	for i = #out, 1, -1 do
		out[i] = nil
	end

	out[1] = 0

	local dogs = K.dogs_allowed and PLAY.dogs_by_owner(K.dogs_by_owner) or K.no_dogs
	local own = PLAY.pov and PLAY.pov.eid

	if own and dogs[own] and PLAY.own_body_present() then
		out[#out + 1] = dogs[own]
	end

	local rows = PLAY.hud_rows()

	for i = 1, #rows do
		local row = rows[i]

		if row.eid and not row.is_viewer and P.get(row.eid) then
			out[#out + 1] = row.eid

			if dogs[row.eid] and row.eid ~= own then
				out[#out + 1] = dogs[row.eid]
			end
		end
	end

	return out
end

K.dog_breed = "companion_dog"
K.dogs_by_owner = {}
K.no_dogs = {}
K.dogs_allowed = true

function PLAY.is_dog(eid)
	local puppet = eid and P.get(eid)

	return puppet ~= nil and puppet.etype == ETYPE.COMPANION and puppet.breed_name == K.dog_breed
end

function PLAY.dogs_by_owner(out)
	for owner in pairs(out) do
		out[owner] = nil
	end

	for eid, puppet in pairs(P.puppets) do
		local unit = puppet.unit

		if puppet.etype == ETYPE.COMPANION and puppet.breed_name == K.dog_breed and puppet.owner_eid and unit and Unit.alive(unit) then
			out[puppet.owner_eid] = eid
		end
	end

	return out
end

function PLAY.cycle_pov(direction)
	if PLAY.state ~= "playing" then
		return
	end

	local list = PLAY.pov_cycle_list(K.pov_cycle)
	local count = #list

	if count < 2 then
		return
	end

	local at = 1
	local current = PLAY.dog_eid or (PLAY.pov_mode == "follow" and PLAY.follow_eid) or nil

	if current then
		for i = 2, count do
			if list[i] == current then
				at = i

				break
			end
		end
	end

	local step = direction < 0 and -1 or 1
	local wanted = at + step

	if wanted > count then
		wanted = 1
	elseif wanted < 1 then
		wanted = count
	end

	if wanted == 1 and not PLAY.own_body_present() then
		wanted = step > 0 and 2 or count

		if wanted == at then
			return
		end
	end

	if wanted == 1 then
		PLAY.set_pov("first_person")

		return
	end

	local eid = list[wanted]

	PLAY.set_pov(PLAY.is_dog(eid) and "dog" or "follow", eid)
end

K.jump_double_tap = 0.4
K.jump_slot = nil
K.jump_at = 0

function PLAY.slot_eids(n)
	local list = PLAY.pov_cycle_list(K.pov_cycle)
	local slot, eid, dog = 0, nil, nil

	for i = 1, #list do
		local entry = list[i]

		if i == 1 or not PLAY.is_dog(entry) then
			slot = slot + 1

			if slot > n then
				break
			end

			if slot == n then
				eid = entry
			end
		elseif slot == n then
			dog = entry
		end
	end

	return eid, dog
end

function PLAY.watch_entry(eid)
	if PLAY.state ~= "playing" or eid == nil then
		return false
	end

	if eid == 0 then
		if not PLAY.own_body_present() then
			return false
		end

		PLAY.set_pov("first_person")

		return true
	end

	if not P.get(eid) then
		return false
	end

	PLAY.set_pov(PLAY.is_dog(eid) and "dog" or "follow", eid)

	return true
end

function PLAY.jump_to_slot(n, now)
	if PLAY.state ~= "playing" then
		return false
	end

	local eid, dog = PLAY.slot_eids(n)

	if eid == nil then
		return false
	end

	local double = K.jump_slot == n and now - K.jump_at <= K.jump_double_tap

	K.jump_slot = n
	K.jump_at = now

	if double and dog then
		K.jump_slot = nil

		return PLAY.watch_entry(dog)
	end

	return PLAY.watch_entry(eid)
end

K.view_buttons = { forward = "left", back = "right" }
K.mouse_index = {}

function PLAY.mouse_index(name)
	local held = K.mouse_index[name]

	if held ~= nil then
		return held or nil
	end

	K.mouse_index[name] = Mouse.button_index(name) or false

	if not K.mouse_index[name] then
		trace("this mouse has no button called '" .. tostring(name) .. "' - switching viewpoint with the mouse will not work")
	end

	return K.mouse_index[name] or nil
end

function PLAY.mouse_down(name)
	local index = PLAY.mouse_index(name)

	if not index then
		return false
	end

	return Mouse.button(index) > 0.5
end

function PLAY.ui_owns_input()
	local menu = mod.rec.menu
	local bar = mod.rec.bar

	if bar and bar.is_new() then
		if bar.cursor_on() then
			return true
		end
	elseif menu and menu.state.open then
		return true
	end

	local imgui = Managers.imgui

	if imgui and imgui.using_input and imgui:using_input() then
		return true
	end

	local ui = Managers.ui

	if ui and ui.using_input and ui:using_input() then
		return true
	end

	return false
end

function PLAY.poll_view_buttons()
	if PLAY.state ~= "playing" then
		return
	end

	local forward = PLAY.mouse_down(K.view_buttons.forward)
	local back = PLAY.mouse_down(K.view_buttons.back)

	if PLAY.ui_owns_input() then
		PLAY.view_forward_held = forward
		PLAY.view_back_held = back

		return
	end

	if forward and not PLAY.view_forward_held then
		PLAY.cycle_pov(1)
	elseif back and not PLAY.view_back_held then
		PLAY.cycle_pov(-1)
	end

	PLAY.view_forward_held = forward
	PLAY.view_back_held = back
end

function PLAY.on_screen_view()
	local player = Managers.player:local_player_safe(1)
	local camera_manager = Managers.state.camera
	local name = player and player.viewport_name

	if not name or not camera_manager then
		return nil
	end

	local position = camera_manager:camera_position(name)
	local rotation = camera_manager:camera_rotation(name)
	local x, y, z, yaw, pitch = position.x, position.y, position.z, Quaternion.yaw(rotation), Quaternion.pitch(rotation)

	if x ~= x or y ~= y or z ~= z or yaw ~= yaw or pitch ~= pitch then
		return nil
	end

	return { x = x, y = y, z = z, yaw = yaw, pitch = pitch }
end

function PLAY.free_cam_way_back(eid)
	if not eid then
		return false
	end

	local order = PLAY.followable_eids(K.follow_scratch)

	for i = 1, #order do
		if order[i] == eid then
			return PLAY.set_pov("follow", eid) and true or false
		end
	end

	return false
end

function PLAY.toggle_free_cam()
	if PLAY.state ~= "playing" then
		return
	end

	if PLAY.in_free_cam() then
		local back, dog = K.free_cam_return, K.free_cam_return_dog

		K.free_cam_return = nil
		K.free_cam_return_dog = nil

		if dog and PLAY.is_dog(dog) and PLAY.set_pov("dog", dog) then
			return
		end

		if back and PLAY.free_cam_way_back(back) then
			return
		end

		PLAY.set_pov("first_person")

		return
	end

	K.free_cam_return = (PLAY.pov_mode == "follow" and PLAY.follow_eid) or (PLAY.dog_eid and K.dog_owner) or nil
	K.free_cam_return_dog = PLAY.dog_eid
	K.cam_zoom = 1

	if not PLAY.free_cam then
		K.free_cam_start = PLAY.on_screen_view()
	end

	PLAY.set_pov("free")

	K.free_cam_start = nil
end

K.maya_rotation_speed = 0.003
K.maya_pitch_limit = 1.45
K.view_distance_min = 0.8
K.view_distance_max = 10
K.zoom_in_factor = 0.85
K.zoom_out_factor = 1.18
K.zoom_hold_delay = 0.35
K.zoom_hold_steps = 8
K.zoom_held = {}
K.wheel_keys = { ["mouse wheel up"] = "wheel_up", ["mouse wheel down"] = "wheel_down" }
K.wheel_defaults = { ["in"] = "mouse wheel up", out = "mouse wheel down" }
K.wheel_zoom = {}
K.modifier_buttons = {
	shift = 160,
	["left shift"] = 160,
	["right shift"] = 160,
	ctrl = 162,
	["left ctrl"] = 162,
	["right ctrl"] = 162,
	alt = 164,
	["left alt"] = 164,
	["right alt"] = 164,
}
K.cam_zoom = 1
K.cam_zoom_min = 0.5
K.cam_zoom_max = 12
K.style_forced = setmetatable({}, { __mode = "k" })
K.dog_head_node = "j_head"
K.dog_distance_default = 2.2
K.dog_target_height = 0.6
K.dog_chase_pitch = -0.3
K.dog_turn_smooth = 0.25
K.dog_eye_smooth = 0.15
K.dog_eye_forward = 0.18
K.dog_view = { ready = false, yaw = 0, pitch = 0, body_yaw = 0, fx = 0, fy = 1, fz = 0 }
K.dog_heads = setmetatable({}, { __mode = "k" })
K.dog_names = {}

function PLAY.cycle_view_style()
	if PLAY.state ~= "playing" then
		return false
	end

	local style = nil

	if PLAY.in_free_cam() then
		PLAY.toggle_free_cam()

		style = "third"
	elseif PLAY.view_style == nil then
		style = "third"
	elseif PLAY.view_style == "third" then
		style = "maya"
	end

	PLAY.set_view_style(style)

	return true
end

function PLAY.choose_view_style(style)
	if PLAY.state ~= "playing" then
		return false
	end

	if PLAY.in_free_cam() then
		PLAY.toggle_free_cam()
	elseif PLAY.view_style == style then
		return false
	end

	PLAY.set_view_style(style)

	return true
end

function PLAY.set_view_style(style)
	if style == "maya" and PLAY.view_style ~= "maya" then
		K.maya_yaw, K.maya_pitch = PLAY.camera_angles()
	end

	if style == nil and PLAY.view_style ~= nil and PLAY.pov_mode ~= "free" then
		PLAY.start_view_exit()
	elseif style == nil then
		PLAY.restore_view_distance()
	elseif K.view_exit then
		K.view_exit = nil

		if not K.view_distance then
			PLAY.restore_view_distance()
		end
	end

	if style == nil and PLAY.view_style ~= nil and PLAY.pov_mode == "first_person" and not PLAY.free_cam then
		PLAY.delay_first_person_equipment(PLAY.local_unit)
	end

	PLAY.view_style = style

	PLAY.apply_view_style()
end

function PLAY.reset_view_style()
	PLAY.view_style = nil
	K.view_exit = nil
	K.maya_yaw, K.maya_pitch, K.view_distance, K.dog_distance = nil, nil, nil, nil

	PLAY.restore_view_distance()
	PLAY.apply_view_style()
end

function PLAY.camera_angles()
	local view = K.dog_view

	if PLAY.dog_eid and view.ready then
		return view.yaw, math.max(-K.maya_pitch_limit, math.min(K.maya_pitch_limit, view.pitch))
	end

	local yaw, pitch = 0, 0

	local player = Managers.player:local_player_safe(1)
	local rotation = Managers.state.camera:camera_rotation(player.viewport_name)

	yaw, pitch = Quaternion.to_yaw_pitch_roll(rotation)

	return yaw, math.max(-K.maya_pitch_limit, math.min(K.maya_pitch_limit, pitch))
end

function PLAY.maya_active()
	return PLAY.view_style == "maya" and PLAY.pov_mode ~= "free" and K.maya_yaw ~= nil
end

function PLAY.maya_orientation()
	return K.maya_yaw, K.maya_pitch, 0
end

function PLAY.apply_view_style()
	local want = nil

	if PLAY.view_style and PLAY.pov_mode == "follow" and SP and PLAY.follow_eid and SP.target_eid == PLAY.follow_eid then
		want = SP.wanted_unit
	end

	for unit in pairs(K.style_forced) do
		if unit ~= want then
			K.style_forced[unit] = nil

			if Unit.alive(unit) then
				local requested = SP ~= nil and SP.wanted_unit == unit and PLAY.requested_third_person() == true

				ScriptUnit.extension(unit, "first_person_system")._force_third_person_mode = requested
			end
		end
	end

	if not want or not Unit.alive(want) then
		return false
	end

	local first_person = ScriptUnit.extension(want, "first_person_system")

	if rawget(first_person, "_force_third_person_mode") ~= true then
		first_person._force_third_person_mode = true
	end

	K.style_forced[want] = true

	return true
end

function PLAY.start_view_exit()
	local yaw, pitch = nil, nil

	if PLAY.maya_active() then
		yaw, pitch = K.maya_yaw, K.maya_pitch
	end

	K.view_exit = {
		yaw = yaw,
		pitch = pitch,
		elapsed = 0,
		seconds = require("scripts/settings/camera/camera_transition_templates").to_first_person.position.duration,
	}
end

function PLAY.view_exit_orientation(yaw, pitch, roll)
	local exit = K.view_exit
	local progress = math.min(1, exit.elapsed / exit.seconds)

	if not exit.yaw or progress >= 1 then
		return yaw, pitch, roll
	end

	local blend = progress * progress * (3 - 2 * progress)
	local turn = (yaw - exit.yaw + math.pi) % (2 * math.pi) - math.pi

	return exit.yaw + turn * blend, exit.pitch + (pitch - exit.pitch) * blend, roll * blend
end

function PLAY.third_person_blending_out()
	local node = K.maya_node
	local player = Managers.player:local_player_safe(1)
	local camera = Managers.state.camera
	local stacks = player and camera and rawget(camera, "_camera_nodes")
	local stack = stacks and stacks[player.viewport_name]

	if not node or not stack then
		return false
	end

	for i = 1, #stack - 1 do
		if stack[i].node == node then
			return true
		end
	end

	return false
end

function PLAY.update_view_exit(dt)
	local exit = K.view_exit

	if not exit then
		return
	end

	exit.elapsed = exit.elapsed + (dt or 0)

	if exit.elapsed >= exit.seconds and not PLAY.third_person_blending_out() then
		K.view_exit = nil

		PLAY.restore_view_distance()
	end
end

function PLAY.update_view_style(dt)
	PLAY.update_view_exit(dt)
	PLAY.apply_view_style()

	if PLAY.view_style ~= nil and K.view_distance and PLAY.pov_mode ~= "free" then
		PLAY.apply_view_distance()
	end

	if PLAY.maya_active() then
		PLAY.orbit_with_mouse()
	end
end

function PLAY.orbit_with_mouse()
	local menu = mod.rec.menu
	local open = menu ~= nil and menu.state.open

	if PLAY.free_cam_frozen() or (open and menu.state.dragging ~= "orbit") then
		return false
	end

	local look = Mouse.axis(0)
	local pitch = K.maya_pitch - Vector3.y(look) * K.maya_rotation_speed

	K.maya_yaw = K.maya_yaw - Vector3.x(look) * K.maya_rotation_speed
	K.maya_pitch = math.max(-K.maya_pitch_limit, math.min(K.maya_pitch_limit, pitch))

	return true
end

function PLAY.wheel_binding(keys, default)
	if type(keys) ~= "table" or keys[1] == nil then
		keys = { default }
	end

	local name = K.wheel_keys[keys[1]]

	if not name then
		return nil
	end

	local mods = {}

	for i = 2, #keys do
		local button = K.modifier_buttons[keys[i]]

		if not button then
			return nil
		end

		mods[#mods + 1] = button
	end

	return { index = Mouse.button_index(name), mods = mods }
end

function PLAY.zoom_on_wheel(direction)
	return K.wheel_zoom[direction] ~= nil
end

function PLAY.modifiers_held(mods)
	for i = 1, #mods do
		local button = mods[i]

		if Keyboard.button(button) + Keyboard.button(button + 1) == 0 then
			return false
		end
	end

	return true
end

function PLAY.poll_wheel_zoom()
	for direction, bind in pairs(K.wheel_zoom) do
		if Mouse.pressed(bind.index) and PLAY.modifiers_held(bind.mods) then
			PLAY.set_zoom_held(direction, true)
			PLAY.set_zoom_held(direction, false)
		end
	end
end

function PLAY.zoom_key(direction, held)
	if K.wheel_zoom[direction] then
		return false
	end

	return PLAY.set_zoom_held(direction, held)
end

function PLAY.zoom_blocked()
	local menu = mod.rec.menu

	return menu ~= nil and menu.state.open == true and menu.state.over_window == true
end

function PLAY.set_zoom_held(direction, held)
	if not held then
		K.zoom_held[direction] = nil

		return false
	end

	if K.zoom_held[direction] or not PLAY.keys_ready() or PLAY.zoom_blocked() then
		return false
	end

	if PLAY.in_free_cam() and PLAY.key_down(K.free_cam_keys.fast) == 1 and PLAY.zoom_on_wheel(direction) then
		return false
	end

	K.zoom_held[direction] = 0

	return PLAY.zoom(direction == "in", 1, true)
end

function PLAY.update_zoom(dt)
	PLAY.poll_wheel_zoom()

	for direction, held_for in pairs(K.zoom_held) do
		held_for = held_for + dt
		K.zoom_held[direction] = held_for

		if held_for > K.zoom_hold_delay and PLAY.keys_ready() and not PLAY.zoom_blocked() then
			PLAY.zoom(direction == "in", K.zoom_hold_steps * dt, false)
		end
	end
end

function PLAY.zoom(zoom_in, steps, pressed)
	local factor = (zoom_in and K.zoom_in_factor or K.zoom_out_factor) ^ steps

	if PLAY.in_free_cam() then
		K.cam_zoom = math.max(K.cam_zoom_min, math.min(K.cam_zoom_max, K.cam_zoom / factor))

		return true
	end

	if PLAY.view_style == nil then
		if zoom_in or not pressed then
			return false
		end

		PLAY.set_view_style(PLAY.cursor_shown() and "third" or "maya")
		PLAY.set_view_distance(K.view_distance_min)

		return true
	end

	local distance = PLAY.view_distance()

	if zoom_in and pressed and distance <= K.view_distance_min * 1.001 then
		PLAY.set_view_distance(nil)
		PLAY.set_view_style(nil)

		return true
	end

	PLAY.set_view_distance(math.max(K.view_distance_min, math.min(K.view_distance_max, distance * factor)))

	return true
end

function PLAY.view_distance()
	if PLAY.dog_eid then
		return K.dog_distance or K.dog_distance_default
	end

	return K.view_distance or PLAY.game_view_distance()
end

function PLAY.set_view_distance(distance)
	if PLAY.dog_eid then
		K.dog_distance = distance
	else
		K.view_distance = distance
	end
end

function PLAY.game_view_distance()
	local node = PLAY.maya_camera_node()
	local offset = nil

	if node then
		offset = K.maya_node == node and K.maya_node_original or rawget(node, "_offset_position")
	end

	if type(offset) == "table" and type(offset.y) == "number" then
		return math.abs(offset.y)
	end

	return 2
end

function PLAY.maya_camera_node()
	local player = Managers.player:local_player_safe(1)
	local camera = Managers.state.camera
	local trees = player and camera and rawget(camera, "_node_trees")
	local viewport = trees and trees[player.viewport_name]
	local tree = viewport and viewport.third_person

	return tree and tree.nodes and tree.nodes.third_person or nil
end

function PLAY.apply_view_distance()
	local node = PLAY.maya_camera_node()

	if not node then
		return false
	end

	if K.maya_node ~= node then
		PLAY.restore_view_distance()

		local original = rawget(node, "_offset_position")

		if type(original) ~= "table" or type(original.y) ~= "number" then
			return false
		end

		K.maya_node, K.maya_node_original = node, original
		K.maya_offset = { x = original.x, y = original.y, z = original.z }
	end

	K.maya_offset.y = -K.view_distance
	node._offset_position = K.maya_offset

	return true
end

function PLAY.restore_view_distance()
	local node, original = K.maya_node, K.maya_node_original

	K.maya_node, K.maya_node_original, K.maya_offset = nil, nil, nil

	if node and original then
		node._offset_position = original
	end
end

function PLAY.dog_name(eid)
	local name = K.dog_names[eid]

	if name then
		return name
	end

	local puppet = P.get(eid)
	local owner = puppet and puppet.owner_eid

	if not owner then
		return ""
	end

	local info = PLAY.roster_of(entity_meta[owner])
	local profile = info and info.profile
	local companion = type(profile) == "table" and rawget(profile, "companion") or nil
	local dog = type(companion) == "table" and rawget(companion, "name") or nil
	local owner_name = PLAY.follow_name(owner)

	if type(dog) == "string" and dog ~= "" then
		name = dog .. " (" .. owner_name .. ")"
	else
		name = mod:localize("dog_of", owner_name)
	end

	K.dog_names[eid] = name

	return name
end

function PLAY.leave_dog()
	PLAY.dog_eid = nil
	K.dog_owner = nil

	PLAY.show_dog()
end

function PLAY.leave_gone_dog()
	local owner = K.dog_owner
	local own = PLAY.pov and PLAY.pov.eid

	if owner and owner ~= own and P.get(owner) and PLAY.set_pov("follow", owner) then
		return
	end

	PLAY.set_pov("first_person")
end

function PLAY.hide_dog(eid)
	if K.dog_hidden == eid then
		return
	end

	PLAY.show_dog()

	local puppet = P.get(eid)

	if not puppet or not puppet.unit then
		return
	end

	local shown = puppet.visible ~= false

	if P.set_visible(eid, false) then
		K.dog_hidden = eid
		K.dog_shown = shown
	end
end

function PLAY.show_dog()
	local eid = K.dog_hidden

	if not eid then
		return
	end

	K.dog_hidden = nil

	P.set_visible(eid, K.dog_shown ~= false)
end

function PLAY.update_dog_body()
	if PLAY.dog_eid and PLAY.view_style == nil then
		PLAY.hide_dog(PLAY.dog_eid)
	elseif K.dog_hidden then
		PLAY.show_dog()
	end
end

function PLAY.dog_head(unit)
	local node = K.dog_heads[unit]

	if node == nil then
		node = Unit.has_node(unit, K.dog_head_node) and Unit.node(unit, K.dog_head_node) or false
		K.dog_heads[unit] = node
	end

	return node or nil
end

function PLAY.dog_eye_direction(rotation)
	return Quaternion.right(rotation)
end

function PLAY.drive_dog_cam(dt)
	local eid = PLAY.dog_eid
	local puppet = P.get(eid)

	if not puppet then
		PLAY.leave_gone_dog()

		return
	end

	local unit = puppet.unit
	local world = PLAY.viewport_world

	if not unit or not Unit.alive(unit) or not world or not SU.camera then
		return
	end

	local viewport = SU.world.global_free_flight_viewport(world)
	local x, y, z = P.interpolated_position(eid, PLAY.alpha or 0)

	if not viewport or not x then
		return
	end

	local view = K.dog_view
	local root = Unit.world_position(unit, 1)
	local body_yaw = Quaternion.yaw(Unit.world_rotation(unit, 1))

	if view.ready then
		local delta = (body_yaw - view.body_yaw + math.pi) % (2 * math.pi) - math.pi

		view.body_yaw = view.body_yaw + delta * (1 - math.exp(-dt / K.dog_turn_smooth))
	else
		view.body_yaw = body_yaw
	end

	local head = PLAY.dog_head(unit)
	local position, rotation

	if PLAY.view_style == nil and head then
		local eye = Unit.world_position(unit, head)
		local look = PLAY.dog_eye_direction(Unit.world_rotation(unit, head))
		local fx, fy, fz = Vector3.x(look), Vector3.y(look), Vector3.z(look)

		if view.ready then
			local f = 1 - math.exp(-dt / K.dog_eye_smooth)

			fx = view.fx + (fx - view.fx) * f
			fy = view.fy + (fy - view.fy) * f
			fz = view.fz + (fz - view.fz) * f
		end

		local length = math.sqrt(fx * fx + fy * fy + fz * fz)

		if length > 0.001 then
			view.fx, view.fy, view.fz = fx / length, fy / length, fz / length
		end

		local reach = K.dog_eye_forward

		position = Vector3(x + Vector3.x(eye) - Vector3.x(root) + view.fx * reach, y + Vector3.y(eye) - Vector3.y(root) + view.fy * reach,
			z + Vector3.z(eye) - Vector3.z(root) + view.fz * reach)
		rotation = Quaternion.look(Vector3(view.fx, view.fy, view.fz), Vector3.up())
		view.yaw = math.atan2(-view.fx, view.fy)
		view.pitch = math.asin(math.max(-1, math.min(1, view.fz)))
	else
		local yaw, pitch

		if PLAY.view_style == "maya" then
			if K.maya_yaw == nil then
				K.maya_yaw, K.maya_pitch = view.yaw, view.pitch
			end

			PLAY.orbit_with_mouse()

			yaw, pitch = K.maya_yaw, K.maya_pitch
		else
			yaw, pitch = view.body_yaw, K.dog_chase_pitch
		end

		local cos_pitch = math.cos(pitch)
		local dx, dy, dz = -math.sin(yaw) * cos_pitch, math.cos(yaw) * cos_pitch, math.sin(pitch)
		local distance = K.dog_distance or K.dog_distance_default

		position = Vector3(x - dx * distance, y - dy * distance, z + K.dog_target_height - dz * distance)
		rotation = Quaternion.look(Vector3(dx, dy, dz), Vector3.up())
		view.yaw, view.pitch = yaw, pitch
		view.fx, view.fy, view.fz = dx, dy, dz
	end

	view.ready = true

	local cam = SU.viewport.camera(viewport)

	PLAY.apply_cam_zoom(cam, 1)
	PLAY.place_spectator_camera(world, cam, position, rotation)
end

function PLAY.exit_free_cam()
	PLAY.close_spectator_viewport()
	PLAY.show_pov_body()
end

K.coherency_direct = {}
K.coherency_left = {}
K.coherency_members = {}
K.coherency_member = {}
K.coherency_group = {}
K.coherency_dogs = {}
K.coherency_settings_of = {}
K.coherency_plain = { modifier = 1, stickiness_time = 0, no_limit = false, dog_counts = false }

local function coherency_root(eid)
	local group = K.coherency_group

	while group[eid] ~= eid do
		group[eid] = group[group[eid]]
		eid = group[eid]
	end

	return eid
end

function PLAY.coherency_settings_for(meta)
	local info = PLAY.roster_of(meta)
	local profile = info and info.profile

	return HL and profile and HL.coherency_profile(profile) or K.coherency_plain
end

function PLAY.forget_coherency()
	for _, set in pairs(K.coherency_direct) do
		for other in pairs(set) do
			set[other] = nil
		end
	end

	for _, set in pairs(K.coherency_left) do
		for other in pairs(set) do
			set[other] = nil
		end
	end
end

function PLAY.work_out_coherency()
	local now = PLAY.time or 0
	local at = K.coherency_at

	if at == now and not K.coherency_reset then
		return
	end

	local step = at and now - at or 0

	if K.coherency_reset or step < 0 then
		PLAY.forget_coherency()

		K.coherency_reset = nil
		step = 0
	end

	K.coherency_at = now
	K.coherency_base = K.coherency_base or require("scripts/settings/player_character/player_character_constants").coherency

	local base = K.coherency_base
	local members, member, settings_of, group = K.coherency_members, K.coherency_member, K.coherency_settings_of, K.coherency_group
	local n = 0

	for eid in pairs(member) do
		member[eid] = nil
	end

	for eid in pairs(group) do
		group[eid] = nil
	end

	for i = 1, #player_eids do
		local eid = player_eids[i]
		local meta = entity_meta[eid]

		if meta and meta.state ~= "dead" and meta.fx_x and (meta.is_viewer or P.unit_of(eid)) then
			n = n + 1
			members[n] = eid
			member[eid] = true
			settings_of[eid] = PLAY.coherency_settings_for(meta)
		end
	end

	for owner, dog in pairs(PLAY.dogs_by_owner(K.coherency_dogs)) do
		local settings = member[owner] and settings_of[owner]
		local meta = entity_meta[dog]

		if settings and settings.dog_counts and meta and meta.fx_x then
			n = n + 1
			members[n] = dog
			member[dog] = true
			settings_of[dog] = settings
		end
	end

	for i = #members, n + 1, -1 do
		members[i] = nil
	end

	for i = 1, n do
		group[members[i]] = members[i]
	end

	for i = 1, n do
		local a = members[i]
		local ma = entity_meta[a]
		local settings = settings_of[a]
		local radius = base.radius * settings.modifier
		local limit = not settings.no_limit and base.stickiness_limit * settings.modifier or nil
		local hold = base.stickiness_time + settings.stickiness_time
		local direct = K.coherency_direct[a]
		local left = K.coherency_left[a]

		if not direct then
			direct = {}
			left = {}
			K.coherency_direct[a] = direct
			K.coherency_left[a] = left
		end

		for b in pairs(direct) do
			if not member[b] then
				direct[b] = nil
				left[b] = nil
			end
		end

		for j = 1, n do
			local b = members[j]

			if b ~= a then
				local mb = entity_meta[b]
				local dx, dy, dz = mb.fx_x - ma.fx_x, mb.fx_y - ma.fx_y, mb.fx_z - ma.fx_z
				local distance_squared = dx * dx + dy * dy + dz * dz

				if distance_squared <= radius * radius then
					direct[b] = true
				elseif direct[b] then
					local time = (left[b] or 0) + step

					if time > hold or (limit and distance_squared > limit * limit) then
						direct[b] = nil
						left[b] = nil
					else
						left[b] = time
					end
				end
			end
		end

		for b in pairs(direct) do
			local root_a, root_b = coherency_root(a), coherency_root(b)

			if root_a ~= root_b then
				group[root_a] = root_b
			end
		end
	end
end

function PLAY.coherency_unit(eid, you, local_unit)
	if eid == you and local_unit then
		return local_unit
	end

	local unit = P.unit_of(eid)

	return unit and Unit.alive(unit) and unit or nil
end

function PLAY.row_coherency(eid, r)
	local units = r.coherency_units

	if not units then
		units = {}
		r.coherency_units = units
	end

	for unit in pairs(units) do
		units[unit] = nil
	end

	local you = PLAY.view_eid()
	local player = you and local_player_safe()
	local local_unit = player and player.player_unit
	local n = 0

	if local_unit and not Unit.alive(local_unit) then
		local_unit = nil
	end

	if PLAY.meta and PLAY.meta.records_coherency then
		local meta = entity_meta[eid]
		local eids = meta and meta.coherency_eids

		for i = 1, eids and #eids or 0 do
			local unit = PLAY.coherency_unit(eids[i], you, local_unit)

			if unit and not units[unit] then
				units[unit] = true
				n = n + 1
			end
		end
	else
		PLAY.work_out_coherency()

		if K.coherency_member[eid] then
			local root = coherency_root(eid)
			local members = K.coherency_members

			for i = 1, #members do
				local other = members[i]

				if coherency_root(other) == root then
					local unit = PLAY.coherency_unit(other, you, local_unit)

					if unit and not units[unit] then
						units[unit] = true
						n = n + 1
					end
				end
			end
		end
	end

	r.coherency_n = n
end

local hud_rows_cache = {}
local hud_order = {}

K.hud_row_tables = {}

local function row_for(eid)
	local meta = entity_meta[eid] or {}
	local info = PLAY.roster_of(meta)
	local view_eid = PLAY.view_eid()
	local is_focus = nil

	if view_eid ~= nil then
		is_focus = eid == view_eid
	end
	local slot = meta.slot or (info and info.slot)
	local state = meta.state
	local dodge_left, dodge_max, dodge_cooldown, dodge_dodging, dodge_sliding = meta.dodge_left, meta.dodge_max,
		meta.dodge_cooldown, meta.dodge_dodging, meta.dodge_sliding

	if is_focus and not meta.dodge_recorded then
		dodge_left, dodge_max, dodge_cooldown, dodge_dodging, dodge_sliding = PLAY.rebuilt_dodge(eid, meta)
	end

	local r = K.hud_row_tables[eid]

	if not r then
		r = {}
		K.hud_row_tables[eid] = r
	end

	r.eid = eid
	r.slot = slot
	r.info = info
	r.roster_index = meta.roster_index
	r.is_viewer = meta.is_viewer or (info and info.is_local) or nil
	r.is_focus = is_focus
	r.is_local_player = meta.is_viewer or meta.is_local or (info and info.is_local) or nil
	r.name = (info and info.name) or meta.player_name or mod:localize("player_fallback", tostring(slot or eid))
	r.state = state
	r.state_age = meta.state_time and PLAY.time - meta.state_time or 0
	r.wounds = meta.wounds or 0
	r.corruption = meta.corruption
	r.peril = meta.peril
	r.stamina = meta.stamina
	r.stamina_max = (meta.is_local or meta.is_viewer) and meta.stamina_max or PLAY.body_stamina_max(eid, meta)
	r.buffs = meta.buffs
	r.buffs_revision = meta.buffs_revision
	r.buff_clock = PLAY.time
	r.action_template = meta.action_template
	r.action_name = meta.action_name
	r.alt_fire = meta.alt_fire
	r.crouching = meta.crouching
	r.dodge_left = dodge_left
	r.dodge_max = dodge_max
	r.dodge_cooldown = dodge_cooldown
	r.dodge_dodging = dodge_dodging
	r.dodge_sliding = dodge_sliding
	r.stamina_blocking = meta.stamina_blocking
	r.carried = meta.carried
	r.stamina_sprinting = meta.stamina_sprinting
	r.health = meta.health or 0
	r.max_health = meta.max_health
	r.golden_health = meta.golden_health or 0
	r.max_golden_health = meta.max_golden_health or 0
	r.toughness = meta.toughness or 0
	r.max_toughness = meta.max_toughness
	r.max_toughness_visual = meta.max_toughness_visual
	r.clip = meta.clip or 0
	r.reserve = meta.reserve or 0
	r.slot_ammo = meta.slot_ammo
	r.specials = meta.specials
	r.charge = PLAY.row_charge(meta)
	r.charge_max = meta.charge_max
	r.aim_recorded = PLAY.aim_recorded()
	r.aim_clock = PLAY.time
	r.spread_pitch = meta.spread_pitch
	r.spread_yaw = meta.spread_yaw
	r.recoil_pitch = meta.recoil_pitch
	r.recoil_yaw = meta.recoil_yaw
	r.sway_x = meta.sway_x
	r.sway_y = meta.sway_y
	r.suppression = meta.suppression
	r.recoil_template = meta.recoil_template
	r.sway_template = meta.sway_template
	r.heat_sound = meta.heat_sound
	r.wielded = meta.wielded_slot
	r.templates = meta.templates
	r.ability_cd = meta.ability_cd or 0
	r.ability_full = meta.ability_full or 0
	r.faith_max = meta.faith_max
	r.faith_cost = meta.faith_cost
	r.faith_grenade_cost = meta.faith_grenade_cost
	r.ability_max = PLAY.max_ability_charges(meta)
	r.ability_charges = meta.ability_charges or 0
	r.grenade_charges = meta.grenade_charges or 0
	PLAY.row_coherency(eid, r)
	r.dead = state == "dead"
	r.respawn_in = meta.respawn_in
	r.interaction = meta.interaction

	return r
end

local function hud_slot_first(a, b)
	local sa = (entity_meta[a] and entity_meta[a].slot) or 99
	local sb = (entity_meta[b] and entity_meta[b].slot) or 99

	if sa == sb then
		return a < b
	end

	return sa < sb
end

function PLAY.hud_rows()
	for i = #hud_rows_cache, 1, -1 do
		hud_rows_cache[i] = nil
	end

	if PLAY.state ~= "playing" then
		return hud_rows_cache
	end

	local ordered = hud_order

	for i = #ordered, 1, -1 do
		ordered[i] = nil
	end

	for i = 1, #player_eids do
		local eid = player_eids[i]

		if entity_meta[eid] then
			ordered[#ordered + 1] = eid
		end
	end

	table.sort(ordered, hud_slot_first)

	for i = 1, #ordered do
		hud_rows_cache[i] = row_for(ordered[i])
	end

	return hud_rows_cache
end

function PLAY.hud_focus()
	if PLAY.state ~= "playing" then
		return nil
	end

	local eid = PLAY.view_eid()

	if not eid or not entity_meta[eid] then
		local rows = PLAY.hud_rows()

		return rows[1]
	end

	return row_for(eid)
end

return PLAY

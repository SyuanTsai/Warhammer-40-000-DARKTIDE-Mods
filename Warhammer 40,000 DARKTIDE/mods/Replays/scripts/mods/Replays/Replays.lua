local mod = get_mod("Replays")

mod.version = "1.2.0"

mod.rec = mod.rec or {}

local BASE = "Replays/scripts/mods/Replays/"

mod.rec.const = mod:io_dofile(BASE .. "rec_const")
mod.rec.buffer = mod:io_dofile(BASE .. "rec_buffer")
mod.rec.fs = mod:io_dofile(BASE .. "rec_fs")
mod.rec.serialize = mod:io_dofile(BASE .. "rec_serialize")
mod.rec.debug = mod:io_dofile(BASE .. "rec_debug")

local C = mod.rec.const
local FS = mod.rec.fs

mod.rec.ready = mod.rec.buffer ~= nil and FS.available

if mod.rec.ready then
	mod.rec.writer = mod:io_dofile(BASE .. "rec_writer")
	mod.rec.reader = mod:io_dofile(BASE .. "rec_reader")
	mod.rec.voice = mod:io_dofile(BASE .. "rec_voice")
	mod.rec.capture = mod:io_dofile(BASE .. "rec_capture")
	mod.rec.hooks = mod:io_dofile(BASE .. "rec_hooks")
	mod.rec.recorder = mod:io_dofile(BASE .. "rec_recorder")
	mod.rec.puppets = mod:io_dofile(BASE .. "rec_puppets")
	mod.rec.hudlink = mod:io_dofile(BASE .. "rec_hudlink")
	mod.rec.spectate = mod:io_dofile(BASE .. "rec_spectate")
	mod.rec.world = mod:io_dofile(BASE .. "rec_world")
	mod.rec.levelstate = mod:io_dofile(BASE .. "rec_levelstate")
	mod.rec.playback = mod:io_dofile(BASE .. "rec_playback")
	mod.rec.ui = mod:io_dofile(BASE .. "rec_ui")
	mod.rec.keys = mod:io_dofile(BASE .. "rec_keys")
	mod.rec.markers = mod:io_dofile(BASE .. "rec_markers")
	mod.rec.menu = mod:io_dofile(BASE .. "rec_menu")
	mod.rec.clip = mod:io_dofile(BASE .. "rec_clip")
	mod.rec.bar = mod:io_dofile(BASE .. "rec_bar")
	mod.rec.wheel = mod:io_dofile(BASE .. "rec_wheel")
	mod:add_require_path(BASE .. "rec_menu_element")
	mod.rec.search = mod:io_dofile(BASE .. "rec_search")
	mod.rec.browser = mod:io_dofile(BASE .. "rec_browser")
	mod.rec.card = mod:io_dofile(BASE .. "rec_card")
	mod:add_require_path(BASE .. "rec_browser_view")
	mod:add_require_path(BASE .. "rec_build_view")
	mod.rec.compat = mod:io_dofile(BASE .. "rec_compat")
end

local REC = mod.rec.recorder
local PLAY = mod.rec.playback
local UI = mod.rec.ui
local MENU = mod.rec.menu
local BAR = mod.rec.bar
local MARKERS = mod.rec.markers
local CLIP = mod.rec.clip

local settings = {}
local pending_autostart = false
local manual_stop = false
local manual_start = false
local started_manually = false
local autostart_attempts = 0
local intro_waited = 0
local in_gameplay = false

local NON_MISSION_MODES = {
	hub = true,
	prologue_hub = true,
	training_grounds = true,
	shooting_range = true,
}

local function default_dir()
	local base = FS.appdata_dir()

	if not base then
		return nil
	end

	return base .. "/" .. C.DEMO_DIR_NAME
end

local FIXED_SETTINGS = {
	keyframe_period = 2,
	auto_delete_below = 300,
}

local function folder_cap(setting_id)
	local browser = mod.rec.browser

	if not browser then
		return 0
	end

	local typed = mod:get(setting_id)
	local shown = browser.folder_cap_text(typed)

	if typed ~= shown then
		mod:set(setting_id, shown, false)
	end

	return browser.folder_cap_mb(typed)
end

local function refresh_settings()
	for key, value in pairs(FIXED_SETTINGS) do
		settings[key] = value
	end

	settings.auto_record = mod:get("auto_record")
	settings.notify_record = mod:get("notify_record")
	settings.auto_delete = mod:get("auto_delete") == true
	settings.player_outlines = mod:get("player_outlines") == true
	settings.playback_menu_mode = mod:get("playback_menu_mode")
	settings.playback_menu = settings.playback_menu_mode == "legacy"
	settings.companion_spectating = mod:get("companion_spectating") ~= false
	settings.free_cam_speed = mod:get("free_cam_speed")
	settings.zoom_in_keys = mod:get("zoom_in_keybind")
	settings.zoom_out_keys = mod:get("zoom_out_keybind")
	settings.clip_length = CLIP and CLIP.length_seconds(mod:get("clip_length"))

	settings.max_folder_mb = folder_cap("max_folder_size")
	settings.max_clips_folder_mb = folder_cap("max_clips_folder_size")

	local dir = mod:get("demo_dir")

	if type(dir) ~= "string" or dir == "" then
		dir = default_dir()
	else
		dir = FS.normalize(dir)
	end

	settings.dir = dir

	if REC then
		REC.configure({
			dir = dir,
			keyframe_period = settings.keyframe_period,
		})
	end

	if PLAY then
		PLAY.configure(settings)
	end
end

mod.settings = settings

mod.is_playback_active = function()
	if not PLAY then
		return false
	end

	return PLAY.is_active()
end

mod.is_recording = function()
	return REC ~= nil and REC.active == true
end

local function notify(msg)
	if settings.notify_record ~= false then
		mod:notify(msg)
	end
end

local function game_mode_name()
	local state = Managers.state

	if not state or not state.game_mode then
		return nil
	end

	return state.game_mode:game_mode_name()
end

local function is_recordable_mission()
	local name = game_mode_name()

	if not name then
		return false
	end

	return not NON_MISSION_MODES[name]
end

local function auto_record_filtered()
	return REC ~= nil and REC.filter_disabled(REC.current_difficulty_filter_key())
end

local function discard_recording(path, name, seconds)
	FS.remove(path)

	if FS.exists(path) then
		return false
	end

	REC.index_remove(name)
	notify(mod:localize("notify_discarded", tostring(name), math.floor(seconds / 60), math.floor(seconds % 60)))

	return true
end

local function announce_saved(name, size, seconds)
	local mb = size and (size / 1048576) or 0

	notify(mod:localize("notify_saved", tostring(name), seconds, mb))

	mod.trim_replays_folder(name)
end

local function recording_saved(ok, path, size, seconds)
	if not ok then
		return
	end

	local name = REC.filename or path
	local clips = CLIP and CLIP.queue_marks(path) or 0

	seconds = seconds or 0

	if settings.auto_delete and not started_manually and seconds < settings.auto_delete_below then
		if clips > 0 then
			CLIP.when_cut(path, function(all_saved)
				if not all_saved or not discard_recording(path, name, seconds) then
					announce_saved(name, size, seconds)
				end
			end)

			return
		end

		if discard_recording(path, name, seconds) then
			return
		end
	end

	announce_saved(name, size, seconds)
end

mod.trim_clips_folder = function(newest)
	local browser = mod.rec.browser
	local cap = settings.max_clips_folder_mb or 0
	local dir = CLIP and CLIP.dir(settings.dir)

	if not browser or cap <= 0 or not dir then
		return 0
	end

	local keep = {}

	if type(newest) == "string" then
		keep[newest] = true
	end

	local removed = browser.enforce_folder_cap(dir, cap, keep)

	if #removed > 0 then
		notify(mod:localize(#removed == 1 and "notify_clips_trimmed_one" or "notify_clips_trimmed", cap, #removed))
	end

	return #removed
end

mod.trim_replays_folder = function(newest)
	local browser = mod.rec.browser
	local cap = settings.max_folder_mb or 0

	if not browser or cap <= 0 or not settings.dir then
		return 0
	end

	local keep = {}

	if type(newest) == "string" then
		keep[newest] = true
	end

	local removed = browser.enforce_folder_cap(settings.dir, cap, keep)

	for i = 1, #removed do
		REC.index_remove(removed[i])
	end

	if #removed > 0 then
		notify(mod:localize(#removed == 1 and "notify_folder_trimmed_one" or "notify_folder_trimmed", cap, #removed))
	end

	return #removed
end

local function stop_recording(reason)
	if not REC then
		return
	end

	if REC.held then
		return recording_saved(REC.finish_held(nil))
	end

	if not REC.active then
		return
	end

	return recording_saved(REC.stop(reason))
end

local function hold_recording(reason)
	if REC and REC.active then
		REC.stop(reason, true)
	end
end

local function release_recording(outcome)
	if REC and REC.held then
		recording_saved(REC.finish_held(outcome))
	end
end

local function start_recording(reason)
	if not mod.rec.ready then
		mod:echo(mod:localize("error"))

		return false
	end

	if PLAY and PLAY.is_active() then
		return false
	end

	local ok, result = REC.start(reason)

	if ok then
		started_manually = reason == "manual"

		if CLIP then
			CLIP.marks = {}
		end

		notify(mod:localize("notify_started", tostring(result)))
	elseif reason == "manual" then
		mod:echo(mod:localize("chat_cannot_record", tostring(result)))
	end

	return ok
end

mod.toggle_record = function()
	if not mod.rec.ready then
		mod:echo(mod:localize("error"))

		return
	end

	if REC.active or REC.held then
		manual_stop = true

		stop_recording("manual")
	else
		manual_stop = false
		pending_autostart = false

		if in_gameplay then
			manual_start = true
		else
			start_recording("manual")
		end
	end
end

mod.save_clip = function()
	if not CLIP or not REC or not REC.active then
		return
	end

	local mark = CLIP.mark(REC, settings.dir, settings.clip_length)

	if mark then
		notify(mod:localize("notify_clip_marked", tostring(mark.name), mark.to - mark.from))
	end
end

local function replay_keys_ready()
	return PLAY ~= nil and PLAY.keys_ready()
end

mod.playback_toggle_pause = function()
	if replay_keys_ready() then
		PLAY.toggle_pause()
	end
end

mod.playback_speed_up = function()
	if replay_keys_ready() then
		mod:notify(mod:localize("notify_speed", tostring(PLAY.step_speed(1))))
	end
end

mod.playback_speed_down = function()
	if replay_keys_ready() then
		mod:notify(mod:localize("notify_speed", tostring(PLAY.step_speed(-1))))
	end
end

local skip_hold = { key = nil, seconds = 0, wait = 0 }

local function hold_skip(key, held, seconds)
	if not held then
		if skip_hold.key == key then
			skip_hold.key = nil
		end

		return
	end

	if not replay_keys_ready() then
		return
	end

	skip_hold.key = key
	skip_hold.seconds = seconds
	skip_hold.wait = BAR.REPEAT_DELAY

	PLAY.skip(seconds)
end

local function repeat_held_skip(dt)
	if not skip_hold.key then
		return
	end

	if not replay_keys_ready() then
		skip_hold.key = nil

		return
	end

	skip_hold.wait = skip_hold.wait - (tonumber(dt) or 0)

	if skip_hold.wait <= 0 then
		skip_hold.wait = skip_hold.wait + BAR.REPEAT_SKIP_EVERY

		PLAY.skip(skip_hold.seconds)
	end
end

mod.playback_forward_10 = function(held)
	hold_skip("forward_10", held, PLAY and PLAY.key_down("sprinting") == 1 and 60 or 10)
end

mod.playback_forward_60 = function(held)
	hold_skip("forward_60", held, 60)
end

mod.playback_back_10 = function(held)
	hold_skip("back_10", held, PLAY and PLAY.key_down("sprinting") == 1 and -60 or -10)
end

mod.playback_back_60 = function(held)
	hold_skip("back_60", held, -60)
end

mod.playback_clip = function()
	if CLIP and replay_keys_ready() then
		CLIP.toggle()
	end
end

mod.playback_previous_player = function()
	if replay_keys_ready() then
		PLAY.cycle_pov(-1)
	end
end

mod.playback_next_player = function()
	if replay_keys_ready() then
		PLAY.cycle_pov(1)
	end
end

mod.playback_jump_player_1 = function()
	if replay_keys_ready() then
		PLAY.jump_to_slot(1, Application.time_since_launch())
	end
end

mod.playback_jump_player_2 = function()
	if replay_keys_ready() then
		PLAY.jump_to_slot(2, Application.time_since_launch())
	end
end

mod.playback_jump_player_3 = function()
	if replay_keys_ready() then
		PLAY.jump_to_slot(3, Application.time_since_launch())
	end
end

mod.playback_jump_player_4 = function()
	if replay_keys_ready() then
		PLAY.jump_to_slot(4, Application.time_since_launch())
	end
end

mod.flip_outlines = function()
	local on = mod:get("player_outlines") ~= true

	mod:set("player_outlines", on, true)

	return on
end

mod.playback_toggle_outlines = function()
	if not replay_keys_ready() then
		return
	end

	local on = mod.flip_outlines()

	mod:notify(mod:localize(on and "notify_outlines_on" or "notify_outlines_off"))
end

mod.playback_toggle_free_cam = function()
	if not replay_keys_ready() then
		return
	end

	if BAR and BAR.is_new() then
		BAR.toggle_free_cam()

		return
	end

	if MENU and not PLAY.in_free_cam() then
		MENU.close_with_notice()
	end

	PLAY.toggle_free_cam()
end

mod.playback_toggle_third_person = function()
	if not replay_keys_ready() then
		return
	end

	if BAR and BAR.is_new() then
		BAR.toggle_third_person()
	else
		PLAY.cycle_view_style()
	end
end

mod.playback_view_first_person = function()
	if replay_keys_ready() then
		PLAY.choose_view_style(nil)
	end
end

mod.playback_view_third_person = function()
	if replay_keys_ready() then
		PLAY.choose_view_style("third")
	end
end

mod.playback_view_mayamode = function()
	if replay_keys_ready() then
		PLAY.choose_view_style("maya")
	end
end

mod.playback_zoom_in = function(held)
	if PLAY then
		PLAY.zoom_key("in", held == true)
	end
end

mod.playback_zoom_out = function(held)
	if PLAY then
		PLAY.zoom_key("out", held == true)
	end
end

mod.playback_free_cam_up = function(held)
	if PLAY then
		PLAY.set_free_cam_lift("up", held == true)
	end
end

mod.playback_free_cam_down = function(held)
	if PLAY then
		PLAY.set_free_cam_lift("down", held == true)
	end
end

mod.playback_toggle_hud = function()
	if UI and replay_keys_ready() then
		UI.toggle_hud()
	end
end

mod.playback_toggle_menu = function()
	if not replay_keys_ready() then
		return
	end

	if BAR and BAR.is_new() then
		BAR.menu_key()
	elseif MENU then
		MENU.toggle()
	end
end

mod.playback_toggle_cursor = function()
	if BAR and replay_keys_ready() then
		BAR.toggle_cursor()
	end
end

mod.playback_toggle_bookmark = function()
	if MENU and replay_keys_ready() then
		MENU.toggle_bookmark()
	end
end

mod.playback_previous_bookmark = function()
	if MENU and replay_keys_ready() then
		MENU.jump_bookmark(-1)
	end
end

mod.playback_next_bookmark = function()
	if MENU and replay_keys_ready() then
		MENU.jump_bookmark(1)
	end
end

mod.BROWSER_VIEW = "replays_browser_view"
mod.BROWSER_MODES = {
	hub = true,
	prologue_hub = true,
	shooting_range = true,
	training_grounds = true,
}

mod.BROWSER_PACKAGES = {
	"packages/ui/views/mission_board_view/mission_board_view",
	"packages/ui/views/group_finder_view/group_finder_view",
}

mod.pin_browser_packages = function()
	local packages = Managers.package
	local pins = mod:persistent_table("replays_browser_pins")
	local held = 0

	if not packages then
		return held
	end

	for i = 1, #mod.BROWSER_PACKAGES do
		local name = mod.BROWSER_PACKAGES[i]

		if pins[name] == nil then
			pins[name] = packages:load(name, "Replays", nil)
		end

		if pins[name] ~= nil then
			held = held + 1
		end
	end

	return held
end

mod.toggle_browser = function()
	local ui = Managers.ui

	if not ui or not mod.rec.browser then
		return
	end

	if ui:view_active(mod.BROWSER_VIEW) then
		if not mod.rec.browser.typing then
			ui:close_view(mod.BROWSER_VIEW)
		end

		return
	end

	local watching = PLAY ~= nil and PLAY.state == "playing"

	if ui:chat_using_input() or (PLAY and PLAY.state ~= "idle" and not watching) then
		return
	end

	if not watching and not mod.in_main_menu and not mod.BROWSER_MODES[game_mode_name()] then
		mod:notify(mod:localize("browser_not_here"))

		return
	end

	mod.pin_browser_packages()
	ui:open_view(mod.BROWSER_VIEW, nil, nil, nil, nil, {})
end

do
	local UISoundEvents = require("scripts/settings/ui/ui_sound_events")
	local WwiseGameSyncSettings = require("scripts/settings/wwise_game_sync/wwise_game_sync_settings")

	mod:register_view({
		view_name = mod.BROWSER_VIEW,
		view_settings = {
			init_view_function = function()
				return true
			end,
			class = "ReplaysBrowserView",
			path = BASE .. "rec_browser_view",
			package = mod.BROWSER_PACKAGES,
			levels = {
				"content/levels/ui/mission_board_player_journey/mission_board_player_journey",
			},
			disable_game_world = true,
			state_bound = true,
			load_in_hub = true,
			use_transition_ui = true,
			enter_sound_events = {
				UISoundEvents.mission_board_enter,
			},
			exit_sound_events = {
				UISoundEvents.mission_board_exit,
			},
			wwise_states = {
				options = WwiseGameSyncSettings.state_groups.options.ingame_menu,
			},
		},
		view_transitions = {},
		view_options = {
			close_all = false,
			close_previous = false,
		},
	})
end

mod.BUILD_VIEW = "replays_build_view"

do
	local UISoundEvents = require("scripts/settings/ui/ui_sound_events")

	mod:register_view({
		view_name = mod.BUILD_VIEW,
		view_settings = {
			init_view_function = function()
				return true
			end,
			class = "ReplaysBuildView",
			path = BASE .. "rec_build_view",
			package = "packages/ui/views/talent_builder_view/talent_builder_view",
			disable_game_world = true,
			state_bound = true,
			load_in_hub = true,
			enter_sound_events = {
				UISoundEvents.talent_menu_enter,
			},
			exit_sound_events = {
				UISoundEvents.talent_menu_exit,
			},
		},
		view_transitions = {},
		view_options = {
			close_all = false,
			close_previous = false,
		},
	})
end

mod.on_all_mods_loaded = function()
	refresh_settings()
	UI.pin_pictures()

	if REC then
		REC.retire_filter_options()
		REC.filter_show_choice()
	end

	if mod.rec.ready then
		mod.rec.hooks.set_recorder(REC)
		mod.rec.hooks.install_dmf_hooks()
	end

	if PLAY and PLAY.restore_profile then
		PLAY.restore_profile()
	end

	if PLAY and PLAY.install_uptime_guard then
		PLAY.install_uptime_guard()
	end

	if PLAY and PLAY.install_crit_guard then
		PLAY.install_crit_guard()
	end

	if mod.rec.spectate and mod.rec.spectate.install_delete_hook then
		mod.rec.spectate.install_delete_hook()
	end

	if UI then
		UI.install()
		UI.install_hub_hotkeys()
	end

	if mod.rec.compat then
		mod.rec.compat.install()
		mod.rec.compat.on_all_mods_loaded()
	end
end

mod.on_unload = function()
	if PLAY then
		PLAY.clear_chat(0)
	end

	if mod.rec.voice then
		mod.rec.voice.release()
	end
end

mod.on_setting_changed = function(setting_id)
	if REC then
		REC.filter_setting_changed(setting_id)
	end

	if mod.rec.keys then
		mod.rec.keys.changed()
	end

	refresh_settings()
end

if mod.rec.hudlink and mod.rec.hudlink.claim_panel_slots then
	mod.rec.hudlink.claim_panel_slots(mod.rec.hudlink.minimum_panel_slots)
end

mod.in_main_menu = false

mod.on_game_state_changed = function(status, state_name)
	if state_name == "StateMainMenu" then
		mod.in_main_menu = status == "enter"
	end

	if state_name ~= "GameplayStateRun" then
		return
	end

	if status == "enter" then
		in_gameplay = true
		manual_stop = false
		manual_start = false
		autostart_attempts = 0
		intro_waited = 0

		mod.rec.hooks.set_recorder(REC)
		mod.rec.hooks.arm()

		if PLAY then
			PLAY.on_gameplay_enter()
		end

		pending_autostart = settings.auto_record ~= false and not (PLAY and PLAY.is_active())

		if REC then
			REC.preroll_arm(not (PLAY and PLAY.is_active()))
		end
	elseif status == "exit" then
		in_gameplay = false
		pending_autostart = false
		manual_start = false

		if REC then
			REC.preroll_arm(false)
		end

		stop_recording("state_exit")

		if PLAY then
			PLAY.on_gameplay_exit()
		end

		mod.rec.hooks.disarm()
	end
end

if mod.rec.ready then
	mod:hook_safe(CLASS.GameplayStateRun, "post_update", function(self, main_dt, main_t)
		if REC.active then
			if REC.outro_started() then
				hold_recording("outro_" .. REC.outro_outcome())
			else
				mod.rec.voice.record(REC.w)
				REC.update(main_dt)
			end
		elseif manual_start then
			manual_start = false

			start_recording("manual")
		elseif pending_autostart and not manual_stop and REC.intro_pending(intro_waited) then
			intro_waited = intro_waited + (main_dt or 0)
		elseif pending_autostart and not manual_stop then
			autostart_attempts = autostart_attempts + 1

			if autostart_attempts > 900 then
				pending_autostart = false
			elseif is_recordable_mission() and not (PLAY and PLAY.is_active()) then
				if auto_record_filtered() or start_recording("auto") then
					pending_autostart = false
				end
			end
		end

		if PLAY and PLAY.is_active() then
			PLAY.update(main_dt, main_t)
		end
	end)

	mod:hook(CLASS.UIManager, "chat_using_input", function(func, self, ...)
		local browser = mod.rec.browser

		if (browser and browser.typing) or (BAR and BAR.typing()) then
			return true
		end

		return func(self, ...)
	end)

	mod:hook(CLASS.ConstantElementChat, "_start_chatting", function(func, self, ...)
		if BAR and BAR.holds_keys() then
			return
		end

		return func(self, ...)
	end)

	mod:hook(CLASS.GameModeManager, "_set_end_conditions_met", function(func, self, outcome, ...)
		if PLAY and PLAY.is_suppressing and PLAY.is_suppressing() then
			return
		end

		if REC.held then
			release_recording(outcome)
		elseif REC.active then
			stop_recording("mission_end_" .. tostring(outcome))
		end

		pending_autostart = false

		return func(self, outcome, ...)
	end)

	mod:hook(CLASS.CinematicSceneSystem, "play_cutscene", function(func, self, cinematic_name, ...)
		if PLAY and PLAY.is_suppressing and PLAY.is_suppressing()
			and (cinematic_name == "outro_win" or cinematic_name == "outro_fail") then
			return
		end

		if REC.held and (cinematic_name == "outro_win" or cinematic_name == "outro_fail") then
			release_recording(cinematic_name == "outro_win" and "won" or "lost")
		elseif REC.active and (cinematic_name == "outro_win" or cinematic_name == "outro_fail") then
			stop_recording(cinematic_name == "outro_win" and "outro_won" or "outro_lost")
		end

		return func(self, cinematic_name, ...)
	end)
end

mod:command("rec", mod:localize("command_rec"), function()
	mod.toggle_record()
end)

mod.tick_pending_play = function(pending)
	local ui = Managers.ui
	local open = ui and (ui:view_active(mod.BROWSER_VIEW) or ui:is_view_closing(mod.BROWSER_VIEW))

	if open then
		pending.frames = 0

		return false
	end

	pending.frames = pending.frames + 1

	if pending.frames < 10 then
		return false
	end

	mod.pending_play = nil

	if PLAY.state == "playing" then
		PLAY.next_replay = pending

		UI.end_replay()

		return true
	end

	PLAY.request(pending.path, pending.file)

	return true
end

mod.update = function(dt)
	local pending = mod.pending_play

	if pending and PLAY then
		mod.tick_pending_play(pending)
	end

	if PLAY then
		PLAY.tick_outside_gameplay(dt)
	end

	if UI then
		UI.tick(dt)
	end

	if MENU then
		MENU.tick(dt)
	end

	if BAR then
		BAR.tick(dt)
		BAR.bind_auto_keys()
	end

	repeat_held_skip(dt)

	if CLIP then
		CLIP.update()
	end

	if MARKERS and PLAY then
		if PLAY.state == "idle" or not PLAY.reader or not settings.dir then
			if MARKERS.state.file then
				MARKERS.finish()
			end
		else
			if MARKERS.state.file ~= PLAY.filename then
				MARKERS.begin(PLAY.reader, PLAY.filename, MENU.file_dir(PLAY.path, PLAY.filename) or settings.dir, PLAY.roster_name)
			end

			if PLAY.state == "playing" then
				MARKERS.step(MARKERS.PLAY_BUDGET)
			elseif not mod.rec.levelstate.prepare(MARKERS.LOAD_BUDGET) then
				MARKERS.step(MARKERS.LOAD_BUDGET)
			end
		end
	end

	local in_hub = game_mode_name() == "hub"

	if PLAY and PLAY.state == "idle" and settings.dir and in_hub and Managers.ui and not Managers.ui:view_active(mod.BROWSER_VIEW) then
		mod.rec.browser.background_count(settings.dir)
	elseif not in_hub and mod.rec.browser.count.background then
		mod.rec.browser.close_count_job()
	end
end

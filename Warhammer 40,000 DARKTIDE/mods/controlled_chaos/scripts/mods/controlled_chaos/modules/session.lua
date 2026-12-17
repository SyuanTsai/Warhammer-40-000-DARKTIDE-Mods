local mod = get_mod("controlled_chaos")
local cc = mod.cc

local Session = {}

local GAME_MODE = "shooting_range"
local MISSION = "tg_shooting_range"
local CATCH_UP_SECONDS = 8

local _in_meatgrinder = false
local _running = false
local _armed = false
local _catch_up = 0
local _processed = setmetatable({}, { __mode = "k" })
local _launch_requests = setmetatable({}, { __mode = "k" })

--------------------------------------------------------------------------------
-- ENEMIES
--------------------------------------------------------------------------------

local function _process_minion(unit, breed)
	if not cc.gameplay_time() then
		return
	end

	_processed[unit] = true

	if cc.havoc.is_active() then
		cc.guard("minion parity", cc.havoc.apply_minion_parity, unit, breed)
	end

	cc.guard("enemy buffs", cc.enemy_buffs.apply, unit, breed)
end

local function _breed_by_name(breed_name)
	local breeds = cc.require("scripts/settings/breed/breeds")

	return breeds and breed_name ~= nil and rawget(breeds, breed_name) or nil
end

local function _process_spawned(unit, breed_name)
	local breed = cc.unit_breed(unit) or _breed_by_name(breed_name)

	if breed then
		_process_minion(unit, breed)
	end
end

local function _on_minion_spawned(breed_name, unit, ...)
	if unit then
		cc.guard("spawned minion", _process_spawned, unit, breed_name)
	end

	return unit, ...
end

local function _sweep_existing()
	local extension_manager = Managers.state and Managers.state.extension

	if not extension_manager or not extension_manager:has_system("buff_system") then
		return
	end

	local units = extension_manager:system("buff_system"):unit_to_extension_map()

	for unit in pairs(units) do
		local breed = Unit.alive(unit) and cc.unit_breed(unit)

		if breed and cc.enemy_buffs.is_enemy(breed) then
			if not _processed[unit] then
				_process_minion(unit, breed)
			end

			cc.guard("visual override", cc.visual_override.apply_to_existing, unit)
		end
	end
end

--------------------------------------------------------------------------------
-- LIFECYCLE
--------------------------------------------------------------------------------

local function _game_mode_name(manager)
	return manager:game_mode():name()
end

local function _is_meatgrinder()
	local manager = Managers.state and Managers.state.game_mode

	if not manager then
		return false
	end

	local ok, name = pcall(_game_mode_name, manager)

	return ok and name == GAME_MODE
end

local function _start()
	_processed = setmetatable({}, { __mode = "k" })
	_catch_up = 0

	if _armed then
		cc.guard("havoc difficulty", cc.havoc.activate)
	end

	if _armed or cc.enemy_buffs.any_selected() then
		_catch_up = CATCH_UP_SECONDS
	end
end

Session.stop = function()
	if not _running then
		return
	end

	_running = false
	_catch_up = 0
	_processed = setmetatable({}, { __mode = "k" })

	cc.guard("havoc difficulty", cc.havoc.deactivate)
	cc.guard("visual override", cc.visual_override.release)
end

Session.is_running = function()
	return _running
end

Session.refresh_havoc = function()
	if _running then
		cc.havoc.refresh()
	end
end

local function _refresh_state()
	local in_meatgrinder = _is_meatgrinder()

	if _in_meatgrinder and not in_meatgrinder then
		_armed = false
	end

	_in_meatgrinder = in_meatgrinder

	local running = in_meatgrinder and mod:is_enabled()

	if running and not _running then
		_running = true

		_start()
	elseif not running then
		Session.stop()
	end
end

Session.update = function(dt)
	_refresh_state()

	if not _running then
		return
	end

	local visual_ok, visual_ready = cc.guard("visual override", cc.visual_override.update)

	cc.guard("player debuffs", cc.havoc.update)

	if _catch_up > 0 then
		_catch_up = _catch_up - (dt or 0)

		if visual_ready or not visual_ok then
			cc.guard("catch-up", _sweep_existing)
		end
	end
end

--------------------------------------------------------------------------------
-- LAUNCH
--------------------------------------------------------------------------------

Session.request_launch = function(context, havoc)
	if type(context) == "table" then
		_launch_requests[context] = havoc and true or false
	end
end

local function _on_change_mechanism(context)
	if type(context) ~= "table" or context.mission_name ~= MISSION then
		_armed = false

		return
	end

	local request = _launch_requests[context]

	_launch_requests[context] = nil

	if request == nil then
		request = cc.psych_ward_picker.launch_request(context)
	end

	_armed = request == true

	if _armed then
		context.challenge_level = cc.havoc.challenge_for_rank(cc.havoc.configured_rank())
	end
end

Session.register_hooks = function()
	mod:hook("MechanismManager", "change_mechanism", function(func, self, mechanism_name, context, ...)
		cc.guard("launch", _on_change_mechanism, context)

		return func(self, mechanism_name, context, ...)
	end)

	mod:hook("MinionSpawnManager", "spawn_minion", function(func, self, breed_name, ...)
		if _armed and not _running then
			cc.guard("session", _refresh_state)
		end

		if not _running then
			return func(self, breed_name, ...)
		end

		return _on_minion_spawned(breed_name, func(self, breed_name, ...))
	end)
end

return Session

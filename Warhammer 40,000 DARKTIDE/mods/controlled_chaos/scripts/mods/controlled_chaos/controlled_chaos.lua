local mod = get_mod("controlled_chaos")

--------------------------------------------------------------------------------
-- SHARED CONTEXT
--------------------------------------------------------------------------------

local cc = {}

mod.cc = cc

local _reported = {}
local _required = {}

local function _report(label, ok, ...)
	if ok then
		return true, ...
	end

	local message = tostring((...))
	local key = label .. "\n" .. message

	if not _reported[key] then
		_reported[key] = true
		mod:warning("%s: %s", label, message)
	end

	return false
end

cc.guard = function(label, func, ...)
	return _report(label, pcall(func, ...))
end

cc.require = function(path)
	local cached = _required[path]

	if cached then
		return cached
	end

	local ok, result = pcall(require, path)

	if ok and type(result) == "table" then
		_required[path] = result

		return result
	end

	return nil
end

cc.danger_levels = function()
	local settings = cc.require("scripts/settings/difficulty/danger_settings")
	local levels = settings and settings.danger_levels

	if type(levels) == "table" and #levels > 0 then
		return levels
	end

	return nil
end

cc.gameplay_time = function()
	local time_manager = Managers.time

	if time_manager and time_manager.has_timer and time_manager:has_timer("gameplay") then
		return time_manager:time("gameplay")
	end

	return nil
end

cc.unit_breed = function(unit)
	local extension = ScriptUnit.has_extension(unit, "unit_data_system")

	if extension and extension.breed then
		local ok, breed = pcall(extension.breed, extension)

		if ok then
			return breed
		end
	end

	return nil
end

--------------------------------------------------------------------------------
-- MODULES
--------------------------------------------------------------------------------

local MODULE_PATH = "controlled_chaos/scripts/mods/controlled_chaos/modules/"
local MODULE_NAMES = {
	"havoc",
	"enemy_buffs",
	"blight_marks",
	"visual_override",
	"session",
	"terminal_picker",
	"psych_ward_picker",
}

local function _load_modules()
	for i = 1, #MODULE_NAMES do
		local name = MODULE_NAMES[i]
		local module = mod:io_dofile(MODULE_PATH .. name)

		if type(module) ~= "table" then
			mod:error("Controlled Chaos is inactive: its '%s' module failed to load.", name)

			return false
		end

		cc[name] = module
	end

	return true
end

if not _load_modules() then
	return
end

for i = 1, #MODULE_NAMES do
	local module = cc[MODULE_NAMES[i]]

	if module.register_hooks then
		module.register_hooks()
	end
end

--------------------------------------------------------------------------------
-- EVENTS
--------------------------------------------------------------------------------

local function _shutdown()
	cc.guard("session", cc.session.stop)
	cc.guard("terminal picker", cc.terminal_picker.release)
end

mod.on_all_mods_loaded = function()
	cc.guard("havoc label", cc.havoc.setup)
	cc.guard("enemy buffs", cc.enemy_buffs.setup)
	cc.guard("blight marks", cc.blight_marks.setup)
end

mod.update = function(dt)
	cc.guard("update", cc.session.update, dt)
end

mod.on_setting_changed = function(setting_id)
	if setting_id == cc.havoc.LEVEL_SETTING then
		cc.havoc.refresh_label()
		cc.guard("psych ward picker", cc.psych_ward_picker.refresh_label)
		cc.guard("havoc difficulty", cc.session.refresh_havoc)
	elseif cc.enemy_buffs.is_buff_setting(setting_id) then
		cc.enemy_buffs.enforce_exclusive(setting_id)
	elseif cc.blight_marks.is_mark_setting(setting_id) then
		cc.guard("blight marks", cc.blight_marks.setup)
	end
end

mod.on_disabled = function()
	_shutdown()
end

mod.on_unload = function()
	_shutdown()
end

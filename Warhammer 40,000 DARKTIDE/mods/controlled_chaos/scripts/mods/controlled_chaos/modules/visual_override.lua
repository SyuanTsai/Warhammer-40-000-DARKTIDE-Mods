local mod = get_mod("controlled_chaos")
local cc = mod.cc

local VisualOverride = {}

local LABEL = "visual override"
local LOAD_ATTEMPTS = 3

local _instances = setmetatable({}, { __mode = "k" })
local _registered = nil

--------------------------------------------------------------------------------
-- MUTATOR INSTANCE
--------------------------------------------------------------------------------

local function _manager()
	local manager = Managers.state and Managers.state.mutator

	if manager and type(manager._mutators) == "table" then
		return manager
	end

	return nil
end

local function _current()
	local manager = _manager()
	local instance = manager and _registered and manager._mutators[_registered]

	return instance, manager
end

local function _shallow(source)
	local copy = {}

	for key, value in pairs(source) do
		copy[key] = value
	end

	return copy
end

local function _force_deterministic(instance)
	local template = instance._template
	local spawn_buffs = type(template) == "table" and template.random_spawn_buff_templates
	local chances = type(spawn_buffs) == "table" and spawn_buffs.breed_chances

	if type(chances) ~= "table" then
		return
	end

	local always = {}

	for breed_name, chance in pairs(chances) do
		always[breed_name] = cc.enemy_buffs.is_positive_chance(chance) and 1 or 0
	end

	local own_spawn_buffs = _shallow(spawn_buffs)
	local own_template = _shallow(template)

	own_spawn_buffs.breed_chances = always
	own_template.random_spawn_buff_templates = own_spawn_buffs
	instance._template = own_template
end

local function _override_entry(instance, breed)
	local overrides = instance._override_template

	if type(overrides) ~= "table" or type(breed) ~= "table" then
		return nil
	end

	local entry = breed.name and overrides[breed.name]

	if entry == nil and type(breed.tags) == "table" then
		for tag in pairs(breed.tags) do
			if overrides[tag] then
				entry = overrides[tag]

				break
			end
		end
	end

	if entry == nil then
		entry = overrides.default
	end

	return entry
end

local function _entry_fits(instance, unit)
	local loadout = ScriptUnit.has_extension(unit, "visual_loadout_system")
	local entry = loadout and _override_entry(instance, cc.unit_breed(unit))
	local slots = type(entry) == "table" and entry.item_slot_data

	if type(slots) ~= "table" or type(loadout.has_slot) ~= "function" then
		return false
	end

	for slot_name in pairs(slots) do
		if not loadout:has_slot(slot_name) then
			return false
		end
	end

	return true
end

local function _install_fit_guard(instance)
	local apply = instance._change_visual_loadout_equipment

	if type(apply) ~= "function" then
		return
	end

	instance._change_visual_loadout_equipment = function(self, unit, ...)
		local ok, fits = pcall(_entry_fits, self, unit)

		if ok and fits then
			cc.guard(LABEL, apply, self, unit, ...)
		end
	end
end

local function _hold_until_loaded(instance)
	if not instance:is_loading_done() and instance:is_active() then
		instance:deactivate()
	end
end

local function _load(manager, mutator_name)
	if type(manager.load_mutator_from_name) ~= "function" then
		return nil
	end

	cc.guard(LABEL, manager.load_mutator_from_name, manager, mutator_name)

	local instance = manager._mutators[mutator_name]

	if not instance then
		return nil
	end

	cc.guard(LABEL, _force_deterministic, instance)
	cc.guard(LABEL, _install_fit_guard, instance)
	cc.guard(LABEL, _hold_until_loaded, instance)

	return instance
end

local function _ensure()
	local manager = _manager()

	if not manager then
		return
	end

	local wanted = cc.enemy_buffs.selected_visual_mutator()

	if wanted == _registered then
		return
	end

	if _registered then
		manager._mutators[_registered] = nil
		_registered = nil
	end

	if not wanted then
		return
	end

	local instances = _instances[manager]

	if not instances then
		instances = {}
		_instances[manager] = instances
	end

	local entry = instances[wanted]

	if not entry then
		entry = { attempts = 0 }
		instances[wanted] = entry
	end

	if not entry.instance and entry.attempts < LOAD_ATTEMPTS then
		entry.attempts = entry.attempts + 1
		entry.instance = _load(manager, wanted)
	end

	if entry.instance then
		manager._mutators[wanted] = entry.instance
		_registered = wanted
	end
end

--------------------------------------------------------------------------------
-- LIFECYCLE
--------------------------------------------------------------------------------

VisualOverride.is_ready = function()
	local instance = _current()

	if not instance or not instance.is_loading then
		return true
	end

	local ok, loading = pcall(instance.is_loading, instance)

	if not ok or loading then
		return false
	end

	if not instance:is_active() then
		pcall(instance.activate, instance)
	end

	return true
end

VisualOverride.update = function()
	_ensure()

	return VisualOverride.is_ready()
end

VisualOverride.release = function()
	local manager = _manager()

	if manager and _registered then
		manager._mutators[_registered] = nil
	end

	_registered = nil
end

--------------------------------------------------------------------------------
-- EXISTING UNITS
--------------------------------------------------------------------------------

local function _spawn_callback_pending(manager, unit)
	local pending = manager._deferred_callbacks

	if type(pending) ~= "table" then
		return false
	end

	for i = 1, #pending do
		if pending[i].unit == unit then
			return true
		end
	end

	return false
end

VisualOverride.apply_to_existing = function(unit)
	local instance, manager = _current()

	if not instance or not instance._on_minion_unit_spawned or not instance:is_active() then
		return
	end

	if _spawn_callback_pending(manager, unit) then
		return
	end

	local spawn_buffs = type(instance._template) == "table" and instance._template.random_spawn_buff_templates
	local first_buff = type(spawn_buffs) == "table" and type(spawn_buffs.buffs) == "table" and spawn_buffs.buffs[1]
	local buff_extension = first_buff and ScriptUnit.has_extension(unit, "buff_system")

	if not buff_extension or buff_extension:has_buff_using_buff_template(first_buff) then
		return
	end

	if not cc.gameplay_time() then
		return
	end

	instance:_on_minion_unit_spawned(unit)
end

return VisualOverride

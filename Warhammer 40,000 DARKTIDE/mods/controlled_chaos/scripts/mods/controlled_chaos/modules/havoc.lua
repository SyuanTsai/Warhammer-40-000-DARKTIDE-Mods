local mod = get_mod("controlled_chaos")
local cc = mod.cc

local Havoc = {}

--------------------------------------------------------------------------------
-- RANK & LABEL
--------------------------------------------------------------------------------

local MIN_RANK = 1
local MAX_RANK = 40

Havoc.LEVEL_SETTING = "havoc_level"
Havoc.LABEL_KEY = "havoc_training_difficulty_name"
Havoc.ICON = "content/ui/materials/icons/generic/havoc"
Havoc.COLOR = { 255, 180, 50, 210 }

local _label = { en = "Havoc " .. MAX_RANK }

Havoc.configured_rank = function()
	local rank = math.floor((tonumber(mod:get(Havoc.LEVEL_SETTING)) or MAX_RANK) + 0.5)

	if not (rank >= MIN_RANK) then
		return MIN_RANK
	elseif rank > MAX_RANK then
		return MAX_RANK
	end

	return rank
end

Havoc.challenge_for_rank = function(rank)
	if rank <= 10 then
		return 3
	elseif rank <= 20 then
		return 4
	end

	return 5
end

Havoc.resistance_for_rank = function(rank)
	if rank <= 10 then
		return 3
	elseif rank <= 30 then
		return 4
	end

	return 5
end

Havoc.label = function()
	return _label.en
end

Havoc.refresh_label = function()
	_label.en = "Havoc " .. Havoc.configured_rank()
end

Havoc.setup = function()
	mod:add_global_localize_strings({ [Havoc.LABEL_KEY] = _label })
	Havoc.refresh_label()
end

--------------------------------------------------------------------------------
-- MODIFIERS
--------------------------------------------------------------------------------

local _active = false
local _modifiers = {}
local _player_buffs = {}
local _difficulty = nil
local _previous = nil

local function _number(value)
	return type(value) == "number" and value or 0
end

local function _modifier_template(groups, name, tier)
	local group = type(groups) == "table" and groups[name]

	return type(group) == "table" and group[tier] or nil
end

local function _build_modifiers(rank)
	local config = cc.require("scripts/settings/havoc/havoc_modifier_config")
	local settings = cc.require("scripts/settings/havoc_settings")
	local tiers = config and config[rank]
	local modifiers, player_buffs = {}, {}

	if settings and type(tiers) == "table" then
		for name, tier in pairs(tiers) do
			local template = _modifier_template(settings.modifier_templates, name, tier)
				or _modifier_template(settings.positive_modifier_templates, name, tier)

			if type(template) == "table" then
				for key, value in pairs(template) do
					if key == "add_player_buff" then
						player_buffs[#player_buffs + 1] = value
					else
						modifiers[key] = value
					end
				end
			end
		end
	end

	_modifiers, _player_buffs = modifiers, player_buffs
end

local function _apply_difficulty()
	local rank = Havoc.configured_rank()

	_build_modifiers(rank)

	local difficulty = Managers.state and Managers.state.difficulty

	if not difficulty then
		return
	end

	if difficulty ~= _difficulty then
		_difficulty = difficulty
		_previous = { difficulty:get_challenge(), difficulty:get_resistance() }
	end

	difficulty:set_challenge(Havoc.challenge_for_rank(rank))
	difficulty:set_resistance(Havoc.resistance_for_rank(rank))
end

local function _restore_difficulty()
	local difficulty, previous = _difficulty, _previous

	_difficulty, _previous = nil, nil

	if difficulty and previous and Managers.state and Managers.state.difficulty == difficulty then
		difficulty:set_challenge(previous[1])
		difficulty:set_resistance(previous[2])
	end
end

--------------------------------------------------------------------------------
-- PLAYER DEBUFFS
--------------------------------------------------------------------------------

local _debuff_unit = nil
local _debuff_handles = {}

local function _local_player_unit()
	local player_manager = Managers.player

	if not player_manager then
		return nil
	end

	local ok, player = pcall(player_manager.local_player, player_manager, 1)
	local unit = ok and player and player.player_unit

	if unit and Unit.alive(unit) then
		return unit
	end

	return nil
end

local function _remove_player_debuffs()
	local unit, handles = _debuff_unit, _debuff_handles

	_debuff_unit, _debuff_handles = nil, {}

	if not unit or not Unit.alive(unit) then
		return
	end

	local buff_extension = ScriptUnit.has_extension(unit, "buff_system")

	if not buff_extension then
		return
	end

	for i = 1, #handles do
		pcall(buff_extension.remove_externally_controlled_buff, buff_extension, handles[i][1], handles[i][2])
	end
end

Havoc.update = function()
	if not _active or #_player_buffs == 0 then
		return
	end

	local unit = _local_player_unit()

	if not unit or unit == _debuff_unit then
		return
	end

	local buff_extension = ScriptUnit.has_extension(unit, "buff_system")
	local t = buff_extension and cc.gameplay_time()

	if not t then
		return
	end

	local handles = {}

	for i = 1, #_player_buffs do
		local _, local_index, component_index = buff_extension:add_externally_controlled_buff(_player_buffs[i], t)

		if local_index then
			handles[#handles + 1] = { local_index, component_index }
		end
	end

	_debuff_unit, _debuff_handles = unit, handles
end

--------------------------------------------------------------------------------
-- LIFECYCLE
--------------------------------------------------------------------------------

Havoc.is_active = function()
	return _active
end

Havoc.activate = function()
	_active = true

	_apply_difficulty()
end

Havoc.refresh = function()
	if not _active then
		return
	end

	_apply_difficulty()
	_remove_player_debuffs()
	Havoc.update()
end

Havoc.deactivate = function()
	if not _active then
		return
	end

	_active = false

	cc.guard("player debuffs", _remove_player_debuffs)
	cc.guard("havoc difficulty", _restore_difficulty)

	_modifiers, _player_buffs = {}, {}
end

--------------------------------------------------------------------------------
-- ENEMY STATS
--------------------------------------------------------------------------------

local function _add_minion_buff(buff_extension, template_name, t)
	if template_name then
		buff_extension:add_internally_controlled_buff(template_name, t)
	end
end

Havoc.apply_minion_parity = function(unit, breed)
	local tags = type(breed) == "table" and breed.tags
	local buff_extension = tags and ScriptUnit.has_extension(unit, "buff_system")
	local t = buff_extension and cc.gameplay_time()

	if not t then
		return
	end

	if tags.horde then
		local hit_mass = _number(_modifiers.modify_horde_hit_mass)
		local health_extension = hit_mass > 0 and ScriptUnit.has_extension(unit, "health_system")

		if health_extension then
			health_extension:set_hit_mass(health_extension:hit_mass() * (1 + hit_mass))
		end
	end

	if tags.melee then
		_add_minion_buff(buff_extension, _modifiers.melee_minion_attack_speed_buff, t)
		_add_minion_buff(buff_extension, _modifiers.melee_minion_permanent_damage_buff, t)
	end

	if (tags.far or tags.close) and not tags.exclude_for_havoc_speed_buff then
		_add_minion_buff(buff_extension, _modifiers.ranged_minion_attack_speed_buff, t)
	end
end

local function _health_scale(breed_name)
	local breeds = cc.require("scripts/settings/breed/breeds")
	local breed = breeds and breed_name ~= nil and rawget(breeds, breed_name)
	local tags = type(breed) == "table" and breed.tags

	if type(tags) ~= "table" then
		return 1
	end

	local additive = 0

	if tags.elite then
		additive = additive + _number(_modifiers.modify_elite_health)
	end

	if tags.special then
		additive = additive + _number(_modifiers.modify_special_health)
	end

	if tags.interrupter then
		additive = additive + _number(_modifiers.modify_special_health)
	end

	if tags.monster then
		additive = additive + _number(_modifiers.modify_monster_health)
	end

	if tags.horde then
		additive = additive + _number(_modifiers.modify_horde_health)
	end

	return 1 + additive
end

local function _scale_health(breed_name, max_health, ...)
	if type(max_health) == "number" then
		return max_health * _health_scale(breed_name), ...
	end

	return max_health, ...
end

local function _scale_melee_power(power_level, ...)
	if type(power_level) == "number" then
		return power_level * (1 + _number(_modifiers.melee_minion_power_level_modifier)), ...
	end

	return power_level, ...
end

Havoc.register_hooks = function()
	mod:hook("DifficultyManager", "get_minion_max_health", function(func, self, breed_name, ...)
		if not _active then
			return func(self, breed_name, ...)
		end

		return _scale_health(breed_name, func(self, breed_name, ...))
	end)

	mod:hook("DifficultyManager", "get_minion_attack_power_level", function(func, self, breed, attack_type, ...)
		if not _active or attack_type ~= "melee" then
			return func(self, breed, attack_type, ...)
		end

		return _scale_melee_power(func(self, breed, attack_type, ...))
	end)
end

return Havoc

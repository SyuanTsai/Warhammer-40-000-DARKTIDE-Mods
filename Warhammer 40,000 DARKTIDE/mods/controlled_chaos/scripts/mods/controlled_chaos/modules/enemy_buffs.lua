local mod = get_mod("controlled_chaos")
local cc = mod.cc

local EnemyBuffs = {}

--------------------------------------------------------------------------------
-- CATALOGUE
--------------------------------------------------------------------------------

local BUFFS = {
	buff_cranial_corruption = { template = "headshot_parasite_enemies", visual_mutator = "mutator_headshot_parasite_enemies" },
	buff_rotten_armour = { template = "mutator_rotten_armor", visual_mutator = "mutator_rotten_armor" },
	buff_pus_hardened_skin = { template = "havoc_toughened_skin" },
	buff_blight_spreads = { template = "havoc_corrupted_enemies" },
	buff_encroaching_garden = { template = "havoc_encroaching_garden" },
	buff_final_toll = { template = "havoc_enraged_enemies_trigger" },
	buff_rampaging_enemies = { template = "havoc_bolstering" },
	buff_nurgles_blessing = { template = "mutator_minion_nurgle_blessing_tougher" },
	buff_stimm_blue = { template = "mutator_stimmed_minion_blue" },
	buff_stimm_green = { template = "mutator_stimmed_minion_green" },
	buff_stimm_red = { template = "mutator_stimmed_minion_red" },
	buff_stimm_yellow = { template = "mutator_stimmed_minion_yellow" },
}

local VISUAL_SETTINGS = { "buff_cranial_corruption", "buff_rotten_armour" }
local STIMM_SETTINGS = { "buff_stimm_blue", "buff_stimm_green", "buff_stimm_red", "buff_stimm_yellow" }
local EXCLUSIVE_GROUPS = { VISUAL_SETTINGS, STIMM_SETTINGS }

for _, buff in pairs(BUFFS) do
	buff.label = "enemy buff " .. buff.template
end

EnemyBuffs.is_buff_setting = function(setting_id)
	return BUFFS[setting_id] ~= nil
end

EnemyBuffs.any_selected = function()
	for setting_id in pairs(BUFFS) do
		if mod:get(setting_id) then
			return true
		end
	end

	return false
end

EnemyBuffs.selected_visual_mutator = function()
	for i = 1, #VISUAL_SETTINGS do
		if mod:get(VISUAL_SETTINGS[i]) then
			return BUFFS[VISUAL_SETTINGS[i]].visual_mutator
		end
	end

	return nil
end

EnemyBuffs.enforce_exclusive = function(setting_id)
	if not mod:get(setting_id) then
		return
	end

	for i = 1, #EXCLUSIVE_GROUPS do
		local group = EXCLUSIVE_GROUPS[i]
		local is_member = false

		for j = 1, #group do
			is_member = is_member or group[j] == setting_id
		end

		for j = 1, #group do
			if is_member and group[j] ~= setting_id and mod:get(group[j]) then
				mod:set(group[j], false, false)
			end
		end
	end
end

--------------------------------------------------------------------------------
-- ELIGIBILITY
--------------------------------------------------------------------------------

local MUTATOR_TEMPLATE_FILES = {
	"scripts/settings/mutator/templates/mutator_havoc_templates",
	"scripts/settings/mutator/templates/mutator_minion_nurgle_blessing_templates",
}

local _breed_chances = {}
local _ignored_keyword = {}

local function _build_eligibility()
	for i = 1, #MUTATOR_TEMPLATE_FILES do
		local mutator_templates = cc.require(MUTATOR_TEMPLATE_FILES[i])

		for _, mutator_template in pairs(mutator_templates or {}) do
			local spawn_buffs = type(mutator_template) == "table" and mutator_template.random_spawn_buff_templates
			local buffs = type(spawn_buffs) == "table" and spawn_buffs.buffs

			if type(buffs) == "table" then
				for j = 1, #buffs do
					local template_name = buffs[j]

					if type(spawn_buffs.breed_chances) == "table" then
						_breed_chances[template_name] = spawn_buffs.breed_chances
					end

					if spawn_buffs.ignored_buff_keyword then
						_ignored_keyword[template_name] = spawn_buffs.ignored_buff_keyword
					end
				end
			end
		end
	end

	local local_settings = cc.require("scripts/settings/havoc/havoc_mutator_local_settings")
	local stimmed = local_settings and local_settings.mutator_stimmed_minions
	local stimm_chances = type(stimmed) == "table" and stimmed.breed_chances

	if type(stimm_chances) == "table" then
		for i = 1, #STIMM_SETTINGS do
			_breed_chances[BUFFS[STIMM_SETTINGS[i]].template] = stimm_chances
		end
	end
end

local function _is_positive(chance)
	if type(chance) == "table" then
		for i = 1, #chance do
			if _is_positive(chance[i]) then
				return true
			end
		end

		return false
	end

	return type(chance) == "number" and chance > 0
end

EnemyBuffs.is_positive_chance = _is_positive

EnemyBuffs.is_enemy = function(breed)
	local breed_settings = cc.require("scripts/settings/breed/breed_settings")
	local minion_type = breed_settings and type(breed_settings.types) == "table" and breed_settings.types.minion

	return minion_type ~= nil and minion_type ~= false and type(breed) == "table" and breed.breed_type == minion_type
end

--------------------------------------------------------------------------------
-- APPLICATION
--------------------------------------------------------------------------------

local function _add(buff_extension, breed, template_name, t)
	local chances = _breed_chances[template_name]

	if not chances or not _is_positive(chances[breed.name]) then
		return false
	end

	local ignored_keyword = _ignored_keyword[template_name]

	if ignored_keyword and buff_extension:has_keyword(ignored_keyword) then
		return false
	end

	if not buff_extension:is_valid_target(template_name) then
		return false
	end

	buff_extension:add_externally_controlled_buff(template_name, t)

	return true
end

EnemyBuffs.apply = function(unit, breed)
	if not EnemyBuffs.is_enemy(breed) then
		return
	end

	local buff_extension = ScriptUnit.has_extension(unit, "buff_system")
	local t = buff_extension and cc.gameplay_time()

	if not t then
		return
	end

	for pass = 1, 2 do
		local applied = false

		for setting_id, buff in pairs(BUFFS) do
			local keyword_gated = _ignored_keyword[buff.template] ~= nil

			if not buff.visual_mutator and keyword_gated == (pass == 2) and mod:get(setting_id) then
				local ok, added = cc.guard(buff.label, _add, buff_extension, breed, buff.template, t)

				applied = applied or (ok and added)
			end
		end

		if applied then
			buff_extension:_update_stat_buffs_and_keywords(t)
		end
	end
end

--------------------------------------------------------------------------------
-- BUFF CALLBACKS
--------------------------------------------------------------------------------

local RANK_CALLBACKS = {
	havoc_toughened_skin = "start_func",
	havoc_bolstering = "stop_func",
}

local EXTRA_STOP_TEMPLATES = { "havoc_enraged_enemies" }

local HAVOC_STANDIN = {
	get_current_rank = function()
		return cc.havoc.configured_rank()
	end,
}

local function _live_game_mode()
	return Managers.state.game_mode:game_mode()
end

local function _call_as_havoc(func, ...)
	local ok, game_mode = pcall(_live_game_mode)

	if not ok or type(game_mode) ~= "table" or rawget(game_mode, "extension") ~= nil then
		return pcall(func, ...)
	end

	local extension = game_mode.extension

	if type(extension) ~= "function" then
		return pcall(func, ...)
	end

	game_mode.extension = function(self, name)
		local found = extension(self, name)

		if found == nil and name == "havoc" then
			return HAVOC_STANDIN
		end

		return found
	end

	local result = pcall(func, ...)

	game_mode.extension = nil

	return result
end

local function _guarded_callback(func, ...)
	if not cc.session.is_running() then
		return func(...)
	end

	pcall(func, ...)
end

local function _havoc_ranked_callback(func, ...)
	if not cc.session.is_running() then
		return func(...)
	end

	_call_as_havoc(func, ...)
end

local function _hook_buff_callbacks()
	local buff_templates = cc.require("scripts/settings/buff/buff_templates")

	if not buff_templates then
		return
	end

	local hooked = {}

	local function hook(template_name, func_name, handler)
		local template = buff_templates[template_name]
		local id = template_name .. "." .. func_name

		if hooked[id] or type(template) ~= "table" or type(template[func_name]) ~= "function" then
			return
		end

		hooked[id] = true

		mod:hook(template, func_name, handler)
	end

	for template_name, func_name in pairs(RANK_CALLBACKS) do
		hook(template_name, func_name, _havoc_ranked_callback)
	end

	for _, buff in pairs(BUFFS) do
		hook(buff.template, "stop_func", _guarded_callback)
	end

	for i = 1, #EXTRA_STOP_TEMPLATES do
		hook(EXTRA_STOP_TEMPLATES[i], "stop_func", _guarded_callback)
	end
end

EnemyBuffs.setup = function()
	cc.guard("enemy buff eligibility", _build_eligibility)
	cc.guard("enemy buff callbacks", _hook_buff_callbacks)
end

return EnemyBuffs

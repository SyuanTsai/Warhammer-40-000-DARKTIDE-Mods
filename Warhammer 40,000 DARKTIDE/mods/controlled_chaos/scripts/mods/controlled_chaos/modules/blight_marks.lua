local mod = get_mod("controlled_chaos")
local cc = mod.cc

local BlightMarks = {}

--------------------------------------------------------------------------------
-- CATALOGUE
--------------------------------------------------------------------------------

local SETTING_PREFIX = "mark_"
local TEMPLATE_PREFIX = "grudge_mark_"

local MARKS = {
	"life_steal",
	"health_regeneration",
	"sacrificial_link",
	"stagger_immunity",
	"cursed_aura",
	"rotflies_aura",
	"captain_stimmed",
	"captain_tactical",
	"shared_flesh",
	"mirror_step",
	"separation_anxiety",
	"houndmaster_pack_alpha",
	"houndmaster_short_leash",
	"upset_stomach",
	"fuming",
	"combustion",
	"malign_influence",
}

local _setting_ids = {}
local _template_by_setting = {}

for i = 1, #MARKS do
	local setting_id = SETTING_PREFIX .. MARKS[i]

	_setting_ids[i] = setting_id
	_template_by_setting[setting_id] = TEMPLATE_PREFIX .. MARKS[i]
end

local RETIRED_SETTINGS = { "blight_marks_announce" }

BlightMarks.setting_ids = function()
	local copy = {}

	for i = 1, #_setting_ids do
		copy[i] = _setting_ids[i]
	end

	return copy
end

BlightMarks.is_mark_setting = function(setting_id)
	return _template_by_setting[setting_id] ~= nil
end

BlightMarks.template_name = function(setting_id)
	return _template_by_setting[setting_id]
end

local function _selected_settings()
	local selected = {}

	for i = 1, #_setting_ids do
		if mod:get(_setting_ids[i]) then
			selected[#selected + 1] = _setting_ids[i]
		end
	end

	return selected
end

local _reported = {}

local function _report_once(key, text)
	if not _reported[key] then
		_reported[key] = true

		mod:warning("%s", text)
	end
end

--------------------------------------------------------------------------------
-- GAME DATA
--------------------------------------------------------------------------------

local SETTINGS_PATH = "scripts/settings/boss/grudge_marks/grudge_marks_settings"
local TEMPLATES_PATH = "scripts/settings/boss/grudge_marks/grudge_marks_templates"
local UTILS_PATH = "scripts/settings/boss/grudge_marks/grudge_marks_utils"
local BUFF_TEMPLATES_PATH = "scripts/settings/buff/buff_templates"
local MARK_BUFFS_PATH = "scripts/settings/buff/grudge_marks_buff_templates"

local _game = nil

local function _load_game()
	local settings = cc.require(SETTINGS_PATH)
	local templates = cc.require(TEMPLATES_PATH)

	if not settings or type(settings.buffs) ~= "table" or not templates then
		return nil
	end

	local by_name = {}

	for i = 1, #templates do
		local template = templates[i]

		if type(template) == "table" and type(template.name) == "string" and type(template.buff_name) == "string" then
			by_name[template.name] = template
		end
	end

	return {
		buffs = settings.buffs,
		by_name = by_name,
		visual_buff = settings.marked_visual_buff_name,
	}
end

local function _game_data()
	_game = _game or _load_game()

	return _game
end

--------------------------------------------------------------------------------
-- ASSETS
--------------------------------------------------------------------------------

local _units_by_buff = {}

local function _collect_units(buffs, value, key, found, seen)
	if type(value) == "table" then
		if seen[value] then
			return
		end

		seen[value] = true

		for child_key, child in pairs(value) do
			_collect_units(buffs, child, child_key, found, seen)
		end
	elseif type(value) == "string" then
		if value:find("^content/") then
			if type(key) == "string" and key:find("unit", 1, true) and not value:find("/particles/", 1, true) then
				found[#found + 1] = value
			end
		elseif rawget(buffs, value) ~= nil then
			_collect_units(buffs, rawget(buffs, value), value, found, seen)
		end
	end
end

local function _unit_loaded(name)
	local can_get = Application and Application.can_get_resource

	if type(can_get) ~= "function" then
		return nil
	end

	local ok, loaded = pcall(can_get, "unit", name)

	if ok then
		return loaded
	end

	return nil
end

local function _missing_unit(game, breed, buff_name)
	if type(buff_name) ~= "string" or type(breed.base_unit) ~= "string" or _unit_loaded(breed.base_unit) ~= true then
		return nil
	end

	local units = _units_by_buff[buff_name]

	if not units then
		units = {}

		_collect_units(game.buffs, rawget(game.buffs, buff_name), buff_name, units, {})

		_units_by_buff[buff_name] = units
	end

	for i = 1, #units do
		if _unit_loaded(units[i]) == false then
			return units[i]
		end
	end

	return nil
end

local function _assets_ready(game, breed, mark_name, buff_name)
	local missing = _missing_unit(game, breed, buff_name)

	if missing then
		_report_once("asset " .. missing, mod:localize("blight_marks_asset_missing", tostring(mark_name), missing))
	end

	return missing == nil
end

--------------------------------------------------------------------------------
-- SELECTION
--------------------------------------------------------------------------------

local function _single_mark(template)
	local copy = {}

	for key, value in pairs(template) do
		copy[key] = value
	end

	copy.min_challenge_rating = nil
	copy.required_mission_types = nil

	return {
		name = template.name,
		templates = { copy },
		config = {
			min_num_grudge_marks = 1,
			max_num_grudge_marks = 1,
			sets = { copy.set },
		},
	}
end

local function _plan(breed)
	if not cc.session.is_running() or not cc.gameplay_time() then
		return nil
	end

	if type(breed) ~= "table" or type(breed.name) ~= "string" then
		return nil
	end

	local selected = _selected_settings()

	if #selected == 0 then
		return nil
	end

	local game = _game_data()

	if not game then
		_report_once("unavailable", mod:localize("blight_marks_unavailable"))

		return nil
	end

	if not _assets_ready(game, breed, game.visual_buff, game.visual_buff) then
		return nil
	end

	local marks = {}

	for i = 1, #selected do
		local template_name = _template_by_setting[selected[i]]
		local template = game.by_name[template_name]

		if not template then
			_report_once("unknown " .. template_name, mod:localize("blight_marks_unknown", template_name))
		elseif _assets_ready(game, breed, template.name, template.buff_name) then
			marks[#marks + 1] = _single_mark(template)
		end
	end

	return marks
end

--------------------------------------------------------------------------------
-- HOOKS
--------------------------------------------------------------------------------

local function _collect_applied(applied, ok, result)
	if ok and type(result) == "table" then
		for i = 1, #result do
			applied[#applied + 1] = result[i]
		end
	end
end

local function _on_apply_grudge_marks(func, unit, breed, config, seed, templates, ...)
	local ok, marks = cc.guard("blight marks", _plan, breed)

	if not ok or not marks then
		return func(unit, breed, config, seed, templates, ...)
	end

	local applied = {}

	for i = 1, #marks do
		local mark = marks[i]

		_collect_applied(applied, cc.guard("blight mark " .. mark.name, func, unit, breed, mark.config, seed, mark.templates, ...))
	end

	if #applied == 0 then
		return func(unit, breed, config, seed, templates, ...)
	end

	return applied
end

local function _contained_stop(func, ...)
	if not cc.session.is_running() then
		return func(...)
	end

	pcall(func, ...)
end

local _hooked = {}

local function _hook_once(object, name, handler)
	if type(object) == "table" and type(object[name]) == "function" and not _hooked[object] then
		_hooked[object] = true

		mod:hook(object, name, handler)
	end
end

local function _mark_buff_names(game)
	local names = {}
	local mark_buffs = cc.require(MARK_BUFFS_PATH)
	local listed = mark_buffs and (rawget(mark_buffs, "__data") or mark_buffs)

	if type(listed) == "table" then
		for name in pairs(listed) do
			names[name] = true
		end
	end

	if not game then
		return names
	end

	for _, template in pairs(game.by_name) do
		names[template.buff_name] = true
	end

	for name, entry in pairs(game.buffs) do
		names[name] = true

		if type(entry) == "table" then
			for key, value in pairs(entry) do
				if type(key) == "string" and type(value) == "string" and key:find("buff_name$") then
					names[value] = true
				end
			end
		end
	end

	return names
end

BlightMarks.setup = function()
	local utils = cc.require(UTILS_PATH)
	local buff_templates = cc.require(BUFF_TEMPLATES_PATH)

	for i = 1, #RETIRED_SETTINGS do
		if mod:get(RETIRED_SETTINGS[i]) ~= nil then
			mod:set(RETIRED_SETTINGS[i], nil)
		end
	end

	_hook_once(utils, "apply_grudge_marks", _on_apply_grudge_marks)

	if buff_templates then
		for name in pairs(_mark_buff_names(_game_data())) do
			_hook_once(buff_templates[name], "stop_func", _contained_stop)
		end
	end

	if not (utils and _hooked[utils]) and #_selected_settings() > 0 then
		_report_once("unavailable", mod:localize("blight_marks_unavailable"))
	end
end

return BlightMarks

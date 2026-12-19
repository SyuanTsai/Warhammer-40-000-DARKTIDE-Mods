-- AlwaysOutline 4.0.2 Beta pre-Gate-A diagnostic; revision 402-diagnostic-20261011-02.
-- Native A+B and outline_color baseline only; no auxiliary reach or material runtime.
local mod = get_mod("AlwaysOutline")

local Breed = require("scripts/utilities/breed")
local Breeds = require("scripts/settings/breed/breeds")
local OutlineSettings = require("scripts/settings/outline/outline_settings")

local ALL_ENEMY = "all_enemy"
local SPECIALIST_ENEMY = "specialist_enemy"
local ELITE_ENEMY = "elite_enemy"
local MONSTER_ENEMY = "monster_enemy"
local BREED_ENEMY_PREFIX = "breed_enemy_"

local ENABLE_MOD_SETTING = "enable_mod"
local ALL_ENEMY_ENABLED_SETTING = ALL_ENEMY .. "_enabled"
local SPECIALIST_ENEMY_SETTING = SPECIALIST_ENEMY .. "_enabled"
local ELITE_ENEMY_SETTING = ELITE_ENEMY .. "_enabled"
local MONSTER_ENEMY_ENABLED_SETTING = MONSTER_ENEMY .. "_enabled"

local OUTLINE_MATERIAL_LAYERS = {
	"minion_outline",
	"minion_outline_reversed_depth",
}

local CUSTOM_OUTLINES = {
	[ALL_ENEMY] = true,
	[SPECIALIST_ENEMY] = true,
	[ELITE_ENEMY] = true,
	[MONSTER_ENEMY] = true,
}

local BREED_ENEMY_NAMES, BREED_ENEMY_LOOKUP, breed_toggle_ids = {}, {}, {}
local function get_breed_enemy_outline_name(breed_name)
	return BREED_ENEMY_PREFIX .. breed_name
end

for breed_name, breed in pairs(Breeds) do
	if Breed.is_minion(breed) and breed.faction_name ~= "imperium" then
		BREED_ENEMY_NAMES[#BREED_ENEMY_NAMES + 1] = breed_name
		BREED_ENEMY_LOOKUP[breed_name] = true
		local outline_name = get_breed_enemy_outline_name(breed_name)
		CUSTOM_OUTLINES[outline_name] = true
		breed_toggle_ids[outline_name .. "_enabled"] = true
	end
end
table.sort(BREED_ENEMY_NAMES)

local CUSTOM_SETTING_IDS = { [ENABLE_MOD_SETTING] = true }
local CUSTOM_SETTING_OUTLINES = {}
for outline_name in pairs(CUSTOM_OUTLINES) do
	for _, suffix in ipairs({ "_enabled", "_priority", "_r", "_g", "_b" }) do
		local setting_id = outline_name .. suffix
		CUSTOM_SETTING_IDS[setting_id] = true
		if suffix ~= "_enabled" then CUSTOM_SETTING_OUTLINES[setting_id] = outline_name end
	end
end

local disabled_outline_system, disabled_enemy_units
local outline_by_extension
local classification_system, classification_enemy_units
local classification_elite, classification_specialist, classification_monster, classification_all
local toggle_settings = {}
local toggle_settings_initialized = false
local toggle_settings_dirty = false
local any_breed_enabled = false
-- The native observer runs from another callback with no shared frame ID. Split the
-- former 64-root allowance so the worst-case combined work remains bounded at 64.
local MAX_DIAGNOSTIC_ROOTS_PER_UPDATE = 8
local MAX_ENEMIES_PER_FRAME = 56
local MAX_DIAGNOSTIC_TARGETS_PER_UPDATE = 64
local MAX_DIAGNOSTIC_TARGETS_PER_ROOT = 32
local MAX_DIAGNOSTIC_TOKEN_STEPS_PER_UPDATE = 8
local TARGET_RESCAN_INTERVAL = 30
local MAX_DIAGNOSTIC_ERROR_KEYS = 128
local DIAGNOSTIC_ERROR_WINDOW_EVENTS = 128
local MAX_DIAGNOSTIC_ERROR_LOGS_PER_WINDOW = 8
local enemy_batch
local cooldown = 0.0
local active_custom_outlines_dirty = false
local active_custom_settings_generation = 0
local last_outline_system, last_enemy_units
local owned_outline_tokens_by_unit = {}
local active_owned_outline_tokens = {}
local remove_owned_outline_request
local diagnostic_root_cursor = 1
local diagnostic_error_counts, diagnostic_error_key_order = {}, {}
local diagnostic_error_key_cursor = 1
local diagnostic_error_windows = {}
local last_observer_budget_signature
local cleanup_active_outlines
local cleanup_outline_set
local mod_enabled = true
local setting_callback_versions, setting_hook_callback_versions = {}, {}

local function cancel_enemy_batch()
	enemy_batch = nil
end

local function reset_classification_cache()
	outline_by_extension = nil
	classification_system, classification_enemy_units = nil, nil
	classification_elite, classification_specialist, classification_monster, classification_all = nil, nil, nil, nil
end

local function reset_disabled_cleanup()
	disabled_outline_system, disabled_enemy_units = nil, nil
end

local function is_toggle_setting(setting_id)
	return setting_id == ENABLE_MOD_SETTING
		or setting_id == ALL_ENEMY_ENABLED_SETTING
		or setting_id == SPECIALIST_ENEMY_SETTING
		or setting_id == ELITE_ENEMY_SETTING
		or setting_id == MONSTER_ENEMY_ENABLED_SETTING
		or breed_toggle_ids[setting_id] == true
end

local function is_custom_outline_setting(setting_id)
	return CUSTOM_SETTING_IDS[setting_id] == true
end

local function mark_toggle_settings_dirty()
	toggle_settings_dirty = true
end

local function mark_active_custom_outlines_dirty()
	active_custom_outlines_dirty = true
	active_custom_settings_generation = active_custom_settings_generation + 1
end

local function get_toggle_setting(setting_id)
	if not toggle_settings_initialized or toggle_settings_dirty then
		toggle_settings[ENABLE_MOD_SETTING] = not not mod:get(ENABLE_MOD_SETTING)
		toggle_settings[ALL_ENEMY_ENABLED_SETTING] = not not mod:get(ALL_ENEMY_ENABLED_SETTING)
		toggle_settings[SPECIALIST_ENEMY_SETTING] = not not mod:get(SPECIALIST_ENEMY_SETTING)
		toggle_settings[ELITE_ENEMY_SETTING] = not not mod:get(ELITE_ENEMY_SETTING)
		toggle_settings[MONSTER_ENEMY_ENABLED_SETTING] = not not mod:get(MONSTER_ENEMY_ENABLED_SETTING)
		any_breed_enabled = false
		for _, breed_name in ipairs(BREED_ENEMY_NAMES) do
			local setting_id = get_breed_enemy_outline_name(breed_name) .. "_enabled"
			local enabled = not not mod:get(setting_id)
			toggle_settings[setting_id] = enabled
			any_breed_enabled = any_breed_enabled or enabled
		end
		toggle_settings_initialized = true
		toggle_settings_dirty = false
	end

	return toggle_settings[setting_id]
end

local function invalidate_update_state()
	cancel_enemy_batch()
	cooldown = 0.0
	reset_disabled_cleanup()
	reset_classification_cache()
end

local function round(num, decimal_places)
    local mult = 10^(decimal_places or 0)
    return math.floor(num * mult + 0.5) / mult
end

local function visibility_check(unit)
	if not unit or not HEALTH_ALIVE[unit] then
		return false
	end
	return true
end

mod.get_color_array = function(self, name)
	local r = round(tonumber(self:get(name.."_r")) / 255, 3)
	local g = round(tonumber(self:get(name.."_g")) / 255, 3)
	local b = round(tonumber(self:get(name.."_b")) / 255, 3)

	return {r,g,b}
end

local function update_outline_setting(self, instance, name)
	instance.MinionOutlineExtension[name] = {
		priority = self:get(name .. "_priority"),
		color = self:get_color_array(name),
		material_layers = OUTLINE_MATERIAL_LAYERS,
		visibility_check = visibility_check,
	}
end

mod.update_outline_settings = function(self, instance)
	if not instance then return end

	for outline_name in pairs(CUSTOM_OUTLINES) do
		update_outline_setting(self, instance, outline_name)
	end
end

mod.on_setting_changed = function(setting_id)
	setting_callback_versions[setting_id] = (setting_callback_versions[setting_id] or 0) + 1
	if is_toggle_setting(setting_id) then
		mark_toggle_settings_dirty()
	end
	if is_custom_outline_setting(setting_id) then
		mark_active_custom_outlines_dirty()
	end
	invalidate_update_state()
	local outline_name = CUSTOM_SETTING_OUTLINES[setting_id]
	if outline_name then update_outline_setting(mod, OutlineSettings, outline_name) end
	if setting_id == ENABLE_MOD_SETTING and not mod:get(ENABLE_MOD_SETTING) then
		cleanup_active_outlines()
	end
end

mod:hook_safe(DMFMod, "set", function(target_mod, setting_id)
	if target_mod ~= mod or not is_custom_outline_setting(setting_id) then return end

	if is_toggle_setting(setting_id) then
		mark_toggle_settings_dirty()
	end
	mark_active_custom_outlines_dirty()
	invalidate_update_state()
	local callback_version = setting_callback_versions[setting_id] or 0
	local observed_version = setting_hook_callback_versions[setting_id] or 0
	if callback_version ~= observed_version then
		setting_hook_callback_versions[setting_id] = callback_version
	else
		local outline_name = CUSTOM_SETTING_OUTLINES[setting_id]
		if outline_name then update_outline_setting(mod, OutlineSettings, outline_name) end
	end
	if setting_id == ENABLE_MOD_SETTING and not mod:get(ENABLE_MOD_SETTING) then
		cleanup_active_outlines()
	end
end)

mod.on_disabled = function()
	mod_enabled = false
	cleanup_active_outlines()
	-- DMF disables every hook before this callback; retain only our setting observer.
	mod:hook_enable(DMFMod, "set")
end

mod.on_enabled = function()
	mod_enabled = true
	mark_toggle_settings_dirty()
	mark_active_custom_outlines_dirty()
	invalidate_update_state()
	if #active_owned_outline_tokens > 0 then cleanup_active_outlines() end
end

mod.on_unload = function()
	cleanup_active_outlines()
end

mod.on_game_state_changed = function(status)
	if status == "exit" then
		cleanup_active_outlines()
	end
end

mod:hook_require("scripts/settings/outline/outline_settings", function(instance)
	mod:update_outline_settings(instance)
end)

local function get_my_player_unit()
	if not Managers.player then return nil end

	local player = Managers.player:local_player(1)
	return player and player.player_unit
end

local function get_side(unit)
	if not unit then return nil end

	local side_system = Managers.state.extension:system("side_system")
	if not side_system then return nil end

	return side_system.side_by_unit[unit]
end

local function get_enemy_units()
	local side = get_side(get_my_player_unit())
	if not side then return nil end

	return side.enemy_units_lookup
end

local function get_current_outline_context()
	local state = Managers.state
	local extension_manager = state and state.extension
	if not extension_manager or not extension_manager:has_system("outline_system") then
		return nil, nil
	end

	return extension_manager:system("outline_system"), get_enemy_units()
end

local function get_breed(enemy_unit_data_extension)
	if enemy_unit_data_extension then
		return enemy_unit_data_extension:breed()
	end
	return nil
end

local function set_outline_color(unit, outline_unit_data_extension)
	if not unit or not outline_unit_data_extension then return end

	local top_outline = outline_unit_data_extension.outlines[1]
	if top_outline then
		local setting = outline_unit_data_extension.settings[top_outline.name]
		local color = setting and setting.color
		if color then
			Unit.set_vector3_for_materials(unit, "outline_color", Vector3(color[1], color[2], color[3]), true)
		end
	end
end

local function write_outline_diagnostic_text(message)
	if Log and Log.info then
		pcall(Log.info, "AlwaysOutline", "[outline-diagnostic] " .. message)
	end
end

local function write_diagnostic_drop_summary(category, window_calls)
	local state = diagnostic_error_windows[category]
	local unreported = state.dropped - state.reported_dropped
	if unreported > 0 then
		write_outline_diagnostic_text("event=diagnostic-dropped category=" .. category .. " dropped=" .. tostring(unreported)
			.. " window_calls=" .. tostring(window_calls))
		state.reported_dropped = state.dropped
	end
end

local function log_outline_diagnostic(message)
	local category
	if string.find(message, "event=add-error", 1, true) == 1
		or string.find(message, "event=add-unverified", 1, true) == 1 then
		category = "add"
	elseif string.find(message, "event=remove-error", 1, true) == 1
		or string.find(message, "event=remove-hide-", 1, true) == 1 then
		category = "remove"
	elseif string.find(message, "event=observer-error", 1, true) == 1 then
		category = "observer"
	end
	if category then
		local state = diagnostic_error_counts[message]
		if not state then
			if #diagnostic_error_key_order < MAX_DIAGNOSTIC_ERROR_KEYS then
				diagnostic_error_key_order[#diagnostic_error_key_order + 1] = message
			else
				local old_message = diagnostic_error_key_order[diagnostic_error_key_cursor]
				diagnostic_error_counts[old_message] = nil
				diagnostic_error_key_order[diagnostic_error_key_cursor] = message
				diagnostic_error_key_cursor = diagnostic_error_key_cursor % MAX_DIAGNOSTIC_ERROR_KEYS + 1
			end
			diagnostic_error_counts[message] = { count = 1, next_log = 16 }
		elseif state.count < state.next_log then
			state.count = state.count + 1
			return
		else
			state.count = state.count + 1
			state.next_log = state.next_log * 2
			message = message .. " repeats=" .. tostring(state.count - 1)
		end
	end
	if category then
		local state = diagnostic_error_windows[category]
		if not state then
			state = { calls = 0, emitted = 0, dropped = 0, reported_dropped = 0, next_summary = 1 }
			diagnostic_error_windows[category] = state
		end
		if state.calls >= DIAGNOSTIC_ERROR_WINDOW_EVENTS then
			write_diagnostic_drop_summary(category, state.calls)
			state.calls, state.emitted, state.dropped, state.reported_dropped, state.next_summary = 0, 0, 0, 0, 1
		end
		state.calls = state.calls + 1
		if state.emitted >= MAX_DIAGNOSTIC_ERROR_LOGS_PER_WINDOW then
			state.dropped = state.dropped + 1
			if state.dropped >= state.next_summary then
				write_diagnostic_drop_summary(category, state.calls)
				state.next_summary = state.next_summary == 1 and 16 or state.next_summary * 2
			end
			return
		end
		state.emitted = state.emitted + 1
	end
	write_outline_diagnostic_text(message)
end

local function find_outline_entry(outlines, name)
	if not outlines then return nil end
	for index = 1, #outlines do
		local outline = outlines[index]
		if outline and outline.name == name then return outline end
	end
	return nil
end

local function join_material_layers(layers)
	if not layers then return "none" end
	local names = {}
	for index = 1, #layers do
		names[index] = tostring(layers[index])
	end
	return #names > 0 and table.concat(names, ",") or "none"
end

local function retire_owned_outline_token(token)
	if not token or not token.active then return end
	if owned_outline_tokens_by_unit[token.unit] == token then
		owned_outline_tokens_by_unit[token.unit] = nil
	end
	local index = token.active_index
	local count = #active_owned_outline_tokens
	if index and active_owned_outline_tokens[index] == token then
		local last = active_owned_outline_tokens[count]
		active_owned_outline_tokens[index] = last
		active_owned_outline_tokens[count] = nil
		if last and last ~= token then last.active_index = index end
	end
	token.active = false
	token.active_index = nil
	if diagnostic_root_cursor > #active_owned_outline_tokens then diagnostic_root_cursor = 1 end
end

local function add_owned_outline_request(outline_system, unit, name, expected_extension)
	local extension_data = outline_system and outline_system._unit_extension_data
	local extension = extension_data and extension_data[unit]
	if not extension or extension ~= expected_extension or not extension.outlines then
		log_outline_diagnostic("event=add-unverified unit=" .. tostring(unit) .. " name=" .. tostring(name)
			.. " reason=extension-changed")
		return false
	end

	local previous_token = owned_outline_tokens_by_unit[unit]
	if previous_token then
		remove_owned_outline_request(previous_token.system, unit)
		if previous_token.active then return false end
	end

	local outlines = extension.outlines
	local previous_entry = find_outline_entry(outlines, name)
	local before_count = 0
	if previous_entry then
		if type(previous_entry.stack_count) ~= "number" then
			log_outline_diagnostic("event=add-unverified unit=" .. tostring(unit) .. " name=" .. tostring(name)
				.. " reason=missing-stack-count")
			return false
		end
		before_count = previous_entry.stack_count
	end
	local before_length = #outlines
	local ok, err = pcall(outline_system.add_outline, outline_system, unit, name)
	local current_extension = extension_data[unit]
	local added_entry = find_outline_entry(current_extension and current_extension.outlines, name)
	local added_count = added_entry and added_entry.stack_count
	local verified = current_extension == extension and extension.outlines == outlines
	if previous_entry then
		verified = verified and added_entry == previous_entry and added_count == before_count + 1
	else
		verified = verified and added_entry ~= nil and added_count == 1 and #outlines == before_length + 1
	end
	if not verified then
		local event = ok and "add-unverified" or "add-error"
		log_outline_diagnostic("event=" .. event .. " unit=" .. tostring(unit) .. " name=" .. tostring(name)
			.. " reason=no-exact-stack-delta"
			.. (ok and "" or " error=" .. tostring(err):gsub("%s+", "_"):sub(1, 80)))
		return false
	end

	local token = {
		active = true,
		unit = unit,
		system = outline_system,
		extension = extension,
		outlines = outlines,
		outline = added_entry,
		material_layers = added_entry.material_layers,
		owner_name = extension.name,
		name = name,
		stack_count = added_count,
		target_descriptors = { "body" },
		target_scan_complete = false,
	}
	active_owned_outline_tokens[#active_owned_outline_tokens + 1] = token
	token.active_index = #active_owned_outline_tokens
	owned_outline_tokens_by_unit[unit] = token
	if not ok then
		log_outline_diagnostic("event=add-error-owned unit=" .. tostring(unit) .. " owner="
			.. tostring(extension.name or "unknown") .. " name=" .. tostring(name)
			.. " stack_count=" .. tostring(added_count)
			.. " error=" .. tostring(err):gsub("%s+", "_"):sub(1, 80))
		return false
	end
	log_outline_diagnostic("event=add unit=" .. tostring(unit) .. " owner=" .. tostring(extension.name or "unknown")
		.. " name=" .. tostring(name) .. " stack_count=" .. tostring(added_count))
	return true
end

remove_owned_outline_request = function(outline_system, unit)
	local token = owned_outline_tokens_by_unit[unit]
	if not token or not token.active or token.system ~= outline_system then return false end
	local extension_data = outline_system and outline_system._unit_extension_data
	local extension = extension_data and extension_data[unit]
	if extension ~= token.extension or not extension or extension.outlines ~= token.outlines then
		log_outline_diagnostic("event=ownership-retired unit=" .. tostring(unit) .. " name=" .. tostring(token.name)
			.. " reason=extension-replaced")
		retire_owned_outline_token(token)
		return false
	end
	if extension.name ~= token.owner_name then
		log_outline_diagnostic("event=ownership-retired unit=" .. tostring(unit) .. " name=" .. tostring(token.name)
			.. " reason=owner-name-changed")
		retire_owned_outline_token(token)
		return false
	end
	if token.hide_pending then
		local visible_layers = extension.visible_material_layers
		if visible_layers ~= token.material_layers then
			if visible_layers == nil then
				log_outline_diagnostic("event=remove-hide-recovered unit=" .. tostring(unit)
					.. " name=" .. tostring(token.name) .. " reason=already-hidden")
				retire_owned_outline_token(token)
				return true
			end
			log_outline_diagnostic("event=ownership-retired unit=" .. tostring(unit)
				.. " name=" .. tostring(token.name) .. " reason=visible-layers-changed")
			retire_owned_outline_token(token)
			return false
		end
		if type(outline_system._hide_outline) ~= "function" then
			log_outline_diagnostic("event=remove-hide-error unit=" .. tostring(unit)
				.. " name=" .. tostring(token.name) .. " error=hide-method-unavailable")
			return false
		end
		local hide_ok, hide_err = pcall(outline_system._hide_outline, outline_system, unit, extension)
		if hide_ok and extension.visible_material_layers == nil then
			log_outline_diagnostic("event=remove-hide-recovered unit=" .. tostring(unit)
				.. " name=" .. tostring(token.name) .. " reason=retry-succeeded")
			retire_owned_outline_token(token)
			return true
		end
		log_outline_diagnostic("event=remove-hide-error unit=" .. tostring(unit)
			.. " name=" .. tostring(token.name) .. " error="
			.. tostring(hide_err or "visible-layers-remain"):gsub("%s+", "_"):sub(1, 80))
		return false
	end

	local current_entry = find_outline_entry(extension.outlines, token.name)
	if current_entry ~= token.outline then
		log_outline_diagnostic("event=ownership-retired unit=" .. tostring(unit) .. " name=" .. tostring(token.name)
			.. " reason=request-row-replaced")
		retire_owned_outline_token(token)
		return false
	end
	if type(current_entry.stack_count) ~= "number" or current_entry.stack_count ~= token.stack_count then
		log_outline_diagnostic("event=ownership-conflict unit=" .. tostring(unit) .. " name=" .. tostring(token.name)
			.. " expected_stack_count=" .. tostring(token.stack_count)
			.. " actual_stack_count=" .. tostring(current_entry.stack_count))
		retire_owned_outline_token(token)
		return false
	end

	local before_count = current_entry.stack_count
	local ok, err = pcall(outline_system.remove_outline, outline_system, unit, token.name)
	local after_extension = extension_data[unit]
	local after_entry = find_outline_entry(after_extension and after_extension.outlines, token.name)
	local after_count = after_entry and after_entry.stack_count
	local row_removed = before_count == 1 and after_extension == extension and after_entry == nil
	if row_removed and token.material_layers ~= nil
		and extension.visible_material_layers == token.material_layers then
		token.hide_pending = true
		log_outline_diagnostic("event=remove-hide-pending unit=" .. tostring(unit) .. " name=" .. tostring(token.name)
			.. " error=" .. tostring(err or "visible-layers-remain"):gsub("%s+", "_"):sub(1, 80))
		return false
	end
	local removed_once = after_extension == extension and extension.outlines == token.outlines
		and ((before_count == 1 and after_entry == nil)
			or (after_entry == token.outline and after_count == before_count - 1))
	if removed_once then
		log_outline_diagnostic("event=remove unit=" .. tostring(unit) .. " name=" .. tostring(token.name)
			.. " stack_count=" .. tostring(before_count) .. "->" .. tostring(after_count or 0))
		retire_owned_outline_token(token)
		return true
	end
	if not ok and after_extension == extension and after_entry == current_entry and after_count == before_count then
		log_outline_diagnostic("event=remove-error unit=" .. tostring(unit) .. " name=" .. tostring(token.name)
			.. " error=" .. tostring(err):gsub("%s+", "_"):sub(1, 80))
		return false
	end

	log_outline_diagnostic("event=ownership-retired unit=" .. tostring(unit) .. " name=" .. tostring(token.name)
		.. " reason=unexpected-remove-result")
	retire_owned_outline_token(token)
	return false
end

local function remove_custom_outlines(outline_system, unit)
	-- Only a token created from an observed AO stack delta authorizes one native removal.
	remove_owned_outline_request(outline_system, unit)
	local token = owned_outline_tokens_by_unit[unit]
	return token == nil or not token.active
end

local function remove_custom_outlines_for_unit(outline_system, unit)
	remove_custom_outlines(outline_system, unit)
end

cleanup_outline_set = function(outline_system, enemy_units)
	if not outline_system then return end
	local visited, index = 0, 1
	local initial_count = #active_owned_outline_tokens
	while index <= #active_owned_outline_tokens and visited < initial_count do
		local token = active_owned_outline_tokens[index]
		visited = visited + 1
		if token and token.system == outline_system then
			remove_owned_outline_request(outline_system, token.unit)
		end
		if active_owned_outline_tokens[index] == token then index = index + 1 end
	end
end

cleanup_active_outlines = function()
	local has_tracked_context = enemy_batch ~= nil or last_outline_system ~= nil
		or disabled_outline_system ~= nil or #active_owned_outline_tokens > 0
	if not has_tracked_context then
		cancel_enemy_batch()
		cooldown = 0.0
		reset_classification_cache()
		active_custom_outlines_dirty = true
		return
	end

	local current_system, current_units = get_current_outline_context()
	if not enemy_batch and not last_outline_system
		and current_system == disabled_outline_system and current_units == disabled_enemy_units
		and #active_owned_outline_tokens == 0 then
		return
	end

	local contexts, seen = {}, {}
	local function remember(outline_system, enemy_units)
		if not outline_system or seen[outline_system] then return end
		seen[outline_system] = true
		contexts[#contexts + 1] = { outline_system, enemy_units }
	end

	remember(current_system, current_units)
	if enemy_batch then remember(enemy_batch.outline_system, enemy_batch.enemy_units) end
	remember(last_outline_system, last_enemy_units)
	remember(disabled_outline_system, disabled_enemy_units)
	for _, token in ipairs(active_owned_outline_tokens) do
		remember(token.system, nil)
	end
	for _, context in ipairs(contexts) do
		cleanup_outline_set(context[1], context[2])
	end

	cancel_enemy_batch()
	cooldown = 0.0
	reset_disabled_cleanup()
	reset_classification_cache()
	last_outline_system, last_enemy_units = nil, nil
	active_custom_outlines_dirty = true
	disabled_outline_system, disabled_enemy_units = current_system, current_units
end

local function reset_target_scan(token, loadout, slots, target_error)
	token.visual_loadout = loadout
	token.visual_slots = slots
	token.visual_slot_key = nil
	token.pending_attachments = nil
	token.pending_attachment_slot = nil
	token.pending_gear_descriptor = nil
	token.attachment_index = 1
	token.target_descriptors = { "body" }
	token.target_error = target_error
	token.target_truncated = false
	token.target_scan_complete = slots == nil or target_error ~= nil
	token.target_rescan_age = 0
end

local function append_target_descriptor(token, descriptor)
	if #token.target_descriptors >= MAX_DIAGNOSTIC_TARGETS_PER_ROOT then
		token.target_truncated = true
		token.target_scan_complete = true
		token.pending_attachments = nil
		token.pending_attachment_slot = nil
		return false
	end
	token.target_descriptors[#token.target_descriptors + 1] = descriptor
	return true
end

local function update_target_diagnostic(token, budget)
	local extension_ok, loadout = pcall(ScriptUnit.extension, token.unit, "visual_loadout_system")
	if not extension_ok then
		if token.target_error ~= "visual-loadout-extension" or not token.target_scan_complete then
			reset_target_scan(token, nil, nil, "visual-loadout-extension")
		end
		return 0
	end
	if not loadout then
		if token.visual_loadout ~= nil or not token.target_scan_complete then
			reset_target_scan(token, nil, nil, nil)
			token.target_scan_complete = true
		end
		return 0
	end

	local slots_ok, slots = pcall(loadout.inventory_slots, loadout)
	if not slots_ok or type(slots) ~= "table" then
		if token.target_error ~= "inventory-slots" or not token.target_scan_complete then
			reset_target_scan(token, loadout, nil, "inventory-slots")
		end
		return 0
	end
	if token.visual_loadout ~= loadout or token.visual_slots ~= slots then
		reset_target_scan(token, loadout, slots, nil)
	elseif token.target_scan_complete then
		token.target_rescan_age = (token.target_rescan_age or 0) + 1
		if token.target_rescan_age < TARGET_RESCAN_INTERVAL then return 0 end
		reset_target_scan(token, loadout, slots, nil)
	end

	local used = 0
	while not token.target_scan_complete and used < budget do
		if token.pending_gear_descriptor then
			local descriptor = token.pending_gear_descriptor
			token.pending_gear_descriptor = nil
			append_target_descriptor(token, descriptor)
			used = used + 1
		elseif token.pending_attachments then
			local attachments = token.pending_attachments
			local attachment = attachments[token.attachment_index]
			if attachment == nil then
				token.pending_attachments = nil
				token.pending_attachment_slot = nil
				token.attachment_index = 1
			else
				local slot_name = token.pending_attachment_slot
				append_target_descriptor(token, "attachment:" .. tostring(slot_name) .. "/" .. tostring(token.attachment_index))
				token.attachment_index = token.attachment_index + 1
				used = used + 1
			end
		else
			local next_ok, slot_name, slot = pcall(next, token.visual_slots, token.visual_slot_key)
			if not next_ok then
				token.target_error = "inventory-slots-mutated"
				token.target_scan_complete = true
				break
			end
			if slot_name == nil then
				token.target_scan_complete = true
			else
				token.visual_slot_key = slot_name
				used = used + 1
				if type(slot) == "table" and slot.use_outline then
					local slot_ok, slot_unit, attachments = pcall(loadout.slot_unit, loadout, slot_name)
					if not slot_ok then
						token.target_error = "slot-unit"
						token.target_scan_complete = true
					else
						if slot_unit or slot.unit then
						local descriptor = "gear:" .. tostring(slot_name)
						if used < budget then
							append_target_descriptor(token, descriptor)
							used = used + 1
						else
							token.pending_gear_descriptor = descriptor
						end
					end
					if not token.target_scan_complete and type(attachments) == "table" then
						token.pending_attachments = attachments
						token.pending_attachment_slot = slot_name
						token.attachment_index = 1
					end
				end
				end
			end
		end
	end
	return used
end

local function observe_owned_outline_token(system, token, target_budget)
	local current_units = last_outline_system == system and last_enemy_units or nil
	local root_reason = not HEALTH_ALIVE[token.unit] and "not-alive"
		or (current_units and not current_units[token.unit] and "not-live-enemy")
	if root_reason then
		if not token.stale_reported then
			log_outline_diagnostic("event=root-retired unit=" .. tostring(token.unit) .. " name=" .. tostring(token.name)
				.. " reason=" .. root_reason)
			token.stale_reported = true
		end
		remove_owned_outline_request(system, token.unit)
		return 0
	end
	local extension_data = system and system._unit_extension_data
	local extension = extension_data and extension_data[token.unit]
	if extension ~= token.extension or not extension or extension.outlines ~= token.outlines then
		if not token.stale_reported then
			log_outline_diagnostic("event=ownership-retired unit=" .. tostring(token.unit)
				.. " name=" .. tostring(token.name) .. " reason=extension-replaced")
			token.stale_reported = true
		end
		retire_owned_outline_token(token)
		return 0
	end
	if extension.name ~= token.owner_name then
		if not token.stale_reported then
			log_outline_diagnostic("event=ownership-retired unit=" .. tostring(token.unit)
				.. " name=" .. tostring(token.name) .. " reason=owner-name-changed")
			token.stale_reported = true
		end
		retire_owned_outline_token(token)
		return 0
	end

	local own_entry = find_outline_entry(extension.outlines, token.name)
	if token.hide_pending then
		remove_owned_outline_request(system, token.unit)
		return 0
	end
	if own_entry ~= token.outline then
		if not token.stale_reported then
			log_outline_diagnostic("event=ownership-retired unit=" .. tostring(token.unit)
				.. " name=" .. tostring(token.name) .. " reason=request-row-replaced")
			token.stale_reported = true
		end
		retire_owned_outline_token(token)
		return 0
	end
	if type(own_entry.stack_count) ~= "number" or own_entry.stack_count ~= token.stack_count then
		token.stack_conflict = true
	end

	local target_work = update_target_diagnostic(token, target_budget)
	token.observer_target_work = target_work
	local top = extension.outlines[1]
	local top_name = top and tostring(top.name) or "none"
	local top_stack = top and tostring(top.stack_count) or "0"
	local owner = tostring(extension.name or "unknown")
	local visible = join_material_layers(extension.visible_material_layers)
	local targets = table.concat(token.target_descriptors, ",")
	local truncated = token.target_truncated and "yes" or "no"
	local target_error = token.target_error or "none"
	local signature = table.concat({ owner, top_name, top_stack, visible, targets, truncated,
		target_error, token.stack_conflict and "conflict" or "owned" }, "\31")
	if token.last_diagnostic_signature ~= signature then
		log_outline_diagnostic("event=observe unit=" .. tostring(token.unit) .. " owner=" .. owner
			.. " top=" .. top_name .. " stack_count=" .. top_stack .. " visible=" .. visible
			.. " targets=" .. targets .. " targets_truncated=" .. truncated .. " target_error=" .. target_error
			.. " ao_stack=" .. tostring(own_entry.stack_count)
			.. " target_work=" .. tostring(target_work)
			.. (token.stack_conflict and " ownership=conflict" or " ownership=verified"))
		token.last_diagnostic_signature = signature
	end
	return target_work
end

local function observe_owned_outline_roots(system)
	local token_count = #active_owned_outline_tokens
	if token_count == 0 then return end
	local root_limit = math.min(token_count, MAX_DIAGNOSTIC_ROOTS_PER_UPDATE)
	local step_limit = math.min(token_count, MAX_DIAGNOSTIC_TOKEN_STEPS_PER_UPDATE)
	local roots_seen, steps, index = 0, 0, diagnostic_root_cursor
	local target_budget = MAX_DIAGNOSTIC_TARGETS_PER_UPDATE
	local target_work_total = 0
	local seen_units = {}
	while roots_seen < root_limit and steps < step_limit do
		if index > #active_owned_outline_tokens then index = 1 end
		local token = active_owned_outline_tokens[index]
		if not token then break end
		if not seen_units[token.unit] then
			seen_units[token.unit] = true
			roots_seen = roots_seen + 1
			if token.active and token.system == system then
				token.observer_target_work = 0
				local ok, used = pcall(observe_owned_outline_token, system, token, target_budget)
				local actual_work = ok and (tonumber(used) or 0) or (tonumber(token.observer_target_work) or 0)
				target_work_total = target_work_total + actual_work
				target_budget = math.max(0, target_budget - actual_work)
				if not ok then
					log_outline_diagnostic("event=observer-error unit=" .. tostring(token.unit)
						.. " error=" .. tostring(used):gsub("%s+", "_"):sub(1, 80))
				end
			end
		end
		if active_owned_outline_tokens[index] == token then index = index + 1 end
		steps = steps + 1
	end
	if #active_owned_outline_tokens > 0 then
		diagnostic_root_cursor = index > #active_owned_outline_tokens and 1 or index
	else
		diagnostic_root_cursor = 1
	end
	local budget_signature = tostring(system) .. ":" .. tostring(roots_seen) .. ":" .. tostring(steps)
		.. ":" .. tostring(target_work_total)
	if last_observer_budget_signature ~= budget_signature then
		log_outline_diagnostic("event=observer-budget roots=" .. tostring(roots_seen)
			.. " steps=" .. tostring(steps) .. " target_work=" .. tostring(target_work_total))
		last_observer_budget_signature = budget_signature
	end
end

mod:hook_require("scripts/extension_systems/outline/outline_system", function(OutlineSystem)
	if not OutlineSystem or type(OutlineSystem.update) ~= "function" then
		log_outline_diagnostic("event=hook-unavailable target=OutlineSystem.update")
		return
	end
	mod:hook_safe(OutlineSystem, "update", function(system)
		local ok, err = pcall(observe_owned_outline_roots, system)
		if not ok then
			log_outline_diagnostic("event=observer-error error=" .. tostring(err):gsub("%s+", "_"):sub(1, 80))
		end
	end)
end)

local function get_outline_name(unit, elite_enabled, specialist_enabled, monster_enabled, all_enabled)
	local extension = ScriptUnit.has_extension(unit, "unit_data_system")
	if not extension then return nil end

	local name = outline_by_extension[extension]
	if name ~= nil then return name end

	local breed = get_breed(extension)
	-- Retry data that has not finished initializing; only complete classifications are cached.
	if not breed then return nil end
	local breed_name, breed_tags = breed.name, breed.tags

	name = false
	if BREED_ENEMY_LOOKUP[breed_name] then
		local outline_name = get_breed_enemy_outline_name(breed_name)
		if toggle_settings[outline_name .. "_enabled"] then
			name = outline_name
		end
	else
		if not breed_tags then return nil end
		if elite_enabled and (breed_tags.elite or breed_tags.captain or breed_name == "new_elite_breed") then
			name = ELITE_ENEMY
		elseif specialist_enabled and (breed_tags.special or breed_name == "new_special_breed") then
			name = SPECIALIST_ENEMY
		elseif monster_enabled and breed_tags.monster then
			name = MONSTER_ENEMY
		elseif all_enabled then
			name = ALL_ENEMY
		end
	end
	-- Cache scalar results only so a weak key is never retained through its value.
	outline_by_extension[extension] = name
	return name
end

local function process_enemy_unit(outline_system, enemy_unit, elite_enabled, specialist_enabled,
	monster_enabled, all_enabled, refresh_custom_outlines)
	local outline_unit_data_extension = outline_system._unit_extension_data[enemy_unit]
	if outline_unit_data_extension and outline_unit_data_extension.outlines then
		local owned_token = owned_outline_tokens_by_unit[enemy_unit]
		if owned_token and (owned_token.system ~= outline_system or owned_token.extension ~= outline_unit_data_extension) then
			remove_owned_outline_request(owned_token.system, enemy_unit)
			if owned_token.active then return refresh_custom_outlines end
		end
		local outlines = outline_unit_data_extension.outlines
		if not HEALTH_ALIVE[enemy_unit] then
			remove_custom_outlines(outline_system, enemy_unit)
			return
		end

		if refresh_custom_outlines then
			local has_custom_outline = false
			for _, outline in ipairs(outlines) do
				if CUSTOM_OUTLINES[outline.name] then
					has_custom_outline = true
					break
				end
			end
			if has_custom_outline then
				if not remove_custom_outlines(outline_system, enemy_unit) then return true end
			end
		end

		local outlines_count = #outlines
		if outlines_count == 0 then
			local name = get_outline_name(enemy_unit, elite_enabled, specialist_enabled, monster_enabled, all_enabled)
			if name then
				local added = add_owned_outline_request(outline_system, enemy_unit, name, outline_unit_data_extension)
				if added then
					set_outline_color(enemy_unit, outline_unit_data_extension)
				elseif refresh_custom_outlines then
					local token = owned_outline_tokens_by_unit[enemy_unit]
					if token and token.active then return true end
				end
			end
		elseif outlines_count >= 2 then
			remove_custom_outlines(outline_system, enemy_unit)
		end
	else
		remove_custom_outlines_for_unit(outline_system, enemy_unit)
	end
	return false
end

function mod.tick(self, defer_enemy_processing)
	if not mod_enabled then
		cleanup_active_outlines()
		return
	end

	if not get_toggle_setting(ENABLE_MOD_SETTING) then
		cleanup_active_outlines()
		return
	end

	if not Managers.state or not Managers.state.extension then
		cleanup_active_outlines()
		reset_disabled_cleanup()
		reset_classification_cache()
		return
	end

	local has_outline_system = Managers.state.extension:has_system("outline_system")
	if has_outline_system then
		local enemy_units = get_enemy_units()
		local outline_system = Managers.state.extension:system("outline_system")
		if not enemy_units or not outline_system then
			cleanup_active_outlines()
			reset_disabled_cleanup()
			reset_classification_cache()
			return
		end

		if last_outline_system and (last_outline_system ~= outline_system or last_enemy_units ~= enemy_units) then
			cleanup_outline_set(last_outline_system, last_enemy_units)
		end
		last_outline_system, last_enemy_units = outline_system, enemy_units

		local elite_enabled = get_toggle_setting(ELITE_ENEMY_SETTING)
		local specialist_enabled = get_toggle_setting(SPECIALIST_ENEMY_SETTING)
		local monster_enabled = get_toggle_setting(MONSTER_ENEMY_ENABLED_SETTING)
		local all_enabled = get_toggle_setting(ALL_ENEMY_ENABLED_SETTING)
		local any_enabled = elite_enabled or specialist_enabled or monster_enabled or all_enabled or any_breed_enabled

		if not any_enabled then
			if disabled_outline_system == outline_system and disabled_enemy_units == enemy_units then
				-- This scene was cleaned already; no custom outlines are created while all categories are off.
				return
			end
		else
			reset_disabled_cleanup()
		end

		if classification_system ~= outline_system or classification_enemy_units ~= enemy_units
			or classification_elite ~= elite_enabled or classification_specialist ~= specialist_enabled
			or classification_monster ~= monster_enabled or classification_all ~= all_enabled then
			outline_by_extension = setmetatable({}, { __mode = "k" })
			classification_system, classification_enemy_units = outline_system, enemy_units
			classification_elite, classification_specialist = elite_enabled, specialist_enabled
			classification_monster, classification_all = monster_enabled, all_enabled
		end

		if not any_enabled then
			cleanup_outline_set(outline_system, enemy_units)
			disabled_outline_system, disabled_enemy_units = outline_system, enemy_units
			return
		end

		if defer_enemy_processing then
			return {
				outline_system = outline_system,
				enemy_units = enemy_units,
				elite_enabled = elite_enabled,
				specialist_enabled = specialist_enabled,
				monster_enabled = monster_enabled,
				all_enabled = all_enabled,
				refresh_custom_outlines = active_custom_outlines_dirty,
				settings_generation = active_custom_settings_generation,
			}
		end

		local refresh_custom_outlines = active_custom_outlines_dirty
		local settings_generation = active_custom_settings_generation
		local refresh_retry = false
		for enemy_unit, _ in pairs(enemy_units) do
			if process_enemy_unit(outline_system, enemy_unit, elite_enabled, specialist_enabled,
				monster_enabled, all_enabled, refresh_custom_outlines) then
				refresh_retry = true
			end
		end
		if refresh_custom_outlines and settings_generation == active_custom_settings_generation then
			active_custom_outlines_dirty = refresh_retry
		end
	else
		cleanup_active_outlines()
		reset_disabled_cleanup()
		reset_classification_cache()
	end
end

local function process_enemy_batch()
	local batch = enemy_batch
	if not batch then return end

	local processed = 0
	while processed < MAX_ENEMIES_PER_FRAME and batch.next_index <= batch.total do
		local index = batch.next_index
		local enemy_unit = batch.units[index]
		batch.units[index] = nil
		batch.next_index = index + 1
		processed = processed + 1

		if enemy_unit and batch.enemy_units[enemy_unit] then
			if process_enemy_unit(batch.outline_system, enemy_unit, batch.elite_enabled,
				batch.specialist_enabled, batch.monster_enabled, batch.all_enabled,
				batch.refresh_custom_outlines) then
				batch.refresh_retry = true
			end
		elseif enemy_unit then
			remove_custom_outlines_for_unit(batch.outline_system, enemy_unit)
		end
	end

	if batch.next_index > batch.total then
		if batch.refresh_custom_outlines and batch.settings_generation == active_custom_settings_generation then
			active_custom_outlines_dirty = batch.refresh_retry
		end
		enemy_batch = nil
	end
end

local function start_enemy_batch(self)
	local context = self:tick(true)
	if not context then return end

	local units = {}
	for enemy_unit, _ in pairs(context.enemy_units) do
		table.insert(units, enemy_unit)
	end

	enemy_batch = {
		units = units,
		next_index = 1,
		total = #units,
		outline_system = context.outline_system,
		enemy_units = context.enemy_units,
		elite_enabled = context.elite_enabled,
		specialist_enabled = context.specialist_enabled,
		monster_enabled = context.monster_enabled,
		all_enabled = context.all_enabled,
		refresh_custom_outlines = context.refresh_custom_outlines,
		settings_generation = context.settings_generation,
		refresh_retry = false,
	}
	process_enemy_batch()
end

function mod.update(dt)
	if not mod_enabled then return end

	local master_enabled = get_toggle_setting(ENABLE_MOD_SETTING)
	if not master_enabled then
		if enemy_batch or last_outline_system or #active_owned_outline_tokens > 0 then
			cleanup_active_outlines()
		end
		return
	end

	if enemy_batch then
		local outline_system, enemy_units = get_current_outline_context()
		if not outline_system or not enemy_units then
			cleanup_active_outlines()
			reset_disabled_cleanup()
			reset_classification_cache()
			return
		end

		if outline_system ~= enemy_batch.outline_system or enemy_units ~= enemy_batch.enemy_units then
			local previous_system, previous_units = enemy_batch.outline_system, enemy_batch.enemy_units
			cleanup_outline_set(previous_system, previous_units)
			if last_outline_system ~= previous_system or last_enemy_units ~= previous_units then
				cleanup_outline_set(last_outline_system, last_enemy_units)
			end
			cancel_enemy_batch()
			last_outline_system, last_enemy_units = outline_system, enemy_units
			reset_disabled_cleanup()
			reset_classification_cache()
			cooldown = 0.0
			return
		end

		process_enemy_batch()
		cooldown = math.max(0.0, cooldown - dt)
		return
	end

	if cooldown > 0 then
		cooldown = math.max(0.0, cooldown - dt)
	else
		cooldown = 0.3 -- 300ms between new batches
		start_enemy_batch(mod)
	end
end

local mod = get_mod("Replays")

local UI = {}

UI.hud_hidden = false
UI.hide_group_name = "replays_hide_hud"
UI.leave_text = "loc_leave_mission_display_name"
UI.hotkey_cache = setmetatable({}, { __mode = "k" })
UI.FIT_SLACK = 0.5
UI.FIT_KEEP = 512
UI.fit_widths = {}
UI.fit_count = 0

UI.own_profile_views = {
	inventory_background_view = true,
	credits_vendor_background_view = true,
	contracts_background_view = true,
	crafting_view = true,
	cosmetics_vendor_background_view = true,
	store_view = true,
	barber_vendor_background_view = true,
	penance_overview_view = true,
	training_grounds_view = true,
	mission_board_view = true,
	havoc_background_view = true,
	group_finder_view = true,
	social_menu_view = true,
	expedition_view = true,
}

UI.hub_hotkey_views = {
	activate_credits_vendor_background_view = "credits_vendor_background_view",
	activate_contracts_background_view = "contracts_background_view",
	activate_crafting_view = "crafting_view",
	activate_commissary_view = "cosmetics_vendor_background_view",
	activate_store_view = "store_view",
	activate_barber_vendor_background_view = "barber_vendor_background_view",
	activate_penance_overview_view = "penance_overview_view",
	activate_training_grounds_view = "training_grounds_view",
	activate_mission_board_view = "mission_board_view",
	activate_havoc_background_view = "havoc_background_view",
	activate_group_finder_view = "group_finder_view",
	activate_social_view = "social_menu_view",
}

local function PLAY()
	return mod.rec.playback
end

UI.pins = mod:persistent_table("card_icon_pins")

local function pin_loaded() end

local function pin(name)
	local pins = UI.pins
	local id = pins[name]

	if id == nil then
		id = Application.can_get_resource("package", name) and Managers.package:load(name, "Replays", pin_loaded, true) or false
		pins[name] = id
	end

	return id
end

function UI.package_ready(name, required)
	if type(name) ~= "string" or name == "" or pin(name) == false then
		return not required
	end

	return Managers.package:has_loaded(name)
end

UI.PICTURE_PACKAGES = {
	["content/ui/materials/buttons/slider_handle_fill"] = "packages/ui/views/options_view/options_view",
	["content/ui/materials/buttons/slider_handle_line"] = "packages/ui/views/options_view/options_view",
	["content/ui/materials/icons/system/escape/social_empty"] = "packages/ui/hud/mission_objective_feed/mission_objective_feed",
	["content/ui/materials/icons/system/escape/social"] = "packages/ui/hud/mission_objective_feed/mission_objective_feed",
	["content/ui/materials/icons/item_types/poses"] = "packages/ui/hud/mission_objective_feed/mission_objective_feed",
	["content/ui/materials/buttons/triangle"] = "packages/ui/hud/mission_objective_feed/mission_objective_feed",
	["content/ui/materials/icons/system/escape/credits"] = "packages/ui/views/system_view/system_view",
	["content/ui/materials/icons/weapons/actions/melee"] = "packages/ui/views/inventory_view/inventory_view",
	["content/ui/materials/icons/system/escape/leave_mission"] = "packages/ui/views/system_view/system_view",
	["content/ui/textures/nameplates/insignias/default"] = "content/ui/textures/nameplates/insignias/default",
	["content/ui/materials/icons/throwables/hud/cryptic_servo_skull_order_shooting"] = "content/ui/materials/icons/throwables/hud/cryptic_servo_skull_order_shooting",
	["content/ui/materials/hud/interactions/icons/havoc"] = "packages/ui/hud/world_markers/world_markers",
	["content/ui/materials/hud/interactions/icons/objective_side"] = "packages/ui/hud/interaction/interaction",
	["content/ui/materials/hud/interactions/icons/environment_alert"] = "packages/ui/hud/interaction/interaction",
	["content/ui/materials/hud/interactions/icons/default"] = "packages/ui/hud/interaction/interaction",
	["content/ui/materials/hud/interactions/icons/pocketable_medkit"] = "packages/ui/hud/interaction/interaction",
	["content/ui/materials/icons/player_states/dead"] = "packages/ui/hud/team_player_panel/team_player_panel",
	["content/ui/materials/base/ui_portrait_frame_base"] = "packages/ui/hud/team_player_panel/team_player_panel",
	["content/ui/textures/nameplates/portrait_frames/default"] = "packages/ui/hud/team_player_panel/team_player_panel",
	["content/ui/materials/hud/communication_wheel/icons/for_the_emperor"] = "packages/ui/hud/smart_tagging/smart_tagging",
	["content/ui/materials/frames/talents/talent_icon_container"] = "packages/ui/constant_elements/mission_buffs/mission_buffs",
}

function UI.pin_pictures()
	if UI.pictures_pinned or not Managers.package then
		return
	end

	UI.pictures_pinned = true

	for _, package in pairs(UI.PICTURE_PACKAGES) do
		pin(package)
	end
end

function UI.picture_held(name)
	local package = UI.PICTURE_PACKAGES[name]

	if package == nil then
		return true
	end

	UI.pin_pictures()

	local id = UI.pins[package]

	return id ~= nil and id ~= false and Managers.package:has_loaded_id(id)
end

function UI.picture_ready(kind, name)
	if type(name) ~= "string" or name == "" then
		return false
	end

	if UI.PICTURE_PACKAGES[name] then
		return UI.picture_held(name) and Application.can_get_resource(kind, name) == true
	end

	pin(name)

	return Application.can_get_resource(kind, name) == true
end

function UI.playing()
	local play = PLAY()

	return play ~= nil and play.state == "playing"
end

function UI.hide_validation()
	return UI.playing() and (UI.hud_hidden == true or PLAY().dog_eid ~= nil)
end

function UI.add_hide_group(visibility_groups)
	for i = 1, #visibility_groups do
		local group = visibility_groups[i]

		if group.name == UI.hide_group_name then
			group.validation_function = UI.hide_validation

			return false
		end
	end

	table.insert(visibility_groups, 1, {
		name = UI.hide_group_name,
		validation_function = UI.hide_validation,
	})

	return true
end

UI.KEEP_WHEN_HIDDEN = {
	HudElementSmartTagging = true,
}

function UI.keep_when_hidden(definition)
	if type(definition) ~= "table" or not UI.KEEP_WHEN_HIDDEN[definition.class_name] then
		return definition
	end

	local groups = {}
	local copy = {}

	for k, v in pairs(definition) do
		copy[k] = v
	end

	local source = definition.visibility_groups

	for i = 1, #source do
		groups[i] = source[i]
	end

	groups[#groups + 1] = UI.hide_group_name
	copy.visibility_groups = groups

	return copy
end

function UI.extend_hud(elements, visibility_groups)
	local groups = {}

	for i = 1, #visibility_groups do
		groups[i] = visibility_groups[i]
	end

	UI.add_hide_group(groups)

	local list = {}

	for i = 1, #elements do
		list[i] = UI.keep_when_hidden(elements[i])
	end

	local menu = mod.rec.menu

	if menu then
		menu.add_element(list, groups)
	end

	return list, groups
end

function UI.toggle_hud()
	if not UI.playing() then
		return false
	end

	UI.hud_hidden = not UI.hud_hidden

	return true
end

function UI.end_replay()
	if Managers.ui:view_active("system_view") then
		Managers.ui:close_view("system_view")
	end

	local play = PLAY()

	if not play then
		return false
	end

	local X = mod.rec.compat

	if X and X.as_game then
		return X.as_game(play.end_replay)
	end

	return play.end_replay()
end

function UI.end_entry()
	return {
		type = "button",
		icon = "content/ui/materials/icons/system/escape/leave_mission",
		dev_text = mod:localize("end_replay"),
		replays_end_replay = true,
		validation_function = function()
			return UI.playing()
		end,
		trigger_function = function()
			UI.end_replay()
		end,
	}
end

UI.hub_entry_texts = {
	loc_character_view_display_name = true,
	loc_achievements_view_display_name = true,
	loc_social_view_display_name = true,
	loc_group_finder_menu_title = true,
	loc_store_view_display_name = true,
}
UI.hub_entries = setmetatable({}, { __mode = "k" })

function UI.shown_in_replay()
	return true, false
end

function UI.replay_hub_entry(entry)
	local made = UI.hub_entries[entry]

	if not made then
		made = {}

		for key, value in pairs(entry) do
			made[key] = value
		end

		made.validation_function = UI.shown_in_replay
		UI.hub_entries[entry] = made
	end

	return made
end

function UI.with_end_replay(content)
	local out = {}
	local playing = UI.playing()

	for key, list in pairs(content) do
		if type(list) == "table" and #list > 0 then
			local rebuilt = {}
			local placed = false

			for i = 1, #list do
				local entry = list[i]

				if type(entry) == "table" and entry.replays_end_replay then
					placed = true
					rebuilt[#rebuilt + 1] = entry
				elseif type(entry) == "table" and entry.text == UI.leave_text then
					if not placed then
						placed = true
						rebuilt[#rebuilt + 1] = UI.end_entry()
					end

					if not playing then
						rebuilt[#rebuilt + 1] = entry
					end
				elseif playing and type(entry) == "table" and UI.hub_entry_texts[entry.text] then
					rebuilt[#rebuilt + 1] = UI.replay_hub_entry(entry)
				else
					rebuilt[#rebuilt + 1] = entry
				end
			end

			out[key] = rebuilt
		else
			out[key] = list
		end
	end

	return out
end

function UI.replay_hotkeys(base)
	local made = UI.hotkey_cache[base]

	if made then
		return made
	end

	local hotkeys, lookup, disabled = {}, {}, {}

	for k, v in pairs(base.hotkeys or {}) do
		hotkeys[k] = v
	end

	for k, v in pairs(base.lookup or {}) do
		lookup[k] = v
	end

	for k, v in pairs(base.hotkeys_disabled_on_gamepad or {}) do
		disabled[k] = v
	end

	if not hotkeys.hotkey_inventory then
		hotkeys.hotkey_inventory = "inventory_background_view"
		lookup.inventory_background_view = "hotkey_inventory"
		disabled.hotkey_inventory = true
	end

	made = {
		hotkeys = hotkeys,
		lookup = lookup,
		hotkeys_disabled_on_gamepad = disabled,
	}

	UI.hotkey_cache[base] = made

	return made
end

function UI.open_hub_view(view_name, close_with_hotkey)
	local ui_manager = Managers.ui

	if not ui_manager then
		return false
	end

	if ui_manager:chat_using_input() then
		return false
	end

	if ui_manager:view_active(view_name) then
		if close_with_hotkey then
			ui_manager:close_all_views()
		end

		return false
	end

	ui_manager:open_view(view_name, nil, nil, nil, nil, {
		hub_interaction = true,
	})

	return true
end

function UI.install_hub_hotkeys()
	if UI.hub_hotkeys_installed then
		return true
	end

	local other = get_mod("hub_hotkey_menus")

	if not other then
		return false
	end

	UI.hub_hotkeys_installed = true

	for function_name, view_name in pairs(UI.hub_hotkey_views) do
		if type(rawget(other, function_name)) == "function" then
			mod:hook(other, function_name, function(func, self, ...)
				if UI.playing() then
					local close = other:get("close_menu_with_hotkey") ~= false

					UI.open_hub_view(view_name, close)

					return
				end

				return func(self, ...)
			end)
		end
	end

	return true
end

function UI.own_profile_wanted()
	if not UI.playing() then
		return false
	end

	local ui_manager = Managers.ui

	if not ui_manager then
		return false
	end

	local views = ui_manager:active_views()

	for i = 1, #views do
		if UI.own_profile_views[views[i]] then
			return true
		end
	end

	return false
end

function UI.own_body_seen_from_outside(play)
	if play.pov_mode == "free" then
		return true
	end

	local unit = play.local_unit
	local fp = unit and ScriptUnit.has_extension(unit, "first_person_system")

	if not fp or not fp.is_in_first_person_mode then
		return false
	end

	return fp:is_in_first_person_mode() == false
end

function UI.own_nameplate_wanted(my_player)
	local play = PLAY()

	if not play or play.state ~= "playing" then
		return nil
	end

	local player = play.viewer_player
	local teammate = mod.rec.compat.recorder_is_teammate()

	if not player or (player ~= my_player and not teammate) then
		return nil
	end

	local unit = play.local_unit
	local alive = rawget(_G, "ALIVE")

	if not unit or not alive or not alive[unit] then
		return nil
	end

	if not (teammate or UI.own_body_seen_from_outside(play)) or not play.own_body_present() then
		return nil
	end

	return unit, player
end

function UI.scan_without_recorder(func, element, ...)
	local viewer = mod.rec.compat.watching_teammate() and PLAY().viewer_player
	local unit = viewer and viewer.player_unit

	if not unit then
		return func(element, ...)
	end

	viewer.player_unit = nil
	func(element, ...)
	viewer.player_unit = unit
end

function UI.sync_own_nameplate(element)
	local parent = rawget(element, "_parent")
	local my_player = parent and parent:player()
	local unit, player = UI.own_nameplate_wanted(my_player)
	local X = mod.rec.compat
	local teammate = unit ~= nil and X.recorder_is_teammate()
	local tag_player = teammate and X.recorder_squad_player() or player
	local tag_type = unit ~= nil and not teammate and UI.teammate_tag_type(element) or "nameplate_party"
	local own = rawget(element, "_replays_own_plate")

	if own and (own.unit ~= unit or own.teammate ~= teammate or own.player ~= tag_player or own.tag_type ~= tag_type) then
		if own.id then
			Managers.event:trigger("remove_world_marker", own.id)
		end

		own.removed = true
		own = nil

		rawset(element, "_replays_own_plate", nil)
	end

	if unit and not own then
		own = { unit = unit, teammate = teammate, player = tag_player, tag_type = tag_type }

		rawset(element, "_replays_own_plate", own)

		local function placed(id)
			if own.removed then
				Managers.event:trigger("remove_world_marker", id)
			else
				own.id = id
			end
		end

		if teammate then
			X.add_teammate_tag("add_world_marker_unit", "nameplate_party", unit, placed, tag_player)
		else
			Managers.event:trigger("add_world_marker_unit", tag_type, unit, placed, player)
		end
	end

	return unit ~= nil
end

function UI.teammate_tag_type(element)
	local markers = element._parent:element("HudElementWorldMarkers")
	local by_id = markers and rawget(markers, "_markers_by_id")

	if by_id then
		for _, entry in pairs(rawget(element, "_nameplate_units")) do
			local marker = entry.marker_id and by_id[entry.marker_id]

			if marker then
				return marker.type
			end
		end
	end

	return "nameplate_party"
end

function UI.plain_text(text)
	return (string.gsub(text, "{#[^}]*}", ""))
end

function UI.width_per_point(ui_renderer, text, font_type)
	local widths = UI.fit_widths[font_type]

	if not widths then
		widths = {}
		UI.fit_widths[font_type] = widths
	end

	local per_point = widths[text]

	if per_point then
		return per_point
	end

	if UI.fit_count >= UI.FIT_KEEP then
		widths = {}
		UI.fit_widths = { [font_type] = widths }
		UI.fit_count = 0
	end

	local UIRenderer = require("scripts/managers/ui/ui_renderer")

	per_point = UIRenderer.text_size(ui_renderer, UI.plain_text(text), font_type, 100) / 100
	widths[text] = per_point
	UI.fit_count = UI.fit_count + 1

	return per_point
end

function UI.fit_size(per_point, font_size, width)
	local wanted = per_point + UI.FIT_SLACK

	if font_size * wanted <= width then
		return font_size
	end

	return math.max(1, math.floor(width / wanted))
end

function UI.fitted_size(ui_renderer, text, font_type, font_size, width)
	return UI.fit_size(UI.width_per_point(ui_renderer, text, font_type), font_size, width)
end

function UI.tick(dt)
	local play = PLAY()

	if not play then
		return
	end

	if not UI.playing() then
		UI.hud_hidden = false

		return
	end

	if play.show_own_profile then
		play.show_own_profile(UI.own_profile_wanted())
	end
end

function UI.install()
	if UI.installed then
		return
	end

	UI.installed = true

	mod:hook(CLASS.UIHud, "init", function(func, self, elements, visibility_groups, ...)
		if type(elements) == "table" and type(visibility_groups) == "table" then
			local list, groups = UI.extend_hud(elements, visibility_groups)

			return func(self, list, groups, ...)
		end

		return func(self, elements, visibility_groups, ...)
	end)

	mod:hook(CLASS.SystemView, "_setup_content_widgets", function(func, self, content, scenegraph_id, callback_name, ...)
		if type(content) == "table" then
			return func(self, UI.with_end_replay(content), scenegraph_id, callback_name, ...)
		end

		return func(self, content, scenegraph_id, callback_name, ...)
	end)

	mod:hook(CLASS.StateMainMenu, "update", function(func, self, main_dt, main_t, ...)
		local play = PLAY()

		if play and play.main_menu_transition then
			local next_state, next_context = play.main_menu_transition(self)

			if next_state then
				return next_state, next_context
			end
		end

		return func(self, main_dt, main_t, ...)
	end)

	PLAY().replay_hook(CLASS.HudElementNameplates, "_nameplate_extension_scan", function(func, self, ...)
		UI.scan_without_recorder(func, self, ...)
		UI.sync_own_nameplate(self)
	end)

	PLAY().replay_hook(CLASS.UIManager, "handle_view_hotkeys", function(func, self, hotkey_settings, ...)
		if type(hotkey_settings) == "table" and UI.playing() then
			return func(self, UI.replay_hotkeys(hotkey_settings), ...)
		end

		return func(self, hotkey_settings, ...)
	end)
end

return UI

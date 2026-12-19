local mod = get_mod("Replays")

local CARD = {}

local UISettings = require("scripts/settings/ui/ui_settings")
local UIHudSettings = require("scripts/settings/ui/ui_hud_settings")

CARD.SLOTS = { "slot_primary", "slot_secondary" }
CARD.CURIO_SLOTS = { "slot_attachment_1", "slot_attachment_2", "slot_attachment_3" }
CARD.TALENT_TYPES = { "ability", "tactical", "aura", "keystone" }
CARD.MAX_BLESSINGS = 2
CARD.CURIO_LINES = 4
CARD.CURIO_BLESSING_ICON = "content/ui/materials/icons/perks/perk_level_05"
CARD.TALENT_SETTINGS = "scripts/ui/views/talent_builder_view/talent_builder_view_settings"
CARD.PORTRAIT_MATERIAL = "content/ui/materials/base/ui_portrait_frame_base"
CARD.DEFAULT_FRAME = "content/ui/textures/nameplates/portrait_frames/default"
CARD.PORTRAIT_CONTEXT = { size = { 140, 160 } }
CARD.DEFAULT_INSIGNIA = "content/ui/textures/nameplates/insignias/default"

CARD.IDENTITY_SURFACE = "team_hud"
CARD.TALENT_VIEW_PACKAGE = "packages/ui/views/talent_builder_view/talent_builder_view"

CARD.L = {
	pad = 20,
	back_y = 16,
	back_w = 140,
	back_h = 34,
	build_w = 220,
	top_y = 66,
	insignia_w = 60,
	portrait_w = 140,
	portrait_h = 160,
	name_size = 20,
	name_h = 78,
	title_size = 18,
	class_size = 17,
	stats_y = 248,
	stats_h = 58,
	stats_gap = 4,
	stat_label_size = 16,
	stat_value_size = 24,
	weapons_y = 384,
	weapon_h = 84,
	weapon_gap = 8,
	icon_w = 203,
	icon_h = 76,
	icon_color = { 255, 216, 229, 207 },
	weapon_name_size = 21,
	weapon_name_h = 28,
	blessing_h = 26,
	blessing_text_size = 18,
	curios_y = 568,
	curio_h = 26,
	curio_icon = 20,
	curio_text_size = 18,
	tip_line_h = 28,
	tip_pad = 8,
	tip_text_size = 18,
	talents_y = 656,
	talent_size = 88,
	talent_text_h = 50,
	talent_text_size = 17,
	row_h = 30,
	row_glow = 0.6,
}

CARD.NO_STATS = { kills = 0, elites = 0, specials = 0, damage = 0, seconds = 0, revives = 0, rescues = 0, medicae = 0, ammo = 0, downs = 0, deaths = 0 }
CARD.STAT_ROWS = {
	{ "kills", "elites", "specials", "damage", "dps" },
	{ "downs", "deaths", "rescues", "revives", "medicae", "ammo" },
}
function CARD.stats_row_y(row)
	local L = CARD.L

	return L.stats_y + (row - 1) * (L.stats_h + L.stats_gap)
end

function CARD.stats_bottom()
	return CARD.stats_row_y(#CARD.STAT_ROWS) + CARD.L.stats_h
end

function CARD.stat_value(stats, key)
	if key == "damage" then
		return stats.damage + (stats.companion or 0)
	end

	if key == "dps" then
		return stats.seconds > 0 and math.floor(CARD.stat_value(stats, "damage") / stats.seconds) or 0
	end

	return stats[key]
end

function CARD.stat_text(value)
	local text = string.reverse((string.gsub(string.reverse(tostring(value)), "(%d%d%d)", "%1,")))

	return (string.gsub(text, "^,", ""))
end

function CARD.inspect_player(profile, name)
	local me = Managers.player:local_player_safe(1)
	local player = {}

	function player:profile()
		return profile
	end

	function player:name()
		return name
	end

	function player:peer_id()
		return me:peer_id()
	end

	function player:local_player_id()
		return me:local_player_id()
	end

	function player:archetype_name()
		return profile.archetype.name
	end

	function player:character_id()
		return profile.character_id
	end

	return player
end

function CARD.has_full_build(profile)
	return type(profile) == "table" and type(profile.archetype) == "table" and type(profile.archetype.talent_layout_file_path) == "string"
		and type(profile.selected_nodes) == "table" and type(profile.talent_points) == "number"
end

function CARD.portrait_renderer()
	return Managers.ui._back_buffer_render_handlers.cosmetics
end

CARD.portrait_count = 0

function CARD.portrait_profile(profile)
	local copy = {}

	for key, value in pairs(profile) do
		copy[key] = value
	end

	CARD.portrait_count = CARD.portrait_count + 1
	copy.character_id = "replays_card_" .. CARD.portrait_count

	return copy
end

function CARD.weapon_text_x()
	local L = CARD.L

	return L.pad + L.icon_w + 14
end

function CARD.weapon_text_top()
	local L = CARD.L

	return (L.weapon_h - L.weapon_name_h - CARD.MAX_BLESSINGS * L.blessing_h) * 0.5
end

function CARD.plain(text)
	return (string.gsub(tostring(text or ""), "{#[^}]*}", ""))
end

function CARD.name_color(text)
	local r, g, b = string.match(tostring(text or ""), "{#color%((%d+),%s*(%d+),%s*(%d+)")

	if not r then
		return nil
	end

	return { 255, math.min(255, tonumber(r)), math.min(255, tonumber(g)), math.min(255, tonumber(b)) }
end

function CARD.progression(text)
	local level, xp, in_level, needed = string.match(tostring(text or ""), "^(%d+);(%d+);(%-?%d+);(%-?%d+)")

	if not level then
		return nil
	end

	return {
		currentLevel = tonumber(level),
		currentXp = tonumber(xp),
		currentXpInLevel = tonumber(in_level),
		neededXpForNextLevel = tonumber(needed),
	}
end

function CARD.true_level(progression, xp_table)
	local level = progression and progression.currentLevel
	local xp = progression and progression.currentXp

	if not level then
		return nil
	end

	if type(xp_table) ~= "table" or #xp_table < 2 or not xp or level < #xp_table then
		return level
	end

	local cap = tonumber(xp_table[#xp_table])
	local before = tonumber(xp_table[#xp_table - 1])

	if not cap or not before or cap <= before then
		return level
	end

	return #xp_table + math.floor(math.max(xp - cap, 0) / (cap - before))
end

function CARD.prestige(progression, xp_table)
	local xp = progression and progression.currentXp
	local cap = type(xp_table) == "table" and tonumber(xp_table[#xp_table])

	if not xp or not cap or cap <= 0 then
		return nil
	end

	return math.floor(xp / cap)
end

function CARD.havoc(text)
	local weekly, all_time = string.match(tostring(text or ""), "^(%d+);(%d+)$")

	weekly, all_time = tonumber(weekly), tonumber(all_time)

	return weekly and weekly > 0 and weekly or nil, all_time and all_time > 0 and all_time or nil
end

function CARD.find_account(summary, name)
	local meta = type(summary) == "table" and type(summary.meta) == "table" and summary.meta or {}
	local closing = type(summary) == "table" and type(summary.closing) == "table" and summary.closing or {}
	local wanted = CARD.plain(name)
	local lists = { closing.roster, closing.players, meta.players }

	for l = 1, #lists do
		local list = type(lists[l]) == "table" and lists[l] or {}

		for i = #list, 1, -1 do
			local p = list[i]

			if type(p) == "table" and type(p.account_id) == "string" and CARD.plain(p.name) == wanted then
				return p.account_id
			end
		end
	end

	return nil
end

function CARD.record(data, xp_table)
	local extras = data.extras or {}
	local progression = CARD.progression(extras.progression)
	local weekly, all_time = CARD.havoc(extras.havoc)
	local color = data.color
	local account_name = extras.account_name and string.gsub(extras.account_name, "^[\238\239][\128-\191][\128-\191] ", "")

	return {
		account_id = data.account_id,
		account_name = account_name ~= "" and account_name or nil,
		all_time_havoc = all_time,
		character_id = extras.character_id or data.profile.character_id,
		character_name = data.name,
		platform = extras.platform,
		prestige = CARD.prestige(progression, xp_table),
		profile = data.profile,
		slot_color = color and { color[2], color[3], color[4] } or nil,
		true_level = CARD.true_level(progression, xp_table) or tonumber(data.profile.current_level),
		weekly_havoc = weekly,
	}
end

function CARD.panel_prefix(data)
	local archetype = type(data.profile) == "table" and data.profile.archetype
	local symbol = type(archetype) == "table" and UISettings.archetype_font_icon[archetype.name] or data.glyph

	if type(symbol) ~= "string" or symbol == "" then
		return ""
	end

	local color = data.color

	if color then
		return string.format("{#color(%d,%d,%d)}%s{#reset()} ", color[2], color[3], color[4], symbol)
	end

	return symbol .. " "
end

function CARD.recorded_name(data)
	local extras = data.extras
	local shown = type(extras) == "table" and extras.shown_name

	return type(shown) == "string" and shown ~= "" and shown or nil
end

function CARD.colored(text, color)
	return string.format("{#color(%d,%d,%d)}%s{#reset()}", color[2], color[3], color[4], text)
end

function CARD.recolored(text, color)
	local tag = string.match(text, "{#color%([^)]*%)}")

	if not tag then
		return CARD.colored(text, color)
	end

	local wanted = string.format("{#color(%d,%d,%d)}", color[2], color[3], color[4])

	return (string.gsub(text, string.gsub(tag, "%p", "%%%0"), wanted))
end

function CARD.player_extras(extras, player)
	local own = type(extras) == "table" and extras[CARD.plain(player.name)] or nil
	local shown = player.extra and type(own) == "table" and own.shown_name

	if type(shown) ~= "string" or shown == "" then
		return own
	end

	local copy = {}

	for key, value in pairs(own) do
		copy[key] = value
	end

	copy.shown_name = CARD.recolored(shown, player.color)

	return copy
end

function CARD.player_name(player)
	return player.extra and CARD.colored(CARD.plain(player.name), player.color) or tostring(player.name)
end

function CARD.player_color(player)
	return player.extra and player.color or CARD.name_color(player.name) or player.color
end

function CARD.identity(data)
	local shown = CARD.recorded_name(data)

	if shown then
		return shown
	end

	local prefix = CARD.panel_prefix(data)
	local syn = get_mod("state_your_name")
	local identity = syn and syn.identity

	if type(identity) == "table" and type(identity.compose) == "function" and type(identity.surface_enabled) == "function"
		and identity:surface_enabled(CARD.IDENTITY_SURFACE) then
		local text = identity:compose(CARD.record(data, identity.xp_table), CARD.IDENTITY_SURFACE)

		if type(text) == "string" and text ~= "" then
			return prefix .. text
		end
	end

	return prefix .. (data.raw_name or data.name)
end

function CARD.shown_color(data)
	local extras = type(data) == "table" and data.extras
	local recorded = type(extras) == "table" and extras.shown_name_color

	if type(recorded) == "string" then
		local a, r, g, b = string.match(recorded, "^(%d+),(%d+),(%d+),(%d+)$")

		if a then
			return { tonumber(a), tonumber(r), tonumber(g), tonumber(b) }
		end
	end

	local tint = UIHudSettings.color_tint_main_1

	return { tint[1], tint[2], tint[3], tint[4] }
end

function CARD.icon_ready(icon)
	local UI = mod.rec.ui

	return UI.package_ready(icon, true) and UI.picture_ready("material", icon)
end

function CARD.talent_packages_ready(profile)
	local UI = mod.rec.ui
	local archetype = type(profile) == "table" and profile.archetype

	if type(archetype) ~= "table" then
		return false
	end

	local view = UI.package_ready(CARD.TALENT_VIEW_PACKAGE, true)
	local talents = UI.package_ready(archetype.talents_package_path)
	local specialization = UI.package_ready(archetype.specialization_talent_package_path)

	return view and talents and specialization
end

local function texture_fine(name)
	return name == nil or mod.rec.ui.picture_ready("texture", name)
end

function CARD.talents_ready(profile, talents)
	if not CARD.talent_packages_ready(profile) then
		return false
	end

	for t = 1, #CARD.TALENT_TYPES do
		local talent = type(talents) == "table" and talents[t]

		if talent and not (texture_fine(talent.icon) and texture_fine(talent.frame) and texture_fine(talent.mask) and texture_fine(talent.gradient)) then
			return false
		end
	end

	return true
end

function CARD.joined(chunks, strings)
	if type(chunks) ~= "table" or #chunks == 0 or type(strings) ~= "table" then
		return nil
	end

	local parts = {}

	for i = 1, #chunks do
		local part = strings[chunks[i]]

		if type(part) ~= "string" then
			return nil
		end

		parts[i] = part
	end

	return table.concat(parts)
end

function CARD.find_json(summary, name)
	local meta = type(summary) == "table" and type(summary.meta) == "table" and summary.meta or {}
	local closing = type(summary) == "table" and type(summary.closing) == "table" and summary.closing or {}
	local header = type(meta.players) == "table" and meta.players or {}
	local wanted = CARD.plain(name)

	if wanted == "" then
		return nil
	end

	local function header_json(uid)
		if uid == nil then
			return nil
		end

		for i = 1, #header do
			local h = header[i]

			if type(h) == "table" and h.unique_id == uid and type(h.profile_json) == "string" and h.profile_json ~= "" then
				return h.profile_json
			end
		end

		return nil
	end

	local roster = type(closing.roster) == "table" and closing.roster or {}

	for i = #roster, 1, -1 do
		local e = roster[i]

		if type(e) == "table" and CARD.plain(e.name) == wanted then
			local json = CARD.joined(e.chunks, summary.strings) or header_json(e.uid)

			if json then
				return json
			end
		end
	end

	local lists = { closing.players, header }

	for l = 1, #lists do
		local list = type(lists[l]) == "table" and lists[l] or {}

		for i = 1, #list do
			local p = list[i]

			if type(p) == "table" and type(p.profile_json) == "string" and p.profile_json ~= "" and CARD.plain(p.name) == wanted then
				return p.profile_json
			end
		end
	end

	return nil
end

function CARD.picked(tier)
	if type(tier) == "number" then
		return tier > 0
	end

	return tier ~= nil and tier ~= false
end

function CARD.counts_as(node)
	if node.type ~= "keystone" then
		return true
	end

	local requirements = type(node.requirements) == "table" and node.requirements
	local group = requirements and requirements.exclusive_group

	return type(group) == "string" and string.find(group, "^keystone") ~= nil
end

function CARD.talents(profile)
	local out = {}
	local archetype = type(profile) == "table" and profile.archetype
	local path = type(archetype) == "table" and archetype.talent_layout_file_path
	local chosen = type(profile) == "table" and profile.talents

	if type(path) ~= "string" or type(chosen) ~= "table" then
		return out
	end

	local layout = require(path)
	local by_type = require(CARD.TALENT_SETTINGS).settings_by_node_type
	local definitions = type(archetype.talents) == "table" and archetype.talents or {}
	local nodes = type(layout) == "table" and type(layout.nodes) == "table" and layout.nodes or {}
	local index_of = {}

	for i = 1, #CARD.TALENT_TYPES do
		index_of[CARD.TALENT_TYPES[i]] = i
	end

	for i = 1, #nodes do
		local node = nodes[i]
		local index = type(node) == "table" and index_of[node.type]

		if index and not out[index] and CARD.counts_as(node) and CARD.picked(chosen[node.talent]) then
			local look = by_type[node.type] or by_type.default
			local definition = definitions[node.talent]
			local display_name = type(definition) == "table" and definition.display_name

			out[index] = {
				talent = node.talent,
				icon = node.icon,
				frame = look.frame,
				mask = look.icon_mask,
				gradient = look.gradient_map,
				name = display_name and Localize(display_name) or tostring(node.talent),
			}
		end
	end

	CARD.loadout_talents(profile, out, by_type)

	return out
end

CARD.LOADOUT_SLOTS = { ability = 1, blitz = 2, aura = 3 }

function CARD.loadout_talents(profile, out, by_type)
	if type(profile.runtime_talents) ~= "table" then
		return
	end

	local CharacterSheet = require("scripts/utilities/character_sheet")
	local loadout = { ability = {}, blitz = {}, aura = {} }
	local acts_of_faith = profile.archetype.name == "dauntless"

	CharacterSheet.class_loadout(profile, loadout, nil, profile.talents)

	for kind, index in pairs(CARD.LOADOUT_SLOTS) do
		local entry = loadout[kind]
		local talent = entry.talent

		if not out[index] and type(talent) == "table" and not talent.is_dummy_ability then
			local node_type = acts_of_faith and kind ~= "aura" and "ability_choice" or CARD.TALENT_TYPES[index]
			local look = by_type[node_type] or by_type.default

			out[index] = {
				talent = talent.name,
				icon = entry.icon,
				frame = look.frame,
				mask = look.icon_mask,
				gradient = look.gradient_map,
				name = talent.display_name and Localize(talent.display_name) or tostring(talent.name),
			}
		end
	end
end

function CARD.weapons(profile)
	local out = {}
	local loadout = type(profile) == "table" and profile.loadout

	if type(loadout) ~= "table" then
		return out
	end

	local Items = require("scripts/utilities/items")
	local MasterItems = require("scripts/backend/master_items")

	for s = 1, #CARD.SLOTS do
		local item = loadout[CARD.SLOTS[s]]

		if type(item) == "table" then
			local entry = {
				item = item,
				name = Items.display_name(item),
				icon = type(item.hud_icon) == "string" and item.hud_icon ~= "" and item.hud_icon or nil,
				blessings = {},
			}
			local traits = type(item.traits) == "table" and item.traits or {}

			for i = 1, #traits do
				local trait = traits[i]
				local trait_item = type(trait) == "table" and type(trait.id) == "string" and MasterItems.get_item(trait.id)

				if trait_item and #entry.blessings < CARD.MAX_BLESSINGS then
					entry.blessings[#entry.blessings + 1] = Localize(trait_item.display_name)
				end
			end

			out[s] = entry
		end
	end

	return out
end

function CARD.curio_line(trait, Items, MasterItems, is_blessing)
	local trait_item = type(trait) == "table" and type(trait.id) == "string" and MasterItems.get_item(trait.id)

	if not trait_item then
		return nil
	end

	local text = Items.trait_description(trait_item, trait.rarity, trait.value)

	if type(text) ~= "string" or text == "" then
		return nil
	end

	return {
		text = text,
		icon = is_blessing and CARD.CURIO_BLESSING_ICON or Items.perk_textures(trait_item, trait.rarity),
	}
end

function CARD.curios(profile)
	local out = {}
	local loadout = type(profile) == "table" and profile.loadout

	if type(loadout) ~= "table" then
		return out
	end

	local Items = require("scripts/utilities/items")
	local MasterItems = require("scripts/backend/master_items")

	for s = 1, #CARD.CURIO_SLOTS do
		local item = loadout[CARD.CURIO_SLOTS[s]]

		if type(item) == "table" then
			local lines = {}
			local lists = { item.traits, item.perks }

			for l = 1, #lists do
				local list = type(lists[l]) == "table" and lists[l] or {}

				for i = 1, #list do
					local line = #lines < CARD.CURIO_LINES and CARD.curio_line(list[i], Items, MasterItems, l == 1)

					if line then
						lines[#lines + 1] = line
					end
				end
			end

			if #lines > 0 then
				out[#out + 1] = lines
			end
		end
	end

	return out
end

function CARD.build(summary, player, extras)
	local json = CARD.find_json(summary, player and player.name)

	if not json then
		return nil
	end

	local ProfileUtils = require("scripts/utilities/profile_utils")
	local profile = mod.rec.playback.unpack_profile(ProfileUtils, json)

	if type(profile) ~= "table" or type(profile.archetype) ~= "table" then
		return nil
	end

	local loadout = type(profile.loadout) == "table" and profile.loadout or {}
	local name = CARD.plain(player.name)

	return {
		profile = profile,
		name = name,
		raw_name = CARD.player_name(player),
		account_id = CARD.find_account(summary, player.name),
		extras = CARD.player_extras(extras, player),
		color = CARD.player_color(player),
		title = loadout.slot_character_title and ProfileUtils.character_title(profile) or "",
		class = ProfileUtils.character_archetype_title(profile),
		frame_item = loadout.slot_portrait_frame,
		insignia_item = loadout.slot_insignia,
		weapons = CARD.weapons(profile),
		curios = CARD.curios(profile),
		talents = CARD.talents(profile),
	}
end

return CARD

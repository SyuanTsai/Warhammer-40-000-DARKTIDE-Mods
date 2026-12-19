local mod = get_mod("AlwaysOutline")

local Breed = require("scripts/utilities/breed")
local Breeds = require("scripts/settings/breed/breeds")

local BREED_ENEMY_PREFIX = "breed_enemy_"

local function is_enemy_breed(breed)
	return Breed.is_minion(breed)
		and breed.faction_name ~= "imperium"
end

local function get_breed_enemy_outline_name(breed_name)
	return BREED_ENEMY_PREFIX .. breed_name
end

local function get_breed_enemy_setting_id(breed_name, suffix)
	return get_breed_enemy_outline_name(breed_name) .. "_" .. suffix
end

local function get_breed_category(breed)
	local tags = breed.tags or {}

	if breed.is_boss or tags.monster or tags.captain or tags.cultist_captain then
		return "breed_enemy_monsters"
	elseif tags.special then
		return "breed_enemy_specialists"
	elseif tags.elite then
		return "breed_enemy_elites"
	end

	return "breed_enemy_others"
end

local function get_default_priority(category)
	if category == "breed_enemy_monsters" then
		return 1
	elseif category == "breed_enemy_specialists" then
		return 2
	elseif category == "breed_enemy_elites" then
		return 3
	end

	return 4
end

local function get_default_color(category)
	if category == "breed_enemy_monsters" then
		return { r = 0, g = 255, b = 128 }
	elseif category == "breed_enemy_specialists" then
		return { r = 255, g = 238, b = 150 }
	elseif category == "breed_enemy_elites" then
		return { r = 255, g = 0, b = 0 }
	end

	return { r = 255, g = 255, b = 255 }
end

local function create_breed_enemy_widget(breed_name, category)
	local outline_name = get_breed_enemy_outline_name(breed_name)
	local default_color = get_default_color(category)

	return {
		setting_id = outline_name,
		type = "group",
		sub_widgets = {
			{
				setting_id = get_breed_enemy_setting_id(breed_name, "enabled"),
				title = "enable",
				type = "checkbox",
				default_value = true
			},
			{
				setting_id = get_breed_enemy_setting_id(breed_name, "priority"),
				tooltip = "priority_tooltip",
				title = "priority_title",
				type = "numeric",
				default_value = get_default_priority(category),
				range = {1, 10},
				decimals_number = 0
			},
			{
				setting_id = outline_name .. "_r",
				title = "title_r",
				type = "numeric",
				default_value = default_color.r,
				range = {0, 255},
				decimals_number = 0
			},
			{
				setting_id = outline_name .. "_g",
				title = "title_g",
				type = "numeric",
				default_value = default_color.g,
				range = {0, 255},
				decimals_number = 0
			},
			{
				setting_id = outline_name .. "_b",
				title = "title_b",
				type = "numeric",
				default_value = default_color.b,
				range = {0, 255},
				decimals_number = 0
			},
		}
	}
end

local breed_enemy_category_widgets = {
	breed_enemy_monsters = {
		setting_id = "breed_enemy_monsters",
		type = "group",
		sub_widgets = {}
	},
	breed_enemy_specialists = {
		setting_id = "breed_enemy_specialists",
		type = "group",
		sub_widgets = {}
	},
	breed_enemy_elites = {
		setting_id = "breed_enemy_elites",
		type = "group",
		sub_widgets = {}
	},
	breed_enemy_others = {
		setting_id = "breed_enemy_others",
		type = "group",
		sub_widgets = {}
	},
}

local breed_enemy_entries = {}

for breed_name, breed in pairs(Breeds) do
	if is_enemy_breed(breed) then
		breed_enemy_entries[#breed_enemy_entries + 1] = {
			name = breed_name,
			breed = breed,
			sort_name = breed.display_name and Localize(breed.display_name) or breed_name,
		}
	end
end

table.sort(breed_enemy_entries, function(a, b)
	return a.sort_name < b.sort_name
end)

for _, entry in ipairs(breed_enemy_entries) do
	local category = get_breed_category(entry.breed)
	table.insert(
		breed_enemy_category_widgets[category].sub_widgets,
		create_breed_enemy_widget(entry.name, category)
	)
end

local breed_enemy_widgets = {
	setting_id = "breed_enemy_outlines",
	type = "group",
	sub_widgets = {}
}

for _, category in ipairs({
	"breed_enemy_monsters",
	"breed_enemy_specialists",
	"breed_enemy_elites",
	"breed_enemy_others",
}) do
	if #breed_enemy_category_widgets[category].sub_widgets > 0 then
		table.insert(breed_enemy_widgets.sub_widgets, breed_enemy_category_widgets[category])
	end
end

return {
	name = mod:localize("mod_name"),
	description = mod:localize("mod_description"),
	is_togglable = true,
	allow_rehooking = true,
	options = {
		widgets =
		{
			{
				setting_id = "enable_mod",
				title =  "enable",
				tooltip = "enable_mod_tooltip",
				type = "checkbox",
				default_value = true
			},
			{
				setting_id = "all_enemy",
				type = "group",
				sub_widgets =
				{
					{
						setting_id = "all_enemy_enabled",
						title =  "enable",
						type = "checkbox",
						default_value = false
					},
					{
						setting_id = "all_enemy_priority",
						tooltip = "priority_tooltip",
						title = "priority_title",
						type = "numeric",
						default_value = 4,
						range = {1, 10},
						decimals_number = 0
					},
					{
						setting_id = "all_enemy_r",
						title = "title_r",
						type = "numeric",
						default_value = 255,
						range = {0, 255},
						decimals_number = 0
					},
					{
						setting_id = "all_enemy_g",
						title = "title_g",
						type = "numeric",
						default_value = 255,
						range = {0, 255},
						decimals_number = 0
					},
					{
						setting_id = "all_enemy_b",
						title = "title_b",
						type = "numeric",
						default_value = 255,
						range = {0, 255},
						decimals_number = 0
					},
				}
			},
			{
				setting_id = "specialist_enemy",
				type = "group",
				sub_widgets =
				{
					{
						setting_id = "specialist_enemy_enabled",
						title =  "enable",
						type = "checkbox",
						default_value = false
					},
					{
						setting_id = "specialist_enemy_priority",
						tooltip = "priority_tooltip",
						title = "priority_title",
						type = "numeric",
						default_value = 2,
						range = {1, 10},
						decimals_number = 0
					},
					{
						setting_id = "specialist_enemy_r",
						title = "title_r",
						type = "numeric",
						default_value = 0,
						range = {0, 255},
						decimals_number = 0
					},
					{
						setting_id = "specialist_enemy_g",
						title = "title_g",
						type = "numeric",
						default_value = 255,
						range = {0, 255},
						decimals_number = 0
					},
					{
						setting_id = "specialist_enemy_b",
						title = "title_b",
						type = "numeric",
						default_value = 255,
						range = {0, 255},
						decimals_number = 0
					},
				}
			},
			{
				setting_id = "elite_enemy",
				type = "group",
				sub_widgets =
				{
					{
						setting_id = "elite_enemy_enabled",
						title =  "enable",
						type = "checkbox",
						default_value = false
					},
					{
						setting_id = "elite_enemy_priority",
						tooltip = "priority_tooltip",
						title = "priority_title",
						type = "numeric",
						default_value = 3,
						range = {1, 10},
						decimals_number = 0
					},
					{
						setting_id = "elite_enemy_r",
						title = "title_r",
						type = "numeric",
						default_value = 255,
						range = {0, 255},
						decimals_number = 0
					},
					{
						setting_id = "elite_enemy_g",
						title = "title_g",
						type = "numeric",
						default_value = 0,
						range = {0, 255},
						decimals_number = 0
					},
					{
						setting_id = "elite_enemy_b",
						title = "title_b",
						type = "numeric",
						default_value = 0,
						range = {0, 255},
						decimals_number = 0
					},
				}
			},
			{
				setting_id = "monster_enemy",
				type = "group",
				sub_widgets =
				{
					{
						setting_id = "monster_enemy_enabled",
						title =  "enable",
						type = "checkbox",
						default_value = true
					},
					{
						setting_id = "monster_enemy_priority",
						tooltip = "priority_tooltip",
						title = "priority_title",
						type = "numeric",
						default_value = 1,
						range = {1, 10},
						decimals_number = 0
					},
					{
						setting_id = "monster_enemy_r",
						title = "title_r",
						type = "numeric",
						default_value = 0,
						range = {0, 255},
						decimals_number = 0
					},
					{
						setting_id = "monster_enemy_g",
						title = "title_g",
						type = "numeric",
						default_value = 255,
						range = {0, 255},
						decimals_number = 0
					},
					{
						setting_id = "monster_enemy_b",
						title = "title_b",
						type = "numeric",
						default_value = 128,
						range = {0, 255},
						decimals_number = 0
					},
				}
			},
			breed_enemy_widgets,
		},
	},
}

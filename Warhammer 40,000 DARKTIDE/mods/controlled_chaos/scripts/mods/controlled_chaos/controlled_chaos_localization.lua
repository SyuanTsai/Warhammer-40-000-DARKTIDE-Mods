local function c(color_name, text)
	if Color and color_name and Color[color_name] then
		local col = Color[color_name](255, true)
		return string.format("{#color(%d,%d,%d)}%s{#reset()}", col[2], col[3], col[4], text)
	end
	return text
end

local function game_text(key, fallback)
	local manager = Managers and Managers.localization

	if manager and manager.exists and manager.localize then
		local found, exists = pcall(manager.exists, manager, key)

		if found and exists then
			local ok, text = pcall(manager.localize, manager, key)

			if ok and type(text) == "string" and text ~= "" then
				return text
			end
		end
	end

	return fallback
end

local MARK_NAMES = {
	life_steal = "Lifesteal",
	health_regeneration = "Regenerative",
	sacrificial_link = "Sacrificer",
	stagger_immunity = "Stagger Immune",
	cursed_aura = "Aura of Cursedness",
	rotflies_aura = "Aura of Rotflies",
	captain_stimmed = "Stimmed",
	captain_tactical = "Tactical",
	shared_flesh = "Flesh-Bound",
	mirror_step = "Mirrored",
	separation_anxiety = "Dutybound",
	houndmaster_pack_alpha = "Packleader",
	houndmaster_short_leash = "Leashed",
	upset_stomach = "Upset Stomach",
	fuming = "Fuming",
	combustion = "Combustion",
	malign_influence = "Malign Influence",
}

local function mark(id)
	return game_text("loc_grudge_marks_" .. id, MARK_NAMES[id])
end

local CAPTAINS = "Captains"
local TWINS = "Karnak Twins"
local PACK_MASTER = game_text("loc_breed_display_name_chaos_ogryn_houndmaster", "Pack Master")
local BEAST = game_text("loc_breed_display_name_chaos_beast_of_nurgle", "Beast of Nurgle")
local PLAGUE_OGRYN = game_text("loc_breed_display_name_chaos_plage_ogryn", "Plague Ogryn")
local CHAOS_SPAWN = game_text("loc_breed_display_name_chaos_spawn", "Chaos Spawn")
local ANY_BOSS = "Any boss"

local MARK_TITLES = {
	{ "life_steal", "tomato" },
	{ "health_regeneration", "tomato" },
	{ "sacrificial_link", "tomato" },
	{ "stagger_immunity", "tomato" },
	{ "cursed_aura", "tomato" },
	{ "rotflies_aura", "tomato" },
	{ "captain_stimmed", "gold", CAPTAINS },
	{ "captain_tactical", "gold", CAPTAINS },
	{ "shared_flesh", "deep_sky_blue", TWINS },
	{ "mirror_step", "deep_sky_blue", TWINS },
	{ "separation_anxiety", "deep_sky_blue", TWINS },
	{ "houndmaster_pack_alpha", "sandy_brown", PACK_MASTER },
	{ "houndmaster_short_leash", "sandy_brown", PACK_MASTER },
	{ "upset_stomach", "yellow_green", BEAST },
	{ "fuming", "medium_sea_green", PLAGUE_OGRYN },
	{ "combustion", "medium_sea_green", PLAGUE_OGRYN },
	{ "malign_influence", "medium_purple", CHAOS_SPAWN },
}

local function escaped(text)
	return (text:gsub("%%", "%%%%"))
end

local strings = {
	mod_name = {
		en = "Controlled Chaos",
	},
	mod_description = {
		en = "Adds a 'Havoc' difficulty to the Meat Grinder that replicates Havoc enemy health, enemy damage and player debuffs at a chosen Havoc level, plus optional Havoc enemy buffs applied to every enemy spawned in the Meat Grinder (including those from Creature Spawner) and any Blight Marks you choose for every boss spawned there.",
	},
	havoc_level = {
		en = "Havoc Level",
	},
	havoc_level_description = {
		en = "This setting is applied live to the Meat Grinder. Only respawned enemies are affected by changes to this value.",
	},
	enemy_buffs = {
		en = "Enemy Havoc Buffs",
	},
	enemy_buffs_description = {
		en = "Optional Havoc enemy buffs applied to EVERY eligible enemy spawned in the Meat Grinder (including enemies spawned by Creature Spawner), independent of the difficulty. Check any combination. Cranial Corruption / Rotten Armour are mutually exclusive (only one visual override at a time), and only one Contaminated Stimm can be active at a time; everything else stacks, matching live Havoc. Leave all unchecked to disable.",
	},

	buff_cranial_corruption = {
		en = c("light_salmon", "Cranial Corruption"),
	},
	buff_cranial_corruption_description = {
		en = "Visible parasite on its head\nInfested armour override (head)\n+25% movement speed\n+50% hit mass\nSuppression immune\nExplodes on lethal ranged damage (head)",
	},
	buff_pus_hardened_skin = {
		en = c("citadel_ogryn_camo", "Pus-Hardened Skin"),
	},
	buff_pus_hardened_skin_description = {
		en = "89% ranged damage reduction (Havoc 1)\n50% ranged damage reduction (Havoc 40)\nScales inversely with Havoc Level",
	},
	buff_blight_spreads = {
		en = c("olive", "The Blight Spreads"),
	},
	buff_blight_spreads_description = {
		en = "On death, drops a pool of corruption and spreads the buff to nearby enemies.",
	},
	buff_encroaching_garden = {
		en = c("blue_violet", "The Encroaching Garden"),
	},
	buff_encroaching_garden_description = {
		en = "Heals nearby allies without this buff\nHigher stagger resistance",
	},
	buff_final_toll = {
		en = c("ui_red_light", "The Final Toll"),
	},
	buff_final_toll_description = {
		en = "Gains the following buffs under 50% HP:\nStagger immune\n+50% hit mass\n+25% movement speed",
	},
	buff_rampaging_enemies = {
		en = c("item_rarity_5", "Rampaging Enemies"),
	},
	buff_rampaging_enemies_description = {
		en = "When a nearby enemy dies, gains stacks.\nFor each stack:\n+5% damage resistance (Elite)\n+10% damage resistance (non-Elite)\nMax 5 stacks",
	},
	buff_rotten_armour = {
		en = c("citadel_nurgling_green", "Rotten Armour"),
	},
	buff_rotten_armour_description = {
		en = "Infested armour override\n75% damage resistance (above 90% HP)\n+25% damage taken (below 25% HP)\n-15% movement speed\nReleases toxic gas on death",
	},
	buff_nurgles_blessing = {
		en = c("yellow_green", "Nurgle's Blessing"),
	},
	buff_nurgles_blessing_description = {
		en = "-35% damage taken\n+100% stagger resistance\n+20% ranged attack speed\n+25% movement speed\nCan fire more shots per volley",
	},
	buff_stimm_blue = {
		en = c("dodger_blue", "Contaminated Stimm: Blue"),
	},
	buff_stimm_blue_description = {
		en = "Carapace armour override\n+100% hit mass\n-55% damage taken (Carapace)\n-60% damage taken (non-Carapace)",
	},
	buff_stimm_green = {
		en = c("lime", "Contaminated Stimm: Green"),
	},
	buff_stimm_green_description = {
		en = "+70% HP (Havoc 1)\n+100% HP (Havoc 40)\nScales with Havoc Level\n\n-50% damage taken (DoT)",
	},
	buff_stimm_red = {
		en = c("ui_red_light", "Contaminated Stimm: Red"),
	},
	buff_stimm_red_description = {
		en = "+40% melee attack speed\n-90% stagger duration\n+200% stagger resistance",
	},
	buff_stimm_yellow = {
		en = c("citadel_dorn_yellow", "Contaminated Stimm: Yellow"),
	},
	buff_stimm_yellow_description = {
		en = "-35% damage taken\n+400% weakspot damage bonus\n+30% ranged attack speed\n+30% melee attack speed\nCan fire more shots per volley",
	},

	blight_marks = {
		en = "Blight Marks",
	},
	blight_marks_description = {
		en = "Check any number of Blight Marks. Every boss spawned in the Meat Grinder (including bosses from Creature Spawner) receives ALL the checked marks it is eligible for: a boss-specific mark only lands on that boss, and bosses the game excludes from Blight Marks get none. The live game's limits (3 marks per boss, one aura, marks it never combines) are not applied here. Applies to newly spawned bosses. Leave all unchecked to disable.",
	},
	blight_marks_unavailable = {
		en = "Blight Marks are unavailable: the game's Blight Mark tables were not found.",
	},
	blight_marks_unknown = {
		en = "Blight Mark '%s' does not exist in this game version and was skipped.",
	},
	blight_marks_asset_missing = {
		en = "Blight Mark '%s' was skipped: its asset '%s' is not loaded in this session.",
	},

	mark_life_steal_description = {
		en = ANY_BOSS .. "\nHeals itself whenever it damages a player\nHealing = damage dealt x10 / x12 / x15 / x20 / x25 (Sedition to Damnation)",
	},
	mark_health_regeneration_description = {
		en = ANY_BOSS .. " except " .. CAPTAINS .. " and the " .. TWINS .. "\nRegenerates 2% of max health per second\nStarts after 2 seconds without taking damage",
	},
	mark_sacrificial_link_description = {
		en = ANY_BOSS .. "\nLinks to the closest non-boss enemy within 12 m\nWhile linked: takes 50% damage, the other half hits the linked enemy",
	},
	mark_stagger_immunity_description = {
		en = ANY_BOSS .. "\nCannot be staggered\nIn the live game this mark only appears in Maelstrom missions",
	},
	mark_cursed_aura_description = {
		en = ANY_BOSS .. "\n5 m aura: players inside gain a curse stack every 2 seconds\nEach stack: -5% max health, up to 15 stacks, lasts 5 seconds",
	},
	mark_rotflies_aura_description = {
		en = ANY_BOSS .. "\n6 m aura of flies: -25% ranged damage, -15% movement speed, corruption damage over time\nThe boss explodes when it dies",
	},
	mark_captain_stimmed_description = {
		en = CAPTAINS .. "\nUses a combat stimm once it drops to 50% health",
	},
	mark_captain_tactical_description = {
		en = CAPTAINS .. "\nWhen its void shield breaks for the first time: drops a flare and calls in snipers\n1 / 1 / 2 / 2 / 3 snipers (Sedition to Damnation)",
	},
	mark_shared_flesh_description = {
		en = TWINS .. "\nWhile the Twins can see each other: +25% damage dealt\nEach takes 50% damage, the other half hits the other twin",
	},
	mark_mirror_step_description = {
		en = TWINS .. "\nThe Twins swap places every 20 seconds",
	},
	mark_separation_anxiety_description = {
		en = TWINS .. "\nTethered while within 20 m and in line of sight\n1.5 seconds after the tether breaks: enraged, +50% damage dealt\nRe-tethers within 16 m",
	},
	mark_houndmaster_pack_alpha_description = {
		en = PACK_MASTER .. "\n-10% damage taken per living hound, up to -50% with 5 hounds\nIts hounds enrage (+50% damage) when it dies",
	},
	mark_houndmaster_short_leash_description = {
		en = PACK_MASTER .. "\nSummons hounds twice as often, half as many each time",
	},
	mark_upset_stomach_description = {
		en = BEAST .. "\nCarries 2 to 8 swallowed Ragers or Poxbursters (more on higher difficulties)\nSpits one out with each vomit attack, the rest burst out when it dies",
	},
	mark_fuming_description = {
		en = PLAGUE_OGRYN .. "\nLeaves a trail of toxic gas that lingers for 10 seconds",
	},
	mark_combustion_description = {
		en = PLAGUE_OGRYN .. "\nOn fire: leaves a trail of flames and its melee hits set players alight for 4 seconds\nLoses 0.5% of its max health per second",
	},
	mark_malign_influence_description = {
		en = CHAOS_SPAWN .. "\n8 m aura: builds Peril on every player inside, +1.5% per second\nEach hit it lands adds 7.5% Peril",
	},
}

for i = 1, #MARK_TITLES do
	local id, color_name, boss = MARK_TITLES[i][1], MARK_TITLES[i][2], MARK_TITLES[i][3]
	local name = escaped(mark(id))

	strings["mark_" .. id] = { en = c(color_name, boss and name .. " (" .. escaped(boss) .. ")" or name) }
end

return strings

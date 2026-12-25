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

local MARK_TITLES_ZH_TW = {
	life_steal = "生命汲取",
	health_regeneration = "生命再生",
	sacrificial_link = "獻祭者",
	stagger_immunity = "免疫踉蹌",
	cursed_aura = "詛咒光環",
	rotflies_aura = "腐蠅光環",
	captain_stimmed = "興奮劑強化（隊長）",
	captain_tactical = "戰術支援（隊長）",
	shared_flesh = "血肉連結（卡納克雙子）",
	mirror_step = "鏡像移形（卡納克雙子）",
	separation_anxiety = "恪盡職守（卡納克雙子）",
	houndmaster_pack_alpha = "群犬之首（獸群領主）",
	houndmaster_short_leash = "束犬短繩（獸群領主）",
	upset_stomach = "消化不良（納垢巨獸）",
	fuming = "毒氣四溢（瘟疫歐格林）",
	combustion = "自燃（瘟疫歐格林）",
	malign_influence = "邪穢影響（混沌魔物）",
}

local function escaped(text)
	return (text:gsub("%%", "%%%%"))
end

local strings = {
	mod_name = {
		en = "Controlled Chaos",
		["zh-tw"] = "可控混沌",
	},
	mod_description = {
		en = "Adds a 'Havoc' difficulty to the Meat Grinder that replicates Havoc enemy health, enemy damage and player debuffs at a chosen Havoc level, plus optional Havoc enemy buffs applied to every enemy spawned in the Meat Grinder (including those from Creature Spawner) and any Blight Marks you choose for every boss spawned there.",
		["zh-tw"] = "在靈能室加入「浩劫」難度，依選定等級模擬敵人生命值、敵人傷害與玩家減益。可為靈能室中生成的所有符合條件的敵人套用浩劫強化，也可為生成的首領套用所選瘟疫印記，包含由 Creature Spawner 生成的敵人與首領。",
	},
	havoc_level = {
		en = "Havoc Level",
		["zh-tw"] = "浩劫等級",
	},
	havoc_level_description = {
		en = "This setting is applied live to the Meat Grinder. Only respawned enemies are affected by changes to this value.",
		["zh-tw"] = "此設定會立即套用至靈能室。變更數值後，只有重新生成的敵人會受到影響。",
	},
	enemy_buffs = {
		en = "Enemy Havoc Buffs",
		["zh-tw"] = "敵人浩劫強化",
	},
	enemy_buffs_description = {
		en = "Optional Havoc enemy buffs applied to EVERY eligible enemy spawned in the Meat Grinder (including enemies spawned by Creature Spawner), independent of the difficulty. Check any combination. Cranial Corruption / Rotten Armour are mutually exclusive (only one visual override at a time), and only one Contaminated Stimm can be active at a time; everything else stacks, matching live Havoc. Leave all unchecked to disable.",
		["zh-tw"] = "可選的浩劫強化會套用至靈能室中所有符合條件的敵人，包含由 Creature Spawner 生成的敵人，與目前難度無關。可同時勾選多項。顱骨腐敗與腐敗之鎧互斥，同一時間只能套用一種護甲外觀，也只能啟用一種汙染興奮劑。其餘效果可疊加，與正式浩劫相同。全部取消勾選即可停用。",
	},

	buff_cranial_corruption = {
		en = c("light_salmon", "Cranial Corruption"),
		["zh-tw"] = c("light_salmon", "顱骨腐敗"),
	},
	buff_cranial_corruption_description = {
		en = "Visible parasite on its head\nInfested armour override (head)\n+25% movement speed\n+50% hit mass\nSuppression immune\nExplodes on lethal ranged damage (head)",
		["zh-tw"] = "頭部可見寄生體\n頭部護甲改為受感染護甲\n移動速度 +25%\n順劈目標 +50%\n免疫壓制\n頭部受到致命遠程傷害時爆炸",
	},
	buff_pus_hardened_skin = {
		en = c("citadel_ogryn_camo", "Pus-Hardened Skin"),
		["zh-tw"] = c("citadel_ogryn_camo", "硬膿皮膚"),
	},
	buff_pus_hardened_skin_description = {
		en = "89% ranged damage reduction (Havoc 1)\n50% ranged damage reduction (Havoc 40)\nScales inversely with Havoc Level",
		["zh-tw"] = "遠程傷害減免 89%（浩劫 1）\n遠程傷害減免 50%（浩劫 40）\n減免幅度隨浩劫等級升高而降低",
	},
	buff_blight_spreads = {
		en = c("olive", "The Blight Spreads"),
		["zh-tw"] = c("olive", "瘟疫散播"),
	},
	buff_blight_spreads_description = {
		en = "On death, drops a pool of corruption and spreads the buff to nearby enemies.",
		["zh-tw"] = "死亡時留下腐化區域，並將此強化傳給附近的敵人。",
	},
	buff_encroaching_garden = {
		en = c("blue_violet", "The Encroaching Garden"),
		["zh-tw"] = c("blue_violet", "蔓生花園"),
	},
	buff_encroaching_garden_description = {
		en = "Heals nearby allies without this buff\nHigher stagger resistance",
		["zh-tw"] = "治療附近未獲得此強化的友軍\n提高踉蹌抗性",
	},
	buff_final_toll = {
		en = c("ui_red_light", "The Final Toll"),
		["zh-tw"] = c("ui_red_light", "背水一戰"),
	},
	buff_final_toll_description = {
		en = "Gains the following buffs under 50% HP:\nStagger immune\n+50% hit mass\n+25% movement speed",
		["zh-tw"] = "生命值低於 50% 時獲得以下強化：\n免疫踉蹌\n順劈目標 +50%\n移動速度 +25%",
	},
	buff_rampaging_enemies = {
		en = c("item_rarity_5", "Rampaging Enemies"),
		["zh-tw"] = c("item_rarity_5", "蠻橫敵軍"),
	},
	buff_rampaging_enemies_description = {
		en = "When a nearby enemy dies, gains stacks.\nFor each stack:\n+5% damage resistance (Elite)\n+10% damage resistance (non-Elite)\nMax 5 stacks",
		["zh-tw"] = "附近有敵人死亡時獲得層數。\n每層效果：\n傷害抗性 +5%（精英）\n傷害抗性 +10%（非精英）\n最多 5 層",
	},
	buff_rotten_armour = {
		en = c("citadel_nurgling_green", "Rotten Armour"),
		["zh-tw"] = c("citadel_nurgling_green", "腐敗之鎧"),
	},
	buff_rotten_armour_description = {
		en = "Infested armour override\n75% damage resistance (above 90% HP)\n+25% damage taken (below 25% HP)\n-15% movement speed\nReleases toxic gas on death",
		["zh-tw"] = "護甲改為受感染護甲\n傷害抗性 75%（生命值高於 90%）\n所受傷害 +25%（生命值低於 25%）\n移動速度 -15%\n死亡時釋放毒氣",
	},
	buff_nurgles_blessing = {
		en = c("yellow_green", "Nurgle's Blessing"),
		["zh-tw"] = c("yellow_green", "納垢的祝福"),
	},
	buff_nurgles_blessing_description = {
		en = "-35% damage taken\n+100% stagger resistance\n+20% ranged attack speed\n+25% movement speed\nCan fire more shots per volley",
		["zh-tw"] = "所受傷害 -35%\n踉蹌抗性 +100%\n遠程攻擊速度 +20%\n移動速度 +25%\n每輪齊射可發射更多子彈",
	},
	buff_stimm_blue = {
		en = c("dodger_blue", "Contaminated Stimm: Blue"),
		["zh-tw"] = c("dodger_blue", "汙染興奮劑：藍色"),
	},
	buff_stimm_blue_description = {
		en = "Carapace armour override\n+100% hit mass\n-55% damage taken (Carapace)\n-60% damage taken (non-Carapace)",
		["zh-tw"] = "護甲改為甲殼護甲\n順劈目標 +100%\n所受傷害 -55%（甲殼護甲）\n所受傷害 -60%（非甲殼護甲）",
	},
	buff_stimm_green = {
		en = c("lime", "Contaminated Stimm: Green"),
		["zh-tw"] = c("lime", "汙染興奮劑：綠色"),
	},
	buff_stimm_green_description = {
		en = "+70% HP (Havoc 1)\n+100% HP (Havoc 40)\nScales with Havoc Level\n\n-50% damage taken (DoT)",
		["zh-tw"] = "生命值 +70%（浩劫 1）\n生命值 +100%（浩劫 40）\n增幅隨浩劫等級提升\n\n所受持續傷害 -50%",
	},
	buff_stimm_red = {
		en = c("ui_red_light", "Contaminated Stimm: Red"),
		["zh-tw"] = c("ui_red_light", "汙染興奮劑：紅色"),
	},
	buff_stimm_red_description = {
		en = "+40% melee attack speed\n-90% stagger duration\n+200% stagger resistance",
		["zh-tw"] = "近戰攻擊速度 +40%\n踉蹌時間 -90%\n踉蹌抗性 +200%",
	},
	buff_stimm_yellow = {
		en = c("citadel_dorn_yellow", "Contaminated Stimm: Yellow"),
		["zh-tw"] = c("citadel_dorn_yellow", "汙染興奮劑：黃色"),
	},
	buff_stimm_yellow_description = {
		en = "-35% damage taken\n+400% weakspot damage bonus\n+30% ranged attack speed\n+30% melee attack speed\nCan fire more shots per volley",
		["zh-tw"] = "所受傷害 -35%\n弱點傷害加成 +400%\n遠程攻擊速度 +30%\n近戰攻擊速度 +30%\n每輪齊射可發射更多子彈",
	},

	blight_marks = {
		en = "Blight Marks",
		["zh-tw"] = "瘟疫印記",
	},
	blight_marks_description = {
		en = "Check any number of Blight Marks. Every boss spawned in the Meat Grinder (including bosses from Creature Spawner) receives ALL the checked marks it is eligible for: a boss-specific mark only lands on that boss, and bosses the game excludes from Blight Marks get none. The live game's limits (3 marks per boss, one aura, marks it never combines) are not applied here. Applies to newly spawned bosses. Leave all unchecked to disable.",
		["zh-tw"] = "可勾選任意數量的瘟疫印記。靈能室內生成的首領會獲得所有符合資格的已勾選印記，包含由 Creature Spawner 生成的首領。特定首領專用的印記只會套用到對應首領，遊戲原本排除的首領則不受影響。此處不套用正式遊戲的限制（每個首領最多 3 種印記、只能有一種光環、部分印記不能並存）。設定只影響新生成的首領。全部取消勾選即可停用。",
	},
	blight_marks_unavailable = {
		en = "Blight Marks are unavailable: the game's Blight Mark tables were not found.",
		["zh-tw"] = "找不到遊戲的瘟疫印記資料，無法使用瘟疫印記。",
	},
	blight_marks_unknown = {
		en = "Blight Mark '%s' does not exist in this game version and was skipped.",
		["zh-tw"] = "此遊戲版本沒有「%s」瘟疫印記，已略過。",
	},
	blight_marks_asset_missing = {
		en = "Blight Mark '%s' was skipped: its asset '%s' is not loaded in this session.",
		["zh-tw"] = "已略過瘟疫印記「%s」，因目前遊戲階段尚未載入資源「%s」。",
	},

	mark_life_steal_description = {
		en = ANY_BOSS .. "\nHeals itself whenever it damages a player\nHealing = damage dealt x10 / x12 / x15 / x20 / x25 (Sedition to Damnation)",
		["zh-tw"] = "所有首領\n每次對玩家造成傷害時回復自身生命值\n治療量為造成傷害的 10／12／15／20／25 倍（從暴動到詛咒難度）",
	},
	mark_health_regeneration_description = {
		en = ANY_BOSS .. " except " .. CAPTAINS .. " and the " .. TWINS .. "\nRegenerates 2% of max health per second\nStarts after 2 seconds without taking damage",
		["zh-tw"] = "所有首領，隊長及卡納克雙子除外\n未受傷害滿 2 秒後開始，每秒回復 2% 的最大生命值",
	},
	mark_sacrificial_link_description = {
		en = ANY_BOSS .. "\nLinks to the closest non-boss enemy within 12 m\nWhile linked: takes 50% damage, the other half hits the linked enemy",
		["zh-tw"] = "所有首領\n與 12 公尺內最近的非首領敵人連結\n連結期間，自己只承受 50% 傷害，其餘由連結對象承受",
	},
	mark_stagger_immunity_description = {
		en = ANY_BOSS .. "\nCannot be staggered\nIn the live game this mark only appears in Maelstrom missions",
		["zh-tw"] = "所有首領\n免疫踉蹌\n在正式遊戲中，此印記僅出現在大漩渦任務",
	},
	mark_cursed_aura_description = {
		en = ANY_BOSS .. "\n5 m aura: players inside gain a curse stack every 2 seconds\nEach stack: -5% max health, up to 15 stacks, lasts 5 seconds",
		["zh-tw"] = "所有首領\n5 公尺光環，範圍內的玩家每 2 秒獲得 1 層詛咒\n每層使最大生命值 -5%，最多 15 層，持續 5 秒",
	},
	mark_rotflies_aura_description = {
		en = ANY_BOSS .. "\n6 m aura of flies: -25% ranged damage, -15% movement speed, corruption damage over time\nThe boss explodes when it dies",
		["zh-tw"] = "所有首領\n6 公尺腐蠅光環，範圍內玩家遠程傷害 -25%、移動速度 -15%，並持續受到腐化傷害\n首領死亡時會爆炸",
	},
	mark_captain_stimmed_description = {
		en = CAPTAINS .. "\nUses a combat stimm once it drops to 50% health",
		["zh-tw"] = "隊長\n生命值降至 50% 時使用戰鬥興奮劑",
	},
	mark_captain_tactical_description = {
		en = CAPTAINS .. "\nWhen its void shield breaks for the first time: drops a flare and calls in snipers\n1 / 1 / 2 / 2 / 3 snipers (Sedition to Damnation)",
		["zh-tw"] = "隊長\n虛空護盾首次破裂時，會投擲信號彈呼叫狙擊手\n狙擊手人數為 1／1／2／2／3（從暴動到詛咒難度）",
	},
	mark_shared_flesh_description = {
		en = TWINS .. "\nWhile the Twins can see each other: +25% damage dealt\nEach takes 50% damage, the other half hits the other twin",
		["zh-tw"] = "卡納克雙子\n雙子互在彼此視線內時，各自造成的傷害 +25%\n雙子各自只承受 50% 傷害，其餘由另一人承受",
	},
	mark_mirror_step_description = {
		en = TWINS .. "\nThe Twins swap places every 20 seconds",
		["zh-tw"] = "卡納克雙子\n雙子每 20 秒互換位置",
	},
	mark_separation_anxiety_description = {
		en = TWINS .. "\nTethered while within 20 m and in line of sight\n1.5 seconds after the tether breaks: enraged, +50% damage dealt\nRe-tethers within 16 m",
		["zh-tw"] = "卡納克雙子\n雙子在 20 公尺內且互在彼此視線內時維持連結\n連結中斷 1.5 秒後陷入狂怒，造成的傷害 +50%\n進入 16 公尺內時重新連結",
	},
	mark_houndmaster_pack_alpha_description = {
		en = PACK_MASTER .. "\n-10% damage taken per living hound, up to -50% with 5 hounds\nIts hounds enrage (+50% damage) when it dies",
		["zh-tw"] = "獸群領主\n每有 1 隻獵犬存活，所受傷害 -10%，5 隻時最多 -50%\n獸群領主死亡時，牠的獵犬陷入狂怒（傷害 +50%）",
	},
	mark_houndmaster_short_leash_description = {
		en = PACK_MASTER .. "\nSummons hounds twice as often, half as many each time",
		["zh-tw"] = "獸群領主\n召喚獵犬的頻率加倍，每次召喚的數量減半",
	},
	mark_upset_stomach_description = {
		en = BEAST .. "\nCarries 2 to 8 swallowed Ragers or Poxbursters (more on higher difficulties)\nSpits one out with each vomit attack, the rest burst out when it dies",
		["zh-tw"] = "納垢巨獸\n體內有 2 到 8 隻被吞下的狂怒者或瘟疫爆者（難度越高越多）\n每次嘔吐攻擊會吐出 1 隻，剩下的會在巨獸死亡時破體而出",
	},
	mark_fuming_description = {
		en = PLAGUE_OGRYN .. "\nLeaves a trail of toxic gas that lingers for 10 seconds",
		["zh-tw"] = "瘟疫歐格林\n沿途留下持續 10 秒的毒氣",
	},
	mark_combustion_description = {
		en = PLAGUE_OGRYN .. "\nOn fire: leaves a trail of flames and its melee hits set players alight for 4 seconds\nLoses 0.5% of its max health per second",
		["zh-tw"] = "瘟疫歐格林\n著火時沿途留下火焰，近戰命中會使玩家燃燒 4 秒\n每秒失去 0.5% 最大生命值",
	},
	mark_malign_influence_description = {
		en = CHAOS_SPAWN .. "\n8 m aura: builds Peril on every player inside, +1.5% per second\nEach hit it lands adds 7.5% Peril",
		["zh-tw"] = "混沌魔物\n8 公尺光環，範圍內每位玩家的靈能危險值每秒 +1.5%\n混沌魔物每次命中都會使受擊玩家的靈能危險值 +7.5%",
	},
}

for i = 1, #MARK_TITLES do
	local id, color_name, boss = MARK_TITLES[i][1], MARK_TITLES[i][2], MARK_TITLES[i][3]
	local name = escaped(mark(id))

	strings["mark_" .. id] = { en = c(color_name, boss and name .. " (" .. escaped(boss) .. ")" or name) }
	strings["mark_" .. id]["zh-tw"] = c(color_name, escaped(MARK_TITLES_ZH_TW[id]))
end

return strings

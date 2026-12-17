local function c(color_name, text)
	if Color and color_name and Color[color_name] then
		local col = Color[color_name](255, true)
		return string.format("{#color(%d,%d,%d)}%s{#reset()}", col[2], col[3], col[4], text)
	end
	return text
end

return {
	mod_name = {
		en = "Controlled Chaos",
		["zh-tw"] = "可控混沌",
	},
	mod_description = {
		en = "Adds a 'Havoc' difficulty to the Meat Grinder that replicates Havoc enemy health, enemy damage and player debuffs at a chosen Havoc level, plus optional Havoc enemy buffs applied to every enemy spawned in the Meat Grinder (including those from Creature Spawner).",
		["zh-tw"] = "在靈能室加入「浩劫」難度，依選定等級模擬敵人生命值、敵人傷害與玩家減益。也可為靈能室中生成的所有符合條件的敵人套用浩劫強化，包含由 Creature Spawner 生成的敵人。",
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
}

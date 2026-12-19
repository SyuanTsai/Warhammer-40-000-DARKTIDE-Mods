local Breed = require("scripts/utilities/breed")
local Breeds = require("scripts/settings/breed/breeds")

local BREED_ENEMY_PREFIX = "breed_enemy_"

local loc = {
  mod_name =
  {
    en = "轮廓线",
    ["zh-tw"] = "輪廓線",
  },
  mod_description =
  {
    en = "为敌人添加一个轮廓线，调整后重新进图才会生效",
    ["zh-tw"] = "為敵人添加一個輪廓線，調整後重新進圖才會生效",
    de = "Feinde umreißen",
    ru = "Очертания врагов"
  },
  enable =
  {
    en = "开启",
    ["zh-tw"] = "開啟",
    de = "Aktivieren",
    ru = "Включить"
  },
  enable_mod_tooltip =
  {
    en = "开启或者关闭这个mod",
    ["zh-tw"] = "開啟或者關閉這個mod",
    de = "Mod Aktivieren/Deaktivieren",
    ru = "Включить/выключить мод"
  },
  priority_title =
  {
    en = "Priority",
    de = "Priorität",
    ["zh-cn"] = "优先级",
    ["zh-tw"] = "優先級",
    ru = "Приоритет",
  },
  priority_tooltip =
  {
    en = "lower value = higher priority",
    de = "niedrigerer Wert = höhere Priorität",
    ["zh-cn"] = "值越低 = 越优先",
    ["zh-tw"] = "值越低 = 越優先",
    ru = "меньшее значение = более высокий приоритет",
  },
  title_r =
  {
    en = "R",
    de = "Rot",
    ["zh-cn"] = "红",
    ["zh-tw"] = "紅",
    ru = "Красный",
  },
  title_g =
  {
    en = "G",
    de = "Grün",
    ["zh-cn"] = "绿",
    ["zh-tw"] = "綠",
    ru = "Зелёный",
  },
  title_b = {
    en = "B",
    de = "Blau",
    ["zh-cn"] = "蓝",
    ["zh-tw"] = "藍",
    ru = "Синий",
  },
  -- All enemies
  all_enemy =
  {
    en = "所有敌人",
    ["zh-tw"] = "所有敵人",
    de = "Alle Feinde",
    ru = "Все враги"
  },
  -- Elite
  elite_enemy =
  {
    en = "精英",
    ["zh-tw"] = "精英",
    de = "Elite",
    ru = "Элита"
  },
  -- Specialist
  specialist_enemy =
  {
    en = "特感",
    ["zh-tw"] = "專家",
    de = "Spezialist",
    ru = "Специалист"
  },
  -- Monster
  monster_enemy =
  {
    en = "怪物",
    ["zh-tw"] = "怪物",
    de = "Monstrosität",
    ru = "Монстросити"
  },
  breed_enemy_outlines =
  {
    en = "By enemy",
    ["zh-cn"] = "按敌人",
    ["zh-tw"] = "依敵人",
  },
  breed_enemy_monsters =
  {
    en = "Monsters and bosses",
    ["zh-cn"] = "怪物与首领",
    ["zh-tw"] = "怪物與首領",
  },
  breed_enemy_specialists =
  {
    en = "Specialists",
    ["zh-cn"] = "专家",
    ["zh-tw"] = "專家",
  },
  breed_enemy_elites =
  {
    en = "Elites",
    ["zh-cn"] = "精英",
    ["zh-tw"] = "精英",
  },
  breed_enemy_others =
  {
    en = "Others",
    ["zh-cn"] = "其他",
    ["zh-tw"] = "其他",
  },
}

local function is_enemy_breed(breed)
  return Breed.is_minion(breed)
    and breed.faction_name ~= "imperium"
end

for breed_name, breed in pairs(Breeds) do
  if is_enemy_breed(breed) then
    loc[BREED_ENEMY_PREFIX .. breed_name] = {
      en = breed.display_name and Localize(breed.display_name) or breed_name,
    }
  end
end

return loc

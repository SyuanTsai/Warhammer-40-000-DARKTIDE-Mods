local mod = get_mod("AnotherScoreboard")
local enemies = mod:io_dofile("AnotherScoreboard/scripts/mods/AnotherScoreboard/AnotherScoreboard_enemies")

local localization = {
    player_bot = {
        en = "Bot",
        ["zh-cn"] = "机器人",
        ["zh-tw"] = "電腦隊友",
    },
    player_left_near_end = {
        en = "Left near match end",
        ["zh-cn"] = "临近结束时离开",
        ["zh-tw"] = "任務快結束時離隊",
    },
    external_details_key = {
		en = "External stat details (Tab scoreboard)",
		["zh-cn"] = "外部统计详情（Tab 记分板）",
		["zh-tw"] = "外部統計詳細資料（Tab 記分板）",
	},
    external_details_key_description = {
		en = "Toggle all collapsible external stat groups in the in-mission Tab scoreboard. End screens and history use clickable group headings.",
		["zh-cn"] = "切换任务中 Tab 记分板内所有可折叠的外部统计分组。结算界面和历史记录可点击分组标题。",
		["zh-tw"] = "在任務中的 Tab 記分板，一次展開或收合所有可折疊的外部統計群組。結算畫面和歷史紀錄則可直接點擊群組標題切換。",
	},
    loadout_title = {
		en = "Squad Loadouts",
		["zh-cn"] = "小队配装",
		["zh-tw"] = "小隊裝備",
	},
    loadout_equipment = {
        en = "Weapons & Signature Talents",
        ["zh-cn"] = "武器与标志性天赋",
        ["zh-tw"] = "武器與特色天賦",
    },
    loadout_tree = {
        en = "Talent Tree",
        ["zh-cn"] = "天赋树",
        ["zh-tw"] = "天賦樹",
    },
    loadout_readonly = {
        en = "MISSION SNAPSHOT  /  READ ONLY",
        ["zh-cn"] = "任务快照 / 只读",
        ["zh-tw"] = "任務當時的裝備紀錄  /  僅供查看",
    },
    loadout_missing = {
        en = "No loadout was recorded for this player.\nLoadouts are saved with new mission results.",
        ["zh-cn"] = "未记录该玩家的配装。\n新的任务结果保存后才会记录配装。",
        ["zh-tw"] = "沒有這名玩家的裝備紀錄。\n裝備會隨新的任務結果一起儲存。",
    },
    loadout_no_weapon = {
        en = "Weapon not recorded",
        ["zh-cn"] = "未记录武器",
        ["zh-tw"] = "沒有武器紀錄",
    },
    loadout_no_selection = {
        en = "None recorded",
        ["zh-cn"] = "未记录",
        ["zh-tw"] = "沒有紀錄",
    },
    loadout_no_description = {
        en = "No description available.",
        ["zh-cn"] = "暂无描述。",
        ["zh-tw"] = "沒有可顯示的說明。",
    },
    loadout_curios = {
        en = "Curios",
        ["zh-cn"] = "珍品",
        ["zh-tw"] = "珍品",
    },
    loadout_curio_hover = {
        en = "Hover over a curio to see its bonuses",
        ["zh-cn"] = "悬停珍品查看附加属性",
        ["zh-tw"] = "把滑鼠移到珍品上，就能查看加成",
    },
    loadout_curios_unrecorded = {
        en = "Curios were not recorded for this mission.",
        ["zh-cn"] = "本次任务未记录珍品。",
        ["zh-tw"] = "這場任務沒有留下珍品紀錄。",
    },
    loadout_curio_empty = {
        en = "Empty slot",
        ["zh-cn"] = "空栏位",
        ["zh-tw"] = "空欄位",
    },
    loadout_curio_health = {
        en = "Health",
        ["zh-cn"] = "生命值",
        ["zh-tw"] = "生命值",
    },
    loadout_curio_toughness = {
        en = "Toughness",
        ["zh-cn"] = "韧性",
        ["zh-tw"] = "韌性",
    },
    loadout_curio_stamina = {
        en = "Stamina",
        ["zh-cn"] = "体力",
        ["zh-tw"] = "耐力",
    },
    loadout_curio_wounds = {
        en = "Wounds",
        ["zh-cn"] = "伤口",
        ["zh-tw"] = "傷痕",
    },
    loadout_curio_unknown = {
        en = "Curio",
        ["zh-cn"] = "珍品",
        ["zh-tw"] = "珍品",
    },
    loadout_perks = {
        en = "PERKS",
        ["zh-cn"] = "专长",
        ["zh-tw"] = "附加屬性",
    },
    loadout_blessings = {
        en = "BLESSINGS",
        ["zh-cn"] = "祝福",
        ["zh-tw"] = "祝福",
    },
    loadout_stats = {
        en = "BASE RATING",
        ["zh-cn"] = "基础评级",
        ["zh-tw"] = "基礎評分",
    },
    loadout_expertise = {
        en = "EXPERTISE",
        ["zh-cn"] = "专精",
        ["zh-tw"] = "專精",
    },
    loadout_blitz = {
        en = "Blitz",
        ["zh-cn"] = "闪击",
        ["zh-tw"] = "閃擊",
    },
    loadout_aura = {
        en = "Aura",
        ["zh-cn"] = "光环",
        ["zh-tw"] = "光環",
    },
    loadout_ability = {
        en = "Combat Ability",
        ["zh-cn"] = "战斗能力",
        ["zh-tw"] = "戰鬥技能",
    },
    loadout_keystone = {
        en = "Keystone",
        ["zh-cn"] = "核心天赋",
        ["zh-tw"] = "鑰石",
    },
    loadout_tree_missing = {
        en = "No compatible talent tree was recorded for this player.",
        ["zh-cn"] = "未记录到该玩家的天赋树。",
        ["zh-tw"] = "這名玩家沒有可用的天賦樹紀錄。",
    },
    loadout_tree_changed = {
        en = "The game's talent tree has changed since this mission.\nThe saved build cannot be displayed on the current tree.",
        ["zh-cn"] = "自本次任务以来，游戏天赋树已发生变化。\n无法在当前天赋树上显示已保存的配置。",
        ["zh-tw"] = "這場任務之後，遊戲的天賦樹已經改版。\n儲存的天賦配置無法顯示在目前的天賦樹上。",
    },
    loadout_rank = {
        en = "RANK",
        ["zh-cn"] = "等级",
        ["zh-tw"] = "等級",
    },
    loadout_specialization = {
        en = "Specialization",
        ["zh-cn"] = "专精方向",
        ["zh-tw"] = "專精方向",
    },
    loadout_weapons = {
        en = "Weapons",
        ["zh-cn"] = "武器",
        ["zh-tw"] = "武器",
    },
    loadout_signature = {
        en = "Signature Talents",
        ["zh-cn"] = "核心天赋",
        ["zh-tw"] = "特色天賦",
    },
    loadout_slot_primary = {
        en = "Melee",
        ["zh-cn"] = "近战",
        ["zh-tw"] = "近戰",
    },
    loadout_slot_secondary = {
        en = "Ranged",
        ["zh-cn"] = "远程",
        ["zh-tw"] = "遠程",
    },
    loadout_weapon_hover = {
        en = "Hover over a weapon for full perk and blessing descriptions",
        ["zh-cn"] = "悬停武器查看完整的词条和祝福说明",
        ["zh-tw"] = "把滑鼠移到武器上，就能查看附加屬性與祝福的完整說明",
    },
    loadout_hint_open = {
        en = "[U] Loadouts",
        ["zh-cn"] = "[U] 配装",
        ["zh-tw"] = "[U] 裝備",
    },
    loadout_hint_open_history = {
        en = "[U] Loadouts  |  [Click social icon] Social",
        ["zh-cn"] = "[U] 配装  |  [点击社交图标] 社交",
        ["zh-tw"] = "[U] 裝備  |  [點擊社交圖示] 社交",
    },
    loadout_hint_social = {
        en = "[Click social icon] Social",
        ["zh-cn"] = "[点击社交图标] 社交",
        ["zh-tw"] = "[點擊社交圖示] 社交選單",
    },
    loadout_hint_equipment_start = {
        en = "[U / Esc] Back  |  [1-4 / Wheel / Click player] Player",
        ["zh-cn"] = "[U / Esc] 返回  |  [1-4 / 滚轮 / 点击玩家] 玩家",
        ["zh-tw"] = "[U / Esc] 返回  |  [1-4 / 滾輪 / 點擊玩家] 切換玩家",
    },
    loadout_hint_equipment_end = {
        en = "[Hover weapon / curio / talent] Details",
        ["zh-cn"] = "[悬停武器/珍品/天赋] 详情",
        ["zh-tw"] = "[滑鼠移到武器 / 珍品 / 天賦上] 詳細資料",
    },
    loadout_hint_tree_start = {
        en = "[U / Esc] Back  |  [1-4 / Click player] Player",
        ["zh-cn"] = "[U / Esc] 返回  |  [1-4 / 点击玩家] 玩家",
        ["zh-tw"] = "[U / Esc] 返回  |  [1-4 / 點擊玩家] 切換玩家",
    },
    loadout_hint_tree_end = {
        en = "[Wheel] Zoom  |  [Left drag] Pan  |  [Hover talent] Details",
        ["zh-cn"] = "[滚轮] 缩放  |  [左键拖动] 平移  |  [悬停天赋] 详情",
        ["zh-tw"] = "[滾輪] 縮放  |  [左鍵拖曳] 移動畫面  |  [滑鼠移到天賦上] 詳細資料",
    },
    loadout_hint_to_tree = {
        en = "[T] Tree",
        ["zh-cn"] = "[T] 天赋树",
        ["zh-tw"] = "[T] 天賦樹",
    },
    loadout_hint_to_weapons = {
        en = "[T] Weapons",
        ["zh-cn"] = "[T] 武器",
        ["zh-tw"] = "[T] 武器",
    },
    loadout_hint_copy_build = {
        en = "[C] Copy build",
        ["zh-cn"] = "[C] 复制配装",
        ["zh-tw"] = "[C] 複製配置",
    },
    scoreboard_features_header = {
        en = "Scoreboard Extras",
        ["zh-cn"] = "记分板附加功能",
        ["zh-tw"] = "記分板附加功能",
    },
    scoreboard_features_header_tooltip = {
        en = "Turn the extra functions of the end-of-mission and history scoreboards on or off. A function that is off does nothing: its key is ignored, its hint is gone and it does no work in the background. The detail rows on E, R, T and Y always work.",
        ["zh-tw"] = "開關任務結算及歷史記分板的附加功能。關閉後，對應快捷鍵會停用、提示會隱藏，功能也會停止在背景執行。E、R、T、Y 的詳細資料列仍可使用。",
    },
    enable_squad_loadouts = {
        en = "Squad Loadouts (U)",
        ["zh-cn"] = "小队配装 (U)",
        ["zh-tw"] = "小隊配置（U）",
    },
    enable_squad_loadouts_tooltip = {
        en = "Inspect each player's weapons, curios and talents with U. When off, U does nothing, loadouts are not recorded and their icons are not loaded, so missions played meanwhile have no loadouts in the history. The talent tree and Copy build are part of Squad Loadouts and are off with it.",
        ["zh-tw"] = "按 U 查看每位玩家的武器、珍品與天賦。關閉後，U 鍵在此無效，也不會記錄配置或載入配置圖示。關閉期間遊玩的任務不會在歷史紀錄顯示配置。小隊配置內的天賦樹與複製配置也會一併停用。",
    },
    enable_talent_tree = {
        en = "Talent Tree (T)",
        ["zh-cn"] = "天赋树 (T)",
        ["zh-tw"] = "天賦樹（T）",
    },
    enable_talent_tree_tooltip = {
        en = "The talent tree page in Squad Loadouts, opened with T or its tab. When off, the page, the tab and the key are gone. T still shows boss details on the scoreboard itself.",
        ["zh-tw"] = "在小隊配置按 T 或點選分頁可開啟天賦樹。關閉後，天賦樹頁面、分頁與快捷鍵都會停用。在記分板仍可按 T 查看首領詳細資料。",
    },
    enable_copy_build = {
        en = "Copy Build (C)",
        ["zh-cn"] = "复制配装 (C)",
        ["zh-tw"] = "複製配置（C）",
    },
    enable_copy_build_tooltip = {
        en = "Copy the shown player's build to your own character with C in Squad Loadouts. When off, C does nothing there.",
        ["zh-tw"] = "在小隊配置按 C，可將目前查看的玩家配置複製到自己的角色。關閉後，C 鍵在此無效。",
    },
    enable_social_icons = {
        en = "Social Icons",
        ["zh-cn"] = "社交图标",
        ["zh-tw"] = "社交圖示",
    },
    enable_social_icons_tooltip = {
        en = "The icon beside each player's name in a history scoreboard that opens the game's social menu for that player. When off, the icons are not drawn and nothing can be clicked.",
        ["zh-tw"] = "在歷史記分板點擊玩家名稱旁的圖示，可開啟該玩家的遊戲社交選單。關閉後，圖示會隱藏，也無法點擊。",
    },
    enable_share_mode = {
        en = "Hide Names (N)",
        ["zh-cn"] = "隐藏名字 (N)",
        ["zh-tw"] = "隱藏名稱（N）",
    },
    enable_share_mode_tooltip = {
        en = "Hide the other players' names with N on end-of-mission and history scoreboards. When off, N does nothing.",
        ["zh-tw"] = "在任務結算或歷史記分板按 N，可隱藏其他玩家的名稱。關閉後，N 鍵在此無效。",
    },
    enable_copy_picture = {
        en = "Copy Picture (C)",
        ["zh-cn"] = "复制图片 (C)",
        ["zh-tw"] = "複製圖片（C）",
    },
    enable_copy_picture_tooltip = {
        en = "Copy a picture of the scoreboard to the clipboard with C on end-of-mission and history scoreboards. When off, C does nothing there.",
        ["zh-tw"] = "在任務結算或歷史記分板按 C，可將記分板圖片複製到剪貼簿。關閉後，C 鍵在此無效。",
    },
    loadout_hover_scroll = {
        en = "Mouse wheel: previous / next description page",
        ["zh-cn"] = "鼠标滚轮：上一页 / 下一页描述",
        ["zh-tw"] = "滑鼠滾輪：上一頁 / 下一頁說明",
    },
    loadout_hint_equipment = {
        en = "[U / Esc] Back  |  [1-4 / Wheel / Click player] Player  |  [T] Tree  |  [C] Copy build  |  [Hover weapon / curio / talent] Details",
        ["zh-cn"] = "[U / Esc] 返回  |  [1-4 / 滚轮 / 点击玩家] 玩家  |  [T] 天赋树  |  [C] 复制配装  |  [悬停武器/珍品/天赋] 详情",
        ["zh-tw"] = "[U / Esc] 返回  |  [1-4 / 滾輪 / 點擊玩家] 切換玩家  |  [T] 天賦樹  |  [C] 複製配置  |  [滑鼠移到武器 / 珍品 / 天賦上] 詳細資料",
    },
    loadout_hint_tree = {
        en = "[U / Esc] Back  |  [1-4 / Click player] Player  |  [T] Weapons  |  [C] Copy build  |  [Wheel] Zoom  |  [Left drag] Pan  |  [Hover talent] Details",
        ["zh-cn"] = "[U / Esc] 返回  |  [1-4 / 点击玩家] 玩家  |  [T] 武器  |  [C] 复制配装  |  [滚轮] 缩放  |  [左键拖动] 平移  |  [悬停天赋] 详情",
        ["zh-tw"] = "[U / Esc] 返回  |  [1-4 / 點擊玩家] 切換玩家  |  [T] 武器  |  [C] 複製配置  |  [滾輪] 縮放  |  [左鍵拖曳] 移動畫面  |  [滑鼠移到天賦上] 詳細資料",
    },
    build_copy_done = {
        en = "%s's build saved on %s as build preset %d. Select it in your inventory to equip it.",
        ["zh-tw"] = "已將 %s 的配置存到 %s，成為預設配置 %d。請到庫存中選取它來裝備。",
    },
    build_copy_weapon_exact = {
        en = "%s: same weapon, %d of %d blessings match.",
        ["zh-tw"] = "%s：同一把武器，%d / %d 個祝福相符。",
    },
    build_copy_weapon_family = {
        en = "%s: you own another mark of it, %d of %d blessings match.",
        ["zh-tw"] = "%s：你擁有這把武器的其他型號，%d / %d 個祝福相符。",
    },
    build_copy_weapon_missing = {
        en = "%s: you do not own it, your current weapon is kept.",
        ["zh-tw"] = "%s：你沒有這把武器，將保留目前的武器。",
    },
    build_copy_curios = {
        en = "Curios: %d of %d are of the same type.",
        ["zh-tw"] = "珍品：%d / %d 個類型相同。",
    },
    build_copy_no_build = {
        en = "This player has no build to copy.",
        ["zh-tw"] = "這名玩家沒有可複製的配置。",
    },
    build_copy_already = {
        en = "This build is already copied.",
        ["zh-tw"] = "這套配置已經複製過了。",
    },
    build_copy_tree_changed = {
        en = "The talent tree has changed since this mission, so the build cannot be copied.",
        ["zh-tw"] = "這場任務之後天賦樹已經改版，無法複製這套配置。",
    },
    build_copy_no_character = {
        en = "You have no %s character to copy this build to.",
        ["zh-tw"] = "你沒有可套用這套配置的%s角色。",
    },
    build_copy_presets_full = {
        en = "That character's build presets are full. Remove one in the inventory first.",
        ["zh-tw"] = "該角色的預設配置已滿，請先到庫存中移除一個。",
    },
    build_copy_failed = {
        en = "The build could not be copied.",
        ["zh-tw"] = "無法複製這套配置。",
    },
	mod_name = {
	    en = "Another Scoreboard",
	    ["zh-cn"] = "另一个记分板",
	    ["zh-tw"] = "另一款記分板",
	},
	mod_description = {
	    en = "Performance-focused end-of-mission and in-mission scoreboard.",
	    ["zh-cn"] = "专注性能的任务内与任务结束记分板。",
	    ["zh-tw"] = "以效能為優先設計的記分板，可在任務中和任務結束時查看。",
	},
	open_scoreboard_history = {
	    en = "Open Scoreboard History",
	    ["zh-cn"] = "打开记分板历史",
	    ["zh-tw"] = "開啟記分板歷史紀錄",
	},
	open_scoreboard_history_tooltip = {
	    en = "Open the latest saved Another Scoreboard results.",
	    ["zh-cn"] = "打开最近保存的记分板结果。",
	    ["zh-tw"] = "開啟「另一款記分板」最近儲存的任務結果。",
	},
	scoreboard_theme_header = {
	    en = "Scoreboard Appearance",
	    ["zh-cn"] = "记分板外观",
	    ["zh-tw"] = "記分板外觀",
	},
	scoreboard_theme_header_tooltip = {
	    en = "Customize the full scoreboard's theme, text scale, and row shading.",
	    ["zh-cn"] = "自定义完整记分板的主题、文字大小和行底色。",
	    ["zh-tw"] = "調整完整記分板的主題、文字大小和列底色。",
	},
	scoreboard_theme = {
	    en = "Theme",
	    ["zh-cn"] = "主题",
	    ["zh-tw"] = "主題",
	},
	scoreboard_theme_tooltip = {
	    en = "Applies to the full scoreboard, Scoreboard History, Live Stats, and Boss Popup.",
	    ["zh-cn"] = "应用于完整记分板、记分板历史、实时统计和首领弹窗。",
	    ["zh-tw"] = "套用到完整記分板、記分板歷史紀錄、即時統計和首領傷害提示。",
	},
	scoreboard_theme_default = {
	    en = "Default",
	    ["zh-cn"] = "默认",
	    ["zh-tw"] = "預設",
	},
	scoreboard_theme_reject_olive = {
	    en = "Reject Olive",
	    ["zh-cn"] = "橄榄绿",
	    ["zh-tw"] = "棄民橄欖綠",
	},
	scoreboard_theme_inquisition_navy = {
	    en = "Inquisition Navy",
	    ["zh-cn"] = "海军蓝",
	    ["zh-tw"] = "審判庭海軍藍",
	},
	scoreboard_theme_manufactorum_slate = {
	    en = "Manufactorum Slate",
	    ["zh-cn"] = "暗灰蓝",
	    ["zh-tw"] = "製造廠板岩灰",
	},
	scoreboard_theme_void_purple = {
	    en = "Void Purple",
	    ["zh-cn"] = "虚空紫",
	    ["zh-tw"] = "虛空紫",
	},
	scoreboard_theme_high_contrast_obsidian = {
	    en = "High Contrast Obsidian",
	    ["zh-cn"] = "高对比黑曜石",
	    ["zh-tw"] = "高對比黑曜石",
	},
	scoreboard_theme_simple = {
	    en = "Simple (Original)",
	    ["zh-cn"] = "简约（原版）",
	    ["zh-tw"] = "簡約（原版）",
	},

	show_at_end = {
	    en = "Show at Mission End",
	    ["zh-cn"] = "任务结束时显示",
	    ["zh-tw"] = "任務結束時顯示",
	},
	show_at_end_tooltip = {
	    en = "Open automatically when the mission ends.",
	    ["zh-cn"] = "任务结束时自动打开。",
	    ["zh-tw"] = "任務結束時自動開啟記分板。",
	},
	show_in_mission = {
	    en = "Show In Mission",
	    ["zh-cn"] = "任务中显示",
	    ["zh-tw"] = "任務中顯示",
	},
	show_in_mission_tooltip = {
	    en = "Show in the tactical overlay during missions.",
	    ["zh-cn"] = "在任务中的战术覆盖层显示。",
	    ["zh-tw"] = "在任務中的戰術資訊畫面顯示記分板。",
	},
	tab_scoreboard_header = {
	    en = "In-Mission Scoreboard (Tab)",
	    ["zh-cn"] = "任务内记分板（Tab）",
	    ["zh-tw"] = "任務中記分板（Tab）",
	},
	tab_scoreboard_header_tooltip = {
	    en = "Settings for the full scoreboard shown with Tab during a mission.",
	    ["zh-cn"] = "设置任务中按 Tab 显示的完整记分板。",
	    ["zh-tw"] = "調整任務中按 Tab 顯示的完整記分板。",
	},
	scoreboard_scale = {
	    en = "Scale",
	    ["zh-cn"] = "缩放",
	    ["zh-tw"] = "縮放比例",
	},
	scoreboard_scale_tooltip = {
	    en = "In-mission Tab scoreboard size in percent.",
	    ["zh-cn"] = "任务内 Tab 记分板大小（百分比）。",
	    ["zh-tw"] = "以百分比調整任務中 Tab 記分板的大小。",
	},
	scoreboard_text_scale = {
	    en = "Text Scale",
	    ["zh-cn"] = "文字缩放",
	    ["zh-tw"] = "文字大小",
	},
	scoreboard_text_scale_tooltip = {
	    en = "Text size for full Tab, end-of-mission, and opened History scoreboards. Text is reduced locally when needed to keep it on one line.",
	    ["zh-cn"] = "完整 Tab、任务结束和打开的历史记分板的文字大小。必要时会在本地缩小文字以保持单行显示。",
	    ["zh-tw"] = "調整完整 Tab 記分板、任務結算記分板，以及從歷史紀錄開啟的記分板文字大小。文字放不下時，會個別縮小，維持在同一行顯示。",
	},
	local_player_first = {
	    en = "Always Show Your Stats to the Left",
	    ["zh-cn"] = "始终将你的统计放在左侧",
	    ["zh-tw"] = "總是將你的數據放在最左側",
	},
	local_player_first_tooltip = {
	    en = "Show your player column first in full scoreboards.",
	    ["zh-cn"] = "在完整记分板中优先显示你的玩家列。",
	    ["zh-tw"] = "在完整記分板中，將你的玩家欄放在第一欄。",
	},
	alternating_row_shading = {
	    en = "Alternating Row Shading",
	    ["zh-cn"] = "交替行底色",
	    ["zh-tw"] = "交替顯示列底色",
	},
	alternating_row_shading_tooltip = {
	    en = "Use fixed shading for headings and alternating shading for detail rows in full scoreboards.",
	    ["zh-cn"] = "完整记分板的标题使用固定底色，详情行使用交替底色。",
	    ["zh-tw"] = "完整記分板的標題使用固定底色，詳細資料列則交替使用不同底色。",
	},
	highlight_best = {
	    en = "Highlight Best Values",
	    ["zh-cn"] = "高亮最佳数值",
	    ["zh-tw"] = "標示最佳數值",
	},
	highlight_best_tooltip = {
	    en = "Show the best value in each row in green, with a marker, in full scoreboards. When off, the value is not coloured.",
	    ["zh-cn"] = "在完整记分板中以绿色并带标记显示每行的最佳数值。关闭后不加颜色。",
	    ["zh-tw"] = "在完整記分板中，以綠色並附上標記顯示每列的最佳數值。關閉時，數值不會上色。",
	},
	highlight_worst = {
	    en = "Highlight Worst Values",
	    ["zh-cn"] = "高亮最差数值",
	    ["zh-tw"] = "標示最差數值",
	},
	highlight_worst_tooltip = {
	    en = "Show the worst value in each row in red in full scoreboards. When off, the value is not coloured.",
	    ["zh-cn"] = "在完整记分板中以红色显示每行的最差数值。关闭后不加颜色。",
	    ["zh-tw"] = "在完整記分板中，以紅色顯示每列的最差數值。關閉時，數值不會上色。",
	},
	exact_damage_numbers = {
	    en = "Exact Damage Numbers",
	    ["zh-tw"] = "精確傷害數值",
	},
	show_local_clock = {
	    en = "Show Local Time",
	    ["zh-cn"] = "显示本地时间",
	    ["zh-tw"] = "顯示本地時間",
	},
	show_local_clock_tooltip = {
	    en = "Show your computer's current time in the top-left corner of the Tab and end-of-mission scoreboards. Saved scoreboards in the history do not show it.",
	    ["zh-cn"] = "在 Tab 和任务结束记分板的左上角显示电脑的当前时间。历史记录中保存的记分板不显示。",
	    ["zh-tw"] = "在 Tab 記分板與任務結束記分板的左上角顯示你電腦的目前時間。歷史紀錄中已儲存的記分板不會顯示。",
	},
	local_clock_label = {
	    en = "Current time",
	    ["zh-cn"] = "当前时间",
	    ["zh-tw"] = "目前時間",
	},
	local_clock_format = {
	    en = "Time Format",
	    ["zh-cn"] = "时间格式",
	    ["zh-tw"] = "時間格式",
	},
	local_clock_format_tooltip = {
	    en = "How the local time is shown: 24-hour (14:37) or 12-hour with AM/PM (02:37 PM).",
	    ["zh-cn"] = "本地时间的显示方式：24 小时制（14:37）或带 AM/PM 的 12 小时制（02:37 PM）。",
	    ["zh-tw"] = "本地時間的顯示方式：24 小時制（14:37）或附 AM/PM 的 12 小時制（02:37 PM）。",
	},
	local_clock_seconds = {
	    en = "Show Seconds",
	    ["zh-cn"] = "显示秒数",
	    ["zh-tw"] = "顯示秒數",
	},
	local_clock_seconds_tooltip = {
	    en = "Add seconds to the local time, for example 14:37:05.",
	    ["zh-cn"] = "在本地时间中显示秒数，例如 14:37:05。",
	    ["zh-tw"] = "在本地時間加上秒數，例如 14:37:05。",
	},
	local_clock_format_24h = {
	    en = "24-hour (14:37)",
	    ["zh-cn"] = "24 小时制（14:37）",
	    ["zh-tw"] = "24 小時制（14:37）",
	},
	local_clock_format_12h = {
	    en = "12-hour (02:37 PM)",
	    ["zh-cn"] = "12 小时制（02:37 PM）",
	    ["zh-tw"] = "12 小時制（02:37 PM）",
	},
	exact_damage_numbers_tooltip = {
	    en = "Show damage and other large values as whole numbers grouped by spaces, for example 123 456 instead of 123.5K, in the scoreboards, Live Stats and the boss damage popup.",
	    ["zh-tw"] = "在記分板、即時統計與首領傷害彈出視窗中，將傷害與其他大數值以空格分組的完整數字顯示，例如 123 456，而非 123.5K。",
	},
	scoreboard_opacity = {
	    en = "Opacity",
	    ["zh-cn"] = "不透明度",
	    ["zh-tw"] = "不透明度",
	},
	scoreboard_opacity_tooltip = {
	    en = "In-mission Tab scoreboard opacity. 0 = transparent, 255 = opaque.",
	    ["zh-cn"] = "任务内 Tab 记分板不透明度。0 = 透明，255 = 不透明。",
	    ["zh-tw"] = "調整任務中 Tab 記分板的不透明度。0 = 完全透明，255 = 完全不透明。",
	},
	vertical_offset = {
	    en = "Vertical Offset",
	    ["zh-cn"] = "垂直偏移",
	    ["zh-tw"] = "垂直位移",
	},
	vertical_offset_tooltip = {
	    en = "Move the in-mission Tab scoreboard vertically. Positive values move it up.",
	    ["zh-cn"] = "垂直移动任务内 Tab 记分板。正值向上移动。",
	    ["zh-tw"] = "上下移動任務中的 Tab 記分板。正值會往上移。",
	},
	horizontal_offset = {
	    en = "Horizontal Offset",
	    ["zh-cn"] = "水平偏移",
	    ["zh-tw"] = "水平位移",
	},
	horizontal_offset_tooltip = {
	    en = "Move the in-mission Tab scoreboard horizontally. Positive values move it right.",
	    ["zh-cn"] = "水平移动任务内 Tab 记分板。正值向右移动。",
	    ["zh-tw"] = "左右移動任務中的 Tab 記分板。正值會往右移。",
	},
	end_scoreboard_header = {
	    en = "End-of-Mission Scoreboard",
	    ["zh-cn"] = "任务结束记分板",
	    ["zh-tw"] = "任務結算記分板",
	},
	end_scoreboard_header_tooltip = {
	    en = "Settings for the scoreboard shown on the mission ending screen.",
	    ["zh-cn"] = "设置任务结束界面显示的记分板。",
	    ["zh-tw"] = "調整任務結束畫面中的記分板。",
	},
	end_scoreboard_scale = {
	    en = "Scale",
	    ["zh-cn"] = "缩放",
	    ["zh-tw"] = "縮放比例",
	},
	end_scoreboard_scale_tooltip = {
	    en = "End-of-mission scoreboard size in percent.",
	    ["zh-cn"] = "任务结束记分板大小（百分比）。",
	    ["zh-tw"] = "以百分比調整任務結算記分板的大小。",
	},
	end_scoreboard_opacity = {
	    en = "Opacity",
	    ["zh-cn"] = "不透明度",
	    ["zh-tw"] = "不透明度",
	},
	end_scoreboard_opacity_tooltip = {
	    en = "End-of-mission scoreboard opacity. 0 = transparent, 255 = opaque.",
	    ["zh-cn"] = "任务结束记分板不透明度。0 = 透明，255 = 不透明。",
	    ["zh-tw"] = "調整任務結算記分板的不透明度。0 = 完全透明，255 = 完全不透明。",
	},
	end_scoreboard_vertical_offset = {
	    en = "Vertical Offset",
	    ["zh-cn"] = "垂直偏移",
	    ["zh-tw"] = "垂直位移",
	},
	end_scoreboard_vertical_offset_tooltip = {
	    en = "Move the end-of-mission scoreboard vertically. Positive values move it up.",
	    ["zh-cn"] = "垂直移动任务结束记分板。正值向上移动。",
	    ["zh-tw"] = "上下移動任務結算記分板。正值會往上移。",
	},
	end_scoreboard_horizontal_offset = {
	    en = "Horizontal Offset",
	    ["zh-cn"] = "水平偏移",
	    ["zh-tw"] = "水平位移",
	},
	end_scoreboard_horizontal_offset_tooltip = {
	    en = "Move the end-of-mission scoreboard horizontally. Positive values move it right.",
	    ["zh-cn"] = "水平移动任务结束记分板。正值向右移动。",
	    ["zh-tw"] = "左右移動任務結算記分板。正值會往右移。",
	},
	live_scoreboard_header = {
	    en = "Live Stats HUD",
	    ["zh-cn"] = "实时统计 HUD",
	    ["zh-tw"] = "即時統計 HUD",
	},
	live_scoreboard_header_tooltip = {
	    en = "Settings for the live mission HUD scoreboard.",
	    ["zh-cn"] = "设置任务中的实时 HUD 记分板。",
	    ["zh-tw"] = "調整任務中的即時 HUD 記分板。",
	},
	show_live_scoreboard = {
	    en = "Show Live Scoreboard",
	    ["zh-cn"] = "显示实时记分板",
	    ["zh-tw"] = "顯示即時記分板",
	},
	show_live_scoreboard_tooltip = {
	    en = "Show a live HUD box with selected mission stats.",
	    ["zh-cn"] = "显示包含所选任务统计的实时 HUD 面板。",
	    ["zh-tw"] = "在 HUD 上顯示即時面板，列出你選擇的任務統計項目。",
	},
	live_scoreboard_archetype = {
	    en = "Class",
	    ["zh-cn"] = "职业",
	    ["zh-tw"] = "職業",
	},
	live_scoreboard_archetype_tooltip = {
	    en = "Choose which class's Live Stats settings to edit.",
	    ["zh-cn"] = "选择要编辑实时统计设置的职业。",
	    ["zh-tw"] = "選擇要調整哪個職業的即時統計設定。",
	},
	live_scoreboard_stat_count = {
	    en = "Number of Live Stats",
	    ["zh-cn"] = "实时统计数量",
	    ["zh-tw"] = "即時統計欄位數",
	},
	live_scoreboard_stat_count_tooltip = {
	    en = "Choose how many Live Stats columns to show for this class.",
	    ["zh-cn"] = "选择该职业要显示的实时统计列数。",
	    ["zh-tw"] = "選擇這個職業要顯示幾欄即時統計。",
	},
	live_scoreboard_stat_count_1 = {
	    en = "1",
	    ["zh-cn"] = "1",
	    ["zh-tw"] = "1",
	},
	live_scoreboard_stat_count_2 = {
	    en = "2",
	    ["zh-cn"] = "2",
	    ["zh-tw"] = "2",
	},
	live_scoreboard_stat_count_3 = {
	    en = "3",
	    ["zh-cn"] = "3",
	    ["zh-tw"] = "3",
	},
	live_scoreboard_stat_1 = {
	    en = "Live Stat 1 (Sort Players By)",
	    ["zh-cn"] = "实时统计 1（排序依据）",
	    ["zh-tw"] = "即時統計 1（玩家排序依據）",
	},
	live_scoreboard_stat_2 = {
	    en = "Live Stat 2",
	    ["zh-cn"] = "实时统计 2",
	    ["zh-tw"] = "即時統計 2",
	},
	live_scoreboard_stat_3 = {
	    en = "Live Stat 3",
	    ["zh-cn"] = "实时统计 3",
	    ["zh-tw"] = "即時統計 3",
	},
	live_scoreboard_stat_tooltip = {
	    en = "Choose this Live Stats column. Selecting a stat already in use swaps the two columns.",
	    ["zh-cn"] = "选择此实时统计列。选择已在使用的统计项会交换两列。",
	    ["zh-tw"] = "選擇這一欄要顯示的即時統計。若選到其他欄位正在使用的項目，兩欄就會互換。",
	},
	live_stat_damage = {
	    en = "Damage",
	    ["zh-cn"] = "伤害",
	    ["zh-tw"] = "傷害",
	},
	live_stat_kills = {
	    en = "Kills",
	    ["zh-cn"] = "击杀",
	    ["zh-tw"] = "擊殺",
	},
	live_stat_hp_lost = {
	    en = "HP Lost",
	    ["zh-cn"] = "生命值损失",
	    ["zh-tw"] = "損失生命值",
	},
	live_stat_melee_attacks_blocked = {
	    en = "Melee Attacks Blocked",
	    ["zh-cn"] = "格挡的近战攻击",
	    ["zh-tw"] = "格擋次數（近戰）",
	},
	live_stat_lesser_kills = {
	    en = "Lesser enemies killed",
	    ["zh-cn"] = "普通敌人击杀",
	    ["zh-tw"] = "擊殺雜兵數",
	},
	live_stat_critical_hits_melee = {
	    en = "Critical hits (melee)",
	    ["zh-cn"] = "暴击命中（近战）",
	    ["zh-tw"] = "暴擊命中（近戰）",
	},
	live_stat_critical_hits_ranged = {
	    en = "Critical hits (ranged)",
	    ["zh-cn"] = "暴击命中（远程）",
	    ["zh-tw"] = "暴擊命中（遠程）",
	},
	live_stat_critical_ratio_melee = {
	    en = "Critical hit ratio (melee)",
	    ["zh-cn"] = "暴击命中率（近战）",
	    ["zh-tw"] = "暴擊命中比例（近戰）",
	},
	live_stat_critical_ratio_ranged = {
	    en = "Critical hit ratio (ranged)",
	    ["zh-cn"] = "暴击命中率（远程）",
	    ["zh-tw"] = "暴擊命中比例（遠程）",
	},
	live_stat_weakspots_melee = {
	    en = "Weakspots (melee)",
	    ["zh-cn"] = "弱点命中（近战）",
	    ["zh-tw"] = "弱點命中（近戰）",
	},
	live_stat_weakspots_ranged = {
	    en = "Weakspots (ranged)",
	    ["zh-cn"] = "弱点命中（远程）",
	    ["zh-tw"] = "弱點命中（遠程）",
	},
	live_stat_weakspot_ratio_melee = {
	    en = "Weakspot hit ratio (melee)",
	    ["zh-cn"] = "弱点命中率（近战）",
	    ["zh-tw"] = "弱點命中比例（近戰）",
	},
	live_stat_weakspot_ratio_ranged = {
	    en = "Weakspot hit ratio (ranged)",
	    ["zh-cn"] = "弱点命中率（远程）",
	    ["zh-tw"] = "弱點命中比例（遠程）",
	},
	live_stat_unclassified_damage = {
	    en = "Unclassified damage",
	    ["zh-cn"] = "未分类伤害",
	    ["zh-tw"] = "未分類傷害",
	},
	live_stat_ability_uses_per_minute = {
	    en = "Ability uses per minute",
	    ["zh-cn"] = "每分钟能力使用",
	    ["zh-tw"] = "每分鐘戰鬥技能使用次數",
	},
	live_stat_specials = {
	    en = "Specials killed",
	    ["zh-cn"] = "特殊敌人击杀",
	    ["zh-tw"] = "專家敵人擊殺",
	},
	live_stat_elites = {
	    en = "Elites killed",
	    ["zh-cn"] = "精英击杀",
	    ["zh-tw"] = "精英敵人擊殺",
	},
	live_stat_ranged_elites = {
	    en = "Ranged Elites killed",
	    ["zh-cn"] = "远程精英击杀",
	    ["zh-tw"] = "遠程精英擊殺",
	},
	live_stat_melee_elites = {
	    en = "Melee Elites killed",
	    ["zh-cn"] = "近战精英击杀",
	    ["zh-tw"] = "近戰精英擊殺",
	},
	live_stat_companion_kills = {
	    en = "Companion kills",
	    ["zh-cn"] = "同伴击杀",
	    ["zh-tw"] = "支援單位擊殺",
	},
	live_stat_critical_hits = {
	    en = "Critical hits",
	    ["zh-cn"] = "暴击命中",
	    ["zh-tw"] = "暴擊命中",
	},
	live_stat_critical_ratio = {
	    en = "Critical hit ratio",
	    ["zh-cn"] = "暴击命中率",
	    ["zh-tw"] = "暴擊命中比例",
	},
	live_stat_weakspots = {
	    en = "Weakspots",
	    ["zh-cn"] = "弱点命中",
	    ["zh-tw"] = "弱點命中",
	},
	live_stat_weakspot_ratio = {
	    en = "Weakspot hit ratio",
	    ["zh-cn"] = "弱点命中率",
	    ["zh-tw"] = "弱點命中比例",
	},
	live_stat_boss_damage = {
	    en = "Boss Damage",
	    ["zh-cn"] = "首领伤害",
	    ["zh-tw"] = "首領傷害",
	},
	live_stat_coherency = {
	    en = "Coherency",
	    ["zh-cn"] = "协同",
	    ["zh-tw"] = "協同",
	},
	live_stat_melee_damage = {
	    en = "Melee damage",
	    ["zh-cn"] = "近战伤害",
	    ["zh-tw"] = "近戰傷害",
	},
	live_stat_ranged_damage = {
	    en = "Ranged damage",
	    ["zh-cn"] = "远程伤害",
	    ["zh-tw"] = "遠程傷害",
	},
	live_stat_dot_damage = {
	    en = "Damage over time",
	    ["zh-cn"] = "持续伤害",
	    ["zh-tw"] = "持續傷害",
	},
	live_stat_bleeding_damage = {
	    en = "Bleeding damage",
	    ["zh-cn"] = "流血伤害",
	    ["zh-tw"] = "流血傷害",
	},
	live_stat_soulblaze_damage = {
	    en = "Soulblaze damage",
	    ["zh-cn"] = "灵魂之火伤害",
	    ["zh-tw"] = "靈魂之火傷害",
	},
	live_stat_burning_damage = {
	    en = "Burning damage",
	    ["zh-cn"] = "燃烧伤害",
	    ["zh-tw"] = "燃燒傷害",
	},
	live_stat_toxin_damage = {
	    en = "Toxin damage",
	    ["zh-cn"] = "毒素伤害",
	    ["zh-tw"] = "毒素傷害",
	},
	live_stat_holy_damage = {
	    en = "Sanctification damage",
	    ["zh-cn"] = "神圣伤害",
	    ["zh-tw"] = "聖化傷害",
	},
	live_stat_companion_damage = {
	    en = "Companion damage",
	    ["zh-cn"] = "同伴伤害",
	    ["zh-tw"] = "支援單位傷害",
	},
	live_stat_damage_per_second = {
	    en = "Damage per second",
	    ["zh-cn"] = "每秒伤害",
	    ["zh-tw"] = "每秒傷害",
	},
	live_stat_other_damage = {
	    en = "Other damage",
	    ["zh-cn"] = "其他伤害",
	    ["zh-tw"] = "其他傷害",
	},
	live_stat_explosion_damage = {
	    en = "Explosion damage",
	    ["zh-cn"] = "爆炸伤害",
	    ["zh-tw"] = "爆炸傷害",
	},
	live_stat_arc_damage = {
	    en = "Arc lightning damage",
	    ["zh-cn"] = "电弧伤害",
	    ["zh-tw"] = "電弧傷害",
	},
	live_stat_electrocution_damage = {
	    en = "Electrocution damage",
	    ["zh-cn"] = "电击伤害",
	    ["zh-tw"] = "電擊傷害",
	},
	live_stat_enemies_staggered = {
	    en = "Enemies staggered",
	    ["zh-cn"] = "使敌人失衡",
	    ["zh-tw"] = "使敵人踉蹌",
	},
	live_stat_debuffs_applied = {
	    en = "Debuffs applied",
	    ["zh-cn"] = "施加减益",
	    ["zh-tw"] = "施加減益效果",
	},
	live_stat_downs_deaths = {
	    en = "Downs & Deaths",
	    ["zh-cn"] = "倒地与死亡",
	    ["zh-tw"] = "倒地與死亡",
	},
	live_stat_downs = {
	    en = "Downs",
	    ["zh-cn"] = "倒地",
	    ["zh-tw"] = "倒地",
	},
	live_stat_deaths = {
	    en = "Deaths",
	    ["zh-cn"] = "死亡",
	    ["zh-tw"] = "死亡",
	},
	live_stat_revives_rescues = {
	    en = "Revives & Rescues",
	    ["zh-cn"] = "复活与救援",
	    ["zh-tw"] = "扶起與救援",
	},
	live_stat_disabled = {
	    en = "Disabled",
	    ["zh-cn"] = "被控",
	    ["zh-tw"] = "遭到控制",
	},
	live_stat_disabled_helped = {
	    en = "Disabled helped",
	    ["zh-cn"] = "协助解除控制",
	    ["zh-tw"] = "協助解除控制",
	},
	live_stat_medicae_uses = {
	    en = "Medicae uses",
	    ["zh-cn"] = "医疗站使用",
	    ["zh-tw"] = "醫療站使用次數",
	},
	live_stat_ammo_pickups = {
	    en = "Ammo pickups",
	    ["zh-cn"] = "拾取弹药",
	    ["zh-tw"] = "彈藥拾取次數",
	},
	live_stat_ammo_gained = {
	    en = "Ammo gained",
	    ["zh-cn"] = "获得弹药",
	    ["zh-tw"] = "取得彈藥量",
	},
	live_stat_ability_uses = {
	    en = "Ability uses",
	    ["zh-cn"] = "能力使用",
	    ["zh-tw"] = "戰鬥技能使用次數",
	},
	live_stat_enemies_aggroed = {
	    en = "Enemies Aggro'd",
	    ["zh-cn"] = "吸引仇恨的敌人",
	    ["zh-tw"] = "吸引敵人仇恨",
	},
	live_stat_hits_taken = {
	    en = "Hits That Cost HP",
	    ["zh-tw"] = "損失生命值的受擊次數",
	},
	live_stat_highest_hit = {
	    en = "Highest Single Hit Damage",
	    ["zh-tw"] = "單次最高命中傷害",
	},
	live_stat_teammates_hurt = {
	    en = "Teammates Hurt",
	    ["zh-tw"] = "誤傷隊友",
	},
	live_scoreboard_scale = {
	    en = "Scale",
	    ["zh-cn"] = "缩放",
	    ["zh-tw"] = "縮放比例",
	},
	live_scoreboard_scale_tooltip = {
	    en = "Live scoreboard size in percent.",
	    ["zh-cn"] = "实时记分板大小（百分比）。",
	    ["zh-tw"] = "以百分比調整即時記分板的大小。",
	},
	live_scoreboard_x_offset = {
	    en = "Horizontal Offset",
	    ["zh-cn"] = "水平偏移",
	    ["zh-tw"] = "水平位移",
	},
	live_scoreboard_x_offset_tooltip = {
	    en = "Move the live scoreboard horizontally. Positive values move it right.",
	    ["zh-cn"] = "水平移动实时记分板。正值向右移动。",
	    ["zh-tw"] = "左右移動即時記分板。正值會往右移。",
	},
	live_scoreboard_y_offset = {
	    en = "Vertical Offset",
	    ["zh-cn"] = "垂直偏移",
	    ["zh-tw"] = "垂直位移",
	},
	live_scoreboard_y_offset_tooltip = {
	    en = "Move the live scoreboard vertically. Positive values move it up.",
	    ["zh-cn"] = "垂直移动实时记分板。正值向上移动。",
	    ["zh-tw"] = "上下移動即時記分板。正值會往上移。",
	},
	live_scoreboard_bg_opacity = {
	    en = "Background Opacity",
	    ["zh-cn"] = "背景不透明度",
	    ["zh-tw"] = "背景不透明度",
	},
	live_scoreboard_bg_opacity_tooltip = {
	    en = "Live scoreboard background opacity. 0 = transparent, 255 = opaque.",
	    ["zh-cn"] = "实时记分板背景不透明度。0 = 透明，255 = 不透明。",
	    ["zh-tw"] = "調整即時記分板的背景不透明度。0 = 完全透明，255 = 完全不透明。",
	},
	live_scoreboard_title = {
	    en = "Live Stats",
	    ["zh-cn"] = "实时统计",
	    ["zh-tw"] = "即時統計",
	},
	live_scoreboard_player = {
	    en = "Player",
	    ["zh-cn"] = "玩家",
	    ["zh-tw"] = "玩家",
	},
	live_header_damage = {
	    en = "Damage",
	    ["zh-cn"] = "伤害",
	    ["zh-tw"] = "傷害",
	},
	live_header_kills = {
	    en = "Kills",
	    ["zh-cn"] = "击杀",
	    ["zh-tw"] = "擊殺",
	},
	live_header_hp_lost = {
	    en = "HP Lost",
	    ["zh-cn"] = "生命损失",
	    ["zh-tw"] = "損失生命值",
	},
	live_header_melee_attacks_blocked = {
	    en = "Melee Blocks",
	    ["zh-cn"] = "近战格挡",
	    ["zh-tw"] = "近戰格擋",
	},
	live_header_lesser_kills = {
	    en = "Lesser",
	    ["zh-cn"] = "普通",
	    ["zh-tw"] = "雜兵",
	},
	live_header_critical_hits_melee = {
	    en = "Melee Crit",
	    ["zh-cn"] = "近战暴击",
	    ["zh-tw"] = "近戰暴擊",
	},
	live_header_critical_hits_ranged = {
	    en = "Ranged Crit",
	    ["zh-cn"] = "远程暴击",
	    ["zh-tw"] = "遠程暴擊",
	},
	live_header_critical_ratio_melee = {
	    en = "Melee Crit %%",
	    ["zh-cn"] = "近战暴击 %%",
	    ["zh-tw"] = "近戰暴擊 %%",
	},
	live_header_critical_ratio_ranged = {
	    en = "Ranged Crit %%",
	    ["zh-cn"] = "远程暴击 %%",
	    ["zh-tw"] = "遠程暴擊 %%",
	},
	live_header_weakspots_melee = {
	    en = "Melee WS",
	    ["zh-cn"] = "近战弱点",
	    ["zh-tw"] = "近戰弱點",
	},
	live_header_weakspots_ranged = {
	    en = "Ranged WS",
	    ["zh-cn"] = "远程弱点",
	    ["zh-tw"] = "遠程弱點",
	},
	live_header_weakspot_ratio_melee = {
	    en = "Melee WS %%",
	    ["zh-cn"] = "近战弱点 %%",
	    ["zh-tw"] = "近戰弱點 %%",
	},
	live_header_weakspot_ratio_ranged = {
	    en = "Ranged WS %%",
	    ["zh-cn"] = "远程弱点 %%",
	    ["zh-tw"] = "遠程弱點 %%",
	},
	live_header_unclassified_damage = {
	    en = "Unclass.",
	    ["zh-cn"] = "未分类",
	    ["zh-tw"] = "未分類",
	},
	live_header_ability_uses_per_minute = {
	    en = "Ability/min",
	    ["zh-cn"] = "能力/分钟",
	    ["zh-tw"] = "技能／分",
	},
	live_header_specials = {
	    en = "Specials",
	    ["zh-cn"] = "特殊",
	    ["zh-tw"] = "專家敵人",
	},
	live_header_elites = {
	    en = "Elites",
	    ["zh-cn"] = "精英",
	    ["zh-tw"] = "精英敵人",
	},
	live_header_ranged_elites = {
	    en = "Rng Elites",
	    ["zh-cn"] = "远程精英",
	    ["zh-tw"] = "遠程精英",
	},
	live_header_melee_elites = {
	    en = "Melee Elites",
	    ["zh-cn"] = "近战精英",
	    ["zh-tw"] = "近戰精英",
	},
	live_header_companion_kills = {
	    en = "Comp Kills",
	    ["zh-cn"] = "同伴击杀",
	    ["zh-tw"] = "支援擊殺",
	},
	live_header_critical_hits = {
	    en = "Crits",
	    ["zh-cn"] = "暴击",
	    ["zh-tw"] = "暴擊",
	},
	live_header_critical_ratio = {
	    en = "Critical %%",
	    ["zh-cn"] = "暴击 %%",
	    ["zh-tw"] = "暴擊命中 %%",
	},
	live_header_weakspots = {
	    en = "Weakspots",
	    ["zh-cn"] = "弱点",
	    ["zh-tw"] = "弱點命中",
	},
	live_header_weakspot_ratio = {
	    en = "Weakspot %%",
	    ["zh-cn"] = "弱点 %%",
	    ["zh-tw"] = "弱點命中 %%",
	},
	live_header_boss_damage = {
	    en = "Boss Dmg",
	    ["zh-cn"] = "首领伤害",
	    ["zh-tw"] = "首領傷害",
	},
	live_header_coherency = {
	    en = "Coherency",
	    ["zh-cn"] = "协同",
	    ["zh-tw"] = "協同",
	},
	live_header_melee_damage = {
	    en = "Melee Dmg",
	    ["zh-cn"] = "近战伤害",
	    ["zh-tw"] = "近戰傷害",
	},
	live_header_ranged_damage = {
	    en = "Ranged Dmg",
	    ["zh-cn"] = "远程伤害",
	    ["zh-tw"] = "遠程傷害",
	},
	live_header_dot_damage = {
	    en = "DoT Dmg",
	    ["zh-cn"] = "持续伤害",
	    ["zh-tw"] = "持續傷害",
	},
	live_header_bleeding_damage = {
	    en = "Bleeding",
	    ["zh-cn"] = "流血",
	    ["zh-tw"] = "流血",
	},
	live_header_soulblaze_damage = {
	    en = "Soulblaze",
	    ["zh-cn"] = "灵魂之火",
	    ["zh-tw"] = "靈魂之火",
	},
	live_header_burning_damage = {
	    en = "Burning",
	    ["zh-cn"] = "燃烧",
	    ["zh-tw"] = "燃燒",
	},
	live_header_toxin_damage = {
	    en = "Toxin",
	    ["zh-cn"] = "毒素",
	    ["zh-tw"] = "毒素",
	},
	live_header_holy_damage = {
	    en = "Sanctif.",
	    ["zh-cn"] = "神圣",
	    ["zh-tw"] = "聖化",
	},
	live_header_companion_damage = {
	    en = "Comp Dmg",
	    ["zh-cn"] = "同伴伤害",
	    ["zh-tw"] = "支援傷害",
	},
	live_header_damage_per_second = {
	    en = "DPS",
	    ["zh-cn"] = "DPS",
	    ["zh-tw"] = "每秒傷害",
	},
	live_header_other_damage = {
	    en = "Other Dmg",
	    ["zh-cn"] = "其他伤害",
	    ["zh-tw"] = "其他傷害",
	},
	live_header_explosion_damage = {
	    en = "Explosion",
	    ["zh-cn"] = "爆炸",
	    ["zh-tw"] = "爆炸",
	},
	live_header_arc_damage = {
	    en = "Arc",
	    ["zh-cn"] = "电弧",
	    ["zh-tw"] = "電弧",
	},
	live_header_electrocution_damage = {
	    en = "Electro",
	    ["zh-cn"] = "电击",
	    ["zh-tw"] = "電擊",
	},
	live_header_enemies_staggered = {
	    en = "Staggered",
	    ["zh-cn"] = "失衡",
	    ["zh-tw"] = "踉蹌",
	},
	live_header_debuffs_applied = {
	    en = "Debuffs",
	    ["zh-cn"] = "减益",
	    ["zh-tw"] = "減益",
	},
	live_header_downs_deaths = {
	    en = "Downs",
	    ["zh-cn"] = "倒地",
	    ["zh-tw"] = "倒地",
	},
	live_header_downs = {
	    en = "Downs",
	    ["zh-cn"] = "倒地",
	    ["zh-tw"] = "倒地",
	},
	live_header_deaths = {
	    en = "Deaths",
	    ["zh-cn"] = "死亡",
	    ["zh-tw"] = "死亡",
	},
	live_header_revives_rescues = {
	    en = "Rev/Resc",
	    ["zh-cn"] = "复活/救援",
	    ["zh-tw"] = "扶起／救援",
	},
	live_header_disabled = {
	    en = "Disabled",
	    ["zh-cn"] = "被控",
	    ["zh-tw"] = "遭到控制",
	},
	live_header_disabled_helped = {
	    en = "Dis. Help",
	    ["zh-cn"] = "协助解控",
	    ["zh-tw"] = "解控協助",
	},
	live_header_medicae_uses = {
	    en = "Medicae",
	    ["zh-cn"] = "医疗站",
	    ["zh-tw"] = "醫療站",
	},
	live_header_ammo_pickups = {
	    en = "Ammo P/U",
	    ["zh-cn"] = "拾弹",
	    ["zh-tw"] = "拾取彈藥",
	},
	live_header_ammo_gained = {
	    en = "Ammo Gain",
	    ["zh-cn"] = "获得弹药",
	    ["zh-tw"] = "取得彈藥",
	},
	live_header_ability_uses = {
	    en = "Ability Uses",
	    ["zh-cn"] = "能力使用",
	    ["zh-tw"] = "技能使用",
	},
	live_header_enemies_aggroed = {
	    en = "Aggro'd",
	    ["zh-cn"] = "吸引仇恨",
	    ["zh-tw"] = "吸引仇恨",
	},
	live_header_hits_taken = {
	    en = "HP Hits",
	    ["zh-tw"] = "掉血次數",
	},
	live_header_highest_hit = {
	    en = "Top Hit",
	    ["zh-tw"] = "最高單擊",
	},
	live_header_teammates_hurt = {
	    en = "Team Hurt",
	    ["zh-tw"] = "誤傷隊友",
	},
	show_boss_popup = {
	    en = "Show Boss Damage Popup",
	    ["zh-cn"] = "显示首领伤害弹窗",
	    ["zh-tw"] = "顯示首領傷害提示",
	},
	show_boss_popup_tooltip = {
	    en = "Show a per-player boss damage popup when a boss dies.",
	    ["zh-cn"] = "首领死亡时显示每名玩家的首领伤害弹窗。",
	    ["zh-tw"] = "首領死亡時，顯示各玩家造成的首領傷害。",
	},
	show_boss_popup_damage = {
	    en = "Show Popup Damage",
	    ["zh-cn"] = "显示弹窗伤害",
	    ["zh-tw"] = "顯示傷害數值",
	},
	show_boss_popup_damage_tooltip = {
	    en = "Show each player's boss damage number in the boss popup.",
	    ["zh-cn"] = "在首领弹窗中显示每名玩家的首领伤害数值。",
	    ["zh-tw"] = "在首領傷害提示中，顯示各玩家造成的傷害數值。",
	},
	show_boss_popup_percent = {
	    en = "Show Popup Percent",
	    ["zh-cn"] = "显示弹窗百分比",
	    ["zh-tw"] = "顯示傷害占比",
	},
	show_boss_popup_percent_tooltip = {
	    en = "Show each player's boss damage percentage in the boss popup.",
	    ["zh-cn"] = "在首领弹窗中显示每名玩家的首领伤害百分比。",
	    ["zh-tw"] = "在首領傷害提示中，顯示各玩家造成的傷害百分比。",
	},
	show_boss_popup_total_damage = {
	    en = "Show Total Boss Damage",
	    ["zh-cn"] = "显示首领总伤害",
	    ["zh-tw"] = "顯示首領總傷害",
	},
	show_boss_popup_total_damage_tooltip = {
	    en = "Show the total boss damage area at the bottom of the boss popup.",
	    ["zh-cn"] = "在首领弹窗底部显示首领总伤害区域。",
	    ["zh-tw"] = "在首領傷害提示下方，顯示總傷害區塊。",
	},
	boss_popup_header = {
	    en = "Boss Damage Popup",
	    ["zh-cn"] = "首领伤害弹窗",
	    ["zh-tw"] = "首領傷害提示",
	},
	boss_popup_header_tooltip = {
	    en = "Settings for the boss damage popup.",
	    ["zh-cn"] = "设置首领伤害弹窗。",
	    ["zh-tw"] = "調整首領傷害提示。",
	},
	boss_popup_scale = {
	    en = "Scale",
	    ["zh-cn"] = "缩放",
	    ["zh-tw"] = "縮放比例",
	},
	boss_popup_scale_tooltip = {
	    en = "Boss popup size in percent.",
	    ["zh-cn"] = "首领弹窗大小（百分比）。",
	    ["zh-tw"] = "以百分比調整首領傷害提示的大小。",
	},
	boss_popup_duration = {
	    en = "Duration (seconds)",
	    ["zh-cn"] = "持续时间（秒）",
	    ["zh-tw"] = "顯示時間（秒）",
	},
	boss_popup_duration_tooltip = {
	    en = "How long the boss popup stays visible, in seconds.",
	    ["zh-cn"] = "首领弹窗保持显示的时间（秒）。",
	    ["zh-tw"] = "首領傷害提示要顯示多久，單位為秒。",
	},
	boss_popup_x_offset = {
	    en = "Horizontal Offset",
	    ["zh-cn"] = "水平偏移",
	    ["zh-tw"] = "水平位移",
	},
	boss_popup_x_offset_tooltip = {
	    en = "Move the boss popup horizontally. Positive values move it right.",
	    ["zh-cn"] = "水平移动首领弹窗。正值向右移动。",
	    ["zh-tw"] = "左右移動首領傷害提示。正值會往右移。",
	},
	boss_popup_y_offset = {
	    en = "Vertical Offset",
	    ["zh-cn"] = "垂直偏移",
	    ["zh-tw"] = "垂直位移",
	},
	boss_popup_y_offset_tooltip = {
	    en = "Move the boss popup vertically. Positive values move it up.",
	    ["zh-cn"] = "垂直移动首领弹窗。正值向上移动。",
	    ["zh-tw"] = "上下移動首領傷害提示。正值會往上移。",
	},
	boss_popup_bg_opacity = {
	    en = "Background Opacity",
	    ["zh-cn"] = "背景不透明度",
	    ["zh-tw"] = "背景不透明度",
	},
	boss_popup_bg_opacity_tooltip = {
	    en = "Boss popup background opacity. 0 = transparent, 255 = opaque.",
	    ["zh-cn"] = "首领弹窗背景不透明度。0 = 透明，255 = 不透明。",
	    ["zh-tw"] = "調整首領傷害提示的背景不透明度。0 = 完全透明，255 = 完全不透明。",
	},
	scoreboard_stats_header = {
	    en = "Toggle Stats in Scoreboard",
	    ["zh-cn"] = "记分板统计项开关",
	    ["zh-tw"] = "選擇記分板顯示項目",
	},
	scoreboard_stats_header_tooltip = {
	    en = "Choose which tracked stats are visible in the full scoreboard views.",
	    ["zh-cn"] = "选择完整记分板视图中显示的统计项。",
	    ["zh-tw"] = "選擇完整記分板要顯示哪些統計項目。",
	},
	scoreboard_stats_combat_header = {
	    en = "Combat Stats",
	    ["zh-cn"] = "战斗统计",
	    ["zh-tw"] = "戰鬥統計",
	},
	scoreboard_stats_survival_header = {
	    en = "Survival Stats",
	    ["zh-cn"] = "生存统计",
	    ["zh-tw"] = "生存統計",
	},
	scoreboard_stats_fun_facts_header = {
	    en = "Fun Facts (Beta)",
	    ["zh-tw"] = "趣味小統計（測試版）",
	},
	scoreboard_stats_group_tooltip = {
	    en = "Visibility settings only. All stats continue to be tracked and saved.",
	    ["zh-cn"] = "这里只控制显示。所有统计仍会继续追踪和保存。",
	    ["zh-tw"] = "這裡只控制顯示；所有統計仍會持續記錄和儲存。",
	},
	scoreboard_stat_visibility_tooltip = {
	    en = "Show this stat in the Tab, end-of-mission, and Scoreboard History views. Tracking and saved data are unaffected.",
	    ["zh-cn"] = "在 Tab、任务结束和记分板历史视图中显示此统计项。追踪和保存的数据不受影响。",
	    ["zh-tw"] = "在 Tab、任務結算和記分板歷史紀錄中顯示這項統計，不會影響統計記錄或已儲存的資料。",
	},
	melee_attacks_blocked_tooltip = {
	    en = "Counts melee attacks blocked with a melee weapon, including automatic blocks. Shots and attacks that break your guard do not count. Hiding this row keeps tracking active.",
	    ["zh-cn"] = "统计使用近战武器格挡的近战攻击次数，包括自动格挡。射击和破防攻击不计入。隐藏此行后仍会继续统计。",
	    ["zh-tw"] = "統計以近戰武器格擋近戰攻擊的次數，包含自動格擋。射擊與破防攻擊不計入。隱藏此列後仍會繼續統計。",
	},
	show_scoreboard_weakspot_percentage = {
	    en = "Show Weakspot hit percentage",
	    ["zh-cn"] = "显示弱点命中率",
	    ["zh-tw"] = "顯示弱點命中比例",
	},
	show_scoreboard_critical_percentage = {
	    en = "Show Critical hit percentage",
	    ["zh-cn"] = "显示暴击命中率",
	    ["zh-tw"] = "顯示暴擊命中比例",
	},
	show_scoreboard_enemy_kill_damage = {
	    en = "Show damage beside enemy kills",
	    ["zh-tw"] = "在敵人擊殺數旁顯示傷害",
	},
	scoreboard_enemy_kill_damage_tooltip = {
	    en = "Show each player's damage to Lesser Enemies, Specials, Elites, and each enemy type beside their kill count, for example 12 (3.4K). The damage includes enemies that another player killed or that survived. It is recorded only while this option is on.",
	    ["zh-tw"] = "在各玩家對一般敵人、專家敵人、精英敵人及各類敵人的擊殺數旁，顯示對應的傷害量，例如 12 (3.4K)。傷害也包含打在其他玩家擊殺的敵人，以及尚未死亡的敵人身上的部分。只有開啟這個選項時，才會記錄這些傷害。",
	},
	scoreboard_hit_percentage_tooltip = {
	    en = "Show the percentage of eligible hits that struck a weakspot or dealt critical damage. Each rate is calculated separately. Repeated damage from the same contact and attacks with fixed outcomes are excluded from the relevant rate. Hit counts may include additional damage instances.",
	    ["zh-cn"] = "显示有效命中中击中弱点或造成暴击伤害的百分比。两项比率分别计算。同一次接触造成的重复伤害以及结果固定的攻击不计入相应的比率。命中数可能包含额外的伤害次数。",
	    ["zh-tw"] = "以符合條件的命中為基準，顯示擊中弱點與造成暴擊的比例。兩種比例分開計算。同一次接觸造成的重複傷害，以及結果固定的攻擊，不計入對應的比例。命中次數可能包含額外的傷害判定。",
	},

	cat_combat = {
	    en = "COMBAT",
	    ["zh-cn"] = "战斗",
	    ["zh-tw"] = "戰鬥",
	},
	cat_damage = {
	    en = "DAMAGE",
	    ["zh-cn"] = "伤害",
	    ["zh-tw"] = "傷害",
	},
	cat_boss = {
	    en = "BOSS",
	    ["zh-cn"] = "首领",
	    ["zh-tw"] = "首領",
	},
	cat_survival = {
	    en = "SURVIVAL",
	    ["zh-cn"] = "生存",
	    ["zh-tw"] = "生存",
	},
	cat_performance = {
	    en = "PERFORMANCE",
	    ["zh-cn"] = "表现",
	    ["zh-tw"] = "表現",
	},
	cat_fun_facts = {
	    en = "Fun Facts (Beta)",
	    ["zh-tw"] = "趣味小統計（測試版）",
	},

	row_total_kills = {
	    en = "Total kills",
	    ["zh-cn"] = "击杀总数",
	    ["zh-tw"] = "總擊殺數",
	},
	row_lesser_enemies_killed = {
	    en = "Lesser Enemies",
	    ["zh-cn"] = "普通敌人",
	    ["zh-tw"] = "一般敵人",
	},
	row_ranged_lesser_enemies_killed = {
	    en = "Ranged Lesser Enemies",
	    ["zh-cn"] = "远程普通敌人",
	    ["zh-tw"] = "遠程一般敵人",
	},
	row_melee_lesser_enemies_killed = {
	    en = "Melee Lesser Enemies",
	    ["zh-cn"] = "近战普通敌人",
	    ["zh-tw"] = "近戰一般敵人",
	},
	row_specials_killed = {
	    en = "Specials",
	    ["zh-cn"] = "特殊敌人",
	    ["zh-tw"] = "專家敵人",
	},
	row_elites_killed = {
	    en = "Elites",
	    ["zh-cn"] = "精英敌人",
	    ["zh-tw"] = "精英敵人",
	},
	row_ranged_elites_killed = {
	    en = "Ranged Elites",
	    ["zh-cn"] = "远程精英",
	    ["zh-tw"] = "遠程精英",
	},
	row_melee_elites_killed = {
	    en = "Melee Elites",
	    ["zh-cn"] = "近战精英",
	    ["zh-tw"] = "近戰精英",
	},
	row_companion_kills = {
	    en = "Companion kills",
	    ["zh-cn"] = "同伴击杀",
	    ["zh-tw"] = "支援單位擊殺",
	},

	row_damage_dealt = {
	    en = "Total damage",
	    ["zh-cn"] = "总伤害",
	    ["zh-tw"] = "總傷害",
	},
	row_melee_damage = {
	    en = "Melee damage",
	    ["zh-cn"] = "近战伤害",
	    ["zh-tw"] = "近戰傷害",
	},
	row_ranged_damage = {
	    en = "Ranged damage",
	    ["zh-cn"] = "远程伤害",
	    ["zh-tw"] = "遠程傷害",
	},
	row_other_damage = {
	    en = "Other damage",
	    ["zh-cn"] = "其他伤害",
	    ["zh-tw"] = "其他傷害",
	},
	row_damage_per_second = {
	    en = "Damage per second",
	    ["zh-cn"] = "每秒伤害",
	    ["zh-tw"] = "每秒傷害",
	},
	row_other_dot_damage = {
	    en = "Damage over time",
	    ["zh-cn"] = "持续伤害",
	    ["zh-tw"] = "持續傷害",
	},
	row_other_explosion_damage = {
	    en = "Explosions",
	    ["zh-cn"] = "爆炸",
	    ["zh-tw"] = "爆炸",
	},
	row_other_arc_damage = {
	    en = "Arc lightning",
	    ["zh-cn"] = "电弧",
	    ["zh-tw"] = "電弧",
	},
	row_other_companion_damage = {
	    en = "Companion",
	    ["zh-cn"] = "伙伴",
	    ["zh-tw"] = "支援單位",
	},
	row_other_electrocution_damage = {
	    en = "Electrocution",
	    ["zh-cn"] = "电击",
	    ["zh-tw"] = "電擊",
	},
	row_other_misc_damage = {
	    en = "Unclassified",
	    ["zh-cn"] = "未分类",
	    ["zh-tw"] = "未分類",
	},
	row_damage_details = {
	    en = "Damage details",
	    ["zh-cn"] = "伤害详情",
	    ["zh-tw"] = "傷害明細",
	},
	row_dot_damage = {
	    en = "Damage over time",
	    ["zh-cn"] = "持续伤害",
	    ["zh-tw"] = "持續傷害",
	},
	row_dot_bleeding_damage = {
	    en = "Bleeding",
	    ["zh-cn"] = "流血",
	    ["zh-tw"] = "流血",
	},
	row_dot_soulblaze_damage = {
	    en = "Soulblaze",
	    ["zh-cn"] = "灵魂之火",
	    ["zh-tw"] = "靈魂之火",
	},
	row_dot_burning_damage = {
	    en = "Burning",
	    ["zh-cn"] = "燃烧",
	    ["zh-tw"] = "燃燒",
	},
	row_dot_toxin_damage = {
	    en = "Toxin",
	    ["zh-cn"] = "毒素",
	    ["zh-tw"] = "毒素",
	},
	row_dot_holy_damage = {
	    en = "Sanctification",
	    ["zh-cn"] = "神圣",
	    ["zh-tw"] = "聖化",
	},
	row_companion_damage = {
	    en = "Companion damage",
	    ["zh-cn"] = "同伴伤害",
	    ["zh-tw"] = "支援單位傷害",
	},
	row_damage_to_bosses = {
	    en = "Boss damage",
	    ["zh-cn"] = "首领伤害",
	    ["zh-tw"] = "首領傷害",
	},
	row_boss_beast_of_nurgle = {
	    en = "Beast of Nurgle",
	    ["zh-cn"] = "纳垢兽",
	    ["zh-tw"] = "納垢巨獸",
	},
	row_boss_daemonhost = {
	    en = "Daemonhost",
	    ["zh-cn"] = "恶魔宿主",
	    ["zh-tw"] = "惡魔宿主",
	},
	row_boss_chaos_spawn = {
	    en = "Chaos Spawn",
	    ["zh-cn"] = "混沌魔物",
	    ["zh-tw"] = "混沌魔物",
	},
	row_boss_plague_ogryn = {
	    en = "Plague Ogryn",
	    ["zh-cn"] = "瘟疫欧格林",
	    ["zh-tw"] = "瘟疫歐格林",
	},
	row_boss_captain = {
	    en = "Captain",
	    ["zh-cn"] = "连长",
	    ["zh-tw"] = "連長",
	},
	row_boss_scab_captain = {
	    en = "Scab Captain",
	    ["zh-cn"] = "血痂连长",
	    ["zh-tw"] = "血痂隊長",
	},
	row_boss_dreg_captain = {
	    en = "Dreg Captain",
	    ["zh-cn"] = "渣滓连长",
	    ["zh-tw"] = "渣滓連長",
	},
	row_boss_hexbound_daemonhost = {
	    en = "Hexbound Daemonhost",
	    ["zh-cn"] = "缚咒恶魔宿主",
	    ["zh-tw"] = "魔縛惡魔宿主",
	},
	row_boss_ogryn_houndmaster = {
	    en = "Pack Master",
	    ["zh-cn"] = "猎群大师",
	    ["zh-tw"] = "獸群領主",
	},
	row_boss_prophet_of_decay = {
	    en = "Prophet of Decay",
	    ["zh-tw"] = "腐朽的先知",
	},
	row_boss_twins = {
	    en = "Twins",
	    ["zh-cn"] = "双子",
	    ["zh-tw"] = "雙子",
	},
	row_utility = {
	    en = "Utility",
	    ["zh-cn"] = "辅助",
	    ["zh-tw"] = "輔助",
	},

	row_headshots = {
	    en = "Weakspot hits",
	    ["zh-cn"] = "弱点命中",
	    ["zh-tw"] = "弱點命中",
	},
	row_hits_melee = {
	    en = "Melee",
	    ["zh-cn"] = "近战",
	    ["zh-tw"] = "近戰",
	},
	row_hits_ranged = {
	    en = "Ranged",
	    ["zh-cn"] = "远程",
	    ["zh-tw"] = "遠程",
	},
	row_critical_hits = {
	    en = "Critical hits",
	    ["zh-cn"] = "暴击命中",
	    ["zh-tw"] = "暴擊命中",
	},
	row_enemies_staggered = {
	    en = "Enemies staggered",
	    ["zh-cn"] = "使敌人失衡",
	    ["zh-tw"] = "使敵人踉蹌",
	},
	row_debuffs_applied = {
	    en = "Debuffs applied",
	    ["zh-cn"] = "施加减益",
	    ["zh-tw"] = "施加減益效果",
	},
	row_weighted_stagger = {
	    en = "Weighted stagger",
	    ["zh-cn"] = "加权失衡",
	    ["zh-tw"] = "加權踉蹌",
	},
	row_combat_ability_uses = {
	    en = "Ability uses",
	    ["zh-cn"] = "能力使用次数",
	    ["zh-tw"] = "戰鬥技能使用次數",
	},
	row_enemies_aggroed = {
	    en = "Enemies Aggro'd",
	    ["zh-cn"] = "吸引仇恨的敌人",
	    ["zh-tw"] = "吸引敵人仇恨",
	},
	row_coherency_uptime = {
	    en = "Coherency",
	    ["zh-cn"] = "协同覆盖",
	    ["zh-tw"] = "協同",
	},
	row_hits_taken = {
	    en = "Hits that cost HP",
	    ["zh-tw"] = "損失生命值的受擊次數",
	},
	row_highest_hit = {
	    en = "Highest single hit damage",
	    ["zh-tw"] = "單次最高命中傷害",
	},
	row_teammates_hurt = {
	    en = "Teammates hurt",
	    ["zh-tw"] = "誤傷隊友",
	},

	row_survivability = {
	    en = "Survivability",
	    ["zh-cn"] = "生存能力",
	    ["zh-tw"] = "生存能力",
	},
	row_damage_taken = {
	    en = "HP Lost",
	    ["zh-cn"] = "生命值损失",
	    ["zh-tw"] = "損失生命值",
	},
	row_melee_attacks_blocked = {
	    en = "Melee Attacks Blocked",
	    ["zh-cn"] = "格挡的近战攻击",
	    ["zh-tw"] = "格擋次數（近戰）",
	},
	row_downs_and_deaths = {
	    en = "Downs & Deaths",
	    ["zh-cn"] = "倒地与死亡",
	    ["zh-tw"] = "倒地與死亡",
	},
	row_downs = {
	    en = "Downs",
	    ["zh-cn"] = "倒地",
	    ["zh-tw"] = "倒地",
	},
	row_deaths = {
	    en = "Deaths",
	    ["zh-cn"] = "死亡",
	    ["zh-tw"] = "死亡",
	},
	row_revives_and_rescues = {
	    en = "Revives & Rescues",
	    ["zh-cn"] = "复活与救援",
	    ["zh-tw"] = "扶起與救援",
	},
	row_times_disabled = {
	    en = "Disabled",
	    ["zh-cn"] = "被控次数",
	    ["zh-tw"] = "遭到控制",
	},
	row_disabled_helped = {
	    en = "Disabled helped",
	    ["zh-cn"] = "协助解除控制",
	    ["zh-tw"] = "協助解除控制",
	},
	row_healthstation_uses = {
	    en = "Medicae uses",
	    ["zh-cn"] = "医疗站使用",
	    ["zh-tw"] = "醫療站使用次數",
	},
	row_combat_ability_uses_per_minute = {
	    en = "Uses per minute",
	    ["zh-cn"] = "每分钟使用次数",
	    ["zh-tw"] = "每分鐘使用次數",
	},
	row_combat_ability_average_time = {
	    en = "Avg between uses",
	    ["zh-cn"] = "平均使用间隔",
	    ["zh-tw"] = "平均使用間隔",
	},
	row_ammo_pickups = {
	    en = "Ammo pickups",
	    ["zh-cn"] = "拾取弹药",
	    ["zh-tw"] = "彈藥拾取次數",
	},
	row_ammo_collected = {
	    en = "Ammo gained",
	    ["zh-cn"] = "获得弹药",
	    ["zh-tw"] = "取得彈藥量",
	},

	loc_another_scoreboard_view_display_name = {
	    en = "Scoreboard",
	    ["zh-cn"] = "记分板",
	    ["zh-tw"] = "記分板",
	},
	scoreboard_mission_time = {
	    en = "Mission time",
	    ["zh-cn"] = "任务时间",
	    ["zh-tw"] = "任務時間",
	},
	loc_another_scoreboard_history_view_display_name = {
	    en = "Scoreboard History",
	    ["zh-cn"] = "记分板历史",
	    ["zh-tw"] = "記分板歷史紀錄",
	},
	history_view_title = {
	    en = "Scoreboard History",
	    ["zh-cn"] = "记分板历史",
	    ["zh-tw"] = "記分板歷史紀錄",
	},
	history_recent_capacity = {
	    en = "Recent history capacity",
	    ["zh-cn"] = "最近历史记录容量",
	    ["zh-tw"] = "近期紀錄保留上限",
	},
	history_recent_capacity_tooltip = {
	    en = "Keep the latest 10–100 completed missions, in steps of 10 (default: 10). Reopen history to update the list. Excess Recent files are deleted on the next completed mission save, not when changing this setting. Saved missions are unlimited. Increasing the limit cannot restore deleted missions.",
	    ["zh-cn"] = "保留最近完成的 10–100 个任务，每次递增 10 个（默认 10 个）。重新打开历史记录即可更新列表。超出容量的最近记录文件会在下次保存已完成任务时删除，修改设置时不会删除。已保存任务数量不限。提高容量无法恢复已删除的任务。",
	    ["zh-tw"] = "保留最近完成的 10–100 場任務，每次可調整 10 場，預設為 10 場。重新開啟歷史紀錄，就會更新清單。超過上限的「近期」紀錄檔，會在下次儲存已完成的任務時刪除，調整這個設定時不會立即刪除。「已儲存」任務沒有數量上限。調高上限也無法還原已刪除的任務。",
	},
	history_view_subtitle = {
	    en = "Latest %d completed missions",
	    ["zh-cn"] = "最近完成的 %d 个任务",
	    ["zh-tw"] = "最近完成的 %d 場任務",
	},
	history_saved_subtitle = {
	    en = "Missions saved for later",
	    ["zh-cn"] = "保存以便稍后查看的任务",
	    ["zh-tw"] = "已儲存、可隨時回顧的任務",
	},
	history_tab_recent = {
	    en = "Recent",
	    ["zh-cn"] = "最近",
	    ["zh-tw"] = "近期",
	},
	history_tab_saved = {
	    en = "Saved",
	    ["zh-cn"] = "已保存",
	    ["zh-tw"] = "已儲存",
	},
	history_save = {
	    en = "SAVE",
	    ["zh-cn"] = "保存",
	    ["zh-tw"] = "儲存",
	},
	history_saved = {
	    en = "SAVED",
	    ["zh-cn"] = "已保存",
	    ["zh-tw"] = "已儲存",
	},
	history_manage = {
	    en = "MANAGE",
	    ["zh-cn"] = "管理",
	    ["zh-tw"] = "管理",
	},
	history_name_popup_title = {
	    en = "Name Saved Game",
	    ["zh-cn"] = "命名已保存游戏",
	    ["zh-tw"] = "替已儲存的任務命名",
	},
	history_name_popup_description = {
	    en = "Enter an optional name. Leave it blank to use the generated mission title.",
	    ["zh-cn"] = "输入可选名称。留空则使用自动生成的任务标题。",
	    ["zh-tw"] = "可以自行輸入名稱；留白就會使用自動產生的任務標題。",
	},
	history_manage_popup_title = {
	    en = "Manage Saved Game",
	    ["zh-cn"] = "管理已保存游戏",
	    ["zh-tw"] = "管理已儲存的任務",
	},
	history_manage_current_name = {
	    en = "Current name",
	    ["zh-cn"] = "当前名称",
	    ["zh-tw"] = "目前名稱",
	},
	history_manage_generated_name = {
	    en = "Generated mission title",
	    ["zh-cn"] = "自动生成的任务标题",
	    ["zh-tw"] = "自動產生的任務標題",
	},
	history_save_name = {
	    en = "SAVE NAME",
	    ["zh-cn"] = "保存名称",
	    ["zh-tw"] = "儲存名稱",
	},
	history_remove = {
	    en = "REMOVE",
	    ["zh-cn"] = "移除",
	    ["zh-tw"] = "移除",
	},
	history_cancel = {
	    en = "CANCEL",
	    ["zh-cn"] = "取消",
	    ["zh-tw"] = "取消",
	},
	history_clear_popup_title = {
	    en = "Clear Recent History",
	    ["zh-cn"] = "清除最近记录",
	    ["zh-tw"] = "清除最近紀錄",
	},
	history_clear_popup_description = {
	    en = "Delete all %d Recent missions? Saved games are kept. This cannot be undone.",
	    ["zh-cn"] = "删除全部 %d 条最近任务记录？已保存游戏会保留。此操作无法撤销。",
	    ["zh-tw"] = "要刪除全部 %d 筆最近任務嗎？已儲存的對局會保留。此操作無法復原。",
	},
	history_clear = {
	    en = "CLEAR",
	    ["zh-cn"] = "清除",
	    ["zh-tw"] = "清除",
	},
	history_no_saved_entries = {
	    en = "No saved games yet.",
	    ["zh-cn"] = "还没有已保存的游戏。",
	    ["zh-tw"] = "目前還沒有已儲存的任務。",
	},
	history_loading = {
	    en = "Loading saved scoreboards...",
	    ["zh-cn"] = "正在加载已保存的记分板……",
	    ["zh-tw"] = "正在載入已儲存的記分板……",
	},
	history_no_entries = {
	    en = "No saved scoreboards yet.",
	    ["zh-cn"] = "还没有保存的记分板。",
	    ["zh-tw"] = "目前還沒有記分板紀錄。",
	},
	history_no_class_entries = {
	    en = "No missions played as this class.",
	    ["zh-cn"] = "没有以该职业进行的任务。",
	    ["zh-tw"] = "尚無以此職業進行的任務。",
	},
	history_filter_all = {
	    en = "All",
	    ["zh-cn"] = "全部",
	    ["zh-tw"] = "全部",
	},
	history_game_type_expedition = {
	    en = "Expedition",
	    ["zh-cn"] = "远征",
	    ["zh-tw"] = "遠征",
	},
	history_game_type_mortis_trials = {
	    en = "Mortis Trials",
	    ["zh-cn"] = "死者试炼",
	    ["zh-tw"] = "死神試煉",
	},
	history_game_type_maelstrom = {
	    en = "Maelstrom",
	    ["zh-cn"] = "漩涡",
	    ["zh-tw"] = "漩渦",
	},
	history_game_type_auric_maelstrom = {
	    en = "Auric Maelstrom",
	    ["zh-cn"] = "奥瑞克漩涡",
	    ["zh-tw"] = "奧里克漩渦",
	},
	history_unknown_mission = {
	    en = "Unknown Mission",
	    ["zh-cn"] = "未知任务",
	    ["zh-tw"] = "未知任務",
	},
	history_unknown_difficulty = {
	    en = "Unknown Difficulty",
	    ["zh-cn"] = "未知难度",
	    ["zh-tw"] = "未知難度",
	},
	history_escape_hint = {
	    en = "ESC - Exit  |  Mouse wheel - Scroll  |  SPACE - Clear Recent",
	    ["zh-cn"] = "ESC - 退出  |  鼠标滚轮 - 滚动  |  SPACE - 清除最近记录",
	    ["zh-tw"] = "ESC - 離開  |  滑鼠滾輪 - 捲動  |  SPACE - 清除近期紀錄",
	},
	history_filtered_hint = {
	    en = "ESC - Exit  |  Mouse wheel - Scroll  |  Select All to clear Recent",
	    ["zh-cn"] = "ESC - 退出  |  鼠标滚轮 - 滚动  |  选择“全部”后可清除最近记录",
	    ["zh-tw"] = "ESC - 離開  |  滑鼠滾輪 - 捲動  |  選擇「全部」可清除最近紀錄",
	},
	history_saved_hint = {
	    en = "ESC - Exit  |  Mouse wheel - Scroll  |  Manage saved games individually",
	    ["zh-cn"] = "ESC - 退出  |  鼠标滚轮 - 滚动  |  单独管理已保存游戏",
	    ["zh-tw"] = "ESC - 離開  |  滑鼠滾輪 - 捲動  |  已儲存的任務需逐筆管理",
	},
	history_scoreboard_back_hint = {
	    en = "ESC - Back to Mission History",
	    ["zh-cn"] = "ESC - 返回任务历史",
	    ["zh-tw"] = "ESC - 返回任務歷史紀錄",
	},
	scoreboard_default_hint = {
	    en = "E - Specials/Elites  |  R - DoT types  |  T - Boss types",
	    ["zh-cn"] = "E - 特殊/精英  |  R - 持续伤害类型  |  T - 首领类型",
	    ["zh-tw"] = "E - 專家／精英  |  R - 持續傷害類型  |  T - 首領類型",
	},
	scoreboard_enemy_hint = {
	    en = "E - Hide Specials/Elite kills  |  R - DoT types  |  T - Boss types",
	    ["zh-cn"] = "E - 隐藏特殊/精英击杀  |  R - 持续伤害类型  |  T - 首领类型",
	    ["zh-tw"] = "E - 隱藏專家／精英擊殺  |  R - 持續傷害類型  |  T - 首領類型",
	},
	scoreboard_dot_hint = {
	    en = "E - Specials/Elites  |  R - Hide DoT types  |  T - Boss types",
	    ["zh-cn"] = "E - 特殊/精英  |  R - 隐藏持续伤害类型  |  T - 首领类型",
	    ["zh-tw"] = "E - 專家／精英  |  R - 隱藏持續傷害類型  |  T - 首領類型",
	},
	scoreboard_boss_hint = {
	    en = "E - Specials/Elites  |  R - DoT types  |  T - Hide boss types",
	    ["zh-cn"] = "E - 特殊/精英  |  R - 持续伤害类型  |  T - 隐藏首领类型",
	    ["zh-tw"] = "E - 專家／精英  |  R - 持續傷害類型  |  T - 隱藏首領類型",
	},
	history_scoreboard_default_hint = {
	    en = "ESC - Back  |  E - Specials/Elites  |  R - DoT types  |  T - Boss types",
	    ["zh-cn"] = "ESC - 返回  |  E - 特殊/精英  |  R - 持续伤害类型  |  T - 首领类型",
	    ["zh-tw"] = "ESC - 返回  |  E - 專家／精英  |  R - 持續傷害類型  |  T - 首領類型",
	},
	history_scoreboard_enemy_hint = {
	    en = "ESC - Back  |  E - Hide Specials/Elite kills  |  R - DoT types  |  T - Boss types",
	    ["zh-cn"] = "ESC - 返回  |  E - 隐藏特殊/精英击杀  |  R - 持续伤害类型  |  T - 首领类型",
	    ["zh-tw"] = "ESC - 返回  |  E - 隱藏專家／精英擊殺  |  R - 持續傷害類型  |  T - 首領類型",
	},
	history_scoreboard_dot_hint = {
	    en = "ESC - Back  |  E - Specials/Elites  |  R - Hide DoT types  |  T - Boss types",
	    ["zh-cn"] = "ESC - 返回  |  E - 特殊/精英  |  R - 隐藏持续伤害类型  |  T - 首领类型",
	    ["zh-tw"] = "ESC - 返回  |  E - 專家／精英  |  R - 隱藏持續傷害類型  |  T - 首領類型",
	},
	history_scoreboard_boss_hint = {
	    en = "ESC - Back  |  E - Specials/Elites  |  R - DoT types  |  T - Hide boss types",
	    ["zh-cn"] = "ESC - 返回  |  E - 特殊/精英  |  R - 持续伤害类型  |  T - 隐藏首领类型",
	    ["zh-tw"] = "ESC - 返回  |  E - 專家／精英  |  R - 持續傷害類型  |  T - 隱藏首領類型",
	},
	scoreboard_hint_back = {
	    en = "ESC - Back",
	    ["zh-cn"] = "ESC - 返回",
	    ["zh-tw"] = "ESC - 返回",
	},
	scoreboard_hint_share_on = {
	    en = "N - Hide names",
	    ["zh-cn"] = "N - 隐藏名字",
	    ["zh-tw"] = "N - 隱藏名稱",
	},
	scoreboard_hint_share_off = {
	    en = "N - Show names",
	    ["zh-cn"] = "N - 显示名字",
	    ["zh-tw"] = "N - 顯示名稱",
	},
	scoreboard_outcome_won = {
	    en = "Victory",
	    ["zh-cn"] = "胜利",
	    ["zh-tw"] = "勝利",
	},
	scoreboard_outcome_lost = {
	    en = "Defeat",
	    ["zh-cn"] = "失败",
	    ["zh-tw"] = "失敗",
	},
	share_unknown_class = {
	    en = "Player",
	    ["zh-cn"] = "玩家",
	    ["zh-tw"] = "玩家",
	},
	scoreboard_hint_copy_picture = {
	    en = "C - Copy picture",
	    ["zh-cn"] = "C - 复制图片",
	    ["zh-tw"] = "C - 複製圖片",
	},
	scoreboard_picture_copied = {
	    en = "Scoreboard picture copied to the clipboard.",
	    ["zh-cn"] = "计分板图片已复制到剪贴板。",
	    ["zh-tw"] = "記分板圖片已複製到剪貼簿。",
	},
	scoreboard_picture_black = {
	    en = "The picture came out black. In exclusive fullscreen the game cannot be copied; use borderless windowed.",
	    ["zh-cn"] = "图片为黑色。独占全屏下无法复制画面，请使用无边框窗口模式。",
	    ["zh-tw"] = "圖片是全黑的。獨佔全螢幕模式下無法複製遊戲畫面，請改用無邊框視窗模式。",
	},
	scoreboard_picture_not_front = {
	    en = "The game window must be in front to copy the scoreboard.",
	    ["zh-cn"] = "游戏窗口必须在最前面才能复制计分板。",
	    ["zh-tw"] = "遊戲視窗必須在最前面才能複製記分板。",
	},
	scoreboard_picture_unavailable = {
	    en = "Copying a picture is not available here.",
	    ["zh-cn"] = "此处无法复制图片。",
	    ["zh-tw"] = "這裡無法複製圖片。",
	},
	scoreboard_picture_failed = {
	    en = "The scoreboard picture could not be copied.",
	    ["zh-cn"] = "无法复制计分板图片。",
	    ["zh-tw"] = "無法複製記分板圖片。",
	},
	scoreboard_hint_specials_elites = {
	    en = "E - Specials/Elites",
	    ["zh-cn"] = "E - 特殊/精英",
	    ["zh-tw"] = "E - 專家／精英",
	},
	scoreboard_hint_hide_specials_elites = {
	    en = "E - Hide Specials/Elites",
	    ["zh-cn"] = "E - 隐藏特殊/精英",
	    ["zh-tw"] = "E - 隱藏專家／精英",
	},
	scoreboard_hint_enemy_details = {
	    en = "E - Enemy Details",
	    ["zh-cn"] = "E - 敌人详情",
	    ["zh-tw"] = "E - 敵人明細",
	},
	scoreboard_hint_hide_enemy_details = {
	    en = "E - Hide Enemy Details",
	    ["zh-cn"] = "E - 隐藏敌人详情",
	    ["zh-tw"] = "E - 隱藏敵人明細",
	},
	scoreboard_hint_specials = {
	    en = "E - Specials",
	    ["zh-cn"] = "E - 特殊敌人",
	    ["zh-tw"] = "E - 專家敵人",
	},
	scoreboard_hint_hide_specials = {
	    en = "E - Hide Specials",
	    ["zh-cn"] = "E - 隐藏特殊敌人",
	    ["zh-tw"] = "E - 隱藏專家敵人",
	},
	scoreboard_hint_elites = {
	    en = "E - Elites",
	    ["zh-cn"] = "E - 精英敌人",
	    ["zh-tw"] = "E - 精英敵人",
	},
	scoreboard_hint_hide_elites = {
	    en = "E - Hide Elites",
	    ["zh-cn"] = "E - 隐藏精英敌人",
	    ["zh-tw"] = "E - 隱藏精英敵人",
	},
	scoreboard_hint_dot = {
	    en = "R - Damage Details",
	    ["zh-cn"] = "R - 伤害详情",
	    ["zh-tw"] = "R - 傷害明細",
	},
	scoreboard_hint_hide_dot = {
	    en = "R - Hide Damage Details",
	    ["zh-cn"] = "R - 隐藏伤害详情",
	    ["zh-tw"] = "R - 隱藏傷害明細",
	},
	scoreboard_hint_boss = {
	    en = "T - Boss types",
	    ["zh-cn"] = "T - 首领类型",
	    ["zh-tw"] = "T - 首領類型",
	},
	scoreboard_hint_hide_boss = {
	    en = "T - Hide boss types",
	    ["zh-cn"] = "T - 隐藏首领类型",
	    ["zh-tw"] = "T - 隱藏首領類型",
	},
	scoreboard_hint_survival_details = {
	    en = "Y - Survival details",
	    ["zh-cn"] = "Y - 生存详情",
	    ["zh-tw"] = "Y - 生存明細",
	},
	scoreboard_hint_hide_survival_details = {
	    en = "Y - Hide Survival details",
	    ["zh-cn"] = "Y - 隐藏生存详情",
	    ["zh-tw"] = "Y - 隱藏生存明細",
	},
	scoreboard_hint_downs_deaths = {
	    en = "Y - Survival details",
	    ["zh-cn"] = "Y - 生存详情",
	    ["zh-tw"] = "Y - 生存明細",
	},
	scoreboard_hint_hide_downs_deaths = {
	    en = "Y - Hide Survival details",
	    ["zh-cn"] = "Y - 隐藏生存详情",
	    ["zh-tw"] = "Y - 隱藏生存明細",
	},
	scoreboard_hint_ability_rate = {
	    en = "Y - Survival details",
	    ["zh-cn"] = "Y - 生存详情",
	    ["zh-tw"] = "Y - 生存明細",
	},
	scoreboard_hint_hide_ability_rate = {
	    en = "Y - Hide Survival details",
	    ["zh-cn"] = "Y - 隐藏生存详情",
	    ["zh-tw"] = "Y - 隱藏生存明細",
	},
	scoreboard_hint_temporarily_hide = {
	    en = "TAB + Q - Hide Scoreboard",
	    ["zh-cn"] = "TAB + Q - 隐藏记分板",
	    ["zh-tw"] = "TAB + Q - 隱藏記分板",
	},
	scoreboard_hint_end_hide = {
	    en = "Q - Hide Scoreboard",
	    ["zh-cn"] = "Q - 隐藏记分板",
	    ["zh-tw"] = "Q - 隱藏記分板",
	},
	scoreboard_hint_end_show = {
	    en = "Q - Show Scoreboard",
	    ["zh-cn"] = "Q - 显示记分板",
	    ["zh-tw"] = "Q - 顯示記分板",
	},
}

for _, category in ipairs({ "specials", "elites" }) do
	for _, enemy in ipairs(enemies[category]) do
		localization[enemy.label] = {
			en = enemy.name.en,
			["zh-cn"] = enemy.name["zh-cn"],
			["zh-tw"] = enemy.name["zh-tw"],
		}
	end
end

return localization

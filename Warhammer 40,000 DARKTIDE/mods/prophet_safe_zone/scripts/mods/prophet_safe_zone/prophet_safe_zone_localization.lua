return {
	mod_name = {
		en = "Prophet Safe Zone",
		["zh-tw"] = "先知安全區",
	},
	mod_description = {
		en = "Prophet of Decay helper. Ring attack: paints the safe ring and counts down to the burn. Pillar phase: light beams over raised pillars, an arrow to the nearest one, and a push countdown.",
		["zh-tw"] = "腐朽的先知戰鬥輔助。環形攻擊階段會標示安全環帶，並顯示燃燒開始前的倒數。石柱階段會在升起的石柱上方顯示光束，以箭頭指向最近的石柱，並顯示擊退震波的倒數。",
	},
	group_ring = {
		en = "Safe ring paint",
		["zh-tw"] = "安全環帶標示",
	},
	show_ring = {
		en = "Paint the safe ring",
		["zh-tw"] = "標示安全環帶",
	},
	color_r = {
		en = "Color: red",
		["zh-tw"] = "顏色：紅色",
	},
	color_g = {
		en = "Color: green",
		["zh-tw"] = "顏色：綠色",
	},
	color_b = {
		en = "Color: blue",
		["zh-tw"] = "顏色：藍色",
	},
	fill_opacity = {
		en = "Fill opacity (%%)",
		["zh-tw"] = "填色不透明度 (%%)",
	},
	height_offset_cm = {
		en = "Height above floor (cm)",
		["zh-tw"] = "離地高度 (cm)",
	},
	height_offset_cm_description = {
		en = "Raise this if the paint flickers or disappears into the floor.",
		["zh-tw"] = "如果標示閃爍或陷入地面而看不見，請調高這個數值。",
	},
	group_pillars = {
		en = "Pillars (push phase)",
		["zh-tw"] = "石柱 (擊退震波階段)",
	},
	show_beams = {
		en = "Light beams over raised pillars",
		["zh-tw"] = "在升起的石柱上方顯示光束",
	},
	beam_pulse_final = {
		en = "Pulse beams on the final push",
		["zh-tw"] = "最後一次擊退震波時讓光束閃動",
	},
	beam_pulse_final_description = {
		en = "After the final push of each cycle, all pillars drop and the boss is exhausted.",
		["zh-tw"] = "每輪最後一次擊退震波過後，所有石柱都會降下，首領也會筋疲力竭。",
	},
	beam_color_r = {
		en = "Beam color: red",
		["zh-tw"] = "光束顏色：紅色",
	},
	beam_color_g = {
		en = "Beam color: green",
		["zh-tw"] = "光束顏色：綠色",
	},
	beam_color_b = {
		en = "Beam color: blue",
		["zh-tw"] = "光束顏色：藍色",
	},
	beam_width_cm = {
		en = "Beam width (cm)",
		["zh-tw"] = "光束寬度 (cm)",
	},
	beam_height_m = {
		en = "Beam height (m)",
		["zh-tw"] = "光束高度 (m)",
	},
	show_pillar_arrow = {
		en = "Arrow to nearest pillar",
		["zh-tw"] = "指向最近石柱的箭頭",
	},
	show_pillar_arrow_description = {
		en = "Hidden while you're in cover or close to a pillar.",
		["zh-tw"] = "躲在掩體後方或靠近石柱時，箭頭會隱藏。",
	},
	arrow_radius = {
		en = "Arrow distance from crosshair (px at 1080p)",
		["zh-tw"] = "箭頭與準星的距離 (以 1080p 下的像素為單位)",
	},
	arrow_hide_distance = {
		en = "Hide arrow within this many meters of a pillar",
		["zh-tw"] = "距石柱幾公尺內隱藏箭頭",
	},
	show_push_countdown = {
		en = "Push countdown",
		["zh-tw"] = "擊退震波倒數",
	},
	show_push_countdown_description = {
		en = "Uses the position and size from the Countdown section.",
		["zh-tw"] = "使用「倒數」區段的位置與大小設定。",
	},
	group_countdown = {
		en = "Countdown",
		["zh-tw"] = "倒數",
	},
	group_countdown_description = {
		en = "Shared by the ring countdown and the push countdown.",
		["zh-tw"] = "燃燒倒數與擊退震波倒數共用這些設定。",
	},
	show_countdown = {
		en = "Show ring countdown",
		["zh-tw"] = "顯示燃燒倒數",
	},
	countdown_position = {
		en = "Vertical position (%% from top of screen)",
		["zh-tw"] = "垂直位置 (距畫面頂端的 %%)",
	},
	countdown_position_description = {
		en = "50 is the crosshair, 0 is the top edge.",
		["zh-tw"] = "50 是準星的位置，0 是畫面頂端。",
	},
	countdown_size = {
		en = "Text size",
		["zh-tw"] = "文字大小",
	},
	debug_log = {
		en = "Debug logging",
		["zh-tw"] = "偵錯記錄",
	},
	debug_log_description = {
		en = "Prints ring and pillar events to chat (new safe ring, reshuffles, pushes). Useful when reporting problems.",
		["zh-tw"] = "在聊天視窗顯示環形攻擊與石柱事件 (新的安全環帶、重新選擇升起的石柱、擊退震波)。有助於回報問題。",
	},
	pillarpreview_desc = {
		en = "Preview pillar beams, arrow and push countdown around you. Usage: /pillarpreview [stop]",
		["zh-tw"] = "在你周圍預覽石柱光束、箭頭與擊退震波倒數。用法：/pillarpreview [stop]",
	},
	ringpreview_desc = {
		en = "Preview the safe ring around you. Usage: /ringpreview [1-4 | stop]",
		["zh-tw"] = "在你周圍預覽安全環帶。用法：/ringpreview [1-4 | stop]",
	},
}

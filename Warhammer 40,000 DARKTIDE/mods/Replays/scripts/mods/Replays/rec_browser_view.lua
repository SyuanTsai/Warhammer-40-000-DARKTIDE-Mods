local mod = get_mod("Replays")

require("scripts/ui/views/base_view")

local UIWidget = require("scripts/managers/ui/ui_widget")
local UIWorldSpawner = require("scripts/managers/ui/ui_world_spawner")
local UIWorkspaceSettings = require("scripts/settings/ui/ui_workspace_settings")
local ViewElementGrid = require("scripts/ui/view_elements/view_element_grid/view_element_grid")
local ViewElementInputLegend = require("scripts/ui/view_elements/view_element_input_legend/view_element_input_legend")
local ColorUtilities = require("scripts/utilities/ui/colors")
local UIRenderer = require("scripts/managers/ui/ui_renderer")
local ScriptWorld = require("scripts/foundation/utilities/script_world")
local TextInputPassTemplates = require("scripts/ui/pass_templates/text_input_pass_templates")

local LEVEL = "content/levels/ui/mission_board_player_journey/mission_board_player_journey"
local SHADING = "content/shading_environments/ui/mission_board"
local MAP_MATERIAL = "content/ui/materials/mission_board/texture_with_grid_effect"
local FILTER_COUNT = 5

local function picture_ready(kind, name)
	return mod.rec.ui.picture_ready(kind, name)
end

local function widest(ui_renderer, text, font_type, pattern)
	local UI = mod.rec.ui
	local most = 0

	for part in string.gmatch(text, pattern) do
		most = math.max(most, UI.width_per_point(ui_renderer, part, font_type))
	end

	return most
end

local function fit_text(ui_renderer, style, text)
	local box = style.size

	if text == style.fit_text and box[1] == style.fit_width and box[2] == style.fit_height then
		return
	end

	local UI = mod.rec.ui
	local size = style.fit_size or style.font_size

	style.fit_size = size
	style.fit_text = text
	style.fit_width = box[1]
	style.fit_height = box[2]
	style.font_size = size

	if type(text) ~= "string" or text == "" then
		return
	end

	local plain = UI.plain_text(text)

	size = UI.fit_size(widest(ui_renderer, plain, style.font_type, style.fit_wrap and "%S+" or "[^\n]+"), size, box[1])
	style.font_size = size

	if not style.fit_wrap and not string.find(plain, "\n", 1, true) then
		return
	end

	local _, height = UIRenderer.styled_text_size(ui_renderer, plain, style, box)

	while size > 1 and height > box[2] do
		size = size - 1
		style.font_size = size
		_, height = UIRenderer.styled_text_size(ui_renderer, plain, style, box)
	end
end

local function fit_texts(ui_renderer, widget)
	local passes = widget.passes
	local content, style = widget.content, widget.style

	for i = 1, #passes do
		local pass = passes[i]

		if pass.pass_type == "text" then
			fit_text(ui_renderer, style[pass.style_id], content[pass.value_id])
		end
	end
end

local function copy(c)
	return { c[1], c[2], c[3], c[4] }
end

local function hotspot_progress(hotspot)
	return math.max(math.max(hotspot.anim_focus_progress or 0, hotspot.anim_select_progress or 0), math.max(hotspot.anim_hover_progress or 0, hotspot.anim_input_progress or 0))
end

local function color_change(content, style)
	local hotspot = content.hotspot
	local hover = hotspot_progress(hotspot)
	local select = hotspot.anim_select_progress or 0
	local target = style.color

	ColorUtilities.color_lerp(style.default_color, style.hover_color, hover, target)

	if select > 0 and style.selected_color then
		ColorUtilities.color_lerp(target, style.selected_color, select, target)
	end
end

local function text_change(content, style)
	ColorUtilities.color_lerp(style.default_color, style.hover_color, hotspot_progress(content.hotspot), style.text_color)
end

local function card_text(id, x, y, w, h, size, default_color, hover_color, extra)
	local style = {
		font_size = size,
		font_type = "proxima_nova_bold",
		horizontal_alignment = "left",
		vertical_alignment = "top",
		text_horizontal_alignment = "left",
		text_vertical_alignment = "top",
		text_color = copy(default_color),
		default_color = copy(default_color),
		hover_color = copy(hover_color),
		size = { w, h },
		offset = { x, y, 6 },
	}

	for k, v in pairs(extra or {}) do
		style[k] = v
	end

	return {
		pass_type = "text",
		style_id = id,
		value_id = id,
		value = "",
		style = style,
		change_function = text_change,
	}
end

local function build_card_passes(L)
	local C = L.card
	local h = C.height

	return {
		{
			content_id = "hotspot",
			pass_type = "hotspot",
			content = {},
		},
		{
			pass_type = "rect",
			style = {
				color = copy(C.background),
				offset = { 0, 0, 0 },
			},
		},
		{
			pass_type = "texture",
			value = "content/ui/materials/frames/frame_tile_2px",
			style = {
				scale_to_material = true,
				vertical_alignment = "center",
				offset = { 0, 0, 2 },
				color = copy(C.frame),
				default_color = copy(C.frame),
				hover_color = copy(C.frame_hover),
				selected_color = copy(C.frame_selected),
			},
			change_function = color_change,
		},
		{
			pass_type = "texture",
			value = "content/ui/materials/frames/frame_corner_2px",
			style = {
				scale_to_material = true,
				vertical_alignment = "center",
				offset = { 0, 0, 3 },
				color = copy(C.corner),
				default_color = copy(C.corner),
				hover_color = copy(C.corner_hover),
				selected_color = copy(C.corner_selected),
			},
			change_function = color_change,
		},
		{
			pass_type = "texture",
			value = "content/ui/materials/masks/gradient_horizontal_sides_dynamic_02",
			style = {
				scale_to_material = true,
				vertical_alignment = "center",
				offset = { 0, 0, 3 },
				color = copy(C.corner),
				default_color = copy(C.corner),
				hover_color = copy(C.corner_hover),
				selected_color = copy(C.corner_selected),
			},
			change_function = color_change,
		},
		{
			pass_type = "texture",
			style_id = "map",
			value = MAP_MATERIAL,
			style = {
				vertical_alignment = "center",
				size = { C.map_w, C.map_h },
				offset = { C.map_x, 0, 5 },
				material_values = {
					texture_map = "content/ui/textures/missions/quickplay",
				},
			},
			visibility_function = function(content)
				return content.has_map and picture_ready("texture", content.map_texture)
			end,
		},
		{
			pass_type = "texture",
			style_id = "modifier_icon",
			value_id = "modifier_icon",
			value = "content/ui/materials/mission_board/circumstances/special_waves_02",
			style = {
				vertical_alignment = "top",
				size = { C.modifier_icon_size, C.modifier_icon_size },
				offset = { C.modifier_icon_x, C.modifier_icon_y, 8 },
				color = { 255, 255, 255, 255 },
				material_values = {
					gradient_map = C.modifier_icon_gradient,
				},
			},
			visibility_function = function(content)
				return content.has_modifier_icon and picture_ready("material", content.modifier_icon)
			end,
		},
		{
			pass_type = "texture",
			style_id = "havoc_icon",
			value = C.havoc_icon,
			style = {
				vertical_alignment = "top",
				size = { C.modifier_icon_size, C.modifier_icon_size },
				offset = { C.modifier_icon_x, C.modifier_icon_y, 8 },
				color = copy(C.havoc_icon_color),
			},
			visibility_function = function(content)
				return content.is_havoc and picture_ready("material", C.havoc_icon)
			end,
		},
		{
			pass_type = "texture",
			style_id = "type_icon",
			value_id = "type_icon",
			value = "content/ui/materials/icons/mission_types_pj/mission_type_undefined",
			style = {
				vertical_alignment = "top",
				size = { C.type_icon_size, C.type_icon_size },
				offset = { C.type_icon_x, C.type_icon_y, 7 },
				color = copy(C.type_icon_color),
			},
			visibility_function = function(content)
				return content.has_type_icon and picture_ready("material", content.type_icon)
			end,
		},
		card_text("title", C.text_x, C.title_y, C.text_w, C.title_size + 8, C.title_size, C.title_color, C.title_hover),
		card_text("subtitle", C.text_x, C.subtitle_y, C.text_w, C.subtitle_size + 8, C.subtitle_size, C.text_color, C.text_hover),
		card_text("info", C.text_x, C.info_y, C.text_w, C.info_size + 8, C.info_size, C.text_color, C.text_hover),
		card_text("players", C.players_x, 0, C.players_w, h, C.players_size, C.text_color, C.text_hover, {
			vertical_alignment = "center",
			text_vertical_alignment = "center",
			line_spacing = 1.05,
		}),
		{
			pass_type = "texture",
			style_id = "class_icon",
			value_id = "class_icon",
			value = "content/ui/materials/icons/classes/veteran",
			style = {
				horizontal_alignment = "right",
				vertical_alignment = "center",
				scale_to_material = true,
				size = { C.class_icon_size, C.class_icon_size },
				offset = { -C.class_icon_right, 0, 4 },
				color = copy(C.class_icon_color),
				default_color = copy(C.class_icon_color),
				hover_color = copy(C.class_icon_hover),
			},
			change_function = color_change,
			visibility_function = function(content)
				return content.has_class_icon and picture_ready("material", content.class_icon)
			end,
		},
		{
			content_id = "play_hotspot",
			pass_type = "hotspot",
			style = {
				horizontal_alignment = "right",
				vertical_alignment = "center",
				size = { C.play_size, C.play_size },
				offset = { -C.play_right, 0, 8 },
			},
			content = {},
		},
		{
			pass_type = "rect",
			style_id = "play_background",
			style = {
				horizontal_alignment = "right",
				vertical_alignment = "center",
				size = { C.play_size, C.play_size },
				offset = { -C.play_right, 0, 8 },
				color = copy(C.play_background),
				default_color = copy(C.play_background),
				hover_color = copy(C.play_hover),
			},
			change_function = function(content, style)
				ColorUtilities.color_lerp(style.default_color, style.hover_color, content.play_hotspot.anim_hover_progress or 0, style.color)
			end,
		},
		{
			pass_type = "texture",
			value = "content/ui/materials/frames/frame_tile_2px",
			style = {
				horizontal_alignment = "right",
				vertical_alignment = "center",
				size = { C.play_size, C.play_size },
				offset = { -C.play_right, 0, 9 },
				color = copy(C.frame),
			},
		},
		{
			pass_type = "rotated_texture",
			value = C.play_icon,
			style = {
				horizontal_alignment = "right",
				vertical_alignment = "center",
				size = { C.play_icon_size, C.play_icon_size },
				offset = { -C.play_right - (C.play_size - C.play_icon_size) / 2, 0, 10 },
				angle = math.rad(C.play_icon_angle),
				pivot = { C.play_icon_size / 2, C.play_icon_size / 2 },
				color = copy(C.play_icon_color),
			},
			visibility_function = function()
				return picture_ready("material", C.play_icon)
			end,
		},
	}
end

local function build_blueprints(L)
	local width = L.list.w

	return {
		spacing = {
			size = { width, 10 },
		},
		replay = {
			size = { width, L.card.height },
			pass_template = build_card_passes(L),
			init = function(parent, widget, element, callback_name, secondary_callback_name, ui_renderer, double_click_callback_name)
				local content = widget.content
				local style = widget.style
				local card = element.card

				content.element = element
				content.hotspot.pressed_callback = callback(parent, callback_name, widget, element)

				if double_click_callback_name then
					content.hotspot.double_click_callback = callback(parent, double_click_callback_name, widget, element)
				end

				content.play_hotspot.pressed_callback = element.play_callback
				content.title = card.title
				content.subtitle = card.subtitle
				content.info = card.info_line
				content.players = card.players_text
				content.has_map = card.map_small ~= nil
				content.has_type_icon = card.type_icon ~= nil
				content.has_class_icon = card.class_icon ~= nil
				content.is_havoc = card.is_havoc == true
				content.has_modifier_icon = card.modifier_icon ~= nil

				if card.modifier_icon then
					content.modifier_icon = card.modifier_icon
				end

				content.map_texture = card.map_small

				if card.map_small then
					style.map.material_values.texture_map = card.map_small
				end

				if card.type_icon then
					content.type_icon = card.type_icon
				end

				if card.class_icon then
					content.class_icon = card.class_icon
				end

				fit_texts(ui_renderer, widget)
			end,
		},
	}
end

local function filter_text(F, w, h, font_size, font_type, alignment)
	return {
		pass_type = "text",
		value_id = "text",
		style_id = "text",
		value = "",
		style = {
			font_size = font_size or F.font_size,
			font_type = font_type or "proxima_nova_bold",
			text_horizontal_alignment = alignment or "left",
			text_vertical_alignment = "center",
			text_color = copy(F.text_color),
			default_color = copy(F.text_color),
			hover_color = copy(F.text_hover),
			size = { w - 20, h },
			offset = { 10, 0, 5 },
		},
		change_function = text_change,
	}
end

local function filter_frame_passes(F, w, h, passes, lit)
	local glow = lit and F.glow_hover or F.glow
	local frame = lit and F.frame_hover or F.frame
	local gradient = Color.terminal_background_gradient(F.gradient_alpha, true)
	local change = not lit and color_change or nil

	passes[#passes + 1] = {
		pass_type = "rect",
		style_id = "background",
		style = {
			size = { w, h },
			offset = { 0, 0, 1 },
			color = copy(F.background),
		},
	}
	passes[#passes + 1] = {
		pass_type = "texture",
		style_id = "gradient",
		value = "content/ui/materials/gradients/gradient_vertical",
		style = {
			size = { w, h },
			offset = { 0, 0, 2 },
			color = copy(gradient),
			default_color = gradient,
			hover_color = Color.terminal_background_gradient(F.gradient_hover_alpha, true),
		},
		change_function = change,
	}
	passes[#passes + 1] = {
		pass_type = "texture",
		style_id = "frame",
		value = "content/ui/materials/frames/frame_tile_2px",
		style = {
			scale_to_material = true,
			size = { w, h },
			offset = { 0, 0, 6 },
			color = copy(frame),
			default_color = copy(frame),
			hover_color = copy(F.frame_hover),
		},
		change_function = change,
	}
	passes[#passes + 1] = {
		pass_type = "texture",
		style_id = "corner",
		value = "content/ui/materials/frames/frame_corner_2px",
		style = {
			scale_to_material = true,
			size = { w, h },
			offset = { 0, 0, 7 },
			color = copy(F.frame_hover),
		},
	}
	passes[#passes + 1] = {
		pass_type = "texture",
		style_id = "glow",
		value = "content/ui/materials/frames/frame_glow_01",
		style = {
			scale_to_material = true,
			size = { w, h },
			size_addition = { F.glow_size, F.glow_size },
			offset = { -F.glow_size * 0.5, -F.glow_size * 0.5, 0 },
			color = copy(glow),
			default_color = copy(glow),
			hover_color = copy(F.glow_hover),
		},
		change_function = change,
	}

	return passes
end

local function filter_button_definition(L)
	local F = L.filters
	local passes = filter_frame_passes(F, F.w, F.h, {
		{
			content_id = "hotspot",
			pass_type = "hotspot",
			content = {
				on_hover_sound = "wwise/events/ui/play_ui_mouseover",
				on_pressed_sound = "wwise/events/ui/play_ui_click",
			},
		},
	})

	passes[#passes + 1] = filter_text(F, F.w, F.h)

	return UIWidget.create_definition(passes, "filters")
end

local function small_button_definition(L, w, h, font_size, font, node)
	local F = L.filters
	local passes = filter_frame_passes(F, w, h, {
		{
			content_id = "hotspot",
			pass_type = "hotspot",
			content = {
				on_hover_sound = "wwise/events/ui/play_ui_mouseover",
				on_pressed_sound = "wwise/events/ui/play_ui_click",
			},
		},
	})
	local label = filter_text(F, w, h, font_size, font, "center")

	label.style.size = { w - 8, h }
	label.style.offset = { 4, 0, 5 }
	passes[#passes + 1] = label

	return UIWidget.create_definition(passes, node)
end

local function tab_lit_change(content, style)
	style.color[1] = 255 * hotspot_progress(content.hotspot)
end

local function tab_art_passes(passes, TB, art, w, h, y, layer, change_function)
	local cut = TB.art_cut / TB.art_w
	local cap = math.floor(h * TB.art_cut / TB.art_h + 0.5)
	local pieces = {
		{ 0, cap, 0, cut },
		{ cap, w - cap * 2, cut, 1 - cut },
		{ w - cap, cap, 1 - cut, 1 },
	}

	for i = 1, #pieces do
		local piece = pieces[i]

		passes[#passes + 1] = {
			pass_type = "texture_uv",
			value = art,
			style = {
				scale_to_material = true,
				size = { piece[2], h },
				offset = { piece[1], y, layer },
				uvs = {
					{ piece[3], 0 },
					{ piece[4], 1 },
				},
				color = { change_function and 0 or 255, 255, 255, 255 },
			},
			change_function = change_function,
		}
	end
end

local function tab_button_definition(L, w)
	local TB = L.tabs
	local h = TB.h
	local cap = math.floor(h * TB.art_cut / TB.art_h + 0.5)
	local passes = {
		{
			content_id = "hotspot",
			pass_type = "hotspot",
			content = {
				on_hover_sound = "wwise/events/ui/play_ui_mouseover",
				on_pressed_sound = "wwise/events/ui/play_ui_click",
			},
			style = {
				size = { w, h },
			},
		},
	}

	tab_art_passes(passes, TB, TB.art, w, h, 0, 3)
	tab_art_passes(passes, TB, TB.art_lit, w, h, 1, 4, tab_lit_change)

	passes[#passes + 1] = {
		pass_type = "text",
		value_id = "text",
		style_id = "text",
		value = "",
		style = {
			font_size = TB.font_size,
			font_type = "mono_tide_medium",
			text_horizontal_alignment = "center",
			text_vertical_alignment = "center",
			drop_shadow = true,
			size = { w - cap * 2 - 16, h },
			offset = { cap + 8, 0, 5 },
			text_color = copy(TB.text_color),
		},
	}

	return UIWidget.create_definition(passes, "tabs")
end

local function filter_row_definition(L, w, node)
	local F = L.filters
	local size = { w or F.menu_w, F.row_h }

	return UIWidget.create_definition({
		{
			content_id = "hotspot",
			pass_type = "hotspot",
			style = {
				size = size,
			},
			content = {
				on_pressed_sound = "wwise/events/ui/play_ui_click",
			},
		},
		{
			pass_type = "rect",
			style = {
				size = size,
				offset = { 0, 0, 3 },
				color = { 0, 0, 0, 0 },
				default_color = { 0, 0, 0, 0 },
				hover_color = copy(F.row_hover),
				selected_color = copy(F.row_selected),
			},
			change_function = color_change,
		},
		filter_text(F, w or F.menu_w, F.row_h),
	}, node or "filters")
end

local function filter_menu_definition(L, w, node)
	local F = L.filters

	return UIWidget.create_definition(filter_frame_passes(F, w or F.menu_w, F.row_h, {
		{
			content_id = "hotspot",
			pass_type = "hotspot",
			style_id = "hotspot",
			style = {
				size = { w or F.menu_w, F.row_h },
			},
			content = {},
		},
	}, true), node or "filters")
end

local function set_menu_height(menu, height)
	local style = menu.style

	style.hotspot.size[2] = height
	style.glow.size[2] = height
	style.background.size[2] = height
	style.gradient.size[2] = height
	style.frame.size[2] = height
	style.corner.size[2] = height
end

local function colored_search_change(content)
	local text = content.display_text or ""

	if text ~= content.colored_from or content.search_terms ~= content.colored_terms then
		content.colored_from = text
		content.colored_terms = content.search_terms
		content.colored_text = mod.rec.search.colorize(text, content.search_terms)
	end
end

local function search_definition()
	local passes = table.clone(TextInputPassTemplates.terminal_input_field)
	local style

	for i = 1, #passes do
		if passes[i].style_id == "display_text" then
			style = table.clone(passes[i].style)
			passes[i].style.text_color[1] = 0
		end
	end

	passes[#passes + 1] = {
		pass_type = "text",
		style_id = "colored_text",
		value_id = "colored_text",
		value = "",
		style = style,
		change_function = colored_search_change,
	}

	return UIWidget.create_definition(passes, "search")
end

local function sidebar_text(id, x, y, w, h, size, font, color, extra)
	local style = {
		font_size = size,
		font_type = font,
		text_horizontal_alignment = "left",
		text_vertical_alignment = "top",
		text_color = copy(color),
		size = { w, h },
		offset = { x, y, 5 },
	}

	for k, v in pairs(extra or {}) do
		style[k] = v
	end

	return {
		pass_type = "text",
		style_id = id,
		value_id = id,
		value = "",
		style = style,
	}
end

local SQUAD_ROWS = 4
local WHITE = { 255, 255, 255, 255 }

local function own_hotspot_progress(content, style)
	local hotspot = content[style.hotspot_id]

	return hotspot and not hotspot.disabled and (hotspot.anim_hover_progress or 0) or 0
end

local function row_text_change(content, style)
	ColorUtilities.color_lerp(style.default_color, style.hover_color, own_hotspot_progress(content, style), style.text_color)
end

local function row_glow_change(content, style)
	style.color[1] = style.max_alpha * own_hotspot_progress(content, style)
end

local MATCH_STAT_ROWS = {
	{ "kills", "elites", "specials" },
	{ "bosses", "downs", "deaths" },
}

local function with_match_stats(passes, S, inner)
	local rows = MATCH_STAT_ROWS

	for r = 1, #rows do
		local row = rows[r]
		local y = S.stats_y + 28 + (r - 1) * (S.stat_h + S.stat_gap)
		local cell = inner / #row

		passes[#passes + 1] = {
			pass_type = "rect",
			style = {
				color = copy(S.tile_color),
				size = { inner, S.stat_h },
				offset = { 20, y, 4 },
			},
			visibility_function = function(content)
				return content.has_stats
			end,
		}

		for i = 1, #row do
			local x = 20 + (i - 1) * cell
			local id = r .. "_" .. i

			passes[#passes + 1] = sidebar_text("match_label_" .. id, x, y + 4, cell, S.stat_label_size + 6, S.stat_label_size, "proxima_nova_bold", S.text_color, {
				text_horizontal_alignment = "center",
			})
			passes[#passes + 1] = sidebar_text("match_value_" .. id, x, y + S.stat_label_size + 8, cell, S.stat_value_size + 6, S.stat_value_size, "proxima_nova_bold", S.header_color, {
				text_horizontal_alignment = "center",
			})
		end
	end

	return passes
end

local function with_squad_rows(passes, S, inner, frame)
	local row_h = S.squad_row_h
	local button_w, button_h = S.squad_button_w, S.squad_button_h
	local button_x = 20 + inner - 8 - button_w
	local name_w = button_x - 16 - 20
	local rows_y = S.squad_y + 28
	local rows_h = SQUAD_ROWS * row_h + (SQUAD_ROWS - 1) * S.squad_gap

	passes[#passes + 1] = {
		pass_type = "hotspot",
		content_id = "squad_area",
		content = {},
		style = {
			size = { inner, rows_h },
			offset = { 20, rows_y, 2 },
		},
	}
	passes[#passes + 1] = {
		pass_type = "rect",
		style_id = "squad_track",
		style = {
			color = { 60, 255, 255, 255 },
			size = { 4, rows_h },
			offset = { 20 + inner + 6, rows_y, 3 },
		},
		visibility_function = function(content)
			return content.squad_more
		end,
	}
	passes[#passes + 1] = {
		pass_type = "rect",
		style_id = "squad_thumb",
		style = {
			color = copy(S.header_color),
			size = { 4, rows_h },
			offset = { 20 + inner + 6, rows_y, 4 },
		},
		visibility_function = function(content)
			return content.squad_more
		end,
	}

	for i = 1, SQUAD_ROWS do
		local y = S.squad_y + 28 + (i - 1) * (row_h + S.squad_gap)
		local button_y = y + (row_h - button_h) * 0.5
		local details_id = "squad_details_hotspot_" .. i
		local text_id = "squad_" .. i

		passes[#passes + 1] = sidebar_text("squad_left_" .. i, 20, y + row_h + S.squad_gap - 28, inner, 24, 18, "mono_tide_medium", S.header_color)
		passes[#passes + 1] = {
			pass_type = "rect",
			style_id = "squad_tile_" .. i,
			style = {
				color = copy(S.tile_color),
				size = { inner, row_h },
				offset = { 20, y, 3 },
			},
			visibility_function = function(content)
				return not content[details_id].disabled
			end,
		}
		passes[#passes + 1] = {
			pass_type = "rect",
			style_id = "squad_glow_" .. i,
			style = {
				hotspot_id = details_id,
				max_alpha = 28,
				color = { 0, 255, 255, 255 },
				size = { inner, row_h },
				offset = { 20, y, 4 },
			},
			change_function = row_glow_change,
		}
		passes[#passes + 1] = {
			pass_type = "text",
			style_id = text_id,
			value_id = text_id,
			value = "",
			style = {
				hotspot_id = details_id,
				font_size = S.squad_size,
				font_type = "proxima_nova_bold",
				text_horizontal_alignment = "left",
				text_vertical_alignment = "center",
				text_color = copy(S.text_color),
				default_color = copy(S.text_color),
				hover_color = copy(WHITE),
				size = { name_w - 12, row_h },
				offset = { 32, y, 6 },
			},
			change_function = row_text_change,
		}
		passes[#passes + 1] = {
			pass_type = "hotspot",
			content_id = details_id,
			style = {
				size = { button_w, button_h },
				offset = { button_x, button_y, 7 },
				on_hover_sound = "wwise/events/ui/play_ui_mouseover",
				on_pressed_sound = "wwise/events/ui/play_ui_click",
			},
			content = {
				disabled = true,
			},
		}
		passes[#passes + 1] = {
			pass_type = "texture",
			style_id = "squad_details_frame_" .. i,
			value = "content/ui/materials/frames/frame_tile_2px",
			style = {
				hotspot_id = details_id,
				scale_to_material = true,
				size = { button_w, button_h },
				offset = { button_x, button_y, 5 },
				color = copy(frame),
				default_color = copy(frame),
				hover_color = copy(WHITE),
			},
			change_function = function(content, style)
				ColorUtilities.color_lerp(style.default_color, style.hover_color, own_hotspot_progress(content, style), style.color)
			end,
			visibility_function = function(content)
				return not content[details_id].disabled
			end,
		}
		passes[#passes + 1] = {
			pass_type = "text",
			style_id = "squad_details_" .. i,
			value_id = "squad_details_" .. i,
			value = "",
			style = {
				hotspot_id = details_id,
				font_size = S.squad_button_size,
				font_type = "proxima_nova_bold",
				text_horizontal_alignment = "center",
				text_vertical_alignment = "center",
				text_color = copy(S.header_color),
				default_color = copy(S.header_color),
				hover_color = copy(WHITE),
				size = { button_w - 12, button_h },
				offset = { button_x + 6, button_y, 6 },
			},
			change_function = row_text_change,
			visibility_function = function(content)
				return not content[details_id].disabled
			end,
		}
	end

	return passes
end

local function card_label(id, x, y, w, h, size, font, color, extra)
	local pass = sidebar_text(id, x, y, w, h, size, font, color, extra)

	pass.style.offset[3] = 6

	return pass
end

local function player_card_passes(L)
	local S = L.sidebar
	local CL = mod.rec.card.L
	local CARD = mod.rec.card
	local pad = CL.pad
	local inner = S.w - pad * 2
	local portrait_x = pad + CL.insignia_w + 8
	local text_x = portrait_x + CL.portrait_w + 16
	local text_w = S.w - pad - text_x
	local passes = {
		{
			pass_type = "rect",
			style = {
				color = copy(S.background),
				offset = { 0, 0, 0 },
			},
		},
		{
			pass_type = "texture",
			value = "content/ui/materials/frames/frame_tile_2px",
			style = {
				scale_to_material = true,
				offset = { 0, 0, 2 },
				color = copy(L.card.frame),
			},
		},
		{
			pass_type = "texture",
			value = "content/ui/materials/frames/frame_corner_2px",
			style = {
				scale_to_material = true,
				offset = { 0, 0, 3 },
				color = copy(L.card.corner),
			},
		},
		{
			pass_type = "hotspot",
			content_id = "back_hotspot",
			style = {
				size = { CL.back_w, CL.back_h },
				offset = { pad, CL.back_y, 7 },
				on_hover_sound = "wwise/events/ui/play_ui_mouseover",
				on_pressed_sound = "wwise/events/ui/play_ui_click",
			},
			content = {},
		},
		{
			pass_type = "texture",
			style_id = "back_frame",
			value = "content/ui/materials/frames/frame_tile_2px",
			style = {
				hotspot_id = "back_hotspot",
				scale_to_material = true,
				size = { CL.back_w, CL.back_h },
				offset = { pad, CL.back_y, 5 },
				color = copy(L.card.frame),
				default_color = copy(L.card.frame),
				hover_color = copy(WHITE),
			},
			change_function = function(content, style)
				ColorUtilities.color_lerp(style.default_color, style.hover_color, own_hotspot_progress(content, style), style.color)
			end,
		},
		{
			pass_type = "text",
			style_id = "back",
			value_id = "back",
			value = "",
			style = {
				hotspot_id = "back_hotspot",
				font_size = 18,
				font_type = "proxima_nova_bold",
				text_horizontal_alignment = "center",
				text_vertical_alignment = "center",
				text_color = copy(S.header_color),
				default_color = copy(S.header_color),
				hover_color = copy(WHITE),
				size = { CL.back_w, CL.back_h },
				offset = { pad, CL.back_y, 6 },
			},
			change_function = row_text_change,
		},
		{
			pass_type = "hotspot",
			content_id = "build_hotspot",
			style = {
				size = { CL.build_w, CL.back_h },
				offset = { S.w - pad - CL.build_w, CL.back_y, 7 },
				on_hover_sound = "wwise/events/ui/play_ui_mouseover",
				on_pressed_sound = "wwise/events/ui/play_ui_click",
			},
			content = {
				disabled = true,
			},
		},
		{
			pass_type = "texture",
			style_id = "build_frame",
			value = "content/ui/materials/frames/frame_tile_2px",
			style = {
				hotspot_id = "build_hotspot",
				scale_to_material = true,
				size = { CL.build_w, CL.back_h },
				offset = { S.w - pad - CL.build_w, CL.back_y, 5 },
				color = copy(L.card.frame),
				default_color = copy(L.card.frame),
				hover_color = copy(WHITE),
			},
			change_function = function(content, style)
				ColorUtilities.color_lerp(style.default_color, style.hover_color, own_hotspot_progress(content, style), style.color)
			end,
			visibility_function = function(content)
				return not content.build_hotspot.disabled
			end,
		},
		{
			pass_type = "text",
			style_id = "build",
			value_id = "build",
			value = "",
			style = {
				hotspot_id = "build_hotspot",
				font_size = 18,
				font_type = "proxima_nova_bold",
				text_horizontal_alignment = "center",
				text_vertical_alignment = "center",
				text_color = copy(S.header_color),
				default_color = copy(S.header_color),
				hover_color = copy(WHITE),
				size = { CL.build_w, CL.back_h },
				offset = { S.w - pad - CL.build_w, CL.back_y, 6 },
			},
			change_function = row_text_change,
			visibility_function = function(content)
				return not content.build_hotspot.disabled
			end,
		},
		{
			pass_type = "texture",
			style_id = "insignia",
			value = "content/ui/materials/base/ui_default_base",
			style = {
				size = { CL.insignia_w, CL.portrait_h },
				offset = { pad, CL.top_y, 5 },
				material_values = {
					texture_map = CARD.DEFAULT_INSIGNIA,
				},
			},
			visibility_function = function(content, style)
				local texture = style.material_values.texture_map

				return content.has_insignia and (texture ~= CARD.DEFAULT_INSIGNIA or picture_ready("texture", texture))
			end,
		},
		{
			pass_type = "texture",
			style_id = "portrait",
			value_id = "portrait",
			value = CARD.PORTRAIT_MATERIAL,
			style = {
				size = { CL.portrait_w, CL.portrait_h },
				offset = { portrait_x, CL.top_y, 5 },
				material_values = {
					use_placeholder_texture = 1,
					portrait_frame_texture = CARD.DEFAULT_FRAME,
				},
			},
			visibility_function = function(content)
				return content.has_build and (content.portrait ~= CARD.PORTRAIT_MATERIAL or picture_ready("material", CARD.PORTRAIT_MATERIAL) and picture_ready("texture", CARD.DEFAULT_FRAME))
			end,
		},
		card_label("name", text_x, CL.top_y + 2, text_w, CL.name_h, CL.name_size, "proxima_nova_bold", S.header_color, {
			line_spacing = 1.05,
			fit_wrap = true,
		}),
		card_label("title", text_x, CL.top_y + CL.name_h + 6, text_w, CL.title_size + 8, CL.title_size, "proxima_nova_bold", S.header_color),
		card_label("class", text_x, CL.top_y + CL.name_h + CL.title_size + 18, text_w, CL.class_size + 8, CL.class_size, "proxima_nova_bold", S.text_color),
		card_label("stats_note", pad, CL.stats_y, inner, CARD.stats_bottom() - CL.stats_y, CL.stat_label_size, "proxima_nova_bold", S.text_color, {
			text_horizontal_alignment = "center",
			text_vertical_alignment = "center",
			fit_wrap = true,
		}),
	}

	for r = 1, #CARD.STAT_ROWS do
		local row = CARD.STAT_ROWS[r]
		local row_y = CARD.stats_row_y(r)
		local stat_cell = inner / #row

		passes[#passes + 1] = {
			pass_type = "rect",
			style = {
				color = { 90, 30, 40, 30 },
				size = { inner, CL.stats_h },
				offset = { pad, row_y, 4 },
			},
			visibility_function = function(content)
				return content.has_build
			end,
		}

		for i = 1, #row do
			local x = pad + (i - 1) * stat_cell
			local id = r .. "_" .. i

			passes[#passes + 1] = card_label("stat_label_" .. id, x, row_y + 5, stat_cell, CL.stat_label_size + 6, CL.stat_label_size, "proxima_nova_bold", S.text_color, {
				text_horizontal_alignment = "center",
			})
			passes[#passes + 1] = card_label("stat_value_" .. id, x, row_y + CL.stat_label_size + 9, stat_cell, CL.stat_value_size + 6, CL.stat_value_size, "proxima_nova_bold", S.header_color, {
				text_horizontal_alignment = "center",
			})
		end
	end

	for w = 1, #CARD.SLOTS do
		local y = CL.weapons_y + (w - 1) * (CL.weapon_h + CL.weapon_gap)
		local icon_y = y + (CL.weapon_h - CL.icon_h) * 0.5
		local right_x = CARD.weapon_text_x()
		local right_w = S.w - pad - right_x
		local text_y = y + CARD.weapon_text_top()
		local ready_id = "weapon_ready_" .. w
		local name_id = "weapon_name_" .. w

		passes[#passes + 1] = {
			pass_type = "rect",
			style = {
				color = { 90, 30, 40, 30 },
				size = { CL.icon_w, CL.icon_h },
				offset = { pad, icon_y, 4 },
			},
			visibility_function = function(content)
				return content[name_id] ~= ""
			end,
		}
		passes[#passes + 1] = {
			pass_type = "texture",
			style_id = "weapon_icon_" .. w,
			value_id = "weapon_icon_" .. w,
			value = "",
			style = {
				size = { CL.icon_w, CL.icon_h },
				offset = { pad, icon_y, 5 },
				color = copy(CL.icon_color),
			},
			visibility_function = function(content)
				return content[ready_id]
			end,
		}
		passes[#passes + 1] = card_label(name_id, right_x, text_y, right_w, CL.weapon_name_h, CL.weapon_name_size, "proxima_nova_bold", S.header_color, {
			text_vertical_alignment = "center",
		})

		for b = 1, CARD.MAX_BLESSINGS do
			passes[#passes + 1] = card_label("bless_" .. w .. "_" .. b, right_x, text_y + CL.weapon_name_h + (b - 1) * CL.blessing_h, right_w, CL.blessing_h, CL.blessing_text_size, "proxima_nova_bold", S.text_color, {
				text_vertical_alignment = "center",
			})
		end
	end

	local curio_text_x = pad + 10 + CL.curio_icon + 8

	for c = 1, #CARD.CURIO_SLOTS do
		local y = CL.curios_y + (c - 1) * CL.curio_h
		local curio_id = "curio_" .. c
		local hotspot_id = "curio_hotspot_" .. c
		local icon_ready_id = "curio_icon_ready_" .. c

		passes[#passes + 1] = {
			pass_type = "hotspot",
			content_id = hotspot_id,
			style = {
				size = { inner, CL.curio_h - 2 },
				offset = { pad, y, 7 },
			},
			content = {},
			visibility_function = function(content)
				return content[curio_id] ~= ""
			end,
		}
		passes[#passes + 1] = {
			pass_type = "rect",
			style = {
				hotspot_id = hotspot_id,
				color = { 90, 30, 40, 30 },
				default_color = { 90, 30, 40, 30 },
				hover_color = { 160, 60, 75, 55 },
				size = { inner, CL.curio_h - 2 },
				offset = { pad, y, 4 },
			},
			change_function = function(content, style)
				ColorUtilities.color_lerp(style.default_color, style.hover_color, own_hotspot_progress(content, style), style.color)
			end,
			visibility_function = function(content)
				return content[curio_id] ~= ""
			end,
		}
		passes[#passes + 1] = {
			pass_type = "texture",
			style_id = "curio_icon_" .. c,
			value_id = "curio_icon_" .. c,
			value = "",
			style = {
				size = { CL.curio_icon, CL.curio_icon },
				offset = { pad + 10, y + (CL.curio_h - 2 - CL.curio_icon) * 0.5, 5 },
				color = copy(CL.icon_color),
			},
			visibility_function = function(content)
				return content[icon_ready_id] and content[curio_id] ~= ""
			end,
		}
		passes[#passes + 1] = card_label(curio_id, curio_text_x, y, S.w - pad - 10 - curio_text_x, CL.curio_h - 2, CL.curio_text_size, "proxima_nova_bold", S.text_color, {
			text_vertical_alignment = "center",
		})
	end

	local tip_y = CL.curios_y + #CARD.CURIO_SLOTS * CL.curio_h + 2
	local tip_h = CARD.CURIO_LINES * CL.tip_line_h + CL.tip_pad * 2

	passes[#passes + 1] = {
		pass_type = "rect",
		style = {
			color = { 245, 12, 16, 12 },
			size = { inner, tip_h },
			offset = { pad, tip_y, 20 },
		},
		visibility_function = function(content)
			return (content.curio_tip or 0) > 0
		end,
	}
	passes[#passes + 1] = {
		pass_type = "texture",
		value = "content/ui/materials/frames/frame_tile_2px",
		style = {
			scale_to_material = true,
			size = { inner, tip_h },
			offset = { pad, tip_y, 21 },
			color = copy(L.card.frame),
		},
		visibility_function = function(content)
			return (content.curio_tip or 0) > 0
		end,
	}

	for k = 1, CARD.CURIO_LINES do
		local line_y = tip_y + CL.tip_pad + (k - 1) * CL.tip_line_h
		local text_id = "curio_tip_" .. k
		local ready_id = "curio_tip_ready_" .. k

		passes[#passes + 1] = {
			pass_type = "texture",
			style_id = "curio_tip_icon_" .. k,
			value_id = "curio_tip_icon_" .. k,
			value = "",
			style = {
				size = { CL.curio_icon, CL.curio_icon },
				offset = { pad + 10, line_y + (CL.tip_line_h - CL.curio_icon) * 0.5, 22 },
				color = copy(CL.icon_color),
			},
			visibility_function = function(content)
				return (content.curio_tip or 0) > 0 and content[ready_id] and content[text_id] ~= ""
			end,
		}

		local tip_text = card_label(text_id, curio_text_x, line_y, S.w - pad - 10 - curio_text_x, CL.tip_line_h, CL.tip_text_size, "proxima_nova_bold", S.text_color, {
			text_vertical_alignment = "center",
		})

		tip_text.style.offset[3] = 22
		tip_text.visibility_function = function(content)
			return (content.curio_tip or 0) > 0
		end
		passes[#passes + 1] = tip_text
	end

	local cell = inner / #CARD.TALENT_TYPES

	for t = 1, #CARD.TALENT_TYPES do
		local cx = pad + (t - 1) * cell
		local text_id = "talent_" .. t

		passes[#passes + 1] = {
			pass_type = "texture",
			style_id = "talent_icon_" .. t,
			value = "content/ui/materials/frames/talents/talent_icon_container",
			style = {
				size = { CL.talent_size, CL.talent_size },
				offset = { cx + (cell - CL.talent_size) * 0.5, CL.talents_y, 5 },
				material_values = {
					intensity = 0,
					saturation = 1,
				},
			},
			visibility_function = function(content)
				return content[text_id] ~= "" and content.talents_ready
			end,
		}
		passes[#passes + 1] = card_label(text_id, cx + 2, CL.talents_y + CL.talent_size + 6, cell - 4, CL.talent_text_h, CL.talent_text_size, "proxima_nova_bold", S.text_color, {
			text_horizontal_alignment = "center",
			line_spacing = 1.05,
			fit_wrap = true,
		})
	end

	return passes
end

local function build_definitions(L)
	local B, T, S = L.backdrop, L.title, L.sidebar
	local F = L.filters
	local inner = S.w - 40
	local search_x = F.x + FILTER_COUNT * (F.w + F.gap)
	local search_w = math.max(120, L.list.x + L.list.w - search_x)

	local scenegraph_definition = {
		screen = UIWorkspaceSettings.screen,
		canvas = {
			horizontal_alignment = "center",
			parent = "screen",
			vertical_alignment = "center",
			size = { 1920, 1080 },
			position = { 0, 0, 0 },
		},
		title = {
			horizontal_alignment = "left",
			parent = "canvas",
			vertical_alignment = "top",
			size = { T.w, T.h },
			position = { T.x, T.y, 10 },
		},
		tabs = {
			horizontal_alignment = "left",
			parent = "canvas",
			vertical_alignment = "top",
			size = { L.list.w, L.tabs.h },
			position = { L.list.x, L.tabs.y, 200 },
		},
		folder = {
			horizontal_alignment = "left",
			parent = "canvas",
			vertical_alignment = "top",
			size = { L.folder.w, L.folder.h },
			position = { T.x + T.w - L.folder.w, F.y + F.h + 4, 200 },
		},
		grid = {
			horizontal_alignment = "left",
			parent = "canvas",
			vertical_alignment = "top",
			size = { L.list.w, L.list.h },
			position = { L.list.x, L.list.y, 10 },
		},
		filters = {
			horizontal_alignment = "left",
			parent = "canvas",
			vertical_alignment = "top",
			size = { L.filters.w, L.filters.h },
			position = { L.filters.x, L.filters.y, 200 },
		},
		search = {
			horizontal_alignment = "left",
			parent = "canvas",
			vertical_alignment = "top",
			size = { search_w, F.h },
			position = { search_x, F.y, 200 },
		},
		sidebar = {
			horizontal_alignment = "right",
			parent = "canvas",
			vertical_alignment = "top",
			size = { S.w, S.h },
			position = { -S.right, S.y, 10 },
		},
		player_card = {
			horizontal_alignment = "right",
			parent = "canvas",
			vertical_alignment = "top",
			size = { S.w, S.h },
			position = { -S.right, S.y, 60 },
		},
		play_button = {
			horizontal_alignment = "center",
			parent = "sidebar",
			vertical_alignment = "bottom",
			size = { S.play_w, S.play_h },
			position = { 0, S.play_y, 100 },
		},
	}

	local widget_definitions = {
		screen_frame = UIWidget.create_definition({
			{
				pass_type = "texture",
				value = "content/ui/materials/mission_board/mission_board_screen_frame",
				style = {
					color = { 255, 255, 255, 255 },
					offset = { 0, 0, -50 },
					scale_to_material = true,
				},
			},
			{
				pass_type = "rect",
				style = {
					color = { 145, 0, 0, 0 },
					horizontal_alignment = "right",
					offset = { 2500, 0, -1 },
					size = { 2500, 1080 },
					vertical_alignment = "center",
				},
			},
			{
				pass_type = "rect",
				style = {
					color = { 145, 0, 0, 0 },
					horizontal_alignment = "left",
					offset = { -2500, 0, -1 },
					size = { 2500, 1080 },
					vertical_alignment = "center",
				},
			},
			{
				pass_type = "texture",
				value = "content/ui/materials/mission_board/mission_board_screen_frame_top",
				style = {
					color = { 255, 255, 255, 255 },
					horizontal_alignment = "center",
					offset = { 0, -2500, -1 },
					size = { 1920, 2500 },
					vertical_alignment = "top",
				},
			},
			{
				pass_type = "texture",
				value = "content/ui/materials/mission_board/mission_board_screen_frame_bottom",
				style = {
					color = { 255, 255, 255, 255 },
					horizontal_alignment = "center",
					offset = { 0, 2500, -1 },
					size = { 1920, 2500 },
					vertical_alignment = "bottom",
				},
			},
			{
				pass_type = "rect",
				style = {
					color = copy(B.color),
					size = { B.w, B.h },
					offset = { B.x, B.y, -2 },
				},
			},
		}, "canvas"),
		title = UIWidget.create_definition({
			{
				pass_type = "text",
				value_id = "text",
				value = T.text,
				style = {
					font_size = T.font_size,
					font_type = "mono_tide_medium",
					text_horizontal_alignment = "left",
					text_vertical_alignment = "center",
					text_color = copy(T.color),
					size = { T.w, T.h },
					offset = { 0, 0, 1 },
				},
			},
			{
				pass_type = "text",
				value_id = "count",
				value = "",
				style = {
					font_size = T.count_font_size,
					font_type = "mono_tide_medium",
					text_horizontal_alignment = "right",
					text_vertical_alignment = "top",
					text_color = copy(T.count_color),
					size = { T.w - L.folder.w - L.folder.gap, T.h },
					offset = { 0, F.y + F.h - T.y + 4, 1 },
				},
			},
		}, "title"),
		sidebar = UIWidget.create_definition(with_match_stats(with_squad_rows({
			{
				pass_type = "rect",
				style = {
					color = copy(S.background),
					offset = { 0, 0, 0 },
				},
			},
			{
				pass_type = "texture",
				value = "content/ui/materials/frames/frame_tile_2px",
				style = {
					scale_to_material = true,
					offset = { 0, 0, 2 },
					color = copy(L.card.frame),
				},
			},
			{
				pass_type = "texture",
				value = "content/ui/materials/frames/frame_corner_2px",
				style = {
					scale_to_material = true,
					offset = { 0, 0, 3 },
					color = copy(L.card.corner),
				},
			},
			{
				pass_type = "texture",
				style_id = "map",
				value = MAP_MATERIAL,
				style = {
					horizontal_alignment = "center",
					size = { S.w - 20, S.map_h },
					offset = { 0, 10, 4 },
					material_values = {
						texture_map = "content/ui/textures/missions/quickplay",
					},
				},
				visibility_function = function(content)
					return content.has_map and picture_ready("texture", content.map_texture)
				end,
			},
			sidebar_text("title", 20, S.title_y, inner, S.title_size + 8, S.title_size, "mono_tide_medium", S.header_color),
			sidebar_text("zone", 20, S.zone_y, inner, S.zone_size * 2 + 8, S.zone_size, "mono_tide_medium", S.text_color, {
				fit_wrap = true,
			}),
			sidebar_text("details", 20, S.details_y, inner, S.stats_y - S.details_y - 6, S.details_size, "proxima_nova_bold", S.text_color, {
				line_spacing = 1.15,
				fit_wrap = true,
			}),
			sidebar_text("stats_header", 20, S.stats_y, inner, 24, 18, "mono_tide_medium", S.header_color),
			sidebar_text("stats", 20, S.stats_y + 28, inner, S.stat_h * 2 + S.stat_gap, S.stats_size, "proxima_nova_bold", S.text_color, {
				text_horizontal_alignment = "center",
				text_vertical_alignment = "center",
			}),
			sidebar_text("squad_header", 20, S.squad_y, inner, 24, 18, "mono_tide_medium", S.header_color),
		}, S, inner, L.card.frame), S, inner), "sidebar"),
		player_card = UIWidget.create_definition(player_card_passes(L), "player_card"),
		play_button = UIWidget.create_definition({
			{
				pass_type = "hotspot",
				style_id = "hotspot",
				content_id = "hotspot",
				style = {
					horizontal_alignment = "center",
					vertical_alignment = "center",
					size = { 268, 40 },
					offset = { 0, 0, 2 },
					on_hover_sound = "wwise/events/ui/play_ui_mouseover",
					on_pressed_sound = "wwise/events/ui/play_ui_click",
				},
				content = {},
			},
			{
				pass_type = "texture",
				value = "content/ui/materials/buttons/mb_play_button",
				style = {
					scale_to_material = true,
					offset = { 0, 0, 3 },
					color = { 255, 255, 255, 255 },
				},
				visibility_function = function(content)
					return not content.hotspot.disabled
				end,
			},
			{
				pass_type = "texture",
				value = "content/ui/materials/buttons/mb_play_button_selected",
				style = {
					horizontal_alignment = "center",
					vertical_alignment = "center",
					scale_to_material = true,
					offset = { 0, 1, 4 },
					color = { 0, 255, 255, 255 },
				},
				change_function = function(content, style)
					style.color[1] = 255 * math.max(content.hotspot.anim_hover_progress or 0, content.hotspot.anim_focus_progress or 0)
				end,
				visibility_function = function(content)
					return not content.hotspot.disabled
				end,
			},
			{
				pass_type = "texture",
				value = "content/ui/materials/buttons/mb_play_button_disabled",
				style = {
					scale_to_material = true,
					offset = { 0, 0, 3 },
					color = { 255, 255, 255, 255 },
				},
				visibility_function = function(content)
					return content.hotspot.disabled
				end,
			},
			{
				pass_type = "text",
				value_id = "text",
				style_id = "text",
				value = "",
				style = {
					font_size = 28,
					font_type = "mono_tide_medium",
					horizontal_alignment = "center",
					vertical_alignment = "center",
					text_horizontal_alignment = "center",
					text_vertical_alignment = "center",
					drop_shadow = true,
					text_color = { 255, 144, 238, 144 },
					size = { 268, 40 },
					offset = { 0, 0, 5 },
				},
				change_function = function(content, style)
					local c = style.text_color

					if content.hotspot.disabled then
						c[2], c[3], c[4] = 60, 60, 60
					else
						c[2], c[3], c[4] = 144, 238, 144
					end
				end,
			},
		}, "play_button"),
	}

	return {
		scenegraph_definition = scenegraph_definition,
		widget_definitions = widget_definitions,
		blueprints = build_blueprints(L),
		legend_inputs = {
			{
				display_name = "loc_settings_menu_close_menu",
				input_action = "back",
				on_pressed_callback = "_on_back_pressed",
				alignment = "left_alignment",
			},
			{
				display_name = "replays_browser_delete",
				input_action = "hotkey_item_discard_pressed",
				on_pressed_callback = "_cb_delete_pressed",
				alignment = "right_alignment",
				visibility_function = function(parent, id)
					if not parent:_can_delete() then
						return false
					end

					parent._input_legend_element:set_display_name(id, mod.rec.browser.tab == "clips" and "replays_browser_delete_clip" or "replays_browser_delete")

					return true
				end,
			},
			{
				display_name = "replays_browser_rename",
				input_action = "hotkey_item_customize",
				on_pressed_callback = "_cb_rename_pressed",
				alignment = "right_alignment",
				visibility_function = function(parent, id)
					if not parent:_can_pin() then
						return false
					end

					parent._input_legend_element:set_display_name(id, mod.rec.browser.tab == "clips" and "replays_browser_rename_clip" or "replays_browser_rename")

					return true
				end,
			},
			{
				display_name = "replays_browser_pin",
				input_action = "hotkey_item_favorite",
				on_pressed_callback = "_cb_pin_pressed",
				alignment = "right_alignment",
				visibility_function = function(parent, id)
					if not parent:_can_pin() then
						return false
					end

					local suffix = mod.rec.browser.tab == "clips" and "_clip" or ""
					local name = (parent:_selected_pinned() and "replays_browser_unpin" or "replays_browser_pin") .. suffix

					parent._input_legend_element:set_display_name(id, name)

					return true
				end,
			},
		},
	}
end

local PIN_GLYPH = "\238\129\134"
local PIN_COLOR = Color.terminal_text_header(255, true)

local MOUSE_ACTIONS = {
	cursor = true,
	mouse_move = true,
	scroll_axis = true,
	scroll_up_continuous = true,
	scroll_down_continuous = true,
	scroll_left_continuous = true,
	scroll_right_continuous = true,
	left_pressed = true,
	left_released = true,
	left_hold = true,
	right_pressed = true,
	right_released = true,
	right_hold = true,
	middle_pressed = true,
	middle_released = true,
	middle_hold = true,
}

local MouseOnlyInput = {}

MouseOnlyInput.__index = MouseOnlyInput

function MouseOnlyInput:get(action_name)
	if MOUSE_ACTIONS[action_name] then
		return self._parent:get(action_name)
	end

	return self._parent:get_default(action_name)
end

MouseOnlyInput.get_with_filters = MouseOnlyInput.get

function MouseOnlyInput:get_default(action_name)
	return self._parent:get_default(action_name)
end

function MouseOnlyInput:has(action_name)
	return self._parent:has(action_name)
end

function MouseOnlyInput:get_keys_from_alias(action_name)
	return self._parent:get_keys_from_alias(action_name)
end

function MouseOnlyInput:is_null_service()
	return false
end

function MouseOnlyInput:null_service()
	return self._parent:null_service()
end

local ReplaysBrowserView = class("ReplaysBrowserView", "BaseView")

ReplaysBrowserView.init = function(self, settings, context)
	self._selected_file = nil
	self._grid = nil
	self._rebuild_wait = 0
	self._cards = {}

	local browser = mod.rec.browser

	browser.poll_layout(0)

	self._layout_version = browser.layout_state.version

	ReplaysBrowserView.super.init(self, build_definitions(browser.layout()), settings, context)

	self._pass_draw = false
end

ReplaysBrowserView.browser = function(self)
	return mod.rec.browser
end

ReplaysBrowserView.on_enter = function(self)
	ReplaysBrowserView.super.on_enter(self)

	self:_register_event("event_register_camera", "event_register_camera")

	self._world_spawner = UIWorldSpawner:new("replays_browser", 1, "ui", self.view_name)
	self._world_spawner:spawn_level(LEVEL)

	self:_setup_input_legend()
	self:_setup_widgets()

	local browser = self:browser()

	browser.refresh(browser.tab_dir(mod.settings and mod.settings.dir))
	browser.write_catalog()

	self:_present()
end

ReplaysBrowserView.event_register_camera = function(self, camera_unit)
	self:_unregister_event("event_register_camera")

	if self._world_spawner then
		self._world_spawner:create_viewport(camera_unit, "replays_browser_viewport", "default", 1, SHADING)
		self._world_spawner:set_listener("replays_browser_viewport")
	end
end

ReplaysBrowserView._setup_input_legend = function(self)
	mod:add_global_localize_strings({
		replays_browser_delete = {
			en = mod:localize("browser_delete"),
		},
		replays_browser_delete_clip = {
			en = mod:localize("browser_delete_clip"),
		},
		replays_browser_pin = {
			en = mod:localize("browser_pin"),
		},
		replays_browser_unpin = {
			en = mod:localize("browser_unpin"),
		},
		replays_browser_rename = {
			en = mod:localize("browser_rename"),
		},
		replays_browser_pin_clip = {
			en = mod:localize("browser_pin_clip"),
		},
		replays_browser_unpin_clip = {
			en = mod:localize("browser_unpin_clip"),
		},
		replays_browser_rename_clip = {
			en = mod:localize("browser_rename_clip"),
		},
	})

	self._input_legend_element = self:_add_element(ViewElementInputLegend, "input_legend", 100)

	local legend_inputs = self._definitions.legend_inputs

	for i = 1, #legend_inputs do
		local legend_input = legend_inputs[i]
		local on_pressed_callback = legend_input.on_pressed_callback and callback(self, legend_input.on_pressed_callback)

		self._input_legend_element:add_entry(legend_input.display_name, legend_input.input_action, legend_input.visibility_function, on_pressed_callback, legend_input.alignment)
	end
end

ReplaysBrowserView._setup_widgets = function(self)
	local widgets = self._widgets_by_name

	widgets.sidebar.content.squad_header = mod:localize("browser_squad")
	widgets.sidebar.content.stats_header = mod:localize("browser_stats")
	widgets.play_button.content.text = mod:localize("browser_play")
	widgets.play_button.content.hotspot.pressed_callback = callback(self, "_cb_play_pressed")
	widgets.player_card.content.visible = false
	widgets.player_card.content.back_hotspot.pressed_callback = callback(self, "_close_player_card")
	widgets.player_card.content.build_hotspot.pressed_callback = callback(self, "_cb_full_build")

	for i = 1, SQUAD_ROWS do
		widgets.sidebar.content["squad_details_hotspot_" .. i].pressed_callback = callback(self, "_cb_squad_pressed", i)
	end

	self._squad_scroll = 0

	self:_setup_filters()
	self:_setup_grid()
end

ReplaysBrowserView._setup_filters = function(self)
	local browser = self:browser()
	local L = browser.layout()
	local F = L.filters
	local kinds = browser.FILTER_KINDS
	local buttons, rows = {}, {}

	self:_setup_filter_renderer(F.world_layer)

	local button_definition = filter_button_definition(L)
	local row_definition = filter_row_definition(L)

	for i = 1, #kinds do
		local widget = UIWidget.init("filter_button_" .. i, button_definition)

		widget.offset = { (i - 1) * (F.w + F.gap), 0, 0 }
		widget.content.hotspot.pressed_callback = callback(self, "_cb_filter_pressed", kinds[i])
		buttons[i] = widget
	end

	local sort_button = UIWidget.init("sort_button", button_definition)

	sort_button.offset = { #kinds * (F.w + F.gap), 0, 0 }
	sort_button.content.hotspot.pressed_callback = callback(self, "_cb_filter_pressed", "sort")
	buttons[#kinds + 1] = sort_button

	local tab_w = (L.list.w - L.tabs.gap * (#browser.TABS - 1)) / #browser.TABS
	local tab_definition = tab_button_definition(L, tab_w)
	local tabs = {}

	for i = 1, #browser.TABS do
		local widget = UIWidget.init("tab_" .. i, tab_definition)

		widget.offset = { (i - 1) * (tab_w + L.tabs.gap), 0, 0 }
		widget.content.text = mod:localize("browser_tab_" .. browser.TABS[i])
		widget.content.hotspot.pressed_callback = callback(self, "_cb_tab", browser.TABS[i])
		tabs[i] = widget
	end

	self._tabs = tabs
	self._folder_button = UIWidget.init("folder_button", small_button_definition(L, L.folder.w, L.folder.h, L.folder.font_size, "proxima_nova_bold", "folder"))
	self._folder_button.content.text = mod:localize("browser_view_folder")
	self._folder_button.content.hotspot.pressed_callback = callback(self, "_cb_view_folder")
	self._sort_labels = {}

	for i = 1, #browser.SORT_KINDS do
		self._sort_labels[i] = mod:localize(browser.SORT_TEXT[browser.SORT_KINDS[i]])
	end

	for i = 1, F.rows do
		local widget = UIWidget.init("filter_row_" .. i, row_definition)

		widget.content.hotspot.pressed_callback = callback(self, "_cb_filter_row", i)
		rows[i] = widget
	end

	local search = UIWidget.init("search", search_definition())
	local search_w = self._definitions.scenegraph_definition.search.size[1]
	local suggestion_w = math.max(search_w, F.suggestions_w)
	local suggestion_row = filter_row_definition(L, suggestion_w, "search")
	local suggestion_rows = {}

	for i = 1, mod.rec.search.SUGGESTIONS do
		local widget = UIWidget.init("suggestion_" .. i, suggestion_row)

		widget.content.hotspot.pressed_callback = callback(self, "_cb_suggestion", i)
		suggestion_rows[i] = widget
	end

	self._suggestion_menu = UIWidget.init("suggestion_menu", filter_menu_definition(L, suggestion_w, "search"))
	self._suggestion_x = search_w - suggestion_w
	self._suggestion_rows = suggestion_rows
	self._suggestions = {}
	self._suggestion_pick = 1
	self._suggested_for = nil
	self._terms_signature = nil

	search.content.placeholder_text = mod:localize("browser_search")
	search.content.input_text = browser.search
	browser.typing = self._rename_popup_id ~= nil

	self._search = search
	self._filter_buttons = buttons
	self._filter_rows = rows
	self._filter_menu = UIWidget.init("filter_menu", filter_menu_definition(L))
	self._filter_labels = { havoc = mod:localize("browser_havoc"), none = mod:localize("browser_filter_none") }
	self._filter_options = self._filter_options or browser.filter_options({}, self._filter_labels)
	self._filter_open = nil
	self._filter_closing = nil
	self._filter_scroll = 0
	self._filter_shown = 0

	self:_refresh_filter_buttons()
end

ReplaysBrowserView._setup_filter_renderer = function(self, world_layer)
	if self._filter_renderer then
		return
	end

	local ui_manager = Managers.ui
	local name = self.__class_name .. "_filters"
	local world = ui_manager:create_world(name .. "_world", world_layer, "ui", self.view_name)

	ui_manager:create_viewport(world, name .. "_viewport", "overlay", 1)

	self._filter_world = world
	self._filter_renderer = ui_manager:create_renderer(name .. "_renderer", world)
end

ReplaysBrowserView._destroy_filter_renderer = function(self)
	if not self._filter_renderer then
		return
	end

	local ui_manager = Managers.ui
	local name = self.__class_name .. "_filters"
	local world = self._filter_world

	self._filter_renderer = nil
	self._filter_world = nil

	ui_manager:destroy_renderer(name .. "_renderer")
	ScriptWorld.destroy_viewport(world, name .. "_viewport")
	ui_manager:destroy_world(world)
end

ReplaysBrowserView._refresh_filter_buttons = function(self)
	local browser = self:browser()
	local kinds = browser.FILTER_KINDS
	local all = mod:localize("browser_filter_all")

	for i = 1, #kinds do
		local kind = kinds[i]
		local content = self._filter_buttons[i].content
		local wanted = browser.filters[kind]

		content.text = wanted or mod:localize("browser_filter_" .. kind) .. ": " .. all
		content.hotspot.is_selected = wanted ~= nil or self._filter_open == kind
	end

	local sort = browser.sort
	local sort_content = self._filter_buttons[#kinds + 1].content

	for i = 1, #browser.SORT_KINDS do
		if browser.SORT_KINDS[i] == sort.kind then
			sort_content.text = mod:localize("browser_sort") .. ": " .. self._sort_labels[i] .. (sort.ascending and " \226\134\145" or " \226\134\147")
		end
	end

	sort_content.hotspot.is_selected = self._filter_open == "sort" or sort.kind ~= "date" or sort.ascending

	for i = 1, #self._tabs do
		self._tabs[i].content.hotspot.is_selected = browser.TABS[i] == browser.tab
	end
end

ReplaysBrowserView._cb_tab = function(self, tab)
	local browser = self:browser()

	if browser.tab == tab then
		return
	end

	browser.stop_count()
	self:_close_player_card()

	browser.tab = tab
	self._selected_file = nil
	self._filter_open = nil

	browser.refresh(browser.tab_dir(mod.settings and mod.settings.dir))
	self._grid:set_empty_message(mod:localize(tab == "clips" and "browser_empty_clips" or "browser_empty"))
	self:_present()
end

ReplaysBrowserView._cb_view_folder = function(self)
	local dir = self:browser().state.dir
	local fs = mod.rec.fs

	if dir and fs.make_dir(dir) then
		fs.open_folder(dir)
	end
end

ReplaysBrowserView._filter_choices = function(self, kind)
	if kind == "sort" then
		return self._sort_labels
	end

	return self._filter_options[kind]
end

ReplaysBrowserView._layout_filter_menu = function(self)
	local browser = self:browser()
	local F = browser.layout().filters
	local kind = self._filter_open
	local kinds = browser.FILTER_KINDS
	local column = #kinds + 1
	local sorting = kind == "sort"
	local first = sorting and 0 or 1

	for i = 1, #kinds do
		if kinds[i] == kind then
			column = i
		end
	end

	local choices = self:_filter_choices(kind)
	local total = #choices + first
	local shown = math.min(total, F.rows)
	local scroll = math.max(0, math.min(self._filter_scroll, total - shown))
	local x = (column - 1) * (F.w + F.gap)
	local y = F.h + 6
	local wanted = browser.filters[kind]
	local menu = self._filter_menu

	self._filter_scroll = scroll
	self._filter_shown = shown
	menu.offset = { x, y, 10 }
	set_menu_height(menu, shown * F.row_h)

	for i = 1, shown do
		local row = self._filter_rows[i]
		local index = i + scroll
		local value = index > first and choices[index - first] or nil

		row.offset = { x, y + (i - 1) * F.row_h, 12 }
		row.content.text = value or mod:localize("browser_filter_all")
		row.content.hotspot.is_selected = sorting and browser.SORT_KINDS[index] == browser.sort.kind or not sorting and value == wanted
	end
end

ReplaysBrowserView._cb_filter_pressed = function(self, kind)
	if self._filter_open == kind then
		self._filter_open = nil
	else
		self._filter_open = kind
		self._filter_scroll = 0

		self:_layout_filter_menu()
	end

	self:_refresh_filter_buttons()
end

ReplaysBrowserView._cb_filter_row = function(self, row)
	local kind = self._filter_open

	if not kind or row > self._filter_shown then
		return
	end

	local index = row + self._filter_scroll
	local choices = self:_filter_choices(kind)
	local browser = self:browser()

	if kind == "sort" then
		if browser.SORT_KINDS[index] then
			browser.pick_sort(browser.SORT_KINDS[index])
		end
	else
		browser.filters[kind] = index > 1 and choices[index - 1] or nil
	end
	self._filter_open = nil
	self._filter_dirty = true

	self:_refresh_filter_buttons()
end

ReplaysBrowserView._filter_hovered = function(self)
	if self._filter_menu.content.hotspot.is_hover then
		return true
	end

	for i = 1, #self._filter_buttons do
		if self._filter_buttons[i].content.hotspot.is_hover then
			return true
		end
	end

	return false
end

ReplaysBrowserView._update_filter_menu = function(self, input_service)
	local scroll = input_service:get("scroll_axis")
	local step = scroll and scroll[2] or 0

	if step ~= 0 then
		self._filter_scroll = self._filter_scroll + (step > 0 and -1 or 1)

		self:_layout_filter_menu()
	end

	if input_service:get("back") or input_service:get("left_pressed") and not self:_filter_hovered() then
		self._filter_closing = true
	end
end

ReplaysBrowserView._draw_filters = function(self, dt, input_service)
	local ui_renderer = self._filter_renderer
	local buttons = self._filter_buttons

	UIRenderer.begin_pass(ui_renderer, self._ui_scenegraph, input_service, dt, self._render_settings)

	for i = 1, #buttons do
		fit_texts(ui_renderer, buttons[i])
		UIWidget.draw(buttons[i], ui_renderer)
	end

	for i = 1, #self._tabs do
		fit_texts(ui_renderer, self._tabs[i])
		UIWidget.draw(self._tabs[i], ui_renderer)
	end

	fit_texts(ui_renderer, self._folder_button)
	UIWidget.draw(self._folder_button, ui_renderer)
	UIWidget.draw(self._search, ui_renderer)

	self._suggestions_shown = self._search.content.is_writing and #self._suggestions > 0

	if self._suggestions_shown then
		UIWidget.draw(self._suggestion_menu, ui_renderer)

		for i = 1, #self._suggestions do
			fit_texts(ui_renderer, self._suggestion_rows[i])
			UIWidget.draw(self._suggestion_rows[i], ui_renderer)
		end
	end

	if self._filter_open then
		UIWidget.draw(self._filter_menu, ui_renderer)

		for i = 1, self._filter_shown do
			fit_texts(ui_renderer, self._filter_rows[i])
			UIWidget.draw(self._filter_rows[i], ui_renderer)
		end
	end

	UIRenderer.end_pass(ui_renderer)
end

ReplaysBrowserView._stop_search = function(self)
	local content = self._search.content

	content.is_writing = false
	content.selected_text = nil
	content._selection_start = nil
	content._selection_end = nil
end

ReplaysBrowserView._suggestion_hovered = function(self)
	if not self._suggestions_shown then
		return false
	end

	if self._suggestion_menu.content.hotspot.is_hover then
		return true
	end

	for i = 1, #self._suggestions do
		if self._suggestion_rows[i].content.hotspot.is_hover then
			return true
		end
	end

	return false
end

ReplaysBrowserView._layout_suggestions = function(self)
	local F = self:browser().layout().filters
	local list = self._suggestions
	local y = F.h + 6

	self._suggestion_menu.offset = { self._suggestion_x, y, 10 }
	set_menu_height(self._suggestion_menu, #list * F.row_h)

	for i = 1, #list do
		local row = self._suggestion_rows[i]

		row.offset = { self._suggestion_x, y + (i - 1) * F.row_h, 12 }
		row.content.text = mod.rec.search.row_text(list[i])
		row.content.hotspot.is_selected = i == self._suggestion_pick
	end
end

ReplaysBrowserView._update_suggestions = function(self)
	local content = self._search.content
	local text = content.is_writing and content.input_text or ""

	if text == self._suggested_for and content.search_terms == self._suggested_terms then
		return
	end

	self._suggested_for = text
	self._suggested_terms = content.search_terms
	self._suggestions = mod.rec.search.suggest(content.search_terms, text)
	self._suggestion_pick = 1

	self:_layout_suggestions()
end

ReplaysBrowserView._pick_suggestion = function(self, index)
	local suggestion = self._suggestions[index]

	if not suggestion then
		return
	end

	local content = self._search.content
	local text = mod.rec.search.apply(content.input_text or "", suggestion)

	content.input_text = text
	content.caret_position = Utf8.string_length(text) + 1
	content.selected_text = nil
	content._selection_start = nil
	content._selection_end = nil
	content.is_writing = true

	self:_update_suggestions()
end

ReplaysBrowserView._cb_suggestion = function(self, index)
	self:_pick_suggestion(index)
end

ReplaysBrowserView._suggestion_keys = function(self, input_service)
	local content = self._search.content
	local text = content.input_text or ""

	if string.find(text, "\t", 1, true) then
		local before = string.sub(text, 1, (content.caret_position or 1) - 1)
		local _, removed = string.gsub(before, "\t", "")

		text = string.gsub(text, "\t", "")
		content.input_text = text
		content.caret_position = math.max(1, (content.caret_position or 1) - removed)
	end

	local count = #self._suggestions

	if count == 0 then
		return
	end

	if Keyboard.pressed(Keyboard.button_index("tab")) then
		self:_pick_suggestion(self._suggestion_pick)

		return
	end

	local step = input_service:get("navigate_down_continuous") and 1 or input_service:get("navigate_up_continuous") and -1 or 0

	if step ~= 0 then
		self._suggestion_pick = (self._suggestion_pick - 1 + step) % count + 1

		self:_layout_suggestions()
	end
end

ReplaysBrowserView._update_search = function(self, input_service)
	local browser = self:browser()
	local content = self._search.content

	if content.is_writing then
		self:_suggestion_keys(input_service)

		local outside = input_service:get("left_pressed") and not content.hotspot.is_hover and not self:_suggestion_hovered()

		if outside or input_service:get("back") or input_service:get("confirm_pressed") then
			self:_stop_search()
		end
	end

	local text = content.input_text or ""

	if text ~= browser.search then
		browser.search = text
		self._filter_dirty = true
	end

	self:_update_suggestions()

	browser.typing = content.is_writing == true or self._rename_popup_id ~= nil

	return content.is_writing == true
end

ReplaysBrowserView._typing_input = function(self, input_service)
	if self:_suggestion_hovered() then
		return input_service:null_service()
	end

	local mouse = self._mouse_only_input

	if not mouse or mouse._parent ~= input_service then
		mouse = setmetatable({ _parent = input_service, name = input_service.name, type = input_service.type }, MouseOnlyInput)
		self._mouse_only_input = mouse
	end

	return mouse
end

ReplaysBrowserView._draw_widgets = function(self, dt, t, input_service, ui_renderer, render_settings)
	local widgets = self._widgets

	for i = 1, #widgets do
		local widget = widgets[i]

		if widget.content.visible ~= false then
			fit_texts(ui_renderer, widget)
		end
	end

	ReplaysBrowserView.super._draw_widgets(self, dt, t, input_service, ui_renderer, render_settings)
end

ReplaysBrowserView.draw = function(self, dt, t, input_service, layer)
	local behind = input_service

	if self._filter_open then
		behind = input_service:null_service()
	elseif self._search.content.is_writing then
		behind = self:_typing_input(input_service)
	end

	ReplaysBrowserView.super.draw(self, dt, t, behind, layer)

	self:_draw_filters(dt, input_service)

	if self._filter_closing then
		self._filter_closing = nil
		self._filter_open = nil

		self:_refresh_filter_buttons()
	end
end

ReplaysBrowserView._setup_grid = function(self)
	local L = self:browser().layout()
	local size = { L.list.w, L.list.h }

	if self._grid then
		self:_remove_element("grid")

		self._grid = nil
	end

	self._grid = self:_add_element(ViewElementGrid, "grid", 20, {
		scrollbar_width = 7,
		scrollbar_horizontal_offset = 14,
		hide_background = true,
		hide_dividers = true,
		title_height = 0,
		top_padding = 0,
		use_select_on_focused = true,
		enable_gamepad_scrolling = true,
		widget_icon_load_margin = 0,
		grid_size = size,
		mask_size = { size[1] + 40, size[2] },
		grid_spacing = { 0, L.list.spacing },
	}, "grid")

	self:_update_element_position("grid", self._grid)
	self._grid:set_empty_message(mod:localize(self:browser().tab == "clips" and "browser_empty_clips" or "browser_empty"))
end

ReplaysBrowserView._rebuild = function(self)
	self:_close_player_card()

	local L = self:browser().layout()
	local definitions = build_definitions(L)

	self._definitions = definitions
	self._ui_scenegraph = self:_create_scenegraph(definitions)
	self._widgets = {}
	self._widgets_by_name = {}

	self:_create_widgets(definitions, self._widgets, self._widgets_by_name)
	self:_setup_widgets()
	self:_present()
end

ReplaysBrowserView._present = function(self)
	local browser = self:browser()
	local items = browser.state.items
	local layout = {}

	self._cards = {}
	layout[#layout + 1] = { widget_type = "spacing" }

	local labels = self._filter_labels
	local filters = browser.filters
	local described = {}
	local cards = {}

	for i = 1, #items do
		local item = items[i]
		local card = self:_card(item)

		cards[i] = card

		if item.info then
			described[#described + 1] = card
		end
	end

	self._filter_options = browser.filter_options(described, labels)

	local signature = #described .. "|" .. #items .. "|" .. #browser.state.queue

	if signature ~= self._terms_signature then
		self._terms_signature = signature
		self._search.content.search_terms = mod.rec.search.terms(described, browser.known_phrases())
	end

	if #browser.state.queue == 0 then
		browser.drop_missing_filters(filters, self._filter_options)
	end

	local shown = 0
	local first_file = nil
	local words = browser.search_words(browser.search, self._search.content.search_terms)
	local order = browser.sorted_order(items, cards, self._order or {})

	self._order = order

	for n = 1, #order do
		local i = order[n]
		local card = cards[i]

		if browser.card_passes(card, filters, labels) and browser.card_matches(card, words) then
			local file = items[i].file

			shown = shown + 1
			first_file = first_file or file
			self._cards[file] = card
			layout[#layout + 1] = {
				widget_type = "replay",
				file = file,
				card = card,
				play_callback = callback(self, "_cb_play_file", file),
			}
		end
	end

	layout[#layout + 1] = { widget_type = "spacing" }

	if not self._selected_file or not self._cards[self._selected_file] then
		self._selected_file = first_file
	end

	self:_refresh_filter_buttons()

	if self._filter_open then
		self:_layout_filter_menu()
	end

	self._grid:present_grid_layout(layout, self._definitions.blueprints, callback(self, "_cb_entry_pressed"), nil, nil, nil, nil, callback(self, "_cb_entry_double_pressed"))

	local count = #items
	local title = self._widgets_by_name.title
	local clips = browser.tab == "clips"
	local count_key = clips and (count == 1 and "browser_count_clips_one" or "browser_count_clips") or (count == 1 and "browser_count_one" or "browser_count")

	title.content.text = ""
	title.content.count = mod:localize(count_key, (shown < count and shown .. " / " or "") .. tostring(count)) .. "   \194\183   " .. mod:localize("browser_total", browser.size_of_text(browser.total_bytes(), clips and mod.settings.max_clips_folder_mb or mod.settings.max_folder_mb))

	self:_update_sidebar()
end

ReplaysBrowserView._title_card = function(self, card, file)
	local browser = self:browser()
	local markers = mod.rec.markers
	local custom = markers and markers.title(browser.state.dir, file) or nil

	card.map_title = card.title

	if custom then
		card.custom_title = custom
		card.title = custom

		if card.zone then
			local separator = browser.layout().modifiers.separator

			card.subtitle = card.subtitle ~= "" and card.map_title .. separator .. card.subtitle or card.map_title
		end
	end

	card.search = browser.search_text(card, file)

	return card
end

ReplaysBrowserView._card = function(self, item)
	local browser = self:browser()
	local info = item.info
	local blank = {
		title = item.file,
		subtitle = "",
		info_line = "",
		players_text = "",
		players = {},
		others = {},
	}

	local pinned = browser.is_pinned(item.file)
	local pin_label = pinned and browser.colored(PIN_GLYPH .. " " .. mod:localize("browser_pinned"), PIN_COLOR) or nil

	blank.info_line = pin_label or ""

	if not info then
		blank.subtitle = mod:localize("browser_loading")

		return self:_title_card(blank, item.file)
	end

	local card = browser.describe(info)

	card.info_line = table.concat({ card.date, card.duration, browser.colored(card.result_text, card.result_color) }, "   ·   ")

	if pin_label then
		card.info_line = pin_label .. "   ·   " .. card.info_line
	end

	local lines = {}

	for i = 1, #card.players do
		local p = card.players[i]

		lines[#lines + 1] = browser.colored((p.glyph or "") .. " " .. p.name, p.color)
	end

	if #card.others > 0 then
		lines[#lines + 1] = mod:localize("browser_more_players", #card.others)
	end

	card.players_text = table.concat(lines, "\n")

	return self:_title_card(card, item.file)
end

ReplaysBrowserView._update_sidebar = function(self)
	local widget = self._widgets_by_name.sidebar
	local content = widget.content
	local card = self._selected_file and self._cards[self._selected_file]
	local play = self._widgets_by_name.play_button

	if not card then
		content.title = ""
		content.zone = ""
		content.details = ""
		content.stats = ""
		content.has_map = false
		self:_fill_match_stats(nil)
		self:_fill_squad_rows(nil)
		play.content.hotspot.disabled = true

		return
	end

	content.title = card.title or ""
	content.zone = card.zone or ""

	if card.custom_title then
		content.zone = content.zone ~= "" and card.map_title .. "  \194\183  " .. content.zone or card.map_title
	end

	local details = {}
	local kind = {}

	if card.type_name and card.type_name ~= "" then
		kind[#kind + 1] = card.type_name
	end

	if card.side_mission then
		kind[#kind + 1] = card.side_mission
	end

	if #kind > 0 then
		details[#details + 1] = table.concat(kind, "  ·  ")
	end

	if card.full_subtitle and card.full_subtitle ~= "" then
		details[#details + 1] = card.full_subtitle
	end

	details[#details + 1] = card.info_line or ""

	content.details = table.concat(details, "\n")
	content.stats = self:_stats_text(card, self._selected_file)
	self:_fill_match_stats(card.stats)
	self:_fill_squad_rows(card)
	content.has_map = card.map_medium ~= nil
	content.map_texture = card.map_medium

	if card.map_medium then
		widget.style.map.material_values.texture_map = card.map_medium
	end

	play.content.hotspot.disabled = not self:_can_play()
end

ReplaysBrowserView.STAT_ROWS = MATCH_STAT_ROWS

ReplaysBrowserView._stats_text = function(self, card, file)
	local browser = self:browser()
	local stats = card.stats
	local counting = not card.unreadable and not card.saved and (not stats or not card.extras or not card.player_stats) and browser.start_count(file)

	if not stats then
		if not counting then
			return ""
		elseif browser.count.file ~= file then
			return mod:localize("browser_counting")
		end

		return mod:localize("browser_counting") .. " " .. math.floor(browser.count.fraction * 100) .. "%"
	end

	return ""
end

ReplaysBrowserView._fill_match_stats = function(self, stats)
	local content = self._widgets_by_name.sidebar.content
	local CARD = mod.rec.card
	local rows = ReplaysBrowserView.STAT_ROWS

	content.has_stats = stats ~= nil

	for r = 1, #rows do
		local row = rows[r]

		for i = 1, #row do
			local key = row[i]
			local id = r .. "_" .. i

			content["match_label_" .. id] = stats and mod:localize("browser_stat_" .. key) or ""
			content["match_value_" .. id] = stats and CARD.stat_text(stats[key] or 0) or ""
		end
	end
end

ReplaysBrowserView._update_count = function(self, dt)
	local browser = self:browser()

	if not browser.count.file then
		return
	end

	local done, file, stats, extras, player_stats = browser.step_count()

	if done then
		local card = self._cards[file]

		if card then
			card.stats = stats
			card.extras = extras
			card.player_stats = player_stats
		end

		self:_refresh_card_identity(file, extras)

		if file == self._selected_file then
			self:_update_sidebar()
		end

		return
	end

	self._count_wait = (self._count_wait or 0) - dt

	if self._count_wait > 0 then
		return
	end

	self._count_wait = 0.25

	local file = browser.count.file
	local counted = self._cards[file]
	local text = mod:localize("browser_counting") .. " " .. math.floor(browser.count.fraction * 100) .. "%"

	if file == self._selected_file and not (counted and counted.stats) then
		self._widgets_by_name.sidebar.content.stats = text
	end

	local token = self._player_card

	if token and token.data and token.file == file and not (counted and counted.player_stats) then
		self._widgets_by_name.player_card.content.stats_note = text
	end
end

local LEFT_ROW = {}

local function squad_list(card)
	local list = card.squad

	if not list then
		list = {}

		for i = 1, #card.players do
			list[#list + 1] = card.players[i]
		end

		if #card.others > 0 then
			list[#list + 1] = LEFT_ROW
		end

		for i = 1, #card.others do
			list[#list + 1] = card.others[i]
		end

		card.squad = list
	end

	return list
end

ReplaysBrowserView._fill_squad_rows = function(self, card)
	local widget = self._widgets_by_name.sidebar
	local content, style = widget.content, widget.style
	local players = card and squad_list(card) or {}
	local extras = card and card.extras
	local CARD = mod.rec.card
	local glow = CARD.L.row_glow

	if self._squad_file ~= self._selected_file then
		self._squad_file = self._selected_file
		self._squad_scroll = 0
	end

	local hidden = math.max(0, #players - SQUAD_ROWS)
	local scroll = math.max(0, math.min(self._squad_scroll, hidden))
	local track, thumb = style.squad_track, style.squad_thumb

	self._squad_scroll = scroll
	content.squad_more = hidden > 0

	if hidden > 0 then
		thumb.size[2] = track.size[2] * SQUAD_ROWS / #players
		thumb.offset[2] = track.offset[2] + (track.size[2] - thumb.size[2]) * scroll / hidden
	end

	local details = mod:localize("browser_squad_details")
	local left = mod:localize("browser_left_match")

	for i = 1, SQUAD_ROWS do
		local entry = players[i + scroll]
		local p = entry ~= LEFT_ROW and entry or nil
		local key = "squad_" .. i

		local name = p and CARD.plain(p.name)
		local shown = p and {
			name = name,
			glyph = p.glyph,
			color = CARD.player_color(p),
			extras = CARD.player_extras(extras, p),
		}

		content[key] = shown and (CARD.recorded_name(shown) or CARD.panel_prefix(shown) .. CARD.player_name(p)) or ""
		content["squad_details_hotspot_" .. i].disabled = p == nil
		content["squad_details_" .. i] = details
		content["squad_left_" .. i] = entry == LEFT_ROW and left or ""

		if shown then
			local base = CARD.shown_color(shown)
			local row = style[key]

			row.default_color = copy(base)
			row.hover_color = copy(base)

			ColorUtilities.color_lerp(base, WHITE, glow, row.hover_color)
		end
	end
end

ReplaysBrowserView._cb_squad_pressed = function(self, index)
	local file = self._selected_file
	local card = file and self._cards[file]
	local player = card and squad_list(card)[index + self._squad_scroll]

	if player then
		self:_open_player_card(file, player)
	end
end

ReplaysBrowserView._update_squad_scroll = function(self, input_service)
	local content = self._widgets_by_name.sidebar.content

	if not content.squad_more or not content.squad_area.is_hover then
		return
	end

	local scroll = input_service:get("scroll_axis")
	local step = scroll and scroll[2] or 0

	if step ~= 0 then
		self._squad_scroll = self._squad_scroll + (step > 0 and -1 or 1)

		self:_fill_squad_rows(self._cards[self._selected_file])
	end
end

ReplaysBrowserView._open_player_card = function(self, file, player)
	self:_close_player_card()

	local card = self._cards[file]
	local card_extras = card and card.extras

	local summary = self:browser().read_summary(file)
	local token = {
		file = file,
		data = summary and mod.rec.card.build(summary, player, card_extras) or nil,
		loads = {},
	}

	self._player_card = token

	self:_fill_player_card(token)
end

ReplaysBrowserView._fill_player_card = function(self, token)
	local CARD = mod.rec.card
	local widget = self._widgets_by_name.player_card
	local content, style = widget.content, widget.style
	local data = token.data
	local S = self:browser().layout().sidebar

	content.visible = true
	self._widgets_by_name.sidebar.content.visible = false
	content.back = "< " .. mod:localize("card_back")
	content.build = mod:localize("card_full_build")
	content.has_full_build = data ~= nil and mod.rec.card.has_full_build(data.profile)
	content.build_hotspot.disabled = true
	content.talents_ready = false
	content.has_build = data ~= nil
	content.has_insignia = false
	content.name = data and CARD.identity(data) or ""
	content.title = data and data.title or ""
	content.class = data and data.class or ""
	content.portrait = CARD.PORTRAIT_MATERIAL
	style.name.text_color = data and CARD.shown_color(data) or copy(S.header_color)

	local portrait = style.portrait.material_values

	portrait.use_placeholder_texture = 1
	portrait.portrait_frame_texture = CARD.DEFAULT_FRAME

	for w = 1, #CARD.SLOTS do
		local entry = data and data.weapons[w]

		content["weapon_name_" .. w] = entry and entry.name or ""
		content["weapon_ready_" .. w] = false

		for b = 1, CARD.MAX_BLESSINGS do
			content["bless_" .. w .. "_" .. b] = entry and entry.blessings[b] or ""
		end
	end

	for c = 1, #CARD.CURIO_SLOTS do
		local lines = data and data.curios[c]

		content["curio_" .. c] = lines and lines[1].text or ""
		content["curio_icon_" .. c] = ""
		content["curio_icon_ready_" .. c] = false
	end

	content.curio_tip = 0

	self:_update_card_icons()
	self:_fill_card_stats(token)

	for t = 1, #CARD.TALENT_TYPES do
		local talent = data and data.talents[t]

		content["talent_" .. t] = talent and talent.name or ""

		if talent then
			local values = style["talent_icon_" .. t].material_values

			values.icon = talent.icon
			values.icon_mask = talent.mask
			values.frame = talent.frame
			values.gradient_map = talent.gradient
		end
	end

	if data then
		self:_load_player_card_icons(token)
	end
end

ReplaysBrowserView._cb_full_build = function(self)
	local token = self._player_card
	local data = token and token.data
	local CARD = mod.rec.card

	if not data or not CARD.has_full_build(data.profile) or not CARD.talent_packages_ready(data.profile) or Managers.ui:view_active(mod.BUILD_VIEW) then
		return
	end

	Managers.ui:open_view(mod.BUILD_VIEW, nil, nil, nil, nil, {
		player = CARD.inspect_player(data.profile, data.name),
		player_mode = true,
		is_readonly = true,
	})
end

ReplaysBrowserView._fill_card_stats = function(self, token)
	local CARD = mod.rec.card
	local content = self._widgets_by_name.player_card.content
	local data = token.data
	local card = self._cards[token.file]
	local by_name = card and card.player_stats
	local mine = data and by_name and (by_name[data.name] or CARD.NO_STATS)

	content.stats_note = data and not by_name and mod:localize("browser_counting") or ""

	for r = 1, #CARD.STAT_ROWS do
		local row = CARD.STAT_ROWS[r]

		for i = 1, #row do
			local key = row[i]
			local id = r .. "_" .. i

			content["stat_label_" .. id] = mine and mod:localize("browser_stat_" .. key) or ""
			content["stat_value_" .. id] = mine and CARD.stat_text(CARD.stat_value(mine, key)) or ""
		end
	end
end

ReplaysBrowserView._load_player_card_icons = function(self, token)
	local ui = Managers.ui
	local data = token.data
	local loads = token.loads

	loads[#loads + 1] = {
		portrait = true,
		id = mod.rec.card.portrait_renderer():load_profile_portrait(mod.rec.card.portrait_profile(data.profile), callback(self, "_cb_card_portrait", token), mod.rec.card.PORTRAIT_CONTEXT, nil, callback(self, "_cb_card_portrait_gone", token)),
	}

	if data.frame_item then
		loads[#loads + 1] = {
			id = ui:load_item_icon(data.frame_item, callback(self, "_cb_card_frame", token)),
		}
	end

	if data.insignia_item then
		loads[#loads + 1] = {
			id = ui:load_item_icon(data.insignia_item, callback(self, "_cb_card_insignia", token)),
		}
	end
end

ReplaysBrowserView._update_card_icons = function(self)
	local token = self._player_card
	local data = token and token.data

	if not data then
		return
	end

	local CARD = mod.rec.card
	local content = self._widgets_by_name.player_card.content

	content.talents_ready = CARD.talents_ready(data.profile, data.talents)
	content.build_hotspot.disabled = not (content.has_full_build and CARD.talent_packages_ready(data.profile))

	for w = 1, #CARD.SLOTS do
		local entry = data.weapons[w]
		local ready_id = "weapon_ready_" .. w

		if entry and entry.icon and not content[ready_id] and CARD.icon_ready(entry.icon) then
			content["weapon_icon_" .. w] = entry.icon
			content[ready_id] = true
		end
	end

	local UI = mod.rec.ui
	local hovered = 0

	for c = 1, #CARD.CURIO_SLOTS do
		local lines = data.curios[c]
		local ready_id = "curio_icon_ready_" .. c

		if lines and not content[ready_id] and UI.picture_ready("material", lines[1].icon) then
			content["curio_icon_" .. c] = lines[1].icon
			content[ready_id] = true
		end

		local hotspot = content["curio_hotspot_" .. c]

		if lines and hovered == 0 and hotspot and hotspot.is_hover then
			hovered = c
		end
	end

	local lines = data.curios[hovered]

	for k = 1, CARD.CURIO_LINES do
		local line = lines and lines[k]
		local ready_id = "curio_tip_ready_" .. k

		content["curio_tip_" .. k] = line and line.text or ""

		if line and UI.picture_ready("material", line.icon) then
			content["curio_tip_icon_" .. k] = line.icon
			content[ready_id] = true
		else
			content[ready_id] = false
		end
	end

	content.curio_tip = lines and hovered or 0
end

ReplaysBrowserView._refresh_card_identity = function(self, file, extras)
	local token = self._player_card
	local data = token and token.data

	if not data or token.file ~= file then
		return
	end

	data.extras = type(extras) == "table" and extras[data.name] or nil

	local card = self._widgets_by_name.player_card

	card.content.name = mod.rec.card.identity(data)
	card.style.name.text_color = mod.rec.card.shown_color(data)
	self:_fill_card_stats(token)
end

ReplaysBrowserView._cb_card_portrait = function(self, token, grid_index, rows, columns, render_target)
	if self._player_card ~= token then
		return
	end

	local values = self._widgets_by_name.player_card.style.portrait.material_values

	values.use_placeholder_texture = 0
	values.rows = rows
	values.columns = columns
	values.grid_index = grid_index - 1
	values.texture_icon = render_target
end

ReplaysBrowserView._cb_card_portrait_gone = function(self, token)
	if self._player_card ~= token then
		return
	end

	local values = self._widgets_by_name.player_card.style.portrait.material_values

	values.use_placeholder_texture = 1
	values.texture_icon = nil
end

ReplaysBrowserView._cb_card_frame = function(self, token, item)
	if self._player_card ~= token then
		return
	end

	local CARD = mod.rec.card
	local widget = self._widgets_by_name.player_card
	local values = widget.style.portrait.material_values

	if item.icon_material and item.icon_material ~= "" then
		widget.content.portrait = item.icon_material
		values.portrait_frame_texture = nil
	else
		widget.content.portrait = CARD.PORTRAIT_MATERIAL
		values.portrait_frame_texture = item.icon and item.icon ~= "" and item.icon or CARD.DEFAULT_FRAME
	end
end

ReplaysBrowserView._cb_card_insignia = function(self, token, item)
	if self._player_card ~= token then
		return
	end

	local widget = self._widgets_by_name.player_card

	widget.style.insignia.material_values.texture_map = item.icon and item.icon ~= "" and item.icon or mod.rec.card.DEFAULT_INSIGNIA
	widget.content.has_insignia = true
end

ReplaysBrowserView._close_player_card = function(self)
	local token = self._player_card

	if not token then
		return
	end

	self._player_card = nil

	local CARD = mod.rec.card
	local widgets = self._widgets_by_name
	local card = widgets.player_card

	if card then
		local content, style = card.content, card.style
		local portrait = style.portrait.material_values

		content.visible = false
		content.has_insignia = false
		content.portrait = CARD.PORTRAIT_MATERIAL
		portrait.use_placeholder_texture = 1
		portrait.texture_icon = nil
		portrait.portrait_frame_texture = CARD.DEFAULT_FRAME
		style.insignia.material_values.texture_map = CARD.DEFAULT_INSIGNIA

		for w = 1, #CARD.SLOTS do
			content["weapon_ready_" .. w] = false
		end
	end

	if widgets.sidebar then
		widgets.sidebar.content.visible = true
	end

	local releases = self._card_releases or {}

	self._card_releases = releases

	for i = 1, #token.loads do
		releases[#releases + 1] = token.loads[i]
	end
end

ReplaysBrowserView._release_card_pictures = function(self)
	local releases = self._card_releases

	self._card_releases = nil

	if not releases then
		return
	end

	local ui = Managers.ui

	for i = 1, #releases do
		local load = releases[i]

		if load.id ~= nil then
			if load.portrait then
				mod.rec.card.portrait_renderer():unload_profile_portrait(load.id)
			else
				ui:unload_item_icon(load.id)
			end
		end
	end
end

ReplaysBrowserView._can_play = function(self)
	local play = mod.rec.playback

	return self._selected_file ~= nil and play ~= nil and (play.state == "idle" or play.state == "playing")
end

ReplaysBrowserView._can_delete = function(self)
	local play = mod.rec.playback

	return self:_can_pin() and self:_can_play() and play.state == "idle"
end

ReplaysBrowserView._can_pin = function(self)
	return self._selected_file ~= nil and self._delete_popup_id == nil and self._rename_popup_id == nil
end

ReplaysBrowserView._cb_rename_pressed = function(self)
	local markers = mod.rec.markers

	if not self:_can_pin() or not markers then
		return
	end

	local file = self._selected_file
	local card = self._cards[file]
	local lines = {}

	if card and card.map_title and card.map_title ~= "" then
		lines[#lines + 1] = card.map_title
	end

	if card and card.date and card.date ~= "" then
		lines[#lines + 1] = card.date
	end

	local popup_params = {
		title_text_unlocalized = mod:localize(self:browser().tab == "clips" and "browser_rename_clip_title" or "browser_rename_title"),
		description_text_unlocalized = table.concat(lines, "\n"),
		options = {
			{
				keyboard_title = self:browser().tab == "clips" and "replays_browser_rename_clip" or "replays_browser_rename",
				margin_bottom = 20,
				max_length = markers.TITLE_MAX,
				template_type = "terminal_input_field",
				width = 512,
			},
			{
				close_on_pressed = true,
				no_localization = true,
				template_type = "terminal_button_small",
				text = mod:localize("browser_rename_confirm"),
				callback = callback(self, "_cb_rename_confirmed", file),
			},
			{
				close_on_pressed = true,
				no_localization = true,
				force_same_row = true,
				hotkey = "back",
				template_type = "terminal_button_small",
				text = mod:localize("browser_delete_cancel"),
				callback = callback(self, "_cb_rename_closed"),
			},
		},
	}

	self._rename_popup_id = false
	self:browser().typing = true

	Managers.event:trigger("event_show_ui_popup", popup_params, function(id)
		self._rename_popup_id = id
	end)
end

ReplaysBrowserView._cb_rename_closed = function(self)
	self._rename_popup_id = nil
end

ReplaysBrowserView._cb_rename_confirmed = function(self, file, text)
	self._rename_popup_id = nil

	local browser = self:browser()

	if not mod.rec.markers.set_title(browser.state.dir, file, text) then
		Managers.event:trigger("event_add_notification_message", "alert", {
			text = mod:localize("error"),
		})

		return
	end

	self:_present()
end

ReplaysBrowserView._selected_pinned = function(self)
	return self._selected_file ~= nil and self:browser().is_pinned(self._selected_file)
end

ReplaysBrowserView._cb_pin_pressed = function(self)
	if not self:_can_pin() then
		return
	end

	local browser = self:browser()
	local file = self._selected_file

	if not browser.set_pinned(file, not browser.is_pinned(file)) then
		Managers.event:trigger("event_add_notification_message", "alert", {
			text = mod:localize("error"),
		})

		return
	end

	self:_present()
end

ReplaysBrowserView._cb_delete_pressed = function(self)
	if not self:_can_delete() then
		return
	end

	local file = self._selected_file
	local card = self._cards[file]
	local lines = {}

	if card and card.title and card.title ~= "" then
		lines[#lines + 1] = card.title
	end

	if card and card.info_line and card.info_line ~= "" then
		lines[#lines + 1] = card.info_line
	end

	lines[#lines + 1] = file
	lines[#lines + 1] = ""
	lines[#lines + 1] = mod:localize(self:browser().tab == "clips" and "browser_delete_clip_warning" or "browser_delete_warning")

	local popup_params = {
		title_text_unlocalized = mod:localize(self:browser().tab == "clips" and "browser_delete_clip_title" or "browser_delete_title"),
		description_text_unlocalized = table.concat(lines, "\n"),
		type = "warning",
		options = {
			{
				close_on_pressed = true,
				no_localization = true,
				template_type = "terminal_button_small",
				text = mod:localize("browser_delete_confirm"),
				callback = callback(self, "_cb_delete_confirmed", file),
			},
			{
				close_on_pressed = true,
				no_localization = true,
				hotkey = "back",
				template_type = "terminal_button_small",
				text = mod:localize("browser_delete_cancel"),
				callback = callback(self, "_cb_delete_closed"),
			},
		},
	}

	self._delete_popup_id = false

	Managers.event:trigger("event_show_ui_popup", popup_params, function(id)
		self._delete_popup_id = id
	end)
end

ReplaysBrowserView._cb_delete_closed = function(self)
	self._delete_popup_id = nil
end

ReplaysBrowserView._cb_delete_confirmed = function(self, file)
	self._delete_popup_id = nil

	local browser = self:browser()
	local items = browser.state.items
	local next_file = nil

	for i = 1, #items do
		if items[i].file == file then
			next_file = (items[i + 1] and items[i + 1].file) or (items[i - 1] and items[i - 1].file)

			break
		end
	end

	if not browser.delete(file) then
		Managers.event:trigger("event_add_notification_message", "alert", {
			text = mod:localize("error"),
		})

		return
	end

	self._selected_file = next_file
	self:_present()
end

ReplaysBrowserView._cb_entry_pressed = function(self, widget, element)
	if element and element.file then
		self._selected_file = element.file

		self:_update_sidebar()
	end
end

ReplaysBrowserView._cb_entry_double_pressed = function(self, widget, element)
	if element and element.file then
		self:_cb_play_file(element.file)
	end
end

ReplaysBrowserView._cb_play_file = function(self, file)
	self._selected_file = file

	self:_cb_play_pressed()
end

ReplaysBrowserView._cb_play_pressed = function(self)
	if not self:_can_play() then
		return
	end

	local file = self._selected_file
	local dir = self:browser().state.dir

	local fs = mod.rec.fs

	if mod.rec.playback and fs and dir then
		mod.pending_play = { path = fs.join(dir, file), file = file, frames = 0 }
	end

	Managers.ui:close_view(self.view_name)
end

ReplaysBrowserView._on_back_pressed = function(self)
	if self._player_card then
		self:_close_player_card()

		return
	end

	Managers.ui:close_view(self.view_name)
end

ReplaysBrowserView._update_selection = function(self)
	local grid = self._grid
	local widgets = grid and grid:widgets()

	if not widgets then
		return
	end

	for i = 1, #widgets do
		local widget = widgets[i]
		local element = widget.content.element

		if element and element.file then
			widget.content.hotspot.is_selected = element.file == self._selected_file
		end
	end
end

ReplaysBrowserView.update = function(self, dt, t, input_service)
	if self._world_spawner then
		self._world_spawner:update(dt, t)
	end

	local browser = self:browser()
	local ui = Managers.ui

	browser.poll_layout(dt)

	if ui:view_active(mod.BUILD_VIEW) or ui:is_view_closing(mod.BUILD_VIEW) then
		input_service = input_service:null_service()
	end

	local writing = self:_update_search(input_service)

	if self._filter_dirty then
		self._filter_dirty = nil

		self:_present()
	end

	if self._filter_open then
		self:_update_filter_menu(input_service)

		input_service = input_service:null_service()
	elseif writing then
		input_service = self:_typing_input(input_service)
	end

	if not self._filter_open then
		self:_update_squad_scroll(input_service)
	end

	if browser.layout_state.version ~= self._layout_version then
		self._layout_version = browser.layout_state.version

		self:_rebuild()
	elseif browser.step() then
		self._rebuild_wait = self._rebuild_wait - dt

		if #browser.state.queue == 0 or self._rebuild_wait <= 0 then
			self._rebuild_wait = 1

			self:_present()
		end

		if #browser.state.queue == 0 then
			browser.write_catalog()
		end
	end

	self:_update_selection()
	self:_update_count(dt)

	if self._player_card and self._player_card.file ~= self._selected_file then
		self:_close_player_card()
	end

	self:_update_card_icons()

	return ReplaysBrowserView.super.update(self, dt, t, input_service)
end

ReplaysBrowserView.on_exit = function(self)
	self:browser().stop_count()
	self:browser().reset_sort()
	self:_close_player_card()
	self:_release_card_pictures()

	if self._delete_popup_id then
		Managers.event:trigger("event_remove_ui_popup", self._delete_popup_id)

		self._delete_popup_id = nil
	end

	if self._rename_popup_id then
		Managers.event:trigger("event_remove_ui_popup", self._rename_popup_id)

		self._rename_popup_id = nil
	end

	self:browser().typing = false

	if self._world_spawner then
		self._world_spawner:release_listener()
		self._world_spawner:destroy()

		self._world_spawner = nil
	end

	self:_destroy_filter_renderer()

	ReplaysBrowserView.super.on_exit(self)
end

return ReplaysBrowserView

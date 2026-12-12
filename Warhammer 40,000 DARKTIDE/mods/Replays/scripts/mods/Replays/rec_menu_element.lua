local mod = get_mod("Replays")

require("scripts/ui/hud/elements/hud_element_base")

local UIWorkspaceSettings = require("scripts/settings/ui/ui_workspace_settings")

local definitions = {
	scenegraph_definition = {
		screen = UIWorkspaceSettings.screen,
	},
	widget_definitions = {},
}

local HudElementReplaysMenu = class("HudElementReplaysMenu", "HudElementBase")

HudElementReplaysMenu.init = function(self, parent, draw_layer, start_scale)
	HudElementReplaysMenu.super.init(self, parent, draw_layer, start_scale, definitions)

	self._ui_throttle_exempt = true
end

HudElementReplaysMenu.menu = function(self)
	local rec = mod.rec

	return rec and rec.menu
end

HudElementReplaysMenu._draw_widgets = function(self, dt, t, input_service, ui_renderer, render_settings)
	local menu = self:menu()
	local ui = Managers.ui

	if not menu or not ui or ui:get_hud() ~= self._parent then
		return
	end

	menu.element_frame(self, dt, ui_renderer, render_settings, input_service)
end

HudElementReplaysMenu.destroy = function(self, ui_renderer)
	local menu = self:menu()

	if menu then
		menu.pop_cursor()
	end

	HudElementReplaysMenu.super.destroy(self, ui_renderer)
end

return HudElementReplaysMenu

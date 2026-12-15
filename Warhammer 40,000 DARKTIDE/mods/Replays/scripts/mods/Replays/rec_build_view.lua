require("scripts/ui/views/talent_builder_view/talent_builder_view")

local ReplaysBuildView = class("ReplaysBuildView", "TalentBuilderView")

ReplaysBuildView.init = function(self, settings, context)
	ReplaysBuildView.super.init(self, settings, context)

	self._pass_input = false
	self._pass_draw = false
	self._allow_close_hotkey = true
end

return ReplaysBuildView

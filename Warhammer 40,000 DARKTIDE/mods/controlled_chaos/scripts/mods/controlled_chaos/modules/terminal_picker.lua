local mod = get_mod("controlled_chaos")
local cc = mod.cc

local TerminalPicker = {}

local LABEL = "terminal picker"
local SHOOTING_RANGE = "shooting_range"
local SELECTOR = "difficulty_selector"
local STEPPER = "difficulty_stepper"
local HAVOC_PREF = "tg_havoc_selected"

local _pickers = setmetatable({}, { __mode = "k" })

--------------------------------------------------------------------------------
-- DIFFICULTY LIST
--------------------------------------------------------------------------------

local function _havoc_entry(template, index)
	local entry = {}

	for key, value in pairs(template) do
		entry[key] = value
	end

	local color = cc.havoc.COLOR

	entry.name = "havoc_training"
	entry.index = index
	entry.display_name = cc.havoc.LABEL_KEY
	entry.loc_name = nil
	entry.icon = cc.havoc.ICON
	entry.digital_icon = cc.havoc.ICON
	entry.color = { color[1], color[2], color[3], color[4] }
	entry.is_unlocked = true
	entry.unlocks_at = 1
	entry.is_auric = false

	return entry
end

local function _attach(view)
	if view.get_difficulty_settings ~= nil then
		return
	end

	local vanilla = cc.danger_levels()

	if not vanilla then
		return
	end

	local levels, base_index = {}, nil

	for i = 1, #vanilla do
		local level = vanilla[i]

		if type(level) ~= "table" then
			return
		end

		levels[i] = level

		if type(level.challenge) == "number" and (not base_index or level.challenge >= vanilla[base_index].challenge) then
			base_index = i
		end
	end

	if not base_index then
		return
	end

	local havoc_index = #levels + 1

	levels[havoc_index] = _havoc_entry(vanilla[base_index], havoc_index)

	local picker = {
		levels = levels,
		havoc_index = havoc_index,
		base_index = base_index,
		provider = function()
			return levels
		end,
	}

	view.get_difficulty_settings = picker.provider
	_pickers[view] = picker
end

local function _detach(view, picker)
	if rawget(view, "get_difficulty_settings") == picker.provider then
		view.get_difficulty_settings = nil
	end

	_pickers[view] = nil
end

--------------------------------------------------------------------------------
-- SELECTOR
--------------------------------------------------------------------------------

local function _stepper_content(selector)
	local widgets = selector and selector._widgets_by_name
	local stepper = type(widgets) == "table" and widgets[STEPPER]
	local content = type(stepper) == "table" and stepper.content

	return type(content) == "table" and content or nil
end

local function _extend_stepper(selector, picker)
	local content = _stepper_content(selector)

	if not content or content.right_pressed_callback ~= nil then
		return
	end

	local count = #picker.levels

	picker.step_right = function()
		local danger = tonumber(content.danger) or 1

		if danger < count then
			content.danger = danger + 1
		end
	end

	content.right_pressed_callback = picker.step_right
end

local function _shrink_havoc_icon(selector, picker)
	local indicators = selector._difficulty_indicator_widgets
	local widget = type(indicators) == "table" and indicators[picker.havoc_index]
	local icon = type(widget) == "table" and type(widget.style) == "table" and widget.style.icon

	if type(icon) ~= "table" then
		return
	end

	local own = {}

	for key, value in pairs(icon) do
		own[key] = value
	end

	own.size = { 16, 16 }
	own.default_size = { 16, 16 }
	own.active_size = { 34, 34 }
	own.offset = { -17, -17, type(icon.offset) == "table" and icon.offset[3] or 51 }
	widget.style.icon = own
end

local function _after_initialize(selector, picker, ...)
	cc.guard(LABEL, _extend_stepper, selector, picker)
	cc.guard(LABEL, _shrink_havoc_icon, selector, picker)

	return ...
end

local function _remember_selection(view, picker)
	local selector = view:_element(SELECTOR)
	local index = selector and selector:get_current_selected_difficulty()

	if index == nil then
		return
	end

	local havoc = index == picker.havoc_index

	if (mod:get(HAVOC_PREF) or false) ~= havoc then
		mod:set(HAVOC_PREF, havoc, false)
	end
end

local function _restore_vanilla_selector(view, picker)
	local content = _stepper_content(view:_element(SELECTOR))

	if not content then
		return
	end

	if picker.step_right ~= nil and content.right_pressed_callback == picker.step_right then
		content.right_pressed_callback = nil
	end

	if (tonumber(content.danger) or 1) > picker.base_index then
		content.danger = picker.base_index
	end
end

TerminalPicker.release = function()
	for view, picker in pairs(_pickers) do
		cc.guard(LABEL, _restore_vanilla_selector, view, picker)
		_detach(view, picker)
	end
end

--------------------------------------------------------------------------------
-- HOOKS
--------------------------------------------------------------------------------

TerminalPicker.register_hooks = function()
	mod:hook("TrainingGroundsOptionsView", "on_enter", function(func, self, ...)
		if self.training_grounds_settings == SHOOTING_RANGE then
			cc.guard(LABEL, _attach, self)
		end

		return func(self, ...)
	end)

	mod:hook("TrainingGroundsOptionsView", "on_exit", function(func, self, ...)
		local picker = _pickers[self]

		if picker then
			cc.guard(LABEL, _remember_selection, self, picker)
			_detach(self, picker)
		end

		return func(self, ...)
	end)

	mod:hook("TrainingGroundsOptionsView", "_start_training_grounds", function(func, self, mechanism_context, danger_level, ...)
		local picker = _pickers[self]
		local havoc = picker ~= nil and danger_level == picker.havoc_index

		if havoc then
			danger_level = picker.base_index
		end

		cc.session.request_launch(mechanism_context, havoc)

		return func(self, mechanism_context, danger_level, ...)
	end)

	mod:hook("ViewElementMissionBoardDifficultySelector", "initialize_data", function(func, self, optional_difficulty_index, ...)
		local parent = rawget(self, "_parent")
		local picker = parent ~= nil and _pickers[parent]

		if not picker then
			return func(self, optional_difficulty_index, ...)
		end

		if mod:get(HAVOC_PREF) then
			optional_difficulty_index = picker.havoc_index
		end

		return _after_initialize(self, picker, func(self, optional_difficulty_index, ...))
	end)
end

return TerminalPicker

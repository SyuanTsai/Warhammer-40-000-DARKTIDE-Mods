local mod = get_mod("ScanMinigameHelper")

return {
	name = mod:localize("mod_name"),
	description = mod:localize("mod_description"),
	is_togglable = true,
	options = {
		widgets = {
			{
				setting_id = "scan_highlight",
				type = "checkbox",
				tooltip = "scan_highlight_tooltip",
				default_value = true,
			},
			{
				setting_id = "scan_through_walls",
				type = "checkbox",
				tooltip = "scan_through_walls_tooltip",
				default_value = true,
			},
			{
				setting_id = "scan_when",
				type = "dropdown",
				tooltip = "scan_when_tooltip",
				default_value = "objective",
				options = {
					{ text = "scan_when_objective", value = "objective" },
					{ text = "scan_when_equipped", value = "equipped" },
				},
			},
			{
				setting_id = "scan_auto",
				type = "checkbox",
				tooltip = "scan_auto_tooltip",
				default_value = false,
			},
			{
				setting_id = "toggle_auto_key",
				type = "keybind",
				tooltip = "toggle_auto_key_tooltip",
				default_value = {},
				keybind_trigger = "pressed",
				keybind_type = "function_call",
				function_name = "toggle_auto",
			},
			{
				setting_id = "auto_delay",
				type = "numeric",
				tooltip = "auto_delay_tooltip",
				default_value = 350,
				range = { 250, 1500 },
				decimals_number = 0,
			},
		},
	},
}

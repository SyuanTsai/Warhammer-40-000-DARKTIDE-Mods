local mod = get_mod("HavocFaction")

return {
    name = mod:localize("mod_name"),
    description = mod:localize("mod_description"),
    is_togglable = true,
    options = {
        widgets = {
            {
                setting_id = "show_when_unknown",
                type = "checkbox",
                default_value = true,
                tooltip = "show_when_unknown_desc",
            },
        },
    },
}

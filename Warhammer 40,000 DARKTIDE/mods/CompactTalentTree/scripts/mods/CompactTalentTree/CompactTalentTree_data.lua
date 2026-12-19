local mod = get_mod("CompactTalentTree")

return {
    name = mod:localize("mod_name"),
    description = mod:localize("mod_description"),
    is_togglable = true,
    options = {
        widgets = {
            {
                setting_id = "tree_density",
                type = "numeric",
                default_value = 0,
                range = { 0, 100 },
                step_size_value = 1,
                unit_text = "density_unit",
            },
        },
    },
}


local mod = get_mod("clear_smoke")

return {
    name = mod:localize("mod_name"),
    description = mod:localize("mod_description"),
    is_togglable = false,

    options = {
        widgets = {
            -- =====================================
            -- SMOKE GRENADE
            -- =====================================

            {
                setting_id = "smoke_grenade_group",
                type = "group",

                sub_widgets = {
                    {
                        setting_id = "remove_smoke",
                        type = "checkbox",
                        default_value = true,
                    },
                    {
                        setting_id = "show_radius",
                        type = "checkbox",
                        default_value = true,
                    },
                    {
                        setting_id = "pulse_effect",
                        type = "checkbox",
                        default_value = true,
                    },
                    {
                        setting_id = "color_r",
                        type = "numeric",
                        default_value = 255,
                        range = { 0, 255 },
                        decimals_number = 0,
                    },
                    {
                        setting_id = "color_g",
                        type = "numeric",
                        default_value = 255,
                        range = { 0, 255 },
                        decimals_number = 0,
                    },
                    {
                        setting_id = "color_b",
                        type = "numeric",
                        default_value = 255,
                        range = { 0, 255 },
                        decimals_number = 0,
                    },
                },
            },

            -- =====================================
            -- SANCTIFICATION GRENADE
            -- =====================================

            {
                setting_id = "sanctification_grenade_group",
                type = "group",

                sub_widgets = {
                    {
                        setting_id = "holy_remove_smoke",
                        type = "checkbox",
                        default_value = true,
                    },
                    {
                        setting_id = "holy_show_radius",
                        type = "checkbox",
                        default_value = true,
                    },
                    {
                        setting_id = "holy_pulse_effect",
                        type = "checkbox",
                        default_value = true,
                    },
                    {
                        setting_id = "holy_color_r",
                        type = "numeric",
                        default_value = 255,
                        range = { 0, 255 },
                        decimals_number = 0,
                    },
                    {
                        setting_id = "holy_color_g",
                        type = "numeric",
                        default_value = 255,
                        range = { 0, 255 },
                        decimals_number = 0,
                    },
                    {
                        setting_id = "holy_color_b",
                        type = "numeric",
                        default_value = 255,
                        range = { 0, 255 },
                        decimals_number = 0,
                    },
                },
            },
        },
    },
}

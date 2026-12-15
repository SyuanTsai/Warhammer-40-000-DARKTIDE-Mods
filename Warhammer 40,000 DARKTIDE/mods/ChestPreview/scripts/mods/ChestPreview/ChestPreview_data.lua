local mod = get_mod("ChestPreview")

-- As LightweightMarkers' options; DMF localizes each widget's title from its setting_id (options.lua, localize_generic_widget_data).
local function option(id, type, default_value, range)
    return { setting_id = id, type = type, tooltip = id .. "_tooltip", default_value = default_value, range = range }
end

local function checkbox(id) return option(id, "checkbox", true) end

return {
    name = mod:localize("mod_name"),
    description = mod:localize("mod_description"),
    is_togglable = true,
    allow_rehooking = true,
    options = { widgets = {
        option("max_distance", "numeric", 60, { 10, 200 }),
        option("marker_scale", "numeric", 65, { 50, 200 }),
        option("see_through_walls", "checkbox", false),
        { setting_id = "items", type = "group", sub_widgets = {
            checkbox("show_ammo"), checkbox("show_ammo_crates"), checkbox("show_grenades"), checkbox("show_medical"),
            checkbox("show_stimms"), checkbox("show_corruption"), checkbox("show_plasteel"), checkbox("show_diamantine"),
        } },
    } },
}

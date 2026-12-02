local TextUtils = require("scripts/utilities/ui/text")

return {
    legacy = {en = "Legacy"},
    loading_overlay_hotkey = {
        en = Localize("loc_a") .. ": " .. Localize("loc_b"),
    },
    localized_upper = {
        en = TextUtils.localize_to_upper("loc_x"),
    },
}

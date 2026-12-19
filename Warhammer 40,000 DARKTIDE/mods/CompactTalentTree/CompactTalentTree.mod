return {
    run = function()
        fassert(rawget(_G, "new_mod"), "Compact Talent Tree requires Darktide Mod Framework.")
        local path = "CompactTalentTree/scripts/mods/CompactTalentTree/CompactTalentTree"
        new_mod("CompactTalentTree", {
            mod_script = path,
            mod_data = path .. "_data",
            mod_localization = path .. "_localization",
        })
    end,
    packages = {},
}

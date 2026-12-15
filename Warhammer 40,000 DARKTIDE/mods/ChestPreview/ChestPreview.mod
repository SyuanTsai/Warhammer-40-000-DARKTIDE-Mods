return {
    version = "1.0.2",
    run = function()
        fassert(rawget(_G, "new_mod"), "`ChestPreview` encountered an error loading the Darktide Mod Framework.")

        new_mod("ChestPreview", {
            mod_script = "ChestPreview/scripts/mods/ChestPreview/ChestPreview",
            mod_data = "ChestPreview/scripts/mods/ChestPreview/ChestPreview_data",
            mod_localization = "ChestPreview/scripts/mods/ChestPreview/ChestPreview_localization",
        })
    end,
    packages = {},
}

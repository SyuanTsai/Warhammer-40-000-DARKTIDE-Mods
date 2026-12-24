return {
	run = function()
		fassert(rawget(_G, "new_mod"), "`HavocFaction` encountered an error loading the Darktide Mod Framework.")

		new_mod("HavocFaction", {
			mod_script       = "HavocFaction/scripts/mods/HavocFaction/HavocFaction",
			mod_data         = "HavocFaction/scripts/mods/HavocFaction/HavocFaction_data",
			mod_localization = "HavocFaction/scripts/mods/HavocFaction/HavocFaction_localization",
		})
	end,
	packages = {},
}

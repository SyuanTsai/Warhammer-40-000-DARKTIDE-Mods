return {
	run = function()
		fassert(rawget(_G, "new_mod"), "`ScanMinigameHelper` requires the Darktide Mod Framework.")

		new_mod("ScanMinigameHelper", {
			mod_script = "ScanMinigameHelper/scripts/mods/ScanMinigameHelper/ScanMinigameHelper",
			mod_data = "ScanMinigameHelper/scripts/mods/ScanMinigameHelper/ScanMinigameHelper_data",
			mod_localization = "ScanMinigameHelper/scripts/mods/ScanMinigameHelper/ScanMinigameHelper_localization",
		})
	end,
	require = { "dmf" },
	version = "2.0.0",
	packages = {},
}

local mod = get_mod("ScanMinigameHelper")
local path = "ScanMinigameHelper/scripts/mods/ScanMinigameHelper/"

local function import(file)
	return mod:io_dofile(path .. file)
end

local core = import("core")(mod, "MinigameHelper")

import("scan")(core)

-- File: uptime/scripts/mods/uptime/data/uptime_io.lua
local mod = get_mod("uptime"); if not mod then return end
local DMF = get_mod("DMF")
local json = mod:io_dofile("uptime/scripts/mods/uptime/libs/json")
local v1_migration = mod:io_dofile("uptime/scripts/mods/uptime/data/v1_to_v2")

-- ##### IO and OS functions #####
local _io = DMF:persistent_table("_io")
_io.initialized = _io.initialized or false
if not _io.initialized then
    _io = DMF.deepcopy(Mods.lua.io)
    _io.initialized = true
end

-- ##### Helper functions #####
local file_does_not_exist = {}
local file_too_large = {}

local max_history_entry_bytes = 3 * 1024 * 1024
local metadata_file_suffix = ".meta"
local skipped_oversized_files = {}

local history_relative_path = "/Fatshark/Darktide/uptime_history/"
local history_shell_path = '"%APPDATA%' .. history_relative_path:gsub("/", "\\"):gsub("\\+$", "") .. '"'
local history_cache_version = 1
local history_entries_cache = mod:get("uptime_history_entries")
local history_cache_complete = type(history_entries_cache) == "table"
    and mod:get("uptime_history_cache_version") == history_cache_version
local attempted_save_cache_scan = false

if type(history_entries_cache) ~= "table" then
    history_entries_cache = nil
end

local function make_path(file_name)
    return mod:appdata_path() .. file_name
end

local function make_metadata_path(file_name)
    return make_path(file_name .. metadata_file_suffix)
end

local function is_history_entry_file(file_name)
    return type(file_name) == "string" and string.match(file_name, "^%d+%.json$") ~= nil
end

local function legacy_history_compatibility_enabled()
    return mod.legacy_history_compatibility ~= false
end

-- Check if a file exists; preserve the error code for callers that need it.
local function file_exists(name)
    local file, err, code = _io.open(name, "r")
    if file then
        file:close()
        return true
    end

    return false, err, code
end

local function write_and_close(file, contents)
    local written, write_err = file:write(contents)
    local closed, close_err = file:close()

    if not written or not closed then
        return false, write_err or close_err
    end

    return true
end

local function file_size(path)
    local file = _io.open(path, "rb")
    if not file then
        return nil
    end

    local size = file:seek("end")
    file:close()

    return size
end

local function is_oversized_history_file(path)
    local size = file_size(path)

    return size and size > max_history_entry_bytes, size
end

local function echo_oversized_file_once(file_name, size)
    if skipped_oversized_files[file_name] then
        return
    end

    skipped_oversized_files[file_name] = true

    local size_mb = size and string.format("%.1f", size / 1024 / 1024) or "unknown"
    mod:echo("Uptime skipped oversized history file: " .. file_name .. " (" .. size_mb .. " MB).")
end

local function create_history_entry_metadata(entry, file_name, file_path)
    local meta_data = entry and entry.meta_data or {}
    local date_str = file_name and string.match(file_name, "^(%d+)") or nil
    local date = meta_data.date or tonumber(date_str)

    return {
        version = entry and entry.version or nil,
        file = file_name,
        file_path = file_path,
        file_size = file_path and file_size(file_path) or nil,
        date = date,
        mission_name = entry and entry.mission_name or meta_data.mission_name,
        meta_data = {
            mission_name = meta_data.mission_name,
            player = meta_data.player,
            account_id = meta_data.account_id,
            archetype = meta_data.archetype,
            mission_difficulty = meta_data.mission_difficulty,
            mission_modifier = meta_data.mission_modifier,
            date = date,
            note = meta_data.note,
            favourite = meta_data.favourite,
        },
        metadata_only = true,
    }
end

local function write_history_entry_metadata(entry, file_name, file_path)
    if not entry or not file_name or not file_path then
        return false
    end

    local metadata_path = make_metadata_path(file_name)
    local metadata_file = _io.open(metadata_path, "w+")

    if not metadata_file then
        return false
    end

    return write_and_close(metadata_file, json.encode(create_history_entry_metadata(entry, file_name, file_path)))
end

local function load_history_entry_metadata(file_name)
    local metadata_path = make_metadata_path(file_name)

    if not file_exists(metadata_path) then
        return nil
    end

    local metadata = nil
    for metadata_json in _io.lines(metadata_path) do
        if metadata then
            mod:echo("Received more than 1 line when loading metadata! Metadata file might be corrupted")
        else
            metadata = json.decode(metadata_json)
        end
    end

    if metadata then
        metadata.file = file_name
        metadata.file_path = make_path(file_name)
        metadata.metadata_only = true
    end

    return metadata
end

-- Get the path to the uptime history directory.
mod.appdata_path = function(self)
    local appdata = mod.lib.os.getenv("APPDATA")
    return appdata .. history_relative_path
end

-- Only called after opening a new history file fails with ENOENT.
mod.create_uptime_history_directory = function(self)
    return mod.lib.os.execute("mkdir " .. history_shell_path .. " 2>nul")
end

-- A cache is complete only after a successful directory scan. Do not trust
-- older caches for retention: they may have been built from saves alone.
local function normalize_history_cache(entries)
    local result, seen = {}, {}
    for _, name in pairs(entries or {}) do
        if is_history_entry_file(name) and not seen[name] then
            seen[name] = true
            result[#result + 1] = name
        end
    end
    return result
end

mod.get_history_entries_cache = function(self)
    return history_entries_cache
end

mod.set_history_entries_cache = function(self, entries)
    history_entries_cache = normalize_history_cache(entries)
    self:set("uptime_history_entries", history_entries_cache)
end

-- Run only for cache initialization, explicit refresh, or recovery. The
-- success marker distinguishes an empty readable directory from a failed scan.
local function scandir()
    local marker = "__UPTIME_SCAN_OK__"
    local command = "dir /b /a-d " .. history_shell_path .. " 2>nul && echo " .. marker
        .. " || (dir /a " .. history_shell_path .. " >nul 2>&1 && echo " .. marker .. ")"
    local pfile = _io.popen(command)
    if not pfile then
        return nil
    end

    local file_names = {}
    local scanned = false
    for line in pfile:lines() do
        if line:match("^%s*(.-)%s*$") == marker then
            scanned = true
        elseif is_history_entry_file(line) then
            file_names[#file_names + 1] = line
        end
    end
    pfile:close()

    return scanned and file_names or nil
end

local function refresh_history_cache()
    local file_names = scandir()
    if not file_names then
        return false
    end

    mod:set_history_entries_cache(file_names)
    if not history_cache_complete then
        history_cache_complete = true
        mod:set("uptime_history_cache_version", history_cache_version)
    end
    return true
end

-- Generate a file path for the current uptime history entry
mod.create_uptime_history_entry_path = function(self)
    local file_name = tostring(self:current_date()) .. ".json"
    return self:appdata_path() .. file_name, file_name
end

mod.current_date = function(self)
    return mod.lib.os.time(mod.lib.os.date("*t"))
end

mod.save_entry = function(self, entry)
    local path, file_name = self:create_uptime_history_entry_path()
    local entry_json = json.encode(entry)
    local file, err, code = _io.open(path, "w+")

    if not file and code == 2 then
        self:create_uptime_history_directory()
        file, err = _io.open(path, "w+")
    end

    if not file then
        mod:warning("Failed to open Uptime history file: %s (%s)", path, tostring(err))
        return false
    end

    local saved, write_err = write_and_close(file, entry_json)
    if not saved then
        mod:warning("Failed to write Uptime history file: %s (%s)", path, tostring(write_err))
        return false
    end

    if not write_history_entry_metadata(entry, file_name, path) then
        mod:warning("Failed to write Uptime history metadata: %s", file_name)
    end

    -- A new install may not have had a directory to scan at initialization.
    -- Allow one recovery scan after a successful save, not one per mission.
    if not history_cache_complete and not attempted_save_cache_scan then
        attempted_save_cache_scan = true
        refresh_history_cache()
    end

    local cache = self:get_history_entries_cache() or {}
    cache[#cache + 1] = file_name
    self:set_history_entries_cache(cache)

    if mod.delete_old_entries and history_cache_complete then
        self:enforce_history_limit(mod.number_of_save_files, file_name)
    end

    return true
end

local function clean_entry_note(note)
    note = tostring(note or "")
    note = note:gsub("[\r\n]", " "):gsub("^%s+", ""):gsub("%s+$", "")

    return note
end

mod.save_existing_entry = function(self, entry)
    if not entry or not entry.file_path then
        return false
    end

    if entry.metadata_only and entry.file then
        local full_entry = self:load_entry(entry.file)
        if not full_entry or full_entry == file_does_not_exist or full_entry == file_too_large then
            return false
        end

        local source_meta_data = entry.meta_data or {}
        local target_meta_data = full_entry.meta_data or {}
        full_entry.meta_data = target_meta_data
        target_meta_data.note = source_meta_data.note
        target_meta_data.favourite = source_meta_data.favourite

        return self:save_existing_entry(full_entry)
    end

    local file_name = entry.file
    local file_path = entry.file_path

    entry.file = nil
    entry.file_path = nil

    local entry_json = json.encode(entry)

    entry.file = file_name
    entry.file_path = file_path

    local file = _io.open(file_path, "w+")
    if not file then
        return false
    end

    file:write(entry_json)
    file:close()
    write_history_entry_metadata(entry, file_name, file_path)

    return true
end

mod.update_entry_note = function(self, entry, note)
    if not entry then
        return false
    end

    local meta_data = entry.meta_data
    if not meta_data then
        meta_data = {}
        entry.meta_data = meta_data
    end

    local cleaned_note = clean_entry_note(note)
    meta_data.note = cleaned_note ~= "" and cleaned_note or nil

    return self:save_existing_entry(entry)
end

mod.toggle_entry_favourite = function(self, entry)
    if not entry then return false end

    local meta_data = entry.meta_data
    if not meta_data then
        meta_data = {}
        entry.meta_data = meta_data
    end

    meta_data.favourite = not meta_data.favourite

    return self:save_existing_entry(entry)
end

-- Load uptime data from a file
function mod:load_entry(file_name)
    local path = make_path(file_name)

    if not file_exists(path) then
        mod:echo("Error: File not found: " .. path)
        return file_does_not_exist
    end

    local oversized, size = is_oversized_history_file(path)
    if oversized then
        echo_oversized_file_once(file_name, size)
        return file_too_large
    end

    local entry = nil
    for entry_json in _io.lines(path) do
        if entry then
            mod:echo("Received more than 1 line when loading file! Save file might be corrupted")
        else
            entry = json.decode(entry_json)
        end
    end

    if entry then
        entry.file = file_name
        entry.file_path = path
    else
        return nil
    end

    if not entry.version then
        local date_str = string.sub(file_name, 1, string.len(file_name) - 4)
        entry.date = v1_migration(entry, tonumber(date_str))
    end

    write_history_entry_metadata(entry, file_name, path)

    return entry
end

function mod:load_entry_metadata(file_name)
    if not is_history_entry_file(file_name) then
        return nil
    end

    local path = make_path(file_name)

    if not file_exists(path) then
        mod:echo("Error: File not found: " .. path)
        return file_does_not_exist
    end

    local metadata = load_history_entry_metadata(file_name)
    if metadata then
        return metadata
    end

    if legacy_history_compatibility_enabled() then
        local entry = self:load_entry(file_name)

        if entry == file_does_not_exist then
            return file_does_not_exist
        end

        if entry and entry ~= file_too_large then
            return load_history_entry_metadata(file_name) or create_history_entry_metadata(entry, file_name, path)
        end
    end

    return create_history_entry_metadata(nil, file_name, path)
end

-- A stale cache can be reconciled at most once per history-list request.
-- If reconciliation fails, return the entries that could still be loaded.
local function get_history_entries(load_entry, scan_dir)
    local refreshed = scan_dir or not history_cache_complete
    if refreshed then
        refresh_history_cache()
    end

    local function load_cached_entries()
        local entries = {}
        local missing = false
        local file_names = mod:get_history_entries_cache() or {}

        for _, name in pairs(file_names) do
            if is_history_entry_file(name) then
                local result = load_entry(mod, name)
                if result == file_does_not_exist then
                    missing = true
                elseif result and result ~= file_too_large then
                    entries[#entries + 1] = result
                end
            end
        end

        return entries, missing
    end

    local entries, missing = load_cached_entries()
    if missing and not refreshed and refresh_history_cache() then
        entries = load_cached_entries()
    end

    return entries
end

function mod:get_history_entries(scan_dir)
    return get_history_entries(self.load_entry, scan_dir)
end

function mod:get_history_metadata_entries(scan_dir)
    return get_history_entries(self.load_entry_metadata, scan_dir)
end

mod.enforce_history_limit = function(self, max_files, protected_file_name)
    if not history_cache_complete then
        return
    end

    max_files = tonumber(max_files) or 30
    local file_names = self:get_history_entries_cache() or {}
    local files_to_consider = {}
    local new_cache = {}

    for _, name in pairs(file_names) do
        local ts = is_history_entry_file(name) and tonumber(string.match(name, "^(%d+)"))
        if ts then
            local exists, _, code = file_exists(make_path(name))
            if not exists then
                -- Only discard confirmed missing files. Keep inaccessible files
                -- in the cache and never attempt to delete them during retention.
                if code ~= 2 then
                    new_cache[#new_cache + 1] = name
                end
            else
                local metadata = load_history_entry_metadata(name)
                if metadata and metadata.meta_data and metadata.meta_data.favourite then
                    new_cache[#new_cache + 1] = name
                else
                    files_to_consider[#files_to_consider + 1] = {
                        name = name,
                        ts = ts,
                        metadata = metadata,
                    }
                end
            end
        end
    end

    local count = #files_to_consider
    local to_delete = count - max_files
    if to_delete > 0 then
        table.sort(files_to_consider, function(a, b)
            return a.ts < b.ts
        end)
    end

    local deleted_count = 0
    for i = 1, count do
        local candidate = files_to_consider[i]
        local deleted = false

        -- Never sacrifice the newly saved entry to compensate for an older
        -- protected or undeletable entry.
        if deleted_count < to_delete and candidate.name ~= protected_file_name then
            local metadata = candidate.metadata
            local favourite = metadata and metadata.meta_data and metadata.meta_data.favourite

            if not metadata then
                if legacy_history_compatibility_enabled() then
                    local entry = self:load_entry(candidate.name)
                    -- Preserve oversized, missing or unreadable legacy entries:
                    -- their favourite status cannot safely be established.
                    if not entry or entry == file_too_large or entry == file_does_not_exist then
                        favourite = true
                    else
                        favourite = entry.meta_data and entry.meta_data.favourite
                    end
                else
                    favourite = true
                end
            end

            if not favourite then
                local removed, err = mod.lib.os.remove(make_path(candidate.name))
                if removed then
                    mod.lib.os.remove(make_metadata_path(candidate.name))
                    deleted = true
                    deleted_count = deleted_count + 1
                else
                    mod:warning("Failed to delete Uptime history file: %s (%s)", candidate.name, tostring(err))
                end
            end
        end

        if not deleted then
            new_cache[#new_cache + 1] = candidate.name
        end
    end

    self:set_history_entries_cache(new_cache)
end

-- Delete an entry and update the cache.
mod.delete_entry = function(self, entry)
    -- Only proceed if an entry is provided and it is NOT a favourite
    if not entry or not entry.file_path then
        return false
    end
    if entry.meta_data and entry.meta_data.favourite then
        return false
    end

    -- Try to remove the file
    if mod.lib.os.remove(entry.file_path) then
        if entry.file then
            mod.lib.os.remove(make_metadata_path(entry.file))
        end

        -- Update the cache to remove the deleted entry
        local cache = self:get_history_entries_cache()
        if cache then
            local new_cache = {}
            for _, cache_entry in pairs(cache) do
                if entry.file_path ~= make_path(cache_entry) then
                    new_cache[#new_cache + 1] = cache_entry
                end
            end
            self:set_history_entries_cache(new_cache)
        end
        return true
    end

    return false
end

-- Initialize or migrate the persistent cache at mod load, outside the
-- mission-end save path. An absent directory is recovered on the first save.
if history_cache_complete then
    history_entries_cache = normalize_history_cache(history_entries_cache)
else
    refresh_history_cache()
end

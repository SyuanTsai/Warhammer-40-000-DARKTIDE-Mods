local sample_interval, max_gap, flush_interval = 0.25, 1, 5

return function(utilities, rows)
    local mod = get_mod("Power_DI")
    mod.cache.player_coherency = {}

    local function flush()
        local state = mod.cache.player_coherency
        if not state.records then return end
        for character_id, record in pairs(state.records) do
            if record.seconds then
                local output = rows()
                output[#output + 1] = {player = character_id, player_name = record.name,
                    seconds_by_teammates = record.seconds}
                record.seconds = nil
            end
        end
        state.last_flush = state.time
    end

    local function sample(system, _, _, time)
        local state = mod.cache.player_coherency
        local previous_time = state.time
        if previous_time and time >= previous_time and time - previous_time < sample_interval then return end
        if not system._is_server and not Managers.state.unit_spawner:is_hot_join_sync_complete() then return end
        if not state.records then
            state.records, state.members, state.players = {}, {}, {}
            state.last_flush = time
        end
        state.time = time
        local elapsed = previous_time and time - previous_time or 0
        local members, players = state.members, state.players
        table.clear(members)
        table.clear(players)
        local owner_manager = Managers.state.player_unit_spawn
        local extensions = system._unit_to_extension_map
        for unit, extension in pairs(extensions) do
            local owner = owner_manager:owner(unit)
            if owner and owner.player_unit == unit and not extension.disabled then
                local data = ScriptUnit.has_extension(unit, "unit_data_system")
                local component = data and data:read_component("character_state")
                local name = component and component.state_name
                if not name or name == "dummy" or name == "none" then
                    members[unit] = "unknown"
                elseif name ~= "hogtied" and name ~= "dead" and name ~= "respawning" then
                    members[unit] = true
                    if owner:is_human_controlled() then players[unit] = owner end
                end
            end
        end
        for unit, owner in pairs(players) do
            local set = extensions[unit]:in_coherence_units()
            -- The native group includes self. An empty set is not proof of being alone.
            if set[unit] then
                local count, complete = 0, true
                for teammate in pairs(set) do
                    local eligible = members[teammate]
                    if eligible == "unknown" then complete = false; break end
                    if eligible and teammate ~= unit then count = count + 1 end
                end
                if complete then
                    local profile = owner:profile()
                    local character_id = profile and profile.character_id
                    local unit_id = character_id and utilities.get_unit_uuid(unit)
                    if unit_id then
                        local record = state.records[character_id]
                        if not record then record = {}; state.records[character_id] = record end
                        -- Only integrate two adjacent eligible observations of the same unit.
                        if elapsed > 0 and elapsed <= max_gap and record.time == previous_time and record.unit_id == unit_id then
                            local seconds = record.seconds
                            if not seconds then seconds = {}; record.seconds = seconds end
                            local bucket = tostring(record.count)
                            seconds[bucket] = (seconds[bucket] or 0) + elapsed
                        end
                        record.time, record.unit_id, record.count, record.name = time, unit_id, count, profile.name
                    end
                end
            end
        end
        if time - state.last_flush >= flush_interval then flush() end
    end

    return {sample = sample, flush = flush}
end

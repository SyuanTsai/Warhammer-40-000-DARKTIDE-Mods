local mod = get_mod("HavocFaction")

mod._info = {
    title   = "Havoc Faction",
    author  = "Huesos",
    date    = "2026/06/27",
    version = "1.1.0",
}
mod:info("Version " .. mod._info.version)

-- A Havoc order declares its enemy faction in order.blueprint.flags as a
-- "havoc-faction-*" string. It maps 1:1 to the breed sub_faction that spawns:
--   renegade = Scabs (Traitor Guard)
--   cultist  = Dregs
--   mixed    = both
-- Shared "chaos" units (poxwalkers, hounds, ogryns, monsters) spawn in every
-- mission regardless and are not part of the Scab/Dreg question.
local FACTION_BY_FLAG = {
    ["havoc-faction-renegade"] = "scabs",
    ["havoc-faction-cultist"]  = "dregs",
    ["havoc-faction-mixed"]    = "mixed",
}

-- Map a faction id to our label key. Accepts both the full flag
-- ("havoc-faction-renegade") and the bare sub_faction ("renegade") the vanilla
-- parser yields.
local _faction_key_from_id = function(id)
    if type(id) ~= "string" then
        return nil
    end

    local key = FACTION_BY_FLAG[id]
    if key then
        return key
    end

    if string.find(id, "renegade", 1, true) then
        return "scabs"
    elseif string.find(id, "cultist", 1, true) then
        return "dregs"
    elseif string.find(id, "mixed", 1, true) then
        return "mixed"
    end

    return nil
end

-- Locate the order's flag list. The view's order nests it under
-- blueprint.flags; backend summary/list objects may use data.* instead.
local _order_flags = function(order)
    if type(order) ~= "table" then
        return nil
    end

    local blueprint = order.blueprint
    if type(blueprint) == "table" and type(blueprint.flags) == "table" then
        return blueprint.flags
    end

    local data = order.data
    if type(data) == "table" then
        if type(data.flags) == "table" then
            return data.flags
        end

        local data_blueprint = data.blueprint
        if type(data_blueprint) == "table" and type(data_blueprint.flags) == "table" then
            return data_blueprint.flags
        end
    end

    if type(order.flags) == "table" then
        return order.flags
    end

    return nil
end

-- Returns the label key ("scabs"/"dregs"/"mixed") for an order, or nil.
local detect_faction_key = function(order)
    local flags = _order_flags(order)

    if not flags then
        return nil
    end

    for _, flag in pairs(flags) do
        if type(flag) == "string" and string.find(flag, "faction", 1, true) then
            local key = _faction_key_from_id(flag)

            if key then
                return key
            end
        end
    end

    return nil
end

-- Resolve the faction of the order shown in the Havoc play view.
local _faction_key_for_view = function(self)
    -- Primary: the vanilla parser reads factions straight from the order the
    -- view is displaying, so the label always matches what is on screen.
    if self._extract_havoc_flags_data then
        local ok, flags_data = pcall(self._extract_havoc_flags_data, self)

        if ok and type(flags_data) == "table" and type(flags_data.factions) == "table" then
            for faction_id in pairs(flags_data.factions) do
                local key = _faction_key_from_id(faction_id)

                if key then
                    return key
                end
            end
        end
    end

    -- Fallback: scan the raw order object.
    local order = self._parent and self._parent.havoc_order

    return detect_faction_key(order)
end

-- Append the faction label to the Havoc assignment map title.
-- _setup_current_havoc_mission_data rewrites header_title on every call, so
-- appending in a post-hook stays idempotent.
mod:hook_safe(CLASS.HavocPlayView, "_setup_current_havoc_mission_data", function(self)
    if not mod:is_enabled() then
        return
    end

    local widgets_by_name = self._widgets_by_name
    local widget = widgets_by_name and widgets_by_name.detail
    local content = widget and widget.content

    if not content or type(content.header_title) ~= "string" then
        return
    end

    local key = _faction_key_for_view(self)
    local label

    if key then
        label = mod:localize(key)
    elseif mod:get("show_when_unknown") then
        label = mod:localize("unknown")
    end

    if not label or label == "" then
        return
    end

    local suffix = "  [" .. label .. "]"

    if not string.find(content.header_title, suffix, 1, true) then
        content.header_title = content.header_title .. suffix
    end
end)

-- /havocfaction -- report the current Havoc assignment's faction on demand.
mod:command("havocfaction", mod:localize("cmd_faction_desc"), function()
    local havoc = Managers.data_service and Managers.data_service.havoc

    if not havoc then
        mod:echo(mod:localize("echo_not_ready"))

        return
    end

    havoc:summary():next(function(summary)
        -- Backend summary uses camelCase (`currentOrder`).
        local order = summary and (summary.currentOrder or summary.current_order)
        local key = order and detect_faction_key(order)

        if key then
            mod:echo(mod:localize("echo_faction_prefix") .. " " .. mod:localize(key))
        else
            mod:echo(mod:localize("echo_faction_none"))
        end
    end):catch(function()
        mod:echo(mod:localize("echo_error"))
    end)
end)

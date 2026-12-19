-- File: uptime\scripts\mods\uptime\libs\package_manager.lua
local mod = get_mod("uptime")
if not mod then
    return
end

local Archetypes = mod:original_require("scripts/settings/archetype/archetypes")
local loaded_packages = {}
local ready_packages = {}
local material_resources = {}
local texture_resources = {}

local MATERIAL_PREFIX = "content/ui/materials/"
local TEXTURE_PREFIX = "content/ui/textures/"
local TALENT_ICON_PREFIX = "content/ui/textures/icons/talents/"
local TALENT_FRAME_PREFIX = "content/ui/textures/frames/talents/nodes/"
local TALENT_GRADIENT_PREFIX = "content/ui/textures/color_ramps/talent_"
local TALENT_CONTAINER = "content/ui/materials/frames/talents/talent_icon_container"
local TALENT_VIEW_PACKAGE = "packages/ui/views/talent_builder_view/talent_builder_view"

local function starts_with(name, prefix)
    return type(name) == "string" and string.sub(name, 1, #prefix) == prefix
end

-- Keep the existing package-ID API for UptimeView. Cache negative lookups too:
-- many UI resources are provided by a larger package, not one of their own.
local function load_package(name)
    local id = loaded_packages[name]
    if id ~= nil then
        return id or nil
    end

    local manager = Managers.package
    if not manager then
        return nil
    end

    if not Application.can_get_resource("package", name) then
        loaded_packages[name] = false
        return nil
    end

    id = manager:load(name, "uptime", nil, true, false)
    loaded_packages[name] = id
    return id
end

mod.packages = mod.packages or {}

mod.packages.load_resource = function(name)
    if starts_with(name, "content/ui/") then
        return load_package(name)
    end
end

local function talent_bundle(name)
    if name == TALENT_CONTAINER or starts_with(name, TALENT_FRAME_PREFIX)
        or starts_with(name, TALENT_GRADIENT_PREFIX) then
        return TALENT_VIEW_PACKAGE
    end

    -- Vanilla TalentsService loads the archetype's talent package for these
    -- icons. Do not guess a bundle for arbitrary item/material paths.
    if starts_with(name, TALENT_ICON_PREFIX) then
        local archetype_name = string.match(name, "^content/ui/textures/icons/talents/([^/]+)/")
        local archetype = archetype_name and Archetypes[archetype_name]
        return archetype and archetype.talents_package_path
    end
end

local function resource_cache(name, resource_type)
    if resource_type == "material" and starts_with(name, MATERIAL_PREFIX) then
        return material_resources
    elseif resource_type == "texture" and starts_with(name, TEXTURE_PREFIX) then
        return texture_resources
    end
end

-- Request before drawing. The state belongs to the package cache, never to
-- saved loadout data. Unknown/unpackaged dynamic resources fail closed.
mod.packages.request_ui_resource = function(name, resource_type)
    local cache = resource_cache(name, resource_type)
    if not cache or not Managers.package then
        return
    end
    if cache[name] ~= nil then
        return
    end

    local package_name = name
    local id = load_package(package_name)
    if not id then
        package_name = talent_bundle(name)
        id = package_name and load_package(package_name)
    end

    cache[name] = id and { id = id, package_name = package_name, ready = false } or false
end

-- Visibility functions must never request packages or create GUI materials.
-- Only pending packages need an engine query; completed/invalid assets are
-- cached for the session, because Uptime deliberately retains its packages.
mod.packages.ui_resource_ready = function(name, resource_type)
    local cache = resource_cache(name, resource_type)
    local state = cache and cache[name]
    if not state then
        return false
    end
    if state.ready then
        return true
    end

    local package_name = state.package_name
    if not ready_packages[package_name] then
        local manager = Managers.package
        if not manager or not manager:has_loaded_id(state.id) then
            return false
        end
        ready_packages[package_name] = true
    end

    -- A loaded bundle does not by itself prove the named asset exists.
    if not Application.can_get_resource(resource_type, name) then
        cache[name] = false
        return false
    end

    state.ready = true
    return true
end

mod.packages.request_talent_resources = function(values)
    if not values or not starts_with(values.icon, TEXTURE_PREFIX) then
        return
    end
    local request = mod.packages.request_ui_resource
    request(values.icon, "texture")
    request(TALENT_CONTAINER, "material")
    request(values.gradient_map, "texture")
    request(values.frame, "texture")
    request(values.icon_mask, "texture")
end

mod.packages.talent_resources_ready = function(values)
    if not values then
        return false
    end
    local ready = mod.packages.ui_resource_ready
    return ready(values.icon, "texture")
        and ready(TALENT_CONTAINER, "material")
        and ready(values.gradient_map, "texture")
        and ready(values.frame, "texture")
        and ready(values.icon_mask, "texture")
end

mod.packages.unload_resource = function(name)
    -- Intentionally do nothing.
    --
    -- UptimeView widgets can still be referenced by UptimeView_ui_renderer when
    -- the view is destroyed. Releasing dynamically loaded icon packages here can
    -- therefore crash the engine with:
    --
    -- "Trying to unload resource ... that's used elsewhere by the engine"
    --
    -- Weapon-trait icons loaded by Uptime are kept for the rest of the game
    -- session instead.
end

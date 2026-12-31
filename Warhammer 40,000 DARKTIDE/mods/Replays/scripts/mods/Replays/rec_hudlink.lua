local mod = get_mod("Replays")

local C = mod.rec.const

local H = {}

local active = false
local focus_fn = nil
local meta_fn = nil
local profile_fn = nil
local installed = false
local invalidate_pending = false

local proxy_cache = setmetatable({}, { __mode = "k" })

H.proxy_overrides = setmetatable({}, { __mode = "k" })
H.proxy_reals = setmetatable({}, { __mode = "k" })
local row = nil
local spectator_camera = nil

local PANEL_CLASSES = {
	"HudElementTeamPlayerPanel",
	"HudElementPersonalPlayerPanel",
	"HudElementTeamPlayerPanelHub",
	"HudElementPersonalPlayerPanelHub",
}

local PlayerCompositions = nil
local team_installed = false
local injecting = false
local bridges = {}
local rows_fn = nil
local local_extensions = nil
local team_live = -1

H.literal_false = { special_active = true }
H.proxy_fields = {}

local function proxy_for(real, overrides)
	if not real then
		return nil
	end

	local by_overrides = proxy_cache[real]

	if not by_overrides then
		by_overrides = setmetatable({}, { __mode = "k" })
		proxy_cache[real] = by_overrides
	end

	local proxy = by_overrides[overrides]

	if proxy then
		return proxy
	end

	local bound = {}
	local fields = H.proxy_fields[overrides]

	proxy = setmetatable({}, {
		__index = function(_, key)
			if row ~= nil then
				local override = overrides[key]

				if override ~= nil and (override ~= false or H.literal_false[key]) then
					return override
				end

				local field = fields and fields[key]

				if field then
					return field(real)
				end
			end

			local value = real[key]

			if type(value) ~= "function" then
				return value
			end

			local fn = bound[key]

			if not fn then
				fn = function(_, ...)
					return value(real, ...)
				end

				bound[key] = fn
			end

			return fn
		end,
	})

	by_overrides[overrides] = proxy
	H.proxy_overrides[proxy] = overrides
	H.proxy_reals[proxy] = real

	return proxy
end

function H.run_ability_method(proxy, name, ...)
	local real = H.proxy_reals[proxy]

	if not real or type(rawget(real, "_equipped_abilities")) ~= "table" then
		return
	end

	local class = getmetatable(real)
	local method = class and class[name]

	if type(method) == "function" then
		C.handoff(method, proxy, ...)
	end
end

function H.real_method(name)
	return function(self, ...)
		local real = H.proxy_reals[self]
		local method = real and real[name]

		if type(method) ~= "function" then
			return nil
		end

		return method(self, ...)
	end
end

local function pct(value)
	if type(value) ~= "number" then
		return 0
	end

	return value / 1000
end

local health_overrides = {
	current_health_percent = function()
		return row and pct(row.health) or 0
	end,
	max_wounds = function()
		return row and row.wounds > 0 and row.wounds or 1
	end,
	max_health = function(self)
		return H.max_health(row, H.proxy_reals[self])
	end,
	wound_max_health = function(self)
		return H.max_health(row, H.proxy_reals[self])
	end,
	golden_health = function()
		return row and row.golden_health or 0
	end,
	max_golden_health = function()
		return row and row.max_golden_health or 0
	end,
	current_health = function(self)
		return H.current_health(row, H.proxy_reals[self])
	end,
	damage_taken = function(self)
		return H.damage_taken(row, H.proxy_reals[self])
	end,
	total_damage_taken = function(self)
		return H.damage_taken(row, H.proxy_reals[self])
	end,
	permanent_damage_taken = function(self)
		return H.permanent_damage(row, self)
	end,
	permanent_damage_taken_percent = function()
		return H.permanent_damage_percent(row)
	end,
	is_alive = function()
		return not (row and row.dead)
	end,
	is_dead = function()
		return row and row.dead or false
	end,
	current_health_permanent = H.real_method("current_health_permanent"),
	num_wounds = H.real_method("num_wounds"),
	health_depleted = H.real_method("health_depleted"),
	should_die = H.real_method("should_die"),
}

function H.toughness_values(r)
	if not r or type(r.max_toughness) ~= "number" or r.max_toughness <= 0 then
		return nil
	end

	local max = r.max_toughness
	local visual = r.max_toughness_visual

	if type(visual) ~= "number" or visual <= 0 then
		visual = max
	end

	local damage = (1 - pct(r.toughness)) * max
	local bonus = max - visual
	local shown_damage = math.min(math.max(damage - bonus, 0), damage)

	return max, visual, damage, 1 - shown_damage / visual
end

local toughness_overrides = {
	current_toughness_percent = function()
		return row and pct(row.toughness) or 0
	end,
	current_toughness_percent_visual = function()
		local _, _, _, shown = H.toughness_values(row)

		return shown or (row and pct(row.toughness)) or 0
	end,
	max_toughness = function()
		local max = H.toughness_values(row)

		return max or 0
	end,
	max_toughness_visual = function()
		local _, visual = H.toughness_values(row)

		return visual or 0
	end,
	toughness_damage = function()
		local _, _, damage = H.toughness_values(row)

		return damage or 0
	end,
	remaining_toughness = H.real_method("remaining_toughness"),
}

function H.material_icon_ability(ability)
	if type(ability) ~= "table" or ability.show_in_ability_hud then
		return ability
	end

	local texture_root = "content/ui/textures/"
	local material_root = "content/ui/materials/"
	local icon = ability.hud_icon

	if type(icon) ~= "string" or string.sub(icon, 1, #texture_root) ~= texture_root then
		return ability
	end

	local copy = {}

	for k, v in pairs(ability) do
		copy[k] = v
	end

	copy.hud_icon = material_root .. string.sub(icon, #texture_root + 1)

	return copy
end

H.abilities = { sheet = nil, focus = nil, cache = setmetatable({}, { __mode = "k" }) }

function H.abilities.resolve(profile)
	if type(profile) ~= "table" then
		return nil
	end

	local cached = H.abilities.cache[profile]

	if cached ~= nil then
		return cached or nil
	end

	H.abilities.sheet = H.abilities.sheet or require("scripts/utilities/character_sheet")

	local abilities = nil
	local destination = { passives = {}, coherency = {}, special_rules = {}, buff_template_tiers = {} }

	H.abilities.sheet.class_loadout(profile, destination, false, profile.talents, true)

	H.abilities.talent_faith[profile] = H.passive_faith_bonus(destination.passives)

	if destination.combat_ability or destination.grenade_ability then
		abilities = {
			combat_ability = destination.combat_ability,
			grenade_ability = H.material_icon_ability(destination.grenade_ability),
		}
	end

	H.abilities.cache[profile] = abilities or false

	return abilities
end

H.abilities.none = {}
H.abilities.talent_faith = setmetatable({}, { __mode = "k" })

function H.passive_faith_bonus(passives)
	H.buff_templates = H.buff_templates or require("scripts/settings/buff/buff_templates")

	local bonus = 0

	for _, names in pairs(passives) do
		for i = 1, #names do
			local template = H.buff_templates[names[i]]
			local stat = template and template.stat_buffs and template.stat_buffs.combat_ability_max_resource

			if type(stat) == "number" then
				bonus = bonus + stat
			end
		end
	end

	return bonus
end

function H.faith_regen(ability, max)
	return (ability.resource_regen_per_second or 0) + max * (ability.resource_regen_percent_per_second or 0)
end

function H.faith_base_cost(ability, max)
	return ability.resource_cost_per_use or (ability.resource_cost_percent_per_use or 0) * max
end

function H.faith(r, abilities, profile)
	local combat = abilities and abilities.combat_ability

	if not combat or combat.usage_cost_type ~= "resource" then
		return nil
	end

	local full = r and r.ability_full or 0
	local max = r and r.faith_max
	local cost, grenade_cost = 0, 0

	if max then
		cost = r.faith_cost or 0
		grenade_cost = r.faith_grenade_cost or 0
	else
		local grenade = abilities.grenade_ability

		max = (combat.max_resource or 0) + (profile and H.abilities.talent_faith[profile] or 0)
		cost = full > 0 and full / 100 * H.faith_regen(combat, max) or H.faith_base_cost(combat, max)
		grenade_cost = grenade and grenade.usage_cost_type == "resource" and H.faith_base_cost(grenade, max) or 0
	end

	if max <= 0 then
		return nil
	end

	local missing = full > 0 and math.min((r.ability_cd or 0) / full, 1) or 0

	return max, max * (1 - missing), cost, grenade_cost
end

function H.faith_for(r, abilities, profile, ability_type)
	local ability = abilities and abilities[ability_type]

	if not ability or ability.usage_cost_type ~= "resource" then
		return nil
	end

	local max, left, cost, grenade_cost = H.faith(r, abilities, profile)

	if not max then
		return nil
	end

	return max, left, ability_type == "grenade_ability" and grenade_cost or cost
end

function H.faith_missing(max, left)
	if left >= max then
		return 0, 0
	end

	return max - left, (max - left) / max
end
H.abilities.unblitzed = setmetatable({}, { __mode = "k" })

function H.abilities.blitz_icons_loaded(ability)
	if ability.show_in_ability_hud then
		return true
	end

	local icon, small = ability.hud_icon, ability.hud_icon_small

	if not icon or not small then
		H.ability_templates = H.ability_templates or require("scripts/settings/ability/ability_templates/ability_templates")

		local template = ability.ability_template and H.ability_templates[ability.ability_template]

		icon = icon or template and template.hud_icon
		small = small or template and template.hud_icon_small
	end

	local icon_ready = type(icon) ~= "string" or H.material_loadable(icon, true)
	local small_ready = type(small) ~= "string" or H.material_loadable(small, true)

	return icon_ready and small_ready
end

function H.abilities.all()
	local focus = H.abilities.focus

	if not focus then
		return H.abilities.none
	end

	local grenade = focus.grenade_ability

	if not grenade or H.abilities.blitz_icons_loaded(grenade) then
		return focus
	end

	local held = H.abilities.unblitzed[focus]

	if not held then
		held = { combat_ability = focus.combat_ability }
		H.abilities.unblitzed[focus] = held
	end

	return held
end

function H.abilities.one(_, ability_type)
	return H.abilities.focus and H.abilities.focus[ability_type] or nil
end

function H.abilities.equipped(_, ability_type)
	return H.abilities.focus and H.abilities.focus[ability_type] or nil
end

function H.abilities.max_charges(_, ability_type)
	local ability = H.abilities.focus and H.abilities.focus[ability_type]

	if ability and ability.usage_cost_type == "resource" then
		return 0
	end

	if ability_type == "combat_ability" and row and row.ability_max then
		return row.ability_max
	end

	local charges = ability and ability.max_charges

	if type(charges) ~= "number" then
		return 1
	end

	return charges
end

function H.full_cooldown(r, ability, profile, ability_type)
	local recorded = r and ability_type ~= "grenade_ability" and r.ability_full or 0

	if recorded > 0 then
		return recorded / 100
	end

	return H.cooldown_value(ability, profile)
end

function H.abilities.max_cooldown(_, ability_type)
	local ability = H.abilities.focus and H.abilities.focus[ability_type]

	return H.full_cooldown(row, ability, row and row.info and row.info.profile, ability_type)
end

function H.teammate_missing_charge(r, profile, ability_type)
	local faith_max, faith_left = H.faith_for(r, H.teammate_abilities(profile), profile, ability_type)

	if faith_max then
		return H.faith_missing(faith_max, faith_left)
	end

	if not r or ability_type == "grenade_ability" then
		return 0, 0
	end

	local full = H.full_cooldown(r, H.teammate_abilities(profile)[ability_type], profile, ability_type)
	local remaining = (r.ability_cd or 0) / 100

	if full <= 0 or remaining <= 0 then
		return 0, 0
	end

	local fraction = math.min(remaining / full, 1)

	return fraction * full, fraction
end

function H.cooldown_value(ability, profile)
	local base = ability and ability.cooldown

	if type(base) == "number" then
		return base
	end

	if type(base) ~= "table" then
		return 0
	end

	if profile and ability.cooldown_lerp_func then
		local value = ability.cooldown_lerp_func(profile, base.min, base.max)

		if value == value then
			return value
		end
	end

	if type(base.max) == "number" then
		return base.max
	end

	return 0
end

function H.abilities.pause_settings(_, ability_type)
	local ability = H.abilities.focus and H.abilities.focus[ability_type]

	return ability and ability.pause_resource_regen_settings or nil
end

function H.abilities.enabled()
	return true
end

H.abilities.override_names = {
	equipped_abilities = "all",
	equipped_ability = "one",
	ability_is_equipped = "equipped",
	max_ability_charges = "max_charges",
	max_ability_cooldown = "max_cooldown",
	ability_pause_cooldown_settings = "pause_settings",
	ability_pause_resource_regen_settings = "pause_settings",
	ability_enabled = "enabled",
}

H.FAITH_ROUNDING = 0.01
H.real_cost_per_use = H.real_method("get_ability_resource_cost_per_use")
H.real_enough_resource = H.real_method("has_enough_ability_resource")

function H.own_faith(ability_type)
	return H.faith_for(row, H.abilities.focus, row and row.info and row.info.profile, ability_type)
end

local ability_overrides = {
	remaining_ability_charges = function(_, ability_type)
		if not row then
			return 0
		end

		if ability_type == "grenade_ability" then
			return row.grenade_charges or 0
		end

		return row.ability_charges or 0
	end,
	remaining_ability_cooldown = function(_, ability_type)
		if not row or ability_type == "grenade_ability" then
			return 0
		end

		return (row.ability_cd or 0) / 100
	end,
	get_ability_resource_regen_progress = function(self, ability_type)
		H.run_ability_method(self, "get_ability_resource_regen_progress", ability_type)

		local faith_max, faith_left = H.own_faith(ability_type)

		if faith_max then
			return math.min(math.max(faith_left / faith_max, 0), 1)
		end

		if not row or ability_type == "grenade_ability" then
			return 1
		end

		local remaining = (row.ability_cd or 0) / 100

		if remaining <= 0 then
			return 1
		end

		local full = H.abilities.max_cooldown(nil, ability_type)

		if type(full) ~= "number" or full <= 0 then
			return 0
		end

		return math.min(math.max(1 - remaining / full, 0), 1)
	end,
	is_ability_resource_regen_paused = function()
		return false
	end,
	missing_ability_resource_until_next_charge = function(_, ability_type)
		local faith_max, faith_left = H.own_faith(ability_type)

		if faith_max then
			return H.faith_missing(faith_max, faith_left)
		end

		if not row or ability_type == "grenade_ability" then
			return 0, 0
		end

		local full = H.abilities.max_cooldown(nil, ability_type)
		local remaining = (row.ability_cd or 0) / 100

		if type(full) ~= "number" or full <= 0 or remaining <= 0 then
			return 0, 0
		end

		local fraction = math.min(remaining / full, 1)

		return fraction * full, fraction
	end,
	max_regen_time_for_ability_charge = function(_, ability_type)
		local faith_max, _, faith_cost = H.own_faith(ability_type)

		if faith_max then
			local regen = H.faith_regen(H.abilities.focus[ability_type], faith_max)

			return regen > 0 and faith_cost / regen or 0
		end

		local full = H.abilities.max_cooldown(nil, ability_type)

		return type(full) == "number" and full or 0
	end,
	get_ability_resource_cost_per_second = function()
		return 0
	end,
	max_ability_resource = function(_, ability_type)
		local faith_max = H.own_faith(ability_type)

		if faith_max then
			return faith_max
		end

		local full = H.abilities.max_cooldown(nil, ability_type)
		local charges = H.abilities.max_charges(nil, ability_type)

		return (type(full) == "number" and full or 0) * charges
	end,
	can_use_ability = function(_, ability_type)
		if not row then
			return false
		end

		local faith_max, faith_left, faith_cost = H.own_faith(ability_type)

		if faith_max then
			return faith_cost <= faith_left + H.FAITH_ROUNDING
		end

		if ability_type == "grenade_ability" then
			return (row.grenade_charges or 0) > 0
		end

		return (row.ability_charges or 0) > 0
	end,
	remaining_ability_resource = function(self, ability_type)
		local faith_max, faith_left = H.own_faith(ability_type)

		if faith_max then
			return faith_left
		end

		local full = self:max_regen_time_for_ability_charge(ability_type)
		local charges = self:remaining_ability_charges(ability_type)
		local resource = charges * full

		if ability_type ~= "grenade_ability" and charges < H.abilities.max_charges(nil, ability_type) then
			resource = resource + full - self:missing_ability_resource_until_next_charge(ability_type)
		end

		return resource
	end,
	remaining_ability_resource_percentage = H.real_method("remaining_ability_resource_percentage"),
	missing_ability_resource = H.real_method("missing_ability_resource"),
	missing_ability_charges = H.real_method("missing_ability_charges"),
	has_enough_ability_charge_percentage = H.real_method("has_enough_ability_charge_percentage"),
	uses_ability_charges = function(_, ability_type)
		local ability = H.abilities.focus and H.abilities.focus[ability_type]

		return ability ~= nil and (ability.usage_cost_type or "charges") == "charges"
	end,
	get_target_ability_resource_pool = function(_, ability_type)
		local focus = H.abilities.focus
		local pool = focus and focus[ability_type] and focus[ability_type].resource_pool_override

		return pool and focus[pool] and pool or ability_type
	end,
	get_ability_resource_cost_per_use = function(self, ability_type, ...)
		local faith_max, _, faith_cost = H.own_faith(ability_type)

		if faith_max then
			return faith_cost
		end

		return H.real_cost_per_use(self, ability_type, ...)
	end,
	has_enough_ability_resource = function(self, ability_type, resource_needed)
		local faith_max, faith_left = H.own_faith(ability_type)

		if faith_max then
			return resource_needed <= faith_left + H.FAITH_ROUNDING, resource_needed
		end

		return H.real_enough_resource(self, ability_type, resource_needed)
	end,
}

local slot_ammo_overrides = {
	slot_primary = { current_ammunition_clip = { 0, 0, 0, 0 }, current_ammunition_reserve = 0 },
	slot_secondary = { current_ammunition_clip = { 0, 0, 0, 0 }, current_ammunition_reserve = 0 },
}

local slot_ammo_known = {}

H.slot_special_overrides = {
	slot_primary = {},
	slot_secondary = {},
}

function H.fill_slot_special(slot, held, sound_heat)
	local special = H.slot_special_overrides[slot]
	local ammo = slot_ammo_overrides[slot]

	if not special or not ammo then
		return false
	end

	local active, charges, heat, heat_state, started = nil, nil, nil, nil, nil

	if type(held) == "table" then
		active = held.active == true
		charges = held.charges
		started = tonumber(held.since) and H.gameplay_clock() - ((tonumber(row and row.aim_clock) or held.since) - held.since) or nil
		heat = held.heat
		heat_state = held.heat_state or "idle"
	end

	if heat == nil and sound_heat ~= nil then
		heat = sound_heat
		heat_state = heat_state or "idle"
	elseif type(held) == "table" and heat == nil then
		heat = 0
	end

	special.special_active = active
	special.num_special_charges = charges
	special.overheat_current_percentage = heat
	special.overheat_state = heat_state
	special.special_active_start_t = started
	ammo.special_active = active
	ammo.num_special_charges = charges
	ammo.overheat_current_percentage = heat
	ammo.overheat_state = heat_state
	ammo.special_active_start_t = started

	return true
end

H.ammo_limits = {
	slot_primary = { max_clip = { 0, 0, 0, 0 }, in_use = { true, false, false, false } },
	slot_secondary = { max_clip = { 0, 0, 0, 0 }, in_use = { true, false, false, false } },
}

function H.fill_slot_ammo(slot, clip, reserve, counts)
	local held = slot_ammo_overrides[slot]

	if not held then
		return false
	end

	held.current_ammunition_clip[1] = clip or 0
	held.current_ammunition_reserve = reserve or 0

	local limits = H.ammo_limits[slot]
	local max_clip = counts and counts.max_clip
	local max_reserve = counts and counts.max_reserve

	if type(max_clip) == "number" and type(max_reserve) == "number" and (max_clip > 0 or max_reserve > 0) then
		limits.max_clip[1] = max_clip
		held.max_ammunition_clip = limits.max_clip
		held.max_ammunition_reserve = max_reserve
		held.current_ammunition_clips_in_use = limits.in_use
	else
		held.max_ammunition_clip = nil
		held.max_ammunition_reserve = nil
		held.current_ammunition_clips_in_use = nil
	end

	slot_ammo_known[slot] = true

	return true
end

local state_overrides = {
	state_name = "alive",
}

H.component_overrides = {
	inventory = {},
	weapon_action = {},
	alternate_fire = {},
	stamina = { current_fraction = 1 },
	warp_charge = { current_percentage = 0 },
	action_module_charge = { charge_level = 0, max_charge = 0 },
	block = { is_blocking = nil },
	sprint_character_state = { is_sprinting = nil },
	dodge_character_state = {},
	movement_state = {},
	slide_character_state = {},
	spread = { pitch = 0, yaw = 0 },
	recoil = { pitch_offset = 0, yaw_offset = 0 },
	sway = { offset_x = 0, offset_y = 0 },
	suppression = { spread_pitch = 0, spread_yaw = 0, time = 0, decay_time = 0 },
	weapon_tweak_templates = { recoil_template_name = "none", sway_template_name = "none" },
}

local function slot_is_weapon(name)
	return name == "slot_primary" or name == "slot_secondary"
end

local Breeds, Text, CombatFeedSettings
local feed_ready = nil

local WeaponTemplates

local function weapon_template(name)
	if not name then
		return nil
	end

	WeaponTemplates = WeaponTemplates or require("scripts/settings/equipment/weapon_templates/weapon_templates")

	return WeaponTemplates[name] or WeaponTemplates[string.match(name, "([^/]+)$") or name]
end

function H.item_weapon_template(item)
	if type(item) ~= "table" then
		return nil
	end

	return weapon_template(item.weapon_progression_template) or weapon_template(item.weapon_template) or weapon_template(item.name)
end

function H.recorded_loadout()
	return H.row_loadout(row)
end

function H.row_loadout(r)
	local info = r and r.info
	local profile = info and info.profile
	local loadout = profile and profile.loadout

	if type(loadout) ~= "table" then
		return nil
	end

	return loadout
end

H.loadout_slots = {
	slot_primary = true,
	slot_secondary = true,
	slot_grenade_ability = true,
	slot_combat_ability = true,
}

H.strict_icon_slots = {
	slot_grenade_ability = true,
	slot_combat_ability = true,
}

H.weapon_slots = {
	slot_primary = true,
	slot_secondary = true,
}

H.carry_slots = {
	slot_pocketable = true,
	slot_pocketable_small = true,
	slot_device = true,
}

H.carried_cache = {}
H.carried_retry = {}
H.retry_frames = 30
H.frame = 0
H.team_revision = 0
H.icon_claims = {}

function H.carried_name(slot_name)
	local carried = row and row.carried

	return carried and carried[slot_name] or nil
end

function H.teammate_carried_name(holder, slot_name)
	local r = holder and holder.row
	local carried = r and r.carried
	local name = carried and carried[slot_name]

	if name and H.carried_item_named(name) then
		return name
	end

	return nil
end

function H.focus_grenade_item()
	local focus = H.abilities.focus
	local ability = focus and focus.grenade_ability
	local name = type(ability) == "table" and ability.inventory_item_name

	if type(name) ~= "string" then
		return nil
	end

	return H.carried_item_named(name)
end

function H.fill_weapon_action(components)
	local action = components.weapon_action
	local alternate = components.alternate_fire
	local template = row.action_template

	action.template_name = type(template) == "string" and template or nil
	action.current_action_name = action.template_name and (row.action_name or "none") or nil
	alternate.is_active = row.alt_fire == true or nil
	components.movement_state.is_crouching = row.crouching == true or nil

	local charge = components.action_module_charge

	charge.charge_level = tonumber(row.charge) or 0
	charge.max_charge = tonumber(row.charge_max) or 0
end

function H.gameplay_clock()
	return Managers.time:time("gameplay")
end

function H.watched_weapon_extension()
	local unit = H.watched_body_unit()

	if not unit or not Unit.alive(unit) then
		return nil
	end

	local extension = ScriptUnit.has_extension(unit, "weapon_system")

	if not extension or rawget(extension, "__deleted") then
		return nil
	end

	return extension
end

function H.weapon_real(proxy)
	local real = H.proxy_reals[proxy]

	if real == nil then
		real = H.real_weapon
	end

	return real
end

function H.tweak_template(kind, name, own)
	if type(name) ~= "string" or name == "none" then
		return nil
	end

	local extension = H.watched_weapon_extension() or own

	if type(extension) ~= "table" or rawget(extension, "__deleted") then
		return nil
	end

	local resolve = extension._weapon_tweak_template

	if type(resolve) ~= "function" then
		return nil
	end

	local template = resolve(extension, kind, name)

	return type(template) == "table" and template or nil
end

function H.resting_spread()
	local template = weapon_template(row.action_template)

	if type(template) ~= "table" then
		return 0, 0
	end

	local alternate = row.alt_fire == true and rawget(template, "alternate_fire_settings") or nil
	local name = type(alternate) == "table" and rawget(alternate, "spread_template") or rawget(template, "spread_template")
	local spread = H.tweak_template("spread", name, H.real_weapon)
	local settings = spread and rawget(spread, row.crouching == true and "crouch_still" or "still")
	local continuous = type(settings) == "table" and rawget(settings, "continuous_spread") or nil

	if type(continuous) ~= "table" then
		return 0, 0
	end

	local pitch, yaw = rawget(continuous, "min_pitch"), rawget(continuous, "min_yaw")

	return type(pitch) == "number" and pitch or 0, type(yaw) == "number" and yaw or 0
end

function H.fill_aim(components)
	local spread = components.spread

	if row.aim_recorded then
		spread.pitch = tonumber(row.spread_pitch) or 0
		spread.yaw = tonumber(row.spread_yaw) or 0
	else
		spread.pitch, spread.yaw = H.resting_spread()
	end

	local recoil = components.recoil

	recoil.pitch_offset = tonumber(row.recoil_pitch) or 0
	recoil.yaw_offset = tonumber(row.recoil_yaw) or 0

	local sway = components.sway

	sway.offset_x = tonumber(row.sway_x) or 0
	sway.offset_y = tonumber(row.sway_y) or 0

	local suppression = components.suppression
	local held = row.suppression

	if type(held) == "table" and tonumber(held.decay) and held.decay > 0 then
		suppression.spread_pitch = tonumber(held.pitch) or 0
		suppression.spread_yaw = tonumber(held.yaw) or 0
		suppression.decay_time = held.decay
		suppression.time = H.gameplay_clock() - ((tonumber(row.aim_clock) or 0) - (tonumber(held.started) or 0))
	else
		suppression.spread_pitch = 0
		suppression.spread_yaw = 0
		suppression.decay_time = 0
		suppression.time = 0
	end

	local tweak = components.weapon_tweak_templates

	tweak.recoil_template_name = type(row.recoil_template) == "string" and row.recoil_template or "none"
	tweak.sway_template_name = type(row.sway_template) == "string" and row.sway_template or "none"
end

H.condition_params = {}
H.condition_components = {
	action_module_charge_component = "action_module_charge",
	alternate_fire_component = "alternate_fire",
	block_component = "block",
	character_state_component = "character_state",
	inventory_read_component = "inventory",
	lunge_character_state_component = "lunge_character_state",
	movement_state_component = "movement_state",
	sprint_character_state_component = "sprint_character_state",
	stamina_read_component = "stamina",
	warp_charge_component = "warp_charge",
	weapon_action_component = "weapon_action",
}

function H.hud_component(name)
	local extensions = local_extensions
	local unit_data = extensions and rawget(extensions, "unit_data")

	if type(unit_data) ~= "table" or type(name) ~= "string" then
		return nil
	end

	local read = unit_data.read_component

	if type(read) ~= "function" then
		return nil
	end

	return read(unit_data, name)
end

function H.watched_condition_params(params, wielded_slot)
	if type(params) ~= "table" then
		return params
	end

	local out = H.condition_params

	for key in pairs(out) do
		out[key] = nil
	end

	for key, value in pairs(params) do
		out[key] = value
	end

	for key, name in pairs(H.condition_components) do
		if out[key] ~= nil then
			out[key] = H.hud_component(name) or out[key]
		end
	end

	if out.inventory_slot_component ~= nil then
		out.inventory_slot_component = H.hud_component(wielded_slot) or out.inventory_slot_component
	end

	return out
end

H.weapon_overrides = {
	recoil_template = function(proxy)
		return H.tweak_template("recoil", H.component_overrides.weapon_tweak_templates.recoil_template_name, H.weapon_real(proxy))
	end,
	sway_template = function(proxy)
		return H.tweak_template("sway", H.component_overrides.weapon_tweak_templates.sway_template_name, H.weapon_real(proxy))
	end,
	condition_func_params = function(proxy, wielded_slot)
		return H.watched_condition_params(H.weapon_real(proxy):condition_func_params(wielded_slot), wielded_slot)
	end,
}

function H.sound_heat_for(slot)
	local heat = row and tonumber(row.heat_sound)
	local templates = heat and row.templates

	if not templates or not templates[slot] then
		return nil
	end

	local template = weapon_template(templates[slot])
	local hud = template and rawget(template, "hud_configuration")

	if type(hud) == "table" and rawget(hud, "uses_overheat") == true then
		return heat
	end

	return nil
end

function H.carried_item(slot_name)
	return H.carried_item_named(H.carried_name(slot_name))
end

function H.carried_item_named(name)
	if not name then
		return nil
	end

	local cached = H.carried_cache[name]

	if cached then
		return cached
	end

	local retry = H.carried_retry[name]

	if retry and H.frame < retry then
		return nil
	end

	local item = require("scripts/backend/master_items").get_item(name)

	if type(item) ~= "table" or not H.icon_is_loadable(item, true) then
		H.carried_retry[name] = H.frame + H.retry_frames

		return nil
	end

	H.carried_retry[name] = nil
	H.carried_cache[name] = item

	return item
end

H.icon_cache = {}
H.strict_icon_cache = {}

function H.icon_is_loadable(item, strict)
	if type(item) ~= "table" then
		return true
	end

	local template = H.item_weapon_template(item)

	if template and type(rawget(template, "hud_icon")) == "string" then
		return H.template_icons_ready(template, strict)
	end

	local icon = item.hud_icon

	if type(icon) ~= "string" then
		return not strict
	end

	local ammo_ready = not template or H.template_icons_ready(template, strict)

	return H.material_loadable(icon, strict) and ammo_ready
end

function H.template_icons_ready(template, strict)
	local icon = rawget(template, "hud_icon")
	local hud = rawget(template, "hud_configuration")
	local ammo_icon = type(hud) == "table" and rawget(hud, "hud_ammo_icon")
	local icon_ready = type(icon) ~= "string" or H.material_loadable(icon, strict)
	local ammo_ready = type(ammo_icon) ~= "string" or H.material_loadable(ammo_icon, strict)

	return icon_ready and ammo_ready
end

function H.material_loadable(icon, strict)
	local cache = strict and H.strict_icon_cache or H.icon_cache
	local cached = cache[icon]

	if cached == true or (cached ~= nil and not strict) then
		return cached
	end

	if strict and type(cached) == "number" and H.frame < cached then
		return false
	end

	local loadable = Application.can_get_resource("material", icon)

	if loadable then
		H.request_icon(icon)
	end

	if loadable or not strict then
		cache[icon] = loadable
	else
		cache[icon] = H.frame + H.retry_frames

		H.request_icon(icon)
	end

	return loadable
end

function H.request_icon(icon)
	if H.icon_claims[icon] ~= nil then
		return false
	end

	if not Application.can_get_resource("package", icon) then
		H.icon_claims[icon] = false

		return false
	end

	H.icon_claims[icon] = Managers.package:load(icon, "Replays_icons", nil)

	return true
end

function H.take_icon_claims()
	local claims = H.icon_claims

	H.icon_claims = {}
	H.icon_cache = {}
	H.strict_icon_cache = {}
	H.carried_cache = {}
	H.carried_retry = {}

	return claims
end

function H.recorded_item(slot_name)
	return H.row_item(row, slot_name)
end

function H.row_item(r, slot_name)
	if not H.loadout_slots[slot_name] then
		return nil
	end

	local loadout = H.row_loadout(r)
	local item = loadout and loadout[slot_name]
	local is_weapon = H.weapon_slots[slot_name] == true

	if is_weapon and type(item) == "table" then
		item = H.weapon_item_with_icon(item)
	end

	if type(item) ~= "table" or not H.icon_is_loadable(item, H.strict_icon_slots[slot_name] or is_weapon) then
		return nil
	end

	return item
end

function H.weapon_slot_recorded(slot_name)
	if not H.weapon_slots[slot_name] then
		return false
	end

	if H.recorded_loadout() then
		return true
	end

	local templates = row and row.templates

	return templates ~= nil and templates[slot_name] ~= nil
end

H.family_icons = {}
H.iconed_items = setmetatable({}, { __mode = "k" })
H.weapon_item_root = "content/items/weapons/player/"

function H.family_item_name(template)
	local name = type(template) == "table" and rawget(template, "name")
	local keywords = type(template) == "table" and rawget(template, "keywords")

	if type(name) ~= "string" then
		return nil
	end

	local kind = type(keywords) == "table" and keywords[1]
	local family = type(keywords) == "table" and keywords[2]
	local pattern = type(keywords) == "table" and keywords[3]

	if kind ~= "melee" and kind ~= "ranged" then
		return nil
	end

	if type(family) == "string" then
		family = string.gsub(family, "_", "")
	else
		family = string.match(name, "bot_(%a+)")
	end

	if type(family) ~= "string" or family == "" then
		return nil
	end

	if type(pattern) ~= "string" or not string.match(pattern, "^p%d+$") then
		pattern = "p1"
	end

	return H.weapon_item_root .. kind .. "/" .. family .. "_" .. pattern .. "_m1"
end

function H.family_icon(item)
	local template = H.item_weapon_template(item)
	local name = type(template) == "table" and rawget(template, "name")

	if type(name) ~= "string" then
		return nil
	end

	local known = H.family_icons[name]

	if known ~= nil then
		return known or nil
	end

	local icon = false
	local donor_name = H.family_item_name(template)
	local donor = donor_name and require("scripts/backend/master_items").get_item(donor_name)
	local donor_icon = type(donor) == "table" and donor.hud_icon

	if type(donor_icon) == "string" and donor_icon ~= "" then
		icon = donor_icon
	end

	H.family_icons[name] = icon

	return icon or nil
end

function H.weapon_item_with_icon(item)
	local icon = item.hud_icon

	if type(icon) == "string" and icon ~= "" then
		return item
	end

	local held = H.iconed_items[item]

	if held ~= nil then
		return held or nil
	end

	local family = H.family_icon(item)

	held = family and setmetatable({ hud_icon = family }, { __index = item }) or false
	H.iconed_items[item] = held

	return held or nil
end

H.visual_loadout_overrides = {
	weapon_template_from_slot = function(real, slot_name)
		if H.carry_slots[slot_name] then
			return H.item_weapon_template(H.carried_item(slot_name))
		end

		local item = H.recorded_item(slot_name)
		local template = H.item_weapon_template(item)

		if template then
			return template
		end

		if slot_name == "slot_grenade_ability" then
			template = H.item_weapon_template(H.focus_grenade_item())

			if template then
				return template
			end
		end

		local templates = row and row.templates

		template = templates and weapon_template(templates[slot_name])

		if template and H.template_icons_ready(template, true)
			and (rawget(template, "hud_icon") or H.visual_loadout_overrides.item_from_slot(real, slot_name)) then
			return template
		end

		if (H.loadout_slots[slot_name] and H.recorded_loadout()) or H.weapon_slot_recorded(slot_name) then
			return nil
		end

		local fallback = H.real_visual_loadout

		if fallback and fallback ~= real and fallback.weapon_template_from_slot then
			return fallback:weapon_template_from_slot(slot_name)
		end

		return nil
	end,
	item_from_slot = function(real, slot_name)
		local item = H.recorded_item(slot_name)

		if item then
			return item
		end

		if slot_name == "slot_grenade_ability" then
			item = H.focus_grenade_item()

			if item then
				return item
			end
		end

		if H.carry_slots[slot_name] then
			return H.carried_item(slot_name)
		end

		if H.weapon_slot_recorded(slot_name) then
			return nil
		end

		local fallback = H.real_visual_loadout

		if fallback and fallback ~= real and fallback.item_from_slot then
			return fallback:item_from_slot(slot_name)
		end

		return nil
	end,
}

H.visual_loadout_overrides.item_in_slot = function(self, slot_name)
	local item = H.visual_loadout_overrides.item_from_slot(self, slot_name)

	return type(item) == "table" and (item.item or item) or nil
end

H.visual_loadout_overrides.currently_wielded_slot = function(self)
	local wielded = rawget(H.component_overrides.inventory, "wielded_slot")

	if wielded ~= nil then
		return wielded
	end

	local real = H.proxy_reals[self]

	return real and real:currently_wielded_slot()
end

H.visual_loadout_overrides.is_wielding = function(self)
	return self:currently_wielded_slot() ~= self.NO_WIELDED_SLOT
end

local function feed_deps()
	if feed_ready ~= nil then
		return feed_ready
	end

	Breeds = require("scripts/settings/breed/breeds")
	Text = require("scripts/utilities/ui/text")
	CombatFeedSettings = require("scripts/ui/hud/elements/combat_feed/hud_element_combat_feed_settings")
	feed_ready = true

	return feed_ready
end

local DEFAULT_SLOT_COLOR = { 255, 255, 255, 255 }

H.slot_colors = {}
H.colors_by_info = setmetatable({}, { __mode = "k" })
H.panel_colors = setmetatable({}, { __mode = "k" })
H.color_tags = setmetatable({}, { __mode = "k" })
H.recolor_cache = {}

function H.slot_color(slot)
	if slot ~= 1 and slot ~= 2 and slot ~= 3 and slot ~= 4 then
		return nil
	end

	local color = H.slot_colors[slot]

	if not color then
		color = Color["player_slot_" .. slot](255, true)
		H.slot_colors[slot] = color
	end

	return color
end

function H.name_color_stale(info, slot)
	local name_slot = info.name_slot

	return name_slot ~= nil and slot ~= nil and name_slot ~= slot and not mod.rec.playback.names_restated()
end

function H.player_color(info, slot)
	local cached = info and H.colors_by_info[info]
	local name = info and info.name

	if cached and cached.name == name and cached.slot == slot then
		return cached.color
	end

	local r, g, b

	if type(name) == "string" and not H.name_color_stale(info, slot) then
		r, g, b = string.match(name, "{#color%((%d+),%s*(%d+),%s*(%d+)")
	end

	local color

	if r then
		color = { 255, math.min(255, tonumber(r)), math.min(255, tonumber(g)), math.min(255, tonumber(b)) }
	else
		color = H.slot_color(slot)
	end

	if color and type(name) == "string" then
		cached = cached or {}
		cached.name, cached.slot, cached.color = name, slot, color
		H.colors_by_info[info] = cached
	end

	return color
end

function H.color_tag(color)
	local tag = H.color_tags[color]

	if not tag then
		tag = string.format("{#color(%d,%d,%d)}", color[2], color[3], color[4])
		H.color_tags[color] = tag
	end

	return tag
end

function H.recolored(text, color, name)
	if type(text) ~= "string" or not color or not string.find(text, "{#color", 1, true) then
		return text
	end

	local tag = H.color_tag(color)
	local by_text = H.recolor_cache[tag]

	if not by_text then
		by_text = {}
		H.recolor_cache[tag] = by_text
	end

	local out = by_text[text]

	if not out then
		local line, rest = string.match(text, "^([^\n]*)(.*)$")

		line = string.gsub(line, "^{#color%([^%)]*%)}", tag)

		if name and name ~= "" then
			local escaped = string.gsub(name, "[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")

			line = string.gsub(line, "{#color%([^%)]*%)}" .. escaped, function()
				return tag .. name
			end)
		end

		out = line .. rest
		by_text[text] = out
	end

	return out
end

function H.named_speaker(localize, class_name, name)
	return function(self, key, ...)
		if key == class_name and name then
			return name
		end

		return localize(self, key, ...)
	end
end

H.plain_names = setmetatable({}, { __mode = "k" })

function H.plain_name(info)
	local name = info and H.plain_names[info]

	if not name and info and type(info.name) == "string" then
		name = string.gsub(info.name, "{#[^}]*}", "")
		H.plain_names[info] = name
	end

	return name
end

function H.stand_in_eid(player)
	local spectate = mod.rec.spectate

	if not spectate or type(player) ~= "table" then
		return nil
	end

	for eid, bot in pairs(spectate.bots) do
		if bot.player == player then
			return eid
		end
	end

	return nil
end

function H.own_info()
	if not H.own_entry then
		H.own_entry = mod.rec.playback.local_roster_entry()
	end

	return H.own_entry
end

function H.match_info(player)
	if type(player) ~= "table" then
		return nil
	end

	local bridge = H.bridge_for(player) or H.bridge_for_eid(H.stand_in_eid(player))

	if bridge then
		return bridge.info, bridge.slot
	end

	if player == H.identity.proxy then
		return H.identity.info, H.identity.slot
	end

	if player == Managers.player:local_player_safe(1) then
		local info = H.own_info()

		return info, info and info.slot
	end

	return nil
end

local function feed_name(eid)
	local meta = meta_fn and meta_fn(eid)

	if not meta then
		return nil, false
	end

	if meta.is_player then
		local info = meta.roster_index and profile_fn and profile_fn(meta.roster_index)
		local name = (info and info.name) or meta.player_name or mod:localize("player_unknown")
		local color = H.player_color(info, meta.slot) or DEFAULT_SLOT_COLOR

		return Text.apply_color_to_text(name, color), true
	end

	local breed = meta.name and Breeds[meta.name]

	if not breed or not breed.display_name then
		return nil, false
	end

	local color

	if breed.tags and CombatFeedSettings and CombatFeedSettings.colors_by_enemy_type then
		for tag, tag_color in pairs(CombatFeedSettings.colors_by_enemy_type) do
			if breed.tags[tag] then
				color = tag_color

				break
			end
		end
	end

	if not color then
		return nil, false
	end

	return Text.apply_color_to_text(Localize(breed.display_name), color), false
end

H.feed_queue = {}
H.feed_routes = {}
H.feed_limit = 16
H.feed_frames = 30

function H.feed_breed(eid)
	local meta = meta_fn and meta_fn(eid)

	if not meta or meta.is_player then
		return nil
	end

	local breed = meta.name and Breeds[meta.name]

	if not breed or breed.skip_kill_feed_announcement then
		return nil
	end

	local tags = breed.tags

	if tags and (tags.monster or tags.special or tags.elite) then
		return breed
	end

	return nil
end

function H.report_kill(attacker_eid, victim_eid)
	if not active or not feed_deps() then
		return
	end

	local killer = meta_fn and meta_fn(attacker_eid)
	local breed = killer and killer.is_player and H.feed_breed(victim_eid)

	if not breed then
		return
	end

	local queue = H.feed_queue

	if #queue >= H.feed_limit then
		table.remove(queue, 1)
	end

	queue[#queue + 1] = { attacker = attacker_eid, victim = victim_eid, breed = breed, frame = H.frame }
end

function H.feed_units(entry)
	local meta = meta_fn and meta_fn(entry.attacker)
	local play, spectate, puppets = mod.rec.playback, mod.rec.spectate, mod.rec.puppets
	local attacker = nil

	if meta and meta.is_viewer then
		attacker = play and play.local_unit
	elseif spectate and spectate.unit_for then
		attacker = spectate.unit_for(entry.attacker)
	end

	local victim = puppets and puppets.unit_of and puppets.unit_of(entry.victim)

	if attacker and victim and Unit.alive(attacker) and Unit.alive(victim) then
		return attacker, victim
	end

	return nil, nil
end

function H.feed_route(breed)
	local route = H.feed_routes[breed]

	if not route then
		route = {
			unit_data_system = {
				breed = function()
					return breed
				end,
				breed_name = function()
					return breed.name
				end,
			},
		}
		H.feed_routes[breed] = route
	end

	return route
end

function H.show_kill(element, entry)
	local compat = mod.rec.compat

	if not compat or not compat.swapped or not compat.in_ui then
		return false
	end

	local attacker, victim = H.feed_units(entry)

	if not attacker then
		return false
	end

	local routes = compat.routes
	local before = routes[victim]

	routes[victim] = H.feed_route(entry.breed)

	element:event_combat_feed_kill(attacker, victim)

	routes[victim] = before

	return true
end

function H.show_kill_text(entry)
	local killer, killer_is_player = feed_name(entry.attacker)
	local victim = feed_name(entry.victim)

	if not killer or not killer_is_player or not victim then
		return
	end

	local key = entry.breed.combat_feed_message or "loc_hud_combat_feed_kill_message"
	local text = Managers.localization:localize(key, true, { killer = killer, victim = victim })

	Managers.event:trigger("event_add_combat_feed_message", text)
end

function H.flush_kills(element)
	local queue = H.feed_queue

	for i = 1, #queue do
		local entry = queue[i]

		queue[i] = nil

		if H.frame - entry.frame <= H.feed_frames and not H.show_kill(element, entry) then
			H.show_kill_text(entry)
		end
	end
end

function H.install_kill_feed()
	mod.rec.playback.replay_hook(CLASS.HudElementCombatFeed, "update", function(func, self, ...)
		if H.feed_queue[1] then
			H.flush_kills(self)
		end

		return func(self, ...)
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementCombatFeed, "_get_unit_presentation_name", function(func, self, unit, ...)
		local text = func(self, unit, ...)
		local info, slot

		if active and unit then
			info, slot = H.match_info(Managers.state.player_unit_spawn:owner(unit))
		end

		local color = info and H.player_color(info, slot)

		if not color then
			return text
		end

		return H.recolored(text, color, H.plain_name(info))
	end)

	mod.rec.playback.replay_hook(CLASS.ConstantElementSubtitles, "_add_subtitle", function(func, self, currently_playing, ...)
		local unit = active and currently_playing and currently_playing.currently_playing_unit
		local spawn = unit and Managers.state.player_unit_spawn
		local info, slot

		if spawn and spawn:is_player_unit(unit) then
			info, slot = H.match_info(spawn:owner(unit))
		elseif active and currently_playing and currently_playing.replay_speaker then
			local bridge = H.bridge_for_eid(currently_playing.replay_speaker)

			if bridge then
				info, slot = bridge.info, bridge.slot
				self._localize = H.named_speaker(self._localize, currently_playing.replay_class_name, H.plain_name(info))
			end
		end

		H.speaker_color = info and H.player_color(info, slot)

		local result = func(self, currently_playing, ...)

		H.speaker_color = nil
		self._localize = nil

		return result
	end)

	mod.rec.playback.replay_hook(CLASS.ConstantElementSubtitles, "_display_text_line", function(func, self, text, ...)
		if H.speaker_color then
			text = H.recolored(text, H.speaker_color, nil)
		end

		return func(self, text, ...)
	end)
end

function H.permanent_damage(r, ext)
	if not r or type(r.corruption) ~= "number" then
		return 0
	end

	local max_health = 0

	if ext and ext.max_health then
		max_health = ext:max_health()
	end

	return r.corruption / 1000 * max_health
end

function H.permanent_damage_percent(r)
	if not r or type(r.corruption) ~= "number" then
		return 0
	end

	return r.corruption / 1000
end

H.bot_health_bonus = setmetatable({}, { __mode = "k" })

function H.bot_bonus_of(ext, buff_extension)
	local bonus = H.bot_health_bonus[ext]

	if bonus then
		return bonus
	end

	H.bot_spawning = H.bot_spawning or require("scripts/managers/bot/bot_spawning")
	H.buff_templates = H.buff_templates or require("scripts/settings/buff/buff_templates")

	local name = "bot_" .. H.bot_spawning.get_bot_config_identifier() .. "_buff"
	local template = H.buff_templates[name]
	local stats = template and template.stat_buffs

	bonus = stats and buff_extension:has_buff_using_buff_template(name) and stats.max_health_modifier or 0

	H.bot_health_bonus[ext] = bonus

	return bonus
end

function H.body_max_health(r)
	local spectate = mod.rec.spectate
	local unit = spectate and spectate.unit_for(r.eid) or r.is_local_player and H.local_player_unit() or nil

	if not unit or not Unit.alive(unit) then
		return nil
	end

	local ext = mod.rec.compat.raw(ScriptUnit.has_extension, unit, "health_system")
	local base = ext and rawget(ext, "_health")
	local buff_extension = ext and rawget(ext, "_buff_extension")

	if type(base) ~= "number" or not buff_extension then
		return nil
	end

	if rawget(ext, "_is_knocked_down") then
		return ext:max_health()
	end

	local stats = buff_extension:stat_buffs()
	local modifier = stats.max_health_modifier - H.bot_bonus_of(ext, buff_extension)

	return math.ceil(base * stats.max_health_multiplier * modifier)
end

function H.max_health(r, real)
	if r then
		local recorded = r.max_health

		if type(recorded) == "number" and recorded > 0 then
			return recorded
		end

		local body = H.body_max_health(r)

		if body then
			return body
		end
	end

	return real and real:max_health() or 0
end

function H.current_health(r, real)
	return (r and type(r.health) == "number" and r.health or 0) / 1000 * H.max_health(r, real)
end

function H.damage_taken(r, real)
	return H.max_health(r, real) - H.current_health(r, real)
end

function H.configure(get_focus_row, get_meta, get_profile, get_rows, get_unit)
	focus_fn = get_focus_row
	meta_fn = get_meta
	profile_fn = get_profile
	rows_fn = get_rows
	H.unit_of = get_unit
end

function H.drop_hud_camera(hud)
	if type(hud) ~= "table" then
		return 0
	end

	local dropped = 0

	if rawget(hud, "_camera") ~= nil then
		hud._camera = nil
		dropped = 1
	end

	local elements = rawget(hud, "_elements_array")

	if type(elements) ~= "table" then
		return dropped
	end

	for i = 1, #elements do
		local element = elements[i]

		if type(element) == "table" and rawget(element, "_player_camera") ~= nil then
			element._player_camera = nil
			dropped = dropped + 1
		end
	end

	return dropped
end

function H.drop_camera_caches()
	local ui = Managers.ui
	local main = ui and rawget(ui, "_hud")
	local spectator = ui and rawget(ui, "_spectator_hud")
	local dropped = H.drop_hud_camera(main) + H.drop_hud_camera(spectator)
	local known = H.hud_instance

	if known and known ~= main and known ~= spectator then
		dropped = dropped + H.drop_hud_camera(known)
	end

	return dropped
end

function H.is_hud_viewport(viewport_name)
	local ui = Managers.ui
	local main = ui and rawget(ui, "_hud")
	local spectator = ui and rawget(ui, "_spectator_hud")

	return viewport_name ~= nil and ((main and rawget(main, "_world_viewport_name") == viewport_name) or (spectator and rawget(spectator, "_world_viewport_name") == viewport_name)) or false
end

function H.hud_camera_answer(func, self, viewport_name, ...)
	local compat = mod.rec.compat

	if active and spectator_camera and compat and compat.in_ui and H.is_hud_viewport(viewport_name) then
		return spectator_camera
	end

	return func(self, viewport_name, ...)
end

function H.set_spectator_camera(camera)
	if spectator_camera == camera then
		return
	end

	spectator_camera = camera
	invalidate_pending = true

	H.drop_camera_caches()
end

function H.restore_hud()
	H.spectating = false

	H.apply_spectator_hud()
end

function H.set_active(value)
	local was = active

	active = value and true or false

	if not active then
		if was then
			H.release_buff_element()
			H.restore_local_dodge()
			H.restore_panel_identity()
			H.forget_world()
		end

		row = nil
		H.identity_swap = nil
		H.identity.real = nil
		H.identity.proxy = nil

		H.clear_team()
		H.clear_bosses()

		H.set_spectator_camera(nil)
	end

	if was ~= active then
		invalidate_pending = true
	end
end

function H.invalidate_hud_extensions()
	local hud = H.hud_instance

	if not hud then
		return
	end

	if rawget(hud, "_extensions") ~= nil then
		hud._extensions = nil
	end
end

function H.note_focus_change(profile)
	if profile == H.focus_profile then
		return false
	end

	H.focus_profile = profile

	H.invalidate_hud_extensions()
	H.refresh_level_text()

	return true
end

function H.restore_panel_identity()
	local data = H.panel_swap_data

	if data then
		data.player = H.panel_swap_real
		H.panel_swap_data = nil
		H.panel_swap_real = nil
	end
end

function H.refresh_level_text()
	local true_level = get_mod("true_level")

	if true_level and true_level.desynced then
		true_level.desynced("team_panel")
	end
end

function H.refresh()
	H.frame = H.frame + 1

	if not active or not focus_fn then
		row = nil

		return
	end

	row = focus_fn()

	if not row then
		return
	end

	H.abilities.focus = H.abilities.resolve(row.info and row.info.profile)

	local wielded = row.wielded
	local by_slot = type(row.slot_ammo) == "table" and row.slot_ammo or nil

	if wielded then
		H.fill_slot_ammo(wielded, row.clip, row.reserve, by_slot and by_slot[wielded])
	end

	if by_slot then
		for slot, counts in pairs(by_slot) do
			if slot ~= wielded then
				H.fill_slot_ammo(slot, counts.clip, counts.reserve, counts)
			end
		end
	end

	local specials = type(row.specials) == "table" and row.specials or nil

	for slot in pairs(H.slot_special_overrides) do
		H.fill_slot_special(slot, specials and specials[slot], H.sound_heat_for(slot))
	end

	state_overrides.state_name = row.state or (row.dead and "dead") or "walking"

	local components = H.component_overrides
	local inventory = components.inventory

	for slot in pairs(inventory) do
		inventory[slot] = nil
	end

	local loadout = H.recorded_loadout()

	if loadout then
		for slot in pairs(H.loadout_slots) do
			local item = loadout[slot]

			if H.recorded_item(slot) and type(item.name) == "string" then
				inventory[slot] = item.name
			end
		end
	end

	for slot in pairs(H.carry_slots) do
		inventory[slot] = H.carried_item(slot) and H.carried_name(slot) or "not_equipped"
	end

	for slot in pairs(H.strict_icon_slots) do
		if not H.recorded_item(slot) then
			local derived = slot == "slot_grenade_ability" and H.focus_grenade_item()

			inventory[slot] = derived and derived.name or "not_equipped"
		end
	end

	if type(row.wielded) == "string" then
		inventory.wielded_slot = row.wielded
	end

	H.fill_weapon_action(components)
	H.fill_aim(components)

	local dodge = components.dodge_character_state
	local movement = components.movement_state
	local slide = components.slide_character_state

	if type(row.dodge_max) == "number" then
		local used = row.dodge_max - (row.dodge_left or row.dodge_max)

		if used < 0 then
			used = 0
		end

		dodge.consecutive_dodges = used

		H.write_local_dodge(used, row.dodge_cooldown == true)

		local now = H.fixed_time()

		dodge.consecutive_dodges_cooldown = row.dodge_cooldown and (now + 1) or (now - 1)
		dodge.cooldown = row.dodge_cooldown and (now + 1) or (now - 1)
		movement.is_dodging = row.dodge_dodging
		movement.method = row.dodge_sliding and "sliding" or nil
		slide.was_in_dodge_cooldown = row.dodge_cooldown
	else
		dodge.consecutive_dodges = nil
		dodge.consecutive_dodges_cooldown = nil
		dodge.cooldown = nil
		movement.is_dodging = nil
		movement.method = nil
		slide.was_in_dodge_cooldown = nil
	end

	H.note_buff_revision()

	components.stamina.current_fraction = (row.stamina or 1000) / 1000
	components.warp_charge.current_percentage = (tonumber(row.peril) or 0) / 1000
	components.block.is_blocking = row.stamina_blocking or nil
	components.sprint_character_state.is_sprinting = row.stamina_sprinting or nil

	local focus_profile = row.info and row.info.profile

	H.note_focus_change(focus_profile)

	H.abilities.focus = H.abilities.resolve(focus_profile)

	for key, name in pairs(H.abilities.override_names) do
		ability_overrides[key] = H.abilities[name]
	end

	H.refresh_team()
end

H.buff_template_fallbacks = setmetatable({}, { __mode = "k" })

function H.buff_template_table(name)
	H.buff_templates = H.buff_templates or require("scripts/settings/buff/buff_templates")

	local real = H.buff_templates[name]

	if real and real.name ~= nil then
		return real
	end

	local key = real or name
	local stand_in = H.buff_template_fallbacks[key]

	if not stand_in then
		stand_in = { name = name }

		if real then
			stand_in.buff_category = real.buff_category
			stand_in.hud_icon = real.hud_icon
			stand_in.hud_icon_gradient_map = real.hud_icon_gradient_map
			stand_in.hud_priority = real.hud_priority
			stand_in.stack_hud_data_formatter = real.stack_hud_data_formatter
		end

		H.buff_template_fallbacks[key] = stand_in
	end

	return stand_in
end

H.buff_fakes = setmetatable({}, { __mode = "k" })

H.buff_reads = {
	component_index = true,
	remove_on_proc = true,
	remove_stack_on_proc = true,
	should_remove_stack = true,
	extra_duration = true,
	refresh_duration_on_remove_stack = true,
	need_to_sync_start_time = true,
	need_to_sync_extra_duration = true,
	buff_lerp_value = true,
	item_slot_name = true,
	additional_arguments = true,
	parent_buff_template = true,
	skip_send_active_time_rpc = true,
	player_id = true,
	active_start_time = true,
}

function H.buff_class(name)
	local class_name = H.buff_field(name, "class_name")
	local class = type(class_name) == "string" and rawget(require("scripts/settings/buff/buff_classes"), class_name) or nil

	return type(class) == "table" and class or require("scripts/extension_systems/buff/buffs/buff")
end

function H.buff_noop() end

H.buff_meta = {
	__index = function(fake, key)
		local method = fake.replays_class[key]

		if type(method) ~= "function" then
			return nil
		end

		return H.buff_reads[key] and method or H.buff_noop
	end,
}

function H.fake_buff(entry)
	local fake = H.buff_fakes[entry]

	if fake then
		return fake
	end

	local hud_data = {
		show = false,
		is_active = false,
		is_negative = false,
		force_negative_frame = false,
		show_stack_count = false,
		stack_count = 0,
		duration_progress = 1,
		hud_icon = nil,
		hud_icon_gradient_map = nil,
		hud_priority = nil,
		title = "",
		description = "",
	}

	local template_data = {}
	local template_context = { template_data = template_data, template_override_data = {} }

	fake = {
		__deleted = false,
		replays_entry = entry,
		replays_class = H.buff_class(entry.template),
		_template = H.buff_template_table(entry.template),
		_template_data = template_data,
		_template_context = template_context,
		_template_override_data = template_context.template_override_data,
		_should_remove_stack = false,
		_need_to_sync_start_time = false,
		_need_to_sync_extra_duration = false,
		has_hud = function() return true end,
		is_negative = function()
			return bit.band(entry.flags or 0, C.BUFF_FLAG.NEGATIVE) ~= 0
		end,
		template_name = function() return entry.template end,
		template = function() return H.buff_template_table(entry.template) end,
		instance_id = function() return entry.instance or 0 end,
		title = function()
			local key = H.buff_template_table(entry.template).title

			if type(key) == "string" then
				return Managers.localization:localize(key)
			end

			return entry.template
		end,
		description = function()
			local key = H.buff_template_table(entry.template).description

			if type(key) == "string" then
				return Managers.localization:localize(key)
			end

			return ""
		end,
		stack_count = function() return H.fake_buff_stacks(entry) end,
		stat_buff_stacking_count = function() return H.fake_buff_stacks(entry) end,
		visual_stack_count = function() return entry.stacks or 0 end,
		max_stacks = function() return H.buff_field(entry.template, "max_stacks") end,
		max_stacks_cap = function() return H.buff_field(entry.template, "max_stacks_cap") end,
		hud_priority = function() return H.buff_template_table(entry.template).hud_priority end,
		show_in_hud = function() return H.buff_template_table(entry.template).hud_priority ~= nil end,
		hud_icon = function() return H.buff_template_table(entry.template).hud_icon end,
		hud_icon_gradient_map = function() return H.buff_template_table(entry.template).hud_icon_gradient_map end,
		duration = function() return H.fake_buff_duration(entry) end,
		duration_progress = function() return (entry.progress or 255) / 255 end,
		start_time = function() return H.fake_buff_start_time(entry) end,
		inactive = function()
			return bit.band(entry.flags or 0, C.BUFF_FLAG.ACTIVE) == 0
		end,
		template_data = function() return template_data end,
		template_context = function()
			template_context.stack_count = H.fake_buff_stacks(entry)

			return template_context
		end,
		is_predicted = function() return false end,
		owner_unit = function() return nil end,
		finished = function() return false end,
		get_hud_data = function()
			local BUFF_FLAG = C.BUFF_FLAG
			local flags = entry.flags or 0
			local template = H.buff_template_table(entry.template)

			hud_data.show = bit.band(flags, BUFF_FLAG.SHOW) ~= 0
			hud_data.is_active = bit.band(flags, BUFF_FLAG.ACTIVE) ~= 0
			hud_data.is_negative = bit.band(flags, BUFF_FLAG.NEGATIVE) ~= 0
			hud_data.force_negative_frame = bit.band(flags, BUFF_FLAG.NEGATIVE_FRAME) ~= 0
			hud_data.show_stack_count = bit.band(flags, BUFF_FLAG.STACK_COUNT) ~= 0
			hud_data.stack_count = entry.stacks or 0
			hud_data.duration_progress = (entry.progress or 255) / 255

			hud_data.hud_icon = template.hud_icon or H.blessing_icon(entry.template)
			hud_data.hud_icon_gradient_map = template.hud_icon_gradient_map
			hud_data.hud_priority = template.hud_priority

			if not hud_data.hud_icon then
				hud_data.show = false
			end

			return hud_data
		end,
	}

	if H.buff_is_proc(entry.template) then
		fake._active_duration = function() return H.fake_proc_active_duration(entry) end
		fake.active_start_time = function() return H.fake_proc_active_start_time(entry) end
		fake.is_proc_active = function() return H.fake_proc_phase(entry) == "active" end
		fake.is_cooling_down = function() return H.fake_proc_phase(entry) == "cooling" end
	end

	setmetatable(fake, H.buff_meta)

	H.buff_fakes[entry] = fake

	return fake
end

function H.buff_clock()
	local time = Managers.time

	if time and time:has_timer("gameplay") then
		return time:time("gameplay")
	end

	return 0
end

function H.buff_field(name, field)
	if H.buff_templates == nil then
		H.buff_template_table(name)
	end

	local template = H.buff_templates and H.buff_templates[name]

	if type(template) ~= "table" then
		return nil
	end

	return rawget(template, field)
end

H.buff_proc_kind = {}

function H.buff_is_proc(name)
	local known = H.buff_proc_kind[name]

	if known == nil then
		known = false

		local class_name = H.buff_field(name, "class_name")

		if type(class_name) == "string" then
			local class = require("scripts/settings/buff/buff_classes")[class_name]

			known = type(class) == "table" and type(class._active_duration) == "function" and type(class.active_start_time) == "function"
		end

		H.buff_proc_kind[name] = known
	end

	return known
end

function H.fake_buff_duration(entry)
	local duration = H.buff_field(entry.template, "duration")

	if type(duration) ~= "number" then
		return nil
	end

	if H.buff_field(entry.template, "duration_per_stack") then
		duration = duration * math.max(entry.stacks or 1, 1)
	end

	return duration
end

function H.fake_buff_stacks(entry)
	return math.max(entry.stacks or 0, 1)
end

function H.fake_buff_start_time(entry)
	local duration = H.fake_buff_duration(entry)

	if not duration then
		return nil
	end

	local remaining = (entry.progress or 255) / 255

	if H.buff_field(entry.template, "inverse_duration_progress") then
		remaining = 1 - remaining
	end

	return H.buff_clock() - (1 - remaining) * duration
end

function H.fake_proc_active_duration(entry)
	local active = H.buff_field(entry.template, "active_duration")

	return type(active) == "number" and active or 0
end

function H.fake_proc_phase(entry)
	if H.buff_field(entry.template, "duration") ~= nil then
		return "active"
	end

	local progress = entry.progress or 255
	local cooldown = H.buff_field(entry.template, "cooldown_duration")

	if type(cooldown) == "number" then
		if bit.band(entry.flags or 0, C.BUFF_FLAG.ACTIVE) == 0 then
			return "cooling"
		end

		return progress < 255 and H.fake_proc_active_duration(entry) > 0 and "active" or "ready"
	end

	if H.fake_proc_active_duration(entry) > 0 and progress > 0 then
		return "active"
	end

	return "ready"
end

function H.fake_proc_active_start_time(entry)
	local now = H.buff_clock()
	local active = H.fake_proc_active_duration(entry)
	local cooldown = H.buff_field(entry.template, "cooldown_duration")
	local progress = (entry.progress or 255) / 255
	local phase = H.fake_proc_phase(entry)

	cooldown = type(cooldown) == "number" and cooldown or 0

	if phase == "active" then
		return now - (1 - progress) * active
	end

	if phase == "cooling" then
		return now - active - progress * cooldown
	end

	return now - active - cooldown
end

function H.buff_list_has(name, field, keyword)
	local list = H.buff_field(name, field)

	if type(list) ~= "table" then
		return false
	end

	for i = 1, #list do
		if list[i] == keyword then
			return true
		end
	end

	return false
end

function H.recorded_keyword(keyword)
	local held = row and row.is_local_player and row.buffs

	if type(held) ~= "table" then
		return nil
	end

	local known = nil

	for _, entry in pairs(held) do
		local name = entry.template

		if H.buff_list_has(name, "keywords", keyword) then
			return true
		end

		if H.buff_list_has(name, "conditional_keywords", keyword) then
			if bit.band(entry.flags or 0, C.BUFF_FLAG.ACTIVE) ~= 0 then
				return true
			end

			known = false
		end

		if H.buff_is_proc(name) then
			local phase = H.fake_proc_phase(entry)

			if H.buff_list_has(name, "proc_keywords", keyword) then
				if phase == "active" then
					return true
				end

				known = false
			end

			if H.buff_list_has(name, "inactive_keywords", keyword) then
				if phase ~= "active" then
					return true
				end

				known = false
			end

			if H.buff_list_has(name, "off_cooldown_keywords", keyword) then
				if phase ~= "cooling" then
					return true
				end

				known = false
			end
		end
	end

	return known
end

function H.buff_has_keyword(proxy, keyword)
	local known = H.recorded_keyword(keyword)

	if known ~= nil then
		return known
	end

	local real = H.proxy_reals[proxy]

	if real == nil or type(real.has_keyword) ~= "function" then
		return false
	end

	return real:has_keyword(keyword) and true or false
end

function H.recorded_talents(proxy)
	local profile = row and row.info and row.info.profile
	local talents = type(profile) == "table" and profile.talents

	if type(talents) == "table" then
		return talents
	end

	local real = H.proxy_reals[proxy]

	if real == nil then
		return nil
	end

	if type(real.talents) == "function" then
		return real:talents()
	end

	return rawget(real, "_talents")
end

H.buff_list = {}

function H.recorded_buffs()
	local held = row and row.is_local_player and row.buffs

	if type(held) ~= "table" then
		return nil
	end

	local list = H.buff_list

	for i = #list, 1, -1 do
		list[i] = nil
	end

	local chosen = H.buff_chosen

	for k in pairs(chosen) do
		chosen[k] = nil
	end

	for instance, entry in pairs(held) do
		entry.instance = instance

		local template = entry.template
		local current = chosen[template]

		if not current or instance < current.instance then
			chosen[template] = entry
		end
	end

	for _, entry in pairs(chosen) do
		list[#list + 1] = H.fake_buff(entry)
	end

	return list
end

H.blessing_icons = setmetatable({}, { __mode = "k" })

function H.blessing_icon(name)
	local profile = row and row.info and row.info.profile

	if type(profile) ~= "table" then
		return nil
	end

	local icons = H.blessing_icons[profile]

	if not icons then
		icons = H.profile_blessing_icons(profile)
		H.blessing_icons[profile] = icons
	end

	return icons[name]
end

function H.profile_blessing_icons(profile)
	local icons = {}
	local loadout = profile.loadout

	if type(loadout) ~= "table" then
		return icons
	end

	H.master_items = H.master_items or require("scripts/backend/master_items")
	H.weapon_trait_templates = H.weapon_trait_templates or require("scripts/settings/equipment/weapon_traits/weapon_trait_templates")

	local definitions = H.master_items.get_cached()

	if type(definitions) ~= "table" then
		return icons
	end

	for _, item in pairs(loadout) do
		if type(item) == "table" then
			H.add_blessing_icons(icons, definitions, item.traits)
			H.add_blessing_icons(icons, definitions, item.perks)
		end
	end

	return icons
end

function H.add_blessing_icons(icons, definitions, list)
	if type(list) ~= "table" then
		return
	end

	for i = 1, #list do
		local id = type(list[i]) == "table" and list[i].id
		local trait_item = id and definitions[id]
		local icon = trait_item and trait_item.icon_small
		local trait = trait_item and H.weapon_trait_templates[trait_item.trait]

		if type(icon) == "string" and icon ~= "" and type(trait) == "table" and type(trait.buffs) == "table" then
			for buff_name in pairs(trait.buffs) do
				icons[buff_name] = icon

				local child = H.buff_field(buff_name, "child_buff_template")

				if type(child) == "string" then
					icons[child] = icon
				end
			end
		end
	end
end

H.buff_views = setmetatable({}, { __mode = "k" })

function H.buff_view(real)
	local view = H.buff_views[real]

	if not view then
		view = { frame = -1, list = {}, stacking = {} }
		H.buff_views[real] = view
	end

	if view.frame == H.frame then
		return view
	end

	view.frame = H.frame

	local list = view.list
	local stacking = view.stacking

	for i = #list, 1, -1 do
		list[i] = nil
	end

	for k in pairs(stacking) do
		stacking[k] = nil
	end

	local recorded = H.recorded_buffs()

	if recorded then
		for i = 1, #recorded do
			local fake = recorded[i]
			local name = fake.replays_entry.template

			list[#list + 1] = fake

			if H.buff_field(name, "max_stacks") then
				stacking[name] = fake
			end
		end
	end

	local own = rawget(real, "_buffs")
	local own_stacking = rawget(real, "_stacking_buffs")

	if type(own) == "table" then
		for i = 1, #own do
			local buff = own[i]

			if type(buff) == "table" and not rawget(buff, "__deleted") and not buff:has_hud() then
				list[#list + 1] = buff

				local name = buff:template_name()

				if type(own_stacking) == "table" and rawget(own_stacking, name) == buff then
					stacking[name] = buff
				end
			end
		end
	end

	return view
end

function H.viewed_buffs(proxy)
	local real = H.proxy_reals[proxy]

	if real == nil then
		return H.recorded_buffs() or H.empty_buffs
	end

	return H.buff_view(real).list
end

H.buff_fields = {
	_buffs = function(real)
		return H.buff_view(real).list
	end,
	_buffs_by_index = function(real)
		return H.buff_view(real).list
	end,
	_stacking_buffs = function(real)
		return H.buff_view(real).stacking
	end,
}

function H.buff_query(name)
	return function(proxy, ...)
		local method = H.proxy_reals[proxy][name]

		if type(method) ~= "function" then
			return nil
		end

		return method(proxy, ...)
	end
end

H.BUFF_QUERIES = {
	"has_buff_using_buff_template",
	"has_buff_using_buff_templates",
	"has_buff_using_buff_template_with_owner",
	"has_active_buff_with_buff_template",
	"has_buff_id",
	"has_unique_buff_id",
	"current_stacks",
	"buff_start_time",
	"buff_duration_progress",
}

H.buff_overrides = {
	buffs = H.viewed_buffs,
	stat_buffs = function()
		return H.empty_buffs
	end,
	has_keyword = H.buff_has_keyword,
}

H.buff_query_overrides = {
	buffs = H.viewed_buffs,
	has_keyword = H.buff_has_keyword,
}

for i = 1, #H.BUFF_QUERIES do
	local name = H.BUFF_QUERIES[i]
	local query = H.buff_query(name)

	H.buff_overrides[name] = query
	H.buff_query_overrides[name] = query
end

function H.stance_buff_name()
	local ability = H.abilities.focus and H.abilities.focus.combat_ability
	local settings = ability and ability.pause_resource_regen_settings
	local tracked = settings and settings.duration_tracking_buff

	if type(tracked) == "table" then
		return tracked[1]
	end

	return tracked
end

function H.stance_progress(name)
	if not row or row.eid == nil or name ~= H.stance_buff_name() then
		return nil
	end

	local LS = mod.rec.levelstate
	local period = LS.period
	local now = row.buff_clock or 0
	local from, to = LS.stance_at(row.eid, math.floor(now / period))

	if not from or to <= from then
		return nil
	end

	local left = 1 - (now - from * period) / ((to - from) * period)

	return math.min(math.max(left, 0), 1)
end

H.real_current_stacks = H.buff_query("current_stacks")
H.real_duration_progress = H.buff_query("buff_duration_progress")

function H.stance_stacks(proxy, name, ...)
	local stacks = H.real_current_stacks(proxy, name, ...)

	if (stacks or 0) > 0 or not H.stance_progress(name) then
		return stacks
	end

	return 1
end

function H.stance_duration_progress(proxy, name, ...)
	if (H.real_current_stacks(proxy, name) or 0) > 0 then
		return H.real_duration_progress(proxy, name, ...)
	end

	return H.stance_progress(name) or H.real_duration_progress(proxy, name, ...)
end

H.buff_overrides.current_stacks = H.stance_stacks
H.buff_query_overrides.current_stacks = H.stance_stacks
H.buff_overrides.buff_duration_progress = H.stance_duration_progress
H.buff_query_overrides.buff_duration_progress = H.stance_duration_progress

H.proxy_fields[H.buff_overrides] = H.buff_fields
H.proxy_fields[H.buff_query_overrides] = H.buff_fields

H.talent_overrides = {
	talents = H.recorded_talents,
}

H.query_systems = {
	buff_system = H.buff_query_overrides,
	talent_system = H.talent_overrides,
}

function H.query_extension(system_name, real)
	local overrides = H.query_systems[system_name]

	if overrides == nil or not real then
		return nil
	end

	return proxy_for(real, overrides)
end

H.empty_buffs = {}

H.buff_wanted = {}
H.buff_chosen = {}
H.buff_present = {}

H.buff_elements_list = {}

function H.buff_elements()
	local out = H.buff_elements_list

	for i = #out, 1, -1 do
		out[i] = nil
	end

	local hud = H.hud_instance
	local elements = hud and rawget(hud, "_elements_array")

	if type(elements) ~= "table" then
		return out
	end

	for i = 1, #elements do
		local element = elements[i]

		if type(element) == "table" and type(rawget(element, "_active_buffs_data")) == "table" and element._add_buff and element._remove_buff_at_index then
			out[#out + 1] = element
		end
	end

	return out
end

function H.sync_buff_element(element, list)
	if rawget(element, "_syncronized") ~= true then
		return
	end

	local active = rawget(element, "_active_buffs_data")
	local wanted = H.buff_wanted

	for k in pairs(wanted) do
		wanted[k] = nil
	end

	for i = 1, #list do
		wanted[list[i]] = true
	end

	local present = H.buff_present

	for k in pairs(present) do
		present[k] = nil
	end

	for i = #active, 1, -1 do
		local data = active[i]
		local instance = data and data.buff_instance

		if data and not data.remove then
			if wanted[instance] then
				present[instance] = true
			else
				element:_remove_buff_at_index(i)
			end
		end
	end

	local player = rawget(element, "_player")

	for i = 1, #list do
		local instance = list[i]

		if not present[instance] then
			if player then
				element:event_player_buff_added(player, instance)
			else
				element:_add_buff(instance)
			end

			H.buff_order_pending[instance] = true
		end
	end
end

function H.sync_buff_elements(list)
	local elements = H.buff_elements()

	for i = 1, #elements do
		H.sync_buff_element(elements[i], list)
	end
end

H.buff_order_pending = setmetatable({}, { __mode = "k" })

function H.compare_buffs(a, b)
	if a.activated_time == b.activated_time then
		if a.hud_priority ~= b.hud_priority then
			if a.hud_priority and not b.hud_priority then
				return true
			end

			if not a.hud_priority and b.hud_priority then
				return false
			end

			return a.hud_priority < b.hud_priority
		end

		return a.start_index < b.start_index
	end

	return a.activated_time < b.activated_time
end

function H.restore_buff_order(element, t)
	local pending = H.buff_order_pending

	if next(pending) == nil or type(t) ~= "number" then
		return
	end

	local active_data = rawget(element, "_active_buffs_data")

	if type(active_data) ~= "table" then
		return
	end

	local clock = row and row.buff_clock
	local changed = false

	for i = 1, #active_data do
		local data = active_data[i]
		local instance = data and data.buff_instance

		if instance and pending[instance] and not data.remove then
			pending[instance] = nil

			local entry = rawget(instance, "replays_entry")
			local shown_at = entry and entry.shown_at

			if data.widget and shown_at and type(clock) == "number" then
				local age = clock - shown_at

				if age < 0 then
					age = 0
				end

				data.activated_time = t - age + (entry.instance or 0) * 1e-8
				changed = true
			end
		end
	end

	if changed then
		table.sort(active_data, H.compare_buffs)
	end
end

function H.is_replay_buff(buff_instance)
	return type(buff_instance) == "table" and rawget(buff_instance, "replays_entry") ~= nil
end

function H.install_buff_bar()
	mod.rec.playback.replay_hook(CLASS.HudElementPlayerBuffs, "event_player_buff_added", function(func, self, player, buff_instance, ...)
		if active and not H.is_replay_buff(buff_instance) then
			return
		end

		return func(self, player, buff_instance, ...)
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementPlayerBuffs, "event_player_buff_stack_added", function(func, self, player, buff_instance, ...)
		if active and not H.is_replay_buff(buff_instance) then
			return
		end

		return func(self, player, buff_instance, ...)
	end)

	mod.rec.playback.replay_hook_safe(CLASS.HudElementPlayerBuffs, "_update_buffs", function(self, t)
		if active then
			H.restore_buff_order(self, t)
		end
	end)
end

function H.note_buff_revision()
	H.sync_buff_elements(H.recorded_buffs() or H.empty_buffs)
end

function H.release_buff_element()
	local elements = H.buff_elements()

	for e = 1, #elements do
		local element = elements[e]
		local active = rawget(element, "_active_buffs_data")

		for i = #active, 1, -1 do
			local data = active[i]
			local instance = data and data.buff_instance

			if instance and rawget(instance, "replays_entry") and not data.remove then
				element:_remove_buff_at_index(i)
			end
		end

		element._syncronized = false
	end
end

function H.fixed_time()
	H.fixed_frame = H.fixed_frame or require("scripts/utilities/fixed_frame")

	return H.fixed_frame.get_latest_fixed_time()
end

function H.gameplay_time()
	return math.max(H.fixed_time(), Managers.time:time("gameplay"))
end

function H.local_dodge_component()
	local unit = H.local_unit()

	if not unit then
		return nil
	end

	local data = ScriptUnit.has_extension(unit, "unit_data_system")

	return data and data:write_component("dodge_character_state")
end

function H.write_local_dodge(used, on_cooldown)
	local component = H.local_dodge_component()

	if not component then
		return false
	end

	local now = H.gameplay_time()

	component.consecutive_dodges = used
	component.consecutive_dodges_cooldown = used > 0 and (now + 0.5) or (now - 1)
	component.cooldown = on_cooldown and (now + 0.1) or (now - 1)
	H.dodge_written = true

	return true
end

function H.restore_local_dodge()
	if not H.dodge_written then
		return
	end

	H.dodge_written = false

	local component = H.local_dodge_component()

	if component then
		component.consecutive_dodges = 0
		component.consecutive_dodges_cooldown = 0
		component.cooldown = 0
	end
end

function H.local_unit()
	local player = Managers.player:local_player_safe(1)

	return player and player.player_unit
end

function H.install_dodge_count()
	if H.dodge_count_installed then
		return
	end

	local Dodge = require("scripts/extension_systems/character_state_machine/character_states/utilities/dodge")

	H.dodge_count_installed = true

	mod.rec.playback.replay_hook(Dodge, "num_effective_dodges", function(func, unit, ...)
		if not active or not row then
			return func(unit, ...)
		end

		local max = row.dodge_max

		if type(max) ~= "number" or max ~= max or max <= 0 then
			return func(unit, ...)
		end

		if unit ~= H.local_unit() then
			return func(unit, ...)
		end

		return max
	end)

	mod.rec.playback.replay_hook(CLASS.PlayerUnitWeaponExtension, "dodge_template", function(func, self, ...)
		local unit = rawget(self, "_unit")

		if not active or unit == nil then
			return func(self, ...)
		end

		local body, slot = H.dodge_source(unit)
		local template, known = H.slot_dodge_template(body, slot)

		if not known then
			return func(self, ...)
		end

		if not template or body == unit then
			return template
		end

		local shift = Dodge.extra_consecutive_dodges(body) - Dodge.extra_consecutive_dodges(unit)

		if shift == 0 then
			return template
		end

		return H.shifted_dodge_template(template, shift)
	end)
end

function H.install_ability_ping()
	if H.ability_ping_installed then
		return
	end

	H.ability_ping_installed = true

	for i = 1, #H.ABILITY_PING_CLASSES do
		mod.rec.playback.replay_hook(CLASS[H.ABILITY_PING_CLASSES[i]], "_archetype_name", function(func, self, ...)
			local archetype = active and H.watched_archetype_name(self._player)

			if archetype then
				return archetype
			end

			return func(self, ...)
		end)
	end
end

function H.install_auspex_focus()
	if H.auspex_focus_installed then
		return
	end

	H.auspex_focus_installed = true

	mod.rec.playback.replay_hook(require("scripts/utilities/weapon/auspex"), "in_focus", function(func, player_unit, ...)
		if not active or not player_unit or ScriptUnit.has_extension(player_unit, "character_state_machine_system") then
			return func(player_unit, ...)
		end

		local r = row

		for _, bridge in pairs(H.teammate_bridges()) do
			if bridge.player.player_unit == player_unit then
				r = bridge.holder.row

				break
			end
		end

		return r ~= nil and r.state == "minigame"
	end)
end

H.dodge_shifted = setmetatable({}, { __mode = "k" })

function H.dodge_source(unit)
	if unit == H.local_unit() then
		if not row then
			return nil, nil
		end

		return H.dodge_body(), row.wielded
	end

	local spectate = mod.rec.spectate
	local eid = spectate and spectate.eid_of(unit)
	local meta = eid and meta_fn and meta_fn(eid)

	return unit, meta and meta.wielded
end

function H.dodge_body()
	local spectate = mod.rec.spectate
	local unit = spectate and row.eid and spectate.unit_for(row.eid) or row.is_local_player and H.local_unit() or nil

	return unit and Unit.alive(unit) and unit or nil
end

function H.slot_dodge_template(unit, slot)
	local extension = unit and type(slot) == "string" and ScriptUnit.has_extension(unit, "weapon_system")
	local weapons = extension and rawget(extension, "_weapons")
	local weapon = weapons and weapons[slot]

	if not weapon or not weapon.weapon_template then
		return nil, false
	end

	local name = weapon.weapon_template.dodge_template
	H.dodge_tweak = H.dodge_tweak
		or require("scripts/settings/equipment/weapon_templates/weapon_tweak_template_settings").template_types.dodge

	local templates = name and weapon.weapon_tweak_templates and weapon.weapon_tweak_templates[H.dodge_tweak]

	return templates and templates[name] or nil, true
end

function H.shifted_dodge_template(template, shift)
	local shifted = H.dodge_shifted[template]

	if not shifted then
		shifted = {}

		for key, value in pairs(template) do
			shifted[key] = value
		end

		H.dodge_shifted[template] = shifted
	end

	shifted.diminishing_return_start = (template.diminishing_return_start or 2) + shift

	return shifted
end

function H.recorded_stamina_max()
	local max = row and row.stamina_max

	if type(max) ~= "number" or max ~= max or max <= 0 then
		return nil
	end

	return max
end

function H.install_stamina_size()
	if H.stamina_size_installed then
		return
	end

	local Stamina = require("scripts/utilities/attack/stamina")

	H.stamina_size_installed = true

	mod.rec.playback.replay_hook(Stamina, "current_and_max_value", function(func, unit, component, template, ...)
		local ours = H.component_overrides.stamina

		if not active or (component ~= ours and H.proxy_overrides[component] ~= ours) then
			return func(unit, component, template, ...)
		end

		local max = H.recorded_stamina_max()

		if not max then
			return func(unit, component, template, ...)
		end

		local fraction = component.current_fraction or 0

		return max * fraction, max
	end)
end

function H.erase_hidden_meters(element, ui_renderer)
	local widgets = rawget(element, "_widgets")

	for i = 1, widgets and #widgets or 0 do
		local widget = widgets[i]

		if widget.dirty and not widget.visible then
			H.ui_widget = H.ui_widget or require("scripts/managers/ui/ui_widget")
			H.ui_widget.destroy(ui_renderer, widget)

			widget.alpha_multiplier = 0
		end
	end
end

H.crosshair_eye = {}

function H.crosshair_eye_position(unit, index)
	local eye = H.crosshair_eye

	if unit == eye.unit and index == 1 then
		return eye.position
	end

	return eye.real_position(unit, index)
end

function H.crosshair_eye_rotation(unit, index)
	local eye = H.crosshair_eye

	if unit == eye.unit and index == 1 then
		return eye.rotation
	end

	return eye.real_rotation(unit, index)
end

function H.crosshair_from_camera(func, dt, t, ui_hud, ui_renderer, current_x, current_y, pivot_position)
	local extensions = active and ui_hud:player_extensions()
	local first_person = extensions and extensions.first_person
	local camera = first_person and ui_hud:player_camera()
	local unit = camera and first_person:first_person_unit()

	if not unit then
		return func(dt, t, ui_hud, ui_renderer, current_x, current_y, pivot_position)
	end

	local eye = H.crosshair_eye

	eye.unit = unit
	eye.position = Camera.world_position(camera)
	eye.rotation = Camera.world_rotation(camera)
	eye.real_position = Unit.world_position
	eye.real_rotation = Unit.world_rotation
	Unit.world_position = H.crosshair_eye_position
	Unit.world_rotation = H.crosshair_eye_rotation

	local x, y = func(dt, t, ui_hud, ui_renderer, current_x, current_y, pivot_position)

	Unit.world_position = eye.real_position
	Unit.world_rotation = eye.real_rotation
	eye.unit = nil
	eye.position = nil
	eye.rotation = nil

	return x, y
end

function H.install()
	if installed then
		return
	end

	installed = true

	H.install_stamina_size()
	H.install_dodge_count()
	H.install_auspex_focus()
	H.install_ability_ping()
	H.install_buff_bar()

	mod.rec.playback.replay_hook(CLASS.UIHud, "get_all_player_extensions", function(func, self, player, output, ...)
		if active and H.bridge_for(player) then
			return H.teammate_extensions(player, output)
		end

		local result = H.raw_call(func, self, player, output, ...)

		if not active or not result then
			return result
		end

		H.note_local_extensions(result)

		result.health = proxy_for(result.health, health_overrides) or result.health
		result.toughness = proxy_for(result.toughness, toughness_overrides) or result.toughness
		result.ability = proxy_for(result.ability, ability_overrides) or result.ability
		result.unit_data = H.unit_data_proxy(result.unit_data) or result.unit_data
		result.visual_loadout = proxy_for(result.visual_loadout, H.visual_loadout_overrides) or result.visual_loadout
		result.buff = proxy_for(result.buff, H.buff_overrides) or result.buff
		result.first_person = H.first_person_proxy(result.first_person) or result.first_person
		result.weapon = proxy_for(result.weapon, H.weapon_overrides) or result.weapon

		return result
	end)

	mod.rec.playback.replay_hook(CLASS.UIHud, "get_player_extension", function(func, self, player, extension_name, ...)
		if active and H.bridge_for(player) then
			local set = H.teammate_extensions(player, nil)
			local field = H.extension_fields[extension_name]

			return set and field and set[field] or nil
		end

		local real = H.raw_call(func, self, player, extension_name, ...)

		if not active or not real then
			return real
		end

		if extension_name == "health_system" then
			return proxy_for(real, health_overrides) or real
		end

		if extension_name == "toughness_system" then
			return proxy_for(real, toughness_overrides) or real
		end

		if extension_name == "ability_system" then
			return proxy_for(real, ability_overrides) or real
		end

		if extension_name == "unit_data_system" then
			return H.unit_data_proxy(real) or real
		end

		if extension_name == "weapon_system" then
			return proxy_for(real, H.weapon_overrides) or real
		end

		if extension_name == "buff_system" then
			return proxy_for(real, H.buff_query_overrides) or real
		end

		if extension_name == "talent_system" then
			return proxy_for(real, H.talent_overrides) or real
		end

		return real
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementPersonalPlayerPanel, "draw", function(func, self, dt, t, ui_renderer, ...)
		if H.is_spectating() then
			if not rawget(self, "replays_panel_hidden") then
				self.replays_panel_hidden = true

				self:set_visible(false, ui_renderer, true)
			end

			return
		end

		if rawget(self, "replays_panel_hidden") then
			self.replays_panel_hidden = nil

			self:set_visible(true, ui_renderer, true)
		end

		return func(self, dt, t, ui_renderer, ...)
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementOvercharge, "_draw_widgets", function(func, self, dt, t, input_service, ui_renderer, ...)
		H.erase_hidden_meters(self, ui_renderer)

		return func(self, dt, t, input_service, ui_renderer, ...)
	end)

	H.install_kill_feed()

	mod.rec.playback.replay_hook(CLASS.HudElementTeamPanelHandler, "_align_panels", function(func, self, ...)
		if active then
			H.extend_panel_stack(self)
		end

		return func(self, ...)
	end)

	mod:hook_safe(CLASS.UIHud, "destroy", function(self)
		if H.hud_instance == self then
			H.hud_instance = nil
		end
	end)

	mod:hook_safe(CLASS.UIHud, "_update_element_visibility", function(self)
		H.hud_instance = self

		local group = rawget(self, "_current_group_name")

		if group ~= H.seen_group then
			H.seen_group = group
			H.spectator_applied = nil
			H.spectator_saved = nil
		end
	end)

	mod.rec.playback.replay_hook(CLASS.GameModeManager, "player_time_until_spawn", function(func, self, player, ...)
		if active then
			local recorded = H.respawn_time_for(player)

			if recorded then
				return recorded
			end
		end

		return func(self, player, ...)
	end)

	mod.rec.playback.replay_hook(CLASS.UIHud, "player", function(func, self, ...)
		if H.identity_swap then
			return H.identity_swap
		end

		return func(self, ...)
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementPersonalPlayerPanel, "_load_portrait_icon", function(func, self, ...)
		if active then
			H.clear_added_portrait(self)
		end

		return func(self, ...)
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementPersonalPlayerPanel, "_update_player_features", function(func, self, dt, t, player, ui_renderer, ...)
		local stand_in = active and H.focus_identity(player) or nil

		if active then
			H.refresh_name_prefix(self, stand_in or player)
		end

		if not stand_in then
			return func(self, dt, t, player, ui_renderer, ...)
		end

		H.identity_swap = stand_in

		func(self, dt, t, stand_in, ui_renderer, ...)

		H.identity_swap = nil
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementPlayerAbilityHandler, "update", function(func, self, ...)
		local stand_in = active and H.focus_identity(self._parent:player()) or nil

		if not stand_in then
			return func(self, ...)
		end

		H.identity_swap = stand_in

		func(self, ...)

		H.identity_swap = nil
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementPlayerAbilityHandler, "_player_scan", function(func, self, ...)
		local stand_in = H.identity_swap

		if not stand_in then
			return func(self, ...)
		end

		H.identity_swap = nil

		func(self, ...)

		H.identity_swap = stand_in
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementTeamPanelHandler, "update", function(func, self, ...)
		H.restore_panel_identity()

		local by_id = active and rawget(self, "_player_panel_by_unique_id")
		local my_id = by_id and rawget(self, "_my_unique_id")
		local data = my_id and by_id[my_id]
		local stand_in = data and H.focus_identity(data.player)

		if not stand_in then
			return func(self, ...)
		end

		local real_player = data.player

		data.player = stand_in
		H.panel_swap_data = data
		H.panel_swap_real = real_player

		func(self, ...)
	end)

	mod.rec.playback.replay_hook(CLASS.UIHud, "player_camera", function(func, self, ...)
		if active and spectator_camera then
			return spectator_camera
		end

		return func(self, ...)
	end)

	mod.rec.playback.replay_hook(require("scripts/ui/utilities/crosshair"), "position", H.crosshair_from_camera)

	mod.rec.playback.replay_hook(CLASS.CameraManager, "has_camera", H.hud_camera_answer)
	mod.rec.playback.replay_hook(CLASS.CameraManager, "camera", H.hud_camera_answer)

	mod.rec.playback.replay_hook(CLASS.UIHud, "update", function(func, self, ...)
		if active and spectator_camera then
			local current = mod.rec.playback.spectator_camera()

			if current ~= spectator_camera then
				H.set_spectator_camera(current)
			end
		end

		if invalidate_pending then
			invalidate_pending = false

			self._extensions = nil
			self._camera = nil

			local elements = self._elements_array

			for i = 1, elements and #elements or 0 do
				local element = elements[i]

				if rawget(element, "_extensions") then
					element._extensions = nil
				end

				if rawget(element, "_player_camera") then
					element._player_camera = nil
				end

				local panels = rawget(element, "_player_panels") or rawget(element, "_panels")

				if type(panels) == "table" then
					for _, panel in pairs(panels) do
						if type(panel) == "table" and rawget(panel, "_extensions") then
							panel._extensions = nil
						end
					end
				end
			end
		end

		local compat = mod.rec.compat

		if compat and compat.hud then
			return compat.hud(func, self, ...)
		end

		return func(self, ...)
	end)

	for i = 1, #PANEL_CLASSES do
		mod.rec.playback.replay_hook(CLASS[PANEL_CLASSES[i]], "_player_extensions", function(func, self, player, ...)
			if active then
				local set = H.teammate_extensions(player, nil)

				if set then
					self._player_unit = player.player_unit
					self._extensions = set

					return set
				end
			end

			return H.raw_call(func, self, player, ...)
		end)

		mod.rec.playback.replay_hook(CLASS[PANEL_CLASSES[i]], "_set_speaking", function(func, self, speaking, ...)
			if active then
				speaking = mod.rec.voice.is_player_speaking(self._player)
				self._is_player_speaking = speaking
			end

			return func(self, speaking, ...)
		end)

		mod.rec.playback.replay_hook(CLASS[PANEL_CLASSES[i]], "_draw_widgets", function(func, self, ...)
			local widget = self._widgets_by_name and self._widgets_by_name.player_name
			local info, slot

			if widget and active then
				info, slot = H.match_info(self._player)
			end

			local color = info and H.player_color(info, slot)

			if not color then
				return func(self, ...)
			end

			if H.panel_colors[self] ~= color then
				H.panel_colors[self] = color
				widget.dirty = true
			elseif not widget.dirty then
				return func(self, ...)
			end

			local content = widget.content
			local text = content.text

			content.text = H.recolored(text, color, H.plain_name(info))

			func(self, ...)

			content.text = text
		end)
	end

	mod.rec.playback.replay_hook(CLASS.HudElementWorldMarkers, "_draw_markers", function(func, self, ...)
		local swapped = H.recolor_nameplates(self._markers_by_type)

		func(self, ...)

		if swapped > 0 then
			H.restore_nameplates(swapped)
		end
	end)

	H.install_team_panel()
end

local unit_data_proxies = setmetatable({}, { __mode = "k" })

H.focus_unit_data_answers = {
	archetype = function(info)
		return H.husk_archetype(info, info.profile)
	end,
	archetype_name = function(info)
		return H.husk_archetype(info, info.profile).name
	end,
	breed = function(info)
		H.breeds = H.breeds or require("scripts/settings/breed/breeds")

		return H.breeds[info.breed or H.husk_archetype(info, info.profile).breed or "human"]
	end,
	breed_name = function(info)
		return info.breed or H.husk_archetype(info, info.profile).breed or "human"
	end,
}

function H.focus_unit_data_info()
	local compat = mod.rec.compat

	return active and row and compat and compat.focus_on and row.info or nil
end

function H.unit_data_proxy(real)
	if not real then
		return nil
	end

	local proxy = unit_data_proxies[real]

	if proxy then
		return proxy
	end

	local bound = {}

	proxy = setmetatable({}, {
		__index = function(_, key)
			if key == "read_component" then
				local fn = bound.read_component

				if not fn then
					fn = function(_, name)
						local real_component = real:read_component(name)

						if not active or not row or not real_component then
							return real_component
						end

						if name == "character_state" then
							return proxy_for(real_component, state_overrides)
						end

						if slot_is_weapon(name) then
							return proxy_for(real_component, slot_ammo_known[name] and slot_ammo_overrides[name] or H.slot_special_overrides[name])
						end

						local extra = H.component_overrides[name]

						if extra then
							return proxy_for(real_component, extra)
						end

						return real_component
					end

					bound.read_component = fn
				end

				return fn
			end

			local focus_answer = H.focus_unit_data_answers[key]

			if focus_answer then
				local fn = bound[key]

				if not fn then
					local own = real[key]

					fn = function(_, ...)
						local info = H.focus_unit_data_info()

						if info then
							return focus_answer(info)
						end

						return own(real, ...)
					end

					bound[key] = fn
				end

				return fn
			end

			local value = real[key]

			if type(value) ~= "function" then
				return value
			end

			local fn = bound[key]

			if not fn then
				fn = function(_, ...)
					return value(real, ...)
				end

				bound[key] = fn
			end

			return fn
		end,
	})

	unit_data_proxies[real] = proxy

	return proxy
end

local function bridge_pct(holder, key)
	local r = holder.row

	if not r or type(r[key]) ~= "number" then
		return 0
	end

	return r[key] / 1000
end

local DISABLING_TYPES = {
	pounced = true,
	netted = true,
	warp_grabbed = true,
	vortex_grabbed = true,
	mutant_charged = true,
	consumed = true,
	grabbed = true,
}

local AMMO_SLOTS = {
	slot_primary = true,
	slot_secondary = true,
}

local EMPTY = {}

H.PLAYER_CLASS = "scripts/managers/player/remote_player"

H.player_fields = {
	_unique_id = "unique_id",
	_peer_id = "peer_id",
	_account_id = "account_id",
	_profile = "profile",
	_slot = "slot",
	_human_controlled = "is_human_controlled",
}

H.player_reads = {
	type = true,
	slot = true,
	unique_id = true,
	peer_id = true,
	local_player_id = true,
	account_id = true,
	is_human_controlled = true,
	profile = true,
	name = true,
	character_id = true,
	character_name = true,
	archetype_name = true,
	breed_name = true,
	companion_name = true,
	is_player_blocked = true,
	unit_is_alive = true,
	session_id = true,
	channel_id = true,
	connection_channel_id = true,
	wanted_spawn_point = true,
	telemetry_game_session = true,
	telemetry_current_instance = true,
	telemetry_subject = true,
	lag_compensation_rewind_ms = true,
	lag_compensation_rewind_s = true,
}

function H.player_meta()
	local meta = H.player_stand_in_meta

	if not meta then
		local class = require(H.PLAYER_CLASS)
		local reads, fields = H.player_reads, H.player_fields

		meta = {
			__index = function(player, key)
				local field = fields[key]

				if field then
					return player[field](player)
				end

				local method = class[key]

				if type(method) ~= "function" then
					return method
				end

				return reads[key] and method or H.husk_noop
			end,
		}
		H.player_stand_in_meta = meta
	end

	return meta
end

function H.stand_in_party_player()
	return H.party_panels == true
end

function H.player_stand_in(unique_id, answers)
	answers.__deleted = false
	answers.is_party_player = H.stand_in_party_player
	answers.remote = true
	answers.is_server = false
	answers.owned_units = {}
	answers.stat_id = unique_id .. ":1"
	answers._local_player_id = 1
	answers._telemetry_ids = EMPTY

	return setmetatable(answers, H.player_meta())
end

local function new_slot_component()
	return {
		current_ammunition_clip = { 0, 0, 0, 0 },
		max_ammunition_clip = { 0, 0, 0, 0 },
		current_ammunition_clips_in_use = { true, false, false, false },
		current_ammunition_reserve = 0,
		max_ammunition_reserve = 0,
	}
end

local function fill_slot_component(component, clip, reserve, max_clip, max_reserve)
	component.current_ammunition_clip[1] = clip or 0
	component.current_ammunition_reserve = reserve or 0
	component.max_ammunition_clip[1] = math.max(max_clip or 0, clip or 0)
	component.max_ammunition_reserve = math.max(max_reserve or 0, reserve or 0)
end

local function teammate_proxy(real, overrides)
	local bound = {}

	return setmetatable({}, {
		__index = function(_, key)
			local override = overrides[key]

			if override ~= nil then
				return override
			end

			if not real then
				return nil
			end

			local value = real[key]

			if type(value) ~= "function" then
				return value
			end

			local fn = bound[key]

			if not fn then
				fn = function(_, ...)
					return value(real, ...)
				end

				bound[key] = fn
			end

			return fn
		end,
	})
end

H.identity = { real = nil, proxy = nil, name = nil, profile = nil }

H.identity.overrides = {
	name = function()
		return H.identity.name
	end,
	character_id = function()
		local info = H.identity.info
		local extras = info and info.extras
		local profile = H.identity.profile

		return (extras and extras.character_id) or (profile and profile.character_id)
	end,
	character_name = function()
		local profile = H.identity.profile

		return profile and profile.name or H.identity.name
	end,
	companion_name = function()
		local profile = H.identity.profile
		local companion = profile and profile.companion

		return companion and companion.name
	end,
	profile = function()
		return H.identity.profile
	end,
	archetype_name = function()
		return H.identity.archetype
	end,
	breed_name = function()
		return H.identity.breed
	end,
	is_human_controlled = function()
		return H.identity.is_human ~= false
	end,
	slot = function()
		local slot = H.identity.slot

		if slot then
			return slot
		end

		local real = H.identity.real

		return real and real.slot and real:slot() or nil
	end,
}

H.identity.account_fn = function()
	return H.identity.account_id or H.identity.own_account
end

function H.clear_added_portrait(element)
	local widgets = rawget(element, "_widgets_by_name")
	local widget = widgets and widgets.player_icon
	local style = widget and widget.style and rawget(widget.style, "profile")
	local values = style and style.material_values

	if values and values.texture_map ~= nil then
		values.texture_map = nil
		widget.dirty = true

		return true
	end

	return false
end

function H.refresh_name_prefix(panel, who)
	if type(who) ~= "table" or type(who.profile) ~= "function" then
		return false
	end

	local profile = who:profile()

	if rawget(panel, "replays_prefix_profile") == profile then
		return false
	end

	rawset(panel, "replays_prefix_profile", profile)
	rawset(panel, "_player_name_prefix", nil)

	return true
end

function H.focus_identity(real_player)
	if not active or not row or row.is_focus ~= true then
		return nil
	end

	local info = row.info
	local profile = info and info.profile

	if type(profile) ~= "table" or type(real_player) ~= "table" then
		return nil
	end

	if row.is_local_player and not H.recorder_identity_differs(real_player, profile) then
		return nil
	end

	H.identity.name = (info and info.name) or row.name
	H.identity.info = info
	H.identity.profile = profile
	H.identity.archetype = info and info.archetype
	H.identity.breed = info and info.breed
	H.identity.slot = row.slot
	H.identity.is_human = info and info.is_human
	H.identity.account_id = info and info.account_id
	H.identity.own_account = "replays_" .. tostring(row.eid or row.slot)
	H.identity.overrides.account_id = H.identity.account_fn

	if H.identity.real ~= real_player or not H.identity.proxy or H.identity.proxy_profile ~= profile then
		H.identity.real = real_player
		H.identity.proxy = teammate_proxy(real_player, H.identity.overrides)
		H.identity.proxy_profile = profile
	end

	return H.identity.proxy
end

H.ABILITY_PING_CLASSES = { "HudElementPlayerAbility", "HudElementPlayerSlotItemAbility" }

function H.watched_archetype_name(real_player)
	if not H.focus_identity(real_player) then
		return nil
	end

	return H.husk_archetype(H.identity.info, H.identity.profile).name
end

function H.recorder_identity_differs(real_player, profile)
	local recorded = rawget(profile, "character_id")

	if recorded == nil then
		return false
	end

	local current = real_player:profile()
	local own = current and current.character_id

	return own ~= nil and own ~= recorded
end

local fallback_profile = nil

function H.any_profile()
	if fallback_profile == nil then
		local player = Managers.player:local_player_safe(1)

		fallback_profile = player and player:profile() or false
	end

	return fallback_profile or nil
end

H.GENERIC_BLITZ_ICON = "content/ui/materials/icons/throwables/hud/small/party_non_grenade"
H.teammate_ability_cache = setmetatable({}, { __mode = "k" })
H.generic_blitz_item = { hud_icon = H.GENERIC_BLITZ_ICON }

function H.teammate_abilities(profile)
	if type(profile) ~= "table" then
		return H.abilities.none
	end

	local cached = H.teammate_ability_cache[profile]

	if cached then
		return cached
	end

	local resolved = H.abilities.resolve(profile)
	local abilities = {}
	local complete = true

	if resolved then
		abilities.combat_ability = resolved.combat_ability

		local grenade = resolved.grenade_ability

		if grenade then
			if H.icon_is_loadable(H.generic_blitz_item, true) then
				local copy = {}

				for k, v in pairs(grenade) do
					copy[k] = v
				end

				copy.hud_icon_small = H.GENERIC_BLITZ_ICON
				abilities.grenade_ability = copy
			else
				complete = false
			end
		end
	end

	if complete then
		H.teammate_ability_cache[profile] = abilities
	end

	return abilities
end

H.scan_kinds = {
	scan = true,
	scan_confirm = true,
}

function H.row_scanning(r)
	local template = r and weapon_template(r.action_template)
	local actions = template and template.actions
	local action = actions and r.action_name and actions[r.action_name]

	return action ~= nil and H.scan_kinds[action.kind] == true
end

H.teammate_answers = {
	scanning = function(component, r)
		component.is_active = H.row_scanning(r)
	end,
	minigame_character_state = function(component)
		component.pocketable_device_active = false
	end,
	interaction = function(component, r)
		local interaction = r and r.interaction

		component.state = interaction and "is_interacting" or "none"
		component.type = interaction or "none"
	end,
	ledge_hanging_character_state = function(component, r)
		H.character_constants = H.character_constants or require("scripts/settings/player_character/player_character_constants")

		local hang_time = H.character_constants.time_until_fall_down_from_hang_ledge

		component.time_to_fall_down = Managers.time:time("gameplay") + hang_time - (r and r.state_age or 0)
	end,
}

H.husk_kinds = {
	ability = {
		path = "scripts/extension_systems/ability/player_husk_ability_extension",
		reads = {
			ability_enabled = true,
			equipped_abilities = true,
			ability_is_equipped = true,
			ability_slot_by_ability_name = true,
			ability_type_by_ability_name = true,
			has_enough_ability_charge_percentage = true,
			remaining_ability_charges = true,
			max_ability_charges = true,
			missing_ability_charges = true,
			is_ability_active = true,
			is_ability_resource_regen_paused = true,
			max_ability_resource = true,
			missing_ability_resource = true,
			remaining_ability_resource = true,
			remaining_ability_resource_percentage = true,
			missing_ability_resource_until_next_charge = true,
			uses_ability_charges = true,
			get_target_ability_resource_pool = true,
			get_ability_resource_regen_progress = true,
			max_regen_time_for_ability_charge = true,
			get_ability_resource_cost_per_charge = true,
			get_slot_name = true,
		},
		skip = {
			missing_ability_resource_until_next_charge = true,
			get_ability_resource_regen_progress = true,
		},
	},
	health = {
		path = "scripts/extension_systems/health/player_husk_health_extension",
		reads = {
			is_alive = true,
			is_unkillable = true,
			is_invulnerable = true,
			current_health = true,
			current_health_permanent = true,
			current_health_percent = true,
			damage_taken = true,
			permanent_damage_taken = true,
			permanent_damage_taken_percent = true,
			total_damage_taken = true,
			max_health = true,
			health_depleted = true,
			should_die = true,
			last_damaging_unit = true,
			last_hit_zone_name = true,
			last_hit_was_critical = true,
			was_hit_by_critical_hit_this_render_frame = true,
			num_wounds = true,
			max_wounds = true,
		},
	},
	toughness = {
		path = "scripts/extension_systems/toughness/player_husk_toughness_extension",
		reads = {
			toughness_templates = true,
			remaining_toughness = true,
		},
	},
	buff = {
		path = "scripts/extension_systems/buff/player_husk_buff_extension",
		reads = {
			has_buff_id = true,
			has_unique_buff_id = true,
			has_keyword = true,
			keywords = true,
			stat_buffs = true,
			buffs = true,
			request_proc_event_param_table = true,
		},
	},
	coherency = {
		path = "scripts/extension_systems/coherency/husk_coherency_extension",
		reads = {
			in_coherence_units = true,
			buff_template_names = true,
			external_buff_template_names = true,
			num_units_in_coherency = true,
		},
	},
	unit_data = {
		path = "scripts/extension_systems/unit_data/player_husk_data_extension",
		reads = {
			breed = true,
			breed_name = true,
			is_companion = true,
			archetype = true,
			archetype_name = true,
			hit_zone = true,
			hit_zone_actors = true,
			is_owned_by_death_manager = true,
			has_component = true,
			read_component = true,
			is_local_unit = true,
			last_received_frame = true,
		},
	},
	visual_loadout = {
		path = "scripts/extension_systems/visual_loadout/player_husk_visual_loadout_extension",
		reads = {
			weapon_template_from_slot = true,
			item_from_slot = true,
			unit_3p_from_slot = true,
			profile_properties = true,
			current_wielded_slot_scripts = true,
			wieldable_slot_scripts_from_slot = true,
			unit_and_attachments_from_slot = true,
			item_in_slot = true,
			telemetry_wielded_weapon = true,
			companion_slots = true,
			is_slot_unit_spawned = true,
			is_slot_unit_valid = true,
			source_fx_for_slot = true,
			resolve_gear_sound = true,
			resolve_looping_gear_sound = true,
			resolve_gear_particle = true,
			resolve_gear_decal = true,
		},
	},
	dialogue = {
		path = "scripts/extension_systems/dialogue/dialogue_extension",
		reads = {
			voice_data = true,
			get_voice_profile = true,
			has_vo_profile = true,
			cryptic_voice_fx = true,
			get_dialogue_event = true,
			has_dialogue = true,
			read_from_memory = true,
			is_dialogue_disabled = true,
			get_context = true,
			get_faction = true,
			get_faction_memory = true,
			get_user_memory = true,
			get_unit = true,
			get_profile_name = true,
			get_play_unit = true,
			get_voice_node = true,
			get_voice_switch_group = true,
			get_voice_switch_value = true,
			get_wwise_source_id = true,
			get_vo_center_percent = true,
			get_last_query_sound_event = true,
			request_empty_dialogue_table = true,
			get_currently_playing_dialogue = true,
			get_local_player = true,
			is_network_synced = true,
			is_a_player = true,
			is_currently_playing_dialogue = true,
			faction_name = true,
			get_event_data_payload = true,
			vo_class_name = true,
			get_dynamic_smart_tag = true,
		},
	},
	first_person = {
		path = "scripts/extension_systems/first_person/player_husk_first_person_extension",
		reads = {
			default_height = true,
			spectated_aim_rotation = true,
			is_in_first_person_mode = true,
			is_camera_follow_target = true,
			first_person_unit = true,
			extrapolated_character_height = true,
		},
	},
}
H.husk_metas = {}
H.husk_resource_precision = 1000000
H.extension_fields = {
	health_system = "health",
	toughness_system = "toughness",
	ability_system = "ability",
	unit_data_system = "unit_data",
	visual_loadout_system = "visual_loadout",
	buff_system = "buff",
	coherency_system = "coherency",
	dialogue_system = "dialogue",
	first_person_system = "first_person",
	interactor_system = "interactor",
	weapon_system = "weapon",
}

function H.husk_noop() end

function H.husk_class(kind)
	return require(H.husk_kinds[kind].path)
end

function H.husk_meta(kind)
	local meta = H.husk_metas[kind]

	if not meta then
		local class = H.husk_class(kind)
		local reads = H.husk_kinds[kind].reads

		meta = {
			__index = function(_, key)
				local method = class[key]

				if type(method) ~= "function" then
					return method
				end

				return reads[key] and method or H.husk_noop
			end,
		}
		H.husk_metas[kind] = meta
	end

	return meta
end

function H.husk_stand_in(kind, answers)
	local skip = H.husk_kinds[kind].skip
	local stand_in = {}

	for name, fn in pairs(answers) do
		if not (skip and skip[name]) then
			stand_in[name] = fn
		end
	end

	return setmetatable(stand_in, H.husk_meta(kind))
end

function H.husk_ability_types()
	if not H.ability_type_list then
		H.ability_type_list = table.keys(require("scripts/settings/player_character/player_character_constants").ability_configuration)
	end

	return H.ability_type_list
end

function H.new_husk(health, toughness, ability)
	local husk = {
		health = H.husk_stand_in("health", health),
		toughness = H.husk_stand_in("toughness", toughness),
		ability = H.husk_stand_in("ability", ability),
		buff = setmetatable({ _keywords = {} }, H.husk_meta("buff")),
		coherency = setmetatable({ _coherency_buff_units = {}, _num_units_in_coherence = 0 }, H.husk_meta("coherency")),
		unit_data = H.new_husk_unit_data(),
		visual_loadout = H.new_husk_visual_loadout(),
		dialogue = H.new_husk_dialogue(),
		first_person = H.new_husk_first_person(),
	}
	local stand_in = husk.ability
	local types = H.husk_ability_types()
	local components = husk.unit_data._components

	stand_in._equipped_abilities = EMPTY
	stand_in._enabled_abilities = {}
	stand_in._ability_max_charges = {}
	stand_in._ability_max_resource = {}
	stand_in._ability_charge_max_regen_time = {}
	stand_in._ability_components = {}

	for i = 1, #types do
		local ability_type = types[i]

		stand_in._enabled_abilities[ability_type] = false
		stand_in._ability_max_charges[ability_type] = 0
		stand_in._ability_max_resource[ability_type] = 0
		stand_in._ability_charge_max_regen_time[ability_type] = 0
		stand_in._ability_components[ability_type] = components[ability_type]
	end

	husk.health._was_hit_by_critical_hit_this_render_frame = false

	return husk
end

function H.husk_component_configs()
	local configs = H.husk_configs

	if not configs then
		local path = "scripts/extension_systems/unit_data/"
		local formatted, lookup, husk, husk_hud = require(path .. "unit_data_component_config_formatter").format(
			require(path .. "player_unit_data_component_config"), "server_unit_data_state",
			require(path .. "player_husk_data_component_config"), "server_husk_data_state",
			require(path .. "player_husk_hud_data_component_config"), "server_husk_hud_data_state")

		configs = { formatted = formatted, lookup = lookup, husk = husk, husk_hud = husk_hud }
		H.husk_configs = configs
	end

	return configs
end

H.husk_idle_strings = { "none", "idle", "in_active" }

function H.husk_idle_value(field)
	local kind = field.type

	if kind == "boolean" then
		return false
	elseif kind == "number" then
		return 0
	elseif kind ~= "string" then
		return nil
	end

	local entry = H.husk_configs.lookup[field.lookup_index]

	if entry[8] == "player_item_names" then
		return "not_equipped"
	end

	local lookup = entry[6]
	local idle = H.husk_idle_strings

	for i = 1, lookup and #idle or 0 do
		if lookup[idle[i]] then
			return idle[i]
		end
	end

	return nil
end

function H.new_husk_unit_data()
	local class = H.husk_class("unit_data")
	local configs = H.husk_component_configs()
	local stand_in = setmetatable({}, H.husk_meta("unit_data"))
	local components, husk_config, read_components = {}, {}, {}

	stand_in._components_config = configs.formatted
	stand_in._components_husk_config = husk_config
	stand_in._components = components
	stand_in._read_components = read_components
	stand_in._hit_zone_lookup = {}
	stand_in._hit_zone_actors_lookup = {}
	stand_in._last_received_frame = 0

	class._initialize_components(stand_in, components, husk_config, configs.formatted, configs.husk)
	class._initialize_components(stand_in, components, husk_config, configs.formatted, configs.husk_hud)

	for name, fields in pairs(husk_config) do
		local data = components[name]
		local formatted = configs.formatted[name]

		for field_name in pairs(fields) do
			if data[field_name] == nil then
				data[field_name] = H.husk_idle_value(formatted[field_name])
			end
		end

		read_components[name] = class._create_read_component(stand_in, name)
	end

	return stand_in
end

H.husk_state_methods = {
	sprinting = "sprint",
	dodging = "dodging",
	sliding = "sliding",
	jumping = "jumping",
	falling = "falling",
	ladder_climbing = "ladder_climbing",
	lunging = "lunging",
	ledge_vaulting = "vaulting",
}

function H.husk_archetype(info, profile)
	local archetype = type(profile) == "table" and profile.archetype

	if type(archetype) == "table" then
		return archetype
	end

	H.archetypes = H.archetypes or require("scripts/settings/archetype/archetypes")

	return H.archetypes[(info and info.archetype) or "veteran"]
end

function H.fill_husk_unit_data(stand_in, holder, r, info, archetype)
	H.breeds = H.breeds or require("scripts/settings/breed/breeds")
	stand_in._archetype = archetype
	stand_in._breed = H.breeds[(info and info.breed) or archetype.breed or "human"]

	local data = stand_in._components
	local template = type(r.action_template) == "string" and r.action_template or nil
	local action = data.weapon_action
	local movement = data.movement_state
	local inventory = data.inventory
	local luggable = r.wielded == "slot_luggable" and holder.luggable_item

	data.character_state.state_name = holder.state.state_name
	action.template_name = template or "none"
	action.current_action_name = template and r.action_name or "none"
	data.alternate_fire.is_active = r.alt_fire == true
	movement.is_crouching = r.crouching == true
	movement.method = r.dodge_sliding and "sliding" or r.dodge_dodging and "dodging" or H.husk_state_methods[r.state] or "idle"
	data.action_module_charge.charge_level = tonumber(r.charge) or 0
	data.stamina.current_fraction = (r.stamina or 1000) / 1000
	data.block.is_blocking = r.stamina_blocking == true
	data.sprint_character_state.is_sprinting = r.stamina_sprinting == true
	data.spread.pitch = tonumber(r.spread_pitch) or 0
	data.spread.yaw = tonumber(r.spread_yaw) or 0
	data.recoil.pitch_offset = tonumber(r.recoil_pitch) or 0
	data.recoil.yaw_offset = tonumber(r.recoil_yaw) or 0
	data.sway.offset_x = tonumber(r.sway_x) or 0
	data.sway.offset_y = tonumber(r.sway_y) or 0
	data.warp_charge.current_percentage = (tonumber(r.peril) or 0) / 1000
	data.interacting_character_state.interaction_template = r.interaction or "none"
	data.disabled_character_state.is_disabled = holder.disabled_state.is_disabled
	data.disabled_character_state.disabling_type = holder.disabled_state.disabling_type or "none"
	inventory.wielded_slot = type(r.wielded) == "string" and r.wielded or "none"
	inventory.slot_luggable = luggable and luggable.name or "not_equipped"

	for slot_name in pairs(H.loadout_slots) do
		if inventory[slot_name] ~= nil then
			local item = H.row_item(r, slot_name)

			inventory[slot_name] = item and item.name or "not_equipped"
		end
	end

	for slot_name in pairs(H.carry_slots) do
		if inventory[slot_name] ~= nil then
			inventory[slot_name] = H.teammate_carried_name(holder, slot_name) or "not_equipped"
		end
	end

	local tweak = data.weapon_tweak_templates

	tweak.recoil_template_name = type(r.recoil_template) == "string" and r.recoil_template or "none"
	tweak.sway_template_name = type(r.sway_template) == "string" and r.sway_template or "none"

	local suppression = data.suppression
	local held = r.suppression

	if type(held) == "table" and tonumber(held.decay) and held.decay > 0 then
		suppression.spread_pitch = tonumber(held.pitch) or 0
		suppression.spread_yaw = tonumber(held.yaw) or 0
		suppression.decay_time = held.decay
		suppression.time = H.gameplay_clock() - ((tonumber(r.aim_clock) or 0) - (tonumber(held.started) or 0))
	else
		suppression.spread_pitch = 0
		suppression.spread_yaw = 0
		suppression.decay_time = 0
		suppression.time = 0
	end
end

function H.fill_husk_look(unit_data, first_person, r, unit)
	local puppets = mod.rec.puppets
	local fp = unit_data._components.first_person

	fp.height = first_person._extrapolated_character_height

	if unit and Unit.alive(unit) then
		fp.position:store(Unit.world_position(unit, 1) + Vector3(0, 0, fp.height))
	end

	local x, y, z = nil, nil, nil

	if puppets and r.eid then
		x, y, z = puppets.look_direction(r.eid)
	end

	if x then
		local rotation = Quaternion.look(Vector3(x, y, z), Vector3.up())

		fp.rotation:store(rotation)
		first_person._spectated_aim_rotation:store(rotation)
	end
end

function H.new_husk_visual_loadout()
	H.slot_configuration = H.slot_configuration or require("scripts/settings/player_character/player_character_constants").slot_configuration

	local stand_in = setmetatable({}, H.husk_meta("visual_loadout"))
	local equipment = require("scripts/extension_systems/visual_loadout/equipment_component").initialize_equipment(H.slot_configuration)
	local scripts = {}

	for slot_name, config in pairs(H.slot_configuration) do
		if config.wieldable then
			scripts[slot_name] = {}
		end
	end

	if equipment.slot_companion_gear_full then
		equipment.slot_companion_gear_full.item_name_by_unit_3p = {}
	end

	stand_in.is_husk = true
	stand_in._equipment = equipment
	stand_in._wielded_slot = "not_wielded"
	stand_in._wieldable_slot_scripts = scripts
	stand_in._fx_sources = {}
	stand_in._companion_slots = {}
	stand_in._static_profile_properties = {}
	stand_in._profile_properties = {}

	return stand_in
end

function H.fill_husk_visual_loadout(stand_in, holder, r, profile, archetype)
	local equipment = stand_in._equipment
	local visual = type(profile) == "table" and (profile.visual_loadout or profile.loadout) or EMPTY
	local wielded = type(r.wielded) == "string" and r.wielded or "not_wielded"
	local changed = stand_in._wielded_slot ~= wielded or stand_in._profile ~= profile

	for slot_name, slot in pairs(equipment) do
		local item

		if H.carry_slots[slot_name] then
			item = H.carried_item_named(H.teammate_carried_name(holder, slot_name))
		elseif slot_name == "slot_luggable" then
			item = wielded == slot_name and holder.luggable_item or nil
		else
			item = visual[slot_name] or H.row_item(r, slot_name)
		end

		if slot.item ~= item then
			slot.item = item
			slot.equipped = item ~= nil
			changed = true
		end
	end

	stand_in._wielded_slot = wielded

	if changed then
		local static = stand_in._static_profile_properties
		local item = H.voice_fx_item(equipment)

		stand_in._profile = profile
		static.breed = archetype.breed
		static.companion_breed = archetype.companion_breed
		static.archetype = archetype.name
		static.selected_voice = type(profile) == "table" and profile.selected_voice or nil
		stand_in._profile_properties = require("scripts/extension_systems/visual_loadout/equipment_component").resolve_profile_properties(equipment, wielded, static)
		stand_in._voice_fx_preset_name = item and item.voice_fx_preset
	end
end

function H.voice_fx_item(equipment)
	for _, slot in pairs(equipment) do
		local item = slot.item

		if item and item.voice_fx_preset then
			return item
		end
	end

	return nil
end

function H.new_husk_dialogue()
	local stand_in = setmetatable({}, H.husk_meta("dialogue"))

	stand_in.input = stand_in
	stand_in._trigger_event_data_payload = {}
	stand_in._user_memory = {}
	stand_in._vo_event_cooldown_times = {}
	stand_in._dialogue = {}
	stand_in._missions = {}
	stand_in._missions_data = {}
	stand_in._local_player = false
	stand_in._is_currently_playing_dialogue = false
	stand_in._is_a_player = true
	stand_in._vo_choice = EMPTY
	stand_in._context = {
		breed_name = "unknown_breed_name",
		class_name = "none",
		health = 1,
		is_catapulted = "false",
		is_consumed = "false",
		is_disabled = false,
		is_disabled_override = false,
		is_grabbed = "false",
		is_hogtied = "false",
		is_knocked_down = "false",
		is_ledge_hanging = "false",
		is_local_player = false,
		is_mutant_charged = "false",
		is_netted = "false",
		is_player = "true",
		is_pounced_down = "false",
		is_warp_grabbed = "false",
		player_level = 0,
		story_stage = "none",
		voice_fx_preset = 0,
		voice_template = "none",
		weapon_type = "none",
	}

	return stand_in
end

function H.dialogue_system()
	local extension = Managers.state.extension

	return extension and extension:has_system("dialogue_system") and extension:system("dialogue_system") or nil
end

function H.vo_source(voice)
	local system = voice and H.dialogue_system()
	local cache = system and rawget(system, "_vo_sources_cache")

	return cache and cache:get_vo_source(voice) or EMPTY
end

function H.fill_husk_dialogue(stand_in, profile, breed, unit, info, preset_name)
	stand_in._unit = unit
	stand_in._play_unit = unit
	stand_in._vo_center_percent = 0
	stand_in._voice_node = unit and Unit.alive(unit) and (Unit.has_node(unit, "ap_voice") and Unit.node(unit, "ap_voice") or Unit.has_node(unit, "j_head") and Unit.node(unit, "j_head") or 1) or nil

	local context = stand_in._context

	if stand_in._breed ~= breed then
		H.dialogue_breeds = H.dialogue_breeds or require("scripts/settings/dialogue/dialogue_breed_settings")

		local settings = H.dialogue_breeds[breed.name] or EMPTY
		local system = H.dialogue_system()
		local memories = system and rawget(system, "_faction_memories")

		stand_in._breed = breed
		stand_in._faction_breed_name = breed.faction_name
		stand_in._faction = settings.dialogue_memory_faction_name
		stand_in._faction_memory = memories and memories[stand_in._faction]
		stand_in._is_network_synced = settings.is_network_synced
		stand_in._wwise_voice_switch_group = settings.wwise_voice_switch_group
		context.breed_name = breed.name
	end

	if stand_in._preset_name ~= preset_name then
		H.voice_fx_presets = H.voice_fx_presets or require("scripts/settings/dialogue/voice_fx_preset_settings")
		stand_in._preset_name = preset_name
		stand_in._voice_fx_preset = preset_name and (H.voice_fx_presets[preset_name] or H.voice_fx_presets.voice_fx_rtpc_none) or nil
		context.voice_fx_preset = stand_in._voice_fx_preset or 0
	end

	if stand_in._profile == profile or type(profile) ~= "table" then
		return
	end

	H.dialogue_settings = H.dialogue_settings or require("scripts/settings/dialogue/dialogue_settings")

	local voice = profile.selected_voice
	local archetype = type(profile.archetype) == "table" and profile.archetype or EMPTY
	local system = H.dialogue_system()
	local global = system and system.global_context

	stand_in._profile = profile
	stand_in._wwise_voice_switch_group = stand_in._wwise_voice_switch_group or H.dialogue_settings.default_voice_switch_group
	stand_in._wwise_voice_switch_value = voice
	stand_in._vo_profile_name = voice
	stand_in._vo_choice = H.vo_source(voice)
	stand_in._cryptic_voice_effects = archetype.name == "cryptic" and profile.voice_effects or nil
	context.player_level = info and info.is_human == false and global and global.team_lowest_player_level or profile.current_level
	context.voice_template = voice
	context.class_name = archetype.name
end

function H.new_husk_first_person()
	local stand_in = setmetatable({}, H.husk_meta("first_person"))

	stand_in._heights = {}
	stand_in._extrapolated_character_height = 0
	stand_in._is_camera_follow_target = false
	stand_in._is_first_person_spectated = false
	stand_in._show_1p_equipment = false
	stand_in._spectated_aim_rotation = QuaternionBox(Quaternion.identity())
	stand_in.extrapolated_rotation = H.husk_first_person_rotation

	return stand_in
end

function H.husk_first_person_rotation(self)
	return self._spectated_aim_rotation:unbox()
end

function H.fill_husk_first_person(stand_in, r, breed, profile)
	if stand_in._height_profile ~= profile or stand_in._height_breed ~= breed then
		H.player_height = H.player_height or require("scripts/utilities/player_height")
		stand_in._height_profile = profile
		stand_in._height_breed = breed
		stand_in._heights = type(profile) == "table" and H.player_height.player_character_first_person_heights(breed, profile, nil) or breed.heights
	end

	stand_in._extrapolated_character_height = stand_in._heights[r.crouching == true and "crouch" or "default"] or 0

	local spectate = mod.rec.spectate
	local bot = spectate and r.eid and spectate.unit_for(r.eid)
	local first_person = bot and ScriptUnit.has_extension(bot, "first_person_system")

	stand_in._first_person_unit = first_person and first_person:first_person_unit() or nil
end

function H.toughness_template(profile)
	local archetype = type(profile) == "table" and profile.archetype

	return type(archetype) == "table" and archetype.toughness or nil
end

function H.husk_charge_cost(stand_in, ability_type, full)
	local cost = H.husk_class("ability").get_ability_resource_cost_per_charge(stand_in, ability_type)

	if type(cost) == "number" and cost > 0 then
		return cost
	end

	return full > 0 and full or 1
end

function H.fill_husk_ability(stand_in, r, profile)
	local abilities = H.teammate_abilities(profile)
	local types = H.husk_ability_types()

	stand_in._equipped_abilities = abilities

	for i = 1, #types do
		local ability_type = types[i]
		local ability = abilities[ability_type]
		local component = stand_in._ability_components[ability_type]
		local faith_max, faith_left, faith_cost = H.faith_for(r, abilities, profile, ability_type)

		if faith_max then
			local regen = H.faith_regen(ability, faith_max)

			stand_in._enabled_abilities[ability_type] = true
			stand_in._ability_max_charges[ability_type] = 0
			stand_in._ability_max_resource[ability_type] = faith_max
			stand_in._ability_charge_max_regen_time[ability_type] = regen > 0 and faith_cost / regen or 0
			component.num_charges = 0
			component.resource = faith_left * H.husk_resource_precision
		elseif ability then
			local max_charges = stand_in:max_ability_charges(ability_type)
			local charges = stand_in:remaining_ability_charges(ability_type)
			local full = ability_type ~= "grenade_ability" and H.full_cooldown(r, ability, profile, ability_type) or 0
			local cost = H.husk_charge_cost(stand_in, ability_type, full)
			local _, missing = H.teammate_missing_charge(r, profile, ability_type)
			local resource = charges * cost

			if charges < max_charges then
				resource = resource + (1 - missing) * cost
			end

			stand_in._enabled_abilities[ability_type] = true
			stand_in._ability_max_charges[ability_type] = max_charges
			stand_in._ability_max_resource[ability_type] = max_charges * cost
			stand_in._ability_charge_max_regen_time[ability_type] = full
			component.num_charges = charges
			component.resource = resource * H.husk_resource_precision
		else
			stand_in._enabled_abilities[ability_type] = false
			stand_in._ability_max_charges[ability_type] = 0
			stand_in._ability_max_resource[ability_type] = 0
			stand_in._ability_charge_max_regen_time[ability_type] = 0
			component.num_charges = 0
			component.resource = 0
		end
	end
end

function H.fill_husk(bridge)
	local holder = bridge.holder
	local r = holder.row
	local husk = holder.husk

	if not r or not husk then
		return
	end

	local i = r.info or bridge.info
	local profile = i and i.profile

	husk.toughness._toughness_template = H.toughness_template(profile)
	H.fill_husk_ability(husk.ability, r, profile)

	local archetype = H.husk_archetype(i, profile)
	local unit = bridge.player.player_unit
	local unit_data = husk.unit_data
	local visual_loadout = husk.visual_loadout

	holder.luggable_item = r.wielded == "slot_luggable" and r.eid and mod.rec.playback.held_luggable_item(r.eid) or nil
	H.fill_husk_unit_data(unit_data, holder, r, i, archetype)
	H.fill_husk_first_person(husk.first_person, r, unit_data._breed, profile)
	H.fill_husk_look(unit_data, husk.first_person, r, unit)
	H.fill_husk_visual_loadout(visual_loadout, holder, r, profile, archetype)
	H.fill_husk_dialogue(husk.dialogue, profile, unit_data._breed, unit, i, visual_loadout._voice_fx_preset_name)

	local coherency = husk.coherency

	coherency._coherency_buff_units = r.coherency_units or H.no_coherency
	coherency._num_units_in_coherence = r.coherency_n or 0
end

H.no_coherency = {}
H.coherency_profiles = setmetatable({}, { __mode = "k" })

function H.coherency_profile(profile)
	local cached = H.coherency_profiles[profile]

	if cached then
		return cached
	end

	H.abilities.sheet = H.abilities.sheet or require("scripts/utilities/character_sheet")

	local destination = { passives = {}, coherency = {}, special_rules = {}, buff_template_tiers = {} }
	local templates = require("scripts/settings/buff/buff_templates")
	local out = { modifier = 1, stickiness_time = 0, no_limit = false, dog_counts = false }

	H.abilities.sheet.class_loadout(profile, destination, false, profile.talents, true)

	for _, names in pairs(destination.passives) do
		for i = 1, #names do
			local template = templates[names[i]]
			local stats = type(template) == "table" and template.stat_buffs
			local keywords = type(template) == "table" and template.keywords

			if type(stats) == "table" then
				out.modifier = out.modifier + (tonumber(stats.coherency_radius_modifier) or 0)
				out.stickiness_time = out.stickiness_time + (tonumber(stats.coherency_stickiness_time_value) or 0)
			end

			for k = 1, type(keywords) == "table" and #keywords or 0 do
				if keywords[k] == "no_coherency_stickiness_limit" then
					out.no_limit = true
				end
			end
		end
	end

	for _, rule in pairs(destination.special_rules) do
		if rule == "adamant_dog_counts_towards_coherency" then
			out.dog_counts = true
		end
	end

	H.coherency_profiles[profile] = out

	return out
end

local function make_bridge(key, slot, info)
	local holder = { row = nil, slot = slot, components = {} }
	local unique_id = "replays_" .. tostring(key)

	local function base_unit_data()
		local own = key == H.viewer_key and local_extensions

		return own and own.unit_data or holder.husk.unit_data
	end

	local function base_visual_loadout()
		local own = key == H.viewer_key and local_extensions

		return own and own.visual_loadout or holder.husk.visual_loadout
	end

	local health = {
		current_health_percent = function() return bridge_pct(holder, "health") end,
		max_wounds = function() return holder.row and holder.row.wounds > 0 and holder.row.wounds or 1 end,
		max_health = function() return H.max_health(holder.row, nil) end,
		wound_max_health = function() return H.max_health(holder.row, nil) end,
		golden_health = function() return holder.row and holder.row.golden_health or 0 end,
		max_golden_health = function() return holder.row and holder.row.max_golden_health or 0 end,
		current_health = function() return H.current_health(holder.row, nil) end,
		damage_taken = function() return H.damage_taken(holder.row, nil) end,
		total_damage_taken = function() return H.damage_taken(holder.row, nil) end,
		permanent_damage_taken = function(self) return H.permanent_damage(holder.row, self) end,
		permanent_damage_taken_percent = function()
			return H.permanent_damage_percent(holder.row)
		end,
		is_alive = function() return not (holder.row and holder.row.dead) end,
		is_dead = function() return holder.row and holder.row.dead or false end,
	}

	local toughness = {
		current_toughness_percent = function() return bridge_pct(holder, "toughness") end,
		current_toughness_percent_visual = function()
			local _, _, _, shown = H.toughness_values(holder.row)

			return shown or bridge_pct(holder, "toughness")
		end,
		max_toughness = function()
			local max = H.toughness_values(holder.row)

			return max or 0
		end,
		max_toughness_visual = function()
			local _, visual = H.toughness_values(holder.row)

			return visual or 0
		end,
		toughness_damage = function()
			local _, _, damage = H.toughness_values(holder.row)

			return damage or 0
		end,
	}

	local function bridge_profile()
		local r = holder.row
		local i = (r and r.info) or info

		return i and i.profile
	end

	local ability = {
		equipped_abilities = function()
			return H.teammate_abilities(bridge_profile())
		end,
		max_ability_charges = function(_, ability_type)
			local r = holder.row
			local one = H.teammate_abilities(bridge_profile())[ability_type]

			if one and one.usage_cost_type == "resource" then
				return 0
			end

			if ability_type == "combat_ability" and r and r.ability_max then
				return r.ability_max
			end

			local charges = one and rawget(one, "max_charges")

			return type(charges) == "number" and charges or 1
		end,
		remaining_ability_charges = function(_, ability_type)
			local r = holder.row

			if not r then
				return 0
			end

			if ability_type == "grenade_ability" then
				return r.grenade_charges or 0
			end

			return r.ability_charges or 0
		end,
		remaining_ability_cooldown = function(_, ability_type)
			local r = holder.row

			if not r or ability_type == "grenade_ability" then
				return 0
			end

			return (r.ability_cd or 0) / 100
		end,
		max_ability_cooldown = function(_, ability_type)
			local profile = bridge_profile()

			return H.full_cooldown(holder.row, H.teammate_abilities(profile)[ability_type], profile, ability_type)
		end,
		max_regen_time_for_ability_charge = function(_, ability_type)
			local profile = bridge_profile()

			return H.full_cooldown(holder.row, H.teammate_abilities(profile)[ability_type], profile, ability_type)
		end,
		missing_ability_resource_until_next_charge = function(_, ability_type)
			return H.teammate_missing_charge(holder.row, bridge_profile(), ability_type)
		end,
		get_ability_resource_regen_progress = function(_, ability_type)
			local _, fraction = H.teammate_missing_charge(holder.row, bridge_profile(), ability_type)

			return 1 - fraction
		end,
	}

	local state = { state_name = "walking" }
	local disabled_state = { is_disabled = false, disabling_type = nil, disabling_unit = nil }
	local slot_components = {
		slot_primary = new_slot_component(),
		slot_secondary = new_slot_component(),
	}
	local warp_charge = { current_percentage = 0, starting_percentage = 0, ramping_modifier = 0, state = "idle" }

	holder.state = state
	holder.disabled_state = disabled_state
	holder.slot_components = slot_components
	holder.warp_charge = warp_charge
	holder.known_slots = {}
	holder.inventory = setmetatable({}, {
		__index = function(_, key)
			if H.carry_slots[key] then
				local name = H.teammate_carried_name(holder, key)

				return name or "not_equipped"
			end

			if key == "wielded_slot" and holder.row and type(holder.row.wielded) == "string" then
				return holder.row.wielded
			end

			if H.loadout_slots[key] then
				local item = H.row_item(holder.row, key)

				return item and item.name or "not_equipped"
			end

			local real = base_unit_data()

			return real and real:read_component("inventory")[key]
		end,
	})

	local function forward_component(name)
		local real = base_unit_data()

		return real and real:read_component(name)
	end

	local function own_component(name)
		local shadow = holder.components[name]

		if not shadow then
			shadow = setmetatable({}, {
				__index = function(_, field)
					local real = forward_component(name)

					return real and real[field]
				end,
			})
			holder.components[name] = shadow
		end

		H.teammate_answers[name](shadow, holder.row)

		return shadow
	end

	local unit_data = {
		has_component = function(_, name)
			if AMMO_SLOTS[name] then
				return holder.known_slots[name] == true
			end

			local real = base_unit_data()

			return real ~= nil and real:has_component(name)
		end,
		read_component = function(_, name)
			if name == "character_state" then
				return state
			end

			if name == "disabled_character_state" then
				return disabled_state
			end

			if AMMO_SLOTS[name] then
				return slot_components[name]
			end

			if name == "warp_charge" then
				local r = holder.row

				warp_charge.current_percentage = (r and r.peril or 0) / 1000

				return warp_charge
			end

			if name == "inventory" then
				return holder.inventory
			end

			if H.teammate_answers[name] then
				return own_component(name)
			end

			return forward_component(name)
		end,
		archetype = function()
			return holder.husk.unit_data:archetype()
		end,
		archetype_name = function()
			return holder.husk.unit_data:archetype_name()
		end,
		breed = function()
			return holder.husk.unit_data:breed()
		end,
		breed_name = function()
			return holder.husk.unit_data:breed_name()
		end,
	}

	local visual_loadout = {
		weapon_template_from_slot = function(self, slot_name)
			if H.carry_slots[slot_name] then
				return H.item_weapon_template(H.carried_item_named(H.teammate_carried_name(holder, slot_name)))
			end

			local r = holder.row
			local templates = r and r.templates
			local template = templates and weapon_template(templates[slot_name])

			if template then
				return template
			end

			local real = base_visual_loadout()

			if real and real.weapon_template_from_slot then
				return real:weapon_template_from_slot(slot_name)
			end

			return nil
		end,
		item_from_slot = function(self, slot_name)
			if H.carry_slots[slot_name] then
				return H.carried_item_named(H.teammate_carried_name(holder, slot_name))
			end

			if H.loadout_slots[slot_name] then
				return H.row_item(holder.row, slot_name)
			end

			local real = base_visual_loadout()

			if real and real.item_from_slot then
				return real:item_from_slot(slot_name)
			end

			return nil
		end,
	}

	local player = H.player_stand_in(unique_id, {
		replays_key = key,
		holder = holder,
		state_component = state,
		overrides = {
			health = health,
			toughness = toughness,
			ability = ability,
			unit_data = unit_data,
			visual_loadout = visual_loadout,
		},
		unique_id = function() return unique_id end,
		name = function() return (info and info.name) or mod:localize("player_fallback", tostring(holder.slot)) end,
		slot = function() return holder.slot end,
		is_human_controlled = function() return not (info and info.is_human == false) end,
		profile = function() return (info and info.profile) or H.any_profile() end,
		archetype_name = function() return info and info.archetype end,
		breed_name = function() return (info and info.breed) or "human" end,
		peer_id = function() return unique_id end,
		account_id = function() return (info and info.account_id) or unique_id end,
		character_id = function()
			local extras = info and info.extras
			local profile = info and info.profile

			return (extras and extras.character_id) or (profile and profile.character_id) or unique_id
		end,
		character_name = function()
			local profile = info and info.profile

			return (profile and profile.name) or (info and info.name)
		end,
		companion_name = function()
			local profile = info and info.profile
			local companion = profile and profile.companion

			return companion and companion.name
		end,
		is_player_blocked = function()
			local account_id = info and info.account_id

			return account_id ~= nil and Managers.data_service.social:get_player_info_by_account_id(account_id):is_blocked() == true
		end,
	})

	holder.husk = H.new_husk(health, toughness, ability)
	holder.husk.ability._player = player

	return { player = player, holder = holder, unique_id = unique_id, slot = slot, key = key, info = info }
end

function H.refresh_team(get_rows)
	rows_fn = get_rows or rows_fn

	if not active or not rows_fn then
		return
	end

	local rows = rows_fn()
	local live = 0

	H.viewer_key = nil

	for _, bridge in pairs(bridges) do
		bridge.holder.row = nil
	end

	for i = 1, #rows do
		local r = rows[i]
		local slot = r.slot
		local info = r.info or (r.roster_index and profile_fn and profile_fn(r.roster_index))

		local is_own

		if r.is_focus ~= nil then
			is_own = r.is_focus == true
		else
			is_own = (r.is_viewer or (info and info.is_local)) and true or false
		end

		if slot and (not is_own or H.spectating) then
			local key = r.roster_index or ("slot" .. tostring(slot))

			if is_own then
				H.viewer_key = key
			end
			local bridge = bridges[key]

			if not bridge then
				if not info then
					info = { name = r.name, slot = slot }
				end

				bridge = make_bridge(key, slot, info)
				bridges[key] = bridge
			end

			live = live + 1

			local holder = bridge.holder

			if holder.slot ~= slot then
				holder.slot = slot
				bridge.slot = slot
				H.team_revision = H.team_revision + 1
			end

			holder.row = r

			local unit = r.eid and H.unit_of and H.unit_of(r.eid)

			if not unit and (is_own or r.is_local_player) then
				unit = H.local_player_unit()
			end

			if unit and bridge.player.player_unit ~= unit then
				bridge.player.player_unit = unit
				H.team_revision = H.team_revision + 1
			end

			local state_name = r.state or (r.dead and "dead") or "walking"

			holder.state.state_name = state_name

			local disabled = holder.disabled_state

			disabled.is_disabled = DISABLING_TYPES[state_name] or false
			disabled.disabling_type = DISABLING_TYPES[state_name] and state_name or nil

			local by_slot = r.slot_ammo

			if by_slot then
				for slot_name, record in pairs(by_slot) do
					if AMMO_SLOTS[slot_name] then
						holder.known_slots[slot_name] = true

						fill_slot_component(holder.slot_components[slot_name], record.clip, record.reserve,
							record.max_clip, record.max_reserve)
					end
				end
			end

			H.fill_husk(bridge)
		end
	end

	for _, bridge in pairs(bridges) do
		local present = bridge.holder.row ~= nil

		bridge.player.__deleted = not present

		if not present and bridge.player.player_unit ~= nil then
			bridge.player.player_unit = nil
			H.team_revision = H.team_revision + 1
		end
	end

	if team_live ~= live then
		team_live = live
		invalidate_pending = true
	end
end

function H.install_team_panel()
	if team_installed then
		return
	end

	PlayerCompositions = require("scripts/utilities/players/player_compositions")
	team_installed = true

	mod:hook(CLASS.HudElementTeamPanelHandler, "init", function(func, self, ...)
		H.ensure_panel_slots(H.minimum_panel_slots)

		return func(self, ...)
	end)

	mod.rec.playback.replay_hook(CLASS.HudElementTeamPanelHandler, "_player_scan", function(func, self, ui_renderer, ...)
		H.my_unique_id = rawget(self, "_my_unique_id")
		H.party_panels = rawget(self, "_player_composition_name") == "party"

		injecting = true

		local result = func(self, ui_renderer, ...)

		injecting = false

		return result
	end)

	for _, class in ipairs({ CLASS.HudElementTeamPlayerPanel, CLASS.HudElementTeamPlayerPanelHub }) do
		mod.rec.playback.replay_hook(class, "draw", function(func, self, ...)
			if active and H.extra_panel_hidden(self) then
				return
			end

			return func(self, ...)
		end)
	end

	mod.rec.playback.replay_hook(PlayerCompositions, "players", function(func, composition_name, result_table, dont_clear_table, ...)
		local result = func(composition_name, result_table, dont_clear_table, ...)

		if not active or not injecting or not result then
			return result
		end

		H.inject_players(result)

		return result
	end)

	mod.rec.playback.replay_hook(PlayerCompositions, "player_from_unique_id", function(func, composition_name, unique_id, ...)
		if active then
			for _, bridge in pairs(bridges) do
				if bridge.unique_id == unique_id then
					return bridge.player
				end
			end
		end

		return func(composition_name, unique_id, ...)
	end)
end

function H.respawn_time_for(player)
	local bridge = H.bridge_for(player)
	local holder = bridge and bridge.holder
	local r = holder and holder.row

	if not r or not r.respawn_in then
		return nil
	end

	return Managers.time:time("gameplay") + r.respawn_in
end

function H.bridge_for(player)
	if type(player) ~= "table" then
		return nil
	end

	local key = rawget(player, "replays_key")

	return key and bridges[key] or nil
end

function H.raw_call(fn, ...)
	local compat = mod.rec.compat

	if compat and compat.raw then
		return compat.raw(fn, ...)
	end

	return fn(...)
end

function H.teammate_bridges()
	return bridges
end

function H.body_reads_as_alive(bridge)
	local holder = bridge.holder
	local r = holder.row

	return r ~= nil and not r.dead and holder.disabled_state.disabling_type ~= "warp_grabbed"
end

function H.bridge_for_eid(eid)
	if eid == nil then
		return nil
	end

	for _, bridge in pairs(bridges) do
		local r = bridge.holder.row

		if r and r.eid == eid then
			return bridge
		end
	end

	return nil
end

function H.substitution_live()
	return active
end

H.swapped = {}

local NAMEPLATE_FIELDS = { "header_text", "icon_text" }

function H.recolor_nameplates(markers_by_type)
	local swapped = H.swapped
	local n = 0

	if not active or not markers_by_type then
		return n
	end

	for _, markers in pairs(markers_by_type) do
		for i = 1, #markers do
			local marker = markers[i]
			local info, slot

			if marker.draw then
				info, slot = H.match_info(marker.data)
			end

			local color = info and H.player_color(info, slot)
			local content = color and marker.widget and marker.widget.content

			if content then
				local name = H.plain_name(info)

				for j = 1, #NAMEPLATE_FIELDS do
					local field = NAMEPLATE_FIELDS[j]
					local text = content[field]
					local shown = H.recorded_plate(info, field) or H.recolored(text, color, name)

					if shown ~= text then
						swapped[n + 1] = content
						swapped[n + 2] = field
						swapped[n + 3] = text
						n = n + 3
						content[field] = shown
					end
				end
			end
		end
	end

	return n
end

function H.recorded_plate(info, field)
	local extras = info.extras

	if not extras then
		return nil
	end

	if field == "icon_text" then
		local icon = extras.plate_icon

		return icon ~= "" and extras.plate_header and icon or nil
	end

	local a = extras.plate_header

	if not a then
		return nil
	end

	local b, c = extras.plate_header2, extras.plate_header3

	if not b or b == "" then
		return a
	end

	local joined = info.plate_joined

	if not joined or joined[1] ~= a or joined[2] ~= b or joined[3] ~= c then
		joined = { a, b, c, a .. b .. (c or "") }
		info.plate_joined = joined
	end

	return joined[4]
end

function H.restore_nameplates(n)
	local swapped = H.swapped

	for i = 1, n, 3 do
		swapped[i][swapped[i + 1]] = swapped[i + 2]
		swapped[i] = nil
		swapped[i + 2] = nil
	end
end

function H.clear_team()
	bridges = {}
	H.recolor_cache = {}
	H.own_entry = nil
	local_extensions = nil
	H.real_visual_loadout = nil
	team_live = -1
	fallback_profile = nil
	H.viewer_key = nil
end

function H.inject_players(result)
	local viewer = H.viewer_bridge()

	if viewer and H.my_unique_id then
		result[H.my_unique_id] = nil
	end

	local spectate = mod.rec.spectate

	if spectate then
		for unique_id in pairs(spectate.hidden_ids) do
			if result[unique_id] then
				result[unique_id] = nil
			end
		end
	end

	for _, bridge in pairs(bridges) do
		if bridge.holder.row then
			result[bridge.unique_id] = bridge.player
		end
	end

	return result
end

function H.claim_panel_slots(minimum)
	if H.panel_slots_claimed then
		return
	end

	H.panel_slots_claimed = true

	mod:hook_require("scripts/ui/hud/elements/team_panel_handler/hud_element_team_panel_handler_settings",
		function(settings)
			if type(settings) ~= "table" or type(settings.max_panels) ~= "number" then
				return
			end

			if settings.max_panels < minimum then
				settings.max_panels = minimum
			end
		end)
end

function H.ensure_panel_slots(minimum)
	local made = 0
	local settings = require("scripts/ui/hud/elements/team_panel_handler/hud_element_team_panel_handler_settings")
	local scenegraphs = require("scripts/ui/hud/elements/team_panel_handler/hud_element_team_panel_handler_definitions").scenegraph_definition

	settings.max_panels = math.max(settings.max_panels or 4, minimum)

	local panel_size = settings.panel_size
	local panel_spacing = settings.panel_spacing
	local panel_offset = settings.panel_offset

	for i = 1, settings.max_panels - 1 do
		local id = "player_" .. i

		if not scenegraphs[id] then
			local previous = scenegraphs["player_" .. (i - 1)]
			local reference = previous or scenegraphs.local_player
			local position

			if previous then
				position = {
					previous.position[1] + panel_spacing[1],
					previous.position[2] - panel_size[2] - panel_spacing[2],
					previous.position[3],
				}
			else
				position = {
					reference.position[1] + panel_offset[1],
					reference.position[2] + panel_offset[2] - reference.size[2],
					panel_offset[3],
				}
			end

			scenegraphs[id] = {
				horizontal_alignment = reference.horizontal_alignment,
				parent = reference.parent,
				vertical_alignment = reference.vertical_alignment,
				size = { panel_size[1], panel_size[2] },
				position = position,
			}

			made = made + 1
		end
	end

	return made
end

H.PANEL_EDGE = 16

function H.fitting_step(panel, dy, more)
	if more < 1 or dy == 0 then
		return dy
	end

	local Hud = require("scripts/utilities/ui/hud")
	local lowest = RESOLUTION_LOOKUP.height * Hud.inverse_hud_scale() - panel.size[2]
	local y = panel.position[2]

	if panel.vertical_alignment == "bottom" then
		y = y + lowest
	elseif panel.vertical_alignment == "center" then
		y = y + lowest * 0.5
	end

	if dy < 0 then
		return math.max(dy, (H.PANEL_EDGE - y) / more)
	end

	return math.min(dy, (lowest - H.PANEL_EDGE - y) / more)
end

function H.extend_panel_stack(handler)
	local scenegraph = rawget(handler, "_ui_scenegraph")
	local positions = rawget(handler, "_position_scenegraphs")

	if type(scenegraph) ~= "table" or type(positions) ~= "table" or #positions < 3 then
		return
	end

	local second = scenegraph[positions[2]]
	local third = scenegraph[positions[3]]

	if not second or not third or not second.position or not third.position then
		return
	end

	local dx = third.position[1] - second.position[1]
	local dy = H.fitting_step(third, third.position[2] - second.position[2], handler:_num_other_player_panels() - 3)

	for i = 4, #positions do
		local previous = scenegraph[positions[i - 1]]
		local node = scenegraph[positions[i]]

		if previous and node and previous.position and node.position then
			node.position[1] = previous.position[1] + dx
			node.position[2] = previous.position[2] + dy
			node.position[3] = previous.position[3]
			node.horizontal_alignment = previous.horizontal_alignment
			node.vertical_alignment = previous.vertical_alignment
		end
	end
end

function H.local_player_unit()
	local player = Managers.player:local_player_safe(1)

	return player and player.player_unit or nil
end

function H.viewer_bridge()
	if not H.spectating or not H.viewer_key then
		return nil
	end

	local bridge = bridges[H.viewer_key]

	return bridge and bridge.holder.row and bridge or nil
end

function H.note_local_extensions(result)
	local_extensions = result
	H.real_visual_loadout = result and rawget(result, "visual_loadout") or nil
	H.real_weapon = result and rawget(result, "weapon") or nil
end

function H.teammate_extensions(player, output)
	local bridge = H.bridge_for(player)

	if not bridge then
		return nil
	end

	local base = local_extensions or EMPTY
	local own = bridge.key == H.viewer_key

	if bridge.extensions and bridge.extensions_base == base and bridge.extensions_own == own then
		return bridge.extensions
	end

	local o = bridge.player.overrides
	local husk = bridge.holder.husk

	output = output or {}
	output.unit = bridge.player.player_unit

	if own then
		output.unit_data = teammate_proxy(base.unit_data or husk.unit_data, o.unit_data)
		output.visual_loadout = teammate_proxy(base.visual_loadout or husk.visual_loadout, o.visual_loadout)
		output.dialogue = base.dialogue or husk.dialogue
		output.first_person = base.first_person or husk.first_person
		output.health = base.health and teammate_proxy(base.health, o.health) or husk.health
		output.toughness = base.toughness and teammate_proxy(base.toughness, o.toughness) or husk.toughness
		output.ability = base.ability and teammate_proxy(base.ability, o.ability) or husk.ability
		output.buff = base.buff or husk.buff
		output.coherency = base.coherency or husk.coherency
		output.interactor = base.interactor
		output.weapon = H.real_weapon or base.weapon
	else
		output.unit_data = teammate_proxy(husk.unit_data, o.unit_data)
		output.visual_loadout = teammate_proxy(husk.visual_loadout, o.visual_loadout)
		output.dialogue = husk.dialogue
		output.first_person = husk.first_person
		output.health = husk.health
		output.toughness = husk.toughness
		output.ability = husk.ability
		output.buff = husk.buff
		output.coherency = husk.coherency
		output.interactor = nil
		output.weapon = nil
	end

	bridge.extensions = output
	bridge.extensions_base = base
	bridge.extensions_own = own

	return output
end

local bosses = {}
local marked_alive = {}
local marked_health_alive = {}
local marked_entities = {}

H.minimum_panel_slots = 5
H.game_panel_slots = 4

function H.extra_panel_hidden(panel)
	local data = rawget(panel, "_data")
	local id = data and data.scenegraph_id

	local index = id and tonumber(string.match(id, "^player_(%d+)$"))

	if not index or index < H.game_panel_slots then
		return false
	end

	local studio = get_mod("hud_studio")
	local session = studio and studio:is_enabled() and rawget(studio, "hud_studio_session")
	local canvas = session and session.canvas and session.canvas()
	local vanilla = canvas and canvas.vanilla

	return type(vanilla) == "table" and vanilla.player_4 == false
end

H.spectator_extra_keep = {
	HudElementWorldMarkers = true,
	HudElementCustomizer = true,
	HudElementReplaysMenu = true,
	HudElementSmartTagging = true,
}

function H.set_spectating(value)
	H.spectating = value and true or false
end

function H.watched_body_unit()
	local spectate = mod.rec.spectate

	if not spectate or not spectate.target_eid or not spectate.unit_for then
		return nil
	end

	return spectate.unit_for(spectate.target_eid)
end

function H.drop_all_nameplates()
	local hud = Managers.ui:get_hud()
	local nameplates = hud and hud:element("HudElementNameplates")

	if type(nameplates) ~= "table" then
		return 0
	end

	local dropped = 0

	for _, field in ipairs({ "_nameplate_units", "_companion_nameplates" }) do
		local tracked = rawget(nameplates, field)

		if type(tracked) == "table" then
			for unit, data in pairs(tracked) do
				local marker_id = type(data) == "table" and data.marker_id

				if marker_id then
					Managers.event:trigger("remove_world_marker", marker_id)

					dropped = dropped + 1
				end

				tracked[unit] = nil
			end
		end
	end

	nameplates._scan_delay_duration = math.huge

	return dropped
end

function H.watched_first_person()
	local unit = H.watched_body_unit()

	if not unit or not Unit.alive(unit) then
		return nil
	end

	local extension = ScriptUnit.has_extension(unit, "first_person_system")

	if not extension or rawget(extension, "__deleted") then
		return nil
	end

	return extension
end

function H.inside_watched_body()
	local extension = H.watched_first_person()

	if not extension then
		return false
	end

	return extension:is_in_first_person_mode() == true
end

H.first_person_proxies = setmetatable({}, { __mode = "k" })
H.first_person_bound = setmetatable({}, { __mode = "k" })

function H.first_person_proxy(real)
	if type(real) ~= "table" then
		return nil
	end

	local proxy = H.first_person_proxies[real]

	if proxy then
		return proxy
	end

	proxy = setmetatable({}, {
		__index = function(_, key)
			local target = (active and H.watched_first_person()) or real
			local value = target[key]

			if type(value) ~= "function" then
				return value
			end

			local bound = H.first_person_bound[target]

			if not bound then
				bound = {}
				H.first_person_bound[target] = bound
			end

			local fn = bound[key]

			if not fn then
				fn = function(_, ...)
					return value(target, ...)
				end

				bound[key] = fn
			end

			return fn
		end,
	})

	H.first_person_proxies[real] = proxy

	return proxy
end

function H.is_spectating()
	return H.spectating and active
end

function H.spectator_keep_set()
	local keep = H.spectator_keep

	if keep then
		return keep
	end

	keep = {}

	local mods = {}
	local list = require("scripts/ui/hud/hud_elements_spectator")

	for i = 1, #list do
		local definition = list[i]
		local name = definition and definition.class_name

		if name then
			keep[name] = true

			local owner = H.element_owner(definition)

			if owner then
				mods[owner] = true
			end
		end
	end

	for name in pairs(H.spectator_extra_keep) do
		keep[name] = true
	end

	H.spectator_keep = keep
	H.spectator_mods = mods

	return keep
end

function H.element_owner(definition)
	local filename = definition.filename

	return type(filename) == "string" and string.match(filename, "^([^/]+)/scripts/mods/") or nil
end

function H.mod_element(element)
	local compat = mod.rec.compat

	return compat ~= nil and compat.mod_element(element)
end

function H.spectator_mod_keeps(hud, element)
	if not H.mod_element(element) then
		return false
	end

	local definitions = rawget(hud, "_element_definitions")
	local name = element.__class_name

	for i = 1, #definitions do
		local definition = definitions[i]

		if definition.class_name == name then
			return not H.spectator_mods[H.element_owner(definition)]
		end
	end

	return true
end

function H.spectator_pass(hud, wanted)
	local visible = rawget(hud, "_currently_visible_elements")
	local elements = rawget(hud, "_elements_array")

	if type(visible) ~= "table" or type(elements) ~= "table" then
		return nil
	end

	local keep = H.spectator_keep_set()

	if not next(keep) then
		return nil
	end

	if not wanted and not H.spectator_saved then
		return nil
	end

	if wanted and not H.spectator_saved then
		local saved = {}

		for name, status in pairs(visible) do
			saved[name] = status and true or false
		end

		H.spectator_saved = saved
	end

	local saved = H.spectator_saved or EMPTY
	local renderer = rawget(hud, "_ui_renderer")
	local retained = rawget(hud, "_elements_hud_retained_mode_lookup") or EMPTY
	local changed = 0

	for i = 1, #elements do
		local element = elements[i]
		local name = element and element.__class_name
		local status

		if not name then
			status = nil
		elseif wanted then
			status = (visible[name] and (keep[name] or H.spectator_mod_keeps(hud, element))) and true or false
		else
			status = saved[name] and true or false
		end

		if name and visible[name] ~= status then
			if element.set_visible then
				element:set_visible(status, renderer, retained[name])
			end

			visible[name] = status
			changed = changed + 1
		end
	end

	if not wanted then
		H.spectator_saved = nil
	end

	return changed
end

function H.apply_spectator_hud()
	local wanted = H.is_spectating() and true or false

	if wanted == (H.spectator_applied == true) then
		return
	end

	if not wanted and not H.spectator_saved then
		H.spectator_applied = false

		return
	end

	local hud = Managers.ui:get_hud()

	if not hud then
		return
	end

	local changed = H.spectator_pass(hud, wanted)

	if changed == nil then
		return
	end

	H.spectator_applied = wanted
end

function H.hide_watched_body_markers(world_markers)
	if not active then
		return
	end

	local watched = H.watched_body_unit()

	if not watched or not H.inside_watched_body() then
		return
	end

	local by_type = rawget(world_markers, "_markers_by_type")

	if type(by_type) ~= "table" then
		return
	end

	for _, markers in pairs(by_type) do
		for i = 1, #markers do
			local marker = markers[i]

			if marker.unit == watched and marker.draw then
				marker.draw = false
			end
		end
	end
end

local function boss_hud_element()
	local hud = Managers.ui:get_hud()

	return hud and hud:element("HudElementBossHealth") or nil
end

local function mark_in(list, marked, unit, on)
	if type(list) ~= "table" or not unit then
		return
	end

	if on then
		if not marked[unit] and list[unit] == nil then
			marked[unit] = true
			list[unit] = true
		end
	elseif marked[unit] then
		marked[unit] = nil
		list[unit] = nil
	end
end

local function mark_alive(unit, on, health_alive)
	mark_in(rawget(_G, "ALIVE"), marked_alive, unit, on)
	mark_in(rawget(_G, "HEALTH_ALIVE"), marked_health_alive, unit, on and health_alive)
end

local function mark_entity(unit, boss, on)
	local entities = rawget(_G, "G_Entities")

	if type(entities) ~= "table" or not unit then
		return
	end

	if on then
		if not marked_entities[unit] and entities[unit] == nil and boss.breed then
			marked_entities[unit] = true
			entities[unit] = {
				unit_data_system = boss.unit_data_proxy,
				health_system = boss.health_proxy,
			}
		end

		if marked_entities[unit] then
			entities[unit].toughness_system = not boss.no_toughness and boss.toughness_proxy or nil
		end
	elseif marked_entities[unit] then
		marked_entities[unit] = nil
		entities[unit] = nil
	end
end

function H.boss_answer_nil()
	return nil
end

local boss_proxy_meta = {
	__index = function(_, key)
		if type(key) ~= "string" or string.sub(key, 1, 1) == "_" then
			return nil
		end

		return H.boss_answer_nil
	end,
}

local function boss_proxy(methods)
	return setmetatable(methods, boss_proxy_meta)
end

local function boss_target(boss)
	local HudElementBossHealthSettings = require("scripts/ui/hud/elements/boss_health/hud_element_boss_health_settings")
	local HudElementBossToughnessSettings = require("scripts/ui/hud/elements/boss_health/hud_element_boss_toughness_settings")
	local HudHealthBarLogic = require("scripts/ui/hud/elements/hud_health_bar_logic")

	return {
		replays_eid = boss.eid,
		unit = boss.unit,
		breed = EMPTY,
		localized_display_name = " " .. tostring(boss.name or ""),
		health_extension = boss.health_proxy,
		toughness_extension = not boss.no_toughness and boss.toughness_proxy or nil,
		boss_extension = boss.extension,
		buff_extension = boss.buff_proxy,
		health_bar_logic = HudHealthBarLogic:new(HudElementBossHealthSettings),
		toughness_bar_logic = HudHealthBarLogic:new(HudElementBossToughnessSettings),
		num_grudge_marks = 0,
		grudge_mark_template_indices = {},
		grudge_mark_texts = { "", "", "" },
	}
end

function H.set_boss(eid, name, unit, health_permille, toughness_permille, max_health, max_toughness, breed, grudge)
	local boss = bosses[eid]

	if not boss then
		boss = {
			eid = eid,
			stored_attacks = {},
			health = 1,
			toughness = 1,
			no_toughness = true,
			max_health = 1,
			max_toughness = 1,
			grudge = {},
		}
		bosses[eid] = boss

		boss.buff_proxy = boss_proxy({
			has_buff_using_buff_template = function(_, buff_template_name) return boss.grudge[buff_template_name] == true end,
		})

		boss.health_proxy = boss_proxy({
			current_health_percent = function() return boss.health end,
			current_health = function() return boss.health * boss.max_health end,
			max_health = function() return boss.max_health end,
			damage_taken = function() return boss.max_health * (1 - boss.health) end,
			total_damage_taken = function() return boss.max_health * (1 - boss.health) end,
			permanent_damage_taken = function() return 0 end,
			permanent_damage_taken_percent = function() return 0 end,
			max_wounds = function() return 1 end,
			num_wounds = function() return 1 end,
			is_invulnerable = function() return true end,
			is_unkillable = function() return false end,
			is_alive = function() return boss.health > 0 end,
			is_dead = function() return boss.health <= 0 end,
			is_knocked_down = function() return false end,
			hit_mass = function() return nil end,
			last_damaging_unit = function() return boss.last_damaging_unit end,
			last_hit_zone_name = function() return boss.last_hit_zone_name end,
			last_hit_was_critical = function() return boss.last_hit_was_critical end,
			was_hit_by_critical_hit_this_render_frame = function() return false end,
			set_last_damaging_unit = function(_, unit_hit_by, hit_zone_name, was_critical)
				boss.last_damaging_unit = unit_hit_by
				boss.last_hit_zone_name = hit_zone_name
				boss.last_hit_was_critical = was_critical
			end,
			health_depleted = function() return end,
			add_damage = function() return end,
			add_heal = function() return end,
			set_invulnerable = function() return end,
			set_unkillable = function() return end,
			pre_update = function() return end,
			golden_health = function() return 0 end,
			max_golden_health = function() return 0 end,
			add_golden_health = function() return end,
			remove_golden_health = function() return 0 end,
		})
		boss.toughness_proxy = boss_proxy({
			current_toughness_percent = function() return boss.toughness end,
			max_toughness = function() return boss.max_toughness end,
			toughness_damage = function() return boss.max_toughness * (1 - boss.toughness) end,
			toughness_templates = function() return nil, nil end,
			stored_attacks = function() return boss.stored_attacks end,
			recover_percentage_toughness = function() return end,
			update = function() return end,
		})
		boss.extension = boss_proxy({
			boss_is_depleted_interrupter = function() return false end,
			display_name = function() return boss.name end,
			is_empowered = function() return false end,
			is_weakened = function() return false end,
			time_since_first_damage = function() return math.huge end,
			get_boss_handler = function() return nil end,
			grudge_mark_names = function() return nil end,
			damaged = function() return end,
			update = function() return end,
		})
		boss.unit_data_proxy = boss_proxy({
			breed = function() return boss.breed end,
			breed_name = function() return type(boss.breed) == "table" and boss.breed.name or nil end,
			faction_name = function() return type(boss.breed) == "table" and boss.breed.faction_name or nil end,
			is_companion = function() return false end,
			breed_size_variation = function() return 0 end,
			hit_zone = function() return nil end,
			hit_zone_actors = function() return nil end,
			bind_pose = function() return nil end,
			node_bind_pose = function() return nil end,
			is_owned_by_death_manager = function() return false end,
			ragdoll_actor_name_from_actor_index = function() return nil end,
		})
	end

	if name then
		boss.name = name
	end

	if grudge ~= boss.grudge_list then
		boss.grudge_list = grudge
		boss.grudge = {}

		for i = 1, grudge and #grudge or 0 do
			boss.grudge[grudge[i]] = true
		end
	end

	if breed then
		boss.breed = breed
	end

	if max_health and max_health > 0 then
		boss.max_health = max_health
	end

	if max_toughness and max_toughness > 0 then
		boss.max_toughness = max_toughness
	end

	boss.unit = unit

	if health_permille then
		boss.health = health_permille * 0.001
	end

	if toughness_permille then
		boss.no_toughness = toughness_permille == C.NO_VALUE

		if not boss.no_toughness then
			boss.toughness = toughness_permille * 0.001
		end
	end
end

function H.drop_boss(eid)
	if bosses[eid] then
		bosses[eid] = nil
	end
end

function H.refresh_bosses()
	local element = boss_hud_element()

	if not element or not element._active_targets_by_unit then
		return
	end

	local by_unit = element._active_targets_by_unit
	local array = element._active_targets_array

	for _, boss in pairs(bosses) do
		local unit = boss.unit

		if unit and Unit.alive(unit) then
			mark_entity(unit, boss, true)
			mark_alive(unit, true, boss.health > 0)

			if not by_unit[unit] then
				local target = boss_target(boss)

				by_unit[unit] = target
				array[#array + 1] = target
				element._force_update = true
			elseif boss.no_toughness and by_unit[unit].toughness_extension then
				by_unit[unit].toughness_extension = nil
			end
		end
	end

	for i = #array, 1, -1 do
		local target = array[i]
		local eid = target.replays_eid

		if eid and (not bosses[eid] or not Unit.alive(target.unit)) then
			by_unit[target.unit] = nil

			mark_alive(target.unit, false)
			mark_entity(target.unit, nil, false)
			table.remove(array, i)

			element._force_update = true
		end
	end

	element:_set_active(#array > 0)
end

function H.clear_bosses()
	bosses = {}

	H.refresh_bosses()

	for unit in pairs(marked_alive) do
		mark_alive(unit, false)
	end

	for unit in pairs(marked_entities) do
		mark_entity(unit, nil, false)
	end

	marked_alive = {}
	marked_health_alive = {}
	marked_entities = {}
end

function H.forget_world()
	local caches = { proxy_cache, unit_data_proxies, H.first_person_proxies, H.first_person_bound, H.buff_views,
		H.buff_fakes, H.buff_order_pending }

	for i = 1, #caches do
		local cache = caches[i]

		for key in pairs(cache) do
			cache[key] = nil
		end
	end
end

return H

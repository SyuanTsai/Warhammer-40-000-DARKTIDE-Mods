local mod = get_mod("Replays")

local X = {
	in_ui = false,
	depth = 0,
	hud_depth = 0,
	focus_on = false,
	mod_depth = 0,
	tagging = false,
	game_classes = {},
	wrapped_count = setmetatable({}, { __mode = "k" }),
	squad_frame = -1,
	squad = {},
	squad_humans = {},
	squad_bots = {},
	squad_peers = {},
	squad_members = {},
	squad_peer_table = {},
	mod_overlay = {},
	focus_overlay = {},
	bypass = 0,
	frame = 0,
	built_frame = -1,
	built_revision = -1,
	routes = {},
	bodies = {},
	marked = {},
	swapped = false,
	saved_extension = nil,
	saved_has_extension = nil,
	remote_saved = {},
	installed = false,
	patched = {},
	overlays = {},
	overlay_from = {},
	overlay_saved = {},
	overlay_on = false,
}

X.ROUTED_SYSTEMS = {
	health = "health_system",
	toughness = "toughness_system",
	ability = "ability_system",
	unit_data = "unit_data_system",
	visual_loadout = "visual_loadout_system",
}

X.TEAMMATE_SYSTEMS = {
	health = "health_system",
	toughness = "toughness_system",
	ability = "ability_system",
	unit_data = "unit_data_system",
	visual_loadout = "visual_loadout_system",
}

X.QUERY_SYSTEMS = {
	"buff_system",
	"talent_system",
}

function X.playing()
	local play = mod.rec.playback

	return play ~= nil and play.state == "playing"
end

function X.replay_running()
	local play = mod.rec.playback

	return play ~= nil and play.state ~= nil and play.state ~= "idle"
end

function X.unbypass(lifted, ...)
	X.bypass = X.bypass - 1

	if lifted then
		X.overlay_entities()
	end

	return ...
end

function X.raw(fn, ...)
	X.bypass = X.bypass + 1

	return X.unbypass(X.lift_overlay(), fn(...))
end

function X.build_overlays()
	local entities = rawget(_G, "G_Entities")
	local overlays = X.overlays
	local from = X.overlay_from
	local routes = X.routes

	for unit in pairs(overlays) do
		if routes[unit] == nil or not entities or (from[unit] and entities[unit] == nil) then
			overlays[unit] = nil
			from[unit] = nil
		end
	end

	if type(entities) ~= "table" then
		return
	end

	for unit, route in pairs(routes) do
		local real = entities[unit] or false

		if real or X.bodies[unit] then
			local overlay = overlays[unit]

			if overlay then
				for key in pairs(overlay) do
					overlay[key] = nil
				end
			else
				overlay = {}
				overlays[unit] = overlay
			end

			if real then
				for key, extension in pairs(real) do
					overlay[key] = extension
				end
			end

			for key, extension in pairs(route) do
				overlay[key] = extension
			end

			from[unit] = real
		end
	end

	X.build_mod_overlay(entities)
	X.build_focus_overlay(entities)
end

function X.build_focus_overlay(entities)
	local overlay = X.focus_overlay
	local unit = X.focus_body

	table.clear(overlay)

	local real = unit and X.own_route and X.routes[unit] ~= X.own_route and entities[unit]

	if not real then
		return
	end

	for key, extension in pairs(real) do
		overlay[key] = extension
	end

	for key, extension in pairs(X.own_route) do
		overlay[key] = extension
	end
end

function X.build_mod_overlay(entities)
	local overlay = X.mod_overlay
	local unit = X.mod_route_unit

	table.clear(overlay)

	local real = unit and entities[unit]

	if not real then
		return
	end

	for key, extension in pairs(real) do
		overlay[key] = extension
	end

	for key, extension in pairs(X.mod_route) do
		overlay[key] = extension
	end
end

function X.overlay_entities()
	if X.overlay_on then
		return
	end

	local entities = rawget(_G, "G_Entities")

	if type(entities) ~= "table" then
		return
	end

	local saved = X.overlay_saved
	local from = X.overlay_from

	for unit, overlay in pairs(X.overlays) do
		local real = entities[unit] or false

		if real == from[unit] then
			saved[unit] = real
			entities[unit] = overlay
		end
	end

	X.overlay_on = true
end

function X.drop_overlay()
	if not X.overlay_on then
		return
	end

	local entities = rawget(_G, "G_Entities")
	local overlays = X.overlays

	for unit, real in pairs(X.overlay_saved) do
		if entities and entities[unit] == overlays[unit] then
			entities[unit] = real or nil
		end

		X.overlay_saved[unit] = nil
	end

	X.overlay_on = false
end

function X.lift_overlay()
	if not X.overlay_on then
		return false
	end

	X.drop_overlay()

	return true
end

function X.routed_extension(unit, system_name, ...)
	local route = X.bypass == 0 and X.routes[unit]

	if route then
		local extension = route[system_name]

		if extension ~= nil then
			return extension
		end
	end

	return X.saved_extension(unit, system_name, ...)
end

function X.routed_has_extension(unit, system_name, ...)
	local route = X.bypass == 0 and X.routes[unit]

	if route then
		local extension = route[system_name]

		if extension ~= nil then
			return extension
		end
	end

	return X.saved_has_extension(unit, system_name, ...)
end

function X.route_table(set, systems)
	local route = {}
	local any = false

	for key, system_name in pairs(systems) do
		local extension = set[key]

		if extension ~= nil then
			route[system_name] = extension
			any = true
		end
	end

	return any and route or nil
end

function X.add_queries(H, unit, route)
	if not H.query_extension then
		return
	end

	local lookup = X.swapped and X.saved_has_extension or ScriptUnit.has_extension

	for i = 1, #X.QUERY_SYSTEMS do
		local system_name = X.QUERY_SYSTEMS[i]
		local real = lookup(unit, system_name)
		local proxy = real and H.query_extension(system_name, real)

		if proxy then
			route[system_name] = proxy
		end
	end
end

function X.clear_routes()
	local routes = X.routes
	local bodies = X.bodies

	X.own_route = nil
	X.focus_body = nil

	for unit in pairs(routes) do
		routes[unit] = nil
	end

	for unit in pairs(bodies) do
		bodies[unit] = nil
	end
end

function X.route_bodies(H)
	if not H.teammate_bridges then
		return 0
	end

	local entities = rawget(_G, "G_Entities")
	local count = 0

	for _, bridge in pairs(H.teammate_bridges()) do
		local body = bridge.player.player_unit

		if body and X.routes[body] == nil and not (entities and entities[body]) and Unit.alive(body) then
			local set = H.teammate_extensions(bridge.player, nil)
			local route = set and X.route_table(set, X.TEAMMATE_SYSTEMS)

			if route then
				X.routes[body] = route
				X.bodies[body] = bridge
				count = count + 1
			end
		end
	end

	return count
end

function X.mark_bodies()
	local alive = rawget(_G, "HEALTH_ALIVE")
	local H = mod.rec.hudlink

	if type(alive) ~= "table" or not H then
		return
	end

	for body, bridge in pairs(X.bodies) do
		if alive[body] == nil and H.body_reads_as_alive(bridge) then
			alive[body] = true
			X.marked[body] = true
		end
	end
end

function X.unmark_bodies()
	local alive = rawget(_G, "HEALTH_ALIVE")
	local marked = X.marked

	for body in pairs(marked) do
		marked[body] = nil

		if alive then
			alive[body] = nil
		end
	end
end

function X.build_routes()
	X.clear_routes()

	local H = mod.rec.hudlink
	local SP = mod.rec.spectate

	if not H or not H.substitution_live or not H.substitution_live() then
		return 0
	end

	local count = 0
	local hud = H.hud_instance
	local set = type(hud) == "table" and rawget(hud, "_extensions")
	local unit = type(set) == "table" and set.unit

	local own_route = nil

	if unit and Unit.alive(unit) then
		own_route = X.route_table(set, X.ROUTED_SYSTEMS)

		if own_route then
			X.add_queries(H, unit, own_route)

			X.routes[unit] = own_route
			count = count + 1
		end
	end

	X.mod_route_unit = nil
	X.mod_route = nil
	X.own_route = own_route

	if unit and own_route and X.focus_on and H.teammate_bridges then
		for _, bridge in pairs(H.teammate_bridges()) do
			if bridge.holder.row and bridge.player.player_unit == unit and bridge.key ~= H.viewer_key then
				local mate_set = H.teammate_extensions(bridge.player, nil)

				X.mod_route = mate_set and X.route_table(mate_set, X.TEAMMATE_SYSTEMS)
				X.mod_route_unit = X.mod_route and unit or nil
			end
		end
	end

	if SP and SP.bots and H.bridge_for_eid and H.teammate_extensions then
		for eid, bot in pairs(SP.bots) do
			local bot_unit = bot.unit
			local bridge = bot_unit and Unit.alive(bot_unit) and H.bridge_for_eid(eid)

			if bridge then
				local set = H.teammate_extensions(bridge.player, nil)
				local route = set and X.route_table(set, X.TEAMMATE_SYSTEMS)

				if route then
					X.routes[bot_unit] = route
					count = count + 1
				end
			elseif bot_unit and own_route and eid == SP.target_eid then
				X.routes[bot_unit] = own_route
				count = count + 1
			end
		end
	end

	local target = own_route and X.focus_on and SP and SP.target_eid and SP.bots and SP.bots[SP.target_eid]

	X.focus_body = target and target.unit or nil

	return count + X.route_bodies(H)
end

function X.swap_lookups()
	if X.swapped or next(X.routes) == nil then
		return false
	end

	X.saved_extension = ScriptUnit.extension
	X.saved_has_extension = ScriptUnit.has_extension
	ScriptUnit.extension = X.routed_extension
	ScriptUnit.has_extension = X.routed_has_extension
	X.swapped = true

	return true
end

function X.restore_lookups()
	if not X.swapped then
		return false
	end

	if ScriptUnit.extension == X.routed_extension then
		ScriptUnit.extension = X.saved_extension
	end

	if ScriptUnit.has_extension == X.routed_has_extension then
		ScriptUnit.has_extension = X.saved_has_extension
	end

	X.swapped = false

	return true
end

function X.identity_method(player, name, answer)
	local original = player[name]

	if type(original) ~= "function" then
		return
	end

	player[name] = function(self, ...)
		local identity = X.in_ui and rawget(self, "replays_identity")

		if identity then
			local value = answer(identity)

			if value ~= nil then
				return value
			end
		end

		return original(self, ...)
	end
end

function X.install_identity(player)
	if rawget(player, "replays_identity_installed") then
		return
	end

	player.replays_identity_installed = true

	X.identity_method(player, "is_human_controlled", function(identity)
		return identity.is_human ~= false
	end)
	X.identity_method(player, "type", function(identity)
		return identity.is_human ~= false and "RemotePlayer" or "BotPlayer"
	end)
	X.identity_method(player, "character_id", function(identity)
		local extras = identity.extras
		local profile = identity.profile

		return (extras and extras.character_id) or (profile and profile.character_id) or nil
	end)
	X.identity_method(player, "slot", function(identity)
		return identity.slot
	end)
	X.identity_method(player, "account_id", function(identity)
		return identity.account_id
	end)
end

function X.install_viewer_slot(player)
	if rawget(player, "replays_slot_installed") ~= X then
		player.replays_slot_installed = X

		X.identity_method(player, "slot", function(identity)
			return identity.slot
		end)
	end

	if rawget(player, "replays_account_installed") ~= X then
		player.replays_account_installed = X

		X.identity_method(player, "account_id", function(identity)
			if X.hud_depth > 0 then
				return identity.account_id
			end

			return nil
		end)
	end
end

function X.focus_answer(identity, name)
	if name == "account_id" then
		return identity.account_fn
	end

	if name == "slot" then
		return function()
			return identity.slot
		end
	end

	return identity.overrides[name]
end

X.FOCUS_ANSWERS = { "name", "character_id", "character_name", "profile", "archetype_name", "breed_name", "slot", "account_id" }

function X.install_viewer_focus(player, identity)
	if rawget(player, "replays_focus_installed") == X then
		return
	end

	player.replays_focus_installed = X

	for i = 1, #X.FOCUS_ANSWERS do
		local name = X.FOCUS_ANSWERS[i]
		local answer = X.focus_answer(identity, name)

		X.identity_method(player, name, function()
			if X.focus_on and X.mod_depth > 0 then
				return answer()
			end

			return nil
		end)
	end
end

function X.hud_done(...)
	X.hud_depth = math.max(X.hud_depth - 1, 0)

	return ...
end

function X.hud(func, hud, ...)
	X.hud_depth = X.hud_depth + 1

	if type(hud) == "table" and X.playing() then
		X.wrap_mod_elements(hud)
	end

	return X.hud_done(func(hud, ...))
end

function X.game_element_classes()
	local known = X.game_classes

	for path, module in pairs(package.loaded) do
		if type(module) == "table" and type(path) == "string" and string.find(path, "scripts/ui/hud/elements/", 1, true) == 1 then
			local name = rawget(module, "__class_name")

			if name then
				known[name] = true
			end
		end
	end

	return known
end

function X.mod_element(element)
	local name = element.__class_name

	if not name then
		return false
	end

	if X.game_classes[name] or name == "HudElementReplaysMenu" then
		return false
	end

	return not X.game_element_classes()[name]
end

function X.mod_enter()
	X.mod_depth = X.mod_depth + 1

	if X.mod_depth == 1 and X.in_ui and (X.focus_on or X.free_cam()) then
		X.lend_viewer_body()
	end
end

function X.mod_done(...)
	X.mod_depth = math.max(X.mod_depth - 1, 0)

	if X.mod_depth == 0 and X.lent_player then
		X.return_viewer_body()
	end

	return ...
end

function X.free_cam()
	local H = mod.rec.hudlink

	return H ~= nil and H.spectating == true
end

function X.lend_viewer_body()
	if X.free_cam() then
		local viewer = X.viewer_player
		local own = viewer and viewer.player_unit

		if own then
			X.lent_player = viewer
			X.lent_unit = own
			X.lent_route = X.routes[own]
			viewer.player_unit = nil
		end

		return
	end

	local SP = mod.rec.spectate
	local target = SP and SP.target_eid and SP.bots and SP.bots[SP.target_eid]
	local body = target and target.unit
	local viewer = X.viewer_player
	local own = viewer and viewer.player_unit

	if not body or not own or body == own or not X.routes[body] then
		return
	end

	X.lent_player = viewer
	X.lent_unit = own
	X.lent_route = X.routes[own]

	viewer.player_unit = body

	if X.mod_route_unit == own then
		X.routes[own] = X.mod_route
		X.lent_own_overlay = X.lend_overlay(own, X.mod_overlay)
	end

	if X.own_route and X.routes[body] ~= X.own_route then
		X.lent_body = body
		X.lent_body_route = X.routes[body]
		X.routes[body] = X.own_route
		X.lent_body_overlay = body == X.focus_body and X.lend_overlay(body, X.focus_overlay) or nil
	end
end

function X.lend_overlay(unit, lent)
	local kept = X.overlays[unit]

	if not kept or not next(lent) then
		return nil
	end

	X.overlays[unit] = lent

	local entities = rawget(_G, "G_Entities")

	if entities and entities[unit] == kept then
		entities[unit] = lent
	end

	return kept
end

function X.unlend_overlay(unit, lent, kept)
	if not kept then
		return
	end

	X.overlays[unit] = kept

	local entities = rawget(_G, "G_Entities")

	if entities and entities[unit] == lent then
		entities[unit] = kept
	end
end

function X.return_viewer_body()
	local viewer, own = X.lent_player, X.lent_unit

	X.lent_player = nil
	X.lent_unit = nil

	if viewer.player_unit ~= own then
		viewer.player_unit = own
	end

	X.routes[own] = X.lent_route
	X.lent_route = nil
	X.unlend_overlay(own, X.mod_overlay, X.lent_own_overlay)
	X.lent_own_overlay = nil

	local body = X.lent_body

	if body then
		X.routes[body] = X.lent_body_route
		X.unlend_overlay(body, X.focus_overlay, X.lent_body_overlay)
		X.lent_body = nil
		X.lent_body_route = nil
		X.lent_body_overlay = nil
	end
end

function X.wrap_squad_method(element, name)
	local original = element[name]

	if type(original) ~= "function" then
		return
	end

	if element.__class_name == "HudCanvas" then
		element[name] = function(canvas, ...)
			X.mod_enter()
			X.canvas_enter(canvas)

			return X.mod_done(X.canvas_done(canvas, original(canvas, ...)))
		end

		return
	end

	element[name] = function(...)
		X.mod_enter()

		return X.mod_done(original(...))
	end
end

function X.wrap_mod_elements(hud)
	local elements = rawget(hud, "_elements_array")

	if type(elements) ~= "table" or X.wrapped_count[hud] == #elements then
		return
	end

	X.wrapped_count[hud] = #elements

	for i = 1, #elements do
		local element = elements[i]

		if type(element) == "table" and rawget(element, "replays_squad_wrapped") == nil then
			local is_mod = X.mod_element(element)

			element.replays_squad_wrapped = is_mod

			if is_mod then
				X.wrap_squad_method(element, "update")
				X.wrap_squad_method(element, "draw")
			end
		end
	end
end

function X.squad_on()
	return X.mod_depth > 0 and X.in_ui and X.playing()
end

function X.squad_players()
	local only = X.squad_mode

	if X.squad_frame == X.frame and X.squad_built_mode == only then
		return X.squad
	end

	X.squad_frame = X.frame
	X.squad_built_mode = only

	local squad, humans, bots, peers, members = X.squad, X.squad_humans, X.squad_bots, X.squad_peers, X.squad_members

	table.clear(squad)
	table.clear(humans)
	table.clear(bots)
	table.clear(peers)
	table.clear(members)

	local viewer = X.viewer_player
	local free = X.free_cam()

	if viewer and not free then
		squad[viewer:unique_id()] = viewer
		humans[viewer:unique_id()] = viewer
	end

	local H = mod.rec.hudlink
	local SP = mod.rec.spectate

	if H and H.substitution_live() then
		for _, bridge in pairs(H.teammate_bridges()) do
			local r = bridge.holder.row

			if r and (free or bridge.key ~= H.viewer_key) and (only == nil or (X.extra_index[bridge] or 0) == only) then
				local stand_in = SP and r.eid and SP.bots[r.eid]
				local player = stand_in and stand_in.player or bridge.player

				local unique_id = player:unique_id()

				squad[unique_id] = player
				peers[player:peer_id()] = true
				members[#members + 1] = player

				if player:is_human_controlled() then
					humans[unique_id] = player
				else
					bots[unique_id] = player
				end
			end
		end
	end

	return squad
end

X.CANVAS_TEAMMATES = 3
X.CANVAS_READS = { "is_visible", "run_script", "evaluate", "get_scale", "get_shift" }
X.EXTRA_LANES = 4
X.EXTRA_FRAMES = 16
X.MIDDLE = { 0.15, 0.6 }
X.canvas_list = {}
X.extra_order = {}
X.extra_index = {}
X.extra_depth = 0

function X.by_slot(a, b)
	return a.holder.row.slot < b.holder.row.slot
end

function X.count_extras(free)
	local H = mod.rec.hudlink
	local order, index = X.extra_order, X.extra_index
	local recorder = nil

	table.clear(order)
	table.clear(index)

	if not H or not H.substitution_live() then
		return 0
	end

	for _, bridge in pairs(H.teammate_bridges()) do
		local r = bridge.holder.row

		if r and free and r.is_viewer then
			recorder = bridge
		elseif r and (free or bridge.key ~= H.viewer_key) then
			order[#order + 1] = bridge
		end
	end

	table.sort(order, X.by_slot)

	if recorder then
		table.insert(order, math.min(#order, X.CANVAS_TEAMMATES) + 1, recorder)
	end

	for i = X.CANVAS_TEAMMATES + 1, #order do
		index[order[i]] = i - X.CANVAS_TEAMMATES
	end

	return math.max(#order - X.CANVAS_TEAMMATES, 0)
end

function X.canvas_enter(canvas)
	X.canvas_saved = nil

	if not X.in_ui then
		return
	end

	local free = X.free_cam()
	local extras = X.count_extras(free)

	if not free and extras == 0 then
		return
	end

	local blocks = rawget(canvas, "_blocks")
	local plan = blocks and X.canvas_plan(blocks)

	if not plan then
		return
	end

	local families = plan.families

	if #families == 0 then
		extras = 0
	end

	if extras == 0 and (not free or plan.mine_count == 0) then
		return
	end

	local view = free and plan.free or plan.follow
	local list = X.canvas_list

	table.clear(list)

	X.extra_made = false

	for i = 1, #blocks do
		local block = blocks[i]

		if not free or not plan.mine[block] then
			list[#list + 1] = block
		elseif extras > 0 and plan.twins[block] then
			X.add_extra(list, plan, view, plan.twins[block], 1)
		end
	end

	for k = 1, extras do
		for i = 1, #families do
			local family = families[i]

			if k > 1 or not free or not family.twin then
				X.add_extra(list, plan, view, family, k)
			end
		end
	end

	canvas._blocks = list
	X.canvas_saved = blocks
	X.squad_mode = extras > 0 and 0 or nil
end

function X.canvas_done(canvas, ...)
	local blocks = X.canvas_saved

	if blocks then
		X.canvas_saved = nil
		X.squad_mode = nil
		canvas._blocks = blocks
	end

	return ...
end

function X.add_extra(list, plan, view, family, k)
	local spot = X.extra_spot(plan, view, family, k)
	local copy = family.copies[k]

	if not spot or (not copy and X.extra_made) then
		return
	end

	if not copy then
		copy = X.extra_block(plan.hs, family.player_4, k)
		family.copies[k] = copy
		X.extra_made = true
	end

	copy.offset[1], copy.offset[2] = spot[1] - family.left, spot[2] - family.top
	list[#list + 1] = copy
end

function X.canvas_plan(blocks)
	local hs = get_mod("hud_studio")
	local scale = hs and hs.hud_studio_scale

	if not scale or not hs.hud_studio_rebind or not hs.hud_studio_block or not hs.hud_studio_session then
		return nil
	end

	local cache = X.canvas_cache
	local n = #blocks
	local pct = scale.pct()

	if cache and cache.blocks == blocks and cache.n == n and cache.first == blocks[1] and cache.last == blocks[n] and cache.pct == pct and cache.width == RESOLUTION_LOOKUP.width and cache.height == RESOLUTION_LOOKUP.height then
		return cache.plan
	end

	X.canvas_cache = {
		blocks = blocks,
		n = n,
		first = blocks[1],
		last = blocks[n],
		pct = pct,
		width = RESOLUTION_LOOKUP.width,
		height = RESOLUTION_LOOKUP.height,
		plan = X.read_layout(hs, blocks, pct),
	}

	return X.canvas_cache.plan
end

function X.teammate_source(block, ids, rebind)
	for i = 1, #ids do
		if ids[i] == "player_1" or ids[i] == "player_spectated" then
			return nil
		end
	end

	local counts = {}
	local best, most = nil, 0

	rebind.count_reads(block, ids, counts)

	for i = 1, #ids do
		local id = ids[i]
		local reads = counts[id] or 0

		if string.find(id, "^player_[234]$") and reads > most then
			best, most = id, reads
		end
	end

	return best
end

function X.shows_without_me(ids)
	local mine, others = false, false

	for i = 1, #ids do
		if ids[i] == "player_1" then
			mine = true
		elseif string.find(ids[i], "^player_") then
			others = true
		end
	end

	return others or not mine
end

function X.block_shape(block)
	local types = {}
	local nodes = block.nodes

	for i = 1, #nodes do
		types[i] = tostring(nodes[i].type)
	end

	return table.concat(types, ",")
end

function X.node_bounds(block)
	local nodes = block.nodes

	if #nodes == 0 then
		return nil
	end

	local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge

	for i = 1, #nodes do
		local node = nodes[i]
		local offset = node.offset
		local size = node.style and node.style.size
		local x = offset and offset[1] or 0
		local y = offset and offset[2] or 0

		x0 = math.min(x0, x)
		y0 = math.min(y0, y)
		x1 = math.max(x1, x + (size and size[1] or 0))
		y1 = math.max(y1, y + (size and size[2] or 0))
	end

	return { x0, y0, x1, y1 }
end

function X.block_rect(block)
	local bounds = X.node_bounds(block)
	local x, y = block.offset[1], block.offset[2]

	return bounds and { x + bounds[1], y + bounds[2], x + bounds[3], y + bounds[4] }
end

function X.overlap(a, b)
	return a[1] < b[3] and b[1] < a[3] and a[2] < b[4] and b[2] < a[4]
end

function X.on_top_of(panel, rect)
	local x, y = (panel[1] + panel[3]) * 0.5, (panel[2] + panel[4]) * 0.5

	return x > rect[1] and x < rect[3] and y > rect[2] and y < rect[4]
end

function X.you_twin(template, blocks, mine)
	local shape = X.block_shape(template)

	for i = 1, #blocks do
		local block = blocks[i]

		if mine[block] and X.block_shape(block) == shape then
			return block
		end
	end

	return nil
end

function X.read_layout(hs, blocks, pct)
	local rebind, session = hs.hud_studio_rebind, hs.hud_studio_session
	local by_shape, family_of, rects = {}, {}, {}
	local half_w = RESOLUTION_LOOKUP.width * RESOLUTION_LOOKUP.inverse_scale * 0.5 / pct
	local half_h = RESOLUTION_LOOKUP.height * RESOLUTION_LOOKUP.inverse_scale * 0.5 / pct
	local middle_w, middle_h = half_w * X.MIDDLE[1], half_h * X.MIDDLE[2]
	local free, follow = {}, {}
	local plan = {
		hs = hs,
		mine = {},
		mine_count = 0,
		families = {},
		twins = {},
		screen = { -half_w, -half_h, half_w, half_h },
		middle = { -middle_w, -middle_h, middle_w, middle_h },
		free = { taken = free, spots = {} },
		follow = { taken = follow, spots = {} },
	}

	for i = 1, #blocks do
		local block = blocks[i]

		if not session.is_trashed(block) and not session.folder_hidden(block) then
			local ids = rebind.rebind_candidates(block)
			local source = X.teammate_source(block, ids, rebind)
			local rect = X.block_rect(block)

			rects[block] = rect

			if source and rect then
				local shape = X.block_shape(block)
				local family = by_shape[shape] or { copies = {}, panels = {} }

				by_shape[shape] = family
				family[source] = block
				family.panels[#family.panels + 1] = rect
				family_of[block] = family
			end

			local entry = { family = family_of[block], rect = rect }

			if rect then
				follow[#follow + 1] = entry
			end

			if not X.shows_without_me(ids) then
				plan.mine[block] = true
				plan.mine_count = plan.mine_count + 1
			elseif rect then
				free[#free + 1] = entry
			end
		end
	end

	for i = 1, #blocks do
		local top = blocks[i]
		local family = family_of[top]

		if family and family.player_4 == top and family.player_3 then
			local twin = X.you_twin(top, blocks, plan.mine)

			if twin then
				family.twin = rects[twin]
				plan.twins[twin] = family
			end

			X.line_up(plan, family, rects)

			plan.families[#plan.families + 1] = family
		end
	end

	return plan
end

function X.sits_on(family, rect)
	local panels = family.panels

	for i = 1, #panels do
		if X.on_top_of(panels[i], rect) then
			return true
		end
	end

	return false
end

function X.line_up(plan, family, rects)
	local top, prev = rects[family.player_4], rects[family.player_3]
	local first = rects[family.player_2] or prev
	local dx, dy = top[1] - prev[1], top[2] - prev[2]
	local width, height = top[3] - top[1], top[4] - top[2]
	local rows = {}

	family.rows = rows
	family.width, family.height = width, height
	family.apart_x, family.apart_y = width, height
	family.left = top[1] - family.player_4.offset[1]
	family.top = top[2] - family.player_4.offset[2]
	family.middle = not X.sits_on(family, plan.middle) and plan.middle or nil

	if dx == 0 and dy == 0 then
		return
	end

	local side_x, side_y = 0, 0

	if math.abs(dx) > math.abs(dy) then
		family.apart_x = math.min(width, math.abs(dx))
		side_y = math.max(math.abs(dx) - width, 0) + height
		side_y = first[2] + height * 0.5 < 0 and -side_y or side_y
	else
		family.apart_y = math.min(height, math.abs(dy))
		side_x = math.max(math.abs(dy) - height, 0) + width
		side_x = first[1] + width * 0.5 < 0 and -side_x or side_x
	end

	rows[1] = X.add_spots(plan, family, {}, top[1] + dx, top[2] + dy, dx, dy)
	rows[2] = X.add_spots(plan, family, {}, first[1] - dx, first[2] - dy, -dx, -dy)

	for lane = 1, X.EXTRA_LANES do
		for side = lane, -lane, -2 * lane do
			local x, y = first[1] + side_x * side, first[2] + side_y * side
			local row = X.add_spots(plan, family, {}, x, y, dx, dy)

			rows[#rows + 1] = X.add_spots(plan, family, row, x - dx, y - dy, -dx, -dy)
		end
	end
end

function X.add_spots(plan, family, row, x, y, dx, dy)
	local screen, middle = plan.screen, family.middle
	local spot = { x, y, x + family.width, y + family.height }

	while spot[1] >= screen[1] and spot[2] >= screen[2] and spot[3] <= screen[3] and spot[4] <= screen[4] do
		if not middle or not X.overlap(spot, middle) then
			row[#row + 1] = spot
		elseif math.abs(dx) > math.abs(dy) then
			break
		end

		spot = { spot[1] + dx, spot[2] + dy, spot[3] + dx, spot[4] + dy }
	end

	return row
end

function X.spot_free(family, taken, spot)
	for i = 1, #taken do
		local other = taken[i]
		local rect = other.rect

		if other.family == family then
			if math.abs(spot[1] - rect[1]) < family.apart_x - 1 and math.abs(spot[2] - rect[2]) < family.apart_y - 1 then
				return false
			end
		elseif X.overlap(spot, rect) and not X.sits_on(family, rect) then
			return false
		end
	end

	return true
end

function X.extra_spot(plan, view, family, k)
	local spots = view.spots[family]

	if not spots then
		spots = { row = 1, tried = 0 }
		view.spots[family] = spots
	end

	if spots[k] == nil then
		spots[k] = k == 1 and view == plan.free and family.twin or X.next_spot(family, view.taken, spots)

		if spots[k] then
			view.taken[#view.taken + 1] = { family = family, rect = spots[k] }
		end
	end

	return spots[k]
end

function X.next_spot(family, taken, spots)
	local rows = family.rows

	while spots.row <= #rows do
		spots.tried = spots.tried + 1

		local spot = rows[spots.row][spots.tried]

		if spot and X.spot_free(family, taken, spot) then
			return spot
		end

		if not spot or spots.row <= 2 then
			spots.row, spots.tried = spots.row + 1, 0
		end
	end

	return false
end

function X.extra_block(hs, template, k)
	local Block = hs.hud_studio_block
	local data = {
		name = template.name .. "_replays_extra_" .. k,
		label = template.label,
		offset = { 0, 0 },
		nodes = table.clone(template.nodes),
	}
	local keys = Block.DATA_KEYS

	for i = 1, #keys do
		local value = template[keys[i]]

		data[keys[i]] = type(value) == "table" and table.clone(value) or value
	end

	hs.hud_studio_rebind.run(data, "player_4", "player_2", true)

	local block = Block.new(data)

	local own = X.own_source(hs)

	for i = 1, #X.CANVAS_READS do
		X.read_as_extra(block, X.CANVAS_READS[i], hs, own, k)
	end

	return block
end

X.PLAYER_SOURCES = "hud_studio/scripts/mods/hud_studio/sources/players"

function X.own_source(hs)
	local registry = hs.hud_studio_source_registry
	local register, players, units = registry.register, hs.hud_studio_players, hs.hud_studio_player_units
	local own = {}

	registry.register = function(source)
		if source.id == "player_2" then
			own.source = source
		end
	end

	hs:io_dofile(X.PLAYER_SOURCES)

	registry.register = register
	own.players, own.units = hs.hud_studio_players, hs.hud_studio_player_units
	hs.hud_studio_players, hs.hud_studio_player_units = players, units

	return own
end

function X.swap_source(hs, own)
	local sources = hs.hud_studio_source_registry.all()

	sources.player_2, own.source = own.source, sources.player_2
	hs.hud_studio_players, own.players = own.players, hs.hud_studio_players
	hs.hud_studio_player_units, own.units = own.units, hs.hud_studio_player_units
end

function X.read_as_extra(block, name, hs, own, k)
	local registry, context = hs.hud_studio_source_registry, hs.hud_studio_context
	local method = block[name]

	block[name] = function(self, ...)
		X.extra_depth = X.extra_depth + 1

		if X.extra_depth > 1 then
			return X.extra_done(nil, nil, nil, nil, method(self, ...))
		end

		local ctx = context.current()
		local real = ctx.frame_id

		X.squad_mode = k
		X.swap_source(hs, own)
		registry.begin_frame(-(real or 0) * X.EXTRA_FRAMES - k, ctx)

		return X.extra_done(hs, own, ctx, real, method(self, ...))
	end
end

function X.extra_done(hs, own, ctx, real, ...)
	X.extra_depth = X.extra_depth - 1

	if hs then
		X.squad_mode = 0
		X.swap_source(hs, own)
		hs.hud_studio_source_registry.begin_frame(real, ctx)
	end

	return ...
end

function X.squad_joined_peers(real)
	X.squad_players()

	local out = X.squad_peer_table

	table.clear(out)

	for peer, value in pairs(real) do
		out[peer] = value
	end

	for peer in pairs(X.squad_peers) do
		out[peer] = true
	end

	return out
end

function X.install_squad()
	local play = mod.rec.playback

	play.replay_hook(CLASS.PlayerManager, "players", function(func, self, ...)
		if X.squad_on() then
			return X.squad_players()
		end

		return func(self, ...)
	end)
	play.replay_hook(CLASS.PlayerManager, "local_player", function(func, self, ...)
		if X.squad_on() and X.free_cam() and not X.tagging then
			return nil
		end

		return func(self, ...)
	end)
	play.replay_hook(CLASS.PlayerManager, "local_player_safe", function(func, self, ...)
		if X.squad_on() and X.free_cam() and not X.tagging then
			return nil
		end

		return func(self, ...)
	end)
	play.replay_hook(CLASS.PlayerManager, "human_players", function(func, self, ...)
		if X.squad_on() then
			X.squad_players()

			return X.squad_humans
		end

		return func(self, ...)
	end)
	play.replay_hook(CLASS.PlayerManager, "bot_players", function(func, self, ...)
		if X.squad_on() then
			X.squad_players()

			return X.squad_bots
		end

		return func(self, ...)
	end)
	play.replay_hook(CLASS.GameSessionManager, "joined_peers", function(func, self, ...)
		if X.squad_on() then
			return X.squad_joined_peers(func(self, ...))
		end

		return func(self, ...)
	end)
	play.replay_hook(CLASS.PartyImmateriumManager, "other_members", function(func, self, ...)
		if X.squad_on() then
			X.squad_players()

			return X.squad_members
		end

		return func(self, ...)
	end)
end

function X.impersonate_viewer(play)
	local entry = play.local_roster_entry and play.local_roster_entry()
	local player = Managers.player and Managers.player:local_player_safe(1)

	if type(player) ~= "table" or not entry or not entry.slot then
		return false
	end

	X.install_viewer_slot(player)

	player.replays_identity = entry
	X.viewer_player = player

	local H = mod.rec.hudlink

	X.focus_on = H and not H.spectating and H.focus_identity(player) ~= nil or false

	if X.focus_on then
		X.install_viewer_focus(player, H.identity)
	end

	return true
end

function X.impersonate()
	local SP = mod.rec.spectate
	local play = mod.rec.playback

	if not SP or not SP.bots or not play or not play.recorded_identity then
		return 0
	end

	X.impersonate_viewer(play)

	local count = 0

	for eid, bot in pairs(SP.bots) do
		local player = bot.player
		local identity = type(player) == "table" and play.recorded_identity(eid)

		if identity then
			X.install_identity(player)

			player.replays_identity = identity

			if X.remote_saved[player] == nil then
				X.remote_saved[player] = rawget(player, "remote") == true
			end

			player.remote = true
			count = count + 1
		end
	end

	return count
end

function X.unimpersonate()
	X.focus_on = false

	for player, remote in pairs(X.remote_saved) do
		player.remote = remote
		X.remote_saved[player] = nil
	end
end

function X.team_revision()
	local H = mod.rec.hudlink

	return H and H.team_revision or 0
end

function X.enter(new_frame)
	X.depth = X.depth + 1

	if X.depth > 1 or not X.playing() then
		return false
	end

	if new_frame then
		X.frame = X.frame + 1
	end

	X.in_ui = true

	X.impersonate()

	local revision = X.team_revision()

	if X.built_frame ~= X.frame or X.built_revision ~= revision then
		X.built_frame = X.frame
		X.built_revision = revision

		X.build_routes()
		X.build_overlays()
	end

	X.swap_lookups()
	X.overlay_entities()
	X.mark_bodies()

	return true
end

function X.leave()
	X.depth = math.max(X.depth - 1, 0)

	if X.depth > 0 then
		return
	end

	X.unmark_bodies()
	X.drop_overlay()
	X.restore_lookups()

	if X.in_ui then
		X.in_ui = false

		X.unimpersonate()
	end
end

function X.as_game(fn, ...)
	if not X.in_ui then
		return fn(...)
	end

	X.in_ui = false
	X.bypass = X.bypass + 1

	X.unimpersonate()

	return X.back_in_ui(X.lift_overlay(), fn(...))
end

function X.back_in_ui(lifted, ...)
	X.bypass = X.bypass - 1
	X.in_ui = true

	if lifted then
		X.overlay_entities()
	end

	X.impersonate()

	return ...
end

function X.left(...)
	X.leave()

	return ...
end

function X.run(new_frame, func, ...)
	X.enter(new_frame)

	return X.left(func(...))
end

function X.install()
	if X.installed then
		return
	end

	X.installed = true

	local play = mod.rec.playback

	play.replay_hook(CLASS.UIManager, "update", function(func, self, ...)
		return X.run(true, func, self, ...)
	end)
	play.replay_hook(CLASS.UIManager, "post_update", function(func, self, ...)
		return X.run(false, func, self, ...)
	end)
	play.replay_hook(CLASS.UIManager, "render", function(func, self, ...)
		return X.run(false, func, self, ...)
	end)
	play.replay_hook(CLASS.UIHud, "draw", function(func, self, ...)
		return X.hud(func, self, ...)
	end)
	play.replay_hook(CLASS.HudElementWorldMarkers, "_template_by_type", X.marker_template)

	X.install_squad()
end

function X.marker_template(func, self, marker_type, clone, ...)
	local template = func(self, marker_type, clone, ...)

	if clone and template and not X.game_marker_types()[marker_type] then
		X.mod_marker(template)
	end

	return template
end

function X.game_marker_types()
	local known = X.game_markers

	if known then
		return known
	end

	known = {}

	local paths = require("scripts/ui/hud/elements/world_markers/hud_element_world_markers_settings").marker_templates

	for i = 1, #paths do
		local path = paths[i]

		if string.find(path, "scripts/", 1, true) == 1 then
			known[require(path).name] = true
		end
	end

	X.game_markers = known

	return known
end

function X.mod_marker(template)
	local update = template.update_function

	if not update then
		return
	end

	template.update_function = function(parent, ui_renderer, widget, marker, ...)
		if not X.routes[marker.unit] then
			return update(parent, ui_renderer, widget, marker, ...)
		end

		X.mod_enter()

		return X.mod_done(update(parent, ui_renderer, widget, marker, ...))
	end
end

function X.watching_teammate()
	local SP = mod.rec.spectate

	return not X.free_cam() and SP ~= nil and SP.target_eid ~= nil and SP.bots[SP.target_eid] ~= nil
end

function X.recorder_is_teammate()
	return X.free_cam() or X.watching_teammate()
end

function X.recorder_squad_player()
	local H = mod.rec.hudlink

	for _, bridge in pairs(H.teammate_bridges()) do
		local r = bridge.holder.row

		if r and r.is_viewer then
			return bridge.player
		end
	end

	return nil
end

function X.add_teammate_tag(...)
	X.tagging = true
	X.mod_enter()
	Managers.event:trigger(...)
	X.mod_done()
	X.tagging = false
end

function X.patch_history(name)
	if X.patched[name] then
		return false
	end

	local other = get_mod(name)
	local history = other and rawget(other, "history")

	if type(history) ~= "table" or type(rawget(history, "begin")) ~= "function" then
		return false
	end

	X.patched[name] = true

	mod.rec.playback.replay_hook(history, "begin", function(func, self, ...)
		if X.replay_running() then
			self.active = nil

			return
		end

		return func(self, ...)
	end)

	return true
end

function X.audio_path_from_caller(path)
	if type(path) ~= "string" then
		return path
	end

	local normalized = path:gsub("\\", "/"):gsub("^/", "")

	if normalized:match("^%a:/") or normalized:sub(1, 5) == "mods/" then
		return path
	end

	local caller, through_replays = nil, false

	for level = 3, 40 do
		local info = debug.getinfo(level, "S")
		local name = info and info.source:gsub("\\", "/"):match("/mods/([^/]+)/scripts/")

		if not name then
			break
		end

		if name == "Replays" then
			through_replays = true
		elseif name ~= "dmf" and name ~= "SimpleAudio" then
			caller = name
		end
	end

	if not through_replays or not caller then
		return path
	end

	if normalized:sub(1, #caller + 1) == caller .. "/" then
		return "mods/" .. normalized
	end

	return "mods/" .. caller .. "/audio/" .. normalized
end

function X.patch_simple_audio()
	if X.patched.SimpleAudio then
		return false
	end

	local audio = get_mod("SimpleAudio")

	if not audio or type(rawget(audio, "play_file")) ~= "function" then
		return false
	end

	X.patched.SimpleAudio = true

	mod.rec.playback.replay_hook(audio, "play_file", function(func, path, ...)
		return func(X.audio_path_from_caller(path), ...)
	end)

	return true
end

function X.patch_identity_levels(name)
	if X.patched[name .. "|record"] then
		return false
	end

	local other = get_mod(name)
	local identity = other and rawget(other, "identity")

	if type(identity) ~= "table" or type(rawget(identity, "record")) ~= "function" then
		return false
	end

	X.patched[name .. "|record"] = true

	mod.rec.playback.replay_hook(identity, "record", function(func, self, ...)
		local record = func(self, ...)

		if type(record) == "table" and X.replay_running() then
			local level = mod.rec.playback.match_level(record.character_id, rawget(self, "xp_table"))

			if level then
				record.true_level = level
			end
		end

		return record
	end)

	return true
end

X.replay_options = {
	Realms = { enable_server = false },
	SoloPlay = { mission_seed = "" },
}

function X.patch_options(name)
	local other = get_mod(name)
	local key = name .. "|get"

	if not other or X.patched[key] then
		return false
	end

	X.patched[key] = true

	local answers = X.replay_options[name]

	mod.rec.playback.replay_hook(other, "get", function(func, self, setting_id, ...)
		if answers[setting_id] ~= nil and X.replay_running() then
			return answers[setting_id]
		end

		return func(self, setting_id, ...)
	end)

	return true
end

function X.patch_realms()
	if not X.patch_options("Realms") then
		return false
	end

	mod.rec.playback.replay_hook(get_mod("Realms"), "echo", function(func, ...)
		if X.replay_running() then
			return
		end

		return func(...)
	end)

	return true
end

function X.plain_text(text)
	return (string.gsub(text, "{#[^}]*}", ""))
end

function X.names_you(sender)
	local plain = X.plain_text(sender)
	local own = Managers.localization:localize("loc_chat_own_player", true, { channel_name = "\1" })
	local head, tail = string.match(own, "^(.*)\1(.*)$")

	return plain == "You" or string.sub(plain, 1, #head) == head and string.sub(plain, -#tail) == tail
end

function X.put_name(line, old, name)
	local from, to = string.find(line, old, 1, true)

	return from and string.sub(line, 1, from - 1) .. name .. string.sub(line, to + 1)
end

function X.chat_name(element, sender, who)
	if not who or not X.names_you(sender) then
		return sender
	end

	local account_id = who.account_id
	local name, color = who.name, string.match(sender, "^{#color%b()}")

	if account_id then
		local social = Managers.data_service.social
		local info = social:get_player_info_by_account_id(account_id)
		local find, kept = social.get_player_info_by_account_id, rawget(social, "get_player_info_by_account_id")
		local capitals = string.upper(account_id)
		local participant = { account_id = account_id, displayname = name }

		social.get_player_info_by_account_id = function(self, id)
			return id == capitals and info or find(self, id)
		end

		info.profile = who.profile and function()
			return who.profile
		end

		local shown = element:_participant_displayname(participant)

		if shown and X.names_you(shown) then
			color = color or string.match(shown, "^{#color%b()}")
			participant.account_id = capitals
			shown = element:_participant_displayname(participant)
		end

		social.get_player_info_by_account_id = kept
		info.profile = nil
		name = shown or name
	end

	return color and color .. X.plain_text(name) .. "{#reset()}" or name
end

function X.on_all_mods_loaded()
	X.patch_history("state_your_name")
	X.patch_identity_levels("state_your_name")
	X.patch_simple_audio()
	X.patch_realms()
	X.patch_options("SoloPlay")
end

return X

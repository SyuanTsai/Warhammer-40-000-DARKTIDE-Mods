-- AlwaysOutline 4.0.1 BETA: bounded native A preference with archive lifecycle parity.
return function(mod, custom_outlines, is_outline_enabled, prefer_native)
	local A_LAYER = "minion_outline"
	local B_LAYER = "minion_outline_reversed_depth"
	local A_LAYERS = { A_LAYER }
	local B_LAYERS = { B_LAYER }
	local MAX_ROOTS_PER_UPDATE = 64
	local MAX_TARGETS_PER_UPDATE = 64
	local MAX_SLOTS_PER_UPDATE = 64
	local MAX_SCALAR_WRITES_PER_UPDATE = 64
	local MAX_COLOR_WRITES_PER_UPDATE = 64
	local RESCAN_INTERVAL = 2.0
	local records = setmetatable({}, { __mode = "k" })
	local queue = setmetatable({}, { __mode = "v" })
	local queued = setmetatable({}, { __mode = "k" })
	local head, tail, queue_count = 1, 0, 0
	local current_system
	local enabled = true
	local clock = 0
	local logged = {}
	local log_count = 0
	local suppressed_log = false
	local policy = { records = records }
	prefer_native = prefer_native == true
	local unpack_values = unpack

	local function pack_values(...)
		return { n = select("#", ...), ... }
	end

	local function report_once(message)
		if logged[message] then return end
		if log_count >= 32 then
			if not suppressed_log then
				suppressed_log = true
				pcall(mod.info, mod, "AlwaysOutline B-depth: further status messages suppressed")
			end
			return
		end
		logged[message] = true
		log_count = log_count + 1
		pcall(mod.info, mod, "AlwaysOutline B-depth: " .. message)
	end

	local function enqueue(root)
		if not root or queued[root] then return end
		tail = tail + 1
		queue[tail] = root
		queue_count = queue_count + 1
		queued[root] = true
	end

	local function dequeue()
		if queue_count <= 0 then return nil end
		local root = queue[head]
		queue[head] = nil
		head = head + 1
		queue_count = queue_count - 1
		if root then queued[root] = nil end
		if queue_count == 0 then
			queue, queued = setmetatable({}, { __mode = "v" }), setmetatable({}, { __mode = "k" })
			head, tail = 1, 0
		end
		return root
	end

	local function target_alive(unit)
		if not unit then return false end
		if type(Unit) ~= "table" or type(Unit.alive) ~= "function" then return false end
		local ok, result = pcall(Unit.alive, unit)
		return ok and result == true
	end

	local function root_alive(unit)
		return HEALTH_ALIVE and HEALTH_ALIVE[unit] == true and target_alive(unit)
	end

	local function extension_for(system, root)
		if not system or not system._unit_extension_data then return nil end
		local ok, extension = pcall(function() return system._unit_extension_data[root] end)
		return ok and extension or nil
	end

	local function color_for(extension)
		local outlines = extension and extension.outlines
		local top = outlines and outlines[1]
		local settings = extension and extension.settings
		local setting = top and settings and settings[top.name]
		local color = setting and setting.color or top and top.color
		if type(color) ~= "table" then return nil end
		local r, g, b = tonumber(color[1]), tonumber(color[2]), tonumber(color[3])
		if not r or not g or not b then return nil end
		return r, g, b
	end

	local function owner_for(system, root)
		if not root_alive(root) then return nil end
		local extension = extension_for(system, root)
		local outlines = extension and extension.outlines
		if not outlines or #outlines ~= 1 then return nil end
		local top = outlines[1]
		if not top or not custom_outlines[top.name] then return nil end
		if type(is_outline_enabled) ~= "function" then return nil end
		local ok, is_enabled = pcall(is_outline_enabled, top.name)
		if not ok or is_enabled ~= true then return nil end
		local r, g, b = color_for(extension)
		return extension, top, r, g, b
	end

	local function native_visibility_allows(system, root, top)
		if not top then return false end
		local ok, should_show = pcall(function()
			if system and type(system._cinematic_active) == "function"
				and system:_cinematic_active() then
				return false
			end
			local visible = not top.visibility_check or top.visibility_check(root)
			if system and system._disabled then
				return top.override_global_visibility == true and visible == true
			end
			return visible == true
		end)
		return ok and should_show == true
	end

	local function has_foreign_outline(extension)
		if not extension then return false end
		local outlines = extension.outlines
		if type(outlines) ~= "table" then return true end
		for _, outline in ipairs(outlines) do
			if not outline or not custom_outlines[outline.name] then return true end
		end
		return false
	end

	local function has_visible_layer(extension, layer)
		local visible = extension and extension.visible_material_layers
		if type(visible) ~= "table" then return false end
		for index = 1, #visible do
			if visible[index] == layer then return true end
		end
		return false
	end

	local function has_visible_outline(extension)
		return has_visible_layer(extension, A_LAYER) or has_visible_layer(extension, B_LAYER)
	end

	local function has_owned_values(record)
		for _, flags in pairs(record.targets) do
			if flags.scalar == true or flags.scalar_dirty ~= nil or flags.color_dirty then
				return true
			end
		end
		return record.layer_cleanup_pending ~= nil
	end

	local function set_scalar(target, value)
		if type(Unit.set_scalar_for_material) ~= "function" then
			return false, "B scalar setter unavailable"
		end
		local ok, result = pcall(Unit.set_scalar_for_material, target, B_LAYER, "holo_culling", value)
		if not ok or result == false then return false, ok and "B scalar setter returned false" or tostring(result) end
		return true
	end

	local function set_color(target, r, g, b)
		if type(Unit.set_vector3_for_material) ~= "function" then
			return false, "B RGB setter unavailable"
		end
		local ok, result = pcall(function()
			local color = Vector3(r, g, b)
			return Unit.set_vector3_for_material(target, B_LAYER, "holo_color", color)
		end)
		if not ok or result == false then return false, ok and "B RGB setter returned false" or tostring(result) end
		return true
	end

	local function set_native_color(target, r, g, b)
		if type(Unit.set_vector3_for_material) ~= "function" then
			return false, "A RGB setter unavailable"
		end
		local ok, result = pcall(function()
			local color = Vector3(r, g, b)
			return Unit.set_vector3_for_material(target, A_LAYER, "outline_color", color)
		end)
		if not ok or result == false then
			return false, ok and "A RGB setter returned false" or tostring(result)
		end
		return true
	end

	local function flags_for(record, target)
		local flags = record.targets[target]
		if not flags then
			flags = { scalar = nil, color = nil, native_color = nil }
			record.targets[target] = flags
			record.target_order_count = record.target_order_count + 1
			record.target_order[record.target_order_count] = target
		end
		return flags
	end

	local function same_color(color, r, g, b)
		return color and color[1] == r and color[2] == g and color[3] == b
	end

	local function write_scalar(target, flags, enabled_value, budget, record)
		if enabled_value then
			if flags.scalar == true and flags.scalar_dirty == nil then return true end
		elseif flags.scalar ~= true and flags.scalar_dirty == nil then
			return true
		end
		if budget and budget.scalar_writes >= MAX_SCALAR_WRITES_PER_UPDATE then return false end
		if budget then budget.scalar_writes = budget.scalar_writes + 1 end
		local value = enabled_value and -1 or 0
		local ok, err = set_scalar(target, value)
		if ok then
			flags.scalar, flags.scalar_dirty = enabled_value, nil
		else
			flags.scalar_dirty = enabled_value
			if record then record.retry_requested = true end
			report_once(err)
		end
		return true
	end

	local function apply_target(record, target, generation, r, g, b, budget)
		if not target or not target_alive(target) then return true end
		local flags = flags_for(record, target)
		if flags.seen_generation ~= generation then
			flags.seen_generation = generation
			record.scan_order_count = record.scan_order_count + 1
			record.scan_order[record.scan_order_count] = target
		end
		local b_enabled = not record.lifecycle_neutral
			and (record.route ~= "a" or record.fallback_pending == true)
		if not write_scalar(target, flags, b_enabled, budget, record) then return false end
		if r and (flags.color_dirty or not same_color(flags.color, r, g, b)) then
			if budget.color_writes >= MAX_COLOR_WRITES_PER_UPDATE then return false end
			budget.color_writes = budget.color_writes + 1
			local ok, err = set_color(target, r, g, b)
			if ok then
				flags.color = { r, g, b }
				flags.color_dirty = nil
			else
				flags.color_dirty = true
				record.retry_requested = true
				report_once(err)
			end
		end
		if prefer_native and r and not record.native_failed
			and (flags.native_color_dirty or not same_color(flags.native_color, r, g, b)) then
			if budget.color_writes >= MAX_COLOR_WRITES_PER_UPDATE then return false end
			budget.color_writes = budget.color_writes + 1
			local ok, err = set_native_color(target, r, g, b)
			if ok then
				flags.native_color = { r, g, b }
				flags.native_color_dirty = nil
			else
				flags.native_color_dirty = true
				record.native_failed = true
				if record.route == "a" then record.fallback_pending = true end
				report_once(err)
			end
		elseif prefer_native and not r then
			record.native_failed = true
		end
		return true
	end

	local function clean_target(target, flags, r, g, b, budget, record)
		if not target or not target_alive(target) then return true end
		if flags.scalar == true or flags.scalar_dirty ~= nil then
			if budget and budget.scalar_writes >= MAX_SCALAR_WRITES_PER_UPDATE then return false end
			if budget then budget.scalar_writes = budget.scalar_writes + 1 end
			local ok, err = set_scalar(target, 0)
			if ok then flags.scalar, flags.scalar_dirty = false, nil else
				flags.scalar_dirty = false
				record.retry_requested = true
				report_once(err)
			end
		end
		if flags.color then
			if r and g and b then
				if budget and budget.color_writes >= MAX_COLOR_WRITES_PER_UPDATE then return false end
				if budget then budget.color_writes = budget.color_writes + 1 end
				local ok, err = set_color(target, r, g, b)
				if ok then flags.color, flags.color_dirty = nil, nil else
					flags.color_dirty = true
					if record then record.retry_requested = true end
					report_once(err)
				end
			else
				-- With no current outline owner, native cleanup hides B. Its original RGB is unknown.
				flags.color, flags.color_dirty = nil, nil
			end
		end
		-- A was preflighted only with the active custom owner's configured color.
		-- That color belongs to the native OutlineSystem; never guess an older value.
		flags.native_color, flags.native_color_dirty = nil, nil
		return flags.scalar ~= true and flags.scalar_dirty == nil and not flags.color and not flags.color_dirty
	end

	local function clear_record_cache(record)
		record.targets = setmetatable({}, { __mode = "k" })
		record.target_order = setmetatable({}, { __mode = "v" })
		record.target_order_count = 0
		record.scan, record.scan_order, record.prune_cursor = nil, nil, nil
		record.scanning, record.pruning = false, false
	end

	local function cleanup_record(root, record, color_extension, budget)
		-- A lifecycle hook may make one synchronous cleanup attempt. Once that attempt
		-- has failed, later hooks leave retries to the bounded update worker.
		if not budget and record.cleanup_pending then
			enqueue(root)
			return false
		end
		local r, g, b = color_for(color_extension)
		local pending = record.layer_cleanup_pending ~= nil
		if budget then
			local cursor = record.cleanup_cursor or 1
			local examined = 0
			while cursor <= record.target_order_count and examined < MAX_TARGETS_PER_UPDATE
				and budget.targets < MAX_TARGETS_PER_UPDATE do
				local target = record.target_order[cursor]
				local flags = target and record.targets[target]
				if flags and not clean_target(target, flags, r, g, b, budget, record) then
					pending = true
					break
				end
				if flags then record.targets[target] = nil end
				cursor, examined = cursor + 1, examined + 1
				budget.targets = budget.targets + 1
			end
			if cursor <= record.target_order_count then
				pending = true
				record.cleanup_cursor = cursor
			else
				record.cleanup_cursor = nil
			end
		else
			for target, flags in pairs(record.targets) do
				if not clean_target(target, flags, r, g, b, nil, record) then
					pending = true
				else
					record.targets[target] = nil
				end
			end
			if pending then record.cleanup_cursor = 1 else record.cleanup_cursor = nil end
		end
		if pending then
			record.cleanup_pending = true
			enqueue(root)
		else
			record.cleanup_pending = false
		end
		return not pending
	end

	local function new_record()
		return {
			targets = setmetatable({}, { __mode = "k" }),
			target_order = setmetatable({}, { __mode = "v" }),
			target_order_count = 0,
			route = "b",
			native_failed = false,
			next_rescan = 0,
			scan_generation = 0,
		}
	end

	local change_layers

	local function reset_scan(record)
		record.scan_generation = record.scan_generation + 1
		record.native_failed = false
		record.scan = { phase = "body", last_slot = nil, active_slot = nil,
			slot_stage = nil, attachment_index = 1 }
		record.scan_order = setmetatable({}, { __mode = "v" })
		record.scan_order_count = 0
		record.pruning = false
		record.scanning = true
	end

	local function reset_scan_preserving_native_failure(record)
		local native_failed = record.native_failed
		reset_scan(record)
		record.native_failed = native_failed
	end

	local function reset_scan_for_record(record)
		if record.lifecycle_hold then
			reset_scan_preserving_native_failure(record)
		else
			reset_scan(record)
		end
	end

	local function resume_lifecycle(root, record)
		record.lifecycle_hold = nil
		record.lifecycle_neutral = nil
		record.lifecycle_transition_pending = nil
		record.lifecycle_resume_pending = nil
		record.next_rescan = 0
		reset_scan_preserving_native_failure(record)
		enqueue(root)
	end

	local function hold_lifecycle(root, system, extension, top, record, show_b)
		record.lifecycle_hold = true
		record.lifecycle_neutral = true
		record.route = "b"
		record.fallback_pending = nil
		record.next_rescan = clock + RESCAN_INTERVAL
		if show_b then
			local ok, err = change_layers(system, root, extension, top, B_LAYERS, record)
			if ok then
				record.lifecycle_transition_pending = nil
			else
				record.lifecycle_transition_pending = true
				report_once(err or "B lifecycle layer transition failed")
			end
		else
			-- A native hide is already in progress. Change only the requested stack;
			-- the engine remains responsible for disabling its visible layer.
			top.material_layers = { B_LAYER }
			record.lifecycle_transition_pending = nil
		end
		cleanup_record(root, record, extension)
		enqueue(root)
	end

	local function begin_prune(record)
		record.scanning = false
		record.pruning = true
		record.prune_cursor = 1
	end

	local function get_visual(root, extension)
		if not extension or not extension.outline_config or not ScriptUnit
			or type(ScriptUnit.has_extension) ~= "function" then return nil end
		local ok, visual = pcall(ScriptUnit.has_extension, root, "visual_loadout_system")
		return ok and visual or nil
	end

	local function get_slots(visual)
		if not visual or type(visual.inventory_slots) ~= "function" then return nil end
		local ok, slots = pcall(visual.inventory_slots, visual)
		return ok and type(slots) == "table" and slots or nil
	end

	local function get_slot_targets(visual, slot_name, slot)
		local slot_unit, attachments
		if visual and type(visual.slot_unit) == "function" then
			local ok, unit, values = pcall(visual.slot_unit, visual, slot_name)
			if ok then slot_unit, attachments = unit, values end
		end
		return slot_unit or slot and slot.unit, type(attachments) == "table" and attachments or nil
	end

	local function layers_equal(top, expected)
		local layers = top and top.material_layers
		if type(layers) ~= "table" or #layers ~= #expected then return false end
		for index = 1, #expected do
			if layers[index] ~= expected[index] then return false end
		end
		return true
	end

	local function visible_layers_equal(extension, expected)
		local layers = extension and extension.visible_material_layers
		if type(layers) ~= "table" or #layers ~= #expected then return false end
		for index = 1, #expected do
			if layers[index] ~= expected[index] then return false end
		end
		return true
	end

	local function set_layer_enabled(root, layer, value)
		if type(Unit) ~= "table" or type(Unit.set_material_layer) ~= "function" then
			return false
		end
		local ok, result = pcall(Unit.set_material_layer, root, layer, value)
		return ok and result ~= false
	end

	change_layers = function(system, root, extension, top, expected, record)
		if layers_equal(top, expected) and visible_layers_equal(extension, expected) then return true end
		if not system or type(system._hide_outline) ~= "function"
			or type(system._show_outline) ~= "function" then
			return false, "native OutlineSystem visibility methods unavailable"
		end
		local old_layers = top.material_layers or B_LAYERS
		local new_layers = {}
		for index = 1, #expected do new_layers[index] = expected[index] end
		record.switching = true
		local ok, err = pcall(function()
			local hidden = system:_hide_outline(root, extension)
			if hidden == false then error("native outline hide returned false") end
			top.material_layers = new_layers
			local shown = system:_show_outline(root, extension)
			if shown == false then error("native outline show returned false") end
			if not visible_layers_equal(extension, expected) then
				error("native outline show did not apply requested layer")
			end
		end)
		if not ok then
			local disabled = set_layer_enabled(root, expected[1], false)
			pcall(function() system:_hide_outline(root, extension) end)
			top.material_layers = old_layers
			pcall(function() system:_show_outline(root, extension) end)
			if disabled then record.layer_cleanup_pending = nil
			else record.layer_cleanup_pending = expected[1] end
		end
		record.switching = nil
		return ok, ok and nil or tostring(err)
	end

	local function run_b_scalar_pass(root, record, budget, enabled_value)
		local cursor = record.transition_cursor or 1
		while cursor <= record.target_order_count and budget.targets < MAX_TARGETS_PER_UPDATE do
			local target = record.target_order[cursor]
			local flags = target and record.targets[target]
			if flags and target_alive(target) then
				if not write_scalar(target, flags, enabled_value, budget, record) then
					record.transition_cursor = cursor
					enqueue(root)
					return false
				end
				if flags.scalar_dirty == enabled_value then
					record.transition_cursor = cursor
					enqueue(root)
					return false
				end
				if enabled_value and record.desired_color then
					local color = record.desired_color
					if flags.color_dirty or not same_color(flags.color, color[1], color[2], color[3]) then
						if budget.color_writes >= MAX_COLOR_WRITES_PER_UPDATE then
							record.transition_cursor = cursor
							enqueue(root)
							return false
						end
						budget.color_writes = budget.color_writes + 1
						local ok, err = set_color(target, color[1], color[2], color[3])
						if ok then flags.color, flags.color_dirty = { color[1], color[2], color[3] }, nil
						else
							flags.color_dirty = true
							record.retry_requested = true
							report_once(err)
							record.transition_cursor = cursor
							enqueue(root)
							return false
						end
					end
				end
			end
			cursor = cursor + 1
			budget.targets = budget.targets + 1
		end
		if cursor <= record.target_order_count then
			record.transition_cursor = cursor
			enqueue(root)
			return false
		end
		record.transition_cursor = nil
		return true
	end

	local function advance_route(root, system, extension, top, record, budget)
		if record.lifecycle_hold then return end
		if record.fallback_pending then
			if not run_b_scalar_pass(root, record, budget, true) then return end
			local ok, err = change_layers(system, root, extension, top, B_LAYERS, record)
			if ok then
				record.route, record.fallback_pending = "b", nil
				record.native_failed, record.transition_cursor = true, nil
			else
				report_once(err or "B fallback layer transition failed")
				record.transition_cursor = nil
				enqueue(root)
			end
			return
		end

		if record.scanning or record.pruning or record.scan then return end

		if record.route == "b" and prefer_native and not record.native_failed then
			if not run_b_scalar_pass(root, record, budget, false) then return end
			local ok, err = change_layers(system, root, extension, top, A_LAYERS, record)
			if ok then
				record.route, record.transition_cursor = "a", nil
			else
				record.native_failed, record.fallback_pending = true, true
				report_once(err or "A promotion failed")
				enqueue(root)
			end
		end
	end

	local function process_root(root, system, budget)
		local record = records[root]
		if not record then return end
		local extension = extension_for(system, root)
		local owner, top, r, g, b = owner_for(system, root)
		if has_foreign_outline(extension) then
			-- Another outline now owns the visible layer stack. Its native show/hide
			-- path must decide A; discard only this mod's failed transition cleanup.
			record.layer_cleanup_pending = nil
		elseif record.layer_cleanup_pending then
			if not target_alive(root) or set_layer_enabled(root, record.layer_cleanup_pending, false) then
				record.layer_cleanup_pending = nil
			else
				enqueue(root)
				return
			end
		end
		if not enabled or not owner then
			cleanup_record(root, record, extension, budget)
			if not record.cleanup_pending and not record.layer_cleanup_pending then records[root] = nil end
			return
		end
		if record.cleanup_pending then
			if cleanup_record(root, record, extension, budget) then
				record.cleanup_pending = false
				clear_record_cache(record)
				if record.lifecycle_resume_pending then
					resume_lifecycle(root, record)
				elseif record.lifecycle_hold then
					record.next_rescan = clock + RESCAN_INTERVAL
				else
					reset_scan(record)
				end
			else return end
		end
		if record.lifecycle_transition_pending then
			if native_visibility_allows(system, root, top) then
				local ok, err = change_layers(system, root, extension, top, B_LAYERS, record)
				if not ok then
					report_once(err or "B lifecycle layer transition retry failed")
					enqueue(root)
					return
				end
			else
				top.material_layers = { B_LAYER }
				record.lifecycle_transition_pending = nil
			end
			record.route = "b"
			if not cleanup_record(root, record, extension, budget) then return end
		end
		if record.fallback_pending then
			advance_route(root, system, extension, top, record, budget)
			if record.fallback_pending then return end
		end
		if not has_visible_outline(extension) then
			if record.lifecycle_hold then
				if has_owned_values(record) then
					if cleanup_record(root, record, extension, budget) then
						clear_record_cache(record)
						record.scan, record.scan_order = nil, nil
						record.scanning, record.pruning = false, false
						record.next_rescan = clock + RESCAN_INTERVAL
					end
				elseif record.scanning or record.pruning or record.target_order_count > 0 then
					clear_record_cache(record)
					record.scan, record.scan_order = nil, nil
					record.scanning, record.pruning = false, false
					record.next_rescan = clock + RESCAN_INTERVAL
				end
				return
			end
			if has_owned_values(record) then
				if cleanup_record(root, record, extension, budget) then
					clear_record_cache(record)
					reset_scan(record)
				end
			elseif record.scanning or record.pruning or record.target_order_count > 0 then
				clear_record_cache(record)
				reset_scan(record)
			end
			enqueue(root)
			return
		end
		if record.retry_requested and not record.scanning and not record.pruning then
			local cursor = record.retry_cursor or 1
			local count = record.target_order_count or 0
			if cursor == 1 then record.retry_pass_dirty = false end
			local examined = 0
			while cursor <= count and examined < MAX_TARGETS_PER_UPDATE
				and budget.targets < MAX_TARGETS_PER_UPDATE do
				local target = record.target_order[cursor]
				cursor = cursor + 1
				examined = examined + 1
				budget.targets = budget.targets + 1
				local flags = target and record.targets[target]
				if flags and target_alive(target) then
					if flags.scalar_dirty and budget.scalar_writes < MAX_SCALAR_WRITES_PER_UPDATE then
						local wanted = flags.scalar_dirty
						write_scalar(target, flags, wanted, budget, record)
					end
				if flags.color_dirty then
					if r and budget.color_writes < MAX_COLOR_WRITES_PER_UPDATE then
						budget.color_writes = budget.color_writes + 1
						local ok, err = set_color(target, r, g, b)
						if ok then flags.color, flags.color_dirty = { r, g, b }, nil else
							record.retry_pass_dirty = true
							report_once(err)
						end
					elseif not r then
						flags.color, flags.color_dirty = nil, nil
					end
				end
				if flags.scalar_dirty or flags.color_dirty then record.retry_pass_dirty = true end
				elseif flags and (flags.scalar_dirty or flags.color_dirty) then
					-- A collected or dead render target cannot retain a retryable handle.
					record.targets[target] = nil
				end
			end
			record.retry_cursor = cursor
			if cursor > count then
				if record.retry_pass_dirty then
					record.retry_cursor, record.retry_pass_dirty = 1, nil
					enqueue(root)
				else
					record.retry_requested, record.retry_cursor, record.retry_pass_dirty = nil, nil, nil
				end
			else enqueue(root) end
			return
		end
		if not record.scanning and not record.pruning and clock >= record.next_rescan then
			if record.lifecycle_hold then
				reset_scan_preserving_native_failure(record)
			else
				reset_scan(record)
			end
		end
		if not record.scanning and not record.pruning then
			advance_route(root, system, extension, top, record, budget)
			return
		end
		local generation = record.scan_generation
		local scan = record.scan
		local visual = get_visual(root, extension)
		local slots = visual and get_slots(visual)
		local candidates = 0

		while record.scanning and candidates < MAX_TARGETS_PER_UPDATE
			and budget.targets < MAX_TARGETS_PER_UPDATE
			and budget.slots < MAX_SLOTS_PER_UPDATE do
			if scan.phase == "body" then
				candidates = candidates + 1
				budget.targets = budget.targets + 1
				if not apply_target(record, root, generation, r, g, b, budget) then
					candidates = candidates - 1
					budget.targets = budget.targets - 1
					break
				end
				scan.phase = "slots"
			elseif not slots or not visual then
				begin_prune(record)
				break
			else
				if not scan.active_slot then
					local ok, slot_name, slot = pcall(function()
						if scan.last_slot == nil then return next(slots) end
						return next(slots, scan.last_slot)
					end)
					if not ok then
						-- Inventory snapshots may be replaced between frames; restart from the fresh map.
						scan.last_slot, scan.slot_stage, scan.attachment_index = nil, nil, 1
						break
					end
					if slot_name == nil then
						begin_prune(record)
						break
					end
					budget.slots = budget.slots + 1
					if type(slot_name) ~= "string" and type(slot_name) ~= "number" then
						scan.last_slot = nil
						break
					end
					if slot and slot.use_outline then
						scan.active_slot = slot_name
						scan.slot_stage = "unit"
						scan.attachment_index = 1
					else
						scan.last_slot = slot_name
					end
				else
					local slot = slots[scan.active_slot]
					if not slot or not slot.use_outline then
						scan.last_slot, scan.active_slot, scan.slot_stage = scan.active_slot, nil, nil
					elseif scan.slot_stage == "unit" then
						local slot_unit = get_slot_targets(visual, scan.active_slot, slot)
						scan.slot_stage = "attachments"
						if slot_unit then
							candidates = candidates + 1
						budget.targets = budget.targets + 1
						if not apply_target(record, slot_unit, generation, r, g, b, budget) then
							candidates = candidates - 1
							budget.targets = budget.targets - 1
							break
						end
						end
					else
						local _, attachments = get_slot_targets(visual, scan.active_slot, slot)
						local attachment = attachments and attachments[scan.attachment_index]
						if attachment ~= nil then
							if candidates >= MAX_TARGETS_PER_UPDATE or budget.targets >= MAX_TARGETS_PER_UPDATE then break end
						candidates = candidates + 1
						budget.targets = budget.targets + 1
						scan.attachment_index = scan.attachment_index + 1
						if not apply_target(record, attachment, generation, r, g, b, budget) then
							scan.attachment_index = scan.attachment_index - 1
							candidates = candidates - 1
							budget.targets = budget.targets - 1
							break
						end
						else
						local done = scan.active_slot
						scan.last_slot, scan.active_slot, scan.slot_stage = done, nil, nil
					end
					end
				end
			end
		end

		if record.scanning then
			enqueue(root)
		elseif record.pruning then
			while record.prune_cursor <= record.target_order_count
				and budget.targets < MAX_TARGETS_PER_UPDATE do
				local target = record.target_order[record.prune_cursor]
				budget.targets = budget.targets + 1
				local flags = target and record.targets[target]
				if flags and flags.seen_generation ~= generation then
					if clean_target(target, flags, nil, nil, nil, budget, record) then
						record.targets[target] = nil
						record.prune_cursor = record.prune_cursor + 1
					else
						enqueue(root)
						break
					end
				else
					record.prune_cursor = record.prune_cursor + 1
				end
			end
			if record.prune_cursor > record.target_order_count then
				record.target_order, record.target_order_count = record.scan_order, record.scan_order_count
				record.scan_order, record.scan_order_count = nil, nil
				record.prune_cursor, record.pruning = nil, false
				record.scan, record.next_rescan = nil, clock + RESCAN_INTERVAL
				if record.retry_requested then
					enqueue(root)
				else
					advance_route(root, system, extension, top, record, budget)
				end
			else enqueue(root) end
		end
	end

	local function switch_system(system)
		if current_system == system then return end
		for root, record in pairs(records) do
			local extension = extension_for(current_system, root)
			if has_foreign_outline(extension) then record.layer_cleanup_pending = nil end
			cleanup_record(root, record, extension)
			if not record.cleanup_pending and not record.layer_cleanup_pending then records[root] = nil end
		end
		current_system = system
	end

	function policy:touch(system, root)
		if not system or not root then return end
		switch_system(system)
		local owner, top, r, g, b = owner_for(system, root)
		local record = records[root]
		if not owner or not enabled then
			if record then
				local extension = extension_for(system, root)
				if has_foreign_outline(extension) then record.layer_cleanup_pending = nil end
				cleanup_record(root, record, extension)
				if not record.cleanup_pending and not record.layer_cleanup_pending then records[root] = nil end
			end
			return
		end
		if not record then
			record = new_record()
			records[root] = record
		end
		local color_changed = record.desired_color
			and (record.desired_color[1] ~= r or record.desired_color[2] ~= g or record.desired_color[3] ~= b)
		record.desired_color = r and { r, g, b } or nil
		if color_changed then reset_scan_for_record(record) end
		if not record.scanning and not record.pruning and (record.next_rescan == 0 or clock >= record.next_rescan) then
			reset_scan_for_record(record)
		end
		enqueue(root)
	end

	function policy:invalidate(system, root)
		if not root then return end
		if system then switch_system(system) end
		local record = records[root]
		if record then
			local extension = extension_for(system or current_system, root)
			if has_foreign_outline(extension) then record.layer_cleanup_pending = nil end
			cleanup_record(root, record, extension)
			if not record.cleanup_pending and not record.layer_cleanup_pending then clear_record_cache(record) end
			record.next_rescan = 0
			if enabled then enqueue(root) end
		end
	end

	function policy:cleanup_unit(system, root, target)
		local record = root and records[root]
		local flags = record and target and record.targets[target]
		if flags then
			local extension = extension_for(system or current_system, root)
			local r, g, b = color_for(extension)
			if clean_target(target, flags, r, g, b, nil, record) then record.targets[target] = nil end
		end
	end

	function policy:cleanup_all()
		for root, record in pairs(records) do
			local extension = extension_for(current_system, root)
			if has_foreign_outline(extension) then record.layer_cleanup_pending = nil end
			cleanup_record(root, record, extension)
			if not record.cleanup_pending and not record.layer_cleanup_pending then records[root] = nil end
		end
	end

	function policy:update(dt, should_enable, system)
		clock = clock + math.max(0, tonumber(dt) or 0)
		if system then switch_system(system) end
		local was_enabled = enabled
		enabled = should_enable == true
		local budget = { roots = 0, targets = 0, slots = 0, scalar_writes = 0, color_writes = 0 }
		if not enabled and was_enabled then
			self:cleanup_all()
		end
		local attempts = queue_count
		while attempts > 0 and budget.roots < MAX_ROOTS_PER_UPDATE
			and budget.targets < MAX_TARGETS_PER_UPDATE do
			attempts = attempts - 1
			budget.roots = budget.roots + 1
			local root = dequeue()
			if root then
				process_root(root, current_system, budget)
			end
		end
	end

	function policy:on_context_destroyed(system)
		if system and system == current_system then
			self:cleanup_all()
			current_system = nil
		end
	end

	-- A native/co-owner transition is observed after OutlineSystem has copied its owner.
	mod:hook_safe("OutlineSystem", "add_outline", function(system, root)
		if current_system and current_system ~= system then switch_system(system) end
		local record = records[root]
		if record and not owner_for(system, root) then
			local extension = extension_for(system, root)
			if has_foreign_outline(extension) then record.layer_cleanup_pending = nil end
			cleanup_record(root, record, extension)
			if not record.cleanup_pending and not record.layer_cleanup_pending then records[root] = nil end
		else
			policy:touch(system, root)
		end
	end)
	mod:hook_safe("OutlineSystem", "remove_outline", function(system, root)
		policy:touch(system, root)
	end)
	mod:hook("OutlineSystem", "remove_all_outlines", function(func, system, root, ...)
		policy:cleanup_unit(system, root, root)
		policy:invalidate(system, root)
		return func(system, root, ...)
	end)
	mod:hook("OutlineSystem", "dropping_loadout_unit", function(func, system, root, loadout_unit, ...)
		policy:cleanup_unit(system, root, loadout_unit)
		policy:invalidate(system, root)
		return func(system, root, loadout_unit, ...)
	end)
	mod:hook("OutlineSystem", "on_remove_extension", function(func, system, root, ...)
		policy:invalidate(system, root)
		return func(system, root, ...)
	end)
	mod:hook("OutlineSystem", "destroy", function(func, system, ...)
		policy:on_context_destroyed(system)
		return func(system, ...)
	end)
	for _, method in ipairs({ "_drop_slot", "_attach_slot_to_gib", "_unequip_slot" }) do
		mod:hook("MinionVisualLoadoutExtension", method, function(func, visual, ...)
			policy:invalidate(current_system, visual and visual._unit)
			return func(visual, ...)
		end)
	end
	for _, method in ipairs({ "extensions_ready", "_create_slot_entry" }) do
		mod:hook_safe("MinionVisualLoadoutExtension", method, function(visual)
			policy:invalidate(current_system, visual and visual._unit)
		end)
	end
	mod:hook("OutlineSystem", "_hide_outline", function(func, system, root, ...)
		local record = records[root]
		if not record or record.switching or not enabled then
			return func(system, root, ...)
		end
		local extension = extension_for(system, root)
		local owner, top = owner_for(system, root)
		local prepared = owner and top and has_visible_outline(extension)
		if prepared then
			hold_lifecycle(root, system, extension, top, record, false)
			record.switching = true
		end
		local results = pack_values(pcall(func, system, root, ...))
		if prepared then record.switching = nil end
		if not results[1] then error(results[2]) end
		if prepared and record.lifecycle_hold then enqueue(root) end
		return unpack_values(results, 2, results.n)
	end)
	if type(Unit) == "table" and type(Unit.set_material_layer) == "function" then
		mod:hook(Unit, "set_material_layer", function(func, unit, layer, layer_enabled, ...)
			local record = records[unit]
			if not record or record.switching or not enabled
				or (layer ~= A_LAYER and layer ~= B_LAYER) then
				return func(unit, layer, layer_enabled, ...)
			end
			local system = current_system
			local extension = extension_for(system, unit)
			local owner, top = owner_for(system, unit)
			if not owner or not top then
				return func(unit, layer, layer_enabled, ...)
			end
			local selected_layer = record.route == "a" and A_LAYER or B_LAYER
			if layer_enabled == true and layer ~= selected_layer then
				return func(unit, layer, false, ...)
			end
			if layer_enabled == false and layer == A_LAYER and record.route == "a"
				and has_visible_layer(extension, A_LAYER) then
				local show_b = native_visibility_allows(system, unit, top)
				hold_lifecycle(unit, system, extension, top, record, show_b)
			end
			local resume_after_enable = layer_enabled == true and layer == B_LAYER
				and record.lifecycle_hold == true and layers_equal(top, B_LAYERS)
				and native_visibility_allows(system, unit, top)
			local results = pack_values(func(unit, layer, layer_enabled, ...))
			if resume_after_enable and results[1] ~= false then
				local still_owner, current_top = owner_for(system, unit)
				if still_owner and current_top == top and native_visibility_allows(system, unit, current_top) then
					if record.cleanup_pending then
						record.lifecycle_resume_pending = true
						enqueue(unit)
					else
						resume_lifecycle(unit, record)
					end
				end
			end
			return unpack_values(results, 1, results.n)
		end)
	end

	return policy
end

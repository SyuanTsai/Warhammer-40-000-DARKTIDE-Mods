local mod = get_mod("CompactTalentTree")

local VIEW = "scripts/ui/views/talent_builder_view/talent_builder_view"
local ROOT = "layout_background"
local GAP = 24
local ICON_GAP = 2 -- unzoomed node units
local MAX_ROW_CUT = 0.5 -- Keep at least half the height of each row interval.
local ROW_GAP, LINE_GAP = 5, 4 -- extra clearance in unzoomed tree units
local MAX_SCALE = 2 -- Upper limit for the texture, independent of wheel zoom.
local ZOOM_STEPS = 6 -- six notches from full view to 2x, independent of resolution
local ZOOM_SPEED = 25
-- Only widen the six column layouts. The Skitarii's radial layout and
-- the Sister's stained glass must keep their original node positions.
local COLUMN_LAYOUT = {
    veteran = true, zealot = true, ogryn = true,
    psyker = true, adamant = true, broker = true,
}
local fitted = setmetatable({}, { __mode = "k" })
local registered = {}

-- Approximate outer frame widths as fractions of the padded textures.
-- Reserve more space for the corners of hexagons and lobes of quatrefoils.
local FRAME_FRACTION = {
    default = 0.78, stat = 0.78, iconic = 0.78,
    keystone = 0.78, keystone_small = 0.78, keystone_modifier = 0.78,
    aura = 0.78, aura_modifier = 0.78,
    tactical = 0.78, tactical_modifier = 0.78,
    ability = 0.85, ability_modifier = 0.85, broker_stimm = 0.85,
    ability_choice = 0.90, ability_choice_modifier = 0.90,
}

-- Relative growth inside a tight pair, not a global multiplier. Frames include
-- different amounts of transparent padding. Selection never affects a tier.
local MAJOR, PASSIVE, MODIFIER = 1.10, 1, 0.82
-- Limit outliers in sparse branches. Visible radii in tree units, roughly
-- 120% and 80% of a fully enlarged passive. Gold arch icons are independent.
local ROLE_CAP = { [MAJOR] = 75, [MODIFIER] = 50 }
local ROLE = {
    ability = MAJOR, tactical = MAJOR, aura = MAJOR, keystone = MAJOR,
    ability_choice = MAJOR, broker_stimm = MAJOR,
    default = PASSIVE, stat = PASSIVE, iconic = PASSIVE,
    ability_modifier = MODIFIER, tactical_modifier = MODIFIER, aura_modifier = MODIFIER,
    ability_choice_modifier = MODIFIER, keystone_modifier = MODIFIER, keystone_small = MODIFIER,
}

-- Restore only our overrides. Shared node definitions are never changed.
local function restore_icons(state)
    if not state or not state.icons then
        return
    end
    for i = 1, #state.icons do
        local icon = state.icons[i]
        local widget = icon.widget
        if icon.size and widget.content and widget.content.size == icon.size then
            widget.content.size = nil
        end
        if icon.offset and widget.offset == icon.offset then
            widget.offset = icon.original_offset
        end
        local hit = icon.hotspot
        if hit and hit.size == icon.hit_size then
            hit.size = nil
        end
        if hit and hit.offset == icon.hit_offset then
            hit.offset = icon.original_hit_offset
        end
    end
    state.icons = nil
end

-- Click targets have no transparent margin. The visible frame can fit in
-- the same space at a larger texture scale.
local function footprint(icon, diagonal)
    return icon.square and icon.frame * diagonal or icon.frame
end

local function limit_icon(icon, space, diagonal)
    if not icon.fixed then
        icon.art = math.min(icon.art, space / footprint(icon, diagonal))
        icon.hit = math.min(icon.hit, space)
    end
end

-- On the second pass give unused space to the other end of the pair.
-- Use the first pass's limits so the result is independent of iteration
-- order. Neither node can lose space it needed for its original frame.
local function spare(icon, space, diagonal)
    local occupied = math.max(1, icon.first_art * footprint(icon, diagonal))
    return math.max(0, space - occupied) * icon.radius
end

-- Return the available distance and square-frame projection for either fit.
local function pair_room(a, b, use_axis)
    local dx, dy = math.abs(a.x - b.x), math.abs(a.y - b.y)
    local reach = (a.radius + b.radius) * MAX_SCALE * 1.42 + ICON_GAP
    if dx > reach or dy > reach then
        return
    end
    local distance = math.sqrt(dx * dx + dy * dy)
    local diagonal = math.max(1, (dx + dy) / math.max(distance, 1))
    if use_axis and a.square and b.square then
        -- Two axis-aligned squares can also be separated on their wider axis.
        local axis_room = math.max(1, math.max(dx, dy) - 2 * ICON_GAP)
        diagonal = math.min(diagonal, math.max(1, (distance - ICON_GAP) / axis_room))
    end
    local reserved = (a.fixed and a.radius or 0) + (b.fixed and b.radius or 0)
    return distance - ICON_GAP - reserved, diagonal, reserved
end

-- Each group has its own radius in visible frame units. Grow all free
-- groups together until one hits a limit. At that point only the affected
-- groups stop growing; their neighbours can still take any unused room.
local function fit_groups(groups, links)
    for step = 1, #groups do
        local first, second, scale = nil, nil, math.huge
        for i = 1, #groups do
            local g = groups[i]
            if not g.size and g.cap / g.weight < scale then
                first, second, scale = g, nil, g.cap / g.weight
            end
        end
        if not first then
            break
        end
        for i = 1, #links do
            local link = links[i]
            local a, b = link.a.cluster, link.b.cluster
            local room = link.room - link.da * (a.size or 0) - link.db * (b.size or 0)
            local rate = (a.size and 0 or link.da * a.weight) + (b.size and 0 or link.db * b.weight)
            if rate > 0 and room / rate < scale then
                scale = room / rate
                first, second = a, b
            end
        end
        if first and not first.size then
            first.size = scale * first.weight
        end
        if second and not second.size then
            second.size = scale * second.weight
        end
    end
end

local function fit_roles(icons, layout)
    local class = layout.archetype_name
    if not COLUMN_LAYOUT[class] and class ~= "dauntless" then
        return false
    end
    local groups, by_kind, links = {}, {}, {}
    local fixed = { size = 0 } -- pair_room already reserves the full radius.
    for i = 1, #icons do
        local a = icons[i]
        if a.fixed then
            a.cluster = fixed
        else
            local role = ROLE[a.kind]
            if not role then
                return false
            end
            -- All regular passives and stat nodes share one diameter.
            local key = role == PASSIVE and "default" or a.kind
            local g = by_kind[key]
            if not g then
                local arch = key == "ability_choice" or key == "ability_choice_modifier"
                g = { weight = role, cap = arch and math.huge or ROLE_CAP[role] or math.huge }
                groups[#groups + 1] = g
                by_kind[key] = g
            end
            a.cluster = g
            g.cap = math.min(g.cap, a.radius * a.frame * MAX_SCALE, a.edge * a.radius)
            a.hit = math.min(MAX_SCALE, a.edge)
        end
        for j = 1, i - 1 do
            local b = icons[j]
            if not (a.fixed and b.fixed) then
                local room, diag, reserved = pair_room(a, b, true)
                if room and room < (a.radius + b.radius - reserved) * MAX_SCALE * diag then
                    links[#links + 1] = {
                        a = a, b = b, room = room,
                        da = a.square and diag or 1, db = b.square and diag or 1,
                    }
                end
            end
        end
    end

    fit_groups(groups, links)
    for i = 1, #icons do
        local icon = icons[i]
        if not icon.fixed then
            icon.art = icon.cluster.size / (icon.frame * icon.radius)
            if icon.art < 1 then
                return false -- A new layout needs the original local fit.
            end
        end
    end
    -- Share the remaining gap in proportion to the actual frame sizes.
    -- The clickable circles have no texture padding or square corners.
    for i = 1, #links do
        local link = links[i]
        local a, b = link.a, link.b
        local ra, rb = a.cluster.size, b.cluster.size
        local share = link.room / (ra + rb)
        if not a.fixed then
            a.hit = math.min(a.hit, share * ra / a.radius)
        end
        if not b.fixed then
            b.hit = math.min(b.hit, share * rb / b.radius)
        end
    end
    return true
end

-- Keep the 1.2.0 local fit for Skitarii and unrecognised layouts.
local function limit_pair(a, b, redistribute)
    if a.fixed and b.fixed then
        return
    end
    local room, diagonal, reserved = pair_room(a, b, a.min_art and b.min_art)
    if not room then
        return
    end
    local space = room / (a.radius + b.radius - reserved)
    local transfer = 0
    if redistribute and not a.fixed and not b.fixed then
        transfer = spare(b, space, diagonal) - spare(a, space, diagonal)
    end
    if a.min_art and b.min_art then
        -- A wider row must not borrow room from a vertically adjacent
        -- icon. Limit the transfer to what the original frames allow.
        local need_a = math.max(a.min_hit, a.min_art * footprint(a, diagonal))
        local need_b = math.max(b.min_hit, b.min_art * footprint(b, diagonal))
        local low, high = (need_a - space) * a.radius, (space - need_b) * b.radius
        if low <= high then
            transfer = math.max(low, math.min(transfer, high))
        end
    end
    limit_icon(a, space + transfer / a.radius, diagonal)
    limit_icon(b, space - transfer / b.radius, diagonal)
end

-- Match like-sized nodes of the same kind across a row. The small choice
-- nodes form a single arc, not horizontal rows. Keep the Skitarii's radial
-- clusters independent: unrelated arms often share a Y coordinate there.
local function balance_icons(icons, layout)
    if layout.archetype_name == "cryptic" then
        return
    end
    local limits = {}
    for i = 1, #icons do
        local icon = icons[i]
        if not icon.fixed then
            local row = icon.kind == "ability_choice_modifier" and "arc" or math.floor(icon.y + 0.5)
            local group = icon.kind .. ":" .. icon.radius .. ":" .. row
            icon.group = group
            limits[group] = math.min(limits[group] or MAX_SCALE, icon.art)
        end
    end
    -- Only reduce the artwork, never expand past a node's own safe limit.
    -- Mouse targets keep their individual limits, including on the arc.
    for i = 1, #icons do
        local icon = icons[i]
        if icon.group then
            icon.art = limits[icon.group]
        end
    end
end

local function apply_icon(icon)
    if icon.fixed or icon.hit <= 0 then
        return
    end
    local widget = icon.widget
    local art = math.max(1, icon.art) * icon.radius
    local target = math.min(art, icon.hit * icon.radius)
    if art > icon.radius then
        local extra = art - icon.radius
        local offset = widget.offset
        icon.original_offset = offset
        icon.offset = { offset[1] - extra, offset[2] - extra, offset[3] }
        icon.size = { 2 * art, 2 * art }
        widget.offset = icon.offset
        widget.content.size = icon.size
    end
    -- Hotspots use the visual widget's top-left corner as their origin.
    -- Inset the mouse pass equally on both axes to preserve its centre.
    if target < art then
        local hit = widget.style.hotspot
        local inset = art - target
        icon.hotspot = hit
        icon.original_hit_offset = hit.offset
        icon.hit_offset = { inset, inset, hit.offset and hit.offset[3] or 0 }
        icon.hit_size = { 2 * target, 2 * target }
        hit.offset = icon.hit_offset
        hit.size = icon.hit_size
    end
end

local function size_icons(icons, layout)
    for pass = 1, 2 do
        for i = 1, #icons do
            local icon = icons[i]
            icon.first_art = icon.art
            icon.art, icon.hit = MAX_SCALE, MAX_SCALE
            limit_icon(icon, icon.edge, 1)
            for j = 1, i - 1 do
                limit_pair(icon, icons[j], pass == 2)
            end
        end
    end
    balance_icons(icons, layout)
end

local function fit_local(icons, state, h, cy, gutter)
    if state.moved then
        for i = 1, #icons do
            local icon = icons[i]
            local move = state.moved[icon.widget.scenegraph_id]
            icon.wide_x, icon.wide_edge = icon.x, icon.edge
            if move then
                local object = state.graph[icon.widget.scenegraph_id]
                icon.x = icon.x + move.original - object.position[1]
            end
            local original_edge = state.narrow_w / 2 - math.abs(icon.x - state.narrow_cx)
            icon.edge = (math.min(original_edge, h / 2 - math.abs(icon.y - cy)) + gutter) / icon.radius
        end
    end
    size_icons(icons, state.layout)
    if state.moved then
        -- Keep the compact result as the minimum budget for each pair.
        for i = 1, #icons do
            local icon = icons[i]
            if not icon.fixed then
                icon.min_art = math.max(1, icon.art)
                icon.min_hit = math.min(icon.min_art, icon.hit)
            end
            icon.x, icon.edge = icon.wide_x, icon.wide_edge
        end
        size_icons(icons, state.layout)
    end
end

local function prepare_icons(state, widgets, cx, cy, w, h, factor)
    -- Use at most half the existing gutter beyond the fitted tree. This
    -- preserves the tree's zoom, centre and tooltip column.
    local gutter = GAP * 0.5 / factor
    local icons = {}
    for i = 1, #widgets do
        local widget = widgets[i]
        local object = state.graph[widget.scenegraph_id]
        local content, offset = widget.content, widget.offset
        if not content or not content.node_data or not offset or not widget.style then
            return -- no overrides have been applied yet
        end
        local kind = content.node_data.type
        local frame = widget.style.icon
        local fixed_size = frame and frame.size
        local size = content.size or object.size
        local sw, sh = size[1] or object.size[1], size[2] or object.size[2]
        local x = object.position[1] + offset[1] + sw / 2
        local y = object.position[2] + offset[2] + sh / 2
        local radius = math.max(sw, sh, fixed_size and fixed_size[1] or 0, fixed_size and fixed_size[2] or 0) / 2
        local edge = math.min(w / 2 - math.abs(x - cx), h / 2 - math.abs(y - cy)) + gutter
        -- Skip fixed art and custom hit tests from other UI mods.
        local hit = widget.style.hotspot
        local fixed = kind == "start" or fixed_size or content.size or widget.scale or sw ~= sh
            or not hit or hit.size or hit.scale or hit.size_addition or hit.horizontal_alignment or hit.vertical_alignment
            or (hit.offset and (hit.offset[1] ~= 0 or hit.offset[2] ~= 0))
            or not content.hotspot or content.hotspot.hover_type ~= "circle"
        local icon = {
            widget = widget, kind = kind or "unknown", x = x, y = y, radius = radius, fixed = fixed,
            square = kind == "tactical" or kind == "tactical_modifier",
            frame = FRAME_FRACTION[kind] or 1,
            edge = edge / radius,
        }
        icons[i] = icon
    end
    local grouped = fit_roles(icons, state.layout)
    if not grouped then
        fit_local(icons, state, h, cy, gutter)
    end
    state.icons = icons
    return grouped
end

-- Read the live node rectangles, including the start and choice nodes. Layout
-- coordinates are local to the background, regardless of the current scroll.
local function measure(graph, widgets)
    local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
    for i = 1, #widgets do
        local id = widgets[i].scenegraph_id
        local object = id and rawget(graph, id)
        if not object or object.parent ~= ROOT or not object.size or not object.position then
            return
        end
        local x, y = object.position[1], object.position[2]
        local w, h = object.size[1], object.size[2]
        if not (x and y and w and h and w > 0 and h > 0) then
            return
        end
        left = math.min(left, x)
        top = math.min(top, y)
        right = math.max(right, x + w)
        bottom = math.max(bottom, y + h)
    end
    if right > left and bottom > top then
        return (left + right) / 2, (top + bottom) / 2, right - left, bottom - top
    end
end

-- Move the centres of live scenegraph nodes, not their textures. The game
-- uses these same centres for connectors, hover, and controller navigation.
-- 'room' excludes the side panels and is in unzoomed tree coordinates.
local function spread_columns(state, widgets, cx, w, h, room)
    if not COLUMN_LAYOUT[state.layout.archetype_name] then
        return
    end
    -- Aim for a width of about three quarters of the height. Spend only
    -- spare horizontal room: never zoom back out to accommodate the spread.
    local desired = math.max(1.20, math.min(1.35, 0.74 * h / w))
    local ratio = math.min(desired, room / w)
    if ratio <= 1.001 then
        return
    end
    local moved = {}
    for i = 1, #widgets do
        local id = widgets[i].scenegraph_id
        local object = state.graph[id]
        local position = object.position
        local x = position[1]
        local center = x + object.size[1] / 2
        local target = x + (center - cx) * (ratio - 1)
        if target ~= x then
            moved[id] = { position = position, original = x, target = target }
            position[1] = target
        end
    end
    state.narrow_cx, state.narrow_w = cx, w
    state.moved = moved
end

-- Work in the same visual units as fit_roles, allowing extra space for
-- the corners of square frames. A fixed start badge uses its full radius.
local function collect_rows(icons)
    local rows, by_y, by_id = {}, {}, {}
    for i = 1, #icons do
        local icon = icons[i]
        if icon.fixed and icon.kind ~= "start" then
            return -- Custom art or mouse targets: keep the original layout.
        end
        -- Nominally equal row centres can differ by a few ten-thousandths.
        local y = math.floor(icon.y + 0.5)
        if not by_y[y] then
            by_y[y] = { y = y, shift = 0, cut = MAX_ROW_CUT }
            rows[#rows + 1] = by_y[y]
        end
        icon.row = by_y[y]
        local node = icon.widget.content.node_data
        local offset = node.connector_offset
        icon.tx = icon.x + (offset and offset[1] or 0)
        icon.ty = icon.y + (offset and offset[2] or 0)
        by_id[node.widget_name or icon.widget.scenegraph_id] = icon
        icon.extent = icon.fixed and icon.radius or icon.cluster.size * (icon.square and math.sqrt(2) or 1)
    end
    table.sort(rows, function(a, b) return a.y < b.y end)
    for i = 1, #rows do
        rows[i].index = i
    end
    return rows, by_id
end

-- Limit every intervening gap, not just the gap between consecutive
-- rows: two nodes in a staggered branch may have other rows between them.
local function limit_span(rows, first, last, cut)
    if cut < MAX_ROW_CUT then
        for i = first + 1, last do
            rows[i].cut = math.min(rows[i].cut, cut)
        end
    end
end

local function limit_rows(rows, a, b)
    local dx = math.abs(a.x - b.x)
    local reach = a.extent + b.extent + ROW_GAP
    if dx >= reach or a.row == b.row then
        return
    end
    if a.y > b.y then
        a, b = b, a
    end
    local dy = b.y - a.y
    local remaining = math.sqrt(reach * reach - dx * dx)
    local cut = math.max(0, dy - remaining) / (b.row.y - a.row.y)
    limit_span(rows, a.row.index, b.row.index, cut)
end

-- A long diagonal can pass through a third talent even if the frames
-- never touch. At the third centre's X the line height is a blend of
-- its endpoints. Limit only the intervals that bring it closer. The
-- original slope gives a conservative margin as the line flattens.
local function protect_line(rows, icons, a, b)
    local dx, dy = b.tx - a.tx, b.ty - a.ty
    if math.abs(dx) < 1 then
        return
    end
    local slope_factor = math.sqrt(1 + (dy / dx) ^ 2)
    local top, bottom = math.min(a.ty, b.ty), math.max(a.ty, b.ty)
    for i = 1, #icons do
        local c = icons[i]
        local t = (c.x - a.tx) / dx
        local pad = c.extent + LINE_GAP
        local range = pad / (1 - MAX_ROW_CUT)
        if t > 0 and t < 1 and c.y >= top - range and c.y <= bottom + range then
            local offset = c.y - a.ty - t * dy
            local sign = offset > 0 and 1 or -1
            local da = math.max(0, sign * (c.row.y - a.row.y))
            local db = math.max(0, sign * (c.row.y - b.row.y))
            local span = (1 - t) * da + t * db
            if span > 0 then
                local cut = math.max(0, math.abs(offset) - pad * slope_factor) / span
                if sign > 0 then
                    limit_span(rows, math.min(a.row.index, b.row.index), c.row.index, cut)
                else
                    limit_span(rows, c.row.index, math.max(a.row.index, b.row.index), cut)
                end
            end
        end
    end
end

local function compact_rows(state, amount, budget)
    if budget <= 0 then
        return false
    end
    local icons = state.icons
    local rows, by_id = collect_rows(icons)
    if not rows then
        return false
    end
    for i = 1, #icons do
        local a = icons[i]
        for j = 1, i - 1 do
            limit_rows(rows, a, icons[j])
        end
        local children = a.widget.content.node_data.children
        for j = 1, children and #children or 0 do
            local b = by_id[children[j]]
            if b then
                protect_line(rows, icons, a, b)
            end
        end
    end
    for i = 2, #rows do
        local row, prev = rows[i], rows[i - 1]
        row.shift = prev.shift + (row.y - prev.y) * row.cut
    end
    local saving = rows[#rows].shift
    if saving < 0.01 then
        return false
    end
    -- Stop once screen width (including the tooltip) limits the zoom.
    local fraction = amount * math.min(1, budget / saving)
    state.rows = {}
    for i = 1, #icons do
        local icon = icons[i]
        local delta = icon.row.shift * fraction
        if delta > 0 then
            local id = icon.widget.scenegraph_id
            local pos = state.graph[id].position
            state.rows[id] = { position = pos, original = pos[2], target = pos[2] - delta }
            pos[2] = pos[2] - delta
        end
    end
    return true
end

-- A loadout change or a freshly populated render cache can reapply vanilla
-- coordinates. Use absolute targets so refreshing never compounds the spread.
local function reapply(moves, id, axis)
    local item = moves and moves[id]
    if item and item.position[axis] == item.original then
        item.position[axis] = item.target
    end
end

local function after_coordinates(view, settings, is_node)
    local state = fitted[view]
    if not is_node or not state or state.graph ~= view._ui_scenegraph
        or state.layout ~= view._active_layout then
        return
    end
    local id = settings.scenegraph_id or settings.widget_name
    reapply(state.moved, id, 1)
    reapply(state.rows, id, 2)
end

local function restore_axis(moves, axis)
    if moves then
        for _, item in pairs(moves) do
            if item.position[axis] == item.target then
                item.position[axis] = item.original
            end
        end
    end
end

local function restore_positions(state)
    if state then
        restore_axis(state.moved, 1)
        restore_axis(state.rows, 2)
        state.moved, state.rows = nil, nil
    end
end

-- Bounds are expressed in unzoomed UI units. Leave room for the loadout
-- buttons at the top, input legend below and the summary panel on the left.
local function viewport(view, width, height)
    local overlay = view._ui_overlay_scenegraph
    local canvas = rawget(overlay, "canvas")
    local banner = rawget(overlay, "info_banner")
    local tooltip = rawget(overlay, "tooltip")
    local surface = view._widgets_by_name.input_surface
    local hit = surface and surface.style and surface.style.hotspot
    local input_top = hit and hit.offset and hit.offset[2] or 100
    local input_delta = hit and hit.size_addition and hit.size_addition[2] or -160
    local left, right = GAP, width - GAP
    -- Keep the tree near the cross-screen centre even on ultrawide monitors.
    if canvas and canvas.world_position and canvas.size then
        right = math.min(right, canvas.world_position[1] + canvas.size[1] - GAP)
    end
    if banner and banner.world_position and banner.size then
        left = math.max(left, banner.world_position[1] + banner.size[1] + GAP)
    end
    local top = math.max(160, input_top + GAP)
    local bottom = math.min(height, height + input_top + input_delta) - 20
    local tip_width = tooltip and tooltip.size and tooltip.size[1] or 400
    return left, top, right, bottom, tip_width
end

local function set_camera(view, zoom, x, y, horizontal, vertical)
    -- Only the live tree uses this scale. The overlay (including the choice
    -- popup) stays at full size. Nodes, connectors and hit tests share a pass.
    view._current_zoom = zoom
    view._nodes_render_scale = Managers.ui:view_render_scale() * zoom
    view:_set_scenegraph_position(ROOT, x, y, nil, horizontal, vertical)
    view:_force_update_scenegraph()
end

-- Pan and wheel anchors use logical screen coordinates; the layout uses
-- unscaled tree units. Changing the camera never re-runs icon sizing.
local function limit(value, extent)
    return math.max(-extent, math.min(value, extent))
end

-- The overlay is a per-view copy. Keep the points / loadout banner above
-- the enlarged nodes, and release just our own layer override on reset.
local function reset_banner(cam)
    if cam and cam.banner then
        if cam.banner[3] == 45 then
            cam.banner[3] = cam.banner_z
        end
        cam.banner = nil
    end
end

local function move_camera(view, cam, z, dx, dy)
    -- At 1x the allowed translation is exactly zero. Even at a corner,
    -- the original tree rectangle always contains part of the enlarged tree.
    dx = limit(dx, cam.half_w * (z - 1))
    dy = limit(dy, cam.half_h * (z - 1))
    if cam.z == z and cam.dx == dx and cam.dy == dy then
        return
    end
    if z == 1 then
        reset_banner(cam)
    elseif cam.z == 1 then
        local banner = rawget(view._ui_overlay_scenegraph, "info_banner")
        local pos = banner and banner.position
        if pos and pos[3] and pos[3] < 45 then
            cam.banner, cam.banner_z = pos, pos[3]
            pos[3] = 45
        end
    end
    cam.z, cam.dx, cam.dy = z, dx, dy
    local factor = cam.factor * z
    set_camera(view, cam.fit_zoom * z,
        (cam.x + dx) / factor - cam.cx, (cam.y + dy) / factor - cam.cy, "left", "top")
end

local function restore(view)
    local state = fitted[view]
    fitted[view] = nil
    reset_banner(state and state.camera)
    if state and state.camera and state.camera.drag_x then
        view._input_handled_current_frame, view._dragging_background = nil, false
    end
    restore_icons(state)
    restore_positions(state)
    if not state or state.graph ~= view._ui_scenegraph or state.layout ~= view._active_layout then
        return
    end
    view._saved_scenegraph_settings[ROOT] = state.drag
    view._scroll_add = nil
    view._gamepad_cursor_previous_scroll_height = state.y
    set_camera(view, state.zoom, state.x, state.y, state.horizontal, state.vertical)
    view:_sync_scroll_background_to_layout()
end

local function fit(view)
    local res = RESOLUTION_LOOKUP
    local graph, layout = view._ui_scenegraph, view._active_layout
    local widgets = view._node_widgets
    local state = fitted[view]
    if not view._player_mode or not graph or not layout or not widgets or not view._ui_overlay_scenegraph
        or not res or not res.scale or res.scale <= 0 or res.width <= 0 or res.height <= 0 then
        return
    end
    -- Ignore density changes on layouts anchored to artwork, even when zoomed.
    local density = COLUMN_LAYOUT[layout.archetype_name]
        and math.max(0, math.min(100, tonumber(mod:get("tree_density")) or 0)) or 0
    if state and state.graph == graph and state.layout == layout
        and state.density == density
        and state.width == res.width and state.height == res.height and state.scale == res.scale
        and state.count == #widgets and state.first == widgets[1] then
        return state
    end

    reset_banner(state and state.camera)
    -- Always measure the original geometry after a resolution or UI change.
    restore_positions(state)
    local root = rawget(graph, ROOT)
    local cx, cy, w, h = measure(graph, widgets)
    if not root or not root.position or not cx or not view._saved_scenegraph_settings then
        restore(view)
        return
    end

    local width, height = res.width / res.scale, res.height / res.scale
    local left, top, right, bottom, tip_width = viewport(view, width, height)
    local scale = Managers.ui:view_render_scale() / res.scale
    if scale <= 0 or right <= left or bottom <= top then
        restore(view)
        return
    end

    restore_icons(state)
    if not state or state.graph ~= graph or state.layout ~= layout then
        state = {
            graph = graph, layout = layout, zoom = view._current_zoom,
            x = root.position[1], y = root.position[2],
            horizontal = root.horizontal_alignment, vertical = root.vertical_alignment,
            drag = view._saved_scenegraph_settings[ROOT],
        }
    end

    -- Never reduce the tree just to make space for the tooltip. Use excess
    -- width for a full-size tooltip column when one fits.
    local factor = math.min((right - left) / w, (bottom - top) / h, scale * state.zoom)
    if not (factor > 0) then
        restore(view)
        return
    end
    local has_column = right - left - w * factor >= tip_width + GAP
    local tree_right = has_column and (right - tip_width - GAP) or right
    if has_column then
        spread_columns(state, widgets, cx, w, h, (tree_right - left) / factor)
        if state.moved then
            cx, cy, w, h = measure(graph, widgets)
        end
    end
    local grouped = prepare_icons(state, widgets, cx, cy, w, h, factor)
    if density > 0 and grouped then
        local max_factor = math.min((tree_right - left) / w, scale * state.zoom)
        local budget = h - (bottom - top) / max_factor
        if compact_rows(state, density / 100, budget) then
            cx, cy, w, h = measure(graph, widgets)
            factor = math.min(max_factor, (bottom - top) / h)
            -- Refit mouse targets and screen gutters once, at the new
            -- centres. The first pass has not modified any widgets.
            prepare_icons(state, widgets, cx, cy, w, h, factor)
        end
    end
    local center = (left + tree_right) / 2
    state.tooltip_x = has_column and (center + w * factor / 2 + GAP) or nil
    state.width, state.height, state.scale = res.width, res.height, res.scale
    state.count, state.first, state.density = #widgets, widgets[1], density

    -- Never persist zoom/pan between views or after changing the density.
    state.camera = {
        cx = cx, cy = cy, x = center, y = (top + bottom) / 2,
        half_w = w * factor / 2 + GAP / 2, half_h = h * factor / 2 + GAP / 2,
        left = left - GAP, right = right + GAP, top = top - GAP, bottom = bottom + 20,
        factor = factor, fit_zoom = factor / scale, step = 0, target = 1,
        tip_width = tip_width,
    }
    fitted[view] = state
    view._saved_scenegraph_settings[ROOT] = nil
    view._scroll_add = nil
    view._gamepad_cursor_previous_scroll_height = 0
    move_camera(view, state.camera, 1, 0, 0)
    if state.icons then
        for i = 1, #state.icons do
            apply_icon(state.icons[i])
        end
    end
    return state
end

local function inside(cam, x, y)
    return x >= cam.left and x <= cam.right and y >= cam.top and y <= cam.bottom
end

-- The hover flag is from the last draw. Also check the position at press
-- time, so moving onto a node and clicking in a single frame is safe.
local function on_node(state, x, y)
    local cam = state.camera
    local f = cam.factor * cam.z
    local u = cam.cx + (x - cam.x - cam.dx) / f
    local v = cam.cy + (y - cam.y - cam.dy) / f
    for i = 1, #state.icons do
        local icon = state.icons[i]
        local dx, dy = u - icon.x, v - icon.y
        local r = icon.fixed and icon.radius or icon.radius * math.min(math.max(1, icon.art), icon.hit)
        if dx * dx + dy * dy <= r * r then
            return true
        end
    end
    return false
end

-- The game's scroll handler adds a frame-dependent inertial tail. Consume
-- the event just once, then ease towards a discrete, reversible notch.
local function scroll(func, view, amount, cursor)
    local state = fitted[view]
    if not state then
        return func(view, amount, cursor)
    end
    view._scroll_add = nil
    if not cursor or amount == 0 or not view._using_cursor_navigation then
        return
    end
    local cam = state.camera
    local x, y = cursor[1] / state.scale, cursor[2] / state.scale
    if cam.drag_x or view._setup_summery_grid_next_frame or not inside(cam, x, y) or not view:_allowed_node_input() then
        return
    end
    local step = math.max(0, math.min(ZOOM_STEPS, cam.step + (amount > 0 and 1 or -1)))
    if step ~= cam.step then
        cam.step, cam.target = step, 2 ^ (step / ZOOM_STEPS)
        cam.anchor_x, cam.anchor_y = x, y
    end
end

local function camera_input(view, input, dt)
    local state = fitted[view]
    if not state or state.graph ~= view._ui_scenegraph or state.layout ~= view._active_layout then
        return
    end
    local cam = state.camera
    if not view._using_cursor_navigation then
        cam.drag_x, cam.step, cam.target = nil, 0, 1
        move_camera(view, cam, 1, 0, 0)
        return
    end
    if not input or input:is_null_service() or view._input_blocked
        or view:_is_handling_popup_window() or view._setup_summery_grid_next_frame then
        cam.drag_x = nil
        return
    end
    if cam.z == 1 and cam.target == 1 then
        return
    end
    local pressed = input:get("left_pressed")
    -- If focus was lost during a drag, the release can happen outside the
    -- view. Do not pan to the next cursor position when input resumes.
    if cam.drag_x and not input:get("left_hold") and not input:get("left_released") then
        cam.drag_x = nil
    end
    if cam.drag_x or (pressed and cam.z > 1 and view:_allowed_node_input()) then
        local cursor = input:get("cursor")
        if not cursor then
            cam.drag_x = nil
            return
        end
        local x, y = cursor[1] / state.scale, cursor[2] / state.scale
        if not cam.drag_x and inside(cam, x, y) and not view._hovered_base_talent_widget
            and not view._hovered_node_widget and state.icons and not on_node(state, x, y) then
            cam.drag_x, cam.drag_y = x, y
        end
        if cam.drag_x then
            move_camera(view, cam, cam.z, cam.dx + x - cam.drag_x, cam.dy + y - cam.drag_y)
            cam.drag_x, cam.drag_y = x, y
            -- Suppress the layout's click on release even after crossing a node.
            view._input_handled_current_frame = true
            view._dragging_background = true
            view._can_draw_tooltip = false
            if input:get("left_released") or not (pressed or input:get("left_hold")) then
                cam.drag_x = nil
            end
            return
        end
    end
    if cam.z == cam.target or pressed or input:get("left_hold") or input:get("left_released")
        or input:get("right_pressed") then
        return
    end
    local z = cam.target + (cam.z - cam.target) * math.exp(-ZOOM_SPEED * dt)
    if math.abs(z - cam.target) < 0.0005 then
        z = cam.target
    end
    -- Keep the local point under the wheel cursor stationary, except when
    -- approaching a pan limit or returning to the exact fitted position.
    local delta = z / cam.z - 1
    move_camera(view, cam, z, cam.dx + (cam.x + cam.dx - cam.anchor_x) * delta,
        cam.dy + (cam.y + cam.dy - cam.anchor_y) * delta)
end

local function after_update(view)
    local state = fit(view)
    if not state or view:_is_handling_popup_window() then
        return
    end
    local widgets = view._widgets_by_name
    local node = view._selected_node and widgets[view._selected_node.widget_name]
        or view._can_draw_tooltip and view._hovered_node_widget
    local tip = widgets.tooltip
    if not node or not tip or not tip.offset then
        return
    end
    local cam = state.camera
    if cam.z == 1 then
        tip.offset[1] = state.tooltip_x or tip.offset[1]
        return
    end
    -- A magnified branch can occupy the normal tooltip column. Choose the
    -- side with space next to the actual frame, leaving native Y / size intact.
    local object = state.graph[node.scenegraph_id]
    local f = cam.factor * cam.z
    local x = (object.world_position[1] + object.size[1] / 2) * f
    local pad = (node.content.size or object.size)[1] * f / 2 + GAP
    if x + pad + cam.tip_width <= cam.right - GAP then
        tip.offset[1] = x + pad
    else
        tip.offset[1] = math.max(GAP, x - pad - cam.tip_width)
    end
end

local function reset_all()
    for view in pairs(fitted) do
        restore(view)
    end
end

mod.on_disabled = reset_all
mod.on_unload = reset_all

-- Apply before the first scroll event if switched on with Talents open.
mod.on_enabled = function(initial)
    if initial or not Managers.ui or not next(registered) then
        return
    end
    local view = Managers.ui:view_instance("talent_builder_view")
    if view and view._entered then
        fit(view)
    end
end

-- Limit all hooks to the class talent screen. Never change shared layout
-- files, the stimm lab, profile data, node choices or point requirements.
mod:hook_require(VIEW, function(class)
    if type(class) ~= "table" or registered[class] then
        return
    end
    local methods = {
        "on_enter", "on_exit", "update", "draw_layout", "_handle_input", "_allowed_node_input", "_is_handling_popup_window",
        "_can_drag_background", "_on_input_scroll_axis_changed",
        "_background_scrolled_amount", "_sync_scroll_background_to_layout", "_refresh_coordinates",
    }
    for i = 1, #methods do
        if type(class[methods[i]]) ~= "function" then
            mod:warning("Talent screen changed (%s missing); keeping the original layout.", methods[i])
            return
        end
    end

    registered[class] = true
    mod:hook_safe(class, "_refresh_coordinates", after_coordinates)
    mod:hook_safe(class, "on_enter", fit)
    mod:hook_safe(class, "_handle_input", camera_input)
    mod:hook_safe(class, "update", after_update)
    mod:hook_safe(class, "on_exit", function(view)
        reset_banner(fitted[view] and fitted[view].camera)
        restore_icons(fitted[view])
        restore_positions(fitted[view])
        fitted[view] = nil
    end)
    -- Only suppress input to the tree pass, never to the overlay itself.
    mod:hook(class, "draw_layout", function(func, view, dt, t, input, layer, ...)
        local state = fitted[view]
        if state and state.camera.z > 1 and view._using_cursor_navigation
            and input and not input:is_null_service() then
            local p = input:get("cursor")
            if p and not inside(state.camera, p[1] / state.scale, p[2] / state.scale) then
                input = input:null_service()
            end
        end
        return func(view, dt, t, input, layer, ...)
    end)
    mod:hook(class, "_can_drag_background", function(func, view, ...)
        if fitted[view] then
            return false
        end
        return func(view, ...)
    end)
    mod:hook(class, "_on_input_scroll_axis_changed", scroll)
    mod:hook(class, "_background_scrolled_amount", function(func, view, ...)
        if fitted[view] then
            return 0
        end
        return func(view, ...)
    end)
end)

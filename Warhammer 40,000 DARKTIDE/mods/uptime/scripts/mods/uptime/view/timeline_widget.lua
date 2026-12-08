-- File: uptime/scripts/mods/uptime/view/timeline_widget.lua
local mod = get_mod("uptime"); if not mod then return end
local UIWidget = mod:original_require("scripts/managers/ui/ui_widget")

local function get_widget(uptime_view, scene_graph_id, width, height, segments, mission_length, proc_times, widget_name)
    width = tonumber(width) or 0
    height = tonumber(height) or 0
    mission_length = tonumber(mission_length) or 0
    segments = segments or {}

    if proc_times then
        -- One marker per 2px bin: dense proc bursts do not create thousands
        -- of UI passes. The numeric total is not derived from these bins.
        local template = {{
            pass_type = "rect",
            style = { color = Color.black(255, true), size = { width, height }, offset = { 0, 0, 0 } },
        }}
        if mission_length > 0 and width > 0 then
            for i = 1, #segments do
                local segment = segments[i]
                local start = math.clamp(segment.start_time, 0, mission_length)
                local finish = math.clamp(segment.end_time, 0, mission_length)
                if finish > start then
                    template[#template + 1] = {
                        pass_type = "rect",
                        style = {
                            size = { (finish - start) / mission_length * width, height },
                            offset = { start / mission_length * width, 0, 1 },
                            color = { 125, 255, 83, 44 },
                        },
                    }
                end
            end
            local bins = {}
            local marker_width = 2
            for i = 1, #proc_times do
                local t = math.clamp(proc_times[i], 0, mission_length)
                local x = math.min(math.floor(t / mission_length * width / marker_width) * marker_width,
                    math.max(0, width - marker_width))
                if not bins[x] then
                    bins[x] = true
                    template[#template + 1] = {
                        pass_type = "rect",
                        style = {
                            size = { marker_width, height - 4 },
                            offset = { x, 2, 2 },
                            color = Color.terminal_text_header(255, true),
                        },
                    }
                end
            end
        end
        local widget_def = UIWidget.create_definition(template, scene_graph_id)
        return uptime_view:_create_widget(widget_name, widget_def)
    end

    -- Match the native ViewElementGrid divider material sizes and offsets.
    local divider_height = 36
    local timeline_x = 12
    local template = {
        {
            pass_type = "rect",
            style_id = "timeline_background",
            style = {
                color = Color.black(255, true),
                size = {
                    width,
                    height,
                },
                offset = {
                    timeline_x,
                    0,
                    6,
                },
            },
        },
    }

    if mission_length > 0 then
        for _, segment in pairs(segments) do
            local segment_start = tonumber(segment and segment.start_time) or 0
            local segment_end = tonumber(segment and segment.end_time) or segment_start

            -- Some files have combat segments past the mission end. Root cause unknown.
            local start = math.clamp(segment_start, 0, mission_length)
            local endtime = math.clamp(segment_end, 0, mission_length)
            local duration = math.max(endtime - start, 0)
            local segment_width = (duration / mission_length) * width
            local offset = (start / mission_length) * width

            if segment_width > 0 then
                template[#template + 1] = {
                    pass_type = "rect",
                    style = {
                        size = {
                            segment_width,
                            height,
                        },
                        offset = {
                            offset + timeline_x,
                            0,
                            7,
                        },
                        color = {
                            255,
                            255,
                            83,
                            44,
                        },
                    },
                }
            end
        end
    end

    -- The vanilla upper divider starts 13px above the background; the
    -- lower divider ends 16px below it. Keep the same material scaling.
    template[#template + 1] = {
        pass_type = "texture",
        style_id = "grid_divider_top",
        value = "content/ui/materials/dividers/horizontal_frame_big_upper",
        style = {
            size = { width, divider_height },
            offset = { timeline_x, -13, 8 },
            scale_to_material = true,
            color = Color.white(255, true),
        },
    }
    template[#template + 1] = {
        pass_type = "texture",
        style_id = "grid_divider_bottom",
        value = "content/ui/materials/dividers/horizontal_frame_big_lower",
        style = {
            size = { width, divider_height },
            offset = { timeline_x, height + 16 - divider_height, 8 },
            scale_to_material = true,
            color = Color.white(255, true),
        },
    }

    local widget_def = UIWidget.create_definition(template, scene_graph_id)
    local widget = uptime_view:_create_widget("mission_timeline", widget_def)

    return widget
end

return get_widget

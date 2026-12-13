-- Presentation only: native psyker_marked_target requests choose the target.
local M={rgb={180,100,255},color={180/255,100/255,1}}
local NAME="psyker_marked_target"
local purple={255,180,100,255}
local border={255,12,5,20}
local function entry(record)
    for _,outline in ipairs(record.extension and record.extension.outlines or {}) do
        if outline.name==NAME then return outline end
    end
end
function M.marked(record)
    return record and record.alive~=false and entry(record)~=nil
end
local function invalidate(record,outline)
    local extension=record.extension
    if extension and extension.outlines and extension.outlines[1]==outline
        and extension.visible_material_layers and record.system
        and Unit and Unit.alive(record.unit)
        and type(record.system._hide_outline)=="function" then
        record.system:_hide_outline(record.unit,extension)
    end
end
function M.restore(record)
    local state=record.destiny_style
    if not state then return end
    local outline=state.entry
    local owned_color=outline.color==M.color
    local owned_layers=outline.material_layers==state.layers
    if owned_color or owned_layers then invalidate(record,outline) end
    if owned_color then outline.color=state.original_color end
    if owned_layers then outline.material_layers=state.original_layers end
    record.destiny_style=nil
end
function M.update(record,enabled)
    local outline=enabled and entry(record)
    if not outline then M.restore(record);return false end
    local state=record.destiny_style
    if state and state.entry~=outline then M.restore(record);state=nil end
    if not state then
        -- Retain the native Psyker layer and add the colored layer already used
        -- successfully by Field Awareness. Native priority, visibility, stack
        -- count, ownership and target selection stay unchanged.
        local layers,has_color={},false
        for _,layer in ipairs(outline.material_layers or {}) do
            layers[#layers+1]=layer
            has_color=has_color or layer=="minion_outline"
        end
        if not has_color then layers[#layers+1]="minion_outline" end
        state={entry=outline,original_color=outline.color,original_layers=outline.material_layers,layers=layers}
        record.destiny_style=state
        invalidate(record,outline)
        outline.color,outline.material_layers=M.color,layers
    end
    return true
end
function M.draw(renderer,ui,x,y)
    -- Small fixed-pixel diamond with a dark edge. No textures or extra hooks.
    for row=-10,10 do
        local half=10-math.abs(row)
        renderer.draw_rect(ui,Vector3(x-half,y+row,28),Vector2(half*2+1,1),border)
    end
    for row=-7,7 do
        local half=7-math.abs(row)
        renderer.draw_rect(ui,Vector3(x-half,y+row,29),Vector2(half*2+1,1),purple)
    end
end
return M

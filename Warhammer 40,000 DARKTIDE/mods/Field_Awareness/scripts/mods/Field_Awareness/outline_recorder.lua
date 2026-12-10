local mod = get_mod("Field_Awareness")
local recorder = {}
local trash = {chaos_newly_infected=true, chaos_poxwalker=true, chaos_armored_infected=true,
    chaos_lesser_mutated_poxwalker=true, chaos_mutated_poxwalker=true, cultist_melee=true, renegade_melee=true}
local period, max_targets = 0.25, 10
local elapsed, session, seq, next_id, errors = 0, nil, 0, 0, 0
local scored = false
local ids = setmetatable({}, {__mode="k"})
local function log(s) mod:info("[HORDE_PIX] "..s) end
local function finish(interrupted)
    if session and not interrupted then log("PARTIAL "..seq) end
    session, seq, next_id, errors = nil, 0, 0, 0
    ids = setmetatable({}, {__mode="k"})
end
local recording = false
local function set_recording(value)
    if recording == value then return end
    recording = value
    if not value then finish(true) end
    log(value and "STATE ON" or "STATE OFF")
end

function recorder.refresh()
    set_recording(mod:is_enabled() and mod:get("horde_outline_recording_enabled") == true)
end

local function key(v) return tostring(v or "none"):gsub("[^%w_-]","_") end
-- Normalize using the optical centre, then check which way the game projects up.
local function projector(camera)
    local q = Camera.local_rotation(camera)
    local front = Camera.local_position(camera) + Quaternion.forward(q)*5
    local c = Camera.world_to_screen(camera,front)
    local u = Camera.world_to_screen(camera,front + Quaternion.up(q)*0.2)
    if not c or not u or c.x<=0 or c.y<=0 then return end
    local w,h,flip = 2*c.x,2*c.y,u.y>c.y
    return function(p)
        if not p or Camera.inside_frustum(camera,p)<=0 then return "-" end
        local xy=Camera.world_to_screen(camera,p)
        if not xy then return "-" end
        local x,y=xy.x/w,xy.y/h
        if flip then y=1-y end
        if x<0 or x>1 or y<0 or y>1 then return "-" end
        return string.format("%.4f:%.4f",x,y)
    end, w/h
end
local function point(unit,node)
    if Unit.has_node(unit,node) then return Unit.world_position(unit,Unit.node(unit,node)) end
end
local function sample(hud)
    local state=Managers.state
    local mission=state and state.mission and state.mission:mission()
    if not mission or scored then return end
    if mission.is_hub then finish(); return end
    if session~=mission then
        finish()
        session=mission
        log("BEGIN "..key(state.mission.mission_name and state.mission:mission_name() or mission.name or mission.mission_name))
    end
    local maps=state.extension and state.extension._extensions
    local player=Managers.player and Managers.player:local_player(1)
    local own=player and player.player_unit
    if not own or not Unit.alive(own) or not maps or not maps.MinionOutlineExtension then return end
    local health=ScriptUnit.has_extension(own,"health_system")
    if health and health.is_alive and not health:is_alive() then return end
    local camera=hud:_get_camera()
    if not camera then return end
    local project,aspect=projector(camera)
    if not project then return end
    local pos=Unit.world_position(own,1)
    local near,touch,nearby=0,0,{}
    for unit,ext in pairs(maps.MinionOutlineExtension) do
        local data=(maps.MinionUnitDataExtension or {})[unit]
        local breed=data and data:breed()
        if breed and trash[breed.name] and Unit.alive(unit) then
            local p=Unit.world_position(unit,1)
            local d=Vector3.distance_squared(pos,p)
            if d<=144 then
                local life=(maps.HealthExtension or {})[unit] or (maps.HuskHealthExtension or {})[unit]
                if life and life:is_alive() then
                    if d<=64 then near=near+1 end
                    if d<=9 then touch=touch+1 end
                    nearby[#nearby+1]={u=unit,ext=ext,b=breed.name,d=d,p=p}
                end
            end
        end
    end
    table.sort(nearby,function(a,b)return a.d<b.d end)
    local rows={}
    for _,r in ipairs(nearby) do
        local u=r.u
        local a=project(point(u,"j_head"))
        local b=project(point(u,"j_spine2"))
        local c=project(point(u,"j_leftfoot"))
        local d=project(point(u,"j_rightfoot"))
        if a~="-" or b~="-" or c~="-" or d~="-" then
            if not ids[u] then next_id=next_id+1; ids[u]=next_id end
            local top=r.ext.outlines and r.ext.outlines[1]
            local winner=top and top.name
            local setting=winner and r.ext.settings and r.ext.settings[winner]
            local rgb=setting and setting.color
            local color=type(rgb)=="table" and type(rgb[1])=="number" and type(rgb[2])=="number" and type(rgb[3])=="number"
                and string.format("%.4f:%.4f:%.4f",rgb[1],rgb[2],rgb[3]) or "-"
            local layers=table.concat(r.ext.visible_material_layers or {},"+")
            rows[#rows+1]=table.concat({ids[u],r.b,string.format("%.1f",math.sqrt(r.d)),key(winner),color,
                layers~="" and layers or "-",a,b,c,d},",")
            if #rows>=max_targets then break end
        end
    end
    -- Re-arm a helper started or restarted mid-mission using the current in-game setting.
    if seq % 16 == 0 then log("STATE ON") end
    seq=seq+1
    log(string.format("FRAME %d %d %d %.5f %s",seq,near,touch,aspect,table.concat(rows,";")))
end
function recorder.draw(hud,dt)
    if not recording then return end
    elapsed=elapsed+(dt or 0)
    if elapsed<period then return end
    elapsed=0
    local ok,err=pcall(sample,hud)
    if not ok then
        errors=errors+1
        if errors==1 or errors%120==0 then log("ERROR "..tostring(err):sub(1,220)) end
    end
end
recorder.on_game_state_changed=function(status,name)
    if status ~= "enter" then return end
    if name == "StateGameScore" and not scored then
        scored = true
        if recording then log("MATCH_END") end
        finish(true)
    elseif name == "GameplayStateRun" then
        finish()
        scored = false
    end
end
recorder.on_disabled=function() set_recording(false) end
recorder.on_unload=function()
    local was_recording = recording
    recording = false
    finish(true)
    if was_recording then log("STATE IDLE") end
end


return recorder

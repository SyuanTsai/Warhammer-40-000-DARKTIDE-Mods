-- Read-only range cue. Native flame rays start at first_person.position and use
-- the weapon extension's already-calculated size_of_flame_template().range.
-- No input hooks, extra raycasts, material writes or diagnostic recording.
local M={}
-- Native WeaponTweakTemplates.preparse_weapon_template rewrites these keys
-- to base_<profile> before the weapon is equipped. Accept the two exact native
-- profiles in both source and runtime form; do not guess from partial names.
local families={
 flamer_p1_m1=true,forcestaff_p2_m1=true,
 base_flamer_p1_m1=true,base_forcestaff_p2_m1=true,
}
local bosses={
 chaos_beast_of_nurgle=true,chaos_ogryn_houndmaster=true,chaos_plague_ogryn=true,
 chaos_spawn=true,cultist_captain=true,renegade_captain=true,
 renegade_twin_captain=true,renegade_twin_captain_two=true,
 chaos_daemonhost=true,chaos_mutator_daemonhost=true,
}
local function finite(n)return type(n)=="number" and n==n and math.abs(n)<10000000 end
local function weak_table()return setmetatable({},{__mode="k"})end
local function snapshot()
 local manager=Managers and Managers.player
 if not manager then return end
 local player=manager.local_player_safe and manager:local_player_safe(1) or manager:local_player(1)
 local unit=player and player.player_unit
 if not unit or not Unit.alive(unit) then return end
 local weapon=ScriptUnit.has_extension(unit,"weapon_system")
 local template=weapon and weapon:weapon_template()
 if not template or not families[template.size_of_flame_template] then return end
 local flame=weapon:size_of_flame_template()
 local range=flame and flame.range
 if not finite(range) or range<=0 or range>100 then return end
 local data=ScriptUnit.has_extension(unit,"unit_data_system")
 local first_person=data and data:read_component("first_person")
 local p=first_person and first_person.position
 if not p or not finite(p.x) or not finite(p.y) or not finite(p.z) then return end
 return unit,template,range,p.x,p.y,p.z
end
function M.new(mod)
 local self={states=weak_table()}
 function self:clear()
  self.states=weak_table()
  self.mode,self.unit,self.template,self.range=nil,nil,nil,nil
 end
 function self:begin_frame()
  local mode=mod:get("weakspot_flame_range_mode")
  if mode~="highlight" and mode~="hide" then
   if self.mode then self:clear() end
   return
  end
  -- Missing/stale extensions during loading or weapon swaps leave normal dots.
  local ok,unit,template,range,x,y,z=pcall(snapshot)
  if not ok or not range then
   if self.mode then self:clear() end
   return
  end
  if self.mode~=mode or self.unit~=unit or self.template~=template or self.range~=range then
   self.states=weak_table()
  end
  self.mode,self.unit,self.template,self.range=mode,unit,template,range
  self.x,self.y,self.z=x,y,z
 end
 function self:marker(record,head,boss_style)
  if not self.range or boss_style~=nil or record.boss or record.monstrosity or bosses[record.breed] then return true,nil end
  if not head or not finite(head.x) or not finite(head.y) or not finite(head.z) then return true,nil end
  local dx,dy,dz=head.x-self.x,head.y-self.y,head.z-self.z
  -- Exit at actual reach; re-enter 15cm inside it to prevent edge flicker.
  -- Never label a point beyond the weapon's maximum reach as in range.
  local limit=self.states[record]==false and math.max(0,self.range-.15) or self.range
  local inside=dx*dx+dy*dy+dz*dz<=limit*limit
  self.states[record]=inside
  if self.mode=="hide" then return inside,nil end
  return true,inside
 end
 return self
end
return M

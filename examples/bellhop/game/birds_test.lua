-- Search for a short route to each bird from a nearby ordinary walking surface.
local G=require("play")
local routes=require("routes")
local function try(i,id,dist,launch,night,hold)
 local w=G.new(i,false,1)
 local o=w.records[id]
 local start=o.x-dist
 local base
 for _,p in ipairs(w.pl) do
  if p.kind=="land" and p.x<start and p.x+p.w>start and p.y==180 then base=p end
 end
 if not base then return false end
 w.x=start;w.ground=base;w.cam=w.x-140;w.night=night
 for j=1,340 do
  local d=o.x-w.x
  local c={dir=d>9 and 1 or d< -11 and -1 or 0,held=hold}
  c.jump=w.ground and (d<=launch or w.ground.kind~="land")
  if w.vy>0 and d<50 and math.abs(w.y-10-o.y)<14 and d>16 then c.ring=true end
  G.step(w,1/120,c,j/120*routes[i][5]/60)
  if o.got then return true end
  if w.recover>0 then return false end
 end
end
return function()
 local total=0
 for i=1,6 do
  for id=1,3 do
   local ok
   for _,night in ipairs({false,true}) do
    for _,dist in ipairs({112,148,184,89,166,121,193,208,135,82,163,178}) do
     for _,t in ipairs({80,151,100,60,200,119,91,128,178}) do
      ok=try(i,id,dist,t,night,true)
      if ok then break end
     end
     if ok then break end
    end
    if ok then break end
   end
   if ok then total=total+1 else print("No direct approach",i,id) end
  end
 end
 print("Direct bird approaches",total)
 return total
end

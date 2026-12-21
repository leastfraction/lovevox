-- Title demo. Only reads world state, feeds the same input struct as a keyboard.
local function pilot(w)
 if w.won then return {} end
 local c={dir=1,held=true}
 local function jump() if w.ground and w.dash==0 then c.jump=true end end
 local function dash() if w.air and w.cool==0 then c.ring=true end end
 local x,y=w.x,w.y
 if w.inArena then
  local b=w.boss
  local dx=b.x-x
  c.dir=math.abs(dx)<9 and 0 or dx<0 and -1 or 1
  if b.inv<.46 and math.abs(dx)<131 and y>b.y+27 then jump() end
  if b.inv<.15 and math.abs(dx)<64 and math.abs(y-10-b.y)<34 then dash() end
  return c
 end
 local edge=999
 local gap=0
 for _,p in ipairs(w.pl) do
  if p.kind=="land" and p.x<=x+2 and p.x+p.w>=x then
   edge=p.x+p.w-x
   break
  end
 end
 if edge<=22 then
  for _,p in ipairs(w.pl) do
   if p.kind=="land" and p.x>=x+edge-1 then gap=p.x-x-edge;break end
  end
  if gap<9 then edge=999 end
 end
 if edge<11 then jump() end
 if w.ground and (w.ground.kind=="slide" or w.ground.kind=="crumble" and w.ground.y>150) and w.ground.x+w.ground.w-x<16 then jump() end
 if not w.ground and w.vy>40 and y>129 and y<184 and w.dash==0 then
  local ok=false
  for _,p in ipairs(w.pl) do
   if p.x-4<x+23 and p.x+p.w+4>x+23 and p.y>=y-2 and (p.mode==nil or p.mode==w.night) then ok=true end
  end
  if not ok then dash() end
 end
 for _,p in ipairs(w.pl) do
  local dist=p.x-x
  if p.kind~="land" and dist>3 and dist<39 and w.y-p.y>20 and w.y-p.y<67 then
   if p.kind~="box" or p.used or dist<14 then jump() end
  end
  if p.kind=="phase" and p.mode~=w.night and dist<61 and dist>33 and y<=140 and not w.ground and w.vy>-145 then dash() end
 end
 for _,o in ipairs(w.seals) do
  if not o.used and o.x-x>=0 and o.x-x<47 then dash() end
 end
 for _,e in ipairs(w.en) do
  local dx=e.x-x
  if not e.dead and dx>0 and dx<58 and y>=e.y-20 then
   if e.kind=="spike" or e.kind=="press" or e.kind=="moth" then
    if dx<47 and math.abs(y-e.y)<33 then dash() elseif e.kind~="press" then jump() end
   else jump() end
   if dx<25 and math.abs(y-e.y)<16 then dash() end
  end
 end
 -- Ease off if a high bounce would land just beyond a quay, and jump from its lip.
 if w.falls%2==1 and w.vy>0 and not w.ground and w.dash==0 then
  local free=(-w.vy+math.sqrt(w.vy*w.vy+1580*math.max(0,180-y)))/790
  for _,l in ipairs(w.pl) do
   if l.kind=="land" and l.x+l.w>x-1 and l.x+l.w<x+63 then
    local distance=l.x+l.w-x
    local big=false
    for _,next in ipairs(w.pl) do
     if next.kind=="land" and next.x>=l.x+l.w then big=next.x>l.x+l.w+60;break end
    end
    if big and free*144>distance+1 and free*144<distance+51 then
     c.ring=nil
     if distance<23 and w.coyote>0 then c.jump=true
     elseif distance<free*144+2 then c.dir=distance<15 and -1 or 0 end
    end
   end
  end
 end
 if w.route==1 and x>332 and x<349 then jump() end
 return c
end
return pilot

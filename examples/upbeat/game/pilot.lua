-- The demo uses the player's actual acceleration, jump buffer and air discs.
-- Recompute time to the next ledge from the current ballistic trajectory.
local F=require("tower")
local D=require("charts")
local abs,clamp,min,max=math.abs,D.clamp,math.min,math.max
local T={}
local function direct(w,x)
 local dx=x-w.x-w.vx*abs(w.vx)/2290
 return dx>4 and 1 or dx< -4 and -1 or 0
end
function T.drive(w,bpm)
 local b=w.beat
 if w.choosing or w.finished then return 0,false,false end
 local cap=min(D.top,w.deck+16)
 local n=math.min(cap,w.level+1)
 if w.ground then
  local spring=w.ground.kind=="spring"
  local skip=(w.floors[n].kind=="pulse" or n%10==4 or w.stuck or w.ground.i<w.high-1)
  local extra=spring or skip
  w.goal=min(cap,n+(extra and 1 or 0))
  w.useDisc=extra and not spring
  w.did=false
  local p=w.floors[w.goal]
  local future=F.at(p,b+bpm/60*(extra and 1 or .63))
  local pos=F.at(w.ground,b)
  local x=clamp(future,pos-w.ground.width*.5+10,pos+w.ground.width*.5-10)
  if w.footTime>(w.clock<1 and .72 or .17) and (w.footTime>.48 or abs(x-w.x)<12 or w.ground.kind=="loose") then w:jump() end
  return direct(w,x),true,false
 end
 local p=w.floors[w.goal or n]
 local disc=w.vy*w.vy+1474*(w.y-p.y)
 local t=(w.vy+math.sqrt(math.max(0,disc)))/737
 local x=F.at(p,b+clamp(t,0,1.1)*bpm/60)
 if w.discs>0 and (w.vy<38 and w.useDisc and not w.did or
    w.vy<0 and (w.y-p.y<10 and (abs(w.x-x)>p.width*.45 or not F.solid(p,b+.07)) or w.y<p.y-5)) then
  w:jump();w.did=true
 end
 if w.y<w.level*D.step-18 and w.discs==0 then
  local prev=max(0,math.floor(w.y/D.step))
  local a=w.floors[prev]
  if a then x=F.at(a,b+.21) end
  w.stuck=true
 elseif w.y>w.high*D.step then w.stuck=false end
 return direct(w,x),true,false
end
return T

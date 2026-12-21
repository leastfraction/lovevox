local map=require("map")
local G={}
local floor,abs,sin,max,min=math.floor,math.abs,math.sin,math.max,math.min
local function clamp(x,l,h) return max(l,min(x,h)) end
local function toward(x,v,k) return x+clamp(v-x,-k,k) end
local tau=math.pi*2
local function burst(w,x,y,kind,count)
 for i=1,count do
  local a=i*2.4+w.time*8
  local speed=35+(i*31)%71
  local life=.28+i%6*.039
  w.fx[#w.fx+1]={x=x,y=y,vx=math.cos(a)*speed,vy=sin(a)*speed-34,tm=life,life=life,k=kind}
 end
end
local function text(w,x,y,str)
 w.fx[#w.fx+1]={x=x,y=y,vx=0,vy=-24,tm=.75,life=.75,k="text",msg=str}
end
local function ring(w,x,y,kind)
 w.fx[#w.fx+1]={x=x,y=y,vx=0,vy=0,tm=.36,life=.36,k="ring",tone=kind}
end
local function effects(w,dt)
 for i=#w.fx,1,-1 do
  local f=w.fx[i]
  f.tm=f.tm-dt
  if f.tm<0 then table.remove(w.fx,i)
  else
   f.x=f.x+f.vx*dt;f.y=f.y+f.vy*dt
   if f.k~="ring" and f.k~="text" then f.vy=f.vy+248*dt end
  end
 end
end
local function cue(w,name,x,y,note)
 if w.a then w.a.cue(name,{x=x or w.x,y=y or w.y-10,note=note}) end
end
function G.new(stage,assist,seed,a)
 local w=map(stage)
 w.assist=assist;w.seed=seed;w.a=a
 w.x=47;w.y=180;w.vx=0;w.vy=0;w.dir=1;w.ground=w.pl[1];w.cam=0
 w.fx={};w.trail={};w.time=0;w.beat=0;w.air=true;w.night=false;w.cool=0;w.dash=0
 w.inv=0;w.flash=0;w.shake=0;w.hp=3;w.found=0;w.points=0;w.collected=0;w.streak=0
 w.jumped=0;w.walk=0;w.coyote=.095;w.falls=0;w.bumps=0;w.check=1;w.flags[1].used=true
 w.jbuffer=0;w.dbuffer=0;w.drops=0;w.sealed=0;w.hits=0;w.stomps=0;w.hops=0
 w.spawn={47,180};w.land=0;w.ready=true;w.lastStep=0;w.recover=0
 if a then
  a.setStage(stage,seed)
  a.emit=function(k,p)
   if not p or not p.x then return end
   if k=="halo" then ring(w,p.x,p.y,w.night and 2 or 1)
   elseif k=="wing" or k=="seal" then ring(w,p.x,p.y,1);burst(w,p.x,p.y,1,14)
   elseif k=="dust" then burst(w,p.x,p.y,3,6)
   elseif k=="crack" then ring(w,p.x,p.y,3) end
  end
 end
 return w
end
local function add(w,v)
 w.points=w.points+v
end
local function hit(w,dir)
 if w.inv>0 or w.dash>0 then return end
 w.hp=w.hp-1;w.bumps=w.bumps+1;w.streak=0;w.inv=w.assist and 2.4 or 1.55
 w.shake=.2;w.flash=.16;w.ground=nil;w.vx=dir*73;w.vy=-146
 w.air=true;w.coyote=0;cue(w,"hurt");burst(w,w.x,w.y-10,3,10)
 if w.hp==0 then w.recover=.44 end
end
local function restart(w)
 w.falls=w.falls+1;w.hp=3;w.streak=0;w.inv=1.65;w.dash=0
 w.points=max(0,w.points-(w.assist and 0 or 225))
 w.x,w.y=w.spawn[1],w.spawn[2];w.vx=0;w.vy=0;w.coyote=.1;w.ground=nil;w.air=true;w.dir=1
 w.cool=0;w.trail={};w.shots={};w.inArena=false;w.recover=0
 w.cam=clamp(w.x-115,0,w.width-400)
 for _,p in ipairs(w.pl) do p.crack=nil;p.gone=nil end
 text(w,w.x,w.y-28,w.assist and "BACK!" or "RETRY -225")
end
function G.active(w,p)
 return p and not p.gone and (p.mode==nil or p.mode==w.night)
end
local function ground(w,beat,dt)
 for _,p in ipairs(w.pl) do
  if p.kind=="slide" then
   local x=p.base+sin(beat*tau/6)*27
   if p==w.ground then w.x=w.x+x-p.x end
   p.x=x
  elseif p.kind=="bob" then p.y=p.top+sin(beat*tau/5)*22
  elseif p.crack then
   p.crack=p.crack-dt
   if p.crack<=0 then p.crack=nil;p.gone=2.1;burst(w,p.x+p.w/2,p.y,3,7) end
  elseif p.gone then p.gone=p.gone-dt;if p.gone<=0 then p.gone=nil end end
  if p.bump then p.bump=max(0,p.bump-dt) end
 end
end
local function scoreNote(w,o)
 o.got=true
 w.collected=w.collected+1
 add(w,25)
 if w.a then w.a.pick(o.d) end
 burst(w,o.x,o.y,1,4)
 if w.collected%24==0 and w.hp<3 then
  w.hp=w.hp+1;cue(w,"repair");text(w,w.x,w.y-26,"+ HEART")
 end
end
local function tackle(w,p)
 if p.used then return end
 p.used=true;p.bump=.22
 if p.prize=="heart" then
  w.hp=min(3,w.hp+1);cue(w,"repair");add(w,150)
  text(w,p.x+10,p.y-13,"HEART")
 else
  cue(w,"smash");scoreNote(w,{x=p.x+10,y=p.y-6,d=6});add(w,100)
  text(w,p.x+10,p.y-13,"125")
 end
 burst(w,p.x+10,p.y,1,10)
end
local function jump(w,v)
 w.vy=-v;w.ground=nil;w.coyote=0;w.jbuffer=0;w.air=true;w.jumped=.17
end
local function move(w,dt,c)
 local k=c.dir or 0
 w.inv=max(0,w.inv-dt);w.cool=max(0,w.cool-dt);w.dash=max(0,w.dash-dt)
 w.land=max(0,w.land-dt);w.jumped=max(0,w.jumped-dt)
 w.drops=max(0,w.drops-dt)
 w.jbuffer=c.jump and .115 or max(0,w.jbuffer-dt)
 w.dbuffer=c.ring and .105 or max(0,w.dbuffer-dt)
 if w.ground and not G.active(w,w.ground) then w.ground=nil end
 if w.ground then w.coyote=.095;w.y=w.ground.y;w.air=true
 else w.coyote=max(0,w.coyote-dt) end
 local grounded=w.ground
 if w.dash==0 then
  if k~=0 then w.dir=k end
  local speed=(c.slow and 80 or 144)
  local accel=w.ground and (k==0 and 1290 or 1000) or (k==0 and 515 or 728)
  w.vx=toward(w.vx,k*speed,accel*dt)
  if w.jbuffer>0 then
   if c.down and w.ground and w.ground.kind~="land" then
    w.drops=.14;w.y=w.y+3;w.ground=nil;w.coyote=0;w.jbuffer=0
   elseif w.coyote>0 or (w.assist and w.air) then
    if w.coyote<=0 then jump(w,279);w.air=false else jump(w,315) end
    w.hops=w.hops+1;cue(w,"hop");burst(w,w.x,w.y,2,5)
   end
  end
  if w.dbuffer>0 and w.cool<=0 and w.air then
   w.night=not w.night
   w.dash=.144;w.cool=.36;w.air=false;w.dbuffer=0
   w.vx=w.dir*303;w.dashY=clamp(w.vy,-142,0);w.vy=0;w.coyote=0
   w.rang=(w.rang or 0)+1
   local note=w.a and w.a.s.scale:getNote(w.night and 12 or 15)
   cue(w,"ring",nil,nil,note);burst(w,w.x,w.y-9,w.night and 2 or 1,12)
  end
 end
 if w.dash>0 then
  if w.dash<dt*1.01 then w.vy=w.dashY;w.vx=w.dir*155 end
 else
  local g=(w.vy<0 and not c.held and not w.spring and 1680 or 790)
  w.vy=min(455,w.vy+g*dt)
 end
 local prev=w.y
 w.x=clamp(w.x+w.vx*dt,w.inArena and w.arena+78 or 9,w.width-12)
 if w.boss and w.boss.hp>0 then w.x=min(w.x,w.arena+446) end
 w.y=w.y+w.vy*dt
 if w.vy>=0 then w.spring=nil end
 for _,o in ipairs(w.seals) do
  if not o.used and abs(w.x-o.x)<15 and w.y>o.y-72 and w.y<201 then
   if w.dash>0 then
    o.used=true;add(w,150);w.sealed=w.sealed+1;w.shake=.08;cue(w,"smash",o.x,141);burst(w,o.x,141,3,22)
   elseif prev<=o.y-72 and w.vy>=0 then w.y=o.y-72;w.vy=0;w.coyote=.1;w.air=true
   else w.x=o.x+(w.x<o.x and -15 or 15);w.vx=0 end
  end
 end
 local best=nil
 for _,p in ipairs(w.pl) do
  if w.x>p.x-5 and w.x<p.x+p.w+5 and G.active(w,p) then
   if w.vy>=0 and (p.kind=="land" or w.drops<=0) and prev<=p.y+1.25 and w.y>=p.y-.001 and (not best or p.y<best.y) then
    best=p
   elseif p.kind=="box" and w.drops<=0 and w.vy<0 and prev-18>=p.y+19 and w.y-18<=p.y+20 then
    w.vy=32;w.y=p.y+38;tackle(w,p)
   elseif p.kind=="box" and w.dash>0 and w.y>p.y and w.y<p.y+37 then tackle(w,p) end
  end
 end
 w.ground=best
 if best then
  if not grounded and w.vy>140 then w.land=.104;cue(w,"land");burst(w,w.x,w.y,2,3);w.streak=0 end
  w.y=best.y;w.vy=0;w.air=true
  if best.kind=="crumble" and not best.crack then best.crack=w.assist and 1 or .48 end
  w.walk=w.walk+abs(w.vx)*dt*.12
  if floor(w.walk/3)~=w.lastStep and w.dash==0 then cue(w,"land") end
  w.lastStep=floor(w.walk/3)
 end
 for _,o in ipairs(w.springs) do
  if abs(w.x-o.x)<12 and w.y>=o.y-6 and prev<=o.y+1 and w.vy>=0 and w.dash==0 then
   jump(w,447);w.spring=true;o.t=w.time;cue(w,"spring");burst(w,o.x,w.y,1,10)
  end
 end
 if w.y<36 and w.vy<0 then w.vy=0;w.y=36 end
 if w.y>250 then w.recover=.28;cue(w,"tumble") end
end
local function prizes(w)
 for _,o in ipairs(w.items) do
  if not o.got and abs(w.x-o.x)<(o.bird and 18 or 12) and abs(w.y-10-o.y)<(o.bird and 18 or 15) then
   if o.bird then
    o.got=true;w.found=w.found+1;add(w,500);w.hp=min(3,w.hp+1)
    if w.a then w.a.free() end
    ring(w,o.x,o.y,1);burst(w,o.x,o.y,1,15);text(w,o.x,o.y-10,"+ VOICE")
   else scoreNote(w,o) end
  end
 end
 for i,f in ipairs(w.flags) do
  if w.x>f.x and not f.used then
   f.used=true;w.check=i;w.hp=3;w.spawn={f.x,f.y}
   add(w,250);text(w,f.x,131,"SAVED");cue(w,"stamp",f.x,153)
  end
 end
end
local function mobs(w,beat,held)
 for _,e in ipairs(w.en) do
  if not e.dead and abs(e.x-w.x)<350 then
   local phase=beat*tau/5+e.phase
   e.x=e.base+sin(phase)*e.span
   e.dir=math.cos(phase)>0 and 1 or -1
   if e.kind=="moth" then e.y=e.top+sin(phase*2)*17 end
   if e.kind=="press" then
    e.warn=(beat+e.phase)%4
    e.y=180-76*clamp((abs(e.warn-2)-.47)*2,0,1)
   end
   local distance=abs(w.x-e.x)
   local h=e.kind=="press" and 33 or 15
   local reach=w.dash>0 and 24 or 14
   if distance<reach and w.y>=e.y-h-2 and w.y<=e.y+17 then
    local stomp=w.vy>31 and w.y<e.y-h+7 and e.kind~="spike" and e.kind~="press"
    if w.dash>0 or stomp then
     if e.kind~="press" then
      e.dead=true;burst(w,e.x,e.y-7,3,11)
      if stomp then
       w.y=e.y-h;jump(w,held and 345 or 205);w.stomps=w.stomps+1;w.streak=w.streak+1
      end
      add(w,100*max(1,w.streak));w.hits=w.hits+1;cue(w,"stomp",e.x,e.y)
      if w.streak>1 then text(w,e.x,e.y-14,"X"..w.streak) end
     end
    else hit(w,w.x>=e.x and 1 or -1) end
   end
  end
 end
end
local function fight(w,beat,c,dt)
 local b=w.boss
 if not b or b.hp<=0 or w.x<w.arena+78 then return end
 if not w.inArena then
  w.inArena=true;b.shot=floor(beat)+2;b.origin=beat;cue(w,"shot");text(w,b.x,b.y-40,"CUCKOO!")
 end
 local v=beat-b.origin
 b.x=b.base+sin(v*tau/9)*114
 b.y=125+sin(v*tau/5)*29
 b.inv=max(0,b.inv-dt)
 if beat>=b.shot then
  b.shot=b.shot+(b.hp<=3 and 2 or 3)
  local a=math.atan2(w.y-9-b.y,w.x-b.x)
  w.shots[#w.shots+1]={x=b.x,y=b.y,vx=math.cos(a)*97,vy=math.sin(a)*97}
  cue(w,"shot",b.x,b.y)
 end
 for i=#w.shots,1,-1 do
  local o=w.shots[i];o.x=o.x+o.vx*dt;o.y=o.y+o.vy*dt
  if abs(o.x-w.x)<12 and abs(o.y-w.y+10)<14 then
   if w.dash==0 then hit(w,w.x>b.x and 1 or -1) else burst(w,o.x,o.y,1,6);add(w,40) end
   table.remove(w.shots,i)
  elseif abs(o.x-b.base)>240 or o.y>208 or o.y<17 then table.remove(w.shots,i) end
 end
 if abs(w.x-b.x)<(w.dash>0 and 40 or 24) and abs(w.y-11-b.y)<30 and b.inv<=0 then
  if w.dash>0 or (w.y<=b.y-10 and w.vy>0) then
   b.inv=.92;b.hp=b.hp-1;w.shake=.16;add(w,350);cue(w,"smash",b.x,b.y)
   w.dash=0;jump(w,243);w.vx=(w.x<b.x and -1 or 1)*138;w.inv=.84
   burst(w,b.x,b.y,1,20)
   if b.hp==0 then
    w.shots={};w.inArena=false;cue(w,"final",b.x,b.y);text(w,b.x,b.y-35,"DELIVERED!")
    ring(w,b.x,b.y,1);add(w,2000)
   end
  else hit(w,w.x>=b.x and 1 or -1) end
 end
end
function G.step(w,dt,c,beat)
 w.beat=beat;w.time=w.time+dt;w.flash=max(0,w.flash-dt);w.shake=max(0,w.shake-dt)
 effects(w,dt)
 if w.won then
  w.won=w.won+dt
  if floor(w.won*7)>floor((w.won-dt)*7) then burst(w,w.x+sin(w.time*12)*54,77+sin(w.time*17)*28,1,9) end
  return
 end
 if w.recover>0 then
  w.recover=w.recover-dt
  if w.recover<=0 then restart(w) end
  return
 end
 ground(w,beat,dt);move(w,dt,c);prizes(w);mobs(w,beat,c.held);fight(w,beat,c,dt)
 if w.x>=w.finish and w.y<=180 and w.recover==0 then
  w.won=.001;w.vx=0;w.y=180;w.ground=true;w.inv=0;w.dash=0
  cue(w,"final",w.x,120);add(w,500*w.hp)
 end
 if floor(w.time*48)>floor((w.time-dt)*48) then
  table.insert(w.trail,1,{x=w.x,y=w.y,air=w.dash>0});w.trail[13]=nil
 end
 local target=clamp(w.x-163-w.vx*.19,0,w.width-400)
 if w.inArena then target=w.arena+62 end
 w.cam=w.cam+(target-w.cam)*(1-math.exp(-dt*8.4))
 if not w.inArena then w.cam=clamp(w.cam,w.x-297,w.x-68);w.cam=clamp(w.cam,0,w.width-400) end
end
function G.sound(w)
 if not w.won then
  local rush=min(1,abs(w.vx)/171+w.streak*.09)
  w.a.setState(w.night,w.hp,rush,clamp((180-w.y)/105,0,1),w.inArena)
 end
end
return G

-- Everything in this module measures time in quarter notes. Positions have
-- two coordinates on a staff and one absolute beat along the causeway.
local D=require("charts")
local R=require("sunvox.rng")
local clamp,abs,floor=D.clamp,math.abs,math.floor
local F={};F.__index=F
local function object(w,kind,t,x,h,hp)
 local o={kind=kind,t=t,x=x,h=h,hp=hp or 1}
 w.objects[#w.objects+1]=o
 return o
end
local function wall(w,r,t,x,h,n)
 local o=object(w,"gate",t,x,h)
 o.x1,o.x2,o.h1,o.h2=x-1,x+1,h-1,h+1
 if w.skill>1 and (n>3 or w.level>1) then
  local tight=w.skill==3 or w.level>=4
  if tight or n%2==0 then
   if r:chance(.5) then o.x1=x else o.x2=x end
  end
  if tight or n%2==1 then
   if r:chance(.5) then o.h1=h else o.h2=h end
  end
 end
end
local function compose(w)
 local r=R.newStream(D.seed(w.seed,w.level)):child("architecture")
 local c=w.chart
 local n,prevX,prevH=0,3,3
 local function deck(start,finish)
  local t=start
  while t<=finish do
   n=n+1
   local x,h=r:int(2,4),r:int(2,4)
   if prevX==x and prevH==h then h=2+(h-1)%3 end
   if w.level==1 and n==1 then x,h=4,4 end
   wall(w,r,t,x,h,n)
   prevX,prevH=x,h
   local gap=w.level>=3 and (n%3==0 or w.skill==3) and 6 or 8
   if t+gap-2<finish+3 then
    local l=r:int(1,5)
    object(w,"fork",t+gap/2,l,r:int(1,5))
    object(w,"gun",t+gap/2,(l+1)%5+1,1,w.skill==3 and 2 or 1)
    if w.level>1 or w.skill==3 then object(w,"drone",t+gap-2,(l+3)%5+1,r:int(2,5)) end
   end
   t=t+gap
  end
 end
 object(w,"fork",5,3,3)
 if w.level>1 then object(w,"gun",6,1,1) end
 deck(10,c.split-3)
 for t=c.split+2,c.exit-1,w.skill==3 and 2 or 3 do
  local x,h=r:int(1,5),r:int(1,5)
  object(w,"drone",t,x,h)
  if t%2==0 or w.level>2 then object(w,"drone",t+1,(x+1)%5+1,6-h) end
  if t%2==0 then object(w,"fork",t+1,(x+3)%5+1,h) end
 end
 deck(c.exit+4,c.finish-4)
end

function F.new(seed,level,skill,score,sound)
 local w=setmetatable({seed=seed,level=level,chart=D.songs[level],skill=skill,score=score or 0,initial=score or 0,
  hp=D.health[skill],max=D.health[skill],energy=4,chain=0,best=0,centers=0,gates=0,frags=0,beams=0,
  beat=0,x=3,h=3,px=3,ph=3,shield=-1,invul=-1,hit=-1,flash=-1,after=-1,fireAt=-1,trail={},
  sound=sound or function() end,objects={},shots={},bursts={},tape={},half=-1,lastTrail=-1,
  scatter=R.newStream(seed):child("debris"),bossR=R.newStream(D.seed(seed,level)):child("warden")},F)
 compose(w)
 return w
end
function F:say(s,d,col)
 self.msg,self.untilBeat,self.ink=s,self.beat+(d or 1.6),col or "cyan"
end
function F:move(x,h)
 self.x,self.h=clamp(self.x+x,1,5),clamp(self.h+h,1,5)
end
function F:burst(x,h,t,ink,count)
 for i=1,count or 12 do
  local p=self.scatter
  self.bursts[#self.bursts+1]={x=x,h=h,t=t,ink=ink,b=self.beat,
    vx=p:range(-30,30),vy=p:range(-42,20),life=p:range(.32,1.08)}
 end
end
function F:pulse()
 if self.shield>self.beat or self.done then return end
 if self.energy<4 then self:say("NEED 4 CHARGE",1,"orange");return end
 local perfect=abs(self.beat-floor(self.beat+.5))<.19
 self.energy=self.energy-4
 self.shield=self.beat+(perfect and 4 or 2)
 self.after=self.beat
 self:say(perfect and "ON BEAT  /  4 BEATS" or "PHASE  /  2 BEATS",1.35,"ice")
 self.sound("shield",self.h)
end
function F:prize(s,points,charge,repair)
 self.chain=self.chain+1
 self.best=math.max(self.best,self.chain)
 self.score=self.score+points*math.min(5,1+floor(self.chain/4))
 self.energy=math.min(8,self.energy+charge)
 if repair or self.chain%6==0 then self.hp=math.min(self.hp+1,self.max) end
 if self.chain==4 then s="CANON ONLINE" end
 if s then self:say(s,1.2,"sun") end
end
function F:damage()
 if self.invul>self.beat or self.shield>self.beat or self.done then return end
 self.hp,self.chain,self.hit,self.invul=self.hp-1,0,self.beat,self.beat+1.8
 self.sound("damage",self.h)
 self:burst(self.x,self.h,self.beat,"rose",24)
 self:say(self.hp<=2 and "HULL CRITICAL" or "SIGNAL LOST",1.3,"rose")
 if self.hp==0 then self.done="lost";self.endAt=self.beat+2;self.sound("lost") end
end
function F:nextGate()
 local soon
 for _,o in ipairs(self.objects) do
  if o.kind=="gate" and not o.passed and (not soon or o.t<soon.t) then soon=o end
 end
 return soon
end
function F.safe(o,x,h) return x>=o.x1 and x<=o.x2 and h>=o.h1 and h<=o.h2 end
function F:lock()
 if self.boss then return self.boss end
 local g=self:nextGate()
 if g and g.t-self.beat<=6 then return g end
 local best,at=nil,8
 for _,o in ipairs(self.objects) do
  local d=o.t-self.beat
  if o.kind~="gate" and not o.dead and d>0 and d<at then best,at=o,d end
 end
 if best then return best end
 if g and g.t-self.beat<9 then return g end
end
-- The demonstration plays by exactly the same collision and firing rules.
function F:pilot()
 local b=self.beat
 if self.pilotAt and b<self.pilotAt then return end
 self.pilotAt=b+.19
 local o=self:lock()
 if o and not self.boss then
  local g=self:nextGate()
  if not g or g.t-b>2.7 then
   local v=-99
   for _,p in ipairs(self.objects) do
    local d=p.t-b
    if not p.dead and p.kind~="gate" and d>0 and d<6 then
     local n=7-d-(abs(p.x-self.x)+abs(p.h-self.h))*.43+(p.kind=="fork" and 1.3 or 0)
     if n>v then o=p;v=n end
    end
   end
  end
 end
 if o then
  local lane,dest=o.x,o.h
  -- On an open approach the demonstration writes a short pickup
  -- into memory before settling on the gold pitch.
  if o.kind=="gate" and o.t-b>1.36 then
   dest=clamp(o.h+({-1,1,0,-2})[floor(b+.13)%4+1],1,5)
  end
  if o.kind=="core" and o.change-b<1.85 and o.change-b>.98 and self.shield<=b then
   lane=o.x==5 and 4 or o.x+1
   dest=o.h==5 and 4 or o.h+1
  end
  self:move(clamp(lane-self.x,-1,1),clamp(dest-self.h,-1,1))
 end
 if self.energy>=4 and self.shield<b and (self.boss and self.boss.change-b<1.6 or self.hp<=2 or (self.energy==8 and b%8<.2)) then self:pulse() end
end
local function fire(w,x,h,echo)
 w.shots[#w.shots+1]={x=x,h=h,t=w.beat,b=w.beat,echo=echo}
 if not echo then w.sound("shot",h);w.fireAt=w.beat end
end
local function half(w,n,held)
 local i=(floor(n/2)%4)+1
 if n%2==0 then
  local old=w.tape[i]
  w.ghost=old
  if old then
   w.sound("answer",old.h)
   if w.chain>=4 and old.fire then fire(w,old.x,old.h,true) end
  end
  w.tape[i]={x=w.x,h=w.h,fire=held}
 end
 if held then fire(w,w.x,w.h) end
end
local function finish(w)
 w.score=w.score+w.hp*150+500*w.level
 w.done="clear";w.endAt=w.beat+3
 w.sound("clear")
 w:say("MOVEMENT COMPLETE",3,"sun")
end
local function updateBoss(w,b)
 if w.level~=5 then finish(w);return end
 if not w.boss then
  local hp=({16,28,40})[w.skill]
  w.boss={x=3,h=3,hp=hp,max=hp,t=b+5,change=b-1,kind="core",hit=-1}
  w.sound("boss")
  w:say("BELL EATER  /  HIT THE EYE",3.8,"rose")
 end
 local o=w.boss
 o.t=b+5
 if b>=o.change then
  o.x=(o.x-1+w.bossR:int(1,4))%5+1
  o.h=(o.h-1+w.bossR:int(1,4))%5+1
  o.change=floor(b+.5)+(o.hp<=o.max*.42 and 4 or 6)
  o.warn=false
 end
 if b>=o.change-2 and not o.warn then
  o.warn=true
  w.sound("alarm",o.h)
 end
 if b>=o.change-1 and o.warn==true then
  o.warn="fired"
  if w.h==o.h or w.x==o.x then w:damage() end
  w.sound("blast",o.h)
 end
end
local function impact(w,p,o)
 o.hp=o.hp-1;o.hit=w.beat
 if o.hp==0 then
  o.dead=true
  w:burst(o.x,o.h,o.t,o.kind=="fork" and "sun" or "rose",18)
  if o.kind=="fork" then
   w:prize("REPAIR +1",150,2,true);w.sound("fork",o.h)
  elseif o.kind=="core" then
   w:burst(3,3,o.t,"sun",160);w.boss=nil;w.score=w.score+3000;finish(w)
  else
   w.frags=w.frags+1
   w:prize(nil,p.echo and 200 or 100,1);w.sound("breakup",o.h)
  end
 else w:burst(o.x,o.h,o.t,"sun",6);w.score=w.score+50;w.sound("tap",o.h) end
end
local function shots(w,b,dt)
 for i=#w.shots,1,-1 do
  local p=w.shots[i]
  local prev=p.t
  p.t=p.t+dt*7
  local function hits(o)
   return not o.dead and o.kind~="gate" and prev<=o.t+.21 and p.t>=o.t-.21 and
    p.h==o.h and abs(p.x-o.x)<=(w.skill==3 and 0 or 1)
  end
  local hit
  if w.boss and hits(w.boss) then hit=w.boss end
  for _,o in ipairs(w.objects) do
   if hits(o) and (not hit or o.t<hit.t) then hit=o end
  end
  if hit then impact(w,p,hit) end
  if hit or p.t>b+8 then table.remove(w.shots,i) end
 end
end
local function pass(w,o)
 local x,h=w.x,w.h
 if o.kind=="gate" then
  if F.safe(o,x,h) then
   w.gates=w.gates+1
   if x==o.x and h==o.h then
    w.centers=w.centers+1;w:prize("IN TUNE  /  MOTIF SAVED",300,2)
    w.printed=w.beat
    w.sound("center",o.h,w.tape)
   else w:prize("CLEAN PASS",100,1);w.sound("gate",h) end
  elseif w.shield>w.beat then w:say("PHASE THROUGH",1,"cyan") else w:damage() end
 elseif x==o.x and h==o.h then
  if o.kind=="fork" then
   w:prize("REPAIR +1",200,2,true);w.sound("fork",h)
  else w:damage() end
  o.dead=true
 elseif o.kind=="drone" and o.t<w.chart.split and not o.dead then
  object(w,"drone",w.chart.split+4+(o.t%10),6-o.x,6-o.h)
 end
 o.passed=true
end
function F:advance(b,held,auto)
 local dt=b-self.beat
 self.beat=b
 for i=#self.bursts,1,-1 do
  local p=self.bursts[i]
  if b>p.b+p.life then table.remove(self.bursts,i) end
 end
 if self.done then return end
 if auto then self:pilot();held=true end
 self.px=self.px+(self.x-self.px)*math.min(1,dt*13)
 self.ph=self.ph+(self.h-self.ph)*math.min(1,dt*13)
 if self.lastTrail+.045<=b then
  table.insert(self.trail,1,{x=self.px,h=self.ph,t=b})
  if #self.trail>18 then table.remove(self.trail) end
  self.lastTrail=b
 end
 if b>=self.chart.finish then updateBoss(self,b) end
 if self.done then return end
 self.space=b>=self.chart.split and b<self.chart.exit
 if floor(b*2)>self.half then
  self.half=floor(b*2)
  half(self,self.half,held or self.tap)
  self.tap=nil
  if self.half==self.chart.split*2 then self:say("FREE FLIGHT  /  HUNT THE CHOIR",3)
  elseif self.half==self.chart.exit*2 then self:say("BACK TO THE STAFF",2) end
 end
 shots(self,b,dt)
 for _,o in ipairs(self.objects) do
  if self.done then break end
  if not o.dead and not o.passed then
   local d=o.t-b
   if d<=0 then pass(self,o)
   elseif (o.kind=="gun" or o.kind=="drone") and not o.fired then
    if d<=4 and not o.aim then
     o.aim={x=self.x,h=self.h}
    end
    if d<=2 and o.aim then
     o.fired=b
     if self.x==o.aim.x and self.h==o.aim.h then self:damage() end
     self.sound("beam",o.h)
    end
   end
  end
 end
end
return F

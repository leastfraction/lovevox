-- World coordinates use an upward positive Y. Feet are the collision point.
-- The camera follows both directions and never owns a life or fail state.
local D=require("charts")
local RNG=require("sunvox.rng")
local clamp,abs,min,max,floor=D.clamp,math.abs,math.min,math.max,math.floor
local tau=math.pi*2
local F={};F.__index=F
local L,U,step=D.left,D.right,D.step
local function approach(v,to,d)
 if v<to then return min(v+d,to) end
 return max(v-d,to)
end
local function fill(w)
 local r=RNG.newStream(w.seed):child("ironwork")
 local lights=RNG.newStream(w.seed):child("tape")
 local dir=1
 local prev=180
 for i=0,D.top do
  local z=D.zone(i)
  local j=i%16
  local item={i=i,y=i*step,style=r:int(1,4),offset=r:int(0,3)}
  w.floors[i]=item
  if j==0 then
   item.kind="deck";item.width=U-L+10;item.cx=180
   dir=r:chance(.5) and 1 or -1
  else
   local width=max(35,r:int(63,80)-z*4+(2-w.skill)*8)
   local mx=r:int(49+z*2,75+z*4)
   local x=prev+dir*mx
   if x>U-20 or x<L+20 then dir=-dir;x=prev+dir*mx end
   if i<4 then width=74;x=({230,157,102})[i] end
   local kind="iron"
   if j==6 or (z>=3 and j==13) then kind="spring"
   elseif (j==4 and z>=2) or (j==10 and z>=1) or (j==14 and z>=4) then kind="lift"
   elseif z>=2 and (j==8 or j==2 and z>=4 or j==11 and z>=5) then kind="loose"
   elseif z>=3 and (j==5 or j==12 or (j==15 and z>=5)) then kind="pulse"
   elseif j%3==0 then kind="awning"
   end
   if j==7 and z>=2 then width=width-6 end
   if kind=="lift" then
    item.amp=min(33,13+z*3+(w.skill-2)*4)
    item.period=w.skill==3 and 6 or 8
    x=clamp(x,L+width*.5+item.amp,U-width*.5-item.amp)
   end
   if kind=="spring" then width=max(width,61) end
   item.kind=kind
   item.width=width
   item.cx=clamp(x,L+width*.5,U-width*.5)
   if j==1 or j==5 or j==9 or j==14 then
    item.tape={slot=1+((floor(i/16)*4+floor(j/4))%16),pitch=lights:int(1,8)}
   end
   if (z>=3 and j==9 or z>=4 and j==3 or z>=5 and j==14) then
    item.wind=dir
   end
   if z>=2 and j%5==2 then
    local x2=item.cx>180 and L+18 or U-18
    item.spare={cx=x2,width=33,i=i,y=item.y,kind="rail",offset=0,style=1}
    item.spare.diamond=true
   end
   if r:chance(.46) then dir=-dir end
  end
  prev=item.cx
 end
end
function F.at(p,b)
 if not p.amp then return p.cx end
 return p.cx+p.amp*math.sin((b+p.offset)*tau/p.period)
end
function F.solid(p,b)
 if p.gone and b<p.gone then return false end
 if p.kind=="pulse" then return (b+p.offset)%4<2.8 end
 return true
end
function F.new(seed,skill,emit,save)
 local base=save and save.deck or 0
 local w=setmetatable({seed=seed,skill=skill,emit=emit or function() end,floors={},beat=0,
  time=save and save.time or 0,high=base,level=base,deck=base,origin=base,x=180,y=base*step,
  vx=0,vy=0,face=1,discs=1,bonus=false,boosts=0,charge=0,cam=base*step,steps=0,
  falls=save and save.falls or 0,best=save and save.best or 0,score=save and save.score or 0,
  choices=D.copy(save and save.choices or {}),tune=D.copy(save and save.tune or D.empty()),
  found=save and save.found or 0,chain=0,lastUp=-12,clock=0,
  muteUntil=-1,smash=-5,dropUntil=-1,recall=0,life=0,jumpBuffer=0,coyote=0,
  fx={},trail={},bubbles={},tapes=save and save.tapes or "",wall=0,wallUsed=false,
  rng=RNG.newStream(seed):child("sparks"),footTime=0,chainTime=0},F)
 fill(w)
 for i=1,base do
  local p=w.floors[i]
  if p.tape and w.tapes:sub(i,i)=="1" then p.taken=true end
  if p.spare then p.spare.diamond=false end
 end
 w.ground=w.floors[base];w.discs=w:capacity()
 return w
end
function F:capacity() return 1+(self.choices[3]==1 and 1 or 0)+(self.choices[5]==1 and 1 or 0)+(self.skill==1 and 1 or 0) end
function F:snapshot()
 local taken={}
 for i=1,self.deck do taken[i]=self.floors[i].taken and "1" or "0" end
 return {seed=self.seed,skill=self.skill,deck=self.deck,score=self.score,time=self.time,choices=D.copy(self.choices),
  tune=D.copy(self.tune),found=self.found,tapes=table.concat(taken),falls=self.falls,best=self.best}
end
function F:burst(x,y,col,n,power)
 local r=self.rng
 for i=1,n do
  local v=r:range(18,power or 90)
  local a=r:range(.1,3.04)
  self.fx[#self.fx+1]={x=x,y=y,vx=v*math.cos(a),vy=v*math.sin(a),col=col,life=r:range(.18,.57),kind=i%5}
 end
end
function F:say(s,ink,d)
 self.msg,self.ink,self.expires=s,ink or "lime",self.beat+(d or 2)
end
function F:coin(x,y,txt,c)
 self.bubbles[#self.bubbles+1]={x=x,y=y,txt=txt,col=c or "lime",life=.84}
end
function F:onBeat()
 local b=self.beat-(self.offset or 0)
 local e=abs(b-floor(b+.5))
 local win=({.25,.182,.137})[self.skill]+(self.choices[1]==2 and .065 or 0)
 return e<=win
end
function F:penalty(n)
 if n<1 then return end
 local lost=min(self.score,math.ceil(n*55*(self.choices[2]==1 and .5 or 1)))
 self.score=self.score-lost
 self.falls=self.falls+1
 self.chain,self.smash=0,self.beat
 self.muteUntil=self.beat+min(9,2+n)
 self.recover=2
 self:burst(self.x,self.y,"hot",18,148)
 self:say(("SLIP  -%d  /  %dF"):format(lost,n),"rose",2.4)
 self.emit("slip",min(n,16))
end
function F:recallDeck()
 if self.deck==0 or self.level>=self.deck then return end
 self.x,self.y,self.vx,self.vy,self.cam=180,self.deck*step,0,0,self.deck*step
 self.ground=self.floors[self.deck]
 self.level,self.origin=self.deck,self.deck
 self.discs=self:capacity();self.bonus=false;self.wallUsed=false
 self.score=max(0,self.score-250);self.chain=0
 self:say("LIFT TO DECK","sky");self.emit("lift")
end
function F:jump()
 self.jumpBuffer=.115
end
function F:takeoff()
 local b=self.beat
 local tune=self:onBeat()
 local on=self.ground or self.coyote>0
 local speed=self.choices[1]==1 and 325 or 307
 if on then
  local spring=self.ground and self.ground.kind=="spring"
  self.vy=spring and 442 or speed
  self:burst(self.x,self.y,spring and "lime" or "cyan",spring and 20 or 7)
  if spring then self:say("BASS BOOST","lime",1.25) end
  self.emit(spring and "spring" or "jump",self.level)
 elseif self.wall~=0 and not self.wallUsed and self.vy<55 then
  self.vy=316;self.vx=-self.wall*209;self.face=-self.wall
  self.wallUsed=true;self.lock=.105
  self:burst(self.x,self.y,"gold",13);self.emit("kick",self.level)
 elseif self.discs>0 then
  self.discs=self.discs-1
  self.vy=287
  self.ring={x=self.x,y=self.y,b=b,lit=tune}
  self:burst(self.x,self.y,tune and "lime" or "pink",14,114)
  if tune and not self.bonus then
   self.discs=self.discs+1;self.bonus=true
   self:coin(self.x,self.y-11,"+1 DISC","lime");self.boosts=self.boosts+1
  end
  self.emit(tune and "perfect" or "spin",self.level)
 else return end
 self.ground=nil;self.coyote=0;self.footTime=0;self.jumpBuffer=0
 self.lifted=self.clock
end
function F:land(p)
 local i=p.i
 self.ground=p;self.y=p.y;self.vy=0;self.wall=0;self.wallUsed=false
 self.discs=self:capacity();self.bonus=false;self.footTime=0
 local up=i>self.origin
 local diff=i-self.origin
 if diff<0 then self:penalty(-diff) end
 if up and self.recover then
  self.recover=self.recover-1
  if self.recover<=0 then self.muteUntil=-1;self.recover=nil end
 end
 self.impact=self.clock;self:burst(self.x,self.y,"sky",7,65)
 self.emit("land",i)
 if p.kind=="loose" then p.snap=self.beat+(self.skill==3 and 1.25 or 2) end
 self.level,self.origin=i,i
 if i>self.high then
  local fresh=i-self.high
  local prev=self.high
  self.high=i
  local t=self:onBeat()
  self.chain=(self.beat-self.lastUp<(self.choices[4]==2 and 7 or 4.5) and self.chain or 0)+1
  self.best=max(self.chain,self.best);self.lastUp=self.beat
  local gain=(fresh*90+(t and 40 or 0))*min(5,1+floor(self.chain/5))*(self.choices[5]==2 and 2 or 1)
  self.score=self.score+gain
  if t or fresh>1 then self:coin(self.x,self.y+7,(t and "SYNC " or "").."+"..gain,t and "lime" or "sky") end
  if floor(prev/8)~=floor(i/8) then
   self.emit("stem",floor(i/8)+1)
   if i%16~=0 then self:say("+ "..D.parts[floor(i/8)+1],"lime",2) end
  end
  if i%16==0 then
   self.deck=i
   if i==D.top then
    self.finished=true;self.emit("top")
    self:burst(self.x,self.y,"gold",78,230)
   else
    self.choosing=i/16;self.emit("deck")
   end
  end
 end
end
function F:choose(side)
 if not self.choosing then return end
 local index=self.choosing
 self.choices[index]=side
 self.choosing=nil;self.discs=self:capacity();self.jumpBuffer=0
 self.lastUp=self.beat
 self:say("+ "..D.decks[index][side][1],"gold",2.1)
 self.emit("choose",index)
end
function F:updateFx(dt)
 for i=#self.fx,1,-1 do
  local a=self.fx[i];a.life=a.life-dt
  if a.life<=0 then table.remove(self.fx,i) else
   a.x=a.x+a.vx*dt;a.y=a.y+a.vy*dt;a.vy=a.vy-308*dt
  end
 end
 for i=#self.bubbles,1,-1 do
  local a=self.bubbles[i];a.life=a.life-dt;a.y=a.y+27*dt
  if a.life<=0 then table.remove(self.bubbles,i) end
 end
end
function F:tick(dt,b,axis,held,down)
 local db=b-self.beat
 self.beat=b;self.clock=self.clock+dt
 self:updateFx(dt)
 if self.finished or self.choosing then return end
 self.time=self.time+dt
 if b-self.lastUp>(self.choices[4]==2 and 7 or 4.5) then self.chain=0 end
 local y0=self.y
 local top=min(self.deck+16,D.top)
 local low=max(0,floor(y0/step)-2)
 local high=min(top,low+6)
 for i=low,high do
  local p=self.floors[i]
  if p.snap and b>=p.snap then
   p.gone=b+4;p.snap=nil;self:burst(p.cx,p.y,"orange",15);self.emit("snap")
  end
 end
 self.footTime=self.footTime+dt
 if self.ground then
  local p=self.ground
  if p.amp then self.x=self.x+F.at(p,b)-F.at(p,b-db) end
  if (down and p.i~=0) or not F.solid(p,b) then
   self.ground=nil;self.vy=-40;self.coyote=down and 0 or .105
   if down then self.jumpBuffer=0 end
  end
 end
 self.wall=not self.ground and (self.x<=L+5 and -1 or self.x>=U-5 and 1 or 0) or 0
 self.coyote=max(0,self.coyote-dt)
 if self.jumpBuffer>0 then self:takeoff();self.jumpBuffer=max(0,self.jumpBuffer-dt) end
 if not self.lock or self.lock<=0 then
  local maxRun=self.choices[2]==2 and 181 or 161
  self.vx=approach(self.vx,axis*maxRun,dt*(self.ground and 1850 or axis==0 and 1120 or 1220))
  if axis~=0 then self.face=axis end
 else self.lock=self.lock-dt end
 self.wind=0
 for i=low,high do
  local p=self.floors[i]
  if p.wind and self.y>p.y-27 and self.y<p.y+23 and (b+p.offset)%4<2 then
   self.wind=p.wind
  end
 end
 local gust=self.ground and 0 or self.wind*62
 self.x=clamp(self.x+(self.vx+gust)*dt,L+5,U-5)
 if self.x<=L+5 and self.vx<0 or self.x>=U-5 and self.vx>0 then self.vx=0 end
 if self.ground and abs(self.x-F.at(self.ground,b))>self.ground.width*.5+3 then
  self.ground=nil;self.coyote=.106
 end
 if not self.ground then
  local g=737
  if self.vy>0 and not held and self.clock-(self.lifted or 0)>.054 then g=937 end
  local cap=self.choices[3]==2 and 260 or 460
  if self.wall~=0 and self.wall==axis and not down then cap=94 end
  self.vy=max(-cap,self.vy-g*dt)
  self.y=self.y+self.vy*dt
  if self.vy<0 then
   for j=high,low,-1 do
    local a=self.floors[j]
    if y0>=a.y and self.y<=a.y and (not down or j==0) then
     local function check(p)
      if p and F.solid(p,b) and abs(self.x-F.at(p,b))<=p.width*.5+3 then self:land(p);return true end
     end
     if check(a) or check(a.spare) then break end
    end
   end
   if self.y<=0 and not self.ground then self:land(self.floors[0]) end
  end
 end
 for i=low,high do
  local p=self.floors[i]
  if p.tape and not p.taken and abs(self.x-F.at(p,b))<14 and abs(self.y-p.y-6)<22 then
   p.taken=true;self.found=self.found+1
   self.tune[p.tape.slot]=p.tape.pitch
   local val=self.choices[4]==1 and 500 or 250
   self.score=self.score+val;self:coin(self.x,self.y+17,"TAPE +"..val,"gold")
   self:burst(self.x,self.y+13,"gold",14);self.emit("tape",p.tape.pitch)
  end
  local p2=p.spare
  if p2 and p2.diamond and abs(self.x-p2.cx)<13 and abs(self.y-p2.y)<20 then
   p2.diamond=nil;self.discs=min(5,self.discs+1)
   self:burst(self.x,self.y,"lime",13);self:coin(self.x,self.y+11,"+1 DISC")
   self.emit("perfect",self.level)
  end
 end
 local aim=max(0,self.y+clamp(self.vy*.065,-38,24))
 self.cam=self.cam+(aim-self.cam)*min(1,dt*(self.vy<0 and 11 or 8))
 self.cam=clamp(self.cam,self.y-67,self.y+67)
 if not self.nextTrail or self.clock>=self.nextTrail then
  self.nextTrail=self.clock+.025
  table.insert(self.trail,1,{x=self.x,y=self.y,face=self.face})
  if #self.trail>16 then table.remove(self.trail) end
 end
end
return F

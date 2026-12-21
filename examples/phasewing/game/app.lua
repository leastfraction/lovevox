local D=require("charts")
local F=require("flight")
local I=require("interface")
local A=require("orchestra")
local L=require("studio")
local fs=love.filesystem
local B={};B.__index=B
local function defaults()
 return {skill=2,seed=722,music=8,effects=7,lead=7,integer=0,full=0,cga=0,
  check=1,points=0,route=722,rank=2,best1=0,best2=0,best3=0}
end
local function loadSettings()
 local v=defaults()
 local ranges={skill={1,3},seed={1,9999},rank={1,3},check={1,5},route={1,9999},
  music={0,10},effects={0,10},lead={0,10},integer={0,1},full={0,1},cga={0,1}}
 for key,n in (fs.read("settings.txt") or ""):gmatch("(%w+)=(%d+)") do
  if v[key] then local a=ranges[key] or {0,99999999};v[key]=D.clamp(tonumber(n),a[1],a[2]) end
 end
 return v
end
function B:save()
 if self.test then return end
 local t={}
 for k,v in pairs(self.opt) do t[#t+1]=k.."="..v end
 table.sort(t)
 if not fs.write("settings.txt",table.concat(t,"\n")) then self:notice("CANNOT SAVE SETTINGS") end
end
function B.new(test,live)
 local g=setmetatable({test=test,opt=test and defaults() or loadSettings(),index=1},B)
 if g.opt.full==1 and not love.window.setFullscreen(true,"desktop") then g.opt.full=0 end
 A.init(g.opt,test and not live)
 g:home()
 return g
end
function B:home()
 self.mode,self.index,self.world,self.lab,self.demo="title",1,nil,nil,false
 A.tune(self.opt.seed,1,self.opt.skill,"title")
 love.mouse.setVisible(false)
end
function B:launch(level,score,demo)
 self.demo=demo or false
 self.mode="flight"
 self.world=F.new(self.opt.seed,level,self.opt.skill,score,A.sfx)
 self.nextX,self.nextY=0,0
 self.oldX,self.oldY=0,0
 A.tune(self.opt.seed,level,self.opt.skill,"game")
 A.sfx("go")
end
function B:notice(s)
 self.toast=s;self.timer=2.5
end
function B:pause()
 if self.mode=="flight" then
  self.mode,self.index="pause",1
  if A.source then A.source:pause() end
 end
end
function B:option(i,dir)
 local o=self.opt
 local item=I.options[i]
 if item[2] then
  local key=item[2]
  local n=item[3]==1 and 1-o[key] or D.clamp(o[key]+dir,0,item[3])
  if key~="full" or love.window.setFullscreen(n==1,"desktop") then o[key]=n end
  self:save()
 end
end
function B:sub(mode)
 self.parent,self.back,self.index,self.mode,self.page=self.mode,self.index,1,mode,1
end
function B:leave()
 self.mode,self.index=self.parent,self.back
end
local function wrap(n,delta,max) return (n+delta-1)%max+1 end
local directions={left={-1,0},right={1,0},down={0,-1},up={0,1}}
local wasd={a="left",d="right",s="down",w="up"}
function B:key(k,rep)
 local s,w,o=self.mode,self.world,self.opt
 if rep and (s~="options" and s~="lab" or not directions[k] and k~="[" and k~="]" and k~="=" and k~="-") then return end
 if k=="f4" then self:option(4,1);return
 elseif k=="f11" then self:option(6,1);return
 elseif k=="f8" then A.record();return
 elseif k=="f7" then A.export();return
 elseif k=="f9" then
  local path=fs.getSaveDirectory():gsub("\\","/")
  if path:sub(1,1)~="/" then path="/"..path end
  love.system.openURL("file://"..path:gsub(" ","%%20"));return
 end
 if s~="lab" then k=wasd[k] or k end
 local accept=k=="return" or k=="kpenter" or k=="space"
 local step=k=="up" and -1 or k=="down" and 1 or 0
 local dir=k=="left" and -1 or k=="right" and 1 or 0
 if s=="title" then
  local opts=I.entries(self)
  if step~=0 then self.index=wrap(self.index,step,#opts);A.sfx("menu")
  elseif dir~=0 then o.skill=wrap(o.skill,dir,3);A.sfx("menu");self:save()
  elseif k=="q" or k=="e" then
   o.seed=wrap(o.seed,k=="q" and -1 or 1,9999)
   A.tune(o.seed,1,o.skill,"title");self:save()
  elseif k=="tab" then self:launch(1,0,true)
  elseif k=="escape" then love.event.quit()
  elseif k=="f1" then self:sub("guide")
  elseif accept then
   local v=opts[self.index]
   if v=="START FLIGHT" then self:launch(1,0)
   elseif v=="SOUNDCHECK" then
    self.mode="lab";self.lab=L.new(o.seed,1);love.mouse.setVisible(true)
   elseif v=="FIELD GUIDE" then self:sub("guide")
   elseif v=="OPTIONS" then self:sub("options")
   else
    o.seed,o.skill=o.route,o.rank;self:launch(o.check,o.points)
   end
  end
 elseif s=="flight" then
  if k=="escape" and self.demo then self:home()
  elseif k=="escape" or k=="p" then self:pause()
  elseif k=="f1" then self:pause();self:sub("guide")
  elseif self.demo or w.done then return
  elseif directions[k] then
   local v=directions[k]
   w:move(unpack(v))
   if v[1]~=0 then self.nextX,self.oldX=w.beat+.5,v[1]
   else self.nextY,self.oldY=w.beat+.5,v[2] end
  elseif k=="x" or k=="lshift" or k=="rshift" then w:pulse()
  elseif k=="space" or k=="z" then w.tap=true
  elseif k:match("^[1-5]$") then w.h=tonumber(k) end
 elseif s=="lab" then
  if k=="escape" then self:home()
  elseif k=="q" or k=="e" then
   self.lab=L.new(o.seed,wrap(self.lab.level,k=="q" and -1 or 1,5))
  else self.lab:key(k) end
 elseif s=="pause" then
  if step~=0 then self.index=wrap(self.index,step,5)
  elseif k=="escape" or k=="p" then self.mode="flight"
  elseif accept then
   if self.index==1 then self.mode="flight"
   elseif self.index==2 then self:launch(w.level,w.initial,self.demo)
   elseif self.index==3 then self:sub("guide")
   elseif self.index==4 then self:sub("options")
   else self:home() end
  end
 elseif s=="guide" then
  if k=="escape" or k=="f1" or (accept and self.page==3) then self:leave()
  elseif accept then self.page=self.page+1
  else self.page=wrap(self.page,dir+step,3) end
 elseif s=="options" then
  if k=="escape" or (accept and self.index==#I.options) then self:leave()
  elseif step~=0 then self.index=wrap(self.index,step,#I.options)
  elseif dir~=0 or accept then self:option(self.index,dir==0 and 1 or dir) end
 elseif s=="report" then
  if k=="escape" then self:home()
  elseif accept then
   if w.done=="lost" then self:launch(w.level,w.initial)
   elseif w.level<5 then self:launch(w.level+1,w.score)
   else self.mode="credits" end
  end
 elseif s=="credits" and (accept or k=="escape") then self:home() end
end
function B:sim(b)
 local w=self.world
 if self.mode=="flight" then
  local x,y=self.dx or 0,self.dy or 0
  if not self.demo then
   if x~=0 and (x~=self.oldX or b>=self.nextX) then
    w:move(x,0);self.nextX=b+(x~=self.oldX and .5 or .235)
   end
   if y~=0 and (y~=self.oldY or b>=self.nextY) then
    w:move(0,y);self.nextY=b+(y~=self.oldY and .5 or .235)
   end
   self.oldX,self.oldY=x,y
  end
  w:advance(b,self.fire,self.demo)
  A.mix(w)
  A.hand(w.px,w.h,1,not w.done)
 elseif self.mode=="lab" then self.lab:advance(b) end
end
function B:report()
 local w,o=self.world,self.opt
 if self.demo then
  if w.done=="clear" and w.level<5 then self:launch(w.level+1,w.score,true)
  else self:home() end
  return
 end
 o["best"..w.skill]=math.max(w.score,o["best"..w.skill])
 if w.done=="clear" then
  o.check,o.points,o.route,o.rank=math.min(w.level+1,5),w.score,w.seed,w.skill
  if w.level==5 then o.points=w.initial end
 end
 self:save()
 self.mode="report"
end
function B:tick(dt,x,y,fire)
 self.dx,self.dy,self.fire=x,y,fire
 if A.msg then self:notice(A.msg);A.msg=nil end
 if self.toast then self.timer=self.timer-dt;if self.timer<=0 then self.toast=nil end end
 local s=self.mode
 if s=="pause" or ((s=="options" or s=="guide") and self.parent=="pause") then return end
 A.pump(dt,function(b) self:sim(b) end)
 if s=="flight" and self.world.endAt and self.world.beat>=self.world.endAt then self:report() end
end
function B:draw() I.draw(self) end
function B:quit() self:save();A.shutdown() end
return B

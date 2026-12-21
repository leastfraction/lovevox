local D=require("charts")
local V=require("interface")
local A=require("sound")
local F=require("tower")
local T=require("pilot")
local M=require("mix")
local Profile=require("profile")
local B={};B.__index=B
local wrap=D.wrap
function B.new(test,live)
 local o,c,m=Profile.load(test)
 local self=setmetatable({test=test,opt=o,checkpoint=c,song=m,timer=0},B)
 if o.full==1 and not love.window.setFullscreen(true,"desktop") then o.full=0 end
 A.init(o,test and not live)
 self:home()
 return self
end
function B:notice(s)
 self.toast,self.timer=s,2.4
end
function B:save()
 if not self.test and not Profile.write(self.opt,self.checkpoint,self.song) then self:notice("SAVE FAILED") end
end
function B:home()
 if self.studio then self.song=self.studio:copy();self:save() end
 self.mode,self.index,self.world,self.demo,self.studio="title",1,nil,false,nil
 self.frozen,self.parent,self.pilot=false,nil,false
 A.tune(self.opt.seed,"title")
 love.mouse.setVisible(false)
end
function B:start(checkpoint,demo)
 local cfg=checkpoint or self.opt
 self.mode,self.demo,self.pilot="game",demo or false,demo or false
 self.frozen,self.parent,self.side=false,nil,1
 self.roofBeat,self.wait,self.welcoming=nil,nil,false
 self.axis,self.held,self.down,self.recall=0,false,false,false
 local w=F.new(cfg.seed,cfg.skill,A.sfx,checkpoint)
 self.world=w
 A.tune(cfg.seed,"game",w.tune,nil,w.choices)
 A.mix(w)
 if checkpoint then w:say("RESUMED   /   "..cfg.deck.."F","gold",3) end
end
function B:remix(roof)
 self.mode="studio";self.studio=M.new(self.opt.seed,self.song,roof)
 self.world=nil;self.demo=false;self.pilot=false
 love.mouse.setVisible(true)
end
function B:pause()
 if self.mode~="game" then return end
 self.index,self.mode,self.frozen=1,"pause",true
 if A.source then A.source:pause() end
end
function B:sub(m)
 self.parent,self.back,self.index,self.mode=self.mode,self.index,1,m
 self.page=self.studio and 4 or 1
end
function B:option(i,d)
 local a=V.options[i]
 local k=a[2]
 if k then
  local n=a[3]==1 and 1-self.opt[k] or D.clamp(self.opt[k]+d,0,a[3])
  if k~="full" or love.window.setFullscreen(n==1,"desktop") then self.opt[k]=n end
  self:save()
 end
end
function B:select()
 local w=self.world
 w:choose(self.side)
 self.side=1;self.wait=nil
 if not self.demo then
  self.checkpoint=w:snapshot()
  self:save()
 end
end
local wasd={a="left",d="right",w="up",s="down"}
local repeatable={up=true,down=true,left=true,right=true,["["]=true,["]"]=true,["-"]=true,["="]=true}
function B:key(k,rep)
 local s,o,w=self.mode,self.opt,self.world
 if rep and ((s~="studio" and s~="options") or not repeatable[k]) then return end
 if k=="f11" then self:option(6,1);return
 elseif k=="f8" then A.record();return
 elseif k=="f7" then A.export();return
 elseif k=="f9" then
  local path=love.filesystem.getSaveDirectory():gsub("\\","/")
  if path:sub(1,1)~="/" then path="/"..path end
  love.system.openURL("file://"..path:gsub(" ","%%20"));return
 end
 local ok=k=="return" or k=="kpenter" or k=="space" or k=="z"
 if s~="studio" then k=wasd[k] or k end
 local d=k=="right" and 1 or k=="left" and -1 or 0
 local h=k=="down" and 1 or k=="up" and -1 or 0
 if s=="title" then
  local entries=V.entries(self)
  if h~=0 then self.index=wrap(self.index,#entries,h);A.sfx("menu")
  elseif d~=0 or k=="q" or k=="e" then
   if self.checkpoint and self.index==1 then self.index=2 end
   if d~=0 then o.skill=wrap(o.skill,3,d);A.sfx("menu")
   else
    o.seed=wrap(o.seed,9999,k=="q" and -1 or 1);A.tune(o.seed,"title")
   end
   self:save()
  elseif k=="tab" then self:start(nil,true)
  elseif k=="escape" then love.event.quit()
  elseif k=="f1" then self:sub("guide")
  elseif ok then
   local name=entries[self.index]
   if name=="START CLIMB" then self:start()
   elseif name=="MIXTOWER" then self:remix(false)
   elseif name=="OPTIONS" then self:sub("options")
   elseif name=="HOW TO PLAY" then self:sub("guide")
   else self:start(self.checkpoint) end
  end
 elseif s=="game" then
  if self.demo then self:home();return end
  if k=="escape" or k=="p" or k=="f1" then
   self:pause()
   if k=="f1" then self:sub("guide") end
  elseif w.choosing then
   if d~=0 or h~=0 then self.side=3-self.side;A.sfx("menu")
   elseif (ok and w.beat-self.wait>.56) or k=="return" then self:select() end
  elseif ok or k=="up" then w:jump() end
 elseif s=="studio" then
  if k=="escape" then self:home()
  elseif k=="f1" then self:sub("guide")
  else self.studio:key(k) end
 elseif s=="pause" then
  if k=="escape" or k=="p" or (ok and self.index==1) then
   self.mode,self.frozen="game",false
  elseif h~=0 then self.index=wrap(self.index,#V.pause,h)
  elseif ok then
   if self.index==2 then self:sub("guide")
   elseif self.index==3 then self:sub("options")
   elseif self.index==4 then self:start()
   else self:home() end
  end
 elseif s=="options" or s=="guide" then
  if k=="escape" or k=="f1" or ok and (s=="guide" or self.index==#V.options) then
   self.mode,self.index=self.parent,self.back
  elseif s=="guide" then self.page=wrap(self.page,4,h+d)
  elseif h~=0 then self.index=wrap(self.index,#V.options,h)
  elseif d~=0 or ok then self:option(self.index,ok and 1 or d);if not self.frozen then A.sfx("menu") end end
 elseif s=="roof" then
  if k=="escape" or self.demo then self:home()
  elseif ok and self.welcoming then
   if A.beat-self.roofBeat>.5 then self.welcoming=false end
  elseif ok then self:remix(true) end
 end
end
function B:finish()
 local o,w=self.opt,self.world
 -- Save on touchdown, even if the player leaves during the two-bar cheer.
 self.mode,self.roofBeat,self.welcoming="roof",w.beat,true
 if self.demo then return end
 local idx="best"..w.skill
 local t=math.floor(w.time*100+.5)
 o["high"..w.skill]=math.max(o["high"..w.skill],w.score)
 o[idx]=o[idx]==0 and t or math.min(o[idx],t)
 o.wins=o.wins+1
 self.song={pattern=D.copy(w.tune),choices=D.copy(w.choices),key=A.tonic,tempo=138,seed=w.seed}
 self.checkpoint=nil;self:save()
end
function B:sim(b)
 local w=self.world
 if self.mode=="game" then
  w.offset=A.source and self.opt.sync*.01*A.bpm/60 or 0
  if self.pilot then w:tick(.01,b,T.drive(w,A.bpm))
  else w:tick(.01,b,self.axis,self.held,self.down) end
  if w.choosing then
   self.wait=self.wait or b
   if self.pilot then
    if b-self.wait>1 then self.side=w.choosing%2+1 end
    if b-self.wait>3 then self:select() end
   end
  elseif w.finished then self:finish()
  elseif self.recall and w.level<w.deck then
   w.recall=w.recall+.01
   if w.recall>=.68 then w:recallDeck();w.recall=0 end
  else w.recall=0 end
  A.mix(w,self.side)
 elseif self.mode=="roof" then
  if self.welcoming then
   w:tick(.01,b,0,false,false) -- continue particles, freeze the climb timer
   if b-self.roofBeat>=8 then self.welcoming=false end
  end
  A.mix(w)
 end
end
function B:tick(dt,x,held,down,recall)
 if A.msg then self:notice(A.msg);A.msg=nil end
 self.timer=self.timer-dt
 if self.frozen then return end
 self.axis,self.held,self.down,self.recall=x or 0,held or false,down or false,recall or false
 A.pump(dt,function(b) self:sim(b) end)
 if self.mode=="roof" and self.demo and A.beat-self.roofBeat>24 then self:home() end
end
function B:draw() V.draw(self) end
function B:quit()
 if self.studio then self.song=self.studio:copy() end
 self:save();A.shutdown()
end
return B

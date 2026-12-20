local F=require("flight")
local D=require("charts")
local P=require("pixel")
local A=require("radio")
local Map=require("coast")
local O=require("ocean")
local M=require("menu")
local Profile=require("profile")
local Demo=require("autopilot")
local G={}
G.__index=G

local all={true,true,true,true,true,true}
local function pulse(s,text) s.toast,s.toastTime=text,2.4 end
function G.new(testing)
    local s=setmetatable({testing=testing,t=0,acc=0,toastTime=0,mode="",pad=false},G)
    Profile.load(s)
    if testing then
        s.fm,s.best,s.check=984,{0,0,0},nil
        s.opt={cga=0,music=8,effects=8,full=0,integer=0,diff=2,shake=1,sight=1}
    end
    s.cover=Map.make(1234,1)
    if s.opt.full==1 and not love.window.setFullscreen(true,"desktop") then s.opt.full=0 end
    A.init(s.opt,testing)
    s:title()
    return s
end
function G:screen(mode,list)
    self.mode,self.index,self.list=mode,1,list or {}
    self.pending=false
    self.acc=0
end
function G:title()
    self.run,self.world,self.parent=nil,nil,nil
    self.idle=0
    local list={"NEW BROADCAST","FLIGHT GUIDE","MIXING DESK","OPTIONS","QUIT"}
    if self.check then table.insert(list,1,"CONTINUE  /  "..self.check.stage) end
    self:screen("title",list)
    A.tune(self.fm,1)
end
-- Attract mode plays the same chart rules, in a separate unsaved run.
function G:demo()
    self.demoIndex=(self.demoIndex or 0)%4+1
    local run=D.run(self.fm,2)
    run.stage=({1,3,2,4})[self.demoIndex]
    self.world=F.new(run,A.sfx)
    O.attach(self.world)
    self.world:launch(1)
    self:screen("demo")
    A.tune(run.fm,run.stage)
end
function G:encore()
    local r=self.run
    r.loop,r.stage,r.mods,r.discs=r.loop+1,1,{},0
    r.lives=math.min(3,r.lives)
    r.fm=880+(r.fm-880+73)%200
    self:start(r)
end
function G:start(run)
    self.check=Profile.copy(run)
    self.run=Profile.copy(run)
    self.fm=run.fm
    self.world=F.new(self.run,A.sfx)
    O.attach(self.world)
    Profile.save(self)
    A.tune(run.fm,run.stage)
    self:screen("play")
end
function G:pause()
    self:screen("pause",{"RESUME","FLIGHT GUIDE","OPTIONS","RETURN TO TITLE"})
end
function G:back()
    if self.parent=="pause" then
        local i=self.parentIndex
        self:pause()
        self.index=i
    else
        local idx=self.parentIndex or 1
        self:title()
        self.index=math.min(idx,#self.list)
    end
    self.parent,self.parentIndex=nil,nil
    Profile.save(self)
end
function G:retune(delta)
    self.fm=880+(self.fm+delta-880)%200
    A.tune(self.fm,self.mode=="mix" and self.deck or 1)
end
function G:fullscreen()
    local want=not love.window.getFullscreen()
    if love.window.setFullscreen(want,"desktop") then self.opt.full=want and 1 or 0 end
    Profile.save(self)
end
function G:option(d)
    local k=({"diff","music","effects","sight","shake","integer","full","cga","back"})[self.index]
    local o=self.opt
    if k=="diff" then o.diff=(o.diff-1+d)%3+1
    elseif k=="music" or k=="effects" then o[k]=D.clamp(o[k]+d,0,10)
    elseif k=="full" then self:fullscreen()
    elseif k=="back" then return self:back()
    else o[k]=1-o[k] end
end
function G:confirm()
    local a=self.list[self.index]
    local mode=self.mode
    A.sfx("go")
    if mode=="clear" then
        if self.run.stage==5 then self:title()
        else
            local r=self.run
            r.mods[self.world.choices[self.index]]=true
            r.stage=r.stage+1
            r.lives=math.min(9,r.lives+1)
            self:start(r)
        end
    elseif mode=="loss" then
        if self.index==1 then self:start(self.check) else self:title() end
    elseif mode=="options" then self:option(1)
    elseif mode=="replace" then
        if self.index==1 then self:title() else self:start(D.run(self.fm,self.opt.diff)) end
    elseif a=="FLIGHT GUIDE" or a=="OPTIONS" or a=="MIXING DESK" then
        self.parent,self.parentIndex=mode,self.index
        if a=="FLIGHT GUIDE" then self.page=1;self:screen("guide")
        elseif a=="OPTIONS" then
            self:screen("options",{"NEW GAME MODE","MUSIC","EFFECTS","BOMB SIGHT","SCREEN SHAKE","INTEGER SCALE","FULLSCREEN","CGA COLOURS","BACK"})
        else
            self.deck=1
            self.channels={true,true,true,true,true,true}
            self.sub,self.hurt=false,false
            self:screen("mix")
            A.tune(self.fm,self.deck)
        end
    elseif a=="NEW BROADCAST" then
        if self.check then self:screen("replace",{"KEEP CHECKPOINT","START NEW RUN"})
        else self:start(D.run(self.fm,self.opt.diff)) end
    elseif a=="RESUME" then self:screen("play")
    elseif a=="RETURN TO TITLE" then self:title()
    elseif a=="QUIT" then love.event.quit()
    elseif mode=="title" and self.check then self:start(self.check) end
end
function G:key(key,repeatKey)
    local mode=self.mode
    self.idle=0
    local enter=key=="return" or key=="kpenter" or key=="space" or key=="z"
    local back=key=="escape"
    local dx=(key=="left" or key=="a") and -1 or (key=="right" or key=="d") and 1 or 0
    local dy=(key=="up" or key=="w") and -1 or (key=="down" or key=="s") and 1 or 0
    if repeatKey and (mode=="play" or dx==0 and dy==0) then return end
    if key=="f4" then self.opt.cga=1-self.opt.cga;Profile.save(self);return
    elseif key=="f11" then self:fullscreen();return
    elseif key=="f8" then A.record();return
    elseif key=="f9" then
        local path=love.filesystem.getSaveDirectory():gsub("\\","/")
        if path:sub(1,1)~="/" then path="/"..path end
        love.system.openURL("file://"..path:gsub(" ","%%20"))
        return
    elseif key=="m" then
        self.muted=not self.muted
        love.audio.setVolume(self.muted and 0 or 1)
        return
    end
    if mode=="demo" then self:title();return
    elseif mode=="title" and key=="tab" then self:demo();return
    elseif mode=="clear" and self.world.level==5 and key=="x" then self:encore();return end
    if mode=="play" then
        local w=self.world
        if back or key=="p" then self:pause()
        elseif w.state=="dock" and (enter or dx~=0 or dy~=0) then w:launch(dx==-1 and -1 or 1)
        elseif w.state=="live" and w.fanfare==0 then
            if key=="h" then w:recall()
            elseif key=="b" or key=="x" then self.pending=true end
        end
        return
    elseif mode=="guide" then
        if back or enter and self.page==3 then self:back()
        elseif enter or dx~=0 or dy~=0 then self.page=(self.page-1+(enter and 1 or dx+dy))%3+1; A.sfx("menu") end
        return
    elseif mode=="mix" then
        local stem=tonumber(key)
        if key=="f7" then A.export()
        elseif back then self:back()
        elseif dx~=0 then self:retune(dx)
        elseif dy~=0 then self.deck=(self.deck-1+dy)%5+1;A.tune(self.fm,self.deck)
        elseif key=="z" then self.sub=not self.sub
        elseif key=="x" then self.hurt=not self.hurt
        elseif stem and stem>=1 and stem<=6 then self.channels[stem]=not self.channels[stem] end
        return
    end
    if back or key=="p" and mode=="pause" then
        if mode=="options" then self:back()
        elseif mode=="pause" then self:screen("play")
        elseif mode=="replace" or mode=="loss" then self:title()
        elseif mode=="title" then self.index=#self.list end
    elseif enter then self:confirm()
    elseif dx~=0 and mode=="title" then self:retune(dx)
    elseif dx~=0 and mode=="options" then self:option(dx);A.sfx("menu")
    elseif dy~=0 and #self.list>0 then
        self.index=(self.index-1+dy)%#self.list+1
        A.sfx("menu")
    end
end
function G:soundState()
    local w=self.world
    if self.mode=="mix" then A.mix(self.channels,self.sub,self.hurt,false,false)
    elseif w then
        local playing=(self.mode=="play" or self.mode=="demo") and w.state=="live" and w.fanfare==0
        A.mix(w.voices,playing and w.p.y>=D.sea,playing and w.critical,playing and w.boss~=nil,
            self.mode=="pause" or self.mode=="guide" or self.mode=="options" or w.state=="sunk")
    else A.mix(all,false,false,false,self.mode=="options" or self.mode=="guide") end
end
function G:tick(dt,k)
    self.t=self.t+dt
    self.toastTime=self.toastTime-dt
    if A.msg then pulse(self,A.msg);A.msg=nil end
    if self.mode=="title" and not A.file then
        self.idle=self.idle+dt
        if self.idle>=32 then self:demo() end
    end
    local demo=self.mode=="demo"
    if self.mode=="play" or demo then
        self.acc=self.acc+math.min(dt,.15)
        local w=self.world
        w.beat,w.pad=A.audibleBeat(),self.pad
        while self.acc>=D.step do
            self.acc=self.acc-D.step
            if demo then k=Demo.fly(w,w.level==1 and "show" or nil) else k.drop=self.pending end
            self.pending=false
            w:step(D.step,k)
            if demo and (w.t>27 or w.state=="clear" or w.state=="loss") then
                self:title()
                break
            elseif w.state=="loss" or w.state=="clear" then
                local r=self.run
                self.best[r.diff]=math.max(self.best[r.diff],r.score)
                if w.state=="loss" then self:screen("loss",{"RETRY STAGE","TITLE"})
                elseif w.level==5 then
                    self.check=nil
                    self:screen("clear")
                else
                    local list={}
                    for j=1,3 do list[j]=D.mods[w.choices[j]][1] end
                    self:screen("clear",list)
                end
                Profile.save(self)
                break
            end
        end
    end
    self:soundState()
    A.pump()
end
function G:draw()
    P.classic=self.opt.cga==1
    if self.world and self.mode~="options" and self.mode~="guide" then
        O.draw(self.world,A,self.opt,self.pad,self.mode~="play")
    end
    M.draw(self)
    if P.classic then P.fourInks() end
end
function G:quit()
    Profile.save(self)
    A.shutdown()
end
return G

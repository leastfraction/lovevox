-- One fixed, cyclic strip of ocean. x wraps, the sea surface divides fire.
local D=require("charts")
local R=require("sunvox.rng")
local clamp,sign,sea,home=D.clamp,D.sign,D.sea,D.home
local cos,sin,pi,floor,abs,sqrt=math.cos,math.sin,math.pi,math.floor,math.abs,math.sqrt
local insert,remove=table.insert,table.remove
local F={}
F.__index=F
local function side(y) return y<sea and -1 or 1 end
local function approach(v,to,step)
    return v+clamp(to-v,-step,step)
end
local function object(x,y,vx,vy,life,kind)
    return {x=x,y=y,vx=vx,vy=vy,life=life,kind=kind}
end

function F:delta(x,base)
    return (x-base+self.width*.5)%self.width-self.width*.5
end
function F:near(a,b,r)
    local dx,dy=self:delta(a.x,b.x),a.y-b.y
    return dx*dx+dy*dy<=r*r
end
function F:bed(x) return self.ground[floor(x)%self.width] end
function F:sound(name,k)
    if self.audio then self.audio(name,k) end
end
function F:notice(text,dur,col)
    self.message,self.timeMsg,self.ink=text,dur or 1.4,col
end
function F:points(n,x,y,word)
    self.run.score=self.run.score+n
    insert(self.pop,{x=x,y=y,life=1.02,label=word or ("+"..n)})
end
function F:ring(x,y,size,kind,dur)
    insert(self.rings,{x=x,y=y,r=size,kind=kind,t=0,dur=dur or .4})
end
function F:spray(x,y,n,kind,power)
    local r=self.fx
    for i=1,n do
        local a,v=r:range(0,pi*2),r:range(7,power or 54)
        local b=object(x,y,cos(a)*v,sin(a)*v,r:range(.14,.65),kind)
        if kind=="foam" then b.vy=-abs(b.vy)-8; b.life=b.life+.12 end
        if kind=="air" then b.vy=-abs(b.vy) end
        b.size=r:int(1,3)
        insert(self.bits,b)
    end
end
function F:blast(x,y,big)
    self:spray(x,y,big and 48 or 18,"hot",big and 103 or 67)
    self:ring(x,y,big and 39 or 18,"boom",big and .49 or .27)
    self.shake=math.max(self.shake,big and 3 or 1.25)
    self:sound(big and "boom" or "pop")
end

-- A new chart is made from the station frequency. Cosmetic streams never
-- consume a number from the placement or combat streams.
local function minGuard(i,width,n,r)
    return 245+(width-490)*((i-.5)/n)+r:int(-52,52)
end
function F.new(run,audio)
    local s=setmetatable({},F)
    local lev=run.stage
    local ch=D.charts[lev]
    local root=R.newStream(D.seed(run.fm,lev))
    local r=root:child("map")
    s.rng,s.fx=root:child("combat"),root:child("sea spray")
    s.audio,s.run,s.ch,s.level,s.diff=audio,run,ch,lev,run.diff
    s.encore=math.min(run.loop,4)
    local layout,variation={},root:child("route")
    for i,shape in ipairs(ch.layout) do layout[i]=shape end
    local spacing=331
    if run.fm~=984 or run.loop>0 then
        if lev>1 or run.loop>0 then variation:shuffle(layout) end
        spacing=variation:int(298,389)
    end
    s.width=(#layout+1)*spacing
    s.t,s.startScore,s.airtime,s.nLaunch,s.casualties,s.kills=0,run.score,0,0,0,0
    s.cam=home-156
    s.maxhp=({7,5,4})[s.diff]+(run.mods[4] and 2 or 0)
    s.maxammo=({84,54,42})[s.diff]
    s.maxbomb=4+(run.mods[3] and 2 or 0)
    s.p={x=home,y=sea-12,dir=1,vx=0,vy=0,pitch=0,inv=0,shots=0}
    s.ground,s.posts,s.enemies,s.mines,s.discs={},{},{},{},{}
    s.shots,s.bombs,s.bits,s.rings,s.pop={},{},{},{},{}
    s.pending,s.voices,s.collected,s.shake,s.timeMsg,s.flash=0,{},0,0,0,0
    s.fanfare,s.critical,s.dealt=0,false,0
    local theta={}
    for i=1,5 do theta[i]=r:range(0,2*pi) end
    for x=0,s.width-1 do
        local v=2*pi*x/s.width
        local y=219+7*sin(6*v+theta[1])+5*sin(13*v+theta[2])+3*sin(27*v+theta[3])
              +1.8*sin(42*v+theta[4])+sin(99*v+theta[5])
        s.ground[x]=clamp(floor(y+.5),201,232)
    end
    for i,layout in ipairs(layout) do
        local x=home+i*spacing+r:int(-40,40)
        for j=1,#layout do
            local sd=layout:sub(j,j)=="A" and -1 or 1
            local hp= (lev<3 and 4 or 5)+(s.diff==3 and 1 or 0)
            local post={x=x,y=sea+sd*r:int(24,37),sd=sd,hp=hp,maxhp=hp,
                id=#s.posts+1,cool=r:range(.95,1.5),flash=0}
            insert(s.posts,post)
        end
    end
    s.pending=#s.posts
    -- Each side of a twin transmits a different part.
    local voices={}
    for i=1,#s.posts do voices[i]=i end
    if lev>1 then r:shuffle(voices) end
    for i,p in ipairs(s.posts) do p.voice=voices[i] end
    local guards=ch.patrols+s.diff-2+s.encore
    for i=1,guards do
        local sd=i%2==0 and -1 or 1
        local hunter=(lev>=4 or s.encore>0) and i%3==1
        local e={x=(home+minGuard(i,s.width,guards,r))%s.width,sd=sd,
                 y=sea+sd*r:int(40,70),vy=0,dir=r:chance(.5) and -1 or 1,
                 hp=hunter and 4 or 2,phase=r:range(0,pi*2),hunter=hunter,
                 cool=r:range(.85,2),flash=0,stun=0,turn=0}
        insert(s.enemies,e)
    end
    for i=1,ch.mines do
        local x=home+214+(i-.5)*(s.width-428)/ch.mines+r:int(-37,37)
        local sd=(lev>=3 and i%3==0) and -1 or 1
        insert(s.mines,{x=x,y=sea+sd*r:int(46,75),sd=sd,hp=1,phase=i})
    end
    for i=1,3 do
        local x=home+i*s.width/4+r:int(-39,39)
        local y=(i%2==1) and s:bed(x)-18 or 27
        for _,m in ipairs(s.mines) do if abs(m.x-x)<48 and abs(m.y-y)<40 then x=x+65 end end
        insert(s.discs,{x=x,y=math.min(y,s:bed(x)-14),phase=i})
    end
    s.choices={}
    for i=1,#D.mods do if not run.mods[i] then insert(s.choices,i) end end
    root:child("refit"):shuffle(s.choices)
    s:dock(true)
    return s
end

function F:dock(first)
    local p=self.p
    self.state="dock"
    p.ammo=self.maxammo
    self.shots,self.bombs={},{}
    p.x,p.y,p.dir,p.pitch,p.vx,p.vy=home,sea-13,1,0,0,0
    p.hp,p.bombs,p.fuel=self.maxhp,self.maxbomb,100
    p.boost,p.auto,p.inv,p.fire,p.fuse,p.pulse,p.lock,p.drip=false,false,0,0,0,0,0,0
    self.critical,self.flash,self.timeMsg=false,0,0
    if not first then self:sound("dock") end
end
function F:launch(dir)
    if self.state~="dock" then return end
    self.nLaunch=self.nLaunch+1
    local p=self.p
    self.state="live"
    p.dir,p.vx,p.vy,p.inv,p.lock=dir,dir*80,-56,1.6,.53
    self:spray(p.x,sea,19,"foam",67)
    self:sound("launch")
end
function F:recall()
    if self.state~="live" then return end
    local p=self.p
    p.auto=not p.auto
    if p.auto then
        p.dir=sign(self:delta(home,p.x))
        p.lock=0
        self:sound("home")
    end
    self.timeMsg=0
end
function F:hit(cause,fatal)
    local p=self.p
    if (p.inv>0 and not fatal) or self.state~="live" or self.fanfare>0 then return end
    p.hp=fatal and 0 or p.hp-1
    self.dealt=self.dealt+1
    p.inv=1.3
    self.flash=.25
    self.shake=3.5
    self:spray(p.x,p.y,15,"hot",90)
    if p.hp<=0 then
        self.run.lives=self.run.lives-1
        self.casualties=self.casualties+1
        self:blast(p.x,p.y,true)
        self.state,self.wait,self.cause="sunk",2.1,cause
        self:sound("sink")
        self.shots,self.bombs={},{}
    else
        self:sound("damage")
        if p.hp<=2 then self:notice("HULL CRITICAL   "..(self.pad and "Y" or "H").." / HOME",1.9,"pink") end
    end
end
function F:endSong()
    if self.fanfare>0 then return end
    self.fanfare=self.level==5 and 3.5 or 2.5
    self.shots,self.bombs={},{}
    self:notice("ON AIR   /   "..self.ch.song,self.fanfare,"sun")
    self:sound("clear")
end
function F:report()
    local r=self.run
    self.bonus=r.lives*100+self.collected*150+math.max(0,800-10*floor(self.airtime))
    self.rank=(self.collected==3 and self.casualties==0 and self.dealt<=1) and "S"
       or (self.casualties==0 and self.dealt<=3) and "A" or self.casualties<=1 and "B" or "C"
    r.score=r.score+self.bonus
    self.state="clear"
end
function F:breakPost(a,n)
    if a.hp<=0 then return end
    a.hp=math.max(0,a.hp-n)
    a.flash=.09
    if a.hp>0 then self:spray(a.x,a.y,4,"hot",39); self:sound("tap"); return end
    self.pending=self.pending-1
    self.voices[a.voice]=true
    self:blast(a.x,a.y,true)
    local award=n>=9 and 750 or 500
    self:points(award,a.x,a.y,"+"..award.."  "..D.voices[a.voice])
    self:sound("tune",a.voice)
    if self.run.mods[5] then self.p.hp=math.min(self.maxhp,self.p.hp+1) end
    for _,b in ipairs(self.shots) do
        if b.foe and self:near(b,a,97) then b.life=0 end
    end
    if self.pending==0 then
        if self.level==5 then
            local hp=({20,31,42})[self.diff]+self.encore*5
            self.boss={x=self.p.x+self.p.dir*237,y=sea+38,dir=-self.p.dir,hp=hp,maxhp=hp,
                       t=0,flash=0,sd=1,cool=2,flip=5,vx=0}
            self.p.bombs=self.maxbomb
            self.p.ammo=self.maxammo
            self.p.hp=math.min(self.maxhp,self.p.hp+2)
            self:notice("DEAD AIR   /   SHOOT THE EYE",2.8,"pink")
            self:sound("boss")
        else self:endSong() end
    end
end
function F:hitBoss(n)
    local a=self.boss
    if not a or a.hp<=0 then return end
    self:spray(a.x,a.y,7,"hot",75)
    a.hp=math.max(0,a.hp-n)
    a.flash=.1
    self:sound("tap")
    if a.hp<=0 then
        self:points(3500,a.x,a.y)
        self:blast(a.x,a.y,true)
        self:blast(a.x-21*a.dir,a.y-9,true)
        self:blast(a.x-41*a.dir,a.y+7,true)
        self:endSong()
    end
end
function F:kill(e,isMine)
    if e.dead then return end
    e.hp,e.dead=0,true
    self:blast(e.x,e.y,false)
    self:points(isMine and 60 or (e.hunter and 250 or 125),e.x,e.y)
    if not isMine then self.kills=self.kills+1 end
end
function F:onBeat()
    local b=self.beat or self.t*self.ch.bpm/60
    return abs(b-floor(b+.5))<.18
end
function F:wave()
    local p=self.p
    self:spray(p.x,sea,18,"foam",69)
    self:sound(p.y>=sea and "dive" or "rise")
    if p.pulse>0 or abs(p.vy)<39 or p.auto then return end
    p.pulse=1.1
    local o={x=p.x,y=sea}
    local rad=self.run.mods[2] and 102 or 51
    -- No beat is required for defence. A timed breach returns six rounds.
    if self:onBeat() then
        local gain=math.min(6,self.maxammo-p.ammo)
        p.ammo=p.ammo+gain
        self:sound("downbeat")
        self:ring(o.x,o.y,rad+9,"gold",.53)
        if gain>0 then self:points(0,o.x,o.y-13,"ON BEAT  +"..gain.." GUN") end
    end
    self:ring(o.x,o.y,rad,"sonic",.48)
    local deflect=0
    for _,b in ipairs(self.shots) do
        if b.foe and b.life>0 and self:near(b,o,rad+8) then
            b.foe,b.vx,b.vy,b.life,b.parry=false,-b.vx*1.8,-b.vy*1.8,1.4,true
            deflect=deflect+1
        end
    end
    if deflect>0 then self:points(50*deflect,o.x,o.y,"PARRY +"..50*deflect) end
    for _,a in ipairs(self.enemies) do
        if not a.dead and self:near(a,o,rad) then
            a.stun=1.45
            a.hp=a.hp-1
            if a.hp<=0 then self:kill(a) end
        end
    end
    for _,m in ipairs(self.mines) do if not m.dead and self:near(m,o,rad) then self:kill(m,true) end end
    self:sound("wave")
end

-- Both weapons share the horizon rule. The ballistic marker uses precisely
-- the equation of motion of the charge, including inherited momentum.
function F:arc()
    local p=self.p
    local sd=side(p.y)
    local vx=p.vx*.77
    local vy=p.vy*.18-sd*14
    local t=(sd*vy+sqrt(vy*vy+420*abs(p.y-sea)))/210
    return p.x+vx*t,t,vx,vy,sd
end
function F:locked(x,sd)
    for _,a in ipairs(self.posts) do
        if a.hp>0 and sd==a.sd and abs(self:delta(a.x,x))<=34 then return true end
    end
    local a=self.boss
    return a and a.hp>0 and sd==side(a.y) and abs(self:delta(a.x,x))<=43
end
function F:drop()
    local p=self.p
    if self.state~="live" or p.fuse>0 or p.auto or self.fanfare>0 then return end
    if p.bombs<=0 then self:notice("NO CHARGES   "..(self.pad and "Y" or "H").." / HOME",1.2); return end
    local x,t,vx,vy,sd=self:arc()
    local b=object(p.x,p.y,vx,vy,t,"bomb")
    b.sd,b.target=sd,x
    p.bombs,p.fuse=p.bombs-1,.32
    insert(self.bombs,b)
    self:sound("drop",sd)
end
function F:explode(b)
    b.x,b.y=b.target,sea
    self:blast(b.x,b.y,false)
    self:spray(b.x,b.y,20,"foam",75)
    self:ring(b.x,b.y,36,"sonic",.3)
    local boss=self.boss
    if boss and side(boss.y)==b.sd and abs(self:delta(boss.x,b.x))<=43 then self:hitBoss(6) end
    for _,a in ipairs(self.posts) do
        if b.sd==a.sd and abs(self:delta(a.x,b.x))<=34 then self:breakPost(a,9) end
    end
    for _,e in ipairs(self.enemies) do
        if not e.dead and self:near(e,b,46) then self:kill(e) end
    end
    for _,m in ipairs(self.mines) do
        if not m.dead and self:near(m,b,55) then self:kill(m,true) end
    end
    for _,shot in ipairs(self.shots) do if shot.foe and self:near(shot,b,49) then shot.life=0 end end
end
function F:fire()
    local p=self.p
    if p.ammo<=0 then return end
    p.ammo=p.ammo-1
    if p.ammo==0 then self:notice("GUN EMPTY   /   RECALL OR DIVE ON BEAT",1.8,"sun") end
    local angle=p.pitch
    -- A shallow cone helps line up tiny targets without taking over steering.
    local best=999
    local function aim(a)
        local dx,dy=self:delta(a.x,p.x)*p.dir,a.y-p.y
        if dx<1 or dx>238 or side(a.y)~=side(p.y) then return end
        local diff=math.atan2(dy,dx)-p.pitch
        local dist=math.abs(diff)*240+dx*.43
        if abs(diff)<.235 and dist<best then angle,best=p.pitch+diff,dist end
    end
    for _,a in ipairs(self.posts) do if a.hp>0 then aim(a) end end
    if self.boss then aim(self.boss) end
    for _,e in ipairs(self.enemies) do if not e.dead then aim(e) end end
    for _,m in ipairs(self.mines) do if not m.dead then aim(m) end end
    local function bullet(a)
        local x,y=cos(a)*p.dir,sin(a)
        local b=object(p.x+x*9,p.y+y*9,x*337,y*337,.86,"shot")
        b.sd=side(p.y)
        insert(self.shots,b)
    end
    bullet(angle)
    p.shots=p.shots+1
    if self.run.mods[1] and p.shots%3==0 then bullet(angle-.15);bullet(angle+.15) end
    p.fire=.132
    self:sound("gun")
end
function F:enemyFire(e,offset,v)
    local p=self.p
    local dx=self:delta(p.x,e.x)+p.vx*.17
    local dy=p.y-e.y+p.vy*.16
    local a=math.atan2(dy,dx)+offset
    local b=object(e.x,e.y,cos(a)*v,sin(a)*v,2.55,"shot")
    b.foe,b.sd=true,side(e.y)
    insert(self.shots,b)
    if offset==0 then self:sound("enemy") end
end
function F:updateShots(dt)
    local shots=self.shots
    for i=#shots,1,-1 do
        local b=shots[i]
        b.x,b.y,b.life=(b.x+b.vx*dt)%self.width,b.y+b.vy*dt,b.life-dt
        if b.y>self:bed(b.x) or b.y<0 or (not b.parry and side(b.y)~=b.sd) then b.life=0 end
        if b.life>0 and b.foe then
            if self:near(b,self.p,6) then b.life=0;self:hit("FLAK") end
        elseif b.life>0 then
            local damage=b.parry and 3 or 1
            for _,a in ipairs(self.posts) do
                if a.hp>0 and self:near(a,b,12) then
                    self:breakPost(a,damage); b.life=0; break
                end
            end
            if b.life>0 and self.boss and self:near(self.boss,b,15) then
                self:hitBoss(damage); b.life=0
            end
            if b.life>0 then
                for _,e in ipairs(self.enemies) do
                    if not e.dead and self:near(e,b,10) then
                        e.hp,e.flash=e.hp-damage,.08
                        if e.hp<=0 then self:kill(e) else self:spray(b.x,b.y,5,"hot"); self:sound("tap") end
                        b.life=0;break
                    end
                end
            end
            if b.life>0 then
                for _,m in ipairs(self.mines) do
                    if not m.dead and self:near(m,b,8) then self:kill(m,true); b.life=0;break end
                end
            end
        end
        if b.life<=0 then remove(shots,i) end
        if self.state~="live" or self.fanfare>0 then return end
    end
    local bombs=self.bombs
    for i=#bombs,1,-1 do
        local b=bombs[i]
        b.life=b.life-dt
        b.vy=b.vy-210*b.sd*dt
        b.x,b.y=b.x+b.vx*dt,b.y+b.vy*dt
        if b.life<=0 then self:explode(b); remove(bombs,i) end
    end
end

function F:enemiesStep(dt)
    local p=self.p
    local sd=side(p.y)
    local pressure=({.68,1,1.28})[self.diff]+.125*self.encore
    local speed=90+7*self.level+11*(self.diff-2)
    for _,a in ipairs(self.posts) do
        a.flash=a.flash-dt
        if a.hp>0 then
            local dx=abs(self:delta(p.x,a.x))
            if dx<210 and sd==a.sd then
                a.cool=a.cool-dt*pressure
                if a.cool<=0 then
                    self:enemyFire(a,0,speed)
                    if self.level>=3 then
                        self:enemyFire(a,.29,speed)
                        self:enemyFire(a,-.29,speed)
                    end
                    a.cool=2.7-.19*self.level
                end
            else a.cool=math.max(a.cool,.66) end
            if self:near(a,p,13) then self:hit("AERIAL STRIKE"); if self.state~="live" then return end end
        end
    end
    for _,e in ipairs(self.enemies) do
        if not e.dead then
            e.stun,e.flash,e.turn=e.stun-dt,e.flash-dt,e.turn-dt
            local dx=self:delta(p.x,e.x)
            local awake=abs(dx)<248 and (sd==e.sd or e.hunter)
            if e.stun<=0 then
                local seek=sea+e.sd*(54+sin(self.t*2+e.phase)*24)
                if awake then
                    if dx*e.dir< -48 and e.turn<0 then e.dir=-e.dir; e.turn=1.7 end
                    seek=p.y+sin(self.t*2.5+e.phase)*14
                    if not e.hunter then seek=sea+e.sd*clamp(e.sd*(seek-sea),14,88) end
                    if sd==side(e.y) then
                        e.cool=e.cool-dt*pressure
                        if e.cool<=0 then
                            self:enemyFire(e,0,speed+10)
                            e.cool=2.05+self.rng:float()*.6-self.level*.105
                        end
                    end
                else e.cool=math.max(e.cool,.58) end
                e.vy=approach(e.vy,clamp((seek-e.y)*2,-49,49),dt*135)
                e.y=clamp(e.y+e.vy*dt,14,self:bed(e.x)-10)
                e.x=(e.x+e.dir*dt*((e.hunter and 87 or 55)+4*self.level))%self.width
                if self:near(p,e,11) then
                    self:hit("INTERCEPTOR")
                    if self.state~="live" then return end
                    self:kill(e)
                end
            end
        end
    end
    for _,m in ipairs(self.mines) do
        if not m.dead then
            m.y=m.y+cos(self.t*2+m.phase)*8*dt
            if self:near(m,p,12) then self:kill(m,true);self:hit("DRIFT MINE") end
        end
    end
    local a=self.boss
    if a and a.hp>0 then
        a.t,a.flash,a.flip=a.t+dt,a.flash-dt,a.flip-dt
        if a.flip<=0 then
            a.sd,a.flip=-a.sd,a.hp>a.maxhp/2 and 5.1 or 3.3
            self:sound("boss")
        end
        local dx=self:delta(p.x,a.x)
        if abs(dx)>35 then a.dir=sign(dx) end
        a.vx=approach(a.vx,clamp((dx-120*a.dir)*1.7,-116,116),dt*159)
        a.x=(a.x+a.vx*dt)%self.width
        local prev=side(a.y)
        a.y=approach(a.y,sea+a.sd*(46+9*sin(self.t*2.1)),92*dt)
        if prev~=side(a.y) then self:spray(a.x,sea,42,"foam",115) end
        if abs(dx)<275 and sd==side(a.y) then
            a.cool=a.cool-pressure*dt
            if a.cool<=0 then
                for i=-2,2 do self:enemyFire(a,i*.245,speed+5) end
                a.cool=a.hp>a.maxhp/2 and 1.75 or 1.28
            end
        else a.cool=math.max(a.cool,.6) end
        if self:near(a,p,22) then self:hit("DEAD AIR") end
    end
end

function F:fly(dt,k)
    local p=self.p
    p.fire,p.inv,p.fuse,p.pulse,p.lock=p.fire-dt,p.inv-dt,p.fuse-dt,p.pulse-dt,p.lock-dt
    local was=side(p.y)
    if p.auto then
        local dx=self:delta(home,p.x)
        local dest=sea-13-66*clamp((abs(dx)-25)/164,0,1)
        p.dir=sign(dx)
        p.vx=p.dir*math.min(171,abs(dx)*4+25)
        p.vy=clamp((dest-p.y)*5,-118,118)
        p.pitch=math.atan2(p.vy,abs(p.vx))
        p.boost=false
        if abs(dx)<12 and abs(p.y-(sea-13))<14 then self:dock();return end
    else
        if k.dir~=0 and k.dir~=p.dir then
            p.dir=k.dir
            self:spray(p.x,p.y,5,was==1 and "air" or "white",31)
        end
        local v=k.v
        local boost=k.boost and p.fuel>0
        local speed=(was==1 and 78 or 90)*(boost and (self.run.mods[6] and 1.91 or 1.59) or 1)
        p.boost=boost
        if p.lock<.24 then
            p.pitch=approach(p.pitch,v*1.21,dt*5.1)
            p.vy=approach(p.vy,speed*sin(p.pitch),dt*540)
        else p.pitch=approach(p.pitch,-.53,dt*5) end
        p.vx=approach(p.vx,speed*p.dir*math.max(.43,cos(p.pitch)),dt*640)
        p.fuel=math.max(0,p.fuel-dt*(boost and not self.run.mods[6] and 3.5 or 1.49))
        if p.fuel==0 then
            self:recall()
            self:notice("DRY TANK   /   AUTO RECALL",1.5,"sun")
        end
        if k.fire and p.fire<=0 then self:fire() end
        if k.drop then self:drop() end
    end
    p.x,p.y=(p.x+p.vx*dt)%self.width,p.y+p.vy*dt
    if p.y<9 then p.y=9;p.vy=math.max(0,p.vy);p.pitch=math.max(-.08,p.pitch) end
    local ground=self:bed(p.x)
    if p.y>ground-5 then
        self:hit("REEF STRIKE")
        p.y,p.vy,p.pitch,p.lock=ground-6,-87,-.91,.64
        self:spray(p.x,p.y,17,"air")
    end
    if side(p.y)~=was then self:wave() end
    p.drip=p.drip-dt
    if p.drip<0 then
        local col=p.hp<=2 and "hot" or (side(p.y)==1 and "air" or "trail")
        local b=object(p.x-p.dir*10*cos(p.pitch),p.y-8*sin(p.pitch)+self.fx:range(-1,1),
            -p.vx*.32,(side(p.y)==1 and -13 or -3)+self.fx:range(-5,5),self.fx:range(.17,.56),col)
        b.size=self.fx:int(1,2)
        insert(self.bits,b)
        p.drip=p.boost and .015 or .029
    end
    if self.state~="live" then return end
    for _,d in ipairs(self.discs) do
        if not d.got and self:near(p,d,15) then
            d.got=true
            self.collected=self.collected+1
            self.run.discs=self.run.discs+1
            p.ammo=math.min(self.maxammo,p.ammo+18)
            p.hp,p.bombs=math.min(self.maxhp,p.hp+1),math.min(self.maxbomb,p.bombs+1)
            self:sound("disc",self.collected)
            self:ring(d.x,d.y,21,"gold")
            self:spray(d.x,d.y,21,"gold")
            self:points(250,d.x,d.y,"+250  45 RPM")
            if self.collected==3 then
                self.run.lives=math.min(9,self.run.lives+1)
                self:notice("FULL SET   /   EXTRA LIFE",2,"sun")
            end
        end
    end
end

function F:cosmetics(dt)
    self.shake=math.max(0,self.shake-dt*11)
    self.timeMsg,self.flash=self.timeMsg-dt,self.flash-dt
    for i=#self.bits,1,-1 do
        local b=self.bits[i]
        b.life=b.life-dt
        b.x,b.y=b.x+b.vx*dt,b.y+b.vy*dt
        if b.kind=="foam" or b.kind=="hot" then b.vy=b.vy+dt*204 end
        if b.kind=="foam" and b.y>sea+1 or b.life<=0 then remove(self.bits,i) end
    end
    for i=#self.rings,1,-1 do
        local r=self.rings[i]
        r.t=r.t+dt
        if r.t>=r.dur then remove(self.rings,i) end
    end
    for i=#self.pop,1,-1 do
        local a=self.pop[i]
        a.life=a.life-dt
        if a.y>22 then a.y=a.y-dt*19 end
        if a.life<=0 then remove(self.pop,i) end
    end
    local p=self.p
    local dest=p.x-240+p.dir*84
    self.cam=self.cam+self:delta(dest,self.cam)*math.min(1,dt*5.7)
end
function F:step(dt,k)
    self.t=self.t+dt
    self:cosmetics(dt)
    if self.state=="sunk" then
        self.wait=self.wait-dt
        if self.wait<0 then
            if self.run.lives>0 then self:dock() else self.state="loss" end
        end
    elseif self.state=="live" then
        if self.fanfare>0 then
            self.fanfare=self.fanfare-dt
            local p=self.p
            p.pitch=approach(p.pitch,-.3,dt*2)
            p.y=approach(p.y,31,dt*80)
            p.x=(p.x+p.dir*dt*86)%self.width
            p.vx,p.vy=86*p.dir,-30
            if self.fanfare<=0 then self:report() end
            return
        end
        self.airtime=self.airtime+dt
        self:fly(dt,k)
        if self.state~="live" then return end
        self:enemiesStep(dt)
        if self.state~="live" then return end
        self:updateShots(dt)
        self.critical=self.p.hp<=2
    end
end
return F

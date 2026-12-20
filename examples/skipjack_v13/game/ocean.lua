local D=require("charts")
local P=require("pixel")
local S=require("sprites")
local V=require("coast")
local C=P.c
local dot,box,line,edge,oval,ring=P.dot,P.box,P.line,P.edge,P.oval,P.ring
local txt,center,tag=P.text,P.center,P.tag
local sin,cos,floor,abs,max,min=math.sin,math.cos,math.floor,math.abs,math.max,math.min
local O={}
function O.attach(s)
    s.art=V.make(D.seed(s.run.fm,s.level),s.level)
end
local function radar(s)
    local w,x,y=180,150,252
    local function mx(u) return x+floor((u%s.width)*w/s.width) end
    local function my(v) return y+P.round((v-D.sea)*.093) end
    box(x-1,y-12,w+2,25,C.ink)
    box(x,y+1,w,11,C.navy)
    edge(x-2,y-13,w+4,27,C.teal)
    for i=0,w-1 do
        local d=s:bed(i/w*s.width)
        dot(x+i,my(d),C.teal)
        if i%2==0 then dot(x+i,y,C.shade) end
    end
    local l=mx(D.home)
    box(l-2,y-1,5,3,C.cyan);dot(l,y-2,C.white)
    for _,a in ipairs(s.posts) do
        local u=mx(a.x)
        line(u,y,u,y+a.sd*4,a.hp>0 and C.red or C.blue)
        box(u-1,y+a.sd*4-1,3,3,a.hp>0 and C.pink or C.aqua)
    end
    for _,b in ipairs(s.bombs) do dot(mx(b.x),my(b.y),C.white) end
    for _,d in ipairs(s.discs) do if not d.got then box(mx(d.x)-1,my(d.y),2,2,C.sun) end end
    for _,e in ipairs(s.enemies) do if not e.dead then dot(mx(e.x),my(e.y),C.hot) end end
    if s.boss and s.boss.hp>0 then P.star(mx(s.boss.x),my(s.boss.y),C.pink,3) end
    local a=mx(s.p.x)
    local b=my(s.p.y)
    box(a-1,b-1,3,3,C.foam)
    dot(a+2*s.p.dir,b,C.cream)
    line(a,239,a,241,C.foam);line(a,263,a,265,C.foam)
    for i=0,1 do
        local xx=mx(s.cam+i*480)
        box(xx,239,1,3,C.ice);box(xx,263,1,3,C.ice)
    end
end
local function status(s,A)
    local p=s.p
    box(0,235,480,35,C.black)
    line(0,235,479,235,C.teal)
    local key=C.muted
    txt("GUN",7,241,key,0)
    txt(string.format("%02d",p.ammo),24,241,p.ammo<10 and C.orange or C.cream,0)
    for j=1,6 do box(33+j*4,241,3,5,p.ammo*6/s.maxammo>j-1 and C.cream or C.slate) end
    txt(string.format("%07d",s.run.score),7,249,C.foam,1,nil,1)
    S.ship(19,262,1,0,s.t,false,0,nil,true)
    txt("X "..s.run.lives,35,261,C.cyan,0)
    txt("HULL",69,241,key,0);txt("FUEL",69,251,key,0);txt("BOMB",69,261,key,0)
    local unit=math.floor(49/s.maxhp)
    for i=1,s.maxhp do box(92+(i-1)*unit,241,unit-1,5,i>p.hp and C.slate or p.hp<=2 and C.rose or C.cyan) end
    for i=1,16 do
        box(89+3*i,251,2,5,i-1<p.fuel*.16 and (p.fuel>25 and C.ice or C.orange) or C.slate)
    end
    for i=1,s.maxbomb do
        local xx=91+(i-1)*8
        box(xx+1,261,5,5,i<=p.bombs and C.sun or C.slate)
        dot(xx+3,260,C.cream);box(xx+2,262,2,1,C.black)
    end
    radar(s)
    txt("MASTS",340,241,key,0)
    txt("DISCS",340,251,key,0)
    txt("PULSE",340,261,key,0)
    for i,a in ipairs(s.posts) do
        local xx=361+i*7
        box(xx,241,5,5,a.hp>0 and C.pink or C.cyan)
        if a.hp<=0 then box(xx+2,242,1,3,C.black) end
    end
    for i=1,3 do
        ring(362+i*8,253,2,i<=s.collected and C.sun or C.shade)
        if i<=s.collected then dot(362+i*8,253,C.orange) end
    end
    box(368,261,38,5,C.slate);box(368,261,38*(1-D.clamp(p.pulse/1.1,0,1)),5,p.pulse<=0 and (s:onBeat() and C.sun or C.cyan) or (P.classic and C.pink or C.blue))
    txt("CH "..s.level.."/5",475,241,C.foam,0,"r")
    txt(D.channel(s.run.fm),475,251,C.ice,0,"r")
    for i=1,13 do
        local v=A.scope[i*8] or .05
        local k=min(6,1+floor(abs(v)*11))
        box(425+i*3,266-k,2,k,i<9 and C.aqua or C.pink)
    end
    if not A.active then txt("NO AUDIO",475,261,C.rose,0,"r") end
end
local function motes(s,px)
    for _,b in ipairs(s.bits) do
        local k=b.kind
        local c=k=="hot" and (b.life>.35 and C.cream or b.life>.21 and C.orange or C.rose)
            or k=="foam" and (b.life>.3 and C.foam or C.aqua)
            or k=="air" and C.blue or k=="trail" and (b.life>.27 and C.cyan or C.teal)
            or k=="gold" and C.sun or C.foam
        local size=b.life>.15 and b.size or 1
        if k=="air" and b.size==3 then ring(px(b.x),b.y,1,C.ice) else box(px(b.x),b.y,size,b.life>.32 and 2 or 1,c) end
    end
    for _,a in ipairs(s.rings) do
        local q=a.t/a.dur
        local x,y=px(a.x),a.y
        local r=a.r*(1-(1-q)^2)
        local c=a.kind=="sonic" and C.cyan or a.kind=="gold" and C.sun or C.orange
        if a.kind=="boom" then
            if q<.32 then oval(x,y,r,r*.86,q<.2 and C.foam or C.sun) end
            ring(x,y,r*.77,q<.6 and C.cream or C.red,1+floor(q*4))
        end
        ring(x,y,r,q<.32 and C.white or c,1+floor(q*4))
    end
end
local function sight(s,px)
    local p=s.p
    if s.state~="live" or p.bombs<=0 or p.auto or s.fanfare>0 then return end
    local tx,t,vx,vy,sd=s:arc()
    local u=px(tx)
    local y=D.sea
    local lock=s:locked(tx,sd)
    local ink=lock and C.sun or C.sky
    for i=1,9 do
        local k=t*i/10
        local xx,yy=px(p.x+vx*k),p.y+vy*k-105*sd*k*k
        dot(xx,yy+1,C.ink);dot(xx,yy,ink)
    end
    line(u-5,y,u+5,y,C.black);line(u,y-4,u,y+4,C.black)
    P.star(u,y,ink,3)
    if lock then
        ring(u,y,6,C.sun)
        for d=-1,1,2 do P.chevron(u+13*d,y,-d,C.sun) end
        for _,a in ipairs(s.posts) do
            if a.hp>0 and a.sd==sd and abs(s:delta(a.x,tx))<=34 then
                local x=px(a.x)
                for d=-1,1,2 do
                    line(x+d*12,a.y-7,x+d*12,a.y+7,C.sun)
                    for j=-1,1,2 do line(x+d*12,a.y+j*7,x+d*9,a.y+j*7,C.sun) end
                end
            end
        end
    end
end
local function dock(s,gamepad)
    local l=s.level
    local first=s.nLaunch==0
    local y=149
    P.panel(89,y,302,68)
    local a=first and ("0"..l.."  /  "..s.ch.name) or "BACK AT THE TRAWLER"
    center(a,y+8,C.sun,1,240,1)
    center(first and s.ch.text or "HULL, FUEL AND CHARGES RESTORED.",y+21,C.foam)
    center(gamepad and "A  FIRE     B  CHARGE     Y  HOME" or "SPACE  FIRE     X  CHARGE     H  HOME",y+35,C.ice)
    center(gamepad and "PRESS A TO LAUNCH" or "ENTER TO LAUNCH",y+51,C.foam,1,240,1)
    P.chevron(164,y+54,1,C.pink);P.chevron(316,y+54,-1,C.pink)
    if first and s.run.loop>0 then
        tag("ENCORE "..s.run.loop.."  /  "..D.channel(s.run.fm).."    EXTRA HUNTERS",240,19,C.hot)
    elseif first then
        tag(l==1 and "FLIP EVERY PINK MAST TO RESTORE THE MUSIC" or "TUNE IN  /  "..s.ch.song,240,19,C.foam)
    end
end
local function guidance(s,pad)
    local p=s.p
    if s.state=="dock" then dock(s,pad);return end
    if s.state=="sunk" then
        tag("LOST TO "..s.cause,240,74,C.rose)
        tag(s.run.lives>0 and "SPARE FISH  X"..s.run.lives or "SIGNAL LOST",240,91,C.foam)
        return
    end
    if s.timeMsg>0 then tag(s.message,240,12,C[s.ink] or C.foam)
    elseif p.auto then tag(pad and "RECALL    Y / CANCEL" or "RECALL    H / CANCEL",240,12,C.cyan)
    elseif s.boss and s.boss.hp>0 then
        local a=s.boss
        tag("DEAD AIR",240,9,C.hot,0)
        box(183,17,114,5,C.black);box(184,18,112*a.hp/a.maxhp,3,C.pink)
    elseif s.level==1 and s.airtime<4.5 then
        local help=pad and "STICK STEERS  /  B" or "ARROWS STEER  /  X"
        local when=P.classic and " ON BRACKETS" or " WHEN SIGHT TURNS GOLD"
        tag(help..when,240,13,C.cream)
    elseif s.level==1 and s.airtime<9 then
        tag("DIVE TO HIT THE UNDERSIDE",240,13,C.cream)
    elseif s.level==1 and s.airtime<14 then tag(P.classic and "CROSS ON A WHITE PULSE FOR AMMO" or "CROSS ON A GOLD PULSE FOR AMMO",240,13,C.cream)
    elseif p.fuel<20 then tag("LOW FUEL",240,12,C.sun)
    end
    if s.fanfare>0 or p.auto then return end
    -- The edge finder points to the next active mast ahead. If there is
    -- only one left, it points the short way round instead.
    local best,nearest=1e5,nil
    local function consider(a)
        if a.hp<=0 then return end
        local d=s:delta(a.x,p.x)
        local k=abs(d)+(d*p.dir<0 and s.pending>1 and 245 or 0)
        if k<best then best,nearest=k,a end
    end
    for _,a in ipairs(s.posts) do consider(a) end
    if s.boss then consider(s.boss) end
    if nearest then
        local x=s:delta(nearest.x,s.cam+240)+240
        local dir=x<0 and -1 or 1
        local y=nearest.y
        if x<2 or x>477 then
            local xx=dir<0 and 8 or 471
            box(xx-6,y-6,13,13,C.black)
            P.chevron(xx-dir*2,y,dir,C.pink)
        end
    end
end
function O.draw(s,A,settings,pad,quiet)
    local t,p=s.t,s.p
    local offset=settings.shake==1 and s.shake*sin(t*271) or 0
    local cam=P.round(s.cam+offset)
    local function px(x) return P.round(240+s:delta(x,cam+240)) end
    P.limit=D.floor
    V.back(s.art,cam,t,D.sea,false)
    V.reef(s,cam)
    local home=px(D.home)
    if home>-70 and home<550 then S.base(home,t) end
    for _,a in ipairs(s.posts) do
        local x=px(a.x)
        if x>-30 and x<510 then S.mast(a,x,t) end
    end
    for _,d in ipairs(s.discs) do if not d.got then S.vinyl(px(d.x),d.y,t+d.phase) end end
    for _,m in ipairs(s.mines) do if not m.dead then S.mine(px(m.x),m.y,t) end end
    for _,e in ipairs(s.enemies) do if not e.dead then S.enemy(e,px(e.x),t) end end
    if s.boss and s.boss.hp>0 then S.boss(s.boss,px(s.boss.x),t) end
    motes(s,px)
    if settings.sight==1 then sight(s,px) end
    for _,b in ipairs(s.shots) do
        local x,y=px(b.x),b.y
        if b.foe then
            oval(x,y,4,4,C.black);oval(x,y,3,3,C.pink);box(x-1,y-1,3,3,C.foam)
        else
            line(x-b.vx*.023,y-b.vy*.023,x,y,b.parry and C.sun or C.cyan)
            box(x-1,y,3,1,C.white)
        end
    end
    for _,b in ipairs(s.bombs) do
        local x,y=px(b.x),b.y
        box(x-3,y-3,7,7,C.black);oval(x,y,2,3,C.sun)
        box(x-1,y+b.sd*3,3,1,C.white)
    end
    if s.state~="sunk" and s.state~="loss" then
        if s.level==5 and s.fanfare>0 then
            local fade=1-s.fanfare/3.5
            local target=(s.art.sun-cam*.037+42)%564-42
            if target<70 or target>410 then target=260 end
            local x=px(p.x)*(1-fade)+target*fade
            local y=p.y*(1-fade)+88*fade
            if fade<.59 then S.ship(x,y,p.dir,-.18,t,true,0)
            elseif fade<.93 then
                line(x-9*(1-fade),y,x+9*(1-fade),y,C.white)
                P.star(x,y,C.cyan,2)
            end
        else S.ship(px(p.x),P.round(p.y),p.dir,p.pitch,t,p.boost,p.inv,p.fire>.085) end
    end
    for _,a in ipairs(s.pop) do
        local x=px(a.x)
        if x>-8 and x<488 then tag(a.label,x,a.y-6,C.cream,0) end
    end
    if s.flash>0 and settings.shake==1 then edge(0,0,480,D.floor,C.rose) end
    if not quiet then guidance(s,pad) end
    P.limit=D.H
    status(s,A)
end
return O

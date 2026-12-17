local P=require("pixel")
local D=require("charts")
local S=require("sprites")
local V=require("coast")
local K=require("cover")
local A=require("radio")
local C=P.c
local dot,box,line,edge,oval,ring=P.dot,P.box,P.line,P.edge,P.oval,P.ring
local txt,center,tag=P.text,P.center,P.tag
local sin,cos,floor,abs=math.sin,math.cos,math.floor,math.abs
local M={}
local function selection(s,i,y,w)
    local chosen=i==s.index
    if chosen then
        local bounce=math.floor(1.5*math.sin(s.t*6))
        box(240-w/2,y-2,w,11,C.black)
        P.chevron(244-w/2+bounce,y+3,1,C.pink)
        P.chevron(236+w/2-bounce,y+3,-1,C.pink)
    end
    local str=s.list[i]
    center(str,y+1,C.black,1,nil,1)
    center(str,y,chosen and C.cream or C.ice,1,nil,1)
end
local function banner(title,subtitle)
    P.panel(50,17,380,237)
    center(title,32,C.foam,2)
    center(subtitle,55,C.cyan)
    line(72,71,408,71,C.teal)
end
local function footer(label)
    line(72,221,408,221,C.teal)
    center(label,233,C.ice)
end
local function title(s)
    V.back(s.cover,s.t*8+214,s.t,162,true)
    K.title(s.t)
    local y=#s.list==6 and 177 or 183
    for i=1,#s.list do selection(s,i,y+(i-1)*13,168) end
    txt("TUNE CHANNEL",11,243,C.muted,0)
    txt("< "..D.channel(s.fm).." >",10,254,C.cyan)
    txt("BEST  /  "..D.difficulty[s.opt.diff],470,243,C.muted,0,"r")
    txt(string.format("%07d",s.best[s.opt.diff]),470,254,C.cream,1,"r",1)
    center(s.pad and "D-PAD     A SELECT" or "ARROWS    ENTER SELECT    TAB DEMO",258,C.muted,0)
    if s.check and s.index==1 then
        center(D.channel(s.check.fm).."  /  "..D.difficulty[s.check.diff],165,C.foam,0)
    end
end
local function guide(s)
    local page,pad=s.page,s.pad
    local pages={"PILOT'S CARD","PIRATE RADIO","ON THE AIR"}
    banner(pages[page],"<  "..page.." / 3  >")
    if page==1 then
        local function row(y,key,action)
            txt(key,79,y,C.sun)
            txt(action,197,y,C.foam)
        end
        row(82,pad and "STICK / D-PAD" or "ARROWS / WASD","CLIMB, DIVE OR TURN BACK")
        row(98,pad and "HOLD A" or "HOLD SPACE / Z","FIRE FORWARD")
        row(114,pad and "B" or "X / B",s.opt.cga==1 and "DROP A CHARGE ON THE BRACKETS" or "DROP A CHARGE WHEN THE SIGHT IS GOLD")
        row(130,pad and "RB" or "SHIFT","BOOST AT A COST TO FUEL")
        row(146,pad and "Y" or "H","RECALL TO REFIT / AGAIN TO CANCEL")
        row(162,pad and "START" or "ESC / P","PAUSE")
        S.ship(109,192,1,-.23,s.t,true,0)
        txt("YOUR FISH MOVES ON ITS OWN.",157,185,C.cyan)
        txt("RELEASE UP OR DOWN TO LEVEL OUT.",157,198,C.ice)
    elseif page==2 then
        local function block(y,a,b)
            txt(a,132,y,C.cream)
            txt(b,132,y+11,C.muted)
        end
        S.mast({hp=3,maxhp=4,sd=-1,y=91,cool=1,flash=0},94,s.t)
        block(82,"SHOOT PINK MASTS OR BOMB THEIR BASES.","EVERY FLIP BRINGS BACK AN INSTRUMENT.")
        line(76,130,114,130,C.ice)
        line(95,119,95,141,C.sun)
        for d=-1,1,2 do
            line(95,130+d,91,130+5*d,C.sun);line(95,130+d,99,130+5*d,C.sun)
        end
        block(119,"GUNFIRE STOPS AT THE WATERLINE.","FLY ABOVE HIGH TARGETS AND DIVE FOR LOW ONES.")
        S.vinyl(95,163,s.t)
        block(156,s.opt.cga==1 and "RECORDS REPAIR AND REARM YOUR FISH." or "GOLD 45S REPAIR AND REARM YOUR FISH.","GET ALL THREE IN A STAGE FOR AN EXTRA LIFE.")
        ring(95,198,6+floor(s.t*14)%9,C.cyan,2);P.star(95,198,C.foam,2)
        block(192,"CROSS AT SPEED TO REFLECT SHOTS.",s.opt.cga==1 and "A WHITE PULSE RETURNS SIX GUN ROUNDS." or "CROSS ON A GOLD PULSE FOR SIX GUN ROUNDS.")
    else
        center("THE NULL FLEET HAS JAMMED FIVE CHANNELS.",85,C.cream)
        center("A CAT, A FLYING FISH AND A PIRATE STATION",98,C.foam)
        center("ARE ALL THAT STAND BETWEEN US AND SILENCE.",111,C.foam)
        center("LEFT / RIGHT ON TITLE   CHANGE THE ROUTE",137,C.cyan)
        center("F8   RECORD WAV      F9   OPEN TAKES",151,C.cyan)
        center("M   MUTE     F4   CGA     F11   FULLSCREEN",165,C.cyan)
        center("ORIGINAL GAME   /   LOVE 11.5 + LOVEVOX",188,C.muted,0)
        center("POWERED BY SUNVOX (MODULAR SYNTH & TRACKER)",199,C.muted,0)
        center("2008 - 2026  ALEXANDER ZOLOTOV   /   WARMPLACE.RU",209,C.muted,0)
    end
    footer(pad and "LEFT / RIGHT   PAGE      B   BACK" or "LEFT / RIGHT   PAGE      ESC   BACK")
end
local function settings(s)
    local o=s.opt
    banner("OPTIONS","<   ADJUST   >")
    local vals={D.difficulty[o.diff],o.music,o.effects,o.sight,o.shake,o.integer,o.full,o.cga}
    for i,a in ipairs(s.list) do
        local y=78+(i-1)*14
        local ink=s.index==i and C.cream or C.ice
        if s.index==i then
            box(74,y-3,331,13,C.deep)
            P.chevron(85,y+3,1,C.pink)
        end
        txt(a,103,y,ink)
        if i==2 or i==3 then
            for j=1,10 do box(263+10*j,y+1,8,5,j<=vals[i] and ink or C.slate) end
        elseif i<9 then
            local value=i==1 and vals[i] or vals[i]==1 and "ON" or "OFF"
            txt(value,372,y,ink,1,"r")
        end
    end
    center(({"DIFFICULTY APPLIES TO A NEW BROADCAST","MUSIC LEVEL","WEAPON AND MENU LEVEL","PREDICT WHERE CHARGES WILL LAND","IMPACT SHAKE AND DAMAGE BORDER","USE WHOLE PIXELS AND BLACK BARS","F11 ALSO TOGGLES FULLSCREEN","F4 TOGGLE FOUR COLOUR DISPLAY","RETURN TO PREVIOUS SCREEN"})[s.index],209,C.muted,0)
    footer(s.pad and "D-PAD   ADJUST    B   BACK" or "ARROWS   ADJUST    ESC   BACK")
end
local function mixer(s)
    local t=s.t
    P.panel(25,13,430,244)
    txt("MIXING DESK",42,28,C.foam,2)
    txt("< "..D.channel(s.fm).." >",433,30,C.cyan,1,"r",1)
    txt("CH "..s.deck.."   /   "..A.chart.song,43,52,C.sun)
    txt(A.chart.root.." "..A.chart.mode:upper():gsub("HARMONICMINOR","HARMONIC MINOR").."   /   "..A.bpm.." BPM",434,52,C.ice,1,"r")
    box(42,68,396,54,C.night);edge(42,68,396,54,C.slate)
    for x=46,434,12 do for y=74,117,7 do dot(x,y,C.teal) end end
    local v=95
    for i=1,120 do
        local y=95-math.floor((A.scope[i] or 0)*23)
        local x=46+3.24*(i-1)
        if i>1 then line(x-3.24,v,x,y,A.under and C.blue or C.cyan) end
        v=y
    end
    for j=1,16 do box(43+(j-1)*25,127,20,2,math.floor(A.beat*4)%16==j-1 and C.sun or C.slate) end
    for i=1,6 do
        local x=74+(i-1)*66
        local on=s.channels[i]
        local c=on and C.cyan or C.shade
        local amt=(A.meters[i] or 0)*12
        for j=1,7 do
            local ink=j<=amt and (j>5 and C.pink or C.aqua) or C.deep
            box(x-20,158-3*j,40,2,ink)
        end
        center(D.voices[i],162,c,1,x)
        box(x-12,174,25,11,on and C.aqua or C.slate)
        center(tostring(i),176,on and C.black or C.muted,1,x)
    end
    center((A.under and "[UNDERWATER]" or " ABOVE SEA  ").."      "..(A.danger and "[CRITICAL]" or " HEALTHY  "),192,C.sun)
    center("1-6  STEMS    Z  DIVE    X  DAMAGE    F8  RECORD",209,C.foam)
    center("UP / DOWN  SONG    LEFT / RIGHT  TUNE    ESC  BACK",224,C.ice)
    center(A.active and ("F7  EXPORT SUNVOX + MIDI     /     F9  OPEN FOLDER") or "AUDIO OFFLINE",242,C.muted,0)
end
local function paused(s)
    P.panel(133,63,214,145)
    center("PAUSED",78,C.foam,2)
    center(D.channel(s.run.fm).."   /   "..s.world.ch.name,101,C.cyan,0)
    for i=1,#s.list do selection(s,i,119+(i-1)*17,181) end
    center("TITLE SAVES THE STAGE START",191,C.muted,0)
end
local function clear(s)
    local w=s.world
    local final=w.level==5
    P.panel(51,24,378,219)
    center(final and "THE SEA SINGS" or "ON AIR",40,C.sun,2)
    center("0"..w.level.."   /   "..w.ch.song.."   /   RANK "..w.rank,65,C.ice,1,nil,1)
    center(string.format("DISCS %d/3    PATROLS %d    BONUS +%d",w.collected,w.kills,w.bonus),85,C.foam)
    line(77,103,403,103,C.teal)
    if final then
        K.pilot(240,134,s.t)
        center("FIVE CHANNELS. NO MORE DEAD AIR.",160,C.cream)
        center("THE TRAWLER PLAYS YOUR SONG ALL THE WAY HOME.",175,C.ice)
        center(string.format("%07d PTS    %d/15 DISCS",s.run.score,s.run.discs),196,C.foam,1,240,1)
        center(s.pad and "A  FINISH     X  HARDER ENCORE" or "ENTER  FINISH     X  HARDER ENCORE",221,C.sun)
    else
        center("CHOOSE A PERMANENT REFIT",114,C.foam)
        for i=1,#s.list do selection(s,i,135+(i-1)*16,187) end
        center(D.mods[w.choices[s.index]][2],193,C.cyan,1)
        center((s.pad and "A" or "ENTER").."    /    NEXT STOP   "..D.charts[w.level+1].name,217,C.sun)
    end
end
function M.draw(s)
    local mode=s.mode
    if mode=="title" then title(s)
    elseif mode=="pause" then paused(s)
    elseif mode=="clear" then clear(s)
    elseif mode=="loss" or mode=="replace" then
        P.panel(91,76,298,118)
        center(mode=="loss" and "SIGNAL LOST" or "NEW BROADCAST?",93,C.rose,2)
        center(mode=="loss" and string.format("%07d PTS   /   STAGE %d",s.run.score,s.run.stage)
            or "THIS REPLACES YOUR SAVED CHECKPOINT.",120,C.cream)
        for i=1,#s.list do selection(s,i,146+(i-1)*19,184) end
    elseif mode~="play" then
        V.back(s.cover,s.t*8+214,s.t,162,true)
        if mode=="options" then settings(s)
        elseif mode=="guide" then guide(s)
        elseif mode=="mix" then mixer(s) end
    end
    if mode=="demo" then tag("DEMO   /   ANY KEY TO EXIT",240,12,C.sun) end
    if A.file then
        local t=floor(A.bytes/192000)
        tag(string.format("REC %02d.%02d",floor(t/60),t%60),24,4,C.rose,0)
    end
    if s.toastTime>0 then tag(s.toast,240,3,C.sun,0)
    elseif s.muted then tag("MUTED",456,4,C.hot,0)
    elseif not A.active and mode=="title" then tag("RADIO OFFLINE",240,3,C.rose,0) end
end
return M

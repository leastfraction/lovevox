local A=require("orchestra")
local P=require("pixel")
local T=require("art")
local D=require("charts")
local V=require("view")
local M=require("marquee")
local C=P.c
local box,edge,dot,line,poly,oval,ring,star=P.box,P.edge,P.dot,P.line,P.poly,P.oval,P.ring,P.star
local text,center,R=P.text,P.center,P.round
local floor,sin,cos=math.floor,math.sin,math.cos
local I={}
function I.entries(g)
 local options={"START FLIGHT","SOUNDCHECK","FIELD GUIDE","OPTIONS"}
 if g.opt.check>1 then table.insert(options,1,"RESUME  0"..g.opt.check) end
 return options
end
local function selectRow(x,y,s,lit,w)
 if lit then
  box(x-w/2,y-3,w,13,C.teal);box(x-w/2+1,y-2,w-2,11,C.water)
  P.chevron(x-w/2+10,y+3,1,C.sun);P.chevron(x+w/2-11,y+3,-1,C.sun)
 end
 center(s,y,lit and C.cream or C.muted,1,x,1)
end
local function title(g)
 local b=A.beat
 M.title(b)
 local choices=I.entries(g)
 local y=175
 box(146,y-7,188,15*#choices+10,C.black)
 for i,s in ipairs(choices) do selectRow(240,y+15*(i-1),s,g.index==i,176) end
 box(10,185,112,39,C.black);box(358,185,112,39,C.black)
 center("SKILL",191,C.muted,0,66,2);center("< "..D.skills[g.opt.skill].." >",205,C.cyan,1,66)
 center("SCORE SEED",191,C.muted,0,414,2);center(("Q  %04d  E"):format(g.opt.seed),205,C.sun,1,414)
 box(0,251,480,19,C.black)
 text("ENTER  SELECT",9,257,C.foam)
 center(("BEST  %08d"):format(g.opt["best"..g.opt.skill]),257,C.sun)
 text("TAB  DEMO",471,257,C.foam,1,"r")
 text("ESC QUIT",12,12,C.muted,0)
 text("LOVEVOX",468,12,C.cyan,0,"r",1)
end
local pages={
 {"THE FIVE LINES",{
  {"FLY","ARROWS OR WASD. UP CLIMBS. DOWN DIVES."},
  {"SING","1-5 JUMP DIRECTLY TO A PITCH. STEER TO PAN."},
  {"GATES","WHITE IS YOU. ENTER ANY BLUE CELL ON THE RADAR."},
  {"IN TUNE","GOLD CENTRE SAVES YOUR RIFF AND TRIPLES POINTS."},
  {"CANNON","HOLD SPACE OR Z TO FIRE ON EVERY EIGHTH NOTE."},
  {"AIM","MATCH THE TARGET'S NUMBER AND NEAREST LANE."},
  {"FORK","SHOOT OR CATCH GOLD FOR HEALTH AND CHARGE."},
  {"EVASION","A RED SIGHT LOCKS ON. MOVE BEFORE THE BEAM FIRES."}}},
 {"LISTEN BACK",{
  {"PHASE","X SPENDS 4 CHARGE TO PASS THROUGH ANYTHING."},
  {"TIMING","PRESS X ON THE BEAT FOR 4 BEATS INSTEAD OF 2."},
  {"CANON","YOUR LAST BAR ANSWERS ON FM BELLS."},
  {"CHAIN 4","YOUR ECHO FIRES TOO. A HIT BREAKS THE CHAIN."},
  {"CHAIN 6","EVERY SIXTH SUCCESS MENDS ONE HULL SEGMENT."},
  {"FREE SKY","THE TRACK FALLS AWAY. HUNT THE SWARM."},
  {"LAST EYE","MATCH THE EYE'S NOTE AND LANE. KEEP FIRING."},
  {"WARNING","LEAVE BOTH RED AXES BEFORE THE CROSS FLASHES."}}},
 {"THE INSTRUMENT",{
  {"PLAY","SOUNDCHECK USES MOUSE XY OR THE FLIGHT ARROWS."},
  {"T","SCALE, JUST RATIOS, 19 EDO OR FREE GLIDE."},
  {"A TO H","MUTE PARTS. M SOLOS THE THEREMIN. SPACE RESTS."},
  {"L","ARM A TWO-BAR LOOP. PRESS L AGAIN TO ERASE."},
  {"[ AND ]","MORPH ECHO, REVERB AND FILTER BETWEEN SCENES."},
  {"F7","WRITE AN 8-BAR SUNVOX PROJECT AND MIDI FILE."},
  {"F8 / F9","START OR STOP A STEREO TAKE / OPEN THE FOLDER."},
  {"F4 / F11","FOUR-COLOUR MODE / FULLSCREEN. P PAUSES FLIGHT."}}}
}
local function guide(g)
 local a=pages[g.page]
 P.panel(28,16,424,238)
 text(a[1],47,32,C.cream,2)
 text(("0%d / 03"):format(g.page),430,36,C.cyan,1,"r")
 line(47,55,431,55,C.teal)
 for i,row in ipairs(a[2]) do
  text(row[1],47,49+20*i,i%2==0 and C.sun or C.cyan)
  text(row[2],122,49+20*i,C.foam)
 end
 center("LEFT / RIGHT   PAGE       ESC   BACK",234,C.muted)
end
I.options={{"MUSIC","music",10},{"THEREMIN","lead",10},{"EFFECTS","effects",10},{"FOUR INKS","cga",1},{"INTEGER SCALE","integer",1},{"FULLSCREEN","full",1},{"BACK"}}
local function settings(g)
 P.panel(96,24,288,222)
 center("OPTIONS",42,C.sun,2)
 for i,r in ipairs(I.options) do
  local y=54+i*20
  local c=g.index==i and C.sky or C.muted
  if i==g.index then P.chevron(113,y+3,1,C.sun) end
  text(r[1],132,y,c)
  if r[2] then
   if r[3]==1 then text(g.opt[r[2]]==1 and "ON" or "OFF",345,y,c,1,"r")
   else
    for j=1,10 do box(243+j*10,y,8,7,j<=g.opt[r[2]] and c or C.slate) end
   end
  end
 end
 center("LEFT / RIGHT   CHANGE    ESC   BACK",225,C.foam)
end
local function pause(g)
 P.panel(113,55,254,161)
 center("ON HOLD",73,C.cream,2)
 for i,s in ipairs({"RESUME","RETRY STAGE","FIELD GUIDE","OPTIONS","TITLE SCREEN"}) do
  selectRow(240,90+i*19,s,g.index==i,199)
 end
end
local function report(g)
 local w=g.world
 local success=w.done=="clear"
 local last=w.level==5
 P.panel(93,44,294,179)
 center(success and (last and "THE SKY SINGS" or "CLEAR") or "SILENCE",62,success and C.sun or C.hot,2)
 center("0"..w.level.."  /  "..w.chart.song,88,C.cyan)
 local function stat(n,v,i)
  text(n,133,94+13*i,C.muted);text(v,345,94+13*i,C.foam,1,"r")
 end
 stat("GATES IN TUNE",w.centers.." / "..w.gates,1)
 stat("TARGETS",w.frags,2);stat("BEST CHAIN",w.best,3);stat("SCORE",("%08d"):format(w.score),4)
 center(success and (last and "THE BELL EATER IS GONE." or "NEXT   /   "..D.songs[w.level+1].song) or "THE ECHO REMEMBERS THE WAY.",170,C.sun)
 center(success and (last and "ENTER   CREDITS" or "ENTER   CONTINUE") or "ENTER   RETRY",191,C.ice)
 center("ESC   TITLE",207,C.muted,0)
end
local function credits(g)
 M.back(1,A.beat)
 M.hero(240,65,A.beat)
 P.panel(68,114,344,132)
 center("PHASEWING",127,C.sun,2)
 center("YOU FLEW THE SCORE.",151,C.cream)
 center(("SEED %04d    /    %08d POINTS"):format(g.world.seed,g.world.score),167,C.cyan)
 center("BUILT WITH LOVE 2D AND LOVEVOX",188,C.foam)
 center("SUNVOX BY ALEXANDER ZOLOTOV",202,C.muted)
 center("ENTER   TITLE SCREEN",226,C.sun)
end
function I.draw(g)
 local s=g.mode
 if s=="title" then title(g)
 elseif s=="lab" then
  if g.lab.patch then require("patchbay").draw(g.lab) else g.lab:draw() end
 elseif s=="credits" then credits(g)
 else
  if g.world then V.draw(g.world,g.demo) else M.back(1,A.beat) end
  if s=="options" then settings(g)
  elseif s=="guide" then guide(g)
  elseif s=="pause" then pause(g)
  elseif s=="report" then report(g) end
 end
 if g.toast then P.tag(g.toast,240,30,C.sun)
 elseif A.error or A.noDevice then P.tag("AUDIO DEVICE OFFLINE",240,29,C.rose,0) end
 if g.opt.cga==1 then P.fourInks() end
end
return I

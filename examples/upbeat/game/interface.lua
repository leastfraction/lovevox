local P=require("pixel")
local I=require("inks")
local D=require("charts")
local A=require("sound")
local H=require("city")
local V=require("view")
local Cat=require("cat")
local Party=require("party")
local C=P.c
local box,edge,dot,line,poly,oval,ring,star=P.box,P.edge,P.dot,P.line,P.poly,P.oval,P.ring,P.star
local R,text,center=P.round,P.text,P.center
local sin,cos,floor,abs,min,max=math.sin,math.cos,math.floor,math.abs,math.min,math.max
local U={}
U.options={{"MUSIC","music",10},{"CUES","effects",10},{"UV GLOW","glow",4},{"LANDING SHAKE","shake",1},
 {"INTEGER SCALE","integer",1},{"FULLSCREEN","full",1},{"BEAT OFFSET","sync",15},{"BACK"}}
U.pause={"RESUME","HOW TO PLAY","OPTIONS","BACK TO STREET","TITLE SCREEN"}
function U.entries(g)
 local list={"START CLIMB","MIXTOWER","HOW TO PLAY","OPTIONS"}
 if g.checkpoint then table.insert(list,1,"RESUME  /  "..g.checkpoint.deck.."F") end
 return list
end
-- Hand-lettered, raked and extruded. The cut through the E and A forms
-- a continuous horizon across the wordmark.
local letters={
 {"##....##","##....##","##....##","##....##","##....##","##....##","##....##","########",".######."},
 {"#######.","########","##....##","##....##","########","#######.","##......","##......","##......"},
 {"#######.","########","##....##","##...###","#######.","##...###","##....##","########","#######."},
 {"########","########","##......","##......","#######.","##......","##......","########","########"},
 {".######.","########","##....##","##....##","########","########","##....##","##....##","##....##"},
 {"########","########","...##...","...##...","...##...","...##...","...##...","...##...","...##..."}}
local logolines={}
for j=0,44 do
 local s=floor(j/5)+1
 local a={}
 for l=1,6 do
  local str=letters[l][s]
  for first,m in str:gmatch("()([#]+)") do
   local x=48+(l-1)*45+(first-1)*5+floor(6-j*.28)
   a[#a+1]={x,#m*5}
  end
 end
 logolines[j]=a
end
local function logo(y,b)
 local function draw(dx,dy,grow,ink)
  for j=0,44 do
   for _,seg in ipairs(logolines[j]) do
    box(seg[1]+dx-grow,y+dy+j-grow,seg[2]+2*grow,1+2*grow,ink)
   end
  end
 end
 draw(-3,5,4,C.black);draw(0,0,4,C.black);draw(-2,5,2,C.rose)
 draw(-2,3,2,C.purple);draw(0,0,2,C.black)
 for j=0,44 do
  local col=j<18 and I.mix(C.white,C.ice,j/18) or j<22 and I.mix(C.cyan,C.blue,(j-18)/4) or
   j<24 and C.purple or j<38 and I.mix(C.pink,C.hot,(j-24)/14) or I.mix(C.hot,C.cream,(j-38)/6)
  if j==24 or j==0 or j==43 then col=C.white end
  for _,seg in ipairs(logolines[j]) do
   local x,w=unpack(seg)
   box(x,y+j,w,1,col)
   dot(x,y+j,C.white)
   dot(x+w-1,y+j,j<23 and C.teal or C.rose)
   if j==20 or j==41 then box(x+1,y+j,w-2,1,C.lilac) end
   local d=floor(b%8*61)-floor(j*.9)
   if d>=x and d<x+w-3 then box(d,y+j,3,1,C.white) end
  end
 end
 for i=0,2 do
  local x=44-i*3
  for t=0,4 do box(x-floor(t*.27)-18,y+8+i*12+t,14,1,({C.ice,C.blue,C.pink})[i+1]) end
 end
 star(101,y,C.white,3);star(258,y+23,C.white,4);star(295,y+2,C.white,3)
end
local function speaker(x,y,c,b)
 box(x-19,y-50,39,84,C.black);edge(x-17,y-48,35,80,C.grape)
 for j=0,1 do
  local v=y-28+j*36
  local r=R(12+2*(1-b%1))
  oval(x,v,15,15,C.grape);ring(x,v,15,C.purple)
  oval(x,v,r,r,C.black);ring(x,v,r,c,3);ring(x,v,r-3,C.purple)
  oval(x,v,6,6,C.deep);ring(x,v,5,c);oval(x,v,3,3,c)
 end
 for i=0,6 do box(x-13+i*4,y+26,2,2,(b*3+i)%7<3 and c or C.grape) end
end
local function stage(b,z)
 local p=I[z]
 H.background(2620,b,z,p)
 -- Two moving banks of rooftop lasers.
 for d=-1,1,2 do
  for k=0,5 do
   local x=180+d*(173-12*k+34*sin(b*.42+k*.2))
   line(180-d*116,175,x,-1,k==2 and p.trim or p.mid)
   line(180+d*98,159,180+210*d,k*13+27*sin(b*.27),k==0 and p.neon or p.mid)
  end
 end
 H.sun(180,88,73,p,true)
 ring(180,88,86,p.neon,3)
 for d=-1,1,2 do
  local ink=d==-1 and C.cyan or C.pink
  speaker(180+142*d,121,ink,b)
  for j=0,8 do
   local h=floor(9*(A.meters[j+1] or 0))+1
   for k=0,h do box(180+d*(82+4*j),115-k*4,3,3,k>6 and C.gold or ink) end
  end
  for j=0,3 do
   local y=80-j*11
   local x=180+100*d
   local col=(floor(2*b)%4==j) and C.lime or p.frame
   for t=0,1 do
    line(x-7,y+t,x,y-6+t,col);line(x,y-6+t,x+7,y+t,col)
   end
  end
 end
 box(74,131,212,45,C.black);box(74,129,212,3,C.purple)
 Cat.disc(111,128,33,8,C.cyan,b*6)
 Cat.disc(249,128,33,8,C.pink,-b*6)
 Cat.portrait(180,69,b)
 for i=0,11 do box(157+i*4,124,2,8,C.blue);box(157+i*4,126+R(2*sin(i+b)),2,2,C.gold) end
end
local function list(t,index,y,b,gap)
 for k,s in ipairs(t) do
  local v=y+(k-1)*gap
  if k==index then
   box(109,v-4,143,15,C.grape)
   box(109,v-4,2,15,C.cyan);box(250,v-4,2,15,C.hot)
   local t=R(sin(3.14*b)*2)
   P.chevron(116+t,v+3,1,C.lime);P.chevron(244-t,v+3,-1,C.lime)
  end
  center(s,v,k==index and C.white or C.muted,1,nil,1)
 end
end
local function title(g,b)
 stage(b,1);logo(141,b)
 box(79,196,202,14,C.black)
 center("ROOFTOP RAVE",199,C.lime,1,nil,4)
 for d=-1,1,2 do
  box(180+80*d-14,201,28,1,C.rose);box(180+80*d-9,204,18,1,C.pink)
 end
 local items=U.entries(g)
 local n=#items
 P.panel(89,215,182,91)
 list(items,g.index,n==5 and 225 or 230,b,n==5 and 16 or 18)
 local o=g.opt
 box(0,312,360,48,C.black)
 box(0,312,360,1,C.purple)
 local resumed=g.checkpoint and g.index==1
 local who=resumed and g.checkpoint or o
 center((resumed and "DECK  " or "Q/E  " )..("%04d"):format(who.seed),321,C.ice,1,55)
 center((resumed and "" or "< ")..D.skill[who.skill]..(resumed and "" or " >"),321,C.gold)
 center(("HI %07d"):format(o["high"..who.skill]),321,C.hot,1,303)
 center("ENTER SELECT    TAB DEMO    F1 GUIDE    ESC QUIT",336,C.white,0)
 local best=o["best"..who.skill]
 center(best>0 and ("BEST "..D.time(best*.01).."    /    "..o.wins.." ROOFS    /    LOVEVOX + SUNVOX") or
  "96 FLOORS    /    LOVEVOX + SUNVOX    /    VOL. 03",349,C.muted,0)
end
local function choices(g,b)
 local w=g.world
 local n=w.choosing
 P.panel(15,63,330,183)
 center("DECK "..w.deck.."   /   "..D.district[n+1],76,C.ice,1,nil,1)
 center("PICK A PRESSING",95,C.white,2)
 for j=1,2 do
  local a=D.decks[n][j]
  local x=102+(j-1)*156
  local ink=j==1 and C.cyan or C.hot
  local sel=g.side==j
  box(x-73,121,147,95,sel and C.deep or C.ink)
  edge(x-73,121,147,95,sel and ink or C.grape)
  Cat.disc(x,143,29,13,sel and ink or C.purple,b*6*(j==1 and 1 or -1))
  center(a[1],165,sel and C.white or C.lilac,1,x,1)
  center(a[2],185,ink,1,x)
  center(a[3],201,sel and C.lime or C.muted,0,x)
  if sel then P.chevron(x-47,144,1,C.lime);P.chevron(x+47,144,-1,C.lime) end
 end
 center("< > AUDITION     ENTER KEEP + SAVE",227,C.gold)
end
local guide={
 {"VINYL JUMP",{
  {"LEFT / RIGHT","RUN. STEER IN THE AIR."},{"SPACE","JUMP. HOLD FOR HEIGHT."},
  {"AIR JUMP","DROP A DISC UNDER YOUR PAWS."},{"ON THE KICK","RECLAIM ONE DISC PER FLIGHT."},
  {"AT A WALL","PRESS IN TO SLIDE. JUMP OUT."},{"DOWN","DROP THROUGH PLATFORMS."},
  {"LAND LOWER","LOSE POINTS AND THE FULL MIX."},{"CLIMB AGAIN","TWO RISES BRING IT BACK EARLY."},
  {"HOLD R","LIFT TO LAST DECK FOR 250 PTS."}}},
 {"FIRE ESCAPES",{
  {"LIME","JUMP HIGH FROM A SPRING."},{"BLUE","LIFT RIDES THE BEAT."},
  {"ORANGE","CRUMBLES. RETURNS IN 4 BEATS."},{"PINK","DARK WHEN THE STRIP RUNS OUT."},
  {"ARROWS","GUSTS PUSH YOU SIDEWAYS."},{"STAR","GRAB A SPARE DISC."},
  {"CHAIN","KEEP CLIMBING TO SCORE UP TO X5."},{"SYNC","LAND ON THE KICK FOR EXTRA."},
  {"SKIP","AIR JUMPS CAN CLEAR WHOLE FLOORS."}}},
 {"LIVE SET",{
  {"CASSETTES","ADD NOTES TO THE TAPE LOOP."},{"8 FLOORS","OPEN A NEW MUSICAL LAYER."},
  {"16 FLOORS","PICK A SYNTH AND A POWER."},{"DECK","AUTOSAVES AFTER YOUR PICK."},
  {"THE ROOF","TAKE YOUR SONG TO MIXTOWER."},{"F7","SAVE 8 BARS AS SUNVOX + MIDI."},
  {"F8","START OR STOP A STEREO WAV."},{"F9","OPEN THE RECORDINGS FOLDER."},
  {"F11","FULLSCREEN. ESC OR P PAUSES."}}},
 {"MIXTOWER",{
  {"CLICK / DRAG","PAINT NOTES. RIGHT DRAG ERASES."},{"ARROWS","MOVE. SPACE TOGGLE. DEL ERASE."},
  {"1 TO 9","MUTE OR RESTORE A GROUP."},{"TAB / X","SELECT / FLIP A PRESSING."},
  {"Q / E","CHANGE SCALE."},{"- / +","SET TEMPO FROM 80 TO 172."},
  {"[ / ]","BLEND INTO THE DUB MIX."},{"R / C / U","RANDOM / CLEAR / UNDO TO ENTRY."},
  {"ESC","SAVE LOOP AND RETURN TO TITLE."}}}}
local function menu(g,b)
 local s=g.mode
 P.panel(21,40,318,279)
 if s=="guide" then
  local row=guide[g.page]
  center("FIELD GUIDE    "..g.page.." / 4",55,C.cyan,0,nil,1)
  center(row[1],73,C.white,2)
  for i,k in ipairs(row[2]) do
   local y=103+(i-1)*20
   box(33,y-5,294,17,i%2==1 and C.ink or C.abyss)
   text(k[1],41,y,C.lime)
   text(k[2],129,y,C.foam)
  end
  center("< >   TURN PAGE       ESC   BACK",295,C.gold)
 elseif s=="options" then
  center("SOUNDCHECK",58,C.white,2)
  for i,a in ipairs(U.options) do
   local y=89+(i-1)*22
   local t=a[2]
   local sel=i==g.index
   local ink=sel and C.lime or C.muted
   if sel then box(47,y-5,266,17,C.deep);P.chevron(53,y+3,1,ink) end
   text(a[1],67,y,sel and C.white or C.muted)
   if t then
    local n=g.opt[t]
    local v=a[3]==1 and (n==1 and "ON" or "OFF") or t=="sync" and n*10 .." MS" or n.." / "..a[3]
    text("<  "..v.."  >",296,y,ink,1,"r")
   end
  end
  center("BEAT OFFSET COMPENSATES FOR DEVICE LATENCY",274,C.ice,0)
  center("LEFT / RIGHT   ADJUST      ESC   BACK",295,C.gold)
 elseif s=="pause" then
  center("PAUSED",68,C.white,2,nil,2)
  center(D.district[D.zone(g.world.high)].."   /   "..D.time(g.world.time),101,C.hot)
  list(U.pause,g.index,133,b,24)
  center("LAST SAVE   "..(g.checkpoint and "DECK "..g.checkpoint.deck or "NONE YET"),272,C.ice,1)
  center("ESC TO RESUME",296,C.gold,0,nil,1)
 end
end
local function rooftop(g,b)
 local w=g.world
 stage(b,7)
 for j=1,49 do
  local x=(j*43+sin(j+b)*12)%360
  local y=(j*41+b*(9+j%7))%350
  line(x,y,x+2*sin(b+j),y+3,({C.lime,C.ice,C.hot,C.gold})[j%4+1])
 end
 Party.front(b)
 P.panel(51,143,258,162)
 center("ROOFTOP RAVE",157,C.gold,2,nil,1)
 local rank=w.found==24 and "GOLD TAPE" or w.falls==0 and "CLEAN CLIMB" or "96 FLOORS"
 center(rank.."  /  13 LAYERS  /  "..D.tones[A.tonic],182,w.found==24 and C.gold or C.cyan,0)
 local rows={{"SCORE",("%07d"):format(w.score)},{"TIME",D.time(w.time)},{"CASSETTES",w.found.." / 24"},{"SLIPS",w.falls},{"BEST CHAIN",w.best}}
 for i,r in ipairs(rows) do
  local y=199+i*13
  text(r[1],83,y-12,C.muted);text(r[2],276,y-12,C.white,1,"r")
 end
 center(g.demo and "DEMO   /   ESC TO LEAVE" or "ENTER   REMIX YOUR CLIMB",272,C.lime)
 center(g.demo and "UPBEAT" or "F7 EXPORT     F8 RECORD     ESC TITLE",289,C.hot,0)
end
function U.draw(g)
 local b=A.beat
 local s=g.mode
 if s=="title" then title(g,b)
 elseif s=="studio" then g.studio:draw(b)
 elseif s=="roof" then
  if g.welcoming then V.draw(g.world,b,g.demo,g.opt.shake==0,g.roofBeat)
  else rooftop(g,b) end
 elseif s=="game" then
  V.draw(g.world,b,g.demo,g.opt.shake==0)
  if g.world.choosing then choices(g,b) end
 else
  if g.world then V.draw(g.world,b,g.demo,true) else H.background(1777,b,5,I[5]) end
  menu(g,b)
 end
 if g.toast and g.timer>0 then P.tag(g.toast,180,317,C.gold)
 elseif not A.active or A.noDevice then P.tag("SILENT MODE",180,317,C.rose,0)
 elseif A.file and s~="game" and s~="studio" then P.tag("REC",341,9,C.rose,0) end
 if g.opt.glow>0 then P.bloom(g.opt.glow*.265) end
end
return U

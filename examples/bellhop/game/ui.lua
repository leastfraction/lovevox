local P=require("ink")
local F,S,L=require("cast"),require("scenery"),require("world")
local routes=require("routes")
local g=love.graphics
local r,txt,box,line,star,disk,hoop=P.r,P.txt,P.box,P.line,P.star,P.disk,P.hoop
local floor,sin,abs,max,min=math.floor,math.sin,math.abs,math.max,math.min
local D,V,W,Y,O,R,T,B=0x16132e,0x4e3864,0xfff7d9,0xffd551,0xda662e,0xfc4a61,0x60f9dd,0x4474b3
local lavender=0xc8bde1
local U={}
local caps={
 B={126,127,99,99,126,99,99,127,126},E={127,127,96,96,126,96,96,127,127},
 L={96,96,96,96,96,96,96,127,127},H={99,99,99,99,127,127,99,99,99},
 O={62,127,99,99,99,99,99,127,62},P={126,127,99,99,127,126,96,96,96}}
local function logo()
 local function letters(x0,y0,expand,c)
  for j=1,7 do
   local k=("BELLHOP"):sub(j,j)
   local asc=math.abs(4-j)
   for y,mask in ipairs(caps[k]) do
    for x=1,7 do
     if bit.band(mask,2^(7-x))>0 then
      local xx=x0+(j-1)*35+x*4+floor((9-y)*.46)
      local yy=y0+y*5+asc
      if c then r(xx-expand,yy-expand,4+expand*2,5+expand*2,c)
      else
       for u=0,4 do
        local v=(y-1)*5+u
        local color=v<4 and W or v<17 and P.mix(0xfffbd2,0xffdc43,(v-4)/13)
         or v<22 and 0xffd639 or v<26 and 0xff992d or P.mix(0xffa42a,0xdf4238,(v-26)/22)
        r(xx,yy+u,4,1,color)
       end
       if x==1 or bit.band(mask,2^(8-x))==0 then r(xx,yy,1,5,0xffe681) end
       if y==1 or bit.band(caps[k][y-1],2^(7-x))==0 then r(xx,yy,4,1,W) end
      end
     end
    end
   end
  end
 end
 for j=6,0,-1 do letters(11,4+j,4,D) end
 letters(11,8,2,0x67264c);letters(11,5,2,0xa03942);letters(11,4,1,0x83243e);letters(11,4,0)
end
function U.init()
 U.titleArt=P.make(270,70,logo)
end
local function ribbon(x,y,t)
 local size=math.ceil(#t*3)+13
 for k=-1,1,2 do
  local a=x+k*(size+6)
  for i=0,13 do
   r(a-10,y+i+5,21,1,D)
   if i>0 and i<13 then r(a-8,y+i+5,17,1,0xba2b4d) end
  end
 end
 box(x-size,y,size*2,15,0xd33049,D);r(x-size+2,y+1,size*2-4,1,0xff9879)
 txt(t,x,y+4,W,1,"c",0x792039)
end
local function panel(x,y,w,h)
 box(x-1,y-1,w+2,h+4,D,D)
 box(x,y,w,h,D,Y);r(x+2,y+1,w-4,1,0x723355)
end
function U.title(b)
 local a,t,i=b.a,b.time,b.select
 S.draw(i,4+sin(t*.12)*27,t,a)
 local y=7+floor(sin(t*2)*1.5)
 for d=-1,1,2 do
  for j=0,3 do
   local x=200+d*(136-j*4)
   local yy=y+29+6*j
   local dx=d*(33-j*6)
   line(x-3,yy,x+dx-3,yy-11,D,9)
   line(x-2,yy,x+dx-2,yy-11,j%2==0 and W or 0xb8f2ff,6)
   line(x,yy+5,x+dx,yy-6,0x558ecb,2)
  end
  F.bell(200+129*d,y+39,2)
 end
 P.blit(U.titleArt,65,y)
 ribbon(200,y+63,"THE CLOCKWORK CHOIR")
 for j=1,9 do
  local xx=(j*107+38)%338+31
  if sin(t*3+j*4)>.65 then star(xx,y+18+j%3*13,W,3) end
 end
 for j=1,3 do
  F.bird(59+j*25,103+sin(t*4+j)*7,t+j,j)
 end
 L.floor(45,185,130,S.pal[i],t)
 local bob=abs(sin(a.beat*math.pi/2))
 F.bunny(113,186-bob*9,bob>.4 and 2 or 1,1,2)
 if bob>.88 then star(148,150,W,5) end
 panel(201,99,169,94)
 local choices={"PLAY","MUSIC BOX","HOW TO PLAY"}
 for j,name in ipairs(choices) do
  local yy=104+(j-1)*16
  if j==1 then name=b.resume and "RESUME ROUTE" or name end
  if j==b.menu then
   box(207,yy,157,15,Y,0xff894b)
   txt(">",214,yy+4,D);txt("<",353,yy+4,D)
  end
  txt(name,285,yy+4,j==b.menu and D or W,1,"c")
 end
 r(209,155,153,1,V)
 txt("< 0"..i.." "..routes[i][1].." >",285,161,T,1,"c")
 local rec=b.save[i] or {}
 txt((b.assist and "SOFT" or "ARCADE").."   "..(rec.birds or 0).."/3   "..string.format("%06d",rec.best or 0),285,176,lavender,1,"c")
 r(0,201,400,23,D)
 txt("ENTER SELECT     TAB DEMO     A ASSIST     ESC QUIT",200,204,W,1,"c")
 txt("LOVEVOX   /   POWERED BY SUNVOX",200,215,0xa5a3d4,1,"c")
end
function U.guide(b)
 r(0,0,400,224,D,.63);panel(25,19,350,188)
 ribbon(200,11,"THE POST ROUTE")
 local rows={
 {"LEFT RIGHT","RUN. HOLD SHIFT TO WALK."},
 {"Z / SPACE","HOLD TO JUMP HIGH. STOMP TO BOUNCE."},
 {"X","DASH AND SWAP SUN / MOON BRIDGES."},
 {"","ONE AIR DASH. LAND TO RECHARGE."},
 {"DOWN + Z","DROP THROUGH A HIGH PLATFORM."},
 {"RED SEAL","RING THROUGH IT. DASH INTO SPIKES."},
 {"PARCEL","HIT FROM BELOW. RED RESTORES LIFE."},
 {"BIRD","RESCUE FOR A NEW MELODY AND LIFE."},
 {"NOTES","REWRITE THE LOOP. 24 HEAL A HEART."},
 {"F2 / F3","MIXER / LOVEVOX DIAGNOSTICS."},
 {"F7 F8 F9","SCORE / WAV / OPEN SAVE FOLDER."},
 {"ESC","PAUSE. POSTBOXES SAVE CHECKPOINTS."}}
 for j,v in ipairs(rows) do
  txt(v[1],39,24+12*j,Y);txt(v[2],123,24+12*j,W)
 end
 txt("HIT THE BIG BELL TO FINISH    /    ENTER BACK",200,189,T,1,"c")
end
function U.pause(b)
 r(0,0,400,224,D,.57);panel(99,56,202,112)
 ribbon(200,46,"INTERMISSION")
 for j,s in ipairs({"RESUME","MUSIC BOX","HOW TO PLAY","RESTART ROUTE","RETURN TO TITLE"}) do
  local on=b.menu==j
  txt(on and "> "..s.." <" or s,200,58+j*18,on and Y or W,1,"c")
 end
end
function U.finish(b)
 local w=b.w
 r(0,0,400,224,D,.55);panel(66,39,268,146)
 ribbon(200,29,w.route==6 and "THE CHOIR IS HOME" or "DELIVERY COMPLETE")
 txt(string.format("%07d",w.points),200,59,Y,2,"c",V)
 txt(string.format("%d NOTES   %d STOMPS   %d RETRIES",w.collected,w.stomps,w.falls),200,84,W,1,"c")
 for i=1,3 do
  local x=200+(i-2)*33
  if w.records[i].got then F.bird(x,107,b.time+i,i) else hoop(x,107,7,V) end
 end
 local total=0
 for _,v in pairs(b.save) do total=total+v.birds end
 txt("CHOIR "..total.."/18   /   "..(total==18 and "FULL CHORUS" or "F2 REMIX"),200,126,T,1,"c")
 txt(w.route==6 and "ENTER   /   TITLE" or "ENTER   /   NEXT ROUTE",200,148,Y,1,"c")
 txt("F7 SAVE SCORE     R REPLAY",200,165,W,1,"c")
end
function U.scope(a)
 local s=a.s
 panel(246,25,150,114)
 txt("LIVE MACROS",254,32,Y)
 for j,k in ipairs(a.keys) do
  local y=34+j*10
  txt(k,254,y,W)
  r(304,y+1,81,5,V);r(304,y+1,floor(81*a.m:get(k)),5,j%2==1 and T or Y)
 end
 local buf,n=a.p:scope("Output",256)
 for i=0,133 do local k=floor(i*n/134)
  if k<n then r(254+i,115+buf[k]*.0005,1,2,T) end
 end
 txt("F5 CLOSE",320,127,lavender,1,"c")
end
local function key(s,x,y,c) box(x,y,29,11,c,D);txt(s,x+14,y+2,D,1,"c") end
function U.mixer(b)
 local a,s=b.a,b.a.s
 local t=b.time
 g.setScissor(0,0,400,224)
 S.draw(s.route,t*12,t,a)
 -- miniature view left open above the instrument
 r(0,0,400,16,D);txt("MUSIC BOX",7,5,Y)
 txt(s.label.." / "..s.bpm.." BPM",200,5,T,1,"c");txt("ESC BACK",393,5,W,1,"r")
 local v=a.m:get("lift")
 g.setScissor(0,16,400,66)
 F.bunny(38,81-v*9,2,1,2)
 for j=1,s.freed do F.bird(54+j*18,51+sin(t*5+j)*5,t+j,j) end
 g.setScissor()
 panel(166,22,228,57)
 txt("LIVE PHRASE",174,28,Y)
 txt("CLICK TO WRITE",385,28,lavender,1,"r")
 for j=1,8 do
  local xx=174+(j-1)*27
  for k=1,8 do
   local yy=72-k*4
   local on=s.melody[j]==k
   r(xx,yy,23,3,on and (k>5 and T or Y) or j==floor(a.beat*2)%8+1 and 0x634977 or 0x34284d)
  end
  if j==floor(a.beat*2)%8+1 then r(xx,74,23,2,Y) end
 end
 panel(6,84,192,107);panel(203,84,191,107)
 txt(a.loop and "LOOP "..a.loop or "MACROS",13,91,Y);txt("AUDIO + SKY",190,91,lavender,1,"r")
 txt("BUSES",210,91,Y);txt("MUTE  SOLO",387,91,lavender,1,"r")
 for j,k in ipairs(a.keys) do
  local y=104+(j-1)*14
  local val=a.m:get(k)
  txt(k,14,y,j==b.knob and T or W);r(67,y+2,94,4,V);r(67,y+2,floor(94*val),4,j==1 and T or Y)
  r(66+93*a.m:getBase(k),y,3,8,W)
  txt(floor(val*100+.5),189,y,W,1,"r")
 end
 local st=a.b:getState()
 for j,k in ipairs(a.buses) do
  local y=103+(j-1)*12
  local v=st[k]
  txt(k,211,y,v.silenced and V or W)
  r(259,y+2,61,4,V);r(259,y+2,floor(61*min(1,v.level*4)),4,T)
  if v.duckDb<-.05 then r(320+v.duckDb*4,y+1,2,6,R) end
  key("M",326,y-2,v.mute and R or lavender);key("S",359,y-2,v.solo and Y or lavender)
 end
 local buf,n=a.p:scope("Output",256)
 for x=0,207 do
  local ix=floor(x*n/208)
  if ix<n then r(52+x*.535,48+buf[ix]*.00045,1,2,W) end
 end
 r(0,196,400,28,D)
 txt("L MOTION LOOP  ARROWS DIAL  SPACE RING  B BIRD  "..(b.previous=="title" and "N ROUTE" or "IN PLAY"),200,200,W,1,"c")
 txt("F7 SCORE   F8 "..(a.rec and "STOP" or "WAV").."   F9 FILES   F3 STATS   1-7 MUTE   R RIFF",200,212,T,1,"c")
 g.setScissor()
end
function U.pointer(b,x,y,first)
 local a=b.a
 if x>=171 and x<389 and y>=38 and y<74 then
  local j=min(8,floor((x-171)/27)+1)
  local d=min(8,max(0,math.ceil((72-y)/4)))
  if first and a.s.melody[j]==d then d=0 end
  if a.s.melody[j]~=d and d>0 then a.cue("collect",{note=a.s.scale:getNote(d+7)}) end
  a.s.melody[j]=d
 elseif x>=60 and x<=170 and y>=100 and y<188 then
  b.knob=min(6,floor((y-100)/14)+1)
  a.m:set(a.keys[b.knob],max(0,min(1,(x-67)/94)))
 elseif first and x>323 and x<391 and y>=101 and y<185 then
  local j=floor((y-101)/12)+1
  local k=a.buses[j]
  if x<357 then a.b:mute(k,not a.b:isMuted(k)) else a.b:solo(k,not a.b:isSolo(k)) end
 end
end
return U

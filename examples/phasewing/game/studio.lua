-- The playable outboard instrument shares the flight graph. Gesture memory
-- is sampled in beat space so a loop survives live changes of tempo.
local A=require("orchestra")
local P=require("pixel")
local T=require("art")
local D=require("charts")
local V=require("view")
local C=P.c
local box,edge,dot,line,poly,oval,ring,star=P.box,P.edge,P.dot,P.line,P.poly,P.oval,P.ring,P.star
local text,center,R=P.text,P.center,P.round
local floor,abs,clamp=math.floor,math.abs,D.clamp
local L={};L.__index=L
local keys={"a","s","d","f","g","h"}
local left,top,width,height=51,44,228,122
local function position(x,h) return R(left+(x-1)*width/4),R(top+(5-h)*height/4) end
function L.new(seed,level)
 A.tune(seed,level,2,"lab")
 return setmetatable({x=3,h=3,tuning=1,gate=true,tape={},loop={},last=-1,level=level,seed=seed,trail={},lasttrail=-1},L)
end
function L:mouse(x,y,click)
 if x>=left-9 and x<=left+width+9 and y>=top-9 and y<=top+height+9 then
  self.x=clamp(1+(x-left)/width*4,1,5)
  self.h=clamp(5-(y-top)/height*4,1,5)
  if click and not self.patch then self.gate=not self.gate end
 elseif click and not self.patch then
  if x>=300 and y>61 and y<149 then self:key(keys[clamp(floor((y-61)/15)+1,1,6)])
  elseif x>=300 and y>=155 and y<=179 then A.scene(clamp((x-310)/148,0,1))
  elseif y>183 and y<214 then self:key("l")
  elseif x>300 and y<60 then self:key("t") end
 end
end
function L:key(k)
 for i,v in ipairs(keys) do if k==v then A.layer(i);return end end
 local n=tonumber(k)
 if k=="f2" or k=="tab" then self.patch=not self.patch
 elseif n and n>=1 and n<=5 then self.h=n
 elseif k=="left" then self.x=clamp(R(self.x)-1,1,5)
 elseif k=="right" then self.x=clamp(R(self.x)+1,1,5)
 elseif k=="up" then self.h=clamp(R(self.h)+1,1,5)
 elseif k=="down" then self.h=clamp(R(self.h)-1,1,5)
 elseif k=="space" then self.gate=not self.gate
 elseif k=="t" then self.tuning=self.tuning%4+1
 elseif k=="[" or k=="]" then A.scene(R(A.morph*10+(k=="[" and -1 or 1))*.1,.25)
 elseif k=="-" or k=="=" then A.tempo(clamp(A.bpm+(k=="-" and -4 or 4),60,200))
 elseif k=="l" then
  if self.state then self.state=nil;self.loop={}
  else self.state="ARM";self.start=floor(A.beat/4+1)*4 end
 elseif k=="m" then
  local any=false
  for i=1,6 do if A.layers[i] then any=true end end
  for i=1,6 do if A.layers[i]==any then A.layer(i) end end
 end
end
function L:advance(b)
 local p=floor(b*24)
 local i=(p-24*(self.start or 0))%192+1
 if self.state=="ARM" and b>=self.start then self.state="REC" end
 if self.state=="REC" then
  if b>=self.start+8 then self.state="PLAY"
  else self.loop[i]={x=self.x,h=self.h,gate=self.gate} end
 end
 local play=self.state=="PLAY" and self.loop[i]
 local x,h,gate=self.x,self.h,self.gate
 if play then A.loopHand(play.x,play.h,self.tuning,play.gate)
 else A.loopHand(3,3,1,false) end
 self.duet=play
 self.ax,self.ah,self.open=x,h,gate
 A.hand(x,h,self.tuning,gate)
 if floor(b)>self.last then
  self.last=floor(b)
  local slot=self.last%4+1
  if self.tape[slot] then A.sfx("answer",self.tape[slot]) end
  self.tape[slot]=gate and R(h) or nil
 end
 if p>self.lasttrail then
  table.insert(self.trail,1,{x=x,h=h})
  if #self.trail>50 then table.remove(self.trail) end
  self.lasttrail=p
 end
end
function L:draw()
 local b=A.beat
 local ax,ah=self.ax or self.x,self.ah or self.h
 local x,y=position(ax,ah)
 box(0,0,480,270,C.night)
 box(0,0,480,23,C.black)
 text("SOUNDCHECK",10,5,C.cyan,2)
 text(("0%d / %s"):format(self.level,A.chart.song),151,4,C.foam)
 text(A.chart.key.."    "..A.bpm.." BPM",151,14,C.muted,0)
 V.beats(295,9,b)
 text(A.file and "REC" or "LIVE",373,8,A.file and C.rose or C.sun)
 text("ESC  EXIT",471,8,C.muted,0,"r")
 P.panel(9,29,288,152)
 for j=1,5 do
  local a,h=position(1,j)
  text(D.name(A.rows[j]),19,h-3,R(ah)==j and C.sun or C.muted)
  if R(ah)==j then box(a-5,h-8,width+11,17,C.navy) end
  line(a,h,a+width,h,R(ah)==j and C.teal or C.slate)
  for i=1,5 do
   local u,v=position(i,j)
   if j==1 then line(u,top,u,v,C.slate) end
   star(u,v,C.shade,2)
  end
 end
 for i=2,#self.trail do
  local o=self.trail[i];local n=self.trail[i-1]
  local u,v=position(o.x,o.h);local a,h=position(n.x,n.h)
  line(u,v,a,h,i>28 and C.teal or C.cyan)
 end
 line(x,top-5,x,top+height+5,C.blue)
 V.scope(left,y,width,13,self.open and C.cyan or C.shade)
 ring(x,y,9+R((1-b%1)*5),C.sun,2)
 T.moth(x,y,b,0,not self.open)
 if self.duet and self.duet.gate then
  local u,v=position(self.duet.x,self.duet.h)
  ring(u,v,9,C.lilac,2);star(u,v,C.lilac,4)
  line(u-5,v,u-11,v-4,C.hot);line(u+5,v,u+11,v-4,C.hot)
 end
 text(("T  %s"):format(D.tunings[self.tuning]),310,33,C.sun)
 text(self.open and ("%.1f HZ"):format(A.target or 0) or "REST",461,33,C.foam,1,"r")
 text("PAN",310,48,C.muted,0);box(339,49,122,3,C.slate);box(339+(ax-1)*30,46,3,9,C.cyan)
 for i=1,6 do
  local z=62+(i-1)*15
  local on=A.layers[i]
  box(309,z,13,12,on and C.teal or C.ink)
  text(keys[i]:upper(),313,z+2,on and C.sky or C.mid)
  text(D.layers[i],329,z+2,on and C.foam or C.shade)
  for j=1,13 do
   local hot=on and (A.meters[i] or 0)*16>=j
   box(384+(j-1)*6,z+2,4,7,hot and (j>=10 and C.sun or C.cyan) or C.slate)
  end
 end
 text("[  GLASS",310,157,C.ice,0);text("NEBULA  ]",461,157,C.lilac,0,"r")
 for i=0,24 do box(310+i*6,168,4,6,i/24<=A.morph and C.lilac or C.slate) end
 box(310+A.morph*144,166,4,10,C.foam)
 box(9,188,461,25,C.black)
 text("L  LOOP",15,192,C.foam)
 text(self.state or "2 BARS",15,203,self.state=="REC" and C.rose or C.sun,0)
 for j=1,192 do
  local u=70+2*j;local v=self.loop[j]
  if j%24==1 then box(u,191,1,18,C.shade) end
  if v and v.gate then box(u,206-(v.h-1)*3,2,2,C.cyan) end
 end
 box(72+(floor(b*24)-24*(self.start or 0))%192*2,190,1,21,C.sun)
 text("MOUSE / ARROWS  PLAY     SPACE  GATE     M  SOLO     Q E  SONG",10,222,C.ice)
 text("T  TUNING    [ ]  FX    - +  BPM     L  ARM / CLEAR    1-5  NOTE",10,236,C.foam)
 box(0,251,480,19,C.black)
 center("F2  PATCH BAY    F7  SUNVOX + MIDI    F8  WAV    F9  FOLDER",257,C.sun)
end
return L

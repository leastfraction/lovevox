-- Every lit window is a scale degree. Columns loop in sixteenths.
local D=require("charts")
local A=require("sound")
local P=require("pixel")
local I=require("inks")
local H=require("city")
local V=require("view")
local R=require("sunvox.rng")
local C=P.c
local box,edge,dot,line,center,text=P.box,P.edge,P.dot,P.line,P.center,P.text
local floor,round=math.floor,P.round
local M={};M.__index=M
local xy={40,66,18,14}
local colours={C.rose,C.orange,C.gold,C.lime,C.cyan,C.sky,C.lilac,C.hot}
local function window(i,k)
 return xy[1]+(i-1)*xy[3],xy[2]+(8-k)*xy[4]
end
local function cell(x,y)
 return 1+floor((x-xy[1])/xy[3]),8-floor((y-xy[2])/xy[4])
end
function M.new(seed,song,roof)
 local self=setmetatable({x=1,y=5,pick=1,serial=0},M)
 if not roof then
  if song then
   A.tune(song.seed,"studio",D.copy(song.pattern),song.key,D.copy(song.choices));A.tempo(song.tempo)
  else
   A.tune(seed,"studio",{1,0,5,0,8,0,6,0,3,4,0,0,5,0,2,0})
  end
 else
  A.mode="studio";A.pattern=D.copy(A.pattern);A.profile=D.copy(A.profile)
  A.tempo(138);A.scene(0);A.stems=13
 end
 self.stored=self:copy()
 return self
end
function M:copy()
 return {pattern=D.copy(A.pattern),choices=D.copy(A.profile),key=A.tonic,tempo=A.bpm,seed=A.seed}
end
function M:note(erase,drag)
 local k=self.y
 local line=A.pattern
 line[self.x]=(erase or (not drag and line[self.x]==k)) and 0 or k
 if line[self.x]>0 then A.sfx("tape",k) end
end
function M:mute(j)
 A.parts[j]=not A.parts[j];A.syncHat()
end
function M:swap(index)
 self.pick=index;A.profile[index]=3-A.profile[index]
 A.sfx("menu")
end
function M:key(k)
 if tonumber(k) and tonumber(k)>=1 and tonumber(k)<=9 then self:mute(tonumber(k))
 elseif k=="left" then self.x=D.wrap(self.x,16,-1)
 elseif k=="right" then self.x=D.wrap(self.x,16,1)
 elseif k=="up" then self.y=D.wrap(self.y,8,1)
 elseif k=="down" then self.y=D.wrap(self.y,8,-1)
 elseif k=="space" or k=="return" then self:note()
 elseif k=="delete" or k=="backspace" then self:note(true)
 elseif k=="q" or k=="e" then A.key(D.wrap(A.tonic,4,k=="e" and 1 or -1))
 elseif k=="-" or k=="=" or k=="+" then A.tempo(D.clamp(A.bpm+(k=="-" and -1 or 1),80,172))
 elseif k=="[" or k=="]" then A.scene((A.morph or 0)+(k=="[" and -.1 or .1))
 elseif k=="tab" then self.pick=D.wrap(self.pick,5,1)
 elseif k=="x" then self:swap(self.pick)
 elseif k=="c" then A.pattern=D.empty()
 elseif k=="u" then
  local song=self.stored
  A.key(song.key);A.tempo(song.tempo);A.scene(0)
  A.pattern=D.copy(song.pattern);A.profile=D.copy(song.choices)
  for i=1,9 do A.parts[i]=true end;A.syncHat()
 elseif k=="r" then
  self.serial=self.serial+1
  local r=R.newStream(A.seed):child("windows"..self.serial)
  local pool=r:pick({{1,2,3,5,6,8},{1,3,4,5,7,8},{1,2,4,5,6,7}})
  for j=1,16 do A.pattern[j]=r:chance(.56) and r:pick(pool) or 0 end
  A.pattern[1]=1
 end
end
function M:mouse(x,y,button,drag)
 local i,k=cell(x,y)
 if i>=1 and i<=16 and k>=1 and k<=8 then
  if button and (not drag or self.x~=i or self.y~=k) then
   self.x,self.y=i,k;self:note(button==2,drag)
  else self.x,self.y=i,k end
 elseif button==1 and not drag then
  local j=1+floor((x-18)/36)
  if y>=196 and y<=229 and j>=1 and j<=9 then self:mute(j) end
  j=1+floor((x-17)/66)
  if y>=247 and y<=271 and j>=1 and j<=5 then self:swap(j) end
  if y>=34 and y<53 then
   if x<128 then self:key(x<63 and "q" or "e")
   elseif x<212 then self:key(x<166 and "-" or "=")
   else A.scene((x-258)/78) end
  end
 end
end
local keys={"C","C#","D","D#","E","F","F#","G","G#","A","A#","B"}
function M:draw(b)
 local z=({1,3,4,5})[A.tonic]
 local p=I[z]
 H.background(1890,b,z,p)
 box(0,0,360,32,C.black)
 text("MIXTOWER",13,9,C.white,2)
 V.scope(122,16,118,11,p.trim)
 text(A.file and "REC  /  F8" or "LIVE  /  16 STEP",348,13,A.file and C.rose or C.lime,1,"r")
 P.panel(12,33,336,158)
 text("Q/E",20,43,C.muted,0);text(D.tones[A.tonic],40,42,C.ice)
 text("-/+",120,43,C.muted,0);text(A.bpm.." BPM",139,42,C.gold)
 text("[] DUB",219,43,C.muted,0)
 box(258,43,78,4,C.grape);box(258,43,round((A.morph or 0)*78),4,p.neon)
 box(257+round((A.morph or 0)*78),41,3,8,C.white)
 local play=1+floor(4*b)%16
 for i=1,16 do
  local x,y=window(i,8)
  if i==play then
   box(x-1,y-1,18,112,p.frame)
   box(x,y-4,15,2,C.lime);box(x,180,15,2,C.lime)
  end
  if (i-1)%4==0 then text(1+floor((i-1)/4),x+5,55,C.muted,0) end
  for k=1,8 do
   local ink=colours[k]
   local u,v=window(i,k)
   if i==1 then
    local n=A.scale:getNote(k)
    text(keys[(n-1)%12+1],30,v+3,ink,0,"r")
   end
   local on=A.pattern[i]==k
   local facade=i==play and p.mid or i%4==1 and p.frame or p.edge
   box(u+1,v+1,14,10,on and (i==play and C.white or ink) or facade)
   box(u+1,v+8,14,3,on and I.mix(ink,C.black,.31) or p.face)
   if not on then box(u+7,v+1,2,10,p.brick);box(u+1,v+4,14,1,p.brick)
   else box(u+2,v+2,11,1,C.white) end
   if self.x==i and self.y==k then edge(u-1,v-1,18,14,C.white) end
  end
 end
 P.panel(12,194,336,39)
 for j,name in ipairs(A.groups) do
  local x=18+(j-1)*36
  local on=A.parts[j]
  local ink=on and (j==9 and C.gold or p.trim) or C.mid
  box(x,200,33,27,on and p.edge or C.ink)
  text(j,x+3,203,ink,0)
  for t=0,5 do
   box(x+9+t*4,203,3,6,(on and A.meters[j]*7>t) and (t>=5 and C.lime or ink) or C.grape)
  end
  center(name,216,ink,0,x+16)
 end
 P.panel(12,236,336,41)
 text("TAB SELECT   X FLIP",20,242,C.muted,0)
 text("1-9 MUTE",340,242,C.muted,0,"r")
 for j=1,5 do
  local x=17+(j-1)*66
  local active=self.pick==j
  box(x,251,61,20,active and C.plum or p.edge)
  center(D.deckNames[j],254,active and C.white or C.muted,0,x+30)
  center(D.decks[j][A.profile[j]][1],263,A.profile[j]==1 and C.ice or C.hot,0,x+30)
  if active then edge(x-1,250,63,22,C.hot) end
 end
 box(0,285,360,75,C.black)
 center("CLICK A WINDOW   /   ARROWS + SPACE",294,C.white)
 center("R RANDOM    C CLEAR    U RESET    ESC SAVE + BACK",309,C.muted,0)
 center("F7 SUNVOX + MIDI    F8 WAV    F9 FILES",326,C.lime)
 center("F1 GUIDE     /     POWERED BY LOVEVOX + SUNVOX",345,C.muted,0)
end
return M

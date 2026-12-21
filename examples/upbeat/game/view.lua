local P=require("pixel")
local I=require("inks")
local H=require("city")
local Cat=require("cat")
local Party=require("party")
local A=require("sound")
local D=require("charts")
local F=require("tower")
local C=P.c
local box,edge,dot,line,poly,oval,ring,star=P.box,P.edge,P.dot,P.line,P.poly,P.oval,P.ring,P.star
local R,text,center=P.round,P.text,P.center
local sin,cos,floor,abs,min,max=math.sin,math.cos,math.floor,math.abs,math.min,math.max
local tau=math.pi*2
local V={}
function V.tape(x,y,b)
 y=y+R(2*sin(b*math.pi))
 ring(x,y,11,C.gold,3)
 box(x-8,y-5,17,12,C.black);box(x-7,y-4,15,10,C.orange)
 box(x-7,y-4,15,6,C.gold)
 box(x-5,y-2,11,4,C.black)
 box(x-4,y-1,2,2,C.white);box(x+3,y-1,2,2,C.white)
 box(x-4,y+4,9,1,C.wine);dot(x+6,y+4,C.cream)
 if b%1<.25 then star(x+7,y-5,C.white,3) end
end
local function girder(x,y,w,p)
 box(x-2,y-1,w+4,11,C.black)
 for i=0,w-8,8 do
  line(x+i,y+2,x+i+6,y+8,p.frame)
  line(x+i,y+7,x+i+6,y+2,p.edge)
 end
 box(x-1,y+7,w+2,2,p.frame);box(x,y+7,w,1,p.mid)
 for i=0,w-4,9 do dot(x+i,y+8,p.light) end
end
local function platform(w,a,base,b,p)
 local cx=R(F.at(a,b))
 local y=base-a.y
 local x=R(cx-a.width/2)
 local wid=a.width
 local last=x+wid-1
 local kind=a.kind
 if not F.solid(a,b) then
  for i=0,wid-4,6 do box(x+i,y,3,1,kind=="pulse" and C.rose or C.mid) end
  if kind=="pulse" then
   local amount=4-(b+a.offset)%4
   center(("IN %.1f"):format(amount),y+4,C.hot,0,cx)
  end
  return
 end
 local top=p.trim
 if a.wind then
  local force=(b+a.offset)%4
  local d=a.wind
  for k=0,4 do
   local u=(d>0 and 72 or 288)+d*R((force*68+29*k)%185)
   local h=y-8-k*5
   if force<2 then
    line(u,h,u-11*d,h,p.light);dot(u+2*d,h,p.trim)
    line(u,h,u-3*d,h-3,p.light);line(u,h,u-3*d,h+3,p.light)
   end
  end
 end
 if kind=="deck" then
  box(59,y,242,29,C.black)
  for j=0,19 do
   local u=61+j*12
   poly({u,y+6,u+5,y+6,u+1,y+12,u-4,y+12},p.frame)
  end
  box(60,y+11,240,2,p.mid)
  for _,u in ipairs({61,287}) do
   box(u,y-14,12,26,C.black);edge(u+1,y-12,10,21,p.frame)
   oval(u+6,y,4,4,p.mid);ring(u+6,y,3,p.neon)
   oval(u+6,y-7,2,2,p.trim)
  end
  box(63,y+18,234,1,p.frame);box(63,y+26,234,1,p.frame)
  local label=a.i==0 and "STREET" or a.i==D.top and "THE ROOF" or ("DECK %02d"):format(a.i)
  box(138,y+10,85,15,C.black)
  center(label,y+14,p.neon)
  top=a.i==0 and C.cyan or C.gold
 elseif kind=="awning" or kind=="spring" then
  top=kind=="spring" and C.lime or p.trim
  box(x-1,y,wid+2,10,C.black)
  for i=0,wid-5,6 do
   box(x+i,y+2,5,7,kind=="spring" and C.teal or p.frame)
   box(x+i,y+4,5,4,i%12==0 and (kind=="spring" and C.mint or p.trim2) or C.ink)
   dot(x+i+2,y+9,top)
  end
  if kind=="spring" then
   for j=-1,1 do
    local u=cx+13*j
    line(u-4,y+7,u,y+3,C.lime);line(u,y+3,u+4,y+7,C.lime)
   end
   if a.i>w.level or w.ground==a then
    for i=1,2 do
     local h=y-5-R((b*2+i)%2*6)
     line(cx-3,h,cx,h-3,C.lime);line(cx,h-3,cx+3,h,C.lime)
    end
   end
  end
 elseif kind=="pulse" then
  local d=2.8-(b+a.offset)%4
  top=d<.68 and C.rose or C.hot
  box(x-1,y,wid+2,8,C.black);edge(x,y,wid,7,C.red)
  box(x+2,y+3,R((wid-4)*d/2.8),2,top)
  if d<.68 then star(x,y,C.rose,3);star(last,y,C.rose,3) end
 elseif kind=="lift" then
  line(a.cx-a.amp,y+4,a.cx+a.amp,y+4,p.frame)
  top=C.sky
  girder(x,y,wid,p)
  for _,k in ipairs({-1,1}) do
   P.chevron(cx+10*k,y+6,k,C.blue)
   line(cx+10*k,y+4,cx+12*k,y+6,C.ice)
  end
  oval(cx,y+5,3,3,C.ice);oval(cx,y+5,2,2,C.black)
 elseif kind=="loose" then
  top=C.orange
  box(x,y,wid,8,C.black)
  for j=0,wid-5,7 do
   local u=x+j
   local v=y+3+(a.snap and R(1.5*sin(41*b+j)) or 0)
   box(u,v,6,4,C.wine);line(u,v+3,u+4,v,C.orange)
  end
  if a.snap then box(x,y+7,max(1,wid*(a.snap-b)/2),2,C.rose) end
 else
  girder(x,y,wid,p)
  if kind=="iron" then
   local d=(a.style%2==1 and 1 or -1)
   local side=d==1 and x+3 or last-3
   line(side,y,side,y-12,p.trim2);line(side+d*17,y,side+17*d,y-12,p.trim2)
   line(side,y-12,side+d*17,y-12,p.trim2)
   line(side+5*d,y-11,side+5*d,y,p.dim);line(side+10*d,y-11,side+10*d,y,p.dim)
   dot(side,y-12,p.trim)
   for _,u in ipairs({x+7,last-7}) do
    local dx=u<cx and 1 or -1
    line(u,y+9,u,y+19,p.dim);line(u,y+19,u+dx*10,y+9,p.frame)
   end
  end
 end
 box(x-1,y-1,wid+2,1,C.black)
 box(x,y,wid,2,top);box(x,y,wid,1,C.white)
 box(x,y+2,wid,1,top)
 box(x-1,y,3,4,top);box(last-1,y,3,4,top)
 if a.tape and not a.taken then V.tape(cx,y-18,b) end
 if a.diamond then star(cx,y-15,C.lime,5);ring(cx,y-15,7,C.cyan,2) end
end
local function actors(w,b,x,y,base,p,quiet)
 if w.ground then oval(x,y+1,10,2,C.black) end
 if w.ring then
  local t=b-w.ring.b
  if t<.72 then
   local u,v=w.ring.x,base-w.ring.y
   local ink=w.ring.lit and C.lime or C.pink
   Cat.disc(u,v,20,5,ink,b*12)
   ring(u,v,9+R(t*36),ink,3)
  end
 end
 if abs(w.vy)>82 then
  for j=#w.trail,1,-1 do
   local q=w.trail[j]
   local a,h=R(q.x),base-R(q.y)
   local col=j<5 and p.neon or j<9 and p.cable or p.warm
   box(a-5,h-9,10,3,col);box(a-8,h-20,16,6,col)
   dot(a+j%4*5-10,h-7,col)
  end
 end
 for _,s in ipairs(w.fx) do
  local a,v=s.x,base-s.y
  local col=C[s.col]
  if s.kind==0 and s.life>.23 and not quiet then star(a,v,col,2)
  elseif s.kind==1 then line(a,v,a-.027*s.vx,v+.027*s.vy,col)
  else box(a,v,s.life>.2 and 2 or 1,2,col) end
 end
 Cat.draw(x,y,b,w)
 for _,s in ipairs(w.bubbles) do
  local a=s.x<180 and s.x-40 or s.x+40
  P.tag(s.txt,a,base-s.y-13,C[s.col],0)
 end
 if w.wall~=0 and not w.wallUsed and not w.ground and w.vy<55 then
  P.chevron(x+16*w.wall,y-10,-w.wall,C.gold)
 end
end
function V.scope(x,y,width,height,ink)
 local last=y
 for i=0,width-1 do
  local v=A.scope[1+floor(i*120/width)] or 0
  local h=R(y+D.clamp(v*height*2.7,-height,height))
  line(x+i-1,last,x+i,h,ink);last=h
 end
end
local function hud(w,b,p,auto)
 local nextFloor=min(96,w.deck+16)
 local high=w.high
 box(0,0,360,30,C.black);box(0,28,360,1,p.mid);box(0,29,360,1,C.black)
 box(0,28,360*high/96,1,p.trim)
 text(("%02d"):format(w.level),8,6,C.white,2)
 text("/96",35,12,C.muted)
 local z=D.zone(w.level)
 text(D.district[z],65,5,p.trim)
 text("BEST "..("%02d"):format(high).."   "..A.bpm.." BPM",65,16,C.muted,0)
 for i=1,4 do
  local x=171+i*13
  box(x,6,10,4,(floor(b)%4==i-1) and C.lime or C.grape)
 end
 V.scope(185,18,47,5,p.trim)
 text("X"..min(5,1+floor(w.chain/5)),252,11,C.gold)
 text(("%07d"):format(w.score),351,6,C.white,2,"r")
 box(0,330,360,30,C.black)
 box(0,330,360,1,p.frame)
 text("DISCS",8,336,C.muted,0)
 for i=1,max(w:capacity(),w.discs) do
  local x=13+(i-1)*13
  local col=i<=w.discs and (w:onBeat() and C.lime or C.pink) or C.purple
  ring(x,350,5,col);ring(x,350,3,col)
  if i<=w.discs then box(x-1,349,3,3,C.white) end
 end
 if not w.bonus and w:onBeat() then text("+1",37,336,C.lime,0) end
 text("MIX",82,336,C.muted,0)
 for j=1,13 do
  local h=2+R((A.meters[({1,2,3,2,4,5,6,5,7,5,8,8,8})[j]] or 0)*10)
  box(82+5*(j-1),355-h,3,h,j<=A.stems and (A.panic and C.rose or p.trim) or C.slate)
 end
 text("TAPE "..("%02d"):format(w.found),171,336,C.muted,0)
 for i=1,16 do
  local x=171+(i-1)*6
  box(x,344,5,12,(i-1)%4==0 and C.deep or C.ink)
  local k=w.tune[i] or 0
  if k>0 then box(x,354-k,5,2,C.gold) end
  if floor(b*4)%16+1==i then box(x,357,5,1,C.pink) end
 end
 text(auto and "DEMO" or A.file and "REC  F8" or w.finished and "ENTER SKIP" or "F1 HELP",351,336,auto and C.gold or A.file and C.rose or C.muted,0,"r")
 text(D.time(w.time),351,347,C.white,1,"r")
 -- The timing ring closes when a bonus disc is available.
 local u,v=334,304
 oval(u,v,16,16,C.black);ring(u,v,15,p.frame)
 ring(u,v,5+R(9*(1-b%1)),w:onBeat() and C.lime or p.trim)
 if w:onBeat() then star(u,v,C.lime,4) else dot(u,v,C.white) end
 if w.choosing or w.finished then return end
 if w.expires and b<w.expires then P.tag(w.msg,180,40,C[w.ink])
 elseif w.muteUntil>b then P.tag("2 UP TO RESTORE",180,40,C.hot,0)
 elseif w.level<w.deck then P.tag("HOLD R  /  LIFT TO "..w.deck,180,40,C.gold,0)
 elseif w.skill~=3 and w.high==0 and w.y<42 then
  P.tag("ARROWS  MOVE     SPACE  JUMP",180,285,C.ice)
  P.tag("TAP AGAIN IN AIR TO DROP A RECORD",180,302,C.lime,0)
 elseif w.high<4 then P.tag("AIR JUMP ON THE BEAT  /  +1 DISC",180,40,C.lime,0)
 elseif w.high==5 or w.high==6 then P.tag("LIME AWNING  /  HIGH JUMP",180,40,C.lime,0)
 elseif w.high==22 or w.high==23 then P.tag("ORANGE GRATES CRUMBLE",180,40,C.orange,0)
 elseif w.high==35 or w.high==36 then P.tag("PINK BRIDGES BLINK OUT",180,40,C.hot,0) end
 if w.recall>0 then box(125,50,110*min(1,w.recall/.68),2,C.gold) end
end
function V.draw(w,b,auto,quiet,arrival)
 local z=D.zone(min(w.high,max(0,floor(w.y/47+.2))))
 local p=I[z]
 local base=R(w.cam+243)
 local shake=b-w.smash
 if shake<.38 and not quiet then base=base+R(sin(shake*74)*(1-shake/.38)*4) end
 H.background(w.cam,b,z,p)
 H.facade(w,b,p,z,base)
 H.sides(w,b,p,z,base)
 H.weather(w.cam,b,z,p)
 local roof=base-D.top*D.step
 if roof>28 and roof<500 then
  Party.deck(roof,b,arrival and b-arrival,w.x)
 end
 local yTop=min(D.top,floor(w.cam/47)+6)
 for i=max(0,floor(w.cam/47)-3),yTop do
  local a=w.floors[i]
  platform(w,a,base,b,p)
  if a.spare then platform(w,a.spare,base,b,p) end
 end
 actors(w,b,w.x,base-w.y,base,p,quiet)
 hud(w,b,p,auto)
end
return V

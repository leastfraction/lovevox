local P=require("pixel")
local D=require("charts")
local T=require("art")
local F=require("flight")
local A=require("orchestra")
local C=P.c
local box,edge,dot,line,poly,oval,ring,star=P.box,P.edge,P.dot,P.line,P.poly,P.oval,P.ring,P.star
local text,center,R=P.text,P.center,P.round
local floor,sin,cos,abs,min,max=math.floor,math.sin,math.cos,math.abs,math.min,math.max
local tau=math.pi*2
local V={}
local camera=0
local function proj(l,h,d)
 -- Tilt down for the last encounter so that even the top left eye and
 -- the tip of every brass spoke stay within the visible playing field.
 return R(165+(l-3)*32+d*34),R(201-camera*6+(l-3)*(15-5*camera)-d*(15-7.8*camera)-(h-.5)*(17-6*camera))
end
local function ground(l,d) return proj(l,.5,d) end
local function tile(l,d,u,t,ink)
 local x,y=ground(l,d)
 local xx,yy=ground(u,d)
 local a,b=ground(u,t)
 local e,f=ground(l,t)
 poly({x,y,xx,yy,a,b,e,f},ink)
end
local function along(l,d,t,col,offset)
 local x,y=ground(l,d)
 local a,b=ground(l,t)
 line(x,y+(offset or 0),a,b+(offset or 0),col)
end
local function across(l,u,d,col)
 local x,y=ground(l,d)
 local a,b=ground(u,d)
 line(x,y,a,b,col)
end
local function pylons(b,p)
 for j=0,5 do
  local d=((j*4-b+8)%24)-8
  local x,y=ground(-.22,d)
  if x>=-25 and x<474 and y>16 then
   local ht=41+R(19*(1+sin(j*2)))+R((A.meters[j+1] or 0)*9)
   -- Suspended organ pipes on the far edge.
   local k=y-ht
   for m=-1,1 do
    local u=x+m*9
    local h=k+math.abs(m)*12
    box(u-4,h,9,y-h+47,C.black)
    box(u-3,h+2,3,y-h+40,p[11])
    box(u,h+2,3,y-h+42,p[10])
    box(u-2,h+2,1,y-h+40,C.teal)
    for q=6,ht+20,11 do line(u-3,h+q,u+3,h+q,C.shade) end
    oval(u,h,4,2,p[9]);oval(u,h,2,1,C.black)
    box(u-3,h+2,7,1,p[7])
    if m==0 then
     line(u,h-2,u,h-16,C.mid)
     star(u,h-16,b%1<.23 and C.cream or C.orange,b%1<.23 and 3 or 1)
     for e=1,9 do box(u-1,h+7+e*3,3,1,e>9-9*(A.meters[j+1] or 0) and C.cyan or C.teal) end
    end
   end
   local xx,yy=ground(.48,d)
   line(x,y-ht*.43,xx,yy,C.teal)
   line(x,y-ht*.43+2,xx,yy+2,C.black)
  end
 end
end
local function deepSky(b,p)
 for i=1,5 do
  local t=(i-b*.125)%5
  local r=18+R(t*t*7)
  for j=1,84 do
   local a=(j/84+b*.008)*tau
   local x=340+cos(a)*r*1.35
   local y=107+sin(a)*r
   dot(x,y,p[j%7==0 and 9 or 11])
   if j%14==0 then
    local h=r+4+9*(A.meters[j/14] or 0)
    line(x,y,340+cos(a)*h*1.35,107+sin(a)*h,p[11])
   end
  end
 end
end
local function airway(w,b,p)
 local c=w.chart
 local function space(t) return (t>=c.split and t<c.exit) or t>=c.finish end
 if not space(floor(b)+1) then pylons(b,p) else deepSky(b,p) end
 for j=13,-9,-1 do
  local beat=floor(b)+j
  local d=beat-b
  local bar=beat%4==0
  if not space(beat) then
   -- Side facing the viewer, arranged like ranks of organ pipes.
   local x,y=ground(5.5,d)
   local u,v=ground(5.5,d+1)
   local height=beat%4==1 and 38 or 28
   poly({x,y,u,v,u,v+height,x,y+height},C.black)
   for k=5,height-2,4 do along(5.49,d+.04,d+.95,k==5 and p[9] or p[10],k) end
   for k=0,2 do along(5.5,d+.15+k*.21,d+.27+k*.21,C.aqua,10) end
   if bar then line(x+2,y,x+2,y+height,p[11]) end
   if space(beat-1) then
    local a,h=ground(.5,d)
    poly({a,h,x,y,x,y+18,a,h+18},p[10])
    for k=1,5 do
     local m,n=ground(k,d);box(m-7,n+6,14,3,p[9])
    end
   end
   tile(.5,d,5.5,d+1.04,p[10])
   if beat%2==0 then tile(.54,d+.01,5.46,d+.99,C.deep) end
   if d>-.99 and d<=0 then tile(w.x-.47,d,w.x+.47,d+1,C.water) end
   for l=1,5 do
    local k=l-.5
    along(k,d,d+1,p[11])
    local x1,y1=ground(l,d+.5)
    line(x1-2,y1+1,x1+2,y1-1,bar and C.blue or C.shade)
    if l==w.x then dot(x1,y1,C.cyan) end
    if l==1 or l==5 then
     local a=l==1 and .65 or 5.15
     for step=0,3 do
      local tick=d+step*.21+.11
      across(a,a+.18,tick,step<6*(A.meters[beat%6+1] or 0) and C.blue or p[11])
     end
    end
    if bar and l==3 then
     local u,v=ground(l,d+.35)
     line(u-4,v-2,u+4,v-2,C.teal)
     line(u+4,v-2,u+1,v+3,C.teal)
    end
    if bar then
     along(k+.06,d+.06,d+.22,C.shade)
     along(k+.94,d+.06,d+.22,C.shade)
    end
   end
   across(.5,5.5,d,bar and C.shade or p[11])
   for _,k in ipairs({.5,5.5}) do
    local dir=k==.5 and -1 or 1
    tile(k,d,k+dir*.26,d+1.02,C.ink)
    along(k,d,d+1,bar and C.cyan or C.blue)
    along(k+dir*.27,d,d+1,C.teal)
    for f=0,3 do
     local pos=d+.25*f
     tile(k+dir*.04,pos+.04,k+dir*.24,pos+.231,(beat*4+f)%7<3 and C.shade or C.mid)
     if (beat*4+f)%7==0 or (beat*4+f)%7==1 or (beat*4+f)%7==3 or (beat*4+f)%7==4 or (beat*4+f)%7==5 then
      tile(k+dir*.11,pos,k+dir*.24,pos+.09,C.black)
     end
    end
    if bar then
     local a,h=ground(k+dir*.3,d)
     box(a-1,h-6,3,9,C.navy);box(a-1,h-6,3,3,C.cyan);dot(a,h-6,C.white)
    end
   end
  else
   for l=.5,5.5 do
    local x,y=ground(l,d)
    if l==.5 or l==5.5 then along(l,d,d+.49,p[9]);dot(x,y,C.lilac)
    else line(x-1,y,x+1,y,bar and p[9] or p[11]) end
   end
   if bar then across(.5,5.5,d,p[11]) end
  end
 end
 -- Wide luminous glide path and crosshair on the deck.
 local a,h=ground(w.px,0)
 oval(a,h,13,4,C.black)
 line(a-12,h+5,a+13,h-6,C.ink)
 local x,y=proj(w.px,w.ph,0)
 for k=h-3,y+4,-4 do dot(x,k,C.ice) end
 for k=-2,2 do dot(x+k*3,h+k*1.5,C.aqua) end
 for f=0,10 do
  local d=.63+f*.35+(b*2%1)*.35
  local u,v=proj(w.x,w.h,d)
  line(u,v,u+2,v-1,f%3==0 and C.cyan or C.teal)
 end
end
local function gate(w,o,b,p)
 local d=o.t-b
 if d<0 or d>11 then return end
 local function pt(x,h) return proj(x-.5,h+.5,d) end
 local function seam(l,h,u,j,col,thick)
  local x,y=pt(l,h)
  local a,k=pt(u,j)
  line(x,y,a,k,col);if thick then line(x,y+1,a,k+1,col) end
 end
 local function rect(l,h,u,j,col)
  local x,y=pt(l,h)
  local a,k=pt(u,j)
  local x2,y2=pt(l,j)
  local x3,y3=pt(u,h)
  poly({x,y,x2,y2,a,k,x3,y3},col)
 end
 local x1,x2,h1,h2=o.x1,o.x2+1,o.h1-1,o.h2
 local pulse=(b%1)<.18
 for l=1,5 do
  for h=1,5 do
   if not F.safe(o,l,h) then
    local x,y=pt(l,h)
    local a,k=pt(l+1,h)
    if h==5 or F.safe(o,l,h+1) then
     poly({x,y,x+7,y-3,a+7,k-3,a,k},C.purple)
     line(x+7,y-3,a+7,k-3,C.lilac)
    end
    if l==5 or F.safe(o,l+1,h) then
     poly({a,k,a+7,k-3,a+7,k+14,a,k+17},C.wine)
     line(a+7,k-3,a+7,k+13,C.red)
    end
    rect(l,h-1,l+1,h,(h+l)%2==0 and C.plum or p[4])
    seam(l,h,l+1,h,C.wine)
    seam(l,h-1,l,h,C.wine)
    -- A cut edge with a tiny bar graph recessed into each pane.
    seam(l+.12,h-.16,l+.88,h-.16,C.purple)
    seam(l+.12,h-.2,l+.12,h-.77,C.purple)
    seam(l+.17,h-.81,l+.9,h-.81,C.ink)
    for m=0,4 do
     local u,v=pt(l+.27+.111*m,h-.68)
     local a1=R(2+5*abs(sin(l*8+h*3+m*.8+b*math.pi)))
     line(u,v,u,v-a1,m==2 and C.hot or pulse and C.rose or C.red)
    end
   end
  end
 end
 for _,e in ipairs({{1,0,1,5},{1,5,6,5},{6,5,6,0},{1,0,6,0}}) do seam(e[1],e[2],e[3],e[4],C.rose,true) end
 local inside=F.safe(o,w.x,w.h)
 local edgeCol=inside and C.cyan or C.ice
 for _,e in ipairs({{x1,h1,x1,h2},{x1,h2,x2,h2},{x2,h2,x2,h1},{x2,h1,x1,h1}}) do
  seam(e[1],e[2],e[3],e[4],C.teal,true)
  seam(e[1],e[2],e[3],e[4],edgeCol)
  local a,k=pt(e[1],e[2])
  star(a,k,C.white,pulse and 3 or 1)
 end
 local x,y=proj(o.x,o.h,d)
 local rad=5+R(2*(1-b%1))
 for _,i in ipairs({-1,1}) do
  line(x,y-rad,x+i*rad,y,C.sun);line(x,y+rad,x+i*rad,y,C.sun)
 end
 star(x,y,C.cream,1)
 if d<6 and d>1.5 then
  local a,k=pt(6,5)
  if k>51 then P.tag(D.name(A.rows[o.h]),a+6,k-14,C.sun,0) end
 end
end
local function beams(w,b)
 for _,o in ipairs(w.objects) do
  if o.aim and not o.dead and o.t>b+1.68 then
   local x,y=proj(o.aim.x,o.aim.h,0)
   local u,v=proj(o.x,o.h,o.t-b)
   if o.fired then
    for k=-2,2 do line(x,y+k,u,v+k,k==0 and C.white or C.rose) end
   else
    local r=R(9+(o.t-b-2)*6)
    for i=0,12 do
     local a=(i+(b*4%1))/13;dot(x+(u-x)*a,y+(v-y)*a,C.rose)
    end
    ring(x,y,r,C.rose,2)
    for _,d in ipairs({-1,1}) do
     line(x+d*(r+2),y,x+d*(r-2),y,C.hot);line(x,y+d*(r+2),x,y+d*(r-2),C.hot)
    end
   end
  end
 end
end
local function guardian(w,b)
 local o=w.boss
 if not o then return end
 local x,y=proj(o.x,o.h,5)
 local dt=o.change-b
 T.boss(x,y,b,dt<2,o.hit>b-.12)
 if dt<2 and dt>.73 then
  for i=1,5 do
   for j=1,5 do
    if i==o.x or j==o.h then
     local a,h=proj(i,j,0)
     if dt<=1 then line(x,y,a,h,C.rose);line(x,y+1,a,h+1,C.cream)
     else ring(a,h,5,C.rose,2);dot(a,h,C.hot) end
    end
   end
  end
 end
 local x1,y1=proj(o.x,o.h,0)
 if dt>=2 then
  for i=1,22 do dot(x1+i*(x-x1)/22,y1+i*(y-y1)/22,C.sun) end
 end
end
local function player(w,b)
 local x,y=proj(w.px,w.ph,0)
 if w.chain>=4 and w.ghost then
  local u,v=proj(w.ghost.x,w.ghost.h,-.63)
  poly({u-2,v+1,u-10,v-7,u-4,v-6,u+6,v-2,u+6,v+3,u-5,v+8},C.purple)
  line(u-9,v-7,u+5,v-2,C.lilac);line(u-5,v+8,u+5,v+3,C.lilac)
  line(u-8,v+3,u+9,v-5,C.lilac);star(u,v,C.white,1)
 end
 for j=#w.trail,1,-1 do
  local o=w.trail[j]
  local a,h=proj(o.x,o.h,(o.t-b)*1.56)
  local n=w.trail[j-1] or {x=w.px,h=w.ph,t=b}
  local u,v=proj(n.x,n.h,(n.t-b)*1.56)
  for _,i in ipairs({-1,1}) do
   local v1=sin((o.t*2)*math.pi)*2
   local v2=sin((n.t*2)*math.pi)*2
   line(a-9+i*5,h+4+i*4+v1,u-9+i*5,v+4+i*4+v2,j>13 and C.teal or j>6 and C.aqua or C.sky)
  end
  if j%2==0 then dot(a-11,h+6,C.orange) end
 end
 if w.shield>b then
  ring(x,y,22,C.sky);ring(x,y,24,C.cyan,2)
  for i=1,5 do local a=i*tau/5+b*3;star(x+cos(a)*23,y+sin(a)*23,C.white,2) end
 end
 if w.after>b-.6 then ring(x,y,R(70*(b-w.after)),C.cyan,2) end
 if w.done~="lost" then T.moth(x,y,b,w.x-w.px,w.invul>b and b%0.25<.125) end
end
function V.scope(x,y,width,height,ink)
 local last=y
 for i=0,width-1 do
  local k=1+floor(120*i/width)
  local a=y+R(D.clamp((A.scope[k] or 0)*height*2,-height,height))
  line(x+i-1,last,x+i,a,ink);last=a
 end
end
local function radar(w,b)
 local o=w:lock()
 local x,y=9,134
 box(x-3,y-15,67,82,C.black);edge(x-3,y-15,67,82,C.teal)
 local name=o and ({gate="GATE",core="EYE",drone="DRONE",gun="GUN",fork="FORK"})[o.kind] or "RADAR"
 local warn=w.boss and w.boss.change-b<2 and w.boss.change-b>1
 if warn then name="EVADE" end
 text(name,x+1,y-11,warn and C.hot or C.sky,0)
 if o then text(("%.1f"):format(max(0,o.kind=="core" and o.change-b or o.t-b)).." BT",x+59,y-11,C.sun,0,"r") end
 for j=1,5 do
  local v=y+(5-j)*10
  text(j,x+1,v+2,j==w.h and C.white or C.muted,0)
  for i=1,5 do
   local u=x+7+(i-1)*11
   local ink=j==w.h and C.slate or C.deep
   if i==w.x then ink=C.slate end
   if o and o.kind=="gate" then ink=F.safe(o,i,j) and C.teal or C.wine end
   if warn and (i==o.x or j==o.h) then ink=C.rose end
   box(u,v,10,9,ink)
   if o and o.x==i and o.h==j then
    edge(u,v,10,9,C.sun);box(u+3,v+3,4,3,C.sun)
   end
   for _,f in ipairs(w.objects) do
    if f.aim and not f.fired and not f.dead and f.aim.x==i and f.aim.h==j then edge(u,v,10,9,C.rose) end
   end
   if i==w.x and j==w.h then
    box(u+2,v+2,6,5,C.black);box(u+3,v+3,4,3,C.white)
    line(u+5,v+1,u+5,v+7,C.white)
   end
  end
 end
 local tag="PITCH "..D.name(A.rows[w.h])
 if o and o.kind=="gate" then
  if w.h<o.h1 then tag="CLIMB" elseif w.h>o.h2 then tag="DIVE"
  elseif w.x<o.x1 then tag="RIGHT" elseif w.x>o.x2 then tag="LEFT" else tag="ALIGNED" end
 end
 if warn then tag="LEAVE RED" end
 center(tag,y+54,warn and C.rose or C.cyan,0,x+30)
end
function V.beats(x,y,b,w)
 w=w or 13
 for i=0,3 do
  box(x+i*(w+2),y,w,4,floor(b)%4==i and (i==0 and C.sun or C.cyan) or C.slate)
  if b%4>=i+1 then box(x+i*(w+2),y+3,w,1,C.teal) end
 end
end
local function hud(w,b,auto)
 box(0,0,480,24,C.black);box(0,23,480,1,C.teal)
 box(0,0,3,23,C.cyan);text("0"..w.level,9,5,C.sun,2)
 text(w.chart.song,39,4,C.foam)
 text(w.chart.key,39,14,C.ice,0)
 text(A.bpm.." BPM",129,14,C.muted,0,"r")
 V.scope(146,12,62,8,C.aqua)
 V.beats(221,6,b)
 center(("BAR %02d"):format(floor(b/4)+1),14,C.muted,0,250)
 text("CHAIN",299,4,C.muted,0)
 text(("%02d"):format(w.chain),300,12,w.chain>=4 and C.lilac or C.white)
 text("X"..min(5,1+floor(w.chain/4)),327,8,C.sun)
 text(("%08d"):format(w.score),470,5,C.cream,2,"r")
 radar(w,b)
 box(0,239,480,31,C.black);box(0,239,480,1,C.teal)
 box(0,239,R(480*min(1,b/w.chart.finish)),1,C.cyan)
 text("HULL",9,246,w.hp<=2 and C.rose or C.white)
 text("X  PHASE",92,246,C.ice)
 for i=1,w.max do
  local z=floor(72/w.max)
  box(9+z*(i-1),257,z-2,7,i<=w.hp and (w.hp<=2 and C.rose or C.sun) or C.slate)
 end
 for i=1,8 do box(92+(i-1)*9+(i>4 and 2 or 0),257,7,7,i<=w.energy and C.cyan or C.slate) end
 text("NOTE",183,246,C.muted,0);text(D.name(A.rows[w.h]),183,256,C.foam)
 text(w.chain>=4 and "ECHO ARMED" or "BAR MEMORY",220,246,w.chain>=4 and C.lilac or C.muted,0)
 for k=1,4 do
  local o=w.tape[k]
  local x=220+(k-1)*21
  box(x,254,19,11,k==floor(b)%4+1 and C.teal or C.deep)
  center(o and D.name(A.rows[o.h]) or "-",257,k==floor(b)%4+1 and C.white or C.lilac,0,x+9)
 end
 for i=1,6 do
  local h=R((A.meters[i] or 0)*20)+1
  for j=0,h,3 do box(316+i*6,262-j,4,2,j>=12 and C.sun or C.aqua) end
 end
 text(auto and "DEMO   /   ESC" or "SPACE  FIRE",470,246,auto and C.sun or C.ice,1,"r")
 text(A.file and "REC  /  F8 STOP" or "F1  FIELD GUIDE",470,258,A.file and C.rose or C.muted,0,"r")
 if w.boss then
  local o=w.boss
  box(150,28,180,14,C.black);box(154,38,172,2,C.wine);box(154,38,R(172*o.hp/o.max),2,C.rose)
  center(o.change-b<2 and o.change-b>1 and "DODGE THE CROSS" or "BELL EATER    /    AIM "..D.name(A.rows[o.h]),30,C.cream,0)
 end
 if w.printed and b<w.printed+4 then
  box(220,267,R(82*(1-(b-w.printed)/4)),1,C.sun)
 end
 if w.untilBeat and b<w.untilBeat then P.tag(w.msg,240,221,C[w.ink])
 elseif b<4 then P.tag("MATCH WHITE TO GOLD   /   HOLD SPACE",240,221,C.sun)
 elseif w.level==1 and b<8 then P.tag("FLY THROUGH THE CYAN OPENING",240,221,C.ice)
 elseif w.level==1 and b>10 and b<14 then P.tag("RED SIGHT   /   CHANGE NOTE OR LANE",240,221,C.hot) end
 if w.hit>b-.35 then edge(0,24,480,215,C.rose);edge(1,25,478,213,C.red) end
end
function V.draw(w,auto)
 local b,p=w.beat,T.pal[w.level]
 camera=D.clamp((b-w.chart.finish+4)/4,0,1)
 camera=camera*camera*(3-2*camera)
 T.sky(b,w.level)
 airway(w,b,p)
 guardian(w,b)
 local visible={}
 for _,o in ipairs(w.objects) do
  local d=o.t-b
  if not o.dead and d<=11 and d>=-3 then
   if o.kind~="gate" then
    local x,y=ground(o.x,d)
    oval(x,y,8,3,C.black);dot(x,y,C.purple)
   end
   visible[#visible+1]=o
  end
 end
 table.sort(visible,function(a,b) return a.t>b.t end)
 for _,o in ipairs(visible) do
  if o.kind=="gate" then gate(w,o,b,p)
  else
   local x,y=proj(o.x,o.h,o.t-b)
   T.foe(x,y,o.kind,b,o.hit and o.hit>b-.12)
   if o.t>b+.45 then
    box(x+11,y-11,8,8,C.black);text(o.h,x+13,y-10,o.kind=="fork" and C.sun or C.hot,0)
   end
  end
 end
 beams(w,b)
 for _,o in ipairs(w.shots) do
  local x,y=proj(o.x,o.h,o.t-b)
  local k=o.echo and C.lilac or C.sun
  line(x-13,y+6,x,y,k);line(x-7,y+2,x,y-1,C.cream);star(x,y,k,2)
 end
 for _,p1 in ipairs(w.bursts) do
  local x,y=proj(p1.x,p1.h,p1.t-b)
  local t=b-p1.b
  local u,v=x+t*p1.vx,y+t*p1.vy+35*t*t
  line(u,v,u-p1.vx*.08,v-p1.vy*.08,t<.11 and C.white or C[p1.ink])
 end
 player(w,b)
 hud(w,b,auto)
end
return V

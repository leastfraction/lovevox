local P=require("ink")
local S,F,G=require("scenery"),require("cast"),require("play")
local g=love.graphics
local r,box,line,disk,star,hoop,txt,mix=P.r,P.box,P.line,P.disk,P.star,P.hoop,P.txt,P.mix
local floor,sin,cos,abs,max,min=math.floor,math.sin,math.cos,math.abs,math.max,math.min
local D,V,W,Y,O,R,T,B=0x19152f,0x4a2c53,0xfff9df,0xffd84a,0xe7792d,0xfa415b,0x63ffe4,0x4873c8
local L={}
local function dot(x,y,w,c) r(x,y,w,w,c) end
local function flower(x,y,t,col)
 local sw=sin(t*2+x)*1.5
 line(x,y,x+sw,y-7,0x226253,2)
 line(x-3,y-4,x+3,y-1,0x56b946,2)
 local xx=x+sw
 for k=0,3 do dot(xx+cos(k*1.5708)*2-1,y-9+sin(k*1.5708)*2,3,col) end
 dot(xx,y-8,2,Y)
end
local function floorTile(x,y,n,p,t)
 local q,z=p[10],p[11]
 r(x,y,n,55,D)
 for j=0,2 do
  local yy=y+11+j*13
  local u=x-(j%2)*11
  for l=u,x+n-2,22 do
   local x1=max(x+1,l+1); local w=min(x+n-1,l+22)-x1
   if w>1 then
    local color=({0x935458,0xb06859,0x77415a,0x804355})[(floor(l/22)+2*j)%4+1]
    r(x1,yy,w,12,mix(color,p[9],.3))
    r(x1,yy,w,2,mix(color,p[8],.35));r(x1,yy+2,2,8,color)
    r(x1,yy+10,w,2,V)
    if w>11 then r(x1+4,yy+3,4,1,0xffdd86,.45);r(x1+9,yy+6,5,2,V,.35) end
   end
  end
 end
 r(x+1,y+1,n-2,9,z)
 r(x+1,y+1,n-2,5,q);r(x+1,y+1,n-2,2,mix(q,W,.54))
 for j=0,n-10,9 do
  local dx=x+j+1;local size=3+(j*7)%8
  r(dx,y+8,7,size,D);r(dx+1,y+8,5,size-1,z)
  r(dx+2,y+4,4,2+size*.28,q);r(dx+6,y+6,2,1,q)
  if j%45==0 and j>5 then
   local height=10+floor(dx*1.48)%25
   line(dx+3,y+5,dx+4,y+height,D,2)
   for k=1,height-6,5 do
    local v=dx+(k%2)*6-1
    box(v,y+k+5,6,5,z,D);r(v+1,y+k+6,3,1,q)
   end
  end
  if j%36==0 and j+13<n then
   r(dx+6,y-2,3,2,z);line(dx+9,y-1,dx+12,y-4,q)
   if j%72==0 then flower(dx+5,y-1,t,p[10]==0xff95c9 and W or R) end
  end
 end
end
L.floor=floorTile
local function plank(p,w,pal)
 local x,y,n,k=p.x,p.y,p.w,p.kind
 if k=="land" then floorTile(x,y,n,pal,w.time);return end
 if k=="box" then
  y=y-sin((p.bump or 0)/.22*math.pi)*5
  local c=p.used and V or p.prize and R or O
  box(x,y,20,20,c,D);r(x+2,y+1,16,2,p.used and 0x90576d or W)
  r(x+2,y+17,16,2,p.used and D or 0x882835)
  if not p.used then
   r(x+1,y+3,2,13,p.prize and 0xff9498 or Y)
   box(x+4,y+4,12,12,p.prize and 0xea425c or Y,p.prize and 0x9b203f or 0xb34426)
   if p.prize then
    r(x+6,y+8,8,3,W);r(x+8,y+6,4,7,W)
   else
    r(x+6,y+7,8,6,W);line(x+6,y+7,x+10,y+10,O);line(x+13,y+7,x+10,y+10,O)
   end
  else r(x+8,y+8,4,4,D) end
  return
 end
 if p.gone then
  for i=0,n-3,5 do r(x+i,y,2,1,W,.55) end
  return
 end
 if k=="phase" then
  local c=p.mode and T or Y
  if not G.active(w,p) then
   for i=1,n-4,6 do r(x+i,y,4,2,D,.8);r(x+i,y,3,1,c) end
   hoop(x+n/2,y+6,5,D,2);hoop(x+n/2,y+6,5,c)
   return
  end
  box(x,y,n,10,p.mode and 0x215ec0 or 0xc25921,D)
  r(x+1,y+1,n-2,2,W);r(x+1,y+3,n-2,3,c)
  for j=5,n-5,9 do star(x+j,y+7,c,2) end
  local xx=x+n/2
  disk(xx,y+7,7,7,D);disk(xx,y+7,5,5,c)
  if p.mode then disk(xx+2,y+5,4,4,D) else star(xx,y+7,O,3) end
  return
 end
 if p.crack then y=y+sin(w.time*71)*1.4 end
 local top=k=="crumble" and O or k=="rail" and Y or T
 box(x,y,n,10,V,D);r(x+1,y+1,n-2,2,W);r(x+1,y+3,n-2,2,top)
 r(x+1,y+5,n-2,1,D)
 for j=x+4,x+n-4,9 do r(j,y+6,2,2,top) end
 if k=="rail" then
  for _,j in ipairs({x+5,x+n-14}) do
   r(j,y+9,9,4,D);r(j+1,y+8,7,3,O);r(j+3,y+12,3,4,D)
  end
 elseif k=="crumble" then
  for j=8,n-5,11 do line(x+j,y+1,x+j-2,y+5,D);line(x+j-2,y+5,x+j+2,y+8,D) end
 else
  for i=-1,1,2 do
   local dx=x+n/2+i*12
   disk(dx,y+11,5,5,D);disk(dx,y+11,3,3,T)
   line(dx-8*sin(w.time*24),y+16,dx+8*sin(w.time*24),y+16,D,2)
  end
 end
end
local function objects(w,cam)
 local t=w.time
 for _,o in ipairs(w.signs) do
  local n=#o.msg*6+12
  r(o.x-3,145,6,35,D);r(o.x-2,145,3,35,O)
  box(o.x-n*.5,128,n,17,D,Y);txt(o.msg,o.x,133,W,1,"c")
 end
 for _,o in ipairs(w.flags) do
  local x=o.x
  r(x-2,111,5,69,D);r(x,112,2,65,Y)
  disk(x,111,4,4,D);disk(x,111,2,2,Y)
  for j=1,24 do
   local yy=115+floor(sin(t*4+j*.16)*2)
   r(x-j,yy,1,14,D);r(x-j,yy+1,1,12,o.used and 0xe83954 or V)
   if j>6 and j<18 then r(x-j,yy+4,1,6,W);r(x-j,yy+4+floor((6-abs(j-12))*.55),1,1,R) end
  end
  box(x-11,157,23,23,R,D);r(x-8,162,17,4,D);r(x-7,159,11,2,0xffab7b)
  if o.used then r(x-4,169,8,2,W);r(x-2,167,4,6,W) end
 end
 local x=w.finish
 if x<cam+460 then
  for j=-1,1,2 do
   r(x+j*41-7,95,14,85,D);r(x+j*41-5,95,10,85,O);r(x+j*41-3,95,4,85,Y)
   for k=96,170,20 do box(x+j*41-8,k,16,7,Y,D) end
  end
  for k=0,6 do
   local cx=x+(k-3)*14
   box(cx-8,76+abs(3-k)*5,16,13,Y,D)
  end
  r(x-2,86,4,20,V);F.bell(x,116,3)
  star(x+28,86,Y,4);star(x-23,124,W,2)
  if w.won then for j=1,5 do F.bird(x-70+j*22,67+sin(t*6+j)*7,t+j,j%3+1) end end
 end
 for _,o in ipairs(w.seals) do
  if not o.used then
   local x=o.x
   box(x-10,108,21,72,0x8c2850,D)
   for h=110,174,12 do
    r(x-8,h,17,2,R);line(x-8,h+10,x+7,h,0xcf3351,2)
   end
   disk(x,142,14,14,D);disk(x,142,12,12,R);disk(x,142,10,10,0x982549)
   txt("X",x,136,W,2,"c")
  end
 end
 for _,o in ipairs(w.springs) do
  local x=o.x
  local y=o.t and t-o.t<.18 and 160 or 170
  box(x-10,175,20,5,T,D)
  for j=y+2,175,4 do box(x-7,j,14,4,Y,D) end
  box(x-12,y,24,6,R,D);r(x-10,y+1,20,2,W)
  line(x-4,y-3,x,y-7,Y,2);line(x,y-7,x+4,y-3,Y,2)
 end
end
local function pickup(o,t,beat)
 local x,y=o.x,o.y+sin(t*3+o.x*.09)*1.75
 if o.bird then
  disk(x,y,13,13,0x251638,.88);hoop(x,y,14,D,2);hoop(x,y,13,Y)
  F.bird(x,y,t,o.bird)
  for i=0,2 do local a=t*2+i*2.0944;star(x+15*cos(a),y+15*sin(a),W,2) end
 else
  local c=o.d>5 and T or Y
  r(x+1,y-7,4,11,D);r(x+1,y-7,7,4,D);r(x+5,y-5,4,3,D)
  disk(x,y+3,4,4,D);disk(x,y+3,3,2,c)
  r(x+2,y-6,2,10,c);r(x+3,y-6,4,2,c);r(x+6,y-4,2,1,c)
  r(x-2,y+2,3,1,W);r(x+2,y-6,1,4,W)
  if (beat+o.x/138)%2<.24 then star(x-4,y-4,W,2) end
 end
end
local function drawPlayer(w)
 local x,y=w.x,w.y
 local k=w.dash>0 and 5 or w.land>.045 and 6 or not w.ground and (w.vy<-45 and 2 or 4)
  or abs(w.vx)>5 and (floor(w.walk)%2==1 and 2 or 3) or 1
 if w.ground then disk(x,y,12,2,D,.4) end
 for j=#w.trail,1,-1 do
  local p=w.trail[j]
  if p.air then
   r(p.x-5,p.y-12,12,5,w.night and T or Y,.76-j*.05)
   if j%4==0 then F.bunny(p.x,p.y,5,w.dir,1,(13-j)*.04) end
  end
 end
 if w.inv<=0 or floor(w.time*16)%3~=0 then
  F.bunny(x,y+(k==6 and 1 or 0),k,w.dir)
 end
 for j=1,w.found do
  local h=w.trail[j*4] or w
  F.bird(h.x-w.dir*(j*13+6),h.y-20+4*sin(w.time*6+j),w.time+j,j)
 end
 if w.dash>0 then star(x+w.dir*16,y-10,W,5) end
end
function L.scene(w,a)
 local cam=floor(w.cam)
 S.draw(w.route,cam,w.time,a)
 r(0,0,400,224,a.m:get("eclipse")>.5 and 0x242046 or 0xffedd1,.115)
 g.push()
 g.translate(-cam+floor(w.shake*11*sin(w.time*136)+.5),floor(w.shake*10*sin(w.time*67)+.5))
 for _,p in ipairs(w.pl) do
  if p.x<cam+402 and p.x+p.w>cam-2 then plank(p,w,S.pal[w.route]) end
 end
 objects(w,cam)
 for _,o in ipairs(w.items) do
  if not o.got and abs(o.x-cam-200)<223 then pickup(o,w.time,w.beat) end
 end
 for _,e in ipairs(w.en) do
  if not e.dead and abs(e.x-cam-200)<230 then F.enemy(e,w.time,w.beat) end
 end
 if w.boss and w.boss.hp>0 and w.boss.x<cam+460 then F.cuckoo(w.boss,w.time,w.beat) end
 for _,o in ipairs(w.shots) do
  disk(o.x,o.y,7,7,D);disk(o.x,o.y,6,6,R);star(o.x,o.y,Y,4)
 end
 drawPlayer(w)
 for _,f in ipairs(w.fx) do
  local k=f.tm/f.life
  local c=f.k==1 and Y or f.k==2 and W or R
  if f.k=="text" then txt(f.msg,f.x,f.y,W,1,"c",D)
  elseif f.k=="ring" then
   if k>.23 then hoop(f.x,f.y,7+32*(1-k),f.tone==1 and Y or f.tone==2 and T or R,k>.7 and 2 or 1) end
  elseif k>.64 then star(f.x,f.y,c,2) else dot(f.x,f.y,k>.38 and 2 or 1,c) end
 end
 g.pop()
 if w.flash>0 then r(0,0,400,224,R,w.flash*.9) end
end
function L.heart(x,y,c)
 r(x+1,y,4,2,c);r(x+6,y,4,2);r(x,y+1,11,4)
 for i=1,4 do r(x+i,y+4+i,11-2*i,1) end
 r(x+2,y+1,2,2,W)
end
function L.hud(w,a,demo)
 local sky=w.night and T or Y
 r(0,0,400,20,D);r(0,20,400,1,V)
 for i=1,3 do L.heart(8+14*(i-1),5,w.hp>=i and R or V) end
 r(54,4,1,12,V)
 F.bird(68,10,w.time,1);txt(w.found.."/3",80,7,W)
 local nm=require("routes")[w.route][1]
 if w.inArena then
  txt("CUCKOO",132,7,Y);for i=1,6 do r(175+i*10,7,8,6,w.boss.hp>=i and R or V) end
 else
  txt((demo and "DEMO  " or "0"..w.route.."  ")..nm,197,4,W,1,"c")
  r(135,14,124,2,V);r(135,14,floor(124*w.x/w.finish),2,sky)
  for _,f in ipairs(w.flags) do r(135+124*f.x/w.finish,13,2,4,W) end
 end
 F.bell(284,9,1,w.air and w.cool<=0 and sky or 0x625072)
 txt(w.night and "MOON" or "SUN",296,7,sky)
 txt(string.format("%07d",w.points),392,7,Y,1,"r")
 r(0,205,400,19,D);r(0,204,400,1,0x795477)
 local s=a.s
 txt(s.label,8,212,w.hp==1 and R or sky)
 txt(s.bpm,113,212,W,1,"r")
 local active=floor(a.beat*2)%8+1
 for i=1,8 do
  local x=127+(i-1)*14
  r(x,209,12,12,i==active and 0x54426e or 0x342846)
  local h=s.melody[i]
  if h>0 then r(x+1,220-h,10,h,i==active and W or h>5 and T or Y) end
  if i==s.write then r(x+3,206,6,1,R) end
 end
 local tip="X RING  Z JUMP  F1 HELP"
 if demo then tip="DEMO   /   ESC BACK"
 elseif a.rec then tip="REC "..floor(a.bytes/192000).." S    F8 STOP"
 elseif w.inArena then tip="RING OR STOMP THE CUCKOO"
 elseif w.air and w.cool<=0 then
  if w.route==1 and w.x<400 then tip="HOLD Z FOR A HIGH JUMP"
  elseif w.route==1 and w.x<925 then tip="STOMP  +  HOLD Z"
  elseif w.route==1 and w.x<1850 then tip="X DASH SWAPS THE BRIDGES"
  else tip="X READY   /   F2 MIXER" end
 else tip="BELL RECHARGING" end
 txt(tip,393,212,a.rec and R or W,1,"r")
end
return L

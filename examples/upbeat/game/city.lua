-- Layered pixel city. Terrain has a stable hash independent of play and sound.
local P=require("pixel")
local C=P.c
local I=require("inks")
local D=require("charts")
local A=require("sound")
local box,edge,dot,line,poly,oval,ring,star=P.box,P.edge,P.dot,P.line,P.poly,P.oval,P.ring,P.star
local R,text,center=P.round,P.text,P.center
local sin,cos,floor,abs,min,max=math.sin,math.cos,math.floor,math.abs,math.min,math.max
local tau=math.pi*2
local H={}
local function hash(n)
 local r=(n*701+9337)%27241
 return (r*r*7+239*r+7919)%65521
end
local function sky(y,b,p,z)
 for j=0,359 do box(0,j,360,1,p.gradient[j]) end
 -- Streamers strung through the sky.
 for j=1,23 do
  local x=hash(j*7)%570-114
  local h=20+(hash(j*31)+floor(y*.027))%195
  local w=hash(j*67)%82+12
  local col=I.mix(p.gradient[h],p.light,.082)
  for k=0,4 do
   local span=R(w*(1-k*.18))
   box(x+k*7,h-k*2,span,2,col)
   if k%2==0 then box(x-span/3,h-k*3-2,span*.53,1,col) end
  end
 end
 for j=1,167 do
  local x=hash(j*9)%360
  local v=(hash(j*13)+y*.023)%261
  if j%15==0 then star(x,v,(j+floor(b))%4==0 and C.white or p.moon,1+j%2)
  else dot(x,v,j%5==0 and p.moon or p.light) end
 end
 local sx=z%2==0 and 317 or 42
 local sy=82+17*math.sin(y*.006)
 H.sun(sx,sy,z>=6 and 38 or 26,p,false)
end
function H.sun(x,y,r,p,full)
 y=R(y)
 for i=4,1,-1 do
  local k=r+i*4
  oval(x,y,k,k,I.mix(p.top,p.light,.45-.07*i))
 end
 ring(x,y,r+21,p.mid,2);ring(x,y,r+8,p.light,2)
 for j=-r,r do
  local v=(j+r)/(r*2)
  local d=floor(math.sqrt(r*r-j*j))
  local col=I.mix(p.moon,p.neon,v*.82)
  if j<0 or j%5>0 then box(x-d,y+j,d*2+1,1,col) end
 end
 if full then ring(x,y,r,C.hot) else ring(x,y,r,p.moon,2) end
end
local function buildings(h,cam,b,p,z,layer)
 local spacing=({14,21,32})[layer]
 local lift=floor(cam*({.029,.073,.148})[layer])
 local rise=lift%106
 for i=0,floor(360/spacing)+1 do
  local r=hash(i*11+layer*97+z*17)
  local x=i*spacing-r%4
  local w=spacing-2+r%7
  local base=h+(layer-1)*38+(r%97)-52
  local y=base+R(12*sin((lift+r%91)*.022))
  local col=({p.back,p.brick,C.abyss})[layer]
  local edgeCol=({p.mid,p.edge,p.glass})[layer]
  box(x,y,w,360-y,col)
  box(x+2,y-r%16,w*.45,r%16,col)
  box(x,y,w,1,edgeCol);box(x+1,y,1,360-y,edgeCol)
  box(x+w-4,y,4,360-y,edgeCol)
  if r%2==0 then
   line(x+5,y,x+5,y-22,edgeCol);dot(x+5,y-22,(b+i)%2<.5 and C.rose or p.light)
   box(x+3,y-12,5,5,col)
  end
  if r%5==0 then box(x+2,y+2,w-4,2,p.light) end
  for k=3,w-6,5 do
   for j=0,39 do
    local a=y+6+j*6
    if a>360 then break end
    local t=hash(k*91+j*13+r)%15
    if t<10 then
     box(x+k,a,2+(r%2),3,t<1 and p.light or t<5 and edgeCol or col)
     if t==1 and layer>=2 then box(x+k,a,2,1,(j+i)%2==0 and p.neon or p.trim) end
    end
   end
  end
 end
end
local function train(b,y,p)
 local x=R(360-(b*28)%810)
 box(0,y+1,360,7,C.black);box(0,y+1,360,1,p.mid)
 for j=0,8 do
  box(49*j,y+2,4,41,C.black)
  line(49*j,y+6,49*j+22,y+16,C.black)
  line(49*j+22,y+16,49*j+49,y+6,C.black)
 end
 for i=0,5 do
  local u=x+i*42
  box(u,y-13,41,13,p.frame);box(u+1,y-12,39,11,C.ink)
  box(u+1,y-4,39,1,p.neon);box(u,y-13,41,1,p.light)
  for k=0,6 do box(u+4+5*k,y-10,3,4,(k+i)%3==0 and C.lilac or p.trim2) end
  if i==0 then star(u,y-4,C.gold,2) end
 end
end
local function airship(b,p)
 local x=R((b*5.4)%506)-69
 local y=109+R(17*sin(b*.21))
 oval(x,y,32,12,C.ink);oval(x,y,30,10,p.mid)
 poly({x-38,y-12,x-21,y,x-38,y+12},p.frame)
 oval(x+3,y+1,27,8,C.black)
 for k=0,6 do box(x-6+k*4,y+9,2,2,p.trim) end
 center("FM 909",y-2,p.trim,0,x+4)
 dot(x+31,y,C.rose);box(x-8,y+11,13,4,C.black)
end
function H.background(cam,b,z,p)
 sky(cam,b,p,z)
 buildings(164,cam,b,p,z,1);buildings(164,cam,b,p,z,2)
 if z>1 then airship(b,p) end
 buildings(164,cam,b,p,z,3)
 if z<=3 then train(b,245+R(12*sin(cam*.005)),p) end
end
local function window(x,y,r,p,b)
 local on=r%9
 local col=on<5 and p.glass or on==8 and p.warm or p.face
 box(x-1,y-1,25,31,C.black)
 box(x,y,23,27,col)
 box(x,y,23,1,p.edge)
 if on<5 then
  box(x+2,y+2,19,8,p.face)
  line(x+2,y+10,x+9,y+2,p.glass)
  if on==0 then
   box(x+2,y+2,19,10,p.warm)
   box(x+8,y+5,7,3,p.cable)
   box(x+5,y+10,2,6,C.ink)
  end
 elseif on~=8 then
  for j=1,6 do box(x+1,y+j*3,21,1,p.edge) end
 end
 box(x+11,y,1,28,C.black);box(x,y+12,23,2,C.black)
 if on<=3 then
  box(x+2,y+14,2,11,p.edge)
 end
 if on==2 then
  oval(x+13,y+18,3,4,C.black);oval(x+12,y+25,6,5,C.black)
  if (floor(b/2)+r)%3==0 then dot(x+13,y+17,p.light);dot(x+15,y+17,p.light) end
 end
 if on==8 then
  for j=0,3 do box(x+j*6,y+3,3,22,p.brick) end
 end
 box(x-2,y+27,27,2,p.edge);box(x-2,y+29,27,2,C.black)
end
local function fan(x,y,b,p)
 box(x-13,y-9,26,18,C.black);edge(x-12,y-8,24,16,p.frame)
 ring(x-3,y,6,p.edge);dot(x-3,y,p.trim2)
 for i=0,3 do
  local t=b*1.7+i*1.57
  line(x-3,y,x-3+cos(t)*5,y+sin(t)*5,p.frame)
  line(x-3,y,x-3+cos(t+.3)*4,y+sin(t+.3)*4,p.frame)
 end
 for j=0,3 do box(x+5,y-4+j*3,5,1,p.frame) end
end
local function tag(x,y,p,r)
 local col=r%2==0 and p.frame or p.warm
 if r%3==2 then
  for d=-1,1,2 do
   line(x,y+8,x+11*d,y-3,col);line(x+11*d,y-3,x+7*d,y-8,col)
   line(x+7*d,y-8,x,y-3,col)
  end
  for j=1,7 do line(x-5,y-7+j,x+5,y+1+j,col) end
 else
  ring(x,y,10,col);ring(x,y,9,col,2)
  for d=-1,1,2 do
   line(x+5*d,y-4,x+2*d,y-1,col)
   line(x+2*d,y-4,x+5*d,y-1,col)
   line(x+5*d,y+2,x+3*d,y+5,col)
   line(x+4*d,y+5,x,y+6,col)
  end
  line(x+4,y+10,x+4,y+14,col)
 end
end
-- Foreground landmarks repeat at different vertical intervals than the
-- platforms. Keep them darker than all collision surfaces.
local function landmark(i,y,r,p,z,b)
 if i%16==15 then return end
 if z==2 and i%2==0 then
  local last=98
  for j=0,14 do
   local x=98+j*12
   local t=y+4+R(7*sin(j*.22))
   if j>0 then line(last,t,x,t-1,p.frame) end
   last=x
   if j%2==1 and (j+r)%7~=0 then
    local f=R(2*sin(b*2.3+j))
    local ink=({p.frame,p.cable,p.trim2,p.glass})[1+(r+j)%4]
    poly({x-5,t,x+5,t,x+9,t+3,x+7,t+6,x+5,t+5,x+4+f,t+13,x-6+f,t+13,x-5,t+5,x-8,t+7,x-10,t+3},ink)
    box(x-2,t,4,2,p.wall);dot(x-5,t-1,p.light)
    if (r+j)%3==1 then box(x-4+f,t+8,8,1,p.glass) end
   end
  end
 elseif z==3 and i%3~=1 then
  for k=0,2 do
   local x=104+k*61+r%18
   local h=y+12+R(4*sin(k+r+b*.91))
   line(x,y,x,h,p.frame)
   oval(x,h+4,6,8,p.warm);oval(x,h+4,5,7,p.mid)
   box(x-3,h-4,7,2,p.edge);box(x-3,h+11,7,2,p.edge)
   box(x-2,h,2,8,p.trim2);box(x+1,h,2,8,p.frame)
   line(x,h+13,x,h+17,p.cable);box(x-1,h+16,3,4,p.cable)
   if (floor(b)+k+i)%4==0 then dot(x-2,h+1,C.gold) end
  end
 elseif z==4 then
  for j=0,2 do
   local x=108+j*60+hash(i*19+j*91)%22
   local h=y+37
   box(x-8,h,17,5,p.mid);box(x-6,h+1,12,6,p.frame)
   for k=-3,3 do
    local u=x+k*4+R(sin(k+b))
    local a=h-8-hash(k*57+r)%11
    local c=k%2==0 and p.trim2 or p.frame
    line(x,h,u,a,c);line(x+1,h,u+2,a+4,c)
    line(u,a,u+2,a-4,c);line(u,a,u-3,a-3,p.mid)
    if k%3==2 then oval(u,a,2,1,p.cable);dot(u,a,C.hot) end
   end
  end
 elseif z==5 then
  local x=i%2==0 and 108 or 252
  box(x-15,y+2,31,42,C.black);edge(x-14,y+3,29,40,p.frame)
  for j=0,1 do
   local h=y+13+j*19
   oval(x,h,8,8,p.edge);ring(x,h,8,p.mid)
   ring(x,h,5,p.frame);oval(x,h,2+R(2*(1-b%1)),3,p.trim2)
   if b%1<.24 then ring(x,h,7,p.cable,2) end
  end
  for d=-1,1,2 do
   local u=x+d*11
   for k=0,15 do box(u,y+6+k*2,1,1,k>15-(A.meters[1+i%9] or 0)*20 and p.trim2 or p.frame) end
  end
 elseif z==6 and i%2==0 then
  local x=i%4==0 and 134 or 222
  for k=0,3 do
   local h=y+34-k*7
   local ink=k==0 and p.cable or k==1 and p.trim2 or p.mid
   for j=0,2 do
    line(x-16,h+j,x,h-10+j,ink);line(x,h-10+j,x+16,h+j,ink)
   end
  end
 end
end
function H.facade(w,b,p,z,base)
 local first=floor(w.cam/47)
 local highest=D.top
 local y=base-highest*47
 if y>360 then return end
 box(78,y,204,360-y,p.wall)
 for i=first-3,min(highest-1,first+6) do
  if i>=0 then
   local cy=base-(i+1)*47
   local r=hash(i*79+w.seed)
   box(78,cy,204,1,p.edge)
   for j=0,25 do
    local u=78+hash(9*j+r)%195
    local h=cy+5*(hash(87*j+r)%9)
    box(u,h,6,3,(j%3==0 and p.wall or p.brick))
    if j%5==0 then box(u,h,6,1,p.edge) end
   end
   for j=0,4 do
    local x=94+j*37
    local val=hash(27*j+r)
    if val%8==2 then fan(x+10,cy+20,b,p)
    elseif val%7==0 then tag(x+12,cy+22,p,val)
    elseif val%12==7 or (i%16==14 and j==2) then
     box(x-2,cy+6,28,37,C.black)
     box(x,cy+8,23,34,p.face)
     box(x+3,cy+11,17,6,p.frame)
     dot(x+18,cy+26,C.mid)
    else window(x,cy+8,val,p,b) end
   end
   if i%5==2 then
    local x=(i%2==0 and 114 or 222)
    for j=0,2 do
     line(x,cy+4+j*2,x+45,cy+4+j*2,p.edge)
     line(x+45,cy+4+j*2,x+54,cy+17+j*2,p.edge)
    end
   end
   landmark(i,cy,r,p,z,b)
   -- Structural girders and exterior drainpipes.
   for _,x in ipairs({78,268}) do
    box(x,cy,14,47,C.black)
    box(x+2,cy,5,47,p.brick);box(x+3,cy,1,47,p.frame);box(x+11,cy,1,47,p.mid)
    for j=0,1 do
     box(x+1,cy+j*24,9,4,p.edge);box(x+2,cy+j*24,6,1,p.frame)
     dot(x+4,cy+2+j*24,p.trim2)
    end
    if z==4 then
     for j=0,8 do
      local xx=x+hash(j*r)%15;local h=cy+hash(j*36+r)%45
      line(xx,h,xx+2,h+10,p.frame)
      line(xx,h,xx-4,h+7,p.trim2)
     end
    end
   end
   if i%3==1 then
    local x=r%2==0 and 93 or 251
    box(x,cy,2,47,p.frame);box(x+12,cy,2,47,p.frame)
    for j=0,6 do box(x+2,cy+1+j*7,10,1,p.frame) end
   end
   if i%16==15 then
    box(78,cy,204,39,C.black);box(82,cy+3,196,33,p.edge)
    box(83,cy+4,194,31,p.brick)
    for j=0,44 do
     local k=R((A.meters[1+j%9] or 0)*16)
     for f=0,k,4 do box(91+4*j,cy+31-f,2,2,f>9 and p.neon or p.trim2) end
    end
    center("SIDE 0"..(i+1)/16,cy+7,C.lilac)
   end
  end
 end
 if base<360 then
  box(0,base,360,360-base,C.black)
  box(0,base+1,360,1,p.mid)
  for i=1,28 do
   local x=hash(17*i)%356
   local k=hash(5*i)%54
   for j=0,27 do
    box(x+R(sin(j*4+b+i)*3),base+9+j*3,3+hash(i*j)%11,1,
     j%5==0 and (i%2==0 and p.cable or p.trim2) or p.edge)
   end
  end
  for j=0,20 do line(-300+j*48,base+105,j*25-38,base+1,p.brick) end
 end
end
local function lead(x,y,d,p,b)
 for j=0,1 do
  local a,h=x,y+j*2
  for i=1,23 do
   local u=x+i*d*4
   local v=y+R(12*sin(i*.15)+i*(.27+.28*j))
   line(a,h,u,v,C.abyss);a,h=u,v
   if j==1 and i%3==1 then
    box(u,v,1,4,C.black);box(u-1,v+4,3,3,(i+floor(b))%3==0 and p.trim or p.neon)
   end
  end
 end
end
local function sign(x,y,d,p,num,b)
 local words={"BASS","OPEN","WAVE","DROP","MIX","FM","CLUB","DUB","UV","909","AIR","HI"}
 local word=words[1+num%#words]
 local h=#word*12+12
 local col=num%2==1 and p.trim or p.neon
 for j=0,1 do
  local k=y+6+j*(h-15)
  box(x-13,k,27,3,C.black);line(x,k,x+24*d,k,p.frame)
 end
 box(x-11,y,23,h,C.black)
 edge(x-10,y+1,21,h-2,p.frame)
 edge(x-8,y+3,17,h-6,col)
 for j=1,#word do
  center(word:sub(j,j),y+9+(j-1)*12,(floor(b*2)+j)%8==1 and C.white or col,1,x)
 end
end
function H.sides(w,b,p,z,base)
 for j=floor(w.cam/47)-4,floor(w.cam/47)+8 do
  if j>=0 and j<=D.top then
   local h=base-j*47
   if j%4==2 then
    local d=j%8==2 and 1 or -1
    lead(180-108*d,h-14,-d,p,b)
   end
   if j%4==3 then
    local x=j%8==3 and 49 or 311
    sign(x,h, x<100 and 1 or -1,p,floor(j/4)+z*2,b)
   end
   if j%4==1 then
    local x=j%8==1 and 314 or 46
    local k=x>180 and -1 or 1
    line(x,h+14,x+31*k,h+14,C.black)
    line(x,h+14,x+31*k,h+22,C.black)
    oval(x,h,17,17,C.black);ring(x,h,15,p.neon);ring(x,h,13,p.mid)
    if j%16>8 then
     center(("%02d"):format(j),h-3,p.trim,1,x)
    else
     for i=-1,1,2 do
      box(x+i*5-1,h-6,2,5,p.trim)
      line(x+i*7,h+2,x+i*4,h+6,p.trim);line(x+i*4,h+6,x,h+7,p.trim)
     end
    end
   end
  end
 end
end
function H.weather(cam,b,z,p)
 for j=0,83 do
  local x=(hash(j*29)+b*(z>3 and 5 or -11))%362
  local y=(hash(j*41)+cam*.69+b*(z>3 and -11 or 80))%360
  if z<=3 then
   if x<76 or x>284 or j%5==0 then line(x,y,x-1,y+4,j%3==0 and p.mid or p.frame) end
  elseif z==4 then
   line(x,y,x+2,y+1,j%4==0 and C.lime or p.trim2)
  else
   if j%17==0 then star(x,y,p.moon,1)
   else dot(x,y,j%5==0 and p.light or p.cable) end
  end
 end
end
return H

-- All sprites, architectural geometry and scenery are rasterized at 480x270.
local P=require("pixel")
local C=P.c
local D=require("charts")
local box,edge,dot,line,poly,oval,ring,star=P.box,P.edge,P.dot,P.line,P.poly,P.oval,P.ring,P.star
local floor,sin,cos,abs,min,max=math.floor,math.sin,math.cos,math.abs,math.min,math.max
local R=P.round
local tau=math.pi*2
local T={}
local function palette(s)
 local t={}
 for v in s:gmatch("%x+") do t[#t+1]=P.hex(v) end
 return t
end
-- sky, outer haze, inner haze, shadow, dusk, mid, bright, highlight, edge, track, trace
local palettes={
 palette("080921 151138 261344 4a144e 9d2858 e64952 ff8341 ffda73 794079 132047 283767"),
 palette("080820 131239 26154b 4d2281 6232a6 9651df e18cff ffdbfa 7847bd 251746 492970"),
 palette("020e1c 062036 112c44 154661 1a7179 26a29a 5ce8ac e4ffd7 416988 0e263a 194957"),
 palette("0b0824 21103b 35124c 681858 aa246f d93b84 ff7da2 ffe7ba 933d85 201644 462153"),
 palette("10071a 201032 331036 551239 8f1d42 c53842 ff6950 ffdca6 873359 241532 462042")
}
T.pal=palettes
for _,p in ipairs(palettes) do
 P.inks(p[4],"p","k");P.inks(p[5],"p","k");P.inks(p[6],"p","p")
 P.inks(p[7],"p","w");P.inks(p[8],"w","w");P.inks(p[9],"p","k")
 P.inks(p[11],"k","c")
end
local stars={}
for i=1,337 do
 stars[i]={x=(i*73+floor(3821*cos(i*89)))%521,y=(i*57+floor(700*sin(i*83)))%274,s=i%5+1}
end
local function orbit(x,y,r,ph,c,back)
 local last
 for i=0,r*3 do
  local a=math.pi*(i/(r*3)+(back and 1 or 0))
  local dx=cos(a)*r
  local dy=sin(a)*r*.19-dx*.34
  if last then line(last[1],last[2],x+dx,y+dy,c) end
  last={x+dx,y+dy}
 end
end
function T.planet(x,y,r,b,p,eclipse)
 -- Chromatic limb, alternating dark belts, a broken ring of dust.
 x,y=R(x),R(y)
 local rad=R(r*1.6)
 for n=3,1,-1 do
  oval(x,y,r+n*5,r+n*5,p[n==3 and 2 or 3])
 end
 ring(x,y,r+9,p[5],2);ring(x,y,r+16,p[4],3)
 for i=0,2 do orbit(x,y,rad-i*6,b,p[6-i],true) end
 for j=-r,r do
  local dx=floor(math.sqrt(r*r-j*j))
  local f=(j/r+1)*.5
  local k=min(8,8-floor(f*5))
  if eclipse then k=3 end
  local col=p[k]
  if f>.38 and (j+floor(b/16))%max(3,floor(r/6))==0 then col=p[max(2,k-2)] end
  box(x-dx,y+j,dx*2+1,1,col)
  if not eclipse and f>.14 then
   local w=R(dx*(.35+.45*sin(j*29+b*.092)))
   local sx=x+R((dx-w)*sin(j*14+b*.092))
   line(sx-w,y+j,sx+w,y+j,p[max(3,k-1)])
  end
 end
 ring(x,y,r,p[7]);ring(x,y,r+1,p[5])
 if eclipse then ring(x,y,r-1,p[8]);ring(x,y,r+3,p[6],2) end
 for i=0,3 do orbit(x,y,rad-i*5,b,p[7-i],false) end
 for i=1,9 do
  local a=(i*.258+b*.033)%3.14
  local dx=cos(a)*rad
  dot(x+dx,y+sin(a)*rad*.19-dx*.34,p[8])
 end
 star(x-r*.68,y-r*.74,p[8],3+R(2*(1-b%1)))
end
function T.sky(b,l,title)
 local p=palettes[l]
 box(0,0,480,270,p[1])
 for i,s in ipairs(stars) do
  local x=(s.x-b*s.s*.57)%521-20
  local y=(s.y+b*s.s*.23)%274
  local col=i%7==0 and p[7] or i%3==0 and C.mid or C.shade
  if i%17==0 then star(x,y,(i+floor(b))%4==0 and C.cream or C.ice,1+((i+floor(b))%3==0 and 1 or 0))
  else dot(x,y,col) end
 end
 if not title then
  T.planet(94-14*sin(b*.029),72+8*cos(b*.029),36,b,p,l==5)
  oval(162,44,5,5,p[5]);ring(162,44,5,p[7])
  for j=1,5 do
   local x=(57*j-b*13)%560-20
   local y=(91*j+b*5)%260
   for k=0,j+2 do dot(x+k*2,y-k,p[k==0 and 7 or k<4 and 4 or 3]) end
  end
 end
end
local function eye(x,y,c,k)
 oval(x,y,6*k,4*k,C.black);oval(x,y,5*k,3*k,c);oval(x,y,2*k,3*k,C.black)
 dot(x-2*k,y-1,C.white)
end
-- The pilot is a luna moth. Two separate wing shapes bank around
-- the engine nacelle. The gold whiskers point along the firing vector.
function T.moth(x,y,b,bank,flash)
 x,y=R(x),R(y)
 local flap=R(2*cos(b*tau))
 local A,B,F=flash and C.white or C.cyan,flash and C.ice or C.aqua,flash and C.white or C.sun
 local function shape(a,c) poly(a,c,x,y) end
 shape({-9,1,-15,-7-flap,-14,-14-flap,0,-8,5,-4,7,-1},C.black)
 shape({-7,1,-13,-7-flap,-13,-12-flap,-1,-7,5,-3},A)
 shape({-5,0,-11,-7-flap,-10,-9-flap,-1,-6,4,-3},C.blue)
 line(x-12,y-11-flap,x+3,y-3,C.white)
 line(x-13,y-8-flap,x-2,y-3,C.navy)
 dot(x-9,y-7-flap,F)
 shape({-7,-3,-18,-4,-10,4,-20,10,-7,6,-2,3},C.black)
 shape({-8,-1,-15,-3,-9,3,-15,8,-5,4},B)
 local dy=flap+R(bank*3)
 shape({-8,3,-9,9+dy,-13,13+dy,-9,14+dy,5,10+dy,12,7+dy,9,2,4,-2},C.black)
 shape({-6,3,-7,9+dy,-10,12+dy,-8,12+dy,4,9+dy,10,6+dy,6,0},A)
 shape({-4,3,-6,10+dy,4,7+dy,8,5+dy,4,0},C.blue)
 line(x-9,y+12+dy,x+6,y+7+dy,C.sky)
 line(x-4,y+9+dy,x+1,y+1,C.navy)
 line(x+5,y+9+dy,x+4,y+1,C.navy)
 oval(x+1,y+6+dy,2,2,C.navy);box(x,y+5+dy,2,2,F)
 for i=0,1 do
  line(x+5,y-3,x+13+i*3,y-10+i*6,C.cream)
  dot(x+13+i*3,y-10+i*6,C.orange)
 end
 shape({-13,4,-4,-3,6,-7,13,-6,10,-1,-6,6,-12,6},C.black)
 shape({-11,4,-3,-2,6,-6,12,-5,8,-1,-6,5},F)
 line(x-8,y+2,x+6,y-5,C.white)
 line(x-5,y+3,x+10,y-4,C.orange)
 line(x+4,y-3,x+8,y-5,C.ink)
 box(x+5,y-4,3,2,C.black);dot(x+7,y-4,C.sky)
 for k=0,2 do line(x-9+k*3,y+2-k,x-8+k*3,y+5-k,C.ink) end
 star(x-11,y+5,C.sun,flash and 4 or 2)
end
function T.foe(x,y,kind,b,hit)
 x,y=R(x),R(y)
 local f=R(2*sin(tau*b))
 local function s(a,c,k) poly(a,c,x,y,k) end
 if kind=="fork" then
  local w=7+R(2*cos(b*tau))
  oval(x,y,8,8,C.wine);ring(x,y,10,C.orange,2)
  for _,d in ipairs({-1,1}) do
   line(x,y+10,x+d*w,y,C.sun);line(x,y-10,x+d*w,y,C.sun)
   box(x+d*3-1,y-5,2,6,C.cream)
  end
  box(x-3,y,7,2,C.sun);box(x-1,y,3,6,C.cream);star(x,y+6,C.sun,2)
 elseif kind=="gun" then
  s({-10,2,1,-4,11,0,11,7,2,12,-10,7},C.black)
  s({-9,1,0,-4,10,0,10,5,1,10,-9,5},C.red)
  line(x-9,y+3,x+1,y+8,C.hot);line(x+1,y+8,x+10,y+4,C.wine)
  oval(x,y,9,5,C.wine);oval(x,y-2,7,5,C.rose);box(x-4,y-6,7,2,C.hot)
  for i=0,1 do
   line(x+i*5,y-3+i*2,x-10+i*5,y+2+i*2,C.black)
   line(x+i*5,y-2+i*2,x-10+i*5,y+3+i*2,C.cream)
  end
 else
  for _,d in ipairs({-1,1}) do
   s({3,1,8,-6-f,13,-8-f,10,2,4,6},C.wine,d)
   s({4,0,9,-5-f,12,-6-f,9,-1,3,4},C.rose,d)
   line(x+d*5,y,x+d*11,y-6-f,C.hot)
   line(x+d*4,y+3,x+d*10,y+6+f,C.pink)
   dot(x+d*10,y+6+f,C.cream)
  end
  oval(x,y,7,6,C.red);eye(x,y,hit and C.white or C.cream,1)
 end
end
function T.boss(x,y,b,t,hit)
 x,y=R(x),R(y)
 local r=37+R(2*(1-b%1))
 oval(x,y,r+3,r+3,C.black)
 ring(x,y,r+5,C.orange,2)
 for i=1,16 do
  local a=i*tau/16+b*.09
  local c,d=cos(a),sin(a)
  local rad=r+(i%2==0 and 20 or 9)
  local u,v=x+rad*c,y+rad*d
  line(x+c*r,y+d*r,u,v,C.red)
  poly({x+c*30-d*6,y+d*30+c*6,u-d*3,v+c*3,u+d*3,v-c*3,x+c*30+d*6,y+d*30-c*6},C.wine)
  line(x+c*30-d*5,y+d*30+c*5,u-d*3,v+c*3,C.sun)
  oval(u,v,4,4,C.orange);oval(u,v,2,2,C.plum)
  if (floor(b*2)+i)%4==0 then star(u,v,C.cream,4) end
 end
 for i=0,7 do ring(x,y,r-i,({C.sun,C.orange,C.wine,C.red,C.rose,C.wine,C.plum,C.cream})[i+1]) end
 for i=0,11 do
  local a=i*tau/12-b*.19
  line(x+cos(a)*29,y+sin(a)*29,x+cos(a+.68)*16,y+sin(a+.68)*16,C.red)
  line(x+cos(a)*28,y+sin(a)*28,x+cos(a+.6)*17,y+sin(a+.6)*17,C.rose)
 end
 oval(x,y,19,19,C.wine);ring(x,y,19,C.sun);ring(x,y,16,C.red)
 eye(x,y,hit and C.white or t and C.rose or C.sun,3)
 star(x-6,y-3,C.white,3)
end
return T

local P=require("pixel")
local I=require("inks")
local C=P.c
local box,edge,dot,line,poly,oval,ring,star=P.box,P.edge,P.dot,P.line,P.poly,P.oval,P.ring,P.star
local R=P.round
local sin,cos,abs=math.sin,math.cos,math.abs
local M={}
local fur={
 "...WW..........WW...",
 "...WWW........WWW...",
 "...WPPW..VV..WPPW...",
 "...WPHWWWWWWWWHPW...",
 "...WWWWWWWWWWWWWW...",
 "..LWWWWWWWWWWWWWWL..",
 ".VWWWWWWWWWWWWWWWWV.",
 ".VWWWBBBBBBBBBBWWWV.",
 "BGWWBBBAAABBBAAABWWG",
 "YGWBBBAAABBBBAABBBWG",
 "YGLBBBBBBBBBBBBBBBLG",
 "YOXLWWWWWBNBWWWWWLXY",
 ".OX.LWWWWWWWWWWWL.XO",
 ".....LLWWWWWWWLL....",
 ".......LLVVVLL......"}
local pal={W=C.white,P=C.pink,H=C.hot,L=C.lilac,V=C.purple,B=C.black,A=C.cyan,
 G=C.gold,Y=C.cream,O=C.orange,N=C.rose,X=C.wine}
local function pxmap(rows)
 local t={}
 for j,s in ipairs(rows) do
  for i=1,#s do
   local v=s:sub(i,i)
   if pal[v] then t[#t+1]={i-10,j-15,pal[v],v} end
  end
 end
 return t
end
local head=pxmap(fur)
function M.disc(x,y,w,h,c,rot)
 x,y=R(x),R(y)
 oval(x,y+2,w+1,h+1,C.black);oval(x,y+1,w,h,c)
 oval(x,y,w,h,C.black)
 for i=.58,.91,.15 do
  for j=0,21 do
   local t=j*.3+rot
   dot(x+cos(t)*w*i,y+sin(t)*h*i,j%10<3 and C.lilac or C.grape)
  end
 end
 oval(x,y,w*.37,h*.51,c)
 dot(x,y,C.black)
end
function M.draw(x,y,b,w)
 x,y=R(x),R(y)
 local dir=w.face or 1
 local walk=(w.ground and abs(w.vx)>15)
 local air=not w.ground
 local squat=w.impact and w.clock-w.impact<.085
 local t=b*math.pi*2
 local stride=walk and R(sin(w.clock*24)*4) or 0
 local dy=squat and 3 or walk and -math.abs(R(sin(w.clock*24)*2)) or not air and R(cos(t)*.6) or 0
 local function stroke(a,k,u,h,c,n)
  a=x+dir*a;u=x+dir*u
  local r=n or 0
  for q=-r,r do line(a+q,y+k,u+q,y+h,c);line(a,y+k+q,u,y+h+q,c) end
 end
 -- Bandana streamers and a luminous striped tail.
 local tail=R(3*sin(t*.45))
 stroke(-4,-6+dy,-11,-4+dy,C.black,2)
 stroke(-11,-4+dy,-15,-8+tail,C.black,2)
 stroke(-4,-6+dy,-11,-4+dy,C.lilac,1)
 stroke(-11,-4+dy,-15,-8+tail,C.white,1)
 stroke(-11,-6+dy,-12,-3+dy,C.purple)
 stroke(-15,-8+tail,-16,-12+tail,C.gold,1)
 for _,d in ipairs({-1,1}) do
  local u=d*(3+stride)
  local v=air and (d==1 and -4 or -1) or walk and d*stride>0 and -2 or -1
  stroke(2*d,-7+dy,u,v-2,C.black,2)
  stroke(2*d,-6+dy,u,v-2,C.purple)
  local a=x+dir*u
  box(a-2,y+v-2,6,3,C.black);box(a-1,y+v-2,4,2,C.orange);box(a-2,y+v,6,1,C.lime)
 end
 local by=y+dy
 oval(x,by-10,7,7,C.black);box(x-5,by-13,11,8,C.purple)
 box(x-4,by-12,9,7,C.ink)
 for i=0,2 do box(x-2+i,by-11+2*i,6-i*2,1,C.cyan) end
 box(x,by-11,1,5,C.sky)
 local hand=air and (w.vy>0 and -16 or -11) or -7-stride
 stroke(4,-11+dy,8,hand+dy,C.black,2);stroke(4,-11+dy,8,hand+dy,C.blue,1)
 box(x+dir*8-1,by+hand-1,3,3,C.white)
 local wave=R(2*sin(t))
 stroke(-3,-13+dy,-13,-15+dy+wave,C.pink,1)
 stroke(-13,-15+dy+wave,-19,-13+dy-wave,C.pink,1)
 stroke(-6,-14+dy,-15,-12+dy+wave,C.hot)
 stroke(-5,-13+dy,-11,-10+dy+wave,C.rose)
 box(x-6,by-14,13,3,C.pink)
 local hx=x+dir*(walk and 2 or 1)
 local hy=by-13
 oval(hx,hy-6,11,8,C.black)
 for i=-1,1,2 do poly({2,-10,8,-16,9,-5},C.black,hx,hy,i) end
 for _,v in ipairs(head) do
  dot(hx+v[1]*dir,hy+v[2],v[4]=="A" and b%7>.0 and b%7<.095 and C.black or v[3])
 end
 box(hx-11,hy-9,3,6,C.black);box(hx-10,hy-8,2,5,C.gold)
 box(hx+9,hy-8,2,5,C.gold)
 dot(hx-8,hy-10,C.cream)
end
-- Oversized gig-poster illustration, drawn independently of the small actor.
function M.portrait(x,y,b)
 local dy=R(2*math.sin(b*math.pi*2))
 y=y+dy
 local function block(a,h,w,k,c) box(x+a,y+h,w,k,c) end
 local function draw(a,c,d) poly(a,c,x,y,d) end
 oval(x,y+47,58,39,C.black)
 for d=-1,1,2 do
  local function s(a,c) draw(a,c,d) end
  local function l(a,k,u,h,c) line(x+d*a,y+k,x+d*u,y+h,c) end
  s({8,21,43,25,62,40,68,64,51,66,40,42,25,54,6,38},C.purple)
  s({11,22,43,28,57,39,66,58,57,63,46,40,15,49},C.ink)
  l(49,35,61,58,C.ice);l(51,35,63,57,C.blue)
  for j=0,2 do l(4,39+j*6,21-j*4,40+j*6,C.white);l(4,40+j*6,22-j*4,41+j*6,C.lilac) end
 end
 for j=0,6 do ring(x,y,52-j,j<2 and C.gold or j<5 and C.orange or C.wine) end
 oval(x,y,48,44,C.black)
 for d=-1,1,2 do
  local function s(a,c) draw(a,c,d) end
  local function l(a,k,u,h,c) line(x+d*a,y+k,x+d*u,y+h,c) end
  s({0,-33,14,-33,39,-59,43,-59,45,-14,50,6,39,21,24,31,-1,34},C.black)
  s({0,-30,15,-30,39,-55,41,-54,42,-9,46,8,35,22,19,29,-1,31},C.lilac)
  s({0,-30,15,-29,39,-54,38,-18,43,0,37,13,25,23,-1,27},C.white)
  s({20,-28,36,-46,36,-20},C.pink)
  s({26,-29,34,-40,34,-26},C.hot)
  s({40,-7,47,-17,44,-3,49,0,36,17},C.lilac)
  l(18,-26,38,-52,C.cream)
  -- Chevron headphones.
  s({39,-11,46,-17,54,-16,59,-9,59,10,54,17,45,18,39,11},C.black)
  s({44,-10,49,-14,54,-12,57,-8,57,10,53,15,47,15,44,10},C.orange)
  s({45,-9,50,-12,55,-9,55,7,52,11,46,12},C.gold)
  l(46,-6,46,6,C.cream);l(48,-11,53,-10,C.cream)
  for j=0,3 do l(50,-5+j*4,55,-6+j*4,C.wine) end
 end
 draw({-16,-30,-6,-40,-7,-33,6,-42,4,-33,16,-37,12,-21},C.white)
 draw({-8,-24,-3,-21,-5,-14,3,-19,1,-14,7,-23,2,-21,7,-29},C.rose)
 draw({-41,-10,-32,-15,31,-15,41,-10,39,9,30,16,11,16,0,10,-11,16,-31,16,-39,9},C.purple)
 draw({-39,-9,-32,-13,32,-13,39,-9,37,7,30,13,12,13,0,8,-12,13,-29,13,-37,7},C.black)
 for d=-1,1,2 do
  local function l(a,k,u,h,c) line(x+d*a,y+k,x+d*u,y+h,c) end
  for k=0,4 do
   l(11,-1+k,19,-6+k,C.cyan);l(19,-6+k,28,k,C.cyan)
  end
  for j=0,2 do
   l(27,18+j*2,40+j*3,17+j*4,C.purple)
   l(10+j*3,-11,7+j*3,-8,C.teal)
  end
  l(0,17,4,20,C.black);l(4,20,8,17,C.black)
  l(0,18,4,21,C.black);l(4,21,8,18,C.black)
 end
 draw({-4,12,4,12,0,17},C.pink)
 draw({-29,24,-5,30,28,25,35,29,20,35,-8,38,-35,31},C.pink)
 draw({-20,29,4,32,24,29,8,34,-15,34},C.hot)
 for d=-1,1,2 do
  local u,v=x+d*61,y+57-R(3*math.sin(b*3.14)*d)
  oval(u,v,12,9,C.black);oval(u,v,10,7,C.lilac);oval(u,v-2,10,6,C.white)
  for i=-1,1 do box(u+4*i-1,v+1,2,4,C.purple) end
 end
end
return M

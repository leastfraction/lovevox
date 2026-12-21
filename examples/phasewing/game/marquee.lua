-- Title illustration. The moth's wing cells, eyespots and brass ribs
-- are mirrored around the pitch antenna. The wings follow the quarter.
local P=require("pixel")
local T=require("art")
local V=require("view")
local C=P.c
local box,edge,dot,line,poly,oval,ring,star=P.box,P.edge,P.dot,P.line,P.poly,P.oval,P.ring,P.star
local text,center,R=P.text,P.center,P.round
local floor,sin,cos,abs=math.floor,math.sin,math.cos,math.abs
local tau=math.pi*2
local M={}
local glyphs={
 P={"11111110","11000011","11000011","11111110","11000000","11000000","11000000"},
 H={"11000011","11000011","11000011","11111111","11000011","11000011","11000011"},
 A={"01111110","11000011","11000011","11111111","11000011","11000011","11000011"},
 S={"01111111","11000000","11000000","01111110","00000011","00000011","11111110"},
 E={"11111111","11000000","11000000","11111110","11000000","11000000","11111111"},
 W={"1100000011","1100000011","1100110011","1100110011","1101111011","1111001111","0110000110"},
 I={"1111","1111","1111","1111","1111","1111","1111"},
 N={"11000011","11100011","11110011","11011011","11001111","11000111","11000011"},
 G={"01111111","11000000","11000000","11001111","11000011","11000011","01111110"}}
local function logo(y,b)
 local s="PHASEWING"
 local function letter(i,x,z,ox,oy,thick,ink)
  local c=glyphs[s:sub(i,i)]
  for row=0,27 do
   local l=c[1+floor(row/4)]
   local col=ink or (row<2 and C.white or row<9 and C.sky or row<12 and C.ice or row<14 and C.aqua or
    row==14 and C.water or row==15 and C.cream or row<20 and C.sun or row<24 and C.orange or row<27 and C.rose or C.hot)
   for j=1,#l do
    if l:sub(j,j)=="1" then
     local a=x+ox+(j-1)*z+floor((27-row)/3)
     box(a-thick,y+row+oy-thick,z+thick*2,1+thick*2,col)
    end
   end
  end
  return (#c[1]+1)*z
 end
 for pass=1,4 do
  local x=79
  for i=1,#s do
   local w=letter(i,x,4,0,({5,3,0,0})[pass],({2,1,2,0})[pass],({C.plum,C.red,C.black})[pass])
   x=x+w
  end
 end
 local k=floor(b*.5)%5
 star(91+k*36,y,C.white,4-R((b*2%1)*3))
 star(388-k*36,y+26,C.cream,2)
end
local function wing(x,y,d,b)
 local flap=.96+.06*cos(b*tau)
 local function xy(a,h) return x+d*a,y+h*flap end
 local function sh(a,c)
  local pts={}
  for i=1,#a,2 do pts[i],pts[i+1]=xy(a[i],a[i+1]);pts[i+1]=R(pts[i+1]) end
  poly(pts,c)
 end
 local function l(a,h,u,k,c)
  local x1,y1=xy(a,h);local x2,y2=xy(u,k);line(x1,y1,x2,y2,c)
 end
 -- Hindwing and long tails.
 sh({3,0,59,-9,85,6,79,23,65,34,45,29,46,41,62,64,35,48,17,26},C.black)
 sh({9,4,62,-7,82,7,76,23,63,31,42,26,43,41,56,58,37,46,20,25},C.aqua)
 sh({12,7,53,0,71,13,65,28,40,23,40,38,32,31},C.blue)
 sh({15,9,53,7,61,22,38,19,35,27},C.navy)
 l(17,13,59,20,C.cyan);l(22,17,47,45,C.cream)
 for i=1,3 do
  local u,v=xy(46+i*8,24+i%2*3);oval(u,v,2,2,C.sky)
 end
 -- Forewing, three crystalline panels, brass frame.
 sh({7,0,12,-12,38,-28,87,-42,128,-44,113,-23,91,-5,93,1,61,13,10,7},C.black)
 sh({10,-1,15,-12,39,-26,88,-40,124,-42,108,-21,86,-4,88,0,61,10,11,6},C.sky)
 sh({13,-1,18,-10,41,-23,88,-37,119,-40,104,-21,84,-5,86,-1,60,8,13,5},C.teal)
 sh({17,-4,44,-22,81,-33,60,-14,19,0},C.cyan)
 sh({22,2,60,-11,51,5},C.blue)
 sh({71,-18,87,-34,115,-37,95,-20},C.aqua)
 sh({83,-5,64,5,62,-9,104,-25},C.ice)
 sh({24,-7,48,-21,72,-29,46,-16},C.sky)
 sh({88,-33,115,-37,107,-32,83,-27},C.white)
 l(11,0,88,-37,C.cream);l(18,3,96,-21,C.sun)
 l(47,7,74,-28,C.ink);l(52,7,87,-37,C.ink)
 for i=1,6 do
  local u,v=xy(74+i*6,-2-3*i)
  oval(u,v,2,1,C.cream)
 end
 local u,v=xy(62,-11)
 oval(u,v,13,11,C.navy);ring(u,v,10,C.sun)
 oval(u,v,8,8,C.orange);oval(u,v,7,7,C.wine);oval(u,v,5,5,C.black)
 star(u,v,C.cream,4)
 for i=0,6 do local a,h=xy(45+6*i,-24-1.8*i);dot(a,h,C.white) end
 local a,h=xy(124,-42);star(a,h,C.sky,3)
 for j=1,3 do l(12,-6+j,24,-5+4*j,C.black) end
end
function M.hero(x,y,b)
 for _,d in ipairs({-1,1}) do
  wing(x,y,d,b)
  line(x+3*d,y-13,x+12*d,y-30,C.sun)
  line(x+12*d,y-30,x+25*d,y-38,C.cream);star(x+25*d,y-38,C.sun,2)
  line(x+4*d,y-13,x+18*d,y-23,C.orange)
  dot(x+18*d,y-23,C.white)
  poly({2,9,13,9,28,30,21,35,6,22},C.ink,x,y,d)
  line(x+10*d,y+10,x+21*d,y+29,C.orange)
  line(x+11*d,y+10,x+23*d,y+29,C.sun)
 end
 oval(x,y+5,12,26,C.black)
 oval(x,y-1,10,20,C.orange);oval(x,y-4,8,15,C.cream)
 for j=1,5 do
  box(x-9+j,y+6+j*4,19-j*2,3,j%2==1 and C.sun or C.orange)
 end
 oval(x,y-7,7,9,C.wine);oval(x,y-7,6,8,C.navy)
 oval(x,y-8,4,6,C.aqua);star(x-1,y-10,C.white,3)
 line(x,y-23,x,y-17,C.sun);star(x,y-23,C.white,2)
end
function M.back(level,b)
 T.sky(b,level,true)
 T.planet(240,71,57,b,T.pal[level],true)
 -- Pulse towers on the horizon, then a vanishing-point staff.
 for j=0,47 do
  local x=10*j
  local h=R(14+36*(1+cos(j*.57))*(.6+.22*sin(j*1.7+b*math.pi)))+R(20*abs(cos(j*.9)))
  h=R(h*(.45+abs(x-240)/360))
  box(x,170-h,9,h,C.grape)
  for k=1,h,4 do box(x+1,170-k,7,2,k>h-7 and C.purple or C.plum) end
  if j%4==0 then line(x+4,170-h,x+4,165-h,C.purple);dot(x+4,165-h,C.hot) end
 end
 box(0,168,480,102,C.night)
 for j=-17,17 do line(240+j*9,169,240+j*43,269,C.grape) end
 for k=0,11 do
  local f=k+b%1
  box(0,169+f*f,480,1,k%4==0 and C.purple or C.grape)
 end
 line(0,168,479,168,C.rose)
end
function M.title(b)
 M.back(1,b)
 M.hero(240,72+R(2*sin(b*math.pi)),b)
 logo(105,b)
 box(140,143,201,12,C.black)
 center("A R C A D E    T H E R E M I N",146,C.sun,1)
 V.scope(51,149,80,6,C.cyan);V.scope(349,149,80,6,C.cyan)
end
return M

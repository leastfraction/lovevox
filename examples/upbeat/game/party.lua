-- The rooftop is a foreground layer of the city. All poses follow the
-- song's playhead, with a second wave that starts at the landing point.
local P=require("pixel")
local I=require("inks")
local C=P.c
local box,line,dot,ring,oval,edge=P.box,P.line,P.dot,P.ring,P.oval,P.edge
local R,sin,cos,floor,abs,max=P.round,math.sin,math.cos,math.floor,math.abs,math.max
local tau=2*math.pi
local Party={}
local light={C.cyan,C.pink,C.lime,C.hot,C.gold,C.ice,C.orange,C.mint}
local dark={C.navy,C.grape,C.shadow,C.plum}
local glass={C.lilac,C.ice,C.white,C.blue,C.hot,C.purple,C.sky,C.cyan}
local function heart(x,y,c)
 box(x-3,y-2,3,1,c);box(x+1,y-2,3,1,c)
 box(x-4,y-1,9,3,c)
 for k=1,4 do box(x-4+k,y+1+k,9-k*2,1,c) end
 dot(x-2,y-1,C.white)
end
local function arm(x,y,d,c,ink,raise,tilt,glow)
 local elbow=x+d*(10+R(2*cos(tilt)))
 local hand=x+d*10+R(4*sin(tilt))
 local v=y-1-R(13*raise)
 local tip=v-R(3+11*raise)
 for n=-1,1 do
  line(x+d*4+n,y,elbow+n,v,ink)
  line(elbow+n,v,hand+n,tip,ink)
 end
 box(hand-2,tip-1,5,5,C.black)
 box(hand-1,tip-1,3,3,C.purple)
 box(hand-1,tip+2,3,1,c)
 if glow then
  local u=hand+R(5*sin(tilt))
  line(hand,tip-1,u,tip-9,c)
  line(hand+1,tip-1,u+1,tip-9,c)
  dot(u,tip-9,C.white)
 end
end
local function dancer(i,x,y,b,age,landing)
 local c=light[1+(i*3)%8]
 local ink=dark[1+i%4]
 local phase=b+i*.16
 local hop=max(0,sin(phase*math.pi))
 local wave=0
 if age then
  local t=age-abs(landing-x)/79
  if t>0 then wave=max(0,sin(t*math.pi*.78)) end
 end
 local lift=R((age and 5 or 3)*hop+wave*10)
 local head=x+R(2*sin(phase*math.pi))
 local h=y-19-lift
 local move=phase*math.pi
 local jump=age and .76 or .33
 for d=-1,1,2 do
  local knee=x+4*d
  local foot=x+3*d+R(3*d*wave)
  line(knee,h+10,foot,y-2-lift,C.black)
  line(knee+1,h+10,foot+1,y-2-lift,ink)
  box(foot-2,y-2-lift,5,2,C.black);box(foot-2,y-2-lift,4,1,c)
  local r=max(wave,jump*(.5+.5*sin(move+d)))
  arm(x,h+9,d,c,C.black,r,move+d*1.3,(i+d)%3==0)
 end
 box(x-6,h+4,13,10,C.black);box(x-5,h+5,11,8,ink)
 if i%3==1 then heart(x,h+8,c)
 else box(x-3,h+8,7,1,c);box(x-2,h+10,5,1,c) end
 -- Square cheeks, pointed ears, glowing visors and headphones.
 oval(head,h,9,7,C.black)
 for d=-1,1,2 do
  for j=0,5 do
   line(head+d*7,h-10+j,head+d*(7-j),h-10+j,C.black)
  end
  line(head+d*7,h-10,head+d*4,h-7,c)
  box(head+d*7-1,h-2,3,5,i%2==0 and c or ink)
 end
 box(head-6,h-5,13,10,ink)
 box(head-7,h-3,15,6,C.black)
 if i%3==0 then
  for d=-1,1,2 do
   line(head+2*d,h+1,head+4*d,h-1,c)
   line(head+4*d,h-1,head+6*d,h+1,c)
  end
 elseif i%3==1 then
  box(head-5,h-1,11,2,c);dot(head-3,h-1,C.white)
 else
  for d=-1,1,2 do
   box(head+3*d-2,h-2,5,4,c);dot(head+3*d,h-2,C.white)
  end
 end
 dot(head,h+3,C.hot)
 if i%4==1 then
  box(head-6,h-7,12,3,c);box(head-9,h-5,13,2,c)
 end
end
local function backRow(y,b,age)
 for j=0,12 do
  local x=83+j*16
  local h=y-32-R((age and 5 or 2)*sin(b*math.pi+j))
  local ink=j%2==0 and C.grape or C.plum
  box(x-7,h,15,y-h,C.ink)
  oval(x,h,8,6,ink)
  for d=-1,1,2 do
   P.poly({x+d*2,h-4,x+d*6,h-9,x+d*7,h},ink)
   line(x+3*d,h-1,x+3*d,h+1,light[1+(j+4)%8])
  end
 end
end
local function stack(x,y,c,b)
 box(x-12,y-55,25,55,C.black);edge(x-11,y-54,23,53,C.grape)
 for j=0,1 do
  local h=y-41+24*j
  local r=7+R(2*(1-b%1)^2)
  oval(x,h,10,10,C.grape);oval(x,h,r,r,C.black)
  ring(x,h,r,c,2);ring(x,h,4,C.purple);oval(x,h,2,2,c)
 end
 for k=-2,2 do box(x+4*k-1,y-5,3,2,(k+floor(b*2))%5<2 and c or C.grape) end
end
-- Faceted mirror ball, with the same ears and grin as the DJ.
local function mirror(x,y,b)
 for d=-1,1,2 do
  P.poly({x+d*6,y-12,x+d*15,y-21,x+d*16,y-3},C.black)
  P.poly({x+d*8,y-11,x+d*14,y-18,x+d*14,y-6},C.hot)
 end
 oval(x,y,17,17,C.black)
 for v=-4,4 do
  local h=y+v*3
  local span=floor(math.sqrt(225-v*v*9))
  for u=-5,5 do
   local s=u*4+floor(b*5)%4
   if s>=-span and s<=span-2 then
    local index=(v*7+u*3+floor(b*5/4)*3)%8+1
    box(x+s,h-1,3,2,glass[index])
   end
  end
 end
 ring(x,y,16,C.ice,2)
 box(x-11,y-4,23,8,C.ink)
 for d=-1,1,2 do
  line(x+d*3,y+1,x+d*6,y-2,C.cyan)
  line(x+d*6,y-2,x+d*9,y+1,C.cyan)
 end
 P.star(x+12,y-11,C.white,3+R(2*(1-b%1)))
 P.star(x-12,y+10,C.ice,2)
end
local function rig(y,b,age)
 for d=-1,1,2 do
  local x=180+108*d
  local c=d<0 and C.cyan or C.hot
  local tip=y-108
  for j=0,2 do
   local target=x+d*(58-j*85+42*sin(b*.8))
   line(x,y-54,x+(target-x)*2,y-334,j==1 and c or C.purple)
  end
  box(x-2,tip,5,61,C.black);box(x,tip,1,53,C.purple)
  P.star(x,tip,c,3)
  local u,h=x,tip
  for j=1,12 do
   local xx=x-d*9*j
   local yy=tip+R(12*sin(j*.23))
   line(u,h,xx,yy,C.black)
   line(xx,yy,xx,yy+4,C.black)
   local col=light[(j+floor(b*2))%8+1]
   box(xx-1,yy+3,3,3,col);dot(xx,yy+4,C.white)
   u,h=xx,yy
  end
  stack(x,y,c,b)
 end
 mirror(180,y-89,b)
 if age then
  for d=-1,1,2 do
   for j=1,44 do
    local t=(age-j*.033)%4
    if age>=j*.033 and t<2.9 then
     local u=180+108*d+d*(j*29%85-56)*t
     local v=y-55-(77+j*31%82)*t+52*t*t
     if v<y-24 then
      line(u,v,u+3*sin(t*7+j),v+2*cos(t*7+j),light[1+j%8])
     end
    end
   end
  end
 end
end
function Party.deck(y,b,age,landing)
 rig(y,b,age)
 backRow(y,b,age)
 -- Step aside at the point of touchdown, including off-centre landings.
 local gap=math.min(9,max(1,5+R((landing-180)/21)))
 local t=age and math.min(1,age*2) or 0
 for j=1,8 do
  local shift=(j>=5 and 1-t or 0)+(j>=gap and t or 0)
  dancer(j,180+R(21*(j+shift-5)),y,b,age,landing)
 end
 if age then
  for j=-1,1 do
   local t=(age-abs(j)*.45)%3.9
   if t<2.65 and (j~=0 or t<1.2) then
    heart(landing+j*(21+11*t),y-44-t*23-4*cos(t*3+j),j==0 and C.rose or C.pink)
   end
  end
 end
end
function Party.front(b)
 -- The same crew lines the lip of the stage on the results screen.
 for j=-1,16 do dancer(j,j*24,354,b,b,180) end
 for j=-1,13 do
  local x=j*29+9
  local y=357+R(4*sin(math.pi*(b+j*.32)))
  oval(x,y,16,12,C.black)
  for d=-1,1,2 do
   P.poly({x+d*4,y-9,x+d*11,y-18,x+d*13,y-3},C.black)
   line(x+4*d,y-1,x+7*d,y-3,j%2==1 and C.hot or C.cyan)
  end
  box(x-9,y+7,18,35,C.black)
 end
end
return Party

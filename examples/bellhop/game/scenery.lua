local P=require("ink")
local F=require("cast")
local r,disk,box,line,star,hoop,mix=P.r,P.disk,P.box,P.line,P.star,P.hoop,P.mix
local cos,sin,floor=math.cos,math.sin,math.floor
local S={}
local D,V,W,Y,O,R,T,B=0x1b1734,0x57345a,0xfff8d7,0xffd453,0xe57a26,0xed354d,0x51efd4,0x4277bd
-- zenith, horizon, cloud light, cloud shade, far hills, nearer hills, roof, wall, shadow, lawn, lawn shade
local pal={
 {0x3d8adb,0xffedba,0xfff9d7,0x97cbe2,0x89b8c8,0x5b96ae,0xce5b53,0xffdd9e,0x795678,0xa8ed55,0x32865d},
 {0x4d7fc3,0xffc685,0xffecb0,0xe99790,0xd48985,0x946a8f,0x9b4f67,0xffc478,0x784872,0xffc446,0xa75d32},
 {0x16629f,0x89ffe1,0xcafff1,0x60bad1,0x4fabbc,0x367eaa,0x307fa2,0xb6fff3,0x4b5999,0x68ffe0,0x2a93a4},
 {0x702e75,0xffbb56,0xffc97c,0xe36d60,0xd25e51,0x954357,0x693350,0xffaf68,0x663050,0xff9352,0xba4550},
 {0x342374,0xff93ac,0xffc1a7,0x995fa6,0x9552a1,0x623e92,0x584279,0xfdaca0,0x593572,0xff95c9,0x974890},
 {0x181c54,0xfe766b,0xffba92,0x9d4c7a,0x873e6e,0x543268,0x694068,0xf39a69,0x552d5d,0xffd15a,0xb64b4b}
}
S.pal=pal
local function hash(i,n) return floor((sin(i*98.317+17.532)*43671.53%1)*n) end
local function cloud(x,y,a,c,z)
 for n=1,3 do
  local color=({z,mix(z,c,.62),c})[n]
  for j=-3,3 do
   local q=math.max(4,a-hash(x+j,5)-math.abs(j)*3)
   local h=math.max(3,q-1)
   disk(x+j*floor(a*.76),y+hash(x+j*28,5)-h*.40-(n-1)*a*.17,q+4,h,color)
  end
 end
 for j=1,7 do r(x+hash(x+j*6,5*a)-2.5*a,y+j*1.2,hash(j+x,23)+2,1,j%2==1 and z or c) end
end
local function towers(x,y,w,h,p,flat)
 local shadow,lit,roof=p[9],p[8],p[7]
 if flat then lit=flat;roof=flat;shadow=flat end
 local hw=floor(w/2)
 r(x-hw,y,w,h,shadow)
 r(x-hw+1,y,w-4,h,lit)
 if not flat then
  r(x-hw+1,y+1,3,h,mix(lit,0xffffff,.39))
  r(x+2,y,hw-3,h,mix(lit,shadow,.48))
  for j=9,h-4,13 do
   r(x-4,y+j,3,7,shadow);r(x+3,y+j,2,7,shadow)
   r(x-4,y+j+3,2,3,0xffb853)
   r(x-hw,y+j+8,w,1,mix(lit,shadow,.6))
  end
 end
 for j=0,hw+3 do
  r(x-j,y-2*(hw+3-j)-1,j*2+1,2,roof)
  if not flat then
   r(x+1,y-2*(hw+3-j)-1,j,2,mix(shadow,roof,.5))
   if j%2==0 then r(x-j,y-2*(hw+3-j)-1,j,1,mix(lit,roof,.5)) end
  end
 end
 r(x-hw-3,y,w+6,3,shadow);r(x-hw-2,y,w+3,1,roof)
 r(x,y-w-14,1,11,shadow);r(x,y-w-13,7,3,flat or roof)
end
local function ridge(p,i,close)
 local c=p[close and 6 or 5]
 local y0=close and 172 or 139
 for x=0,799 do
  local y=floor(y0+11*sin(x*.039)+8*cos(x*.011)+(i==4 and hash(floor(x/18),14) or hash(x,3)))
  r(x,y,1,224-y,c)
 end
 for j=1,20 do
  local x=j*38+hash(j,12);local y=y0-hash(j*11,28)
  if i==4 then
   r(x-14,y-13,29,74,c);r(x-8,y-19,15,10,c)
   r(x-11,y-11,2,42,mix(c,p[2],.17))
  elseif i==3 then
   for k=0,9 do r(x-k,y+k*4,1+k*2,6,c) end
   r(x-10,y+40,21,42,c)
   line(x,y,x-9,y+38,mix(c,p[3],.38),2)
  elseif close or i==6 then
   towers(x,y-2,10+hash(j*6,8),67,p,c)
  else
   disk(x,y+17,28,31,c)
  end
 end
end
local function layer(p,i)
 for j=1,13 do
  local x=j*57+10
  local low=155+hash(j+1,25)
  if i==3 then
   towers(x,low-11,22,94,p)
  else
   towers(x,low-5,27,80,p)
   r(x-27,low+22,30,41,p[9]);r(x-26,low+23,21,41,p[8])
   for k=0,9 do r(x-19-k,low+13+k,16+k*2,1,p[7]) end
   for k=1,3 do r(x-29+6*k,low+27,3,6,p[9]) end
  end
 end
 for j=1,39 do
  local x=20*j-8;local y=181+hash(j*4,21)
  disk(x,y+4,17,17,p[9]);disk(x-2,y,15,14,p[6]);disk(x-6,y-6,8,7,mix(p[6],p[8],.21))
 end
 r(0,198,800,26,p[9])
 for j=0,63 do r(hash(j,768),198+hash(j*8,26),hash(j,27)+1,1,p[6]) end
end
local function tower(p,i)
 local sh,lt,roof=p[9],p[8],p[7]
 towers(65,73,43,150,p)
 for j=-1,1,2 do
  towers(65+j*25,105,13,91,p)
  line(65+j*28,94,65+j*40,123,sh,3)
 end
 r(37,117,56,5,sh);r(36,117,57,2,lt)
 r(47,123,35,29,sh)
 disk(64,127,17,10,sh)
 r(48,129,34,10,p[6])
 r(63,118,3,8,roof);F.bell(64,135,2)
 disk(65,94,20,20,sh);disk(65,94,18,18,roof)
 disk(65,94,17,17,lt);disk(65,94,14,14,sh);disk(65,94,13,13,mix(lt,0xffffff,.25))
 for k=0,11 do local t=k*math.pi/6;r(64+cos(t)*11,93+sin(t)*11,2,2,sh) end
end
local function build(i)
 local p=pal[i]
 local a={}
 a.sky=P.make(400,224,function()
  for y=0,223 do
   local f=math.min(1,y/156)
   local col=mix(p[1],p[2],floor(48*f)/48)
   r(0,y,400,1,col)
   if y%5==2 and y<147 then
    P.col(mix(p[1],p[2],f+.018))
    for x=y%2,399,3 do r(x,y,1,1) end
   end
  end
 end)
 a.cloud=P.make(800,224,function()
  for j=1,8 do
   cloud(j*93-38,55+hash(j*7,71),11+hash(j,10),p[3],p[4])
   cloud(j*93-55,118+hash(j*9,24),16,p[3],p[4])
  end
 end)
 a.far=P.make(800,224,function() ridge(p,i,false) end)
 a.hill=P.make(800,224,function() ridge(p,i,true) end)
 a.village=P.make(800,224,function() layer(p,i) end)
 a.tower=P.make(130,224,function() tower(p,i) end)
 return a
end
local cache={}
local function loop(canvas,x)
 x=-floor(x%800)
 P.blit(canvas,x,0)
 if x<-400 then P.blit(canvas,x+800,0) end
end
local function mill(x,y,p,t)
 towers(x,y,33,126,p)
 for j=0,3 do
  local a=t*.49+j*1.5708
  local u,v=cos(a),sin(a)
  for k=10,50 do
   local z=x+u*k;local w=y+14+v*k
   line(z,w,z+v*7,w-u*7,k%9==1 and p[9] or p[3],2)
  end
  line(x,y+14,x+u*51,y+14+v*51,p[9],2)
 end
 disk(x,y+14,5,5,p[9]);disk(x,y+14,3,3,p[8])
end
local function balloon(x,y,i)
 local a=i==5 and 0xe95292 or 0xe9694b
 line(x-7,y+10,x-4,y+21,V);line(x+7,y+10,x+4,y+21,V)
 disk(x,y,14,15,V);disk(x,y,13,14,a)
 disk(x-1,y,9,14,0xffcb71);disk(x-1,y,5,14,a)
 r(x-10,y-8,2,5,W);r(x-7,y+12,14,2,V);r(x-5,y+14,10,2,O)
 box(x-5,y+20,11,7,V,V);r(x-4,y+21,9,2,O);r(x-3,y+23,3,2,Y)
end
function S.init()
 S.canvas=love.graphics.newCanvas(400,224)
 S.shader=love.graphics.newShader("sky.glsl")
end
function S.draw(i,cam,t,a)
 local g=love.graphics
 if not cache[i] then cache[i]=build(i) end
 local b,p=cache[i],pal[i]
 local prev=g.getCanvas()
 local e=a.m:get("eclipse")
 local time=t+a.m:get("tide")*.22
 g.setCanvas(S.canvas)
 P.blit(b.sky,0,0)
 local sx=306-16*sin(cam*.0028)
 local sy=62+math.floor(17*sin(i*1.9))-a.m:get("lift")*6
 for j=3,0,-1 do disk(sx,sy,22+j*5,22+j*5,0xffec9a,j==0 and 1 or .1) end
 disk(sx,sy,19,19,W)
 loop(b.cloud,cam*.11+t*3)
 loop(b.far,cam*.18);loop(b.hill,cam*.27)
 local x0=-floor(cam*.36%536)
 for k=0,1 do
  local x=x0+k*536
  if i==2 or i==1 then mill(x+87,i==1 and 126 or 103,p,time) end
  if i==2 then mill(x+295,117,p,time+2)
  elseif i==3 then
   for l=1,4 do
    local ox=x+l*104
    r(ox,129,19,91,0x85dfe7);r(ox+4,130,4,90,0xadffff)
    for j=1,8 do r(ox+hash(j,17),130+(t*67+j*18)%75,1,8,W) end
   end
  elseif i==4 then
   for j=1,3 do
    local xx=x+64+j*95
    r(xx-28,119-j*14,56,152,p[9]);r(xx-22,111-j*14,43,14,p[7])
    for m=0,4 do r(xx-27,120-j*14+m*14,52,3,p[7]) end
   end
  end
  local ox=x+172
  P.blit(b.tower,ox,0)
  local rot=a.beat*.0654
  line(ox+65,94,ox+65+10*sin(rot),94-10*cos(rot),p[9],2)
  line(ox+65,94,ox+65+7*sin(rot/12+2),94-7*cos(rot/12+2),p[9],2)
 end
 loop(b.village,cam*.46)
 for j=0,2 do
  local bx=(j*265+185-cam*.22-t*5)%676-105
  local by=51+hash(j+i,33)+sin(time*.87+j)*6
  if i==5 or i==6 then
   for h=1,5 do
    local xx=bx+h*39-122
    local yy=by+sin(h+time*.67)*21
    disk(xx,yy,5,8,0xe45b55);r(xx-3,yy-4,6,9,Y);r(xx-1,yy-4,2,9,W)
    r(xx-2,yy+7,5,2,p[9]);r(xx,yy+9,1,5,O)
   end
  elseif i~=4 then balloon(bx,by,i) end
 end
 for j=1,9 do
  local x=(cam*-.19+j*13+t*17)%680-95
  local y=48+sin(j*.6)*11+sin(t*.7)*8
  local alt=sin(t*6-j)*2;line(x-3,y+alt,x,y,p[9]);line(x,y,x+4,y+alt,p[9])
 end
 g.setCanvas(prev)
 g.setShader(S.shader);P.blit(S.canvas,0,0);g.setShader()
 if e>.16 then
  disk(sx,sy,17,17,0xfff6dc,e);disk(sx+5,sy-4,14,14,0x949ada,e*.88)
  for j=1,75 do
   local x=(hash(j,400)-floor(cam*.06))%400;local y=hash(j*8,119)
   r(x,y,1,1,0xfffdea,e*(.62+.38*sin(t*3+j)))
   if j%12==0 and e>.62 then star(x,y,0xfde4fb,1+floor((1+sin(t*3+j))*.85)) end
  end
 end
 if a.m:get("rush")>.68 then
  for j=1,9 do r((hash(j,412)-floor(t*185))%412-12,43+hash(j*5,142),hash(j,11)+4,1,W,.33) end
 end
end
return S

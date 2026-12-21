local P=require("ink")
local r,box,disk,line,star,hoop=P.r,P.box,P.disk,P.line,P.star,P.hoop
local floor,sin,cos=math.floor,math.sin,math.cos
local D,V,W,Y,O,R,M,T,B=0x1b1734,0x503052,0xfff8d7,0xffd453,0xe57a26,0xed354d,0xff8a90,0x51efd4,0x4277bd
local F={}; local hero={}
local pal={d=D,s=0xb7c1d9,f=0xfffbea,p=0xff8d95,n=0xfe546a,b=0x56b8d4,t=T,w=0xffffff,g=Y,o=O,r=R,u=0x293559,v=V,c=0xb64436}
local face=[[
.......dddddd...
.....ddffffffd..
....dfffwwwwffd.
...dfffdduuffffd
..dfffddtddffddd
..dfffdbtbdfdttd
..duuudbbbduudbd
..dfffdddduffffd
..dffppfffdwfdnd
...dffffsfdfffd.
....dssfffffdd..
...drrrrrgggd...
..dcrnnrrrood...
...dddddddddd...]]
local ears={[[
......dd..dd....
.....dffd dfd...
.....dfpddfpf d.
.....dfpddfpfd..
.....dfpfdpfdd..
.....dsffsfdd...
......dsfsfd....]],[[
..ddd...dd......
.dfffd.dffd.....
.dfpffdffpfd....
..dfppdfpfd.....
...dfppdffd.....
....dsfssf d....
.....dssffd.....]],[[
................
................
.ddddd.dddd.....
dfffffdfpffd....
dsfpppffppfd....
.ddssfffssfd....
...ddddssfd.....]]}
local function makeBunny(k)
 return P.make(42,32,function()
  local x=15
  local y=(k==6 and 2 or 0)+(k==1 and 1 or 0)
  local running=k>=2 and k<=5
  local function boot(a,b)
   box(a,b,7,5,0xc04339,D);r(a+2,b+1,3,1,0xff9571);r(a+1,b+3,5,1,O)
  end
  if k==2 or k==4 then boot(x-1,26);boot(x+9,24)
  elseif k==5 then boot(x,25);boot(x+7,26)
  elseif k==6 then boot(x+3,27);boot(x+8,27)
  else boot(x+4,26);boot(x+9,26) end
  disk(x+2,22+y,4,4,D);disk(x+2,22+y,3,3,0xdde3ef)
  box(x+3,17+y,11,11,0x3866a2,D);r(x+6,20+y,6,4,0x73d4de)
  box(x+1,19+y,7,8,O,D);r(x+2,20+y,5,2,Y);r(x+4,21+y,1,2,W)
  for i=0,(running and 16 or 10) do
   local yy=17+y+floor(sin(i*.38+k)*1.3)+floor(i*(running and -.05 or .31))
   r(x+5-i,yy,1,5,D);r(x+5-i,yy+1,1,3,R);r(x+5-i,yy+1,1,1,0xff8b62)
  end
  P.sprite(ears[k==1 and 1 or (k==4 or k==5) and 3 or 2],pal,x-1,0+y)
  P.sprite(face,pal,x,6+y)
  if k==6 then r(x+9,14+y,2,1,D) end
  local by=19+y+((k==4 or k==2) and -2 or 0)
  disk(x+12,by+3,3,3,D);disk(x+12,by+3,2,2,W)
  r(x+14,by,4,7,D);r(x+15,by+1,2,4,Y)
  box(x+13,by+2,7,6,O,D);r(x+14,by+3,4,3,Y);r(x+15,by+3,1,2,W)
  r(x+12,by+6,9,2,D);r(x+13,by+6,7,1,Y);r(x+16,by+8,2,1,D)
 end)
end
function F.init()
 for k=1,6 do hero[k]=makeBunny(k) end
end
function F.bunny(x,y,k,dir,s,a)
 s=s or 1
 P.blit(hero[k],x-(dir==1 and 23 or -23)*s,y-31*s,s,dir==-1,a)
end
function F.bell(x,y,s,tone)
 local c=tone or Y
 local function b(l,t,w,h,q) r(x+l*s,y+t*s,w*s,h*s,q) end
 b(-2,-7,5,4,D);b(-1,-6,3,2,c);b(0,-5,1,1,D)
 b(-4,-4,9,8,D);b(-5,-2,11,8,D);b(-6,3,13,4,D);b(-2,6,5,2,D)
 b(-3,-3,7,6,c);b(-4,-1,9,5,c);b(-5,4,11,2,c);b(-1,6,3,1,O)
 b(-2,-2,3,1,W);b(-3,-1,1,3,W);b(3,-1,1,4,tone and B or O)
 b(-4,3,9,1,tone and B or O);b(-5,4,8,1,W)
end
function F.bird(x,y,t,k)
 local col=({0xffda42,0x56efdf,0xff8297})[k or 1]
 local d=sin(t*10)>0 and 1 or -1
 disk(x,y,6,5,D);disk(x,y,5,4,col)
 r(x+2,y-2,2,2,D);r(x+2,y-2,1,1,W);r(x+5,y,3,2,O)
 r(x-2,y+2,4,2,W);r(x-3,y-6,5,1,D);r(x-4,y-7,3,1,R)
 line(x-4,y,x-9,y+d*4,D,3);line(x-4,y+1,x-8,y+1+d*4,W,2)
 r(x-3,y-4,4,1,W)
end
function F.enemy(e,t,beat)
 local x,y,d=e.x,e.y,e.dir or -1
 if e.kind=="press" then
  r(x-4,16,8,y-41,D);r(x-2,16,2,y-41,B)
  for i=24,y-30,6 do r(x-3,i,6,2,V) end
  if e.warn>1 and e.warn<2 then
   for i=y,180,6 do r(x-12,i,25,2,R,.44) end
  end
  box(x-14,y-33,29,29,0x803454,D)
  for i=-12,9,6 do
   r(x+i,y-5,5,3,D);r(x+i+1,y-2,3,2,D);r(x+i+1,y-5,3,3,W)
   line(x+i,y-31,x+i+4,y-27,Y,2)
  end
  r(x-12,y-22,25,10,D);r(x-9,y-20,6,3,R);r(x+4,y-20,6,3,R);return
 end
 if e.kind=="moth" then
  local flap=sin(t*29)*5
  for i=-1,1,2 do
   disk(x+i*8,y-12+flap,7,4,D);disk(x+i*8,y-12+flap,6,3,0xffcfb5)
   r(x+i*10-1,y-13+flap,3,3,R)
  end
 else
  for i=-1,1,2 do box(x+i*6-3+floor(sin(t*15)*2)*i,y-5,7,5,0xa14553,D) end
 end
 local sp=e.kind=="spike"
 if sp then
  for i=-1,1 do for j=0,4 do
   r(x+i*6-j,y-21+j*2,2*j+1,2,D);if j>0 then r(x+i*6-j+1,y-21+j*2,2*j-1,2,W) end
  end end
 else
  r(x-1,y-19,3,6,D);box(x-5,y-21,6,5,Y,D);box(x,y-21,6,5,Y,D)
 end
 disk(x,y-9,11,8,D);disk(x,y-10,10,6,sp and 0xdd2749 or 0x7541ac)
 r(x-6,y-15,10,2,sp and 0xff9967 or 0xb58aea)
 box(x-8+d,y-12,17,9,D,D)
 for i=-1,1,2 do
  r(x+2*d+4*i-1,y-9,3,4,Y);r(x+d+4*i-1,y-10,3,2,W)
  r(x+9*i,y-10,2,3,O)
 end
 r(x-8,y-4,17,2,sp and R or 0xda5f59)
end
function F.cuckoo(b,t,beat)
 local x,y=b.x,b.y
 if b.inv>0 and floor(t*14)%2==0 then return end
 for i=-1,1,2 do
  local a=sin(t*8)*.59
  for j=0,4 do
   local X=x+i*(43-j*4)
   local Y1=y-18+j*7+a*29
   line(x+i*9,y-4,X,Y1,D,5);line(x+i*9,y-3,X,Y1+1,j%2==0 and R or O,3)
   line(x+i*21,y-8+j*3,X,Y1,Y,1)
  end
  disk(x+i*18,y+16,6,6,D);disk(x+i*18,y+16,4,4,Y)
 end
 disk(x,y,24,25,D);disk(x,y,22,23,0x743b6b);disk(x,y-4,20,18,0xba4b57)
 r(x-13,y-26,27,5,D);r(x-11,y-29,23,6,O)
 for i=-1,1 do r(x+i*10-2,y-34,5,10,Y);star(x+i*10,y-34,W,2) end
 for i=-1,1,2 do
  disk(x+i*10,y-6,11,11,D);disk(x+i*10,y-6,10,10,Y);disk(x+i*10,y-6,8,8,D)
  disk(x+i*10,y-6,6,6,b.shot-beat<.55 and R or W)
  disk(x+i*10,y-6,3,4,D);r(x+i*10-1,y-9,2,2,W)
  line(x+i*2,y-11,x+i*19,y-20,D,4);line(x+i*2,y-13,x+i*19,y-22,R,3)
 end
 for j=0,7 do r(x-7+j,y-2+j,15-j*2,1,D);if j<6 then r(x-5+j,y-1+j,11-j*2,1,Y) end end
 F.bell(x,y+15,1)
end
return F

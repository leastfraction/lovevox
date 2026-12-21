local R=require("routes")
-- Coordinates mark the walking surface. Platforms are one-way except the brass parcel blocks.
local function build(i)
 local w={pl={},en={},items={},seals={},springs={},flags={},signs={},shots={},route=i,records={},notes=0}
 local x,n=0,0
 local function p(a,y,b,k,mode)
  local t={x=x+a,y=y,w=b,top=y,base=x+a,kind=k or "land",mode=mode}
  w.pl[#w.pl+1]=t
  return t
 end
 local function note(a,y)
  w.notes=w.notes+1
  w.items[#w.items+1]={x=x+a,y=y,d=math.min(8,math.max(1,math.floor((182-y)/17)+1))}
 end
 local function line(a,y,c,step,up)
  for j=0,c-1 do note(a+j*step,y-(up or 0)*j) end
 end
 local function arc(a,y,c,step,h)
  for j=0,c-1 do note(a+j*step,y-math.floor(h*math.sin(j*math.pi/(c-1)))) end
 end
 local function mob(a,y,d,t)
  w.en[#w.en+1]={base=x+a,x=x+a,y=y,top=y,span=d or 25,kind=t or "beetle",phase=#w.en*1.83}
 end
 local function parcel(a,y,k)
  local b=p(a,y,20,"box");b.prize=k
 end
 local function seal(a)
  w.seals[#w.seals+1]={x=x+a,y=180}
 end
 local function spring(a)
  w.springs[#w.springs+1]={x=x+a,y=180}
 end
 local function sign(a,msg)
  w.signs[#w.signs+1]={x=x+a,msg=msg}
 end
 local function bird(a,y)
  w.items[#w.items+1]={x=x+a,y=y,bird=#w.records+1}
  w.records[#w.records+1]=w.items[#w.items]
 end
 local function flag(a)
  w.flags[#w.flags+1]={x=x+a,y=180}
 end
 p(0,180,206); flag(16)
 if i==1 then sign(89,"ARROWS  +  Z JUMP") else sign(95,({"","RIDE THE LIFTS","PHASE BRIDGES","MIND THE PRESS","RING IN MIDAIR","BREAK THE CLOCK"})[i]) end
 line(117,158,4,20)
 x=206
 local length=216
 for typ in R[i][9]:gmatch("%a+") do
  n=n+1
  if typ=="walk" then
   p(0,180,216); parcel(59,125,"heart"); parcel(79,125);parcel(99,125)
   line(55,100,3,23); mob(167,180,27)
  elseif typ=="meadow" then
   p(0,180,216); p(77,138,75,"rail");line(79,116,4,21); mob(104,180,42); line(161,162,3,19)
  elseif typ=="span" then
   p(0,180,62);p(137,180,79);arc(42,160,6,23,48)
  elseif typ=="steps" then
   p(0,180,216);p(14,145,52,"rail");p(79,116,48,"rail");p(144,86,62,"rail")
   line(34,126,3,64,30);mob(129,180,59)
  elseif typ=="rook" then
   p(0,180,216); spring(42);p(78,85,103,"rail");line(98,66,4,20)
   mob(142,180,30,"spike")
  elseif typ=="trill" then
   p(0,180,216);sign(31,"X  RING DASH");seal(142);line(167,161,3,18);p(82,139,37,"rail")
  elseif typ=="bridge" or typ=="veil" then
   p(0,180,43);p(173,180,43)
   local moon=typ=="bridge"
   p(65,166,86,"phase",moon)
   p(68,131,80,"phase",not moon)
   arc(30,145,6,31,44);line(83,151,3,22)
  elseif typ=="mill" then
   p(0,180,216); p(58,123,93,"bob"); mob(97,180,65)
   arc(57,106,5,24,25); parcel(174,116,"heart")
  elseif typ=="boxes" then
   p(0,180,216);parcel(43,124);parcel(63,124,"heart");parcel(83,124);parcel(143,89)
   mob(177,180,25);line(43,104,5,26,8)
  elseif typ=="bank" then
   p(0,180,216);p(47,146,89,"rail");mob(78,146,21);line(40,165,5,21)
   p(148,101,56,"rail");line(163,83,2,22)
  elseif typ=="skips" then
   p(0,180,36);p(55,162,48,"crumble");p(122,143,48,"crumble");p(99,176,35,"rail");p(182,180,34)
   line(34,148,5,33,11)
  elseif typ=="hall" then
   p(0,180,216);flag(86);parcel(158,123,"heart");line(18,162,3,18)
  elseif typ=="chord" then
   p(0,180,216);p(15,138,43,"rail");p(72,111,52,"phase",true);p(133,97,67,"phase",false)
   mob(88,180,41);mob(170,180,18,"spike");line(26,116,6,31,8)
  elseif typ=="arch" then
   p(0,180,216);p(18,138,180,"rail")
   line(37,160,7,23); mob(84,138,49);mob(136,180,21);line(73,93,4,21)
  elseif typ=="feet" then
   p(0,180,216);mob(54,180,25);mob(119,180,22);mob(180,180,20)
   arc(24,140,7,28,45)
  elseif typ=="lift" then
   p(0,180,44);p(166,180,50);p(76,156,63,"slide");arc(26,151,7,27,56)
  elseif typ=="garden" then
   p(0,180,216);spring(45);mob(131,180,42,"spike");p(108,85,96,"rail")
   arc(58,82,6,25,29)
  elseif typ=="arc" then
   p(0,180,51);p(130,180,86);mob(171,137,35,"moth");arc(25,161,7,22,51)
  elseif typ=="rocks" then
   p(0,180,216);p(40,143,52,"rail");p(136,121,62,"rail")
   mob(107,180,46,"spike");mob(115,94,37,"moth");line(42,121,6,24,6)
  elseif typ=="press" then
   p(0,180,216);mob(70,180,0,"press");mob(154,180,0,"press")
   line(19,158,8,26)
  elseif typ=="fan" then
   p(0,180,216);spring(21);seal(163);p(49,93,58,"slide");mob(128,119,22,"moth");line(26,77,5,28)
  elseif typ=="arena" then
   w.arena=x
   p(0,180,538);p(129,126,65,"rail");p(322,126,65,"rail")
   w.boss={x=x+272,base=x+272,y=123,hp=6,inv=0,shot=0}
   x=x+322
  else error(typ) end
  local spots=({
   {[4]={175,65},[9]={155,68},[16]={111,107}},
   {[2]={151,67},[7]={91,100},[13]={83,69}},
   {[5]={145,65},[11]={108,86},[18]={105,107}},
   {[4]={135,91},[8]={75,69},[15]={166,75}},
   {[3]={97,106},[9]={151,99},[16]={92,76}},
   {[1]={150,66},[5]={138,94},[8]={111,86}}
  })[i][n]
  if spots then bird(spots[1],spots[2]) end
  x=x+length
 end
 assert(#w.records==3)
 p(0,180,322)
 line(27,162,5,19)
 w.finish=x+174
 w.width=x+322
 return w
end
return build

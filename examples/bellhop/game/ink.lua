-- 400 by 224, nearest pixels. All glyphs and graphics for this game are constructed here and in art.lua.
local g=love.graphics
local floor,abs=math.floor,math.abs
local P={}
local colors={}
function P.col(c,a)
 local t=colors[c]
 if not t then
  t={math.floor(c/65536)%256/255,math.floor(c/256)%256/255,c%256/255}
  colors[c]=t
 end
 if a then g.setColor(t[1],t[2],t[3],a) else g.setColor(t) end
end
local function r(x,y,w,h,c,a)
 if c then P.col(c,a) end
 g.rectangle("fill",floor(x+.5),floor(y+.5),w,h)
end
P.r=r
function P.mix(a,b,t)
 local z=0
 for i=0,2 do local q=256^i
  z=z+floor(floor(a/q)%256*(1-t)+floor(b/q)%256*t+.5)*q
 end
 return z
end
function P.line(x,y,X,Y,c,w)
 local dx,dy=X-x,Y-y
 local n=math.max(abs(dx),abs(dy),1)
 P.col(c)
 for i=0,n do r(x+dx*i/n,y+dy*i/n,w or 1,w or 1) end
end
function P.disk(x,y,a,b,c,alpha)
 P.col(c,alpha)
 b=math.max(1,b)
 for i=-b,b do local half=floor(a*math.sqrt(1-i*i/(b+.22)^2)+.25)
  r(x-half,y+i,half*2+1,1)
 end
end
function P.hoop(x,y,a,c,w,b)
 local n=math.ceil(a*6)
 P.col(c)
 for i=1,n do local t=i*6.28318/n; r(x+math.cos(t)*a,y+math.sin(t)*(b or a),w or 1,w or 1) end
end
function P.box(x,y,w,h,bg,border)
 r(x+2,y,w-4,h,border);r(x,y+2,w,h-4,border);r(x+1,y+1,w-2,h-2)
 r(x+2,y+1,w-4,h-2,bg);r(x+1,y+2,w-2,h-4)
end
function P.star(x,y,c,n)
 r(x-n,y,n*2+1,1,c);r(x,y-n,1,n*2+1)
 if n>2 then r(x-1,y-1,3,3) end
 r(x,y,1,1,0xfffbee)
end
local font={
 A="0E11111F111111",B="1E11111E11111E",C="0F10101010100F",D="1E11111111111E",E="1F10101E10101F",
 F="1F10101E101010",G="0F10101311110F",H="1111111F111111",I="0E04040404040E",J="0702020212120C",
 K="11121418141211",L="1010101010101F",M="111B1515111111",N="11191513111111",O="0E11111111110E",
 P="1E11111E101010",Q="0E11111115120D",R="1E11111E141211",S="0F10100E01011E",T="1F040404040404",
 U="1111111111110E",V="11111111110A04",W="1111111515150A",X="11110A040A1111",Y="11110A04040404",Z="1F01020408101F",
 ["0"]="0E11131519110E",["1"]="040C040404040E",["2"]="0E11010204081F",["3"]="1E01010E01011E",["4"]="02060A121F0202",
 ["5"]="1F10101E01011E",["6"]="0E10101E11110E",["7"]="1F010202040808",["8"]="0E11110E11110E",["9"]="0E11110F01010E",
 ["!"]="04040404040004",["?"]="0E110102040004",["."]="00000000000004",[","]="00000000000408",["-"]="0000000E000000",
 ["+"]="0004041F040400",["/"]="01010204081010",["'"]="04040800000000",[":"]="00040000000400",["#"]="0A1F0A0A1F0A00",
 ["<"]="01020408040201",[">"]="10080402040810",["="]="00001F001F0000",["%"]="19190204081313",["|"]="04040404040404",
 ["["]="0E08080808080E",["]"]="0E02020202020E",["*"]="00150E1F0E1500",["("]="02040808080402",[")"]="08040202020408"}
local atlas,quads={}
function P.init()
 g.setDefaultFilter("nearest","nearest")
 atlas=g.newCanvas(96,48);quads={}
 g.setCanvas(atlas);g.clear()
 for key,s in pairs(font) do
  local i=key:byte()-32
  local x,y=i%16*6,floor(i/16)*8
  for row=0,6 do local bits=tonumber(s:sub(row*2+1,row*2+2),16)
   for col=0,4 do if bit.band(bits,2^(4-col))>0 then r(x+col,y+row,1,1,0xffffff) end end
  end
  quads[key]=g.newQuad(x,y,5,7,96,48)
 end
 g.setCanvas()
end
function P.txt(str,x,y,c,scale,align,shade)
 str=tostring(str):upper()
 scale=scale or 1
 local width=(#str*6-1)*scale
 if align=="c" then x=x-width/2 elseif align=="r" then x=x-width end
 x,y=floor(x+.5),floor(y+.5)
 if shade then P.txt(str,x,y+scale,shade,scale) end
 P.col(c or 0xffffff)
 for i=1,#str do
  local q=quads[str:sub(i,i)]
  if q then g.draw(atlas,q,x+(i-1)*6*scale,y,0,scale,scale) end
 end
end
function P.make(w,h,fn)
 local old=g.getCanvas()
 local canvas=g.newCanvas(w,h)
 g.push("all");g.setCanvas(canvas);g.clear(0,0,0,0);g.origin()
 fn()
 g.pop();g.setCanvas(old)
 return canvas
end
function P.blit(c,x,y,k,flip,a)
 local s=k or 1
 g.setColor(1,1,1,a or 1)
 g.draw(c,floor(x+.5),floor(y+.5),0,flip and -s or s,s)
end
function P.sprite(s,pal,x,y)
 local i=0
 for row in s:gmatch("[^\n]+") do
  for col=1,#row do local c=pal[row:sub(col,col)]
   if c then r(x+col-1,y+i,1,1,c) end
  end
  i=i+1
 end
end
return P

-- Immediate mode integer raster, one small RGBA upload per frame. All the
-- art and both bitmap alphabets live in Lua. Coordinates are in CRT pixels.
local ffi=require("ffi")
local D=require("charts")
local W,H=D.W,D.H
local P={W=W,H=H,limit=H}
local floor,min,max,abs=math.floor,math.min,math.max,math.abs
local function rnd(x) return floor(x+.5) end
P.round=rnd
local function hex(s)
    return 4278190080+tonumber(s:sub(5,6),16)*65536+tonumber(s:sub(3,4),16)*256+tonumber(s:sub(1,2),16)
end
P.hex=hex
local C={
    black="040718",night="080d25",ink="0c1432",deep="101b42",slate="1d2e55",shade="2d4770",
    mid="496291",muted="8298be",foam="f9f5d9",white="ffffff",sky="aefaff",ice="75e6fb",
    cyan="31efec",aqua="0dbbcc",blue="177cb1",teal="175279",water="103855",kelp="235777",navy="0c223c",
    sun="ffcd64",cream="ffecab",orange="ff8345",salmon="ff8875",rose="ff4b80",pink="ff3498",
    hot="ff96b2",red="c12365",wine="761954",plum="46194c",lilac="cc93fb",purple="714389",grape="382452",
}
for k,v in pairs(C) do C[k]=hex(v) end
P.c=C
local buf
function P.init()
    P.data=love.image.newImageData(W,H,"rgba8")
    buf=ffi.cast("uint32_t*",P.data:getFFIPointer())
    P.buf=buf
    P.image=love.graphics.newImage(P.data)
    P.image:setFilter("nearest","nearest")
end
function P.show(integer)
    P.image:replacePixels(P.data)
    local w,h=love.graphics.getDimensions()
    local k=min(w/W,h/H)
    if integer and k>1 then k=floor(k) end
    local x,y=floor((w-W*k)/2),floor((h-H*k)/2)
    love.graphics.setColor(1,1,1)
    love.graphics.draw(P.image,x,y,0,k,k)
    P.ox,P.oy,P.zoom=x,y,k
end
local function dot(x,y,c)
    x,y=rnd(x),rnd(y)
    if x>=0 and x<W and y>=0 and y<P.limit then buf[y*W+x]=c end
end
local function box(x,y,w,h,c)
    x,y=rnd(x),rnd(y)
    local x1,y1=max(0,x),max(0,y)
    local x2,y2=min(x+rnd(w),W)-1,min(y+rnd(h),P.limit)-1
    if x1>x2 then return end
    for j=y1,y2 do
        local at=W*j
        for i=at+x1,at+x2 do buf[i]=c end
    end
end
local function edge(x,y,w,h,c)
    box(x,y,w,1,c);box(x,y+h-1,w,1,c)
    box(x,y,1,h,c);box(x+w-1,y,1,h,c)
end
local function line(x,y,xx,yy,c)
    x,y,xx,yy=rnd(x),rnd(y),rnd(xx),rnd(yy)
    local dx,dy=abs(xx-x),-abs(yy-y)
    local sx,sy=x<xx and 1 or -1,y<yy and 1 or -1
    local err=dx+dy
    while true do
        if x>=0 and x<W and y>=0 and y<P.limit then buf[y*W+x]=c end
        if x==xx and y==yy then return end
        local e2=err*2
        if e2>=dy then err=err+dy;x=x+sx end
        if e2<=dx then err=err+dx;y=y+sy end
    end
end
local function oval(x,y,rx,ry,c)
    x,y,rx,ry=rnd(x),rnd(y),rnd(rx),max(1,rnd(ry))
    for i=-ry,ry do
        local h=rnd(rx*math.sqrt(1-i*i/(ry*ry)))
        box(x-h,y+i,2*h+1,1,c)
    end
end
local function ring(x,y,r,c,skip)
    if r<=0 then return end
    local step=skip or 1
    for k=0,floor(r*.707107),step do
        local j=rnd(math.sqrt(r*r-k*k))
        dot(x+j,y+k,c);dot(x+j,y-k,c);dot(x-j,y+k,c);dot(x-j,y-k,c)
        dot(x+k,y+j,c);dot(x+k,y-j,c);dot(x-k,y+j,c);dot(x-k,y-j,c)
    end
end
-- Scanline polygon fill with optional translation and horizontal reflection.
local function poly(points,c,ox,oy,fac)
    ox,oy,fac=ox or 0,oy or 0,fac or 1
    local y0,y1=9999,-9999
    for i=2,#points,2 do y0=min(y0,points[i]);y1=max(y1,points[i]) end
    local cut={}
    for y=y0,y1 do
        local n=0
        local a,b=points[#points-1],points[#points]
        for i=1,#points,2 do
            local u,v=points[i],points[i+1]
            if (b>y)~=(v>y) then
                local x=ox+fac*(a+(y-b)*(u-a)/(v-b))
                n=n+1
                local j=n
                while j>1 and cut[j-1]>x do cut[j]=cut[j-1];j=j-1 end
                cut[j]=x
            end
            a,b=u,v
        end
        for j=1,n-1,2 do box(cut[j],y+oy,rnd(cut[j+1])-rnd(cut[j])+1,1,c) end
    end
end
P.dot,P.box,P.edge,P.line,P.oval,P.ring,P.poly=dot,box,edge,line,oval,ring,poly
local glyphs={
 A="0E11111F111111",B="1E11111E11111E",C="0F10101010100F",D="1E11111111111E",
 E="1F10101E10101F",F="1F10101E101010",G="0F10101311110F",H="1111111F111111",
 I="1F04040404041F",J="0702020212120C",K="11121418141211",L="1010101010101F",
 M="111B1515111111",N="11191513111111",O="0E11111111110E",P="1E11111E101010",
 Q="0E11111115120D",R="1E11111E141211",S="0F10100E01011E",T="1F040404040404",
 U="1111111111110E",V="111111110A0A04",W="11111115151B11",X="11110A040A1111",
 Y="11110A04040404",Z="1F01020408101F",
 ["0"]="0E11131519110E",["1"]="040C040404040E",["2"]="0E11010204081F",
 ["3"]="1E01010E01011E",["4"]="02060A121F0202",["5"]="1F10101E01011E",
 ["6"]="0E10101E11110E",["7"]="1F010204080808",["8"]="0E11110E11110E",
 ["9"]="0E11110F01010E",["-"]="0000001F000000",["+"]="0004041F040400",
 ["/"]="01010204081010",["."]="00000000000606",[":"]="00060600060600",
 ["!"]="04040404040004",["?"]="0E110102040004",["'"]="06060400000000",
 ["<"]="02040810080402",[">"]="08040201020408",["="]="00001F001F0000",
 ["["]="0E08080808080E",["]"]="0E02020202020E",["%"]="19190204081313",
 [","]="00000000000604",["#"]="0A0A1F0A1F0A0A",["*"]="0004150E150400",
 ["("]="02040808080402",[")"]="08040202020408",["|"]="04040404040404",
 ["_"]="0000000000001F",["&"]="0C12140C15120D"
}
local tiny={
 A="25755",B="65656",C="34443",D="65556",E="74647",F="74644",G="34553",H="55755",
 I="72227",J="11152",K="55655",L="44447",M="57755",N="65555",O="25552",P="65644",
 Q="25573",R="65655",S="34216",T="72222",U="55557",V="55552",W="55775",X="55255",
 Y="55222",Z="71247",["0"]="75557",["1"]="26227",["2"]="71247",["3"]="71217",
 ["4"]="55711",["5"]="74617",["6"]="34757",["7"]="71122",["8"]="75757",["9"]="75711",
 ["-"]="00700",["+"]="02720",["/"]="11244",["."]="00002",[":"]="02020",["!"]="22202",
 ["?"]="61202",["'"]="22000",["<"]="12421",[">"]="42124",["="]="07070",["%"]="51245",
 ["|"]="22222",["#"]="57575",["["]="64446",["]"]="31113",["*"]="05250",["("]="24442",[")"]="21112"
}
local function compile(font,w,h,n)
    local dest={}
    for key,s in pairs(font) do
        local a={}
        for y=0,h-1 do
            local val=tonumber(s:sub(y*n+1,y*n+n),16)
            for x=0,w-1 do
                if math.floor(val/2^(w-x-1))%2==1 then a[#a+1]=x;a[#a+1]=y end
            end
        end
        dest[key:byte()]=a
    end
    return dest
end
local normal,small=compile(glyphs,5,7,2),compile(tiny,3,5,1)
local function txt(s,x,y,c,scale,align,spacing)
    s=tostring(s)
    local f=scale==0 and small or normal
    local z=scale==0 and 1 or (scale or 1)
    local adv=((scale==0 and 3 or 5)+1)*z+(spacing or 0)
    local w=#s*adv-z-(spacing or 0)
    if align=="c" then x=x-w*.5 elseif align=="r" then x=x-w end
    x,y=rnd(x),rnd(y)
    for i=1,#s do
        local t=f[s:byte(i)]
        if t then
            if z==1 then
                for j=1,#t,2 do dot(x+t[j],y+t[j+1],c) end
            else
                for j=1,#t,2 do box(x+t[j]*z,y+t[j+1]*z,z,z,c) end
            end
        end
        x=x+adv
    end
    return w
end
P.text=txt
function P.center(s,y,c,z,x,gap) return txt(s,x or 240,y,c,z,"c",gap) end
function P.tag(s,x,y,c,z)
    local w=(z==0 and 4 or 6)*#s+6
    x=math.max(w*.5+1,math.min(479-w*.5,x))
    box(x-w*.5,y-2,w,z==0 and 9 or 11,C.black)
    txt(s,x,y,c,z,"c")
end
function P.star(x,y,c,r)
    r=r or 2
    line(x-r,y,x+r,y,c);line(x,y-r,x,y+r,c)
    dot(x,y,C.white)
end
function P.chevron(x,y,d,c)
    for i=0,4 do line(x+i*d,y-4+i,x+i*d,y+4-i,c) end
end
function P.panel(x,y,w,h)
    box(x+4,y+5,w,h,C.black)
    box(x,y,w,h,C.black)
    edge(x,y,w,h,C.teal)
    edge(x+2,y+2,w-4,h-4,C.deep)
    for _,dx in ipairs({0,w-4}) do
        for _,dy in ipairs({0,h-1}) do box(x+dx,y+dy,4,1,C.ice) end
    end
end
-- The second display has just four inks, including the background.
-- Values not in the foreground palette (e.g. weather) become black.
local black,white,cyan,pink=hex("000000"),hex("ffffff"),hex("55ffff"),hex("ff55ff")
local convert={}
-- Stipple the scenery in 4-ink mode. Keep color boundaries solid
-- for the radar, reticle, sprites and text.
local dither={}
function P.inks(ink,a,b)
 local named={c=cyan,w=white,k=black,p=pink}
 dither[ink]={named[a],named[b]}
end
local function map(ink,names)
    for key in names:gmatch("%S+") do convert[assert(C[key])]=ink end
end
map(white,"white foam cream sun orange sky")
map(cyan,"cyan ice aqua blue teal muted")
map(pink,"rose red hot salmon pink lilac purple")
function P.fourInks()
    for i=0,W*H-1 do
        local k=tonumber(buf[i])
        local v=dither[k]
        buf[i]=v and v[(i+floor(i/W))%2+1] or convert[k] or black
    end
end
return P

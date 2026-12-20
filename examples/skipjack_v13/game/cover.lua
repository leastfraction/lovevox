local P=require("pixel")
local C=P.c
local dot,box,line,poly,oval,ring=P.dot,P.box,P.line,P.poly,P.oval,P.ring
local floor,sin,cos=math.floor,math.sin,math.cos
local K={}
-- Drawn on a 9-unit grid, with the corners cut into the strokes.
local glyph={
 S={"0111111","1111111","1100000","1100000","0111110","0000011","0000011","1111111","1111110"},
 K={"1100011","1100111","1101110","1111100","1111000","1111100","1101110","1100111","1100011"},
 I={"111","111","111","111","111","111","111","111","111"},
 P={"1111110","1111111","1100011","1100011","1111111","1111110","1100000","1100000","1100000"},
 J={"0011111","0011111","0000011","0000011","0000011","1100011","1100011","1111111","0111110"},
 A={"0111110","1111111","1100011","1100011","1111111","1111111","1100011","1100011","1100011"},
 C={"0111111","1111111","1100000","1100000","1100000","1100000","1100000","1111111","0111111"}
}
local logo={}
for y=0,44 do
    local l={}
    local u=-147+floor((23-y)*.29)
    for g in ("SKIPJACK"):gmatch(".") do
        local a=glyph[g]
        local row=floor(y/5)+1
        local n=#a[row]
        for x=0,n*5-1 do
            local col=floor(x/5)+1
            local on=a[row]:sub(col,col)=="1"
            if (g=="S" or g=="C" or g=="J" or g=="P" or g=="A") and not on then
                local dx=col==1 and 1 or col==n and -1 or 0
                local dy=(row==1 or row==5) and 1 or (row==9 or row==6) and -1 or 0
                local cut=(row==1 and (col==1 or col==n)) or (row==9 and (col==1 or col==n))
                    or (g=="P" and row==6 and col==n) or (g=="S" and row==5 and col==1)
                if g=="J" and row==1 or g=="P" and row==9 then cut=false end
                if cut and dx~=0 and dy~=0 then
                    local i=dx==1 and x%5 or 4-x%5
                    local j=dy==1 and y%5 or 4-y%5
                    on=i+j>=4
                end
            end
            if on then l[u+x]=true end
        end
        u=u+n*5+5
    end
    logo[y]=l
end
-- Precompute runs to keep the title as cheap as the game.
local bands={}
for y=0,44 do
    local start
    for x=-170,172 do
        if logo[y][x] and not start then start=x
        elseif not logo[y][x] and start then
            bands[#bands+1]={start,y,x-start}
            start=nil
        end
    end
end
function K.logo(t)
    local x,y=240,13
    for i=0,4 do
        box(35+i*8,30+i*5,68,3,i<2 and C.sun or C.rose)
        box(381,30+i*5,65-i*8,3,i<2 and C.sun or C.rose)
    end
    for _,shadow in ipairs({{0,6,4,C.plum},{0,4,3,C.red},{0,1,3,C.black}}) do
        for _,r in ipairs(bands) do
            local w=shadow[3]
            box(x+r[1]+shadow[1]-w,y+r[2]+shadow[2]-w,r[3]+w*2,w*2+1,shadow[4])
        end
    end
    for _,r in ipairs(bands) do
        local h=r[2]
        local c=h<2 and C.white or h<12 and C.foam or h<18 and C.cream or h<22 and C.sun
            or h==22 and C.red or h==23 and C.pink or h<27 and C.hot or h<35 and C.rose or h<43 and C.pink or C.red
        local pos=x+r[1]
        box(pos,h+y,r[3],1,c)
        dot(pos,h+y,h<23 and C.white or C.hot)
        dot(pos+r[3]-1,h+y,h<23 and C.orange or C.red)
        local shine=(t*69)%660-h*.67-40
        if shine>pos and shine<pos+r[3]-2 then
            box(shine,h+y,2,1,h<23 and C.white or C.hot)
        end
    end
    P.star(118,y+1,C.white,3);P.star(329,y+40,C.cream,2)
    box(159,66,162,11,C.black)
    P.center("PIRATE RADIO",68,C.cyan,1,240,5)
    for dir=-1,1,2 do
        for j=0,3 do box(x+dir*(74+j*5)-1,69+j%2,3,5-2*(j%2),j==0 and C.cyan or C.blue) end
    end
end

function K.pilot(x,y,t)
    local function slice(c,a) poly(a,c,x,y) end
    -- The scarf, two ears and a pair of flight goggles.
    for i=0,37 do
        local v=y+5+floor(2*sin(i*.23-t*5)-i*.126)
        box(x-i-5,v,1,5,C.black);box(x-i-5,v+1,1,2,C.rose)
        if i>6 and i<30 then dot(x-i-5,v+3,C.red) end
    end
    slice(C.black,{-11,8,-9,-3,-11,-14,-3,-10,3,-11,9,-17,10,-5,13,1,9,8,3,11})
    slice(C.plum,{-9,-12,-5,-9,-8,-6})
    slice(C.rose,{5,-10,8,-14,8,-9})
    line(x-8,y-5,x+7,y-8,C.orange)
    oval(x+1,y-4,6,6,C.black);oval(x+10,y-5,5,5,C.black)
    oval(x+1,y-4,5,5,C.orange);oval(x+10,y-5,4,4,C.orange)
    oval(x+1,y-4,4,4,C.ink);oval(x+10,y-5,3,3,C.ink)
    line(x-2,y-3,x+1,y-6,C.ice);line(x,y-2,x+2,y-4,C.white)
    line(x+9,y-5,x+11,y-7,C.white)
    dot(x+5,y+1,C.rose)
    line(x+3,y+3,x+5,y+2,C.foam);line(x+5,y+2,x+7,y+3,C.foam)
    line(x-10,y+7,x+8,y+5,C.pink);line(x-10,y+8,x+9,y+6,C.red)
end
function K.hero(x,y,t)
    x,y=floor(x),floor(y)
    local function s(c,a) poly(a,c,x,y) end
    local function l(c,a,b,u,v) line(x+a,y+b,x+u,y+v,c) end
    local function o(c,a,b,u,v) oval(x+a,y+b,u,v,c) end
    -- Contrail and a swept tail with beacon stripes.
    for j=1,46 do
        local dx=(j*17+t*81)%91
        local dy=sin(j*116)*13
        local v=18+dx*.18+dy*dx/68
        box(x-56-dx,y+v,2+j%9,1,j%2==0 and C.cyan or C.foam)
    end
    s(C.black,{-46,5,-92,-9,-74,13,-65,17,-84,37,-48,26,-22,11})
    s(C.blue,{-52,10,-86,-5,-70,14,-60,17,-78,34,-48,24,-29,12})
    s(C.cyan,{-58,6,-85,-5,-60,13,-38,12,-57,19,-75,33,-46,19,-35,10})
    l(C.white,-84,-5,-53,5);l(C.sky,-75,33,-54,20)
    l(C.pink,-73,1,-64,11);l(C.pink,-65,30,-52,19)
    s(C.black,{-25,2,-55,-38,-42,-38,-3,-16,8,-3})
    s(C.teal,{-22,1,-51,-36,-43,-36,-6,-15,4,-3})
    s(C.cyan,{-26,-7,-50,-36,-44,-36,-13,-12})
    l(C.foam,-51,-36,-42,-36);l(C.blue,-41,-32,-15,-11)
    s(C.black,{-41,6,-59,-9,-28,-4,-9,6})
    s(C.pink,{-38,6,-54,-7,-26,0,-16,5})
    K.pilot(x+8,y-24,t)
    -- Pressure hull, lip, lower plating.
    s(C.black,{-65,14,-33,0,-14,-9,4,-16,23,-21,44,-24,57,-24,70,-21,78,-15,82,-8,
        77,0,62,9,33,17,9,21,-17,23,-44,21,-64,18})
    s(C.teal,{-57,14,-25,-1,3,-13,31,-20,53,-22,68,-20,78,-11,
        77,-4,64,6,35,14,6,19,-21,21,-48,18})
    s(C.cyan,{-53,14,-16,-3,8,-14,37,-21,57,-22,68,-19,76,-13,78,-10,
        64,-4,29,1,9,9,-33,15})
    s(C.sky,{-38,8,7,-13,31,-19,57,-22,67,-19,37,-17,-5,-5})
    s(C.foam,{-24,18,12,11,41,2,58,-4,76,-8,78,-6,68,3,58,8,29,15,5,18})
    s(C.blue,{-32,17,9,10,35,2,13,10,-1,15})
    s(C.ice,{7,18,37,10,59,4,73,-4,59,7,28,15})
    l(C.black,69,-5,77,-7);l(C.black,67,-5,69,-3)
    l(C.foam,10,-14,34,-20);l(C.foam,40,-21,58,-22)
    -- Radar eye and ram.
    o(C.black,57,-11,10,10);o(C.blue,57,-11,9,9);o(C.cream,57,-11,8,8)
    o(C.black,58,-11,6,6);o(C.cyan,60,-12,3,3);o(C.white,61,-13,1,1)
    o(C.black,76,-12,3,2)
    l(C.black,78,-12,96,-17);l(C.ice,78,-13,96,-18)
    l(C.black,77,-11,96,-16)
    for i=1,3 do
        l(C.teal,28+i*4,-12-i,32+i*4,-3-i)
        l(C.black,29+i*4,-12-i,33+i*4,-3-i)
    end
    -- Engine nacelle and long articulated pectoral wing.
    s(C.black,{-56,12,-26,2,-18,8,-24,15,-53,21})
    s(C.blue,{-53,13,-29,5,-24,9,-27,13,-50,18})
    l(C.white,-48,13,-30,7);l(C.cyan,-48,16,-32,11)
    l(C.orange,-54,13,-52,18);l(C.cream,-56,13,-54,18)
    s(C.black,{18,-1,11,8,-26,33,-63,39,-46,24,-9,6})
    s(C.blue,{14,2,9,7,-27,31,-56,36,-44,25,-12,9})
    s(C.cyan,{12,1,-13,18,-47,32,-31,18,-13,9})
    l(C.foam,-52,33,-14,10);l(C.sky,-14,10,12,1)
    l(C.teal,-41,33,-2,13);l(C.black,-28,29,7,7)
    l(C.pink,-39,25,-31,32);l(C.hot,-38,24,-30,31)
    o(C.black,15,3,7,6);o(C.blue,15,3,6,5);o(C.foam,15,3,4,4);o(C.rose,15,3,3,3)
    for i=0,5 do dot(x+25+i*4,y+11-i,C.teal) end
    P.star(x+39,y-21,C.white,2+floor(sin(t*3)+.5))
end
function K.title(t)
    for i=1,35 do
        local u=(i*.31+t*.78)%1
        local sp=sin(i*77.77)
        local x=168+u*(sp*61+14)
        local y=163-4*u*(1-u)*(i%6+1)*5
        line(x,y,x-sp*3,y+u*3,i%3==0 and C.foam or C.aqua)
    end
    for j=0,7 do
        local z=(t*31+j*19)%85
        box(156-z,163+j,28+j*4,1,j%3==0 and C.sky or C.blue)
    end
    K.hero(231,122+3*sin(t*2),t)
    K.logo(t)
end
return K

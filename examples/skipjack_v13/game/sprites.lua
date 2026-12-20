-- Pixel sprites, rigging, animation and radiating dishes.
local P=require("pixel")
local C=P.c
local dot,box,line,poly,oval,ring=P.dot,P.box,P.line,P.poly,P.oval,P.ring
local sin,cos,floor,abs=math.sin,math.cos,math.floor,math.abs
local S={}
local inks={K=C.black,W=C.foam,A=C.cyan,B=C.blue,T=C.teal,H=C.ice,U=C.sky,N=C.navy,Y=C.sun,
    P=C.pink,R=C.red,L=C.hot,M=C.wine,O=C.orange,I=C.ink,V=C.purple}
local function map(rows)
    local a={h=#rows,w=0}
    for i,s in ipairs(rows) do
        local row={}
        for j=1,#s do row[j]=inks[s:sub(j,j)] end
        a.w=math.max(a.w,#s)
        a[i]=row
    end
    return a
end
-- Inverse-map the player's sprite into its nearest of 32 attitudes. This
-- preserves the single-pixel outline, even while climbing almost vertically.
local jack=map({
 "       KK  K  K",
 "        KA KKKK",
 "KK       KKKYYK",
 "KAK     PPPRKKKKKKKKK",
 " KHAKKKKKKKWWWWWWAAAKK",
 "  KAAKWWUUUAAAAAKWKWAAKK",
 "   KKYHAAAAAAABAKYYKAAAKKK",
 "  KAAKBBBAAABBBWWKKWWKK",
 " KHKKKKTAAHWWWWWWWWKK",
 "KK   KBAAHHKKKKKKKK",
 "    KBAHK",
 "   KAHK",
 "  KKK",
})
local gull=map({
 "K        K       K",
 "KPK      KPK   KPK",
 " KLKK    KRRKKRRK",
 "  KPLKKKKKKKPPPKKK",
 "   KKPPPPPLLYKKLLKK",
 "   KRRRRPPPPPKKKKK",
 "  KPKKKPKKKKRRK",
 " KK   KPPRKK  KK",
 "       KRRRKK",
 "         KKKKK"
})
local sub=map({
 "      KKKKK   K",
 " KK    KPRKK KPK",
 " KPK  KKRRRKKKKKK",
 " KLKKKLLPPPPLLYPKK",
 "  KPPPPPPPKPPYKKKPK",
 " KPKKRRRRPPPPPPPKK",
 " KK  KKKKKRKKKKK",
 "        KMK",
 "        KK"
})
local hunter=map({
 "  KK              K",
 "   KRRKKK     KKRRK",
 "    KPPPRKKKKRRRPK",
 "KKKKKKRPPKKRPPPKKK",
 " KPLLPPLLPPKKKKLKKK",
 "  KRRPRRPPPKYYKKPKKK",
 " KPKKKRRPPPPKKPKK",
 "KK    KRRKRRPKK",
 "     KRRKK  KRRK",
 "    KKK       KKK"
})
local function paint(a,x,y,dir,flash,flip)
    local w,h=floor(a.w/2),floor(a.h/2)
    for j=1,a.h do
        for i=1,a.w do
            local c=a[j][i]
            if c then dot(x+dir*(i-1-w),y+(j-1-h)*(flip or 1),flash and c~=C.black and C.white or c) end
        end
    end
end
function S.ship(x,y,dir,pitch,t,boost,inv,firing,icon)
    local a=P.round(pitch*7)/7
    local co,si=cos(a),sin(a)
    local blink=inv>0 and t*12%2<.67
    local function point(u,v) return x+dir*(co*u-si*v),y+si*u+v*co end
    for j=0,icon and -1 or (boost and 15 or 7)+floor(t*37)%3 do
        local u,v=point(-11-j,0)
        box(u,v,2,1,j<5 and C.foam or boost and C.orange or C.aqua)
        if j%3==0 then dot(u,v-1,C.sun);dot(u,v+1,C.red) end
    end
    for v=-14,14 do
        for u=-15,15 do
            local row=jack[P.round(co*v-si*u)+7]
            if row then
                local c=row[P.round(co*u+si*v)+14]
                if c then dot(x+dir*u,y+v,blink and c~=C.black and C.white or c) end
            end
        end
    end
    if firing then
        local u,v=point(15,0)
        P.star(u,v,C.sun,3)
    end
end
function S.enemy(e,x,t)
    local y=e.y
    local a=e.hunter and hunter or e.sd==-1 and gull or sub
    paint(a,x,y,e.dir,e.flash>0)
    if e.stun>0 then
        for i=0,2 do dot(x+7*cos(t*9+i*2),y-8+sin(t*9+i*2),C.sun) end
    elseif e.cool<.35 and t*12%2<1 then P.star(x+e.dir*10,y,C.orange,2) end
end
function S.mine(x,y,t)
    for i=0,7 do
        local a=i*math.pi/4+t*.7
        line(x,y,x+8*cos(a),y+8*sin(a),C.rose)
    end
    oval(x,y,6,6,C.black);ring(x,y,5,C.red)
    ring(x,y,3,C.pink)
    box(x-1,y-1,3,3,t%1<.25 and C.white or C.orange)
end
function S.vinyl(x,y,t)
    local w=2+floor(5*abs(cos(t*2.3)))
    oval(x,y,w+1,8,C.black);oval(x,y,w,7,C.sun)
    oval(x,y,w-1,6,C.wine);oval(x,y,math.max(1,w-2),5,C.black)
    oval(x,y,math.max(1,w-4),3,C.orange);dot(x,y,C.foam)
    if sin(t*3)>.35 then P.star(x+w-2,y-5,C.white,2) end
    if sin(t*2)<-.3 then dot(x-w+1,y+3,C.cream) end
end
local function radio(x,y,t,c)
    local r=math.floor(t*16)%10+8
    for d=-1,1,2 do
        for i=-6,6 do
            if i%3~=2 then
                dot(x+d*(r-math.floor(i*i/(2*r))),y+i,c)
            end
        end
    end
end
function S.mast(a,x,t,lock)
    local y,sd,sea=a.y,a.sd,116
    local on=a.hp<=0
    local mid=on and C.blue or C.red
    local light=on and C.cyan or C.pink
    local hi=on and C.sky or C.hot
    local shade=on and C.teal or C.wine
    local h=abs(y-sea)
    for i=2,h-3 do
        local w=math.floor(8-i*4/h)
        local v=sea+i*sd
        box(x-w-2,v,w*2+5,1,C.black)
        dot(x-w,v,light);dot(x+w,v,mid);dot(x-1,v,shade)
        if i%7==0 then line(x-w,v,x+w,v,mid) end
        dot(x-w+floor(2*w*(i%7)/7),v,shade)
        dot(x+w-floor(2*w*(i%7)/7),v,shade)
    end
    box(x-17,sea-3,35,7,C.black);box(x-14,sea-4,29,9,C.black)
    box(x-15,sea-2,31,4,mid);box(x-9,sea-2,19,4,shade)
    for j=-13,13,4 do box(x+j,sea-1,2,2,hi) end
    line(x-13,sea-3,x+13,sea-3,light)
    box(x-7,y-6,15,13,C.black);box(x-5,y-8,11,17,C.black)
    oval(x,y,7,7,light);oval(x,y,6,6,shade)
    oval(x,y,5,5,C.black)
    if on then
        for k=-1,1 do
            local z=1+floor(2+2*sin(t*9+k*2))
            line(x+k*2,y-z,x+k*2,y+z,C.cyan)
        end
        radio(x,y,t,C.blue)
    else
        local warn=a.cool<.46
        oval(x,y,4,4,(a.flash>0 or warn and t*16%2<1) and C.white or C.pink)
        oval(x,y,2,2,C.cream);dot(x,y,C.red)
        if warn then P.star(x,y,C.white,5) end
        radio(x,y,t,light)
        box(x-a.maxhp*2,y+sd*11-1,a.maxhp*4+1,4,C.black)
        for i=1,a.maxhp do box(x-a.maxhp*2+i*4-3,y+sd*11,3,2,i<=a.hp and hi or shade) end
        if lock then
            for d=-1,1,2 do
                line(x+d*12,y-8,x+d*12,y+8,C.sun)
                for j=-1,1,2 do line(x+d*12,y+j*8,x+d*9,y+j*8,C.sun) end
            end
        end
    end
end
function S.base(x,t)
    local y=116+floor(sin(t*2)*.8+.5)
    local function shape(c,v) poly(v,c,x,y) end
    -- Radio trawler with a striped funnel and rotating beacon.
    shape(C.black,{-56,-9,54,-9,43,7,24,13,-37,13,-50,7})
    shape(C.teal,{-52,-6,50,-6,41,5,22,10,-35,10,-48,5})
    shape(C.blue,{-52,-6,50,-6,47,-1,-49,0})
    box(x-52,y-8,104,3,C.cyan);box(x-52,y-8,104,1,C.foam)
    for i=-42,42,7 do box(x+i,y-4,3,2,C.cream) end
    box(x-43,y-22,24,14,C.black);box(x-45,y-23,27,3,C.aqua)
    box(x-38,y-29,9,7,C.teal);box(x-38,y-28,9,2,C.foam)
    box(x-39,y-31,11,3,C.rose)
    for i=-41,-23,5 do box(x+i,y-18,3,4,C.sky) end
    line(x-24,y-24,x-24,y-53,C.cyan);line(x-43,y-24,x-24,y-48,C.teal)
    line(x-7,y-9,x-24,y-48,C.teal)
    line(x-30,y-38,x-18,y-38,C.ice)
    radio(x-24,y-51,t,C.cyan)
    P.star(x-24,y-52,C.sun,(t%1<.25) and 3 or 1)
    for i=0,11 do
        box(x-36-i,y-32-sin(t*4-i*.3)-i*.6,2,1,C.shade)
    end
    box(x-11,y+1,23,8,C.black)
    P.center("HOME",y+3,C.cyan,0,x+1)
    for j=0,4 do box(x-52+j*21,y+7+sin(t*3+j),11,1,C.aqua) end
end
function S.boss(a,x,t)
    local y,d=a.y,a.dir
    local function h(c,arr) poly(arr,c,x,y,d) end
    local hot=a.flash>0 and C.white or C.pink
    local wave=math.floor(sin(t*6)*6)
    h(C.black,{-47,-1,-80,-22+wave,-72,1,-82,22+wave,-47,10})
    h(C.red,{-50,2,-76,-17+wave,-65,3,-77,18+wave,-49,8})
    line(x-d*52,y+3,x-d*74,y-12+wave,C.hot);line(x-d*52,y+5,x-d*75,y+16+wave,C.pink)
    h(C.black,{-47,-8,-39,-30,-11,-18,6,-28,6,-9})
    h(C.pink,{-46,-9,-38,-26,-21,-14,-9,-23,-7,-12})
    h(C.black,{-61,-4,-42,-16,-6,-23,10,-19,21,-10,26,0,8,6,0,13,26,7,15,21,-8,25,-51,15})
    h(C.wine,{-56,-3,-38,-14,-8,-20,11,-15,22,-2,0,5,-12,15,21,10,13,18,-7,21,-47,13})
    h(C.red,{-52,-4,-34,-14,-5,-19,14,-12,20,-4,-6,4,-26,4})
    h(C.pink,{-47,-6,-32,-14,-8,-20,6,-15,-11,-13,-32,-9})
    for i=0,3 do
        local u=x-d*(44-i*6)
        line(u,y-6-i,u-d*3,y+10,C.black)
        line(u+d,y-6-i,u-d*2,y+10,hot)
        local v=x+d*(6+i*5)
        line(v,y+5-i,v+d*2,y+10-i,C.foam)
        line(v+d,y+5-i,v+d*2,y+8-i,C.foam)
    end
    for j=1,2 do
        local xx,yy=x-9*d,y-16
        for i=0,26 do
            local q=x+d*(-9+i)
            local w=y-16-i*1.8+i*i*.067
            line(xx,yy+j,q,w+j,j==1 and C.pink or C.black);xx,yy=q,w
        end
    end
    oval(x+17*d,y-17,4,4,C.sun)
    if a.cool<.46 then P.star(x+17*d,y-17,C.white,6) end
    oval(x,y,14,14,C.black);ring(x,y,12,C.rose);oval(x,y,10,10,hot)
    oval(x+2*d,y,7,7,C.sun);oval(x+4*d,y,4,6,C.black);dot(x+6*d,y-2,C.white)
    if a.flip<.72 then ring(x,y,16+floor(a.flip*7),C.foam,2) end
end
return S

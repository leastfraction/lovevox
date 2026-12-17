-- Hand-set CGA-inspired inks. Bright cyan, fuchsia and paper white belong
-- to the foreground. Background silhouettes deliberately stay much darker.
local P=require("pixel")
local R=require("sunvox.rng")
local D=require("charts")
local C=P.c
local dot,box,line,oval,ring=P.dot,P.box,P.line,P.oval,P.ring
local sin,cos,floor,abs,min,max=math.sin,math.cos,math.floor,math.abs,math.min,math.max
local V={}
local palettes={
 {"080b21","141538","292052","51215c","932f66","291a49","141633","102849","0b1c39","09132c","123654","ffcb72","ff825e","ff407f"},
 {"070e21","0b1b35","142d48","154661","21738b","193956","111d37","0a3044","092333","061428","0e4150","d7ffca","7ce0bf","4ab8c0"},
 {"100d26","231737","422042","813954","b8505e","442144","231733","192344","101936","10112b","233353","fff0ac","ffab4e","ff6952"},
 {"05091a","101127","1b1e40","352d59","67427b","312854","151733","142043","0c1531","080f26","1e2952","ccaafc","a281dd","8b5abb"},
 {"0b071c","1c1034","350f40","651251","a31b5e","361337","1a0f31","21163e","170e2d","0b0922","371740","ff92ad","ff4984","ed226c"}
}
for _,v in ipairs(palettes) do for i,h in ipairs(v) do v[i]=P.hex(h) end end
local function hill(n,r,scale)
    local arr={}
    local a,b,c=r:range(0,6),r:range(0,6),r:range(0,6)
    for x=0,n-1 do
        local k=math.pi*2*x/n
        local v=sin(k*3+a)*.47+sin(k*5+b)*.28+sin(k*11+c)*.14+sin(k*15+b)*.08+sin(k*29+a)*.058
        arr[x]=floor(max(0,(v+.38)*scale)+r:range(0,1.7))
    end
    return arr
end
function V.make(seed,level)
    local r=R.newStream(seed):child("weather")
    local b={level=level,ink=palettes[level],stars={},cloud={},cliffs={},kelp={},fish={},salts={},lights={}}
    b.h1,b.h2=hill(512,r,35),hill(512,r,18)
    for i=1,93 do b.stars[i]={r:int(0,510),r:float(),r:range(0,10)} end
    for i=1,21 do b.cloud[i]={r:int(0,629),r:range(.24,.96),r:int(12,76),r:int(2,7)} end
    for i=1,68 do b.lights[i]={r:int(0,510),r:int(1,12),r:int(1,4)} end
    for i=1,8 do b.cliffs[i]={r:int(0,511),r:int(4,11),r:int(6,27)} end
    for i=1,48 do b.kelp[i]={r:int(0,569),r:int(7,38),r:range(0,6)} end
    for i=1,112 do b.salts[i]={r:int(0,511),r:int(2,143),r:float()} end
    for i=1,5 do b.fish[i]={r:int(0,604),r:int(19,78),r:int(0,9)} end
    b.sun=r:int(80,400)
    return b
end
local function disc(x,y,r,p,h,t,cover,lev)
    x,y=P.round(x),P.round(y)
    local k=cover and 4 or 3
    if cover then
        ring(x,y,r+6,p[4],2)
        ring(x,y,r+13,p[3],2)
    end
    for j=-r,r do
        local w=floor(math.sqrt(r*r-j*j))
        local row=y+j
        if row<h and (j< -r*.12 or (j+r)%k~=(k-1)) then
            local col=j< -r*.4 and p[12] or j<=r*.15 and p[13] or p[14]
            box(x-w,row,2*w+1,1,col)
            if lev==5 then
                local cr=r-3
                if abs(j)<cr then
                    local z=floor(math.sqrt(cr*cr-j*j));box(x-z,row,2*z+1,1,p[1])
                end
            end
        end
    end
    if lev==3 then ring(x,y,r+5,p[12],2) end
end
local function gull(x,y,t,c)
    local k=floor(2*sin(t))
    line(x-4,y+k,x-2,y-1,c);line(x-2,y-1,x,y+1,c)
    line(x,y+1,x+2,y-1,c);line(x+2,y-1,x+4,y+k,c)
end
function V.back(b,cam,t,h,cover)
    local p=b.ink
    local level=b.level
    if P.classic and not cover then
        box(0,0,480,D.floor,C.black)
        for i=1,3 do
            local x=(i*17-cam*.33-t*14)%586-40
            gull(x,h-57-i*5,t*5+i,C.white)
        end
        for x=0,479 do
            local y=h+floor(sin(x*.22+t*4+cam*.12)*.67+.5)
            dot(x,y,C.foam)
            if x%29<5 then dot(x,y+3,C.cyan) end
        end
        return
    end
    local function strip(k,c)
        local y=floor(h*k)
        box(0,y,480,h-y,c)
    end
    box(0,0,480,h,p[1])
    strip(.47,p[2]);strip(.69,p[3]);strip(.82,p[4]);strip(.94,p[5])
    for j,k in ipairs({.47,.69,.82,.94}) do
        local y=floor(h*k)
        for xx=0,479,2 do dot(xx,y,p[j]);dot(xx+1,y-1,p[j+1]) end
    end
    for _,s in ipairs(b.stars) do
        local x,y=(s[1]-cam*.035)%512,s[2]*(h-29)
        local light=sin(t*2+s[3]*5)
        if s[3]<.67 and light>.15 then P.star(x,y,C.muted,1)
        else dot(x,y,light>.94 and C.foam or light>.15 and C.mid or C.shade) end
    end
    local sunx=cover and 272 or (b.sun-cam*.037+42)%564-42
    local sy=cover and h-25 or h-26
    local radius=cover and 49 or (level==5 and 35 or 25)
    disc(sunx,sy,radius,p,h,t,cover,level)
    for i,a in ipairs(b.cloud) do
        local x=(a[1]-cam*.085+t*(1+i%3))%630-80
        local y=floor(h*a[2])
        local ink=y<h*.46 and p[2] or y<h*.7 and p[3] or p[4]
        if y>h*.68 and i%3==0 then ink=p[5] end
        box(x,y,a[3],1,ink)
        box(x+a[4],y-2,a[3]*.58,2,ink)
        box(x+a[4]*3,y-3,a[3]*.33,1,ink)
        if i%2==1 then box(x-7,y+2,a[3]*.27,1,ink) end
    end
    local offset1,offset2=floor(cam*.14),floor(cam*.29)
    for x=0,479 do
        local u=(x+offset1)%512
        local d=b.h1[u]
        local a=max(2,floor(d*(cover and 1 or .73)))
        local c=h-a
        line(x,c,x,h-1,p[6])
        if b.h1[(u+3)%512]<d-1 and d>6 then
            line(x,c,x,c+2,p[4]);if x%3==0 then dot(x,c+4,p[4]) end
        end
    end
    for _,a in ipairs(b.cliffs) do
        local x=(a[1]-offset2+15)%512-15
        local y=h-a[3]
        if level==3 or level==5 then
            line(x,y-5,x,h,p[7]); box(x-2,y,5,h-y,p[7])
            box(x-5,y+10,11,h-y-10,p[7])
            dot(x,y-6,C.red)
        else
            box(x,y,a[2],a[3],p[6])
            box(x+4,y-2,3,5,p[6])
            line(x+4,y-9,x+4,y,p[6])
            if t%3<.42 then dot(x+4,y-10,C.salmon) end
        end
    end
    for x=0,479 do
        local a=b.h2[(x+offset2)%512]+2
        line(x,h-a,x,h-1,p[7])
    end
    for _,a in ipairs(b.lights) do
        local x=(a[1]-offset2)%512
        if a[2]<b.h2[a[1]] then box(x,h-a[2],a[3]%2+1,1,a[3]==1 and p[13] or p[5]) end
    end
    for i=0,4 do
        local x=(415-cam*.22-t*9+i*14)%572-48
        local y=h-59+abs(i-2)*4+sin(t*.81+i)*2
        gull(x,y,t*4+i*1.45,cover and C.ice or C.muted)
    end
    -- Water. Shafts of light, a broken path from the sun, schools of fry.
    local endY=cover and 270 or D.floor
    box(0,h,480,endY-h,p[10]);box(0,h,480,56,p[9]);box(0,h,480,19,p[8])
    for j=0,5 do
        local x=(j*116+sin(j*3.5+t*.25)*13-cam*.19)%695-58
        for y=4,83,2 do
            local u=x-.41*y
            box(u,h+y,4+j,1,p[8])
            if y<58 then box(u-18,h+y,1+j,1,p[8]);dot(u-21,h+y,p[8]) end
        end
    end
    for j=1,37 do
        local y=j*1.31
        local w=radius*(1-y/54)
        local x=sunx+sin(t*2+j*387)*w*.73
        box(x-w/2,h+y,w,1,j<6 and p[14] or j<13 and p[5] or j<23 and p[6] or p[8])
    end
    for i=1,48 do
        local u=(i*193-cam*.33+t*(i%5-2))%530-20
        local y=h+4+(i*7)%17
        box(u,y,4+(i*17)%23,1,i%4==0 and C.teal or p[11])
    end
    for _,a in ipairs(b.salts) do
        local x=(a[1]-cam*(a[3]*.45+.16))%512-20
        local y=h+(a[2]-t*(a[3]*4+.6))%123
        dot(x,y,a[3]>.94 and C.blue or p[11])
    end
    for i,a in ipairs(b.fish) do
        local x=(a[1]-cam*.49-t*(13+i))%604-78
        for k=0,5 do
            local u=x+k*9
            local y=h+a[2]+cos(i*2+k*1.61+t*.81)*4
            local col=(i%2==0 and C.teal or p[11])
            box(u,y,4,1,col);dot(u+1,y-1,col);dot(u+4,y+1,col);dot(u+4,y-1,col)
        end
    end
    for _,a in ipairs(b.kelp) do
        local x=(a[1]-cam*.64)%570-40
        local height=a[2]*(level==2 and 1.85 or 1.14)
        local c=level==5 and p[11] or p[8]
        for j=0,height do
            local u=x+sin(j*.28+t+a[3])*2+j*.08
            box(u,endY-j,2,1,c)
            if j%5==0 then
                local dx=(j%10==0 and 3 or -3)
                line(u,endY-j,u+dx,endY-j-4,c)
                line(u,endY-j-1,u+dx,endY-j-3,c)
            end
        end
    end
    box(0,h,480,1,cover and C.aqua or C.blue)
    for j=0,68 do
        local x=j*7
        local y=h+floor(sin(x*.34+t*3)+.6)
        line(x,y,x+3,y,C.ice)
        line(x+3,y,x+6,h,C.aqua)
        if j%4==1 then box(x+cos(t)*4,h+3,6,1,C.blue) end
    end
    for j=1,14 do
        local x=(j*173+t*6)%510-20
        if sin(j*2.47+t*2)>.45 then P.star(x,h+2+j%6,C.sky,1) end
    end
end
function V.reef(s,cam)
    local p=s.art.ink
    for x=0,479 do
        local u=cam+x
        local y=s:bed(u)
        line(x,y,x,D.floor-1,C.black)
        if not P.classic then line(x,y+1,x,y+2,C.teal) end
        dot(x,y,C.aqua)
        if u%5==0 then dot(x,y+5,C.water);dot(x+1,y+6,p[8]) end
        if u%17==0 then line(x,y+3,x-5,y+8,C.water) end
        if not P.classic and (u%81)==0 then
            local h=7+floor(4*sin(u))
            line(x,y-1,x+1,y-h,C.teal)
            line(x+1,y-3,x-3,y-7,C.teal)
            line(x+1,y-5,x+5,y-h-1,C.teal)
            dot(x+5,y-h-1,C.blue)
        end
    end
    if s.level==4 and not P.classic then
        for i=1,81 do
            local x=(i*47-s.t*97-cam*.5)%490
            local y=(i*173+s.t*185)%114
            line(x,y,x-2,y+4,C.shade)
        end
    end
end
return V

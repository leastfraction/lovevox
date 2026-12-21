local P=require("pixel")
local C=P.c
local function rgb(r,g,b)
 return 4278190080+math.floor(b+.5)*65536+math.floor(g+.5)*256+math.floor(r+.5)
end
local function mix(a,b,k)
 local d=1-k
 return rgb(a%256*d+b%256*k,math.floor(a/256)%256*d+math.floor(b/256)%256*k,
            math.floor(a/65536)%256*d+math.floor(b/65536)%256*k)
end
for name,clr in pairs({black="040211",abyss="07031b",white="fffdf9",foam="f6f4ff",ice="68fbff",
  cyan="13ffec",lime="c2ff1e",mint="29ffaf",gold="ffdc27",sun="ffcd39",orange="ff8230",
  rose="ff2567",pink="ff17c2",hot="ff7bd6",peach="ffb789",lilac="b38aff",purple="6b32bc",
  grape="2c135f",ink="10072a",plum="4c1669",blue="2667f5",teal="14677f",mid="6d6abc",
  muted="a396db",shadow="17053a",navy="110c40",deep="201247",sky="aaf7ff"}) do C[name]=P.hex(clr) end
local M={mix=mix}
-- Midnight, laundry, market, greenhouse, antennas, sunrise, rooftop.
-- zenith, horizon, distant lights, main ultraviolet, trim, second ink, moon
local rows={
 "090724 682899 b554fe 8b32fa 37fcff ff23c7 ffabf7",
 "070d31 204c99 5389f8 4551ff 17ffd4 ff4ca5 a2ffff",
 "20072b 95285e f15e89 e12081 ffcb34 24ffde ffb748",
 "041731 264a75 44c7b3 0bb9a1 8eff24 ff66dc 9bffdc",
 "0c083e 532bab 776cfb 803aff 66e5ff ff37e6 c7aaff",
 "371363 d85997 ff989f e42c91 ffea70 54ffda fff977",
 "561364 f16887 ffa365 ff4579 ffff97 4affce ffffbd"}
for i,s in ipairs(rows) do
 local a={}
 for token in s:gmatch("%x+") do a[#a+1]=P.hex(token) end
 local p={top=a[1],low=a[2],light=a[3],uv=a[4],trim=a[5],neon=a[6],moon=a[7]}
 p.brick=mix(C.black,p.uv,.125);p.edge=mix(C.black,p.uv,.24)
 p.wall=mix(C.black,p.uv,.085);p.frame=mix(C.black,p.uv,.38)
 p.trim2=mix(C.black,p.trim,.46);p.dim=mix(C.black,p.trim,.21)
 p.glass=mix(C.black,p.light,.20);p.warm=mix(C.black,p.neon,.24)
 p.cable=mix(C.black,p.neon,.48)
 p.mid=mix(C.black,p.uv,.61);p.back=mix(C.black,p.low,.64)
 p.face=mix(C.black,p.uv,.17)
 p.gradient={}
 for j=0,359 do p.gradient[j]=mix(p.top,p.low,(math.floor(j/3)*3/359)^.79) end
 M[i]=p
end
return M

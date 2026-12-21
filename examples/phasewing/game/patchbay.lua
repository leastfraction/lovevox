-- A live oscilloscope for the actual SunVox graph. Resolve connections from
-- project:getModules(), then tap 256 PCM samples per node through the FFI.
local ffi=require("ffi")
local sv=require("sunvox")
local Units=require("sunvox.units")
local P=require("pixel")
local C=P.c
local A=require("orchestra")
local D=require("charts")
local V=require("view")
local box,line,text,center=P.box,P.line,P.text,P.center
local B={}
local buf=ffi.new("int16_t[256]")
local locations={
 Silk={9,30},Edge={9,45},Luna={9,60},Canon={9,75},Celesta={9,90},
 Veil={9,105},Flute={9,120},Reed={9,135},Rubber={9,150},Sub={9,165},
 Kick={9,180},Snare={9,195},Wood={9,210},Hat={9,225},
 Breath={108,37},Prism={201,66},Halo={292,103},Sky={379,169},Output={379,217}
}
local function graph()
 local graph={}
 for _,m in ipairs(A.music:getModules()) do
  local a=locations[m.name] or m.index==0 and locations.Output
  if a then graph[m.index]={x=a[1],y=a[2],label=m.name:upper(),outs=m.outputs} end
 end
 return graph
end
local function scope(i,x,y,w)
 local n=tonumber(sv.raw().sv_get_module_scope2(A.music.slot,i,0,buf,256))
 local old=0
 local peak=0
 for j=0,n-1 do peak=math.max(peak,math.abs(buf[j])) end
 local amp=4/math.max(1800,peak)
 for j=1,w do
  local k=n>0 and P.round(buf[math.floor((j-1)*n/w)]*amp) or 0
  line(x+j-1,y+old,x+j,y+k,peak>70 and C.cyan or C.teal)
  old=k
 end
 return peak
end
function B.draw(l)
 if not A.active then l:draw();return end
 if not l.graph then l.graph=graph() end
 local b=A.beat
 box(0,0,480,270,C.night);box(0,0,480,23,C.black)
 text("PATCH BAY",9,5,C.sun,2)
 text(A.chart.song,138,5,C.white)
 text(A.bpm.." BPM   /   "..D.tunings[l.tuning],138,14,C.muted,0)
 V.beats(274,10,b)
 text("F2  SOUNDCHECK",470,8,C.cyan,1,"r")
 for _,m in pairs(l.graph) do
  for _,id in ipairs(m.outs) do
   local d=l.graph[id]
   if d then
    local u,h=m.x+82,m.y+6
    local a=d.x-10
    if d.label=="OUTPUT" then
     a=d.x+40
     line(a,h,a,d.y,C.blue);P.dot(a,h+math.floor((d.y-h)*(b%1)),C.cyan)
    else
     line(u,h,a,h,C.teal);line(a,h,a,d.y+6,C.teal);line(a,d.y+6,d.x,d.y+6,C.blue)
     if (m.peak or 0)>300 then
      P.dot(u+(a-u)*(b%1),h,C.cyan)
      P.dot(a,h+(d.y+6-h)*(b%1),C.cyan)
     end
    end
   end
  end
 end
 for i,m in pairs(l.graph) do
  box(m.x,m.y,82,12,C.ink)
  m.peak=scope(i,m.x+37,m.y+6,41)
  box(m.x,m.y,2,12,m.peak>300 and C.sun or C.teal)
  text(m.label,m.x+5,m.y+4,m.peak>300 and C.foam or C.muted,0)
 end
 text("LOVEVOX  /  SUNVOX",468,32,C.ice,1,"r")
 text("LIVE MODULE SCOPES",468,45,C.muted,0,"r")
 local m=A.music
 text(("ECHO    %3d"):format(m:getCtl("Prism","Wet",0)),464,66,C.lilac,1,"r")
 text(("VERB    %3d"):format(m:getCtl("Halo","Wet",0)),464,80,C.lilac,1,"r")
 text(("%05d HZ"):format(Units.getCtl(m,"Sky","Freq","hz")),464,94,C.lilac,1,"r")
 text("MASTER",330,220,C.ice,0)
 V.scope(135,201,184,15,C.ice)
 text("A S D F G H   PARTS    M   SOLO    L   LOOP    [ ]   MORPH    T   TUNE",10,249,C.foam)
end
return B

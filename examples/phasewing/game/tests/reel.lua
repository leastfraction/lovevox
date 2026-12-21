-- Optional production tool, run with love game --reel. Writes RGBA frames,
-- 48 kHz s16le stereo and six live takes under phasewing-test/reel.
-- Allow 2 GB free. No camera cheats or changes to enemy stats.
local A=require("orchestra")
local P=require("pixel")
local fs=love.filesystem
local T={}
function T.start(g)
 assert(fs.createDirectory("reel"))
 local function open(name) return assert(fs.newFile("reel/"..name,"w")) end
 local pcm,video,cuts=open("audio.pcm"),open("video.rgba"),open("cuts.txt")
 local stage=0
 local frame=0
 local capture
 local function writeFrame(on)
  if on~=capture then
   if capture then cuts:write(frame.."\n") end
   capture=on
  end
  for k=1,2 do
   local data=A.block(function(b) g:sim(b) end)
   if on then pcm:write(data) end
  end
  if on then
   g:draw();video:write(P.data)
   frame=frame+1
  end
 end
 local function save(typeName,path)
  assert(fs.write("reel/"..stage.."."..typeName,assert(fs.read(path))))
 end
 local function stem()
  local file=assert(A.export())
  save("mid",file..".mid");save("sunvox",file..".sunvox")
  A.msg=nil
 end
 local function finish()
  A.stopTape()
  save("wav",A.path)
  A.msg=nil
  print("Reel",stage,frame,A.beat)
 end
 for i=1,122 do writeFrame(1) end
 for i=1,5 do
  stage=i
  g:launch(i,0,true);A.record();A.msg=nil
  local exported=false
  repeat
   local b=A.beat
   local on=false
   if i==1 then on=b<28 and 2
   elseif i==2 then on=b>=12 and b<24 and 3
   elseif i==3 then on=b>=16 and b<24 and 4;g.opt.cga=on and 1 or 0
   elseif i==4 then on=b>=40 and b<52 and 5
   elseif i==5 then on=b>=84 and 6 end
   if not exported and b>32.15 then stem();exported=true end
   writeFrame(on)
  until g.world.endAt and A.beat>=g.world.endAt
  assert(g.world.done=="clear")
  finish()
 end
 stage=6;g:home();g:key("down");g:key("return")
 local l=g.lab
 A.record();A.msg=nil
 l:key("l")
 local phase=0
 while A.beat<48 do
  local b=A.beat
  l.x=3+1.9*math.sin(b*1.33)
  l.h=({1,2,4,3,5,3,2,1,2,4,5,4,3,2,4,3})[math.floor(b*2)%16+1]
  if b>=12 then
   l.h=3+1.65*math.sin((b-12)*2.07)+.3*math.sin(b*9)
   if b<20 then l.tuning=2 elseif b<28 then l.tuning=3 else l.tuning=4 end
  end
  if phase==0 and b>16 then l:key("f");phase=1 end
  if phase==1 and b>20 then l:key("f");A.scene(.85,1.5);l:key("f2");phase=2 end
  if phase==2 and b>28 then l:key("f2");A.scene(.24,1.58);phase=3 end
  if phase==3 and b>36 then stem();phase=4 end
  if phase==4 and b>40 then l:key("m");phase=5 end
  if phase==5 and b>45 then l:key("l");l:key("space");phase=6 end
  writeFrame(b>=3.75 and b<36 and 7)
 end
 finish()
 video:close();pcm:close();cuts:close()
 love.event.quit()
end
return T

-- Reproducible climb on route 0909. Audio samples and video frames come
-- from the same clock. The pilot exclusively uses player inputs.
-- Run from source with love game --reel. Allow 2 GB free for lossless frames.
local A=require("sound")
local P=require("pixel")
local fs=love.filesystem
local R={}
function R.start(g)
 assert(A.active,A.error)
 assert(fs.createDirectory("reel"))
 local function open(file) return assert(fs.newFile("reel/"..file,"w")) end
 local video,pcm,cuts=open("video.rgba"),open("audio.pcm"),open("cuts.txt")
 local frame,capture,live=0,nil,nil
 local function write(nextCut)
  if nextCut~=capture then
   if capture then cuts:write(frame.."\n");print("cut",capture,frame) end
   capture=nextCut
  end
  for i=1,2 do
   local data=A.block(function(b) g:sim(b) end)
   if capture then assert(pcm:write(data)) end
   if live then assert(live:write(data)) end
  end
  if capture then
   g:draw();assert(video:write(P.data));frame=frame+1
  end
 end
 local function press(n)
  local stem=assert(A.export())
  A.msg=nil
  for _,suffix in ipairs({".sunvox",".mid"}) do
   assert(fs.write("reel/"..n..suffix,assert(fs.read(stem..suffix))))
  end
  print(n,"bpm",A.bpm,"pattern",table.concat(A.pattern),"patch",table.concat(A.profile),"beat",A.beat)
 end
 while A.beat<8 do write(1) end
 local dropped,falling=false,false
 g:start();g.pilot=true
 live=open("climb.pcm")
 repeat
  local w=g.world
  if w.level>=27 and w.ground and not dropped then
   dropped=true;falling=true;g.pilot=false;g.down=true
  end
  if falling and w.y<16.9*47 then
   g.down=false
   if w.ground then g.pilot=true;falling=false end
  end
  local b=A.beat
  local keep=b<28 and 2 or b>=35.9 and b<52 and 3 or b>=71.9 and b<84 and 4
    or b>=99.9 and b<112 and 5 or b>=127.9 and b<140 and 6 or b>=155.9 and 7 or false
  write(keep)
  assert(b<225)
 until g.mode=="roof"
 print("roof",frame,A.beat,g.world.falls,g.world.found,g.world.score)
 -- Include both bars of the crowd's reaction before displaying the results.
 while A.beat<188 do write(7) end
 assert(not g.welcoming)
 g:key("return")
 local i=1
 local actions={
  {185,"5"},{186,"7"},{187,"2"},{188,"c"},
  {188.4,1,1},{189,3,5},{189.6,4,6},{190.2,7,8},{190.9,9,3},{191.7,11,4},{192.4,12,3},
  {193.2,14,7},{193.8,15,2},{194.4,16,4},
  {195,"2"},{196,"x"},{196.8,"tab"},{197,"x"},{197.7,"]"},{198,"]"},{198.3,"]"},{198.6,"]"},
  {199,"]"},{199.3,"]"},{199.6,"]"},{200,"5"},{201,"7"},{201.4,"["},{201.6,"["},{201.8,"["},
  {202,"["},{202.2,"["},{202.4,"["},{202.6,"["}}
 while A.beat<240 do
  local a=actions[i]
  if a and A.beat>=a[1]+4 then
   if type(a[2])=="string" then g:key(a[2])
   else g.studio:mouse(45+18*(a[2]-1),71+(8-a[3])*14,1,false) end
   i=i+1
  end
  write(A.beat<212 and 7 or false)
 end
 press("01-First-Light")
 live:close();live=nil
 video:close();pcm:close();cuts:close()
 -- Two alternate sets recorded with the same in-game export commands.
 for index,preset in ipairs({
  {"02-After-Hours",910,2,124,{2,2,2,2,2},{1,0,0,3,2,0,8,0,0,6,0,5,0,3,4,0},.35},
  {"03-Garden-FM",911,3,112,{1,1,1,1,1},{8,0,3,0,5,0,0,7,0,2,0,4,0,0,3,6},.20},
  {"04-Roof-Antenna",912,4,132,{2,1,2,1,2},{1,2,0,4,5,0,0,6,5,0,8,0,7,3,0,0},.10}}) do
  local name,seed,key,bpm,choices,tune,dub=unpack(preset)
  A.tune(seed,"studio",tune,key,choices)
  A.tempo(bpm);A.scene(dub)
  for _,j in ipairs({3,4,5,6,7,8}) do g.studio:mute(j) end
  A.record();A.msg=nil
  local phase=0
  while A.beat<96 do
   local b=A.beat
   if b>=7.75 and phase==0 then g:key("3");g:key("5");phase=1
   elseif b>=15.75 and phase==1 then g:key("4");g:key("6");phase=2
   elseif b>=23.75 and phase==2 then g:key("7");g:key("8");phase=3
   elseif b>=56.1 and phase==3 then press(name);phase=4
   elseif b>=60 and phase==4 then A.scene(.96,1.8);phase=5
   elseif b>=63.75 and phase==5 then g:key("1");g:key("2");g:key("3");phase=6
   elseif b>=71.75 and phase==6 then A.scene(dub);g:key("1");g:key("2");g:key("3");phase=7
   elseif b>=87.75 and phase==7 then g:key("7");g:key("5");g:key("9");phase=8 end
   write(false)
  end
  A.stopTape();assert(fs.write("reel/"..name..".wav",assert(fs.read(A.path))))
 end
 love.event.quit()
end
return R

-- Reproducible vertical slices for a trailer and original score performances.
-- This path only runs for explicit --movie and --album launches.
local sv=require("sunvox")
local route=require("routes")
local tape=require("tape")
local function movie(b)
 local a=b.a
 local dir="film/"
 love.filesystem.createDirectory("film")
 local function clip(name,dur,fn)
  local outfile=assert(love.filesystem.newFile(dir..name..".rgba","w"))
  a.record(dir..name..".wav")
  for i=1,dur*30 do
   if fn then fn(i) end
   b.update(1/30)
   local data=b.draw():newImageData()
   assert(outfile:write(data));data:release()
  end
  outfile:close();a.record()
  print("take",name,dur,b.w and b.w.x,a.error);io.flush();assert(not a.error)
 end
 clip("01-title",3)
 local function play(i,skip,n,fn)
  b.show=false;b.launch(i,"demo")
  for j=1,skip*30 do b.update(1/30) end
  clip("0"..(i+1).."-road",n,fn)
 end
 play(1,0,14)
 play(2,4,8)
 play(3,2,8,function(i) if i==46 or i==180 then b.key("f5") end end)
 play(4,0,7)
 play(5,18,8)
 b.demo=false
 b.key("f2")
 clip("07-studio",9,function(i)
  if i==8 then b.key("l")
  elseif i==78 then b.key("r")
  elseif i==141 then b.key("l");b.key("space")
  elseif i==163 then b.key("3")
  elseif i==193 then b.key("3");b.key("space")
  elseif i==211 then b.key("b")
  elseif i==228 then b.key("b") end
  if i>25 and i<121 and i%12==0 then require("ui").pointer(b,174+((i/12)%8)*27,40+(i/12%5)*4,true) end
 end)
 b.key("escape")
 play(6,14,14)
end
local function album(b)
 local a=b.a
 love.filesystem.createDirectory("album")
 local bpm={}
 for i=1,6 do
  local name="album/0"..i.."-"..route[i][1]:gsub(" ","-")
  bpm[name]=route[i][5]
  b.launch(i,"demo")
  a.record(name..".wav")
  while b.w and not b.w.won and b.w.time<86 do b.update(1/60) end
  assert(b.w and b.w.won,"pilot stalled")
  for j=1,115 do b.update(1/60) end
  a.record()
  assert(tape(a,name))
  print(name,b.w.time,b.w.falls,b.w.found,a.s.step,a.error)
  assert(not a.error)
  a.stopped=true;a.pull(150)
  a.stopped=false
 end
 a.stopped=true;a.pull(300)
 assert(a.p:activeTracks()==0)
 a.clock:stop()
 for name,tempo in pairs(bpm) do
  local p=assert(sv.load(name..".sunvox"))
  local pat=assert(p:findPattern("Macro motion"))
  assert(p:patternInfo(pat).lines==256)
  local dur=p:lengthSeconds()
  assert(math.abs(dur-60*32/tempo)<.02)
  p:setAutostop(true);p:playFromBeginning()
  local max=0
  for i=1,math.ceil(dur*100)+50 do
   local f=sv.render(480)
   for j=0,959,2 do max=math.max(max,math.abs(f[j])) end
   if i==10 then assert(p:bpm()==tempo and p:tpl()==3) end
  end
  print("reopened",name,dur,max)
  assert(max>.025 and max<1.5)
  assert(p:close())
 end
end
local function stems(b)
 local a=b.a
 local ffi=require("ffi")
 a.stopped=true; a.pull(120); a.clock:stop()
 assert(a.p:silence())
 local names={"Clockwork","Bass","Reed","Silk","Tines","Tune","Spark","Birds"}
 for _,stem in ipairs(names) do
  local p=assert(sv.load("album/05-Lantern-Fair.sunvox"))
  for _,n in ipairs(names) do
   local k=assert(p:findPattern(n))
   p:mutePattern(k,n~=stem)
  end
  local f=assert(love.filesystem.newFile("album/"..stem..".f32","w"))
  local left=math.floor(60*32*48000/140+.5)
  p:setAutostop(true);p:playFromBeginning()
  while left>0 do
   local k=math.min(left,480)
   local data=sv.render(k)
   assert(f:write(ffi.string(data,k*8)))
   left=left-k
  end
  assert(p:close());f:close()
 end
end
return {movie=movie,album=album,stems=stems}

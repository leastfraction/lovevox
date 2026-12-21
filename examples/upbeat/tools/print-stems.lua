-- Optional mastering pass. Copy to a temporary LÖVE folder as main.lua
-- beside sunvox.lua, sunvox/, libs/ and Studio/ from this release.
local sv=require("sunvox")
local ffi=require("ffi")
local fs=love.filesystem
function love.errorhandler(e) print(e,debug.traceback());os.exit(1) end
local function render(path,solo)
 local p=assert(sv.load("Studio/"..path))
 local raw,slot=sv.raw(),p.slot
 assert(p:lengthLines()==256)
 if solo then
  local found=false
  assert(p:withLock(function()
   for id=0,raw.sv_get_number_of_patterns(slot)-1 do
    if raw.sv_get_pattern_lines(slot,id)>0 then
     local name=ffi.string(raw.sv_get_pattern_name(slot,id))
     if name==solo then found=true end
     assert(raw.sv_pattern_mute(slot,id,(name==solo or name=="Clock") and 0 or 1)>=0)
    end
   end
   return true
  end))
  assert(found,"missing pattern "..solo)
 end
 local n=p:lengthFrames()
 assert(p:setAutostop(true))
 local file
 if solo then
  file=assert(fs.newFile("stems/"..solo:gsub(" ","-")..".pcm","w"))
 end
 assert(p:playFromBeginning())
 local peak,energy,rest=0,0,n
 repeat
  local frames=math.min(rest,960)
  assert(sv.update(frames/48000))
  local data=assert(sv.render(frames))
  for j=0,frames*2-1 do peak=math.max(peak,math.abs(data[j]));energy=energy+data[j]^2 end
  if file then assert(file:write(ffi.string(data,frames*8))) end
  rest=rest-frames
 until rest==0
 print(path,solo or "ALL",p:bpm(),n,peak,math.sqrt(energy/(2*n)))
 assert(peak>.0001 and peak<8 and n>480000)
 if file then file:close() end
 assert(p:close())
end
function love.load()
 fs.setIdentity("upbeat-mastering");assert(fs.createDirectory("stems"))
 assert(sv.init({offline=true,freq=48000}))
 for _,name in ipairs(fs.getDirectoryItems("Studio")) do
  if name:match("sunvox$") then
   render(name)
   if name:match("^01") then
    for _,solo in ipairs({"Kick","Hats and clap","Bass","Chords","Percussion","Arp","Lead","Sky","Tapes"}) do render(name,solo) end
   end
  end
 end
 sv.deinit();love.event.quit()
end

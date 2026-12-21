local ffi=require("ffi")
local sv=require("sunvox")
local pack=require("sunvox.pack")
local Score=require("score")
local A={keys={"eclipse","rush","lift","bloom","peril","tide"},
 buses={"drums","bass","chords","tune","choir","foley","calls"},sr=48000,gain=1.24}
local function noteError(err)
 A.error=tostring(err)
 print("audio:",A.error)
end
local function check(ok,err) if ok==nil and err then noteError(err) end end
function A.cue(name,params)
 if params and params.x then
  A.events[name]=params
  params=params.note and {note=params.note} or {}
 end
 local h,e=A.c:fire(name,params)
 if not h and e~="cooldown" and e~="chance" then noteError(e) end
end
function A.pick(d)
 local n=Score.write(A.s,d)
 A.cue("collect",{note=n})
end
function A.free()
 Score.free(A.s)
 A.cue("wake")
end
function A.setStage(stage,seed)
 A.loop=nil;A.s=Score.new(stage,seed or 1989)
 A.s.wantNight=false
 A.s.wantCritical=false
 A.clock:setBpm(A.s.bpm)
 A.m:set("eclipse",0,.22)
 A.m:set("peril",0,.2)
 A.m:set("lift",0,.2)
 A.m:set("rush",.21,.2)
end
function A.setState(night,hp,rush,lift,boss)
 local s=A.s
 s.boss=boss
 Score.harmonic(s,night,hp==1)
 A.m:set("eclipse",night and 1 or 0)
 A.m:set("peril",hp==1 and 1 or hp==2 and .27 or 0)
 A.m:set("rush",rush)
 A.m:set("lift",lift)
end
-- Four bars of live movement become a reusable automation phrase in Music Box.
function A.captureMotion()
 local s=A.s
 local n=math.min(64,s.step+1)
 A.motion={};A.loop=nil
 for k=s.step-n+1,s.step do A.motion[#A.motion+1]=s.history[k%128+1].knobs end
end
function A.toggleMotion()
 if A.loop then A.loop=nil;return "LIVE DIALS" end
 if not A.motion or #A.motion<4 then A.captureMotion() end
 if #A.motion<4 then return "PLAY A LITTLE LONGER" end
 A.loop=0
 return "LOOPING MOVEMENT"
end
function A.step(dt)
 check(A.clock:update(dt))
 check(A.c:update(dt))
 check(A.m:update(dt))
 check(A.b:update(dt))
 check(sv.update(dt))
 A.renderBeat=A.clock:getBeat()
end
local function header(bytes)
 return "RIFF"..love.data.pack("string","<I4",bytes+36).."WAVEfmt "..love.data.pack("string","<I4I2I2I4I4I2I2",16,1,2,A.sr,A.sr*4,4,16).."data"..love.data.pack("string","<I4",bytes)
end
function A.record(path)
 if A.rec then
  A.rec:seek(0); A.rec:write(header(A.bytes)); A.rec:close(); A.rec=nil
  return "WAV SAVED"
 end
 A.bytes=0
 local f,err=love.filesystem.newFile(path or A.path()..".wav","w")
 if not f then return "WRITE ERROR" end
 f:write(header(0)); A.rec=f
 return "RECORDING WAV"
end
function A.path()
 local tag="Bellhop-"..A.s.route.."-"..os.date("%Y%m%d-%H%M%S")
 local i=0
 while love.filesystem.getInfo(tag..".wav") or love.filesystem.getInfo(tag..".mid") do
  i=i+1; tag=tag.."-"..i
 end
 return tag
end
local function tap(ptr,n)
 if A.rec then
  if A.bytes>2000000000 or not A.rec:write(ffi.string(ptr,n*4)) then A.record()
  else A.bytes=A.bytes+n*4 end
 end
 A.blocks=A.blocks+1
end
function A.init(shader,manual,bufferCount)
 A.blocks=0; A.shader=shader; A.renderBeat=0; A.beat=0; A.events={}
 A.raw=ffi.new("int16_t[?]",960)
 assert(sv.init{offline=true,freq=A.sr})
 if not manual then
  local renderer=select(4,love.graphics.getRendererInfo()) or ""
  local depth=bufferCount or (renderer:lower():find("llvmpipe",1,true) and 11 or 7)
  local ok,o,err=pcall(require("sunvox.output").new,{sampleRate=A.sr,block=480,buffers=depth,limiter=true,gain=A.gain})
  if ok and o then A.out=o; o:onBlock(A.step); o:tap(tap)
  else print("Silent output",err or o); A.silent=true end
 end
 A.p=assert(sv.new{trackFirst=16,trackLast=31})
 A.clock=require("sunvox.clock").new(A.p,{bpm=116,lookahead=.026})
 local p,issues=pack.load("orchestra.lua",{proj=A.p,clock=A.clock,hooks={sky=shader},rng=require("sunvox.rng").newStream(1073)})
 assert(p,pack.formatIssues(issues or {}))
 A.pack=p; A.m=p.macros; A.b=p.buses; A.c=p.cues
 A.c:enableLog(18)
 A.hit=A.m:env("glint",{target="bloom",attack=.012,decay=.39,curve="out"})
 A.c:on("halo",function() A.hit:trigger() end)
 A.c:on("wing",function() A.hit:trigger() end)
 A.c:on("seal",function() A.hit:trigger() end)
 for _,n in ipairs({"wing","seal","halo","dust","crack"}) do
  A.c:on(n,function(_,_,source) if A.emit then A.emit(n,A.events[source]) end end)
 end
 A.pack:onReload(function(_,issues) A.message=#(issues or {})>0 and "PACK RELOADED - CHECK LOG" or "PACK RELOADED"
  print("pack reload",pack.formatIssues(issues or {})) end)
 A.pack:onError(function(v) A.message="PACK REFUSED - KEPT LIVE";print(pack.formatIssues(v)) end)
 A.ov=require("sunvox.overlay").new{clock=A.clock,proj=A.p,pack=p,cues=A.c,macros=A.m,
  output=A.out,buses=A.b,title="Bellhop / lovevox R6",width=458,x=12,y=12,compactKey="f4"}
 A.setStage(1)
 local function play(beat,e)
  A.clock:at(beat,{track=e.track,module=e.module,note=e.note,vel=e.vel,durationBeats=e.durationBeats})
 end
 A.controls={}
 local data=p:getData()
 for _,key in ipairs(A.keys) do
  for _,target in ipairs(data.macros[key].targets) do
   if target.module then
    local ctl=A.p:ctlIndex(target.module,target.ctl)
    table.insert(A.controls,{target.module,ctl})
   end
  end
 end
 A.clock:everyAhead("1/16",function(_,_,beat)
  if A.stopped then return end
  local s=A.s
  s.origin=s.origin or beat
  local k=math.floor((beat-s.origin)*4+.5)
  if A.loop then
   A.loop=A.loop%#A.motion+1
   local z=A.motion[A.loop]
   for j=1,5 do A.m:set(A.keys[j],z[j],.062,"smooth") end
   Score.harmonic(s,z[1]>=.5,z[5]>.72)
  end
  Score.run(s,k,beat,A.m,play)
  local ev=s.history[k%128+1]
  ev.ctl={}
  for j,pair in ipairs(A.controls) do ev.ctl[j]=A.p:getCtl(pair[1],pair[2],1) end
 end)
 A.clock:start()
 A.remain=0
end
-- Deterministic capture/offline fallback. Same 10 ms callback and limiter transfer as D0.
function A.pull(n)
 for k=1,n do
  A.step(.01)
  local data=sv.render(480)
  if A.rec then
   for i=0,959 do
    local x=data[i]*A.gain
    local a=math.abs(x)-.77
    if a>0 then x=(x<0 and -1 or 1)*(.77+.225*a/(a+.225)) end
    A.raw[i]=(x<0 and -1 or 1)*math.floor(math.abs(x)*32767+.5)
   end
  end
  tap(A.raw,480)
 end
end
function A.update(dt)
 A.ov:update(dt)
 if A.out then check(A.out:update())
 else
  A.remain=A.remain+dt*100
  local n=math.floor(A.remain+.00001)
  A.pull(n);A.remain=A.remain-n
 end
 local latency=A.out and A.out:getLatency() or 0
 A.beat=math.max(0,A.renderBeat-latency*A.s.bpm/60-(A.s.origin or 0))
 A.pack:update(dt)
end
function A.pause(v)
 if A.out then if v then A.out:pause() else A.out:resume() end end
end
function A.close()
 if A.rec then A.record() end
 if A.out then A.out:close() end
 if A.clock then A.clock:stop() end
 sv.deinit()
end
return A

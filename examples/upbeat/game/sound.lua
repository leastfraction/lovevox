local sv=require("sunvox")
local Clock=require("sunvox.clock")
local Music=require("sunvox.music")
local Rhythm=require("sunvox.rhythm")
local R=require("sunvox.rng")
local Snap=require("sunvox.snapshot")
local Units=require("sunvox.units")
local ffi=require("ffi")
local D=require("charts")
local floor,min,max,abs=math.floor,math.min,math.max,math.abs
local A={hz=48000,n=480,beat=0,scope={},peak=0}
-- Track 30 is outside the effects allocator (0..29). One block counter owns
-- both the pitch sweep and its release. A bend after note-off restarts the saw.
local scratchTrack=30
local scratchBlocks=floor(.59*A.hz/A.n+.5)
local scratchAge
local function stopScratch()
 if not scratchAge then return true end
 scratchAge=scratchBlocks  -- retry a refused off next block without bending
 if not A.fx:noteOff("Scratch",nil,scratchTrack) then return false end
 scratchAge=nil
 return true
end
local raw={scaled=0}
local function real(n) return {n,scaled="real"} end
local function gen(name,wave,vol,att,rel,pan)
    return {name=name,type="Generator",ctls={Volume=real(vol),Waveform=real(wave),
        Mode=real(0),Panning=real(pan or 128),Attack=real(att),Release=real(rel)}}
end
local function fm(name,v,m,ratio,rel,pan)
    return {name=name,type="FM",ctls={["C.Volume"]=real(v),["M.Volume"]=real(m),
        ["M.Freq ratio"]=real(ratio),["C.Attack"]=real(1),["M.Attack"]=real(0),
        ["C.Decay"]=real(19),["M.Decay"]=real(12),["C.Sustain"]=real(77),
        ["M.Sustain"]=real(34),["C.Release"]=real(rel),["M.Release"]=real(16),
        Mode=real(0),Panning=real(pan),Polyphony=real(8)}}
end
local function kick(name,v,w,rel)
    return {name=name,type="Kicker",ctls={Volume=real(v),Waveform=real(w),
        Release=real(rel),Acceleration=real(212),["No click"]=real(1),Polyphony=real(3)}}
end
-- Two SunVox slots share one offline render. The cue bus never gets
-- transcribed into the sequencer or into the exported club arrangement.
local function eventBus()
 local p=assert(sv.new({trackFirst=0,trackLast=29}))
 local nodes={kick("Heel",77,0,12),kick("Click",61,2,7),gen("Hiss",3,49,1,10),
   gen("Scratch",1,65,0,28),gen("Tweet",0,63,1,12),fm("Chime",100,62,4,38,136),
   {name="Dust",type="Filter",ctls={Freq=real(1420),Resonance=real(232)}},
   {name="Alley",type="Reverb",ctls={Wet=real(63),Damp=real(145),Feedback=real(179)}}}
 p:buildGraph({modules=nodes,routes={{"Heel","Output"},{"Click","Output"},{"Hiss","Dust"},
   {"Scratch","Dust"},{"Dust","Output"},{"Tweet","Alley"},{"Chime","Alley"},{"Alley","Output"}}})
 p:setBase("Dust","Freq",1420,raw)
 local function riff(name,notes,m,v,s)
  local a={}
  for i,n in ipairs(notes) do
   a[i]={module=m,note=function(_,key) return key+n end,vel=v,duration=s*1.8,delay=(i-1)*s}
  end
  p:define(name,a)
 end
 riff("jump",{0,5},"Tweet",.40,.033)
 riff("kick",{0,12},"Tweet",.51,.04)
 riff("spring",{0,7,12,19},"Tweet",.52,.046)
 riff("spin",{-5,0},"Chime",.49,.033)
 riff("perfect",{0,7,12},"Chime",.58,.056)
 riff("lift",{-5,0,7,12},"Tweet",.38,.051)
 riff("tape",{0,12},"Chime",.64,.079)
 riff("deck",{0,7,12,19},"Chime",.55,.084)
 riff("stem",{0,12},"Chime",.42,.11)
 riff("top",{0,7,12,14,15,19,24},"Chime",.61,.114)
 riff("choose",{7,12},"Tweet",.43,.05)
 riff("menu",{0},"Tweet",.39,.028)
 p:define("land",{{module="Heel",note=44,vel=.51,duration=.063},
   {module="Hiss",note=58,vel=.33,duration=.04}})
 p:define("snap",{{module="Click",note=66,vel=.58,duration=.06},
   {module="Hiss",note=74,vel=.51,duration=.11}})
 p:define("slip",{{module="Hiss",note=49,vel=.63,duration=.26},
   {module="Heel",note=30,vel=.81,duration=.19},
   {module="Dust",ctl="Freq",to=5900,scaled=0,ramp=.046,back=.6,curve="out"}})
 return p
end
local function analog(name,vol,w,cut,rel,pan,beat)
 return {name=name,type="Analog generator",ctls={Volume=real(vol),Waveform=real(w),Filter=real(1),
   ["F.exponential freq"]=real(0),["F.freq"]=real(cut),["F.resonance"]=real(beat and 371 or 112),
   Attack=real(1),Release=real(rel),Mode=real(0),Osc2=real(beat and 1005 or 989),
   ["Osc2 volume"]=real(beat and 10330 or 19700),Panning=real(pan)}}
end
local function orchestra()
 local p=assert(sv.new({trackFirst=24,trackLast=31}))
 local nodes,links={},{}
 local function add(n,bus)
  n.x,n.y=-543,(#nodes-10)*53
  nodes[#nodes+1]=n;links[#links+1]={n.name,bus or "Club"}
 end
 add(fm("Tape",108,45,3,53,146),"Dub")
 add(fm("Glass",68,71,2,26,74),"Dub")
 add(gen("Saw",1,25,1,11,89),"Dub")
 add(gen("Whistle",5,76,6,54,146),"Dub")
 add(gen("Laser",2,29,2,20,133),"Dub")
 add(fm("Bell",81,87,5,45,175),"Dub")
 add(gen("Rise",0,38,23,61,120),"Hall")
 add(fm("Ghost",75,41,1,85,114),"Hall")
 add(analog("Warm",32,1,1620,48,98,false),"Hall")
 add(fm("Stab",71,58,2,23,119),"Hall")
 add(gen("Air",3,25,1,9,168),"Hall")
 add(fm("Horns",73,60,1,32,156),"Hall")
 add(analog("Acid",74,1,1830,12,128,true))
 add(gen("Deep",0,101,1,10,128))
 add(gen("Sub",5,74,1,11))
 add(kick("Kick",184,2,32))
 add(kick("Conga",81,0,11))
 add(gen("Hat",3,22,0,2,150))
 add(gen("Clap",3,52,0,9,123))
 add(kick("Body",71,0,12))
 add(gen("Roll",3,43,0,4,112))
 local function effect(name,kind,x,y,ctls,bus)
  nodes[#nodes+1]={name=name,type=kind,x=x,y=y,ctls=ctls}
  links[#links+1]={name,bus}
 end
 effect("Dub","Echo",-368,-307,{Wet=real(44),Dry=real(232),Delay=real(98),Feedback=real(68)},"Hall")
 effect("Hall","Reverb",-254,-147,{Wet=real(31),Dry=real(231),Damp=real(164),Feedback=real(201)},"Club")
 effect("Club","Filter",-125,0,{Freq=real(11800),Resonance=real(52),Mode=real(0)},"Output")
 p:buildGraph({modules=nodes,routes=links})
 local function commit() assert(sv.update(.001));assert(sv.render(48)) end
 commit()
 local group={"Club","Hall","Dub"}
 local bright=assert(Snap.capture(p,group))
 Units.setCtl(p,"Club","Freq",1100,"hz")
 p:ctl("Dub","Wet",123,raw);p:ctl("Dub","Feedback",147,raw)
 p:ctl("Hall","Wet",99,raw);p:ctl("Hall","Damp",179,raw)
 commit()
 local distant=assert(Snap.capture(p,group))
 A.scenes={bright,distant}
 Snap.restore(p,bright);commit()
 return p
end
function A.scene(v,t)
 v=D.clamp(v,0,1)
 if A.active and A.morph~=v then
  local target=Snap.blend(A.scenes[1],A.scenes[2],v)
  Snap.restore(A.music,target,{seconds=t or .42,curve="smooth"})
 end
 A.morph=v
end
function A.init(opts,headless)
 A.opts=opts
 local ok,err=pcall(function()
  assert(sv.init({offline=true,freq=A.hz}))
  sv.setAudioSlice(48)
  A.fx=eventBus()
  A.data=love.sound.newSoundData(A.n,A.hz,16,2)
  A.ptr=ffi.cast("int16_t*",A.data:getFFIPointer())
  A.active=true
 end)
 if not ok then A.disable(err);return end
 if not headless then
  local ready,s=pcall(love.audio.newQueueableSource,A.hz,16,2,5)
  if ready and s then A.source=s else A.noDevice=true end
 end
end
function A.disable(msg)
 A.error=tostring(msg)
 print("Audio offline",A.error)
 A.shutdown()
end
A.groups={"KICK","HATS","BASS","KEYS","PERC","ARP","LEAD","HALO","TAPE"}
A.reps={"Kick","Hat","Deep","Warm","Conga","Glass","Whistle","Rise","Tape"}
function A.key(k)
 A.tonic=k
 A.scale=Music.newScale(unpack(D.scales[k]))
end
function A.tempo(v)
 if A.bpm==v then return end
 A.bpm=v
 if A.active then assert(A.clock:setBpm(v)) end
end
function A.tune(seed,mode,tune,key,choices)
 stopScratch() -- the effects slot survives a restart or return to the title
 local r=R.newStream(seed):child("dj")
 A.bar,A.stalled,A.left=nil,0,0
 A.seed,A.mode,A.beat,A.index,A.peak=seed,mode,0,0,0
 A.bpm=mode=="game" and 114 or 128
 A.stems=mode=="game" and 1 or mode=="title" and 7 or 13
 A.profile=choices or {1,2,1,1,2}
 A.pattern=tune or D.empty()
 A.key(key or (seed-1)%4+1)
 A.meters,A.log,A.parts={},{},{}
 for i=1,9 do A.parts[i]=true;A.meters[i]=0 end
 A.morph,A.panic,A.lastLevel,A.lastVol=nil,false,nil,nil
 A.progression=r:pick({{1,1,6,7,1,4,3,7},{1,6,3,7,1,4,6,5},{1,7,4,1,6,7,4,3}})
 A.bass=Rhythm.euclid(r:int(5,7),16,r:int(1,4))
 A.stab=Rhythm.euclid(3,16,2)
 A.arpeggio=Rhythm.euclid(9,16,r:int(1,6))
 A.hook=Rhythm.euclid(r:int(4,6),16,r:int(0,3))
 A.phrase={}
 local w=R.newWalk(r:child("hook"),{min=1,max=6,start=2})
 for i=1,16 do A.phrase[i]=({0,2,4,6,7,9})[w:next()] end
 A.phrase[1],A.phrase[16]=4,0
 A.grace=r:child("turnaround")
 if not A.active then return end
 if A.source then A.source:stop() end
 if A.clock then A.clock:stop();A.music:close() end
 A.music=orchestra()
 A.clock=Clock.new(A.music,{bpm=A.bpm,lookahead=.018})
 A.clock:start()
 A.hat=Rhythm.newVoice(A.clock,{module="Hat",note=70,vel=.48,duration=.032,step="1/16",
   pattern=Rhythm.euclid(7,16,2),swing=.17,rng=r:child("shuffle"):toFunction(),
   onStep=function(_,pos,b,played)
    if played then
     A.log[#A.log+1]={t=b,track=1,module="Hat",pitch=70,vel=.48,d=.064}
     A.meters[2]=max(A.meters[2],.53)
    end
   end})
 A.hat:setChance(mode=="game" and 0 or 1)
 A.hat:start("bar")
 A.scene(mode=="title" and .34 or 0,.1)
end
function A.syncHat()
 if A.active then
  A.hat:setChance((A.parts[2] and A.stems>=2 and not A.panic) and 1 or 0)
 end
end
function A.sfx(name,k)
 if not A.active then return end
 local key=A.scale:getNote(1)+12
 if name=="tape" then key=A.scale:getNote(k)+12
 elseif name=="jump" or name=="spin" or name=="land" or name=="perfect" then
  key=A.scale:getNote(({1,3,4,5,7})[1+k%5])+5
 elseif name=="slip" and stopScratch() then
  local track,_,started=A.fx:noteFreq("Scratch",490,.69,scratchTrack)
  -- noteFreq can return nil, err, track if only the initial bend failed.
  if track or started then scratchAge=0 end
 end
 A.fx:trigger(name,key)
end
function A.mix(w,preview)
 local stems=floor(w.high/8)+1
 local dead=w.muteUntil>w.beat
 if A.lastLevel~=stems or dead~=A.panic then
  A.stems,A.panic,A.lastLevel=stems,dead,stems
  A.scene(dead and 1 or .17*(1-(stems-1)/12),dead and .09 or .52)
  if A.active then
   A.hat:setSteps(Rhythm.euclid(stems>9 and 11 or stems>4 and 9 or 6,16,2))
   A.syncHat()
  end
 end
 A.pattern=w.tune
 A.profile=w.choices
 if w.choosing then
  A.profile=D.copy(w.choices)
  A.profile[w.choosing]=preview or 1
 end
 if floor(A.beat/4)~=A.bar then
  A.bar=floor(A.beat/4)
  A.tempo(114+floor(w.high/16)*4)
 end
end
local function score(step)
 local i,bar=step%16,floor(step/16)
 local f=A.stems
 local l=A.panic and 1 or f
 local t=step*.25+(i%2==1 and .014 or 0)
 local chord=A.progression[bar%8+1]
 local function n(d) return A.scale:getNote(chord+d) end
 local function play(tr,module,note,v,d,g)
  if not A.parts[g] then return end
  A.clock:at(t,{module=module,note=note,track=tr,vel=v,duration=60*d/A.bpm})
  A.meters[g]=max(A.meters[g],v)
  A.log[#A.log+1]={t=t,track=tr,module=module,pitch=note,vel=v,d=d}
 end
 if i==0 and bar%8==0 then
  local log={}
  for _,q in ipairs(A.log) do if q.t>=t-40 then log[#log+1]=q end end
  A.log=log
 end
 local choices=A.profile
 local grace=A.grace:float()
 -- Four to the floor. The kick is also the timing cue during a fall.
 if i%4==0 or (bar%4==3 and i==14 and l>=4) then
  play(0,"Kick",34,i==0 and .93 or i==14 and .57 or .81,.27,1)
 end
 if l>=2 and i%4==2 then play(2,"Air",74,.52,.123,2) end
 if l>=3 then
  local k=n(0)
  if k>40 then k=k-12 end
  if i%4==2 or A.bass[i+1] and i%4~=0 then
   local acid=choices[1]==2
   local voice=acid and "Acid" or "Deep"
   local octave=(i==7 or i==15) and 12 or 0
   local duration=i%4==2 and .37 or .171
   play(3,voice,k+octave,i%4==2 and .86 or .63,duration,3)
   if i%4==2 then play(4,"Sub",k>33 and k-12 or k,.72,.31,3) end
   if acid then Units.rampCtl(A.music,"Acid","F.freq",630+2430*grace,.104,"smooth","hz") end
  end
 end
 if l>=4 and (i==4 or i==12 or i==15 and bar%4==3) then
  play(5,"Clap",61,i==15 and .40 or .71,.12,2)
  play(6,"Body",48,i==15 and .38 or .70,.17,2)
 end
 local short=choices[2]==2
 if l>=5 and ((short and A.stab[i+1]) or (not short and (i==0 or i==10))) then
  for j=0,2 do
   local nn=n(j*2)
   if nn<44 then nn=nn+12 end
   play(7+j,short and "Stab" or "Warm",nn,short and .51 or .52,short and .24 or i==0 and 2.26 or 1.26,4)
  end
 end
 if l>=6 and (i==3 or i==9 or i==11 or i==15) then play(10,"Conga",i==9 and 53 or 46,.58,.13,5) end
 if l>=7 and A.arpeggio[i+1] and (bar%4~=3 or i<11) then
  local m=({0,4,7,9,11,9,7,4})[(i+bar)%8+1]
  play(11+i%2,choices[3]==2 and "Saw" or "Glass",n(7+m),.48,.19,6)
 end
 if l>=8 and (i%4==3 or grace<.17) then play(13,"Roll",67,.32,.081,5) end
 if l>=9 and (A.hook[i+1] or i==0) and (bar%4~=1 or i<8) then
  local j=bar%8<4 and (i+1) or 16-i
  play(14,choices[4]==2 and "Laser" or "Whistle",n(7+A.phrase[j]),.70,i==0 and .72 or .31,7)
 end
 if l>=10 and bar%4==3 and (i==8 or i>=11) then
  play(15,"Roll",54+2*(i-8),.41+(i-8)*.05,.104,5)
 end
 if l>=11 and (i==0 or i==8) then
  for j=0,1 do play(16+j,choices[5]==2 and "Ghost" or "Rise",n(7+j*4),.42,1.85,8) end
 end
 if l>=12 and (i==2 or i==7 or i==13) then play(18,"Bell",n(i==7 and 16 or 14),.54,.3,8) end
 if l>=13 and (i==0 or i==6 or i==12) and bar%4<2 then play(19,"Horns",n(i==6 and 11 or 7),.57,.59,8) end
 local v=A.pattern[i+1]
 if v and v>0 and not A.panic then
  play(20+i%2,"Tape",A.scale:getNote(v)+12,.54,.21,9)
 end
end
-- Tap the same post-limiter stream that goes to the device. WAV is
-- written incrementally so long takes don't grow RAM usage.
local function header(n)
    local body=love.data.pack("string","<I2I2I4I4I2I2",1,2,A.hz,A.hz*4,4,16)
    local function word(x) return love.data.pack("string","<I4",x) end
    return "RIFF"..word(36+n).."WAVEfmt "..word(16)..body.."data"..word(n)
end
function A.stopTape()
    if not A.file then return end
    local f=A.file
    A.file=nil
    local ok=f:seek(0) and f:write(header(A.bytes))
    local closed=f:close()
    A.msg=ok and closed and "TAKE SAVED   /   F9 OPEN FOLDER" or "TAPE WRITE FAILED"
end
function A.record()
    if A.file then return A.stopTape() end
    if not A.active then A.msg="AUDIO OFFLINE"; return end
    local stem=os.date("Upbeat-%Y%m%d-%H%M%S").."-"..A.seed
    local path=stem..".wav"
    local i=1
    while love.filesystem.getInfo(path) do i=i+1;path=stem.."-"..i..".wav" end
    local f=love.filesystem.newFile(path)
    if not f:open("w") or not f:write(header(0)) then A.msg="TAPE WRITE FAILED";return end
    A.file,A.path,A.bytes=f,path,0
    A.msg="RECORDING   /   F8 STOP"
end
function A.export()
 if not A.active then A.msg="AUDIO OFFLINE";return end
 local stop=max(4,floor(A.beat/4)*4)
 local from=max(0,stop-32)
 local out={}
 for _,n in ipairs(A.log) do
  if n.t>=from and n.t<stop then
   local t=n.t-from
   repeat
    out[#out+1]={t=t,track=n.track,module=n.module,pitch=n.pitch,vel=n.vel,d=n.d}
    t=t+stop-from
   until t>=32
  end
 end
 if #out==0 then A.msg="PLAY SOME NOTES FIRST";return end
 table.sort(out,function(a,b) return a.t<b.t end)
 local ok,r=pcall(require("pressing").write,A,out)
 if ok then A.msg="SUNVOX + MIDI SAVED   /   F9 FOLDER";return r end
 print("Export failed",r);A.msg="EXPORT FAILED"
end
function A.block(sim)
 local dt=A.n/A.hz
 if not A.active then
  A.beat=A.beat+dt*A.bpm/60;sim(A.beat);return
 end
 local c=A.clock
 local m=A.opts.music*(A.mode=="title" and .058 or .083)
 if m~=A.lastVol then A.music:volume(m);A.lastVol=m end
 if A.opts.effects~=A.lastFX then A.fx:volume(A.opts.effects*.073);A.lastFX=A.opts.effects end
 while A.index/4<=c:getBeat()+.09 do score(A.index);A.index=A.index+1 end
 assert(c:update(dt))
 A.beat=c:getBeat()
 sim(A.beat)
 if scratchAge then
  if scratchAge>=scratchBlocks then
   stopScratch()
  else
   local u=scratchAge*dt
   A.fx:bend(scratchTrack,490*2^(-5*u+.28*math.sin(u*35)),"Scratch")
   scratchAge=scratchAge+1
  end
 end
 assert(sv.update(dt))
 local data=assert(sv.render(A.n))
 local ptr,peak=A.ptr,0
 for i=0,A.n*2-1 do
  local v=data[i]*1.39
  local z=abs(v)
  if z>.77 then
   local a=z-.77
   v=(v>0 and 1 or -1)*(.77+.225*a/(a+.225))
  end
  ptr[i]=v*26500;peak=max(peak,abs(v))
 end
 A.peak=max(peak,A.peak*.93)
 for i=1,9 do A.meters[i]=(A.meters[i] or 0)*.935 end
 for i=1,120 do A.scope[i]=ptr[(i-1)*8]/32768 end
 if A.file then
  if A.file:write(ffi.string(ptr,A.n*4)) then
   A.bytes=A.bytes+A.n*4
   if A.bytes>=A.hz*4*1800 then A.stopTape() end
  else A.stopTape();A.msg="TAPE FULL" end
 end
 return A.data
end
function A.pump(dt,sim)
 if A.active and A.source then
  local s=A.source
  local free=s:getFreeBufferCount()
  for i=1,free do
   if not s:queue(A.block(sim)) then A.noDevice=true;A.source=nil;return end
  end
  if not s:isPlaying() then s:play() end
  A.stalled=free==0 and (A.stalled or 0)+math.min(dt,.08) or 0
  if A.stalled>.5 then
   -- Keep climbing with the internal renderer if the OS loses its device.
   s:stop();A.noDevice=true;A.source=nil
  end
 else
  A.left=(A.left or 0)+math.min(dt,.15)
  while A.left>=.01 do A.left=A.left-.01;A.block(sim) end
 end
end
function A.shutdown()
 stopScratch()
 if A.file then A.stopTape() end
 if A.source then A.source:stop();A.source=nil end
 if A.clock then A.clock:stop();A.clock=nil end
 if sv.isInitialized() then sv.deinit() end
 A.active=false;scratchAge=nil
end
return A

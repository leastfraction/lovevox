-- PHASEWING. SunVox owns every sound. The same 480-frame blocks also
-- step the simulation. No wall clock, beat detection or prerecorded loops.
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
local function eventBus()
 local p=assert(sv.new({trackFirst=0,trackLast=31}))
 local v={gen("Noise",3,72,0,11),gen("Air",3,87,1,31),gen("Wire",0,67,0,10),
  fm("Coin",105,49,3,52,138),kick("Thud",156,0,41),kick("Zip",72,2,8),
  {name="Earth",type="Filter",ctls={Freq=real(970),Resonance=real(211)}},
  {name="Hall",type="Reverb",ctls={Wet=real(71),Damp=real(167),Feedback=real(192)}}}
 local routes={{"Noise","Output"},{"Wire","Hall"},{"Coin","Hall"},{"Hall","Output"},{"Air","Earth"},
  {"Earth","Output"},{"Thud","Output"},{"Zip","Output"}}
 p:buildGraph({modules=v,routes=routes})
 local function phrase(name,notes,m,v,d)
  local a={}
  for i,n in ipairs(notes) do
   a[i]={module=m or "Coin",note=function(_,root) return root+n end,vel=v or .49,duration=d*1.76,delay=(i-1)*d}
  end
  p:define(name,a)
 end
 phrase("center",{0,7,12},nil,.55,.082)
 phrase("fork",{0,12},nil,.53,.057)
 phrase("gate",{0},nil,.48,.078)
 phrase("shield",{-12,-5,0,7,12},"Wire",.36,.048)
 phrase("alarm",{0,-1,0,-1},"Wire",.55,.098)
 phrase("boss",{0,-12,0,-13,-12},"Wire",.65,.16)
 phrase("lost",{7,5,3,0,-1,-12},"Wire",.66,.155)
 phrase("clear",{0,7,12,14,19,24},nil,.54,.125)
 phrase("menu",{5},"Wire",.44,.036)
 phrase("go",{0,7,12},nil,.51,.063)
 phrase("tap",{0},"Wire",.45,.037)
 p:setBase("Earth","Freq",970,raw)
 p:define("damage",{{module="Thud",note=34,vel=.91,duration=.18},
  {module="Air",note=40,vel=.9,duration=.17},{module="Noise",note=56,vel=.48,duration=.08},
  {module="Earth",ctl="Freq",to=2870,scaled=0,ramp=.025,back=.38,curve="out"}})
 p:define("breakup",{{module="Thud",note=43,vel=.67,duration=.16},
  {module="Air",note=38,vel=.62,duration=.12},{module="Noise",note=65,vel=.33,duration=.035}})
 p:define("blast",{{module="Zip",note=38,vel=.7,duration=.13},{module="Air",note=40,vel=.65,duration=.24}})
 p:define("beam",{module="Zip",note=48,vel=.42,duration=.041})
 p:define("shot",{module="Zip",note=function(_,note) return note+5 end,vel=.31,duration=.041})
 return p
end
local function orchestra()
 local p=assert(sv.new({trackFirst=18,trackLast=31}))
 local nodes={
  gen("Silk",5,74,9,35),gen("Edge",0,22,11,45),
  fm("Canon",89,43,2,58,182),fm("Celesta",96,63,3,53,80),gen("Veil",1,24,30,61,111),
  gen("Flute",2,26,1,10,145),gen("Reed",0,58,1,14,119),
  {name="Rubber",type="Analog generator",ctls={Volume=real(81),Waveform=real(0),
    Filter=real(1),["F.exponential freq"]=real(0),["F.freq"]=real(760),["F.resonance"]=real(149),Osc2=real(993),
    ["Osc2 volume"]=real(13500),Release=real(11),Attack=real(1),Mode=real(0)}},
  gen("Sub",5,93,1,12),kick("Kick",174,2,30),kick("Wood",80,0,14),
  gen("Snare",3,58,0,8,131),gen("Hat",3,27,0,2,160),
  {name="Breath",type="Amplifier",ctls={Volume=real(161)}},
  {name="Prism",type="Echo",ctls={Delay=real(98),Feedback=real(71),Wet=real(49),Dry=real(233)}},
  {name="Halo",type="Reverb",ctls={Wet=real(34),Dry=real(229),Feedback=real(190),Damp=real(146)}},
  {name="Sky",type="Filter",ctls={Freq=real(9300),Resonance=real(53),Mode=real(0)}}}
 local routes={{"Breath","Prism"},{"Prism","Halo"},{"Halo","Sky"},{"Sky","Output"}}
 for i,n in ipairs(nodes) do
  if i<=13 then
   n.x,n.y=-566,(i-7)*57
   routes[#routes+1]={n.name,i<=2 and "Breath" or i<=4 and "Prism" or i<=7 and "Halo" or "Sky"}
  else n.x,n.y=(i-18)*112,({-309,-207,-115,0})[i-13] end
 end
 local duet=gen("Luna",0,60,8,32,128)
 duet.x,duet.y=-566,-400
 nodes[#nodes+1]=duet
 routes[#routes+1]={"Luna","Prism"}
 p:buildGraph({modules=nodes,routes=routes})
 -- Commit controller messages in offline mode before reading the two presets.
 local function commit() assert(sv.update(.001));assert(sv.render(48)) end
 commit()
 local list={"Sky","Halo","Prism"}
 local dry=Snap.capture(p,list)
 Units.setCtl(p,"Sky","Freq",2700,"hz")
 p:ctl("Halo","Wet",102,raw)
 p:ctl("Prism","Feedback",134,raw)
 p:ctl("Prism","Wet",108,raw)
 commit()
 local wet=Snap.capture(p,list)
 A.scenes={dry,wet}
 Snap.restore(p,dry)
 commit()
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
function A.tune(seed,level,skill,mode)
 local c=D.songs[level]
 A.seed,A.level,A.chart,A.mode=seed,level,c,mode
 A.base=c.bpm+(mode=="game" and (skill-2)*12 or 0)
 A.bpm,A.beat,A.index,A.frame,A.peak=A.base,0,0,0,0
 A.danger,A.space,A.boss,A.power,A.morph=false,false,false,false,nil
 A.layers,A.meters,A.log={true,true,true,true,true,true},{},{}
 A.motion,A.lastMotion={},-1
 A.scale=Music.newScale(c.root,c.mode)
 A.edo=Music.newEdoScale(A.scale.root+12,19)
 A.just=Music.newRatioScale(A.scale.root+12,{1,16/15,9/8,6/5,5/4,4/3,45/32,3/2,8/5,5/3,9/5,15/8})
 A.rows={}
 for i,degree in ipairs(c.grid) do A.rows[i]=A.scale:getNote(degree)+12 end
 A.duet,A.motif,A.gesture,A.ghostLine=nil,nil,nil,nil
 A.hzNow,A.target,A.pan,A.held,A.expression=nil,nil,nil,nil,nil
 A.prevB,A.prevV,A.lastVol,A.lastBar=nil,nil,nil,nil
 local r=R.newStream(D.seed(seed,level)):child("score")
 A.prog=r:pick(c.prog)
 A.glass=Rhythm.euclid(c.drift,16,r:int(0,5))
 A.bass=Rhythm.euclid(r:int(5,7),16,r:int(-1,1))
 A.hook=Rhythm.euclid(r:int(5,8),16,0)
 A.melody={}
 local walk=R.newWalk(r:child("melody"),{min=1,max=6,start=2})
 for i=1,16 do A.melody[i]=({0,2,4,6,7,9})[walk:next()] end
 A.melody[1],A.melody[16]=4,0
 A.r=r:child("phrasing")
 if not A.active then return end
 if A.source then A.source:stop() end
 if A.clock then A.clock:stop();A.music:close() end
 A.music=orchestra()
 A.clock=Clock.new(A.music,{bpm=A.bpm,lookahead=.023})
 A.clock:start()
 A.hat=Rhythm.newVoice(A.clock,{module="Hat",pattern=Rhythm.euclid(7,16,2),
  step="1/16",note=74,vel=.51,duration=.038,swing=c.swing,rng=r:child("hats"):toFunction(),
  onStep=function(_,pos,b,played) if played then
   A.meters[1]=max(.37,A.meters[1] or 0)
   A.log[#A.log+1]={t=b,track=14,module="Hat",pitch=74,vel=.51,d=.075}
  end end})
 A.hat:start("bar")
 A.scene(mode=="title" and .45 or .1,.08)
end
function A.layer(i)
 A.layers[i]=not A.layers[i]
 if A.active and i==1 then A.hat:setChance(A.layers[i] and 1 or 0) end
end
function A.tempo(bpm)
 if A.bpm~=bpm then
  A.bpm=bpm
  if A.active then A.clock:setBpm(bpm) end
 end
end
function A.mix(w)
 local danger,space,boss,power=w.hp<=2,w.space or false,w.boss~=nil,w.chain>=4
 local shift=danger~=A.danger or boss~=A.boss or space~=A.space or power~=A.power
 A.danger,A.space,A.boss,A.power=danger,space,boss,power
 if shift then
  A.scene(danger and 1 or space and .74 or boss and .38 or power and 0 or .18)
  if A.active then
   A.hat:setSteps(Rhythm.euclid(danger and 13 or space and 5 or power and 11 or 7,16,2))
   Units.rampCtl(A.music,"Rubber","F.freq",danger and 2600 or power and 1750 or 760,.38,"smooth","hz")
  end
 end
 if floor(A.beat/4)~=A.lastBar then
  A.lastBar=floor(A.beat/4)
  A.tempo(A.base+(danger and 10 or 0)+(boss and 8 or space and -4 or 0))
 end
end
-- Pitch is a true held voice. Steering bends the active tracks, it does
-- not restart an envelope or retrigger a sample at a new playback rate.
function A.frequency(h,mode)
 local i=D.clamp(floor(h+.5),1,5)
 if mode==4 then return Music.noteToFreq(A.rows[1]+(h-1)*(A.rows[5]-A.rows[1])/4) end
 local delta=A.rows[i]-A.rows[1]
 if mode==2 then
  return A.just:getFreq(delta+1)
 end
 if mode==3 then return A.edo:getFreq(1+floor(delta*19/12+.5)) end
 return Music.noteToFreq(A.rows[i])
end
function A.hand(x,h,mode,gate)
 local hz=A.frequency(h,mode)
 A.target=hz
 if not A.active then return end
 local p=A.music
 if gate and not A.held then
  A.hzNow=hz
  assert(p:noteFreq("Silk",hz,.79,15))
  assert(p:noteFreq("Edge",hz*2.003,.61,16))
  A.held=true
 elseif not gate and A.held then
  p:noteOff("Silk",nil,15);p:noteOff("Edge",nil,16);A.held=false
 end
 if not gate then return end
 if h~=A.prevB then
  A.prevB=h;A.attack=A.beat
 end
 local step=mode==4 and .54 or .41
 A.hzNow=A.hzNow*(hz/A.hzNow)^step
 local v=math.sin(A.beat*math.pi*5)*(.0016+.00065*x)
 local freq=A.hzNow*(1+v)
 A.sounding=freq
 assert(p:bend(15,freq,"Silk"));assert(p:bend(16,freq*2.003,"Edge"))
 local pan=floor(128+(x-3)*43+.5)
 if A.pan~=pan then
  A.pan=pan
  p:ctlRamp("Silk","Panning",pan,.046,"smooth",raw)
  p:ctlRamp("Edge","Panning",pan,.046,"smooth",raw)
  p:ctlRamp("Edge","Volume",floor(6+x*7),.051,"smooth",raw)
 end
 local db=(A.mode=="lab" and -1 or -3)-min(A.mode=="lab" and 3 or 9,(A.beat-A.attack)*5)+(A.opts.lead-7)*2
 if A.opts.lead==0 then db=-60 end
 db=floor(db*2)/2
 if A.expression~=db then
  A.expression=db;Units.rampCtl(p,"Breath","Volume",db,.045,"smooth","db")
 end
end
function A.loopHand(x,h,mode,gate)
 if not A.active then return end
 local p=A.music
 if not gate then
  if A.duet then p:noteOff("Luna",nil,17);A.duet=nil end
  return
 end
 local hz=A.frequency(h,mode)*.5
 if not A.duet then
  assert(p:noteFreq("Luna",hz,.80,17))
  A.duet=hz
 end
 A.duet=A.duet*(hz/A.duet)^.38
 assert(p:bend(17,A.duet,"Luna"))
 A.reversePan=floor(128-(x-3)*42+.5)
 p:ctl("Luna","Panning",A.reversePan,raw)
end
-- A separate high resolution gesture log preserves the actual gliding
-- oscillator, panning and breath for the MIDI version of the performance.
local function trace()
 local index=floor(A.beat*24)
 if index==A.lastMotion then return end
 A.lastMotion=index
 local function voice(hz,pan,db)
  return {note=sv.freqToNote(hz)+11,pan=min(127,floor(pan/2+.5)),expression=min(127,floor(127*10^(db/20)+.5))}
 end
 A.motion[index%960]={index=index,Silk=A.held and voice(A.sounding,A.pan,A.expression),
  Luna=A.duet and voice(A.duet,A.reversePan,0)}
end
local function mark(t,tr,m,n,v,d)
 A.log[#A.log+1]={t=t,track=tr,module=m,pitch=n,vel=v,d=d}
end
-- A gold centre writes the last four pitches into the running sequence.
-- The reed then plays a pendulum figure built out of those notes.
function A.sfx(name,k,tape)
 if name=="center" and tape then
  A.motif={}
  for i=1,4 do A.motif[i]=tape[i] and tape[i].h or k end
 end
 if not A.active then return end
 if name=="answer" then
  if not A.layers[6] then return end
  local n=A.rows[k]+(A.power and 12 or 0)
  local v=A.power and .61 or .38
  local tr=12+floor(A.beat+.1)%2
  A.music:note("Canon",n,v,tr,18/A.bpm)
  A.meters[6]=v
  mark(floor(A.beat+.1),tr,"Canon",n,v,.30)
  return
 end
 if name=="damage" then A.music:ctlPulse("Veil","Volume",4,.02,.63,"out",raw) end
 A.fx:trigger(name,k and A.rows[k] or A.scale.root+7)
end
local function score(step)
 local i,bar=step%16,floor(step/16)
 local c,s,l=A.chart,A.scale,A.layers
 local t=step/4+(i%2==1 and c.swing/12 or 0)
 local chord=A.prog[bar%8+1]
 local function key(d) return s:getNote(chord+d) end
 local function note(tr,m,n,v,d,g)
  if not l[g] then return end
  A.clock:at(t,{module=m,note=n,track=tr,vel=v,duration=d*60/A.bpm})
  A.meters[g]=max(A.meters[g] or 0,v)
  mark(t,tr,m,n,v,d)
 end
 local fill=A.r:float()
 if i==0 then
  if bar%8==1 then
   local keep={}
   for _,m in ipairs(A.log) do if m.t>=t-40 then keep[#keep+1]=m end end
   A.log=keep
  end
 end
 -- Render gestures into 16th-note tracker phrases. Extend a held note
 -- instead of adding a fresh attack each step. WAV retains the true bends.
 local function gesture(k,tr,m,hz)
  if not hz then A[k]=nil;return end
  local p=floor(sv.freqToNote(hz)+.5)
  local t0=step/4
  local last=A[k]
  if last and last.pitch==p and i~=0 then last.d=t0-last.t+.245
  else
   mark(t0,tr,m,p,.68,.245)
   A[k]=A.log[#A.log]
  end
 end
 gesture("gesture",15,"Silk",A.held and A.target)
 gesture("ghostLine",17,"Luna",A.duet)
 local drums=not A.space or bar%4>0
 local kick=false
 for _,j in ipairs(c.kicks) do if j==i then kick=true end end
 if i==0 or (drums and kick) or (A.boss and i%4==0) then
  note(0,"Kick",34,i==0 and .92 or .72,.26,1)
 end
 if (drums and (i==4 or i==12)) or (i==15 and bar%4==3) then
  note(1,"Snare",58,i==15 and .35 or .68,.12,1)
  note(2,"Wood",49,i==15 and .31 or .65,.16,1)
 end
 if (A.danger or A.boss) and (i==2 or i==10 or (i>=13 and fill<.55)) then note(2,"Wood",40,.51,.11,1) end
 if i==0 or i==8 or (A.bass[i+1] and not A.space) then
  local n=key((i==6 or i==14) and 4 or i==11 and 7 or 0)
  while n>42 do n=n-12 end
  note(3,"Rubber",n,i%4==0 and .91 or .71,i%4==0 and .48 or .21,2)
  if i==0 or i==8 then note(4,"Sub",n>32 and n-12 or n,.76,A.space and 1.45 or .75,2) end
 end
 if i==0 then
  for j=0,2 do
   local n=key(j*2);if n<44 then n=n+12 end
   note(5+j,"Veil",n,A.space and .66 or .47,3.76,3)
  end
 end
 local pos=bar%8<4 and i+1 or 16-i
 if (A.glass[i+1] or i==0) and (bar%4~=3 or i<11) then
  local off=A.melody[pos]+(bar%4==2 and 7 or 0)
  note(8+i%2,"Celesta",key(off+7),i==0 and .63 or .48,.28,4)
 end
 if (A.hook[i+1] or i==0) and (bar%4~=1 or A.power) then
  local n=key(7+(i==0 and 0 or A.melody[(pos+5)%16+1]))
  note(10,"Flute",n,A.held and .46 or .78,i==0 and .66 or .22,5)
 end
 if i%2==1 and (A.power or A.space or A.mode~="game" or A.motif or fill<.24) then
  local n=key(7+({0,4,7,9,11,9,7,4})[floor(i/2)+1])
  if A.motif then
   local idx=({1,2,3,4,4,3,2,1})[floor(i/2)+1]
   n=A.rows[A.motif[idx]]+(i>=8 and 12 or 0)
  end
  note(11,"Reed",n,A.motif and .58 or .43,.18,5)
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
    local stem=os.date("Phasewing-%Y%m%d-%H%M%S").."-"..A.seed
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
 local motion={}
 for j=0,767 do
  local index=from*24+j%((stop-from)*24)
  local row=A.motion[index%960]
  if row and row.index==index then motion[j]=row end
 end
 local ok,r=pcall(require("pressing").write,A,out,motion)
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
 A.frame=A.frame+1
 sim(A.beat)
 trace()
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
 for i=1,6 do A.meters[i]=(A.meters[i] or 0)*.935 end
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
   -- Keep flying with the internal renderer if the OS loses its device.
   s:stop();A.noDevice=true;A.source=nil
  end
 else
  A.left=(A.left or 0)+math.min(dt,.15)
  while A.left>=.01 do A.left=A.left-.01;A.block(sim) end
 end
end
function A.shutdown()
 if A.file then A.stopTape() end
 if A.source then A.source:stop();A.source=nil end
 if A.clock then A.clock:stop();A.clock=nil end
 if sv.isInitialized() then sv.deinit() end
 A.active=false
end
return A

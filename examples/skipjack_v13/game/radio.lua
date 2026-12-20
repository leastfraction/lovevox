-- Pirate Radio, ported to lovevox v1.3 (P2). Two SunVox projects (fx, music), one sample clock.
-- D0 sunvox.output streams the offline render into a LÖVE QueueableSource (limiter, tap for the tape and meters);
-- D0b clock:everyAhead drives the 16th-note score; D1 a macro moves the dive filter (Depth.Freq);
-- D2 cues play the sound effects; D3 buses carry fx and music with underwater / menu ducking;
-- D4 audio_pack.lua holds both graphs, the buses, the macro, the elements and the cues.
-- The public API (A.init, A.tune, A.mix, A.sfx, A.block, A.pump, A.audibleBeat, A.record, A.export, ...) is unchanged.
local sv=require("sunvox")
local Clock=require("sunvox.clock")
local Music=require("sunvox.music")
local Rhythm=require("sunvox.rhythm")
local R=require("sunvox.rng")
local Output=require("sunvox.output")
local Macros=require("sunvox.macros")
local Cues=require("sunvox.cues")
local Buses=require("sunvox.buses")
local Pack=require("sunvox.pack")
local ffi=require("ffi")
local D=require("charts")
local math,abs=math,math.abs
local score
local duckHeld={}
local A={hz=48000,n=480,beat=0,meters={},scope={},peak=0}
A.blocks=0

local function libPath()
    local plat=sv.platform()
    if not plat then return nil end
    local rel="libs/"..plat.rel
    local base=love.filesystem.getSourceBaseDirectory() or ""
    for _,pth in ipairs({base.."/../../"..rel,base.."/../../../"..rel,base.."/../"..rel,base.."/"..rel,rel}) do
        local f=io.open(pth,"rb")
        if f then f:close();return pth end
    end
end

-- D4: read audio_pack.lua (sandboxed), validate and apply each half.
local function loadPack()
    local data,issues=Pack.loadFile("audio_pack.lua")
    if not data then data,issues=Pack.loadFile("game/audio_pack.lua") end
    if not data then data,issues=Pack.loadFile("examples/skipjack_v13/game/audio_pack.lua") end
    if not data then error("audio_pack.lua: "..Pack.formatIssues(issues or {})) end
    local fx,fi=Pack.fromTable(data.fx,{apply=false})
    local music,mi=Pack.fromTable(data.music,{apply=false})
    if not fx then error("audio_pack.lua fx: "..Pack.formatIssues(fi)) end
    if not music then error("audio_pack.lua music: "..Pack.formatIssues(mi)) end
    return fx:getData(),music:getData(),fx,music
end

local function buildFx(fxData)
    local p=assert(sv.new({trackFirst=0,trackLast=31}))
    p:buildGraph(fxData.graph)
    return p
end
local function buildMusic(musicData)
    local p=assert(sv.new())
    p:buildGraph(musicData.graph)
    return p
end

local function wireAudio(fxData,musicData)
    A.fxBuses=Buses.new{proj=A.fx}
    A.fxBuses:loadData{buses=fxData.buses}
    A.musicBuses=Buses.new{proj=A.music}
    A.musicBuses:loadData{buses=musicData.buses}
    -- underwater and menu screens duck the music a little (logical ducks pulsed from A.mix)
    A.sceneDuck=A.musicBuses:defineDuck{source="music",targets={"music"},amount=-3,attack=0.15,hold=0,release=0.3}
    A.macros=Macros.new{}
    A.macros:add("depth",musicData.macros.depth)
    A.macros:map("depth",{proj=A.music,module="Depth",ctl="Freq",unit="real",from=0,to=32768})
    A.cues=Cues.new{proj=A.fx,seed=7,log=16}
    A.cues:loadData{elements=fxData.elements,cues=fxData.cues}
end

A.diag = A.diag or {}
local function noteDiag(tag, ok, err)
    if ok == nil and err ~= nil then
        local msg = tag .. ": " .. tostring(err)
        table.insert(A.diag, 1, msg)
        A.diag[17] = nil
        A.error = msg
    end
end

-- advance the score clock, cues, macros, buses and ramps by one block (called before sunvox.render).
local function stepBlock(dt)
    dt=dt or (A.n/A.hz)
    if A.clock then
        local ok, err = A.clock:update(dt)
        noteDiag("clock", ok, err)
        A.beat=A.clock:getBeat()
    end
    if A.cues then noteDiag("cues", A.cues:update(dt)) end
    if A.macros then noteDiag("macros", A.macros:update(dt)) end
    if A.fxBuses then noteDiag("fxBuses", A.fxBuses:update(dt)) end
    if A.musicBuses then noteDiag("musicBuses", A.musicBuses:update(dt)) end
    noteDiag("sunvox", sv.update(dt))
    A.blocks=A.blocks+1
end

local function meter(samples,frames)
    local ptr=samples
    local peak=0
    for i=0,frames*2-1 do
        local z=abs(ptr[i])/32768
        if z>peak then peak=z end
    end
    A.peak=math.max(peak,A.peak*.94)
    for i=1,6 do A.meters[i]=(A.meters[i] or 0)*.93 end
    for i=1,120 do A.scope[i]=ptr[(i-1)*8]/32768 end
    if A.file then
        if A.file:write(ffi.string(ptr,frames*4)) then
            A.bytes=A.bytes+frames*4
            if A.bytes>=A.hz*4*1800 then A.stopTape() end
        else
            A.stopTape()
            A.msg="TAPE FULL   /   RECORDING STOPPED"
        end
    end
end

local function init(opts,headless)
    A.libpath=libPath()
    A.opts=opts
    A.headless=headless and true or false
    local fxData,musicData=loadPack()
    A.fxData,A.musicData=fxData,musicData
    if not sv.isInitialized() then assert(sv.init({offline=true,freq=A.hz,libpath=A.libpath})) end
    if not A.headless then
        -- D0 output uses the offline engine started above
        local o,err=Output.new{sampleRate=A.hz,block=A.n,buffers=7,gain=1.34*24576/32768,limiter=true}
        if not o then
            -- no LÖVE audio (or a real-time engine already running): fall back to manual offline blocks
            A.headless=true
            A.outputError=err
        else
            A.out=o
        end
    end
    if A.headless then
        if not sv.isInitialized() then assert(sv.init({offline=true,freq=A.hz,libpath=A.libpath})) end
    end
    sv.setAudioSlice(48)
    A.fx,A.music=buildFx(fxData),buildMusic(musicData)
    wireAudio(fxData,musicData)
    if love.sound and love.sound.newSoundData then
        A.data=love.sound.newSoundData(A.n,A.hz,16,2)
        A.ptr=ffi.cast("int16_t*",A.data:getFFIPointer())
    else
        -- no love.sound (e.g. embedded in the lovevox test suite): a plain buffer stands in for the block
        A.ptr=ffi.new("int16_t[?]",A.n*2)
        A.data={getFFIPointer=function() return A.ptr end}
    end
    A.active=true
    if A.out then
        A.source=A.out:getSource()
        A.out:onBlock(function(dt) stepBlock(dt) end)
        A.out:tap(function(samples,frames) meter(samples,frames) end)
    end
end
function A.disable(msg)
    A.error=tostring(msg)
    print("Radio offline",A.error)
    A.shutdown()
end
function A.init(opts,headless)
    A.opts=opts
    local ok,err=pcall(init,opts,headless)
    if not ok then A.disable(err) end
end

-- A station chooses its own harmony, tresillo variation and eight-bar
-- question / answer figure. The two halves share a contour.
local changes={
    {{1,4,6,5,1,4,7,5},{1,7,4,4,1,3,4,7}},
    {{1,6,3,7,1,6,4,5},{1,4,7,3,6,4,5,5}},
    {{1,7,4,1,6,4,7,1},{1,5,6,4,1,3,7,4}},
    {{1,2,6,7,1,2,4,2},{1,4,2,1,7,6,4,2}},
    {{1,6,4,5,1,4,2,5},{1,4,5,1,6,2,5,5}}
}
function A.tune(fm,level)
    local ch=D.charts[level]
    A.fm,A.chart,A.level,A.bpm=fm,ch,level,ch.bpm
    A.beat,A.index,A.layers,A.meters=0,0,{true,true,true,true,true,true},{}
    A.under,A.danger,A.boss,A.soft=false,false,false,false
    A.scale=Music.newScale(ch.root,ch.mode)
    local r=R.newStream(D.seed(fm,level)):child("broadcast")
    A.degrees=r:pick(changes[level])
    A.rhythm=Rhythm.euclid(r:int(5,7),16,r:int(0,5))
    A.bell=Rhythm.euclid(5,16,r:int(1,5))
    A.bass=Rhythm.euclid(5,16,r:int(-1,1))
    A.melody={}
    local walk=R.newWalk(r:child("contour"),{min=1,max=5,start=2})
    for i=1,16 do A.melody[i]=({0,2,4,6,7})[walk:next()] end
    A.melody[1],A.melody[16]=4,0
    A.r=r:child("grace notes")
    if not A.active then return end
    if A.clock then
        assert(A.clock:stop())
        assert(A.music:close())
        A.music=buildMusic(A.musicData)
        -- the music project is new: rebind its bus and macro
        A.musicBuses=Buses.new{proj=A.music}
        A.musicBuses:loadData{buses=A.musicData.buses}
        A.sceneDuck=A.musicBuses:defineDuck{source="music",targets={"music"},amount=-3,attack=0.15,hold=0,release=0.3}
        duckHeld.handle,duckHeld.amount=nil,nil
        A.macros=Macros.new{}
        A.macros:add("depth",A.musicData.macros.depth)
        A.macros:map("depth",{proj=A.music,module="Depth",ctl="Freq",unit="real",from=0,to=32768})
    end
    A.lastVol=nil
    A.depthTarget=nil
    A.clock=Clock.new(A.music,{bpm=ch.bpm,lookahead=.034})
    -- D0b: everyAhead fires one lookahead early, so each 16th's notes are stamped on their own beat
    A.clock:everyAhead(0.25,function(step,_,beat)
        score(step-1,nil,beat)
    end)
    A.clock:start()
end


function A.mix(layers,under,danger,boss,soft)
    A.layers=layers
    local tempo=A.chart.bpm+(danger and 16 or 0)+(boss and 8 or 0)
    if tempo~=A.bpm then
        A.bpm=tempo
        if A.active then A.clock:setBpm(tempo) end
    end
    if A.active then
        local target=soft and 630 or under and 1330 or 8060
        if A.depthTarget~=target then
            -- D1: the dive filter moves through a macro, ramped over 0.22 s
            A.macros:set("depth",target,0.22,"smooth")
            A.depthTarget=target
        end
        -- D3: underwater and menu screens duck the music bus (menu deeper)
        local want=(soft or under) and (soft and -5 or -3) or nil
        if want~=duckHeld.amount then
            if duckHeld.handle then duckHeld.handle:release();duckHeld.handle=nil end
            if want then duckHeld.handle=A.musicBuses:duck("music","music",{amount=want}) end
            duckHeld.amount=want
        end
        local v=A.opts.music*(soft and .042 or .081)
        if A.lastVol~=v then A.music:volume(v);A.lastVol=v end
        if A.lastFX~=A.opts.effects then A.fx:volume(A.opts.effects*.085); A.lastFX=A.opts.effects end
    end
    A.under,A.danger,A.boss,A.soft=under,danger,boss,soft
end

score=function(step,events,beatAt)
    local l,c,scale=A.layers,A.clock,A.scale
    local i,bar=step%16,math.floor(step/16)
    local chord=A.degrees[bar%8+1]
    local t=beatAt or (step/4+((i%2==1) and .025 or 0))
    if beatAt then t=beatAt+((i%2==1) and .025 or 0) end
    local beat=60/A.bpm
    local function note(tr,module,n,v,d,voice)
        if events then
            events[#events+1]={track=tr,module=module,pitch=n,vel=v,t=step/4+((i%2==1) and .025 or 0),d=d}
            return
        end
        c:at(t,{module=module,note=n,track=tr,vel=v,duration=d*beat})
        if voice then A.meters[voice]=math.max(A.meters[voice] or 0,v) end
    end
    local function key(delta)
        return scale:getNote(chord+delta)
    end
    -- Carrier: a soft sine with a changing fifth, and the ship's pulse.
    if i==0 or i==8 then note(0,"Pilot",key(i==0 and 0 or 4),.51,1.45) end
    if i==0 or i==8 or (i==10 and bar%2==1) or ((A.boss or A.danger) and i%4==0) then
        note(1,"Kick",35,i==0 and .87 or .68,.25)
    end
    if i%4==2 or (A.danger and i%2==1) then note(2,"Dust",79,.48,.06) end
    if A.danger and (i==1 or i==9) then note(3,"Rim",32,.83,.24) end
    if l[1] and (i==0 or A.bass[i+1] or i==8) then
        local k= (i==6 or i==14) and 4 or (i==11 and 7 or 0)
        local n=key(k)
        if n>37 then n=n-12 end
        note(4,"Bass",n,i%4==0 and .91 or .71,i%4==0 and .42 or .21,1)
    end
    if l[2] and A.bell[i+1] and (bar%4~=3 or i<10) then
        local octave=bar%4==2 and 7 or 0
        note(5+i%2,"Bells",key(7+octave+({0,2,4,6})[(math.floor(i/3)+bar)%4+1]),.50,.25,2)
    end
    if l[3] and (A.rhythm[i+1] or i==0) and (bar%4~=3 or i<9) then
        local pos=(i+bar%2*5)%16+1
        local off=(bar%8<4 and A.melody[pos] or A.melody[17-pos])
        if bar%4==3 and i==0 then off=0 end
        note(7,"Lead",key(7+off),i%4==0 and .87 or .66,i==0 and .63 or .25,3)
    end
    if l[4] and (i==4 or i==12 or (i==15 and bar%4==3)) then
        note(8,"Snare",58,i==15 and .4 or .76,.10,4)
        note(9,"Rim",48,.7,.13)
    end
    if l[5] and i==0 then
        for j=1,3 do
            local n=key((j-1)*2)
            if n<42 then n=n+12 end
            note(9+j,"Pad",n,.48,3.43,5)
        end
    end
    local grace=A.r:float()
    if l[6] and (i%2==1 or grace<.28) then
        local seq={0,4,7,9,11,9,7,4}
        note(13,"Ripple",key(7+seq[1+math.floor(i/2)]),.41,.17,6)
    end
end

function A.export()
    if not A.active then A.msg="RADIO OFFLINE"; return end
    local state=A.r:getState()
    A.r:reset()
    local notes={}
    for i=0,127 do score(i,notes) end
    A.r:setState(state)
    local ok,result=pcall(require("pressing").write,A,notes)
    if ok then
        A.msg="SUNVOX + MIDI SAVED   /   F9 OPEN FOLDER"
        return result
    end
    print("Export failed",result)
    A.msg="SCORE EXPORT FAILED"
end

-- D2: sound effects are cues. Phrases are built as cue steps with at = delays.
local function phraseCue(notes,v,s,m)
    local steps={}
    for i,n in ipairs(notes) do
        steps[#steps+1]={element=m=="Call" and "call" or m=="Pulse" and "pulse_boss" or "glass",note=n,vel=v,duration=s*1.55,at=(i-1)*s}
    end
    return steps
end
local dyn=0
local function firePhrase(notes,v,s,m)
    dyn=dyn%8+1
    local name="_phrase"..dyn
    A.cues:defineCue(name,phraseCue(notes,v,s,m))
    A.cues:fire(name)
end

function A.sfx(name,k)
    if not A.active then return end
    local c=A.cues
    local root=A.scale and A.scale.root or 39
    if name=="gun" then c:fire("gun")
    elseif name=="enemy" then c:fire("enemy")
    elseif name=="tap" then c:fire("tap")
    elseif name=="drop" then c:fire(k<0 and "drop_down" or "drop_up")
    elseif name=="boom" or name=="pop" then c:fire(name)
    elseif name=="damage" then c:fire("damage")
    elseif name=="rise" or name=="dive" then
        c:fire("surf")
        firePhrase(name=="rise" and {root+7,root+12} or {root+12,root+7},.37,.054,"Call")
    elseif name=="downbeat" then firePhrase({root+12,root+19,root+24},.39,.055)
    elseif name=="wave" then c:fire("wave",{note=root+19})
    elseif name=="launch" then
        c:fire("launch_surf");firePhrase({root,root+7,root+12,root+19},.5,.074,"Call")
    elseif name=="home" then firePhrase({root+19,root+12},.51,.09)
    elseif name=="dock" then firePhrase({root+7,root+12},.42,.14)
    elseif name=="tune" then
        local n=A.scale:getNote(k+7)
        firePhrase({n,n+7,n+12},.63,.086)
        A.music:ctlPulse("Space","Wet",110,.06,.58,"out",{scaled=0})
    elseif name=="disc" then firePhrase({root+19,root+24,root+31},.51,.063)
    elseif name=="boss" then firePhrase({root,root-1,root-5},.64,.19,"Pulse")
    elseif name=="sink" then firePhrase({root+12,root+7,root+3,root,root-5,root-12},.65,.18,"Call")
    elseif name=="clear" then firePhrase({root,root+7,root+12,root+15,root+19,root+24},.61,.135)
    elseif name=="menu" then c:fire("menu",{note=root+19})
    elseif name=="go" then firePhrase({root+12,root+19},.46,.081)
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
    if not A.active then A.msg="RADIO OFFLINE"; return end
    local stem=os.date("Skipjack-%Y%m%d-%H%M%S").."-"..A.fm
    local path=stem..".wav"
    local i=1
    while love.filesystem.getInfo(path) do i=i+1;path=stem.."-"..i..".wav" end
    local f=love.filesystem.newFile(path)
    if not f:open("w") or not f:write(header(0)) then A.msg="TAPE WRITE FAILED";return end
    A.file,A.path,A.bytes=f,path,0
    A.msg="RECORDING   /   F8 STOP"
end

-- Render one block by hand (headless checks, the reel capture). Returns the SoundData.
function A.block()
    stepBlock(A.n/A.hz)
    local raw=assert(sv.render(A.n))
    local ptr=A.ptr
    for i=0,A.n*2-1 do
        local v=raw[i]*1.34
        local z=abs(v)
        if z>.77 then
            local a=z-.77
            v=(v>0 and 1 or -1)*(.77+.225*a/(a+.225))
        end
        ptr[i]=v*24576
    end
    meter(ptr,A.n)
    return A.data
end
function A.audibleBeat()
    if not A.active then return nil end
    local latency=0
    if A.out then latency=A.out:getLatency()
    elseif A.source then latency=(7-A.source:getFreeBufferCount())*.01 end
    return A.beat-latency*A.bpm/60
end
function A.pump()
    if A.active and A.out then
        noteDiag("output", A.out:update())
    elseif A.active and A.source then
        local s=A.source
        for i=1,s:getFreeBufferCount() do
            if not s:queue(A.block()) then break end
        end
        if not s:isPlaying() then s:play() end
    end
end
function A.shutdown()
    if A.file then A.stopTape() end
    if A.out then A.out:close();A.out=nil end
    A.source=nil
    if A.clock then A.clock:stop();A.clock=nil end
    if sv.isInitialized() then sv.deinit() end
    A.active=false
end

-- for the debug overlay and tests
function A.debugObjects()
    return {fx=A.fx,music=A.music,clock=A.clock,output=A.out,cues=A.cues,macros=A.macros,
        buses=A.musicBuses,fxBuses=A.fxBuses}
end
return A

-- Pirate Radio. Two SunVox projects, one sample clock. The QueueableSource
-- only delivers PCM to the speakers. Every sound originates in lovevox.
local sv=require("sunvox")
local Clock=require("sunvox.clock")
local Music=require("sunvox.music")
local Rhythm=require("sunvox.rhythm")
local R=require("sunvox.rng")
local ffi=require("ffi")
local D=require("charts")
local math,abs=math,math.abs
local A={hz=48000,n=480,beat=0,meters={},scope={},peak=0}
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
local function fxBus()
    local p=assert(sv.new({trackFirst=0,trackLast=31}))
    local nodes={gen("Sparks",3,84,0,6),gen("Surf",3,91,1,31),
        gen("Pulse",2,42,0,4),gen("Call",0,103,1,22),fm("Glass",116,61,3,44,128),
        kick("Thump",155,0,44),kick("Ray",69,2,10),
        {name="Sand",type="Filter",ctls={Freq=real(1810),Resonance=real(173)}},
        {name="Cave",type="Reverb",ctls={Wet=real(29),Dry=real(230),Damp=real(144)}}}
    local routes={{"Surf","Sand"},{"Sand","Output"},{"Cave","Output"},{"Glass","Cave"},{"Call","Cave"}}
    for _,n in ipairs({"Sparks","Pulse","Thump","Ray"}) do table.insert(routes,{n,"Output"}) end
    p:buildGraph({modules=nodes,routes=routes})
    return p
end
local function musicBus()
    local p=assert(sv.new())
    local nodes={gen("Bass",0,124,1,8),gen("Lead",2,33,1,9,138),
        gen("Pad",1,25,26,51,110),gen("Ripple",0,74,0,11,83),
        gen("Pilot",5,81,9,64),gen("Dust",3,23,0,2,156),
        gen("Snare",3,56,0,9,124),fm("Bells",92,51,3,43,165),
        kick("Kick",166,2,29),kick("Rim",62,0,12),
        {name="Foam",type="Echo",ctls={Delay=real(111),Feedback=real(80),Wet=real(62),Dry=real(238)}},
        {name="Space",type="Reverb",ctls={Wet=real(36),Dry=real(230),Damp=real(166),Feedback=real(199)}},
        {name="Depth",type="Filter",ctls={Freq=real(8060),Resonance=real(75)}}}
    local routes={{"Foam","Space"},{"Space","Depth"},{"Depth","Output"}}
    for _,n in ipairs({"Bass","Kick","Rim","Dust","Snare"}) do table.insert(routes,{n,"Depth"}) end
    for _,n in ipairs({"Pad","Pilot"}) do table.insert(routes,{n,"Space"}) end
    for _,n in ipairs({"Lead","Ripple","Bells"}) do table.insert(routes,{n,"Foam"}) end
    local coords={Bass={-435,134},Lead={-435,-205},Pad={-435,3},Ripple={-435,-125},
        Pilot={-435,69},Dust={-435,195},Snare={-435,255},Bells={-435,-63},
        Kick={-435,315},Rim={-435,375},Foam={-330,-133},Space={-225,-28},Depth={-110,0}}
    for _,node in ipairs(nodes) do node.x,node.y=unpack(coords[node.name]) end
    p:buildGraph({modules=nodes,routes=routes})
    return p
end
local function init(opts,headless)
    assert(sv.init({offline=true,freq=A.hz}))
    sv.setAudioSlice(48)
    A.opts,A.fx,A.music=opts,fxBus(),musicBus()
    A.data=love.sound.newSoundData(A.n,A.hz,16,2)
    A.ptr=ffi.cast("int16_t*",A.data:getFFIPointer())
    A.active=true
    if not headless then A.source=love.audio.newQueueableSource(A.hz,16,2,7) end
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
        A.music=musicBus()
    end
    A.lastVol=nil
    A.clock=Clock.new(A.music,{bpm=ch.bpm,lookahead=.034})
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
        if A.under~=under or A.soft~=soft then
            A.music:ctlRamp("Depth","Freq",soft and 630 or under and 1330 or 8060,.22,"smooth",{scaled=0})
        end
        local v=A.opts.music*(soft and .042 or .081)
        if A.lastVol~=v then A.music:volume(v);A.lastVol=v end
        if A.lastFX~=A.opts.effects then A.fx:volume(A.opts.effects*.085); A.lastFX=A.opts.effects end
    end
    A.under,A.danger,A.boss,A.soft=under,danger,boss,soft
end
local function score(step,events)
    local l,c,scale=A.layers,A.clock,A.scale
    local i,bar=step%16,math.floor(step/16)
    local chord=A.degrees[bar%8+1]
    local t=step/4+((i%2==1) and .025 or 0)
    local beat=60/A.bpm
    local function note(tr,module,n,v,d,voice)
        if events then
            events[#events+1]={track=tr,module=module,pitch=n,vel=v,t=t,d=d}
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

function A.sfx(name,k)
    if not A.active then return end
    local p=A.fx
    local function hit(m,n,v,d) p:note(m,n,v,nil,d) end
    local function phrase(notes,v,s,m)
        for i,n in ipairs(notes) do
            p:after((i-1)*s,function() hit(m or "Glass",n,v,s*1.55) end)
        end
    end
    local root=A.scale and A.scale.root or 39
    if name=="gun" then hit("Ray",59,.34,.057);hit("Sparks",63,.21,.017)
    elseif name=="enemy" then hit("Pulse",44,.28,.07)
    elseif name=="tap" then hit("Sparks",77,.29,.034);hit("Ray",45,.22,.035)
    elseif name=="drop" then phrase(k<0 and {54,47,42} or {42,47,54},.43,.057,"Call")
    elseif name=="boom" or name=="pop" then
        local v=name=="boom" and .94 or .53
        hit("Thump",32,v,.23);hit("Surf",38,v,.12);hit("Sparks",49,v*.57,.044)
        p:ctlPulse("Sand","Freq",3600,0,.37,"out",{scaled=0})
    elseif name=="damage" then hit("Pulse",34,.76,.12); hit("Surf",45,.73,.14);hit("Thump",47,.75,.13)
    elseif name=="rise" or name=="dive" then
        hit("Surf",48,.5,.085)
        phrase(name=="rise" and {root+7,root+12} or {root+12,root+7},.37,.054,"Call")
    elseif name=="downbeat" then phrase({root+12,root+19,root+24},.39,.055)
    elseif name=="wave" then hit("Glass",root+19,.45,.18)
    elseif name=="launch" then hit("Surf",48,.52,.23);phrase({root,root+7,root+12,root+19},.5,.074,"Call")
    elseif name=="home" then phrase({root+19,root+12},.51,.09)
    elseif name=="dock" then phrase({root+7,root+12},.42,.14)
    elseif name=="tune" then
        local n=A.scale:getNote(k+7)
        phrase({n,n+7,n+12},.63,.086)
        A.music:ctlPulse("Space","Wet",110,.06,.58,"out",{scaled=0})
    elseif name=="disc" then phrase({root+19,root+24,root+31},.51,.063)
    elseif name=="boss" then phrase({root,root-1,root-5},.64,.19,"Pulse")
    elseif name=="sink" then phrase({root+12,root+7,root+3,root,root-5,root-12},.65,.18,"Call")
    elseif name=="clear" then phrase({root,root+7,root+12,root+15,root+19,root+24},.61,.135)
    elseif name=="menu" then hit("Call",root+19,.33,.041)
    elseif name=="go" then phrase({root+12,root+19},.46,.081)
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
function A.block()
    local c=A.clock
    local dt=A.n/A.hz
    while A.index/4<=c:getBeat()+.15 do
        score(A.index)
        A.index=A.index+1
    end
    assert(c:update(dt))
    A.beat=c:getBeat()
    assert(sv.update(dt))
    local raw=assert(sv.render(A.n))
    local ptr=A.ptr
    local peak=0
    for i=0,A.n*2-1 do
        local v=raw[i]*1.34
        local z=abs(v)
        if z>.77 then
            local a=z-.77
            v=(v>0 and 1 or -1)*(.77+.225*a/(a+.225))
        end
        ptr[i]=v*24576  -- headroom for intersample peaks
        peak=math.max(peak,abs(v))
    end
    A.peak=math.max(peak,A.peak*.94)
    for i=1,6 do A.meters[i]=(A.meters[i] or 0)*.93 end
    for i=1,120 do A.scope[i]=ptr[(i-1)*8]/32768 end
    if A.file then
        if A.file:write(ffi.string(ptr,A.n*4)) then
            A.bytes=A.bytes+A.n*4
            if A.bytes>=A.hz*4*1800 then A.stopTape() end
        else
            A.stopTape()
            A.msg="TAPE FULL   /   RECORDING STOPPED"
        end
    end
    return A.data
end
function A.audibleBeat()
    if not A.active then return nil end
    local latency=A.source and (7-A.source:getFreeBufferCount())*.01 or 0
    return A.beat-latency*A.bpm/60
end
function A.pump()
    if A.active and A.source then
        local s=A.source
        for i=1,s:getFreeBufferCount() do
            if not s:queue(A.block()) then break end
        end
        if not s:isPlaying() then s:play() end
    end
end
function A.shutdown()
    if A.file then A.stopTape() end
    if A.source then A.source:stop(); A.source=nil end
    if A.clock then A.clock:stop();A.clock=nil end
    if sv.isInitialized() then sv.deinit() end
    A.active=false
end
return A

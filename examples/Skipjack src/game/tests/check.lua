local D=require("charts")
local P=require("pixel")
local A=require("radio")
local F=require("flight")
local pilot=require("autopilot")
local Profile=require("profile")
local fmt=string.format
local T={}
local function snap(g,name)
    g:draw()
    P.data:encode("png",name..".png")
end
local function test(g)
    print(love.filesystem.getSaveDirectory())
    assert(A.active,A.error)
    local function press(keys) for key in keys:gmatch("%S+") do g:key(key) end end
    local function tick(n)
        for _=1,n do g:tick(.02,{v=0,dir=0});A.block();A.block() end
    end
    tick(72);snap(g,"title")
    press("down return");snap(g,"guide");press("right");snap(g,"guide2");press("right");snap(g,"guide3")
    press("escape down return right up 1 x z")
    tick(60);snap(g,"desk")
    assert(g.mode=="mix" and not g.channels[1] and g.hurt and g.deck==5 and A.under)
    local sv=require("sunvox")
    local export=assert(A.export())
    local project=assert(sv.load(export..".sunvox"))
    assert(project:lengthLines()==256)
    local actual=project:lengthSeconds()
    print("Tracker duration",actual,"expected",60*32/A.bpm)
    assert(math.abs(actual-60*32/A.bpm)<.1)
    assert(project:playFromBeginning())
    tick(25)
    print("Tracker playback",project:name(),project:signalLevel(0),project:bpm(),project:tpl())
    assert(project:signalLevel(0)>0 and project:bpm()==A.bpm and project:tpl()==3)
    assert(project:close())
    assert(love.filesystem.read(export..".mid",4)=="MThd")
    press("left escape down return");snap(g,"options")
    press("right down left");assert(g.opt.diff==3 and g.opt.music==7)
    press("right up left escape up up up return")
    tick(7)
    assert(g.mode=="play" and g.world.state=="dock")
    snap(g,"dock2")
    press("return");tick(60)
    press("f4");snap(g,"retro");press("f4")
    local x=g.world.p.x
    press("p");tick(12);snap(g,"pause");assert(g.world.p.x==x)
    press("escape h");tick(150)
    assert(g.world.state=="dock")
    press("escape down down down return");assert(g.mode=="title")
    snap(g,"continue")
    press("down return");snap(g,"replace");press("escape return")
    assert(g.run.stage==1)
    local w=g.world
    w.run.lives=1;w:launch(-1);w:hit("TEST",true);tick(110)
    assert(g.mode=="loss");snap(g,"loss")
    press("return");assert(g.run.lives==4 and g.run.score==0)
    for stage=1,5 do
        local w=g.world
        for _,a in ipairs(w.posts) do w:breakPost(a,9) end
        if w.boss then w:hitBoss(150) end
        w:launch(1)
        tick(180)
        assert(g.mode=="clear")
        snap(g,"clear"..stage)
        press("return")
    end
    assert(g.mode=="title" and g.check==nil)
    press("f4");snap(g,"retroTitle");press("f4")
    press("tab");tick(190);assert(g.mode=="demo" and g.check==nil)
    snap(g,"demo")
    press("escape");assert(g.mode=="title" and not g.world)
    local win=D.run(984,2);win.stage=5;win.mods[2]=true;win.score=1234
    g:start(win);g:screen("clear");g:key("x")
    assert(g.run.loop==1 and g.run.stage==1 and g.run.lives==3 and g.run.fm==1057)
    assert(g.run.score==1234 and not g.run.mods[2])
    g:title()
    local run=D.run(945,3);run.stage=3; run.mods={[3]=true,[5]=true}
    g.testing=false;g:start(run);g.testing=true
    local tmp={}
    Profile.load(tmp)
    assert(tmp.check.stage==3 and tmp.check.mods[3] and tmp.check.mods[5] and tmp.check.fm==945)
    g.check=nil
    g:title()
    print("UI, demo, encore, persistence, phase transitions PASS")
    tick(20)
    press("f8");tick(50);press("f8")
    local bytes=assert(love.filesystem.read(A.path))
    assert(#bytes==192044 and bytes:sub(1,4)=="RIFF")
    assert(love.data.unpack("<I4",bytes,41)==192000)
    print("WAV 48 kHz stereo, one second PASS")
    for i=1,5 do
        A.tune(984,i)
        tick(22)
        local out=assert(A.export())
        local p=assert(sv.load(out..".sunvox"))
        assert(math.abs(p:lengthSeconds()-60*32/A.bpm)<.1)
        print("SCORE",i,out)
        p:close()
    end
end
local function balance(f,diff,style)
    local run=D.run(f,diff)
    local ticks=0
    local data={}
    for i=1,5 do
        run.stage=i
        local w=F.new(run)
        local dt=D.step
        local k
        for j=1,120*165 do
            if j%5==1 then k=pilot.fly(w,style) end
            w:step(dt,k);k.drop=false
            ticks=ticks+1
            assert(w.p.x>=0 and w.p.x<w.width and w.p.y<=236 and w.p.hp>=0 and w.p.hp<=w.maxhp)
            if w.state=="loss" or w.state=="clear" then break end
        end
        data[#data+1]=fmt("%d=%s/%ds/hits%d/dead%d/MAST%d%s",i,w.state,math.floor(w.airtime),w.dealt,w.casualties,w.pending,w.boss and ("/hp"..w.boss.hp) or "")
        assert(w.state=="clear","flight test failed on "..f.." / "..diff.." / "..i)
        run.lives=math.min(9,run.lives+1)
        run.mods[w.choices[1]]=true
    end
    print(f,diff,style or "normal",table.concat(data,"  "))
end
local function mechanics()
    local count=0
    for f=880,1079 do
        for stage=1,5 do
            local r=D.run(f,2)
            r.stage=stage
            local w=F.new(r)
            assert(w.pending<=6 and w.pending>=3 and #w.discs==3 and #w.choices>=3)
            local ids={}
            for _,a in ipairs(w.posts) do
                assert(not ids[a.voice])
                ids[a.voice]=1
                assert(a.x<w.width and a.x>0 and math.abs(w:delta(a.x,D.home))>=245)
            end
            for _,d in ipairs(w.discs) do assert(d.y<w:bed(d.x)-9) end
            count=count+1
        end
    end
    print(count,"chart layouts PASS")
    local w=F.new(D.run(984,2))
    w:launch(1)
    local p=w.p
    p.ammo=2;p.x=10;p.vy=80;p.y=D.sea;w.beat=1
    w.shots[1]={x=w.width-5,y=D.sea-2,foe=true,vx=90,vy=0,life=1}
    w:wave()
    assert(p.ammo==8 and w.shots[1].parry and w.shots[1].vx<0)
    for _,a in ipairs(w.posts) do
        p.y=D.sea+65*a.sd
        p.vy,p.vx,p.x,p.fuse=0,90,0,0
        local dx=w:arc()
        p.x=a.x-dx
        assert(w:locked(w:arc(),a.sd))
        w:drop()
        w.shots={}
        for _=1,110 do w:updateShots(D.step) end
        assert(a.hp==0)
    end
    assert(w.pending==0 and w.fanfare>0)
    print("Wrapped pulse and two-way ordnance PASS")
end
function T.start(g,mode)
    if mode=="--live-check" then
        local n=0
        return function(dt)
            n=n+1
            if n==5 then g:start(D.run(984,2)) end
            if n==15 then g:key("return") end
            g:tick(dt,{dir=1,v=0,fire=true})
            if n==140 then
                assert(A.active and A.source:isPlaying() and A.beat>.24,A.error or "No audio progress")
                print("Live PCM queue PASS",A.beat,A.peak)
                love.event.quit()
            end
        end
    end
    if mode=="--reel" then return require("tests.reel").start(g) end
    return function()
        test(g)
        mechanics()
        for _,d in ipairs({1,2,3}) do
            for _,f in ipairs({880,923,984,1017,1079}) do balance(f,d) end
        end
        balance(984,2,"gun")
        print("DONE")
        love.event.quit()
    end
end
return T

-- Deterministic regression tests. --check and --live use the separate BellhopChecks save identity.
local G=require("play")
local run=require("pilot")
local routes=require("routes")
local sv=require("sunvox")
local save=require("save")
local ui=require("ui")
local fs=love.filesystem
local function live(b)
 local a=b.a
 assert(a.out,"D0 queue unavailable")
 b.launch(1);b.key("f3")
 local function play(n)
  for j=1,n do
   b.update(.01,{dir=1,held=true,jump=j==30,ring=j==52})
   if j%3==1 then love.draw();love.graphics.present() end
   love.timer.sleep(.009)
  end
 end
 a.record("D0-test.wav")
 play(100);b.key("escape");local n=a.blocks;play(15)
 assert(n==a.blocks and a.out:isPaused());b.key("escape");play(85)
 a.record()
 assert(a.blocks>60 and a.out:getPlaybackTime()>.5 and a.out:getQueueDepth()>0 and not a.error)
 assert(fs.getInfo("D0-test.wav").size==a.blocks*1920+44)
 print("D0 pause, queue, WAV tap",a.blocks,a.out:getUnderruns(),a.out:getPlaybackTime(),a.out:getQueueDepth())
end
local function checkRoutes()
 local count=0
 for i=1,6 do
  for j=0,11 do
   local w=G.new(i,false,1989)
   for t=1,120*86 do
    G.step(w,1/120,run(w),t/120*routes[i][5]/60+j/12)
    if w.won then break end
   end
   assert(w.won and w.check==2,"stuck on "..i.." phase "..j..", x "..w.x)
   if i==6 then assert(w.boss.hp==0) end
   G.step(w,1/120,run(w),w.beat)
   count=count+1
  end
 end
 print(count.." complete route simulations")
 local w=G.new(1,false,1989)
 G.step(w,1/120,{jump=true,held=true},0)
 G.step(w,1/120,{ring=true,held=true},0)
 assert(w.night and w.dash>0)
 for t=1,54 do G.step(w,1/120,{dir=1,held=true},0) end
 assert(not w.air and not w.ground)
 G.step(w,1/120,{ring=true},0)
 assert(w.night)
 w=G.new(1,true,1989)
 G.step(w,1/120,{jump=true},0)
 for t=1,32 do G.step(w,1/120,{held=true},0) end
 G.step(w,1/120,{jump=true,held=true},0)
 assert(w.vy< -250 and not w.air)
 print("Jump, midair dash limit, assist")
end
local function check(b)
 local a=b.a
 checkRoutes()
 assert(require("birds_test")()==18)
 b.assist=false
 b.title();b.key("f1");b.draw();b.key("return")
 b.launch(1)
 -- Ground to checkpoint and back, including the exact collected note string.
 local w=b.w
 w.x=w.flags[2].x+1; w.ground=nil;w.y=180
 b.update(.02,{})
 assert(w.check==2)
 for j=1,10 do b.update(.02,{}) end
 a.pick(5);save.post(b)
 local phrase=table.concat(a.s.melody);local seed=w.seed
 save.load(b);b.title();assert(b.resume and b.select==1)
 b.key("return")
 assert(b.w.check==2 and b.w.seed==seed and table.concat(a.s.melody)==phrase)
 b.w.y=251;b.w.ground=nil
 for i=1,30 do b.update(.02,{}) end
 assert(b.w.falls==1 and b.w.hp==3 and b.w.x==b.w.spawn[1])
 b.w.x=b.w.finish;b.w.ground=nil;b.w.y=180
 b.update(.02,{});assert(b.w.won);b.key("return");assert(b.mode=="finish")
 b.draw();b.key("return");assert(b.w.route==2)
 save.load(b);assert(b.top>=2 and not b.check)
 b.key("escape");assert(b.mode=="pause");b.key("escape")
 print("Checkpoint, retry, result, unlock and save reload")
 b.launch(1)
 a.setState(false,3,0,0,false);a.pull(90)
 local quiet=a.p:getCtl("Muffle","Freq",0)
 a.setState(true,1,1,1,false);a.cue("ring")
 a.pull(90)
 assert(a.p:getCtl("Muffle","Freq",0)>quiet*5 and a.s.mode=="phrygian" and a.m:get("eclipse")>.85)
 b.key("f2");b.update(.05);b.key("l")
 a.pull(20);assert(a.loop and a.loop>0)
 b.key("l");b.key("space");b.key("r");b.key("b")
 b.update(.1);b.draw()
 ui.pointer(b,183,41,false);assert(a.s.melody[1]==8)
 ui.pointer(b,331,105,true);assert(a.b:isMuted("drums"))
 ui.pointer(b,367,118,true);assert(a.b:isSolo("bass"))
 b.key("escape");assert(not a.b:isMuted("drums") and not a.b:isSolo("bass"))
 b.key("f5");b.draw();b.key("f5")
 assert(a.ov:getSnapshot().macros and a.ov:getSnapshot().pack)
 local before=a.pack:getReloadCount()
 assert(a.pack:reload());assert(a.pack:getReloadCount()==before+1)
 a.setState(false,3,.7,.3,false);a.free()
 a.cue("ring")
 a.pull(110)
 assert(not a.error)
 print("Mode changes, dials, motion, grid, mixer, telemetry and pack reload")
 local n=assert(require("tape")(a,"Regression"))
 local tmp=assert(sv.load(n..".sunvox"))
 local pat=assert(tmp:findPattern("Macro motion"))
 assert(tmp:getPatternEvent(pat,0,0).ctl~=0 and tmp:lengthSeconds()>1)
 assert(tmp:close())
 assert(fs.read(n..".mid"):sub(1,4)=="MThd")
 a.stopped=true;a.pull(300)
 assert(a.p:activeTracks()==0,"active tracks after release")
 assert(a.p:noteFreq("Rip",490,.6,30))
 assert(a.p:noteOff("Rip",nil,30))
 local bent,reason=a.p:bend(30,153,"Rip")
 assert(not bent and reason:find("no note held"))
 a.pull(320)
 local peak=0
 for j=1,12 do
  local f=sv.render(480)
  for k=0,959 do peak=math.max(peak,math.abs(f[k])) end
 end
 assert(peak<.001 and not a.error,"tail peak "..peak)
 print("Export clone, MIDI header, released-track bend and tail peak",peak)
 print("PASS")
end
return function(cli,b)
 if cli=="--check" then check(b)
 elseif cli=="--live" then live(b)
 elseif cli=="--photos" then
  b.draw():newImageData():encode("png","BellhopTitle.png")
  b.launch(1,"demo")
  for i=1,275 do b.update(1/30) end
  b.draw():newImageData():encode("png","BellhopPlay.png")
 else require("performance")[cli:sub(3)](b) end
end

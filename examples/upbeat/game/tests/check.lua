local A=require("sound")
local P=require("pixel")
local F=require("tower")
local T=require("pilot")
local D=require("charts")
local Profile=require("profile")
local sv=require("sunvox")
local Q={}
-- A late bend can revive the saw after the track count has already reached
-- zero. Measure the actual stereo output with the band muted.
local function slipTest(g)
 local volume=g.opt.music
 g.opt.music=0
 A.tune(909,"game")
 local function slip() A.sfx("slip",4) end
 local function idle() end
 local function peak()
  local p=0
  for i=0,2*A.n-1 do p=math.max(p,math.abs(A.ptr[i])) end
  return p
 end
 local function checkTail()
  local loud,tail=0,0
  for i=1,136 do
   A.block(i==1 and slip or idle)
   if i>35 and i<56 then loud=math.max(loud,peak()) end
   if i>120 then tail=math.max(tail,peak()) end
  end
  assert(loud>100,"missing Scratch sweep")
  assert(tail<=1 and A.fx:activeTracks()==0,"stuck Scratch, peak "..tail)
 end
 for i=1,32 do checkTail() end
 for _,gap in ipairs({1,20,58,59,60}) do
  A.block(slip)
  for i=2,gap do A.block(idle) end
  checkTail()
 end
 A.block(slip);A.tune(909,"title")
 for i=1,136 do A.block(idle) end
 assert(A.fx:activeTracks()==0 and peak()<=1,"Scratch carried into title")
 g.opt.music=volume;g:home()
 print("Scratch PCM tails PASS, 32 falls, 5 retriggers, title interrupt")
end
local function routes()
 local n,slow=0,0
 for k=1,3 do
  for i=1,36 do
   local seed=i==1 and 909 or i*157+31
   local w=F.new(seed,k)
   local b=0
   while not w.finished and w.clock<190 do
    b=b+.01*(120+2*#w.choices)/60
    if w.choosing then w:choose(i%2+1) end
    w:tick(.01,b,T.drive(w,120+2*#w.choices))
    assert(w.y>=0 and w.x>=74 and w.x<=286)
   end
   assert(w.finished and w.high==96,"unreached roof "..seed.." skill "..k)
   n=n+1;slow=math.max(slow,w.clock)
  end
 end
 print("Climbs completed",n,"longest test",slow)
end
local function live(g)
 local n,paused=0
 return function(dt)
  n=n+1
  if n==4 then g:key("return") end
  if n==14 or n==31 then g:key("space") end
  if n==72 then g:key("p");paused=A.beat end
  if n==90 then assert(paused==A.beat);g:key("p") end
  if n==155 then
   assert(A.source and A.source:isPlaying() and A.beat>paused and A.peak>0,"queue did not resume")
   g:home();g:key("down");g:key("return");g:key("r");g:key("x")
  end
  g:tick(dt,n<42 and 1 or 0,true)
  if n==225 then
   assert(A.active and A.source:isPlaying() and A.beat>.2 and A.peak>.005 and g.mode=="studio")
   print("Live PCM queue and sequencer PASS",A.beat,A.peak)
   love.event.quit()
  end
  love.timer.sleep(.008)
 end
end
local function export(g)
 local stem=assert(A.export())
 local p=assert(sv.load(stem..".sunvox"))
 assert(p:lengthLines()==256)
 assert(math.abs(p:lengthSeconds()-60*32/A.bpm)<.13)
 assert(p:playFromBeginning())
 for i=1,40 do g:tick(.02) end
 print("Tracker",stem,p:name(),p:signalLevel(0),p:bpm(),p:tpl())
 assert(p:signalLevel(0)>0 and p:bpm()==A.bpm and p:tpl()==3)
 assert(p:close())
 assert(love.filesystem.read(stem..".mid",4)=="MThd")
end
function Q.start(g,what)
 assert(A.active,A.error)
 if what=="--live-check" then return live(g) end
 slipTest(g)
 local function pic(s) g:draw();P.data:encode("png",s..".png") end
 local function key(k) g:key(k) end
 local function frames(n,x,h,d,r) for i=1,n do g:tick(.02,x,h,d,r) end end
 frames(134);pic("title")
 key("f1");pic("guide");for i=2,4 do key("right");pic("guide"..i) end;key("escape")
 key("down");key("return");frames(60);pic("mix")
 assert(g.studio)
 key("1");assert(not A.parts[1]);key("1")
 key("2");assert(not A.parts[2]);key("2")
 key("c");g.studio:mouse(41,68,1,false);assert(A.pattern[1]==8)
 g.studio:mouse(42,69,2,false);assert(A.pattern[1]==0)
 key("r");key("e");key("]");key("=");key("x")
 assert(A.tonic==2 and A.morph>.09 and A.bpm==129 and A.profile[1]==2)
 key("f8");frames(950);key("f8")
 assert(love.filesystem.getInfo(A.path).size==44+1900*480*4)
 assert(love.filesystem.read(A.path,4)=="RIFF")
 export(g)
 key("escape");key("down");key("down");key("down");key("return");pic("options")
 key("right");key("escape");key("down");key("return")
 key("escape");pic("pause");local b=A.beat;frames(30);assert(A.beat==b);key("escape")
 key("space");frames(14,1,true);assert(g.world.y>40)
 local w=g.world
 while w.beat<.94 do frames(1,0,true) end
 key("space");frames(1,0,true)
 assert(w.boosts==1 and w.discs==1)
 frames(5,0,true);pic("bounce")
 key("space");frames(1,0,true);assert(w.discs==0 and w.boosts==1)
 frames(110,0,false,true);assert(w.level==0 and w.ground)
 g:start(nil,true);frames(840);assert(g.world.high>=16 and not g.checkpoint)
 key("escape");key("return")
 g.pilot=true;w=g.world
 local function untilAt(condition,limit)
  for i=1,limit or 7500 do frames(1);if condition() then return end end
  error(("stalled on %d  /  %d"):format(w.level,w.high))
 end
 untilAt(function() return w.choosing==1 end)
 g.pilot=false;key("right");frames(20);pic("pick1");key("return")
 assert(w.choices[1]==2 and g.checkpoint.deck==16)
 assert(Profile.write(g.opt,g.checkpoint,g.song))
 local o,cp,m=Profile.load()
 assert(o.music==9 and cp.deck==16 and m.key==2 and m.tempo==129)
 g.checkpoint=cp;g:home();pic("checkpoint");key("return")
 w=g.world
 assert(w.level==16 and w.high==16 and w.found==cp.found and w.choices[1]==2)
 g.pilot=true
 for j=2,5 do
  untilAt(function() return w.choosing==j end)
  pic("pick"..j);frames(84)
 end
 untilAt(function() return w.level>=94 and w.ground end)
 g.pilot=false
 local level,score,unlocks=w.level,w.score,A.stems
 for i=1,1000 do
  frames(1,0,false,true)
  if w.ground and w.level==0 then break end
 end
 assert(w.ground and w.y==0 and w.level==0 and w.high==level)
 assert(A.stems==unlocks and A.panic and w.chain==0 and w.score<score and not w.finished)
 print("Survived",level,"floors, cost",score-w.score,"unlocks retained",A.stems)
 pic("fall")
 frames(36,0,false,false,true);assert(w.level==80)
 local resume80=g.checkpoint
 g.pilot=true
 untilAt(function() return g.mode=="roof" end)
 local arrivalTime=w.time
 assert(g.welcoming and g.opt.wins==1 and g.checkpoint==nil)
 frames(33);pic("arrival")
 assert(g.welcoming and w.time==arrivalTime)
 untilAt(function() return not g.welcoming end,200)
 assert(A.beat-g.roofBeat>=8 and w.time==arrivalTime)
 pic("roof")
 assert(w.finished and A.stems==13 and A.bpm==138 and not A.panic and not A.hat:getError())
 assert(g.opt.wins==1 and g.checkpoint==nil)
 key("return");frames(810);pic("remix")
 assert(g.mode=="studio" and g.studio and table.concat(A.pattern)==table.concat(w.tune))
 export(g);key("escape")
 -- Skipping the party should only advance one screen, keeping the win.
 g:start(resume80);g.pilot=true
 untilAt(function() return g.mode=="roof" end,1500)
 frames(22);key("return")
 assert(A.beat-g.roofBeat<8 and not g.welcoming and g.mode=="roof" and g.opt.wins==2)
 key("return");assert(g.mode=="studio");key("escape")
 print("Rooftop cheer, skip and remix PASS")
 routes()
 print("All checks PASS");love.event.quit()
end
return Q

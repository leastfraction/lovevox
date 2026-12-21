local A=require("orchestra")
local D=require("charts")
local P=require("pixel")
local sv=require("sunvox")
local S=require("sunvox.snapshot")
local F=require("flight")
local B={}
local function mechanics()
 local count=0
 for skill=1,3 do
  for _,seed in ipairs({1,273,722,1138,2038,9876,9999}) do
   for level=1,5 do
    local w=F.new(seed,level,skill,0)
    for _,o in ipairs(w.objects) do
     if o.kind=="gate" then
      assert(F.safe(o,o.x,o.h))
      assert(o.x1>=1 and o.x2<=5 and o.h1>=1 and o.h2<=5)
     end
    end
    local i=0
    while not w.done and i<10000 do i=i+1;w:advance(i/40,true,true) end
    if w.done=="clear" then count=count+1 else print("defeat",skill,seed,level,w.beat) end
    assert(w.done,"soft lock")
    assert(w.hp>=0 and w.hp<=w.max and w.energy>=0 and w.energy<=8)
   end
  end
 end
 print("Flight simulation",count,"of 105 pilot wins")
 local w=F.new(722,1,2,0)
 w:pulse()
 assert(w.energy==0 and w.shield==4)
 w:damage();assert(w.hp==6)
 w:advance(4.1,false,false);w:damage();assert(w.hp==5)
 w.energy=4;w.beat=5.5;w:pulse();assert(w.shield==7.5)
end
local function live(g)
 local n=0
 local thenBeat
 return function(dt)
  n=n+1
  if n==4 then g:key("return") end
  if n==72 then g:key("p");thenBeat=A.beat end
  if n==90 then assert(thenBeat==A.beat);g:key("p") end
  if n==150 then
   assert(A.source and A.source:isPlaying() and A.beat>thenBeat and A.peak>0,"queue did not resume")
   g:home();g:key("down");g:key("return");g:key("m");g:key("t")
  end
  g:tick(math.max(.01,dt),0,1,true)
  if n==190 then
   assert(A.active and A.source:isPlaying() and A.beat>.2 and A.held and A.peak>.005)
   print("Live PCM queue and held voice PASS",A.beat,A.peak)
   love.event.quit()
  end
  love.timer.sleep(.007)
 end
end
local function checkExport(g)
 local stem=assert(A.export())
 local p=assert(sv.load(stem..".sunvox"))
 assert(p:lengthLines()==256)
 assert(math.abs(p:lengthSeconds()-60*32/A.bpm)<.13)
 assert(p:playFromBeginning())
 for i=1,40 do g:tick(.02,0,0,false) end
 print("Tracker",stem,p:name(),p:signalLevel(0),p:bpm(),p:tpl())
 assert(p:signalLevel(0)>0 and p:bpm()==A.bpm and p:tpl()==3)
 assert(p:close())
 assert(love.filesystem.read(stem..".mid",4)=="MThd")
end
function B.start(g,what)
 assert(A.active,A.error)
 if what=="--live-check" then return live(g) end
 print("Test save directory",love.filesystem.getSaveDirectory())
 mechanics()
 local function shot(s)
  g:draw();P.data:encode("png",s..".png")
 end
 local function key(k) g:key(k) end
 local function frames(n) for i=1,n do g:tick(.02,0,0,true) end end
 frames(40);shot("title")
 key("f1");shot("guide");key("right");shot("guide2");key("right");shot("guide3");key("escape")
 key("down");key("return");frames(30);shot("lab");key("l")
 assert(S.fromString(assert(S.toString(A.scenes[2]))))
 local peaks={}
 key("f8")
 for i=1,900 do
  g.lab:mouse(150+100*math.sin(i*.027),106+61*math.cos(i*.022))
  if i%201==0 then key("t") end
  if i%151==0 then key("]") end
  if i==205 then key("m") elseif i==410 then key("m") end
  if i==250 or i==260 then key("space") end
  if i==320 then key("=") end
  frames(1)
  if i==353 or i==699 then shot("lab"..i) end
  if i%7==0 then
   require("patchbay").draw(g.lab)
   for j,m in pairs(g.lab.graph) do peaks[m.label]=math.max(peaks[m.label] or 0,m.peak) end
  end
  if i==699 then
   assert(A.duet);key("f2");shot("patch");key("f2")
   assert(g.lab.graph[0] and g.lab.graph[A.music:module("Silk")].peak>0)
  end
 end
 for n,v in pairs(peaks) do assert(v>0,n.." produced no signal") end
 print("Loop test",g.lab.state,A.duet,A.morph,A.beat,g.lab.duet and g.lab.duet.gate);assert(g.lab.state=="PLAY" and A.morph>.5)
 key("f8")
 assert(love.filesystem.getInfo(A.path).size==44+1800*480*4)
 assert(love.filesystem.read(A.path,4)=="RIFF")
 checkExport(g)
 key("l");frames(1);assert(not A.duet)
 key("e");frames(10);assert(g.lab.level==2)
 key("escape");key("return")
 assert(g.world and g.world.level==1)
 key("up");key("left");assert(g.world.h==4 and g.world.x==2)
 key("down");key("right");key("1");key("3")
 frames(120);shot("flight")
 key("f4");shot("four");key("f4")
 key("p");local b=A.beat;frames(10);assert(b==A.beat)
 shot("pause");key("down");key("down");key("down");key("return");shot("options");key("escape");key("escape")
 frames(2400);shot("report")
 assert(g.mode=="report" and g.world.done=="lost")
 key("return");assert(g.mode=="flight" and g.world.score==0)
 for i=1,5 do
  g:launch(i,0,true)
  while not g.world.done and A.beat<235 do
   frames(1)
   if i==5 and math.floor(A.beat*25)%111==1 then shot("run"..math.floor(A.beat)) end
  end
  print("Live score",i,A.beat,g.world.hp,g.world.done,g.world.score,g.world.best)
  assert(g.world.done=="clear" and not A.hat:getError())
  assert(A.peak>0 and A.peak<1 and A.motif)
  g.demo=false;frames(120)
  assert(g.mode=="report" and g.opt.check==math.min(i+1,5))
  if i==1 then
   key("escape");shot("checkpoint");key("return");assert(g.world.level==2)
  end
 end
 key("return");assert(g.mode=="credits");shot("credits")
 key("return");assert(g.mode=="title")
 print("All checks PASS")
 love.event.quit()
end
return B

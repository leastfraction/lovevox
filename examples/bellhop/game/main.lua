local P,S,F,A=require("ink"),require("scenery"),require("cast"),require("audio")
local G,L,U=require("play"),require("world"),require("ui")
local save=require("save")
local pilot=require("pilot")
local scores=require("score")
local g=love.graphics
local b={a=A,mode="title",time=0,menu=1,select=1,assist=false,demo=false,knob=1,rem=0,toast=0,show=false,volume=.84}
local h=1/120
local manual,cli=false,nil
local function toast(s)
 b.toast=1.65;b.msg=s
end
local function setMouse()
 love.mouse.setVisible(b.mode=="mix")
end
local function togglePause(v)
 A.pause(v)
 b.pendingJump=false;b.pendingRing=false
end
local function preview()
 b.resume=b.check and b.check.route==b.select
 A.setStage(b.select,1989)
 scores.free(A.s);scores.free(A.s)
 A.m:set("rush",.56);A.m:set("lift",.27)
end
local function title()
 togglePause(false)
 b.mode="title";b.menu=1;b.demo=false;b.w=nil;A.emit=nil
 b.select=math.min(b.select,b.top);b.tint=false
 preview();setMouse()
end
local function launch(i,mode)
 local restoring=mode=="resume" and b.check and b.check.route==i
 local seed=restoring and b.check.seed or mode=="demo" and 1989 or love.math.random(1,9999999)
 togglePause(false)
 b.w=G.new(i,b.assist,seed,A)
 if restoring then save.restore(b) end
 b.rem=0;b.demo=mode=="demo";b.mode="play";b.toast=0;b.titleAt=b.time
 setMouse()
end
b.launch=launch;b.title=title
local function backMix()
 A.loop=nil
 A.m:set("bloom",0,.2)
 A.m:set("tide",.5,.22)
 for _,k in ipairs(A.buses) do A.b:mute(k,false);A.b:solo(k,false) end
 b.mode=b.previous
 if b.previous=="title" then b.tint=false;b.select=math.min(b.top,b.select);preview()
 elseif b.previous=="pause" then togglePause(true) end
 setMouse()
end
local function mix()
 if b.mode=="mix" then backMix();return end
 A.captureMotion();b.previous=b.mode
 b.mode="mix"; b.knob=1; b.drag=false
 togglePause(false)
 setMouse()
end
local function guide()
 b.helpBack=b.mode;b.mode="help";setMouse()
end
local function selectDir(d)
 b.select=1+(b.select+d-1)%b.top
 preview();A.cue("collect")
end
local function volume(d)
 b.volume=math.max(0,math.min(1,b.volume+d))
 if A.out then A.out:getSource():setVolume(b.volume) end
 toast("VOLUME  "..math.floor(b.volume*100+.5).."%")
end
local function key(k)
 if A.ov:keypressed(k) then return end
 if k=="f11" then love.window.setFullscreen(not love.window.getFullscreen(),"desktop");return end
 if k=="-" or k=="=" then volume(k=="-" and -.05 or .05);return end
 if k=="f7" then
  local ok,res,err=pcall(require("tape"),A)
  if not ok then print(res) end
  toast(ok and (res and "SAVED SUNVOX + MIDI" or err) or "EXPORT FAILED");return
 end
 if k=="f8" then toast(A.record());return end
 if k=="f9" then
  love.filesystem.createDirectory("takes")
  love.system.openURL("file://"..love.filesystem.getSaveDirectory())
  return
 end
 if k=="f5" then b.show=not b.show;return end
 if k=="f6" then
  if A.pack:isWatching() then A.pack:unwatch();toast("WATCH OFF")
  else A.pack:watch(.42);toast("WATCHING ORCHESTRA.LUA") end
  return
 end
 if b.mode=="help" then
  if k=="return" or k=="escape" or k=="f1" or k=="z" or k=="space" then b.mode=b.helpBack end
  return
 end
 if k=="f2" and not b.demo then mix();return end
 if b.mode=="mix" then
  local s=A.s
  if k=="escape" then backMix();return
  elseif k=="up" or k=="down" then b.knob=1+(b.knob-1+(k=="up" and -1 or 1))%6
  elseif k=="left" or k=="right" then
   local name=A.keys[b.knob]
   A.m:set(name,A.m:getTarget(name)+(k=="left" and -.05 or .05))
  elseif k=="space" or k=="x" or k=="z" then
   A.m:set("eclipse",A.m:getTarget("eclipse")>.5 and 0 or 1);A.cue("ring")
  elseif k=="l" then toast(A.toggleMotion())
  elseif k=="b" then
   if s.freed>=3 then s.freed=0;s.calls={};s.trill=nil else A.free() end
  elseif k=="n" then
   if b.previous=="title" then A.setStage(1+s.route%6,1989);A.free();A.free()
   else toast("ROUTE SELECT IN TITLE MUSIC BOX") end
  elseif k=="r" then
   for i=1,8 do s.melody[i]=s.orn:pick({1,3,2,5,7,8,6,4,0}) end;A.cue("wake")
  elseif tonumber(k) and A.buses[tonumber(k)] then
   local name=A.buses[tonumber(k)]
   A.b:mute(name,not A.b:isMuted(name))
  end
  return
 end
 if b.demo and (b.mode=="play" or b.mode=="finish") then title();return end
 local enter=(k=="z" or k=="return" or k=="space")
 if b.mode=="title" then
  if k=="up" or k=="down" then
   b.menu=(b.menu-1+(k=="up" and -1 or 1))%3+1;A.cue("collect")
  elseif k=="a" then
   b.assist=not b.assist;save.load(b);preview();toast(b.assist and "SOFT - EXTRA AIR JUMP" or "ARCADE")
  elseif k=="left" or k=="right" then
   if b.top==1 then toast("COMPLETE ROUTES TO UNLOCK") else selectDir(k=="right" and 1 or -1) end
  elseif k=="f1" then guide()
  elseif k=="escape" then love.event.quit()
  elseif k=="tab" then launch(b.select,"demo")
  elseif enter then
   if b.menu==1 then launch(b.select,b.resume and "resume" or nil)
   elseif b.menu==2 then mix()
   else guide() end
  end
 elseif b.mode=="pause" then
  if k=="up" or k=="down" then b.menu=1+(b.menu-1+(k=="up" and -1 or 1))%5
  elseif k=="f1" then guide()
  elseif k=="escape" or enter and b.menu==1 then togglePause(false);b.mode="play"
  elseif enter then
   if b.menu==2 then mix() elseif b.menu==3 then guide() elseif b.menu==4 then launch(b.w.route) else title() end
  end
 elseif b.mode=="finish" then
  if k=="r" then launch(b.w.route)
  elseif k=="escape" or enter and b.w.route==6 then b.select=b.w.route;title()
  elseif enter then b.select=b.w.route+1;launch(b.select) end
 elseif b.mode=="play" then
  if k=="escape" or k=="p" or k=="f1" then
   b.mode="pause";b.menu=1;togglePause(true)
   if k=="f1" then guide() end
  elseif b.w.won then
   if enter then b.mode="finish" end
  elseif k=="space" or k=="z" or k=="up" or k=="w" then b.pendingJump=true
  elseif k=="x" or k=="c" then b.pendingRing=true end
 end
end
b.key=key
function love.keypressed(k,sc,rep)
 if rep and b.mode~="mix" then return end
 if k=="kpenter" then k="return" end
 key(k)
end
function love.gamepadpressed(p,k)
 b.pad=p
 local map={a="z",b=b.mode=="play" and "x" or "escape",x="x",y="f2",dpup="up",dpdown="down",
   dpleft="left",dpright="right",start=b.mode=="play" and "escape" or "return",back="escape",leftshoulder="f1",rightshoulder="f5"}
 if map[k] then key(map[k]) end
end
function love.joystickremoved(j) if b.pad==j then b.pad=nil end end
local function input()
 local down=love.keyboard.isDown
 local p=b.pad
 local function pad(k) return p and p:isGamepadDown(k) end
 local left=down("left","a") or pad("dpleft") or p and p:getGamepadAxis("leftx")<-.26
 local right=down("right","d") or pad("dpright") or p and p:getGamepadAxis("leftx")>.26
 return {dir=(right and 1 or 0)-(left and 1 or 0),held=down("z","space","w","up") or pad("a") or pad("dpup"),
  down=down("down","s") or pad("dpdown"),slow=down("lshift","rshift") or pad("leftstick")}
end
local function layout()
 local w,h=g.getDimensions()
 local z=math.min(w/400,h/224)
 if z>=2 then z=math.floor(z) end
 return z,math.floor((w-400*z)/2),math.floor((h-224*z)/2)
end
local function pointer(x,y,first)
 local z,dx,dy=layout();U.pointer(b,(x-dx)/z,(y-dy)/z,first)
end
function love.mousepressed(x,y,n)
 if b.mode=="mix" and n==1 then pointer(x,y,true);b.drag=true end
end
function love.mousemoved(x,y)
 if b.mode=="mix" and b.drag then pointer(x,y,false) end
end
function love.mousereleased() b.drag=false end
function love.focus(f)
 if not f and not manual and b.mode=="play" and not b.demo then key("escape") end
end
local function update(dt,override)
 local w=b.w
 b.time=b.time+dt;b.toast=math.max(0,b.toast-dt)
 local paused=b.mode=="pause" or b.mode=="help" and b.helpBack=="pause"
 if not paused then
  if b.mode=="play" then G.sound(w)
  elseif b.mode=="mix" and not A.loop then scores.harmonic(A.s,A.m:getTarget("eclipse")>.5,A.m:getTarget("peril")>=.72)
  elseif b.mode=="title" then
   local night=math.floor(b.time/12)%2==1
   if b.tint~=night then b.tint=night;A.m:set("eclipse",night and 1 or 0,1);scores.harmonic(A.s,night,false) end
  end
  A.update(dt)
 end
 if A.message then toast(A.message);A.message=nil end
 if b.mode=="play" then
  b.rem=math.min(.13,b.rem+dt)
  local c=override or input()
  while b.rem>=h-.0000001 do
   local f=b.demo and pilot(w) or c
   if not b.demo then f.jump=f.jump or b.pendingJump;f.ring=f.ring or b.pendingRing end
   local ck=w.check
   local already=w.won
   local beat=b.demo and (w.time+h)*A.s.bpm/60 or A.beat-b.rem*A.s.bpm/60
   G.step(w,h,f,beat)
   if not b.demo then
    if ck~=w.check then save.post(b) end
    if not already and w.won then save.finish(b) end
   end
   b.pendingJump=false;b.pendingRing=false
   c.jump=nil;c.ring=nil;b.rem=b.rem-h
  end
  if w.won and w.won>=2.44 then
   if b.demo then title() else b.mode="finish" end
  elseif b.demo and w.time>88 then title() end
 end
end
b.update=update
local function draw()
 g.push("all");g.setCanvas(b.canvas);g.clear(.06,.05,.12);g.origin()
 if b.mode=="mix" then U.mixer(b)
 elseif not b.w then U.title(b)
 else
  L.scene(b.w,A);L.hud(b.w,A,b.demo)
  if b.show then U.scope(A) end
  if b.mode=="pause" then U.pause(b) elseif b.mode=="finish" then U.finish(b) end
 end
 if b.mode=="help" then U.guide(b) end
 local warning=A.error and "AUDIO ERROR - SEE LOG" or A.silent and "NO AUDIO DEVICE" or b.toast>0 and b.msg
 if warning then
  P.box(193-#warning*3,23,14+6*#warning,15,0x1b1734,0xffcb57)
  P.txt(warning,200,27,0xffefd7,1,"c")
 end
 g.pop()
 return b.canvas
end
b.draw=draw
function love.update(dt)
 update(math.min(dt,.1))
end
function love.draw()
 local c=draw()
 g.clear(.033,.028,.088)
 local s,x,y=layout()
 P.blit(c,x,y,s)
 A.ov.scale=math.max(.3,math.min(1,(g.getHeight()-20)/630,(g.getWidth()-20)/458))
 A.ov:draw()
end
function love.quit() A.close() end
function love.load(args)
 local depth
 for _,v in ipairs(args) do
  local n=tonumber(v:match("^%-%-buffers=(%d+)$"))
  if n then depth=math.max(3,math.min(16,n)) end
  if v=="--check" or v=="--movie" or v=="--album" or v=="--stems" or v=="--photos" or v=="--live" then
   cli=v;manual=v~="--live"
  end
 end
 if cli=="--check" or cli=="--live" then love.filesystem.setIdentity("BellhopChecks") end
 if cli then love.errorhandler=function(s) print(s,debug.traceback());os.exit(1) end end
 P.init();F.init();U.init();S.init()
 b.canvas=g.newCanvas(400,224)
 A.init(S.shader,manual,depth)
 save.load(b);title()
 if A.out then A.out:getSource():setVolume(b.volume) end
 -- Compile both canvas and sky passes before the queue starts.
 draw()
 local icon=P.make(42,42,function() F.bunny(21,35,1,1) end)
 love.window.setIcon(icon:newImageData())
 if cli then
  require("checks")(cli,b)
  love.event.quit()
 end
end

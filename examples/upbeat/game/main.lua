local P=require("pixel")
local App=require("app")
local G,pad,testing,driver
local down=love.keyboard.isDown
local function controls()
 local axis=(down("right","d") and 1 or 0)-(down("left","a") and 1 or 0)
 local held,drop,recall=down("space","z","up","w","return"),down("down","s"),down("r")
 if pad and pad:isConnected() then
  local u=pad:getGamepadAxis("leftx")
  if math.abs(u)>.32 then axis=u>0 and 1 or -1 end
  if pad:isGamepadDown("dpleft") then axis=-1 end
  if pad:isGamepadDown("dpright") then axis=1 end
  held=held or pad:isGamepadDown("a") or pad:isGamepadDown("dpup")
  drop=drop or pad:isGamepadDown("dpdown")
  recall=recall or pad:isGamepadDown("x")
 end
 return axis,held,drop,recall
end
function love.load(args)
 local what=args[1]
 testing=what=="--check" or what=="--live-check" or what=="--reel" and love.filesystem.getInfo("tests/reel.lua")~=nil
 if testing then
  love.filesystem.setIdentity("upbeat-test")
  love.errorhandler=function(m) print(m,debug.traceback());os.exit(1) end
 end
 love.graphics.setDefaultFilter("nearest","nearest")
 love.graphics.setBackgroundColor(.014,.01,.035)
 love.keyboard.setKeyRepeat(true)
 P.init()
 P.box(0,0,32,32,P.c.grape)
 require("cat").draw(15,30,.25,{ground=true,vx=0,clock=0})
 local icon=love.image.newImageData(32,32)
 icon:paste(P.data,0,0,0,0,32,32)
 love.window.setIcon(icon)
 G=App.new(testing,what=="--live-check")
 if testing then driver=require(what=="--reel" and "tests.reel" or "tests.check").start(G,what) end
end
function love.keypressed(key,scan,rep) G:key(key,rep) end
function love.gamepadpressed(js,k)
 pad=js
 local m={dpup="up",dpdown="down",dpleft="left",dpright="right",a="space",
  b="escape",x="x",y="f1",start=G.mode=="game" and "p" or "return",
  leftshoulder="q",rightshoulder="e",back="escape"}
 if G.mode=="studio" then m.y="tab" end
 if m[k] then G:key(m[k]) end
end
function love.joystickremoved(js)
 if js==pad then pad=nil;G:pause() end
end
local function mouse(x,y,button,drag)
 if G and G.mode=="studio" and P.zoom then
  G.studio:mouse((x-P.ox)/P.zoom,(y-P.oy)/P.zoom,button,drag)
 end
end
function love.mousemoved(x,y)
 mouse(x,y,love.mouse.isDown(1) and 1 or love.mouse.isDown(2) and 2 or nil,true)
end
function love.mousepressed(x,y,k) mouse(x,y,k,false) end
function love.focus(focused)
 if not focused and G and not testing then G:pause() end
end
function love.update(dt)
 if driver then driver(dt) else G:tick(dt,controls()) end
end
function love.draw()
 G:draw();P.show(G.opt.integer==1)
end
function love.quit() if G then G:quit() end end

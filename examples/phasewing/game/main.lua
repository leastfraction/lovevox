local P=require("pixel")
local App=require("app")
local G,pad,testing,driver
local down=love.keyboard.isDown
local function controls()
 local x=(down("right","d") and 1 or 0)-(down("left","a") and 1 or 0)
 local y=(down("up","w") and 1 or 0)-(down("down","s") and 1 or 0)
 local fire=down("space","z")
 if pad and pad:isConnected() then
  local u,v=pad:getGamepadAxis("leftx"),pad:getGamepadAxis("lefty")
  if math.abs(u)>.45 then x=u>0 and 1 or -1 end
  if math.abs(v)>.45 then y=v<0 and 1 or -1 end
  if pad:isGamepadDown("dpleft") then x=-1 end
  if pad:isGamepadDown("dpright") then x=1 end
  if pad:isGamepadDown("dpup") then y=1 end
  if pad:isGamepadDown("dpdown") then y=-1 end
  fire=fire or pad:isGamepadDown("a")
 end
 return x,y,fire
end
function love.load(args)
 local what=args[1]
 testing=what=="--check" or what=="--live-check" or what=="--reel" and love.filesystem.getInfo("tests/reel.lua")~=nil
 if testing then
  love.filesystem.setIdentity("phasewing-test")
  love.errorhandler=function(m) print(m,debug.traceback());os.exit(1) end
 end
 love.graphics.setDefaultFilter("nearest","nearest")
 love.graphics.setBackgroundColor(.02,.014,.053)
 love.keyboard.setKeyRepeat(true)
 P.init()
 P.box(0,0,32,32,P.c.night)
 P.oval(16,16,14,14,P.c.wine)
 require("art").moth(16,16,0,0,false)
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
  b=G.mode=="flight" and "x" or "escape",x="x",y="f1",start=G.mode=="flight" and "p" or "return",
  leftshoulder="q",rightshoulder="e",back="escape"}
 if G.mode=="lab" then m.x="l";m.y="t" end
 if m[k] then G:key(m[k]) end
end
function love.joystickremoved(js)
 if js==pad then pad=nil;G:pause() end
end
function love.mousemoved(x,y)
 if G and G.mode=="lab" and P.zoom then G.lab:mouse((x-P.ox)/P.zoom,(y-P.oy)/P.zoom,false) end
end
function love.mousepressed(x,y,k)
 if G.mode=="lab" and k==1 and P.zoom then G.lab:mouse((x-P.ox)/P.zoom,(y-P.oy)/P.zoom,true) end
end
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

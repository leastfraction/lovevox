-- If game/ is launched directly (e.g. dragged onto love.exe), make sure the repo root is on package.path.
do
    local base = love.filesystem.getSourceBaseDirectory() or "."
    local src = love.filesystem.getSource and love.filesystem.getSource() or "."
    for _, r in ipairs({ base .. "/..", base .. "/../..", base .. "/../../..", base,
        src .. "/../..", src .. "/../../.." }) do
        package.path = r .. "/?.lua;" .. r .. "/?/init.lua;" .. package.path
    end
end
local P=require("pixel")
local Bridge=require("bridge")
local G,stick,testing,driver
local down=love.keyboard.isDown
local function controls()
    local dir=(down("right","d") and 1 or 0)-(down("left","a") and 1 or 0)
    local v=(down("down","s") and 1 or 0)-(down("up","w") and 1 or 0)
    local fire,boost=down("space","z"),down("lshift","rshift")
    if stick and stick:isConnected() then
        local x,y=stick:getGamepadAxis("leftx"),stick:getGamepadAxis("lefty")
        if math.abs(x)>.4 then dir=x>0 and 1 or -1 end
        if math.abs(y)>.24 then v=y end
        if stick:isGamepadDown("dpleft") then dir=-1 end
        if stick:isGamepadDown("dpright") then dir=1 end
        if stick:isGamepadDown("dpup") then v=-1 end
        if stick:isGamepadDown("dpdown") then v=1 end
        fire=fire or stick:isGamepadDown("a")
        boost=boost or stick:isGamepadDown("rightshoulder")
    end
    return {dir=dir,v=v,fire=fire,boost=boost}
end
function love.load(args)
    local what=args[1]
    testing=what=="--check" or (what=="--reel" and love.filesystem.getInfo("tests/reel.lua")~=nil) or what=="--live-check"
    if testing then
        love.filesystem.setIdentity("skipjack-test")
        love.errorhandler=function(m) print(m,debug.traceback());os.exit(1) end
    end
    love.graphics.setDefaultFilter("nearest","nearest")
    love.graphics.setBackgroundColor(0.012,0.02,0.046)
    love.keyboard.setKeyRepeat(true)
    love.mouse.setVisible(false)
    P.init()
    -- A little live-rendered window icon, sharing the flight sprite.
    P.box(0,0,32,32,P.c.night)
    P.oval(16,16,15,15,P.c.wine)
    P.oval(16,16,12,12,P.c.pink)
    require("sprites").ship(16,16,1,-.32,0,false,0,nil,true)
    local icon=love.image.newImageData(32,32)
    icon:paste(P.data,0,0,0,0,32,32)
    love.window.setIcon(icon)
    if testing then icon:encode("png","icon.png") end
    G=Bridge.new(testing and what~="--live-check")
    if testing then driver=require("tests.check").start(G,what) end
end
-- D5 debug overlay on F3 (drawn on top of the game)
local overlay,overlayClock
local OverlayLib
-- A.tune rebuilds the music project, its clock, buses and macros, so the overlay is rebuilt when the clock changes.
local function getOverlay()
    if overlay==false then return nil end
    if OverlayLib==nil then
        local ok,lib=pcall(require,"sunvox.overlay")
        OverlayLib=ok and lib or false
    end
    if not OverlayLib then overlay=false;return nil end
    local d=require("radio").debugObjects()
    if overlay==nil or d.clock~=overlayClock then
        local visible=overlay and overlay:isVisible() or false
        overlay=OverlayLib.new{proj=d.music,clock=d.clock,output=d.output,buses=d.buses,macros=d.macros,
            cues=d.cues,toggleKey="f3",visible=visible,title="Skipjack v1.3",x=8,y=8,width=380}
        overlayClock=d.clock
    end
    return overlay
end
function love.keypressed(key,scan,rep)
    local ov=getOverlay()
    if ov and key=="f3" then ov:keypressed(key);return end
    G.pad=false
    G:key(key,rep)
end
function love.gamepadpressed(js,button)
    stick=js
    G.pad=true
    local map={dpup="up",dpdown="down",dpleft="left",dpright="right",a="space",
        b=G.mode=="play" and "x" or "escape",x="x",y="h",start=G.mode=="play" and "p" or "return",back="escape"}
    if G.mode=="mix" then
        map.a="z";map.x="x";map.leftshoulder="left";map.rightshoulder="right"
    end
    if map[button] then G:key(map[button]) end
end
function love.joystickremoved(js)
    if js==stick then G.pad=false;stick=nil;if G.mode=="play" then G:pause() end end
end
function love.focus(focused)
    if not focused and G and G.mode=="play" and not testing then G:pause() end
end
function love.update(dt)
    if driver then driver(dt) else G:tick(dt,controls()) end
    local ov=getOverlay()
    if ov then ov:update(dt) end
end
function love.draw()
    G:draw()
    P.show(G.opt.integer==1)
    local ov=getOverlay()
    if ov then ov:draw() end
end
function love.getSkipjackV13()
    return {game=G,overlay=getOverlay(),radio=require("radio")}
end
function love.quit()
    if G then G:quit() end
end

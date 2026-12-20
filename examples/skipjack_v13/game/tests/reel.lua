-- Development capture. Drive normal controls, writing native RGBA at
-- 50 fps and precisely 960 stereo sample frames per frame. Requires 6 GB.
local A=require("radio")
local P=require("pixel")
local pilot=require("autopilot")
local fs=love.filesystem
local T={}
function T.start(g)
    local path="take-"..os.date("%Y%m%d-%H%M%S")
    assert(fs.createDirectory(path))
    print("CAPTURE",path)
    local v=assert(fs.newFile(path.."/video.rgba","w"))
    local a=assert(fs.newFile(path.."/audio.pcm","w"))
    local frame=0
    local function frames(n,fly)
        for i=1,n do
            if frame==1325 or frame==1508 then g:key("f4") end
            local k={v=0,dir=0}
            local w=g.world
            if fly then
                if w.state=="dock" then g:key("return") end
                k=pilot.fly(w,w.level==1 and "show" or nil)
                if k.drop then g:key("x") end
            end
            local prev=w and w.pending
            local hp=w and w.p.hp
            local phase=w and w.state
            g:tick(.02,k)
            if fly and (hp~=w.p.hp or w.pending~=prev or phase~=w.state or k.fire and i%220==0) then
                print("EVENT",frame,w.level,w.state,w.p.hp,w.pending,w.boss and w.boss.hp or "-")
            end
            assert(a:write(A.block()));assert(a:write(A.block()))
            g:draw()
            assert(v:write(P.data))
            frame=frame+1
        end
    end
    return function()
        frames(170)
        g:key("return")
        for lev=1,5 do
            print("STAGE",lev,frame)
            assert(g.mode=="play" and g.run.stage==lev)
            frames(93)
            local begin=frame
            while g.mode=="play" and frame-begin<50*110 do frames(1,true) end
            print("REPORT",lev,g.mode,frame)
            assert(g.mode=="clear")
            frames(56)
            if lev<5 then g:key("down");frames(27);g:key("up") end
            frames(45)
            g:key("return")
        end
        frames(35)
        g:key("down");g:key("down");frames(25);g:key("return")
        frames(84);g:key("2");frames(33);g:key("z");frames(52);g:key("x");frames(77)
        g:key("z");g:key("2");frames(81);g:key("escape")
        frames(140)
        print("FRAMES",frame)
        a:close();v:close()
        love.event.quit()
    end
end
return T

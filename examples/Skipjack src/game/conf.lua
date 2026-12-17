function love.conf(t)
    t.identity = "skipjack-radio"
    t.version = "11.5"
    t.window.title = "SKIPJACK   /   Pirate Radio"
    t.window.width, t.window.height = 960, 540
    t.window.minwidth, t.window.minheight = 480, 270
    t.window.resizable = true
    t.window.vsync = 1
    t.window.depth, t.window.stencil = 0, 0
    t.modules.physics, t.modules.video = false, false
    t.modules.touch = false
end

function love.conf(t)
    t.identity = "upbeat-rooftop"
    t.version = "11.5"
    t.window.title = "UPBEAT   /   Rooftop Rave"
    t.window.width, t.window.height = 720, 720
    t.window.minwidth, t.window.minheight = 360, 360
    t.window.resizable = true
    t.window.vsync = 1
    t.window.depth, t.window.stencil = 0, 0
    t.modules.physics, t.modules.video = false, false
    t.modules.touch = false
end

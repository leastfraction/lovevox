function love.conf(t)
  t.identity = "lovevox_workbench"
  t.version = "11.5"
  t.window.title = "lovevox Workbench"
  t.window.width = 1280
  t.window.height = 720
  t.window.minwidth = 1100
  t.window.minheight = 640
  t.window.resizable = true
  t.modules.audio = true       -- D0 sunvox/output.lua streams into a LÖVE QueueableSource
  t.modules.sound = true
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

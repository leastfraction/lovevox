function love.conf(t)
  t.identity = "lovevox_three_rooms"
  t.version = "11.5"
  t.window.title = "lovevox Three rooms (v1.4 PoC)"
  t.window.width = 1100
  t.window.height = 740
  t.modules.audio = true       -- D0 sunvox/output.lua streams into a LÖVE QueueableSource
  t.modules.sound = true
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

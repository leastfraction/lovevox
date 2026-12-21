function love.conf(t)
  t.identity = "lovevox_signal_bench"
  t.version = "11.5"
  t.window.title = "lovevox Signal bench"
  t.window.width = 1000
  t.window.height = 680
  t.modules.audio = true       -- D0 sunvox/output.lua streams into a LÖVE QueueableSource
  t.modules.sound = true
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

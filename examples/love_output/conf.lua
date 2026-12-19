function love.conf(t)
  t.identity = "lovevox_love_output"
  t.version = "11.5"
  t.window.title = "lovevox — LÖVE Output (D0)"
  t.window.width = 800
  t.window.height = 480
  t.modules.audio = true       -- sunvox/output.lua streams into a LÖVE QueueableSource
  t.modules.sound = true       -- ...and fills LÖVE SoundData blocks
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

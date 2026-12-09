function love.conf(t)
  t.identity = "love_sunvox"
  t.version = "11.5"
  t.window.title = "love_sunvox demo - SunVox bindings for LOVE"
  t.window.width = 960
  t.window.height = 600
  t.window.msaa = 2
  t.modules.audio = false      -- SunVox does all the audio itself (set true if you also use love.audio)
  t.modules.sound = false
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

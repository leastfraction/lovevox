function love.conf(t)
  t.identity = "love_sunvox_generative_poc"
  t.version = "11.5"
  t.window.title = "SunVox Interactive Generative Audio PoC"
  t.window.width = 800
  t.window.height = 600
  t.modules.audio = false      -- SunVox owns the audio device
  t.modules.sound = false
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

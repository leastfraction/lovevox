function love.conf(t)
  t.identity = "lovevox_bus_bench"
  t.version = "11.5"
  t.window.title = "lovevox Bus bench"
  t.window.width = 960
  t.window.height = 640
  t.modules.audio = false      -- SunVox owns the audio device
  t.modules.sound = false
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

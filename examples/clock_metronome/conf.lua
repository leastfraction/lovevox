function love.conf(t)
  t.identity = "lovevox_clock_metronome"
  t.version = "11.5"
  t.window.title = "lovevox clock metronome"
  t.window.width = 640
  t.window.height = 360
  t.modules.audio = false      -- SunVox owns the audio device
  t.modules.sound = false
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

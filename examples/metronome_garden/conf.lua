function love.conf(t)
  t.identity = "lovevox_metronome_garden"
  t.version = "11.5"
  t.window.title = "lovevox Metronome garden"
  t.window.width = 800
  t.window.height = 520
  t.modules.audio = false      -- SunVox owns the audio device
  t.modules.sound = false
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

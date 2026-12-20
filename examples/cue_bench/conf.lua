function love.conf(t)
  t.identity = "lovevox_cue_bench"
  t.version = "11.5"
  t.window.title = "lovevox Cue bench"
  t.window.width = 860
  t.window.height = 560
  t.modules.audio = false      -- SunVox owns the audio device
  t.modules.sound = false
  t.modules.physics = false
  t.modules.joystick = false
  t.modules.video = false
  t.modules.touch = false
end

-- audio_pack.lua : Skipjack v1.3 audio data pack (D4). Plain data, read sandboxed by sunvox.pack.
-- Skipjack plays two SunVox projects, so the file holds two packs: fx (sound effects) and music (the station).
-- radio.lua reads the file with pack.loadFile, then validates and applies each half with pack.fromTable.
local function real(n) return { n, scaled = "real" } end
local function gen(name, wave, vol, att, rel, pan)
  return { name = name, type = "Generator", ctls = { Volume = real(vol), Waveform = real(wave),
    Mode = real(0), Panning = real(pan or 128), Attack = real(att), Release = real(rel) } }
end
local function fm(name, v, m, ratio, rel, pan)
  return { name = name, type = "FM", ctls = { ["C.Volume"] = real(v), ["M.Volume"] = real(m),
    ["M.Freq ratio"] = real(ratio), ["C.Attack"] = real(1), ["M.Attack"] = real(0),
    ["C.Decay"] = real(19), ["M.Decay"] = real(12), ["C.Sustain"] = real(77),
    ["M.Sustain"] = real(34), ["C.Release"] = real(rel), ["M.Release"] = real(16),
    Mode = real(0), Panning = real(pan), Polyphony = real(8) } }
end
local function kick(name, v, w, rel)
  return { name = name, type = "Kicker", ctls = { Volume = real(v), Waveform = real(w),
    Release = real(rel), Acceleration = real(212), ["No click"] = real(1), Polyphony = real(3) } }
end

local fx = {
  version = 1,
  meta = { name = "Skipjack fx", description = "sound effects project" },
  graph = {
    scaled = "real",
    modules = { gen("Sparks", 3, 84, 0, 6), gen("Surf", 3, 91, 1, 31),
      gen("Pulse", 2, 42, 0, 4), gen("Call", 0, 103, 1, 22), fm("Glass", 116, 61, 3, 44, 128),
      kick("Thump", 155, 0, 44), kick("Ray", 69, 2, 10),
      { name = "Sand", type = "Filter", ctls = { Freq = real(1810), Resonance = real(173) } },
      { name = "Cave", type = "Reverb", ctls = { Wet = real(29), Dry = real(230), Damp = real(144) } },
      { name = "FxBus", type = "Amplifier" } },
    routes = { { "Surf", "Sand" }, { "Sand", "FxBus" }, { "Cave", "FxBus" }, { "Glass", "Cave" }, { "Call", "Cave" },
      { "Sparks", "FxBus" }, { "Pulse", "FxBus" }, { "Thump", "FxBus" }, { "Ray", "FxBus" }, { "FxBus", "Output" } },
  },
  buses = { sfx = { module = "FxBus" } },
  elements = {
    sparks_gun  = { module = "Sparks", note = 63, vel = 0.21, duration = 0.017 },
    ray_gun     = { module = "Ray", note = 59, vel = 0.34, duration = 0.057 },
    pulse_enemy = { module = "Pulse", note = 44, vel = 0.28, duration = 0.07 },
    sparks_tap  = { module = "Sparks", note = 77, vel = 0.29, duration = 0.034 },
    ray_tap     = { module = "Ray", note = 45, vel = 0.22, duration = 0.035 },
    call        = { module = "Call", note = 42, vel = 0.43, duration = 0.088 },
    thump       = { module = "Thump", note = 32, vel = 0.94, duration = 0.23 },
    surf_boom   = { module = "Surf", note = 38, vel = 0.94, duration = 0.12 },
    sparks_boom = { module = "Sparks", note = 49, vel = 0.57, duration = 0.044 },
    pulse_dmg   = { module = "Pulse", note = 34, vel = 0.76, duration = 0.12 },
    surf_dmg    = { module = "Surf", note = 45, vel = 0.73, duration = 0.14 },
    thump_dmg   = { module = "Thump", note = 47, vel = 0.75, duration = 0.13 },
    surf_short  = { module = "Surf", note = 48, vel = 0.5, duration = 0.085 },
    surf_launch = { module = "Surf", note = 48, vel = 0.52, duration = 0.23 },
    glass       = { module = "Glass", note = 58, vel = 0.45, duration = 0.18 },
    pulse_boss  = { module = "Pulse", note = 39, vel = 0.64, duration = 0.3 },
    call_menu   = { module = "Call", note = 58, vel = 0.33, duration = 0.041 },
  },
  cues = {
    gun    = { { element = "ray_gun" }, { element = "sparks_gun" } },
    enemy  = { { element = "pulse_enemy" } },
    tap    = { { element = "sparks_tap" }, { element = "ray_tap" } },
    drop_down = { { element = "call", note = 54 }, { element = "call", note = 47, at = 0.057 }, { element = "call", note = 42, at = 0.114 } },
    drop_up   = { { element = "call", note = 42 }, { element = "call", note = 47, at = 0.057 }, { element = "call", note = 54, at = 0.114 } },
    boom   = { { element = "thump" }, { element = "surf_boom" }, { element = "sparks_boom" },
               { module = "Sand", ctl = "Freq", value = 3600, ramp = 0, back = 0.37, curve = "out", scaled = 0 } },
    pop    = { { element = "thump", vel = 0.53 }, { element = "surf_boom", vel = 0.53 }, { element = "sparks_boom", vel = 0.3021 },
               { module = "Sand", ctl = "Freq", value = 3600, ramp = 0, back = 0.37, curve = "out", scaled = 0 } },
    damage = { { element = "pulse_dmg" }, { element = "surf_dmg" }, { element = "thump_dmg" } },
    surf   = { { element = "surf_short" } },
    launch_surf = { { element = "surf_launch" } },
    wave   = { { element = "glass" } },
    menu   = { { element = "call_menu" } },
    phrase = { { element = "glass" } },
  },
}

local music = {
  version = 1,
  meta = { name = "Skipjack music", description = "station project" },
  graph = {
    scaled = "real",
    modules = { gen("Bass", 0, 124, 1, 8), gen("Lead", 2, 33, 1, 9, 138),
      gen("Pad", 1, 25, 26, 51, 110), gen("Ripple", 0, 74, 0, 11, 83),
      gen("Pilot", 5, 81, 9, 64), gen("Dust", 3, 23, 0, 2, 156),
      gen("Snare", 3, 56, 0, 9, 124), fm("Bells", 92, 51, 3, 43, 165),
      kick("Kick", 166, 2, 29), kick("Rim", 62, 0, 12),
      { name = "Foam", type = "Echo", ctls = { Delay = real(111), Feedback = real(80), Wet = real(62), Dry = real(238) } },
      { name = "Space", type = "Reverb", ctls = { Wet = real(36), Dry = real(230), Damp = real(166), Feedback = real(199) } },
      { name = "Depth", type = "Filter", ctls = { Freq = real(8060), Resonance = real(75) } },
      { name = "MusicBus", type = "Amplifier" } },
    routes = { { "Foam", "Space" }, { "Space", "Depth" }, { "Depth", "MusicBus" }, { "MusicBus", "Output" },
      { "Bass", "Depth" }, { "Kick", "Depth" }, { "Rim", "Depth" }, { "Dust", "Depth" }, { "Snare", "Depth" },
      { "Pad", "Space" }, { "Pilot", "Space" },
      { "Lead", "Foam" }, { "Ripple", "Foam" }, { "Bells", "Foam" } },
  },
  buses = { music = { module = "MusicBus" } },
  macros = {
    -- dive / underwater / menu filter: the target is the Depth cutoff in real controller units
    depth = { value = 8060, min = 0, max = 32768, smooth = 0,
      targets = { { module = "Depth", ctl = "Freq", unit = "real", from = 0, to = 32768 } } },
  },
}

return { fx = fx, music = music }

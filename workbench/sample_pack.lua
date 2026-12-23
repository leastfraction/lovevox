-- workbench/sample_pack.lua : the workbench's bundled sample pack. Edit and save it while the workbench runs.
-- Plain data only (sandboxed). Scales are written as { root =, kind = }.
return {
  version = 1,
  meta = { name = "Workbench sample", author = "lovevox", description = "buses, ducks, macros, elements, cues and snapshots" },

  graph = {
    scaled = "real",
    modules = {
      { name = "Chord", type = "Analog generator", ctls = { Volume = 60, Waveform = 2, Attack = 60, Release = 120 } },
      { name = "Bass", type = "Generator", ctls = { Volume = 70, Waveform = 1, Release = 60 } },
      { name = "MusicFilt", type = "Filter Pro", ctls = { Type = 0, Freq = 2000, Q = 8000, ["Roll-off"] = 1 } },
      { name = "MusicEQ", type = "EQ" },
      { name = "Space", type = "Reverb", ctls = { Wet = 30, Dry = 230, Damp = 140 } },
      { name = "MusicBus", type = "Amplifier" },
      { name = "Pad", type = "Analog generator", ctls = { Volume = 45, Waveform = 1, Attack = 400, Release = 400 } },
      { name = "AmbBus", type = "Amplifier" },
      { name = "Step", type = "Analog generator", ctls = { Volume = 110, Noise = 256, Attack = 0, Release = 35,
        Filter = 1, ["F.freq"] = 1400 } },
      { name = "SfxBus", type = "Amplifier" },
      { name = "Bell", type = "FM", ctls = { ["C.Volume"] = 80, ["C.Sustain"] = 0, ["C.Release"] = 400 } },
      { name = "BellBus", type = "Amplifier" },
      { name = "Voice", type = "Analog generator", ctls = { Volume = 70, Waveform = 3, Attack = 10, Release = 30 } },
      { name = "RadioBus", type = "Amplifier" },
      { name = "Blip", type = "FM", ctls = { ["C.Volume"] = 70, ["C.Sustain"] = 0, ["C.Release"] = 40 } },
      { name = "UiBus", type = "Amplifier" },
    },
    routes = {
      { "Chord", "MusicFilt" }, { "Bass", "MusicFilt" }, { "MusicFilt", "MusicEQ" }, { "MusicEQ", "Space" },
      { "Space", "MusicBus" }, { "MusicBus", "Output" },
      { "Pad", "AmbBus" }, { "AmbBus", "Output" },
      { "Step", "SfxBus" }, { "SfxBus", "Output" },
      { "Bell", "BellBus" }, { "BellBus", "Output" },
      { "Voice", "RadioBus" }, { "RadioBus", "Output" },
      { "Blip", "UiBus" }, { "UiBus", "Output" },
    },
  },

  buses = {
    music    = { module = "MusicBus" },
    ambience = { module = "AmbBus" },
    sfx      = { module = "SfxBus", budget = 4 },
    bell     = { module = "BellBus" },
    radio    = { module = "RadioBus" },
    ui       = { module = "UiBus", priority = 5 },
  },

  -- radio speaks: music and ambience dip, and the EQ Middle band of music is carved
  -- sfx hits: music dips a little while footsteps sound (activity ducking)
  ducks = {
    { source = "radio", targets = { "music", "ambience", { bus = "music", module = "MusicEQ", ctl = "Middle", amount = -8 } },
      amount = -10, attack = 0.05, hold = 0.25, release = 0.6 },
    { source = "sfx", targets = { "music" }, amount = -4, attack = 0.02, hold = 0.1, release = 0.3 },
  },

  macros = {
    brightness = { value = 0.55, smooth = 0.05, targets = {
      { module = "MusicFilt", ctl = "Freq", unit = "hz", from = 250, to = 8000, curve = "exp" },
      { module = "Bell", ctl = "M.Volume", unit = "real", from = 10, to = 100 },
    } },
    resonance = { value = 0.25, smooth = 0.05, targets = {
      { module = "MusicFilt", ctl = "Q", unit = "real", from = 0, to = 30000 },
    } },
    space = { value = 0.15, smooth = 0.1, targets = {
      { module = "Space", ctl = "Wet", unit = "real", from = 0, to = 180 },
    } },
    tone = { value = 0.5, smooth = 0.08, targets = {
      { module = "Chord", ctl = "Waveform", unit = "real", from = 0, to = 3 },
    } },
  },

  elements = {
    step   = { module = "Step", note = "C3", vel = 0.8, duration = 0.12, bus = "sfx",
               jitter = { pitch = 2, vel = 0.15, pan = 0.3 }, voices = 3 },
    chime  = { module = "Bell", degree = 5, scale = { root = "C5", kind = "majorPentatonic" }, vel = 0.7,
               duration = 1.2, bus = "bell", jitter = { vel = 0.1 } },
    voice  = { module = "Voice", note = "A3", vel = 0.75, duration = 0.16, bus = "radio", jitter = { pitch = 3 } },
    blip   = { module = "Blip", note = "C6", vel = 0.6, duration = 0.08, bus = "ui" },
  },

  cues = {
    footstep = { { element = "step" } },
    chime    = { { element = "chime" }, { emit = "chime" } },
    thunder  = {
      { element = "step", note = "C2", vel = 1.0 }, { emit = "flash" },
      { element = "step", note = "D2", at = 0.18 }, { element = "step", note = "C2", at = 0.4 },
    },
    radio_burst = {
      { element = "voice" }, { element = "voice", at = 0.2 }, { element = "voice", at = 0.38 },
      { element = "voice", at = 0.6 }, { element = "voice", at = 0.8 },
    },
    mood_night = { quant = "bar", steps = {
      { macro = "brightness", to = 0.2, seconds = 1.5 }, { macro = "space", to = 0.7, seconds = 1.5 },
      { emit = "mood", data = "night" },
    } },
    ui_blip = { { element = "blip" } },
  },

  snapshots = {
    soft_pad = { modules = { Pad = { { index = 1, name = "Volume", type = 1, v = 25, scaled = 0, min = 0, max = 256, offset = 0 } } } },
    full_pad = { modules = { Pad = { { index = 1, name = "Volume", type = 1, v = 70, scaled = 0, min = 0, max = 256, offset = 0 } } } },
  },
}

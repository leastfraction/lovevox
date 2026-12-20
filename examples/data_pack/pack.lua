-- examples/data_pack/pack.lua : a lovevox data pack. Edit and save it while the example runs.
-- It is plain data: no functions, no globals. Scales are written as { root =, kind = }.
return {
  version = 1,
  meta = { name = "Data pack demo", author = "lovevox", description = "buses, a duck, a filter brightness macro, elements and cues" },

  graph = {
    scaled = "real",
    modules = {
      { name = "Chord", type = "Analog generator", ctls = { Volume = 55, Waveform = 2, Attack = 80, Release = 200 } },
      { name = "MusicFilt", type = "Filter Pro", ctls = { Type = 0, Freq = 2000, Q = 18000, ["Roll-off"] = 1 } },
      { name = "MusicBus", type = "Amplifier" },
      { name = "Step", type = "Analog generator", ctls = { Volume = 110, Noise = 256, Attack = 0, Release = 35,
        Filter = 1, ["F.freq"] = 1400 } },
      { name = "SfxBus", type = "Amplifier" },
      { name = "Bell", type = "FM", ctls = { ["C.Volume"] = 80, ["C.Sustain"] = 0, ["C.Release"] = 400 } },
      { name = "BellBus", type = "Amplifier" },
      { name = "Voice", type = "Analog generator", ctls = { Volume = 70, Waveform = 3, Attack = 10, Release = 30 } },
      { name = "RadioBus", type = "Amplifier" },
    },
    routes = {
      { "Chord", "MusicFilt" }, { "MusicFilt", "MusicBus" }, { "MusicBus", "Output" },
      { "Step", "SfxBus" }, { "SfxBus", "Output" },
      { "Bell", "BellBus" }, { "BellBus", "Output" },
      { "Voice", "RadioBus" }, { "RadioBus", "Output" },
    },
  },

  buses = {
    music = { module = "MusicBus" },
    sfx   = { module = "SfxBus", budget = 4 },
    bell  = { module = "BellBus" },
    radio = { module = "RadioBus" },
  },

  ducks = {
    { source = "radio", targets = { "music" }, amount = -10, attack = 0.05, hold = 0.2, release = 0.5 },
  },

  macros = {
    brightness = {
      value = 0.6, smooth = 0.05,
      targets = {
        { module = "MusicFilt", ctl = "Freq", unit = "hz", from = 250, to = 8000, curve = "exp" },
        { module = "Bell", ctl = "M.Volume", from = 10, to = 100 },
      },
    },
  },

  elements = {
    step  = { module = "Step", note = "C3", vel = 0.8, duration = 0.12, bus = "sfx",
              jitter = { pitch = 2, vel = 0.15, pan = 0.3 } },
    chime = { module = "Bell", degree = 5, scale = { root = "C5", kind = "majorPentatonic" }, vel = 0.7,
              duration = 1.2, bus = "bell", jitter = { vel = 0.1 } },
    blip  = { module = "Voice", note = "A3", vel = 0.7, duration = 0.16, bus = "radio", jitter = { pitch = 3 } },
  },

  cues = {
    footstep = { { element = "step" } },
    chime    = { { element = "chime" } },
    radio_burst = {
      { element = "blip" }, { element = "blip", at = 0.2 }, { element = "blip", at = 0.38 },
      { element = "blip", at = 0.6 },
    },
  },
}

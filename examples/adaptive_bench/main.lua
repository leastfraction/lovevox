-- Adaptive & Mutate bench (v1.4 E5 + E6): adaptive music states, quantized vs. immediate switching,
-- radio key following with opt-in layer thinning, equal-power A/B sub-graph swaps, and drift/mutation.
-- From the repo root:  love examples/adaptive_bench
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
--
-- Three music layers, each with its own voice and rhythm, all in the key adaptive reports:
--   Pad   soft, low-passed analog chord (I - VI - IV - V), re-struck every half bar with a clean note-off
--         before the next chord; thins when the radio is tuned in (thinWithRadio)
--   Bass  punchy 8th-note groove (root, fifth, octave) with short notes; never thinned
--   Arp   staccato 16th-note arpeggio on two swappable legs: warm analog pluck or metallic FM bell
-- States: 1 Ambient (pad only), 2 Pulse (bass + arp groove, light pad), 3 Dream (lush pad, gentle bass,
-- shimmering arp through more echo and reverb).
-- Each layer row shows its target and effective gain and flashes the note(s) it actually strikes.

local function requireLib(name)
  local ok, m = pcall(require, name)
  if ok then return m end
  local base = love.filesystem.getSourceBaseDirectory()
  if base and base ~= "" then
    package.path = base .. "/?.lua;" .. base .. "/../?.lua;" .. package.path
  end
  return require(name)
end

local sunvox = requireLib("sunvox")
local clockMod = requireLib("sunvox.clock")
local outputMod = requireLib("sunvox.output")
local macrosMod = requireLib("sunvox.macros")
local cuesMod = requireLib("sunvox.cues")
local spaceMod = requireLib("sunvox.space")
local roamingMod = requireLib("sunvox.roaming")
local adaptiveMod = requireLib("sunvox.adaptive")
local mutateMod = requireLib("sunvox.mutate")
local overlayMod = requireLib("sunvox.overlay")

local proj, clock, out, ov, macros, cues, space, roam, radio, am, mut
local offline, status
local time = 0
local quantizeMode = "bar"
local currentSwap = "warm"
local visualDrift = 0
local visualWalk = 0
local log = {}
local arpStep = 0
local smokeFrames = nil

local STATIONS = {
  { id = "d",  freq = 88.5,  key = "D"  },
  { id = "am", freq = 96.0,  key = "Am" },
  { id = "f",  freq = 104.3, key = "F"  },
}

-- Live trigger feedback per layer: notes struck (with the beat they land on) and a decaying flash.
local hits = {
  pad  = { flash = 0, text = "-", beat = -1, pending = nil },
  bass = { flash = 0, text = "-", beat = -1, pending = nil },
  arp  = { flash = 0, text = "-", beat = -1, pending = nil },
}
local chordName = "-"

local function addLog(text)
  table.insert(log, 1, ("%5.2f  %s"):format(time, text))
  log[9] = nil
end

local function parseArgs(args)
  local off = false
  local frames = nil
  for i = 1, #(args or {}) do
    if args[i] == "--offline" then off = true end
    local n = tostring(args[i]):match("^%-%-smoke=(%d+)$")
    if n then frames = tonumber(n) end
  end
  return off, frames
end

local function libPath()
  local plat = sunvox.platform()
  if not plat then return nil end
  local rel = "libs/" .. plat.rel
  local base = love.filesystem.getSourceBaseDirectory() or ""
  for _, p in ipairs({ base .. "/../" .. rel, base .. "/" .. rel, rel }) do
    local f = io.open(p, "rb")
    if f then f:close(); return p end
  end
end

local runtimeErrors = {}
local function noteError(what, err)
  if #runtimeErrors < 20 then runtimeErrors[#runtimeErrors + 1] = what .. ": " .. tostring(err) end
end

local function stepAudio(dt)
  if clock then
    local ok, err = clock:update(dt)
    if not ok and err then noteError("clock", err) end
  end
  if cues then cues:update(dt) end
  local ok, err = sunvox.update(dt)
  if ok == nil and err then noteError("sunvox.update", err) end
end

local function buildProject()
  local modules = {
    -- Pad layer (opted-in to thinWithRadio): warm analog chord, slow-ish attack, low-passed, light reverb
    { name = "Pad", type = "Analog generator", ctls = {
        Volume = 140, Waveform = 0, Attack = 55, Release = 110, Sustain = 1, ["Exponential envelope"] = 1,
        Filter = 1, ["F.freq"] = 2000, ["F.resonance"] = 40, Polyphony = 6 } },
    { name = "PadVerb", type = "Reverb",    ctls = { Dry = 256, Wet = 70, Feedback = 170, Damp = 120 } },
    { name = "PadAmp",  type = "Amplifier", ctls = { Volume = 0 } },
    -- Bass layer (NOT opted-in to thinWithRadio): punchy low-passed saw, gated cleanly by durationBeats
    { name = "Bass", type = "Analog generator", ctls = {
        Volume = 145, Waveform = 2, Attack = 4, Release = 42, Sustain = 1, ["Exponential envelope"] = 1,
        Filter = 1, ["F.freq"] = 950, ["F.resonance"] = 320, ["F.envelope"] = 0, Polyphony = 2 } },
    { name = "BassAmp", type = "Amplifier", ctls = { Volume = 0 } },
    -- Arp / Lead A/B Swap legs (Warm Analog pluck vs Metallic FM bell) -> Filter + Echo + Reverb -> ArpAmp
    { name = "WarmSyn", type = "Analog generator", ctls = {
        Volume = 135, Waveform = 2, Attack = 2, Release = 45, Sustain = 1, ["Exponential envelope"] = 1,
        Filter = 1, ["F.freq"] = 3600, ["F.resonance"] = 160, ["F.envelope"] = 0, Polyphony = 3 } },
    { name = "WarmLeg", type = "Amplifier",        ctls = { Volume = 256 } },
    { name = "FMSyn",   type = "FM", ctls = {
        ["C.Volume"] = 95, ["M.Volume"] = 140, ["C.Freq ratio"] = 1, ["M.Freq ratio"] = 3,
        ["C.Attack"] = 0, ["C.Decay"] = 95, ["C.Sustain"] = 0, ["C.Release"] = 65,
        ["M.Attack"] = 0, ["M.Decay"] = 55, ["M.Sustain"] = 0, ["M.Release"] = 45, Polyphony = 3 } },
    { name = "FMLeg",   type = "Amplifier",        ctls = { Volume = 0 } },
    { name = "LeadFlt", type = "Filter",           ctls = { Freq = 5200, Resonance = 200 } },
    { name = "LeadEcho",type = "Echo",             ctls = { Dry = 256, Wet = 56, Feedback = 96, Delay = 83 } },
    { name = "LeadVerb",type = "Reverb",           ctls = { Dry = 256, Wet = 30, Feedback = 180, Damp = 90 } },
    { name = "ArpAmp",  type = "Amplifier",        ctls = { Volume = 0 } },
    -- Stinger chime
    { name = "Stinger", type = "FM", ctls = { ["C.Volume"] = 135, ["M.Volume"] = 85, ["C.Sustain"] = 0,
        ["C.Decay"] = 200, ["C.Release"] = 140, ["M.Sustain"] = 0, ["M.Decay"] = 120 } },
    -- Carried radio static + station voices (band-limited square, a short broadcast jingle, not a drone)
    { name = "Static",    type = "Generator",  ctls = { Volume = 35, Waveform = 4, Attack = 0, Release = 0, Sustain = 1 } },
    { name = "StaticFlt", type = "Filter Pro", ctls = { Type = 0, Freq = 3200 } },
    { name = "StaticAmp", type = "Amplifier",  ctls = { Volume = 0 } },
    { name = "RadioBand", type = "Filter Pro", ctls = { Type = 2, Freq = 1500 } },
  }
  local routes = {
    { "Pad", "PadVerb" }, { "PadVerb", "PadAmp" }, { "PadAmp", "Output" },
    { "Bass", "BassAmp" }, { "BassAmp", "Output" },
    { "WarmSyn", "WarmLeg" }, { "WarmLeg", "LeadFlt" },
    { "FMSyn", "FMLeg" }, { "FMLeg", "LeadFlt" },
    { "LeadFlt", "LeadEcho" }, { "LeadEcho", "LeadVerb" }, { "LeadVerb", "ArpAmp" }, { "ArpAmp", "Output" },
    { "Stinger", "Output" },
    { "Static", "StaticFlt" }, { "StaticFlt", "StaticAmp" }, { "StaticAmp", "Output" },
    { "RadioBand", "Output" },
  }
  for _, s in ipairs(STATIONS) do
    local src, amp = "St " .. s.id, "StAmp " .. s.id
    modules[#modules + 1] = { name = src, type = "Generator", ctls = { Volume = 95, Waveform = 2, Attack = 4, Release = 30, Sustain = 0 } }
    modules[#modules + 1] = { name = amp, type = "Amplifier", ctls = { Volume = 0 } }
    routes[#routes + 1] = { src, amp }
    routes[#routes + 1] = { amp, "RadioBand" }
  end
  proj = assert(sunvox.new())
  proj:buildGraph({ scaled = "real", modules = modules, routes = routes })
end

-- Record a strike for the visual flash. Scheduled from everyAhead, which runs up to one lookahead
-- before the beat, so the flash itself waits until the clock reaches that beat (see updateHits).
local function strike(layer, beat, notes)
  local names = {}
  for i, n in ipairs(notes) do names[i] = sunvox.noteName(n) end
  hits[layer].pending = { beat = beat, text = table.concat(names, " ") }
end

local function updateHits(dt)
  local now = clock and clock:getBeat() or 0
  for _, h in pairs(hits) do
    if h.pending and now >= h.pending.beat - 1e-6 then
      h.text, h.beat, h.flash = h.pending.text, h.pending.beat, 1
      if h.pending.chord then chordName = h.pending.chord end
      h.pending = nil
    end
    h.flash = math.max(0, h.flash - dt * 3.2)
  end
end

local PROGRESSION = {   -- I - VI - IV - V, one chord per half bar
  { name = "I",  degrees = { 1, 3, 5 } },
  { name = "VI", degrees = { 6, 8, 10 } },
  { name = "IV", degrees = { 4, 6, 8 } },
  { name = "V",  degrees = { 5, 7, 9 } },
}
local BASS_STEPS = {   -- 8th notes: degree, accent
  { 1, true }, { 1, false }, { 5, false }, { 1, false }, { 8, true }, { 5, false }, { 1, false }, { 7, false },
}
local ARP_STEPS = { 1, 3, 5, 8, 10, 8, 5, 3,  2, 5, 7, 9, 7, 5, 3, 2 }
local STATION_JINGLE = {   -- 8th notes, degrees in the station's own key; 0 = rest
  d  = { 1, 3, 5, 3, 6, 5, 3, 0 },
  am = { 5, 0, 3, 5, 0, 8, 7, 5 },
  f  = { 1, 1, 0, 5, 4, 0, 3, 0 },
}

local function buildSubsystems()
  macros = macrosMod.new()
  clock = assert(clockMod.new(proj, { bpm = 108, beatsPerBar = 4, lookahead = 0.1 }))
  cues = cuesMod.new{ proj = proj, clock = clock }
  cues:defineElement("chime", { module = "Stinger", note = "E5", vel = 0.75, duration = 0.5 })
  cues:defineCue("state_stinger", {
    { element = "chime", at = 0 },
    { fn = function()
      local sc = am and am:getScale(5)
      if sc then
        proj:note("Stinger", sc:getNote(5), 0.65)
      end
    end, at = 0.09 },
  })

  space = spaceMod.new(proj, { mode = "graph", smoothing = 0.1 })
  space:addNode("studio", { reception = 1.0, key = "C" })
  space:setLocation("studio")

  roam = roamingMod.new(space, { macros = macros })
  radio = roam:addRadio("radio", {
    stations = STATIONS, station = "d", on = true, smoothing = 0.08, keyThreshold = 0.35,
    staticTarget = { module = "StaticAmp", ctl = "Volume", min = 0, max = 140 },
    onUpdate = function(st)
      for _, s in ipairs(STATIONS) do
        local v = (st.station == s.id and st.on) and st.signal_clarity or 0
        proj:setBase("StAmp " .. s.id, "Volume", math.floor(v * 200 + 0.5), { scaled = 0 })
      end
    end,
  })

  am = adaptiveMod.new(proj, {
    clock = clock, macros = macros, cues = cues, defaultFade = 0.5, defaultQuantize = quantizeMode,
    onKeyChange = function(k) addLog("Key -> " .. k.raw .. " (" .. k.root .. " " .. k.scale .. ")") end,
    onStateChange = function(from, to)
      addLog("State: " .. tostring(from or "-") .. " -> " .. to)
    end,
  })
  am:addLayer("pad",  { module = "PadAmp",  ctl = "Volume", min = 0, max = 230, thinWithRadio = 0.65 })
  am:addLayer("bass", { module = "BassAmp", ctl = "Volume", min = 0, max = 240 }) -- opt-in: NOT thinned!
  am:addLayer("arp",  { module = "ArpAmp",  ctl = "Volume", min = 0, max = 230, thinWithRadio = 0.25 })

  am:addState("ambient", { layers = { pad = 0.95, bass = 0.00, arp = 0.00 }, stinger = "state_stinger" })
  am:addState("pulse",   { layers = { pad = 0.30, bass = 0.95, arp = 0.90 }, stinger = "state_stinger" })
  am:addState("dream",   { layers = { pad = 0.85, bass = 0.45, arp = 0.85 }, stinger = "state_stinger" })

  am:setKey("D")
  am:followRadio(radio, { keyThreshold = 0.35 })
  am:setState("ambient", { quantize = "immediate", fade = 0.2, stinger = false })

  mut = mutateMod.new(proj, { seed = 2026, macros = macros, drift = 0.2, defaultFade = 0.75 })
  mut:addSwap("lead", {
    variants = {
      warm = { module = "WarmLeg", ctl = "Volume", min = 0, max = 256 },
      fm   = { module = "FMLeg",   ctl = "Volume", min = 0, max = 256 },
    },
    initial = "warm",
    curve = "equal_power",
    onComplete = function(_, active) addLog("Swap settled on " .. active) end,
  })
  mut:addParam("cutoff", {
    module = "LeadFlt", ctl = "Freq", base = 5200, min = 1200, max = 9500, span = 3200, rate = 0.45, tag = "tone",
  })
  mut:addParam("reso", {
    module = "LeadFlt", ctl = "Resonance", base = 200, min = 60, max = 1000, span = 400, rate = 0.3, tag = "tone",
  })
  mut:addParam("echoWet", {
    module = "LeadEcho", ctl = "Wet", base = 56, min = 10, max = 200, span = 80, rate = 0.25, tag = "space",
  })
  mut:addDriftTarget(function(d, w)
    visualDrift = d
    visualWalk = w
  end)

  -- Pad: one chord per half bar, released before the next chord starts so voices never pile up.
  local half = 0
  clock:everyAhead(2, function(_, _, beat)   -- every half bar (2 beats)
    local sc = am:getScale(3)
    if not sc then return end
    local chord = PROGRESSION[(half % #PROGRESSION) + 1]
    half = half + 1
    local notes = {}
    for _, d in ipairs(chord.degrees) do
      local n = sc:getNote(d)
      notes[#notes + 1] = n
      clock:at(beat, { module = "Pad", note = n, vel = 0.6, durationBeats = 1.8 })
    end
    strike("pad", beat, notes)
    hits.pad.pending.chord = chord.name
  end)

  -- Bass: bouncy 8-step 8th-note groove, short notes.
  local bstep = 0
  clock:everyAhead("1/8", function(_, _, beat)
    local sc = am:getScale(2)
    local s = BASS_STEPS[(bstep % #BASS_STEPS) + 1]
    bstep = bstep + 1
    if not sc then return end
    local n = sc:getNote(s[1])
    clock:at(beat, { module = "Bass", note = n, vel = s[2] and 0.95 or 0.72, durationBeats = 0.38 })
    strike("bass", beat, { n })
  end)

  -- Arp: staccato 16th notes on both swap legs; the leg amplifiers crossfade between them.
  clock:everyAhead("1/16", function(_, _, beat)
    local sc = am:getScale(4)
    local d = ARP_STEPS[(arpStep % #ARP_STEPS) + 1]
    arpStep = arpStep + 1
    if not sc then return end
    local n = sc:getNote(d)
    local accent = (arpStep % 4 == 1) and 0.8 or 0.62
    clock:at(beat, { module = "WarmSyn", note = n, vel = accent, durationBeats = 0.18 })
    clock:at(beat, { module = "FMSyn",   note = n, vel = accent, durationBeats = 0.18 })
    strike("arp", beat, { n })
  end)

  -- Radio stations: each plays its own short jingle in its own key (square wave, band-limited).
  local rstep = 0
  local stationScales = {}
  for _, s in ipairs(STATIONS) do
    local k = adaptiveMod.parseKey(s.key)
    stationScales[s.id] = requireLib("sunvox.music").newScale(k.root .. "4", k.scale)
  end
  clock:everyAhead("1/8", function(_, _, beat)
    local i = (rstep % 8) + 1
    rstep = rstep + 1
    for _, s in ipairs(STATIONS) do
      local d = STATION_JINGLE[s.id][i]
      if d and d > 0 then
        clock:at(beat, { module = "St " .. s.id, note = stationScales[s.id]:getNote(d), vel = 0.7, durationBeats = 0.4 })
      end
    end
  end)
  clock:start()

  proj:note("Static", "C4", 0.75)
end

function love.load(args)
  offline, smokeFrames = parseArgs(args)
  if not sunvox.isInitialized() then
    local ok, err = sunvox.init{ offline = true, freq = 48000, libpath = libPath() }
    if not ok then
      status = tostring(err)
      if smokeFrames then love.event.quit(1) end
      return
    end
  end
  buildProject()
  buildSubsystems()
  if not offline then
    local o, err = outputMod.new{
      sampleRate = 48000, block = 480, buffers = 7, limiter = true,
      onBlock = function(bs) stepAudio(bs) end,
    }
    if o then
      out = o
    else
      offline = true
      status = "Audio output unavailable; running offline: " .. tostring(err)
      if smokeFrames then love.event.quit(1); return end
    end
  end
  ov = overlayMod.new{
    proj = proj, clock = clock, output = out, macros = macros, cues = cues,
    roaming = roam, adaptive = am, mutate = mut,
    visible = true, x = 610, y = 12, width = 378, title = "adaptive bench",
  }
end

-- Dream state: more echo and reverb on the arp. Smoothed so the change is gradual; drift/mutation still
-- owns LeadEcho Wet, so dream adds on top through the reverb and a wet floor.
local dreamWet, lastDreamWet = 0, nil
local function updateDream(dt)
  local target = (am:getState() == "dream") and 1 or 0
  dreamWet = dreamWet + (target - dreamWet) * math.min(1, dt * 2.5)
  local wet = math.floor(30 + dreamWet * 110 + 0.5)
  if wet ~= lastDreamWet then
    lastDreamWet = wet
    proj:setBase("LeadVerb", "Wet", wet, { scaled = 0 })
    proj:setBase("PadVerb", "Wet", math.floor(70 + dreamWet * 60 + 0.5), { scaled = 0 })
  end
end

function love.update(dt)
  if not proj then return end
  dt = math.min(dt, 0.05)
  time = time + dt
  space:update(dt)
  roam:update(dt)
  am:update(dt)
  mut:update(dt)
  macros:update(dt)
  updateDream(dt)
  if out then
    local ok, err = out:update()
    if ok == nil and err then noteError("output", err) end
  else
    stepAudio(dt)
    sunvox.render(math.max(1, math.floor(48000 * dt + 0.5)))
  end
  updateHits(dt)
  if ov then ov:update(dt) end
  if smokeFrames then
    smokeFrames = smokeFrames - 1
    if smokeFrames == 6 then love.keypressed("2") end
    if smokeFrames == 5 then love.keypressed("s") end
    if smokeFrames == 4 then love.keypressed("m") end
    if smokeFrames == 3 then love.keypressed("8") end
    if smokeFrames == 2 then love.keypressed("up") end
    if smokeFrames == 1 then love.keypressed("r") end
    if smokeFrames <= 0 then
      local rendered = out and out:getRenderTime() or 0
      -- an --offline smoke run has no D0 output to check; a live run must have rendered blocks
      local bad = #runtimeErrors > 0 or (not offline and (out == nil or rendered <= 0))
      if #runtimeErrors > 0 then print("adaptive bench smoke errors: " .. table.concat(runtimeErrors, " | ")) end
      if out and rendered <= 0 then print("adaptive bench smoke: D0 produced no blocks") end
      love.event.quit(bad and 1 or 0)
    end
  end
end

function love.keypressed(key)
  if ov and ov:keypressed(key) then return end
  if key == "escape" then love.event.quit(); return end
  if not proj then return end
  if key == "1" then am:setState("ambient", { quantize = quantizeMode })
  elseif key == "2" then am:setState("pulse", { quantize = quantizeMode })
  elseif key == "3" then am:setState("dream", { quantize = quantizeMode })
  elseif key == "q" then
    quantizeMode = (quantizeMode == "bar") and "immediate" or "bar"
    addLog("Quantize mode: " .. quantizeMode)
  elseif key == "left" then radio:setFreq(radio:getState().freq - 0.2)
  elseif key == "right" then radio:setFreq(radio:getState().freq + 0.2)
  elseif key == "7" then radio:tune("d")
  elseif key == "8" then radio:tune("am")
  elseif key == "9" then radio:tune("f")
  elseif key == "p" then
    local on = radio:togglePower()
    addLog("Radio " .. (on and "ON" or "OFF"))
  elseif key == "s" then
    currentSwap = (currentSwap == "warm") and "fm" or "warm"
    mut:swapTo("lead", currentSwap)
    addLog("Swapping lead -> " .. currentSwap)
  elseif key == "up" then
    mut:setDrift(math.min(1, mut:getDrift() + 0.1))
  elseif key == "down" then
    mut:setDrift(math.max(0, mut:getDrift() - 0.1))
  elseif key == "m" then
    mut:mutate()
    addLog("Seeded mutation burst #" .. tostring(mut:getTelemetry().mutations))
  elseif key == "r" then
    mut:resetParams()
    addLog("Parameters reset to base")
  end
end

local function drawBar(x, y, w, h, frac, col)
  love.graphics.setColor(0.18, 0.2, 0.25, 1)
  love.graphics.rectangle("fill", x, y, w, h, 3, 3)
  love.graphics.setColor(col)
  love.graphics.rectangle("fill", x, y, w * math.max(0, math.min(1, frac)), h, 3, 3)
end

local LAYER_COLOUR = {
  pad = { 0.45, 0.85, 0.6, 1 }, bass = { 0.95, 0.7, 0.35, 1 }, arp = { 0.6, 0.75, 1.0, 1 },
}
local LAYER_DESC = {
  pad = "chord", bass = "groove", arp = "melody",
}

function love.draw()
  local bgR = 0.07 + 0.08 * visualDrift + 0.03 * visualWalk
  local bgG = 0.08 + 0.04 * (1 - visualDrift)
  local bgB = 0.12 + 0.10 * visualDrift - 0.03 * visualWalk
  love.graphics.clear(bgR, bgG, bgB, 1)

  -- Drift-reactive background rings (audio + visuals drifting in lockstep)
  love.graphics.push()
  local cx, cy = 300, 400
  for i = 1, 5 do
    local rad = 60 + i * 42 + visualWalk * 26 * i * 0.3
    local rot = time * (0.2 + visualDrift * 0.8) * (i % 2 == 0 and 1 or -1)
    love.graphics.setColor(0.35 + 0.4 * visualDrift, 0.65 - 0.2 * visualDrift, 0.85, 0.14)
    love.graphics.circle("line", cx + math.cos(rot) * 18 * visualDrift, cy + math.sin(rot) * 18 * visualDrift, rad)
  end
  love.graphics.pop()

  if status then
    love.graphics.setColor(1, 0.75, 0.4, 1)
    love.graphics.print(status, 20, 20)
  end
  if not proj then return end

  local x, y = 24, 20
  love.graphics.setColor(0.92, 0.94, 0.98, 1)
  love.graphics.print("lovevox  Adaptive & Mutate bench (E5 + E6)", x, y)
  y = y + 24

  local ad = am:getTelemetry()
  local sw = mut:getSwap("lead")
  local rs = radio:getState()

  love.graphics.setColor(0.6, 0.82, 1, 1)
  love.graphics.print(("ADAPTIVE  state: %s%s   quantize: %s   key: %s   chord: %s"):format(
    tostring(ad.state or "-"),
    ad.pendingState and (" -> " .. ad.pendingState .. " (pending)") or "",
    quantizeMode, tostring(ad.key or "-"), chordName), x, y)
  y = y + 20
  love.graphics.setColor(0.55, 0.6, 0.68, 1)
  love.graphics.print("  layer        target  effective                  gain      last note struck", x, y)
  y = y + 18
  for _, l in ipairs(ad.layers) do
    local h = hits[l.id]
    local col = LAYER_COLOUR[l.id] or { 0.8, 0.8, 0.8, 1 }
    local thinned = l.thinWithRadio > 0 and l.effectiveGain < l.gain - 0.01
    local silent = l.targetGain < 0.01
    love.graphics.setColor(silent and 0.5 or 0.9, silent and 0.53 or 0.92, silent and 0.58 or 0.95, 1)
    love.graphics.print(("%-5s %-6s %4.2f    %4.2f %-9s"):format(l.id, LAYER_DESC[l.id] or "", l.targetGain, l.effectiveGain,
      thinned and "(thinned)" or (silent and "(off)" or "")), x, y)
    drawBar(x + 215, y + 3, 100, 10, l.effectiveGain, col)
    -- target marker
    love.graphics.setColor(1, 1, 1, 0.85)
    local mx = x + 215 + 100 * math.max(0, math.min(1, l.targetGain))
    love.graphics.rectangle("fill", mx - 1, y + 1, 2, 14)
    -- trigger flash + last note name
    local fx = x + 330
    local f = h and h.flash or 0
    local audible = l.effectiveGain > 0.02
    local glow = audible and f or f * 0.25
    love.graphics.setColor(col[1], col[2], col[3], 0.18 + 0.82 * glow)
    love.graphics.circle("fill", fx + 7, y + 8, 6)
    love.graphics.setColor(0.9, 0.92, 0.95, audible and (0.55 + 0.45 * f) or 0.4)
    love.graphics.print((h and h.text or "-") .. (audible and "" or "  (layer off)"), fx + 20, y)
    y = y + 20
  end

  y = y + 12
  love.graphics.setColor(0.6, 0.82, 1, 1)
  love.graphics.print(("RADIO     %s   %.1f MHz   station: %s   clarity: %.2f   key: %s"):format(
    rs.on and "ON" or "OFF", rs.freq, tostring(rs.station or "-"), rs.signal_clarity, tostring(rs.key or "-")), x, y)
  y = y + 20
  drawBar(x, y, 520, 10, rs.signal_clarity, { 0.45, 0.72, 0.98, 1 })
  y = y + 24

  love.graphics.setColor(0.6, 0.82, 1, 1)
  love.graphics.print(("SWAP      lead: %s (%s)   curve: %s%s"):format(
    sw.active, sw.active == "fm" and "metallic FM bell" or "warm analog pluck", sw.curve,
    sw.fading and ("  fading " .. ("%.0f%%"):format(sw.progress * 100)) or ""), x, y)
  y = y + 22
  love.graphics.setColor(0.86, 0.88, 0.92, 1)
  love.graphics.print(("warm    %.2f"):format(sw.gains.warm), x, y)
  drawBar(x + 110, y + 3, 410, 10, sw.gains.warm, { 0.95, 0.65, 0.3, 1 })
  y = y + 20
  love.graphics.setColor(0.86, 0.88, 0.92, 1)
  love.graphics.print(("fm      %.2f"):format(sw.gains.fm), x, y)
  drawBar(x + 110, y + 3, 410, 10, sw.gains.fm, { 0.55, 0.75, 1.0, 1 })
  y = y + 26

  local mu = mut:getTelemetry()
  love.graphics.setColor(0.6, 0.82, 1, 1)
  love.graphics.print(("MUTATE    drift: %.2f   walk: %+.2f   bursts: %d"):format(
    mu.drift, mu.driftWalk, mu.mutations), x, y)
  y = y + 20
  drawBar(x, y, 520, 10, mu.drift, { 0.92, 0.52, 0.32, 1 })
  y = y + 22

  local cut = mut:getParam("cutoff")
  local res = mut:getParam("reso")
  local ech = mut:getParam("echoWet")
  love.graphics.setColor(0.8, 0.84, 0.9, 1)
  love.graphics.print(("  cutoff: %4.0f Hz   reso: %4.0f   echoWet: %3.0f"):format(cut.value, res.value, ech.value), x, y)
  y = y + 26

  love.graphics.setColor(0.55, 0.62, 0.7, 1)
  love.graphics.print("1/2/3 State   Q Bar/Imm   Left/Right/7/8/9 Radio   P Power   S Swap   Up/Down Drift   M Mutate   R Reset   F3 HUD", x, y)
  y = y + 24

  love.graphics.setColor(0.75, 0.78, 0.84, 1)
  for _, line in ipairs(log) do
    love.graphics.print(line, x, y)
    y = y + 18
  end

  if ov then ov:draw() end
end

function love.quit()
  if out then out:close(); out = nil end
  if proj then proj:close(); proj = nil end
end

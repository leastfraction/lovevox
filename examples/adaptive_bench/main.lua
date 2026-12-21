-- Adaptive & Mutate bench (v1.4 E5 + E6): adaptive music states, quantized vs. immediate switching,
-- radio key following with opt-in layer thinning, equal-power A/B sub-graph swaps, and drift/mutation.
-- From the repo root:  love examples/adaptive_bench
-- Add --offline when the machine has no audio device (audio is rendered and discarded).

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

local function stepAudio(dt)
  if clock then clock:update(dt) end
  if cues then cues:update(dt) end
  sunvox.update(dt)
end

local function buildProject()
  local modules = {
    -- Pad layer (opted-in to thinWithRadio)
    { name = "Pad",    type = "Generator", ctls = { Volume = 65, Waveform = 1, Attack = 200, Release = 260, Sustain = 1 } },
    { name = "PadAmp", type = "Amplifier", ctls = { Volume = 0 } },
    -- Bass layer (NOT opted-in to thinWithRadio)
    { name = "Bass",    type = "Generator", ctls = { Volume = 78, Waveform = 2, Attack = 10, Release = 90, Sustain = 0 } },
    { name = "BassAmp", type = "Amplifier", ctls = { Volume = 0 } },
    -- Arp / Lead A/B Swap legs (Warm Analog vs Metallic FM) -> Shared Filter + Echo -> ArpAmp
    { name = "WarmSyn", type = "Analog generator", ctls = { Volume = 80, Waveform = 2, Attack = 8, Release = 120, Sustain = 0 } },
    { name = "WarmLeg", type = "Amplifier",        ctls = { Volume = 256 } },
    { name = "FMSyn",   type = "FM",               ctls = { ["C.Volume"] = 85, ["M.Volume"] = 95, ["C.Sustain"] = 0, ["C.Release"] = 110 } },
    { name = "FMLeg",   type = "Amplifier",        ctls = { Volume = 0 } },
    { name = "LeadFlt", type = "Filter",           ctls = { Freq = 4200, Resonance = 280 } },
    { name = "LeadEcho",type = "Echo",             ctls = { Dry = 256, Wet = 64, Feedback = 90 } },
    { name = "ArpAmp",  type = "Amplifier",        ctls = { Volume = 0 } },
    -- Stinger chime
    { name = "Stinger", type = "FM",               ctls = { ["C.Volume"] = 95, ["C.Sustain"] = 0, ["C.Release"] = 140 } },
    -- Carried radio static + station tones
    { name = "Static",    type = "Generator",  ctls = { Volume = 35, Waveform = 4, Attack = 0, Release = 0, Sustain = 1 } },
    { name = "StaticFlt", type = "Filter Pro", ctls = { Type = 0, Freq = 3200 } },
    { name = "StaticAmp", type = "Amplifier",  ctls = { Volume = 0 } },
  }
  local routes = {
    { "Pad", "PadAmp" }, { "PadAmp", "Output" },
    { "Bass", "BassAmp" }, { "BassAmp", "Output" },
    { "WarmSyn", "WarmLeg" }, { "WarmLeg", "LeadFlt" },
    { "FMSyn", "FMLeg" }, { "FMLeg", "LeadFlt" },
    { "LeadFlt", "LeadEcho" }, { "LeadEcho", "ArpAmp" }, { "ArpAmp", "Output" },
    { "Stinger", "Output" },
    { "Static", "StaticFlt" }, { "StaticFlt", "StaticAmp" }, { "StaticAmp", "Output" },
  }
  for _, s in ipairs(STATIONS) do
    local src, amp = "St " .. s.id, "StAmp " .. s.id
    modules[#modules + 1] = { name = src, type = "Generator", ctls = { Volume = 40, Waveform = 0, Attack = 40, Release = 40, Sustain = 1 } }
    modules[#modules + 1] = { name = amp, type = "Amplifier", ctls = { Volume = 0 } }
    routes[#routes + 1] = { src, amp }
    routes[#routes + 1] = { amp, "Output" }
  end
  proj = assert(sunvox.new())
  proj:buildGraph({ scaled = "real", modules = modules, routes = routes })
end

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
        proj:setBase("StAmp " .. s.id, "Volume", math.floor(v * 180 + 0.5), { scaled = 0 })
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

  am:addState("ambient", { layers = { pad = 0.95, bass = 0.45, arp = 0.25 }, stinger = "state_stinger" })
  am:addState("pulse",   { layers = { pad = 0.45, bass = 1.00, arp = 0.90 }, stinger = "state_stinger" })
  am:addState("dream",   { layers = { pad = 1.00, bass = 0.20, arp = 0.75 }, stinger = "state_stinger" })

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
    module = "LeadFlt", ctl = "Freq", base = 4200, min = 900, max = 9500, span = 3400, rate = 0.45, tag = "tone",
  })
  mut:addParam("reso", {
    module = "LeadFlt", ctl = "Resonance", base = 280, min = 60, max = 1100, span = 420, rate = 0.3, tag = "tone",
  })
  mut:addParam("echoWet", {
    module = "LeadEcho", ctl = "Wet", base = 64, min = 10, max = 200, span = 90, rate = 0.25, tag = "space",
  })
  mut:addDriftTarget(function(d, w)
    visualDrift = d
    visualWalk = w
  end)

  -- Generative musical bed driven by the active key from adaptive!
  local ARP_DEGREES = { 1, 3, 5, 6, 5, 3, 2, 5 }
  clock:everyAhead("bar", function(_, _, beat)
    local sc = am:getScale(3)
    if sc then
      clock:at(beat, { module = "Pad", note = sc:getNote(1), vel = 0.65, durationBeats = 3.9 })
      clock:at(beat, { module = "Pad", note = sc:getNote(5), vel = 0.50, durationBeats = 3.9 })
    end
  end)
  clock:everyAhead("beat", function(step, _, beat)
    local sc = am:getScale(2)
    if sc then
      local deg = (step % 4 == 1) and 1 or ((step % 4 == 3) and 5 or 3)
      clock:at(beat, { module = "Bass", note = sc:getNote(deg), vel = 0.8, durationBeats = 0.75 })
    end
  end)
  clock:everyAhead("1/8", function(_, _, beat)
    local sc = am:getScale(4)
    if sc then
      arpStep = (arpStep % #ARP_DEGREES) + 1
      local n = sc:getNote(ARP_DEGREES[arpStep])
      -- Play both legs; equal-power swap amplifiers crossfade seamlessly between them.
      clock:at(beat, { module = "WarmSyn", note = n, vel = 0.72, durationBeats = 0.4 })
      clock:at(beat, { module = "FMSyn",   note = n, vel = 0.72, durationBeats = 0.4 })
    end
  end)
  clock:start()

  local NOTES = { d = "D4", am = "A3", f = "F4" }
  for _, s in ipairs(STATIONS) do proj:note("St " .. s.id, NOTES[s.id], 0.75) end
  proj:note("Static", "C4", 0.75)
end

function love.load(args)
  offline, smokeFrames = parseArgs(args)
  if not sunvox.isInitialized() then
    local ok, err = sunvox.init{ offline = true, freq = 48000, libpath = libPath() }
    if not ok then status = tostring(err); return end
  end
  buildProject()
  buildSubsystems()
  if not offline then
    local ok, o = pcall(outputMod.new, { rate = 48000, limiter = true, step = stepAudio })
    if ok then out = o else offline = true; status = "Audio output unavailable; running offline: " .. tostring(o) end
  end
  ov = overlayMod.new{
    proj = proj, clock = clock, output = out, macros = macros, cues = cues,
    roaming = roam, adaptive = am, mutate = mut,
    visible = true, x = 610, y = 12, width = 378, title = "adaptive bench",
  }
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
  if out then
    out:update()
  else
    stepAudio(dt)
    sunvox.render(math.max(1, math.floor(48000 * dt + 0.5)))
  end
  if ov then ov:update(dt) end
  if smokeFrames then
    smokeFrames = smokeFrames - 1
    if smokeFrames == 6 then love.keypressed("2") end
    if smokeFrames == 5 then love.keypressed("s") end
    if smokeFrames == 4 then love.keypressed("m") end
    if smokeFrames == 3 then love.keypressed("8") end
    if smokeFrames == 2 then love.keypressed("up") end
    if smokeFrames == 1 then love.keypressed("r") end
    if smokeFrames <= 0 then love.event.quit(0) end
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

function love.draw()
  local bgR = 0.07 + 0.08 * visualDrift + 0.03 * visualWalk
  local bgG = 0.08 + 0.04 * (1 - visualDrift)
  local bgB = 0.12 + 0.10 * visualDrift - 0.03 * visualWalk
  love.graphics.clear(bgR, bgG, bgB, 1)

  -- Drift-reactive background rings (audio + visuals drifting in lockstep)
  love.graphics.push()
  local cx, cy = 300, 350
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

  local x, y = 24, 24
  love.graphics.setColor(0.92, 0.94, 0.98, 1)
  love.graphics.print("lovevox  Adaptive & Mutate bench (E5 + E6)", x, y)
  y = y + 26

  local ad = am:getTelemetry()
  local sw = mut:getSwap("lead")
  local rs = radio:getState()

  love.graphics.setColor(0.6, 0.82, 1, 1)
  love.graphics.print(("ADAPTIVE  state: %s%s   quantize: %s   key: %s"):format(
    tostring(ad.state or "-"),
    ad.pendingState and (" -> " .. ad.pendingState .. " (pending)") or "",
    quantizeMode, tostring(ad.key or "-")), x, y)
  y = y + 22
  for _, l in ipairs(ad.layers) do
    local tag = l.thinWithRadio > 0 and ("  (thin " .. ("%.0f%%"):format(l.thinWithRadio * 100) .. ")") or ""
    love.graphics.setColor(0.86, 0.88, 0.92, 1)
    love.graphics.print(("%-6s  eff %.2f  base %.2f%s"):format(l.id, l.effectiveGain, l.gain, tag), x, y)
    drawBar(x + 280, y + 3, 240, 10, l.effectiveGain, { 0.4, 0.85, 0.55, 1 })
    y = y + 20
  end

  y = y + 14
  love.graphics.setColor(0.6, 0.82, 1, 1)
  love.graphics.print(("RADIO     %s   %.1f MHz   station: %s   clarity: %.2f   key: %s"):format(
    rs.on and "ON" or "OFF", rs.freq, tostring(rs.station or "-"), rs.signal_clarity, tostring(rs.key or "-")), x, y)
  y = y + 20
  drawBar(x, y, 520, 10, rs.signal_clarity, { 0.45, 0.72, 0.98, 1 })
  y = y + 26

  love.graphics.setColor(0.6, 0.82, 1, 1)
  love.graphics.print(("SWAP      lead: %s   curve: %s%s"):format(
    sw.active, sw.curve, sw.fading and ("  fading " .. ("%.0f%%"):format(sw.progress * 100)) or ""), x, y)
  y = y + 22
  love.graphics.setColor(0.86, 0.88, 0.92, 1)
  love.graphics.print(("warm    %.2f"):format(sw.gains.warm), x, y)
  drawBar(x + 110, y + 3, 410, 10, sw.gains.warm, { 0.95, 0.65, 0.3, 1 })
  y = y + 20
  love.graphics.setColor(0.86, 0.88, 0.92, 1)
  love.graphics.print(("fm      %.2f"):format(sw.gains.fm), x, y)
  drawBar(x + 110, y + 3, 410, 10, sw.gains.fm, { 0.55, 0.75, 1.0, 1 })
  y = y + 28

  local mu = mut:getTelemetry()
  love.graphics.setColor(0.6, 0.82, 1, 1)
  love.graphics.print(("MUTATE    drift: %.2f   walk: %+.2f   bursts: %d"):format(
    mu.drift, mu.driftWalk, mu.mutations), x, y)
  y = y + 20
  drawBar(x, y, 520, 10, mu.drift, { 0.92, 0.52, 0.32, 1 })
  y = y + 24

  local cut = mut:getParam("cutoff")
  local res = mut:getParam("reso")
  local ech = mut:getParam("echoWet")
  love.graphics.setColor(0.8, 0.84, 0.9, 1)
  love.graphics.print(("  cutoff: %4.0f Hz   reso: %4.0f   echoWet: %3.0f"):format(cut.value, res.value, ech.value), x, y)
  y = y + 30

  love.graphics.setColor(0.55, 0.62, 0.7, 1)
  love.graphics.print("1/2/3 State   Q Bar/Imm   Left/Right/7/8/9 Radio   P Power   S Swap   Up/Down Drift   M Mutate   R Reset   F3 HUD", x, y)
  y = y + 28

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

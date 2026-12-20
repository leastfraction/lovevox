-- Cue bench (D2): named cues and reusable elements with sunvox/cues.lua.
-- From the repo root:  love examples/cue_bench
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
--
-- A clock runs at 100 bpm. A pad and bass loop plays underneath two mood cues:
--   mood_day    bright: filter open, light sky
--   mood_night  dark: filter closed, a bell motif, dark sky
-- A mood cue starts its motif, sets the mood macro, and stops the other mood.
--
-- Keys:
--   F        footstep (tap, or hold to walk): pitch / velocity / pan jitter, 90 ms cooldown, 3 voices, steals the oldest
--   1 / 2    footstep surface: gravel (weighted variants) / stone (round-robin variants)
--   T        thunder: crack, rumble 0.25 s later, screen flash (emit), tension swell (macro)
--   C        chime, quantized to the next beat (skipped now and then by chance 0.75)
--   A        switch mood now (immediate)
--   B        switch mood on the next bar (quantized)
--   Esc      quit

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
local music = requireLib("sunvox.music")
local macrosMod = requireLib("sunvox.macros")
local cuesMod = requireLib("sunvox.cues")

local proj, clock, macros, cues, offline, status
local surface = "gravel"
local mood, pendingMood = "day", nil
local flash = 0
local log = {}
local sampleAcc = 0
local steps = 0
local BPM = 100

local function addLog(text)
  table.insert(log, 1, ("%5.2f  %s"):format(clock and clock:now() or 0, text))
  log[12] = nil
end

local function wantOffline(args)
  for i = 1, #(args or {}) do
    if args[i] == "--offline" then return true end
  end
  return false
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

-- Pure data, as a D4 pack would hold it.
local function pack(scale)
  return {
    elements = {
      foot_gravel = {
        module = "Step", note = "C3", vel = 0.7, duration = 0.09,
        jitter = { pitch = 2, vel = 0.15, pan = 0.35 }, cooldown = 0.09, voices = 3, steal = "oldest",
        pick = "weighted",
        variants = { { note = "C3", weight = 3 }, { note = "D3", weight = 2 }, { note = "G2", weight = 1 }, { note = "F3", weight = 1 } },
      },
      foot_stone = {
        module = "Step", note = "G3", vel = 0.6, duration = 0.06,
        jitter = { pitch = 1, vel = 0.1, pan = 0.25 }, cooldown = 0.09, voices = 3, steal = "oldest",
        pick = "roundRobin",
        variants = { { note = "G3" }, { note = "A3" }, { note = "B3" } },
      },
      crack = { module = "Crack", note = "C5", vel = 0.9, duration = 0.08, jitter = { pitch = 1, pan = 0.6 } },
      rumble = { module = "Rumble", note = "C2", vel = 0.85, duration = 2.6, jitter = { pitch = 1, vel = 0.1 } },
      chime = { module = "Bell", degree = 8, scale = scale, vel = 0.6, durationBeats = 1.5, jitter = { vel = 0.1, pan = 0.5 } },
      motif_day = { module = "Bell", degree = 5, scale = scale, vel = 0.35, durationBeats = 0.5 },
      motif_night = { module = "Bell", degree = 3, scale = scale, vel = 0.4, durationBeats = 1, jitter = { pan = 0.4 } },
    },
    cues = {
      footstep_gravel = { { element = "foot_gravel" } },
      footstep_stone = { { element = "foot_stone" } },
      thunder = {
        { element = "crack" },
        { emit = "flash", data = { strength = 1 } },
        { macro = "tension", to = 0.9 },
        { element = "rumble", at = 0.25 },
        { macro = "tension", to = 0.1, seconds = 3, at = 0.6 },
      },
      chime = { steps = { { element = "chime" }, { emit = "chime" } }, quant = "beat", chance = 0.75 },
      mood_day = {
        { stop = "mood_night", fade = 0.4 },
        { macro = "mood", to = 0, seconds = 1.5, curve = "smooth" },
        { element = "motif_day" },
        { element = "motif_day", degree = 8, atBeats = 2 },
        { cue = "mood_day_loop", atBeats = 4 },
      },
      mood_day_loop = {
        { element = "motif_day" },
        { element = "motif_day", degree = 8, atBeats = 2 },
        { cue = "mood_day_loop", atBeats = 4 },
      },
      mood_night = {
        { stop = "mood_day", fade = 0.4 },
        { macro = "mood", to = 1, seconds = 1.5, curve = "smooth" },
        { element = "motif_night" },
        { cue = "mood_night_loop", atBeats = 4 },
      },
      mood_night_loop = {
        { element = "motif_night" },
        { element = "motif_night", degree = 6, atBeats = 2 },
        { cue = "mood_night_loop", atBeats = 4 },
      },
    },
  }
end

function love.load(args)
  offline = wantOffline(args)
  local initOpts = { libpath = libPath() }
  if offline then initOpts.offline = true end
  local ok, err = sunvox.init(initOpts)
  if not ok and not offline then
    offline = true
    status = "no audio device; rendering offline"
    initOpts.offline = true
    ok, err = sunvox.init(initOpts)
  end
  if not ok then status = tostring(err); return end

  proj = assert(sunvox.new())
  proj:buildGraph({
    modules = {
      { name = "Pad", type = "Analog generator", ctls = { Volume = { 55, scaled = "real" }, Waveform = { 1, scaled = "real" },
        Attack = { 80, scaled = "real" }, Release = { 150, scaled = "real" } } },
      { name = "Bass", type = "Generator", ctls = { Volume = { 70, scaled = "real" }, Waveform = { 1, scaled = "real" },
        Release = { 60, scaled = "real" } } },
      { name = "Step", type = "DrumSynth", ctls = { ["Bass volume"] = { 0, scaled = "real" }, ["Hihat volume"] = { 0, scaled = "real" },
        ["Snare volume"] = { 220, scaled = "real" }, ["Snare length"] = { 40, scaled = "real" }, ["Snare tone"] = { 150, scaled = "real" } } },
      { name = "Crack", type = "Analog generator", ctls = { Volume = { 90, scaled = "real" }, Noise = { 256, scaled = "real" },
        Attack = { 0, scaled = "real" }, Release = { 20, scaled = "real" } } },
      { name = "Rumble", type = "Analog generator", ctls = { Volume = { 110, scaled = "real" }, Noise = { 256, scaled = "real" },
        Attack = { 120, scaled = "real" }, Release = { 220, scaled = "real" }, Filter = { 1, scaled = "real" },
        ["F.freq"] = { 300, scaled = "real" } } },
      { name = "Bell", type = "FM", ctls = { ["C.Volume"] = { 90, scaled = "real" }, ["M.Freq ratio"] = { 7, scaled = "real" },
        ["C.Decay"] = { 200, scaled = "real" }, ["C.Sustain"] = { 0, scaled = "real" }, ["C.Release"] = { 120, scaled = "real" } } },
      { name = "Filter", type = "Filter", ctls = { Type = { 0, scaled = "real" } } },
      { name = "Verb", type = "Reverb", ctls = { Dry = { 160, scaled = "real" }, Wet = { 90, scaled = "real" } } },
    },
    routes = {
      { "Pad", "Filter" }, { "Bass", "Filter" }, { "Bell", "Verb" }, { "Step", "Verb" }, { "Crack", "Verb" },
      { "Rumble", "Verb" }, { "Filter", "Verb" }, { "Verb", "Output" },
    },
  })

  clock = assert(clockMod.new(proj, { bpm = BPM, beatsPerBar = 4, lookahead = 0.1 }))
  macros = macrosMod.new{ clock = clock }
  macros:add("mood", { value = 0 })
  macros:add("tension", { value = 0.1 })
  macros:map("mood", { proj = proj, module = "Filter", ctl = "Freq", unit = "hz", from = 6000, to = 380, curve = "exp" })
  macros:map("tension", { proj = proj, module = "Verb", ctl = "Wet", unit = "real", from = 90, to = 200 })

  cues = cuesMod.new{ proj = proj, clock = clock, macros = macros, seed = 2026 }
  local scale = music.newScale("D4", "minorPentatonic")
  cues:loadData(pack(scale))

  cues:on("flash", function(data) flash = math.max(flash, data and data.strength or 1); addLog("emit flash") end)
  cues:on("chime", function() addLog("emit chime (on the beat)") end)
  cues:on("steal", function(d) addLog("steal oldest voice of " .. d.element) end)
  cues:on("skip", function(d) addLog(("skip %s (%s)"):format(d.element, d.reason)) end)

  -- pad and bass loop, one chord per bar
  local chords = { { "D3", "F3", "A3" }, { "A#2", "D3", "F3" }, { "F2", "A2", "C3" }, { "C3", "D3", "G3" } }
  local bass = { "D2", "A#1", "F1", "C2" }
  local bar = 0
  clock:everyAhead("bar", function(_, _, beat)
    local i = bar % 4 + 1
    bar = bar + 1
    for _, n in ipairs(chords[i]) do clock:at(beat, { module = "Pad", note = n, vel = 0.35, durationBeats = 3.9 }) end
    for b = 0, 3 do clock:at(beat + b, { module = "Bass", note = bass[i], vel = 0.55, durationBeats = 0.8 }) end
  end)
  clock:start()
  cues:fire("mood_day")
  macros:update(0)
  addLog("mood_day starts")
  status = status or (offline and "offline" or "real-time")
end

local walkTimer = 0

local function footstep()
  steps = steps + 1
  local name = "footstep_" .. surface
  local h, why = cues:fire(name)
  if h then addLog(name) else addLog(("%s skipped (%s)"):format(name, why)) end
end

local function switchMood(quant)
  local target = (pendingMood or mood) == "day" and "night" or "day"
  local h = cues:fire("mood_" .. target, { quant = quant or false })
  if h and not h:hasStarted() then
    pendingMood = target
    addLog(("mood_%s queued for the next bar"):format(target))
  else
    mood, pendingMood = target, nil
    addLog(("mood_%s now"):format(target))
  end
end

function love.update(dt)
  if not clock then return end
  if dt ~= dt or dt < 0 then dt = 0 end
  clock:update(dt)
  sunvox.update(dt)
  macros:update(dt)
  local ok, err = cues:update(dt)
  if not ok then addLog("error: " .. tostring(err)) end
  if pendingMood and not cues:isWaiting("mood_" .. pendingMood) then
    mood, pendingMood = pendingMood, nil
    addLog("mood_" .. mood .. " on the bar")
  end
  flash = math.max(0, flash - dt * 2.5)
  if love.keyboard.isDown("f") then
    walkTimer = walkTimer - dt
    if walkTimer <= 0 then footstep(); walkTimer = 0.32 end
  else
    walkTimer = 0
  end
  if offline then
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 44100)
    local n = math.floor(sampleAcc)
    sampleAcc = sampleAcc - n
    n = math.min(n, 44100 * 10)
    if n > 0 then sunvox.render(n) end
  end
end

function love.keypressed(key, _, repeatKey)
  if not cues then return end
  if key == "f" then
    if not repeatKey then footstep(); walkTimer = 0.32 end
  elseif key == "1" then surface = "gravel"; addLog("surface: gravel (weighted)")
  elseif key == "2" then surface = "stone"; addLog("surface: stone (round-robin)")
  elseif key == "t" then cues:fire("thunder"); addLog("thunder")
  elseif key == "c" then
    local h, why = cues:fire("chime")
    if not h then addLog("chime skipped (" .. why .. ")")
    elseif h:isWaiting() then addLog("chime queued for the next beat")
    else addLog("chime") end
  elseif key == "a" then switchMood(false)
  elseif key == "b" then switchMood("bar")
  elseif key == "escape" then love.event.quit()
  end
end

function love.draw()
  local w, h = love.graphics.getDimensions()
  if not cues then
    love.graphics.clear(0.08, 0.08, 0.1)
    love.graphics.setColor(1, 0.4, 0.4)
    love.graphics.printf(tostring(status), 24, 80, w - 48)
    return
  end
  local m = macros:get("mood")
  love.graphics.clear(0.45 - 0.40 * m + flash * 0.8, 0.62 - 0.55 * m + flash * 0.8, 0.85 - 0.70 * m + flash * 0.8)
  love.graphics.setColor(0.05, 0.05, 0.08)
  love.graphics.print("Cue bench (D2)  -  " .. tostring(status), 24, 16)
  love.graphics.print("F: footstep (hold to walk)   1/2: gravel/stone   T: thunder   C: chime on next beat", 24, 40)
  love.graphics.print("A: switch mood now   B: switch mood on next bar   Esc: quit", 24, 60)

  local bar, beat = clock:position()
  love.graphics.print(("bar %d  beat %d   %.0f bpm   mood: %s%s"):format(bar, beat, BPM, mood,
    pendingMood and ("   -> " .. pendingMood .. " queued for next bar") or ""), 24, 96)
  love.graphics.print(("surface: %s    footsteps: %d    voices  gravel %d  stone %d"):format(surface, steps,
    cues:getVoices("foot_gravel"), cues:getVoices("foot_stone")), 24, 118)
  love.graphics.print(("macros  mood %.2f   tension %.2f    filter %d"):format(macros:get("mood"), macros:get("tension"),
    proj:getCtl("Filter", "Freq", 0)), 24, 140)

  -- bar progress, with a marker at the next bar line where a queued switch lands
  local x, y, bw = 24, 172, 400
  love.graphics.setColor(0.05, 0.05, 0.08, 0.35)
  love.graphics.rectangle("fill", x, y, bw, 10, 3, 3)
  love.graphics.setColor(0.05, 0.05, 0.08, 0.8)
  love.graphics.rectangle("fill", x, y, bw * clock:barProgress(), 10, 3, 3)
  if pendingMood then
    love.graphics.setColor(0.9, 0.3, 0.1)
    love.graphics.rectangle("fill", x + bw - 3, y - 4, 6, 18)
  end

  love.graphics.setColor(0.05, 0.05, 0.08)
  love.graphics.print("active cues: " .. table.concat(cues:getActive(), ", "), 24, 194)
  love.graphics.print("event log", 24, 226)
  for i, line in ipairs(log) do
    love.graphics.setColor(0.05, 0.05, 0.08, 1 - (i - 1) * 0.07)
    love.graphics.print(line, 24, 226 + i * 20)
  end
  love.graphics.setColor(1, 1, 1)
  sunvox.drawCredit(w - 330, h - 26)
end

function love.quit()
  sunvox.deinit()
end

-- for the headless smoke test
function love.getCueBench()
  return setmetatable({ cues = cues, macros = macros, clock = clock, proj = proj, log = log }, {
    __index = function(_, k)
      if k == "flash" then return flash end
      if k == "mood" then return mood end
      if k == "pendingMood" then return pendingMood end
      if k == "surface" then return surface end
    end,
  })
end

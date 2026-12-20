-- Bus bench (D3): buses, ducking, band carving, mute/solo and voice budgets with sunvox/buses.lua.
-- From the repo root:  love examples/bus_bench
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
--
-- Five buses: music (a chord loop through an EQ), ambience (a pad), sfx (footsteps and hits, budget 3),
-- radio (a voice-like burble) and ui (blips).
--
-- Keys:
--   F          footstep on the sfx bus (through cues; jitter, budget 3)
--   B          burst: six footsteps at once, so the sfx budget steals the oldest
--   H          priority hit on the sfx bus (priority 5): steals a footstep even when the budget is full
--   R          hold the radio voice: logical ducking of music and ambience, and EQ Middle band carving
--   L          cycle how the radio ducks music: logical -> level (proj:scope follower) -> sidechain (Compressor)
--   1 .. 5     mute / unmute music, ambience, sfx, radio, ui
--   Shift+1..5 solo / unsolo that bus
--   - / =      music gain down / up by 3 dB (faded over 0.3 s)
--   U          ui blip
--   Esc        quit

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
local cuesMod = requireLib("sunvox.cues")
local busesMod = requireLib("sunvox.buses")

local proj, clock, cues, buses
local offline, status
local sampleAcc = 0
local log = {}
local radioVoice, radioOn = nil, false
local duckMode = "logical"
local ducks = {}
local sidechainDuck
local time = 0
local stolen = 0

local BUS_ORDER = { "music", "ambience", "sfx", "radio", "ui" }

local function addLog(text)
  table.insert(log, 1, ("%5.2f  %s"):format(time, text))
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
local PACK = {
  buses = {
    music = { module = "MusicBus" },
    ambience = { module = "AmbBus", gain = -3 },
    sfx = { module = "SfxBus", budget = 3 },
    radio = { module = "RadioBus", priority = 5 },
    ui = { module = "UiBus", priority = 8 },
  },
}

local CUE_PACK = {
  elements = {
    step = { module = "Step", note = "C3", vel = 0.75, duration = 0.12, bus = "sfx",
      jitter = { pitch = 2, vel = 0.15, pan = 0.3 } },
    hit = { module = "Hit", note = "C2", vel = 0.9, duration = 0.5, bus = "sfx", priority = 5 },
    blip = { module = "Blip", note = "C6", vel = 0.5, duration = 0.08, bus = "ui" },
    burble = { module = "Voice", note = "A3", vel = 0.7, duration = 0.16, jitter = { pitch = 3, vel = 0.2 } },
  },
  cues = {
    footstep = { { element = "step" } },
    hit = { { element = "hit" } },
    blip = { { element = "blip" } },
    burst = { { element = "step" }, { element = "step", at = 0.03 }, { element = "step", at = 0.06 },
      { element = "step", at = 0.09 }, { element = "step", at = 0.12 }, { element = "step", at = 0.15 } },
    radio_talk = { { element = "burble" }, { element = "burble", at = 0.2 }, { element = "burble", at = 0.33 },
      { element = "burble", at = 0.55 }, { cue = "radio_talk", at = 0.8 } },
  },
}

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
    scaled = "real",
    modules = {
      { name = "Chord", type = "Analog generator", ctls = { Volume = 60, Waveform = 2, Attack = 60, Release = 120 } },
      { name = "Bass", type = "Generator", ctls = { Volume = 70, Waveform = 1, Release = 60 } },
      { name = "MusicEQ", type = "EQ" },
      { name = "MusicBus", type = "Amplifier" },
      { name = "Pad", type = "Analog generator", ctls = { Volume = 45, Waveform = 1, Attack = 400, Release = 400 } },
      { name = "AmbBus", type = "Amplifier" },
      { name = "Step", type = "Analog generator", ctls = { Volume = 110, Noise = 256, Attack = 0, Release = 35,
        Filter = 1, ["F.freq"] = 1400 } },
      { name = "Hit", type = "DrumSynth", ctls = { ["Bass volume"] = 250, ["Hihat volume"] = 0, ["Snare volume"] = 0,
        ["Bass length"] = 120 } },
      { name = "SfxBus", type = "Amplifier" },
      { name = "Voice", type = "Analog generator", ctls = { Volume = 70, Waveform = 3, Attack = 10, Release = 30 } },
      { name = "RadioFilt", type = "Filter Pro", ctls = { Type = 2, Freq = 1800, Q = 20000 } },
      { name = "RadioBus", type = "Amplifier" },
      { name = "Blip", type = "FM", ctls = { ["C.Volume"] = 70, ["C.Sustain"] = 0, ["C.Release"] = 40 } },
      { name = "UiBus", type = "Amplifier" },
    },
    routes = {
      { "Chord", "MusicEQ" }, { "Bass", "MusicEQ" }, { "MusicEQ", "MusicBus" }, { "MusicBus", "Output" },
      { "Pad", "AmbBus" }, { "AmbBus", "Output" },
      { "Step", "SfxBus" }, { "Hit", "SfxBus" }, { "SfxBus", "Output" },
      { "Voice", "RadioFilt" }, { "RadioFilt", "RadioBus" }, { "RadioBus", "Output" },
      { "Blip", "UiBus" }, { "UiBus", "Output" },
    },
  })

  buses = busesMod.new{ proj = proj }
  buses:loadData(PACK)
  -- the three ways the radio can duck music; only one is active at a time
  ducks.logical = buses:defineDuck{ source = "radio", targets = { "music", "ambience",
    { bus = "music", module = "MusicEQ", ctl = "Middle", amount = -6 } }, amount = -10, attack = 0.08, hold = 0.25, release = 0.6 }
  ducks.level = buses:defineDuck{ source = "radio", mode = "level", targets = { "music", "ambience",
    { bus = "music", module = "MusicEQ", ctl = "Middle", amount = -6 } }, threshold = -30, depth = -10,
    attack = 0.05, release = 0.4 }
  sidechainDuck = buses:defineDuck{ source = "radio", mode = "sidechain", targets = { "music" },
    threshold = 25, slope = 200, attack = 2, release = 220 }
  buses:setDuckEnabled(ducks.level, false)
  buses:setDuckEnabled(sidechainDuck, false)

  clock = assert(clockMod.new(proj, { bpm = 96, beatsPerBar = 4, lookahead = 0.1 }))
  cues = cuesMod.new{ proj = proj, clock = clock, buses = buses, seed = 3 }
  cues:loadData(CUE_PACK)
  cues:on("steal", function(d)
    if d.reason == "budget" then stolen = stolen + 1; addLog(("budget steal on %s: %s dropped"):format(d.bus, tostring(d.victim))) end
  end)
  cues:on("skip", function(d)
    if d.reason == "budget" then addLog(("budget refused %s on %s"):format(d.element, d.bus)) end
  end)

  local chords = { { "C3", "E3", "G3", "B3" }, { "A2", "C3", "E3", "G3" }, { "F2", "A2", "C3", "E3" }, { "G2", "B2", "D3", "F3" } }
  local bass = { "C2", "A1", "F1", "G1" }
  local bar = 0
  clock:everyAhead("bar", function(_, _, beat)
    local i = bar % 4 + 1
    bar = bar + 1
    for _, n in ipairs(chords[i]) do clock:at(beat, { module = "Chord", note = n, vel = 0.4, durationBeats = 3.9 }) end
    for k = 0, 3 do clock:at(beat + k, { module = "Bass", note = bass[i], vel = 0.6, durationBeats = 0.9 }) end
  end)
  clock:start()
  proj:note("Pad", sunvox.noteNumber("C3"), 0.6, 2)
  proj:note("Pad", sunvox.noteNumber("G3"), 0.5, 3)
  addLog("music and ambience running")
  status = status or (offline and "offline" or "real-time")
end

local function setDuckMode(mode)
  duckMode = mode
  if radioOn then
    if mode == "logical" and not radioVoice then radioVoice = buses:begin("radio")
    elseif mode ~= "logical" and radioVoice then radioVoice:finish(); radioVoice = nil end
  end
  buses:setDuckEnabled(sidechainDuck, mode == "sidechain")
  buses:setDuckEnabled(ducks.logical, mode == "logical")
  buses:setDuckEnabled(ducks.level, mode == "level")
  addLog("music ducking: " .. mode)
end

local function cycleDuckMode()
  setDuckMode(duckMode == "logical" and "level" or duckMode == "level" and "sidechain" or "logical")
end

local function radioStart()
  if radioOn then return end
  radioOn = true
  -- an active voice on the radio bus engages its logical ducks (activity ducking)
  -- only in logical mode: an active voice would engage the logical ducks in the other modes too
  if duckMode == "logical" then radioVoice = buses:begin("radio") end
  cues:fire("radio_talk")
  addLog("radio on")
end

local function radioStop()
  if not radioOn then return end
  radioOn = false
  if radioVoice then
    radioVoice:finish()
    radioVoice = nil
  end
  cues:stop("radio_talk", { fade = 0.1 })
  addLog("radio off")
end

function love.update(dt)
  if not proj then return end
  if dt ~= dt or dt < 0 then dt = 0 end
  time = time + dt
  clock:update(dt)
  sunvox.update(dt)
  local ok, err = cues:update(dt)
  if not ok then addLog("error: " .. tostring(err)) end
  -- logical mode follows the radio voice begun above; level mode follows the radio bus level;
  -- sidechain mode is done by the Compressor itself.
  ok, err = buses:update(dt)
  if not ok then addLog("error: " .. tostring(err)) end
  if offline then
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 44100)
    local n = math.floor(sampleAcc)
    sampleAcc = sampleAcc - n
    n = math.min(n, 44100 * 10)
    if n > 0 then sunvox.render(n) end
  end
end

local KEYS = { "1", "2", "3", "4", "5" }

function love.keypressed(key, _, repeatKey)
  if not proj then return end
  if repeatKey and key ~= "f" then return end
  if key == "f" then cues:fire("footstep"); addLog("footstep")
  elseif key == "b" then cues:fire("burst"); addLog("burst of six footsteps")
  elseif key == "h" then cues:fire("hit"); addLog("priority hit")
  elseif key == "u" then cues:fire("blip"); addLog("ui blip")
  elseif key == "r" then radioStart()
  elseif key == "l" then cycleDuckMode()
  elseif key == "-" then buses:setGain("music", buses:getGain("music") - 3, 0.3)
  elseif key == "=" then buses:setGain("music", buses:getGain("music") + 3, 0.3)
  elseif key == "escape" then love.event.quit()
  else
    for i, k in ipairs(KEYS) do
      if key == k then
        local name = BUS_ORDER[i]
        if love.keyboard.isDown("lshift", "rshift") then
          buses:solo(name, not buses:isSolo(name))
          addLog((buses:isSolo(name) and "solo " or "unsolo ") .. name)
        else
          buses:mute(name, not buses:isMuted(name), 0.15)
          addLog((buses:isMuted(name) and "mute " or "unmute ") .. name)
        end
      end
    end
  end
end

function love.keyreleased(key)
  if key == "r" then radioStop() end
end

local function dbText(db)
  if db == -math.huge or db <= -120 then return "-inf" end
  return ("%+.1f"):format(db)
end

function love.draw()
  local w, h = love.graphics.getDimensions()
  love.graphics.clear(0.93, 0.91, 0.86)
  love.graphics.setColor(0.08, 0.07, 0.06)
  if not proj then love.graphics.print("SunVox: " .. tostring(status), 24, 24); return end
  love.graphics.print("Bus bench (D3)   " .. tostring(status), 24, 16)
  love.graphics.print("F footstep   B burst of 6   H priority hit   hold R radio   L duck mode   1-5 mute   Shift+1-5 solo   -/= music gain   U ui blip", 24, 38)

  love.graphics.print(("music ducking: %s%s"):format(duckMode,
    duckMode == "sidechain" and "  (Compressor keyed by the radio bus)" or duckMode == "level" and "  (proj:scope follower on the radio bus)"
    or "  (held while R is down, and while the radio bus has voices)"), 24, 64)
  love.graphics.print(("radio: %s    budget steals: %d    music gain %s dB"):format(radioOn and "on" or "off", stolen,
    dbText(buses:getGain("music"))), 24, 84)

  local st = buses:getState()
  local x0, y0 = 24, 116
  for i, name in ipairs(BUS_ORDER) do
    local s = st[name]
    local y = y0 + (i - 1) * 62
    love.graphics.setColor(0.08, 0.07, 0.06)
    love.graphics.print(("%d  %s"):format(i, name), x0, y)
    local badges = {}
    if s.mute then badges[#badges + 1] = "MUTE" end
    if s.solo then badges[#badges + 1] = "SOLO" end
    if s.silenced and not s.mute then badges[#badges + 1] = "(silenced by solo)" end
    love.graphics.print(table.concat(badges, " "), x0, y + 20)

    -- level bar, -60..0 dBFS
    local lx, lw = 170, 260
    love.graphics.setColor(0.75, 0.72, 0.66)
    love.graphics.rectangle("fill", lx, y, lw, 16)
    local lv = math.max(0, math.min(1, (s.levelDb + 60) / 60))
    love.graphics.setColor(0.2, 0.45, 0.35)
    love.graphics.rectangle("fill", lx, y, lw * lv, 16)
    love.graphics.setColor(0.08, 0.07, 0.06)
    love.graphics.print(("level %s dB"):format(dbText(s.levelDb)), lx + lw + 10, y - 2)

    -- duck bar, 0..-24 dB
    love.graphics.setColor(0.75, 0.72, 0.66)
    love.graphics.rectangle("fill", lx, y + 22, lw, 12)
    local dd = math.max(0, math.min(1, -s.duckDb / 24))
    love.graphics.setColor(0.75, 0.3, 0.2)
    love.graphics.rectangle("fill", lx + lw * (1 - dd), y + 22, lw * dd, 12)
    love.graphics.setColor(0.08, 0.07, 0.06)
    local carve = ""
    for _, c in ipairs(s.carve) do carve = carve .. ("   carve %s.%s %s dB"):format(c.module, c.ctl, dbText(c.duckDb)) end
    local extra = carve
    if name == "music" and duckMode == "sidechain" and sidechainDuck and sidechainDuck.comp then
      local bb, nn = proj:scope(sidechainDuck.comp, 1024, 0)
      local sum = 0
      for j = 0, nn - 1 do sum = sum + bb[j] * bb[j] end
      local cRms = nn > 0 and math.sqrt(sum / nn) / 32768 or 0
      local cDb = cRms > 0 and math.max(-120, 20 * math.log(cRms) / math.log(10)) or -120
      extra = extra .. ("   comp out %s dB"):format(dbText(cDb))
    end
    love.graphics.print(("duck %s dB%s"):format(dbText(s.duckDb), extra), lx + lw + 10, y + 18)
    love.graphics.print(("gain %s   out %s dB   voices %d%s"):format(dbText(s.gain), dbText(s.effectiveDb), s.voices,
      s.budget and ("/" .. s.budget) or ""), x0 + 0, y + 38)
  end

  love.graphics.setColor(0.08, 0.07, 0.06)
  love.graphics.print("event log", 640, 430)
  for i, line in ipairs(log) do
    love.graphics.setColor(0.08, 0.07, 0.06, 1 - (i - 1) * 0.07)
    love.graphics.print(line, 640, 430 + i * 17)
  end
  love.graphics.setColor(1, 1, 1)
  sunvox.drawCredit(w - 330, h - 26)
end

function love.quit()
  sunvox.deinit()
end

-- for the headless smoke test
function love.getBusBench()
  return setmetatable({ buses = buses, cues = cues, clock = clock, proj = proj, log = log }, {
    __index = function(_, k)
      if k == "duckMode" then return duckMode end
      if k == "radioOn" then return radioOn end
      if k == "stolen" then return stolen end
      if k == "sidechainDuck" then return sidechainDuck end
    end,
  })
end

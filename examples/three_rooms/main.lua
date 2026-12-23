-- Three rooms (v1.4 P3): the v1.4 proof of concept, tying every v1.4 module together.
-- From the repo root:  love examples/three_rooms
-- Add --offline when the machine has no audio device (audio is rendered and discarded);
-- add --smoke=N to run N frames headless and quit with status 0.
--
-- Two SunVox slots, mixed by sunvox/mixer and streamed through D0 sunvox/output (which sums open slots):
--   bed    room ambient pad (chord, re-struck every half bar) + rhythmic pulse (8th notes),
--          plus each room's own signature sound, heard muffled through the exits when you are next door
--   world  the radio you carry (station jingles + static) and Martha, who wanders the rooms
--
-- Rooms (graph space): Lobby (reception 0.85, key D) - Basement (0.20, Am) and Lobby - Sunroom (1.00, F).
-- W opens or closes a dream corridor straight between Basement and Sunroom.
--
-- Keys:
--   1 2 3       walk to Lobby, Basement, Sunroom
--   W           dream rewiring: open / close the Basement <-> Sunroom corridor
--   Left/Right  tune the radio (Q / E by bigger steps); 7 8 9 jump to a station
--   P           radio power on / off
--   Up/Down     drift dial (audio + visuals together);  M seeded mutation burst
--   4           mute / unmute the bed slot      5  mute / unmute the world slot
--   6           solo / unsolo the world slot    X  crossfade between bed and world
--   F3          debug overlay                  Esc quit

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
local signalsMod = requireLib("sunvox.signals")
local spaceMod = requireLib("sunvox.space")
local voicesMod = requireLib("sunvox.voices")
local roamingMod = requireLib("sunvox.roaming")
local adaptiveMod = requireLib("sunvox.adaptive")
local mutateMod = requireLib("sunvox.mutate")
local mixerMod = requireLib("sunvox.mixer")
local overlayMod = requireLib("sunvox.overlay")
local music = requireLib("sunvox.music")

local bed, world, clock, worldClock, out, ov, space, macros, voices, roam, radio, am, mut, mx, sigBed, sigWorld
local offline, status, smokeFrames
local time = 0
local dreamOpen = false
local xfadeToWorld = false
local visualDrift, visualWalk = 0, 0
local log = {}

local ROOMS = { "lobby", "basement", "sunroom" }
local ROOM = {
  lobby    = { name = "Lobby",    reception = 0.85, key = "D",  colour = { 0.86, 0.70, 0.42 } },
  basement = { name = "Basement", reception = 0.20, key = "Am", colour = { 0.42, 0.48, 0.66 } },
  sunroom  = { name = "Sunroom",  reception = 1.00, key = "F",  colour = { 0.62, 0.86, 0.52 } },
}
local STATIONS = {
  { id = "d",  freq = 88.5,  key = "D"  },
  { id = "am", freq = 96.0,  key = "Am" },
  { id = "f",  freq = 104.3, key = "F"  },
}
local STATION_JINGLE = {
  d  = { 1, 3, 5, 3, 6, 5, 3, 0 },
  am = { 5, 0, 3, 5, 0, 8, 7, 5 },
  f  = { 1, 1, 0, 5, 4, 0, 3, 0 },
}
local PROGRESSION = {
  { 1, 3, 5 }, { 6, 8, 10 }, { 4, 6, 8 }, { 5, 7, 9 },
}
local PULSE_STEPS = { { 1, true }, { 0 }, { 5, false }, { 1, false }, { 8, true }, { 0 }, { 5, false }, { 7, false } }

local function addLog(text)
  table.insert(log, 1, ("%5.2f  %s"):format(time, text))
  log[7] = nil
end

local function parseArgs(args)
  local off, frames = false, nil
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

-- Both slots' sequencers advance with the rendered audio blocks.
local runtimeErrors = {}
local function noteError(what, err)
  if #runtimeErrors < 20 then runtimeErrors[#runtimeErrors + 1] = what .. ": " .. tostring(err) end
end

-- Both slots' sequencers advance with the rendered audio blocks.
local function stepAudio(dt)
  if clock then
    local ok, err = clock:update(dt)
    if not ok and err then noteError("clock", err) end
  end
  if worldClock then
    local ok, err = worldClock:update(dt)
    if not ok and err then noteError("world clock", err) end
  end
  local ok, err = sunvox.update(dt)
  if ok == nil and err then noteError("sunvox.update", err) end
end

-- ---------------------------------------------------------------------------------------------------------
-- Projects
-- ---------------------------------------------------------------------------------------------------------
local function buildBed()
  local modules = {
    { name = "Pad", type = "Analog generator", ctls = {
        Volume = 130, Waveform = 0, Attack = 60, Release = 110, Sustain = 1, ["Exponential envelope"] = 1,
        Filter = 1, ["F.freq"] = 2100, ["F.resonance"] = 40, Polyphony = 6 } },
    { name = "PadVerb", type = "Reverb", ctls = { Dry = 256, Wet = 70, Feedback = 170, Damp = 120 } },
    { name = "PadEcho", type = "Echo", ctls = { Dry = 256, Wet = 30, Feedback = 90, Delay = 83 } },
    { name = "PadAmp", type = "Amplifier", ctls = { Volume = 0 } },
    { name = "Pulse", type = "Analog generator", ctls = {
        Volume = 140, Waveform = 2, Attack = 3, Release = 40, Sustain = 1, ["Exponential envelope"] = 1,
        Filter = 1, ["F.freq"] = 1000, ["F.resonance"] = 300, Polyphony = 2 } },
    { name = "PulseAmp", type = "Amplifier", ctls = { Volume = 210 } },
    -- Room signatures: Lobby music box, Basement drips, Sunroom birds; each through a muffle filter and amp
    { name = "LobbyBox", type = "FM", ctls = { ["C.Volume"] = 110, ["M.Volume"] = 60, ["C.Freq ratio"] = 1,
        ["M.Freq ratio"] = 2, ["C.Sustain"] = 0, ["C.Decay"] = 150, ["C.Release"] = 90, ["M.Sustain"] = 0, ["M.Decay"] = 80 } },
    { name = "BasementDrip", type = "FM", ctls = { ["C.Volume"] = 120, ["M.Volume"] = 30, ["C.Sustain"] = 0,
        ["C.Decay"] = 60, ["C.Release"] = 40 } },
    { name = "SunroomBird", type = "Generator", ctls = { Volume = 80, Waveform = 0, Attack = 2, Release = 14, Sustain = 0 } },
  }
  local routes = {
    { "Pad", "PadVerb" }, { "PadVerb", "PadEcho" }, { "PadEcho", "PadAmp" }, { "PadAmp", "Output" },
    { "Pulse", "PulseAmp" }, { "PulseAmp", "Output" },
  }
  for _, r in ipairs(ROOMS) do
    local src = ({ lobby = "LobbyBox", basement = "BasementDrip", sunroom = "SunroomBird" })[r]
    modules[#modules + 1] = { name = r .. " filter", type = "Filter Pro", ctls = { Type = 0, Freq = 12000 } }
    modules[#modules + 1] = { name = r .. " amp", type = "Amplifier", ctls = { Volume = 0 } }
    routes[#routes + 1] = { src, r .. " filter" }
    routes[#routes + 1] = { r .. " filter", r .. " amp" }
    routes[#routes + 1] = { r .. " amp", "Output" }
  end
  bed = assert(sunvox.new())
  bed:buildGraph({ scaled = "real", modules = modules, routes = routes })
end

local function buildWorld()
  local modules = {
    { name = "Martha", type = "Analog generator", ctls = {
        Volume = 120, Waveform = 1, Attack = 50, Release = 90, Sustain = 1, ["Exponential envelope"] = 1,
        Filter = 1, ["F.freq"] = 1400, Polyphony = 3 } },
    { name = "MarthaAmp", type = "Amplifier", ctls = { Volume = 0 } },
    { name = "Chime", type = "FM", ctls = { ["C.Volume"] = 110, ["M.Volume"] = 70, ["M.Freq ratio"] = 3,
        ["C.Sustain"] = 0, ["C.Decay"] = 190, ["C.Release"] = 120, ["M.Sustain"] = 0, ["M.Decay"] = 90 } },
    { name = "Static", type = "Generator", ctls = { Volume = 35, Waveform = 4, Attack = 0, Release = 0, Sustain = 1 } },
    { name = "StaticFlt", type = "Filter Pro", ctls = { Type = 0, Freq = 3200 } },
    { name = "StaticAmp", type = "Amplifier", ctls = { Volume = 0 } },
    { name = "RadioBand", type = "Filter Pro", ctls = { Type = 2, Freq = 1500 } },
  }
  local routes = {
    { "Martha", "MarthaAmp" }, { "MarthaAmp", "Output" },
    { "Chime", "Output" },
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
  world = assert(sunvox.new())
  world:buildGraph({ scaled = "real", modules = modules, routes = routes })
end

-- ---------------------------------------------------------------------------------------------------------
-- Subsystems
-- ---------------------------------------------------------------------------------------------------------
local function roomTargets(r)
  return {
    gain = { module = r .. " amp", ctl = "Volume", min = 0, max = 230 },
    muffle = { module = r .. " filter", ctl = "Freq", open = 12000, closed = 450, unit = "hz" },
  }
end

local function buildWorldModel()
  space = spaceMod.new(bed, { mode = "graph", smoothing = 0.12, defaultFade = 0.8 })
  space:addNode("lobby", { reverb = 0.3, reception = ROOM.lobby.reception, key = ROOM.lobby.key })
  space:addNode("basement", { reverb = 0.8, damping = 0.5, reception = ROOM.basement.reception, key = ROOM.basement.key })
  space:addNode("sunroom", { reverb = 0.15, reception = ROOM.sunroom.reception, key = ROOM.sunroom.key })
  space:addEdge("lobby", "basement", { bleed = 0.5, muffle = 0.65, pan = -0.5 })
  space:addEdge("lobby", "sunroom", { bleed = 0.45, muffle = 0.5, pan = 0.5 })
  space:setLocation("lobby")
  for _, r in ipairs(ROOMS) do space:addEmitter("room:" .. r, { node = r, targets = roomTargets(r) }) end

  macros = macrosMod.new()
  macros:add("martha_presence")
  macros:map("martha_presence", { proj = world, module = "MarthaAmp", ctl = "Volume", from = 0, to = 210 })

  voices = voicesMod.new(world, { tracks = { first = 0, last = 3 } })
  roam = roamingMod.new(space, { macros = macros, voices = voices })
  roam:addCharacter("martha", {
    node = "basement", transit = 2.5, presenceMacro = "martha_presence",
    motifCooldown = 3,
    motif = { module = "Chime", notes = { "E6", "G6", "B6" }, step = 0.16, duration = 0.6 },
    onMotif = function(_, reason) addLog("Martha plays her arrival chime (" .. reason .. ")") end,
  })
  roam:setPath("martha", { "lobby", "basement", "sunroom" }, { speed = 3.0, loop = true })

  radio = roam:addRadio("radio", {
    stations = STATIONS, station = "d", on = true, smoothing = 0.08, keyThreshold = 0.35,
    onUpdate = function(st)
      -- the space belongs to the bed slot, so the radio's world-slot controllers are written here
      world:setBase("StaticAmp", "Volume", math.floor((st.static or 0) * 140 + 0.5), { scaled = 0 })
      for _, s in ipairs(STATIONS) do
        local v = (st.station == s.id and st.on) and st.signal_clarity or 0
        world:setBase("StAmp " .. s.id, "Volume", math.floor(v * 210 + 0.5), { scaled = 0 })
      end
    end,
  })

  am = adaptiveMod.new(bed, {
    defaultFade = 0.6,
    onKeyChange = function(k) addLog("Bed key -> " .. k.raw) end,
  })
  am:addLayer("pad", { module = "PadAmp", ctl = "Volume", min = 0, max = 230, thinWithRadio = 0.65 })
  am:addState("rooms", { layers = { pad = 0.95 } })
  am:setKey("D")
  am:followRadio(radio, { keyThreshold = 0.35 })
  am:setState("rooms", { quantize = "immediate", fade = 0.2 })

  mut = mutateMod.new(bed, { seed = 2026, drift = 0.15, defaultFade = 0.75 })
  mut:addParam("padTone", { module = "Pad", ctl = "F.freq", base = 2100, min = 700, max = 6000, span = 1800, rate = 0.4 })
  mut:addParam("echoWet", { module = "PadEcho", ctl = "Wet", base = 30, min = 0, max = 170, span = 90, rate = 0.25 })
  mut:addDriftTarget(function(d, w) visualDrift, visualWalk = d, w end)

  mx = mixerMod.new({ master = 1, curve = "equal_power" })
  mx:addSlot("bed", bed)
  mx:addSlot("world", world)

  sigBed = signalsMod.new(bed, { taps = { bed = { module = "Output", spectrumBins = 24 } } })
  sigWorld = signalsMod.new(world, { taps = { world = { module = "Output", spectrumBins = 24 } } })
end

local function startClocks()
  clock = assert(clockMod.new(bed, { bpm = 100, beatsPerBar = 4, lookahead = 0.1 }))
  local half = 0
  clock:everyAhead(2, function(_, _, beat)
    local sc = am:getScale(3)
    if not sc then return end
    local chord = PROGRESSION[(half % #PROGRESSION) + 1]
    half = half + 1
    for _, d in ipairs(chord) do
      clock:at(beat, { module = "Pad", note = sc:getNote(d), vel = 0.6, durationBeats = 1.8 })
    end
  end)
  local pstep = 0
  clock:everyAhead("1/8", function(_, _, beat)
    local s = PULSE_STEPS[(pstep % #PULSE_STEPS) + 1]
    pstep = pstep + 1
    local sc = am:getScale(2)
    if not sc or s[1] == 0 then return end
    clock:at(beat, { module = "Pulse", note = sc:getNote(s[1]), vel = s[2] and 0.9 or 0.68, durationBeats = 0.36 })
  end)
  -- room signatures, in each room's own key
  local roomScales = {}
  for _, r in ipairs(ROOMS) do
    local k = adaptiveMod.parseKey(ROOM[r].key)
    roomScales[r] = music.newScale(k.root .. (r == "basement" and "2" or "5"), k.scale)
  end
  local rstep = 0
  clock:everyAhead("1/4", function(_, _, beat)
    local i = rstep % 4
    rstep = rstep + 1
    if i == 0 or i == 2 then
      clock:at(beat, { module = "LobbyBox", note = roomScales.lobby:getNote(i == 0 and 5 or 3), vel = 0.7, durationBeats = 0.5 })
    end
    if i == 1 then
      clock:at(beat + 0.5, { module = "BasementDrip", note = roomScales.basement:getNote(1), vel = 0.8, durationBeats = 0.3 })
    end
    if i == 3 then
      clock:at(beat, { module = "SunroomBird", note = roomScales.sunroom:getNote(8), vel = 0.6, durationBeats = 0.15 })
      clock:at(beat + 0.25, { module = "SunroomBird", note = roomScales.sunroom:getNote(10), vel = 0.55, durationBeats = 0.15 })
    end
  end)
  clock:start()

  worldClock = assert(clockMod.new(world, { bpm = 100, beatsPerBar = 4, lookahead = 0.1 }))
  worldClock:everyAhead("bar", function(_, _, beat)
    worldClock:at(beat, { module = "Martha", note = "D3", vel = 0.7, durationBeats = 3.9 })
    worldClock:at(beat, { module = "Martha", note = "A3", vel = 0.5, durationBeats = 3.9 })
  end)
  local rstep2, stationScales = 0, {}
  for _, s in ipairs(STATIONS) do
    local k = adaptiveMod.parseKey(s.key)
    stationScales[s.id] = music.newScale(k.root .. "4", k.scale)
  end
  worldClock:everyAhead("1/8", function(_, _, beat)
    local i = (rstep2 % 8) + 1
    rstep2 = rstep2 + 1
    for _, s in ipairs(STATIONS) do
      local d = STATION_JINGLE[s.id][i]
      if d and d > 0 then
        worldClock:at(beat, { module = "St " .. s.id, note = stationScales[s.id]:getNote(d), vel = 0.7, durationBeats = 0.4 })
      end
    end
  end)
  worldClock:start()
  world:note("Static", "C4", 0.75)
end

local ownsEngine = false

local function shutdown()
  if out then out:close(); out = nil end
  if clock then pcall(clock.stop, clock) end
  if worldClock then pcall(worldClock.stop, worldClock) end
  if bed then pcall(bed.close, bed) end
  if world then pcall(world.close, world) end
  clock, worldClock, bed, world = nil, nil, nil, nil
  if ownsEngine and sunvox.isInitialized() then
    pcall(sunvox.deinit)
  end
  ownsEngine = false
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
    ownsEngine = true
  end
  buildBed()
  buildWorld()
  buildWorldModel()
  startClocks()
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
  space:update(0)
  roam:update(0)
  ov = overlayMod.new{
    clock = clock, output = out, signals = sigBed, space = space, voices = voices, roaming = roam,
    adaptive = am, mutate = mut, mixer = mx,
    visible = false, x = 690, y = 12, width = 398, title = "three rooms",
  }
  addLog("Lobby. Martha is on her way.")
end

function love.update(dt)
  if not bed then return end
  dt = math.min(dt, 0.05)
  time = time + dt
  space:update(dt)
  roam:update(dt)
  voices:update(dt)
  am:update(dt)
  mut:update(dt)
  macros:update(dt)
  mx:update(dt)
  if out then
    local ok, err = out:update()
    if ok == nil and err then noteError("output", err) end
  else
    stepAudio(dt)
    sunvox.render(math.max(1, math.floor(48000 * dt + 0.5)))
  end
  sigBed:update(dt)
  sigWorld:update(dt)
  if ov then ov:update(dt) end
  if smokeFrames then
    smokeFrames = smokeFrames - 1
    if smokeFrames == 8 then love.keypressed("2") end
    if smokeFrames == 7 then love.keypressed("w") end
    if smokeFrames == 6 then love.keypressed("3") end
    if smokeFrames == 5 then love.keypressed("8") end
    if smokeFrames == 4 then love.keypressed("up") end
    if smokeFrames == 3 then love.keypressed("6") end
    if smokeFrames == 2 then love.keypressed("x") end
    if smokeFrames == 1 then love.keypressed("4") end
    if smokeFrames <= 0 then
      local rendered = out and out:getRenderTime() or 0
      -- an --offline smoke run has no D0 output to check; a live run must have rendered blocks
      local bad = #runtimeErrors > 0 or (not offline and (out == nil or rendered <= 0))
      if #runtimeErrors > 0 then print("three rooms smoke errors: " .. table.concat(runtimeErrors, " | ")) end
      if out and rendered <= 0 then print("three rooms smoke: D0 produced no blocks") end
      love.event.quit(bad and 1 or 0)
    end
  end
end

local function toggleDream()
  dreamOpen = not dreamOpen
  if dreamOpen then
    space:rewire("basement", "sunroom", { bleed = 0.55, muffle = 0.35 })
    addLog("Dream corridor opens: Basement <-> Sunroom")
  else
    space:removeEdge("basement", "sunroom")
    addLog("Dream corridor closes")
  end
end

function love.keypressed(key)
  if ov and ov:keypressed(key) then return end
  if key == "escape" then love.event.quit(); return end
  if not bed then return end
  if key == "1" or key == "2" or key == "3" then
    local r = ROOMS[tonumber(key)]
    space:moveTo(r)
    addLog("walk to " .. ROOM[r].name)
  elseif key == "w" then toggleDream()
  elseif key == "left" then radio:setFreq(radio:getState().freq - 0.2)
  elseif key == "right" then radio:setFreq(radio:getState().freq + 0.2)
  elseif key == "q" then radio:setFreq(radio:getState().freq - 0.5)
  elseif key == "e" then radio:setFreq(radio:getState().freq + 0.5)
  elseif key == "7" then radio:tune("d")
  elseif key == "8" then radio:tune("am")
  elseif key == "9" then radio:tune("f")
  elseif key == "p" then addLog(radio:togglePower() and "radio on" or "radio off")
  elseif key == "up" then mut:setDrift(math.min(1, mut:getDrift() + 0.1))
  elseif key == "down" then mut:setDrift(math.max(0, mut:getDrift() - 0.1))
  elseif key == "m" then mut:mutate(); addLog("Seeded mutation burst")
  elseif key == "4" then
    local on = not mx:isMuted("bed"); mx:setMute("bed", on); addLog("bed " .. (on and "muted" or "unmuted"))
  elseif key == "5" then
    local on = not mx:isMuted("world"); mx:setMute("world", on); addLog("world " .. (on and "muted" or "unmuted"))
  elseif key == "6" then
    local on = not mx:isSolo("world"); mx:setSolo("world", on); addLog("world solo " .. (on and "on" or "off"))
  elseif key == "x" then
    xfadeToWorld = not xfadeToWorld
    if xfadeToWorld then mx:crossfade("bed", "world", 1.5) else mx:crossfade("world", "bed", 1.5) end
    addLog("crossfade to " .. (xfadeToWorld and "world" or "bed"))
  end
end

-- ---------------------------------------------------------------------------------------------------------
-- Drawing
-- ---------------------------------------------------------------------------------------------------------
local function bar(x, y, w, h, frac, c)
  local g = love.graphics
  g.setColor(0.18, 0.2, 0.25, 1)
  g.rectangle("fill", x, y, w, h, 3, 3)
  g.setColor(c)
  g.rectangle("fill", x, y, w * math.max(0, math.min(1, frac or 0)), h, 3, 3)
end

local ROOM_POS = { lobby = { 250, 150 }, basement = { 110, 330 }, sunroom = { 390, 330 } }
local waveLine = {}

local function drawRooms()
  local g = love.graphics
  local function link(a, b, dream)
    local pa, pb = ROOM_POS[a], ROOM_POS[b]
    if dream then g.setColor(0.85, 0.55, 0.95, 0.9); g.setLineWidth(3) else g.setColor(0.45, 0.48, 0.56, 1); g.setLineWidth(2) end
    g.line(pa[1], pa[2], pb[1], pb[2])
    g.setLineWidth(1)
  end
  link("lobby", "basement")
  link("lobby", "sunroom")
  if dreamOpen then link("basement", "sunroom", true) end
  local loc = space:getLocation()
  local martha = roam:getCharacter("martha")
  for _, r in ipairs(ROOMS) do
    local p, info = ROOM_POS[r], ROOM[r]
    local c = info.colour
    local here = loc == r
    local sides = 4 + math.floor(visualDrift * 6 + 0.5)
    g.push()
    g.translate(p[1], p[2])
    g.rotate(visualWalk * 0.6)
    g.setColor(c[1], c[2], c[3], here and 0.55 or 0.22)
    if sides <= 4 then g.rectangle("fill", -62, -40, 124, 80, 8, 8)
    else g.polygon("fill", unpack((function()
      local pts = {}
      for i = 0, sides - 1 do
        local a = i / sides * math.pi * 2 - math.pi / 2
        pts[#pts + 1] = math.cos(a) * 66; pts[#pts + 1] = math.sin(a) * 46
      end
      return pts
    end)())) end
    g.setColor(c[1], c[2], c[3], here and 1 or 0.6)
    if sides <= 4 then g.rectangle("line", -62, -40, 124, 80, 8, 8) end
    g.pop()
    g.setColor(0.95, 0.95, 0.97, 1)
    g.print(info.name, p[1] - 30, p[2] - 30)
    g.setColor(0.8, 0.82, 0.88, 1)
    g.print(("rx %.2f  %s"):format(info.reception, info.key), p[1] - 32, p[2] - 12)
    local em = space:getEmitter("room:" .. r)
    g.print(("heard %.2f"):format(em.outGain or 0), p[1] - 30, p[2] + 6)
    if here then g.setColor(1, 1, 1, 1); g.print("you", p[1] - 10, p[2] + 22) end
    if martha and martha.node == r then
      g.setColor(1, 0.55, 0.75, 1)
      g.circle("fill", p[1] + 44, p[2] + 26, 7)
      g.print("M", p[1] + 40, p[2] + 18)
    end
  end
end

local function drawMeter(sig, name, label, x, y, colour)
  local g = love.graphics
  local wave, n = sig:getWaveform(name)
  local lvl = sig:getLevel(name)
  local w, h = 260, 60
  g.setColor(0.12, 0.13, 0.17, 1)
  g.rectangle("fill", x, y, w, h, 4, 4)
  g.setColor(colour)
  local k = 0
  if n and n >= 2 then
    local step = math.max(1, math.floor(n / w))
    for i = 1, n, step do
      k = k + 1
      waveLine[k * 2 - 1] = x + (i - 1) / (n - 1) * w
      waveLine[k * 2] = y + h / 2 - (wave[i] or 0) * h * 0.48
    end
    for i = k * 2 + 1, #waveLine do waveLine[i] = nil end
    if k >= 2 then g.line(waveLine) end
  end
  local bands = sig:getSpectrum(name)
  if bands then
    local bw = w / #bands
    for i, v in ipairs(bands) do
      g.setColor(colour[1], colour[2], colour[3], 0.35)
      g.rectangle("fill", x + (i - 1) * bw, y + h - v * h, bw - 1, v * h)
    end
  end
  g.setColor(0.85, 0.87, 0.92, 1)
  g.print(("%s  peak %.2f  rms %.3f"):format(label, lvl.peak or 0, lvl.rms or 0), x, y + h + 4)
  bar(x, y + h + 22, w, 8, (lvl.rms or 0) * 4, colour)
  bar(x, y + h + 32, w, 4, lvl.peak or 0, { 0.95, 0.9, 0.6, 1 })
end

function love.draw()
  local g = love.graphics
  g.clear(0.07 + 0.07 * visualDrift, 0.08, 0.12 + 0.08 * visualDrift - 0.02 * visualWalk, 1)
  if not bed then
    g.setColor(1, 0.6, 0.4, 1); g.print(status or "loading", 20, 20); return
  end
  g.setColor(0.92, 0.93, 0.96, 1)
  g.print("lovevox  -  Three rooms (v1.4 PoC)" .. (offline and "   [offline]" or ""), 24, 16)
  if status then g.setColor(1, 0.75, 0.4, 1); g.print(status, 24, 36) end
  drawRooms()

  local x, y = 520, 50
  local martha = roam:getCharacter("martha")
  g.setColor(1, 0.55, 0.75, 1)
  g.print(("MARTHA   in %s   presence %.2f   chimes %d"):format(ROOM[martha.node] and ROOM[martha.node].name or tostring(martha.node),
    martha.presence or 0, martha.motifs or 0), x, y)
  bar(x, y + 20, 300, 8, martha.presence or 0, { 1, 0.55, 0.75, 1 })

  local rs = radio:getState()
  y = y + 44
  g.setColor(0.6, 0.82, 1, 1)
  g.print(("RADIO %s   %.1f MHz   station %s   key %s"):format(rs.on and "ON" or "OFF", rs.freq,
    tostring(rs.station or "-"), tostring(rs.key or "-")), x, y)
  g.print(("reception %.2f   tuning %.2f   clarity %.2f"):format(rs.reception or 0, rs.tuningMatch or 0, rs.signal_clarity or 0), x, y + 18)
  bar(x, y + 38, 300, 8, rs.signal_clarity or 0, { 0.45, 0.72, 0.98, 1 })

  local key = am:getKey()
  local pad = am:getLayer("pad")
  y = y + 60
  g.setColor(0.55, 0.88, 0.65, 1)
  g.print(("BED   key %s   pad gain %.2f (thins with radio clarity)"):format(
    type(key) == "table" and tostring(key.raw) or tostring(key), pad and pad.effectiveGain or 0), x, y)

  local mu = mut:getTelemetry()
  y = y + 28
  g.setColor(0.95, 0.62, 0.4, 1)
  g.print(("DRIFT %.2f   walk %+.2f   bursts %d"):format(mu.drift, mu.driftWalk, mu.mutations), x, y)
  bar(x, y + 20, 300, 8, mu.drift, { 0.92, 0.52, 0.32, 1 })

  y = y + 42
  g.setColor(0.85, 0.87, 0.92, 1)
  g.print("MIXER (slot volumes)", x, y)
  local t = mx:getTelemetry()
  for i, s in ipairs(t.slots) do
    local yy = y + 20 + (i - 1) * 22
    g.setColor(0.85, 0.87, 0.92, 1)
    g.print(("%-6s %.2f%s%s%s"):format(s.id, s.effectiveGain, s.mute and "  MUTE" or "", s.solo and "  SOLO" or "",
      s.fading and "  fading" or ""), x, yy)
    bar(x + 150, yy + 4, 150, 10, s.effectiveGain, s.id == "bed" and { 0.55, 0.88, 0.65, 1 } or { 0.6, 0.75, 1, 1 })
  end

  drawMeter(sigBed, "bed", "bed slot", 24, 470, { 0.55, 0.88, 0.65, 1 })
  drawMeter(sigWorld, "world", "world slot", 320, 470, { 0.6, 0.75, 1, 1 })

  g.setColor(0.55, 0.62, 0.7, 1)
  g.printf("1/2/3 Rooms   W Dream corridor   Left/Right/Q/E/7/8/9 Radio   P Power   Up/Down Drift   M Mutate   4 Mute bed   5 Mute world   6 Solo world   X Crossfade   F3 HUD   Esc Quit",
    24, 580, 640)
  g.setColor(0.75, 0.78, 0.84, 1)
  for i, line in ipairs(log) do g.print(line, 24, 612 + (i - 1) * 17) end
  if ov then ov:draw() end
end

function love.quit()
  shutdown()
end

-- for the re-entry check: release what this run created, as quit does
function love.shutdownThreeRooms()
  shutdown()
end

-- for probes and the headless smoke test
function love.getThreeRooms()
  return { bed = bed, world = world, clock = clock, worldClock = worldClock, output = out, overlay = ov,
    space = space, roaming = roam, radio = radio, adaptive = am, mutate = mut, mixer = mx,
    errors = runtimeErrors, offline = offline,
    signalsBed = sigBed, signalsWorld = sigWorld, dreamOpen = dreamOpen, status = status }
end

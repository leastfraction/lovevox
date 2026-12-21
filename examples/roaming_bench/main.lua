-- Roaming bench (v1.4 E4): roaming characters, a carried radio and the voice manager.
-- From the repo root:  love examples/roaming_bench
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
--
-- Three rooms in a row: Lobby (reception 0.85) - Basement (0.2) - Rooftop (1.0), in a graph space.
-- Martha patrols Lobby -> Basement -> Rooftop -> Basement -> ...; her warm drone follows her presence
-- (a macro driven by roaming), and when she arrives in your room she plays a three-note chime through
-- the voice manager.
-- You carry a radio with three stations: 88.5 (key D), 96.0 (key Am), 104.3 (key F). Each station has its
-- own tone; between stations you hear filtered static. signal_clarity = reception * tuning, so the
-- Basement smothers the stations and the Rooftop clears them up.
--
-- Keys:
--   1 2 3       walk to Lobby, Basement, Rooftop
--   Left/Right  tune the radio down / up by 0.1 (Q / E by 0.5); 7 8 9 jump to a station
--   P           radio power on / off
--   Z X C V     play pad notes through the voice manager (held until released, or stolen)
--   B           cycle the pad's polyphony cap: 4, 2, 8
--   F3          debug overlay (space, voices and roaming sections)
--   Esc         quit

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
local spaceMod = requireLib("sunvox.space")
local macrosMod = requireLib("sunvox.macros")
local voicesMod = requireLib("sunvox.voices")
local roamingMod = requireLib("sunvox.roaming")
local overlayMod = requireLib("sunvox.overlay")

local proj, clock, out, ov, space, macros, voices, pad, roam, radio
local offline, status
local time = 0
local log = {}
local held = {}           -- pad key -> voice handle
local stolenSeen = 0
local CAPS = { 4, 2, 8 }
local capIx = 1

local ROOMS = { "lobby", "basement", "rooftop" }
local ROOM_NAMES = { lobby = "Lobby", basement = "Basement", rooftop = "Rooftop" }
local STATIONS = {
  { id = "d", freq = 88.5, key = "D" },
  { id = "am", freq = 96.0, key = "Am" },
  { id = "f", freq = 104.3, key = "F" },
}
local PAD = { z = "C4", x = "E4", c = "G4", v = "B4" }

local function addLog(text)
  table.insert(log, 1, ("%5.2f  %s"):format(time, text))
  log[8] = nil
end

local function wantOffline(args)
  for i = 1, #(args or {}) do if args[i] == "--offline" then return true end end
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

local function stepAudio(dt)
  if clock then clock:update(dt) end
  sunvox.update(dt)
end

local function buildProject()
  local modules = {
    { name = "Martha", type = "Generator", ctls = { Volume = 60, Waveform = 2, Attack = 400, Release = 400, Sustain = 1 } },
    { name = "MarthaAmp", type = "Amplifier", ctls = { Volume = 0 } },
    { name = "Chime", type = "FM", ctls = { ["C.Volume"] = 90, ["C.Sustain"] = 0, ["C.Release"] = 90 } },
    { name = "Pad", type = "Generator", ctls = { Volume = 55, Waveform = 1, Release = 60, Sustain = 1 } },
    { name = "Static", type = "Generator", ctls = { Volume = 45, Waveform = 4, Attack = 0, Release = 0, Sustain = 1 } },
    { name = "StaticFilter", type = "Filter Pro", ctls = { Type = 0, Freq = 3500 } },
    { name = "StaticAmp", type = "Amplifier", ctls = { Volume = 0 } },
    { name = "RadioVerb", type = "Reverb", ctls = { Dry = 256, Wet = 60 } },
  }
  local routes = {
    { "Martha", "MarthaAmp" }, { "MarthaAmp", "Output" },
    { "Chime", "Output" }, { "Pad", "Output" },
    { "Static", "StaticFilter" }, { "StaticFilter", "StaticAmp" }, { "StaticAmp", "Output" },
  }
  for _, s in ipairs(STATIONS) do
    local src, amp = "Station " .. s.id, "StationAmp " .. s.id
    modules[#modules + 1] = { name = src, type = "Generator", ctls = { Volume = 45, Waveform = 0, Attack = 50, Release = 50, Sustain = 1 } }
    modules[#modules + 1] = { name = amp, type = "Amplifier", ctls = { Volume = 0 } }
    routes[#routes + 1] = { src, "RadioVerb" }
    routes[#routes + 1] = { "RadioVerb", amp }
    routes[#routes + 1] = { amp, "Output" }
  end
  proj = assert(sunvox.new())
  proj:buildGraph({ scaled = "real", modules = modules, routes = routes })
end

local function buildWorld()
  space = spaceMod.new(proj, { mode = "graph", smoothing = 0.12 })
  space:addNode("lobby", { reverb = 0.25, reception = 0.85, key = "C" })
  space:addNode("basement", { reverb = 0.8, damping = 0.5, reception = 0.2, key = "Am" })
  space:addNode("rooftop", { reverb = 0.1, reception = 1.0, key = "F" })
  space:addEdge("lobby", "basement", { bleed = 0.45, muffle = 0.6, pan = -0.6, fade = 0.8 })
  space:addEdge("basement", "rooftop", { bleed = 0.4, muffle = 0.65, pan = 0.6, fade = 0.8 })
  space:setLocation("lobby")

  macros = macrosMod.new()
  macros:add("martha_presence")
  macros:map("martha_presence", { proj = proj, module = "MarthaAmp", ctl = "Volume", from = 0, to = 256 })

  -- tracks: 0..3 chime motifs, 4..11 pad, 12..31 left to the clock
  voices = voicesMod.new(proj, { tracks = { first = 0, last = 3 } })
  pad = voicesMod.new(proj, { tracks = { first = 4, last = 11 }, maxVoices = CAPS[1], steal = "oldest" })

  roam = roamingMod.new(space, { macros = macros, voices = voices })
  roam:addCharacter("martha", {
    node = "basement", transit = 2.5, presenceMacro = "martha_presence",
    motifCooldown = 3,
    motif = { module = "Chime", notes = { "E6", "G6", "B6" }, step = 0.16, duration = 0.6 },
    onMotif = function(_, reason) addLog("Martha plays her chime (" .. reason .. ")") end,
  })
  roam:setPath("martha", { "lobby", "basement", "rooftop", "basement" }, { speed = 2.5, loop = true })

  radio = roam:addRadio("radio", {
    stations = STATIONS, station = "d", smoothing = 0.1,
    staticTarget = { module = "StaticAmp", ctl = "Volume", min = 0, max = 200 },
    onUpdate = function(st)
      -- the matched station's tone follows signal clarity; the others stay silent
      for _, s in ipairs(STATIONS) do
        local v = (st.station == s.id) and st.signal_clarity or 0
        proj:setBase("StationAmp " .. s.id, "Volume", math.floor(v * 230 + 0.5), { scaled = 0 })
      end
    end,
  })
end

local function startClock()
  clock = assert(clockMod.new(proj, { bpm = 90, beatsPerBar = 4, lookahead = 0.1 }))
  clock:everyAhead("bar", function(_, _, beat)
    clock:at(beat, { module = "Martha", note = "D3", vel = 0.7, durationBeats = 4.2 })
    clock:at(beat, { module = "Martha", note = "A3", vel = 0.5, durationBeats = 4.2 })
  end)
  clock:start()
  local NOTES = { d = "D4", am = "A3", f = "F4" }
  for _, s in ipairs(STATIONS) do proj:note("Station " .. s.id, NOTES[s.id], 0.8) end
  proj:note("Static", "C4", 0.8)
end

function love.load(args)
  offline = wantOffline(args)
  if not sunvox.isInitialized() then
    local ok, err = sunvox.init{ offline = true, freq = 48000, libpath = libPath() }
    if not ok then status = tostring(err); return end
  end
  if not offline then
    local o, err = outputMod.new{ sampleRate = 48000, block = 480, buffers = 7, limiter = true,
      onBlock = function(bs) stepAudio(bs) end }
    if o then out = o else
      offline = true
      status = "no LÖVE output (" .. tostring(err):sub(1, 50) .. "); rendering offline"
    end
  end
  buildProject()
  buildWorld()
  startClock()
  space:update(0)
  roam:update(0)
  ov = overlayMod.new{ proj = proj, clock = clock, output = out, space = space, macros = macros, voices = pad,
    roaming = roam, toggleKey = "f3", title = "roaming bench", x = 600, y = 330, width = 380 }
  status = status or (offline and "offline" or "LÖVE output (D0)")
  addLog("Lobby. Martha is on her way.")
end

function love.update(dt)
  dt = math.min(dt, 0.1)
  if ov then ov:update(dt) end
  if not proj then return end
  time = time + dt
  space:update(dt)
  roam:update(dt)
  voices:update(dt)
  pad:update(dt)
  macros:update(dt)
  local st = pad:getTelemetry().stolenCount
  if st > stolenSeen then addLog(("pad: %d voice(s) stolen"):format(st - stolenSeen)); stolenSeen = st end
  if out then
    local n, err = out:update()
    if not n then addLog("output: " .. tostring(err)) end
  else
    stepAudio(dt)
    local n = math.floor(dt * (sunvox.getSampleRate() or 48000))
    if n > 0 then sunvox.render(n) end
  end
end

local function walk(room)
  space:moveTo(room)
  addLog("walk to " .. ROOM_NAMES[room])
end

local function padDown(key)
  if held[key] and held[key]:isAlive() then return end
  local h, err = pad:play{ module = "Pad", note = PAD[key], vel = 0.8, tag = key }
  if h then held[key] = h else addLog("pad: " .. tostring(err)) end
end

local function padUp(key)
  local h = held[key]
  if h then
    local ok, err = h:release()
    if not ok then addLog("pad " .. key:upper() .. ": " .. tostring(err) .. " (it was stolen)") end
    held[key] = nil
  end
end

function love.keypressed(key)
  if not proj then return end
  if ov and ov:keypressed(key) then return end
  if key == "escape" then love.event.quit()
  elseif key == "1" then walk("lobby")
  elseif key == "2" then walk("basement")
  elseif key == "3" then walk("rooftop")
  elseif key == "left" then radio:nudge(-0.1)
  elseif key == "right" then radio:nudge(0.1)
  elseif key == "q" then radio:nudge(-0.5)
  elseif key == "e" then radio:nudge(0.5)
  elseif key == "7" then radio:tune("d")
  elseif key == "8" then radio:tune("am")
  elseif key == "9" then radio:tune("f")
  elseif key == "p" then addLog(radio:togglePower() and "radio on" or "radio off")
  elseif PAD[key] then padDown(key)
  elseif key == "b" then
    capIx = capIx % #CAPS + 1
    pad:setMaxVoices(CAPS[capIx])
    addLog("pad polyphony cap " .. CAPS[capIx])
  end
end

function love.keyreleased(key)
  if PAD[key] then padUp(key) end
end

local ROOM_X = { lobby = 70, basement = 280, rooftop = 490 }

local function bar(x, y, w, h, frac, r, g, b)
  local gfx = love.graphics
  gfx.setColor(0.18, 0.19, 0.23)
  gfx.rectangle("fill", x, y, w, h)
  gfx.setColor(r, g, b)
  gfx.rectangle("fill", x, y, w * math.max(0, math.min(1, frac or 0)), h)
end

function love.draw()
  local g = love.graphics
  g.clear(0.07, 0.08, 0.1)
  if not proj then g.setColor(1, 1, 1); g.print("SunVox: " .. tostring(status), 24, 24); return end
  g.setColor(0.9, 0.9, 0.92)
  g.print("Roaming bench (v1.4 E4)   " .. tostring(status), 24, 12)
  g.print("1/2/3 walk   Left/Right or Q/E tune   7/8/9 stations   P radio power   Z X C V pad   B pad cap   F3 overlay   Esc quit", 24, 32)

  local here = space:getLocation()
  for _, r in ipairs(ROOMS) do
    local x = ROOM_X[r]
    local n = space:getNode(r)
    g.setColor(r == here and { 0.2, 0.32, 0.45 } or { 0.13, 0.14, 0.17 })
    g.rectangle("fill", x, 80, 180, 150, 6, 6)
    g.setColor(0.85, 0.87, 0.9)
    g.print(ROOM_NAMES[r], x + 12, 90)
    g.setColor(0.6, 0.64, 0.7)
    g.print(("reception %.2f"):format(n.reception), x + 12, 110)
    if r == here then g.setColor(1, 0.9, 0.4); g.print("you", x + 12, 195) end
  end
  local m = roam:getCharacter("martha")
  if m.node and ROOM_X[m.node] then
    local x = ROOM_X[m.node] + 110
    if m.moving and m.destination and ROOM_X[m.destination] then x = x + (ROOM_X[m.destination] - ROOM_X[m.node]) * 0.5 end
    g.setColor(1, 0.6, 0.75)
    g.circle("fill", x, 170, 12)
    g.print("Martha" .. (m.moving and " (walking)" or ""), x - 30, 140)
  end

  g.setColor(0.75, 0.85, 1)
  g.print(("Martha: in %s%s   presence %.2f   chimes %d"):format(tostring(m.node),
    m.destination and (" -> " .. tostring(m.destination)) or "", m.presence, m.motifs), 40, 250)
  bar(420, 253, 160, 10, m.presence, 1, 0.6, 0.75)

  -- radio dial
  local st = radio:getState()
  local x0, x1, y = 60, 640, 330
  local function fx(f) return x0 + (f - 87) / (106 - 87) * (x1 - x0) end
  g.setColor(0.2, 0.21, 0.26); g.rectangle("fill", x0, y, x1 - x0, 8)
  for _, s in ipairs(STATIONS) do
    local sx = fx(s.freq)
    g.setColor(st.station == s.id and { 0.5, 0.95, 0.6 } or { 0.6, 0.62, 0.68 })
    g.rectangle("fill", sx - 1, y - 10, 3, 28)
    g.print(("%.1f %s"):format(s.freq, s.key), sx - 22, y + 22)
  end
  g.setColor(1, 0.85, 0.3)
  local dx = math.max(x0, math.min(x1, fx(st.freq)))
  g.polygon("fill", dx - 6, y - 18, dx + 6, y - 18, dx, y - 8)
  g.setColor(0.9, 0.9, 0.92)
  g.print(("Radio %s   %.2f MHz   station %s   key %s"):format(st.on and "on" or "off", st.freq,
    tostring(st.station or "-"), tostring(st.key or "-")), 40, 290)
  g.setColor(0.75, 0.85, 1)
  g.print(("reception %.2f   tuning %.2f"):format(st.reception, st.tuningMatch), 420, 290)
  g.print(("clarity %.2f"):format(st.signal_clarity), 40, 385)
  bar(140, 388, 200, 10, st.signal_clarity, 0.4, 0.85, 0.5)
  g.print(("static %.2f"):format(st.static), 370, 385)
  bar(460, 388, 200, 10, st.static, 0.8, 0.8, 0.85)

  -- pad voices
  local t = pad:getTelemetry()
  g.setColor(0.75, 0.85, 1)
  g.print(("Pad voices: %d of %d   stolen %d   rejected %d   (steal oldest)"):format(t.active, t.maxVoices,
    t.stolenCount, t.rejectedCount), 40, 430)
  for i = 0, 7 do
    local x = 40 + i * 60
    local v
    for _, vv in ipairs(t.voices) do if vv.track == 4 + i then v = vv end end
    g.setColor(v and { 0.45, 0.75, 0.95 } or { 0.16, 0.17, 0.2 })
    g.rectangle("fill", x, 455, 50, 40, 4, 4)
    g.setColor(0.9, 0.9, 0.92)
    if v then g.print(tostring(v.tag or ""):upper() .. " " .. tostring(v.note), x + 6, 466) end
  end
  local kx = 540
  for _, key in ipairs({ "z", "x", "c", "v" }) do
    local h = held[key]
    if h and not h:isAlive() then
      g.setColor(1, 0.6, 0.4)
      g.print(key:upper() .. " stolen", kx, 466)
      kx = kx + 80
    end
  end

  g.setColor(0.6, 0.62, 0.68)
  for i, line in ipairs(log) do g.print(line, 40, 520 + i * 18) end
  if ov then ov:draw() end
end

function love.quit()
  if out then pcall(out.close, out) end
  if clock then pcall(clock.stop, clock) end
  if sunvox.isInitialized() then sunvox.deinit() end
end

-- for the headless smoke test
function love.getRoamingBench()
  return { proj = proj, clock = clock, output = out, overlay = ov, space = space, macros = macros,
    voices = voices, pad = pad, roaming = roam, radio = radio, held = held, cap = CAPS[capIx], status = status }
end

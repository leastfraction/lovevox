-- Space bench (v1.4 E2 + E3): graph and plane spaces, zones, emitters and a voice budget with sunvox/space.lua.
-- From the repo root:  love examples/space_bench
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
--
-- Graph mode: three rooms in a row, Lobby - Generator Room - Rooftop. Each room has its own acoustics
-- (reverb, reception, key) and its own looping sound: a radio tune in the Lobby, a generator hum in the
-- Generator Room, wind and chimes on the Rooftop. Every sound goes through its own Amplifier (volume and
-- balance) and Filter Pro (cutoff), which the space drives. Rooms next door bleed in, muffled.
--
-- Plane mode: a 2D map with zones from Aseprite-style slice data (a hall, a cave, open air) and emitters
-- scattered from a seed (drips in the cave, birds outside) plus a generator. Walk with WASD or the arrows;
-- sounds pan left and right and grow muffled with distance.
--
-- Keys:
--   Tab       switch graph / plane
--   1 2 3     graph: walk to Lobby, Generator Room, Rooftop (Left / Right step along the row)
--   WASD      plane: walk (or arrow keys)
--   R         graph: dream rewiring (Lobby - Rooftop open, Generator Room sealed off, then back)
--   B         cycle the voice budget: 1, 2, 4, unlimited
--   F3        debug overlay (with the space section)
--   Esc       quit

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
local overlayMod = requireLib("sunvox.overlay")

local proj, clock, out, ov
local graph, plane
local mode = "graph"
local offline, status
local time = 0
local log = {}
local dream = false
local BUDGETS = { 4, 1, 2 }
local budgetIx = 1
local keysDown = {}

local ROOMS = { "lobby", "generator", "rooftop" }
local ROOM_NAMES = { lobby = "Lobby", generator = "Generator Room", rooftop = "Rooftop" }

-- Aseprite JSON export (as text, the way Aseprite writes it): zones and emitters of the plane map.
local ASEPRITE = [[{ "meta": { "slices": [
  { "name": "zone:hall",  "data": "reverb=0.35, key=C, reception=1", "keys": [ { "bounds": { "x": 40, "y": 300, "w": 260, "h": 220 } } ] },
  { "name": "zone:cave",  "data": "reverb=0.85, damping=0.6, key=Am, reception=0.3, feather=40", "keys": [ { "bounds": { "x": 560, "y": 60, "w": 300, "h": 220 } } ] },
  { "name": "snd:generator", "data": "priority=1", "keys": [ { "bounds": { "x": 420, "y": 380, "w": 40, "h": 40 }, "pivot": { "x": 20, "y": 20 } } ] },
  { "name": "ui:title", "keys": [ { "bounds": { "x": 0, "y": 0, "w": 10, "h": 10 } } ] }
] } }]]

local function addLog(text)
  table.insert(log, 1, ("%5.2f  %s"):format(time, text))
  log[7] = nil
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

local function current() return mode == "graph" and graph or plane end

local modules = {
  { name = "RadioVerb", type = "Reverb", ctls = { Dry = 256, Wet = 90 } },
}

local chains = {}   -- emitter id -> { filter, amp, source }

local function addChain(id, sourceName, sourceType, ctls)
  local f, a = id .. " filter", id .. " amp"
  modules[#modules + 1] = { name = sourceName, type = sourceType, ctls = ctls }
  modules[#modules + 1] = { name = f, type = "Filter Pro", ctls = { Type = 0, Freq = 12000 } }
  modules[#modules + 1] = { name = a, type = "Amplifier", ctls = { Volume = 0 } }
  chains[id] = { filter = f, amp = a, source = sourceName }
  return {
    gain = { module = a, ctl = "Volume", min = 0, max = 256 },
    pan = { module = a, ctl = "Balance" },
    muffle = { module = f, ctl = "Freq", open = 12000, closed = 400, unit = "hz" },
  }
end

local function buildProject()
  local targets = {}
  targets.radio = addChain("radio", "Radio", "Generator", { Volume = 70, Waveform = 1, Release = 40, Sustain = 1 })
  targets.hum = addChain("hum", "Hum", "Generator", { Volume = 90, Waveform = 3, Attack = 200, Release = 200, Sustain = 1 })
  targets.wind = addChain("wind", "Wind", "Generator", { Volume = 50, Waveform = 4, Attack = 300, Release = 300, Sustain = 1 })
  targets.pgen = addChain("pgen", "PlaneGen", "Generator", { Volume = 90, Waveform = 3, Attack = 200, Release = 200, Sustain = 1 })
  for i = 1, 4 do
    targets["drip" .. i] = addChain("drip" .. i, "Drip" .. i, "FM", { ["C.Volume"] = 80, ["C.Sustain"] = 0, ["C.Release"] = 40 })
  end
  for i = 1, 4 do
    targets["bird" .. i] = addChain("bird" .. i, "Bird" .. i, "Generator", { Volume = 50, Waveform = 0, Release = 20, Sustain = 0 })
  end
  proj = assert(sunvox.new())
  local routes = { { "Radio", "RadioVerb" }, { "RadioVerb", "radio filter" } }
  for id, c in pairs(chains) do
    if id ~= "radio" then routes[#routes + 1] = { c.source, c.filter } end
    routes[#routes + 1] = { c.filter, c.amp }
    routes[#routes + 1] = { c.amp, "Output" }
  end
  proj:buildGraph({ scaled = "real", modules = modules, routes = routes })
  return targets
end

local planeEmitters = {}   -- ids on the plane, for drawing

local function buildSpaces(targets)
  graph = spaceMod.new(proj, { mode = "graph", budget = 4, smoothing = 0.12 })
  graph:addNode("lobby", { reverb = 0.25, reception = 1, key = "C" })
  graph:addNode("generator", { reverb = 0.7, damping = 0.3, reception = 0.45, key = "Am" })
  graph:addNode("rooftop", { reverb = 0.1, reception = 0.8, key = "F" })
  graph:addEdge("lobby", "generator", { bleed = 0.45, muffle = 0.6, pan = 0.6, fade = 0.8 })
  graph:addEdge("generator", "rooftop", { bleed = 0.4, muffle = 0.65, pan = 0.6, fade = 0.8 })
  graph:setLocation("lobby")
  graph:addEmitter("radio", { node = "lobby", targets = targets.radio })
  graph:addEmitter("hum", { node = "generator", targets = targets.hum })
  graph:addEmitter("wind", { node = "rooftop", targets = targets.wind })

  plane = spaceMod.new(proj, { mode = "plane", budget = 4, smoothing = 0.08, refDist = 60, maxDist = 520,
    rolloff = "inverse", panWidth = 360, listener = { x = 160, y = 420 } })
  plane:loadAsepriteSlices(ASEPRITE, { prefix = "zone:", asZones = true })
  plane:loadAsepriteSlices(ASEPRITE, { onSlice = function(entry)
    if entry.id == "generator" then
      plane:setEmitter("generator", { targets = targets.pgen, priority = 1 })
      planeEmitters[#planeEmitters + 1] = { id = "generator", kind = "gen" }
    end
  end })
  -- seeded scatter: drips inside the cave, birds in the open air on the right
  local drips = plane:scatter("cave", 4, { seed = 7, prefix = "drip", minSpacing = 50 })
  for i, id in ipairs(drips) do
    plane:setEmitter(id, { targets = targets["drip" .. i] })
    planeEmitters[#planeEmitters + 1] = { id = id, kind = "drip" }
  end
  local birds = plane:scatter({ x = 330, y = 40, w = 220, h = 220 }, 4, { seed = 11, prefix = "bird", minSpacing = 45 })
  for i, id in ipairs(birds) do
    plane:setEmitter(id, { targets = targets["bird" .. i] })
    planeEmitters[#planeEmitters + 1] = { id = id, kind = "bird" }
  end
end

local RADIO_TUNE = { "C4", "E4", "G4", "E4", "A4", "G4", "E4", "D4" }
local birdClock = 0

local function startClock()
  clock = assert(clockMod.new(proj, { bpm = 100, beatsPerBar = 4, lookahead = 0.1 }))
  local step = 0
  clock:everyAhead("1/8", function(_, _, beat)
    local s = step % 8
    step = step + 1
    clock:at(beat, { module = "Radio", note = RADIO_TUNE[s + 1], vel = 0.6, durationBeats = 0.4 })
    if s % 4 == 0 then
      clock:at(beat, { module = "Hum", note = "C2", vel = 0.8, durationBeats = 4 })
      clock:at(beat, { module = "PlaneGen", note = "C2", vel = 0.8, durationBeats = 4 })
    end
    if s % 2 == 1 then clock:at(beat, { module = "Wind", note = "G4", vel = 0.35, durationBeats = 1.5 }) end
  end)
  clock:everyAhead("1/4", function(_, _, beat)
    birdClock = birdClock + 1
    local d = (birdClock % 4) + 1
    clock:at(beat, { module = "Drip" .. d, note = "C6", vel = 0.7, durationBeats = 0.1 })
    clock:at(beat + 0.5, { module = "Bird" .. ((birdClock + 1) % 4 + 1), note = "C7", vel = 0.5, durationBeats = 0.08 })
  end)
  clock:start()
end

-- Only the current mode's emitters sound: the other space's emitters are disabled (their gain targets
-- go to minimum), and come back when that mode is entered again.
local function applyMode()
  for _, id in ipairs(graph:listEmitters()) do graph:setEmitter(id, { enabled = mode == "graph" }) end
  for _, id in ipairs(plane:listEmitters()) do plane:setEmitter(id, { enabled = mode == "plane" }) end
  if ov then ov.space = current() end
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
  local targets = buildProject()
  buildSpaces(targets)
  startClock()
  applyMode()
  ov = overlayMod.new{ proj = proj, clock = clock, output = out, space = graph, toggleKey = "f3",
    title = "space bench", x = 640, y = 12, width = 350 }
  status = status or (offline and "offline" or "LÖVE output (D0)")
  addLog("graph: Lobby")
end

local function setBudgetIx(ix)
  budgetIx = ix
  local b = BUDGETS[ix]
  graph:setBudget(b)
  plane:setBudget(b)
  addLog("budget " .. (b or "unlimited"))
end

local function toggleDream()
  dream = not dream
  if dream then
    graph:rewire("lobby", "rooftop", { bleed = 0.5, muffle = 0.5, pan = 0.8 })
    graph:removeEdge("lobby", "generator")
    graph:removeEdge("generator", "rooftop")
    addLog("dream: Lobby - Rooftop open, Generator Room sealed")
  else
    graph:removeEdge("lobby", "rooftop")
    graph:addEdge("lobby", "generator", { bleed = 0.45, muffle = 0.6, pan = 0.6, fade = 0.8 })
    graph:addEdge("generator", "rooftop", { bleed = 0.4, muffle = 0.65, pan = 0.6, fade = 0.8 })
    addLog("dream over: the old exits are back")
  end
end

local function walkGraph(step)
  local loc = graph:getLocation()
  local ix = 1
  for i, r in ipairs(ROOMS) do if r == loc then ix = i end end
  ix = math.max(1, math.min(#ROOMS, ix + step))
  graph:moveTo(ROOMS[ix])
  addLog("walk to " .. ROOM_NAMES[ROOMS[ix]])
end

local function switchMode()
  mode = mode == "graph" and "plane" or "graph"
  applyMode()
  addLog(mode .. " mode")
end

function love.update(dt)
  dt = math.min(dt, 0.1)
  if ov then ov:update(dt) end
  if not proj then return end
  time = time + dt
  if mode == "plane" then
    local l = plane:getListener()
    local vx, vy = 0, 0
    if keysDown.a or keysDown.left then vx = vx - 1 end
    if keysDown.d or keysDown.right then vx = vx + 1 end
    if keysDown.w or keysDown.up then vy = vy - 1 end
    if keysDown.s or keysDown.down then vy = vy + 1 end
    if vx ~= 0 or vy ~= 0 then
      local len = math.sqrt(vx * vx + vy * vy)
      local sp = 180 * dt
      plane:setListener(math.max(10, math.min(910, l.x + vx / len * sp)), math.max(50, math.min(640, l.y + vy / len * sp)))
    end
  end
  graph:update(dt)
  plane:update(dt)
  if out then
    local n, err = out:update()
    if not n then addLog("output: " .. tostring(err)) end
  else
    stepAudio(dt)
    local n = math.floor(dt * (sunvox.getSampleRate() or 48000))
    if n > 0 then sunvox.render(n) end
  end
end

function love.keypressed(key)
  if not proj then return end
  if ov and ov:keypressed(key) then return end
  keysDown[key] = true
  if key == "tab" then switchMode()
  elseif key == "escape" then love.event.quit()
  elseif key == "b" then setBudgetIx(budgetIx % #BUDGETS + 1)
  elseif mode == "graph" then
    if key == "1" then graph:moveTo("lobby"); addLog("walk to Lobby")
    elseif key == "2" then graph:moveTo("generator"); addLog("walk to Generator Room")
    elseif key == "3" then graph:moveTo("rooftop"); addLog("walk to Rooftop")
    elseif key == "left" then walkGraph(-1)
    elseif key == "right" then walkGraph(1)
    elseif key == "r" then toggleDream()
    end
  end
end

function love.keyreleased(key) keysDown[key] = nil end

local function bar(x, y, w, h, frac, r, g, b)
  love.graphics.setColor(0.18, 0.19, 0.23)
  love.graphics.rectangle("fill", x, y, w, h)
  love.graphics.setColor(r, g, b)
  love.graphics.rectangle("fill", x, y, w * math.max(0, math.min(1, frac)), h)
end

local function drawEmitterRow(sp, id, x, y, label)
  local e = sp:getEmitter(id)
  local g = love.graphics
  g.setColor(e.active and { 0.9, 0.9, 0.92 } or { 0.5, 0.52, 0.58 })
  g.print(("%-10s %-8s"):format(label or id, e.enabled == false and "off" or (e.active and "active" or "virtual")), x, y)
  bar(x + 150, y + 3, 120, 10, e.outGain, e.active and 0.4 or 0.3, e.active and 0.85 or 0.5, 0.5)
  g.setColor(0.75, 0.78, 0.82)
  local extra = e.distance and ("d %3d"):format(e.distance) or ("hops %s"):format(e.hops and tostring(e.hops) or "-")
  g.print(("aud %.2f  pan %+.2f  muffle %.2f  %s"):format(e.audibility, e.pan, e.muffle, extra), x + 280, y)
end

local ROOM_POS = { lobby = { 60, 120 }, generator = { 250, 120 }, rooftop = { 440, 120 } }

local function drawGraph()
  local g = love.graphics
  local loc = graph:getLocation()
  local tel = graph:getTelemetry()
  for _, e in ipairs(graph:listEdges()) do
    local a, b = ROOM_POS[e.from], ROOM_POS[e.to]
    if e.from < e.to then
      g.setColor(0.45, 0.5, 0.6); g.setLineWidth(2 + 6 * e.bleed)
      g.line(a[1] + 75, a[2] + 45, b[1] + 75, b[2] + 45)
      g.setLineWidth(1)
    end
  end
  -- dream edge lobby-rooftop drawn as an arc
  if graph:getEdge("lobby", "rooftop") then
    g.setColor(0.8, 0.5, 0.95); g.setLineWidth(3)
    g.line(135, 120, 300, 70, 515, 120)
    g.setLineWidth(1)
  end
  for _, id in ipairs(ROOMS) do
    local p = ROOM_POS[id]
    local n = graph:getNode(id)
    local here = id == loc
    g.setColor(here and 0.25 or 0.14, here and 0.35 or 0.16, here and 0.45 or 0.2)
    g.rectangle("fill", p[1], p[2], 150, 90, 6, 6)
    g.setColor(here and { 0.6, 0.85, 1 } or { 0.4, 0.42, 0.5 })
    g.rectangle("line", p[1], p[2], 150, 90, 6, 6)
    g.setColor(0.92, 0.92, 0.94)
    g.print(ROOM_NAMES[id], p[1] + 10, p[2] + 8)
    g.setColor(0.7, 0.74, 0.8)
    g.print(("reverb %.2f  key %s"):format(n.reverb, tostring(n.key)), p[1] + 10, p[2] + 32)
    g.print(("reception %.2f"):format(n.reception), p[1] + 10, p[2] + 52)
  end
  if tel.transitioning then
    g.setColor(1, 0.85, 0.4)
    g.print(("crossfading to %s  %.0f%%"):format(ROOM_NAMES[tel.to] or tel.to, tel.blend * 100), 60, 225)
  end
  if dream then g.setColor(0.85, 0.6, 1); g.print("DREAM: Lobby and Rooftop joined, Generator Room sealed", 60, 245) end
  local y = 280
  g.setColor(0.6, 0.8, 1); g.print("emitters", 60, y)
  for i, id in ipairs({ "radio", "hum", "wind" }) do drawEmitterRow(graph, id, 60, y + 24 * i) end
end

local function drawPlane()
  local g = love.graphics
  g.setColor(0.1, 0.12, 0.14); g.rectangle("fill", 20, 60, 900, 380)
  for _, id in ipairs(plane:listZones()) do
    local z = plane:getZone(id)
    if z.feather > 0 then
      g.setColor(0.3, 0.35, 0.5, 0.25)
      g.rectangle("fill", z.x - z.feather, z.y - z.feather + 0, z.w + 2 * z.feather, z.h + 2 * z.feather)
    end
    g.setColor(id == "cave" and 0.2 or 0.16, 0.2, id == "cave" and 0.3 or 0.24)
    g.rectangle("fill", z.x, z.y, z.w, z.h)
    g.setColor(0.5, 0.55, 0.65); g.rectangle("line", z.x, z.y, z.w, z.h)
    g.setColor(0.8, 0.82, 0.88)
    g.print(("%s  reverb %.2f  key %s"):format(id, z.reverb, tostring(z.key)), z.x + 6, z.y + 4)
  end
  for _, pe in ipairs(planeEmitters) do
    local e = plane:getEmitter(pe.id)
    local r = 6 + 10 * e.outGain
    if pe.kind == "gen" then g.setColor(0.95, 0.7, 0.3)
    elseif pe.kind == "drip" then g.setColor(0.4, 0.7, 1)
    else g.setColor(0.6, 0.95, 0.6) end
    if not e.active then g.setColor(0.4, 0.4, 0.45) end
    g.circle("fill", e.x, e.y, r)
    g.setColor(0.8, 0.8, 0.85); g.print(pe.id, e.x + 10, e.y - 6)
  end
  local l = plane:getListener()
  g.setColor(1, 0.4, 0.4); g.circle("fill", l.x, l.y, 8)
  g.setColor(1, 1, 1); g.circle("line", l.x, l.y, 12)
  local y = 455
  g.setColor(0.6, 0.8, 1); g.print("emitters (grey = virtual)", 40, y)
  for i, pe in ipairs(planeEmitters) do
    local col = (i - 1) % 2
    local row = math.floor((i - 1) / 2)
    drawEmitterRow(plane, pe.id, 40 + col * 470, y + 20 * (row + 1))
  end
end

function love.draw()
  local g = love.graphics
  g.clear(0.07, 0.08, 0.1)
  if not proj then g.setColor(1, 1, 1); g.print("SunVox: " .. tostring(status), 24, 24); return end
  local sp = current()
  local a = sp:getAcoustics()
  local tel = sp:getTelemetry()
  g.setColor(0.9, 0.9, 0.92)
  g.print(("Space bench (v1.4 E2 + E3)   %s mode   %s"):format(mode, tostring(status)), 24, 12)
  if mode == "graph" then
    g.print("Tab plane   1/2/3 or Left/Right walk   R dream rewiring   B budget   F3 overlay   Esc quit", 24, 32)
    drawGraph()
  else
    g.print("Tab graph   WASD / arrows walk   B budget   F3 overlay   Esc quit", 24, 32)
    drawPlane()
  end
  g.setColor(0.75, 0.85, 1)
  g.print(("acoustics: reverb %.2f  damping %.2f  reception %.2f  key %s  location %s"):format(a.reverb, a.damping,
    a.reception, tostring(a.key or "-"), tostring(a.location or tel.location or "-")), 24, 630)
  g.print(("budget %s   active %d   virtual %d   of %d"):format(tel.budget == math.huge and "unlimited" or tostring(tel.budget),
    tel.active, tel.virtual, tel.total), 24, 650)
  g.setColor(0.6, 0.62, 0.68)
  for i, line in ipairs(log) do g.print(line, 700, 440 + i * 18) end
  if ov then ov:draw() end
end

function love.quit()
  if out then pcall(out.close, out) end
  if clock then pcall(clock.stop, clock) end
  if sunvox.isInitialized() then sunvox.deinit() end
end

-- for the headless smoke test
function love.getSpaceBench()
  return { proj = proj, clock = clock, output = out, graph = graph, plane = plane, overlay = ov, mode = mode,
    dream = dream, budget = BUDGETS[budgetIx], chains = chains, status = status, planeEmitters = planeEmitters }
end

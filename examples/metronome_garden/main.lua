-- Metronome garden (P1): the v1.2 proof of concept. Clock, music, rhythm, seeded rng, units and snapshots together.
-- From the repo root:  love examples/metronome_garden
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
--
-- A metronome ticks the beat. Around it grow up to four "plants": Euclidean rhythm voices that play notes
-- from one scale. The seed decides how many hits each plant has and which notes the melody walks through,
-- so the same seed always grows the same garden.
--
-- Keys:
--   A / X          plant (add) / prune the last plant          Space   grow or prune by itself, one change every 4 bars
--   Left / Right   swing -/+ 0.05                             Up / Down   chance -/+ 0.05
--   T              tuning: 12-TET pentatonic / just pentatonic
--   , / .          filter cutoff darker / brighter (Hz)       - / =    garden volume -/+ 1 dB
--   [ / ]          tempo -/+ 4 bpm
--   N              new seed                                   R        replay this seed from the top
--   S              store the garden                           L        recall it with a 2-second morph
--   Esc            quit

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
local rhythm = requireLib("sunvox.rhythm")
local rng = requireLib("sunvox.rng")
local units = requireLib("sunvox.units")
local snapshot = requireLib("sunvox.snapshot")

local STEPS = 16
local MAX_PLANTS = 4
local MORPH = 2
local FIRST_SEED = 0x6A12DE07
local JUST = { 1, 9 / 8, 5 / 4, 3 / 2, 5 / 3 }          -- just major pentatonic

local proj, clock, offline, status
local sampleAcc = 0
local seed, root
local scale, tuning = nil, "tet"
local tick                                 -- the metronome voice
local plants = {}                          -- plants[i] = { voice, pulses, lit, hits }
local count = 3                            -- plants growing now
local swing, chance = 0, 1
local bpm = 96
local cutoff, volume = 3000, -3             -- Hz, dB
local grow = false                         -- Space: the garden changes by itself
local growStream, growHandle
local stored                               -- { snap = controller snapshot, state = garden settings }
local morph                                -- seconds left in a recall morph
local message = ""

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

-- Scales ---------------------------------------------------------------------------------------------------
local function makeScale()
  if tuning == "just" then return music.newRatioScale("D3", JUST) end
  return music.newScale("D3", "majorPentatonic")
end

-- Plants ---------------------------------------------------------------------------------------------------
-- Each plant is one Euclidean voice. Its shape comes from its own named child stream, so the seed fixes it
-- and adding or pruning other plants never changes it.
local KINDS = {
  { name = "bass",   module = "Bass",  step = "1/8",  pulses = { 3, 5 },    vel = 0.8 },
  { name = "melody", module = "Pluck", step = "1/16", pulses = { 4, 7 },    vel = 0.55 },
  { name = "bells",  module = "Bell",  step = "1/16", pulses = { 2, 4 },    vel = 0.4 },
  { name = "chimes", module = "Bell",  step = "1/8",  pulses = { 2, 3 },    vel = 0.35 },
}

local function plantNote(i, shape)
  local kind = KINDS[i]
  if kind.name == "bass" then
    return function() return scale:getFreq(shape:chance(0.75) and 1 or 4 - scale.size) end   -- root, sometimes the fifth below it (degree 4 is the fifth)
  elseif kind.name == "melody" then
    local walk = rng.newWalk(root:child("walk"), { start = shape:int(1, scale.size), min = 1, max = scale.size * 2 })
    return function()
      local d = walk:next()
      local degree = (d <= scale.size and d or scale.size * 2 + 1 - d) + 5      -- up and down, an octave above the bass
      return scale:getFreq(degree)
    end
  end
  return function() return scale:getFreq(shape:int(6, 10)) end                  -- bells and chimes, high
end

local function buildPlants()
  plants = {}
  for i = 1, MAX_PLANTS do
    local kind = KINDS[i]
    local shape = root:child("plant" .. i)
    local pulses = shape:int(kind.pulses[1], kind.pulses[2])
    local plant = { pulses = pulses, lit = {}, hits = 0 }
    plant.voice = rhythm.newVoice(clock, {
      module = kind.module, pattern = rhythm.euclid(pulses, STEPS, shape:int(0, 3)), step = kind.step,
      vel = kind.vel, swing = swing, freq = plantNote(i, shape), rng = root:child("chance" .. i):toFunction(),
      onStep = function(_, pos, _, played) plant.lit.pos, plant.lit.played = pos, played end,
    })
    plant.voice:setChance(chance)
    plants[i] = plant
  end
end

local function applyCount()
  for i, plant in ipairs(plants) do
    if i <= count then plant.voice:start("bar") else plant.voice:stop(); plant.lit = {} end
  end
end

local function setCount(n)
  count = math.max(1, math.min(MAX_PLANTS, n))
  applyCount()
end

-- Stop everything, reset every stream, and start again from the top of the seed on the next bar.
local function replay()
  tick:stop()
  for _, plant in ipairs(plants) do plant.voice:stop() end
  root = rng.newStream(seed)
  growStream = root:child("grow")
  buildPlants()
  tick:start("bar")
  applyCount()
end

local function setSeed(n)
  seed = n
  replay()
end

-- The beat where the next bar starts.
local function nextBar() return (math.floor(clock:getBeat() / 4 + 1e-9) + 1) * 4 end

-- Growing by itself: every 4 bars, add or prune one plant (never below one).
local function growStep()
  if not grow then growHandle = nil; return end
  local dir = growStream:chance(0.5) and 1 or -1
  if count + dir < 1 or count + dir > MAX_PLANTS then dir = -dir end
  setCount(count + dir)
  growHandle = clock:at(nextBar() + 16, growStep)
end

-- Dials (units) --------------------------------------------------------------------------------------------
local function applyDials()
  local ok, err = units.setCtl(proj, "Filter", "Freq", cutoff, "hz")
  if ok then ok, err = units.setCtl(proj, "Amp", "Volume", volume, "db") end
  if not ok and err then message = err end
end

-- Snapshots ------------------------------------------------------------------------------------------------
-- A garden state is the controller snapshot plus the settings the snapshot cannot see.
local function store()
  stored = { snap = snapshot.capture(proj), state = { seed = seed, count = count, swing = swing, chance = chance,
    tuning = tuning, bpm = bpm } }
  message = "garden stored"
end

local function recall()
  if not stored then message = "nothing stored yet (S stores)"; return end
  local st = stored.state
  local ok, err = snapshot.restore(proj, stored.snap, { seconds = MORPH })
  if not ok then message = tostring(err) end
  morph = MORPH
  tuning, swing, chance, bpm = st.tuning, st.swing, st.chance, st.bpm
  scale = makeScale()
  clock:setBpm(bpm)
  cutoff = units.getCtl(proj, "Filter", "Freq", "hz")
  volume = units.getCtl(proj, "Amp", "Volume", "db")
  seed, count = st.seed, st.count
  replay()
  for _, plant in ipairs(plants) do plant.voice:setSwing(swing) end
end

-- LÖVE -----------------------------------------------------------------------------------------------------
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
  music.setReference(440)
  proj = assert(sunvox.new())
  proj:buildGraph({
    modules = {
      { name = "Tick", type = "Generator", ctls = { Volume = 5000, Waveform = { 3, scaled = "real" },
        Attack = { 0, scaled = "real" }, Release = { 300, scaled = "real" }, Sustain = { 0, scaled = "real" } } },
      { name = "Bass", type = "Generator", ctls = { Volume = 8000, Waveform = { 2, scaled = "real" },
        Attack = { 0, scaled = "real" }, Release = { 3000, scaled = "real" }, Sustain = { 0.3, scaled = "real" } } },
      { name = "Pluck", type = "Generator", ctls = { Volume = 7000, Waveform = { 1, scaled = "real" },
        Attack = { 0, scaled = "real" }, Release = { 2500, scaled = "real" }, Sustain = { 0, scaled = "real" } } },
      { name = "Bell", type = "Generator", ctls = { Volume = 5000, Waveform = { 0, scaled = "real" },
        Attack = { 0, scaled = "real" }, Release = { 9000, scaled = "real" }, Sustain = { 0, scaled = "real" } } },
      { name = "Filter", type = "Filter Pro" },
      { name = "Amp", type = "Amplifier" },
      { name = "Verb", type = "Reverb", ctls = { Dry = { 256, scaled = "real" }, Wet = { 60, scaled = "real" } } },
    },
    routes = { { "Tick", "Amp" }, { "Bass", "Filter" }, { "Pluck", "Filter" }, { "Bell", "Filter" },
      { "Filter", "Amp" }, { "Amp", "Verb" }, { "Verb", "Output" } },
  })
  applyDials()
  scale = makeScale()
  clock = assert(clockMod.new(proj, { bpm = bpm, lpb = 4, beatsPerBar = 4, lookahead = 0.1 }))
  clock:start()
  -- the metronome: a tick on every beat, louder on the first beat of the bar
  local beatHit = rhythm.steps({ { hit = true, accent = true }, true, true, true })
  local litTick = {}
  tick = rhythm.newVoice(clock, { module = "Tick", pattern = beatHit, step = "1/4", note = "D6", vel = 0.35,
    accentVel = 0.7, duration = 0.03, onStep = function(_, pos) litTick.pos = pos end })
  tick.lit = litTick
  seed = FIRST_SEED
  replay()
  status = status or (offline and "offline" or "real-time")
end

function love.update(dt)
  if not clock then return end
  if dt ~= dt or dt < 0 then dt = 0 end
  local ok, err = clock:update(dt)
  if not ok and err then message = tostring(err) end
  sunvox.update(dt)
  if morph then morph = morph - dt; if morph <= 0 then morph = nil end end
  if offline then
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 44100)
    local n = math.floor(sampleAcc)
    sampleAcc = sampleAcc - n
    n = math.min(n, 44100 * 10)
    if n > 0 then sunvox.render(n) end
  end
end

function love.keypressed(key)
  if not clock then return end
  message = ""
  if key == "a" then setCount(count + 1)
  elseif key == "x" then setCount(count - 1)
  elseif key == "space" then
    grow = not grow
    if grow then growHandle = clock:at(nextBar() + 16, growStep)
    elseif growHandle then clock:cancel(growHandle); growHandle = nil end
  elseif key == "left" or key == "right" then
    swing = math.max(0, math.min(0.75, swing + (key == "right" and 0.05 or -0.05)))
    swing = math.floor(swing * 100 + 0.5) / 100
    for _, plant in ipairs(plants) do plant.voice:setSwing(swing) end
  elseif key == "up" or key == "down" then
    chance = math.max(0.1, math.min(1, chance + (key == "up" and 0.05 or -0.05)))
    chance = math.floor(chance * 100 + 0.5) / 100
    for _, plant in ipairs(plants) do plant.voice:setChance(chance) end
  elseif key == "t" then
    tuning = tuning == "tet" and "just" or "tet"
    scale = makeScale()
  elseif key == "," or key == "." then
    cutoff = math.max(200, math.min(16000, math.floor(cutoff * (key == "." and 2 ^ (1 / 6) or 2 ^ (-1 / 6)) + 0.5)))
    applyDials()
  elseif key == "-" or key == "=" then
    volume = math.max(-24, math.min(6, volume + (key == "=" and 1 or -1)))
    applyDials()
  elseif key == "[" or key == "]" then
    bpm = math.max(48, math.min(180, bpm + (key == "]" and 4 or -4)))
    clock:setBpm(bpm)
  elseif key == "n" then setSeed(rng.freshSeed())
  elseif key == "r" then replay()
  elseif key == "s" then store()
  elseif key == "l" then recall()
  elseif key == "escape" then love.event.quit()
  end
end

-- For the headless smoke test.
function love.stopGarden()
  tick:stop()
  for _, plant in ipairs(plants) do plant.voice:stop() end
  if growHandle then clock:cancel(growHandle); growHandle = nil end
  grow = false
end

function love.getGarden()
  local pulses = {}
  for i, plant in ipairs(plants) do pulses[i] = plant.pulses end
  return { seed = seed, count = count, swing = swing, chance = chance, tuning = tuning, bpm = bpm,
    pulses = pulses, stored = stored ~= nil, active = proj:activeTracks() }
end

local function drawRow(label, hits, lit, y, colour, dim)
  local w = 30
  love.graphics.setColor(dim and 0.4 or 0.85, dim and 0.4 or 0.86, dim and 0.45 or 0.9)
  love.graphics.print(label, 24, y + 4)
  for i = 1, #hits do
    local x = 200 + (i - 1) * w
    if hits[i] and not dim then love.graphics.setColor(colour) else love.graphics.setColor(0.2, 0.21, 0.26) end
    love.graphics.rectangle("fill", x, y, w - 5, 22, 4, 4)
    if lit.pos == i and not dim then
      love.graphics.setColor(1, 1, 1)
      love.graphics.rectangle("line", x - 1, y - 1, w - 3, 24, 4, 4)
    end
  end
end

function love.draw()
  love.graphics.clear(0.07, 0.09, 0.08)
  if not clock then
    love.graphics.setColor(1, 0.4, 0.4)
    love.graphics.printf(tostring(status), 24, 80, 752)
    return
  end
  local bar, beat = clock:position()
  love.graphics.setColor(0.95, 0.95, 0.97)
  love.graphics.print(("Metronome garden   seed %s   %d bpm   bar %d.%d   %s"):format(rng.formatSeed(seed), bpm, bar, beat,
    tuning == "just" and "just pentatonic" or "12-TET pentatonic"), 24, 16)
  drawRow("metronome", { true, true, true, true }, tick.lit, 52, { 0.8, 0.8, 0.85 })
  local colours = { { 0.45, 0.75, 0.4 }, { 0.95, 0.75, 0.3 }, { 0.55, 0.7, 0.95 }, { 0.85, 0.55, 0.8 } }
  for i, plant in ipairs(plants) do
    local hits = {}
    for k = 1, #plant.voice.steps do hits[k] = plant.voice.steps[k].hit end
    local label = ("%s E(%d,%d) %s%s"):format(KINDS[i].name, plant.pulses, STEPS, KINDS[i].step, i <= count and "" or "  (pruned)")
    drawRow(label, hits, plant.lit, 52 + i * 30, colours[i], i > count)
  end
  love.graphics.setColor(0.8, 0.85, 0.95)
  love.graphics.print(("plants %d/%d   swing %.2f   chance %.2f   cutoff %d Hz   volume %+.0f dB   %s%s"):format(
    count, MAX_PLANTS, swing, chance, cutoff, volume, grow and "growing by itself   " or "",
    stored and "stored garden ready (L)" or "nothing stored"), 24, 214)
  if morph then
    love.graphics.print("morphing back to the stored garden", 24, 236)
    love.graphics.rectangle("line", 300, 238, 300, 12)
    love.graphics.rectangle("fill", 300, 238, 300 * (1 - morph / MORPH), 12)
  end
  love.graphics.setColor(0.7, 0.72, 0.78)
  love.graphics.printf("A/X: plant/prune    Space: grow by itself    Left/Right: swing    Up/Down: chance    T: tuning    "
    .. ",/.: cutoff (Hz)    -/=: volume (dB)    [/]: tempo    N: new seed    R: replay seed    S: store    L: recall (2 s morph)    Esc: quit",
    24, 262, 752)
  love.graphics.setColor(0.6, 0.62, 0.7)
  love.graphics.print(tostring(status) .. (message ~= "" and ("    " .. message) or ""), 24, 310)
  sunvox.drawCredit(24, 470, 752)
end

function love.quit()
  if clock then clock:stop() end
  sunvox.deinit()
end

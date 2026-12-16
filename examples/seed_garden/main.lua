-- Seed bench: seeded, replayable Euclidean voices with sunvox.rng (F4).
-- From the repo root:  love examples/seed_garden
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
-- R replays the seed from the next bar, N picks a new seed, 1-5 choose preset seeds,
-- up / down change the melody chance, Esc quits.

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

local STEPS = 16
local PRESETS = { 0xA3F09C21, 0x12345678, 0x0BADF00D, 0x5EED0001, 0xC0FFEE42 }
local proj, clock, offline, status
local sampleAcc = 0
local scale
local seed = PRESETS[1]
local root, streams, walk
local melody, bass, pads
local chance = 0.8
local lit = { {}, {}, {} }
local trail, log = {}, {}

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

-- One root stream per seed; each voice and the walk get their own named child, so adding one does not shift others.
local function makeStreams()
  root = rng.newStream(seed)
  streams = { melody = root:child("melody"), bass = root:child("bass"), chance = root:child("chance"), walk = root:child("walk") }
  walk = rng.newWalk(streams.walk, { start = 1, min = 1, max = scale.size * 2 })
end

local function lighter(i, name)
  return function(voice, pos, beat, played)
    lit[i].pos, lit[i].played = pos, played
    log[#log + 1] = ("%s:%d:%s"):format(name, pos, played and "x" or ".")
  end
end

local melodyNote
local function buildVoices()
  melodyNote = walk:makeNoteFunction(scale)
  melody = rhythm.newVoice(clock, {
    module = "Pluck", pattern = rhythm.euclid(5, STEPS),
    step = "1/16", vel = 0.6, rng = streams.chance:toFunction(),
    note = function(stepIndex, loopCount) return melodyNote(stepIndex, loopCount) end,
    onStep = function(voice, pos, beat, played)
      lighter(2, "m")(voice, pos, beat, played)
      if played then trail[#trail + 1] = walk:get(); if #trail > 16 then table.remove(trail, 1) end end
    end,
  })
  melody:setChance(chance)
  bass = rhythm.newVoice(clock, {
    module = "Bass", pattern = rhythm.euclid(3, 8), step = "1/16", vel = 0.8,
    note = function()
      -- mostly the root; now and then the fifth or the octave above it
      if streams.bass:chance(0.75) then return scale:getNote(-4) end
      return scale:getNote(rng.pickDegree(streams.bass, scale, 3, 4) == 3 and -1 or 1)
    end,
    onStep = lighter(1, "b"),
  })
  pads = {}
  local barHit = {}
  for i = 1, STEPS do barHit[i] = (i == 1) end
  for tone = 1, 3 do
    pads[tone] = rhythm.newVoice(clock, {
      module = "Pad", pattern = barHit, step = "1/16", vel = 0.3, duration = 1.6,
      note = function(pos, loop) return scale:getChord(({ 1, 4, 5, 1 })[loop % 4 + 1])[tone] end,
      onStep = tone == 1 and lighter(3, "p") or nil,
    })
  end
end

local function allVoices()
  local t = { melody, bass }
  for _, v in ipairs(pads) do t[#t + 1] = v end
  return t
end

local function stopAll() for _, v in ipairs(allVoices()) do v:stop() end end
local function startAll() for _, v in ipairs(allVoices()) do v:start("bar") end end

-- Reset every stream and the walk, then restart on the next bar: the same phrase again.
local function replay()
  stopAll()
  for _, s in pairs(streams) do s:reset() end
  walk:reset()
  trail, log = {}, {}
  buildVoices()
  startAll()
end

local function setSeed(n)
  seed = n
  makeStreams()
  replay()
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
      { name = "Bass", type = "Generator", ctls = { Volume = 14000, Waveform = { 2, scaled = "real" }, Attack = 0, Release = 3000, Sustain = 0.3 }},
      { name = "Pluck", type = "Generator", ctls = { Volume = 14000, Waveform = { 1, scaled = "real" }, Attack = 0, Release = 2500, Sustain = 0 }},
      { name = "Pad", type = "Generator", ctls = { Volume = 6000, Waveform = { 0, scaled = "real" }, Attack = 4000, Release = 10000, Sustain = 1 }},
    },
    routes = { { "Bass", "Output" }, { "Pluck", "Output" }, { "Pad", "Output" } },
  })
  scale = music.newScale("C4", "minorPentatonic")
  clock = assert(clockMod.new(proj, { bpm = 100, lpb = 4, beatsPerBar = 4, lookahead = 0.1 }))
  clock:start()
  makeStreams()
  buildVoices()
  startAll()
  status = status or (offline and "offline" or "real-time")
end

function love.update(dt)
  if not clock then return end
  if dt ~= dt or dt < 0 then dt = 0 end
  clock:update(dt)
  sunvox.update(dt)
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
  if key == "r" then
    replay()
  elseif key == "n" then
    setSeed(rng.freshSeed())
  elseif key:match("^[1-5]$") then
    setSeed(PRESETS[tonumber(key)])
  elseif key == "up" or key == "down" then
    chance = math.max(0, math.min(1, chance + (key == "up" and 0.05 or -0.05)))
    chance = math.floor(chance * 100 + 0.5) / 100
    melody:setChance(chance)
  elseif key == "escape" then
    love.event.quit()
  end
end

-- For tests: the played-step log and the current seed.
function love.getLog() return table.concat(log, " ") end
function love.getSeed() return seed end
function love.clearLog() log = {} end

local function patternOf(v)
  local out = {}
  for i = 1, #v.steps do out[i] = v.steps[i].hit end
  return out
end

local function drawRow(label, hits, row, y)
  local w = 36
  love.graphics.setColor(0.85, 0.86, 0.9)
  love.graphics.print(label, 24, y + 8)
  for i = 1, #hits do
    local x = 190 + (i - 1) * w
    if hits[i] then love.graphics.setColor(0.95, 0.7, 0.3) else love.graphics.setColor(0.22, 0.23, 0.28) end
    love.graphics.rectangle("fill", x, y, w - 6, 34, 4, 4)
    if lit[row].pos == i then
      love.graphics.setColor(1, 1, 1)
      love.graphics.setLineWidth(2)
      love.graphics.rectangle("line", x - 1, y - 1, w - 4, 36, 4, 4)
    end
  end
end

function love.draw()
  love.graphics.clear(0.08, 0.08, 0.1)
  if not clock then
    love.graphics.setColor(1, 0.4, 0.4)
    love.graphics.printf(tostring(status), 24, 80, 752)
    return
  end
  love.graphics.setColor(0.95, 0.95, 0.97)
  love.graphics.print(("Seed bench   seed %s   100 bpm   C minor pentatonic   melody chance %.2f"):format(rng.formatSeed(seed), chance), 24, 20)
  drawRow("bass E(3,8)", patternOf(bass), 1, 70)
  drawRow("melody E(5,16)", patternOf(melody), 2, 140)
  drawRow("pad / bar", patternOf(pads[1]), 3, 210)
  love.graphics.setColor(0.8, 0.85, 0.95)
  love.graphics.print("walk degrees: " .. table.concat(trail, " "), 24, 280)
  love.graphics.setColor(0.7, 0.72, 0.78)
  love.graphics.printf("R: replay seed    N: new seed    1-5: preset seeds    up/down: melody chance    Esc: quit    " .. tostring(status), 24, 320, 752)
  sunvox.drawCredit(24, 470, 752)
end

function love.quit()
  if clock then clock:stop() end
  sunvox.deinit()
end

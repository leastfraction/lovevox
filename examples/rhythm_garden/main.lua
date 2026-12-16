-- Rhythm bench: Euclidean patterns, swing and chance with sunvox.rhythm (a first sketch for the Metronome garden).
-- From the repo root:  love examples/rhythm_garden
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
-- 1 / 2 / 3 mute or unmute bass / melody / chords, up / down change the melody pulses (1..16),
-- left / right swing -/+ 0.05, , / . chance -/+ 0.05, Space restart, Esc quits.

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

local STEPS = 16
local proj, clock, offline, status
local sampleAcc = 0
local scale, bass, melody, chords
local melodyPulses = 5
local swing, chance = 0, 1
local muted = { false, false, false }
local lit = { {}, {}, {} }          -- last step position played by each voice (for the display)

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

local function lighter(i)
  return function(voice, pos, beat, played)
    lit[i].pos, lit[i].played = pos, played
  end
end

-- Melody: walk up the scale, one scale step per hit of the Euclidean pattern.
local walk = 0
local function melodyNote(pos, loop)
  local d = walk % (scale.size * 2)
  local degree = (d < scale.size and d or scale.size * 2 - d) + 1
  walk = walk + 1
  return scale:getNote(degree + 7)
end

local function buildVoices()
  bass = rhythm.newVoice(clock, {
    module = "Bass", pattern = rhythm.euclid(3, 8), step = "1/16", note = scale:getNote(-6), vel = 0.8,
    onStep = lighter(1),
  })
  melody = rhythm.newVoice(clock, {
    module = "Pluck", pattern = rhythm.euclid(melodyPulses, STEPS), step = "1/16", note = melodyNote, vel = 0.6,
    onStep = lighter(2),
  })
  -- chords: one voice per chord tone, a hit on the first sixteenth of each bar; I - IV - V - I
  chords = {}
  local barHit = {}
  for i = 1, STEPS do barHit[i] = (i == 1) end
  for tone = 1, 3 do
    chords[tone] = rhythm.newVoice(clock, {
      module = "Pad", pattern = barHit, step = "1/16", vel = 0.3, duration = 1.6,
      note = function(pos, loop)
        local degree = ({ 1, 4, 5, 1 })[loop % 4 + 1]
        return scale:getChord(degree)[tone]
      end,
      onStep = tone == 1 and lighter(3) or nil,
    })
  end
end

local function voices()
  return { bass, melody, chords[1], chords[2], chords[3] }
end

local function startAll()
  for i, v in ipairs({ bass, melody }) do
    v:setSwing(swing)
    if not muted[i] then v:start("bar") end
  end
  if not muted[3] then for _, v in ipairs(chords) do v:start("bar") end end   -- the chords stay on the bar line
end

local function stopAll()
  for _, v in ipairs(voices()) do v:stop() end
end

function love.load(args)
  offline = wantOffline(args)
  math.randomseed(20261216)                  -- fixed demo seed; seeded streams are F4
  local initOpts = { libpath = libPath() }
  if offline then initOpts.offline = true end
  local ok, err = sunvox.init(initOpts)
  if not ok and not offline then
    offline = true
    status = "no audio device; rendering offline"
    initOpts.offline = true
    ok, err = sunvox.init(initOpts)
  end
  if not ok then
    status = tostring(err)
    return
  end
  proj = assert(sunvox.new())
  proj:buildGraph({
    modules = {
      { name = "Bass", type = "Generator", ctls = {
        Volume = 14000, Waveform = { 2, scaled = "real" }, Attack = 0, Release = 3000, Sustain = 0.3,
      }},
      { name = "Pluck", type = "Generator", ctls = {
        Volume = 14000, Waveform = { 1, scaled = "real" }, Attack = 0, Release = 2500, Sustain = 0,
      }},
      { name = "Pad", type = "Generator", ctls = {
        Volume = 6000, Waveform = { 0, scaled = "real" }, Attack = 4000, Release = 10000, Sustain = 1,
      }},
    },
    routes = { { "Bass", "Output" }, { "Pluck", "Output" }, { "Pad", "Output" } },
  })
  scale = music.newScale("C4", "major")
  clock = assert(clockMod.new(proj, { bpm = 100, lpb = 4, beatsPerBar = 4, lookahead = 0.1 }))
  clock:start()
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

local function setMuted(i)
  muted[i] = not muted[i]
  local list = i == 3 and chords or { i == 1 and bass or melody }
  for _, v in ipairs(list) do
    if muted[i] then v:stop() else v:setSwing(i == 3 and 0 or swing); v:start("bar") end
  end
end

function love.keypressed(key)
  if not clock then return end
  if key == "1" or key == "2" or key == "3" then
    setMuted(tonumber(key))
  elseif key == "up" or key == "down" then
    melodyPulses = math.max(1, math.min(STEPS, melodyPulses + (key == "up" and 1 or -1)))
    melody:setSteps(rhythm.euclid(melodyPulses, STEPS))
  elseif key == "left" or key == "right" then
    swing = math.max(0, math.min(1, swing + (key == "right" and 0.05 or -0.05)))
    swing = math.floor(swing * 100 + 0.5) / 100
    bass:setSwing(swing)
    melody:setSwing(swing)
  elseif key == "," or key == "." then
    chance = math.max(0, math.min(1, chance + (key == "." and 0.05 or -0.05)))
    chance = math.floor(chance * 100 + 0.5) / 100
    melody:setChance(chance)
  elseif key == "space" then
    stopAll()
    walk = 0
    startAll()
  elseif key == "escape" then
    love.event.quit()
  end
end

local function patternOf(v)
  local out = {}
  for i = 1, #v.steps do out[i] = v.steps[i].hit end
  return out
end

local function drawRow(label, hits, row, y, isMuted)
  local w = 40
  love.graphics.setColor(0.85, 0.86, 0.9)
  love.graphics.print(label .. (isMuted and " (muted)" or ""), 24, y + 8)
  for i = 1, #hits do
    local x = 170 + (i - 1) * w
    local current = lit[row].pos == i
    if hits[i] then
      love.graphics.setColor(isMuted and 0.35 or 0.95, isMuted and 0.35 or 0.7, isMuted and 0.4 or 0.3)
      love.graphics.rectangle("fill", x, y, w - 6, 36, 4, 4)
    else
      love.graphics.setColor(0.22, 0.23, 0.28)
      love.graphics.rectangle("fill", x, y, w - 6, 36, 4, 4)
    end
    if current and not isMuted then
      love.graphics.setColor(1, 1, 1)
      love.graphics.setLineWidth(2)
      love.graphics.rectangle("line", x - 1, y - 1, w - 4, 38, 4, 4)
    end
    if (i - 1) % 4 == 0 then
      love.graphics.setColor(0.5, 0.52, 0.6)
      love.graphics.print(tostring((i - 1) / 4 + 1), x + 2, y + 38)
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
  love.graphics.print(("Rhythm bench   100 bpm   swing %.2f   melody chance %.2f   melody E(%d,%d)"):format(
    swing, chance, melodyPulses, STEPS), 24, 20)
  drawRow("1 bass E(3,8)", patternOf(bass), 1, 70, muted[1])
  drawRow("2 melody", patternOf(melody), 2, 150, muted[2])
  drawRow("3 chords / bar", patternOf(chords[1]), 3, 230, muted[3])
  love.graphics.setColor(0.7, 0.72, 0.78)
  love.graphics.printf("1/2/3: mute    up/down: melody pulses    left/right: swing    ,/.: chance    Space: restart    Esc: quit    "
    .. tostring(status), 24, 320, 752)
  local errs = {}
  for _, v in ipairs(voices()) do if v:getError() then errs[#errs + 1] = v:getError() end end
  if #errs > 0 then
    love.graphics.setColor(1, 0.5, 0.4)
    love.graphics.print(errs[1], 24, 350)
  end
  sunvox.drawCredit(24, 470, 752)
end

function love.quit()
  if clock then clock:stop() end
  sunvox.deinit()
end

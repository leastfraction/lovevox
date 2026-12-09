-- main.lua — Interactive Generative Audio PoC using sunvox.lua (LOVE 11.x)
-- Run from the love_sunvox folder:  love examples/generative_poc
-- Builds the synth graph in Lua (no .sunvox file) with proj:buildGraph.

-- When this folder is the game root, sunvox.lua and libs/ live in the parent directory.
local function requireSunvox()
  local ok, m = pcall(require, "sunvox")
  if ok then return m end
  local base = love.filesystem.getSourceBaseDirectory()
  if base and base ~= "" then
    package.path = base .. "/?.lua;" .. package.path
  end
  return require("sunvox")
end

local sunvox = requireSunvox()

local proj
local startedEngine = false

local function hypot(dx, dy)
  return math.sqrt(dx * dx + dy * dy)
end

local function randf(a, b)
  return a + love.math.random() * (b - a)
end

-- Musical state (tempo-synced generative sequencer)
local seq = {
  bpm = 112,
  step = 0,
  stepTimer = 0,
  tense = false,   -- hysteresis for the calm/tense scale switch
  -- C minor pentatonic & tension intervals (MIDI-style note numbers: 61 = C5)
  calmScale = { 49, 52, 54, 56, 59, 61, 64, 66 },       -- C4, Eb4, F4, G4, Bb4, C5, Eb5, F5
  tenseScale = { 49, 50, 55, 56, 60, 61, 62, 67 },      -- Phrygian / tritone tension
}

-- Game / visual state
local state = {
  player = { x = 400, y = 300, r = 14 },
  hostile = { x = 140, y = 140, vx = 90, vy = 65, r = 18, wanderTimer = 0 },
  beacons = {
    { x = 220, y = 180, r = 28, note = "G5", hue = { 0.25, 0.85, 0.75 }, hovered = false, pulse = 0 },
    { x = 580, y = 200, r = 28, note = "Bb5", hue = { 0.35, 0.70, 1.00 }, hovered = false, pulse = 0 },
    { x = 400, y = 460, r = 28, note = "Eb6", hue = { 0.85, 0.55, 1.00 }, hovered = false, pulse = 0 },
  },
  danger = 0,           -- 0.0 (safe) .. 1.0 (hostile right on top of player)
  lastDangerSend = -1,
  shockwave = 0,
  particles = {},
}

-- Helper: spawn a visual ripple
local function spawnRipple(x, y, color, maxR)
  state.particles[#state.particles + 1] = {
    x = x, y = y, r = 8, maxR = maxR or 110, alpha = 0.9, color = color or { 0.4, 0.9, 1.0 }
  }
end

-- Build a self-contained modular synth graph inside an empty SunVox slot
local function buildSynthGraph(p)
  p:buildGraph({
    modules = {
      { name = "Drone", type = "Analog generator", x = -200, y = -100, ctls = {
        Volume = 11000,
        Waveform = { 2, scaled = "real" },
        Attack = 4000,
        Release = 12000,
      }},
      { name = "Bass", type = "Generator", x = -200, y = 0, ctls = {
        Volume = 16000,
        Waveform = { 1, scaled = "real" },
        Attack = 200,
        Release = 5500,
      }},
      { name = "Arp", type = "FM", x = -200, y = 100, ctls = {
        ["C.Volume"] = 26000,
        ["M.Volume"] = 12000,
        ["C.Attack"] = 100,
        ["C.Release"] = 4500,
      }},
      { name = "Ping", type = "Analog generator", x = -200, y = 200, ctls = {
        Volume = 17000,
        Attack = 100,
        Release = 14000,
      }},
      { name = "MainFilter", type = "Filter", x = 0, y = 0, ctls = {
        Type = { 0, scaled = "real" },
        Freq = 3500,
        Resonance = 9000,
      }},
      { name = "Echo", type = "Echo", x = 160, y = 60, ctls = {
        Wet = 9000,
        Feedback = 14000,
        Delay = 16384,
      }},
      { name = "Reverb", type = "Reverb", x = 320, y = 0, ctls = {
        Wet = 11000,
        Dry = 28000,
        Damp = 14000,
      }},
    },
    routes = {
      { "Drone", "MainFilter" },
      { "Bass",  "MainFilter" },
      { "Arp",   "MainFilter" },
      { "Ping",  "Reverb" },     -- Ping bypasses MainFilter straight into Reverb for clarity
      { "MainFilter", "Reverb" },
      { "Arp",   "Echo" },
      { "Ping",  "Echo" },
      { "Echo",  "Reverb" },
      { "Reverb", "Output" },
    },
  })
end

-- Register declarative game-audio events
local function setupEvents(p)
  -- Clicking a beacon triggers a chime + filter swell + reverb bloom
  p:define("beaconClick", {
    {
      module = "Ping",
      note = function(_, noteName) return noteName end,
      vel = 0.85,
      duration = 0.45,
    },
    {
      module = "MainFilter",
      ctl = "Freq",
      to = 22000,
      ramp = 0.12,
      back = 0.9,
      curve = "smooth",
    },
    {
      module = "Reverb",
      ctl = "Wet",
      to = 24000,
      ramp = 0.15,
      back = 1.4,
      curve = "out",
    },
  })

  -- Shockwave repels enemy + drops a sub note + resonant sweep
  p:define("shockwave", {
    { module = "Bass", note = "C2", vel = 1.0, duration = 0.6 },
    { module = "MainFilter", ctl = "Resonance", to = 24000, ramp = 0.08, back = 0.8, curve = "smooth" },
    { module = "MainFilter", ctl = "Freq", to = 28000, ramp = 0.05, back = 1.1, curve = "out" },
  })
end

-- Tempo-synced 16th-note step generator
local function onMusicalStep(p, stepIndex, danger)
  local sixteenthSec = (60 / seq.bpm) / 4
  -- Hysteresis: tense above 0.60, calm below 0.45, hold in between
  if danger > 0.60 then seq.tense = true
  elseif danger < 0.45 then seq.tense = false end
  local scale = seq.tense and seq.tenseScale or seq.calmScale

  -- 1. Bass pulse on downbeats and syncopated steps
  if stepIndex % 4 == 0 or (danger > 0.4 and stepIndex % 8 == 6) then
    local root = (stepIndex % 16 == 12 and danger > 0.3) and "G2" or "C2"
    p:note("Bass", root, 0.55 + danger * 0.35, nil, sixteenthSec * 1.6)
  end

  -- 2. Generative arpeggio: probability & note choice react to hostile proximity
  local chance = 0.25 + danger * 0.65
  if love.math.random() < chance then
    local idx = love.math.random(1, #scale)
    local noteNum = scale[idx] + (danger > 0.7 and 12 or 0)
    local vel = 0.35 + love.math.random() * 0.3 + danger * 0.25
    local dur = sixteenthSec * (danger > 0.6 and 0.65 or 1.2)
    p:note("Arp", noteNum, math.min(1, vel), nil, dur)
  end
end

function love.load()
  if love.window and love.window.setTitle then
    love.window.setTitle("SunVox Interactive Generative Audio PoC")
  end
  if love.window and love.window.setMode then
    pcall(love.window.setMode, 800, 600)
  end

  if not sunvox.isInitialized() then
    assert(sunvox.init())
    startedEngine = true
  end
  proj = assert(sunvox.new())
  buildSynthGraph(proj)
  setupEvents(proj)

  -- Start a continuous low C2 drone (sustains until stop/close); track 0 stays clear of auto-allocated 8..31
  proj:note("Drone", "C2", 0.55, 0)
end

function love.update(dt)
  dt = math.min(dt, 0.25)          -- window drags can deliver a huge dt; don't fire a burst of 16th notes
  if dt ~= dt or dt < 0 then dt = 0 end
  sunvox.update(dt)

  local w, h = 800, 600
  if love.graphics and love.graphics.getDimensions then
    w, h = love.graphics.getDimensions()
  end
  local mx, my = 400, 300
  if love.mouse and love.mouse.getPosition then
    mx, my = love.mouse.getPosition()
  end

  -- Smoothly follow mouse for player position
  state.player.x = state.player.x + (mx - state.player.x) * math.min(1, dt * 12)
  state.player.y = state.player.y + (my - state.player.y) * math.min(1, dt * 12)

  -- Update wandering hostile entity with randomized steering
  local e = state.hostile
  e.wanderTimer = e.wanderTimer - dt
  if e.wanderTimer <= 0 then
    e.wanderTimer = randf(0.6, 1.8)
    local angle = love.math.random() * math.pi * 2
    local speed = love.math.random(70, 175)
    -- Occasionally bias toward the player
    if love.math.random() < 0.45 then
      angle = math.atan2(state.player.y - e.y, state.player.x - e.x) + randf(-0.5, 0.5)
    end
    e.vx = math.cos(angle) * speed
    e.vy = math.sin(angle) * speed
  end

  e.x = e.x + e.vx * dt
  e.y = e.y + e.vy * dt
  if e.x < e.r or e.x > w - e.r then e.vx = -e.vx; e.x = math.max(e.r, math.min(w - e.r, e.x)) end
  if e.y < e.r or e.y > h - e.r then e.vy = -e.vy; e.y = math.max(e.r, math.min(h - e.r, e.y)) end

  -- Compute proximity danger (0..1)
  local dist = hypot(state.player.x - e.x, state.player.y - e.y)
  local danger = math.max(0, math.min(1, 1 - (dist - 35) / 340))
  state.danger = danger

  -- Continuous danger updates cooperate with beacon/shockwave pulses via setBase:
  -- an in-flight filter swell still returns to the *current* danger level, not a stale one.
  if math.abs(danger - state.lastDangerSend) > 0.015 then
    state.lastDangerSend = danger
    proj:setBase("MainFilter", "Freq", 2400 + danger * 18000)
    proj:ctl("Echo", "Feedback", 11000 + danger * 13000)
    proj:ctl("Arp", "M.Volume", 8000 + danger * 16000) -- FM modulation index gets grittier
  end

  -- Check mouse hover over harmonic beacons
  for _, b in ipairs(state.beacons) do
    local d = hypot(mx - b.x, my - b.y)
    local isOver = d <= b.r
    if isOver and not b.hovered then
      -- Mouse entered beacon: soft shimmer note + reverb swell
      proj:note("Ping", b.note, 0.45, nil, 0.35)
      proj:ctlRamp("Reverb", "Wet", 21000, 0.35, "smooth")
      spawnRipple(b.x, b.y, b.hue, 75)
    elseif not isOver and b.hovered then
      proj:ctlRamp("Reverb", "Wet", 11000, 0.6, "smooth")
    end
    b.hovered = isOver
    b.pulse = math.max(0, b.pulse - dt * 2.2)
  end

  -- Advance tempo-synced 16th-note clock
  local stepDur = (60 / seq.bpm) / 4
  seq.stepTimer = seq.stepTimer + dt
  while seq.stepTimer >= stepDur do
    seq.stepTimer = seq.stepTimer - stepDur
    seq.step = (seq.step + 1) % 16
    onMusicalStep(proj, seq.step, danger)
  end

  -- Update visual ripples & shockwave
  state.shockwave = math.max(0, state.shockwave - dt * 2.5)
  for i = #state.particles, 1, -1 do
    local pt = state.particles[i]
    pt.r = pt.r + dt * 140
    pt.alpha = pt.alpha - dt * 1.4
    if pt.alpha <= 0 then table.remove(state.particles, i) end
  end
end

function love.mousepressed(x, y, button)
  if button == 1 then
    -- Check beacon clicks
    for _, b in ipairs(state.beacons) do
      if hypot(x - b.x, y - b.y) <= b.r then
        b.pulse = 1.0
        proj:trigger("beaconClick", b.note)
        spawnRipple(b.x, b.y, b.hue, 140)
        return
      end
    end
    -- Clicking empty space plays a gentle pentatonic pluck at cursor Y pitch
    local h = (love.graphics and love.graphics.getHeight and love.graphics.getHeight()) or 600
    local ny = 1 - math.max(0, math.min(1, y / h))
    local idx = 1 + math.floor(ny * (#seq.calmScale - 1) + 0.5)
    proj:note("Ping", seq.calmScale[idx] + 12, 0.5, nil, 0.25)
    spawnRipple(x, y, { 0.6, 0.85, 1.0 }, 60)
  elseif button == 2 then
    -- Right-click triggers shockwave
    love.keypressed("space")
  end
end

function love.keypressed(key)
  if key == "space" then
    state.shockwave = 1.0
    proj:trigger("shockwave")
    spawnRipple(state.player.x, state.player.y, { 1.0, 0.45, 0.35 }, 220)
    -- Push hostile entity away
    local e = state.hostile
    local dx, dy = e.x - state.player.x, e.y - state.player.y
    local len = math.max(1, hypot(dx, dy))
    e.vx = (dx / len) * 280
    e.vy = (dy / len) * 280
    e.wanderTimer = 1.0
  elseif key == "up" or key == "=" then
    seq.bpm = math.min(180, seq.bpm + 6)
  elseif key == "down" or key == "-" then
    seq.bpm = math.max(60, seq.bpm - 6)
  end
end

function love.draw()
  local w, h = love.graphics.getDimensions()
  local d = state.danger

  -- Background shifts subtly with tension
  love.graphics.clear(0.06 + d * 0.14, 0.07, 0.11 - d * 0.04)

  -- Proximity tether line between hostile entity and player
  if d > 0.02 then
    love.graphics.setColor(1.0, 0.25, 0.3, d * 0.65)
    love.graphics.setLineWidth(1 + d * 3)
    love.graphics.line(state.player.x, state.player.y, state.hostile.x, state.hostile.y)
  end

  -- Ripples
  for _, pt in ipairs(state.particles) do
    love.graphics.setColor(pt.color[1], pt.color[2], pt.color[3], pt.alpha)
    love.graphics.setLineWidth(2)
    love.graphics.circle("line", pt.x, pt.y, pt.r)
  end

  -- Harmonic beacons
  for _, b in ipairs(state.beacons) do
    local glow = b.hovered and 0.35 or 0.14
    love.graphics.setColor(b.hue[1], b.hue[2], b.hue[3], glow + b.pulse * 0.4)
    love.graphics.circle("fill", b.x, b.y, b.r + (b.hovered and 5 or 0) + b.pulse * 12)
    love.graphics.setColor(b.hue[1], b.hue[2], b.hue[3], 0.9)
    love.graphics.setLineWidth(2)
    love.graphics.circle("line", b.x, b.y, b.r)
    love.graphics.printf(b.note, b.x - 30, b.y - 7, 60, "center")
  end

  -- Hostile entity
  local e = state.hostile
  love.graphics.setColor(0.95, 0.22, 0.28, 0.25 + d * 0.35)
  love.graphics.circle("fill", e.x, e.y, e.r + 10 + math.sin(love.timer.getTime() * 8) * 3)
  love.graphics.setColor(1.0, 0.3, 0.35, 0.95)
  love.graphics.circle("fill", e.x, e.y, e.r)

  -- Player (cursor follower)
  love.graphics.setColor(0.35, 0.9, 1.0, 0.95)
  love.graphics.circle("fill", state.player.x, state.player.y, state.player.r)

  -- Step sequencer bar & HUD
  love.graphics.setColor(1, 1, 1, 0.85)
  love.graphics.print(string.format(
    "BPM: %d (Up/Down)  |  Proximity Tension: %d%%  |  Active Tracks: %d",
    seq.bpm, math.floor(d * 100 + 0.5), proj and proj:activeTracks() or 0
  ), 14, 14)
  love.graphics.setColor(1, 1, 1, 0.6)
  love.graphics.print("Move mouse: steer & affect proximity  |  Hover/Click beacons: chime & filter swell  |  Space/Right-Click: shockwave", 14, 34)

  -- 16-step visual indicator at bottom
  local boxW = (w - 28) / 16
  for i = 0, 15 do
    local active = (i == seq.step)
    love.graphics.setColor(active and 0.4 or 1, active and 0.95 or 1, active and 0.85 or 1, active and 0.9 or 0.18)
    love.graphics.rectangle("fill", 14 + i * boxW + 2, h - 26, boxW - 4, 12, 3)
  end

  love.graphics.setColor(1, 1, 1, 0.45)
  sunvox.drawCredit(14, h - 62, w - 28, "left")
end

function love.quit()
  if proj then proj:silence(); proj:close(); proj = nil end
  if startedEngine then sunvox.deinit() end
end

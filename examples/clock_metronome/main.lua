-- Metronome for the lookahead clock.
-- From the repo root:  love examples/clock_metronome
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
-- Space queues a sting on the next bar. Up / down change the tempo.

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

local proj, clock, offline, status
local sting
local sampleAcc = 0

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
  local candidates = {
    base .. "/../" .. rel,
    base .. "/" .. rel,
    rel,
  }
  for i = 1, #candidates do
    local f = io.open(candidates[i], "rb")
    if f then f:close(); return candidates[i] end
  end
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
  if not ok then
    status = tostring(err)
    return
  end
  proj = assert(sunvox.new())
  proj:buildGraph({
    modules = {
      { name = "Click", type = "Generator", ctls = {
        Volume = 28000, Waveform = { 0, scaled = "real" }, Attack = 0, Release = 400, Sustain = 0,
      }},
      { name = "Sting", type = "Generator", ctls = {
        Volume = 30000, Waveform = { 1, scaled = "real" }, Attack = 0, Release = 800, Sustain = 0,
      }},
    },
    routes = { { "Click", "Output" }, { "Sting", "Output" } },
  })
  clock = assert(clockMod.new(proj, { bpm = 120, lpb = 4, beatsPerBar = 4, lookahead = 0.1 }))
  clock:every("beat", { module = "Click", note = "A5", vel = 0.45, track = 0, duration = 0.05 })
  clock:every("bar", { module = "Click", note = "A6", vel = 1, track = 1, duration = 0.08 })
  clock:start()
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
    n = math.min(n, 44100 * 10)               -- after a long stall (sleep, debugger) skip ahead, don't render minutes
    if n > 0 then sunvox.render(n) end
  end
end

function love.keypressed(key)
  if not clock then return end
  if key == "space" then
    if sting then clock:cancel(sting) end
    sting = clock:quantize("bar", { module = "Sting", note = "C5", vel = 1, track = 2, duration = 0.2 })
  elseif key == "up" or key == "=" then
    clock:setBpm(math.min(200, clock.bpm + 5))
  elseif key == "down" or key == "-" then
    clock:setBpm(math.max(60, clock.bpm - 5))
  elseif key == "escape" then
    love.event.quit()
  end
end

function love.draw()
  love.graphics.clear(0.08, 0.08, 0.1)
  if not clock then
    love.graphics.setColor(1, 0.4, 0.4)
    love.graphics.printf(tostring(status), 24, 80, 592)
    return
  end
  local bar, beat = clock:position()
  love.graphics.setColor(0.95, 0.95, 0.97)
  love.graphics.print(("bar %d   beat %d   %d bpm"):format(bar, beat, clock.bpm), 24, 28)
  love.graphics.setColor(0.25, 0.25, 0.3)
  love.graphics.rectangle("fill", 24, 70, 592, 18, 4, 4)
  love.graphics.setColor(0.45, 0.75, 0.95)
  love.graphics.rectangle("fill", 24, 70, 592 * clock:barProgress(), 18, 4, 4)
  love.graphics.setColor(0.7, 0.72, 0.78)
  love.graphics.printf("space: sting on the next bar    up/down: tempo    " .. tostring(status), 24, 110, 592)
  sunvox.drawCredit(24, 320, 592)
end

function love.quit()
  if clock then clock:stop() end
  sunvox.deinit()
end

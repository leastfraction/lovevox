-- LÖVE output (D0): SunVox renders offline, sunvox/output.lua streams the blocks into a LÖVE QueueableSource.
-- From the repo root:  love examples/love_output
--
-- A clock plays a slow generative loop: a bass on the downbeats, a pad chord every two bars, and a melody
-- that walks a D dorian scale, one note every eighth. The score is written one lookahead ahead from onBlock,
-- and the clock and sunvox.update advance by one block at a time, in step with the rendered audio.
--
-- Keys:
--   Space      pause / resume        L          limiter on / off
--   Up / Down  gain +/- 0.1          Esc        quit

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
local rng = requireLib("sunvox.rng")
local output = requireLib("sunvox.output")

local proj, clock, out, scale, stream
local status, message = "", ""
local step, peak, scope = 0, 0, {}
local BPM, LOOKAHEAD = 92, 0.15

-- one eighth note
local function score(s)
  local beat = s / 2
  local bar = math.floor(s / 16)
  if s % 4 == 0 then
    clock:at(beat, { module = "Bass", note = scale:getNote(({ 1, 6, 4, 5 })[bar % 4 + 1] ) - 12, vel = 0.8, duration = 0.9 })
  end
  if s % 32 == 0 then
    local root = ({ 1, 6, 4, 5 })[bar % 4 + 1]
    for i, d in ipairs({ 0, 2, 4 }) do
      clock:at(beat, { module = "Pad", note = scale:getNote(root + d), vel = 0.45, track = 4 + i, duration = 7.5 * 60 / BPM })
    end
  end
  if s % 2 == 0 or stream:float() < 0.3 then
    local degree = 1 + stream:int(0, 7)
    clock:at(beat, { module = "Lead", note = scale:getNote(degree + 7), vel = 0.5 + 0.3 * stream:float(), duration = 0.22 })
  end
end

function love.load()
  -- output starts the offline engine itself (48000 Hz)
  local o, err = output.new{ sampleRate = 48000, block = 480, buffers = 7, gain = 2 }   -- start a little louder; Up/Down adjust
  if not o then status = "no LÖVE output: " .. tostring(err); return end
  out = o
  proj = assert(sunvox.new())
  proj:buildGraph({
    modules = {
      { name = "Bass", type = "Generator", ctls = { Volume = 11000, Waveform = { 2, scaled = "real" }, Release = 40 } },
      { name = "Pad",  type = "Analog generator", ctls = { Volume = 5000, Attack = 60, Release = 80 } },
      { name = "Lead", type = "FM", ctls = { ["C.Volume"] = 10000, ["C.Release"] = 50 } },
      { name = "Space", type = "Reverb", ctls = { Wet = 70, Dry = 200 } },
    },
    routes = { { "Bass", "Output" }, { "Pad", "Space" }, { "Lead", "Space" }, { "Space", "Output" } },
  })
  scale = music.newScale("D3", "dorian")
  stream = rng.newStream(0x10FE):child("melody")
  clock = clockMod.new(proj, { bpm = BPM, lookahead = LOOKAHEAD })
  clock:start()

  out:onBlock(function(dt)
    while step / 2 <= clock:getBeat() + LOOKAHEAD * BPM / 60 do
      score(step)
      step = step + 1
    end
    local ok, e = clock:update(dt)
    if not ok then message = tostring(e) end
    sunvox.update(dt)
  end)
  out:tap(function(samples, frames)
    local p = 0
    for i = 0, frames * 2 - 1 do local a = math.abs(samples[i]); if a > p then p = a end end
    peak = math.max(p / 32768, peak * 0.9)
    for i = 1, 160 do scope[i] = samples[(i - 1) * 6] / 32768 end
  end)
  status = ("offline SunVox at %d Hz, %d-frame blocks, %d buffers"):format(out:getSampleRate(), out:getBlockSize(), out:getBufferCount())
end

function love.update()
  if not out then return end
  local n, err = out:update()
  if not n then message = tostring(err) end
end

function love.keypressed(key)
  if key == "escape" then love.event.quit(); return end
  if not out then return end
  if key == "space" then
    if out:isPaused() then out:resume() else out:pause() end
  elseif key == "l" then
    out:setLimiter(not out:getLimiter())
  elseif key == "up" then
    out:setGain(math.min(4, out:getGain() + 0.1))
  elseif key == "down" then
    out:setGain(math.max(0, out:getGain() - 0.1))
  end
end

function love.draw()
  love.graphics.clear(0.08, 0.09, 0.11)
  love.graphics.setColor(0.9, 0.9, 0.85)
  love.graphics.print("lovevox — LÖVE Output (D0)", 24, 20)
  love.graphics.setColor(0.65, 0.67, 0.74)
  love.graphics.print(status, 24, 44)
  if not out then return end
  local lines = {
    ("queue depth      %d of %d blocks   (%d free)"):format(out:getQueueDepth(), out:getBufferCount(), out:getFreeBuffers()),
    ("latency          %.1f ms"):format(out:getLatency() * 1000),
    ("render time      %.2f s"):format(out:getRenderTime()),
    ("playback time    %.2f s"):format(out:getPlaybackTime()),
    ("underruns        %d"):format(out:getUnderruns()),
    ("peak             %.3f"):format(peak),
    ("gain %.1f    limiter %s    %s"):format(out:getGain(), out:getLimiter() and "on" or "off", out:isPaused() and "paused" or "playing"),
  }
  love.graphics.setColor(0.85, 0.86, 0.9)
  for i, l in ipairs(lines) do love.graphics.print(l, 24, 70 + i * 22) end

  -- scope of the last tapped block
  local x0, y0, w, h = 440, 110, 330, 150
  love.graphics.setColor(0.16, 0.17, 0.2)
  love.graphics.rectangle("fill", x0, y0, w, h)
  love.graphics.setColor(0.55, 0.8, 0.7)
  local prev
  for i = 1, #scope do
    local x, y = x0 + (i - 1) * w / 159, y0 + h / 2 - scope[i] * h / 2
    if prev then love.graphics.line(prev[1], prev[2], x, y) end
    prev = { x, y }
  end
  love.graphics.setColor(0.7, 0.72, 0.78)
  love.graphics.print("Space: pause/resume    L: limiter    Up/Down: gain    Esc: quit", 24, 400)
  if message ~= "" then love.graphics.setColor(0.95, 0.5, 0.4); love.graphics.print(message, 24, 424) end
  sunvox.drawCredit(24, 450, 752)
end

function love.quit()
  if out then out:close() end
  if clock then clock:stop() end
  if sunvox.isInitialized() then sunvox.deinit() end
end

--- LÖVE audio output for lovevox (D0): streams SunVox's offline render into a LÖVE QueueableSource.
--- require("sunvox.output") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.output") attaches to require("lib.sunvox") instead.
--
-- Optional. SunVox's own audio device (real-time mode) stays the default. This module needs an offline
-- engine: output.new starts one with sunvox.init{ offline = true } if none is running, and refuses a
-- running real-time engine. It also needs love.audio and love.sound (t.modules.audio / sound = true in conf.lua).
--
-- Each out:update() fills every free queue slot with one block: onBlock(blockSeconds, blockIndex), then
-- sunvox.render(block), then gain, the optional soft limiter and the conversion to 16-bit stereo, then
-- tap(samples, frames, soundData), then queue. Call clocks and sunvox.update from onBlock with
-- blockSeconds, so they advance in step with the rendered audio.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.output$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local ffi = require("ffi")
local A = sunvox._args
local intArg, rangeArg = A.intArg, A.rangeArg

local function nowSeconds()
  local l = rawget(_G, "love")
  local t = type(l) == "table" and l.timer or nil
  if t and t.getTime then return t.getTime() end
  return os.clock()
end

local output = {}
local Output = {}
Output.__index = Output

local HUGE = math.huge
local function loveModule(name)
  local l = rawget(_G, "love")
  return type(l) == "table" and l[name] or nil
end
local function callbackArg(fn, v, level)
  if v ~= nil and type(v) ~= "function" then
    error(fn .. ": callback must be a function or nil, got " .. tostring(v), level)
  end
  return v
end

-- One sample: gain, optional soft clip (Skipjack's knee at 0.77), then clamp to [-1, 1]. NaN becomes 0; infinities clamp.
local function shape(v, gain, limit)
  v = v * gain
  if v ~= v then return 0 end                                   -- NaN, or inf * gain 0
  if v == HUGE then v = 1 elseif v == -HUGE then v = -1 end
  if limit then
    local a = (v < 0 and -v or v) - 0.77
    if a > 0 then
      local m = 0.77 + 0.225 * a / (a + 0.225)
      v = v < 0 and -m or m
    end
  end
  if v > 1 then return 1 elseif v < -1 then return -1 end
  return v
end

--- output.new(opts) -> output, or nil, err.
--- opts.sampleRate (48000 when output starts the engine; otherwise the running engine's rate),
--- opts.block (frames per block, 480), opts.buffers (queue slots, 7, at least 2),
--- opts.gain (>= 0, 1), opts.limiter (false), opts.onBlock(fn), opts.tap(fn).
--- opts._source and opts._newSoundData replace the LÖVE source and SoundData factory (tests only).
function output.new(opts)
  local fn = "output.new"
  if opts == nil then opts = {} end
  if type(opts) ~= "table" then error(fn .. ": opts must be a table or nil, got " .. tostring(opts), 2) end
  if opts.sampleRate ~= nil then intArg(opts.sampleRate, fn, "sampleRate", 1) end
  local block = opts.block == nil and 480 or opts.block
  intArg(block, fn, "block", 1)
  local buffers = opts.buffers == nil and 7 or opts.buffers
  intArg(buffers, fn, "buffers", 2)
  local gain = opts.gain == nil and 1 or opts.gain
  rangeArg(gain, fn, "gain", 0)
  if opts.limiter ~= nil and type(opts.limiter) ~= "boolean" then
    error(fn .. ": limiter must be true or false, got " .. tostring(opts.limiter), 2)
  end
  local onBlock = callbackArg(fn .. ": onBlock", opts.onBlock, 3)
  local tap = callbackArg(fn .. ": tap", opts.tap, 3)

  -- LÖVE audio dependencies first (LV19): a failed constructor must not start an engine
  local sound = loveModule("sound")
  if opts._newSoundData == nil and (not sound or not sound.newSoundData) then
    return nil, fn .. ": love.sound is not available (set t.modules.sound = true in conf.lua)"
  end
  local audio = loveModule("audio")
  if opts._source == nil and (not audio or not audio.newQueueableSource) then
    return nil, fn .. ": love.audio is not available (set t.modules.audio = true in conf.lua)"
  end

  -- engine
  local rate, startedEngine
  if not sunvox.isInitialized() then
    rate = opts.sampleRate or 48000
    local ok, err = sunvox.init{ offline = true, freq = rate }
    if not ok then return nil, fn .. ": " .. tostring(err) end
    startedEngine = true
  elseif not sunvox.isOffline() then
    return nil, fn .. ": SunVox is running in real-time mode; call sunvox.deinit() and let output start an offline engine, or init with offline = true"
  else
    rate = sunvox.getSampleRate()
    if opts.sampleRate ~= nil and opts.sampleRate ~= rate then
      return nil, ("%s: sampleRate %d does not match the running offline engine (%d Hz)"):format(fn, opts.sampleRate, rate)
    end
  end

  local function unwind(msg)
    if startedEngine then pcall(sunvox.deinit) end          -- undo only the engine this constructor started
    return nil, msg
  end
  local newSoundData = opts._newSoundData
  if newSoundData == nil then
    newSoundData = function(n, sr) return sound.newSoundData(n, sr, 16, 2) end
  end
  local source = opts._source
  if source == nil then
    local ok, s = pcall(audio.newQueueableSource, rate, 16, 2, buffers)
    if not ok or not s then return unwind(fn .. ": newQueueableSource failed: " .. tostring(s)) end
    source = s
  end

  local pool, ptrs = {}, {}
  for i = 1, buffers do
    local ok, sd = pcall(newSoundData, block, rate)
    if not ok or not sd then return unwind(fn .. ": could not create SoundData: " .. tostring(sd)) end
    pool[i] = sd
    ptrs[i] = ffi.cast("int16_t*", sd:getFFIPointer())
  end

  return setmetatable({
    rate = rate, block = block, buffers = buffers, gain = gain, limiter = opts.limiter == true,
    onBlockFn = onBlock, tapFn = tap, source = source, pool = pool, ptrs = ptrs, slot = 0,
    blockIndex = 0, renderedFrames = 0, underruns = 0, started = false, paused = false, closed = false,
    generation = sunvox._generation and sunvox._generation() or nil,
    int16 = nil, renderCostMs = 0, peakRenderCostMs = 0,
  }, Output)
end

local function alive(self, fn)
  if self.closed then return nil, fn .. ": output is closed" end
  if not sunvox.isInitialized() or not sunvox.isOffline() then
    return nil, fn .. ": SunVox is not running in offline mode (deinitialized?)"
  end
  -- LV19: an output belongs to the engine session it was created in, never to a later one
  if self.generation ~= nil and sunvox._generation and sunvox._generation() ~= self.generation then
    return nil, fn .. ": this output belongs to an earlier SunVox session (deinit/init since); create a new output"
  end
  return true
end

--- Fill every free queue slot with a freshly rendered block. Returns the number of blocks rendered,
--- or nil, err if the output is closed or SunVox is no longer running offline. Paused: returns 0.
function Output:update()
  local ok, err = alive(self, "output:update")
  if not ok then return nil, err end
  if self.paused then return 0 end
  local src, buffers = self.source, self.buffers
  local free = src:getFreeBufferCount()
  if self.started and (not src:isPlaying() or free >= buffers) then self.underruns = self.underruns + 1 end
  local rendered, bs = 0, self.block / self.rate
  local n = self.block * 2
  for _ = 1, free do
    self.blockIndex = self.blockIndex + 1
    if self.onBlockFn then self.onBlockFn(bs, self.blockIndex) end
    local t0 = nowSeconds()
    local raw = sunvox.render(self.block)
    local cost = (nowSeconds() - t0) * 1000
    self.renderCostMs = cost
    if cost > self.peakRenderCostMs then self.peakRenderCostMs = cost end
    if self.int16 == nil then self.int16 = ffi.istype("int16_t[?]", raw) or ffi.istype("int16_t*", raw) end   -- render returns an array cdata
    self.slot = self.slot % buffers + 1
    local dst = self.ptrs[self.slot]
    local gain, limit, int16 = self.gain, self.limiter, self.int16
    for i = 0, n - 1 do
      local v = raw[i]
      if int16 then v = v / 32768 end
      v = shape(v, gain, limit)
      local s = v * 32767
      dst[i] = s >= 0 and math.floor(s + 0.5) or -math.floor(-s + 0.5)
    end
    if self.tapFn then self.tapFn(dst, self.block, self.pool[self.slot]) end
    if not src:queue(self.pool[self.slot]) then break end
    self.renderedFrames = self.renderedFrames + self.block
    rendered = rendered + 1
  end
  if self.renderedFrames > 0 and not src:isPlaying() then
    src:play()
    self.started = true
  end
  return rendered
end

-- callbacks and levels --------------------------------------------------------------------------------------
local function setCallback(self, key, fn, name)
  self[key] = callbackArg("output:" .. name, fn, 3)
  return self
end
--- fn(blockSeconds, blockIndex) runs before each block is rendered; nil clears it.
function Output:onBlock(fn) return setCallback(self, "onBlockFn", fn, "onBlock") end
--- fn(samples, frames, soundData) receives each finished block (int16_t* interleaved stereo, after gain and limiter); nil clears it.
function Output:tap(fn) return setCallback(self, "tapFn", fn, "tap") end
function Output:setGain(g) rangeArg(g, "output:setGain", "gain", 0); self.gain = g; return g end
function Output:getGain() return self.gain end
function Output:setLimiter(on)
  if type(on) ~= "boolean" then error("output:setLimiter: on must be true or false, got " .. tostring(on), 2) end
  self.limiter = on
  return on
end
function Output:getLimiter() return self.limiter end

-- queries ---------------------------------------------------------------------------------------------------
function Output:getSampleRate() return self.rate end
function Output:getBlockSize() return self.block end
function Output:getBufferCount() return self.buffers end
--- Seconds rendered and queued so far.
function Output:getRenderTime() return self.renderedFrames / self.rate end
function Output:getFreeBuffers()
  if self.closed then return 0 end
  return self.source:getFreeBufferCount()
end
--- Blocks queued and not yet played.
function Output:getQueueDepth()
  if self.closed then return 0 end
  local d = self.buffers - self.source:getFreeBufferCount()
  return d > 0 and d or 0
end
--- Seconds of audio queued ahead of the speakers (estimated from the queue depth).
function Output:getLatency() return self:getQueueDepth() * self.block / self.rate end
--- Estimated time of the audio reaching the speakers now.
function Output:getPlaybackTime()
  local t = self:getRenderTime() - self:getLatency()
  return t > 0 and t or 0
end
function Output:getUnderruns() return self.underruns end
function Output:getSource() return self.source end

--- output:getRenderCost() -> currentMs, peakMs: wall time spent in sunvox.render for the last rendered block,
--- and the largest such time since the output started (or since resetPeakRenderCost()).
function Output:getRenderCost() return self.renderCostMs, self.peakRenderCostMs end

--- output:resetPeakRenderCost() -> the output. The peak starts again from 0.
function Output:resetPeakRenderCost() self.peakRenderCostMs = 0; return self end

-- transport -------------------------------------------------------------------------------------------------
--- Pause playback. Pending audio stays queued; update() renders nothing and counts no underruns.
function Output:pause()
  if self.closed then return nil, "output:pause: output is closed" end
  if not self.paused then self.source:pause(); self.paused = true end
  return true
end
--- Resume after pause(). The next update() refills the queue and restarts playback without counting an underrun.
function Output:resume()
  if self.closed then return nil, "output:resume: output is closed" end
  if self.paused then
    self.paused = false
    self.started = false                      -- the restart is not an underrun
    if self.renderedFrames > 0 then self.source:play(); self.started = true end
  end
  return true
end
function Output:isPaused() return self.paused end

--- Stop and release the source. Safe to call twice. Does not call sunvox.deinit().
function Output:close()
  if self.closed then return true end
  self.closed = true
  pcall(self.source.stop, self.source)
  if self.source.release then pcall(self.source.release, self.source) end
  self.source, self.pool, self.ptrs = nil, nil, nil
  self.onBlockFn, self.tapFn = nil, nil
  return true
end
function Output:isClosed() return self.closed end

return output

--- Scope and signals for lovevox (v1.4 E1): per-module and PCM taps with waveform, peak/RMS/dB levels,
--- envelopes, a Hann-windowed radix-2 FFT, named frequency bands, log-spaced spectrum bins and onset detection.
--- require("sunvox.signals") from the repo root. A vendored copy loaded as require("lib.sunvox.signals")
--- attaches to require("lib.sunvox") instead.
--
-- A tap listens either to a SunVox module (read with proj:scope on every update) or to PCM pushed in with
-- sig:push (a Lua array of floats, a float* or int16_t* buffer, or a LÖVE SoundData), for example from
-- sunvox.render or the D0 output tap. Each tap keeps the latest "samples" frames it has seen.
--
-- sig:update(dt) analyses every tap once: levels (peak, RMS, dB, attack/release envelope, peak hold), the
-- normalised waveform, the FFT, bands, spectrum bins and onsets. Buffers are allocated when a tap is added,
-- so update creates no garbage.
--
-- Levels: peak and RMS are linear (1 = full scale). db = 20*log10(RMS), never below floorDb.
-- Bands: the amplitude of a full-scale sine inside the band reads about 1 (raw); the 0..1 value maps the
--   band's dB from floorDb to 0 dB, then smooths it with the tap's attack and release.
-- Spectrum: log-spaced bins from 20 Hz to min(16 kHz, Nyquist), each the loudest FFT bin it covers, in dB
--   mapped from floorDb to 0 dB.
-- Onsets: positive spectral flux (FFT taps) or positive RMS rise (fft = false), divided by a slow average of
--   the tap's magnitudes (or RMS) so the detector follows loudness. A flux above threshold times the mean of
--   the last "history" fluxes, and above minFlux, fires once per cooldown.
--
-- Paused output: if rendering stops (e.g. output:pause()), SunVox's proj:scope buffer keeps its last rendered samples until rendering resumes, so skip sig:update(dt) or call sig:reset() while output is paused.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.signals$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local ffi = require("ffi")
local A = sunvox._args
local rangeArg, intArg = A.rangeArg, A.intArg

local signals = {}
local Signals = {}
Signals.__index = Signals

local HUGE, LOG10, PI, EXP = math.huge, math.log(10), math.pi, math.exp
local DEFAULT_BANDS = { low = { 20, 250 }, mid = { 250, 2000 }, high = { 2000, 12000 } }
local SPEC_LO, SPEC_HI = 20, 16000
local DEFAULT_ONSET = { threshold = 1.6, minFlux = 0.02, cooldown = 0.12, decay = 0.18, history = 16 }

local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end

local function isProj(v)
  return type(v) == "table" and type(v.scope) == "function" and type(v.module) == "function"
end

local function unknownKeys(t, allowed, what, fn, level)
  local bad = {}
  for k in pairs(t) do if not allowed[k] then bad[#bad + 1] = tostring(k) end end
  if #bad > 0 then
    table.sort(bad)
    local ok = {}
    for k in pairs(allowed) do ok[#ok + 1] = k end
    table.sort(ok)
    error(("%s: %s: unknown key %s. Valid keys: %s"):format(fn, what, table.concat(bad, ", "), table.concat(ok, ", ")),
      (level or 3) + 1)
  end
end

local function nameArg(name, fn, level)
  if type(name) ~= "string" or name == "" then
    error(fn .. ": tap name must be a non-empty string, got " .. show(name), (level or 3) + 1)
  end
  return name
end

local function boolArg(v, what, fn, level)
  if v ~= nil and type(v) ~= "boolean" then error(fn .. ": " .. what .. " must be true or false, got " .. show(v), (level or 3) + 1) end
  return v
end

local function isPow2(n) return n >= 1 and n == math.floor(n) and (n == 1 or n % 2 == 0) and math.floor(math.log(n) / math.log(2) + 0.5) >= 0
  and 2 ^ math.floor(math.log(n) / math.log(2) + 0.5) == n end

-- ---------------------------------------------------------------------------------------------------------
-- FFT: iterative radix-2, in place, on real/imag arrays indexed from 0.
-- ---------------------------------------------------------------------------------------------------------
local function makeFft(n)
  local bits = 0
  while 2 ^ bits < n do bits = bits + 1 end
  local rev = ffi.new("int32_t[?]", n)
  for i = 0, n - 1 do
    local r, x = 0, i
    for _ = 1, bits do r = r * 2 + x % 2; x = math.floor(x / 2) end
    rev[i] = r
  end
  local half = math.max(1, math.floor(n / 2))
  local cs, sn = ffi.new("double[?]", half), ffi.new("double[?]", half)
  for k = 0, half - 1 do
    cs[k] = math.cos(-2 * PI * k / n)
    sn[k] = math.sin(-2 * PI * k / n)
  end
  return { n = n, rev = rev, cs = cs, sn = sn }
end

local function fftRun(f, re, im)
  local n, rev = f.n, f.rev
  for i = 0, n - 1 do
    local j = rev[i]
    if j > i then
      re[i], re[j] = re[j], re[i]
      im[i], im[j] = im[j], im[i]
    end
  end
  local len = 2
  while len <= n do
    local half = math.floor(len / 2)
    local step = n / len
    local cs, sn = f.cs, f.sn
    for i = 0, n - 1, len do
      for j = 0, half - 1 do
        local k = j * step
        local c, s = cs[k], sn[k]
        local a = i + j + half
        local tr = re[a] * c - im[a] * s
        local ti = re[a] * s + im[a] * c
        local br, bi = re[i + j], im[i + j]
        re[a], im[a] = br - tr, bi - ti
        re[i + j], im[i + j] = br + tr, bi + ti
      end
    end
    len = len * 2
  end
end

-- ---------------------------------------------------------------------------------------------------------
-- Taps
-- ---------------------------------------------------------------------------------------------------------
local SPEC_KEYS = { module = true, source = true, channel = true, samples = true, fft = true, attack = true,
  release = true, floorDb = true, peakHold = true, bands = true, spectrumBins = true, onset = true }
local ONSET_KEYS = { threshold = true, minFlux = true, cooldown = true, decay = true, history = true }

local function buildBands(bands, fn, what)
  local list = {}
  for k, r in pairs(bands) do
    if type(k) ~= "string" or k == "" then error(fn .. ": " .. what .. ": band names must be non-empty strings", 4) end
    if type(r) ~= "table" then error(fn .. ": " .. what .. ": band " .. k .. " must be { loHz, hiHz }", 4) end
    local lo, hi = r[1], r[2]
    rangeArg(lo, fn, what .. ": band " .. k .. " loHz", 0, nil, 4)
    rangeArg(hi, fn, what .. ": band " .. k .. " hiHz", 0, nil, 4)
    if hi <= lo then error(fn .. ": " .. what .. ": band " .. k .. " needs hiHz > loHz", 4) end
    list[#list + 1] = { name = k, lo = lo, hi = hi }
  end
  table.sort(list, function(a, b) return a.lo < b.lo or (a.lo == b.lo and a.name < b.name) end)
  return list
end

local function newTap(self, name, spec, fn)
  if spec == nil then spec = {} end
  if type(spec) ~= "table" then error(fn .. ": spec must be a table or nil, got " .. show(spec), 3) end
  unknownKeys(spec, SPEC_KEYS, "spec " .. name, fn, 3)
  local pcm = spec.source == "pcm"
  if spec.source ~= nil and not pcm then error(fn .. ": source must be \"pcm\" or nil, got " .. show(spec.source), 3) end
  local t = { name = name, pcm = pcm }
  if pcm then
    if spec.module ~= nil then error(fn .. ": a pcm tap cannot also name a module", 3) end
  else
    if spec.module == nil then error(fn .. ": spec needs module (a module tap) or source = \"pcm\"", 3) end
    if not self.proj then error(fn .. ": a module tap needs a project: signals.new(proj, opts)", 3) end
    local ok, m = pcall(self.proj.module, self.proj, spec.module)
    if not ok then error(fn .. ": " .. (tostring(m):gsub("^.-:%d+: ", "")), 3) end
    t.module, t.moduleRef = m, spec.module
  end
  local ch = spec.channel == nil and "stereo" or spec.channel
  if ch ~= "stereo" and ch ~= 0 and ch ~= 1 then
    error(fn .. ": channel must be 0, 1 or \"stereo\", got " .. show(ch), 3)
  end
  t.channel = ch
  local useFft = spec.fft ~= false
  boolArg(spec.fft, "fft", fn, 3)
  t.fft = useFft
  local n = spec.samples == nil and 512 or spec.samples
  if useFft then
    intArg(n, fn, "samples", 32, 4096, 4)
    if not isPow2(n) then error(fn .. ": samples must be a power of 2 (32..4096) when fft is on, got " .. show(n), 3) end
  else
    intArg(n, fn, "samples", 1, nil, 4)
    if n > 65536 then error(fn .. ": samples must be at most 65536, got " .. show(n), 3) end
  end
  t.n = n
  t.attack = spec.attack == nil and 0.01 or rangeArg(spec.attack, fn, "attack", 0, nil, 4)
  t.release = spec.release == nil and 0.15 or rangeArg(spec.release, fn, "release", 0, nil, 4)
  t.floorDb = spec.floorDb == nil and -60 or rangeArg(spec.floorDb, fn, "floorDb", -HUGE, 0, 4)
  if t.floorDb >= 0 then error(fn .. ": floorDb must be below 0, got " .. show(t.floorDb), 3) end
  t.peakHoldTime = spec.peakHold == nil and 0.35 or rangeArg(spec.peakHold, fn, "peakHold", 0, nil, 4)

  -- buffers
  t.wave = {}                                   -- 1-based, -1..1
  for i = 1, n do t.wave[i] = 0 end
  t.ring = ffi.new("float[?]", n)                 -- pcm taps: latest n mono samples
  t.wpos, t.filled = 0, 0
  if not pcm then
    t.s0 = ffi.new("int16_t[?]", n)
    if ch == "stereo" then t.s1 = ffi.new("int16_t[?]", n) end
  end
  t.level = { peak = 0, rms = 0, db = t.floorDb, env = 0, peakHold = 0 }
  t.holdLeft = 0
  if useFft then
    t.plan = makeFft(n)
    t.re, t.im = ffi.new("double[?]", n), ffi.new("double[?]", n)
    t.hann = ffi.new("double[?]", n)
    local sum = 0
    for i = 0, n - 1 do
      local w = n > 1 and (0.5 - 0.5 * math.cos(2 * PI * i / (n - 1))) or 1
      t.hann[i] = w
      sum = sum + w
    end
    t.magScale = 2 / sum                          -- full-scale sine at a bin centre reads 1
    t.mag = ffi.new("double[?]", math.floor(n / 2) + 1)
    t.prevMag = ffi.new("double[?]", math.floor(n / 2) + 1)
    t.hasPrev = false
    local bands = spec.bands == nil and DEFAULT_BANDS or spec.bands
    if type(bands) ~= "table" then error(fn .. ": bands must be a table of name = { loHz, hiHz }", 3) end
    t.bands = buildBands(bands, fn, "bands")
    if #t.bands == 0 then error(fn .. ": bands must define at least one band", 3) end
    t.bandsOut, t.bandsRaw, t.bandLevel = {}, {}, {}
    for _, b in ipairs(t.bands) do t.bandsOut[b.name], t.bandsRaw[b.name], t.bandLevel[b.name] = 0, 0, 0 end
    local sb = spec.spectrumBins == nil and 0 or spec.spectrumBins
    intArg(sb, fn, "spectrumBins", 0, 256, 4)
    t.spectrumBins = sb
    if sb > 0 then
      t.spectrum = {}
      t.specEdges = ffi.new("double[?]", sb + 1)
      local hi = math.min(SPEC_HI, self.rate / 2)
      for i = 0, sb do t.specEdges[i] = SPEC_LO * (hi / SPEC_LO) ^ (i / sb); t.spectrum[i + 1] = 0 end
    end
  else
    if spec.bands ~= nil then error(fn .. ": bands need the FFT (fft = true)", 3) end
    if spec.spectrumBins ~= nil and spec.spectrumBins ~= 0 then error(fn .. ": spectrumBins needs the FFT (fft = true)", 3) end
    t.spectrumBins = 0
  end

  local o = spec.onset
  if o == nil then o = {} end
  if type(o) ~= "table" then error(fn .. ": onset must be a table or nil", 3) end
  unknownKeys(o, ONSET_KEYS, "onset", fn, 3)
  t.onset = {
    threshold = o.threshold == nil and DEFAULT_ONSET.threshold or rangeArg(o.threshold, fn, "onset.threshold", 0, nil, 4),
    minFlux = o.minFlux == nil and DEFAULT_ONSET.minFlux or rangeArg(o.minFlux, fn, "onset.minFlux", 0, nil, 4),
    cooldown = o.cooldown == nil and DEFAULT_ONSET.cooldown or rangeArg(o.cooldown, fn, "onset.cooldown", 0, nil, 4),
    decay = o.decay == nil and DEFAULT_ONSET.decay or rangeArg(o.decay, fn, "onset.decay", 0, nil, 4),
  }
  local hist = o.history == nil and DEFAULT_ONSET.history or o.history
  intArg(hist, fn, "onset.history", 1, 1024, 4)
  t.onset.history = hist
  t.fluxHist = ffi.new("double[?]", hist)
  t.fluxCount, t.fluxPos = 0, 0
  t.on = { triggered = false, pulse = 0, flux = 0, threshold = 0, count = 0 }
  t.coolLeft, t.refLevel, t.prevRms = 0, 0, 0
  t.listeners = {}
  return t
end

local function getTap(self, name, fn)
  nameArg(name, fn, 3)
  local t = self.taps[name]
  if not t then error(fn .. ": no tap named " .. show(name), 3) end
  return t
end

local function resetTap(t)
  t.level.env, t.level.peakHold = 0, 0
  t.holdLeft = 0
  if t.bandLevel then for k in pairs(t.bandLevel) do t.bandLevel[k] = 0; t.bandsOut[k] = 0 end end
  t.fluxCount, t.fluxPos = 0, 0
  t.on.pulse, t.on.triggered, t.on.flux, t.on.count = 0, false, 0, 0
  t.coolLeft, t.refLevel, t.prevRms = 0, 0, 0
  t.hasPrev = false
end

-- ---------------------------------------------------------------------------------------------------------
-- Constructor and registration
-- ---------------------------------------------------------------------------------------------------------
local NEW_KEYS = { sampleRate = true, taps = true, proj = true }

--- signals.new(proj, opts) or signals.new(opts) -> signals.
--- proj is optional: only module taps need it. opts.sampleRate maps FFT bins to Hz (the running engine's
--- rate, else 48000). opts.taps = { name = spec } registers taps at once. opts.proj is the same as the first argument.
function signals.new(a, b)
  local fn = "signals.new"
  local proj, opts
  if a == nil or (type(a) == "table" and not isProj(a) and b == nil) then
    proj, opts = nil, a
  elseif isProj(a) then
    proj, opts = a, b
  else
    error(fn .. ": first argument must be a project, an opts table or nil, got " .. show(a), 2)
  end
  if opts == nil then opts = {} end
  if type(opts) ~= "table" then error(fn .. ": opts must be a table or nil, got " .. show(opts), 2) end
  unknownKeys(opts, NEW_KEYS, "opts", fn, 2)
  if opts.proj ~= nil then
    if proj ~= nil then error(fn .. ": proj given twice", 2) end
    if not isProj(opts.proj) then error(fn .. ": proj must be a project", 2) end
    proj = opts.proj
  end
  local rate = opts.sampleRate
  if rate ~= nil then intArg(rate, fn, "sampleRate", 1) end
  rate = rate or (sunvox.getSampleRate and sunvox.getSampleRate()) or 48000
  local self = setmetatable({ proj = proj, rate = rate, taps = {}, order = {}, time = 0, fired = {} }, Signals)
  if opts.taps ~= nil then
    if type(opts.taps) ~= "table" then error(fn .. ": taps must be a table of name = spec", 2) end
    local names = {}
    for k in pairs(opts.taps) do names[#names + 1] = k end
    table.sort(names, function(x, y) return tostring(x) < tostring(y) end)
    for _, k in ipairs(names) do self:add(k, opts.taps[k]) end
  end
  return self
end

--- sig:add(name, spec) -> the signals. spec: module or source = "pcm", channel, samples, fft, attack, release,
--- floorDb, peakHold, bands, spectrumBins, onset.
function Signals:add(name, spec)
  local fn = "signals:add"
  nameArg(name, fn, 2)
  if self.taps[name] then error(fn .. ": a tap named " .. show(name) .. " already exists", 2) end
  local t = newTap(self, name, spec, fn)
  self.taps[name] = t
  self.order[#self.order + 1] = name
  return self
end

function Signals:remove(name)
  getTap(self, name, "signals:remove")
  self.taps[name] = nil
  for i, n in ipairs(self.order) do if n == name then table.remove(self.order, i); break end end
  return self
end

function Signals:has(name)
  nameArg(name, "signals:has", 2)
  return self.taps[name] ~= nil
end

--- sig:list() -> tap names in the order they were added.
function Signals:list()
  local out = {}
  for i, n in ipairs(self.order) do out[i] = n end
  return out
end

function Signals:getSampleRate() return self.rate end
function Signals:getProject() return self.proj end

-- ---------------------------------------------------------------------------------------------------------
-- PCM input
-- ---------------------------------------------------------------------------------------------------------
local function pushSample(t, v)
  if v ~= v then v = 0 elseif v > 1 then v = 1 elseif v < -1 then v = -1 end
  t.ring[t.wpos] = v
  t.wpos = t.wpos + 1
  if t.wpos >= t.n then t.wpos = 0 end
  if t.filled < t.n then t.filled = t.filled + 1 end
end

--- sig:push(name, samples, frames, channels) -> frames taken.
--- samples: a Lua array of interleaved floats (-1..1, 1-based), a float* or int16_t* FFI buffer, or a LÖVE
--- SoundData (int16). frames defaults to the SoundData's frame count or, for a Lua array, #samples / channels.
--- channels defaults to the SoundData's channel count, else 2 for FFI buffers and 1 for Lua arrays.
function Signals:push(name, samples, frames, channels)
  local fn = "signals:push"
  local t = getTap(self, name, fn)
  if not t.pcm then error(fn .. ": tap " .. show(name) .. " is a module tap; only pcm taps take pushed samples", 2) end
  local kind, ptr, sd
  local st = type(samples)
  if st == "table" and samples.getFFIPointer == nil then
    kind = "lua"
  elseif st == "cdata" then
    local ct = tostring(ffi.typeof(samples))
    -- LV48: match the element type exactly. A substring also accepts unsigned or wider types.
    if ct:match("^ctype<float [*]") or ct:match("^ctype<float %[") then kind = "float"
    elseif ct:match("^ctype<short [*]") or ct:match("^ctype<short %[") then kind = "int16"
    else error(fn .. ": samples must be a float or int16_t buffer, got " .. ct, 2) end
    ptr = samples
  elseif st == "userdata" or (st == "table" and samples.getFFIPointer ~= nil) then
    if type(samples.getFFIPointer) ~= "function" or type(samples.getSampleCount) ~= "function"
        or type(samples.getChannelCount) ~= "function" then
      error(fn .. ": samples must be a Lua array, a float* or int16_t* buffer, or a SoundData, got " .. st, 2)
    end
    kind = "sd"
    sd = samples
    if sd.getBitDepth and sd:getBitDepth() ~= 16 then error(fn .. ": only 16-bit SoundData is supported", 2) end
    ptr = ffi.cast("int16_t*", sd:getFFIPointer())
    if channels == nil then channels = sd:getChannelCount() end
    if frames == nil then frames = sd:getSampleCount() end
  else
    error(fn .. ": samples must be a Lua array, a float* or int16_t* buffer, or a SoundData, got " .. st, 2)
  end
  if channels == nil then channels = kind == "lua" and 1 or 2 end
  intArg(channels, fn, "channels", 1, 2)
  if frames == nil then
    if kind == "lua" then frames = math.floor(#samples / channels) else error(fn .. ": frames is required for a buffer", 2) end
  end
  intArg(frames, fn, "frames", 0)
  -- LV48: bound reads by the real size of sized arrays, SoundData and Lua tables.
  -- A raw pointer has no size, so it stays caller-sized.
  if kind == "lua" then
    if #samples < frames * channels then
      error(("%s: samples holds %d values, less than %d frames x %d channels"):format(fn, #samples, frames, channels), 2)
    end
    if channels == 2 then
      for i = 0, frames - 1 do
        if samples[i * 2 + 1] == nil or samples[i * 2 + 2] == nil then
          error(fn .. ": incomplete stereo pair at frame " .. i, 2)
        end
      end
    end
  elseif kind == "sd" then
    local haveCh = sd:getChannelCount()
    local haveFr = sd:getSampleCount()
    if channels ~= haveCh then
      error(("%s: channels %d does not match the SoundData channel count %d"):format(fn, channels, haveCh), 2)
    end
    if frames > haveFr then
      error(("%s: frames %d exceeds the SoundData frame count %d"):format(fn, frames, haveFr), 2)
    end
  else
    local ct = tostring(ffi.typeof(samples))
    if ct:find("%[") then
      local bytes = ffi.sizeof(samples)
      local sampleBytes = kind == "float" and 4 or 2
      local need = frames * channels * sampleBytes
      if bytes < need then
        error(("%s: buffer holds %d bytes, less than %d frames x %d channels x %d bytes"):format(fn, bytes, frames, channels, sampleBytes), 2)
      end
    end
  end
  local ch = t.channel
  for i = 0, frames - 1 do
    local l, r
    local j = i * channels
    if kind == "lua" then
      l = samples[j + 1]
      r = channels == 2 and samples[j + 2] or l
      if type(l) ~= "number" or type(r) ~= "number" then
        error(fn .. ": samples[" .. (j + 1) .. "] is not a number", 2)
      end
    elseif kind == "float" then
      l = ptr[j]
      r = channels == 2 and ptr[j + 1] or l
    else
      l = ptr[j] / 32768
      r = channels == 2 and ptr[j + 1] / 32768 or l
    end
    local v
    if channels == 1 then v = l
    elseif ch == "stereo" then v = (l + r) * 0.5
    elseif ch == 0 then v = l
    else v = r end
    pushSample(t, v)
  end
  return frames
end

-- ---------------------------------------------------------------------------------------------------------
-- Analysis
-- ---------------------------------------------------------------------------------------------------------
local function coef(dt, tau)
  if tau <= 0 then return 1 end
  if dt <= 0 then return 0 end
  return 1 - EXP(-dt / tau)
end

local function dbOf(x, floor)
  if x <= 0 then return floor end
  local d = 20 * math.log(x) / LOG10
  return d < floor and floor or d
end

local function fillWave(self, t)
  local wave, n = t.wave, t.n
  if t.pcm then
    local start = t.wpos                      -- oldest sample (0 when not yet full: the ring starts at 0)
    local missing = n - t.filled
    for i = 0, missing - 1 do wave[i + 1] = 0 end
    for i = 0, t.filled - 1 do
      local k = (start + i) % n
      if t.filled < n then k = i end
      wave[missing + i + 1] = t.ring[k]
    end
    return
  end
  local proj = self.proj
  local ch = t.channel
  if ch == "stereo" then
    local b0, n0 = proj:scope(t.module, n, 0, t.s0)
    local b1, n1 = proj:scope(t.module, n, 1, t.s1)
    n0, n1 = math.min(n0 or 0, n), math.min(n1 or 0, n)
    local got = math.max(n0, n1)
    local missing = n - got
    for i = 1, missing do wave[i] = 0 end
    for i = 0, got - 1 do
      local l = i < n0 and b0[i] or 0
      local r = i < n1 and b1[i] or 0
      wave[missing + i + 1] = (l + r) / (2 * 32768)
    end
  else
    local b, m = proj:scope(t.module, n, ch, t.s0)
    m = math.min(m or 0, n)
    local missing = n - m
    for i = 1, missing do wave[i] = 0 end
    for i = 0, m - 1 do wave[missing + i + 1] = b[i] / 32768 end
  end
end

local function analyseTap(self, t, dt)
  fillWave(self, t)
  local wave, n = t.wave, t.n
  local peak, sum = 0, 0
  for i = 1, n do
    local v = wave[i]
    local a = v < 0 and -v or v
    if a > peak then peak = a end
    sum = sum + v * v
  end
  local rms = math.sqrt(sum / n)
  local L = t.level
  L.peak, L.rms = peak, rms
  L.db = dbOf(rms, t.floorDb)
  L.env = L.env + (rms - L.env) * coef(dt, rms > L.env and t.attack or t.release)
  if peak >= L.peakHold then
    L.peakHold = peak
    t.holdLeft = t.peakHoldTime
  else
    t.holdLeft = t.holdLeft - dt
    if t.holdLeft <= 0 then L.peakHold = L.peakHold + (peak - L.peakHold) * coef(dt, t.release) end
  end

  local flux
  if t.fft then
    local re, im, hann = t.re, t.im, t.hann
    for i = 0, n - 1 do re[i] = wave[i + 1] * hann[i]; im[i] = 0 end
    fftRun(t.plan, re, im)
    local half = math.floor(n / 2)
    local mag, prev = t.mag, t.prevMag
    local scale = t.magScale
    local total = 0
    flux = 0
    for k = 0, half do
      local m = math.sqrt(re[k] * re[k] + im[k] * im[k]) * scale
      if k == 0 or k == half then m = m * 0.5 end
      mag[k] = m
      total = total + m
      local d = m - prev[k]
      if d > 0 then flux = flux + d end
      prev[k] = m
    end
    if not t.hasPrev then flux = 0 end
    t.hasPrev = true
    -- bands
    local binHz = self.rate / n
    local up = coef(dt, t.attack)
    local down = coef(dt, t.release)
    for _, b in ipairs(t.bands) do
      local s = 0
      local k0 = math.max(1, math.ceil(b.lo / binHz - 1e-9))
      local k1 = math.min(half, math.floor(b.hi / binHz + 1e-9))
      if k1 < k0 then                       -- band narrower than a bin: take the nearest bin
        local k = math.floor((b.lo + b.hi) * 0.5 / binHz + 0.5)
        if k >= 1 and k <= half then s = mag[k] * mag[k] end
      else
        for k = k0, k1 do s = s + mag[k] * mag[k] end
      end
      local raw = math.sqrt(s)
      t.bandsRaw[b.name] = raw
      local target = (dbOf(raw, t.floorDb) - t.floorDb) / -t.floorDb
      if target > 1 then target = 1 elseif target < 0 then target = 0 end   -- LV41: normalized bands stay in 0..1
      local cur = t.bandLevel[b.name]
      cur = cur + (target - cur) * (target > cur and up or down)
      t.bandLevel[b.name] = cur
      t.bandsOut[b.name] = cur
    end
    if t.spectrum then
      local edges = t.specEdges
      for i = 0, t.spectrumBins - 1 do
        -- the FFT bins inside this log bin; a log bin narrower than an FFT bin reads the FFT bin
        -- under its centre frequency, interpolated between the two nearest FFT bins
        local k0 = math.max(1, math.ceil(edges[i] / binHz - 1e-9))
        local k1 = math.min(half, math.ceil(edges[i + 1] / binHz - 1e-9) - 1)
        local m = 0
        if k1 < k0 then
          local x = math.sqrt(edges[i] * edges[i + 1]) / binHz
          local ka = math.floor(x)
          local fr = x - ka
          local ma = (ka >= 1 and ka <= half) and mag[ka] or 0
          local mb = (ka + 1 >= 1 and ka + 1 <= half) and mag[ka + 1] or 0
          m = ma + (mb - ma) * fr
        else
          for k = k0, k1 do if mag[k] > m then m = mag[k] end end
        end
        local norm = (dbOf(m, t.floorDb) - t.floorDb) / -t.floorDb
        if norm > 1 then norm = 1 elseif norm < 0 then norm = 0 end       -- LV41
        t.spectrum[i + 1] = norm
      end
    end
    -- reference level: slow average of total magnitude
    t.refLevel = t.refLevel + (total - t.refLevel) * coef(dt, 0.5)
    flux = flux / math.max(t.refLevel, total * 0.25, 1e-6)
  else
    flux = rms - t.prevRms
    if flux < 0 then flux = 0 end
    t.prevRms = rms
    t.refLevel = t.refLevel + (rms - t.refLevel) * coef(dt, 0.5)
    flux = flux / math.max(t.refLevel, rms * 0.25, 1e-6)
  end

  -- onset
  local o, on = t.onset, t.on
  local mean = 0
  if t.fluxCount > 0 then
    for i = 0, t.fluxCount - 1 do mean = mean + t.fluxHist[i] end
    mean = mean / t.fluxCount
  end
  local thr = mean * o.threshold
  on.flux, on.threshold = flux, thr
  t.coolLeft = t.coolLeft - dt
  local fired = false
  if flux > o.minFlux and flux > thr and t.coolLeft <= 1e-9 then
    fired = true
    on.count = on.count + 1
    on.pulse = 1
    t.coolLeft = o.cooldown
  elseif dt > 0 then
    if o.decay <= 0 then on.pulse = 0 else on.pulse = on.pulse * EXP(-dt / o.decay) end
    if on.pulse < 1e-4 then on.pulse = 0 end
  end
  on.triggered = fired
  t.fluxHist[t.fluxPos] = flux
  t.fluxPos = (t.fluxPos + 1) % o.history
  if t.fluxCount < o.history then t.fluxCount = t.fluxCount + 1 end
  return fired
end

--- sig:update(dt) -> the signals. Analyses every tap and fires onOnset listeners.
function Signals:update(dt)
  local fn = "signals:update"
  if dt == nil then dt = 0 end
  if type(dt) ~= "number" or dt ~= dt or dt < 0 or dt == HUGE then error(fn .. ": dt must be a finite number >= 0, got " .. show(dt), 2) end
  self.time = self.time + dt
  local fired = self.fired
  local nf = 0
  for _, name in ipairs(self.order) do
    local t = self.taps[name]
    if t and analyseTap(self, t, dt) then nf = nf + 1; fired[nf] = t end
  end
  for i = 1, nf do
    local t = fired[i]
    fired[i] = nil
    if self.taps[t.name] == t then
      local ls = t.listeners
      local count = #ls
      t.dispatching = true
      for j = 1, count do
        local l = ls[j]
        if l and l.fn then
        local okCb, errCb = pcall(l.fn, t.name, t.on.flux)
        if not okCb then
          t.dispatching = false
          for q = #ls, 1, -1 do if ls[q].fn == nil then table.remove(ls, q) end end
          error(errCb, 0)
        end
        end
      end
      t.dispatching = false
      for j = #ls, 1, -1 do if ls[j].fn == nil then table.remove(ls, j) end end
    end
  end
  return self
end

-- ---------------------------------------------------------------------------------------------------------
-- Reads
-- ---------------------------------------------------------------------------------------------------------
--- sig:getLevel(name) -> { peak, rms, db, env, peakHold }. A fresh table each call.
function Signals:getLevel(name)
  local L = getTap(self, name, "signals:getLevel").level
  return { peak = L.peak, rms = L.rms, db = L.db, env = L.env, peakHold = L.peakHold }
end

--- sig:getWaveform(name) -> wave, count. wave is the tap's own 1-based table of -1..1 samples, overwritten by
--- the next update; copy it to keep it.
function Signals:getWaveform(name)
  local t = getTap(self, name, "signals:getWaveform")
  return t.wave, t.n
end

--- sig:getBands(name) -> { [band] = 0..1 } smoothed, or nil when fft = false. The tap's own table.
function Signals:getBands(name)
  return getTap(self, name, "signals:getBands").bandsOut
end

--- sig:getBandsRaw(name) -> { [band] = linear magnitude } or nil when fft = false. The tap's own table.
function Signals:getBandsRaw(name)
  return getTap(self, name, "signals:getBandsRaw").bandsRaw
end

--- sig:getBandNames(name) -> band names sorted by loHz, or nil when fft = false.
function Signals:getBandNames(name)
  local t = getTap(self, name, "signals:getBandNames")
  if not t.bands then return nil end
  local out = {}
  for i, b in ipairs(t.bands) do out[i] = b.name end
  return out
end

--- sig:getSpectrum(name) -> bins, count (log-spaced 0..1), or nil when spectrumBins = 0.
function Signals:getSpectrum(name)
  local t = getTap(self, name, "signals:getSpectrum")
  if not t.spectrum then return nil end
  return t.spectrum, t.spectrumBins
end

--- sig:getOnset(name) -> { triggered, pulse, flux, threshold, count }. A fresh table each call.
function Signals:getOnset(name)
  local o = getTap(self, name, "signals:getOnset").on
  return { triggered = o.triggered, pulse = o.pulse, flux = o.flux, threshold = o.threshold, count = o.count }
end

--- sig:onOnset(name, fn) -> unsubscribe. fn(name, flux) runs inside update when the tap fires.
--- A listener may unsubscribe itself or others while it runs.
function Signals:onOnset(name, cb)
  local t = getTap(self, name, "signals:onOnset")
  if type(cb) ~= "function" then error("signals:onOnset: listener must be a function, got " .. show(cb), 2) end
  local l = { fn = cb }
  t.listeners[#t.listeners + 1] = l
  return function()
    if l.fn == nil then return false end
    l.fn = nil
    if not t.dispatching then
      for j = #t.listeners, 1, -1 do if t.listeners[j] == l then table.remove(t.listeners, j) end end
    end
    return true
  end
end

--- sig:reset(name) -> the signals. Clears smoothing, peak hold and onset history for one tap, or all taps.
function Signals:reset(name)
  if name == nil then
    for _, t in pairs(self.taps) do resetTap(t) end
  else
    resetTap(getTap(self, name, "signals:reset"))
  end
  return self
end

--- sig:getTelemetry() -> { sampleRate, taps = { { name, source, module, peak, rms, db, env, peakHold,
--- onsetPulse, onsetCount, onsetTriggered, bands = { { name, value } } or nil } ... } } in add order. Plain data.
function Signals:getTelemetry()
  local out = { sampleRate = self.rate, taps = {} }
  for i, name in ipairs(self.order) do
    local t = self.taps[name]
    local L = t.level
    local e = { name = name, source = t.pcm and "pcm" or "module", module = t.moduleRef,
      peak = L.peak, rms = L.rms, db = L.db, env = L.env, peakHold = L.peakHold,
      onsetPulse = t.on.pulse, onsetCount = t.on.count, onsetTriggered = t.on.triggered }
    if t.bands then
      local bs = {}
      for j, b in ipairs(t.bands) do bs[j] = { name = b.name, value = t.bandLevel[b.name] } end
      e.bands = bs
    end
    out.taps[i] = e
  end
  return out
end

return signals

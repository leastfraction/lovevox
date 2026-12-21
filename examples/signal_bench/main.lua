-- Signal bench (v1.4 E1): scope and signals with sunvox/signals.lua.
-- From the repo root:  love examples/signal_bench
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
--
-- A rhythmic patch on the clock: a DrumSynth kick on every beat, a bass line on eighths and an arpeggio on
-- sixteenth notes. Four taps:
--   master  PCM tap fed by the D0 output tap (what reaches the speakers)
--   kick    module tap on Kick
--   bass    module tap on Bass
--   arp     module tap on Arp, level and onset only (fft = false)
--
-- Keys:
--   Space   pause / resume the beat (audio keeps rendering, so held notes ring out and keys 1-3 still play)
--   1       kick hit      2   bass note      3   chime
--   F3      debug overlay (with the signals section)
--   Esc     quit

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
local signalsMod = requireLib("sunvox.signals")
local overlayMod = requireLib("sunvox.overlay")

local proj, clock, out, sig, ov
local offline, status
local paused = false
local sampleAcc = 0
local time = 0
local log = {}
local scopeLine                     -- reused line points for the oscilloscope
local onsetFlash = 0

local function addLog(text)
  table.insert(log, 1, ("%5.2f  %s"):format(time, text))
  log[6] = nil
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

-- Runs per rendered block. While the beat is paused the clock is stopped (it releases the notes it holds),
-- but sunvox.update keeps running so releases, ramps and timers still advance.
local function stepAudio(dt)
  if clock then clock:update(dt) end
  sunvox.update(dt)
end

local ARP = { "C4", "E4", "G4", "B4", "C5", "B4", "G4", "E4" }
local BASS = { "C2", "C2", "A1", "G1" }

function love.load(args)
  offline = wantOffline(args)
  if not sunvox.isInitialized() then
    local ok, err = sunvox.init{ offline = true, freq = 48000, libpath = libPath() }
    if not ok then status = tostring(err); return end
  end
  if not offline then
    local o, err = outputMod.new{ sampleRate = 48000, block = 480, buffers = 7, limiter = true,
      onBlock = function(bs) stepAudio(bs) end,
      tap = function(samples, frames) if sig then sig:push("master", samples, frames, 2) end end }
    if o then out = o else
      offline = true
      status = "no LÖVE output (" .. tostring(err):sub(1, 50) .. "); rendering offline"
    end
  end

  proj = assert(sunvox.new())
  proj:buildGraph({
    scaled = "real",
    modules = {
      { name = "Kick", type = "DrumSynth", ctls = { ["Bass volume"] = 230, ["Hihat volume"] = 0, ["Snare volume"] = 0,
        ["Bass length"] = 90 } },
      { name = "Bass", type = "Generator", ctls = { Volume = 60, Waveform = 2, Release = 60 } },
      { name = "Arp", type = "FM", ctls = { ["C.Volume"] = 45, ["C.Sustain"] = 0, ["C.Release"] = 60 } },
      { name = "Chime", type = "FM", ctls = { ["C.Volume"] = 60, ["C.Sustain"] = 0, ["C.Release"] = 300 } },
    },
    routes = { { "Kick", "Output" }, { "Bass", "Output" }, { "Arp", "Output" }, { "Chime", "Output" } },
  })

  sig = signalsMod.new(proj, { taps = {
    master = { source = "pcm", spectrumBins = 16 },
    kick = { module = "Kick" },
    bass = { module = "Bass" },
    arp = { module = "Arp", fft = false, samples = 512 },
  } })
  sig:onOnset("master", function(_, flux) onsetFlash = 1; addLog(("master onset  flux %.2f"):format(flux)) end)

  clock = assert(clockMod.new(proj, { bpm = 112, beatsPerBar = 4, lookahead = 0.1 }))
  local step16 = 0
  clock:everyAhead("1/16", function(_, _, beat)
    local s = step16 % 16
    step16 = step16 + 1
    if s % 4 == 0 then clock:at(beat, { module = "Kick", note = "C3", vel = 0.9, durationBeats = 0.5 }) end
    if s % 2 == 0 then
      clock:at(beat, { module = "Bass", note = BASS[math.floor(s / 4) + 1], vel = 0.6, durationBeats = 0.4 })
    end
    clock:at(beat, { module = "Arp", note = ARP[s % 8 + 1], vel = 0.45, durationBeats = 0.2 })
  end)
  clock:start()

  ov = overlayMod.new{ proj = proj, clock = clock, output = out, signals = sig, toggleKey = "f3",
    title = "signal bench", x = 620, y = 12, width = 368 }
  status = status or (offline and "offline" or "LÖVE output (D0)")
  addLog("running")
end

function love.update(dt)
  dt = math.min(dt, 0.1)
  if ov then ov:update(dt) end
  if not proj then return end
  if not paused then time = time + dt end
  onsetFlash = math.max(0, onsetFlash - dt * 4)
  if out then
    local n, err = out:update()
    if not n then addLog("output: " .. tostring(err)) end
  else
    stepAudio(dt)
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 48000)
      local n = math.floor(sampleAcc)
      sampleAcc = sampleAcc - n
      n = math.min(n, 48000 * 10)
      if n > 0 then
        local buf = sunvox.render(n)
        if buf then sig:push("master", buf, n, 2) end
      end
  end
  sig:update(dt)
end

-- Space pauses the beat, not the audio: rendering continues, so proj:scope keeps seeing fresh samples and
-- the taps fall to silence as the held notes are released. (Pausing the output instead would freeze
-- SunVox's scope buffers on their last rendered samples.)
local function setPaused(p)
  paused = p
  if clock then
    if p then clock:stop() else clock:start() end
  end
  addLog(p and "beat paused" or "beat resumed")
end

function love.keypressed(key)
  if not proj then return end
  if ov and ov:keypressed(key) then return end
  if key == "space" then setPaused(not paused)
  elseif key == "1" then proj:note("Kick", "C3", 0.9, nil, 0.25); addLog("kick")
  elseif key == "2" then proj:note("Bass", "C2", 0.7, nil, 0.4); addLog("bass")
  elseif key == "3" then proj:note("Chime", "G5", 0.7, nil, 0.3); addLog("chime")
  elseif key == "escape" then love.event.quit()
  end
end

local function dbText(db)
  if not db or db <= -60 then return " -inf" end
  return ("%5.1f"):format(db)
end

local function meter(x, y, w, h, frac, r, g, b)
  love.graphics.setColor(0.18, 0.19, 0.23)
  love.graphics.rectangle("fill", x, y, w, h)
  love.graphics.setColor(r, g, b)
  love.graphics.rectangle("fill", x, y, w * math.max(0, math.min(1, frac)), h)
end

function love.draw()
  local g = love.graphics
  g.clear(0.07, 0.08, 0.1)
  if not proj then g.setColor(1, 1, 1); g.print("SunVox: " .. tostring(status), 24, 24); return end
  local ml = sig:getLevel("master")
  local mo = sig:getOnset("master")
  local mb = sig:getBands("master")

  -- audio-reactive backdrop: low band swells, onsets flash
  local low = mb and mb.low or 0
  g.setColor(0.12 + 0.25 * low, 0.1 + 0.1 * (mb and mb.mid or 0), 0.18 + 0.2 * onsetFlash, 1)
  g.circle("fill", 930, 612, 24 + 36 * low + 12 * onsetFlash)

  g.setColor(0.9, 0.9, 0.92)
  g.print("Signal bench (v1.4 E1)   " .. tostring(status) .. (paused and "   BEAT PAUSED" or ""), 24, 16)
  g.print("Space pause/resume beat   1 kick   2 bass   3 chime   F3 overlay   Esc quit", 24, 36)

  -- oscilloscope of the master tap
  local wave, n = sig:getWaveform("master")
  local ox, oy, ow, oh = 24, 70, 560, 180
  g.setColor(0.12, 0.13, 0.16); g.rectangle("fill", ox, oy, ow, oh)
  g.setColor(0.25, 0.27, 0.32); g.line(ox, oy + oh / 2, ox + ow, oy + oh / 2)
  -- display gain: bring the tallest sample to about 90% of half the height (at most x8)
  local wpeak = 0
  for i = 1, n do wpeak = math.max(wpeak, math.abs(wave[i])) end
  local wgain = wpeak > 0 and math.min(8, 0.9 / wpeak) or 1
  scopeLine = scopeLine or {}
  for i = 1, n do
    scopeLine[i * 2 - 1] = ox + (i - 1) / (n - 1) * ow
    scopeLine[i * 2] = oy + oh / 2 - wave[i] * wgain * oh / 2 * 0.95
  end
  for i = n * 2 + 1, #scopeLine do scopeLine[i] = nil end
  g.setColor(0.45, 0.9, 0.65); g.setLineWidth(1.5)
  if n >= 2 then g.line(scopeLine) end
  g.setLineWidth(1)
  g.setColor(0.6, 0.8, 1); g.print(("master waveform   (display x%.1f)"):format(wgain), ox + 6, oy + 4)

  -- meters
  local mx, my = 610, 70
  g.setColor(0.6, 0.8, 1); g.print("master levels", mx, my - 0)
  local rows = { { "peak", ml.peak }, { "rms", ml.rms }, { "env", ml.env } }
  for i, r in ipairs(rows) do
    local y = my + 20 + (i - 1) * 22
    g.setColor(0.8, 0.8, 0.82); g.print(r[1], mx, y - 3)
    meter(mx + 44, y, 220, 12, r[2], 0.4, 0.85, 0.5)
  end
  g.setColor(0.8, 0.8, 0.82)
  g.print(("peak %s   rms %s dB   hold %.2f"):format(("%.2f"):format(ml.peak), dbText(ml.db), ml.peakHold), mx, my + 88)
  -- peak hold marker on the peak row
  g.setColor(1, 1, 1); g.rectangle("fill", mx + 44 + 220 * math.min(1, ml.peakHold) - 1, my + 18, 2, 16)

  -- onset ring and counter
  local cx, cy = 905, my + 60
  g.setColor(0.3 + 0.7 * mo.pulse, 0.3 + 0.5 * mo.pulse, 0.25)
  g.setLineWidth(3); g.circle("line", cx, cy, 22 + 14 * mo.pulse); g.setLineWidth(1)
  g.setColor(0.85, 0.85, 0.88)
  g.print(("onsets %d"):format(mo.count), cx - 30, cy + 42)
  g.print(("flux %.2f / %.2f"):format(mo.flux, mo.threshold), cx - 44, cy + 58)

  -- bands and spectrum
  local bx, by = 24, 280
  g.setColor(0.6, 0.8, 1); g.print("master bands", bx, by)
  local names = sig:getBandNames("master")
  local cols = { { 0.95, 0.45, 0.35 }, { 0.95, 0.8, 0.35 }, { 0.45, 0.7, 0.95 } }
  for i, bn in ipairs(names) do
    local x = bx + (i - 1) * 60
    local v = mb[bn] or 0
    g.setColor(cols[(i - 1) % 3 + 1]); g.rectangle("fill", x, by + 170 - 140 * v, 44, 140 * v)
    g.setColor(0.8, 0.8, 0.82); g.print(bn, x, by + 174)
  end
  local sp, sc = sig:getSpectrum("master")
  if sp then
    local sx = bx + 210
    g.setColor(0.6, 0.8, 1); g.print(sc .. "-bin spectrum (log)", sx, by)
    for i = 1, sc do
      local v = sp[i]
      g.setColor(0.5, 0.6 + 0.3 * v, 0.9)
      g.rectangle("fill", sx + (i - 1) * 22, by + 170 - 140 * v, 18, 140 * v)
    end
  end

  -- module taps
  local tx, ty = 24, 490
  g.setColor(0.6, 0.8, 1); g.print("module taps (proj:scope)", tx, ty)
  local row = 0
  for _, name in ipairs({ "kick", "bass", "arp" }) do
    local L = sig:getLevel(name)
    local o = sig:getOnset(name)
    local y = ty + 24 + row * 26
    row = row + 1
    g.setColor(0.85, 0.85, 0.88); g.print(name, tx, y - 3)
    meter(tx + 50, y, 200, 12, (L.db + 60) / 60, 0.4, 0.85, 0.5)
    local b = sig:getBands(name)
    local txt = ("%s dB   onsets %d"):format(dbText(L.db), o.count)
    if b then txt = txt .. ("   low %.2f  mid %.2f  high %.2f"):format(b.low, b.mid, b.high) else txt = txt .. "   (fft off)" end
    g.print(txt, tx + 262, y - 3)
    if o.pulse > 0.05 then g.setColor(1, 0.8, 0.3, o.pulse); g.circle("fill", tx + 560, y + 6, 6) end
  end

  g.setColor(0.6, 0.8, 1); g.print("onsets", 640, 490)
  for i, line in ipairs(log) do
    g.setColor(0.75, 0.75, 0.78, 1 - (i - 1) * 0.1)
    g.print(line, 640, 508 + i * 16)
  end
  g.setColor(1, 1, 1)
  if ov then ov:draw() end
end

function love.quit()
  if out then out:close() end
  if clock then pcall(clock.stop, clock) end
  if sunvox.isInitialized() then sunvox.deinit() end
end

-- for the headless smoke test
function love.getSignalBench()
  return { proj = proj, clock = clock, output = out, signals = sig, overlay = ov, paused = paused, log = log,
    status = status }
end

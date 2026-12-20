-- examples/pack_bench/main.lua : P2 pack bench. All of v1.3 together, driven by pack.lua next to this file.
--   1..5        fire footstep, chime, thunder, radio_burst, mood_night (mood_night waits for the next bar)
--   click       cue buttons, bus M / S buttons, macro sliders (click or drag)
--   Tab         select the next macro;  Left / Right  move the selected macro
--   R           reload pack.lua now     W    toggle auto-watch (on by default)
--   M           start / stop the music loop
--   F3          debug overlay (D5)
-- Edit pack.lua and save: the bench validates and reloads it live. A broken save shows its error and the
-- previous pack keeps playing.
-- Run from the repo root: love examples/pack_bench [--offline]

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
local packMod = requireLib("sunvox.pack")
local outputMod = requireLib("sunvox.output")
local overlayMod = requireLib("sunvox.overlay")

local proj, clock, p, out, ov
local offline, status
local log, issues = {}, {}
local musicOn = true
local sampleAcc = 0
local PACK_PATH
local selected = 1
local drag = nil
local flash = 0
local CUE_KEYS = { "footstep", "chime", "thunder", "radio_burst", "mood_night" }

-- layout
local SLIDER_X, SLIDER_W, SLIDER_Y0, SLIDER_DY = 170, 260, 150, 44
local CUE_X, CUE_Y0, CUE_W, CUE_H, CUE_DY = 24, 380, 150, 30, 36
local BUS_X, BUS_Y0, BUS_DY = 560, 150, 46

local function addLog(line)
  table.insert(log, 1, line)
  log[9] = nil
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
  for _, pth in ipairs({ base .. "/../" .. rel, base .. "/" .. rel, rel }) do
    local f = io.open(pth, "rb")
    if f then f:close(); return pth end
  end
end

local function findPack()
  for _, c in ipairs({ "pack.lua", "examples/pack_bench/pack.lua" }) do
    if love.filesystem.getInfo(c, "file") then return c end
  end
  local base = love.filesystem.getSourceBaseDirectory() or ""
  local abs = base .. "/examples/pack_bench/pack.lua"
  local f = io.open(abs, "rb")
  if f then f:close(); return abs end
  return "pack.lua"
end

local chords = { { "C3", "E3", "G3" }, { "A2", "C3", "E3" }, { "F2", "A2", "C3" }, { "G2", "B2", "D3" } }
local basses = { "C2", "A1", "F1", "G1" }

local function checkStep(tag, ok, err)
  if ok == nil and err ~= nil then addLog(tag .. ": " .. tostring(err)) end
end

local function stepAudio(dt)
  if clock then checkStep("clock", clock:update(dt)) end
  if p then
    checkStep("cues", p.cues:update(dt))
    checkStep("macros", p.macros:update(dt))
    checkStep("buses", p.buses:update(dt))
  end
  checkStep("sunvox", sunvox.update(dt))
end

local blockHooked = false

local function loadPack()
  if clock then pcall(clock.stop, clock); clock = nil end
  if proj and not proj:isClosed() then pcall(proj.close, proj) end
  proj, p, ov = nil, nil, nil

  proj = assert(sunvox.new())
  clock = assert(clockMod.new(proj, { bpm = 96, beatsPerBar = 4, lookahead = 0.1 }))
  local loaded, errs = packMod.load(PACK_PATH, { proj = proj, clock = clock })
  if not loaded then
    issues = errs or {}
    pcall(clock.stop, clock); clock = nil
    pcall(proj.close, proj); proj = nil
    status = "pack.lua did not load (press R to retry)"
    addLog("pack.lua did not load")
    return false
  end
  p, issues = loaded, errs or {}
  p.cues:enableLog(16)
  p:watch(0.4)
  p:onReload(function(_, warnings)
    issues = warnings or {}
    addLog("reloaded (#" .. p:getReloadCount() .. ")" .. (#issues > 0 and (" with " .. #issues .. " warning(s)") or ""))
  end)
  p:onError(function(e)
    issues = e or {}
    addLog("reload refused: " .. #issues .. " problem(s); previous pack kept")
  end)
  p.cues:on("flash", function() flash = 1 end)
  p.cues:on("mood", function(d) addLog("mood -> " .. tostring(d)) end)

  local bar = 0
  clock:everyAhead("bar", function(_, _, beat)
    if not musicOn then return end
    local i = bar % 4 + 1
    bar = bar + 1
    for _, n in ipairs(chords[i]) do clock:at(beat, { module = "Chord", note = n, vel = 0.35, durationBeats = 3.8 }) end
    for k = 0, 3 do clock:at(beat + k, { module = "Bass", note = basses[i], vel = 0.6, durationBeats = 0.8 }) end
  end)
  proj:note("Pad", "E3", 0.5)
  proj:note("Pad", "B3", 0.4)
  clock:start()

  if out and not blockHooked then
    out:onBlock(function(dt) stepAudio(dt) end)
    blockHooked = true
  end

  ov = overlayMod.new{ proj = proj, clock = clock, output = out, buses = p.buses, macros = p.macros,
    cues = p.cues, pack = p, toggleKey = "f3", title = "pack bench", x = 718, y = 12, width = 370 }
  addLog("loaded " .. PACK_PATH)
  status = offline and "offline" or "LÖVE output (D0)"
  return true
end

function love.load(args)
  if love.keyboard and love.keyboard.setKeyRepeat then love.keyboard.setKeyRepeat(true) end
  offline = wantOffline(args)
  if not sunvox.isInitialized() then
    local ok, err = sunvox.init{ offline = true, freq = 48000, libpath = libPath() }
    if not ok then status = tostring(err); return end
  end
  if not offline then
    local o, err = outputMod.new{ sampleRate = 48000, block = 480, buffers = 7, limiter = true }
    if o then out = o else
      offline = true
      status = "no LÖVE output (" .. tostring(err):sub(1, 50) .. "); rendering offline"
    end
  end

  PACK_PATH = findPack()
  loadPack()
end

function love.update(dt)
  dt = math.min(dt, 0.1)
  if ov then ov:update(dt) end
  flash = math.max(0, flash - dt * 3)
  if not proj or not p then return end
  if out then
    local n, err = out:update()
    if not n then addLog("output: " .. tostring(err)) end
    p:update(dt)
  else
    stepAudio(dt)
    p:update(dt)
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 44100)
    local n = math.floor(sampleAcc)
    sampleAcc = sampleAcc - n
    n = math.min(n, 44100 * 10)
    if n > 0 then sunvox.render(n) end
  end
end

local function macroNames() return p and p.macros:getNames() or {} end

local function setMacroNorm(name, t)
  local lo, hi = p.macros:getRange(name)
  t = math.max(0, math.min(1, t))
  return p.macros:set(name, lo + (hi - lo) * t)
end

local function fireCue(name)
  local ok, h, reason = pcall(p.cues.fire, p.cues, name)
  if not ok then addLog("could not fire " .. name)
  elseif h then addLog("fire " .. name .. (h:isWaiting() and " (waiting for the bar)" or ""))
  else addLog(name .. " skipped (" .. tostring(reason) .. ")") end
end

function love.keypressed(key, _, repeatKey)
  if ov and ov:keypressed(key) then return end
  if not p then
    if key == "r" and PACK_PATH then loadPack() end
    return
  end
  if repeatKey and key ~= "left" and key ~= "right" then return end
  local n = tonumber(key)
  if n and CUE_KEYS[n] and p.cues then
    local names = {}
    for _, c in ipairs(p.cues:getCueNames()) do names[c] = true end
    if names[CUE_KEYS[n]] then fireCue(CUE_KEYS[n]) else addLog("no cue " .. CUE_KEYS[n]) end
  elseif key == "tab" then
    local m = macroNames()
    if #m > 0 then selected = selected % #m + 1 end
  elseif key == "left" or key == "right" then
    local name = macroNames()[selected]
    if name then
      local lo, hi = p.macros:getRange(name)
      local t = (p.macros:getTarget(name) - lo) / (hi - lo) + (key == "right" and 0.05 or -0.05)
      addLog(("%s -> %.2f"):format(name, setMacroNorm(name, t)))
    end
  elseif key == "r" then
    if p:reload() then addLog("R: reload ok") end
  elseif key == "w" then
    if p:isWatching() then p:unwatch(); addLog("auto-watch off") else p:watch(0.4); addLog("auto-watch on") end
  elseif key == "m" then
    musicOn = not musicOn
    addLog(musicOn and "music on" or "music off")
  end
end

local function inside(x, y, rx, ry, rw, rh) return x >= rx and x <= rx + rw and y >= ry and y <= ry + rh end

function love.mousepressed(x, y, button)
  if button ~= 1 or not p then return end
  local names = macroNames()
  for i, name in ipairs(names) do
    local sy = SLIDER_Y0 + (i - 1) * SLIDER_DY
    if inside(x, y, SLIDER_X - 6, sy - 8, SLIDER_W + 12, 24) then
      selected = i
      drag = name
      setMacroNorm(name, (x - SLIDER_X) / SLIDER_W)
      return
    end
  end
  for i, cue in ipairs(CUE_KEYS) do
    local cy = CUE_Y0 + (i - 1) * CUE_DY
    if inside(x, y, CUE_X, cy, CUE_W, CUE_H) then fireCue(cue); return end
  end
  for i, bus in ipairs(p.buses:getBusNames()) do
    local by = BUS_Y0 + (i - 1) * BUS_DY
    if inside(x, y, BUS_X + 380, by, 26, 22) then
      p.buses:mute(bus, not p.buses:isMuted(bus)); return
    elseif inside(x, y, BUS_X + 410, by, 26, 22) then
      p.buses:solo(bus, not p.buses:isSolo(bus)); return
    end
  end
end

function love.mousemoved(x)
  if drag and p then setMacroNorm(drag, (x - SLIDER_X) / SLIDER_W) end
end

function love.mousereleased(_, _, button)
  if button == 1 and drag and p then
    addLog(("%s -> %.2f"):format(drag, p.macros:getTarget(drag)))
    drag = nil
  end
end

local READOUT = {
  brightness = { "MusicFilt", "Freq", "Hz" }, resonance = { "MusicFilt", "Q", "" },
  space = { "Space", "Wet", "" }, tone = { "Chord", "Waveform", "" },
}

local function readout(name)
  local r = READOUT[name]
  if not r then return "" end
  local ok, v = pcall(proj.getCtl, proj, r[1], r[2], 0)
  if not ok then return "" end
  return ("%s %s %d%s"):format(r[1], r[2], v, r[3] ~= "" and (" " .. r[3]) or "")
end

function love.draw()
  local g = love.graphics
  g.clear(0.1 + flash * 0.6, 0.1 + flash * 0.6, 0.12 + flash * 0.6)
  g.setColor(0.92, 0.9, 0.85)
  g.print("lovevox  -  pack bench  (" .. tostring(status) .. ")", 24, 16)
  g.setColor(0.65, 0.65, 0.68)
  g.print("1-5 / click cues   drag sliders, Tab + Left/Right macros   click M/S   R reload   W watch   M music   F3 debug overlay", 24, 36)
  if not p then
    g.setColor(0.95, 0.4, 0.3)
    g.print("pack.lua did not load:", 24, 80)
    local y = 104
    for _, i in ipairs(issues) do g.print(("%s %s: %s"):format(i.severity, i.path, i.message), 24, y); y = y + 20 end
    return
  end

  -- banner
  local err = p:getLastError()
  local meta = p:getMeta()
  g.setColor(0.92, 0.9, 0.85)
  g.print(("pack: %s   reloads: %d   auto-watch: %s"):format(tostring(meta.name), p:getReloadCount(),
    p:isWatching() and "on" or "off"), 24, 62)
  if err and #err > 0 then
    g.setColor(0.45, 0.12, 0.1); g.rectangle("fill", 20, 84, 1060, 22 + 18 * math.min(#err, 2), 3, 3)
    g.setColor(1, 0.8, 0.75)
    g.print("reload refused, previous pack still playing:", 28, 88)
    for i = 1, math.min(#err, 2) do
      g.print(("%s: %s"):format(err[i].path ~= "" and err[i].path or "pack", err[i].message), 28, 88 + 18 * i)
    end
  elseif #issues > 0 then
    g.setColor(0.95, 0.8, 0.35)
    g.print(("warning: %s: %s"):format(issues[1].path, issues[1].message), 24, 88)
  end

  -- macros
  g.setColor(0.6, 0.8, 1); g.print("macros", 24, 124)
  local names = macroNames()
  for i, name in ipairs(names) do
    local sy = SLIDER_Y0 + (i - 1) * SLIDER_DY
    local lo, hi = p.macros:getRange(name)
    local v, t = p.macros:get(name), p.macros:getTarget(name)
    g.setColor(i == selected and 1 or 0.8, i == selected and 0.95 or 0.8, 0.8)
    g.print(name .. (i == selected and " <" or ""), 24, sy - 6)
    g.setColor(0.25, 0.26, 0.3); g.rectangle("fill", SLIDER_X, sy, SLIDER_W, 10, 3, 3)
    g.setColor(0.4, 0.65, 0.95); g.rectangle("fill", SLIDER_X, sy, SLIDER_W * (v - lo) / (hi - lo), 10, 3, 3)
    local tx = SLIDER_X + SLIDER_W * (t - lo) / (hi - lo)
    g.setColor(1, 1, 1); g.rectangle("fill", tx - 2, sy - 5, 4, 20)
    g.setColor(0.75, 0.75, 0.78)
    g.print(("%.2f   %s"):format(v, readout(name)), SLIDER_X + SLIDER_W + 14, sy - 6)
  end

  -- cues
  g.setColor(0.6, 0.8, 1); g.print("cues", 24, 356)
  local known = {}
  for _, c in ipairs(p.cues:getCueNames()) do known[c] = true end
  for i, cue in ipairs(CUE_KEYS) do
    local cy = CUE_Y0 + (i - 1) * CUE_DY
    local active = known[cue] and p.cues:isActive(cue)
    g.setColor(active and 0.3 or 0.2, active and 0.5 or 0.22, active and 0.35 or 0.28)
    g.rectangle("fill", CUE_X, cy, CUE_W, CUE_H, 4, 4)
    g.setColor(0.9, 0.9, 0.9)
    g.print(i .. "  " .. cue .. (known[cue] and "" or " (missing)"), CUE_X + 8, cy + 7)
  end

  -- buses
  g.setColor(0.6, 0.8, 1); g.print("buses   (level, duck, carve)", BUS_X, 124)
  local st = p.buses:getState()
  for i, bus in ipairs(p.buses:getBusNames()) do
    local s = st[bus]
    local by = BUS_Y0 + (i - 1) * BUS_DY
    g.setColor(s.silenced and 0.5 or 0.88, s.silenced and 0.5 or 0.88, s.silenced and 0.52 or 0.85)
    g.print(bus, BUS_X, by)
    local lx = BUS_X + 80
    g.setColor(0.22, 0.23, 0.27); g.rectangle("fill", lx, by + 3, 150, 10)
    local lvl = math.max(0, math.min(1, ((s.levelDb or -60) + 60) / 60))
    g.setColor(0.4, 0.85, 0.5); g.rectangle("fill", lx, by + 3, 150 * lvl, 10)
    g.setColor(0.22, 0.23, 0.27); g.rectangle("fill", lx + 160, by + 3, 60, 10)
    g.setColor(0.95, 0.6, 0.25); g.rectangle("fill", lx + 160, by + 3, 60 * math.min(1, -(s.duckDb or 0) / 24), 10)
    g.setColor(0.7, 0.7, 0.72)
    local carve = ""
    for _, c in ipairs(s.carve) do carve = carve .. ("  %s.%s %.1f dB"):format(c.module, c.ctl, c.duckDb) end
    g.print(("%5.1f dB  duck %5.1f%s"):format(s.levelDb or -99, s.duckDb or 0, carve), lx, by + 16)
    g.setColor(s.mute and 0.8 or 0.25, s.mute and 0.25 or 0.25, 0.25); g.rectangle("fill", BUS_X + 380, by, 26, 22, 3, 3)
    g.setColor(1, 1, 1); g.print("M", BUS_X + 388, by + 3)
    g.setColor(s.solo and 0.85 or 0.25, s.solo and 0.7 or 0.25, 0.2); g.rectangle("fill", BUS_X + 410, by, 26, 22, 3, 3)
    g.setColor(1, 1, 1); g.print("S", BUS_X + 418, by + 3)
  end

  g.setColor(0.6, 0.8, 1); g.print("event log", 24, 570)
  for i, line in ipairs(log) do
    g.setColor(0.85, 0.85, 0.85, 1 - (i - 1) * 0.09)
    g.print(line, 24, 570 + i * 16)
  end
  g.setColor(0.6, 0.8, 1); g.print("F3: debug overlay", 560, 570)
  for i, line in ipairs(log) do end
  g.setColor(1, 1, 1)
  if ov then ov:draw() end
  sunvox.drawCredit(860, 700)
end

function love.quit()
  if out then out:close() end
  if clock then pcall(clock.stop, clock) end
  if sunvox.isInitialized() then sunvox.deinit() end
end

-- for the headless smoke test
function love.getPackBench()
  return { pack = p, proj = proj, clock = clock, output = out, overlay = ov, path = PACK_PATH, issues = issues,
    log = log, sliders = { x = SLIDER_X, w = SLIDER_W, y0 = SLIDER_Y0, dy = SLIDER_DY },
    cueButtons = { x = CUE_X, y0 = CUE_Y0, w = CUE_W, h = CUE_H, dy = CUE_DY, names = CUE_KEYS },
    busButtons = { x = BUS_X, y0 = BUS_Y0, dy = BUS_DY } }
end

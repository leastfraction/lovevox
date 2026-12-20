-- examples/data_pack/main.lua : D4 data packs. Everything audible comes from pack.lua next to this file.
-- Edit pack.lua in a text editor and save: the example notices, validates, and reloads it live. A typo or a
-- bad value is shown with its path, and the previous pack keeps playing.
--   1 / 2 / 3    fire the cues footstep, chime, radio_burst
--   Up / Down    brightness macro (MusicFilt cutoff + Bell FM brightness; value kept across reloads)
--   R            reload now        W    toggle auto-watch (on by default)
--   M            start / stop the music chords
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
-- Run from the repo root: love examples/data_pack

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

local proj, clock, p
local offline, status
local log = {}
local issues = {}
local reloads = 0
local musicOn = true
local sampleAcc = 0
local PACK_PATH

local function addLog(line)
  table.insert(log, 1, line)
  log[11] = nil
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
  for _, c in ipairs({ "pack.lua", "examples/data_pack/pack.lua" }) do
    if love.filesystem.getInfo(c, "file") then return c end
  end
  local base = love.filesystem.getSourceBaseDirectory() or ""
  local abs = base .. "/examples/data_pack/pack.lua"
  local f = io.open(abs, "rb")
  if f then f:close(); return abs end
  return "pack.lua"
end

local function showIssues(list)
  issues = list or {}
end

local function safeMacro(fn, name)
  if not (p and p.macros) then return nil end
  local ok, v = pcall(fn, p.macros, name)
  return ok and v or nil
end

local chords = { { "C3", "E3", "G3" }, { "A2", "C3", "E3" }, { "F2", "A2", "C3" }, { "G2", "B2", "D3" } }

function love.load(args)
  if love.keyboard and love.keyboard.setKeyRepeat then love.keyboard.setKeyRepeat(true) end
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

  PACK_PATH = findPack()
  proj = assert(sunvox.new())
  clock = assert(clockMod.new(proj, { bpm = 90, beatsPerBar = 4, lookahead = 0.1 }))
  p, issues = packMod.load(PACK_PATH, { proj = proj, clock = clock })
  if not p then
    status = "pack.lua did not load"
    addLog("pack.lua did not load")
    return
  end
  p:watch(0.4)
  p:onReload(function(_, warnings)
    reloads = reloads + 1
    showIssues(warnings)
    addLog("reloaded (#" .. reloads .. ")" .. (#warnings > 0 and (" with " .. #warnings .. " warning(s)") or ""))
  end)
  p:onError(function(errs)
    showIssues(errs)
    addLog("reload refused: " .. #errs .. " problem(s); previous pack kept")
  end)
  local bar = 0
  clock:everyAhead("bar", function(_, _, beat)
    if not musicOn then return end
    local ch = chords[bar % 4 + 1]
    bar = bar + 1
    for _, n in ipairs(ch) do clock:at(beat, { module = "Chord", note = n, vel = 0.35, durationBeats = 3.8 }) end
  end)
  clock:start()
  addLog("loaded " .. PACK_PATH)
  status = status or (offline and "offline" or "real-time")
end

function love.update(dt)
  if not proj then return end
  dt = math.min(dt, 0.1)
  clock:update(dt)
  sunvox.update(dt)
  if p then
    local okm, errm = p.macros:update(dt)
    if not okm then addLog("macros error: " .. tostring(errm)) end
    local okc, errc = p.cues:update(dt)
    if not okc then addLog("cues error: " .. tostring(errc)) end
    local okb, errb = p.buses:update(dt)
    if not okb then addLog("buses error: " .. tostring(errb)) end
    p:update(dt)
  end
  if offline then
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 44100)
    local n = math.floor(sampleAcc)
    sampleAcc = sampleAcc - n
    n = math.min(n, 44100 * 10)
    if n > 0 then sunvox.render(n) end
  end
end

local CUES = { ["1"] = "footstep", ["2"] = "chime", ["3"] = "radio_burst" }

function love.keypressed(key, _, repeatKey)
  if not p then return end
  if repeatKey and key ~= "up" and key ~= "down" then return end
  if CUES[key] then
    local name = CUES[key]
    local ok, h = pcall(p.cues.fire, p.cues, name)
    if ok and h then addLog("fire " .. name) else addLog("could not fire " .. name) end
  elseif key == "up" or key == "down" then
    local v = safeMacro(p.macros.getTarget, "brightness")
    if v then
      local nextV = math.floor((v + (key == "up" and 0.1 or -0.1)) * 100 + 0.5) / 100
      local applied = p.macros:set("brightness", nextV)
      addLog(("brightness -> %.2f"):format(applied))
    end
  elseif key == "r" then
    local ok = p:reload()
    if ok then addLog("R: reload ok") end
  elseif key == "w" then
    if p:isWatching() then p:unwatch(); addLog("auto-watch off") else p:watch(0.4); addLog("auto-watch on") end
  elseif key == "m" then
    musicOn = not musicOn
    addLog(musicOn and "music on" or "music off")
  end
end

function love.draw()
  local g = love.graphics
  g.clear(0.93, 0.91, 0.86)
  g.setColor(0.1, 0.09, 0.08)
  g.print("lovevox  -  data pack  (" .. tostring(status) .. ")", 24, 18)
  g.print("1 footstep   2 chime   3 radio burst   Up/Down brightness   R reload   W auto-watch   M music", 24, 40)
  if not p then
    g.setColor(0.7, 0.15, 0.1)
    g.print("pack.lua did not load:", 24, 80)
    local y = 104
    for _, i in ipairs(issues) do
      g.print(("%s %s: %s"):format(i.severity, i.path ~= "" and i.path or "pack", i.message), 24, y)
      y = y + 20
    end
    return
  end
  local meta = p:getMeta()
  g.print(("pack: %s   version %s   file %s"):format(tostring(meta.name), tostring(p:getData().version), tostring(PACK_PATH)), 24, 76)
  g.print(("reloads: %d   auto-watch: %s"):format(reloads, p:isWatching() and "on" or "off"), 24, 96)
  local b = safeMacro(p.macros.get, "brightness")
  local okf, freq = pcall(proj.getCtl, proj, "MusicFilt", "Freq", 0)
  local hzText = okf and ("   MusicFilt %d Hz"):format(freq) or ""
  g.print(("brightness: %s%s"):format(b and ("%.2f"):format(b) or "-", hzText), 24, 120)
  if b then
    g.setColor(0.75, 0.72, 0.66); g.rectangle("fill", 320, 122, 220, 14)
    g.setColor(0.2, 0.45, 0.7); g.rectangle("fill", 320, 122, 220 * math.max(0, math.min(1, b)), 14)
  end

  g.setColor(0.1, 0.09, 0.08)
  g.print("buses", 24, 160)
  local y = 182
  for _, name in ipairs(p.buses:getBusNames()) do
    local s = p.buses:getState()[name]
    g.print(("%-7s gain %5.1f dB   duck %5.1f dB   out %6.1f dB%s"):format(name, s.gain, s.duckDb, s.levelDb or 0,
      s.mute and "  muted" or ""), 24, y)
    y = y + 20
  end

  g.print("issues", 24, 290)
  y = 312
  if #issues == 0 then
    g.setColor(0.2, 0.5, 0.25); g.print("none", 24, y)
  end
  for _, i in ipairs(issues) do
    if i.severity == "warn" then g.setColor(0.7, 0.5, 0.05) else g.setColor(0.7, 0.15, 0.1) end
    g.print(("%s  %s: %s"):format(i.severity, i.path ~= "" and i.path or "pack", i.message), 24, y)
    y = y + 20
    if y > 560 then break end
  end

  g.setColor(0.1, 0.09, 0.08)
  g.print("event log", 560, 160)
  for i, line in ipairs(log) do
    g.setColor(0.1, 0.09, 0.08, 1 - (i - 1) * 0.08)
    g.print(line, 560, 160 + i * 19)
  end
  g.setColor(1, 1, 1)
  sunvox.drawCredit(560, 570)
end

function love.quit()
  if clock then pcall(clock.stop, clock) end
  sunvox.deinit()
end

-- for the headless smoke test
function love.getDataPack()
  return { pack = p, proj = proj, clock = clock, path = PACK_PATH, issues = issues, reloads = reloads, log = log }
end

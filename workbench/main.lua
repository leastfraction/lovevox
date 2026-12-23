-- workbench/main.lua : the lovevox workbench, v2.0 W1 + W2 (shell, palette and audition).
-- A standalone LÖVE app for auditioning a data pack: browse its source, elements, cues and snapshots,
-- audition elements and notes, fire cues, move macros live, and watch the scope, spectrum and event log.
-- This PR does not edit or save the pack; Save is shown but waits for W5.
--
-- Run from the repo root:  love workbench [pack.lua|pack.json] [--offline]
-- Open another pack by dropping the file on the window. Add --smoke=N to run N frames and quit.
-- Keys: Space play/stop, R reload, F3 debug overlay, Esc clears the search.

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
local snapshotMod = requireLib("sunvox.snapshot")
local W = requireLib("workbench.widgets")
W.noteName = sunvox.noteName
local model = requireLib("workbench.model")
model.noteNumber = sunvox.noteNumber

local g = love.graphics
local T = W.theme

-- state ---------------------------------------------------------------------------------------------------
local proj, clock, pack, out, ov
local offline, status = false, ""
local packPath, packIsSample = nil, false
local data = {}
local issues, lastError = {}, nil
local log = {}
local cueLogSeen = 0

local tab = "elements"
local search = ""
local selection = nil          -- { kind = , name = }
local scroll = { sources = 0, elements = 0, cues = 0, scenes = 0 }
local rows = {}

local audition = model.newAudition()
local rapidTimer = 0
local heldKey = nil
local padNote = 60

local input = { mx = 0, my = 0, down = false, pressed = false, released = false, wheel = 0, typed = "", keys = {} }
local smokeFrames = nil
local frames = 0

local scopeBuf, scopeN = nil, 0
local spectrum, spectrumAge = {}, 0
local SCOPE_SAMPLES = 1024

local AUDITION_CUE = "__workbench_audition"

local function addLog(line, kind)
  table.insert(log, 1, { t = love.timer.getTime(), line = line, kind = kind or "info" })
  log[200] = nil
end

-- files ---------------------------------------------------------------------------------------------------
local function libPath()
  local plat = sunvox.platform()
  if not plat then return nil end
  local rel = "libs/" .. plat.rel
  local base = love.filesystem.getSourceBaseDirectory() or ""
  for _, pth in ipairs({ base .. "/" .. rel, base .. "/../" .. rel, rel }) do
    local f = io.open(pth, "rb")
    if f then f:close(); return pth end
  end
end

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close(); return true end
  return love.filesystem.getInfo(path, "file") ~= nil
end

local function samplePack()
  local base = love.filesystem.getSourceBaseDirectory() or ""
  for _, c in ipairs({ "sample_pack.lua", "workbench/sample_pack.lua", base .. "/sample_pack.lua",
      base .. "/workbench/sample_pack.lua" }) do
    if exists(c) then return c end
  end
  return "workbench/sample_pack.lua"
end

local function dirOf(path)
  return path:match("^(.*[/\\])") or ""
end

local function baseName(path)
  return path:match("([^/\\]+)$") or path
end

-- audio ---------------------------------------------------------------------------------------------------
local function checkStep(tag, ok, err)
  if ok == nil and err ~= nil then addLog(tag .. ": " .. tostring(err), "warn") end
end

local function stepAudio(dt)
  if clock then checkStep("clock", clock:update(dt)) end
  if pack then
    if pack.cues then checkStep("cues", pack.cues:update(dt)) end
    if pack.macros then checkStep("macros", pack.macros:update(dt)) end
    if pack.buses then checkStep("buses", pack.buses:update(dt)) end
  end
  checkStep("sunvox", sunvox.update(dt))
end

local blockHooked = false
local sampleAcc = 0

local function closeCurrent()
  if clock then pcall(clock.stop, clock); clock = nil end
  if proj and not proj:isClosed() then pcall(proj.close, proj) end
  proj, pack = nil, nil
  if ov then ov = nil end
end

local function readPackData(path)
  local d, errs = packMod.loadFile(path)
  return d, errs
end

local function resolveProject(path, name)
  if name:match("^[/\\]") or name:match("^%a:[/\\]") then return name end
  local rel = dirOf(path) .. name
  if exists(rel) then return rel end
  if exists(name) then return name end
  return rel
end

-- Load a pack file. On failure the previous pack keeps playing.
local function openPack(path, isSample)
  local d, errs = readPackData(path)
  if not d then
    lastError = errs or {}
    addLog("could not open " .. baseName(path) .. ": " .. #lastError .. " problem(s); previous pack kept", "bad")
    return false
  end
  local newProj, perr
  if d.project then
    newProj, perr = sunvox.load(resolveProject(path, d.project))
  else
    newProj, perr = sunvox.new()
  end
  if not newProj then
    lastError = { { severity = "error", path = "project", message = tostring(perr) } }
    addLog("could not open the project of " .. baseName(path) .. "; previous pack kept", "bad")
    return false
  end
  local newClock = assert(clockMod.new(newProj, { bpm = 120, beatsPerBar = 4, lookahead = 0.1 }))
  local loaded, lerrs = packMod.load(path, { proj = newProj, clock = newClock })
  if not loaded then
    lastError = lerrs or {}
    pcall(clock.stop, newClock)
    pcall(newProj.close, newProj)
    addLog("could not open " .. baseName(path) .. ": " .. #lastError .. " problem(s); previous pack kept", "bad")
    return false
  end

  closeCurrent()
  proj, clock, pack = newProj, newClock, loaded
  data = pack:getData()
  issues, lastError = lerrs or {}, nil
  packPath, packIsSample = path, isSample and true or false
  pack.cues:enableLog(64)
  cueLogSeen = 0
  if not packIsSample then pack:watch(0.4) end
  pack:onReload(function()
    data = pack:getData()
    issues = pack:getIssues() or {}
    lastError = nil
    addLog("reloaded " .. baseName(path) .. " (#" .. pack:getReloadCount() .. ")", "good")
  end)
  pack:onError(function(e)
    lastError = e or {}
    addLog("reload refused: " .. #lastError .. " problem(s); previous pack kept", "bad")
  end)
  if out and not blockHooked then
    out:onBlock(function(dt) stepAudio(dt) end)
    blockHooked = true
  end
  ov = overlayMod.new{ proj = proj, clock = clock, output = out, buses = pack.buses, macros = pack.macros,
    cues = pack.cues, pack = pack, toggleKey = "f3", title = "workbench" }
  selection = nil
  local els = model.sortedKeys(data.elements)
  if els[1] then selection = { kind = "element", name = els[1] }; tab = "elements"; audition = model.newAudition(data.elements[els[1]])
  elseif data.project or data.graph then selection = { kind = "source", name = data.project or "graph" }; tab = "sources" end
  love.window.setTitle("lovevox Workbench - " .. baseName(path))
  addLog("opened " .. baseName(path), "good")
  return true
end

function love.load(args)
  love.keyboard.setKeyRepeat(true)
  local path
  for _, a in ipairs(args or {}) do
    if a == "--offline" then offline = true
    elseif a:match("^%-%-smoke=(%d+)$") then smokeFrames = tonumber(a:match("^%-%-smoke=(%d+)$"))
    elseif not a:match("^%-") then path = a end
  end
  g.setDefaultFilter("linear", "linear")
  if not sunvox.isInitialized() then
    local ok, err = sunvox.init{ offline = true, freq = 48000, libpath = libPath() }
    if not ok then status = tostring(err); addLog("SunVox did not start: " .. status, "bad"); return end
  end
  if not offline then
    local o, err = outputMod.new{ sampleRate = 48000, block = 480, buffers = 7, limiter = true }
    if o then out = o else
      offline = true
      addLog("no LÖVE output (" .. tostring(err):sub(1, 60) .. "); rendering offline", "warn")
    end
  end
  status = offline and "offline" or "LÖVE output"
  if path then openPack(path, false)
  else openPack(samplePack(), true) end
end

function love.filedropped(file)
  local name = file:getFilename()
  if not (name:lower():match("%.lua$") or name:lower():match("%.json$")) then
    addLog("drop a pack file (.lua or .json): " .. baseName(name), "warn")
    return
  end
  openPack(name, false)
end

-- audition ------------------------------------------------------------------------------------------------
local function elementDef(name)
  return data.elements and data.elements[name] or nil
end

local function elementModule(def)
  if type(def) ~= "table" then return nil end
  if def.module then return def.module end
  if type(def.variants) == "table" and def.variants[1] then return def.variants[1].module end
  return nil
end

-- Pack data writes a scale as { root =, kind = }; the cue engine wants the scale object the pack builds from it.
local musicMod = requireLib("sunvox.music")
local function resolveScales(def)
  local function one(s)
    if type(s) == "table" and type(s.getNote) ~= "function" and s.root ~= nil then
      local ok, sc = pcall(musicMod.newScale, s.root, s.kind)
      if ok then return sc end
    end
    return s
  end
  def.scale = one(def.scale)
  if type(def.variants) == "table" then
    local vs = {}
    for i, v in ipairs(def.variants) do
      local vc = {}
      for k, x in pairs(v) do vc[k] = x end
      vc.scale = one(vc.scale)
      vs[i] = vc
    end
    def.variants = vs
  end
end

-- Play an element through the cue engine, so its voices, bus and variants behave as in the game.
-- Audition-only overrides: note, velocity, duration, pitch bend, and jitter off unless Test jitter is on.
local function auditionElement(name, opts)
  opts = opts or {}
  if not pack or not pack.cues then return end
  local def = elementDef(name)
  if not def then addLog("no element " .. tostring(name), "warn"); return end
  local cues = pack.cues
  local copy = {}
  for k, v in pairs(def) do copy[k] = v end
  copy.chance, copy.cooldown = nil, nil
  resolveScales(copy)
  if not audition.testJitter then
    copy.jitter = nil
    if type(copy.variants) == "table" then
      local vs = {}
      for i, v in ipairs(copy.variants) do
        local vc = {}
        for k, x in pairs(v) do vc[k] = x end
        vc.jitter = nil
        vs[i] = vc
      end
      copy.variants = vs
    end
  end
  local ok, err = pcall(cues.defineElement, cues, AUDITION_CUE, copy)
  if not ok then addLog("audition: " .. tostring(err), "bad"); return end
  pcall(cues.defineCue, cues, AUDITION_CUE, { { element = AUDITION_CUE } })
  local params = { vel = audition.vel, duration = audition.duration }
  if opts.note then
    local n = opts.note + audition.bend
    if math.abs(n - math.floor(n + 0.5)) < 1e-6 then params.note = math.floor(n + 0.5)
    else params.freq = sunvox.noteToFreq(math.floor(n)) * 2 ^ ((n - math.floor(n)) / 12) end
  elseif audition.bend ~= 0 then
    params.freq = nil
    -- bend the element's own pitch
    local base
    if type(def.note) == "number" then base = def.note
    elseif type(def.note) == "string" then base = sunvox.noteNumber(def.note) end
    if base then
      local n = base + audition.bend
      local fl = math.floor(n)
      if math.abs(n - fl) < 1e-6 then params.note = fl
      else params.freq = sunvox.noteToFreq(fl) * 2 ^ ((n - fl) / 12) end
    elseif type(def.freq) == "number" then
      params.freq = def.freq * 2 ^ (audition.bend / 12)
    end
  end
  local fired, ferr = pcall(cues.fire, cues, AUDITION_CUE, params)
  if not fired then addLog("audition: " .. tostring(ferr), "bad")
  else addLog("audition " .. name .. (opts.note and (" " .. sunvox.noteName(opts.note)) or ""), "audition") end
end

local function auditionPad(note)
  if not proj then return end
  if selection and selection.kind == "element" then
    auditionElement(selection.name, { note = note })
    return
  end
  local module
  if selection and selection.kind == "source" and selection.module then module = selection.module end
  if not module then
    for _, m in ipairs(proj:getModules()) do if m.generator then module = m.name; break end end
  end
  if not module then addLog("no generator to play", "warn"); return end
  local n = note + audition.bend
  local ok, err
  if math.abs(n - math.floor(n + 0.5)) < 1e-6 then
    ok, err = proj:note(module, math.floor(n + 0.5), audition.vel, nil, audition.duration)
  else
    local fl = math.floor(n)
    ok, err = proj:noteFreq(module, sunvox.noteToFreq(fl) * 2 ^ ((n - fl) / 12), audition.vel, nil, audition.duration)
  end
  if not ok then addLog("note: " .. tostring(err), "bad")
  else addLog(("note %s on %s"):format(sunvox.noteName(note), module), "audition") end
end

local function fireCue(name)
  if not pack or not pack.cues then return end
  local ok, h, reason = pcall(pack.cues.fire, pack.cues, name)
  if not ok then addLog("could not fire " .. name .. ": " .. tostring(h), "bad")
  elseif h then addLog("fire " .. name .. (h:isWaiting() and " (waiting)" or ""), "cue")
  else addLog(name .. " skipped (" .. tostring(reason) .. ")", "warn") end
end

local function recallScene(name)
  local snaps = pack and pack:getSnapshots() or {}
  local s = snaps[name]
  if not s or not proj then addLog("no snapshot " .. tostring(name), "warn"); return end
  local ok, err = snapshotMod.restore(proj, s, { seconds = 0.5 })
  if ok then addLog("scene " .. name .. " recalled", "good") else addLog("scene " .. name .. ": " .. tostring(err), "bad") end
end

-- update --------------------------------------------------------------------------------------------------
local function pullCueLog()
  if not pack or not pack.cues then return end
  local lg = pack.cues:getLog()
  local maxSeq = cueLogSeen
  for _, e in ipairs(lg) do
    if (e.seq or 0) > cueLogSeen then
      if e.element ~= AUDITION_CUE and e.cue ~= AUDITION_CUE then
        local what = e.kind or "event"
        local who = e.cue or e.element or e.event or ""
        addLog(what .. " " .. tostring(who) .. (e.reason and (" (" .. tostring(e.reason) .. ")") or ""), what)
      end
      if (e.seq or 0) > maxSeq then maxSeq = e.seq end
    end
  end
  cueLogSeen = maxSeq
end

function love.update(dt)
  dt = math.min(dt, 0.1)
  frames = frames + 1
  if smokeFrames and frames > smokeFrames then love.event.quit(0); return end
  if ov then ov:update(dt) end
  if not proj then return end
  if pack then pack:update(dt) end
  if out then
    local n, err = out:update()
    if not n then addLog("output: " .. tostring(err), "bad") end
  else
    stepAudio(dt)
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 48000)
    local n = math.floor(sampleAcc)
    sampleAcc = sampleAcc - n
    n = math.min(n, 48000)
    if n > 0 then sunvox.render(n) end
  end
  pullCueLog()

  if audition.rapid and selection and selection.kind == "element" then
    rapidTimer = rapidTimer - dt
    if rapidTimer <= 0 then
      auditionElement(selection.name)
      rapidTimer = rapidTimer + 1 / audition.rapidRate
    end
  else
    rapidTimer = 0
  end

  spectrumAge = spectrumAge + dt
  if spectrumAge > 0.05 then
    spectrumAge = 0
    local ok, buf, n = pcall(proj.scope, proj, 0, SCOPE_SAMPLES, 0)
    if ok and buf then scopeBuf, scopeN = buf, n else scopeBuf, scopeN = nil, 0 end
    spectrum = model.spectrum(scopeBuf, scopeN, 40, sunvox.getSampleRate() or 48000)
  end
end

-- input ---------------------------------------------------------------------------------------------------
function love.mousepressed(x, y, button)
  if button == 1 then input.pressed = true end
end
function love.mousereleased(x, y, button)
  if button == 1 then input.released = true end
end
function love.wheelmoved(_, dy) input.wheel = input.wheel + dy end
function love.textinput(t)
  if not (love.keyboard.isDown("lctrl") or love.keyboard.isDown("rctrl")) then input.typed = input.typed .. t end
end

local function transport(what)
  if not proj then return end
  if what == "play" then
    if proj:isPlaying() then proj:stop(); addLog("stop") else proj:play(); addLog("play") end
  elseif what == "beginning" then proj:playFromBeginning(); addLog("play from beginning")
  elseif what == "stop" then proj:stop(); addLog("stop")
  elseif what == "rewind" then proj:rewind(); addLog("rewind") end
end

function love.keypressed(key)
  if ov and key == "f3" and ov:keypressed(key) then return end
  if W.focus() then
    if key == "backspace" then input.keys.backspace = true end
    if key == "escape" then input.keys.escape = true end
    return
  end
  if key == "space" then transport("play")
  elseif key == "r" and packPath then
    if pack then
      local ok = pack:reload()
      if ok then addLog("R: reload ok", "good") end
    else
      openPack(packPath, packIsSample)
    end
  elseif key == "escape" then search = "" end
end

-- layout --------------------------------------------------------------------------------------------------
local L = {}
local function layout()
  local w, h = g.getDimensions()
  L.w, L.h = w, h
  L.top = 40
  L.bottomH = math.floor(h * 0.27)
  L.leftW = math.floor(w * 0.19)
  L.rightW = math.floor(w * 0.21)
  L.bodyY = L.top + 6
  L.bodyH = h - L.top - L.bottomH - 12
  L.bottomY = h - L.bottomH
  L.centerX = L.leftW + 6
  L.centerW = w - L.leftW - L.rightW - 18
  L.rightX = w - L.rightW - 6
end

-- top bar
local function drawTop()
  W.rect(0, 0, L.w, L.top, { 0.06, 0.062, 0.068 })
  W.rect(0, L.top - 1, L.w, 1, T.line)
  W.text("lovevox", 12, 11, T.accent, 16)
  W.text("WORKBENCH", 74, 13, T.text, 14)
  local x = 180
  W.text(packPath and baseName(packPath) or "no pack", x, 12, T.dim, 14, 170)
  x = x + 180
  if W.button("reload", x, 7, 70, 26, "Reload") and packPath then
    if pack then pack:reload() else openPack(packPath, packIsSample) end
  end
  x = x + 76
  W.button("save", x, 7, 60, 26, "Save", { disabled = true })
  x = x + 76
  W.text("drop a pack here", x, 12, T.dim, 13)

  -- transport, centred
  local tx = math.floor(L.w * 0.56)
  if W.button("t_begin", tx, 7, 34, 26, "|<") then transport("beginning") end
  local playing = proj and proj:isPlaying()
  if W.button("t_play", tx + 38, 7, 40, 26, playing and "||" or ">", { active = playing }) then transport("play") end
  if W.button("t_stop", tx + 82, 7, 34, 26, "[]") then transport("stop") end
  if W.button("t_rew", tx + 120, 7, 40, 26, "<<") then transport("rewind") end
  local bpm = proj and proj:bpm() or 0
  local line = proj and proj:currentLine() or 0
  W.text(("BPM %d"):format(bpm or 0), tx + 170, 12, T.text, 14)
  W.text(("line %04d"):format(line or 0), tx + 236, 12, T.text, 14)

  -- meters at the right
  local mx = L.w - 190
  W.text(status, mx - 110, 12, T.dim, 13, 104, "right")
  local lvl = 0
  if proj then
    local ok, a = pcall(proj.signalLevel, proj, 0)
    local ok2, b = pcall(proj.signalLevel, proj, 1)
    lvl = math.max(ok and a or 0, ok2 and b or 0)
  end
  W.text("OUT", mx, 13, T.dim, 12)
  W.rect(mx + 30, 16, 60, 8, T.line, 2)
  W.rect(mx + 30, 16, 60 * math.min(1, lvl), 8, lvl > 0.9 and T.bad or T.good, 2)
  local cpu = nil
  if out then
    local cur = out:getRenderCost()
    local budget = out:getBlockSize() / out:getSampleRate() * 1000
    if cur and budget > 0 then cpu = cur / budget * 100 end
  end
  W.text(cpu and ("CPU %d%%"):format(cpu) or "CPU --", mx + 100, 12, T.dim, 13)
end

-- left browser
local browserRects = {}
local function drawBrowser()
  local x, y, w, h = 6, L.bodyY, L.leftW, L.bodyH
  W.panel(x, y, w, h, "BROWSER")
  local tabs = {}
  for _, id in ipairs(model.TABS) do tabs[#tabs + 1] = { id = id, label = model.TAB_LABELS[id] } end
  local picked = W.tabs(x + 4, y + 24, w - 8, 24, { tabs[1], tabs[2] }, tab)
  local picked2 = W.tabs(x + 4, y + 48, w - 8, 24, { tabs[3], tabs[4] }, tab)
  picked = picked or picked2
  if picked then tab = picked end
  local s = W.textfield("search", x + 8, y + 78, w - 16, 24, search, "Search")
  if s ~= search then search = s end
  local info = nil
  if pack then
    local nmods, npats = 0, 0
    if proj then
      nmods = #proj:getModules()
      npats = proj:patternCount()
    end
    info = { project = data.project, graph = data.graph ~= nil, modules = nmods, patterns = npats }
  end
  rows = model.browser(data, info, tab, search)
  local selIndex
  for i, r in ipairs(rows) do
    if selection and selection.kind == r.kind and selection.name == r.name then selIndex = i end
  end
  local ly = y + 110
  local clicked, sc = W.list("browser", x + 4, ly, w - 8, h - 96, rows, selIndex, scroll[tab], 28)
  scroll[tab] = sc
  browserRects = { x = x + 4, y = ly, w = w - 8, rowH = 28, scroll = sc }
  if clicked then
    local r = rows[clicked]
    selection = { kind = r.kind, name = r.name }
    if r.kind == "element" then audition = model.newAudition(r.def) end
  end
end

-- inspector -----------------------------------------------------------------------------------------------
local function sliderRow(id, label, x, y, w, value, lo, hi, fmt)
  W.text(label, x, y, T.dim, 13)
  local sx = x + 2
  local sy = y + 24
  local sw = w - 64
  local t = (value - lo) / (hi - lo)
  local nv, changed = W.slider(id, sx, sy, sw, 14, t)
  local v = lo + nv * (hi - lo)
  W.text(fmt(v), sx + sw + 10, y + 18, T.text, 13, 54)
  return v, changed
end

local moduleKnobs = {}

local function drawElementInspector(x, y, w, h)
  local name = selection.name
  local def = elementDef(name) or {}
  W.text(name, x + 14, y + 10, T.text, 22)
  W.text("element  -  " .. tostring(elementModule(def) or "no module"), x + 16, y + 40, T.dim, 13)
  if W.button("audition", x + w - 170, y + 12, 154, 40, ">  AUDITION", { active = true, size = 16 }) then
    auditionElement(name)
  end

  local ry = y + 70
  W.rect(x + 10, ry, w - 20, 86, T.panelAlt, 4)
  local cw = (w - 60) / 4
  local v, ch = sliderRow("a_note", "Note", x + 20, ry + 8, cw, audition.note, 0, 127, function(n) return sunvox.noteName(n) end)
  if ch then model.setAudition(audition, "note", v) end
  v, ch = sliderRow("a_vel", "Velocity", x + 20 + cw + 10, ry + 8, cw, audition.vel, 0, 1, function(n) return ("%.2f"):format(n) end)
  if ch then model.setAudition(audition, "vel", v) end
  v, ch = sliderRow("a_dur", "Duration", x + 20 + 2 * (cw + 10), ry + 8, cw, audition.duration, 0.02, 8, function(n) return ("%.2f s"):format(n) end)
  if ch then model.setAudition(audition, "duration", v) end
  v, ch = sliderRow("a_bend", "Bend", x + 20 + 3 * (cw + 10), ry + 8, cw, audition.bend, -12, 12, function(n) return ("%+.1f st"):format(n) end)
  if ch then model.setAudition(audition, "bend", v) end
  local pitch = def.note or def.freq or (def.degree and ("degree " .. tostring(def.degree))) or "default"
  W.text("pitch in pack: " .. tostring(pitch), x + 20, ry + 60, T.dim, 13)

  ry = ry + 96
  W.rect(x + 10, ry, w - 20, 118, T.panelAlt, 4)
  W.text("VARIATION", x + 20, ry + 8, T.dim, 12)
  local j = type(def.jitter) == "table" and def.jitter or {}
  local col = (w - 60) / 3
  local function stat(label, value, cx, cy)
    W.text(label, cx, cy, T.dim, 13, col * 0.55)
    W.text(value, cx + col * 0.55, cy, T.text, 13)
  end
  stat("Jitter pitch", j.pitch and ("%.2f st"):format(j.pitch) or "off", x + 20, ry + 30)
  stat("Velocity", j.vel and ("%.2f"):format(j.vel) or "off", x + 20 + col, ry + 30)
  stat("Timing", j.pan and ("pan %.2f"):format(j.pan) or "-", x + 20 + 2 * col, ry + 30)
  stat("Chance", def.chance and ("%.2f"):format(def.chance) or "1", x + 20, ry + 54)
  stat("Cooldown", def.cooldown and ("%.2f s"):format(def.cooldown) or "none", x + 20 + col, ry + 54)
  stat("Voice limit", def.voices and tostring(def.voices) or "none", x + 20 + 2 * col, ry + 54)
  if W.button("rapid", x + 20, ry + 82, 120, 26, "Rapid-fire", { active = audition.rapid }) then
    audition.rapid = not audition.rapid
  end
  if W.button("testjitter", x + 150, ry + 82, 120, 26, "Test jitter", { active = audition.testJitter }) then
    audition.testJitter = not audition.testJitter
  end
  W.text("audition only; the pack is not changed", x + 282, ry + 87, T.dim, 13, w - 300)

  -- module knobs: the element's module controllers, shown in real units, read only in this PR
  ry = ry + 128
  local mh = y + h - ry - 10
  if mh > 60 then
    W.rect(x + 10, ry, w - 20, mh, T.panelAlt, 4)
    local mod = elementModule(def)
    local mtype = ""
    if mod and proj then local ok, t = pcall(proj.getModuleType, proj, mod); if ok then mtype = tostring(t) end end
    W.text("Module  " .. tostring(mod or "-") .. (mtype ~= "" and ("   " .. mtype) or ""), x + 20, ry + 8, T.dim, 13)
    if mod and proj then
      local ok, ctls = pcall(proj.getCtls, proj, mod)
      if ok and ctls then
        local n = math.min(#ctls, 6)
        local kw = (w - 40) / math.max(1, n)
        for i = 1, n do
          local c = ctls[i]
          local cx = x + 20 + kw * (i - 0.5)
          local cy = ry + 62
          local okr, real = pcall(proj.getCtl, proj, mod, c.index, 2)
          local okn, norm = pcall(proj.getCtl, proj, mod, c.index, 1)
          W.knob("ctl_" .. i, cx, cy, 20, okn and norm or 0)
          W.text(c.name, cx - kw / 2, ry + 88, T.dim, 12, kw, "center")
          W.text(okr and tostring(real) or "", cx - kw / 2, ry + 104, T.text, 13, kw, "center")
        end
      end
    end
    local used = {}
    for _, mname in ipairs(model.sortedKeys(data.macros)) do
      local m = data.macros[mname]
      for _, t in ipairs(m.targets or {}) do
        if t.module == mod then used[#used + 1] = mname; break end
      end
    end
    if #used > 0 and mh > 130 then W.text("used by macros  " .. table.concat(used, ", "), x + 20, ry + mh - 22, T.dim, 13) end
  end
end

local patternRects = {}
local function drawSourceInspector(x, y, w, h)
  local title = data.project or "graph"
  W.text(title, x + 14, y + 10, T.text, 22, w - 30)
  W.text(data.project and "source  -  SunVox song" or "source  -  code graph", x + 16, y + 40, T.dim, 13)
  if not proj then return end
  local mods = proj:getModules()
  W.text("MODULES", x + 16, y + 68, T.dim, 12)
  local my = y + 88
  local rowH = 24
  local half = math.floor(w / 2)
  local shown = 0
  for _, m in ipairs(mods) do
    if shown >= 14 then break end
    shown = shown + 1
    local sel = selection.module == m.name
    if W.button("mod_" .. m.name, x + 14, my, half - 24, rowH - 2, m.name .. "   " .. tostring(m.type), { align = "left", active = sel, size = 13 }) then
      selection.module = m.name
    end
    my = my + rowH
  end
  -- patterns on the right half
  local px = x + half
  W.text("PATTERNS", px, y + 68, T.dim, 12)
  local py = y + 88
  local count = proj:patternCount()
  patternRects = {}
  local any = false
  for p = 0, count - 1 do
    local okInfo, info = pcall(proj.patternInfo, proj, p)   -- empty slots raise
    if not okInfo then info = nil end
    if info and py < y + h - 26 then
      any = true
      W.text((info.name ~= "" and info.name or ("pattern " .. p)) .. ("   %d x %d"):format(info.tracks, info.lines), px, py + 3, T.text, 13, half - 70)
      if W.button("pat_" .. p, x + w - 64, py, 48, 22, info.muted and "muted" or "mute", { active = info.muted, size = 12 }) then
        proj:mutePattern(p, not info.muted)
        addLog(("pattern %d %s"):format(p, info.muted and "unmuted" or "muted"))
      end
      py = py + 26
    end
  end
  if not any then W.text("no patterns", px, py + 3, T.dim, 13) end
end

local function drawCueInspector(x, y, w, h)
  local name = selection.name
  local c = data.cues and data.cues[name]
  W.text(name, x + 14, y + 10, T.text, 22)
  W.text("cue", x + 16, y + 40, T.dim, 13)
  if W.button("firecue", x + w - 150, y + 12, 134, 40, ">  FIRE", { active = true, size = 16 }) then fireCue(name) end
  local steps = model.cueSteps(c)
  local sy = y + 76
  if type(c) == "table" and c.quant then W.text("quant: " .. tostring(c.quant), x + 16, sy, T.dim, 13); sy = sy + 22 end
  for i, s in ipairs(steps) do
    if sy > y + h - 24 then W.text("...", x + 16, sy, T.dim, 13); break end
    W.text(("%2d"):format(i), x + 16, sy, T.dim, 13)
    W.text(model.describeStep(s), x + 44, sy, T.text, 14, w - 60)
    sy = sy + 24
  end
end

local function drawSceneInspector(x, y, w, h)
  local name = selection.name
  W.text(name, x + 14, y + 10, T.text, 22)
  W.text("scene  -  controller snapshot", x + 16, y + 40, T.dim, 13)
  if W.button("recall", x + w - 170, y + 12, 154, 40, "RECALL", { active = true, size = 16 }) then recallScene(name) end
  local snaps = pack and pack:getSnapshots() or {}
  local s = snaps[name]
  local sy = y + 76
  if s and s.modules then
    for _, m in ipairs(model.sortedKeys(s.modules)) do
      if sy > y + h - 24 then break end
      W.text(m, x + 16, sy, T.text, 14, 160)
      W.text(#s.modules[m] .. " controllers", x + 180, sy, T.dim, 13)
      sy = sy + 22
    end
  end
  W.text("Editing and capturing scenes come in the next PR.", x + 16, y + h - 28, T.dim, 13)
end

local function drawInspector()
  local x, y, w, h = L.centerX, L.bodyY, L.centerW, L.bodyH
  W.panel(x, y, w, h, "INSPECTOR")
  if not pack then
    W.text("No pack is open.", x + 16, y + 40, T.bad, 16)
    local iy = y + 70
    for _, i in ipairs(lastError or issues) do
      W.text(("%s %s: %s"):format(i.severity or "", i.path or "", i.message or ""), x + 16, iy, T.warn, 13, w - 32)
      iy = iy + 20
    end
    return
  end
  if not selection then
    W.text("Pick something in the browser.", x + 16, y + 40, T.dim, 15)
    return
  end
  if selection.kind == "element" then drawElementInspector(x, y, w, h)
  elseif selection.kind == "source" then drawSourceInspector(x, y, w, h)
  elseif selection.kind == "cue" then drawCueInspector(x, y, w, h)
  elseif selection.kind == "scene" then drawSceneInspector(x, y, w, h) end
end

-- right: macros and scenes
local function drawRight()
  local x, y, w, h = L.rightX, L.bodyY, L.rightW, L.bodyH
  W.panel(x, y, w, h, "MACROS & SCENES")
  if not pack then return end
  local names = pack.macros and pack.macros:getNames() or {}
  local scenes = model.sortedKeys(pack:getSnapshots())
  local scenesH = 40 + #scenes * 30 + 10
  local rowH = 46
  for i, name in ipairs(names) do
    local ry = y + 30 + (i - 1) * rowH
    if ry + rowH > y + h - scenesH then break end
    local lo, hi = pack.macros:getRange(name)
    local target = pack.macros:getTarget(name)
    local cur = pack.macros:get(name)
    W.text(name, x + 12, ry, T.dim, 13, w - 80)
    W.text(("%.2f"):format(target), x + w - 64, ry, T.text, 13, 52, "right")
    local sx, sw, sy = x + 14, w - 28, ry + 26
    local id = "macro_" .. name
    local hov = W.hover(sx - 4, sy - 8, sw + 8, 20)
    local mx = W.mouse()
    if hov and input.pressed then W.setActive(id) end
    if W.activeId() == id and input.down then
      local t = W.clamp((mx - sx) / sw, 0, 1)
      pack.macros:set(name, lo + (hi - lo) * t)
      target = pack.macros:getTarget(name)
    end
    if input.released and W.activeId() == id then
      addLog(("%s -> %.2f"):format(name, pack.macros:getTarget(name)))
    end
    local tn = (hi > lo) and (target - lo) / (hi - lo) or 0
    local cn = (hi > lo) and (cur - lo) / (hi - lo) or 0
    W.rect(sx, sy - 2, sw, 5, { 0.05, 0.05, 0.06 }, 2)
    W.rect(sx, sy - 2, sw * cn, 5, T.accentDim, 2)
    local hx = sx + sw * tn
    W.rect(hx - 4, sy - 8, 8, 17, T.accent, 2)
  end
  if #names == 0 then W.text("no macros", x + 12, y + 40, T.dim, 13) end

  local sy = y + h - scenesH
  W.rect(x + 8, sy, w - 16, 1, T.line)
  W.text("SCENES", x + 12, sy + 8, T.dim, 12)
  for i, name in ipairs(scenes) do
    if W.button("scene_" .. name, x + 12, sy + 28 + (i - 1) * 30, w - 24, 26, name, { align = "left" }) then
      recallScene(name)
    end
  end
  if #scenes == 0 then W.text("no snapshots in this pack", x + 12, sy + 30, T.dim, 13) end
end

-- bottom strip
local function drawBottom()
  local y, h = L.bottomY, L.bottomH - 6
  -- keyboard
  local kx, kw = 6, math.floor(L.w * 0.34)
  W.panel(kx, y, kw, h, "AUDITION PAD")
  if W.button("oct_down", kx + kw - 110, y + 4, 24, 20, "-", { size = 13 }) then model.setAudition(audition, "octave", audition.octave - 1) end
  W.text("oct " .. audition.octave, kx + kw - 84, y + 6, T.dim, 12)
  if W.button("oct_up", kx + kw - 32, y + 4, 24, 20, "+", { size = 13 }) then model.setAudition(audition, "octave", audition.octave + 1) end
  local first = 1 + audition.octave * 12
  local white, black = model.keyboard(first, 2)
  local ky = y + 30
  local kh = h - 38
  local pressed, released = W.keyboard("keys", kx + 8, ky, kw - 16, kh, white, black, heldKey)
  if pressed then heldKey = pressed; padNote = pressed; auditionElement_or_pad(pressed) end
  if released then heldKey = nil end

  -- scope and spectrum
  local sx = kx + kw + 6
  local sw = math.floor(L.w * 0.31)
  W.panel(sx, y, sw, h, "SCOPE")
  local scopeH = math.floor((h - 36) * 0.58)
  local top = y + 26
  W.rect(sx + 8, top, sw - 16, scopeH, { 0.05, 0.052, 0.058 }, 2)
  if scopeBuf and scopeN > 1 then
    local pts = {}
    local cols = math.min(scopeN, sw - 16)
    for i = 0, cols - 1 do
      local idx = math.floor(i * (scopeN - 1) / math.max(1, cols - 1))
      local v = scopeBuf[idx] / 32768
      pts[#pts + 1] = sx + 8 + i
      pts[#pts + 1] = top + scopeH / 2 - v * scopeH * 0.48
    end
    if #pts >= 4 then W.setColor(T.blue); g.line(pts) end
  end
  local spy = top + scopeH + 6
  local sph = y + h - 8 - spy
  W.rect(sx + 8, spy, sw - 16, sph, { 0.05, 0.052, 0.058 }, 2)
  local bins = #spectrum
  if bins > 0 and sph > 4 then
    local bw = (sw - 16) / bins
    for i = 1, bins do
      local v = spectrum[i]
      W.rect(sx + 8 + (i - 1) * bw + 1, spy + sph - v * sph, bw - 2, v * sph, T.accent)
    end
  end

  -- event log
  local lx = sx + sw + 6
  local lw = L.w - lx - 6
  W.panel(lx, y, lw, h, "EVENT LOG")
  local ly = y + 26
  local rowH = 18
  local maxRows = math.floor((h - 32) / rowH)
  local colors = { bad = T.bad, warn = T.warn, good = T.good, audition = T.accent, cue = T.blue }
  local shown = 0
  local errs = lastError or {}
  for _, i in ipairs(errs) do
    if shown >= maxRows then break end
    W.text("problem  " .. (i.path ~= "" and (i.path .. ": ") or "") .. tostring(i.message), lx + 10, ly, T.bad, 13, lw - 20)
    ly = ly + rowH; shown = shown + 1
  end
  for _, i in ipairs(issues) do
    if shown >= maxRows then break end
    W.text("warning  " .. tostring(i.path) .. ": " .. tostring(i.message), lx + 10, ly, T.warn, 13, lw - 20)
    ly = ly + rowH; shown = shown + 1
  end
  for _, e in ipairs(log) do
    if shown >= maxRows then break end
    W.text(os.date("%H:%M:%S", math.floor(e.t)), lx + 10, ly, T.dim, 12)
    W.text(e.line, lx + 76, ly, colors[e.kind] or T.text, 13, lw - 86)
    ly = ly + rowH; shown = shown + 1
  end
end

function auditionElement_or_pad(note)
  auditionPad(note)
end

function love.draw()
  layout()
  g.clear(T.bg)
  input.mx, input.my = love.mouse.getPosition()
  input.down = love.mouse.isDown(1)
  W.beginFrame(input)
  drawTop()
  drawBrowser()
  drawInspector()
  drawRight()
  drawBottom()
  if ov then ov:draw() end
  sunvox.drawCredit(L.w - 150, L.h - 16)
  W.endFrame()
  input.pressed, input.released, input.wheel, input.typed = false, false, 0, ""
  input.keys = {}
end

function love.quit()
  if out then out:close() end
  closeCurrent()
  if sunvox.isInitialized() then sunvox.deinit() end
end

-- for the headless smoke test
function love.getWorkbench()
  return { pack = pack, proj = proj, clock = clock, output = out, overlay = ov, path = packPath, sample = packIsSample,
    issues = issues, lastError = lastError, log = log, tab = function() return tab end,
    selection = function() return selection end, audition = audition, rows = function() return rows end,
    search = function() return search end, layout = L, browser = function() return browserRects end, openPack = openPack,
    auditionElement = auditionElement, fireCue = fireCue, heldKey = function() return heldKey end }
end

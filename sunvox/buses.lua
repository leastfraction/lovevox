--- Buses and ducking for lovevox (D3): named mix buses with gain, mute, solo and fades; logical, level and
--- side-chain ducking; band carving; priorities and voice budgets; live telemetry for the debug overlay.
--- require("sunvox.buses") from the repo root. A vendored copy loaded as require("lib.sunvox.buses")
--- attaches to require("lib.sunvox") instead.
--
-- A bus is a module that a group of sounds passes through: an Amplifier, an EQ, a Filter Pro, or any module
-- with a gain controller. defineBus binds a module the project already has (module = "MusicBus"), or builds
-- one (build = "Amplifier", from = { sources }, to = destination) and wires it in: each source is disconnected
-- from the destination and reconnected through the new module.
--
-- Gain. buses is the only writer of a bus's gain controller. Once per update it writes one value that combines
--   the bus gain (in dB, fading in dB when asked), mute and solo (solo silences every bus that is not soloed),
--   and the deepest duck on the bus. Values are written in real units through setBase, so they land exactly and
--   a ctlPulse in flight returns to the latest bus value. A controller without a known dB unit is scaled in
--   proportion to the value it had when the bus was defined (unity = that value).
--
-- Ducks. A duck lowers its targets while it is engaged:
--   logical    engaged by b:duck (held until the handle is released, or a timed pulse), or by activity: while
--              the source bus has at least one active voice (b:begin / cues elements with bus = name).
--   level      engaged by the source bus module's own level: proj:scope RMS (or peak) above threshold.
--   sidechain  a SunVox Compressor does the ducking itself, keyed by the source bus module.
-- A logical duck moves down over attack, stays down for hold after it disengages, then comes back over release.
-- Several ducks on one target: the deepest (most negative dB) wins; ducks are never summed. A target is a bus
-- name (its gain) or a band { bus =, module =, ctl = } for carving, e.g. the Middle band of an EQ.
--
-- Compressor side-chain (verified on SunVox 2.1.4d): Side-chain input 0 means none (the Compressor compresses
-- its own mixed input). Side-chain input k >= 1 names input slot k - 1 of sv_get_module_inputs; that input is
-- the detector and is left out of the Compressor's output. Slots follow connection order, but a disconnect
-- leaves a hole and a later connect fills the first free slot, so buses reads the raw slots rather than the
-- compacted inputs list of proj:getModules().
--
-- Voices. begin/admit register voices on a bus; request checks the bus budget and names a victim (the oldest
-- voice of the lowest priority, if that priority is not above the new voice's). buses never stops a sound
-- itself: the caller (cues, or the game) releases the victim.
--
-- Call b:update(dt) once per frame after sunvox.update(dt) and cues:update(dt).
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.buses$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local units = require(parentName .. ".units")
local bit = require("bit")
local A = sunvox._args
local finiteArg, rangeArg, intArg = A.finiteArg, A.rangeArg, A.intArg

local buses = {}
local Buses = {}
Buses.__index = Buses
local DuckHandle = {}
DuckHandle.__index = DuckHandle
local Voice = {}
Voice.__index = Voice

local HUGE = math.huge
local LN10 = math.log(10)
local FULL = 32768            -- scope full scale
local FLOOR_DB = -120         -- level reported for silence
local EPS_TIME = 1e-9

local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end
local function strip(e) return tostring(e):gsub("^.-:%d+: ", "") end
local function dbToLin(db) if db <= FLOOR_DB then return 0 end return 10 ^ (db / 20) end
local function linToDb(x) if x <= 0 then return -HUGE end return 20 * math.log(x) / LN10 end

local function nameArg(v, fn, what, level)
  if type(v) ~= "string" or v == "" then
    error(fn .. ": " .. what .. " must be a non-empty string, got " .. show(v), (level or 3) + 1)
  end
  return v
end

local function tableArg(o, fn, what, level)
  if o == nil then return {} end
  if type(o) ~= "table" then error(fn .. ": " .. what .. " must be a table, got " .. type(o), (level or 3) + 1) end
  return o
end

local function sortedKeys(t)
  local ks = {}
  for k in pairs(t) do ks[#ks + 1] = tostring(k) end
  table.sort(ks)
  return table.concat(ks, ", ")
end

local function unknownKeys(t, allowed, what, fn, level)
  for k in pairs(t) do
    if not allowed[k] then
      error(("%s: %s: unknown key %s. Valid keys: %s"):format(fn, what, show(k), sortedKeys(allowed)), (level or 3) + 1)
    end
  end
end

local function curveOk(c, fn, what, level)
  if c == nil or type(c) == "function" then return end
  if type(c) == "string" and sunvox.curves and sunvox.curves[c] then return end
  error(fn .. ": " .. what .. ": unknown curve " .. show(c), (level or 3) + 1)
end

local function curveAt(c, p)
  if type(c) == "function" then return c(p) end
  if type(c) == "string" and sunvox.curves and sunvox.curves[c] then return sunvox.curves[c](p) end
  return p
end

local function boolArg(v, fn, what, level)
  if type(v) ~= "boolean" then error(fn .. ": " .. what .. " must be true or false, got " .. show(v), (level or 3) + 1) end
  return v
end

-- a dB value: finite, or -inf
local function dbArg(v, fn, what, level)
  if not (type(v) == "number" and v == v and v ~= HUGE) then
    error(fn .. ": " .. what .. " must be a number of dB (or -inf), got " .. show(v), (level or 3) + 1)
  end
  return v
end

local function isProject(p) return type(p) == "table" and type(p.ctl) == "function" and type(p.module) == "function" end

local function fail(self, err)
  if err and not self.err then self.err = tostring(err) end
end

local function getBus(self, name, fn, level)
  local b = type(name) == "string" and self.buses[name]
  if not b then error(fn .. ": no bus named " .. show(name), (level or 2) + 1) end
  return b
end

-- construction ---------------------------------------------------------------------------------------------
local NEW_KEYS = { proj = true, level = true }

--- buses.new(opts) -> buses. opts.proj: the SunVox project the buses live in (required). opts.level: "rms"
--- (default) or "peak", how b:getLevel and level ducks measure a bus module's output.
function buses.new(opts)
  local fn = "buses.new"
  opts = tableArg(opts, fn, "opts", 2)
  unknownKeys(opts, NEW_KEYS, "opts", fn, 2)
  if not isProject(opts.proj) then error(fn .. ": opts.proj must be a SunVox project", 2) end
  local level = opts.level or "rms"
  if level ~= "rms" and level ~= "peak" then
    error(fn .. ": opts.level must be \"rms\" or \"peak\", got " .. show(opts.level), 2)
  end
  return setmetatable({
    proj = opts.proj, levelMode = level,
    buses = {}, order = {}, ducks = {}, serial = 0, time = 0,
    carves = {}, carveOrder = {}, byId = {},
  }, Buses)
end

-- controller helpers ---------------------------------------------------------------------------------------
local function currentReal(proj, m, c)
  local v, scaled = proj:getLastWritten(m, c)
  if v == nil then return proj:getCtl(m, c, 0) end
  if scaled == 0 then return v end
  local info = proj:ctlInfo(m, c)
  if scaled == 2 then return v - info.offset end
  if info.max == info.min then return info.min end
  return info.min + v * (info.max - info.min) / 32768
end

local function ctlDesc(proj, m, c)
  local info = proj:ctlInfo(m, c)
  local d = { proj = proj, m = m, c = info.index, name = info.name, min = info.min, max = info.max, hasDb = false }
  local ok, us = pcall(units.getUnits, proj, m, info.index)
  if ok and info.type ~= "enum" then
    for _, u in ipairs(us) do if u == "db" then d.hasDb = true end end
  end
  return d
end

-- Gain factor g (1 = unity) -> real controller value for a bus gain controller.
local function gainToReal(d, g)
  local r
  if g <= 0 then
    r = 0
  elseif d.hasDb then
    local db = clamp(linToDb(g), -200, 60)
    local okr, v = pcall(units.toReal, d.proj, d.m, d.c, db, "db")
    if okr then r = v else r = math.floor(d.unity * g + 0.5) end
  else
    r = math.floor(d.unity * g + 0.5)
  end
  return clamp(r, d.min, d.max)
end

-- Band controller: dB offset from its base -> real.
local function bandToReal(cv, db)
  local d = cv.desc
  local r
  if db == 0 then
    r = cv.baseReal
  elseif d.hasDb and cv.baseReal > 0 then
    local baseDb = units.fromReal(d.proj, d.m, d.c, cv.baseReal, "db")
    local want = baseDb + db
    local okr, v = pcall(units.toReal, d.proj, d.m, d.c, clamp(want, -200, 60), "db")
    r = okr and v or math.floor(cv.baseReal * dbToLin(db) + 0.5)
  else
    r = math.floor(cv.baseReal * dbToLin(db) + 0.5)
  end
  return clamp(r, d.min, d.max)
end

local function writeReal(proj, m, c, r)
  local ok, err = proj:setBase(m, c, r, { scaled = 0 })
  if ok == nil then return nil, err end
  return true
end

-- buses ----------------------------------------------------------------------------------------------------
local BUS_KEYS = { module = true, build = true, from = true, to = true, name = true, gain = true, mute = true,
  solo = true, priority = true, budget = true, ctl = true, x = true, y = true }
local BUILD_TYPES = { Amplifier = true, EQ = true, ["Filter Pro"] = true, Compressor = true }

local function outputsOf(proj, m)
  for _, e in ipairs(proj:getModules()) do if e.index == m then return e.outputs end end
  return {}
end

local function connected(proj, s, d)
  for _, o in ipairs(outputsOf(proj, s)) do if o == d then return true end end
  return false
end

--- b:defineBus(name, def) -> name. Replaces a bus of the same name.
--- def: module (an existing module name or id) OR build ("Amplifier", "EQ", "Filter Pro", "Compressor") with
--- from (array of source modules) and to (destination, default "Output"); name names the built module
--- (default the bus name). gain (dB, 0), mute (false), solo (false), priority (0), budget (voices, no limit),
--- ctl (gain controller, default "Volume").
function Buses:defineBus(name, def)
  local fn = "buses.defineBus"
  nameArg(name, fn, "bus name", 2)
  def = tableArg(def, fn, "def", 2)
  local what = "bus '" .. name .. "'"
  unknownKeys(def, BUS_KEYS, what, fn, 2)
  local proj = self.proj
  if proj:isClosed() then error(fn .. ": the project is closed", 2) end
  if (def.module == nil) == (def.build == nil) then
    error(fn .. ": " .. what .. ": give module (an existing module) or build (a module type), not both", 2)
  end
  if def.module ~= nil and (def.from ~= nil or def.to ~= nil or def.name ~= nil) then
    error(fn .. ": " .. what .. ": from, to and name go with build", 2)
  end
  if def.gain ~= nil then dbArg(def.gain, fn, what .. ": gain", 2) end
  if def.mute ~= nil then boolArg(def.mute, fn, what .. ": mute", 2) end
  if def.solo ~= nil then boolArg(def.solo, fn, what .. ": solo", 2) end
  if def.priority ~= nil then finiteArg(def.priority, fn, what .. ": priority", 3) end
  if def.budget ~= nil then intArg(def.budget, fn, what .. ": budget", 0, nil, 3) end

  local m
  if def.module ~= nil then
    local ok, id = pcall(proj.module, proj, def.module)
    if not ok then error(fn .. ": " .. what .. ": " .. strip(id), 2) end
    m = id
  else
    if not BUILD_TYPES[def.build] then
      error(fn .. ": " .. what .. ": build must be \"Amplifier\", \"EQ\", \"Filter Pro\" or \"Compressor\", got "
        .. show(def.build), 2)
    end
    local from = def.from or {}
    if type(from) ~= "table" then error(fn .. ": " .. what .. ": from must be an array of modules", 2) end
    local srcs = {}
    for i, s in ipairs(from) do
      local ok, id = pcall(proj.module, proj, s)
      if not ok then error(fn .. ": " .. what .. ": from[" .. i .. "]: " .. strip(id), 2) end
      srcs[#srcs + 1] = id
    end
    local okd, dst = pcall(proj.module, proj, def.to or "Output")
    if not okd then error(fn .. ": " .. what .. ": to: " .. strip(dst), 2) end
    local modName = def.name or name
    nameArg(modName, fn, what .. ": name", 2)
    local undo = {}
    local function rollback()
      local errs = {}
      for i = #undo, 1, -1 do
        local uok, uerr = pcall(undo[i])
        if not uok then errs[#errs + 1] = strip(uerr) end
      end
      return errs
    end
    local ok, ids = pcall(proj.buildGraph, proj, {
      modules = { { name = modName, type = def.build, x = def.x, y = def.y } },
    })
    if not ok then error(fn .. ": " .. what .. ": " .. strip(ids), 2) end
    m = ids[modName]
    undo[#undo + 1] = function() proj:removeModule(m) end

    local okc, desc = pcall(ctlDesc, proj, m, def.ctl or "Volume")
    if not okc then
      local rerrs = rollback()
      local msg = fn .. ": " .. what .. ": ctl: " .. strip(desc)
      if #rerrs > 0 then msg = msg .. " (rollback: " .. table.concat(rerrs, "; ") .. ")" end
      error(msg, 2)
    end

    local okw, werr = pcall(function()
      if not connected(proj, m, dst) then
        proj:connect(m, dst)
        undo[#undo + 1] = function()
          if connected(proj, m, dst) then proj:disconnect(m, dst) end
        end
      end
      for _, s in ipairs(srcs) do
        if connected(proj, s, dst) then
          proj:disconnect(s, dst)
          undo[#undo + 1] = function()
            if not connected(proj, s, dst) then proj:connect(s, dst) end
          end
        end
        if not connected(proj, s, m) then
          proj:connect(s, m)
          undo[#undo + 1] = function()
            if connected(proj, s, m) then proj:disconnect(s, m) end
          end
        end
      end
    end)
    if not okw then
      local rerrs = rollback()
      local msg = fn .. ": " .. what .. ": " .. strip(werr)
      if #rerrs > 0 then msg = msg .. " (rollback: " .. table.concat(rerrs, "; ") .. ")" end
      error(msg, 2)
    end
  end

  local okc, desc = pcall(ctlDesc, proj, m, def.ctl or "Volume")
  if not okc then error(fn .. ": " .. what .. ": ctl: " .. strip(desc), 2) end
  local b = self.buses[name]
  if not b then
    b = { name = name, voices = {} }
    self.buses[name] = b
    self.order[#self.order + 1] = name
  end
  b.m, b.desc = m, desc
  b.type = proj:getModuleType(m)
  desc.unity = currentReal(proj, m, desc.c)
  if desc.unity <= 0 then desc.unity = desc.max end
  b.gain = def.gain or 0
  b.gainNow = b.gain
  b.fade = nil
  b.mute = def.mute or false
  b.muteMix, b.muteFade = b.mute and 1 or 0, nil
  b.solo = def.solo or false
  b.priority = def.priority or 0
  b.budget = def.budget
  b.duckDb = 0
  b.level, b.levelDb = 0, FLOOR_DB
  b.written = nil
  b.effectiveDb = b.gain
  b.silenced = b.mute
  return name
end

-- ducks ----------------------------------------------------------------------------------------------------
local DUCK_KEYS = { source = true, targets = true, target = true, amount = true, depth = true, attack = true,
  hold = true, release = true, mode = true, threshold = true, compressor = true, slope = true,
  peakMode = true, enabled = true, knee = true }
local TARGET_KEYS = { bus = true, module = true, ctl = true, amount = true }
local MODES = { logical = true, level = true, sidechain = true }

local function negDb(v, fn, what)
  if not isFinite(v) then error(fn .. ": " .. what .. " must be a finite number of dB, got " .. show(v), 3) end
  if v > 0 then error(fn .. ": " .. what .. " is a reduction and must be 0 or negative dB, got " .. show(v), 3) end
  return v
end

local function carveFor(self, bus, module, ctl, fn, what)
  local proj = self.proj
  local ok, m = pcall(proj.module, proj, module)
  if not ok then error(fn .. ": " .. what .. ": " .. strip(m), 3) end
  local okc, desc = pcall(ctlDesc, proj, m, ctl)
  if not okc then error(fn .. ": " .. what .. ": ctl: " .. strip(desc), 3) end
  local key = m .. ":" .. desc.c
  local cv = self.carves[key]
  if not cv then
    cv = { key = key, bus = bus, m = m, module = module, ctl = desc.name, desc = desc,
      baseReal = currentReal(proj, m, desc.c), duckDb = 0 }
    self.carves[key] = cv
    self.carveOrder[#self.carveOrder + 1] = key
  elseif bus ~= nil and cv.bus == nil then
    cv.bus = bus
  end
  return cv
end

local function parseTarget(self, t, fn, what)
  if type(t) == "string" then
    getBus(self, t, fn, 3)
    return { bus = t }
  end
  if type(t) ~= "table" then error(fn .. ": " .. what .. ": each target must be a bus name or a table", 3) end
  unknownKeys(t, TARGET_KEYS, what, fn, 3)
  local out = { bus = t.bus }
  if t.amount ~= nil then out.amount = negDb(t.amount, fn, what .. ": amount") end
  if t.module ~= nil or t.ctl ~= nil then
    if t.module == nil or t.ctl == nil then error(fn .. ": " .. what .. ": a band target needs module and ctl", 3) end
    if t.bus ~= nil and type(t.bus) ~= "string" then error(fn .. ": " .. what .. ": bus must be a bus name", 3) end
    if t.bus ~= nil then getBus(self, t.bus, fn, 3) end
    out.carve = carveFor(self, t.bus, t.module, t.ctl, fn, what)
  else
    if t.bus == nil then error(fn .. ": " .. what .. ": a target needs a bus, or module and ctl", 3) end
    getBus(self, t.bus, fn, 3)
  end
  return out
end

-- Raw input slots of a module: [j] = module id or -1 for slot j (0-based), n = slot count.
local function rawInputs(proj, m)
  local sv = sunvox.raw()
  local fl = sv.sv_get_module_flags(proj.slot, m)
  local nin = bit.band(bit.rshift(fl, 16), 255)
  local pin = sv.sv_get_module_inputs(proj.slot, m)
  local out = { n = nin }
  for j = 0, nin - 1 do out[j] = pin ~= nil and pin[j] or -1 end
  return out
end

--- The Side-chain input value that selects module src as the side-chain of comp (slot + 1), or nil.
function Buses:_sidechainIndex(comp, src)
  local slots = rawInputs(self.proj, comp)
  for j = 0, slots.n - 1 do if slots[j] == src then return j + 1 end end
  return nil
end

local function moduleExists(proj, name)
  local ok = pcall(proj.module, proj, name)
  return ok
end

local function setupSidechain(self, d, def, fn, what)
  local proj = self.proj
  local src = self.buses[d.source]
  -- Preflight all options and targets before mutating the graph.
  local threshold = def.threshold or 128
  local slope = def.slope or 150
  intArg(threshold, fn, what .. ": threshold", 0, 512, 4)
  intArg(slope, fn, what .. ": slope", 0, 200, 4)
  if def.attack ~= nil then intArg(def.attack, fn, what .. ": attack", 0, 500, 4) end
  if def.release ~= nil then intArg(def.release, fn, what .. ": release", 1, 1000, 4) end
  if def.peakMode ~= nil then intArg(def.peakMode, fn, what .. ": peakMode", 0, 2, 4) end
  if def.enabled ~= nil then boolArg(def.enabled, fn, what .. ": enabled", 3) end

  local comp, tb
  if def.compressor ~= nil then
    local ok, id = pcall(proj.module, proj, def.compressor)
    if not ok then error(fn .. ": " .. what .. ": compressor: " .. strip(id), 3) end
    if proj:getModuleType(id) ~= "Compressor" then
      error(fn .. ": " .. what .. ": sidechain needs a Compressor module", 3)
    end
    comp = id
  else
    tb = d.targets[1] and d.targets[1].bus and self.buses[d.targets[1].bus]
    if not tb then error(fn .. ": " .. what .. ": give compressor, or a target bus to insert one after", 3) end
  end

  local undo = {}
  local function rollback()
    local errs = {}
    for i = #undo, 1, -1 do
      local uok, uerr = pcall(undo[i])
      if not uok then errs[#errs + 1] = strip(uerr) end
    end
    return errs
  end

  local okm, merr = pcall(function()
    if comp == nil then
      local cname, k = tb.name .. " sidechain", 2
      while moduleExists(proj, cname) do cname = tb.name .. " sidechain " .. k; k = k + 1 end
      local outs = outputsOf(proj, tb.m)
      local ids = proj:buildGraph({ modules = { { name = cname, type = "Compressor" } } })
      comp = ids[cname]
      undo[#undo + 1] = function() proj:removeModule(comp) end
      for _, o in ipairs(outs) do
        proj:disconnect(tb.m, o)
        undo[#undo + 1] = function()
          if not connected(proj, tb.m, o) then proj:connect(tb.m, o) end
        end
        proj:connect(comp, o)
        undo[#undo + 1] = function()
          if connected(proj, comp, o) then proj:disconnect(comp, o) end
        end
      end
      proj:connect(tb.m, comp)
      undo[#undo + 1] = function()
        if connected(proj, tb.m, comp) then proj:disconnect(tb.m, comp) end
      end
      d.inserted = cname
    else
      for _, ctl in ipairs({ "Threshold", "Slope", "Attack", "Release", "Mode", "Side-chain input" }) do
        local prev = proj:ctl(comp, ctl, nil, { scaled = 0 })
        if prev ~= nil then
          undo[#undo + 1] = function() proj:ctl(comp, ctl, prev, { scaled = 0 }) end
        end
      end
    end

    d.comp = comp
    d.threshold = threshold
    d.slope = slope
    local function set(ctl, v)
      if v ~= nil then
        local ok, err = proj:ctl(comp, ctl, v, { scaled = 0 })
        if ok == nil then error(fn .. ": " .. what .. ": " .. tostring(err), 0) end
      end
    end
    set("Threshold", d.threshold)
    set("Slope", d.slope)
    set("Attack", def.attack)
    set("Release", def.release)
    set("Mode", def.peakMode)
    if not connected(proj, src.m, comp) then
      proj:connect(src.m, comp)
      undo[#undo + 1] = function()
        if connected(proj, src.m, comp) then proj:disconnect(src.m, comp) end
      end
    end
    d.scIndex = self:_sidechainIndex(comp, src.m)
    if not d.scIndex then error(fn .. ": " .. what .. ": could not find the source among the Compressor inputs", 0) end
    d.enabled = def.enabled ~= false
    self:_applySidechain(d)
  end)
  if not okm then
    d.inserted = nil
    local rerrs = rollback()
    local msg = strip(merr)
    if #rerrs > 0 then msg = msg .. " (rollback: " .. table.concat(rerrs, "; ") .. ")" end
    error(msg, 3)
  end
end

--- b:defineDuck(def) -> duck. def: source (bus name), targets (array of bus names or band tables
--- { bus =, module =, ctl =, amount = }; target = one of them also works), mode ("logical" default, "level",
--- "sidechain"), amount or depth (dB <= 0, default -9), attack (0.05 s), hold (0.1 s), release (0.3 s).
--- level: threshold (dBFS, default -24), knee (dB above the threshold for the full amount, default 12).
--- sidechain: compressor (existing Compressor; otherwise one is inserted after the first target bus),
--- threshold (0..512, default 128), slope (0..200, default 150), attack (0..500), release (1..1000),
--- peakMode (Compressor Mode 0..2), enabled (true). Times of a side-chain duck are Compressor units.
function Buses:defineDuck(def)
  local fn = "buses.defineDuck"
  if type(def) ~= "table" then error(fn .. ": def must be a table", 2) end
  unknownKeys(def, DUCK_KEYS, "duck", fn, 2)
  local source = nameArg(def.source, fn, "duck source", 2)
  getBus(self, source, fn)
  local what = "duck from '" .. source .. "'"
  local mode = def.mode or "logical"
  if not MODES[mode] then error(fn .. ": " .. what .. ": mode must be \"logical\", \"level\" or \"sidechain\"", 2) end
  if def.amount ~= nil and def.depth ~= nil then error(fn .. ": " .. what .. ": give amount or depth, not both", 2) end
  local amount = def.amount ~= nil and def.amount or def.depth
  if amount == nil then amount = -9 end
  negDb(amount, fn, what .. ": amount")
  local tl = def.targets
  if tl == nil and def.target ~= nil then tl = { def.target } end
  if type(tl) ~= "table" or #tl == 0 then error(fn .. ": " .. what .. ": targets must be a non-empty array", 2) end
  if def.enabled ~= nil then boolArg(def.enabled, fn, what .. ": enabled", 2) end
  local d = { source = source, mode = mode, amount = amount, targets = {},
    enabled = (def.enabled ~= false),
    attack = def.attack ~= nil and mode ~= "sidechain" and def.attack or 0.05,
    hold = def.hold or 0.1,
    release = def.release ~= nil and mode ~= "sidechain" and def.release or 0.3,
    holds = {}, pulses = {}, seq = 0, holdLeft = 0, cur = 0, engaged = false }
  if mode ~= "sidechain" then
    rangeArg(d.attack, fn, what .. ": attack", 0, nil, 3)
    rangeArg(d.hold, fn, what .. ": hold", 0, nil, 3)
    rangeArg(d.release, fn, what .. ": release", 0, nil, 3)
  end
  for i, t in ipairs(tl) do d.targets[i] = parseTarget(self, t, fn, what .. " target " .. i) end
  if mode == "level" then
    d.threshold = def.threshold or -24
    finiteArg(d.threshold, fn, what .. ": threshold", 3)
    d.knee = def.knee or 12
    rangeArg(d.knee, fn, what .. ": knee", 0.001, nil, 3)
  elseif mode == "sidechain" then
    local ok, e = pcall(setupSidechain, self, d, def, fn, what)
    if not ok then error(strip(e), 2) end
  end
  self.ducks[#self.ducks + 1] = d
  return d
end

local LOAD_KEYS = { buses = true, ducks = true }

local function sortedNames(t, what, fn)
  local out = {}
  for k in pairs(t) do
    if type(k) ~= "string" then error(fn .. ": " .. what .. " names must be strings, got " .. show(k), 3) end
    out[#out + 1] = k
  end
  table.sort(out)
  return out
end

--- b:loadData(data) -> buses, ducks: number defined. data = { buses = { [name] = def }, ducks = { def, ... }
--- or { [name] = def } }. Pure Lua tables, as a D4 data pack will hold them. Buses load first, in name order.
function Buses:loadData(data)
  local fn = "buses.loadData"
  if type(data) ~= "table" then error(fn .. ": data must be a table", 2) end
  unknownKeys(data, LOAD_KEYS, "data", fn, 2)
  local nb, nd = 0, 0
  if data.buses ~= nil and type(data.buses) ~= "table" then
    error(fn .. ": buses must be a table of definitions by name", 2)
  end
  for _, n in ipairs(sortedNames(data.buses or {}, "buses", fn)) do
    local ok, e = pcall(self.defineBus, self, n, data.buses[n])
    if not ok then error(fn .. ": " .. strip(e), 2) end
    nb = nb + 1
  end
  local dl = data.ducks
  if dl ~= nil then
    if type(dl) ~= "table" then error(fn .. ": ducks must be an array or a table of definitions by name", 2) end
    if #dl > 0 then
      for i, d in ipairs(dl) do
        local ok, e = pcall(self.defineDuck, self, d)
        if not ok then error(fn .. ": ducks[" .. i .. "]: " .. strip(e), 2) end
        nd = nd + 1
      end
    else
      for _, n in ipairs(sortedNames(dl, "ducks", fn)) do
        local ok, e = pcall(self.defineDuck, self, dl[n])
        if not ok then error(fn .. ": " .. strip(e), 2) end
        nd = nd + 1
      end
    end
  end
  return nb, nd
end

-- gain, mute, solo -----------------------------------------------------------------------------------------
local function secondsArg(s, fn, what)
  if s ~= nil then rangeArg(s, fn, what, 0, nil, 3) end
end

--- b:setGain(name, db [, seconds [, curve]]) -> db. Sets the bus gain in dB, at once or fading in dB over
--- seconds. The written value is clamped to the controller's range.
function Buses:setGain(name, db, seconds, curve)
  local fn = "buses.setGain"
  local b = getBus(self, name, fn)
  dbArg(db, fn, "db", 2)
  secondsArg(seconds, fn, "seconds")
  curveOk(curve, fn, "curve", 2)
  if seconds and seconds > 0 then
    local from = b.gainNow
    if from == -HUGE or db == -HUGE then
      -- fade from or to silence in linear gain
      b.fade = { from = from, to = db, t = 0, dur = seconds, curve = curve, lin = true }
    else
      b.fade = { from = from, to = db, t = 0, dur = seconds, curve = curve }
    end
  else
    b.fade = nil
    b.gain = db
    b.gainNow = db
  end
  return db
end

--- b:getGain(name) -> the bus gain in dB (where a fade has got to).
function Buses:getGain(name)
  return getBus(self, name, "buses.getGain").gainNow
end

--- b:mute(name, on [, seconds]) -> on. Mutes (on omitted: true) or unmutes a bus, fading over seconds if given.
function Buses:mute(name, on, seconds)
  local fn = "buses.mute"
  local b = getBus(self, name, fn)
  if on == nil then on = true end
  boolArg(on, fn, "on", 2)
  secondsArg(seconds, fn, "seconds")
  b.mute = on
  local goal = on and 1 or 0
  if seconds and seconds > 0 then
    b.muteFade = { from = b.muteMix, to = goal, t = 0, dur = seconds }
  else
    b.muteFade = nil
    b.muteMix = goal
  end
  return on
end

--- b:solo(name, on) -> on. While any bus is soloed, every bus that is not soloed is silent.
function Buses:solo(name, on)
  local fn = "buses.solo"
  local b = getBus(self, name, fn)
  if on == nil then on = true end
  boolArg(on, fn, "on", 2)
  b.solo = on
  return on
end

function Buses:isMuted(name) return getBus(self, name, "buses.isMuted").mute end
function Buses:isSolo(name) return getBus(self, name, "buses.isSolo").solo end

--- b:getBusNames() -> array of bus names, in definition order.
function Buses:getBusNames()
  local out = {}
  for i, n in ipairs(self.order) do out[i] = n end
  return out
end

--- b:getModule(name) -> module id of the bus.
function Buses:getModule(name) return getBus(self, name, "buses.getModule").m end

-- explicit ducks -------------------------------------------------------------------------------------------
local DUCK_CALL_KEYS = { duration = true, hold = true, attack = true, release = true, amount = true }

local function matchingDucks(self, source, target)
  local out = {}
  for _, d in ipairs(self.ducks) do
    if d.source == source and d.mode == "logical" then
      if target == nil then out[#out + 1] = d
      else
        for _, t in ipairs(d.targets) do if t.bus == target then out[#out + 1] = d; break end end
      end
    end
  end
  return out
end

--- b:duck(source [, target] [, opts]) -> handle. Engages the logical ducks of source (only those with target
--- among their targets, when given). Without opts.duration the duck is held until h:release(); with
--- opts.duration (seconds) it is a pulse. When no logical duck is defined from source to target, an ad-hoc
--- duck from source to target is created (target is then required). opts.amount, attack, release and hold
--- override the duck's own values for this call.
function Buses:duck(source, target, opts)
  local fn = "buses.duck"
  nameArg(source, fn, "source", 2)
  getBus(self, source, fn)
  if type(target) == "table" and opts == nil then target, opts = nil, target end
  if target ~= nil then nameArg(target, fn, "target", 2); getBus(self, target, fn) end
  opts = tableArg(opts, fn, "opts", 2)
  unknownKeys(opts, DUCK_CALL_KEYS, "opts", fn, 2)
  if opts.duration ~= nil then rangeArg(opts.duration, fn, "opts.duration", 0, nil, 3) end
  for _, k in ipairs({ "hold", "attack", "release" }) do
    if opts[k] ~= nil then rangeArg(opts[k], fn, "opts." .. k, 0, nil, 3) end
  end
  if opts.amount ~= nil then negDb(opts.amount, fn, "opts.amount") end
  local ds = matchingDucks(self, source, target)
  if #ds == 0 then
    if target == nil then error(fn .. ": no logical duck is defined from '" .. source .. "'", 2) end
    ds = { self:defineDuck{ source = source, targets = { target }, amount = opts.amount, attack = opts.attack,
      hold = opts.hold, release = opts.release } }
  end
  local entries = {}
  for _, d in ipairs(ds) do
    d.seq = (d.seq or 0) + 1
    local e = { d = d, over = { attack = opts.attack, release = opts.release, hold = opts.hold, amount = opts.amount } }
    if opts.duration ~= nil then
      e.pulse = { left = opts.duration, over = e.over, seq = d.seq }
      d.pulses[#d.pulses + 1] = e.pulse
    else
      e.holdEntry = { over = e.over, seq = d.seq }
      d.holds[#d.holds + 1] = e.holdEntry
    end
    entries[#entries + 1] = e
  end
  return setmetatable({ entries = entries, active = true }, DuckHandle)
end

--- h:release() -> true if the duck was still engaged by this handle (a pulse ends by itself).
function DuckHandle:release()
  if not self.active then return false end
  self.active = false
  for _, e in ipairs(self.entries) do
    if e.holdEntry then
      local holds = e.d.holds
      for i = #holds, 1, -1 do
        if holds[i] == e.holdEntry then table.remove(holds, i); break end
      end
      e.holdEntry = nil
    end
    if e.pulse then
      e.pulse.left = 0
      local pulses = e.d.pulses
      for i = #pulses, 1, -1 do
        if pulses[i] == e.pulse then table.remove(pulses, i); break end
      end
    end
  end
  return true
end

--- h:isActive() -> true while this handle still holds its duck, or its pulse is running.
function DuckHandle:isActive()
  if not self.active then return false end
  for _, e in ipairs(self.entries) do
    if e.holdEntry then return true end
    if e.pulse and e.pulse.left > 0 then return true end
  end
  return false
end

-- voices, budget, priority ---------------------------------------------------------------------------------
local function voiceCount(b)
  local n = 0
  for _ in pairs(b.voices) do n = n + 1 end
  return n
end

local function findVoice(self, v)
  if type(v) == "table" and getmetatable(v) == Voice and v._buses == self then return v end
  return self.byId[v]
end

--- b:request(bus [, priority]) -> ok, victim. priority defaults to the bus priority. ok is true when the
--- voice fits the bus budget. When the budget is full, ok is true and victim is the voice to drop (the oldest
--- of the lowest priority, if that priority is not above the new voice's); otherwise false, nil.
--- request changes nothing: drop the victim and admit the new voice yourself.
function Buses:request(bus, priority)
  local fn = "buses.request"
  local b = getBus(self, bus, fn)
  if priority ~= nil then finiteArg(priority, fn, "priority", 3) end
  priority = priority or b.priority
  if not b.budget or voiceCount(b) < b.budget then return true, nil end
  local victim
  for v in pairs(b.voices) do
    if not victim or v.priority < victim.priority
      or (v.priority == victim.priority and v.serial < victim.serial) then victim = v end
  end
  if victim and victim.priority <= priority then return true, victim end
  return false, nil
end

local function admitVoice(self, b, id, priority, info)
  self.serial = self.serial + 1
  local v = setmetatable({ bus = b.name, id = id, priority = priority or b.priority, serial = self.serial,
    info = info, _buses = self }, Voice)
  b.voices[v] = true
  if id ~= nil then self.byId[id] = v end
  return v
end

--- b:admit(bus, voice [, priority]) -> voice handle. Registers a voice on the bus without checking the budget.
--- voice is any id or table of yours (optional); the same value passed to b:release finds it again.
function Buses:admit(bus, voice, priority)
  local fn = "buses.admit"
  local b = getBus(self, bus, fn)
  if priority ~= nil then finiteArg(priority, fn, "priority", 3) end
  return admitVoice(self, b, voice, priority)
end

local function releaseVoice(self, v)
  if not v or v.done then return false end
  v.done = true
  local b = self.buses[v.bus]
  if b then b.voices[v] = nil end
  if v.id ~= nil and self.byId[v.id] == v then self.byId[v.id] = nil end
  return true
end

--- b:release(bus, voice) -> true if the voice was active. voice is the handle admit/begin returned, or the id
--- passed to admit.
function Buses:release(bus, voice)
  local fn = "buses.release"
  getBus(self, bus, fn)
  local v = findVoice(self, voice)
  if v and v.bus ~= bus then return false end
  return releaseVoice(self, v)
end

--- b:begin(bus [, priority [, voiceInfo]]) -> voice handle, or nil, "budget" when the budget refuses it.
--- Checks the budget like request; a victim is dropped (its release callback runs, see v:setRelease).
--- v.stole is the victim, if any. While the bus has active voices, its activity-driven logical ducks engage.
function Buses:begin(bus, priority, voiceInfo)
  local fn = "buses.begin"
  local ok, victim = self:request(bus, priority)
  if not ok then return nil, "budget" end
  if victim then victim:steal() end
  local b = self.buses[bus]
  if priority ~= nil then finiteArg(priority, fn, "priority", 3) end
  local v = admitVoice(self, b, nil, priority or b.priority, voiceInfo)
  v.stole = victim
  return v
end

--- b:finish(voice) -> true if it was active. voice is a handle from begin/admit or an id passed to admit.
function Buses:finish(voice)
  return releaseVoice(self, findVoice(self, voice))
end

--- v:finish() -> true if the voice was active.
function Voice:finish() return releaseVoice(self._buses, self) end
function Voice:isActive() return not self.done end
function Voice:getBus() return self.bus end
function Voice:getPriority() return self.priority end
function Voice:getId() return self.id end
--- v:setRelease(fn) -> v. fn(v) is called when a later voice steals this one, so its owner can stop the sound.
function Voice:setRelease(f)
  if type(f) ~= "function" then error("voice.setRelease: fn must be a function", 2) end
  self.onSteal = f
  return self
end
function Voice:getInfo() return self.info end

--- victim:steal() -> true if it was active. Drops a victim returned by request, calling its release callback.
function Voice:steal()
  local f = self.onSteal
  local r = releaseVoice(self._buses, self)
  if r and f then f(self) end
  return r
end

--- b:getVoices(bus) -> number of active voices on the bus.
function Buses:getVoices(bus) return voiceCount(getBus(self, bus, "buses.getVoices")) end

-- levels ---------------------------------------------------------------------------------------------------
local function measure(self, b)
  local proj = self.proj
  local sum, peak, cnt = 0, 0, 0
  for ch = 0, 1 do
    local ok, bb, nn = pcall(proj.scope, proj, b.m, 1024, ch)
    if ok and bb and nn and nn > 0 then
      for i = 0, nn - 1 do
        local v = bb[i]
        sum = sum + v * v
        if v < 0 then v = -v end
        if v > peak then peak = v end
      end
      cnt = cnt + nn
    end
  end
  local x
  if self.levelMode == "peak" then x = peak / FULL else x = cnt > 0 and math.sqrt(sum / cnt) / FULL or 0 end
  b.level = x
  b.levelDb = x > 0 and math.max(FLOOR_DB, linToDb(x)) or FLOOR_DB
end

-- update ---------------------------------------------------------------------------------------------------
local function advance(cur, goal, dt, attack, release, span)
  if cur == goal then return cur end
  span = math.max(0.001, math.abs(span))
  if goal < cur then
    if attack <= 0 then return goal end
    return math.max(goal, cur - span * dt / attack)
  end
  if release <= 0 then return goal end
  return math.min(goal, cur + span * dt / release)
end

--- b:update(dt) -> true, or nil, err on the first engine error since the last update.
function Buses:update(dt)
  local fn = "buses.update"
  dt = dt or 0
  if type(dt) ~= "number" or dt ~= dt then error(fn .. ": dt must be a number", 2) end
  if dt < 0 or dt == HUGE then dt = 0 end
  self.time = self.time + dt
  local proj = self.proj
  if proj:isClosed() then return nil, "buses: the project is closed" end

  for _, n in ipairs(self.order) do measure(self, self.buses[n]) end

  local busDuck, carveDuck = {}, {}
  for _, d in ipairs(self.ducks) do
    if d.mode ~= "sidechain" and d.enabled ~= false then
      local src = self.buses[d.source]
      local level = 0
      for i = #d.pulses, 1, -1 do
        local p = d.pulses[i]
        p.left = p.left - dt
        if p.left <= EPS_TIME then table.remove(d.pulses, i) end
      end
      local amount, attack, release = d.amount, d.attack, d.release
      local active = false
      if d.mode == "logical" then
        local act = voiceCount(src) > 0
        local holds, pulses = d.holds, d.pulses
        active = #holds > 0 or #pulses > 0 or act
        if active then
          local bestAmt, newestSeq, newestOver = nil, -1, nil
          local function consider(list)
            for _, h in ipairs(list) do
              local ov = h.over
              local a = (ov and ov.amount ~= nil) and ov.amount or d.amount
              if bestAmt == nil or a < bestAmt then bestAmt = a end
              if (h.seq or 0) > newestSeq then newestSeq = h.seq or 0; newestOver = ov end
            end
          end
          consider(holds)
          consider(pulses)
          if act then
            if bestAmt == nil or d.amount < bestAmt then bestAmt = d.amount end
          end
          amount = bestAmt ~= nil and bestAmt or d.amount
          local hold = d.hold
          if newestOver then
            if newestOver.attack ~= nil then attack = newestOver.attack end
            if newestOver.release ~= nil then release = newestOver.release end
            if newestOver.hold ~= nil then hold = newestOver.hold end
          end
          d.lastAmount, d.lastAttack, d.lastRelease, d.lastHold = amount, attack, release, hold
          d.engaged = true
          d.holdLeft = hold
          level = 1
        else
          amount = d.lastAmount ~= nil and d.lastAmount or d.amount
          attack = d.lastAttack ~= nil and d.lastAttack or d.attack
          release = d.lastRelease ~= nil and d.lastRelease or d.release
          if d.engaged then d.engaged = false end
          if d.holdLeft > EPS_TIME then
            d.holdLeft = d.holdLeft - dt
            if d.holdLeft > EPS_TIME then
              level = 1
            else
              d.holdLeft = 0
              level = 0
            end
          else
            level = 0
          end
        end
      else
        local over = src.levelDb - d.threshold
        level = over > 0 and math.min(1, over / d.knee) or 0
      end
      local goal = amount * level
      d.cur = advance(d.cur, goal, dt, attack, release, amount)
      if d.mode == "logical" and not active and level == 0 and d.cur == 0 then
        d.lastAmount, d.lastAttack, d.lastRelease, d.lastHold = nil, nil, nil, nil
      end
      for _, t in ipairs(d.targets) do
        local amt = d.cur
        if t.amount ~= nil then amt = amount ~= 0 and d.cur * (t.amount / amount) or 0 end
        if t.carve then
          local k = t.carve.key
          if carveDuck[k] == nil or amt < carveDuck[k] then carveDuck[k] = amt end
        else
          if busDuck[t.bus] == nil or amt < busDuck[t.bus] then busDuck[t.bus] = amt end
        end
      end
    end
  end

  local anySolo = false
  for _, n in ipairs(self.order) do if self.buses[n].solo then anySolo = true; break end end

  for _, n in ipairs(self.order) do
    local b = self.buses[n]
    if b.fade then
      local f = b.fade
      f.t = f.t + dt
      local p = math.min(1, f.t / f.dur)
      local c = curveAt(f.curve, p)
      if f.lin then
        local a, z = dbToLin(f.from), dbToLin(f.to)
        local g = a + (z - a) * c
        b.gain = g > 0 and linToDb(g) or -HUGE
      else
        b.gain = f.from + (f.to - f.from) * c
      end
      if p >= 1 then b.gain = f.to; b.fade = nil end
    end
    b.gainNow = b.gain
    if b.muteFade then
      local f = b.muteFade
      f.t = f.t + dt
      local p = math.min(1, f.t / f.dur)
      b.muteMix = f.from + (f.to - f.from) * p
      if p >= 1 then b.muteFade = nil end
    end
    b.duckDb = busDuck[n] or 0
    local soloSilenced = anySolo and not b.solo
    b.silenced = b.mute or soloSilenced
    local g = dbToLin(b.gain + b.duckDb) * (1 - b.muteMix)
    if soloSilenced then g = 0 end
    if b.gain + b.duckDb <= FLOOR_DB then g = 0 end
    b.effectiveDb = g > 0 and linToDb(g) or -HUGE
    local r = gainToReal(b.desc, g)
    if r ~= b.written then
      local ok, err = writeReal(proj, b.m, b.desc.c, r)
      if ok then b.written = r else fail(self, "buses: " .. tostring(err)) end
    end
  end

  for _, k in ipairs(self.carveOrder) do
    local cv = self.carves[k]
    cv.duckDb = carveDuck[k] or 0
    local r = bandToReal(cv, cv.duckDb)
    if r ~= cv.written then
      local ok, err = writeReal(proj, cv.m, cv.desc.c, r)
      if ok then cv.written = r else fail(self, "buses: " .. tostring(err)) end
    end
  end

  local err = self.err
  self.err = nil
  if err then return nil, err end
  return true
end

-- telemetry ------------------------------------------------------------------------------------------------
--- b:getLevel(bus) -> linear 0..1 (RMS or peak, as opts.level), dBFS. Measured at the last update.
function Buses:getLevel(bus)
  local b = getBus(self, bus, "buses.getLevel")
  return b.level, b.levelDb
end

--- b:getDuck(bus) -> current duck on the bus gain in dB (<= 0).
function Buses:getDuck(bus) return getBus(self, bus, "buses.getDuck").duckDb end

--- b:getState() -> { [bus] = { gain, effectiveDb, mute, solo, silenced, level, levelDb, duckDb, carve,
--- voices, budget, priority, module } }. carve lists the band targets reported for that bus:
--- { module, ctl, duckDb }.
function Buses:getState()
  local out = {}
  for _, n in ipairs(self.order) do
    local b = self.buses[n]
    local st = { gain = b.gainNow, effectiveDb = b.effectiveDb, mute = b.mute, solo = b.solo,
      silenced = b.silenced or false, level = b.level, levelDb = b.levelDb, duckDb = b.duckDb,
      voices = voiceCount(b), budget = b.budget, priority = b.priority, module = b.m, carve = {} }
    for _, k in ipairs(self.carveOrder) do
      local cv = self.carves[k]
      if cv.bus == n then st.carve[#st.carve + 1] = { module = cv.module, ctl = cv.ctl, duckDb = cv.duckDb } end
    end
    out[n] = st
  end
  return out
end

--- b:getDucks() -> array of { source, mode, amount, current, targets, enabled, compressor, sidechainInput }
--- in definition order.
function Buses:getDucks()
  local out = {}
  for i, d in ipairs(self.ducks) do
    local ts = {}
    for j, t in ipairs(d.targets) do
      ts[j] = t.carve and { bus = t.bus, module = t.carve.module, ctl = t.carve.ctl } or t.bus
    end
    out[i] = { source = d.source, mode = d.mode, amount = d.amount, current = d.cur, targets = ts,
      enabled = d.enabled ~= false, compressor = d.comp, sidechainInput = d.scIndex }
  end
  return out
end

--- b:removeDuck(duck) -> true if it was defined until now. Turns the duck off (a side-chain duck disconnects
--- its source and raises the threshold) and forgets it, for data packs that reload duck definitions. A
--- Compressor that defineDuck inserted stays in the graph.
function Buses:removeDuck(d)
  local fn = "buses.removeDuck"
  if type(d) ~= "table" or not MODES[d.mode] or d.cur == nil then error(fn .. ": duck must be a duck from defineDuck", 2) end
  for i, x in ipairs(self.ducks) do
    if x == d then
      self:setDuckEnabled(d, false)
      table.remove(self.ducks, i)
      return true
    end
  end
  return false
end

--- b:configure(name, opts) -> name. Changes budget (voices, or false for no limit) and/or priority of a bus
--- without redefining it, so a built bus is not built again. For data packs that reload definitions.
function Buses:configure(name, opts)
  local fn = "buses.configure"
  local b = getBus(self, name, fn)
  opts = tableArg(opts, fn, "opts", 2)
  unknownKeys(opts, { budget = true, priority = true }, "opts", fn, 2)
  if opts.budget ~= nil then
    if opts.budget == false then b.budget = nil
    else intArg(opts.budget, fn, "opts.budget", 0, nil, 3); b.budget = opts.budget end
  end
  if opts.priority ~= nil then finiteArg(opts.priority, fn, "opts.priority", 3); b.priority = opts.priority end
  return name
end

--- b:setDuckEnabled(duck, on) -> on. Turns a duck off or on. A duck that is off does not lower its targets,
--- and turning a logical or level duck off resets its envelope and hold timers so re-enabling it starts clean.
--- For a side-chain duck, off raises the threshold, disconnects the source and clears Side-chain input; on
--- reconnects the source, selects its slot and restores the threshold.
function Buses:setDuckEnabled(d, on)
  local fn = "buses.setDuckEnabled"
  if type(d) ~= "table" or not MODES[d.mode] or d.cur == nil then error(fn .. ": duck must be a duck from defineDuck", 2) end
  local en = on and true or false
  d.enabled = en
  if d.mode == "sidechain" then
    self:_applySidechain(d)
  elseif not en then
    d.cur = 0
    d.engaged = false
    d.holdLeft = 0
    d.pulses = {}
    d.holds = {}
    d.lastAmount, d.lastAttack, d.lastRelease, d.lastHold = nil, nil, nil, nil
  end
  return d.enabled
end

function Buses:_applySidechain(d)
  local proj = self.proj
  if proj:isClosed() then return end
  local src = self.buses[d.source].m
  if not d.enabled then
    -- Raise the threshold first so the Compressor never self-compresses the target while disconnecting.
    local ok, err = proj:ctl(d.comp, "Threshold", 512, { scaled = 0 })
    if ok == nil then fail(self, err) end
    if connected(proj, src, d.comp) then pcall(proj.disconnect, proj, src, d.comp) end
    local ok2, err2 = proj:ctl(d.comp, "Side-chain input", 0, { scaled = 0 })
    if ok2 == nil then fail(self, err2) end
  else
    -- Connect and select the side-chain slot BEFORE lowering the threshold, avoiding a self-compression blip.
    if not connected(proj, src, d.comp) then pcall(proj.connect, proj, src, d.comp) end
    d.scIndex = self:_sidechainIndex(d.comp, src) or d.scIndex
    local ok, err = proj:ctl(d.comp, "Side-chain input", d.scIndex, { scaled = 0 })
    if ok == nil then fail(self, err) end
    local ok0, err0 = proj:ctl(d.comp, "Threshold", d.threshold, { scaled = 0 })
    if ok0 == nil then fail(self, err0) end
  end
end

--- b:setSidechain(duck, opts): change threshold, slope, attack, release or peakMode of a side-chain duck.
function Buses:setSidechain(d, opts)
  local fn = "buses.setSidechain"
  if type(d) ~= "table" or d.mode ~= "sidechain" then error(fn .. ": duck must be a sidechain duck", 2) end
  opts = tableArg(opts, fn, "opts", 2)
  unknownKeys(opts, { threshold = true, slope = true, attack = true, release = true, peakMode = true }, "opts", fn, 2)
  local map = { threshold = "Threshold", slope = "Slope", attack = "Attack", release = "Release", peakMode = "Mode" }
  for k, ctl in pairs(map) do
    if opts[k] ~= nil then
      local ok, err = self.proj:ctl(d.comp, ctl, opts[k], { scaled = 0 })
      if ok == nil then return nil, err end
      if k == "threshold" then
        d.threshold = opts[k]
        if not d.enabled then self.proj:ctl(d.comp, "Threshold", 512, { scaled = 0 }) end
      elseif k == "slope" then d.slope = opts[k] end
    end
  end
  return true
end

return buses

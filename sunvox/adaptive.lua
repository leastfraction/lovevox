--- Adaptive music manager for lovevox (v1.4 E5): named states, crossfaded layers,
--- quantized or immediate state switching, stingers, musical key tracking, and radio/space following.
--- require("sunvox.adaptive") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.adaptive") attaches to require("lib.sunvox") instead.
--
-- States map named moods/sections ("ambient", "pulse", "dream") to layer target gains, optional
-- macros, and optional stingers (a cue name or callback). Switching with setState(name, opts) can
-- happen immediately or on the next "beat" / "bar" boundary via sunvox/clock; calling setState again
-- while a quantized switch is pending cleanly cancels the earlier switch (generation-guarded).
--
-- followRadio(radio, opts) polls a sunvox/roaming radio: it tracks signal_clarity to duck opted-in
-- layers (thinWithRadio > 0) while leaving other layers untouched, and shifts the musical key when
-- a station locks above keyThreshold. followSpace(space, opts) follows space:getAcoustics().key.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.adaptive$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local rangeArg, finiteArg = A.rangeArg, A.finiteArg

local adaptive = {}
local Adaptive = {}
Adaptive.__index = Adaptive

local function show(v)
  if type(v) == "string" then return ("%q"):format(v) end
  return tostring(v)
end
local function clamp(v, lo, hi)
  if v < lo then return lo elseif v > hi then return hi end
  return v
end
local function idArg(v, what, fn, level)
  if type(v) ~= "string" or v == "" then
    error(fn .. ": " .. what .. " must be a non-empty string, got " .. show(v), level or 3)
  end
  return v
end
local function checkKeys(t, allowed, fn, what, level)
  if type(t) ~= "table" then
    error(fn .. ": " .. what .. " must be a table, got " .. show(t), level or 3)
  end
  local bad = {}
  for k in pairs(t) do
    if not allowed[k] then bad[#bad + 1] = tostring(k) end
  end
  if #bad > 0 then
    table.sort(bad)
    local ok = {}
    for k in pairs(allowed) do ok[#ok + 1] = k end
    table.sort(ok)
    error(fn .. ": unknown " .. what .. " key " .. table.concat(bad, ", ")
      .. ". Valid keys: " .. table.concat(ok, ", "), level or 3)
  end
end
local function hasFn(o, f) return type(o) == "table" and type(o[f]) == "function" end

local QUANTIZE_MODES = { immediate = true, beat = true, bar = true }
local function checkQuantize(v, fn, what, level)
  if v == nil then return nil end
  if not QUANTIZE_MODES[v] then
    error(fn .. ": " .. what .. ' must be "immediate", "beat", or "bar", got ' .. show(v), level or 3)
  end
  return v
end

local NOTE_PC = {
  C = 0, D = 2, E = 4, F = 5, G = 7, A = 9, B = 11,
}

local function resolveScaleName(name, musicMod)
  if not name or name == "" then return "major" end
  local low = name:lower():gsub("[%s_%-]+", "")
  if low == "maj" or low == "major" then return "major" end
  if low == "m" or low == "min" or low == "minor" then return "minor" end
  local scales = musicMod and musicMod.SCALES or {}
  if scales[name] then return name end
  for k in pairs(scales) do
    if k:lower() == low then return k end
  end
  return nil
end

local function copyArray(t)
  if type(t) ~= "table" then return nil end
  local o = {}
  for i = 1, #t do o[i] = t[i] end
  return o
end

--- adaptive.parseKey(key, musicMod) -> { raw, root, rootNote, rootPc, scale, mode, notes }.
--- Parses key strings like "D", "Am", "F#m", "Bb", "D major", "C# dorian", or a table
--- { root = "D", scale = "minor" }.
function adaptive.parseKey(key, musicMod)
  local fn = "adaptive.parseKey"
  musicMod = musicMod or require(parentName .. ".music")
  if type(key) == "string" then
    local trimmed = key:match("^%s*(.-)%s*$")
    if trimmed == "" then
      error(fn .. ": key string cannot be empty", 2)
    end
    local letter, acc, oct, rest = trimmed:match("^([A-Ga-g])([#b]?)(%d?)%s*(.*)$")
    if not letter then
      error(fn .. ": invalid key " .. show(key), 2)
    end
    local up = letter:upper()
    local pc = NOTE_PC[up]
    if acc == "#" then pc = (pc + 1) % 12
    elseif acc == "b" then pc = (pc - 1) % 12 end
    local scale = resolveScaleName(rest, musicMod)
    if not scale then
      error(fn .. ": unknown scale/mode " .. show(rest) .. " in key " .. show(key), 2)
    end
    local root = up .. acc
    local octave = (oct ~= "" and tonumber(oct)) or 4
    local rootNote = root .. tostring(octave)
    local steps = musicMod.SCALES and musicMod.SCALES[scale]
    return {
      raw = trimmed,
      root = root,
      rootNote = rootNote,
      rootPc = pc,
      scale = scale,
      mode = scale,
      notes = copyArray(steps),
    }
  elseif type(key) == "table" then
    local rawRoot = key.root
    if type(rawRoot) ~= "string" or rawRoot == "" then
      error(fn .. ": key.root must be a non-empty note name string, got " .. show(rawRoot), 2)
    end
    local letter, acc, oct = rawRoot:match("^%s*([A-Ga-g])([#b]?)(%d?)%s*$")
    if not letter then
      error(fn .. ": invalid key.root " .. show(rawRoot), 2)
    end
    local up = letter:upper()
    local pc = NOTE_PC[up]
    if acc == "#" then pc = (pc + 1) % 12
    elseif acc == "b" then pc = (pc - 1) % 12 end
    local scaleName = key.scale or key.mode or "major"
    if type(scaleName) ~= "string" then
      error(fn .. ": key.scale must be a string, got " .. show(scaleName), 2)
    end
    local scale = resolveScaleName(scaleName, musicMod)
    if not scale then
      error(fn .. ": unknown scale/mode " .. show(scaleName), 2)
    end
    local root = up .. acc
    local octave = (oct ~= "" and tonumber(oct)) or 4
    local rootNote = root .. tostring(octave)
    local raw = key.raw or (scale == "major" and root or (scale == "minor" and (root .. "m") or (root .. " " .. scale)))
    local steps = musicMod.SCALES and musicMod.SCALES[scale]
    return {
      raw = raw,
      root = root,
      rootNote = rootNote,
      rootPc = pc,
      scale = scale,
      mode = scale,
      notes = copyArray(steps),
    }
  else
    error(fn .. ": key must be a string or table, got " .. show(key), 2)
  end
end

local function sameKey(a, b)
  if a == b then return true end
  if not a or not b then return false end
  return a.rootPc == b.rootPc and a.scale == b.scale and a.root == b.root
end

local function cloneKey(k)
  if not k then return nil end
  return {
    raw = k.raw,
    root = k.root,
    rootNote = k.rootNote,
    rootPc = k.rootPc,
    scale = k.scale,
    mode = k.mode,
    notes = copyArray(k.notes),
  }
end

-- ---------------------------------------------------------------------------------------------------------
-- Target compilation & writing
-- ---------------------------------------------------------------------------------------------------------
local TARGET_KEYS = {
  module = true, ctl = true, min = true, max = true, units = true, scaled = true,
  macro = true, onUpdate = true,
}

local function compileTarget(am, spec, fn, what)
  if type(spec) == "function" then
    return { kind = "fn", fn = spec }
  end
  checkKeys(spec, TARGET_KEYS, fn, what, 3)
  if spec.onUpdate ~= nil then
    if type(spec.onUpdate) ~= "function" then
      error(fn .. ": " .. what .. ".onUpdate must be a function", 3)
    end
    return { kind = "fn", fn = spec.onUpdate }
  end
  if spec.macro ~= nil then
    idArg(spec.macro, what .. ".macro", fn, 3)
    if not am.macros then
      error(fn .. ": " .. what .. " uses macro " .. show(spec.macro) .. " but no macros passed to adaptive.new", 3)
    end
    local lo = spec.min ~= nil and finiteArg(spec.min, fn, what .. ".min", 4) or 0
    local hi = spec.max ~= nil and finiteArg(spec.max, fn, what .. ".max", 4) or 1
    return { kind = "macro", macro = spec.macro, lo = lo, hi = hi, written = nil }
  end
  if spec.module ~= nil then
    if not am.proj then
      error(fn .. ": " .. what .. " uses a SunVox module but proj is nil", 3)
    end
    local okm, m = pcall(am.proj.module, am.proj, spec.module)
    if not okm then error(fn .. ": " .. what .. ": " .. tostring(m), 3) end
    -- LV50: an omitted ctl selects the controller named Volume, not controller 1 (Balance on an Amplifier).
    local ctlArg = spec.ctl
    if ctlArg == nil then ctlArg = "Volume" end
    local okc, info = pcall(am.proj.ctlInfo, am.proj, m, ctlArg)
    if not okc then error(fn .. ": " .. what .. ": " .. tostring(info), 3) end
    if spec.scaled ~= nil and spec.scaled ~= "norm" and spec.scaled ~= "real" then
      error(fn .. ": " .. what .. '.scaled must be "norm" or "real"', 3)
    end
    local unitMod = nil
    if spec.units ~= nil then
      if type(spec.units) ~= "string" then
        error(fn .. ": " .. what .. ".units must be a string", 3)
      end
      unitMod = am._units or require(parentName .. ".units")
      am._units = unitMod
      local valid = unitMod.getUnits(am.proj, m, info.index)
      local known = false
      for _, u in ipairs(valid) do if u == spec.units then known = true end end
      if not known then
        error(fn .. ": " .. what .. ".units " .. show(spec.units) .. " is not available for '" .. info.name .. "'. Valid units: " .. table.concat(valid, ", "), 3)
      end
    end
    local isAmpVol = am.proj:getModuleType(m) == "Amplifier" and info.name == "Volume"
    -- LV42: ranges are in the declared unit. In dB, gain 0 is silence and gain 1 is unity (0 dB).
    local defaultLo, defaultHi
    if spec.units == "db" then
      defaultLo, defaultHi = -math.huge, 0
    elseif spec.scaled == "norm" then
      defaultLo, defaultHi = 0, 1
    elseif isAmpVol then
      defaultLo, defaultHi = 0, 256
    else
      defaultLo, defaultHi = info.min, info.max
    end
    local lo = spec.min ~= nil and finiteArg(spec.min, fn, what .. ".min", 4) or defaultLo
    local hi = spec.max ~= nil and finiteArg(spec.max, fn, what .. ".max", 4) or defaultHi
    return {
      kind = "ctl",
      module = m,
      ctl = info.index,
      lo = lo,
      hi = hi,
      cmin = math.min(info.min, info.max),
      cmax = math.max(info.min, info.max),
      units = spec.units,
      unitMod = unitMod,
      scaled = spec.scaled,
      written = nil,
    }
  end
  error(fn .. ": " .. what .. " must specify module, macro, or onUpdate", 3)
end

local function writeTarget(am, t, gain, layerView)
  local x = clamp(gain, 0, 1)
  if t.kind == "fn" then
    t.fn(x, layerView)
    return
  elseif t.kind == "macro" then
    local v = t.lo + (t.hi - t.lo) * x
    if t.written == v then return true end
    t.written = v
    am.macros:set(t.macro, v)
    return true
  elseif t.kind == "ctl" then
    local raw = t.lo + (t.hi - t.lo) * x
    if t.units == "db" then
      -- LV42: gain is a linear amplitude. Silence at 0; otherwise hi dB plus the amplitude in dB.
      raw = x <= 0 and -math.huge or t.hi + 20 * math.log(x) / math.log(10)
      if t.lo ~= -math.huge and raw < t.lo then raw = t.lo end
    end
    local v
    if t.units then
      v = t.unitMod.toReal(am.proj, t.module, t.ctl, raw, t.units)
    elseif t.scaled == "norm" then
      v = math.floor(t.cmin + (t.cmax - t.cmin) * clamp(raw, 0, 1) + 0.5)
    else
      v = math.floor(raw + 0.5)
    end
    v = clamp(v, t.cmin, t.cmax)
    if t.written == v and not t.dirty then return true end
    local ok = am.proj:setBase(t.module, t.ctl, v, { scaled = 0 })
    if ok == nil then
      t.dirty = true
      t.tries = (t.tries or 0) + 1
      if t.tries >= 8 then t.dirty = nil end
      return false
    end
    t.written, t.dirty, t.tries = v, nil, 0
    return true
  end
  return true
end

-- ---------------------------------------------------------------------------------------------------------
-- Constructor
-- ---------------------------------------------------------------------------------------------------------
local NEW_KEYS = {
  clock = true, macros = true, cues = true, music = true,
  defaultFade = true, defaultQuantize = true,
  onKeyChange = true, onStateChange = true,
}

--- adaptive.new(proj, opts) -> Adaptive.
function adaptive.new(proj, opts)
  local fn = "adaptive.new"
  if proj ~= nil and (type(proj) ~= "table" or type(proj.ctlInfo) ~= "function") then
    error(fn .. ": proj must be a sunvox Project or nil, got " .. show(proj), 2)
  end
  if opts == nil then opts = {} end
  checkKeys(opts, NEW_KEYS, fn, "opts", 3)
  if opts.clock ~= nil and not hasFn(opts.clock, "quantize") then
    error(fn .. ": clock does not look like a sunvox.clock object (no quantize)", 2)
  end
  if opts.macros ~= nil and not hasFn(opts.macros, "set") then
    error(fn .. ": macros does not look like a sunvox.macros object (no set)", 2)
  end
  if opts.cues ~= nil and not hasFn(opts.cues, "fire") then
    error(fn .. ": cues does not look like a sunvox.cues object (no fire)", 2)
  end
  if opts.music ~= nil and (type(opts.music) ~= "table" or type(opts.music.SCALES) ~= "table") then
    error(fn .. ": music does not look like a sunvox.music module", 2)
  end
  local defaultFade = opts.defaultFade == nil and 0.6 or rangeArg(opts.defaultFade, fn, "defaultFade", 0, nil, 3)
  local defaultQuantize = checkQuantize(opts.defaultQuantize, fn, "defaultQuantize", 3)
    or (opts.clock and "bar" or "immediate")
  if opts.onKeyChange ~= nil and type(opts.onKeyChange) ~= "function" then
    error(fn .. ": onKeyChange must be a function", 2)
  end
  if opts.onStateChange ~= nil and type(opts.onStateChange) ~= "function" then
    error(fn .. ": onStateChange must be a function", 2)
  end

  local musicMod = opts.music or require(parentName .. ".music")

  return setmetatable({
    proj = proj,
    clock = opts.clock,
    macros = opts.macros,
    cues = opts.cues,
    music = musicMod,
    defaultFade = defaultFade,
    defaultQuantize = defaultQuantize,
    onKeyChange = opts.onKeyChange,
    onStateChange = opts.onStateChange,
    layers = {},
    layerOrder = {},
    states = {},
    stateOrder = {},
    currentState = nil,
    pendingState = nil,
    _pendingGen = 0,
    _pendingHandle = nil,
    key = nil,
    _pendingKeyGen = 0,
    _pendingKeyHandle = nil,
    _pendingKey = nil,
    radio = nil,
    radioOpts = nil,
    radioClarity = 0,
    radioStation = nil,
    space = nil,
    spaceOpts = nil,
    time = 0,
    updates = 0,
  }, Adaptive)
end

-- ---------------------------------------------------------------------------------------------------------
-- Layers
-- ---------------------------------------------------------------------------------------------------------
local LAYER_KEYS = {
  module = true, ctl = true, min = true, max = true, units = true, scaled = true,
  targets = true, macro = true, gain = true, fade = true, thinWithRadio = true,
  onUpdate = true, onKeyChange = true, data = true,
}

local function layerView(l)
  return {
    id = l.id,
    gain = l.gain,
    targetGain = l.targetGain,
    effectiveGain = l.effectiveGain,
    thinWithRadio = l.thinWithRadio,
    fade = l.fade,
    fading = l.fading,
    data = l.data,
  }
end

local function applyLayer(am, l, force)
  local eff = clamp(l.gain * (1 - l.thinWithRadio * am.radioClarity), 0, 1)
  local dirty = false
  for _, t in ipairs(l.targets) do if t.dirty then dirty = true end end
  local changed = force or dirty or l.effectiveGain == nil or math.abs(eff - l.effectiveGain) > 1e-7
  if not changed then return end
  local view = layerView(l)
  local accepted = true
  for _, t in ipairs(l.targets) do
    if writeTarget(am, t, eff, view) == false then accepted = false end
  end
  -- LV35: remember the gain as applied only when every controller write was accepted.
  if accepted then l.effectiveGain = eff else l.effectiveGain = nil end
  if l.macro then
    am.macros:set(l.macro, eff)
  end
  if l.onUpdate then
    l.onUpdate(eff, view)
  end
end

--- am:addLayer(id, spec) -> layer view.
function Adaptive:addLayer(id, spec)
  local fn = "adaptive:addLayer"
  idArg(id, "id", fn, 3)
  if self.layers[id] then
    error(fn .. ": layer " .. show(id) .. " already exists", 2)
  end
  if spec == nil then spec = {} end
  checkKeys(spec, LAYER_KEYS, fn, "spec", 3)

  local gain = spec.gain == nil and 0 or rangeArg(spec.gain, fn, "gain", 0, 1, 3)
  local fade = spec.fade ~= nil and rangeArg(spec.fade, fn, "fade", 0, nil, 3) or nil
  local thin = spec.thinWithRadio == nil and 0 or rangeArg(spec.thinWithRadio, fn, "thinWithRadio", 0, 1, 3)
  if spec.onUpdate ~= nil and type(spec.onUpdate) ~= "function" then
    error(fn .. ": onUpdate must be a function", 2)
  end
  if spec.onKeyChange ~= nil and type(spec.onKeyChange) ~= "function" then
    error(fn .. ": onKeyChange must be a function", 2)
  end
  if spec.macro ~= nil then
    idArg(spec.macro, "macro", fn, 3)
    if not self.macros then
      error(fn .. ": macro " .. show(spec.macro) .. " requires macros in adaptive.new", 2)
    end
  end

  local targets = {}
  if spec.module ~= nil then
    targets[#targets + 1] = compileTarget(self, {
      module = spec.module, ctl = spec.ctl, min = spec.min, max = spec.max,
      units = spec.units, scaled = spec.scaled,
    }, fn, "layer")
  end
  if spec.targets ~= nil then
    if type(spec.targets) ~= "table" then
      error(fn .. ": targets must be a list of target specs or functions", 2)
    end
    for i, ts in ipairs(spec.targets) do
      targets[#targets + 1] = compileTarget(self, ts, fn, "targets[" .. i .. "]")
    end
  end

  local layer = {
    id = id,
    gain = gain,
    startGain = gain,
    targetGain = gain,
    effectiveGain = nil,
    fade = fade,
    fadeTime = 0,
    fadeElapsed = 0,
    fading = false,
    thinWithRadio = thin,
    targets = targets,
    macro = spec.macro,
    onUpdate = spec.onUpdate,
    onKeyChange = spec.onKeyChange,
    data = spec.data,
  }
  self.layers[id] = layer
  self.layerOrder[#self.layerOrder + 1] = id
  local ok, err = pcall(applyLayer, self, layer, true)
  if not ok then
    self.layers[id] = nil
    for i, lid in ipairs(self.layerOrder) do if lid == id then table.remove(self.layerOrder, i); break end end
    error(err, 0)
  end
  local view = layerView(layer)
  return view
end

--- am:removeLayer(id) -> true if removed, false if absent.
function Adaptive:removeLayer(id)
  local fn = "adaptive:removeLayer"
  idArg(id, "id", fn, 3)
  if not self.layers[id] then return false end
  self.layers[id] = nil
  for i = 1, #self.layerOrder do
    if self.layerOrder[i] == id then
      table.remove(self.layerOrder, i)
      break
    end
  end
  return true
end

--- am:getLayer(id) -> layer view or nil.
function Adaptive:getLayer(id)
  local fn = "adaptive:getLayer"
  idArg(id, "id", fn, 3)
  local l = self.layers[id]
  if not l then return nil end
  local view = layerView(l)
  return view
end

local function startLayerFade(am, l, target, fade)
  target = clamp(target, 0, 1)
  if fade <= 0 or math.abs(target - l.gain) < 1e-7 then
    l.gain = target
    l.startGain = target
    l.targetGain = target
    l.fadeTime = 0
    l.fadeElapsed = 0
    l.fading = false
    applyLayer(am, l, false)
  else
    l.startGain = l.gain
    l.targetGain = target
    l.fadeTime = fade
    l.fadeElapsed = 0
    l.fading = true
  end
end

--- am:setLayerGain(id, gain, fade) -> layer view.
function Adaptive:setLayerGain(id, gain, fade)
  local fn = "adaptive:setLayerGain"
  idArg(id, "id", fn, 3)
  local l = self.layers[id]
  if not l then error(fn .. ": unknown layer " .. show(id), 2) end
  gain = rangeArg(gain, fn, "gain", 0, 1, 3)
  local f = fade ~= nil and rangeArg(fade, fn, "fade", 0, nil, 3) or (l.fade or self.defaultFade)
  startLayerFade(self, l, gain, f)
  local view = layerView(l)
  return view
end

-- ---------------------------------------------------------------------------------------------------------
-- States
-- ---------------------------------------------------------------------------------------------------------
local STATE_KEYS = {
  layers = true, keepOthers = true, macros = true, stinger = true,
  fade = true, quantize = true, onEnter = true, onLeave = true, data = true,
}

--- am:addState(name, spec) -> am.
function Adaptive:addState(name, spec)
  local fn = "adaptive:addState"
  idArg(name, "name", fn, 3)
  if self.states[name] then
    error(fn .. ": state " .. show(name) .. " already exists", 2)
  end
  if spec == nil then spec = {} end
  checkKeys(spec, STATE_KEYS, fn, "spec", 3)

  local layers = {}
  if spec.layers ~= nil then
    if type(spec.layers) ~= "table" then
      error(fn .. ": layers must be a table of { layerId = gain }", 2)
    end
    for k, v in pairs(spec.layers) do
      idArg(k, "layer id", fn, 3)
      layers[k] = rangeArg(v, fn, "layers[" .. show(k) .. "]", 0, 1, 3)
    end
  end

  local macros = nil
  if spec.macros ~= nil then
    if type(spec.macros) ~= "table" then
      error(fn .. ": macros must be a table of { macroName = value }", 2)
    end
    if not self.macros then
      error(fn .. ": state macros requires macros in adaptive.new", 2)
    end
    macros = {}
    for k, v in pairs(spec.macros) do
      idArg(k, "macro name", fn, 3)
      macros[k] = finiteArg(v, fn, "macros[" .. show(k) .. "]", 3)
    end
  end

  if spec.stinger ~= nil and type(spec.stinger) ~= "string" and type(spec.stinger) ~= "function" then
    error(fn .. ": stinger must be a cue name string or function", 2)
  end
  if type(spec.stinger) == "string" and not self.cues then
    error(fn .. ": string stinger " .. show(spec.stinger) .. " requires cues in adaptive.new", 2)
  end
  local fade = spec.fade ~= nil and rangeArg(spec.fade, fn, "fade", 0, nil, 3) or nil
  local quantize = checkQuantize(spec.quantize, fn, "quantize", 3)
  if spec.onEnter ~= nil and type(spec.onEnter) ~= "function" then
    error(fn .. ": onEnter must be a function", 2)
  end
  if spec.onLeave ~= nil and type(spec.onLeave) ~= "function" then
    error(fn .. ": onLeave must be a function", 2)
  end
  if spec.keepOthers ~= nil and type(spec.keepOthers) ~= "boolean" then
    error(fn .. ": keepOthers must be a boolean", 2)
  end

  self.states[name] = {
    name = name,
    layers = layers,
    keepOthers = spec.keepOthers == true,
    macros = macros,
    stinger = spec.stinger,
    fade = fade,
    quantize = quantize,
    onEnter = spec.onEnter,
    onLeave = spec.onLeave,
    data = spec.data,
  }
  self.stateOrder[#self.stateOrder + 1] = name
  return self
end

--- am:removeState(name) -> true if removed, false if absent.
function Adaptive:removeState(name)
  local fn = "adaptive:removeState"
  idArg(name, "name", fn, 3)
  if not self.states[name] then return false end
  self.states[name] = nil
  for i = 1, #self.stateOrder do
    if self.stateOrder[i] == name then
      table.remove(self.stateOrder, i)
      break
    end
  end
  if self.pendingState == name then
    self:_cancelPendingState()
  end
  if self.currentState == name then
    self.currentState = nil
  end
  return true
end

function Adaptive:getState() return self.currentState end
function Adaptive:getPendingState() return self.pendingState end

function Adaptive:_cancelPendingState()
  self._pendingGen = self._pendingGen + 1
  if self._pendingHandle and self.clock then
    pcall(self.clock.cancel, self.clock, self._pendingHandle)
  end
  self._pendingHandle = nil
  self.pendingState = nil
end

function Adaptive:_applyState(name, opts)
  local st = self.states[name]
  if not st then return end
  local prev = self.currentState
  local old = prev and self.states[prev] or nil
  if old and old.onLeave and prev ~= name then
    old.onLeave(name, self)
  end
  self.currentState = name
  self.pendingState = nil
  self._pendingHandle = nil

  local optFade = opts and opts.fade or nil
  for _, lid in ipairs(self.layerOrder) do
    local l = self.layers[lid]
    local target = st.layers[lid]
    if target ~= nil then
      local f = optFade ~= nil and optFade or (l.fade ~= nil and l.fade or (st.fade ~= nil and st.fade or self.defaultFade))
      startLayerFade(self, l, target, f)
    elseif not st.keepOthers then
      local f = optFade ~= nil and optFade or (l.fade ~= nil and l.fade or (st.fade ~= nil and st.fade or self.defaultFade))
      startLayerFade(self, l, 0, f)
    end
  end

  if st.macros and self.macros then
    local mf = optFade ~= nil and optFade or (st.fade ~= nil and st.fade or self.defaultFade)
    for k, v in pairs(st.macros) do
      self.macros:set(k, v, mf > 0 and mf or nil)
    end
  end

  local stinger = st.stinger
  if opts and opts.stinger ~= nil then
    stinger = opts.stinger == false and nil or opts.stinger
  end
  if type(stinger) == "string" and self.cues then
    self.cues:fire(stinger)
  elseif type(stinger) == "function" then
    stinger(prev, name, self)
  end

  if st.onEnter then
    st.onEnter(prev, self)
  end
  if self.onStateChange then
    self.onStateChange(prev, name, self)
  end
end

local SET_STATE_KEYS = { quantize = true, fade = true, stinger = true }

--- am:setState(name, opts) -> am.
--- opts: { quantize = "immediate"|"beat"|"bar", fade = seconds, stinger = cueName|fn|false }.
function Adaptive:setState(name, opts)
  local fn = "adaptive:setState"
  idArg(name, "name", fn, 3)
  local st = self.states[name]
  if not st then
    error(fn .. ": unknown state " .. show(name), 2)
  end
  if opts == nil then opts = {} end
  checkKeys(opts, SET_STATE_KEYS, fn, "opts", 3)
  local q = checkQuantize(opts.quantize, fn, "quantize", 3) or st.quantize or self.defaultQuantize
  local fade = opts.fade ~= nil and rangeArg(opts.fade, fn, "fade", 0, nil, 3) or nil
  if opts.stinger ~= nil and opts.stinger ~= false and type(opts.stinger) ~= "string" and type(opts.stinger) ~= "function" then
    error(fn .. ": stinger must be a cue name string, function, or false", 2)
  end
  if type(opts.stinger) == "string" and not self.cues then
    error(fn .. ": string stinger " .. show(opts.stinger) .. " requires cues in adaptive.new", 2)
  end

  -- Cancel any previously pending switch (generation token prevents stale callbacks).
  self:_cancelPendingState()

  local savedOpts = { fade = fade, stinger = opts.stinger }
  if q == "immediate" or not self.clock then
    self:_applyState(name, savedOpts)
    return self
  end

  local gen = self._pendingGen
  self.pendingState = name
  self._pendingHandle = self.clock:quantize(q, function()
    if self._pendingGen ~= gen then return end
    self:_applyState(name, savedOpts)
  end)
  return self
end

-- ---------------------------------------------------------------------------------------------------------
-- Musical Key, Radio & Space following
-- ---------------------------------------------------------------------------------------------------------
local SET_KEY_KEYS = { quantize = true }

function Adaptive:_cancelPendingKey()
  self._pendingKeyGen = self._pendingKeyGen + 1
  if self._pendingKeyHandle and self.clock then
    pcall(self.clock.cancel, self.clock, self._pendingKeyHandle)
  end
  self._pendingKeyHandle = nil
  self._pendingKey = nil
  self._pendingKeyOwner = nil
  self._pendingKeyBeat = nil
end

function Adaptive:_applyKey(parsed)
  self._pendingKey = nil
  self._pendingKeyHandle = nil
  self._pendingKeyOwner = nil
  self._pendingKeyBeat = nil
  if sameKey(self.key, parsed) then return false end
  local prev = cloneKey(self.key)
  self.key = parsed
  local cur = cloneKey(parsed)
  if self.onKeyChange then
    self.onKeyChange(cur, prev, self)
  end
  for _, lid in ipairs(self.layerOrder) do
    local l = self.layers[lid]
    if l.onKeyChange then
      l.onKeyChange(cloneKey(parsed), layerView(l))
    end
  end
  return true
end

--- am:setKey(key, opts) -> keyInfo.
--- Parses key via sunvox/music and notifies onKeyChange handlers only when the key actually changes.
function Adaptive:setKey(key, opts)
  local fn = "adaptive:setKey"
  local ok, parsed = pcall(adaptive.parseKey, key, self.music)
  if not ok then
    error(fn .. ": " .. (tostring(parsed):gsub("^.-:%d+: ", "")), 2)
  end
  if opts == nil then opts = {} end
  checkKeys(opts, SET_KEY_KEYS, fn, "opts", 3)
  local q = checkQuantize(opts.quantize, fn, "quantize", 3) or "immediate"

  self:_cancelPendingKey()
  local owner = self._nextKeyOwner or "user"
  self._nextKeyOwner = nil

  if sameKey(self.key, parsed) then
    local cur = cloneKey(self.key)
    return cur
  end

  if q == "immediate" or not self.clock then
    self:_applyKey(parsed)
    local cur = cloneKey(self.key)
    return cur
  end

  local gen = self._pendingKeyGen
  self._pendingKey = parsed
  self._pendingKeyOwner = owner
  self._pendingKeyHandle = self.clock:quantize(q, function()
    if self._pendingKeyGen ~= gen then return end
    self:_applyKey(parsed)
  end)
  self._pendingKeyBeat = self._pendingKeyHandle and self._pendingKeyHandle.beat or nil
  local cur = cloneKey(parsed)
  return cur
end

--- am:getKey() -> keyInfo copy or nil.
function Adaptive:getKey()
  local cur = cloneKey(self.key)
  return cur
end

--- am:getKeyAt(beat) -> keyInfo copy or nil.
--- The key that will be in force at absolute beat `beat`, counting a key change already scheduled
--- for a beat at or before it. getKey stays the key sounding now. Without a clock nothing is scheduled.
function Adaptive:getKeyAt(beat)
  local fn = "adaptive:getKeyAt"
  if type(beat) ~= "number" or beat ~= beat or beat == math.huge or beat == -math.huge then
    error(fn .. ": beat must be a finite number, got " .. tostring(beat), 2)
  end
  local k = self.key
  if self._pendingKey and self._pendingKeyBeat and beat + 1e-9 >= self._pendingKeyBeat then
    k = self._pendingKey
  end
  return cloneKey(k)
end

--- am:getScaleAt(beat, octave) -> sunvox.music Scale for the key at absolute beat, or nil if none.
function Adaptive:getScaleAt(beat, octave)
  local fn = "adaptive:getScaleAt"
  local key = self:getKeyAt(beat)
  if not key then return nil end
  local oct = octave == nil and 4 or rangeArg(octave, fn, "octave", 0, 9, 3)
  return self.music.newScale(key.root .. tostring(math.floor(oct)), key.scale)
end

--- am:getScale(octave) -> sunvox.music Scale for current key, or nil if no key is set.
function Adaptive:getScale(octave)
  local fn = "adaptive:getScale"
  if not self.key then return nil end
  local oct = octave == nil and 4 or rangeArg(octave, fn, "octave", 0, 9, 3)
  local sc = self.music.newScale(self.key.root .. tostring(math.floor(oct)), self.key.scale)
  return sc
end

local FOLLOW_RADIO_KEYS = { keyThreshold = true, quantize = true, fallbackKey = true }

--- am:followRadio(radio, opts) -> am. Pass radio = nil to detach.
function Adaptive:followRadio(radio, opts)
  local fn = "adaptive:followRadio"
  if radio == nil then
    self.radio = nil
    self.radioOpts = nil
    self.radioClarity = 0
    self.radioStation = nil
    if self._pendingKeyOwner == "radio" then self:_cancelPendingKey() end
    for _, lid in ipairs(self.layerOrder) do
      applyLayer(self, self.layers[lid], false)
    end
    return self
  end
  if not hasFn(radio, "getState") then
    error(fn .. ": radio does not look like a sunvox.roaming Radio (no getState)", 2)
  end
  if opts == nil then opts = {} end
  checkKeys(opts, FOLLOW_RADIO_KEYS, fn, "opts", 3)
  local thresh = opts.keyThreshold == nil and 0.35 or rangeArg(opts.keyThreshold, fn, "keyThreshold", 0, 1, 3)
  local q = checkQuantize(opts.quantize, fn, "quantize", 3) or "immediate"
  local fallback = nil
  if opts.fallbackKey ~= nil then
    local ok, parsed = pcall(adaptive.parseKey, opts.fallbackKey, self.music)
    if not ok then
      error(fn .. ": fallbackKey: " .. (tostring(parsed):gsub("^.-:%d+: ", "")), 2)
    end
    fallback = parsed
  end
  if self.radio ~= nil and self.radio ~= radio and self._pendingKeyOwner == "radio" then
    self:_cancelPendingKey()
  end
  self.radio = radio
  self.radioOpts = { keyThreshold = thresh, quantize = q, fallbackKey = fallback }
  return self
end

local FOLLOW_SPACE_KEYS = { quantize = true }

--- am:followSpace(space, opts) -> am. Pass space = nil to detach.
function Adaptive:followSpace(space, opts)
  local fn = "adaptive:followSpace"
  if space == nil then
    self.space = nil
    self.spaceOpts = nil
    if self._pendingKeyOwner == "space" then self:_cancelPendingKey() end
    return self
  end
  if not hasFn(space, "getAcoustics") then
    error(fn .. ": space does not look like a sunvox.space object (no getAcoustics)", 2)
  end
  if opts == nil then opts = {} end
  checkKeys(opts, FOLLOW_SPACE_KEYS, fn, "opts", 3)
  local q = checkQuantize(opts.quantize, fn, "quantize", 3) or "immediate"
  if self.space ~= nil and self.space ~= space and self._pendingKeyOwner == "space" then
    self:_cancelPendingKey()
  end
  self.space = space
  self.spaceOpts = { quantize = q }
  return self
end

-- ---------------------------------------------------------------------------------------------------------
-- Update & Telemetry
-- ---------------------------------------------------------------------------------------------------------
local function maybeSwitchKey(am, desired, quantize)
  if not desired then return end
  local target = am._pendingKey or am.key
  if sameKey(target, desired) then return end
  am:setKey(desired, { quantize = quantize })
end

--- am:update(dt) -> am. Advances layer fades, polls followed radio/space, writes effective gains.
function Adaptive:update(dt)
  local fn = "adaptive:update"
  if dt == nil then dt = 0 end
  rangeArg(dt, fn, "dt", 0, nil, 3)
  self.time = self.time + dt
  self.updates = self.updates + 1

  -- LV33: choose one key per update. Priority: a clear station, then the room, then the
  -- explicit fallback, then hold the current key.
  local desired, quantize, owner = nil, nil, nil
  if self.radio then
    local st = self.radio:getState()
    local clarity = (type(st) == "table" and st.on and type(st.signal_clarity) == "number")
      and clamp(st.signal_clarity, 0, 1) or 0
    self.radioClarity = clarity
    self.radioStation = (type(st) == "table" and st.on) and st.station or nil
    -- LV32: trust a station key only when the radio names that station as in band.
    if type(st) == "table" and st.on and st.station ~= nil and st.key ~= nil
        and clarity >= self.radioOpts.keyThreshold then
      local ok, parsed = pcall(adaptive.parseKey, st.key, self.music)
      if ok then
        desired, quantize, owner = parsed, self.radioOpts.quantize, "radio"
      end
    end
  end

  if not desired and self.space then
    local ac = self.space:getAcoustics()
    if type(ac) == "table" and ac.key ~= nil then
      local ok, parsed = pcall(adaptive.parseKey, ac.key, self.music)
      if ok then
        desired, quantize, owner = parsed, self.spaceOpts.quantize, "space"
      end
    end
  end

  if not desired and self.radio and self.radioOpts.fallbackKey then
    desired, quantize, owner = self.radioOpts.fallbackKey, self.radioOpts.quantize, "radio"
  end

  if desired then
    self._nextKeyOwner = owner
    maybeSwitchKey(self, desired, quantize)
    self._nextKeyOwner = nil
  end

  for _, lid in ipairs(self.layerOrder) do
    local l = self.layers[lid]
    if l.fading then
      l.fadeElapsed = l.fadeElapsed + dt
      local u = l.fadeTime > 0 and clamp(l.fadeElapsed / l.fadeTime, 0, 1) or 1
      l.gain = l.startGain + (l.targetGain - l.startGain) * u
      if u >= 1 then
        l.gain = l.targetGain
        l.fading = false
      end
    end
    applyLayer(self, l, false)
  end

  return self
end

--- am:getTelemetry() -> plain data snapshot for sunvox/overlay.
function Adaptive:getTelemetry()
  local layers = {}
  for i, lid in ipairs(self.layerOrder) do
    local l = self.layers[lid]
    layers[i] = {
      id = l.id,
      gain = l.gain,
      targetGain = l.targetGain,
      effectiveGain = l.effectiveGain or 0,
      thinWithRadio = l.thinWithRadio,
      fading = l.fading,
    }
  end
  return {
    state = self.currentState,
    pendingState = self.pendingState,
    key = self.key and self.key.raw or nil,
    keyInfo = self.key and {
      raw = self.key.raw,
      root = self.key.root,
      rootPc = self.key.rootPc,
      scale = self.key.scale,
    } or nil,
    radioClarity = self.radioClarity,
    radioStation = self.radioStation,
    layers = layers,
  }
end

adaptive.Adaptive = Adaptive
return adaptive

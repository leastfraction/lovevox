--- Crossfaded sub-graph swaps and seeded bounded mutation for lovevox (v1.4 E6).
--- require("sunvox.mutate") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.mutate") attaches to require("lib.sunvox") instead.
--
-- Swaps crossfade between declared, pre-wired sub-graph variants (equal-power cos/sin by default,
-- or linear) with smooth mid-fade retargeting and an optional onComplete callback for idling the
-- inactive leg. No free-running topology mutation: every swap leg is declared up front.
--
-- Mutation is strictly bounded to [min, max] and deterministic under a sunvox/rng seed:
--   * mut:mutate(amount, opts) applies a seeded discrete offset burst across declared params.
--   * mut:setDrift(0..1) scales continuous smooth seeded random walks on "walk" params, syncs
--     two-way with a "drift" macro in sunvox/macros when provided, and drives optional visual/shader
--     drift targets via mut:addDriftTarget(fn) so audio and visuals drift in lockstep.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.mutate$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local rangeArg, finiteArg = A.rangeArg, A.finiteArg

local mutate = {}
local Mutate = {}
Mutate.__index = Mutate

local HALF_PI = math.pi * 0.5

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

local CURVES = { equal_power = true, linear = true }
local function checkCurve(v, fn, what, level)
  if v == nil then return nil end
  if not CURVES[v] then
    error(fn .. ": " .. what .. ' must be "equal_power" or "linear", got ' .. show(v), level or 3)
  end
  return v
end

local PARAM_MODES = { walk = true, step = true }
local function checkMode(v, fn, what, level)
  if v == nil then return nil end
  if not PARAM_MODES[v] then
    error(fn .. ": " .. what .. ' must be "walk" or "step", got ' .. show(v), level or 3)
  end
  return v
end

-- ---------------------------------------------------------------------------------------------------------
-- Target compilation & writing
-- ---------------------------------------------------------------------------------------------------------
local SWAP_TARGET_KEYS = {
  module = true, ctl = true, min = true, max = true, units = true, scaled = true,
  macro = true, onUpdate = true, targets = true,
}

local function compileGainTarget(mut, spec, fn, what)
  if type(spec) == "function" then
    return { kind = "fn", fn = spec }
  end
  checkKeys(spec, SWAP_TARGET_KEYS, fn, what, 3)
  if spec.onUpdate ~= nil and spec.module == nil and spec.macro == nil and spec.targets == nil then
    if type(spec.onUpdate) ~= "function" then
      error(fn .. ": " .. what .. ".onUpdate must be a function", 3)
    end
    return { kind = "fn", fn = spec.onUpdate }
  end
  if spec.macro ~= nil then
    idArg(spec.macro, what .. ".macro", fn, 3)
    if not mut.macros then
      error(fn .. ": " .. what .. " uses macro " .. show(spec.macro) .. " but no macros passed to mutate.new", 3)
    end
    local lo = spec.min ~= nil and finiteArg(spec.min, fn, what .. ".min", 4) or 0
    local hi = spec.max ~= nil and finiteArg(spec.max, fn, what .. ".max", 4) or 1
    return { kind = "macro", macro = spec.macro, lo = lo, hi = hi, written = nil }
  end
  if spec.module ~= nil then
    if not mut.proj then
      error(fn .. ": " .. what .. " uses a SunVox module but proj is nil", 3)
    end
    local okm, m = pcall(mut.proj.module, mut.proj, spec.module)
    if not okm then error(fn .. ": " .. what .. ": " .. tostring(m), 3) end
    -- LV50: an omitted ctl selects the controller named Volume, not controller 1 (Balance on an Amplifier).
    local ctlArg = spec.ctl
    if ctlArg == nil then ctlArg = "Volume" end
    local okc, info = pcall(mut.proj.ctlInfo, mut.proj, m, ctlArg)
    if not okc then error(fn .. ": " .. what .. ": " .. tostring(info), 3) end
    if spec.scaled ~= nil and spec.scaled ~= "norm" and spec.scaled ~= "real" then
      error(fn .. ": " .. what .. '.scaled must be "norm" or "real"', 3)
    end
    local unitMod = nil
    if spec.units ~= nil then
      if type(spec.units) ~= "string" then
        error(fn .. ": " .. what .. ".units must be a string", 3)
      end
      unitMod = mut._units or require(parentName .. ".units")
      mut._units = unitMod
      local valid = unitMod.getUnits(mut.proj, m, info.index)
      local known = false
      for _, u in ipairs(valid) do if u == spec.units then known = true end end
      if not known then
        error(fn .. ": " .. what .. ".units" .. " " .. show(spec.units) .. " is not available for '" .. info.name .. "'. Valid units: " .. table.concat(valid, ", "), 3)
      end
    end
    local isAmpVol = mut.proj:getModuleType(m) == "Amplifier" and info.name == "Volume"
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
  error(fn .. ": " .. what .. " must specify module, macro, targets, or onUpdate", 3)
end

local function writeGainTarget(mut, t, gain, variantName, swapView)
  local x = clamp(gain, 0, 1)
  if t.kind == "fn" then
    t.fn(x, variantName, swapView)
  elseif t.kind == "macro" then
    local v = t.lo + (t.hi - t.lo) * x
    if t.written == v then return true end
    t.written = v
    mut.macros:set(t.macro, v)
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
      v = t.unitMod.toReal(mut.proj, t.module, t.ctl, raw, t.units)
    elseif t.scaled == "norm" then
      v = math.floor(t.cmin + (t.cmax - t.cmin) * clamp(raw, 0, 1) + 0.5)
    else
      v = math.floor(raw + 0.5)
    end
    v = clamp(v, t.cmin, t.cmax)
    if t.written == v and not t.dirty then return true end
    local ok = mut.proj:setBase(t.module, t.ctl, v, { scaled = 0 })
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
  rng = true, seed = true, macros = true, driftMacro = true, createDriftMacro = true,
  drift = true, defaultFade = true, defaultCurve = true,
}

--- mutate.new(proj, opts) -> Mutate.
function mutate.new(proj, opts)
  local fn = "mutate.new"
  if proj ~= nil and (type(proj) ~= "table" or type(proj.ctlInfo) ~= "function") then
    error(fn .. ": proj must be a sunvox Project or nil, got " .. show(proj), 2)
  end
  if opts == nil then opts = {} end
  checkKeys(opts, NEW_KEYS, fn, "opts", 3)
  if opts.macros ~= nil and not hasFn(opts.macros, "set") then
    error(fn .. ": macros does not look like a sunvox.macros object (no set)", 2)
  end
  if opts.rng ~= nil and (not hasFn(opts.rng, "range") or not hasFn(opts.rng, "child")) then
    error(fn .. ": rng does not look like a sunvox.rng stream (no range/child)", 2)
  end
  if opts.createDriftMacro ~= nil and type(opts.createDriftMacro) ~= "boolean" then
    error(fn .. ": createDriftMacro must be a boolean", 2)
  end
  if opts.driftMacro ~= nil and opts.driftMacro ~= false then
    idArg(opts.driftMacro, "driftMacro", fn, 3)
  end

  local initialDrift = opts.drift == nil and 0 or rangeArg(opts.drift, fn, "drift", 0, 1, 3)
  local defaultFade = opts.defaultFade == nil and 0.8 or rangeArg(opts.defaultFade, fn, "defaultFade", 0, nil, 3)
  local defaultCurve = checkCurve(opts.defaultCurve, fn, "defaultCurve", 3) or "equal_power"

  local rngStream = opts.rng
  if not rngStream then
    local rngMod = require(parentName .. ".rng")
    local seed = opts.seed == nil and 1 or opts.seed
    local ok, s = pcall(rngMod.newStream, seed)
    if not ok then
      error(fn .. ": invalid seed: " .. (tostring(s):gsub("^.-:%d+: ", "")), 2)
    end
    rngStream = s
  end

  local driftMacro = nil
  local lastMacroDrift = nil
  if opts.macros and opts.driftMacro ~= false then
    local mname = opts.driftMacro or "drift"
    local hasM = pcall(opts.macros.get, opts.macros, mname)
    if not hasM then
      if opts.createDriftMacro ~= false then
        opts.macros:add(mname, { min = 0, max = 1, default = initialDrift })
        hasM = true
      end
    else
      if opts.drift ~= nil then
        opts.macros:set(mname, initialDrift)
      else
        initialDrift = clamp(opts.macros:get(mname), 0, 1)
      end
    end
    if hasM then
      driftMacro = mname
      lastMacroDrift = initialDrift
    end
  end

  local walkRng = rngStream:child("__drift_walk")

  return setmetatable({
    proj = proj,
    rng = rngStream,
    macros = opts.macros,
    driftMacro = driftMacro,
    _lastMacroDrift = lastMacroDrift,
    drift = initialDrift,
    defaultFade = defaultFade,
    defaultCurve = defaultCurve,
    swaps = {},
    swapOrder = {},
    params = {},
    paramOrder = {},
    driftTargets = {},
    _nextTargetId = 0,
    mutationCount = 0,
    _walkRng = walkRng,
    _walkFrom = 0,
    _walkTo = walkRng:range(-1, 1),
    _walkPhase = 0,
    driftWalk = 0,
    time = 0,
    updates = 0,
  }, Mutate)
end

-- ---------------------------------------------------------------------------------------------------------
-- Sub-graph Swaps
-- ---------------------------------------------------------------------------------------------------------
local SWAP_KEYS = { variants = true, initial = true, fade = true, curve = true, onComplete = true, data = true }

local function swapView(sw)
  local gains = {}
  for _, vname in ipairs(sw.variantOrder) do
    gains[vname] = sw.variants[vname].gain
  end
  return {
    id = sw.id,
    active = sw.active,
    previous = sw.previous,
    fading = sw.fading,
    progress = sw.progress,
    curve = sw.activeCurve,
    gains = gains,
    data = sw.data,
  }
end

local function writeSwapGains(mut, sw, force)
  local view = swapView(sw)
  for _, vname in ipairs(sw.variantOrder) do
    local v = sw.variants[vname]
    local dirty = false
    for _, t in ipairs(v.targets) do if t.dirty then dirty = true end end
    if force or dirty or v.lastWritten == nil or math.abs(v.gain - v.lastWritten) > 1e-7 then
      local accepted = true
      for _, t in ipairs(v.targets) do
        if writeGainTarget(mut, t, v.gain, vname, view) == false then accepted = false end
      end
      if accepted then v.lastWritten = v.gain else v.lastWritten = nil end
      if v.onUpdate then
        v.onUpdate(v.gain, vname, view)
      end
    end
  end
end

--- mut:addSwap(id, spec) -> swap view.
function Mutate:addSwap(id, spec)
  local fn = "mutate:addSwap"
  idArg(id, "id", fn, 3)
  if self.swaps[id] then
    error(fn .. ": swap " .. show(id) .. " already exists", 2)
  end
  checkKeys(spec, SWAP_KEYS, fn, "spec", 3)
  if type(spec.variants) ~= "table" then
    error(fn .. ": variants must be a non-empty table of { name = targetSpec }", 2)
  end

  local vnames = {}
  for k in pairs(spec.variants) do
    idArg(k, "variant name", fn, 3)
    vnames[#vnames + 1] = k
  end
  if #vnames == 0 then
    error(fn .. ": variants must contain at least one variant", 2)
  end
  table.sort(vnames)

  local initial = spec.initial or vnames[1]
  if not spec.variants[initial] then
    error(fn .. ": initial variant " .. show(initial) .. " not found in variants", 2)
  end
  local fade = spec.fade == nil and self.defaultFade or rangeArg(spec.fade, fn, "fade", 0, nil, 3)
  local curve = checkCurve(spec.curve, fn, "curve", 3) or self.defaultCurve
  if spec.onComplete ~= nil and type(spec.onComplete) ~= "function" then
    error(fn .. ": onComplete must be a function", 2)
  end

  local compiled = {}
  for _, vname in ipairs(vnames) do
    local vspec = spec.variants[vname]
    local targets = {}
    local onUpdate = nil
    if type(vspec) == "function" then
      onUpdate = vspec
    elseif type(vspec) == "table" then
      checkKeys(vspec, SWAP_TARGET_KEYS, fn, "variants[" .. show(vname) .. "]", 3)
      if vspec.onUpdate ~= nil then
        if type(vspec.onUpdate) ~= "function" then
          error(fn .. ": variants[" .. show(vname) .. "].onUpdate must be a function", 2)
        end
        onUpdate = vspec.onUpdate
      end
      if vspec.module ~= nil or vspec.macro ~= nil then
        targets[#targets + 1] = compileGainTarget(self, {
          module = vspec.module, ctl = vspec.ctl, min = vspec.min, max = vspec.max,
          units = vspec.units, scaled = vspec.scaled, macro = vspec.macro,
        }, fn, "variants[" .. show(vname) .. "]")
      end
      if vspec.targets ~= nil then
        if type(vspec.targets) ~= "table" then
          error(fn .. ": variants[" .. show(vname) .. "].targets must be a list", 2)
        end
        for i, ts in ipairs(vspec.targets) do
          targets[#targets + 1] = compileGainTarget(self, ts, fn, "variants[" .. show(vname) .. "].targets[" .. i .. "]")
        end
      end
      if #targets == 0 and not onUpdate then
        error(fn .. ": variants[" .. show(vname) .. "] must specify module, macro, targets, or onUpdate", 2)
      end
    else
      error(fn .. ": variants[" .. show(vname) .. "] must be a table or function", 2)
    end
    local g = (vname == initial) and 1 or 0
    compiled[vname] = {
      name = vname,
      targets = targets,
      onUpdate = onUpdate,
      gain = g,
      startGain = g,
      lastWritten = nil,
    }
  end

  local sw = {
    id = id,
    variants = compiled,
    variantOrder = vnames,
    active = initial,
    previous = nil,
    fade = fade,
    curve = curve,
    activeCurve = curve,
    fadeTime = 0,
    fadeElapsed = 0,
    fading = false,
    progress = 1,
    onComplete = spec.onComplete,
    data = spec.data,
  }
  self.swaps[id] = sw
  self.swapOrder[#self.swapOrder + 1] = id
  local ok, err = pcall(writeSwapGains, self, sw, true)
  if not ok then
    self.swaps[id] = nil
    for i, sid in ipairs(self.swapOrder) do if sid == id then table.remove(self.swapOrder, i); break end end
    error(err, 0)
  end
  local view = swapView(sw)
  return view
end

--- mut:removeSwap(id) -> true if removed, false if absent.
function Mutate:removeSwap(id)
  local fn = "mutate:removeSwap"
  idArg(id, "id", fn, 3)
  if not self.swaps[id] then return false end
  self.swaps[id] = nil
  for i = 1, #self.swapOrder do
    if self.swapOrder[i] == id then
      table.remove(self.swapOrder, i)
      break
    end
  end
  return true
end

--- mut:getSwap(id) -> swap view or nil.
function Mutate:getSwap(id)
  local fn = "mutate:getSwap"
  idArg(id, "id", fn, 3)
  local sw = self.swaps[id]
  if not sw then return nil end
  local view = swapView(sw)
  return view
end

local SWAP_TO_KEYS = { fade = true, curve = true }

--- mut:swapTo(id, variantName, opts) -> swap view.
function Mutate:swapTo(id, variantName, opts)
  local fn = "mutate:swapTo"
  idArg(id, "id", fn, 3)
  idArg(variantName, "variantName", fn, 3)
  local sw = self.swaps[id]
  if not sw then error(fn .. ": unknown swap " .. show(id), 2) end
  if not sw.variants[variantName] then
    error(fn .. ": unknown variant " .. show(variantName) .. " in swap " .. show(id), 2)
  end
  if opts == nil then opts = {} end
  checkKeys(opts, SWAP_TO_KEYS, fn, "opts", 3)
  local fade = opts.fade ~= nil and rangeArg(opts.fade, fn, "fade", 0, nil, 3) or sw.fade
  local curve = checkCurve(opts.curve, fn, "curve", 3) or sw.curve

  sw.previous = sw.active
  sw.active = variantName
  sw.activeCurve = curve

  for _, vname in ipairs(sw.variantOrder) do
    local v = sw.variants[vname]
    v.startGain = v.gain
  end

  if fade <= 0 then
    for _, vname in ipairs(sw.variantOrder) do
      sw.variants[vname].gain = (vname == variantName) and 1 or 0
    end
    sw.fading = false
    sw.fadeTime = 0
    sw.fadeElapsed = 0
    sw.progress = 1
    writeSwapGains(self, sw, false)
    if sw.onComplete then
      sw.onComplete(sw.id, sw.active, swapView(sw))
    end
  else
    sw.fading = true
    sw.fadeTime = fade
    sw.fadeElapsed = 0
    sw.progress = 0
  end

  local view = swapView(sw)
  return view
end

local function advanceSwap(mut, sw, dt)
  if not sw.fading then
    -- LV35: a finished swap still retries a controller write the engine refused.
    local dirty = false
    for _, vname in ipairs(sw.variantOrder) do
      for _, t in ipairs(sw.variants[vname].targets) do if t.dirty then dirty = true end end
    end
    if dirty then writeSwapGains(mut, sw, false) end
    return
  end
  sw.fadeElapsed = sw.fadeElapsed + dt
  local u = sw.fadeTime > 0 and clamp(sw.fadeElapsed / sw.fadeTime, 0, 1) or 1
  sw.progress = u

  local inG, outG
  if sw.activeCurve == "linear" then
    inG = u
    outG = 1 - u
  else
    inG = math.sin(u * HALF_PI)
    outG = math.cos(u * HALF_PI)
  end

  for _, vname in ipairs(sw.variantOrder) do
    local v = sw.variants[vname]
    if vname == sw.active then
      v.gain = v.startGain + (1 - v.startGain) * inG
    else
      v.gain = v.startGain * outG
    end
  end

  if u >= 1 then
    for _, vname in ipairs(sw.variantOrder) do
      sw.variants[vname].gain = (vname == sw.active) and 1 or 0
    end
    sw.fading = false
    sw.progress = 1
    writeSwapGains(mut, sw, false)
    if sw.onComplete then
      sw.onComplete(sw.id, sw.active, swapView(sw))
    end
  else
    writeSwapGains(mut, sw, false)
  end
end

-- ---------------------------------------------------------------------------------------------------------
-- Bounded Seeded Parameters & Drift
-- ---------------------------------------------------------------------------------------------------------
local PARAM_KEYS = {
  module = true, ctl = true, units = true, scaled = true,
  macro = true, onUpdate = true,
  base = true, min = true, max = true, span = true,
  rate = true, mode = true, tag = true, data = true,
}

local function paramView(p)
  return {
    id = p.id,
    value = p.value,
    base = p.base,
    min = p.min,
    max = p.max,
    span = p.span,
    offset = p.offset,
    walk = p.walkValue,
    mode = p.mode,
    rate = p.rate,
    tag = p.tag,
    data = p.data,
  }
end

local function writeParam(mut, p, force)
  local val = clamp(p.base + p.offset + p.walkValue * p.span * mut.drift, p.min, p.max)
  local changed = force or p.value == nil or math.abs(val - p.value) > 1e-7
  p.value = val
  if not changed then return end

  if p.ctlTarget then
    local ct = p.ctlTarget
    local v
    if ct.units then
      v = ct.unitMod.toReal(mut.proj, ct.module, ct.ctl, val, ct.units)
    elseif ct.scaled == "norm" then
      v = math.floor(ct.cmin + (ct.cmax - ct.cmin) * clamp(val, 0, 1) + 0.5)
    else
      v = math.floor(val + 0.5)
    end
    v = clamp(v, ct.cmin, ct.cmax)
    if ct.written ~= v or ct.dirty then
      local ok = mut.proj:setBase(ct.module, ct.ctl, v, { scaled = 0 })
      if ok == nil then
        ct.dirty = true
        ct.tries = (ct.tries or 0) + 1
        if ct.tries >= 8 then ct.dirty = nil end
        p.value = nil
      else
        ct.written, ct.dirty, ct.tries = v, nil, 0
      end
    end
  end
  if p.macro then
    mut.macros:set(p.macro, val)
  end
  if p.onUpdate then
    p.onUpdate(val, paramView(p))
  end
end

--- mut:addParam(id, spec) -> param view.
function Mutate:addParam(id, spec)
  local fn = "mutate:addParam"
  idArg(id, "id", fn, 3)
  if self.params[id] then
    error(fn .. ": param " .. show(id) .. " already exists", 2)
  end
  checkKeys(spec, PARAM_KEYS, fn, "spec", 3)

  local minVal = finiteArg(spec.min, fn, "min", 3)
  local maxVal = finiteArg(spec.max, fn, "max", 3)
  if minVal > maxVal then
    error(fn .. ": min (" .. tostring(minVal) .. ") must be <= max (" .. tostring(maxVal) .. ")", 2)
  end
  local baseVal = spec.base == nil and (minVal + maxVal) * 0.5 or finiteArg(spec.base, fn, "base", 3)
  if baseVal < minVal or baseVal > maxVal then
    error(fn .. ": base (" .. tostring(baseVal) .. ") must be within [min, max]", 2)
  end
  local spanVal = spec.span == nil and (maxVal - minVal) * 0.5 or rangeArg(spec.span, fn, "span", 0, nil, 3)
  local rate = spec.rate == nil and 0.25 or rangeArg(spec.rate, fn, "rate", 0, nil, 3)
  local mode = checkMode(spec.mode, fn, "mode", 3) or "walk"
  if spec.tag ~= nil then idArg(spec.tag, "tag", fn, 3) end
  if spec.onUpdate ~= nil and type(spec.onUpdate) ~= "function" then
    error(fn .. ": onUpdate must be a function", 2)
  end
  if spec.macro ~= nil then
    idArg(spec.macro, "macro", fn, 3)
    if not self.macros then
      error(fn .. ": macro " .. show(spec.macro) .. " requires macros in mutate.new", 2)
    end
  end

  local ctlTarget = nil
  if spec.module ~= nil then
    if not self.proj then
      error(fn .. ": module target requires proj in mutate.new", 2)
    end
    local okm, m = pcall(self.proj.module, self.proj, spec.module)
    if not okm then error(fn .. ": " .. tostring(m), 2) end
    if spec.ctl == nil then
      error(fn .. ": module target requires ctl", 2)
    end
    local okc, info = pcall(self.proj.ctlInfo, self.proj, m, spec.ctl)
    if not okc then error(fn .. ": " .. tostring(info), 2) end
    if spec.scaled ~= nil and spec.scaled ~= "norm" and spec.scaled ~= "real" then
      error(fn .. ': scaled must be "norm" or "real"', 2)
    end
    local unitMod = nil
    if spec.units ~= nil then
      if type(spec.units) ~= "string" then
        error(fn .. ": units must be a string", 2)
      end
      unitMod = self._units or require(parentName .. ".units")
      self._units = unitMod
      local valid = unitMod.getUnits(self.proj, m, info.index)
      local known = false
      for _, u in ipairs(valid) do if u == spec.units then known = true end end
      if not known then
        error(fn .. ": " .. "units" .. " " .. show(spec.units) .. " is not available for '" .. info.name .. "'. Valid units: " .. table.concat(valid, ", "), 2)
      end
    end
    ctlTarget = {
      module = m,
      ctl = info.index,
      cmin = math.min(info.min, info.max),
      cmax = math.max(info.min, info.max),
      units = spec.units,
      unitMod = unitMod,
      scaled = spec.scaled,
      written = nil,
    }
  end

  if not ctlTarget and not spec.macro and not spec.onUpdate then
    error(fn .. ": param must specify module+ctl, macro, or onUpdate", 2)
  end

  local walkRng = self.rng:child("param:" .. id)
  local p = {
    id = id,
    ctlTarget = ctlTarget,
    macro = spec.macro,
    onUpdate = spec.onUpdate,
    base = baseVal,
    min = minVal,
    max = maxVal,
    span = spanVal,
    rate = rate,
    mode = mode,
    tag = spec.tag,
    data = spec.data,
    offset = 0,
    walkRng = walkRng,
    walkFrom = 0,
    walkTo = walkRng:range(-1, 1),
    walkPhase = 0,
    walkValue = 0,
    value = nil,
  }
  self.params[id] = p
  self.paramOrder[#self.paramOrder + 1] = id
  local ok, err = pcall(writeParam, self, p, true)
  if not ok then
    self.params[id] = nil
    for i, pid in ipairs(self.paramOrder) do if pid == id then table.remove(self.paramOrder, i); break end end
    error(err, 0)
  end
  local view = paramView(p)
  return view
end

--- mut:removeParam(id) -> true if removed, false if absent.
function Mutate:removeParam(id)
  local fn = "mutate:removeParam"
  idArg(id, "id", fn, 3)
  if not self.params[id] then return false end
  self.params[id] = nil
  for i = 1, #self.paramOrder do
    if self.paramOrder[i] == id then
      table.remove(self.paramOrder, i)
      break
    end
  end
  return true
end

--- mut:getParam(id) -> param view or nil.
function Mutate:getParam(id)
  local fn = "mutate:getParam"
  idArg(id, "id", fn, 3)
  local p = self.params[id]
  if not p then return nil end
  local view = paramView(p)
  return view
end

local MUTATE_KEYS = { ids = true, tag = true, mode = true }

local function collectParamIds(self, opts, fn)
  if not opts or (opts.ids == nil and opts.tag == nil) then
    return self.paramOrder
  end
  local list = {}
  if opts.ids ~= nil then
    if type(opts.ids) ~= "table" then
      error(fn .. ": opts.ids must be a list of param ids", 4)
    end
    for _, id in ipairs(opts.ids) do
      idArg(id, "opts.ids entry", fn, 4)
      if not self.params[id] then
        error(fn .. ": unknown param " .. show(id), 4)
      end
      if not opts.tag or self.params[id].tag == opts.tag then
        list[#list + 1] = id
      end
    end
  else
    idArg(opts.tag, "opts.tag", fn, 4)
    for _, id in ipairs(self.paramOrder) do
      if self.params[id].tag == opts.tag then
        list[#list + 1] = id
      end
    end
  end
  return list
end

--- mut:mutate(amount, opts) -> { [id] = newValue }.
--- Deterministic, bounded seeded mutation burst across all (or filtered) params.
function Mutate:mutate(amount, opts)
  local fn = "mutate:mutate"
  local amt = amount == nil and (self.drift > 0 and self.drift or 1.0)
    or rangeArg(amount, fn, "amount", 0, 1, 3)
  if opts == nil then opts = {} end
  checkKeys(opts, MUTATE_KEYS, fn, "opts", 3)
  local mode = opts.mode or "replace"
  if mode ~= "replace" and mode ~= "add" then
    error(fn .. ': opts.mode must be "replace" or "add", got ' .. show(mode), 2)
  end

  local ids = collectParamIds(self, opts, fn)
  local out = {}
  for _, id in ipairs(ids) do
    local p = self.params[id]
    local delta = self.rng:range(-1, 1) * p.span * amt
    if mode == "add" then
      p.offset = clamp(p.base + p.offset + delta, p.min, p.max) - p.base
    else
      p.offset = clamp(p.base + delta, p.min, p.max) - p.base
    end
    writeParam(self, p, false)
    out[id] = p.value
  end
  self.mutationCount = self.mutationCount + 1
  return out
end

local RESET_KEYS = { ids = true, tag = true }

--- mut:resetParams(opts) -> mut. Restores params to their base values and clears walk/offset.
function Mutate:resetParams(opts)
  local fn = "mutate:resetParams"
  if opts ~= nil then checkKeys(opts, RESET_KEYS, fn, "opts", 3) end
  local ids = collectParamIds(self, opts, fn)
  for _, id in ipairs(ids) do
    local p = self.params[id]
    p.offset = 0
    p.walkFrom = 0
    p.walkTo = p.walkRng:range(-1, 1)
    p.walkPhase = 0
    p.walkValue = 0
    writeParam(self, p, false)
  end
  return self
end

--- mut:setDrift(value) -> mut. Sets drift (0..1) and syncs to driftMacro if bound.
function Mutate:setDrift(value)
  local fn = "mutate:setDrift"
  local v = rangeArg(value, fn, "value", 0, 1, 3)
  self.drift = v
  if self.macros and self.driftMacro then
    self._lastMacroDrift = v
    self.macros:set(self.driftMacro, v)
  end
  for _, id in ipairs(self.paramOrder) do
    writeParam(self, self.params[id], false)
  end
  return self
end

function Mutate:getDrift() return self.drift end

--- mut:addDriftTarget(fnOrSpec) -> handle.
--- Registers a callback (or { onUpdate = fn }) notified with (drift, driftWalk, mut) on update.
function Mutate:addDriftTarget(fnOrSpec)
  local fn = "mutate:addDriftTarget"
  local cb
  if type(fnOrSpec) == "function" then
    cb = fnOrSpec
  elseif type(fnOrSpec) == "table" and type(fnOrSpec.onUpdate) == "function" then
    cb = fnOrSpec.onUpdate
  else
    error(fn .. ": expected a function or { onUpdate = fn }, got " .. show(fnOrSpec), 2)
  end
  self._nextTargetId = self._nextTargetId + 1
  local entry = { id = self._nextTargetId, fn = cb }
  self.driftTargets[#self.driftTargets + 1] = entry
  return entry
end

--- mut:removeDriftTarget(handle) -> true if removed, false if absent.
function Mutate:removeDriftTarget(handle)
  for i = 1, #self.driftTargets do
    if self.driftTargets[i] == handle then
      table.remove(self.driftTargets, i)
      return true
    end
  end
  return false
end

-- ---------------------------------------------------------------------------------------------------------
-- Update & Telemetry
-- ---------------------------------------------------------------------------------------------------------
local function stepWalk(from, to, phase, rngStream, rate, dt)
  if rate <= 0 or dt <= 0 then
    local s = phase * phase * (3 - 2 * phase)
    return from, to, phase, from + (to - from) * s
  end
  phase = phase + dt * rate
  while phase >= 1 do
    from = to
    to = rngStream:range(-1, 1)
    phase = phase - 1
  end
  local s = phase * phase * (3 - 2 * phase)
  return from, to, phase, from + (to - from) * s
end

--- mut:update(dt) -> mut. Advances swap crossfades, syncs drift macro, steps seeded walks.
function Mutate:update(dt)
  local fn = "mutate:update"
  if dt == nil then dt = 0 end
  rangeArg(dt, fn, "dt", 0, nil, 3)
  self.time = self.time + dt
  self.updates = self.updates + 1

  -- Two-way sync with drift macro when bound.
  if self.macros and self.driftMacro then
    local ok, mv = pcall(self.macros.get, self.macros, self.driftMacro)
    if ok and type(mv) == "number" then
      mv = clamp(mv, 0, 1)
      if self._lastMacroDrift == nil or math.abs(mv - self._lastMacroDrift) > 1e-7 then
        self.drift = mv
        self._lastMacroDrift = mv
      end
    end
  end

  for _, sid in ipairs(self.swapOrder) do
    advanceSwap(self, self.swaps[sid], dt)
  end

  if self.drift > 0 then
    self._walkFrom, self._walkTo, self._walkPhase, self.driftWalk =
      stepWalk(self._walkFrom, self._walkTo, self._walkPhase, self._walkRng, 0.35, dt)
  end

  for _, pid in ipairs(self.paramOrder) do
    local p = self.params[pid]
    if p.mode == "walk" and self.drift > 0 and p.rate > 0 then
      p.walkFrom, p.walkTo, p.walkPhase, p.walkValue =
        stepWalk(p.walkFrom, p.walkTo, p.walkPhase, p.walkRng, p.rate, dt)
    end
    writeParam(self, p, false)
  end

  local scaledWalk = self.driftWalk * self.drift
  for _, dtgt in ipairs(self.driftTargets) do
    dtgt.fn(self.drift, scaledWalk, self)
  end

  return self
end

--- mut:getTelemetry() -> plain data snapshot for sunvox/overlay.
function Mutate:getTelemetry()
  local swaps = {}
  for i, sid in ipairs(self.swapOrder) do
    local v = swapView(self.swaps[sid])
    v.data = nil
    swaps[i] = v
  end
  return {
    drift = self.drift,
    driftWalk = self.driftWalk * self.drift,
    paramCount = #self.paramOrder,
    mutations = self.mutationCount,
    swaps = swaps,
  }
end

mutate.Mutate = Mutate
return mutate

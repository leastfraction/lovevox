--- Macros for lovevox (D1): world dials with SunVox controller, shader uniform, callback and macro targets,
--- plus LFOs and envelopes. require("sunvox.macros") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.macros") attaches to require("lib.sunvox") instead.
--
-- A macro is a named dial with a range (min..max, default 0..1). The game sets its target; the base value
-- glides toward it (smooth) or ramps to it. LFOs and envelopes aimed at the macro add to, or multiply, the
-- base, and the result is clamped to min..max: that is the macro's effective value.
--
-- Targets map a source position p (0..1) to an output:
--   macro source:        p = (effective - min) / (max - min); a macro chain uses the source's target instead
--   direct LFO:          p = bipolar and (out + 1) / 2 or out,  where out = offset + wave * depth
--   direct envelope:     p = out = level * depth
--   range = { low, high }: p = clamp((p - low) / (high - low), 0, 1);  otherwise p is clamped to 0..1
--   t = curve(p)
--   output = from + (to - from) * t     (curve "exp": from * (to / from) ^ t, needs from > 0 and to > 0)
--
-- A SunVox controller target reads the output in its unit. Default unit "pct": 0..100 across the
-- controller's range. The output is clamped to the controller's range in that unit before converting, so
-- modulation never raises an out-of-range error. Writes go through proj:setBase (default), so a ctlPulse in
-- flight keeps its swell and returns to the latest macro value; via = "ctl" writes with proj:ctl instead.
-- A target is written only when its output changed since its last write.
--
-- Call m:update(dt) once per frame after sunvox.update(dt) (and after clock:update(dt) when a clock is used).
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.macros$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local units = require(parentName .. ".units")
local A = sunvox._args
local finiteArg, rangeArg = A.finiteArg, A.rangeArg

local macros = {}
local Macros = {}
Macros.__index = Macros

local HUGE = math.huge
local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end
local function strip(e) return tostring(e):gsub("^.-:%d+: ", "") end

local function nameArg(v, fn, what, level)
  if type(v) ~= "string" or v == "" then
    error(fn .. ": " .. what .. " must be a non-empty string, got " .. show(v), (level or 3) + 1)
  end
  return v
end

local function optsArg(o, fn, level)
  if o == nil then return {} end
  if type(o) ~= "table" then error(fn .. ": opts must be a table, got " .. type(o), (level or 3) + 1) end
  return o
end

-- curves ---------------------------------------------------------------------------------------------------
local function curveArg(c, fn, level, allowExp)
  if c == nil then return sunvox.curves.linear, "linear" end
  if type(c) == "function" then return c, "function" end
  if c == "exp" and allowExp then return sunvox.curves.linear, "exp" end
  local f = type(c) == "string" and sunvox.curves[c]
  if not f then
    local names = {}
    for k in pairs(sunvox.curves) do names[#names + 1] = k end
    table.sort(names)
    error(fn .. ": unknown curve " .. show(c) .. ". Available: " .. table.concat(names, ", ")
      .. (allowExp and ", exp" or "") .. " (or pass a function)", (level or 3) + 1)
  end
  return f, c
end

-- subdivisions for synced LFOs (same names as sunvox.clock)
local SUBS = '"bar", "beat", "line", "1/4", "1/8", "1/16" or a number of beats > 0'
local function syncBeats(clock, sub, fn, level)
  if type(sub) == "number" then
    if isFinite(sub) and sub > 0 then return sub end
  elseif sub == "bar" then return clock and clock.beatsPerBar or 4
  elseif sub == "beat" or sub == "1/4" then return 1
  elseif sub == "line" then return clock and clock.lpb and 1 / clock.lpb or 1
  elseif sub == "1/8" then return 0.5
  elseif sub == "1/16" then return 0.25 end
  error(fn .. ": bad sync " .. show(sub) .. ". Valid: " .. SUBS, (level or 3) + 1)
end

local function isClock(c) return type(c) == "table" and type(c.getBeat) == "function" end
local function isStream(s) return type(s) == "table" and type(s.float) == "function" end

-- construction ---------------------------------------------------------------------------------------------
--- macros.new(opts) -> macros. opts.clock (optional, for tempo-synced LFOs), opts.rng (optional sunvox.rng
--- stream for "random" LFOs; without one they use math.random).
function macros.new(opts)
  local fn = "macros.new"
  opts = optsArg(opts, fn, 2)
  if opts.clock ~= nil and not isClock(opts.clock) then error(fn .. ": opts.clock must be a sunvox.clock clock", 2) end
  if opts.rng ~= nil and not isStream(opts.rng) then error(fn .. ": opts.rng must be a sunvox.rng stream", 2) end
  return setmetatable({ clock = opts.clock, rng = opts.rng, macros = {}, order = {}, mods = {}, chains = {} }, Macros)
end

local function getMacro(self, name, fn, level)
  nameArg(name, fn, "macro name", level + 1)
  local d = self.macros[name]
  if not d then error(fn .. ": no macro named " .. show(name), (level or 3) + 1) end
  return d
end

-- dials ----------------------------------------------------------------------------------------------------
--- m:add(name, opts) -> name. opts: min (0), max (1), value (min), smooth (0 seconds: glide time constant).
function Macros:add(name, opts)
  local fn = "macros.add"
  nameArg(name, fn, "name", 2)
  opts = optsArg(opts, fn, 2)
  if self.macros[name] then error(fn .. ": a macro named " .. show(name) .. " already exists", 2) end
  local lo = opts.min == nil and 0 or opts.min
  local hi = opts.max == nil and 1 or opts.max
  finiteArg(lo, fn, "opts.min", 3); finiteArg(hi, fn, "opts.max", 3)
  if lo >= hi then error(fn .. ": opts.min must be less than opts.max, got " .. lo .. " and " .. hi, 2) end
  local v = opts.value == nil and lo or opts.value
  finiteArg(v, fn, "opts.value", 3)
  local smooth = opts.smooth == nil and 0 or opts.smooth
  rangeArg(smooth, fn, "opts.smooth", 0, nil, 3)
  v = clamp(v, lo, hi)
  self.macros[name] = { name = name, min = lo, max = hi, base = v, target = v, smooth = smooth, targets = {}, mods = {} }
  self.order[#self.order + 1] = name
  return name
end

local function startMove(d, v, seconds, curve, fn)
  if seconds ~= nil and seconds > 0 then curveArg(curve, fn, 3, false) end
  v = clamp(v, d.min, d.max)
  d.target = v
  if seconds ~= nil and seconds <= 0 then
    d.base = v; d.ramp = nil
  elseif seconds ~= nil then
    local cf = curveArg(curve, fn, 3, false)
    d.ramp = { from = d.base, to = v, dur = seconds, t = 0, fn = cf }
  elseif d.smooth <= 0 then
    d.base = v; d.ramp = nil
  else
    d.ramp = nil                                   -- glide with the smoothing time constant
  end
end

--- m:set(name, value [, seconds [, curve]]) -> target. The value is clamped to min..max.
---   set(name, v)                   sets the target: snaps when smooth is 0, otherwise glides (time constant smooth)
---   set(name, v, 0)                snaps now
---   set(name, v, seconds, curve)   ramps from the current base to v over seconds
function Macros:set(name, value, seconds, curve)
  local fn = "macros.set"
  local d = getMacro(self, name, fn, 2)
  finiteArg(value, fn, "value", 3)
  if seconds ~= nil then rangeArg(seconds, fn, "seconds", 0, nil, 3) end
  startMove(d, value, seconds, curve, fn)
  return d.target
end

local function advanceBase(d, dt)
  local r = d.ramp
  if r then
    r.t = r.t + dt
    if r.t >= r.dur then d.base = r.to; d.ramp = nil
    else d.base = r.from + (r.to - r.from) * r.fn(r.t / r.dur) end
  elseif d.base ~= d.target then
    if d.smooth <= 0 then d.base = d.target
    else
      d.base = d.base + (d.target - d.base) * (1 - math.exp(-dt / d.smooth))
      if math.abs(d.target - d.base) <= 1e-6 * (d.max - d.min) then d.base = d.target end
    end
  end
end

-- Effective value: base plus additive modulators, times (1 + each multiplicative one), clamped to min..max.
local function effective(d)
  local add, mul = 0, 1
  for _, mo in ipairs(d.mods) do
    if mo.enabled and not mo.removed then
      if mo.mode == "mul" then mul = mul * (1 + mo.out) else add = add + mo.out end
    end
  end
  return clamp((d.base + add) * mul, d.min, d.max)
end

--- m:get(name) -> effective current value (base plus modulators aimed at it), clamped to min..max.
function Macros:get(name) return effective(getMacro(self, name, "macros.get", 2)) end
--- m:getBase(name) -> current base value, before modulators.
function Macros:getBase(name) return getMacro(self, name, "macros.getBase", 2).base end
--- m:getTarget(name) -> target value the base is moving toward.
function Macros:getTarget(name) return getMacro(self, name, "macros.getTarget", 2).target end
--- m:getNames() -> array of macro names in the order they were added.
function Macros:getNames()
  local out = {}
  for i, n in ipairs(self.order) do out[i] = n end
  return out
end
--- m:getRange(name) -> min, max.
function Macros:getRange(name) local d = getMacro(self, name, "macros.getRange", 2); return d.min, d.max end

-- targets --------------------------------------------------------------------------------------------------
local Target = {}
Target.__index = Target

local MAP_KEYS = { from = true, to = true, curve = true, range = true }
local KIND_KEYS = {
  ctl = { proj = true, module = true, ctl = true, unit = true, via = true },
  shader = { shader = true, uniform = true },
  fn = { fn = true },
  macro = { macro = true },
}

local function parseMapping(t, fn, level)
  local mp = {}
  mp.from = t.from == nil and 0 or t.from
  mp.to = t.to == nil and 1 or t.to
  finiteArg(mp.from, fn, "from", level); finiteArg(mp.to, fn, "to", level)
  mp.fn, mp.curve = curveArg(t.curve, fn, level, true)
  if mp.curve == "exp" and not (mp.from > 0 and mp.to > 0) then
    error(fn .. ": curve 'exp' needs from > 0 and to > 0", level)
  end
  if t.range ~= nil then
    local r = t.range
    if type(r) ~= "table" or not isFinite(r[1]) or not isFinite(r[2]) or r[1] >= r[2] then
      error(fn .. ": range must be { low, high } with low < high (positions 0..1 of the source)", level)
    end
    mp.rlo, mp.rhi = r[1], r[2]
  end
  return mp
end

local function mapValue(mp, p)
  if mp.rlo then p = (p - mp.rlo) / (mp.rhi - mp.rlo) end
  p = clamp(p, 0, 1)
  local t = mp.fn(p)
  if type(t) ~= "number" or t ~= t then t = p end
  if mp.curve == "exp" then return mp.from * (mp.to / mp.from) ^ t end
  return mp.from + (mp.to - mp.from) * t
end

-- Build a target record from a target spec (table or function).
local function parseTarget(self, spec, fn, level)
  local tg = {}
  if type(spec) == "function" then
    tg.kind, tg.fn = "fn", spec
    tg.map = parseMapping({}, fn, level + 1)
    return tg
  end
  if type(spec) ~= "table" then error(fn .. ": target must be a table or a function, got " .. type(spec), level) end
  local kinds = (spec.proj ~= nil and 1 or 0) + (spec.shader ~= nil and 1 or 0) + (spec.fn ~= nil and 1 or 0)
    + (spec.macro ~= nil and 1 or 0)
  if kinds ~= 1 then
    error(fn .. ": target must be one of { proj = ..., module = ..., ctl = ... }, { shader = ..., uniform = ... },"
      .. " { fn = ... }, { macro = ... } or a function", level)
  end
  tg.kind = spec.proj ~= nil and "ctl" or spec.shader ~= nil and "shader" or spec.fn ~= nil and "fn" or "macro"
  local allowed = {}
  for k in pairs(MAP_KEYS) do allowed[k] = true end
  for k in pairs(KIND_KEYS[tg.kind]) do allowed[k] = true end
  for k in pairs(spec) do
    if not allowed[k] then error(fn .. ": unknown target field " .. show(k), level) end
  end
  tg.map = parseMapping(spec, fn, level + 1)
  if tg.kind == "ctl" then
    local proj = spec.proj
    if type(proj) ~= "table" or type(proj.ctlInfo) ~= "function" or type(proj.setBase) ~= "function" then
      error(fn .. ": proj must be a sunvox Project", level)
    end
    if spec.module == nil or spec.ctl == nil then error(fn .. ": a controller target needs module and ctl", level) end
    tg.proj, tg.module, tg.ctl = proj, spec.module, spec.ctl
    tg.unit = spec.unit == nil and "pct" or spec.unit
    tg.via = spec.via == nil and "base" or spec.via
    if tg.via ~= "base" and tg.via ~= "ctl" then error(fn .. ": via must be 'base' or 'ctl', got " .. show(tg.via), level) end
    if type(tg.unit) ~= "string" then error(fn .. ": unit must be a string, got " .. show(tg.unit), level) end
    local ok, valid = pcall(units.getUnits, proj, spec.module, spec.ctl)
    if ok then
      local found = false
      for _, u in ipairs(valid) do if u == tg.unit then found = true end end
      if not found then
        error(fn .. ": unit " .. show(tg.unit) .. " is not available for this controller. Valid units: "
          .. table.concat(valid, ", "), level)
      end
    end                                         -- a closed project is reported by update as nil, err
  elseif tg.kind == "shader" then
    local sh = spec.shader
    if (type(sh) ~= "table" and type(sh) ~= "userdata") or type(sh.send) ~= "function" then
      error(fn .. ": shader must be a LÖVE Shader (with a send method)", level)
    end
    nameArg(spec.uniform, fn, "uniform", level - 1)
    tg.shader, tg.uniform = sh, spec.uniform
  elseif tg.kind == "fn" then
    if type(spec.fn) ~= "function" then error(fn .. ": fn must be a function", level) end
    tg.fn = spec.fn
  else
    tg.dest = getMacro(self, spec.macro, fn, level)
  end
  return tg
end

-- Controller range in the target's unit: lo, hi. Needs an open project.
local function unitBounds(tg)
  local proj, info = tg.proj, tg.proj:ctlInfo(tg.module, tg.ctl)
  local lo, hi
  if tg.unit == "pct" then lo, hi = 0, 100
  elseif tg.unit == "real" or tg.unit == "hz" then lo, hi = info.min, info.max
  elseif tg.unit == "display" then lo, hi = info.displayMin, info.displayMax
  else
    lo = units.fromReal(proj, tg.module, tg.ctl, info.min, tg.unit)
    hi = units.fromReal(proj, tg.module, tg.ctl, info.max, tg.unit)
  end
  if lo > hi then lo, hi = hi, lo end
  return lo, hi
end

-- Write one target. Returns true, or nil, err on an engine or shader failure.
local function writeTarget(tg, value, srcName)
  if tg.kind == "ctl" then
    local proj = tg.proj
    if not tg.ulo then
      local ok, lo, hi = pcall(unitBounds, tg)
      if not ok then return nil, "macros: " .. strip(lo) end
      tg.ulo, tg.uhi = lo, hi
    end
    local v = value
    if v ~= v then v = tg.ulo end
    v = clamp(v, tg.ulo, tg.uhi)
    local okr, real = pcall(units.toReal, proj, tg.module, tg.ctl, v, tg.unit)
    if not okr then return nil, "macros: " .. strip(real) end
    if tg.written and tg.lastReal == real then return true end
    local r, err
    if tg.via == "ctl" then r, err = proj:ctl(tg.module, tg.ctl, real, { scaled = 0 })
    else r, err = proj:setBase(tg.module, tg.ctl, real, { scaled = 0 }) end
    if r == nil then tg.written = false; return nil, "macros: " .. tostring(err) end
    tg.lastReal, tg.written = real, true
    return true
  elseif tg.kind == "shader" then
    if tg.written and tg.last == value then return true end
    local ok, err = pcall(tg.shader.send, tg.shader, tg.uniform, value)
    if not ok then
      tg.written = false
      return nil, "macros: shader:send(" .. show(tg.uniform) .. ") failed: " .. strip(err)
    end
    tg.last, tg.written = value, true
    return true
  elseif tg.kind == "fn" then
    if tg.written and tg.last == value then return true end
    tg.fn(value, srcName)
    tg.last, tg.written = value, true
    return true
  end
  return true
end

local function compactRemoved(list)
  local w = 1
  for r = 1, #list do
    local item = list[r]
    if not item.removed then
      if w ~= r then list[w] = item end
      w = w + 1
    end
  end
  for i = w, #list do list[i] = nil end
end

local function compactAll(self)
  compactRemoved(self.mods)
  compactRemoved(self.chains)
  for _, n in ipairs(self.order) do
    local d = self.macros[n]
    if d then
      compactRemoved(d.targets)
      compactRemoved(d.mods)
    end
  end
  self._dirty = false
end

--- m:remove(name) -> true. Removes a macro added with m:add, for data packs that reload definitions. Its
--- mappings, the chains into and out of it, and the LFOs and envelopes aimed at it are detached too. Macros
--- chained from it keep their current values.
function Macros:remove(name)
  local fn = "macros.remove"
  local d = getMacro(self, name, fn, 2)
  for _, tg in ipairs(d.targets) do tg.removed = true end
  for _, mo in ipairs(d.mods) do mo.removed = true end
  for _, c in ipairs(self.chains) do
    if c.src == d or c.dest == d then c.removed = true end
  end
  self.macros[name] = nil
  for i, n in ipairs(self.order) do
    if n == name then table.remove(self.order, i); break end
  end
  if (self._updating or 0) == 0 then
    compactRemoved(self.mods)
    compactRemoved(self.chains)
  else
    self._dirty = true
  end
  return true
end

--- m:configure(name, opts) -> name. Changes min, max and/or smooth of an existing macro (same keys as m:add
--- except value), keeping its current base and target, clamped to a new range.
function Macros:configure(name, opts)
  local fn = "macros.configure"
  local d = getMacro(self, name, fn, 2)
  opts = optsArg(opts, fn, 2)
  for k in pairs(opts) do
    if k ~= "min" and k ~= "max" and k ~= "smooth" then
      error(fn .. ": unknown key " .. show(k) .. ". Valid keys: max, min, smooth", 2)
    end
  end
  local lo = opts.min == nil and d.min or opts.min
  local hi = opts.max == nil and d.max or opts.max
  finiteArg(lo, fn, "opts.min", 3); finiteArg(hi, fn, "opts.max", 3)
  if lo >= hi then error(fn .. ": opts.min must be less than opts.max, got " .. lo .. " and " .. hi, 2) end
  if opts.smooth ~= nil then rangeArg(opts.smooth, fn, "opts.smooth", 0, nil, 3); d.smooth = opts.smooth end
  d.min, d.max = lo, hi
  d.base, d.target = clamp(d.base, lo, hi), clamp(d.target, lo, hi)
  if d.ramp then d.ramp.from, d.ramp.to = clamp(d.ramp.from, lo, hi), clamp(d.ramp.to, lo, hi) end
  return name
end

--- handle:remove() -> true if it was attached until now.
function Target:remove()
  if self.removed then return false end
  self.removed = true
  local owner = self.owner
  if owner then
    if (owner._updating or 0) == 0 then
      if self.src and self.src.targets then compactRemoved(self.src.targets) end
      if self.kind == "macro" then compactRemoved(owner.chains) end
    else
      owner._dirty = true
    end
  end
  return true
end
function Target:isRemoved() return self.removed == true end
--- handle:getValue() -> last output computed for this target (nil before the first update).
function Target:getValue() return self.out end
--- handle:refresh() -> forget the last write, so the next update writes this target again.
function Target:refresh() self.written = false end

-- Would adding source -> dest make a cycle among macro chains?
local function reaches(self, from, goal, seen)
  if from == goal then return true end
  seen[from] = true
  for _, c in ipairs(self.chains) do
    if not c.removed and c.src == from and not seen[c.dest] and reaches(self, c.dest, goal, seen) then return true end
  end
  return false
end

--- m:map(name, target) -> handle. Adds a target driven by macro `name`.
--- target: { proj, module, ctl, unit, via } | { shader, uniform } | { fn } | fn | { macro = otherName },
--- each table with optional from, to, curve, range. The handle has remove(), getValue(), refresh().
function Macros:map(name, target)
  local fn = "macros.map"
  local d = getMacro(self, name, fn, 2)
  local tg = parseTarget(self, target, fn, 3)
  tg.src, tg.srcName, tg.owner = d, name, self
  if tg.kind == "macro" then
    if reaches(self, tg.dest, d, {}) then
      error(fn .. ": mapping " .. show(name) .. " to " .. show(tg.dest.name) .. " would make a cycle of macros", 2)
    end
    self.chains[#self.chains + 1] = tg
  end
  d.targets[#d.targets + 1] = tg
  return setmetatable(tg, Target)
end

--- m:unmap(handle) -> true if it was attached until now.
function Macros:unmap(handle)
  if type(handle) ~= "table" or getmetatable(handle) ~= Target then error("macros.unmap: handle must come from m:map", 2) end
  return handle:remove()
end

-- modulators -----------------------------------------------------------------------------------------------
local Mod = {}
Mod.__index = Mod

local function parseModTarget(self, spec, fn, level)
  if spec == nil then error(fn .. ": opts.target is required (a macro name, a target table or a function)", level) end
  if type(spec) == "string" then return { macro = getMacro(self, spec, fn, level) } end
  local tg = parseTarget(self, spec, fn, level + 1)
  if tg.kind == "macro" then return { macro = tg.dest } end
  return { direct = tg }
end

local function modeArg(mode, fn, level)
  if mode == nil then return "add" end
  if mode ~= "add" and mode ~= "mul" then error(fn .. ": mode must be 'add' or 'mul', got " .. show(mode), level) end
  return mode
end

local WAVES = { sine = true, triangle = true, saw = true, square = true, random = true }

--- m:lfo(name, opts) -> lfo handle.
--- opts: target (required: macro name, or a direct target table/function), wave ("sine"; also "triangle",
--- "saw", "square", "random" sample-and-hold), rate (1 Hz) or sync (subdivision: one cycle per subdivision),
--- depth (1), offset (0), phase (0, in cycles), bipolar (true: wave -1..1; false: 0..1), mode ("add"),
--- clock, rng, enabled (true).
--- out = offset + wave * depth. Aimed at a macro, out is added to its base (add) or scales it by 1 + out (mul).
function Macros:lfo(name, opts)
  local fn = "macros.lfo"
  nameArg(name, fn, "name", 2)
  opts = optsArg(opts, fn, 2)
  local mo = { kind = "lfo", name = name, enabled = opts.enabled ~= false }
  local wave = opts.wave == nil and "sine" or opts.wave
  if not WAVES[wave] then
    error(fn .. ": wave must be 'sine', 'triangle', 'saw', 'square' or 'random', got " .. show(wave), 2)
  end
  mo.wave = wave
  if opts.rate ~= nil and opts.sync ~= nil then error(fn .. ": give rate or sync, not both", 2) end
  if opts.sync ~= nil then
    local clock = opts.clock or self.clock
    if clock == nil then error(fn .. ": sync needs a clock (macros.new{ clock = clock } or opts.clock)", 2) end
    if not isClock(clock) then error(fn .. ": clock must be a sunvox.clock clock", 2) end
    mo.clock = clock
    mo.syncBeats = syncBeats(clock, opts.sync, fn, 2)
  else
    mo.rate = opts.rate == nil and 1 or opts.rate
    rangeArg(mo.rate, fn, "opts.rate", 0, nil, 3)
  end
  mo.depth = opts.depth == nil and 1 or opts.depth
  mo.offset = opts.offset == nil and 0 or opts.offset
  mo.phase = opts.phase == nil and 0 or opts.phase
  finiteArg(mo.depth, fn, "opts.depth", 3); finiteArg(mo.offset, fn, "opts.offset", 3)
  finiteArg(mo.phase, fn, "opts.phase", 3)
  if opts.bipolar ~= nil and type(opts.bipolar) ~= "boolean" then error(fn .. ": opts.bipolar must be true or false", 2) end
  mo.bipolar = opts.bipolar ~= false
  mo.mode = modeArg(opts.mode, fn, 3)
  if opts.rng ~= nil and not isStream(opts.rng) then error(fn .. ": opts.rng must be a sunvox.rng stream", 2) end
  mo.rng = opts.rng or self.rng
  mo.t = 0
  local t = parseModTarget(self, opts.target, fn, 3)
  mo.macro, mo.direct = t.macro, t.direct
  if mo.macro then mo.macro.mods[#mo.macro.mods + 1] = mo end
  self.mods[#self.mods + 1] = mo
  mo.owner = self
  self:_stepLfo(mo, 0)
  return setmetatable(mo, Mod)
end

local function rand01(mo)
  if mo.rng then return mo.rng:float() end
  return math.random()
end

-- Wave value, bipolar -1..1: sine starts at 0 rising, triangle at 0 rising, saw rises -1..1, square +1 then -1.
-- random holds one sample per cycle.
local function waveAt(mo, p, cycle)
  local w = mo.wave
  if w == "sine" then return math.sin(2 * math.pi * p) end
  if w == "triangle" then
    if p < 0.25 then return 4 * p elseif p < 0.75 then return 2 - 4 * p end
    return 4 * p - 4
  end
  if w == "saw" then return 2 * p - 1 end
  if w == "square" then return p < 0.5 and 1 or -1 end
  if mo.held == nil or mo.heldCycle ~= cycle then
    if mo.heldCycle ~= nil and cycle > mo.heldCycle then
      for _ = mo.heldCycle + 1, cycle do mo.held = rand01(mo) * 2 - 1 end   -- skipped cycles still draw
    else
      mo.held = rand01(mo) * 2 - 1
    end
    mo.heldCycle = cycle
  end
  return mo.held
end

function Macros:_stepLfo(mo, dt)
  mo.t = mo.t + dt
  local pos
  if mo.clock then pos = mo.clock:getBeat() / mo.syncBeats + mo.phase
  else pos = mo.t * mo.rate + mo.phase end
  local cycle = math.floor(pos)
  local w = waveAt(mo, pos - cycle, cycle)
  if not mo.bipolar then w = (w + 1) / 2 end
  mo.out = mo.offset + w * mo.depth
  mo.p = mo.bipolar and (mo.out + 1) / 2 or mo.out
end

--- m:env(name, opts) -> envelope handle.
--- opts: target (required), attack (0.01 s), decay (0 s), sustain (1 when decay is 0 or omitted, else 0),
--- release (0.2 s), curve ("linear"), depth (1), mode ("add"), enabled (true).
--- AR: decay and sustain omitted. AD: sustain omitted and decay given (falls to 0 and ends by itself).
--- ADSR: sustain given. out = level * depth.
function Macros:env(name, opts)
  local fn = "macros.env"
  nameArg(name, fn, "name", 2)
  opts = optsArg(opts, fn, 2)
  local mo = { kind = "env", name = name, enabled = opts.enabled ~= false, stage = "idle", level = 0, out = 0, t = 0 }
  mo.attack = opts.attack == nil and 0.01 or opts.attack
  mo.decay = opts.decay == nil and 0 or opts.decay
  mo.releaseTime = opts.release == nil and 0.2 or opts.release
  rangeArg(mo.attack, fn, "opts.attack", 0, nil, 3)
  rangeArg(mo.decay, fn, "opts.decay", 0, nil, 3)
  rangeArg(mo.releaseTime, fn, "opts.release", 0, nil, 3)
  if opts.sustain ~= nil then
    rangeArg(opts.sustain, fn, "opts.sustain", 0, 1, 3)
    mo.sustain = opts.sustain
  else
    mo.sustain = mo.decay == 0 and 1 or 0
  end
  if opts.curve == "exp" then error(fn .. ": curve 'exp' is only for target mappings", 2) end
  mo.fn = curveArg(opts.curve, fn, 2, false)
  mo.depth = opts.depth == nil and 1 or opts.depth
  finiteArg(mo.depth, fn, "opts.depth", 3)
  mo.mode = modeArg(opts.mode, fn, 3)
  local t = parseModTarget(self, opts.target, fn, 3)
  mo.macro, mo.direct = t.macro, t.direct
  if mo.macro then mo.macro.mods[#mo.macro.mods + 1] = mo end
  self.mods[#self.mods + 1] = mo
  mo.owner = self
  return setmetatable(mo, Mod)
end

local function stageAfterAttack(mo)
  if mo.decay > 0 then return "decay" end
  if mo.sustain < 1 then return "decay" end
  return "sustain"
end

local function envAdvance(mo, dt)
  local left = dt
  for _ = 1, 8 do
    local st = mo.stage
    if st == "idle" or st == "sustain" then break end
    local dur, from, to, nextStage
    if st == "attack" then dur, from, to = mo.attack, mo.from, 1
    elseif st == "decay" then dur, from, to = mo.decay, mo.decayFrom or 1, mo.sustain
    else dur, from, to = mo.releaseTime, mo.from, 0 end
    if st == "attack" then nextStage = stageAfterAttack(mo)
    elseif st == "decay" then nextStage = mo.sustain > 0 and "sustain" or "idle"
    else nextStage = "idle" end
    if dur <= 0 then
      mo.level = to; mo.stage = nextStage; mo.t = 0
    elseif left < dur - mo.t - 1e-9 then
      mo.t = mo.t + left
      mo.level = from + (to - from) * mo.fn(mo.t / dur)
      break
    else
      left = left - (dur - mo.t)
      mo.level = to; mo.stage = nextStage; mo.t = 0
    end
  end
  mo.out = mo.level * mo.depth
end

--- env:trigger() -> self. Start (or restart) the attack from the current level.
function Mod:trigger()
  if self.kind ~= "env" then error("trigger: only envelopes can be triggered", 2) end
  self.stage, self.from, self.t = "attack", self.level, 0
  if self.attack <= 0 then
    self.level = 1; self.stage = stageAfterAttack(self)
    if self.stage == "decay" then self.decayFrom = 1 end
  end
  self.out = self.level * self.depth
  return self
end

--- env:release() -> self. Release from the current level (no effect while idle).
function Mod:release()
  if self.kind ~= "env" then error("release: only envelopes can be released", 2) end
  if self.stage ~= "idle" then self.stage, self.from, self.t = "release", self.level, 0 end
  return self
end

--- handle:getValue() -> LFO out (offset + wave * depth) or envelope out (level * depth).
function Mod:getValue() return self.out end
function Mod:isActive()
  if self.kind == "env" then return self.stage ~= "idle" end
  return self.enabled and not self.removed
end
function Mod:getStage()
  if self.kind ~= "env" then error("getStage: only envelopes have stages", 2) end
  return self.stage
end
function Mod:setEnabled(on) self.enabled = on and true or false; return self end
function Mod:isEnabled() return self.enabled end
function Mod:setDepth(d) finiteArg(d, "setDepth", "depth", 3); self.depth = d; return self end
function Mod:getTarget() return self.direct end
function Mod:setRate(hz)
  if self.kind ~= "lfo" then error("setRate: only LFOs have a rate", 2) end
  if self.clock then error("setRate: this LFO is tempo-synced; use setSync", 2) end
  rangeArg(hz, "setRate", "hz", 0, nil, 3)
  self.rate = hz
  return self
end
function Mod:setSync(sub)
  if self.kind ~= "lfo" then error("setSync: only LFOs have a sync", 2) end
  if not self.clock then error("setSync: this LFO is not tempo-synced", 2) end
  self.syncBeats = syncBeats(self.clock, sub, "setSync", 2)
  return self
end
--- handle:reset() -> self. LFO: back to time 0 (random draws again). Envelope: idle at 0.
function Mod:reset()
  if self.kind == "lfo" then
    self.t = 0; self.held = nil; self.heldCycle = nil
    self.owner:_stepLfo(self, 0)
  else
    self.stage, self.level, self.out, self.t = "idle", 0, 0, 0
  end
  return self
end
function Mod:remove()
  if self.removed then return false end
  self.removed = true
  local owner = self.owner
  if owner then
    if (owner._updating or 0) == 0 then
      compactRemoved(owner.mods)
      if self.macro and self.macro.mods then compactRemoved(self.macro.mods) end
    else
      owner._dirty = true
    end
  end
  return true
end

-- update ---------------------------------------------------------------------------------------------------
-- Macros in chain order: chain sources before their destinations.
local function chainOrder(self)
  local indeg, outs = {}, {}
  for _, n in ipairs(self.order) do indeg[n] = 0; outs[n] = {} end
  for _, c in ipairs(self.chains) do
    if not c.removed then
      indeg[c.dest.name] = indeg[c.dest.name] + 1
      local o = outs[c.src.name]; o[#o + 1] = c.dest.name
    end
  end
  local list, i = {}, 1
  for _, n in ipairs(self.order) do if indeg[n] == 0 then list[#list + 1] = n end end
  while i <= #list do
    local n = list[i]; i = i + 1
    for _, m in ipairs(outs[n]) do
      indeg[m] = indeg[m] - 1
      if indeg[m] == 0 then list[#list + 1] = m end
    end
  end
  return list
end

--- m:update(dt) -> true, or nil, err if a SunVox write or shader:send failed (for example a closed project).
function Macros:update(dt)
  local fn = "macros.update"
  dt = dt == nil and 0 or dt
  rangeArg(dt, fn, "dt", 0, nil, 3)
  self._updating = (self._updating or 0) + 1
  for _, mo in ipairs(self.mods) do
    if not mo.removed then
      if mo.kind == "lfo" then self:_stepLfo(mo, dt) else envAdvance(mo, dt) end
    end
  end
  local errs = {}
  local function note(ok, err) if not ok then errs[#errs + 1] = err end end
  for _, n in ipairs(chainOrder(self)) do
    local d = self.macros[n]
    for _, c in ipairs(self.chains) do
      if not c.removed and c.dest == d then
        local v = mapValue(c.map, (c.src.target - c.src.min) / (c.src.max - c.src.min))
        if not c.applied or c.lastIn ~= v then
          startMove(d, v, nil, nil, fn)
          c.lastIn, c.applied = v, true
        end
      end
    end
    advanceBase(d, dt)
  end
  for _, n in ipairs(self.order) do
    local d = self.macros[n]
    local p = (effective(d) - d.min) / (d.max - d.min)
    for _, tg in ipairs(d.targets) do
      if not tg.removed and tg.kind ~= "macro" then
        tg.out = mapValue(tg.map, p)
        note(writeTarget(tg, tg.out, n))
      elseif not tg.removed then
        tg.out = mapValue(tg.map, (d.target - d.min) / (d.max - d.min))
      end
    end
  end
  for _, mo in ipairs(self.mods) do
    if mo.direct and not mo.removed then
      local tg = mo.direct
      local p
      if mo.kind == "lfo" then p = mo.enabled and mo.p or (mo.bipolar and 0.5 or 0)
      else p = mo.enabled and mo.out or 0 end
      tg.out = mapValue(tg.map, p)
      note(writeTarget(tg, tg.out, mo.name))
    end
  end
  self._updating = self._updating - 1
  if self._updating == 0 and self._dirty then compactAll(self) end
  if #errs > 0 then return nil, table.concat(errs, "; ") end
  return true
end

-- scenes ---------------------------------------------------------------------------------------------------
--- m:getModCount() -> total, lfos, envs: modulators (LFOs and envelopes) that have not been removed.
function Macros:getModCount()
  local total, lfos, envs = 0, 0, 0
  for _, mo in ipairs(self.mods) do
    if not mo.removed then
      total = total + 1
      if mo.kind == "lfo" then lfos = lfos + 1 else envs = envs + 1 end
    end
  end
  return total, lfos, envs
end

--- m:getValues() -> { [name] = target value } for every macro (plain data, for scenes and saves).
function Macros:getValues()
  local out = {}
  for _, n in ipairs(self.order) do out[n] = self.macros[n].target end
  return out
end

--- m:setValues(t [, seconds [, curve]]) -> true. Restores the macros named in t, like m:set for each.
--- An unknown name is an error and nothing changes. Macros missing from t keep their values.
function Macros:setValues(t, seconds, curve)
  local fn = "macros.setValues"
  if type(t) ~= "table" then error(fn .. ": values must be a table from m:getValues()", 2) end
  for k, v in pairs(t) do
    if type(k) ~= "string" or not self.macros[k] then error(fn .. ": no macro named " .. show(k), 2) end
    finiteArg(v, fn, "value for " .. show(k), 3)
  end
  if seconds ~= nil then rangeArg(seconds, fn, "seconds", 0, nil, 3) end
  if curve ~= nil then curveArg(curve, fn, 2, false) end
  for _, n in ipairs(self.order) do
    if t[n] ~= nil then startMove(self.macros[n], t[n], seconds, curve, fn) end
  end
  return true
end

return macros

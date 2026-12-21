--- Human units for lovevox (F5): pct, real, display, and hz / dB / semitones where the units table knows the controller.
--- require("sunvox.units") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.units") attaches to require("lib.sunvox") instead.
--
-- Units: "pct" (0..100 across the real range min..max, 50 = centre on bipolar controllers), "real", "display",
-- "hz", "db", "semitones". Values are converted to a real integer (rounded) and written with scaled = 0.
-- Out-of-range values raise an error naming the range in that unit (no silent clamping).
-- The only module state is the units table, which units.define extends.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.units$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local finiteArg, rangeArg = A.finiteArg, A.rangeArg

local units = {}
local HUGE = math.huge
local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end
local function show(v)
  if type(v) == "string" then return "'" .. v .. "'" end
  if type(v) == "number" then return tostring(v) end
  return type(v)
end
local function fmt(v)
  if v == -HUGE then return "-inf" end
  if v == HUGE then return "inf" end
  if v == math.floor(v) then return tostring(v) end
  return ("%.4g"):format(v)
end

-- Units table: [module type][controller name] = spec. Only verified entries (see README).
local TABLE = {
  ["Filter"] = { ["Freq"] = { hz = true } },
  ["Filter Pro"] = { ["Freq"] = { hz = true }, ["Volume"] = { db = 32768 } },
  ["Analog generator"] = { ["F.freq"] = { hz = true } },
  ["Echo"] = { ["F.freq"] = { hz = true }, ["Dry"] = { db = 256 } },   -- Wet is not a unity gain (README)
  ["Distortion"] = { ["Freq"] = { hz = true } },
  ["Amplifier"] = { ["Volume"] = { db = 256 } },
  ["EQ"] = { ["Low"] = { db = 256 }, ["Middle"] = { db = 256 }, ["High"] = { db = 256 } },
  ["Delay"] = { ["Dry"] = { db = 256 }, ["Wet"] = { db = 256 } },
  ["Reverb"] = { ["Dry"] = { db = 256 } },                             -- Wet is not a unity gain (README)
  ["Pitch shifter"] = { ["Pitch"] = { semitones = 10 } },   -- display is tenths of a semitone (-600..600 = -60..60 st)
}

local function checkProj(proj, fn)
  if type(proj) ~= "table" or type(proj.ctlInfo) ~= "function" then error(fn .. ": proj must be a sunvox Project", 3) end
end

-- Controller info plus its units spec.
local function info(proj, module, ctl)
  local i = proj:ctlInfo(module, ctl)
  local t = TABLE[proj:getModuleType(module)]
  i.spec = t and t[i.name] or nil
  return i
end

local function validUnits(i)
  if i.type == "enum" then return { "real", "display" } end
  local out = { "pct", "real", "display" }
  if i.spec then
    if i.spec.hz then out[#out + 1] = "hz" end
    if i.spec.db then out[#out + 1] = "db" end
    if i.spec.semitones then out[#out + 1] = "semitones" end
  end
  return out
end

local function checkUnit(i, unit, fn, level)
  if unit == nil then unit = "real" end
  local valid = validUnits(i)
  for _, u in ipairs(valid) do if u == unit then return unit end end
  local quoted = {}
  for k, u in ipairs(valid) do quoted[k] = "'" .. u .. "'" end
  error(("%s: unit %s is not available for %s '%s'%s. Valid units: %s"):format(fn, show(unit),
    i.type == "enum" and "enum controller" or "controller", i.name,
    i.type == "enum" and " (enums accept only real or display)" or "", table.concat(quoted, ", ")), level or 3)
end

-- Real value -> value in `unit` (unit already checked).
local function fromReal(i, real, unit)
  if unit == "real" then return real end
  if unit == "display" then return real + i.offset end
  if unit == "pct" then
    if i.max == i.min then return 0 end
    return (real - i.min) / (i.max - i.min) * 100
  end
  if unit == "hz" then return real end
  if unit == "db" then
    if real <= 0 then return -HUGE end
    return 20 * math.log(real / i.spec.db) / math.log(10)
  end
  if unit == "semitones" then return (real + i.offset) / i.spec.semitones end
end

-- Value in `unit` -> real (not rounded, not range-checked).
local function toRealRaw(i, value, unit)
  if unit == "real" then return value end
  if unit == "display" then return value - i.offset end
  if unit == "pct" then return i.min + value / 100 * (i.max - i.min) end
  if unit == "hz" then return value end
  if unit == "db" then
    if value == -HUGE then return 0 end
    return i.spec.db * 10 ^ (value / 20)
  end
  if unit == "semitones" then return value * i.spec.semitones - i.offset end
end

-- Range of `unit` as lo, hi (in that unit), for error messages and checks.
local function unitRange(i, unit)
  local lo, hi = fromReal(i, i.min, unit), fromReal(i, i.max, unit)
  if lo > hi then lo, hi = hi, lo end
  return lo, hi
end

local function valueToReal(i, value, unit, fn, level)
  if type(value) ~= "number" or value ~= value or (value == HUGE) then
    error(("%s: value must be a number%s, got %s"):format(fn, unit == "db" and " (or -inf)" or "", show(value)), level or 3)
  end
  if value == -HUGE and unit ~= "db" then
    error(fn .. ": -inf is only valid for the 'db' unit", level or 3)
  end
  local lo, hi = unitRange(i, unit)
  local eps = 1e-9
  if value < lo - eps or value > hi + eps then
    error(("%s: %s %s is outside the range %s..%s %s of %s '%s'"):format(fn, fmt(value), unit, fmt(lo), fmt(hi), unit,
      i.type, i.name), level or 3)
  end
  local real = toRealRaw(i, value, unit)
  real = math.floor(real + 0.5)
  if real < i.min then real = i.min end
  if real > i.max then real = i.max end
  return real
end

--- units.toReal(proj, module, ctl, value, unit) -> real integer
function units.toReal(proj, module, ctl, value, unit)
  checkProj(proj, "units.toReal")
  local i = info(proj, module, ctl)
  unit = checkUnit(i, unit, "units.toReal", 3)
  local real = valueToReal(i, value, unit, "units.toReal", 3)
  return real
end

--- units.fromReal(proj, module, ctl, real, unit) -> value in unit
function units.fromReal(proj, module, ctl, real, unit)
  checkProj(proj, "units.fromReal")
  finiteArg(real, "units.fromReal", "real")
  local i = info(proj, module, ctl)
  unit = checkUnit(i, unit, "units.fromReal", 3)
  return fromReal(i, real, unit)
end

--- Units valid for a controller.
function units.getUnits(proj, module, ctl)
  checkProj(proj, "units.getUnits")
  return validUnits(info(proj, module, ctl))
end

--- Write a controller in a human unit. Returns true, or nil, err if the engine refuses the write.
function units.setCtl(proj, module, ctl, value, unit)
  checkProj(proj, "units.setCtl")
  local i = info(proj, module, ctl)
  unit = checkUnit(i, unit, "units.setCtl", 3)
  local real = valueToReal(i, value, unit, "units.setCtl", 3)
  local r, err = proj:ctl(module, i.index, real, { scaled = 0 })
  if r == nil then return nil, err end
  return true
end

-- Current real value: last written (converted to real) if lovevox wrote it, else real readback.
local function currentReal(proj, module, i)
  local v, scaled = proj:getLastWritten(module, i.index)
  if v == nil then return proj:getCtl(module, i.index, 0) end
  if scaled == 0 then return v end
  if scaled == 2 then return v - i.offset end
  -- LV16: an enum stores its index as sent in every scaling mode; it is not a 0..32768 fraction
  if i.type == "enum" then return v end
  if i.max == i.min then return i.min end
  return math.floor(i.min + v * (i.max - i.min) / 32768 + 0.5)
end

--- Read a controller in a human unit (rounded to the real step).
function units.getCtl(proj, module, ctl, unit)
  checkProj(proj, "units.getCtl")
  local i = info(proj, module, ctl)
  unit = checkUnit(i, unit, "units.getCtl", 3)
  return fromReal(i, currentReal(proj, module, i), unit)
end

--- Ramp a controller to `target` in a human unit. curve "db" (dB controllers only) ramps linearly in dB.
function units.rampCtl(proj, module, ctl, target, seconds, curve, unit)
  checkProj(proj, "units.rampCtl")
  local i = info(proj, module, ctl)
  unit = checkUnit(i, unit, "units.rampCtl", 3)
  local real = valueToReal(i, target, unit, "units.rampCtl", 3)
  if curve == "db" then
    if not i.spec or not i.spec.db then
      error(("units.rampCtl: curve 'db' needs a controller with a dB unit, and '%s' has none"):format(i.name), 2)
    end
    local from = currentReal(proj, module, i)
    local unity = i.spec.db
    local function dbOf(r) if r <= 0 then return nil end return 20 * math.log(r / unity) / math.log(10) end
    local a, b = dbOf(from), dbOf(real)
    if a and b then
      -- progress p (after the caller's curve) -> real value on the dB line from `from` to `real`
      local f = function(p) return (unity * 10 ^ ((a + (b - a) * p) / 20) - from) / (real - from) end
      if real ~= from then
        return proj:ctlRamp(module, i.index, real, seconds, f, { scaled = 0 })
      end
    end
    -- silent start or target: fall back to a linear ramp in real gain
    curve = "linear"                                   -- LV16: "db" is not a ramp curve of proj:ctlRamp
  end
  return proj:ctlRamp(module, i.index, real, seconds, curve, { scaled = 0 })
end

--- Add or replace a units-table entry. spec: { hz = true } | { db = unityReal } | { semitones = realPerSemitone }.
function units.define(moduleType, ctlName, spec)
  local fn = "units.define"
  if type(moduleType) ~= "string" or moduleType == "" then error(fn .. ": moduleType must be a non-empty string", 2) end
  if type(ctlName) ~= "string" or ctlName == "" then error(fn .. ": ctlName must be a non-empty string", 2) end
  local forms = "valid forms: { hz = true }, { db = unityReal }, { semitones = realPerSemitone }"
  if type(spec) ~= "table" then error(fn .. ": spec must be a table; " .. forms, 2) end
  local n, key = 0, nil
  for k in pairs(spec) do n = n + 1; key = k end
  if n ~= 1 or not (key == "hz" or key == "db" or key == "semitones") then
    error(fn .. ": spec must have exactly one key; " .. forms, 2)
  end
  local clean
  if key == "hz" then
    if spec.hz ~= true then error(fn .. ": hz must be true; " .. forms, 2) end
    clean = { hz = true }
  elseif key == "db" then
    if not isFinite(spec.db) or spec.db <= 0 then error(fn .. ": db (unity real value) must be a number > 0; " .. forms, 2) end
    clean = { db = spec.db }
  else
    if not isFinite(spec.semitones) or spec.semitones <= 0 then
      error(fn .. ": semitones (real steps per semitone) must be a number > 0; " .. forms, 2)
    end
    clean = { semitones = spec.semitones }
  end
  TABLE[moduleType] = TABLE[moduleType] or {}
  TABLE[moduleType][ctlName] = clean
end

return units

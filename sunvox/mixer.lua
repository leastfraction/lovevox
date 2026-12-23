--- Slot mixer for lovevox (v1.4 E7): mixes several SunVox slots (Project instances) under one named mixer,
--- with per-slot gain (linear or dB), smooth fades, mute/solo, and crossfades between slots.
--- require("sunvox.mixer") from the repo root. A vendored copy loaded as require("lib.sunvox.mixer")
--- attaches to require("lib.sunvox") instead.
--
-- Levels go to SunVox's native per-slot volume (sv_volume, through proj:volume), so the mixer works the same
-- with SunVox's own audio device and with D0 sunvox/output.lua: both render every open slot and sum them,
-- so nothing is rendered twice and no PCM is copied.
--
--   effective = gain * master * (muted or silenced by another slot's solo ? 0 : 1)
--   proj:volume(round(effective * maxVolume) / 256)
--
-- Mute and solo follow sunvox/buses.lua: while any slot is soloed, slots that are not soloed are silent,
-- and a muted slot stays silent even when it is soloed.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.mixer$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local rangeArg, finiteArg, intArg = A.rangeArg, A.finiteArg, A.intArg

local mixer = {}
local Mixer = {}
Mixer.__index = Mixer

local HALF_PI = math.pi * 0.5

local function show(v)
  if type(v) == "string" then return ("%q"):format(v) end
  return tostring(v)
end
local function clamp01(v)
  if v < 0 then return 0 elseif v > 1 then return 1 end
  return v
end
local function idArg(v, what, fn, level)
  if type(v) ~= "string" or v == "" then
    error(fn .. ": " .. what .. " must be a non-empty string, got " .. show(v), level or 3)
  end
  return v
end
local function boolArg(v, what, fn, level)
  if type(v) ~= "boolean" then error(fn .. ": " .. what .. " must be true or false, got " .. show(v), level or 3) end
  return v
end
local function checkKeys(t, allowed, fn, what, level)
  if type(t) ~= "table" then error(fn .. ": " .. what .. " must be a table, got " .. show(t), level or 3) end
  local bad = {}
  for k in pairs(t) do if not allowed[k] then bad[#bad + 1] = tostring(k) end end
  if #bad > 0 then
    table.sort(bad)
    local ok = {}
    for k in pairs(allowed) do ok[#ok + 1] = k end
    table.sort(ok)
    error(fn .. ": unknown " .. what .. " key " .. table.concat(bad, ", ") .. ". Valid keys: "
      .. table.concat(ok, ", "), level or 3)
  end
end
local function isProj(v)
  return type(v) == "table" and type(v.volume) == "function" and type(v.note) == "function"
end
local function projOpen(p)
  if type(p.isClosed) == "function" then return not p:isClosed() end
  return true
end

local CURVES = { equal_power = true, linear = true }
local function checkCurve(v, fn, what, level)
  if v == nil then return nil end
  if not CURVES[v] then
    error(fn .. ": " .. what .. ' must be "equal_power" or "linear", got ' .. show(v), level or 3)
  end
  return v
end
local function secsArg(v, fn, level)
  if type(v) ~= "number" or v ~= v or v < 0 or v == math.huge then
    error(fn .. ": seconds must be a finite number >= 0, got " .. show(v), level or 3)
  end
  return v
end
local function gainArg(v, what, fn, level)
  rangeArg(v, fn, what, 0, 1, level or 3)
  return v
end
local function dbToGain(db) return 10 ^ (db / 20) end
local function gainToDb(g) return g > 0 and 20 * math.log(g) / math.log(10) or -math.huge end

-- ---------------------------------------------------------------------------------------------------------
-- Applying levels
-- ---------------------------------------------------------------------------------------------------------
local function refreshClosed(mx)
  for _, id in ipairs(mx.order) do
    local s = mx.slots[id]
    if not projOpen(s.proj) then s.closed = true end
  end
end

local function anySolo(mx)
  for _, id in ipairs(mx.order) do
    local s = mx.slots[id]
    if s.solo and not s.closed then return true end
  end
  return false
end

local function silenced(mx, s, solo)
  return s.mute or (solo and not s.solo)
end

local function effectiveOf(mx, s, solo)
  if silenced(mx, s, solo) then return 0 end
  return clamp01(s.gain * mx.master)
end

-- Writes the slot's effective level to sv_volume, only when the integer volume changed.
local function applySlot(mx, s, solo)
  local eff = effectiveOf(mx, s, solo)
  s.effective = eff
  s.silenced = silenced(mx, s, solo)
  local v = math.floor(eff * s.maxVolume + 0.5)
  if v == s.written then return end
  if not projOpen(s.proj) then s.closed = true; return end
  s.written = v
  s.proj:volume(v / 256)
end

local function applyAll(mx)
  refreshClosed(mx)
  local solo = anySolo(mx)
  mx.anySolo = solo
  for _, id in ipairs(mx.order) do applySlot(mx, mx.slots[id], solo) end
end

local function slotOf(mx, id, fn)
  idArg(id, "slot id", fn, 3)
  local s = mx.slots[id]
  if not s then error(fn .. ": no slot named " .. show(id), 3) end
  return s
end

-- Shape of a fade's progress: linear, or the equal-power sine.
local function shape(curve, u)
  if curve == "equal_power" then return math.sin(u * HALF_PI) end
  return u
end

-- ---------------------------------------------------------------------------------------------------------
-- Constructor and slots
-- ---------------------------------------------------------------------------------------------------------
local NEW_KEYS = { master = true, curve = true }

--- mixer.new([opts]) -> mixer.
--- opts: master (0..1, 1), curve (default crossfade curve: "equal_power" or "linear"; "equal_power").
function mixer.new(opts)
  local fn = "mixer.new"
  if opts == nil then opts = {} end
  checkKeys(opts, NEW_KEYS, fn, "opts", 3)
  local master = opts.master == nil and 1 or gainArg(opts.master, "master", fn, 4)
  local curve = checkCurve(opts.curve, fn, "curve", 3) or "equal_power"
  local mx = setmetatable({ master = master, curve = curve, slots = {}, order = {}, anySolo = false }, Mixer)
  return mx
end

local SLOT_KEYS = { gain = true, db = true, mute = true, solo = true, maxVolume = true }

--- mx:addSlot(id, proj [, opts]) -> id.
--- opts: gain (0..1, 1), db (dB, overrides gain: -6 -> about 0.5), mute (false), solo (false),
--- maxVolume (1..256, 256: the slot's volume ceiling in sv_volume units).
--- Refuses a duplicate id or a project that is already a slot of this mixer.
function Mixer:addSlot(id, proj, opts)
  local fn = "mixer:addSlot"
  idArg(id, "slot id", fn, 3)
  if self.slots[id] then error(fn .. ": slot " .. show(id) .. " already exists", 2) end
  if not isProj(proj) then error(fn .. ": proj must be a sunvox Project, got " .. show(proj), 2) end
  if not projOpen(proj) then error(fn .. ": project is closed", 2) end
  for _, other in ipairs(self.order) do
    if self.slots[other].proj == proj then
      error(fn .. ": this project is already slot " .. show(other), 2)
    end
  end
  if opts == nil then opts = {} end
  checkKeys(opts, SLOT_KEYS, fn, "opts", 3)
  local gain = 1
  if opts.gain ~= nil then gain = gainArg(opts.gain, "gain", fn, 4) end
  if opts.db ~= nil then gain = clamp01(dbToGain(finiteArg(opts.db, fn, "db", 3))) end
  if opts.mute ~= nil then boolArg(opts.mute, "mute", fn, 3) end
  if opts.solo ~= nil then boolArg(opts.solo, "solo", fn, 3) end
  local maxVolume = opts.maxVolume == nil and 256 or intArg(opts.maxVolume, fn, "maxVolume", 1, 256, 3)
  local s = { id = id, proj = proj, gain = gain, mute = opts.mute == true, solo = opts.solo == true,
    maxVolume = maxVolume, fade = nil, written = nil, effective = 0, silenced = false }
  self.slots[id] = s
  self.order[#self.order + 1] = id
  applyAll(self)
  return id
end

--- mx:removeSlot(id) -> true. Forgets the slot; the project's volume is left as it was last set.
function Mixer:removeSlot(id)
  local fn = "mixer:removeSlot"
  slotOf(self, id, fn)
  self.slots[id] = nil
  for i, x in ipairs(self.order) do if x == id then table.remove(self.order, i); break end end
  applyAll(self)
  return true
end

local function view(mx, s)
  return { id = s.id, proj = s.proj, gain = s.gain, db = gainToDb(s.gain), effectiveGain = s.effective,
    mute = s.mute, solo = s.solo, silenced = s.silenced, maxVolume = s.maxVolume,
    volume = s.written or 0, fading = s.fade ~= nil, fadeTarget = s.fade and s.fade.to or nil,
    closed = s.closed or false }
end

--- mx:getSlot(id) -> { id, proj, gain, db, effectiveGain, mute, solo, silenced, maxVolume, volume, fading,
--- fadeTarget, closed } (a copy).
function Mixer:getSlot(id)
  local fn = "mixer:getSlot"
  local s = slotOf(self, id, fn)
  local v = view(self, s)
  return v
end

--- mx:listSlots() -> ids in add order.
function Mixer:listSlots()
  local out = {}
  for i, id in ipairs(self.order) do out[i] = id end
  return out
end

-- ---------------------------------------------------------------------------------------------------------
-- Gain, master, mute, solo
-- ---------------------------------------------------------------------------------------------------------
local function setSlotGain(mx, s, g)
  s.fade = nil
  s.gain = g
  applyAll(mx)
end

--- mx:setGain(id, gain) -> gain. Sets the slot gain (0..1) at once and cancels any fade on it.
function Mixer:setGain(id, gain)
  local fn = "mixer:setGain"
  local s = slotOf(self, id, fn)
  gainArg(gain, "gain", fn, 4)
  setSlotGain(self, s, gain)
  return gain
end

--- mx:setDb(id, db) -> gain. Sets the slot gain from decibels (clamped to 0..1) and cancels any fade on it.
function Mixer:setDb(id, db)
  local fn = "mixer:setDb"
  local s = slotOf(self, id, fn)
  finiteArg(db, fn, "db", 3)
  local g = clamp01(dbToGain(db))
  setSlotGain(self, s, g)
  return g
end

--- mx:getGain(id) -> the slot's own gain (0..1), before master, mute and solo.
function Mixer:getGain(id)
  local fn = "mixer:getGain"
  local s = slotOf(self, id, fn)
  return s.gain
end

--- mx:getEffectiveGain(id) -> the gain actually applied (gain * master, 0 when muted or silenced by solo).
function Mixer:getEffectiveGain(id)
  local fn = "mixer:getEffectiveGain"
  local s = slotOf(self, id, fn)
  return s.effective
end

--- mx:setMaster(gain) -> gain (0..1).
function Mixer:setMaster(gain)
  local fn = "mixer:setMaster"
  gainArg(gain, "gain", fn, 4)
  self.master = gain
  applyAll(self)
  return gain
end

--- mx:setMasterDb(db) -> master gain.
function Mixer:setMasterDb(db)
  local fn = "mixer:setMasterDb"
  finiteArg(db, fn, "db", 3)
  self.master = clamp01(dbToGain(db))
  applyAll(self)
  return self.master
end

function Mixer:getMaster() return self.master end

--- mx:setMute(id [, on]) -> on. on omitted means true.
function Mixer:setMute(id, on)
  local fn = "mixer:setMute"
  local s = slotOf(self, id, fn)
  if on == nil then on = true end
  boolArg(on, "on", fn, 3)
  s.mute = on
  applyAll(self)
  return on
end

--- mx:setSolo(id [, on]) -> on. on omitted means true. While any slot is soloed, the others are silent.
function Mixer:setSolo(id, on)
  local fn = "mixer:setSolo"
  local s = slotOf(self, id, fn)
  if on == nil then on = true end
  boolArg(on, "on", fn, 3)
  s.solo = on
  applyAll(self)
  return on
end

function Mixer:isMuted(id) local s = slotOf(self, id, "mixer:isMuted"); return s.mute end
function Mixer:isSolo(id) local s = slotOf(self, id, "mixer:isSolo"); return s.solo end

-- ---------------------------------------------------------------------------------------------------------
-- Fades and crossfades
-- ---------------------------------------------------------------------------------------------------------
local FADE_KEYS = { curve = true }

local function startFade(s, target, secs, curve)
  if secs <= 0 then
    s.fade = nil
    s.gain = target
  else
    s.fade = { from = s.gain, to = target, t = 0, dur = secs, curve = curve }
  end
end

--- mx:fadeTo(id, targetGain, secs [, opts]) -> id. Fades the slot gain to targetGain over secs;
--- secs == 0 applies at once. opts.curve: "linear" (default for a single fade) or "equal_power"
--- (progress shaped by sin, quick at first when fading out).
function Mixer:fadeTo(id, targetGain, secs, opts)
  local fn = "mixer:fadeTo"
  local s = slotOf(self, id, fn)
  gainArg(targetGain, "targetGain", fn, 4)
  secsArg(secs, fn, 3)
  if opts == nil then opts = {} end
  checkKeys(opts, FADE_KEYS, fn, "opts", 3)
  local curve = checkCurve(opts.curve, fn, "curve", 3) or "linear"
  startFade(s, targetGain, secs, curve)
  applyAll(self)
  return id
end

local XFADE_KEYS = { curve = true, target = true }

--- mx:crossfade(fromId, toId, secs [, opts]) -> fromId, toId. Fades fromId to 0 and toId to opts.target (1)
--- over secs. opts.curve defaults to the mixer's curve ("equal_power"). secs == 0 applies at once.
function Mixer:crossfade(fromId, toId, secs, opts)
  local fn = "mixer:crossfade"
  local a = slotOf(self, fromId, fn)
  local b = slotOf(self, toId, fn)
  if a == b then error(fn .. ": fromId and toId must be different slots", 2) end
  secsArg(secs, fn, 3)
  if opts == nil then opts = {} end
  checkKeys(opts, XFADE_KEYS, fn, "opts", 3)
  local curve = checkCurve(opts.curve, fn, "curve", 3) or self.curve
  local target = opts.target == nil and 1 or gainArg(opts.target, "target", fn, 4)
  if curve == "equal_power" then
    -- both legs share one progress; the fading-in leg uses sin, the fading-out leg cos
    if secs <= 0 then
      a.fade, b.fade, a.gain, b.gain = nil, nil, 0, target
    else
      a.fade = { from = a.gain, to = 0, t = 0, dur = secs, curve = "ep_out" }
      b.fade = { from = b.gain, to = target, t = 0, dur = secs, curve = "ep_in" }
    end
  else
    startFade(a, 0, secs, "linear")
    startFade(b, target, secs, "linear")
  end
  applyAll(self)
  return fromId, toId
end

--- mx:update(dt) -> number of fades still running. Advances fades and applies effective volumes.
function Mixer:update(dt)
  local fn = "mixer:update"
  if type(dt) ~= "number" or dt ~= dt or dt < 0 or dt == math.huge then
    error(fn .. ": dt must be a finite number >= 0, got " .. show(dt), 2)
  end
  local running = 0
  for _, id in ipairs(self.order) do
    local s = self.slots[id]
    local f = s.fade
    if f then
      f.t = f.t + dt
      local u = clamp01(f.t / f.dur)
      if u >= 1 then
        s.gain = f.to
        s.fade = nil
      else
        local k
        if f.curve == "ep_in" then k = math.sin(u * HALF_PI)
        elseif f.curve == "ep_out" then k = 1 - math.cos(u * HALF_PI)
        else k = shape(f.curve, u) end
        s.gain = f.from + (f.to - f.from) * k
        running = running + 1
      end
    end
  end
  applyAll(self)
  return running
end

--- mx:isFading([id]) -> true while the slot (or, without id, any slot) is fading.
function Mixer:isFading(id)
  if id ~= nil then
    local s = slotOf(self, id, "mixer:isFading")
    return s.fade ~= nil
  end
  for _, x in ipairs(self.order) do if self.slots[x].fade then return true end end
  return false
end

--- mx:getTelemetry() -> { master, curve, slotCount, anySolo, slots = { { id, gain, effectiveGain, mute,
--- solo, silenced, fading, fadeTarget, volume, maxVolume }, ... } } in add order. Plain data.
function Mixer:getTelemetry()
  local slots = {}
  for i, id in ipairs(self.order) do
    local s = self.slots[id]
    slots[i] = { id = id, gain = s.gain, effectiveGain = s.effective, mute = s.mute, solo = s.solo,
      silenced = s.silenced, fading = s.fade ~= nil, fadeTarget = s.fade and s.fade.to or nil,
      volume = s.written or 0, maxVolume = s.maxVolume }
  end
  return { master = self.master, curve = self.curve, slotCount = #self.order, anySolo = self.anySolo, slots = slots }
end

return mixer

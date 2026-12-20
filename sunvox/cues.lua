--- Cues and elements for lovevox (D2): named verbs the game calls, built from reusable sound elements.
--- require("sunvox.cues") from the repo root. A vendored copy loaded as require("lib.sunvox.cues")
--- attaches to require("lib.sunvox") instead.
--
-- An element is a reusable sound: a note (note, freq, or degree + scale) on a module, with optional jitter
-- (pitch, velocity, pan), chance, cooldown, a per-element voice limit with stealing, and variants picked
-- round-robin, at random, or by weight. A cue is a named list of steps: play an element, fire another cue,
-- set or ramp a macro, set, ramp or pulse a controller, emit an event to c:on handlers, stop a running cue,
-- or call a function. Steps run at the cue's start or after a delay in seconds (at) or beats (atBeats).
--
-- Timing. Without a clock, cues run their delays on a seconds counter advanced by c:update(dt), and notes are
-- played with proj:note / noteFreq (frame time). With a clock, a cue is anchored on a beat: its start, or the
-- next boundary when it is quantized. Each step gets a beat (atBeats, or at converted at the current tempo),
-- and everything is scheduled on the clock:
--   element notes   clock:at(beat, event table), stamped by the clock inside its lookahead window, so they land
--                   on the sample even when the cue starts on a bar boundary
--   other steps     clock:at(beat, fn). Clock function callbacks run at frame time once the beat has passed.
-- A quantized cue whose boundary is within the clock's lookahead window when it is fired is scheduled at once;
-- otherwise cues checks in c:update and schedules it once the boundary comes within the window. Element steps
-- later in a cue wait the same way. Quantized notes are therefore stamped whenever the lookahead is at least
-- one frame. quant without a clock (or with a stopped clock) falls back to immediate.
--
-- Voices. Every note an element starts is one of that element's voices, on an explicit track that cues picks
-- from the project's auto-track range, preferring free tracks, so it never takes a track another note holds
-- unless every track is busy. A voice is released only while its own note record is still the one on its
-- track, so a stolen or reused track is never touched. Every voice gets a note-off: its duration, or
-- DEFAULT_HOLD seconds (DEFAULT_HOLD_BEATS on a clock) when it has none, so nothing hangs.
--
-- Engine errors (a refused note, a closed project) and handler errors are collected and returned by c:update
-- as nil, err. error() is for bad arguments and unknown names. Define-time validation rejects unknown keys,
-- so typos fail when the data loads, not when a cue fires.
--
-- Call c:update(dt) once per frame after clock:update(dt), sunvox.update(dt) and macros:update(dt).
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.cues$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local rngMod = require(parentName .. ".rng")
local A = sunvox._args
local finiteArg, rangeArg, intArg = A.finiteArg, A.rangeArg, A.intArg

local checkStopOpts
local cues = {}
local Cues = {}
Cues.__index = Cues
local Handle = {}
Handle.__index = Handle

local HUGE = math.huge
local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end
local function strip(e) return tostring(e):gsub("^.-:%d+: ", "") end

local DEFAULT_SEED = 13829125
local DEFAULT_HOLD = 30          -- seconds a voice without a duration may ring before cues releases it
local DEFAULT_HOLD_BEATS = 64    -- the same, in beats, when the voice is scheduled on a clock
local MAX_DEPTH = 8              -- nested cue steps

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
  if type(c) == "string" and sunvox.curves[c] then return end
  local names = {}
  for k in pairs(sunvox.curves) do names[#names + 1] = k end
  table.sort(names)
  error(fn .. ": " .. what .. ": unknown curve " .. show(c) .. ". Available: " .. table.concat(names, ", ")
    .. " (or pass a function)", (level or 3) + 1)
end

-- subdivisions (same names as sunvox.clock)
local SUBS = [["bar", "beat", "line", "1/4", "1/8", "1/16" or a number of beats > 0]]
local function subBeats(clock, sub, fn, what, level)
  if type(sub) == "number" then
    if isFinite(sub) and sub > 0 then return sub end
  elseif sub == "bar" then return clock and clock.beatsPerBar or 4
  elseif sub == "beat" or sub == "1/4" then return 1
  elseif sub == "line" then return clock and clock.lpb and 1 / clock.lpb or 1
  elseif sub == "1/8" then return 0.5
  elseif sub == "1/16" then return 0.25 end
  error(fn .. ": " .. what .. ": bad subdivision " .. show(sub) .. ". Valid: " .. SUBS, (level or 3) + 1)
end

local DUR_NAMES = { bar = true, beat = true, line = true, ["1/4"] = true, ["1/8"] = true, ["1/16"] = true }

local function isProject(p) return type(p) == "table" and type(p.note) == "function" and type(p.module) == "function" end
local function isClock(c) return type(c) == "table" and type(c.getBeat) == "function" and type(c.at) == "function" end
local function isStream(s) return type(s) == "table" and type(s.float) == "function" end
local function isScale(s) return type(s) == "table" and type(s.getNote) == "function" end
local function isBuses(b)
  return type(b) == "table" and type(b.request) == "function" and type(b.admit) == "function"
    and type(b.release) == "function"
end
local function isMacros(m) return type(m) == "table" and type(m.set) == "function" and type(m.getTarget) == "function" end

local function clockLive(self)
  local c = self.clock
  return c ~= nil and c.running ~= false
end

local function fail(self, err)
  if err and not self.err then self.err = tostring(err) end
end

-- construction ---------------------------------------------------------------------------------------------
local NEW_KEYS = { proj = true, clock = true, rng = true, macros = true, seed = true, buses = true, log = true }

--- cues.new(opts) -> cues.
--- opts.proj: default project for elements and controller steps. opts.clock: optional sunvox.clock clock, for
--- quantized starts and stops and atBeats delays. opts.macros: optional sunvox.macros, for macro steps.
--- opts.rng: optional sunvox.rng stream; cues uses a child stream "cues" of it, so the caller's stream is not
--- advanced. Without opts.rng, an internal stream from opts.seed (default a fixed seed) is used.
--- opts.buses: optional sunvox.buses, for elements with bus = name (D3): they ask the bus budget before
--- playing and count as active voices on the bus while they sound.
function cues.new(opts)
  local fn = "cues.new"
  opts = tableArg(opts, fn, "opts", 2)
  unknownKeys(opts, NEW_KEYS, "opts", fn, 2)
  if opts.proj ~= nil and not isProject(opts.proj) then error(fn .. ": opts.proj must be a SunVox project", 2) end
  if opts.clock ~= nil and not isClock(opts.clock) then error(fn .. ": opts.clock must be a sunvox.clock clock", 2) end
  if opts.macros ~= nil and not isMacros(opts.macros) then error(fn .. ": opts.macros must be a sunvox.macros object", 2) end
  if opts.rng ~= nil and not isStream(opts.rng) then error(fn .. ": opts.rng must be a sunvox.rng stream", 2) end
  if opts.buses ~= nil and not isBuses(opts.buses) then error(fn .. ": opts.buses must be a sunvox.buses object", 2) end
  local stream
  if opts.rng ~= nil then
    stream = type(opts.rng.child) == "function" and opts.rng:child("cues") or opts.rng
  else
    local seed = opts.seed == nil and DEFAULT_SEED or opts.seed
    local ok, s = pcall(rngMod.newStream, seed)
    if not ok then error(fn .. ": opts.seed: " .. strip(s), 2) end
    stream = s
  end
  if opts.log ~= nil and opts.log ~= false then
    if type(opts.log) ~= "number" or opts.log ~= math.floor(opts.log) or opts.log < 1 then
      error(fn .. ": opts.log must be a whole number >= 1 (ring-buffer size) or false, got " .. show(opts.log), 2)
    end
  end
  local self = setmetatable({
    proj = opts.proj, clock = opts.clock, macros = opts.macros, rng = stream, buses = opts.buses,
    elements = {}, cues = {}, handlers = {}, voices = {}, instances = {}, fades = {},
    time = 0, serial = 0, depth = 0, panBase = {}, reserved = setmetatable({}, { __mode = "k" }),
  }, Cues)
  if type(opts.log) == "number" then self:enableLog(opts.log) end
  return self
end

-- elements -------------------------------------------------------------------------------------------------
local SOUND_KEYS = { proj = true, module = true, note = true, freq = true, degree = true, scale = true, vel = true,
  duration = true, durationBeats = true, jitter = true, panCtl = true }
local ELEMENT_KEYS = { chance = true, cooldown = true, voices = true, steal = true, variants = true, pick = true,
  bus = true, priority = true }
for k in pairs(SOUND_KEYS) do ELEMENT_KEYS[k] = true end
local VARIANT_KEYS = { weight = true }
for k in pairs(SOUND_KEYS) do VARIANT_KEYS[k] = true end
local JITTER_KEYS = { pitch = true, vel = true, pan = true }
local PITCH_KINDS = { "note", "freq", "degree" }
local function checkJitter(j, what, fn)
  if j == nil then return nil end
  if type(j) ~= "table" then error(fn .. ": " .. what .. ": jitter must be a table", 3) end
  unknownKeys(j, JITTER_KEYS, what .. " jitter", fn, 3)
  local out = {}
  for _, k in ipairs({ "pitch", "vel", "pan" }) do
    if j[k] ~= nil then
      rangeArg(j[k], fn, what .. ": jitter." .. k, 0, nil, 4)
      out[k] = j[k]
    end
  end
  return out
end

-- Validate the sound fields of an element or variant. Returns a copy.
local function checkSound(t, what, fn, defaultProj)
  local out = {}
  for k in pairs(SOUND_KEYS) do out[k] = t[k] end
  if out.proj ~= nil and not isProject(out.proj) then error(fn .. ": " .. what .. ": proj must be a SunVox project", 3) end
  local kinds = 0
  for _, k in ipairs(PITCH_KINDS) do if out[k] ~= nil then kinds = kinds + 1 end end
  if kinds > 1 then error(fn .. ": " .. what .. ": give only one of note, freq, degree", 3) end
  if out.note ~= nil then
    local ok, e = pcall(sunvox.noteNumber, out.note)
    if not ok then error(fn .. ": " .. what .. ": " .. strip(e), 3) end
  end
  if out.freq ~= nil and (not isFinite(out.freq) or out.freq <= 0) then
    error(fn .. ": " .. what .. ": freq must be a finite number > 0 (Hz), got " .. show(out.freq), 3)
  end
  if out.degree ~= nil then
    finiteArg(out.degree, fn, what .. ": degree", 4)
    if out.scale ~= nil and not isScale(out.scale) then
      error(fn .. ": " .. what .. ": scale must be a sunvox.music scale", 3)
    end
  elseif out.scale ~= nil then
    error(fn .. ": " .. what .. ": scale needs degree", 3)
  end
  if out.vel ~= nil then rangeArg(out.vel, fn, what .. ": vel", 0, 1, 4) end
  if out.duration ~= nil then
    if type(out.duration) == "string" then
      if not DUR_NAMES[out.duration] then
        error(fn .. ": " .. what .. ": bad duration " .. show(out.duration) .. ". Valid: " .. SUBS, 3)
      end
    else
      rangeArg(out.duration, fn, what .. ": duration", 0, nil, 4)
    end
  end
  if out.durationBeats ~= nil then rangeArg(out.durationBeats, fn, what .. ": durationBeats", 0, nil, 4) end
  if out.duration ~= nil and out.durationBeats ~= nil then
    error(fn .. ": " .. what .. ": give duration or durationBeats, not both", 3)
  end
  out.jitter = checkJitter(out.jitter, what, fn)
  if out.panCtl ~= nil and not ((type(out.panCtl) == "string" and out.panCtl ~= "") or
      (type(out.panCtl) == "number" and out.panCtl >= 0 and out.panCtl == math.floor(out.panCtl))) then
    error(fn .. ": " .. what .. ": panCtl must be a controller name or index", 3)
  end
  if out.module ~= nil and type(out.module) ~= "string" and type(out.module) ~= "number" then
    error(fn .. ": " .. what .. ": module must be a name or number", 3)
  end
  -- names are resolved now when the project is known, so typos fail at define time
  local proj = out.proj or defaultProj
  if proj and not proj:isClosed() then
    if out.module ~= nil then
      local ok, e = pcall(proj.module, proj, out.module)
      if not ok then error(fn .. ": " .. what .. ": " .. strip(e), 3) end
    end
    if out.panCtl ~= nil and out.module ~= nil then
      local ok, e = pcall(proj.ctlIndex, proj, out.module, out.panCtl)
      if not ok then error(fn .. ": " .. what .. ": panCtl: " .. strip(e), 3) end
    end
  end
  return out
end

--- c:defineElement(name, def) -> name. Replaces an element of the same name.
--- def: proj, module, note | freq | degree (+ scale), vel (0..1), duration (seconds or subdivision name) |
--- durationBeats, jitter = { pitch = semitones, vel = 0..1, pan = 0..1 }, panCtl (default "Panning", then
--- "Pan"; skipped when the module has neither), chance (1), cooldown (0 s), voices (no limit),
--- steal ("oldest" | "none", default "oldest"), variants = { { ...sound fields..., weight = 1 }, ... },
--- pick ("random" | "roundRobin" | "weighted", default "random"), bus (a bus name on opts.buses) and
--- priority (default the bus priority). An element with a bus asks that bus's budget before it plays.
function Cues:defineElement(name, def)
  local fn = "cues.defineElement"
  nameArg(name, fn, "element name", 2)
  if type(def) ~= "table" then error(fn .. ": def must be a table, got " .. type(def), 2) end
  local what = "element '" .. name .. "'"
  unknownKeys(def, ELEMENT_KEYS, what, fn, 2)
  local e = checkSound(def, what, fn, self.proj)
  if def.chance ~= nil then rangeArg(def.chance, fn, what .. ": chance", 0, 1, 3) end
  if def.cooldown ~= nil then rangeArg(def.cooldown, fn, what .. ": cooldown", 0, nil, 3) end
  if def.voices ~= nil then intArg(def.voices, fn, what .. ": voices", 1, nil, 3) end
  if def.steal ~= nil and def.steal ~= "oldest" and def.steal ~= "none" then
    error(fn .. ": " .. what .. ": steal must be \"oldest\" or \"none\", got " .. show(def.steal), 2)
  end
  if def.pick ~= nil and def.pick ~= "random" and def.pick ~= "roundRobin" and def.pick ~= "weighted" then
    error(fn .. ": " .. what .. ": pick must be \"random\", \"roundRobin\" or \"weighted\", got " .. show(def.pick), 2)
  end
  e.chance, e.cooldown, e.voices = def.chance, def.cooldown, def.voices
  e.steal = def.steal or "oldest"
  e.pick = def.pick or "random"
  if def.bus ~= nil then nameArg(def.bus, fn, what .. ": bus", 2) end
  if def.priority ~= nil then finiteArg(def.priority, fn, what .. ": priority", 3) end
  if def.priority ~= nil and def.bus == nil then error(fn .. ": " .. what .. ": priority needs bus", 2) end
  e.bus, e.priority = def.bus, def.priority
  if def.variants ~= nil then
    if type(def.variants) ~= "table" or #def.variants == 0 then
      error(fn .. ": " .. what .. ": variants must be a non-empty array", 2)
    end
    e.variants = {}
    for i, v in ipairs(def.variants) do
      local vw = what .. " variant " .. i
      if type(v) ~= "table" then error(fn .. ": " .. vw .. " must be a table", 2) end
      unknownKeys(v, VARIANT_KEYS, vw, fn, 2)
      local vc = checkSound(v, vw, fn, e.proj or self.proj)
      if v.weight ~= nil then rangeArg(v.weight, fn, vw .. ": weight", 0, nil, 3) end
      vc.weight = v.weight
      if vc.jitter and e.jitter then   -- a variant's jitter replaces the element's, field by field
        local j = {}
        for k, x in pairs(e.jitter) do j[k] = x end
        for k, x in pairs(vc.jitter) do j[k] = x end
        vc.jitter = j
      end
      e.variants[i] = vc
    end
  elseif def.pick ~= nil then
    error(fn .. ": " .. what .. ": pick needs variants", 2)
  end
  -- every play needs a module and a pitch, from the element or from each variant
  local function pitchIn(s) return s.note ~= nil or s.freq ~= nil or s.degree ~= nil end
  local function complete(s, w, base)
    local module = s.module ~= nil and s.module or (base and base.module)
    if module == nil then error(fn .. ": " .. w .. " needs a module", 2) end
    local own = pitchIn(s)
    if not own and not (base and pitchIn(base)) then error(fn .. ": " .. w .. " needs note, freq or degree", 2) end
    local src = own and s or base
    if src.degree ~= nil then
      local scale = src.scale or s.scale or (base and base.scale)
      if not scale then error(fn .. ": " .. w .. ": degree needs a scale", 2) end
    end
  end
  if e.variants then
    for i, v in ipairs(e.variants) do complete(v, what .. " variant " .. i, e) end
  else
    complete(e, what, nil)
  end
  e.name = name
  e.rr = 0
  e.voices_ = {}
  e.lastPlay = nil
  self.elements[name] = e
  return name
end

-- cues -----------------------------------------------------------------------------------------------------
local CUE_KEYS = { steps = true, quant = true, cooldown = true, chance = true }
local STEP_KINDS = { "element", "cue", "macro", "ctl", "emit", "stop", "fn" }
local STEP_KEYS = { at = true, atBeats = true, quant = true, fade = true, element = true, cue = true, params = true,
  macro = true, to = true, seconds = true, curve = true, module = true, ctl = true, value = true, ramp = true,
  back = true, hold = true, scaled = true, from = true, emit = true, data = true, stop = true, fn = true,
  proj = true, note = true, freq = true, degree = true, vel = true, duration = true, durationBeats = true }
local OVERRIDE_KEYS = { "proj", "module", "note", "freq", "degree", "vel", "duration", "durationBeats" }

local function stepKind(s)
  local kind, n = nil, 0
  for _, k in ipairs(STEP_KINDS) do
    if s[k] ~= nil then kind = k; n = n + 1 end
  end
  if n > 1 then return nil, "more than one of element, cue, macro, ctl, emit, stop, fn" end
  if kind == nil and (s.module ~= nil or s.ctl ~= nil) then return "ctl" end
  return kind
end

local function checkStep(self, s, what, fn)
  if type(s) ~= "table" then error(fn .. ": " .. what .. " must be a table", 3) end
  unknownKeys(s, STEP_KEYS, what, fn, 3)
  local kind, why = stepKind(s)
  if not kind then error(fn .. ": " .. what .. ": " .. (why or "no step type (element, cue, macro, module + ctl, emit, stop, fn)"), 3) end
  local st = { kind = kind }
  for k in pairs(STEP_KEYS) do st[k] = s[k] end
  if st.at ~= nil then rangeArg(st.at, fn, what .. ": at", 0, nil, 4) end
  if st.atBeats ~= nil then
    rangeArg(st.atBeats, fn, what .. ": atBeats", 0, nil, 4)
    if not self.clock then error(fn .. ": " .. what .. ": atBeats needs a clock (cues.new{ clock = ... })", 3) end
  end
  if st.at ~= nil and st.atBeats ~= nil then error(fn .. ": " .. what .. ": give at or atBeats, not both", 3) end
  if st.quant ~= nil then subBeats(self.clock, st.quant, fn, what .. ": quant", 3) end
  if st.fade ~= nil then rangeArg(st.fade, fn, what .. ": fade", 0, nil, 4) end
  if (st.quant ~= nil or st.fade ~= nil) and kind ~= "stop" then
    error(fn .. ": " .. what .. ": quant and fade belong to stop steps", 3)
  end
  if kind == "element" then
    nameArg(st.element, fn, what .. ": element", 3)
    local ov = {}
    for _, k in ipairs(OVERRIDE_KEYS) do ov[k] = st[k] end
    if next(ov) ~= nil then
      -- overrides are checked like sound fields; module and pitch may come from the element
      checkSound(ov, what, fn, self.proj)
    end
  elseif kind == "cue" then
    nameArg(st.cue, fn, what .. ": cue", 3)
    if st.params ~= nil and type(st.params) ~= "table" then error(fn .. ": " .. what .. ": params must be a table", 3) end
  elseif kind == "macro" then
    nameArg(st.macro, fn, what .. ": macro", 3)
    if not self.macros then error(fn .. ": " .. what .. ": macro steps need macros (cues.new{ macros = ... })", 3) end
    if st.to == nil then error(fn .. ": " .. what .. ": a macro step needs to", 3) end
    finiteArg(st.to, fn, what .. ": to", 4)
    if st.seconds ~= nil then rangeArg(st.seconds, fn, what .. ": seconds", 0, nil, 4) end
    curveOk(st.curve, fn, what, 3)
  elseif kind == "ctl" then
    if st.module == nil then error(fn .. ": " .. what .. ": a controller step needs module", 3) end
    if st.ctl == nil then error(fn .. ": " .. what .. ": a controller step needs ctl", 3) end
    if st.value == nil and st.to == nil then error(fn .. ": " .. what .. ": a controller step needs value or to", 3) end
    if st.value ~= nil then finiteArg(st.value, fn, what .. ": value", 4) end
    if st.to ~= nil then finiteArg(st.to, fn, what .. ": to", 4) end
    for _, k in ipairs({ "ramp", "back", "hold" }) do
      if st[k] ~= nil then rangeArg(st[k], fn, what .. ": " .. k, 0, nil, 4) end
    end
    if st.from ~= nil then finiteArg(st.from, fn, what .. ": from", 4) end
    if st.back ~= nil and st.ramp == nil then error(fn .. ": " .. what .. ": back needs ramp", 3) end
    curveOk(st.curve, fn, what, 3)
    if st.proj ~= nil and not isProject(st.proj) then error(fn .. ": " .. what .. ": proj must be a SunVox project", 3) end
    local proj = st.proj or self.proj
    if not proj then error(fn .. ": " .. what .. ": no project (give proj in the step or cues.new)", 3) end
    if not proj:isClosed() then
      local ok, e = pcall(proj.ctlIndex, proj, st.module, st.ctl)
      if not ok then error(fn .. ": " .. what .. ": " .. strip(e), 3) end
    end
  elseif kind == "emit" then
    nameArg(st.emit, fn, what .. ": emit", 3)
  elseif kind == "stop" then
    if st.stop ~= true then nameArg(st.stop, fn, what .. ": stop", 3) end
  elseif kind == "fn" then
    if type(st.fn) ~= "function" then error(fn .. ": " .. what .. ": fn must be a function", 3) end
  end
  return st
end

--- c:defineCue(name, def) -> name. Replaces a cue of the same name.
--- def: an array of steps, or { steps = { ... }, quant =, cooldown = (seconds), chance = }.
--- Step: at (seconds) | atBeats (beats, needs a clock), plus one of
---   element = name (+ proj, module, note, freq, degree, vel, duration, durationBeats overrides)
---   cue = name (+ params)          macro = name, to, seconds, curve
---   module, ctl, value | to, ramp, back, hold, curve, scaled, from, proj
---   emit = event (+ data)          stop = cue name | true (this cue), quant, fade
---   fn = function(c, params, cueName)
function Cues:defineCue(name, def)
  local fn = "cues.defineCue"
  nameArg(name, fn, "cue name", 2)
  if type(def) ~= "table" then error(fn .. ": def must be a table of steps, got " .. type(def), 2) end
  local what = "cue '" .. name .. "'"
  local steps, quant, cooldown, chance = def, nil, nil, nil
  if def.steps ~= nil or def.quant ~= nil or def.cooldown ~= nil or def.chance ~= nil then
    unknownKeys(def, CUE_KEYS, what, fn, 2)
    steps = def.steps
    if type(steps) ~= "table" then error(fn .. ": " .. what .. ": steps must be an array of steps", 2) end
    quant, cooldown, chance = def.quant, def.cooldown, def.chance
  end
  if quant ~= nil then subBeats(self.clock, quant, fn, what .. ": quant", 2) end
  if cooldown ~= nil then rangeArg(cooldown, fn, what .. ": cooldown", 0, nil, 3) end
  if chance ~= nil then rangeArg(chance, fn, what .. ": chance", 0, 1, 3) end
  local list = {}
  for i, s in ipairs(steps) do list[i] = checkStep(self, s, what .. " step " .. i, fn) end
  self.cues[name] = { name = name, steps = list, quant = quant, cooldown = cooldown, chance = chance, lastFire = nil }
  return name
end

--- c:loadData(data) -> elements, cues: number defined. data = { elements = { [name] = def }, cues = { [name] = def } }.
--- Pure Lua tables, as a D4 data pack will hold them (fn steps aside). Elements load first, then cues, each in
--- name order. References to unknown elements or cues fail when the cue fires, so packs may load in parts.
function Cues:loadData(data)
  local fn = "cues.loadData"
  if type(data) ~= "table" then error(fn .. ": data must be a table", 2) end
  unknownKeys(data, { elements = true, cues = true }, "data", fn, 2)
  local ne, nc = 0, 0
  local function names(t, what)
    if t == nil then return {} end
    if type(t) ~= "table" then error(fn .. ": " .. what .. " must be a table of definitions by name", 2) end
    local out = {}
    for k in pairs(t) do
      if type(k) ~= "string" then error(fn .. ": " .. what .. " names must be strings, got " .. show(k), 2) end
      out[#out + 1] = k
    end
    table.sort(out)
    return out
  end
  for _, n in ipairs(names(data.elements, "elements")) do
    local ok, e = pcall(self.defineElement, self, n, data.elements[n])
    if not ok then error(fn .. ": " .. strip(e), 2) end
    ne = ne + 1
  end
  for _, n in ipairs(names(data.cues, "cues")) do
    local ok, e = pcall(self.defineCue, self, n, data.cues[n])
    if not ok then error(fn .. ": " .. strip(e), 2) end
    nc = nc + 1
  end
  return ne, nc
end

-- events ---------------------------------------------------------------------------------------------------
--- c:on(event, fn) -> unsubscribe function. fn(data, params, cueName) runs when a step { emit = event } fires.
--- Two built-in events report element results: "steal" (data = { element, track }) and
--- "skip" (data = { element, reason }, reason "chance", "cooldown", "voices" or "weights").
function Cues:on(event, fn)
  nameArg(event, "cues.on", "event", 2)
  if type(fn) ~= "function" then error("cues.on(event, fn): fn must be a function, got " .. type(fn), 2) end
  local h = self.handlers[event]
  if not h then h = {}; self.handlers[event] = h end
  h[#h + 1] = fn
  return function() return self:off(event, fn) end
end

--- c:off(event [, fn]): remove one handler, or all handlers of that event.
function Cues:off(event, fn)
  nameArg(event, "cues.off", "event", 2)
  if fn ~= nil and type(fn) ~= "function" then error("cues.off(event, fn): fn must be a function", 2) end
  if fn == nil then self.handlers[event] = nil; return end
  local h = self.handlers[event]
  if not h then return end
  for i = #h, 1, -1 do if h[i] == fn then table.remove(h, i) end end
  if #h == 0 then self.handlers[event] = nil end
end

local function logPush(self, entry)
  local lg = self.log
  if not lg then return end
  entry.time = self.time
  entry.seq = (self.logSeq or 0) + 1
  self.logSeq = entry.seq
  lg[#lg + 1] = entry
  if #lg > self.logSize then table.remove(lg, 1) end
end

local function emitEvent(self, event, data, params, cueName)
  if self.log then
    if event == "skip" or event == "steal" then
      logPush(self, { kind = event, element = data and data.element, reason = data and data.reason,
        cue = cueName, bus = data and data.bus })
    else
      logPush(self, { kind = "emit", event = event, cue = cueName })
    end
  end
  local h = self.handlers[event]
  if not h then return end
  local copy = {}
  for i = 1, #h do copy[i] = h[i] end
  for _, f in ipairs(copy) do
    local ok, e = pcall(f, data, params, cueName)
    if not ok then fail(self, "cues: handler for '" .. event .. "' failed: " .. tostring(e)) end
  end
end

-- voices ---------------------------------------------------------------------------------------------------
local busDone   -- D3, defined below

local function voiceAlive(v)
  if v.done then return false end
  if v.pending then
    local h = v.clockHandle
    if h.cancelled then return false end
    if h.sent and h.firedRec == nil then return false end
    return true
  end
  if v.proj:isClosed() or v.proj._tracks[v.track] ~= v.rec then return false end
  return true
end

local function refreshVoice(v)
  if v.done then busDone(v); return end
  if v.pending then
    local h = v.clockHandle
    if h.cancelled then v.done = true; busDone(v); return end
    if h.sent then
      v.pending = false
      v.rec = h.firedRec
      if v.rec == nil then v.done = true; busDone(v) end       -- the note-on was refused
    end
    return
  end
  if v.proj:isClosed() or v.proj._tracks[v.track] ~= v.rec then v.done = true end
  if v.done then busDone(v) end
end

local function liveVoices(e)
  local keep = {}
  for _, v in ipairs(e.voices_) do
    refreshVoice(v)
    if not v.done then keep[#keep + 1] = v end
  end
  e.voices_ = keep
  return keep
end

-- Release a voice's note if it is still the note on its track (stale-safe). A pending clock note is cancelled
-- instead; if it was already handed to SunVox, cancel keeps its note-off, so it is left to end by itself.
-- D3: a voice that ended gives its place on the bus back.
busDone = function(v)
  if v.busVoice then
    local bv = v.busVoice
    v.busVoice = nil
    bv:finish()
  end
end

local function releaseVoice(self, v)
  refreshVoice(v)
  if v.done then busDone(v); return end
  if v.pending then
    self.clock:cancel(v.clockHandle)
    if not v.clockHandle.sent then v.done = true; busDone(v); return end
    refreshVoice(v)
    if v.done then busDone(v); return end
  end
  if not v.proj:isClosed() and v.proj._tracks[v.track] == v.rec then
    local n, err = v.proj:noteOff(nil, nil, v.track)
    if n == nil then fail(self, err); return end
  end
  v.done = true
  busDone(v)
end

local function dropDone(self)
  local keep = {}
  for _, v in ipairs(self.voices) do
    refreshVoice(v)
    if v.done then busDone(v) end
    if not v.done then keep[#keep + 1] = v end
  end
  self.voices = keep
  return keep
end

-- Pick a track in the project's auto range for a cues voice: a free, unreserved track first; otherwise a track
-- held only by a cues voice, the oldest first; otherwise the longest-held track (every track is busy).
local function pickTrack(self, proj)
  local first, last = proj.trackFirst or 8, proj.trackLast or 31
  local reserved = {}
  for h in pairs(self.reserved) do
    if not h.cancelled and not h.sent and type(h.action) == "table" and h.action.track then reserved[h.action.track] = true end
  end
  local ours = {}
  for _, v in ipairs(dropDone(self)) do
    if v.proj == proj and (not ours[v.track] or v.serial < ours[v.track].serial) then ours[v.track] = v end
  end
  for t = first, last do
    if not proj._tracks[t] and not reserved[t] then return t end
  end
  local best, bestT
  for t = first, last do
    local v = ours[t]
    if v and not reserved[t] and (not best or v.serial < best.serial) then best, bestT = v, t end
  end
  if best then return bestT end
  local oldest, ot = nil, nil
  for t = first, last do
    local r = proj._tracks[t]
    if not reserved[t] and r and (not oldest or r.t < ot) then oldest, ot = t, r.t end
  end
  return oldest or first
end

-- pan ------------------------------------------------------------------------------------------------------
local function panCtlOf(proj, module, want)
  local list = { want or "Panning" }
  if not want then list[2] = "Pan" end
  for _, c in ipairs(list) do
    local ok, idx = pcall(proj.ctlIndex, proj, module, c)
    if ok then return idx end
  end
  return nil
end

-- Resolve the sound an element plays: pick a variant, merge overrides, apply params.
local function resolveSound(self, e, over, params)
  local s = {}
  for k in pairs(SOUND_KEYS) do s[k] = e[k] end
  s.scale = e.scale
  if e.variants then
    local v
    if e.pick == "roundRobin" then
      e.rr = e.rr % #e.variants + 1
      v = e.variants[e.rr]
    elseif e.pick == "weighted" then
      v = self.rng:weighted(e.variants)
      if v == nil then return nil, "weights" end
    else
      v = self.rng:pick(e.variants)
    end
    local own = v.note ~= nil or v.freq ~= nil or v.degree ~= nil
    if own then s.note, s.freq, s.degree = nil, nil, nil end
    if v.duration ~= nil or v.durationBeats ~= nil then s.duration, s.durationBeats = nil, nil end
    for k in pairs(SOUND_KEYS) do if v[k] ~= nil then s[k] = v[k] end end
    if own and v.degree ~= nil and v.scale == nil then s.scale = e.scale end
  end
  local function apply(o)
    if not o then return end
    local own = o.note ~= nil or o.freq ~= nil or o.degree ~= nil
    if own then s.note, s.freq, s.degree = nil, nil, nil end
    if o.duration ~= nil or o.durationBeats ~= nil then s.duration, s.durationBeats = nil, nil end
    for _, k in ipairs(OVERRIDE_KEYS) do if o[k] ~= nil then s[k] = o[k] end end
  end
  apply(over)
  apply(params)
  return s
end

local function pitchOf(s)
  if s.freq ~= nil then return nil, s.freq end
  if s.degree ~= nil then
    local n = s.scale:getNote(s.degree)
    if type(s.scale.getFreq) == "function" then
      local nearest = math.floor(n + 0.5)
      local freq = s.scale:getFreq(s.degree)
      local gridFreq = sunvox.noteToFreq(nearest)
      if math.abs(n - nearest) < 1e-6 and gridFreq > 0 and math.abs(freq - gridFreq) / gridFreq < 1e-6 then
        return nearest, nil
      end
      return nil, freq
    end
    return n, nil
  end
  return sunvox.noteNumber(s.note), nil
end

-- Play element e for instance inst. beat: the step's beat when it runs on a clock, else nil.
local function playElement(self, e, over, params, inst, beat)
  local cueName = inst and inst.name
  local live = liveVoices(e)
  if e.chance ~= nil and e.chance < 1 and not self.rng:chance(e.chance) then
    emitEvent(self, "skip", { element = e.name, reason = "chance" }, params, cueName)
    return false
  end
  if e.cooldown and e.cooldown > 0 and e.lastPlay and self.time - e.lastPlay < e.cooldown - 1e-12 then
    emitEvent(self, "skip", { element = e.name, reason = "cooldown" }, params, cueName)
    return false
  end
  -- LV10: evaluate element limit without stealing yet; resolve & check bus admission first.
  local elemVictim
  if e.voices and #live >= e.voices then
    if e.steal == "none" then
      emitEvent(self, "skip", { element = e.name, reason = "voices" }, params, cueName)
      return false
    end
    for _, lv in ipairs(live) do if not elemVictim or lv.serial < elemVictim.serial then elemVictim = lv end end
  end

  local s, why = resolveSound(self, e, over, params)
  if not s then
    emitEvent(self, "skip", { element = e.name, reason = why }, params, cueName)
    return false
  end
  local proj = s.proj or self.proj
  if not proj then error("cues: element '" .. e.name .. "' has no project", 0) end
  if proj:isClosed() then fail(self, "cues: element '" .. e.name .. "': project is closed"); return false end
  local onClock = beat ~= nil and clockLive(self)
  if onClock and self.clock.project and proj ~= self.clock.project then
    fail(self, "cues: element '" .. e.name .. "': clocked playback cannot target a different project than the clock's project")
    return false
  end
  local module = proj:module(s.module)

  local note, hz = pitchOf(s)
  local j = s.jitter
  if j and j.pitch and j.pitch > 0 then
    local d = self.rng:range(-j.pitch, j.pitch)
    if hz then hz = hz * 2 ^ (d / 12)
    elseif d ~= 0 then
      hz = sunvox.noteToFreq(note) * 2 ^ (d / 12)
      note = nil
    end
  end
  if hz then
    local n = sunvox.freqToNote(hz)
    if n < 1 then hz = sunvox.noteToFreq(1) elseif n > 127 then hz = sunvox.noteToFreq(127) end
  end
  local vel = s.vel
  if j and j.vel and j.vel > 0 then
    vel = clamp((vel or 1) + self.rng:range(-j.vel, j.vel), 0, 1)
  end

  -- D3: bus budget. Check admission before stealing any element voice or mutating pan.
  local buses, busName, busPri = self.buses, e.bus, e.priority
  if params then
    if params.bus ~= nil then busName = params.bus end
    if params.priority ~= nil then busPri = params.priority end
  end
  if over then
    if over.bus ~= nil then busName = over.bus end
    if over.priority ~= nil then busPri = over.priority end
  end
  local victim
  if buses and busName ~= nil then
    local ok, res, vic = pcall(buses.request, buses, busName, busPri)
    if not ok then fail(self, "cues: bus '" .. tostring(busName) .. "': " .. strip(res)); return false end
    if not res then
      emitEvent(self, "skip", { element = e.name, reason = "budget", bus = busName }, params, cueName)
      return false
    end
    victim = vic
  end

  if j and j.pan and j.pan > 0 then
    local pc = panCtlOf(proj, module, s.panCtl)
    if pc then
      local info = proj:ctlInfo(module, pc)
      local key = tostring(proj.slot) .. ":" .. module .. ":" .. pc
      local cur = self.panBase[key]
      if cur == nil then cur = proj:getCtl(module, pc, 0); self.panBase[key] = cur end
      local pv = clamp(math.floor(cur + self.rng:range(-j.pan, j.pan) * (info.max - info.min) / 2 + 0.5), info.min, info.max)
      proj:ctl(module, pc, pv, { scaled = 0 })
    end
  end

  local sameVictim = victim ~= nil and elemVictim ~= nil and victim:getId() == elemVictim
  if elemVictim then
    releaseVoice(self, elemVictim)
    emitEvent(self, "steal", { element = e.name, track = elemVictim.track }, params, cueName)
  end
  if victim and not sameVictim then
    local cv = victim:getId()
    victim:steal()
    if type(cv) == "table" and cv.element ~= nil and not cv.done then releaseVoice(self, cv) end
    emitEvent(self, "steal", { element = e.name, track = type(cv) == "table" and cv.track or nil,
      reason = "budget", bus = busName, victim = type(cv) == "table" and cv.element and cv.element.name or nil },
      params, cueName)
  end

  local track = pickTrack(self, proj)
  self.serial = self.serial + 1
  local v = { element = e, proj = proj, track = track, serial = self.serial, inst = inst }
  local dur, durBeats = s.duration, s.durationBeats

  if onClock then
    local action = { module = module, vel = vel, track = track }
    if hz then action.freq = hz else action.note = note end
    if durBeats then action.durationBeats = durBeats
    elseif dur ~= nil then action.duration = dur
    else action.durationBeats = DEFAULT_HOLD_BEATS end
    local h = self.clock:at(beat, action)
    self.reserved[h] = true
    v.pending, v.clockHandle = true, h
  else
    local seconds
    if durBeats then
      seconds = self.clock and self.clock:beatsToSeconds(durBeats) or durBeats * 0.5
    elseif type(dur) == "string" then
      seconds = self.clock and self.clock:beatsToSeconds(subBeats(self.clock, dur, "cues", "duration", 3))
        or subBeats(nil, dur, "cues", "duration", 3) * 0.5
    else
      seconds = dur
    end
    if seconds == nil then seconds = DEFAULT_HOLD end
    local t, err, partialTrack
    if hz then t, err, partialTrack = proj:noteFreq(module, hz, vel, track)
    else t, err = proj:note(module, note, vel, track) end
    if not t then
      if partialTrack ~= nil then
        local offOk, offErr = proj:noteOff(nil, nil, partialTrack)
        if offOk == nil then
          v.track = partialTrack
          v.rec = proj._tracks[partialTrack]
          v.offAt = self.time
          e.voices_[#e.voices_ + 1] = v
          self.voices[#self.voices + 1] = v
          if inst then inst.voices[#inst.voices + 1] = v end
          fail(self, tostring(err) .. "; cleanup noteOff failed: " .. tostring(offErr))
          return false
        end
      end
      fail(self, err); return false
    end
    v.rec = proj._tracks[track]
    v.offAt = self.time + seconds
  end
  if buses and busName ~= nil then
    local ok, bv = pcall(buses.admit, buses, busName, v, busPri)
    if ok then v.busVoice, v.busName = bv, busName else fail(self, "cues: " .. tostring(bv)) end
  end
  e.lastPlay = self.time
  e.voices_[#e.voices_ + 1] = v
  self.voices[#self.voices + 1] = v
  if inst then inst.voices[#inst.voices + 1] = v end
  return true
end

-- instances and steps --------------------------------------------------------------------------------------
local function instAlive(inst)
  if inst.stopped then return false end
  if inst.waiting or inst.stopPending then return true end
  for _, p in ipairs(inst.pending) do if not p.done then return true end end
  for _, v in ipairs(inst.voices) do
    if voiceAlive(v) then return true end
  end
  for _, ch in ipairs(inst.children) do if instAlive(ch) then return true end end
  return false
end

local function instActive(inst)
  if inst.stopped then return false end
  if inst.waiting or inst.stopPending then return true end
  for _, p in ipairs(inst.pending) do if not p.done then return true end end
  for _, v in ipairs(inst.voices) do
    refreshVoice(v)
    if not v.done then return true end
  end
  for _, ch in ipairs(inst.children) do if instActive(ch) then return true end end
  return false
end

local fireCue

local function runStep(self, inst, st, beat)
  local params = inst.params
  local kind = st.kind
  if kind == "element" then
    local e = self.elements[st.element] or (inst.pinnedElements and inst.pinnedElements[st.element])
    if not e then error("cues: cue '" .. inst.name .. "' plays unknown element '" .. st.element .. "'", 0) end
    playElement(self, e, st, params, inst, beat)
  elseif kind == "cue" then
    local nextDepth = (inst.depth or 0) + 1
    if nextDepth > MAX_DEPTH then
      fail(self, ("cues: cue nesting deeper than %d at '%s' (cues firing each other?)"):format(MAX_DEPTH, st.cue))
      return
    end
    local ok, child = pcall(fireCue, self, st.cue, st.params, inst, beat)
    if not ok then fail(self, strip(child)); return end
    if child then inst.children[#inst.children + 1] = child end
  elseif kind == "macro" then
    local ok, e = pcall(self.macros.set, self.macros, st.macro, st.to, st.seconds, st.curve)
    if not ok then fail(self, "cues: " .. strip(e)) end
  elseif kind == "ctl" then
    local proj = st.proj or self.proj
    local target = st.to ~= nil and st.to or st.value
    local ok, res, cerr = pcall(function()
      if st.ramp and st.back then
        return proj:ctlPulse(st.module, st.ctl, target, st.ramp, st.back, st.curve, { scaled = st.scaled, hold = st.hold, from = st.from })
      elseif st.ramp then
        return proj:ctlRamp(st.module, st.ctl, target, st.ramp, st.curve, { scaled = st.scaled, from = st.from })
      else
        return proj:ctl(st.module, st.ctl, target, { scaled = st.scaled })
      end
    end)
    if not ok then fail(self, "cues: " .. strip(res))
    elseif res == nil and cerr ~= nil then fail(self, "cues: " .. tostring(cerr)) end
  elseif kind == "emit" then
    emitEvent(self, st.emit, st.data, params, inst.name)
  elseif kind == "stop" then
    local opts = { quant = st.quant, fade = st.fade }
    if st.stop == true then self:_stopInst(inst, opts)
    else self:_stopName(st.stop, opts) end
  elseif kind == "fn" then
    local ok, e = pcall(st.fn, self, params, inst.name)
    if not ok then fail(self, "cues: fn step in '" .. inst.name .. "' failed: " .. tostring(e)) end
  end
end

local function safeRun(self, inst, st, beat)
  local ok, e = pcall(runStep, self, inst, st, beat)
  if not ok then fail(self, strip(e)) end
end

-- Schedule every step of an instance from its anchor beat (clock), or run and time them in seconds (no clock).
local function scheduleSteps(self, inst, startBeat)
  inst.waiting = false
  inst.onClock = startBeat ~= nil
  inst.startBeat = startBeat
  local look = self.clock and self.clock.lookahead or 0.1
  for i, st in ipairs(inst.def.steps) do
    if inst.stopped then break end
    local p = { step = st, index = i }
    inst.pending[#inst.pending + 1] = p
    if startBeat ~= nil then
      local off
      if st.atBeats then off = st.atBeats
      elseif st.at then off = self.clock:secondsToBeats(st.at)
      else off = 0 end
      local beat = startBeat + off
      p.beat = beat
      if st.kind == "element" then
        -- decide (chance, cooldown, voices, variant, jitter) once the beat is inside the lookahead window,
        -- then schedule the note itself on the clock so it is stamped
        local function decide()
          if p.done or inst.stopped then return end
          p.done = true
          safeRun(self, inst, st, beat)
        end
        if self.clock:_secondsAt(beat) <= self.clock.seconds + look + 1e-9 or beat < self.clock:getBeat() then
          decide()
        else
          p.decide = decide
        end
      else
        p.clockHandle = self.clock:at(beat, function()
          if p.done or inst.stopped then return end
          p.done = true
          safeRun(self, inst, st, beat)
        end)
      end
    else
      if st.atBeats then error("cues: atBeats needs a clock", 0) end
      p.due = self.time + (st.at or 0)
      if (st.at or 0) <= 0 then
        p.done = true
        safeRun(self, inst, st, nil)
      end
    end
  end
end

-- quantized instances waiting for a boundary, and clock element steps waiting to come within lookahead
local function pollWaits(self)
  local live = clockLive(self)
  for _, inst in ipairs(self.instances) do
    if inst.waiting and not inst.stopped then
      if not live then
        scheduleSteps(self, inst, nil)
      else
        local look = self.clock.lookahead or 0.1
        if self.clock:_secondsAt(inst.waitBeat) <= self.clock.seconds + look + 1e-9 then
          scheduleSteps(self, inst, inst.waitBeat)
        end
      end
    end
    if inst.onClock and not inst.stopped then
      for _, p in ipairs(inst.pending) do
        if p.decide and not p.done then
          if not live then
            local d = p.decide
            p.decide = nil
            p.done = true
            safeRun(self, inst, p.step, nil)
          else
            local look = self.clock.lookahead or 0.1
            if self.clock:_secondsAt(p.beat) <= self.clock.seconds + look + 1e-9 then
              local d = p.decide
              p.decide = nil
              d()
            end
          end
        end
      end
    end
  end
end

local function copyParams(params)
  local p = {}
  if params then for k, v in pairs(params) do p[k] = v end end
  return p
end

-- Start cue `name`. parent: the instance whose cue step fired it (nested); anchorBeat: the nested step's beat.
-- Returns the instance, or nil, reason.
local function pinReachable(self, def, pinE, pinC, seen)
  if not def or seen[def] then return end
  seen[def] = true
  for _, st in ipairs(def.steps) do
    if st.kind == "element" and self.elements[st.element] then
      pinE[st.element] = self.elements[st.element]
    elseif st.kind == "cue" and self.cues[st.cue] then
      local cdef = self.cues[st.cue]
      pinC[st.cue] = cdef
      pinReachable(self, cdef, pinE, pinC, seen)
    end
  end
end

fireCue = function(self, name, params, parent, anchorBeat)
  local def = self.cues[name] or (parent and parent.pinnedCues and parent.pinnedCues[name])
  if not def then error("cues: no cue named " .. show(name), 0) end
  params = tableArg(params, "cues.fire", "params", 3)
  if def.chance ~= nil and def.chance < 1 and not self.rng:chance(def.chance) then
    logPush(self, { kind = "skip", cue = name, reason = "chance" })
    return nil, "chance"
  end
  if def.cooldown and def.cooldown > 0 and def.lastFire and self.time - def.lastFire < def.cooldown - 1e-12 then
    logPush(self, { kind = "skip", cue = name, reason = "cooldown" })
    return nil, "cooldown"
  end
  def.lastFire = self.time
  self.serial = self.serial + 1
  local pinE, pinC = {}, {}
  if parent and parent.pinnedElements then
    for k, v in pairs(parent.pinnedElements) do pinE[k] = v end
  end
  if parent and parent.pinnedCues then
    for k, v in pairs(parent.pinnedCues) do pinC[k] = v end
  end
  pinReachable(self, def, pinE, pinC, {})
  local inst = { def = def, name = name, params = copyParams(params), pending = {}, voices = {}, children = {},
    serial = self.serial, stopped = false, parent = parent, depth = parent and ((parent.depth or 0) + 1) or 0,
    pinnedElements = pinE, pinnedCues = pinC }
  self.instances[#self.instances + 1] = inst
  logPush(self, { kind = "fire", cue = name, nested = parent ~= nil or nil })

  local quant = params.quant
  if quant == nil then quant = def.quant end
  if quant == false then quant = nil end
  if clockLive(self) then
    local now = self.clock:getBeat()
    local startBeat = anchorBeat ~= nil and math.max(anchorBeat, now) or nil
    if quant ~= nil then
      local step = subBeats(self.clock, quant, "cues", "quant", 3)
      startBeat = math.ceil((startBeat or now) / step - 1e-9) * step
    elseif startBeat == nil then
      startBeat = now
    end
    local look = self.clock.lookahead or 0.1
    if self.clock:_secondsAt(startBeat) <= self.clock.seconds + look + 1e-9 then
      scheduleSteps(self, inst, startBeat)
    else
      inst.waiting, inst.waitBeat = true, startBeat
    end
  else
    scheduleSteps(self, inst, nil)
  end
  return inst
end

local function makeHandle(self, inst)
  return setmetatable({ _c = self, _i = inst }, Handle)
end

--- h:stop([opts]): stop this cue instance (opts.quant, opts.fade; see c:stop).
function Handle:stop(opts) return self._c:_stopInst(self._i, checkStopOpts(opts, "handle:stop")) end
--- h:isActive() -> true while the cue waits for its boundary, has steps to run, or its notes still sound.
function Handle:isActive() return instAlive(self._i) end
function Handle:getName() return self._i.name end
--- h:isWaiting() -> true while the cue waits for its quantized boundary.
function Handle:isWaiting() return self._i.waiting == true and not self._i.stopped end
--- h:hasStarted() -> false while the cue waits for its boundary, or is scheduled on a boundary that has not
--- arrived yet (inside the lookahead window); true once its steps have begun.
function Handle:hasStarted()
  local inst = self._i
  if inst.waiting then return false end
  local c = self._c.clock
  if inst.onClock and inst.startBeat and c and c:getBeat() < inst.startBeat - 1e-9 then return false end
  return true
end

local PARAM_KEYS = { quant = true, note = true, freq = true, degree = true, vel = true, module = true,
  duration = true, durationBeats = true, proj = true, bus = true, priority = true }

--- c:fire(name [, params]) -> handle, or nil, reason when the cue's own chance or cooldown skipped it
--- (reason "chance" or "cooldown"). params: quant (subdivision, or false for immediate), and note, freq, degree,
--- vel, module, duration, durationBeats, proj overrides for the elements the cue plays.
function Cues:fire(name, params)
  local fn = "cues.fire"
  nameArg(name, fn, "cue name", 2)
  if not self.cues[name] then error(fn .. ": no cue named " .. show(name), 2) end
  if params ~= nil then
    if type(params) ~= "table" then error(fn .. ": params must be a table, got " .. type(params), 2) end
    unknownKeys(params, PARAM_KEYS, "params", fn, 2)
    if params.quant ~= nil and params.quant ~= false then subBeats(self.clock, params.quant, fn, "params.quant", 2) end
  end
  pollWaits(self)
  local ok, inst, reason = pcall(fireCue, self, name, params, nil, nil)
  if not ok then error(fn .. ": " .. strip(inst), 2) end
  if not inst then return nil, reason end
  return makeHandle(self, inst)
end

-- Fade a voice out: ramp its module's Volume down over `fade` seconds, release, restore the Volume.
local function fadeVoice(self, v, fade)
  refreshVoice(v)
  if v.done then return end
  if v.pending then releaseVoice(self, v); return end
  local proj = v.proj
  local module = v.rec and v.rec.module
  local ok, vol = pcall(proj.getCtl, proj, module, "Volume", 0)
  if not ok then releaseVoice(self, v); return end
  pcall(proj.ctlRamp, proj, module, "Volume", 0, fade, "linear", { scaled = 0 })
  self.fades[#self.fades + 1] = { v = v, proj = proj, module = module, vol = vol, t = 0, fade = fade }
end

local function stopNow(self, inst, fade)
  if inst.stopped then return end
  inst.stopped = true
  inst.waiting = false
  inst.stopPending = false
  for _, p in ipairs(inst.pending) do
    if not p.done then
      p.done = true
      p.decide = nil
      if p.clockHandle and self.clock then self.clock:cancel(p.clockHandle) end
    end
  end
  for _, v in ipairs(inst.voices) do
    if fade and fade > 0 then fadeVoice(self, v, fade) else releaseVoice(self, v) end
  end
  for _, ch in ipairs(inst.children) do stopNow(self, ch, fade) end
end

function Cues:_stopInst(inst, opts)
  opts = opts or {}
  if inst.stopped or inst.stopPending then return false end
  local quant = opts.quant
  if quant ~= nil and quant ~= false and clockLive(self) then
    local beat = self.clock:quantize(quant)
    inst.stopPending = true
    self.clock:at(beat, function()
      inst.stopPending = false
      stopNow(self, inst, opts.fade)
    end)
    return true
  end
  stopNow(self, inst, opts.fade)
  return true
end

function Cues:_stopName(name, opts)
  local n = 0
  for _, inst in ipairs(self.instances) do
    if inst.name == name and not inst.stopped then
      if self:_stopInst(inst, opts) then n = n + 1 end
    end
  end
  return n
end


local STOP_KEYS = { quant = true, fade = true }
checkStopOpts = function(opts, fn)
  opts = tableArg(opts, fn, "opts", 2)
  unknownKeys(opts, STOP_KEYS, "opts", fn, 2)
  if opts.quant ~= nil and opts.quant ~= false then subBeats(nil, opts.quant, fn, "opts.quant", 2) end
  if opts.fade ~= nil then rangeArg(opts.fade, fn, "opts.fade", 0, nil, 3) end
  return opts
end

--- c:stop(nameOrHandle [, opts]) -> number of instances stopped (or scheduled to stop).
--- opts.quant: stop on the next boundary of that subdivision (immediate without a running clock).
--- opts.fade: seconds; the cue's sounding notes fade out on their module's Volume, then are released and the
--- Volume restored. Without fade, notes are released at once. Steps not yet run are cancelled.
function Cues:stop(target, opts)
  local fn = "cues.stop"
  opts = checkStopOpts(opts, fn)
  if type(target) == "table" and getmetatable(target) == Handle then
    if target._c ~= self then return 0 end
    return self:_stopInst(target._i, opts) and 1 or 0
  end
  nameArg(target, fn, "cue name or handle", 2)
  if not self.cues[target] then error(fn .. ": no cue named " .. show(target), 2) end
  return self:_stopName(target, opts)
end

--- c:stopAll([opts]) -> number of instances stopped.
function Cues:stopAll(opts)
  opts = checkStopOpts(opts, "cues.stopAll")
  local n = 0
  for _, inst in ipairs(self.instances) do
    if not inst.stopped and not inst.parent then
      if self:_stopInst(inst, opts) then n = n + 1 end
    end
  end
  return n
end

local function findInst(self, target, fn)
  if type(target) == "table" and getmetatable(target) == Handle then return target._c == self and target._i or nil, nil end
  nameArg(target, fn, "cue name or handle", 2)
  return nil, target
end

--- c:isActive(nameOrHandle) -> true while that instance, or any instance of that cue, is active.
function Cues:isActive(target)
  local inst, name = findInst(self, target, "cues.isActive")
  if inst then return instAlive(inst) end
  if not self.cues[name] then error("cues.isActive: no cue named " .. show(name), 2) end
  for _, i in ipairs(self.instances) do
    if i.name == name and instAlive(i) then return true end
  end
  return false
end

--- c:isWaiting(nameOrHandle) -> true while that instance, or any instance of that cue, waits for its boundary.
function Cues:isWaiting(target)
  local function w(i) return i.waiting == true and not i.stopped end
  local inst, name = findInst(self, target, "cues.isWaiting")
  if inst then return w(inst) end
  for _, i in ipairs(self.instances) do if i.name == name and w(i) then return true end end
  return false
end

--- c:getActive() -> array of cue names with an active instance, in fire order (a name once).
function Cues:getActive()
  local out, seen = {}, {}
  for _, i in ipairs(self.instances) do
    if not i.parent and instAlive(i) and not seen[i.name] then
      seen[i.name] = true
      out[#out + 1] = i.name
    end
  end
  return out
end

local function sortedNames(t)
  local out = {}
  for n in pairs(t) do out[#out + 1] = n end
  table.sort(out)
  return out
end

--- c:getElementNames() -> array of element names, sorted.
function Cues:getElementNames() return sortedNames(self.elements) end

--- c:getCueNames() -> array of cue names, sorted.
function Cues:getCueNames() return sortedNames(self.cues) end

--- c:enableLog(n) -> c. Keeps the last n log entries (fire, skip, steal, emit) for c:getLog(); n = false
--- or nil turns the log off and forgets it.
function Cues:enableLog(n)
  local fn = "cues.enableLog"
  if n == nil or n == false then self.log, self.logSize = nil, nil; return self end
  if type(n) ~= "number" or n ~= math.floor(n) or n < 1 then
    error(fn .. ": n must be a whole number >= 1, false or nil, got " .. show(n), 2)
  end
  local old = self.log or {}
  local lg = {}
  for i = math.max(1, #old - n + 1), #old do lg[#lg + 1] = old[i] end
  self.log, self.logSize = lg, n
  return self
end

--- c:getLog() -> array of copies { seq, time, kind, cue, element, reason, bus, event, nested }, oldest first
--- (empty when the log is off). kind is "fire", "skip", "steal" or "emit".
function Cues:getLog()
  local out = {}
  for i, e in ipairs(self.log or {}) do
    local c = {}
    for k, v in pairs(e) do c[k] = v end
    out[i] = c
  end
  return out
end

--- c:getVoices(elementName) -> number of sounding or scheduled voices of that element.
function Cues:getVoices(name)
  nameArg(name, "cues.getVoices", "element name", 2)
  local e = self.elements[name]
  if not e then error("cues.getVoices: no element named " .. show(name), 2) end
  local n = 0
  for _, v in ipairs(e.voices_) do
    if voiceAlive(v) then n = n + 1 end
  end
  return n
end

--- c:update(dt) -> true, or nil, err for the first engine or handler error since the last update.
--- Advances second-based delays, cooldowns, voice lifetimes, fades, and quantized starts.
function Cues:update(dt)
  local fn = "cues.update"
  dt = dt or 0
  if type(dt) ~= "number" or dt ~= dt then error(fn .. ": dt must be a number", 2) end
  if dt == HUGE or dt == -HUGE then error(fn .. ": dt must be a finite number", 2) end
  if dt < 0 then dt = 0 end
  self.time = self.time + dt

  -- second-based steps
  for _, inst in ipairs(self.instances) do
    if not inst.stopped and not inst.onClock and not inst.waiting then
      for _, p in ipairs(inst.pending) do
        if inst.stopped then break end
        if not p.done and p.due and p.due <= self.time + 1e-12 then
          p.done = true
          safeRun(self, inst, p.step, nil)
        end
      end
    end
  end

  pollWaits(self)

  -- voices released by cues itself (no clock note-off)
  for _, v in ipairs(self.voices) do
    if not v.done and v.offAt and v.offAt <= self.time + 1e-12 then releaseVoice(self, v) end
  end

  -- fades
  for i = #self.fades, 1, -1 do
    local f = self.fades[i]
    f.t = f.t + dt
    if f.t >= f.fade - 1e-12 then
      -- restore first: ctl cancels the fade ramp, which would otherwise write 0 once more after the restore
      if not f.proj:isClosed() then pcall(f.proj.ctl, f.proj, f.module, "Volume", f.vol, { scaled = 0 }) end
      releaseVoice(self, f.v)
      table.remove(self.fades, i)
    end
  end

  dropDone(self)
  local keep = {}
  for _, i in ipairs(self.instances) do
    if instActive(i) then keep[#keep + 1] = i end
  end
  self.instances = keep

  local err = self.err
  self.err = nil
  if err then return nil, err end
  return true
end

return cues

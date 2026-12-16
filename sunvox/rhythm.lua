--- Rhythm for lovevox (F3): Euclidean patterns, step sequences, swing and per-step chance, played on a clock.
--- require("sunvox.rhythm") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.rhythm") attaches to require("lib.sunvox") instead.
--
-- A voice takes a Clock object from the caller. It schedules itself one step ahead with clock:at(beat, fn).
-- A clock function callback runs on the first frame that reaches its beat, and sends made directly inside it
-- are not stamped (measured: about 120 samples early offline), so the voice stamps its note with the clock's
-- own stamping (Clock:_withTimestamp, at the step's time) and arms a clock note-off for it, the same way a
-- clock table action with duration does. The note-off belongs to that note instance; the voice never
-- releases notes itself.
--
-- A step is resolved when it is scheduled (one step before it sounds): pattern position, chance draw, pitch
-- function, duration. So setSteps / setSwing / setChance take effect from the next step not yet scheduled,
-- and a stall or catch-up never re-rolls chance.
--
-- A step whose note the engine refuses is reported through onError / getError(); nothing a voice does inside
-- a clock callback raises, and the voice keeps scheduling.
--
-- Error levels: error() in a public function body uses level 2; a helper called from a public body raises at
-- level 3 and passes level + 1 to the helpers it calls; the shared sunvox._args helpers get level 3 from a public
-- body and one more per helper frame. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.rhythm$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local finiteArg, rangeArg, intArg = A.finiteArg, A.rangeArg, A.intArg

local rhythm = {}
local HUGE = math.huge
local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end
local function show(v)
  if type(v) == "string" then return "'" .. v .. "'" end
  if type(v) == "number" then return tostring(v) end
  return type(v)
end

local SUBDIVISIONS = "'bar', 'beat', 'line', '1/4', '1/8', '1/16', or a positive number of beats"
-- Same names and lengths as the clock (beats, not note values).
local function subdivisionBeats(clock, sub, fn, level)
  if type(sub) == "number" then
    if not isFinite(sub) or sub <= 0 then
      error(("%s: subdivision must be %s, got %s"):format(fn, SUBDIVISIONS, show(sub)), level)
    end
    return sub
  end
  if sub == "bar" then return clock.beatsPerBar end
  if sub == "beat" or sub == "1/4" then return 1 end
  if sub == "line" then return 1 / clock.lpb end
  if sub == "1/8" then return 0.5 end
  if sub == "1/16" then return 0.25 end
  error(("%s: bad subdivision %s. Valid: %s"):format(fn, show(sub), SUBDIVISIONS), level)
end

local function checkClock(clock, fn)
  if type(clock) ~= "table" or type(clock.at) ~= "function" or type(clock.cancel) ~= "function"
      or type(clock.project) ~= "table" or type(clock._subdivisionBeats) ~= "function" then
    error(fn .. ": clock must be a sunvox.clock Clock", 3)
  end
end

-- ---------------------------------------------------------------------------------------------------------
-- Patterns
-- ---------------------------------------------------------------------------------------------------------
-- Bjorklund's algorithm: `pulses` onsets spread as evenly as possible over `steps`; onset 1 on step 1.
local function bjorklund(pulses, steps)
  local out = {}
  if pulses == 0 then
    for i = 1, steps do out[i] = false end
    return out
  end
  local a, b = {}, {}
  for i = 1, pulses do a[i] = { true } end
  for i = 1, steps - pulses do b[i] = { false } end
  while #b > 1 do
    local m = math.min(#a, #b)
    local na, rest = {}, {}
    for i = 1, m do
      local g = {}
      for _, v in ipairs(a[i]) do g[#g + 1] = v end
      for _, v in ipairs(b[i]) do g[#g + 1] = v end
      na[i] = g
    end
    for i = m + 1, #a do rest[#rest + 1] = a[i] end
    for i = m + 1, #b do rest[#rest + 1] = b[i] end
    a, b = na, rest
  end
  for _, group in ipairs(a) do for _, v in ipairs(group) do out[#out + 1] = v end end
  for _, group in ipairs(b) do for _, v in ipairs(group) do out[#out + 1] = v end end
  return out
end

--- Euclidean rhythm E(pulses, steps): array of booleans. rotate: positive moves hits earlier (left).
function rhythm.euclid(pulses, steps, rotate)
  intArg(steps, "rhythm.euclid", "steps", 1, 1024)
  intArg(pulses, "rhythm.euclid", "pulses", 0, steps)
  if rotate ~= nil then intArg(rotate, "rhythm.euclid", "rotate") end
  local p = bjorklund(pulses, steps)
  local r = (rotate or 0) % steps
  if r == 0 then return p end
  local out = {}
  for i = 1, steps do out[i] = p[(i - 1 + r) % steps + 1] end
  return out
end

local STEP_KEYS = { hit = true, vel = true, chance = true, note = true, freq = true, duration = true, accent = true }
local STEP_KEY_LIST = "hit, vel, chance, note, freq, duration, accent"

local function noteValueOk(v)
  if type(v) == "function" or type(v) == "string" then return true end
  return isFinite(v) and v >= 1 and v <= 127
end

-- Normalise one step item (helper; level = error level for its own error() calls).
local function normStep(item, i, fn, level)
  local al = level + 1                                   -- rangeArg adds two frames (rangeArg, badArg) and blames one up: lands on the same caller
  local where = ("%s: step %d"):format(fn, i)
  if item == false or item == 0 or item == "." or item == "-" or item == " " then
    return { hit = false, chance = 1 }
  end
  if item == true or item == 1 or item == "x" then
    return { hit = true, chance = 1 }
  end
  if item == "X" then
    return { hit = true, accent = true, chance = 1 }
  end
  if type(item) ~= "table" then
    error(("%s must be false/0/'.', true/1/'x', 'X', or a table, got %s"):format(where, show(item)), level)
  end
  local unknown = {}
  for k in pairs(item) do
    if not STEP_KEYS[k] then unknown[#unknown + 1] = tostring(k) end
  end
  if #unknown > 0 then
    table.sort(unknown)
    error(("%s: unknown key '%s'. Valid keys: %s"):format(where, unknown[1], STEP_KEY_LIST), level)
  end
  local s = { hit = item.hit ~= false, chance = 1 }
  if item.hit ~= nil and type(item.hit) ~= "boolean" then
    error(("%s: hit must be true or false, got %s"):format(where, show(item.hit)), level)
  end
  if item.vel ~= nil then s.vel = rangeArg(item.vel, where, "vel", 0, 1, al) end
  if item.chance ~= nil then s.chance = rangeArg(item.chance, where, "chance", 0, 1, al) end
  if item.note ~= nil then
    if not noteValueOk(item.note) then
      error(("%s: note must be a note name, a number 1..127 or a function, got %s"):format(where, show(item.note)), level)
    end
    s.note = item.note
  end
  if item.freq ~= nil then
    if type(item.freq) ~= "function" and not (isFinite(item.freq) and item.freq > 0) then
      error(("%s: freq must be a number > 0 or a function, got %s"):format(where, show(item.freq)), level)
    end
    s.freq = item.freq
  end
  if s.note ~= nil and s.freq ~= nil then error(where .. ": give note or freq, not both", level) end
  if item.duration ~= nil then s.duration = rangeArg(item.duration, where, "duration", 0, nil, al) end
  if item.accent ~= nil then
    if type(item.accent) ~= "boolean" then
      error(("%s: accent must be true or false, got %s"):format(where, show(item.accent)), level)
    end
    s.accent = item.accent
  end
  return s
end

-- Normalised copy of a step list (helper).
local function normList(list, fn, level)
  if type(list) ~= "table" or #list == 0 then
    error(fn .. ": pattern must be a non-empty array of steps", level)
  end
  local out = {}
  for i = 1, #list do out[i] = normStep(list[i], i, fn, level + 1) end
  return out
end

-- Steps from text (helper).
local function parseText(text, fn, level)
  if type(text) ~= "string" or #text == 0 then
    error(fn .. ": text must be a non-empty string like 'x..x..x.', got " .. show(text), level)
  end
  local out = {}
  for i = 1, #text do
    local ch = text:sub(i, i)
    if ch == "x" then out[i] = { hit = true, chance = 1 }
    elseif ch == "X" then out[i] = { hit = true, accent = true, chance = 1 }
    elseif ch == "." or ch == "-" or ch == " " then out[i] = { hit = false, chance = 1 }
    else
      error(("%s: bad character '%s' at position %d in '%s'. Valid: 'x' (hit), 'X' (accent), '.', '-' or ' ' (rest)"):format(
        fn, ch, i, text), level)
    end
  end
  return out
end

-- Any accepted pattern form -> normalised steps (helper).
local function toSteps(pattern, fn, level)
  if type(pattern) == "string" then
    local out = parseText(pattern, fn, level + 1)
    return out
  end
  local out = normList(pattern, fn, level + 1)
  return out
end

--- Normalised copy of a step list: rests, hits, or tables { hit, vel, chance, note, freq, duration, accent }.
function rhythm.steps(list)
  local out = normList(list, "rhythm.steps", 3)
  return out
end

--- Steps from text: 'x' hit, 'X' accent (vel 1), '.', '-' or ' ' rest.
function rhythm.parseSteps(text)
  local out = parseText(text, "rhythm.parseSteps", 3)
  return out
end

-- Send one note stamped at `beat` and arm its clock note-off (seconds), exactly as a clock table action with
-- duration does. Returns the track, or nil, err. Never raises for engine failures.
local function sendNote(self, beat, action)
  local clock, proj = self.clock, self.project
  local seconds = clock:_secondsAt(beat)
  local track = proj:_allocTrack()
  -- a clock note-off due at or before this note, on the track it reuses, goes first (as in Clock:_playAction)
  local fok, ferr = clock:_flushOffs(function(o) return o.track == track end, seconds)
  if not fok then return true, nil, ferr end
  local before = proj._tracks[track]
  local startedTrack
  local okr, t, err = pcall(clock._withTimestamp, clock, seconds, function()
    if action.freq ~= nil then
      local used, e, started = proj:noteFreq(action.module, action.freq, action.vel, track)
      startedTrack = started
      return used, e
    end
    local used, e = proj:note(action.module, action.note, action.vel, track)
    return used, e
  end)
  if not okr then return false, t end
  if t == nil then
    -- noteFreq returns nil, err, track when the note started but the bend failed: still give it its off
    if not (startedTrack == track and proj._tracks[track] ~= nil and proj._tracks[track] ~= before) then
      return true, nil, err
    end
    t = track
  end
  clock._id = clock._id + 1
  clock.events[#clock.events + 1] = {
    id = clock._id, kind = "off", time = seconds + action.duration,
    module = action.module, track = t, rec = proj._tracks[t],
    cancelled = false, sent = false,
  }
  return true, t
end

-- ---------------------------------------------------------------------------------------------------------
-- Voices
-- ---------------------------------------------------------------------------------------------------------
local Voice = {}
Voice.__index = Voice

local SPEC_KEYS = { module = true, pattern = true, step = true, note = true, freq = true, vel = true, accentVel = true,
  duration = true, swing = true, rotate = true, rng = true, offset = true, onStep = true, onError = true }
local SPEC_KEY_LIST = "module, pattern, step, note, freq, vel, accentVel, duration, swing, rotate, rng, offset, onStep, onError"

--- A pattern voice on `clock`. See the README for the spec keys.
function rhythm.newVoice(clock, spec)
  local fn = "rhythm.newVoice"
  checkClock(clock, fn)
  if type(spec) ~= "table" then error(fn .. ": spec must be a table", 2) end
  local unknown = {}
  for k in pairs(spec) do if not SPEC_KEYS[k] then unknown[#unknown + 1] = tostring(k) end end
  if #unknown > 0 then
    table.sort(unknown)
    error(("%s: unknown spec key '%s'. Valid keys: %s"):format(fn, unknown[1], SPEC_KEY_LIST), 2)
  end
  if spec.pattern == nil then error(fn .. ": spec.pattern is required", 2) end
  local steps = toSteps(spec.pattern, fn, 3)
  local stepSub = spec.step == nil and "1/8" or spec.step
  local stepBeats = subdivisionBeats(clock, stepSub, fn, 3)
  if spec.note ~= nil and spec.freq ~= nil then error(fn .. ": give spec.note or spec.freq, not both", 2) end
  if spec.note ~= nil and not noteValueOk(spec.note) then
    error(fn .. ": note must be a note name, a number 1..127 or a function, got " .. show(spec.note), 2)
  end
  if spec.freq ~= nil and type(spec.freq) ~= "function" and not (isFinite(spec.freq) and spec.freq > 0) then
    error(fn .. ": freq must be a number > 0 or a function, got " .. show(spec.freq), 2)
  end
  if spec.module == nil then
    for _, s in ipairs(steps) do
      if s.hit then error(fn .. ": spec.module is required for note/freq steps", 2) end
    end
  end
  local vel = spec.vel ~= nil and rangeArg(spec.vel, fn, "vel", 0, 1) or nil
  local accentVel = spec.accentVel ~= nil and rangeArg(spec.accentVel, fn, "accentVel", 0, 1) or 1
  local duration = spec.duration ~= nil and rangeArg(spec.duration, fn, "duration", 0) or nil
  local swing = spec.swing ~= nil and rangeArg(spec.swing, fn, "swing", 0, 1) or 0
  local rotate = spec.rotate ~= nil and intArg(spec.rotate, fn, "rotate") or 0
  if spec.rng ~= nil and type(spec.rng) ~= "function" then
    error(fn .. ": rng must be a function() -> [0,1), got " .. type(spec.rng), 2)
  end
  local offset = spec.offset == nil and 0 or finiteArg(spec.offset, fn, "offset")
  for _, k in ipairs({ "onStep", "onError" }) do
    if spec[k] ~= nil and type(spec[k]) ~= "function" then
      error(("%s: %s must be a function, got %s"):format(fn, k, type(spec[k])), 2)
    end
  end
  return setmetatable({
    clock = clock, project = clock.project,
    module = spec.module, steps = steps, stepBeats = stepBeats,
    note = spec.note, freq = spec.freq, vel = vel, accentVel = accentVel, duration = duration,
    swing = swing, rotate = rotate, rng = spec.rng or math.random, offset = offset,
    onStep = spec.onStep, onError = spec.onError,
    globalChance = 1, playing = false, startBeat = 0, lastError = nil,
    stepHandle = nil, pending = nil,
  }, Voice)
end

local function report(self, err)
  self.lastError = err
  if self.onError then pcall(self.onError, self, err) end
end

-- Beat of step k (0-based since start), with swing on odd steps, using the swing in force now.
local function stepBeat(self, k)
  local b = self.startBeat + k * self.stepBeats
  if k % 2 == 1 then b = b + self.swing * self.stepBeats / 3 end
  return b
end

local function evalPitch(v, pos, loop)
  if type(v) == "function" then
    local ok, r = pcall(v, pos, loop)
    if not ok then return nil, "pitch function failed: " .. tostring(r) end
    return r
  end
  return v
end

-- Decide everything about step k now (it is "scheduled" here) and queue its callback on the clock.
local function scheduleStep(self, k)
  local beat = stepBeat(self, k)
  local n = #self.steps
  local pos = (k + self.rotate) % n + 1
  local s = self.steps[pos]
  local loop = math.floor(k / n)
  local p = { k = k, pos = pos, beat = beat, play = false }
  if s.hit then
    local chance = s.chance * self.globalChance
    local go = chance > 0
    if go and chance < 1 then
      local ok, d = pcall(self.rng)
      if not ok or not isFinite(d) then
        report(self, "rng failed: " .. tostring(d))
        go = false
      else
        go = d < chance
      end
    end
    if go then
      local dur = s.duration or self.duration
      if dur == nil then dur = 0.9 * self.stepBeats * 60 / self.clock.bpm end
      local vel = s.vel
      if vel == nil and s.accent then vel = self.accentVel end
      if vel == nil then vel = self.vel end
      local kind, pitch, perr
      if s.freq ~= nil then kind, pitch, perr = "freq", evalPitch(s.freq, pos, loop)
      elseif s.note ~= nil then kind, pitch, perr = "note", evalPitch(s.note, pos, loop)
      elseif self.freq ~= nil then kind, pitch, perr = "freq", evalPitch(self.freq, pos, loop)
      elseif self.note ~= nil then kind, pitch, perr = "note", evalPitch(self.note, pos, loop)
      else perr = ("step %d: no pitch (give spec.note, spec.freq or a per-step note/freq)"):format(pos) end
      if perr then
        report(self, perr)
      elseif pitch == nil then
        report(self, ("step %d: no pitch (give spec.note, spec.freq or a per-step note/freq)"):format(pos))
      elseif kind == "freq" and not (isFinite(pitch) and pitch > 0) then
        report(self, ("step %d: freq must be a number > 0, got %s"):format(pos, show(pitch)))
      elseif kind == "note" and not (type(pitch) == "string" or isFinite(pitch)) then
        report(self, ("step %d: bad note %s"):format(pos, show(pitch)))
      else
        if kind == "note" and type(pitch) == "number" and pitch ~= math.floor(pitch) then
          kind, pitch = "freq", sunvox.noteToFreq(pitch)       -- fractional notes keep their exact pitch
        end
        local action = { module = self.module, vel = vel, duration = dur }
        action[kind] = pitch
        p.action = action          -- sent when the step's callback runs, so stop() can still drop it
        p.play = true
      end
    end
  end
  if self.onStep then              -- onStep is called when the step is scheduled (brief section 2)
    local ok, e = pcall(self.onStep, self, pos, beat, p.play)
    if not ok then report(self, "onStep failed: " .. tostring(e)) end
  end
  self.pending = p
  local h
  h = self.clock:at(beat, function() self:_fire(h, p) end)
  self.stepHandle = h
  return p
end

function Voice:_fire(h, p)
  if not self.playing or self.stepHandle ~= h then return end
  self.stepHandle = nil
  if p.action then
    local ok, t, err = sendNote(self, p.beat, p.action)
    if not ok then report(self, ("step %d: %s"):format(p.pos, tostring(t)))
    elseif t == nil then report(self, ("step %d: %s"):format(p.pos, tostring(err)))
    else p.play = true end
  end
  -- queue the next step (which resolves it and calls onStep)
  local ok, e = pcall(scheduleStep, self, p.k + 1)
  if not ok then report(self, tostring(e)) end
end

--- Start on the next boundary of `subdivision` (default the step length). Starting a running voice does nothing.
function Voice:start(subdivision)
  if self.playing then return self.stepHandle end
  local beats = self.stepBeats
  if subdivision ~= nil then beats = subdivisionBeats(self.clock, subdivision, "voice:start", 3) end
  local now = self.clock:_beatsAt(self.clock:now())
  local q = math.floor(now / beats + 1e-9)
  local boundary = q * beats
  if boundary < now - 1e-9 then boundary = (q + 1) * beats end
  self.startBeat = boundary - self.offset
  self.playing = true
  local k = 0
  -- a positive offset can put the first steps before now; skip those rather than firing them late
  while stepBeat(self, k) < now - 1e-9 do k = k + 1 end
  local p = scheduleStep(self, k)
  return p and self.stepHandle
end

--- Stop scheduling further steps. Notes already sounding end at their own note-off.
function Voice:stop()
  if self.stepHandle then self.clock:cancel(self.stepHandle) end
  self.stepHandle, self.pending = nil, nil
  self.playing = false
  return true
end

function Voice:isPlaying() return self.playing end

--- Replace the pattern from the next step not yet scheduled.
function Voice:setSteps(pattern)
  if pattern == nil then error("voice:setSteps: pattern is required", 2) end
  local steps = toSteps(pattern, "voice:setSteps", 3)
  self.steps = steps
  return self
end

function Voice:setSwing(swing)
  self.swing = rangeArg(swing, "voice:setSwing", "swing", 0, 1)
  return self
end

--- Global chance factor 0..1 multiplied into every step's chance.
function Voice:setChance(chance)
  self.globalChance = rangeArg(chance, "voice:setChance", "chance", 0, 1)
  return self
end

function Voice:getError() return self.lastError end

return rhythm

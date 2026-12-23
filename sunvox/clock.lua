--- Lookahead clock for sample-accurate musical timing on top of sv_set_event_t.
--- require("sunvox.clock") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.clock") attaches to require("lib.sunvox") instead.
--
-- Time source. Offline, the clock does not follow sv_get_ticks() while rendering.
-- That counter is wall time: unix seconds * ticksPerSecond, mod 2^32, so it wraps
-- about every 23.86 h and barely moves during render(). The clock owns a synthetic
-- tick origin and advances the audio callback's out_time by
-- samples * ticksPerSecond / sampleRate as sunvox.render pulls audio. One musical
-- second is sampleRate samples and ticksPerSecond ticks (50000 on the 2.1.4d
-- build here; read at runtime). _tickFor and the audio time source both add the
-- rendered sample position to self.origin.
--
-- An event with no timestamp (proj:ctl, including the ctl writes in buildGraph)
-- is stamped by SunVox with the wall tick at the send. The engine orders its
-- queue by the signed 32-bit difference of ticks. When the offline origin is
-- behind that wall tick, the pending event sits in the future and blocks every
-- later clock event, so no notes play. That is about half of every wrap. An
-- offline clock without opts.ticks therefore sets its origin in start() to
-- u32(sv_get_ticks() + 2^30), or 1 if that is 0. 2^30 ticks is about six hours,
-- which keeps wall-stamped events in the past of the offline timeline. Tick 0
-- means "as soon as possible", not the start of the timeline. clock.ORIGIN is
-- only the initial value, used until that start(). Real-time mode stamps events
-- with sv_get_ticks() plus the seconds until the event.
--
-- Several offline clocks share one timeline (one setAudioTimeSource function). The first clock to start
-- installs it with the origin above; a clock that starts while it runs joins with a sample offset, so its
-- stamps land on the same out_time line. Stopping a clock only leaves the timeline; the last one to stop
-- clears the source, and only if nobody replaced it meanwhile.
--
-- Note-offs. A note event with a duration arms a note-off when its note-on is sent. That off belongs to the
-- note instance (the Project:note record) it was armed for: cancel() does not drop it, late="drop" does not
-- skip it, setBpm does not move it, and if a newer note has taken the track by the time it is due, it does
-- nothing rather than cut the newer note.
--
-- Ticks are uint32 and wrap. Differences use modular arithmetic.
--
-- Latency. opts.latency (seconds, default 0) is subtracted from real-time stamps so a
-- known output buffer can be compensated. Offline render passes latency 0: the buffer
-- we just pulled is the sound itself, so no extra compensation. The engine does not
-- report its device buffer; real-time latency stays 0 unless the caller sets it.
--
-- Stall. update catches up. Events whose time has passed are still sent, at their
-- original timestamp, up to MAX_EVENTS_PER_UPDATE (64) per update. Nothing is dropped.
-- A stall longer than the lookahead therefore takes several updates to flush.
--
-- Window. Timestamped events are handed to SunVox once their time is within `lookahead`
-- (default 0.1 s) of the end of this frame. Lua functions wait until the frame that
-- reaches their time, then run with that exact time.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.clock$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)

local clock = {
  TICKS_PER_BEAT = 24,          -- SunVox: one beat is 24 ticks; tpl is ticks per line
  DEFAULT_LOOKAHEAD = 0.1,
  MAX_EVENTS_PER_UPDATE = 64,
  OFF_RETRY_CAP = 8,           -- refused clock note-offs are retried this many times, then dropped and reported
  -- Initial / fallback origin only. Offline start() without opts.ticks replaces
  -- this with the live wall tick plus 2^30 (~6 h). See the time-source note above.
  ORIGIN = 100000000,
}
local SUBDIVISION_LIST = "'bar', 'beat', 'line', '1/4', '1/8', '1/16', or a positive number of beats"

local Clock = {}
Clock.__index = Clock

local function u32(n)
  n = n % 4294967296
  if n < 0 then n = n + 4294967296 end
  return n
end

local HUGE = math.huge
local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end

local function tickArg(n)
  n = u32(n)
  if n >= 2147483648 then n = n - 4294967296 end
  return n
end

local function velRaw(v)
  if v == nil then return 0 end
  if type(v) ~= "number" then error("vel must be a number 0..1, got " .. type(v), 3) end
  if not isFinite(v) or v < 0 or v > 1 then error(("vel must be 0..1, got %s"):format(tostring(v)), 3) end
  return 1 + math.floor(v * 128 + 0.5)
end

--- Seconds in `beats` at a constant `bpm`. No project and no tempo history.
function clock.beatsToSeconds(beats, bpm)
  if type(beats) ~= "number" or type(bpm) ~= "number" then
    error("beatsToSeconds(beats, bpm): both arguments must be numbers", 2)
  end
  if bpm <= 0 then error(("beatsToSeconds: bpm must be > 0, got %s"):format(tostring(bpm)), 2) end
  return beats * 60 / bpm
end

--- Seconds in `lines` at `bpm` and `lpb` lines per beat.
function clock.linesToSeconds(lines, bpm, lpb)
  if type(lines) ~= "number" or type(bpm) ~= "number" or type(lpb) ~= "number" then
    error("linesToSeconds(lines, bpm, lpb): all arguments must be numbers", 2)
  end
  if bpm <= 0 or lpb <= 0 then
    error(("linesToSeconds: bpm and lpb must be > 0, got bpm=%s lpb=%s"):format(tostring(bpm), tostring(lpb)), 2)
  end
  return (lines / lpb) * 60 / bpm
end

--- Beats in `seconds` at a constant `bpm`.
function clock.secondsToBeats(seconds, bpm)
  if type(seconds) ~= "number" or type(bpm) ~= "number" then
    error("secondsToBeats(seconds, bpm): both arguments must be numbers", 2)
  end
  if bpm <= 0 then error(("secondsToBeats: bpm must be > 0, got %s"):format(tostring(bpm)), 2) end
  return seconds * bpm / 60
end

function Clock:beatsToSeconds(beats) return clock.beatsToSeconds(beats, self.bpm) end
function Clock:linesToSeconds(lines) return clock.linesToSeconds(lines, self.bpm, self.lpb) end
function Clock:secondsToBeats(seconds) return clock.secondsToBeats(seconds, self.bpm) end

function Clock:_beatsAt(seconds)
  return self.anchorBeats + (seconds - self.anchorSeconds) * self.bpm / 60
end

function Clock:_secondsAt(beats)
  return self.anchorSeconds + (beats - self.anchorBeats) * 60 / self.bpm
end

function Clock:_songSeconds()
  local line = self.project:currentLine(true) or 0
  local bpm = self.project:bpm()
  local tpl = self.project:tpl()
  if type(bpm) ~= "number" or bpm <= 0 or type(tpl) ~= "number" then return 0 end
  return line * (tpl / clock.TICKS_PER_BEAT) * (60 / bpm)
end

--- Musical time in seconds. Free-running clocks count from start(); follow clocks report the song playhead.
function Clock:now()
  return self.seconds
end

--- Current musical position in beats (0 at the start).
function Clock:getBeat()
  return self:_beatsAt(self.seconds)
end

--- bar, beat (both 1-based), line (0-based within the beat), fraction (0..1 through that line).
function Clock:position()
  local beats = self:_beatsAt(self.seconds)
  if beats < 0 then beats = 0 end
  local barLen = self.beatsPerBar
  local barIndex = math.floor(beats / barLen)
  local beatInBar = beats - barIndex * barLen
  local beatIndex = math.floor(beatInBar)
  local lineFloat = (beatInBar - beatIndex) * self.lpb
  local line = math.floor(lineFloat + 1e-9)
  if line >= self.lpb then line = math.max(0, math.floor(self.lpb) - 1) end
  local frac = lineFloat - line
  if frac < 0 then frac = 0 end
  if frac > 1 then frac = 1 end
  return barIndex + 1, beatIndex + 1, line, frac
end

--- 0..1 through the current bar.
function Clock:barProgress()
  local beats = self:_beatsAt(self.seconds)
  if beats < 0 then beats = 0 end
  local barLen = self.beatsPerBar
  return (beats - math.floor(beats / barLen) * barLen) / barLen
end

--- 0..1 through the current beat.
function Clock:beatProgress()
  local beats = self:_beatsAt(self.seconds)
  if beats < 0 then beats = 0 end
  return beats - math.floor(beats)
end

local function badSubdivision(fn, sub)
  error(("%s: bad subdivision %s. Valid: %s"):format(fn, tostring(sub), SUBDIVISION_LIST), 4)
end

-- Shared by Clock:_subdivisionBeats and beat-length durations.
local function subdivisionBeats(self, sub, fn)
  if type(sub) == "number" then
    if not isFinite(sub) or sub <= 0 then badSubdivision(fn, sub) end
    return sub
  end
  if sub == "bar" then return self and self.beatsPerBar or 4 end
  if sub == "beat" then return 1 end
  if sub == "line" then return self and 1 / self.lpb or 1 end
  if sub == "1/4" then return 1 end
  if sub == "1/8" then return 0.5 end
  if sub == "1/16" then return 0.25 end
  badSubdivision(fn, sub)
end

function Clock:_subdivisionBeats(sub, fn)
  return subdivisionBeats(self, sub, fn)
end

local ACTION_KEYS = {
  module = true, note = true, freq = true, vel = true, track = true, duration = true, durationBeats = true,
  ctl = true, value = true, to = true, scaled = true, off = true, fn = true,
}

local function validateAction(action, fn)
  if type(action) == "function" then return end
  if type(action) ~= "table" then
    error(("%s: action must be a function or an event table, got %s"):format(fn, type(action)), 3)
  end
  local unknown = {}
  for k in pairs(action) do
    if not ACTION_KEYS[k] then unknown[#unknown + 1] = tostring(k) end
  end
  if #unknown > 0 then
    table.sort(unknown)
    local valid = {}
    for k in pairs(ACTION_KEYS) do valid[#valid + 1] = k end
    table.sort(valid)
    error(("%s: unknown action key '%s'. Valid keys: %s"):format(fn, unknown[1], table.concat(valid, ", ")), 3)
  end
  local needsModule = action.note ~= nil or action.freq ~= nil or action.ctl ~= nil or action.off ~= nil
  if needsModule and action.module == nil then
    error(fn .. ": action needs a module", 3)
  end
  if action.duration ~= nil and type(action.duration) ~= "string"
      and (not isFinite(action.duration) or action.duration < 0) then
    error(("%s: duration must be a finite number of seconds >= 0 or a subdivision name, got %s"):format(fn, tostring(action.duration)), 3)
  end
  if type(action.duration) == "string" then
    local d = action.duration
    if not (d == "bar" or d == "beat" or d == "line" or d == "1/4" or d == "1/8" or d == "1/16") then
      error(("%s: bad subdivision %s. Valid: %s"):format(fn, d, SUBDIVISION_LIST), 3)
    end
  end
  if action.durationBeats ~= nil and (not isFinite(action.durationBeats) or action.durationBeats < 0) then
    error(("%s: durationBeats must be a finite number of beats >= 0, got %s"):format(fn, tostring(action.durationBeats)), 3)
  end
  if action.duration ~= nil and action.durationBeats ~= nil then
    error(fn .. ": give duration (seconds) or durationBeats, not both", 3)
  end
  if action.freq ~= nil and (not isFinite(action.freq) or action.freq <= 0) then
    error(("%s: freq must be a finite number > 0 (Hz), got %s"):format(fn, tostring(action.freq)), 3)
  end
  if action.vel ~= nil and (not isFinite(action.vel) or action.vel < 0 or action.vel > 1) then
    error(("%s: vel must be a number 0..1, got %s"):format(fn, tostring(action.vel)), 3)
  end
  for _, k in ipairs({ "value", "to" }) do
    if action[k] ~= nil and not isFinite(action[k]) then
      error(("%s: %s must be a finite number, got %s"):format(fn, k, tostring(action[k])), 3)
    end
  end
  if action.ctl ~= nil and action.value == nil and action.to == nil then
    error(("%s: controller '%s' needs value= or to="):format(fn, tostring(action.ctl)), 3)
  end
  if action.track ~= nil and not (isFinite(action.track) and action.track == math.floor(action.track)
      and action.track >= 0 and action.track < sunvox.MAX_TRACKS) then
    error(("%s: track must be an integer 0..%d, got %s"):format(fn, sunvox.MAX_TRACKS - 1, tostring(action.track)), 3)
  end
end

function Clock:_readTicks()
  if self.tickSource then return self.tickSource() end
  local raw = sunvox.raw()
  if not raw then return 0 end
  return tonumber(raw.sv_get_ticks()) or 0
end

-- Real-time stamps use the tick counter read after `seconds` advances, so the
-- tick and the musical time describe the same instant. Pairing the new tick
-- with the pre-update time lands about one dt late and the gap follows dt.
function Clock:_tickFor(eventSeconds)
  if self.tickSource or not self.offline then
    -- A negative ahead is intentional. The stamp is then in the past, and the
    -- engine applies it at the next audio slice instead of dropping it.
    local ahead = eventSeconds - self.seconds - self.latency
    return u32(self.frameTicks + math.floor(ahead * self.tps + 0.5))
  end
  local sample = math.floor(eventSeconds * self.sr + 1e-9)
  if sample < 0 then sample = 0 end
  return u32(self.origin + math.floor((sample + self.sampleOffset) * self.tps / self.sr + 1e-9))
end

-- Offline sample timeline: where this clock's event at `seconds` sits, in timeline samples.
function Clock:_posFor(seconds)
  local sample = math.floor(seconds * self.sr + 1e-9)
  if sample < 0 then sample = 0 end
  return sample + (self.sampleOffset or 0)
end

function Clock:_deferring()
  return self.offline and not self.tickSource and sunvox._defer ~= nil
end

function Clock:_withTimestamp(seconds, fn, owner)
  local raw = sunvox.raw()
  local tick = tickArg(self:_tickFor(seconds))
  if self:_deferring() then
    if self._stamps then
      self._stamps[#self._stamps + 1] = { time = seconds, tick = u32(self:_tickFor(seconds)) }
    end
    sunvox._defer.begin(self.project.slot, tick, self:_posFor(seconds), owner, self, owner and owner.occToken)
    local ok, a, b = pcall(fn)
    sunvox._defer.finish()
    if not ok then error(a, 0) end
    return a, b
  end
  if self._stamps then
    self._stamps[#self._stamps + 1] = { time = seconds, tick = u32(self:_tickFor(seconds)) }
  end
  local rc = raw.sv_set_event_t(self.project.slot, 1, tick)
  if rc ~= 0 then
    raw.sv_set_event_t(self.project.slot, 0, 0)
    return nil, "sv_set_event_t failed (" .. tostring(rc) .. ")"
  end
  local ok, a, b = pcall(fn)
  raw.sv_set_event_t(self.project.slot, 0, 0)
  if not ok then
    error(a, 0)
  end
  return a, b
end

function Clock:_playAction(ev)
  local action = ev.action
  ev.acted = false                         -- set once any side effect of this firing has gone out
  if type(action) == "function" then
    ev.acted = true
    action(ev.step, ev.time)
    return true
  end
  if ev.kind == "off" then
    -- Only release the note instance this off belongs to. If a newer note has taken the track since
    -- (voice reuse), or the note was already released, the off is spent without touching the track.
    -- LV26: _tracks can already name a planned replacement, so an automatic off also checks the note
    -- the engine last started. A newer sounding note means this off is spent.
    local sounding = self.project._sounding and self.project._sounding[ev.track]
    if ev.rec and sounding ~= nil and sounding ~= ev.rec then return true end
    if ev.rec and self.project._tracks[ev.track] ~= ev.rec and sounding ~= ev.rec then return true end
    -- LV06: a refused off is not a side effect; it stays owed and is retried on a later update
    local ok, err
    if ev.prerecorded then
      -- already recorded with its stamp at arm time: release the Lua record only, send nothing new
      -- LV06: unless the engine refused it and it is still owed (commit retries it on later updates)
      if ev.commitRefused and not ev.committed and not ev.commitGaveUp then return true end
      if self.project._tracks[ev.track] ~= nil and (ev.rec == nil or self.project._tracks[ev.track] == ev.rec) then
        self.project._tracks[ev.track] = nil
      end
      ok = true
    else
      ok, err = self:_withTimestamp(ev.time, function()
        local n, e = self.project:noteOff(ev.module, nil, ev.track)
        if n == nil then return nil, e end
        return true
      end, ev)
    end
    if ok then ev.acted = true end
    return ok, err
  end
  -- Pick the note's track now (as proj:note would) so pending note-offs on it can be flushed first.
  local track = action.track
  if track == nil and (action.note ~= nil or action.freq ~= nil) and action.off == nil then
    track = self.project:_allocTrack()
  end
  -- A clock note-off due at or before this event, on a track this event is about to reuse or release, is sent
  -- now, ahead of it, while its note still owns the track. Otherwise the new note's record would make that
  -- off skip (and the older note would ring on until this event), and an off queued after this event's
  -- note-on would reach the engine after it.
  local offModule
  if action.off ~= nil and track == nil then offModule = self.project:module(action.module) end
  local fok, ferr = self:_flushOffs(function(o)
    if track ~= nil then return o.track == track end
    return offModule ~= nil and o.rec ~= nil and o.rec.module == offModule
  end, ev.time)
  if not fok then ev.acted = true; return nil, ferr end
  local silent = self:_zeroLength(ev, action)
  local function go()
    if action.fn then ev.acted = true; action.fn(ev.step, ev.time) end
    if action.off ~= nil then
      local o = action.off
      local n, e = self.project:noteOff(action.module, o ~= true and o or nil, track)
      if n == nil then return nil, e end
      ev.acted = true
    end
    if silent then
      -- LV27: a zero-length occurrence sends neither its attack nor its release.
    elseif action.freq ~= nil then
      local hz = action.freq
      local n = math.max(1, math.min(127, math.floor(sunvox.freqToNote(hz) + 0.5)))
      local used, err = self.project:note(action.module, n, action.vel, track)
      if used == nil then return nil, err end
      ev.acted = true
      ev.firedRec = self.project._tracks[used]
      ev.firedTrack = used
      ev.firedNote = n
      self:_rememberNote(ev, used)
      local bok, berr = self.project:bend(used, hz, action.module)
      if not bok then return nil, berr end
    elseif action.note ~= nil then
      local used, err = self.project:note(action.module, action.note, action.vel, track)
      if used == nil then return nil, err end
      ev.acted = true
      ev.firedRec = self.project._tracks[used]
      ev.firedTrack = used
      ev.firedNote = sunvox.noteNumber(action.note)
      self:_rememberNote(ev, used)
    end
    if action.ctl ~= nil then
      local value = action.to
      if value == nil then value = action.value end
      if type(value) ~= "number" then
        error("clock action controller '" .. tostring(action.ctl) .. "' needs value= or to=", 0)
      end
      -- proj:ctl converts scaled=0/1/2, then sv_send_event (0..32768 only) runs under
      -- the timestamp. It also clears a Lua ramp on that controller immediately,
      -- which can be up to one lookahead before the stamped value lands. See README.
      local sent, cerr = self.project:ctl(action.module, action.ctl, value, { scaled = action.scaled })
      if sent == nil then return nil, cerr end
      ev.acted = true
    end
    return true
  end
  return self:_withTimestamp(ev.time, go, ev)
end

function Clock:_flushOffs(match, before)
  local list = {}
  for i = 1, #self.events do
    local o = self.events[i]
    if o.kind == "off" and not o.sent and not o.cancelled and o.time <= before + 1e-12 and match(o) then
      list[#list + 1] = o
    end
  end
  if #list == 0 then return true end
  table.sort(list, function(a, b) if a.time ~= b.time then return a.time < b.time end return a.id < b.id end)
  for _, o in ipairs(list) do
    if o.prerecorded then
      -- already recorded with its stamp: only release the Lua record, so the new note can take the track
      local tr = self.project._tracks
      if tr[o.track] ~= nil and (o.rec == nil or tr[o.track] == o.rec) then tr[o.track] = nil end
      o.sent = true
    else
      local ok, err = self:_playAction(o)
      if not ok then return nil, err end
      o.sent = true
    end
  end
  return true
end

-- Seconds a note action lasts: duration (seconds, or a subdivision name) or durationBeats, at the current tempo.
function Clock:_durationSeconds(action)
  if action.durationBeats ~= nil then return clock.beatsToSeconds(action.durationBeats, self.bpm) end
  if type(action.duration) == "string" then
    return clock.beatsToSeconds(subdivisionBeats(self, action.duration, "clock action"), self.bpm)
  end
  return action.duration
end

-- LV27: duration 0, or a positive duration that lands on the same sample or tick as the attack.
function Clock:_zeroLength(ev, action)
  if type(action) ~= "table" then return false end
  if action.note == nil and action.freq == nil then return false end
  if action.duration == nil and action.durationBeats == nil then return false end
  local dur = self:_durationSeconds(action)
  if dur == nil then return false end
  if dur <= 0 then return true end
  local endt = ev.time + dur
  if self:_deferring() then return self:_posFor(endt) <= self:_posFor(ev.time) end
  return self:_tickFor(endt) == self:_tickFor(ev.time)
end

function Clock:_rememberNote(ev, track)
  local rec = ev.firedRec
  if not rec then return end
  rec.clock = self
  local action = ev.action
  rec.durationless = type(action) == "table" and action.duration == nil and action.durationBeats == nil
  if ev.occToken then ev.occToken.rec = rec end
  self._owned = self._owned or {}
  self._owned[#self._owned + 1] = { track = track, rec = rec, ev = ev, token = ev.occToken }
end

function Clock:_armOff(ev)
  local action = ev.action
  if type(action) ~= "table" or (action.duration == nil and action.durationBeats == nil) then return end
  if not ev.firedTrack then return end
  self._id = self._id + 1
  local off = {
    id = self._id,
    kind = "off",
    time = ev.time + self:_durationSeconds(action),
    module = action.module,
    note = ev.firedNote,
    track = ev.firedTrack,
    rec = ev.firedRec,                    -- the note instance (Project:note's record) this off may release
    parent = ev.id,
    parentEv = ev,
    token = ev.occToken,                  -- the note-on occurrence (offline: its commands may still wait in Lua)
    cancelled = false,
    sent = false,
  }
  ev.offId = off.id
  self.events[#self.events + 1] = off
  -- LV01: offline, record the automatic note-off now, with its own stamp, so it waits in Lua next to the other
  -- commands and reaches the engine in stamp order at its slice. Its Lua bookkeeping still happens when it is due.
  if self:_deferring() and self.project and not self.project:isClosed() then
    if not (off.rec and self.project._tracks[off.track] ~= off.rec) then
      local proj = self.project
      local m = proj:module(off.module)
      local held = proj._tracks[off.track]
      off.recorded = false
      if self._stamps then
        self._stamps[#self._stamps + 1] = { time = off.time, tick = u32(self:_tickFor(off.time)) }
      end
      sunvox._defer.begin(proj.slot, tickArg(self:_tickFor(off.time)), self:_posFor(off.time), off, self, off.token)
      pcall(proj.noteOff, proj, m, nil, off.track)
      sunvox._defer.finish()
      if held and proj._tracks[off.track] == nil then proj._tracks[off.track] = held end   -- still sounding
      off.prerecorded = off.recorded == true
    end
  end
end

function Clock:_due(ev)
  if ev.cancelled or ev.sent or ev.planned then return false end
  if self._closed and not (type(ev.action) == "function" and ev.kind ~= "off") then return false end
  if ev.kind == "ahead" then
    return ev.time <= self.seconds + self.lookahead + 1e-12
  end
  if ev.kind == "off" or type(ev.action) == "function" then
    return self.seconds + 1e-12 >= ev.time
  end
  return ev.time <= self.seconds + self.lookahead + 1e-12
end

function Clock:_nextDue()
  local best
  for i = 1, #self.events do
    local ev = self.events[i]
    if self:_due(ev) and (not best or ev.time < best.time or (ev.time == best.time and ev.id < best.id)) then
      best = ev
    end
  end
  return best
end

-- Mark a fired occurrence done: a repeat moves on to its next step, a one-shot is consumed. Offline, a one-shot
-- whose commands are still recorded in Lua is "planned" instead: it stays listed (not due) until the render
-- commits it, and it does not count as sent for anyone waiting on the note.
function Clock:_complete(ev)
  if ev.kind == "every" or ev.kind == "ahead" then
    ev.step = ev.step + 1
    ev.beat = ev.beat + ev.stepBeats
    ev.time = self:_secondsAt(ev.beat)
  elseif ev.recorded and not ev.committed then
    ev.planned = true
  else
    ev.sent = true
  end
end

function Clock:_fire(ev)
  local failed
  ev.recorded = false
  if ev.kind == "ahead" then
    ev.acted = true
    -- LV52: a throwing bare function is still consumed or advanced, so its side effects are not replayed.
    local pok, perr = pcall(ev.action, ev.step, ev.time, ev.beat)
    if not pok then
      self:_complete(ev)
      error(perr, 0)
    end
  elseif type(ev.action) == "function" then
    ev.acted = true
    local pok, perr = pcall(ev.action, ev.step, ev.time)
    if not pok then
      self:_complete(ev)
      error(perr, 0)
    end
  else
    ev.firedTrack, ev.firedNote, ev.firedRec = nil, nil, nil   -- a repeat's earlier occurrence must not arm this one
    ev.occToken = {}                      -- this occurrence's recorded/committed state (repeats reuse ev)
    -- LV06: a callback or write that throws after a side effect must not replay the attack or the callback
    local pok, ok, err = pcall(self._playAction, self, ev)
    if not pok then
      self:_armOff(ev)
      if ev.acted then self:_complete(ev) end
      error(ok, 0)
    end
    self:_armOff(ev)                       -- a note that did start still gets its off, even if a later step failed
    -- Once any side effect has gone out the event counts as sent: it is never replayed. The error is still
    -- returned by update. If nothing went out, the event stays queued and is tried again next frame.
    if not ok and not ev.acted then
      if ev.kind == "off" then
        ev.offTries = (ev.offTries or 0) + 1
        if ev.offTries >= clock.OFF_RETRY_CAP then
          ev.sent = true
          return nil, ("%s (gave up after %d refused attempts; the note may still sound)"):format(tostring(err), ev.offTries)
        end
      end
      return nil, err
    end
    if not ok then failed = err end
  end
  self:_complete(ev)
  if failed then return nil, failed end
  return true
end

function Clock:_purge()
  local keep = {}
  for i = 1, #self.events do
    local ev = self.events[i]
    if not ev.cancelled and not ev.sent then keep[#keep + 1] = ev end
  end
  self.events = keep
end

function Clock:_skipStale(ev)
  if self.late ~= "drop" then return false end
  if ev.kind == "off" then return false end      -- a dropped note-off would leave its note stuck on
  if ev.time >= self.frameStart - 1e-9 then return false end
  if ev.releases and ev.kind ~= "every" then return false end   -- an explicit off= is never dropped either
  if ev.kind == "every" or ev.kind == "ahead" then
    local guard = 0
    if ev.releases then
      -- skip to the last stale occurrence and fire that one late, so its off= still goes out once
      while self:_secondsAt(ev.beat + ev.stepBeats) < self.frameStart - 1e-9 and guard < 100000 do
        ev.step = ev.step + 1
        ev.beat = ev.beat + ev.stepBeats
        ev.time = self:_secondsAt(ev.beat)
        guard = guard + 1
      end
      return false
    end
    while ev.time < self.frameStart - 1e-9 and guard < 100000 do
      ev.step = ev.step + 1
      ev.beat = ev.beat + ev.stepBeats
      ev.time = self:_secondsAt(ev.beat)
      guard = guard + 1
    end
    return false
  end
  ev.sent = true
  return true
end

function Clock:_dispatch()
  local n, guard, firstErr = 0, 0, nil
  while n < clock.MAX_EVENTS_PER_UPDATE and guard < 100000 do
    guard = guard + 1
    local ev = self:_nextDue()
    if not ev then break end
    if not self:_skipStale(ev) and self:_due(ev) then
      local ok, err = self:_fire(ev)
      if not ok then
        -- a partly failed event has been consumed or advanced, so the events after it still fire;
        -- one that sent nothing stays queued and stops this update, to be retried next frame
        if not firstErr then firstErr = err end
        if not ev.sent and ev.kind ~= "every" and not ev.acted then break end
        if (ev.kind == "every" or ev.kind == "ahead") and not ev.acted then break end
      end
      n = n + 1
    end
  end
  self:_purge()
  if firstErr then return nil, firstErr end
  return true
end

local function push(self, ev)
  if type(ev.action) == "table" then                 -- the caller's table may be reused or edited later
    local copy = {}
    for k, v in pairs(ev.action) do copy[k] = v end
    ev.action = copy
  end
  self.events[#self.events + 1] = ev
  return ev
end

--- Schedule `action` at absolute beat `beat` (0 is the start, on the current tempo map).
--- Returns a handle for cancel. The action is a function(step, time) or an event table
--- (module, note|freq, vel, track, duration, ctl, value|to, off, fn).
function Clock:at(beat, action)
  if not isFinite(beat) then error("clock:at(beat, action): beat must be a finite number, got " .. tostring(beat), 2) end
  validateAction(action, "clock:at")
  self._id = self._id + 1
  return push(self, {
    id = self._id, kind = "once", beat = beat, time = self:_secondsAt(beat),
    action = action, step = 1, cancelled = false, sent = false,
    releases = type(action) == "table" and action.off ~= nil,   -- explicit off=: protected like a duration off
  })
end

--- Schedule `action` on the next boundary of `subdivision` at or after now. Without `action`, schedules
--- nothing and returns that boundary beat.
--- subdivision: "bar", "beat", "line", "1/4", "1/8", "1/16", or a number of beats.
function Clock:quantize(subdivision, action)
  if action ~= nil then validateAction(action, "clock:quantize") end
  local step = self:_subdivisionBeats(subdivision, "clock:quantize")
  local beatsNow = self:_beatsAt(self.seconds)
  local q = math.floor(beatsNow / step + 1e-9)
  local boundary = q * step
  if boundary < beatsNow - 1e-9 then boundary = (q + 1) * step end
  if action == nil then return boundary end          -- (r): just the next boundary beat
  return self:at(boundary, action)
end

--- Repeat fn(step, time, beat) on every `subdivision`, starting at the next boundary at or after now, but
--- fire it one lookahead window early, so notes fn queues with clock:at for that step are stamped and sent in
--- the same update. step starts at 1. Cancel the returned handle to stop the repeat.
function Clock:everyAhead(subdivision, fn)
  if type(fn) ~= "function" then
    error("clock:everyAhead(subdivision, fn): fn must be a function, got " .. type(fn), 2)
  end
  local step = self:_subdivisionBeats(subdivision, "clock:everyAhead")
  local beatsNow = self:_beatsAt(self.seconds)
  local q = math.floor(beatsNow / step + 1e-9)
  local boundary = q * step
  if boundary < beatsNow - 1e-9 then boundary = (q + 1) * step end
  self._id = self._id + 1
  return push(self, {
    id = self._id, kind = "ahead", beat = boundary, stepBeats = step, time = self:_secondsAt(boundary),
    action = fn, step = 1, cancelled = false, sent = false,
  })
end

--- Repeat `action` on every `subdivision`. Functions are called as fn(step, time)
--- with step starting at 1. Cancel the returned handle to stop the repeat.
function Clock:every(subdivision, action)
  validateAction(action, "clock:every")
  local step = self:_subdivisionBeats(subdivision, "clock:every")
  local beatsNow = self:_beatsAt(self.seconds)
  local q = math.floor(beatsNow / step + 1e-9)
  local boundary = q * step
  if boundary < beatsNow - 1e-9 then boundary = (q + 1) * step end
  self._id = self._id + 1
  return push(self, {
    id = self._id, kind = "every", beat = boundary, stepBeats = step, time = self:_secondsAt(boundary),
    action = action, step = 1, cancelled = false, sent = false,
    releases = type(action) == "table" and action.off ~= nil,
  })
end

--- Drop a handle from at / quantize / every. Once a note-on has been handed to SunVox, cancel cannot pull it
--- back, so its pending note-off is kept and still releases that note; only occurrences not yet sent are dropped.
--- A one-shot event with off= is a release too: cancel keeps it and returns false. Cancelling an every() that
--- has off= stops the repeat (true).
function Clock:cancel(handle)
  if type(handle) ~= "table" or handle.id == nil then
    error("clock:cancel(handle): expected a handle from at, quantize, or every", 2)
  end
  local kept, mine = false, false
  for i = 1, #self.events do
    local ev = self.events[i]
    if ev == handle then mine = true end
    if ev == handle and ev.kind ~= "off" then
      if ev.releases and ev.kind ~= "every" then kept = true else ev.cancelled = true end
    end
  end
  if kept then return false end
  if mine or handle.sent then handle.cancelled = true end   -- a handle from another clock is left alone
  if mine then self:_unwindCancelled(handle) end
  return true
end

-- LV26/LV49: cancelling an attack that is still only planned in Lua drops its paired release and frees
-- the track reservation, so neither can touch a later note on that track.
function Clock:_unwindCancelled(handle)
  if type(handle.action) ~= "table" then return end
  local token = handle.occToken
  local committed = token and token.committed
  if handle.sent and not handle.planned then committed = true end
  if committed then return end
  if not (handle.planned or (token and token.recorded)) then return end
  for i = 1, #self.events do
    local o = self.events[i]
    if o.kind == "off" and o.parentEv == handle and (token == nil or o.token == token) and not o.sent then
      o.cancelled = true
      if sunvox._defer then sunvox._defer.drop(self, function(owner) return owner == o end) end
    end
  end
  if sunvox._defer then
    sunvox._defer.drop(self, function(owner) return owner == handle end)
  end
  local rec = handle.firedRec
  local track = handle.firedTrack
  local proj = self.project
  if rec and track ~= nil and proj and not proj:isClosed() and proj._tracks[track] == rec then
    local sounding = proj._sounding and proj._sounding[track]
    if sounding ~= rec then proj._tracks[track] = nil end
  end
end

-- Offline audio timeline shared by every running offline clock of this sunvox module. sunvox.setAudioTimeSource
-- holds one function; the first clock to start installs it, later clocks join it (each keeps a sample offset
-- from where it joined), and it is cleared only when the last of them stops, and only if it is still ours.
local function timelineOf() return sunvox._clockTimeline end

-- Release the timeline once no running clock uses it and no recorded command still waits for a slice.
local function releaseTimeline(tl)
  if not tl or next(tl.users) ~= nil then return end
  if sunvox._defer and sunvox._defer.pending() > 0 then tl.held = true; return end
  tl.held = false
  if sunvox.getAudioTimeSource() == tl.fn then sunvox.setAudioTimeSource(nil) end
  if sunvox._clockTimeline == tl then sunvox._clockTimeline = nil end
end

local function removeSource(self)
  if not self._installed then return end
  local tl = self._tl
  self._installed, self._tl = false, nil
  if not tl then return end
  tl.users[self] = nil
  releaseTimeline(tl)
end

local function installSource(self)
  if not self.offline then return end
  removeSource(self)
  local tl = timelineOf()
  if not tl or sunvox.getAudioTimeSource() ~= tl.fn then
    -- The old timeline is gone (sunvox.deinit cleared it, or someone installed another source): its clocks drop
    -- out. They stop, and start() puts them on the new timeline.
    if tl then
      for c in pairs(tl.users) do c._installed, c._tl, c.running = false, nil, false end
    end
    -- Wall-stamped events sit at sv_get_ticks(). Stay 2^30 ticks (~6 h) ahead so
    -- they are already in the past. Tick 0 means "as soon as possible".
    local wall = tonumber(sunvox.raw().sv_get_ticks()) or 0
    local origin = u32(wall + 2 ^ 30)
    if origin == 0 then origin = 1 end
    -- LV23: weak keys, so a clock (and its closed project) that the host dropped can be collected
    tl = { origin = origin, samples = self.audioSamples, tps = self.tps, sr = self.sr,
      users = setmetatable({}, { __mode = "k" }) }
    tl.fn = function(n)
      local tick = tl.origin + math.floor(tl.samples * tl.tps / tl.sr + 1e-12)
      tl.samples = tl.samples + n
      for c in pairs(tl.users) do c.audioSamples = c.audioSamples + n end
      return tickArg(tick)
    end
    sunvox._clockTimeline = tl
    sunvox.setAudioTimeSource(tl.fn)
  end
  tl.held = false
  tl.users[self] = true
  self._tl = tl
  self.origin = tl.origin
  self.sampleOffset = tl.samples - self.audioSamples
  self._installed = true
end

if sunvox._defer then
  sunvox._defer.hooks(function()
    local tl = sunvox._clockTimeline
    -- LV23: clocks the host dropped are collected out of the weak user set; release an abandoned timeline
    if not tl or sunvox.getAudioTimeSource() ~= tl.fn then return nil end
    return tl.samples
  end, function()
    local tl = sunvox._clockTimeline
    if tl and tl.held then releaseTimeline(tl) end
  end, function()
    -- LV23: clocks the host dropped are collected out of the weak user set; release an abandoned timeline
    local tl = sunvox._clockTimeline
    if tl and next(tl.users) == nil and sunvox._defer.pending() == 0 then releaseTimeline(tl) end
  end)
end

-- read-only telemetry (D5) -----------------------------------------------------------------------------------
--- clock:isRunning() -> true between start() and stop().
function Clock:isRunning() return self.running == true end

--- clock:getLookahead() -> the lookahead window in seconds.
function Clock:getLookahead() return self.lookahead end

--- clock:getPendingCount() -> scheduled events not yet sent or cancelled (notes, note-offs, controllers,
--- function calls and repeating steps).
function Clock:getPendingCount()
  local n = 0
  for i = 1, #self.events do
    local ev = self.events[i]
    if not ev.cancelled and not ev.sent then n = n + 1 end
  end
  return n
end

--- Begin scheduling. A stopped clock resumes from the same musical time; it does not jump back to 0.
function Clock:start()
  self.running = true
  if self.offline then
    self.sr = sunvox.getSampleRate() or self.sr
    self.tps = tonumber(sunvox.raw().sv_get_ticks_per_second()) or self.tps
  else
    self.frameTicks = tonumber(sunvox.raw().sv_get_ticks()) or 0
    self.frameStart = self.seconds
  end
  if self.offline and not self.tickSource then
    if self.follow then
      local sec = self:_songSeconds()
      self.seconds = sec
      self.audioSamples = math.floor(sec * self.sr + 1e-9)
      self.schedSamples = self.audioSamples
    end
    installSource(self)
  end
  return true
end

--- Pause. Pending events stay queued. This clock leaves the offline render timeline; the timeline itself is
--- released when no other running clock uses it.
function Clock:stop()
  self.running = false
  removeSource(self)
  -- Release the notes this clock started and still holds (their note-offs are pending). Sent without a
  -- timestamp, so they take effect now. A note-off the engine refuses stays queued for a later stop or update.
  local firstErr
  if self.project and not self.project:isClosed() then
    local offs = {}
    for i = 1, #self.events do
      local o = self.events[i]
      if o.kind == "off" and not o.sent and not o.cancelled then offs[#offs + 1] = o end
    end
    table.sort(offs, function(a, b) if a.time ~= b.time then return a.time < b.time end return a.id < b.id end)
    for _, o in ipairs(offs) do
      if o.rec and self.project._tracks[o.track] ~= o.rec then
        o.sent = true                                   -- its note is gone or the track was reused: spent
      elseif o.prerecorded and o.token and o.token.recorded and not o.token.committed then
        -- the note-on has not reached the engine yet: neither will, so drop both recorded commands
        sunvox._defer.drop(self, function(owner) return owner == o or owner == o.parentEv end)
        if o.rec and self.project._tracks[o.track] == o.rec then self.project._tracks[o.track] = nil end
        o.sent = true
      else
        if o.prerecorded then sunvox._defer.drop(self, function(owner) return owner == o end) end
        local n, e = self.project:noteOff(o.module, nil, o.track)
        if n == nil then
          firstErr = firstErr or e
          o.offTries = (o.offTries or 0) + 1
          self._stopDebt = self._stopDebt or {}
          self._stopDebt[#self._stopDebt + 1] = o
        else
          o.sent = true
        end
      end
    end
    -- LV49: durationless notes never create an automatic off, so release the ones this clock started
    -- and that are still sounding. Planned notes that have not reached the engine are left queued.
    local owned = self._owned or {}
    local keepOwned = {}
    for _, item in ipairs(owned) do
      local rec = item.rec
      local sounding = self.project._sounding and self.project._sounding[item.track]
      if rec and rec.durationless and rec.clock == self and sounding == rec then
        local n, e = self.project:noteOff(rec.module, nil, item.track)
        if n == nil then
          firstErr = firstErr or e
          item.offTries = (item.offTries or 0) + 1
          self._stopDebt = self._stopDebt or {}
          self._stopDebt[#self._stopDebt + 1] = { track = item.track, rec = rec, module = rec.module, offTries = item.offTries }
          keepOwned[#keepOwned + 1] = item
        end
      elseif rec and rec.durationless and item.token and item.token.recorded and not item.token.committed and not item.ev.cancelled then
        -- LV49: like a planned note with a duration, a recorded durationless attack that has not reached
        -- the engine is dropped, so it cannot start after stop and then hang with no release.
        if sunvox._defer then sunvox._defer.drop(self, function(owner) return owner == item.ev end) end
        item.ev.cancelled = true
        if self.project._tracks[item.track] == rec and sounding ~= rec then self.project._tracks[item.track] = nil end
      end
    end
    self._owned = keepOwned
    self:_purge()
  end
  if firstErr then return nil, firstErr end
  return true
end

--- Change tempo from the next event onward. Beats already played stay where they were.
function Clock:setBpm(bpm)
  if not isFinite(bpm) or bpm <= 0 then
    error(("clock:setBpm: bpm must be a finite number > 0, got %s"):format(tostring(bpm)), 2)
  end
  local beatsNow = self:_beatsAt(self.seconds)
  self.anchorSeconds = self.seconds
  self.anchorBeats = beatsNow
  self.bpm = bpm
  for i = 1, #self.events do
    local ev = self.events[i]
    if not ev.sent and not ev.cancelled and ev.beat ~= nil and ev.kind ~= "off" then
      ev.time = self:_secondsAt(ev.beat)
    end
  end
  -- Pending note-offs keep their own time: note-on time + duration (seconds). A repeating parent has already
  -- moved on to its next occurrence, so it is not the reference.
  return bpm
end

--- Advance one frame. `dt` is the love.update delta in seconds.
--- Offline, the matching render is math.floor of the carried dt * sampleRate samples
--- (the fraction carries to the next frame). Returns true, or nil, err if a send fails.
-- LV06: note-offs a stop() could not send are owed; retry them once per later update, even while stopped.
function Clock:_retryStopOffs()
  if not self._stopDebt then return true end
  if not self.project or self.project:isClosed() then self._stopDebt = nil; return true end
  local firstErr, keep = nil, {}
  for _, o in ipairs(self._stopDebt) do
    if o.sent or o.cancelled or (o.rec and self.project._tracks[o.track] ~= o.rec) then
      o.sent = true
    else
      local n, e = self.project:noteOff(o.module, nil, o.track)
      if n == nil then
        o.offTries = (o.offTries or 0) + 1
        if o.offTries >= clock.OFF_RETRY_CAP then
          o.sent = true
          firstErr = firstErr or ("%s (gave up after %d refused attempts; the note may still sound)"):format(tostring(e), o.offTries)
        else
          keep[#keep + 1] = o
          firstErr = firstErr or e
        end
      else
        o.sent = true
      end
    end
  end
  self._stopDebt = #keep > 0 and keep or nil
  self:_purge()
  if firstErr then return nil, firstErr end
  return true
end

function Clock:update(dt)
  self._updSeq = (self._updSeq or 0) + 1
  if self.project and self.project:isClosed() and not self.running then return nil, "clock: project is closed" end
  if not self.running then
    if self._stopDebt then return self:_retryStopOffs() end
    return true
  end
  if self._installed and (not self._tl or sunvox.getAudioTimeSource() ~= self._tl.fn) then
    local tl = self._tl
    if tl then tl.users[self] = nil end
    self._installed, self._tl, self.running = false, nil, false
    return nil, "clock: the offline timeline was reset (sunvox.deinit or another audio-time source); call start() again"
  end
  dt = dt or 0
  if type(dt) ~= "number" then error("clock:update(dt): dt must be a number", 2) end
  if dt ~= dt then dt = 0 end                                     -- NaN is treated as 0, as before
  if dt == math.huge or dt == -math.huge then error("clock:update(dt): dt must be a finite number, got " .. tostring(dt), 2) end
  if dt < 0 then dt = 0 end
  self.frameStart = self.seconds
  -- LV23: a closed project cannot report its song position; the closed-project path below handles it
  if self.follow and self.project and not self.project:isClosed() then
    self.seconds = self:_songSeconds()
  elseif self.tickSource or not self.offline then
    self.seconds = self.seconds + dt
  else
    self.sampleAcc = self.sampleAcc + dt * self.sr
    local frames = math.floor(self.sampleAcc)
    self.sampleAcc = self.sampleAcc - frames
    self.schedSamples = self.schedSamples + frames
    self.seconds = self.schedSamples / self.sr
  end
  if self.tickSource or not self.offline then
    self.frameTicks = self:_readTicks()
  end
  -- H4: a closed project cannot take engine events. Plain function callbacks still run; anything that would
  -- reach the engine stays queued, and update says why.
  self._closed = not self.project or self.project:isClosed()
  local ok, err = self:_dispatch()
  if self._commitErrs then
    local ce = table.concat(self._commitErrs, "; ")
    self._commitErrs = nil
    if ok then ok, err = nil, ce else err = tostring(err) .. "; " .. ce end
  end
  if self._closed then return nil, "clock: project is closed" end
  return ok, err
end

--- clock.new(project, opts) -> clock.
--- opts.bpm, opts.lpb (lines per beat), opts.beatsPerBar (default 4),
--- opts.lookahead (seconds, default 0.1), opts.follow (track the song playhead),
--- opts.latency (seconds of output buffer to compensate in real time; default 0).
--- opts.late: "keep" (default) still fires events whose time already passed before this
--- frame (catch-up). "drop" skips those stale notes and function callbacks. Events that
--- fall inside the current dt are delivered either way.
--- opts.ticks: function() -> tick counter, instead of sv_get_ticks. Used for a simulated
--- real-time clock. When set, stamps use that counter rather than the offline sample map.
--- opts.debugStamps: when true, each stamp is kept on the clock as `_stamps`. Off by default.
--- bpm and lpb default to the project's bpm and 24/tpl.
function clock.new(project, opts)
  if type(project) ~= "table" or project.slot == nil then
    error("clock.new(project, opts): project must be a sunvox Project", 2)
  end
  opts = opts or {}
  if type(opts) ~= "table" then error("clock.new: opts must be a table", 2) end
  local bpm = opts.bpm or project:bpm()
  local lpb = opts.lpb
  if lpb == nil then
    local tpl = project:tpl()
    if type(tpl) ~= "number" or tpl <= 0 then
      return nil, "clock.new: the project has no tpl; pass opts.lpb"
    end
    lpb = clock.TICKS_PER_BEAT / tpl
  end
  if not isFinite(bpm) or bpm <= 0 then
    error(("clock.new: bpm must be a finite number > 0, got %s"):format(tostring(bpm)), 2)
  end
  if not isFinite(lpb) or lpb <= 0 then
    error(("clock.new: lpb must be a finite number > 0, got %s"):format(tostring(lpb)), 2)
  end
  local beatsPerBar = opts.beatsPerBar or 4
  if not isFinite(beatsPerBar) or beatsPerBar <= 0 then
    error(("clock.new: beatsPerBar must be a finite number > 0, got %s"):format(tostring(beatsPerBar)), 2)
  end
  local lookahead = opts.lookahead
  if lookahead == nil then lookahead = clock.DEFAULT_LOOKAHEAD end
  if not isFinite(lookahead) or lookahead < 0 then
    error(("clock.new: lookahead must be a finite number >= 0, got %s"):format(tostring(lookahead)), 2)
  end
  local latency = opts.latency or 0
  if not isFinite(latency) or latency < 0 then
    error(("clock.new: latency must be a finite number >= 0, got %s"):format(tostring(latency)), 2)
  end
  local late = opts.late or "keep"
  if late ~= "keep" and late ~= "drop" then
    error(("clock.new: late must be \"keep\" or \"drop\", got %s"):format(tostring(late)), 2)
  end
  if opts.ticks ~= nil and type(opts.ticks) ~= "function" then
    error("clock.new: ticks must be a function() -> tick count", 2)
  end
  if not sunvox.raw() then return nil, "clock.new: sunvox is not initialised" end
  local tps = tonumber(sunvox.raw().sv_get_ticks_per_second())
  if not tps or tps <= 0 then return nil, "clock.new: sv_get_ticks_per_second returned " .. tostring(tps) end
  local self = setmetatable({
    project = project,
    bpm = bpm,
    lpb = lpb,
    beatsPerBar = beatsPerBar,
    lookahead = lookahead,
    follow = opts.follow and true or false,
    latency = latency,
    late = late,
    tickSource = opts.ticks,
    offline = sunvox.isOffline(),
    sr = sunvox.getSampleRate() or 44100,
    tps = tps,
    origin = clock.ORIGIN,
    sampleOffset = 0,
    seconds = 0,
    anchorSeconds = 0,
    anchorBeats = 0,
    frameStart = 0,
    frameTicks = 0,
    sampleAcc = 0,
    schedSamples = 0,
    audioSamples = 0,
    running = false,
    events = {},
    _stamps = opts.debugStamps and {} or nil,
    _id = 0,
    _installed = false,
  }, Clock)
  return self
end

return clock

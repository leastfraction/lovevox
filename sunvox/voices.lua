--- Voice manager for lovevox (v1.4 E4; closes backlog s): plays notes on a pool of SunVox tracks with global
--- and per-group polyphony caps, priorities and steal policies, and hands back stale-safe voice handles.
--- require("sunvox.voices") from the repo root. A vendored copy loaded as require("lib.sunvox.voices")
--- attaches to require("lib.sunvox") instead.
--
-- A manager owns a fixed set of SunVox tracks (0..maxVoices-1 by default, or an explicit list), so callers can
-- keep other tracks for clocks, cues or patterns. vm:play(spec) takes a free owned track, or, when the global
-- or the voice's group cap is full, steals one according to a policy:
--   "lowest_priority"  the lowest priority (oldest on ties); refuses if every candidate outranks the new voice
--   "oldest"           the oldest active voice
--   "quietest"         the lowest velocity (oldest on ties)
--   "none"             refuses: play returns nil, "voice budget full"
-- A stolen voice gets a note-off, its handle is marked stale, and its onSteal runs; the track is then reused
-- with a new generation token.
--
-- Handles carry that generation. h:release, h:bend, h:ctl and h:setPriority act only while this exact voice
-- still owns its track; afterwards they return false, "stale voice" and send nothing, so a late release can
-- never cut off the voice that took the track over.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.voices$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local rangeArg, intArg, finiteArg = A.rangeArg, A.intArg, A.finiteArg
local MAX_TRACKS = sunvox.MAX_TRACKS or 32

local voices = {}
local Manager = {}
Manager.__index = Manager
local Handle = {}
Handle.__index = Handle

local POLICIES = { oldest = true, quietest = true, lowest_priority = true, none = true }
local POLICY_LIST = '"oldest", "quietest", "lowest_priority" or "none"'

local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end

local function isProj(v)
  return type(v) == "table" and type(v.note) == "function" and type(v.bend) == "function"
end

local function unknownKeys(t, allowed, what, fn, level)
  local bad = {}
  for k in pairs(t) do if not allowed[k] then bad[#bad + 1] = tostring(k) end end
  if #bad > 0 then
    table.sort(bad)
    local ok = {}
    for k in pairs(allowed) do ok[#ok + 1] = k end
    table.sort(ok)
    error(("%s: %s: unknown key %s. Valid keys: %s"):format(fn, what, table.concat(bad, ", "), table.concat(ok, ", ")),
      (level or 3) + 1)
  end
end

local function tableArg(v, what, fn, level)
  if type(v) ~= "table" then error(fn .. ": " .. what .. " must be a table, got " .. show(v), (level or 3) + 1) end
  return v
end

local function nameArg(v, what, fn, level)
  if type(v) ~= "string" or v == "" then
    error(fn .. ": " .. what .. " must be a non-empty string, got " .. show(v), (level or 3) + 1)
  end
  return v
end

local function policyArg(v, what, fn, level)
  if not POLICIES[v] then error(fn .. ": " .. what .. " must be " .. POLICY_LIST .. ", got " .. show(v), (level or 3) + 1) end
  return v
end

local function isClock(c)
  return type(c) == "table" and type(c.getBeat) == "function" and type(c.bpm) == "number"
end

-- ---------------------------------------------------------------------------------------------------------
-- Construction
-- ---------------------------------------------------------------------------------------------------------
local NEW_KEYS = { maxVoices = true, tracks = true, steal = true, groups = true, clock = true }
local GROUP_KEYS = { maxVoices = true, steal = true }

local function readTracks(t, fn)
  tableArg(t, "tracks", fn, 2)
  local list, seen = {}, {}
  if t.first ~= nil or t.last ~= nil then
    unknownKeys(t, { first = true, last = true }, "tracks", fn, 2)
    local a = intArg(t.first, fn, "tracks.first", 0, MAX_TRACKS - 1, 4)
    local b = intArg(t.last, fn, "tracks.last", 0, MAX_TRACKS - 1, 4)
    if a > b then error(fn .. ": tracks.first must be <= tracks.last", 3) end
    for x = a, b do list[#list + 1] = x end
  else
    for i = 1, #t do
      local x = intArg(t[i], fn, "tracks[" .. i .. "]", 0, MAX_TRACKS - 1, 4)
      if seen[x] then error(fn .. ": track " .. x .. " is listed twice", 3) end
      seen[x] = true
      list[#list + 1] = x
    end
    if #list == 0 then error(fn .. ": tracks must list at least one track", 3) end
    for k in pairs(t) do
      if type(k) ~= "number" or k < 1 or k > #list or k ~= math.floor(k) then
        error(fn .. ": tracks must be a list of track numbers or { first = a, last = b }, got key " .. show(k), 3)
      end
    end
  end
  return list
end

local function readGroup(g, spec, fn, partial)
  tableArg(spec, "group spec", fn, 3)
  unknownKeys(spec, GROUP_KEYS, "group spec", fn, 3)
  if spec.maxVoices ~= nil then g.maxVoices = intArg(spec.maxVoices, fn, "group maxVoices", 1, MAX_TRACKS, 4)
  elseif not partial then g.maxVoices = g.maxVoices end
  if spec.steal ~= nil then g.steal = policyArg(spec.steal, "group steal", fn, 4) end
  return g
end

--- voices.new(proj [, opts]) -> voice manager.
--- opts: maxVoices (1..32, 32), tracks (list of track numbers 0..31, or { first = a, last = b }),
--- steal ("lowest_priority"), groups ({ name = { maxVoices = n, steal = policy } }), clock (sunvox.clock,
--- for durationBeats).
function voices.new(proj, opts)
  local fn = "voices.new"
  if not isProj(proj) then error(fn .. ": first argument must be a sunvox Project, got " .. show(proj), 2) end
  if opts == nil then opts = {} end
  tableArg(opts, "opts", fn, 2)
  unknownKeys(opts, NEW_KEYS, "opts", fn, 2)
  local tracks
  if opts.tracks ~= nil then tracks = readTracks(opts.tracks, fn) end
  local maxVoices
  if opts.maxVoices ~= nil then
    maxVoices = intArg(opts.maxVoices, fn, "maxVoices", 1, MAX_TRACKS, 3)
  else
    maxVoices = tracks and #tracks or MAX_TRACKS
  end
  if tracks and maxVoices > #tracks then
    error(fn .. ": maxVoices (" .. maxVoices .. ") is more than the " .. #tracks .. " tracks given", 2)
  end
  if not tracks then
    tracks = {}
    for i = 0, maxVoices - 1 do tracks[#tracks + 1] = i end
  end
  local steal = opts.steal == nil and "lowest_priority" or policyArg(opts.steal, "steal", fn, 2)
  if opts.clock ~= nil and not isClock(opts.clock) then error(fn .. ": clock must be a sunvox.clock clock", 2) end
  local slots = {}
  for i, t in ipairs(tracks) do slots[i] = { track = t, gen = 0, voice = nil } end
  local vm = setmetatable({
    proj = proj, tracks = tracks, slots = slots, maxVoices = maxVoices, steal = steal, clock = opts.clock,
    groups = {}, groupOrder = {}, active = 0, seq = 0, gen = 0, time = 0,
    stolenCount = 0, rejectedCount = 0, playedCount = 0,
  }, Manager)
  if opts.groups ~= nil then
    tableArg(opts.groups, "groups", fn, 2)
    for _, name in ipairs((function()
      local ks = {}
      for k in pairs(opts.groups) do ks[#ks + 1] = k end
      table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
      return ks
    end)()) do
      local spec = opts.groups[name]
      if type(name) ~= "string" or name == "" then error(fn .. ": group names must be non-empty strings, got " .. show(name), 2) end
      tableArg(spec, "group spec", fn, 2)
      unknownKeys(spec, GROUP_KEYS, "group spec", fn, 2)
      local g = { name = name, active = 0 }
      if spec.maxVoices ~= nil then g.maxVoices = intArg(spec.maxVoices, fn, "group maxVoices", 1, MAX_TRACKS, 3) end
      if spec.steal ~= nil then g.steal = policyArg(spec.steal, "group steal", fn, 2) end
      vm.groups[name] = g
      vm.groupOrder[#vm.groupOrder + 1] = name
    end
  end
  return vm
end

--- vm:setGroup(name, spec) -> name. spec: maxVoices (1..32, or false to lift the cap), steal (policy for
--- voices stolen because this group's cap is full; nil = the manager's policy).
function Manager:setGroup(name, spec)
  local fn = "voices:setGroup"
  nameArg(name, "group name", fn, 2)
  if spec == nil then spec = {} end
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, GROUP_KEYS, "spec", fn, 2)
  local g = self.groups[name]
  if not g then
    g = { name = name, active = 0 }
    self.groups[name] = g
    self.groupOrder[#self.groupOrder + 1] = name
  end
  if spec.maxVoices == false then g.maxVoices = nil
  elseif spec.maxVoices ~= nil then g.maxVoices = intArg(spec.maxVoices, fn, "maxVoices", 1, MAX_TRACKS, 3) end
  if spec.steal ~= nil then
    if spec.steal == false then g.steal = nil else g.steal = policyArg(spec.steal, "steal", fn, 2) end
  end
  return name
end

--- vm:getGroup(name) -> { name, maxVoices, steal, active } or nil.
function Manager:getGroup(name)
  local g = self.groups[name]
  if not g then return nil end
  return { name = name, maxVoices = g.maxVoices, steal = g.steal, active = g.active }
end

function Manager:getProject() return self.proj end
function Manager:getMaxVoices() return self.maxVoices end

--- vm:setMaxVoices(n) -> n. Lowering it below the active count steals nothing now; new voices steal instead.
function Manager:setMaxVoices(n)
  local fn = "voices:setMaxVoices"
  intArg(n, fn, "maxVoices", 1, #self.tracks, 3)
  self.maxVoices = n
  return n
end

--- vm:getTracks() -> list of the SunVox tracks this manager owns.
function Manager:getTracks()
  local out = {}
  for i, t in ipairs(self.tracks) do out[i] = t end
  return out
end

-- ---------------------------------------------------------------------------------------------------------
-- Handles
-- ---------------------------------------------------------------------------------------------------------
-- LV30: a handle is bound to the Project note record it started. A global stop (allNotesOff, silence),
-- a close, or an accepted replacement on the same track ends that record, and the handle goes stale.
local reconcile
local function ownsNote(vm, v)
  local proj = vm.proj
  if not proj or proj:isClosed() then return false end
  local rec = v.rec
  if rec == nil then return true end
  if proj._tracks[v.track] == rec then return true end
  return proj._sounding ~= nil and proj._sounding[v.track] == rec
end

local function alive(h)
  local s = h.slot
  if not (s.gen == h.gen and s.voice == h.voice) then return false end
  return ownsNote(h.vm, h.voice)
end

function Handle:isAlive()
  reconcile(self.vm)
  return alive(self)
end
function Handle:getTrack() return self.track end

local RELEASE_RETRY_CAP = 8

-- Retire a voice whose note is already gone from the Project (global stop, close, replacement) without
-- sending a note-off, which could cut the note that took the track.
local function retireLost(vm, v)
  local s = v.slot
  if s.voice ~= v then return end
  s.voice = nil
  s.gen = s.gen + 1
  v.alive = false
  vm.active = vm.active - 1
  if v.group then
    local g = vm.groups[v.group]
    if g then g.active = g.active - 1 end
  end
  if v.onRelease then
    local ok, err = pcall(v.onRelease, v.handle)
    if not ok then vm._cbErr = vm._cbErr or err end
  end
end

function reconcile(vm)
  for _, s in ipairs(vm.slots) do
    local v = s.voice
    if v and not ownsNote(vm, v) then retireLost(vm, v) end
  end
end

-- LV28: only an accepted note-off retires a voice. On refusal the voice, its slot and its handle stay,
-- and the caller gets nil, err. Callbacks run after the slot state is settled; a throwing callback is
-- reported by the public call instead of unwinding the bookkeeping.
local function endVoice(vm, v, stolen)
  local s = v.slot
  if s.voice ~= v then return false end
  if ownsNote(vm, v) then
    local ok, err = vm.proj:noteOff(nil, nil, s.track)
    if ok == nil then
      v.releaseErr = err
      return nil, err
    end
  end
  s.voice = nil
  s.gen = s.gen + 1                     -- every handle of this voice is stale from here
  v.alive = false
  v.stolen = stolen and true or false
  v.releasePending = nil
  vm.active = vm.active - 1
  if v.group then
    local g = vm.groups[v.group]
    if g then g.active = g.active - 1 end
  end
  local cb = stolen and (v.onSteal or v.onRelease) or v.onRelease
  if cb then
    local cok, cerr = pcall(cb, v.handle)
    if not cok then vm._cbErr = vm._cbErr or cerr end
  end
  return true
end

--- h:release() -> true, or false, "stale voice" when this voice was already released or stolen.
function Handle:release()
  local vm = self.vm
  reconcile(vm)
  if not alive(self) then return false, "stale voice" end
  local ok, err = endVoice(vm, self.voice, false)
  if ok == nil then return nil, err end
  if vm._cbErr then local e = vm._cbErr; vm._cbErr = nil; error(e, 0) end
  return true
end

--- h:bend(semitones) or h:bend{ semitones = n } or h:bend{ hz = f } -> true, or false, "stale voice".
--- Semitones are counted from the note as played.
function Handle:bend(a, b)
  local fn = "voice:bend"
  reconcile(self.vm)
  if not alive(self) then return false, "stale voice" end
  local hz
  if type(a) == "table" then
    unknownKeys(a, { semitones = true, hz = true }, "opts", fn, 2)
    if (a.semitones == nil) == (a.hz == nil) then error(fn .. ": opts needs exactly one of semitones or hz", 2) end
    if a.hz ~= nil then
      if not (type(a.hz) == "number" and a.hz > 0 and a.hz < math.huge) then error(fn .. ": hz must be a number > 0", 2) end
      hz = a.hz
    else
      finiteArg(a.semitones, fn, "semitones", 3)
      hz = sunvox.noteToFreq(self.voice.note) * 2 ^ (a.semitones / 12)
    end
  else
    if b ~= nil then error(fn .. ": unexpected second argument", 2) end
    finiteArg(a, fn, "semitones", 3)
    hz = sunvox.noteToFreq(self.voice.note) * 2 ^ (a / 12)
  end
  local ok, err = self.vm.proj:bend(self.track, hz, self.voice.module)
  if not ok then return nil, err end
  self.voice.hz = hz
  return true
end

--- h:ctl(ctl, value [, opts]) -> true, or false, "stale voice", or nil, err.
--- ctl: a raw 0xCCEE number (controller number, 1-based, in the high byte), sent as a pattern-style event on
--- this voice's track. value is the event's XXYY field, 0..32768 for a normal controller.
--- SunVox applies such an event to the module, so it changes every note on that module, not only this voice.
--- A controller name is therefore refused with nil, err and nothing is sent; use proj:ctl to change the module
--- on purpose. opts is accepted for compatibility.
function Handle:ctl(ctl, value, opts)
  local fn = "voice:ctl"
  reconcile(self.vm)
  if not alive(self) then return false, "stale voice" end
  local proj, v = self.vm.proj, self.voice
  local cc
  if type(ctl) == "string" then
    -- LV31: a controller event on a track reaches the module itself, not one note. Measured on Generator,
    -- FM and Analog generator: every controller, Volume included, changes for all notes on that module.
    -- A named control is therefore refused and nothing is sent. A raw 0xCCEE number stays available.
    local ok, info = pcall(proj.ctlInfo, proj, v.module, ctl)
    if not ok then error(fn .. ": " .. tostring(info), 2) end
    return nil, ("%s: '%s' is a module controller, and a controller event on this voice's track changes it for every note on the module; use proj:ctl for a module-wide change, or pass a raw 0xCCEE number to send the event anyway"):format(fn, info.name)
  elseif type(ctl) == "number" then
    cc = intArg(ctl, fn, "ctl", 0, 0xFFFF, 3)
    finiteArg(value, fn, "value", 3)
  else
    error(fn .. ": ctl must be a controller name or a number, got " .. show(ctl), 2)
  end
  if opts ~= nil and type(opts) ~= "table" then error(fn .. ": opts must be a table or nil", 2) end
  local xxyy = math.floor(value + 0.5)
  if xxyy < 0 or xxyy > 0xFFFF then error(fn .. ": value is out of range for a controller event, got " .. show(value), 2) end
  local rc = proj:send(self.track, 0, 0, v.module, cc, xxyy)
  if rc ~= 0 then return nil, "sv_send_event (controller) failed (" .. tostring(rc) .. ")" end
  return true
end

--- h:setPriority(p) -> true, or false, "stale voice".
function Handle:setPriority(p)
  local fn = "voice:setPriority"
  reconcile(self.vm)
  if not alive(self) then return false, "stale voice" end
  finiteArg(p, fn, "priority", 3)
  self.voice.priority = p
  return true
end

--- h:getInfo() -> { track, module, note, vel, priority, group, tag, alive, stolen, age, id }.
function Handle:getInfo()
  reconcile(self.vm)
  local v = self.voice
  return { id = v.id, track = self.track, module = v.module, note = v.note, vel = v.vel, priority = v.priority,
    group = v.group, tag = v.tag, alive = alive(self), stolen = v.stolen == true, age = v.age }
end

-- ---------------------------------------------------------------------------------------------------------
-- Playing and stealing
-- ---------------------------------------------------------------------------------------------------------
local PLAY_KEYS = { module = true, note = true, vel = true, priority = true, group = true, duration = true,
  durationBeats = true, steal = true, tag = true, onSteal = true, onRelease = true }

local function older(a, b) return a.seq < b.seq end

-- Picks a victim from the candidates under a policy. Returns the voice, or nil when the policy refuses.
local function pickVictim(cands, policy, incomingPriority)
  local best
  for _, v in ipairs(cands) do
    if not best then
      best = v
    elseif policy == "quietest" then
      if v.vel < best.vel or (v.vel == best.vel and older(v, best)) then best = v end
    elseif policy == "lowest_priority" then
      if v.priority < best.priority or (v.priority == best.priority and older(v, best)) then best = v end
    else
      if older(v, best) then best = v end
    end
  end
  if best and policy == "lowest_priority" and best.priority > incomingPriority then return nil end
  return best
end

local function freeSlot(vm)
  for _, s in ipairs(vm.slots) do if not s.voice and not s.reserved then return s end end
  return nil
end

--- vm:play(spec) -> handle, or nil, "voice budget full".
--- spec: module, note, vel (0..1, 1), priority (0), group, tag, duration (seconds) or durationBeats,
--- steal (policy override for this call), onSteal(handle), onRelease(handle).
function Manager:play(spec)
  local fn = "voices:play"
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, PLAY_KEYS, "spec", fn, 2)
  if spec.module == nil then error(fn .. ": spec.module is required", 2) end
  local okm, m = pcall(self.proj.module, self.proj, spec.module)
  if not okm then error(fn .. ": " .. tostring(m), 2) end
  if spec.note == nil then error(fn .. ": spec.note is required", 2) end
  local okn, note = pcall(sunvox.noteNumber, spec.note)
  if not okn then error(fn .. ": " .. tostring(note):gsub("^.-:%d+: ", ""), 2) end
  local vel = spec.vel == nil and 1 or rangeArg(spec.vel, fn, "vel", 0, 1, 3)
  local priority = spec.priority == nil and 0 or finiteArg(spec.priority, fn, "priority", 3)
  local group = spec.group
  if group ~= nil then nameArg(group, "group", fn, 2) end
  if spec.tag ~= nil and type(spec.tag) ~= "string" then error(fn .. ": tag must be a string, got " .. show(spec.tag), 2) end
  if spec.duration ~= nil and spec.durationBeats ~= nil then error(fn .. ": give duration or durationBeats, not both", 2) end
  local duration = spec.duration
  if duration ~= nil then rangeArg(duration, fn, "duration", 0, nil, 3) end
  if spec.durationBeats ~= nil then
    rangeArg(spec.durationBeats, fn, "durationBeats", 0, nil, 3)
    if not self.clock then error(fn .. ": durationBeats needs a clock (voices.new(proj, { clock = clock }))", 2) end
    duration = spec.durationBeats * 60 / self.clock.bpm
  end
  local callPolicy = spec.steal ~= nil and policyArg(spec.steal, "steal", fn, 2) or nil
  for _, k in ipairs({ "onSteal", "onRelease" }) do
    if spec[k] ~= nil and type(spec[k]) ~= "function" then error(fn .. ": " .. k .. " must be a function", 2) end
  end

  local g
  if group then
    g = self.groups[group]
    if not g then
      g = { name = group, active = 0 }
      self.groups[group] = g
      self.groupOrder[#self.groupOrder + 1] = group
    end
  end

  reconcile(self)
  local victim, slot
  local groupFull = g and g.maxVoices and g.active >= g.maxVoices
  local globalFull = self.active >= self.maxVoices
  -- LV29: a play nested in a steal or release callback takes another free slot, and fails if none is free,
  -- instead of stealing while the outer operation still holds its slot.
  local nested = (self.opDepth or 0) > 0
  if (groupFull or globalFull) and not nested then
    local policy = callPolicy or (groupFull and g.steal) or self.steal
    if policy ~= "none" then
      local cands = {}
      for _, s in ipairs(self.slots) do
        local v = s.voice
        if v and not s.reserved and (not groupFull or v.group == group) then cands[#cands + 1] = v end
      end
      victim = pickVictim(cands, policy, priority)
    end
    if not victim then
      self.rejectedCount = self.rejectedCount + 1
      return nil, "voice budget full"
    end
    slot = victim.slot
    slot.reserved = true
    self.opDepth = (self.opDepth or 0) + 1
    local ended, eerr = endVoice(self, victim, true)
    self.opDepth = self.opDepth - 1
    if ended == nil then
      slot.reserved = nil
      return nil, eerr                               -- the victim could not be released; nothing is stolen
    end
    self.stolenCount = self.stolenCount + 1
  else
    slot = freeSlot(self)
    -- A nested play may use a free slot even when maxVoices is below the pool size; it never steals.
    if not slot or (groupFull and nested) then
      self.rejectedCount = self.rejectedCount + 1
      return nil, "voice budget full"
    end
    slot.reserved = true
  end

  local track, err = self.proj:note(m, note, vel, slot.track)
  if not track then
    slot.reserved = nil
    return nil, err
  end
  self.gen = self.gen + 1
  self.seq = self.seq + 1
  slot.gen = self.gen
  local v = { id = self.seq, seq = self.seq, slot = slot, track = slot.track, module = m, note = note, vel = vel,
    priority = priority, group = group, tag = spec.tag, age = 0, duration = duration, alive = true,
    onSteal = spec.onSteal, onRelease = spec.onRelease }
  local h = setmetatable({ vm = self, slot = slot, voice = v, gen = slot.gen, track = slot.track }, Handle)
  v.handle = h
  slot.voice = v
  slot.reserved = nil
  v.rec = self.proj._tracks[slot.track]
  self.active = self.active + 1
  self.playedCount = self.playedCount + 1
  if g then g.active = g.active + 1 end
  if self._cbErr then local e = self._cbErr; self._cbErr = nil; error(e, 0) end
  return h
end

--- vm:update(dt) -> number of voices auto-released. Advances voice ages; voices whose duration elapsed
--- are released (note-off, handle stale, onRelease).
function Manager:update(dt)
  local fn = "voices:update"
  if dt == nil then dt = 0 end
  rangeArg(dt, fn, "dt", 0, nil, 3)
  self.time = self.time + dt
  reconcile(self)
  local released = 0
  self.opDepth = (self.opDepth or 0) + 1
  for _, s in ipairs(self.slots) do
    local v = s.voice
    if v then
      v.age = v.age + dt
      local due = v.releasePending or (v.duration and v.age >= v.duration - 1e-9)
      if due and s.voice == v then
        s.reserved = true
        local ok = endVoice(self, v, false)
        if s.voice ~= v then s.reserved = nil end
        if ok == nil then
          -- LV28: refused automatic release keeps the voice and retries on later updates, bounded.
          v.releasePending = true
          v.releaseTries = (v.releaseTries or 0) + 1
          if v.releaseTries >= RELEASE_RETRY_CAP then
            s.reserved = nil
            v.releasePending = nil
            self.releaseFailures = (self.releaseFailures or 0) + 1
          end
        else
          released = released + 1
        end
      end
    end
  end
  self.opDepth = self.opDepth - 1
  if self._cbErr then local e = self._cbErr; self._cbErr = nil; error(e, 0) end
  return released
end

local function releaseWhere(vm, pred)
  reconcile(vm)
  local n = 0
  local list = {}
  for _, s in ipairs(vm.slots) do if s.voice and pred(s.voice) then list[#list + 1] = s.voice end end
  vm.opDepth = (vm.opDepth or 0) + 1
  for _, v in ipairs(list) do
    if v.slot.voice == v then
      v.slot.reserved = true
      local ok = endVoice(vm, v, false)
      if v.slot.voice ~= v then v.slot.reserved = nil end
      if ok == nil then
        v.slot.reserved = nil
        v.releasePending = true
      else
        n = n + 1
      end
    end
  end
  vm.opDepth = vm.opDepth - 1
  if vm._cbErr then local e = vm._cbErr; vm._cbErr = nil; error(e, 0) end
  return n
end

--- vm:releaseGroup(group) -> count released.
function Manager:releaseGroup(group)
  local fn = "voices:releaseGroup"
  nameArg(group, "group", fn, 2)
  local n = releaseWhere(self, function(v) return v.group == group end)
  return n
end

--- vm:releaseTag(tag) -> count released.
function Manager:releaseTag(tag)
  local fn = "voices:releaseTag"
  nameArg(tag, "tag", fn, 2)
  local n = releaseWhere(self, function(v) return v.tag == tag end)
  return n
end

--- vm:releaseAll() -> count released.
function Manager:releaseAll()
  local n = releaseWhere(self, function() return true end)
  return n
end

--- vm:getActive() -> list of getInfo() tables for the active voices, oldest first.
function Manager:getActive()
  local out = {}
  for _, s in ipairs(self.slots) do if s.voice then out[#out + 1] = s.voice.handle:getInfo() end end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end

--- vm:getTelemetry() -> { active, maxVoices, stolenCount, rejectedCount, playedCount, steal, tracks,
---   voices = { { id, track, module, note, vel, priority, group, tag, age, duration } }, groups = { ... } }
function Manager:getTelemetry()
  local list = {}
  for _, s in ipairs(self.slots) do
    local v = s.voice
    if v then
      list[#list + 1] = { id = v.id, track = v.track, module = v.module, note = v.note, vel = v.vel,
        priority = v.priority, group = v.group, tag = v.tag, age = v.age, duration = v.duration }
    end
  end
  table.sort(list, function(a, b) return a.id < b.id end)
  local groups = {}
  for _, name in ipairs(self.groupOrder) do
    local g = self.groups[name]
    groups[#groups + 1] = { name = name, active = g.active, maxVoices = g.maxVoices, steal = g.steal }
  end
  return { active = self.active, maxVoices = self.maxVoices, stolenCount = self.stolenCount,
    rejectedCount = self.rejectedCount, playedCount = self.playedCount, steal = self.steal,
    voices = list, groups = groups }
end

voices.Manager = Manager
voices.Handle = Handle
return voices

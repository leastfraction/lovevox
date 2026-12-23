--- Roaming characters, carried emitters and the carried radio for lovevox (v1.4 E4), built on sunvox/space.lua.
--- require("sunvox.roaming") from the repo root. A vendored copy loaded as require("lib.sunvox.roaming")
--- attaches to require("lib.sunvox") instead.
--
-- roaming.new(space, opts) wraps a graph or plane space. Each rm:update(dt) should run after space:update(dt).
--
-- Characters are emitters that move: to a node (graph), or to x, y or along waypoints (plane). Their presence
-- (0..1) follows how loudly the space hears them, smoothed, and can drive a macro. Motifs (a cue, a phrase
-- played through sunvox.voices, or a callback) fire on "arrive" (the character reaches the listener's room, or
-- comes within motifRadius on a plane), on "approach" (presence rises past motifThreshold), or by hand, never
-- more often than motifCooldown. The game owns the schedule; lovevox owns the audio response.
--
-- Carried emitters stay with the listener wherever it goes. The radio is a carried emitter that is tuned:
-- signal_clarity = reception * tuningMatch (0 when off), static = 1 - signal_clarity (0 when off). It can
-- drive macros, SunVox controllers and a callback, and reports the tuned station's key for adaptive music.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.roaming$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local rangeArg, intArg, finiteArg = A.rangeArg, A.intArg, A.finiteArg

local roaming = {}
local Roaming = {}
Roaming.__index = Roaming
local Radio = {}
Radio.__index = Radio

local HUGE = math.huge
local EXP = math.exp

local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end

local function isSpace(v)
  return type(v) == "table" and type(v.addEmitter) == "function" and type(v.getAcoustics) == "function"
    and type(v.getMode) == "function"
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

local function idArg(v, what, fn, level)
  if type(v) ~= "string" or v == "" then
    error(fn .. ": " .. what .. " must be a non-empty string, got " .. show(v), (level or 3) + 1)
  end
  return v
end

local function boolArg(v, what, fn, level)
  if v ~= nil and type(v) ~= "boolean" then
    error(fn .. ": " .. what .. " must be true or false, got " .. show(v), (level or 3) + 1)
  end
  return v
end

local function copyList(t)
  local c = {}
  for i, v in ipairs(t) do c[i] = v end
  return c
end

-- exponential approach factor for a time constant (seconds); 1 = snap
local function smoothK(tau, dt, first)
  if first or tau <= 0 or dt <= 0 then return 1 end
  return 1 - EXP(-dt / tau)
end

-- ---------------------------------------------------------------------------------------------------------
-- Construction
-- ---------------------------------------------------------------------------------------------------------
local NEW_KEYS = { macros = true, cues = true, voices = true, rng = true }

--- roaming.new(space [, opts]) -> roaming manager.
--- opts: macros (sunvox.macros), cues (sunvox.cues), voices (sunvox.voices), rng (sunvox.rng stream).
function roaming.new(space, opts)
  local fn = "roaming.new"
  if not isSpace(space) then error(fn .. ": first argument must be a sunvox.space space, got " .. show(space), 2) end
  if opts == nil then opts = {} end
  tableArg(opts, "opts", fn, 2)
  unknownKeys(opts, NEW_KEYS, "opts", fn, 2)
  if opts.macros ~= nil and not (type(opts.macros) == "table" and type(opts.macros.set) == "function") then
    error(fn .. ": macros must be a sunvox.macros object", 2)
  end
  if opts.cues ~= nil and not (type(opts.cues) == "table" and type(opts.cues.fire) == "function") then
    error(fn .. ": cues must be a sunvox.cues object", 2)
  end
  if opts.voices ~= nil and not (type(opts.voices) == "table" and type(opts.voices.play) == "function") then
    error(fn .. ": voices must be a sunvox.voices manager", 2)
  end
  local rm = setmetatable({
    space = space, mode = space:getMode(), proj = space.getProject and space:getProject() or nil,
    macros = opts.macros, cues = opts.cues, voices = opts.voices, rng = opts.rng,
    chars = {}, charOrder = {}, carried = {}, carriedOrder = {}, radios = {}, radioOrder = {},
    time = 0, updates = 0, emitterSeq = 0,
  }, Roaming)
  return rm
end

function Roaming:getSpace() return self.space end
function Roaming:getMode() return self.mode end

local function uniqueEmitterId(rm, base)
  local id = base
  while rm.space:hasEmitter(id) do
    rm.emitterSeq = rm.emitterSeq + 1
    id = base .. "#" .. rm.emitterSeq
  end
  return id
end

local function addSpaceEmitter(rm, base, espec, fn, level)
  local id = uniqueEmitterId(rm, base)
  local ok, err = pcall(rm.space.addEmitter, rm.space, id, espec)
  if not ok then error(fn .. ": " .. tostring(err):gsub("^.-:%d+: ", ""), level or 4) end
  return id
end

-- ---------------------------------------------------------------------------------------------------------
-- SunVox value targets (radio clarity / static)
-- ---------------------------------------------------------------------------------------------------------
local VT_KEYS = { module = true, ctl = true, min = true, max = true, scaled = true }
local function resolveValueTarget(rm, t, what, fn)
  if not rm.proj then error(fn .. ": " .. what .. " needs the space to have a project", 4) end
  tableArg(t, what, fn, 3)
  unknownKeys(t, VT_KEYS, what, fn, 3)
  if t.module == nil then error(fn .. ": " .. what .. " needs a module", 3) end
  local okm, m = pcall(rm.proj.module, rm.proj, t.module)
  if not okm then error(fn .. ": " .. what .. ": " .. tostring(m), 4) end
  local ok, info = pcall(rm.proj.ctlInfo, rm.proj, m, t.ctl or "Volume")
  if not ok then error(fn .. ": " .. what .. ": " .. tostring(info), 4) end
  if t.scaled ~= nil and t.scaled ~= "norm" and t.scaled ~= "real" then
    error(fn .. ": " .. what .. ' scaled must be "norm" or "real"', 3)
  end
  local lo = t.min ~= nil and finiteArg(t.min, fn, what .. " min", 4) or (t.scaled == "norm" and 0 or info.min)
  local hi = t.max ~= nil and finiteArg(t.max, fn, what .. " max", 4) or (t.scaled == "norm" and 1 or info.max)
  return { module = m, ctl = info.index, lo = lo, hi = hi, cmin = info.min, cmax = info.max,
    scaled = t.scaled, written = nil }
end

local WRITE_RETRY_CAP = 8

local function writeValueTarget(rm, t, x)
  local raw = t.lo + (t.hi - t.lo) * clamp(x, 0, 1)
  local v
  if t.scaled == "norm" then
    -- LV34: lo/hi are in the normalized domain; convert once, after interpolating.
    v = math.floor(t.cmin + clamp(raw, 0, 1) * (t.cmax - t.cmin) + 0.5)
  else
    v = math.floor(raw + 0.5)
  end
  v = clamp(v, math.min(t.cmin, t.cmax), math.max(t.cmin, t.cmax))
  if t.written == v and not t.dirty then return end
  local ok = rm.proj:setBase(t.module, t.ctl, v, { scaled = 0 })
  if ok == nil then
    t.dirty = true
    t.tries = (t.tries or 0) + 1
    if t.tries >= WRITE_RETRY_CAP then t.dirty = nil; t.giveUp = v end
    return
  end
  t.written, t.dirty, t.tries = v, nil, 0
end

local function macroArg(rm, v, what, fn, level)
  level = level or 3
  if v == nil then return nil end
  idArg(v, what, fn, 3)
  if not rm.macros then error(fn .. ": " .. what .. " needs macros (roaming.new(space, { macros = macros }))", level) end
  local ok = pcall(rm.macros.get, rm.macros, v)
  if not ok then error(fn .. ": " .. what .. ": no macro named " .. show(v), level) end
  return v
end

-- ---------------------------------------------------------------------------------------------------------
-- Characters
-- ---------------------------------------------------------------------------------------------------------
local CHAR_KEYS = { node = true, x = true, y = true, gain = true, priority = true, enabled = true, targets = true,
  onUpdate = true, emitter = true, emitterId = true, transit = true, speed = true, presenceSmoothing = true,
  presenceMacro = true, motif = true, motifOn = true, motifCooldown = true, motifThreshold = true,
  motifRadius = true, onMotif = true, data = true }
local EMITTER_PASS = { "node", "x", "y", "gain", "priority", "enabled", "targets", "onUpdate" }
local MOTIF_ON = { arrive = true, approach = true, both = true, none = true }

-- Motifs as note lists: { { module = , note = , vel = , at = seconds, duration = seconds, group = }, ... }
-- or { module = , notes = { "C5", "E5" }, step = seconds, duration = seconds, vel = , group = }.
local function readMotifNotes(m, fn)
  local out = {}
  if m.notes ~= nil then
    unknownKeys(m, { module = true, notes = true, step = true, duration = true, vel = true, group = true,
      priority = true }, "motif", fn, 3)
    if m.module == nil then error(fn .. ": motif needs a module", 3) end
    tableArg(m.notes, "motif notes", fn, 3)
    local step = m.step == nil and 0.15 or rangeArg(m.step, fn, "motif step", 0, nil, 4)
    for i, n in ipairs(m.notes) do
      out[i] = { module = m.module, note = n, vel = m.vel, at = (i - 1) * step, duration = m.duration,
        group = m.group, priority = m.priority }
    end
  else
    for i, n in ipairs(m) do
      tableArg(n, "motif note " .. i, fn, 3)
      unknownKeys(n, { module = true, note = true, vel = true, at = true, duration = true, group = true,
        priority = true, tag = true }, "motif note", fn, 3)
      if n.module == nil or n.note == nil then error(fn .. ": motif note " .. i .. " needs module and note", 3) end
      out[i] = { module = n.module, note = n.note, vel = n.vel, duration = n.duration, group = n.group,
        priority = n.priority, tag = n.tag, at = n.at == nil and 0 or rangeArg(n.at, fn, "motif note at", 0, nil, 4) }
    end
  end
  return out
end

local function readCharacter(rm, c, spec, fn, partial)
  local mode = rm.mode
  local pl = partial == "probe" and 1 or 0
  local espec = {}
  local anyE = false
  if spec.emitter ~= nil then
    tableArg(spec.emitter, "emitter", fn, 3 + pl)
    for k, v in pairs(spec.emitter) do espec[k] = v; anyE = true end
  end
  for _, k in ipairs(EMITTER_PASS) do
    if spec[k] ~= nil then espec[k] = spec[k]; anyE = true end
  end
  if partial == "probe" then
    -- fall through to validation only
  elseif not partial then
    -- validate everything before the space emitter is created, so a bad spec leaves nothing behind
    local probe = { id = c.id, motifOn = c.motifOn }
    for k, v in pairs(c) do probe[k] = v end
    readCharacter(rm, probe, spec, fn, "probe")
    c.emitter = addSpaceEmitter(rm, spec.emitterId or ("char:" .. c.id), espec, fn, 4 + pl)
  elseif anyE then
    local ok, err = pcall(rm.space.setEmitter, rm.space, c.emitter, espec)
    if not ok then error(fn .. ": " .. tostring(err):gsub("^.-:%d+: ", ""), 3 + pl) end
  end
  if mode == "graph" then
    if spec.x ~= nil or spec.y ~= nil then error(fn .. ": x and y are for plane spaces; use node", 3 + pl) end
  elseif spec.node ~= nil then
    error(fn .. ": node is for graph spaces; use x and y", 3 + pl)
  end
  if spec.transit ~= nil then c.transit = rangeArg(spec.transit, fn, "transit", 0, nil, 4 + pl) end
  if spec.speed ~= nil then
    c.speed = rangeArg(spec.speed, fn, "speed", 0, nil, 4 + pl)
    if c.speed <= 0 then error(fn .. ": speed must be > 0", 3 + pl) end
  end
  if spec.presenceSmoothing ~= nil then
    c.presenceSmoothing = rangeArg(spec.presenceSmoothing, fn, "presenceSmoothing", 0, nil, 4 + pl)
  elseif not partial then c.presenceSmoothing = 0.15 end
  if spec.presenceMacro ~= nil then
    c.presenceMacro = spec.presenceMacro ~= false and macroArg(rm, spec.presenceMacro, "presenceMacro", fn, 3 + pl) or nil
  end
  if spec.motif ~= nil then
    local m = spec.motif
    if m == false then c.motif = nil
    elseif type(m) == "string" then
      if not rm.cues then error(fn .. ": a motif cue name needs cues (roaming.new(space, { cues = cues }))", 3 + pl) end
      c.motif = { kind = "cue", cue = m }
    elseif type(m) == "function" then c.motif = { kind = "fn", fn = m }
    elseif type(m) == "table" then
      if not rm.voices then error(fn .. ": a motif note list needs voices (roaming.new(space, { voices = vm }))", 3 + pl) end
      c.motif = { kind = "notes", notes = readMotifNotes(m, fn) }
    else error(fn .. ": motif must be a cue name, a note list or a function, got " .. show(m), 3 + pl) end
  end
  if spec.motifOn ~= nil then
    if not MOTIF_ON[spec.motifOn] then
      error(fn .. ': motifOn must be "arrive", "approach", "both" or "none", got ' .. show(spec.motifOn), 3 + pl)
    end
    c.motifOn = spec.motifOn
  elseif not partial then c.motifOn = "arrive" end
  if spec.motifCooldown ~= nil then c.motifCooldown = rangeArg(spec.motifCooldown, fn, "motifCooldown", 0, nil, 4 + pl)
  elseif not partial then c.motifCooldown = 4.0 end
  if spec.motifThreshold ~= nil then c.motifThreshold = rangeArg(spec.motifThreshold, fn, "motifThreshold", 0, 1, 4 + pl)
  elseif not partial then c.motifThreshold = 0.5 end
  if spec.motifRadius ~= nil then c.motifRadius = rangeArg(spec.motifRadius, fn, "motifRadius", 0, nil, 4 + pl) end
  if spec.onMotif ~= nil then
    if spec.onMotif ~= false and type(spec.onMotif) ~= "function" then error(fn .. ": onMotif must be a function", 3 + pl) end
    c.onMotif = spec.onMotif or nil
  end
  if spec.data ~= nil then c.data = spec.data end
end

local function listenerNode(sp) return sp:getLocation() end

local function charNear(rm, c)
  local sp = rm.space
  local e = sp:getEmitter(c.emitter)
  if rm.mode == "graph" then
    local loc = listenerNode(sp)
    return loc ~= nil and e.node == loc and c.move == nil
  end
  if not c.motifRadius then return false end
  local l = sp:getListener()
  local dx, dy = e.x - l.x, e.y - l.y
  return dx * dx + dy * dy <= c.motifRadius * c.motifRadius
end

--- rm:addCharacter(id [, spec]) -> id.
--- spec: node (graph) or x, y (plane); gain, priority, enabled, targets, onUpdate (passed to the space
--- emitter), emitter = { ... } (extra emitter fields), emitterId; transit (graph, seconds, 0), speed
--- (plane, units/s); presenceSmoothing (0.15 s), presenceMacro; motif (cue name, note list or function),
--- motifOn ("arrive"), motifCooldown (4 s), motifThreshold (0.5), motifRadius (plane), onMotif(char, reason),
--- data.
function Roaming:addCharacter(id, spec)
  local fn = "roaming:addCharacter"
  idArg(id, "character id", fn, 2)
  if self.chars[id] then error(fn .. ": character " .. show(id) .. " already exists", 2) end
  if spec == nil then spec = {} end
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, CHAR_KEYS, "spec", fn, 2)
  if spec.emitterId ~= nil then idArg(spec.emitterId, "emitterId", fn, 3) end
  local c = { id = id, presence = 0, presenceTarget = 0, primed = false, motifCount = 0, lastMotif = -HUGE,
    pending = {}, transit = 0 }
  c.id = id
  readCharacter(self, c, spec, fn, false)
  self.chars[id] = c
  self.charOrder[#self.charOrder + 1] = id
  return id
end

--- rm:setCharacter(id, patch) -> id. Changes character settings (and its emitter) live.
function Roaming:setCharacter(id, patch)
  local fn = "roaming:setCharacter"
  local c = self.chars[id]
  if not c then error(fn .. ": no character named " .. show(id), 2) end
  tableArg(patch, "patch", fn, 2)
  unknownKeys(patch, CHAR_KEYS, "patch", fn, 2)
  readCharacter(self, c, patch, fn, true)
  return id
end

local function removeFrom(list, id)
  for i, n in ipairs(list) do if n == id then table.remove(list, i); return end end
end

--- rm:removeCharacter(id) -> true. Removes its space emitter too.
function Roaming:removeCharacter(id)
  local fn = "roaming:removeCharacter"
  idArg(id, "character id", fn, 2)
  local c = self.chars[id]
  if not c then error(fn .. ": no character named " .. show(id), 2) end
  if self.space:hasEmitter(c.emitter) then self.space:removeEmitter(c.emitter) end
  self.chars[id] = nil
  removeFrom(self.charOrder, id)
  return true
end

local function charView(rm, c)
  local e = rm.space:hasEmitter(c.emitter) and rm.space:getEmitter(c.emitter) or {}
  return { id = c.id, emitter = c.emitter, node = e.node, x = e.x, y = e.y, presence = c.presence,
    audibility = c.presenceTarget, moving = c.move ~= nil or c.path ~= nil,
    destination = c.move and (c.move.to or nil) or nil,
    near = c.wasNear == true, motifs = c.motifCount, lastMotifReason = c.lastReason,
    motifCooldown = c.motifCooldown, data = c.data, active = e.active, virtual = e.virtual }
end

--- rm:getCharacter(id) -> copy of the character's state, or nil.
function Roaming:getCharacter(id)
  local c = self.chars[id]
  if not c then return nil end
  local v = charView(self, c)
  return v
end

--- rm:listCharacters() -> ids in add order.
function Roaming:listCharacters() return copyList(self.charOrder) end

local MOVE_KEYS = { duration = true, speed = true, fade = true }

local function needChar(rm, id, fn)
  local c = rm.chars[id]
  if not c then error(fn .. ": no character named " .. show(id), 3) end
  return c
end

--- rm:moveCharacter(id, node [, opts])        graph: opts.duration seconds (default spec.transit, 0 = at once)
--- rm:moveCharacter(id, x, y [, opts])        plane: opts.speed (units/s, default spec.speed) or opts.duration
--- -> id. A new move replaces the current one (and stops a waypoint path).
function Roaming:moveCharacter(id, a, b, d)
  local fn = "roaming:moveCharacter"
  local c = needChar(self, id, fn)
  local opts
  if self.mode == "graph" then
    opts = b
    if d ~= nil then error(fn .. ": graph moves take moveCharacter(id, node [, opts])", 2) end
    idArg(a, "node", fn, 3)
    local ok, err = pcall(self.space.getNode, self.space, a)
    if not ok then error(fn .. ": " .. tostring(err):gsub("^.-:%d+: ", ""), 2) end
  else
    opts = d
    finiteArg(a, fn, "x", 3)
    finiteArg(b, fn, "y", 3)
  end
  if opts == nil then opts = {} end
  tableArg(opts, "opts", fn, 2)
  unknownKeys(opts, MOVE_KEYS, "opts", fn, 2)
  local duration = opts.duration
  if duration == nil and opts.fade ~= nil then duration = opts.fade end
  if duration ~= nil then rangeArg(duration, fn, "duration", 0, nil, 3) end
  local speed = opts.speed
  if speed ~= nil then
    rangeArg(speed, fn, "speed", 0, nil, 3)
    if speed <= 0 then error(fn .. ": speed must be > 0", 2) end
  end
  c.path = nil
  if self.mode == "graph" then
    local dur = duration or c.transit or 0
    local e = self.space:getEmitter(c.emitter)
    if dur <= 0 or e.node == a then
      self.space:setEmitterNode(c.emitter, a)
      c.move = nil
      c.arrivedNow = true
    else
      c.move = { to = a, from = e.node, t = 0, dur = dur }
    end
  else
    local e = self.space:getEmitter(c.emitter)
    local dx, dy = a - e.x, b - e.y
    local dist = math.sqrt(dx * dx + dy * dy)
    local dur = duration
    if dur == nil then
      local sp = speed or c.speed
      dur = sp and dist / sp or 0
    end
    if dur <= 0 or dist == 0 then
      self.space:setEmitterPosition(c.emitter, a, b)
      c.move = nil
      c.arrivedNow = true
    else
      c.move = { x0 = e.x, y0 = e.y, x1 = a, y1 = b, t = 0, dur = dur }
    end
  end
  return id
end

local PATH_KEYS = { speed = true, loop = true, pingpong = true }

local function readPoint(p, i, fn)
  if type(p) ~= "table" then error(fn .. ": waypoint " .. i .. " must be { x, y } or { x = , y = }", 3) end
  local x = p.x ~= nil and p.x or p[1]
  local y = p.y ~= nil and p.y or p[2]
  finiteArg(x, fn, "waypoint " .. i .. " x", 4)
  finiteArg(y, fn, "waypoint " .. i .. " y", 4)
  return { x = x, y = y }
end

--- rm:setPath(id, waypoints [, opts]) -> id. Plane: walk the waypoints in turn at opts.speed (units/s,
--- default spec.speed or 100). opts.loop repeats from the first point; opts.pingpong walks back and forth.
--- rm:setPath(id, nodes [, opts]) -> id. Graph: visit the nodes in turn, opts.speed = seconds per move
--- (default spec.transit or 1).
function Roaming:setPath(id, waypoints, opts)
  local fn = "roaming:setPath"
  local c = needChar(self, id, fn)
  tableArg(waypoints, "waypoints", fn, 2)
  if #waypoints == 0 then error(fn .. ": waypoints must not be empty", 2) end
  if opts == nil then opts = {} end
  tableArg(opts, "opts", fn, 2)
  unknownKeys(opts, PATH_KEYS, "opts", fn, 2)
  boolArg(opts.loop, "loop", fn, 3); boolArg(opts.pingpong, "pingpong", fn, 3)
  local pts = {}
  if self.mode == "graph" then
    for i, n in ipairs(waypoints) do
      idArg(n, "waypoint " .. i, fn, 3)
      local ok, err = pcall(self.space.getNode, self.space, n)
      if not ok then error(fn .. ": " .. tostring(err):gsub("^.-:%d+: ", ""), 3) end
      pts[i] = n
    end
  else
    for i, p in ipairs(waypoints) do pts[i] = readPoint(p, i, fn) end
  end
  local speed = opts.speed
  if speed ~= nil then
    rangeArg(speed, fn, "speed", 0, nil, 3)
    if speed <= 0 then error(fn .. ": speed must be > 0", 2) end
  end
  speed = speed or (self.mode == "graph" and ((c.transit and c.transit > 0) and c.transit or 1) or c.speed or 100)
  c.path = { pts = pts, ix = 1, dir = 1, speed = speed, loop = opts.loop == true, pingpong = opts.pingpong == true,
    started = false }
  c.move = nil
  return id
end

--- rm:stopCharacter(id) -> id. Stops movement and any path where the character is.
function Roaming:stopCharacter(id)
  local fn = "roaming:stopCharacter"
  local c = needChar(self, id, fn)
  c.move, c.path = nil, nil
  return id
end

-- Advances a path: starts the next leg when idle.
local function pathNext(rm, c)
  local p = c.path
  if not p then return end
  local n = #p.pts
  local target
  if not p.started then
    p.started = true
    target = p.pts[1]
  else
    local nx = p.ix + p.dir
    if nx > n or nx < 1 then
      if p.pingpong and n > 1 then
        p.dir = -p.dir
        nx = p.ix + p.dir
      elseif p.loop then
        nx = p.dir > 0 and 1 or n
      else
        c.path = nil
        return
      end
    end
    p.ix = nx
    target = p.pts[nx]
  end
  if rm.mode == "graph" then
    rm:moveCharacter(c.id, target, { duration = p.speed })
  else
    rm:moveCharacter(c.id, target.x, target.y, { speed = p.speed })
  end
  c.path = p
end

local function advanceMove(rm, c, dt)
  local mv = c.move
  if not mv then return false end
  mv.t = mv.t + dt
  local done = mv.t >= mv.dur - 1e-12
  if rm.mode == "graph" then
    if done then
      rm.space:setEmitterNode(c.emitter, mv.to)
      c.move = nil
      return true
    end
    return false
  end
  local k = done and 1 or mv.t / mv.dur
  rm.space:setEmitterPosition(c.emitter, mv.x0 + (mv.x1 - mv.x0) * k, mv.y0 + (mv.y1 - mv.y0) * k)
  if done then c.move = nil; return true end
  return false
end

local function playMotifNote(rm, n)
  rm.voices:play{ module = n.module, note = n.note, vel = n.vel, duration = n.duration, group = n.group,
    priority = n.priority, tag = n.tag }
end

local function fireMotif(rm, c, reason)
  c.motifCount = c.motifCount + 1
  c.lastMotif = rm.time
  c.lastReason = reason
  local m = c.motif
  local state = charView(rm, c)
  if m then
    if m.kind == "cue" then
      rm.cues:fire(m.cue)
    elseif m.kind == "fn" then
      m.fn(state, reason, rm)
    else
      for _, n in ipairs(m.notes) do
        if n.at <= 0 then playMotifNote(rm, n)
        else c.pending[#c.pending + 1] = { t = n.at, n = n } end
      end
    end
  end
  if c.onMotif then c.onMotif(state, reason) end
end

-- Tries to fire; returns true when it fired (cooldown respected unless forced).
local function tryMotif(rm, c, reason, force)
  if not force and rm.time - c.lastMotif < c.motifCooldown then return false end
  fireMotif(rm, c, reason)
  return true
end

--- rm:triggerMotif(id [, reason [, opts]]) -> true, or false when the cooldown blocks it.
--- reason defaults to "manual". opts.force = true ignores the cooldown.
function Roaming:triggerMotif(id, reason, opts)
  local fn = "roaming:triggerMotif"
  local c = needChar(self, id, fn)
  if reason ~= nil and type(reason) ~= "string" then error(fn .. ": reason must be a string or nil", 2) end
  if opts ~= nil then
    tableArg(opts, "opts", fn, 2)
    unknownKeys(opts, { force = true }, "opts", fn, 2)
    boolArg(opts.force, "force", fn, 3)
  end
  local r = tryMotif(self, c, reason or "manual", opts and opts.force == true)
  return r
end

-- ---------------------------------------------------------------------------------------------------------
-- Carried emitters and radios
-- ---------------------------------------------------------------------------------------------------------
local CARRIED_KEYS = { gain = true, priority = true, enabled = true, targets = true, onUpdate = true,
  emitter = true, emitterId = true, data = true }

local function markCarried(sp, id)
  local e = sp.emitters and sp.emitters[id]
  if e then e.carried = true end
end

local function syncCarried(rm, it)
  local sp = rm.space
  if not sp:hasEmitter(it.emitter) then return end
  markCarried(sp, it.emitter)
  if rm.mode == "graph" then
    local loc = sp:getLocation()
    if loc ~= nil then
      local e = sp:getEmitter(it.emitter)
      if e.node ~= loc then sp:setEmitterNode(it.emitter, loc) end
    end
  else
    local l = sp:getListener()
    local e = sp:getEmitter(it.emitter)
    if e.x ~= l.x or e.y ~= l.y then sp:setEmitterPosition(it.emitter, l.x, l.y) end
  end
end

local function addCarriedEmitter(rm, base, spec, fn)
  local espec = {}
  if spec.emitter ~= nil then
    tableArg(spec.emitter, "emitter", fn, 3)
    for k, v in pairs(spec.emitter) do espec[k] = v end
  end
  for _, k in ipairs({ "gain", "priority", "enabled", "targets", "onUpdate" }) do
    if spec[k] ~= nil then espec[k] = spec[k] end
  end
  if espec.priority == nil then espec.priority = 10 end       -- carried sounds should not be virtualised lightly
  local sp = rm.space
  if rm.mode == "graph" then
    espec.node = sp:getLocation()
  else
    local l = sp:getListener()
    espec.x, espec.y = l.x, l.y
  end
  local id = addSpaceEmitter(rm, base, espec, fn, 3)
  markCarried(sp, id)
  return id
end

--- rm:addCarried(id [, spec]) -> id. spec: gain, priority (10), enabled, targets, onUpdate(state, id),
--- emitter = { ... }, emitterId, data.
function Roaming:addCarried(id, spec)
  local fn = "roaming:addCarried"
  idArg(id, "carried id", fn, 2)
  if self.carried[id] then error(fn .. ": carried emitter " .. show(id) .. " already exists", 2) end
  if spec == nil then spec = {} end
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, CARRIED_KEYS, "spec", fn, 2)
  local it = { id = id, data = spec.data }
  it.emitter = addCarriedEmitter(self, spec.emitterId or ("carried:" .. id), spec, fn)
  self.carried[id] = it
  self.carriedOrder[#self.carriedOrder + 1] = id
  return id
end

local function carriedView(rm, it)
  local e = rm.space:hasEmitter(it.emitter) and rm.space:getEmitter(it.emitter) or {}
  return { id = it.id, emitter = it.emitter, node = e.node, x = e.x, y = e.y, gain = e.gain, enabled = e.enabled,
    audibility = e.audibility, active = e.active, virtual = e.virtual, data = it.data }
end

--- rm:getCarried(id) -> copy of the carried emitter's state, or nil.
function Roaming:getCarried(id)
  local it = self.carried[id]
  if not it then return nil end
  local v = carriedView(self, it)
  return v
end

--- rm:listCarried() -> ids in add order.
function Roaming:listCarried() return copyList(self.carriedOrder) end

--- rm:setCarried(id, patch) -> id. gain, priority, enabled, targets, onUpdate.
function Roaming:setCarried(id, patch)
  local fn = "roaming:setCarried"
  local it = self.carried[id] or self.radios[id]
  if not it then error(fn .. ": no carried emitter named " .. show(id), 2) end
  tableArg(patch, "patch", fn, 2)
  local p = {}
  for _, k in ipairs({ "gain", "priority", "enabled", "targets", "onUpdate" }) do p[k] = patch[k] end
  self.space:setEmitter(it.emitter, p)
  return id
end

--- rm:removeCarried(id) -> true. Works for radios too.
function Roaming:removeCarried(id)
  local fn = "roaming:removeCarried"
  idArg(id, "carried id", fn, 2)
  local it = self.carried[id]
  if it then
    if self.space:hasEmitter(it.emitter) then self.space:removeEmitter(it.emitter) end
    self.carried[id] = nil
    removeFrom(self.carriedOrder, id)
    return true
  end
  if self.radios[id] then
    local r = self.radios[id]
    if self.space:hasEmitter(r.emitter) then self.space:removeEmitter(r.emitter) end
    self.radios[id] = nil
    removeFrom(self.radioOrder, id)
    return true
  end
  error(fn .. ": no carried emitter named " .. show(id), 2)
end

-- Radio ---------------------------------------------------------------------------------------------------
local RADIO_KEYS = { stations = true, freq = true, station = true, on = true, bandwidth = true, smoothing = true,
  keyThreshold = true, clarityMacro = true, staticMacro = true, clarityTarget = true, staticTarget = true,
  onUpdate = true, gain = true, priority = true, enabled = true, targets = true, emitter = true,
  emitterId = true, data = true }
local STATION_KEYS = { id = true, name = true, freq = true, key = true, bandwidth = true, cue = true,
  targets = true, onUpdate = true, data = true }

local function readStations(list, defaultBw, fn)
  tableArg(list, "stations", fn, 3)
  if #list == 0 then error(fn .. ": stations must not be empty", 3) end
  local out, seen = {}, {}
  for i, s in ipairs(list) do
    tableArg(s, "station " .. i, fn, 3)
    unknownKeys(s, STATION_KEYS, "station " .. i, fn, 3)
    local id = s.id ~= nil and s.id or s.name
    if id == nil then id = "station" .. i end
    idArg(id, "station id", fn, 3)
    if seen[id] then error(fn .. ": station " .. show(id) .. " is listed twice", 3) end
    seen[id] = true
    if s.freq == nil then error(fn .. ": station " .. show(id) .. " needs a freq", 3) end
    local bw = s.bandwidth == nil and defaultBw or rangeArg(s.bandwidth, fn, "station bandwidth", 0, nil, 4)
    if bw <= 0 then error(fn .. ": station bandwidth must be > 0", 3) end
    if s.key ~= nil and type(s.key) ~= "string" then error(fn .. ": station key must be a string", 3) end
    if s.cue ~= nil then idArg(s.cue, "station cue", fn, 3) end
    if s.onUpdate ~= nil and type(s.onUpdate) ~= "function" then error(fn .. ": station onUpdate must be a function", 3) end
    out[i] = { id = id, freq = finiteArg(s.freq, fn, "station freq", 4), key = s.key, bandwidth = bw, cue = s.cue,
      targets = s.targets, onUpdate = s.onUpdate, data = s.data }
  end
  return out
end

local function stationById(r, id)
  for _, s in ipairs(r.stations) do if s.id == id then return s end end
  return nil
end

--- rm:addRadio(id, spec) -> radio.
--- spec: stations = { { id, freq, key, bandwidth, cue, data }, ... }, freq (tuned frequency, default the first
--- station), station (tune to this station id), on (true), bandwidth (0.6), smoothing (0.08 s),
--- keyThreshold (0.5), clarityMacro, staticMacro, clarityTarget, staticTarget ({ module, ctl, min, max }),
--- onUpdate(state, radio), and carried-emitter fields gain, priority, enabled, targets.
function Roaming:addRadio(id, spec)
  local fn = "roaming:addRadio"
  idArg(id, "radio id", fn, 2)
  if self.radios[id] or self.carried[id] then error(fn .. ": carried emitter " .. show(id) .. " already exists", 2) end
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, RADIO_KEYS, "spec", fn, 2)
  local bw = spec.bandwidth == nil and 0.6 or rangeArg(spec.bandwidth, fn, "bandwidth", 0, nil, 3)
  if bw <= 0 then error(fn .. ": bandwidth must be > 0", 2) end
  local r = setmetatable({ id = id, rm = self, bandwidth = bw, on = spec.on ~= false,
    smoothing = spec.smoothing == nil and 0.08 or rangeArg(spec.smoothing, fn, "smoothing", 0, nil, 3),
    keyThreshold = spec.keyThreshold == nil and 0.5 or rangeArg(spec.keyThreshold, fn, "keyThreshold", 0, 1, 3),
    clarity = 0, static = 0, reception = 0, tuningMatch = 0, primed = false, data = spec.data,
    lockId = nil, lockClarity = 0,
  }, Radio)
  r.stations = readStations(spec.stations, bw, fn)
  if spec.station ~= nil then
    local s = stationById(r, spec.station)
    if not s then error(fn .. ": no station named " .. show(spec.station), 2) end
    r.freq = s.freq
  elseif spec.freq ~= nil then r.freq = finiteArg(spec.freq, fn, "freq", 3)
  else r.freq = r.stations[1].freq end
  boolArg(spec.on, "on", fn, 3)
  r.clarityMacro = macroArg(self, spec.clarityMacro, "clarityMacro", fn, 3)
  r.staticMacro = macroArg(self, spec.staticMacro, "staticMacro", fn, 3)
  if spec.clarityTarget ~= nil then r.clarityTarget = resolveValueTarget(self, spec.clarityTarget, "clarityTarget", fn) end
  if spec.staticTarget ~= nil then r.staticTarget = resolveValueTarget(self, spec.staticTarget, "staticTarget", fn) end
  if spec.onUpdate ~= nil then
    if type(spec.onUpdate) ~= "function" then error(fn .. ": onUpdate must be a function", 2) end
    r.onUpdate = spec.onUpdate
  end
  r.emitter = addCarriedEmitter(self, spec.emitterId or ("radio:" .. id), spec, fn)
  self.radios[id] = r
  self.radioOrder[#self.radioOrder + 1] = id
  return r
end

--- rm:getRadio(id) -> radio, or nil.
function Roaming:getRadio(id) return self.radios[id] end

--- rm:listRadios() -> ids in add order.
function Roaming:listRadios() return copyList(self.radioOrder) end

--- radio:setFreq(freq) -> freq.
function Radio:setFreq(f)
  local fn = "radio:setFreq"
  finiteArg(f, fn, "freq", 3)
  self.freq = f
  return f
end

--- radio:getFreq() -> freq.
function Radio:getFreq() return self.freq end

--- radio:nudge(delta) -> freq. Moves the dial by delta.
function Radio:nudge(d)
  local fn = "radio:nudge"
  finiteArg(d, fn, "delta", 3)
  self.freq = self.freq + d
  return self.freq
end

--- radio:tune(stationId) -> freq. Sets the dial exactly on that station.
function Radio:tune(id)
  local fn = "radio:tune"
  idArg(id, "station id", fn, 2)
  local s = stationById(self, id)
  if not s then error(fn .. ": no station named " .. show(id), 2) end
  self.freq = s.freq
  return s.freq
end

--- radio:getStations() -> list of { id, freq, key, bandwidth, data }.
function Radio:getStations()
  local out = {}
  for i, s in ipairs(self.stations) do
    out[i] = { id = s.id, freq = s.freq, key = s.key, bandwidth = s.bandwidth, data = s.data }
  end
  return out
end

--- radio:setPower(on) -> on.
function Radio:setPower(on)
  local fn = "radio:setPower"
  if type(on) ~= "boolean" then error(fn .. ": on must be true or false, got " .. show(on), 2) end
  self.on = on
  return on
end

--- radio:togglePower() -> on.
function Radio:togglePower() self.on = not self.on; return self.on end

function Radio:isOn() return self.on end

local function nearestStation(r)
  local best, bd
  for _, s in ipairs(r.stations) do
    local d = math.abs(r.freq - s.freq)
    if not bd or d < bd - 1e-12 then best, bd = s, d end
  end
  return best, bd or HUGE
end

-- tuningMatch: 1 at the station's frequency, a cosine fall to 0 at bandwidth.
local function tuningMatch(s, d)
  if not s or d >= s.bandwidth then return 0 end
  return 0.5 + 0.5 * math.cos(math.pi * d / s.bandwidth)
end

local function radioState(r)
  local s = r.matched
  -- LV32: the key belongs to the station that is actually in band, and only once that station's own
  -- lock clarity (reset when the in-band station changes) is above the threshold. The smoothed
  -- signal_clarity can still carry the previous station's level for a moment.
  local band = r.on and s ~= nil and r.tuningMatch > 0
  local locked = band and r.lockId == s.id and (r.lockClarity or 0) > r.keyThreshold
  return { on = r.on, freq = r.freq, station = band and s.id or nil,
    nearest = s and s.id or nil, key = locked and s.key or nil, reception = r.reception,
    keyClarity = r.lockClarity or 0,
    tuningMatch = r.tuningMatch, signal_clarity = r.clarity, static = r.static,
    target_clarity = r.targetClarity or 0 }
end

--- radio:getState() -> { on, freq, station, nearest, key, reception, tuningMatch, signal_clarity, static,
--- target_clarity }. station is the nearest station while it is within bandwidth; key is that station's key
--- only while signal_clarity > keyThreshold (and the radio is on).
function Radio:getState()
  local st = radioState(self)
  return st
end

local function updateRadio(rm, r, dt, first)
  syncCarried(rm, r)
  local a = rm.space:getAcoustics()
  local reception = clamp(a.reception or 1, 0, 1)
  local s, d = nearestStation(r)
  local tm = tuningMatch(s, d)
  r.reception, r.tuningMatch, r.matched = reception, tm, s
  local tc = r.on and reception * tm or 0
  r.targetClarity = tc
  local k = smoothK(r.smoothing, dt, first or not r.primed)
  r.clarity = r.clarity + (tc - r.clarity) * k
  if math.abs(tc - r.clarity) < 1e-6 then r.clarity = tc end
  local bandId = (r.on and s and tm > 0) and s.id or nil
  if bandId ~= r.lockId then
    r.lockId = bandId
    r.lockClarity = 0
  end
  if bandId ~= nil then
    r.lockClarity = (r.lockClarity or 0) + (tc - (r.lockClarity or 0)) * k
    if math.abs(tc - r.lockClarity) < 1e-6 then r.lockClarity = tc end
  else
    r.lockClarity = 0
  end
  r.primed = true
  r.static = r.on and (1 - r.clarity) or 0
  if rm.macros then
    if r.clarityMacro then rm.macros:set(r.clarityMacro, r.clarity) end
    if r.staticMacro then rm.macros:set(r.staticMacro, r.static) end
  end
  if r.clarityTarget then writeValueTarget(rm, r.clarityTarget, r.clarity) end
  if r.staticTarget then writeValueTarget(rm, r.staticTarget, r.static) end
  if r.onUpdate then r.onUpdate(radioState(r), r) end
end

-- ---------------------------------------------------------------------------------------------------------
-- Update and telemetry
-- ---------------------------------------------------------------------------------------------------------
local function updateCharacter(rm, c, dt, first)
  local sp = rm.space
  if not sp:hasEmitter(c.emitter) then return end
  local arrived = c.arrivedNow == true
  c.arrivedNow = nil
  if c.path and not c.move then pathNext(rm, c) end
  if c.move then
    if advanceMove(rm, c, dt) then arrived = true end
  end
  if c.path and not c.move and arrived then
    -- leg finished: the next leg starts on the following update
  end

  local e = sp:getEmitter(c.emitter)
  local target = clamp(e.audibility or 0, 0, 1)
  c.presenceTarget = target
  local k = smoothK(c.presenceSmoothing, dt, first or not c.primed)
  local prev = c.presence
  c.presence = prev + (target - prev) * k
  if math.abs(target - c.presence) < 1e-6 then c.presence = target end
  if rm.macros and c.presenceMacro then rm.macros:set(c.presenceMacro, c.presence) end

  -- motif notes scheduled later in a phrase
  if #c.pending > 0 then
    local keep = {}
    for _, p in ipairs(c.pending) do
      p.t = p.t - dt
      if p.t <= 1e-9 then playMotifNote(rm, p.n) else keep[#keep + 1] = p end
    end
    c.pending = keep
  end

  local near = charNear(rm, c)
  local on = c.motifOn
  if c.primed then
    if (on == "arrive" or on == "both") and near and not c.wasNear then
      tryMotif(rm, c, "arrive")
    end
    if (on == "approach" or on == "both") and prev < c.motifThreshold and c.presence >= c.motifThreshold then
      tryMotif(rm, c, "approach")
    end
  end
  c.wasNear = near
  c.primed = true
end

--- rm:update(dt) -> rm. Moves characters, syncs carried emitters and radios to the listener, updates
--- presence and signal clarity, drives macros and targets, fires motifs. Call after space:update(dt).
function Roaming:update(dt)
  local fn = "roaming:update"
  if dt == nil then dt = 0 end
  rangeArg(dt, fn, "dt", 0, nil, 3)
  self.time = self.time + dt
  self.updates = self.updates + 1
  local first = self.updates == 1
  for _, id in ipairs(self.charOrder) do updateCharacter(self, self.chars[id], dt, first) end
  for _, id in ipairs(self.carriedOrder) do syncCarried(self, self.carried[id]) end
  for _, id in ipairs(self.radioOrder) do updateRadio(self, self.radios[id], dt, first) end
  return self
end

--- rm:getTime() -> seconds elapsed through update.
function Roaming:getTime() return self.time end

--- rm:getTelemetry() -> { mode, characters = {...}, carried = {...}, radios = {...} } plain data.
function Roaming:getTelemetry()
  local chars, carried, radios = {}, {}, {}
  for i, id in ipairs(self.charOrder) do
    local v = charView(self, self.chars[id])
    v.data = nil
    chars[i] = v
  end
  for i, id in ipairs(self.carriedOrder) do
    local v = carriedView(self, self.carried[id])
    v.data = nil
    carried[i] = v
  end
  for i, id in ipairs(self.radioOrder) do
    local r = self.radios[id]
    local st = radioState(r)
    st.id = id
    st.emitter = r.emitter
    radios[i] = st
  end
  return { mode = self.mode, time = self.time, characters = chars, carried = carried, radios = radios }
end

roaming.Roaming = Roaming
roaming.Radio = Radio
return roaming

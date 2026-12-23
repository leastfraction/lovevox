--- Space model, zones and emitters for lovevox (v1.4 E2 + E3): graph spaces (locations, exits, muffled
--- bleed, edge crossfades, dream rewiring) and plane spaces (2D listener and emitters, distance rolloff,
--- stereo pan, zones), Aseprite slice placement, seeded scatter, and virtual emitters under a voice budget.
--- require("sunvox.space") from the repo root. A vendored copy loaded as require("lib.sunvox.space")
--- attaches to require("lib.sunvox") instead.
--
-- A space is either "graph" (named locations joined by exits) or "plane" (world coordinates). Emitters are
-- sounds placed in it: at a node (graph) or at x, y (plane). sp:update(dt) works out how each emitter is
-- heard from the listener (audibility, pan, muffle), ranks the audible ones by priority, audibility and id,
-- keeps the top "budget" active and virtualises the rest. It then drives each emitter's SunVox targets
-- (gain, pan, muffle controllers) and calls its callbacks.
--
-- Graph hearing: an emitter in the listener's node is heard fully. Elsewhere it is heard through the exits,
-- following the strongest path (product of edge bleeds) of at most maxHops exits; each exit muffles it more.
-- While moveTo crossfades, everything is blended between what is heard from the old node and the new one.
--
-- Plane hearing: distance rolloff (linear, inverse or exp) between refDist and maxDist, stereo pan from the
-- sideways offset relative to the listener's facing, and muffle that grows with distance.
--
-- Acoustics: reverb, damping and reception (0..1) and an optional key (string), per node or zone.
-- getAcoustics() blends them for the listener; E4/E5 can follow reception and key from there.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.space$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local rangeArg, intArg, finiteArg = A.rangeArg, A.intArg, A.finiteArg

local space = {}
local Space = {}
Space.__index = Space

local HUGE = math.huge
local EXP, COS, SIN, SQRT, LOG, PI = math.exp, math.cos, math.sin, math.sqrt, math.log, math.pi

local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end
local function lerp(a, b, t) return a + (b - a) * t end

local function isProj(v)
  return type(v) == "table" and type(v.ctlInfo) == "function" and type(v.setBase) == "function"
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

local function fnArg(v, what, fn, level)
  if v ~= nil and type(v) ~= "function" then
    error(fn .. ": " .. what .. " must be a function or nil, got " .. show(v), (level or 3) + 1)
  end
  return v
end

local function keyArg(v, what, fn, level)
  if v ~= nil and v ~= false and type(v) ~= "string" then
    error(fn .. ": " .. what .. " must be a string, false or nil, got " .. show(v), (level or 3) + 1)
  end
  return v
end

local function copyTable(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = v end
  return c
end

local function sortedKeys(t)
  local ks = {}
  for k in pairs(t) do ks[#ks + 1] = k end
  table.sort(ks)
  return ks
end

-- ---------------------------------------------------------------------------------------------------------
-- Acoustics shared by nodes and zones
-- ---------------------------------------------------------------------------------------------------------
local ACOUSTIC_DEFAULTS = { reverb = 0, damping = 0, reception = 1 }

local function readAcoustics(dst, spec, fn, what, partial)
  if spec.reverb ~= nil then dst.reverb = rangeArg(spec.reverb, fn, what .. " reverb", 0, 1, 4)
  elseif not partial then dst.reverb = ACOUSTIC_DEFAULTS.reverb end
  if spec.damping ~= nil then dst.damping = rangeArg(spec.damping, fn, what .. " damping", 0, 1, 4)
  elseif not partial then dst.damping = ACOUSTIC_DEFAULTS.damping end
  if spec.reception ~= nil then dst.reception = rangeArg(spec.reception, fn, what .. " reception", 0, 1, 4)
  elseif not partial then dst.reception = ACOUSTIC_DEFAULTS.reception end
  if spec.key ~= nil then
    keyArg(spec.key, what .. " key", fn, 3)
    dst.key = spec.key ~= false and spec.key or nil
  end
  if spec.tags ~= nil then dst.tags = copyTable(tableArg(spec.tags, what .. " tags", fn, 4)) end
  if spec.data ~= nil then dst.data = spec.data end
  return dst
end

-- ---------------------------------------------------------------------------------------------------------
-- Constructor
-- ---------------------------------------------------------------------------------------------------------
local NEW_KEYS = { mode = true, budget = true, maxHops = true, smoothing = true, threshold = true,
  defaultFade = true, listener = true, acoustics = true,
  refDist = true, maxDist = true, rolloff = true, panWidth = true, muffleMax = true }
local ROLLOFFS = { linear = true, inverse = true, exp = true }

local function budgetArg(v, fn, level)
  if v == false or v == HUGE then return HUGE end
  intArg(v, fn, "budget", 1, nil, (level or 3) + 1)
  return v
end

--- space.new([proj] [, opts]) -> space.
--- proj is optional: needed only when emitters bind SunVox module targets.
--- opts: mode ("graph" default, or "plane"), budget (8; false or math.huge = unlimited), maxHops (1),
--- smoothing (0.08 s), threshold (1e-4 audibility below which an emitter is not ranked), defaultFade (0.6 s),
--- location (graph: starting node), listener (plane: { x = 0, y = 0, facing = 0 }),
--- acoustics (plane outside every zone: { reverb = 0, damping = 0, reception = 1, key }),
--- plane defaults refDist (80), maxDist (600), rolloff ("linear"), panWidth (400), muffleMax (0.5).
function space.new(projOrOpts, opts)
  local fn = "space.new"
  local proj
  if isProj(projOrOpts) then
    proj = projOrOpts
  elseif projOrOpts ~= nil then
    if opts ~= nil then error(fn .. ": first argument must be a sunvox Project, an opts table or nil", 2) end
    opts = projOrOpts
  end
  if opts == nil then opts = {} end
  if type(opts) ~= "table" then error(fn .. ": opts must be a table or nil, got " .. show(opts), 2) end
  unknownKeys(opts, NEW_KEYS, "opts", fn, 2)
  local mode = opts.mode == nil and "graph" or opts.mode
  if mode ~= "graph" and mode ~= "plane" then
    error(fn .. ": mode must be \"graph\" or \"plane\", got " .. show(mode), 2)
  end
  local sp = setmetatable({
    proj = proj, mode = mode,
    budget = opts.budget == nil and 8 or budgetArg(opts.budget, fn, 3),
    maxHops = opts.maxHops == nil and 1 or intArg(opts.maxHops, fn, "maxHops", 0, nil, 3),
    smoothing = opts.smoothing == nil and 0.08 or rangeArg(opts.smoothing, fn, "smoothing", 0, nil, 3),
    threshold = opts.threshold == nil and 1e-4 or rangeArg(opts.threshold, fn, "threshold", 0, nil, 3),
    defaultFade = opts.defaultFade == nil and 0.6 or rangeArg(opts.defaultFade, fn, "defaultFade", 0, nil, 3),
    nodes = {}, nodeOrder = {}, edges = {},
    zones = {}, zoneOrder = {},
    emitters = {}, emitterOrder = {},
    location = nil, trans = nil,
    listener = { x = 0, y = 0, facing = 0 },
    plane = {},
    base = { reverb = 0, damping = 0, reception = 1 },
    acoustics = { reverb = 0, damping = 0, reception = 1 },
    time = 0, updates = 0, activeCount = 0, virtualCount = 0,
    }, Space)
  local pl = sp.plane
  pl.refDist = opts.refDist == nil and 80 or rangeArg(opts.refDist, fn, "refDist", 0, nil, 3)
  pl.maxDist = opts.maxDist == nil and 600 or rangeArg(opts.maxDist, fn, "maxDist", 0, nil, 3)
  if pl.maxDist <= pl.refDist then error(fn .. ": maxDist must be greater than refDist", 2) end
  pl.rolloff = opts.rolloff == nil and "linear" or opts.rolloff
  if not ROLLOFFS[pl.rolloff] then error(fn .. ": rolloff must be \"linear\", \"inverse\" or \"exp\", got " .. show(pl.rolloff), 2) end
  pl.panWidth = opts.panWidth == nil and 400 or rangeArg(opts.panWidth, fn, "panWidth", 0, nil, 3)
  if pl.panWidth <= 0 then error(fn .. ": panWidth must be > 0", 2) end
  pl.muffleMax = opts.muffleMax == nil and 0.5 or rangeArg(opts.muffleMax, fn, "muffleMax", 0, 1, 3)
  if opts.acoustics ~= nil then
    local a = tableArg(opts.acoustics, "acoustics", fn, 2)
    unknownKeys(a, { reverb = true, damping = true, reception = true, key = true }, "acoustics", fn, 2)
    readAcoustics(sp.base, a, fn, "acoustics", false)
  end
  if opts.listener ~= nil then
    if mode ~= "plane" then error(fn .. ": listener is only for plane spaces", 2) end
    local l = tableArg(opts.listener, "listener", fn, 2)
    unknownKeys(l, { x = true, y = true, facing = true }, "listener", fn, 2)
    sp.listener.x = l.x == nil and 0 or finiteArg(l.x, fn, "listener x", 3)
    sp.listener.y = l.y == nil and 0 or finiteArg(l.y, fn, "listener y", 3)
    sp.listener.facing = l.facing == nil and 0 or finiteArg(l.facing, fn, "listener facing", 3)
  end
  return sp
end

function Space:getMode() return self.mode end
function Space:getProject() return self.proj end

local function needMode(sp, mode, fn)
  if sp.mode ~= mode then error(fn .. ": only available in " .. mode .. " mode (this space is " .. sp.mode .. ")", 3) end
end

-- ---------------------------------------------------------------------------------------------------------
-- Graph: nodes and edges
-- ---------------------------------------------------------------------------------------------------------
local NODE_KEYS = { reverb = true, damping = true, reception = true, key = true, tags = true, data = true }

local function nodeOf(sp, id, fn, level)
  level = level or 3
  idArg(id, "node id", fn, level)
  local n = sp.nodes[id]
  if not n then error(fn .. ": no node named " .. show(id), level) end
  return n
end

--- sp:addNode(id, spec) -> id. spec: reverb (0), damping (0), reception (1), key, tags, data.
function Space:addNode(id, spec)
  local fn = "space:addNode"
  needMode(self, "graph", fn)
  idArg(id, "node id", fn, 2)
  if self.nodes[id] then error(fn .. ": node " .. show(id) .. " already exists", 2) end
  if spec == nil then spec = {} end
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, NODE_KEYS, "spec", fn, 2)
  local n = { id = id }
  readAcoustics(n, spec, fn, "node", false)
  self.nodes[id] = n
  self.nodeOrder[#self.nodeOrder + 1] = id
  self.edges[id] = {}
  if not self.location then self.location = id end
  return id
end

--- sp:setNode(id, patch) -> id. Changes a node's acoustics live (dream rewiring); only given fields change.
function Space:setNode(id, patch)
  local fn = "space:setNode"
  needMode(self, "graph", fn)
  local n = nodeOf(self, id, fn)
  tableArg(patch, "patch", fn, 2)
  unknownKeys(patch, NODE_KEYS, "patch", fn, 2)
  readAcoustics(n, patch, fn, "node", true)
  return id
end

local function copyNode(n)
  return { id = n.id, reverb = n.reverb, damping = n.damping, reception = n.reception, key = n.key,
    tags = copyTable(n.tags), data = n.data }
end

--- sp:getNode(id) -> copy of { id, reverb, damping, reception, key, tags, data }.
function Space:getNode(id)
  local fn = "space:getNode"
  needMode(self, "graph", fn)
  local c = copyNode(nodeOf(self, id, fn))
  return c
end

--- sp:listNodes() -> node ids in add order.
function Space:listNodes()
  local out = {}
  for i, id in ipairs(self.nodeOrder) do out[i] = id end
  return out
end

local EDGE_KEYS = { bleed = true, muffle = true, cutoffHz = true, fade = true, pan = true, bidirectional = true,
  reversePan = true }

-- Validates an edge spec into e (partial keeps missing fields).
local function readEdge(e, spec, fn, partial)
  if spec.bleed ~= nil then e.bleed = rangeArg(spec.bleed, fn, "edge bleed", 0, 1, 4)
  elseif not partial then e.bleed = 0.35 end
  if spec.muffle ~= nil then e.muffle = rangeArg(spec.muffle, fn, "edge muffle", 0, 1, 4)
  elseif spec.cutoffHz ~= nil then
    local hz = rangeArg(spec.cutoffHz, fn, "edge cutoffHz", 1, nil, 4)
    e.muffle = clamp(LOG(12000 / hz) / LOG(12000 / 500), 0, 1)
    e.cutoffHz = hz
  elseif not partial then e.muffle = 0.6 end
  if spec.muffle ~= nil then e.cutoffHz = nil end
  if spec.fade ~= nil then e.fade = rangeArg(spec.fade, fn, "edge fade", 0, nil, 4)
  elseif not partial then e.fade = nil end
  if spec.pan ~= nil then e.pan = rangeArg(spec.pan, fn, "edge pan", -1, 1, 4)
  elseif not partial then e.pan = 0 end
  return e
end

--- sp:addEdge(from, to, spec) -> edge. spec: bleed (0.35), muffle (0.6, 0 = open, 1 = heavily muffled; or
--- cutoffHz, mapped logarithmically from 12000 Hz = open to 500 Hz = muffled), fade (crossfade seconds for
--- moveTo along this edge; the space's defaultFade when unset), pan (-1..1, stereo side of the exit, 0),
--- bidirectional (true: also adds to -> from, with pan inverted unless reversePan is given).
--- An existing edge is replaced.
function Space:addEdge(from, to, spec)
  local fn = "space:addEdge"
  needMode(self, "graph", fn)
  nodeOf(self, from, fn); nodeOf(self, to, fn)
  if from == to then error(fn .. ": an edge needs two different nodes", 2) end
  if spec == nil then spec = {} end
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, EDGE_KEYS, "spec", fn, 2)
  local bidir = spec.bidirectional ~= false
  boolArg(spec.bidirectional, "bidirectional", fn, 2)
  if spec.reversePan ~= nil then rangeArg(spec.reversePan, fn, "edge reversePan", -1, 1, 2) end
  -- LV37: validate the whole spec on a scratch edge before touching the live graph.
  readEdge({}, spec, fn, false)
  local e = self.edges[from][to]
  if e then readEdge(e, spec, fn, false) else
    e = { from = from, to = to }
    readEdge(e, spec, fn, false)
    self.edges[from][to] = e
  end
  e.bidirectional = bidir
  if bidir then
    local r = self.edges[to][from]
    local rpan
    if spec.reversePan ~= nil then rpan = rangeArg(spec.reversePan, fn, "edge reversePan", -1, 1, 2)
    else rpan = -(e.pan or 0) end
    if r then
      r.bleed, r.muffle, r.fade, r.cutoffHz = e.bleed, e.muffle, e.fade, e.cutoffHz
      r.pan = rpan
    else
      r = { from = to, to = from, bleed = e.bleed, muffle = e.muffle, fade = e.fade, cutoffHz = e.cutoffHz, pan = rpan }
      self.edges[to][from] = r
    end
    r.bidirectional = true
  end
  return { from = from, to = to, bleed = e.bleed, muffle = e.muffle, fade = e.fade, pan = e.pan, bidirectional = bidir }
end

--- sp:removeEdge(from, to [, bidirectional]) -> true if an edge was removed. bidirectional defaults to true
--- and also removes to -> from.
function Space:removeEdge(from, to, bidirectional)
  local fn = "space:removeEdge"
  needMode(self, "graph", fn)
  nodeOf(self, from, fn); nodeOf(self, to, fn)
  boolArg(bidirectional, "bidirectional", fn, 2)
  local removed = false
  if self.edges[from][to] then self.edges[from][to] = nil; removed = true end
  if bidirectional ~= false and self.edges[to][from] then self.edges[to][from] = nil; removed = true end
  return removed
end

--- sp:getEdge(from, to) -> copy of { from, to, bleed, muffle, cutoffHz, fade, pan } or nil.
function Space:getEdge(from, to)
  local fn = "space:getEdge"
  needMode(self, "graph", fn)
  nodeOf(self, from, fn); nodeOf(self, to, fn)
  local e = self.edges[from][to]
  if not e then return nil end
  return { from = from, to = to, bleed = e.bleed, muffle = e.muffle, cutoffHz = e.cutoffHz,
    fade = e.fade or self.defaultFade, pan = e.pan }
end

--- sp:listEdges() -> array of edge copies, sorted by from then to.
function Space:listEdges()
  local out = {}
  for _, from in ipairs(sortedKeys(self.edges)) do
    for _, to in ipairs(sortedKeys(self.edges[from])) do out[#out + 1] = self:getEdge(from, to) end
  end
  return out
end

--- sp:rewire(from, to [, spec]) -> edge. Dream rewiring: like addEdge, but an existing edge from -> to is
--- patched (only the given fields change). spec.replace = oldTo first removes the edge from -> oldTo
--- (both ways unless spec.bidirectional = false), so an exit can lead somewhere new.
function Space:rewire(from, to, spec)
  local fn = "space:rewire"
  needMode(self, "graph", fn)
  nodeOf(self, from, fn); nodeOf(self, to, fn)
  if spec == nil then spec = {} end
  tableArg(spec, "spec", fn, 2)
  local allowed = copyTable(EDGE_KEYS); allowed.replace = true
  unknownKeys(spec, allowed, "spec", fn, 2)
  if from == to then error(fn .. ": an edge needs two different nodes", 2) end
  if spec.replace ~= nil then nodeOf(self, spec.replace, fn) end
  local clean = copyTable(spec); clean.replace = nil
  -- LV37: check every field before the replaced corridor is removed.
  unknownKeys(clean, EDGE_KEYS, "spec", fn, 2)
  boolArg(clean.bidirectional, "bidirectional", fn, 2)
  if clean.reversePan ~= nil then rangeArg(clean.reversePan, fn, "edge reversePan", -1, 1, 2) end
  readEdge({}, clean, fn, true)
  if spec.replace ~= nil then
    self:removeEdge(from, spec.replace, spec.bidirectional)
  end
  if self.edges[from][to] then
    local e = self.edges[from][to]
    readEdge(e, clean, fn, true)
    if clean.bidirectional ~= false then
      local r = self.edges[to][from]
      local rpan = clean.reversePan ~= nil and rangeArg(clean.reversePan, fn, "edge reversePan", -1, 1, 2)
        or (clean.pan ~= nil and -e.pan or nil)
      if r then
        r.bleed, r.muffle, r.fade, r.cutoffHz = e.bleed, e.muffle, e.fade, e.cutoffHz
        if rpan then r.pan = rpan end
      else
        self.edges[to][from] = { from = to, to = from, bleed = e.bleed, muffle = e.muffle, fade = e.fade,
          cutoffHz = e.cutoffHz, pan = rpan or -e.pan, bidirectional = true }
      end
    elseif clean.bidirectional == false then
      self.edges[to][from] = nil
    end
    return self:getEdge(from, to)
  end
  local r = self:addEdge(from, to, clean)
  return r
end

--- sp:removeNode(id) -> true. Removes the node and its edges. Emitters at the node stay but are silent until
--- moved. The listener's node (or a node in a running crossfade) cannot be removed.
function Space:removeNode(id)
  local fn = "space:removeNode"
  needMode(self, "graph", fn)
  nodeOf(self, id, fn)
  if self.location == id or (self.trans and (self.trans.from == id or self.trans.to == id)) then
    error(fn .. ": cannot remove the listener's node " .. show(id), 2)
  end
  self.nodes[id] = nil
  self.edges[id] = nil
  for _, from in pairs(self.edges) do from[id] = nil end
  for i, n in ipairs(self.nodeOrder) do if n == id then table.remove(self.nodeOrder, i); break end end
  return true
end

--- sp:getLocation() -> node id (graph) or nil. During a crossfade it is the node being left until halfway,
--- then the destination.
function Space:getLocation()
  local t = self.trans
  if t then return t.p >= 0.5 and t.to or t.from end
  return self.location
end

--- sp:setLocation(nodeId) -> nodeId. Jumps at once and cancels any crossfade.
function Space:setLocation(id)
  local fn = "space:setLocation"
  needMode(self, "graph", fn)
  nodeOf(self, id, fn)
  self.location = id
  self.trans = nil
  return id
end

local function smoothstep(t) return t * t * (3 - 2 * t) end

-- Listener mixture over graph nodes. An ordinary crossfade is two weights; a smooth redirect
-- starts from the mixture that was heard and fades that toward the new destination.
local function currentWeights(sp)
  local t = sp.trans
  if not t then
    if sp.location then return { [sp.location] = 1 } end
    return {}
  end
  local p = t.p or 0
  local w = {}
  if t.mix then
    for id, ww in pairs(t.mix) do w[id] = ww * (1 - p) end
    w[t.to] = (w[t.to] or 0) + p
  else
    w[t.from] = 1 - p
    w[t.to] = (w[t.to] or 0) + p
  end
  return w
end

local function dominantNode(sp, w)
  local best, bw
  local prefer = sp.trans and sp.trans.to
  for id, ww in pairs(w) do
    if bw == nil or ww > bw + 1e-12 or (math.abs(ww - bw) <= 1e-12 and (id == prefer or (best ~= prefer and id < best))) then
      best, bw = id, ww
    end
  end
  return best
end

--- sp:moveTo(nodeId [, opts]) -> nodeId. Crossfades from the current node to nodeId over opts.fade seconds,
--- else the edge's fade, else defaultFade (0.6). opts.fade = 0 jumps. Moving to the current destination does
--- nothing; moving elsewhere during a crossfade starts again from the node heard most.
function Space:moveTo(id, opts)
  local fn = "space:moveTo"
  needMode(self, "graph", fn)
  nodeOf(self, id, fn)
  if opts == nil then opts = {} end
  tableArg(opts, "opts", fn, 2)
  unknownKeys(opts, { fade = true, interrupt = true }, "opts", fn, 2)
  if opts.interrupt ~= nil and opts.interrupt ~= "smooth" and opts.interrupt ~= "snap" then
    error(fn .. ": interrupt must be \"smooth\" or \"snap\", got " .. show(opts.interrupt), 2)
  end
  local from = self.location
  if self.trans then from = self.trans.p >= 0.5 and self.trans.to or self.trans.from end
  if id == from and not self.trans then return id end
  if self.trans and id == self.trans.to then return id end
  local fade = opts.fade
  if fade ~= nil then rangeArg(fade, fn, "fade", 0, nil) end
  if fade == nil then
    local e = self.edges[from] and self.edges[from][id]
    fade = (e and e.fade) or self.defaultFade
  end
  if fade <= 0 then
    self.location = id
    self.trans = nil
    return id
  end
  -- LV44: a redirect during a crossfade continues from the mixture being heard, unless
  -- interrupt = "snap" asks for the older jump back to the nearer endpoint.
  local mix = nil
  if self.trans and opts.interrupt ~= "snap" then
    mix = currentWeights(self)
    from = dominantNode(self, mix) or from
  elseif from == id then
    self.location = id
    self.trans = nil
    return id
  end
  self.location = from
  self.trans = { from = from, to = id, t = 0, dur = fade, p = 0, mix = mix }
  return id
end

--- sp:isTransitioning() -> boolean.
function Space:isTransitioning() return self.trans ~= nil end

-- ---------------------------------------------------------------------------------------------------------
-- Hearing: graph paths
-- ---------------------------------------------------------------------------------------------------------
-- Strongest-path search from node src: gain[n] = best product of bleeds, hops[n], muffle[n], pan[n] (the pan
-- of the first exit taken). Paths never revisit a node and stop at maxHops.
local function graphPaths(sp, src)
  local gain, hops, muffle, pan = { [src] = 1 }, { [src] = 0 }, { [src] = 0 }, { [src] = 0 }
  local visited = { [src] = true }
  local function better(n, g, h)
    if gain[n] == nil then return true end
    if g > gain[n] + 1e-12 then return true end
    if g < gain[n] - 1e-12 then return false end
    return h < hops[n]
  end
  local function walk(n, g, h, m, p0, seen)
    if h >= sp.maxHops then return end
    for _, to in ipairs(sortedKeys(sp.edges[n] or {})) do
      if not seen[to] then
        local e = sp.edges[n][to]
        local g2 = g * e.bleed
        local m2 = 1 - (1 - m) * (1 - e.muffle)
        local p2 = h == 0 and e.pan or p0
        if better(to, g2, h + 1) then
          gain[to], hops[to], muffle[to], pan[to] = g2, h + 1, m2, p2
        end
        seen[to] = true
        walk(to, g2, h + 1, m2, p2, seen)
        seen[to] = nil
      end
    end
  end
  walk(src, 1, 0, 0, 0, visited)
  return { gain = gain, hops = hops, muffle = muffle, pan = pan }
end

local function hearGraph(paths, node)
  if node == nil then return 0, 0, 0, nil end
  local g = paths.gain[node]
  if g == nil then return 0, 0, 0, nil end
  return g, paths.muffle[node], paths.pan[node], paths.hops[node]
end

-- ---------------------------------------------------------------------------------------------------------
-- Plane: listener, zones, distance
-- ---------------------------------------------------------------------------------------------------------
--- sp:setListener(x, y [, opts]) -> x, y. opts.facing (radians). Plane mode.
function Space:setListener(x, y, opts)
  local fn = "space:setListener"
  needMode(self, "plane", fn)
  finiteArg(x, fn, "x", 3)
  finiteArg(y, fn, "y", 3)
  if opts ~= nil then
    tableArg(opts, "opts", fn, 2)
    unknownKeys(opts, { facing = true }, "opts", fn, 2)
    if opts.facing ~= nil then self.listener.facing = finiteArg(opts.facing, fn, "facing", 2) end
  end
  self.listener.x, self.listener.y = x, y
  return x, y
end

--- sp:getListener() -> { x, y, facing }.
function Space:getListener()
  local l = self.listener
  return { x = l.x, y = l.y, facing = l.facing }
end

local ZONE_KEYS = { x = true, y = true, w = true, h = true, radius = true, points = true, shape = true,
  feather = true, priority = true, reverb = true, damping = true, reception = true, key = true, tags = true,
  data = true }

local function readPoints(pts, fn)
  tableArg(pts, "points", fn, 3)
  if #pts < 3 then error(fn .. ": a polygon needs at least 3 points", 4) end
  local out = {}
  for i, p in ipairs(pts) do
    local x, y
    if type(p) == "table" then x, y = p.x or p[1], p.y or p[2] end
    if type(x) ~= "number" or type(y) ~= "number" then error(fn .. ": polygon point " .. i .. " must be { x, y }", 3) end
    finiteArg(x, fn, "polygon x", 4); finiteArg(y, fn, "polygon y", 4)
    out[i] = { x = x, y = y }
  end
  return out
end

local function readShape(z, spec, fn, partial)
  local hasRect = spec.w ~= nil or spec.h ~= nil
  local hasCircle = spec.radius ~= nil
  local hasPoly = spec.points ~= nil
  local kinds = (hasRect and 1 or 0) + (hasCircle and 1 or 0) + (hasPoly and 1 or 0)
  if kinds > 1 then error(fn .. ": a zone is a rectangle (w, h), a circle (radius) or a polygon (points), not several", 3) end
  if kinds == 0 then
    if not partial then error(fn .. ": a zone needs w and h, radius, or points", 3) end
    if spec.x ~= nil then z.x = finiteArg(spec.x, fn, "zone x", 4) end
    if spec.y ~= nil then z.y = finiteArg(spec.y, fn, "zone y", 4) end
    return
  end
  if hasPoly then
    z.shape = "polygon"
    z.points = readPoints(spec.points, fn)
    local sx, sy = 0, 0
    for _, p in ipairs(z.points) do sx, sy = sx + p.x, sy + p.y end
    z.x, z.y = sx / #z.points, sy / #z.points
    z.w, z.h, z.radius = nil, nil, nil
  else
    z.x = finiteArg(spec.x, fn, "zone x", 4)
    z.y = finiteArg(spec.y, fn, "zone y", 4)
    if hasCircle then
      z.shape = "circle"
      z.radius = rangeArg(spec.radius, fn, "zone radius", 0, nil, 4)
      z.w, z.h, z.points = nil, nil, nil
    else
      z.shape = "rect"
      z.w = rangeArg(spec.w, fn, "zone w", 0, nil, 4)
      z.h = rangeArg(spec.h, fn, "zone h", 0, nil, 4)
      z.radius, z.points = nil, nil
    end
  end
end

local function segDist(px, py, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local len2 = dx * dx + dy * dy
  local t = 0
  if len2 > 0 then t = clamp(((px - ax) * dx + (py - ay) * dy) / len2, 0, 1) end
  local qx, qy = ax + dx * t, ay + dy * t
  return SQRT((px - qx) ^ 2 + (py - qy) ^ 2)
end

local function pointInPoly(px, py, pts)
  local inside = false
  local j = #pts
  for i = 1, #pts do
    local a, b = pts[i], pts[j]
    if (a.y > py) ~= (b.y > py) and px < (b.x - a.x) * (py - a.y) / (b.y - a.y) + a.x then inside = not inside end
    j = i
  end
  return inside
end

-- Signed distance to the zone boundary, negative inside.
local function zoneDistance(z, px, py)
  if z.shape == "rect" then
    local dx = math.max(z.x - px, px - (z.x + z.w))
    local dy = math.max(z.y - py, py - (z.y + z.h))
    if dx <= 0 and dy <= 0 then return math.max(dx, dy) end
    dx, dy = math.max(dx, 0), math.max(dy, 0)
    return SQRT(dx * dx + dy * dy)
  elseif z.shape == "circle" then
    return SQRT((px - z.x) ^ 2 + (py - z.y) ^ 2) - z.radius
  end
  local d = HUGE
  local pts = z.points
  local j = #pts
  for i = 1, #pts do
    d = math.min(d, segDist(px, py, pts[i].x, pts[i].y, pts[j].x, pts[j].y))
    j = i
  end
  return pointInPoly(px, py, pts) and -d or d
end

-- Zone weight at a point: 1 inside, falling linearly to 0 across the feather outside.
local function zoneWeight(z, px, py)
  local d = zoneDistance(z, px, py)
  if d <= 0 then return 1 end
  if z.feather > 0 and d < z.feather then return 1 - d / z.feather end
  return 0
end

local function copyZone(z)
  local pts
  if z.points then pts = {}; for i, p in ipairs(z.points) do pts[i] = { x = p.x, y = p.y } end end
  return { id = z.id, shape = z.shape, x = z.x, y = z.y, w = z.w, h = z.h, radius = z.radius, points = pts,
    feather = z.feather, priority = z.priority, reverb = z.reverb, damping = z.damping, reception = z.reception,
    key = z.key, tags = copyTable(z.tags), data = z.data }
end

--- sp:addZone(id, spec) -> id. Shape: rectangle { x, y, w, h }, circle { x, y, radius } or polygon
--- { points = { { x, y }, ... } }. feather (0, world units of soft edge outside), priority (0), acoustics
--- reverb (0), damping (0), reception (1), key, tags, data.
function Space:addZone(id, spec)
  local fn = "space:addZone"
  needMode(self, "plane", fn)
  idArg(id, "zone id", fn, 2)
  if self.zones[id] then error(fn .. ": zone " .. show(id) .. " already exists", 2) end
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, ZONE_KEYS, "spec", fn, 2)
  local z = { id = id }
  readShape(z, spec, fn, false)
  z.feather = spec.feather == nil and 0 or rangeArg(spec.feather, fn, "zone feather", 0, nil)
  z.priority = spec.priority == nil and 0 or finiteArg(spec.priority, fn, "zone priority", 2)
  readAcoustics(z, spec, fn, "zone", false)
  self.zones[id] = z
  self.zoneOrder[#self.zoneOrder + 1] = id
  return id
end

--- sp:setZone(id, patch) -> id. Changes a zone live; only given fields change.
function Space:setZone(id, patch)
  local fn = "space:setZone"
  needMode(self, "plane", fn)
  idArg(id, "zone id", fn, 2)
  local z = self.zones[id]
  if not z then error(fn .. ": no zone named " .. show(id), 2) end
  tableArg(patch, "patch", fn, 2)
  unknownKeys(patch, ZONE_KEYS, "patch", fn, 2)
  readShape(z, patch, fn, true)
  if patch.feather ~= nil then z.feather = rangeArg(patch.feather, fn, "zone feather", 0, nil, 2) end
  if patch.priority ~= nil then z.priority = finiteArg(patch.priority, fn, "zone priority", 2) end
  readAcoustics(z, patch, fn, "zone", true)
  return id
end

--- sp:removeZone(id) -> true.
function Space:removeZone(id)
  local fn = "space:removeZone"
  needMode(self, "plane", fn)
  idArg(id, "zone id", fn, 2)
  if not self.zones[id] then error(fn .. ": no zone named " .. show(id), 2) end
  self.zones[id] = nil
  for i, n in ipairs(self.zoneOrder) do if n == id then table.remove(self.zoneOrder, i); break end end
  return true
end

--- sp:getZone(id) -> copy of the zone.
function Space:getZone(id)
  local fn = "space:getZone"
  needMode(self, "plane", fn)
  idArg(id, "zone id", fn, 2)
  local z = self.zones[id]
  if not z then error(fn .. ": no zone named " .. show(id), 2) end
  local c = copyZone(z)
  return c
end

--- sp:listZones() -> zone ids in add order.
function Space:listZones()
  local out = {}
  for i, id in ipairs(self.zoneOrder) do out[i] = id end
  return out
end

--- sp:getZoneWeights() -> { [zoneId] = weight } at the listener (plane), 0..1.
function Space:getZoneWeights()
  local out = {}
  if self.mode ~= "plane" then return out end
  for id, z in pairs(self.zones) do out[id] = zoneWeight(z, self.listener.x, self.listener.y) end
  return out
end

local function rolloffGain(kind, d, ref, maxd)
  if d <= ref then return 1 end
  if d >= maxd then return 0 end
  if kind == "linear" then return 1 - (d - ref) / (maxd - ref) end
  if kind == "inverse" then
    -- inverse curve, brought to 0 at maxDist
    local g = ref > 0 and ref / d or 0
    local gMax = ref > 0 and ref / maxd or 0
    return clamp((g - gMax) / (1 - gMax), 0, 1)
  end
  -- exp: halves every (maxd - ref) / 4 beyond ref, brought to 0 at maxDist
  local k = 4 * LOG(2) / (maxd - ref)
  local g = EXP(-k * (d - ref))
  local gMax = EXP(-k * (maxd - ref))
  return clamp((g - gMax) / (1 - gMax), 0, 1)
end

-- ---------------------------------------------------------------------------------------------------------
-- Emitters
-- ---------------------------------------------------------------------------------------------------------
local EMITTER_KEYS = { node = true, x = true, y = true, gain = true, priority = true, enabled = true,
  refDist = true, maxDist = true, rolloff = true, panWidth = true, muffleMax = true, tags = true, data = true,
  targets = true, pan = true, muffle = true, onUpdate = true, onActivate = true, onVirtualize = true }
local TARGET_KEYS = { gain = true, pan = true, muffle = true }
local GAIN_T_KEYS = { module = true, ctl = true, min = true, max = true, unit = true, scaled = true }
local PAN_T_KEYS = { module = true, ctl = true, min = true, max = true, scaled = true }
local MUFFLE_T_KEYS = { module = true, ctl = true, open = true, closed = true, unit = true, scaled = true }

local function unitsMod()
  return require(parentName .. ".units")
end

-- Resolves a controller target: module index, ctl index, real range.
local function resolveTarget(sp, t, kind, fn)
  if not sp.proj then error(fn .. ": " .. kind .. " target needs a project (space.new(proj, opts))", 5) end
  tableArg(t, kind .. " target", fn, 3)
  local keys = kind == "gain" and GAIN_T_KEYS or kind == "pan" and PAN_T_KEYS or MUFFLE_T_KEYS
  unknownKeys(t, keys, kind .. " target", fn, 3)
  if t.module == nil then error(fn .. ": " .. kind .. " target needs a module", 3) end
  local okm, m = pcall(sp.proj.module, sp.proj, t.module)
  if not okm then error(fn .. ": " .. kind .. " target: " .. tostring(m), 5) end
  local ctlName = t.ctl
  if ctlName == nil then
    ctlName = kind == "gain" and "Volume" or kind == "pan" and "Panning" or "Freq"
    if kind == "pan" then
      local ok = pcall(sp.proj.ctlInfo, sp.proj, m, "Panning")
      if not ok then ctlName = "Balance" end
    end
  end
  local ok, info = pcall(sp.proj.ctlInfo, sp.proj, m, ctlName)
  if not ok then error(fn .. ": " .. kind .. " target: " .. tostring(info), 5) end
  local r = { module = m, ctl = info.index, name = info.name, cmin = info.min, cmax = info.max, unit = t.unit,
    scaled = t.scaled }
  if t.unit ~= nil then
    if type(t.unit) ~= "string" then error(fn .. ": " .. kind .. " target unit must be a string", 3) end
    r.units = unitsMod()
  end
  -- value in the target's unit -> real controller value
  local function toReal(v)
    if r.unit then return r.units.toReal(sp.proj, m, info.index, v, r.unit) end
    if r.scaled == "norm" then return math.floor(info.min + clamp(v, 0, 1) * (info.max - info.min) + 0.5) end
    return v
  end
  r.toReal = toReal
  if kind == "gain" then
    -- `x and nil or y` never yields nil, so a unit target used to take the real-unit defaults here.
    if t.min ~= nil then r.lo = finiteArg(t.min, fn, "gain target min", 4)
    elseif not r.unit then r.lo = r.scaled == "norm" and 0 or info.min end
    if t.max ~= nil then r.hi = finiteArg(t.max, fn, "gain target max", 4)
    elseif not r.unit then r.hi = r.scaled == "norm" and 1 or info.max end
    if r.unit then
      if r.lo == nil then r.lo = r.unit == "db" and -HUGE or r.units.fromReal(sp.proj, m, info.index, info.min, r.unit) end
      if r.hi == nil then
        -- LV42: full gain is unity (0 dB) unless an endpoint is given.
        if r.unit == "db" then r.hi = 0
        else r.hi = r.units.fromReal(sp.proj, m, info.index, info.max, r.unit) end
      end
    end
  elseif kind == "pan" then
    r.lo = t.min ~= nil and finiteArg(t.min, fn, "pan target min", 4) or info.min
    r.hi = t.max ~= nil and finiteArg(t.max, fn, "pan target max", 4) or info.max
  else
    r.open = t.open ~= nil and finiteArg(t.open, fn, "muffle target open", 4)
      or (r.unit and r.units.fromReal(sp.proj, m, info.index, info.max, r.unit) or info.max)
    r.closed = t.closed ~= nil and finiteArg(t.closed, fn, "muffle target closed", 4)
      or (r.unit and r.units.fromReal(sp.proj, m, info.index, info.min, r.unit) or info.min)
  end
  return r
end

local function readTargets(sp, e, spec, fn)
  local t = spec.targets
  local short = {}
  for _, k in ipairs({ "gain", "pan", "muffle" }) do
    if type(spec[k]) == "table" then short[k] = spec[k] end
  end
  if t == nil and next(short) == nil then return end
  if t ~= nil then
    tableArg(t, "targets", fn, 3)
    unknownKeys(t, TARGET_KEYS, "targets", fn, 3)
  end
  e.targets = e.targets or {}
  for k in pairs(TARGET_KEYS) do
    local src = (t and t[k]) or short[k]
    if src ~= nil then
      if src == false then e.targets[k] = nil else e.targets[k] = resolveTarget(sp, src, k, fn) end
      e.written[k] = nil          -- LV36: a replacement target gets its first write
      if e.dirty then e.dirty[k] = nil end
    end
  end
end

local function readEmitter(sp, e, spec, fn, partial)
  if sp.mode == "graph" then
    if spec.x ~= nil or spec.y ~= nil then error(fn .. ": x and y are for plane spaces; use node", 3) end
    if spec.node ~= nil then
      nodeOf(sp, spec.node, fn, 4)
      e.node = spec.node
    elseif not partial and e.node == nil then
      -- unplaced emitters are allowed: silent until moved
    end
  else
    if spec.node ~= nil then error(fn .. ": node is for graph spaces; use x and y", 3) end
    if spec.x ~= nil then e.x = finiteArg(spec.x, fn, "emitter x", 4) end
    if spec.y ~= nil then e.y = finiteArg(spec.y, fn, "emitter y", 4) end
    if not partial then e.x, e.y = e.x or 0, e.y or 0 end
  end
  if spec.gain ~= nil and type(spec.gain) ~= "table" then e.gain = rangeArg(spec.gain, fn, "emitter gain", 0, 1, 4)
  elseif not partial then e.gain = e.gain or 1 end
  if spec.priority ~= nil then e.priority = finiteArg(spec.priority, fn, "emitter priority", 4)
  elseif not partial then e.priority = 0 end
  if spec.enabled ~= nil then e.enabled = boolArg(spec.enabled, "emitter enabled", fn, 4) ~= false
  elseif not partial then e.enabled = true end
  if spec.refDist ~= nil then e.refDist = rangeArg(spec.refDist, fn, "emitter refDist", 0, nil, 4) end
  if spec.maxDist ~= nil then e.maxDist = rangeArg(spec.maxDist, fn, "emitter maxDist", 0, nil, 4) end
  if (e.refDist or sp.plane.refDist) >= (e.maxDist or sp.plane.maxDist) then
    error(fn .. ": emitter maxDist must be greater than refDist", 3)
  end
  if spec.rolloff ~= nil then
    if not ROLLOFFS[spec.rolloff] then error(fn .. ": rolloff must be \"linear\", \"inverse\" or \"exp\", got " .. show(spec.rolloff), 3) end
    e.rolloff = spec.rolloff
  end
  if spec.panWidth ~= nil then
    e.panWidth = rangeArg(spec.panWidth, fn, "emitter panWidth", 0, nil, 4)
    if e.panWidth <= 0 then error(fn .. ": emitter panWidth must be > 0", 3) end
  end
  if spec.muffleMax ~= nil then e.muffleMax = rangeArg(spec.muffleMax, fn, "emitter muffleMax", 0, 1, 4) end
  if spec.tags ~= nil then e.tags = copyTable(tableArg(spec.tags, "emitter tags", fn, 4)) end
  if spec.data ~= nil then e.data = spec.data end
  for _, k in ipairs({ "onUpdate", "onActivate", "onVirtualize" }) do
    if spec[k] ~= nil then e[k] = fnArg(spec[k], k, fn, 3) or nil; if spec[k] == false then e[k] = nil end end
  end
  readTargets(sp, e, spec, fn)
  return e
end

--- sp:addEmitter(id, spec) -> id.
--- spec: node (graph) or x, y (plane); gain (0..1, 1), priority (0), enabled (true), tags, data;
--- plane: refDist, maxDist, rolloff, panWidth, muffleMax (override the space defaults).
--- Audio: targets = { gain = {...}, pan = {...}, muffle = {...} } (or the same tables as spec.gain / spec.pan /
--- spec.muffle), onUpdate(state, emitter), onActivate(emitter, state), onVirtualize(emitter, state).
function Space:addEmitter(id, spec)
  local fn = "space:addEmitter"
  idArg(id, "emitter id", fn, 2)
  if self.emitters[id] then error(fn .. ": emitter " .. show(id) .. " already exists", 2) end
  if spec == nil then spec = {} end
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, EMITTER_KEYS, "spec", fn, 2)
  local e = { id = id, order = #self.emitterOrder + 1, state = nil, active = false, virtual = false,
    out = { gain = 0, pan = 0, muffle = 0 }, target = { audibility = 0, pan = 0, muffle = 0 }, primed = false,
    written = {} }
  readEmitter(self, e, spec, fn, false)
  self.emitters[id] = e
  self.emitterOrder[#self.emitterOrder + 1] = id
  return id
end

--- sp:setEmitter(id, patch) -> id. Moves or changes an emitter live; only given fields change.
--- targets entries can be set to false to unbind them.
function Space:setEmitter(id, patch)
  local fn = "space:setEmitter"
  idArg(id, "emitter id", fn, 2)
  local e = self.emitters[id]
  if not e then error(fn .. ": no emitter named " .. show(id), 2) end
  tableArg(patch, "patch", fn, 2)
  unknownKeys(patch, EMITTER_KEYS, "patch", fn, 2)
  readEmitter(self, e, patch, fn, true)
  return id
end

--- sp:setEmitterPosition(id, x, y) -> id. Plane mode (E4 moves roaming emitters with this).
function Space:setEmitterPosition(id, x, y)
  local fn = "space:setEmitterPosition"
  needMode(self, "plane", fn)
  local r = self:setEmitter(id, { x = x, y = y })
  return r
end

--- sp:setEmitterNode(id, node) -> id. Graph mode.
function Space:setEmitterNode(id, node)
  local fn = "space:setEmitterNode"
  needMode(self, "graph", fn)
  local r = self:setEmitter(id, { node = node })
  return r
end

local function emitterView(e)
  local st = e.state or {}
  local v = { id = e.id, node = e.node, x = e.x, y = e.y, gain = e.gain, priority = e.priority, enabled = e.enabled,
    tags = copyTable(e.tags), data = e.data, active = e.active, virtual = e.virtual,
    audibility = st.audibility or 0, pan = e.out.pan, muffle = e.out.muffle, outGain = e.out.gain,
    distance = st.distance, hops = st.hops, refDist = e.refDist, maxDist = e.maxDist, rolloff = e.rolloff }
  return v
end

--- sp:getEmitter(id) -> copy of the emitter and its last computed state.
function Space:getEmitter(id)
  local fn = "space:getEmitter"
  idArg(id, "emitter id", fn, 2)
  local e = self.emitters[id]
  if not e then error(fn .. ": no emitter named " .. show(id), 2) end
  local v = emitterView(e)
  return v
end

--- sp:hasEmitter(id) -> boolean.
function Space:hasEmitter(id) return self.emitters[id] ~= nil end

--- sp:listEmitters() -> emitter ids in add order.
function Space:listEmitters()
  local out = {}
  for i, id in ipairs(self.emitterOrder) do out[i] = id end
  return out
end

--- sp:removeEmitter(id) -> true. Its gain target is silenced first.
function Space:removeEmitter(id)
  local fn = "space:removeEmitter"
  idArg(id, "emitter id", fn, 2)
  local e = self.emitters[id]
  if not e then error(fn .. ": no emitter named " .. show(id), 2) end
  if e.targets and e.targets.gain and self.proj then
    local g = e.targets.gain
    pcall(self.proj.setBase, self.proj, g.module, g.ctl, math.floor(g.toReal(g.lo) + 0.5), { scaled = 0 })
  end
  self.emitters[id] = nil
  for i, n in ipairs(self.emitterOrder) do if n == id then table.remove(self.emitterOrder, i); break end end
  return true
end

--- sp:setBudget(n) -> n. Integer >= 1, or false / math.huge for unlimited.
function Space:setBudget(n)
  local fn = "space:setBudget"
  if n == nil then error(fn .. ": budget must be an integer >= 1, false or math.huge", 2) end
  self.budget = budgetArg(n, fn, 3)
  return n
end

--- sp:getBudget() -> number (math.huge when unlimited).
function Space:getBudget() return self.budget end

-- ---------------------------------------------------------------------------------------------------------
-- Update
-- ---------------------------------------------------------------------------------------------------------
local function computeAcoustics(sp)
  local a = sp.acoustics
  if sp.mode == "graph" then
    local t = sp.trans
    local n1 = sp.location and sp.nodes[sp.location]
    if not n1 then
      a.reverb, a.damping, a.reception, a.key, a.location = 0, 0, 1, nil, nil
      a.transitioning, a.blend, a.from, a.to = false, 0, nil, nil
      return
    end
    if t then
      local p = t.p
      local w = currentWeights(sp)
      local reverb, damping, reception, wsum = 0, 0, 0, 0
      for id, ww in pairs(w) do
        local n = sp.nodes[id]
        if n and ww > 0 then
          reverb = reverb + n.reverb * ww
          damping = damping + n.damping * ww
          reception = reception + n.reception * ww
          wsum = wsum + ww
        end
      end
      if wsum > 0 then
        a.reverb, a.damping, a.reception = reverb / wsum, damping / wsum, reception / wsum
      else
        local n2 = sp.nodes[t.to]
        a.reverb = lerp(n1.reverb, n2.reverb, p)
        a.damping = lerp(n1.damping, n2.damping, p)
        a.reception = lerp(n1.reception, n2.reception, p)
      end
      local dom = dominantNode(sp, w) or (p >= 0.5 and t.to or t.from)
      local dn = sp.nodes[dom]
      a.key = dn and dn.key or nil
      a.location = dom
      a.transitioning, a.blend, a.from, a.to = true, p, t.from, t.to
    else
      a.reverb, a.damping, a.reception, a.key = n1.reverb, n1.damping, n1.reception, n1.key
      a.location = sp.location
      a.transitioning, a.blend, a.from, a.to = false, 0, nil, nil
    end
    return
  end
  -- plane: zones by ascending priority (ties: add order), each pulling toward its acoustics by its weight
  local b = sp.base
  a.reverb, a.damping, a.reception, a.key = b.reverb, b.damping, b.reception, b.key
  a.location = nil
  local list = {}
  for i, id in ipairs(sp.zoneOrder) do
    local z = sp.zones[id]
    local w = zoneWeight(z, sp.listener.x, sp.listener.y)
    if w > 0 then list[#list + 1] = { z = z, w = w, i = i } end
  end
  table.sort(list, function(p, q)
    if p.z.priority ~= q.z.priority then return p.z.priority < q.z.priority end
    return p.i < q.i
  end)
  local bestKey, bestScore
  for _, it in ipairs(list) do
    local z, w = it.z, it.w
    a.reverb = lerp(a.reverb, z.reverb, w)
    a.damping = lerp(a.damping, z.damping, w)
    a.reception = lerp(a.reception, z.reception, w)
    if z.key ~= nil and w >= 0.5 then
      local score = z.priority + w * 1e-3
      if not bestScore or score >= bestScore then bestKey, bestScore = z.key, score end
    end
    if w >= 0.5 then a.location = z.id end
  end
  if bestKey then a.key = bestKey end
  a.transitioning, a.blend, a.from, a.to = false, 0, nil, nil
end

--- sp:getAcoustics() -> { reverb, damping, reception, key, location, transitioning, blend, from, to }.
--- In plane mode location is the highest-priority zone covering the listener with weight >= 0.5, or nil.
function Space:getAcoustics()
  computeAcoustics(self)
  local a = self.acoustics
  return { reverb = a.reverb, damping = a.damping, reception = a.reception, key = a.key, location = a.location,
    transitioning = a.transitioning, blend = a.blend, from = a.from, to = a.to }
end

local function writeTarget(sp, e, kind, value)
  local t = e.targets[kind]
  local real = math.floor(t.toReal(value) + 0.5)
  real = clamp(real, math.min(t.cmin, t.cmax), math.max(t.cmin, t.cmax))
  e.dirty = e.dirty or {}
  if e.written[kind] == real and not e.dirty[kind] then return end
  local ok = sp.proj:setBase(t.module, t.ctl, real, { scaled = 0 })
  if ok == nil then
    e.tries = e.tries or {}
    e.dirty[kind] = true
    e.tries[kind] = (e.tries[kind] or 0) + 1
    if e.tries[kind] >= 8 then e.dirty[kind] = nil end
    return
  end
  e.written[kind] = real
  e.dirty[kind] = nil
  if e.tries then e.tries[kind] = 0 end
end

local function driveTargets(sp, e)
  if not e.targets or not sp.proj then return end
  local g = e.targets.gain
  if g then
    local v
    if g.unit == "db" then
      -- linear amplitude -> dB, so fades sound even
      local amp = e.out.gain
      if g.lo == -HUGE or g.hi == -HUGE then
        v = amp <= 0 and -HUGE or g.hi + 20 * LOG(amp) / LOG(10)
      else
        v = amp <= 0 and g.lo or math.max(g.lo, g.hi + 20 * LOG(amp) / LOG(10))
      end
    elseif g.lo == -HUGE then
      v = g.hi
    else
      v = lerp(g.lo, g.hi, e.out.gain)
    end
    writeTarget(sp, e, "gain", v)
  end
  local p = e.targets.pan
  if p then
    local mid = (p.lo + p.hi) / 2
    local v = e.out.pan >= 0 and lerp(mid, p.hi, e.out.pan) or lerp(mid, p.lo, -e.out.pan)
    writeTarget(sp, e, "pan", v)
  end
  local m = e.targets.muffle
  if m then
    local v
    if m.unit == "hz" and m.open > 0 and m.closed > 0 then
      v = m.open * (m.closed / m.open) ^ e.out.muffle     -- logarithmic sweep
    else
      v = lerp(m.open, m.closed, e.out.muffle)
    end
    writeTarget(sp, e, "muffle", v)
  end
end

local function rankLess(p, q)
  if p.priority ~= q.priority then return p.priority > q.priority end
  local ap, aq = p.state.audibility, q.state.audibility
  if math.abs(ap - aq) > 1e-12 then return ap > aq end
  return p.id < q.id
end

--- sp:update(dt) -> active count. Advances crossfades and smoothing, computes hearing, ranks emitters
--- against the budget, drives SunVox targets and fires callbacks.
function Space:update(dt)
  local fn = "space:update"
  if dt == nil then dt = 0 end
  rangeArg(dt, fn, "dt", 0, nil)
  self.time = self.time + dt
  self.updates = self.updates + 1
  local t = self.trans
  if t then
    t.t = t.t + dt
    if t.t >= t.dur then
      self.location = t.to
      self.trans = nil
      t = nil
    else
      t.p = smoothstep(t.t / t.dur)
    end
  end
  local k = 1
  if self.smoothing > 0 and dt > 0 then k = 1 - EXP(-dt / self.smoothing) end
  if self.updates == 1 then k = 1 end

  local weights, pathCache
  if self.mode == "graph" then
    weights = currentWeights(self)
    pathCache = {}
    for node in pairs(weights) do
      if self.nodes[node] then pathCache[node] = graphPaths(self, node) end
    end
  end
  local L = self.listener
  local ranked = {}
  for _, id in ipairs(self.emitterOrder) do
    local e = self.emitters[id]
    local st = e.state
    if not st then
      st = { id = id }
      e.state = st
    end
    local atten, muffle, pan, hops, dist = 0, 0, 0, nil, nil
    if e.enabled then
      if self.mode == "graph" then
        if e.carried then
          -- LV38: a carried emitter is at the listener, so the room blend does not attenuate it.
          atten, muffle, pan, hops = 1, 0, 0, 0
        elseif weights then
          local attenS, muffleS, panS, wsum = 0, 0, 0, 0
          local hopsA, hopsB
          for node, ww in pairs(weights) do
            local paths = pathCache[node]
            if paths and ww > 0 then
              local g, m, pn, h = hearGraph(paths, e.node)
              attenS = attenS + ww * g
              muffleS = muffleS + ww * m
              panS = panS + ww * pn
              wsum = wsum + ww
              if node == (t and t.from or self.location) then hopsA = h end
              if t and node == t.to then hopsB = h end
            end
          end
          if wsum > 0 then
            atten, muffle, pan = attenS / wsum, muffleS / wsum, panS / wsum
          end
          if t then hops = t.p >= 0.5 and hopsB or hopsA else hops = hopsA end
        end
      else
        local ex, ey = e.x, e.y
        if e.carried then ex, ey = L.x, L.y end
        local dx, dy = ex - L.x, ey - L.y
        dist = SQRT(dx * dx + dy * dy)
        local ref = e.refDist or self.plane.refDist
        local maxd = e.maxDist or self.plane.maxDist
        atten = rolloffGain(e.rolloff or self.plane.rolloff, dist, ref, maxd)
        local side = dx * COS(L.facing) + dy * SIN(L.facing)
        pan = clamp(side / (e.panWidth or self.plane.panWidth), -1, 1)
        local frac = maxd > ref and clamp((dist - ref) / (maxd - ref), 0, 1) or (dist > ref and 1 or 0)
        muffle = (e.muffleMax or self.plane.muffleMax) * frac
        hops = nil
      end
    end
    st.active, st.virtual = e.active, e.virtual
    st.audibility = e.enabled and e.gain * atten or 0
    st.attenuation = atten
    st.pan, st.muffle, st.distance, st.hops = pan, muffle, dist, hops
    st.location = self.mode == "graph" and self:getLocation() or nil
    st.gain = e.out.gain
    if e.enabled and st.audibility > self.threshold then ranked[#ranked + 1] = e end
  end
  table.sort(ranked, rankLess)
  local budget = self.budget
  local chosen = {}
  for i, e in ipairs(ranked) do if i <= budget then chosen[e] = true end end

  local nActive, nVirtual = 0, 0
  for _, id in ipairs(self.emitterOrder) do
    local e = self.emitters[id]
    local st = e.state
    local wasActive, wasVirtual, primed = e.active, e.virtual, e.primed
    local active = chosen[e] == true
    local virtual = e.enabled and not active
    e.active, e.virtual, e.primed = active, virtual, true
    if active then nActive = nActive + 1 elseif virtual then nVirtual = nVirtual + 1 end
    local tg = active and st.audibility or 0
    local kk = e.primed and primed and k or 1
    e.out.gain = e.out.gain + (tg - e.out.gain) * kk
    e.out.pan = e.out.pan + (st.pan - e.out.pan) * kk
    e.out.muffle = e.out.muffle + (st.muffle - e.out.muffle) * kk
    if math.abs(e.out.gain - tg) < 1e-6 then e.out.gain = tg end
    st.active, st.virtual, st.gain = active, virtual, e.out.gain
    st.outPan, st.outMuffle = e.out.pan, e.out.muffle
    driveTargets(self, e)
    if active and (not primed or not wasActive) then
      if e.onActivate then e.onActivate(e.id, st) end
    elseif virtual and primed and wasActive then
      if e.onVirtualize then e.onVirtualize(e.id, st) end
    elseif virtual and not primed then
      if e.onVirtualize then e.onVirtualize(e.id, st) end
    end
    if e.onUpdate then e.onUpdate(st, e.id) end
  end
  self.activeCount, self.virtualCount = nActive, nVirtual
  computeAcoustics(self)
  return nActive
end

--- sp:getTelemetry() -> plain snapshot for the debug overlay and HUDs.
function Space:getTelemetry()
  computeAcoustics(self)
  local a = self.acoustics
  local list = {}
  for _, id in ipairs(self.emitterOrder) do
    local e = self.emitters[id]
    local st = e.state or {}
    list[#list + 1] = { id = id, node = e.node, x = e.x, y = e.y, priority = e.priority, enabled = e.enabled,
      active = e.active, virtual = e.virtual, audibility = st.audibility or 0, gain = e.out.gain,
      pan = e.out.pan, muffle = e.out.muffle, distance = st.distance, hops = st.hops }
  end
  local total = #self.emitterOrder
  return { mode = self.mode, location = self.mode == "graph" and self:getLocation() or a.location,
    transitioning = self.trans ~= nil, blend = self.trans and self.trans.p or 0,
    to = self.trans and self.trans.to or nil,
    listener = self.mode == "plane" and self:getListener() or nil,
    acoustics = { reverb = a.reverb, damping = a.damping, reception = a.reception, key = a.key },
    budget = self.budget, active = self.activeCount, virtual = self.virtualCount, total = total,
    emitters = list, zones = self.mode == "plane" and #self.zoneOrder or nil,
    nodes = self.mode == "graph" and #self.nodeOrder or nil }
end

-- ---------------------------------------------------------------------------------------------------------
-- Aseprite slices
-- ---------------------------------------------------------------------------------------------------------
local SLICE_OPTS = { prefix = true, asZones = true, onSlice = true, ids = true }

local function parseData(s)
  local out = {}
  if type(s) ~= "string" then return out end
  for tok in s:gmatch("[^,;%s]+") do
    local k, v = tok:match("^([^=]+)=(.*)$")
    if k then
      local n = tonumber(v)
      if n ~= nil then out[k] = n
      elseif v == "true" then out[k] = true
      elseif v == "false" then out[k] = false
      else out[k] = v end
    else
      out[tok] = true
    end
  end
  return out
end

local NUM_DATA = { priority = true, gain = true, refDist = true, maxDist = true, panWidth = true, muffleMax = true,
  reverb = true, damping = true, reception = true, feather = true, x = true, y = true }
local BOOL_DATA = { enabled = true }

--- sp:loadAsepriteSlices(dataOrJson [, opts]) -> ids, entries.
--- dataOrJson: a decoded Aseprite JSON export ({ meta = { slices = {...} } }) or its JSON text.
--- opts: prefix ("snd:"; "" takes every slice), asZones (make zones instead of emitters), onSlice(entry)
--- called for each created item so the game can bind targets, ids (function(name, data) -> id).
--- slice.data holds key=value pairs separated by commas, semicolons or spaces, e.g.
--- "node=lobby, priority=2, reception=0.4". type=zone (or prefix "zone:", or asZones) makes a zone.
--- Plane: emitters go at the slice pivot, else the bounds centre; zones take the bounds as a rectangle.
--- Graph: emitters and zones attach to node=<id> (zones are not a graph thing: node data is set instead).
function Space:loadAsepriteSlices(data, opts)
  local fn = "space:loadAsepriteSlices"
  if type(data) == "string" then
    local pack = require(parentName .. ".pack")
    local v, err = pack.decodeJson(data)
    if not v then error(fn .. ": " .. tostring(err), 2) end
    data = v
  end
  tableArg(data, "data", fn, 2)
  if opts == nil then opts = {} end
  tableArg(opts, "opts", fn, 2)
  unknownKeys(opts, SLICE_OPTS, "opts", fn, 2)
  local prefix = opts.prefix == nil and "snd:" or opts.prefix
  if type(prefix) ~= "string" then error(fn .. ": prefix must be a string", 2) end
  boolArg(opts.asZones, "asZones", fn, 2)
  fnArg(opts.onSlice, "onSlice", fn, 2)
  fnArg(opts.ids, "ids", fn, 2)
  local slices = data.meta and data.meta.slices or data.slices
  if type(slices) ~= "table" then error(fn .. ": no meta.slices in the Aseprite data", 2) end
  local ids, entries = {}, {}
  for _, sl in ipairs(slices) do
    local name = type(sl) == "table" and sl.name or nil
    if type(name) == "string" and (prefix == "" or name:sub(1, #prefix) == prefix) then
      local short = name:sub(#prefix + 1)
      if short == "" then short = name end
      local key = sl.keys and sl.keys[1] or sl
      local b = key.bounds or sl.bounds or {}
      local bx, by, bw, bh = tonumber(b.x) or 0, tonumber(b.y) or 0, tonumber(b.w) or 0, tonumber(b.h) or 0
      local piv = key.pivot or sl.pivot
      local px, py = bx + bw / 2, by + bh / 2
      if type(piv) == "table" and tonumber(piv.x) and tonumber(piv.y) then px, py = bx + piv.x, by + piv.y end
      local d = parseData(sl.data)
      local asZone = opts.asZones or prefix == "zone:" or d.type == "zone"
      local id = opts.ids and opts.ids(short, d) or short
      idArg(id, "slice id", fn, 2)
      if (asZone and self.mode == "plane" and self.zones[id]) or (not asZone and self.emitters[id]) then
        error(fn .. ": slice " .. show(name) .. ": " .. (asZone and "zone " or "emitter ") .. show(id) .. " already exists", 2)
      end
      local entry = { id = id, name = name, x = px, y = py, bounds = { x = bx, y = by, w = bw, h = bh },
        data = d, kind = asZone and "zone" or "emitter", slice = sl }
      if asZone then
        if self.mode == "plane" then
          local zs = { x = bx, y = by, w = bw, h = bh }
          for k, v in pairs(d) do
            if k == "feather" or k == "priority" or k == "reverb" or k == "damping" or k == "reception" or k == "key" then
              zs[k] = v
            end
          end
          self:addZone(id, zs)
        else
          -- graph: a "zone" slice describes a node's acoustics
          local node = d.node or id
          if type(node) ~= "string" or not self.nodes[node] then
            error(fn .. ": zone slice " .. show(name) .. " names no existing node (node=...)", 2)
          end
          local patch = {}
          for _, k in ipairs({ "reverb", "damping", "reception", "key" }) do if d[k] ~= nil then patch[k] = d[k] end end
          self:setNode(node, patch)
          entry.node = node
        end
      else
        local es = {}
        for k, v in pairs(d) do
          if EMITTER_KEYS[k] and k ~= "node" and k ~= "x" and k ~= "y" and k ~= "targets" then
            if NUM_DATA[k] and type(v) ~= "number" then error(fn .. ": slice " .. show(name) .. ": " .. k .. " must be a number", 2) end
            if BOOL_DATA[k] and type(v) ~= "boolean" then error(fn .. ": slice " .. show(name) .. ": " .. k .. " must be true or false", 2) end
            es[k] = v
          end
        end
        if type(d.rolloff) == "string" then es.rolloff = d.rolloff end
        if self.mode == "graph" then
          if d.node ~= nil then
            if type(d.node) ~= "string" then error(fn .. ": slice " .. show(name) .. ": node must be a name", 2) end
            es.node = d.node
          end
        else
          es.x, es.y = px, py
          if type(d.x) == "number" then es.x = d.x end
          if type(d.y) == "number" then es.y = d.y end
        end
        self:addEmitter(id, es)
        entry.node = es.node
      end
      ids[#ids + 1] = id
      entries[#entries + 1] = entry
      if opts.onSlice then opts.onSlice(entry) end
    end
  end
  return ids, entries
end

-- ---------------------------------------------------------------------------------------------------------
-- Seeded scatter
-- ---------------------------------------------------------------------------------------------------------
local SCATTER_KEYS = { seed = true, minSpacing = true, prefix = true, onCreate = true, nodes = true,
  node = true, x = true, y = true, gain = true, priority = true, enabled = true, refDist = true, maxDist = true,
  rolloff = true, panWidth = true, muffleMax = true, tags = true, data = true, targets = true, pan = true,
  muffle = true, onUpdate = true, onActivate = true, onVirtualize = true, attempts = true }

local function makeRng(rng, seed, fn)
  local rngMod = require(parentName .. ".rng")
  if rng ~= nil then
    if type(rng) == "table" and type(rng.float) == "function" then return rng end
    if type(rng) == "number" or type(rng) == "string" then return rngMod.newStream(rng) end
    error(fn .. ": rng must be an rng stream, a seed, or nil", 3)
  end
  return rngMod.newStream(seed == nil and 1 or seed)
end

local function pointInTarget(tg, x, y)
  return zoneDistance(tg, x, y) <= 0
end

--- sp:scatter(target, count, spec [, rng]) -> ids.
--- rng: an rng stream from sunvox/rng.lua, or a seed; else spec.seed; else 1. Same seed, same placement.
--- Plane: target is a rectangle { x, y, w, h }, a circle { x, y, radius }, a polygon { points }, or a zone id.
--- spec.minSpacing keeps scattered points apart (bounded attempts: spec.attempts per point, default 30;
--- a point that finds no free spot is skipped, so fewer than count ids may come back).
--- Graph: target is a node id or a list of node ids; emitters are spread over them at random.
--- spec: emitter fields (gain, priority, targets, callbacks...), prefix (id prefix, "scatter"), onCreate(id, entry).
function Space:scatter(target, count, spec, rng)
  local fn = "space:scatter"
  intArg(count, fn, "count", 0, nil)
  if spec == nil then spec = {} end
  tableArg(spec, "spec", fn, 2)
  unknownKeys(spec, SCATTER_KEYS, "spec", fn, 2)
  fnArg(spec.onCreate, "onCreate", fn, 2)
  local prefix = spec.prefix == nil and "scatter" or spec.prefix
  if type(prefix) ~= "string" then error(fn .. ": prefix must be a string", 2) end
  local r = makeRng(rng, spec.seed, fn)
  local ids = {}
  local base = {}
  for k, v in pairs(spec) do
    if EMITTER_KEYS[k] and k ~= "node" and k ~= "x" and k ~= "y" then base[k] = v end
  end
  local function freshId()
    local n = 1
    while true do
      local id = prefix .. n
      if not self.emitters[id] then return id end
      n = n + 1
    end
  end
  if self.mode == "graph" then
    local nodes
    if type(target) == "string" then nodes = { target }
    elseif type(target) == "table" then nodes = target
    else error(fn .. ": target must be a node id or a list of node ids", 2) end
    if #nodes == 0 then error(fn .. ": target list is empty", 2) end
    for _, n in ipairs(nodes) do nodeOf(self, n, fn) end
    for _ = 1, count do
      local n = nodes[math.min(#nodes, math.floor(r:float() * #nodes) + 1)]
      local id = freshId()
      local es = copyTable(base)
      es.node = n
      self:addEmitter(id, es)
      ids[#ids + 1] = id
      if spec.onCreate then spec.onCreate(id, { node = n }) end
    end
    return ids
  end
  -- plane
  local shape
  if type(target) == "string" then
    local z = self.zones[target]
    if not z then error(fn .. ": no zone named " .. show(target), 2) end
    shape = z
  elseif type(target) == "table" then
    shape = {}
    readShape(shape, target, fn, false)
  else
    error(fn .. ": target must be an area table or a zone id", 2)
  end
  local minx, miny, maxx, maxy
  if shape.shape == "rect" then
    minx, miny, maxx, maxy = shape.x, shape.y, shape.x + shape.w, shape.y + shape.h
  elseif shape.shape == "circle" then
    minx, miny, maxx, maxy = shape.x - shape.radius, shape.y - shape.radius, shape.x + shape.radius, shape.y + shape.radius
  else
    minx, miny, maxx, maxy = HUGE, HUGE, -HUGE, -HUGE
    for _, p in ipairs(shape.points) do
      minx, miny = math.min(minx, p.x), math.min(miny, p.y)
      maxx, maxy = math.max(maxx, p.x), math.max(maxy, p.y)
    end
  end
  local spacing = spec.minSpacing == nil and 0 or rangeArg(spec.minSpacing, fn, "minSpacing", 0, nil, 2)
  local attempts = spec.attempts == nil and 30 or intArg(spec.attempts, fn, "attempts", 1, nil, 2)
  local placed = {}
  for _ = 1, count do
    local tries = spacing > 0 and attempts or (shape.shape == "rect" and 1 or attempts)
    local px, py
    for _ = 1, tries do
      local x = minx + r:float() * (maxx - minx)
      local y = miny + r:float() * (maxy - miny)
      if pointInTarget(shape, x, y) then
        local ok = true
        if spacing > 0 then
          for _, q in ipairs(placed) do
            if (q[1] - x) ^ 2 + (q[2] - y) ^ 2 < spacing * spacing then ok = false; break end
          end
        end
        if ok then px, py = x, y; break end
      end
    end
    if px then
      placed[#placed + 1] = { px, py }
      local id = freshId()
      local es = copyTable(base)
      es.x, es.y = px, py
      self:addEmitter(id, es)
      ids[#ids + 1] = id
      if spec.onCreate then spec.onCreate(id, { x = px, y = py }) end
    end
  end
  return ids
end

space.Space = Space
return space

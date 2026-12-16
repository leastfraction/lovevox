--- Seeded random streams for lovevox (F4), ported from Fail Better's SplitMix64 streams.
--- require("sunvox.rng") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.rng") attaches to require("lib.sunvox") instead.
--
-- Same seed -> same sequence on every platform. A child stream depends only on its parent's ORIGINAL seed and
-- its name, never on draws made so far, so adding a stream does not shift the others. Give each voice or walk
-- its own child stream.
-- Nothing here calls math.random.
--
-- Error levels: error() in a public body uses level 2; a helper called from a public body raises at 3. The
-- shared sunvox._args helpers get level 3 from a public body and one more per helper frame. No tail calls
-- into helpers.

local ffi = require("ffi")
local bit = require("bit")

local rng = {}
local Stream = {}
Stream.__index = Stream
local Walk = {}
Walk.__index = Walk

local U64 = ffi.typeof("uint64_t")
local GOLDEN = 0x9E3779B97F4A7C15ULL
local M1 = 0xBF58476D1CE4E5B9ULL
local M2 = 0x94D049BB133111EBULL
local INV53 = 1 / 9007199254740992
local HUGE = math.huge
local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end
local function show(v)
  if type(v) == "string" then return "'" .. v .. "'" end
  if type(v) == "number" then return tostring(v) end
  return type(v)
end

-- sunvox._args is looked up lazily so rng.lua works wherever it is loaded from.
local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.rng$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local finiteArg, rangeArg, intArg = A.finiteArg, A.rangeArg, A.intArg

local function mix(z)
  z = bit.bxor(z, bit.rshift(z, 30)) * M1
  z = bit.bxor(z, bit.rshift(z, 27)) * M2
  return bit.bxor(z, bit.rshift(z, 31))
end

-- FNV-1a 64 of a string.
local function hash(s)
  local h = 0xcbf29ce484222325ULL
  for i = 1, #s do h = bit.bxor(h, U64(s:byte(i))) * 0x100000001b3ULL end
  return h
end

-- ---------------------------------------------------------------------------------------------------------
-- Seeds
-- ---------------------------------------------------------------------------------------------------------
--- 32-bit seed -> "A3F0-9C21".
function rng.formatSeed(n)
  intArg(n, "rng.formatSeed", "seed", 0, 4294967295)
  local h = ("%08X"):format(n)
  return h:sub(1, 4) .. "-" .. h:sub(5, 8)
end

--- Seed text -> integer, or nil, err. Separators are ignored; 1..8 hex digits.
function rng.parseSeed(s)
  if type(s) ~= "string" then return nil, "rng.parseSeed: seed must be a string like 'A3F0-9C21', got " .. type(s) end
  local h = s:upper():gsub("[%s%-_:%.]", "")
  if #h == 0 or #h > 8 or h:find("[^0-9A-F]") then
    return nil, ("rng.parseSeed: '%s' is not a seed (1..8 hex digits, e.g. 'A3F0-9C21')"):format(s)
  end
  return tonumber(h, 16)
end

--- A fresh 32-bit seed from the clock. Only for picking a seed, never inside a replayable path.
function rng.freshSeed()
  local t = os.time()
  local lv = rawget(_G, "love")
  local ok, timer = pcall(function() return lv and lv.timer and lv.timer.getTime() end)
  local f = (ok and timer) and timer or os.clock()
  local v = mix(U64(t) * 1000003ULL + U64(math.floor(f * 1e6) % 2 ^ 40))
  return tonumber(bit.band(v, 0xFFFFFFFFULL))
end

-- ---------------------------------------------------------------------------------------------------------
-- Streams
-- ---------------------------------------------------------------------------------------------------------
local function newStreamFrom(seed0, seed, name)
  return setmetatable({ seed0 = seed0, s = seed0, seed = seed, name = name, _rngStream = Stream }, Stream)
end

--- rng.newStream(seed) -> Stream. seed: integer 0..4294967295 or a seed string "A3F0-9C21".
function rng.newStream(seed)
  local n
  if type(seed) == "string" then
    local v, err = rng.parseSeed(seed)
    if not v then error("rng.newStream: " .. (err:gsub("^rng%.parseSeed: ", "")), 2) end
    n = v
  else
    n = intArg(seed, "rng.newStream", "seed", 0, 4294967295)
  end
  return newStreamFrom(U64(n), n, nil)
end

local function isStream(s) return type(s) == "table" and s._rngStream == Stream end
local function checkStream(s, fn)
  if not isStream(s) then error(fn .. ": stream must be an rng stream", 3) end
end

--- A child stream named `name` (non-empty string or integer).
function Stream:child(name)
  if not ((type(name) == "string" and #name > 0) or (type(name) == "number" and isFinite(name))) then
    error("stream:child: name must be a non-empty string or a number, got " .. show(name), 2)
  end
  local c = newStreamFrom(mix(bit.bxor(self.seed0, hash(tostring(name)))), self.seed, name)
  return c
end

--- The next raw 64-bit value (internal; used by tests for the reference vector).
function Stream:_nextRaw()
  self.s = self.s + GOLDEN
  return mix(self.s)
end

function Stream:float() return tonumber(bit.rshift(self:_nextRaw(), 11)) * INV53 end

function Stream:range(a, b)
  finiteArg(a, "stream:range", "a")
  finiteArg(b, "stream:range", "b")
  if a > b then error(("stream:range: a must be <= b, got %s and %s"):format(tostring(a), tostring(b)), 2) end
  return a + (b - a) * self:float()
end

--- Integer a..b inclusive; int(n) = 1..n.
function Stream:int(a, b)
  local single = b == nil
  if single then a, b = 1, a end
  intArg(a, "stream:int", "a")
  intArg(b, "stream:int", "b")
  if a > b then
    if single then error(("stream:int(n): n must be an integer >= 1, got %s"):format(tostring(b)), 2) end
    error(("stream:int: a must be <= b, got %s and %s"):format(tostring(a), tostring(b)), 2)
  end
  return a + math.floor(self:float() * (b - a + 1))
end

--- True with probability p. Always consumes one draw, even for p 0 or 1.
function Stream:chance(p)
  rangeArg(p, "stream:chance", "p", 0, 1)
  return self:float() < p
end

function Stream:pick(list)
  if type(list) ~= "table" or #list == 0 then error("stream:pick: list must be a non-empty array", 2) end
  return list[self:int(1, #list)]
end

--- Shuffle in place (Fisher-Yates) and return the list.
function Stream:shuffle(list)
  if type(list) ~= "table" then error("stream:shuffle: list must be an array", 2) end
  for i = #list, 2, -1 do
    local j = self:int(1, i)
    list[i], list[j] = list[j], list[i]
  end
  return list
end

--- Weighted pick: items with a numeric field `key` (default "weight", missing = 1). All weights 0 -> nil.
function Stream:weighted(list, key)
  if type(list) ~= "table" or #list == 0 then error("stream:weighted: list must be a non-empty array", 2) end
  key = key or "weight"
  local total = 0
  for i, v in ipairs(list) do
    local w = v[key]
    if w == nil then w = 1 end
    if not isFinite(w) or w < 0 then
      error(("stream:weighted: item %d: %s must be a number >= 0, got %s"):format(i, tostring(key), show(w)), 2)
    end
    total = total + w
  end
  if total <= 0 then return nil end
  local x = self:float() * total
  for _, v in ipairs(list) do
    local w = v[key]
    if w == nil then w = 1 end
    x = x - w
    if x < 0 and w > 0 then return v end
  end
  for i = #list, 1, -1 do
    local w = list[i][key]
    if (w == nil and 1 or w) > 0 then return list[i] end
  end
  return nil
end

--- Back to the seed: the same draws again.
function Stream:reset()
  self.s = self.seed0
  return self
end

--- 16 hex digits of the 64-bit state.
function Stream:getState()
  return ("%016X"):format(self.s)
end

function Stream:setState(state)
  if type(state) ~= "string" or #state ~= 16 or state:find("[^0-9a-fA-F]") then
    error("stream:setState: state must be 16 hex digits, as returned by getState(), got " .. show(state), 2)
  end
  -- tonumber loses precision above 2^53: parse the hex digits exactly
  local v = U64(0)
  for i = 1, 16 do v = v * 16 + U64(tonumber(state:sub(i, i), 16)) end
  self.s = v
  return self
end

--- 32-bit seed of the root stream (a child reports its parent's seed; its name is stream.name).
function Stream:getSeed() return self.seed end

--- function() -> float drawing from this stream; pass as rhythm spec.rng.
function Stream:toFunction()
  return function() return self:float() end
end

-- ---------------------------------------------------------------------------------------------------------
-- Walks
-- ---------------------------------------------------------------------------------------------------------
local DEFAULT_MOVES = { [-2] = 1, [-1] = 3, [0] = 1, [1] = 3, [2] = 1 }
local EDGES = { reflect = true, clamp = true, wrap = true }
local WALK_KEYS = { start = true, min = true, max = true, moves = true, edge = true }

--- rng.newWalk(stream, opts) -> Walk. walk:reset() also resets that stream, so give each walk its own child stream.
function rng.newWalk(stream, opts)
  local fn = "rng.newWalk"
  if not isStream(stream) then
    error(fn .. ": stream must be an rng stream", 2)
  end
  opts = opts or {}
  if type(opts) ~= "table" then error(fn .. ": opts must be a table", 2) end
  local unknown = {}
  for k in pairs(opts) do if not WALK_KEYS[k] then unknown[#unknown + 1] = tostring(k) end end
  if #unknown > 0 then
    table.sort(unknown)
    error(("%s: unknown opts key '%s'. Valid keys: start, min, max, moves, edge"):format(fn, unknown[1]), 2)
  end
  if opts.min == nil or opts.max == nil then error(fn .. ": opts.min and opts.max are required", 2) end
  local lo = intArg(opts.min, fn, "min")
  local hi = intArg(opts.max, fn, "max")
  if lo > hi then error(("%s: min must be <= max, got %d and %d"):format(fn, lo, hi), 2) end
  local start = opts.start == nil and 1 or intArg(opts.start, fn, "start")
  if start < lo or start > hi then
    error(("%s: start must be within min..max (%d..%d), got %d"):format(fn, lo, hi, start), 2)
  end
  local edge = opts.edge == nil and "reflect" or opts.edge
  if not EDGES[edge] then
    error(("%s: bad edge %s. Valid: 'reflect', 'clamp', 'wrap'"):format(fn, show(edge)), 2)
  end
  local moves = {}
  local src = opts.moves == nil and DEFAULT_MOVES or opts.moves
  if type(src) ~= "table" then error(fn .. ": moves must be a table of [step] = weight", 2) end
  local total = 0
  for k, w in pairs(src) do
    if type(k) ~= "number" or k ~= math.floor(k) or not isFinite(k) then
      error(fn .. ": moves keys must be integer step sizes, got " .. show(k), 2)
    end
    if not isFinite(w) or w < 0 then
      error(("rng.newWalk: moves[%d] must be a weight >= 0, got %s"):format(k, show(w)), 2)
    end
    moves[#moves + 1] = { step = k, weight = w }
    total = total + w
  end
  if total <= 0 then error(fn .. ": moves must have at least one weight > 0", 2) end
  table.sort(moves, function(a, b) return a.step < b.step end)
  return setmetatable({ stream = stream, lo = lo, hi = hi, start = start, value = start, edge = edge,
    moves = moves, total = total }, Walk)
end

local function applyEdge(w, v)
  local lo, hi = w.lo, w.hi
  if v >= lo and v <= hi then return v end
  if w.edge == "clamp" then return math.max(lo, math.min(hi, v)) end
  local span = hi - lo
  if w.edge == "wrap" then return lo + (v - lo) % (span + 1) end
  -- reflect: bounce off the edges
  if span == 0 then return lo end
  local period = 2 * span
  local x = (v - lo) % period
  if x > span then x = period - x end
  return lo + x
end

--- Move, apply the edge rule, return the new value.
function Walk:next()
  local x = self.stream:float() * self.total
  local step = self.moves[#self.moves].step
  for _, m in ipairs(self.moves) do
    x = x - m.weight
    if x < 0 and m.weight > 0 then step = m.step; break end
  end
  self.value = applyEdge(self, self.value + step)
  return self.value
end

function Walk:get() return self.value end

--- Back to the start value, and back to the start of its stream.
function Walk:reset()
  self.value = self.start
  self.stream:reset()
  return self
end

--- function(stepIndex, loopCount) -> note, for rhythm spec.note: scale:getNote(walk:next()).
function Walk:makeNoteFunction(scale)
  if type(scale) ~= "table" or type(scale.getNote) ~= "function" then
    error("walk:makeNoteFunction: scale must be a music scale", 2)
  end
  return function() return scale:getNote(self:next()) end
end

--- A random degree in fromDegree..toDegree (defaults 1..scale.size).
function rng.pickDegree(stream, scale, fromDegree, toDegree)
  checkStream(stream, "rng.pickDegree")
  if type(scale) ~= "table" or type(scale.size) ~= "number" then error("rng.pickDegree: scale must be a music scale", 2) end
  local a = fromDegree == nil and 1 or intArg(fromDegree, "rng.pickDegree", "fromDegree")
  local b = toDegree == nil and scale.size or intArg(toDegree, "rng.pickDegree", "toDegree")
  if a > b then error(("rng.pickDegree: fromDegree must be <= toDegree, got %d and %d"):format(a, b), 2) end
  return stream:int(a, b)
end

return rng

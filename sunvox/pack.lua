--- Data packs for lovevox (D4): sound design as plain data files (Lua tables first, JSON too), with a
--- sandboxed loader, a validator that reports every problem with its path, and hot reload on save.
--- require("sunvox.pack") from the repo root. A vendored copy loaded as require("lib.sunvox.pack")
--- attaches to require("lib.sunvox") instead.
--
-- A pack is a table (a Lua file that returns it, or a JSON file):
--   version = 1                                   (required)
--   meta = { name =, author =, description = }    (optional)
--   project = "file.sunvox"  or  graph = { modules =, routes =, ctls =, scaled = }   (optional, not both)
--   buses = { [name] = def }, ducks = { def, ... } or { [name] = def }               (sunvox.buses)
--   macros = { [name] = { min =, max =, value =, smooth =, targets = { target, ... } } },
--   lfos = { [name] = opts }, envelopes = { [name] = opts }                         (sunvox.macros)
--   elements = { [name] = def }, cues = { [name] = def }                            (sunvox.cues)
--   snapshots = { [name] = snapshot table or snapshot.toString text }
-- A macro target in a pack names its controller without a project: { module =, ctl =, from =, to =, ... };
-- the pack fills in the project when it applies. An element scale is data too: scale = { root = "C4",
-- kind = "minor" }.
--
-- Safety. By default a Lua pack runs in an empty environment: no os, io, require or other globals, and no
-- bytecode. The returned table is walked and functions, userdata, cycles and nesting deeper than 32 levels
-- are refused, so a pack is plain data. trusted = true skips the sandbox and the data walk, for packs you
-- wrote yourself that carry fn cue steps, fn or shader macro targets, or scale objects.
--
-- Hot reload. p:watch(interval) polls the file's modification time and size. When they change, the new file
-- is read, parsed and validated before anything live is touched. If it is broken, the previous pack keeps
-- running and p:onError gets the issues. If it is valid, definitions are replaced: elements and cues (removed
-- ones dropped, running cues keep their old definition), bus gain, mute, solo, budget and priority, ducks,
-- and macros, LFOs and envelopes (current macro values kept). The project, the graph and bus topology are
-- never changed by a reload; if they changed in the file, the reload reports a "warn" that a restart is
-- needed.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. Loading and validation failures
-- are returned, never raised: nil, issues, where issues is a list of { path =, message =, severity = }.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.pack$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local music = require(parentName .. ".music")
local snapshotMod = require(parentName .. ".snapshot")
local macrosMod = require(parentName .. ".macros")
local cuesMod = require(parentName .. ".cues")
local busesMod = require(parentName .. ".buses")

local pack = {}
local Pack = {}
Pack.__index = Pack

local HUGE = math.huge
local MAX_DEPTH = 32
local floor = math.floor

local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end
local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end
local function strip(e) return tostring(e):gsub("^.-:%d+: ", "") end

local function sortedList(set)
  local ks = {}
  for k in pairs(set) do ks[#ks + 1] = tostring(k) end
  table.sort(ks)
  return table.concat(ks, ", ")
end

local function sortedNames(t)
  local out = {}
  for k in pairs(t) do out[#out + 1] = k end
  table.sort(out, function(a, b) return tostring(a) < tostring(b) end)
  return out
end

local function isArray(t)
  if type(t) ~= "table" then return false end
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n == #t
end

local function isTrustedObject(v)
  if type(v) ~= "table" or getmetatable(v) == nil then return false end
  if type(v.getNote) == "function" then return true end
  if type(v.module) == "function" and type(v.ctlIndex) == "function" then return true end
  return false
end

local function copy(v, seen)
  if type(v) ~= "table" then return v end
  if isTrustedObject(v) then return v end
  seen = seen or {}
  if seen[v] then return seen[v] end
  local out = {}
  seen[v] = out
  for k, x in pairs(v) do out[copy(k, seen)] = copy(x, seen) end
  return out
end

local function deepEqual(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  for k, v in pairs(a) do if not deepEqual(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function isProject(p) return type(p) == "table" and type(p.module) == "function" and type(p.ctlIndex) == "function" end

-- issues ---------------------------------------------------------------------------------------------------
local function issue(list, path, message, severity)
  list[#list + 1] = { path = path, message = message, severity = severity or "error" }
end

local function hasErrors(list)
  for _, i in ipairs(list) do if i.severity == "error" then return true end end
  return false
end

--- pack.formatIssues(issues) -> text, one line per issue: "severity path: message".
function pack.formatIssues(issues)
  local out = {}
  for _, i in ipairs(issues or {}) do
    out[#out + 1] = ("%s %s: %s"):format(i.severity or "error", i.path ~= "" and i.path or "pack", i.message)
  end
  return table.concat(out, "\n")
end

-- JSON -----------------------------------------------------------------------------------------------------
local function utf8(cp)
  if cp < 0x80 then return string.char(cp) end
  if cp < 0x800 then return string.char(0xC0 + floor(cp / 0x40), 0x80 + cp % 0x40) end
  if cp < 0x10000 then
    return string.char(0xE0 + floor(cp / 0x1000), 0x80 + floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
  end
  return string.char(0xF0 + floor(cp / 0x40000), 0x80 + floor(cp / 0x1000) % 0x40, 0x80 + floor(cp / 0x40) % 0x40,
    0x80 + cp % 0x40)
end

local ESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

--- pack.decodeJson(str) -> value, or nil, err. A pure-Lua JSON decoder (RFC 8259): objects, arrays, strings
--- with escapes and \uXXXX (surrogate pairs become UTF-8), numbers, true, false and null. A JSON null is
--- nil, so it cannot be told from a missing key. Errors name the line and column.
function pack.decodeJson(str)
  if type(str) ~= "string" then return nil, "json: input must be a string, got " .. type(str) end
  local pos, n = 1, #str
  local function fail(msg, at)
    at = at or pos
    local line, col = 1, 1
    for i = 1, at - 1 do
      if str:byte(i) == 10 then line, col = line + 1, 1 else col = col + 1 end
    end
    error({ json = ("json: line %d, column %d: %s"):format(line, col, msg) }, 0)
  end
  local function skip()
    while pos <= n do
      local b = str:byte(pos)
      if b == 32 or b == 9 or b == 10 or b == 13 then pos = pos + 1 else break end
    end
  end
  local function hex4(at)
    local h = str:sub(pos, pos + 3)
    if #h < 4 or h:find("%X") then fail("bad \\u escape (four hex digits expected)", at) end
    pos = pos + 4
    return tonumber(h, 16)
  end
  local parseValue
  local function parseString()
    local start = pos
    pos = pos + 1
    local out, chunk = {}, pos
    while true do
      if pos > n then fail("unterminated string", start) end
      local b = str:byte(pos)
      if b == 34 then
        out[#out + 1] = str:sub(chunk, pos - 1)
        pos = pos + 1
        return table.concat(out)
      elseif b == 92 then
        out[#out + 1] = str:sub(chunk, pos - 1)
        local e = str:sub(pos + 1, pos + 1)
        if ESCAPES[e] then
          out[#out + 1] = ESCAPES[e]
          pos = pos + 2
        elseif e == "u" then
          local at = pos
          pos = pos + 2
          local cp = hex4(at)
          if cp >= 0xD800 and cp <= 0xDBFF then
            if str:sub(pos, pos + 1) ~= "\\u" then fail("lone high surrogate in \\u escape", at) end
            pos = pos + 2
            local lo = hex4(at)
            if lo < 0xDC00 or lo > 0xDFFF then fail("high surrogate not followed by a low surrogate", at) end
            cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
          elseif cp >= 0xDC00 and cp <= 0xDFFF then
            fail("lone low surrogate in \\u escape", at)
          end
          out[#out + 1] = utf8(cp)
        else
          fail("bad escape \\" .. e, pos)
        end
        chunk = pos
      elseif b < 32 then
        fail("control character in string (escape it)", pos)
      else
        pos = pos + 1
      end
    end
  end
  local function parseNumber()
    local s = str:sub(pos):match("^%-?%d+%.?%d*[eE]?[%+%-]?%d*")
    local full = str:sub(pos):match("^[^%s,%]%}%:]*%f[%s,%]%}%:]") or str:sub(pos)
    local ok = s and s:match("^%-?%d+$") or (s and s:match("^%-?%d+%.%d+$")) or (s and s:match("^%-?%d+[eE][%+%-]?%d+$"))
      or (s and s:match("^%-?%d+%.%d+[eE][%+%-]?%d+$"))
    if not ok or (s:match("^%-?0%d")) then fail("bad number " .. show(full)) end
    pos = pos + #s
    local v = tonumber(s)
    if not v or v ~= v or v == HUGE or v == -HUGE then fail("number out of range " .. show(s)) end
    return v
  end
  local function parseArray(depth)
    pos = pos + 1
    local out = {}
    skip()
    if str:byte(pos) == 93 then pos = pos + 1; return out end
    while true do
      out[#out + 1] = parseValue(depth + 1)
      skip()
      local b = str:byte(pos)
      if b == 93 then pos = pos + 1; return out end
      if b ~= 44 then fail("expected ',' or ']' in array") end
      pos = pos + 1
      skip()
    end
  end
  local function parseObject(depth)
    pos = pos + 1
    local out = {}
    skip()
    if str:byte(pos) == 125 then pos = pos + 1; return out end
    while true do
      if str:byte(pos) ~= 34 then fail("expected a string key in object") end
      local k = parseString()
      skip()
      if str:byte(pos) ~= 58 then fail("expected ':' after object key") end
      pos = pos + 1
      skip()
      local v = parseValue(depth + 1)
      if v ~= nil then out[k] = v end
      skip()
      local b = str:byte(pos)
      if b == 125 then pos = pos + 1; return out end
      if b ~= 44 then fail("expected ',' or '}' in object") end
      pos = pos + 1
      skip()
    end
  end
  parseValue = function(depth)
    if depth > 64 then fail("nesting deeper than 64") end
    skip()
    if pos > n then fail("unexpected end of input") end
    local b = str:byte(pos)
    if b == 123 then return parseObject(depth) end
    if b == 91 then return parseArray(depth) end
    if b == 34 then return parseString() end
    if b == 45 or (b >= 48 and b <= 57) then return parseNumber() end
    if str:sub(pos, pos + 3) == "true" then pos = pos + 4; return true end
    if str:sub(pos, pos + 4) == "false" then pos = pos + 5; return false end
    if str:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil end
    fail("unexpected character " .. show(str:sub(pos, pos)))
  end
  if str:sub(1, 3) == "\239\187\191" then pos = 4 end
  local ok, v = pcall(parseValue, 0)
  if not ok then
    if type(v) == "table" and v.json then return nil, v.json end
    return nil, "json: " .. tostring(v)
  end
  skip()
  if pos <= n then
    local ok2, e = pcall(fail, "unexpected text after the JSON value")
    return nil, e.json
  end
  return v
end

-- Lua ------------------------------------------------------------------------------------------------------
-- Walk a loaded table: only plain data, no cycles, no deep nesting.
local function walkData(v, path, depth, stack, issues)
  local t = type(v)
  if t == "number" then
    if v ~= v then issue(issues, path, "NaN is not allowed in a pack") end
    return
  end
  if t == "string" or t == "boolean" then return end
  if t ~= "table" then
    issue(issues, path, "a pack holds plain data only; found a " .. t)
    return
  end
  if stack[v] then issue(issues, path, "cycle: this table contains itself"); return end
  if depth > MAX_DEPTH then issue(issues, path, "nesting deeper than " .. MAX_DEPTH .. " levels"); return end
  if getmetatable(v) ~= nil and not (type(v.getNote) == "function") then
    -- a metatable can hide behaviour; plain data has none
    issue(issues, path, "tables in a pack must have no metatable")
    return
  end
  stack[v] = true
  for k, x in pairs(v) do
    local kt = type(k)
    local kp
    if kt == "string" then kp = path == "" and k or (path .. "." .. k)
    elseif kt == "number" then kp = path .. "[" .. tostring(k) .. "]"
    else kp = path .. "[?]" end
    if kt ~= "string" and kt ~= "number" then
      issue(issues, kp, "keys must be strings or numbers, found a " .. kt)
    else
      walkData(x, kp, depth + 1, stack, issues)
    end
  end
  stack[v] = nil
end

local function optsTable(opts, fn)
  if opts == nil then return {} end
  if type(opts) ~= "table" then error(fn .. ": opts must be a table, got " .. type(opts), 3) end
  return opts
end

--- pack.parseLua(str [, opts]) -> data, issues, or nil, issues. Runs a Lua pack (source that returns a table)
--- in an empty environment: no globals at all, and bytecode (a leading 0x1B) is refused. The result must be
--- plain data: no functions, userdata, metatables, cycles or nesting deeper than 32. opts.trusted = true runs
--- the chunk as ordinary Lua code instead and accepts functions, userdata and objects in the result.
--- opts.name names the chunk in error messages.
function pack.parseLua(str, opts)
  local fn = "pack.parseLua"
  opts = optsTable(opts, fn)
  if type(str) ~= "string" then return nil, { { path = "", message = "source must be a string", severity = "error" } } end
  local issues = {}
  local src = str
  if src:sub(1, 3) == "\239\187\191" then src = src:sub(4) end
  if src:byte(1) == 0x1B then
    issue(issues, "", "compiled Lua bytecode is not allowed; save the pack as source text")
    return nil, issues
  end
  local chunk, perr = loadstring(src, opts.name or "@pack")
  if not chunk then
    issue(issues, "", "Lua syntax error: " .. tostring(perr))
    return nil, issues
  end
  if not opts.trusted then setfenv(chunk, {}) end
  local ok, v = pcall(chunk)
  if not ok then
    issue(issues, "", "Lua error while running the pack: " .. tostring(v))
    return nil, issues
  end
  if type(v) ~= "table" then
    issue(issues, "", "the pack must return a table, got " .. type(v))
    return nil, issues
  end
  if not opts.trusted then
    walkData(v, "", 1, {}, issues)
    if hasErrors(issues) then return nil, issues end
  end
  return v, issues
end

-- files ----------------------------------------------------------------------------------------------------
local function loveFs()
  local l = rawget(_G, "love")
  if l and l.filesystem and l.filesystem.read then return l.filesystem end
  return nil
end

local function readPath(path)
  local fs = loveFs()
  if fs and fs.getInfo(path, "file") then
    local s, err = fs.read(path)
    if s then return s end
    return nil, tostring(err)
  end
  local f, err = io.open(path, "rb")
  if not f then
    if fs then
      local s = fs.read(path)
      if s then return s end
    end
    return nil, tostring(err)
  end
  local s = f:read("*a")
  f:close()
  return s
end

local function statPath(path)
  local fs = loveFs()
  if fs then
    local info = fs.getInfo(path)
    if info then return info.modtime or 0, info.size or 0 end
  end
  -- plain Lua: the size from reading, and a change stamp from content is not available; use size only
  local f = io.open(path, "rb")
  if not f then return nil end
  local size = f:seek("end")
  f:close()
  local mt = 0
  local pok, lfs = pcall(require, "lfs")
  if pok and type(lfs) == "table" and lfs.attributes then
    mt = lfs.attributes(path, "modification") or 0
  end
  return mt, size
end

local function formatOf(path, opts)
  if opts.format ~= nil then
    if opts.format ~= "lua" and opts.format ~= "json" then
      return nil, "opts.format must be \"lua\" or \"json\", got " .. show(opts.format)
    end
    return opts.format
  end
  if type(path) == "string" and path:lower():match("%.json$") then return "json" end
  return "lua"
end

local function decodeJsonWith(str, opts)
  local j = opts.json
  if j == nil then return pack.decodeJson(str) end
  local f = j
  if type(j) == "table" then f = j.decode end
  if type(f) ~= "function" then return nil, "opts.json must be a function or a table with a decode function" end
  local ok, v, err = pcall(f, str)
  if not ok then return nil, "opts.json decoder failed: " .. tostring(v) end
  if type(v) ~= "table" then return nil, "opts.json decoder: " .. tostring(err or ("expected a table, got " .. type(v))) end
  return v
end

--- pack.loadFile(path [, opts]) -> data, issues, or nil, issues. Reads a pack file (love.filesystem first,
--- then io.open) and parses it: .json as JSON, anything else as Lua, or opts.format = "lua" | "json".
--- opts.read(path) -> contents, err replaces the file reading. opts.trusted and opts.json as elsewhere.
function pack.loadFile(path, opts)
  local fn = "pack.loadFile"
  opts = optsTable(opts, fn)
  if type(path) ~= "string" then error(fn .. ": path must be a string, got " .. type(path), 2) end
  local issues = {}
  local fmt, ferr = formatOf(path, opts)
  if not fmt then issue(issues, "", ferr); return nil, issues end
  local src, rerr
  if opts.read then src, rerr = opts.read(path) else src, rerr = readPath(path) end
  if type(src) ~= "string" then
    issue(issues, "", "could not read " .. path .. (rerr and (": " .. tostring(rerr)) or ""))
    return nil, issues
  end
  if fmt == "json" then
    local v, err = decodeJsonWith(src, opts)
    if not v then issue(issues, "", tostring(err)); return nil, issues end
    if not opts.trusted then
      walkData(v, "", 1, {}, issues)
      if hasErrors(issues) then return nil, issues end
    end
    return v, issues
  end
  local o = { trusted = opts.trusted, name = "@" .. path }
  return pack.parseLua(src, o)
end


-- validation -----------------------------------------------------------------------------------------------
local TOP_KEYS = { version = true, meta = true, project = true, graph = true, buses = true, ducks = true,
  macros = true, lfos = true, envelopes = true, elements = true, cues = true, snapshots = true }
local META_KEYS = { name = true, author = true, description = true }
local GRAPH_KEYS = { modules = true, routes = true, connections = true, ctls = true, scaled = true }
local BUS_KEYS = { module = true, build = true, from = true, to = true, name = true, gain = true, mute = true,
  solo = true, priority = true, budget = true, ctl = true, x = true, y = true }
local DUCK_KEYS = { source = true, targets = true, target = true, amount = true, depth = true, attack = true,
  hold = true, release = true, mode = true, threshold = true, compressor = true, slope = true,
  peakMode = true, enabled = true, knee = true }
local DT_KEYS = { bus = true, module = true, ctl = true, amount = true }
local MACRO_KEYS = { min = true, max = true, value = true, smooth = true, targets = true }
local MAP_KEYS = { from = true, to = true, curve = true, range = true }
local MT_KIND = {
  ctl = { module = true, ctl = true, unit = true, via = true, proj = true },
  shader = { shader = true, uniform = true },
  fn = { fn = true },
  macro = { macro = true },
}
local LFO_KEYS = { target = true, wave = true, rate = true, sync = true, depth = true, offset = true, phase = true,
  bipolar = true, mode = true, enabled = true }
local ENV_KEYS = { target = true, attack = true, decay = true, sustain = true, release = true, curve = true,
  depth = true, mode = true, enabled = true }
local SOUND_KEYS = { module = true, note = true, freq = true, degree = true, scale = true, vel = true,
  duration = true, durationBeats = true, jitter = true, panCtl = true, proj = true }
local ELEMENT_KEYS = { chance = true, cooldown = true, voices = true, steal = true, variants = true, pick = true,
  bus = true, priority = true }
for k in pairs(SOUND_KEYS) do ELEMENT_KEYS[k] = true end
local VARIANT_KEYS = { weight = true }
for k in pairs(SOUND_KEYS) do VARIANT_KEYS[k] = true end
local JITTER_KEYS = { pitch = true, vel = true, pan = true }
local SCALE_KEYS = { root = true, kind = true }
local CUE_KEYS = { steps = true, quant = true, cooldown = true, chance = true }
local STEP_KINDS = { "element", "cue", "macro", "ctl", "emit", "stop", "fn" }
local STEP_KEYS = { at = true, atBeats = true, quant = true, fade = true, element = true, cue = true, params = true,
  macro = true, to = true, seconds = true, curve = true, module = true, ctl = true, value = true, ramp = true,
  back = true, hold = true, scaled = true, from = true, emit = true, data = true, stop = true, fn = true,
  proj = true, note = true, freq = true, degree = true, vel = true, duration = true, durationBeats = true }
local SNAP_KEYS = { version = true, modules = true }
local WAVES = { sine = true, triangle = true, saw = true, square = true, random = true }
local BUILD_TYPES = { Amplifier = true, EQ = true, ["Filter Pro"] = true, Compressor = true }

local function joinPath(p, k)
  if type(k) == "number" then return p .. "[" .. k .. "]" end
  return p == "" and tostring(k) or (p .. "." .. tostring(k))
end

local V = {}
V.__index = V

function V:err(path, msg) issue(self.issues, path, msg, "error") end
function V:warn(path, msg) issue(self.issues, path, msg, "warn") end

function V:keys(t, allowed, path)
  for _, k in ipairs(sortedNames(t)) do
    if not allowed[k] then
      self:err(joinPath(path, k), "unknown key " .. show(k) .. ". Valid keys: " .. sortedList(allowed))
    end
  end
end

function V:isTable(t, path, what)
  if type(t) ~= "table" then self:err(path, (what or "value") .. " must be a table, got " .. type(t)); return false end
  return true
end

function V:num(v, path, lo, hi, what)
  if v == nil then return true end
  if not isFinite(v) then self:err(path, (what or "value") .. " must be a finite number, got " .. show(v)); return false end
  if lo and v < lo then self:err(path, (what or "value") .. " must be >= " .. lo .. ", got " .. v); return false end
  if hi and v > hi then self:err(path, (what or "value") .. " must be <= " .. hi .. ", got " .. v); return false end
  return true
end

function V:int(v, path, lo, hi)
  if v == nil then return true end
  if not isFinite(v) or v ~= floor(v) then self:err(path, "must be a whole number, got " .. show(v)); return false end
  return self:num(v, path, lo, hi)
end

function V:bool(v, path)
  if v ~= nil and type(v) ~= "boolean" then self:err(path, "must be true or false, got " .. show(v)); return false end
  return true
end

function V:str(v, path, what)
  if type(v) ~= "string" or v == "" then self:err(path, (what or "value") .. " must be a non-empty string, got " .. show(v)); return false end
  return true
end

function V:nameOrNum(v, path, what)
  if v == nil then return true end
  if not ((type(v) == "string" and v ~= "") or (type(v) == "number" and v >= 0 and v == floor(v))) then
    self:err(path, (what or "value") .. " must be a name or index, got " .. show(v)); return false
  end
  return true
end

function V:curve(v, path, allowExp)
  if v == nil then return end
  if type(v) == "function" and self.trusted then return end
  if type(v) == "string" and sunvox.curves and sunvox.curves[v] then return end
  if v == "exp" and allowExp then return end
  self:err(path, "unknown curve " .. show(v))
end

function V:named(set, name, path, what)
  if set and type(name) == "string" and not set[name] then
    self:err(path, "unknown " .. what .. " " .. show(name))
  end
end

-- live project checks
function V:module(m, path)
  local proj = self.proj
  if not proj or m == nil or proj:isClosed() then return end
  local ok, e = pcall(proj.module, proj, m)
  if not ok then self:err(path, strip(e)) end
end

function V:ctl(m, c, path)
  local proj = self.proj
  if not proj or m == nil or c == nil or proj:isClosed() then return end
  local ok, e = pcall(proj.ctlIndex, proj, m, c)
  if not ok then self:err(path, strip(e)) end
end

local DUR_NAMES = { bar = true, beat = true, line = true, ["1/4"] = true, ["1/8"] = true, ["1/16"] = true }
local SUBS_HELP = [["bar", "beat", "line", "1/4", "1/8", "1/16" or a number of beats > 0]]

function V:sub(v, path, allowFalse)
  if v == nil then return end
  if allowFalse and v == false then return end
  if type(v) == "number" then
    if isFinite(v) and v > 0 then return end
  elseif type(v) == "string" and DUR_NAMES[v] then
    return
  end
  self:err(path, "bad subdivision " .. show(v) .. ". Valid: " .. SUBS_HELP)
end

function V:scale(s, path)
  if s == nil then return end
  if type(s) == "table" and type(s.getNote) == "function" then
    if not self.trusted then self:err(path, "a scale object needs trusted = true; write scale = { root =, kind = }") end
    return
  end
  if type(s) ~= "table" then self:err(path, "scale must be { root =, kind = }, got " .. type(s)); return end
  self:keys(s, SCALE_KEYS, path)
  if s.root == nil then self:err(joinPath(path, "root"), "scale needs root") end
  if s.kind == nil then self:err(joinPath(path, "kind"), "scale needs kind") end
  if s.root ~= nil and s.kind ~= nil then
    local ok, e = pcall(music.newScale, s.root, s.kind)
    if not ok then self:err(path, strip(e)) end
  end
end

function V:sound(t, path)
  self:nameOrNum(t.module, joinPath(path, "module"), "module")
  self:module(t.module, joinPath(path, "module"))
  local kinds = 0
  for _, k in ipairs({ "note", "freq", "degree" }) do if t[k] ~= nil then kinds = kinds + 1 end end
  if kinds > 1 then self:err(path, "give only one of note, freq, degree") end
  if t.note ~= nil then
    local ok, e = pcall(sunvox.noteNumber, t.note)
    if not ok then self:err(joinPath(path, "note"), strip(e)) end
  end
  if t.freq ~= nil and (not isFinite(t.freq) or t.freq <= 0) then
    self:err(joinPath(path, "freq"), "freq must be a finite number > 0 (Hz), got " .. show(t.freq))
  end
  if t.scale ~= nil and t.degree == nil then self:err(joinPath(path, "scale"), "scale needs degree") end
  self:num(t.degree, joinPath(path, "degree"))
  self:scale(t.scale, joinPath(path, "scale"))
  self:num(t.vel, joinPath(path, "vel"), 0, 1)
  if type(t.duration) == "string" then
    if not DUR_NAMES[t.duration] then
      self:err(joinPath(path, "duration"), "bad subdivision " .. show(t.duration) .. ". Valid: " .. SUBS_HELP)
    end
  elseif t.duration ~= nil then
    if type(t.duration) == "number" then
      self:num(t.duration, joinPath(path, "duration"), 0)
    else
      self:err(joinPath(path, "duration"), "duration must be seconds or a subdivision name, got " .. show(t.duration))
    end
  end
  self:num(t.durationBeats, joinPath(path, "durationBeats"), 0)
  if t.duration ~= nil and t.durationBeats ~= nil then self:err(path, "give duration or durationBeats, not both") end
  if t.jitter ~= nil then
    local jp = joinPath(path, "jitter")
    if type(t.jitter) ~= "table" then self:err(jp, "jitter must be a table")
    else
      self:keys(t.jitter, JITTER_KEYS, jp)
      for _, k in ipairs({ "pitch", "vel", "pan" }) do self:num(t.jitter[k], joinPath(jp, k), 0) end
    end
  end
  self:nameOrNum(t.panCtl, joinPath(path, "panCtl"), "panCtl")
  if t.proj ~= nil and not self.trusted then self:err(joinPath(path, "proj"), "proj is a live object; leave it out of a pack") end
end

function V:macroTarget(t, path, depth)
  if type(t) == "function" then
    if not self.trusted then self:err(path, "function targets need trusted = true") end
    return
  end
  if type(t) == "string" then self:named(self.macros, t, path, "macro"); return end
  if type(t) ~= "table" then self:err(path, "target must be a table, got " .. type(t)); return end
  local kind
  if t.module ~= nil or t.ctl ~= nil then kind = "ctl"
  elseif t.shader ~= nil then kind = "shader"
  elseif t.fn ~= nil then kind = "fn"
  elseif t.macro ~= nil then kind = "macro" end
  if not kind then
    self:err(path, "target must be one of { module =, ctl = }, { macro = }, { shader =, uniform = } or { fn = }")
    return
  end
  local allowed = {}
  for k in pairs(MAP_KEYS) do allowed[k] = true end
  for k in pairs(MT_KIND[kind]) do allowed[k] = true end
  self:keys(t, allowed, path)
  self:num(t.from, joinPath(path, "from")); self:num(t.to, joinPath(path, "to"))
  self:curve(t.curve, joinPath(path, "curve"), true)
  if t.range ~= nil then
    local r = t.range
    if type(r) ~= "table" or not isFinite(r[1]) or not isFinite(r[2]) or r[1] >= r[2] then
      self:err(joinPath(path, "range"), "range must be { low, high } with low < high")
    end
  end
  if kind == "ctl" then
    if t.module == nil or t.ctl == nil then self:err(path, "a controller target needs module and ctl") end
    self:nameOrNum(t.module, joinPath(path, "module"), "module")
    self:nameOrNum(t.ctl, joinPath(path, "ctl"), "ctl")
    self:ctl(t.module, t.ctl, path)
    if t.via ~= nil and t.via ~= "base" and t.via ~= "ctl" then self:err(joinPath(path, "via"), "via must be 'base' or 'ctl'") end
    if t.proj ~= nil and not self.trusted then self:err(joinPath(path, "proj"), "proj is filled in by the pack; leave it out") end
  elseif kind == "macro" then
    if self:str(t.macro, joinPath(path, "macro"), "macro") then self:named(self.macros, t.macro, joinPath(path, "macro"), "macro") end
  elseif kind == "shader" then
    if type(t.shader) == "string" then
      -- a hook name, attached by the game after loading
    elseif not self.trusted then
      self:err(joinPath(path, "shader"), "a shader target names a hook (a string) in a pack; shader objects need trusted = true")
    end
    self:str(t.uniform, joinPath(path, "uniform"), "uniform")
  elseif kind == "fn" then
    if type(t.fn) == "string" then
    elseif not self.trusted then self:err(joinPath(path, "fn"), "fn must name a hook (a string) in a pack; functions need trusted = true")
    elseif type(t.fn) ~= "function" then self:err(joinPath(path, "fn"), "fn must be a function or a hook name") end
  end
end

local function nameSet(t)
  if type(t) ~= "table" then return nil end
  local s = {}
  for k in pairs(t) do if type(k) == "string" then s[k] = true end end
  return s
end

local function namedEntries(t, path, v, what)
  -- returns list of { key, value, path } for a table keyed by names, reporting bad keys
  local out = {}
  for _, k in ipairs(sortedNames(t)) do
    if type(k) ~= "string" or k == "" then v:err(path, what .. " names must be non-empty strings, got " .. show(k))
    else out[#out + 1] = { k, t[k], joinPath(path, k) } end
  end
  return out
end

--- pack.validate(data [, opts]) -> ok, issues. Checks a pack table without changing it or touching audio.
--- ok is true when no issue has severity "error" (warnings alone keep ok true). Each issue is
--- { path = "cues.thunder.steps[2].element", message = "...", severity = "error" | "warn" }.
--- opts.proj checks module and controller names against a live project. opts.trusted = true allows
--- functions, shader objects and scale objects. opts.hooks = { [name] = fn or shader } resolves hook names.
function pack.validate(data, opts)
  local fn = "pack.validate"
  opts = optsTable(opts, fn)
  local issues = {}
  if type(data) ~= "table" then
    issue(issues, "", "a pack must be a table, got " .. type(data))
    return false, issues
  end
  local v = setmetatable({ issues = issues, trusted = opts.trusted == true, proj = nil }, V)
  if opts.proj ~= nil then
    if not isProject(opts.proj) then error(fn .. ": opts.proj must be a SunVox project", 2) end
    v.proj = opts.proj
  end
  if not v.trusted then
    walkData(data, "", 1, {}, issues)
    if hasErrors(issues) then return false, issues end
  end
  v:keys(data, TOP_KEYS, "")
  if data.version ~= 1 then v:err("version", "version must be 1, got " .. show(data.version)) end
  if data.meta ~= nil then
    if v:isTable(data.meta, "meta", "meta") then
      v:keys(data.meta, META_KEYS, "meta")
      for _, k in ipairs({ "name", "author", "description" }) do
        if data.meta[k] ~= nil and type(data.meta[k]) ~= "string" then v:err("meta." .. k, "must be a string") end
      end
    end
  end
  if data.project ~= nil and data.graph ~= nil then v:err("graph", "give project or graph, not both") end
  if data.project ~= nil and type(data.project) ~= "string" then v:err("project", "project must be a .sunvox path") end
  if data.graph ~= nil and v:isTable(data.graph, "graph", "graph") then
    v:keys(data.graph, GRAPH_KEYS, "graph")
    if data.graph.modules ~= nil and type(data.graph.modules) ~= "table" then v:err("graph.modules", "must be a list") end
  end

  -- names available for cross-references
  v.buses = nameSet(data.buses)
  v.elements = nameSet(data.elements)
  v.cues = nameSet(data.cues)
  v.macros = nameSet(data.macros)

  if data.buses ~= nil and v:isTable(data.buses, "buses", "buses") then
    for _, e in ipairs(namedEntries(data.buses, "buses", v, "bus")) do
      local d, p = e[2], e[3]
      if v:isTable(d, p, "bus") then
        v:keys(d, BUS_KEYS, p)
        if (d.module == nil) == (d.build == nil) then v:err(p, "give module (an existing module) or build (a module type), not both") end
        if d.module ~= nil then v:nameOrNum(d.module, p .. ".module", "module"); v:module(d.module, p .. ".module") end
        if d.build ~= nil and not BUILD_TYPES[d.build] then
          v:err(p .. ".build", "build must be \"Amplifier\", \"EQ\", \"Filter Pro\" or \"Compressor\", got " .. show(d.build))
        end
        if d.module ~= nil and (d.from ~= nil or d.to ~= nil or d.name ~= nil) then v:err(p, "from, to and name go with build") end
        if d.from ~= nil then
          if type(d.from) ~= "table" then v:err(p .. ".from", "from must be an array of modules")
          else for i, m in ipairs(d.from) do v:module(m, p .. ".from[" .. i .. "]") end end
        end
        if d.to ~= nil then v:module(d.to, p .. ".to") end
        if d.gain ~= nil and not (type(d.gain) == "number" and d.gain == d.gain and d.gain ~= HUGE) then
          v:err(p .. ".gain", "gain must be a number of dB (or -inf), got " .. show(d.gain))
        end
        v:bool(d.mute, p .. ".mute"); v:bool(d.solo, p .. ".solo")
        v:num(d.priority, p .. ".priority")
        v:int(d.budget, p .. ".budget", 0)
      end
    end
  end

  if data.ducks ~= nil and v:isTable(data.ducks, "ducks", "ducks") then
    local list = {}
    if #data.ducks > 0 or next(data.ducks) == nil then
      for i, d in ipairs(data.ducks) do list[#list + 1] = { d, "ducks[" .. i .. "]" } end
      if not isArray(data.ducks) then v:err("ducks", "ducks must be an array or a table of definitions by name") end
    else
      for _, e in ipairs(namedEntries(data.ducks, "ducks", v, "duck")) do list[#list + 1] = { e[2], e[3] } end
    end
    for _, e in ipairs(list) do
      local d, p = e[1], e[2]
      if v:isTable(d, p, "duck") then
        v:keys(d, DUCK_KEYS, p)
        if v:str(d.source, p .. ".source", "source") then v:named(v.buses, d.source, p .. ".source", "bus") end
        if d.mode ~= nil and d.mode ~= "logical" and d.mode ~= "level" and d.mode ~= "sidechain" then
          v:err(p .. ".mode", "mode must be \"logical\", \"level\" or \"sidechain\", got " .. show(d.mode))
        end
        if d.amount ~= nil and d.depth ~= nil then v:err(p, "give amount or depth, not both") end
        for _, k in ipairs({ "amount", "depth" }) do
          if d[k] ~= nil and (not isFinite(d[k]) or d[k] > 0) then v:err(p .. "." .. k, k .. " is a reduction and must be 0 or negative dB, got " .. show(d[k])) end
        end
        for _, k in ipairs({ "attack", "hold", "release" }) do v:num(d[k], p .. "." .. k, 0) end
        v:bool(d.enabled, p .. ".enabled")
        local tl = d.targets
        if tl == nil and d.target ~= nil then tl = { d.target } end
        if type(tl) ~= "table" or #tl == 0 then v:err(p .. ".targets", "targets must be a non-empty array")
        else
          for i, t in ipairs(tl) do
            local tp = p .. ".targets[" .. i .. "]"
            if type(t) == "string" then v:named(v.buses, t, tp, "bus")
            elseif type(t) == "table" then
              v:keys(t, DT_KEYS, tp)
              if t.bus ~= nil then if v:str(t.bus, tp .. ".bus", "bus") then v:named(v.buses, t.bus, tp .. ".bus", "bus") end end
              if t.module ~= nil or t.ctl ~= nil then
                if t.module == nil or t.ctl == nil then v:err(tp, "a band target needs module and ctl") end
                v:ctl(t.module, t.ctl, tp)
              elseif t.bus == nil then v:err(tp, "a target needs a bus, or module and ctl") end
              if t.amount ~= nil and (not isFinite(t.amount) or t.amount > 0) then v:err(tp .. ".amount", "amount must be 0 or negative dB") end
            else v:err(tp, "each target must be a bus name or a table, got " .. type(t)) end
          end
        end
        if d.compressor ~= nil then v:module(d.compressor, p .. ".compressor") end
      end
    end
  end

  if data.macros ~= nil and v:isTable(data.macros, "macros", "macros") then
    for _, e in ipairs(namedEntries(data.macros, "macros", v, "macro")) do
      local d, p = e[2], e[3]
      if v:isTable(d, p, "macro") then
        v:keys(d, MACRO_KEYS, p)
        v:num(d.min, p .. ".min"); v:num(d.max, p .. ".max"); v:num(d.value, p .. ".value")
        v:num(d.smooth, p .. ".smooth", 0)
        local lo = d.min == nil and 0 or d.min
        local hi = d.max == nil and 1 or d.max
        if isFinite(lo) and isFinite(hi) and lo >= hi then v:err(p, "min must be less than max, got " .. lo .. " and " .. hi) end
        if d.targets ~= nil then
          if type(d.targets) ~= "table" then v:err(p .. ".targets", "targets must be an array")
          else for i, t in ipairs(d.targets) do v:macroTarget(t, p .. ".targets[" .. i .. "]") end end
        end
      end
    end
  end

  for _, sect in ipairs({ "lfos", "envelopes" }) do
    local s = data[sect]
    if s ~= nil and v:isTable(s, sect, sect) then
      local allowed = sect == "lfos" and LFO_KEYS or ENV_KEYS
      for _, e in ipairs(namedEntries(s, sect, v, sect)) do
        local d, p = e[2], e[3]
        if v:isTable(d, p, sect) then
          v:keys(d, allowed, p)
          if d.target == nil then v:err(p .. ".target", "target is required (a macro name or a target table)")
          else v:macroTarget(d.target, p .. ".target") end
          v:bool(d.enabled, p .. ".enabled")
          if d.mode ~= nil and d.mode ~= "add" and d.mode ~= "mul" then v:err(p .. ".mode", "mode must be 'add' or 'mul'") end
          v:num(d.depth, p .. ".depth")
          if sect == "lfos" then
            if d.wave ~= nil and not WAVES[d.wave] then v:err(p .. ".wave", "wave must be 'sine', 'triangle', 'saw', 'square' or 'random'") end
            if d.rate ~= nil and d.sync ~= nil then v:err(p, "give rate or sync, not both") end
            v:num(d.rate, p .. ".rate", 0)
            v:num(d.offset, p .. ".offset"); v:num(d.phase, p .. ".phase")
            v:bool(d.bipolar, p .. ".bipolar")
          else
            v:num(d.attack, p .. ".attack", 0); v:num(d.decay, p .. ".decay", 0); v:num(d.release, p .. ".release", 0)
            v:num(d.sustain, p .. ".sustain", 0, 1)
            if d.curve == "exp" then v:err(p .. ".curve", "curve 'exp' is only for target mappings")
            else v:curve(d.curve, p .. ".curve") end
          end
        end
      end
    end
  end

  if data.elements ~= nil and v:isTable(data.elements, "elements", "elements") then
    for _, e in ipairs(namedEntries(data.elements, "elements", v, "element")) do
      local d, p = e[2], e[3]
      if v:isTable(d, p, "element") then
        v:keys(d, ELEMENT_KEYS, p)
        v:sound(d, p)
        v:num(d.chance, p .. ".chance", 0, 1)
        v:num(d.cooldown, p .. ".cooldown", 0)
        v:int(d.voices, p .. ".voices", 1)
        if d.steal ~= nil and d.steal ~= "oldest" and d.steal ~= "none" then v:err(p .. ".steal", "steal must be \"oldest\" or \"none\"") end
        if d.pick ~= nil and d.pick ~= "random" and d.pick ~= "roundRobin" and d.pick ~= "weighted" then
          v:err(p .. ".pick", "pick must be \"random\", \"roundRobin\" or \"weighted\"")
        end
        if d.pick ~= nil and d.variants == nil then v:err(p .. ".pick", "pick needs variants") end
        if d.bus ~= nil then
          if v:str(d.bus, p .. ".bus", "bus") then v:named(v.buses, d.bus, p .. ".bus", "bus") end
        end
        if d.priority ~= nil then
          v:num(d.priority, p .. ".priority")
          if d.bus == nil then v:err(p .. ".priority", "priority needs bus") end
        end
        if d.variants ~= nil then
          if type(d.variants) ~= "table" or #d.variants == 0 then v:err(p .. ".variants", "variants must be a non-empty array")
          else
            for i, va in ipairs(d.variants) do
              local vp = p .. ".variants[" .. i .. "]"
              if v:isTable(va, vp, "variant") then
                v:keys(va, VARIANT_KEYS, vp)
                v:sound(va, vp)
                v:num(va.weight, vp .. ".weight", 0)
              end
            end
          end
        end
      end
    end
  end

  if data.cues ~= nil and v:isTable(data.cues, "cues", "cues") then
    for _, e in ipairs(namedEntries(data.cues, "cues", v, "cue")) do
      local d, p = e[2], e[3]
      if v:isTable(d, p, "cue") then
        local steps = d
        if d.steps ~= nil or d.quant ~= nil or d.cooldown ~= nil or d.chance ~= nil then
          v:keys(d, CUE_KEYS, p)
          steps = d.steps
          v:sub(d.quant, p .. ".quant", true)
          v:num(d.cooldown, p .. ".cooldown", 0)
          v:num(d.chance, p .. ".chance", 0, 1)
        end
        if type(steps) ~= "table" then v:err(p .. ".steps", "steps must be an array of steps")
        else
          for i, s in ipairs(steps) do
            local sp = p .. ".steps[" .. i .. "]"
            if v:isTable(s, sp, "step") then
              v:keys(s, STEP_KEYS, sp)
              local kind, count = nil, 0
              for _, k in ipairs(STEP_KINDS) do if s[k] ~= nil then kind = k; count = count + 1 end end
              if kind == nil and (s.module ~= nil or s.ctl ~= nil) then kind = "ctl" end
              if count > 1 then v:err(sp, "more than one of element, cue, macro, ctl, emit, stop, fn")
              elseif kind == nil then v:err(sp, "no step type (element, cue, macro, module + ctl, emit, stop, fn)") end
              v:num(s.at, sp .. ".at", 0); v:num(s.atBeats, sp .. ".atBeats", 0)
              if s.at ~= nil and s.atBeats ~= nil then v:err(sp, "give at or atBeats, not both") end
              if (s.quant ~= nil or s.fade ~= nil) and kind ~= "stop" then v:err(sp, "quant and fade belong to stop steps") end
              v:num(s.fade, sp .. ".fade", 0)
              if kind == "element" then
                if v:str(s.element, sp .. ".element", "element") then v:named(v.elements, s.element, sp .. ".element", "element") end
                v:sound(s, sp)
              elseif kind == "cue" then
                if v:str(s.cue, sp .. ".cue", "cue") then v:named(v.cues, s.cue, sp .. ".cue", "cue") end
                if s.params ~= nil and type(s.params) ~= "table" then v:err(sp .. ".params", "params must be a table") end
              elseif kind == "macro" then
                if v:str(s.macro, sp .. ".macro", "macro") then v:named(v.macros, s.macro, sp .. ".macro", "macro") end
                if s.to == nil then v:err(sp .. ".to", "a macro step needs to") end
                v:num(s.to, sp .. ".to"); v:num(s.seconds, sp .. ".seconds", 0)
                v:curve(s.curve, sp .. ".curve")
              elseif kind == "ctl" then
                if s.module == nil then v:err(sp .. ".module", "a controller step needs module") end
                if s.ctl == nil then v:err(sp .. ".ctl", "a controller step needs ctl") end
                if s.value == nil and s.to == nil then v:err(sp, "a controller step needs value or to") end
                v:ctl(s.module, s.ctl, sp)
                v:curve(s.curve, sp .. ".curve")
              elseif kind == "emit" then
                v:str(s.emit, sp .. ".emit", "emit")
              elseif kind == "stop" then
                v:sub(s.quant, sp .. ".quant", true)
                if s.stop ~= true then
                  if v:str(s.stop, sp .. ".stop", "stop") then v:named(v.cues, s.stop, sp .. ".stop", "cue") end
                end
              elseif kind == "fn" then
                if type(s.fn) == "string" then
                elseif type(s.fn) == "function" and v.trusted then
                else v:err(sp .. ".fn", "fn must name a hook (a string) in a pack; functions need trusted = true") end
              end
            end
          end
        end
      end
    end
  end

  -- LV22: detect definite static cue cycles (e.g. a -> b -> a)
  if type(data.cues) == "table" then
    local edges = {}
    for _, name in ipairs(sortedNames(data.cues)) do
      local d = data.cues[name]
      if type(d) == "table" then
        local steps = d
        if d.steps ~= nil or d.quant ~= nil or d.cooldown ~= nil or d.chance ~= nil then
          steps = d.steps
        end
        if type(steps) == "table" and (d.chance == nil or d.chance > 0) then
          local list = {}
          for _, s in ipairs(steps) do
            if type(s) == "table" and type(s.cue) == "string" and data.cues[s.cue] ~= nil then
              list[#list + 1] = s.cue
            end
          end
          edges[name] = list
        end
      end
    end
    local color, stack, stackPos = {}, {}, {}
    local function dfs(u)
      color[u] = 1
      stack[#stack + 1] = u
      stackPos[u] = #stack
      for _, w in ipairs(edges[u] or {}) do
        if color[w] == 1 then
          local cyc = {}
          for i = stackPos[w], #stack do cyc[#cyc + 1] = stack[i] end
          cyc[#cyc + 1] = w
          v:err("cues." .. u, "cue cycle detected: " .. table.concat(cyc, " -> "))
        elseif not color[w] then
          dfs(w)
        end
      end
      stackPos[u] = nil
      stack[#stack] = nil
      color[u] = 2
    end
    for _, name in ipairs(sortedNames(data.cues)) do
      if not color[name] then dfs(name) end
    end
  end

  if data.snapshots ~= nil and v:isTable(data.snapshots, "snapshots", "snapshots") then
    for _, e in ipairs(namedEntries(data.snapshots, "snapshots", v, "snapshot")) do
      local d, p = e[2], e[3]
      if type(d) == "string" then
        local s, err = snapshotMod.fromString(d)
        if not s then v:err(p, strip(err)) end
      elseif type(d) == "table" then
        v:keys(d, SNAP_KEYS, p)
        if type(d.modules) ~= "table" then v:err(p .. ".modules", "a snapshot table needs modules") end
      else
        v:err(p, "a snapshot must be a snapshot table or snapshot text, got " .. type(d))
      end
    end
  end

  return not hasErrors(issues), issues
end

-- applying -------------------------------------------------------------------------------------------------
local APPLY_KEYS = { proj = true, clock = true, rng = true, macros = true, buses = true, cues = true, hooks = true,
  applyGraph = true }

local function resolveScale(s)
  if type(s) == "table" and type(s.getNote) ~= "function" then return music.newScale(s.root, s.kind) end
  return s
end

local function prepSound(t)
  if t.scale ~= nil then t.scale = resolveScale(t.scale) end
end

local function hookOf(self, name, path, issues)
  local h = self.hooks[name]
  if h == nil then
    issue(issues, path, "hook " .. show(name) .. " is not attached (p:attach(" .. show(name) .. ", ...))", "warn")
  end
  return h
end

local function prepTarget(self, t, proj, path, issues)
  if type(t) ~= "table" then return t end
  t = copy(t)
  if t.module ~= nil or t.ctl ~= nil then
    if t.proj == nil then t.proj = proj end
  elseif type(t.shader) == "string" then
    t.shader = hookOf(self, t.shader, path, issues)
  elseif type(t.fn) == "string" then
    t.fn = hookOf(self, t.fn, path, issues)
  end
  return t
end

local function targetMissing(t)
  return type(t) == "table" and (t.shader == nil and t.uniform ~= nil or false)
end

-- elements and cues, prepared for cues.loadData
local function prepCues(self, data, issues)
  local out = { elements = {}, cues = {} }
  for name, d in pairs(data.elements or {}) do
    local e = copy(d)
    prepSound(e)
    for _, va in ipairs(e.variants or {}) do prepSound(va) end
    out.elements[name] = e
  end
  for name, d in pairs(data.cues or {}) do
    local c = copy(d)
    local steps = c
    if c.steps ~= nil or c.quant ~= nil or c.cooldown ~= nil or c.chance ~= nil then steps = c.steps end
    local keep = {}
    for i, s in ipairs(steps or {}) do
      local drop = false
      if type(s.fn) == "string" then
        local h = hookOf(self, s.fn, "cues." .. name .. ".steps[" .. i .. "].fn", issues)
        if type(h) == "function" then s.fn = h else drop = true end
      end
      prepSound(s)
      if not drop then keep[#keep + 1] = s end
    end
    if steps then for i = #steps, 1, -1 do steps[i] = nil end end
    for i, s in ipairs(keep) do steps[i] = s end
    out.cues[name] = c
  end
  return out
end

local function duckList(data)
  local out = {}
  local dl = data.ducks
  if type(dl) ~= "table" then return out end
  if #dl > 0 then
    for i, d in ipairs(dl) do out[#out + 1] = d end
  else
    for _, n in ipairs(sortedNames(dl)) do out[#out + 1] = dl[n] end
  end
  return out
end

local function busTopology(d)
  return { module = d.module, build = d.build, from = d.from, to = d.to, name = d.name, ctl = d.ctl, x = d.x, y = d.y }
end

local function applyError(issues, path, e)
  issue(issues, path, strip(e), "error")
end

-- Macros section. initial: add everything. reload: keep values of macros that stay.
local function applyMacros(self, data, reload, issues)
  local m = self.macros
  local defs = data.macros or {}
  local prev = self.appliedMacros or {}
  if reload then
    -- drop mappings, lfos and envelopes the pack made last time
    for _, h in ipairs(self.macroHandles or {}) do pcall(h.remove, h) end
    for _, h in ipairs(self.modHandles or {}) do pcall(h.remove, h) end
  end
  self.macroHandles, self.modHandles = {}, {}
  local owned = self.ownedMacros or {}
  if reload then
    for name in pairs(prev) do
      if defs[name] == nil and owned[name] and m.macros[name] then
        local ok, e = pcall(m.remove, m, name)
        if not ok then applyError(issues, "macros." .. name, e) end
        owned[name] = nil
      end
    end
  end
  for _, name in ipairs(sortedNames(defs)) do
    local d = defs[name]
    local p = "macros." .. name
    local ok, e
    if m.macros[name] then
      ok, e = pcall(m.configure, m, name, { min = d.min or 0, max = d.max or 1, smooth = d.smooth or 0 })
      if ok and not reload and d.value ~= nil then ok, e = pcall(m.set, m, name, d.value, 0) end
    else
      ok, e = pcall(m.add, m, name, { min = d.min, max = d.max, value = d.value, smooth = d.smooth })
      if ok then owned[name] = true end
    end
    if not ok then applyError(issues, p, e) end
  end
  self.ownedMacros = owned
  for _, name in ipairs(sortedNames(defs)) do
    for i, t in ipairs(defs[name].targets or {}) do
      if m.macros[name] then
        local path = "macros." .. name .. ".targets[" .. i .. "]"
        local pt = prepTarget(self, type(t) == "string" and { macro = t } or t, self.proj, path, issues)
        if not (type(pt) == "table" and ((pt.uniform ~= nil and pt.shader == nil) or (pt.fn == nil and type(t) == "table" and t.fn ~= nil))) then
          local ok, h = pcall(m.map, m, name, pt)
          if ok then self.macroHandles[#self.macroHandles + 1] = h else applyError(issues, path, h) end
        end
      end
    end
  end
  for _, sect in ipairs({ "lfos", "envelopes" }) do
    for _, name in ipairs(sortedNames(data[sect] or {})) do
      local d = copy(data[sect][name])
      local path = sect .. "." .. name
      d.target = prepTarget(self, d.target, self.proj, path .. ".target", issues)
      local missing = type(d.target) == "table" and ((d.target.uniform ~= nil and d.target.shader == nil)
        or (d.target.fn == nil and type(data[sect][name].target) == "table" and data[sect][name].target.fn ~= nil))
      if not missing then
        local f = sect == "lfos" and m.lfo or m.env
        local ok, h = pcall(f, m, name, d)
        if ok then self.modHandles[#self.modHandles + 1] = h else applyError(issues, path, h) end
      end
    end
  end
  self.appliedMacros = copy(defs)
end

local function applyBuses(self, data, reload, issues)
  local b = self.buses
  local defs = data.buses or {}
  if not reload then
    local existing = {}
    for _, d in ipairs(b.ducks) do existing[d] = true end
    if data.buses ~= nil or data.ducks ~= nil then
      local ok, e = pcall(b.loadData, b, { buses = copy(data.buses), ducks = copy(data.ducks) })
      if not ok then applyError(issues, "buses", e) end
    end
    self.packDucks = {}
    for _, d in ipairs(b.ducks) do
      if not existing[d] then self.packDucks[#self.packDucks + 1] = d end
    end
    self.appliedBuses = copy(defs)
    self.appliedDucks = copy(data.ducks)
    return
  end
  local prev = self.appliedBuses or {}
  local installedBuses = copy(prev)
  for _, name in ipairs(sortedNames(defs)) do
    local d = defs[name]
    local p = "buses." .. name
    if not b.buses[name] then
      issue(issues, p, "new bus " .. show(name) .. " was added; restart to apply it", "warn")
    elseif prev[name] and not deepEqual(busTopology(prev[name]), busTopology(d)) then
      issue(issues, p, "bus topology changed (module/build/from/to); restart to apply it", "warn")
    end
    if b.buses[name] then
      local ok, e = true, nil
      if d.gain ~= nil or (prev[name] and prev[name].gain ~= nil) then ok, e = pcall(b.setGain, b, name, d.gain or 0) end
      if ok then ok, e = pcall(b.mute, b, name, d.mute or false) end
      if ok then ok, e = pcall(b.solo, b, name, d.solo or false) end
      if ok then
        local bud = d.budget
        if bud == nil then bud = false end
        ok, e = pcall(b.configure, b, name, { budget = bud, priority = d.priority or 0 })
      end
      if not ok then applyError(issues, p, e) else installedBuses[name] = copy(d) end
    end
  end
  for name in pairs(prev) do
    if defs[name] == nil then
      issue(issues, "buses." .. name, "bus " .. show(name) .. " was removed from the pack; restart to remove it", "warn")
    end
  end
  self.appliedBuses = installedBuses

  -- ducks: replace the ones the pack defined, unless a side-chain duck is involved (it may own a Compressor)
  if not deepEqual(self.appliedDucks, data.ducks) then
    local oldList = duckList({ ducks = self.appliedDucks })
    local newList = duckList(data)
    local side = false
    for _, d in ipairs(oldList) do if d.mode == "sidechain" then side = true end end
    for _, d in ipairs(newList) do if d.mode == "sidechain" then side = true end end
    if side then
      issue(issues, "ducks", "side-chain ducks can own a Compressor in the graph; restart to apply duck changes", "warn")
    else
      -- LV47: validate every new duck before touching the live ones. defineDuck is the full check,
      -- so stage the candidates, then remove only the staged copies if any of them is rejected.
      local staged, bad = {}, nil
      for i, d in ipairs(newList) do
        local ok, h = pcall(b.defineDuck, b, copy(d))
        if ok then staged[#staged + 1] = h
        else bad = { i, h }; break end
      end
      if bad then
        for _, h in ipairs(staged) do pcall(b.removeDuck, b, h) end
        applyError(issues, "ducks[" .. bad[1] .. "]", bad[2])
      else
        for _, d in ipairs(self.packDucks or {}) do pcall(b.removeDuck, b, d) end
        self.packDucks = staged
        self.appliedDucks = copy(data.ducks)
      end
    end
  end
end

local function applyCues(self, data, issues)
  local c = self.cues
  local prep = prepCues(self, data, issues)
  for name in pairs(self.appliedElements or {}) do
    if prep.elements[name] == nil then c.elements[name] = nil end
  end
  for name in pairs(self.appliedCues or {}) do
    if prep.cues[name] == nil then c.cues[name] = nil end
  end
  local ok, e = pcall(c.loadData, c, prep)
  if not ok then applyError(issues, "cues", e) end
  self.appliedElements, self.appliedCues = copy(data.elements or {}), copy(data.cues or {})
end

local function applySnapshots(self, data, issues)
  local out = {}
  for _, name in ipairs(sortedNames(data.snapshots or {})) do
    local s = data.snapshots[name]
    if type(s) == "string" then
      local snap, err = snapshotMod.fromString(s)
      if snap then out[name] = snap else applyError(issues, "snapshots." .. name, err) end
    else
      out[name] = copy(s)
    end
  end
  self.snapshots = out
end

--- p:apply([ctx]) -> true, issues, or nil, issues. Builds the pack into macros, buses and cues objects.
--- ctx (or the opts given when the pack was loaded): proj, clock, rng, and existing macros, buses or cues
--- objects to fill (otherwise the pack creates them). hooks = { [name] = fn or shader } attaches named hooks.
--- The project or graph is applied on the first apply only, and only when ctx.proj is given.
function Pack:apply(ctx)
  local fn = "pack.apply"
  ctx = optsTable(ctx, fn)
  for k in pairs(ctx) do
    if not APPLY_KEYS[k] then error(fn .. ": unknown ctx key " .. show(k) .. ". Valid keys: " .. sortedList(APPLY_KEYS), 2) end
  end
  if self.applied then error(fn .. ": this pack is already applied; use p:reload() to apply changes", 2) end
  local o = self.opts
  local function pick(k) if ctx[k] ~= nil then return ctx[k] end return o[k] end
  local issues = {}
  for _, i in ipairs(self.issues) do issues[#issues + 1] = i end
  local proj = pick("proj")
  if proj ~= nil and not isProject(proj) then error(fn .. ": proj must be a SunVox project", 2) end
  local data = self.data

  -- Preflight context requirements before mutating the project graph.
  if (data.buses ~= nil or data.ducks ~= nil) and pick("buses") == nil and proj == nil then
    issue(issues, "buses", "buses need a project (give proj)", "error")
  end
  if hasErrors(issues) then
    self.issues = issues
    return nil, issues
  end

  self.proj = proj
  self.clock = pick("clock")
  self.rng = pick("rng")
  local savedHooks = {}
  for k, h in pairs(self.hooks) do savedHooks[k] = h end
  for k, h in pairs(pick("hooks") or {}) do self.hooks[k] = h end

  local createdMods = {}
  local function rollbackGraph()
    if not proj or #createdMods == 0 then return end
    for i = #createdMods, 1, -1 do
      pcall(proj.removeModule, proj, createdMods[i])
    end
    createdMods = {}
  end

  local applyGraph = pick("applyGraph") ~= false
  if proj and applyGraph then
    if data.graph then
      local before = {}
      if type(proj.getModules) == "function" then
        for _, m in ipairs(proj:getModules()) do before[m.index] = true end
      end
      local ok, ids = pcall(proj.buildGraph, proj, copy(data.graph))
      if not ok then
        -- Collect any partially created modules for rollback
        if type(proj.getModules) == "function" then
          for _, m in ipairs(proj:getModules()) do
            if not before[m.index] then createdMods[#createdMods + 1] = m.index end
          end
        end
        applyError(issues, "graph", ids)
      else
        if type(ids) == "table" then
          for _, id in pairs(ids) do
            if type(id) == "number" and not before[id] then createdMods[#createdMods + 1] = id end
          end
        end
        -- module and controller names can only be checked once the graph exists
        local _, vi = pack.validate(data, { trusted = self.trusted, proj = proj })
        for _, i in ipairs(vi) do
          local dup = false
          for _, j in ipairs(issues) do if j.path == i.path and j.message == i.message then dup = true end end
          if not dup then issues[#issues + 1] = i end
        end
      end
    elseif data.project then
      issue(issues, "project", "project names a .sunvox file; load it with sunvox.load before applying the pack", "warn")
    end
  end

  if hasErrors(issues) then
    rollbackGraph()
    self.hooks = savedHooks
    self.issues = issues
    return nil, issues
  end

  local extMacros, extBuses, extCues = pick("macros"), pick("buses"), pick("cues")
  self.macros = extMacros or macrosMod.new{ clock = self.clock, rng = self.rng }
  if data.buses ~= nil or data.ducks ~= nil or extBuses ~= nil then
    self.buses = extBuses or busesMod.new{ proj = proj }
  end
  local copts = { proj = proj, clock = self.clock, rng = self.rng, macros = self.macros }
  if self.buses then copts.buses = self.buses end
  self.cues = extCues or cuesMod.new(copts)

  local prevCuesEl, prevCuesDef = {}, {}
  for k, v in pairs(self.cues.elements) do prevCuesEl[k] = v end
  for k, v in pairs(self.cues.cues) do prevCuesDef[k] = v end

  applyMacros(self, data, false, issues)
  if not hasErrors(issues) and self.buses then applyBuses(self, data, false, issues) end
  if not hasErrors(issues) then applyCues(self, data, issues) end
  if not hasErrors(issues) then applySnapshots(self, data, issues) end

  if hasErrors(issues) then
    -- Roll back owned side effects so retry on the same caller-owned objects is clean.
    for _, h in ipairs(self.macroHandles or {}) do pcall(h.remove, h) end
    for _, h in ipairs(self.modHandles or {}) do pcall(h.remove, h) end
    for name in pairs(self.ownedMacros or {}) do
      if self.macros and self.macros.macros[name] then pcall(self.macros.remove, self.macros, name) end
    end
    for _, d in ipairs(self.packDucks or {}) do
      if self.buses then pcall(self.buses.removeDuck, self.buses, d) end
    end
    if extCues then
      self.cues.elements = prevCuesEl
      self.cues.cues = prevCuesDef
    end
    rollbackGraph()
    self.macroHandles, self.modHandles, self.ownedMacros = nil, nil, nil
    self.appliedMacros, self.packDucks, self.appliedBuses, self.appliedDucks = nil, nil, nil, nil
    self.appliedElements, self.appliedCues = nil, nil
    self.snapshots = {}
    self.hooks = savedHooks
    self.issues = issues
    self.applied = false
    return nil, issues
  end

  self.applied = true
  self.issues = issues
  return true, issues
end

-- construction ---------------------------------------------------------------------------------------------
local LOAD_OPTS = { trusted = true, json = true, format = true, read = true, stat = true, proj = true, clock = true,
  rng = true, macros = true, buses = true, cues = true, hooks = true, apply = true, applyGraph = true,
  watch = true }

local function checkOpts(opts, fn)
  opts = optsTable(opts, fn)
  for k in pairs(opts) do
    if not LOAD_OPTS[k] then error(fn .. ": unknown opts key " .. show(k) .. ". Valid keys: " .. sortedList(LOAD_OPTS), 2) end
  end
  return opts
end

local function newPack(data, opts, path, issues)
  local p = setmetatable({ data = data, opts = opts, path = path, issues = issues or {}, hooks = {},
    trusted = opts.trusted == true, reloads = 0, snapshots = {} }, Pack)
  return p
end

local function finish(p, opts)
  -- with a graph, the project is checked by apply, after the graph is built
  local _, issues = pack.validate(p.data, { trusted = p.trusted, proj = p.data.graph == nil and opts.proj or nil })
  for _, i in ipairs(p.issues) do issues[#issues + 1] = i end
  p.issues = issues
  if hasErrors(issues) then return nil, issues end
  if opts.apply ~= false and (opts.proj ~= nil or opts.macros ~= nil or opts.buses ~= nil or opts.cues ~= nil) then
    local ok = p:apply{}
    if not ok then return nil, p.issues end
  end
  if opts.watch and p.path then p:watch(type(opts.watch) == "number" and opts.watch or nil) end
  return p, p.issues
end

--- pack.fromTable(tbl [, opts]) -> p, issues, or nil, issues. A pack from a table (copied). When opts names a
--- proj or existing macros, buses or cues, the pack is applied at once unless opts.apply = false.
function pack.fromTable(tbl, opts)
  local fn = "pack.fromTable"
  opts = checkOpts(opts, fn)
  if type(tbl) ~= "table" then return nil, { { path = "", message = "a pack must be a table, got " .. type(tbl), severity = "error" } } end
  return finish(newPack(copy(tbl), opts, nil, {}), opts)
end

--- pack.fromJson(str [, opts]) -> p, issues, or nil, issues. A pack from JSON text.
function pack.fromJson(str, opts)
  local fn = "pack.fromJson"
  opts = checkOpts(opts, fn)
  if type(str) ~= "string" then error(fn .. ": str must be a string, got " .. type(str), 2) end
  local v, err = decodeJsonWith(str, opts)
  if not v then return nil, { { path = "", message = tostring(err), severity = "error" } } end
  local issues = {}
  if not opts.trusted then
    walkData(v, "", 1, {}, issues)
    if hasErrors(issues) then return nil, issues end
  end
  return finish(newPack(v, opts, nil, issues), opts)
end

--- pack.load(path [, opts]) -> p, issues, or nil, issues. A pack from a .lua or .json file (see pack.loadFile).
--- The path is kept, so p:reload() and p:watch() can read it again.
function pack.load(path, opts)
  local fn = "pack.load"
  opts = checkOpts(opts, fn)
  if type(path) ~= "string" then error(fn .. ": path must be a string, got " .. type(path), 2) end
  local data, issues = pack.loadFile(path, opts)
  if not data then return nil, issues end
  return finish(newPack(data, opts, path, issues), opts)
end

-- accessors ------------------------------------------------------------------------------------------------
function Pack:getData() return copy(self.data) end
function Pack:getMeta() return copy(self.data.meta or {}) end
function Pack:getVersion() return self.data.version end
function Pack:getSnapshots() return self.snapshots end
function Pack:getIssues() return self.issues end
function Pack:getPath() return self.path end
function Pack:isApplied() return self.applied == true end

--- p:getReloadCount() -> number of reloads applied so far (failed reloads are not counted).
function Pack:getReloadCount() return self.reloads end

--- p:getLastError() -> issues of the last failed reload (a copy), or nil when the last reload succeeded.
function Pack:getLastError()
  if not self.lastError then return nil end
  local out = {}
  for i, e in ipairs(self.lastError) do out[i] = { path = e.path, message = e.message, severity = e.severity } end
  return out
end

--- p:attach(name, hook) -> p. Attaches a function (cue fn steps, fn macro targets) or a shader to a hook
--- name used in the pack. Attach hooks before p:apply(); a hook attached later is picked up by the next
--- p:reload().
function Pack:attach(name, hook)
  local fn = "pack.attach"
  if type(name) ~= "string" or name == "" then error(fn .. ": name must be a non-empty string", 2) end
  self.hooks[name] = hook
  return self
end

-- hot reload -----------------------------------------------------------------------------------------------
-- A cheap checksum, so a save within the same second that keeps the size is still noticed
-- (modification times are whole seconds).
local function checksum(s)
  local h = 5381
  for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
  return h
end

local function stamp(self)
  local st = self.opts.stat
  local mt, sz
  if st then
    local a, b = st(self.path)
    if type(a) == "table" then mt, sz = a.modtime or 0, a.size or 0 else mt, sz = a, b end
  else
    mt, sz = statPath(self.path)
  end
  local src
  if self.opts.read then src = self.opts.read(self.path) else src = readPath(self.path) end
  return tostring(mt) .. ":" .. tostring(sz) .. ":" .. (type(src) == "string" and checksum(src) or "?")
end

--- p:watch([interval]) -> p. Checks the file every interval seconds (0.5) in p:update(dt).
function Pack:watch(interval)
  local fn = "pack.watch"
  if not self.path then error(fn .. ": this pack was not loaded from a file", 2) end
  if interval ~= nil and not (isFinite(interval) and interval >= 0) then error(fn .. ": interval must be seconds >= 0", 2) end
  self.watching = true
  self.interval = interval or 0.5
  self.acc = self.interval
  self.seen = stamp(self)
  self.pending = nil
  return self
end

function Pack:unwatch() self.watching = false; return self end
function Pack:isWatching() return self.watching == true end

local function fire(list, ...)
  local errs = {}
  for _, f in ipairs(list) do
    local ok, e = pcall(f, ...)
    if not ok then errs[#errs + 1] = tostring(e) end
  end
  return errs
end

--- p:onReload(fn) -> unsubscribe. fn(p, warnings) runs after a reload that was applied.
function Pack:onReload(f)
  if type(f) ~= "function" then error("pack.onReload: fn must be a function", 2) end
  self.reloadFns = self.reloadFns or {}
  local list = self.reloadFns
  list[#list + 1] = f
  return function() for i, x in ipairs(list) do if x == f then table.remove(list, i); return true end end return false end
end

--- p:onError(fn) -> unsubscribe. fn(issues, p) runs when a reload fails; the previous pack keeps running.
function Pack:onError(f)
  if type(f) ~= "function" then error("pack.onError: fn must be a function", 2) end
  self.errorFns = self.errorFns or {}
  local list = self.errorFns
  list[#list + 1] = f
  return function() for i, x in ipairs(list) do if x == f then table.remove(list, i); return true end end return false end
end

local function failed(self, issues)
  self.lastError = issues
  fire(self.errorFns or {}, issues, self)
  return false, issues
end

--- p:reload() -> true, warnings, or false, issues. Reads, parses and validates the file first. If it is
--- broken, nothing live changes. If it is valid, definitions are replaced (see the notes at the top).
local function snapshotMacros(m)
  local snap = { order = {}, macros = {}, mods = {}, chains = {}, values = {} }
  for i, n in ipairs(m.order) do snap.order[i] = n end
  for k, d in pairs(m.macros) do
    snap.macros[k] = d
    local tgs, dmods = {}, {}
    for i, tg in ipairs(d.targets) do tgs[i] = tg end
    for i, mo in ipairs(d.mods) do dmods[i] = mo end
    snap.values[k] = { min = d.min, max = d.max, smooth = d.smooth, base = d.base, target = d.target,
      targets = tgs, mods = dmods }
  end
  for i, mo in ipairs(m.mods) do snap.mods[i] = mo end
  for i, ch in ipairs(m.chains) do snap.chains[i] = ch end
  return snap
end

local function restoreMacros(m, snap)
  m.order = snap.order
  m.macros = snap.macros
  m.mods = snap.mods
  m.chains = snap.chains
  for k, v in pairs(snap.values) do
    local d = m.macros[k]
    if d then
      d.min, d.max, d.smooth, d.base, d.target = v.min, v.max, v.smooth, v.base, v.target
      d.targets = v.targets
      d.mods = v.mods
    end
  end
  for _, mo in ipairs(m.mods) do mo.removed = false end
  for _, ch in ipairs(m.chains) do ch.removed = false end
  for _, d in pairs(m.macros) do
    for _, tg in ipairs(d.targets) do tg.removed = false end
    for _, mo in ipairs(d.mods) do mo.removed = false end
  end
end

function Pack:reload()
  if not self.path then return failed(self, { { path = "", message = "this pack was not loaded from a file", severity = "error" } }) end
  local data, issues = pack.loadFile(self.path, self.opts)
  if not data then return failed(self, issues) end
  local _, vi = pack.validate(data, { trusted = self.trusted, proj = self.proj })
  if hasErrors(vi) then return failed(self, vi) end
  local warnings = {}
  for _, i in ipairs(vi) do warnings[#warnings + 1] = i end
  local old = self.data

  if self.applied then
    if not deepEqual(old.project, data.project) then
      issue(warnings, "project", "project changed; restart to load it", "warn")
    end
    if not deepEqual(old.graph, data.graph) then
      issue(warnings, "graph", "graph changed; restart to rebuild it", "warn")
    end

    -- Stage & validate candidate definitions against real context before mutating live objects.
    local stageIssues = {}
    local stagedMacros = macrosMod.new{ clock = self.clock, rng = self.rng }
    for _, n in ipairs(self.macros.order) do
      if not (self.ownedMacros and self.ownedMacros[n]) then
        local d = self.macros.macros[n]
        pcall(stagedMacros.add, stagedMacros, n, { min = d.min, max = d.max, value = d.base, smooth = d.smooth })
      end
    end
    local stageProxy = {
      proj = self.proj, clock = self.clock, rng = self.rng, hooks = self.hooks,
      macros = stagedMacros, buses = self.buses,
      cues = cuesMod.new{ proj = self.proj, clock = self.clock, rng = self.rng, macros = stagedMacros, buses = self.buses },
      ownedMacros = {}, appliedMacros = {}, macroHandles = {}, modHandles = {},
      appliedElements = {}, appliedCues = {}, snapshots = {},
    }
    applyMacros(stageProxy, data, false, stageIssues)
    applyCues(stageProxy, data, stageIssues)
    applySnapshots(stageProxy, data, stageIssues)
    if hasErrors(stageIssues) then
      for _, si in ipairs(stageIssues) do warnings[#warnings + 1] = si end
      return failed(self, warnings)
    end

    -- Snapshot live state so even a late/injected installation error rolls back cleanly.
    local savedMacros = snapshotMacros(self.macros)
    local savedMacroHandles = self.macroHandles
    local savedModHandles = self.modHandles
    local savedOwnedMacros = copy(self.ownedMacros or {})
    local savedAppliedMacros = copy(self.appliedMacros or {})
    local savedBusStates, savedPackDucks, savedAppliedBuses, savedAppliedDucks, savedDuckEnabled
    if self.buses then
      savedBusStates = {}
      for _, name in ipairs(self.buses:getBusNames()) do
        local b = self.buses.buses[name]
        savedBusStates[name] = { gain = b.gain, gainNow = b.gainNow, fade = b.fade, mute = b.mute, solo = b.solo, budget = b.budget, priority = b.priority }
      end
      savedPackDucks = {}
      savedDuckEnabled = {}
      for i, d in ipairs(self.packDucks or {}) do
        savedPackDucks[i] = d
        savedDuckEnabled[d] = {
          enabled = d.enabled, cur = d.cur, engaged = d.engaged, holdLeft = d.holdLeft,
          pulses = d.pulses, holds = d.holds,
        }
      end
      savedAppliedBuses = copy(self.appliedBuses or {})
      savedAppliedDucks = copy(self.appliedDucks)
    end
    local savedCuesEl, savedCuesDef = {}, {}
    for k, v in pairs(self.cues.elements) do savedCuesEl[k] = v end
    for k, v in pairs(self.cues.cues) do savedCuesDef[k] = v end
    local savedAppliedEl = copy(self.appliedElements or {})
    local savedAppliedCues = copy(self.appliedCues or {})
    local savedSnapshots = self.snapshots

    applyMacros(self, data, true, warnings)
    if not hasErrors(warnings) then
      if self.buses then applyBuses(self, data, true, warnings)
      elseif data.buses ~= nil then issue(warnings, "buses", "buses were added; restart to apply them", "warn") end
    end
    if not hasErrors(warnings) then applyCues(self, data, warnings) end
    if not hasErrors(warnings) then applySnapshots(self, data, warnings) end

    if hasErrors(warnings) then
      -- Roll back all live state to pre-reload snapshot.
      for _, h in ipairs(self.macroHandles or {}) do pcall(h.remove, h) end
      for _, h in ipairs(self.modHandles or {}) do pcall(h.remove, h) end
      restoreMacros(self.macros, savedMacros)
      self.macroHandles = savedMacroHandles
      self.modHandles = savedModHandles
      self.ownedMacros = savedOwnedMacros
      self.appliedMacros = savedAppliedMacros
      if self.buses and savedBusStates then
        for name, st in pairs(savedBusStates) do
          if self.buses.buses[name] then
            -- LV47: setGain cancels a fade in progress. Put the saved gain and fade back directly.
            local live = self.buses.buses[name]
            live.gain = st.gain
            live.gainNow = st.gainNow
            live.fade = st.fade
            pcall(self.buses.mute, self.buses, name, st.mute)
            pcall(self.buses.solo, self.buses, name, st.solo)
            local bud = st.budget; if bud == nil then bud = false end
            pcall(self.buses.configure, self.buses, name, { budget = bud, priority = st.priority })
          end
        end
        for _, d in ipairs(self.packDucks or {}) do pcall(self.buses.removeDuck, self.buses, d) end
        for _, d in ipairs(savedPackDucks or {}) do
          local found = false
          for _, cur in ipairs(self.buses.ducks) do if cur == d then found = true; break end end
          if not found then self.buses.ducks[#self.buses.ducks + 1] = d end
          local snap = savedDuckEnabled and savedDuckEnabled[d]
          if snap then
            d.enabled = snap.enabled
            d.cur = snap.cur
            d.engaged = snap.engaged
            d.holdLeft = snap.holdLeft
            d.pulses = snap.pulses
            d.holds = snap.holds
          end
        end
        self.packDucks = savedPackDucks
        self.appliedBuses = savedAppliedBuses
        self.appliedDucks = savedAppliedDucks
      end
      self.cues.elements = savedCuesEl
      self.cues.cues = savedCuesDef
      self.appliedElements = savedAppliedEl
      self.appliedCues = savedAppliedCues
      self.snapshots = savedSnapshots
      return failed(self, warnings)
    end
  end

  self.data = data
  self.issues = warnings
  self.reloads = self.reloads + 1
  self.lastError = nil
  fire(self.reloadFns or {}, self, warnings)
  return true, warnings
end

--- p:update(dt) -> true, or nil, err. Call once per frame. When watching, polls the file every interval.
--- A change is read only once the stamp has stayed the same for one more poll, so a half-written save is
--- not read.
function Pack:update(dt)
  if not self.watching then return true end
  dt = dt or 0
  self.acc = self.acc + dt
  if self.acc < self.interval then return true end
  self.acc = 0
  local now = stamp(self)
  if self.pending then
    if now == self.pending then
      self.pending = nil
      self.seen = now
      self:reload()
    else
      self.pending = now
    end
  elseif now ~= self.seen then
    self.pending = now
  end
  return true
end

return pack

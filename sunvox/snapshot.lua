--- Snapshots for lovevox (F6): capture and restore controller values from last-written values.
--- require("sunvox.snapshot") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.snapshot") attaches to require("lib.sunvox") instead.
--
-- A snapshot is plain data:
--   { version = 1, modules = { [moduleName] = { { index, name, type, v, scaled, min, max, offset }, ... } } }
-- Controllers are keyed by index (and checked by name), so duplicate controller names survive.
-- Values lovevox wrote are stored exactly as written; untouched controllers store their real readback.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.snapshot$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local rangeArg = A.rangeArg

local snapshot = {}
local HUGE = math.huge
local function isFinite(v) return type(v) == "number" and v == v and v ~= HUGE and v ~= -HUGE end

local function checkProj(proj, fn)
  if type(proj) ~= "table" or type(proj.getModules) ~= "function" then error(fn .. ": proj must be a sunvox Project", 3) end
end

local function moduleList(proj)
  local out = {}
  for _, m in ipairs(proj:getModules()) do out[#out + 1] = m end
  return out
end

--- Capture controller values. Default: every module except Output.
function snapshot.capture(proj, moduleNames)
  local fn = "snapshot.capture"
  checkProj(proj, fn)
  if moduleNames ~= nil and type(moduleNames) ~= "table" then error(fn .. ": moduleNames must be an array of module names", 2) end
  local mods = moduleList(proj)
  local byName, dup = {}, {}
  for _, m in ipairs(mods) do
    if byName[m.name] then dup[m.name] = true end
    byName[m.name] = m
  end
  local chosen = {}
  if moduleNames then
    for _, n in ipairs(moduleNames) do
      if type(n) ~= "string" then error(fn .. ": module names must be strings", 2) end
      chosen[#chosen + 1] = n
    end
  else
    for _, m in ipairs(mods) do if m.index ~= 0 then chosen[#chosen + 1] = m.name end end
  end
  local dups = {}
  for _, n in ipairs(chosen) do if dup[n] then dups[n] = true end end
  if next(dups) then
    local names = {}
    for n in pairs(dups) do names[#names + 1] = "'" .. n .. "'" end
    table.sort(names)
    return nil, fn .. ": duplicate module names in the project: " .. table.concat(names, ", ") .. "; snapshots address modules by name"
  end
  local snap = { version = 1, modules = {} }
  for _, n in ipairs(chosen) do
    local m = byName[n]
    if not m then return nil, fn .. ": module '" .. n .. "' not found" end
    local list = {}
    for _, c in ipairs(proj:getCtls(n)) do
      local i = proj:ctlInfo(n, c.index)
      local v, scaled = proj:getLastWritten(n, c.index)
      if v == nil then v, scaled = i.value, 0 end
      list[#list + 1] = { index = c.index, name = i.name, type = i.type, v = v, scaled = scaled,
        min = i.min, max = i.max, offset = i.offset }
    end
    snap.modules[n] = list
  end
  return snap
end

local function checkSnap(snap, fn, level)
  if type(snap) ~= "table" or type(snap.modules) ~= "table" then error(fn .. ": snap must be a snapshot from snapshot.capture", level or 3) end
end

-- Convert a stored value to real, using the stored range.
local function toReal(e)
  if e.scaled == 0 then return e.v end
  if e.scaled == 2 then return e.v - e.offset end
  if e.max == e.min then return e.min end
  return e.min + e.v * (e.max - e.min) / 32768
end

--- Restore a snapshot. opts.seconds (default 0), opts.curve, opts.modules (subset).
--- Returns true, skipped | nil, err.
function snapshot.restore(proj, snap, opts)
  local fn = "snapshot.restore"
  checkProj(proj, fn)
  checkSnap(snap, fn)
  opts = opts or {}
  if type(opts) ~= "table" then error(fn .. ": opts must be a table", 2) end
  local seconds = opts.seconds == nil and 0 or opts.seconds
  rangeArg(seconds, fn, "opts.seconds", 0)
  local present = {}
  for _, m in ipairs(moduleList(proj)) do present[m.name] = m end
  local names = {}
  if opts.modules then
    if type(opts.modules) ~= "table" then error(fn .. ": opts.modules must be an array of module names", 2) end
    for _, n in ipairs(opts.modules) do names[#names + 1] = n end
  else
    for n in pairs(snap.modules) do names[#names + 1] = n end
    table.sort(names)
  end
  local skipped, refused = {}, {}
  for _, n in ipairs(names) do
    local list = snap.modules[n]
    if not list or not present[n] then
      skipped[#skipped + 1] = n
    else
      local ctls = {}
      for _, c in ipairs(proj:getCtls(n)) do ctls[c.index] = c.name end
      for _, e in ipairs(list) do
        local label = n .. "/" .. tostring(e.name)
        if ctls[e.index] ~= e.name then
          skipped[#skipped + 1] = label
        else
          local ok, r, err
          if e.type == "enum" or seconds == 0 then
            ok, r, err = pcall(proj.ctl, proj, n, e.index, e.v, { scaled = e.scaled })
          else
            ok, r, err = pcall(proj.ctlRamp, proj, n, e.index, e.v, seconds, opts.curve, { scaled = e.scaled })
          end
          if not ok then refused[#refused + 1] = label .. " (" .. tostring(r):gsub("^.-:%d+: ", "") .. ")"
          elseif r == nil and err ~= nil then refused[#refused + 1] = label .. " (" .. tostring(err) .. ")" end
        end
      end
    end
  end
  if #refused > 0 then
    return nil, fn .. ": the engine refused " .. #refused .. " controller(s): " .. table.concat(refused, "; "), skipped
  end
  return true, skipped
end

local function copyEntry(e)
  local c = {}
  for k, v in pairs(e) do c[k] = v end
  return c
end

--- Blend two snapshots. t 0 = a, 1 = b. Normal controllers interpolate in real units; enums switch at 0.5.
function snapshot.blend(a, b, t)
  local fn = "snapshot.blend"
  checkSnap(a, fn, 3)
  checkSnap(b, fn, 3)
  rangeArg(t, fn, "t", 0, 1)
  local out = { version = 1, modules = {} }
  local names, seen = {}, {}
  for n in pairs(a.modules) do names[#names + 1] = n; seen[n] = true end
  for n in pairs(b.modules) do if not seen[n] then names[#names + 1] = n end end
  for _, n in ipairs(names) do
    local la, lb = a.modules[n], b.modules[n]
    local list = {}
    if la and lb then
      local bByIndex = {}
      for _, e in ipairs(lb) do bByIndex[e.index] = e end
      local used = {}
      for _, ea in ipairs(la) do
        local eb = bByIndex[ea.index]
        if eb and eb.name == ea.name then
          used[ea.index] = true
          local c = copyEntry(ea)
          if ea.type == "enum" then
            local src = t < 0.5 and ea or eb
            c.v, c.scaled = src.v, src.scaled
          else
            c.v = toReal(ea) + (toReal(eb) - toReal(ea)) * t
            c.scaled = 0
          end
          list[#list + 1] = c
        else
          list[#list + 1] = copyEntry(ea)
        end
      end
      for _, eb in ipairs(lb) do
        if not used[eb.index] then
          local clash = false
          for _, ea in ipairs(la) do if ea.index == eb.index then clash = true end end
          if not clash then list[#list + 1] = copyEntry(eb) end
        end
      end
    else
      for _, e in ipairs(la or lb) do list[#list + 1] = copyEntry(e) end
    end
    out.modules[n] = list
  end
  return out
end

-- ---------------------------------------------------------------------------------------------------------
-- Text
-- ---------------------------------------------------------------------------------------------------------
local function escape(s)
  return (tostring(s):gsub("[%%%c]", function(ch) return ("%%%02X"):format(ch:byte()) end))
end
local function unescape(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end
local function num(v)
  if v == math.floor(v) then return tostring(math.tointeger and math.tointeger(v) or v) end
  return ("%.17g"):format(v)
end

function snapshot.toString(snap)
  checkSnap(snap, "snapshot.toString")
  local lines = { "lovevox-snapshot 1" }
  local names = {}
  for n in pairs(snap.modules) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do
    for _, e in ipairs(snap.modules[n]) do
      lines[#lines + 1] = table.concat({ escape(n), tostring(e.index), escape(e.name), e.type, num(e.v), tostring(e.scaled),
        num(e.min), num(e.max), num(e.offset) }, "\t")
    end
  end
  return table.concat(lines, "\n") .. "\n"
end

function snapshot.fromString(text)
  local fn = "snapshot.fromString"
  if type(text) ~= "string" then return nil, fn .. ": text must be a string" end
  local lines = {}
  -- CRLF (a file edited on Windows) and blank lines are accepted
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r$", "")
    if line ~= "" then lines[#lines + 1] = line end
  end
  if lines[1] ~= "lovevox-snapshot 1" then return nil, fn .. ": not a lovevox snapshot (expected header 'lovevox-snapshot 1')" end
  local snap = { version = 1, modules = {} }
  for k = 2, #lines do
    local f = {}
    for field in (lines[k] .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = field end
    if #f ~= 9 then return nil, ("%s: line %d has %d fields, expected 9"):format(fn, k, #f) end
    local e = { index = tonumber(f[2]), name = unescape(f[3]), type = f[4], v = tonumber(f[5]), scaled = tonumber(f[6]),
      min = tonumber(f[7]), max = tonumber(f[8]), offset = tonumber(f[9]) }
    local mod = unescape(f[1])
    -- tonumber only, never load(): numbers must be finite, index a whole number >= 0, scaled 0, 1 or 2
    if not (isFinite(e.index) and isFinite(e.v) and isFinite(e.min) and isFinite(e.max) and isFinite(e.offset))
        or (e.scaled ~= 0 and e.scaled ~= 1 and e.scaled ~= 2) or (e.type ~= "normal" and e.type ~= "enum")
        or e.index ~= math.floor(e.index) or e.index < 0 then
      return nil, ("%s: line %d is malformed"):format(fn, k)
    end
    snap.modules[mod] = snap.modules[mod] or {}
    local list = snap.modules[mod]
    list[#list + 1] = e
  end
  return snap
end

return snapshot

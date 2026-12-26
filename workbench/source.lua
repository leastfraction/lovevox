-- workbench/source.lua : edits a pack's source text in place, so comments, spacing and key order survive.
-- Works on .lua packs (a chunk that returns one table) and .json packs.
-- Paths are arrays of keys; numbers are 1-based positions in an array (or the numeric key in JSON-free Lua).

local S = {}

-- ---------------------------------------------------------------- scanning

local function isNameStart(c) return c ~= nil and (c:match("[%a_]") ~= nil) end
local function isName(c) return c ~= nil and (c:match("[%w_]") ~= nil) end

-- skip whitespace and comments starting at i; returns new index
local function skipLua(src, i)
  local n = #src
  while i <= n do
    local c = src:sub(i, i)
    if c:match("%s") then
      i = i + 1
    elseif src:sub(i, i + 1) == "--" then
      local eq = src:match("^%-%-%[(=*)%[", i)
      if eq then
        local close = "]" .. eq .. "]"
        local _, e = src:find(close, i + 4 + #eq, true)
        i = e and e + 1 or n + 1
      else
        local e = src:find("\n", i, true)
        i = e and e + 1 or n + 1
      end
    else
      break
    end
  end
  return i
end

local function skipJson(src, i)
  local n = #src
  while i <= n and src:sub(i, i):match("%s") do i = i + 1 end
  return i
end

local function longBracket(src, i)
  local eq = src:match("^%[(=*)%[", i)
  if not eq then return nil end
  local close = "]" .. eq .. "]"
  local _, e = src:find(close, i + 2 + #eq, true)
  return e or #src
end

local function quoted(src, i)
  local q = src:sub(i, i)
  local j = i + 1
  local n = #src
  while j <= n do
    local c = src:sub(j, j)
    if c == "\\" then j = j + 2
    elseif c == q then return j
    else j = j + 1 end
  end
  return n
end

-- ---------------------------------------------------------------- Lua parser

local parseLuaValue

local function luaString(src, s, e)
  local raw = src:sub(s, e)
  if raw:sub(1, 1) == "[" then
    local body = raw:match("^%[(=*)%[(.*)%]%1%]$")
    if body and body:sub(1, 1) == "\n" then body = body:sub(2) end
    return body
  end
  local body = raw:sub(2, -2)
  body = body:gsub("\\(%d%d?%d?)", function(d) return string.char(tonumber(d)) end)
  body = body:gsub("\\(.)", function(c)
    return ({ n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v" })[c] or c
  end)
  return body
end

local function parseLuaTable(src, i)
  local node = { kind = "table", s = i, entries = {} }
  i = i + 1
  local arrayN = 0
  while true do
    i = skipLua(src, i)
    local c = src:sub(i, i)
    if c == "}" or c == "" then
      node.e = i
      return node, i + 1
    end
    local entry = { s = i }
    local c2 = src:sub(i + 1, i + 1)
    if c == "[" and c2 ~= "[" and c2 ~= "=" then
      -- [key] = value
      local j = skipLua(src, i + 1)
      local key
      local kc = src:sub(j, j)
      if kc == '"' or kc == "'" then
        local e = quoted(src, j)
        key = luaString(src, j, e)
        entry.keyS, entry.keyE = j, e
        j = e + 1
      else
        local num = src:match("^%-?[%w%.]+", j)
        key = tonumber(num)
        entry.keyS, entry.keyE = j, j + #num - 1
        j = j + #num
      end
      j = skipLua(src, j)
      j = skipLua(src, j + 1) -- ']'
      j = skipLua(src, j + 1) -- '='
      local v, ni = parseLuaValue(src, j)
      entry.key, entry.value = key, v
      i = ni
    elseif isNameStart(c) and (function()
        local _, e = src:find("^[%a_][%w_]*", i)
        local k = skipLua(src, e + 1)
        return src:sub(k, k) == "=" and src:sub(k + 1, k + 1) ~= "="
      end)() then
      local _, e = src:find("^[%a_][%w_]*", i)
      entry.key = src:sub(i, e)
      entry.keyS, entry.keyE = i, e
      local j = skipLua(src, e + 1)
      j = skipLua(src, j + 1)
      local v, ni = parseLuaValue(src, j)
      entry.value = v
      i = ni
    else
      arrayN = arrayN + 1
      local v, ni = parseLuaValue(src, i)
      entry.index, entry.value = arrayN, v
      i = ni
    end
    entry.e = entry.value.e
    i = skipLua(src, i)
    if src:sub(i, i) == "," or src:sub(i, i) == ";" then
      entry.comma = i
      i = i + 1
    end
    node.entries[#node.entries + 1] = entry
    if i <= entry.s then error("cannot parse entry at " .. entry.s) end
  end
end

parseLuaValue = function(src, i)
  i = skipLua(src, i)
  local c = src:sub(i, i)
  if c == "{" then return parseLuaTable(src, i) end
  local node = { kind = "value", s = i }
  if c == '"' or c == "'" then
    node.e = quoted(src, i)
    node.vtype, node.value = "string", luaString(src, i, node.e)
    return node, node.e + 1
  end
  local lb = longBracket(src, i)
  if lb then
    node.e = lb
    node.vtype, node.value = "string", luaString(src, i, lb)
    return node, lb + 1
  end
  -- number, boolean, nil, or a simple expression such as -3 or 1/12: read to a separator at depth 0
  local j, depth = i, 0
  local n = #src
  while j <= n do
    local d = src:sub(j, j)
    if d == '"' or d == "'" then j = quoted(src, j) + 1
    elseif (d == "(" or d == "{") then depth = depth + 1; j = j + 1
    elseif d == ")" then depth = depth - 1; j = j + 1
    elseif d == "}" and depth == 0 then break
    elseif d == "}" then depth = depth - 1; j = j + 1
    elseif (d == "," or d == ";") and depth == 0 then break
    elseif d == "-" and src:sub(j + 1, j + 1) == "-" and depth == 0 then break
    else j = j + 1 end
    if j <= i then j = i + 1 end
  end
  local e = j - 1
  while e > i and src:sub(e, e):match("%s") do e = e - 1 end
  node.e = e
  local raw = src:sub(i, e)
  if raw == "true" then node.vtype, node.value = "boolean", true
  elseif raw == "false" then node.vtype, node.value = "boolean", false
  elseif raw == "nil" then node.vtype, node.value = "nil", nil
  elseif tonumber(raw) then node.vtype, node.value = "number", tonumber(raw)
  else node.vtype, node.value = "expr", raw end
  return node, j
end

-- ---------------------------------------------------------------- JSON parser

local parseJsonValue

local function jsonString(src, i)
  local e = quoted(src, i)
  local body = src:sub(i + 1, e - 1)
  body = body:gsub("\\u(%x%x%x%x)", function(h)
    local cp = tonumber(h, 16)
    if cp < 128 then return string.char(cp) end
    return "?"
  end)
  body = body:gsub("\\(.)", function(c) return ({ n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" })[c] or c end)
  return body, e
end

local function parseJsonTable(src, i)
  local object = src:sub(i, i) == "{"
  local close = object and "}" or "]"
  local node = { kind = "table", s = i, entries = {}, object = object }
  i = skipJson(src, i + 1)
  local arrayN = 0
  while true do
    local c = src:sub(i, i)
    if c == close or c == "" then
      node.e = i
      return node, i + 1
    end
    local entry = { s = i }
    if object then
      local key, e = jsonString(src, i)
      entry.key, entry.keyS, entry.keyE = key, i, e
      i = skipJson(src, e + 1)
      i = skipJson(src, i + 1) -- ':'
    else
      arrayN = arrayN + 1
      entry.index = arrayN
    end
    local v, ni = parseJsonValue(src, i)
    entry.value = v
    entry.e = v.e
    i = skipJson(src, ni)
    if src:sub(i, i) == "," then entry.comma = i; i = skipJson(src, i + 1) end
    node.entries[#node.entries + 1] = entry
    if i <= entry.s then error("cannot parse entry at " .. entry.s) end
  end
end

parseJsonValue = function(src, i)
  i = skipJson(src, i)
  local c = src:sub(i, i)
  if c == "{" or c == "[" then return parseJsonTable(src, i) end
  local node = { kind = "value", s = i }
  if c == '"' then
    local v, e = jsonString(src, i)
    node.e, node.vtype, node.value = e, "string", v
    return node, e + 1
  end
  local j = i
  while j <= #src and not src:sub(j, j):match("[%s,%]}]") do j = j + 1 end
  node.e = j - 1
  local raw = src:sub(i, node.e)
  if raw == "true" then node.vtype, node.value = "boolean", true
  elseif raw == "false" then node.vtype, node.value = "boolean", false
  elseif raw == "null" then node.vtype, node.value = "nil", nil
  else node.vtype, node.value = "number", tonumber(raw) end
  return node, j
end

-- ---------------------------------------------------------------- documents

--- Parse source text. format is "lua" or "json". Returns a document or nil, err.
function S.parse(src, format)
  local doc = { src = src, format = format or "lua" }
  local ok, err = pcall(function()
    if doc.format == "json" then
      doc.root = parseJsonValue(src, 1)
    else
      local i = skipLua(src, 1)
      if src:sub(1, 3) == "\239\187\191" then i = skipLua(src, 4) end
      if src:sub(i, i + 5) == "return" and not isName(src:sub(i + 6, i + 6)) then i = i + 6 end
      i = skipLua(src, i)
      doc.root = parseLuaValue(src, i)
    end
  end)
  if not ok then return nil, tostring(err) end
  if not doc.root or doc.root.kind ~= "table" then return nil, "the pack source is not a table" end
  return doc
end

local function findEntry(node, key)
  if node.kind ~= "table" then return nil end
  for _, e in ipairs(node.entries) do
    if type(key) == "number" then
      if e.index == key or e.key == key then return e end
    elseif e.key == key then
      return e
    end
  end
  return nil
end

--- The entry and its parent table for a path, or nil.
function S.entry(doc, path)
  local node = doc.root
  for i = 1, #path - 1 do
    local e = findEntry(node, path[i])
    if not e then return nil end
    node = e.value
  end
  local e = findEntry(node, path[#path])
  return e, node
end

function S.get(doc, path)
  local e = S.entry(doc, path)
  return e and e.value or nil
end

-- ---------------------------------------------------------------- writing values

local function luaQuote(s)
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
  return '"' .. s .. '"'
end

local function jsonQuote(s)
  s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t")
  return '"' .. s .. '"'
end

local function numText(v)
  if v ~= v or v == math.huge or v == -math.huge then return "0" end
  if v == math.floor(v) and math.abs(v) < 1e15 then return ("%d"):format(v) end
  local s = ("%.6f"):format(v):gsub("0+$", ""):gsub("%.$", "")
  return s
end

local function isArray(t)
  local n = 0
  for k in pairs(t) do
    if type(k) ~= "number" then return false end
    n = n + 1
  end
  return n == #t
end

local function sortedKeys(t)
  local ks = {}
  for k in pairs(t) do ks[#ks + 1] = k end
  table.sort(ks, function(a, b)
    if type(a) == type(b) then return tostring(a) < tostring(b) end
    return type(a) == "number"
  end)
  return ks
end

local function luaKey(k)
  if type(k) == "number" then return "[" .. numText(k) .. "]" end
  if type(k) == "string" and k:match("^[%a_][%w_]*$") then return k end
  return "[" .. luaQuote(tostring(k)) .. "]"
end

--- Text for a Lua value. Tables are written on one line, or one entry per line when long.
function S.luaValue(v, indent)
  indent = indent or ""
  local t = type(v)
  if t == "string" then return luaQuote(v) end
  if t == "number" then return numText(v) end
  if t == "boolean" then return tostring(v) end
  if t == "nil" then return "nil" end
  if t ~= "table" then return "nil" end
  local parts = {}
  if isArray(v) then
    for _, x in ipairs(v) do parts[#parts + 1] = S.luaValue(x, indent .. "  ") end
  else
    for _, k in ipairs(sortedKeys(v)) do
      parts[#parts + 1] = luaKey(k) .. " = " .. S.luaValue(v[k], indent .. "  ")
    end
  end
  local one = "{ " .. table.concat(parts, ", ") .. " }"
  if #parts == 0 then return "{}" end
  if #one + #indent <= 100 and not one:find("\n", 1, true) then return one end
  -- a long table still keeps each short entry on one line, as captured snapshots are written
  local lines = {}
  for _, p in ipairs(parts) do lines[#lines + 1] = (p:gsub("\n%s*", " "):gsub("%s+", " ")) end
  for i, p in ipairs(lines) do if #p <= 160 then parts[i] = (p:gsub(",(%s*})", "%1"):gsub(",(%s*])", "%1")) end end
  return "{\n" .. indent .. "  " .. table.concat(parts, ",\n" .. indent .. "  ") .. ",\n" .. indent .. "}"
end

function S.jsonValue(v, indent)
  indent = indent or ""
  local t = type(v)
  if t == "string" then return jsonQuote(v) end
  if t == "number" then return numText(v) end
  if t == "boolean" then return tostring(v) end
  if t == "nil" then return "null" end
  if t ~= "table" then return "null" end
  local parts = {}
  local arr = isArray(v)
  if arr then
    for _, x in ipairs(v) do parts[#parts + 1] = S.jsonValue(x, indent .. "  ") end
  else
    for _, k in ipairs(sortedKeys(v)) do
      parts[#parts + 1] = jsonQuote(tostring(k)) .. ": " .. S.jsonValue(v[k], indent .. "  ")
    end
  end
  if #parts == 0 then return arr and "[]" or "{}" end
  local open, close = "{", "}"
  if arr then open, close = "[", "]" end
  local one = open .. " " .. table.concat(parts, ", ") .. " " .. close
  if #one + #indent <= 100 then return one end
  return open .. "\n" .. indent .. "  " .. table.concat(parts, ",\n" .. indent .. "  ") .. "\n" .. indent .. close
end

local function valueText(doc, v, indent)
  if doc.format == "json" then return S.jsonValue(v, indent) end
  return S.luaValue(v, indent)
end

local function lineIndent(src, pos)
  local ls = src:sub(1, pos - 1):match("\n([^\n]*)$") or src:sub(1, pos - 1)
  return ls:match("^(%s*)") or ""
end

local function splice(doc, s, e, text)
  doc.src = doc.src:sub(1, s - 1) .. text .. doc.src:sub(e + 1)
end

local function reparse(doc)
  local fresh, err = S.parse(doc.src, doc.format)
  if not fresh then return nil, err end
  doc.root = fresh.root
  return true
end

local function checkSyntax(doc)
  if doc.format == "json" then return true end
  local c, err = loadstring(doc.src)
  if not c then return nil, err end
  return true
end

--- Replace the value at path. Returns true or nil, err.
function S.set(doc, path, value)
  local e = S.entry(doc, path)
  if not e then return S.insert(doc, path, value) end
  local v = e.value
  splice(doc, v.s, v.e, valueText(doc, value, lineIndent(doc.src, e.s)))
  return reparse(doc)
end

local function keyText(doc, key)
  if doc.format == "json" then return jsonQuote(tostring(key)) end
  return luaKey(key)
end

--- Add a new entry at path (the last element names the new key or is the next array index).
function S.insert(doc, path, value)
  local parentPath = {}
  for i = 1, #path - 1 do parentPath[i] = path[i] end
  local parent
  if #parentPath == 0 then parent = doc.root
  else
    local pe = S.entry(doc, parentPath)
    parent = pe and pe.value
  end
  if not parent or parent.kind ~= "table" then
    -- create the missing parent table, e.g. snapshots when the pack has none
    if #parentPath == 0 then return nil, "no parent" end
    local ok, err = S.insert(doc, parentPath, {})
    if not ok then return nil, err end
    return S.insert(doc, path, value)
  end
  local src = doc.src
  local key = path[#path]
  local entries = parent.entries
  local last = entries[#entries]
  local multiline = src:sub(parent.s, parent.e):find("\n", 1, true) ~= nil
  local indent
  if last then indent = lineIndent(src, last.s) else indent = lineIndent(src, parent.s) .. "  " end
  local sep = doc.format == "json" and ": " or " = "
  local piece
  local isArr = type(key) == "number" and (not last or last.index ~= nil)
  if doc.format == "json" and parent.object == false then isArr = true end
  if isArr then piece = valueText(doc, value, indent)
  else piece = keyText(doc, key) .. sep .. valueText(doc, value, indent) end

  if not last then
    local inner = multiline and ("\n" .. indent .. piece .. "\n" .. lineIndent(src, parent.s)) or (" " .. piece .. " ")
    splice(doc, parent.s + 1, parent.e - 1, inner)
    return reparse(doc)
  end
  local at = last.comma or last.e
  local text
  if last.comma then
    text = multiline and (",\n" .. indent .. piece) or (", " .. piece)
    splice(doc, at, at - 1, text)
  else
    text = multiline and (",\n" .. indent .. piece) or (", " .. piece)
    splice(doc, last.e + 1, last.e, text)
  end
  return reparse(doc)
end

--- Remove the entry at path, with its comma and, if it sits alone on its lines, those lines.
function S.remove(doc, path)
  local e, parent = S.entry(doc, path)
  if not e then return nil, "not found" end
  local src = doc.src
  local s, f = e.s, e.comma or e.e
  if not e.comma then
    -- last entry: take the comma before it, if any
    local prev
    for i, x in ipairs(parent.entries) do if x == e then prev = parent.entries[i - 1] end end
    if prev and prev.comma then s = prev.comma end
  end
  -- trailing comment on the same line
  local lineEnd = src:find("\n", f + 1, true) or (#src + 1)
  local rest = src:sub(f + 1, lineEnd - 1)
  if rest:match("^%s*%-%-") or rest:match("^%s*$") then
    f = lineEnd
    local lineStart = (src:sub(1, s - 1):match(".*\n()") or 1)
    if src:sub(lineStart, s - 1):match("^%s*$") then s = lineStart end
  end
  splice(doc, s, f, "")
  return reparse(doc)
end

--- Rename a keyed entry, keeping its value text.
function S.rename(doc, path, newKey)
  local e = S.entry(doc, path)
  if not e or not e.keyS then return nil, "not found" end
  local text = keyText(doc, newKey)
  if doc.format ~= "json" and type(newKey) == "string" and newKey:match("^[%a_][%w_]*$") then text = newKey end
  splice(doc, e.keyS, e.keyE, text)
  return reparse(doc)
end

--- Swap two array entries at parentPath, positions i and j. Comments between them stay put.
function S.swap(doc, parentPath, i, j)
  local parent
  if #parentPath == 0 then parent = doc.root
  else
    local pe = S.entry(doc, parentPath)
    parent = pe and pe.value
  end
  if not parent then return nil, "not found" end
  local a, b = findEntry(parent, i), findEntry(parent, j)
  if not a or not b then return nil, "not found" end
  if a.s > b.s then a, b = b, a end
  local src = doc.src
  local ta, tb = src:sub(a.s, a.e), src:sub(b.s, b.e)
  doc.src = src:sub(1, a.s - 1) .. tb .. src:sub(a.e + 1, b.s - 1) .. ta .. src:sub(b.e + 1)
  return reparse(doc)
end

--- Array length at path (path to the array itself; empty path is the root).
function S.count(doc, path)
  local node
  if #path == 0 then node = doc.root
  else
    local e = S.entry(doc, path)
    node = e and e.value
  end
  if not node or node.kind ~= "table" then return 0 end
  local n = 0
  for _, e in ipairs(node.entries) do if e.index then n = n + 1 end end
  return n
end

return S

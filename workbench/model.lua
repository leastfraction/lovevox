-- workbench/model.lua : the workbench's plain logic, with no drawing and no audio.
-- Browser listings and search, audition parameters, keyboard layout, and a small spectrum.
-- Kept apart from main.lua so the headless tests can check it directly.

local model = {}

-- set by main.lua so string notes such as "C6" can seed the audition note
model.noteNumber = nil
local function noteNumber(s) return model.noteNumber(s) end

model.TABS = { "sources", "elements", "cues", "scenes" }
model.TAB_LABELS = { sources = "Sources", elements = "Elements", cues = "Cues", scenes = "Scenes" }

local function sortedKeys(t)
  local out = {}
  for k in pairs(t or {}) do out[#out + 1] = k end
  table.sort(out)
  return out
end
model.sortedKeys = sortedKeys

--- Case-insensitive plain substring match. An empty query matches everything.
function model.matches(text, query)
  if query == nil or query == "" then return true end
  return tostring(text):lower():find(tostring(query):lower(), 1, true) ~= nil
end

--- The pack's one source: its project file or its code graph. A pack has at most one.
--- info = { project = path or nil, graph = bool, modules = number, patterns = number }
function model.sources(info)
  local out = {}
  if not info then return out end
  if info.project then
    out[1] = { kind = "source", name = info.project, tag = "SONG", detail = (info.patterns or 0) .. " patterns" }
  elseif info.graph then
    out[1] = { kind = "source", name = "graph", tag = "CODE GRAPH", detail = (info.modules or 0) .. " modules" }
  end
  return out
end

--- Browser rows for a tab, filtered by the search text.
--- data is the pack's data table (p:getData()); info describes the source (see model.sources).
function model.browser(data, info, tab, query)
  data = data or {}
  local rows = {}
  if tab == "sources" then
    for _, s in ipairs(model.sources(info)) do
      if model.matches(s.name, query) or model.matches(s.tag, query) then rows[#rows + 1] = s end
    end
  elseif tab == "elements" then
    for _, name in ipairs(sortedKeys(data.elements)) do
      if model.matches(name, query) then
        local e = data.elements[name]
        rows[#rows + 1] = { kind = "element", name = name, tag = tostring(e.module or ""), def = e }
      end
    end
  elseif tab == "cues" then
    for _, name in ipairs(sortedKeys(data.cues)) do
      if model.matches(name, query) then
        local c = data.cues[name]
        local steps = (type(c) == "table" and c.steps) or c
        local n = type(steps) == "table" and #steps or 0
        rows[#rows + 1] = { kind = "cue", name = name, tag = n .. (n == 1 and " step" or " steps"), def = c }
      end
    end
  elseif tab == "scenes" then
    for _, name in ipairs(sortedKeys(data.snapshots)) do
      if model.matches(name, query) then
        rows[#rows + 1] = { kind = "scene", name = name, tag = "snapshot" }
      end
    end
  end
  return rows
end

--- Steps of a cue definition, whichever way the cue was written.
function model.cueSteps(c)
  if type(c) ~= "table" then return {} end
  if type(c.steps) == "table" then return c.steps end
  return c
end

--- One readable line for a cue step.
function model.describeStep(s)
  if type(s) ~= "table" then return tostring(s) end
  local parts = {}
  if s.element then parts[#parts + 1] = "element " .. tostring(s.element) end
  if s.cue then parts[#parts + 1] = "cue " .. tostring(s.cue) end
  if s.macro then parts[#parts + 1] = ("macro %s -> %s"):format(tostring(s.macro), tostring(s.to)) end
  if s.module and s.ctl then parts[#parts + 1] = ("%s.%s = %s"):format(tostring(s.module), tostring(s.ctl), tostring(s.value)) end
  if s.emit then parts[#parts + 1] = "emit " .. tostring(s.emit) end
  if s.stop then parts[#parts + 1] = "stop " .. tostring(s.stop) end
  if s.fn then parts[#parts + 1] = "function" end
  if s.note then parts[#parts + 1] = "note " .. tostring(s.note) end
  if #parts == 0 and s.module and s.note then parts[#parts + 1] = tostring(s.module) end
  local when = ""
  if s.at then when = (" @%.2fs"):format(s.at)
  elseif s.atBeats then when = (" @%g beats"):format(s.atBeats)
  elseif s.quant then when = " @" .. tostring(s.quant) end
  return table.concat(parts, ", ") .. when
end

-- audition parameters ---------------------------------------------------------------------------------------

model.AUDITION_DEFAULTS = {
  note = 60, vel = 0.8, duration = 0.4, bend = 0,
  rapid = false, rapidRate = 8, testJitter = false,
  octave = 4,
}

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
model.clamp = clamp

--- A fresh audition state, optionally seeded from an element definition.
function model.newAudition(def)
  local a = {}
  for k, v in pairs(model.AUDITION_DEFAULTS) do a[k] = v end
  if type(def) == "table" then
    if type(def.vel) == "number" then a.vel = clamp(def.vel, 0, 1) end
    if type(def.duration) == "number" then a.duration = clamp(def.duration, 0.02, 8) end
    if type(def.note) == "number" then a.note = clamp(math.floor(def.note + 0.5), 0, 127)
  elseif type(def.note) == "string" and noteNumber then
    local ok, n = pcall(noteNumber, def.note)
    if ok and n then a.note = clamp(n, 0, 127) end
  end
  end
  return a
end

--- Set one audition parameter, clamped to its range. Returns the stored value, or nil for an unknown key.
function model.setAudition(a, key, value)
  if type(value) ~= "number" or value ~= value then return nil end
  if key == "note" then a.note = clamp(math.floor(value + 0.5), 0, 127)
  elseif key == "vel" then a.vel = clamp(value, 0, 1)
  elseif key == "duration" then a.duration = clamp(value, 0.02, 8)
  elseif key == "bend" then a.bend = clamp(value, -12, 12)
  elseif key == "octave" then a.octave = clamp(math.floor(value + 0.5), 0, 8)
  elseif key == "rapidRate" then a.rapidRate = clamp(value, 1, 20)
  else return nil end
  return a[key]
end

local NOTE_NAMES = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" }

--- MIDI note number to a name such as "C4" (60 = C4).
function model.noteName(n)
  n = clamp(math.floor((n or 0) + 0.5), 0, 127)
  return NOTE_NAMES[n % 12 + 1] .. tostring(math.floor(n / 12) - 1)
end

--- Keyboard layout for `octaves` octaves starting at MIDI note `first`.
--- Returns white keys and black keys, each { note = , index = position among white keys }.
function model.keyboard(first, octaves)
  local white, black = {}, {}
  -- SunVox note numbers: C0 is 1, so a C has (note - 1) % 12 == 0
  local isBlack = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true }
  local wi = 0
  for i = 0, octaves * 12 do
    local n = first + i
    if n > 127 then break end
    if isBlack[(n - 1) % 12] then
      black[#black + 1] = { note = n, after = wi }
    else
      wi = wi + 1
      white[#white + 1] = { note = n, index = wi }
    end
  end
  return white, black
end

--- Magnitude spectrum of int16 samples, `bins` logarithmic bands from ~40 Hz to Nyquist.
--- Returns an array of 0..1 values. A plain DFT over a decimated window; small and good enough for a display.
function model.spectrum(buf, n, bins, rate)
  bins = bins or 32
  rate = rate or 48000
  local out = {}
  for b = 1, bins do out[b] = 0 end
  if not buf or not n or n < 8 then return out end
  local N = math.min(n, 1024)
  local fLo, fHi = 40, rate / 2
  for b = 1, bins do
    local f = fLo * (fHi / fLo) ^ ((b - 0.5) / bins)
    local w = 2 * math.pi * f / rate
    local re, im = 0, 0
    for i = 0, N - 1 do
      local win = 0.5 - 0.5 * math.cos(2 * math.pi * i / (N - 1))
      local s = buf[i] / 32768 * win
      re = re + s * math.cos(w * i)
      im = im - s * math.sin(w * i)
    end
    local mag = math.sqrt(re * re + im * im) / (N / 4)
    local db = 20 * math.log10(mag + 1e-9)
    out[b] = clamp((db + 72) / 72, 0, 1)
  end
  return out
end

return model

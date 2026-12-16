--- Scales, chords, ratios and microtonal notes for lovevox (F2).
--- require("sunvox.music") from the repo root. A vendored copy loaded as
--- require("lib.sunvox.music") attaches to require("lib.sunvox") instead.
--
-- Notes are SunVox note numbers and may be fractional (58.5 = a quarter tone above SunVox's A4, note 58).
-- Inputs take a name ("C4", "F#3", "Bb2") or a finite number 1..127.
--
-- Reference pitch. By default frequencies follow the SunVox grid (BASEFREQ 16.333984375, so A4 is ~439.5 Hz).
-- music.setReference(440) switches music.noteToFreq and everything built on it (getFreq, playNote, playChord)
-- to A4 = 440 Hz. This local upvalue is the module's only state; it does not touch sunvox.lua or the clock.
-- Under a reference every played note goes through proj:noteFreq (NOTECMD_SET_PITCH), integer notes included.

local loadedAs = ...
local parentName = "sunvox"
if type(loadedAs) == "string" then
  local parent = loadedAs:match("^(.*)%.music$")
  if parent and parent ~= "" then parentName = parent end
end
local sunvox = require(parentName)
local A = sunvox._args
local finiteArg, rangeArg, positiveArg, intArg = A.finiteArg, A.rangeArg, A.positiveArg, A.intArg

local music = {}
local reference                                  -- nil = SunVox grid; otherwise A4 in Hz

-- ---------------------------------------------------------------------------------------------------------
-- Conversions
-- ---------------------------------------------------------------------------------------------------------
local LN2 = math.log(2)
local function log2(x) return math.log(x) / LN2 end

--- Cents in a frequency ratio (3/2 -> ~701.955).
function music.ratioToCents(ratio)
  positiveArg(ratio, "music.ratioToCents", "ratio")
  return 1200 * log2(ratio)
end
--- Frequency ratio of an interval in cents (1200 -> 2).
function music.centsToRatio(cents)
  finiteArg(cents, "music.centsToRatio", "cents")
  return 2 ^ (cents / 1200)
end
--- Semitones in a frequency ratio (2 -> 12).
function music.ratioToSemitones(ratio)
  positiveArg(ratio, "music.ratioToSemitones", "ratio")
  return 12 * log2(ratio)
end

-- ---------------------------------------------------------------------------------------------------------
-- Reference pitch
-- ---------------------------------------------------------------------------------------------------------
--- Set the A4 reference in Hz (e.g. 440), or nil to return to the SunVox grid (A4 ~439.5 Hz).
function music.setReference(a4Hz)
  if a4Hz ~= nil then positiveArg(a4Hz, "music.setReference", "a4Hz") end
  reference = a4Hz
end
--- The A4 reference in Hz, or nil on the SunVox grid.
function music.getReference() return reference end

-- A note argument: a name, or a finite number 1..127 (fractional allowed).
local function noteArg(v, fn, name, level)
  local n
  if type(v) == "string" then
    local ok, r = pcall(sunvox.noteNumber, v)
    if not ok then
      error(("%s: %s is not a note: %s"):format(fn, name, (tostring(r):gsub("^.-:%d+: ", ""))), (level or 2) + 1)
    end
    n = r
  elseif type(v) == "number" then
    n = v
  end
  if n == nil or n ~= n or n == math.huge or n == -math.huge or n < 1 or n > 127 then
    error(("%s: %s must be a note name (e.g. 'C4', 'F#3', 'Bb2') or a finite number 1..127, got %s"):format(
      fn, name, type(v) == "number" and tostring(v) or (type(v) == "string" and ("'" .. v .. "'") or type(v))), (level or 2) + 1)
  end
  return n
end

--- Hz of a (possibly fractional) note under the current reference.
function music.noteToFreq(note)
  local n = noteArg(note, "music.noteToFreq", "note")
  if reference then return reference * 2 ^ ((n - 58) / 12) end
  return sunvox.noteToFreq(n)
end

-- ---------------------------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------------------------
music.SCALES = {
  major = { 0, 2, 4, 5, 7, 9, 11 },
  minor = { 0, 2, 3, 5, 7, 8, 10 },
  harmonicMinor = { 0, 2, 3, 5, 7, 8, 11 },
  melodicMinor = { 0, 2, 3, 5, 7, 9, 11 },
  dorian = { 0, 2, 3, 5, 7, 9, 10 },
  phrygian = { 0, 1, 3, 5, 7, 8, 10 },
  lydian = { 0, 2, 4, 6, 7, 9, 11 },
  mixolydian = { 0, 2, 4, 5, 7, 9, 10 },
  locrian = { 0, 1, 3, 5, 6, 8, 10 },
  majorPentatonic = { 0, 2, 4, 7, 9 },
  minorPentatonic = { 0, 3, 5, 7, 10 },
  blues = { 0, 3, 5, 6, 7, 10 },
  wholeTone = { 0, 2, 4, 6, 8, 10 },
  chromatic = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 },
}
music.CHORDS = {
  maj = { 0, 4, 7 },
  min = { 0, 3, 7 },
  dim = { 0, 3, 6 },
  aug = { 0, 4, 8 },
  sus2 = { 0, 2, 7 },
  sus4 = { 0, 5, 7 },
  maj7 = { 0, 4, 7, 11 },
  min7 = { 0, 3, 7, 10 },
  dom7 = { 0, 4, 7, 10 },
  dim7 = { 0, 3, 6, 9 },
  m7b5 = { 0, 3, 6, 10 },
  add9 = { 0, 4, 7, 14 },
  power = { 0, 7 },
}

local function sortedKeys(t)
  local k = {}
  for n in pairs(t) do k[#k + 1] = n end
  table.sort(k)
  return table.concat(k, ", ")
end
local function copy(t) local o = {}; for i = 1, #t do o[i] = t[i] end; return o end
local function isFinite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
local function show(v) return type(v) == "string" and ("'" .. v .. "'") or (type(v) == "number" and tostring(v) or type(v)) end

-- ---------------------------------------------------------------------------------------------------------
-- Scales
-- ---------------------------------------------------------------------------------------------------------
local Scale = {}
Scale.__index = Scale

local function newScaleObject(root, steps, period, ratios, periodRatio)
  return setmetatable({ root = root, steps = steps, period = period, size = #steps, ratios = ratios,
    _periodRatio = periodRatio }, Scale)
end

local function checkSteps(steps, fn, level)
  if type(steps) ~= "table" or #steps == 0 then
    error(fn .. ": steps must be a non-empty array of semitone steps starting at 0", level + 1)
  end
  for i = 1, #steps do
    local s = steps[i]
    if not isFinite(s) then
      error(("%s: steps[%d] must be a finite number, got %s"):format(fn, i, show(s)), level + 1)
    end
    if i == 1 and s ~= 0 then
      error(("%s: steps must start at 0 (the root), got %s"):format(fn, tostring(s)), level + 1)
    end
    if s < 0 or s >= 12 then
      error(("%s: steps[%d] = %s is outside 0..12 (each step is below the octave)"):format(fn, i, tostring(s)), level + 1)
    end
    if i > 1 and s <= steps[i - 1] then
      error(("%s: steps must be ascending, but steps[%d] = %s follows %s"):format(fn, i, tostring(s), tostring(steps[i - 1])), level + 1)
    end
  end
end

--- A scale on `root` (note name or 1..127). kind: a music.SCALES name, or an array of semitone steps
--- (fractional allowed), ascending, first 0, each < 12.
function music.newScale(root, kind)
  local r = noteArg(root, "music.newScale", "root")
  local steps
  if type(kind) == "string" then
    steps = music.SCALES[kind]
    if not steps then
      error(("music.newScale: unknown scale '%s'. Valid: %s (or an array of steps)"):format(kind, sortedKeys(music.SCALES)), 2)
    end
  elseif type(kind) == "table" then
    checkSteps(kind, "music.newScale", 2)
    steps = kind
  else
    error(("music.newScale: kind must be a scale name or an array of steps, got %s. Valid names: %s"):format(show(kind), sortedKeys(music.SCALES)), 2)
  end
  return newScaleObject(r, copy(steps), 12, nil, 2)
end

local function periodArg(periodRatio, fn)
  if periodRatio == nil then return 2 end
  if not isFinite(periodRatio) or periodRatio <= 1 then
    error(("%s: periodRatio must be a finite number > 1 (2 = octave, 3 = tritave), got %s"):format(fn, show(periodRatio)), 3)
  end
  return periodRatio
end

--- Equal division of the period: `divisions` equal steps per period (19, 24, 31...). periodRatio default 2
--- (octave); 3 = Bohlen-Pierce tritave.
function music.newEdoScale(root, divisions, periodRatio)
  local r = noteArg(root, "music.newEdoScale", "root")
  intArg(divisions, "music.newEdoScale", "divisions", 1)
  local pr = periodArg(periodRatio, "music.newEdoScale")
  local period = 12 * log2(pr)
  local steps = {}
  for i = 0, divisions - 1 do steps[i + 1] = i * period / divisions end
  return newScaleObject(r, steps, period, nil, pr)
end

--- Just intonation: degrees are exact ratios of the root's frequency. ratios ascending, first exactly 1,
--- each >= 1 and < periodRatio (default 2). E.g. {1, 9/8, 5/4, 4/3, 3/2, 5/3, 15/8}.
function music.newRatioScale(root, ratios, periodRatio)
  local r = noteArg(root, "music.newRatioScale", "root")
  local pr = periodArg(periodRatio, "music.newRatioScale")
  if type(ratios) ~= "table" or #ratios == 0 then
    error("music.newRatioScale: ratios must be a non-empty array starting at 1, e.g. {1, 9/8, 5/4, 4/3, 3/2, 5/3, 15/8}", 2)
  end
  for i = 1, #ratios do
    local x = ratios[i]
    if not isFinite(x) or x <= 0 then
      error(("music.newRatioScale: ratios[%d] must be a finite number > 0, got %s"):format(i, show(x)), 2)
    end
    if i == 1 and x ~= 1 then
      error(("music.newRatioScale: ratios must start at 1 (the root), got %s"):format(tostring(x)), 2)
    end
    if x >= pr then
      error(("music.newRatioScale: ratios[%d] = %s is not below the period ratio %s"):format(i, tostring(x), tostring(pr)), 2)
    end
    if i > 1 and x <= ratios[i - 1] then
      error(("music.newRatioScale: ratios must be ascending, but ratios[%d] = %s follows %s"):format(i, tostring(x), tostring(ratios[i - 1])), 2)
    end
  end
  local steps = {}
  for i = 1, #ratios do steps[i] = 12 * log2(ratios[i]) end
  return newScaleObject(r, steps, 12 * log2(pr), copy(ratios), pr)
end

-- 0-based index of degree d: period k, step i (0-based).
local function split(self, d)
  local i = d - 1
  local k = math.floor(i / self.size)
  return k, i - k * self.size
end

local function rawNote(self, d)
  local k, i = split(self, d)
  return self.root + k * self.period + self.steps[i + 1]
end

local function inRange(self, d, note, fn)
  if note < 1 - 1e-9 or note > 127 + 1e-9 then
    error(("%s: degree %d gives note %.4g, outside 1..127"):format(fn, d, note), 3)
  end
  if note < 1 then note = 1 elseif note > 127 then note = 127 end
  return note
end

--- Note of a degree (1 = root; size + 1 = root one period up; 0 and below go under the root).
function Scale:getNote(degree)
  intArg(degree, "scale:getNote", "degree")
  local note = inRange(self, degree, rawNote(self, degree), "scale:getNote")   -- not a tail call: keeps the error level
  return note
end

--- Hz of a degree. Ratio scales: rootHz * ratio * periodRatio^k exactly; others: music.noteToFreq(getNote(d)).
function Scale:getFreq(degree)
  intArg(degree, "scale:getFreq", "degree")
  local note = inRange(self, degree, rawNote(self, degree), "scale:getFreq")
  if self.ratios then
    local k, i = split(self, degree)
    return music.noteToFreq(self.root) * self.ratios[i + 1] * self._periodRatio ^ k
  end
  return music.noteToFreq(note)
end

--- count notes starting at fromDegree.
function Scale:getNotes(fromDegree, count)
  intArg(fromDegree, "scale:getNotes", "fromDegree")
  intArg(count, "scale:getNotes", "count", 0, 128)
  local out = {}
  for j = 0, count - 1 do
    local d = fromDegree + j
    out[j + 1] = inRange(self, d, rawNote(self, d), "scale:getNotes")
  end
  return out
end

--- Stacked scale thirds from a degree: size 3 = triad (default), 4 = seventh chord, 2..7.
function Scale:getChord(degree, size)
  intArg(degree, "scale:getChord", "degree")
  size = size == nil and 3 or intArg(size, "scale:getChord", "size", 2, 7)
  local out = {}
  for j = 0, size - 1 do
    local d = degree + 2 * j
    out[j + 1] = inRange(self, d, rawNote(self, d), "scale:getChord")
  end
  return out
end

-- Nearest scale note to `note` (ties go down): returns the note, its degree, distance in semitones.
local function nearest(self, note)
  local best, bestD, bestDist
  local span = math.ceil((note - self.root) / self.period)
  for k = span - 1, span + 1 do
    for i = 1, self.size do
      local cand = self.root + k * self.period + self.steps[i]
      local dist = math.abs(cand - note)
      if not best or dist < bestDist - 1e-9 or (math.abs(dist - bestDist) <= 1e-9 and cand < best) then
        best, bestDist = cand, dist
        bestD = k * self.size + i
      end
    end
  end
  return best, bestD, bestDist
end

--- Nearest scale note to `note`: nearestNote, degree. Ties go down.
function Scale:snapNote(note)
  local n = noteArg(note, "scale:snapNote", "note")
  local best, d = nearest(self, n)
  return best, d
end

--- True if `note` is a scale note within toleranceCents (default 1 cent).
function Scale:hasNote(note, toleranceCents)
  local n = noteArg(note, "scale:hasNote", "note")
  local tol = toleranceCents == nil and 1 or rangeArg(toleranceCents, "scale:hasNote", "toleranceCents", 0)
  local _, _, dist = nearest(self, n)
  return dist * 100 <= tol + 1e-9
end

-- ---------------------------------------------------------------------------------------------------------
-- Chords
-- ---------------------------------------------------------------------------------------------------------
--- Chord notes from a root, lowest first. quality: a music.CHORDS name or an array of semitones.
--- inversion 0..#chord-1 lifts the lowest note one octave per step.
function music.getChord(root, quality, inversion)
  local r = noteArg(root, "music.getChord", "root")
  local iv
  if type(quality) == "string" then
    iv = music.CHORDS[quality]
    if not iv then
      error(("music.getChord: unknown chord quality '%s'. Valid: %s (or an array of semitones)"):format(quality, sortedKeys(music.CHORDS)), 2)
    end
  elseif type(quality) == "table" and #quality > 0 then
    iv = quality
    for i = 1, #iv do
      if not isFinite(iv[i]) then
        error(("music.getChord: quality[%d] must be a finite number of semitones, got %s"):format(i, show(iv[i])), 2)
      end
    end
  else
    error(("music.getChord: quality must be a chord name or an array of semitones, got %s. Valid names: %s"):format(show(quality), sortedKeys(music.CHORDS)), 2)
  end
  inversion = inversion == nil and 0 or intArg(inversion, "music.getChord", "inversion", 0, #iv - 1)
  local out = {}
  for i = 1, #iv do out[i] = r + iv[i] end
  table.sort(out)
  for _ = 1, inversion do
    local low = table.remove(out, 1)
    out[#out + 1] = low + 12
    table.sort(out)                 -- a lifted note can stay below the others (chords wider than an octave)
  end
  for i = 1, #out do
    if out[i] < 1 or out[i] > 127 then
      error(("music.getChord: note %.4g is outside 1..127"):format(out[i]), 2)
    end
  end
  return out
end

-- ---------------------------------------------------------------------------------------------------------
-- Playing
-- ---------------------------------------------------------------------------------------------------------
local function projArg(proj, fn)
  if type(proj) ~= "table" or proj.note == nil or proj.slot == nil then
    error(fn .. ": proj must be a sunvox Project", 3)
  end
end

-- One note on its own track; integer notes on the SunVox grid use proj:note, everything else noteFreq.
local function playOne(proj, module, n, vel, track, duration)
  if reference == nil and n == math.floor(n) then
    return proj:note(module, n, vel, track, duration)
  end
  return proj:noteFreq(module, music.noteToFreq(n), vel, track, duration)
end

--- Play one note now. Integer note on the SunVox grid -> proj:note; otherwise (fractional, or a reference
--- set) -> proj:noteFreq with music.noteToFreq. Returns the track, or nil, err[, track] like noteFreq.
function music.playNote(proj, module, note, vel, track, duration)
  projArg(proj, "music.playNote")
  local n = noteArg(note, "music.playNote", "note")
  return playOne(proj, module, n, vel, track, duration)
end

--- Play a chord now, one auto track per note. Returns the tracks, or nil, err if the engine refused a note
--- (the notes it did start are released again).
function music.playChord(proj, module, notes, vel, duration)
  projArg(proj, "music.playChord")
  if type(notes) ~= "table" then error("music.playChord: notes must be an array of notes", 2) end
  intArg(#notes, "music.playChord", "#notes", 1, 24)
  local pool = proj.trackLast - proj.trackFirst + 1
  if #notes > pool then
    error(("music.playChord: %d notes, but the auto track pool %d..%d holds %d"):format(#notes, proj.trackFirst, proj.trackLast, pool), 2)
  end
  local ns = {}
  for i = 1, #notes do ns[i] = noteArg(notes[i], "music.playChord", "notes[" .. i .. "]") end
  local tracks = {}
  for i = 1, #ns do
    local t, err, started = playOne(proj, module, ns[i], vel, nil, duration)
    if not t then
      if started then tracks[#tracks + 1] = started end
      -- (h) report rollback note-offs that were refused, so a note left sounding is not silent
      local refused, which = 0, {}
      for _, tr in ipairs(tracks) do
        local okOff, nOff = pcall(proj.noteOff, proj, module, nil, tr)
        if not okOff or nOff == nil then refused = refused + 1; which[#which + 1] = "track " .. tostring(tr) end
      end
      if refused > 0 then
        err = ("%s (rollback: %d of %d note-offs refused; %s may still sound)"):format(
          tostring(err), refused, #tracks, table.concat(which, ", "))
      end
      return nil, err
    end
    tracks[#tracks + 1] = t
  end
  return tracks
end

return music

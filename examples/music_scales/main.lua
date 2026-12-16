-- Scale bench: scales, chords and tunings with sunvox.music.
-- From the repo root:  love examples/music_scales
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
-- Tab cycles tunings, 1-9 play a degree, C plays the bar chord, left/right move the root,
-- R toggles the SunVox grid and A4 = 440, Esc quits.

local function requireLib(name)
  local ok, m = pcall(require, name)
  if ok then return m end
  local base = love.filesystem.getSourceBaseDirectory()
  if base and base ~= "" then
    package.path = base .. "/?.lua;" .. base .. "/../?.lua;" .. package.path
  end
  return require(name)
end

local sunvox = requireLib("sunvox")
local clockMod = requireLib("sunvox.clock")
local music = requireLib("sunvox.music")

local JUST_MAJOR = { 1, 9 / 8, 5 / 4, 4 / 3, 3 / 2, 5 / 3, 15 / 8 }
local TUNINGS = {
  { name = "12-TET major", make = function(root) return music.newScale(root, "major") end },
  { name = "just major", make = function(root) return music.newRatioScale(root, JUST_MAJOR) end },
  { name = "19-EDO", make = function(root) return music.newEdoScale(root, 19) end },
  { name = "quarter-tone (24-EDO)", make = function(root) return music.newEdoScale(root, 24) end },
  { name = "minor pentatonic", make = function(root) return music.newScale(root, "minorPentatonic") end },
}

local proj, clock, offline, status
local sampleAcc = 0
local tuning, root = 1, sunvox.noteNumber("C4")
local scale
local arpStep, barCount, lastDegree, lastNote = 0, 0, nil, nil
local handles = {}
local chordHandles = {}
local nextBeat = 0
local arpLoop, barChord

local function wantOffline(args)
  for i = 1, #(args or {}) do
    if args[i] == "--offline" then return true end
  end
  return false
end

local function libPath()
  local plat = sunvox.platform()
  if not plat then return nil end
  local rel = "libs/" .. plat.rel
  local base = love.filesystem.getSourceBaseDirectory() or ""
  for _, p in ipairs({ base .. "/../" .. rel, base .. "/" .. rel, rel }) do
    local f = io.open(p, "rb")
    if f then f:close(); return p end
  end
end

local function rebuild()
  scale = TUNINGS[tuning].make(root)
end

-- Cancel what is scheduled but not yet sent, and schedule afresh from the next eighth.
local function reschedule()
  for _, h in ipairs(handles) do clock:cancel(h) end
  handles = {}
  -- (g) chords scheduled in the old tuning but not yet sent are dropped too
  for _, h in ipairs(chordHandles) do clock:cancel(h) end
  chordHandles = {}
  arpStep, barCount = 0, 0
  -- continue from the next eighth after the one already scheduled
  local startBeat = math.max(nextBeat, 0)
  handles[#handles + 1] = clock:at(startBeat, function() arpLoop(startBeat) end)
  if startBeat % 4 == 0 then barChord(startBeat) end
end

-- Up and down the scale, one eighth note at a time; reschedules itself one eighth ahead.
arpLoop = function(beat)
  local size = scale.size
  local span = size * 2
  local pos = arpStep % span
  local degree = (pos < size and pos or span - pos) + 1
  arpStep = arpStep + 1
  local note = scale:getNote(degree)
  clock:at(beat, { module = "Pluck", freq = scale:getFreq(degree), vel = 0.7, duration = 0.22 })
  lastDegree, lastNote = degree, note
  nextBeat = beat + 0.5
  handles = { clock:at(nextBeat, function() arpLoop(nextBeat) end) }
  -- the downbeat chord is scheduled one eighth ahead, with the next arp callback, so a tuning change
  -- before the downbeat can still drop it (g)
  if nextBeat % 4 == 0 then barChord(nextBeat) end
end

-- A stamped diatonic triad on the downbeat: one clock action per chord note.
barChord = function(beat)
  barCount = barCount + 1
  local degree = ({ 1, 4, 5, 1 })[(barCount - 1) % 4 + 1]
  for _, n in ipairs(scale:getChord(degree)) do
    chordHandles[#chordHandles + 1] = clock:at(beat, { module = "Pad", freq = music.noteToFreq(n), vel = 0.35, duration = 1.8 })
  end
  -- forget chord events the clock has already sent
  local keep = {}
  for _, h in ipairs(chordHandles) do if not h.sent and not h.cancelled then keep[#keep + 1] = h end end
  chordHandles = keep
end

-- For tests: the bar-chord events this bench scheduled (sent ones may still be listed until the next chord).
function love.getChordHandles()
  return chordHandles
end

function love.load(args)
  offline = wantOffline(args)
  local initOpts = { libpath = libPath() }
  if offline then initOpts.offline = true end
  local ok, err = sunvox.init(initOpts)
  if not ok and not offline then
    offline = true
    status = "no audio device; rendering offline"
    initOpts.offline = true
    ok, err = sunvox.init(initOpts)
  end
  if not ok then
    status = tostring(err)
    return
  end
  proj = assert(sunvox.new())
  proj:buildGraph({
    modules = {
      { name = "Pad", type = "Generator", ctls = {
        Volume = 9000, Waveform = { 0, scaled = "real" }, Attack = 6000, Release = 12000, Sustain = 1,
      }},
      { name = "Pluck", type = "Generator", ctls = {
        Volume = 18000, Waveform = { 1, scaled = "real" }, Attack = 0, Release = 2500, Sustain = 0,
      }},
    },
    routes = { { "Pad", "Output" }, { "Pluck", "Output" } },
  })
  rebuild()
  clock = assert(clockMod.new(proj, { bpm = 100, lpb = 4, beatsPerBar = 4, lookahead = 0.1 }))
  clock:start()
  reschedule()
  status = status or (offline and "offline" or "real-time")
end

function love.update(dt)
  if not clock then return end
  if dt ~= dt or dt < 0 then dt = 0 end
  clock:update(dt)
  sunvox.update(dt)
  if offline then
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 44100)
    local n = math.floor(sampleAcc)
    sampleAcc = sampleAcc - n
    n = math.min(n, 44100 * 10)
    if n > 0 then sunvox.render(n) end
  end
end

function love.keypressed(key)
  if not clock then return end
  if key == "tab" then
    tuning = tuning % #TUNINGS + 1
    rebuild()
    reschedule()
  elseif key:match("^[1-9]$") then
    local d = tonumber(key)
    if d <= scale.size + 1 then
      music.playNote(proj, "Pluck", scale:getNote(d), 0.8, nil, 0.5)
      lastDegree, lastNote = d, scale:getNote(d)
    end
  elseif key == "c" then
    local notes = {}
    for _, n in ipairs(scale:getChord(1)) do notes[#notes + 1] = n end
    music.playChord(proj, "Pad", notes, 0.4, 1.5)
  elseif key == "right" or key == "left" then
    root = math.max(25, math.min(85, root + (key == "right" and 1 or -1)))
    rebuild()
    reschedule()
  elseif key == "r" then
    music.setReference(music.getReference() and nil or 440)
  elseif key == "escape" then
    love.event.quit()
  end
end

local function noteLabel(n)
  local r = math.floor(n + 0.5)
  local frac = n - r
  local s = sunvox.noteName(r)
  if math.abs(frac) > 0.01 then s = s .. ("%+.2f"):format(frac) end
  return s
end

function love.draw()
  love.graphics.clear(0.08, 0.08, 0.1)
  if not clock then
    love.graphics.setColor(1, 0.4, 0.4)
    love.graphics.printf(tostring(status), 24, 80, 752)
    return
  end
  love.graphics.setColor(0.95, 0.95, 0.97)
  love.graphics.print(("%s   root %s   %s"):format(TUNINGS[tuning].name, sunvox.noteName(root),
    music.getReference() and "A4 = 440" or "SunVox grid (A4 ~439.5 Hz)"), 24, 24)
  -- degrees as a row
  local n = scale.size
  local w = math.min(70, 740 / (n + 1))
  for d = 1, n + 1 do
    local x = 24 + (d - 1) * w
    local lit = lastDegree == d
    love.graphics.setColor(lit and 0.95 or 0.25, lit and 0.75 or 0.27, lit and 0.3 or 0.33)
    love.graphics.rectangle("fill", x, 80, w - 6, 60, 4, 4)
    love.graphics.setColor(lit and 0.05 or 0.85, lit and 0.05 or 0.85, lit and 0.05 or 0.9)
    love.graphics.printf(tostring(d), x, 86, w - 6, "center")
    local ok, note = pcall(scale.getNote, scale, d)
    if ok then love.graphics.printf(noteLabel(note), x, 110, w - 6, "center") end
  end
  if lastNote then
    local hz = scale.ratios and scale:getFreq(lastDegree) or music.noteToFreq(lastNote)
    local near12 = math.floor(lastNote + 0.5)
    local cents = (lastNote - near12) * 100
    if scale.ratios then
      -- cents of the exact ratio against the nearest 12-TET note
      cents = 1200 * math.log(hz / music.noteToFreq(near12)) / math.log(2)
    end
    love.graphics.setColor(0.9, 0.9, 0.95)
    love.graphics.print(("degree %d   %s   %.2f Hz   %+.1f cents from %s"):format(
      lastDegree, noteLabel(lastNote), hz, cents, sunvox.noteName(near12)), 24, 170)
  end
  love.graphics.setColor(0.7, 0.72, 0.78)
  love.graphics.printf("Tab: tuning    1-9: play degree    C: bar chord    left/right: root    R: grid / A4=440    Esc: quit    "
    .. tostring(status), 24, 220, 752)
  sunvox.drawCredit(24, 440, 752)
end

function love.quit()
  if clock then clock:stop() end
  sunvox.deinit()
end

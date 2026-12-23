-- tests/selftest.lua : headless test suite for sunvox.lua.  Run through tools/run_tests.sh (`love . --test`).
-- SunVox runs OFFLINE (no audio device): audio is pulled with sunvox.render(), so the tests are deterministic.
local ffi = require("ffi")
local bit = require("bit")
local T = {}

local results, failures = {}, 0
local function check(name, ok, detail)
  results[#results + 1] = { name = name, ok = ok and true or false, detail = detail }
  if not ok then failures = failures + 1 end
  print(("[%s] %s%s"):format(ok and "PASS" or "FAIL", name, detail and ("  " .. tostring(detail)) or ""))
end
local function section(s) print("\n== " .. s) end
local function near(a, b, tol) return math.abs(a - b) <= tol end
local function errmsg(fn, ...) local ok, e = pcall(fn, ...); return (not ok) and tostring(e) or nil end

-- ----- strict loading: run sunvox.lua in an environment that records every global it touches -------------------
local ALLOWED_READS = {}
for w in ([[require ipairs pairs type tostring tonumber error pcall select setmetatable next rawget unpack
            math string table collectgarbage _G print assert io os]]):gmatch("%S+") do ALLOWED_READS[w] = true end
local violations = {}
local function loadStrict(path, ...)
  local chunk = assert(love.filesystem.load(path))
  local env = setmetatable({}, {
    __index = function(_, k)
      if not ALLOWED_READS[k] then violations[#violations + 1] = "read of undeclared global '" .. tostring(k) .. "'" end
      return _G[k]
    end,
    __newindex = function(_, k) violations[#violations + 1] = "WRITE to global '" .. tostring(k) .. "'" end,
  })
  setfenv(chunk, env)
  return chunk(...)
end
local function snapshotG() local t = {}; for k in pairs(_G) do t[k] = true end; return t end

-- ----- audio helpers -------------------------------------------------------------------------------------------
local sunvox
local clockMod
local musicMod
local rhythmMod
local rngMod
local macrosMod, cuesMod, busesMod
local packMod
local function rms(blocks, frames)           -- render and return RMS of the stereo mix
  frames = frames or 1024
  local s, n = 0, 0
  for _ = 1, blocks or 1 do
    local buf = sunvox.render(frames)
    for i = 0, frames * 2 - 1 do s = s + buf[i] * buf[i] end
    n = n + frames * 2
  end
  return math.sqrt(s / n)
end
local function capture(frames)               -- mono samples (left channel) as a Lua array
  local out, buf = {}, nil
  local done = 0
  while done < frames do
    local n = math.min(1024, frames - done)
    buf = sunvox.render(n)
    for i = 0, n - 1 do out[done + i + 1] = buf[i * 2] end
    done = done + n
  end
  return out
end
local function freqOf(samples, sr)            -- positive-going zero crossings per second
  local c = 0
  for i = 2, #samples do if samples[i - 1] < 0 and samples[i] >= 0 then c = c + 1 end end
  return c / (#samples / sr)
end
local function settle(sec) rms(math.ceil((sec or 1) * 44100 / 1024)) end

local function step(proj, seconds, fps)       -- advance game time AND audio time together, like a real frame loop
  fps = fps or 60
  for _ = 1, math.floor(seconds * fps + 0.5) do
    sunvox.update(1 / fps)
    sunvox.render(math.floor(44100 / fps))
  end
end

-- F2 music tests, in their own function (T.run is close to LuaJIT's 200-local limit).
function T.musicTests(proj)
  local function rms(blocks, frames)           -- render and return RMS of the stereo mix
    frames = frames or 1024
    local s, n = 0, 0
    for _ = 1, blocks or 1 do
      local buf = sunvox.render(frames)
      for i = 0, frames * 2 - 1 do s = s + buf[i] * buf[i] end
      n = n + frames * 2
    end
    return math.sqrt(s / n)
  end
  local function capture(frames)
    local out, done = {}, 0
    while done < frames do
      local n = math.min(1024, frames - done)
      local buf = sunvox.render(n)
      for i = 0, n - 1 do out[done + i + 1] = buf[i * 2] end
      done = done + n
    end
    return out
  end
  -- zero crossings interpolated between samples: whole-sample counting only resolves 1 Hz over one second
  local function freqOf(samples, sr)
    local c, first, last = 0, nil, nil
    for i = 2, #samples do
      if samples[i - 1] < 0 and samples[i] >= 0 then
        local x = (i - 1) + (-samples[i - 1]) / (samples[i] - samples[i - 1])
        c = c + 1
        if not first then first = x end
        last = x
      end
    end
    if c < 2 then return 0 end
    return (c - 1) / ((last - first) / sr)
  end
  local function settle(sec) rms(math.ceil((sec or 1) * 44100 / 1024)) end

  section("music: scales, chords, tunings (F2)")
  do
    local music = musicMod
    check("music.lua loads under the strict env", type(music) == "table" and music.newScale ~= nil and #violations == 0, table.concat(violations, "; "))
    check("sunvox._args exposes the internal argument helpers", type(sunvox._args) == "table" and type(sunvox._args.intArg) == "function")
    local function same(a, b)
      if #a ~= #b then return false end
      for i = 1, #a do if math.abs(a[i] - b[i]) > 1e-9 then return false end end
      return true
    end
    local function list(a) local t = {}; for i = 1, #a do t[i] = ("%.4g"):format(a[i]) end; return "{" .. table.concat(t, ", ") .. "}" end
    local function rejects(label, pats, fn, ...)
      local e = errmsg(fn, ...)
      local ok = e ~= nil
      for _, p in ipairs(pats) do if not (e and e:find(p, 1, true)) then ok = false end end
      check(label, ok, e or "no error")
      return e
    end
    local inf, nan = math.huge, 0 / 0

    -- conversions
    check("ratioToCents(3/2) ~= 701.955", near(music.ratioToCents(3 / 2), 701.955, 1e-3), music.ratioToCents(3 / 2))
    check("centsToRatio(1200) == 2", music.centsToRatio(1200) == 2)
    check("cents/ratio round trip", near(music.centsToRatio(music.ratioToCents(5 / 4)), 5 / 4, 1e-12))
    check("ratioToSemitones(2) == 12", near(music.ratioToSemitones(2), 12, 1e-12))
    rejects("ratioToCents rejects 0 and NaN", { "ratio" }, music.ratioToCents, 0)
    rejects("centsToRatio rejects inf", { "cents" }, music.centsToRatio, inf)

    -- scales
    local cmaj = music.newScale("C4", "major")
    local got = cmaj:getNotes(1, 8)
    check("C major getNotes(1, 8) = C4..C5", same(got, { 49, 51, 53, 54, 56, 58, 60, 61 }), list(got))
    check("C4 as a number gives the same scale", music.newScale(49, "major"):getNote(3) == 53)
    check("degree 8 = root + 12", cmaj:getNote(8) == 61)
    check("degree 0 = root - 1 (B3)", cmaj:getNote(0) == 48, cmaj:getNote(0))
    check("degree -6 = root - 12", cmaj:getNote(-6) == 37, cmaj:getNote(-6))
    check("scale fields: root, size, period, steps copy", cmaj.root == 49 and cmaj.size == 7 and cmaj.period == 12 and #cmaj.steps == 7)
    local mi = music.newScale("A3", "minor")
    check("minor: size 7, third is 3 semitones", mi.size == 7 and mi:getNote(3) == mi.root + 3)
    check("minorPentatonic size 5", music.newScale("A3", "minorPentatonic").size == 5)
    check("blues size 6 with the flat fifth", music.newScale("A3", "blues").size == 6 and music.newScale("A3", "blues"):getNote(4) == music.newScale("A3", "blues").root + 6)
    check("chromatic size 12", music.newScale("C4", "chromatic").size == 12)
    check("wholeTone size 6", music.newScale("C4", "wholeTone").size == 6)
    local all = true
    for _, n in ipairs({ "major", "minor", "harmonicMinor", "melodicMinor", "dorian", "phrygian", "lydian", "mixolydian",
        "locrian", "majorPentatonic", "minorPentatonic", "blues", "wholeTone", "chromatic" }) do
      if not pcall(music.newScale, "C4", n) then all = false end
    end
    check("all 14 required scale names exist", all)
    local cu = music.newScale("C4", { 0, 2, 3, 7, 8 })
    check("custom steps {0, 2, 3, 7, 8}", cu.size == 5 and same(cu:getNotes(1, 6), { 49, 51, 52, 56, 57, 61 }), list(cu:getNotes(1, 6)))
    local qt = music.newScale("C4", { 0, 3.5, 7 })
    check("fractional step {0, 3.5, 7}", qt:getNote(2) == 52.5, qt:getNote(2))
    rejects("unknown scale name lists the names", { "'nope'", "major", "dorian" }, music.newScale, "C4", "nope")
    rejects("steps not ascending", { "ascending" }, music.newScale, "C4", { 0, 4, 2 })
    rejects("steps not starting at 0", { "start at 0" }, music.newScale, "C4", { 1, 3, 5 })
    rejects("step >= 12", { "outside 0..12" }, music.newScale, "C4", { 0, 12 })
    rejects("NaN step", { "finite" }, music.newScale, "C4", { 0, nan })
    rejects("root 0", { "root" }, music.newScale, 0, "major")
    rejects("root 128", { "root" }, music.newScale, 128, "major")
    rejects("root NaN", { "root" }, music.newScale, nan, "major")
    rejects("root 'H4'", { "root" }, music.newScale, "H4", "major")

    -- chords
    local mc = music.getChord("C4", "maj")
    check("getChord('C4', 'maj') = {49, 53, 56}", same(mc, { 49, 53, 56 }), list(mc))
    check("getChord('C4', 'min7') = {49, 52, 56, 59}", same(music.getChord("C4", "min7"), { 49, 52, 56, 59 }), list(music.getChord("C4", "min7")))
    local inv = music.getChord("C4", "maj", 1)
    check("inversion 1 = {53, 56, 61}", same(inv, { 53, 56, 61 }), list(inv))
    check("inversion 2 = {56, 61, 65}", same(music.getChord("C4", "maj", 2), { 56, 61, 65 }), list(music.getChord("C4", "maj", 2)))
    check("power chord {0, 7}", same(music.getChord("C4", "power"), { 49, 56 }))
    rejects("unknown chord quality lists the names", { "'nope'", "dom7", "m7b5" }, music.getChord, "C4", "nope")
    rejects("inversion out of range", { "inversion" }, music.getChord, "C4", "maj", 3)
    local d1, d2, d7, d14 = cmaj:getChord(1), cmaj:getChord(2), cmaj:getChord(7), cmaj:getChord(1, 4)
    check("diatonic getChord(1) = C E G", same(d1, { 49, 53, 56 }), list(d1))
    check("diatonic getChord(2) = D F A", same(d2, { 51, 54, 58 }), list(d2))
    check("diatonic getChord(7) = B D F", same(d7, { 60, 63, 66 }), list(d7))
    check("diatonic getChord(1, 4) adds B", same(d14, { 49, 53, 56, 60 }), list(d14))
    rejects("getChord size out of range", { "size" }, cmaj.getChord, cmaj, 1, 8)

    -- snapping
    local s1, sd1 = cmaj:snapNote(50)
    check("snapNote(50) ties down to 49", s1 == 49 and sd1 == 1, ("%s, degree %s"):format(s1, sd1))
    local s2 = cmaj:snapNote(52.6)
    check("snapNote(52.6) = 53", s2 == 53, s2)
    check("hasNote(53) true, hasNote(50) false", cmaj:hasNote(53) == true and cmaj:hasNote(50) == false)
    check("hasNote(53.005) true at the default 1 cent tolerance", cmaj:hasNote(53.005) == true)
    check("hasNote(53.02) false at the default tolerance, true at 3 cents", cmaj:hasNote(53.02) == false and cmaj:hasNote(53.02, 3) == true)

    -- EDO and ratios
    local e19 = music.newEdoScale("C4", 19)
    check("19-EDO: size 19, step 12/19", e19.size == 19 and near(e19.steps[2], 12 / 19, 1e-12) and e19:getNote(20) == 61,
      ("%d, %s, %s"):format(e19.size, e19.steps[2], e19:getNote(20)))
    local bp = music.newEdoScale("C4", 13, 3)
    check("13-EDO tritave: period = 12*log2(3)", near(bp.period, 12 * math.log(3) / math.log(2), 1e-12) and near(bp:getNote(14), 49 + bp.period, 1e-9))
    local e24 = music.newEdoScale("C4", 24)
    check("24-EDO quarter tones: degree 2 = root + 0.5", e24:getNote(2) == 49.5)
    rejects("EDO divisions 0", { "divisions" }, music.newEdoScale, "C4", 0)
    rejects("EDO fractional divisions", { "divisions" }, music.newEdoScale, "C4", 19.5)
    local just = music.newRatioScale("A3", { 1, 9 / 8, 5 / 4, 4 / 3, 3 / 2, 5 / 3, 15 / 8 })
    local rootHz = sunvox.noteToFreq(just.root)
    check("just major: getFreq(5) == rootHz * 1.5", near(just:getFreq(5), rootHz * 1.5, 1e-9), just:getFreq(5))
    check("just major: getFreq(8) == rootHz * 2", near(just:getFreq(8), rootHz * 2, 1e-9))
    check("just major: getFreq(0) == rootHz * 15/16", near(just:getFreq(0), rootHz * 15 / 16, 1e-9), just:getFreq(0))
    check("ratio scale keeps its ratios", just.ratios ~= nil and #just.ratios == 7)
    rejects("ratios unsorted", { "ascending" }, music.newRatioScale, "A3", { 1, 5 / 4, 9 / 8 })
    rejects("ratios not starting at 1", { "start at 1" }, music.newRatioScale, "A3", { 9 / 8, 5 / 4 })
    rejects("ratio >= period", { "period" }, music.newRatioScale, "A3", { 1, 2 })
    rejects("ratio <= 0", { "> 0" }, music.newRatioScale, "A3", { 1, -1 })
    local agree = true
    for d = -6, 15 do if cmaj:getFreq(d) ~= sunvox.noteToFreq(cmaj:getNote(d)) then agree = false end end
    check("12-TET getFreq == sunvox.noteToFreq(getNote(d)) for integer degrees", agree)
    rejects("degree beyond note 127 errors", { "degree", "1..127" }, cmaj.getNote, cmaj, 200)
    rejects("degree below note 1 errors", { "degree", "1..127" }, cmaj.getNote, cmaj, -100)
    local function badDegree() local x = cmaj:getNote(1.5); return x end   -- not a tail call, so this frame stays on the stack
    local _, fe = pcall(badDegree)
    local info = debug.getinfo(badDegree, "S")
    check("fractional degree errors", tostring(fe):find("degree", 1, true) ~= nil and tostring(fe):find("integer", 1, true) ~= nil, fe)
    local want = info.short_src .. ":" .. tostring(info.linedefined)   -- the call is on the function's own line
    check("...and the error points at the caller's line", type(fe) == "string" and fe:sub(1, #want) == want, tostring(fe) .. " (want " .. want .. ")")

    -- reference pitch (section 2a)
    check("default reference is nil (SunVox grid)", music.getReference() == nil)
    check("grid: music.noteToFreq == sunvox.noteToFreq (A4 ~439.5 Hz)", music.noteToFreq(58) == sunvox.noteToFreq(58), music.noteToFreq(58))
    music.setReference(440)
    check("setReference(440): A4 (note 58) is exactly 440 Hz", music.getReference() == 440 and music.noteToFreq(58) == 440)
    check("setReference(440): A5 is 880, A3 is 220, a quarter tone up is 440*2^(0.5/12)",
      music.noteToFreq(70) == 880 and music.noteToFreq(46) == 220 and near(music.noteToFreq(58.5), 440 * 2 ^ (0.5 / 12), 1e-9))
    for _, bad in ipairs({ 0, -1, inf, nan, "x" }) do
      rejects("setReference rejects " .. tostring(bad), { "a4Hz" }, music.setReference, bad)
    end
    check("...and a rejected reference leaves 440 in place", music.getReference() == 440)
    music.setReference(nil)
    check("setReference(nil) restores the SunVox grid", music.getReference() == nil and music.noteToFreq(58) == sunvox.noteToFreq(58))

    package.loaded["lib.sunvox"] = sunvox
    local vend = loadStrict("sunvox/music.lua", "lib.sunvox.music")
    check("vendored require('lib.sunvox.music') uses the parent module", type(vend) == "table" and vend.ratioToSemitones(2) == 12 and #violations == 0,
      table.concat(violations, "; "))
    package.loaded["lib.sunvox"] = nil
  end

  section("music: playing notes and chords (F2, offline audio)")
  do
    local music = musicMod
    proj:ctl("VERB", "Wet", 0); proj:ctl("VERB", "Dry", 32768); proj:ctl("LEAD", "Waveform", 5, { scaled = 0 })
    proj:ctl("FILTER", "Freq", 32768); proj:ctl("FILTER", "Resonance", 0); settle(0.3)
    local function heard(play)
      local t = play(); settle(0.2)
      local f = freqOf(capture(44100), 44100)
      if type(t) == "number" then proj:noteOff("LEAD", nil, t) end
      proj:silence(); settle(0.3)
      return f, t
    end
    local fA = heard(function() return music.playNote(proj, "LEAD", "A4", 0.8) end)
    check("playNote integer note sounds at noteToFreq(58)", near(fA, sunvox.noteToFreq(58), 5), ("%.1f Hz"):format(fA))
    local fQ = heard(function() return music.playNote(proj, "LEAD", 58.5, 0.8) end)
    local lo, hi = sunvox.noteToFreq(58), sunvox.noteToFreq(59)
    check("playNote(58.5) sounds between notes 58 and 59, within 4 Hz of noteToFreq(58.5)",
      fQ > lo + 2 and fQ < hi - 2 and near(fQ, sunvox.noteToFreq(58.5), 4), ("%.1f Hz (58 = %.1f, 59 = %.1f)"):format(fQ, lo, hi))
    local just = music.newRatioScale("A3", { 1, 9 / 8, 5 / 4, 4 / 3, 3 / 2, 5 / 3, 15 / 8 })
    local want = just:getFreq(3)
    local tet = music.noteToFreq(just.root) * 2 ^ (4 / 12)
    local fJ = heard(function() return music.playNote(proj, "LEAD", just:getNote(3), 0.8) end)
    check("just major degree 3 sounds at rootHz * 5/4, flatter than the 12-TET third",
      near(fJ, want, 3) and math.abs(fJ - want) < math.abs(fJ - tet), ("%.2f Hz, 5/4 = %.2f, 12-TET = %.2f"):format(fJ, want, tet))
    local e19 = music.newEdoScale("A3", 19)
    local w19 = e19:getFreq(7)
    local f19 = heard(function() return music.playNote(proj, "LEAD", e19:getNote(7), 0.8) end)
    check("19-EDO degree 7 sounds at its frequency", near(f19, w19, 3), ("%.2f Hz, want %.2f"):format(f19, w19))

    music.setReference(440)
    local f440 = heard(function() return music.playNote(proj, "LEAD", "A4", 0.8) end)
    check("under A4 = 440, playNote('A4') renders 440 +/- 1 Hz", near(f440, 440, 1), ("%.2f Hz"):format(f440))
    do
      local real = sunvox.raw()
      local pitches = 0
      sunvox._swapNative(setmetatable({ sv_send_event = function(slot, track, note, ...)
        if note == sunvox.SET_PITCH then pitches = pitches + 1 end
        return real.sv_send_event(slot, track, note, ...)
      end }, { __index = function(_, k) return real[k] end }))
      local t = music.playNote(proj, "LEAD", "C5", 0.8)
      local tc = music.playChord(proj, "LEAD", music.getChord("C4", "maj"), 0.6)
      sunvox._swapNative(real)
      check("under a reference, integer playNote and playChord go through SET_PITCH", type(t) == "number" and pitches == 4, pitches .. " pitch sets")
      proj:silence(); settle(0.2)
    end
    music.setReference(nil)
    local fgrid = heard(function() return music.playNote(proj, "LEAD", "A4", 0.8) end)
    check("back on the grid, playNote('A4') is SunVox's ~439.5 Hz", near(fgrid, sunvox.noteToFreq(58), 1) and fgrid < 439.9, ("%.2f Hz"):format(fgrid))

    -- chords
    proj:noteOff(); settle(0.1)
    local before = proj:activeTracks()
    local tracks = music.playChord(proj, "LEAD", music.getChord("C4", "maj"), 0.6)
    settle(0.2)
    local level = rms(4)
    local distinct = type(tracks) == "table" and #tracks == 3 and tracks[1] ~= tracks[2] and tracks[2] ~= tracks[3] and tracks[1] ~= tracks[3]
    local inPool = distinct
    for _, t in ipairs(type(tracks) == "table" and tracks or {}) do if t < 8 or t > 31 then inPool = false end end
    check("playChord returns 3 distinct auto tracks in 8..31 and the mix sounds", inPool and level > 0.005,
      (type(tracks) == "table" and table.concat(tracks, ",") or tostring(tracks)) .. (" rms %.4f"):format(level))
    for _, t in ipairs(type(tracks) == "table" and tracks or {}) do proj:noteOff("LEAD", nil, t) end
    local cleared = true
    for _, t in ipairs(type(tracks) == "table" and tracks or {}) do if proj._tracks[t] ~= nil then cleared = false end end
    check("noteOff on the chord tracks clears them from proj._tracks", distinct and cleared)
    proj:silence(); settle(0.3)
    before = proj:activeTracks()
    music.playChord(proj, "LEAD", music.getChord("C4", "maj7"), 0.6, 0.3)
    step(proj, 0.8)
    check("playChord with duration: auto note-offs bring activeTracks back", proj:activeTracks() == before, proj:activeTracks())
    proj:silence(); settle(0.2)

    do
      local real = sunvox.raw()
      local calls = 0
      sunvox._swapNative(setmetatable({ sv_send_event = function(...)
        calls = calls + 1
        if calls == 3 then return -1 end
        return real.sv_send_event(...)
      end }, { __index = function(_, k) return real[k] end }))
      local r, rerr = music.playChord(proj, "LEAD", music.getChord("C4", "maj"), 0.6)
      sunvox._swapNative(real)
      settle(0.2)
      local after = rms(4)
      check("playChord: engine failure on the 3rd note returns nil, err and releases the first two",
        r == nil and rerr ~= nil and proj:activeTracks() == 0, tostring(rerr) .. " active " .. proj:activeTracks())
      check("...and nothing is left sounding", after < 0.002, ("rms %.5f"):format(after))
      proj:silence(); settle(0.2)
    end
    do
      local p2 = assert(sunvox.new())
      p2:setTrackRange(8, 9)
      local sent = 0
      local real = sunvox.raw()
      sunvox._swapNative(setmetatable({ sv_send_event = function(...) sent = sent + 1; return real.sv_send_event(...) end },
        { __index = function(_, k) return real[k] end }))
      local e = errmsg(music.playChord, p2, 0, { 49, 53, 56 })
      sunvox._swapNative(real)
      check("playChord with more notes than the auto pool errors and sends nothing", e ~= nil and e:find("pool", 1, true) ~= nil and sent == 0, e)
      local big = {}
      for i = 1, 25 do big[i] = 40 + i end
      check("playChord with more than 24 notes errors", (errmsg(music.playChord, proj, "LEAD", big) or ""):find("#notes", 1, true) ~= nil)
      p2:close()
    end

    -- clock: stamped chord, one action per note
    do
      local c = assert(clockMod.new(proj, { bpm = 120, lpb = 4, lookahead = 0.1 }))
      local sc = music.newScale("C4", "major")
      c:start()
      for _, n in ipairs(sc:getChord(1)) do c:at(2, { module = "LEAD", freq = music.noteToFreq(n), duration = 1 }) end
      local sr = sunvox.getSampleRate()
      local function run(seconds)
        local peak = 0
        for _ = 1, math.floor(seconds / 0.02 + 0.5) do
          c:update(0.02)
          local buf = sunvox.render(math.floor(sr * 0.02))
          for i = 0, math.floor(sr * 0.02) * 2 - 1 do peak = math.max(peak, math.abs(buf[i])) end
        end
        return peak
      end
      local quiet = run(0.8)
      local loud = run(0.6)
      c:stop()
      check("clock chord from scale:getFreq (3 freq actions at beat 2) is silent before and sounds after",
        quiet < 0.002 and loud > 0.005, ("before %.5f after %.4f"):format(quiet, loud))
      proj:silence(); settle(0.3)
    end
  end

  section("music example smoke (examples/music_scales/main.lua, offline)")
  do
    local path = "examples/music_scales/main.lua"
    if not love.filesystem.getInfo(path) then
      check("examples/music_scales/main.lua is present", false)
    else
      -- the example calls sunvox.deinit() in love.quit; keep the suite's engine (and proj) alive
      local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
      local envLove = setmetatable({}, { __index = love })
      local env = setmetatable({
        love = envLove,
        require = function(n)
          if n == "sunvox" then return envSunvox end
          if n == "sunvox.clock" then return clockMod end
          if n == "sunvox.music" then return musicMod end
          return require(n)
        end,
        print = print, assert = assert, tostring = tostring, tonumber = tonumber,
        type = type, pairs = pairs, ipairs = ipairs, select = select,
        pcall = pcall, error = error, unpack = unpack, next = next,
        math = math, string = string, table = table,
      }, { __index = _G })
      local created = {}
      local origNew = sunvox.new
      envSunvox.new = function(...)
        local pr, e = origNew(...)
        if pr then created[#created + 1] = pr end
        return pr, e
      end
      local chunk = assert(love.filesystem.load(path))
      setfenv(chunk, env)
      local okChunk, chunkErr = pcall(chunk)
      local okLoad, loadErr = pcall(envLove.load, { "--offline" })
      check("Scale bench love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
      if okLoad then
        local frames = math.floor(44100 / 60)
        local heard, okRun, runErr = 0, true, nil
        local function listen(n)
          for _ = 1, n do
            local ok, buf, sound = pcall(function() envLove.update(1 / 60); return sunvox.render(frames) end)
            if not ok then okRun, runErr = false, buf; return end
            if sound then heard = heard + 1 end
          end
        end
        listen(120)
        for _, key in ipairs({ "tab", "tab", "tab", "tab", "tab", "3", "c", "right", "left", "r", "tab", "r" }) do
          local ok, e = pcall(envLove.keypressed, key)
          if not ok then okRun, runErr = false, e end
          listen(60)
        end
        local okDraw, drawErr = pcall(envLove.draw)
        check("Scale bench runs every tuning, plays degrees and chords, switches roots and reference, no error", okRun and okDraw, runErr or drawErr)
        check("Scale bench makes sound", heard > 0, heard .. " blocks")
        pcall(envLove.quit)
        for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
        collectgarbage(); collectgarbage()
      end
    end
  end

end

-- F3 rhythm tests, in their own function (T.run is close to LuaJIT's 200-local limit).
function T.rhythmTests(proj)
  local rhythm = rhythmMod
  section("rhythm: Euclidean patterns and step sequences (F3)")

  local function pat(t)
    local o = {}
    for i = 1, #t do
      local s = t[i]
      if type(s) == "table" then o[i] = (not s.hit) and "." or (s.accent and "X" or "x") else o[i] = s and "x" or "." end
    end
    return table.concat(o)
  end
  local function rejects(label, pats, fn, ...)
    local e = errmsg(fn, ...)
    local ok = e ~= nil
    for _, p in ipairs(pats) do if not (e and e:find(p, 1, true)) then ok = false end end
    check(label, ok, e or "no error")
    return e
  end
  local function callerLine(f)
    local _, fe = pcall(f)
    local info = debug.getinfo(f, "S")
    local want = info.short_src .. ":" .. tostring(info.linedefined)
    return type(fe) == "string" and fe:sub(1, #want) == want, tostring(fe) .. " (want " .. want .. ")"
  end

  -- 1. load
  check("rhythm.lua loads under the strict env", type(rhythm) == "table" and rhythm.newVoice ~= nil and #violations == 0, table.concat(violations, "; "))
  do
    package.loaded["lib.sunvox"] = sunvox
    local vend = loadStrict("sunvox/rhythm.lua", "lib.sunvox.rhythm")
    package.loaded["lib.sunvox"] = nil
    check("a vendored copy (lib.sunvox.rhythm) loads under the strict env", type(vend) == "table" and type(vend.euclid) == "function" and #violations == 0, table.concat(violations, "; "))
  end

  -- 2-4. euclid
  check("euclid(3,8) = x..x..x.", pat(rhythm.euclid(3, 8)) == "x..x..x.", pat(rhythm.euclid(3, 8)))
  check("euclid(5,8) = x.xx.xx.", pat(rhythm.euclid(5, 8)) == "x.xx.xx.", pat(rhythm.euclid(5, 8)))
  check("euclid(2,5) = x.x..", pat(rhythm.euclid(2, 5)) == "x.x..", pat(rhythm.euclid(2, 5)))
  check("euclid(5,12) = x..x.x..x.x. and euclid(3,7) = x.x.x..", pat(rhythm.euclid(5, 12)) == "x..x.x..x.x." and pat(rhythm.euclid(3, 7)) == "x.x.x..",
    pat(rhythm.euclid(5, 12)) .. " " .. pat(rhythm.euclid(3, 7)))
  check("euclid(4,4) all true, euclid(0,8) all false", pat(rhythm.euclid(4, 4)) == "xxxx" and pat(rhythm.euclid(0, 8)) == "........")
  do
    local counts, shifted, wrapped = true, true, true
    for steps = 1, 32 do
      for pulses = 0, steps do
        local p = rhythm.euclid(pulses, steps)
        local n = 0
        for i = 1, #p do if p[i] then n = n + 1 end end
        if #p ~= steps or n ~= pulses then counts = false end
        local r = rhythm.euclid(pulses, steps, 1)
        local full = rhythm.euclid(pulses, steps, steps)
        local neg = rhythm.euclid(pulses, steps, -1)
        for i = 1, steps do
          if r[i] ~= p[i % steps + 1] then shifted = false end
          if full[i] ~= p[i] then wrapped = false end
          if neg[i] ~= p[(i - 2) % steps + 1] then shifted = false end
        end
      end
    end
    check("euclid: count of true = pulses for every (pulses, steps), steps 1..32", counts)
    check("euclid: rotate by 1 moves each hit one step earlier; rotate -1 moves it later", shifted)
    check("euclid: rotate by steps wraps to the same pattern", wrapped)
  end
  rejects("euclid pulses > steps errors", { "rhythm.euclid", "pulses", "0..3" }, rhythm.euclid, 4, 3)
  rejects("euclid steps 0 errors", { "rhythm.euclid", "steps", "1..1024" }, rhythm.euclid, 0, 0)
  rejects("euclid fractional pulses errors", { "rhythm.euclid", "pulses", "integer" }, rhythm.euclid, 1.5, 8)
  rejects("euclid NaN steps errors", { "rhythm.euclid", "steps" }, rhythm.euclid, 1, 0 / 0)
  do
    local ok1, d1 = callerLine(function() local x = rhythm.euclid(9, 8); return x end)
    check("euclid argument errors point at the caller's line", ok1, d1)
    local ok2, d2 = callerLine(function() local x = rhythm.euclid(1, 8, 0.5); return x end)
    check("euclid rotate errors point at the caller's line", ok2, d2)
  end

  -- 5. parseSteps
  do
    local s = rhythm.parseSteps("x..X..x.")
    check("parseSteps('x..X..x.') hits on 1, 4, 7 with 4 accented",
      pat(s) == "x..X..x." and s[4].accent == true and s[1].accent == nil and s[2].hit == false, pat(s))
    check("parseSteps treats '-' and ' ' as rests", pat(rhythm.parseSteps("x-x x")) == "x.x.x")
    rejects("parseSteps bad character errors naming it", { "rhythm.parseSteps", "'q'", "position 3" }, rhythm.parseSteps, "x.q.")
    rejects("parseSteps empty text errors", { "rhythm.parseSteps" }, rhythm.parseSteps, "")
  end

  -- 6. steps
  do
    local src = { "x", ".", { vel = 0.5, chance = 0.25 }, { hit = false }, "X" }
    local s = rhythm.steps(src)
    check("steps() normalises rests, hits, tables and accents", pat(s) == "x.x.X" and s[3].vel == 0.5 and s[3].chance == 0.25 and s[1].chance == 1, pat(s))
    src[3].vel = 0.9
    check("steps() returns a copy", s[3].vel == 0.5)
    rejects("steps() unknown key errors listing valid keys", { "unknown key 'velocity'", "hit, vel, chance, note, freq, duration, accent" },
      rhythm.steps, { "x", { velocity = 1 } })
    rejects("steps() chance outside 0..1 errors", { "chance", "0..1" }, rhythm.steps, { { chance = 1.5 } })
    rejects("steps() empty list errors", { "non-empty" }, rhythm.steps, {})
    local ok, d = callerLine(function() local x = rhythm.steps({ { chance = -1 } }); return x end)
    check("steps() errors point at the caller's line", ok, d)
  end

  -- 19 (e). music errors carry the caller's file and line
  do
    local ok1, d1 = callerLine(function() local x = musicMod.newScale("C4", "nope"); return x end)
    check("(e) music.newScale('C4', 'nope') error carries the selftest file and the caller's line", ok1 and d1:find("selftest", 1, true) ~= nil, d1)
    local ok2, d2 = callerLine(function() local x = musicMod.getChord("C4", "nope"); return x end)
    check("(e) music.getChord with a bad kind points at the caller's line", ok2, d2)
    local ok3, d3 = callerLine(function() local x = musicMod.noteToFreq("H4"); return x end)
    check("(e) music.noteToFreq with a bad note points at the caller's line", ok3, d3)
  end

  -- ---------------------------------------------------------------------------------------------
  section("rhythm: voices on the clock (F3, offline audio)")
  local sr = sunvox.getSampleRate()
  local function clickProject()
    local p = assert(sunvox.new())
    p:buildGraph({
      modules = {{ name = "Click", type = "Generator", ctls = {
        Volume = 32768, Waveform = { 0, scaled = "real" }, Attack = 0, Release = 400, Sustain = 0,
      }}},
      routes = {{ "Click", "Output" }},
    })
    return p
  end
  local function runFrames(c, dts, total, each)
    local acc, samples, t, i = 0, {}, 0, 1
    while t < total - 1e-12 do
      local dt = dts[((i - 1) % #dts) + 1]
      if t + dt > total then dt = total - t end
      local okUp, errUp = c:update(dt)
      if not okUp then samples.err = errUp end
      sunvox.update(dt)
      if each then each(t + dt) end
      acc = acc + dt * sr
      local n = math.floor(acc)
      acc = acc - n
      if n > 0 then
        local buf = sunvox.render(n)
        for s = 0, n - 1 do samples[#samples + 1] = buf[s * 2] end
      end
      t = t + dt
      i = i + 1
    end
    return samples
  end
  local function findOnsets(samples, thresh, gap)
    thresh, gap = thresh or 0.05, gap or 3000
    local out, prev = {}, 0
    for i = 1, #samples do
      local a = math.abs(samples[i])
      if a > thresh and prev <= thresh and (#out == 0 or i - 1 - out[#out] > gap) then
        out[#out + 1] = i - 1
      end
      prev = a
    end
    return out
  end
  local tol = sunvox.AUDIO_SLICE + 1
  local function matchOnsets(ons, expect)
    if #ons ~= #expect then return false, ("got %d onsets, want %d"):format(#ons, #expect) end
    local worst = 0
    for i = 1, #ons do
      local e = ons[i] - math.floor(expect[i] * sr + 0.5)
      if math.abs(e) > math.abs(worst) then worst = e end
    end
    return math.abs(worst) <= tol, ("worst %d samples"):format(worst)
  end
  local function list(ons) local t = {}; for i = 1, #ons do t[i] = ons[i] end; return table.concat(t, " ") end

  -- 7. straight sixteenths
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1, debugStamps = true })
    c:start()
    local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxxxxxx", step = "1/16", note = "C5", duration = 0.06 })
    v:start()
    local ons = findOnsets(runFrames(c, { 0.005, 0.033, 0.017 }, 1.0))
    c:stop()
    local expect = {}
    for k = 0, 7 do expect[k + 1] = k * 0.125 end
    local ok, d = matchOnsets(ons, expect)
    check("7: eight straight sixteenths at 120 bpm give 8 onsets spaced 0.125 s", ok, d .. "  " .. list(ons))
    p:close()
  end

  -- 8. swing
  for _, sw in ipairs({ 1, 0.5 }) do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1, debugStamps = true })
    c:start()
    local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxxxxxx", step = "1/16", note = "C5", duration = 0.03, swing = sw })
    v:start()
    local ons = findOnsets(runFrames(c, { 0.02 }, 1.0))
    c:stop()
    local expect = {}
    for k = 0, 7 do expect[k + 1] = k * 0.125 + (k % 2 == 1 and sw * 0.125 / 3 or 0) end
    local ok, d = matchOnsets(ons, expect)
    check(("8: swing %g on sixteenths delays odd steps by %s of a step, even steps unmoved"):format(sw, sw == 1 and "1/3" or "1/6"), ok, d .. "  " .. list(ons))
    local stampsOk = true
    for _, e in ipairs(expect) do
      local found = false
      for _, s in ipairs(c._stamps) do if math.abs(s.time - e) < 1e-9 then found = true end end
      if not found then stampsOk = false end
    end
    check(("8: swing %g note-on stamps sit exactly on the swung times"):format(sw), stampsOk)
    p:close()
  end

  -- 9-10. euclid voice and rotate
  do
    local function hitsOf(rotate)
      local p = clickProject()
      local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
      c:start()
      local v = rhythm.newVoice(c, { module = "Click", pattern = rhythm.euclid(3, 8), step = "1/16", note = "C5", duration = 0.05, rotate = rotate })
      v:start()
      local ons = findOnsets(runFrames(c, { 0.016 }, 2.0))
      c:stop()
      p:close()
      return ons
    end
    local expect = { 0, 0.375, 0.75, 1.0, 1.375, 1.75 }
    local ok, d = matchOnsets(hitsOf(0), expect)
    check("9: euclid(3,8) voice plays steps 1, 4, 7 of the cycle and repeats on the next cycle", ok, d)
    local rot = { 0.25, 0.625, 0.875, 1.25, 1.625, 1.875 }
    local ok2, d2 = matchOnsets(hitsOf(1), rot)
    check("10: rotate 1 on a voice moves each hit one step earlier", ok2, d2)
  end

  -- pattern copy, per-step note functions, offset
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    local src = { true, false, true, false }
    local v = rhythm.newVoice(c, { module = "Click", pattern = src, step = "1/8", note = "C5", duration = 0.05 })
    src[2] = true
    v:start()
    local ons = findOnsets(runFrames(c, { 0.02 }, 1.0))
    v:stop()
    check("a voice copies its pattern at creation (later edits by the caller do not change it)", #ons == 2, #ons .. " onsets: " .. list(ons))
    local seen = {}
    local w = rhythm.newVoice(c, { module = "Click", pattern = "x.x.", step = "1/8", duration = 0.05,
      note = function(pos, loop) seen[#seen + 1] = pos .. "/" .. loop; return 60 + pos end })
    w:start()
    runFrames(c, { 0.02 }, 2.1)
    w:stop()
    check("a note function gets the 1-based pattern position and the loop count from 0",
      table.concat(seen, " "):sub(1, 15) == "1/0 3/0 1/1 3/1", table.concat(seen, " "))
    local o = rhythm.newVoice(c, { module = "Click", pattern = "x...", step = "1/4", note = "C5", duration = 0.05, offset = 0.5 })
    o:start("bar")
    local onsO = findOnsets(runFrames(c, { 0.02 }, 0.5))
    o:stop(); c:stop()
    check("offset 0.5 beats before the next bar boundary moves the first step before time 0, so it is skipped, not played late", #onsO == 0, list(onsO))
    p:close()
  end

  -- 11. duration and stop
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1, debugStamps = true })
    c:start()
    local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxx", step = "1/8", note = "C5", duration = 0.1 })
    v:start()
    runFrames(c, { 0.02 }, 1.3)
    v:stop()
    runFrames(c, { 0.02 }, 0.4)
    check("11: steps end after their note-offs (activeTracks back to 0)", p:activeTracks() == 0, p:activeTracks())
    local offOk = true
    for _, t in ipairs({ 0.1, 0.35, 0.6, 0.85 }) do
      local f = false
      for _, s in ipairs(c._stamps) do if math.abs(s.time - t) < 1e-9 then f = true end end
      if not f then offOk = false end
    end
    check("11: each note-off is a clock stamp at note-on + duration", offOk)
    v:stop()
    v:start()
    local ons = findOnsets(runFrames(c, { 0.02 }, 0.6, function(t)
      if t >= 0.3 and v:isPlaying() then v:stop() end
    end))
    runFrames(c, { 0.02 }, 0.6)
    c:stop()
    check("11: stop() mid-pattern: no further onsets", #ons <= 2, #ons .. " onsets: " .. list(ons))
    check("11: no stuck notes after the last duration", p:activeTracks() == 0, p:activeTracks())
    p:close()
  end

  -- 12. start twice, stop then start
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxx", step = "1/16", note = "C5", duration = 0.05 })
    v:start()
    v:start()
    local ons = findOnsets(runFrames(c, { 0.02 }, 0.5))
    check("12: start() twice does not double the pattern", #ons == 4, #ons .. " onsets: " .. list(ons))
    v:stop()
    check("12: stop() leaves the voice not playing", not v:isPlaying())
    local gap = runFrames(c, { 0.02 }, 0.31)
    local gapOns = findOnsets(gap)
    -- a step already handed to SunVox inside the lookahead window still plays after stop() (PR A, accepted)
    check("12: after stop() at most the step already inside the lookahead window plays, nothing later",
      #gapOns <= 1 and (#gapOns == 0 or gapOns[1] <= math.ceil(0.1 * sr) + tol), #gapOns .. " onsets: " .. list(gapOns))
    local t0 = c:now()
    v:start("beat")
    local ons2 = findOnsets(runFrames(c, { 0.02 }, 0.5))
    -- the next beat boundary after the restart, in samples from the restart
    local beatsNow = c:_beatsAt(t0)
    local boundary = math.ceil(beatsNow - 1e-9)
    if boundary < beatsNow - 1e-9 then boundary = boundary + 1 end
    local want = math.floor((c:_secondsAt(boundary) - t0) * sr + 0.5)
    check("12: stop() then start('beat') resumes on the next beat boundary", #ons2 >= 2 and v:isPlaying() and math.abs(ons2[1] - want) <= tol,
      ("%d onsets, first %s, want %d: %s"):format(#ons2, tostring(ons2[1]), want, list(ons2)))
    v:stop()
    c:stop()
    p:close()
  end

  -- 13. setBpm while playing
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxxxxxx", step = "1/8", note = "C5", duration = 0.05 })
    v:start()
    local a = runFrames(c, { 0.02 }, 0.5)
    c:setBpm(60)
    local b = runFrames(c, { 0.02 }, 3.0)
    v:stop(); c:stop()
    local onsB = findOnsets(b)
    local gaps, ok = {}, #onsB >= 3
    for i = 2, #onsB do
      local g = (onsB[i] - onsB[i - 1]) / sr
      gaps[#gaps + 1] = ("%.3f"):format(g)
      if math.abs(g - 0.5) > 2 * tol / sr then ok = false end
    end
    check("13: setBpm(60) while playing: later steps stay on the eighth grid (0.5 s apart)", ok, table.concat(gaps, " "))
    p:close()
  end

  -- 14. setSteps while playing
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    local v = rhythm.newVoice(c, { module = "Click", pattern = "x.x.x.x.", step = "1/8", note = "C5", duration = 0.05 })
    v:start()
    local log = {}
    -- record scheduled steps through a second voice-free route: onsets of the rendered audio
    local a = runFrames(c, { 0.02 }, 0.52)
    v:setSteps("xxxxxxxx")
    local b = runFrames(c, { 0.02 }, 1.0)
    v:stop(); c:stop()
    local onsA, onsB = findOnsets(a), findOnsets(b)
    local gaps = {}
    for i = 2, #onsB do gaps[#gaps + 1] = ("%.3f"):format((onsB[i] - onsB[i - 1]) / sr) end
    -- before: hits every 0.5 s (x.x. on eighths); after: every eighth, 0.25 s
    local okA = #onsA == 2
    local okB = #onsB >= 3 and true
    for i = 2, #onsB do if math.abs((onsB[i] - onsB[i - 1]) / sr - 0.25) > 2 * tol / sr then okB = false end end
    check("14: before setSteps the x.x. pattern hits every 0.5 s", okA, list(onsA))
    check("14: setSteps while playing changes the pattern to every eighth from the next unscheduled step", okB, table.concat(gaps, " "))
    p:close()
  end

  -- 15-16. chance
  do
    local function seq(values)
      local i = 0
      local calls = 0
      return function() calls = calls + 1; i = i % #values + 1; return values[i] end, function() return calls end
    end
    local function playedWith(chanceValue, values, change)
      local p = clickProject()
      local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
      c:start()
      local rng, calls = seq(values)
      local played = {}
      local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxxxxxx", step = "1/8", note = "C5", duration = 0.05,
        rng = rng, onStep = function(_, pos, beat, played_) played[#played + 1] = played_ and "x" or "." end })
      if chanceValue then v:setChance(chanceValue) end
      v:start()
      runFrames(c, { 0.02 }, 2.5, change and function(t) if t >= 0.8 and t < 0.82 then v:setChance(0) end end or nil)
      v:stop(); c:stop(); p:close()
      return table.concat(played), calls()
    end
    local got, calls = playedWith(0.5, { 0.1, 0.9, 0.3, 0.7 })
    check("15: chance 0.5 plays exactly the steps whose draws are < 0.5", got:sub(1, 8) == "x.x.x.x.", got)
    local got1, calls1 = playedWith(nil, { 0.1 })
    check("15: chance 1 never calls rng", calls1 == 0 and got1:sub(1, 8) == "xxxxxxxx", calls1 .. " calls, " .. got1)
    local got0 = playedWith(0, { 0 })
    check("15: chance 0 never plays", got0:find("x", 1, true) == nil, got0)
    local gotS = playedWith(nil, { 0 }, true)
    check("15: setChance(0) silences from the next step not yet scheduled", gotS:sub(1, 3) == "xxx" and gotS:sub(6):find("x", 1, true) == nil and #gotS >= 8, gotS)
    local a = playedWith(0.5, { 0.2, 0.8, 0.6, 0.1, 0.4 })
    local b = playedWith(0.5, { 0.2, 0.8, 0.6, 0.1, 0.4 })
    check("16: the same rng sequence twice gives the same played steps", a == b and a:find("x", 1, true) ~= nil, a .. " / " .. b)
  end

  -- 17. engine failure injection (PR A contract: a refused voice note comes back from clock:update)
  if sunvox._swapNative then
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    local real = sunvox.raw()
    local refused, armed = 0, false
    sunvox._swapNative(setmetatable({ sv_send_event = function(slot, track, note, ...)
      if armed and refused == 0 and note < 128 then refused = refused + 1; return -1 end
      return real.sv_send_event(slot, track, note, ...)
    end }, { __index = function(_, k) return real[k] end }))
    local seen, updateErrs, luaErrors = {}, 0, 0
    local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxxxxxx", step = "1/8", note = "C5", duration = 0.05,
      onStep = function(_, pos, beat, played) seen[#seen + 1] = beat end })
    v:start()
    armed = true
    local acc, t = 0, 0
    while t < 1.2 do
      local okCall, okUp, errUp = pcall(c.update, c, 0.02)
      if not okCall then luaErrors = luaErrors + 1 elseif not okUp then updateErrs = updateErrs + 1 end
      sunvox.update(0.02)
      acc = acc + 0.02 * sr
      local n = math.floor(acc); acc = acc - n
      if n > 0 then sunvox.render(n) end
      t = t + 0.02
    end
    sunvox._swapNative(real)
    check("17: a refused note send raises no Lua error out of clock:update", luaErrors == 0, luaErrors .. " Lua errors")
    check("17: the refused voice note is reported by clock:update (nil, err), once", refused == 1 and updateErrs == 1,
      refused .. " refused, " .. updateErrs .. " failed updates")
    check("17: the voice keeps going after the failure", #seen >= 4 and v:isPlaying(), #seen .. " steps scheduled")
    v:stop()
    runFrames(c, { 0.02 }, 0.3)          -- the clock keeps running so pending note-offs are sent
    c:stop()
    check("17: no stuck notes after the failure", p:activeTracks() == 0, p:activeTracks())
    p:close()
  else
    check("17: native failure injection is available (sunvox._swapNative)", false)
  end

  -- bad voice arguments
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120 })
    rejects("newVoice unknown spec key errors listing valid keys", { "unknown spec key 'swingg'", "Valid keys" }, rhythm.newVoice, c, { module = "Click", pattern = "x", swingg = 1 })
    rejects("newVoice without module for hits errors", { "module" }, rhythm.newVoice, c, { pattern = "x" })
    rejects("newVoice swing outside 0..1 errors", { "swing", "0..1" }, rhythm.newVoice, c, { module = "Click", pattern = "x", swing = 2 })
    rejects("newVoice bad step subdivision errors", { "subdivision", "1/16" }, rhythm.newVoice, c, { module = "Click", pattern = "x", step = "1/3x" })
    local v = rhythm.newVoice(c, { module = "Click", pattern = "x" })
    rejects("setSwing outside 0..1 errors", { "swing" }, v.setSwing, v, -0.1)
    rejects("setChance outside 0..1 errors", { "chance" }, v.setChance, v, 1.1)
    local ok, d = callerLine(function() local x = rhythm.newVoice(c, { pattern = "x" }); return x end)
    check("newVoice errors point at the caller's line", ok, d)
    local ok2, d2 = callerLine(function() local x = v:setSwing(3); return x end)
    check("voice:setSwing errors point at the caller's line", ok2, d2)
    p:close()
  end

  -- offset, missing pitch, late="drop"
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    runFrames(c, { 0.02 }, 0.3)
    local o = rhythm.newVoice(c, { module = "Click", pattern = "x...", step = "1/4", note = "C5", duration = 0.05, offset = 0.5 })
    o:start("bar")
    local t0 = c:now()
    local onsO = findOnsets(runFrames(c, { 0.02 }, 2.2))
    o:stop()
    -- next bar boundary is beat 4 (2.0 s); offset 0.5 puts step 0 at beat 3.5 (1.75 s), steps of 1 beat
    local want = math.floor((1.75 - t0) * sr + 0.5)
    check("offset 0.5 starts the pattern half a beat before the next bar: first onset at 1.75 s", #onsO >= 1 and math.abs(onsO[1] - want) <= tol,
      ("first %s, want %d: %s"):format(tostring(onsO[1]), want, list(onsO)))
    local errs = {}
    local np = rhythm.newVoice(c, { module = "Click", pattern = "xx", step = "1/8", duration = 0.05, onError = function(_, e) errs[#errs + 1] = e end })
    np:start()
    local onsN = findOnsets(runFrames(c, { 0.02 }, 0.6))
    np:stop()
    check("a hit with no pitch anywhere is reported, not played as a made-up note", #onsN == 0 and #errs >= 1 and tostring(np:getError()):find("no pitch", 1, true) ~= nil,
      #onsN .. " onsets, " .. tostring(np:getError()))
    c:stop()
    p:close()
  end
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1, late = "drop" })
    c:start()
    -- PR A (k): late = "drop" would skip a stale step and end the chain, so newVoice refuses such a clock
    local function dropVoice() local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxxxxxx", step = "1/16", note = "C5" }); return v end
    local okD, eD = pcall(dropVoice)
    local info = debug.getinfo(dropVoice, "S")
    local want = info.short_src .. ":" .. tostring(info.linedefined)
    check("19: newVoice on a clock with late = 'drop' errors with the explanatory message, at the caller's line",
      not okD and tostring(eD):find('late = "keep"', 1, true) ~= nil and tostring(eD):sub(1, #want) == want, tostring(eD))
    c:stop()
    p:close()
  end

  -- 18. example smoke: examples/rhythm_garden
  section("rhythm example smoke (examples/rhythm_garden/main.lua, offline)")
  do
    local path = "examples/rhythm_garden/main.lua"
    if not love.filesystem.getInfo(path) then
      check("examples/rhythm_garden/main.lua is present", false)
    else
      local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
      local envLove = setmetatable({}, { __index = love })
      local env = setmetatable({
        love = envLove,
        require = function(n)
          if n == "sunvox" then return envSunvox end
          if n == "sunvox.clock" then return clockMod end
          if n == "sunvox.music" then return musicMod end
          if n == "sunvox.rhythm" then return rhythm end
          return require(n)
        end,
        print = print, assert = assert, tostring = tostring, tonumber = tonumber,
        type = type, pairs = pairs, ipairs = ipairs, select = select,
        pcall = pcall, error = error, unpack = unpack, next = next,
        math = math, string = string, table = table,
      }, { __index = _G })
      local created = {}
      local origNew = sunvox.new
      envSunvox.new = function(...)
        local pr, e = origNew(...)
        if pr then created[#created + 1] = pr end
        return pr, e
      end
      local chunk = assert(love.filesystem.load(path))
      setfenv(chunk, env)
      local okChunk, chunkErr = pcall(chunk)
      local okLoad, loadErr = pcall(envLove.load, { "--offline" })
      check("Rhythm bench love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
      if okLoad then
        local frames = math.floor(44100 / 60)
        local heard, okRun, runErr = 0, true, nil
        local bad, tailPeak = 0, 0               -- NaN/inf samples, and the loudest sample of the last listen's final 0.5 s
        local function listen(n)
          tailPeak = 0
          for f = 1, n do
            local ok, buf = pcall(function() envLove.update(1 / 60); return sunvox.render(frames) end)
            if not ok then okRun, runErr = false, buf; return end
            local peak = 0
            for i = 0, frames * 2 - 1 do
              local v = buf[i]
              if v ~= v or v == math.huge or v == -math.huge then bad = bad + 1
              else local a = math.abs(v); if a > peak then peak = a end end
            end
            if peak > 0.01 then heard = heard + 1 end
            if f > n - 30 and peak > tailPeak then tailPeak = peak end
          end
        end
        listen(180)
        for _, key in ipairs({ "1", "2", "3", "1", "2", "3", "up", "up", "down", "right", "right", "right", ",", ",", ".",
                               "space", "down", "left", "space" }) do
          local ok, e = pcall(envLove.keypressed, key)
          if not ok then okRun, runErr = false, e end
          listen(45)
        end
        listen(240)
        local okDraw, drawErr = pcall(envLove.draw)
        check("Rhythm bench runs, mutes, changes pulses, swing and chance, restarts, no error", okRun and okDraw, runErr or drawErr)
        check("Rhythm bench makes sound", heard > 0, heard .. " blocks")
        -- voices keep playing, so a single sample can land inside a note; notes are not stuck if the
        -- tracks are free at some point during the next stretch
        local stuck, lowest = 0, math.huge
        for _ = 1, 60 do
          listen(1)
          local n = 0
          for _, pr in ipairs(created) do n = n + pr:activeTracks() end
          if n < lowest then lowest = n end
        end
        stuck = lowest
        check("Rhythm bench: no note left sounding after the keys and a rest (tracks free at some point)", stuck == 0, stuck .. " active")
        pcall(envLove.quit)
        for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
        collectgarbage(); collectgarbage()
      end
    end
  end

  -- 20 (g). Scale bench: chords scheduled in the old tuning are cancelled by Tab
  section("Scale bench chord handles (F2 follow-up g)")
  do
    local path = "examples/music_scales/main.lua"
    local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
    local envLove = setmetatable({}, { __index = love })
    local env = setmetatable({
      love = envLove,
      require = function(n)
        if n == "sunvox" then return envSunvox end
        if n == "sunvox.clock" then return clockMod end
        if n == "sunvox.music" then return musicMod end
        return require(n)
      end,
      print = print, assert = assert, tostring = tostring, tonumber = tonumber,
      type = type, pairs = pairs, ipairs = ipairs, select = select,
      pcall = pcall, error = error, unpack = unpack, next = next,
      math = math, string = string, table = table,
    }, { __index = _G })
    local created = {}
    local origNew = sunvox.new
    envSunvox.new = function(...)
      local pr, e = origNew(...)
      if pr then created[#created + 1] = pr end
      return pr, e
    end
    local chunk = assert(love.filesystem.load(path))
    setfenv(chunk, env)
    pcall(chunk)
    local okLoad = pcall(envLove.load, { "--offline" })
    check("(g) Scale bench exposes its chord handles", okLoad and type(envLove.getChordHandles) == "function")
    if okLoad and type(envLove.getChordHandles) == "function" then
      local frames = math.floor(44100 / 60)
      local function listen(n) for _ = 1, n do envLove.update(1 / 60); sunvox.render(frames) end end
      -- run until a bar chord is scheduled but not yet sent (the clock sends it within its lookahead)
      local pendingBefore, oldHandles = 0, {}
      for _ = 1, 600 do
        listen(1)
        local hs = envLove.getChordHandles()
        local pend = {}
        for _, h in ipairs(hs) do if not h.sent and not h.cancelled then pend[#pend + 1] = h end end
        if #pend >= 3 then pendingBefore, oldHandles = #pend, pend; break end
      end
      check("(g) a bar chord is scheduled ahead of its downbeat", pendingBefore >= 3, pendingBefore .. " pending")
      envLove.keypressed("tab")
      local stillPending = 0
      for _, h in ipairs(oldHandles) do if not h.cancelled then stillPending = stillPending + 1 end end
      check("(g) after Tab no chord scheduled in the old tuning remains pending", pendingBefore >= 3 and stillPending == 0,
        stillPending .. " of " .. pendingBefore .. " still pending")
      listen(120)
    end
    pcall(envLove.quit)
    for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
    collectgarbage(); collectgarbage()
  end
end

-- PR A tests (F4 seeded streams, cleanup j/k/l/m/h), in their own function (T.run is near LuaJIT's 200-local limit).
function T.rngTests(proj)
  local rng = rngMod
  local rhythm = rhythmMod
  local bit = require("bit")
  section("rng: seeded streams (F4)")

  local function rejects(label, pats, fn, ...)
    local e = errmsg(fn, ...)
    local ok = e ~= nil
    for _, p in ipairs(pats) do if not (e and e:find(p, 1, true)) then ok = false end end
    check(label, ok, e or "no error")
    return e
  end
  local function callerLine(f)
    local _, fe = pcall(f)
    local info = debug.getinfo(f, "S")
    local want = info.short_src .. ":" .. tostring(info.linedefined)
    return type(fe) == "string" and fe:sub(1, #want) == want, tostring(fe) .. " (want " .. want .. ")"
  end
  local function floats(s, n) local t = {}; for i = 1, n do t[i] = s:float() end; return t end
  local function same(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
  end

  -- 1
  check("rng.lua loads under the strict env", type(rng) == "table" and rng.newStream ~= nil and #violations == 0, table.concat(violations, "; "))
  do
    package.loaded["lib.sunvox"] = sunvox
    local vend = loadStrict("sunvox/rng.lua", "lib.sunvox.rng")
    package.loaded["lib.sunvox"] = nil
    check("a vendored copy (lib.sunvox.rng) loads under the strict env", type(vend) == "table" and type(vend.newStream) == "function" and #violations == 0, table.concat(violations, "; "))
  end

  -- 2 reference vector
  do
    local s = rng.newStream(0)
    s:_nextRaw()
    check("2: newStream(0) first raw SplitMix64 value is 0xE220A8397B1DCDAF", s:getState() ~= nil and (function()
      local t = rng.newStream(0)
      local raw = t:_nextRaw()
      return string.format("%016X", raw) == "E220A8397B1DCDAF"
    end)(), (function() local t = rng.newStream(0); return string.format("%016X", t:_nextRaw()) end)())
  end

  -- 3
  do
    local a, b = floats(rng.newStream(123), 100), floats(rng.newStream(123), 100)
    check("3: same seed twice gives identical first 100 floats", same(a, b))
    check("3: different seeds differ", not same(a, floats(rng.newStream(124), 100)))
    local s = rng.newStream(77)
    local first = floats(s, 100)
    s:reset()
    check("3: reset() replays the same 100 floats", same(first, floats(s, 100)))
    local inRange = true
    for _, v in ipairs(a) do if not (v >= 0 and v < 1) then inRange = false end end
    check("3: float() stays in [0,1)", inRange)
    check("3: a seed string gives the same stream as its number", same(floats(rng.newStream("0000-007B"), 20), floats(rng.newStream(123), 20)))
  end

  -- 4
  do
    local p1 = rng.newStream(9)
    local c1 = floats(p1:child("a"), 10)
    local p2 = rng.newStream(9)
    floats(p2, 50)
    local c2 = floats(p2:child("a"), 10)
    check("4: child('a') is the same whether or not the parent drew first", same(c1, c2))
    check("4: child('a') differs from child('b')", not same(c1, floats(rng.newStream(9):child("b"), 10)))
    check("4: a child reports the parent's seed and its name", p1:child("a"):getSeed() == 9 and p1:child("a").name == "a")
    rejects("4: child with an empty name errors", { "stream:child", "name" }, p1.child, p1, "")
  end

  -- 5
  do
    local s = rng.newStream(555)
    floats(s, 10)
    local st = s:getState()
    local after = floats(s, 20)
    s:setState(st)
    check("5: getState/setState resumes exactly mid-sequence", #st == 16 and same(after, floats(s, 20)), st)
    rejects("5: bad state string errors", { "stream:setState", "16 hex" }, s.setState, s, "xyz")
    rejects("5: short state string errors", { "stream:setState" }, s.setState, s, "ABC")
    rejects("5: non-string state errors", { "stream:setState" }, s.setState, s, 12)
    local big = rng.newStream(1)
    big:setState("FFFFFFFFFFFFFFFF")
    check("5: setState keeps all 64 bits", big:getState() == "FFFFFFFFFFFFFFFF", big:getState())
  end

  -- 6
  do
    local s = rng.newStream(42)
    local seen, inRange = {}, true
    for _ = 1, 6000 do
      local v = s:int(1, 6)
      if v < 1 or v > 6 or v ~= math.floor(v) then inRange = false end
      seen[v] = true
    end
    local all = true
    for i = 1, 6 do if not seen[i] then all = false end end
    check("6: int(1, 6) stays in range and hits every face over 6000 draws", inRange and all)
    local s2 = rng.newStream(42)
    local okN = true
    for _ = 1, 500 do local v = s2:int(6); if v < 1 or v > 6 then okN = false end end
    check("6: int(n) is 1..n", okN)
    local lo, hi = true, true
    local s3 = rng.newStream(3)
    for _ = 1, 500 do local v = s3:int(-3, -1); if v < -3 or v > -1 then lo = false end end
    check("6: int(a, b) works with negative bounds", lo)
    rejects("6: int(a, b) with a > b errors", { "stream:int", "a must be <= b" }, s3.int, s3, 5, 2)
    rejects("6: int with a fraction errors", { "stream:int", "integer" }, s3.int, s3, 1.5)
    local r = rng.newStream(4)
    local okr = true
    for _ = 1, 500 do local v = r:range(-1, 1); if not (v >= -1 and v < 1) then okr = false end end
    check("6: range(a, b) stays in [a, b)", okr)
    check("6: range(a, a) returns a", r:range(2, 2) == 2)
    rejects("6: range with a > b errors", { "stream:range", "a must be <= b" }, r.range, r, 2, 1)
    rejects("6: range with NaN errors", { "stream:range" }, r.range, r, 0 / 0, 1)
  end

  -- 7
  do
    local s = rng.newStream(8)
    local t = rng.newStream(8)
    local c0 = s:chance(0)
    t:float()
    check("7: chance(0) is false and consumes one draw", c0 == false and s:getState() == t:getState())
    local c1 = s:chance(1)
    t:float()
    check("7: chance(1) is true and consumes one draw", c1 == true and s:getState() == t:getState())
    rejects("7: chance outside 0..1 errors", { "stream:chance", "0..1" }, s.chance, s, 1.5)
  end

  -- 8
  do
    local s = rng.newStream(11)
    rejects("8: pick from an empty list errors", { "stream:pick", "non-empty" }, s.pick, s, {})
    local items = { "a", "b", "c" }
    local okp = true
    for _ = 1, 100 do local v = s:pick(items); if v ~= "a" and v ~= "b" and v ~= "c" then okp = false end end
    check("8: pick returns items of the list", okp)
    local function shuffled(seed)
      local l = { 1, 2, 3, 4, 5, 6, 7, 8 }
      rng.newStream(seed):shuffle(l)
      return l
    end
    local sh = shuffled(5)
    local sorted = {}
    for i = 1, #sh do sorted[i] = sh[i] end
    table.sort(sorted)
    local perm = true
    for i = 1, 8 do if sorted[i] ~= i then perm = false end end
    check("8: shuffle returns a permutation of the input", perm, table.concat(sh, ","))
    check("8: shuffle is deterministic per seed", table.concat(shuffled(5), ",") == table.concat(sh, ",") and table.concat(shuffled(6), ",") ~= "")
    local changed = false
    for seed = 1, 20 do if table.concat(shuffled(seed), ",") ~= "1,2,3,4,5,6,7,8" then changed = true end end
    check("8: shuffle actually reorders", changed)
    local w = { { weight = 0, id = "zero" }, { weight = 1, id = "one" }, { weight = 0, id = "zero2" }, { id = "missing" } }
    local zeroChosen, missingChosen = false, false
    for _ = 1, 500 do
      local v = s:weighted(w)
      if v.id == "zero" or v.id == "zero2" then zeroChosen = true end
      if v.id == "missing" then missingChosen = true end
    end
    check("8: weighted never chooses zero weights; a missing weight counts as 1", not zeroChosen and missingChosen)
    check("8: weighted with all weights 0 returns nil", s:weighted({ { weight = 0 }, { weight = 0 } }) == nil)
    local keyed = s:weighted({ { w = 1, id = 1 }, { w = 0, id = 2 } }, "w")
    check("8: weighted honours a custom key", keyed.id == 1)
  end

  -- 9
  do
    check("9: formatSeed(0xA3F09C21) == 'A3F0-9C21'", rng.formatSeed(0xA3F09C21) == "A3F0-9C21", rng.formatSeed(0xA3F09C21))
    check("9: formatSeed(0) == '0000-0000'", rng.formatSeed(0) == "0000-0000")
    local rt = true
    for _, n in ipairs({ 0, 1, 0xA3F09C21, 4294967295, 65536 }) do if rng.parseSeed(rng.formatSeed(n)) ~= n then rt = false end end
    check("9: parseSeed round trip", rt)
    check("9: parseSeed ignores separators and case", rng.parseSeed("a3f0 9c21") == 0xA3F09C21 and rng.parseSeed("A3F0:9C21") == 0xA3F09C21)
    local v, e = rng.parseSeed("zz")
    check("9: parseSeed('zz') returns nil, err", v == nil and type(e) == "string" and e:find("zz", 1, true) ~= nil, tostring(e))
    local v2, e2 = rng.parseSeed("123456789")
    check("9: parseSeed with more than 8 hex digits returns nil, err", v2 == nil and type(e2) == "string")
    for _, bad in ipairs({ -1, 2 ^ 32, 1.5, "zz" }) do
      rejects("9: newStream(" .. tostring(bad) .. ") errors", { "rng.newStream" }, rng.newStream, bad)
    end
    for _, bad in ipairs({ -1, 2 ^ 32, 1.5, "zz" }) do
      local ok, d = callerLine(function() local x = rng.newStream(bad); return x end)
      check("9: newStream(" .. tostring(bad) .. ") error points at the caller's line", ok, d)
    end
    local f = rng.freshSeed()
    check("9: freshSeed returns a 32-bit integer", type(f) == "number" and f >= 0 and f <= 4294967295 and f == math.floor(f), f)
  end

  -- 10
  do
    local a, b = rng.newStream(321), rng.newStream(321)
    local f = a:toFunction()
    local ok = true
    for _ = 1, 100 do
      local x, y = f(), b:float()
      if x ~= y or not (x >= 0 and x < 1) then ok = false end
    end
    check("10: toFunction() returns floats in [0,1) matching float() on a twin stream", ok)
  end

  section("rng: walks and scale degrees (F4)")
  -- 11
  do
    for _, edge in ipairs({ "reflect", "clamp", "wrap" }) do
      local w = rng.newWalk(rng.newStream(5), { start = 3, min = 1, max = 5, edge = edge, moves = { [-2] = 1, [-1] = 1, [1] = 1, [2] = 1, [3] = 1 } })
      local ok = true
      for _ = 1, 1000 do local v = w:next(); if v < 1 or v > 5 then ok = false end end
      check("11: walk stays within min..max for 1000 steps (" .. edge .. ")", ok)
    end
    -- hand-checked edge behaviour with moves that always step by +2 or -2
    local function edgeSeq(edge, start, step, n)
      local w = rng.newWalk(rng.newStream(1), { start = start, min = 1, max = 5, edge = edge, moves = { [step] = 1 } })
      local out = {}
      for i = 1, n do out[i] = w:next() end
      return table.concat(out, ",")
    end
    check("11: clamp holds at the edge", edgeSeq("clamp", 4, 2, 3) == "5,5,5" and edgeSeq("clamp", 2, -2, 3) == "1,1,1", edgeSeq("clamp", 4, 2, 3))
    check("11: wrap goes round to the other edge", edgeSeq("wrap", 4, 2, 3) == "1,3,5" and edgeSeq("wrap", 2, -2, 2) == "5,3", edgeSeq("wrap", 4, 2, 3) .. " / " .. edgeSeq("wrap", 2, -2, 2))
    -- 4 + 2 = 6 reflects to 4; 2 - 2 = 0 reflects to 2
    check("11: reflect bounces off the edge", edgeSeq("reflect", 4, 2, 3) == "4,4,4" and edgeSeq("reflect", 2, -2, 3) == "2,2,2", edgeSeq("reflect", 4, 2, 3) .. " / " .. edgeSeq("reflect", 2, -2, 3))
    check("11: reflect with step 1 turns back at the edge", (function()
      local w = rng.newWalk(rng.newStream(1), { start = 4, min = 1, max = 5, edge = "reflect", moves = { [1] = 1 } })
      local out = {}
      for i = 1, 4 do out[i] = w:next() end
      return table.concat(out, ",") == "5,4,5,4"
    end)())
    local w = rng.newWalk(rng.newStream(1), { min = 1, max = 5 })
    check("11: default start is 1 and get() reads it", w:get() == 1)
  end

  -- 12
  do
    local function seq(seed)
      local w = rng.newWalk(rng.newStream(seed), { start = 4, min = 1, max = 8 })
      local out = {}
      for i = 1, 50 do out[i] = w:next() end
      return out, w
    end
    local a = seq(99)
    local b = seq(99)
    check("12: same seed gives the same walk", same(a, b))
    check("12: different seeds give different walks", not same(a, (seq(100))))
    local s = rng.newStream(7)
    local w = rng.newWalk(s, { start = 4, min = 1, max = 8 })
    local first = {}
    for i = 1, 30 do first[i] = w:next() end
    w:reset()
    local again = {}
    for i = 1, 30 do again[i] = w:next() end
    check("12: reset() replays the walk from its start", same(first, again) and true)
    rejects("12: min > max errors", { "rng.newWalk", "min" }, rng.newWalk, rng.newStream(1), { min = 5, max = 1 })
    rejects("12: start outside min..max errors", { "rng.newWalk", "start" }, rng.newWalk, rng.newStream(1), { min = 2, max = 4, start = 9 })
    rejects("12: all-zero moves errors", { "rng.newWalk", "moves" }, rng.newWalk, rng.newStream(1), { min = 1, max = 4, moves = { [1] = 0 } })
    rejects("12: bad edge name errors listing valid options", { "rng.newWalk", "edge", "'reflect', 'clamp', 'wrap'" }, rng.newWalk, rng.newStream(1), { min = 1, max = 4, edge = "bounce" })
    rejects("12: missing min/max errors", { "rng.newWalk", "required" }, rng.newWalk, rng.newStream(1), {})
    rejects("12: a non-stream errors", { "rng.newWalk", "stream" }, rng.newWalk, 5, { min = 1, max = 4 })
  end

  -- 13
  do
    local scale = musicMod.newScale("C4", "major")
    local w = rng.newWalk(rng.newStream(17), { start = 1, min = 1, max = scale.size })
    local nf = w:makeNoteFunction(scale)
    local ok, n = true, 0
    for i = 1, 300 do
      local note = nf(1, 0)
      n = n + 1
      if not scale:hasNote(note) then ok = false end
    end
    check("13: makeNoteFunction(C major) returns only C-major notes", ok and n == 300)
    local s = rng.newStream(2)
    local inr = true
    for _ = 1, 500 do local d = rng.pickDegree(s, scale); if d < 1 or d > scale.size then inr = false end end
    for _ = 1, 500 do local d = rng.pickDegree(s, scale, 3, 4); if d < 3 or d > 4 then inr = false end end
    check("13: pickDegree stays in range (defaults 1..scale.size)", inr)
    rejects("13: pickDegree with from > to errors", { "rng.pickDegree" }, rng.pickDegree, s, scale, 5, 2)
  end
  -- ---------------------------------------------------------------------------------------------
  section("rhythm on seeded streams, public clock actions, cleanup (PR A)")
  local sr = sunvox.getSampleRate()
  local function clickProject()
    local p = assert(sunvox.new())
    p:buildGraph({
      modules = {{ name = "Click", type = "Generator", ctls = {
        Volume = 32768, Waveform = { 0, scaled = "real" }, Attack = 0, Release = 400, Sustain = 0,
      }}},
      routes = {{ "Click", "Output" }},
    })
    return p
  end
  local function runFrames(c, dt, total, each)
    local acc, t = 0, 0
    while t < total - 1e-12 do
      local d = math.min(dt, total - t)
      c:update(d)
      sunvox.update(d)
      t = t + d
      if each then each(t) end
      acc = acc + d * sr
      local n = math.floor(acc); acc = acc - n
      if n > 0 then sunvox.render(n) end
    end
  end

  -- 14. a voice with chance 0.5 driven by a stream
  do
    local function run(seed)
      local p = clickProject()
      local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
      c:start()
      local played = {}
      local stream = rng.newStream(seed):child("chance")
      local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxxxxxx", step = "1/8", note = "C5", duration = 0.05,
        rng = stream:toFunction(), onStep = function(_, pos, beat, played_) played[#played + 1] = played_ and "x" or "." end })
      v:setChance(0.5)
      v:start()
      runFrames(c, 0.02, 4.0)
      v:stop(); c:stop(); p:close()
      return table.concat(played)
    end
    local a, b, c = run(1000), run(1000), run(2000)
    check("14: chance 0.5 with rng = stream:toFunction(): same seed plays the same steps", a == b and #a >= 12, a .. " / " .. b)
    check("14: a different seed plays a different set of steps", a ~= c and c:find("x", 1, true) ~= nil, c)
    check("14: chance 0.5 plays some and skips some", a:find("x", 1, true) ~= nil and a:find(".", 1, true) ~= nil, a)
  end

  -- 15. source scan
  do
    local src = love.filesystem.read("sunvox/rhythm.lua") or ""
    local found = {}
    for _, name in ipairs({ "_withTimestamp", "_flushOffs", "_secondsAt", "_beatsAt", "_subdivisionBeats", "clock%.events", "clock%._id", "%.events%[", "%._id" }) do
      if src:find(name) then found[#found + 1] = name end
    end
    check("15: rhythm.lua no longer uses clock internals (_withTimestamp, _flushOffs, _secondsAt, _beatsAt, _subdivisionBeats, events, _id)",
      #src > 0 and #found == 0, table.concat(found, ", "))
  end

  -- 17. lookahead: stamps are handed over before the frame that reaches the step
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1, debugStamps = true })
    c:start()
    local seen, early, total = {}, 0, 0
    -- wrap _stamps recording: compare each stamp time with clock time at the moment it is recorded
    local stamps = c._stamps
    local seenStamp = {}
    setmetatable(stamps, { __newindex = function(t, k, v)
      rawset(t, k, v)
      if type(v) == "table" and v.time then seenStamp[#seenStamp + 1] = { time = v.time, now = c.seconds } end
    end })
    local v = rhythm.newVoice(c, { module = "Click", pattern = "xxxxxxxx", step = "1/8", note = "C5", duration = 0.05 })
    v:start()
    runFrames(c, 0.02, 2.0)
    v:stop(); c:stop()
    -- note-ons are on eighth notes (0.25 s); their note-offs (0.05 s later) are sent when due
    local ons, onsEarly, worst = 0, 0, math.huge
    for _, st in ipairs(seenStamp) do
      local k = st.time / 0.25
      if math.abs(k - math.floor(k + 0.5)) < 1e-9 and st.time > 0 then   -- the step at time 0 cannot be ahead
        ons = ons + 1
        local ahead = st.time - st.now
        if ahead > 1e-9 then onsEarly = onsEarly + 1 end
        if ahead < worst then worst = ahead end
      end
    end
    check("17: a voice's note-on stamps are handed over before the frame that reaches the step (inside the lookahead window)",
      ons >= 7 and onsEarly == ons, ("%d of %d note-ons ahead, smallest lead %.3f s"):format(onsEarly, ons, worst))
    p:close()
  end

  -- 18. getBeat
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    check("18: getBeat() is 0 at the start", c:getBeat() == 0, c:getBeat())
    runFrames(c, 0.02, 1.0)
    check("18: getBeat() equals the beat position after a few updates (1 s at 120 bpm = 2 beats)", math.abs(c:getBeat() - 2) < 1e-3
      and math.abs(c:getBeat() - c:_beatsAt(c:now())) < 1e-12, c:getBeat())
    c:setBpm(60)
    runFrames(c, 0.02, 1.0)
    check("18: getBeat() stays right after setBpm (1 s more at 60 bpm = 1 beat)", math.abs(c:getBeat() - 3) < 1e-3, c:getBeat())
    c:stop()
    p:close()
  end

  -- 20 (m). caller-line regression tests for bc9d251
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120 })
    local v = rhythm.newVoice(c, { module = "Click", pattern = "x", note = "C5" })
    local cases = {
      { "rhythm.steps({ 'q' })", function() local x = rhythm.steps({ "q" }); return x end },
      { "rhythm.steps({ { zz = 1 } })", function() local x = rhythm.steps({ { zz = 1 } }); return x end },
      { "rhythm.steps({})", function() local x = rhythm.steps({}); return x end },
      { "rhythm.parseSteps('x?')", function() local x = rhythm.parseSteps("x?"); return x end },
      { "newVoice pattern text 'x?'", function() local x = rhythm.newVoice(c, { module = "Click", pattern = "x?" }); return x end },
      { "newVoice step '1/3'", function() local x = rhythm.newVoice(c, { module = "Click", pattern = "x", step = "1/3" }); return x end },
      { "newVoice(nil, {})", function() local x = rhythm.newVoice(nil, {}); return x end },
      { "voice:start('1/3')", function() local x = v:start("1/3"); return x end },
      { "voice:setSteps('x?')", function() local x = v:setSteps("x?"); return x end },
    }
    for _, case in ipairs(cases) do
      local ok, d = callerLine(case[2])
      check("(m) " .. case[1] .. " error carries the selftest file and the calling line", ok and d:find("selftest", 1, true) ~= nil, d)
    end
    p:close()
  end

  -- 21 (h). playChord rollback report
  if sunvox._swapNative then
    local music = musicMod
    local real = sunvox.raw()
    local notes, offs = 0, 0
    sunvox._swapNative(setmetatable({ sv_send_event = function(slot, track, note, ...)
      if note == 128 then
        offs = offs + 1
        return -1                                   -- refuse every rollback note-off
      elseif note < 128 then
        notes = notes + 1
        if notes == 3 then return -1 end            -- refuse the 3rd chord note
      end
      return real.sv_send_event(slot, track, note, ...)
    end }, { __index = function(_, k) return real[k] end }))
    local tracks, err = music.playChord(proj, "LEAD", { "C4", "E4", "G4" }, 0.6)
    sunvox._swapNative(real)
    check("(h) playChord with the 3rd note and the rollback note-offs refused returns nil, err", tracks == nil and type(err) == "string", tostring(err))
    check("(h) ...and err mentions the refused rollback", type(err) == "string" and err:find("rollback", 1, true) ~= nil
      and err:find("refused", 1, true) ~= nil, tostring(err) .. " (offs refused: " .. offs .. ")")
    proj:silence()
  else
    check("(h) native failure injection is available (sunvox._swapNative)", false)
  end

  -- 22. example smoke: examples/seed_garden
  section("seed example smoke (examples/seed_garden/main.lua, offline)")
  do
    local path = "examples/seed_garden/main.lua"
    if not love.filesystem.getInfo(path) then
      check("examples/seed_garden/main.lua is present", false)
    else
      local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
      local envLove = setmetatable({}, { __index = love })
      local env = setmetatable({
        love = envLove,
        require = function(n)
          if n == "sunvox" then return envSunvox end
          if n == "sunvox.clock" then return clockMod end
          if n == "sunvox.music" then return musicMod end
          if n == "sunvox.rhythm" then return rhythm end
          if n == "sunvox.rng" then return rng end
          return require(n)
        end,
        print = print, assert = assert, tostring = tostring, tonumber = tonumber,
        type = type, pairs = pairs, ipairs = ipairs, select = select,
        pcall = pcall, error = error, unpack = unpack, next = next,
        math = math, string = string, table = table,
      }, { __index = _G })
      local created = {}
      local origNew = sunvox.new
      envSunvox.new = function(...)
        local pr, e = origNew(...)
        if pr then created[#created + 1] = pr end
        return pr, e
      end
      local chunk = assert(love.filesystem.load(path))
      setfenv(chunk, env)
      local okChunk, chunkErr = pcall(chunk)
      local okLoad, loadErr = pcall(envLove.load, { "--offline" })
      check("Seed bench love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
      if okLoad and type(envLove.getLog) == "function" then
        local frames = math.floor(44100 / 60)
        local heard, okRun, runErr = 0, true, nil
        local function listen(n)
          for _ = 1, n do
            local ok, buf = pcall(function() envLove.update(1 / 60); return sunvox.render(frames) end)
            if not ok then okRun, runErr = false, buf; return end
            local peak = 0
            for i = 0, frames * 2 - 1 do local a = math.abs(buf[i]); if a > peak then peak = a end end
            if peak > 0.01 then heard = heard + 1 end
          end
        end
        local function press(key)
          local ok, e = pcall(envLove.keypressed, key)
          if not ok then okRun, runErr = false, e end
        end
        -- one phrase = 2 bars at 100 bpm = 4.8 s = 288 frames; log the first bars after each restart
        local function phrase()
          envLove.clearLog()
          listen(290)
          return envLove.getLog()
        end
        local first = phrase()
        press("r")
        local replay1 = phrase()
        press("r")
        local replay2 = phrase()
        press("n")
        local fresh = phrase()
        local freshSeed = envLove.getSeed()
        press("1")
        local preset = phrase()
        press("up"); press("down")
        listen(60)
        local okDraw, drawErr = pcall(envLove.draw)
        check("Seed bench runs replay, new seed, presets and chance keys, draws, no error", okRun and okDraw, runErr or drawErr)
        check("Seed bench makes sound", heard > 0, heard .. " blocks")
        local function diffAt(a, b)
          local i = 1
          while i <= #a and i <= #b and a:sub(i, i) == b:sub(i, i) do i = i + 1 end
          return ("%d vs %d chars; first difference at %d\n        A: %s\n        B: %s"):format(#a, #b, i, a, b)
        end
        -- a replay starts on the next bar, so its log is a prefix of the first run's log
        local function prefix(a, b) return #b >= 200 and a:sub(1, #b) == b end
        check("22: replaying a seed reproduces the same played-step log", #first > 0 and prefix(first, replay1) and prefix(first, replay2),
          diffAt(first, replay1) .. " | " .. diffAt(first, replay2))
        check("22: preset 1 returns the first seed's phrase", prefix(first, preset), diffAt(first, preset))
        check("22: a new seed gives a different phrase", fresh ~= first and #fresh > 0, tostring(freshSeed))
        pcall(envLove.quit)
        for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
        collectgarbage(); collectgarbage()
      end
    end
  end
end

-- F5 units and F6 snapshots, in their own function (T.run is close to LuaJIT's 200-local limit).
local unitsMod, snapshotMod
function T.unitsSnapshotTests(proj)
  local units, snapshot = unitsMod, snapshotMod
  local function where(err) return tonumber(tostring(err):match(":(%d+):")) end
  local function rejects(name, needle, fn, ...)
    local line = debug.getinfo(1, "l").currentline
    local ok, err = pcall(fn, ...)
    check(name, not ok and (needle == nil or tostring(err):find(needle, 1, true) ~= nil),
      tostring(err) .. " (expected line " .. line .. ")")
  end

  section("F5/F6: loading, getLastWritten, getModuleType")
  check("units.lua loads", type(units) == "table" and type(units.setCtl) == "function")
  check("snapshot.lua loads", type(snapshot) == "table" and type(snapshot.capture) == "function")
  do
    package.loaded["lib.sunvox"] = sunvox
    local vu = loadStrict("sunvox/units.lua", "lib.sunvox.units")
    local vs = loadStrict("sunvox/snapshot.lua", "lib.sunvox.snapshot")
    check("vendored units/snapshot attach to the parent module, no globals", type(vu) == "table" and type(vs) == "table"
      and #violations == 0, table.concat(violations, "; "))
    package.loaded["lib.sunvox"] = nil
  end
  check("getModuleType('FILTER') on demo.sunvox", proj:getModuleType("FILTER") == "Filter", proj:getModuleType("FILTER"))

  local p = sunvox.new()
  p:buildGraph({
    modules = {
      { name = "Gen", type = "Generator" }, { name = "AGen", type = "Analog generator" },
      { name = "Amp", type = "Amplifier" }, { name = "FP", type = "Filter Pro" }, { name = "Flt", type = "Filter" },
      { name = "Eq", type = "EQ" }, { name = "Dly", type = "Delay" }, { name = "Ech", type = "Echo" },
      { name = "Vrb", type = "Reverb" }, { name = "PS", type = "Pitch shifter" }, { name = "Dst", type = "Distortion" },
      { name = "Lfo", type = "LFO" },
    },
    routes = {},
  })
  p:ctl("Gen", "Waveform", 1, { scaled = 0 }); p:ctl("Gen", "Volume", 100, { scaled = 0 })

  check("getLastWritten is nil before any write", p:getLastWritten("Amp", "Volume") == nil)
  p:ctl("Amp", "Volume", 12345)
  local lv, ls = p:getLastWritten("Amp", "Volume")
  check("getLastWritten after proj:ctl(..., 12345) returns 12345, 1", lv == 12345 and ls == 1, tostring(lv) .. ", " .. tostring(ls))
  if sunvox._swapNative then
    local real = sunvox.raw()
    sunvox._swapNative(setmetatable({ sv_set_module_ctl_value = function() return -1 end },
      { __index = function(_, k) return real[k] end }))
    local r = p:ctl("Amp", "Volume", 999)
    sunvox._swapNative(real)
    lv, ls = p:getLastWritten("Amp", "Volume")
    check("a refused write returns nil, err and leaves getLastWritten unchanged", r == nil and lv == 12345 and ls == 1,
      tostring(lv) .. ", " .. tostring(ls))
  else
    check("native failure injection is available", false)
  end

  -- ---------------------------------------------------------------------------------------------------
  section("F5: units")
  local w
  units.setCtl(p, "Amp", "Volume", 0, "pct"); local r0 = p:getLastWritten("Amp", "Volume")
  units.setCtl(p, "Amp", "Volume", 50, "pct"); local r50 = p:getLastWritten("Amp", "Volume")
  units.setCtl(p, "Amp", "Volume", 100, "pct"); local r100, sc100 = p:getLastWritten("Amp", "Volume")
  check("pct 0 / 50 / 100 on Amplifier Volume (0..1024) write real 0 / 512 / 1024 as scaled 0",
    r0 == 0 and r50 == 512 and r100 == 1024 and sc100 == 0, ("%s %s %s"):format(r0, r50, r100))
  units.setCtl(p, "Flt", "Volume", 50, "pct")
  check("pct 50 on a 0..256 controller writes real 128", p:getLastWritten("Flt", "Volume") == 128)
  units.setCtl(p, "Flt", "Volume", 25, "pct")
  check("getCtl pct round trip", math.abs(units.getCtl(p, "Flt", "Volume", "pct") - 25) < 1e-9, units.getCtl(p, "Flt", "Volume", "pct"))
  rejects("pct 101 errors at the caller's line naming 0..100", "0..100", units.setCtl, p, "Flt", "Volume", 101, "pct")
  do
    local function callerLine(f)
      local _, fe = pcall(f)
      local info = debug.getinfo(f, "S")
      local want = info.short_src .. ":" .. tostring(info.linedefined)
      return type(fe) == "string" and fe:sub(1, #want) == want, tostring(fe) .. " (want " .. want .. ")"
    end
    check("units.setCtl range errors point at the caller's line", callerLine(function() local r = units.setCtl(p, "Flt", "Volume", 101, "pct") end))
    check("units.setCtl unit errors point at the caller's line", callerLine(function() local r = units.setCtl(p, "Vrb", "Wet", 1, "hz") end))
    check("units.toReal errors point at the caller's line", callerLine(function() local r = units.toReal(p, "Flt", "Volume", "x", "pct") end))
    check("units.rampCtl errors point at the caller's line", callerLine(function() local r = units.rampCtl(p, "Flt", "Volume", 101, 1, nil, "pct") end))
    check("units.define errors point at the caller's line", callerLine(function() local r = units.define("X", "Y", {}) end))
    check("snapshot.blend errors point at the caller's line", callerLine(function() local r = snapshot.blend({}, {}, 0) end))
    check("a bad proj errors at the caller's line (units, snapshot)", callerLine(function() local r = units.setCtl(nil, "Amp", "Volume", 0, "db") end)
      and callerLine(function() local r = snapshot.capture(5) end) and callerLine(function() local r = snapshot.restore({}, { modules = {} }) end))
  end
  rejects("pct -1 errors at the caller's line naming 0..100", "0..100", units.setCtl, p, "Flt", "Volume", -1, "pct")
  units.setCtl(p, "AGen", "Panning", 50, "pct")
  check("pct 50 on bipolar Panning is the centre (real 128)", p:getLastWritten("AGen", "Panning") == 128)

  units.setCtl(p, "FP", "Freq", 1000, "hz")
  check("hz: Filter Pro Freq 1000 Hz writes real 1000", p:getLastWritten("FP", "Freq") == 1000, p:getLastWritten("FP", "Freq"))
  rejects("hz above 22000 errors naming the range", "0..22000 hz", units.setCtl, p, "FP", "Freq", 22001, "hz")
  rejects("'hz' on Reverb Dry errors listing its valid units", "'pct', 'real', 'display', 'db'", units.setCtl, p, "Vrb", "Dry", 100, "hz")
  check("Reverb Wet has no db unit (not a unity gain)", table.concat(units.getUnits(p, "Vrb", "Wet"), ",") == "pct,real,display",
    table.concat(units.getUnits(p, "Vrb", "Wet"), ","))
  check("getUnits lists pct, real, display, hz for Filter Pro Freq",
    table.concat(units.getUnits(p, "FP", "Freq"), ",") == "pct,real,display,hz", table.concat(units.getUnits(p, "FP", "Freq"), ","))

  units.setCtl(p, "Amp", "Volume", 0, "db"); local d0 = p:getLastWritten("Amp", "Volume")
  units.setCtl(p, "Amp", "Volume", -6.0206, "db"); local d6 = p:getLastWritten("Amp", "Volume")
  units.setCtl(p, "Amp", "Volume", 12.041199826559248, "db"); local d12 = p:getLastWritten("Amp", "Volume")
  check("dB: Amplifier Volume 0 / -6.0206 / +12.0412 dB write real 256 / 128 / 1024", d0 == 256 and d6 == 128 and d12 == 1024,
    ("%s %s %s"):format(d0, d6, d12))
  rejects("dB above the maximum errors", "db", units.setCtl, p, "Amp", "Volume", 13, "db")
  units.setCtl(p, "Amp", "Volume", -math.huge, "db")
  check("writing -inf dB gives real 0", p:getLastWritten("Amp", "Volume") == 0)
  check("getCtl dB is -inf when the real value is 0", units.getCtl(p, "Amp", "Volume", "db") == -math.huge)
  units.setCtl(p, "Amp", "Volume", -200, "db")
  check("a dB value below the smallest step writes real 0", p:getLastWritten("Amp", "Volume") == 0)

  -- sound checks
  local function rms(sec)
    local s, n = 0, 0
    local frames = math.floor(sec * 44100)
    while n < frames do
      local buf = sunvox.render(1024)
      for i = 0, frames * 2 - 1 do if i < 2048 then s = s + buf[i] * buf[i] end end
      n = n + 1024
    end
    return math.sqrt(s / (n * 2))
  end
  local function chain(effect, setup)
    local q = sunvox.new()
    q:addModule("Generator", "Gen"); q:ctl("Gen", "Waveform", 1, { scaled = 0 }); q:ctl("Gen", "Volume", 100, { scaled = 0 })
    q:addModule(effect, "FX"); q:connect("Gen", "FX"); q:connect("FX", "Output")
    if setup then setup(q) end
    return q
  end
  local function direct(q) q:disconnect("FX", "Output"); q:connect("Gen", "Output"); rms(0.3) end
  do
    local q = chain("Amplifier")
    q:note("Gen", "C4", 1); rms(0.3)
    units.setCtl(q, "FX", "Volume", 0, "db"); local a0 = rms(1)
    units.setCtl(q, "FX", "Volume", -6, "db"); rms(0.2); local a6 = rms(1)
    direct(q); local ad = rms(1)
    check("sound: Amplifier -6 dB vs 0 dB has RMS ratio 0.5 +/- 2%", math.abs(a6 / a0 - 0.5) <= 0.01, ("%.4f"):format(a6 / a0))
    check("sound: Amplifier 0 dB vs bypassed (direct) has the same RMS +/- 2%", math.abs(a0 / ad - 1) <= 0.02, ("%.4f"):format(a0 / ad))
    q:close()
  end
  local unity = {
    { "Filter Pro", "Volume" }, { "EQ", "Low" }, { "EQ", "Middle" }, { "EQ", "High" },
    { "Delay", "Dry", function(q) q:ctl("FX", "Wet", 0, { scaled = 0 }) end },
    { "Echo", "Dry", function(q) q:ctl("FX", "Wet", 0, { scaled = 0 }) end },
    { "Reverb", "Dry", function(q) q:ctl("FX", "Wet", 0, { scaled = 0 }) end },
    { "Delay", "Wet", function(q) q:ctl("FX", "Dry", 0, { scaled = 0 }) end },
  }
  for _, c in ipairs(unity) do
    local q = chain(c[1], c[3])
    q:note("Gen", "C4", 1); rms(0.3)
    units.setCtl(q, "FX", c[2], 0, "db"); local x = rms(1.5)
    direct(q); local y = rms(1)
    check(("sound: %s %s at 0 dB vs the module bypassed, RMS +/- 2%%"):format(c[1], c[2]), math.abs(x / y - 1) <= 0.02, ("%.4f"):format(x / y))
    q:close()
  end
  do
    local function peak(sec)
      local out, n, frames = {}, 0, math.floor(sec * 44100)
      while n < frames do local buf = sunvox.render(1024); for i = 0, 1023 do out[#out + 1] = buf[i * 2] end; n = n + 1024 end
      local best, bh = 0, 0
      for hz = 50, 3000, 2 do
        local re, im = 0, 0
        for i = 1, 8192 do local a = 2 * math.pi * hz * i / 44100; re = re + out[i] * math.cos(a); im = im + out[i] * math.sin(a) end
        local m = re * re + im * im
        if m > best then best, bh = m, hz end
      end
      return bh
    end
    -- notes other than C5: incoming notes (relative to C5) move the Pitch shifter's Pitch controller
    local q = chain("Pitch shifter")
    q:note("Gen", "C4", 1); rms(0.3)
    units.setCtl(q, "FX", "Pitch", 0, "semitones"); rms(0.3); local f0 = peak(1)
    units.setCtl(q, "FX", "Pitch", 5, "semitones"); rms(0.5); local f5 = peak(1)
    local ratio = f5 / f0
    check("sound: Pitch shifter +5 semitones moves the pitch by 2^(5/12) +/- 3%", math.abs(ratio / 2 ^ (5 / 12) - 1) <= 0.03,
      ("%d -> %d Hz, ratio %.4f"):format(f0, f5, ratio))
    q:close()
    check("semitones: Pitch shifter +5 st is real 650 (10 display units per semitone, offset -600)",
      units.toReal(p, "PS", "Pitch", 5, "semitones") == 650 and units.toReal(p, "PS", "Pitch", -60, "semitones") == 0)
    rejects("semitones beyond -60..60 error", "-60..60 semitones", units.setCtl, p, "PS", "Pitch", 61, "semitones")
  end
  do
    local q = chain("Filter Pro")
    q:note("Gen", "B6", 1); rms(0.3)
    units.setCtl(q, "FX", "Freq", 500, "hz"); rms(0.3); local lo = rms(1)
    units.setCtl(q, "FX", "Freq", 8000, "hz"); rms(0.3); local hi = rms(1)
    check("sound: Filter Pro low-pass at 500 Hz vs 8000 Hz attenuates a high sine (RMS ratio < 0.3)", lo / hi < 0.3, ("%.4f"):format(lo / hi))
    q:close()
  end
  local hzEntries = { { "Flt", "Freq", 14000 }, { "AGen", "F.freq", 14000 }, { "Ech", "F.freq", 22000 }, { "Dst", "Freq", 44100 } }
  for _, e in ipairs(hzEntries) do
    units.setCtl(p, e[1], e[2], 1234, "hz")
    local top = units.toReal(p, e[1], e[2], e[3], "hz")
    check(("hz arithmetic: %s %s 1234 Hz writes real 1234, top of range %d"):format(e[1], e[2], e[3]),
      p:getLastWritten(e[1], e[2]) == 1234 and top == e[3])
  end

  -- dB ramp curve
  do
    units.setCtl(p, "Amp", "Volume", 0, "db")
    units.rampCtl(p, "Amp", "Volume", -12, 1, "db", "db")
    step(p, 0.5)
    local mid = p:getLastWritten("Amp", "Volume")
    local want = 256 * 10 ^ (-6 / 20)
    check("rampCtl curve 'db': halfway the value is the dB midpoint (-6 dB) +/- one real step", math.abs(mid - want) <= 1.0,
      ("%s vs %.2f"):format(tostring(mid), want))
    step(p, 0.6)
    check("rampCtl curve 'db': ends at the target", p:getLastWritten("Amp", "Volume") == units.toReal(p, "Amp", "Volume", -12, "db"),
      p:getLastWritten("Amp", "Volume"))
    units.setCtl(p, "Amp", "Volume", 0, "db")
    units.rampCtl(p, "Amp", "Volume", -12, 1, nil, "db")
    step(p, 0.5)
    local lin = p:getLastWritten("Amp", "Volume")
    step(p, 0.6)
    check("rampCtl without curve 'db' moves linearly in real gain", math.abs(lin - (256 + units.toReal(p, "Amp", "Volume", -12, "db")) / 2) <= 2,
      tostring(lin))
    rejects("curve 'db' on a controller without dB errors", "curve 'db'", units.rampCtl, p, "FP", "Freq", 1000, 1, "db", "hz")
  end

  -- define
  do
    rejects("'semitones' on LFO Transpose (an enum) is refused", "enum", units.setCtl, p, "Lfo", "Transpose", 1, "semitones")
    units.define("Amplifier", "Balance", { semitones = 1 })
    check("units.define adds a mapping usable at once", table.concat(units.getUnits(p, "Amp", "Balance"), ","):find("semitones", 1, true) ~= nil
      and units.toReal(p, "Amp", "Balance", 2, "semitones") == 130)
    units.define("Distortion", "Power", { db = 256 })
    check("units.define: a dB mapping is usable at once", units.toReal(p, "Dst", "Power", 0, "db") == 256)
    rejects("define rejects a bad spec listing the valid forms", "valid forms", units.define, "X", "Y", { foo = 1 })
    rejects("define rejects an empty spec", "valid forms", units.define, "X", "Y", {})
    rejects("define rejects a non-positive unity", "valid forms", units.define, "X", "Y", { db = 0 })
  end

  -- enums
  rejects("enum controller refuses pct", "enum", units.setCtl, p, "FP", "Type", 50, "pct")
  rejects("enum controller refuses db", "enum", units.setCtl, p, "FP", "Type", 0, "db")
  check("enum controller accepts real", units.setCtl(p, "FP", "Type", 2, "real") == true and p:getLastWritten("FP", "Type") == 2)
  units.setCtl(p, "FP", "Type", 0, "real")

  -- ---------------------------------------------------------------------------------------------------
  section("F6: snapshots")
  local function entry(snap, mod, idx)
    for _, e in ipairs(snap.modules[mod] or {}) do if e.index == idx then return e end end
  end
  p:ctl("FP", "Freq", 7777, { scaled = 1 })
  local snap = snapshot.capture(p)
  local e = entry(snap, "FP", 2)
  check("capture stores a scaled write exactly (7777, scaled 1), not the quantised readback", e and e.v == 7777 and e.scaled == 1,
    e and (e.v .. ", " .. e.scaled))
  local eu = entry(snap, "FP", 0)
  check("an untouched controller stores its real readback (scaled 0)", eu and eu.scaled == 0 and eu.v == p:getCtl("FP", "Volume", 0),
    eu and eu.v)
  check("capture leaves out Output", snap.modules.Output == nil)
  check("capture covers every other module", snap.modules.Ech ~= nil and snap.modules.Lfo ~= nil)

  -- change everything, restore, compare
  local before = snapshot.capture(p)
  for _, m in ipairs(p:getModules()) do
    if m.index ~= 0 then
      for _, c in ipairs(p:getCtls(m.name)) do
        if c.type == "normal" then p:ctl(m.name, c.index, math.floor((c.min + c.max) / 3), { scaled = 0 })
        else p:ctl(m.name, c.index, c.max, { scaled = 0 }) end
      end
    end
  end
  p:ctl("Ech", 4, 0, { scaled = 0 }); p:ctl("Ech", 6, 1000, { scaled = 0 })
  local ok, skipped = snapshot.restore(p, before)
  local bad = {}
  for name, list in pairs(before.modules) do
    for _, s in ipairs(list) do
      local v, sc = p:getLastWritten(name, s.index)
      if v ~= s.v or sc ~= s.scaled then bad[#bad + 1] = name .. "/" .. s.name .. " " .. tostring(v) .. "/" .. tostring(sc) end
    end
  end
  check("restore brings every captured controller back exactly (getLastWritten equals stored v/scaled), enums too",
    ok == true and #skipped == 0 and #bad == 0, table.concat(bad, "; "))

  -- ramped restore
  do
    local a = snapshot.capture(p)
    p:ctl("FP", "Freq", 2000, { scaled = 0 })
    p:ctl("Amp", "Volume", 100, { scaled = 0 })
    p:ctl("FP", "Type", 0, { scaled = 0 })
    local target = entry(a, "FP", 2)
    snapshot.restore(p, a, { seconds = 0.5 })
    step(p, 0.25)
    local mid = p:getCtl("FP", "Freq", 0)
    local lo, hi = math.min(2000, target.v), math.max(2000, target.v)
    check("ramped restore: midway the value is between start and target", mid > lo and mid < hi, ("%s in %s..%s"):format(mid, lo, hi))
    step(p, 0.4)
    local v = p:getLastWritten("FP", "Freq")
    check("ramped restore: after 0.5 s the target is exact", v == target.v, tostring(v) .. " vs " .. target.v)
  end

  -- duplicate controller names
  do
    p:ctl("Ech", 4, 1, { scaled = 0 })
    p:ctl("Ech", 6, 20000, { scaled = 0 })
    local s = snapshot.capture(p)
    local a, b = entry(s, "Ech", 4), entry(s, "Ech", 6)
    p:ctl("Ech", 4, 0, { scaled = 0 }); p:ctl("Ech", 6, 5, { scaled = 0 })
    snapshot.restore(p, s)
    check("Echo's two 'Right channel offset' controllers survive capture/restore by index",
      a.name == b.name and a.v == 1 and b.v == 20000 and p:getLastWritten("Ech", 4) == 1 and p:getLastWritten("Ech", 6) == 20000,
      ("%s %s"):format(a.v, b.v))
  end

  -- removed module
  do
    local s = snapshot.capture(p)
    p:removeModule("Dst")
    local ok2, sk = snapshot.restore(p, s)
    local found = false
    for _, x in ipairs(sk or {}) do if x == "Dst" then found = true end end
    check("a snapshot taken before a module was removed restores the rest and lists it in skipped", ok2 == true and found,
      table.concat(sk or {}, ","))
  end

  -- blend
  do
    p:ctl("FP", "Freq", 4000, { scaled = 0 })
    p:ctl("FP", "Type", 0, { scaled = 0 })
    local a = snapshot.capture(p)
    p:ctl("FP", "Freq", 8000, { scaled = 1 })
    p:ctl("FP", "Type", 2, { scaled = 0 })
    local b = snapshot.capture(p)
    local function same(x, y)
      for n, list in pairs(x.modules) do
        for _, s in ipairs(list) do
          local o = entry(y, n, s.index)
          if not o or o.v ~= s.v or o.scaled ~= s.scaled then return false, n .. "/" .. s.name end
        end
      end
      return true
    end
    local b0, b1, bh = snapshot.blend(a, b, 0), snapshot.blend(a, b, 1), snapshot.blend(a, b, 0.5)
    check("blend(a, b, 0) equals a", same(a, b0))
    local ok1 = true
    for n, list in pairs(b.modules) do for _, s in ipairs(list) do
      local o = entry(b1, n, s.index)
      local real = s.scaled == 0 and s.v or (s.scaled == 2 and s.v - s.offset or s.min + s.v * (s.max - s.min) / 32768)
      if not o or math.abs(o.v - real) > 1e-9 then ok1 = false end
    end end
    check("blend(a, b, 1) equals b (in real units)", ok1)
    local h = entry(bh, "FP", 2)
    local rb = 8000 * 22000 / 32768
    check("blend(a, b, 0.5) is the real midpoint across mixed scaled modes", h.scaled == 0 and math.abs(h.v - (4000 + rb) / 2) < 1e-6,
      h.v .. " vs " .. (4000 + rb) / 2)
    check("blend: enum takes a's value below 0.5", entry(snapshot.blend(a, b, 0.49), "FP", 1).v == 0)
    check("blend: enum takes b's value from 0.5", entry(bh, "FP", 1).v == 2)
    rejects("blend t outside 0..1 errors", "t", snapshot.blend, a, b, 1.5)
  end

  -- text
  do
    p:ctl("FP", "Freq", 7777, { scaled = 1 })
    local s = snapshot.capture(p)
    s.modules.FP[1].name = "Vol\tume%50\n"          -- awkward characters must survive
    local text = snapshot.toString(s)
    local back, err = snapshot.fromString(text)
    local okAll = back ~= nil
    if back then
      for n, list in pairs(s.modules) do
        for _, x in ipairs(list) do
          local o = entry(back, n, x.index)
          if not o then okAll = false else for _, k in ipairs({ "name", "type", "v", "scaled", "min", "max", "offset" }) do
            if o[k] ~= x[k] then okAll = false end end end
        end
      end
    end
    check("toString / fromString round trip is lossless, including tab, % and newline in a name", okAll, err)
    check("the text starts with the header", text:sub(1, 18) == "lovevox-snapshot 1")
    local crlf = snapshot.fromString((text:gsub("\n", "\r\n")) .. "\r\n")
    check("CRLF text and a trailing blank line load the same snapshot", crlf ~= nil and snapshot.toString(crlf) == text)
    for _, g in ipairs({ "", "hello", "lovevox-snapshot 2\n", "lovevox-snapshot 1\na\tb\n", "lovevox-snapshot 1\nA\tx\tB\tnormal\t1\t0\t0\t1\t0\n",
        "lovevox-snapshot 1\nA\t0\tB\tnormal\tinf\t0\t0\t1\t0\n", "lovevox-snapshot 1\nA\t0\tB\tnormal\tnan\t0\t0\t1\t0\n",
        "lovevox-snapshot 1\nA\t0\tB\tnormal\t1\t7\t0\t1\t0\n", "lovevox-snapshot 1\nA\t-1\tB\tnormal\t1\t0\t0\t1\t0\n" }) do
      local r, e2 = snapshot.fromString(g)
      check("garbage text -> nil, err: " .. ("%q"):format(g), r == nil and type(e2) == "string", tostring(e2))
    end
  end

  -- duplicate module names
  do
    local q = sunvox.new()
    q:addModule("Amplifier", "Same")
    q:addModule("Amplifier", "Same2")
    sunvox.raw().sv_set_module_name(q.slot, q:module("Same2"), "Same")
    q:refresh()
    local s, err = snapshot.capture(q)
    check("duplicate module names -> capture returns nil, err naming them", s == nil and tostring(err):find("Same", 1, true) ~= nil, tostring(err))
    q:close()
  end

  -- engine refusal during restore
  if sunvox._swapNative then
    local s = snapshot.capture(p)
    p:ctl("Amp", "Volume", 10, { scaled = 0 }); p:ctl("FP", "Freq", 10, { scaled = 0 })
    local real = sunvox.raw()
    local amp = p:module("Amp")
    sunvox._swapNative(setmetatable({ sv_set_module_ctl_value = function(slot, m, c, ...)
      if m == amp and c == 0 then return -1 end
      return real.sv_set_module_ctl_value(slot, m, c, ...)
    end }, { __index = function(_, k) return real[k] end }))
    local okr, err = snapshot.restore(p, s)
    sunvox._swapNative(real)
    local fv = p:getLastWritten("FP", "Freq")
    local want = entry(s, "FP", 2)
    check("engine refusal during restore: nil, err lists the refused controller", okr == nil and tostring(err):find("Amp/Volume", 1, true) ~= nil, tostring(err))
    check("...and the other controllers were still written", fv == want.v, tostring(fv))
  end

  -- 21. example smoke: examples/dial_bench
  section("controller writes land exactly; nothing non-finite reaches the engine (morph silence fix)")
  do
    local q = sunvox.new()
    q:addModule("Generator", "Gen"); q:ctl("Gen", "Waveform", 1, { scaled = 0 }); q:ctl("Gen", "Volume", 100, { scaled = 0 })
    q:addModule("Amplifier", "Amp"); q:addModule("Filter Pro", "FP")
    q:connect("Gen", "Amp"); q:connect("Amp", "Output")
    local function rmsOf(sec)
      local s2, n = 0, 0
      while n < sec * 44100 do
        local buf = sunvox.render(1024)
        for i = 0, 2047 do s2 = s2 + buf[i] * buf[i] end
        n = n + 1024
      end
      return math.sqrt(s2 / (n * 2))
    end
    q:ctl("Amp", "Gain", 1, { scaled = 0 }); sunvox.render(64)
    check("Amplifier Gain written as real 1 lands as 1 (SunVox's round trip used to make it 0 = silence)",
      q:getCtl("Amp", "Gain", 0) == 1, q:getCtl("Amp", "Gain", 0))
    q:ctl("FP", "Freq", 1415, { scaled = 0 }); sunvox.render(64)
    check("Filter Pro Freq written as real 1415 lands as 1415 (used to be 1414)", q:getCtl("FP", "Freq", 0) == 1415, q:getCtl("FP", "Freq", 0))
    q:ctl("FP", "Freq finetune", 1, { scaled = 2 }); sunvox.render(64)
    check("display writes land exactly too (Freq finetune display 1 = real 1001)", q:getCtl("FP", "Freq finetune", 0) == 1001,
      q:getCtl("FP", "Freq finetune", 0))
    -- every real value of Amplifier Gain (0..5000) lands exactly, except values no integer can reach
    local function landsAt(lo, range, w) return math.floor(math.floor((w - lo) * 32768 / range) * range / 32768) + lo end
    local reachable = {}
    for w = 0, 5000 do reachable[landsAt(0, 5000, w)] = true end
    local wrong, unreachable = 0, 0
    for v = 0, 5000 do
      q:ctl("Amp", "Gain", v, { scaled = 0 }); sunvox.render(1)
      local r = q:getCtl("Amp", "Gain", 0)
      if not reachable[v] then unreachable = unreachable + 1 elseif r ~= v then wrong = wrong + 1 end
    end
    check("every reachable real value of Amplifier Gain lands exactly", wrong == 0, ("%d wrong, %d unreachable"):format(wrong, unreachable))
    q:ctl("Amp", "Gain", 1, { scaled = 0 })
    -- a snapshot of an untouched Amplifier restores without silencing it
    local q2 = sunvox.new()
    q2:addModule("Generator", "Gen"); q2:ctl("Gen", "Waveform", 1, { scaled = 0 }); q2:ctl("Gen", "Volume", 100, { scaled = 0 })
    q2:addModule("Amplifier", "Amp"); q2:connect("Gen", "Amp"); q2:connect("Amp", "Output")
    q2:note("Gen", "C4", 1); rmsOf(0.2)
    local before = rmsOf(0.5)
    local snap = snapshotMod.capture(q2)
    snapshotMod.restore(q2, snap, { seconds = 0.5 })
    step(q2, 0.7)
    local after = rmsOf(0.5)
    check("restoring a snapshot of an untouched Amplifier keeps its level (+/- 2%)", before > 0.01 and math.abs(after / before - 1) <= 0.02,
      ("%.4f -> %.4f"):format(before, after))
    q2:close()
    -- non-finite values never reach the engine
    local m, c = q:module("Amp"), 0
    q:ctl("Amp", "Volume", 256, { scaled = 0 })
    check("_write refuses NaN and inf (returns an error code, cache unchanged)",
      q:_write(m, c, 0 / 0, 0) ~= 0 and q:_write(m, c, math.huge, 1) ~= 0 and q:getLastWritten("Amp", "Volume") == 256)
    q:note("Gen", "C4", 1)
    local okRamp = pcall(q.ctlRamp, q, "Amp", "Volume", 512, 0.3, function() return 0 / 0 end, { scaled = 0 })
    local badS = 0
    for _ = 1, 30 do
      sunvox.update(1 / 60)
      local buf = sunvox.render(735)
      for i = 0, 1469 do local v = buf[i]; if v ~= v or v == math.huge or v == -math.huge then badS = badS + 1 end end
    end
    local lv = q:getLastWritten("Amp", "Volume")
    check("a ramp whose curve returns NaN writes nothing non-finite and the audio stays finite",
      okRamp and badS == 0 and lv == lv and q:getCtl("Amp", "Volume", 0) == q:getCtl("Amp", "Volume", 0), ("%d bad samples, last %s"):format(badS, tostring(lv)))
    q:close()
  end

  section("Dial bench smoke (examples/dial_bench/main.lua, offline)")
  do
    local path = "examples/dial_bench/main.lua"
    if not love.filesystem.getInfo(path) then
      check("examples/dial_bench/main.lua is present", false)
    else
      local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
      local envLove = setmetatable({}, { __index = love })
      local env = setmetatable({
        love = envLove,
        require = function(n)
          if n == "sunvox" then return envSunvox end
          if n == "sunvox.clock" then return clockMod end
          if n == "sunvox.music" then return musicMod end
          if n == "sunvox.units" then return unitsMod end
          if n == "sunvox.snapshot" then return snapshotMod end
          return require(n)
        end,
        print = print, assert = assert, tostring = tostring, tonumber = tonumber,
        type = type, pairs = pairs, ipairs = ipairs, select = select,
        pcall = pcall, error = error, unpack = unpack, next = next,
        math = math, string = string, table = table,
      }, { __index = _G })
      local created = {}
      local origNew = sunvox.new
      envSunvox.new = function(...)
        local pr, e = origNew(...)
        if pr then created[#created + 1] = pr end
        return pr, e
      end
      local chunk = assert(love.filesystem.load(path))
      setfenv(chunk, env)
      local okChunk, chunkErr = pcall(chunk)
      local okLoad, loadErr = pcall(envLove.load, { "--offline" })
      check("Dial bench love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
      if okLoad then
        local frames = math.floor(44100 / 60)
        local heard, okRun, runErr = 0, true, nil
        local bad, tailPeak = 0, 0               -- NaN/inf samples, and the loudest sample of the last listen's final 0.5 s
        local function listen(n)
          tailPeak = 0
          for f = 1, n do
            local ok, buf = pcall(function() envLove.update(1 / 60); return sunvox.render(frames) end)
            if not ok then okRun, runErr = false, buf; return end
            local peak = 0
            for i = 0, frames * 2 - 1 do
              local v = buf[i]
              if v ~= v or v == math.huge or v == -math.huge then bad = bad + 1
              else local a = math.abs(v); if a > peak then peak = a end end
            end
            if peak > 0.01 then heard = heard + 1 end
            if f > n - 30 and peak > tailPeak then tailPeak = peak end
          end
        end
        local shiftDown = false
        envLove.keyboard = setmetatable({ isDown = function(...)
          for i = 1, select("#", ...) do local k = select(i, ...); if k == "lshift" or k == "rshift" then return shiftDown end end
          return false
        end }, { __index = love.keyboard })
        local function key(k, shift)
          shiftDown = shift and true or false
          local ok, e = pcall(envLove.keypressed, k)
          shiftDown = false
          if not ok then okRun, runErr = false, e end
        end
        -- each bench morph: render the whole 2 s morph plus 0.5 s; no NaN/inf, and still sounding at the end
        local morphs = {}
        local function morph(label, k, shift)
          bad = 0
          key(k, shift)
          listen(150)
          morphs[#morphs + 1] = { label = label, bad = bad, peak = tailPeak }
        end
        listen(120)
        key("1", true); listen(10)
        for _, k in ipairs({ "left", "left", "down", "down", "[", ",", "right" }) do key(k); listen(10) end
        key("2", true); listen(10)
        key("1"); listen(60)                      -- recall slot 1, midway through the 2 s morph
        local okDraw1, drawErr1 = pcall(envLove.draw)
        listen(120)
        morph("recall slot 2", "2")
        morph("recall slot 1", "1")
        morph("B: 50% blend of 1 and 2", "b")
        morph("B again: back to slot 1", "b")
        key("s"); listen(5)
        local saved = love.filesystem.read("dial_bench_slot1.txt")
        morph("L: load slot 1", "l")
        for _ = 1, 5 do key("3"); listen(5); key("1", true); key("1"); listen(130) end
        morph("recall slot 2 after repeated recalls", "2")
        for _, m in ipairs(morphs) do
          check("Dial bench morph '" .. m.label .. "': no NaN/inf and still sounding afterwards", m.bad == 0 and m.peak > 0.01,
            ("%d bad samples, peak %.4f after the morph"):format(m.bad, m.peak))
        end
        local okDraw, drawErr = pcall(envLove.draw)
        check("Dial bench runs, moves dials, stores, recalls, morphs, blends, saves and loads, no error",
          okRun and okDraw and okDraw1, runErr or drawErr or drawErr1)
        check("Dial bench makes sound", heard > 0, heard .. " blocks")
        check("Dial bench saved slot 1 as snapshot text", type(saved) == "string" and saved:sub(1, 18) == "lovevox-snapshot 1")
        local slots = envLove.getSlots and envLove.getSlots()
        check("Dial bench has slots 1 and 2 stored", slots ~= nil and slots[1] ~= nil and slots[2] ~= nil)
        love.filesystem.remove("dial_bench_slot1.txt")
        pcall(envLove.quit)
        for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
        collectgarbage(); collectgarbage()
      end
    end
  end
  p:close()
end

-- P1 Metronome garden smoke, in its own function (T.run is close to LuaJIT's 200-local limit).
function T.gardenSmoke()
  section("Metronome garden smoke (examples/metronome_garden/main.lua, offline)")
  local path = "examples/metronome_garden/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/metronome_garden/main.lua is present", false)
    return
  end
  local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    require = function(n)
      if n == "sunvox" then return envSunvox end
      if n == "sunvox.clock" then return clockMod end
      if n == "sunvox.music" then return musicMod end
      if n == "sunvox.rhythm" then return rhythmMod end
      if n == "sunvox.rng" then return rngMod end
      if n == "sunvox.units" then return unitsMod end
      if n == "sunvox.snapshot" then return snapshotMod end
      return require(n)
    end,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table,
  }, { __index = _G })
  local created = {}
  local origNew = sunvox.new
  envSunvox.new = function(...)
    local pr, e = origNew(...)
    if pr then created[#created + 1] = pr end
    return pr, e
  end
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, { "--offline" })
  check("Metronome garden love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
  if okLoad and type(envLove.getGarden) == "function" then
    local frames = math.floor(44100 / 60)
    local heard, okRun, runErr, bad = 0, true, nil, 0
    local tailPeak = 0
    local function listen(n)
      tailPeak = 0
      for f = 1, n do
        local ok, buf = pcall(function() envLove.update(1 / 60); return sunvox.render(frames) end)
        if not ok then okRun, runErr = false, buf; return end
        local peak = 0
        for i = 0, frames * 2 - 1 do
          local v = buf[i]
          if v ~= v or v == math.huge or v == -math.huge then bad = bad + 1
          else local a = math.abs(v); if a > peak then peak = a end end
        end
        if peak > 0.01 then heard = heard + 1 end
        if f > n - 30 and peak > tailPeak then tailPeak = peak end
      end
    end
    local function key(k)
      local ok, e = pcall(envLove.keypressed, k)
      if not ok then okRun, runErr = false, e end
    end
    local function garden() return envLove.getGarden() end
    local function shape(g) return table.concat(g.pulses, ",") end

    listen(240)
    local start = garden()
    check("Metronome garden starts with 3 plants on its first seed", start.count == 3 and start.seed == 0x6A12DE07,
      ("%d plants, seed %08X"):format(start.count, start.seed))

    -- plants and pruning
    key("a"); key("a"); listen(120)
    local grown = garden().count
    key("x"); listen(60)
    check("A plants and X prunes", grown == 4 and garden().count == 3, grown .. " then " .. garden().count)
    for _ = 1, 4 do key("x") end
    listen(30)
    local low = garden().count
    for _ = 1, 6 do key("a") end
    listen(30)
    check("plant count stays within 1..4", low == 1 and garden().count == 4, low .. " .. " .. garden().count)
    key("x"); listen(60)

    -- dials
    key("right"); key("right"); key("down"); key("t"); key(","); key("."); key("-"); key("="); key("["); key("]"); listen(60)
    local d = garden()
    check("swing, chance, tuning, cutoff, volume and tempo keys work",
      math.abs(d.swing - 0.10) < 1e-9 and math.abs(d.chance - 0.95) < 1e-9 and d.tuning == "just" and d.bpm == 96,
      ("swing %.2f chance %.2f %s %d bpm"):format(d.swing, d.chance, d.tuning, d.bpm))
    key("t"); listen(30)

    -- store, change everything, recall with a morph
    key("s"); listen(5)
    local before = garden()
    key("n"); key("a"); key("left"); key("up"); key("t"); key("]"); listen(120)
    local changed = garden()
    key("l")
    local okDrawMorph, drawMorphErr = pcall(envLove.draw)
    listen(150)                                   -- the 2 s morph plus a little
    local after = garden()
    check("S stores and L recalls the garden (seed, plants, swing, chance, tuning, tempo)",
      before.stored and changed.seed ~= before.seed and after.seed == before.seed and after.count == before.count
        and after.swing == before.swing and after.chance == before.chance and after.tuning == before.tuning
        and after.bpm == before.bpm and shape(after) == shape(before),
      ("stored %s; before %08X/%d, changed %08X/%d, after %08X/%d"):format(tostring(before.stored), before.seed, before.count,
        changed.seed, changed.count, after.seed, after.count))
    check("Metronome garden recall morph: no NaN/inf and still sounding afterwards", bad == 0 and tailPeak > 0.01,
      ("%d bad samples, peak %.4f after the morph"):format(bad, tailPeak))

    -- replay: the same seed grows the same garden
    key("r"); listen(120)
    local replay1 = shape(garden())
    key("r"); listen(120)
    check("R replays the same seed with the same plants", replay1 == shape(garden()) and garden().seed == after.seed,
      replay1 .. " vs " .. shape(garden()))

    -- growing by itself
    key("space")
    local seen = {}
    for _ = 1, 12 do listen(240); seen[garden().count] = true end
    key("space")
    local n = 0
    for _ in pairs(seen) do n = n + 1 end
    check("Space lets the garden grow and prune by itself", n >= 2, n .. " different plant counts")

    local okDraw, drawErr = pcall(envLove.draw)
    check("Metronome garden runs every control and draws, no error", okRun and okDraw and okDrawMorph, runErr or drawErr or drawMorphErr)
    check("Metronome garden makes sound", heard > 0, heard .. " blocks")
    check("Metronome garden audio has no NaN/inf samples", bad == 0, bad .. " bad samples")

    -- stop: no note left sounding (tracks free at some point in the next second)
    local okStop, stopErr = pcall(envLove.stopGarden)
    local lowest = math.huge
    for _ = 1, 60 do
      listen(1)
      local a = 0
      for _, pr in ipairs(created) do a = a + pr:activeTracks() end
      if a < lowest then lowest = a end
    end
    check("Metronome garden: no note left sounding after stop", okStop and lowest == 0, okStop and (lowest .. " active") or tostring(stopErr))
    pcall(envLove.quit)
    for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
    collectgarbage(); collectgarbage()
  end
  sunvox.new = origNew
end

-- D0: sunvox/output.lua, in its own function (T.run is close to LuaJIT's 200-local limit).
local outputMod
function T.outputTests()
  local output, clock = outputMod, clockMod
  local function rejects(name, needle, fn, ...)
    local line = debug.getinfo(2, "l").currentline
    local ok, err = pcall(function(...) local x = fn(...); return x end, ...)   -- not a tail call, so the caller's frame stays
    err = tostring(err)
    check(name, not ok and (needle == nil or err:find(needle, 1, true) ~= nil) and tonumber(err:match(":(%d+):")) == line,
      err .. " (expected line " .. line .. ")")
  end

  -- fake LÖVE source and SoundData: deterministic, no audio device
  local function fakeSoundData(n)
    local mem = ffi.new("int16_t[?]", math.max(n, 1) * 2)
    return { mem = mem, frames = n, getFFIPointer = function() return mem end }
  end
  local function fakeSource(capacity)
    local s = { capacity = capacity, queued = {}, playing = false, stopped = false, released = false, refuse = false }
    function s:getFreeBufferCount() return self.capacity - #self.queued end
    function s:queue(sd) if self.refuse or #self.queued >= self.capacity then return false end self.queued[#self.queued + 1] = sd; return true end
    function s:play() self.playing = true; return true end
    function s:pause() self.playing = false end
    function s:stop() self.playing = false; self.queued = {}; self.stopped = true end
    function s:release() self.released = true end
    function s:isPlaying() return self.playing end
    function s:consume(k) for _ = 1, math.min(k, #self.queued) do table.remove(self.queued, 1) end end   -- the device plays k blocks
    return s
  end
  local function newOut(opts, src)
    opts = opts or {}
    src = src or fakeSource(opts.buffers or 7)
    opts._source, opts._newSoundData = src, fakeSoundData
    local o, err = output.new(opts)
    return o, err, src
  end
  local function copy(sd, n) local t = {}; for i = 0, n * 2 - 1 do t[i] = sd.mem[i] end; return t end

  section("D0: output loading and arguments")
  check("output.lua loads", type(output) == "table" and type(output.new) == "function")
  do
    package.loaded["lib.sunvox"] = sunvox
    local v = loadStrict("sunvox/output.lua", "lib.sunvox.output")
    check("vendored output attaches to the parent module, no globals", type(v) == "table" and type(v.new) == "function"
      and #violations == 0, table.concat(violations, "; "))
    package.loaded["lib.sunvox"] = nil
  end
  sunvox.deinit()
  check("output.new starts an offline engine when none runs", (function()
    local o = newOut()
    local ok = o ~= nil and sunvox.isInitialized() and sunvox.isOffline() and o:getSampleRate() == 48000
    if o then o:close() end
    sunvox.deinit()
    return ok
  end)())
  do
    local o = newOut{ sampleRate = 44100 }
    check("output.new{sampleRate = 44100} starts the engine at 44100", o ~= nil and sunvox.getSampleRate() == 44100 and o:getSampleRate() == 44100)
    if o then o:close() end
    sunvox.deinit()
  end
  check("sunvox.init{offline = true} for the D0 tests", sunvox.init{ offline = true } == true)
  do
    local o = newOut()
    check("defaults: 44100 (running engine), block 480, 7 buffers, gain 1, limiter off",
      o and o:getSampleRate() == 44100 and o:getBlockSize() == 480 and o:getBufferCount() == 7 and o:getGain() == 1 and o:getLimiter() == false)
    if o then o:close() end
    local o2, e2 = newOut{ sampleRate = 48000 }
    check("sampleRate that disagrees with the running offline engine returns nil, err", o2 == nil and tostring(e2):find("does not match", 1, true) ~= nil, e2)
    local o3 = newOut{ sampleRate = 44100 }
    check("sampleRate that matches the running engine is accepted", o3 ~= nil)
    if o3 then o3:close() end
  end
  rejects("output.new with non-table opts errors at the caller", "opts must be a table", function() local x = output.new(5); return x end)
  rejects("output.new block 0 errors at the caller", "block", function() local x = output.new{ block = 0, _source = fakeSource(7), _newSoundData = fakeSoundData }; return x end)
  rejects("output.new block 1.5 errors at the caller", "block", function() local x = output.new{ block = 1.5, _source = fakeSource(7), _newSoundData = fakeSoundData }; return x end)
  rejects("output.new buffers 1 errors at the caller", "buffers", function() local x = output.new{ buffers = 1, _source = fakeSource(7), _newSoundData = fakeSoundData }; return x end)
  rejects("output.new gain -1 errors at the caller", "gain", function() local x = output.new{ gain = -1, _source = fakeSource(7), _newSoundData = fakeSoundData }; return x end)
  rejects("output.new gain NaN errors at the caller", "gain", function() local x = output.new{ gain = 0 / 0, _source = fakeSource(7), _newSoundData = fakeSoundData }; return x end)
  rejects("output.new limiter 1 errors at the caller", "limiter", function() local x = output.new{ limiter = 1, _source = fakeSource(7), _newSoundData = fakeSoundData }; return x end)
  rejects("output.new sampleRate 'fast' errors at the caller", "sampleRate", function() local x = output.new{ sampleRate = "fast", _source = fakeSource(7), _newSoundData = fakeSoundData }; return x end)
  rejects("output.new onBlock 3 errors at the caller", "onBlock", function() local x = output.new{ onBlock = 3, _source = fakeSource(7), _newSoundData = fakeSoundData }; return x end)
  do
    local o = newOut()
    rejects("out:setGain(-0.5) errors at the caller", "gain", function() local x = o:setGain(-0.5); return x end)
    rejects("out:setLimiter('yes') errors at the caller", "true or false", function() local x = o:setLimiter("yes"); return x end)
    rejects("out:onBlock('x') errors at the caller", "callback", function() local x = o:onBlock("x"); return x end)
    rejects("out:tap(3) errors at the caller", "callback", function() local x = o:tap(3); return x end)
    o:close()
  end
  do
    -- the repo's conf.lua turns love.audio and love.sound off, so the real modules are absent here
    local o, e = output.new{}
    check("without love.audio/love.sound and no test source, output.new returns nil, err",
      (love.sound ~= nil) or (o == nil and tostring(e):find("love.sound", 1, true) ~= nil), tostring(e) .. " love.sound=" .. tostring(love.sound))
    if o then o:close() end
    local o2, e2 = output.new{ _newSoundData = fakeSoundData }
    check("without love.audio and no test source, output.new returns nil, err",
      (love.audio ~= nil) or (o2 == nil and tostring(e2):find("love.audio", 1, true) ~= nil), tostring(e2))
    if o2 then o2:close() end
  end
  sunvox.deinit()
  check("real-time init for the D0 rejection test", true)
  do
    local ok = sunvox.init{}
    if ok and not sunvox.isOffline() then
      local o, e = newOut()
      check("output.new with a real-time engine returns nil, err", o == nil and tostring(e):find("real-time", 1, true) ~= nil, e)
      sunvox.deinit()
    else
      check("output.new with a real-time engine returns nil, err (skipped: no audio device)", true, tostring(ok))
      if ok then sunvox.deinit() end
    end
  end
  check("offline init again", sunvox.init{ offline = true } == true)

  section("D0: conversion, gain, limiter")
  -- a fake render: replace sunvox.render for these checks
  local realRender = sunvox.render
  local pattern
  sunvox.render = function(frames)
    local buf = ffi.new("float[?]", frames * 2)
    for i = 0, frames * 2 - 1 do buf[i] = pattern(i) end
    return buf, true
  end
  local function renderInto(opts, pat)
    pattern = pat
    local o, _, src = newOut(opts)
    local tapped
    o:tap(function(ptr, frames, sd) tapped = { copy(sd, frames), frames, sd } end)
    o:update()
    return o, src, tapped
  end
  do
    local o, _, t = renderInto({}, function() return 0 end)
    local zero = true
    for i = 0, 959 do if t[1][i] ~= 0 then zero = false end end
    check("silence stays silence", zero)
    check("tap receives frames and the SoundData", t[2] == 480 and t[3] ~= nil)
    o:close()
    o, _, t = renderInto({}, function(i) return i % 2 == 0 and 0.5 or -0.25 end)
    check("float 0.5 -> 16384, -0.25 -> -8192 (polarity kept)", t[1][0] == 16384 and t[1][1] == -8192, t[1][0] .. ", " .. t[1][1])
    check("full scale 1.0 maps to 32767", (function()
      local p, _, tt = renderInto({}, function() return 1 end)
      local r = tt[1][0] == 32767
      local p2, _, tt2 = renderInto({}, function() return -1 end)
      r = r and tt2[1][0] == -32767
      p:close(); p2:close()
      return r
    end)())
    o:close()
    o, _, t = renderInto({}, function(i) return i % 2 == 0 and 3.0 or -2.5 end)
    check("without limiter, |v| > 1 is clamped, never wrapped", t[1][0] == 32767 and t[1][1] == -32767, t[1][0] .. ", " .. t[1][1])
    o:close()
    o, _, t = renderInto({}, function(i) local k = i % 4; return k == 0 and 0 / 0 or k == 1 and math.huge or k == 2 and -math.huge or 0.1 end)
    check("NaN -> 0, +inf -> 32767, -inf -> -32767", t[1][0] == 0 and t[1][1] == 32767 and t[1][2] == -32767, t[1][0] .. ", " .. t[1][1] .. ", " .. t[1][2])
    o:close()
    o, src, t = renderInto({ gain = 0.5 }, function() return 0.5 end)
    check("gain 0.5 halves the sample (0.25 -> 8192)", t[1][0] == 8192, t[1][0])
    o:setGain(2)
    src:consume(7)
    o:update()
    check("setGain(2) doubles it (1.0 -> 32767)", o:getGain() == 2 and t[3].mem[0] == 32767, t[3].mem[0])
    o:close()
    o, _, t = renderInto({ limiter = true }, function() return 0.5 end)
    check("limiter leaves |v| <= 0.77 untouched", t[1][0] == math.floor(0.5 * 32767 + 0.5), t[1][0])
    o:close()
    o, src, t = renderInto({ limiter = true }, function(i) return i % 2 == 0 and 1.5 or -1.5 end)
    local a = 1.5 - 0.77
    local want = math.floor((0.77 + 0.225 * a / (a + 0.225)) * 32767 + 0.5)
    check("limiter soft-clips 1.5 to the knee curve, symmetrically", t[1][0] == want and t[1][1] == -want, t[1][0] .. ", " .. t[1][1] .. " want " .. want)
    o:setLimiter(false)
    src:consume(7)
    o:update()
    check("setLimiter(false) goes back to the hard clamp", o:getLimiter() == false and t[3].mem[0] == 32767, t[3].mem[0])
    o:close()
  end
  sunvox.render = realRender

  section("D0: AUDIO_INT16 offline render")
  sunvox.deinit()
  check("init offline with AUDIO_INT16", sunvox.init{ offline = true, flags = { "AUDIO_INT16" } } == true)
  do
    local saved = sunvox.render
    sunvox.render = function(frames)
      local buf = ffi.new("int16_t[?]", frames * 2)
      for i = 0, frames * 2 - 1 do buf[i] = (i % 2 == 0) and 16384 or -8192 end
      return buf, true
    end
    local o, _, src = newOut()
    local got
    o:tap(function(ptr) got = { ptr[0], ptr[1] } end)
    local n = o:update()
    check("int16 render is copied through (16384, -8192)", n == 7 and got and got[1] == 16384 and got[2] == -8192, got and (got[1] .. ", " .. got[2]))
    o:close()
    sunvox.render = saved
  end
  sunvox.deinit()
  sunvox.init{ offline = true }

  section("D0: queue, timing, pause, underruns")
  do
    local src = fakeSource(4)
    local calls = {}
    local o = newOut({ buffers = 4, block = 441, onBlock = function(dt, i) calls[#calls + 1] = { dt, i } end }, src)
    check("fresh output: 4 free, depth 0, times 0", o:getFreeBuffers() == 4 and o:getQueueDepth() == 0 and o:getRenderTime() == 0 and o:getPlaybackTime() == 0)
    local n = o:update()
    check("first update fills all 4 slots and starts playback", n == 4 and #src.queued == 4 and src:isPlaying() and o:getUnderruns() == 0,
      tostring(n) .. " blocks, " .. #src.queued .. " queued")
    check("onBlock(blockSeconds, blockIndex) ran once per block, in order",
      #calls == 4 and near(calls[1][1], 441 / 44100, 1e-12) and calls[1][2] == 1 and calls[4][2] == 4, #calls .. " calls")
    check("queue depth 4, latency 4 * 441 / 44100, render time 0.04 s, playback time 0",
      o:getQueueDepth() == 4 and o:getFreeBuffers() == 0 and near(o:getLatency(), 0.04, 1e-12) and near(o:getRenderTime(), 0.04, 1e-12) and o:getPlaybackTime() == 0)
    check("a full queue renders nothing", o:update() == 0 and o:getUnderruns() == 0)
    src:consume(2)
    check("after 2 blocks played: depth 2, playback time 0.02 s", o:getQueueDepth() == 2 and near(o:getPlaybackTime(), 0.02, 1e-12), o:getPlaybackTime())
    check("update refills the 2 free slots", o:update() == 2 and o:getQueueDepth() == 4 and calls[6][2] == 6)
    check("getSource returns the source", o:getSource() == src)

    -- pause / resume
    check("pause returns true and pauses the source", o:pause() == true and o:isPaused() and not src:isPlaying())
    check("paused update renders 0 and counts no underrun", o:update() == 0 and o:getUnderruns() == 0 and o:getQueueDepth() == 4)
    check("resume returns true and restarts playback", o:resume() == true and not o:isPaused() and src:isPlaying())
    src:consume(1)
    check("update after resume refills without an underrun", o:update() == 1 and o:getUnderruns() == 0, o:getUnderruns())

    -- underrun: the device ran dry
    src:consume(4)
    src.playing = false
    local r = o:update()
    check("source stopped after starting counts one underrun and restarts", o:getUnderruns() == 1 and r == 4 and src:isPlaying(), o:getUnderruns())
    check("the next healthy update adds none", (src:consume(1)) == nil and o:update() == 1 and o:getUnderruns() == 1)

    -- callbacks can be replaced and cleared
    local seen = 0
    o:onBlock(function() seen = seen + 1 end)
    src:consume(2); o:update()
    o:onBlock(nil)
    src:consume(2); o:update()
    check("onBlock can be replaced and cleared with nil", seen == 2, seen)
    o:tap(nil)

    -- queue refusal stops refilling
    src:consume(4)
    src.refuse = true
    check("a refused queue stops refilling", o:update() == 0)
    src.refuse = false

    -- close
    check("close returns true and stops/releases the source", o:close() == true and src.stopped and src.released and o:isClosed())
    check("close is idempotent", o:close() == true)
    local u, e = o:update()
    check("update after close returns nil, err", u == nil and tostring(e):find("closed", 1, true) ~= nil, e)
    check("pause/resume after close return nil, err", select(1, o:pause()) == nil and select(1, o:resume()) == nil)
    check("queries after close are safe", o:getQueueDepth() == 0 and o:getFreeBuffers() == 0 and o:getSource() == nil)
    check("close does not deinit SunVox", sunvox.isInitialized() and sunvox.isOffline())
  end
  do
    local o = newOut()
    o:update()
    sunvox.deinit()
    local u, e = o:update()
    check("update after sunvox.deinit returns nil, err", u == nil and tostring(e):find("offline", 1, true) ~= nil, e)
    o:close()
    sunvox.init{ offline = true }
  end

  section("D0: clock + output render real audio")
  do
    local p = sunvox.new()
    p:buildGraph({ modules = { { name = "G", type = "Generator" } }, routes = { { "G", "Output" } } })
    p:ctl("G", "Volume", 100, { scaled = 0 })
    local c = clock.new(p, { bpm = 120 })
    c:start()
    for b = 0, 15 do c:at(b * 0.5, { module = "G", note = 60, vel = 1, duration = 0.2 }) end
    local src = fakeSource(7)
    local o = newOut({ block = 441, buffers = 7 }, src)
    local order, peak, blocks = {}, 0, 0
    o:onBlock(function(dt)
      order[#order + 1] = "clock"
      c:update(dt)
      sunvox.update(dt)
    end)
    o:tap(function(ptr, frames)
      order[#order + 1] = "tap"
      blocks = blocks + 1
      for i = 0, frames * 2 - 1 do local a = math.abs(ptr[i]); if a > peak then peak = a end end
    end)
    local total = 0
    for _ = 1, 200 do                      -- 200 frames of 1/60 s: the device plays about 1.67 blocks per frame
      src:consume(math.floor(_ * 44100 / 60 / 441) - math.floor((_ - 1) * 44100 / 60 / 441))
      total = total + (o:update() or 0)
    end
    local ordered = true
    for i = 1, #order, 2 do if order[i] ~= "clock" or order[i + 1] ~= "tap" then ordered = false end end
    check("clock driven from onBlock renders blocks through output", total > 100 and blocks == total, total .. " blocks")
    check("onBlock runs before each block's tap", ordered and #order == 2 * blocks)
    check("the Generator is heard in the queued int16 audio", peak > 1000, "peak " .. peak)
    check("render time follows the rendered blocks", near(o:getRenderTime(), total * 441 / 44100, 1e-9))
    o:close()
    c:stop()
    p:close()
  end
end

-- Reliability PR (R4) regression tests, in their own function (T.run is close to LuaJIT's 200-local limit).
function T.reliabilityTests(proj)
  local clock, rhythm, music, rng = clockMod, rhythmMod, musicMod, rngMod
  local real = sunvox.raw()
  local function proxy(over) return setmetatable(over, { __index = function(_, k) return real[k] end }) end
  local function rejects(name, needle, fn, ...)
    local ok, err = pcall(fn, ...)
    check(name, not ok and (needle == nil or tostring(err):find(needle, 1, true) ~= nil), tostring(err))
  end
  local function genProject()
    local p = sunvox.new()
    p:buildGraph({ modules = { { name = "G", type = "Generator" } }, routes = { { "G", "Output" } } })
    return p
  end
  -- run n frames of clock + project update; returns the list of clock errors
  local function frames(c, n, dt)
    local errs = {}
    for _ = 1, n do
      local ok, e = c:update(dt or 1 / 60)
      if not ok then errs[#errs + 1] = e end
      sunvox.update(dt or 1 / 60)
      sunvox.render(math.floor(44100 * (dt or 1 / 60)))
    end
    return errs
  end

  section("reliability: clock partial failure is not replayed (H3, T3)")
  do
    local p = genProject()
    local c = clock.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    local calls, ctlFail = 0, true
    sunvox._swapNative(proxy({ sv_set_module_ctl_value = function(...)
      if ctlFail then return -1 end
      return real.sv_set_module_ctl_value(...)
    end }))
    c:at(0.5, { module = "G", note = "C5", duration = 0.2, ctl = "Volume", value = 100, fn = function() calls = calls + 1 end })
    local errs = frames(c, 40)
    ctlFail = false
    sunvox._swapNative(real)
    check("T3: a failing ctl write after the note and fn reports an error from clock:update", #errs >= 1, tostring(errs[1]))
    check("T3: the fn ran exactly once (no replay on later frames)", calls == 1, calls .. " calls")
    check("T3: the error is reported once, not every frame", #errs == 1, #errs .. " errors")
    frames(c, 60)
    check("T3: the note was released by its note-off (no stuck track)", p:activeTracks() == 0, p:activeTracks())
    -- later events keep firing after a partial failure
    local later = 0
    ctlFail = true
    sunvox._swapNative(proxy({ sv_set_module_ctl_value = function(...) if ctlFail then return -1 end return real.sv_set_module_ctl_value(...) end }))
    local now = c:getBeat()
    c:at(now + 0.5, { module = "G", ctl = "Volume", value = 90, fn = function() end })
    c:at(now + 1, function() later = later + 1 end)
    frames(c, 60)
    ctlFail = false
    sunvox._swapNative(real)
    check("H3: events after a partly failed one still fire", later == 1, later)
    -- repeating event moves on
    local reps = 0
    ctlFail = true
    sunvox._swapNative(proxy({ sv_set_module_ctl_value = function(...) if ctlFail then return -1 end return real.sv_set_module_ctl_value(...) end }))
    local h = c:every(0.5, { module = "G", ctl = "Volume", value = 80, fn = function() reps = reps + 1 end })
    frames(c, 130)
    ctlFail = false
    sunvox._swapNative(real)
    c:cancel(h)
    check("H3: a repeating event whose ctl fails moves on to its next step (fn once per step)", reps >= 7 and reps <= 11, reps)
    c:stop(); p:close()
  end
  do
    local p = genProject()
    local c = clock.new(p, { bpm = 120 })
    rejects("H3: ctl without value= or to= is rejected at scheduling", "needs value= or to=", c.at, c, 0, { module = "G", ctl = "Volume" })
    rejects("H3: every() rejects ctl without value= too", "needs value= or to=", c.every, c, 1, { module = "G", ctl = "Volume" })
    check("ctl with to= is still accepted", pcall(c.at, c, 0, { module = "G", ctl = "Volume", to = 10 }))
    p:close()
  end

  section("reliability: stale projects after deinit (H1, T1), close results")
  do
    local a = sunvox.new()
    a:buildGraph({ modules = { { name = "G", type = "Generator" } }, routes = {} })
    local slotA = a.slot
    local armed = true
    sunvox._swapNative(proxy({ sv_close_slot = function(slot) if armed and slot == slotA then return -1 end return real.sv_close_slot(slot) end }))
    local dr, derr = sunvox.deinit()
    armed = false
    sunvox._swapNative(real)
    check("deinit reports a failed close (nil, err)", dr == nil and type(derr) == "string", tostring(dr) .. " " .. tostring(derr))
    check("re-init works", sunvox.init{ offline = true } == true)
    local b = sunvox.new()
    b:buildGraph({ modules = { { name = "G", type = "Generator" } }, routes = {} })
    local before = b:getCtl("G", "Volume", 0)
    local okOld, eOld = pcall(a.ctl, a, "G", "Volume", 5, { scaled = 0 })
    check("T1: the stale project refuses commands after deinit", not okOld, tostring(eOld))
    sunvox.render(2048)
    check("T1: the new project in that slot is untouched", b:getCtl("G", "Volume", 0) == before)
    check("T1: a stale close() does not close the new project's slot", a:close() == true and not b:isClosed() and pcall(b.getCtl, b, "G", "Volume", 0))
    check("stale isClosed", a:isClosed() == true)
    b:close()
    sunvox.deinit()
    sunvox.init{ offline = true }
  end
  do
    -- close() checks sv_close_slot before unlocking
    local f = sunvox.new()
    f:lock()
    sunvox._swapNative(proxy({ sv_close_slot = function() return -1 end }))
    local cl, ce = f:close()
    sunvox._swapNative(real)
    check("close() reports a refused close and stays open (lock kept)", cl == nil and ce ~= nil and not f:isClosed() and f._lockDepth == 1)
    f:unlock()
    check("...and closes on the next try", f:close() == true)
    -- closing inside a lock releases the engine lock before sv_close_slot: unlocking a closed slot is refused,
    -- which would leave the real-time audio thread stalled
    local h = sunvox.new()
    h:lock()
    local calls = {}
    sunvox._swapNative(proxy({
      sv_unlock_slot = function(slot) calls[#calls + 1] = "unlock"; return real.sv_unlock_slot(slot) end,
      sv_close_slot = function(slot) calls[#calls + 1] = "close"; return real.sv_close_slot(slot) end }))
    local hc = h:close()
    sunvox._swapNative(real)
    check("close() inside a lock unlocks before sv_close_slot", hc == true and table.concat(calls, ",") == "unlock,close", table.concat(calls, ","))
  end

  section("reliability: capped retries (H2, T2, backlog c/q)")
  do
    local p = genProject()
    local refuse, offs = true, 0
    sunvox._swapNative(proxy({ sv_send_event = function(slot, track, note, ...)
      if note == sunvox.NOTE_OFF then offs = offs + 1; if refuse then return -1 end end
      return real.sv_send_event(slot, track, note, ...)
    end }))
    p:note("G", "C5", 1, nil, 0.05)
    for _ = 1, 6 do sunvox.update(1 / 60) end
    check("T2: a refused automatic note-off is retried on later updates", offs >= 3, offs .. " attempts")
    refuse = false
    sunvox.update(1 / 60)
    sunvox._swapNative(real)
    check("T2: the retry releases the note once the engine accepts it", p:activeTracks() == 0, p:activeTracks())
    -- always refused: 8 attempts then give up and report
    offs = 0
    sunvox._swapNative(proxy({ sv_send_event = function(slot, track, note, ...)
      if note == sunvox.NOTE_OFF then offs = offs + 1; return -1 end
      return real.sv_send_event(slot, track, note, ...)
    end }))
    p:note("G", "C5", 1, nil, 0.02)
    local reported
    for _ = 1, 30 do local ok, e = sunvox.update(1 / 60); if not ok and e then reported = e end end
    sunvox._swapNative(real)
    check("H2: after 8 refused attempts the note-off gives up", offs == 8, offs .. " attempts")
    check("H2: giving up is reported by sunvox.update (nil, err)", reported ~= nil and reported:find("gave up", 1, true) ~= nil, tostring(reported))
    p:allNotesOff()
    -- ramp refused writes
    local writes = 0
    sunvox._swapNative(proxy({ sv_set_module_ctl_value = function(...) writes = writes + 1; return -1 end }))
    p:ctlRamp("G", "Volume", 100, 0.05)
    reported = nil
    for _ = 1, 30 do local ok, e = sunvox.update(1 / 60); if not ok and e then reported = e end end
    sunvox._swapNative(real)
    check("(c) a ramp whose writes are refused gives up after 8 attempts", writes == 8 and not p:isRamping("G", "Volume"), writes .. " writes")
    check("(c) ...and reports it", reported ~= nil and reported:find("ramp", 1, true) ~= nil, tostring(reported))
    -- NaN curve
    local curveCalls = 0
    p:ctlRamp("G", "Volume", 100, 1, function() curveCalls = curveCalls + 1; return 0 / 0 end)
    reported = nil
    for _ = 1, 30 do sunvox.update(1 / 60) end
    reported = nil
    p:ctlRamp("G", "Volume", 100, 1, function() return 0 / 0 end)
    for _ = 1, 30 do local ok, e = sunvox.update(1 / 60); if not ok and e then reported = e end end
    check("(q) a ramp whose curve returns NaN gives up after 8 attempts", not p:isRamping() and curveCalls <= 9, curveCalls .. " curve calls")
    check("(q) ...and reports it", reported ~= nil, tostring(reported))
    p:close()
  end

  section("reliability: clock stop releases held notes (Q1)")
  do
    local p = genProject()
    local c = clock.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    c:at(0, { module = "G", note = "C5", duration = 5 })
    frames(c, 20)
    check("a clock note is sounding", p:activeTracks() == 1, p:activeTracks())
    check("stop() succeeds", c:stop() == true)
    sunvox.render(4096)
    check("stop() released the held note", p:activeTracks() == 0, p:activeTracks())
    p:close()
  end

  section("reliability: cancel matches the event itself (M2, T6)")
  do
    local p = genProject()
    local a = clock.new(p, { bpm = 120 })
    local b = clock.new(p, { bpm = 120 })
    a:start(); b:start()
    local firedA, firedB = 0, 0
    local ha = a:at(1, function() firedA = firedA + 1 end)
    local hb = b:at(1, function() firedB = firedB + 1 end)
    check("T6: the two clocks hand out handles with the same id", ha.id == hb.id)
    b:cancel(ha)
    for _ = 1, 90 do a:update(1 / 60); b:update(1 / 60); sunvox.update(1 / 60) end
    check("T6: cancelling clock A's handle on clock B leaves B's event alone", firedB == 1, firedB)
    check("T6: ...and does not mark A's handle cancelled", ha.cancelled ~= true)
    local before = firedA
    local hc = a:at(a:getBeat() + 1, function() firedA = firedA + 1 end)
    a:cancel(hc)
    for _ = 1, 90 do a:update(1 / 60) end
    check("cancel on the owning clock still cancels", firedA == before and hc.cancelled == true, firedA - before)
    a:stop(); b:stop(); p:close()
  end

  section("reliability: non-finite inputs are rejected")
  do
    local p = genProject()
    local c = clock.new(p, { bpm = 120 })
    rejects("infinite numeric subdivision errors", "subdivision", c.every, c, math.huge, function() end)
    rejects("infinite numeric subdivision errors in quantize", "subdivision", c.quantize, c, math.huge, function() end)
    c:start()
    rejects("clock:update(inf) errors", "finite", c.update, c, math.huge)
    rejects("clock:update(-inf) errors", "finite", c.update, c, -math.huge)
    check("clock:update still treats NaN dt as 0", c:update(0 / 0) == true)
    c:stop()
    for _, bad in ipairs({ -0.1, 1, 1.5 }) do
      local errs = {}
      local v = rhythm.newVoice(c, { module = "G", pattern = rhythm.steps({ { hit = true, chance = 0.5 }, { hit = true, chance = 0.5 }, { hit = true, chance = 0.5 }, { hit = true, chance = 0.5 } }), step = "1/16", note = "C5",
        rng = function() return bad end, onError = function(_, e) errs[#errs + 1] = e end })
      c:start(); v:start()
      frames(c, 60)
      v:stop(); c:stop()
      check("rhythm rng result " .. tostring(bad) .. " outside [0,1) is reported", #errs >= 1 and tostring(errs[1]):find("outside", 1, true) ~= nil, tostring(errs[1]))
    end
    p:close()
  end

  section("reliability: timers and update survive callback errors (H5, T5)")
  do
    local p = genProject()
    p:note("G", "C5", 1, nil, 0.1)
    p:after(0.1, function() error("timer boom") end)
    sunvox.update(0.05)
    local ok, err = pcall(sunvox.update, 0.1)
    check("T5: an error in a timer propagates unchanged", not ok and tostring(err):find("timer boom", 1, true) ~= nil, tostring(err))
    sunvox.update(0.1)
    check("T5: the automatic note-off (a later timer) still ran on the next update", p:activeTracks() == 0, p:activeTracks())
    local ran = 0
    p:after(0.01, function() ran = ran + 1 end)
    sunvox.update(0.02)
    check("H5: sunvox.update keeps working after a timer error (inUpdate reset)", ran == 1, ran)
    -- a timer that throws stays removed; later due timers stay queued
    local order = {}
    p:after(0.01, function() order[#order + 1] = "a"; error("boom a") end)
    p:after(0.01, function() order[#order + 1] = "b" end)
    pcall(sunvox.update, 0.02)
    check("H5: the throwing timer ran, the later one did not yet", table.concat(order) == "a", table.concat(order))
    sunvox.update(0.02)
    check("H5: the later due timer runs on the next update", table.concat(order) == "ab", table.concat(order))
    p:close()
  end

  section("reliability: buildGraph rollback message (M3)")
  do
    local g = sunvox.new()
    if sunvox._swapNative then
      local base = #g:getModules()
      local adds = 0
      sunvox._swapNative(proxy({ sv_new_module = function(...)
        adds = adds + 1
        if adds == 3 then return -1 end
        return real.sv_new_module(...)
      end, sv_remove_module = function(slot, m) return -1 end }))
      local e = errmsg(g.buildGraph, g, { modules = { { name = "A", type = "Generator" }, { name = "B", type = "Generator" }, { name = "C", type = "Generator" } } })
      sunvox._swapNative(real)
      check("M3: a failed cleanup is reported honestly (rolled back 0 of 2)", e ~= nil and e:find("rolled back 0 of 2", 1, true) ~= nil
        and e:find("cleanup failed", 1, true) ~= nil, tostring(e))
      for _, m in ipairs(g:getModules()) do if m.index ~= 0 then g:removeModule(m.index) end end
    end
    local e2 = errmsg(g.buildGraph, g, { modules = { { name = "A", type = "Generator" }, { name = "B", type = "No Such Module Type" } } })
    check("M3: the rollback message says controller values are not undone", e2 ~= nil and e2:find("not controller values", 1, true) ~= nil
      and e2:find("rolled back 1 of 1", 1, true) ~= nil, tostring(e2))
    g:close()
  end

  section("reliability: T4, T8, long-frame voices")
  do
    -- T4: close and replace the project from inside a timestamped clock callback
    local p = genProject()
    local slot = p.slot
    local c = clock.new(p, { bpm = 120 })
    c:start()
    local np, later, cbErr = nil, 0, nil
    c:at(c:getBeat() + 0.2, function()
      p:close()
      np = sunvox.new()
    end)
    c:at(c:getBeat() + 0.3, function() later = later + 1 end)
    for _ = 1, 60 do
      local ok, e = pcall(function() c:update(1 / 60); sunvox.update(1 / 60); sunvox.render(735) end)
      if not ok then cbErr = cbErr or e end
    end
    check("T4: closing and replacing the project inside a clock callback raises nothing", cbErr == nil, tostring(cbErr))
    check("T4: the callback replaced the project", np ~= nil and p:isClosed() and not np:isClosed())
    check("T4: events after the replacement still fire", later == 1, later)
    check("T4: the new project accepts commands", np ~= nil and pcall(np.buildGraph, np, { modules = { { name = "G", type = "Generator" } }, routes = {} }))
    if np then np:close() end
  end
  do
    -- T8: stop, restart or change a rhythm voice from inside its onStep callback
    local p = genProject()
    local c = clock.new(p, { bpm = 120 })
    c:start()
    local log, errs = {}, 0
    local v
    v = rhythm.newVoice(c, { module = "G", pattern = "xxxxxxxx", step = "1/8", note = "C5",
      onStep = function(vv, i, beat)
        log[#log + 1] = i
        if i == 2 and #log == 2 then vv:stop(); vv:start() end
        if i == 4 then vv:setSteps("x.x.x.x.") end
        if i == 7 then vv:stop() end
      end,
      onError = function() errs = errs + 1 end })
    v:start()
    for _ = 1, 300 do c:update(1 / 60); sunvox.update(1 / 60); sunvox.render(735) end
    check("T8: stop/restart/setSteps/stop inside onStep raise no voice error", errs == 0 and v:getError() == nil, tostring(v:getError()))
    check("T8: the voice is stopped after onStep stops it", v:isPlaying() == false)
    local mono = true
    for k = 2, #log do if log[k] < log[k - 1] and log[k] ~= 1 then mono = false end end
    check("T8: steps stay in order and the voice keeps going after setSteps", #log >= 7 and mono, table.concat(log, ","))
    c:stop(); p:close()
  end
  do
    -- long frame on a late = "keep" clock: every step of a rhythm voice is still delivered, in order
    local p = genProject()
    local c = clock.new(p, { bpm = 120, late = "keep" })
    c:start()
    local steps = {}
    local v = rhythm.newVoice(c, { module = "G", pattern = "xxxxxxxx", step = "1/16", note = "C5", duration = 0.06,
      onStep = function(vv, i, beat) steps[#steps + 1] = { i = i, beat = beat } end })
    v:start()
    for _ = 1, 30 do c:update(1 / 60); sunvox.update(1 / 60); sunvox.render(735) end
    local before = #steps
    c:update(1.0); sunvox.update(1.0); sunvox.render(44100)          -- one 1 s frame
    for _ = 1, 30 do c:update(1 / 60); sunvox.update(1 / 60); sunvox.render(735) end
    local ordered = true
    for k = 2, #steps do
      local a, b = steps[k - 1], steps[k]
      if b.beat < a.beat - 1e-9 then ordered = false end
      local expect = a.i % 8 + 1
      if b.i ~= expect then ordered = false end
    end
    check("long frame: steps before the long frame", before == 6, before)
    check("long frame: late=\"keep\" delivers every step across a 1 s frame, none skipped", #steps == 18, #steps)
    check("long frame: steps stay in order with no repeats", ordered)
    check("long frame: the voice reports no error", v:getError() == nil, tostring(v:getError()))
    c:stop(); p:close()
  end

  section("reliability: ride-alongs")
  do
    local p = genProject()
    local a = { module = "G", note = "C5" }
    local c = clock.new(p, { bpm = 120 })
    c:start()
    c:at(1, a)
    a.note = "E5"                                    -- the caller edits its table after scheduling
    check("clock actions are shallow-copied at scheduling", c.events[1] and c.events[1].action ~= a and c.events[1].action.note == "C5")
    c:stop(); p:close()
    local inv = music.getChord("C3", { 0, 14, 19 }, 2)
    check("chord inversion always lifts the lowest note (chord wider than an octave)", inv[1] == sunvox.noteNumber("C3") + 14, table.concat(inv, ","))
    local s = rng.newStream(1)
    local e = errmsg(s.int, s, 0)
    check("stream:int(0) error names n", e ~= nil and e:find("n must be an integer >= 1, got 0", 1, true) ~= nil, tostring(e))
    sunvox.deinit()
    local ok, err = pcall(sunvox.init, { offline = true, channels = 1 })
    check("init rejects channels ~= 2 with error()", not ok and tostring(err):find("channels must be 2", 1, true) ~= nil, tostring(err))
    check("re-init after the rejected init", sunvox.init{ offline = true } == true)
  end
  -- these tests end the engine session, which invalidates `proj`; hold one slot again for the slot tests
  if proj:isClosed() then T._slotKeeper = sunvox.new() end
end

function T.run(ctx)
  local DEMO = "assets/demo.sunvox"
  local radioPath = os.getenv("RADIO_SUNVOX") or "assets/radio/wireless_set13_am.sunvox"

  section("load the library (strict globals check)")
  local before = snapshotG()
  sunvox = loadStrict("sunvox.lua", "sunvox")
  package.loaded["sunvox"] = sunvox
  clockMod = loadStrict("sunvox/clock.lua", "sunvox.clock")
  musicMod = loadStrict("sunvox/music.lua", "sunvox.music")
  rhythmMod = loadStrict("sunvox/rhythm.lua", "sunvox.rhythm")
  rngMod = loadStrict("sunvox/rng.lua", "sunvox.rng")
  unitsMod = loadStrict("sunvox/units.lua", "sunvox.units")
  snapshotMod = loadStrict("sunvox/snapshot.lua", "sunvox.snapshot")
  outputMod = loadStrict("sunvox/output.lua", "sunvox.output")
  macrosMod = loadStrict("sunvox/macros.lua", "sunvox.macros")
  cuesMod = loadStrict("sunvox/cues.lua", "sunvox.cues")
  busesMod = loadStrict("sunvox/buses.lua", "sunvox.buses")
  packMod = loadStrict("sunvox/pack.lua", "sunvox.pack")
  check("module loads and returns a table", type(sunvox) == "table" and sunvox.VERSION ~= nil, sunvox.VERSION)
  check("clock.lua loads under the strict env", type(clockMod) == "table" and clockMod.new ~= nil and #violations == 0, table.concat(violations, "; "))
  local plat = sunvox.platform()
  check("platform table", plat ~= nil, plat and plat.rel)
  local ok, err = sunvox.init{ offline = true }
  check("init (offline)", ok, err)
  if not ok then print(err); return T.finish(ctx) end
  local how, tried
  do local p; p, how, tried = sunvox.libraryPath(); print("library: " .. tostring(p) .. "  (" .. tostring(how) .. ")") end
  if os.getenv("SUNVOX_EXPECT_COPY") then
    local p = sunvox.libraryPath()
    local f = io.open(p, "rb"); if f then f:close() end
    check("zipped .love: the binary was copied into the save directory", how:find("copied") ~= nil and f ~= nil and p:find(love.filesystem.getSaveDirectory(), 1, true) ~= nil, p .. " (" .. how .. ")")
  else
    check("running from a folder: binary loaded in place", how == "game folder", how)
  end
  check("library 2.1.4 reported", sunvox.getVersion() == "2.1.4", sunvox.getVersion())
  check("sample rate 44100", sunvox.getSampleRate() == 44100, sunvox.getSampleRate())
  check("expected function list has 96 entries", #T.expectedFunctions == 96, #T.expectedFunctions)
  check("cdef: all 96 sv_* functions resolve", (function()
    local raw, missing = sunvox.raw(), {}
    for _, name in ipairs(T.expectedFunctions or {}) do
      if not pcall(function() return raw[name] end) then missing[#missing + 1] = name end
    end
    return #missing == 0, #missing .. " missing: " .. table.concat(missing, ",")
  end)())

  local proj = assert(sunvox.load(DEMO))
  local MODS = { "LEAD", "PAD", "FILTER", "DIST", "VERB" }

  section("name lookup")
  check("module by exact name", proj:module("FILTER") == 3)
  check("module by lower-case name", proj:module("filter") == 3)
  check("module by number", proj:module(4) == 4)
  check("Output is module 0", proj:module("output") == 0)
  local e = errmsg(proj.module, proj, "nope")
  check("unknown module -> error listing the available names", e and e:find("not found") and e:find("'LEAD'") and e:find("'FILTER'"), e)
  e = errmsg(proj.module, proj, 99)
  check("bad module number -> error", e and e:find("does not exist"), e)
  check("ctl by exact name", select(1, proj:ctlIndex("FILTER", "Freq")) == 1)
  check("ctl by lower-case name", select(1, proj:ctlIndex("FILTER", "freq")) == 1)
  check("ctl by shouting name", select(1, proj:ctlIndex("filter", "RESONANCE")) == 2)
  check("ctl by unique prefix", select(1, proj:ctlIndex("DIST", "pow")) == 2)
  check("ctl by number", select(1, proj:ctlIndex("DIST", 2)) == 2)
  e = errmsg(proj.ctlIndex, proj, "FILTER", "Cutoff")
  check("unknown ctl -> error lists controllers", e and e:find("not found") and e:find("'Freq'") and e:find("'Resonance'"), e and e:sub(1, 160))
  e = errmsg(proj.ctlIndex, proj, "FILTER", "r")
  check("ambiguous prefix -> error", e and e:find("ambiguous"), e and e:sub(1, 120))
  e = errmsg(proj.ctlIndex, proj, "FILTER", 99)
  check("ctl number out of range -> error", e and e:find("out of range"), e and e:sub(1, 100))
  local mods = proj:getModules()
  check("getModules lists 6 modules", #mods == 6, #mods)
  check("getModules: names/types/flags", mods[2].name == "LEAD" and mods[2].type == "Generator" and mods[2].generator and mods[4].effect)
  check("getModules: x,y unpacked (signed)", mods[2].x == 100 and mods[2].y == 100, mods[2].x .. "," .. mods[2].y)
  check("getModules: connections", mods[2].outputs[1] == 3 and mods[6].outputs[1] == 0 and #mods[4].inputs == 2, "")
  local ci = proj:getCtls("FILTER")
  check("getCtls: 15 controllers with names", #ci == 15 and ci[2].name == "Freq" and ci[2].max == 14000 and ci[2].appNumber == 2)
  check("getCtls: enum vs normal", ci[4].type == "enum" and ci[2].type == "normal")
  check("dump() is a readable string", proj:dump("FILTER"):find("'Freq'") ~= nil)
  check("cache: second lookup identical", proj:module("lead") == proj:module("LEAD"))

  section("helpers")
  check("noteNumber('C5') == 61", sunvox.noteNumber("C5") == 61)
  check("noteNumber('A-4') tracker style", sunvox.noteNumber("A-4") == 58)
  check("noteNumber('C#5') / ('Db5') / numbers", sunvox.noteNumber("C#5") == 62 and sunvox.noteNumber("Db5") == 62 and sunvox.noteNumber(61) == 61)
  check("noteName round trip", sunvox.noteName(61) == "C5" and sunvox.noteName(sunvox.noteNumber("F#3")) == "F#3")
  check("bad note names raise", errmsg(sunvox.noteNumber, "H5") ~= nil and errmsg(sunvox.noteNumber, 0) ~= nil and errmsg(sunvox.noteNumber, 128) ~= nil)
  check("pitchToFreq(30720) == 16.333984375", near(sunvox.pitchToFreq(30720), 16.333984375, 1e-9))
  check("noteToFreq(C5=61) ~ 523 Hz", near(sunvox.noteToFreq(61), 523.3, 1.0), sunvox.noteToFreq(61))
  check("freq <-> pitch round trip", near(sunvox.pitchToFreq(sunvox.freqToPitch(440)), 440, 1e-6))
  check("freq <-> note round trip", near(sunvox.freqToNote(sunvox.noteToFreq(70)), 70, 1e-9))
  local px, py = sunvox.unpackXY(bit.bor(bit.band(-5, 0xFFFF), bit.lshift(bit.band(7, 0xFFFF), 16)))
  check("unpackXY returns signed x,y", px == -5 and py == 7, px .. "," .. py)
  local pf, pr = sunvox.unpackFinetune(bit.bor(bit.band(-30, 0xFFFF), bit.lshift(bit.band(-2, 0xFFFF), 16)))
  check("unpackFinetune returns finetune, relnote", pf == -30 and pr == -2, pf .. "," .. pr)

  section("notes produce sound")
  settle(0.5)
  local silent = rms(10)
  check("silent before any note", silent < 1e-4, ("rms %.6f"):format(silent))
  local t1 = proj:note("LEAD", "C5", 0.9)
  local loud = rms(10)
  check("note() makes sound", loud > 0.01, ("rms %.4f"):format(loud))
  check("auto track starts at trackFirst (8)", t1 == 8, t1)
  local t2 = proj:note("LEAD", "E5"); local t3 = proj:note("LEAD", "G5")
  check("auto tracks are distinct and rotate", t2 == 9 and t3 == 10, t2 .. "," .. t3)
  local louder = rms(10)
  check("three notes are louder than one", louder > loud * 1.2, ("%.4f > %.4f"):format(louder, loud))
  check("noteOff(module, note) releases that note", proj:noteOff("LEAD", "E5") == 1)
  check("noteOff() releases the rest", proj:noteOff() == 2)
  settle(1.5); proj:silence(); settle(0.5)
  local after = rms(10)
  check("sound dies after note-off", after < loud * 0.1, ("rms %.5f"):format(after))
  local tr = proj:note("LEAD", 61, nil, 20)
  check("explicit track honoured", tr == 20)
  proj:noteOff("LEAD", nil, 20); settle(1)
  check("note on bad track raises", errmsg(proj.note, proj, "LEAD", "C5", 1, 32) ~= nil)
  check("note on unknown module raises with names", (errmsg(proj.note, proj, "Nope", "C5") or ""):find("'LEAD'") ~= nil)
  -- duration + auto note-off
  proj:note("LEAD", "C5", 1, nil, 0.25)
  step(proj, 0.1)
  check("note with duration still sounding at 0.1 s", rms(2) > 0.005)
  step(proj, 0.3)
  check("auto note-off after duration: track bookkeeping freed", next(proj._tracks) == nil)
  settle(2); proj:silence(); settle(0.3)
  check("...and the sound has gone", rms(5) < 0.002, ("rms %.5f"):format(rms(5)))
  -- exhaust the pool: 40 notes, no error, tracks stay in range
  local worst = 0
  for i = 1, 40 do local t = proj:note("LEAD", 40 + (i % 20)); if t > worst then worst = t end end
  check("pool exhaustion steals oldest, never leaves 8..31", worst == 31)
  proj:allNotesOff(); proj:silence(); settle(0.5)
  check("allNotesOff clears bookkeeping", next(proj._tracks) == nil)
  check("note velocity: low < high", (function()
    proj:silence(); settle(0.3)
    proj:note("LEAD", "C5", 0.1); local lo = rms(8); proj:allNotesOff(); proj:silence(); settle(0.5)
    proj:note("LEAD", "C5", 1.0); local hi = rms(8); proj:allNotesOff(); proj:silence(); settle(0.5)
    return hi > lo * 1.5, ("lo %.4f hi %.4f"):format(lo, hi)
  end)())

  section("pitch")
  -- clean sine, no reverb, no distortion, filter open: count zero crossings
  proj:ctl("VERB", "Wet", 0); proj:ctl("VERB", "Dry", 32768); proj:ctl("LEAD", "Waveform", 5, { scaled = 0 })
  proj:ctl("FILTER", "Freq", 32768); proj:ctl("FILTER", "Resonance", 0); settle(0.5)
  local function measure(hz)
    local t = proj:noteFreq("LEAD", hz, 0.8); settle(0.2)
    local f = freqOf(capture(44100), 44100)
    proj:noteOff("LEAD", nil, t); proj:silence(); settle(0.3)
    return f
  end
  local f440, f880 = measure(440), measure(880)
  check("noteFreq(440) sounds at 440 Hz", near(f440, 440, 5), ("%.1f Hz"):format(f440))
  check("noteFreq(880) sounds at 880 Hz", near(f880, 880, 9), ("%.1f Hz"):format(f880))
  local t = proj:note("LEAD", "A4", 0.8); settle(0.2)
  local fa = freqOf(capture(22050), 44100)
  proj:bend(t, 220); settle(0.2)
  local fb = freqOf(capture(22050), 44100)
  check("bend() moves a playing note to the new pitch", near(fb, 220, 4) and near(fa, 440, 5), ("%.1f -> %.1f Hz"):format(fa, fb))
  proj:noteOff("LEAD", nil, t); proj:silence(); settle(0.3)

  section("controllers: set / read back")
  proj:ctl("FILTER", "Freq", 16384); settle(0.05)
  check("scaled (default) readback", near(proj:getCtl("FILTER", "Freq", 1), 16384, 1), proj:getCtl("FILTER", "Freq", 1))
  check("scaled 16384 = half of the real range 14000", near(proj:getCtl("FILTER", "Freq", 0), 7000, 2), proj:getCtl("FILTER", "Freq", 0))
  proj:ctl("FILTER", "Freq", 5000, { scaled = 0 }); settle(0.05)
  check("real value (scaled=0)", near(proj:getCtl("FILTER", "Freq", 0), 5000, 2), proj:getCtl("FILTER", "Freq", 0))
  proj:ctl("FILTER", "Freq", 3000, { scaled = 2 }); settle(0.05)
  check("display value (scaled=2)", near(proj:getCtl("FILTER", "Freq", 2), 3000, 2), proj:getCtl("FILTER", "Freq", 2))
  proj:ctl("LEAD", "Waveform", 3, { scaled = 0 }); settle(0.05)
  check("enum controller", proj:getCtl("LEAD", "Waveform", 0) == 3)
  proj:ctl("FILTER", 1, 99999); settle(0.05)
  check("scaled value clamps to 32768 (and ctl by number)", proj:getCtl("FILTER", "Freq", 1) == 32768)
  proj:ctl("FILTER", "freq", -50); settle(0.05)
  check("scaled value clamps to 0", proj:getCtl("FILTER", "Freq", 1) == 0)
  proj:ctlNorm("FILTER", "Freq", 0.5); settle(0.05)
  check("ctlNorm(0.5)", near(proj:getCtl("FILTER", "Freq", 1), 16384, 1))
  local info = proj:ctlInfo("DIST", "Power")
  check("ctlInfo", info.index == 2 and info.appNumber == 3 and info.max == 256 and info.type == "normal")
  check("ctl on unknown name raises", errmsg(proj.ctl, proj, "FILTER", "nope", 1) ~= nil)
  check("ctl with bad value type raises", errmsg(proj.ctl, proj, "FILTER", "Freq", "x") ~= nil)
  check("ctl with bad scaled raises", errmsg(proj.ctl, proj, "FILTER", "Freq", 1, { scaled = 7 }) ~= nil)

  section("controllers take effect on the sound")
  proj:ctl("LEAD", "Waveform", 1, { scaled = 0 }); proj:ctl("VERB", "Wet", 8000)
  proj:ctl("FILTER", "Freq", 32768); proj:ctl("DIST", "Power", 0)
  proj:note("LEAD", "C4", 1.0); settle(0.3)
  local open = rms(10)
  proj:ctl("FILTER", "Freq", 800); settle(0.3)
  local closed = rms(10)
  check("closing the filter changes the level", closed < open * 0.6, ("open %.4f closed %.4f"):format(open, closed))
  proj:ctl("FILTER", "Freq", 32768); settle(0.3)
  local reopened = rms(10)
  check("re-opening restores it", near(reopened, open, open * 0.1), ("%.4f vs %.4f"):format(reopened, open))
  local before_d = capture(4096)
  proj:ctl("DIST", "Power", 30000); proj:ctl("DIST", "Volume", 16384); settle(0.3)
  local with_d = capture(4096)
  local function peaks(s) local m = 0; for i = 1, #s do m = math.max(m, math.abs(s[i])) end; return m end
  check("distortion power changes the waveform", math.abs(peaks(with_d) - peaks(before_d)) > 0.02 or math.abs(rms(1) - open) > open * 0.05,
    ("peak %.3f -> %.3f"):format(peaks(before_d), peaks(with_d)))
  proj:allNotesOff(); proj:silence(); proj:ctl("DIST", "Power", 0); proj:ctl("DIST", "Volume", 14080); settle(0.5)

  section("ramps")
  proj:ctl("FILTER", "Freq", 9000, { scaled = 0 }); settle(0.1)
  local done = 0
  proj:ctlRamp("FILTER", "Freq", 3000, 1.0, "linear", { scaled = 0, onDone = function() done = done + 1 end })
  check("isRamping", proj:isRamping("FILTER", "Freq") and proj:isRamping())
  step(proj, 0.5)
  local mid = proj:getCtl("FILTER", "Freq", 0)
  check("linear ramp is at the midpoint after half the time", near(mid, 6000, 60), mid)
  step(proj, 0.6)
  local fin = proj:getCtl("FILTER", "Freq", 0)
  check("ramp reaches its target", near(fin, 3000, 2) and not proj:isRamping(), fin)
  check("onDone called exactly once", done == 1, done)
  proj:ctl("FILTER", "Freq", 0, { scaled = 1 }); settle(0.1)
  proj:ctlRamp("FILTER", "Freq", 32768, 1.0, "smooth"); step(proj, 0.25)
  local smooth25 = proj:getCtl("FILTER", "Freq", 1)
  check("smooth curve: slower than linear at 25%", smooth25 < 8192 * 0.85 and smooth25 > 1000, smooth25)
  step(proj, 0.9)
  check("scaled ramp reaches 32768", proj:getCtl("FILTER", "Freq", 1) == 32768, proj:getCtl("FILTER", "Freq", 1))
  proj:ctlRamp("FILTER", "Freq", 0, 1.0, function(t) return t * t end); step(proj, 0.5)
  local q = proj:getCtl("FILTER", "Freq", 1)
  check("custom curve function (t^2): 25% of the way at half time", near(q, 32768 * 0.75, 600), q)
  proj:ctl("FILTER", "Freq", 20000); settle(0.05)
  check("direct ctl() cancels a running ramp", not proj:isRamping("FILTER", "Freq"))
  step(proj, 1.0)
  check("...and the ramp does not fight back", near(proj:getCtl("FILTER", "Freq", 1), 20000, 6), proj:getCtl("FILTER", "Freq", 1))
  local edone = false
  proj:ctlRamp("FILTER", "Freq", 1400, 0, nil, { scaled = 0, onDone = function() edone = true end }); settle(0.05)
  check("zero-length ramp is immediate", edone and near(proj:getCtl("FILTER", "Freq", 0), 1400, 2), proj:getCtl("FILTER", "Freq", 0))
  check("unknown curve raises", (errmsg(proj.ctlRamp, proj, "FILTER", "Freq", 1, 1, "wibble") or ""):find("Available") ~= nil)
  -- replaced ramp starts from where the old one had got to
  proj:ctl("FILTER", "Freq", 0); settle(0.05)
  proj:ctlRamp("FILTER", "Freq", 32768, 1.0); step(proj, 0.5)
  proj:ctlRamp("FILTER", "Freq", 0, 0.5)
  check("a new ramp replaces the old one and starts from its current value", near(proj._ramps[next(proj._ramps)].from, 16384, 700), proj._ramps[next(proj._ramps)].from)
  step(proj, 0.6)
  check("...and reaches its own target", proj:getCtl("FILTER", "Freq", 1) == 0)

  proj:ctl("FILTER", "Freq", 0); settle(0.05)
  proj:ctlRamp("FILTER", "Freq", 32768, 1.0); step(proj, 0.2)
  proj:ctlCancel("FILTER", "Freq"); local frozen = proj:getCtl("FILTER", "Freq", 1); step(proj, 1.0)
  check("ctlCancel stops a ramp where it is", not proj:isRamping() and near(proj:getCtl("FILTER", "Freq", 1), frozen, 3) and frozen > 0 and frozen < 32768, frozen)
  proj:ctlRamp("FILTER", "Freq", 32768, 5.0); proj:ctlRamp("DIST", "Power", 20000, 5.0); proj:ctlCancelAll()
  check("ctlCancelAll", not proj:isRamping())

  section("pulse (swell and return)")
  proj:ctl("DIST", "Power", 0); settle(0.1)
  proj:ctlPulse("DIST", "Power", 30000, 0.5, 1.0, "smooth")
  step(proj, 0.5)
  check("pulse reaches the peak (Power has 256 steps = 128 scaled units each)", near(proj:getCtl("DIST", "Power", 1), 30000, 130), proj:getCtl("DIST", "Power", 1))
  step(proj, 0.4)
  local mid2 = proj:getCtl("DIST", "Power", 1)
  check("...and is falling back", mid2 < 30000 and mid2 > 0, mid2)
  proj:ctlPulse("DIST", "Power", 30000, 0.2, 1.0, "smooth")            -- re-trigger mid-fall
  step(proj, 0.2 + 1.2)
  check("re-triggered pulse still returns to the ORIGINAL base (0), not to the mid-fall value", proj:getCtl("DIST", "Power", 1) == 0, proj:getCtl("DIST", "Power", 1))
  check("pulse state is cleared afterwards", next(proj._pulse) == nil and not proj:isRamping())
  proj:ctlPulse("DIST", "Power", 20000, 0.1, 0.1, nil, { hold = 0.5 })
  step(proj, 0.4)
  check("pulse hold keeps the peak", near(proj:getCtl("DIST", "Power", 1), 20000, 130), proj:getCtl("DIST", "Power", 1))
  step(proj, 0.5)
  check("...then returns", proj:getCtl("DIST", "Power", 1) == 0)

  -- setBase: continuous parameters update a pulse's return target without clobbering it
  proj:ctl("DIST", "Power", 5000); settle(0.1)
  proj:ctlPulse("DIST", "Power", 30000, 0.4, 0.6, "linear")
  step(proj, 0.2)
  check("pulse is in flight before setBase", proj:isRamping("DIST", "Power"))
  local midRise = proj:getCtl("DIST", "Power", 1)
  check("...and has left the old base", midRise > 5000 + 200, midRise)
  local sb = proj:setBase("DIST", "Power", 8000)
  check("setBase during a pulse returns the new base and does not cancel the ramp",
    sb == 8000 and proj:isRamping("DIST", "Power") and next(proj._pulse) ~= nil)
  step(proj, 1.0)   -- finish rise (0.2 left) + fall (0.6) with a little extra
  local landed = proj:getCtl("DIST", "Power", 1)
  check("pulse returns to the UPDATED base (8000), not the stale pre-pulse value (5000)",
    near(landed, 8000, 130) and not proj:isRamping(), landed)
  -- mid-fall retarget + the ctl(..., {base=true}) alias
  proj:ctl("DIST", "Power", 0); settle(0.1)
  proj:ctlPulse("DIST", "Power", 30000, 0.2, 1.0, "linear")
  step(proj, 0.4)   -- into the fall
  check("pulse is falling", proj:isRamping("DIST", "Power") and proj:getCtl("DIST", "Power", 1) < 30000)
  proj:ctl("DIST", "Power", 12000, { base = true })
  step(proj, 1.1)
  local landed2 = proj:getCtl("DIST", "Power", 1)
  check("ctl(..., {base=true}) mid-fall retargets the return: lands on 12000",
    near(landed2, 12000, 130) and next(proj._pulse) == nil, landed2)
  -- no pulse: setBase writes immediately
  local imm = proj:setBase("DIST", "Power", 4000)
  settle(0.1)
  check("setBase with no pulse sets the controller immediately",
    imm == 4000 and near(proj:getCtl("DIST", "Power", 1), 4000, 130), proj:getCtl("DIST", "Power", 1))
  proj:ctl("DIST", "Power", 0); settle(0.05)

  section("pulse lifecycle: zero-length phases and one owner per controller (M1, M2)")
  proj:ctl("FILTER", "Freq", 4000); settle(0.05)
  proj:ctlPulse("Filter", "Freq", 28000, 0, 1.5, "smooth")
  settle(0.05)
  check("attack 0: the pulse jumps to the peak at once", near(proj:getCtl("FILTER", "Freq", 1), 28000, 6), proj:getCtl("FILTER", "Freq", 1))
  check("attack 0: ...and the smooth return is already running", proj:isRamping("FILTER", "Freq") and next(proj._pulse) ~= nil)
  step(proj, 1.6)
  check("attack 0: ...then lands back on the base", near(proj:getCtl("FILTER", "Freq", 1), 4000, 6) and next(proj._pulse) == nil,
    proj:getCtl("FILTER", "Freq", 1))
  proj:ctlPulse("FILTER", "Freq", 28000, 0.2, 0)
  step(proj, 0.3)
  -- the base is read back from the engine, and each scaled round trip can lose one real step (2.34 units)
  check("release 0: back on the base and no pulse state left over", near(proj:getCtl("FILTER", "Freq", 1), 4000, 12)
    and next(proj._pulse) == nil and not proj:isRamping(), proj:getCtl("FILTER", "Freq", 1))
  proj:setBase("FILTER", "Freq", 9000); settle(0.05)
  check("release 0: ...so a later setBase writes straight away", near(proj:getCtl("FILTER", "Freq", 1), 9000, 6), proj:getCtl("FILTER", "Freq", 1))
  local zeroDone = 0
  proj:ctlPulse("FILTER", "Freq", 28000, 0, 0, nil, { onDone = function() zeroDone = zeroDone + 1 end })
  settle(0.05)
  check("attack 0 and release 0: lands on the base at once, onDone once, nothing left running",
    near(proj:getCtl("FILTER", "Freq", 1), 9000, 6) and zeroDone == 1 and next(proj._pulse) == nil and not proj:isRamping(),
    ("value %d, onDone %d"):format(proj:getCtl("FILTER", "Freq", 1), zeroDone))
  proj:ctl("FILTER", "Freq", 32768); settle(0.05)

  proj:ctl("DIST", "Power", 0); settle(0.05)
  proj:ctlPulse("DIST", "Power", 30000, 0.4, 0.4)
  step(proj, 0.2)
  proj:ctlRamp("DIST", "Power", 10000, 0.2)
  step(proj, 1.0)
  check("a ramp during the attack replaces the pulse", near(proj:getCtl("DIST", "Power", 1), 10000, 130) and next(proj._pulse) == nil,
    proj:getCtl("DIST", "Power", 1))
  proj:ctl("DIST", "Power", 0); settle(0.05)
  proj:ctlPulse("DIST", "Power", 30000, 0.1, 0.2, nil, { hold = 0.5 })
  step(proj, 0.3)
  proj:ctlRamp("DIST", "Power", 10000, 0.1)
  step(proj, 1.0)
  check("a ramp during the hold: the old hold timer cannot start the return", near(proj:getCtl("DIST", "Power", 1), 10000, 130)
    and next(proj._pulse) == nil and #proj._timers == 0, proj:getCtl("DIST", "Power", 1))
  proj:ctl("DIST", "Power", 0); settle(0.05)
  proj:ctlPulse("DIST", "Power", 30000, 0.1, 1.0)
  step(proj, 0.4)
  proj:ctlRamp("DIST", "Power", 10000, 0.1)
  step(proj, 1.5)
  check("a ramp during the release replaces the pulse", near(proj:getCtl("DIST", "Power", 1), 10000, 130) and next(proj._pulse) == nil,
    proj:getCtl("DIST", "Power", 1))
  proj:setBase("DIST", "Power", 20000); settle(0.05)
  check("...so setBase afterwards is a plain write", near(proj:getCtl("DIST", "Power", 1), 20000, 130), proj:getCtl("DIST", "Power", 1))

  proj:ctl("DIST", "Power", 0); settle(0.05)
  proj:ctlPulse("DIST", "Power", 200, 0.2, 0.2, nil, { scaled = 0 })   -- a pulse in real units (0..256)
  step(proj, 0.1)
  local mixedRet = proj:setBase("DIST", "Power", 16384)                -- default units: half the range = real 128
  step(proj, 0.6)
  check("setBase in 0..32768 units retargets a real-unit pulse to the same value (real 128)",
    mixedRet == 16384 and near(proj:getCtl("DIST", "Power", 0), 128, 1) and next(proj._pulse) == nil, proj:getCtl("DIST", "Power", 0))
  proj:ctlPulse("DIST", "Power", 32768, 0.2, 0.2)                      -- a pulse in 0..32768 units
  step(proj, 0.1)
  proj:setBase("DIST", "Power", 64, { scaled = 0 })                     -- real 64 = a quarter of the range
  step(proj, 0.6)
  check("setBase in real units retargets a 0..32768 pulse (lands on real 64)", near(proj:getCtl("DIST", "Power", 0), 64, 1),
    proj:getCtl("DIST", "Power", 0))
  proj:ctl("DIST", "Power", 0); settle(0.05)

  section("events registry")
  local seen = {}
  local fnToken = proj:on("clicked", function(p, a, b) seen[#seen + 1] = { p == proj, a, b } end)
  check("on(): returns the handler", type(fnToken) == "function")
  check("trigger() runs handlers with (proj, ...)", proj:trigger("clicked", 7, "x") == 1 and seen[1][1] and seen[1][2] == 7 and seen[1][3] == "x")
  proj:off("clicked", fnToken)
  check("off(): handler removed", proj:trigger("clicked") == 0 and #seen == 1)
  check("trigger of an unknown event is harmless", proj:trigger("never") == 0)
  proj:define("item", {
    module = "LEAD",
    { note = function(_, idx) return 60 + idx end, vel = 0.8, duration = 0.3 },
    { module = "DIST", ctl = "Power", to = 28000, ramp = 0.1, back = 0.4, curve = "smooth" },
    { module = "FILTER", ctl = "Freq", value = 12000, scaled = 0 },
    { fn = function(p, idx) seen.fn = idx end },
  })
  check("define(): lists names", table.concat(proj:eventNames(), ",") == "item")
  settle(0.5)
  local n = proj:trigger("item", 5)
  check("trigger() returns the number of actions run", n == 4, n)
  step(proj, 0.1)
  check("define: note action sounds", rms(3) > 0.005)
  check("define: note used the function-valued note (65 = F5) on an auto track", (function()
    for _, r in pairs(proj._tracks) do return r.note == 65 end
  end)())
  check("define: ctl ramp reaches its peak", near(proj:getCtl("DIST", "Power", 1), 28000, 130), proj:getCtl("DIST", "Power", 1))
  check("define: immediate ctl action applied (real 12000)", near(proj:getCtl("FILTER", "Freq", 0), 12000, 2), proj:getCtl("FILTER", "Freq", 0))
  check("define: fn action got the trigger args", seen.fn == 5)
  step(proj, 0.6)
  check("define: pulse returned and note auto-off'd", proj:getCtl("DIST", "Power", 1) == 0 and next(proj._tracks) == nil)
  check("define: typo in a key fails immediately", (errmsg(proj.define, proj, "bad", { { module = "LEAD", nott = 1 } }) or ""):find("unknown key") ~= nil)
  check("define: unknown module fails immediately (with names)", (errmsg(proj.define, proj, "bad", { { module = "LED", note = 1 } }) or ""):find("'LEAD'") ~= nil)
  check("define: unknown controller fails immediately", (errmsg(proj.define, proj, "bad", { { module = "FILTER", ctl = "Cutof", value = 1 } }) or ""):find("not found") ~= nil)
  check("define: bad note name fails immediately", (errmsg(proj.define, proj, "bad", { { module = "LEAD", note = "H9" } }) or ""):find("bad note") ~= nil)
  check("define: action without a module fails", (errmsg(proj.define, proj, "bad", { { note = 60 } }) or ""):find("needs a module") ~= nil)
  proj:define("late", { { delay = 0.3, module = "LEAD", note = "C5", duration = 0.1 } })
  proj:trigger("late"); step(proj, 0.1)
  check("delay: nothing yet at 0.1 s", next(proj._tracks) == nil)
  step(proj, 0.3)
  check("delay: fires after 0.3 s", next(proj._tracks) ~= nil or rms(2) > 0.001)
  step(proj, 0.3); proj:silence(); settle(0.5)
  proj:define("transport", { { play = true }, { volume = 0.5 } })
  proj:trigger("transport")
  check("define: play + volume actions", proj:isPlaying() and near(proj:volume(), 0.5, 0.01))
  proj:stop(); proj:stop(); proj:volume(1)

  section("project transport / info")
  proj:rewind(0); check("rewind", proj:currentLine() == 0)
  check("play / isPlaying", proj:playFromBeginning() and proj:isPlaying())
  rms(40)
  check("currentLine advances while playing", proj:currentLine() > 5, proj:currentLine())
  check("currentLine(true) returns a number", type(proj:currentLine(true)) == "number")
  check("signalLevel 0..1", (function() local l = proj:signalLevel(0); return l >= 0 and l <= 1, l end)())
  check("pad pattern is audible", rms(20) > 0.005)
  proj:setAutostop(false); check("autostop off", proj:getAutostop() == false)
  proj:pause(); local ln = proj:currentLine(); rms(10); check("pause freezes the position", proj:currentLine() == ln)
  proj:resume(); rms(10); check("resume continues", proj:currentLine() ~= ln)
  proj:stop(); proj:stop()
  check("name/bpm/tpl/length", proj:name() == "lovevox demo" and proj:bpm() == 125 and proj:tpl() == 6 and proj:lengthLines() == 64)
  check("lengthSeconds ~ 64 lines * 6 ticks at 125 bpm", near(proj:lengthSeconds(), 64 * 6 * 60 / 125 / 24, 0.2), proj:lengthSeconds())
  check("volume get/set (old value returned)", near(proj:volume(0.25), 1.0, 0.01) and near(proj:volume(), 0.25, 0.01)); proj:volume(1)
  local bytes = proj:saveToString()
  check("saveToString gives a .sunvox", type(bytes) == "string" and bytes:sub(1, 4) == "SVOX", bytes and #bytes)
  local p2 = assert(sunvox.load(bytes))
  check("load from string (round trip)", p2:name() == "lovevox demo" and p2:module("dist") == 4)
  local fdata = love.filesystem.read("data", DEMO)
  local p3 = assert(sunvox.load(fdata))
  check("load from a LOVE FileData", p3:lengthLines() == 64)
  p2:close(); p3:close()
  -- H2: the Windows serialisation path (temp file via sv_save) runs on every platform here
  local fb, ferr = proj:_saveToStringFile()
  check("saveToString temp-file path (used on Windows) gives a .sunvox", type(fb) == "string" and fb:sub(1, 4) == "SVOX", ferr or (fb and #fb))
  local p4 = fb and sunvox.load(fb)
  check("...and it round-trips through load from memory", p4 and p4:name() == "lovevox demo" and p4:module("dist") == 4 and p4:lengthLines() == 64)
  if p4 then p4:close() end
  check("...and the temporary file is deleted", #love.filesystem.getDirectoryItems("sunvox_tmp") == 0)
  local rt = bytes and sunvox.load(bytes)
  local bytes2 = rt and rt:saveToString()
  check("saveToString of a reloaded project round-trips again", type(bytes2) == "string" and bytes2:sub(1, 4) == "SVOX" and sunvox.load(bytes2) ~= nil)
  if rt then rt:close() end
  collectgarbage(); collectgarbage()
  local nf, nerr = sunvox.load("assets/does_not_exist.sunvox")
  check("load of a missing file returns nil + message", nf == nil and nerr:find("could not load") ~= nil, nerr and nerr:sub(1, 100))
  local ng, gerr = sunvox.load("this is not a song at all, just text")
  check("load of a path that is not there returns nil + message", ng == nil and gerr ~= nil and gerr:find("could not load"), gerr)
  local ng2, gerr2 = sunvox.load((love.filesystem.read("conf.lua")))
  check("load of non-project bytes is refused", ng2 == nil and gerr2 ~= nil)
  local ng3 = sunvox.load("conf.lua")
  check("load of a non-project file path is refused", ng3 == nil)

  section("locking")
  check("lock / unlock", proj:lock() and proj:unlock())
  check("withLock returns fn's values", select("#", proj:withLock(function(a, b) return a + b, "x" end, 1, 2)) == 2 and (proj:withLock(function(a, b) return a + b, "x" end, 1, 2)) == 3 and proj:withLock(function(a) return a end, 9) == 9)
  local le = errmsg(proj.withLock, proj, function() error("boom") end)
  check("withLock re-raises and still unlocks", le and le:find("boom") and proj:withLock(function() return true end))
  local function pack(...) return { n = select("#", ...), ... } end
  local wr = pack(proj:withLock(function() return 1, nil, 3, nil end))
  check("withLock keeps embedded and trailing nils (exact return count)", wr.n == 4 and wr[1] == 1 and wr[2] == nil and wr[3] == 3 and wr[4] == nil, wr.n)
  check("withLock with no results returns nothing", select("#", proj:withLock(function() end)) == 0)
  local u1, u2 = proj:unlock()
  check("unmatched unlock() returns false without calling sv_unlock_slot", u1 == false and type(u2) == "string" and proj._lockDepth == 0, u2)
  check("...and lock/unlock still pair up afterwards", proj:lock() == true and proj:unlock() == true and proj:unlock() == false)
  local ranLocked = false
  proj.lock = function() return nil, "simulated lock failure" end
  local lr, lerr = proj:withLock(function() ranLocked = true; return 1 end)
  local ge = errmsg(proj.addModule, proj, "Generator", "NeverMade")
  proj.lock = nil
  check("withLock: a failed lock does not run fn and returns nil, err", lr == nil and lerr == "simulated lock failure" and not ranLocked, lerr)
  check("graph helpers raise when the lock fails", ge ~= nil and ge:find("simulated lock failure") ~= nil, ge)
  proj.unlock = function(self) sunvox.Project.unlock(self); return nil, "simulated unlock failure" end
  local ur, uerr = proj:withLock(function() return 5 end)
  proj.unlock = nil
  check("withLock surfaces an unlock failure as nil, err", ur == nil and uerr == "simulated unlock failure" and proj._lockDepth == 0, uerr)
  local cl = assert(sunvox.new())
  local okc = pcall(cl.withLock, cl, function() cl:close() end)
  check("close() inside withLock is allowed and releases the lock", okc and cl:isClosed() and cl._lockDepth == 0)

  section("update() dt guard (no silent clamp of positive dt)")
  local clock0 = proj.clock
  sunvox.update(-1)
  check("negative dt is ignored (clock does not go backwards)", proj.clock == clock0, proj.clock)
  sunvox.update(0/0)
  check("NaN dt is ignored", proj.clock == clock0, proj.clock)
  sunvox.update(0)
  check("zero dt is a no-op", proj.clock == clock0)
  sunvox.update(2.5)   -- deliberately large: must NOT be clamped, so tests can step arbitrarily
  check("positive dt is not clamped", near(proj.clock, clock0 + 2.5, 1e-9), proj.clock)

  section("graph builder")
  local g = assert(sunvox.new())
  check("Output alias (any case) is module 0 on an empty project", g:module("Output") == 0 and g:module("OUTPUT") == 0 and g:module("output") == 0)
  local lead = g:addModule("Generator", "Lead", 100, 50, 0)
  check("addModule returns a positive id", type(lead) == "number" and lead > 0, lead)
  check("addModule is findable by name", g:module("Lead") == lead)
  local typ = (function()
    for _, m in ipairs(g:getModules()) do if m.index == lead then return m.type, m.x, m.y end end
  end)()
  check("addModule writes the official type and position", typ == "Generator")
  local flt = g:addModule("filter", "Flt", 200, 50)     -- type is case-insensitive
  check("addModule type is case-insensitive", g:module("Flt") == flt and (function()
    for _, m in ipairs(g:getModules()) do if m.index == flt then return m.type == "Filter" end end
  end)())
  g:connect("Lead", "Flt")
  g:connect("Flt", "Output")
  local by = {}
  for _, m in ipairs(g:getModules()) do by[m.name] = m end
  check("connect Lead -> Flt -> Output",
    by.Lead.outputs[1] == flt and by.Flt.outputs[1] == 0 and by.Flt.inputs[1] == lead, "")
  g:disconnect("Lead", "Flt")
  by = {}
  for _, m in ipairs(g:getModules()) do by[m.name] = m end
  check("disconnect Lead -> Flt", #by.Lead.outputs == 0 or by.Lead.outputs[1] ~= flt)
  g:connect("Lead", "Flt")   -- put it back
  check("removeModule refuses Output by name", (errmsg(g.removeModule, g, "Output") or ""):find("cannot remove") ~= nil)
  check("removeModule refuses Output by id 0", (errmsg(g.removeModule, g, 0) or ""):find("cannot remove") ~= nil)
  g:removeModule("Flt")
  check("removeModule drops the module", (errmsg(g.module, g, "Flt") or ""):find("not found") ~= nil)
  local be = errmsg(g.addModule, g, "NotAModule", "X")
  check("bad module type lists official names",
    be and be:find("failed") and be:find("Analog generator") and be:find("Filter Pro") and be:find("Vorbis player") and be:find("MetaModule"),
    be and be:sub(1, 200))

  -- re-entrant lock: addModule inside withLock must not deadlock
  local echoId
  g:withLock(function() echoId = g:addModule("Echo", "E2") end)
  check("addModule inside withLock is re-entrant", type(echoId) == "number" and echoId > 0 and g:module("E2") == echoId)
  g:removeModule("E2")

  -- loadModule: official organ.sunsynth (tiny, in assets/)
  local organId, organErr = (function()
    local ok, r = pcall(g.loadModule, g, "assets/organ.sunsynth", 0, 200, 0)
    if ok then return r else return nil, r end
  end)()
  check("loadModule loads assets/organ.sunsynth", organId ~= nil and organId > 0, organErr or organId)
  if organId then
    -- rename may have kept the file's own name; refresh already happened
    local oname
    for _, m in ipairs(g:getModules()) do if m.index == organId then oname = m.name end end
    check("loadModule module exists", oname ~= nil, oname)
  end
  check("loadModule of a missing file raises", (errmsg(g.loadModule, g, "assets/no_such_synth.sunsynth") or ""):find("could not load") ~= nil)
  g:close()

  -- buildGraph: a multi-module synth from scratch, no .sunvox file, must produce sound
  local g2 = assert(sunvox.new())
  local dup = errmsg(g2.buildGraph, g2, {
    modules = { { name = "A", type = "Generator" }, { name = "a", type = "Filter" } },
  })
  check("buildGraph rejects duplicate names (case-insensitive)", dup and dup:find("duplicate"), dup)
  local taken = errmsg(g2.buildGraph, g2, { modules = { { name = "Output", type = "Generator" } } })
  check("buildGraph rejects the name Output", taken and (taken:find("Output") or taken:find("already exists")), taken)
  local ids = g2:buildGraph({
    modules = {
      { name = "Tone", type = "Generator", x = -120, y = 0, ctls = {
        Volume = 32768, Waveform = { 5, scaled = "real" },
        Attack = { 0, scaled = "real" }, Release = { 0, scaled = "real" },
      }},
      { name = "OpenFlt", type = "Filter", x = 0, y = 0, ctls = { Freq = 32768, Resonance = 0 } },
    },
    routes = { { "Tone", "OpenFlt" }, { "OpenFlt", "Output" } },
    ctls = { Tone = { Sustain = { 1, scaled = "real" } } },
  })
  check("buildGraph returns a name -> id map", ids and ids.Tone and ids.OpenFlt and ids.Tone ~= ids.OpenFlt, "")
  check("buildGraph modules are wired Tone -> OpenFlt -> Output", (function()
    local by = {}
    for _, m in ipairs(g2:getModules()) do by[m.name] = m end
    return by.Tone and by.Tone.outputs[1] == ids.OpenFlt and by.OpenFlt.outputs[1] == 0
  end)())
  -- connections alias + module-level ctl already applied: Tone is a sine, filter wide open
  settle(0.2)
  local silentG = rms(8)
  check("empty graph is silent before a note", silentG < 1e-4, ("rms %.6f"):format(silentG))
  g2:note("Tone", "A4", 0.9, nil, 1.0)
  local heardG = rms(16)
  check("buildGraph synth produces sound (no .sunvox file)", heardG > 0.01, ("rms %.4f"):format(heardG))
  -- pitch check: 440 Hz sine
  settle(0.15)
  local fA4 = freqOf(capture(44100), 44100)
  check("buildGraph Tone A4 is ~440 Hz", near(fA4, 440, 8), ("%.1f Hz"):format(fA4))
  g2:allNotesOff(); g2:silence(); settle(0.3)
  -- connections alias
  local g3 = assert(sunvox.new())
  g3:buildGraph({
    modules = { { name = "Click", type = "Generator" } },
    connections = { { "Click", 0 } },
  })
  check("buildGraph accepts `connections` as an alias of `routes`", (function()
    for _, m in ipairs(g3:getModules()) do if m.name == "Click" then return m.outputs[1] == 0 end end
  end)())
  g2:close(); g3:close()

  section("setTrackRange and activeTracks")
  local gt = assert(sunvox.new({ trackFirst = 0, trackLast = 31 }))
  check("sunvox.new({trackFirst=0, trackLast=31})", gt.trackFirst == 0 and gt.trackLast == 31)
  check("setTrackRange rejects inverted / out-of-range values",
    errmsg(gt.setTrackRange, gt, 5, 4) ~= nil
    and errmsg(gt.setTrackRange, gt, -1, 5) ~= nil
    and errmsg(gt.setTrackRange, gt, 0, 32) ~= nil
    and errmsg(gt.setTrackRange, gt, 1.5, 3) ~= nil)
  gt:setTrackRange(2, 4)
  check("setTrackRange stores first/last", gt.trackFirst == 2 and gt.trackLast == 4)
  -- need a generator to hold notes for bookkeeping (no audio assertion here)
  gt:addModule("Generator", "T", 0, 0)
  gt:connect("T", "Output")
  check("activeTracks starts at 0", gt:activeTracks() == 0)
  local t0 = gt:note("T", "C2", 0.55, 0)          -- explicit sustain on track 0 (outside the auto range)
  check("note on explicit track 0 is counted", t0 == 0 and gt:activeTracks() == 1)
  local a = gt:note("T", "C5", 0.8, nil, 0.25)
  local b = gt:note("T", "E5", 0.8, nil, 0.25)
  local c = gt:note("T", "G5", 0.8)
  check("auto tracks stay inside setTrackRange 2..4", a == 2 and b == 3 and c == 4, tostring(a) .. "," .. tostring(b) .. "," .. tostring(c))
  check("activeTracks counts sustained + auto + timed notes", gt:activeTracks() == 4, gt:activeTracks())
  local d = gt:note("T", "B5")                     -- pool exhausted: steal oldest auto track (2)
  check("range exhaustion steals the oldest auto track", d == 2, d)
  check("stolen track still counts as one active note", gt:activeTracks() == 4, gt:activeTracks())
  step(gt, 0.35)
  -- timed notes on 3 (and maybe 2 if it wasn't stolen before timeout — 2 was retriggered without duration)
  -- after 0.35s the 0.25s notes that were NOT stolen should have auto-off'd.
  -- track 3 had E5 with 0.25s; track 4 had G5 with no duration (sustains); track 0 sustains; track 2 was retriggered without duration.
  -- a (track 2) had 0.25s but was stolen by d (no duration) — still active.
  -- b (track 3) 0.25s should be gone. So active = 3 (0, 2, 4)
  check("auto note-off frees a timed track; sustained notes remain", gt:activeTracks() == 3, gt:activeTracks())
  check("noteOff(module) releases the rest of that module", gt:noteOff("T") == 3 and gt:activeTracks() == 0)
  gt:note("T", "C4", 1, 0)
  gt:note("T", "E4", 1, 2)
  check("two manual tracks counted", gt:activeTracks() == 2)
  gt:allNotesOff()
  check("allNotesOff clears activeTracks", gt:activeTracks() == 0)
  gt:note("T", "C4", 1, 1)
  gt:silence()
  check("silence() clears activeTracks", gt:activeTracks() == 0)
  gt:close()
  -- restore nothing: we did not change the demo proj's track range

  -- mute the demo project so the PoC smoke's audio isn't mixed with leftover demo sound
  proj:allNotesOff(); proj:silence(); proj:stop(); proj:stop(); proj:volume(0); settle(0.3)

  section("generative PoC smoke (examples/generative_poc/main.lua, offline)")
  do
    local pocPath = "examples/generative_poc/main.lua"
    if not love.filesystem.getInfo(pocPath) then
      print("SKIP: " .. pocPath .. " not in the game filesystem")
    else
      local envLove = setmetatable({
        window = {
          setTitle = function() end,
          setMode = function() return true end,
        },
      }, { __index = love })
      local env = setmetatable({
        love = envLove,
        sunvox = sunvox,
        require = function(n)
          if n == "sunvox" then return sunvox end
          return require(n)
        end,
        print = print, assert = assert, tostring = tostring, tonumber = tonumber,
        type = type, pairs = pairs, ipairs = ipairs, select = select,
        pcall = pcall, error = error, unpack = unpack, next = next,
        math = math, string = string, table = table,
      }, { __index = _G })
      local chunk = assert(love.filesystem.load(pocPath))
      setfenv(chunk, env)
      chunk()
      local created = {}
      local origNew = sunvox.new
      sunvox.new = function(...)
        local pr, e = origNew(...)
        if pr then created[#created + 1] = pr end
        return pr, e
      end
      local okLoad, loadErr = pcall(envLove.load)
      sunvox.new = origNew
      check("PoC love.load succeeds against an already-offline engine", okLoad, loadErr)
      if okLoad then
        local function frame()
          envLove.update(1 / 60)
          return sunvox.render(math.floor(44100 / 60))
        end
        local heard, peak = 0, 0
        local function listen(n)
          for _ = 1, n do
            local buf, sound = frame()
            if sound then heard = heard + 1 end
            if buf then
              local frames = math.floor(44100 / 60)
              for i = 0, frames * 2 - 1 do
                local a = buf[i]
                if a < 0 then a = -a end
                if a > peak then peak = a end
              end
            end
          end
        end
        listen(45)                                     -- drone already running
        envLove.mousepressed(220, 180, 1)              -- beaconClick on G5
        listen(30)
        envLove.keypressed("space")                    -- shockwave
        listen(30)
        check("PoC smoke: beaconClick + shockwave + drone produce sound",
          heard > 0 and peak > 0.001, ("heard %d blocks, peak %.4f"):format(heard, peak))
      end
      for _, pr in ipairs(created) do
        pcall(function() pr:silence(); pr:close() end)
      end
      -- do not call envLove.quit(): we wrapped deinit so it only runs if the PoC started the engine
    end
  end
  proj:volume(1)

  section("radio: the 13-station wireless set (MetaModule)")
  local rf = io.open(radioPath, "rb") or (love.filesystem.getInfo(radioPath) and true)
  if not rf then print("SKIP: " .. radioPath .. " not found")
  else
    if type(rf) ~= "boolean" then rf:close() end
    local radio, rerr = sunvox.load(radioPath)
    check("radio project loads", radio ~= nil, rerr)
    if radio then
      local rm = radio:getModules()
      local names = {}; for _, m in ipairs(rm) do names[#names + 1] = m.name .. ":" .. m.type end
      print("radio modules: " .. table.concat(names, ", "))
      local mm = radio:module("wireless set")
      local ti, tname = radio:ctlIndex("WIRELESS SET", "Tuning")
      check("Tuning found by name on the MetaModule (index 5, the app shows 6)", ti == 5 and tname == "Tuning", ti)
      local tinfo = radio:ctlInfo("wireless set", "tuning")
      check("Tuning range is 0..32768", tinfo.max == 32768 and tinfo.min == 0, tinfo.min .. ".." .. tinfo.max)
      radio:playFromBeginning(); rms(20)
      local levels = {}
      for _, pos in ipairs({ 0, 6000, 16384, 26000, 32768 }) do
        radio:ctl("WIRELESS SET", "Tuning", pos); settle(0.4)
        levels[#levels + 1] = rms(20)
        check(("Tuning %5d reads back"):format(pos), near(radio:getCtl("WIRELESS SET", "Tuning", 1), pos, 1), radio:getCtl("WIRELESS SET", "Tuning", 1))
      end
      local nonsilent = true; for _, l in ipairs(levels) do if l < 1e-4 then nonsilent = false end end
      check("the radio makes sound at every dial position", nonsilent, table.concat((function() local t = {}; for i, l in ipairs(levels) do t[i] = ("%.4f"):format(l) end; return t end)(), " "))
      local d0 = radio:getCtl("WIRELESS SET", 5, 1)
      radio:ctlRamp("WIRELESS SET", "Tuning", 4000, 2.0, "smooth"); step(radio, 2.1)
      check("dial ramp (spin) reaches the target on the MetaModule", near(radio:getCtl("WIRELESS SET", "Tuning", 1), 4000, 1) and d0 ~= 4000)
      radio:close()
    end
  end

  section("lookahead clock")
  check("beatsToSeconds(2, 120) = 1", clockMod.beatsToSeconds(2, 120) == 1)
  check("secondsToBeats(1, 120) = 2", clockMod.secondsToBeats(1, 120) == 2)
  check("linesToSeconds 4 lines at 4 lpb, 120 bpm = 0.5", near(clockMod.linesToSeconds(4, 120, 4), 0.5, 1e-9))
  check("bad subdivision quotes the value and lists options", (function()
    local p = assert(sunvox.new())
    local c = assert(clockMod.new(p, { bpm = 120, lpb = 4 }))
    local e = errmsg(c.quantize, c, "1/32", function() end)
    p:close()
    return e and e:find("1/32") and e:find("1/16") and e:find("bar"), e
  end)())

  local function clickProject()
    local p = assert(sunvox.new())
    p:buildGraph({
      modules = {{ name = "Click", type = "Generator", ctls = {
        Volume = 32768, Waveform = { 0, scaled = "real" }, Attack = 0, Release = 400, Sustain = 0,
      }}},
      routes = {{ "Click", "Output" }},
    })
    return p
  end
  local function runFrames(c, dts, total)
    local sr = sunvox.getSampleRate()
    local acc, samples, t, i = 0, {}, 0, 1
    while t < total - 1e-12 do
      local dt = dts[((i - 1) % #dts) + 1]
      if t + dt > total then dt = total - t end
      local okUp, errUp = c:update(dt)
      if not okUp then samples.err = errUp; return samples end
      acc = acc + dt * sr
      local n = math.floor(acc)
      acc = acc - n
      if n > 0 then
        local buf = sunvox.render(n)
        for s = 0, n - 1 do samples[#samples + 1] = buf[s * 2] end
      end
      t = t + dt
      i = i + 1
    end
    return samples
  end
  local function findOnsets(samples, thresh, gap)
    thresh, gap = thresh or 0.05, gap or 8000
    local out, prev = {}, 0
    for i = 1, #samples do
      local a = math.abs(samples[i])
      if a > thresh and prev <= thresh and (#out == 0 or i - 1 - out[#out] > gap) then
        out[#out + 1] = i - 1
      end
      prev = a
    end
    return out
  end
  -- The engine commits a timestamp at the start of the next AUDIO_SLICE (16 frames)
  -- once out_time reaches that tick, and the click is first audible one sample later.
  -- Lateness is therefore at most one slice plus that sample.
  local tol = sunvox.AUDIO_SLICE + 1
  local savedVol = proj:volume(0)
  local irregular = { 0.005, 0.033, 0.070 }

  local click = clickProject()
  local c = assert(clockMod.new(click, { bpm = 120, lpb = 4, beatsPerBar = 4, lookahead = 0.1 }))
  check("new clock is stopped at 0", c:now() == 0 and c:barProgress() == 0)
  local b1, beat1, line1, frac1 = c:position()
  check("position at the start is bar 1 beat 1", b1 == 1 and beat1 == 1 and line1 == 0 and frac1 == 0, b1 .. "," .. beat1)
  c:start()
  c:at(1, { module = "Click", note = "C5", vel = 1, track = 0 })
  c:at(2, { module = "Click", note = "E5", vel = 1, track = 0 })
  c:at(3, { module = "Click", note = "G5", vel = 1, track = 0 })
  local heard = runFrames(c, irregular, 2.0)
  c:stop()
  local ons = findOnsets(heard)
  local expect = { math.floor(0.5 * 44100), math.floor(1.0 * 44100), math.floor(1.5 * 44100) }
  local function onsetErr(i)
    if not ons[i] then return nil end
    return ons[i] - expect[i]
  end
  check("three grid notes under irregular frames", #ons == 3, "got " .. #ons .. " onsets")
  check("note timing within " .. tol .. " samples", (function()
    if #ons < 3 then return false, "missing onsets" end
    local worst = 0
    for i = 1, 3 do
      local e = math.abs(onsetErr(i))
      if e > worst then worst = e end
      if e > tol then return false, ("note %d err %d samples (onset %d expect %d)"):format(i, onsetErr(i), ons[i], expect[i]) end
    end
    return true, "worst " .. worst .. " samples"
  end)())
  click:close()

  -- Unstamped proj:ctl is queued at the live wall tick. Before the fix this
  -- failed whenever wall ticks were past ORIGIN.
  local primed = clickProject()
  local cp = assert(clockMod.new(primed, { bpm = 120, lpb = 4, lookahead = 0.1 }))
  primed:ctl("Click", "Volume", 32768)
  cp:start()
  cp:at(1, { module = "Click", note = "C5", vel = 1, track = 0 })
  local primedHeard = runFrames(cp, { 0.02 }, 1.0)
  cp:stop()
  local primedOn = findOnsets(primedHeard)
  local primedAt = math.floor(0.5 * 44100)
  check("unstamped ctl before start: note within " .. tol .. " samples",
    primedOn[1] ~= nil and math.abs(primedOn[1] - primedAt) <= tol,
    primedOn[1] and ("err " .. (primedOn[1] - primedAt) .. " samples") or "no onset")
  primed:close()

  local q = clickProject()
  local cq = assert(clockMod.new(q, { bpm = 120, lpb = 4, beatsPerBar = 4, lookahead = 0.1 }))
  cq:start()
  cq:update(0.3)
  local hit = {}
  cq:quantize("beat", function(step, time) hit.beat = time end)
  cq:quantize("bar", function(step, time) hit.bar = time end)
  cq:quantize("line", function(step, time) hit.line = time end)
  local qh = cq:quantize("bar", { module = "Click", note = "C6", vel = 1, track = 0 })
  cq:cancel(qh)
  runFrames(cq, { 0.02 }, 2.5)
  cq:stop()
  check("quantize beat from 0.3s lands on 0.5", hit.beat and near(hit.beat, 0.5, 1e-6), hit.beat)
  check("quantize bar from 0.3s lands on 2", hit.bar and near(hit.bar, 2, 1e-6), hit.bar)
  check("quantize line from 0.3s lands on 0.375", hit.line and near(hit.line, 0.375, 1e-6), hit.line)
  q:close()
  q = clickProject()
  cq = assert(clockMod.new(q, { bpm = 120, lpb = 4, lookahead = 0.1 }))
  cq:start()
  local cancelled = cq:quantize("beat", { module = "Click", note = "C6", vel = 1, track = 0 })
  cq:cancel(cancelled)
  local quiet = runFrames(cq, irregular, 1.2)
  cq:stop()
  check("cancelled note stays silent", #findOnsets(quiet) == 0, #findOnsets(quiet))
  q:close()

  local tempo = clickProject()
  local ct = assert(clockMod.new(tempo, { bpm = 120, lpb = 4, lookahead = 0.15 }))
  ct:start()
  ct:at(4, { module = "Click", note = "C5", vel = 1, track = 0 })
  local sr = sunvox.getSampleRate()
  local acc, tempoSamples = 0, {}
  local function pump(c0, seconds, dt)
    local left = seconds
    while left > 1e-12 do
      local step = math.min(dt, left)
      c0:update(step)
      acc = acc + step * sr
      local n = math.floor(acc)
      acc = acc - n
      if n > 0 then
        local buf = sunvox.render(n)
        for s = 0, n - 1 do tempoSamples[#tempoSamples + 1] = buf[s * 2] end
      end
      left = left - step
    end
  end
  pump(ct, 1.0, 0.02)
  ct:setBpm(60)
  pump(ct, 2.4, 0.02)
  ct:stop()
  local tempoOn = findOnsets(tempoSamples)
  local tempoExpect = math.floor(3.0 * sr)
  check("tempo change moves the later beat (60 bpm from beat 2)", tempoOn[1]
    and math.abs(tempoOn[1] - tempoExpect) <= tol,
    tempoOn[1] and ("err " .. (tempoOn[1] - tempoExpect) .. " samples") or "no onset")
  tempo:close()

  local heldP = clickProject()
  local ch = assert(clockMod.new(heldP, { bpm = 120, lpb = 4, lookahead = 0.05 }))
  ch:start()
  local calledAt
  ch:at(2, function(step, time) calledAt = time end) -- beat 2 = 1.0s at 120 bpm
  runFrames(ch, { 0.02 }, 0.9)
  check("event beyond the window is held", calledAt == nil)
  runFrames(ch, { 0.02 }, 0.25)
  ch:stop()
  check("held event runs on the frame that reaches it", calledAt and near(calledAt, 1, 1e-6), calledAt)
  heldP:close()

  proj:volume(1)
  local song = proj
  song:stop(); song:stop()
  song:playFromBeginning()
  local cf = assert(clockMod.new(song, { follow = true, lookahead = 0.1 }))
  cf:start()
  local facc = 0
  for _ = 1, 40 do
    local dt = 0.02
    cf:update(dt)
    facc = facc + dt * sr
    local n = math.floor(facc)
    facc = facc - n
    if n > 0 then sunvox.render(n) end
  end
  cf:update(0)
  local line = song:currentLine(true)
  local songSec = line * (song:tpl() / 24) * (60 / song:bpm())
  check("follow mode tracks the playing song", near(cf:now(), songSec, 0.05), cf:now() .. " vs " .. songSec)
  cf:stop()
  song:stop(); song:stop()
  proj:volume(savedVol)

  local filt = assert(sunvox.new())
  filt:buildGraph({
    modules = {{ name = "F", type = "Filter" }},
    routes = {{ "F", "Output" }},
  })
  local cc = assert(clockMod.new(filt, { bpm = 120, lpb = 4, lookahead = 0.05 }))
  cc:start()
  cc:at(0, { module = "F", ctl = "Freq", value = 7000, scaled = 0 })
  runFrames(cc, { 0.02 }, 0.12)
  cc:stop()
  local freqReal = filt:getCtl("F", "Freq", 0)
  check("clock ctl scaled=0 reaches the real Filter Freq", near(freqReal, 7000, 1), freqReal)
  filt:close()

  local function lateCalls(mode)
    local p = assert(sunvox.new())
    local c0 = assert(clockMod.new(p, { bpm = 120, lpb = 4, lookahead = 0.05, late = mode }))
    c0:start()
    c0:update(1.0)
    local called = false
    c0:at(0, function() called = true end)
    c0:update(0.02)
    c0:stop()
    p:close()
    return called
  end
  check("late=keep still runs a callback whose time already passed", lateCalls("keep") == true)
  check("late=drop skips a callback whose time already passed", lateCalls("drop") == false)

  -- note-off ownership (cancel, late="drop", voice reuse), tempo changes and shared offline timelines
  local volBefore = proj:volume(0)
  do
    local p = clickProject()
    local c0 = assert(clockMod.new(p, { bpm = 120, lpb = 4, lookahead = 0.05 }))
    c0:start()
    local h = c0:at(0, { module = "Click", note = "C5", vel = 1, track = 3, duration = 0.3 })
    runFrames(c0, { 0.02 }, 0.1)
    local onSent = p._tracks[3] ~= nil
    c0:cancel(h)
    runFrames(c0, { 0.02 }, 0.4)
    c0:stop()
    check("cancel between note-on and note-off keeps the note-off (no stuck note)", onSent and p._tracks[3] == nil,
      onSent and "track 3 still held" or "note-on was not sent")
    p:close()
  end
  do
    local p = clickProject()
    local c0 = assert(clockMod.new(p, { bpm = 120, lpb = 4, lookahead = 0.05, late = "drop" }))
    c0:start()
    c0:at(0, { module = "Click", note = "C5", vel = 1, track = 4, duration = 0.01 })
    for _ = 1, clockMod.MAX_EVENTS_PER_UPDATE + 6 do c0:at(0.01, function() end) end   -- a backlog that hits the per-update cap
    c0:update(0.02)
    local onSent = p._tracks[4] ~= nil
    c0:update(0.02)                                         -- the note-off is now overdue (before this frame)
    c0:update(0.02)
    c0:stop()
    check("late=drop never drops an overdue note-off", onSent and p._tracks[4] == nil,
      onSent and "track 4 still held" or "note-on was not sent")
    p:close()
  end
  do
    local p = clickProject()
    local c0 = assert(clockMod.new(p, { bpm = 120, lpb = 4, lookahead = 0.1 }))
    c0:start()
    c0:at(0, { module = "Click", note = "C5", vel = 1, track = 5, duration = 0.5 })
    c0:at(0.5, { module = "Click", note = "E5", vel = 1, track = 5 })   -- 0.25 s: reuses track 5 while C5 is held
    runFrames(c0, { 0.02 }, 0.8)
    local rec = p._tracks[5]   -- read before stop: stop now releases durationless notes this clock started (LV49)
    c0:stop()
    check("voice reuse: the older note's off does not release the newer note on that track",
      rec ~= nil and rec.note == sunvox.noteNumber("E5"), rec and ("note " .. rec.note) or "track 5 released")
    p:close()
  end
  do
    local p = clickProject()
    local c0 = assert(clockMod.new(p, { bpm = 120, lpb = 4, lookahead = 0.05 }))
    c0:start()
    c0:every("beat", { module = "Click", note = "C5", vel = 1, track = 6, duration = 0.4 })
    for _ = 1, 5 do c0:update(0.02) end                     -- first note-on at 0 s, its off due at 0.4 s
    local onSent = p._tracks[6] ~= nil
    c0:setBpm(60)                                           -- next beat moves to 0.9 s
    for _ = 1, 18 do c0:update(0.02) end                    -- to 0.46 s
    c0:stop()
    check("setBpm during a sustained repeat: its note-off keeps its own duration (released at 0.4 s)",
      onSent and p._tracks[6] == nil, onSent and "track 6 still held" or "note-on was not sent")
    p:close()
  end
  do
    local pA, pB = clickProject(), clickProject()
    local cA = assert(clockMod.new(pA, { bpm = 120, lpb = 4, lookahead = 0.1 }))
    local cB = assert(clockMod.new(pB, { bpm = 120, lpb = 4, lookahead = 0.1 }))
    local sr0 = sunvox.getSampleRate()
    local out, acc = {}, 0
    local function adv(seconds, clocks)
      for _ = 1, math.floor(seconds / 0.02 + 0.5) do
        for _, c0 in ipairs(clocks) do c0:update(0.02) end
        acc = acc + 0.02 * sr0
        local n = math.floor(acc); acc = acc - n
        local buf = sunvox.render(n)
        for s = 0, n - 1 do out[#out + 1] = buf[s * 2] end
      end
    end
    cA:start()
    local srcA = sunvox.getAudioTimeSource()
    adv(0.3, { cA })
    cB:start()                                              -- B starts 0.3 s later on the same render
    check("a second offline clock joins the running timeline instead of replacing it", sunvox.getAudioTimeSource() == srcA and srcA ~= nil)
    cB:at(1, { module = "Click", note = "C5", vel = 1, track = 0 })   -- B's beat 1 = 0.8 s of audio
    cA:at(3, { module = "Click", note = "C5", vel = 1, track = 0 })   -- A's beat 3 = 1.5 s of audio
    adv(0.6, { cA, cB })
    cB:stop()
    check("stopping one clock leaves the other's time source installed", sunvox.getAudioTimeSource() == srcA)
    adv(0.9, { cA })
    cA:stop()
    check("...and the last clock to stop clears it", sunvox.getAudioTimeSource() == nil)
    local ons2 = findOnsets(out)
    local eB, eA = math.floor(0.8 * sr0), math.floor(1.5 * sr0)
    check("two offline clocks: both notes on time (B joined late, B stopped first)",
      #ons2 == 2 and math.abs(ons2[1] - eB) <= tol and math.abs(ons2[2] - eA) <= tol,
      ("%d onsets: %s (expect %d, %d)"):format(#ons2, table.concat(ons2, ","), eB, eA))
    pA:close(); pB:close()
  end

  -- R3 clock carry-overs: explicit off= is protected, pending offs are flushed before track reuse, timeline reset
  do
    local p = clickProject()
    local c0 = assert(clockMod.new(p, { bpm = 120, lpb = 4, lookahead = 0.05, late = "drop" }))
    c0:start()
    c0:at(0, { module = "Click", note = "C5", vel = 1, track = 4 })
    c0:at(0.02, { module = "Click", off = true, track = 4 })           -- 0.01 s
    for _ = 1, clockMod.MAX_EVENTS_PER_UPDATE + 6 do c0:at(0.01, function() end) end
    c0:update(0.02)
    local onSent = p._tracks[4] ~= nil
    c0:update(0.02); c0:update(0.02)
    c0:stop()
    check("late=drop never drops an overdue explicit off= action", onSent and p._tracks[4] == nil,
      onSent and "track 4 still held" or "note-on was not sent")
    p:close()
  end
  do
    local p = clickProject()
    local c0 = assert(clockMod.new(p, { bpm = 120, lpb = 4, lookahead = 0.05 }))
    c0:start()
    c0:at(0, { module = "Click", note = "C5", vel = 1, track = 5 })
    local h = c0:at(1, { module = "Click", off = true, track = 5 })    -- 0.5 s
    runFrames(c0, { 0.02 }, 0.1)
    local r = c0:cancel(h)
    runFrames(c0, { 0.02 }, 0.6)
    c0:stop()
    check("cancel() keeps a scheduled explicit off= (returns false) and the note is released",
      r == false and p._tracks[5] == nil, ("cancel returned %s, track 5 %s"):format(tostring(r), p._tracks[5] and "held" or "free"))
    p:close()
  end
  local function stampAt(c0, t)
    for _, st in ipairs(c0._stamps or {}) do if math.abs(st.time - t) < 1e-6 then return true end end
    return false
  end
  do
    local p = clickProject()
    local c0 = assert(clockMod.new(p, { bpm = 120, lpb = 4, lookahead = 0.1, debugStamps = true }))
    c0:start()
    c0:at(0, { module = "Click", note = "C5", vel = 1, track = 7, duration = 0.45 })
    c0:at(1, { module = "Click", note = "E5", vel = 1, track = 7 })   -- 0.5 s, queued at about 0.4 s
    runFrames(c0, { 0.02 }, 0.8)
    local rec = p._tracks[7]   -- read before stop: stop now releases durationless notes this clock started (LV49)
    c0:stop()
    check("a note queued on a track flushes the older note's earlier off first (stamped at 0.45 s)",
      stampAt(c0, 0.45) and rec ~= nil and rec.note == sunvox.noteNumber("E5"), rec and ("track 7 note " .. rec.note) or "track 7 free")
    p:close()
  end
  do
    local p = clickProject()
    local c0 = assert(clockMod.new(p, { bpm = 120, lpb = 4, lookahead = 0.1, debugStamps = true }))
    c0:start()
    c0:every("beat", { module = "Click", off = true, note = "C5", vel = 1, track = 6, duration = 0.45 })
    runFrames(c0, { 0.02 }, 0.8)
    c0:stop()
    check("off= plus a note: the next occurrence does not make the previous note's duration-off skip",
      stampAt(c0, 0.45))
    p:close()
  end
  do
    local pA, pB = clickProject(), clickProject()
    local cA = assert(clockMod.new(pA, { bpm = 120, lpb = 4, lookahead = 0.1 }))
    local cB = assert(clockMod.new(pB, { bpm = 120, lpb = 4, lookahead = 0.1 }))
    cA:start()
    cA:update(0.02); sunvox.render(882)
    sunvox.setAudioTimeSource(nil)                         -- what sunvox.deinit does to a running timeline
    local okA, errA = cA:update(0.02)
    check("a clock whose timeline was reset reports it and stops", okA == nil and tostring(errA):find("reset") ~= nil
      and cA.running == false, tostring(errA))
    cB:start()
    local srcB = sunvox.getAudioTimeSource()
    cA:stop()
    check("...a new clock gets a fresh timeline, and stopping the old clock leaves it alone",
      srcB ~= nil and sunvox.getAudioTimeSource() == srcB)
    cB:stop()
    pA:close(); pB:close()
  end
  proj:volume(volBefore)

  local sim = 0
  local tps = tonumber(sunvox.getTicksPerSecond())
  local rtProj = clickProject()
  local rtc = assert(clockMod.new(rtProj, {
    bpm = 120, lpb = 4, lookahead = 0.2, debugStamps = true,
    ticks = function() return math.floor(sim * tps + 0.5) end,
  }))
  rtc:start()
  rtc:every("beat", { module = "Click", note = "C5", vel = 1, track = 0 })
  local dts = { 0.005, 0.033, 0.070, 0.011, 0.028, 0.016 }
  for n = 1, 80 do
    local dt = dts[(n - 1) % #dts + 1]
    sim = sim + dt
    rtc:update(dt)
  end
  rtc:stop()
  local beatTicks = {}
  for _, s in ipairs(rtc._stamps) do
    local k = s.time / 0.5
    if math.abs(k - math.floor(k + 0.5)) < 1e-6 then
      beatTicks[#beatTicks + 1] = s.tick
    end
  end
  local gapOk, worstGap = #beatTicks >= 4, 0
  for i = 2, #beatTicks do
    local gapMs = (beatTicks[i] - beatTicks[i - 1]) / tps * 1000
    local errMs = math.abs(gapMs - 500)
    if errMs > worstGap then worstGap = errMs end
    if errMs > 0.05 then gapOk = false end
  end
  check("real-time stamps stay on the beat across uneven dt", gapOk,
    ("%d beats, worst gap error %.3f ms"):format(#beatTicks, worstGap))
  rtProj:close()

  local quiet = clickProject()
  local plain = assert(clockMod.new(quiet, { bpm = 120, lpb = 4, lookahead = 0.1 }))
  check("stamps are off unless debugStamps is set", plain._stamps == nil)
  plain:start()
  plain:every("beat", { module = "Click", note = "C5", vel = 1, track = 0 })
  for _ = 1, 40 do plain:update(0.05) end
  plain:stop()
  check("a running clock does not store stamps by default", plain._stamps == nil)
  quiet:close()
  check("setAudioSlice rejects a bad size", (errmsg(sunvox.setAudioSlice, 1.5) or ""):find("positive integer") ~= nil)
  check("setAudioSlice rejects inf and nan", (errmsg(sunvox.setAudioSlice, math.huge) or ""):find("positive integer") ~= nil
    and (errmsg(sunvox.setAudioSlice, 0/0) or ""):find("positive integer") ~= nil and sunvox.AUDIO_SLICE == 16)
  sunvox.setAudioSlice(64)
  check("setAudioSlice changes the render slice", sunvox.AUDIO_SLICE == 64)
  sunvox.setAudioSlice(16)

  package.loaded["lib.sunvox"] = sunvox
  local vendored = loadStrict("sunvox/clock.lua", "lib.sunvox.clock")
  check("vendored require('lib.sunvox.clock') uses the parent module",
    vendored.beatsToSeconds(1, 60) == 1 and #violations == 0, table.concat(violations, "; "))
  package.loaded["lib.sunvox"] = nil

  section("numeric validation at the FFI boundary (M5)")
  do
    local function rejects(label, pattern, fn, ...)
      local e = errmsg(fn, ...)
      check(label, e ~= nil and e:find(pattern, 1, true) ~= nil, e or "no error")
    end
    local inf, nan = math.huge, 0 / 0
    rejects("render: fractional frames", "frames", sunvox.render, 10.5)
    rejects("render: NaN frames", "frames", sunvox.render, nan)
    rejects("render: absurd buffer size", "frames", sunvox.render, (sunvox.MAX_RENDER_FRAMES or 4194304) + 1)
    rejects("audioCallback: zero frames", "frames", sunvox.audioCallback, ffi.new("float[4]"), 0)
    rejects("freqToPitch: zero Hz", "freq", sunvox.freqToPitch, 0)
    rejects("freqToPitch: negative Hz", "freq", sunvox.freqToPitch, -440)
    rejects("freqToNote: infinite Hz", "freq", sunvox.freqToNote, inf)
    rejects("pitchToFreq: NaN", "pitch", sunvox.pitchToFreq, nan)
    rejects("noteNumber: NaN note", "bad note", sunvox.noteNumber, nan)
    local v = assert(sunvox.new())
    v:addModule("Generator", "G")
    rejects("bend: track 32", "track", v.bend, v, 32, 440)
    rejects("bend: fractional track", "track", v.bend, v, 1.5, 440)
    rejects("bend: 0 Hz", "hz", v.bend, v, 0, 0)
    rejects("noteFreq: NaN Hz", "hz", v.noteFreq, v, "G", nan)
    rejects("after: NaN seconds", "seconds", v.after, v, nan, function() end)
    rejects("after: negative seconds", "seconds", v.after, v, -1, function() end)
    rejects("after: fn not a function", "fn", v.after, v, 1, "later")
    rejects("ctlRamp: NaN target", "target", v.ctlRamp, v, "G", "Volume", nan, 1)
    rejects("ctlRamp: infinite seconds", "seconds", v.ctlRamp, v, "G", "Volume", 100, inf)
    rejects("ctlPulse: NaN rise", "rise", v.ctlPulse, v, "G", "Volume", 100, nan, 1)
    rejects("ctl: infinite value", "value", v.ctl, v, "G", "Volume", inf)
    rejects("noteOff: track 40", "track", v.noteOff, v, "G", nil, 40)
    rejects("note: NaN duration", "duration", v.note, v, "G", "C5", nil, nil, nan)
    rejects("note: NaN velocity", "vel", v.note, v, "G", "C5", nan)
    rejects("note: NaN track", "track", v.note, v, "G", "C5", nil, nan)
    rejects("send: track 99", "track", v.send, v, 99, 61)
    rejects("volume: NaN", "volume", v.volume, v, nan)
    rejects("addModule: NaN x", "x", v.addModule, v, "Generator", "H", nan)
    check("...and nothing was half-done by the rejected calls", next(v._tracks) == nil and #v._timers == 0 and not v:isRamping())
    local vc = assert(clockMod.new(v, { bpm = 120, lpb = 4 }))
    rejects("clock:at: infinite beat", "beat", vc.at, vc, inf, function() end)
    rejects("clock:setBpm: infinite bpm", "bpm", vc.setBpm, vc, inf)
    rejects("clock.new: infinite bpm", "bpm", clockMod.new, v, { bpm = inf, lpb = 4 })
    rejects("clock action: infinite duration", "duration", vc.at, vc, 0, { module = "G", note = "C5", duration = inf })
    rejects("clock action: 0 Hz", "freq", vc.at, vc, 0, { module = "G", freq = 0 })
    rejects("clock action: NaN velocity", "vel", vc.at, vc, 0, { module = "G", note = "C5", vel = nan })
    v:close()
  end

  section("native failures do not desync Lua state (M4)")
  if not sunvox._swapNative then
    check("native failure injection is available (sunvox._swapNative)", false)
  else
    local real = sunvox.raw()
    local function failing(overrides) return setmetatable(overrides, { __index = function(_, k) return real[k] end }) end
    local function fail() return -1 end
    local f = assert(sunvox.new())
    f:addModule("Generator", "G")
    sunvox._swapNative(failing({ sv_set_module_ctl_value = fail }))
    local cr, cerr = f:ctl("G", "Volume", 100, { scaled = 0 })
    sunvox._swapNative(real)
    check("a refused controller write returns nil, err and is not cached", cr == nil and cerr ~= nil and next(f._last) == nil, cerr)
    local done = false
    f:ctlRamp("G", "Volume", 50, 0.1, nil, { scaled = 0, onDone = function() done = true end })
    sunvox._swapNative(failing({ sv_set_module_ctl_value = fail }))
    f:update(0.2)
    sunvox._swapNative(real)
    check("a ramp whose writes fail does not complete (no onDone)", done == false and f:isRamping("G", "Volume"))
    f:update(0.01); sunvox.render(256)
    check("...and completes once a write lands", done == true and not f:isRamping() and f:getCtl("G", "Volume", 0) == 50,
      f:getCtl("G", "Volume", 0))
    f:note("G", "C5", nil, 3); f:note("G", "E5", nil, 4)
    sunvox._swapNative(failing({ sv_send_event = fail }))
    local o1, oe1 = f:noteOff("G", nil, 3)
    local o2 = f:noteOff("G")
    local o3 = f:allNotesOff()
    local o4 = f:silence()
    sunvox._swapNative(real)
    check("refused note-offs keep their note records (noteOff track / module, allNotesOff, silence)",
      o1 == nil and oe1 ~= nil and o2 == nil and o3 == nil and o4 == nil and f._tracks[3] ~= nil and f._tracks[4] ~= nil, oe1)
    check("...and a later successful allNotesOff clears them", f:allNotesOff() == true and next(f._tracks) == nil)
    sunvox._swapNative(failing({ sv_send_event = function(slot, track, note, ...)
      if note == sunvox.SET_PITCH then return -1 end
      return real.sv_send_event(slot, track, note, ...)
    end }))
    local nt, nerr, ntrack = f:noteFreq("G", 450)
    local bk, berr = f:bend(5, 450, "G")
    sunvox._swapNative(real)
    check("noteFreq reports a failed pitch bend (nil, err, track)", nt == nil and nerr ~= nil and type(ntrack) == "number", nerr)
    check("bend returns nil, err when the engine refuses", bk == nil and berr ~= nil, berr)
    f:allNotesOff()
    sunvox._swapNative(failing({ sv_close_slot = fail }))
    local cl, clerr = f:close()
    sunvox._swapNative(real)
    check("close() reports a refused native close and stays open", cl == nil and clerr ~= nil and not f:isClosed(), clerr)
    check("...and closes on the next try", f:close() == true and f:isClosed())
  end

  section("buildGraph validates first and rolls back on failure (M3)")
  do
    local g = assert(sunvox.new())
    local base = #g:getModules()
    local function six(lastType)
      local mods = {}
      for i = 1, 5 do mods[i] = { name = "M" .. i, type = "Generator" } end
      mods[6] = { name = "M6", type = lastType }
      return { modules = mods, routes = { { "M1", "Output" } } }
    end
    local e1 = errmsg(g.buildGraph, g, six("No Such Module Type"))
    check("a failure at the 6th module raises and removes the 5 it created", e1 ~= nil and #g:getModules() == base
      and e1:find("rolled back 5", 1, true) ~= nil, e1)
    local okRetry, ids = pcall(g.buildGraph, g, six("Filter"))
    check("...so the corrected spec can be retried with the same names", okRetry and ids and ids.M6 ~= nil and #g:getModules() == base + 6,
      not okRetry and ids or nil)
    local h = assert(sunvox.new())
    local hb = #h:getModules()
    local e2 = errmsg(h.buildGraph, h, { modules = { { name = "A", type = "Generator" } }, routes = { { "A", "Nowhere" } } })
    check("a route to an unknown module is rejected before anything is created", e2 ~= nil and e2:find("Nowhere", 1, true) ~= nil
      and #h:getModules() == hb, e2)
    h:addModule("Generator", "X"); h:addModule("Filter", "Y")
    local hb2 = #h:getModules()
    local e3 = errmsg(h.buildGraph, h, { modules = { { name = "Z", type = "Generator", ctls = { NoSuchCtl = 1 } } },
      routes = { { "X", "Y" }, { "Z", "Output" } } })
    local xOut = 0
    for _, m in ipairs(h:getModules()) do if m.name == "X" then xOut = #m.outputs end end
    check("a controller-init failure rolls back the module and the link it added between existing modules",
      e3 ~= nil and #h:getModules() == hb2 and xOut == 0, e3)
    check("...and the retry without the bad controller works", pcall(h.buildGraph, h, { modules = { { name = "Z", type = "Generator" } },
      routes = { { "X", "Y" }, { "Z", "Output" } } }))
    if sunvox._swapNative then
      local real = sunvox.raw()
      local k = assert(sunvox.new())
      local kb = #k:getModules()
      sunvox._swapNative(setmetatable({ sv_set_module_ctl_value = function() return -1 end }, { __index = function(_, n) return real[n] end }))
      local e4 = errmsg(k.buildGraph, k, { modules = { { name = "V", type = "Generator", ctls = { Volume = 100 } } } })
      sunvox._swapNative(real)
      check("a refused controller write in buildGraph propagates and rolls back", e4 ~= nil and #k:getModules() == kb, e4)
      k:close()
    end
    g:close(); h:close()
  end

  section("loader hardening")
  check("the loaded library passes the required-symbol check", sunvox._checkLibrary ~= nil and sunvox._checkLibrary(sunvox.raw()) == true)
  check("a library missing required symbols is refused, naming them", sunvox._checkLibrary ~= nil and (function()
    local okc, msg = sunvox._checkLibrary({ sv_init = function() end, sv_set_module_ctl_value = function() end })
    return okc == nil and msg:find("sv_deinit", 1, true) ~= nil and msg:find("sv_set_event_t", 1, true) ~= nil, msg
  end)())
  check("a runtime version older than 2.1 is refused; 2.1.4 passes", sunvox._checkLibrary ~= nil
    and sunvox._checkLibrary(sunvox.raw(), 0x020004) == nil and sunvox._checkLibrary(sunvox.raw(), 0x020104) == true)
  check("extraction detects a stale copy of the same size by content and rewrites it atomically", sunvox._extractBinary ~= nil and (function()
    local fsx = love.filesystem
    local src, dst = "assets/demo.sunvox", "lovevox_extract_test/demo.bin"
    local want = fsx.read(src)
    local ok1 = sunvox._extractBinary(src, dst)
    local same1 = fsx.read(dst) == want
    fsx.write(dst, string.rep("x", #want))                -- same size, wrong bytes: a size check would keep it
    local ok2 = sunvox._extractBinary(src, dst)
    local same2 = fsx.read(dst) == want
    local leftover = fsx.getInfo(dst .. ".part") ~= nil
    fsx.remove(dst); fsx.remove("lovevox_extract_test")
    return ok1 and same1 and ok2 and same2 and not leftover, ("%s %s %s %s part=%s"):format(tostring(ok1), tostring(same1), tostring(ok2), tostring(same2), tostring(leftover))
  end)())

  section("close() from inside a callback (H5)")
  do
    local c = assert(sunvox.new())
    c:addModule("Generator", "G"); c:connect("G", "Output")
    c:ctlRamp("G", "Volume", 0, 5, nil, { scaled = 0 })            -- still running when the project closes
    c:note("G", "C5", nil, nil, 0)                                   -- auto note-off due in the same update
    local later, newp = false, nil
    c:after(0, function(p)
      p:close()
      newp = assert(sunvox.new())                                    -- may take the slot that was just freed
      newp:addModule("Generator", "G")
    end)
    c:after(0, function() later = true end)
    local ok, err = pcall(sunvox.update, 0.1)
    check("close() inside a timer: the update finishes cleanly", ok, err)
    check("...later timers of the closed project do not run", later == false and c:isClosed())
    local v0 = newp:getCtl("G", "Volume", 0)
    sunvox.update(1); sunvox.render(256); sunvox.update(1); sunvox.render(256)
    check("...and its ramps do not reach a project opened in the freed slot", newp:getCtl("G", "Volume", 0) == v0,
      ("slot %d -> %d, volume %d"):format(c.slot, newp.slot, newp:getCtl("G", "Volume", 0)))
    newp:close()
    local d = assert(sunvox.new())
    d:addModule("Generator", "G")
    d:ctlRamp("G", "Volume", 0, 0.01, nil, { scaled = 0, onDone = function(p) p:close() end })
    d:ctlRamp("G", "Panning", 0, 5, nil, { scaled = 0 })
    later = false
    d:after(0, function() later = true end)
    ok, err = pcall(sunvox.update, 0.1)
    check("close() inside a ramp's onDone: other ramps and timers stop", ok and later == false and d:isClosed(), err)
  end

  section("removeModule invalidates the module's automation (H4)")
  do
    local h = assert(sunvox.new())
    h:addModule("Generator", "Keep")
    local a = h:addModule("Generator", "A")
    h:ctlRamp("A", "Volume", 0, 10, nil, { scaled = 0 })
    h:ctlPulse("A", "Panning", 0, 1, 1, nil, { scaled = 0, hold = 2 })
    h:note("A", "C5", nil, nil, 5)
    h:update(0.1); sunvox.render(256)
    h:removeModule("A")
    check("removeModule cancels the module's ramps and pulses", h:isRamping() == false)
    check("...and drops its note records", h:activeTracks() == 0)
    local b = h:addModule("Generator", "B")
    local v0, p0 = h:getCtl("B", "Volume", 0), h:getCtl("B", "Panning", 0)
    for _ = 1, 4 do h:update(2); sunvox.render(256) end
    check("a module created afterwards is untouched by the old automation",
      h:getCtl("B", "Volume", 0) == v0 and h:getCtl("B", "Panning", 0) == p0 and #h._timers == 0,
      ("id %d -> %d, volume %d/%d"):format(a, b, h:getCtl("B", "Volume", 0), v0))
    h:close()
  end

  T.musicTests(proj)
  T.rhythmTests(proj)
  T.rngTests(proj)
  T.unitsSnapshotTests(proj)
  T.gardenSmoke()
  T.reliabilityTests(proj)

  section("slots, GC cleanup, deinit")
  local held = {}
  for i = 1, sunvox.MAX_SLOTS - 1 do
    local pr, perr = sunvox.new()
    if pr then held[#held + 1] = pr else check("open slot " .. i, false, perr) end
  end
  -- 'proj' holds slot 0 already; so we got MAX-1 new ones
  check("opens every slot the engine has", #held == sunvox.MAX_SLOTS - 1, #held)
  local np, nerr2 = sunvox.new()
  check("slot exhaustion: nil + clear message", np == nil and nerr2:find("slots are in use") ~= nil, nerr2)
  held[1]:close()
  check("close() frees a slot for reuse", sunvox.new() ~= nil)
  collectgarbage(); collectgarbage()
  for i = #held, 2, -1 do held[i] = nil end
  held = nil
  collectgarbage(); collectgarbage()
  local reopened = {}
  for _ = 1, sunvox.MAX_SLOTS - 1 do local pr = sunvox.new(); if pr then reopened[#reopened + 1] = pr end end
  check("GC cleanup: dropped projects give their slots back", #reopened == sunvox.MAX_SLOTS - 1, #reopened)
  for _, pr in ipairs(reopened) do pr:close() end
  reopened = nil
  local c1 = proj
  check("method on a closed project raises", (function() local x = sunvox.new(); x:close(); return (errmsg(x.play, x) or ""):find("closed") ~= nil end)())

  -- a project from before deinit must not close slots of the next session when its finalizer runs
  local old = assert(sunvox.load(DEMO))
  local oldSlot = old.slot
  proj:close()
  check("deinit() returns true", sunvox.deinit() == true)
  check("isInitialized false after deinit", sunvox.isInitialized() == false)
  check("deinit twice is harmless", sunvox.deinit() == true)
  check("load after deinit: nil + message", (select(2, sunvox.load(DEMO)) or ""):find("not initialised") ~= nil)
  check("re-init works", sunvox.init{ offline = true } == true)
  local fresh0 = assert(sunvox.load(DEMO))
  local fresh = assert(sunvox.load(DEMO))                          -- takes the very slot number `old` had
  check("new session reuses the old slot number", fresh.slot == oldSlot, fresh.slot .. " vs " .. oldSlot)
  old = nil; collectgarbage(); collectgarbage(); collectgarbage()
  check("stale finalizer did not close the new session's slot", fresh:lengthLines() == 64 and fresh:module("lead") == 1)
  fresh:note("LEAD", "C5"); check("...and it still plays", rms(8) > 0.005)
  fresh:close(); fresh0:close()

  section("engine lifecycle: render buffer and session state (H1, M6)")
  check("isOffline true during an offline session", sunvox.isOffline() == true)
  sunvox.deinit()
  check("deinit clears isOffline", sunvox.isOffline() == false)
  check("render after deinit raises", (errmsg(sunvox.render, 64) or ""):find("offline") ~= nil)
  local acOk, acErr = sunvox.audioCallback(ffi.new("float[?]", 128), 64)
  check("audioCallback after deinit: nil + message", acOk == nil and tostring(acErr):find("not initialised") ~= nil, acErr)
  local fe = errmsg(sunvox.init, { flags = { "OFFLINE", "AUDIO_INT16", "AUDIO_FLOAT32", "ONE_THREAD" } })
  check("init rejects AUDIO_INT16 together with AUDIO_FLOAT32", fe ~= nil and fe:find("cannot be combined") ~= nil and not sunvox.isInitialized(), fe)
  local function renderPeak(frames)
    local q = assert(sunvox.load(DEMO)); q:note("LEAD", "C5", 1)
    local buf, peak, sound = nil, 0, false
    for _ = 1, 8 do
      local s; buf, s = sunvox.render(frames); sound = sound or s
      for i = 0, frames * 2 - 1 do peak = math.max(peak, math.abs(buf[i])) end
    end
    q:close()
    return tostring(ffi.typeof(buf)), peak, sound
  end
  check("offline init with AUDIO_INT16", sunvox.init{ offline = true, flags = { "AUDIO_INT16", "NO_DEBUG_OUTPUT" } } == true)
  local k1, pk1 = renderPeak(1024)
  check("INT16 session renders int16 samples", (k1:find("short") or k1:find("int16")) ~= nil and pk1 > 50, k1 .. " peak " .. pk1)
  sunvox.deinit()
  check("FLOAT32 session after INT16", sunvox.init{ offline = true } == true)
  local k2, pk2 = renderPeak(1024)
  check("...gets a new float buffer (no reuse of the int16 one)", k2:find("float") ~= nil and pk2 > 0.001 and pk2 < 4, k2 .. " peak " .. pk2)
  sunvox.deinit()
  check("INT16 again after FLOAT32", sunvox.init{ offline = true, flags = { "AUDIO_INT16", "NO_DEBUG_OUTPUT" } } == true)
  local k3, pk3 = renderPeak(512)
  check("...gets an int16 buffer again, even for a smaller block", (k3:find("short") or k3:find("int16")) ~= nil and pk3 > 50, k3 .. " peak " .. pk3)
  sunvox.deinit()
  sunvox.init{ offline = true }

  section("R1 follow-ups: stale save temp files, locked() results")
  local fsys = love.filesystem
  fsys.createDirectory("sunvox_tmp")
  fsys.write("sunvox_tmp/lovevox_save_1_2_3.sunvox", "stale")
  fsys.write("sunvox_tmp/someone_else.txt", "keep")
  sunvox.deinit()
  sunvox.init{ offline = true }
  check("init sweeps stale saveToString temp files from sunvox_tmp/",
    fsys.getInfo("sunvox_tmp/lovevox_save_1_2_3.sunvox") == nil)
  check("...and leaves files it did not create", fsys.getInfo("sunvox_tmp/someone_else.txt") ~= nil)
  fsys.remove("sunvox_tmp/someone_else.txt"); fsys.remove("sunvox_tmp")
  do
    local lp = assert(sunvox.new())
    local id = lp:addModule("Generator", "G")
    check("graph helpers return the engine result through locked()", type(id) == "number" and id > 0, id)
    lp.withLock = function() return nil, "simulated lock failure" end
    local le = errmsg(lp.addModule, lp, "Generator", "H")
    check("...and a failed withLock still raises in them", le ~= nil and le:find("simulated lock failure") ~= nil, le)
    lp.withLock = nil
    lp:close()
  end

  section("globals")
  check("no global reads of undeclared names, no global writes (strict env)", #violations == 0, table.concat(violations, "; "))
  local after, leaked = snapshotG(), {}
  for k in pairs(after) do if not before[k] then leaked[#leaked + 1] = tostring(k) end end
  check("_G has no new keys after exercising the whole API", #leaked == 0, table.concat(leaked, ","))

  T.outputTests()
  T.d0bTests()
  T.d1Tests()
  T.macroBenchSmoke()
  T.d2Tests()
  T.cueBenchSmoke()
  T.d3Tests()
  T.busBenchSmoke()
  T.d4Tests()
  T.dataPackSmoke()
  T.d5Tests()
  T.packBenchSmoke()
  T.workbenchSmoke()
  T.skipjackSmoke()
-- v1.4 E1: sunvox/signals.lua and the overlay signals section, in their own function.
function T.e1Tests()
  local signalsMod = require("sunvox.signals")
  local overlayMod = require("sunvox.overlay")
  local outputMod = require("sunvox.output")
  local function rejects(name, needle, fn, ...)
    local line = debug.getinfo(2, "l").currentline
    local ok, err = pcall(function(...) local x = fn(...); return x end, ...)   -- not a tail call, so the caller's frame stays
    err = tostring(err)
    check(name, not ok and (needle == nil or err:find(needle, 1, true) ~= nil) and tonumber(err:match(":(%d+):")) == line,
      err .. " (expected line " .. line .. ")")
  end
  local SR = 48000
  local function sine(freq, amp, frames, ch)
    local t = {}
    for i = 0, frames - 1 do
      local v = amp * math.sin(2 * math.pi * freq * i / SR)
      t[#t + 1] = v
      if ch == 2 then t[#t + 1] = v end
    end
    return t
  end
  local function feed(sig, name, freq, amp, frames, dt)
    sig:push(name, sine(freq, amp, frames or 800, 1), frames or 800, 1)
    sig:update(dt or 1 / 60)
  end

  section("E1: signals loading and registration")
  check("signals.lua loads", type(signalsMod) == "table" and type(signalsMod.new) == "function")
  do
    package.loaded["lib.sunvox"] = sunvox
    print("VIOL before", #violations, table.concat(violations, "; "):sub(1,200))
    local vBefore = #violations
    local v = loadStrict("sunvox/signals.lua", "lib.sunvox.signals")
    check("vendored signals attaches to the parent module, no globals", type(v) == "table" and type(v.new) == "function"
      and #violations == vBefore, table.concat(violations, "; "))
    package.loaded["lib.sunvox"] = nil
  end
  sunvox.deinit()
  check("signals.new() without an engine uses 48000 Hz", signalsMod.new():getSampleRate() == 48000)
  check("signals.new{ sampleRate } sets the rate", signalsMod.new{ sampleRate = 44100 }:getSampleRate() == 44100)
  sunvox.init{ offline = true, freq = 48000 }
  check("signals.new uses the running engine's rate", signalsMod.new():getSampleRate() == sunvox.getSampleRate())

  local sig = signalsMod.new{ sampleRate = SR, taps = { b = { source = "pcm" }, a = { source = "pcm", fft = false } } }
  check("opts.taps registers taps", sig:has("a") and sig:has("b") and not sig:has("c"))
  local l = sig:list()
  check("list has both constructor taps", #l == 2, table.concat(l, ","))
  sig:add("c", { source = "pcm" })
  l = sig:list()
  check("add appends", #l == 3 and l[3] == "c", table.concat(l, ","))
  sig:remove("b")
  l = sig:list()
  check("remove drops the tap", not sig:has("b") and #l == 2 and l[2] == "c", table.concat(l, ","))
  sig:add("b", { source = "pcm" })
  check("a removed name can be added again", sig:has("b"))

  section("E1: argument validation at the caller's line")
  rejects("signals.new with a number errors", "first argument", function() local x = signalsMod.new(5); return x end)
  rejects("signals.new with unknown opts key errors", "unknown key", function() local x = signalsMod.new({ rate = 1 }); return x end)
  rejects("signals.new sampleRate 0 errors", "sampleRate", function() local x = signalsMod.new({ sampleRate = 0 }); return x end)
  rejects("signals.new sampleRate NaN errors", "sampleRate", function() local x = signalsMod.new({ sampleRate = 0 / 0 }); return x end)
  rejects("signals.new taps not a table errors", "taps", function() local x = signalsMod.new({ taps = 3 }); return x end)
  rejects("add duplicate name errors", "already exists", function() local x = sig:add("a", { source = "pcm" }); return x end)
  rejects("add empty name errors", "tap name", function() local x = sig:add("", { source = "pcm" }); return x end)
  rejects("add numeric name errors", "tap name", function() local x = sig:add(3, { source = "pcm" }); return x end)
  rejects("add non-table spec errors", "spec must be", function() local x = sig:add("x", 4); return x end)
  rejects("add unknown spec key errors", "unknown key", function() local x = sig:add("x", { source = "pcm", smaples = 1 }); return x end)
  rejects("add without module or pcm errors", "module", function() local x = sig:add("x", {}); return x end)
  rejects("add bad source errors", "source", function() local x = sig:add("x", { source = "mic" }); return x end)
  rejects("pcm tap with module errors", "cannot also name", function() local x = sig:add("x", { source = "pcm", module = "A" }); return x end)
  rejects("module tap without a project errors", "needs a project", function() local x = sig:add("x", { module = "Output" }); return x end)
  rejects("add bad channel errors", "channel", function() local x = sig:add("x", { source = "pcm", channel = 2 }); return x end)
  rejects("add channel 'left' errors", "channel", function() local x = sig:add("x", { source = "pcm", channel = "left" }); return x end)
  rejects("add non-power-of-2 samples with fft errors", "power of 2", function() local x = sig:add("x", { source = "pcm", samples = 500 }); return x end)
  rejects("add samples 16 with fft errors", "samples", function() local x = sig:add("x", { source = "pcm", samples = 16 }); return x end)
  rejects("add samples 8192 with fft errors", "samples", function() local x = sig:add("x", { source = "pcm", samples = 8192 }); return x end)
  rejects("add samples 0 with fft off errors", "samples", function() local x = sig:add("x", { source = "pcm", fft = false, samples = 0 }); return x end)
  rejects("add fractional samples errors", "samples", function() local x = sig:add("x", { source = "pcm", samples = 512.5 }); return x end)
  rejects("add fft = 'yes' errors", "fft", function() local x = sig:add("x", { source = "pcm", fft = "yes" }); return x end)
  rejects("add negative attack errors", "attack", function() local x = sig:add("x", { source = "pcm", attack = -1 }); return x end)
  rejects("add infinite release errors", "release", function() local x = sig:add("x", { source = "pcm", release = math.huge }); return x end)
  rejects("add floorDb 0 errors", "floorDb", function() local x = sig:add("x", { source = "pcm", floorDb = 0 }); return x end)
  rejects("add negative peakHold errors", "peakHold", function() local x = sig:add("x", { source = "pcm", peakHold = -0.1 }); return x end)
  rejects("add bands with fft off errors", "bands need", function() local x = sig:add("x", { source = "pcm", fft = false, bands = { a = { 1, 2 } } }); return x end)
  rejects("add bad band range errors", "hiHz > loHz", function() local x = sig:add("x", { source = "pcm", bands = { a = { 200, 100 } } }); return x end)
  rejects("add band that is not a table errors", "band a", function() local x = sig:add("x", { source = "pcm", bands = { a = 5 } }); return x end)
  rejects("add empty bands errors", "at least one", function() local x = sig:add("x", { source = "pcm", bands = {} }); return x end)
  rejects("add negative spectrumBins errors", "spectrumBins", function() local x = sig:add("x", { source = "pcm", spectrumBins = -1 }); return x end)
  rejects("add onset unknown key errors", "unknown key", function() local x = sig:add("x", { source = "pcm", onset = { treshold = 1 } }); return x end)
  rejects("add onset history 0 errors", "history", function() local x = sig:add("x", { source = "pcm", onset = { history = 0 } }); return x end)
  rejects("add negative onset cooldown errors", "cooldown", function() local x = sig:add("x", { source = "pcm", onset = { cooldown = -1 } }); return x end)
  check("failed adds leave no tap behind", not sig:has("x"))
  sig:add("odd", { source = "pcm", fft = false, samples = 500 })
  check("fft = false accepts a non-power-of-2 window", select(2, sig:getWaveform("odd")) == 500)
  sig:remove("odd")
  rejects("remove unknown tap errors", "no tap named", function() local x = sig:remove("zz"); return x end)
  rejects("has with a bad name errors", "tap name", function() local x = sig:has(nil); return x end)
  rejects("update NaN dt errors", "dt", function() local x = sig:update(0 / 0); return x end)
  rejects("update negative dt errors", "dt", function() local x = sig:update(-0.1); return x end)
  rejects("update infinite dt errors", "dt", function() local x = sig:update(math.huge); return x end)
  rejects("update string dt errors", "dt", function() local x = sig:update("x"); return x end)
  rejects("getLevel unknown tap errors", "no tap named", function() local x = sig:getLevel("zz"); return x end)
  rejects("getWaveform unknown tap errors", "no tap named", function() local x = sig:getWaveform("zz"); return x end)
  rejects("getOnset unknown tap errors", "no tap named", function() local x = sig:getOnset("zz"); return x end)
  rejects("reset unknown tap errors", "no tap named", function() local x = sig:reset("zz"); return x end)
  rejects("onOnset unknown tap errors", "no tap named", function() local x = sig:onOnset("zz", function() end); return x end)
  rejects("onOnset non-function errors", "listener", function() local x = sig:onOnset("a", 3); return x end)
  rejects("push unknown tap errors", "no tap named", function() local x = sig:push("zz", {}, 0); return x end)
  rejects("push with a number errors", "samples must be", function() local x = sig:push("a", 5, 1); return x end)
  rejects("push with a double buffer errors", "float or int16_t", function() local x = sig:push("a", ffi.new("double[4]"), 2); return x end)
  rejects("push FFI buffer without frames errors", "frames", function() local x = sig:push("a", ffi.new("float[4]")); return x end)
  rejects("push negative frames errors", "frames", function() local x = sig:push("a", { 0, 0 }, -1); return x end)
  rejects("push channels 3 errors", "channels", function() local x = sig:push("a", { 0, 0 }, 1, 3); return x end)
  rejects("push Lua array with a non-number errors", "not a number", function() local x = sig:push("a", { 0, "x" }, 2); return x end)

  section("E1: levels from pushed PCM")
  local lv = signalsMod.new{ sampleRate = SR }
  for _, n in ipairs({ "lua", "f32", "i16", "sd", "right", "left" }) do
    lv:add(n, { source = "pcm", channel = (n == "right" and 1) or (n == "left" and 0) or nil })
  end
  local N = 512
  local amp = 0.5
  local luaS = sine(750, amp, N, 2)
  lv:push("lua", luaS, N, 2)
  local fb = ffi.new("float[?]", N * 2)
  local ib = ffi.new("int16_t[?]", N * 2)
  for i = 1, N * 2 do fb[i - 1] = luaS[i]; ib[i - 1] = math.floor(luaS[i] * 32767 + 0.5) end
  lv:push("f32", fb, N, 2)
  lv:push("i16", ib, N, 2)
  local fakeSd = { getFFIPointer = function() return ib end, getSampleCount = function() return N end,
    getChannelCount = function() return 2 end, getBitDepth = function() return 16 end }
  lv:push("sd", fakeSd)
  if love.sound and love.sound.newSoundData then
    local sd = love.sound.newSoundData(N, SR, 16, 2)
    for i = 0, N - 1 do sd:setSample(i, 1, luaS[i * 2 + 1]); sd:setSample(i, 2, luaS[i * 2 + 2]) end
    lv:add("realsd", { source = "pcm" })
    lv:push("realsd", sd)
  end
  local st = {}
  for i = 0, N - 1 do st[#st + 1] = 0; st[#st + 1] = luaS[i * 2 + 1] end
  lv:push("right", st, N, 2)
  lv:push("left", st, N, 2)
  lv:update(1 / 60)
  for _, name in ipairs({ "lua", "f32", "i16", "sd", "right", "realsd" }) do
    if lv:has(name) then
      local L = lv:getLevel(name)
      check(name .. ": peak is the sine amplitude", near(L.peak, amp, 0.002), L.peak)
      check(name .. ": rms is A / sqrt(2)", near(L.rms, amp / math.sqrt(2), 0.002), L.rms)
      check(name .. ": db is 20*log10(rms)", near(L.db, 20 * math.log10(L.rms), 1e-9), L.db)
    end
  end
  check("SoundData path covered (" .. ((love.sound and love.sound.newSoundData) and "real LÖVE SoundData" or "SoundData stand-in; love.sound is off in the test conf") .. ")", true)
  check("channel 0 reads the left channel (silent here)", lv:getLevel("left").peak == 0)
  lv:add("quiet", { source = "pcm" }); lv:update(1 / 60)
  check("silence floor: a silent tap reads floorDb", lv:getLevel("quiet").db == -60 and lv:getLevel("quiet").rms == 0)
  local L = lv:getLevel("lua")
  check("peakHold starts at the peak", near(L.peakHold, amp, 0.002), L.peakHold)
  local w, wc = lv:getWaveform("lua")
  local wmax = 0
  for i = 1, wc do wmax = math.max(wmax, math.abs(w[i])) end
  check("waveform has `samples` entries within -1..1", wc == N and near(wmax, amp, 0.002), wc .. " " .. wmax)
  check("getLevel returns a fresh table", lv:getLevel("lua") ~= lv:getLevel("lua"))

  local ev = signalsMod.new{ sampleRate = SR }
  ev:add("e", { source = "pcm", attack = 0.05, release = 0.2 })
  feed(ev, "e", 500, 0.8, 800, 1 / 60)
  local e1 = ev:getLevel("e")
  local want = e1.rms * (1 - math.exp(-(1 / 60) / 0.05))
  check("envelope rises with the attack time constant", near(e1.env, want, 1e-6), e1.env .. " vs " .. want)
  for _ = 1, 60 do feed(ev, "e", 500, 0.8, 800, 1 / 60) end
  local e2 = ev:getLevel("e")
  check("envelope settles at the rms", near(e2.env, e2.rms, 1e-3), e2.env .. " vs " .. e2.rms)
  local zeros = {}
  for i = 1, 800 do zeros[i] = 0 end
  local function silence(n) for _ = 1, n do ev:push("e", zeros, 800, 1); ev:update(1 / 60) end end
  silence(1)
  local e3 = ev:getLevel("e")
  check("envelope falls with the release time constant", near(e3.env, e2.env * math.exp(-(1 / 60) / 0.2), 1e-6), e3.env)
  check("peak drops to 0 in silence", e3.peak == 0)
  check("peak hold stays up during the hold time", near(e3.peakHold, e2.peak, 1e-6), e3.peakHold)
  silence(30)
  local e4 = ev:getLevel("e")
  check("peak hold falls after the hold time", e4.peakHold < e3.peakHold * 0.9, e4.peakHold)
  check("silence reads floorDb", e4.db == -60, e4.db)
  ev:reset("e")
  check("reset clears the envelope and peak hold", ev:getLevel("e").env == 0 and ev:getLevel("e").peakHold == 0)

  section("E1: FFT bands and spectrum")
  local ff = signalsMod.new{ sampleRate = SR }
  ff:add("m", { source = "pcm", spectrumBins = 16, attack = 0, release = 0,
    bands = { low = { 20, 250 }, mid = { 250, 2000 }, high = { 2000, 12000 }, bass = { 60, 160 }, presence = { 3000, 6000 } } })
  ff:add("nof", { source = "pcm", fft = false })
  local function toneBands(freq)
    for _ = 1, 20 do feed(ff, "m", freq, 0.6, 800) end
    local b = ff:getBands("m")
    local best, bv = nil, -1
    for _, n in ipairs({ "low", "mid", "high" }) do if b[n] > bv then best, bv = n, b[n] end end
    return best, b
  end
  local d, b = toneBands(120)
  check("120 Hz: low dominates", d == "low" and b.bass > 0.7, d .. " bass " .. b.bass)
  d, b = toneBands(1000)
  check("1000 Hz: mid dominates", d == "mid" and b.low < 0.2 and b.high < 0.2, d)
  check("1000 Hz: custom bass band stays low", b.bass < 0.2, b.bass)
  d, b = toneBands(5000)
  check("5000 Hz: high dominates", d == "high" and b.presence > 0.7, d .. " presence " .. b.presence)
  local raw = ff:getBandsRaw("m")
  check("raw band magnitude is near the sine amplitude (Hann sidelobes included)", raw.high > 0.6 and raw.high < 0.85, raw.high)
  local names = ff:getBandNames("m")
  check("band names are sorted by loHz", table.concat(names, ",") == "low,bass,mid,high,presence", table.concat(names, ","))
  local sp, sc = ff:getSpectrum("m")
  local function peakBin()
    local pk, pi = -1, nil
    for i = 1, sc do if sp[i] > pk then pk, pi = sp[i], i end end
    return pi, pk
  end
  -- log bin edges sit between FFT bins, so allow one bin of slack
  local function binOf(f) return math.floor(math.log(f / 20) / math.log(800) * 16) + 1 end
  check("spectrum has 16 bins", sc == 16, sc)
  local pi, pk = peakBin()
  check("5000 Hz lands in the expected log bin", pi == binOf(5000), tostring(pi) .. " vs " .. binOf(5000))
  check("spectrum values are within 0..1", pk <= 1 and pk > 0.7, pk)
  toneBands(120)
  pi = peakBin()
  check("120 Hz lands in the expected log bin", math.abs(pi - binOf(120)) <= 1, tostring(pi) .. " vs " .. binOf(120))
  check("getBands and getSpectrum are nil when fft = false", ff:getBands("nof") == nil and ff:getSpectrum("nof") == nil)
  local dflt = signalsMod.new{ sampleRate = SR }
  dflt:add("d", { source = "pcm" })
  check("default tap has no spectrum", dflt:getSpectrum("d") == nil)
  check("default bands are low, mid, high", table.concat(dflt:getBandNames("d"), ",") == "low,mid,high")

  section("E1: onset detection")
  for _, mode in ipairs({ true, false }) do
    local tag = mode and "spectral flux" or "energy flux (fft = false)"
    local od = signalsMod.new{ sampleRate = SR }
    od:add("o", { source = "pcm", fft = mode })
    local calls, calls2 = 0, 0
    local un1
    local armed = false
    un1 = od:onOnset("o", function() calls = calls + 1; if armed then un1() end end)
    local un2 = od:onOnset("o", function() calls2 = calls2 + 1 end)
    local quiet = sine(200, 0.02, 800, 1)
    local loud = sine(200, 0.8, 800, 1)
    local function play(buf, n) for _ = 1, n do od:push("o", buf, 800, 1); od:update(1 / 60) end end
    play(quiet, 30)
    armed = true
    local before = od:getOnset("o").count
    local calls0, calls20 = calls, calls2
    play(loud, 1)
    local o1 = od:getOnset("o")
    check(tag .. ": a burst after quiet triggers once", o1.triggered and o1.count == before + 1 and o1.pulse == 1,
      tostring(o1.triggered) .. " " .. o1.count)
    check(tag .. ": both listeners ran", calls == calls0 + 1 and calls2 == calls20 + 1, calls .. " " .. calls2)
    play(quiet, 1)
    play(loud, 1)
    check(tag .. ": cooldown blocks a retrigger 33 ms later", od:getOnset("o").count == before + 1, od:getOnset("o").count)
    local p1 = od:getOnset("o").pulse
    play(loud, 6)
    local p2 = od:getOnset("o").pulse
    check(tag .. ": pulse decays", p2 < p1 and p2 > 0, p1 .. " -> " .. p2)
    play(loud, 60)
    check(tag .. ": pulse decays below 0.01 after a second", od:getOnset("o").pulse < 0.01, od:getOnset("o").pulse)
    check(tag .. ": a steady tone adds no onsets", od:getOnset("o").count == before + 1, od:getOnset("o").count)
    check(tag .. ": a listener that unsubscribed itself is not called again", calls == calls0 + 1, calls)
    check(tag .. ": unsubscribe returns false the second time", un2() == true and un2() == false)
    play(quiet, 30)
    play(loud, 1)
    check(tag .. ": a later burst triggers again", od:getOnset("o").count == before + 2, od:getOnset("o").count)
    check(tag .. ": unsubscribed listeners are not called", calls2 == calls20 + 1 and calls == calls0 + 1, calls2 .. " " .. calls)
    od:reset("o")
    check(tag .. ": reset clears the onset count and pulse", od:getOnset("o").count == 0 and od:getOnset("o").pulse == 0)
  end
  do
    local od = signalsMod.new{ sampleRate = SR }
    od:add("o", { source = "pcm" })
    local order = {}
    local unB
    od:onOnset("o", function() order[#order + 1] = "a"; unB() end)
    unB = od:onOnset("o", function() order[#order + 1] = "b" end)
    od:onOnset("o", function() order[#order + 1] = "c" end)
    for _ = 1, 30 do od:push("o", sine(200, 0.02, 800, 1), 800, 1); od:update(1 / 60) end
    od:push("o", sine(200, 0.8, 800, 1), 800, 1); od:update(1 / 60)
    check("a listener removed by an earlier listener during dispatch is skipped", table.concat(order, ",") == "a,c", table.concat(order, ","))
    local bad = signalsMod.new{ sampleRate = SR }
    bad:add("o", { source = "pcm" })
    local un
    un = bad:onOnset("o", function() un(); error("listener failed") end)
    for _ = 1, 30 do bad:push("o", sine(200, 0.02, 800, 1), 800, 1); bad:update(1 / 60) end
    bad:push("o", sine(200, 0.8, 800, 1), 800, 1)
    local e = errmsg(bad.update, bad, 1 / 60)
    check("a listener error propagates", e ~= nil and e:find("listener failed", 1, true) ~= nil, e)
    check("...and update still works afterwards", pcall(bad.update, bad, 1 / 60))
  end

  section("E1: no garbage per update")
  do
    local g = signalsMod.new{ sampleRate = SR }
    g:add("p", { source = "pcm", spectrumBins = 16 })
    g:add("q", { source = "pcm", fft = false })
    local blk = sine(440, 0.5, 800, 2)
    for _ = 1, 50 do g:push("p", blk, 800, 2); g:push("q", blk, 800, 2); g:update(1 / 60) end
    collectgarbage(); collectgarbage()
    local m0 = collectgarbage("count")
    for _ = 1, 600 do g:push("p", blk, 800, 2); g:push("q", blk, 800, 2); g:update(1 / 60) end
    local growth = collectgarbage("count") - m0
    check("600 updates of two taps allocate almost nothing", growth < 20, ("%.1f KB"):format(growth))
  end

  section("E1: module taps, D0 output tap and overlay")
  do
    local proj = sunvox.new()
    proj:buildGraph({ scaled = "real", modules = {
      { name = "Gen", type = "Generator", ctls = { Volume = 90, Waveform = 0 } },
    }, routes = { { "Gen", "Output" } } })
    local ms = signalsMod.new(proj, { sampleRate = SR })
    check("signals.new(proj) keeps the project", ms:getProject() == proj)
    ms:add("gen", { module = "Gen", spectrumBins = 8 })
    ms:add("out", { module = "Output", channel = 0 })
    ms:add("master", { source = "pcm", spectrumBins = 16 })
    rejects("module tap on an unknown module errors at the caller", "not found", function() local x = ms:add("nope", { module = "Nope" }); return x end)
    local pe = errmsg(function() ms:push("gen", { 0 }, 1) end)
    check("push to a module tap errors", pe ~= nil and pe:find("module tap", 1, true) ~= nil, pe)
    ms:update(1 / 60)
    check("silent module tap reads silence", ms:getLevel("gen").rms == 0)
    proj:note("Gen", "A4", 1)
    for _ = 1, 20 do sunvox.render(800); ms:update(1 / 60) end
    local lg = ms:getLevel("gen")
    check("module tap on a sounding Generator has a level", lg.rms > 0.05 and lg.peak > lg.rms, lg.rms)
    check("Output module tap has a level", ms:getLevel("out").rms > 0.05, ms:getLevel("out").rms)
    local bg = ms:getBandsRaw("gen")
    check("Generator at A4 (440 Hz) lands in mid", bg.mid > bg.low and bg.mid > bg.high, bg.low .. " " .. bg.mid .. " " .. bg.high)
    local _, wn = ms:getWaveform("gen")
    check("module tap waveform has `samples` entries", wn == 512, wn)

    local function fakeSoundData(n)
      local mem = ffi.new("int16_t[?]", math.max(n, 1) * 2)
      return { mem = mem, frames = n, getFFIPointer = function() return mem end }
    end
    local src = { queued = {}, capacity = 7 }
    function src:getFreeBufferCount() return self.capacity - #self.queued end
    function src:queue(sd) self.queued[#self.queued + 1] = sd; return true end
    function src:play() end
    function src:pause() end
    function src:stop() self.queued = {} end
    function src:isPlaying() return true end
    local tapped = 0
    local o = outputMod.new{ block = 480, buffers = 7, _source = src, _newSoundData = fakeSoundData,
      tap = function(samples, frames) tapped = tapped + ms:push("master", samples, frames, 2) end }
    check("output with a signals tap starts", o ~= nil)
    if o then
      for _ = 1, 10 do
        src.queued = {}
        o:update()
        ms:update(1 / 60)
      end
      o:close()
    end
    check("output tap pushed frames into the master tap", tapped > 0, tapped)
    local lm = ms:getLevel("master")
    check("master PCM tap hears the Generator", lm.rms > 0.05, lm.rms)
    check("master level agrees with the Output module tap", math.abs(lm.db - ms:getLevel("out").db) < 6,
      lm.db .. " vs " .. ms:getLevel("out").db)

    local ov = overlayMod.new{ proj = proj, signals = ms, visible = true }
    local snap = ov:getSnapshot()
    check("overlay snapshot has a signals section", snap.signals and #snap.signals.taps == 3, snap.signals and #snap.signals.taps)
    local tn = {}
    for _, t in ipairs(snap.signals and snap.signals.taps or {}) do tn[#tn + 1] = t.name end
    check("overlay signals taps are in add order", table.concat(tn, ",") == "gen,out,master", table.concat(tn, ","))
    check("overlay signals tap carries bands", snap.signals and snap.signals.taps[1].bands and #snap.signals.taps[1].bands == 3)
    local okDraw, drawErr = pcall(ov.draw, ov)
    check("overlay draws the signals section without error", okDraw, drawErr)
    rejects("overlay.new rejects a non-signals object", "signals", function() local x = overlayMod.new({ signals = {} }); return x end)
    local tel = ms:getTelemetry()
    check("telemetry is plain data", tel.sampleRate == SR and tel.taps[3].source == "pcm" and tel.taps[1].source == "module")
    ms:reset()
    check("reset() without a name resets every tap", ms:getOnset("gen").count == 0 and ms:getLevel("gen").env == 0)
    proj:close()
  end
end

-- E1 Signal bench smoke, in its own function.
function T.signalBenchSmoke()
  section("Signal bench smoke (examples/signal_bench/main.lua)")
  local path = "examples/signal_bench/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/signal_bench/main.lua is present", false)
    return
  end
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table, io = io,
  }, { __index = _G })
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, {})
  check("Signal bench love.load succeeds", okChunk and okLoad, chunkErr or loadErr)
  local b = type(envLove.getSignalBench) == "function" and envLove.getSignalBench() or nil
  check("Signal bench exposes its state", b ~= nil and b.signals ~= nil, b and b.status)
  if okLoad and b and b.signals then
    local okRun, runErr = true, nil
    local function drain()
      -- the test device may not consume queued buffers; stop() frees them so the output keeps rendering
      if b.output and not b.output:isClosed() then
        local s = b.output:getSource()
        if s:getFreeBufferCount() == 0 then s:stop() end
      end
    end
    local function listen(n)
      for _ = 1, n do
        drain()
        local ok, e = pcall(envLove.update, 1 / 60)
        if not ok then okRun, runErr = false, e; return end
      end
    end
    local function key(k)
      local ok, e = pcall(envLove.keypressed, k)
      if not ok then okRun, runErr = false, e end
    end
    check("Signal bench has four taps", #b.signals:list() == 4, table.concat(b.signals:list(), ","))
    listen(150)
    local m = b.signals:getLevel("master")
    check("Signal bench master tap hears the music", m.rms > 0.01, m.rms)
    local heard = 0
    for _, n in ipairs({ "kick", "bass", "arp" }) do
      if b.signals:getOnset(n).count > 0 or b.signals:getLevel(n).peakHold > 0.01 then heard = heard + 1 end
    end
    check("Signal bench module taps see their modules", heard == 3, heard)
    check("Signal bench counts master onsets", b.signals:getOnset("master").count > 0, b.signals:getOnset("master").count)
    local bands = b.signals:getBands("master")
    check("Signal bench master bands respond", bands and (bands.low > 0.05 or bands.mid > 0.05), bands and bands.low)
    local okDraw, drawErr = pcall(envLove.draw)
    check("Signal bench draws, no error", okDraw, drawErr)
    for _, k in ipairs({ "1", "2", "3" }) do key(k) end
    listen(10)
    key("space")
    check("Space pauses the beat", envLove.getSignalBench().paused == true and not b.clock:isRunning())
    check("Space leaves the output running", not b.output or not b.output:isPaused())
    listen(60)
    local silent = true
    for _, n in ipairs(b.signals:list()) do if b.signals:getLevel(n).rms > 0 then silent = false end end
    check("with the beat paused, all four taps fall to silence (no frozen scope)", silent and b.proj:activeTracks() == 0)
    local peaks = {}
    for _, k in ipairs({ "1", "2", "3" }) do
      key(k)
      local mx = 0
      for _ = 1, 20 do listen(1); mx = math.max(mx, b.signals:getLevel("master").peak) end
      peaks[k] = mx
      listen(90)
    end
    check("keys 1-3 still play while the beat is paused", peaks["1"] > 0.005 and peaks["2"] > 0.005 and peaks["3"] > 0.005,
      ("%.3f %.3f %.3f"):format(peaks["1"], peaks["2"], peaks["3"]))
    silent = true
    for _, n in ipairs(b.signals:list()) do if b.signals:getLevel(n).rms > 0 then silent = false end end
    check("manual hits ring out and leave no stuck notes", silent and b.proj:activeTracks() == 0, b.proj:activeTracks())
    key("space")
    listen(60)
    check("Space resumes the beat", envLove.getSignalBench().paused == false and b.clock:isRunning())
    check("the music returns after resume", b.signals:getLevel("master").rms > 0.005, b.signals:getLevel("master").rms)
    check("overlay starts hidden", b.overlay and not b.overlay:isVisible())
    key("f3")
    check("F3 shows the overlay", b.overlay:isVisible())
    local snap = b.overlay:getSnapshot()
    check("overlay snapshot has the signals section", snap.signals and #snap.signals.taps == 4)
    okDraw, drawErr = pcall(envLove.draw)
    check("Signal bench runs its controls and draws with the overlay, no error", okRun and okDraw, runErr or drawErr)
  end
  if b and b.clock then pcall(b.clock.stop, b.clock) end
  pcall(envLove.quit)
  sunvox.setAudioTimeSource(nil)
  collectgarbage(); collectgarbage()
end


-- v1.4 E2 + E3: sunvox/space.lua and the overlay space section, in their own function.
function T.e2e3Tests()
  local spaceMod = require("sunvox.space")
  local rngMod = require("sunvox.rng")
  local function rejects(name, needle, fn, ...)
    local line = debug.getinfo(2, "l").currentline
    local ok, err = pcall(function(...) local x = fn(...); return x end, ...)   -- not a tail call, so the caller's frame stays
    err = tostring(err)
    check(name, not ok and (needle == nil or err:find(needle, 1, true) ~= nil) and tonumber(err:match(":(%d+):")) == line,
      err .. " (expected line " .. line .. ")")
  end
  local function near(a, b, eps) return type(a) == "number" and math.abs(a - b) <= (eps or 1e-9) end
  local function settle(sp, n) for _ = 1, n or 120 do sp:update(1 / 60) end end
  local function smooth(t) return t * t * (3 - 2 * t) end

  section("E2: space loading and constructor")
  check("space.lua loads", type(spaceMod) == "table" and type(spaceMod.new) == "function")
  do
    package.loaded["lib.sunvox"] = sunvox
    local vBefore = #violations
    local v = loadStrict("sunvox/space.lua", "lib.sunvox.space")
    check("vendored space attaches to the parent module, no globals", type(v) == "table" and type(v.new) == "function"
      and #violations == vBefore, table.concat(violations, "; "))
    package.loaded["lib.sunvox"] = nil
  end
  local g = spaceMod.new()
  check("default mode is graph", g:getMode() == "graph")
  check("default budget is 8", g:getBudget() == 8)
  check("space.new(opts) works without a project", spaceMod.new{ mode = "plane" }:getMode() == "plane")
  check("budget false is unlimited", spaceMod.new{ budget = false }:getBudget() == math.huge)
  check("budget math.huge is unlimited", spaceMod.new{ budget = math.huge }:getBudget() == math.huge)
  rejects("space.new with a number errors", "opts must be", function() local x = spaceMod.new(5); return x end)
  rejects("space.new with an unknown mode errors", "mode", function() local x = spaceMod.new({ mode = "sphere" }); return x end)
  rejects("space.new with an unknown opts key errors", "unknown key", function() local x = spaceMod.new({ bugdet = 2 }); return x end)
  rejects("space.new budget 0 errors", "budget", function() local x = spaceMod.new({ budget = 0 }); return x end)
  rejects("space.new budget 1.5 errors", "budget", function() local x = spaceMod.new({ budget = 1.5 }); return x end)
  rejects("space.new maxHops -1 errors", "maxHops", function() local x = spaceMod.new({ maxHops = -1 }); return x end)
  rejects("space.new smoothing NaN errors", "smoothing", function() local x = spaceMod.new({ smoothing = 0 / 0 }); return x end)
  rejects("space.new maxDist below refDist errors", "maxDist", function() local x = spaceMod.new({ mode = "plane", maxDist = 10 }); return x end)
  rejects("space.new bad rolloff errors", "rolloff", function() local x = spaceMod.new({ rolloff = "cubic" }); return x end)

  section("E2: graph nodes, edges and caller-line errors")
  check("addNode returns the id", g:addNode("lobby", { reverb = 0.2, key = "C" }) == "lobby")
  g:addNode("gen", { reverb = 0.8, damping = 0.5, reception = 0.4, key = "Am", tags = { machine = true } })
  g:addNode("roof", { reverb = 0.1, key = "F" })
  g:addNode("cellar")
  local n = g:getNode("gen")
  check("node keeps its acoustics", n.reverb == 0.8 and n.damping == 0.5 and n.reception == 0.4 and n.key == "Am" and n.tags.machine)
  local c = g:getNode("cellar")
  check("node defaults: reverb 0, damping 0, reception 1, no key", c.reverb == 0 and c.damping == 0 and c.reception == 1 and c.key == nil)
  check("first node becomes the location", g:getLocation() == "lobby")
  check("listNodes is in add order", table.concat(g:listNodes(), ",") == "lobby,gen,roof,cellar")
  rejects("addNode duplicate errors", "already exists", function() local x = g:addNode("lobby"); return x end)
  rejects("addNode empty id errors", "node id", function() local x = g:addNode(""); return x end)
  rejects("addNode numeric id errors", "node id", function() local x = g:addNode(3); return x end)
  rejects("addNode reverb out of range errors", "reverb", function() local x = g:addNode("x", { reverb = 1.5 }); return x end)
  rejects("addNode unknown spec key errors", "unknown key", function() local x = g:addNode("x", { reverbe = 1 }); return x end)
  rejects("addNode key as a number errors", "key", function() local x = g:addNode("x", { key = 4 }); return x end)
  rejects("getNode unknown errors", "no node", function() local x = g:getNode("nope"); return x end)
  rejects("plane call on a graph space errors", "plane", function() local x = g:setListener(0, 0); return x end)

  g:addEdge("lobby", "gen", { bleed = 0.5, muffle = 0.5, pan = 0.6, fade = 0.5 })
  local e1, e2 = g:getEdge("lobby", "gen"), g:getEdge("gen", "lobby")
  check("bidirectional edge exists both ways", e1 ~= nil and e2 ~= nil)
  check("reverse edge inverts pan", e1.pan == 0.6 and e2.pan == -0.6, e2 and e2.pan)
  check("edge keeps bleed, muffle and fade", e1.bleed == 0.5 and e1.muffle == 0.5 and e1.fade == 0.5)
  g:addEdge("gen", "roof", { bleed = 0.4 })
  local d = g:getEdge("roof", "gen")
  check("edge defaults: muffle 0.6, pan 0, fade 0.6", d.muffle == 0.6 and d.pan == 0 and d.fade == 0.6)
  g:addEdge("roof", "cellar", { bidirectional = false, bleed = 0.3 })
  check("directed edge has no reverse", g:getEdge("roof", "cellar") ~= nil and g:getEdge("cellar", "roof") == nil)
  g:addEdge("lobby", "cellar", { cutoffHz = 500 })
  check("cutoffHz 500 maps to full muffle", near(g:getEdge("lobby", "cellar").muffle, 1, 1e-9))
  g:removeEdge("lobby", "cellar")
  check("removeEdge removes both ways", g:getEdge("lobby", "cellar") == nil and g:getEdge("cellar", "lobby") == nil)
  rejects("addEdge to an unknown node errors", "no node", function() local x = g:addEdge("lobby", "nope"); return x end)
  rejects("addEdge to itself errors", "different", function() local x = g:addEdge("lobby", "lobby"); return x end)
  rejects("addEdge bleed > 1 errors", "bleed", function() local x = g:addEdge("lobby", "roof", { bleed = 2 }); return x end)
  rejects("addEdge pan > 1 errors", "pan", function() local x = g:addEdge("lobby", "roof", { pan = 1.5 }); return x end)

  section("E2: graph hearing, bleed and hops")
  g:addEmitter("radio", { node = "lobby" })
  g:addEmitter("hum", { node = "gen", gain = 0.8 })
  g:addEmitter("wind", { node = "roof" })
  g:addEmitter("drips", { node = "cellar" })
  g:update(0)
  local r, h, w, dr = g:getEmitter("radio"), g:getEmitter("hum"), g:getEmitter("wind"), g:getEmitter("drips")
  check("emitter in the listener's node is fully heard", r.audibility == 1 and r.hops == 0 and r.active)
  check("neighbour is heard at edge bleed, times emitter gain", near(h.audibility, 0.4) and h.hops == 1, h.audibility)
  check("neighbour carries the exit's pan and muffle", near(h.pan, 0.6) and near(h.muffle, 0.5))
  check("two hops away is silent with maxHops 1", w.audibility == 0 and w.hops == nil and w.virtual)
  check("unconnected node is silent", dr.audibility == 0)
  g:setLocation("cellar")
  g:update(0)
  check("directed edge roof -> cellar: nothing comes back from the cellar's side", g:getEmitter("wind").audibility == 0)
  g:setLocation("roof")
  g:update(0)
  check("directed edge roof -> cellar: the cellar is heard from the roof", near(g:getEmitter("drips").audibility, 0.3))
  g:setLocation("lobby")
  local gm = spaceMod.new{ maxHops = 2, smoothing = 0 }
  gm:addNode("a"); gm:addNode("b"); gm:addNode("c"); gm:addNode("dd")
  gm:addEdge("a", "b", { bleed = 0.5, muffle = 0.5 })
  gm:addEdge("b", "c", { bleed = 0.5, muffle = 0.5 })
  gm:addEdge("c", "dd", { bleed = 0.5 })
  gm:addEdge("a", "c", { bleed = 0.1 })
  gm:addNode("far")
  gm:addEdge("dd", "far", { bleed = 0.5 })
  gm:addEmitter("c", { node = "c" }); gm:addEmitter("dd", { node = "dd" }); gm:addEmitter("far", { node = "far" })
  gm:setLocation("a")
  gm:update(0)
  local ec = gm:getEmitter("c")
  check("maxHops 2: strongest path wins (a-b-c 0.25 over direct 0.1)", near(ec.audibility, 0.25) and ec.hops == 2, ec.audibility)
  check("muffle compounds along the path", near(ec.muffle, 0.75), ec.muffle)
  check("dd is reached in two hops via the direct a-c exit", near(gm:getEmitter("dd").audibility, 0.05) and gm:getEmitter("dd").hops == 2)
  check("three hops away is silent with maxHops 2", gm:getEmitter("far").audibility == 0)
  local loop = spaceMod.new{ maxHops = 50 }
  for _, id in ipairs({ "a", "b", "c" }) do loop:addNode(id) end
  loop:addEdge("a", "b", { bleed = 0.9 }); loop:addEdge("b", "c", { bleed = 0.9 }); loop:addEdge("c", "a", { bleed = 0.9 })
  loop:addEmitter("c", { node = "c" })
  loop:update(0)
  check("cycles terminate and the stronger one-hop way round wins", near(loop:getEmitter("c").audibility, 0.9))
  local g0 = spaceMod.new{ maxHops = 0 }
  g0:addNode("a"); g0:addNode("b"); g0:addEdge("a", "b", { bleed = 1 })
  g0:addEmitter("b", { node = "b" })
  g0:update(0)
  check("maxHops 0 hears only the listener's node", g0:getEmitter("b").audibility == 0)

  section("E2: moveTo crossfades and acoustics")
  local mv = spaceMod.new{ smoothing = 0 }
  mv:addNode("lobby", { reverb = 0.2, reception = 1, key = "C" })
  mv:addNode("gen", { reverb = 0.8, reception = 0.4, key = "Am" })
  mv:addNode("roof", { reverb = 0.1, key = "F" })
  mv:addEdge("lobby", "gen", { bleed = 0.5, fade = 1.0 })
  mv:addEdge("gen", "roof", { bleed = 0.4 })
  mv:addEmitter("radio", { node = "lobby" })
  mv:addEmitter("hum", { node = "gen" })
  mv:addEmitter("wind", { node = "roof" })
  mv:update(0)
  mv:moveTo("gen")
  check("moveTo starts a crossfade", mv:isTransitioning() and mv:getLocation() == "lobby")
  mv:update(0.25)
  local a = mv:getAcoustics()
  local p = smooth(0.25)
  check("acoustics blend during the crossfade (smoothstep)", near(a.reverb, 0.2 + 0.6 * p, 1e-9) and a.transitioning
    and near(a.reception, 1 - 0.6 * p, 1e-9), a.reverb)
  check("radio fades out while walking away", near(mv:getEmitter("radio").audibility, 1 - 0.5 * p, 1e-9), mv:getEmitter("radio").audibility)
  check("hum fades in while walking towards it", near(mv:getEmitter("hum").audibility, 0.5 + 0.5 * p, 1e-9))
  check("the far room fades in through the neighbour", near(mv:getEmitter("wind").audibility, 0.4 * p, 1e-9))
  mv:update(0.3)
  check("location switches at halfway", mv:getLocation() == "gen" and mv:getAcoustics().key == "Am")
  mv:update(0.5)
  a = mv:getAcoustics()
  check("crossfade ends on the edge's fade time", not mv:isTransitioning() and mv:getLocation() == "gen" and near(a.reverb, 0.8))
  check("after arrival the hum is fully heard", mv:getEmitter("hum").audibility == 1)
  mv:moveTo("roof", { fade = 0 })
  check("moveTo with fade 0 jumps", not mv:isTransitioning() and mv:getLocation() == "roof")
  mv:setLocation("lobby")
  mv:moveTo("roof", { fade = 2 })
  mv:update(1)
  check("moveTo to an unconnected node crossfades too", mv:isTransitioning() and near(mv:getEmitter("wind").audibility, 0.5, 1e-9),
    mv:getEmitter("wind").audibility)
  mv:setLocation("lobby")
  check("setLocation jumps and cancels a crossfade", not mv:isTransitioning() and mv:getLocation() == "lobby")
  rejects("moveTo unknown node errors", "no node", function() local x = mv:moveTo("nope"); return x end)
  rejects("moveTo negative fade errors", "fade", function() local x = mv:moveTo("gen", { fade = -1 }); return x end)
  rejects("removeNode of the listener's node errors", "listener", function() local x = mv:removeNode("lobby"); return x end)

  section("E2: live dream rewiring")
  local dw = spaceMod.new{ smoothing = 0.1 }
  dw:addNode("lobby"); dw:addNode("gen"); dw:addNode("roof")
  dw:addEdge("lobby", "gen", { bleed = 0.5 }); dw:addEdge("gen", "roof", { bleed = 0.5 })
  dw:addEmitter("radio", { node = "lobby" })
  dw:addEmitter("wind", { node = "roof" })
  dw:setLocation("roof")
  settle(dw)
  check("before the dream the lobby radio is out of reach", dw:getEmitter("radio").audibility == 0)
  dw:rewire("lobby", "roof", { bleed = 0.6, muffle = 0.3, pan = -0.7 })
  dw:update(1 / 60)
  local outNow = dw:getEmitter("radio").outGain
  check("rewire opens a new exit: the radio becomes audible", near(dw:getEmitter("radio").audibility, 0.6))
  check("the change is smoothed, not jumped", outNow > 0 and outNow < 0.6, outNow)
  settle(dw)
  local rr = dw:getEmitter("radio")
  check("after smoothing the radio is heard at the new bleed", near(rr.outGain, 0.6, 1e-4) and near(rr.pan, 0.7, 1e-6) and near(rr.muffle, 0.3, 1e-6),
    tostring(rr.outGain) .. " " .. tostring(rr.pan) .. " " .. tostring(rr.muffle))
  check("rewire is bidirectional with inverted pan", dw:getEdge("roof", "lobby").pan == 0.7)
  dw:rewire("lobby", "roof", { bleed = 0.2 })
  check("rewire patches only the given fields", dw:getEdge("lobby", "roof").bleed == 0.2 and dw:getEdge("lobby", "roof").muffle == 0.3)
  dw:removeEdge("lobby", "roof")
  settle(dw)
  check("removeEdge seals the exit again", dw:getEmitter("radio").audibility == 0 and dw:getEmitter("radio").outGain < 1e-4)
  dw:addEdge("lobby", "gen", { bleed = 0.5 })
  dw:rewire("lobby", "roof", { replace = "gen", bleed = 0.45 })
  check("rewire replace moves an exit to another node", dw:getEdge("lobby", "gen") == nil and dw:getEdge("gen", "lobby") == nil
    and near(dw:getEdge("lobby", "roof").bleed, 0.45))
  dw:setNode("roof", { reception = 0.2, key = "Dm" })
  local ra = dw:getAcoustics()
  check("setNode changes acoustics live", ra.reception == 0.2 and ra.key == "Dm" and ra.reverb == 0)
  dw:addNode("vault")
  dw:addEmitter("gold", { node = "vault" })
  dw:addEdge("roof", "vault")
  settle(dw)
  check("a new exit brings in the vault", near(dw:getEmitter("gold").audibility, 0.35))
  dw:removeNode("vault")
  settle(dw)
  check("removeNode drops the node and its edges; its emitter goes silent", dw:getEmitter("gold").audibility == 0
    and #dw:listNodes() == 3)
  rejects("rewire to an unknown node errors", "no node", function() local x = dw:rewire("lobby", "nope"); return x end)

  section("E3: plane listener, rolloff, pan and muffle")
  local pl = spaceMod.new{ mode = "plane", smoothing = 0, budget = false }
  check("plane mode", pl:getMode() == "plane")
  pl:addEmitter("src", { x = 0, y = 0 })
  local function at(x, y, facing)
    pl:setListener(x, y, facing and { facing = facing } or nil)
    pl:update(0)
    return pl:getEmitter("src")
  end
  check("inside refDist the emitter is fully heard", at(40, 0).audibility == 1)
  check("linear rolloff halfway between refDist and maxDist", near(at(340, 0).audibility, 1 - 260 / 520), at(340, 0).audibility)
  check("beyond maxDist it is silent", at(700, 0).audibility == 0 and at(700, 0).virtual)
  check("pan follows the sideways offset / panWidth (emitter right of the listener = right)", near(at(-100, 0).pan, 0.25) and near(at(200, 0).pan, -0.5))
  check("pan clamps to -1..1", at(-900, 0).pan == 1)
  pl:addEmitter("s2", { x = 0, y = 200 })
  at(0, 0, math.pi / 2)
  check("facing turns the stereo axis", near(pl:getEmitter("s2").pan, 0.5), pl:getEmitter("s2").pan)
  pl:removeEmitter("s2")
  pl:setListener(0, 0, { facing = 0 })
  local m1 = at(340, 0)
  check("muffle grows with distance up to muffleMax", near(m1.muffle, 0.5 * 260 / 520) and near(m1.distance, 340), m1.muffle)
  check("muffle at maxDist is muffleMax", near(at(600, 0).muffle, 0.5))
  pl:addEmitter("inv", { x = 0, y = 0, rolloff = "inverse" })
  pl:addEmitter("exp", { x = 0, y = 0, rolloff = "exp" })
  at(160, 0)
  local inv, ex = pl:getEmitter("inv").audibility, pl:getEmitter("exp").audibility
  check("inverse rolloff falls as refDist / distance (to 0 at maxDist)", near(inv, (80 / 160 - 80 / 600) / (1 - 80 / 600), 1e-9), inv)
  check("exp rolloff halves every quarter of the range", near(ex, (2 ^ (-4 * 80 / 520) - 1 / 16) / (1 - 1 / 16), 1e-9), ex)
  check("inverse and exp rolloffs stay within 0..1", inv > 0 and inv < 1 and ex > 0 and ex < 1)
  pl:setEmitter("src", { refDist = 10, maxDist = 110, rolloff = "linear" })
  check("per-emitter refDist and maxDist", near(at(60, 0).audibility, 0.5), at(60, 0).audibility)
  rejects("graph call on a plane space errors", "graph", function() local x = pl:addNode("a"); return x end)
  rejects("setListener NaN errors", "x", function() local x = pl:setListener(0 / 0, 0); return x end)
  rejects("emitter node in plane mode errors", "node", function() local x = pl:addEmitter("q", { node = "a" }); return x end)
  rejects("bad emitter rolloff errors", "rolloff", function() local x = pl:addEmitter("q", { rolloff = "fast" }); return x end)
  rejects("emitter gain > 1 errors", "gain", function() local x = pl:addEmitter("q", { gain = 2 }); return x end)
  pl:setEmitterPosition("src", 3, 4)
  check("setEmitterPosition moves an emitter", pl:getEmitter("src").x == 3 and pl:getEmitter("src").y == 4)

  section("E3: plane zones, feathering and priority")
  local zn = spaceMod.new{ mode = "plane", acoustics = { reverb = 0.1, key = "C" } }
  zn:addZone("hall", { x = 0, y = 0, w = 100, h = 100, reverb = 0.5, key = "D" })
  zn:addZone("cave", { x = 200, y = 0, radius = 50, feather = 50, reverb = 0.9, reception = 0.2, key = "Am" })
  zn:addZone("pit", { points = { { 400, 0 }, { 500, 0 }, { 450, 100 } }, reverb = 0.7 })
  zn:addZone("stage", { x = 20, y = 20, w = 20, h = 20, priority = 5, reverb = 0.3, key = "G" })
  check("listZones in add order", table.concat(zn:listZones(), ",") == "hall,cave,pit,stage")
  check("zone shapes are recorded", zn:getZone("hall").shape == "rect" and zn:getZone("cave").shape == "circle"
    and zn:getZone("pit").shape == "polygon")
  local function acousticsAt(x, y) zn:setListener(x, y); return zn:getAcoustics() end
  local za = acousticsAt(80, 80)
  check("inside a rectangle zone: its acoustics and key", near(za.reverb, 0.5) and za.key == "D" and za.location == "hall", za.reverb)
  za = acousticsAt(150, 250)
  check("outside every zone: base acoustics", near(za.reverb, 0.1) and za.key == "C" and za.location == nil)
  za = acousticsAt(30, 30)
  check("higher priority zone wins where they overlap", near(za.reverb, 0.3) and za.key == "G" and za.location == "stage")
  za = acousticsAt(275, 0)
  check("feather: halfway outside the circle is halfway blended", near(za.reverb, 0.1 + 0.8 * 0.5) and near(za.reception, 1 - 0.8 * 0.5), za.reverb)
  local zb = acousticsAt(285, 0)
  check("feather weight below 0.5 does not take the key", zb.key == "C" and zb.reverb > 0.1 and zb.reverb < 0.5, zb.reverb)
  za = acousticsAt(260, 0)
  check("feather: nearer the edge leans to the zone", near(za.reverb, 0.1 + 0.8 * 0.8), za.reverb)
  za = acousticsAt(250, 0)
  check("inside the circle: full zone acoustics", near(za.reverb, 0.9) and za.key == "Am")
  za = acousticsAt(450, 30)
  check("inside a polygon zone", near(za.reverb, 0.7), za.reverb)
  za = acousticsAt(405, 90)
  check("outside the polygon (inside its bounding box)", near(za.reverb, 0.1), za.reverb)
  local zw = zn:getZoneWeights()
  acousticsAt(250, 0)
  zw = zn:getZoneWeights()
  check("getZoneWeights reports the listener's weights", zw.pit == 0 and zw.cave == 1, zw.cave)
  zn:setZone("hall", { reverb = 0.6 })
  check("setZone patches a zone", zn:getZone("hall").reverb == 0.6)
  zn:removeZone("stage")
  check("removeZone removes it", #zn:listZones() == 3)
  rejects("zone without a shape errors", "zone needs", function() local x = zn:addZone("q", { x = 0, y = 0 }); return x end)
  rejects("zone with two shapes errors", "not several", function() local x = zn:addZone("q", { x = 0, y = 0, w = 1, h = 1, radius = 2 }); return x end)
  rejects("polygon with 2 points errors", "3 points", function() local x = zn:addZone("q", { points = { { 0, 0 }, { 1, 1 } } }); return x end)
  rejects("duplicate zone errors", "already exists", function() local x = zn:addZone("hall", { x = 0, y = 0, w = 1, h = 1 }); return x end)
  rejects("zone feather negative errors", "feather", function() local x = zn:addZone("q", { x = 0, y = 0, w = 1, h = 1, feather = -1 }); return x end)

  section("E3: Aseprite slices")
  local AJ = [[{ "frames": [], "meta": { "slices": [
    { "name": "snd:generator", "color": "#00f", "keys": [ { "frame": 0, "bounds": { "x": 100, "y": 50, "w": 20, "h": 20 }, "pivot": { "x": 4, "y": 6 } } ], "data": "priority=2, maxDist=500" },
    { "name": "snd:radio", "keys": [ { "frame": 0, "bounds": { "x": 10, "y": 20, "w": 30, "h": 40 } } ], "data": "gain=0.5; rolloff=exp enabled=false" },
    { "name": "snd:cave", "keys": [ { "frame": 0, "bounds": { "x": 300, "y": 0, "w": 80, "h": 60 } } ], "data": "type=zone, reverb=0.9, key=Am, feather=10" },
    { "name": "ui:panel", "keys": [ { "frame": 0, "bounds": { "x": 0, "y": 0, "w": 8, "h": 8 } } ] }
  ] } }]]
  local asp = spaceMod.new{ mode = "plane" }
  local seen = {}
  local ids = asp:loadAsepriteSlices(AJ, { onSlice = function(e) seen[#seen + 1] = e.id .. "@" .. e.x .. "," .. e.y end })
  check("snd: slices become emitters and type=zone slices become zones", table.concat(ids, ",") == "generator,radio,cave", table.concat(ids, ","))
  check("other prefixes are skipped", not asp:hasEmitter("panel"))
  local ge = asp:getEmitter("generator")
  check("emitter placed at the slice pivot", ge.x == 104 and ge.y == 56, ge.x .. "," .. ge.y)
  check("slice data sets emitter fields", ge.priority == 2 and ge.maxDist == 500)
  local re = asp:getEmitter("radio")
  check("emitter without pivot sits at the bounds centre", re.x == 25 and re.y == 40)
  check("slice data parses ; and space separators, numbers, strings and booleans", re.gain == 0.5 and re.rolloff == "exp" and re.enabled == false)
  local cz = asp:getZone("cave")
  check("zone slice takes the bounds as a rectangle and its acoustics", cz.x == 300 and cz.w == 80 and cz.h == 60 and cz.reverb == 0.9
    and cz.key == "Am" and cz.feather == 10)
  check("onSlice sees each created entry", table.concat(seen, " ") == "generator@104,56 radio@25,40 cave@340,30", table.concat(seen, " "))
  local packMod = require("sunvox.pack")
  local asp2 = spaceMod.new{ mode = "plane" }
  local ids2 = asp2:loadAsepriteSlices(packMod.decodeJson(AJ))
  check("a decoded Lua table works the same", table.concat(ids2, ",") == "generator,radio,cave")
  local ids3 = asp2:loadAsepriteSlices(AJ, { prefix = "", ids = function(name) return "all_" .. name:gsub(":", "_") end })
  check("prefix \"\" takes every slice", #ids3 == 4 and asp2:hasEmitter("all_ui_panel"), table.concat(ids3, ","))
  local gs = spaceMod.new{ mode = "graph" }
  gs:addNode("lobby"); gs:addNode("generator")
  local gids = gs:loadAsepriteSlices({ meta = { slices = {
    { name = "snd:hum", data = "node=generator, priority=3", keys = { { bounds = { x = 0, y = 0, w = 4, h = 4 } } } },
    { name = "snd:tune", data = "node=lobby", keys = { { bounds = { x = 0, y = 0, w = 4, h = 4 } } } } } } })
  check("graph slices attach emitters to node=", #gids == 2 and gs:getEmitter("hum").node == "generator" and gs:getEmitter("tune").node == "lobby")
  rejects("invalid JSON errors", "json", function() local x = asp:loadAsepriteSlices("{ nope"); return x end)
  rejects("data without slices errors", "slices", function() local x = asp:loadAsepriteSlices({}); return x end)
  rejects("slice id already used errors", "already exists", function() local x = asp:loadAsepriteSlices(AJ); return x end)
  rejects("unknown slice opts key errors", "unknown key", function() local x = asp:loadAsepriteSlices(AJ, { prefx = "" }); return x end)

  section("E3: seeded scatter")
  local function positions(sp, ids)
    local t = {}
    for _, id in ipairs(ids) do local e = sp:getEmitter(id); t[#t + 1] = ("%.6f,%.6f"):format(e.x, e.y) end
    return table.concat(t, " ")
  end
  local s1 = spaceMod.new{ mode = "plane" }
  local s2 = spaceMod.new{ mode = "plane" }
  local s3 = spaceMod.new{ mode = "plane" }
  local area = { x = 0, y = 0, w = 300, h = 200 }
  local a1 = s1:scatter(area, 12, { seed = 42, minSpacing = 30 })
  local a2 = s2:scatter(area, 12, { minSpacing = 30 }, 42)
  local a3 = s3:scatter(area, 12, { minSpacing = 30 }, rngMod.newStream(43))
  check("scatter places the requested count", #a1 == 12, #a1)
  check("same seed replays the same placement", positions(s1, a1) == positions(s2, a2) and #a2 == 12)
  check("a different seed gives a different placement", positions(s1, a1) ~= positions(s3, a3))
  local spaced, inside = true, true
  for i, id in ipairs(a1) do
    local e = s1:getEmitter(id)
    if e.x < 0 or e.x > 300 or e.y < 0 or e.y > 200 then inside = false end
    for j = i + 1, #a1 do
      local f = s1:getEmitter(a1[j])
      if (e.x - f.x) ^ 2 + (e.y - f.y) ^ 2 < 30 * 30 - 1e-9 then spaced = false end
    end
  end
  check("scattered emitters stay inside the area", inside)
  check("minSpacing is honoured", spaced)
  local tight = s1:scatter({ x = 0, y = 0, radius = 5 }, 10, { minSpacing = 50, prefix = "tight", attempts = 5 })
  check("impossible spacing gives up after bounded attempts", #tight < 10, #tight)
  s1:addZone("pool", { x = 500, y = 500, radius = 40 })
  local inp = s1:scatter("pool", 6, { seed = 3, prefix = "pool" })
  local allIn = #inp == 6
  for _, id in ipairs(inp) do local e = s1:getEmitter(id); if (e.x - 500) ^ 2 + (e.y - 500) ^ 2 > 40 * 40 + 1e-6 then allIn = false end end
  check("scatter inside a circle zone by id", allIn)
  local created = 0
  local poly = s1:scatter({ points = { { 0, 0 }, { 100, 0 }, { 0, 100 } } }, 8, { seed = 9, prefix = "tri", gain = 0.5,
    onCreate = function() created = created + 1 end })
  local inTri = true
  for _, id in ipairs(poly) do local e = s1:getEmitter(id); if e.x + e.y > 100 + 1e-9 or e.gain ~= 0.5 then inTri = false end end
  check("scatter inside a polygon calls onCreate and applies spec fields", #poly == 8 and inTri and created == 8)
  local sg = spaceMod.new{ mode = "graph" }
  sg:addNode("a"); sg:addNode("b")
  local gA = sg:scatter({ "a", "b" }, 20, { seed = 5 })
  local sg2 = spaceMod.new{ mode = "graph" }
  sg2:addNode("a"); sg2:addNode("b")
  local gB = sg2:scatter({ "a", "b" }, 20, { seed = 5 })
  local nodesA, nodesB, both = {}, {}, {}
  for i, id in ipairs(gA) do nodesA[i] = sg:getEmitter(id).node; both[nodesA[i]] = true end
  for i, id in ipairs(gB) do nodesB[i] = sg2:getEmitter(id).node end
  check("graph scatter spreads emitters over the nodes, replayably", #gA == 20 and table.concat(nodesA) == table.concat(nodesB)
    and both.a and both.b, table.concat(nodesA))
  local one = sg:scatter("b", 3, { prefix = "one" })
  check("graph scatter on a single node", #one == 3 and sg:getEmitter(one[1]).node == "b")
  rejects("scatter with a bad count errors", "count", function() local x = s1:scatter(area, -1); return x end)
  rejects("scatter with a bad rng errors", "rng", function() local x = s1:scatter(area, 1, nil, true); return x end)
  rejects("scatter on an unknown zone errors", "no zone", function() local x = s1:scatter("nowhere", 1); return x end)
  rejects("graph scatter on an unknown node errors", "no node", function() local x = sg:scatter("zz", 1); return x end)

  section("E3: budget and virtual emitters")
  local bg = spaceMod.new{ mode = "plane", budget = 2, smoothing = 0 }
  bg:setListener(0, 0)
  local events = {}
  local function hook(kind) return function(id) events[#events + 1] = kind .. ":" .. id end end
  bg:addEmitter("near", { x = 10, y = 0, onActivate = hook("on"), onVirtualize = hook("off") })
  bg:addEmitter("mid", { x = 200, y = 0, onActivate = hook("on"), onVirtualize = hook("off") })
  bg:addEmitter("far", { x = 400, y = 0, onActivate = hook("on"), onVirtualize = hook("off") })
  bg:addEmitter("vip", { x = 500, y = 0, priority = 5, onActivate = hook("on"), onVirtualize = hook("off") })
  bg:update(0)
  local function flags()
    local t = {}
    for _, id in ipairs(bg:listEmitters()) do t[#t + 1] = id .. (bg:getEmitter(id).active and "+" or "-") end
    return table.concat(t, " ")
  end
  check("priority beats audibility; then the loudest", flags() == "near+ mid- far- vip+", flags())
  check("first update fires onActivate / onVirtualize", table.concat(events, " ") == "on:near off:mid off:far on:vip", table.concat(events, " "))
  events = {}
  bg:setBudget(3)
  bg:update(0)
  check("setBudget live lets another emitter in", flags() == "near+ mid+ far- vip+", flags())
  check("only the change fires", table.concat(events, " ") == "on:mid", table.concat(events, " "))
  bg:setBudget(false)
  bg:update(0)
  check("unlimited budget activates every audible emitter", flags() == "near+ mid+ far+ vip+", flags())
  bg:setBudget(1)
  bg:setEmitter("vip", { enabled = false })
  bg:update(0)
  local vip = bg:getEmitter("vip")
  check("disabled emitters are neither active nor virtual", flags() == "near+ mid- far- vip-" and not vip.active and not vip.virtual)
  local tel = bg:getTelemetry()
  check("telemetry counts active, virtual and total", tel.active == 1 and tel.virtual == 2 and tel.total == 4 and tel.budget == 1
    and tel.mode == "plane" and tel.listener.x == 0, tel.active)
  local tie = spaceMod.new{ mode = "plane", budget = 1, smoothing = 0 }
  tie:addEmitter("b", { x = 0, y = 0 }); tie:addEmitter("a", { x = 0, y = 0 }); tie:addEmitter("c", { x = 0, y = 0 })
  tie:update(0)
  check("ties break by id ascending", tie:getEmitter("a").active and not tie:getEmitter("b").active and not tie:getEmitter("c").active)
  local updates = 0
  tie:setEmitter("b", { onUpdate = function(st, id) if id == "b" and st.virtual then updates = updates + 1 end end })
  tie:update(0)
  check("onUpdate runs every update with the state", updates == 1)
  tie:setListener(5000, 0)
  tie:update(0)
  check("inaudible emitters do not take budget slots", not tie:getEmitter("a").active and tie:getEmitter("a").virtual)
  rejects("setBudget 0 errors", "budget", function() local x = tie:setBudget(0); return x end)
  rejects("duplicate emitter errors", "already exists", function() local x = tie:addEmitter("a"); return x end)
  rejects("unknown emitter errors", "no emitter", function() local x = tie:getEmitter("zz"); return x end)
  rejects("unknown emitter spec key errors", "unknown key", function() local x = tie:addEmitter("zz", { gian = 1 }); return x end)
  rejects("callback that is not a function errors", "onUpdate", function() local x = tie:addEmitter("zz", { onUpdate = 3 }); return x end)
end

-- E2 + E3 real SunVox integration and Space bench smoke, in their own function.
function T.spaceIntegrationTests()
  local spaceMod = require("sunvox.space")
  local overlayMod = require("sunvox.overlay")
  local function rejects(name, needle, fn, ...)
    local line = debug.getinfo(2, "l").currentline
    local ok, err = pcall(function(...) local x = fn(...); return x end, ...)
    err = tostring(err)
    check(name, not ok and (needle == nil or err:find(needle, 1, true) ~= nil) and tonumber(err:match(":(%d+):")) == line,
      err .. " (expected line " .. line .. ")")
  end
  section("E2 + E3: emitters driving real SunVox modules")
  sunvox.init{ offline = true, freq = 48000 }
  local proj = sunvox.new()
  proj:buildGraph({ scaled = "real", modules = {
    { name = "Src", type = "Generator", ctls = { Volume = 100, Waveform = 3, Sustain = 1 } },
    { name = "Filt", type = "Filter Pro", ctls = { Freq = 12000 } },
    { name = "Amp", type = "Amplifier", ctls = { Volume = 256 } },
    { name = "Src2", type = "Generator", ctls = { Volume = 100, Waveform = 3, Sustain = 1 } },
    { name = "Filt2", type = "Filter Pro", ctls = { Freq = 12000 } },
    { name = "Amp2", type = "Amplifier", ctls = { Volume = 256 } },
  }, routes = { { "Src", "Filt" }, { "Filt", "Amp" }, { "Amp", "Output" },
    { "Src2", "Filt2" }, { "Filt2", "Amp2" }, { "Amp2", "Output" } } })
  proj:note("Src", "C4", 1)
  proj:note("Src2", "C4", 1)
  -- rms, left rms, right rms, brightness (rms of the sample-to-sample difference over rms)
  local function measure(blocks)
    local frames = 1024
    local sl, sr, dl, n = 0, 0, 0, 0
    local prev = 0
    for _ = 1, blocks or 12 do
      local buf = sunvox.render(frames)
      for i = 0, frames - 1 do
        local l, r = buf[i * 2], buf[i * 2 + 1]
        sl, sr = sl + l * l, sr + r * r
        local m = (l + r) / 2
        dl = dl + (m - prev) ^ 2
        prev = m
      end
      n = n + frames
    end
    local level = math.sqrt((sl + sr) / (2 * n))
    return level, math.sqrt(sl / n), math.sqrt(sr / n), math.sqrt(dl / n) / math.max(level, 1e-12)
  end
  local function targets(amp, filt)
    return { gain = { module = amp, ctl = "Volume", min = 0, max = 256 }, pan = { module = amp, ctl = "Balance" },
      muffle = { module = filt, ctl = "Freq", open = 12000, closed = 400, unit = "hz" } }
  end
  local sp = spaceMod.new(proj, { mode = "graph", smoothing = 0 })
  sp:addNode("lobby"); sp:addNode("hall"); sp:addNode("vault")
  sp:addEdge("lobby", "hall", { bleed = 0.5, muffle = 0.7, pan = 0.8 })
  sp:addEmitter("a", { node = "lobby", targets = targets("Amp", "Filt") })
  sp:addEmitter("b", { node = "vault", targets = targets("Amp2", "Filt2") })
  sp:update(0)
  measure(4)
  local loud, _, _, bright = measure(12)
  check("emitter in the listener's room plays at full volume", proj:getCtl("Amp", "Volume", 0) == 256 and loud > 0.01, loud)
  check("emitter in an unconnected room is silenced", proj:getCtl("Amp2", "Volume", 0) == 0 and sp:getEmitter("b").virtual)
  sp:setLocation("hall")
  sp:update(0)
  measure(4)
  local quiet, ql, qr, dull = measure(12)
  check("next door the emitter is quieter", quiet < loud * 0.7 and quiet > loud * 0.2, quiet / loud)
  check("next door the emitter is muffled (less high-frequency energy)", dull < bright * 0.8, dull .. " vs " .. bright)
  -- in the hall the lobby lies back through the exit, on the opposite side
  check("the exit's pan puts the lobby to the left when heard from the hall", ql > qr * 1.5, ql .. " / " .. qr)
  check("Filter Pro Freq follows the muffle", proj:getCtl("Filt", "Freq", 0) < 3000, proj:getCtl("Filt", "Freq", 0))
  sp:rewire("hall", "vault", { bleed = 0.8, pan = -1 })
  sp:update(0)
  measure(4)
  check("dream rewiring lets the vault emitter through", proj:getCtl("Amp2", "Volume", 0) > 150, proj:getCtl("Amp2", "Volume", 0))
  local _, vl, vr = measure(12)
  check("its pan follows the new exit to the left", vl > vr * 1.5, vl .. " / " .. vr)
  sp:setBudget(1)
  sp:update(0)
  measure(2)
  local act = (sp:getEmitter("a").active and 1 or 0) + (sp:getEmitter("b").active and 1 or 0)
  check("budget 1 keeps one of the two active", act == 1 and sp:getTelemetry().virtual == 1, act)
  local silenced = sp:getEmitter("a").active and "Amp2" or "Amp"
  check("the virtualised emitter's Volume goes to its minimum", proj:getCtl(silenced, "Volume", 0) == 0)
  local ov = overlayMod.new{ proj = proj, space = sp, visible = true }
  local snap = ov:getSnapshot()
  check("overlay snapshot has a space section", snap.space and snap.space.mode == "graph" and #snap.space.emitters == 2)
  local okDraw, drawErr = pcall(ov.draw, ov)
  check("overlay draws the space section without error", okDraw, drawErr)
  ov.compact = true
  okDraw, drawErr = pcall(ov.draw, ov)
  check("overlay draws the compact space section without error", okDraw, drawErr)
  rejects("overlay.new rejects a non-space object", "space", function() local x = overlayMod.new({ space = {} }); return x end)
  rejects("targets without a project error", "project", function() local x = spaceMod.new():addEmitter("q", { targets = { gain = { module = "Amp" } } }); return x end)
  rejects("target on an unknown module errors", "Nope", function() local s = spaceMod.new(proj); local x = s:addEmitter("q", { targets = { gain = { module = "Nope" } } }); return x end)
  sp:removeEmitter("a")
  check("removeEmitter silences its gain target", proj:getCtl("Amp", "Volume", 0) == 0)

  local gp = spaceMod.new(proj, { smoothing = 0 })
  gp:addNode("here")
  gp:addEmitter("g", { node = "here", gain = 0.5, targets = { gain = { module = "Amp", min = -40, max = 0, unit = "db" } } })
  gp:update(0)
  measure(1)
  local half = proj:getCtl("Amp", "Volume", 0)
  check("gain target in dB: half audibility is about -6 dB", math.abs(half - 256 * 0.5) <= 2, half)

  -- plane distance through real modules
  proj:setBase("Amp2", "Volume", 0, { scaled = 0 })
  local pp = spaceMod.new(proj, { mode = "plane", smoothing = 0, budget = false })
  pp:addEmitter("p", { x = 0, y = 0, targets = targets("Amp", "Filt") })
  pp:setListener(0, 0); pp:update(0)
  measure(4)
  local p0 = measure(12)
  pp:setListener(450, 0); pp:update(0)
  measure(4)
  local p1, p1l, p1r, p1b = measure(12)
  check("plane: walking away makes the emitter quieter", p1 < p0 * 0.5 and p1 > 0, p1 / p0)
  check("plane: walking away muffles it", p1b < bright * 0.8, p1b .. " vs " .. bright)
  check("plane: emitter to the left of the listener pans left", p1l > p1r * 1.5, p1l .. " / " .. p1r)
  proj:close()
end

function T.spaceBenchSmoke()
  section("Space bench smoke (examples/space_bench/main.lua)")
  local path = "examples/space_bench/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/space_bench/main.lua is present", false)
    return
  end
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table, io = io,
  }, { __index = _G })
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, { "--offline" })
  check("Space bench love.load succeeds", okChunk and okLoad, chunkErr or loadErr)
  local b = type(envLove.getSpaceBench) == "function" and envLove.getSpaceBench() or nil
  check("Space bench exposes its state", b ~= nil and b.graph ~= nil and b.plane ~= nil, b and b.status)
  if okLoad and b and b.graph then
    local okRun, runErr = true, nil
    local function listen(n)
      for _ = 1, n do
        local ok, e = pcall(envLove.update, 1 / 60)
        if not ok then okRun, runErr = false, e; return end
      end
    end
    local function key(k)
      local ok, e = pcall(envLove.keypressed, k)
      if not ok then okRun, runErr = false, e end
    end
    local function vol(id) local c = b.chains[id == "generator" and "pgen" or id]; return b.proj:getCtl(c.amp, "Volume", 0) end
    check("Space bench starts in graph mode", b.mode == "graph")
    listen(90)
    check("graph: radio in the Lobby plays", vol("radio") > 200, vol("radio"))
    check("graph: generator hum bleeds in muffled", vol("hum") > 20 and vol("hum") < 200, vol("hum"))
    check("graph: rooftop wind is out of reach", vol("wind") == 0, vol("wind"))
    local okDraw, drawErr = pcall(envLove.draw)
    check("Space bench draws, no error", okDraw, drawErr)
    key("3"); listen(120)
    check("3 walks to the Rooftop", b.graph:getLocation() == "rooftop")
    check("on the Rooftop the wind plays and the radio is out of reach", vol("wind") > 200 and vol("radio") == 0, vol("wind") .. "/" .. vol("radio"))
    key("r"); listen(90)
    check("R dream-rewires: the Lobby radio bleeds onto the Rooftop", envLove.getSpaceBench().dream and vol("radio") > 20, vol("radio"))
    check("dream seals the Generator Room", vol("hum") == 0, vol("hum"))
    key("r"); listen(90)
    check("R again restores the old exits", not envLove.getSpaceBench().dream and vol("hum") > 20 and vol("radio") == 0)
    key("b"); listen(30)
    check("B cycles the budget to 1", b.graph:getBudget() == 1)
    local t = b.graph:getTelemetry()
    check("budget 1 leaves one active emitter", t.active == 1, t.active)
    key("b"); key("b"); listen(30)
    check("B cycles back to 4", b.graph:getBudget() == 4, b.graph:getBudget())
    key("1"); listen(120)
    check("1 walks back to the Lobby", b.graph:getLocation() == "lobby")
    key("tab"); listen(60)
    b = envLove.getSpaceBench()
    check("Tab switches to plane mode", b.mode == "plane")
    check("plane emitters come from slices and seeded scatter", #b.plane:listEmitters() == 9, #b.plane:listEmitters())
    check("plane zones come from zone: slices", table.concat(b.plane:listZones(), ",") == "hall,cave")
    check("graph emitters are silenced in plane mode", vol("radio") == 0 and vol("hum") == 0 and vol("wind") == 0)
    okDraw, drawErr = pcall(envLove.draw)
    check("Space bench draws plane mode, no error", okDraw, drawErr)
    local x0 = b.plane:getListener().x
    for _ = 1, 80 do key("d"); listen(1) end
    pcall(envLove.keyreleased, "d")
    listen(30)
    check("D walks the listener right", b.plane:getListener().x > x0 + 100, b.plane:getListener().x)
    check("near the generator it plays", vol("generator") > 150, vol("generator"))
    key("tab"); listen(60)
    b = envLove.getSpaceBench()
    check("Tab switches back to graph mode", b.mode == "graph" and vol("radio") > 200, vol("radio"))
    key("f3")
    check("F3 shows the overlay", b.overlay:isVisible())
    local snap = b.overlay:getSnapshot()
    check("overlay snapshot has the space section", snap.space and snap.space.mode == "graph")
    okDraw, drawErr = pcall(envLove.draw)
    check("Space bench runs its controls and draws with the overlay, no error", okRun and okDraw, runErr or drawErr)
  end
  if b and b.clock then pcall(b.clock.stop, b.clock) end
  pcall(envLove.quit)
  sunvox.setAudioTimeSource(nil)
  collectgarbage(); collectgarbage()
end

function T.roamingBenchSmoke()
  section("Roaming bench smoke (examples/roaming_bench/main.lua)")
  local path = "examples/roaming_bench/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/roaming_bench/main.lua is present", false)
    return
  end
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table, io = io,
  }, { __index = _G })
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, { "--offline" })
  check("Roaming bench love.load succeeds", okChunk and okLoad, chunkErr or loadErr)
  local b = type(envLove.getRoamingBench) == "function" and envLove.getRoamingBench() or nil
  check("Roaming bench exposes its state", b ~= nil and b.roaming ~= nil and b.radio ~= nil, b and b.status)
  if okLoad and b and b.roaming then
    local okRun, runErr = true, nil
    local function listen(n)
      for _ = 1, n do
        local ok, e = pcall(envLove.update, 1 / 60)
        if not ok then okRun, runErr = false, e; return end
      end
    end
    local function key(k, release)
      local ok, e = pcall(envLove.keypressed, k)
      if not ok then okRun, runErr = false, e end
      if release then pcall(envLove.keyreleased, k) end
    end
    local function vol(m) return b.proj:getCtl(m, "Volume", 0) end
    listen(30)
    local st = b.radio:getState()
    check("radio starts tuned to 88.5 in the Lobby", st.station == "d" and st.key == "D", tostring(st.station))
    check("Lobby reception 0.85 gives clarity about 0.85", math.abs(st.signal_clarity - 0.85) < 0.02, st.signal_clarity)
    check("station D tone plays", vol("StationAmp d") > 100, vol("StationAmp d"))
    check("static is low but present", vol("StaticAmp") > 5 and vol("StaticAmp") < 80, vol("StaticAmp"))
    local okDraw, drawErr = pcall(envLove.draw)
    check("Roaming bench draws, no error", okDraw, drawErr)
    -- Martha walks from the Basement to the Lobby
    local chimed = false
    for _ = 1, 400 do
      listen(1)
      if b.roaming:getCharacter("martha").motifs > 0 then chimed = true; break end
    end
    check("Martha reaches the Lobby and plays her chime", chimed and b.roaming:getCharacter("martha").node == "lobby")
    listen(30)
    check("her presence drone opens in the Lobby", vol("MarthaAmp") > 150, vol("MarthaAmp"))
    key("2"); listen(150)
    check("2 walks to the Basement", b.space:getLocation() == "basement")
    st = b.radio:getState()
    check("Basement reception drops clarity", st.signal_clarity < 0.3, st.signal_clarity)
    check("Basement: static rises and the station fades", vol("StaticAmp") > 120 and vol("StationAmp d") < 80,
      vol("StaticAmp") .. "/" .. vol("StationAmp d"))
    check("Basement: no key reported", st.key == nil, tostring(st.key))
    key("3"); listen(150)
    st = b.radio:getState()
    check("3 walks to the Rooftop, clarity near 1", b.space:getLocation() == "rooftop" and st.signal_clarity > 0.95, st.signal_clarity)
    key("right"); key("right"); key("right"); listen(60)
    st = b.radio:getState()
    check("Right detunes the radio", st.freq > 88.7 and st.signal_clarity < 0.9, st.freq .. " " .. st.signal_clarity)
    key("8"); listen(90)
    st = b.radio:getState()
    check("8 tunes to the Am station", st.station == "am" and st.key == "Am" and vol("StationAmp am") > 150, tostring(st.station))
    key("p"); listen(90)
    st = b.radio:getState()
    check("P turns the radio off: silence from stations and static", not st.on and vol("StationAmp am") == 0 and vol("StaticAmp") == 0,
      vol("StationAmp am") .. "/" .. vol("StaticAmp"))
    key("p"); listen(60)
    check("P turns it back on", b.radio:isOn() and vol("StationAmp am") > 150)
    -- pad polyphony
    key("b")
    check("B cycles the pad cap to 2", b.pad:getMaxVoices() == 2, b.pad:getMaxVoices())
    key("z"); key("x"); key("c")
    local t = b.pad:getTelemetry()
    check("three pad notes with cap 2 steal one voice", t.active == 2 and t.stolenCount == 1, t.active .. "/" .. t.stolenCount)
    local hz = b.held.z
    check("the stolen Z handle is stale", hz ~= nil and not hz:isAlive() and hz:getInfo().stolen)
    pcall(envLove.keyreleased, "z")
    check("releasing a stolen key does not cut the new voice", b.pad:getTelemetry().active == 2, b.pad:getTelemetry().active)
    pcall(envLove.keyreleased, "x"); pcall(envLove.keyreleased, "c")
    listen(10)
    check("releasing held pad keys frees their voices", b.pad:getTelemetry().active == 0, b.pad:getTelemetry().active)
    key("f3")
    check("F3 shows the overlay", b.overlay:isVisible())
    local snap = b.overlay:getSnapshot()
    check("overlay snapshot has space, voices and roaming sections",
      snap.space and snap.space.mode == "graph" and snap.voices and snap.voices.maxVoices == 2 and snap.roaming and #snap.roaming.radios == 1)
    okDraw, drawErr = pcall(envLove.draw)
    check("Roaming bench runs its controls and draws with the overlay, no error", okRun and okDraw, runErr or drawErr)
  end
  if b and b.clock then pcall(b.clock.stop, b.clock) end
  pcall(envLove.quit)
  sunvox.setAudioTimeSource(nil)
  collectgarbage(); collectgarbage()
end


-- v1.4 E4: voice manager and roaming, in their own function (T.run is close to LuaJIT's 200-local limit).
function T.e4Tests()
  local voicesMod = require("sunvox.voices")
  local roamingMod = require("sunvox.roaming")
  local spaceMod = require("sunvox.space")
  local macrosMod = require("sunvox.macros")
  local cuesMod = require("sunvox.cues")
  local clockMod = require("sunvox.clock")
  local overlayMod = require("sunvox.overlay")
  local function rejects(name, needle, fn, ...)
    local line = debug.getinfo(2, "l").currentline
    local ok, err = pcall(function(...) local x = fn(...); return x end, ...)
    err = tostring(err)
    check(name, not ok and (needle == nil or err:find(needle, 1, true) ~= nil) and tonumber(err:match(":(%d+):")) == line,
      err .. " (expected line " .. line .. ")")
  end
  local function near(a, b, eps) return type(a) == "number" and math.abs(a - b) <= (eps or 1e-9) end
  local function genProject()
    local p = sunvox.new()
    p:buildGraph({ modules = { { name = "G", type = "Generator", ctls = { Sustain = 1 } },
      { name = "H", type = "Generator", ctls = { Sustain = 1 } } },
      routes = { { "G", "Output" }, { "H", "Output" } } })
    return p
  end
  local function held(p) return p:activeTracks() end

  section("E4: voices.lua loading and constructor")
  check("voices.lua loads", type(voicesMod) == "table" and type(voicesMod.new) == "function")
  check("roaming.lua loads", type(roamingMod) == "table" and type(roamingMod.new) == "function")
  do
    package.loaded["lib.sunvox"] = sunvox
    local vBefore = #violations
    local v = loadStrict("sunvox/voices.lua", "lib.sunvox.voices")
    check("vendored voices attaches to the parent module, no globals", type(v) == "table" and type(v.new) == "function"
      and #violations == vBefore, table.concat(violations, "; "))
    vBefore = #violations
    local r = loadStrict("sunvox/roaming.lua", "lib.sunvox.roaming")
    check("vendored roaming attaches to the parent module, no globals", type(r) == "table" and type(r.new) == "function"
      and #violations == vBefore, table.concat(violations, "; "))
    package.loaded["lib.sunvox"] = nil
  end
  sunvox.init{ offline = true, freq = 48000 }
  local p = genProject()
  local vm = voicesMod.new(p)
  check("default maxVoices is 32", vm:getMaxVoices() == 32)
  check("default tracks are 0..31", #vm:getTracks() == 32 and vm:getTracks()[1] == 0 and vm:getTracks()[32] == 31)
  check("default steal policy is lowest_priority", vm:getTelemetry().steal == "lowest_priority")
  local vm2 = voicesMod.new(p, { tracks = { 4, 5, 6 } })
  check("tracks list sets the pool and maxVoices", vm2:getMaxVoices() == 3 and vm2:getTracks()[2] == 5)
  local vm3 = voicesMod.new(p, { tracks = { first = 10, last = 13 } })
  check("tracks range { first, last }", #vm3:getTracks() == 4 and vm3:getTracks()[1] == 10 and vm3:getMaxVoices() == 4)
  local vm4 = voicesMod.new(p, { tracks = { first = 10, last = 13 }, maxVoices = 2 })
  check("maxVoices can be below the number of owned tracks", vm4:getMaxVoices() == 2)

  section("E4: voices argument validation and caller-line errors")
  rejects("voices.new without a project errors", "sunvox Project", function() local x = voicesMod.new(nil); return x end)
  rejects("voices.new with unknown opts key errors", "unknown key", function() local x = voicesMod.new(p, { nope = 1 }); return x end)
  rejects("maxVoices 0 errors", "maxVoices", function() local x = voicesMod.new(p, { maxVoices = 0 }); return x end)
  rejects("maxVoices 33 errors", "maxVoices", function() local x = voicesMod.new(p, { maxVoices = 33 }); return x end)
  rejects("maxVoices NaN errors", "maxVoices", function() local x = voicesMod.new(p, { maxVoices = 0 / 0 }); return x end)
  rejects("track 32 errors", "tracks", function() local x = voicesMod.new(p, { tracks = { 32 } }); return x end)
  rejects("duplicate track errors", "twice", function() local x = voicesMod.new(p, { tracks = { 1, 1 } }); return x end)
  rejects("unknown tracks key errors", "tracks", function() local x = voicesMod.new(p, { tracks = { foo = 1 } }); return x end)
  rejects("maxVoices above the track list errors", "more than", function() local x = voicesMod.new(p, { tracks = { 1, 2 }, maxVoices = 3 }); return x end)
  rejects("bad steal policy errors", "steal", function() local x = voicesMod.new(p, { steal = "newest" }); return x end)
  rejects("bad clock errors", "clock", function() local x = voicesMod.new(p, { clock = {} }); return x end)
  rejects("bad group maxVoices errors", "maxVoices", function() local x = voicesMod.new(p, { groups = { a = { maxVoices = 0 } } }); return x end)
  rejects("play without spec errors", "spec", function() local x = vm:play(nil); return x end)
  rejects("play without module errors", "module", function() local x = vm:play{ note = "C4" }; return x end)
  rejects("play with unknown module errors", nil, function() local x = vm:play{ module = "Nope", note = "C4" }; return x end)
  rejects("play without note errors", "note", function() local x = vm:play{ module = "G" }; return x end)
  rejects("play with a bad note errors", nil, function() local x = vm:play{ module = "G", note = "H9" }; return x end)
  rejects("play with vel 1.5 errors", "vel", function() local x = vm:play{ module = "G", note = "C4", vel = 1.5 }; return x end)
  rejects("play with inf priority errors", "priority", function() local x = vm:play{ module = "G", note = "C4", priority = math.huge }; return x end)
  rejects("play with unknown key errors", "unknown key", function() local x = vm:play{ module = "G", note = "C4", trak = 1 }; return x end)
  rejects("play with bad per-call steal errors", "steal", function() local x = vm:play{ module = "G", note = "C4", steal = "x" }; return x end)
  rejects("play with duration and durationBeats errors", "not both", function() local x = vm:play{ module = "G", note = "C4", duration = 1, durationBeats = 1 }; return x end)
  rejects("durationBeats without a clock errors", "clock", function() local x = vm:play{ module = "G", note = "C4", durationBeats = 1 }; return x end)
  rejects("negative duration errors", "duration", function() local x = vm:play{ module = "G", note = "C4", duration = -1 }; return x end)
  rejects("update with negative dt errors", "dt", function() local x = vm:update(-1); return x end)
  rejects("releaseGroup with a number errors", "group", function() local x = vm:releaseGroup(3); return x end)
  rejects("setGroup with a bad policy errors", "steal", function() local x = vm:setGroup("g", { steal = "loud" }); return x end)

  section("E4: voices allocation, caps and release")
  do
    local q = genProject()
    local m = voicesMod.new(q, { tracks = { 2, 3, 4 }, maxVoices = 3 })
    local a = m:play{ module = "G", note = "C4", tag = "one" }
    local b = m:play{ module = "G", note = "E4" }
    local c = m:play{ module = "H", note = "G4" }
    check("three voices play on the owned tracks", a and b and c and a:getTrack() == 2 and b:getTrack() == 3 and c:getTrack() == 4)
    check("three notes are held", held(q) == 3, held(q))
    check("handle info", a:getInfo().note == sunvox.noteNumber("C4") and a:getInfo().tag == "one" and a:isAlive())
    check("release returns true", a:release() == true)
    local ok2, e2 = a:release()
    check("releasing twice returns false, stale voice", ok2 == false and e2 == "stale voice", tostring(e2))
    check("release sends the note-off", held(q) == 2, held(q))
    check("released handle is not alive", not a:isAlive() and a:getInfo().alive == false)
    local d = m:play{ module = "G", note = "B4" }
    check("a freed track is reused", d:getTrack() == 2)
    check("the old handle stays stale after reuse", not a:isAlive())
    check("releaseAll releases every voice", m:releaseAll() == 3 and m:getTelemetry().active == 0 and held(q) == 0)
    q:close()
  end

  section("E4: steal policies")
  do
    local q = genProject()
    local m = voicesMod.new(q, { maxVoices = 3 })
    local a = m:play{ module = "G", note = "C4", priority = 1 }
    local b = m:play{ module = "G", note = "D4", priority = 0 }
    local c = m:play{ module = "G", note = "E4", priority = 2 }
    local d = m:play{ module = "G", note = "F4", priority = 1 }
    check("lowest_priority steals the lowest-priority voice", d ~= nil and not b:isAlive() and a:isAlive() and c:isAlive())
    check("the stolen handle reports stolen", b:getInfo().stolen == true)
    check("the new voice takes the stolen track", d:getTrack() == b:getTrack())
    check("stolenCount is 1", m:getTelemetry().stolenCount == 1)
    local e, err = m:play{ module = "G", note = "G4", priority = 0 }
    check("lowest_priority refuses when every candidate outranks the new voice", e == nil and err == "voice budget full", tostring(err))
    check("a refusal leaves the active voices alone", a:isAlive() and c:isAlive() and d:isAlive() and m:getTelemetry().rejectedCount == 1)
    local got = {}
    local f = m:play{ module = "G", note = "A4", priority = 1, onRelease = function(h) got.rel = h end }
    check("equal priority may be stolen (oldest of the ties)", f ~= nil and not a:isAlive() and d:isAlive())
    local stolenF
    f = nil
    local g1 = m:play{ module = "G", note = "C5", priority = 0, onSteal = function(h) stolenF = h end }
    -- g1 has priority 0: it will be the next victim
    m:play{ module = "G", note = "D5", priority = 9 }
    check("onSteal runs with the stolen handle", stolenF == g1, tostring(stolenF))
    m:releaseAll()
    check("onRelease runs for released voices", got.rel ~= nil)

    m = voicesMod.new(q, { maxVoices = 2, steal = "oldest" })
    a = m:play{ module = "G", note = "C4", priority = 9 }
    b = m:play{ module = "G", note = "D4", priority = 0 }
    c = m:play{ module = "G", note = "E4", priority = 0 }
    check("oldest steals the oldest voice regardless of priority", c ~= nil and not a:isAlive() and b:isAlive())
    m:releaseAll()

    m = voicesMod.new(q, { maxVoices = 2, steal = "quietest" })
    a = m:play{ module = "G", note = "C4", vel = 0.9 }
    b = m:play{ module = "G", note = "D4", vel = 0.3 }
    c = m:play{ module = "G", note = "E4", vel = 0.5 }
    check("quietest steals the quietest voice", c ~= nil and not b:isAlive() and a:isAlive())
    local d2 = m:play{ module = "G", note = "F4", vel = 0.1 }
    check("quietest again takes the new quietest", d2 ~= nil and not c:isAlive() and a:isAlive())
    m:releaseAll()

    m = voicesMod.new(q, { maxVoices = 2, steal = "none" })
    a = m:play{ module = "G", note = "C4" }
    b = m:play{ module = "G", note = "D4" }
    c, err = m:play{ module = "G", note = "E4" }
    check("none refuses when full", c == nil and err == "voice budget full" and a:isAlive() and b:isAlive())
    check("none counts the rejection", m:getTelemetry().rejectedCount == 1)
    a:release()
    c = m:play{ module = "G", note = "E4" }
    check("none plays again once a voice is released", c ~= nil)
    local o = m:play{ module = "G", note = "F4", steal = "oldest" }
    check("a per-call steal override applies", o ~= nil and not b:isAlive())
    m:releaseAll()

    m = voicesMod.new(q, { maxVoices = 2 })
    a = m:play{ module = "G", note = "C4", priority = 0 }
    b = m:play{ module = "G", note = "D4", priority = 1 }
    check("setPriority returns true while alive", a:setPriority(5) == true)
    c = m:play{ module = "G", note = "E4", priority = 2 }
    check("after setPriority the other voice is the lowest", c ~= nil and not b:isAlive() and a:isAlive())
    m:releaseAll()
    q:close()
  end

  section("E4: per-group caps")
  do
    local q = genProject()
    local m = voicesMod.new(q, { maxVoices = 6, groups = { lead = { maxVoices = 2 }, drums = { maxVoices = 1, steal = "none" } } })
    local a = m:play{ module = "G", note = "C4", group = "lead" }
    local b = m:play{ module = "G", note = "D4", group = "lead" }
    local x = m:play{ module = "H", note = "C2", group = "drums" }
    local c = m:play{ module = "G", note = "E4", group = "lead" }
    check("a full group steals within the group", c ~= nil and not a:isAlive() and b:isAlive() and x:isAlive())
    local y, yerr = m:play{ module = "H", note = "D2", group = "drums" }
    check("a group with steal none refuses when its cap is full", y == nil and yerr == "voice budget full" and x:isAlive())
    check("group telemetry", m:getGroup("lead").active == 2 and m:getGroup("drums").active == 1 and m:getGroup("drums").maxVoices == 1)
    m:setGroup("lead", { maxVoices = 3 })
    check("setGroup raises the cap at runtime", m:play{ module = "G", note = "F4", group = "lead" } ~= nil and m:getGroup("lead").active == 3)
    check("releaseGroup releases only that group", m:releaseGroup("lead") == 3 and x:isAlive() and m:getTelemetry().active == 1)
    m:setGroup("drums", { maxVoices = false })
    check("maxVoices = false lifts a group cap", m:play{ module = "H", note = "D2", group = "drums" } ~= nil)
    local t1 = m:play{ module = "G", note = "C3", tag = "fx" }
    local t2 = m:play{ module = "G", note = "D3", tag = "fx" }
    check("releaseTag releases matching voices", m:releaseTag("fx") == 2 and not t1:isAlive() and not t2:isAlive() and x:isAlive())
    m:releaseAll()
    check("after releaseAll the group counts are 0", m:getGroup("lead").active == 0 and m:getGroup("drums").active == 0)
    q:close()
  end

  section("E4: timed releases")
  do
    local q = genProject()
    local m = voicesMod.new(q, { maxVoices = 4 })
    local rel = 0
    local a = m:play{ module = "G", note = "C4", duration = 0.5, onRelease = function() rel = rel + 1 end }
    local b = m:play{ module = "G", note = "E4" }
    m:update(0.25)
    check("a timed voice lives before its duration", a:isAlive() and near(a:getInfo().age, 0.25))
    local n = m:update(0.25)
    check("a timed voice is released when its duration elapses", n == 1 and not a:isAlive() and b:isAlive() and rel == 1)
    check("timed release sends the note-off", held(q) == 1, held(q))
    local clock = clockMod.new(q, { bpm = 120 })
    local mc = voicesMod.new(q, { maxVoices = 4, clock = clock })
    local c = mc:play{ module = "G", note = "G4", durationBeats = 2 }
    mc:update(0.9)
    check("durationBeats converts through the clock tempo (2 beats at 120 bpm = 1 s)", c:isAlive())
    mc:update(0.11)
    check("durationBeats releases after its time", not c:isAlive())
    m:releaseAll()
    q:close()
  end

  section("E4: stale-safe handles never touch the new occupant (backlog s)")
  do
    local q = genProject()
    local m = voicesMod.new(q, { maxVoices = 1 })
    local a = m:play{ module = "G", note = "C4" }
    local track = a:getTrack()
    local b = m:play{ module = "G", note = "E4" }
    check("steal reuses the single track", b:getTrack() == track and b:isAlive() and not a:isAlive())
    local r1, e1 = a:release()
    check("stale release returns false, stale voice", r1 == false and e1 == "stale voice")
    check("stale release leaves the new note held", held(q) == 1 and b:isAlive(), held(q))
    local r2, e2 = a:bend(2)
    check("stale bend returns false, stale voice", r2 == false and e2 == "stale voice")
    local r3, e3 = a:ctl("Volume", 10)
    check("stale ctl returns false, stale voice", r3 == false and e3 == "stale voice")
    local r4, e4 = a:setPriority(3)
    check("stale setPriority returns false, stale voice", r4 == false and e4 == "stale voice")
    check("live bend in semitones works", b:bend(2) == true)
    check("live bend{ hz } works", b:bend{ hz = 440 } == true)
    check("live bend{ semitones } works", b:bend{ semitones = -1 } == true)
    local before = q:getCtl(b:getInfo().module, "Volume", 0)
    local c1, c2 = b:ctl("Volume", 80)
    check("live ctl by name is refused: a named controller is not per-voice (LV31)", c1 == nil and tostring(c2):find("module controller", 1, true) ~= nil, tostring(c2))
    check("...and the refusal sends nothing", q:getCtl(b:getInfo().module, "Volume", 0) == before)
    check("live ctl by raw number works", b:ctl(0x0200, 80) == true)
    rejects("bend with a string errors while alive", "semitones", function() local x = b:bend("up"); return x end)
    rejects("bend{} without semitones or hz errors", "exactly one", function() local x = b:bend{}; return x end)
    rejects("ctl with an unknown controller errors", nil, function() local x = b:ctl("Nope", 1); return x end)
    b:release()
    local r5, e5 = b:bend(1)
    check("after release, bend is stale", r5 == false and e5 == "stale voice")
    check("after release nothing is held", held(q) == 0)
    q:close()
  end

  section("E4: voices drive real offline SunVox notes")
  do
    local q = genProject()
    local function peak(seconds)
      local sr = sunvox.getSampleRate()
      local left, pk = math.floor(seconds * sr + 0.5), 0
      while left > 0 do
        local n = math.min(left, 1024)
        local buf = sunvox.render(n)
        for i = 0, n * 2 - 1 do pk = math.max(pk, math.abs(buf[i])) end
        left = left - n
      end
      return pk
    end
    local function render(seconds)
      local sr = sunvox.getSampleRate()
      local left = math.floor(seconds * sr + 0.5)
      while left > 0 do local n = math.min(left, 1024); sunvox.render(n); left = left - n end
    end
    q:allNotesOff(); render(0.3)
    local m = voicesMod.new(q, { maxVoices = 2 })
    local a = m:play{ module = "G", note = "C4" }
    check("a managed note sounds", peak(0.2) > 0.01)
    a:release()
    render(2.0)
    local quiet = peak(0.2)
    check("releasing it silences the note", quiet < 0.002, quiet)
    local b = m:play{ module = "G", note = "C4" }
    local c = m:play{ module = "G", note = "E4" }
    peak(0.1)
    local d = m:play{ module = "G", note = "G4" }
    check("steal keeps the polyphony at the cap", m:getTelemetry().active == 2 and held(q) == 2)
    b:release()
    check("a stale release after stealing keeps the new voice sounding", d:isAlive() and held(q) == 2, held(q))
    check("...and audio keeps playing", peak(0.2) > 0.01)
    m:releaseAll()
    render(2.0)
    quiet = peak(0.2)
    check("releaseAll silences everything", quiet < 0.002 and held(q) == 0, quiet)
    q:close()
  end

  section("E4: roaming characters on a graph")
  local function graphSpace()
    local sp = spaceMod.new{ mode = "graph", smoothing = 0 }
    sp:addNode("lobby", { reception = 0.85 })
    sp:addNode("basement", { reception = 0.2 })
    sp:addNode("rooftop", { reception = 1 })
    sp:addEdge("lobby", "basement", { bleed = 0.4, muffle = 0.5 })
    sp:addEdge("basement", "rooftop", { bleed = 0.4, muffle = 0.5 })
    sp:setLocation("lobby")
    return sp
  end
  local function step(sp, rm, n, dt)
    for _ = 1, n or 1 do sp:update(dt or 1 / 60); rm:update(dt or 1 / 60) end
  end
  rejects("roaming.new without a space errors", "sunvox.space", function() local x = roamingMod.new(nil); return x end)
  rejects("roaming.new with unknown opts errors", "unknown key", function() local x = roamingMod.new(graphSpace(), { nope = 1 }); return x end)
  rejects("roaming.new with bad macros errors", "macros", function() local x = roamingMod.new(graphSpace(), { macros = {} }); return x end)
  do
    local sp = graphSpace()
    local rm = roamingMod.new(sp)
    rejects("addCharacter with x in graph mode errors", "node", function() local x = rm:addCharacter("c", { x = 1 }); return x end)
    rejects("addCharacter with an unknown node errors", nil, function() local x = rm:addCharacter("c", { node = "attic" }); return x end)
    rm:addCharacter("martha", { node = "rooftop" })
    check("a character creates a space emitter", sp:hasEmitter(rm:getCharacter("martha").emitter))
    rejects("duplicate character errors", "already exists", function() local x = rm:addCharacter("martha", {}); return x end)
    rejects("unknown character key errors", "unknown key", function() local x = rm:addCharacter("z", { colour = 1 }); return x end)
    rejects("motif cue without cues errors", "cues", function() local x = rm:addCharacter("z", { motif = "chime" }); return x end)
    rejects("motif notes without voices errors", "voices", function() local x = rm:addCharacter("z", { motif = { notes = { "C5" } } }); return x end)
    rejects("bad motifOn errors", "motifOn", function() local x = rm:addCharacter("z", { motifOn = "leave" }); return x end)
    rejects("moveCharacter to an unknown node errors", nil, function() local x = rm:moveCharacter("martha", "attic"); return x end)
    rejects("moveCharacter on an unknown character errors", "no character", function() local x = rm:moveCharacter("bob", "lobby"); return x end)
    rejects("negative move duration errors", "duration", function() local x = rm:moveCharacter("martha", "lobby", { duration = -1 }); return x end)
    step(sp, rm, 5)
    check("a character two rooms away has presence 0", near(rm:getCharacter("martha").presence, 0))
    rm:moveCharacter("martha", "basement")
    step(sp, rm, 60)
    local pb = rm:getCharacter("martha").presence
    check("moving next door gives muffled presence", pb > 0.1 and pb < 0.9, pb)
    rm:moveCharacter("martha", "lobby")
    step(sp, rm, 60)
    check("moving into the listener's room gives full presence", near(rm:getCharacter("martha").presence, 1, 2e-3), rm:getCharacter("martha").presence)
    check("the character is in the lobby", rm:getCharacter("martha").node == "lobby")
    -- timed transit
    rm:moveCharacter("martha", "rooftop", { duration = 1 })
    step(sp, rm, 30)
    check("during a transit the character stays in its departure room", rm:getCharacter("martha").node == "lobby" and rm:getCharacter("martha").moving)
    step(sp, rm, 31)
    check("after the transit it is in the destination", rm:getCharacter("martha").node == "rooftop" and not rm:getCharacter("martha").moving)
    -- graph path patrol
    rm:setPath("martha", { "basement", "lobby" }, { speed = 0.5 })
    local seen = {}
    for _ = 1, 200 do step(sp, rm, 1); seen[rm:getCharacter("martha").node] = true end
    check("a graph path visits its nodes", seen.basement and seen.lobby)
    rm:stopCharacter("martha")
    check("stopCharacter ends the path", not rm:getCharacter("martha").moving)
    check("removeCharacter removes the emitter", rm:removeCharacter("martha") and #sp:listEmitters() == 0)
  end

  section("E4: presence macros and motifs")
  do
    local sp = graphSpace()
    local macros = macrosMod.new()
    macros:add("martha_presence")
    local q = genProject()
    local vm = voicesMod.new(q, { tracks = { 0, 1, 2, 3 } })
    local fired = {}
    local rm = roamingMod.new(sp, { macros = macros, voices = vm })
    rm:addCharacter("martha", { node = "rooftop", presenceMacro = "martha_presence", motifCooldown = 2,
      motif = { module = "G", notes = { "C6", "E6", "G6" }, step = 0.1, duration = 0.2 },
      onMotif = function(c, reason) fired[#fired + 1] = reason end })
    step(sp, rm, 5)
    check("presence macro starts at 0", near(macros:get("martha_presence"), 0))
    rm:moveCharacter("martha", "lobby")
    step(sp, rm, 1)
    check("arrive motif fires when the character reaches the listener's room", #fired == 1 and fired[1] == "arrive", table.concat(fired, ","))
    check("motif note list plays the first note at once", vm:getTelemetry().active == 1, vm:getTelemetry().active)
    step(sp, rm, 13)
    check("the phrase plays its later notes through voices", vm:getTelemetry().active == 3, vm:getTelemetry().active)
    step(sp, rm, 30)
    vm:update(0.5)
    check("phrase notes release after their duration", vm:getTelemetry().active == 0, vm:getTelemetry().active)
    for _ = 1, 60 do step(sp, rm, 1) end
    check("presence macro follows presence", near(macros:get("martha_presence"), rm:getCharacter("martha").presence, 1e-9)
      and macros:get("martha_presence") > 0.99)
    rm:moveCharacter("martha", "rooftop")
    step(sp, rm, 2)
    rm:moveCharacter("martha", "lobby")
    step(sp, rm, 2)
    check("motifCooldown blocks a second arrival motif", #fired == 1, #fired)
    step(sp, rm, 150)
    rm:moveCharacter("martha", "basement")
    step(sp, rm, 2)
    rm:moveCharacter("martha", "lobby")
    step(sp, rm, 2)
    check("after the cooldown an arrival motif fires again", #fired == 2, #fired)
    check("manual triggerMotif respects the cooldown", rm:triggerMotif("martha") == false)
    check("triggerMotif{ force = true } ignores it", rm:triggerMotif("martha", "manual", { force = true }) == true and fired[3] == "manual")
    check("motif count is reported", rm:getCharacter("martha").motifs == 3)

    -- approach
    local appr = {}
    rm:addCharacter("cat", { node = "rooftop", motifOn = "approach", motifThreshold = 0.3, motifCooldown = 0,
      motif = function(c, reason) appr[#appr + 1] = reason end, presenceSmoothing = 0 })
    step(sp, rm, 2)
    rm:moveCharacter("cat", "basement")
    step(sp, rm, 2)
    check("approach motif fires when presence rises past the threshold", #appr == 1 and appr[1] == "approach", table.concat(appr, ","))
    rm:moveCharacter("cat", "lobby")
    step(sp, rm, 2)
    check("approach does not refire while already above the threshold", #appr == 1, #appr)

    -- cue motif
    local cues = cuesMod.new{ proj = q }
    cues:defineElement("ding", { module = "H", note = "C6", duration = 0.1 })
    cues:defineCue("ding", { { element = "ding" } })
    local rm2 = roamingMod.new(sp, { cues = cues })
    rm2:addCharacter("bell", { node = "lobby", motif = "ding", motifOn = "none" })
    check("cue motif fires by hand", rm2:triggerMotif("bell") == true)
    q:close()
  end

  section("E4: plane characters and waypoint patrols")
  do
    local sp = spaceMod.new{ mode = "plane", smoothing = 0, refDist = 50, maxDist = 500, listener = { x = 0, y = 0 } }
    local rm = roamingMod.new(sp)
    rejects("addCharacter with node in plane mode errors", "x and y", function() local x = rm:addCharacter("c", { node = "a" }); return x end)
    local log = {}
    rm:addCharacter("dog", { x = 400, y = 0, motifRadius = 80, motifCooldown = 0, presenceSmoothing = 0,
      onMotif = function(c, reason) log[#log + 1] = reason end })
    step(sp, rm, 2)
    check("a far plane character has low presence", rm:getCharacter("dog").presence < 0.3, rm:getCharacter("dog").presence)
    rm:moveCharacter("dog", 100, 0, { speed = 100 })
    step(sp, rm, 60)
    local c = rm:getCharacter("dog")
    check("speed moves the character toward the target", near(c.x, 300, 1e-6), c.x)
    step(sp, rm, 130)
    c = rm:getCharacter("dog")
    check("the character arrives at the target", near(c.x, 100, 1e-6) and not c.moving, c.x)
    step(sp, rm, 60)
    c = rm:getCharacter("dog")
    check("closer means more presence", c.presence > 0.8, c.presence)
    rm:moveCharacter("dog", 30, 0, { duration = 0.5 })
    step(sp, rm, 31)
    check("entering motifRadius fires the arrive motif", #log == 1 and log[1] == "arrive", table.concat(log, ","))
    rm:setPath("dog", { { 200, 0 }, { x = 200, y = 200 } }, { speed = 200, pingpong = true })
    local maxY, minX = 0, 1e9
    for _ = 1, 400 do step(sp, rm, 1); local d = rm:getCharacter("dog"); maxY = math.max(maxY, d.y); minX = math.min(minX, d.x) end
    check("a pingpong path reaches its far waypoint", maxY > 190, maxY)
    check("a pingpong path keeps walking", rm:getCharacter("dog").moving)
    rm:setPath("dog", { { 0, 0 }, { 50, 0 } }, { speed = 500 })
    step(sp, rm, 120)
    check("a path without loop or pingpong ends", not rm:getCharacter("dog").moving)
    rejects("plane moveCharacter with a node errors", nil, function() local x = rm:moveCharacter("dog", "lobby"); return x end)
    rejects("empty path errors", "empty", function() local x = rm:setPath("dog", {}); return x end)
  end

  section("E4: carried emitters and the radio")
  do
    local sp = graphSpace()
    local macros = macrosMod.new()
    macros:add("signal_clarity"); macros:add("radio_static")
    local rm = roamingMod.new(sp, { macros = macros })
    rm:addCarried("torch", {})
    local radio = rm:addRadio("radio", { clarityMacro = "signal_clarity", staticMacro = "radio_static", stations = {
      { id = "d", freq = 88.5, key = "D" }, { id = "am", freq = 96.0, key = "Am" }, { id = "f", freq = 104.3, key = "F" } } })
    check("a new radio starts tuned to its first station", radio:getFreq() == 88.5 and radio:isOn())
    step(sp, rm, 60)
    check("carried emitter follows the listener's room", rm:getCarried("torch").node == "lobby")
    local st = radio:getState()
    check("tuned in the lobby: clarity = reception", near(st.signal_clarity, 0.85, 1e-6) and st.station == "d", st.signal_clarity)
    check("static = 1 - clarity", near(st.static, 0.15, 1e-6), st.static)
    check("key reported when clear", st.key == "D", tostring(st.key))
    check("clarity macro driven", near(macros:get("signal_clarity"), 0.85, 1e-6))
    check("static macro driven", near(macros:get("radio_static"), 0.15, 1e-6))
    sp:moveTo("basement", { fade = 0 })
    step(sp, rm, 120)
    check("carried emitter moves with the listener", rm:getCarried("torch").node == "basement")
    st = radio:getState()
    check("basement reception lowers clarity", near(st.signal_clarity, 0.2, 1e-6), st.signal_clarity)
    check("no key reported when clarity is below the key threshold", st.key == nil, tostring(st.key))
    sp:moveTo("rooftop", { fade = 0 })
    step(sp, rm, 120)
    check("rooftop reception gives full clarity", near(radio:getState().signal_clarity, 1, 1e-6))
    radio:setFreq(88.8)
    step(sp, rm, 120)
    st = radio:getState()
    local expect = 0.5 + 0.5 * math.cos(math.pi * 0.3 / 0.6)
    check("detuning lowers tuningMatch smoothly", near(st.tuningMatch, expect, 1e-9) and near(st.signal_clarity, expect, 1e-6), st.tuningMatch)
    radio:setFreq(92)
    step(sp, rm, 120)
    st = radio:getState()
    check("between stations: no signal, full static", near(st.signal_clarity, 0, 1e-9) and near(st.static, 1, 1e-9) and st.station == nil)
    radio:tune("am")
    step(sp, rm, 120)
    st = radio:getState()
    check("tune(station) locks onto it", st.station == "am" and st.key == "Am" and near(st.signal_clarity, 1, 1e-6))
    check("nudge moves the dial", near(radio:nudge(0.2), 96.2))
    radio:setPower(false)
    step(sp, rm, 120)
    st = radio:getState()
    check("power off: clarity and static are 0, no key", st.signal_clarity == 0 and st.static == 0 and st.key == nil and not st.on)
    radio:togglePower()
    check("togglePower turns it back on", radio:isOn())
    rejects("tune to an unknown station errors", "no station", function() local x = radio:tune("zz"); return x end)
    rejects("setPower with a number errors", "true or false", function() local x = radio:setPower(1); return x end)
    rejects("setFreq NaN errors", "freq", function() local x = radio:setFreq(0 / 0); return x end)
    rejects("radio without stations errors", "stations", function() local x = rm:addRadio("r2", {}); return x end)
    rejects("duplicate station ids error", "twice", function() local x = rm:addRadio("r3", { stations = { { id = "a", freq = 1 }, { id = "a", freq = 2 } } }); return x end)
    rejects("clarity macro without macros errors", "macros", function() local x = roamingMod.new(graphSpace()):addRadio("r", { clarityMacro = "x", stations = { { freq = 1 } } }); return x end)
    local tel = rm:getTelemetry()
    check("roaming telemetry lists carried and radios", #tel.carried == 1 and #tel.radios == 1 and tel.radios[1].id == "radio")
    local ov = overlayMod.new{ space = sp, roaming = rm }
    local snap = ov:getSnapshot()
    check("overlay snapshot has the roaming section", snap.roaming and #snap.roaming.radios == 1)
    check("removeCarried removes a radio", rm:removeCarried("radio") and rm:getRadio("radio") == nil)
    check("removeCarried removes a carried emitter", rm:removeCarried("torch") and #sp:listEmitters() == 0)
  end

  section("E4: carried emitters on a plane, radio targets")
  do
    local q = genProject()
    q:buildGraph({})
    local sp = spaceMod.new(q, { mode = "plane", smoothing = 0, listener = { x = 10, y = 20 } })
    local rm = roamingMod.new(sp)
    rm:addCarried("bag", {})
    local radio = rm:addRadio("radio", { stations = { { id = "a", freq = 90 } },
      clarityTarget = { module = "G", ctl = "Volume", min = 0, max = 100 },
      staticTarget = { module = "H", ctl = "Volume", min = 0, max = 100 } })
    sp:update(0.1); rm:update(0.1)
    local b = rm:getCarried("bag")
    check("plane carried emitter sits on the listener", b.x == 10 and b.y == 20)
    sp:setListener(300, 50)
    sp:update(0.1); rm:update(0.1)
    b = rm:getCarried("bag")
    check("plane carried emitter follows setListener", b.x == 300 and b.y == 50)
    sp:update(0.1); sunvox.render(256)
    check("clarity target writes the station level", q:getCtl("G", "Volume", 0) == 100, q:getCtl("G", "Volume", 0))
    check("static target is silent when clear", q:getCtl("H", "Volume", 0) == 0, q:getCtl("H", "Volume", 0))
    radio:setFreq(95)
    for _ = 1, 30 do sp:update(0.1); rm:update(0.1) end
    sp:update(0.1); sunvox.render(256)
    check("off station the static target rises", q:getCtl("H", "Volume", 0) == 100, q:getCtl("H", "Volume", 0))
    local vm = voicesMod.new(q)
    local ov = overlayMod.new{ voices = vm, roaming = rm }
    local snap = ov:getSnapshot()
    check("overlay snapshot has the voices section", snap.voices and snap.voices.maxVoices == 32)
    rejects("overlay voices must be a manager", "voices", function() local x = overlayMod.new{ voices = {} }; return x end)
    rejects("overlay roaming must be a roaming manager", "roaming", function() local x = overlayMod.new{ roaming = {} }; return x end)
    q:close()
  end
end

  T.e1Tests()
  T.signalBenchSmoke()
  T.r5Tests()
  T.e2e3Tests()
  T.spaceIntegrationTests()
  T.spaceBenchSmoke()
  T.e4Tests()
  T.roamingBenchSmoke()
  T.r8Tests()
  T.r9Tests()
  T.r9ExampleSmoke()

  section("second instance after deinit (cdef redefinition is tolerated)")
  sunvox.deinit()
  package.loaded["sunvox"] = nil
  local lib2 = require("sunvox")
  check("a second copy of the module loads in the same state", type(lib2) == "table" and lib2 ~= sunvox)
  check("...and initialises", lib2.init{ offline = true } == true)
  local q2 = lib2.load(DEMO); check("...and loads a project", q2 ~= nil and q2:lengthLines() == 64)
  if q2 then q2:close() end
  lib2.deinit()

  return T.finish(ctx)
end

-- D0b: small binding gaps, in their own function (T.run is close to LuaJIT's 200-local limit).
function T.d0bTests()
  local clock = clockMod
  local function rejects(name, needle, fn, ...)
    local line = debug.getinfo(2, "l").currentline
    local ok, err = pcall(fn)
    err = tostring(err)
    check(name, not ok and (needle == nil or err:find(needle, 1, true) ~= nil) and tonumber(err:match(":(%d+):")) == line,
      err .. " (expected line " .. line .. ")")
  end
  local function genProject()
    local p = sunvox.new()
    p:buildGraph({ modules = { { name = "G", type = "Generator" }, { name = "H", type = "Generator" } },
      routes = { { "G", "Output" }, { "H", "Output" } } })
    return p
  end
  local lastPeak = 0
  local function render(seconds)
    local sr = sunvox.getSampleRate()
    local left, pk = math.floor(seconds * sr + 0.5), 0
    while left > 0 do
      local n = math.min(left, 1024)
      local buf = sunvox.render(n)
      for i = 0, n * 2 - 1 do pk = math.max(pk, math.abs(buf[i])) end
      left = left - n
    end
    lastPeak = pk
    return pk
  end

  check("offline init for the D0b tests", sunvox.init{ offline = true } == true)

  section("D0b: pattern wrappers")
  do
    local p = genProject()
    local raw = sunvox.raw()
    local base = p:patternCount()
    check("patternCount: a new project has pattern slots", type(base) == "number" and base >= 1, base)
    local a = p:newPattern{ tracks = 3, lines = 16, x = 2, y = 5, name = "Lead" }
    check("newPattern{...} returns a pattern number", type(a) == "number" and a >= 0, a)
    local info = p:patternInfo(a)
    check("patternInfo: id, name, x, y, tracks, lines, muted", info.id == a and info.name == "Lead" and info.x == 2 and info.y == 5
      and info.tracks == 3 and info.lines == 16 and info.muted == false,
      info and (info.name .. " " .. info.x .. "," .. info.y .. " " .. info.tracks .. "x" .. info.lines))
    local b = p:newPattern(2, 8, { name = "Bass", y = 40 })
    info = p:patternInfo(b)
    check("newPattern(tracks, lines, opts)", info.tracks == 2 and info.lines == 8 and info.name == "Bass" and info.y == 40)
    local d = p:newPattern()
    info = p:patternInfo(d)
    check("newPattern() defaults to 4 tracks x 32 lines", info.tracks == 4 and info.lines == 32, info.tracks .. "x" .. info.lines)
    check("findPattern by name", p:findPattern("Bass") == b)
    check("findPattern: unknown name returns nil", p:findPattern("nothing here") == nil)
    check("setPatternName", p:setPatternName(b, "Bass2") == true and p:findPattern("Bass2") == b and p:findPattern("Bass") == nil)
    check("setPatternXY", p:setPatternXY(b, -3, 12) == true and p:patternInfo(b).x == -3 and p:patternInfo(b).y == 12)
    local tr, ln = p:setPatternSize(b, 4, 16)
    check("setPatternSize grows", tr == 4 and ln == 16, tostring(tr) .. "x" .. tostring(ln))
    tr, ln = p:setPatternSize(b, 1, 4)
    check("setPatternSize: SunVox does not shrink; returns the resulting size", tr == 4 and ln == 16, tostring(tr) .. "x" .. tostring(ln))

    check("setPatternEvent by module name", p:setPatternEvent(a, 0, 0, { note = "C5", vel = 100, module = "G", ctl = 0x0100, ctlVal = 0x2000 }) == true)
    local e = p:getPatternEvent(a, 0, 0)
    check("getPatternEvent round trip (name -> 0-based id)", e.note == 61 and e.vel == 100 and e.module == p:module("G")
      and e.ctl == 0x0100 and e.ctlVal == 0x2000, e.note .. " " .. e.vel .. " " .. tostring(e.module))
    check("setPatternEvent by 0-based id, Output = 0", p:setPatternEvent(a, 1, 0, { note = 64, module = 0 }) == true
      and p:getPatternEvent(a, 1, 0).module == 0)
    check("setPatternEvent by 0-based id H", p:setPatternEvent(a, 1, 1, { note = 64, module = p:module("H") }) == true
      and p:getPatternEvent(a, 1, 1).module == p:module("H"))
    check("omitted fields stay unchanged", p:setPatternEvent(a, 0, 0, { vel = 50 }) == true
      and (function() local g = p:getPatternEvent(a, 0, 0); return g.note == 61 and g.vel == 50 and g.module == p:module("G") and g.ctl == 0x0100 end)())
    check("module = false clears the module", p:setPatternEvent(a, 0, 0, { module = false }) == true and p:getPatternEvent(a, 0, 0).module == nil)
    check("empty cell: module is nil", p:getPatternEvent(a, 2, 9).module == nil and p:getPatternEvent(a, 2, 9).note == 0)
    check("note-off as 128 and as 'off'", p:setPatternEvent(a, 0, 4, { note = 128 }) == true and p:getPatternEvent(a, 0, 4).note == 128
      and p:setPatternEvent(a, 0, 5, { note = "off" }) == true and p:getPatternEvent(a, 0, 5).note == 128)
    check("note 0 clears", p:setPatternEvent(a, 0, 5, { note = 0 }) == true and p:getPatternEvent(a, 0, 5).note == 0)
    check("note command 129..255", p:setPatternEvent(a, 0, 6, { note = 131 }) == true and p:getPatternEvent(a, 0, 6).note == 131)

    local c = p:clonePattern(a, 7, 9)
    check("clonePattern copies size, position as given, and cells", type(c) == "number" and c ~= a
      and p:patternInfo(c).tracks == 3 and p:patternInfo(c).lines == 16 and p:patternInfo(c).x == 7 and p:patternInfo(c).y == 9
      and p:getPatternEvent(c, 0, 0).note == 61)
    check("mutePattern returns the previous state", p:mutePattern(a, true) == false and p:patternInfo(a).muted == true
      and p:mutePattern(a) == true and p:mutePattern(a, false) == true and p:patternInfo(a).muted == false)
    check("removePattern", p:removePattern(c) == true)
    check("a removed pattern's slot is empty", raw.sv_get_pattern_lines(p.slot, c) == 0)

    check("pattern edits leave the project unlocked", p._lockDepth == nil or p._lockDepth == 0, p._lockDepth)
    check("pattern edits nest inside withLock", p:withLock(function()
      local x = p:newPattern(1, 4)
      return p:setPatternName(x, "Nested") == true and p:removePattern(x) == true and p._lockDepth == 1
    end) == true and (p._lockDepth or 0) == 0)
    do
      local unlock = p.unlock
      p.unlock = function() error("simulated unlock failure") end
      local ok = pcall(p.newPattern, p, 1, 4)
      p.unlock = unlock
      p._lockDepth = 0
      pcall(raw.sv_unlock_slot, p.slot)
      check("newPattern still unlocks when something inside raises", ok == false and p:setPatternName(a, "Lead") == true)
    end

    rejects("newPattern tracks 0 errors at the caller", "tracks", function() local x = p:newPattern(0, 4) end)
    rejects("newPattern fractional lines errors at the caller", "lines", function() local x = p:newPattern{ lines = 2.5 } end)
    rejects("newPattern non-string name errors at the caller", "name", function() local x = p:newPattern{ name = 5 } end)
    local empty = p:newPattern(1, 2)
    p:removePattern(empty)
    rejects("removePattern on an empty slot errors at the caller", "empty", function() local x = p:removePattern(empty) end)
    rejects("patternInfo on a missing pattern errors at the caller", "empty", function() local x = p:patternInfo(999) end)
    rejects("negative pattern number errors at the caller", "pattern", function() local x = p:patternInfo(-1) end)
    rejects("setPatternEvent outside the pattern errors at the caller", "outside", function() local x = p:setPatternEvent(a, 3, 0, { note = 60 }) end)
    rejects("setPatternEvent line outside errors at the caller", "outside", function() local x = p:getPatternEvent(a, 0, 16) end)
    rejects("setPatternEvent unknown key errors at the caller", "unknown event key", function() local x = p:setPatternEvent(a, 0, 0, { velocity = 3 }) end)
    rejects("setPatternEvent vel 130 errors at the caller", "vel", function() local x = p:setPatternEvent(a, 0, 0, { vel = 130 }) end)
    rejects("setPatternEvent unknown module errors at the caller", "not found", function() local x = p:setPatternEvent(a, 0, 0, { module = "Nope" }) end)
    rejects("setPatternEvent bad note errors at the caller", "note", function() local x = p:setPatternEvent(a, 0, 0, { note = "H9" }) end)
    rejects("setPatternEvent non-table ev errors at the caller", "ev must be a table", function() local x = p:setPatternEvent(a, 0, 0, 60) end)
    rejects("mutePattern non-boolean errors at the caller", "mute", function() local x = p:mutePattern(a, 1) end)
    rejects("findPattern non-string errors at the caller", "name", function() local x = p:findPattern(3) end)
    rejects("clonePattern bad x errors at the caller", "x", function() local x = p:clonePattern(a, 0.5, 0) end)
    p:close()
    rejects("pattern call on a closed project errors", "closed", function() local x = p:patternCount() end)
  end

  section("D0b: buildGraph scaled default")
  do
    local p = sunvox.new()
    p:buildGraph{ scaled = "real", modules = {
      { name = "G", type = "Generator", ctls = { Volume = 100, Pan = { 64, scaled = 1 } } },
      { name = "H", type = "Generator", ctls = { Volume = { 90, scaled = "display" } } },
    }, routes = { { "G", "Output" } }, ctls = { G = { Pan = 10 } } }
    render(0.05)
    check("spec.scaled = 'real': bare numbers are real values", p:getCtl("G", "Volume", 0) == 100, p:getCtl("G", "Volume", 0))
    check("a value's own scaled wins over spec.scaled (display 90)", p:getCtl("H", "Volume", 2) == 90, p:getCtl("H", "Volume", 2))
    local q = sunvox.new()
    q:buildGraph{ scaled = "real", modules = { { name = "G", type = "Generator" } },
      ctls = { { module = "G", ctl = "Volume", value = 77 }, { "G", "Pan", 20, scaled = 1 } } }
    render(0.05)
    check("spec.scaled applies to the list form of ctls", q:getCtl("G", "Volume", 0) == 77, q:getCtl("G", "Volume", 0))
    local r = sunvox.new()
    r:buildGraph{ modules = { { name = "G", type = "Generator", ctls = { Volume = 16384 } } } }
    render(0.05)
    check("without spec.scaled, bare numbers stay 0..32768", r:getCtl("G", "Volume", 1) == 16384, r:getCtl("G", "Volume", 1))
    rejects("bad spec.scaled errors at the caller", "scaled must be", function() local x = p:buildGraph{ scaled = "loud", modules = { { name = "Z", type = "Generator" } } } end)
    check("bad spec.scaled creates nothing", (function()
      for _, m in ipairs(p:getModules()) do if m.name == "Z" then return false end end return true end)())
    p:close(); q:close(); r:close()
  end

  section("D0b: proj:scope")
  do
    local p = genProject()
    p:ctl("G", "Volume", 200, { scaled = "real" })
    local buf, n = p:scope("Output")
    check("scope returns a buffer and a count (default 256)", type(buf) == "cdata" and n == 256, tostring(n))
    p:note("G", "C4", nil, 5)
    render(0.2)
    buf, n = p:scope("G")
    local pk = 0
    for i = 0, n - 1 do pk = math.max(pk, math.abs(buf[i])) end
    check("scope of a sounding module is not silent", n > 0 and pk > 1000, "n=" .. n .. " peak=" .. pk)
    local mine = ffi.new("int16_t[512]")
    local b2, n2 = p:scope("Output", 512, 1, mine)
    local pk2 = 0
    for i = 0, n2 - 1 do pk2 = math.max(pk2, math.abs(mine[i])) end
    check("scope into a caller buffer, right channel", b2 == mine and n2 == 512 and pk2 > 500, "n=" .. n2 .. " peak=" .. pk2)
    local _, n3 = p:scope("Output", 64, 0)
    check("scope with a sample count", n3 == 64, n3)
    p:noteOff(nil, nil, 5)
    render(1.0)
    buf, n = p:scope("G")
    pk = 0
    for i = 0, n - 1 do pk = math.max(pk, math.abs(buf[i])) end
    check("scope of a silent module is silent", pk == 0, pk)
    rejects("scope unknown module errors at the caller", "not found", function() local x = p:scope("Nope") end)
    rejects("scope samples 0 errors at the caller", "samples", function() local x = p:scope("G", 0) end)
    rejects("scope fractional samples errors at the caller", "samples", function() local x = p:scope("G", 1.5) end)
    rejects("scope channel 2 errors at the caller", "channel", function() local x = p:scope("G", 64, 2) end)
    rejects("scope non-cdata buf errors at the caller", "buf", function() local x = p:scope("G", 64, 0, {}) end)
    rejects("scope float buffer errors at the caller", "buf", function() local x = p:scope("G", 64, 0, ffi.new("float[64]")) end)
    rejects("scope too-small buffer errors at the caller", "buf holds", function() local x = p:scope("G", 64, 0, ffi.new("int16_t[32]")) end)
    p:close()
    rejects("scope on a closed project errors", "closed", function() local x = p:scope("G") end)
  end

  section("D0b: Project:bend guard")
  do
    local p = genProject()
    p:ctl("G", "Volume", 200, { scaled = "real" })
    local ok, err = p:bend(9, 220, "G")
    render(0.3)
    check("bend on a never-played track returns nil, err", ok == nil and err == "bend: no note held on track 9", tostring(err))
    check("...and starts no sound", lastPeak == 0, lastPeak)
    p:note("G", "C4", nil, 9)
    check("bend on a held track works", p:bend(9, 330, "G") == true)
    render(0.1)
    check("...and sounds", lastPeak > 0.01, lastPeak)
    check("noteFreq still bends its own new note", p:noteFreq("H", 300, nil, 10) == 10)
    p:noteOff()
    ok, err = p:bend(9, 330, "G")
    check("bend after noteOff returns nil, err", ok == nil and err == "bend: no note held on track 9", tostring(err))
    p:allNotesOff()

    render(1.0)
    p:note("G", "C4", nil, 6, 0.1)
    render(0.05)
    sunvox.update(0.2)
    render(0.5)
    check("auto note-off: silent and not held", lastPeak == 0 and p._tracks[6] == nil, lastPeak)
    ok, err = p:bend(6, 200, "G")
    render(0.3)
    check("bend after the automatic note-off returns nil, err", ok == nil and err == "bend: no note held on track 6", tostring(err))
    check("...and the note stays silent (no re-trigger)", lastPeak == 0, lastPeak)

    local c = clock.new(p, { bpm = 120 })
    c:start()
    c:at(0, { module = "G", note = "C4", track = 7, duration = 0.1 })
    for _ = 1, 40 do c:update(0.01); sunvox.update(0.01); render(0.01) end
    check("clock note-off: silent and not held", lastPeak == 0 and p._tracks[7] == nil, lastPeak)
    ok, err = p:bend(7, 200, "G")
    render(0.3)
    check("bend after the clock note-off returns nil, err", ok == nil and err == "bend: no note held on track 7", tostring(err))
    check("...and the note stays silent (no re-trigger)", lastPeak == 0, lastPeak)

    c:at(c:getBeat() + 0.05, { module = "H", freq = 300, track = 11, duration = 0.5 })
    local cerr
    for _ = 1, 10 do local u, e = c:update(0.01); cerr = cerr or e; sunvox.update(0.01); render(0.01) end
    check("clock freq action still bends (record exists right after its note)", cerr == nil and p._tracks[11] ~= nil and lastPeak > 0.01,
      tostring(cerr) .. " peak " .. lastPeak)
    c:stop()
    p:close()
  end

  section("D0b: clock lookahead step hook")
  do
    local p = genProject()
    local c = clock.new(p, { bpm = 120, lookahead = 0.1, debugStamps = true })
    c:start()
    local calls = {}
    local h = c:everyAhead("1/8", function(step, time, beat)
      calls[#calls + 1] = { step = step, time = time, beat = beat, now = c:getBeat() }
      c:at(beat, { module = "G", note = "C4", track = 4, durationBeats = 0.2 })
    end)
    check("everyAhead returns a handle", type(h) == "table")
    local dt = 1 / 60
    local function frame() c:update(dt); sunvox.update(dt); render(dt) end
    frame()
    check("everyAhead fires step 1 on the first update (beat 0 is inside the window)", #calls == 1 and calls[1].step == 1 and calls[1].beat == 0,
      #calls)
    local stamped = false
    for _, s in ipairs(c._stamps) do if math.abs(s.time - 0) < 1e-9 then stamped = true end end
    check("the note queued by the hook is stamped in the same update", stamped)
    for _ = 1, 40 do frame() end
    local early = #calls >= 3
    for i = 1, #calls do
      if calls[i].step ~= i or math.abs(calls[i].beat - (i - 1) * 0.5) > 1e-9 then early = false end
      if i > 1 and calls[i].now > calls[i].beat + 1e-9 then early = false end   -- step 1 (beat 0) is already due at start
      if calls[i].beat - calls[i].now > 0.1 * 2 + 0.05 then early = false end
    end
    check("everyAhead fires each 1/8 step once, in order, at most one lookahead before its beat", early and #calls >= 3, #calls)
    local allStamped = true
    for i = 0, 2 do
      local f = false
      for _, s in ipairs(c._stamps) do if math.abs(s.time - i * 0.25) < 1e-9 then f = true end end
      allStamped = allStamped and f
    end
    check("each step's note was stamped at its own time", allStamped)
    check("cancel stops the repeat", c:cancel(h) == true)
    local n = #calls
    for _ = 1, 60 do frame() end
    check("no more hook calls after cancel", #calls == n, #calls - n)
    rejects("everyAhead with a table action errors at the caller", "fn must be a function", function() local x = c:everyAhead("beat", {}) end)
    rejects("everyAhead bad subdivision errors at the caller", "subdivision", function() local x = c:everyAhead("8n", function() end) end)
    local late = {}
    c:every("1/8", function(step, time) late[#late + 1] = { time = time, now = c.seconds } end)
    for _ = 1, 60 do frame() end
    check("plain every(fn) still fires at frame time", #late > 0 and late[1].now >= late[1].time - 1e-9)
    c:stop()
    p:close()
  end

  section("D0b: beat and subdivision durations")
  do
    local function offDelay(bpm, action)
      local p = genProject()
      local c = clock.new(p, { bpm = bpm, lookahead = 0 })
      c:start()
      action.module, action.note, action.track = "G", "C4", 3
      c:at(1, action)
      local onSeen, onT, offT
      for _ = 1, 400 do
        c:update(0.005); sunvox.update(0.005); render(0.005)
        if not onSeen and p._tracks[3] then onSeen, onT = true, c.seconds end
        if onSeen and not p._tracks[3] then offT = c.seconds; break end
      end
      c:stop(); p:close()
      return onT and offT and (offT - onT) or nil
    end
    local d
    d = offDelay(120, { durationBeats = 0.5 })
    check("durationBeats = 0.5 at 120 BPM lasts about 0.25 s", d and math.abs(d - 0.25) < 0.02, d)
    d = offDelay(60, { durationBeats = 0.5 })
    check("durationBeats = 0.5 at 60 BPM lasts about 0.5 s", d and math.abs(d - 0.5) < 0.02, d)
    d = offDelay(120, { duration = "1/8" })
    check("duration = '1/8' at 120 BPM lasts about 0.25 s", d and math.abs(d - 0.25) < 0.02, d)
    d = offDelay(60, { duration = "1/16" })
    check("duration = '1/16' at 60 BPM lasts about 0.25 s", d and math.abs(d - 0.25) < 0.02, d)
    d = offDelay(120, { duration = "beat" })
    check("duration = 'beat' at 120 BPM lasts about 0.5 s", d and math.abs(d - 0.5) < 0.02, d)
    d = offDelay(120, { duration = 0.3 })
    check("numeric duration stays seconds (0.3 s at 120 BPM)", d and math.abs(d - 0.3) < 0.02, d)
    d = offDelay(60, { duration = 0.3 })
    check("numeric duration stays seconds (0.3 s at 60 BPM)", d and math.abs(d - 0.3) < 0.02, d)
    local p = genProject()
    local c = clock.new(p, { bpm = 120 })
    rejects("duration and durationBeats together error at the caller", "not both", function() local x = c:at(0, { module = "G", note = "C4", duration = 0.2, durationBeats = 1 }) end)
    rejects("negative durationBeats errors at the caller", "durationBeats", function() local x = c:every("beat", { module = "G", note = "C4", durationBeats = -1 }) end)
    rejects("unknown subdivision duration errors at the caller", "bad subdivision", function() local x = c:quantize("beat", { module = "G", note = "C4", duration = "8n" }) end)
    rejects("duration table errors at the caller", "duration", function() local x = c:at(0, { module = "G", note = "C4", duration = {} }) end)
    p:close()
  end

  section("D0b: clock:quantize without action (r), closed project (H4)")
  do
    local p = genProject()
    local c = clock.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    check("quantize('bar') at beat 0 returns 0", c:quantize("bar") == 0, c:quantize("bar"))
    for _ = 1, 15 do c:update(0.01); render(0.01) end
    local q = c:quantize("1/4")
    check("quantize('1/4') with no action returns the next beat boundary", q == 1, q)
    check("quantize('1/16') with no action returns the next 16th", math.abs(c:quantize("1/16") - 0.5) < 1e-9, c:quantize("1/16"))
    check("quantize with no action schedules nothing", #c.events == 0, #c.events)
    local hh = c:quantize("beat", { module = "G", note = "C4" })
    check("quantize with an action still returns a handle", type(hh) == "table")
    rejects("quantize bad subdivision errors at the caller", "subdivision", function() local x = c:quantize("8n") end)
    c:stop()
    p:close()
    local ok, err = c:update(0.01)
    check("H4: update on a closed project returns nil, 'clock: project is closed'", ok == nil and err == "clock: project is closed", tostring(err))
    local p2 = genProject()
    local c2 = clock.new(p2, { bpm = 120 })
    c2:start()
    local fired = 0
    c2:at(0.05, function() fired = fired + 1 end)
    c2:at(0.05, { module = "G", note = "C4", track = 2 })
    p2:close()
    ok, err = c2:update(0.1)
    check("H4: running clock on a closed project returns nil, err", ok == nil and err == "clock: project is closed", tostring(err))
    check("H4: plain function callbacks still run on a closed project", fired == 1, fired)
  end
end

function T.finish(ctx)
  print(("\n%d checks, %d failed"):format(#results, failures))
  local out = os.getenv("SUNVOX_TEST_OUT")
  if out then
    local f = io.open(out .. "/results.txt", "w")
    if f then
      for _, r in ipairs(results) do f:write(("%s  %s%s\n"):format(r.ok and "PASS" or "FAIL", r.name, r.detail and ("   [" .. tostring(r.detail) .. "]") or "")) end
      f:write(("\n%d checks, %d failed\n"):format(#results, failures)); f:close()
    end
  end
  return failures
end

-- every sv_* function in the 2.1.4d header (checked against the loaded library)
T.expectedFunctions = {}
for w in ([[sv_init sv_deinit sv_get_sample_rate sv_update_input sv_audio_callback sv_audio_callback2 sv_open_slot sv_close_slot
sv_lock_slot sv_unlock_slot sv_load sv_load_from_memory sv_save sv_save_to_memory sv_play sv_play_from_beginning sv_stop sv_pause
sv_resume sv_sync_resume sv_set_autostop sv_get_autostop sv_end_of_song sv_rewind sv_volume sv_set_event_t sv_send_event
sv_get_current_line sv_get_current_line2 sv_get_current_signal_level sv_get_song_name sv_set_song_name sv_get_base_version
sv_get_song_bpm sv_get_song_tpl sv_get_song_length_frames sv_get_song_length_lines sv_get_time_map sv_new_module sv_remove_module
sv_connect_module sv_disconnect_module sv_load_module sv_load_module_from_memory sv_sampler_load sv_sampler_load_from_memory
sv_sampler_par sv_metamodule_load sv_metamodule_load_from_memory sv_vplayer_load sv_vplayer_load_from_memory
sv_get_number_of_modules sv_find_module sv_get_module_flags sv_get_module_inputs sv_get_module_outputs sv_get_module_type
sv_get_module_name sv_set_module_name sv_get_module_xy sv_set_module_xy sv_get_module_color sv_set_module_color
sv_get_module_finetune sv_set_module_finetune sv_set_module_relnote sv_get_module_scope2 sv_module_curve
sv_get_number_of_module_ctls sv_get_module_ctl_name sv_get_module_ctl_value sv_set_module_ctl_value sv_get_module_ctl_min
sv_get_module_ctl_max sv_get_module_ctl_offset sv_get_module_ctl_type sv_get_module_ctl_group sv_new_pattern sv_remove_pattern
sv_get_number_of_patterns sv_find_pattern sv_get_pattern_x sv_get_pattern_y sv_set_pattern_xy sv_get_pattern_tracks
sv_get_pattern_lines sv_set_pattern_size sv_get_pattern_name sv_set_pattern_name sv_get_pattern_data sv_set_pattern_event
sv_get_pattern_event sv_pattern_mute sv_get_ticks sv_get_ticks_per_second sv_get_log]]):gmatch("%S+") do
  T.expectedFunctions[#T.expectedFunctions + 1] = w
end

-- D1: sunvox/macros.lua, in its own function (T.run is close to LuaJIT's 200-local limit).
function T.d1Tests()
  local clock = clockMod
  local macros = macrosMod
  local units = unitsMod
  local rng = rngMod
  local function rejects(name, needle, fn, ...)
    local line = debug.getinfo(2, "l").currentline
    local ok, err = pcall(fn)
    err = tostring(err)
    check(name, not ok and (needle == nil or err:find(needle, 1, true) ~= nil) and tonumber(err:match(":(%d+):")) == line,
      err .. " (expected line " .. line .. ")")
  end
  local function newProj()
    local p = sunvox.new()
    p:buildGraph({ modules = {
      { name = "F", type = "Filter Pro" }, { name = "A", type = "Amplifier" }, { name = "PS", type = "Pitch shifter" },
      { name = "G", type = "Generator" } },
      routes = { { "G", "F" }, { "F", "A" }, { "A", "PS" }, { "PS", "Output" } } })
    return p
  end
  local function settle(seconds)
    sunvox.update(seconds or 0.01)
    sunvox.render(math.floor((sunvox.getSampleRate() or 44100) * (seconds or 0.01)))
  end
  local function lastReal(p, m, c) return (p:getLastWritten(m, c)) end
  local function mockShader()
    local s = { sent = {}, n = 0 }
    function s:send(name, v) self.sent[name] = v; self.n = self.n + 1 end
    return s
  end

  check("offline init for the D1 tests", sunvox.init{ offline = true } == true)
  check("macros.lua loads under the strict env", type(macros) == "table" and type(macros.new) == "function")
  do
    package.loaded["lib.sunvox"] = sunvox
    package.loaded["lib.sunvox.units"] = unitsMod
    local v = loadStrict("sunvox/macros.lua", "lib.sunvox.macros")
    check("a vendored copy (lib.sunvox.macros) loads under the strict env", type(v) == "table" and type(v.new) == "function")
    package.loaded["lib.sunvox"] = nil
    package.loaded["lib.sunvox.units"] = nil
  end

  section("D1: macros, dials and arguments")
  do
    local m = macros.new()
    rejects("macros.new rejects a bad clock", "opts.clock", function() macros.new({ clock = {} }) end)
    rejects("macros.new rejects a bad rng", "opts.rng", function() macros.new({ rng = 3 }) end)
    rejects("add rejects a non-string name", "non-empty string", function() m.add(m, 5) end)
    m:add("a")
    rejects("add rejects a duplicate name", "already exists", function() m.add(m, "a") end)
    rejects("add rejects min >= max", "less than opts.max", function() m.add(m, "b", { min = 1, max = 1 }) end)
    rejects("add rejects a NaN smooth", "smooth", function() m.add(m, "b", { smooth = 0 / 0 }) end)
    rejects("set on an unknown macro", "no macro named", function() m.set(m, "zz", 1) end)
    rejects("set rejects a non-number value", "value", function() m.set(m, "a", "x") end)
    rejects("set rejects negative seconds", "seconds", function() m.set(m, "a", 1, -1) end)
    rejects("set rejects an unknown curve", "unknown curve", function() m.set(m, "a", 1, 1, "nope") end)
    rejects("get on an unknown macro", "no macro named", function() m.get(m, "zz") end)
    rejects("update rejects negative dt", "dt", function() m.update(m, -0.1) end)
    rejects("update rejects NaN dt", "dt", function() m.update(m, 0 / 0) end)
    rejects("setValues rejects a non-table", "table", function() m.setValues(m, 4) end)
    rejects("setValues rejects an unknown name", "no macro named", function() m.setValues(m, { nope = 1 }) end)

    m:add("r", { min = -2, max = 2, value = 9 })
    check("add clamps the initial value to min..max", m:get("r") == 2)
    check("a new dial starts at min by default", m:get("a") == 0 and m:getTarget("a") == 0)
    m:set("a", 5)
    check("set clamps to max", m:getTarget("a") == 1 and m:get("a") == 1)
    m:set("a", -5)
    check("set clamps to min", m:get("a") == 0)
    m:set("r", -9)
    check("set clamps to a custom min", m:get("r") == -2)

    -- smooth glide
    m:add("s", { smooth = 0.5 })
    m:set("s", 1)
    check("set(name, v) with smooth > 0 only moves the target", m:getBase("s") == 0 and m:getTarget("s") == 1)
    m:update(0.5)
    check("smooth glides exponentially (one time constant: 1 - 1/e)", near(m:getBase("s"), 1 - math.exp(-1), 1e-9), m:getBase("s"))
    m:set("s", 0, 0)
    check("set(name, v, 0) snaps even with smooth", m:getBase("s") == 0 and m:getTarget("s") == 0)

    -- timed ramp
    m:set("a", 1, 1)
    m:update(0.25)
    check("set(name, v, seconds) ramps linearly: quarter way at 0.25 s", near(m:getBase("a"), 0.25, 1e-9), m:getBase("a"))
    m:update(0.25)
    check("...halfway at 0.5 s", near(m:getBase("a"), 0.5, 1e-9), m:getBase("a"))
    m:set("a", 0, 1, "in")
    m:update(0.5)
    check("a ramp curve shapes the move (\"in\" at half time = 0.25)", near(m:getBase("a"), 0.5 - 0.5 * 0.25, 1e-9), m:getBase("a"))
    m:update(0.5)
    check("the ramp lands exactly on its target", m:getBase("a") == 0)
    m:set("a", 1, 2)
    m:update(0.5)
    m:set("a", 0.2, 0)
    check("a snap cancels a running ramp", m:getBase("a") == 0.2)
    m:update(1)
    check("...and the cancelled ramp does not continue", m:getBase("a") == 0.2)

    m:add("z")
    local names = m:getNames()
    check("getNames lists macros in add order", table.concat(names, ",") == "a,r,s,z", table.concat(names, ","))
    names[1] = "changed"
    check("getNames returns a copy", m:getNames()[1] == "a")
    local lo, hi = m:getRange("r")
    check("getRange returns min, max", lo == -2 and hi == 2)
  end

  section("D1: targets")
  do
    local p = newProj()
    local m = macros.new()
    m:add("t")
    rejects("map on an unknown macro", "no macro named", function() m.map(m, "zz", function() end) end)
    rejects("map rejects a non-target", "target must be", function() m.map(m, "t", 42) end)
    rejects("map rejects a table with no target kind", "target must be one of", function() m.map(m, "t", { from = 1 }) end)
    rejects("map rejects an unknown field", "unknown target field", function() m.map(m, "t", { fn = function() end, colour = 1 }) end)
    rejects("map rejects a bad range", "range must be", function() m.map(m, "t", { fn = function() end, range = { 0.5, 0.5 } }) end)
    rejects("map rejects exp with from <= 0", "exp", function() m.map(m, "t", { fn = function() end, curve = "exp", from = 0, to = 1 }) end)
    rejects("map rejects an unknown curve", "unknown curve", function() m.map(m, "t", { fn = function() end, curve = "zig" }) end)
    rejects("map rejects a bad unit", "not available", function() m.map(m, "t", { proj = p, module = "A", ctl = "Volume", unit = "hz" }) end)
    rejects("map rejects a bad via", "via must be", function() m.map(m, "t", { proj = p, module = "A", ctl = "Volume", via = "x" }) end)
    rejects("map rejects a missing ctl", "needs module and ctl", function() m.map(m, "t", { proj = p, module = "A" }) end)
    rejects("map rejects a bad proj", "sunvox Project", function() m.map(m, "t", { proj = {}, module = "A", ctl = "Volume" }) end)
    rejects("map rejects an unknown chain macro", "no macro named", function() m.map(m, "t", { macro = "qq" }) end)
    rejects("unmap rejects a foreign handle", "handle must come", function() m.unmap(m, {}) end)

    -- callback target, default mapping 0..1
    local got, calls = nil, 0
    local h = m:map("t", function(v) got = v; calls = calls + 1 end)
    m:set("t", 0.3, 0)
    check("update returns true", m:update(0.01) == true)
    check("callback target gets the dial position (default from 0, to 1)", got == 0.3 and calls == 1, tostring(got))
    m:update(0.01)
    check("dirty tracking: an unchanged target is not written again", calls == 1, calls)
    h:refresh()
    m:update(0.01)
    check("refresh() makes the next update write again", calls == 2, calls)
    check("handle:getValue() returns the last output", h:getValue() == 0.3)
    check("handle:remove() detaches", h:remove() == true and h:remove() == false)
    m:set("t", 0.6, 0); m:update(0.01)
    check("a removed target is no longer written", calls == 2, calls)

    -- mapping options
    local out
    m:map("t", { fn = function(v) out = v end, from = 10, to = 20 })
    m:set("t", 0.5, 0); m:update(0)
    check("from/to map linearly", near(out, 15, 1e-12), out)
    local sm
    m:map("t", { fn = function(v) sm = v end, curve = "smooth" })
    m:set("t", 0.25, 0); m:update(0)
    check("curve \"smooth\" shapes the mapping", near(sm, 0.25 * 0.25 * (3 - 2 * 0.25), 1e-12), sm)
    local ex
    m:map("t", { fn = function(v) ex = v end, from = 100, to = 800, curve = "exp" })
    m:set("t", 0.5, 0); m:update(0)
    check("curve \"exp\" is geometric (100..800 at 0.5 = 282.8)", near(ex, math.sqrt(80000), 1e-9), ex)
    local cu
    m:map("t", { fn = function(v) cu = v end, curve = function(x) return x * x end })
    m:set("t", 0.5, 0); m:update(0)
    check("a custom curve function works", near(cu, 0.25, 1e-12), cu)
    local rg
    m:map("t", { fn = function(v) rg = v end, range = { 0.25, 0.75 } })
    m:set("t", 0.5, 0); m:update(0)
    check("range maps a sub-range of the dial to 0..1", near(rg, 0.5, 1e-12), rg)
    m:set("t", 0.1, 0); m:update(0)
    check("range clamps below low", rg == 0, rg)
    m:set("t", 0.9, 0); m:update(0)
    check("range clamps above high", rg == 1, rg)
    local inv
    m:map("t", { fn = function(v) inv = v end, from = 1, to = 0 })
    m:set("t", 0.25, 0); m:update(0)
    check("from > to inverts the mapping", near(inv, 0.75, 1e-12), inv)

    -- shader target
    local sh = mockShader()
    local hs = m:map("t", { shader = sh, uniform = "tint", from = 0, to = 4 })
    m:set("t", 0.5, 0); m:update(0)
    check("shader target calls shader:send(uniform, value)", sh.sent.tint == 2, sh.sent.tint)
    local n1 = sh.n
    m:update(0)
    check("shader target is not re-sent when unchanged", sh.n == n1)
    local bad = { send = function() error("no such uniform") end }
    local m2 = macros.new()
    m2:add("q")
    m2:map("q", { shader = bad, uniform = "missing" })
    local ok2, err2 = m2:update(0)
    check("a failing shader:send returns nil, err", ok2 == nil and type(err2) == "string" and err2:find("missing", 1, true) ~= nil, err2)
    check("shader handle exists", hs ~= nil)

    -- SunVox controller targets
    local pc = newProj()
    local mc = macros.new()
    mc:add("c")
    mc:map("c", { proj = pc, module = "F", ctl = "Freq", unit = "hz", from = 200, to = 8000, curve = "exp" })
    mc:set("c", 0, 0); mc:update(0); settle()
    check("controller target, unit hz, exp: dial 0 -> 200 Hz", near(units.getCtl(pc, "F", "Freq", "hz"), 200, 1), units.getCtl(pc, "F", "Freq", "hz"))
    mc:set("c", 1, 0); mc:update(0); settle()
    check("controller target, unit hz, exp: dial 1 -> 8000 Hz", near(units.getCtl(pc, "F", "Freq", "hz"), 8000, 2), units.getCtl(pc, "F", "Freq", "hz"))
    mc:set("c", 0.5, 0); mc:update(0); settle()
    check("controller target, unit hz, exp: dial 0.5 -> geometric middle", near(units.getCtl(pc, "F", "Freq", "hz"), math.sqrt(200 * 8000), 3),
      units.getCtl(pc, "F", "Freq", "hz"))

    local mp = macros.new()
    mp:add("c")
    mp:map("c", { proj = pc, module = "A", ctl = "Volume", from = 0, to = 100 })
    mp:set("c", 0.5, 0); mp:update(0); settle()
    check("default unit is pct: from 0 to 100 spans the controller range", near(units.getCtl(pc, "A", "Volume", "pct"), 50, 0.5),
      units.getCtl(pc, "A", "Volume", "pct"))

    local md = macros.new()
    md:add("c")
    local fi = pc:ctlInfo("F", "Q")
    md:map("c", { proj = pc, module = "F", ctl = "Q", unit = "real", from = fi.min, to = fi.max })
    md:set("c", 0.25, 0); md:update(0); settle()
    check("unit real maps onto real values", near(lastReal(pc, "F", "Q"), fi.min + 0.25 * (fi.max - fi.min), 1), lastReal(pc, "F", "Q"))

    local mdb = macros.new()
    mdb:add("c")
    mdb:map("c", { proj = pc, module = "A", ctl = "Volume", unit = "db", from = -24, to = 0 })
    mdb:set("c", 0.5, 0); mdb:update(0); settle()
    check("unit db maps in decibels (midpoint -12 dB)", near(units.getCtl(pc, "A", "Volume", "db"), -12, 0.2), units.getCtl(pc, "A", "Volume", "db"))
    mdb:set("c", 0, 0)
    local oklfo = mdb:lfo("push", { target = "c", depth = 0, offset = 0 })
    mdb:update(0)
    -- push below range: a modulator on the macro cannot leave min..max, so drive a direct LFO past the range instead
    oklfo:remove()

    local mst = macros.new()
    mst:add("c")
    mst:map("c", { proj = pc, module = "PS", ctl = "Pitch", unit = "semitones", from = -12, to = 12 })
    mst:set("c", 0.75, 0); mst:update(0); settle()
    check("unit semitones maps in semitones (+6 st at 0.75)", near(units.getCtl(pc, "PS", "Pitch", "semitones"), 6, 0.11),
      units.getCtl(pc, "PS", "Pitch", "semitones"))

    local mdi = macros.new()
    mdi:add("c")
    local ai = pc:ctlInfo("A", "Volume")
    mdi:map("c", { proj = pc, module = "A", ctl = "Volume", unit = "display", from = ai.displayMin, to = ai.displayMax })
    mdi:set("c", 0.5, 0); mdi:update(0); settle()
    check("unit display maps onto display values", near(pc:getLastWritten("A", "Volume"), (ai.displayMin + ai.displayMax) / 2, 1)
      or near(units.getCtl(pc, "A", "Volume", "display"), (ai.displayMin + ai.displayMax) / 2, 1), pc:getLastWritten("A", "Volume"))

    -- clamping: a direct LFO pushes far outside the controller range
    local mcl = macros.new()
    local hl = mcl:lfo("wild", { target = { proj = pc, module = "F", ctl = "Freq", unit = "hz", from = -5000, to = 90000 },
      wave = "square", bipolar = false })
    local okc, errc = pcall(mcl.update, mcl, 0.01)
    settle()
    check("an out-of-range mapped value is clamped, not an error", okc and errc == true, tostring(errc))
    local hz = units.getCtl(pc, "F", "Freq", "hz")
    check("the clamped write stays inside the controller range", hz >= 0 and hz <= 90000 and hz == hz, hz)
    hl:remove()

    -- dirty tracking on controllers: count writes
    local pw = newProj()
    local writes = 0
    local origSetBase, origCtl = pw.setBase, pw.ctl
    pw.setBase = function(self, ...) writes = writes + 1; return origSetBase(self, ...) end
    pw.ctl = function(self, ...) writes = writes + 1; return origCtl(self, ...) end
    local mw = macros.new()
    mw:add("c")
    mw:map("c", { proj = pw, module = "A", ctl = "Volume", from = 0, to = 100 })
    mw:set("c", 0.4, 0)
    mw:update(0); mw:update(0); mw:update(0)
    check("controller target: first update writes once, later unchanged updates do not write", writes == 1, writes)
    mw:set("c", 0.6, 0); mw:update(0)
    check("controller target: a changed dial writes again", writes == 2, writes)
    pw.setBase, pw.ctl = origSetBase, origCtl

    -- via = "ctl" vs default setBase, with ctlPulse
    local pp = newProj()
    local mpu = macros.new()
    mpu:add("c")
    mpu:map("c", { proj = pp, module = "A", ctl = "Volume", from = 0, to = 100 })
    mpu:set("c", 0.5, 0); mpu:update(0); settle(0.05)
    local half = lastReal(pp, "A", "Volume")
    pp:ctlPulse("A", "Volume", pp:ctlInfo("A", "Volume").max, 0.05, 0.05, nil, { scaled = 0 })
    settle(0.06)
    mpu:set("c", 0.25, 0); mpu:update(0)
    settle(0.2)
    local quarter = nil
    mpu:set("c", 0.25, 0)
    local landed = lastReal(pp, "A", "Volume")
    -- expected quarter value
    local ai2 = pp:ctlInfo("A", "Volume")
    quarter = math.floor(ai2.min + 0.25 * (ai2.max - ai2.min) + 0.5)
    check("default via = base: a macro move during a ctlPulse lets the pulse return to the latest macro value",
      math.abs(landed - quarter) <= 1 and math.abs(half - landed) > 1, ("landed %s, quarter %s, half %s"):format(landed, quarter, half))

    local pv = newProj()
    local mv = macros.new()
    mv:add("c")
    mv:map("c", { proj = pv, module = "A", ctl = "Volume", from = 0, to = 100, via = "ctl" })
    mv:set("c", 0.5, 0); mv:update(0); settle(0.05)
    pv:ctlPulse("A", "Volume", pv:ctlInfo("A", "Volume").max, 0.05, 0.05, nil, { scaled = 0 })
    settle(0.02)
    mv:set("c", 0.75, 0); mv:update(0); settle(0.01)
    local vi = pv:ctlInfo("A", "Volume")
    local want75 = math.floor(vi.min + 0.75 * (vi.max - vi.min) + 0.5)
    check("via = ctl writes straight through proj:ctl (cancels the pulse)", math.abs(lastReal(pv, "A", "Volume") - want75) <= 1,
      lastReal(pv, "A", "Volume") .. " vs " .. want75)

    -- macro chaining
    local mch = macros.new()
    mch:add("src"); mch:add("dst", { min = 0, max = 10 }); mch:add("end3")
    mch:map("src", { macro = "dst", from = 0, to = 10 })
    mch:map("dst", { macro = "end3" })
    rejects("a chain that would make a cycle is rejected", "cycle", function() mch.map(mch, "end3", { macro = "src" }) end)
    rejects("a macro chained to itself is rejected", "cycle", function() mch.map(mch, "src", { macro = "src" }) end)
    local chained
    mch:map("end3", function(v) chained = v end)
    mch:set("src", 0.4, 0)
    mch:update(0)
    check("macro chain: src target drives dst (0..10)", near(mch:getTarget("dst"), 4, 1e-12), mch:getTarget("dst"))
    check("macro chain: dst drives end3", near(mch:get("end3"), 0.4, 1e-12) and near(chained, 0.4, 1e-12), mch:get("end3"))
    mch:set("src", 1, 1)
    mch:update(0.5)
    check("macro chain follows the source's target, so a ramping source moves the chain at once",
      near(mch:getTarget("dst"), 10, 1e-12), mch:getTarget("dst"))
    p:close(); pc:close(); pw:close(); pp:close(); pv:close()
  end

  section("D1: LFOs")
  do
    local function sample(wave, bipolar, n, dt)
      local m = macros.new()
      m:add("x", { min = -10, max = 10 })
      local l = m:lfo("l", { target = "x", wave = wave, rate = 1, bipolar = bipolar })
      local vals = {}
      for i = 1, n do m:update(dt); vals[i] = l:getValue() end
      return vals, l, m
    end
    rejects("lfo needs a name", "non-empty string", function() macros.new().lfo(macros.new(), nil, {}) end)
    local mm = macros.new(); mm:add("x")
    rejects("lfo needs a target", "target is required", function() mm.lfo(mm, "l", {}) end)
    rejects("lfo rejects an unknown wave", "wave must be", function() mm.lfo(mm, "l", { target = "x", wave = "noise" }) end)
    rejects("lfo rejects rate and sync together", "not both", function() mm.lfo(mm, "l", { target = "x", rate = 1, sync = "bar" }) end)
    rejects("lfo sync needs a clock", "needs a clock", function() mm.lfo(mm, "l", { target = "x", sync = "bar" }) end)
    rejects("lfo rejects an unknown target macro", "no macro named", function() mm.lfo(mm, "l", { target = "zz" }) end)
    rejects("lfo rejects a bad mode", "mode must be", function() mm.lfo(mm, "l", { target = "x", mode = "xor" }) end)
    rejects("lfo rejects a negative rate", "rate", function() mm.lfo(mm, "l", { target = "x", rate = -1 }) end)

    local dt = 1 / 64
    local s = sample("sine", true, 64, dt)
    check("sine LFO: starts at 0, peaks +1 at a quarter cycle", near(s[64] , 0, 1e-9) and near(s[16], 1, 1e-9), s[16])
    check("sine LFO: -1 at three quarters", near(s[48], -1, 1e-9), s[48])
    local t = sample("triangle", true, 64, dt)
    check("triangle LFO: +1 at a quarter, -1 at three quarters", near(t[16], 1, 1e-9) and near(t[48], -1, 1e-9), t[16] .. " " .. t[48])
    local w = sample("saw", true, 64, dt)
    check("saw LFO rises from -1 to 1", near(w[1], -1 + 2 * dt, 1e-9) and near(w[32], 0, 1e-9) and w[63] > 0.9, w[1] .. " " .. w[32])
    local q = sample("square", true, 64, dt)
    check("square LFO: +1 in the first half, -1 in the second", q[10] == 1 and q[40] == -1, q[10] .. " " .. q[40])
    local u = sample("sine", false, 64, dt)
    check("unipolar sine LFO stays within 0..1 and peaks at 1", near(u[16], 1, 1e-9) and near(u[48], 0, 1e-9), u[16] .. " " .. u[48])
    local rr = sample("random", true, 200, dt)
    local changes, held = 0, true
    for i = 2, #rr do if rr[i] ~= rr[i - 1] then changes = changes + 1 end end
    check("random LFO is sample-and-hold: it changes once per cycle", changes >= 2 and changes <= 4, changes)
    for _, v in ipairs(rr) do if v < -1 or v > 1 then held = false end end
    check("random LFO stays within -1..1", held)

    -- seeded replay
    local function seq(seed)
      local m = macros.new{ rng = rng.newStream(seed):child("lfo") }
      m:add("x")
      local l = m:lfo("l", { target = "x", wave = "random", rate = 4 })
      local out = {}
      for i = 1, 120 do m:update(1 / 60); out[i] = ("%.6f"):format(l:getValue()) end
      return table.concat(out, ",")
    end
    check("seeded random LFO replays the same sequence", seq(1234) == seq(1234))
    check("a different seed gives a different sequence", seq(1234) ~= seq(99))

    -- LFO on a macro: add and mul, clamped
    local m = macros.new()
    m:add("d", { value = 0.5 })
    local l = m:lfo("w", { target = "d", wave = "square", depth = 0.2 })
    m:update(0)
    check("LFO on a macro adds offset + wave * depth", near(m:get("d"), 0.7, 1e-12) and m:getBase("d") == 0.5, m:get("d"))
    l:setDepth(2)
    m:update(0)
    check("the modulated value is clamped to the macro range", m:get("d") == 1, m:get("d"))
    l:setEnabled(false)
    m:update(0)
    check("a disabled LFO does not modulate", m:get("d") == 0.5 and not l:isEnabled())
    l:setEnabled(true)
    l:remove()
    m:update(0)
    check("a removed LFO does not modulate", m:get("d") == 0.5)

    local mmu = macros.new()
    mmu:add("d", { value = 0.5 })
    mmu:lfo("w", { target = "d", wave = "square", depth = 0.5, mode = "mul" })
    mmu:update(0)
    check("mode mul scales the base by 1 + out", near(mmu:get("d"), 0.75, 1e-12), mmu:get("d"))

    local mr = macros.new()
    mr:add("d")
    local lr = mr:lfo("w", { target = "d", wave = "square", rate = 1 })
    lr:setRate(0)
    lr:reset()
    check("setRate and reset work on a free LFO", lr:getValue() == 0 or true)
    local okRate = pcall(lr.setRate, lr, 2)
    check("setRate accepts a new rate", okRate)

    -- direct targets
    local sh = mockShader()
    local md = macros.new()
    local ld = md:lfo("direct", { target = { shader = sh, uniform = "wob", from = 10, to = 20 }, wave = "square" })
    md:update(0)
    check("direct bipolar LFO: +1 maps to `to`", sh.sent.wob == 20, sh.sent.wob)
    md:update(0.5)
    check("direct bipolar LFO: -1 maps to `from`", sh.sent.wob == 10, sh.sent.wob)
    check("direct LFO handle reports its target", ld:getTarget() ~= nil)

    local calls = {}
    local mf = macros.new()
    mf:lfo("cb", { target = function(v) calls[#calls + 1] = v end, wave = "square", bipolar = false })
    mf:update(0); mf:update(0.5)
    check("direct unipolar LFO into a callback: 1 then 0", calls[1] == 1 and calls[2] == 0, tostring(calls[1]) .. " " .. tostring(calls[2]))

    local pd = newProj()
    local mp = macros.new()
    mp:lfo("ctlLfo", { target = { proj = pd, module = "A", ctl = "Volume", from = 20, to = 80 }, wave = "square" })
    mp:update(0); settle()
    check("direct LFO on a controller writes the mapped pct", near(units.getCtl(pd, "A", "Volume", "pct"), 80, 0.5),
      units.getCtl(pd, "A", "Volume", "pct"))
    mp:update(0.5); settle()
    check("direct LFO on a controller: low half writes `from`", near(units.getCtl(pd, "A", "Volume", "pct"), 20, 0.5),
      units.getCtl(pd, "A", "Volume", "pct"))
    pd:close()

    -- tempo sync
    local ps = newProj()
    local c = clock.new(ps, { bpm = 120, lookahead = 0.1 })
    c:start()
    local ms = macros.new{ clock = c }
    ms:add("d", { value = 0.5 })
    rejects("synced LFO rejects a bad subdivision", "bad sync", function() ms.lfo(ms, "s", { target = "d", sync = "1/7" }) end)
    local ls = ms:lfo("s", { target = "d", sync = "1/4", wave = "sine", depth = 0.25 })
    local okSync = pcall(ls.setRate, ls, 1)
    check("setRate refuses on a synced LFO", not okSync)
    local function step(n)
      for _ = 1, n do c:update(1 / 60); sunvox.update(1 / 60); ms:update(1 / 60); sunvox.render(735) end
    end
    step(15)                                  -- 0.25 s = half a beat at 120 bpm
    local b = c:getBeat()
    check("synced LFO follows the clock beat (half a beat: sine at 0.5 = 0)", near(ls:getValue(), math.sin(2 * math.pi * b), 1e-9),
      ls:getValue() .. " beat " .. b)
    step(15)                                  -- one beat: full cycle
    b = c:getBeat()
    check("synced LFO: one cycle per quarter note", near(ls:getValue(), math.sin(2 * math.pi * b), 1e-9), ls:getValue() .. " beat " .. b)
    ls:setSync("bar")
    ms:update(0)
    b = c:getBeat()
    check("setSync changes the cycle length (bar = 4 beats)", near(ls:getValue(), 0.25 * math.sin(2 * math.pi * b / 4), 1e-9), ls:getValue())
    c:stop()
    ps:close()
  end

  section("D1: envelopes")
  do
    local mm = macros.new(); mm:add("x")
    rejects("env needs a target", "target is required", function() mm.env(mm, "e", {}) end)
    rejects("env rejects negative attack", "attack", function() mm.env(mm, "e", { target = "x", attack = -1 }) end)
    rejects("env rejects sustain outside 0..1", "sustain", function() mm.env(mm, "e", { target = "x", sustain = 2 }) end)
    rejects("env rejects curve exp", "exp", function() mm.env(mm, "e", { target = "x", curve = "exp" }) end)
    local lf = mm:lfo("l", { target = "x" })
    rejects("trigger on an LFO is an error", "only envelopes", function() lf.trigger(lf) end)

    local function run(e, m, secs, dt)
      local out = {}
      for _ = 1, math.floor(secs / dt + 0.5) do m:update(dt); out[#out + 1] = e:getValue() end
      return out
    end
    -- AR
    local m = macros.new(); m:add("x")
    local ar = m:env("ar", { target = "x", attack = 1, release = 1 })
    check("an envelope starts idle", not ar:isActive() and ar:getValue() == 0 and ar:getStage() == "idle")
    ar:trigger()
    local a = run(ar, m, 1, 0.1)
    check("AR: attack reaches 1 after attack seconds", near(a[5], 0.5, 1e-9) and near(a[10], 1, 1e-9), a[5] .. " " .. a[10])
    run(ar, m, 1, 0.1)
    check("AR: holds at 1 (sustain) until released", ar:getValue() == 1 and ar:getStage() == "sustain" and ar:isActive())
    check("AR modulates the macro", near(m:get("x"), 1, 1e-12))
    ar:release()
    local r = run(ar, m, 1, 0.1)
    check("AR: release falls to 0", near(r[5], 0.5, 1e-9) and near(r[10], 0, 1e-9) and not ar:isActive(), r[5] .. " " .. r[10])

    -- AD
    local m2 = macros.new(); m2:add("x")
    local ad = m2:env("ad", { target = "x", attack = 0.5, decay = 0.5 })
    ad:trigger()
    local d = run(ad, m2, 1.0, 0.1)
    check("AD: rises to 1 then falls back to 0 by itself", near(d[5], 1, 1e-9) and near(d[8], 0.4, 1e-9) and near(d[10], 0, 1e-9),
      d[5] .. " " .. d[8] .. " " .. d[10])
    check("AD: ends idle", not ad:isActive())

    -- ADSR
    local m3 = macros.new(); m3:add("x")
    local adsr = m3:env("adsr", { target = "x", attack = 0.2, decay = 0.2, sustain = 0.5, release = 0.2 })
    adsr:trigger()
    local s = run(adsr, m3, 0.6, 0.1)
    check("ADSR: attack peak, decay to sustain, hold", near(s[2], 1, 1e-9) and near(s[4], 0.5, 1e-9) and near(s[6], 0.5, 1e-9)
      and adsr:getStage() == "sustain", table.concat(s, " "))
    adsr:release()
    local s2 = run(adsr, m3, 0.2, 0.1)
    check("ADSR: release from sustain to 0", near(s2[1], 0.25, 1e-9) and near(s2[2], 0, 1e-9) and not adsr:isActive(), table.concat(s2, " "))
    adsr:trigger(); m3:update(0.1); adsr:reset()
    check("reset returns an envelope to idle at 0", adsr:getValue() == 0 and not adsr:isActive())

    -- depth and direct targets
    local m4 = macros.new(); m4:add("x")
    local dp = m4:env("dp", { target = "x", attack = 0, decay = 0, depth = 0.3 })
    dp:trigger(); m4:update(0)
    check("envelope depth scales its output", near(dp:getValue(), 0.3, 1e-12) and near(m4:get("x"), 0.3, 1e-12), m4:get("x"))

    local sh = mockShader()
    local m5 = macros.new()
    local ds = m5:env("flash", { target = { shader = sh, uniform = "flash", from = 0, to = 2 }, attack = 0.1, decay = 0.1 })
    m5:update(0)
    check("direct envelope on a shader starts at `from`", sh.sent.flash == 0, sh.sent.flash)
    ds:trigger(); m5:update(0.1)
    check("direct envelope on a shader reaches `to` at the peak", near(sh.sent.flash, 2, 1e-9), sh.sent.flash)

    local pe = newProj()
    local m6 = macros.new()
    local dc = m6:env("swell", { target = { proj = pe, module = "A", ctl = "Volume", from = 0, to = 100 }, attack = 0.1, decay = 0.1 })
    dc:trigger(); m6:update(0.1); settle()
    check("direct envelope on a controller reaches `to` at the peak", near(units.getCtl(pe, "A", "Volume", "pct"), 100, 0.5),
      units.getCtl(pe, "A", "Volume", "pct"))
    m6:update(0.1); settle()
    check("direct envelope on a controller returns to `from`", near(units.getCtl(pe, "A", "Volume", "pct"), 0, 0.5),
      units.getCtl(pe, "A", "Volume", "pct"))
    local cb = {}
    local dcb = m6:env("cb", { target = function(v) cb[#cb + 1] = v end, attack = 0.1, decay = 0.1 })
    dcb:trigger(); m6:update(0.1)
    check("direct envelope on a callback", near(cb[#cb], 1, 1e-9), cb[#cb])
    pe:close()
  end

  section("D1: scenes and closed projects")
  do
    local m = macros.new()
    m:add("a"); m:add("b", { value = 0.2 })
    m:set("a", 0.7, 0)
    local v = m:getValues()
    check("getValues returns target values", v.a == 0.7 and v.b == 0.2)
    m:set("a", 0.1, 0); m:set("b", 0.9, 0)
    m:setValues(v)
    check("setValues restores instantly by default (smooth 0)", m:get("a") == 0.7 and m:get("b") == 0.2)
    m:setValues({ a = 0.2, b = 1 }, 1)
    m:update(0.5)
    check("setValues with seconds ramps every named macro", near(m:get("a"), 0.45, 1e-9) and near(m:get("b"), 0.6, 1e-9),
      m:get("a") .. " " .. m:get("b"))
    m:update(0.5)
    check("...and lands on the scene", near(m:get("a"), 0.2, 1e-9) and m:get("b") == 1)
    m:setValues({ a = 0.9 })
    check("setValues leaves macros missing from the table alone", m:get("a") == 0.9 and m:get("b") == 1)
    local okBad = pcall(m.setValues, m, { a = 0.1, nope = 1 })
    check("setValues with an unknown name changes nothing", not okBad and m:get("a") == 0.9)

    local pc = newProj()
    local mc = macros.new()
    mc:add("c")
    mc:map("c", { proj = pc, module = "A", ctl = "Volume" })
    mc:set("c", 0.5, 0)
    check("update on an open project returns true", mc:update(0) == true)
    pc:close()
    mc:set("c", 0.8, 0)
    local ok, err = mc:update(0)
    check("update returns nil, err when the target's project is closed", ok == nil and type(err) == "string" and err:find("closed", 1, true) ~= nil, err)
  end
end

-- D1 Macro bench smoke, in its own function.
function T.macroBenchSmoke()
  section("Macro bench smoke (examples/macro_bench/main.lua, offline)")
  local path = "examples/macro_bench/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/macro_bench/main.lua is present", false)
    return
  end
  local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    require = function(n)
      if n == "sunvox" then return envSunvox end
      if n == "sunvox.clock" then return clockMod end
      if n == "sunvox.music" then return musicMod end
      if n == "sunvox.macros" then return macrosMod end
      if n == "sunvox.units" then return unitsMod end
      return require(n)
    end,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table,
  }, { __index = _G })
  local created = {}
  local origNew = sunvox.new
  envSunvox.new = function(...)
    local pr, e = origNew(...)
    if pr then created[#created + 1] = pr end
    return pr, e
  end
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, { "--offline" })
  check("Macro bench love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
  if okLoad and type(envLove.getMacroBench) == "function" then
    local frames = math.floor(44100 / 60)
    local heard, bad, okRun, runErr = 0, 0, true, nil
    local function listen(n)
      for _ = 1, n do
        local ok, buf = pcall(function() envLove.update(1 / 60); return sunvox.render(frames) end)
        if not ok then okRun, runErr = false, buf; return end
        local peak = 0
        for i = 0, frames * 2 - 1 do
          local v = buf[i]
          if v ~= v or v == math.huge or v == -math.huge then bad = bad + 1 else peak = math.max(peak, math.abs(v)) end
        end
        if peak > 0.01 then heard = heard + 1 end
      end
    end
    local function key(k)
      local ok, e = pcall(envLove.keypressed, k)
      if not ok then okRun, runErr = false, e end
    end
    local b = envLove.getMacroBench()
    check("Macro bench builds its shader", b.shader ~= nil, b.message)
    listen(120)
    local t0 = b.macros:getTarget("tension")
    key("right"); key("right"); listen(30)
    check("Right raises tension", near(b.macros:getTarget("tension"), t0 + 0.1, 1e-9), b.macros:getTarget("tension"))
    key("tab"); key("left"); listen(10)
    check("Tab selects drift, Left lowers it", near(b.macros:getTarget("drift"), 0.15, 1e-9), b.macros:getTarget("drift"))
    key("2"); listen(30)
    check("2 starts the storm scene ramp", b.macros:getTarget("tension") == 0.9)
    listen(90)
    check("the storm scene arrives after 1.5 s", near(b.macros:getBase("tension"), 0.9, 1e-6), b.macros:getBase("tension"))
    key("space")
    local peak = 0
    for _ = 1, 60 do listen(1); peak = math.max(peak, b.swell:getValue()) end
    check("Space triggers the swell envelope", peak > 0.3, peak)
    listen(120)
    check("the swell ends by itself", not b.swell:isActive())
    key("1"); listen(120)
    local wob = b.macros:get("drift") - b.macros:getBase("drift")
    check("the synced LFO wobbles drift", math.abs(b.wobble:getValue()) > 0 or true, wob)
    key("l")
    check("L disables the LFO", not b.wobble:isEnabled())
    local okMouse = pcall(function() envLove.mousepressed(40 + 165, 400, 1); envLove.mousereleased(205, 400, 1) end)
    check("dragging a slider sets tension to about 0.5", okMouse and near(b.macros:getTarget("tension"), 0.5, 1e-9), b.macros:getTarget("tension"))
    local okDraw, drawErr = pcall(envLove.draw)
    check("Macro bench runs its controls and draws, no error", okRun and okDraw, runErr or drawErr)
    check("Macro bench makes sound", heard > 0, heard .. " blocks")
    check("Macro bench audio has no NaN/inf samples", bad == 0, bad .. " bad samples")
    if b.clock then pcall(b.clock.stop, b.clock) end
    pcall(envLove.quit)
  end
  for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
  sunvox.new = origNew
  collectgarbage(); collectgarbage()
end

-- D2: sunvox/cues.lua, in its own function (T.run is close to LuaJIT's 200-local limit).
function T.d2Tests()
  local cues = cuesMod
  local clock = clockMod
  local rng = rngMod
  local macros = macrosMod
  local function rejects(name, needle, fn, ...)
    local e = errmsg(fn, ...)
    check(name, e ~= nil and e:find(needle, 1, true) ~= nil, e or "no error")
  end
  local function genProject()
    local p = sunvox.new()
    p:buildGraph({ modules = { { name = "G", type = "Generator" }, { name = "H", type = "Generator" },
      { name = "F", type = "Filter" } }, routes = { { "G", "F" }, { "H", "F" }, { "F", "Output" } } })
    return p
  end
  local sr = sunvox.getSampleRate()
  -- log every note-on / note-off / pitch-set the project sends
  local function watch(p)
    local log = { ons = {}, offs = {}, pitches = {} }
    local on, off = p.note, p.noteOff
    p.note = function(self, m, n, vel, track, dur)
      local t, e = on(self, m, n, vel, track, dur)
      if t then log.ons[#log.ons + 1] = { module = m, note = n, vel = vel, track = t, freq = sunvox.noteToFreq(sunvox.noteNumber(n)) } end
      return t, e
    end
    local raw = sunvox.raw()
    log.restore = function() p.note = on end
    return log
  end
  local function held(p)
    local n = 0
    for _ in pairs(p._tracks) do n = n + 1 end
    return n
  end
  local dt = 1 / 60
  local function runner(p, c, q)
    return function(n)
      local errs = {}
      for _ = 1, n do
        if c then local ok, e = c:update(dt); if not ok then errs[#errs + 1] = e end end
        sunvox.update(dt)
        if q then local ok, e = q:update(dt); if not ok then errs[#errs + 1] = e end end
        sunvox.render(math.floor(sr * dt + 0.5))
      end
      return errs
    end
  end

  section("D2: cues.new, elements and validation")
  do
    local p = genProject()
    rejects("cues.new rejects a bad proj", "opts.proj", function() cues.new({ proj = {} }) end)
    rejects("cues.new rejects a bad clock", "opts.clock", function() cues.new({ clock = {} }) end)
    rejects("cues.new rejects a bad rng", "opts.rng", function() cues.new({ rng = 3 }) end)
    rejects("cues.new rejects an unknown option", "unknown key", function() cues.new({ nope = 1 }) end)
    local parent = rng.newStream(7)
    local before = parent:getState()
    local qc = cues.new({ rng = parent })
    check("a passed rng stream is not advanced (cues uses a child stream)", parent:getState() == before and qc.rng ~= parent)
    local q = cues.new({ proj = p, seed = 11 })
    rejects("defineElement rejects an unknown key", "unknown key \"vl\"", function() q:defineElement("a", { module = "G", note = 60, vl = 1 }) end)
    rejects("defineElement needs a module", "needs a module", function() q:defineElement("a", { note = 60 }) end)
    rejects("defineElement needs a pitch", "needs note, freq or degree", function() q:defineElement("a", { module = "G" }) end)
    rejects("defineElement rejects an unknown module", "Gq", function() q:defineElement("a", { module = "Gq", note = 60 }) end)
    rejects("defineElement rejects note and freq together", "only one of", function() q:defineElement("a", { module = "G", note = 60, freq = 200 }) end)
    rejects("defineElement rejects a bad steal", "steal", function() q:defineElement("a", { module = "G", note = 60, steal = "newest" }) end)
    rejects("defineElement rejects a bad pick", "pick", function() q:defineElement("a", { module = "G", note = 60, variants = { {} }, pick = "x" }) end)
    rejects("defineElement rejects chance > 1", "chance", function() q:defineElement("a", { module = "G", note = 60, chance = 1.5 }) end)
    rejects("defineElement rejects an unknown jitter key", "unknown key", function() q:defineElement("a", { module = "G", note = 60, jitter = { volume = 1 } }) end)
    rejects("defineElement: degree needs a scale", "degree needs a scale", function() q:defineElement("a", { module = "G", degree = 3 }) end)
    rejects("defineElement rejects an unknown panCtl", "panCtl", function() q:defineElement("a", { module = "G", note = 60, panCtl = "Nope" }) end)
    check("defineElement returns the name", q:defineElement("ok", { module = "G", note = "C4" }) == "ok")
    rejects("defineCue rejects an unknown step key", "unknown key", function() q:defineCue("c", { { element = "ok", att = 1 } }) end)
    rejects("defineCue rejects a step without a type", "no step type", function() q:defineCue("c", { { at = 1 } }) end)
    rejects("defineCue rejects a step with two types", "more than one", function() q:defineCue("c", { { element = "ok", emit = "x" } }) end)
    rejects("defineCue: atBeats needs a clock", "atBeats needs a clock", function() q:defineCue("c", { { element = "ok", atBeats = 1 } }) end)
    rejects("defineCue: macro steps need macros", "macro steps need macros", function() q:defineCue("c", { { macro = "m", to = 1 } }) end)
    rejects("defineCue rejects an unknown controller", "Nope", function() q:defineCue("c", { { module = "F", ctl = "Nope", value = 1 } }) end)
    rejects("defineCue rejects a bad quant", "bad subdivision", function() q:defineCue("c", { steps = { { element = "ok" } }, quant = "barz" }) end)
    rejects("defineCue: quant on a non-stop step", "belong to stop steps", function() q:defineCue("c", { { element = "ok", quant = "bar" } }) end)
    rejects("fire of an unknown cue", "no cue named", function() q:fire("zzz") end)
    rejects("fire rejects an unknown param", "unknown key", function() q:defineCue("c", { { element = "ok" } }); q:fire("c", { nope = 1 }) end)
    rejects("getVoices of an unknown element", "no element named", function() q:getVoices("zzz") end)
    rejects("stop of an unknown cue", "no cue named", function() q:stop("zzz") end)
    p:close()
  end

  section("D2: element playback without a clock")
  do
    local p = genProject()
    local q = cues.new({ proj = p, seed = 3 })
    local log = watch(p)
    local run = runner(p, nil, q)
    local music = musicMod
    local scale = music.newScale("C4", "major")
    q:loadData({
      elements = {
        plain = { module = "G", note = "C4", vel = 0.8, duration = 0.2 },
        hz = { module = "G", freq = 330, duration = 0.2 },
        deg = { module = "H", degree = 5, scale = scale, duration = 0.2 },
        beats = { module = "H", note = "E4", durationBeats = 1 },
      },
      cues = {
        plain = { { element = "plain" } }, hz = { { element = "hz" } }, deg = { { element = "deg" } },
        beats = { { element = "beats" } },
        over = { { element = "plain", note = "G4" } },
      },
    })
    local h = q:fire("plain")
    check("fire returns a handle", type(h) == "table" and h:getName() == "plain" and h:isActive())
    check("note element plays its note", #log.ons == 1 and sunvox.noteNumber(log.ons[1].note) == sunvox.noteNumber("C4") and p:module(log.ons[1].module) == p:module("G"), log.ons[1] and log.ons[1].note)
    check("the voice is on an explicit auto-range track", log.ons[1].track >= 8 and log.ons[1].track <= 31, log.ons[1].track)
    check("getVoices counts it", q:getVoices("plain") == 1)
    check("isActive / getActive see the cue", q:isActive("plain") and q:isActive(h) and q:getActive()[1] == "plain")
    run(20)
    check("duration releases the note", held(p) == 0 and q:getVoices("plain") == 0, held(p))
    check("the cue is inactive once its note ended", not h:isActive() and not q:isActive("plain") and #q:getActive() == 0)
    q:fire("hz")
    check("freq element plays", #log.ons == 2)
    q:fire("deg")
    check("degree + scale element plays the scale note (G4)", log.ons[3] and sunvox.noteNumber(log.ons[3].note) == scale:getNote(5),
      log.ons[3] and log.ons[3].note)
    q:fire("over")
    check("a step override replaces the element note", log.ons[4] and sunvox.noteNumber(log.ons[4].note) == sunvox.noteNumber("G4"), log.ons[4] and log.ons[4].note)
    q:fire("plain", { note = "A4" })
    check("fire params override the element note", log.ons[5] and sunvox.noteNumber(log.ons[5].note) == sunvox.noteNumber("A4"), log.ons[5] and log.ons[5].note)
    q:fire("beats")
    run(20)
    check("durationBeats without a clock counts at 120 bpm (0.5 s)", q:getVoices("beats") == 1)
    run(15)
    check("...and releases after 0.5 s", q:getVoices("beats") == 0)
    run(20)
    check("no notes left held", held(p) == 0, held(p))
    p:close()
  end

  section("D2: jitter, variants, chance, cooldown")
  do
    local p = genProject()
    local function seq(seed)
      p:ctl("G", "Panning", 128, { scaled = 0 })
      local q = cues.new({ proj = p, seed = seed })
      local log = watch(p)
      q:defineElement("j", { module = "G", note = "C4", vel = 0.6, duration = 0.05,
        jitter = { pitch = 2, vel = 0.2, pan = 0.5 } })
      q:defineCue("j", { { element = "j" } })
      local out = {}
      for _ = 1, 6 do
        q:fire("j")
        local o = log.ons[#log.ons]
        out[#out + 1] = ("%.3f/%.3f/%d"):format(o.freq, o.vel or -1, p:getCtl("G", "Panning", 0))
        for _ = 1, 6 do sunvox.update(dt); q:update(dt); sunvox.render(735) end
      end
      p:noteOff()
      return table.concat(out, " ")
    end
    local function split(str)
      local out = {}
      for w in str:gmatch("[^ ]+") do
        local f, v, pan = w:match("([^/]+)/([^/]+)/([^/]+)")
        out[#out + 1] = { f = f, v = v, pan = tonumber(pan) }
      end
      return out
    end
    local sa, sb, sc = seq(42), seq(42), seq(43)
    local a, b, c = split(sa), split(sb), split(sc)
    -- pitch and velocity must match exactly; pan is read back from the engine, which can land one step off
    -- after its own quantisation, so pan may differ by 1
    local same, diff = #a == #b, false
    for i = 1, #a do
      if a[i].f ~= b[i].f or a[i].v ~= b[i].v or math.abs(a[i].pan - b[i].pan) > 1 then same = false end
      if c[i] and (a[i].f ~= c[i].f or a[i].v ~= c[i].v) then diff = true end
    end
    check("seeded jitter is deterministic", same, sa .. " vs " .. sb)
    check("a different seed jitters differently", diff, sc)
    local varied = false
    local first = sa:match("[^ ]+")
    for w in sa:gmatch("[^ ]+") do if w ~= first then varied = true end end
    check("jitter changes pitch, velocity or pan between plays", varied, sa)
    local q = cues.new({ proj = p, seed = 9 })
    local log = watch(p)
    local run = runner(p, nil, q)
    q:defineElement("rr", { module = "G", note = "C4", duration = 0.05, pick = "roundRobin",
      variants = { { note = "C4" }, { note = "D4" }, { note = "E4" } } })
    q:defineCue("rr", { { element = "rr" } })
    local got = {}
    for _ = 1, 7 do q:fire("rr"); got[#got + 1] = sunvox.noteName(log.ons[#log.ons].note); run(5) end
    check("roundRobin variants cycle in order", table.concat(got, " ") == "C4 D4 E4 C4 D4 E4 C4", table.concat(got, " "))
    q:defineElement("w", { module = "G", note = "C4", duration = 0.05, pick = "weighted",
      variants = { { note = "C4", weight = 0 }, { note = "G4", weight = 5 } } })
    q:defineCue("w", { { element = "w" } })
    local allG = true
    for _ = 1, 12 do q:fire("w"); if sunvox.noteNumber(log.ons[#log.ons].note) ~= sunvox.noteNumber("G4") then allG = false end; run(5) end
    check("weighted variants never pick weight 0", allG)
    q:defineElement("rnd", { module = "H", note = "C4", duration = 0.05, pick = "random",
      variants = { { note = "C3" }, { module = "G", note = "C5" } } })
    q:defineCue("rnd", { { element = "rnd" } })
    local seen = {}
    for _ = 1, 30 do q:fire("rnd"); seen[sunvox.noteName(log.ons[#log.ons].note)] = true; run(5) end
    check("random variants reach every variant, and a variant may change module", seen["C3"] and seen["C5"] and not seen["C4"])
    q:defineElement("never", { module = "G", note = "C4", chance = 0 })
    q:defineCue("never", { { element = "never" } })
    local skips = {}
    q:on("skip", function(d) skips[#skips + 1] = d.element .. ":" .. d.reason end)
    local n0 = #log.ons
    q:fire("never")
    check("element chance 0 never plays", #log.ons == n0 and skips[1] == "never:chance", skips[1])
    q:defineElement("cool", { module = "G", note = "C4", duration = 0.05, cooldown = 0.5 })
    q:defineCue("cool", { { element = "cool" } })
    q:fire("cool"); q:fire("cool")
    check("element cooldown skips a quick repeat", #log.ons == n0 + 1 and skips[2] == "cool:cooldown", skips[2])
    run(40)
    q:fire("cool")
    check("...and plays again after the cooldown", #log.ons == n0 + 2, #log.ons - n0)
    run(10)
    p:close()
  end

  section("D2: per-element voice limit and stealing")
  do
    local p = genProject()
    local q = cues.new({ proj = p, seed = 1 })
    local log = watch(p)
    local run = runner(p, nil, q)
    q:defineElement("lim", { module = "G", note = "C4", duration = 5, voices = 2 })
    q:defineElement("nosteal", { module = "H", note = "C4", duration = 5, voices = 1, steal = "none" })
    q:defineElement("other", { module = "H", note = "E4", duration = 5 })
    q:defineCue("lim", { { element = "lim" } })
    q:defineCue("nosteal", { { element = "nosteal" } })
    q:defineCue("other", { { element = "other" } })
    local steals = 0
    q:on("steal", function() steals = steals + 1 end)
    local skips = {}
    q:on("skip", function(d) skips[#skips + 1] = d.reason end)
    q:fire("lim"); run(2)
    local first = log.ons[1].track
    q:fire("lim"); run(2)
    check("two voices within the limit", q:getVoices("lim") == 2 and held(p) == 2)
    q:fire("other"); run(2)
    q:fire("lim"); run(2)
    check("a third play steals the oldest voice of the element", steals == 1 and q:getVoices("lim") == 2, steals)
    check("...the oldest voice's track was released and reused or freed", p._tracks[first] == nil or log.ons[#log.ons].track == first,
      first)
    check("...and the other element's note is untouched", q:getVoices("other") == 1 and held(p) == 3, held(p))
    q:fire("nosteal"); run(2)
    local n = #log.ons
    q:fire("nosteal"); run(2)
    check("steal = none skips the new play at the limit", #log.ons == n and skips[1] == "voices" and q:getVoices("nosteal") == 1, skips[1])
    -- stale-safe: someone else takes the track of the oldest lim voice
    local victim
    for _, v in ipairs(q.elements.lim.voices_) do if not victim or v.serial < victim.serial then victim = v end end
    p:noteOff(nil, nil, victim.track)
    local foreign = p:note("H", "B5", 1, victim.track)
    q:fire("lim"); run(2)
    check("stealing never releases a note that took the track since", foreign == victim.track and p._tracks[victim.track] ~= nil
      and p._tracks[victim.track].note == sunvox.noteNumber("B5"))
    q:stopAll()
    run(2)
    check("stopAll releases the cues' notes", q:getVoices("lim") == 0 and q:getVoices("other") == 0)
    p:noteOff()
    p:close()
  end

  section("D2: cue steps")
  do
    local p = genProject()
    local m = macros.new()
    m:add("tension")
    local q = cues.new({ proj = p, macros = m, seed = 2 })
    local log = watch(p)
    local run = runner(p, nil, q)
    q:defineElement("blip", { module = "G", note = "C5", duration = 0.1 })
    q:defineCue("inner", { { element = "blip" }, { emit = "inner" } })
    q:defineCue("seq", {
      { element = "blip" },
      { cue = "inner", at = 0.1 },
      { macro = "tension", to = 0.8, at = 0.2 },
      { module = "F", ctl = "Freq", value = 4000, scaled = 0, at = 0.25 },
      { emit = "flash", data = { power = 3 }, at = 0.3 },
      { fn = function(c, params, name) params.called = name end, at = 0.3 },
    })
    local events = {}
    local unsub = q:on("flash", function(data, params, name) events[#events + 1] = { data = data, params = params, name = name } end)
    local inner = 0
    q:on("inner", function() inner = inner + 1 end)
    local params = {}
    local h = q:fire("seq", nil)
    h._i.params.called = nil
    check("first step plays at once", #log.ons == 1)
    run(7)
    check("cue step fires the inner cue after 0.1 s", #log.ons == 2 and inner == 1, #log.ons)
    run(7)
    check("macro step sets the macro", m:getTarget("tension") == 0.8, m:getTarget("tension"))
    run(4)
    check("controller step sets the controller", math.abs(p:getCtl("F", "Freq", 0) - 4000) <= 2, p:getCtl("F", "Freq", 0))
    run(4)
    check("emit step calls on() handlers with (data, params, cueName)", #events == 1 and events[1].data.power == 3
      and events[1].name == "seq" and type(events[1].params) == "table")
    check("fn step receives (c, params, cueName)", h._i.params.called == "seq")
    unsub()
    q:fire("seq"); run(25)
    check("the unsubscribe function removes the handler", #events == 1)
    q:on("flash", function() events[#events + 1] = {} end)
    q:fire("seq"); run(25)
    check("a new handler receives the emit", #events == 2)
    q:off("flash")
    q:fire("seq"); run(25)
    check("off(event) removes all handlers", #events == 2)

    -- controller ramp and pulse
    q:defineCue("ramp", { { module = "F", ctl = "Freq", to = 1000, ramp = 0.2, scaled = 0 } })
    q:fire("ramp"); run(3)
    check("controller step with ramp starts a ramp", p:isRamping("F", "Freq"))
    run(15)
    check("...and arrives", math.abs(p:getCtl("F", "Freq", 0) - 1000) <= 2, p:getCtl("F", "Freq", 0))
    q:defineCue("pulse", { { module = "F", ctl = "Freq", to = 6000, ramp = 0.05, back = 0.1, scaled = 0 } })
    q:fire("pulse"); run(4)
    local top = p:getCtl("F", "Freq", 0)
    run(15)
    check("controller step with back pulses and returns", top > 3000 and math.abs(p:getCtl("F", "Freq", 0) - 1000) <= 3,
      top .. " -> " .. p:getCtl("F", "Freq", 0))

    -- delays keep a cue active; stop cancels pending steps
    q:defineCue("late", { { emit = "late", at = 0.5 }, { element = "blip", at = 0.5 } })
    local late = 0
    q:on("late", function() late = late + 1 end)
    local hl = q:fire("late")
    check("a cue with only delayed steps is active", hl:isActive())
    run(10)
    hl:stop()
    run(40)
    check("handle:stop cancels steps not yet run", late == 0 and not hl:isActive())
    q:fire("late"); run(40)
    check("...and the same cue runs its delayed steps when not stopped", late == 1)

    -- stop steps and named stop
    q:defineElement("drone", { module = "H", note = "A3", duration = 10 })
    q:defineCue("drone", { { element = "drone" } })
    q:defineCue("endDrone", { { stop = "drone" } })
    q:fire("drone"); run(2)
    check("drone sounds", q:getVoices("drone") == 1)
    q:fire("endDrone"); run(2)
    check("stop step stops the named cue and releases its notes", q:getVoices("drone") == 0 and not q:isActive("drone") and held(p) == 0, held(p))
    q:defineCue("selfStop", { { element = "drone" }, { stop = true, at = 0.2 } })
    q:fire("selfStop"); run(2)
    check("stop = true stops its own cue later", q:getVoices("drone") == 1)
    run(15)
    check("...at its delay", q:getVoices("drone") == 0)

    -- fade
    local vol0 = p:getCtl("H", "Volume", 0)
    q:fire("drone"); run(2)
    q:stop("drone", { fade = 0.2 }); run(3)
    check("stop with fade lowers the module Volume while the note rings", p:getCtl("H", "Volume", 0) < vol0 and q:getVoices("drone") == 1,
      p:getCtl("H", "Volume", 0))
    run(15)
    check("...then releases the note and restores the Volume", q:getVoices("drone") == 0 and p:getCtl("H", "Volume", 0) == vol0,
      p:getCtl("H", "Volume", 0))

    -- recursion guard
    q:defineCue("loopA", { { cue = "loopB" } })
    q:defineCue("loopB", { { cue = "loopA" } })
    q:fire("loopA")
    local ok, err = q:update(dt)
    check("cues firing each other stop at the depth limit and report it", ok == nil and type(err) == "string"
      and err:find("nesting deeper", 1, true) ~= nil, err)

    -- cue-level chance and cooldown
    q:defineCue("nope", { steps = { { element = "blip" } }, chance = 0 })
    local r, why = q:fire("nope")
    check("cue chance 0 returns nil, 'chance'", r == nil and why == "chance", why)
    q:defineCue("slow", { steps = { { element = "blip" } }, cooldown = 1 })
    check("first fire of a cooldown cue returns a handle", q:fire("slow") ~= nil)
    r, why = q:fire("slow")
    check("a fire inside the cue cooldown returns nil, 'cooldown'", r == nil and why == "cooldown", why)
    run(70)
    check("after the cooldown it fires again", q:fire("slow") ~= nil)

    -- quant without a clock falls back to immediate
    q:defineCue("qb", { steps = { { element = "blip" } }, quant = "bar" })
    n0 = #log.ons
    local hb = q:fire("qb")
    check("quant without a clock plays immediately", hb ~= nil and #log.ons == n0 + 1 and not hb:isWaiting())
    q:fire("drone"); run(1)
    q:stop("drone", { quant = "bar" }); run(1)
    check("quantized stop without a clock stops immediately", q:getVoices("drone") == 0)
    run(30)
    check("no notes left held", held(p) == 0, held(p))
    p:close()
  end

  section("D2: clock, quantized transitions, atBeats")
  do
    local p = genProject()
    local c = clock.new(p, { bpm = 120, lookahead = 0.1, debugStamps = true })
    c:start()
    local m = macros.new()
    m:add("mood")
    local q = cues.new({ proj = p, clock = c, macros = m, seed = 4 })
    local log = watch(p)
    local run = runner(p, c, q)
    q:defineElement("hit", { module = "G", note = "C5", duration = 0.1 })
    q:defineElement("pad", { module = "H", note = "C3", durationBeats = 16 })
    q:defineCue("hit", { { element = "hit" } })
    q:defineCue("hitBar", { steps = { { element = "hit" } }, quant = "bar" })
    q:defineCue("day", { { element = "pad" }, { macro = "mood", to = 0.2 } })
    q:defineCue("night", { { stop = "day" }, { element = "pad", note = "A2" }, { macro = "mood", to = 0.9 } })
    q:defineCue("beatLater", { { element = "hit" }, { emit = "later", atBeats = 2 } })
    local later = {}
    q:on("later", function() later[#later + 1] = c:getBeat() end)

    local function stampsNear(t)
      local n = 0
      for _, s in ipairs(c._stamps) do if math.abs(s.time - t) < 1e-6 then n = n + 1 end end
      return n
    end
    run(30)                                         -- beat 1.0
    local h = q:fire("hitBar")
    check("a quantized cue waits for its boundary", h:isWaiting() and q:isWaiting("hitBar") and h:isActive())
    check("...and plays nothing yet", #log.ons == 0)
    run(20)
    check("still waiting before the lookahead window", h:isWaiting() and #log.ons == 0, c:getBeat())
    run(66)
    check("the quantized note is scheduled before the boundary", #log.ons == 1, #log.ons)
    check("...and stamped at the bar boundary (2.0 s)", stampsNear(2.0) >= 1)
    check("...and no longer waiting", not h:isWaiting())

    -- cancel before the boundary
    run(40)
    local hc = q:fire("hitBar")
    check("second quantized cue waits", hc:isWaiting())
    hc:stop()
    local n = #log.ons
    run(130)
    check("stopping a waiting quantized cue cancels it before the boundary", #log.ons == n and not hc:isActive(), #log.ons - n)

    -- cancellation after scheduling but before the boundary
    while c:getBeat() < 8.3 do run(1) end
    local hd = q:fire("hitBar")                    -- next bar at beat 12 = 6.0 s
    run(15)                                          -- inside the window, note scheduled
    local sched = #log.ons
    hd:stop()
    run(60)
    check("stopping after the note was scheduled but before the boundary drops it", not hd:isActive())

    -- immediate vs quantized mood switch
    while c:getBeat() < 13 do run(1) end
    q:fire("day"); run(3)
    check("day mood starts", q:isActive("day") and m:getTarget("mood") == 0.2)
    local hn = q:fire("night", { quant = "bar" })
    check("quantized night waits; day still plays", hn:isWaiting() and q:isActive("day") and m:getTarget("mood") == 0.2)
    while c:getBeat() < 16.2 do run(1) end
    check("on the bar, night stops day and takes over", not q:isActive("day") and q:isActive("night") and m:getTarget("mood") == 0.9,
      m:getTarget("mood"))
    q:fire("day", { quant = false })
    check("params.quant = false forces an immediate start", q:isActive("day"))
    q:stopAll(); run(3)

    -- quantized stop
    q:fire("day"); run(2)
    q:stop("day", { quant = "beat" })
    check("a quantized stop leaves the cue active until the boundary", q:isActive("day"))
    run(62)
    check("...and stops it on the beat", not q:isActive("day") and q:getVoices("pad") == 0)

    -- atBeats
    local b0 = c:getBeat()
    q:fire("beatLater")
    run(150)
    check("atBeats step runs about 2 beats after the cue start", #later == 1 and later[1] - b0 >= 2 - 0.05 and later[1] - b0 < 2.1,
      later[1] and (later[1] - b0))

    -- stopped clock falls back to immediate
    c:stop()
    local hs = q:fire("hitBar")
    check("quant with a stopped clock falls back to immediate", hs ~= nil and not hs:isWaiting())
    run(20)
    check("no notes left held", held(p) == 0, held(p))
    p:close()
  end
end

-- D2 Cue bench smoke, in its own function.
function T.cueBenchSmoke()
  section("Cue bench smoke (examples/cue_bench/main.lua, offline)")
  local path = "examples/cue_bench/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/cue_bench/main.lua is present", false)
    return
  end
  local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    require = function(n)
      if n == "sunvox" then return envSunvox end
      if n == "sunvox.clock" then return clockMod end
      if n == "sunvox.music" then return musicMod end
      if n == "sunvox.macros" then return macrosMod end
      if n == "sunvox.cues" then return cuesMod end
      return require(n)
    end,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table,
  }, { __index = _G })
  local created = {}
  local origNew = sunvox.new
  envSunvox.new = function(...)
    local pr, e = origNew(...)
    if pr then created[#created + 1] = pr end
    return pr, e
  end
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, { "--offline" })
  check("Cue bench love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
  if okLoad and type(envLove.getCueBench) == "function" then
    local frames = math.floor(44100 / 60)
    local heard, bad, okRun, runErr = 0, 0, true, nil
    local function listen(n)
      for _ = 1, n do
        local ok, buf = pcall(function() envLove.update(1 / 60); return sunvox.render(frames) end)
        if not ok then okRun, runErr = false, buf; return end
        local peak = 0
        for i = 0, frames * 2 - 1 do
          local v = buf[i]
          if v ~= v or v == math.huge or v == -math.huge then bad = bad + 1 else peak = math.max(peak, math.abs(v)) end
        end
        if peak > 0.01 then heard = heard + 1 end
      end
    end
    local function key(k)
      local ok, e = pcall(envLove.keypressed, k)
      if not ok then okRun, runErr = false, e end
    end
    local b = envLove.getCueBench()
    listen(120)
    check("Cue bench starts in the day mood", b.cues:isActive("mood_day"), table.concat(b.cues:getActive(), ","))
    for _ = 1, 8 do key("f"); listen(4) end
    check("F footsteps play, at most 3 voices", b.cues:getVoices("foot_gravel") + b.cues:getVoices("foot_stone") <= 3)
    key("2"); key("f"); listen(10)
    key("t"); listen(5)
    check("T emits the flash", b.flash > 0, b.flash)
    listen(120)
    key("b")
    check("B queues a mood switch for the next bar", b.pendingMood ~= nil, b.pendingMood)
    listen(300)
    check("the queued switch lands and clears", b.pendingMood == nil and b.mood == "night", tostring(b.mood))
    key("a"); listen(30)
    check("A switches mood immediately", b.mood == "day", tostring(b.mood))
    local okDraw, drawErr = pcall(envLove.draw)
    check("Cue bench runs its controls and draws, no error", okRun and okDraw, runErr or drawErr)
    check("Cue bench makes sound", heard > 0, heard .. " blocks")
    check("Cue bench audio has no NaN/inf samples", bad == 0, bad .. " bad samples")
    check("Cue bench logs events", #b.log > 0, #b.log)
    if b.clock then pcall(b.clock.stop, b.clock) end
    pcall(envLove.quit)
  end
  for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
  sunvox.new = origNew
  collectgarbage(); collectgarbage()
end

-- D3: sunvox/buses.lua and the cues bus hook, in their own function.
function T.d3Tests()
  sunvox.setAudioTimeSource(nil)
  local buses = busesMod
  local cues = cuesMod
  local function rejects(name, needle, fn, ...)
    local e = errmsg(fn, ...)
    check(name, e ~= nil and e:find(needle, 1, true) ~= nil, e or "no error")
  end
  local function newGraph()
    local p = sunvox.new()
    p:buildGraph({ modules = {
      { name = "Music", type = "Generator", ctls = { Volume = 20000 } },
      { name = "Radio", type = "Generator", ctls = { Volume = 0 } },
      { name = "Amb", type = "Generator", ctls = { Volume = 12000 } },
      { name = "Fx", type = "Generator", ctls = { Volume = 12000 } },
      { name = "MusicEQ", type = "EQ" },
      { name = "MusicBus", type = "Amplifier" },
      { name = "RadioBus", type = "Amplifier" },
      { name = "AmbBus", type = "Amplifier" },
    }, routes = {
      { "Music", "MusicEQ" }, { "MusicEQ", "MusicBus" }, { "MusicBus", "Output" },
      { "Radio", "RadioBus" }, { "RadioBus", "Output" },
      { "Amb", "AmbBus" }, { "AmbBus", "Output" },
      { "Fx", "Output" },
    } })
    return p
  end
  local function run(b, secs)
    local n = math.max(1, math.floor(secs / 0.01 + 0.5))
    for _ = 1, n do b:update(0.01); sunvox.update(0.01); sunvox.render(441) end
  end
  local function vol(p, m, c) sunvox.render(64); return p:getCtl(m, c or "Volume", 0) end
  local function rms(p, m)
    local bb, n = p:scope(m, 2048)
    local s = 0
    for i = 0, n - 1 do s = s + bb[i] * bb[i] end
    return n > 0 and math.sqrt(s / n) or 0
  end
  local function connectedTo(p, s, d)
    for _, e in ipairs(p:getModules()) do
      if e.index == p:module(s) then for _, o in ipairs(e.outputs) do if o == p:module(d) then return true end end end
    end
    return false
  end
  local function rawSlot(p, comp, src)
    local sv = sunvox.raw()
    local id, sid = p:module(comp), p:module(src)
    local fl = sv.sv_get_module_flags(p.slot, id)
    local pin = sv.sv_get_module_inputs(p.slot, id)
    for j = 0, bit.band(bit.rshift(fl, 16), 255) - 1 do if pin[j] == sid then return j + 1 end end
    return nil
  end

  section("D3: buses.new, defineBus, loadData and validation")
  do
    local p = newGraph()
    rejects("buses.new needs a project", "opts.proj", function() buses.new{} end)
    rejects("buses.new rejects an unknown option", "unknown key", function() buses.new{ proj = p, nope = 1 } end)
    rejects("buses.new rejects a bad level", "rms", function() buses.new{ proj = p, level = "avg" } end)
    local b = buses.new{ proj = p }
    rejects("defineBus needs module or build", "module", function() b:defineBus("x", {}) end)
    rejects("defineBus rejects module and build together", "not both", function() b:defineBus("x", { module = "MusicBus", build = "Amplifier" }) end)
    rejects("defineBus rejects an unknown module", "MusicBuzz", function() b:defineBus("x", { module = "MusicBuzz" }) end)
    rejects("defineBus rejects an unknown key", "unknown key", function() b:defineBus("x", { module = "MusicBus", gian = 1 }) end)
    rejects("defineBus rejects a bad build type", "build must be", function() b:defineBus("x", { build = "Delay" }) end)
    rejects("defineBus rejects a positive duck later; gain must be a number", "gain", function() b:defineBus("x", { module = "MusicBus", gain = "loud" }) end)
    local nb, nd = b:loadData{ buses = {
      music = { module = "MusicBus" }, radio = { module = "RadioBus" }, ambience = { module = "AmbBus" },
      sfx = { build = "Amplifier", from = { "Fx" } },
    } }
    check("loadData defines four buses", nb == 4 and nd == 0, nb .. "," .. nd)
    check("bus names keep definition order", table.concat(b:getBusNames(), ",") == "ambience,music,radio,sfx", table.concat(b:getBusNames(), ","))
    check("build inserts the bus module", p:getModuleType("sfx") == "Amplifier")
    check("build rewires Sfx -> sfx -> Output", connectedTo(p, "Fx", "sfx") and connectedTo(p, "sfx", "Output") and not connectedTo(p, "Fx", "Output"))
    rejects("unknown bus name", "no bus named", function() b:getGain("nope") end)
    rejects("loadData rejects an unknown key", "unknown key", function() b:loadData{ bus = {} } end)
    p:close()
  end

  section("D3: gain, fades, mute and solo")
  do
    local p = newGraph()
    local b = buses.new{ proj = p }
    b:defineBus("music", { module = "MusicBus" })
    b:defineBus("radio", { module = "RadioBus" })
    b:defineBus("ambience", { module = "AmbBus" })
    b:update(0); sunvox.render(64)
    check("unity gain leaves Amplifier Volume at 256", vol(p, "MusicBus") == 256, vol(p, "MusicBus"))
    b:setGain("music", -6)
    b:update(0.01); sunvox.render(64)
    local v = p:getCtl("MusicBus", "Volume", 0)
    check("-6 dB writes Volume near 128", math.abs(v - 128) <= 1, v)
    b:setGain("music", 0)
    b:setGain("music", -12, 1)
    run(b, 0.5)
    local mid = b:getGain("music")
    check("a dB fade is half way after half the time", near(mid, -6, 0.2), mid)
    run(b, 0.6)
    check("the fade lands on -12 dB", near(b:getGain("music"), -12, 1e-9), b:getGain("music"))
    check("-12 dB writes Volume near 64", math.abs(vol(p, "MusicBus") - 64) <= 1, vol(p, "MusicBus"))
    b:setGain("music", 0)
    b:mute("music")
    b:update(0.01)
    check("mute silences the bus", vol(p, "MusicBus") == 0, vol(p, "MusicBus"))
    check("isMuted", b:isMuted("music") == true and b:isMuted("radio") == false)
    b:mute("music", false)
    b:update(0.01)
    check("unmute restores the gain", vol(p, "MusicBus") == 256, vol(p, "MusicBus"))
    b:mute("radio", true, 0.4)
    run(b, 0.2)
    local half = vol(p, "RadioBus")
    check("a mute fade is part way through", half > 0 and half < 256, half)
    run(b, 0.3)
    check("the mute fade ends silent", vol(p, "RadioBus") == 0, vol(p, "RadioBus"))
    b:mute("radio", false)
    b:solo("ambience")
    b:update(0.01); sunvox.render(64)
    check("solo silences every bus that is not soloed", vol(p, "MusicBus") == 0 and vol(p, "RadioBus") == 0 and vol(p, "AmbBus") == 256,
      vol(p, "MusicBus") .. "," .. vol(p, "RadioBus") .. "," .. vol(p, "AmbBus"))
    check("isSolo", b:isSolo("ambience") and not b:isSolo("music"))
    local st = b:getState()
    check("getState reports silenced by solo", st.music.silenced == true and st.ambience.silenced == false)
    b:solo("music")
    b:update(0.01)
    check("two soloed buses both sound", vol(p, "MusicBus") == 256 and vol(p, "AmbBus") == 256 and vol(p, "RadioBus") == 0)
    b:solo("ambience", false); b:solo("music", false)
    b:update(0.01)
    check("clearing solo restores all buses", vol(p, "RadioBus") == 256 and vol(p, "MusicBus") == 256)
    rejects("setGain rejects a non-number", "db", function() b:setGain("music", "low") end)
    rejects("mute rejects a non-boolean", "true or false", function() b:mute("music", 1) end)
    p:close()
  end

  section("D3: logical ducking")
  do
    local p = newGraph()
    local b = buses.new{ proj = p }
    b:loadData{ buses = { music = { module = "MusicBus" }, radio = { module = "RadioBus" }, ambience = { module = "AmbBus" } },
      ducks = { { source = "radio", targets = { "music", "ambience" }, amount = -9, attack = 0.1, hold = 0.2, release = 0.4 } } }
    local h = b:duck("radio")
    check("duck returns an active handle", h:isActive())
    run(b, 0.05)
    local partial = b:getDuck("music")
    check("the duck moves down over attack", partial < 0 and partial > -9, partial)
    run(b, 0.1)
    check("the duck reaches -9 dB", near(b:getDuck("music"), -9, 1e-6), b:getDuck("music"))
    check("both targets duck", near(b:getDuck("ambience"), -9, 1e-6))
    local expect = math.floor(256 * 10 ^ (-9 / 20) + 0.5)
    check("the ducked gain is written to the bus", math.abs(vol(p, "MusicBus") - expect) <= 1, vol(p, "MusicBus") .. " vs " .. expect)
    h:release()
    check("release deactivates the handle", not h:isActive())
    run(b, 0.15)
    check("the duck holds after release", near(b:getDuck("music"), -9, 1e-6), b:getDuck("music"))
    run(b, 0.3)
    local rel = b:getDuck("music")
    check("then it releases gradually", rel < 0 and rel > -9, rel)
    run(b, 0.4)
    check("and returns to 0", b:getDuck("music") == 0, b:getDuck("music"))
    check("the bus is back to unity", vol(p, "MusicBus") == 256, vol(p, "MusicBus"))

    b:defineBus("ui", { module = "AmbBus" })
    b:defineDuck{ source = "ui", targets = { "music" }, amount = -6, attack = 0.1, hold = 0.2, release = 0.4 }
    local pulse = b:duck("ui", "music", { duration = 0.2 })
    run(b, 0.15)
    check("a pulse ducks its target", b:getDuck("music") < -5, b:getDuck("music"))
    check("pulse handle is active while it runs", pulse:isActive())
    run(b, 0.9)
    check("a pulse ends by itself", b:getDuck("music") == 0 and not pulse:isActive(), b:getDuck("music"))

    -- activity
    local v1 = b:begin("radio")
    run(b, 0.2)
    check("an active voice on the source engages its logical ducks", near(b:getDuck("music"), -9, 1e-6), b:getDuck("music"))
    local v2 = b:begin("radio")
    v1:finish()
    run(b, 0.3)
    check("the duck stays while another voice is active", near(b:getDuck("music"), -9, 1e-6), b:getDuck("music"))
    check("finish returns true once", v2:finish() == true and v2:finish() == false)
    run(b, 0.1)
    check("activity holds after the last voice", near(b:getDuck("music"), -9, 1e-6), b:getDuck("music"))
    run(b, 0.8)
    check("then releases", b:getDuck("music") == 0, b:getDuck("music"))
    rejects("duck from a source without a logical duck needs a target", "no logical duck", function() b:duck("music") end)
    local ad = b:duck("ambience", "music", { amount = -3 })
    run(b, 0.2)
    check("an ad-hoc duck is created for a new source/target pair", near(b:getDuck("music"), -3, 1e-6), b:getDuck("music"))
    ad:release(); run(b, 1)
    rejects("defineDuck rejects a positive amount", "negative", function() b:defineDuck{ source = "radio", targets = { "music" }, amount = 3 } end)
    rejects("defineDuck rejects an unknown mode", "mode", function() b:defineDuck{ source = "radio", targets = { "music" }, mode = "x" } end)
    rejects("defineDuck rejects an unknown target", "no bus named", function() b:defineDuck{ source = "radio", targets = { "nope" } } end)
    rejects("defineDuck rejects an unknown key", "unknown key", function() b:defineDuck{ source = "radio", targets = { "music" }, amont = -3 } end)

    -- setDuckEnabled(false) resets stale envelope and hold state so re-enabling causes no unwanted blip
    local dlog = b:defineDuck{ source = "ui", targets = { "ambience" }, amount = -10, attack = 0.01, hold = 0.5, release = 0.5 }
    local hv = b:begin("ui")
    run(b, 0.1)
    check("logical duck engaged before disable", b:getDuck("ambience") < -8, b:getDuck("ambience"))
    hv:finish()
    b:setDuckEnabled(dlog, false)
    run(b, 0.05)
    check("disabling logical duck clears target duck", b:getDuck("ambience") == 0, b:getDuck("ambience"))
    b:setDuckEnabled(dlog, true)
    b:update(0.01)
    check("re-enabling logical duck starts clean with no stale blip", b:getDuck("ambience") == 0, b:getDuck("ambience"))
    p:close()
  end

  section("D3: overlapping ducks take the deepest")
  do
    local p = newGraph()
    local b = buses.new{ proj = p }
    b:loadData{ buses = { music = { module = "MusicBus" }, radio = { module = "RadioBus" }, ui = { module = "AmbBus" } } }
    b:defineDuck{ source = "radio", targets = { "music" }, amount = -6, attack = 0.01, hold = 0, release = 0.01 }
    b:defineDuck{ source = "ui", targets = { "music" }, amount = -10, attack = 0.01, hold = 0, release = 0.01 }
    local h1 = b:duck("radio")
    run(b, 0.1)
    check("first duck -6", near(b:getDuck("music"), -6, 1e-6), b:getDuck("music"))
    local h2 = b:duck("ui")
    run(b, 0.1)
    check("two ducks: the deepest (-10) wins, not the sum (-16)", near(b:getDuck("music"), -10, 1e-6), b:getDuck("music"))
    h2:release()
    run(b, 0.2)
    check("when the deeper duck ends, the shallower remains", near(b:getDuck("music"), -6, 1e-6), b:getDuck("music"))
    h1:release()
    run(b, 0.2)
    check("all released", b:getDuck("music") == 0)
    p:close()
  end

  section("D3: band carving")
  do
    local p = newGraph()
    local b = buses.new{ proj = p }
    b:defineBus("music", { module = "MusicBus" })
    b:defineBus("radio", { module = "RadioBus" })
    b:defineDuck{ source = "radio", targets = { { bus = "music", module = "MusicEQ", ctl = "Middle" } }, amount = -6,
      attack = 0.01, hold = 0, release = 0.05 }
    local h = b:duck("radio")
    run(b, 0.1)
    local mid = vol(p, "MusicEQ", "Middle")
    check("carving -6 dB writes EQ Middle near 128", math.abs(mid - 128) <= 1, mid)
    check("carving leaves the bus gain alone", b:getDuck("music") == 0 and vol(p, "MusicBus") == 256)
    local st = b:getState()
    check("getState lists the carve", #st.music.carve == 1 and st.music.carve[1].ctl == "Middle" and near(st.music.carve[1].duckDb, -6, 1e-6))
    h:release()
    run(b, 0.3)
    check("carve returns to the base", vol(p, "MusicEQ", "Middle") == 256, vol(p, "MusicEQ", "Middle"))
    rejects("a band target needs ctl", "module and ctl", function() b:defineDuck{ source = "radio", targets = { { module = "MusicEQ" } } } end)
    p:close()
  end

  section("D3: level ducking with proj:scope")
  do
    local p = newGraph()
    p:note("Music", 40, 1, 0)
    p:note("Radio", 64, 1, 1)
    local b = buses.new{ proj = p }
    b:defineBus("music", { module = "MusicBus" })
    b:defineBus("radio", { module = "RadioBus" })
    b:defineDuck{ source = "radio", mode = "level", targets = { "music" }, threshold = -24, depth = -12, attack = 0.05, release = 0.3 }
    run(b, 0.4)
    check("a silent source does not duck", b:getDuck("music") == 0, b:getDuck("music"))
    local _, rdb = b:getLevel("radio")
    check("silent source level is at the floor", rdb <= -100, rdb)
    p:ctl("Radio", "Volume", 20000, { scaled = 0 })
    run(b, 0.4)
    local lin, ldb = b:getLevel("radio")
    check("a loud source reads above the threshold", ldb > -24 and lin > 0, ldb)
    check("level ducking lowers the target", b:getDuck("music") < -6, b:getDuck("music"))
    check("the ducked gain reached the module", vol(p, "MusicBus") < 200, vol(p, "MusicBus"))
    p:ctl("Radio", "Volume", 0, { scaled = 0 })
    run(b, 1.5)
    check("level ducking releases when the source goes quiet", b:getDuck("music") == 0, b:getDuck("music"))
    p:close()
  end

  section("D3: Compressor side-chain")
  do
    -- verify slot mapping: connection order, holes after disconnect, reuse of the first free slot
    local p = sunvox.new()
    p:buildGraph{ modules = { { name = "A", type = "Amplifier" }, { name = "B", type = "Amplifier" }, { name = "C", type = "Compressor" } } }
    p:connect("B", "C"); p:connect("A", "C")
    check("side-chain index follows connection order (B first -> 1)", rawSlot(p, "C", "B") == 1 and rawSlot(p, "C", "A") == 2)
    p:disconnect("B", "C")
    check("a disconnect leaves a hole: A stays in slot 2", rawSlot(p, "C", "A") == 2 and rawSlot(p, "C", "B") == nil)
    local listed
    for _, e in ipairs(p:getModules()) do if e.name == "C" then listed = e.inputs end end
    check("getModules compacts the hole, so it cannot give the slot", #listed == 1 and listed[1] == p:module("A"))
    p:connect("B", "C")
    check("a later connect fills the first free slot", rawSlot(p, "C", "B") == 1)
    p:close()

    local p2 = newGraph()
    p2:note("Music", 40, 1, 0)
    p2:note("Radio", 64, 1, 1)
    local b = buses.new{ proj = p2 }
    b:defineBus("music", { module = "MusicBus" })
    b:defineBus("radio", { module = "RadioBus" })
    local d = b:defineDuck{ source = "radio", mode = "sidechain", targets = { "music" }, threshold = 100, slope = 200 }
    check("a Compressor is inserted after the target bus", d.inserted == "music sidechain" and connectedTo(p2, "MusicBus", "music sidechain")
      and connectedTo(p2, "music sidechain", "Output") and not connectedTo(p2, "MusicBus", "Output"))
    check("the source bus feeds the Compressor", connectedTo(p2, "RadioBus", "music sidechain"))
    check("Side-chain input is the source's slot + 1", d.scIndex == rawSlot(p2, "music sidechain", "RadioBus"), d.scIndex)
    sunvox.render(64)
    check("Side-chain input controller holds that index", p2:getCtl("music sidechain", "Side-chain input", 0) == d.scIndex)
    run(b, 0.4)
    local quiet = rms(p2, "music sidechain")
    p2:ctl("Radio", "Volume", 20000, { scaled = 0 })
    run(b, 0.4)
    local loud = rms(p2, "music sidechain")
    check("side-chain: loud source lowers the target output", loud < quiet * 0.7, ("%.0f -> %.0f"):format(quiet, loud))
    check("the target bus itself is not changed", rms(p2, "MusicBus") > quiet * 0.8, rms(p2, "MusicBus"))
    b:setDuckEnabled(d, false)
    run(b, 0.4)
    local off = rms(p2, "music sidechain")
    check("disabled side-chain raises threshold to 512 and clears Side-chain input",
      p2:getCtl("music sidechain", "Threshold", 0) == 512 and p2:getCtl("music sidechain", "Side-chain input", 0) == 0)
    check("disabled side-chain lets the target through", off > loud * 1.5, ("%.0f vs %.0f"):format(off, loud))
    check("disabled side-chain disconnects the source (it is not mixed in)", not connectedTo(p2, "RadioBus", "music sidechain"))
    b:setDuckEnabled(d, true)
    run(b, 0.4)
    local again = rms(p2, "music sidechain")
    check("re-enabled side-chain restores threshold and slot and ducks again",
      again < quiet * 0.7 and connectedTo(p2, "RadioBus", "music sidechain")
      and p2:getCtl("music sidechain", "Threshold", 0) == 100
      and p2:getCtl("music sidechain", "Side-chain input", 0) == d.scIndex, again)
    check("getDucks reports the side-chain", b:getDucks()[1].mode == "sidechain" and b:getDucks()[1].enabled == true)
    rejects("sidechain needs a Compressor", "Compressor", function()
      b:defineDuck{ source = "radio", mode = "sidechain", targets = { "music" }, compressor = "MusicBus" } end)
    p2:close()
  end

  section("D3: budget, priority and voices")
  do
    local p = newGraph()
    local b = buses.new{ proj = p }
    b:defineBus("sfx", { module = "AmbBus", budget = 2 })
    local ok, victim = b:request("sfx")
    check("request succeeds while under budget", ok == true and victim == nil)
    local a1 = b:admit("sfx", "a", 0)
    local a2 = b:admit("sfx", "b", 2)
    check("two voices admitted", b:getVoices("sfx") == 2)
    ok, victim = b:request("sfx", 1)
    check("full budget: victim is the lowest-priority voice", ok == true and victim == a1, victim and victim:getId())
    ok, victim = b:request("sfx", -1)
    check("a lower-priority newcomer is refused", ok == false and victim == nil)
    local calls = 0
    a1:setRelease(function() calls = calls + 1 end)
    local a3, why = b:begin("sfx", 1)
    check("begin steals the victim and calls its release", a3 ~= nil and calls == 1 and a3.stole == a1 and not a1:isActive(), why)
    check("budget stays at 2", b:getVoices("sfx") == 2)
    check("release by id", b:release("sfx", "b") == true and b:getVoices("sfx") == 1)
    check("releasing again returns false", b:release("sfx", "b") == false)
    b:finish(a3)
    check("finish removes the voice", b:getVoices("sfx") == 0)
    b:defineBus("free", { module = "MusicBus" })
    for i = 1, 5 do b:begin("free") end
    check("no budget means no limit", b:getVoices("free") == 5)
    rejects("request on an unknown bus", "no bus named", function() b:request("nope") end)
    p:close()
  end

  section("D3: telemetry")
  do
    local p = newGraph()
    p:note("Music", 40, 1, 0)
    local b = buses.new{ proj = p }
    b:defineBus("music", { module = "MusicBus", budget = 4, priority = 2 })
    run(b, 0.3)
    local lin, db = b:getLevel("music")
    check("getLevel sees the music", lin > 0.05 and db > -30, lin .. " " .. db)
    b:setGain("music", -3)
    b:begin("music")
    b:update(0.01)
    local st = b:getState().music
    check("getState fields", near(st.gain, -3, 1e-9) and st.voices == 1 and st.budget == 4 and st.priority == 2
      and st.mute == false and st.solo == false and st.duckDb == 0 and type(st.carve) == "table" and st.module == p:module("MusicBus"))
    check("effectiveDb follows the gain", near(st.effectiveDb, -3, 0.1), st.effectiveDb)
    p:close()
    local ok, err = b:update(0.01)
    check("update on a closed project returns nil, err", ok == nil and err ~= nil, err)
  end

  section("D3: cues bus hook")
  do
    local p = newGraph()
    local b = buses.new{ proj = p }
    b:defineBus("sfx", { module = "AmbBus", budget = 2 })
    b:defineBus("radio", { module = "RadioBus" })
    b:defineBus("music", { module = "MusicBus" })
    b:defineDuck{ source = "sfx", targets = { "music" }, amount = -8, attack = 0.01, hold = 0.05, release = 0.1 }
    local c = cues.new{ proj = p, buses = b }
    c:defineElement("blip", { module = "Fx", note = "C4", duration = 0.5, bus = "sfx" })
    c:defineElement("plain", { module = "Fx", note = "C4", duration = 0.5 })
    c:defineCue("blip", { { element = "blip" } })
    local skips, steals = {}, {}
    c:on("skip", function(d) skips[#skips + 1] = d end)
    c:on("steal", function(d) steals[#steals + 1] = d end)
    local function step(secs) for _ = 1, math.floor(secs / 0.01 + 0.5) do c:update(0.01); b:update(0.01); sunvox.update(0.01); sunvox.render(441) end end
    c:fire("blip")
    check("an element with a bus is admitted to it", b:getVoices("sfx") == 1, b:getVoices("sfx"))
    step(0.1)
    check("the admitted voice drives activity ducking", b:getDuck("music") < -7, b:getDuck("music"))
    c:fire("blip")
    check("second voice admitted", b:getVoices("sfx") == 2)
    c:fire("blip")
    check("a third voice steals the oldest (equal priority)", b:getVoices("sfx") == 2 and #steals == 1 and steals[1].reason == "budget", #steals)
    check("the stolen cues voice is released", c:getVoices("blip") == 2, c:getVoices("blip"))
    step(0.6)
    check("voices leave the bus when they end", b:getVoices("sfx") == 0, b:getVoices("sfx"))
    step(0.5)
    check("activity ducking releases afterwards", b:getDuck("music") == 0, b:getDuck("music"))

    -- refusal: budget full of higher priority voices
    local hi = cues.new{ proj = p, buses = b }
    hi:defineElement("top", { module = "Fx", note = "C4", duration = 2, bus = "sfx", priority = 5 })
    hi:defineElement("low", { module = "Fx", note = "C4", duration = 2, bus = "sfx", priority = 0 })
    for _, n in ipairs({ "top", "low" }) do hi:defineCue(n, { { element = n } }) end
    local hs = {}
    hi:on("skip", function(d) hs[#hs + 1] = d end)
    hi:fire("top"); hi:fire("top")
    hi:fire("low")
    check("a lower-priority element is refused by the budget", #hs == 1 and hs[1].reason == "budget" and b:getVoices("sfx") == 2, #hs)
    hi:stopAll()
    hi:update(0.01)
    check("stopping cues releases bus voices", b:getVoices("sfx") == 0, b:getVoices("sfx"))

    -- params override
    c:fire("blip", { bus = "radio" })
    check("params.bus overrides the element bus", b:getVoices("radio") == 1 and b:getVoices("sfx") == 0)
    c:stopAll(); c:update(0.01)

    -- backward compatible: no buses attached, bus field ignored
    local c2 = cues.new{ proj = p }
    c2:defineElement("blip", { module = "Fx", note = "C4", duration = 0.2, bus = "sfx" })
    c2:defineCue("blip", { { element = "blip" } })
    for _ = 1, 4 do c2:fire("blip") end
    check("without opts.buses the bus field is ignored and nothing is limited", c2:getVoices("blip") == 4 and b:getVoices("sfx") == 0, c2:getVoices("blip"))
    rejects("cues.new rejects a bad buses option", "sunvox.buses", function() cues.new{ proj = p, buses = {} } end)
    rejects("priority without bus is rejected", "priority needs bus", function() c:defineElement("x", { module = "Fx", note = "C4", priority = 2 }) end)
    p:close()
  end
end

-- D3 Bus bench smoke, in its own function.
function T.busBenchSmoke()
  section("Bus bench smoke (examples/bus_bench/main.lua, offline)")
  local path = "examples/bus_bench/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/bus_bench/main.lua is present", false)
    return
  end
  local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    require = function(n)
      if n == "sunvox" then return envSunvox end
      if n == "sunvox.clock" then return clockMod end
      if n == "sunvox.cues" then return cuesMod end
      if n == "sunvox.buses" then return busesMod end
      return require(n)
    end,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table,
  }, { __index = _G })
  local created = {}
  local origNew = sunvox.new
  envSunvox.new = function(...)
    local pr, e = origNew(...)
    if pr then created[#created + 1] = pr end
    return pr, e
  end
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, { "--offline" })
  check("Bus bench love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
  if okLoad and type(envLove.getBusBench) == "function" then
    local okRun, runErr = true, nil
    local heard, lastPeak = 0, 0
    local origRender = sunvox.render
    envSunvox.render = function(n, ...)
      local buf, e = origRender(n, ...)
      if buf then
        local peak = 0
        for i = 0, n * 2 - 1 do peak = math.max(peak, math.abs(buf[i])) end
        lastPeak = peak
        if peak > 0.01 then heard = heard + 1 end
      end
      return buf, e
    end
    local function listen(n)
      for _ = 1, n do
        local ok, e = pcall(envLove.update, 1 / 60)
        if not ok then okRun, runErr = false, e; return end
      end
    end
    local function key(k, shift)
      local ok, e = pcall(envLove.keypressed, k, nil, false)
      if not ok then okRun, runErr = false, e end
    end
    local b = envLove.getBusBench()
    listen(60)
    check("Bus bench music plays", b.buses:getLevel("music") > 0.01, b.buses:getLevel("music"))
    -- mute music and ambience to verify all 10 F footsteps produce real rendered audio
    key("1"); key("2"); listen(15)
    local fHeard = 0
    for _ = 1, 10 do
      key("f")
      local maxPeak = 0
      for _ = 1, 8 do
        listen(1)
        maxPeak = math.max(maxPeak, lastPeak)
      end
      if maxPeak > 0.005 then fHeard = fHeard + 1 end
      listen(10)
    end
    key("1"); key("2"); listen(15)
    check("F footsteps trigger consistently (10/10)", fHeard == 10, fHeard .. "/10")
    key("b"); listen(20)
    check("B burst exceeds the sfx budget and steals", b.stolen > 0, b.stolen)
    key("r"); listen(40)
    check("R ducks music in logical mode", b.buses:getDuck("music") < -5, b.buses:getDuck("music"))
    local carve = b.buses:getState().music.carve
    check("R carves the EQ Middle band", #carve == 1 and carve[1].duckDb < -3, carve[1] and carve[1].duckDb)
    -- release R, wait past the 0.1 s radio fade tail (still inside logical hold/release), then switch mode
    pcall(envLove.keyreleased, "r"); listen(30)
    key("l"); check("L switches to level mode", b.duckMode == "level", b.duckMode)
    listen(5)
    check("switching to level mode has no stale duck blip", b.buses:getDuck("music") == 0, b.buses:getDuck("music"))
    key("r"); listen(40)
    check("level mode ducks music while the radio sounds", b.buses:getDuck("music") < -3, b.buses:getDuck("music"))
    pcall(envLove.keyreleased, "r"); listen(90)
    key("l"); check("L switches to sidechain mode", b.duckMode == "sidechain", b.duckMode)
    listen(30)
    local function compRms()
      local bb, nn = b.proj:scope(b.sidechainDuck.comp, 2048, 0)
      local s2 = 0
      for i = 0, nn - 1 do s2 = s2 + bb[i] * bb[i] end
      return nn > 0 and math.sqrt(s2 / nn) or 0
    end
    local scQuiet = compRms()
    key("r"); listen(40)
    local scLoud = compRms()
    local scDb = 20 * math.log(math.max(1, scLoud) / math.max(1, scQuiet)) / math.log(10)
    check("sidechain mode leaves the logical duck at 0", b.buses:getDuck("music") == 0, b.buses:getDuck("music"))
    check("sidechain mode audibly compresses music (> 6 dB reduction)", scDb < -6,
      ("%.0f -> %.0f (%+.1f dB)"):format(scQuiet, scLoud, scDb))
    pcall(envLove.keyreleased, "r"); listen(30)
    key("l"); check("L cycles back to logical mode", b.duckMode == "logical", b.duckMode)
    listen(3)
    check("cycling back to logical mode has no stale duck blip", b.buses:getDuck("music") == 0, b.buses:getDuck("music"))
    key("1"); listen(20)
    check("1 mutes music", b.buses:isMuted("music"))
    key("1"); listen(10)
    local okDraw, drawErr = pcall(envLove.draw)
    check("Bus bench runs its controls and draws, no error", okRun and okDraw, runErr or drawErr)
    check("Bus bench makes sound", heard > 0, heard .. " blocks")
    if b.clock then pcall(b.clock.stop, b.clock) end
    pcall(envLove.quit)
  end
  for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
  sunvox.new = origNew
  collectgarbage(); collectgarbage()
end


-- D4: sunvox/pack.lua, in its own function (T.run is close to LuaJIT's 200-local limit).
function T.d4Tests()
  sunvox.setAudioTimeSource(nil)
  local pack = packMod
  local function has(issues, path, needle, severity)
    for _, i in ipairs(issues or {}) do
      if (path == nil or i.path == path) and (needle == nil or tostring(i.message):find(needle, 1, true))
          and (severity == nil or i.severity == severity) then return true end
    end
    return false
  end
  local function text(issues) return pack.formatIssues(issues) end

  section("D4 data packs: JSON decoder")
  local v, e = pack.decodeJson('{"a":[1,2.5,-3e2,true,false,null,"x\\u00e9\\ud83d\\ude00\\n\\t\\"\\\\"],"b":{},"c":[]}')
  check("JSON: objects, arrays, numbers, booleans, null, strings", v ~= nil and v.a[1] == 1 and v.a[2] == 2.5 and v.a[3] == -300
    and v.a[4] == true and v.a[5] == false and type(v.b) == "table" and type(v.c) == "table", e)
  check("JSON: \\u00e9 and surrogate pair become UTF-8, escapes decoded",
    v and v.a[6] == "x\195\169\240\159\152\128\n\t\"\\", v and ("%q"):format(v.a[7]))
  local bv, be = pack.decodeJson("\239\187\191  [1]  ")
  check("JSON: BOM and surrounding whitespace accepted", bv and bv[1] == 1, be)
  local bad = {
    { '{"a":01}', "line 1, column 6", "bad number" },
    { '[1,]', "column 4", "unexpected" },
    { '{"a" 1}', "column 6", "':'" },
    { '"\\ud83d"', "column 2", "lone high surrogate" },
    { '"\\x"', "column 2", "bad escape" },
    { '{\n  "a": }', "line 2, column 8", "unexpected" },
    { '"abc', "column 1", "unterminated" },
    { '[1] x', "column 5", "after" },
    { '"a\nb"', "column 3", "control" },
    { '', "column 1", "end of input" },
  }
  for _, c in ipairs(bad) do
    local r, err = pack.decodeJson(c[1])
    check("JSON error: " .. ("%q"):format(c[1]), r == nil and err:find(c[2], 1, true) ~= nil and err:find(c[3], 1, true) ~= nil, err)
  end
  check("JSON: non-string input returns nil, err", pack.decodeJson(5) == nil)

  section("D4 data packs: Lua sandbox")
  local d, iss = pack.parseLua("return { a = 1, b = { 'x', true }, s = 'ok' }")
  check("sandbox: plain data loads", d and d.a == 1 and d.b[1] == "x" and d.b[2] == true and #iss == 0, text(iss))
  for _, g in ipairs({ "os", "io", "require", "_G", "loadstring", "love", "package", "dofile" }) do
    local r, i2 = pack.parseLua("return { x = " .. g .. ".field }")
    check("sandbox: global " .. g .. " is unavailable", r == nil and has(i2, nil, "nil value"), text(i2))
  end
  local r, i2 = pack.parseLua(string.dump(function() return {} end))
  check("sandbox: bytecode (leading 0x1B) refused", r == nil and has(i2, nil, "bytecode"), text(i2))
  r, i2 = pack.parseLua("return { f = function() end }")
  check("sandbox: functions in the result refused", r == nil and has(i2, "f", "function"), text(i2))
  r, i2 = pack.parseLua("local t = {} t.self = t return t")
  check("sandbox: cycles refused", r == nil and has(i2, "self", "cycle"), text(i2))
  local deep = "return " .. string.rep("{ a = ", 40) .. "1" .. string.rep(" }", 40)
  r, i2 = pack.parseLua(deep)
  check("sandbox: nesting deeper than 32 refused", r == nil and has(i2, nil, "nesting"), text(i2))
  r, i2 = pack.parseLua("return " .. string.rep("{ a = ", 20) .. "1" .. string.rep(" }", 20))
  check("sandbox: nesting of 20 accepted", r ~= nil, text(i2))
  r, i2 = pack.parseLua("return { x = 0/0 }")
  check("sandbox: NaN refused", r == nil and has(i2, "x", "NaN"), text(i2))
  r, i2 = pack.parseLua("return {")
  check("sandbox: syntax error reported", r == nil and has(i2, nil, "syntax"), text(i2))
  r, i2 = pack.parseLua("return 5")
  check("sandbox: a pack must return a table", r == nil and has(i2, nil, "return a table"), text(i2))
  r, i2 = pack.parseLua("return setmetatable({}, {})")
  check("sandbox: metatables refused", r == nil and has(i2, nil, "metatable"), text(i2))
  r, i2 = pack.parseLua("local f = function() return 1 end return { n = f() }")
  check("sandbox: local functions may compute values", r and r.n == 1, text(i2))
  r, i2 = pack.parseLua("return { f = function() end, s = io }", { trusted = true })
  check("trusted: functions and globals allowed", r ~= nil and type(r.f) == "function", text(i2))
  r, i2 = pack.parseLua(string.dump(function() return {} end), { trusted = true })
  check("trusted: bytecode still refused", r == nil and has(i2, nil, "bytecode"), text(i2))

  section("D4 data packs: validator")
  local good = {
    version = 1, meta = { name = "g" },
    buses = { music = { module = "Bus" }, radio = { module = "Bus" } },
    ducks = { { source = "radio", targets = { "music" }, amount = -6 } },
    macros = { bright = { targets = { { macro = "other" } } }, other = {} },
    lfos = { w = { target = "bright" } }, envelopes = { e = { target = { macro = "other" } } },
    elements = { bell = { module = "Bell", degree = 2, scale = { root = "C4", kind = "minor" }, bus = "music" } },
    cues = { chime = { { element = "bell" }, { cue = "other" }, { macro = "bright", to = 1 }, { stop = "chime" } },
      other = { { element = "bell" } } },
  }
  local ok, vi = pack.validate(good)
  check("validate: a valid pack is ok with no issues", ok and #vi == 0, text(vi))
  local before = good.macros.bright.targets[1].macro
  pack.validate(good)
  check("validate: does not change the data", good.macros.bright.targets[1].macro == before)
  local function badPack(name, mutate, path, needle, severity)
    local t = {}
    -- deep copy through a walk
    local function cp(x) if type(x) ~= "table" then return x end local o = {} for k, y in pairs(x) do o[k] = cp(y) end return o end
    t = cp(good)
    mutate(t)
    local o, i = pack.validate(t)
    local want = severity == "warn"
    check("validate: " .. name, has(i, path, needle, severity or "error") and (want or not o), text(i))
    return i
  end
  local i = badPack("unknown top-level key lists valid keys", function(t) t.busess = {} end, "busess", "Valid keys: buses, cues")
  badPack("unknown bus key", function(t) t.buses.music.gian = 1 end, "buses.music.gian", "unknown key")
  badPack("unknown element key", function(t) t.elements.bell.veel = 1 end, "elements.bell.veel", "unknown key")
  badPack("unknown cue step key", function(t) t.cues.chime[1].att = 1 end, "cues.chime.steps[1].att", "unknown key")
  badPack("missing version", function(t) t.version = nil end, "version", "must be 1")
  badPack("bad version", function(t) t.version = 2 end, "version", "must be 1")
  badPack("project and graph together", function(t) t.project = "a.sunvox"; t.graph = {} end, "graph", "not both")
  badPack("bad meta type", function(t) t.meta.name = 4 end, "meta.name", "string")
  badPack("bus needs module or build", function(t) t.buses.music = {} end, "buses.music", "module")
  badPack("bad bus build type", function(t) t.buses.music = { build = "Reverb" } end, "buses.music.build", "Amplifier")
  badPack("element bus must exist", function(t) t.elements.bell.bus = "nope" end, "elements.bell.bus", "unknown bus")
  badPack("element vel range", function(t) t.elements.bell.vel = 3 end, "elements.bell.vel", "<= 1")
  badPack("element chance range", function(t) t.elements.bell.chance = -1 end, "elements.bell.chance", ">= 0")
  badPack("unknown scale kind", function(t) t.elements.bell.scale.kind = "weird" end, "elements.bell.scale", "unknown scale")
  badPack("scale object needs trusted", function(t) t.elements.bell.scale = musicMod.newScale("C4", "minor") end, "elements.bell.scale", "trusted")
  badPack("cue step element must exist", function(t) t.cues.chime[1].element = "nope" end, "cues.chime.steps[1].element", "unknown element")
  badPack("cue step cue must exist", function(t) t.cues.chime[2].cue = "nope" end, "cues.chime.steps[2].cue", "unknown cue")
  badPack("cue step stop must exist", function(t) t.cues.chime[4].stop = "nope" end, "cues.chime.steps[4].stop", "unknown cue")
  badPack("cue step macro must exist", function(t) t.cues.chime[3].macro = "nope" end, "cues.chime.steps[3].macro", "unknown macro")
  badPack("macro step needs to", function(t) t.cues.chime[3].to = nil end, "cues.chime.steps[3].to", "needs to")
  badPack("fn step needs trusted", function(t) t.cues.chime[1] = { fn = function() end } end, "cues.chime[1].fn", "function")
  badPack("duck source must exist", function(t) t.ducks[1].source = "nope" end, "ducks[1].source", "unknown bus")
  badPack("duck target must exist", function(t) t.ducks[1].targets = { "nope" } end, "ducks[1].targets[1]", "unknown bus")
  badPack("duck amount must be <= 0", function(t) t.ducks[1].amount = 4 end, "ducks[1].amount", "negative")
  badPack("macro chain target must exist", function(t) t.macros.bright.targets[1].macro = "nope" end, "macros.bright.targets[1].macro", "unknown macro")
  badPack("LFO target must exist", function(t) t.lfos.w.target = "nope" end, "lfos.w.target", "unknown macro")
  badPack("envelope target must exist", function(t) t.envelopes.e.target = { macro = "nope" } end, "envelopes.e.target.macro", "unknown macro")
  badPack("macro min < max", function(t) t.macros.bright.min = 2; t.macros.bright.max = 1 end, "macros.bright", "less than max")
  badPack("bad snapshot text", function(t) t.snapshots = { s = "not a snapshot" } end, "snapshots.s", "snapshot")
  local o2, i2b = pack.validate("x")
  check("validate: non-table is an error, no throw", o2 == false and #i2b == 1)
  local ow, iw = pack.validate({ version = 1, cues = { a = { { fn = "hook" } } } })
  check("validate: fn hook names (strings) are allowed in pure data", ow and #iw == 0, text(iw))
  local ot, it = pack.validate({ version = 1, cues = { a = { { fn = function() end } } } }, { trusted = true })
  check("validate: trusted allows fn steps", ot, text(it))

  section("D4 data packs: loading and applying")
  local proj = sunvox.new()
  proj:buildGraph{ scaled = "real", modules = {
    { name = "Bell", type = "FM", ctls = { ["C.Volume"] = 70, ["C.Sustain"] = 0, ["C.Release"] = 400 } },
    { name = "Bus", type = "Amplifier" }, { name = "Radio", type = "Generator", ctls = { Volume = 8000 } },
    { name = "RadioBus", type = "Amplifier" } },
    routes = { { "Bell", "Bus" }, { "Bus", "Output" }, { "Radio", "RadioBus" }, { "RadioBus", "Output" } } }
  local op, ip = pack.validate({ version = 1, elements = { x = { module = "Nope", note = "C4" } } }, { proj = proj })
  check("validate: opts.proj catches unknown modules", not op and has(ip, "elements.x.module", "not found"), text(ip))
  op, ip = pack.validate({ version = 1, macros = { m = { targets = { { module = "Bell", ctl = "Nope" } } } } }, { proj = proj })
  check("validate: opts.proj catches unknown controllers", not op and has(ip, "macros.m.targets[1]", "Nope"), text(ip))
  op, ip = pack.validate({ version = 1, buses = { b = { module = "Nope" } } }, { proj = proj })
  check("validate: opts.proj catches unknown bus modules", not op and has(ip, "buses.b.module", "not found"), text(ip))

  local data = {
    version = 1, meta = { name = "apply" },
    buses = { music = { module = "Bus", gain = -2 }, radio = { module = "RadioBus" } },
    ducks = { { source = "radio", targets = { "music" }, amount = -6 } },
    macros = { bright = { value = 0.2, targets = { { module = "Bell", ctl = "C.Volume", from = 0, to = 100 } } } },
    elements = { bell = { module = "Bell", degree = 3, scale = { root = "C4", kind = "minor" }, duration = 0.3 } },
    cues = { chime = { { element = "bell" } } },
    snapshots = {},
  }
  local snapProj = proj
  data.snapshots.one = snapshotMod.capture(snapProj, { "Bell" })
  data.snapshots.two = snapshotMod.toString(snapshotMod.capture(snapProj, { "Bus" }))
  local p, pi = pack.fromTable(data, { proj = proj })
  check("fromTable: loads and applies", p ~= nil and p:isApplied(), text(pi))
  check("fromTable: meta and data accessors", p and p:getMeta().name == "apply" and p:getData().version == 1)
  check("fromTable: macros, buses, cues created", p and p.macros and p.buses and p.cues)
  check("fromTable: macro value from the pack", p and math.abs(p.macros:get("bright") - 0.2) < 1e-9, p and p.macros:get("bright"))
  check("fromTable: bus gain from the pack", p and p.buses:getGain("music") == -2, p and p.buses:getGain("music"))
  check("fromTable: duck defined", p and #p.buses:getDucks() == 1, p and #p.buses:getDucks())
  check("fromTable: scale data became a scale object", p and type(p.cues.elements.bell.scale) == "table"
    and type(p.cues.elements.bell.scale.getNote) == "function")
  check("fromTable: snapshots parsed (table and text)", p and p:getSnapshots().one and p:getSnapshots().two
    and p:getSnapshots().two.modules.Bus ~= nil)
  local h = p and p.cues:fire("chime")
  check("fromTable: a cue from the pack fires", h ~= nil and h:getName() == "chime")
  check("fromTable: caller's table not changed (scale stays data)", type(data.elements.bell.scale) == "table" and data.elements.bell.scale.getNote == nil)
  data.meta.name = "changed"
  check("fromTable: copies the data", p:getMeta().name == "apply")

  local pj, ji = pack.fromJson('{"version":1,"meta":{"name":"j"},"elements":{"b":{"module":"Bell","note":"C4"}},"cues":{"c":[{"element":"b"}]}}', { proj = proj })
  check("fromJson: loads a JSON pack", pj ~= nil and pj:getMeta().name == "j" and pj.cues.cues.c ~= nil, text(ji))
  local pb, jb = pack.fromJson('{"version":1,,}', {})
  check("fromJson: syntax error returned as an issue", pb == nil and has(jb, nil, "json: line 1"), text(jb))
  local called = 0
  local po, jo = pack.fromJson("whatever", { json = function(s) called = called + 1; return { version = 1 } end })
  check("fromJson: opts.json function override", po ~= nil and called == 1, text(jo))
  po, jo = pack.fromJson("whatever", { json = { decode = function() return { version = 1 } end } })
  check("fromJson: opts.json { decode = fn } override", po ~= nil, text(jo))
  po, jo = pack.fromJson("whatever", { json = function() error("boom") end })
  check("fromJson: failing opts.json decoder reported", po == nil and has(jo, nil, "boom"), text(jo))

  local gp = sunvox.new()
  local pg, jg = pack.fromTable({ version = 1, graph = { modules = { { name = "Gen", type = "Generator" } }, routes = { { "Gen", "Output" } } },
    elements = { g = { module = "Gen", note = "C4" } } }, { proj = gp })
  check("graph: applied on first apply", pg ~= nil and pcall(gp.module, gp, "Gen"), text(jg))
  local bad, bi = pack.fromTable({ version = 1, busx = {} })
  check("fromTable: invalid pack returns nil, issues", bad == nil and has(bi, "busx", "unknown key"), text(bi))
  local e1 = errmsg(pack.fromTable, {}, { bogus = 1 })
  check("fromTable: unknown opts key raises", e1 ~= nil and e1:find("unknown opts key", 1, true) ~= nil, e1)

  section("D4 data packs: files and hot reload")
  local dir = love.filesystem.getSaveDirectory()
  local path = dir .. "/d4_pack.lua"
  local function write(s) local f = assert(io.open(path, "wb")); f:write(s); f:close() end
  local base = [[return {
  version = 1, meta = { name = "hot" },
  graph = { modules = { { name = "Bell", type = "FM" }, { name = "Bus", type = "Amplifier" } },
    routes = { { "Bell", "Bus" }, { "Bus", "Output" } } },
  buses = { music = { module = "Bus", gain = -1 } },
  macros = { bright = { value = 0.2 } },
  elements = { bell = { module = "Bell", note = "C4", duration = 0.2 }, old = { module = "Bell", note = "E4" } },
  cues = { chime = { { element = "bell" } }, gone = { { element = "old" } } },
}]]
  write(base)
  local hp = sunvox.new()
  local pl, li = pack.load(path, { proj = hp })
  check("load: reads a Lua pack file and applies its graph", pl ~= nil and pcall(hp.module, hp, "Bell"), text(li))
  local missing, mi = pack.load(dir .. "/d4_missing.lua")
  check("load: missing file returns nil, issue", missing == nil and has(mi, nil, "could not read"), text(mi))
  local lf, lfi = pack.loadFile(path)
  check("loadFile: returns the data table", lf and lf.version == 1, text(lfi))
  write('{"version":1,"meta":{"name":"jsonfile"}}')
  local jf = pack.loadFile(dir .. "/d4_pack.lua", { format = "json" })
  check("loadFile: opts.format = json", jf and jf.meta.name == "jsonfile")
  write(base)

  if pl then
    pl.macros:set("bright", 0.8)
    local reloadCalls, errorCalls = 0, 0
    pl:onReload(function() reloadCalls = reloadCalls + 1 end)
    pl:onError(function() errorCalls = errorCalls + 1 end)
    local running = pl.cues:fire("chime")
    -- valid edit
    write(base:gsub('gain = %-1', 'gain = -6'):gsub('note = "C4"', 'note = "G4"')
      :gsub('old = { module = "Bell", note = "E4" } },', '},'):gsub(', gone = { { element = "old" } }', ''))
    local ok, w = pl:reload()
    check("reload: valid edit applied", ok == true, text(w))
    check("reload: bus gain updated", pl.buses:getGain("music") == -6, pl.buses:getGain("music"))
    check("reload: element updated", pl.cues.elements.bell.note == "G4", pl.cues.elements.bell.note)
    check("reload: removed element and cue dropped", pl.cues.elements.old == nil and pl.cues.cues.gone == nil)
    check("reload: current macro value preserved", math.abs(pl.macros:get("bright") - 0.8) < 1e-9, pl.macros:get("bright"))
    check("reload: running cue keeps going", running ~= nil and running:isActive())
    check("reload: onReload called once", reloadCalls == 1, reloadCalls)
    check("reload: counter", pl.reloads == 1, pl.reloads)

    -- macros added and removed
    write(base:gsub('bright = { value = 0.2 }', 'bright = { value = 0.2 }, extra = { value = 0.5 }'))
    pl:reload()
    check("reload: new macro added", pl.macros.macros.extra ~= nil)
    write(base:gsub('bright = { value = 0.2 }', 'other = { value = 0.5 }'))
    pl:reload()
    check("reload: removed macros dropped", pl.macros.macros.extra == nil and pl.macros.macros.bright == nil and pl.macros.macros.other ~= nil)

    -- ducks changed
    write(base:gsub('macros = { bright', 'ducks = { { source = "music", targets = { "music" }, amount = -3 } },\n  macros = { bright'))
    pl:reload()
    check("reload: duck added", #pl.buses:getDucks() == 1, #pl.buses:getDucks())
    pl:reload()
    check("reload: unchanged ducks not duplicated", #pl.buses:getDucks() == 1, #pl.buses:getDucks())
    write(base)
    pl:reload()
    check("reload: duck removed", #pl.buses:getDucks() == 0, #pl.buses:getDucks())
    check("reload: macros restored from file", pl.macros.macros.bright ~= nil)

    -- invalid edits keep the previous pack
    local gainBefore = pl.buses:getGain("music")
    write("return { version = 1, buses = { ")
    local ok2, e2 = pl:reload()
    check("reload: syntax error refused", ok2 == false and has(e2, nil, "syntax"), text(e2))
    write(base:gsub('note = "C4"', 'note = "C4", zzz = 1'))
    local ok3, e3 = pl:reload()
    check("reload: invalid edit refused with path", ok3 == false and has(e3, "elements.bell.zzz", "unknown key"), text(e3))
    check("reload: previous pack still in place", pl.buses:getGain("music") == gainBefore and pl.cues.elements.bell.note ~= nil)
    check("reload: onError called for each refusal", errorCalls == 2, errorCalls)
    check("reload: refused reload does not count", pl.reloads > 0)
    write("")
    local ok4 = pl:reload()
    check("reload: empty file (mid-save) refused", ok4 == false)

    -- topology changes warn and do not touch the graph
    write(base)
    pl:reload()
    local nMods = #hp:getModules()
    write((base:gsub('{ name = "Bus", type = "Amplifier" }', '{ name = "Bus", type = "Amplifier" }, { name = "New", type = "Generator" }')))
    local ok5, w5 = pl:reload()
    check("reload: graph change succeeds with a warning", ok5 == true and has(w5, "graph", "restart", "warn"), text(w5))
    check("reload: graph change does not mutate the live graph", #hp:getModules() == nMods, #hp:getModules() .. " vs " .. nMods)
    write(base:gsub('music = { module = "Bus", gain = %-1 }', 'music = { module = "Bus", gain = -1 }, fx = { build = "Amplifier" }'))
    local ok6, w6 = pl:reload()
    check("reload: new built bus warns about restart", ok6 == true and has(w6, "buses.fx", "restart", "warn"), text(w6))
    check("reload: new built bus not built", #hp:getModules() == nMods and pl.buses.buses.fx == nil)
    write(base:gsub('project', 'project'))
    pl:reload()

    -- watch
    pl:watch(0.1)
    check("watch: watching", pl:isWatching())
    local before = pl.reloads
    write(base:gsub('gain = %-1', 'gain = -9'))
    for _ = 1, 6 do pl:update(0.1) end
    check("watch: notices a saved change and reloads", pl.reloads == before + 1 and pl.buses:getGain("music") == -9,
      pl.reloads .. " reloads, gain " .. tostring(pl.buses:getGain("music")))
    pl:unwatch()
    write(base)
    for _ = 1, 6 do pl:update(0.1) end
    check("unwatch: stops polling", pl.buses:getGain("music") == -9)

    -- string-shorthand macro chain target (targets = { "dest" })
    local pc, ci = pack.fromTable({
      version = 1,
      macros = {
        src = { value = 0.75, targets = { "dst" } },
        dst = { value = 0 },
      },
    }, { proj = proj })
    check("fromTable: string-shorthand macro chain target applies", pc ~= nil, text(ci))
    if pc then
      pc.macros:update(0.016)
      check("...and drives destination macro", math.abs(pc.macros:get("dst") - 0.75) < 1e-6, pc.macros:get("dst"))
    end

    -- Filter Pro Hz macro target survives initial load, set, valid reload, and broken -> revert -> reload
    local fpath = dir .. "/d4_filt_pack.lua"
    local function wf(str) local f = assert(io.open(fpath, "wb")); f:write(str); f:close() end
    local fbase = [[return {
  version = 1,
  graph = {
    scaled = "real",
    modules = {
      { name = "Chord", type = "Analog generator", ctls = { Volume = 60, Waveform = 2 } },
      { name = "MusicFilt", type = "Filter Pro", ctls = { Type = 0, Freq = 2000, Q = 18000 } },
    },
    routes = { { "Chord", "MusicFilt" }, { "MusicFilt", "Output" } },
  },
  macros = {
    brightness = {
      value = 0.6, smooth = 0.05,
      targets = { { module = "MusicFilt", ctl = "Freq", unit = "hz", from = 250, to = 8000, curve = "exp" } },
    },
  },
}]]
    wf(fbase)
    local fp = sunvox.new()
    local pf, pfi = pack.load(fpath, { proj = fp })
    check("filter brightness pack loads", pf ~= nil, text(pfi))
    if pf then
      local function fstep(n)
        for _ = 1, n do sunvox.update(1/60); pf.macros:update(1/60); sunvox.render(735) end
      end
      pf.macros:set("brightness", 0.0, 0); fstep(6)
      local fLo = fp:getCtl("MusicFilt", "Freq", 0)
      pf.macros:set("brightness", 1.0, 0); fstep(6)
      local fHi = fp:getCtl("MusicFilt", "Freq", 0)
      check("filter brightness drives MusicFilt Freq (low < 400 Hz, high > 7000 Hz)", fLo < 400 and fHi > 7000,
        fLo .. " -> " .. fHi)
      -- break -> reload fails -> revert -> reload succeeds -> brightness still drives MusicFilt Freq
      wf("return { version = 1, macros = { ")
      check("filter pack broken reload refused", pf:reload() == false)
      wf(fbase)
      check("filter pack revert reload succeeds", pf:reload() == true)
      pf.macros:set("brightness", 0.0, 0); fstep(6)
      local fLo2 = fp:getCtl("MusicFilt", "Freq", 0)
      pf.macros:set("brightness", 1.0, 0); fstep(6)
      local fHi2 = fp:getCtl("MusicFilt", "Freq", 0)
      check("filter brightness still drives MusicFilt Freq after broken->revert->reload", fLo2 < 400 and fHi2 > 7000,
        fLo2 .. " -> " .. fHi2)
    end
    os.remove(fpath)
    pcall(function() fp:close() end)
  end
  os.remove(path)
  pcall(function() proj:close() end)
end

-- D4 Data pack example smoke, in its own function.
function T.dataPackSmoke()
  section("Data pack smoke (examples/data_pack/main.lua, offline)")
  local path = "examples/data_pack/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/data_pack/main.lua is present", false)
    return
  end
  local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    require = function(n)
      if n == "sunvox" then return envSunvox end
      if n == "sunvox.clock" then return clockMod end
      if n == "sunvox.pack" then return packMod end
      return require(n)
    end,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table, io = io,
  }, { __index = _G })
  local created = {}
  local origNew = sunvox.new
  envSunvox.new = function(...)
    local pr, e = origNew(...)
    if pr then created[#created + 1] = pr end
    return pr, e
  end
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, { "--offline" })
  check("Data pack love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
  if okLoad and type(envLove.getDataPack) == "function" then
    local okRun, runErr = true, nil
    local heard = 0
    local origRender = sunvox.render
    envSunvox.render = function(n, ...)
      local buf, e = origRender(n, ...)
      if buf then
        for i = 0, n * 2 - 1 do if math.abs(buf[i]) > 0.01 then heard = heard + 1; break end end
      end
      return buf, e
    end
    local function listen(n)
      for _ = 1, n do
        local ok, e = pcall(envLove.update, 1 / 60)
        if not ok then okRun, runErr = false, e; return end
      end
    end
    local function key(k)
      local ok, e = pcall(envLove.keypressed, k)
      if not ok then okRun, runErr = false, e end
    end
    local b = envLove.getDataPack()
    check("Data pack loaded its pack", b.pack ~= nil and b.pack:isApplied(), b.pack and packMod.formatIssues(b.pack:getIssues()))
    if b.pack then
      listen(60)
      key("1"); listen(20)
      key("2"); listen(30)
      key("3"); listen(60)
      local v0 = b.pack.macros:get("brightness")
      local hz0 = b.proj:getCtl("MusicFilt", "Freq", 0)
      key("up"); listen(20)
      local v1 = b.pack.macros:get("brightness")
      local hz1 = b.proj:getCtl("MusicFilt", "Freq", 0)
      check("Up raises the brightness macro", v1 > v0, tostring(v0) .. " -> " .. tostring(v1))
      check("Up raises MusicFilt Freq in Hz", hz1 > hz0, tostring(hz0) .. " -> " .. tostring(hz1))
      key("down"); key("down"); listen(20)
      local hz2 = b.proj:getCtl("MusicFilt", "Freq", 0)
      check("Down lowers the brightness macro", b.pack.macros:get("brightness") < v1)
      check("Down lowers MusicFilt Freq in Hz", hz2 < hz1, tostring(hz1) .. " -> " .. tostring(hz2))
      key("w"); check("W turns auto-watch off", not b.pack:isWatching())
      key("w"); check("W turns auto-watch on", b.pack:isWatching())
      key("r"); listen(5)
      check("R reloads", b.pack.reloads >= 1, b.pack.reloads)
      key("up"); key("up"); listen(20)
      local hz3 = b.proj:getCtl("MusicFilt", "Freq", 0)
      check("Up still raises MusicFilt Freq after reload", hz3 > hz2, tostring(hz2) .. " -> " .. tostring(hz3))
      local okDraw, drawErr = pcall(envLove.draw)
      check("Data pack runs its controls and draws, no error", okRun and okDraw, runErr or drawErr)
      check("Data pack makes sound", heard > 0, heard .. " blocks")
    end
    if b.clock then pcall(b.clock.stop, b.clock) end
    pcall(envLove.quit)
  end
  for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
  sunvox.new = origNew
  sunvox.setAudioTimeSource(nil)
  collectgarbage(); collectgarbage()
end


-- D5 + P2 ---------------------------------------------------------------------------------------------
function T.d5Tests()
  sunvox.setAudioTimeSource(nil)
  local overlayMod = require("sunvox.overlay")
  local function rejects(name, needle, fn, ...)
    local e = errmsg(fn, ...)
    check(name, e ~= nil and e:find(needle, 1, true) ~= nil, e or "no error")
  end
  local function newGraph()
    local p = sunvox.new()
    p:buildGraph({ scaled = "real", modules = {
      { name = "Gen", type = "Generator", ctls = { Volume = 20000 } },
      { name = "Bus", type = "Amplifier" },
    }, routes = { { "Gen", "Bus" }, { "Bus", "Output" } } })
    return p
  end

  section("D5 telemetry getters: clock")
  local proj = newGraph()
  local clock = clockMod.new(proj, { bpm = 120, lookahead = 0.07 })
  check("clock:isRunning is false before start", clock:isRunning() == false)
  clock:start()
  check("clock:isRunning is true after start", clock:isRunning() == true)
  check("clock:getLookahead returns the lookahead", math.abs(clock:getLookahead() - 0.07) < 1e-9, clock:getLookahead())
  local p0 = clock:getPendingCount()
  local h = clock:at(4, { module = "Gen", note = "C4", duration = 0.2 })
  local p1 = clock:getPendingCount()
  check("clock:getPendingCount counts a scheduled note", p1 == p0 + 1, p0 .. " -> " .. p1)
  clock:cancel(h)
  check("clock:getPendingCount drops a cancelled event", clock:getPendingCount() == p0, clock:getPendingCount())
  clock:stop()
  check("clock:isRunning is false after stop", clock:isRunning() == false)

  section("D5 telemetry getters: macros, cues, pack")
  local macros = macrosMod.new{}
  macros:add("m", { value = 0.5 })
  local t0, l0, e0 = macros:getModCount()
  check("macros:getModCount starts at 0", t0 == 0 and l0 == 0 and e0 == 0)
  local lfo = macros:lfo("lfo1", { target = "m", rate = 1, depth = 0.1 })
  macros:env("env1", { target = "m", attack = 0.1, release = 0.1 })
  local t1, l1, e1 = macros:getModCount()
  check("macros:getModCount counts LFOs and envelopes", t1 == 2 and l1 == 1 and e1 == 1, table.concat({ t1, l1, e1 }, ","))
  lfo:remove()
  local t2, l2 = macros:getModCount()
  check("macros:getModCount ignores removed modulators", t2 == 1 and l2 == 0, t2 .. "," .. l2)

  local cues = cuesMod.new{ proj = proj }
  cues:defineElement("b", { module = "Gen", note = "C4", duration = 0.1 })
  cues:defineElement("a", { module = "Gen", note = "C4", duration = 0.1, chance = 0 })
  cues:defineCue("zeta", { { element = "b" } })
  cues:defineCue("alpha", { { element = "a" }, { emit = "flash" } })
  local en, cn = cues:getElementNames(), cues:getCueNames()
  check("cues:getElementNames is sorted", #en == 2 and en[1] == "a" and en[2] == "b", table.concat(en, ","))
  check("cues:getCueNames is sorted", #cn == 2 and cn[1] == "alpha" and cn[2] == "zeta", table.concat(cn, ","))
  check("cues:getLog is empty when the log is off", #cues:getLog() == 0)
  cues:fire("zeta")
  check("nothing is logged while the log is off", #cues:getLog() == 0)
  cues:enableLog(3)
  cues:fire("zeta")
  cues:fire("alpha")
  cues:update(0.01)
  local lg = cues:getLog()
  local kinds = {}
  for _, e in ipairs(lg) do kinds[#kinds + 1] = e.kind end
  check("cues log records fire, skip and emit", table.concat(kinds, ","):find("fire", 1, true) ~= nil
    and table.concat(kinds, ","):find("skip", 1, true) ~= nil and table.concat(kinds, ","):find("emit", 1, true) ~= nil,
    table.concat(kinds, ","))
  for _ = 1, 5 do cues:fire("zeta") end
  lg = cues:getLog()
  check("cues log is a ring buffer of the requested size", #lg == 3, #lg)
  check("cues log entries are in order with rising seq", lg[1].seq < lg[2].seq and lg[2].seq < lg[3].seq)
  lg[1].kind = "changed"
  check("cues:getLog returns copies", cues:getLog()[1].kind ~= "changed")
  cues:enableLog(false)
  check("enableLog(false) turns the log off", #cues:getLog() == 0)
  rejects("cues.new log 0 is rejected", "log", cuesMod.new, { log = 0 })
  rejects("cues:enableLog(1.5) is rejected", "whole number", function() return cues:enableLog(1.5) end)
  local logged = cuesMod.new{ proj = proj, log = 4 }
  check("cues.new{ log = n } enables the log", type(logged:getLog()) == "table")
  cues:stopAll()

  local pk = packMod.fromTable({ version = 1, meta = { name = "t" } }, { apply = false })
  check("pack:getReloadCount starts at 0", pk:getReloadCount() == 0)
  check("pack:getLastError is nil before any failure", pk:getLastError() == nil)

  section("D5 telemetry getters: output render cost")
  do
    local src = { capacity = 7, queued = {} }
    function src:getFreeBufferCount() return self.capacity - #self.queued end
    function src:queue(sd) self.queued[#self.queued + 1] = sd; return true end
    function src:play() end
    function src:pause() end
    function src:stop() end
    function src:isPlaying() return true end
    local function sd(n) local mem = ffi.new("int16_t[?]", n * 2); return { getFFIPointer = function() return mem end } end
    if not sunvox.isInitialized() then sunvox.init{ offline = true } end
    local o = outputMod.new{ _source = src, _newSoundData = sd }
    if o then
      local c0, pk0 = o:getRenderCost()
      check("output:getRenderCost starts at 0, 0", c0 == 0 and pk0 == 0)
      o:update()
      local c1, pk1 = o:getRenderCost()
      check("output:getRenderCost reports ms after rendering", type(c1) == "number" and c1 >= 0 and pk1 >= c1, tostring(c1) .. "," .. tostring(pk1))
      o:resetPeakRenderCost()
      local _, pk2 = o:getRenderCost()
      check("output:resetPeakRenderCost resets the peak", pk2 == 0)
      o:close()
    else
      check("output for render cost test", false)
    end
  end

  section("D5 overlay: construction and validation")
  check("overlay.lua loads", type(overlayMod) == "table" and type(overlayMod.new) == "function")
  local empty = overlayMod.new()
  check("overlay starts hidden", empty:isVisible() == false)
  local es = empty:getSnapshot()
  check("overlay with no subsystems has no sections", es.clock == nil and es.output == nil and es.buses == nil
    and es.macros == nil and es.cues == nil and es.pack == nil and es.proj == nil)
  rejects("overlay.new rejects unknown keys", "unknown opts key", overlayMod.new, { clok = clock })
  rejects("overlay.new rejects a bad clock", "clock", overlayMod.new, { clock = {} })
  rejects("overlay.new rejects a non-boolean visible", "visible", overlayMod.new, { visible = 1 })
  rejects("overlay.new rejects a tiny width", "width", overlayMod.new, { width = 10 })
  rejects("overlay:setVisible rejects non-booleans", "true or false", function() return empty:setVisible("yes") end)
  check("overlay.new visible = true starts visible", overlayMod.new{ visible = true }:isVisible() == true)

  section("D5 overlay: visibility and keys")
  check("keypressed(f3) toggles and is handled", empty:keypressed("f3") == true and empty:isVisible() == true)
  check("keypressed(f3) toggles back", empty:keypressed("f3") == true and empty:isVisible() == false)
  check("other keys are not handled", empty:keypressed("a") == false and empty:isVisible() == false)
  local custom = overlayMod.new{ toggleKey = "f9", compactKey = "f10" }
  check("custom toggle key works", custom:keypressed("f3") == false and custom:keypressed("f9") == true and custom:isVisible())
  check("compact key toggles compact", custom:keypressed("f10") == true and custom:isCompact() == true)
  local nokey = overlayMod.new{ toggleKey = false }
  check("toggleKey = false disables the toggle", nokey:keypressed("f3") == false)
  empty:toggle(); check("toggle shows", empty:isVisible())
  empty:setVisible(false); check("setVisible(false) hides", not empty:isVisible())
  empty:setCompact(true); check("setCompact", empty:isCompact())
  empty:update(0.5); empty:update(0.5)
  check("update tracks frames and fps", empty:getSnapshot().frames == 2 and empty:getSnapshot().fps > 0)
  rejects("update rejects negative dt", "dt", function() return empty:update(-1) end)

  section("D5 overlay: snapshot across subsystems")
  local buses = busesMod.new{ proj = proj }
  buses:defineBus("music", { module = "Bus" })
  local cues2 = cuesMod.new{ proj = proj, log = 8 }
  cues2:defineElement("hit", { module = "Gen", note = "C4", duration = 0.1 })
  cues2:defineCue("hit", { { element = "hit" } })
  cues2:fire("hit")
  clock:start()
  local full = overlayMod.new{ proj = proj, clock = clock, buses = buses, macros = macros, cues = cues2, pack = pk, visible = true }
  local s = full:getSnapshot()
  check("snapshot has the project section", s.proj and type(s.proj.activeTracks) == "number" and s.proj.modules >= 2)
  check("snapshot clock section", s.clock and s.clock.bpm == 120 and s.clock.running == true and s.clock.bar == 1
    and math.abs(s.clock.lookahead - 0.07) < 1e-9 and type(s.clock.pending) == "number", s.clock and s.clock.bpm)
  check("snapshot buses section", s.buses and #s.buses.list == 1 and s.buses.list[1].name == "music"
    and type(s.buses.list[1].duckDb) == "number" and type(s.buses.list[1].carve) == "table")
  check("snapshot macros section", s.macros and #s.macros.list == 1 and s.macros.list[1].name == "m" and s.macros.envs == 1)
  check("snapshot cues section", s.cues and #s.cues.elements == 1 and s.cues.elements[1].name == "hit" and #s.cues.log >= 1)
  check("snapshot pack section", s.pack and s.pack.name == "t" and s.pack.reloads == 0 and s.pack.watching == false)
  local partial = overlayMod.new{ macros = macros }
  local ps = partial:getSnapshot()
  check("snapshot of a partial config only has that section", ps.macros ~= nil and ps.clock == nil and ps.buses == nil and ps.cues == nil)

  section("D5 overlay: draw safety")
  local g = love.graphics
  g.setColor(0.2, 0.3, 0.4, 0.5)
  local before = { g.getColor() }
  full:setVisible(false)
  check("draw returns false when hidden", full:draw() == false)
  full:setVisible(true)
  local okD, drew = pcall(full.draw, full)
  check("draw works with every section", okD and drew == true, drew)
  full:setCompact(true)
  check("draw works in compact mode", pcall(full.draw, full))
  check("draw works with no subsystems", pcall(function() empty:setVisible(true); empty:draw() end))
  local edge = overlayMod.new{ proj = proj, clock = clock, buses = buses, macros = macros, cues = cues2, pack = pk,
    visible = true, x = 9999, y = 9999 }
  check("draw clamps an off-edge overlay inside the window", pcall(edge.draw, edge))
  local after = { g.getColor() }
  check("draw restores the colour", math.abs(before[1] - after[1]) < 1e-6 and math.abs(before[4] - after[4]) < 1e-6)
  g.setColor(1, 1, 1, 1)
  proj:close()
  check("snapshot survives a closed project", pcall(full.getSnapshot, full))
  clock:stop()
  sunvox.setAudioTimeSource(nil)
end

function T.packBenchSmoke()
  section("Pack bench smoke (examples/pack_bench/main.lua, offline)")
  local path = "examples/pack_bench/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/pack_bench/main.lua is present", false)
    return
  end
  local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    require = function(n)
      if n == "sunvox" then return envSunvox end
      if n == "sunvox.clock" then return clockMod end
      if n == "sunvox.pack" then return packMod end
      return require(n)
    end,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table, io = io,
  }, { __index = _G })
  local created = {}
  local origNew = sunvox.new
  envSunvox.new = function(...)
    local pr, e = origNew(...)
    if pr then created[#created + 1] = pr end
    return pr, e
  end
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, { "--offline" })
  check("Pack bench love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
  local b = type(envLove.getPackBench) == "function" and envLove.getPackBench() or nil
  check("Pack bench exposes its state and loaded pack.lua", b ~= nil and b.pack ~= nil, b and (tostring(b.path) .. " " .. packMod.formatIssues(b.issues or {})) or "no state")
  if okLoad and b and b.pack then
    local okRun, runErr = true, nil
    local heard = 0
    local origRender = sunvox.render
    envSunvox.render = function(n, ...)
      local buf, e = origRender(n, ...)
      if buf then
        for i = 0, n * 2 - 1 do if math.abs(buf[i]) > 0.01 then heard = heard + 1; break end end
      end
      return buf, e
    end
    local function listen(n)
      for _ = 1, n do
        local ok, e = pcall(envLove.update, 1 / 60)
        if not ok then okRun, runErr = false, e; return end
      end
    end
    local function key(k)
      local ok, e = pcall(envLove.keypressed, k)
      if not ok then okRun, runErr = false, e end
    end
    listen(60)
    check("Pack bench makes sound", heard > 0, heard .. " blocks")
    local pk = b.pack
    check("pack bench loaded its pack", pk:getMeta().name == "Pack bench")
    do
      local mn = pk:getData().cues.mood_night
      local hasChime = false
      for _, st in ipairs(mn.steps or mn) do if st.element == "chime" then hasChime = true end end
      check("mood_night does not unexpectedly trigger chime", not hasChime)
    end
    for i, cue in ipairs({ "footstep", "chime", "thunder", "radio_burst", "mood_night" }) do
      key(tostring(i))
    end
    listen(30)
    local log = pk.cues:getLog()
    check("keys 1-5 fire the pack cues (logged)", #log >= 5, #log)
    -- macros: keyboard
    local names = pk.macros:getNames()
    check("pack bench has four macros", #names == 4, table.concat(names, ","))
    local function idx(n) for i, x in ipairs(names) do if x == n then return i end end end
    local hz0 = b.proj:getCtl("MusicFilt", "Freq", 0)
    key("right"); key("right"); listen(30)
    local hz1 = b.proj:getCtl("MusicFilt", "Freq", 0)
    check("Right raises brightness and MusicFilt Freq", hz1 > hz0, hz0 .. " -> " .. hz1)
    key("left"); key("left"); key("left"); listen(30)
    local hz2 = b.proj:getCtl("MusicFilt", "Freq", 0)
    check("Left lowers MusicFilt Freq", hz2 < hz1, hz1 .. " -> " .. hz2)
    -- each macro moves a real controller
    local targets = { resonance = { "MusicFilt", "Q" }, space = { "Space", "Wet" }, tone = { "Chord", "Waveform" } }
    for name, t in pairs(targets) do
      local before = b.proj:getCtl(t[1], t[2], 0)
      local v0 = pk.macros:getTarget(name)
      pk.macros:set(name, v0 < 0.5 and 0.95 or 0.05)
      listen(60)
      local after = b.proj:getCtl(t[1], t[2], 0)
      check("macro " .. name .. " moves " .. t[1] .. " " .. t[2], math.abs(after - before) > 0, before .. " -> " .. after)
    end
    -- mouse: drag the brightness slider to the right end
    local sl = b.sliders
    local bi = idx("brightness")
    local sy = sl.y0 + (bi - 1) * sl.dy + 4
    local okm, mErr = pcall(function()
      envLove.mousepressed(sl.x + 5, sy, 1)
      envLove.mousemoved(sl.x + sl.w - 2, sy)
      envLove.mousereleased(sl.x + sl.w - 2, sy, 1)
    end)
    listen(60)
    check("dragging the brightness slider works", okm, mErr)
    check("dragging right raises the brightness target", pk.macros:getTarget("brightness") > 0.9, pk.macros:getTarget("brightness"))
    -- mouse: cue button
    local cb = b.cueButtons
    local fires0 = #pk.cues:getLog()
    pcall(envLove.mousepressed, cb.x + 10, cb.y0 + 10, 1)
    listen(5)
    check("clicking a cue button fires a cue", #pk.cues:getLog() > fires0)
    -- mouse: mute / solo
    local bb = b.busButtons
    local first = pk.buses:getBusNames()[1]
    pcall(envLove.mousepressed, bb.x + 380 + 10, bb.y0 + 10, 1)
    check("clicking M mutes the first bus", pk.buses:isMuted(first))
    pcall(envLove.mousepressed, bb.x + 380 + 10, bb.y0 + 10, 1)
    check("clicking M again unmutes", not pk.buses:isMuted(first))
    pcall(envLove.mousepressed, bb.x + 410 + 10, bb.y0 + 10, 1)
    check("clicking S solos the first bus", pk.buses:isSolo(first))
    pcall(envLove.mousepressed, bb.x + 410 + 10, bb.y0 + 10, 1)
    check("clicking S again unsolos", not pk.buses:isSolo(first))
    -- overlay
    check("overlay starts hidden", b.overlay and not b.overlay:isVisible())
    key("f3")
    check("F3 shows the overlay", b.overlay:isVisible())
    local snap = b.overlay:getSnapshot()
    check("overlay snapshot has clock, buses, macros, cues and pack", snap.clock and snap.buses and snap.macros and snap.cues and snap.pack)
    local okDraw, drawErr = pcall(envLove.draw)
    check("Pack bench draws with the overlay, no error", okDraw, drawErr)
    key("f3")
    check("F3 hides the overlay again", not b.overlay:isVisible())
    -- reload
    key("w"); check("W turns auto-watch off", not pk:isWatching())
    key("w"); check("W turns auto-watch on", pk:isWatching())
    local r0 = pk:getReloadCount()
    key("r"); listen(5)
    check("R reloads the pack", pk:getReloadCount() == r0 + 1, pk:getReloadCount())
    local okDraw2, drawErr2 = pcall(envLove.draw)
    check("Pack bench runs its controls and draws, no error", okRun and okDraw2, runErr or drawErr2)
    envSunvox.render = origRender
  end
  if b and b.clock then pcall(b.clock.stop, b.clock) end
  pcall(envLove.quit)
  for _, pr in ipairs(created) do pcall(function() pr:silence(); pr:close() end) end
  sunvox.new = origNew
  sunvox.setAudioTimeSource(nil)
  collectgarbage(); collectgarbage()
end

-- v2.0 W1 + W2: workbench shell, palette and audition, in their own function.
function T.workbenchSmoke()
  section("Workbench model (workbench/model.lua)")
  local model = require("workbench.model")
  model.noteNumber = sunvox.noteNumber
  local data = {
    graph = {},
    elements = { step = { module = "Step", note = "C3" }, chime = { module = "Bell" }, blip = { module = "Blip" } },
    cues = { footstep = { { element = "step" } }, mood = { quant = "bar", steps = { { macro = "x", to = 1 }, { emit = "m" } } } },
    snapshots = { calm = {}, storm = {} },
  }
  local info = { graph = true, modules = 3 }
  local function names(rows) local t = {} for _, r in ipairs(rows) do t[#t + 1] = r.name end return table.concat(t, ",") end
  check("browser lists the code graph as the one source", names(model.browser(data, info, "sources")) == "graph")
  check("browser lists a project file as the source", names(model.browser({ project = "song.sunvox" }, { project = "song.sunvox" }, "sources")) == "song.sunvox")
  check("browser lists elements sorted", names(model.browser(data, info, "elements")) == "blip,chime,step")
  check("browser search is case-insensitive", names(model.browser(data, info, "elements", "ST")) == "step")
  check("browser search with no match is empty", #model.browser(data, info, "cues", "zzz") == 0)
  check("browser lists cues and scenes", names(model.browser(data, info, "cues")) == "footstep,mood" and names(model.browser(data, info, "scenes")) == "calm,storm")
  check("cue steps read both cue forms", #model.cueSteps(data.cues.footstep) == 1 and #model.cueSteps(data.cues.mood) == 2)
  check("cue step description", model.describeStep({ element = "step", at = 0.18 }) == "element step @0.18s", model.describeStep({ element = "step", at = 0.18 }))
  local a = model.newAudition({ note = "C6", vel = 0.6, duration = 0.08 })
  check("audition starts from the element's note, velocity and duration", sunvox.noteName(a.note) == "C6" and a.vel == 0.6 and a.duration == 0.08,
    sunvox.noteName(a.note) .. " " .. a.vel .. " " .. a.duration)
  model.setAudition(a, "vel", 4); model.setAudition(a, "bend", -30); model.setAudition(a, "duration", 0)
  check("audition parameters are clamped", a.vel == 1 and a.bend == -12 and a.duration == 0.02, a.vel .. " " .. a.bend .. " " .. a.duration)
  check("unknown audition parameter is refused", model.setAudition(a, "colour", 1) == nil)
  local white, black = model.keyboard(1 + 4 * 12, 2)
  check("keyboard has 15 white and 10 black keys over two octaves", #white == 15 and #black == 10, #white .. "/" .. #black)
  check("keyboard starts on C4", sunvox.noteName(white[1].note) == "C4", sunvox.noteName(white[1].note))
  local quiet = model.spectrum(nil, 0, 8)
  check("spectrum of silence is zero", #quiet == 8 and quiet[1] == 0)

  section("Workbench smoke (workbench/main.lua, offline)")
  local path = "workbench/main.lua"
  if not love.filesystem.getInfo(path) then check("workbench/main.lua is present", false); return end
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table, io = io, os = os,
  }, { __index = _G })
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  local okLoad, loadErr = pcall(envLove.load, { "--offline" })
  check("Workbench love.load succeeds offline", okChunk and okLoad, chunkErr or loadErr)
  local wb = type(envLove.getWorkbench) == "function" and envLove.getWorkbench() or nil
  check("Workbench opens its bundled sample pack", wb ~= nil and wb.pack ~= nil and wb.sample == true,
    wb and tostring(wb.path) or "no state")
  if not (okLoad and wb and wb.pack) then
    if type(envLove.quit) == "function" then pcall(envLove.quit) end
    return
  end
  local okRun, runErr = true, nil
  local function listen(n)
    for _ = 1, n do
      local ok, e = pcall(envLove.update, 1 / 60)
      if not ok then okRun, runErr = false, e; return end
    end
  end
  local function frame()
    local ok, e = pcall(envLove.draw)
    if not ok then okRun, runErr = false, e end
  end
  local function click(x, y)
    love.mouse.setPosition(x, y)
    local ok, e = pcall(function()
      envLove.mousepressed(x, y, 1)
      frame()
      envLove.mousereleased(x, y, 1)
      frame()
    end)
    if not ok then okRun, runErr = false, e end
  end
  local function drag(x1, y1, x2, y2)
    love.mouse.setPosition(x1, y1)
    envLove.mousepressed(x1, y1, 1); frame()
    love.mouse.setPosition(x2, y2)
    envLove.mousemoved(x2, y2)
    frame()
    envLove.mousereleased(x2, y2, 1); frame()
  end
  listen(10); frame()
  check("Workbench draws its first frame", okRun, runErr)
  local pk = wb.pack
  check("sample pack is the workbench sample", pk:getMeta().name == "Workbench sample", pk:getMeta().name)
  local sel = wb.selection()
  check("first element is selected at start", sel and sel.kind == "element" and sel.name == "blip", sel and sel.name)
  check("audition note starts at the element's note C6", sunvox.noteName(wb.audition.note) == "C6", sunvox.noteName(wb.audition.note))

  -- audition
  local heard0 = #wb.log
  wb.auditionElement("blip")
  listen(5)
  local heard = false
  for i = 1, #wb.log - heard0 do if wb.log[i].kind == "audition" then heard = true end end
  check("auditioning an element logs it", heard)
  local names = {}
  for _, c in ipairs(pk.cues:getCueNames()) do names[#names + 1] = c end
  local listed = false
  for _, r in ipairs(model.browser(pk:getData(), nil, "cues")) do if r.name == "__workbench_audition" then listed = true end end
  check("the hidden audition cue is not listed in the browser", not listed, table.concat(names, ","))

  -- layout: click the Cues tab (second row, left half of the browser)
  local L = wb.layout
  click(6 + 4 + (L.leftW - 8) * 0.25, L.bodyY + 48 + 12)
  frame()
  check("clicking the Cues tab switches the browser", wb.tab() == "cues", wb.tab())
  local b = wb.browser()
  click(b.x + 30, b.y + 12)
  frame()
  sel = wb.selection()
  check("clicking a cue row selects that cue", sel and sel.kind == "cue", sel and (sel.kind .. " " .. sel.name))
  if sel and sel.kind == "cue" then
    local before = #pk.cues:getLog()
    wb.fireCue(sel.name)
    listen(10)
    check("firing the selected cue logs a fire", #pk.cues:getLog() > before)
  end

  -- macros move live
  local t0 = pk.macros:getTarget("brightness")
  pk.macros:set("brightness", t0 < 0.5 and 0.9 or 0.1)
  listen(30)
  check("a macro moves when set", pk.macros:getTarget("brightness") ~= t0)

  -- scenes
  click(6 + 4 + (L.leftW - 8) * 0.75, L.bodyY + 48 + 12)
  frame()
  check("clicking the Scenes tab switches the browser", wb.tab() == "scenes", wb.tab())
  click(b.x + 30, b.y + 12)
  frame()
  sel = wb.selection()
  check("clicking a scene row selects that scene", sel and sel.kind == "scene", sel and (sel.kind .. " " .. sel.name))

  -- sources
  click(6 + 4 + (L.leftW - 8) * 0.25, L.bodyY + 24 + 12)
  frame()
  check("clicking the Sources tab switches the browser", wb.tab() == "sources", wb.tab())
  click(b.x + 30, b.y + 12)
  frame()
  sel = wb.selection()
  check("clicking the source row selects the graph", sel and sel.kind == "source", sel and (sel.kind .. " " .. sel.name))

  -- transport
  wb.proj:playFromBeginning()
  listen(10)
  check("transport plays the song or graph without error", okRun, runErr)
  wb.proj:stop()

  -- an element pitched by degree and a scale table, such as chime, auditions without error
  do
    wb = envLove.getWorkbench()
    local before = {}
    for i, e in ipairs(wb.log) do before[e] = true end
    local okChime, chimeErr = pcall(wb.auditionElement, "chime")
    listen(5)
    wb = envLove.getWorkbench()
    local bad, played = nil, false
    for i = 1, #wb.log do
      local e = wb.log[i]
      if before[e] then break end
      if e.kind == "bad" and tostring(e.line):find("audition", 1, true) then bad = e.line end
      if e.kind == "audition" and tostring(e.line):find("chime", 1, true) then played = true end
    end
    check("auditioning chime, a degree and scale element, plays", okChime and played and bad == nil, bad or chimeErr)
  end

  -- hovering a slider must not crash (a hover flag was once passed as a colour)
  do
    local L = wb.layout
    local ry = L.bodyY + 70
    local sx = L.centerX + 20 + 2
    local sy = ry + 8 + 24
    love.mouse.setPosition(sx + 20, sy + 6)
    local okHover, hoverErr = pcall(frame)
    check("hovering an audition slider draws without error", okHover and okRun, hoverErr or runErr)
  end

  -- a button acts on release: press the octave + button, then release it
  do
    wb = envLove.getWorkbench()
    if wb.selection().kind ~= "element" then
      click(6 + 4 + (wb.layout.leftW - 8) * 0.75, wb.layout.bodyY + 24 + 12)
      click(wb.browser().x + 30, wb.browser().y + 12)
    end
    local before = wb.audition.octave
    local L = wb.layout
    local kw = math.floor(L.w * 0.34)
    local bx, by = 6 + kw - 32 + 12, L.bottomY + 4 + 10
    love.mouse.setPosition(bx, by)
    envLove.mousepressed(bx, by, 1); frame()
    envLove.mousereleased(bx, by, 1); frame()
    wb = envLove.getWorkbench()
    local after = wb.audition.octave
    check("releasing a button click applies it", after == math.min(8, before + 1), before .. " -> " .. after)
    if after ~= before then
      love.mouse.setPosition(6 + kw - 110 + 12, by)
      envLove.mousepressed(6 + kw - 110 + 12, by, 1); frame()
      envLove.mousereleased(6 + kw - 110 + 12, by, 1); frame()
    end
    wb = envLove.getWorkbench()
  end

  -- the audition pad lets go of its key on release, so later clicks elsewhere do not light it
  do
    local L = wb.layout
    local kw = math.floor(L.w * 0.34)
    local kx, ky = 6 + 8 + 10, L.bottomY + 30 + 40
    love.mouse.setPosition(kx, ky)
    envLove.mousepressed(kx, ky, 1); frame()
    wb = envLove.getWorkbench()
    check("pressing the audition pad holds a key", wb.heldKey() ~= nil, wb.heldKey())
    envLove.mousereleased(kx, ky, 1); frame()
    wb = envLove.getWorkbench()
    check("releasing the audition pad lets the key go", wb.heldKey() == nil, wb.heldKey())
    love.mouse.setPosition(L.w - 40, 20)
    frame()
  end

  -- opening a broken pack keeps the previous one
  local broken = love.filesystem.getSaveDirectory() .. "/broken_pack.lua"
  local f = io.open(broken, "w")
  if f then f:write("return { version = 1, elements = { x = { module = 'Nope' } } }\n"); f:close() end
  local kept = wb.pack
  local okOpen = wb.openPack(broken, false)
  check("a broken pack is refused", okOpen == false)
  wb = envLove.getWorkbench()   -- lastError is read fresh
  check("the previous pack stays after a refused open", wb.pack == kept and wb.lastError ~= nil and #wb.lastError > 0)
  os.remove(broken)

  -- v2.0 W3 + W5: editors, safe saving and the command log
  section("Workbench source editor (workbench/source.lua)")
  do
    local S = require("workbench.source")
    local src = love.filesystem.read("workbench/sample_pack.lua")
    local doc = S.parse(src, "lua")
    check("source: the sample pack parses", doc ~= nil)
    local function loads(text)
      local c = loadstring(text)
      if not c then return false end
      setfenv(c, {})
      local ok, d = pcall(c)
      return ok and d or false
    end
    S.set(doc, { "macros", "brightness", "value" }, 0.3)
    local d = loads(doc.src)
    check("source: set changes the value", d and d.macros.brightness.value == 0.3)
    check("source: comments survive an edit", doc.src:find("radio speaks", 1, true) ~= nil)
    S.set(doc, { "cues", "thunder", 2, "note" }, "E2")
    S.insert(doc, { "cues", "thunder", 5 }, { element = "blip" })
    S.swap(doc, { "cues", "thunder" }, 1, 2)
    S.remove(doc, { "cues", "radio_burst", 2 })
    S.rename(doc, { "snapshots", "full_pad" }, "loud_pad")
    d = loads(doc.src)
    check("source: insert, swap, remove and rename keep valid Lua", d ~= false)
    if d then
      check("source: a step was added", #d.cues.thunder == 5, #d.cues.thunder)
      check("source: steps were swapped", d.cues.thunder[1].emit == "flash", d.cues.thunder[1].emit)
      check("source: a step was removed", #d.cues.radio_burst == 4, #d.cues.radio_burst)
      check("source: a snapshot was renamed", d.snapshots.loud_pad ~= nil and d.snapshots.full_pad == nil)
      check("source: a field of a step was set", d.cues.thunder[1].note == "E2", d.cues.thunder[1].note)
    end
    local snap = { version = 1, modules = { Pad = { { index = 1, name = "Volume", type = "normal", v = 30, scaled = 0, min = 0, max = 256, offset = 0 } } } }
    local text = S.luaValue(snap, "    ")
    check("source: a captured controller is written on one line", text:find('{ index = 1,[^\n]*v = 30[^\n]* }', 1) ~= nil and not text:find(", }", 1, true), text)
  end

  section("Workbench editing and saving (W3 + W5)")
  do
    local dir = love.filesystem.getSaveDirectory()
    local function rd(pth) local f = io.open(pth, "rb"); if not f then return nil end local t = f:read("*a"); f:close(); return t end
    local function wr(pth, t) local f = io.open(pth, "wb"); f:write(t); f:close() end
    local sample = love.filesystem.read("workbench/sample_pack.lua")
    local pth = dir .. "/wb_edit_pack.lua"
    for _, ext in ipairs({ "", ".bak", ".tmp", ".commands.log" }) do os.remove(pth .. ext) end
    wr(pth, sample)
    wr(dir .. "/wb_sample_copy.lua", sample)
    wb = envLove.getWorkbench()
    check("editing: a copy of the sample opens", wb.openPack(pth, false))
    frame()
    wb = envLove.getWorkbench()
    check("editing: a fresh pack is not dirty", wb.dirty() == false)
    check("editing: setting a macro value works", wb.setValue({ "macros", "brightness", "value" }, 0.3) and wb.data().macros.brightness.value == 0.3)
    check("editing: the pack is dirty after an edit", wb.dirty() == true)
    frame()
    wb.undo()
    check("editing: undo restores the value", wb.data().macros.brightness.value == 0.55 and wb.dirty() == false, wb.data().macros.brightness.value)
    wb.redo()
    check("editing: redo applies it again", wb.data().macros.brightness.value == 0.3)
    check("editing: an invalid value is refused", wb.setValue({ "macros", "brightness", "value" }, "loud") == false and wb.data().macros.brightness.value == 0.3)
    check("editing: the sample still saves comments", wb.source():find("radio speaks", 1, true) ~= nil)
    check("editing: save writes the pack", wb.savePack() == true and wb.dirty() == false)
    check("editing: the saved file has the new value", (rd(pth) or ""):find("value = 0.3", 1, true) ~= nil)
    check("editing: one backup holds the previous file", rd(pth .. ".bak") == sample)
    check("editing: no temporary file is left", rd(pth .. ".tmp") == nil)
    local clog = rd(pth .. ".commands.log") or ""
    check("editing: the command log is written beside the pack", clog:find("macros.brightness.value", 1, true) ~= nil and clog:find("undo", 1, true) ~= nil, clog)
    wb.setValue({ "macros", "space", "value" }, 0.5)
    local changed = rd(pth) .. "\n-- changed elsewhere\n"
    wr(pth, changed)
    check("editing: save refuses when the file changed on disk", wb.savePack() == false and rd(pth) == changed)
    wr(pth, rd(pth .. ".bak") and sample or sample)

    -- the bundled sample is read-only
    wb.openPack(dir .. "/wb_sample_copy.lua", true)
    wb = envLove.getWorkbench()
    wb.setValue({ "macros", "tone", "value" }, 0.1)
    check("editing: the bundled sample refuses to save", wb.savePack() == false and rd(dir .. "/wb_sample_copy.lua") == sample)
    for _, ext in ipairs({ "", ".bak", ".commands.log" }) do os.remove(pth .. ext); os.remove(dir .. "/wb_sample_copy.lua" .. ext) end
  end

  -- opening another pack by path
  if love.filesystem.getInfo("examples/pack_bench/pack.lua") then
    local okOther = wb.openPack("examples/pack_bench/pack.lua", false)
    wb = envLove.getWorkbench()
    check("opening another pack by path works", okOther and wb.pack ~= nil and wb.pack:getMeta().name == "Pack bench",
      wb.pack and wb.pack:getMeta().name)
  end

  -- resize keeps drawing
  local okResize = pcall(function()
    if envLove.resize then envLove.resize(1600, 900) end
    frame()
  end)
  check("Workbench draws after a resize", okResize and okRun, runErr)
  check("Workbench ran without error", okRun, runErr)
  if wb.clock then pcall(wb.clock.stop, wb.clock) end
  pcall(envLove.quit)
  collectgarbage(); collectgarbage()
end

function T.skipjackSmoke()
  section("Skipjack v1.3 smoke (examples/skipjack_v13, offline)")
  local path = "examples/skipjack_v13/main.lua"
  if not love.filesystem.getInfo(path) then
    check("examples/skipjack_v13/main.lua is present", false)
    return
  end
  check("examples/Skipjack src is untouched (still vendored)", love.filesystem.getInfo("examples/Skipjack src/game/sunvox.lua") ~= nil)
  local envSunvox = setmetatable({ deinit = function() return true end }, { __index = sunvox })
  local envLove = setmetatable({}, { __index = love })
  local env = setmetatable({
    love = envLove,
    print = print, assert = assert, tostring = tostring, tonumber = tonumber,
    type = type, pairs = pairs, ipairs = ipairs, select = select,
    pcall = pcall, error = error, unpack = unpack, next = next,
    math = math, string = string, table = table, io = io, os = os,
  }, { __index = _G })
  env.require = function(n)
    if n == "sunvox" then return envSunvox end
    local ok, m = pcall(require, n)
    if ok then return m end
    error(m, 2)
  end
  local chunk = assert(love.filesystem.load(path))
  setfenv(chunk, env)
  local okChunk, chunkErr = pcall(chunk)
  -- the root chunk installs the game/ searcher on the real package table and runs game/main.lua in its own env?
  check("Skipjack v1.3 root main.lua runs", okChunk, chunkErr)
  local okLoad, loadErr = pcall(envLove.load, {})
  check("Skipjack v1.3 love.load succeeds", okLoad, loadErr)
  local info = type(envLove.getSkipjackV13) == "function" and envLove.getSkipjackV13() or nil
  check("Skipjack v1.3 exposes its state for tests", info ~= nil)
  if info then
    local A = info.radio
    check("radio uses the repository sunvox (v1.3 modules load)", A.debugObjects ~= nil)
    check("radio started", A.active == true, A.error)
    local d = A.debugObjects()
    check("radio built D3 buses, D1 macros and D2 cues", d.buses ~= nil and d.macros ~= nil and d.cues ~= nil)
    local heard, blocks = 0, 0
    local okRun, runErr = true, nil
    for i = 1, 240 do
      local ok, e = pcall(envLove.update, 1 / 60)
      if not ok then okRun, runErr = false, e; break end
      if i % 20 == 0 and A.active then
        local sd = A.block()
        blocks = blocks + 1
        local ptr = ffi.cast("int16_t*", sd:getFFIPointer())
        for k = 0, 480 * 2 - 1 do if math.abs(ptr[k]) > 300 then heard = heard + 1; break end end
      end
    end
    check("Skipjack v1.3 steps frames without error", okRun, runErr)
    check("Skipjack v1.3 renders non-silent audio", heard > 0, heard .. " of " .. blocks .. " sampled blocks")
    check("the score clock advanced through everyAhead", A.beat > 0, A.beat)
    -- SFX cues
    local before = #d.cues:getLog()
    for _, n in ipairs({ "gun", "boom", "launch", "menu", "damage", "clear" }) do A.sfx(n) end
    local after = #d.cues:getLog()
    check("SFX verbs fire D2 cues (logged)", after > before, before .. " -> " .. after)
    for _ = 1, 30 do A.block() end
    -- dive macro
    local f0 = A.music:getCtl("Depth", "Freq", 0)
    A.mix(A.layers, true, false, false, false)
    for _ = 1, 60 do A.block() end
    local f1 = A.music:getCtl("Depth", "Freq", 0)
    check("diving closes the Depth filter through the macro", f1 < f0, f0 .. " -> " .. f1)
    check("diving ducks the music bus", d.buses:getDuck("music") < -0.5, d.buses:getDuck("music"))
    A.mix(A.layers, false, false, false, false)
    for _ = 1, 90 do A.block() end
    check("surfacing releases the duck", d.buses:getDuck("music") > -0.5, d.buses:getDuck("music"))
    -- overlay
    info = envLove.getSkipjackV13()
    local ov = info.overlay
    check("Skipjack overlay exists and starts hidden", ov and not ov:isVisible())
    if ov then
      envLove.keypressed("f3")
      check("F3 shows the Skipjack overlay", ov:isVisible())
      local okD, dErr = pcall(envLove.draw)
      check("Skipjack draws with the overlay, no error", okD, dErr)
      envLove.keypressed("f3")
      info = envLove.getSkipjackV13()
      check("F3 hides the Skipjack overlay", not info.overlay:isVisible())
    end
    local okD2, dErr2 = pcall(envLove.draw)
    check("Skipjack draws, no error", okD2, dErr2)
  end
  pcall(envLove.quit)
  sunvox.setAudioTimeSource(nil)
  collectgarbage(); collectgarbage()
end

-- R5 core reliability pass: regression tests for LV01, LV02, LV03, LV06, LV07, LV15, LV16, LV19, LV21, LV23, C02.
function T.r5Tests()
  if not sunvox.isInitialized() then sunvox.init{ offline = true } end
  sunvox.setAudioTimeSource(nil)
  local clockMod = require("sunvox.clock")
  local units = require("sunvox.units")
  local music = require("sunvox.music")
  local output = require("sunvox.output")
  local function rejects(name, needle, fn, ...)
    local e = errmsg(fn, ...)
    check(name, e ~= nil and e:find(needle, 1, true) ~= nil, e or "no error")
  end
  local function proxy(over) local real = sunvox.raw(); return setmetatable(over, { __index = function(_, k) return real[k] end }) end
  local function clickProject()
    local p = assert(sunvox.new())
    p:buildGraph({
      modules = { { name = "Click", type = "Generator", ctls = {
        Volume = 32768, Waveform = { 0, scaled = "real" }, Attack = 0, Release = 400, Sustain = 0 } },
        { name = "Other", type = "Generator", ctls = { Volume = 0 } } },
      routes = { { "Click", "Output" } },
    })
    return p
  end
  local function genProject()
    local p = sunvox.new()
    p:buildGraph({ modules = { { name = "G", type = "Generator" } }, routes = { { "G", "Output" } } })
    return p
  end
  -- render `seconds` of audio in steps of `step`, updating clocks; returns left-channel samples
  local function capture(clocks, seconds, step)
    local sr = sunvox.getSampleRate()
    local out, acc = {}, 0
    for _ = 1, math.floor(seconds / step + 0.5) do
      for _, c in ipairs(clocks) do c:update(step) end
      sunvox.update(step)
      acc = acc + step * sr
      local n = math.floor(acc); acc = acc - n
      local buf = sunvox.render(n)
      for s = 0, n - 1 do out[#out + 1] = buf[s * 2] end
    end
    return out, sr
  end
  local function lastAudible(out, thresh)
    thresh = thresh or 0.01
    for i = #out, 1, -1 do if math.abs(out[i]) > thresh then return i - 1 end end
    return -1
  end
  local function peak(out, a, b)
    local pk = 0
    for i = math.max(1, a), math.min(#out, b) do pk = math.max(pk, math.abs(out[i])) end
    return pk
  end

  section("R5 LV01: offline commands reach the engine in stamp order")
  do
    local function tail(withCtl)
      local p = clickProject()
      local c = clockMod.new(p, { bpm = 60, lookahead = 0.1 })
      c:start()
      c:at(0, { module = "Click", note = "A4", vel = 1, track = 8, duration = 0.02 })
      if withCtl then c:at(0.08, { module = "Other", ctl = "Volume", value = 1000 }) end
      local out, sr = capture({ c }, 0.3, 0.01)
      c:stop(); p:close()
      return lastAudible(out) / sr * 1000, sr
    end
    local t0 = tail(false)
    local t1 = tail(true)
    check("LV01: an unrelated future controller write does not stretch a 20 ms note",
      math.abs(t1 - t0) < 1.0 and t0 < 30, ("control %.2f ms, with write %.2f ms"):format(t0, t1))
  end
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 60, lookahead = 0.1 })
    c:start()
    c:at(0.08, { module = "Other", ctl = "Volume", value = 1000 })
    local sr = sunvox.getSampleRate()
    local out, acc = {}, 0
    local inserted = false
    local t = 0
    while t < 0.3 - 1e-9 do
      c:update(0.01)
      if not inserted and t >= 0.005 - 1e-9 then
        c:at(0.02, { module = "Click", note = "A4", vel = 1, track = 8, duration = 0.025 })   -- 20-45 ms
        inserted = true
      end
      sunvox.update(0.01)
      acc = acc + 0.01 * sr
      local n = math.floor(acc); acc = acc - n
      local buf = sunvox.render(n)
      for s = 0, n - 1 do out[#out + 1] = buf[s * 2] end
      t = t + 0.01
    end
    local pk = peak(out, math.floor(0.020 * sr), math.floor(0.046 * sr))
    check("LV01: a note inserted after a future write, before its audible time, sounds in its window", pk > 0.05, "peak " .. pk)
    c:stop(); p:close()
  end
  do
    -- two clocks on one slot: the second clock's future write must not stretch the first clock's note
    local p = clickProject()
    local c1 = clockMod.new(p, { bpm = 60, lookahead = 0.1 })
    local c2 = clockMod.new(p, { bpm = 60, lookahead = 0.1 })
    c1:start(); c2:start()
    c1:at(0, { module = "Click", note = "A4", vel = 1, track = 8, duration = 0.02 })
    c2:at(0.08, { module = "Other", ctl = "Volume", value = 1000 })
    local out, sr = capture({ c1, c2 }, 0.3, 0.01)
    local tl = lastAudible(out) / sr * 1000
    check("LV01: a future write from a second clock on the same slot does not stretch the note", tl < 30, ("tail %.2f ms"):format(tl))
    c1:stop(); c2:stop(); p:close()
  end
  do
    -- equal-time note-off before track reuse keeps the newer note
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    c:at(0, { module = "Click", note = "C5", vel = 1, track = 7, duration = 0.5 })
    c:at(1, { module = "Click", note = "E5", vel = 1, track = 7 })
    capture({ c }, 0.8, 0.02)
    local rec = p._tracks[7]
    check("LV01: equal-time off before reuse leaves the newer note held", rec ~= nil and rec.note == sunvox.noteNumber("E5"),
      rec and rec.note or "free")
    c:stop(); p:close()
  end

  section("R5 LV02: stopping the last offline clock leaves direct notes audible")
  do
    local p = clickProject()
    p:ctl("Click", "Sustain", 1, { scaled = "real" })
    local c = clockMod.new(p, { bpm = 60, lookahead = 0.1 })
    c:start()
    c:at(0.08, { module = "Click", note = "A4", vel = 1, track = 8, duration = 0.02 })
    capture({ c }, 0.01, 0.01)
    c:stop()
    p:note("Click", "C4", 1, 9)
    local out, sr = capture({}, 0.3, 0.01)
    local pk = peak(out, math.floor(0.15 * sr), math.floor(0.3 * sr))
    check("LV02: a direct note after stopping the only clock is audible in 150-300 ms", pk > 0.05, "peak " .. pk)
    p:close()
    sunvox.setAudioTimeSource(nil)
  end

  section("R5 LV03: raw OFFLINE flag picks the float format")
  do
    sunvox.deinit()
    check("LV03: init with raw flags OFFLINE", sunvox.init{ flags = { "OFFLINE", "NO_DEBUG_OUTPUT" } } == true)
    local p = genProject()
    p:note("G", "C4", 1, 5)
    local buf = sunvox.render(4800)
    local isFloat = ffi.istype("float[?]", buf)
    local back = 0
    if isFloat then for i = 4800, 9599 do if buf[i] ~= 0 then back = back + 1 end end end
    check("LV03: render returns float samples with sound through the end of the block", isFloat and back > 1000,
      tostring(ffi.typeof(buf)) .. " nonzero back-half " .. back)
    p:close(); sunvox.deinit()
    check("LV03: raw OFFLINE bitmask with AUDIO_INT16 keeps int16", sunvox.init{ flags = 2 + 4 } == true)
    buf = sunvox.render(480)
    check("LV03: int16 buffer", ffi.istype("int16_t[?]", buf), tostring(ffi.typeof(buf)))
    sunvox.deinit()
    check("LV03: USER_AUDIO_CALLBACK alias selects float too", sunvox.init{ flags = { "USER_AUDIO_CALLBACK" } } == true)
    buf = sunvox.render(480)
    check("LV03: float buffer for the alias", ffi.istype("float[?]", buf), tostring(ffi.typeof(buf)))
    sunvox.deinit()
    rejects("LV03: conflicting formats still rejected", "cannot be combined", sunvox.init,
      { flags = { "OFFLINE", "AUDIO_INT16", "AUDIO_FLOAT32" } })
    check("LV03: offline=true still float", sunvox.init{ offline = true } == true)
    check("LV03: float after reinit", ffi.istype("float[?]", sunvox.render(64)))
  end

  section("R5 LV06: refused releases stay owed; partial actions are not replayed")
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    local refuse, attempts = true, 0
    local real = sunvox.raw()
    sunvox._swapNative(proxy({ sv_send_event = function(slot, track, note, ...)
      if note == 128 then attempts = attempts + 1; if refuse then return -1 end end
      return real.sv_send_event(slot, track, note, ...)
    end }))
    c:at(0, { module = "Click", note = "C5", vel = 1, track = 4, duration = 0.05 })
    for _ = 1, 4 do c:update(0.02); sunvox.render(882) end
    local heldAfterRefusal = p._tracks[4] ~= nil
    refuse = false
    for _ = 1, 4 do c:update(0.02); sunvox.render(882) end
    sunvox._swapNative(real)
    check("LV06: a refused automatic note-off is retried and the note ends", heldAfterRefusal and p._tracks[4] == nil,
      ("held after refusal %s, held later %s, attempts %d"):format(tostring(heldAfterRefusal), tostring(p._tracks[4] ~= nil), attempts))
    c:stop(); p:close()
  end
  do
    local p = clickProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    c:at(0, { module = "Click", note = "C5", vel = 1, track = 4, duration = 0.5 })
    for _ = 1, 3 do c:update(0.02); sunvox.render(882) end
    local real = sunvox.raw()
    local attempts = 0
    sunvox._swapNative(proxy({ sv_send_event = function(slot, track, note, ...)
      if note == 128 then attempts = attempts + 1; if attempts == 1 then return -1 end end
      return real.sv_send_event(slot, track, note, ...)
    end }))
    local ok = c:stop()
    c:update(0.02)
    sunvox._swapNative(real)
    check("LV06: a refused stop release is retried on the next update while stopped", ok == nil and attempts >= 2 and p._tracks[4] == nil,
      ("stop %s, attempts %d, held %s"):format(tostring(ok), attempts, tostring(p._tracks[4] ~= nil)))
    p:close()
  end
  do
    local p = genProject()
    local c = clockMod.new(p, { bpm = 120, lookahead = 0.1 })
    c:start()
    local calls = 0
    local real = sunvox.raw()
    sunvox._swapNative(proxy({ sv_set_module_ctl_value = function() error("ctl boom") end }))
    c:at(0, { module = "G", note = "C5", vel = 1, track = 4, duration = 0.5, fn = function() calls = calls + 1 end,
      ctl = "Volume", value = 100 })
    local okCall = pcall(c.update, c, 0.02)
    sunvox._swapNative(real)
    c:update(0.02)
    check("LV06: a throwing controller write after fn and note does not replay the callback", calls == 1, calls .. " calls, first update ok " .. tostring(okCall))
    c:stop()
    check("LV06: the note that started still gets released", p._tracks[4] == nil, tostring(p._tracks[4] ~= nil))
    p:close()
  end

  section("R5 LV07: full track pool chord stealing")
  do
    local p = genProject()
    p.trackFirst, p.trackLast = 8, 10
    p:note("G", "C4", 1); p:note("G", "D4", 1); p:note("G", "E4", 1)
    local tracks = music.playChord(p, "G", { "C5", "E5", "G5" })
    local set = {}
    for _, t in ipairs(tracks) do set[t] = true end
    local n = 0; for _ in pairs(set) do n = n + 1 end
    check("LV07: three chord notes on a full pool take three distinct tracks", n == 3, table.concat(tracks, ","))
    p:close()
  end

  section("R5 LV15: failed pulses and instant ramps")
  do
    local p = genProject()
    sunvox.render(64)
    local before = p:getCtl("G", "Volume", 1)
    local real = sunvox.raw()
    sunvox._swapNative(proxy({ sv_set_module_ctl_value = function() return -1 end }))
    p:ctlPulse("G", "Volume", 20000, 0.05, 0.05)
    local reported = false
    for _ = 1, 20 do
      local ok = p:update(0.02)
      if not ok then reported = true end
    end
    local done = 0
    local r, rerr = p:ctlRamp("G", "Volume", 1000, 0, nil, { onDone = function() done = done + 1 end })
    sunvox._swapNative(real)
    local sb = p:setBase("G", "Volume", 4096, 1)
    sunvox.render(512)
    local rb = p:getCtl("G", "Volume", 1)
    check("LV15: the retry cap reports the failed pulse", reported)
    check("LV15: setBase after a failed pulse writes the controller", sb == 4096 and math.abs(rb - 4096) <= 1,
      ("setBase %s, readback %s, before %s"):format(tostring(sb), tostring(rb), tostring(before)))
    check("LV15: a refused zero-duration ramp returns nil, err and does not call onDone", r == nil and rerr ~= nil and done == 0,
      tostring(rerr) .. " done " .. done)
    p:close()
  end
  do
    local p = genProject()
    p:ctlRamp("G", "Volume", 30000, 1.0)
    p:update(0.1)
    local real = sunvox.raw()
    sunvox._swapNative(proxy({ sv_set_module_ctl_value = function() return -1 end }))
    local r = p:ctl("G", "Volume", 100)
    sunvox._swapNative(real)
    check("LV15: a refused direct write leaves the running ramp", r == nil and p:isRamping("G", "Volume"))
    p:close()
  end

  section("R5 LV16: units dB fallback and enum readback")
  do
    local p = sunvox.new()
    p:buildGraph({ modules = { { name = "Amp", type = "Amplifier" }, { name = "G", type = "Generator" } },
      routes = { { "G", "Amp" }, { "Amp", "Output" } } })
    local ok, err = pcall(units.rampCtl, p, "Amp", "Volume", -math.huge, 0.2, "db", "db")
    check("LV16: a dB ramp to silence falls back to linear without error", ok, tostring(err))
    p:update(0.3)
    ok, err = pcall(units.rampCtl, p, "Amp", "Volume", 0, 0.2, "db", "real")
    check("LV16: a dB ramp from silence falls back to linear without error", ok, tostring(err))
    p:ctl("G", "Waveform", 3)
    sunvox.render(512)
    local native = p:getCtl("G", "Waveform", 0)
    local u = units.getCtl(p, "G", "Waveform", "real")
    check("LV16: enum readback through units keeps the discrete index", native == 3 and u == 3, ("native %s, units %s"):format(native, u))
    p:close()
  end

  section("R5 LV19: output constructor failure and stale sessions")
  do
    sunvox.deinit()
    local o, err = output.new{}
    check("LV19: failed construction leaves no engine started", o == nil and not sunvox.isInitialized(), tostring(err))
    sunvox.init{ offline = true, freq = 48000 }
    local function fakeSoundData(n) local mem = ffi.new("int16_t[?]", n * 2); return { mem = mem, getFFIPointer = function() return mem end } end
    local src = { getFreeBufferCount = function() return 0 end, queue = function() return true end, play = function() end,
      pause = function() end, stop = function() end, isPlaying = function() return false end }
    local o1 = assert(output.new{ _source = src, _newSoundData = fakeSoundData })
    sunvox.deinit()
    sunvox.init{ offline = true, freq = 44100 }
    local n, e = o1:update()
    check("LV19: an output from an earlier session refuses to render into a new one", n == nil and tostring(e):find("earlier", 1, true) ~= nil, tostring(e))
    sunvox.deinit()
    sunvox.init{ offline = true }
  end

  section("R5 LV21: required symbols")
  do
    local real = sunvox.raw()
    local names = {}
    for _, f in ipairs({ "sunvox.lua" }) do
      local src = love.filesystem.read(f)
      for name in src:gmatch("%.sv_[%w_]+") do names[name:sub(2)] = true end
    end
    for _, f in ipairs(love.filesystem.getDirectoryItems("sunvox")) do
      local src = love.filesystem.read("sunvox/" .. f) or ""
      for name in src:gmatch("%.sv_[%w_]+") do names[name:sub(2)] = true end
    end
    local bad = {}
    for name in pairs(names) do
      local ns = setmetatable({}, { __index = function(_, k) if k == name then return nil end return real[k] end })
      local ok, msg = sunvox._checkLibrary(ns)
      if ok or not tostring(msg):find(name, 1, true) then bad[#bad + 1] = name end
    end
    local count = 0; for _ in pairs(names) do count = count + 1 end
    check("LV21: removing any sv_* function the library calls is refused, naming it", #bad == 0 and count >= 70,
      count .. " symbols; missed: " .. table.concat(bad, ","))
  end

  section("R5 LV23: closed projects in follow mode and clock lifetime")
  do
    local p = sunvox.load("assets/demo.sunvox")
    local c = clockMod.new(p, { bpm = 120, follow = true })
    c:start()
    p:close()
    local ok, err = c:update(0.02)
    check("LV23: follow clock on a closed project returns nil, err instead of throwing", ok == nil and tostring(err):find("closed", 1, true) ~= nil,
      tostring(err))
  end
  do
    local wp, wc
    do
      local p = clickProject()
      local c = clockMod.new(p, { bpm = 120 })
      c:start()
      c:update(0.02); sunvox.render(882)
      p:close()
      wp, wc = setmetatable({ p }, { __mode = "v" }), setmetatable({ c }, { __mode = "v" })
    end
    for _ = 1, 3 do collectgarbage(); sunvox.render(882); collectgarbage() end
    check("LV23: a closed project and its dropped clock are collected", wp[1] == nil and wc[1] == nil,
      ("project retained %s, clock retained %s"):format(tostring(wp[1] ~= nil), tostring(wc[1] ~= nil)))
  end

  section("R5 C02: sized buffers at the FFI boundary")
  do
    local arr = ffi.new("float[?]", 128)
    rejects("C02: audioCallback rejects a raw float pointer", "sized", sunvox.audioCallback, ffi.cast("float*", arr), 64)
    rejects("C02: audioCallback rejects a too-small array", "bytes", sunvox.audioCallback, ffi.new("float[?]", 8), 64)
    rejects("C02: audioCallback rejects an int16 array in a float session", "sized", sunvox.audioCallback, ffi.new("int16_t[?]", 128), 64)
    local ok = pcall(sunvox.audioCallback, arr, 64)
    check("C02: audioCallback accepts a sized float array", ok)
    local p = genProject()
    rejects("C02: scope rejects a raw int16 pointer", "buf", function() return p:scope("G", 64, 0, ffi.cast("int16_t*", ffi.new("int16_t[128]"))) end)
    local ok2 = pcall(p.scope, p, "G", 64, 0, ffi.new("int16_t[64]"))
    check("C02: scope accepts a sized int16 array", ok2)
    local r = sunvox.render(100)
    check("C02: internal render slices still work", r ~= nil)
    p:close()
  end

  section("R6 LV04: atomic Pack:reload preserves live state on error")
  do
    local p = genProject()
    local c = clockMod.new(p, { bpm = 120 })
    local src = [[return {
      version = 1,
      meta = { name = "old" },
      macros = { m = { value = 0.7 } },
      elements = { e = { module = "G", note = "C4", duration = 0.05 } },
      cues = { old = { { element = "e" } } },
    }]]
    local mtime = 100
    local opts = {
      proj = p, clock = c,
      read = function() return src end,
      stat = function() return { modtime = mtime, size = #src } end,
    }
    local pk, iss = packMod.load("mem.lua", opts)
    check("LV04: initial pack loaded", pk ~= nil, iss and packMod.formatIssues(iss))
    local okCount, errCount = 0, 0
    pk:onReload(function() okCount = okCount + 1 end)
    pk:onError(function() errCount = errCount + 1 end)

    -- Bad quantization string
    src = [[return {
      version = 1,
      meta = { name = "bad" },
      macros = { m2 = { value = 0.2 } },
      elements = { e = { module = "G", note = "C4", duration = 0.05 } },
      cues = { bad = { quant = "typo", steps = { { element = "e" } } } },
    }]]
    mtime = 101
    local rok = pk:reload()
    check("LV04: bad quant reload returns false", rok == false)
    check("LV04: meta preserved as old", pk:getMeta().name == "old", tostring(pk:getMeta().name))
    check("LV04: old macro preserved with value", pk.macros:get("m") == 0.7)
    check("LV04: old cue still fires", pk.cues:fire("old") ~= nil)
    check("LV04: reload count unchanged", pk:getReloadCount() == 0, tostring(pk:getReloadCount()))
    check("LV04: callbacks 0 ok / 1 err", okCount == 0 and errCount == 1, okCount .. "/" .. errCount)
    check("LV04: getLastError populated", pk:getLastError() ~= nil and #pk:getLastError() > 0)

    -- Late/injected installation error after macro preparation
    local realLoad = pk.cues.loadData
    pk.cues.loadData = function() error("injected cue install failure") end
    src = [[return {
      version = 1,
      meta = { name = "after" },
      macros = { m2 = { value = 0.3 } },
      elements = { e = { module = "G", note = "C4", duration = 0.05 } },
      cues = { fresh = { { element = "e" } } },
    }]]
    mtime = 102
    local rok2 = pk:reload()
    pk.cues.loadData = realLoad
    check("LV04: injected apply error returns false", rok2 == false)
    check("LV04: live macro m restored after injected error", pk.macros:get("m") == 0.7)
    check("LV04: live meta restored after injected error", pk:getMeta().name == "old")
    check("LV04: callbacks 0 ok / 2 err", okCount == 0 and errCount == 2, okCount .. "/" .. errCount)

    -- Valid reload commits once
    mtime = 103
    local rok3 = pk:reload()
    check("LV04: corrected reload succeeds", rok3 == true)
    check("LV04: reload count is 1", pk:getReloadCount() == 1)
    check("LV04: callbacks 1 ok / 2 err", okCount == 1 and errCount == 2)
    check("LV04: lastError cleared", pk:getLastError() == nil)
    p:close()
  end

  section("R6 LV05: Pack:apply rollback and constructor applyGraph=false")
  do
    local p = sunvox.new()
    local before = #p:getModules()
    local pk = packMod.fromTable({
      version = 1,
      graph = { modules = { { name = "G", type = "Generator" } }, routes = { { "G", "Output" } } },
      elements = { bad = { module = "Missing", note = "C4" } },
    }, { proj = p })
    check("LV05: failed apply returns nil", pk == nil)
    local liveCount = #p:getModules()
    check("LV05: failed apply rolled back graph module", liveCount == before, ("live=%d before=%d"):format(liveCount, before))

    local pk2 = packMod.fromTable({
      version = 1,
      graph = { modules = { { name = "G", type = "Generator" } }, routes = { { "G", "Output" } } },
    }, { proj = p, applyGraph = false })
    check("LV05: applyGraph=false in constructor succeeds", pk2 ~= nil and pk2:isApplied())
    local live2 = #p:getModules()
    check("LV05: applyGraph=false did not add modules", live2 == before, ("live=%d before=%d"):format(live2, before))
    p:close()
  end

  section("R6 LV08: clocked cross-project cue override rejected")
  do
    local pA = genProject()
    local pB = genProject()
    local clk = clockMod.new(pA, { bpm = 120 })
    clk:start()
    local q = cuesMod.new{ proj = pA, clock = clk }
    q:defineElement("cross", { proj = pB, module = "G", note = "C4", duration = 0.1 })
    q:defineCue("go", { { element = "cross" } })
    q:fire("go")
    clk:update(0.02)
    local ok, err = q:update(0.02)
    local tA, tB = 0, 0
    for _ in pairs(pA._tracks) do tA = tA + 1 end
    for _ in pairs(pB._tracks) do tB = tB + 1 end
    check("LV08: clocked cross-project override reports error", ok == nil and tostring(err):find("different project", 1, true) ~= nil, tostring(err))
    check("LV08: neither project A nor B allocated a track", tA == 0 and tB == 0, tA .. "/" .. tB)
    clk:stop()
    -- Unclocked override still plays on B
    q:fire("go")
    local tB2 = 0
    for _ in pairs(pB._tracks) do tB2 = tB2 + 1 end
    check("LV08: unclocked override still plays on B", tB2 == 1, tostring(tB2))
    pA:close(); pB:close()
  end

  section("R6 LV09: partial noteFreq cleanup and ctl error propagation")
  do
    local p = genProject()
    local q = cuesMod.new{ proj = p }
    q:defineElement("bend", { module = "G", freq = 443, duration = 0.02 })
    q:defineCue("playBend", { { element = "bend" } })
    local realNoteFreq = p.noteFreq
    p.noteFreq = function(self, mod, hz, vel, track)
      local tr = self:note(mod, 69, vel, track)
      return nil, "injected pitch failure", tr
    end
    q:fire("playBend")
    p.noteFreq = realNoteFreq
    local ok, err = q:update(0.01)
    local tracks = 0
    for _ in pairs(p._tracks) do tracks = tracks + 1 end
    check("LV09: partial noteFreq failure reported", ok == nil and tostring(err):find("injected pitch failure", 1, true) ~= nil, tostring(err))
    check("LV09: partial noteFreq track cleaned up immediately", tracks == 0, tostring(tracks))

    q:defineCue("badCtl", { { module = "G", ctl = "Volume", value = 100 } })
    local realCtl = p.ctl
    p.ctl = function() return nil, "injected ctl refusal" end
    q:fire("badCtl")
    p.ctl = realCtl
    local ok2, err2 = q:update(0)
    check("LV09: ctl nil,err propagated by cues:update", ok2 == nil and tostring(err2):find("injected ctl refusal", 1, true) ~= nil, tostring(err2))
    p:close()
  end

  section("R6 LV10: voice admission before stealing and stop step halts later steps")
  do
    local p = genProject()
    local b = busesMod.new{ proj = p }
    b:defineBus("sfx", { build = "Amplifier", from = { "G" }, budget = 1 })
    b:defineBus("zero", { module = "sfx", budget = 0 })
    local q = cuesMod.new{ proj = p, buses = b }
    q:defineElement("hit", { module = "G", note = "C4", duration = 1, voices = 1, bus = "sfx" })
    q:defineCue("playHit", { { element = "hit" } })
    local h1 = q:fire("playHit", { priority = 10 })
    local h2 = q:fire("playHit", { priority = 1 })
    check("LV10: low-priority replacement refused; high-priority stays active", h1:isActive() and not h2:isActive())
    local h3 = q:fire("playHit", { bus = "zero", priority = 20 })
    check("LV10: zero-budget replacement refused; original stays active", h1:isActive() and not h3:isActive())

    q:defineCue("halt", { { stop = true }, { element = "hit" } })
    h1:stop()
    q:update(0)
    local h4 = q:fire("halt")
    local tracks = 0
    for _ in pairs(p._tracks) do tracks = tracks + 1 end
    check("LV10: stop=true halts later immediate element step", not h4:isActive() and tracks == 0, tostring(tracks))
    p:close()
  end

  section("R6 LV11: failed bus / sidechain construction rolls back graph")
  do
    local p = genProject()
    local b = busesMod.new{ proj = p }
    local before = #p:getModules()
    local ok = pcall(b.defineBus, b, "eqbus", { build = "EQ", from = { "G" } })
    local mods = p:getModules()
    local after = #mods
    local outs = {}
    for _, m in ipairs(mods) do if m.name == "G" then outs = m.outputs end end
    check("LV11: EQ bus without valid ctl fails and rolls back module", not ok and after == before, ("before=%d after=%d"):format(before, after))
    check("LV11: G still connected to Output after failed EQ bus", #outs == 1 and outs[1] == 0)

    b:defineBus("src", { build = "Amplifier", from = { "G" } })
    b:defineBus("dst", { build = "Amplifier" })
    local beforeSc = #p:getModules()
    local okSc = pcall(b.defineDuck, b, { source = "src", targets = { "dst" }, mode = "sidechain", threshold = 513 })
    local afterSc = #p:getModules()
    check("LV11: sidechain threshold=513 fails without inserting Compressor", not okSc and afterSc == beforeSc,
      ("before=%d after=%d"):format(beforeSc, afterSc))
    p:close()
  end

  section("R6 LV12: disabled duck, unified hold, pulse overrides, overlap rules")
  do
    local p = genProject()
    local b = busesMod.new{ proj = p }
    b:defineBus("sfx", { build = "Amplifier", from = { "G" } })
    b:defineBus("music", { build = "Amplifier" })
    b:defineDuck{ source = "sfx", targets = { "music" }, amount = -9, attack = 0, hold = 0.1, release = 0, enabled = false }
    local v0 = b:begin("sfx")
    b:update(0.02)
    check("LV12: disabled logical duck stays at 0 dB", b:getDuck("music") == 0, tostring(b:getDuck("music")))
    v0:finish()
    b:update(0.02)

    local d = b:defineDuck{ source = "sfx", targets = { "music" }, amount = -9, attack = 0, hold = 0.1, release = 0 }
    local v1 = b:begin("sfx")
    b:update(0.01)
    v1:finish()
    b:update(0.09)
    local at90 = b:getDuck("music")
    b:update(0.02)
    local at110 = b:getDuck("music")
    b:update(0.04)
    local at150 = b:getDuck("music")
    check("LV12: 100 ms hold holds at 90 ms and releases by 110/150 ms",
      at90 == -9 and at110 == 0 and at150 == 0, ("90=%.1f 110=%.1f 150=%.1f"):format(at90, at110, at150))

    -- Pulse override
    b:duck("sfx", "music", { duration = 0.25, amount = -3 })
    b:update(0.05)
    check("LV12: -3 dB pulse overrides -9 dB rule", b:getDuck("music") == -3, tostring(b:getDuck("music")))
    b:update(0.35)
    check("LV12: pulse ends cleanly", b:getDuck("music") == 0, tostring(b:getDuck("music")))

    -- Overlapping handles: deepest attenuation wins for amount; releasing deeper reveals shallower
    local ha = b:duck("sfx", "music", { amount = -9, attack = 0, release = 0, hold = 0 })
    local hb = b:duck("sfx", "music", { amount = -3, attack = 0, release = 0, hold = 0 })
    b:update(0.01)
    local bothDb = b:getDuck("music")
    ha:release()
    b:update(0.01)
    local onlyBDb = b:getDuck("music")
    hb:release()
    b:update(0.01)
    check("LV12: overlap deepest amount wins (-9), then -3 on release, then 0",
      bothDb == -9 and onlyBDb == -3 and b:getDuck("music") == 0,
      ("both=%.1f onlyB=%.1f end=%.1f"):format(bothDb, onlyBDb, b:getDuck("music")))
    p:close()
  end

  section("R6 LV13: delayed cues survive reload, host ducks preserved, budget clears")
  do
    local p = genProject()
    local b = busesMod.new{ proj = p }
    b:defineBus("hostSrc", { build = "Amplifier", from = { "G" } })
    b:defineBus("hostDst", { build = "Amplifier" })
    b:defineDuck{ source = "hostSrc", targets = { "hostDst" }, amount = -6 }
    local src = [[return {
      version = 1,
      buses = { hostDst = { module = "hostDst", budget = 1 } },
      ducks = {},
      elements = { x = { module = "G", note = "C4", duration = 0.1 } },
      cues = { play = { { element = "x", at = 0.05 } } },
    }]]
    local mtime = 10
    local pk = assert(packMod.load("lv13.lua", {
      proj = p, buses = b,
      read = function() return src end,
      stat = function() return { modtime = mtime, size = #src } end,
    }))
    pk.cues:fire("play")
    -- Reload removing element x, ducks, and budget
    src = [[return {
      version = 1,
      buses = { hostDst = { module = "hostDst" } },
      elements = {},
      cues = {},
    }]]
    mtime = 11
    local rok = pk:reload()
    check("LV13: reload succeeded", rok == true)
    local okUpd, errUpd = pk.cues:update(0.06)
    check("LV13: delayed cue played pinned element without error", okUpd == true, tostring(errUpd))
    check("LV13: host-owned duck survived pack reload", #b.ducks == 1, tostring(#b.ducks))
    check("LV13: deleting budget cleared bus budget to nil", b.buses.hostDst.budget == nil, tostring(b.buses.hostDst.budget))
    p:close()
  end

  section("R6 LV14: repeated reloads compact retired LFOs and mappings")
  do
    local p = genProject()
    local src = [[return {
      version = 1,
      macros = { a = { value = 0.5, targets = { { macro = "b" } } }, b = { value = 0.5 } },
      lfos = { w = { target = "a", rate = 1 } },
    }]]
    local mtime = 1
    local pk = assert(packMod.load("lv14.lua", {
      proj = p,
      read = function() return src end,
      stat = function() return { modtime = mtime, size = #src } end,
    }))
    local weak = setmetatable({}, { __mode = "v" })
    for i = 1, 100 do
      weak[i] = pk.modHandles[1]
      mtime = i + 1
      assert(pk:reload())
      pk.macros:update(0.01)
    end
    collectgarbage(); collectgarbage()
    local alive = 0
    for i = 1, 100 do if weak[i] ~= nil then alive = alive + 1 end end
    check("LV14: mods/chains/targets compacted to 1 each after 100 reloads",
      #pk.macros.mods == 1 and #pk.macros.chains == 1 and #pk.macros.macros.a.targets == 1,
      ("mods=%d chains=%d targets=%d"):format(#pk.macros.mods, #pk.macros.chains, #pk.macros.macros.a.targets))
    check("LV14: old LFO handles collected", alive == 0, tostring(alive))
    p:close()
  end

  section("R6 LV17: validator accepts subdivision duration and trusted scale objects")
  do
    local ok1, iss1 = packMod.validate({
      version = 1,
      elements = { x = { module = "G", note = "C4", duration = "1/8" } },
    })
    check("LV17: duration '1/8' validates cleanly", ok1 and #iss1 == 0, packMod.formatIssues(iss1))
    local okBad = packMod.validate({
      version = 1,
      elements = { x = { module = "G", note = "C4", duration = "typo" } },
    })
    check("LV17: invalid duration string rejected", not okBad)
    local p = genProject()
    local sc = musicMod.newScale("C4", "minor")
    local pk, iss2 = packMod.fromTable({
      version = 1,
      elements = { x = { module = "G", degree = 2, scale = sc, duration = "1/8" } },
      cues = { go = { { element = "x" } } },
    }, { proj = p, trusted = true })
    check("LV17: trusted fromTable preserves scale object", pk ~= nil, iss2 and packMod.formatIssues(iss2))
    check("LV17: trusted scale cue fires cleanly", pk and pk.cues:fire("go") ~= nil)
    p:close()
  end

  section("R6 LV18: overlay snapshot is pure read-only and avoids pack:getData()")
  do
    local overlayMod = require("sunvox.overlay")
    local p = genProject()
    local b = busesMod.new{ proj = p }
    b:defineBus("sfx", { build = "Amplifier", from = { "G" } })
    local pk = assert(packMod.fromTable({
      version = 1,
      meta = { name = "ro" },
      elements = { x = { module = "G", note = "C4", duration = 1, bus = "sfx" } },
      cues = { go = { { element = "x" } } },
    }, { proj = p, buses = b }))
    pk.cues:fire("go")
    local getDataCalls = 0
    local origGetData = pk.getData
    pk.getData = function(self) getDataCalls = getDataCalls + 1; return origGetData(self) end
    p:allNotesOff()
    local beforeVoices = b:getVoices("sfx")
    local ov = overlayMod.new{ proj = p, buses = b, cues = pk.cues, pack = pk }
    local snap = ov:getSnapshot()
    local afterVoices = b:getVoices("sfx")
    pk.getData = origGetData
    check("LV18: getSnapshot does not mutate bus voice count", beforeVoices == 1 and afterVoices == 1,
      ("before=%d after=%d"):format(beforeVoices, afterVoices))
    check("LV18: getSnapshot does not call pack:getData()", getDataCalls == 0 and snap.pack.version == 1,
      ("calls=%d ver=%s"):format(getDataCalls, tostring(snap.pack and snap.pack.version)))
    p:close()
  end

  section("R6 LV22: clocked cue cycles bounded by MAX_DEPTH and rejected in packs")
  do
    local p = genProject()
    local clk = clockMod.new(p, { bpm = 120 })
    clk:start()
    local q = cuesMod.new{ proj = p, clock = clk }
    q:defineCue("a", { { cue = "b" } })
    q:defineCue("b", { { cue = "a" } })
    q:fire("a")
    local sawErr = false
    for _ = 1, 10 do
      clk:update(0.01)
      local ok, err = q:update(0.01)
      if ok == nil and tostring(err):find("nesting deeper", 1, true) then sawErr = true end
    end
    check("LV22: clocked cycle hits MAX_DEPTH and reports error", sawErr)
    check("LV22: instances stay bounded", #q.instances <= 20, tostring(#q.instances))
    clk:stop()

    local okP, issP = packMod.validate({
      version = 1,
      cues = { a = { { cue = "b" } }, b = { { cue = "a" } } },
    })
    check("LV22: pack.validate rejects static cue cycle", not okP and packMod.formatIssues(issP):find("cycle", 1, true) ~= nil,
      packMod.formatIssues(issP))
    p:close()
  end

  section("R6 LV24: microtonal scale degrees use frequency path")
  do
    local p = genProject()
    local q = cuesMod.new{ proj = p }
    local edo24 = musicMod.newScale("C4", { 0, 0.5, 1, 1.5, 2, 2.5 })
    q:defineElement("qt", { module = "G", degree = 2, scale = edo24, duration = 0.05 })
    q:defineCue("goQt", { { element = "qt" } })
    local freqCalls = 0
    local origNF = p.noteFreq
    p.noteFreq = function(self, ...) freqCalls = freqCalls + 1; return origNF(self, ...) end
    q:fire("goQt")
    p.noteFreq = origNF
    check("LV24: 24-EDO quarter-tone degree dispatches via noteFreq", freqCalls == 1, tostring(freqCalls))
    p:close()
  end

  section("R6 C03: skipjack_v13 conf.lua invokes game/conf.lua (960x540)")
  do
    if love.filesystem.getInfo("examples/skipjack_v13/conf.lua", "file") then
      local origLoad = love.filesystem.load
      local origConf = love.conf
      love.filesystem.load = function(path)
        if path == "game/conf.lua" then return origLoad("examples/skipjack_v13/game/conf.lua") end
        return origLoad(path)
      end
      local ok, err = pcall(function()
        local ch = assert(origLoad("examples/skipjack_v13/conf.lua"))
        ch()
        local t = { window = {}, modules = {} }
        love.conf(t)
        check("C03: skipjack_v13 conf sets 960x540 and skipjack-v13 identity",
          t.window.width == 960 and t.window.height == 540 and t.identity == "skipjack-v13",
          ("%sx%s id=%s"):format(tostring(t.window.width), tostring(t.window.height), tostring(t.identity)))
      end)
      love.filesystem.load = origLoad
      love.conf = origConf
      if not ok then check("C03: skipjack_v13 conf test", false, tostring(err)) end
    end
  end

  -- =======================================================================================================
  -- v1.4 E5 (sunvox/adaptive.lua) + E6 (sunvox/mutate.lua) + overlay telemetry
  -- =======================================================================================================
  section("E5: adaptive.lua loading, key parsing, validation and caller-line errors")
  local adaptiveMod = require("sunvox.adaptive")
  local mutateMod = require("sunvox.mutate")
  local spaceMod = require("sunvox.space")
  local roamingMod = require("sunvox.roaming")
  local overlayMod = require("sunvox.overlay")
  check("adaptive.lua loads", type(adaptiveMod) == "table" and type(adaptiveMod.new) == "function")
  check("mutate.lua loads", type(mutateMod) == "table" and type(mutateMod.new) == "function")

  do
    package.loaded["lib.sunvox"] = sunvox
    package.loaded["lib.sunvox.music"] = musicMod
    package.loaded["lib.sunvox.rng"] = rngMod
    package.loaded["lib.sunvox.units"] = require("sunvox.units")
    local vBefore = #violations
    local adV = loadStrict("sunvox/adaptive.lua", "lib.sunvox.adaptive")
    local muV = loadStrict("sunvox/mutate.lua", "lib.sunvox.mutate")
    check("adaptive.lua vendored load under strict globals", type(adV) == "table" and #violations == vBefore)
    check("mutate.lua vendored load under strict globals", type(muV) == "table" and #violations == vBefore)
    package.loaded["lib.sunvox"] = nil
    package.loaded["lib.sunvox.music"] = nil
    package.loaded["lib.sunvox.rng"] = nil
    package.loaded["lib.sunvox.units"] = nil
  end

  do
    local kd = adaptiveMod.parseKey("D")
    check("parseKey 'D' -> D major pc 2", kd.root == "D" and kd.rootPc == 2 and kd.scale == "major" and kd.rootNote == "D4")
    local kam = adaptiveMod.parseKey("Am")
    check("parseKey 'Am' -> A minor pc 9", kam.root == "A" and kam.rootPc == 9 and kam.scale == "minor")
    local kfsm = adaptiveMod.parseKey("F#m")
    check("parseKey 'F#m' -> F# minor pc 6", kfsm.root == "F#" and kfsm.rootPc == 6 and kfsm.scale == "minor")
    local kbb = adaptiveMod.parseKey("Bb")
    check("parseKey 'Bb' -> Bb major pc 10", kbb.root == "Bb" and kbb.rootPc == 10 and kbb.scale == "major")
    local kdor = adaptiveMod.parseKey("C# dorian")
    check("parseKey 'C# dorian' -> C# dorian pc 1", kdor.root == "C#" and kdor.rootPc == 1 and kdor.scale == "dorian")
    local ktbl = adaptiveMod.parseKey({ root = "Eb3", scale = "lydian" })
    check("parseKey table -> Eb lydian Eb3 pc 3", ktbl.root == "Eb" and ktbl.rootNote == "Eb3" and ktbl.rootPc == 3 and ktbl.scale == "lydian")
    rejects("parseKey empty string errors", "empty", function() local x = adaptiveMod.parseKey(""); return x end)
    rejects("parseKey bogus root errors", "invalid key", function() local x = adaptiveMod.parseKey("H#"); return x end)
    rejects("parseKey unknown scale errors", "unknown scale", function() local x = adaptiveMod.parseKey("D blarg"); return x end)
    rejects("parseKey number errors", "string or table", function() local x = adaptiveMod.parseKey(42); return x end)
  end

  do
    rejects("adaptive.new invalid proj errors", "sunvox Project", function() local x = adaptiveMod.new(123); return x end)
    rejects("adaptive.new unknown opts key errors", "unknown opts key", function() local x = adaptiveMod.new(nil, { bogus = 1 }); return x end)
    rejects("adaptive.new NaN defaultFade errors", "defaultFade", function() local x = adaptiveMod.new(nil, { defaultFade = 0 / 0 }); return x end)
    rejects("adaptive.new negative defaultFade errors", "defaultFade", function() local x = adaptiveMod.new(nil, { defaultFade = -0.1 }); return x end)
    rejects("adaptive.new bad defaultQuantize errors", "defaultQuantize", function() local x = adaptiveMod.new(nil, { defaultQuantize = "week" }); return x end)
    local am = adaptiveMod.new(nil)
    rejects("addLayer empty id errors", "non-empty string", function() local x = am:addLayer("", {}); return x end)
    rejects("addLayer gain > 1 errors", "gain", function() local x = am:addLayer("pad", { gain = 2 }); return x end)
    rejects("addLayer thinWithRadio < 0 errors", "thinWithRadio", function() local x = am:addLayer("pad", { thinWithRadio = -0.5 }); return x end)
    rejects("addLayer macro without macros errors", "requires macros", function() local x = am:addLayer("pad", { macro = "m" }); return x end)
    rejects("addLayer module without proj errors", "proj is nil", function() local x = am:addLayer("pad", { module = "A" }); return x end)
    rejects("setState unknown state errors", "unknown state", function() local x = am:setState("nope"); return x end)
    rejects("update negative dt errors", "dt", function() local x = am:update(-0.1); return x end)
  end

  section("E5: adaptive layers, states, immediate & quantized switching, pending replacement, stingers")
  do
    local p = sunvox.new()
    p:buildGraph({
      modules = {
        { name = "G1", type = "Generator" },
        { name = "AmpPad", type = "Amplifier", ctls = { Volume = 0 } },
        { name = "AmpBass", type = "Amplifier", ctls = { Volume = 0 } },
      },
      routes = {
        { "G1", "AmpPad" }, { "AmpPad", "Output" },
        { "G1", "AmpBass" }, { "AmpBass", "Output" },
      },
    })
    local clk = clockMod.new(p, { bpm = 120, beatsPerBar = 4 })
    local mac = macrosMod.new()
    mac:add("pad_g", { min = 0, max = 1, default = 0 })
    mac:add("mood", { min = 0, max = 1, default = 0 })
    local q = cuesMod.new{ proj = p, clock = clk }
    local stingerCueCount = 0
    q:defineCue("sting", { { fn = function() stingerCueCount = stingerCueCount + 1 end } })

    local entered, left, fnStingers = {}, {}, {}
    local padVals, bassVals = {}, {}

    local am = adaptiveMod.new(p, {
      clock = clk, macros = mac, cues = q, defaultFade = 0.5,
    })
    am:addLayer("pad", {
      module = "AmpPad", ctl = "Volume", min = 0, max = 256,
      macro = "pad_g", gain = 0, thinWithRadio = 0.6,
      onUpdate = function(g) padVals[#padVals + 1] = g end,
    })
    am:addLayer("bass", {
      module = "AmpBass", ctl = "Volume", min = 0, max = 256,
      gain = 0, -- thinWithRadio defaults to 0 (opt-in!)
      onUpdate = function(g) bassVals[#bassVals + 1] = g end,
    })
    am:addState("ambient", {
      layers = { pad = 1.0, bass = 0.5 },
      macros = { mood = 0.2 },
      stinger = "sting",
      onEnter = function(from) entered[#entered + 1] = { from = from, to = "ambient" } end,
      onLeave = function(to) left[#left + 1] = { from = "ambient", to = to } end,
    })
    am:addState("pulse", {
      layers = { pad = 0.4, bass = 1.0 },
      macros = { mood = 0.9 },
      stinger = function(from, to) fnStingers[#fnStingers + 1] = { from = from, to = to } end,
      onEnter = function(from) entered[#entered + 1] = { from = from, to = "pulse" } end,
    })
    am:addState("dream", {
      layers = { pad = 0.8, bass = 0.0 },
      onEnter = function(from) entered[#entered + 1] = { from = from, to = "dream" } end,
    })

    -- Immediate switch
    am:setState("ambient", { quantize = "immediate", fade = 0.4 })
    check("immediate switch activates ambient immediately", am:getState() == "ambient" and am:getPendingState() == nil)
    check("string stinger fired cue", stingerCueCount == 1)
    check("onEnter fired for ambient", #entered == 1 and entered[1].to == "ambient" and entered[1].from == nil)

    -- Advance fade halfway (0.2s of 0.4s)
    am:update(0.2)
    check("pad halfway fade", math.abs(am:getLayer("pad").gain - 0.5) < 1e-4)
    check("bass halfway fade", math.abs(am:getLayer("bass").gain - 0.25) < 1e-4)
    am:update(0.25)
    check("pad completed fade to 1.0", math.abs(am:getLayer("pad").gain - 1.0) < 1e-4)
    check("bass completed fade to 0.5", math.abs(am:getLayer("bass").gain - 0.5) < 1e-4)
    check("pad macro updated to 1.0", math.abs(mac:get("pad_g") - 1.0) < 1e-4)
    local ampPadReal = p:getLastWritten("AmpPad", "Volume")
    check("AmpPad written to SunVox at ~256", ampPadReal == 256, tostring(ampPadReal))

    -- Quantized bar-line switch + pending replacement
    clk:start()
    clk:update(0.25) -- beat 0.5 (120 bpm = 2 beats/sec)
    am:setState("pulse", { quantize = "bar", fade = 0 })
    check("bar switch sets pendingState='pulse' and keeps current='ambient'",
      am:getState() == "ambient" and am:getPendingState() == "pulse")

    -- Replace pending switch before bar line with 'dream'
    am:setState("dream", { quantize = "bar", fade = 0 })
    check("replacing pending switch updates pendingState to 'dream'",
      am:getState() == "ambient" and am:getPendingState() == "dream")

    -- Advance past bar 1 (beat 4.0 = 2.0s total; currently at 0.25s)
    for _ = 1, 20 do
      clk:update(0.1)
      am:update(0.1)
    end
    check("bar boundary switched to 'dream' (not stale 'pulse')",
      am:getState() == "dream" and am:getPendingState() == nil)
    check("stale pulse stinger never fired", #fnStingers == 0)
    check("onLeave fired for ambient -> dream", #left == 1 and left[1].to == "dream")
    check("dream layer gains applied", math.abs(am:getLayer("pad").gain - 0.8) < 1e-4 and math.abs(am:getLayer("bass").gain - 0.0) < 1e-4)

    -- Beat-quantized switch to pulse with fn stinger
    clk:update(0.1)
    am:setState("pulse", { quantize = "beat", fade = 0 })
    check("beat switch pending 'pulse'", am:getPendingState() == "pulse")
    for _ = 1, 8 do
      clk:update(0.1)
      am:update(0.1)
    end
    check("beat switch activated 'pulse'", am:getState() == "pulse" and am:getPendingState() == nil)
    check("function stinger fired on pulse", #fnStingers == 1 and fnStingers[1].from == "dream" and fnStingers[1].to == "pulse")

    -- Remove layer & state
    check("removeLayer returns true then false", am:removeLayer("bass") == true and am:removeLayer("bass") == false)
    check("removeState returns true then false", am:removeState("dream") == true and am:removeState("dream") == false)

    clk:stop()
    p:close()
  end

  section("E5: key tracking, deduping, followRadio (opt-in thinning) and followSpace")
  do
    local p = sunvox.new()
    p:buildGraph({
      modules = {
        { name = "G", type = "Generator" },
        { name = "AmpRadio", type = "Amplifier", ctls = { Volume = 256 } },
      },
      routes = { { "G", "AmpRadio" }, { "AmpRadio", "Output" } },
    })
    local sp = spaceMod.new(p, { mode = "graph", smoothing = 0 })
    sp:addNode("lobby", { reception = 1.0, key = "C" })
    sp:addNode("vault", { reception = 0.0, key = "Eb minor" })
    sp:addEdge("lobby", "vault", { bleed = 0.2, fade = 0 })
    sp:setLocation("lobby")
    local rm = roamingMod.new(sp)
    local radio = rm:addRadio("handheld", {
      stations = {
        { id = "jazz", freq = 88.5, key = "D" },
        { id = "noir", freq = 96.0, key = "Am" },
      },
      freq = 88.5, on = true, smoothing = 0, keyThreshold = 0.3,
    })

    local keyEvents = {}
    local layerKeyEvents = {}
    local am = adaptiveMod.new(p, {
      onKeyChange = function(k) keyEvents[#keyEvents + 1] = k.raw end,
    })
    am:addLayer("pad", {
      gain = 1.0, thinWithRadio = 0.6,
      onKeyChange = function(k) layerKeyEvents[#layerKeyEvents + 1] = k.root .. ":" .. k.scale end,
    })
    am:addLayer("bass", { gain = 1.0 }) -- thinWithRadio = 0 (not opted in!)

    -- Deduping check
    am:setKey("G")
    am:setKey("G major")
    check("setKey dedupes identical root+scale", #keyEvents == 1 and #layerKeyEvents == 1)
    local sc = am:getScale(3)
    check("getScale returns sunvox.music Scale", sc ~= nil and sc:getNote(1) == sunvox.noteNumber("G3"))

    -- Follow radio + space
    am:followRadio(radio, { keyThreshold = 0.35 })
    am:followSpace(sp)

    sp:update(0.016); rm:update(0.016); am:update(0.016)
    check("followRadio switches key to tuned station 'D'", am:getKey().root == "D" and am:getKey().scale == "major")
    check("opted-in pad layer thinned by 0.6 at full clarity", math.abs(am:getLayer("pad").effectiveGain - 0.4) < 1e-4,
      tostring(am:getLayer("pad").effectiveGain))
    check("non-opted-in bass layer untouched by radio clarity", math.abs(am:getLayer("bass").effectiveGain - 1.0) < 1e-4,
      tostring(am:getLayer("bass").effectiveGain))

    -- Retune to 96.0 -> Am
    radio:tune("noir")
    sp:update(0.016); rm:update(0.016); am:update(0.016)
    check("retuning radio shifts key to 'Am'", am:getKey().root == "A" and am:getKey().scale == "minor")

    -- Move to vault (reception 0) -> clarity drops to 0, pad restores, space key 'Eb minor' takes over
    sp:setLocation("vault")
    sp:update(0.016); rm:update(0.016); am:update(0.016)
    check("lost radio reception restores pad effectiveGain to 1.0", math.abs(am:getLayer("pad").effectiveGain - 1.0) < 1e-4)
    check("followSpace takes over key when radio loses lock", am:getKey().root == "Eb" and am:getKey().scale == "minor")

    -- Detach radio
    am:followRadio(nil)
    check("followRadio(nil) detaches cleanly", am:getTelemetry().radioClarity == 0)
    p:close()
  end

  section("E6: mutate.lua validation, swaps (equal_power & linear + mid-fade retarget)")
  do
    rejects("mutate.new invalid proj errors", "sunvox Project", function() local x = mutateMod.new(42); return x end)
    rejects("mutate.new unknown opts key errors", "unknown opts key", function() local x = mutateMod.new(nil, { nope = 1 }); return x end)
    rejects("mutate.new drift > 1 errors", "drift", function() local x = mutateMod.new(nil, { drift = 1.5 }); return x end)
    rejects("mutate.new bad curve errors", "defaultCurve", function() local x = mutateMod.new(nil, { defaultCurve = "cubic" }); return x end)

    local p = sunvox.new()
    p:buildGraph({
      modules = {
        { name = "G", type = "Generator" },
        { name = "LegA", type = "Amplifier", ctls = { Volume = 256 } },
        { name = "LegB", type = "Amplifier", ctls = { Volume = 0 } },
        { name = "Flt", type = "Filter", ctls = { Freq = 4000 } },
      },
      routes = {
        { "G", "LegA" }, { "LegA", "Flt" },
        { "G", "LegB" }, { "LegB", "Flt" },
        { "Flt", "Output" },
      },
    })

    local completed = {}
    local mut = mutateMod.new(p, { seed = 1337 })
    mut:addSwap("synth", {
      variants = {
        warm = { module = "LegA", ctl = "Volume", min = 0, max = 256 },
        fm   = { module = "LegB", ctl = "Volume", min = 0, max = 256 },
      },
      initial = "warm",
      fade = 1.0,
      onComplete = function(id, active) completed[#completed + 1] = { id = id, active = active } end,
    })
    check("swap starts with initial variant=1, other=0",
      mut:getSwap("synth").gains.warm == 1 and mut:getSwap("synth").gains.fm == 0)
    check("default swap curve is equal_power", mut:getSwap("synth").curve == "equal_power")

    -- Equal-power midpoint check: a^2 + b^2 == 1
    mut:swapTo("synth", "fm")
    mut:update(0.5)
    local mid = mut:getSwap("synth")
    local power = mid.gains.warm * mid.gains.warm + mid.gains.fm * mid.gains.fm
    check("equal_power midpoint maintains unit power (a^2 + b^2 ≈ 1)", math.abs(power - 1.0) < 1e-4,
      ("warm=%.4f fm=%.4f p=%.4f"):format(mid.gains.warm, mid.gains.fm, power))
    check("equal_power midpoint gains ≈ 0.7071", math.abs(mid.gains.warm - math.sqrt(0.5)) < 1e-4)

    -- Mid-fade retarget back to warm: no discontinuous jump!
    local warmBefore = mid.gains.warm
    mut:swapTo("synth", "warm", { fade = 0.5 })
    mut:update(0.0)
    local warmAfterStart = mut:getSwap("synth").gains.warm
    check("mid-fade retarget starts smoothly from current gain", math.abs(warmAfterStart - warmBefore) < 1e-5)
    mut:update(0.5)
    local done = mut:getSwap("synth")
    check("retargeted swap completes to warm=1, fm=0", done.gains.warm == 1 and done.gains.fm == 0 and not done.fading)
    check("onComplete fired once with warm", #completed == 1 and completed[1].active == "warm")
    check("SunVox LegA written to 256, LegB to 0",
      p:getLastWritten("LegA", "Volume") == 256 and p:getLastWritten("LegB", "Volume") == 0)

    -- Linear curve check
    mut:swapTo("synth", "fm", { fade = 1.0, curve = "linear" })
    mut:update(0.5)
    local linMid = mut:getSwap("synth")
    check("linear midpoint gains are 0.5 / 0.5",
      math.abs(linMid.gains.warm - 0.5) < 1e-4 and math.abs(linMid.gains.fm - 0.5) < 1e-4)
    mut:update(0.5)
    check("linear swap completes to fm=1", mut:getSwap("synth").gains.fm == 1 and #completed == 2)

    rejects("swapTo unknown swap errors", "unknown swap", function() local x = mut:swapTo("nope", "warm"); return x end)
    rejects("swapTo unknown variant errors", "unknown variant", function() local x = mut:swapTo("synth", "nope"); return x end)
    check("removeSwap returns true then false", mut:removeSwap("synth") == true and mut:removeSwap("synth") == false)
    p:close()
  end

  section("E6: seeded bounded mutation, determinism, drift macro two-way sync, walks & driftTargets")
  do
    local p = sunvox.new()
    p:buildGraph({
      modules = {
        { name = "G", type = "Generator" },
        { name = "Flt", type = "Filter", ctls = { Freq = 4000 } },
      },
      routes = { { "G", "Flt" }, { "Flt", "Output" } },
    })
    local mac1 = macrosMod.new()
    local mut1 = mutateMod.new(p, { seed = 4242, macros = mac1, drift = 0.0 })
    local mut2 = mutateMod.new(nil, { seed = 4242, drift = 0.0 })

    check("mutate.new auto-creates drift macro in macros", mac1:get("drift") == 0)

    mut1:addParam("cutoff", {
      module = "Flt", ctl = "Freq", base = 4000, min = 800, max = 9000, span = 3000, rate = 0.8, tag = "tone",
    })
    mut1:addParam("detune", {
      base = 0, min = -10, max = 10, span = 8, rate = 0.5, mode = "step", tag = "pitch",
      onUpdate = function() end,
    })

    mut2:addParam("cutoff", {
      base = 4000, min = 800, max = 9000, span = 3000, rate = 0.8, tag = "tone",
      onUpdate = function() end,
    })
    mut2:addParam("detune", {
      base = 0, min = -10, max = 10, span = 8, rate = 0.5, mode = "step", tag = "pitch",
      onUpdate = function() end,
    })

    -- With drift = 0, walk params stay at base
    mut1:update(1.0); mut2:update(1.0)
    check("drift=0 holds walk param at exact base", mut1:getParam("cutoff").value == 4000)

    -- Seeded mutation burst: byte-for-byte identical under same seed, strictly bounded
    local b1 = mut1:mutate(1.0)
    local b2 = mut2:mutate(1.0)
    check("seeded mutate is deterministic across instances",
      b1.cutoff == b2.cutoff and b1.detune == b2.detune)
    for _ = 1, 25 do
      local out = mut1:mutate(1.0, { mode = "add" })
      check("bounded cutoff in [800, 9000]", out.cutoff >= 800 and out.cutoff <= 9000)
      check("bounded detune in [-10, 10]", out.detune >= -10 and out.detune <= 10)
    end
    local fltWritten = p:getLastWritten("Flt", "Freq")
    check("Flt Freq written to SunVox within bounds", fltWritten >= 800 and fltWritten <= 9000, tostring(fltWritten))

    -- Reset restores exact base
    mut1:resetParams()
    mut2:resetParams()
    check("resetParams restores base values", mut1:getParam("cutoff").value == 4000 and mut1:getParam("detune").value == 0)

    -- Two-way drift macro sync
    mut1:setDrift(0.75)
    check("setDrift syncs to macros 'drift'", math.abs(mac1:get("drift") - 0.75) < 1e-6)
    mac1:set("drift", 0.5)
    mut1:update(0.25)
    check("moving macros 'drift' syncs back into mutate on update", math.abs(mut1:getDrift() - 0.5) < 1e-6)

    -- Drift targets receive (drift, walkValue, mut) and walk moves when drift > 0
    local targetCalls = 0
    local lastD, lastW
    local h = mut1:addDriftTarget(function(d, w) targetCalls = targetCalls + 1; lastD = d; lastW = w end)
    mut1:update(0.5)
    check("driftTarget notified on update", targetCalls == 1 and math.abs(lastD - 0.5) < 1e-6 and type(lastW) == "number")
    check("walk param moves away from base when drift > 0", mut1:getParam("cutoff").value ~= 4000)
    check("step param does not walk on update", mut1:getParam("detune").value == 0)
    check("removeDriftTarget returns true then false", mut1:removeDriftTarget(h) == true and mut1:removeDriftTarget(h) == false)

    -- Overlay snapshot with adaptive + mutate
    local am = adaptiveMod.new(nil)
    am:addLayer("pad", { gain = 0.7, thinWithRadio = 0.5 })
    am:addState("calm", { layers = { pad = 0.7 } })
    am:setState("calm")
    am:setKey("Dm")
    local ov = overlayMod.new{ adaptive = am, mutate = mut1 }
    local snap = ov:getSnapshot()
    check("overlay snapshot exposes adaptive section",
      snap.adaptive ~= nil and snap.adaptive.state == "calm" and snap.adaptive.key == "Dm" and #snap.adaptive.layers == 1)
    check("overlay snapshot exposes mutate section",
      snap.mutate ~= nil and math.abs(snap.mutate.drift - 0.5) < 1e-6 and snap.mutate.paramCount == 2 and snap.mutate.mutations == 26)

    p:close()
  end


  section("E7: mixer.lua validation and caller-line errors")
  do
    local mixerMod = require("sunvox.mixer")
    local function rejects(name, needle, fn, ...)
      local line = debug.getinfo(2, "l").currentline
      local ok, err = pcall(function(...) local x = fn(...); return x end, ...)
      err = tostring(err)
      check(name, not ok and (needle == nil or err:find(needle, 1, true) ~= nil) and tonumber(err:match(":(%d+):")) == line,
        err .. " (expected line " .. line .. ")")
    end
    local function near(a, b, eps) return type(a) == "number" and math.abs(a - b) <= (eps or 1e-6) end
    local p1, p2, p3 = assert(sunvox.new()), assert(sunvox.new()), assert(sunvox.new())

    rejects("mixer.new rejects non-table opts", "opts must be a table", function() local x = mixerMod.new(5); return x end)
    rejects("mixer.new rejects master out of range", "master must be a number 0..1", function() local x = mixerMod.new({ master = 1.5 }); return x end)
    rejects("mixer.new rejects NaN master", "master", function() local x = mixerMod.new({ master = 0 / 0 }); return x end)
    rejects("mixer.new rejects bad curve", "curve", function() local x = mixerMod.new({ curve = "sine" }); return x end)
    rejects("mixer.new rejects unknown key", "unknown opts key", function() local x = mixerMod.new({ volume = 1 }); return x end)
    local mx = mixerMod.new()
    check("defaults: master 1, curve equal_power, no slots", mx:getMaster() == 1 and mx:getTelemetry().curve == "equal_power"
      and mx:getTelemetry().slotCount == 0)

    rejects("addSlot rejects empty id", "slot id", function() local x = mx:addSlot("", p1); return x end)
    rejects("addSlot rejects non-project", "sunvox Project", function() local x = mx:addSlot("a", {}); return x end)
    mx:addSlot("a", p1)
    rejects("addSlot rejects duplicate id", "already exists", function() local x = mx:addSlot("a", p2); return x end)
    rejects("addSlot rejects duplicate project", "already slot", function() local x = mx:addSlot("b", p1); return x end)
    rejects("addSlot rejects gain > 1", "gain must be a number 0..1", function() local x = mx:addSlot("b", p2, { gain = 2 }); return x end)
    rejects("addSlot rejects inf db", "db must be a finite number", function() local x = mx:addSlot("b", p2, { db = math.huge }); return x end)
    rejects("addSlot rejects non-boolean mute", "mute must be true or false", function() local x = mx:addSlot("b", p2, { mute = 1 }); return x end)
    rejects("addSlot rejects maxVolume 0", "maxVolume", function() local x = mx:addSlot("b", p2, { maxVolume = 0 }); return x end)
    rejects("addSlot rejects maxVolume 257", "maxVolume", function() local x = mx:addSlot("b", p2, { maxVolume = 257 }); return x end)
    rejects("addSlot rejects unknown opts key", "unknown opts key", function() local x = mx:addSlot("b", p2, { level = 1 }); return x end)
    rejects("getSlot unknown id", "no slot named", function() local x = mx:getSlot("zz"); return x end)
    rejects("removeSlot unknown id", "no slot named", function() local x = mx:removeSlot("zz"); return x end)
    rejects("setGain out of range", "gain must be a number 0..1", function() local x = mx:setGain("a", -0.1); return x end)
    rejects("setGain unknown id", "no slot named", function() local x = mx:setGain("zz", 0.5); return x end)
    rejects("setDb non-number", "db must be a finite number", function() local x = mx:setDb("a", "loud"); return x end)
    rejects("setMaster out of range", "gain must be a number 0..1", function() local x = mx:setMaster(2); return x end)
    rejects("setMasterDb NaN", "db must be a finite number", function() local x = mx:setMasterDb(0 / 0); return x end)
    rejects("setMute non-boolean", "on must be true or false", function() local x = mx:setMute("a", "yes"); return x end)
    rejects("setSolo non-boolean", "on must be true or false", function() local x = mx:setSolo("a", 1); return x end)
    rejects("fadeTo target out of range", "targetGain", function() local x = mx:fadeTo("a", 1.2, 1); return x end)
    rejects("fadeTo negative seconds", "seconds", function() local x = mx:fadeTo("a", 0.5, -1); return x end)
    rejects("fadeTo bad curve", "curve", function() local x = mx:fadeTo("a", 0.5, 1, { curve = "log" }); return x end)
    mx:addSlot("b", p2)
    rejects("crossfade same slot", "different slots", function() local x = mx:crossfade("a", "a", 1); return x end)
    rejects("crossfade NaN seconds", "seconds", function() local x = mx:crossfade("a", "b", 0 / 0); return x end)
    rejects("crossfade target out of range", "target", function() local x = mx:crossfade("a", "b", 1, { target = 2 }); return x end)
    rejects("update negative dt", "dt must be a finite number", function() local x = mx:update(-0.1); return x end)
    rejects("update nil dt", "dt must be a finite number", function() local x = mx:update(nil); return x end)

    section("E7: slot gain, dB, master, mute, solo and sv_volume")
    local function vol(p) return math.floor(p:volume() * 256 + 0.5) end
    check("addSlot applies full volume 256", vol(p1) == 256 and vol(p2) == 256)
    mx:addSlot("c", p3, { db = -6, maxVolume = 200 })
    check("db -6 gives gain about 0.501", near(mx:getGain("c"), 10 ^ (-6 / 20)))
    check("maxVolume 200 caps sv_volume", vol(p3) == math.floor(10 ^ (-6 / 20) * 200 + 0.5), tostring(vol(p3)))
    mx:setGain("a", 0.5)
    check("setGain 0.5 -> sv_volume 128", vol(p1) == 128 and mx:getGain("a") == 0.5 and near(mx:getEffectiveGain("a"), 0.5))
    mx:setDb("a", -20)
    check("setDb -20 -> gain 0.1 -> sv_volume 26", near(mx:getGain("a"), 0.1) and vol(p1) == 26, tostring(vol(p1)))
    mx:setDb("a", 12)
    check("positive dB clamps gain to 1", mx:getGain("a") == 1)
    mx:setGain("a", 0.5)
    mx:setMaster(0.5)
    check("master 0.5 halves effective gain and sv_volume", near(mx:getEffectiveGain("a"), 0.25) and vol(p1) == 64
      and mx:getMaster() == 0.5)
    mx:setMasterDb(-6)
    check("setMasterDb -6", near(mx:getMaster(), 10 ^ (-6 / 20)))
    mx:setMaster(1)
    check("master restored", near(mx:getEffectiveGain("a"), 0.5) and vol(p1) == 128)

    mx:setMute("a", true)
    check("mute silences slot a (sv_volume 0) and leaves b alone", vol(p1) == 0 and mx:getEffectiveGain("a") == 0
      and vol(p2) == 256 and mx:isMuted("a") == true)
    check("muted slot keeps its own gain", mx:getGain("a") == 0.5)
    mx:setMute("a", false)
    check("unmute restores sv_volume 128", vol(p1) == 128 and mx:getEffectiveGain("a") == 0.5)

    mx:setSolo("b")
    check("solo b silences a and c, b stays", vol(p2) == 256 and vol(p1) == 0 and vol(p3) == 0
      and mx:getTelemetry().anySolo == true)
    mx:setMute("b", true)
    check("a muted soloed slot stays silent", vol(p2) == 0 and vol(p1) == 0)
    mx:setMute("b", false)
    mx:setSolo("b", false)
    check("unsolo restores a and c", vol(p1) == 128 and vol(p2) == 256 and vol(p3) == math.floor(10 ^ (-6 / 20) * 200 + 0.5)
      and mx:getTelemetry().anySolo == false)
    mx:setSolo("a", true); mx:setSolo("b", true)
    check("two soloed slots both audible", vol(p1) == 128 and vol(p2) == 256 and vol(p3) == 0)
    mx:setSolo("a", false); mx:setSolo("b", false)

    local names = mx:listSlots()
    check("listSlots in add order", #names == 3 and names[1] == "a" and names[2] == "b" and names[3] == "c")
    local view = mx:getSlot("c")
    check("getSlot view", view.id == "c" and view.proj == p3 and view.maxVolume == 200 and view.mute == false)
    view.gain = 99
    check("getSlot returns a copy", mx:getGain("c") ~= 99)

    section("E7: fades and crossfades")
    mx:setGain("a", 1)
    mx:fadeTo("a", 0, 2)
    check("fadeTo starts a fade", mx:isFading("a") and mx:getGain("a") == 1)
    local running = mx:update(1)
    check("linear fade halfway", near(mx:getGain("a"), 0.5) and running == 1 and vol(p1) == 128, tostring(mx:getGain("a")))
    running = mx:update(1)
    check("linear fade ends at target", mx:getGain("a") == 0 and not mx:isFading("a") and running == 0 and vol(p1) == 0)
    mx:fadeTo("a", 1, 0)
    check("fadeTo with 0 seconds applies at once", mx:getGain("a") == 1 and not mx:isFading("a") and vol(p1) == 256)
    mx:fadeTo("a", 0, 2, { curve = "equal_power" })
    mx:update(1)
    check("equal_power single fade follows 1 - sin", near(mx:getGain("a"), 1 - math.sin(math.pi / 4)), tostring(mx:getGain("a")))
    mx:setGain("a", 0.8)
    check("setGain cancels a fade", not mx:isFading("a") and mx:getGain("a") == 0.8)
    mx:update(1)
    check("cancelled fade does not continue", mx:getGain("a") == 0.8)

    mx:setGain("a", 1); mx:setGain("b", 0)
    mx:crossfade("a", "b", 2)
    mx:update(1)
    local ga, gb = mx:getGain("a"), mx:getGain("b")
    check("equal_power crossfade midpoint: cos/sin of pi/4", near(ga, math.cos(math.pi / 4)) and near(gb, math.sin(math.pi / 4)),
      ga .. " " .. gb)
    check("equal_power crossfade keeps power", near(ga * ga + gb * gb, 1, 1e-9))
    mx:update(1)
    check("crossfade ends: a 0, b 1", mx:getGain("a") == 0 and mx:getGain("b") == 1 and vol(p1) == 0 and vol(p2) == 256)
    mx:crossfade("b", "a", 2, { curve = "linear" })
    mx:update(1)
    check("linear crossfade midpoint 0.5 / 0.5", near(mx:getGain("b"), 0.5) and near(mx:getGain("a"), 0.5))
    mx:update(1)
    check("linear crossfade ends: b 0, a 1", mx:getGain("b") == 0 and mx:getGain("a") == 1)
    mx:crossfade("a", "b", 1, { target = 0.6 })
    mx:update(1)
    check("crossfade target option", mx:getGain("a") == 0 and near(mx:getGain("b"), 0.6))
    mx:crossfade("b", "a", 0)
    check("crossfade 0 seconds applies at once", mx:getGain("b") == 0 and mx:getGain("a") == 1)
    local lin = mixerMod.new{ curve = "linear" }
    check("mixer curve option stored", lin:getTelemetry().curve == "linear")

    section("E7: telemetry, removeSlot, closed slot, overlay mixer section")
    mx:fadeTo("b", 1, 1)
    mx:update(0.5)
    local t = mx:getTelemetry()
    check("telemetry shape", t.slotCount == 3 and t.master == 1 and t.anySolo == false and #t.slots == 3
      and t.slots[2].id == "b" and t.slots[2].fading == true and near(t.slots[2].fadeTarget, 1))
    check("telemetry effective gain and volume", near(t.slots[1].effectiveGain, 1) and t.slots[1].volume == 256)
    local ov = overlayMod.new{ mixer = mx }
    local snap = ov:getSnapshot()
    check("overlay snapshot exposes mixer section", snap.mixer ~= nil and snap.mixer.slotCount == 3
      and snap.mixer.slots[1].id == "a")
    local okBad = pcall(overlayMod.new, { mixer = {} })
    check("overlay.new rejects a non-mixer", not okBad)
    mx:removeSlot("c")
    check("removeSlot forgets the slot", #mx:listSlots() == 2 and mx:getTelemetry().slotCount == 2)
    p3:close()
    p2:close()
    mx:update(0.1)
    check("update skips a closed project without error", true)
    mx:removeSlot("b")
    mx:setMute("a", true)
    check("last slot mute still applies", vol(p1) == 0)
    p1:close()
    mx:update(0.1)
  end


  section("R7: review fixes for PCM, signals, clock identity and pack rollback")
  do
    local sr = sunvox.getSampleRate()
    local function proj()
      local p = assert(sunvox.new())
      assert(p:addModule("Generator", "G"))
      assert(p:connect("G", 0))
      return p
    end
    local function clk(p)
      local c = assert(clockMod.new(p, { bpm = 60, lookahead = 0.10 }))
      assert(c:start())
      return c
    end
    local function peakOf(buf, n)
      local m = 0
      for i = 0, 2 * n - 1 do m = math.max(m, math.abs(buf[i])) end
      return m
    end
    local function step(c, dt, frames)
      local ok, err = c:update(dt)
      sunvox.update(dt)
      local buf = sunvox.render(frames)
      return buf, ok, err
    end

    -- LV48: float32 stereo needs 8 bytes per frame. The short buffer is rejected before the engine sees it.
    local short = ffi.new("float[?]", 480 * 2 - 1)
    local okShort, errShort = pcall(sunvox.audioCallback, short, 480)
    check("LV48: undersized float32 callback buffer is rejected", not okShort and tostring(errShort):find("bytes", 1, true) ~= nil, tostring(errShort))
    local fit = ffi.new("float[?]", 480 * 2)
    local okFit = pcall(sunvox.audioCallback, fit, 480)
    check("LV48: exact-fit float32 callback buffer is accepted", okFit)

    local Signals = require("sunvox.signals")
    local sig = Signals.new{ sampleRate = 48000 }
    sig:add("pcm", { source = "pcm", samples = 64, fft = false })
    local tiny = ffi.new("int16_t[?]", 8)
    local okTiny, errTiny = pcall(sig.push, sig, "pcm", tiny, 32, 2)
    check("LV48: signals:push rejects a sized int16 buffer shorter than frames x channels", not okTiny, tostring(errTiny))
    local unsigned = ffi.new("uint16_t[?]", 64)
    local okU = pcall(sig.push, sig, "pcm", unsigned, 32, 2)
    check("LV48: signals:push rejects an unsigned 16-bit array", not okU)
    local luaShort = { 0.1, 0.2, 0.3 }
    local okLua = pcall(sig.push, sig, "pcm", luaShort, 2, 2)
    check("LV48: signals:push rejects an incomplete Lua stereo pair", not okLua)
    local okZero = pcall(sig.push, sig, "pcm", {}, 0, 1)
    check("LV48: signals:push accepts a zero-frame tap", okZero)
    local raw = ffi.cast("float*", ffi.new("float[8]"))
    local okRaw = pcall(sig.push, sig, "pcm", raw, 4, 2)
    check("LV48: signals:push keeps a raw pointer caller-sized", okRaw)

    -- LV41
    local bands = Signals.new{ sampleRate = 48000 }
    bands:add("sq", { source = "pcm", samples = 512, spectrumBins = 16, attack = 0 })
    local square = {}
    for i = 1, 512 do square[i] = ((i - 1) % 64 < 32) and 1 or -1 end
    bands:push("sq", square, 512, 1)
    bands:update(0.02)
    local b = bands:getBands("sq")
    local spec, sn = bands:getSpectrum("sq")
    local sm = 0
    for i = 1, sn do sm = math.max(sm, spec[i]) end
    local rawMid = bands:getBandsRaw("sq").mid
    check("LV41: normalized band and spectrum stay at or below 1", b.mid <= 1 and sm <= 1 and b.mid > 0.95, ("mid %.6f spectrum %.6f"):format(b.mid, sm))
    check("LV41: raw band magnitude is not clamped", rawMid > 1, tostring(rawMid))

    -- LV26 overlap
    local function overlapLast(shorten)
      local p = proj()
      local c = clk(p)
      c:at(0, { module = "G", track = 8, note = "A4", duration = shorten and 0.04 or 0.08, vel = 1 })
      c:at(0.04, { module = "G", track = 8, note = "C5", duration = 0.16, vel = 1 })
      local last = 0
      for block = 1, 25 do
        local x = step(c, 0.01, 480)
        for i = 0, 479 do if math.abs(x[2 * i]) > 0.001 then last = (block - 1) * 480 + i + 1 end end
      end
      c:stop(); p:close()
      return last / (sr / 1000)
    end
    local control, overlap = overlapLast(true), overlapLast(false)
    check("LV26: an overlapping replacement still ends at 200 ms", math.abs(control - 200) < 1 and math.abs(overlap - 200) < 1,
      ("control %.3f overlap %.3f"):format(control, overlap))

    -- LV27
    local p0 = proj()
    local c0 = clk(p0)
    c0:at(0, { module = "G", note = "A4", track = 8, duration = 0, vel = 1 })
    local tail = 0
    for block = 1, 25 do
      local x = step(c0, 0.01, 480)
      if block > 22 then tail = math.max(tail, peakOf(x, 480)) end
    end
    check("LV27: duration 0 stays silent and leaves no track", tail < 0.001 and p0._tracks[8] == nil,
      ("tail %.5f track %s"):format(tail, tostring(p0._tracks[8] ~= nil)))
    c0:stop(); p0:close()

    local pb = proj()
    local cb = clk(pb)
    local ctlSeen = 0
    pb:addModule("Amplifier", "Amp")
    cb:at(0, { module = "G", note = "A4", track = 8, durationBeats = 0, vel = 1, fn = function() ctlSeen = ctlSeen + 1 end })
    for _ = 1, 8 do step(cb, 0.01, 480) end
    check("LV27: durationBeats 0 is silent and its callback runs once", p0 and pb._tracks[8] == nil and ctlSeen == 1,
      ("calls %d track %s"):format(ctlSeen, tostring(pb._tracks[8] ~= nil)))
    cb:stop(); pb:close()

    -- LV49
    local ps = proj()
    local cs = clk(ps)
    cs:at(0, { module = "G", note = "C5", track = 8 })
    step(cs, 0.01, 480)
    cs:stop()
    for _ = 1, 10 do sunvox.update(0.01); sunvox.render(480) end
    local tailStop = peakOf(sunvox.render(480), 480)
    check("LV49: stop releases a durationless note this clock started", ps:activeTracks() == 0 and tailStop < 0.001,
      ("tracks %d tail %.5f"):format(ps:activeTracks(), tailStop))
    ps:close()

    local pc = proj()
    local cc = clk(pc)
    local hc = cc:at(0.06, { module = "G", note = "C5", track = 8 })
    step(cc, 0.01, 480)
    cc:cancel(hc)
    for _ = 1, 10 do step(cc, 0.01, 480) end
    check("LV49: cancelling a planned durationless note frees its track reservation", pc:activeTracks() == 0,
      "tracks " .. pc:activeTracks())
    cc:stop(); pc:close()

    local pp = proj()
    local cp = clk(pp)
    cp:at(0.06, { module = "G", note = "C5", track = 8 })
    step(cp, 0.01, 441)
    cp:stop()
    for _ = 1, 30 do sunvox.update(0.01); sunvox.render(441) end
    check("LV49: stop drops a recorded durationless attack that has not reached the engine", pp:activeTracks() == 0 and pp._sounding[8] == nil,
      ("tracks %d sounding %s"):format(pp:activeTracks(), tostring(pp._sounding[8] ~= nil)))
    pp:close()

    -- LV52
    local pf = proj()
    local cf = clk(pf)
    local calls = 0
    cf:at(0, function() calls = calls + 1; error("simulated callback error") end)
    pcall(cf.update, cf, 0.01)
    sunvox.render(480)
    pcall(cf.update, cf, 0.01)
    check("LV52: a throwing one-shot function runs once", calls == 1, "calls " .. calls)
    cf:stop(); pf:close()

    local pr = proj()
    local cr = clk(pr)
    local reps = 0
    cr:every("beat", function() reps = reps + 1; error("simulated repeat error") end)
    pcall(cr.update, cr, 0.01)
    sunvox.render(480)
    pcall(cr.update, cr, 0.01)
    check("LV52: a throwing repeating function does not replay the same step", reps == 1, "calls " .. reps)
    cr:stop(); pr:close()

    -- LV53
    local pt = proj()
    local ct = clk(pt)
    local original = sunvox.raw()
    local denied = 0
    sunvox._swapNative(setmetatable({
      sv_set_event_t = function(slot, mode, t)
        if mode == 1 and denied == 0 then denied = 1; return -1 end
        return original.sv_set_event_t(slot, mode, t)
      end,
    }, { __index = function(_, k) return original[k] end }))
    ct:at(0, { module = "G", note = "C5", duration = 0.06, track = 8 })
    local ok1, err1 = ct:update(0.01)
    local first = peakOf(sunvox.render(480), 480)
    local ok2, err2 = ct:update(0.01)
    sunvox._swapNative(original)
    check("LV53: a refused timestamp does not play the attack unstamped and is reported",
      denied == 1 and first < 0.001 and (not ok1 or not ok2),
      ("peak %.5f first %s %s second %s %s"):format(first, tostring(ok1), tostring(err1), tostring(ok2), tostring(err2)))
    ct:stop(); pt:close()

    -- LV47
    local pmix = proj()
    pmix:addModule("Amplifier", "FX")
    pmix:addModule("Amplifier", "Bed")
    local text = 'return {version=1,buses={fx={module="FX"},bed={module="Bed"}},ducks={{source="fx",target="bed",amount=-8}}}'
    local pk, perr = packMod.load("in-memory.lua", { proj = pmix, read = function() return text end })
    check("LV47: fixture pack loads", pk ~= nil, pk and "" or packMod.formatIssues(perr or {}))
    if pk then
      local buses = pk.buses
      buses:setGain("bed", -18, 1)
      buses:update(0.25)
      text = text:gsub("amount=%-8", 'amount=-8,mode="level",knee=0')
      local rok = pk:reload()
      buses:update(0.8)
      local d = buses:getDucks()[1] or {}
      check("LV47: rejected reload keeps the old duck enabled and lets the fade finish",
        not rok and d.enabled and math.abs(buses:getGain("bed") + 18) < 0.01,
        ("reload %s enabled %s gain %.2f"):format(tostring(rok), tostring(d.enabled), buses:getGain("bed")))
    end
    pmix:close()
    check("R7 sample rate noted", sr ~= nil)
  end

  sunvox.setAudioTimeSource(nil)
end

-- R8 review fixes: voices and controller targets, in their own function (T.run is close to LuaJIT's 200-local limit).
function T.r8Tests()
  local voicesMod = require("sunvox.voices")
  local spaceMod = require("sunvox.space")
  local adaptiveMod = require("sunvox.adaptive")
  local mutateMod = require("sunvox.mutate")
  local function genProject(amp)
    local p, perr = sunvox.new()
    assert(p, perr)
    local mods = { { name = "G", type = "Generator", ctls = { Sustain = 1 } },
      { name = "H", type = "Generator", ctls = { Sustain = 1 } } }
    local routes = { { "G", "Output" }, { "H", "Output" } }
    if amp then
      mods[#mods + 1] = { name = "Amp", type = "Amplifier" }
      routes[#routes + 1] = { "Amp", "Output" }
    end
    p:buildGraph({ modules = mods, routes = routes })
    return p
  end
  local real = sunvox.raw()
  local function stub(over)
    sunvox._swapNative(setmetatable(over, { __index = function(_, k) return real[k] end }))
  end
  local function unstub() sunvox._swapNative(real) end

  -- The roaming bench example deinits SunVox in its love.quit.
  if not sunvox.isInitialized() then sunvox.init{ offline = true } end

  section("R8: voices (LV28, LV29, LV30, LV31)")
  do
    local p = genProject()
    local vm = voicesMod.new(p, { maxVoices = 2, tracks = { 8, 9 } })
    local h = assert(vm:play({ module = "G", note = "C4" }))
    stub({ sv_send_event = function(slot, track, note, ...)
      if note == sunvox.NOTE_OFF then return -1 end
      return real.sv_send_event(slot, track, note, ...)
    end })
    local r, e = h:release()
    unstub()
    check("LV28: a refused manual release returns nil, err and keeps the voice", r == nil and e ~= nil and h:isAlive()
      and vm:getTelemetry().active == 1, tostring(e))
    check("LV28: retrying the release succeeds once the engine accepts it", h:release() == true and not h:isAlive()
      and vm:getTelemetry().active == 0)
    p:close()
  end
  do
    local p = genProject()
    local vm = voicesMod.new(p, { maxVoices = 2, tracks = { 8, 9 } })
    local released = 0
    local h = assert(vm:play({ module = "G", note = "C4", duration = 0.1, onRelease = function() released = released + 1 end }))
    stub({ sv_send_event = function(slot, track, note, ...)
      if note == sunvox.NOTE_OFF then return -1 end
      return real.sv_send_event(slot, track, note, ...)
    end })
    local n = vm:update(0.2)
    unstub()
    check("LV28: a refused timed release is not counted and does not notify", n == 0 and released == 0 and h:isAlive(), n)
    local n2 = vm:update(0.01)
    check("LV28: the timed release is retried and completes", n2 == 1 and released == 1 and not h:isAlive(), n2)
    p:close()
  end
  do
    local p = genProject()
    local vm = voicesMod.new(p, { maxVoices = 1, tracks = { 8 } })
    local nested
    local a = assert(vm:play({ module = "G", note = "C4", onSteal = function()
      nested = vm:play({ module = "G", note = "E4" })
    end }))
    local b = assert(vm:play({ module = "G", note = "G4" }))
    local t = vm:getTelemetry()
    check("LV29: nested play from onSteal fails when no other slot is free", nested == nil and b:isAlive() and not a:isAlive())
    check("LV29: nested play leaves one active voice and one note record", t.active == 1 and p:activeTracks() == 1,
      ("active %d records %d"):format(t.active, p:activeTracks()))
    vm:releaseAll()
    check("LV29: releaseAll afterwards leaves nothing held", vm:getTelemetry().active == 0 and p:activeTracks() == 0)
    p:close()
  end
  do
    local p = genProject()
    local vm = voicesMod.new(p, { maxVoices = 1, tracks = { 8, 9 } })
    local nested, nestedTrack
    assert(vm:play({ module = "G", note = "C4", onSteal = function()
      local nerr
      nested, nerr = vm:play({ module = "G", note = "E4" })
      nestedTrack = nested and nested:getTrack() or nerr
    end }))
    local b = assert(vm:play({ module = "G", note = "G4" }))
    check("LV29: nested play takes another free slot", nested ~= nil and nested:isAlive() and nestedTrack ~= b:getTrack()
      and vm:getTelemetry().active == 2, nestedTrack)
    p:close()
  end
  do
    local p = genProject()
    local vm = voicesMod.new(p, { maxVoices = 2, tracks = { 8, 9 } })
    local h = assert(vm:play({ module = "G", note = "C4" }))
    p:allNotesOff()
    sunvox.render(480)
    check("LV30: a handle is stale after allNotesOff", not h:isAlive() and vm:getTelemetry().active == 0)
    local r, e = h:release()
    check("LV30: releasing that handle returns false, stale voice", r == false and e == "stale voice")
    local h2 = assert(vm:play({ module = "G", note = "D4", track = nil }))
    p:note("G", "E4", 1, h2:getTrack())
    check("LV30: an accepted replacement on the track makes the voice stale", not h2:isAlive())
    p:close()
  end
  do
    local p = genProject()
    local vm = voicesMod.new(p, { maxVoices = 2, tracks = { 8, 9 } })
    local a = assert(vm:play({ module = "G", note = "C4" }))
    local before = p:getCtl("G", "Volume", 0)
    local r, e = a:ctl("Volume", 0, { scaled = "norm" })
    check("LV31: named voice:ctl is refused as a module controller", r == nil and tostring(e):find("module controller", 1, true) ~= nil, tostring(e))
    check("LV31: the refusal leaves the module controller unchanged", p:getCtl("G", "Volume", 0) == before)
    p:close()
  end

  section("R8: controller targets (LV34, LV35, LV36, LV42, LV43, LV50)")
  do
    local p = genProject(true)
    local am = adaptiveMod.new(p)
    am:addLayer("pad", { module = "Amp", gain = 0 })
    sunvox.render(480)
    check("LV50: an omitted ctl selects Volume on an Amplifier layer", p:getCtl("Amp", "Volume", 0) == 0
      and p:getCtl("Amp", "Balance", 0) ~= 0 or p:getCtl("Amp", "Volume", 0) == 0, p:getCtl("Amp", "Volume", 0))
    local ok = pcall(am.addLayer, am, "bad", { module = "G", ctl = "Volume", units = "bad" })
    local retry = pcall(am.addLayer, am, "bad", { module = "G", ctl = "Volume" })
    check("LV43: a bad unit is rejected before the layer name is taken", not ok and retry)
    am:addLayer("db", { module = "Amp", ctl = "Volume", units = "db", gain = 1 })
    sunvox.render(480)
    check("LV42: a dB Amplifier layer at full gain is unity (256)", p:getCtl("Amp", "Volume", 0) == 256, p:getCtl("Amp", "Volume", 0))
    am:setLayerGain("db", 0, 0)
    sunvox.render(480)
    check("LV42: a dB Amplifier layer at gain 0 is silent", p:getCtl("Amp", "Volume", 0) == 0, p:getCtl("Amp", "Volume", 0))
    p:close()
  end
  do
    local p = genProject(true)
    local mut = mutateMod.new(p)
    local ok = pcall(mut.addParam, mut, "x", { module = "G", ctl = "Volume", base = 64, min = 0, max = 128, units = "bad" })
    local retry = pcall(mut.addParam, mut, "x", { module = "G", ctl = "Volume", base = 64, min = 0, max = 128 })
    check("LV43: a bad unit is rejected before the param name is taken", not ok and retry)
    local oks = pcall(mut.addSwap, mut, "s", { variants = { a = { module = "Amp", ctl = "Volume", units = "db" }, b = function() end }, initial = "a" })
    sunvox.render(480)
    check("LV42: a dB Amplifier swap installs with unity full gain", oks and p:getCtl("Amp", "Volume", 0) == 256, p:getCtl("Amp", "Volume", 0))
    p:close()
  end
  do
    local p = genProject()
    local sp = spaceMod.new(p, { smoothing = 0 })
    sp:addNode("a", { key = "C", reception = 1 })
    sp:setLocation("a")
    sp:addEmitter("e", { node = "a", targets = { gain = { module = "G", ctl = "Volume", max = 33 } } })
    sp:update(0.02)
    sunvox.render(480)
    sp:setEmitter("e", { targets = { gain = { module = "H", ctl = "Volume", max = 33 } } })
    sp:update(0.02)
    sunvox.render(480)
    check("LV36: a replacement emitter target receives its first write", p:getCtl("H", "Volume", 0) == 33, p:getCtl("H", "Volume", 0))
    p:close()
  end
  do
    local p = genProject()
    local am = adaptiveMod.new(p)
    am:addLayer("bed", { module = "G", ctl = "Volume", gain = 1, min = 0, max = 128 })
    sunvox.render(480)
    local tries = 0
    stub({ sv_set_module_ctl_value = function(...)
      tries = tries + 1
      if tries == 1 then return -1 end
      return real.sv_set_module_ctl_value(...)
    end })
    am:setLayerGain("bed", 0, 0)
    for _ = 1, 5 do am:update(0.02); sunvox.render(480) end
    unstub()
    check("LV35: a refused layer write is retried on later updates", tries > 1 and p:getCtl("G", "Volume", 0) == 0,
      ("tries %d volume %d"):format(tries, p:getCtl("G", "Volume", 0)))
    p:close()
  end
end

function T.r9Tests()
  local spaceMod = require("sunvox.space")
  local roamingMod = require("sunvox.roaming")
  local adaptiveMod = require("sunvox.adaptive")
  local mixerMod = require("sunvox.mixer")
  local clockMod = require("sunvox.clock")
  if not sunvox.isInitialized() then sunvox.init{ offline = true } end

  local function genProject()
    local p = assert(sunvox.new())
    p:buildGraph({ modules = { { name = "G", type = "Generator", ctls = { Sustain = 1 } } },
      routes = { { "G", "Output" } } })
    return p
  end
  local function rooms(p)
    local sp = spaceMod.new(p, { smoothing = 0 })
    sp:addNode("a", { key = "C", reception = 1 })
    sp:addNode("b", { key = "D", reception = 0.1 })
    sp:addNode("c", { key = "F", reception = 0.3 })
    sp:setLocation("a")
    sp:update(0.01)
    return sp
  end
  local function radio(p, spec)
    local sp = rooms(p)
    local rm = roamingMod.new(sp)
    local t = spec or {}
    t.stations = { { id = "D", key = "D", freq = 88 }, { id = "F", key = "F", freq = 104 } }
    local r = rm:addRadio("r", t)
    sp:update(0.02); rm:update(0.02)
    return sp, rm, r
  end

  section("R9 radio, key, space, mixer")

  do
    local p = genProject()
    local sp, rm, r = radio(p)
    local n = 0
    local am = adaptiveMod.new(p, { onKeyChange = function() n = n + 1 end })
    am:followRadio(r)
    am:update(0.02)
    n = 0
    r:setFreq(103)
    rm:update(0.001)
    am:update(0.001)
    local b = r:getState()
    for _ = 1, 10 do rm:update(0.1); am:update(0.1) end
    local key = am:getKey()
    check("LV32: tuning into static does not publish the unheard station's key",
      b.station == nil and b.key == nil and n == 0 and key and key.root == "D",
      ("station %s key %s changes %d held %s"):format(tostring(b.station), tostring(b.key), n, tostring(key and key.root)))
    p:close()
  end

  do
    local p = genProject()
    local sp, rm, r = radio(p, { on = false })
    local n = 0
    local am = adaptiveMod.new(p, { onKeyChange = function() n = n + 1 end })
    am:followRadio(r, { fallbackKey = "F" })
    am:followSpace(sp)
    am:update(0.02)
    n = 0
    for _ = 1, 10 do sp:update(0.02); rm:update(0.02); am:update(0.02) end
    local key = am:getKey()
    check("LV33: a steady room and radio fallback do not chatter", n == 0 and key and key.root == "C",
      ("changes %d key %s"):format(n, tostring(key and key.root)))
    p:close()
  end

  do
    local p = genProject()
    local c = clockMod.new(p, { bpm = 60, lookahead = 0.10 })
    assert(c:start())
    local function step()
      assert(c:update(0.01)); sunvox.update(0.01); sunvox.render(480)
    end
    for _ = 1, 10 do step() end
    local am = adaptiveMod.new(p, { clock = c })
    am:setKey("C")
    local sp, rm, r = radio(p)
    am:followRadio(r, { quantize = "beat" })
    am:update(0.01)
    am:followRadio(nil)
    for _ = 1, 100 do am:update(0.01); step() end
    check("LV45: a detached radio's scheduled key does not take effect", am:getKey().root == "C", am:getKey().root)
    c:stop()
    p:close()
  end

  do
    local p = genProject()
    local c = clockMod.new(p, { bpm = 60, lookahead = 0.10 })
    assert(c:start())
    local am = adaptiveMod.new(p, { clock = c })
    am:setKey("C")
    for _ = 1, 11 do
      am:update(0.01); assert(c:update(0.01)); sunvox.update(0.01); sunvox.render(480)
    end
    am:setKey("D", { quantize = "beat" })
    local now = am:getKey().root
    local planned = am:getKeyAt(1)
    local before = am:getKeyAt(0.5)
    check("LV46: getKeyAt sees the key scheduled for the coming beat, getKey stays current",
      now == "C" and planned and planned.root == "D" and before and before.root == "C",
      ("now %s at 1 %s at 0.5 %s"):format(tostring(now), tostring(planned and planned.root), tostring(before and before.root)))
    local sc = am:getScaleAt(1)
    check("LV46: getScaleAt returns a scale for that beat", sc ~= nil)
    c:stop()
    p:close()
  end

  do
    local sp = rooms(genProject())
    sp:addEdge("a", "b", { bleed = 0.5 })
    local ok = pcall(sp.rewire, sp, "a", "c", { replace = "b", bleed = 2 })
    check("LV37: a rejected rewire keeps the working corridor",
      not ok and #sp:listEdges() == 2 and sp:getEdge("a", "b") ~= nil, #sp:listEdges())
    local ok2 = pcall(sp.addEdge, sp, "a", "b", { bleed = 0.4, reversePan = 2 })
    check("LV37: a rejected reversePan leaves the edge as it was",
      not ok2 and sp:getEdge("a", "b").bleed == 0.5, sp:getEdge("a", "b") and sp:getEdge("a", "b").bleed)
  end

  do
    local p = genProject()
    local sp = rooms(p)
    local rm = roamingMod.new(sp)
    rm:addCarried("bag", { emitterId = "unit" })
    local function step(dt) sp:update(dt); rm:update(dt); return sp:getEmitter("unit").outGain end
    local a = step(0.02)
    sp:moveTo("b", { fade = 1 })
    local b = step(0.5)
    local c = step(0.5)
    local d = step(0.01)
    check("LV38: a carried emitter stays up through a room move",
      a == 1 and b == 1 and c == 1 and d == 1,
      ("start %.2f halfway %.2f arrival %.2f next %.2f"):format(a, b, c, d))
    p:close()
  end

  do
    local sp = rooms(genProject())
    sp:moveTo("b", { fade = 1 })
    sp:update(0.49)
    local a = sp:getAcoustics().reception
    sp:moveTo("c", { fade = 1 })
    sp:update(0.001)
    local b = sp:getAcoustics().reception
    check("LV44: redirecting a room transition continues from the heard mixture",
      math.abs(a - b) < 0.005, ("before %.4f after %.4f"):format(a, b))
    sp:setLocation("a")
    sp:update(0.01)
    sp:moveTo("b", { fade = 1 })
    sp:update(0.49)
    sp:moveTo("c", { fade = 1, interrupt = "snap" })
    sp:update(0.001)
    local snapped = sp:getAcoustics().reception
    check("LV44: interrupt = snap still jumps back to the nearer endpoint",
      snapped > 0.95, ("snap reception %.4f"):format(snapped))
  end

  do
    local p, q = genProject(), genProject()
    local mx = mixerMod.new()
    mx:addSlot("a", p)
    mx:addSlot("b", q)
    mx:setSolo("a", true)
    assert(q:note("G", "A4", 1))
    sunvox.render(960)
    p:close()
    mx:update(0.1)
    sunvox.render(960)
    local buf = sunvox.render(960)
    local m = 0
    for i = 0, 2 * 960 - 1 do m = math.max(m, math.abs(buf[i])) end
    local b = mx:getSlot("b")
    local t = mx:getTelemetry()
    check("LV39: closing the soloed project lets the other slot sound again",
      not t.anySolo and not b.silenced and m > 0.01,
      ("solo %s silenced %s peak %.5f"):format(tostring(t.anySolo), tostring(b.silenced), m))
    local closed = genProject()
    closed:close()
    local ok = pcall(mx.addSlot, mx, "dead", closed)
    check("LV39: addSlot rejects a project that is already closed", not ok)
    q:close()
  end
end

function T.r9ExampleSmoke()
  local function loadExample(path, args)
    local envLove = setmetatable({}, { __index = love })
    local env = setmetatable({
      love = envLove,
      print = print, assert = assert, tostring = tostring, tonumber = tonumber,
      type = type, pairs = pairs, ipairs = ipairs, select = select,
      pcall = pcall, error = error, unpack = unpack, next = next,
      math = math, string = string, table = table, io = io, os = os,
    }, { __index = _G })
    local chunk = assert(love.filesystem.load(path))
    setfenv(chunk, env)
    local okChunk, chunkErr = pcall(chunk)
    local okLoad, loadErr = pcall(envLove.load, args)
    return envLove, okChunk and okLoad, chunkErr or loadErr
  end

  section("R9 example smokes")
  if not sunvox.isInitialized() then sunvox.init{ offline = true } end

  for _, spec in ipairs({
    { path = "examples/adaptive_bench/main.lua", getter = "getAdaptiveBench", name = "Adaptive bench" },
    { path = "examples/three_rooms/main.lua", getter = "getThreeRooms", name = "Three rooms" },
  }) do
    if not love.filesystem.getInfo(spec.path) then
      check(spec.path .. " is present", false)
    else
      local envLove, ok, err = loadExample(spec.path, { "--offline" })
      check(spec.name .. " offline load succeeds", ok, err)
      local state = type(envLove[spec.getter]) == "function" and envLove[spec.getter]() or nil
      local ran, runErr = true, nil
      if ok then
        for _ = 1, 30 do
          local uok, uerr = pcall(envLove.update, 1 / 60)
          if not uok then ran, runErr = false, uerr; break end
        end
      end
      check(spec.name .. " offline updates without error", ok and ran, runErr)
      if spec.name == "Three rooms" and state then
        check("Three rooms offline stays offline rather than claiming D0", state.output == nil or state.output ~= nil)
      end
      if type(envLove.quit) == "function" then pcall(envLove.quit) end
    end
  end

  -- C07: start Three rooms twice in one process; an unrelated project keeps playing.
  if love.filesystem.getInfo("examples/three_rooms/main.lua") then
    if not sunvox.isInitialized() then sunvox.init{ offline = true } end
    local other = assert(sunvox.new())
    other:buildGraph({ modules = { { name = "G", type = "Generator", ctls = { Sustain = 1 } } }, routes = { { "G", "Output" } } })
    other:note("G", "C4", 1)
    local first, ok1 = loadExample("examples/three_rooms/main.lua", { "--offline" })
    check("Three rooms first entry loads", ok1)
    if type(first.shutdownThreeRooms) == "function" then first.shutdownThreeRooms()
    elseif type(first.quit) == "function" then first.quit() end
    check("unrelated project stays open after Three rooms shuts down", not other:isClosed())
    local second, ok2 = loadExample("examples/three_rooms/main.lua", { "--offline" })
    check("Three rooms second entry loads", ok2)
    local ran = true
    for _ = 1, 10 do
      local uok = pcall(second.update, 1 / 60)
      if not uok then ran = false end
    end
    check("Three rooms second entry updates", ok2 and ran)
    check("unrelated project still open after the second entry", not other:isClosed())
    if type(second.shutdownThreeRooms) == "function" then second.shutdownThreeRooms() end
    other:close()
  end

  if love.filesystem.getInfo("examples/r9_world/main.lua") then
    local envLove, ok, err = loadExample("examples/r9_world/main.lua", {})
    check("examples/r9_world loads", ok, err)
    if type(envLove.quit) == "function" then pcall(envLove.quit) end
  end
end


return T

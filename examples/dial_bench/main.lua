-- Dial bench: human units (sunvox.units) and snapshots (sunvox.snapshot).
-- From the repo root:  love examples/dial_bench
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
-- Left/Right cutoff -/+ 2^(1/6) (Hz), Up/Down volume +/- 1 dB, [ / ] pitch -/+ 1 semitone,
-- , / . reverb wet -/+ 5 pct. Shift+1..4 store a snapshot, 1..4 recall it with a 2-second morph,
-- B toggles a 50% blend of slots 1 and 2, S saves slot 1 as text, L loads it back. Esc quits.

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
local units = requireLib("sunvox.units")
local snapshot = requireLib("sunvox.snapshot")

local SAVE_FILE = "dial_bench_slot1.txt"
local MORPH = 2
local proj, clock, offline, status
local sampleAcc = 0
local dials = {
  { label = "Cutoff", module = "Filter", ctl = "Freq", unit = "hz", value = 2000, step = 2 ^ (1 / 6), mul = true, lo = 100, hi = 16000 },
  { label = "Volume", module = "Amp", ctl = "Volume", unit = "db", value = 0, step = 1, lo = -24, hi = 12 },
  { label = "Pitch", module = "Pitch", ctl = "Pitch", unit = "semitones", value = 0, step = 1, lo = -12, hi = 12 },
  { label = "Reverb wet", module = "Verb", ctl = "Wet", unit = "pct", value = 15, step = 5, lo = 0, hi = 100 },
}
local slots = {}
local morph = nil            -- { t = seconds elapsed, from = label }
local blendOn = false
local message = ""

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

local function applyDial(d)
  local ok, err = units.setCtl(proj, d.module, d.ctl, d.value, d.unit)
  if not ok and err then message = err end
end

local function nudge(i, dir)
  local d = dials[i]
  if d.mul then d.value = d.value * d.step ^ dir else d.value = d.value + d.step * dir end
  d.value = math.max(d.lo, math.min(d.hi, d.value))
  if d.mul then d.value = math.floor(d.value + 0.5) end
  applyDial(d)
end

local function recall(snap, label)
  local ok, res = snapshot.restore(proj, snap, { seconds = MORPH })
  if not ok then message = tostring(res) end
  morph = { t = 0, label = label }
end

-- After a recall or blend the dials follow what the snapshot wrote.
local function syncDials()
  for _, d in ipairs(dials) do
    local v = units.getCtl(proj, d.module, d.ctl, d.unit)
    if v == v and v ~= -math.huge then d.value = d.mul and math.floor(v + 0.5) or math.floor(v * 100 + 0.5) / 100 end
  end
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
      { name = "Pad", type = "Analog generator", ctls = { Volume = { 90, scaled = "real" }, Attack = { 20, scaled = "real" },
        Release = { 60, scaled = "real" } } },
      { name = "Filter", type = "Filter Pro" },
      { name = "Pitch", type = "Pitch shifter" },
      { name = "Amp", type = "Amplifier" },
      { name = "Verb", type = "Reverb", ctls = { Dry = { 256, scaled = "real" } } },
    },
    routes = { { "Pad", "Filter" }, { "Filter", "Pitch" }, { "Pitch", "Amp" }, { "Amp", "Verb" }, { "Verb", "Output" } },
  })
  for _, d in ipairs(dials) do applyDial(d) end
  local scale = music.newScale("C3", "minor")
  clock = assert(clockMod.new(proj, { bpm = 60, lpb = 4, beatsPerBar = 4, lookahead = 0.1 }))
  local bar = 0
  local held = {}
  local nextBar = 0
  local function chord()
    local beat = nextBar
    nextBar = nextBar + 4
    for _, n in ipairs(held) do proj:noteOff("Pad", n) end
    held = {}
    local degree = ({ 1, 6, 3, 7 })[bar % 4 + 1]
    bar = bar + 1
    for _, n in ipairs(scale:getChord(degree)) do
      proj:note("Pad", n, 0.5)
      held[#held + 1] = n
    end
    clock:at(beat + 4, chord)
  end
  clock:at(0, chord)
  clock:start()
  status = status or (offline and "offline" or "real-time")
end

function love.update(dt)
  if not clock then return end
  if dt ~= dt or dt < 0 then dt = 0 end
  clock:update(dt)
  sunvox.update(dt)
  if morph then
    morph.t = morph.t + dt
    if morph.t >= MORPH then morph = nil; syncDials() end
  end
  if offline then
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 44100)
    local n = math.floor(sampleAcc)
    sampleAcc = sampleAcc - n
    n = math.min(n, 44100 * 10)
    if n > 0 then sunvox.render(n) end
  end
end

function love.keypressed(key, scancode, isrepeat)
  if not proj then return end
  local shift = love.keyboard.isDown("lshift", "rshift")
  if key == "left" then nudge(1, -1)
  elseif key == "right" then nudge(1, 1)
  elseif key == "up" then nudge(2, 1)
  elseif key == "down" then nudge(2, -1)
  elseif key == "[" then nudge(3, -1)
  elseif key == "]" then nudge(3, 1)
  elseif key == "," then nudge(4, -1)
  elseif key == "." then nudge(4, 1)
  elseif key:match("^[1-4]$") then
    local n = tonumber(key)
    blendOn = false
    if shift then
      local snap, err = snapshot.capture(proj)
      if snap then slots[n] = snap; message = "stored slot " .. n else message = tostring(err) end
    elseif slots[n] then
      recall(slots[n], "slot " .. n)
    else
      message = "slot " .. n .. " is empty (Shift+" .. n .. " stores it)"
    end
  elseif key == "b" then
    if slots[1] and slots[2] then
      blendOn = not blendOn
      recall(blendOn and snapshot.blend(slots[1], slots[2], 0.5) or slots[1], blendOn and "50% blend of 1 and 2" or "slot 1")
    else
      message = "B needs slots 1 and 2"
    end
  elseif key == "s" then
    if slots[1] then
      local ok, err = love.filesystem.write(SAVE_FILE, snapshot.toString(slots[1]))
      message = ok and ("saved slot 1 to " .. love.filesystem.getSaveDirectory() .. "/" .. SAVE_FILE) or tostring(err)
    else
      message = "slot 1 is empty"
    end
  elseif key == "l" then
    local text = love.filesystem.read(SAVE_FILE)
    if not text then message = "no saved file yet (S saves slot 1)" return end
    local snap, err = snapshot.fromString(text)
    if not snap then message = tostring(err) return end
    slots[1] = snap
    recall(snap, "loaded slot 1")
  elseif key == "escape" then
    love.event.quit()
  end
end

local function unitText(d)
  local v = units.getCtl(proj, d.module, d.ctl, d.unit)
  if d.unit == "hz" then return ("%d Hz"):format(math.floor(v + 0.5)) end
  if d.unit == "db" then return v == -math.huge and "-inf dB" or ("%+.1f dB"):format(v) end
  if d.unit == "semitones" then return ("%+.1f st"):format(v) end
  return ("%d%%"):format(math.floor(v + 0.5))
end

function love.draw()
  love.graphics.clear(0.08, 0.08, 0.1)
  if not proj then
    love.graphics.setColor(1, 0.4, 0.4)
    love.graphics.printf(tostring(status), 24, 80, 752)
    return
  end
  love.graphics.setColor(0.95, 0.95, 0.97)
  love.graphics.print("Dial bench   units and snapshots", 24, 20)
  for i, d in ipairs(dials) do
    local y = 60 + (i - 1) * 44
    love.graphics.setColor(0.85, 0.86, 0.9)
    love.graphics.print(("%s (%s/%s)"):format(d.label, d.module, d.ctl), 24, y)
    love.graphics.setColor(1, 0.85, 0.4)
    love.graphics.print(unitText(d), 260, y)
    love.graphics.setColor(0.6, 0.62, 0.7)
    love.graphics.print("real " .. tostring(proj:getCtl(d.module, d.ctl, 0)), 400, y)
  end
  love.graphics.setColor(0.85, 0.86, 0.9)
  local s = {}
  for n = 1, 4 do s[#s + 1] = n .. (slots[n] and ": stored" or ": empty") end
  love.graphics.print("Slots   " .. table.concat(s, "    "), 24, 250)
  if morph then
    local p = math.min(1, morph.t / MORPH)
    love.graphics.print(("Morph to %s"):format(morph.label), 24, 280)
    love.graphics.rectangle("line", 260, 282, 300, 14)
    love.graphics.rectangle("fill", 260, 282, 300 * p, 14)
  else
    love.graphics.print("Morph   idle", 24, 280)
  end
  love.graphics.setColor(0.7, 0.72, 0.78)
  love.graphics.printf("Left/Right: cutoff    Up/Down: volume    [ / ]: pitch    , / .: reverb wet    Shift+1..4: store    1..4: recall (2 s morph)    B: 50% blend    S/L: save/load slot 1    Esc: quit    "
    .. tostring(status), 24, 320, 752)
  if message ~= "" then
    love.graphics.setColor(1, 0.6, 0.4)
    love.graphics.printf(message, 24, 380, 752)
  end
  sunvox.drawCredit(24, 470, 752)
end

function love.quit()
  if clock then clock:stop() end
  sunvox.deinit()
end

-- For the headless smoke test.
function love.getSlots() return slots end

io.stdout:setvbuf("no")
-- love_sunvox demo: clickable regions driving a SunVox project through sunvox.lua.
--   NOTES        click a key  -> one-off note on LEAD (auto track, auto note-off)
--   DISTORTION   click        -> DIST.Power swells up and falls back (ctlPulse)
--   FILTER       drag         -> FILTER.Freq follows the mouse, smoothed (ctlRamp)
--   RADIO        click POWER, drag the dial -> "Tuning" of the 13-station wireless set MetaModule (slot 2)
-- Run:  love .            options: --offline (no audio device, silent but live)  --radio file.sunvox
--       love . --test     headless test suite (tools/run_tests.sh)      love . --shot out.png   scripted screenshot
local sunvox = require("sunvox")

local args = {}
local W, H = 960, 600
local SCALE = { "C5", "D5", "E5", "G5", "A5", "C6", "D6", "E6" }
local R = {
  keys   = { x = 40,  y = 112, w = 520, h = 150 },
  dist   = { x = 600, y = 112, w = 320, h = 150 },
  filter = { x = 40,  y = 312, w = 520, h = 78 },
  log    = { x = 600, y = 312, w = 320, h = 78 },
  power  = { x = 40,  y = 452, w = 110, h = 74 },
  dial   = { x = 170, y = 452, w = 750, h = 74 },
}
local fonts, song, radio
local offlineMode, status = false, ""
local flash, logLines = {}, {}
local radioOn, radioMix, tuning, dragging = false, 0, 0.5, nil
local shot, shotT, shotStep = nil, 0, 1
local function inside(r, x, y) return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h end
local function log(...)
  local t = {}; for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
  table.insert(logLines, 1, table.concat(t, " ")); logLines[7] = nil
end

-- ---------------------------------------------------------------------------------------------------------------
local function setupEvents()
  -- the declarative form: a click name -> notes and controller moves, checked against the project when defined
  song:define("key", {
    module = "LEAD",
    { note = function(_, idx) return SCALE[idx] end, vel = 0.9, duration = 0.35 },
  })
  song:define("distort", {
    { module = "DIST", ctl = "Power", to = 31000, ramp = 0.25, back = 1.6, curve = "smooth" },
    { module = "DIST", ctl = "Volume", value = 8000, scaled = 1 },
    { note = "C3", module = "LEAD", vel = 1, duration = 0.6 },
  })
  -- the free-form version: a plain callback
  song:on("filter", function(p, x01) p:ctlRamp("FILTER", "Freq", x01 * 32768, 0.06, "out") end)
  song:on("key", function(_, idx) flash[idx] = 1 end)
  song:on("distort", function() flash.dist = 1 end)
end

local function powerRadio(on)
  radioOn = on
  if radio then log("radio", on and "ON (volume up)" or "OFF (just muted, it keeps running)") end
end

local function tune(x01)
  tuning = math.max(0, math.min(1, x01))
  if radio then radio:ctlRamp("WIRELESS SET", "Tuning", tuning * 32768, 0.35, "smooth") end   -- a little dial inertia
end

local function press(x, y)
  if inside(R.keys, x, y) then
    local idx = math.floor((x - R.keys.x) / (R.keys.w / #SCALE)) + 1
    log("key", idx, SCALE[idx]); song:trigger("key", idx)
  elseif inside(R.dist, x, y) then
    log("distort"); song:trigger("distort")
  elseif inside(R.filter, x, y) then
    dragging = "filter"; song:trigger("filter", (x - R.filter.x) / R.filter.w)
  elseif radio and inside(R.power, x, y) then
    powerRadio(not radioOn)
  elseif radio and inside(R.dial, x, y) then
    dragging = "dial"; tune((x - R.dial.x) / R.dial.w)
  end
end
local function drag(x)
  if dragging == "filter" then song:trigger("filter", math.max(0, math.min(1, (x - R.filter.x) / R.filter.w)))
  elseif dragging == "dial" then tune((x - R.dial.x) / R.dial.w) end
end

-- ---------------------------------------------------------------------------------------------------------------
function love.load(a)
  args = {}
  for i, v in ipairs(a or {}) do args[v] = a[i + 1] or true end
  if args["--test"] then
    local ok, res = xpcall(function() return require("tests.selftest").run({}) end, debug.traceback)
    if not ok then print(res); love.event.quit(2) else love.event.quit(res == 0 and 0 or 1) end
    return
  end
  shot = args["--shot"]
  fonts = { s = love.graphics.newFont(12), m = love.graphics.newFont(15), l = love.graphics.newFont(26) }
  love.graphics.setBackgroundColor(0.09, 0.09, 0.11)

  local ok, err
  if not (args["--offline"] or shot) then ok, err = sunvox.init{ freq = 44100 } end
  if not ok then
    ok, err = sunvox.init{ offline = true }
    offlineMode = true
    status = (args["--offline"] or shot) and "offline mode (no audio device: silent, but everything is live)"
      or ("no audio device, running offline: " .. tostring(err):sub(1, 60))
  end
  if not ok then status = "SunVox failed to start: " .. tostring(err); print(status); return end
  song = assert(sunvox.load("assets/demo.sunvox"))
  song:setAutostop(false); song:playFromBeginning()
  setupEvents()
  local rp = type(args["--radio"]) == "string" and args["--radio"] or "assets/radio/wireless_set13_am.sunvox"
  radio = sunvox.load(rp)
  if radio then radio:setAutostop(false); radio:volume(0); radio:playFromBeginning(); tune(0.5) end
  print("SunVox " .. sunvox.getVersion() .. " via " .. tostring(sunvox.libraryPath()) .. (offlineMode and "  [offline]" or ""))
  if shot then love.graphics.setFont(fonts.m) end
end

function love.update(dt)
  if not song then return end
  if shot then dt = 1 / 60 end
  -- demo scripting for the screenshot: the same handlers a mouse would call
  if shot then
    shotT = shotT + dt
    local script = {
      { 0.05, function() press(R.power.x + 20, R.power.y + 20) end },
      { 0.10, function() press(R.dial.x + R.dial.w * 0.38, R.dial.y + 30); dragging = nil end },
      { 0.50, function() press(R.filter.x + R.filter.w * 0.28, R.filter.y + 30); dragging = nil end },
      { 0.90, function() press(R.dist.x + 100, R.dist.y + 60) end },
      { 1.05, function() press(R.keys.x + R.keys.w * 0.44, R.keys.y + 40) end },
    }
    while script[shotStep] and shotT >= script[shotStep][1] do script[shotStep][2](); shotStep = shotStep + 1 end
  end
  sunvox.update(dt)                                    -- advances ramps, timers, auto note-offs
  -- radio on/off = a fade of the radio project's volume; its clock keeps running while "off"
  local target = radioOn and 1 or 0
  radioMix = radioMix + (target - radioMix) * math.min(1, dt * 6)
  if radio then radio:volume(radioMix); song:volume(1 - 0.7 * radioMix) end
  if offlineMode then sunvox.render(math.min(4096, math.floor(dt * 44100))) end   -- no device: pull the audio ourselves
  for k, v in pairs(flash) do flash[k] = v > 0.01 and v - dt * 3 or nil end
end

-- ---------------------------------------------------------------------------------------------------------------
local function panel(r, title, sub)
  love.graphics.setColor(0.15, 0.15, 0.19); love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 8, 8)
  love.graphics.setColor(0.32, 0.32, 0.40); love.graphics.rectangle("line", r.x, r.y, r.w, r.h, 8, 8)
  love.graphics.setFont(fonts.m); love.graphics.setColor(0.95, 0.85, 0.55); love.graphics.print(title, r.x, r.y - 42)
  love.graphics.setFont(fonts.s); love.graphics.setColor(0.60, 0.62, 0.70); love.graphics.print(sub, r.x, r.y - 22)
end
local function bar(x, y, w, h, v, col)
  love.graphics.setColor(0.05, 0.05, 0.07); love.graphics.rectangle("fill", x, y, w, h, 3, 3)
  love.graphics.setColor(col[1], col[2], col[3]); love.graphics.rectangle("fill", x, y, w * math.max(0, math.min(1, v)), h, 3, 3)
end

function love.draw()
  love.graphics.setFont(fonts.l); love.graphics.setColor(0.96, 0.96, 0.98); love.graphics.print("love_sunvox", 40, 18)
  love.graphics.setFont(fonts.s); love.graphics.setColor(0.6, 0.62, 0.7)
  love.graphics.print("SunVox " .. (sunvox.isInitialized() and sunvox.getVersion() or "?") .. " engine in-process, no MIDI, no OSC.  " ..
    (status ~= "" and status or "real-time audio"), 42, 54)
  if not song then
    love.graphics.setColor(1, 0.4, 0.4); love.graphics.printf(status, 40, 140, 880); return
  end

  panel(R.keys, "NOTES", "click a key: proj:note('LEAD', note, vel, nil, 0.35)   auto track + auto note-off")
  local kw = R.keys.w / #SCALE
  for i, n in ipairs(SCALE) do
    local f = flash[i] or 0
    love.graphics.setColor(0.28 + 0.65 * f, 0.30 + 0.5 * f, 0.38 + 0.1 * f)
    love.graphics.rectangle("fill", R.keys.x + (i - 1) * kw + 4, R.keys.y + 8, kw - 8, R.keys.h - 16, 6, 6)
    love.graphics.setColor(0.08, 0.08, 0.1); love.graphics.setFont(fonts.m)
    love.graphics.printf(n, R.keys.x + (i - 1) * kw, R.keys.y + R.keys.h - 40, kw, "center")
  end

  panel(R.dist, "DISTORTION", "click: proj:ctlPulse('DIST','Power', peak, rise, fall)")
  local pw = song:getCtl("DIST", "Power", 1) / 32768
  local f = flash.dist or 0
  love.graphics.setColor(0.35 + 0.6 * f, 0.15 + 0.1 * f, 0.15); love.graphics.rectangle("fill", R.dist.x + 8, R.dist.y + 8, R.dist.w - 16, R.dist.h - 56, 6, 6)
  love.graphics.setColor(1, 1, 1, 0.9); love.graphics.setFont(fonts.l); love.graphics.printf("CRUNCH", R.dist.x, R.dist.y + 36, R.dist.w, "center")
  bar(R.dist.x + 12, R.dist.y + R.dist.h - 34, R.dist.w - 24, 16, pw, { 1.0, 0.45, 0.2 })
  love.graphics.setFont(fonts.s); love.graphics.setColor(0.8, 0.8, 0.85)
  love.graphics.print(("DIST.Power = %d / 32768"):format(song:getCtl("DIST", "Power", 1)), R.dist.x + 12, R.dist.y + R.dist.h - 52)

  panel(R.filter, "FILTER", "drag: song:trigger('filter', x)  ->  proj:ctlRamp('FILTER','Freq', x*32768, 0.06, 'out')")
  local fv = song:getCtl("FILTER", "Freq", 1) / 32768
  bar(R.filter.x + 12, R.filter.y + 20, R.filter.w - 24, 30, fv, { 0.35, 0.75, 0.95 })
  love.graphics.setFont(fonts.s); love.graphics.setColor(0.8, 0.8, 0.85)
  love.graphics.print(("FILTER.Freq = %d Hz   (scaled %d)"):format(song:getCtl("FILTER", "Freq", 2), song:getCtl("FILTER", "Freq", 1)), R.filter.x + 12, R.filter.y + 56)

  panel(R.log, "EVENTS", "what the clicks triggered")
  love.graphics.setFont(fonts.s); love.graphics.setColor(0.75, 0.9, 0.75)
  for i = 1, 5 do if logLines[i] then love.graphics.print(logLines[i], R.log.x + 10, R.log.y + 6 + (i - 1) * 14) end end

  if radio then
    love.graphics.setFont(fonts.m); love.graphics.setColor(0.95, 0.85, 0.55); love.graphics.print("RADIO", 40, 408)
    love.graphics.setFont(fonts.s); love.graphics.setColor(0.6, 0.62, 0.7)
    love.graphics.print("second project in slot " .. radio.slot .. ": 13-station AM 'wireless set' MetaModule; POWER only mutes (the stations keep running); drag the dial -> Tuning", 40, 430)
    love.graphics.setColor(radioOn and 0.55 or 0.2, radioOn and 0.5 or 0.2, radioOn and 0.2 or 0.22)
    love.graphics.rectangle("fill", R.power.x, R.power.y, R.power.w, R.power.h, 8, 8)
    love.graphics.setFont(fonts.m); love.graphics.setColor(0.05, 0.05, 0.05)
    love.graphics.printf(radioOn and "POWER\nON" or "POWER\noff", R.power.x, R.power.y + 18, R.power.w, "center")
    love.graphics.setColor(0.13, 0.12, 0.10); love.graphics.rectangle("fill", R.dial.x, R.dial.y, R.dial.w, R.dial.h, 8, 8)
    love.graphics.setColor(0.5, 0.42, 0.25)
    for i = 0, 40 do
      local x = R.dial.x + 16 + i * (R.dial.w - 32) / 40
      love.graphics.line(x, R.dial.y + 10, x, R.dial.y + (i % 5 == 0 and 34 or 24))
    end
    local cur = radio:getCtl("WIRELESS SET", "Tuning", 1) / 32768
    local nx = R.dial.x + 16 + cur * (R.dial.w - 32)
    love.graphics.setColor(radioOn and 1 or 0.5, radioOn and 0.3 or 0.2, 0.2); love.graphics.setLineWidth(3)
    love.graphics.line(nx, R.dial.y + 6, nx, R.dial.y + R.dial.h - 16); love.graphics.setLineWidth(1)
    love.graphics.setFont(fonts.s); love.graphics.setColor(0.8, 0.75, 0.6)
    love.graphics.print(("Tuning (ctl index 5, the SunVox app shows 6) = %d"):format(radio:getCtl("WIRELESS SET", "Tuning", 1)), R.dial.x + 12, R.dial.y + R.dial.h - 18)
  end
  love.graphics.setFont(fonts.s); love.graphics.setColor(0.55, 0.57, 0.65)
  sunvox.drawCredit(40, H - 40, 880, "left")

  if shot and shotT > 1.17 and not love.graphics._shotTaken then
    love.graphics._shotTaken = true
    love.graphics.captureScreenshot(function(img) img:encode("png", shot); print("screenshot -> " .. love.filesystem.getSaveDirectory() .. "/" .. shot); love.event.quit(0) end)
  end
end

function love.mousepressed(x, y, b) if b == 1 and song then press(x, y) end end
function love.mousemoved(x) if dragging then drag(x) end end
function love.mousereleased() dragging = nil end
function love.keypressed(k)
  if k == "escape" then love.event.quit() end
  if k == "space" and radio then powerRadio(not radioOn) end
  if k == "d" and song then print(song:dump()); if radio then print(radio:dump()) end end
end
function love.quit() sunvox.deinit() end

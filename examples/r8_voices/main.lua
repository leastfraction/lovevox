-- R8 voices and controllers.
-- From the repo root:  love examples/r8_voices
-- Runs offline, so no audio device is needed. Esc quits.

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
local Voices = requireLib("sunvox.voices")
local Adaptive = requireLib("sunvox.adaptive")

local lines = {}
local function say(fmt, ...)
  lines[#lines + 1] = select("#", ...) > 0 and fmt:format(...) or fmt
  print(lines[#lines])
end

local function libPath()
  local plat = sunvox.platform()
  if not plat then return nil end
  local rel = "libs/" .. plat.rel
  local base = love.filesystem.getSourceBaseDirectory() or ""
  for _, pth in ipairs({ base .. "/../" .. rel, base .. "/" .. rel, rel }) do
    local f = io.open(pth, "rb")
    if f then f:close(); return pth end
  end
end

function love.load()
  assert(sunvox.init{ offline = true, libpath = libPath() })
  local p = sunvox.new()
  p:buildGraph({ modules = {
      { name = "G", type = "Generator", ctls = { Sustain = 1 } },
      { name = "Amp", type = "Amplifier" },
    }, routes = { { "G", "Output" }, { "Amp", "Output" } } })

  local vm = Voices.new(p, { maxVoices = 1, tracks = { 8, 9 } })
  local nested
  local a = vm:play({ module = "G", note = "C4", onSteal = function()
    nested = vm:play({ module = "G", note = "E4" })
  end })
  local b = vm:play({ module = "G", note = "G4" })
  say("steal: nested play took track %s, stolen voice alive %s, new voice on track %s",
    nested and tostring(nested:getTrack()) or "none", tostring(a:isAlive()), tostring(b:getTrack()))

  local ok, err = b:ctl("Volume", 0, { scaled = "norm" })
  say("named voice:ctl refused: %s", tostring(ok == nil))
  say("  %s", tostring(err))

  p:allNotesOff()
  vm:update(0)
  say("after allNotesOff, remaining handles alive: %s", tostring(b:isAlive() or (nested and nested:isAlive()) or false))

  local am = Adaptive.new(p)
  am:addLayer("pad", { module = "Amp", units = "db", gain = 1 })
  sunvox.render(480)
  say("Amplifier layer, ctl omitted, dB, gain 1: Volume %d (256 is unity)", p:getCtl("Amp", "Volume", 0))
  am:setLayerGain("pad", 0, 0)
  sunvox.render(480)
  say("same layer at gain 0: Volume %d", p:getCtl("Amp", "Volume", 0))
  p:close()
  if os.getenv("R8_AUTOQUIT") then love.event.quit() end
end

function love.draw()
  love.graphics.print("R8 voices and controllers", 24, 20)
  for i, line in ipairs(lines) do
    love.graphics.printf(line, 24, 52 + (i - 1) * 36, 712)
  end
end

function love.keypressed(k)
  if k == "escape" then love.event.quit() end
end

function love.quit()
  sunvox.deinit()
end

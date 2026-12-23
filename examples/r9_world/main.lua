-- R9 radio, key, space and mixer.
-- From the repo root:  love examples/r9_world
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
local spaceMod = requireLib("sunvox.space")
local roamingMod = requireLib("sunvox.roaming")
local adaptiveMod = requireLib("sunvox.adaptive")
local mixerMod = requireLib("sunvox.mixer")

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

local function genProject()
  local p = assert(sunvox.new())
  p:buildGraph({ modules = { { name = "G", type = "Generator", ctls = { Sustain = 1 } } },
    routes = { { "G", "Output" } } })
  return p
end

local function rooms()
  local p = genProject()
  local sp = spaceMod.new(p, { smoothing = 0 })
  sp:addNode("a", { key = "C", reception = 1 })
  sp:addNode("b", { key = "D", reception = 0.1 })
  sp:addNode("c", { key = "F", reception = 0.3 })
  sp:setLocation("a")
  sp:update(0.01)
  return p, sp
end

function love.load()
  assert(sunvox.init{ offline = true, libpath = libPath() })

  local p, sp = rooms()
  local rm = roamingMod.new(sp)
  local r = rm:addRadio("r", { stations = { { id = "D", key = "D", freq = 88 }, { id = "F", key = "F", freq = 104 } } })
  sp:update(0.02); rm:update(0.02)
  local am = adaptiveMod.new(p)
  am:followRadio(r)
  am:update(0.02)
  r:setFreq(103)
  rm:update(0.001)
  am:update(0.001)
  local st = r:getState()
  say("detuned into static: station %s, radio key %s, music key %s",
    tostring(st.station), tostring(st.key), tostring(am:getKey() and am:getKey().root))

  sp:moveTo("b", { fade = 1 })
  sp:update(0.49)
  local before = sp:getAcoustics().reception
  sp:moveTo("c", { fade = 1 })
  sp:update(0.001)
  say("redirect continues from the heard mixture: %.4f then %.4f", before, sp:getAcoustics().reception)
  p:close()

  local a, b = genProject(), genProject()
  local mx = mixerMod.new()
  mx:addSlot("a", a)
  mx:addSlot("b", b)
  mx:setSolo("a", true)
  a:close()
  mx:update(0.1)
  local slot = mx:getSlot("b")
  say("soloed project closed: any solo %s, other slot silenced %s",
    tostring(mx:getTelemetry().anySolo), tostring(slot.silenced))
  b:close()

  if os.getenv("R9_AUTOQUIT") then love.event.quit() end
end

function love.draw()
  love.graphics.print("R9 radio, key, space and mixer", 24, 20)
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

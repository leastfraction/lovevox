-- Macro bench (D1): world dials with sunvox.macros.
-- From the repo root:  love examples/macro_bench
-- Add --offline when the machine has no audio device (audio is rendered and discarded).
--
-- Two world dials, tension and drift, drive a SunVox pad (filter cutoff in Hz, resonance, distortion, reverb wet)
-- and a LÖVE shader on screen (tint, warp, flash). A tempo-synced LFO (one cycle per bar) wobbles drift,
-- and Space triggers an envelope that swells the filter and flashes the shader.
--
-- Keys / mouse:
--   Left / Right   tension -/+ 0.05          Up / Down   drift -/+ 0.05       (or drag either slider)
--   Space          trigger the swell envelope
--   1 / 2          scene presets (calm / storm) over 1.5 s, through setValues
--   Tab            select the dial that Left/Right changes        L   toggle the synced LFO
--   Esc            quit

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
local macrosMod = requireLib("sunvox.macros")

local proj, clock, macros, shader, wobble, swell, offline, status
local sampleAcc = 0
local selected = "tension"
local message = ""
local dragging = nil
local SCENES = {
  calm  = { tension = 0.1, drift = 0.2 },
  storm = { tension = 0.9, drift = 0.75 },
}
local SLIDERS = {
  tension = { x = 40, y = 400, w = 330 },
  drift   = { x = 430, y = 400, w = 330 },
}

local SHADER = [[
extern number tension;
extern number drift;
extern number flash;
extern number time;
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
  vec2 p = uv + 0.04 * drift * vec2(sin(uv.y * 18.0 + time * 0.7), cos(uv.x * 14.0 + time * 0.5));
  float bands = 0.5 + 0.5 * sin((p.y * 6.0 + p.x * 2.0) * 3.14159 + time * 0.3);
  vec3 calm = mix(vec3(0.08, 0.12, 0.24), vec3(0.16, 0.30, 0.42), bands);
  vec3 storm = mix(vec3(0.30, 0.06, 0.08), vec3(0.62, 0.26, 0.10), bands);
  vec3 c = mix(calm, storm, tension);
  c += flash * vec3(0.8, 0.75, 0.6);
  return vec4(c, 1.0) * color;
}
]]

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
  if not ok then status = tostring(err); return end

  proj = assert(sunvox.new())
  proj:buildGraph({
    modules = {
      { name = "Pad", type = "Analog generator", ctls = { Volume = { 80, scaled = "real" }, Attack = { 60, scaled = "real" },
        Release = { 120, scaled = "real" } } },
      { name = "Filter", type = "Filter Pro" },
      { name = "Grit", type = "Distortion" },
      { name = "Verb", type = "Reverb", ctls = { Dry = { 256, scaled = "real" } } },
    },
    routes = { { "Pad", "Filter" }, { "Filter", "Grit" }, { "Grit", "Verb" }, { "Verb", "Output" } },
  })

  clock = assert(clockMod.new(proj, { bpm = 66, lpb = 4, beatsPerBar = 4, lookahead = 0.1 }))
  macros = macrosMod.new{ clock = clock }
  macros:add("tension", { smooth = 0.15, value = 0.1 })
  macros:add("drift", { smooth = 0.25, value = 0.2 })

  -- tension: opens the filter, adds grit, and warms the picture
  macros:map("tension", { proj = proj, module = "Filter", ctl = "Freq", unit = "hz", from = 250, to = 7000, curve = "exp" })
  macros:map("tension", { proj = proj, module = "Grit", ctl = "Power", from = 0, to = 35 })
  -- drift: reverb wash, a little resonance, and the shader warp
  macros:map("drift", { proj = proj, module = "Verb", ctl = "Wet", from = 5, to = 70 })
  macros:map("drift", { proj = proj, module = "Filter", ctl = "Q", from = 5, to = 60 })

  wobble = macros:lfo("wobble", { target = "drift", sync = "bar", depth = 0.12 })
  -- Space: an AD envelope added to tension, so the filter swells and the picture flashes
  swell = macros:env("swell", { target = "tension", attack = 0.4, decay = 1.6, depth = 0.35, curve = "smooth" })

  local sok, sh = pcall(love.graphics.newShader, SHADER)
  if sok then
    shader = sh
    macros:map("tension", { shader = shader, uniform = "tension" })
    macros:map("drift", { shader = shader, uniform = "drift" })
    macros:map("tension", { shader = shader, uniform = "flash", from = 0, to = 0.25 })
  else
    message = "shader unavailable: " .. tostring(sh)
  end

  -- slow chord loop
  local scale = music.newScale("D3", "minor")
  local bar, nextBar, held = 0, 0, {}
  local function chord()
    local beat = nextBar
    nextBar = nextBar + 4
    for _, n in ipairs(held) do proj:noteOff("Pad", n) end
    held = {}
    local degree = ({ 1, 6, 4, 5 })[bar % 4 + 1]
    bar = bar + 1
    for _, n in ipairs(scale:getChord(degree)) do
      proj:note("Pad", n, 0.45)
      held[#held + 1] = n
    end
    clock:at(beat + 4, chord)
  end
  clock:at(0, chord)
  clock:start()
  macros:update(0)
  status = status or (offline and "offline" or "real-time")
end

local elapsed = 0
function love.update(dt)
  if not clock then return end
  if dt ~= dt or dt < 0 then dt = 0 end
  elapsed = elapsed + dt
  clock:update(dt)
  sunvox.update(dt)
  local ok, err = macros:update(dt)
  if not ok then message = tostring(err) end
  if shader then shader:send("time", elapsed) end
  if offline then
    sampleAcc = sampleAcc + dt * (sunvox.getSampleRate() or 44100)
    local n = math.floor(sampleAcc)
    sampleAcc = sampleAcc - n
    n = math.min(n, 44100 * 10)
    if n > 0 then sunvox.render(n) end
  end
end

local function nudge(name, dir)
  macros:set(name, macros:getTarget(name) + dir * 0.05)
end

local function sliderValue(name, x)
  local s = SLIDERS[name]
  return math.max(0, math.min(1, (x - s.x) / s.w))
end

function love.mousepressed(x, y, button)
  if button ~= 1 or not macros then return end
  for name, s in pairs(SLIDERS) do
    if x >= s.x - 8 and x <= s.x + s.w + 8 and y >= s.y - 14 and y <= s.y + 22 then
      dragging = name
      selected = name
      macros:set(name, sliderValue(name, x))
    end
  end
end
function love.mousemoved(x)
  if dragging then macros:set(dragging, sliderValue(dragging, x)) end
end
function love.mousereleased() dragging = nil end

function love.keypressed(key)
  if not macros then return end
  if key == "left" then nudge(selected, -1)
  elseif key == "right" then nudge(selected, 1)
  elseif key == "up" then nudge("drift", 1)
  elseif key == "down" then nudge("drift", -1)
  elseif key == "tab" then selected = selected == "tension" and "drift" or "tension"
  elseif key == "space" then
    swell:trigger()
  elseif key == "1" then macros:setValues(SCENES.calm, 1.5, "smooth"); message = "scene: calm"
  elseif key == "2" then macros:setValues(SCENES.storm, 1.5, "smooth"); message = "scene: storm"
  elseif key == "l" then wobble:setEnabled(not wobble:isEnabled()); message = "LFO " .. (wobble:isEnabled() and "on" or "off")
  elseif key == "escape" then love.event.quit()
  end
end

function love.draw()
  if not macros then
    love.graphics.clear(0.08, 0.08, 0.1)
    love.graphics.setColor(1, 0.4, 0.4)
    love.graphics.printf(tostring(status), 24, 80, 752)
    return
  end
  if shader then
    love.graphics.setShader(shader)
    love.graphics.setColor(1, 1, 1)
    love.graphics.rectangle("fill", 0, 0, 800, 520)
    love.graphics.setShader()
  else
    love.graphics.clear(0.08, 0.08, 0.1)
  end
  love.graphics.setColor(1, 1, 1)
  love.graphics.print("Macro bench (D1)  -  " .. tostring(status), 24, 16)
  love.graphics.print("Left/Right: " .. selected .. "   Up/Down: drift   Tab: select dial   drag a slider", 24, 40)
  love.graphics.print("Space: swell envelope   1/2: calm/storm scene (1.5 s)   L: synced LFO   Esc: quit", 24, 60)

  local y = 100
  for _, name in ipairs(macros:getNames()) do
    love.graphics.print(("%-8s  value %.3f   target %.3f%s"):format(name, macros:get(name), macros:getTarget(name),
      name == selected and "   <" or ""), 24, y)
    y = y + 22
  end
  love.graphics.print(("LFO wobble (1/bar): %+.3f %s     swell envelope: %.3f %s"):format(wobble:getValue(),
    wobble:isEnabled() and "on" or "off", swell:getValue(), swell:isActive() and swell:getStage() or "idle"), 24, y + 6)
  love.graphics.print(("Filter cutoff %d Hz    resonance %d %%    grit %d %%    reverb wet %d %%"):format(
    math.floor(units.getCtl(proj, "Filter", "Freq", "hz") + 0.5),
    math.floor(units.getCtl(proj, "Filter", "Q", "pct") + 0.5),
    math.floor(units.getCtl(proj, "Grit", "Power", "pct") + 0.5),
    math.floor(units.getCtl(proj, "Verb", "Wet", "pct") + 0.5)), 24, y + 34)
  if message ~= "" then love.graphics.print(message, 24, y + 60) end

  for name, s in pairs(SLIDERS) do
    love.graphics.setColor(1, 1, 1, 0.35)
    love.graphics.rectangle("fill", s.x, s.y, s.w, 8, 4, 4)
    love.graphics.setColor(1, 1, 1, 0.6)
    love.graphics.rectangle("fill", s.x, s.y, s.w * macros:getTarget(name), 8, 4, 4)
    love.graphics.setColor(1, 1, 1)
    local kx = s.x + s.w * macros:get(name)
    love.graphics.rectangle("fill", kx - 4, s.y - 8, 8, 24, 3, 3)
    love.graphics.print(name, s.x, s.y - 26)
  end
  sunvox.drawCredit(24, 490)
end

function love.quit()
  sunvox.deinit()
end

-- for the headless smoke test
function love.getMacroBench()
  return { macros = macros, wobble = wobble, swell = swell, proj = proj, shader = shader, message = message }
end

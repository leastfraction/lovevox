--- Debug overlay for lovevox (D5): a lightweight, toggleable HUD showing live telemetry from the clock,
--- LÖVE output (D0), buses (D3), macros (D1), cues (D2), a data pack (D4), signals (v1.4 E1), a space
--- (v1.4 E2 + E3), the voice manager and roaming (v1.4 E4), adaptive music and mutation (v1.4 E5 + E6), the slot mixer (v1.4 E7) and the project.
--- require("sunvox.overlay") from the repo root.
--
-- Every subsystem is optional: only the ones passed to overlay.new appear. The overlay only reads public
-- getters and never changes audio. ov:getSnapshot() returns plain data, so it can be tested without a window;
-- ov:draw() is the only part that needs love.graphics.
--
-- Error levels: error() in a public body uses level 2; helpers raise at 3. No tail calls into helpers.

local overlay = {}
local Overlay = {}
Overlay.__index = Overlay

local function loveModule(name)
  local l = rawget(_G, "love")
  return type(l) == "table" and l[name] or nil
end

local function show(v) if type(v) == "string" then return ("%q"):format(v) end return tostring(v) end

local KEYS = { proj = true, clock = true, output = true, buses = true, macros = true, cues = true, pack = true,
  signals = true, space = true, voices = true, roaming = true, adaptive = true, mutate = true, mixer = true, toggleKey = true, compactKey = true, visible = true, x = true, y = true, width = true, compact = true,
  title = true, scale = true }

local function checkBool(v, what)
  if v ~= nil and type(v) ~= "boolean" then error("overlay.new: " .. what .. " must be true or false, got " .. show(v), 3) end
end
local function checkNum(v, what, lo)
  if v ~= nil and (type(v) ~= "number" or v ~= v or (lo and v < lo)) then
    error("overlay.new: " .. what .. " must be a number" .. (lo and (" >= " .. lo) or ""), 3)
  end
end
local function hasFn(o, f) return type(o) == "table" and type(o[f]) == "function" end

--- overlay.new(opts) -> overlay.
--- Subsystems (all optional): proj, clock, output, buses, macros, cues, pack, signals, space, voices, roaming, adaptive, mutate, mixer.
--- Look: toggleKey ("f3"), compactKey (nil; a key that toggles compact mode), visible (false), x (12), y (12),
--- width (360), compact (false), title ("lovevox"), scale (1).
function overlay.new(opts)
  local fn = "overlay.new"
  if opts == nil then opts = {} end
  if type(opts) ~= "table" then error(fn .. ": opts must be a table or nil, got " .. show(opts), 2) end
  local bad = {}
  for k in pairs(opts) do if not KEYS[k] then bad[#bad + 1] = tostring(k) end end
  if #bad > 0 then
    table.sort(bad)
    local ok = {}
    for k in pairs(KEYS) do ok[#ok + 1] = k end
    table.sort(ok)
    error(fn .. ": unknown opts key " .. table.concat(bad, ", ") .. ". Valid keys: " .. table.concat(ok, ", "), 2)
  end
  local checks = { proj = "activeTracks", clock = "getBeat", output = "getQueueDepth", buses = "getState",
    macros = "getNames", cues = "getActive", pack = "getReloadCount", signals = "getTelemetry", space = "getTelemetry", voices = "getTelemetry",
    roaming = "getTelemetry", adaptive = "getTelemetry", mutate = "getTelemetry", mixer = "getTelemetry" }
  for k, f in pairs(checks) do
    if opts[k] ~= nil and not hasFn(opts[k], f) then
      error(fn .. ": " .. k .. " does not look like a lovevox " .. k .. " object (no " .. f .. ")", 2)
    end
  end
  for _, k in ipairs({ "toggleKey", "compactKey" }) do
    if opts[k] ~= nil and opts[k] ~= false and type(opts[k]) ~= "string" then
      error(fn .. ": " .. k .. " must be a key name or false, got " .. show(opts[k]), 2)
    end
  end
  if opts.title ~= nil and type(opts.title) ~= "string" then error(fn .. ": title must be a string", 2) end
  checkBool(opts.visible, "visible"); checkBool(opts.compact, "compact")
  checkNum(opts.x, "x"); checkNum(opts.y, "y"); checkNum(opts.width, "width", 80); checkNum(opts.scale, "scale", 0.25)
  return setmetatable({
    proj = opts.proj, clock = opts.clock, output = opts.output, buses = opts.buses, macros = opts.macros,
    cues = opts.cues, pack = opts.pack, signals = opts.signals,
    space = opts.space, voices = opts.voices, roaming = opts.roaming, adaptive = opts.adaptive, mutate = opts.mutate, mixer = opts.mixer,
    toggleKey = opts.toggleKey == nil and "f3" or opts.toggleKey,
    compactKey = opts.compactKey or false,
    visible = opts.visible == true, compact = opts.compact == true,
    x = opts.x or 12, y = opts.y or 12, width = opts.width or 360, scale = opts.scale or 1,
    title = opts.title or "lovevox",
    frames = 0, time = 0, fps = 0, fpsAcc = 0, fpsFrames = 0,
  }, Overlay)
end

function Overlay:update(dt)
  if dt ~= nil and (type(dt) ~= "number" or dt ~= dt or dt < 0) then
    error("overlay:update: dt must be a number >= 0", 2)
  end
  dt = dt or 0
  self.frames = self.frames + 1
  self.time = self.time + dt
  self.fpsAcc = self.fpsAcc + dt
  self.fpsFrames = self.fpsFrames + 1
  if self.fpsAcc >= 0.5 then
    self.fps = self.fpsFrames / self.fpsAcc
    self.fpsAcc, self.fpsFrames = 0, 0
  end
  return self
end

function Overlay:toggle() self.visible = not self.visible; return self.visible end
function Overlay:setVisible(b)
  if type(b) ~= "boolean" then error("overlay:setVisible: expected true or false, got " .. show(b), 2) end
  self.visible = b; return self
end
function Overlay:isVisible() return self.visible end
function Overlay:setCompact(b)
  if type(b) ~= "boolean" then error("overlay:setCompact: expected true or false, got " .. show(b), 2) end
  self.compact = b; return self
end
function Overlay:isCompact() return self.compact end

--- ov:keypressed(key) -> true when the key was the toggle key (or compact key) and was handled.
function Overlay:keypressed(key)
  if self.toggleKey and key == self.toggleKey then self:toggle(); return true end
  if self.compactKey and key == self.compactKey then self.compact = not self.compact; return true end
  return false
end

local function call(o, f, ...)
  if not hasFn(o, f) then return nil end
  local ok, a, b, c = pcall(o[f], o, ...)
  if not ok then return nil end
  return a, b, c
end

--- ov:getSnapshot() -> plain table with a section per attached subsystem:
--- { visible, compact, fps, frames, proj = { activeTracks, modules }, clock = {...}, output = {...},
---   buses = { list = { { name, ... }, ... } }, macros = { list = {...}, mods, lfos, envs },
---   signals = { taps = { { name, db, env, onsetPulse, onsetCount, bands }, ... } },
---   space = sp:getTelemetry(),
---   voices = vm:getTelemetry(), roaming = rm:getTelemetry(),
---   cues = { active = {...}, elements = { { name, voices }, ... }, log = {...} }, pack = {...} }
function Overlay:getSnapshot()
  local s = { visible = self.visible, compact = self.compact, fps = self.fps, frames = self.frames, title = self.title }
  if self.proj then
    local mods = call(self.proj, "getModules")
    s.proj = { activeTracks = call(self.proj, "activeTracks"), modules = mods and #mods or nil }
  end
  local c = self.clock
  if c then
    local bar, beat, line, frac = call(c, "position")
    s.clock = { bpm = c.bpm, bar = bar, beat = beat, line = line, frac = frac, beatPos = call(c, "getBeat"),
      running = call(c, "isRunning"), lookahead = call(c, "getLookahead"), pending = call(c, "getPendingCount") }
  end
  local o = self.output
  if o then
    local cur, peak = call(o, "getRenderCost")
    s.output = { queued = call(o, "getQueueDepth"), free = call(o, "getFreeBuffers"), buffers = call(o, "getBufferCount"),
      latencyMs = (call(o, "getLatency") or 0) * 1000, renderMs = cur, peakRenderMs = peak,
      underruns = call(o, "getUnderruns"), gain = call(o, "getGain"), limiter = call(o, "getLimiter"),
      paused = call(o, "isPaused"), closed = call(o, "isClosed"), block = call(o, "getBlockSize"),
      rate = call(o, "getSampleRate") }
  end
  local b = self.buses
  if b then
    local st = call(b, "getState") or {}
    local names = call(b, "getBusNames") or {}
    local list = {}
    for i, n in ipairs(names) do
      local x = st[n] or {}
      list[i] = { name = n, gain = x.gain, effectiveDb = x.effectiveDb, mute = x.mute, solo = x.solo,
        silenced = x.silenced, level = x.level, levelDb = x.levelDb, duckDb = x.duckDb, voices = x.voices,
        budget = x.budget, priority = x.priority, carve = x.carve or {} }
    end
    s.buses = { list = list, ducks = call(b, "getDucks") or {} }
  end
  local m = self.macros
  if m then
    local list = {}
    for i, n in ipairs(call(m, "getNames") or {}) do
      local lo, hi = call(m, "getRange", n)
      list[i] = { name = n, value = call(m, "get", n), target = call(m, "getTarget", n), min = lo, max = hi }
    end
    local total, lfos, envs = call(m, "getModCount")
    s.macros = { list = list, mods = total, lfos = lfos, envs = envs }
  end
  local q = self.cues
  if q then
    local els = {}
    for i, n in ipairs(call(q, "getElementNames") or {}) do
      els[i] = { name = n, voices = call(q, "getVoices", n) }
    end
    s.cues = { active = call(q, "getActive") or {}, elements = els, cueNames = call(q, "getCueNames") or {},
      log = call(q, "getLog") or {} }
  end
  local p = self.pack
  if p then
    local meta = call(p, "getMeta") or {}
    local ver = type(p.getVersion) == "function" and call(p, "getVersion")
      or (function() local d = call(p, "getData"); return d and d.version end)()
    local last = call(p, "getLastError")
    local warns = {}
    for _, i in ipairs(call(p, "getIssues") or {}) do
      if i.severity == "warn" then warns[#warns + 1] = { path = i.path, message = i.message } end
    end
    s.pack = { name = meta.name, version = ver, path = call(p, "getPath"),
      reloads = call(p, "getReloadCount"), watching = call(p, "isWatching"), applied = call(p, "isApplied"),
      lastError = last, warnings = warns }
  end
  if self.signals then
    local t = call(self.signals, "getTelemetry")
    s.signals = type(t) == "table" and t or { taps = {} }
  end
  if self.space then
    local t = call(self.space, "getTelemetry")
    s.space = type(t) == "table" and t or {}
  end
  if self.voices then
    local t = call(self.voices, "getTelemetry")
    s.voices = type(t) == "table" and t or {}
  end
  if self.roaming then
    local t = call(self.roaming, "getTelemetry")
    s.roaming = type(t) == "table" and t or {}
  end
  if self.adaptive then
    local t = call(self.adaptive, "getTelemetry")
    s.adaptive = type(t) == "table" and t or {}
  end
  if self.mutate then
    local t = call(self.mutate, "getTelemetry")
    s.mutate = type(t) == "table" and t or {}
  end
  if self.mixer then
    local t = call(self.mixer, "getTelemetry")
    s.mixer = type(t) == "table" and t or {}
  end
  return s
end

-- drawing ---------------------------------------------------------------------------------------------------
local COL = {
  bg = { 0.05, 0.06, 0.08, 0.82 }, border = { 0.45, 0.5, 0.6, 0.9 }, text = { 0.88, 0.9, 0.92, 1 },
  dim = { 0.55, 0.58, 0.64, 1 }, head = { 0.55, 0.8, 1, 1 }, track = { 0.2, 0.22, 0.27, 1 },
  level = { 0.4, 0.85, 0.5, 1 }, duck = { 0.95, 0.6, 0.25, 1 }, macro = { 0.45, 0.7, 0.95, 1 },
  target = { 1, 1, 1, 0.9 }, bad = { 1, 0.35, 0.3, 1 }, warn = { 1, 0.8, 0.3, 1 }, good = { 0.5, 0.9, 0.55, 1 },
}

local function clamp01(v) if v < 0 then return 0 elseif v > 1 then return 1 end return v end
local function dbToFrac(db, floor)   -- floor dB .. 0 dB -> 0..1
  if type(db) ~= "number" then return 0 end
  return clamp01((db - floor) / -floor)
end
local function f(fmt, v) if type(v) ~= "number" then return "-" end return fmt:format(v) end

--- ov:draw() -> true when drawn, false when hidden or love.graphics is missing. Saves and restores the
--- colour, font, blend mode and line width.
function Overlay:draw()
  if not self.visible then return false end
  local g = loveModule("graphics")
  if not g then return false end
  local pr, pg, pb, pa = g.getColor()
  local font = g.getFont()
  local bm, ba = g.getBlendMode()
  local lw = g.getLineWidth()
  g.push("all")
  g.origin()
  g.setBlendMode("alpha")
  g.setLineWidth(1)

  local sc = self.scale
  local fh = font and font:getHeight() or 12
  local lh = fh + 2
  local pad = 6
  local x, y, w = self.x, self.y, self.width
  local s = self:getSnapshot()
  local lines = {}   -- { text, colour, bar = { frac, colour, marker } , right }
  local function add(text, colour, extra)
    local e = extra or {}
    e.text, e.colour = text, colour or COL.text
    lines[#lines + 1] = e
  end
  local function head(t) add(t, COL.head) end

  local hint = self.toggleKey and (self.toggleKey:upper() .. " hide") or ""
  add(self.title .. " debug   " .. f("%.0f", s.fps) .. " fps", COL.head, { right = hint })

  if s.proj then
    add(("project   tracks %s   modules %s"):format(tostring(s.proj.activeTracks or "-"), tostring(s.proj.modules or "-")), COL.dim)
  end
  local c = s.clock
  if c then
    head("clock")
    add(("  %s bpm   bar %s.%s.%s   %s   look %s ms   pending %s"):format(f("%.1f", c.bpm), tostring(c.bar or "-"),
      tostring(c.beat or "-"), tostring(c.line or "-"), c.running and "running" or "stopped",
      f("%.0f", c.lookahead and c.lookahead * 1000), tostring(c.pending or "-")))
  end
  local o = s.output
  if o then
    head("output")
    local bad = (o.underruns or 0) > 0
    add(("  queue %s/%s   free %s   latency %s ms%s"):format(tostring(o.queued or "-"), tostring(o.buffers or "-"),
      tostring(o.free or "-"), f("%.1f", o.latencyMs), o.paused and "   paused" or ""), nil,
      { bar = o.buffers and o.buffers > 0 and { frac = (o.queued or 0) / o.buffers, colour = COL.macro } or nil })
    add(("  render %s ms (peak %s)   underruns %s"):format(f("%.2f", o.renderMs), f("%.2f", o.peakRenderMs),
      tostring(o.underruns or "-")), bad and COL.bad or nil)
    add(("  gain %s   limiter %s"):format(f("%.2f", o.gain), o.limiter and "on" or "off"), COL.dim)
  end
  local b = s.buses
  if b and #b.list > 0 then
    head("buses")
    for _, x in ipairs(b.list) do
      local badge = (x.mute and " M" or "") .. (x.solo and " S" or "") .. (x.silenced and not x.mute and " -" or "")
      local vox = x.budget and ("%s/%s"):format(tostring(x.voices or 0), tostring(x.budget)) or tostring(x.voices or 0)
      local carve = ""
      for _, cv in ipairs(x.carve) do
        if (cv.duckDb or 0) < -0.05 then carve = carve .. (" %s %s"):format(tostring(cv.ctl), f("%.1f", cv.duckDb)) end
      end
      local txt = ("  %-8s %6s dB  duck %5s  v %s%s%s"):format(x.name, f("%.1f", x.levelDb), f("%.1f", x.duckDb), vox, badge, carve)
      add(txt, (x.mute or x.silenced) and COL.dim or nil,
        { bar = { frac = dbToFrac(x.levelDb, -48), colour = COL.level },
          bar2 = { frac = clamp01(-(x.duckDb or 0) / 24), colour = COL.duck } })
    end
  end
  local m = s.macros
  if m and #m.list > 0 then
    head(("macros   mods %s (%s lfo, %s env)"):format(tostring(m.mods or 0), tostring(m.lfos or 0), tostring(m.envs or 0)))
    for _, x in ipairs(m.list) do
      local lo, hi = x.min or 0, x.max or 1
      local span = hi - lo
      local function nrm(v) if type(v) ~= "number" or span == 0 then return 0 end return clamp01((v - lo) / span) end
      add(("  %-10s %s -> %s"):format(x.name, f("%.2f", x.value), f("%.2f", x.target)), nil,
        { bar = { frac = nrm(x.value), colour = COL.macro, marker = nrm(x.target) } })
    end
  end
  local q = s.cues
  if q then
    head("cues")
    add("  active: " .. (#q.active > 0 and table.concat(q.active, ", ") or "-"))
    if not self.compact and #q.elements > 0 then
      local parts = {}
      for _, e in ipairs(q.elements) do parts[#parts + 1] = e.name .. " " .. tostring(e.voices or 0) end
      add("  voices: " .. table.concat(parts, "  "), COL.dim)
    end
    if not self.compact then
      local lg = q.log
      for i = math.max(1, #lg - 5), #lg do
        local e = lg[i]
        local t
        if e.kind == "fire" then t = "fire " .. tostring(e.cue) .. (e.nested and " (nested)" or "")
        elseif e.kind == "skip" then t = "skip " .. tostring(e.element or e.cue) .. " (" .. tostring(e.reason) .. ")"
        elseif e.kind == "steal" then t = "steal " .. tostring(e.element)
        else t = "emit " .. tostring(e.event) .. (e.cue and (" from " .. e.cue) or "") end
        add(("  %5.1fs %s"):format(e.time or 0, t), e.kind == "skip" and COL.warn or COL.dim)
      end
    end
  end
  local p = s.pack
  if p then
    head("pack")
    add(("  %s  v%s   reloads %s   watch %s"):format(tostring(p.name or p.path or "-"), tostring(p.version or "-"),
      tostring(p.reloads or 0), p.watching and "on" or "off"))
    if p.lastError and #p.lastError > 0 then
      local e = p.lastError[1]
      add(("  error: %s: %s"):format(e.path ~= "" and e.path or "pack", tostring(e.message)), COL.bad,
        { right = #p.lastError > 1 and ("+" .. (#p.lastError - 1)) or nil })
    elseif #p.warnings > 0 then
      local e = p.warnings[1]
      add(("  warn: %s: %s"):format(e.path ~= "" and e.path or "pack", tostring(e.message)), COL.warn)
    end
  end

  local sg = s.signals
  if sg and sg.taps and #sg.taps > 0 then
    head("signals")
    for _, x in ipairs(sg.taps) do
      local bands = ""
      for _, bd in ipairs(x.bands or {}) do bands = bands .. ("  %s %s"):format(tostring(bd.name), f("%.2f", bd.value)) end
      local txt = ("  %-8s %6s dB  env %s  onset %s x%s%s"):format(tostring(x.name), f("%.1f", x.db), f("%.2f", x.env),
        f("%.2f", x.onsetPulse), tostring(x.onsetCount or 0), bands)
      add(txt, (x.onsetPulse or 0) > 0.5 and COL.warn or nil,
        { bar = { frac = dbToFrac(x.db, -60), colour = COL.level },
          bar2 = { frac = clamp01(x.onsetPulse or 0), colour = COL.warn } })
    end
  end

  local sp = s.space
  if sp and sp.mode then
    head("space")
    local ac = sp.acoustics or {}
    local where
    if sp.mode == "plane" then
      local l = sp.listener or {}
      where = ("at %s,%s%s"):format(f("%.0f", l.x), f("%.0f", l.y), sp.location and ("  zone " .. tostring(sp.location)) or "")
    else
      where = "in " .. tostring(sp.location or "-")
      if sp.transitioning then where = where .. ("  -> %s %s"):format(tostring(sp.to), f("%.2f", sp.blend)) end
    end
    local budget = sp.budget == math.huge and "inf" or tostring(sp.budget)
    add(("  %s  %s  reverb %s  reception %s  key %s"):format(tostring(sp.mode), where, f("%.2f", ac.reverb),
      f("%.2f", ac.reception), tostring(ac.key or "-")))
    add(("  emitters %s active  %s virtual  of %s  budget %s"):format(tostring(sp.active or 0), tostring(sp.virtual or 0),
      tostring(sp.total or 0), budget), (sp.virtual or 0) > 0 and COL.warn or nil)
    if not self.compact then
      for _, e in ipairs(sp.emitters or {}) do
        local pos = e.node and tostring(e.node) or ("%s,%s"):format(f("%.0f", e.x), f("%.0f", e.y))
        local extra = e.distance and ("  d %s"):format(f("%.0f", e.distance)) or (e.hops and ("  hops %d"):format(e.hops) or "")
        add(("  %-10s %-8s %-10s p%s  aud %s  pan %s  muffle %s%s"):format(tostring(e.id):sub(1, 10),
          e.enabled == false and "off" or (e.active and "active" or "virtual"), pos:sub(1, 10), tostring(e.priority or 0),
          f("%.2f", e.audibility), f("%+.2f", e.pan), f("%.2f", e.muffle), extra),
          e.active and nil or COL.dim, { bar = { frac = clamp01(e.gain or 0), colour = COL.level } })
      end
    end
  end

  local vm = s.voices
  if vm and vm.maxVoices then
    head("voices")
    add(("  %s of %s active  stolen %s  rejected %s  policy %s"):format(tostring(vm.active or 0),
      tostring(vm.maxVoices), tostring(vm.stolenCount or 0), tostring(vm.rejectedCount or 0), tostring(vm.steal or "-")),
      nil, { bar = { frac = clamp01((vm.active or 0) / math.max(1, vm.maxVoices)), colour = COL.level } })
    if not self.compact then
      for _, v in ipairs(vm.voices or {}) do
        add(("  t%-2s %-10s note %-3s vel %s  p%s  %s%s  %ss"):format(tostring(v.track), tostring(v.module),
          tostring(v.note), f("%.2f", v.vel), tostring(v.priority or 0), v.group and ("[" .. tostring(v.group) .. "] ") or "",
          v.tag or "", f("%.1f", v.age)))
      end
      for _, gp in ipairs(vm.groups or {}) do
        if gp.maxVoices then
          add(("  group %-10s %s of %s"):format(tostring(gp.name), tostring(gp.active or 0), tostring(gp.maxVoices)), COL.dim)
        end
      end
    end
  end

  local ro = s.roaming
  if ro and ro.mode then
    head("roaming")
    for _, c in ipairs(ro.characters or {}) do
      local pos = c.node and tostring(c.node) or ("%s,%s"):format(f("%.0f", c.x), f("%.0f", c.y))
      add(("  %-10s %-10s presence %s%s  motifs %s%s"):format(tostring(c.id):sub(1, 10), pos:sub(1, 10),
        f("%.2f", c.presence), c.moving and "  moving" or "", tostring(c.motifs or 0),
        c.lastMotifReason and (" (" .. tostring(c.lastMotifReason) .. ")") or ""),
        nil, { bar = { frac = clamp01(c.presence or 0), colour = COL.level } })
    end
    for _, it in ipairs(ro.carried or {}) do
      add(("  %-10s carried  %s  aud %s"):format(tostring(it.id):sub(1, 10), it.enabled == false and "off" or "on",
        f("%.2f", it.audibility)))
    end
    for _, r in ipairs(ro.radios or {}) do
      add(("  %-10s radio %s  %s MHz  %s  clarity %s  static %s  key %s"):format(tostring(r.id):sub(1, 10),
        r.on and "on " or "off", f("%.1f", r.freq), tostring(r.station or "-"), f("%.2f", r.signal_clarity),
        f("%.2f", r.static), tostring(r.key or "-")), r.on and nil or COL.dim,
        { bar = { frac = clamp01(r.signal_clarity or 0), colour = COL.level } })
    end
  end

  local ad = s.adaptive
  if ad then
    local stLabel = tostring(ad.state or "-")
    if ad.pendingState then stLabel = stLabel .. " -> " .. tostring(ad.pendingState) end
    head(("adaptive   state %s   key %s"):format(stLabel, tostring(ad.key or "-")))
    if (ad.radioClarity or 0) > 0 or ad.radioStation then
      add(("  radio %-10s clarity %s"):format(tostring(ad.radioStation or "-"):sub(1, 10), f("%.2f", ad.radioClarity)),
        nil, { bar = { frac = clamp01(ad.radioClarity or 0), colour = COL.macro } })
    end
    for _, l in ipairs(ad.layers or {}) do
      local thinTag = (l.thinWithRadio or 0) > 0 and ("  thin " .. f("%.1f", l.thinWithRadio)) or ""
      add(("  %-10s eff %s (base %s)%s"):format(tostring(l.id):sub(1, 10), f("%.2f", l.effectiveGain),
        f("%.2f", l.gain), thinTag), nil,
        { bar = { frac = clamp01(l.effectiveGain or 0), colour = COL.level, marker = clamp01(l.targetGain or 0) } })
    end
  end

  local mu = s.mutate
  if mu then
    head(("mutate   drift %s   params %s   bursts %s"):format(f("%.2f", mu.drift),
      tostring(mu.paramCount or 0), tostring(mu.mutations or 0)))
    add(("  drift %s   walk %s"):format(f("%.2f", mu.drift), f("%+.2f", mu.driftWalk)), nil,
      { bar = { frac = clamp01(mu.drift or 0), colour = COL.duck } })
    for _, sw in ipairs(mu.swaps or {}) do
      local ag = sw.gains and sw.gains[sw.active] or 0
      add(("  swap %-8s %-10s %s%s"):format(tostring(sw.id):sub(1, 8), tostring(sw.active or "-"):sub(1, 10),
        tostring(sw.curve or "equal_power"), sw.fading and (" (" .. f("%.0f%%", (sw.progress or 0) * 100) .. ")") or ""),
        nil, { bar = { frac = clamp01(ag), colour = COL.macro } })
    end
  end

  local mx = s.mixer
  if mx then
    head(("mixer   master %s   slots %s%s"):format(f("%.2f", mx.master), tostring(mx.slotCount or 0),
      mx.anySolo and "   SOLO" or ""))
    for _, sl in ipairs(mx.slots or {}) do
      local flags = (sl.mute and " M" or "") .. (sl.solo and " S" or "") .. (sl.fading and " ~" or "")
      add(("  %-10s eff %s (gain %s)%s"):format(tostring(sl.id):sub(1, 10), f("%.2f", sl.effectiveGain),
        f("%.2f", sl.gain), flags), nil, { bar = { frac = clamp01(sl.effectiveGain or 0), colour = COL.level } })
    end
  end

  local h = pad * 2 + #lines * lh
  local dx, dy = x, y
  if g.getDimensions then
    local winW, winH = g.getDimensions()
    local margin = 8
    if winW and winW > 0 and dx + w * sc > winW - margin then
      dx = math.max(margin, winW - w * sc - margin)
    end
    if winH and winH > 0 and dy + h * sc > winH - margin then
      dy = math.max(margin, winH - h * sc - margin)
    end
  end
  g.push()
  g.translate(dx, dy)
  g.scale(sc, sc)
  g.setColor(COL.bg); g.rectangle("fill", 0, 0, w, h, 4, 4)
  g.setColor(COL.border); g.rectangle("line", 0, 0, w, h, 4, 4)
  local barW = 70
  for i, e in ipairs(lines) do
    local ly = pad + (i - 1) * lh
    g.setColor(e.colour)
    g.print(e.text, pad, ly)
    if e.right then
      g.setColor(COL.dim)
      g.print(e.right, w - pad - (font and font:getWidth(e.right) or 0), ly)
    end
    if e.bar then
      local bx = w - pad - barW - (e.bar2 and (barW / 2 + 4) or 0)
      local by = ly + fh / 2 - 3
      g.setColor(COL.track); g.rectangle("fill", bx, by, barW, 6)
      g.setColor(e.bar.colour); g.rectangle("fill", bx, by, barW * clamp01(e.bar.frac or 0), 6)
      if e.bar.marker then
        g.setColor(COL.target); g.rectangle("fill", bx + barW * e.bar.marker - 1, by - 2, 2, 10)
      end
      if e.bar2 then
        local bx2 = w - pad - barW / 2
        g.setColor(COL.track); g.rectangle("fill", bx2, by, barW / 2, 6)
        g.setColor(e.bar2.colour); g.rectangle("fill", bx2, by, barW / 2 * clamp01(e.bar2.frac or 0), 6)
      end
    end
  end
  g.pop()
  g.pop()
  g.setColor(pr, pg, pb, pa)
  if font then g.setFont(font) end
  if bm then g.setBlendMode(bm, ba) end
  g.setLineWidth(lw)
  return true
end

return overlay

-- workbench/widgets.lua : purpose-built immediate-mode widgets for the workbench, drawn with LÖVE.
-- Panels, tabs, lists, buttons, toggles, sliders, knobs, a text field and a piano keyboard.
-- No other library. Widgets are drawn every frame and report what the mouse did to them.

local W = {}

W.theme = {
  bg = { 0.075, 0.078, 0.085 },
  panel = { 0.105, 0.11, 0.12 },
  panelAlt = { 0.13, 0.135, 0.145 },
  line = { 0.2, 0.205, 0.22 },
  text = { 0.9, 0.89, 0.85 },
  dim = { 0.58, 0.58, 0.6 },
  accent = { 0.93, 0.66, 0.28 },
  accentDim = { 0.45, 0.34, 0.18 },
  blue = { 0.45, 0.72, 0.95 },
  good = { 0.45, 0.82, 0.55 },
  warn = { 0.95, 0.8, 0.35 },
  bad = { 0.95, 0.45, 0.35 },
  select = { 0.2, 0.22, 0.25 },
}

local fonts = {}
function W.font(size)
  size = size or 14
  if not fonts[size] then fonts[size] = love.graphics.newFont(size) end
  return fonts[size]
end

local st = { mx = 0, my = 0, down = false, pressed = false, released = false, wheel = 0,
  active = nil, focus = nil, typed = "", keys = {}, clips = {} }

function W.beginFrame(input)
  st.mx, st.my = input.mx or 0, input.my or 0
  st.down = input.down and true or false
  st.pressed = input.pressed and true or false
  st.released = input.released and true or false
  st.wheel = input.wheel or 0
  st.typed = input.typed or ""
  st.keys = input.keys or {}
end

--- Call after drawing. A release clears the active widget only once every widget has seen it.
function W.endFrame()
  if st.released then st.active = nil end
end

function W.mouse() return st.mx, st.my end
function W.activeId() return st.active end
function W.setActive(id) st.active = id end
function W.focus() return st.focus end
function W.setFocus(id) st.focus = id end

function W.inside(x, y, rx, ry, rw, rh)
  return x >= rx and x < rx + rw and y >= ry and y < ry + rh
end

local function clipped(x, y)
  for i = #st.clips, 1, -1 do
    local c = st.clips[i]
    if not W.inside(x, y, c[1], c[2], c[3], c[4]) then return true end
  end
  return false
end

function W.hover(x, y, w, h)
  return W.inside(st.mx, st.my, x, y, w, h) and not clipped(st.mx, st.my)
end

function W.pushClip(x, y, w, h)
  st.clips[#st.clips + 1] = { x, y, w, h }
  love.graphics.setScissor(x, y, w, h)
end

function W.popClip()
  st.clips[#st.clips] = nil
  local c = st.clips[#st.clips]
  if c then love.graphics.setScissor(c[1], c[2], c[3], c[4]) else love.graphics.setScissor() end
end

local function set(c, a) love.graphics.setColor(c[1], c[2], c[3], a or c[4] or 1) end
W.setColor = set

function W.rect(x, y, w, h, c, r)
  set(c)
  love.graphics.rectangle("fill", x, y, w, h, r or 0, r or 0)
end

function W.outline(x, y, w, h, c, r)
  set(c)
  love.graphics.rectangle("line", x + 0.5, y + 0.5, w - 1, h - 1, r or 0, r or 0)
end

--- Shorten text with "..." so it fits width pixels in the current font.
function W.fit(text, width)
  text = tostring(text or "")
  local f = love.graphics.getFont()
  if f:getWidth(text) <= width then return text end
  while #text > 0 and f:getWidth(text .. "...") > width do
    text = text:sub(1, -2)
    while #text > 0 do
      local b = text:byte(-1)
      if b >= 0x80 and b < 0xC0 then text = text:sub(1, -2) else break end
    end
  end
  return text .. "..."
end

function W.text(s, x, y, c, size, width, align)
  local g = love.graphics
  g.setFont(W.font(size))
  set(c or W.theme.text)
  s = tostring(s or "")
  if width then
    s = W.fit(s, width)
    g.printf(s, x, y, width, align or "left")
  else
    g.print(s, x, y)
  end
end

function W.panel(x, y, w, h, title)
  W.rect(x, y, w, h, W.theme.panel, 4)
  W.outline(x, y, w, h, W.theme.line, 4)
  if title then W.text(title, x + 10, y + 7, W.theme.dim, 12) end
end

--- A click button. Returns true on the frame it is clicked. opts: active, disabled, size, align.
function W.button(id, x, y, w, h, label, opts)
  opts = opts or {}
  local hov = W.hover(x, y, w, h) and not opts.disabled
  local clicked = false
  if hov and st.pressed then st.active = id end
  if hov and st.released and st.active == id then clicked = true end
  local held = hov and st.down and st.active == id
  local base = opts.active and W.theme.accentDim or W.theme.panelAlt
  W.rect(x, y, w, h, base, 3)
  if held then W.rect(x, y, w, h, { 1, 1, 1, 0.08 }, 3)
  elseif hov then W.rect(x, y, w, h, { 1, 1, 1, 0.04 }, 3) end
  W.outline(x, y, w, h, opts.active and W.theme.accent or W.theme.line, 3)
  local size = opts.size or 14
  local f = W.font(size)
  local col = opts.disabled and W.theme.dim or (opts.active and W.theme.accent or W.theme.text)
  if opts.align == "left" then
    W.text(label, x + 8, y + (h - f:getHeight()) / 2, col, size, w - 16, "left")
  else
    W.text(label, x, y + (h - f:getHeight()) / 2, col, size, w, "center")
  end
  return clicked, held
end

--- A tab strip. tabs = { {id=, label=}, ... }. Returns the id clicked this frame, or nil.
function W.tabs(x, y, w, h, tabs, current)
  local picked
  local tw = w / math.max(1, #tabs)
  for i, t in ipairs(tabs) do
    local tx = x + (i - 1) * tw
    local on = t.id == current
    local hov = W.hover(tx, y, tw, h)
    if hov and st.pressed then picked = t.id end
    W.text(t.label, tx, y + (h - W.font(13):getHeight()) / 2, on and W.theme.accent or (hov and W.theme.text or W.theme.dim), 13, tw, "center")
    if on then W.rect(tx + 8, y + h - 2, tw - 16, 2, W.theme.accent) end
  end
  return picked
end

--- A scrolling list. rows = { {name=, tag=}, ... }. Returns index clicked, and the new scroll.
function W.list(id, x, y, w, h, rows, selected, scroll, rowH)
  rowH = rowH or 26
  local visible = math.floor(h / rowH)
  local maxScroll = math.max(0, #rows - visible)
  scroll = W.clamp(scroll or 0, 0, maxScroll)
  if W.hover(x, y, w, h) and st.wheel ~= 0 then
    scroll = W.clamp(scroll - st.wheel * 2, 0, maxScroll)
  end
  local clicked
  W.pushClip(x, y, w, h)
  for i = scroll + 1, math.min(#rows, scroll + visible + 1) do
    local r = rows[i]
    local ry = y + (i - scroll - 1) * rowH
    local hov = W.hover(x, ry, w, rowH)
    if i == selected then W.rect(x + 2, ry + 1, w - 4, rowH - 2, W.theme.select, 3)
    elseif hov then W.rect(x + 2, ry + 1, w - 4, rowH - 2, { 1, 1, 1, 0.03 }, 3) end
    if i == selected then W.rect(x + 2, ry + 4, 3, rowH - 8, W.theme.accent) end
    W.text(r.name, x + 12, ry + (rowH - W.font(14):getHeight()) / 2, i == selected and W.theme.accent or W.theme.text, 14, w - 90)
    if r.tag and r.tag ~= "" then
      W.text(r.tag, x + w - 80, ry + (rowH - W.font(11):getHeight()) / 2 + 1, W.theme.dim, 11, 72, "right")
    end
    if hov and st.pressed then clicked = i end
  end
  W.popClip()
  if #rows == 0 then W.text("nothing here", x + 12, y + 6, W.theme.dim, 13) end
  if maxScroll > 0 then
    local bh = h * visible / #rows
    local by = y + (h - bh) * scroll / maxScroll
    W.rect(x + w - 4, by, 3, bh, W.theme.line, 1)
  end
  return clicked, scroll
end

function W.clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

--- Horizontal slider, value 0..1. Returns value, changed, released.
function W.slider(id, x, y, w, h, value)
  value = W.clamp(value or 0, 0, 1)
  local hov = W.hover(x - 4, y - 4, w + 8, h + 8)
  if hov and st.pressed then st.active = id end
  local changed = false
  if st.active == id and st.down then
    local v = W.clamp((st.mx - x) / w, 0, 1)
    if math.abs(v - value) > 1e-6 then value, changed = v, true end
  end
  local released = st.released and st.active == id
  local cy = y + h / 2
  W.rect(x, cy - 2, w, 4, W.theme.line, 2)
  W.rect(x, cy - 2, w * value, 4, W.theme.accent, 2)
  local kx = x + w * value
  set(W.theme.text)
  love.graphics.circle("fill", kx, cy, 6)
  set(W.theme.accent)
  love.graphics.circle("fill", kx, cy, 4)
  return value, changed, released
end

--- Rotary knob, value 0..1. Drag up or down to change. Returns value, changed.
function W.knob(id, cx, cy, r, value)
  value = W.clamp(value or 0, 0, 1)
  local hov = W.hover(cx - r, cy - r, r * 2, r * 2)
  if hov and st.pressed then st.active = id; st.knobY = st.my; st.knobV = value end
  local changed = false
  if st.active == id and st.down and st.knobY then
    local v = W.clamp(st.knobV + (st.knobY - st.my) / 150, 0, 1)
    if math.abs(v - value) > 1e-6 then value, changed = v, true end
  end
  local g = love.graphics
  set(W.theme.panelAlt); g.circle("fill", cx, cy, r)
  set(W.theme.line); g.circle("line", cx, cy, r)
  local a0 = math.pi * 0.75
  local a = a0 + value * math.pi * 1.5
  set(W.theme.accent); g.setLineWidth(2)
  g.line(cx + math.cos(a) * r * 0.35, cy + math.sin(a) * r * 0.35, cx + math.cos(a) * r * 0.85, cy + math.sin(a) * r * 0.85)
  g.setLineWidth(1)
  return value, changed
end

--- Single-line text field. Returns text, changed.
function W.textfield(id, x, y, w, h, text, placeholder)
  text = text or ""
  if st.pressed then
    if W.hover(x, y, w, h) then st.focus = id elseif st.focus == id then st.focus = nil end
  end
  local changed = false
  if st.focus == id then
    if st.typed ~= "" then text = text .. st.typed; changed = true end
    if st.keys.backspace and #text > 0 then
      repeat
        local b = text:byte(-1)
        text = text:sub(1, -2)
      until #text == 0 or not (b >= 0x80 and b < 0xC0)
      changed = true
    end
    if st.keys.escape then st.focus = nil end
  end
  W.rect(x, y, w, h, W.theme.bg, 3)
  W.outline(x, y, w, h, st.focus == id and W.theme.accent or W.theme.line, 3)
  local ty = y + (h - W.font(13):getHeight()) / 2
  if text == "" and st.focus ~= id then
    W.text(placeholder or "", x + 7, ty, W.theme.dim, 13, w - 14)
  else
    local shown = text .. (st.focus == id and (love.timer.getTime() % 1 < 0.5 and "|" or "") or "")
    W.text(shown, x + 7, ty, W.theme.text, 13, w - 14)
  end
  return text, changed
end

--- Piano keyboard. Returns the note pressed this frame, or nil, and the note held.
function W.keyboard(id, x, y, w, h, white, black, heldNote)
  local ww = w / #white
  local pressed
  local bw, bh = ww * 0.62, h * 0.6
  local hitBlack
  for _, b in ipairs(black) do
    local bx = x + b.after * ww - bw / 2
    if W.hover(bx, y, bw, bh) then hitBlack = b.note end
  end
  if st.pressed then
    if hitBlack then pressed = hitBlack
    else
      for _, k in ipairs(white) do
        local kx = x + (k.index - 1) * ww
        if W.hover(kx, y, ww, h) then pressed = k.note end
      end
    end
    if pressed then st.active = id end
  end
  for _, k in ipairs(white) do
    local kx = x + (k.index - 1) * ww
    local on = heldNote == k.note and st.down and st.active == id
    W.rect(kx + 1, y, ww - 2, h, on and W.theme.accent or { 0.86, 0.85, 0.82 }, 2)
    if (k.note - 1) % 12 == 0 then
      W.text(W.noteName and W.noteName(k.note) or "", kx, y + h - 18, { 0.3, 0.3, 0.3 }, 11, ww, "center")
    end
  end
  for _, b in ipairs(black) do
    local bx = x + b.after * ww - bw / 2
    local on = heldNote == b.note and st.down and st.active == id
    W.rect(bx, y, bw, bh, on and W.theme.accent or { 0.08, 0.08, 0.09 }, 2)
  end
  local released = st.released and st.active == id
  return pressed, released
end

return W

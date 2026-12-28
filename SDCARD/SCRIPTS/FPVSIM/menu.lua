local E = ...
local cfg = E.cfg
local TRACKS = { "Oval", "Figure 8", "Depot", "House", "Free fly" }
local MODES = { "Acro", "Angle", "Horizon" }
local YES = { "On", "Off" }
local SW = { "Auto", "SA", "SB", "SC", "SD", "SE" }
local RS = { "SE", "SA", "SB", "SC", "SD", "None" }
-- label, key, list  or  label, key, min, max, step, suffix
local SET = {
  { "Flight mode", "mode", MODES },
  { "Graphics", "gfx", { "Clean", "Bold", "Detailed", "Fast", "Custom" } }, { "Crosshair", "cross", { "Cross", "Dot", "Off" } },
  { "Gate size", "size", { "Big", "Normal", "Race" } },
  { "Camera tilt", "cam", 0, 60, 5 }, { "Field of view", "fov", 80, 140, 5 },
  { "Arm switch", "arm", SW }, { "Reset switch", "rst", RS },
  { "Rates", "preset", { "Liftoff", "Quad 2023", "Quad P1", "Custom" } }, { "Rate type", "rt", { "Actual", "Betaflight" } },
  { "R/P center", "rc", 1, 255, 5 }, { "R/P max", "rm", 0, 1200, 10 }, { "R/P expo", "re", 0, 100, 5 },
  { "Yaw center", "yc", 1, 255, 5 }, { "Yaw max", "ym", 0, 1200, 10 }, { "Yaw expo", "ye", 0, 100, 5 },
  { "Throttle mid", "tm", 0, 100, 5 }, { "Throttle expo", "te", 0, 100, 5 },
  { "Battery", "batt", { "Real", "Endless" } }, { "Sound", "snd", { "Low", "Medium", "Loud", "Off" } },
  { "Vibration", "vib", YES }, { "Screen info", "hud", { "Simple", "Full", "Off" } },
  { "Obstacles", "tone", { "Grey", "Dark", "White" } }, { "Room lines", "edge", { "Off", "On" } },
  { "Floor line", "dash", YES }, { "Hit warning", "warn", YES }, { "Next gate", "bold", { "Normal", "Thick" } },
  { "Gate arrow", "arrow", YES }, { "Frame rate", "fps", { "20", "40" } },
}
-- rate type, then the KEYS below
local PRE = { { 2, 130, 73, 30, 100, 73, 30, 50, 0 }, { 1, 70, 670, 0, 70, 670, 0, 50, 0 }, { 1, 50, 720, 45, 50, 540, 45, 45, 50 } }
-- names for the Betaflight rate type
local ALT = { rc = "R/P RC rate", rm = "R/P super", yc = "Yaw RC rate", ym = "Yaw super" }
local KEYS = { "rc", "rm", "re", "yc", "ym", "ye", "tm", "te" }

-- graphics presets, then the keys they set
local GFX = { { 1, 1, 1, 1, 1 }, { 2, 1, 1, 1, 2 }, { 1, 2, 1, 1, 1 }, { 3, 1, 2, 1, 1 } }
local GKEYS = { "tone", "edge", "dash", "warn", "bold" }

local page, sel, top, edit = "main", 1, 1, false
local dirty = false
local ang = 0

local function changed(k)
  dirty = true
  if k == "preset" and PRE[cfg.preset] then
    for i = 1, 8 do cfg[KEYS[i]] = PRE[cfg.preset][i + 1] end
    cfg.rt = PRE[cfg.preset][1]
  elseif k == "gfx" then
    local g = GFX[cfg.gfx]
    if g then for i = 1, 5 do cfg[GKEYS[i]] = g[i] end end
  elseif k == "rt" then
    cfg.preset = 4
    -- start each rate type from its Betaflight default
    if cfg.rt == 2 then cfg.rc, cfg.rm, cfg.re, cfg.yc, cfg.ym, cfg.ye = 100, 70, 0, 100, 70, 0
    else cfg.rc, cfg.rm, cfg.re, cfg.yc, cfg.ym, cfg.ye = 70, 670, 0, 70, 670, 0 end
  else
    for i = 1, 8 do if KEYS[i] == k then cfg.preset = 4 end end
    for i = 1, 5 do if GKEYS[i] == k then cfg.gfx = 5 end end
  end
end

local function adjust(s, d)
  local k = s[2]
  if type(s[3]) == "table" then
    cfg[k] = (cfg[k] - 1 + d) % #s[3] + 1
  else
    local st, hi = s[5], s[4]
    if ALT[k] and cfg.rt == 2 then
      st = 1
      if hi > 255 then hi = 99 end
    end
    local v = cfg[k] + d * st
    if v % st ~= 0 and cfg[k] % st == 0 then v = cfg[k] + d end
    if cfg[k] == 1 and d > 0 then v = st end
    if v < s[3] then v = s[3] elseif v > hi then v = hi end
    cfg[k] = math.floor(v)
  end
  changed(k)
end

-- slowly turning whoop on the title screen
local function whoop(x0, y0, r)
  ang = ang + 0.05
  local s, c = math.sin(ang), math.cos(ang)
  local function p(x, y, z)
    local u, v = x * c - y * s, x * s + y * c
    return x0 + u * r, y0 + v * r * 0.45 - z * r
  end
  for i = 0, 3 do
    local cx, cy = (i % 2 == 0 and .55 or -.55), (i < 2 and .55 or -.55)
    local ax, ay = p(cx + .48, cy, .15)
    for k = 1, 8 do
      local a = k * 0.7854
      local bx, by = p(cx + .48 * math.cos(a), cy + .48 * math.sin(a), .15)
      lcd.drawLine(ax, ay, bx, by, SOLID, FORCE)
      ax, ay = bx, by
    end
    local bx, by
    local q = ang * 9 + i
    ax, ay = p(cx + .4 * math.cos(q), cy + .4 * math.sin(q), .16)
    bx, by = p(cx - .4 * math.cos(q), cy - .4 * math.sin(q), .16)
    lcd.drawLine(ax, ay, bx, by, SOLID, FORCE)
  end
  -- canopy and camera, nose towards +y
  local x1, y1 = p(-.2, -.25, .12)
  local x2, y2 = p(.2, -.25, .12)
  local x3, y3 = p(.14, .3, .45)
  local x4, y4 = p(-.14, .3, .45)
  lcd.drawLine(x1, y1, x2, y2, SOLID, FORCE)
  lcd.drawLine(x2, y2, x3, y3, SOLID, FORCE)
  lcd.drawLine(x3, y3, x4, y4, SOLID, FORCE)
  lcd.drawLine(x4, y4, x1, y1, SOLID, FORCE)
end

local function row(y, label, value, on, ed, w)
  if on then lcd.drawFilledRectangle(0, y - 1, w, 9, FORCE) end
  lcd.drawText(3, y, label, on and INVERS or 0)
  if value then lcd.drawText(w - 3, y, value, RIGHT + (on and INVERS or 0) + (ed and BLINK or 0)) end
end

local function title(t)
  lcd.drawFilledRectangle(0, 0, 128, 10, FORCE)
  lcd.drawText(3, 2, t, INVERS)
end

local function main(ev)
  local n = 4
  if ev == EVT_VIRTUAL_EXIT then
    if edit then edit = false else E.go(nil) end
  elseif ev == EVT_VIRTUAL_NEXT or ev == EVT_VIRTUAL_PREV then
    local d = ev == EVT_VIRTUAL_NEXT and 1 or -1
    if edit then
      if sel == 2 then cfg.track = (cfg.track - 1 + d) % #TRACKS + 1 else cfg.mode = (cfg.mode - 1 + d) % 3 + 1 end
      dirty = true
    else sel = (sel - 1 + d) % n + 1 end
  elseif ev == EVT_VIRTUAL_ENTER then
    if sel == 1 then
      if dirty then E.save() end
      E.go("game")
      return
    elseif sel == 4 then page, sel, top = "set", 1, 1; return
    else edit = not edit end
  end
  lcd.clear()
  title("FPV SIM")
  lcd.drawText(125, 2, "RF OFF", RIGHT + INVERS)
  row(15, "FLY", nil, sel == 1, false, 82)
  row(26, "Track", nil, sel == 2, false, 82)
  row(37, "Mode", nil, sel == 3, false, 82)
  row(48, "Settings", nil, sel == 4, false, 82)
  lcd.drawText(79, 27, TRACKS[cfg.track], RIGHT + SMLSIZE + (sel == 2 and INVERS or 0) + (edit and sel == 2 and BLINK or 0))
  lcd.drawText(79, 38, MODES[cfg.mode], RIGHT + SMLSIZE + (sel == 3 and INVERS or 0) + (edit and sel == 3 and BLINK or 0))
  whoop(106, 30, 17)
  if cfg.track < 5 then
    local b = E.best[cfg.track * 10 + cfg.size]
    lcd.drawText(106, 49, "BEST LAP", SMLSIZE + CENTER)
    if b then lcd.drawNumber(118, 57, b, SMLSIZE + PREC2 + RIGHT) else lcd.drawText(106, 57, "-", SMLSIZE + CENTER) end
  end
end

local function settings(ev)
  if ev == EVT_VIRTUAL_EXIT then
    if edit then edit = false else
      if dirty then E.save(); dirty = false end
      page, sel = "main", 4
      return
    end
  elseif ev == EVT_VIRTUAL_NEXT or ev == EVT_VIRTUAL_PREV then
    local d = ev == EVT_VIRTUAL_NEXT and 1 or -1
    if edit then adjust(SET[sel], d) else sel = (sel - 1 + d) % #SET + 1 end
  elseif ev == EVT_VIRTUAL_ENTER then edit = not edit end
  if sel < top then top = sel elseif sel > top + 5 then top = sel - 5 end
  lcd.clear()
  title("SETTINGS")
  lcd.drawText(125, 2, sel .. "/" .. #SET, RIGHT + INVERS)
  for i = 0, 5 do
    local s = SET[top + i]
    if s then
      local v = cfg[s[2]]
      local alt = cfg.rt == 2 and ALT[s[2]]
      local val = type(s[3]) == "table" and s[3][v] or string.format(alt and "%.2f" or "%d", alt and v / 100 or v)
      row(11 + i * 9, alt or s[1], val, top + i == sel, edit and top + i == sel, 124)
    end
  end
  lcd.drawFilledRectangle(126, 10 + math.floor((top - 1) * 36 / (#SET - 6)), 2, 17, FORCE)
end

return function(ev)
  if page == "main" then main(ev) else settings(ev) end
end

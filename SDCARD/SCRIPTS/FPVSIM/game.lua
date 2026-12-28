local E = ...
local cfg = E.cfg
local trk = E.part("tracks", cfg.track, cfg.size)
local P = E.part("phys", cfg, trk)
local draw = E.part("view", cfg, trk)
if not (trk and P and draw) then return function() end end

local getValue, getTime, floor, abs = getValue, getTime, math.floor, math.abs
local FR, TX, NU = lcd.drawFilledRectangle, lcd.drawText, lcd.drawNumber
local atan2 = math.atan2 or math.atan
local gates, ng = trk.gates, #trk.gates
local step, pose, info = P.step, P.pose, P.info
local bestKey = cfg.track * 10 + cfg.size

local function src(n)
  local f = getFieldInfo and getFieldInfo(n)
  return f and f.id or n
end
local AIL, ELE, THR, RUD = src("ail"), src("ele"), src("thr"), src("rud")
local ARM = cfg.arm > 1 and src(({ "sa", "sb", "sc", "sd", "se" })[cfg.arm - 1])
local RST = cfg.rst < 6 and src(({ "se", "sa", "sb", "sc", "sd" })[cfg.rst])

local state = "wait"              -- wait | fly | down | pause | link
local nxt = trk.free and 0 or 1
local lap, lapT, tick = 0, nil, 0 -- laps done, lap time (10 ms), race clock
local flip, banner, bannerT, bannerV = 0, nil, 0, nil
local lastRst = RST and getValue(RST) or 0
local qx, qy, qz = trk.sx, trk.sy, .02
local owed, last, nf, late, retry = 0, getTime(), cfg.fps, 0, 0
local psel = 1
local thr = 0

local function say(t, v) banner, bannerT, bannerV = t, 110, v end

local function restart()
  P.reset(trk.sx, trk.sy, .021, trk.sa)
  qx, qy, qz = trk.sx, trk.sy, .02
  nxt, lap, lapT, flip, banner = trk.free and 0 or 1, 0, nil, 0, nil
  local _, _, left = info()
  if left < 0.15 then P.charge() end
  state = "wait"
end
restart()
P.charge()

-- Betaflight stick curves, result in deg/s
local function rate(v, c, m, e)
  local a = v < 0 and -v or v
  if cfg.rt == 1 then
    e = e / 100
    local x = a * (v * v * v * v * v * e + v * (1 - e))
    local k = m - c
    if k < 0 then k = 0 end
    return v * c + k * x
  end
  c, e = c / 100, e / 100
  if e > 0 then v = v * a * a * a * e + v * (1 - e) end
  if c > 2 then c = c + 14.54 * (c - 2) end
  local f = 1 - a * m / 100
  if f < 0.01 then f = 0.01 end
  local r = 200 * c * v / f
  if r > 1998 then r = 1998 elseif r < -1998 then r = -1998 end
  return r
end

local function throttle()
  -- min_check 1050, then Betaflight throttle mid/expo
  local t = (getValue(THR) + 1024) / 2048
  t = (t - .05) / .95
  if t <= 0 then return 0 end
  if t > 1 then t = 1 end
  if cfg.te == 0 then return t end
  local m, e = cfg.tm / 100, cfg.te / 100
  local d = t - m
  local y = d > 0 and 1 - m or m
  if y <= 0 then return t end
  return m + d * (1 - e + e * d * d / (y * y))
end

local function gatePass(x, y, z)
  if nxt == 0 then return end
  local g = gates[nxt]
  local a = (qx - g[1]) * g.s + (qy - g[2]) * g.c
  local b = (x - g[1]) * g.s + (y - g[2]) * g.c
  if a < 0 and b >= 0 then
    local t = a / (a - b)
    local dx, dy, dz = qx + (x - qx) * t - g[1], qy + (y - qy) * t - g[2], qz + (z - qz) * t - g[3]
    if abs(dx * g.c - dy * g.s) < g.ho and abs(dz) < g.ho then
      if cfg.snd < 4 then playTone(1500 + nxt * 60, 60, 0, PLAY_NOW) end
      if nxt == 1 then
        if lapT then
          lapT = floor(lapT)
          lap = lap + 1
          local best = E.best[bestKey]
          if not best or lapT < best then
            E.best[bestKey] = lapT
            E.save()
            say("BEST LAP", lapT)
          else say("LAP", lapT) end
          if cfg.snd < 4 then playTone(2400, 200, 0, PLAY_NOW) end
        end
        lapT = 0
      end
      nxt = nxt % ng + 1
    end
  end
end

-- one physics slice plus one picture
local function frame(n)
  if state == "fly" or state == "wait" or state == "down" then
    local r, p, y = getValue(AIL) / 1024, getValue(ELE) / 1024, getValue(RUD) / 1024
    thr = throttle()
    local on = not ARM or getValue(ARM) > 0
    if state == "wait" and thr < .02 and on then state = "fly" end
    if state == "fly" and not on then state = "wait" end
    local flying = state == "fly"
    local tr, tp, ty = rate(r, cfg.rc, cfg.rm, cfg.re), -rate(p, cfg.rc, cfg.rm, cfg.re), rate(y, cfg.yc, cfg.ym, cfg.ye)
    if cfg.mode > 1 then
      -- level modes like Liftoff: 60 deg limit, strength 80
      local _, _, _, _, _, rz, _, _, fz, _, _, uz = pose()
      local roll = atan2(-rz, uz) * 57.3
      if fz > 1 then fz = 1 elseif fz < -1 then fz = -1 end
      local nose = math.asin(fz) * 57.3
      local er, ep = (r * 60 - roll) * 8, (-p * 60 - nose) * 8
      if cfg.mode == 2 then tr, tp = er, ep
      else
        local d = abs(r) > abs(p) and abs(r) or abs(p)
        local k = 1 - d / .75
        if k > 0 then tr, tp = tr + er * k, tp + ep * k end
      end
    end
    step(n, tr, tp, ty, thr, flying)
    local x, py, z = pose()
    if flying then
      if lapT then lapT = lapT + n / 2 end
      gatePass(x, py, z)
    end
    qx, qy, qz = x, py, z
    local spd, _, left, _, hit = info()
    if hit > 2.5 then
      if cfg.vib == 1 then playHaptic(hit > 6 and 18 or 8, 0) end
      if cfg.snd < 4 then playTone(260, 40, 0, PLAY_NOW) end
    end
    -- upside down and going nowhere
    local _, _, _, _, _, _, fx, fy, _, _, _, uz = pose()
    if uz < 0.3 and spd < 0.6 then
      flip = flip + n
      if flip > 120 then state = "down" end
      if flip > 360 then
        -- turtle mode: back on its feet where it lies
        P.reset(x, py, z + .03, atan2(fx, fy))
        flip, state = 0, "wait"
      end
    else flip = 0; if state == "down" then state = "wait" end end
    if left <= 0 and state == "fly" then say("BATTERY EMPTY") end
  end
  local a, b, c, d, e, f, g, h, i, j, k, l = pose()
  draw(a, b, c, d, e, f, g, h, i, j, k, l, nxt)
end

local function box(y, t, inv)
  local w = #t * 6 + 8
  FR(64 - w / 2, y - 3, w, 13, FORCE)
  if not inv then FR(65 - w / 2, y - 2, w - 2, 11, ERASE) end
  TX(64, y, t, CENTER + (inv and INVERS or 0))
end

local function overlay(n)
  local spd, v, left = info()
  if cfg.hud < 3 then
    local low = v < 3.4 or left < .12
    FR(0, 0, 19, 7, ERASE)
    NU(1, 1, floor(v * 10 + .5), SMLSIZE + PREC1 + (low and BLINK or 0))
    TX(lcd.getLastPos and lcd.getLastPos() or 14, 1, "V", SMLSIZE + (low and BLINK or 0))
    if lapT then
      FR(102, 0, 26, 7, ERASE)
      NU(127, 1, floor(lapT / 10), SMLSIZE + PREC1 + RIGHT)
    end
    if cfg.hud == 2 then
      FR(0, 57, 26, 7, ERASE)
      NU(1, 58, floor(spd * 3.6 + .5), SMLSIZE)
      TX(lcd.getLastPos and lcd.getLastPos() or 10, 58, "km/h", SMLSIZE)
      FR(106, 57, 22, 7, ERASE)
      TX(127, 58, "L" .. (lap + 1), SMLSIZE + RIGHT)
    end
  end
  if state == "wait" then
    if ARM and getValue(ARM) <= 0 then box(48, "ARM TO START")
    elseif thr >= .02 then box(48, "THROTTLE DOWN") end
  elseif state == "down" then box(48, "FLIPPED OVER") end
  if bannerT > 0 then
    bannerT = bannerT - n
    if bannerV then
      FR(30, 11, 68, 13, FORCE)
      TX(34, 14, banner, INVERS + SMLSIZE)
      NU(95, 14, bannerV, INVERS + PREC2 + RIGHT)
    else box(14, banner, true) end
  end
end

local PM = { "Resume", "Restart", "Main menu" }
local function pauseMenu(ev)
  if ev == EVT_VIRTUAL_NEXT then psel = psel % 3 + 1
  elseif ev == EVT_VIRTUAL_PREV then psel = (psel - 2) % 3 + 1
  elseif ev == EVT_VIRTUAL_EXIT then psel = 1; ev = EVT_VIRTUAL_ENTER end
  FR(30, 10, 68, 44, FORCE)
  FR(31, 11, 66, 42, ERASE)
  FR(31, 11, 66, 10, FORCE)
  TX(64, 13, "PAUSED", CENTER + INVERS)
  for i = 1, 3 do
    if i == psel then FR(33, 13 + i * 10, 62, 9, FORCE) end
    TX(64, 14 + i * 10, PM[i], CENTER + (i == psel and INVERS or 0))
  end
  if ev == EVT_VIRTUAL_ENTER then
    if psel == 1 then state = "wait"; if thr < .02 or not ARM then state = "fly" end
    elseif psel == 2 then restart()
    else E.go("menu") end
  end
end

return function(ev)
  local t0 = getTime()
  local el = t0 - last
  last = t0
  if el > 12 then el = 12 end

  -- the real quad is powered and listening: never let the sticks fly both
  if getRSSI() > 0 then
    state = "link"
    lcd.clear()
    FR(0, 0, 128, 12, FORCE)
    TX(64, 3, "REAL QUAD IS ON!", CENTER + INVERS)
    TX(64, 20, "Your sticks control it.", CENTER)
    TX(64, 32, "Unplug its battery", CENTER)
    TX(64, 41, "to keep playing.", CENTER)
    TX(64, 55, "[RTN] Main menu", CENTER + SMLSIZE)
    if ev == EVT_VIRTUAL_EXIT then E.go("menu") end
    return
  elseif state == "link" then state = "wait" end

  if RST then
    local v = getValue(RST)
    if v > 0 and lastRst <= 0 and state ~= "pause" then restart() end
    lastRst = v
  end

  if state == "pause" then
    frame(0)
    pauseMenu(ev)
    return
  elseif ev == EVT_VIRTUAL_EXIT then
    state, psel = "pause", 1
    return
  elseif ev == EVT_VIRTUAL_ENTER then restart() end

  tick = tick + 1
  if tick % 20 == 0 and lcd.resetBacklightTimeout then lcd.resetBacklightTimeout() end

  -- 200 Hz physics locked to the 10 ms clock; two pictures per 50 ms tick when there is time
  owed = owed + el * 2
  if nf == 2 then
    local n = floor((owed + 1) / 2)
    frame(n)
    owed = owed - n
    overlay(n)
    local used = getTime() - t0
    if used < 3 then
      late = 0
      lcd.refresh()
      while getTime() - t0 < 2 do end
      n = owed
      owed = 0
      frame(n)
      overlay(n)
    else
      late = late + 1
      if late > 3 then nf, retry = 1, 60 end
    end
  else
    local n = owed
    owed = 0
    frame(n)
    overlay(n)
    if cfg.fps == 2 then
      retry = retry - 1
      if retry <= 0 then nf, late = 2, 2 end
    end
  end

  if cfg.snd < 4 and state == "fly" then
    local _, _, _, _, _, w = info()
    if w > 300 then playTone(floor(w / 6.283), 80, 0, PLAY_BACKGROUND, 0, cfg.snd * 2 - 1) end
  end
end

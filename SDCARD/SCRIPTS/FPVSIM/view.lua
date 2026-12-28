-- 1-bit 3D view for a 128x64 LCD. Camera space: x right, y up, z forward.
-- The LCD needs about 150 ms to darken a pixel, so everything dark that moves leaves a trail. Only the
-- gates are black, things to avoid are grey, the empty room is light. All dots stay put on the screen.
local cfg, trk = ...
local LN, FR = lcd.drawLine, lcd.drawFilledRectangle
local floor = math.floor
-- constants kept local: looking up a global is slow on the radio
local ON, OFF, SOLID = FORCE, ERASE, SOLID
local NZ = 0.05
local W, D, H = trk.w, trk.l, trk.h
local boxes, gates = trk.boxes, trk.gates
local nb, ng = #boxes, #gates
local ct, st = math.cos(math.rad(cfg.cam)), math.sin(math.rad(cfg.cam))
local F = 64 / math.tan(math.rad(cfg.fov / 2))

-- racing line: dash spacing and width
local STEP, WIDE = trk.free and 4 or 2.4 * trk.k, .5 * trk.k

local ox, oy, oz                             -- camera position
local a1, a2, a3, b1, b2, b3, c1, c2, c3     -- camera right / up / forward
local X, Y, Z, U, V = {}, {}, {}, {}, {}
local L1, R1, L2, R2 = {}, {}, {}, {}
for i = 1, 64 do L1[i], R1[i], L2[i], R2[i] = 0, 0, 0, 0 end
-- greys from light to dark, one row pattern for each of 4 screen rows. The last one is the ceiling
local TONE = { 0x11, 0, 0x44, 0, 0x55, 0, 0x55, 0, 0x55, 0x22, 0x55, 0x88, 0x55, 0xAA, 0x55, 0xAA,
  0x77, 0xAA, 0xDD, 0xAA, 0x11, 0, 0, 0 }
-- shade of the long and short sides of boxes
local S1, S2 = 4, 3
if cfg.tone == 2 then S1, S2 = 5, 4 elseif cfg.tone == 3 then S1, S2 = 0, 0 end
local WARN, DASH, EDGE, BOLD = cfg.warn ~= 2, cfg.dash ~= 2, cfg.edge == 2, cfg.bold == 2
-- extra shade of boxes, then of the 4 walls, while flying towards them
local heat = {}
for i = 1, nb + 4 do heat[i] = 0 end
local ord, key = {}, {}
for i = 1, nb + ng do ord[i], key[i] = i, 0 end

-- 2D line clipped to the screen, repeated at pixel offsets a to b
local function line(x1, y1, x2, y2, a, b, st, ink)
  if x1 > x2 then x1, y1, x2, y2 = x2, y2, x1, y1 end
  local o, e = -a, 127 - b
  if x2 < o or x1 > e then return end
  if x1 < o then y1 = y1 + (o - x1) * (y2 - y1) / (x2 - x1); x1 = o end
  if x2 > e then y2 = y2 + (e - x2) * (y2 - y1) / (x2 - x1); x2 = e end
  if y1 > y2 then x1, y1, x2, y2 = x2, y2, x1, y1 end
  e = 63 - b
  if y2 < o or y1 > e then return end
  if y1 < o then x1 = x1 + (o - y1) * (x2 - x1) / (y2 - y1); y1 = o end
  if y2 > e then x2 = x2 + (e - y2) * (x2 - x1) / (y2 - y1); y2 = e end
  local dx = x2 - x1
  if dx < 0 then dx = -dx end
  if dx > y2 - y1 then
    x1, x2 = x1 + .5, x2 + .5
    for i = a, b, st do LN(x1, y1 + i, x2, y2 + i, SOLID, ink) end
  else
    y1, y2 = y1 + .5, y2 + .5
    for i = a, b, st do LN(x1 + i, y1, x2 + i, y2, SOLID, ink) end
  end
end

-- project the quad x,y,z + p,q,r + s,t,u into U,V with near clipping. Returns the number of corners
local function quad(x, y, z, p, q, r, s, t, u)
  local z2, z4 = z + r, z + u
  local z3 = z2 + u
  if z >= NZ and z2 >= NZ and z3 >= NZ and z4 >= NZ then
    local k = F / z
    U[1], V[1] = 64 + x * k, 32 - y * k
    p, q = x + p, y + q
    k = F / z2
    U[2], V[2] = 64 + p * k, 32 - q * k
    k = F / z3
    U[3], V[3] = 64 + (p + s) * k, 32 - (q + t) * k
    k = F / z4
    U[4], V[4] = 64 + (x + s) * k, 32 - (y + t) * k
    return 4
  end
  if z < NZ and z2 < NZ and z3 < NZ and z4 < NZ then return 0 end
  X[1], Y[1], Z[1] = x, y, z
  X[2], Y[2], Z[2] = x + p, y + q, z2
  X[3], Y[3], Z[3] = x + p + s, y + q + t, z3
  X[4], Y[4], Z[4] = x + s, y + t, z4
  local m = 0
  local ax, ay, az = X[4], Y[4], z4
  for i = 1, 4 do
    local bx, by, bz = X[i], Y[i], Z[i]
    if (az < NZ) ~= (bz < NZ) then
      local t = (NZ - az) / (bz - az)
      m = m + 1
      U[m], V[m] = 64 + (ax + (bx - ax) * t) * F / NZ, 32 - (ay + (by - ay) * t) * F / NZ
    end
    if bz >= NZ then
      local k = F / bz
      m = m + 1
      U[m], V[m] = 64 + bx * k, 32 - by * k
    end
    ax, ay, az = bx, by, bz
  end
  return m
end

-- rasterise convex U,V[1..m] every st-th row (st = 0: every row, or every other one on tall shapes).
-- Edges going down fill one side, edges going up the other.
-- Returns first/last row (1..64), the left/right tables and the row step
local function spans(m, A, B, st)
  local ax, ay = U[m], V[m]
  local lo, hi, le, ri = ay, ay, ax, ax
  for i = 1, m - 1 do
    local v, u = V[i], U[i]
    if v < lo then lo = v elseif v > hi then hi = v end
    if u < le then le = u elseif u > ri then ri = u end
  end
  if hi < 0 or lo > 63 or ri < 0 or le > 127 then return 1, 0 end
  -- x - x % 1 rounds down without a function call
  local r0, r1 = 1, 64
  if lo > 0 then
    r0 = lo - lo % 1
    r0 = r0 < lo and r0 + 2 or r0 + 1
  end
  if hi < 63 then r1 = hi - hi % 1 + 1 end
  if st == 0 then st = r1 - r0 > 24 and 2 or 1 end
  if st == 2 and r0 % 2 == 0 then r0 = r0 + 1 end
  if r0 > r1 then return 1, 0 end
  ay = ay + 1
  for i = 1, m do
    local bx, by = U[i], V[i] + 1
    if ay < by then
      if by >= r0 and ay <= r1 then
        local k, s = (bx - ax) / (by - ay), r0
        if ay > r0 then
          s = ay - ay % 1
          if s < ay then s = s + 1 end
          if st == 2 and (s - r0) % 2 == 1 then s = s + 1 end
        end
        ax = ax + (s - ay) * k
        k = k * st
        for r = s, by < r1 and by or r1, st do A[r] = ax; ax = ax + k end
      end
    elseif ay > by and ay >= r0 and by <= r1 then
      local k, s, x = (bx - ax) / (by - ay), r0, bx
      if by > r0 then
        s = by - by % 1
        if s < by then s = s + 1 end
        if st == 2 and (s - r0) % 2 == 1 then s = s + 1 end
      end
      x = x + (s - by) * k
      k = k * st
      for r = s, ay < r1 and ay or r1, st do B[r] = x; x = x + k end
    end
    ax, ay = bx, by
  end
  -- which side is left? ask the widest-looking middle row
  local c = (r1 - r0) / 2 / st
  c = r0 + (c - c % 1) * st
  if A[c] > B[c] then return r0, r1, B, A, st end
  return r0, r1, A, B, st
end

local function outline(m, a, b, st, ink)
  local ax, ay = U[m], V[m]
  for i = 1, m do
    local bx, by = U[i], V[i]
    line(ax, ay, bx, by, a, b, st, ink)
    ax, ay = bx, by
  end
end

-- fill polygon U,V[1..m] with a TONE (0 = none), over white or black if base is given
local function fill(m, tone, base)
  -- row 0 of this tone
  local o = tone > 0 and tone * 4 - 3
  local r0, r1, L, R, st = spans(m, L1, R1, (base or tone > 2 and tone < 6) and 0 or 2)
  if r0 > r1 then return false end
  for r = r0, r1, st do
    local l, q = L[r], R[r]
    if l < 0 then l = 0 end
    if q > 127 then q = 127 end
    if q >= l then
      local y = r - 1
      if base then
        if st == 2 then
          l = l - l % 1
          FR(l, y, q - q % 1 - l + 1, 2, base)
        else LN(l, y, q, y, SOLID, base) end
      end
      if o then
        local k = TONE[o + y % 4]
        if k > 0 then LN(l, y, q, y, k, ON) end
        if st == 2 then
          k = TONE[o + y % 4 + 1]
          if k > 0 then LN(l, y + 1, q, y + 1, k, ON) end
        end
      end
    end
  end
  return true
end

-- one box face
local function face(m, tone)
  if m >= 3 and fill(m, tone > 5 and 5 or tone, OFF) then outline(m, 0, 0, 1, ON) end
end

-- what is straight ahead on the flight path gets darker during the last second before the hit
local function aim(vx, vy, vz)
  local t, id = 1.1, 0
  if vx > .3 and (W - ox) / vx < t then t, id = (W - ox) / vx, nb + 2 elseif vx < -.3 and -ox / vx < t then t, id = -ox / vx, nb + 1 end
  if vy > .3 and (D - oy) / vy < t then t, id = (D - oy) / vy, nb + 4 elseif vy < -.3 and -oy / vy < t then t, id = -oy / vy, nb + 3 end
  if vz > 0 and (H - oz) / vz < t or vz < 0 and -oz / vz < t then id = 0; t = vz > 0 and (H - oz) / vz or -oz / vz end
  if vx < .01 and vx > -.01 then vx = .01 end
  if vy < .01 and vy > -.01 then vy = .01 end
  if vz < .01 and vz > -.01 then vz = .01 end
  for i = 1, nb do
    local b = boxes[i]
    -- 6 cm around the box for the size of the quad
    local a, e = (b[1] - .06 - ox) / vx, (b[4] + .06 - ox) / vx
    if a > e then a, e = e, a end
    if a < t and e > 0 then
      local c, d = (b[2] - .06 - oy) / vy, (b[5] + .06 - oy) / vy
      if c > d then c, d = d, c end
      if c > a then a = c end
      if d < e then e = d end
      c, d = (b[3] - .06 - oz) / vz, (b[6] + .06 - oz) / vz
      if c > d then c, d = d, c end
      if c > a then a = c end
      if d < e then e = d end
      if a < e and a < t and e > 0 then t, id = a > 0 and a or 0, i end
    end
  end
  t = (1.1 - t) * 5
  if vx * vx + vy * vy + vz * vz < 1 then id = 0 end
  for i = 1, nb + 4 do heat[i] = heat[i] + ((i == id and t or 0) - heat[i]) * .3 end
end

local function box(b, hot)
  local n1, n2 = S1 + hot, S2 + hot
  local dx, dy, dz = b[1] - ox, b[2] - oy, b[3] - oz
  local x, y, z = a1 * dx + a2 * dy + a3 * dz, b1 * dx + b2 * dy + b3 * dz, c1 * dx + c2 * dy + c3 * dz
  local w, d, h = b[4] - b[1], b[5] - b[2], b[6] - b[3]
  local p, q, r = a1 * w, b1 * w, c1 * w
  local s, t, u = a2 * d, b2 * d, c2 * d
  local e, f, g = a3 * h, b3 * h, c3 * h
  -- farthest corner behind us, or everything left/right/above/below the view
  local mz = z + (r > 0 and r or 0) + (u > 0 and u or 0) + (g > 0 and g or 0)
  if mz < NZ then return end
  local lim = mz * 64 / F
  if x + (p < 0 and p or 0) + (s < 0 and s or 0) + (e < 0 and e or 0) > lim
      or x + (p > 0 and p or 0) + (s > 0 and s or 0) + (e > 0 and e or 0) < -lim then return end
  lim = lim / 2
  if y + (q < 0 and q or 0) + (t < 0 and t or 0) + (f < 0 and f or 0) > lim
      or y + (q > 0 and q or 0) + (t > 0 and t or 0) + (f > 0 and f or 0) < -lim then return end
  if dz > 0 then face(quad(x, y, z, p, q, r, s, t, u), n1)
  elseif oz > b[6] then face(quad(x + e, y + f, z + g, p, q, r, s, t, u), hot) end
  if dx > 0 then face(quad(x, y, z, s, t, u, e, f, g), n1)
  elseif ox > b[4] then face(quad(x + p, y + q, z + r, s, t, u, e, f, g), n1) end
  if dy > 0 then face(quad(x, y, z, p, q, r, e, f, g), n2)
  elseif oy > b[5] then face(quad(x + s, y + t, z + u, p, q, r, e, f, g), n2) end
end

-- square frame with a white rim. The gate to fly through is thick, the others are thin lines.
-- kind: 1 next, 2 other, 3 free flight (thin when far away)
local function gate(g, kind)
  local dx, dy, dz = g[1] - ox, g[2] - oy, g[3] - oz
  local x, y, z = a1 * dx + a2 * dy + a3 * dz, b1 * dx + b2 * dy + b3 * dz, c1 * dx + c2 * dy + c3 * dz
  local hi, s, c = g.hi, g.s, g.c
  -- size of a pixel at that distance, and bar width in metres
  local px = (z > .3 and z or .3) / F
  local w = hi * (BOLD and .7 or .5)
  if w > 14 * px then w = 14 * px end
  if kind == 2 or kind == 3 and w < 2.4 * px then
    kind = 2
    w = px
  elseif kind == 1 then
    local n = (BOLD and 6 or 4.5) * px
    if w < n then w = n end
  end
  local ho = hi + w
  local far = z + ho * 1.5
  if far < NZ then return x, y, z end
  local lim = far * 64 / F + ho * 1.5
  if x > lim or x < -lim then return x, y, z end
  local p, q, r = a1 * c - a2 * s, b1 * c - b2 * s, c1 * c - c2 * s
  -- the bottom bar does not go below the floor
  local lo = g[3] < ho and g[3] or ho
  local v = lo + ho
  local e, f, h = p * ho, q * ho, r * ho
  local i, j, k = a3 * v, b3 * v, c3 * v
  local bx, by, bz = x - a3 * lo, y - b3 * lo, z - c3 * lo
  local m = quad(bx - e, by - f, bz - h, 2 * e, 2 * f, 2 * h, i, j, k)
  if kind == 2 then
    if m >= 3 then
      -- 1 pixel lines when it is tiny
      local n = hi > 5 * px and 1 or 0
      outline(m, -1, n + 1, n + 2, OFF)
      outline(m, 0, n, 1, ON)
    end
    return x, y, z
  end
  if m >= 3 then
    local r0, r1, LO, RO, st = spans(m, L1, R1, 0)
    outline(m, -2, 1, 1, OFF)
    local i0, i1, LI, RI = 1, 0
    local n1, n2, n3, u1, u2, u3 = p * hi, q * hi, r * hi, a3 * hi, b3 * hi, c3 * hi
    m = quad(x - n1 - u1, y - n2 - u2, z - n3 - u3, 2 * n1, 2 * n2, 2 * n3, 2 * u1, 2 * u2, 2 * u3)
    if m >= 3 then
      i0, i1, LI, RI = spans(m, L2, R2, st or 1)
      outline(m, -2, 1, 1, OFF)
    end
    for w = r0, r1, st or 1 do
      local l, r, y0 = LO[w], RO[w], w - 1
      if l < 0 then l = 0 end
      if r > 127 then r = 127 end
      if w >= i0 and w <= i1 then
        local a = RI[w]
        if a < 0 then a = 0 end
        if a <= r then
          if st == 2 then a = a - a % 1; FR(a, y0, r - r % 1 - a + 1, 2, ON) else LN(a, y0, r, y0, SOLID, ON) end
        end
        r = LI[w]
        if r > 127 then r = 127 end
      end
      if r >= l then
        if st == 2 then l = l - l % 1; FR(l, y0, r - r % 1 - l + 1, 2, ON) else LN(l, y0, r, y0, SOLID, ON) end
      end
    end
  end
  -- its side, so it does not vanish when seen edge on
  local t = dy * s - dx * c
  if t > ho or t < -ho then
    if t < 0 then e, f, h = -e, -f, -h end
    p, q, r = (a1 * s + a2 * c) * w, (b1 * s + b2 * c) * w, (c1 * s + c2 * c) * w
    m = quad(bx + e - p / 2, by + f - q / 2, bz + h - r / 2, p, q, r, i, j, k)
    if m >= 3 then fill(m, 0, ON) end
  end
  return x, y, z
end

-- dashed white line on the floor from gate g to gate h. x, y, z: room corner in camera space
local function path(g, h, x, y, z)
  local dx, dy = h[1] - g[1], h[2] - g[2]
  local len = math.sqrt(dx * dx + dy * dy)
  local n = floor(len / STEP + .5)
  if n < 1 then n = 1 end
  dx, dy = dx / n, dy / n
  local k = WIDE * n / len
  local wx, wy = dy * k, -dx * k
  -- one dash and its width in camera space
  local p, q, r = (a1 * dx + a2 * dy) / 2, (b1 * dx + b2 * dy) / 2, (c1 * dx + c2 * dy) / 2
  local s, t, u = a1 * wx + a2 * wy, b1 * wx + b2 * wy, c1 * wx + c2 * wy
  x = x + a1 * g[1] + a2 * g[2] - s / 2 + p / 2
  y = y + b1 * g[1] + b2 * g[2] - t / 2 + q / 2
  z = z + c1 * g[1] + c2 * g[2] - u / 2 + r / 2
  for i = 1, n do
    local far = z + (r > 0 and r or 0) + 1
    local lim = far * 64 / F + 1
    -- skip dashes behind, too far away or beside the view
    if far > 1 and z < 14 and x < lim + 1 and x > -lim - 1 then
      local m = quad(x, y, z, p, q, r, s, t, u)
      if m >= 3 then fill(m, 0, OFF) end
    end
    x, y, z = x + 2 * p, y + 2 * q, z + 2 * r
  end
end

-- dotted floor and ceiling. Walls are white, darker when about to hit them
local function room(nxt)
  local x, y, z = -a1 * ox - a2 * oy - a3 * oz, -b1 * ox - b2 * oy - b3 * oz, -c1 * ox - c2 * oy - c3 * oz
  local p, q, r = a1 * W, b1 * W, c1 * W
  local s, t, u = a2 * D, b2 * D, c2 * D
  local m = quad(x, y, z, p, q, r, s, t, u)
  if m >= 3 and fill(m, 2) and DASH then
    if nxt > 0 then
      path(gates[(nxt - 2) % ng + 1], gates[nxt], x, y, z)
      path(gates[nxt], gates[nxt % ng + 1], x, y, z)
    else
      for i = 1, ng do path(gates[i], gates[i % ng + 1], x, y, z) end
    end
  end
  m = quad(x + a3 * H, y + b3 * H, z + c3 * H, p, q, r, s, t, u)
  if m >= 3 then fill(m, 6) end
  local e, f, g = a3 * H, b3 * H, c3 * H
  for i = 1, 4 do
    local h = heat[nb + i]
    h = h - h % 1
    if h > 0 or EDGE then
      if i == 1 then m = quad(x, y, z, s, t, u, e, f, g)
      elseif i == 2 then m = quad(x + p, y + q, z + r, s, t, u, e, f, g)
      elseif i == 3 then m = quad(x, y, z, p, q, r, e, f, g)
      else m = quad(x + s, y + t, z + u, p, q, r, e, f, g) end
      if m >= 3 then
        if h > 0 then fill(m, h > 5 and 5 or h) end
        if EDGE then outline(m, 0, 0, 1, ON) end
      end
    end
  end
end

-- crosshair or dot with a white border, so it shows on black too
local function cross()
  if cfg.cross == 2 then
    FR(61, 29, 6, 6, OFF)
    FR(62, 30, 4, 4, ON)
    return
  end
  for i = 0, 9, 9 do
    FR(57 + i, 30, 5, 4, OFF)
    FR(62, 25 + i, 4, 5, OFF)
    FR(58 + i, 31, 3, 2, ON)
    FR(63, 26 + i, 2, 3, ON)
  end
  FR(63, 31, 2, 2, ON)
end

-- arrow at the screen edge pointing to a gate that is out of view
local function arrow(x, y, z)
  if z > 0.1 then
    local u, v = x * F / z, y * F / z
    if u > -60 and u < 60 and v > -30 and v < 30 then return end
  end
  local ax, ay = x < 0 and -x or x, y < 0 and -y or y
  if ax < 0.01 and ay < 0.01 then ax, x = 1, 1 end
  local k = ax * 20 > ay * 54 and 54 / ax or 20 / ay
  local u, v = 64 + x * k, 34 - y * k
  local n = 1 / math.sqrt(x * x + y * y)
  local dx, dy = x * n, -y * n
  FR(u - 5, v - 5, 11, 11, OFF)
  for i = 0, 6 do
    local w = (6 - i) * 0.75
    line(u + dx * (i - 3) - dy * w, v + dy * (i - 3) + dx * w, u + dx * (i - 3) + dy * w, v + dy * (i - 3) - dx * w, 0, 1, 1, ON)
  end
end

-- frees its memory when it is switched off
if cfg.arrow ~= 1 then arrow = nil end
if cfg.cross == 3 then cross = nil end
if not WARN then aim = nil end

return function(px, py, pz, rx, ry, rz, fx, fy, fz, ux, uy, uz, nxt, vx, vy, vz)
  a1, a2, a3 = rx, ry, rz
  c1, c2, c3 = fx * ct + ux * st, fy * ct + uy * st, fz * ct + uz * st
  b1, b2, b3 = ux * ct - fx * st, uy * ct - fy * st, uz * ct - fz * st
  -- camera sits on the nose
  ox, oy, oz = px + fx * .03 + ux * .015, py + fy * .03 + uy * .015, pz + fz * .03 + uz * .015
  if oz < .012 then oz = .012 end
  nxt = nxt or 0
  if aim and vx then aim(vx, vy, vz) end
  lcd.clear()
  room(nxt)
  -- painter's order, far to near
  for i = 1, nb + ng do
    local o = ord[i]
    local k
    if o > nb then
      local g = gates[o - nb]
      local dx, dy, dz = g[1] - ox, g[2] - oy, g[3] - oz
      k = dx * dx + dy * dy + dz * dz
    else
      local b = boxes[o]
      local lo, hi = b[1], b[4]
      k = ox < lo and lo - ox or ox > hi and ox - hi or 0
      lo, hi = b[2], b[5]
      local d = oy < lo and lo - oy or oy > hi and oy - hi or 0
      k = k * k + d * d
      lo, hi = b[3], b[6]
      d = oz < lo and lo - oz or oz > hi and oz - hi or 0
      k = k + d * d
    end
    local j = i - 1
    while j > 0 do
      local kj = key[j]
      if kj >= k then break end
      key[j + 1], ord[j + 1] = kj, ord[j]
      j = j - 1
    end
    key[j + 1], ord[j + 1] = k, o
  end
  local tx, ty, tz
  for i = 1, nb + ng do
    local o = ord[i]
    if o > nb then
      o = o - nb
      if o == nxt then tx, ty, tz = gate(gates[o], 1)
      else gate(gates[o], nxt == 0 and 3 or 2) end
    else
      local h = heat[o]
      box(boxes[o], h - h % 1)
    end
  end
  if tx and arrow then arrow(tx, ty, tz) end
  if cross then cross() end
end

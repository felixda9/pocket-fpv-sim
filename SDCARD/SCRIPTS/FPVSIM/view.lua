-- 1-bit 3D view for a 128x64 LCD. Camera space: x right, y up, z forward.
local cfg, trk = ...
local LN, PT, FR = lcd.drawLine, lcd.drawPoint, lcd.drawFilledRectangle
local floor = math.floor
local ON, OFF = FORCE, ERASE
local NZ = 0.05
local W, D, H = trk.w, trk.l, trk.h
local boxes, gates = trk.boxes, trk.gates
local nb, ng = #boxes, #gates
local ct, st = math.cos(math.rad(cfg.cam)), math.sin(math.rad(cfg.cam))
local F = 64 / math.tan(math.rad(cfg.fov / 2))

local ox, oy, oz                             -- camera position
local a1, a2, a3, b1, b2, b3, c1, c2, c3     -- camera right / up / forward
local X, Y, Z, U, V = {}, {}, {}, {}, {}
local L1, R1, L2, R2 = {}, {}, {}, {}
for i = 1, 64 do L1[i], R1[i], L2[i], R2[i] = 0, 0, 0, 0 end
local ord, key = {}, {}
for i = 1, nb + ng do ord[i], key[i] = i, 0 end

-- 2D line clipped to the screen
local function line(x1, y1, x2, y2, pat)
  if x1 > x2 then x1, y1, x2, y2 = x2, y2, x1, y1 end
  if x2 < 0 or x1 > 127 then return end
  if x1 < 0 then y1 = y1 - x1 * (y2 - y1) / (x2 - x1); x1 = 0 end
  if x2 > 127 then y2 = y2 + (127 - x2) * (y2 - y1) / (x2 - x1); x2 = 127 end
  if y1 > y2 then x1, y1, x2, y2 = x2, y2, x1, y1 end
  if y2 < 0 or y1 > 63 then return end
  if y1 < 0 then x1 = x1 - y1 * (x2 - x1) / (y2 - y1); y1 = 0 end
  if y2 > 63 then x2 = x2 + (63 - y2) * (x2 - x1) / (y2 - y1); y2 = 63 end
  LN(x1 + .5, y1 + .5, x2 + .5, y2 + .5, pat, ON)
end

-- 3D line, camera space, clipped to the near plane
local function seg(ax, ay, az, bx, by, bz, pat)
  if az < NZ then
    if bz < NZ then return end
    local t = (NZ - az) / (bz - az)
    ax, ay, az = ax + (bx - ax) * t, ay + (by - ay) * t, NZ
  elseif bz < NZ then
    local t = (NZ - bz) / (az - bz)
    bx, by, bz = bx + (ax - bx) * t, by + (ay - by) * t, NZ
  end
  local p, q = F / az, F / bz
  line(64 + ax * p, 32 - ay * p, 64 + bx * q, 32 - by * q, pat)
end

-- project polygon X,Y,Z[1..4] into U,V with near clipping
local function proj()
  local m = 0
  local ax, ay, az = X[4], Y[4], Z[4]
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

-- rasterise convex U,V[1..m] every st-th row. Edges going down fill one side, edges
-- going up the other. Returns first/last row (1..64) and the left/right tables.
local function spans(m, A, B, st)
  local lo, hi, le, ri = V[1], V[1], U[1], U[1]
  for i = 2, m do
    local v, u = V[i], U[i]
    if v < lo then lo = v elseif v > hi then hi = v end
    if u < le then le = u elseif u > ri then ri = u end
  end
  if hi < 0 or lo > 63 or ri < 0 or le > 127 then return 1, 0, A, B end
  local r0 = lo <= 0 and 1 or -floor(-lo) + 1
  local r1 = hi >= 63 and 64 or floor(hi) + 1
  if r0 > r1 then return 1, 0, A, B end
  local ax, ay = U[m], V[m] + 1
  for i = 1, m do
    local bx, by = U[i], V[i] + 1
    if ay ~= by then
      local T, x0, y0, y1 = A, ax, ay, by
      if ay > by then T, x0, y0, y1 = B, bx, by, ay end
      if y1 >= r0 and y0 <= r1 then
        local k = (bx - ax) / (by - ay)
        local s = y0 <= r0 and r0 or -floor(-y0)
        local e = y1 >= r1 and r1 or floor(y1)
        if st == 2 and (s - r0) % 2 == 1 then s = s + 1 end
        local x = x0 + (s - y0) * k
        k = k * st
        for r = s, e, st do T[r] = x; x = x + k end
      end
    end
    ax, ay = bx, by
  end
  -- which side is left? ask the widest-looking middle row
  local c = r0 + floor((r1 - r0) / 2 / st) * st
  if A[c] > B[c] then return r0, r1, B, A end
  return r0, r1, A, B
end

local function outline(m, pat)
  local ax, ay = U[m], V[m]
  for i = 1, m do
    local bx, by = U[i], V[i]
    line(ax, ay, bx, by, pat)
    ax, ay = bx, by
  end
end

-- one box face: white, optional light shade, black outline
local function face(shade)
  local m = proj()
  if m < 3 then return end
  local r0, r1, L, R = spans(m, L1, R1, 2)
  if r0 > r1 then return end
  for r = r0, r1, 2 do
    local l, q = L[r], R[r]
    if l < 0 then l = 0 end
    if q > 127 then q = 127 end
    if q >= l then
      FR(l, r - 1, q - l + 1, r < r1 and 2 or 1, OFF)
      if shade then
        local o = floor(r / 2) * 2
        if o > 0 then LN(l, o - 1, q, o - 1, o % 4 == 0 and 0x11 or 0x44, ON) end
      end
    end
  end
  outline(m, SOLID)
end

local function quad(x, y, z, p, q, r, s, t, u)
  X[1], Y[1], Z[1] = x, y, z
  X[2], Y[2], Z[2] = x + p, y + q, z + r
  X[3], Y[3], Z[3] = x + p + s, y + q + t, z + r + u
  X[4], Y[4], Z[4] = x + s, y + t, z + u
end

local function box(b)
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
  if dz > 0 then quad(x, y, z, p, q, r, s, t, u); face(true)
  elseif oz > b[6] then quad(x + e, y + f, z + g, p, q, r, s, t, u); face(false) end
  if dx > 0 then quad(x, y, z, s, t, u, e, f, g); face(true)
  elseif ox > b[4] then quad(x + p, y + q, z + r, s, t, u, e, f, g); face(true) end
  if dy > 0 then quad(x, y, z, p, q, r, e, f, g); face(false)
  elseif oy > b[5] then quad(x + s, y + t, z + u, p, q, r, e, f, g); face(false) end
end

local function gate(g, mode)
  local dx, dy, dz = g[1] - ox, g[2] - oy, g[3] - oz
  local x, y, z = a1 * dx + a2 * dy + a3 * dz, b1 * dx + b2 * dy + b3 * dz, c1 * dx + c2 * dy + c3 * dz
  local ho, hi, s, c = g.ho, g.hi, g.s, g.c
  local far = z + ho * 1.5
  if far < NZ then return x, y, z end
  local lim = far * 64 / F + ho * 1.5
  if x > lim or x < -lim then return x, y, z end
  local p, q, r = a1 * c - a2 * s, b1 * c - b2 * s, c1 * c - c2 * s
  local e, f, h = p * ho, q * ho, r * ho
  local i, j, k = a3 * ho, b3 * ho, c3 * ho
  -- legs down to the floor
  local d = g[3] - ho
  if d > 0.05 and (mode > 0 or z < 9) then
    local u, v, w = x - i, y - j, z - k
    local lx, ly, lz = a3 * d, b3 * d, c3 * d
    local pat = mode == 0 and DOTTED or SOLID
    seg(u - e, v - f, w - h, u - e - lx, v - f - ly, w - h - lz, pat)
    seg(u + e, v + f, w + h, u + e - lx, v + f - ly, w + h - lz, pat)
  end
  quad(x - e - i, y - f - j, z - h - k, 2 * e, 2 * f, 2 * h, 2 * i, 2 * j, 2 * k)
  local m = proj()
  if m < 3 then return x, y, z end
  local r0, r1, i0, i1, LO, RO, LI, RI = 1, 0, 1, 0
  outline(m, SOLID)
  local st = 1
  if mode > 0 then
    r0, r1, LO, RO = spans(m, L1, R1, 1)
    if r1 - r0 > 60 then st = 2 end
  elseif z > 9 then return x, y, z end
  local n = hi / ho
  e, f, h, i, j, k = e * n, f * n, h * n, i * n, j * n, k * n
  quad(x - e - i, y - f - j, z - h - k, 2 * e, 2 * f, 2 * h, 2 * i, 2 * j, 2 * k)
  m = proj()
  if m >= 3 then
    if mode == 0 then
      outline(m, SOLID)
    else
      i0, i1, LI, RI = spans(m, L2, R2, 1)
    end
  end
  for w = r0, r1, st do
    local l, o, il, ir = LO[w], RO[w], 999, -999
    if w >= i0 and w <= i1 then il, ir = LI[w], RI[w] end
    if l < 0 then l = 0 end
    if o > 127 then o = 127 end
    if il > 127 then il = 127 end
    if ir < 0 then ir = 0 end
    if st == 2 and mode == 1 then
      local n = w < r1 and 2 or 1
      if il > ir then
        if o >= l then FR(l, w - 1, o - l + 1, n, ON) end
      else
        if il >= l then FR(l, w - 1, il - l + 1, n, ON) end
        if o >= ir then FR(ir, w - 1, o - ir + 1, n, ON) end
      end
    else
      -- wrong side of the gate: half tone
      local pat = mode == 1 and SOLID or w % 2 == 0 and 0x55 or 0xAA
      if il > ir then
        if o >= l then LN(l, w - 1, o, w - 1, pat, ON) end
      else
        if il >= l then LN(l, w - 1, il, w - 1, pat, ON) end
        if o >= ir then LN(ir, w - 1, o, w - 1, pat, ON) end
      end
    end
  end
  return x, y, z
end

local function room()
  local x, y, z = -a1 * ox - a2 * oy - a3 * oz, -b1 * ox - b2 * oy - b3 * oz, -c1 * ox - c2 * oy - c3 * oz
  local p, q, r = a1 * W, b1 * W, c1 * W
  local s, t, u = a2 * D, b2 * D, c2 * D
  local e, f, g = a3 * H, b3 * H, c3 * H
  local x2, y2, z2 = x + p, y + q, z + r
  local x3, y3, z3 = x2 + s, y2 + t, z2 + u
  local x4, y4, z4 = x + s, y + t, z + u
  seg(x, y, z, x2, y2, z2, SOLID); seg(x2, y2, z2, x3, y3, z3, SOLID)
  seg(x3, y3, z3, x4, y4, z4, SOLID); seg(x4, y4, z4, x, y, z, SOLID)
  seg(x, y, z, x + e, y + f, z + g, SOLID); seg(x2, y2, z2, x2 + e, y2 + f, z2 + g, SOLID)
  seg(x3, y3, z3, x3 + e, y3 + f, z3 + g, SOLID); seg(x4, y4, z4, x4 + e, y4 + f, z4 + g, SOLID)
  x, y, z, x2, y2, z2 = x + e, y + f, z + g, x2 + e, y2 + f, z2 + g
  x3, y3, z3, x4, y4, z4 = x3 + e, y3 + f, z3 + g, x4 + e, y4 + f, z4 + g
  seg(x, y, z, x2, y2, z2, DOTTED); seg(x2, y2, z2, x3, y3, z3, DOTTED)
  seg(x3, y3, z3, x4, y4, z4, DOTTED); seg(x4, y4, z4, x, y, z, DOTTED)
end

-- dots on the floor every metre (2 m when high up): speed and height cue
local function dots()
  local s = oz > 3.5 and 2 or 1
  local n = 4
  local k = n * s * 0.85
  local gx, gy = floor((ox + c1 * k) / s) * s, floor((oy + c2 * k) / s) * s
  local x0, x1, y0, y1 = gx - n * s, gx + n * s, gy - n * s, gy + n * s
  if x0 < s then x0 = s end
  if y0 < s then y0 = s end
  if x1 > W - .5 then x1 = floor((W - .5) / s) * s end
  if y1 > D - .5 then y1 = floor((D - .5) / s) * s end
  local ys = y0 - oy
  local sa, sb, sc = a2 * s, b2 * s, c2 * s
  for wx = x0, x1, s do
    local dx = wx - ox
    local x = a1 * dx + a2 * ys - a3 * oz
    local y = b1 * dx + b2 * ys - b3 * oz
    local z = c1 * dx + c2 * ys - c3 * oz
    for _ = y0, y1, s do
      if z > 0.15 then
        local q = F / z
        local u, v = 64 + x * q, 32 - y * q
        if u >= 0 and u < 127 and v >= 0 and v < 63 then
          if z < 2.2 then FR(u, v, 2, 2, ON) else PT(u, v, ON) end
        end
      end
      x, y, z = x + sa, y + sb, z + sc
    end
  end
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
    line(u + dx * (i - 3) - dy * w, v + dy * (i - 3) + dx * w, u + dx * (i - 3) + dy * w, v + dy * (i - 3) - dx * w, SOLID)
  end
end

return function(px, py, pz, rx, ry, rz, fx, fy, fz, ux, uy, uz, nxt)
  a1, a2, a3 = rx, ry, rz
  c1, c2, c3 = fx * ct + ux * st, fy * ct + uy * st, fz * ct + uz * st
  b1, b2, b3 = ux * ct - fx * st, uy * ct - fy * st, uz * ct - fz * st
  -- camera sits on the nose
  ox, oy, oz = px + fx * .03 + ux * .015, py + fy * .03 + uy * .015, pz + fz * .03 + uz * .015
  if oz < .012 then oz = .012 end
  lcd.clear()
  dots()
  room()
  -- painter's order, far to near
  for i = 1, nb + ng do
    local o = ord[i]
    local b = o > nb and gates[o - nb] or boxes[o]
    local dx, dy, dz
    if o > nb then dx, dy, dz = b[1] - ox, b[2] - oy, b[3] - oz
    else
      dx = ox < b[1] and b[1] - ox or ox > b[4] and ox - b[4] or 0
      dy = oy < b[2] and b[2] - oy or oy > b[5] and oy - b[5] or 0
      dz = oz < b[3] and b[3] - oz or oz > b[6] and oz - b[6] or 0
    end
    local k = dx * dx + dy * dy + dz * dz
    local j = i - 1
    while j > 0 and key[j] < k do key[j + 1], ord[j + 1] = key[j], ord[j]; j = j - 1 end
    key[j + 1], ord[j + 1] = k, o
  end
  local tx, ty, tz
  nxt = nxt or 0
  for i = 1, nb + ng do
    local o = ord[i]
    if o > nb then
      local g = gates[o - nb]
      if o - nb == nxt then
        local side = (px - g[1]) * g.s + (py - g[2]) * g.c
        tx, ty, tz = gate(g, side < 0.1 and 1 or 2)
      elseif key[i] < 64 or o - nb == nxt % ng + 1 then gate(g, 0) end
    else box(boxes[o]) end
  end
  if tx then arrow(tx, ty, tz) end
end

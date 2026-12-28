-- Meteor75 Pro flight model. SI units, 200 Hz fixed step.
-- World: x right, y forward, z up.  Body axes: r(ight) f(orward) u(p).
-- Rates: wr = roll right, wp = nose up, wy = yaw right  (rad/s)
local cfg, trk = ...
local sqrt, rnd, abs = math.sqrt, math.random, math.abs

local DT = 0.005
local MASS = 0.0453                       -- 31.1 g dry + 1S 550 battery
local ARM = 0.0286                        -- 80.8 mm wheelbase
local IR, IP, IY = 1 / 2.0e-5, 1 / 2.5e-5, 1 / 3.7e-5
-- 1102 22000KV + 45 mm 3-blade: KV, effective resistance, thrust/torque per w^2
local KE, RM, KT, KQ, JM = 4.34e-4, 0.25, 1.361e-8, 7.1e-11, 3.25e-8
local A1, A2, A3, A4 = KE / RM / JM, KE * KE / RM / JM, KQ / JM, KE * 0.5 / JM
local KV = 187                            -- thrust lost to axial inflow
local RAM = 1.9e-6                        -- duct momentum drag per rad/s
local DXY, DZ = 1.0e-3, 3.9e-3            -- body drag
local HLIP = 0.006                        -- duct lip lift arm (nose rises with speed)
-- Betaflight 4.4 PID scaling with the Meteor75 Pro factory tune
local PR, PP, PY = 0.032029 * 48, 0.032029 * 50, 0.032029 * 45
local IIR, IIP, IIY = 0.244381 * 95 * DT, 0.244381 * 99 * DT, 0.244381 * 70 * DT
local DR, DP = 0.000529 * 53 / DT, 0.000529 * 60 / DT
local FR, FP, FY = 0.00013754 * 151, 0.00013754 * 157, 0.00013754 * 140
local DEG = 57.29578

-- state
local px, py, pz, vx, vy, vz
local rx, ry, rz, fx, fy, fz, ux, uy, uz
local wr, wp, wy = 0, 0, 0
local w1, w2, w3, w4 = 0, 0, 0, 0         -- FR RR RL FL
local ir, ip, iy, lgr, lgp = 0, 0, 0, 0, 0
local spr, spp, spy = 0, 0, 0
local air, spd, vbat, used, amps = false, 0, 4.3, 0, 0
local nr, np = 0, 0
local lift = 0                            -- thrust along body z (m/s2)
local hit = 0                             -- strongest impact this frame (m/s)

-- contact points: duct edges, bottom and top
local CX = { .046, .046, -.046, -.046, .046, .046, -.046, -.046 }
local CY = { .046, -.046, -.046, .046, .046, -.046, -.046, .046 }
local CZ = { -.02, -.02, -.02, -.02, .018, .018, .018, .018 }

local W, L, H = trk.w, trk.l, trk.h
local boxes, gates = trk.boxes, trk.gates
local nb, ng = {}, {}
local nnb, nng = 0, 0

local function reset(x, y, z, yaw)
  local s, c = math.sin(yaw), math.cos(yaw)
  px, py, pz, vx, vy, vz = x, y, z, 0, 0, 0
  rx, ry, rz, fx, fy, fz, ux, uy, uz = c, -s, 0, s, c, 0, 0, 0, 1
  wr, wp, wy, w1, w2, w3, w4 = 0, 0, 0, 0, 0, 0, 0
  ir, ip, iy, lgr, lgp, spr, spp, spy = 0, 0, 0, 0, 0, 0, 0, 0
  air, hit = false, 0
end

-- resolve one contact: point k, world normal n, penetration d
local function contact(k, nx, ny, nz, d)
  local bx, by, bz = CX[k], CY[k], CZ[k]
  local a, b, c = wp, wr, -wy
  local ax = rx * nx + ry * ny + rz * nz
  local ay = fx * nx + fy * ny + fz * nz
  local az = ux * nx + uy * ny + uz * nz
  -- contact point velocity in the body frame
  local cx = rx * vx + ry * vy + rz * vz + b * bz - c * by
  local cy = fx * vx + fy * vy + fz * vz + c * bx - a * bz
  local cz = ux * vx + uy * vy + uz * vz + a * by - b * bx
  local vn = cx * ax + cy * ay + cz * az
  px, py, pz = px + nx * d * 0.6, py + ny * d * 0.6, pz + nz * d * 0.6
  if vn >= 0 then return end
  if -vn > hit then hit = -vn end
  -- touching something: bleed the I-term so it cannot wind up and skitter off
  ir, ip, iy = ir * .85, ip * .85, iy * .85
  local tx, ty, tz = by * az - bz * ay, bz * ax - bx * az, bx * ay - by * ax
  local k1 = 1 / MASS + tx * tx * IP + ty * ty * IR + tz * tz * IY
  local jn = -(vn < -0.4 and 1.35 or 1) * vn / k1
  local jx, jy, jz = ax * jn, ay * jn, az * jn
  -- friction, using the effective mass along the slip direction
  cx, cy, cz = cx - vn * ax, cy - vn * ay, cz - vn * az
  local vt = sqrt(cx * cx + cy * cy + cz * cz)
  if vt > 1e-3 then
    cx, cy, cz = cx / vt, cy / vt, cz / vt
    tx, ty, tz = by * cz - bz * cy, bz * cx - bx * cz, bx * cy - by * cx
    local jt = vt / (1 / MASS + tx * tx * IP + ty * ty * IR + tz * tz * IY)
    if jt > 0.35 * jn then jt = 0.35 * jn end
    jx, jy, jz = jx - cx * jt, jy - cy * jt, jz - cz * jt
  end
  wp = wp + (by * jz - bz * jy) * IP
  wr = wr + (bz * jx - bx * jz) * IR
  wy = wy - (bx * jy - by * jx) * IY
  if wp > 35 then wp = 35 elseif wp < -35 then wp = -35 end
  if wr > 35 then wr = 35 elseif wr < -35 then wr = -35 end
  if wy > 35 then wy = 35 elseif wy < -35 then wy = -35 end
  jx, jy, jz = jx / MASS, jy / MASS, jz / MASS
  vx = vx + rx * jx + fx * jy + ux * jz
  vy = vy + ry * jx + fy * jy + uy * jz
  vz = vz + rz * jx + fz * jy + uz * jz
end

-- step() keeps the state in locals for speed: this takes what contacts need and returns what they change
local function collide(a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v)
  px, py, pz, vx, vy, vz, wr, wp, wy, ir, ip, iy = a, b, c, d, e, f, g, h, i, j, k, l
  rx, ry, rz, fx, fy, fz, ux, uy, uz, lift = m, n, o, p, q, r, s, t, u, v
  for k = 1, 8 do
    local bx, by, bz = CX[k], CY[k], CZ[k]
    local x = px + rx * bx + fx * by + ux * bz
    local y = py + ry * bx + fy * by + uy * bz
    local z = pz + rz * bx + fz * by + uz * bz
    if z < 0 then contact(k, 0, 0, 1, -z) elseif z > H then contact(k, 0, 0, -1, z - H) end
    if x < 0 then contact(k, 1, 0, 0, -x) elseif x > W then contact(k, -1, 0, 0, x - W) end
    if y < 0 then contact(k, 0, 1, 0, -y) elseif y > L then contact(k, 0, -1, 0, y - L) end
    for i = 1, nnb do
      local b = nb[i]
      if x > b[1] and x < b[4] and y > b[2] and y < b[5] and z > b[3] and z < b[6] then
        local d, nx, ny, nz = x - b[1], -1, 0, 0
        if b[4] - x < d then d, nx = b[4] - x, 1 end
        if y - b[2] < d then d, nx, ny = y - b[2], 0, -1 end
        if b[5] - y < d then d, nx, ny = b[5] - y, 0, 1 end
        if z - b[3] < d then d, nx, ny, nz = z - b[3], 0, 0, -1 end
        if b[6] - z < d then d, nx, ny, nz = b[6] - z, 0, 0, 1 end
        contact(k, nx, ny, nz, d)
      end
    end
    for i = 1, nng do
      local g = ng[i]
      local s, c, hi, ho = g.s, g.c, g.hi, g.ho
      local dx, dy, lz = x - g[1], y - g[2], z - g[3]
      local lx, ly = c * dx - s * dy, s * dx + c * dy
      if ly > -.06 and ly < .06 and lx > -ho and lx < ho and lz > -ho and lz < ho
          and not (lx > -hi and lx < hi and lz > -hi and lz < hi) then
        -- cheapest way out: along the gate axis, or into the opening
        local d, nx, ny, nz = .06 - abs(ly), 0, ly < 0 and -1 or 1, 0
        if abs(lx) > hi and abs(lz) < hi and abs(lx) - hi < d then
          d, nx, ny = abs(lx) - hi, lx > 0 and -1 or 1, 0
        elseif abs(lz) > hi and abs(lx) < hi and abs(lz) - hi < d then
          d, ny, nz = abs(lz) - hi, 0, lz > 0 and -1 or 1
        end
        contact(k, c * nx + s * ny, c * ny - s * nx, nz, d)
      end
    end
  end
  -- standing upright with little thrust: stop the feet from chattering
  if uz > .99 and lift < 6 and vz < .2 and vz > -.2 then
    local base = 0
    for i = 1, nnb do
      local b = nb[i]
      if px > b[1] and px < b[4] and py > b[2] and py < b[5] and pz > b[6] and b[6] > base then base = b[6] end
    end
    if pz - base < .024 then
      wr, wp, wy = wr * .1, wp * .1, wy * .5
      vx, vy, vz = vx * .9, vy * .9, 0
    end
  end
  return px, py, pz, vx, vy, vz, wr, wp, wy, ir, ip, iy
end

-- can the quad (radius .07) touch a nearby box or gate at all? Saves the full contact check
local function close(x, y, z)
  for i = 1, nnb do
    local b = nb[i]
    if x > b[1] - .08 and x < b[4] + .08 and y > b[2] - .08 and y < b[5] + .08 and z > b[3] - .08 and z < b[6] + .08 then return true end
  end
  for i = 1, nng do
    local g = ng[i]
    local dx, dy, s, c = x - g[1], y - g[2], g.s, g.c
    local ly = s * dx + c * dy
    if ly > -.15 and ly < .15 then
      local lx, lz, r = c * dx - s * dy, z - g[3], g.ho + .08
      if lx > -r and lx < r and lz > -r and lz < r then
        r = g.hi - .08
        if not (lx > -r and lx < r and lz > -r and lz < r) then return true end
      end
    end
  end
end

local function get()
  return px, py, pz, vx, vy, vz, wr, wp, wy, ir, ip, iy, rx, ry, rz, fx, fy, fz, ux, uy, uz, w1, w2, w3, w4, lgr, lgp, spr, spp, spy, spd
end

local function put(a, b, c, d, e, f, g, h, i, j, k, l, m, n, o, p, q, r, s, t, u, v, w, x, y, z, aa, ab, ac, ad, ae)
  px, py, pz, vx, vy, vz, wr, wp, wy, ir, ip, iy = a, b, c, d, e, f, g, h, i, j, k, l
  rx, ry, rz, fx, fy, fz, ux, uy, uz = m, n, o, p, q, r, s, t, u
  w1, w2, w3, w4, lgr, lgp, spr, spp, spy, spd = v, w, x, y, z, aa, ab, ac, ad, ae
end

-- advance n steps. tr/tp/ty: target rates (deg/s), thr 0..1
local function step(n, tr, tp, ty, thr, armed)
  hit = 0
  if n < 1 then return end -- two ticks inside one 10 ms clock step
  local px, py, pz, vx, vy, vz, wr, wp, wy, ir, ip, iy, rx, ry, rz, fx, fy, fz, ux, uy, uz, w1, w2, w3, w4, lgr, lgp, spr, spp, spy, spd = get()
  local DT, DEG, IR, IP, IY, ARM, RAM, KQ, JM = DT, DEG, IR, IP, IY, ARM, RAM, KQ, JM
  -- objects close enough to touch during this frame
  local reach = 0.12 + spd * DT * n
  nnb, nng = 0, 0
  for i = 1, #boxes do
    local b = boxes[i]
    if px > b[1] - reach and px < b[4] + reach and py > b[2] - reach and py < b[5] + reach
        and pz > b[3] - reach and pz < b[6] + reach then
      nnb = nnb + 1; nb[nnb] = b
    end
  end
  for i = 1, #gates do
    local g = gates[i]
    local r = g.ho * 1.42 + reach
    local dx, dy, dz = px - g[1], py - g[2], pz - g[3]
    if dx * dx + dy * dy + dz * dz < r * r then nng = nng + 1; ng[nng] = g end
  end
  local near = nnb + nng > 0

  local dr, dp, dy = (tr - spr) / n, (tp - spp) / n, (ty - spy) / n
  local ffr, ffp, ffy = dr * FR / DT, dp * FP / DT, dy * FY / DT
  if thr > 0.25 and armed then air = true end
  if not armed then air = false end
  local tpa = thr > 0.35 and 1 - 0.75 * (thr - 0.35) / 0.65 or 1
  local d_r, d_p = DR * tpa, DP * tpa
  -- factory tune runs 100% sag compensation: motors see 3.5 V until the pack drops below it
  local ve = vbat < 3.5 and vbat or 3.5
  local rmp = 1 / MASS

  -- prop wash: sinking into your own air with little forward speed
  local va = vx * ux + vy * uy + vz * uz
  local side = spd * spd - va * va
  local pw = (-va - 1.2) * 0.3 * (1 - side * 0.05)
  if pw > 0 and armed then
    if pw > 1 then pw = 1 end
    nr = nr * 0.5 + (rnd() - 0.5) * 3.0e-3 * pw
    np = np * 0.5 + (rnd() - 0.5) * 3.0e-3 * pw
  else nr, np, pw = 0, 0, 0 end
  local kth = KT * (1 - 0.12 * pw)
  -- ground effect
  if pz < 0.25 and uz > 0.7 then
    local q = 0.03 / (pz + 0.02)
    kth = kth * (1 + 0.12 * q * q)
  end

  local v1, v2, v3, v4, o1, o2, o3, o4
  local A1, A2, A3, A4, KV, DXY, DZ, HLIP = A1, A2, A3, A4, KV, DXY, DZ, HLIP
  local PR, PP, PY, IIR, IIP, IIY = PR, PP, PY, IIR, IIP, IIY
  local nr, np, air = nr, np, air
  local x1, y1, z1 = W - .08, L - .08, H - .08
  for _ = 1, n do
    spr, spp, spy = spr + dr, spp + dp, spy + dy
    if armed then
      -- Betaflight rate PID (deg/s in, motor fraction out)
      local gr, gp, gy = wr * DEG, wp * DEG, wy * DEG
      local er, ep, ey = spr - gr, spp - gp, spy - gy
      if air then
        ir, ip, iy = ir + er * IIR, ip + ep * IIP, iy + ey * IIY
        if ir > 400 then ir = 400 elseif ir < -400 then ir = -400 end
        if ip > 400 then ip = 400 elseif ip < -400 then ip = -400 end
        if iy > 400 then iy = 400 elseif iy < -400 then iy = -400 end
      else ir, ip, iy = 0, 0, 0 end
      local cr = (PR * er + ir - d_r * (gr - lgr) + ffr) * 0.001
      local cp = (PP * ep + ip - d_p * (gp - lgp) + ffp) * 0.001
      local cy = (PY * ey + iy + ffy) * 0.001
      lgr, lgp = gr, gp
      if cy > 0.4 then cy = 0.4 elseif cy < -0.4 then cy = -0.4 end
      -- quad X mixer with airmode
      o1, o2, o3, o4 = cp - cr + cy, -cr - cp - cy, cr - cp + cy, cr + cp - cy
      local hi, lo = o1, o1
      if o2 > hi then hi = o2 elseif o2 < lo then lo = o2 end
      if o3 > hi then hi = o3 elseif o3 < lo then lo = o3 end
      if o4 > hi then hi = o4 elseif o4 < lo then lo = o4 end
      local t = thr
      if hi - lo > 1 then
        local s = 1 / (hi - lo)
        o1, o2, o3, o4, t = o1 * s, o2 * s, o3 * s, o4 * s, -lo * s
      elseif t + hi > 1 then t = 1 - hi
      elseif t + lo < 0 and air then t = -lo end
      -- 6% motor idle
      o1, o2, o3, o4 = .06 + .94 * (t + o1), .06 + .94 * (t + o2), .06 + .94 * (t + o3), .06 + .94 * (t + o4)
      if not air then
        -- airmode only starts after take-off
        if o1 < .06 then o1 = .06 end
        if o2 < .06 then o2 = .06 end
        if o3 < .06 then o3 = .06 end
        if o4 < .06 then o4 = .06 end
      end
    else o1, o2, o3, o4 = 0, 0, 0, 0 end

    -- motors: back-EMF, resistance, prop load, rotor inertia
    v1, v2, v3, v4 = o1 * ve, o2 * ve, o3 * ve, o4 * ve
    local e1 = A1 * v1 - A2 * w1 - A3 * w1 * w1 - A4
    local e2 = A1 * v2 - A2 * w2 - A3 * w2 * w2 - A4
    local e3 = A1 * v3 - A2 * w3 - A3 * w3 * w3 - A4
    local e4 = A1 * v4 - A2 * w4 - A3 * w4 * w4 - A4
    w1, w2, w3, w4 = w1 + e1 * DT, w2 + e2 * DT, w3 + e3 * DT, w4 + e4 * DT
    if w1 < 0 then w1, e1 = 0, 0 end
    if w2 < 0 then w2, e2 = 0, 0 end
    if w3 < 0 then w3, e3 = 0, 0 end
    if w4 < 0 then w4, e4 = 0, 0 end

    -- air speed in the body frame, thrust, drag
    local bx, by, bz = vx * rx + vy * ry + vz * rz, vx * fx + vy * fy + vz * fz, vx * ux + vy * uy + vz * uz
    local inflow = bz * KV
    local t1, t2 = kth * w1 * (w1 - inflow), kth * w2 * (w2 - inflow)
    local t3, t4 = kth * w3 * (w3 - inflow), kth * w4 * (w4 - inflow)
    local ram = RAM * (w1 + w2 + w3 + w4)
    local d = ram + DXY * spd
    local ax, ay, az = -d * bx * rmp, -d * by * rmp, (t1 + t2 + t3 + t4 - DZ * spd * bz) * rmp

    -- moments
    wr = wr + ((t3 + t4 - t1 - t2) * ARM - ram * HLIP * bx + nr) * IR * DT
    wp = wp + ((t1 + t4 - t2 - t3) * ARM + ram * HLIP * by + np) * IP * DT
    wy = wy + (KQ * (w1 * w1 + w3 * w3 - w2 * w2 - w4 * w4) + JM * (e1 + e3 - e2 - e4)) * IY * DT

    vx = vx + (rx * ax + fx * ay + ux * az) * DT
    vy = vy + (ry * ax + fy * ay + uy * az) * DT
    vz = vz + (rz * ax + fz * ay + uz * az - 9.81) * DT
    px, py, pz = px + vx * DT, py + vy * DT, pz + vz * DT

    local a, b, c = wp * DT, wr * DT, -wy * DT
    rx, ry, rz, fx, fy, fz, ux, uy, uz =
      rx + c * fx - b * ux, ry + c * fy - b * uy, rz + c * fz - b * uz,
      fx - c * rx + a * ux, fy - c * ry + a * uy, fz - c * rz + a * uz,
      ux + b * rx - a * fx, uy + b * ry - a * fy, uz + b * rz - a * fz

    if pz < .08 or pz > z1 or px < .08 or px > x1 or py < .08 or py > y1 or near and close(px, py, pz) then
      px, py, pz, vx, vy, vz, wr, wp, wy, ir, ip, iy =
        collide(px, py, pz, vx, vy, vz, wr, wp, wy, ir, ip, iy, rx, ry, rz, fx, fy, fz, ux, uy, uz, az)
    end
  end

  -- keep the attitude orthonormal
  local s = 1 / sqrt(ux * ux + uy * uy + uz * uz)
  ux, uy, uz = ux * s, uy * s, uz * s
  s = rx * ux + ry * uy + rz * uz
  rx, ry, rz = rx - ux * s, ry - uy * s, rz - uz * s
  s = 1 / sqrt(rx * rx + ry * ry + rz * rz)
  rx, ry, rz = rx * s, ry * s, rz * s
  fx, fy, fz = uy * rz - uz * ry, uz * rx - ux * rz, ux * ry - uy * rx
  spd = sqrt(vx * vx + vy * vy + vz * vz)
  put(px, py, pz, vx, vy, vz, wr, wp, wy, ir, ip, iy, rx, ry, rz, fx, fy, fz, ux, uy, uz, w1, w2, w3, w4, lgr, lgp, spr, spp, spy, spd)

  -- battery: 550 mAh LiHV, 30 mOhm pack + plug, 0.7 A for camera/VTX/FC
  local i = 0.7
  if armed then
    i = i + (o1 * (v1 - KE * w1) + o2 * (v2 - KE * w2) + o3 * (v3 - KE * w3) + o4 * (v4 - KE * w4)) / RM
    if i < 0.7 then i = 0.7 end
  end
  amps = amps + (i - amps) * 0.4
  if cfg.batt == 1 then used = used + i * n * DT / 1980 end
  local left = 1 - used
  local ocv
  if left > 0.85 then ocv = 4.02 + (left - 0.85) * 1.9
  elseif left > 0.1 then ocv = 3.62 + (left - 0.1) * 0.533
  else ocv = 3.62 + (left - 0.1) * 6 end
  if ocv < 2.6 then ocv = 2.6 end
  vbat = ocv - amps * 0.03
end

return {
  reset = reset, step = step,
  pose = function() return px, py, pz, rx, ry, rz, fx, fy, fz, ux, uy, uz end,
  info = function() return spd, vbat, 1 - used, amps, hit, (w1 + w2 + w3 + w4) * 0.25 end,
  rates = function() return wr * DEG, wp * DEG, wy * DEG end,
  vel = function() return vx, vy, vz end,
  charge = function() used, vbat, amps = 0, 4.3, 0 end,
}

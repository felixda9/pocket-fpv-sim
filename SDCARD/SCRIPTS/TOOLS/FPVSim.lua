local toolName = "TNS| FPV Sim|TNE"
-- Meteor75 Pro simulator for 128x64 EdgeTX radios. Files live in /SCRIPTS/FPVSIM
local DIR = "/SCRIPTS/FPVSIM/"
-- every setting is a whole number so it saves as key=value
local cfg = { v = 2, track = 1, mode = 1, size = 1, cam = 30, fov = 120, arm = 1, rst = 1,
  -- stock Liftoff: Micro Drones rates (Betaflight type 1.30 / 0.73 / 0.30, yaw 1.00)
  preset = 1, rt = 2, rc = 130, rm = 73, re = 30, yc = 100, ym = 73, ye = 30, tm = 50, te = 0,
  batt = 1, snd = 4, vib = 1, hud = 1, fps = 2, arrow = 2 }
local E = { cfg = cfg, best = {}, dir = DIR }
local run, nextScreen, err
local rf, rfRestore

local function load_cfg()
  local f = io.open(DIR .. "config.txt", "r")
  if not f then return end
  local s = io.read(f, 1500) or ""
  io.close(f)
  cfg.v = 1
  for k, v in string.gmatch(s, "(%w+)=(%-?%d+)") do
    local t = string.match(k, "^best(%d+)$")
    if t then E.best[tonumber(t)] = tonumber(v)
    elseif cfg[k] then cfg[k] = tonumber(v) end
  end
  -- settings saved by the first version: move to the new defaults once
  if cfg.v < 2 then
    cfg.v, cfg.snd = 2, 4
    if cfg.fov == 110 then cfg.fov = 120 end
  end
end

function E.save()
  local f = io.open(DIR .. "config.txt", "w")
  if not f then return end
  for k, v in pairs(cfg) do io.write(f, k, "=", string.format("%d", v), "\n") end
  for k, v in pairs(E.best) do io.write(f, "best", string.format("%d", k), "=", string.format("%d", v), "\n") end
  io.close(f)
end

function E.part(name, ...)
  local path = DIR .. name .. ".lua"
  -- the first load compiles and saves a copy without debug data, which needs far less memory
  local c, e = loadScript(path)
  c = nil
  collectgarbage()
  c = loadScript(path, "b")
  if not c then c, e = loadScript(path) end
  if not c then err = e or "?"; return nil end
  return c(...)
end

-- switch screen: "menu", "game", or nil to leave the tool
function E.go(name) nextScreen = name or "quit" end

local function init()
  load_cfg()
  rf, rfRestore = E.part("rf")
  nextScreen = "menu"
end

local function rfScreen(live)
  lcd.clear()
  lcd.drawFilledRectangle(0, 0, 128, 12, FORCE)
  lcd.drawText(64, 3, live and "REAL QUAD IS ON!" or "TRANSMITTER IS ON", CENTER + INVERS)
  lcd.drawText(64, 21, live and "Unplug its battery" or "Pick a model with its", CENTER)
  lcd.drawText(64, 31, live and "to start the sim." or "RF module set to OFF.", CENTER)
  lcd.drawText(64, 52, "[RTN] Exit", CENTER)
end

local step = 0
local function main(ev)
  if err then
    lcd.clear()
    lcd.drawText(1, 1, "FPV Sim could not load:")
    lcd.drawText(1, 14, string.sub(err, -40, -21), SMLSIZE)
    lcd.drawText(1, 22, string.sub(err, -20), SMLSIZE)
    lcd.drawText(1, 40, "Copy the FPVSIM folder", SMLSIZE)
    lcd.drawText(1, 48, "to /SCRIPTS on the SD card", SMLSIZE)
    return ev == EVT_VIRTUAL_EXIT and 1 or 0
  end
  local s = rf()
  if nextScreen == "quit" or (s ~= "off" and ev == EVT_VIRTUAL_EXIT) then
    rfRestore()
    return 1
  end
  if s ~= "off" then
    rfScreen(s == "live")
    return 0
  end
  if nextScreen then
    -- one tick to show the message, then load
    if step == 0 then
      run = nil
      collectgarbage()
      if nextScreen == "game" then
        lcd.clear()
        lcd.drawText(43, 28, "Loading...")
      end
      step = 1
      return 0
    end
    step = 0
    local n = nextScreen
    nextScreen = nil
    run = E.part(n, E)
    return 0
  end
  if run then run(ev) end
  return 0
end

return { init = init, run = main }

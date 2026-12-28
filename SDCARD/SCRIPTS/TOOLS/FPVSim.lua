local toolName = "TNS| FPV Sim|TNE"
-- Meteor75 Pro simulator for 128x64 EdgeTX radios. Files live in /SCRIPTS/FPVSIM
local DIR = "/SCRIPTS/FPVSIM/"
local app, close, err

-- Compiling a part takes far more memory than running it. So after an install the parts are compiled
-- one by one, biggest first, before anything else is loaded. Mode "b" = compiled copy only
local PARTS = { "phys", "view", "game", "menu", "main", "rf", "tracks" }
local part, shown = 1, false

local function fail(e) err = err or e end

-- true when every part has an up to date compiled copy
local function prepare()
  while PARTS[part] do
    local path = DIR .. PARTS[part] .. ".lua"
    collectgarbage()
    if not loadScript(path, "b") then
      if not shown then
        lcd.clear()
        lcd.drawText(64, 22, "Getting ready...", CENTER)
        lcd.drawRectangle(24, 36, 80, 7, FORCE)
        lcd.drawFilledRectangle(24, 36, part * 11, 7, FORCE)
        shown = true
        return false
      end
      shown = false
      collectgarbage()
      local c, e = loadScript(path)
      if not c then fail(e or "?"); return false end
    end
    part = part + 1
  end
  return true
end

local function run(ev)
  if err then
    local mem = string.find(err, "memory")
    lcd.clear()
    lcd.drawText(1, 1, "FPV Sim could not load:")
    lcd.drawText(1, 14, string.sub(err, -40, -21), SMLSIZE)
    lcd.drawText(1, 22, string.sub(err, -20), SMLSIZE)
    lcd.drawText(1, 40, mem and "Turn the radio off and on," or "Copy the FPVSIM folder", SMLSIZE)
    lcd.drawText(1, 48, mem and "then open it again." or "to /SCRIPTS on the SD card", SMLSIZE)
    if ev ~= EVT_VIRTUAL_EXIT then return 0 end
    if close then close() end
    return 1
  end
  if app then return app(ev) end
  if ev == EVT_VIRTUAL_EXIT then return 1 end
  if prepare() then
    prepare, PARTS = nil, nil
    collectgarbage()
    local c, e = loadScript(DIR .. "main.lua", "b")
    if c then app, close = c(DIR, fail) else fail(e or "?") end
  end
  return 0
end

return { run = run }

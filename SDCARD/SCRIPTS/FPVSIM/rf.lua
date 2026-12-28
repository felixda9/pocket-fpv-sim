-- Keeps the transmitter off while the sim is open.
-- Returns check() -> "off", "live" (a quad is connected) or "manual" (cannot switch off safely), and restore()
local CRSF = 5
local saved = {} -- module index -> settings to put back
local auto = false
if getVersion and model.setModule then
  -- only up to 2.10: newer versions save the model before closing scripts at power off
  local _, _, maj, min, _, os = getVersion()
  auto = os == "EdgeTX" and maj == 2 and min >= 8 and min <= 10
end

-- the model file's "moduleData" part
local function moduleText()
  local name = model.getInfo().filename
  local f = name and io.open("/MODELS/" .. name, "r")
  if not f then return "" end
  local s, on = "\n", false
  for _ = 1, 80 do
    local c = io.read(f, 256)
    if not c or #c == 0 then break end
    s = s .. c
    if not on then
      local a = string.find(s, "\nmoduleData:", 1, true)
      if a then s, on = string.sub(s, a + 1), true else s = string.sub(s, -14) end
    end
    if on then
      local b = string.find(s, "\n%a")
      if b then s = string.sub(s, 1, b); break end
    end
  end
  io.close(f)
  return on and s or ""
end

-- switching a module off wipes its settings, so only do it when scripts can restore all of them
local function restorable(i)
  local s = moduleText()
  local a, b = string.find(s, "\n   " .. string.format("%d", i) .. ":", 1, true)
  if not a then return false end
  local e = string.find(s, "\n   %d", b)
  for k, v in string.gmatch(string.sub(s, b + 1, e), "(%w+): *([%w_,%-]+)") do
    if k ~= "type" and k ~= "subType" and k ~= "channelsStart" and k ~= "channelsCount"
        and v ~= "0" and v ~= "NOT_SET" then return false end
  end
  return true
end

local function restore()
  for i, m in pairs(saved) do
    model.setModule(i, { Type = m.Type })
    model.setModule(i, { subType = m.subType, firstChannel = m.firstChannel, channelsCount = m.channelsCount })
    saved[i] = nil
  end
end
-- also runs when the script is killed or the radio is switched off
local guard = setmetatable({}, { __gc = restore })

local state, last = nil, -100
local function check()
  local t = getTime()
  if state and t - last < 30 then return state end
  last = t
  state = "off"
  for i = 0, 1 do
    local m = model.getModule(i)
    if saved[i] then
      model.setModule(i, {}) -- puts off saving the model, so "off" never reaches the SD card
    elseif m and m.Type ~= 0 then
      if getRSSI() > 0 then state = "live"
      elseif guard and auto and m.Type == CRSF and restorable(i) then
        saved[i] = m
        model.setModule(i, { Type = 0 })
      else state = "manual" end
    end
  end
  return state
end

return check, restore

-- InDrop: per-device pointer settings saved by the InDrop bar widget.
-- Installed to ~/.config/hypr/indrop.lua and loaded from hyprland.lua with:
--   require("default.hypr.require_optional").module("hypr.indrop")
-- The settings live in ~/.config/hypr/indrop.devices as plain data
-- (device<TAB>key<TAB>value). Device names come from USB/Bluetooth descriptors,
-- so they are only ever read as strings and passed to hl.device(); nothing in
-- the data file is executed. Unknown keys and out-of-range values are ignored.

local config_home = os.getenv("XDG_CONFIG_HOME")
if not config_home or config_home == "" then
  config_home = (os.getenv("HOME") or "") .. "/.config"
end
local data_file = config_home .. "/hypr/indrop.devices"

local function bool(v)
  if v == "true" then return true end
  if v == "false" then return false end
  return nil
end

local function num(lo, hi, integer)
  return function(v)
    local n = tonumber(v)
    if not n or not (n >= lo and n <= hi) then return nil end
    if integer and math.floor(n) ~= n then return nil end
    return n
  end
end

local function enum(options)
  local set = {}
  for _, o in ipairs(options) do set[o] = true end
  return function(v) if set[v] then return v end return nil end
end

-- Must match KEYS in the plugin's bin/indrop.
local keys = {
  sensitivity = num(-1, 1),
  accel_profile = enum({ "adaptive", "flat" }),
  natural_scroll = bool,
  scroll_factor = num(0.05, 5),
  left_handed = bool,
  tap_to_click = bool,
  clickfinger_behavior = bool,
  disable_while_typing = bool,
  drag_lock = num(0, 2, true),
  drag_3fg = num(0, 2, true),
  tap_and_drag = bool,
  tap_button_map = enum({ "lrm", "lmr" }),
  middle_button_emulation = bool,
  scroll_method = enum({ "2fg", "edge", "on_button_down", "no_scroll" }),
  scroll_button = num(0, 767, true),
  scroll_button_lock = bool,
}

local file = io.open(data_file, "r")
if not file then return end

local devices, order = {}, {}
for raw_line in file:lines() do
  local line = raw_line:gsub("\r$", "")
  if line ~= "" and line:sub(1, 1) ~= "#" then
    local name, key, value = line:match("^([^\t]+)\t([^\t]+)\t([^\t]*)$")
    local parse = key and keys[key]
    if name and parse and not name:find("[%c]") then
      local v = parse(value)
      if v ~= nil then
        if not devices[name] then
          devices[name] = { name = name }
          table.insert(order, name)
        end
        devices[name][key] = v
      end
    end
  end
end
file:close()

for _, name in ipairs(order) do
  pcall(hl.device, devices[name])
  -- A device Hyprland rejects is skipped; the rest still apply.
end

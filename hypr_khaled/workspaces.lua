-- Continuous split workspaces across monitors:
--   Workspaces 1-2  -> Laptop internal display (eDP/LVDS/DSI)
--   Workspaces 3-6+ -> Extended external monitor (falls back to laptop when unplugged)
--
-- Overrides Omarchy 4.5's default 10-per-monitor block scheme
-- (default/hypr/monitor-workspaces.lua) while preserving its o.workspaces API.

require("default.hypr.helpers")

local LAPTOP_MAX = 2
local EXTENDED_DEFAULT = 3
local MAX_WORKSPACES = 10

local M = o.workspaces or {}
M.laptop_max = LAPTOP_MAX
M.extended_max = 6

local function is_internal(monitor)
  return monitor.name:match("^eDP") ~= nil
    or monitor.name:match("^LVDS") ~= nil
    or monitor.name:match("^DSI") ~= nil
end

local function regular(workspace)
  return workspace ~= nil and not workspace.special and workspace.id > 0
end

local function get_monitors(gone)
  local laptop = nil
  local externals = {}

  for _, monitor in ipairs(hl.get_monitors()) do
    if not monitor.is_mirror and monitor.name ~= gone then
      if is_internal(monitor) then
        if not laptop then
          laptop = monitor
        end
      else
        externals[#externals + 1] = monitor
      end
    end
  end

  table.sort(externals, function(a, b)
    return a.id < b.id
  end)

  return laptop, externals[1]
end

local function owner_monitor(id, laptop, extended)
  if id <= LAPTOP_MAX then
    return laptop or extended
  end
  return extended or laptop
end

local function range_for_monitor(monitor, laptop, extended)
  if laptop and extended then
    if monitor.name == laptop.name then
      return 1, LAPTOP_MAX, 1
    else
      return LAPTOP_MAX + 1, MAX_WORKSPACES, EXTENDED_DEFAULT
    end
  end
  return 1, MAX_WORKSPACES, 1
end

local function home_workspace(monitor, laptop, extended)
  local low, high, fallback = range_for_monitor(monitor, laptop, extended)
  local best = nil

  for _, ws in ipairs(hl.get_workspaces()) do
    if regular(ws)
      and ws.id >= low
      and ws.id <= high
      and ws.monitor
      and ws.monitor.name == monitor.name
      and (not best or ws.id < best)
    then
      best = ws.id
    end
  end

  return best or fallback
end

local function show_on_monitor(monitor, id)
  local ws = hl.get_workspace(id)

  if ws and ws.monitor and ws.monitor.name ~= monitor.name then
    hl.dispatch(hl.dsp.workspace.move({ workspace = tostring(id), monitor = monitor.name }))
    ws = hl.get_workspace(id)
  end

  if ws then
    monitor:set_workspace({ workspace = ws.name })
  else
    hl.dispatch(hl.dsp.focus({ monitor = monitor.name }))
    hl.dispatch(hl.dsp.focus({ workspace = tostring(id) }))
  end
end

local function settle_monitors(laptop, extended)
  if not (laptop and extended) then
    return false
  end

  local changed = false
  for _, monitor in ipairs({ laptop, extended }) do
    local low, high = range_for_monitor(monitor, laptop, extended)
    local active = monitor.active_workspace
    if not regular(active) or active.id < low or active.id > high then
      show_on_monitor(monitor, home_workspace(monitor, laptop, extended))
      changed = true
    end
  end

  return changed
end

-- Migrate any workspaces > 10 left over from Omarchy's 11-20 block scheme
-- into free slots in 3..10 so open windows keep a clean 3..6 workspace number.
local function migrate_legacy_blocks()
  local high_workspaces = {}
  for _, ws in ipairs(hl.get_workspaces()) do
    if regular(ws) and ws.id > MAX_WORKSPACES and (ws.windows or 0) > 0 then
      high_workspaces[#high_workspaces + 1] = ws
    end
  end

  if #high_workspaces == 0 then
    return false
  end

  table.sort(high_workspaces, function(a, b)
    return a.id < b.id
  end)

  local changed = false
  for _, ws in ipairs(high_workspaces) do
    for candidate = EXTENDED_DEFAULT, MAX_WORKSPACES do
      if not hl.get_workspace(candidate) then
        hl.dispatch(hl.dsp.workspace.change_id({ workspace = tostring(ws.id), id = candidate }))
        changed = true
        break
      end
    end
  end

  return changed
end

local function action(fn, expression)
  o.bind_expressions[fn] = expression
  return fn
end

local function literal(value)
  if value == nil then
    return "nil"
  end
  return string.format("%q", value)
end

function M.workspace_id(_, slot)
  return slot
end

function M.focus(slot)
  return action(function()
    local laptop, extended = get_monitors()
    local target = owner_monitor(slot, laptop, extended)
    if not target then
      return
    end

    local ws = hl.get_workspace(slot)
    if ws and ws.monitor and ws.monitor.name ~= target.name then
      hl.dispatch(hl.dsp.workspace.move({ workspace = tostring(slot), monitor = target.name }))
      settle_monitors(laptop, extended)
    end

    if not target.focused then
      hl.dispatch(hl.dsp.focus({ monitor = target.name }))
    end

    hl.dispatch(hl.dsp.focus({ workspace = tostring(slot) }))
  end, "o.workspaces.focus(" .. slot .. ")")
end

function M.move_window(slot, follow)
  return action(function()
    local window = hl.get_active_window()
    if not window then
      return
    end

    local laptop, extended = get_monitors()
    local target = owner_monitor(slot, laptop, extended)
    local prev_monitor = hl.get_active_monitor()

    hl.dispatch(hl.dsp.window.move({
      workspace = tostring(slot),
      follow = false,
      window = "address:" .. window.address,
    }))

    local ws = hl.get_workspace(slot)
    if target and ws and ws.monitor and ws.monitor.name ~= target.name then
      hl.dispatch(hl.dsp.workspace.move({ workspace = tostring(slot), monitor = target.name }))
      settle_monitors(laptop, extended)
    end

    if follow ~= false then
      if target and not target.focused then
        hl.dispatch(hl.dsp.focus({ monitor = target.name }))
      end
      hl.dispatch(hl.dsp.focus({ workspace = tostring(slot) }))
      hl.dispatch(hl.dsp.focus({ window = "address:" .. window.address }))
    elseif prev_monitor and not prev_monitor.focused then
      hl.dispatch(hl.dsp.focus({ monitor = prev_monitor.name }))
    end
  end, "o.workspaces.move_window(" .. slot .. (follow == false and ", false" or "") .. ")")
end

function M.move_to_monitor(direction)
  return action(function()
    local ws = hl.get_active_workspace()
    if not regular(ws) then
      return
    end

    local target = hl.get_monitor(direction)
    if not target then
      return
    end

    local laptop, extended = get_monitors()
    local from = hl.get_active_monitor()
    local old_id = ws.id

    hl.dispatch(hl.dsp.workspace.move({ monitor = target.name }))

    local moved = hl.get_workspace(old_id)
    if not moved or not moved.monitor or (from and moved.monitor.name == from.name) then
      return
    end

    local low, high = range_for_monitor(target, laptop, extended)
    local new_id = old_id
    if old_id < low or old_id > high then
      for candidate = low, high do
        if not hl.get_workspace(candidate) then
          hl.dispatch(hl.dsp.workspace.change_id({ workspace = tostring(old_id), id = candidate }))
          new_id = candidate
          break
        end
      end
    end

    settle_monitors(laptop, extended)
    hl.dispatch(hl.dsp.focus({ monitor = target.name }))
    hl.dispatch(hl.dsp.focus({ workspace = tostring(new_id) }))
  end, "o.workspaces.move_to_monitor(" .. literal(direction) .. ")")
end

function M.reconcile(_, gone)
  local laptop, extended = get_monitors(gone)
  if not laptop and not extended then
    return
  end

  local focused_window = hl.get_active_window()
  local focused_monitor = hl.get_active_monitor()
  local focused_name = focused_monitor and focused_monitor.name
  local changed = migrate_legacy_blocks()

  for _, ws in ipairs(hl.get_workspaces()) do
    if regular(ws) and ws.monitor and (ws.windows or 0) > 0 then
      local target = owner_monitor(ws.id, laptop, extended)
      if target and ws.monitor.name ~= target.name then
        hl.dispatch(hl.dsp.workspace.move({ workspace = tostring(ws.id), monitor = target.name }))
        changed = true
      end
    end
  end

  if settle_monitors(laptop, extended) then
    changed = true
  end

  if changed then
    if focused_window and hl.get_window("address:" .. focused_window.address) then
      hl.dispatch(hl.dsp.focus({ window = "address:" .. focused_window.address }))
    elseif focused_name and focused_name ~= gone and hl.get_monitor(focused_name) then
      hl.dispatch(hl.dsp.focus({ monitor = focused_name }))
    end
  end
end

o.workspaces = M

-- Rebind SUPER + 1..0 (and SHIFT / SHIFT+ALT variants) to continuous workspaces
-- 1-2 on laptop and 3-6+ on extended monitor.
for workspace = 1, MAX_WORKSPACES do
  local key = "code:" .. tostring(workspace + 9)
  o.rebind("SUPER + " .. key, "Switch to workspace " .. workspace, M.focus(workspace))
  o.rebind("SUPER + SHIFT + " .. key, "Move window to workspace " .. workspace, M.move_window(workspace))
  o.rebind("SUPER + SHIFT + ALT + " .. key, "Move window silently to workspace " .. workspace, M.move_window(workspace, false))
end

o.rebind("SUPER + SHIFT + ALT + LEFT", "Move workspace to left monitor", M.move_to_monitor("l"))
o.rebind("SUPER + SHIFT + ALT + RIGHT", "Move workspace to right monitor", M.move_to_monitor("r"))
o.rebind("SUPER + SHIFT + ALT + UP", "Move workspace to up monitor", M.move_to_monitor("u"))
o.rebind("SUPER + SHIFT + ALT + DOWN", "Move workspace to down monitor", M.move_to_monitor("d"))

return M

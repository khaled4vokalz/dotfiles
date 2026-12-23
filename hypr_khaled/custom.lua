require("default.hypr.helpers")
require("hypr_khaled.workspaces")

hl.config({
  general = {
    gaps_in = 0,
    gaps_out = 3,
    border_size = 2,
  },

  input = {
    follow_mouse = 0,
  },

  misc = {
    mouse_move_focuses_monitor = 0,
  },
})

-- Prevent built-in laptop keyboard from latching Caps Lock and overriding the
-- external Bluetooth keyboard on window switches (Hyprland #16765) while an
-- extended monitor is connected, and restore normal laptop Caps Lock when unplugged.
local function has_external_monitor(gone)
  for _, monitor in ipairs(hl.get_monitors()) do
    if not monitor.is_mirror
      and monitor.name ~= gone
      and not monitor.name:match("^eDP")
      and not monitor.name:match("^LVDS")
      and not monitor.name:match("^DSI")
    then
      return true
    end
  end
  return false
end

local function sync_laptop_capslock(gone)
  local kb_options = has_external_monitor(gone) and "caps:none" or "omarchy:shift_caps_compose"
  hl.device({
    name = "at-translated-set-2-keyboard",
    kb_options = kb_options,
  })
end

sync_laptop_capslock()

hl.on("hyprland.start", function()
  sync_laptop_capslock()
end)

hl.on("config.reloaded", function()
  sync_laptop_capslock()
end)

hl.on("monitor.added", function()
  sync_laptop_capslock()
end)

hl.on("monitor.removed", function(monitor)
  local name = monitor and monitor.name
  hl.timer(function()
    sync_laptop_capslock(name)
  end, { type = "oneshot", timeout = 1 })
end)

-- Tag WezTerm's full app-id as a terminal so Omarchy's universal Super+C / Super+V
-- translates to Ctrl+Shift+C / Ctrl+Shift+V properly.
o.window("org\\.wezfurlong\\.wezterm", { tag = "+terminal" })

-- Disable Ultraviolet cursor/scroll escape-sequence optimizations in agy TUI
-- so full-screen rendering in WezTerm stays free of row-drift corruption.
hl.env("AGY_CLI_DISABLE_ESCAPE_SEQUENCE_OPTIMIZATIONS", "1")

-- Replace Omarchy's defaults
hl.unbind("SUPER + J")
hl.unbind("SUPER + K")
hl.unbind("SUPER + L")

-- Window navigation
o.bind("SUPER + H", "Move window focus left", hl.dsp.focus({ direction = "l" }))
o.bind("SUPER + L", "Move window focus right", hl.dsp.focus({ direction = "r" }))
o.bind("SUPER + K", "Move window focus up", hl.dsp.focus({ direction = "u" }))
o.bind("SUPER + J", "Move window focus down", hl.dsp.focus({ direction = "d" }))

-- Window swapping
o.bind("SUPER + SHIFT + H", "Swap window to the left", hl.dsp.window.swap({ direction = "l" }))
o.bind("SUPER + SHIFT + L", "Swap window to the right", hl.dsp.window.swap({ direction = "r" }))
o.bind("SUPER + SHIFT + K", "Swap window up", hl.dsp.window.swap({ direction = "u" }))
o.bind("SUPER + SHIFT + J", "Swap window down", hl.dsp.window.swap({ direction = "d" }))

-- Window resizing
o.bind("SUPER + CTRL + SHIFT + H", "Resize window left", hl.dsp.window.resize({ x = -100, y = 0, relative = true }), { repeating = true })
o.bind("SUPER + CTRL + SHIFT + L", "Resize window right", hl.dsp.window.resize({ x = 100, y = 0, relative = true }), { repeating = true })
o.bind("SUPER + CTRL + SHIFT + K", "Resize window up", hl.dsp.window.resize({ x = 0, y = -100, relative = true }), { repeating = true })
o.bind("SUPER + CTRL + SHIFT + J", "Resize window down", hl.dsp.window.resize({ x = 0, y = 100, relative = true }), { repeating = true })

-- Full width
o.bind("SUPER + Z", "Full width (Maximized)", hl.dsp.window.fullscreen({ mode = "maximized" }))

-- Applications
o.bind("SUPER + B", "Web Browser", {
  omarchy = "browser",
})

o.bind("SUPER + M", "Email", {
  webapp = "https://mail.google.com",
})

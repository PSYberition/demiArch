-- Tiling desktop: PSY's Hyprland from berition. Centered master layout, vim-style focus,
-- arrows swap windows, Super+Ctrl+H/J/K/L resizes. The bar hides with Super+Shift+B.

hl.config({
  general = { layout = "master" },
  layout = { single_window_aspect_ratio = { 4, 3 } },
  master = {
    allow_small_split = true,
    orientation = "center",
    mfact = 0.4,
    slave_count_for_center_master = 3,
  },
  cursor = { hide_on_key_press = true },
})
-- berition: closing a window never sends the focus to another monitor.
hl.config({ ["general.no_focus_fallback"] = true })

-- Apps never maximize themselves over the tiles.
hl.window_rule({ name = "tiling-no-maximize", match = { class = ".*" }, suppress_event = "maximize" })

-- Apps
hl.bind("SUPER + D", hl.dsp.exec_cmd("nautilus"))
hl.bind("SUPER + R", hl.dsp.exec_cmd((os.getenv("HOME") or "") .. "/.config/hypr/launcher.sh"))

-- Windows
hl.bind("SUPER + E", hl.dsp.window.float({ action = "toggle" }))
hl.bind("SUPER + M", hl.dsp.layout("addmaster"))
hl.bind("SUPER + CTRL + M", hl.dsp.layout("removemaster"))
hl.bind("SUPER + ALT + L", hl.dsp.exec_cmd("loginctl lock-session"))

-- Focus with H/J/K/L, swap with the arrows
hl.bind("SUPER + H", hl.dsp.focus({ direction = "l" }))
hl.bind("SUPER + J", hl.dsp.focus({ direction = "d" }))
hl.bind("SUPER + K", hl.dsp.focus({ direction = "u" }))
hl.bind("SUPER + L", hl.dsp.focus({ direction = "r" }))
hl.bind("SUPER + left", hl.dsp.window.swap({ direction = "l" }))
hl.bind("SUPER + down", hl.dsp.window.swap({ direction = "d" }))
hl.bind("SUPER + up", hl.dsp.window.swap({ direction = "u" }))
hl.bind("SUPER + right", hl.dsp.window.swap({ direction = "r" }))

-- Resize with Super+Ctrl+H/J/K/L (held)
local held = { repeating = true }
hl.bind("SUPER + CTRL + H", hl.dsp.window.resize({ x = -10, y = 0, relative = true }), held)
hl.bind("SUPER + CTRL + J", hl.dsp.window.resize({ x = 0, y = 10, relative = true }), held)
hl.bind("SUPER + CTRL + K", hl.dsp.window.resize({ x = 0, y = -10, relative = true }), held)
hl.bind("SUPER + CTRL + L", hl.dsp.window.resize({ x = 10, y = 0, relative = true }), held)

hl.on("hyprland.start", function()
  hl.exec_cmd([[sh -c 'sleep 2; notify-send demiArch "Super+Space opens apps. Super+Shift+B hides the bar. Super+/ shows the keys."']])
end)

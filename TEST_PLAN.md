# HyprSutra Post-Install Test Plan

Use this after rebooting into Hyprland. Verify each item in order.

## 0) Session & Baseline
- [ ] Login screen shows a **Hyprland** session.
- [ ] Hyprland starts without crashing and `hyprctl configerrors` is empty.
- [ ] Waybar is visible on all connected monitors.
- [ ] `Super + M` opens Rofi launcher.
- [ ] `Super + I` / `Super + ,` (or Waybar gear icon) opens the **Settings Hub**.
- [ ] `Super + Return` opens Kitty with Matugen colours.
- [ ] Power menu opens from the power icon or `Super + P`.

## 1) Core Input & Keybinds
- [ ] `Super + Q` closes active window.
- [ ] `Super + F` opens Nautilus.
- [ ] `Super + B` opens browser (Chrome/Chromium/Firefox fallback).
- [ ] `Super + C` opens IDE (VS Code/Codium/`nvim` fallback).
- [ ] `Super + 1..0` switches workspaces; `Super + Shift + 1..0` moves windows.

## 2) Settings Hub (Wi-Fi, Bluetooth, Audio, Display, Power)
- [ ] Unselected rows in Rofi are clearly readable with high contrast.
- [ ] Wi-Fi submenu toggles radio, scans, and connects/disconnects via `nmcli`.
- [ ] Bluetooth submenu toggles power and connects/disconnects paired devices via `bluetoothctl`.
- [ ] Audio submenu adjusts volume, mutes speaker/mic, and switches output/input devices.
- [ ] Display submenu shows detected native resolution & min/max refresh rates and switches HDMI layouts.
- [ ] Full GUI Settings submenu opens `gnome-control-center` / `nm-connection-editor` / `blueman-manager` / `pavucontrol`.

## 3) Notifications & Screenshots
- [ ] `mako` starts automatically and displays notifications.
- [ ] `Print` captures a region and opens `swappy` (saves to `~/Pictures/Screenshots`).

## 4) Wallpaper & Dynamic Theming (`wallgen`)
- [ ] Run `wallgen ~/Pictures/Wallpapers/Serene-Torii.png` (prints `wallgen: success`).
- [ ] `awww` updates the wallpaper; Hyprland borders, Waybar, Rofi, and Kitty update colours.
- [ ] Invalid path prints a single-line failure message.

## 5) Lock & Idle
- [ ] `Super + L` locks screen via `hyprlock`.
- [ ] Backlight dims at ~2.5 min, locks at ~4 min, DPMS off at ~5 min, suspends at ~15 min.

## 6) Battery, TLP & Hybrid GPU
- [ ] `tlp.service` is active; `tuned` and `power-profiles-daemon` are masked/inactive.
- [ ] Unplugging AC triggers Eco Mode (`battery-mode.sh on`: lowest Hz, blur/animations off, dims only if brighter than `TARGET_BRIGHTNESS`).
- [ ] Plugging AC restores Performance Mode (`battery-mode.sh off`).
- [ ] On hybrid NVIDIA laptops:
  - [ ] `/dev/dri/hyprsutra-igpu` and `/dev/dri/hyprsutra-dgpu` symlinks exist.
  - [ ] `lsmod | grep -E 'nvidia|nouveau'` shows `nvidia` (not `nouveau`).
  - [ ] With external HDMI unplugged, `cat /sys/bus/pci/devices/0000:01:00.0/power/runtime_status` (your dGPU PCI ID) reaches `suspended`.
  - [ ] Plugging in HDMI extends the desktop cleanly.

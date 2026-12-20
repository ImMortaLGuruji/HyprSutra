# HyprSutra

### A curated, Fedora-first, battery-efficient Hyprland setup for daily use

**HyprSutra** is a structured Hyprland environment designed for Fedora laptops.
It focuses on stability, battery efficiency, hardware awareness, and reproducibility — not just aesthetics.

Boot into a complete Wayland desktop with a **unified zero-idle-RAM Settings Hub** (Wi-Fi, Bluetooth, Audio, Display/HDMI, Power/GPU), dynamic Matugen theming, notifications, lock/idle management, and hybrid-GPU power tuning.

---

## Philosophy

"Sutra" means principles or structured guidelines.

* Minimal but complete
* Hardware-aware & battery-first
* Reproducible and debuggable

---

## Stack Overview

* **Compositor**: Hyprland (`0.57+` Lua config in `.config/hypr/hyprland.lua`, legacy `.config/hypr/hyprland.conf` kept as fallback)
* **Bar & Theme**: Waybar, Rofi, Kitty, Matugen dynamic theming (`wallgen`)
* **Settings Hub**: Unified Rofi Control Center (`Super + I` / `Super + ,` / Waybar gear icon) with hybrid fallback to GUI tools (`nm-connection-editor`, `blueman-manager`, `pavucontrol`, `gnome-control-center`)
* **Notifications**: Mako
* **Screenshots**: `grim` + `slurp` + `swappy` (`Print`)
* **Lock & Idle**: `hypridle` (dim 2.5m, lock 4m, DPMS off 5m, suspend 15m) + `hyprlock`
* **Wallpaper Engine**: `awww` (formerly `swww`) + `wallgen` helper
* **Power Management**: `tlp` + `amd-pstate-epp` / runtime PM + automatic eco/refresh switching

---

## Highlights

* **Hybrid GPU aware (AMD/Intel + NVIDIA):** Pins Hyprland's primary renderer to the integrated GPU using **colon-free udev symlinks** (`/dev/dri/hyprsutra-igpu` and `/dev/dri/hyprsutra-dgpu`), keeping the discrete NVIDIA GPU available for external HDMI while allowing **D3cold sleep** on battery.
* **No global NVIDIA env traps:** Avoids setting global `GBM_BACKEND=nvidia-drm` / `__GLX_VENDOR_LIBRARY_NAME=nvidia` on hybrid laptops.
* **Auto-detected monitors & network:** Waybar auto-detects any active Wi-Fi/Ethernet interface; `install.sh` generates `~/.config/hypr/monitors.lua` and `~/.config/hyprsutra/config.env`; `settings-menu.sh` and `battery-mode.sh` read native resolutions and refresh rates dynamically from `hyprctl monitors -j`.
* **Idempotent installer & clean rollback:** Safe to re-run, backs up overwritten configs to `~/.config.backup-YYYYMMDDHHMMSS`, and includes `./uninstall.sh`.

---

## Requirements

* Fedora 39 or newer (**tested on Fedora 45 / Hyprland 0.57.2**)
* Wayland-capable GPU (single or hybrid)
* A display manager with a Hyprland session available (GDM, SDDM, etc.)

---

## Quick Start

```bash
git clone https://github.com/ImMortaLGuruji/HyprSutra.git
cd HyprSutra
chmod +x install.sh
./install.sh
```

Run as your regular user (do not use `sudo`).

Then:

1. **If you have Secure Boot enabled + an NVIDIA GPU:** Enroll the akmods MOK signing key so the proprietary `nvidia` module loads (otherwise Linux falls back to `nouveau` and the dGPU cannot enter D3cold):
   ```bash
   sudo kmodgenca -a
   sudo mokutil --import /etc/pki/akmods/certs/public_key.der
   sudo akmods --force --rebuild
   ```
   Reboot and choose **Enroll MOK → Continue → Yes → enter your password**.
2. Log out and select the **Hyprland** session in your display manager.
3. Set a wallpaper and dynamically recolor the desktop:
   ```bash
   wallgen ~/Pictures/Wallpapers/Serene-Torii.png
   ```

After installation, follow the validation checklist in [TEST_PLAN.md](TEST_PLAN.md).

---

## Keybindings

| Shortcut | Action |
| :--- | :--- |
| `Super + Return` | Terminal (`kitty`) |
| `Super + M` | App launcher (`rofi`) |
| `Super + I` / `Super + ,` | **Settings Hub** (Wi-Fi, Bluetooth, Audio, Display/HDMI, Power, GUI Settings) |
| `Super + W` | Wallpaper & Matugen theme picker |
| `Super + P` | Power menu (`Lock / Sleep / Reboot / Shutdown`) |
| `Super + Shift + B` | Toggle Eco / Battery Mode (lowest Hz, blur/animations off) |
| `Super + L` | Lock screen (`hyprlock`) |
| `Super + Q` | Close active window |
| `Super + F` | File manager (`nautilus`) |
| `Super + B` | Browser (Chrome → Chromium → Firefox fallback) |
| `Super + C` | IDE (VS Code → Codium → `nvim` fallback) |
| `Super + V` | Toggle floating |
| `Super + 1..0` | Switch workspace (`+ Shift` moves window) |
| `Print` | Region screenshot → `swappy` |

---

## Customization

Edit **`~/.config/hyprsutra/config.env`** to tweak defaults in one place:

```bash
MONITOR_NAME="auto"          # or e.g. "eDP-1"
MONITOR_RESOLUTION="auto"    # or e.g. "1920x1080"
MONITOR_REFRESH_BAT="auto"   # lowest available Hz
MONITOR_REFRESH_AC="auto"    # highest available Hz
TARGET_BRIGHTNESS=35         # eco mode brightness cap (%)
```

For multi-monitor tweaks, edit `~/.config/hypr/monitors.lua`.

---

## Installer Switches

Pass environment variables before running `./install.sh`:

* `INSTALL_CHROME=true|false` (default: `false`)
* `INSTALL_VSCODE=true|false` (default: `false`)
* `INSTALL_MATUGEN_METHOD=cargo|skip` (default: `cargo`)
* `INSTALL_NERD_FONT=true|false` (default: `true`)
* `ENABLE_BATTERY_TUNING=true|false` (default: `true`, replaces `tuned` with `tlp`)
* `AUTO_DISABLE_BT_ON_BAT=true|false` (default: `false`)
* `MONITOR_NAME=auto|<connector>`
* `MONITOR_RESOLUTION=1920x1080`
* `MONITOR_REFRESH_BAT=60`
* `MONITOR_REFRESH_AC=144`
* `EXTERNAL_MONITOR_MODE=extend|mirror|disable` (default: `extend`)
* `GPU_VENDOR=auto|hybrid-nvidia|nvidia|amd-intel|unknown`
* `ENABLE_NVIDIA_ENV=auto|true|false` (auto-disabled on hybrid laptops)
* `SYSTEM_UPGRADE=true|false` (default: `false`)
* `INSTALL_WEAK_DEPS=true|false` (default: `false`)
* `DRY_RUN=true`

---

## Repo Layout

* Hyprland → `.config/hypr` (`hyprland.lua`, legacy `hyprland.conf`, `hypridle.conf`, `hyprlock.conf`, `gpu-env.conf`, `scripts/battery-mode.sh`)
* Waybar → `.config/waybar`
* Rofi → `.config/rofi` (`settings-menu.sh`, `powermenu.sh`, `wallgen-menu.sh`, `launchers/type-7/`)
* Kitty → `.config/kitty`
* Matugen → `.config/matugen`
* Mako → `.config/mako`
* Swappy → `.config/swappy`
* Wallpapers → `Wallpapers/`
* Installer / Rollback → `install.sh`, `uninstall.sh`

---

## Uninstall / Rollback

Run:

```bash
chmod +x uninstall.sh
./uninstall.sh
```

It restores the latest `~/.config.backup-*` directory, removes HyprSutra systemd/udev rules and helpers, and optionally restores Fedora's default `tuned` power daemon.

---

## License

[MIT](LICENSE)

#!/usr/bin/env bash
set -euo pipefail

if [[ ${EUID} -eq 0 ]]; then
  echo "Run this script as a regular user. It will elevate with sudo when needed." >&2
  exit 1
fi

if ! grep -qi '^ID=fedora' /etc/os-release; then
  echo "This script targets Fedora. Aborting." >&2
  exit 1
fi

FEDORA_VERSION=$(grep -i '^VERSION_ID=' /etc/os-release | cut -d'=' -f2 | tr -d '"')
if [[ ${FEDORA_VERSION%%.*} -lt 39 ]]; then
  echo "This script expects Fedora 39 or newer. Detected ${FEDORA_VERSION}. Aborting." >&2
  exit 1
fi

LOG_FILE=${LOG_FILE:-$(mktemp /tmp/fedora-hyprland-XXXX.log)}
echo "Logging to ${LOG_FILE}"
exec > >(tee -a "${LOG_FILE}") 2>&1

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_SRC="${SCRIPT_DIR}/.config"
WALLPAPER_SRC="${SCRIPT_DIR}/Wallpapers"
BACKUP_ROOT="$HOME/.config.backup-$(date +%Y%m%d%H%M%S)"
INSTALL_CHROME=${INSTALL_CHROME:-false}
INSTALL_VSCODE=${INSTALL_VSCODE:-false}
INSTALL_MATUGEN_METHOD=${INSTALL_MATUGEN_METHOD:-cargo}
FONT_URL=${FONT_URL:-"https://github.com/ryanoasis/nerd-fonts/releases/download/v3.2.1/JetBrainsMono.zip"}
INSTALL_NERD_FONT=${INSTALL_NERD_FONT:-true}
SYSTEM_UPGRADE=${SYSTEM_UPGRADE:-false}
INSTALL_WEAK_DEPS=${INSTALL_WEAK_DEPS:-false}
ENABLE_BATTERY_TUNING=${ENABLE_BATTERY_TUNING:-true}
AUTO_DISABLE_BT_ON_BAT=${AUTO_DISABLE_BT_ON_BAT:-false}
MONITOR_NAME=${MONITOR_NAME:-auto}
MONITOR_RESOLUTION=${MONITOR_RESOLUTION:-"1920x1080"}
MONITOR_REFRESH_BAT=${MONITOR_REFRESH_BAT:-"60"}
MONITOR_REFRESH_AC=${MONITOR_REFRESH_AC:-"144"}
EXTERNAL_MONITOR_MODE=${EXTERNAL_MONITOR_MODE:-"extend"} # extend|mirror|disable
GPU_VENDOR=${GPU_VENDOR:-auto}
ENABLE_NVIDIA_ENV=${ENABLE_NVIDIA_ENV:-auto}
DRY_RUN=${DRY_RUN:-false}
TARGET_USER="${SUDO_USER:-$USER}"
TARGET_HOME=$(eval echo "~${TARGET_USER}")
TARGET_UID=$(id -u "${TARGET_USER}")
RSYNC_FLAGS="-a --checksum"
DNF_INSTALL_FLAGS="-y"

if [[ "${INSTALL_WEAK_DEPS}" == "false" ]]; then
  DNF_INSTALL_FLAGS="${DNF_INSTALL_FLAGS} --setopt=install_weak_deps=False"
fi

if [[ "${DRY_RUN}" == "true" ]]; then
  info() { printf '\n[DRY RUN] %s\n' "$*"; }
  RSYNC_FLAGS="${RSYNC_FLAGS} --dry-run --itemize-changes"
else
  info() { printf '\n[+] %s\n' "$*"; }
fi

if [[ "${DRY_RUN}" != "true" ]]; then
  info "Ensuring sudo session is active"
  sudo -v
fi

info "Detected Fedora ${FEDORA_VERSION}"

# Auto-detect internal eDP connector (e.g. eDP-2 on MSI Katana A15 AI)
if [[ "${MONITOR_NAME}" == "auto" ]]; then
  detected_edp=""
  for c in /sys/class/drm/card*-eDP-*; do
    [[ -r "$c/status" ]] || continue
    if [[ "$(cat "$c/status" 2>/dev/null)" == "connected" ]]; then
      detected_edp=$(basename "$c" | sed -E 's/^card[0-9]+-//')
      break
    fi
  done
  MONITOR_NAME="${detected_edp:-eDP-2}"
fi
info "Internal monitor detected/set to: ${MONITOR_NAME}"

# Detect GPU topology (single vs hybrid AMD/Intel + NVIDIA)
IGPU_PCI=""
DGPU_PCI=""
HAS_NVIDIA=false
HAS_IGPU=false
if command -v lspci >/dev/null 2>&1; then
  while IFS= read -r line; do
    pci_id=$(awk '{print $1}' <<< "$line")
    if grep -qi 'nvidia' <<< "$line"; then
      HAS_NVIDIA=true
      [[ -z "$DGPU_PCI" ]] && DGPU_PCI="$pci_id"
    elif grep -qiE 'AMD/ATI|Intel Corporation' <<< "$line"; then
      HAS_IGPU=true
      [[ -z "$IGPU_PCI" ]] && IGPU_PCI="$pci_id"
    fi
  done < <(lspci -D | grep -iE 'vga|3d|display' || true)
fi

IS_HYBRID=false
if [[ "$HAS_IGPU" == "true" && "$HAS_NVIDIA" == "true" ]]; then
  IS_HYBRID=true
fi

if [[ "${GPU_VENDOR}" == "auto" ]]; then
  if [[ "$IS_HYBRID" == "true" ]]; then
    GPU_VENDOR="hybrid-nvidia"
  elif [[ "$HAS_NVIDIA" == "true" ]]; then
    GPU_VENDOR="nvidia"
  elif [[ "$HAS_IGPU" == "true" ]]; then
    GPU_VENDOR="amd-intel"
  else
    GPU_VENDOR="unknown"
  fi
fi

# Never force global NVIDIA GBM/GLX env vars on hybrid laptops (keeps dGPU awake!)
if [[ "${ENABLE_NVIDIA_ENV}" == "auto" ]]; then
  if [[ "${GPU_VENDOR}" == "nvidia" ]]; then
    ENABLE_NVIDIA_ENV=true
  else
    ENABLE_NVIDIA_ENV=false
  fi
fi

info "GPU mode: ${GPU_VENDOR} (iGPU=${IGPU_PCI:-none}, dGPU=${DGPU_PCI:-none}, global_nv_env=${ENABLE_NVIDIA_ENV})"

if [[ "${DRY_RUN}" == "true" ]]; then
  info "DRY_RUN complete. Would install Hyprland stack, configure GPU routing (${GPU_VENDOR}), deploy configs to ${TARGET_HOME}/.config, and tune TLP battery profile."
  exit 0
fi

# Clean up stale COPR repos that may not exist for newer Fedora releases.
sudo dnf -y copr disable erikreider/swww >/dev/null 2>&1 || true
sudo find /etc/yum.repos.d -maxdepth 1 -type f -name '*erikreider*swww*.repo' -delete 2>/dev/null || true

info "Updating system and base tooling"
if [[ "${SYSTEM_UPGRADE}" == "true" ]]; then
  sudo dnf -y upgrade --refresh
else
  info "Skipping full system upgrade (set SYSTEM_UPGRADE=true to enable)"
fi

sudo dnf ${DNF_INSTALL_FLAGS} install dnf-plugins-core curl wget unzip rsync git python3 libnotify \
  wl-clipboard brightnessctl playerctl pavucontrol \
  grim slurp swappy mate-polkit xdg-desktop-portal-gtk \
  kitty waybar rofi nautilus \
  network-manager-applet NetworkManager-tui blueman bluez mako xdg-user-dirs xdg-user-dirs-gtk

info "Enabling COPR repos for Hyprland and awww (formerly swww)"
if ! sudo dnf -y copr enable ashbuk/Hyprland-Fedora; then
  info "Copr ashbuk/Hyprland-Fedora not available; trying solopasha/hyprland"
  sudo dnf -y copr enable solopasha/hyprland || info "No Hyprland COPR available for this Fedora release; continuing with default repos"
fi
if ! sudo dnf -y copr enable scottames/awww; then
  info "Copr scottames/awww not available; continuing with default repos"
  sudo dnf -y copr disable scottames/awww >/dev/null 2>&1 || true
fi

info "Installing Hyprland stack"
sudo dnf ${DNF_INSTALL_FLAGS} install --skip-unavailable hyprland hyprland-guiutils hypridle hyprlock xdg-desktop-portal-hyprland awww swww

case "${GPU_VENDOR}" in
  nvidia|hybrid-nvidia)
    info "Installing NVIDIA drivers via RPM Fusion for RTD3 power management"
    sudo dnf ${DNF_INSTALL_FLAGS} install \
      "https://download1.rpmfusion.org/free/fedora/rpmfusion-free-release-$(rpm -E %fedora).noarch.rpm" \
      "https://download1.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$(rpm -E %fedora).noarch.rpm" \
      || info "RPM Fusion already installed or skipped"
    sudo dnf ${DNF_INSTALL_FLAGS} install akmod-nvidia xorg-x11-drv-nvidia-cuda

    if [[ "${ENABLE_NVIDIA_ENV}" == "true" ]]; then
      info "Writing NVIDIA-only Wayland environment overrides"
      sudo mkdir -p /etc/environment.d
      sudo tee /etc/environment.d/90-hypr-nvidia.conf >/dev/null <<'EOF'
WLR_NO_HARDWARE_CURSORS=1
LIBVA_DRIVER_NAME=nvidia
GBM_BACKEND=nvidia-drm
__GLX_VENDOR_LIBRARY_NAME=nvidia
EOF
    else
      info "Hybrid GPU detected: removing any global NVIDIA env overrides so dGPU can sleep in D3cold"
      sudo rm -f /etc/environment.d/90-hypr-nvidia.conf
    fi

    info "Enabling NVIDIA fine-grained dynamic power management (D3cold) and DRM modeset"
    sudo tee /etc/modprobe.d/nvidia-power.conf >/dev/null <<'EOF'
options nvidia NVreg_DynamicPowerManagement=0x02
options nvidia-drm modeset=1 fbdev=1
EOF

    if systemctl list-unit-files | grep -q '^nvidia-powerd.service'; then
      sudo systemctl enable --now nvidia-powerd.service || true
    fi

    if command -v mokutil >/dev/null 2>&1 && mokutil --sb-state 2>/dev/null | grep -qi 'SecureBoot enabled'; then
      info "IMPORTANT: Secure Boot is ENABLED!"
      info "To let the proprietary NVIDIA module load (required for RTX D3cold battery savings), enroll the akmods MOK key and reboot:"
      echo "  sudo kmodgenca -a"
      echo "  sudo mokutil --import /etc/pki/akmods/certs/public_key.der"
      echo "  sudo akmods --force --rebuild"
      echo "Then reboot and select: Enroll MOK -> Continue -> Yes -> enter your password."
    fi
    ;;
  amd-intel)
    info "Integrated GPU (${IGPU_PCI}) detected; no proprietary GPU packages needed"
    ;;
  *)
    info "GPU vendor ${GPU_VENDOR} not recognized; skipping GPU-specific setup"
    ;;
esac

if [[ "${INSTALL_CHROME}" == "true" ]]; then
  info "Configuring Google Chrome repo"
  sudo tee /etc/yum.repos.d/google-chrome.repo >/dev/null <<'EOF'
[google-chrome]
name=google-chrome
baseurl=https://dl.google.com/linux/chrome/rpm/stable/x86_64
enabled=1
gpgcheck=1
gpgkey=https://dl.google.com/linux/linux_signing_key.pub
EOF
  info "Installing Google Chrome"
  sudo dnf ${DNF_INSTALL_FLAGS} install google-chrome-stable
else
  info "Skipping Chrome (set INSTALL_CHROME=true to enable)"
fi

if [[ "${INSTALL_VSCODE}" == "true" ]]; then
  info "Configuring Visual Studio Code repo"
  sudo rpm --import https://packages.microsoft.com/keys/microsoft.asc
  sudo tee /etc/yum.repos.d/vscode.repo >/dev/null <<'EOF'
[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc
EOF
  info "Installing VS Code"
  sudo dnf ${DNF_INSTALL_FLAGS} install code
else
  info "Skipping VS Code (set INSTALL_VSCODE=true to enable)"
fi

case "${INSTALL_MATUGEN_METHOD}" in
  cargo)
    if command -v matugen >/dev/null 2>&1 || [[ -x "$HOME/.cargo/bin/matugen" ]]; then
      info "matugen already installed; skipping build"
    else
      info "Installing matugen via cargo"
      sudo dnf ${DNF_INSTALL_FLAGS} install rust cargo gcc-c++ make pkg-config
      cargo install --locked matugen
    fi
    ;;
  skip)
    info "Skipping matugen install (set INSTALL_MATUGEN_METHOD=cargo to build)"
    ;;
  *)
    echo "Unknown INSTALL_MATUGEN_METHOD: ${INSTALL_MATUGEN_METHOD}" >&2
    exit 1
    ;;
esac

if [[ "${INSTALL_NERD_FONT}" == "true" ]]; then
  if compgen -G "$HOME/.local/share/fonts/JetBrainsMonoNerd/*.ttf" >/dev/null 2>&1; then
    info "JetBrains Mono Nerd Font already present; skipping download"
  else
    info "Installing JetBrains Mono Nerd Font"
    tmpdir=$(mktemp -d)
    mkdir -p "$HOME/.local/share/fonts"
    curl -fL "${FONT_URL}" -o "$tmpdir/font.zip"
    unzip -o "$tmpdir/font.zip" -d "$HOME/.local/share/fonts/JetBrainsMonoNerd" >/dev/null
    fc-cache -f
    rm -rf "$tmpdir"
  fi
else
  info "Skipping Nerd Font install (set INSTALL_NERD_FONT=true to enable)"
fi

append_once() {
  local line="$1"
  local file="$2"
  grep -qxF "$line" "$file" 2>/dev/null || echo "$line" >> "$file"
}

if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
  info "Adding ~/.local/bin to PATH via ~/.bashrc"
  append_once 'export PATH="$HOME/.local/bin:$PATH"' "$HOME/.bashrc"
fi

if [[ ":$PATH:" != *":$HOME/.cargo/bin:"* ]] && [[ "${INSTALL_MATUGEN_METHOD}" == "cargo" ]]; then
  info "Adding ~/.cargo/bin to PATH via ~/.bashrc"
  append_once 'export PATH="$HOME/.cargo/bin:$PATH"' "$HOME/.bashrc"
fi

backup_and_copy() {
  local name="$1"
  local target="$HOME/.config/$name"

  [[ -d "$CONFIG_SRC/$name" ]] || return

  if [[ -e "$target" ]]; then
    mkdir -p "$BACKUP_ROOT"
    rsync ${RSYNC_FLAGS} "$target" "$BACKUP_ROOT/"
  fi

  mkdir -p "$target"
  rsync ${RSYNC_FLAGS} "$CONFIG_SRC/$name/" "$target/"
}

configure_hyprland_monitors() {
  local hyprland_conf="$HOME/.config/hypr/hyprland.conf"
  local monitors_lua="$HOME/.config/hypr/monitors.lua"
  local user_env_dir="$HOME/.config/hyprsutra"
  local user_env="$user_env_dir/config.env"
  local temp_file ext_rule

  # Generate Lua monitor config for Hyprland 0.57+
  cat > "$monitors_lua" <<EOF
-- Auto-generated by HyprSutra install.sh
-- Edit freely to customize resolution, refresh rate, scale, or multi-monitor layout.
hl.monitor({
    output   = "${MONITOR_NAME}",
    mode     = "${MONITOR_RESOLUTION}@${MONITOR_REFRESH_AC}",
    position = "0x0",
    scale    = 1,
})

EOF

  case "${EXTERNAL_MONITOR_MODE}" in
    mirror)
      ext_rule="monitor=HDMI-A-1,preferred,auto,1,mirror,${MONITOR_NAME}"
      cat >> "$monitors_lua" <<EOF
hl.monitor({
    output   = "HDMI-A-1",
    mode     = "preferred",
    position = "auto",
    scale    = 1,
    mirror   = "${MONITOR_NAME}",
})
EOF
      ;;
    disable)
      ext_rule="monitor=HDMI-A-1,disable"
      cat >> "$monitors_lua" <<EOF
hl.monitor({
    output   = "HDMI-A-1",
    disabled = true,
})
EOF
      ;;
    *)
      ext_rule="monitor=HDMI-A-1,preferred,auto-right,1"
      cat >> "$monitors_lua" <<EOF
hl.monitor({
    output   = "HDMI-A-1",
    mode     = "preferred",
    position = "auto-right",
    scale    = 1,
})
EOF
      ;;
  esac

  cat >> "$monitors_lua" <<'EOF'
hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = 1,
})
EOF

  # Write single-source-of-truth user config for HyprSutra scripts
  mkdir -p "$user_env_dir"
  if [[ ! -f "$user_env" ]]; then
    cat > "$user_env" <<EOF
# HyprSutra user preferences (sourced by battery-mode.sh)
# Set to "auto" to detect dynamically from hyprctl monitors.
MONITOR_NAME="${MONITOR_NAME}"
MONITOR_RESOLUTION="${MONITOR_RESOLUTION}"
MONITOR_REFRESH_BAT="${MONITOR_REFRESH_BAT}"
MONITOR_REFRESH_AC="${MONITOR_REFRESH_AC}"
TARGET_BRIGHTNESS=35
EOF
  fi

  [[ -f "$hyprland_conf" ]] || return

  temp_file=$(mktemp)
  awk \
    -v monitor_rule="monitor=${MONITOR_NAME},${MONITOR_RESOLUTION}@${MONITOR_REFRESH_AC},0x0,1" \
    -v ext_rule="${ext_rule}" \
    -v fallback_rule="monitor=,preferred,auto,1" '
    BEGIN { updated = 0 }
    /^monitor=/ {
      if (updated == 0) {
        print monitor_rule
        print ext_rule
        print fallback_rule
        updated = 1
      }
      next
    }
    { print }
    END {
      if (updated == 0) {
        print monitor_rule
        print ext_rule
        print fallback_rule
      }
    }
  ' "$hyprland_conf" > "$temp_file"
  mv "$temp_file" "$hyprland_conf"
}

configure_hybrid_gpu_env() {
  local gpu_env_conf="$HOME/.config/hypr/gpu-env.conf"
  local igpu_link="" dgpu_link=""

  if [[ "${GPU_VENDOR}" == "hybrid-nvidia" && -n "$IGPU_PCI" && -n "$DGPU_PCI" ]]; then
    # Create colon-free udev symlinks because Aquamarine splits AQ_DRM_DEVICES on ':'
    sudo tee /etc/udev/rules.d/61-hyprsutra-gpu-symlinks.rules >/dev/null <<EOF
SUBSYSTEM=="drm", KERNEL=="card*", KERNELS=="${IGPU_PCI}", SYMLINK+="dri/hyprsutra-igpu"
SUBSYSTEM=="drm", KERNEL=="card*", KERNELS=="${DGPU_PCI}", SYMLINK+="dri/hyprsutra-dgpu"
EOF
    sudo udevadm control --reload-rules
    sudo udevadm trigger --subsystem-match=drm || true
    sleep 0.5

    if [[ -e /dev/dri/hyprsutra-igpu && -e /dev/dri/hyprsutra-dgpu ]]; then
      igpu_link="/dev/dri/hyprsutra-igpu"
      dgpu_link="/dev/dri/hyprsutra-dgpu"
    else
      igpu_link=$(readlink -f "/dev/dri/by-path/pci-${IGPU_PCI}-card" 2>/dev/null || true)
      dgpu_link=$(readlink -f "/dev/dri/by-path/pci-${DGPU_PCI}-card" 2>/dev/null || true)
    fi

    if [[ -n "$igpu_link" && -n "$dgpu_link" ]]; then
      info "Pinning Hyprland primary renderer to iGPU (${igpu_link}) with dGPU secondary for HDMI (${dgpu_link})"
      cat > "$gpu_env_conf" <<EOF
# Auto-generated by HyprSutra install.sh
# Primary: Integrated GPU (${IGPU_PCI}) for low-power rendering
# Secondary: Discrete NVIDIA GPU (${DGPU_PCI}) for external HDMI output
# Note: uses colon-free paths because Aquamarine splits AQ_DRM_DEVICES on ':'.
env = AQ_DRM_DEVICES,${igpu_link}:${dgpu_link}
EOF
      return
    fi
  fi

  cat > "$gpu_env_conf" <<'EOF'
# Auto-generated by HyprSutra install.sh
# No hybrid AQ_DRM_DEVICES override needed.
EOF
}

info "Deploying configuration files (backups go to $BACKUP_ROOT if needed)"
mkdir -p "$HOME/.config"
for dir in hypr kitty matugen rofi waybar mako swappy; do
  backup_and_copy "$dir"
done

configure_hyprland_monitors
configure_hybrid_gpu_env

info "Installing wallgen helper"
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/wallgen" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "wallgen: failed - $1"
  exit 1
}

if [[ $# -lt 1 ]]; then
  fail "missing wallpaper path"
fi

if [[ ! -f "$1" ]]; then
  fail "wallpaper not found"
fi

MATUGEN_BIN="${MATUGEN_BIN:-}"
if [[ -z "$MATUGEN_BIN" ]]; then
  if [[ -x "$HOME/.cargo/bin/matugen" ]]; then
    MATUGEN_BIN="$HOME/.cargo/bin/matugen"
  elif [[ -x "$HOME/.local/bin/matugen" ]]; then
    MATUGEN_BIN="$HOME/.local/bin/matugen"
  elif command -v matugen >/dev/null 2>&1; then
    MATUGEN_BIN="$(command -v matugen)"
  else
    fail "matugen not found (expected in PATH or ~/.cargo/bin/matugen)"
  fi
fi

if command -v awww >/dev/null 2>&1; then
  WALL_BIN="awww"
  WALL_DAEMON="awww-daemon"
elif command -v swww >/dev/null 2>&1; then
  WALL_BIN="swww"
  WALL_DAEMON="swww-daemon"
else
  fail "neither awww nor swww found"
fi

if ! pgrep -x "$WALL_DAEMON" >/dev/null 2>&1; then
  "$WALL_DAEMON" >/dev/null 2>&1 &
  sleep 0.5
fi

"$WALL_BIN" img "$1" --transition-type grow --transition-pos center >/dev/null 2>&1 || fail "${WALL_BIN} failed"
"$MATUGEN_BIN" image "$1" --source-color-index 0 >/dev/null 2>&1 || fail "matugen failed"

ESCAPED=$(printf '%s\n' "$1" | sed 's/[&|]/\\&/g')
NEW_TEXT="    background-image:            url(\"$ESCAPED\", height);"
FILE="$HOME/.config/rofi/launchers/type-7/style-7.rasi"

if [[ -f "$FILE" ]]; then
  sed -i -E "s|^[[:space:]]*background-image:.*|${NEW_TEXT}|" "$FILE" >/dev/null 2>&1 || fail "rofi theme update failed"
else
  fail "rofi theme not found"
fi

echo "wallgen: success"
EOF
chmod +x "$HOME/.local/bin/wallgen"
chmod +x "$HOME/.config/rofi/launchers/type-7/launcher.sh"
chmod +x "$HOME/.config/rofi/powermenu.sh"
chmod +x "$HOME/.config/rofi/wallgen-menu.sh"
chmod +x "$HOME/.config/rofi/settings-menu.sh"
chmod +x "$HOME/.config/hypr/scripts/battery-mode.sh"

info "Creating wallpaper directory"
mkdir -p "$HOME/Pictures/Wallpapers"

if [[ -d "$WALLPAPER_SRC" ]]; then
  info "Copying bundled wallpapers to ~/Pictures/Wallpapers"
  rsync ${RSYNC_FLAGS} "$WALLPAPER_SRC/" "$HOME/Pictures/Wallpapers/"
fi

if [[ "${ENABLE_BATTERY_TUNING}" == "true" ]]; then
  info "Applying extreme battery optimizations via TLP (target user: ${TARGET_USER})"

  sudo dnf ${DNF_INSTALL_FLAGS} install --allowerasing tlp tlp-rdw brightnessctl

  # Ensure no conflicting power daemon competes with TLP
  sudo systemctl stop power-profiles-daemon.service 2>/dev/null || true
  sudo systemctl mask power-profiles-daemon.service 2>/dev/null || true
  sudo systemctl stop tuned-ppd.service 2>/dev/null || true
  sudo systemctl mask tuned-ppd.service 2>/dev/null || true
  sudo systemctl stop tuned.service 2>/dev/null || true
  sudo systemctl disable --now tuned.service 2>/dev/null || true
  sudo systemctl mask tuned.service 2>/dev/null || true

  sudo systemctl enable --now tlp.service

  sudo tee /etc/tlp.conf >/dev/null <<'EOF'
# HyprSutra Extreme Battery Profile (tuned for AMD amd-pstate-epp + hybrid laptops)
TLP_ENABLE=1
TLP_DEFAULT_MODE=BAT
TLP_PERSISTENT_DEFAULT=0

# CPU scaling (amd-pstate-epp active mode uses powersave governor + EPP hint)
CPU_SCALING_GOVERNOR_ON_AC=powersave
CPU_SCALING_GOVERNOR_ON_BAT=powersave

CPU_ENERGY_PERF_POLICY_ON_AC=balance_performance
CPU_ENERGY_PERF_POLICY_ON_BAT=power

CPU_BOOST_ON_AC=1
CPU_BOOST_ON_BAT=0

CPU_MIN_PERF_ON_AC=0
CPU_MAX_PERF_ON_AC=100
CPU_MIN_PERF_ON_BAT=0
CPU_MAX_PERF_ON_BAT=65

PLATFORM_PROFILE_ON_AC=balanced
PLATFORM_PROFILE_ON_BAT=low-power

# Wi-Fi (MediaTek MT7922 / broad support)
WIFI_PWR_ON_AC=off
WIFI_PWR_ON_BAT=on

# Audio codec power saving
SOUND_POWER_SAVE_ON_AC=0
SOUND_POWER_SAVE_ON_BAT=1
SOUND_POWER_SAVE_CONTROLLER=Y

# PCIe & Runtime Power Management (crucial for NVIDIA RTX D3cold sleep)
PCIE_ASPM_ON_AC=default
PCIE_ASPM_ON_BAT=powersupersave
RUNTIME_PM_ON_AC=on
RUNTIME_PM_ON_BAT=auto

# USB autosuspend
USB_AUTOSUSPEND=1
USB_EXCLUDE_BTUSB=0
USB_EXCLUDE_PHONE=1

# Storage
SATA_LINKPWR_ON_AC=med_power_with_dipm
SATA_LINKPWR_ON_BAT=min_power
AHCI_RUNTIME_PM_ON_BAT=auto

# Misc
NMI_WATCHDOG=0
RESTORE_DEVICE_STATE_ON_STARTUP=0
EOF

  sudo mkdir -p /etc/NetworkManager/conf.d
  sudo tee /etc/NetworkManager/conf.d/wifi-powersave.conf >/dev/null <<'EOF'
[connection]
wifi.powersave = 3
EOF
  sudo systemctl restart NetworkManager || true

  # Automatic Hyprland eco/refresh switching on AC plug/unplug
  sudo tee /usr/local/bin/battery-mode-auto.sh >/dev/null <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

TARGET_USER="${TARGET_USER:-}"
TARGET_UID="${TARGET_UID:-}"
TARGET_HOME="${TARGET_HOME:-}"

if [[ -z "$TARGET_USER" || -z "$TARGET_UID" || -z "$TARGET_HOME" ]]; then
  exit 0
fi

POWER=$(for ps in /sys/class/power_supply/*; do
  [[ -f "$ps/type" ]] || continue
  if grep -qi "mains" "$ps/type"; then
    cat "$ps/online" 2>/dev/null
    break
  fi
done)

SCRIPT="$TARGET_HOME/.config/hypr/scripts/battery-mode.sh"
[[ -x "$SCRIPT" ]] || exit 0

if [[ "$POWER" == "1" ]]; then
  runuser -u "$TARGET_USER" -- \
    env XDG_RUNTIME_DIR="/run/user/${TARGET_UID}" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${TARGET_UID}/bus" \
    "$SCRIPT" off || true
else
  runuser -u "$TARGET_USER" -- \
    env XDG_RUNTIME_DIR="/run/user/${TARGET_UID}" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${TARGET_UID}/bus" \
    "$SCRIPT" on || true
fi
EOF
  sudo chmod 755 /usr/local/bin/battery-mode-auto.sh

  sudo tee /etc/systemd/system/battery-mode.service >/dev/null <<EOF
[Unit]
Description=HyprSutra Battery Mode Toggle
After=systemd-logind.service

[Service]
Type=oneshot
Environment=TARGET_USER=${TARGET_USER}
Environment=TARGET_UID=${TARGET_UID}
Environment=TARGET_HOME=${TARGET_HOME}
ExecStart=/usr/local/bin/battery-mode-auto.sh

[Install]
WantedBy=multi-user.target
EOF

  sudo tee /etc/udev/rules.d/92-battery-mode.rules >/dev/null <<'EOF'
SUBSYSTEM=="power_supply", ENV{POWER_SUPPLY_TYPE}=="Mains", ACTION=="change", RUN+="/usr/bin/systemctl restart battery-mode.service"
EOF

  # Only auto-disable BT on battery when explicitly enabled AND no BT device is connected
  if [[ "${AUTO_DISABLE_BT_ON_BAT}" == "true" ]]; then
    sudo tee /usr/local/bin/battery-bluetooth.sh >/dev/null <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
command -v bluetoothctl >/dev/null 2>&1 || exit 0

POWER=$(for ps in /sys/class/power_supply/*; do
  [[ -f "$ps/type" ]] || continue
  if grep -qi "mains" "$ps/type"; then
    cat "$ps/online" 2>/dev/null
    break
  fi
done)

if [[ "$POWER" == "1" ]]; then
  bluetoothctl power on >/dev/null 2>&1 || true
else
  if ! bluetoothctl devices Connected 2>/dev/null | grep -q '^Device '; then
    bluetoothctl power off >/dev/null 2>&1 || true
  fi
fi
EOF
    sudo chmod 755 /usr/local/bin/battery-bluetooth.sh
    sudo tee /etc/udev/rules.d/91-battery-bluetooth.rules >/dev/null <<'EOF'
SUBSYSTEM=="power_supply", ENV{POWER_SUPPLY_TYPE}=="Mains", ACTION=="change", RUN+="/usr/local/bin/battery-bluetooth.sh"
EOF
  else
    sudo rm -f /etc/udev/rules.d/91-battery-bluetooth.rules /usr/local/bin/battery-bluetooth.sh
  fi

  sudo systemctl daemon-reload
  sudo systemctl enable battery-mode.service
  sudo udevadm control --reload-rules
  sudo tlp start

  info "Battery setup complete. Reboot recommended for NVIDIA D3cold & kernel modules."
else
  info "Skipping battery optimizations (set ENABLE_BATTERY_TUNING=true to enable)"
fi

info "Enabling Bluetooth service"
sudo systemctl enable --now bluetooth.service

info "Done. Log out (or reboot if NVIDIA driver was installed) and pick the Hyprland session."
echo "Settings Hub: Super+I (or click the gear icon in Waybar)"
echo "Set your wallpaper and recolor the desktop with: wallgen ~/Pictures/Wallpapers/Serene-Torii.png"

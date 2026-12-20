#!/usr/bin/env bash
set -euo pipefail

# HyprSutra rollback / uninstall helper.
# Restores the most recent ~/.config.backup-* directory and cleans up
# system-level udev rules, systemd units, and helper scripts added by install.sh.

if [[ ${EUID} -eq 0 ]]; then
  echo "Run this script as a regular user. It will elevate with sudo when needed." >&2
  exit 1
fi

LATEST_BACKUP=$(ls -1dt "$HOME"/.config.backup-* 2>/dev/null | head -n1 || true)

echo "=== HyprSutra Uninstall / Rollback ==="
if [[ -n "$LATEST_BACKUP" ]]; then
  echo "Found backup: $LATEST_BACKUP"
  read -rp "Restore backed-up ~/.config folders from $LATEST_BACKUP? [y/N] " restore_ans
  if [[ "${restore_ans,,}" == "y" ]]; then
    for dir in hypr kitty matugen rofi waybar mako swappy; do
      if [[ -d "$LATEST_BACKUP/$dir" ]]; then
        rm -rf "$HOME/.config/$dir"
        cp -a "$LATEST_BACKUP/$dir" "$HOME/.config/$dir"
        echo "  Restored ~/.config/$dir"
      fi
    done
  fi
else
  echo "No ~/.config.backup-* directory found; leaving ~/.config untouched."
fi

read -rp "Remove HyprSutra helper (~/.local/bin/wallgen) and user env (~/.config/hyprsutra)? [y/N] " helper_ans
if [[ "${helper_ans,,}" == "y" ]]; then
  rm -f "$HOME/.local/bin/wallgen"
  rm -rf "$HOME/.config/hyprsutra"
fi

read -rp "Remove HyprSutra systemd/udev battery & GPU symlink rules? [y/N] " sys_ans
if [[ "${sys_ans,,}" == "y" ]]; then
  sudo systemctl disable --now battery-mode.service 2>/dev/null || true
  sudo rm -f /etc/systemd/system/battery-mode.service \
             /etc/systemd/system/hypr-refresh.service \
             /usr/local/bin/battery-mode-auto.sh \
             /usr/local/bin/battery-bluetooth.sh \
             /usr/local/bin/hypr-refresh.sh \
             /etc/udev/rules.d/61-hyprsutra-gpu-symlinks.rules \
             /etc/udev/rules.d/90-hypr-refresh.rules \
             /etc/udev/rules.d/91-battery-bluetooth.rules \
             /etc/udev/rules.d/92-battery-mode.rules \
             /etc/NetworkManager/conf.d/wifi-powersave.conf
  sudo systemctl daemon-reload
  sudo udevadm control --reload-rules
fi

read -rp "Restore Fedora default tuned/power-profiles-daemon instead of TLP? [y/N] " power_ans
if [[ "${power_ans,,}" == "y" ]]; then
  sudo systemctl disable --now tlp.service 2>/dev/null || true
  sudo systemctl unmask tuned.service tuned-ppd.service power-profiles-daemon.service 2>/dev/null || true
  sudo dnf install -y --allowerasing tuned tuned-ppd || true
  sudo systemctl enable --now tuned.service || true
fi

echo "Done. Reboot recommended if you changed power daemons or udev rules."

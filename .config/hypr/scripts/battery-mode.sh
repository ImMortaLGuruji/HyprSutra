#!/usr/bin/env bash
set -euo pipefail

STATE_DIR="$HOME/.cache/hypr"
STATE_FILE="$STATE_DIR/battery-mode"
BRIGHTNESS_FILE="$STATE_DIR/battery-brightness"
SETTINGS_FILE="$STATE_DIR/battery-mode-settings"
TARGET_BRIGHTNESS=35
MONITOR_NAME="${MONITOR_NAME:-eDP-1}"
MONITOR_RESOLUTION="${MONITOR_RESOLUTION:-1920x1080}"
MONITOR_REFRESH_BAT="${MONITOR_REFRESH_BAT:-60}"
MONITOR_REFRESH_AC="${MONITOR_REFRESH_AC:-144}"

mkdir -p "$STATE_DIR"

notify() {
  if command -v notify-send >/dev/null 2>&1; then
    notify-send -a "Battery Mode" "$1" "${2:-}" >/dev/null 2>&1 || true
  fi
}

get_current_brightness() {
  brightnessctl -m 2>/dev/null | awk -F, '{print $4; exit}' | tr -d '%'
}

set_brightness() {
  local value="$1"
  brightnessctl set "${value}%" >/dev/null 2>&1 || true
}

set_option() {
  local key="$1"
  local value="$2"
  hyprctl keyword "$key" "$value" >/dev/null 2>&1 || true
}

get_option_value() {
  local key="$1"
  hyprctl getoption "$key" 2>/dev/null | awk '/(int|float):/ {print $2; exit}'
}

is_on_ac() {
  local ps
  for ps in /sys/class/power_supply/*; do
    [[ -f "$ps/type" ]] || continue
    if grep -qi "mains" "$ps/type"; then
      [[ "$(cat "$ps/online" 2>/dev/null || echo 0)" == "1" ]]
      return
    fi
  done
  return 0
}

save_settings() {
  if [[ -f "$SETTINGS_FILE" ]]; then
    return
  fi

  {
    echo "animations_enabled=$(get_option_value animations:enabled)"
    echo "blur_enabled=$(get_option_value decoration:blur:enabled)"
    echo "blur_size=$(get_option_value decoration:blur:size)"
    echo "blur_passes=$(get_option_value decoration:blur:passes)"
    echo "shadow_enabled=$(get_option_value decoration:shadow:enabled)"
  } > "$SETTINGS_FILE"
}

load_setting() {
  local key="$1"
  if [[ ! -f "$SETTINGS_FILE" ]]; then
    return
  fi
  awk -F= -v k="$key" '$1 == k {print $2; exit}' "$SETTINGS_FILE"
}

set_hypr_signature() {
  if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
    return
  fi
  local runtime_dir sig_dir
  runtime_dir="/run/user/$(id -u)"
  sig_dir=$(ls -1d "$runtime_dir"/hypr/* 2>/dev/null | head -n1 || true)
  if [[ -n "$sig_dir" ]]; then
    export HYPRLAND_INSTANCE_SIGNATURE="$(basename "$sig_dir")"
  fi
}

apply_battery_mode() {
  local current
  set_hypr_signature
  save_settings
  current=$(get_current_brightness || echo "")
  if [[ -n "$current" && "$current" =~ ^[0-9]+$ ]]; then
    echo "$current" > "$BRIGHTNESS_FILE"
    # Only dim if brighter than target; never bump a dim screen up.
    if (( current > TARGET_BRIGHTNESS )); then
      set_brightness "$TARGET_BRIGHTNESS"
    fi
  fi
  set_option animations:enabled 0
  set_option decoration:blur:enabled 0
  set_option decoration:shadow:enabled 0
  set_option monitor "${MONITOR_NAME},${MONITOR_RESOLUTION}@${MONITOR_REFRESH_BAT},0x0,1"
  echo "on" > "$STATE_FILE"
  notify "Eco Mode Enabled" "60 Hz, blur/animations off"
}

restore_mode() {
  local animations blur_enabled blur_size blur_passes shadow_enabled
  set_hypr_signature
  if [[ -f "$BRIGHTNESS_FILE" ]]; then
    set_brightness "$(cat "$BRIGHTNESS_FILE")"
  fi
  animations=$(load_setting animations_enabled)
  blur_enabled=$(load_setting blur_enabled)
  blur_size=$(load_setting blur_size)
  blur_passes=$(load_setting blur_passes)
  shadow_enabled=$(load_setting shadow_enabled)

  set_option animations:enabled "${animations:-1}"
  [[ -n "$blur_size" ]] && set_option decoration:blur:size "$blur_size"
  [[ -n "$blur_passes" ]] && set_option decoration:blur:passes "$blur_passes"
  set_option decoration:blur:enabled "${blur_enabled:-1}"
  set_option decoration:shadow:enabled "${shadow_enabled:-1}"
  set_option monitor "${MONITOR_NAME},${MONITOR_RESOLUTION}@${MONITOR_REFRESH_AC},0x0,1"
  rm -f "$STATE_FILE" "$SETTINGS_FILE" "$BRIGHTNESS_FILE"
  notify "Performance Mode" "144 Hz, visuals restored"
}

case "${1:-toggle}" in
  on)
    apply_battery_mode
    ;;
  off)
    restore_mode
    ;;
  sync)
    if is_on_ac; then
      [[ -f "$STATE_FILE" ]] && restore_mode || true
    else
      apply_battery_mode
    fi
    ;;
  toggle)
    if [[ -f "$STATE_FILE" ]]; then
      restore_mode
    else
      apply_battery_mode
    fi
    ;;
  *)
    echo "Usage: $0 [on|off|sync|toggle]" >&2
    exit 1
    ;;
esac

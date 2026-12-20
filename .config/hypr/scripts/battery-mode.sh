#!/usr/bin/env bash
set -euo pipefail

STATE_DIR="$HOME/.cache/hypr"
STATE_FILE="$STATE_DIR/battery-mode"
BRIGHTNESS_FILE="$STATE_DIR/battery-brightness"
SETTINGS_FILE="$STATE_DIR/battery-mode-settings"

# Allow optional user overrides via ~/.config/hyprsutra/config.env
USER_ENV="$HOME/.config/hyprsutra/config.env"
# shellcheck source=/dev/null
[[ -f "$USER_ENV" ]] && source "$USER_ENV"

TARGET_BRIGHTNESS="${TARGET_BRIGHTNESS:-35}"
MONITOR_NAME="${MONITOR_NAME:-auto}"
MONITOR_RESOLUTION="${MONITOR_RESOLUTION:-auto}"
MONITOR_REFRESH_BAT="${MONITOR_REFRESH_BAT:-auto}"
MONITOR_REFRESH_AC="${MONITOR_REFRESH_AC:-auto}"

detect_monitor_defaults() {
  if ! command -v hyprctl >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
    [[ "$MONITOR_NAME" == "auto" ]] && MONITOR_NAME="eDP-1"
    [[ "$MONITOR_RESOLUTION" == "auto" ]] && MONITOR_RESOLUTION="preferred"
    [[ "$MONITOR_REFRESH_BAT" == "auto" ]] && MONITOR_REFRESH_BAT="60"
    [[ "$MONITOR_REFRESH_AC" == "auto" ]] && MONITOR_REFRESH_AC="auto"
    return
  fi

  local info name res min_hz max_hz
  info=$(hyprctl monitors -j 2>/dev/null | python3 -c "
import json, sys, re
target = sys.argv[1]
mons = json.load(sys.stdin)
chosen = None
for m in mons:
    if target != 'auto' and m.get('name') == target:
        chosen = m
        break
if not chosen:
    chosen = next((m for m in mons if str(m.get('name','')).startswith('eDP')), mons[0] if mons else None)
if chosen:
    w, h = chosen.get('width', 1920), chosen.get('height', 1080)
    rates = sorted({round(float(r)) for mode in chosen.get('availableModes', [])
                    for r in re.findall(r'^%dx%d@([0-9.]+)Hz$' % (w, h), mode)})
    if not rates:
        rates = [60]
    print(f\"{chosen.get('name','eDP-1')}|{w}x{h}|{min(rates)}|{max(rates)}\")
" "$MONITOR_NAME" 2>/dev/null || true)

  if [[ -n "$info" ]]; then
    IFS='|' read -r name res min_hz max_hz <<< "$info"
    [[ "$MONITOR_NAME" == "auto" ]] && MONITOR_NAME="$name"
    [[ "$MONITOR_RESOLUTION" == "auto" ]] && MONITOR_RESOLUTION="$res"
    [[ "$MONITOR_REFRESH_BAT" == "auto" ]] && MONITOR_REFRESH_BAT="$min_hz"
    [[ "$MONITOR_REFRESH_AC" == "auto" ]] && MONITOR_REFRESH_AC="$max_hz"
  fi
}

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

hypr_is_lua() {
  hyprctl eval 'return true' >/dev/null 2>&1
}

set_option() {
  local key="$1"
  local value="$2"
  if hypr_is_lua; then
    case "$key" in
      animations:enabled)
        local b; [[ "$value" == "1" ]] && b=true || b=false
        hyprctl eval "hl.config({ animations = { enabled = ${b} } })" >/dev/null 2>&1 || true
        ;;
      decoration:blur:enabled)
        local b; [[ "$value" == "1" ]] && b=true || b=false
        hyprctl eval "hl.config({ decoration = { blur = { enabled = ${b} } } })" >/dev/null 2>&1 || true
        ;;
      decoration:blur:size)
        hyprctl eval "hl.config({ decoration = { blur = { size = ${value} } } })" >/dev/null 2>&1 || true
        ;;
      decoration:blur:passes)
        hyprctl eval "hl.config({ decoration = { blur = { passes = ${value} } } })" >/dev/null 2>&1 || true
        ;;
      decoration:shadow:enabled)
        local b; [[ "$value" == "1" ]] && b=true || b=false
        hyprctl eval "hl.config({ decoration = { shadow = { enabled = ${b} } } })" >/dev/null 2>&1 || true
        ;;
    esac
  else
    hyprctl keyword "$key" "$value" >/dev/null 2>&1 || true
  fi
}

set_monitor_refresh() {
  local mon="$1" res="$2" hz="$3"
  if hypr_is_lua; then
    hyprctl eval "hl.monitor({ output = \"${mon}\", mode = \"${res}@${hz}\", position = \"0x0\", scale = 1, disabled = false })" >/dev/null 2>&1 || true
  else
    hyprctl keyword monitor "${mon},${res}@${hz},0x0,1" >/dev/null 2>&1 || true
  fi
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
  detect_monitor_defaults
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
  set_monitor_refresh "$MONITOR_NAME" "$MONITOR_RESOLUTION" "$MONITOR_REFRESH_BAT"
  echo "on" > "$STATE_FILE"
  notify "Eco Mode Enabled" "${MONITOR_REFRESH_BAT} Hz, blur/animations off"
}

restore_mode() {
  local animations blur_enabled blur_size blur_passes shadow_enabled
  set_hypr_signature
  detect_monitor_defaults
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
  set_monitor_refresh "$MONITOR_NAME" "$MONITOR_RESOLUTION" "$MONITOR_REFRESH_AC"
  rm -f "$STATE_FILE" "$SETTINGS_FILE" "$BRIGHTNESS_FILE"
  notify "Performance Mode" "${MONITOR_REFRESH_AC} Hz, visuals restored"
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

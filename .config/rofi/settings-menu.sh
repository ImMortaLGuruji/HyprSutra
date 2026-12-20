#!/usr/bin/env bash
set -euo pipefail

# Unified HyprSutra Settings Hub (Rofi + zero idle overhead + hybrid GUI fallback)

THEME_FILE="$HOME/.config/rofi/launchers/type-7/style-7.rasi"
BATTERY_MODE_SCRIPT="$HOME/.config/hypr/scripts/battery-mode.sh"

# Build optional wallpaper banner override matching launcher.sh
get_theme_bg() {
  local current_wall escaped
  current_wall=$( (awww query || swww query) 2>/dev/null | awk -F 'image: ' '/image: /{print $2; exit}' || true)
  if [[ -n "$current_wall" ]]; then
    escaped=$(printf '%s\n' "$current_wall" | sed 's/["\\]/\\&/g')
    printf 'inputbar { background-image: url("%s", height); }' "$escaped"
  fi
}

rofi_menu() {
  local prompt="$1"
  local extra_args=("${@:2}")
  local bg
  bg=$(get_theme_bg)
  local theme_args=(-theme "$THEME_FILE")
  [[ -n "$bg" ]] && theme_args+=(-theme-str "$bg")
  theme_args+=(
    -theme-str "entry { placeholder: \"${prompt}\"; text-color: @on-surface; }"
    -theme-str "textbox-prompt-colon { text-color: @on-surface; }"
    -theme-str "listview { lines: 7; text-color: @on-surface; }"
    -theme-str "element { text-color: @on-surface; }"
    -theme-str "element selected.normal { background-color: @primary; text-color: @on-primary; }"
    -theme-str "mode-switcher { enabled: false; }"
  )
  rofi -dmenu -i -p "$prompt" \
    "${theme_args[@]}" \
    "${extra_args[@]}"
}

rofi_prompt_secret() {
  local prompt="$1"
  local bg
  bg=$(get_theme_bg)
  local theme_args=(-theme "$THEME_FILE")
  [[ -n "$bg" ]] && theme_args+=(-theme-str "$bg")
  theme_args+=(
    -theme-str "entry { placeholder: \"${prompt}\"; text-color: @on-surface; }"
    -theme-str "textbox-prompt-colon { text-color: @on-surface; }"
    -theme-str "listview { lines: 0; }"
    -theme-str "mode-switcher { enabled: false; }"
  )
  rofi -dmenu -password -p "$prompt" \
    "${theme_args[@]}"
}

notify() {
  if command -v notify-send >/dev/null 2>&1; then
    notify-send -a "Settings" "$1" "${2:-}" >/dev/null 2>&1 || true
  fi
}

get_primary_monitor() {
  if command -v hyprctl >/dev/null 2>&1; then
    local mon
    mon=$(hyprctl monitors all -j 2>/dev/null | python3 -c '
import json, sys
for m in json.load(sys.stdin):
    n = m.get("name", "")
    if n.startswith("eDP"):
        print(n)
        break
' 2>/dev/null || true)
    printf '%s' "${mon:-eDP-1}"
  else
    echo "eDP-1"
  fi
}

get_external_monitor() {
  local ext=""
  if command -v hyprctl >/dev/null 2>&1; then
    ext=$(hyprctl monitors all -j 2>/dev/null | python3 -c '
import json, sys
for m in json.load(sys.stdin):
    n = m.get("name", "")
    if n and not n.startswith("eDP"):
        print(n)
        break
' 2>/dev/null || true)
  fi
  # Fallback to sysfs DRM in case Hyprland omits a disabled connector
  if [[ -z "$ext" ]]; then
    for c in /sys/class/drm/card*-*; do
      [[ -r "$c/status" ]] || continue
      if [[ "$(cat "$c/status" 2>/dev/null)" == "connected" ]]; then
        local name
        name=$(basename "$c" | sed -E 's/^card[0-9]+-//')
        if [[ "$name" != eDP* ]]; then
          ext="$name"
          break
        fi
      fi
    done
  fi
  printf '%s' "$ext"
}

get_dgpu_status() {
  local status=""
  for dev in /sys/bus/pci/devices/*; do
    if [[ -r "$dev/vendor" && -r "$dev/class" ]]; then
      if [[ "$(cat "$dev/vendor" 2>/dev/null)" == "0x10de" ]] && \
         [[ "$(cat "$dev/class" 2>/dev/null)" == 0x03* ]]; then
        status=$(cat "$dev/power/runtime_status" 2>/dev/null || echo "unknown")
        break
      fi
    fi
  done
  printf '%s' "${status:-n/a}"
}

get_wifi_summary() {
  if ! command -v nmcli >/dev/null 2>&1; then
    printf 'Unavailable'
    return
  fi
  local radio active
  radio=$(nmcli radio wifi 2>/dev/null || echo "disabled")
  if [[ "$radio" != "enabled" ]]; then
    printf 'Off'
    return
  fi
  active=$(nmcli -t -f ACTIVE,SSID dev wifi 2>/dev/null | awk -F: '$1=="yes"{print $2; exit}' || true)
  printf '%s' "${active:-Disconnected}"
}

get_bt_summary() {
  if ! command -v bluetoothctl >/dev/null 2>&1; then
    printf 'Unavailable'
    return
  fi
  if ! bluetoothctl show 2>/dev/null | grep -q 'Powered: yes'; then
    printf 'Off'
    return
  fi
  local dev
  dev=$(bluetoothctl devices Connected 2>/dev/null | head -n1 | cut -d' ' -f3- || true)
  printf '%s' "${dev:-On}"
}

get_audio_summary() {
  if ! command -v wpctl >/dev/null 2>&1; then
    printf 'Unavailable'
    return
  fi
  local raw vol
  raw=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null || true)
  if [[ "$raw" == *"[MUTED]"* ]]; then
    printf 'Muted'
    return
  fi
  vol=$(awk '{printf "%.0f%%", $2 * 100}' <<< "$raw" || echo "?")
  printf '%s' "$vol"
}

get_battery_summary() {
  local bat cap stat
  bat=$(ls -1d /sys/class/power_supply/BAT* 2>/dev/null | head -n1 || true)
  if [[ -z "$bat" ]]; then
    printf 'AC'
    return
  fi
  cap=$(cat "$bat/capacity" 2>/dev/null || echo "?")
  stat=$(cat "$bat/status" 2>/dev/null || echo "")
  if [[ -f "$HOME/.cache/hypr/battery-mode" ]]; then
    printf '%s%% · Eco' "$cap"
  elif [[ -n "$stat" ]]; then
    printf '%s%% · %s' "$cap" "$stat"
  else
    printf '%s%%' "$cap"
  fi
}

# ─────────────────────────── Wi-Fi Submenu ───────────────────────────
wifi_menu() {
  while true; do
    local radio toggle_label active list choice
    radio=$(nmcli radio wifi 2>/dev/null || echo "disabled")
    if [[ "$radio" == "enabled" ]]; then
      toggle_label="󰖪  Turn Wi-Fi Off"
    else
      toggle_label="󰖩  Turn Wi-Fi On"
    fi
    active=$(nmcli -t -f ACTIVE,SSID dev wifi 2>/dev/null | awk -F: '$1=="yes"{print $2; exit}' || true)

    local options="${toggle_label}\n"
    if [[ "$radio" == "enabled" ]]; then
      options+="󰑓  Rescan Networks\n"
      if [[ -n "$active" ]]; then
        options+="󰅙  Disconnect (${active})\n"
      fi
      list=$(nmcli -t -f IN-USE,SIGNAL,SECURITY,SSID dev wifi list --rescan no 2>/dev/null \
        | awk -F: 'NF>=4 && $4!="" && !seen[$4]++ {
            mark = ($1=="*") ? "●" : " "
            sec = ($3!="" && $3!="--") ? "󰌾" : " "
            printf "  %s %s %3s%%  %s\n", mark, sec, $2, $4
          }' | sort -t' ' -k4 -nr || true)
      if [[ -n "$list" ]]; then
        options+="${list}\n"
      fi
    fi
    options+="󰒓  Network Editor (GUI)\n"
    options+="󰌍  Back"

    choice=$(printf "%b" "$options" | rofi_menu "Wi-Fi" || true)
    [[ -z "$choice" || "$choice" == *"Back" ]] && return

    case "$choice" in
      *"Turn Wi-Fi Off")
        nmcli radio wifi off && notify "Wi-Fi" "Turned off"
        ;;
      *"Turn Wi-Fi On")
        nmcli radio wifi on && notify "Wi-Fi" "Turned on"
        sleep 1
        ;;
      *"Rescan Networks")
        notify "Wi-Fi" "Scanning..."
        nmcli dev wifi rescan 2>/dev/null || true
        sleep 1
        ;;
      *"Disconnect"*)
        local iface
        iface=$(nmcli -t -f DEVICE,TYPE,STATE dev status 2>/dev/null | awk -F: '$2=="wifi" && $3=="connected"{print $1; exit}' || true)
        [[ -n "$iface" ]] && nmcli dev disconnect "$iface" && notify "Wi-Fi" "Disconnected"
        ;;
      *"Network Editor (GUI)")
        nm-connection-editor &
        exit 0
        ;;
      *)
        local ssid
        ssid=$(sed -E 's/^  [● ] [󰌾 ] +[0-9]+%  //' <<< "$choice")
        if [[ -n "$ssid" ]]; then
          if nmcli -t -f NAME connection show 2>/dev/null | grep -qxF "$ssid"; then
            nmcli connection up id "$ssid" && notify "Wi-Fi" "Connected to $ssid" || notify "Wi-Fi" "Failed to connect to $ssid"
          else
            if nmcli dev wifi connect "$ssid" >/dev/null 2>&1; then
              notify "Wi-Fi" "Connected to $ssid"
            else
              local pass
              pass=$(printf '' | rofi_prompt_secret "Password: $ssid" || true)
              if [[ -n "$pass" ]]; then
                nmcli dev wifi connect "$ssid" password "$pass" >/dev/null 2>&1 \
                  && notify "Wi-Fi" "Connected to $ssid" \
                  || notify "Wi-Fi" "Wrong password or failed: $ssid"
              fi
            fi
          fi
        fi
        ;;
    esac
  done
}

# ───────────────────────── Bluetooth Submenu ─────────────────────────
bluetooth_menu() {
  while true; do
    local powered toggle_label devices choice
    if bluetoothctl show 2>/dev/null | grep -q 'Powered: yes'; then
      powered=true
      toggle_label="󰂲  Turn Bluetooth Off"
    else
      powered=false
      toggle_label="󰂯  Turn Bluetooth On"
    fi

    local options="${toggle_label}\n"
    if [[ "$powered" == "true" ]]; then
      options+="󰑓  Scan for Devices (8s)\n"
      devices=$(bluetoothctl devices 2>/dev/null | while read -r _ mac name; do
        [[ -z "${mac:-}" ]] && continue
        if bluetoothctl info "$mac" 2>/dev/null | grep -q 'Connected: yes'; then
          printf "  ● %s [%s]\n" "${name:-$mac}" "$mac"
        else
          printf "    %s [%s]\n" "${name:-$mac}" "$mac"
        fi
      done || true)
      if [[ -n "$devices" ]]; then
        options+="${devices}\n"
      fi
    fi
    options+="󰒓  Blueman Manager (GUI)\n"
    options+="󰌍  Back"

    choice=$(printf "%b" "$options" | rofi_menu "Bluetooth" || true)
    [[ -z "$choice" || "$choice" == *"Back" ]] && return

    case "$choice" in
      *"Turn Bluetooth Off")
        bluetoothctl power off >/dev/null 2>&1 && notify "Bluetooth" "Turned off"
        ;;
      *"Turn Bluetooth On")
        bluetoothctl power on >/dev/null 2>&1 && notify "Bluetooth" "Turned on"
        ;;
      *"Scan for Devices"*)
        notify "Bluetooth" "Scanning for 8 seconds..."
        bluetoothctl --timeout 8 scan on >/dev/null 2>&1 || true
        ;;
      *"Blueman Manager (GUI)")
        blueman-manager &
        exit 0
        ;;
      *"["*"]"*)
        local mac
        mac=$(sed -n 's/.*\[\([0-9A-Fa-f:]*\)\].*/\1/p' <<< "$choice")
        if [[ -n "$mac" ]]; then
          if bluetoothctl info "$mac" 2>/dev/null | grep -q 'Connected: yes'; then
            bluetoothctl disconnect "$mac" >/dev/null 2>&1 && notify "Bluetooth" "Disconnected $mac"
          else
            notify "Bluetooth" "Connecting $mac..."
            bluetoothctl trust "$mac" >/dev/null 2>&1 || true
            bluetoothctl connect "$mac" >/dev/null 2>&1 \
              && notify "Bluetooth" "Connected $mac" \
              || notify "Bluetooth" "Failed to connect $mac"
          fi
        fi
        ;;
    esac
  done
}

# ─────────────────────────── Audio Submenu ───────────────────────────
audio_menu() {
  while true; do
    local vol_info mic_info choice
    vol_info=$(get_audio_summary)
    if wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null | grep -q '\[MUTED\]'; then
      mic_info="Muted"
    else
      mic_info="Live"
    fi

    local options="󰕾  Volume +5% (${vol_info})\n"
    options+="󰖀  Volume -5%\n"
    options+="󰖁  Toggle Speaker Mute (${vol_info})\n"
    options+="󰍬  Toggle Mic Mute (${mic_info})\n"
    options+="󰓃  Select Output Device\n"
    options+="󰍮  Select Input Device\n"
    options+="󰕾  Volume Presets (25/50/75/100%)\n"
    options+="󰒓  Audio Mixer (pavucontrol)\n"
    options+="󰌍  Back"

    choice=$(printf "%b" "$options" | rofi_menu "Audio" || true)
    [[ -z "$choice" || "$choice" == *"Back" ]] && return

    case "$choice" in
      *"Volume +5%"*)
        wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+
        ;;
      *"Volume -5%"*)
        wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-
        ;;
      *"Toggle Speaker Mute"*)
        wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle
        ;;
      *"Toggle Mic Mute"*)
        wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle
        ;;
      *"Select Output Device")
        local sinks selected sink_name
        sinks=$(pactl -f json list sinks 2>/dev/null | python3 -c '
import json, sys
for s in json.load(sys.stdin):
    desc = s.get("description") or s["name"]
    print(f"{desc} | {s[\"name\"]}")
' 2>/dev/null || pactl list short sinks | awk '{print $2 " | " $2}')
        selected=$(printf '%s\n' "$sinks" | rofi_menu "Output Device" || true)
        if [[ -n "$selected" ]]; then
          sink_name=$(awk -F' \\| ' '{print $NF}' <<< "$selected")
          pactl set-default-sink "$sink_name" && notify "Audio Output" "$selected"
        fi
        ;;
      *"Select Input Device")
        local sources selected src_name
        sources=$(pactl -f json list sources 2>/dev/null | python3 -c '
import json, sys
for s in json.load(sys.stdin):
    if s["name"].endswith(".monitor"):
        continue
    desc = s.get("description") or s["name"]
    print(f"{desc} | {s[\"name\"]}")
' 2>/dev/null || pactl list short sources | awk '$2 !~ /\.monitor$/ {print $2 " | " $2}')
        selected=$(printf '%s\n' "$sources" | rofi_menu "Input Device" || true)
        if [[ -n "$selected" ]]; then
          src_name=$(awk -F' \\| ' '{print $NF}' <<< "$selected")
          pactl set-default-source "$src_name" && notify "Audio Input" "$selected"
        fi
        ;;
      *"Volume Presets"*)
        local preset
        preset=$(printf "25%%\n50%%\n75%%\n100%%" | rofi_menu "Volume Level" || true)
        if [[ -n "$preset" ]]; then
          wpctl set-volume @DEFAULT_AUDIO_SINK@ "$preset"
        fi
        ;;
      *"Audio Mixer"*)
        pavucontrol &
        exit 0
        ;;
    esac
  done
}

# ─────────────────────── Display & HDMI Submenu ──────────────────────
hypr_is_lua() {
  hyprctl eval 'return true' >/dev/null 2>&1
}

apply_monitor_mode() {
  local output="$1" mode="$2" pos="$3" scale="${4:-1}" mirror="${5:-}"
  if hypr_is_lua; then
    # Always pass `mirror` explicitly ("" clears any previous mirror in Hyprland 0.57+)
    hyprctl eval "hl.monitor({ output = \"${output}\", mode = \"${mode}\", position = \"${pos}\", scale = ${scale}, mirror = \"${mirror}\", disabled = false })" >/dev/null 2>&1
  else
    if [[ -n "$mirror" ]]; then
      hyprctl keyword monitor "${output},${mode},${pos},${scale},mirror,${mirror}" >/dev/null 2>&1
    else
      hyprctl keyword monitor "${output},${mode},${pos},${scale}" >/dev/null 2>&1
    fi
  fi
}

disable_monitor() {
  local output="$1"
  if hypr_is_lua; then
    hyprctl eval "hl.monitor({ output = \"${output}\", disabled = true })" >/dev/null 2>&1
  else
    hyprctl keyword monitor "${output},disable" >/dev/null 2>&1
  fi
}

get_monitor_modes() {
  local mon="$1"
  hyprctl monitors all -j 2>/dev/null | python3 -c "
import json, sys, re
target = sys.argv[1]
for m in json.load(sys.stdin):
    if m.get('name') == target:
        w, h = m.get('width', 1920), m.get('height', 1080)
        rates = sorted({round(float(r)) for mode in m.get('availableModes', [])
                        for r in re.findall(r'^%dx%d@([0-9.]+)Hz$' % (w, h), mode)})
        if not rates:
            rates = [60]
        print(f'{w}x{h}|{min(rates)}|{max(rates)}|{round(float(m.get(\"refreshRate\", 60)))}')
        break
" "$mon" 2>/dev/null || echo "1920x1080|60|60|60"
}

display_menu() {
  while true; do
    local internal external mode_info res min_hz max_hz cur_hz cur_bright choice
    internal=$(get_primary_monitor)
    external=$(get_external_monitor)
    mode_info=$(get_monitor_modes "$internal")
    IFS='|' read -r res min_hz max_hz cur_hz <<< "$mode_info"
    cur_bright=$(brightnessctl -m 2>/dev/null | awk -F, '{print $4; exit}' || echo "?")

    local options="󰃠  Brightness (${cur_bright})\n"
    options+="󰔄  Refresh Rate: ${min_hz} Hz (Battery)  [now: ${cur_hz}Hz]\n"
    if [[ "$max_hz" != "$min_hz" ]]; then
      options+="󰔄  Refresh Rate: ${max_hz} Hz (AC)\n"
    fi
    if [[ -n "$external" ]]; then
      options+="󰍺  ${external}: Extend Right\n"
      options+="󰍺  ${external}: Extend Above\n"
      options+="󰍺  ${external}: Mirror ${internal}\n"
      options+="󰌢  Internal Only (disable ${external})\n"
      options+="󰍹  External Only (${external})\n"
    else
      options+="󰍹  No external display detected\n"
    fi
    options+="󰌍  Back"

    choice=$(printf "%b" "$options" | rofi_menu "Display" || true)
    [[ -z "$choice" || "$choice" == *"Back" ]] && return

    case "$choice" in
      *"Brightness"*)
        local b
        b=$(printf "10%%\n20%%\n35%%\n50%%\n70%%\n100%%" | rofi_menu "Brightness" || true)
        [[ -n "$b" ]] && brightnessctl set "$b" >/dev/null 2>&1
        ;;
      *"${min_hz} Hz"*)
        apply_monitor_mode "$internal" "${res}@${min_hz}" "0x0" 1
        notify "Display" "${internal} set to ${res} @ ${min_hz} Hz"
        ;;
      *"${max_hz} Hz"*)
        apply_monitor_mode "$internal" "${res}@${max_hz}" "0x0" 1
        notify "Display" "${internal} set to ${res} @ ${max_hz} Hz"
        ;;
      *"Extend Right")
        apply_monitor_mode "$internal" "preferred" "0x0" 1
        apply_monitor_mode "$external" "preferred" "auto-right" 1
        notify "Display" "Extended ${external} to right"
        ;;
      *"Extend Above")
        apply_monitor_mode "$internal" "preferred" "0x0" 1
        apply_monitor_mode "$external" "preferred" "auto-up" 1
        notify "Display" "Extended ${external} above"
        ;;
      *"Mirror"*)
        apply_monitor_mode "$internal" "preferred" "0x0" 1
        apply_monitor_mode "$external" "preferred" "auto" 1 "$internal"
        notify "Display" "Mirroring ${internal} → ${external}"
        ;;
      *"Internal Only"*)
        disable_monitor "$external"
        apply_monitor_mode "$internal" "preferred" "0x0" 1
        notify "Display" "${external} disabled (dGPU can sleep)"
        ;;
      *"External Only"*)
        apply_monitor_mode "$external" "preferred" "0x0" 1
        disable_monitor "$internal"
        notify "Display" "External only (${external})"
        ;;
    esac
  done
}

# ──────────────────────── Power & Battery Menu ───────────────────────
power_settings_menu() {
  while true; do
    local mode_state epp boost dgpu choice
    if [[ -f "$HOME/.cache/hypr/battery-mode" ]]; then
      mode_state="ON (Eco)"
    else
      mode_state="OFF (Normal)"
    fi
    epp=$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference 2>/dev/null || echo "n/a")
    boost=$(cat /sys/devices/system/cpu/cpufreq/boost 2>/dev/null || echo "n/a")
    dgpu=$(get_dgpu_status)

    local options="󰂄  Toggle Battery Mode  [${mode_state}]\n"
    options+="󰒓  Info: CPU EPP=${epp} | Boost=${boost}\n"
    options+="󰢮  Info: NVIDIA dGPU=${dgpu}\n"
    if command -v tlp >/dev/null 2>&1; then
      options+="󰁹  Force TLP Battery Profile\n"
      options+="󰚥  Force TLP AC Profile\n"
      options+="󰋼  TLP Battery Status (Terminal)\n"
    fi
    options+="󰌍  Back"

    choice=$(printf "%b" "$options" | rofi_menu "Power & Battery" || true)
    [[ -z "$choice" || "$choice" == *"Back" ]] && return

    case "$choice" in
      *"Toggle Battery Mode"*)
        "$BATTERY_MODE_SCRIPT" toggle
        notify "Power" "Battery Mode toggled"
        ;;
      *"Force TLP Battery Profile")
        pkexec tlp bat && notify "TLP" "Battery profile active"
        ;;
      *"Force TLP AC Profile")
        pkexec tlp ac && notify "TLP" "AC profile active"
        ;;
      *"TLP Battery Status"*)
        kitty -e bash -c 'sudo tlp-stat -b; echo; read -rp "Press Enter to close..."' &
        exit 0
        ;;
    esac
  done
}

# ─────────────────────── Full GUI Apps Submenu ───────────────────────
gui_menu() {
  local options=""
  command -v gnome-control-center >/dev/null 2>&1 && options+="󰒓  GNOME Settings\n"
  command -v nm-connection-editor >/dev/null 2>&1 && options+="󰖩  Network Connections\n"
  command -v blueman-manager >/dev/null 2>&1 && options+="󰂯  Bluetooth Manager (Blueman)\n"
  command -v pavucontrol >/dev/null 2>&1 && options+="󰕾  Audio Mixer (pavucontrol)\n"
  options+="󰌍  Back"

  local choice
  choice=$(printf "%b" "$options" | rofi_menu "GUI Settings" || true)
  [[ -z "$choice" || "$choice" == *"Back" ]] && return

  case "$choice" in
    *"GNOME Settings") XDG_CURRENT_DESKTOP=GNOME gnome-control-center & ;;
    *"Network Connections") nm-connection-editor & ;;
    *"Bluetooth Manager"*) blueman-manager & ;;
    *"Audio Mixer"*) pavucontrol & ;;
  esac
  exit 0
}

# ───────────────────────────── Main Menu ─────────────────────────────
main() {
  while true; do
    local wifi bt audio bat choice
    wifi=$(get_wifi_summary)
    bt=$(get_bt_summary)
    audio=$(get_audio_summary)
    bat=$(get_battery_summary)

    local options="󰖩  Wi-Fi  (${wifi})\n"
    options+="󰂯  Bluetooth  (${bt})\n"
    options+="󰕾  Audio  (${audio})\n"
    options+="󰍹  Display & HDMI\n"
    options+="󰂄  Power & Battery  (${bat})\n"
    options+="󰏘  Wallpaper & Theme\n"
    options+="󰒓  Full GUI Settings…"

    choice=$(printf "%b" "$options" | rofi_menu "Settings" || true)
    [[ -z "$choice" ]] && exit 0

    case "$choice" in
      *"Wi-Fi"*) wifi_menu ;;
      *"Bluetooth"*) bluetooth_menu ;;
      *"Audio"*) audio_menu ;;
      *"Display & HDMI"*) display_menu ;;
      *"Power & Battery"*) power_settings_menu ;;
      *"Wallpaper & Theme"*)
        "$HOME/.config/rofi/wallgen-menu.sh" &
        exit 0
        ;;
      *"Full GUI Settings"*) gui_menu ;;
    esac
  done
}

# Allow jumping directly into a submenu from Waybar clicks or keybinds
case "${1:-}" in
  wifi) wifi_menu ;;
  bluetooth) bluetooth_menu ;;
  audio) audio_menu ;;
  display) display_menu ;;
  power) power_settings_menu ;;
  *) main ;;
esac

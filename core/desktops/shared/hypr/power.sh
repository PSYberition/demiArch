#!/usr/bin/env bash
# The power menu: the bar's ⏻ button and Super+Escape. It is a toggle: when it is open, the
# same button or key closes it, so power menus never stack. An open app drawer is replaced by
# the power menu. The lock never waits: a press while another toggle is still deciding does
# nothing.
set -uo pipefail

here=$(dirname "$(readlink -f "$0")")
uid=$(id -u)

exec 9>"${XDG_RUNTIME_DIR:-/tmp}/demiarch-launcher.$uid.lock"
flock -n 9 || exit 0

if "$here/launcher.sh" running "--dmenu --prompt Power"; then
  pkill -u "$uid" -x 'rofi|wofi' 2>/dev/null
  exit 0
fi
# An open app drawer (rofi) is replaced by the power menu.
pkill -u "$uid" -x 'rofi|wofi' 2>/dev/null
exec 9>&-

choice=$(printf '%s\n' "Lock" "Log out" "Restart" "Shut down" "Sleep" \
  | wofi --dmenu --prompt "Power" --width 280 --height 260 --cache-file /dev/null) || exit 0

case $choice in
  "Lock")      loginctl lock-session ;;
  "Log out")   hyprctl dispatch 'hl.dsp.exit()' ;;
  "Restart")   systemctl reboot ;;
  "Shut down") systemctl poweroff ;;
  "Sleep")     systemctl suspend ;;
esac

#!/usr/bin/env bash
# The power menu: the bar's ⏻ button and Super+Escape. It is a toggle: when it is open, the
# same button or key closes it, so power menus never stack. An open app drawer is replaced by
# the power menu. It is a rofi dmenu in the launcher's theme, so a click outside
# it closes it too. The lock never waits: a press while another toggle is still deciding
# does nothing.
set -uo pipefail

here=$(dirname "$(readlink -f "$0")")
uid=$(id -u)

exec 9>"${XDG_RUNTIME_DIR:-/tmp}/demiarch-launcher.$uid.lock"
flock -n 9 || exit 0

if "$here/launcher.sh" running "-dmenu -p Power"; then
  pkill -u "$uid" -x rofi 2>/dev/null
  exit 0
fi
# An open app drawer (rofi) is replaced by the power menu.
pkill -u "$uid" -x rofi 2>/dev/null
exec 9>&-

# The launcher's rofi theme, narrower, five rows and the prompt in place of the search hint.
# rofi 2 rejects an auto height (that is the parser error on the power menu).
# The theme makes the window the whole screen (see theme.rasi). To center the power menu's
# own box in it without a hardcoded height, the window has no padding and holds spacer boxes
# above, below and beside mainbox that share the free space (expand: true). mainbox keeps the
# 280px width and sizes its height to its rows: the listview has fixed-height true, so it asks
# for exactly "lines" rows whatever font, size or DPI is used. lines is the number of entries.
choice=$(printf '%s\n' "Lock" "Log out" "Restart" "Shut down" "Sleep" \
  | rofi -dmenu -p Power -no-custom -i \
      -theme-str 'window { padding: 0px; children: [ vspace-top, hbox-middle, vspace-bottom ]; } vspace-top, vspace-bottom { expand: true; background-color: transparent; } hbox-middle { expand: false; orientation: horizontal; children: [ hspace-left, mainbox, hspace-right ]; background-color: transparent; } hspace-left, hspace-right { expand: true; background-color: transparent; } mainbox { expand: false; width: 280px; } listview { lines: 5; fixed-height: true; } inputbar { children: [ prompt, entry ]; spacing: 8px; } prompt { text-color: @primary; } entry { placeholder: ""; }') || exit 0

case $choice in
  "Lock")      loginctl lock-session ;;
  "Log out")   hyprctl dispatch 'hl.dsp.exit()' ;;
  "Restart")   systemctl reboot ;;
  "Shut down") systemctl poweroff ;;
  "Sleep")     systemctl suspend ;;
esac

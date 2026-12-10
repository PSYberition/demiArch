#!/usr/bin/env bash
# The app drawer (rofi): Super+Space, Super+R and the bar's Apps button. It is a toggle: when
# the drawer is open, the same key or button closes it, so drawers never stack. A power menu
# that is open is replaced by the drawer. The lock never waits: a press while another toggle
# is still deciding does nothing.
#
#   launcher.sh          open the drawer, or close it when it is open
#   launcher.sh running ARGS
#                        exit 0 when a launcher of this account (rofi, or wofi for the power
#                        menu) started with ARGS is open (power.sh uses this)
set -uo pipefail

uid=$(id -u)

# running_launcher [ARGS]: a rofi or wofi of this account is open; with ARGS, only one whose
# command line contains ARGS ("-show drun" is the drawer, "--dmenu --prompt Power" the power
# menu).
running_launcher() {
  local pid cmd
  for pid in $(pgrep -u "$uid" -x 'rofi|wofi'); do
    cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null) || continue
    [[ -z ${1:-} || " $cmd " == *" $1 "* ]] && return 0
  done
  return 1
}

# close_launchers: close this account's open rofi or wofi.
close_launchers() { pkill -u "$uid" -x 'rofi|wofi' 2>/dev/null; }

if [[ ${1:-} == running ]]; then
  shift
  running_launcher "$*"
  exit
fi

exec 9>"${XDG_RUNTIME_DIR:-/tmp}/demiarch-launcher.$uid.lock"
flock -n 9 || exit 0

if running_launcher "-show drun"; then
  close_launchers
  exit 0
fi

# The power menu (wofi) is open: close it first.
close_launchers
exec 9>&-
exec rofi -show drun

#!/usr/bin/env bash
# The login loading screen: the dA mark fullscreen on the wallpaper colors (loading.py, a GTK
# layer-shell overlay) while the desktop comes up. autostart.lua starts it first.
#
#   loading.sh start   show it, wait until the desktop is ready, then fade it out
#   loading.sh off     never show it again (creates ~/.config/hypr/loading.disable)
#   loading.sh on      show it at every login again
#
# Ready means: the wallpaper is set (swaybg), waybar and swaync run, the tray is up
# (StatusNotifierWatcher), and, when the Hyprland plugins are built, they are loaded. It
# never waits longer than 15 seconds. It also ends on Esc, any key or a click (loading.py), and
# loading.py ends itself after 20 seconds, so it cannot trap anyone. DEMIARCH_LOADING=0 in the
# environment skips it for one session. Without python-gobject, gtk-layer-shell or a
# layer-shell compositor the login just has no loading screen.
set -uo pipefail

config=${XDG_CONFIG_HOME:-$HOME/.config}
state=${XDG_STATE_HOME:-$HOME/.local/state}/demiarch
disable=$config/hypr/loading.disable
timeout=${DEMIARCH_LOADING_TIMEOUT:-15}
uid=$(id -u)

ready_wallpaper() { pgrep -u "$uid" -x swaybg >/dev/null; }
ready_bar()       { pgrep -u "$uid" -x waybar >/dev/null && pgrep -u "$uid" -x swaync >/dev/null; }
ready_tray()      { busctl --user list 2>/dev/null | grep -q 'org.kde.StatusNotifierWatcher'; }
# Only when the plugins were built here, and not skipped: otherwise there is nothing to wait for.
ready_plugins() {
  [[ -f $state/plugins-built && ! -f $state/plugins-skip ]] || return 0
  hyprctl plugin list 2>/dev/null | grep -qiE 'hyprfocus|borders-plus-plus|dynamic.cursors'
}
ready() { ready_wallpaper && ready_bar && ready_tray && ready_plugins; }

start() {
  [[ -e $disable || ${DEMIARCH_LOADING:-1} == 0 ]] && exit 0
  command -v python3 >/dev/null || exit 0
  exec 9>"${XDG_RUNTIME_DIR:-/tmp}/demiarch-loading.$uid.lock"
  flock -n 9 || exit 0
  python3 "$(dirname "$(readlink -f "$0")")/loading.py" &
  local pid=$! i
  # 10 checks a second; the overlay may end early by itself (a key, a click, no layer shell).
  for (( i = 0; i < timeout * 10; i++ )); do
    kill -0 "$pid" 2>/dev/null || exit 0
    ready && break
    sleep 0.1
  done
  kill -USR1 "$pid" 2>/dev/null
  for (( i = 0; i < 30; i++ )); do kill -0 "$pid" 2>/dev/null || exit 0; sleep 0.1; done
  kill -TERM "$pid" 2>/dev/null; sleep 0.5; kill -KILL "$pid" 2>/dev/null
  exit 0
}

case ${1:-start} in
  start) start ;;
  off)   mkdir -p "${disable%/*}" && : > "$disable" && echo "The loading screen is off. 'loading.sh on' brings it back." ;;
  on)    rm -f "$disable" && echo "The loading screen is on." ;;
  *)     sed -n '2,8p' "$0" >&2; exit 1 ;;
esac

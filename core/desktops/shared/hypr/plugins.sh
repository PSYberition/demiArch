#!/usr/bin/env bash
# PSY's Hyprland plugins, built on this computer by hyprpm.
#
#   plugins.sh build [standard|tiling]  build and switch on the plugins for that desktop
#                                       (default: the one ~/.config/hypr/mode.lua belongs to)
#   plugins.sh login                    at login (autostart.lua): load them, or, when they are
#                                       not built yet or no longer match Hyprland, open a
#                                       terminal that offers to build them
#   plugins.sh list                     what hyprpm has
#
# Both desktops: dynamic-cursors, hyprfocus and borders-plus-plus. The standard desktop also
# switches on hyprbars (title bars); the tiling desktop switches it off.
#
# hyprpm builds as you and asks sudo, with your own password, to install what it built under
# /var/cache/hyprpm. Demiarch adds no sudo rule for it. "plugins.sh build" never runs without
# you: at login it opens a terminal first, and "Skip" there is remembered (delete
# ~/.local/state/demiarch/plugins-skip to be asked again).
set -uo pipefail

hypr=${XDG_CONFIG_HOME:-$HOME/.config}/hypr
state=${XDG_STATE_HOME:-$HOME/.local/state}/demiarch
skip=$state/plugins-skip
built=$state/plugins-built
mkdir -p "$state"

repos=(
  "hyprland-plugins https://github.com/hyprwm/hyprland-plugins"
  "dynamic-cursors https://github.com/VirtCode/hypr-dynamic-cursors"
)
both=(borders-plus-plus hyprfocus dynamic-cursors)

profile() {
  case $(readlink "$hypr/mode.lua" 2>/dev/null) in
    */tiling/*) echo tiling ;;
    *)          echo standard ;;
  esac
}

plain_list() { hyprpm list 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g'; }

# has_repo NAME / enabled PLUGIN: read from hyprpm list.
has_repo() { plain_list | grep -q "Repository $1 "; }
enabled() {
  plain_list | awk -v p="$1" '
    /Plugin / { name = $NF; next }
    /enabled:/ && name == p { print $NF; exit }' | grep -q true
}

build() {
  local desk=${1:-$(profile)} line name url plugin
  command -v hyprpm >/dev/null || { echo "hyprpm is not installed: demiarch converge adds it" >&2; return 1; }
  if [[ -z ${XDG_RUNTIME_DIR:-} ]]; then
    XDG_RUNTIME_DIR=$(mktemp -d); export XDG_RUNTIME_DIR
  fi
  echo "Building PSY's Hyprland plugins for the $desk desktop. sudo may ask for your password."
  hyprpm update || return 1
  for line in "${repos[@]}"; do
    read -r name url <<< "$line"
    has_repo "$name" && continue
    yes | hyprpm add "$url" || return 1
  done
  for plugin in "${both[@]}"; do
    enabled "$plugin" || hyprpm enable "$plugin" || return 1
  done
  if [[ $desk == standard ]]; then
    enabled hyprbars || hyprpm enable hyprbars || return 1
  else
    if enabled hyprbars; then hyprpm disable hyprbars || return 1; fi
  fi
  { echo "desktop=$desk"; Hyprland --version 2>/dev/null | head -n1; } > "$built"
  rm -f "$skip"
  [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && hyprpm reload
  echo "Done."
}

# The terminal the login offers.
offer() {
  local answer
  cat <<'TEXT'
Demiarch: Hyprland plugins

The desktop works without them. With them you get PSY's moving cursor, the focus slide,
an extra window border, and title bars on the standard desktop. hyprpm builds them on this
computer (a few minutes, needs the internet) and sudo asks for your password to install them.

TEXT
  read -rp "Build them now? [Y]es / [s]kip for good / [l]ater: " answer
  case ${answer,,} in
    s*) touch "$skip"; echo "Skipped. Run ~/.config/hypr/plugins.sh build any time." ;;
    l*) echo "Asking again at the next login." ;;
    *)  build "$(profile)" || echo "It did not work this time; it is offered again at the next login." ;;
  esac
  read -rp "Press Enter to close. " _
}

login() {
  command -v hyprpm >/dev/null || return 0
  if [[ -f $built ]] && hyprpm reload; then return 0; fi
  [[ -f $skip ]] && return 0
  command -v ghostty >/dev/null || return 0
  ghostty --class=org.demiarch.float --title="Demiarch: Hyprland plugins" -e "$0" offer
}

case ${1:-} in
  build) build "${2:-}" ;;
  login) login ;;
  offer) offer ;;
  list)  plain_list ;;
  *)     sed -n '2,18p' "$0" >&2; exit 1 ;;
esac

#!/usr/bin/env bash
# Minimize and restore for Standard mode, shared by every trigger: Super+Down, the hyprbars
# minimize button, an app's own minimize request, Super+D and clicks in the taskbar
# (waybar/taskbar.sh).
#
#   minimize.sh minimize [ADDRESS]   minimize the window (default: the focused one)
#   minimize.sh restore ADDRESS      bring a minimized window back and focus it
#   minimize.sh toggle [ADDRESS]     minimize it, or restore it when it is minimized
#   minimize.sh show-desktop         Super+D: show or hide the minimized windows
#   minimize.sh adopt                tag windows left on special:minimized (older sessions)
#
# A minimized window stays on its own workspace, so it stays in that workspace's inline
# taskbar. It is tagged "demiarch-minimized"; a window rule in mode-common.lua makes tagged
# windows invisible and deaf to clicks and focus. Super+D swaps the tag for
# "demiarch-revealed", which shows them again, still minimized.
#
# The workspace each window was minimized from, and whether Super+D is showing them, are kept
# in $XDG_RUNTIME_DIR/demiarch (session state; falls back to the state directory).
set -uo pipefail

MIN_TAG=demiarch-minimized
SHOW_TAG=demiarch-revealed

if [[ -n ${XDG_RUNTIME_DIR:-} ]]; then
  run_dir=$XDG_RUNTIME_DIR/demiarch
else
  run_dir=${XDG_STATE_HOME:-$HOME/.local/state}/demiarch/runtime
fi
origins=$run_dir/minimized-origins
revealed_flag=$run_dir/minimized-revealed
state=${XDG_STATE_HOME:-$HOME/.local/state}/demiarch

command -v hyprctl >/dev/null && command -v jq >/dev/null || exit 0

# current_mode: the saved choice, else the mode this install started with.
current_mode() {
  local saved=''
  [[ -r $state/desktop-mode ]] && saved=$(head -n 1 "$state/desktop-mode" | tr -d '[:space:]')
  case $saved in
    standard|tiling) echo "$saved"; return ;;
  esac
  case $(readlink "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/mode.lua" 2>/dev/null) in
    */desktops/tiling/*|*/desktops/native/*) echo tiling ;;
    *)                                      echo standard ;;
  esac
}

dispatch() { hyprctl dispatch "$1" >/dev/null 2>&1 || true; }

clients=''
load_clients() { clients=$(hyprctl clients -j 2>/dev/null) || clients='[]'; }

active_address() { hyprctl activewindow -j 2>/dev/null | jq -r '.address // empty'; }

# field ADDRESS JQ: one field of that window, empty when it is gone.
field() {
  jq -r --arg a "$1" ".[] | select(.address == \$a) | $2" <<< "$clients" 2>/dev/null
}

tags_of() { field "$1" '[(.tags // [])[] | sub("\\*$"; "")] | join(" ")'; }
window_exists() { [[ -n $(field "$1" '.address') ]]; }
window_workspace() { field "$1" '.workspace.name'; }
has_tag() { [[ " $(tags_of "$1") " == *" $2 "* ]]; }
is_minimized() {
  has_tag "$1" "$MIN_TAG" || has_tag "$1" "$SHOW_TAG" || [[ $(window_workspace "$1") == special:minimized ]]
}

tag() { dispatch "hl.dsp.window.tag({ window = \"address:$1\", tag = \"$2\" })"; }

sel() { printf 'window = "address:%s"' "$1"; }

focus() { dispatch "hl.dsp.focus({ $(sel "$1") })"; }

# ── remembered workspaces ────────────────────────────────────────────────────────────────
remember_origin() {
  local address=$1 ws=$2 tmp
  mkdir -p "$run_dir"
  tmp=$(mktemp "$origins.XXXXXX" 2>/dev/null) || return 0
  { [[ -r $origins ]] && awk -v a="$address" '$1 != a' "$origins"; printf '%s\t%s\n' "$address" "$ws"; } > "$tmp"
  mv -f "$tmp" "$origins"
}

origin_of() {
  [[ -r $origins ]] && awk -v a="$1" '$1 == a { print $2; exit }' "$origins"
  return 0
}

forget_origin() {
  local tmp
  [[ -r $origins ]] || return 0
  tmp=$(mktemp "$origins.XXXXXX" 2>/dev/null) || return 0
  awk -v a="$1" '$1 != a' "$origins" > "$tmp"
  mv -f "$tmp" "$origins"
}

# Drop entries of windows that are closed or no longer minimized.
prune_origins() {
  local tmp address keep=''
  [[ -r $origins ]] || return 0
  while read -r address _; do
    if [[ -n $address ]] && window_exists "$address" && is_minimized "$address"; then
      keep+="$address "
    fi
  done < "$origins"
  tmp=$(mktemp "$origins.XXXXXX" 2>/dev/null) || return 0
  awk -v keep=" $keep " 'index(keep, " " $1 " ")' "$origins" > "$tmp"
  mv -f "$tmp" "$origins"
}

revealed() { [[ -e $revealed_flag ]]; }

# ── actions ──────────────────────────────────────────────────────────────────────────────
minimize() {
  local address=$1 ws active next
  window_exists "$address" || return 0
  is_minimized "$address" && return 0
  ws=$(window_workspace "$address")
  [[ $ws == special:* ]] && return 0
  remember_origin "$address" "$ws"
  active=$(active_address)
  if revealed; then tag "$address" "+$SHOW_TAG"; else tag "$address" "+$MIN_TAG"; fi
  # The hidden window must not keep the keyboard: focus the most recently used (lowest
  # focusHistoryID) window of the same workspace that is not minimized. Focusing the workspace
  # itself would do nothing, since it is already active.
  if [[ $active == "$address" ]] && ! revealed; then
    next=$(jq -r --arg a "$address" --arg ws "$ws" --arg m "$MIN_TAG" --arg s "$SHOW_TAG" '
      [ .[]
        | select(.address != $a and .workspace.name == $ws)
        | select([ (.tags // [])[] | sub("\\*$"; "") ] | (index($m) or index($s)) | not) ]
      | sort_by(.focusHistoryID // 1000000) | .[0].address // empty' <<< "$clients" 2>/dev/null)
    [[ -n $next ]] && focus "$next"
  fi
  load_clients
  prune_origins
}

restore() {
  local address=$1 ws origin
  window_exists "$address" || { forget_origin "$address"; return 0; }
  ws=$(window_workspace "$address")
  if [[ $ws == special:minimized ]]; then
    # Minimized by an older config: put it back on the workspace it came from.
    origin=$(origin_of "$address")
    [[ $origin =~ ^[0-9]+$ ]] || origin=$(hyprctl activeworkspace -j 2>/dev/null | jq -r '.name // empty')
    [[ -n $origin ]] && dispatch "hl.dsp.window.move({ $(sel "$address"), workspace = \"$origin\", follow = false })"
  fi
  tag "$address" "-$MIN_TAG"
  tag "$address" "-$SHOW_TAG"
  forget_origin "$address"
  focus "$address"
}

toggle() {
  if is_minimized "$1"; then restore "$1"; else minimize "$1"; fi
}

# Super+D: show the minimized windows where they are, or hide them again.
show_desktop() {
  local address
  mkdir -p "$run_dir"
  if revealed; then
    rm -f "$revealed_flag"
    for address in $(jq -r '.[] | .address' <<< "$clients"); do
      if has_tag "$address" "$SHOW_TAG"; then
        tag "$address" "-$SHOW_TAG"
        tag "$address" "+$MIN_TAG"
      fi
    done
  else
    touch "$revealed_flag"
    for address in $(jq -r '.[] | .address' <<< "$clients"); do
      if has_tag "$address" "$MIN_TAG"; then
        tag "$address" "-$MIN_TAG"
        tag "$address" "+$SHOW_TAG"
      fi
    done
  fi
}

# Windows left on special:minimized by an older config come back to the workspace in view,
# minimized, so they show up in its taskbar.
adopt() {
  local address target
  target=$(hyprctl activeworkspace -j 2>/dev/null | jq -r '.name // empty')
  [[ $target =~ ^[0-9]+$ ]] || return 0
  for address in $(jq -r '.[] | select(.workspace.name == "special:minimized") | .address' <<< "$clients"); do
    dispatch "hl.dsp.window.move({ $(sel "$address"), workspace = \"$target\", follow = false })"
    if revealed; then tag "$address" "+$SHOW_TAG"; else tag "$address" "+$MIN_TAG"; fi
    remember_origin "$address" "$target"
  done
}

cmd=${1:-}
arg=${2:-}
[[ -z $arg || $arg =~ ^0x[0-9a-fA-F]+$ ]] || exit 1

mkdir -p "$run_dir" 2>/dev/null
exec 9>"$run_dir/minimize.lock" 2>/dev/null && flock -w 5 9 2>/dev/null

load_clients

case $cmd in
  minimize|toggle)
    [[ $(current_mode) == standard ]] || exit 0
    [[ -n $arg ]] || arg=$(active_address)
    [[ $arg =~ ^0x[0-9a-fA-F]+$ ]] || exit 0
    if [[ $cmd == minimize ]]; then minimize "$arg"; else toggle "$arg"; fi ;;
  restore)
    [[ $arg =~ ^0x[0-9a-fA-F]+$ ]] || exit 1
    restore "$arg" ;;
  show-desktop)
    [[ $(current_mode) == standard ]] || exit 0
    show_desktop ;;
  adopt)
    [[ $(current_mode) == standard ]] || exit 0
    adopt ;;
  *)
    echo "usage: minimize.sh minimize|toggle [ADDRESS] | restore ADDRESS | show-desktop | adopt" >&2
    exit 1 ;;
esac

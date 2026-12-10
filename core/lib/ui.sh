# shellcheck shell=bash
# shellcheck disable=SC2034  # MENU_CHOICE is read by the caller
# ──────────────────────────────────────────────────────────────────────────────────────────────
# demiArch menu. Plain bash and ANSI codes, no dependencies.
#
#   ui_menu "Title" "hint line" items...      items are "Name|One line description"
#
# Sets MENU_CHOICE to the zero based index picked, or returns 1 if the user quit.
# Arrow keys or j/k move, Enter selects, q or Esc quits, a number jumps straight to an item.
# Without a terminal (a pipe, a script) it falls back to a numbered list.
# ──────────────────────────────────────────────────────────────────────────────────────────────

ui_menu() {
  local title=$1 hint=$2; shift 2
  local -a names=() descs=()
  local item i
  for item in "$@"; do names+=("${item%%|*}"); descs+=("${item#*|}"); done
  local n=${#names[@]} sel=0 key rest width=0

  for i in "${!names[@]}"; do (( ${#names[i]} > width )) && width=${#names[i]}; done

  if [[ ! -t 0 || ! -t 1 ]]; then
    printf '%s\n\n' "$title"
    for i in "${!names[@]}"; do printf '  %d) %-*s  %s\n' $((i+1)) "$width" "${names[i]}" "${descs[i]}"; done
    local reply; read -r -p "Choose a number: " reply || return 1
    [[ $reply =~ ^[0-9]+$ ]] && (( reply >= 1 && reply <= n )) || return 1
    MENU_CHOICE=$((reply-1)); return 0
  fi

  local lines=$(( n + 5 ))
  _ui_draw() {
    local j
    printf '\033[?25l'                         # hide the cursor while drawing
    printf '  %s%s%s\n' "$C_BOLD" "$title" "$C_RESET"
    printf '  %s%s%s\n\n' "$C_DIM" "$hint" "$C_RESET"
    for j in "${!names[@]}"; do
      if (( j == sel )); then
        printf '\033[2K  %s❯ %-*s  %s%s\n' "$C_BLUE$C_BOLD" "$width" "${names[j]}" "${descs[j]}" "$C_RESET"
      else
        printf '\033[2K    %-*s  %s%s%s\n' "$width" "${names[j]}" "$C_DIM" "${descs[j]}" "$C_RESET"
      fi
    done
    printf '\n\033[2K  %s↑/↓ move   Enter select   q quit%s\n' "$C_DIM" "$C_RESET"
  }
  _ui_restore() { printf '\033[?25h'; }
  trap _ui_restore RETURN

  _ui_draw
  while true; do
    IFS= read -rsn1 key || { _ui_restore; return 1; }
    case $key in
      $'\033')
        rest=''; read -rsn2 -t 0.05 rest || true
        case $rest in
          '[A') (( sel = (sel + n - 1) % n )) ;;
          '[B') (( sel = (sel + 1) % n )) ;;
          '')   printf '\033[%dA' "$lines"; printf '\033[J'; return 1 ;;   # a lone Esc quits
        esac ;;
      k) (( sel = (sel + n - 1) % n )) ;;
      j) (( sel = (sel + 1) % n )) ;;
      q) printf '\033[%dA' "$lines"; printf '\033[J'; return 1 ;;
      [1-9]) (( key <= n )) && sel=$((key-1)) ;;
      '') printf '\033[%dA' "$lines"; printf '\033[J'; MENU_CHOICE=$sel; return 0 ;;
    esac
    printf '\033[%dA' "$lines"
    _ui_draw
  done
}

ui_pause() { [[ -t 0 ]] && read -r -s -p $'\n  Press Enter to go back to the menu. ' _ && echo; return 0; }

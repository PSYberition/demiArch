# shellcheck shell=bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# demiArch shared helpers. Every tool sources this file first:
#   source "$DEMIARCH_ROOT/lib/common.sh"
# ──────────────────────────────────────────────────────────────────────────────────────────────

# Where the toolbox lives. The demiarch command sets this before it runs a tool.
: "${DEMIARCH_ROOT:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)}"
export DEMIARCH_ROOT

demiarch_version() { tr -d '\n' < "$DEMIARCH_ROOT/VERSION" 2>/dev/null || echo unknown; }

# Colors only when talking to a real terminal, and never when NO_COLOR is set.
if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
  C_BOLD=$'\033[1m'  C_DIM=$'\033[2m'   C_RESET=$'\033[0m'
  C_BLUE=$'\033[34m' C_YELLOW=$'\033[33m' C_RED=$'\033[31m' C_GREEN=$'\033[32m'
else
  # shellcheck disable=SC2034
  C_BOLD='' C_DIM='' C_RESET='' C_BLUE='' C_YELLOW='' C_RED='' C_GREEN=''
fi

log()  { printf '\n%s==>%s %s%s%s\n' "$C_BLUE$C_BOLD" "$C_RESET" "$C_BOLD" "$*" "$C_RESET"; }
ok()   { printf '%s✓%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '%swarning:%s %s\n' "$C_YELLOW$C_BOLD" "$C_RESET" "$*" >&2; }
die()  { printf '\n%serror:%s %s\n' "$C_RED$C_BOLD" "$C_RESET" "$*" >&2; exit 1; }

need_root() { [[ $EUID -eq 0 ]] || die "this needs root. Run it with: sudo demiarch ${DEMIARCH_TOOL:-<tool>}"; }

# Say plainly that a tool is planned but not written yet.
not_built_yet() {
  printf '%s%s%s is planned but not built yet.\n' "$C_BOLD" "$1" "$C_RESET"
  [[ -n ${2:-} ]] && printf '%s\n' "$2"
  return 2
}

# ask_yes_no "Question?": always ask yes or no on the terminal, default no. Without a terminal
# (an unattended run) the answer is no.
ask_yes_no() {
  local reply
  read -r -p "$1 [y/N] " reply </dev/tty || return 1
  [[ $reply == [yY] || $reply == [yY][eE][sS] ]]
}

# confirm "Question?": like ask_yes_no, but DEMIARCH_ASSUME_YES=1 answers yes. Never use this for
# AUR builds; those need their own explicit yes, see aur_warning in packages.sh.
confirm() {
  [[ -n ${DEMIARCH_ASSUME_YES:-} ]] && return 0
  ask_yes_no "$1"
}

# on_iso: true on the Arch live ISO, false on an installed system.
# arch-chroot into the new system still sees the ISO's /run, because arch-chroot bind-mounts
# it. That chroot is the new system, not the live ISO: its / is not the running init's root.
# demiarch install has to work there, and setup still has to refuse there.
on_iso() {
  [[ -d /run/archiso ]] || return 1
  [[ -r /proc/1/root/. ]] || return 0
  local live here
  live=$(stat -c '%d:%i' /proc/1/root/. 2>/dev/null) || return 0
  here=$(stat -c '%d:%i' / 2>/dev/null) || return 0
  [[ $here == "$live" ]]
}

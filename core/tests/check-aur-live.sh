#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# Live check of the AUR resolver. Needs the internet. It walks every dependency of every AUR
# package a demiArch module asks for, through the real AUR RPC v5, and checks that each one is
# either in an official Arch repository (core, extra or multilib, read from the mirror's
# databases) or resolves to a real AUR PackageBase that has a PKGBUILD.
#
#   core/tests/check-aur-live.sh
#
# Not part of the offline suite: the AUR changes, and a failure here means a package moved.
# ──────────────────────────────────────────────────────────────────────────────────────────────
set -euo pipefail
tests_directory=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEMIARCH_ROOT=$tests_directory/..
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# shellcheck source=core/lib/common.sh
source "$DEMIARCH_ROOT/lib/common.sh"
# shellcheck source=core/lib/packages.sh
source "$DEMIARCH_ROOT/lib/packages.sh"

mirror=${DEMIARCH_CHECK_MIRROR:-https://geo.mirror.pkgbuild.com}
echo "Reading the official repository databases from $mirror"
for repo in core extra multilib; do
  curl -fsSL --retry 3 -o "$work/$repo.db" "$mirror/$repo/os/x86_64/$repo.db"
  tar -xzOf "$work/$repo.db" --wildcards '*/desc' 2>/dev/null
done | awk '
  /^%NAME%$/     { s = "n"; next }
  /^%PROVIDES%$/ { s = "p"; next }
  /^%/           { s = ""; next }
  NF && s        { sub(/[<>=].*/, ""); print }' | sort -u > "$work/official"
echo "  $(wc -l < "$work/official") official names and provides"

is_official() { grep -qxF -- "$1" "$work/official"; }

declare -A seen_base=()
queue=()
while read -r module; do
  for pkg in $(module_get "$module" aur); do queue+=("$pkg:(module $module)"); done
done < <(modules)

failed=0 checked=0
chain=()
while (( ${#queue[@]} )); do
  item=${queue[0]}; queue=("${queue[@]:1}")
  dep=${item%%:*}; why=${item#*:}
  dep=$(aur_dep_name "$dep")
  [[ -n $dep ]] || continue
  if is_official "$dep"; then continue; fi
  if ! base=$(aur_resolve "$dep"); then
    echo "FAIL $dep $why: no AUR package or provider"; failed=$(( failed + 1 )); continue
  fi
  [[ -z ${seen_base[$base]:-} ]] || continue
  seen_base[$base]=1; checked=$(( checked + 1 ))
  pkgbuild=https://aur.archlinux.org/cgit/aur.git/plain
  if ! curl -fsSL -o "$work/PKGBUILD" "$pkgbuild/PKGBUILD?h=$base" \
    || ! curl -fsSL -o "$work/SRCINFO" "$pkgbuild/.SRCINFO?h=$base"; then
    echo "FAIL $dep $why: $base has no PKGBUILD"; failed=$(( failed + 1 )); continue
  fi
  if [[ $base == "$dep" ]]; then echo "ok   AUR $base"; else echo "ok   AUR $base  (provides $dep)"; fi
  chain+=("$base")
  while read -r sub; do queue+=("$sub:(needed by $base)"); done < <(aur_srcinfo_deps < "$work/SRCINFO")
done

printf '\nAUR PackageBase chain: %s\n' "${chain[*]}"
printf '%d AUR package bases checked, %d failed\n' "$checked" "$failed"
(( failed == 0 ))

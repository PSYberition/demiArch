#!/usr/bin/env bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# Checks how demiArch turns AUR dependency names into packages to build, with no network. The
# AUR RPC is answered from fixtures/aur (real answers saved from the live AUR, plus a few made
# up to cover cases the live AUR does not have today). git, makepkg and pacman are stand-ins.
#
#   core/tests/run-aur-tests.sh
#
# The regression this guards: a dependency such as "libastal" is something a package *provides*
# (libastal-git does); no AUR repository is called libastal, so cloning it by that name gave an
# empty repository and the install stopped.
# ──────────────────────────────────────────────────────────────────────────────────────────────
set -euo pipefail
unset DEMIARCH_LOCAL_CONF DEMIARCH_DRY_RUN DEMIARCH_ASSUME_AUR

tests_directory=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
DEMIARCH_ROOT=$tests_directory/..
fixtures=$tests_directory/fixtures/aur
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# shellcheck source=core/lib/common.sh
source "$DEMIARCH_ROOT/lib/common.sh"
# shellcheck source=core/lib/packages.sh
source "$DEMIARCH_ROOT/lib/packages.sh"

passed=0 failed=0
check() {
  local name=$1; shift
  if "$@"; then echo "ok   $name"; passed=$(( passed + 1 ))
  else echo "FAIL $name"; failed=$(( failed + 1 )); fi
}

# The RPC, answered from files. Anything not listed is an empty answer.
aur_rpc_get() {
  case $1 in
    'info?arg[]=ags-hyprpanel-git')     cat "$fixtures/info-ags-hyprpanel-git.json" ;;
    'info?arg[]=libastal-git')          cat "$fixtures/info-libastal-git.json" ;;
    'search/libastal?by=provides')      cat "$fixtures/search-provides-libastal.json" ;;
    'info?arg[]=libsplit-extra')        cat "$fixtures/info-libsplit-extra.json" ;;
    'search/foo?by=provides')           cat "$fixtures/search-provides-foo.json" ;;
    'search/bar?by=provides')           cat "$fixtures/search-provides-bar.json" ;;
    'info?arg[]=app-git')   echo '{"results":[{"Name":"app-git","NumVotes":1,"PackageBase":"app-git"}]}' ;;
    'info?arg[]=foo-git')   echo '{"results":[{"Name":"foo-core-git","NumVotes":1,"PackageBase":"foo-git"}]}' ;;
    'search/libfoo?by=provides'|'search/libfoo-extra?by=provides')
                            echo '{"results":[{"Name":"foo-core-git","NumVotes":1,"PackageBase":"foo-git"}]}' ;;
    'info?arg[]=brave-origin-bin')
      if [[ -n ${TAKEN_OVER:-} ]]; then
        echo '{"results":[{"Maintainer":"someone-else","Name":"brave-origin-bin","PackageBase":"brave-origin-bin","Version":"1:1.100.62-1"}]}'
      else
        echo '{"results":[{"Maintainer":"brave","Name":"brave-origin-bin","PackageBase":"brave-origin-bin","Version":"1:1.100.62-1"}]}'
      fi ;;
    info*|search*)          cat "$fixtures/empty.json" ;;
    *) echo "unexpected RPC request: $1" >&2; return 1 ;;
  esac
}

# ── vetted AUR packages ──
vetted_list_is_read()        { [[ $(aur_vetted_maintainer brave-origin-bin) == brave ]] && ! aur_vetted_maintainer firefox; }
vetted_while_maintainer_matches() { aur_vetted brave-origin-bin 2>/dev/null; }
not_vetted_after_a_takeover() { ! TAKEN_OVER=1 aur_vetted brave-origin-bin 2>/dev/null; }
unlisted_is_never_vetted()   { ! aur_vetted brave-origin-bin some-other-package 2>/dev/null; }
vetted_upgrade_seen() {
  local out
  out=$(pacman() { echo "brave-origin-bin 1:1.100.59-1"; }
        vercmp() { [[ $1 == "$2" ]] && echo 0 || echo 1; }
        DEMIARCH_DRY_RUN=1 aur_vetted_upgrade brave-origin-bin)
  [[ $out == *"would rebuild from the AUR (newer version): brave-origin-bin"* ]]
}
every_vetted_entry_has_a_reason() {
  awk '!/^[[:space:]]*(#|$)/ { if (NF < 3) bad = 1 } END { exit bad }' "$DEMIARCH_ROOT/packages/aur-vetted.list"
}

# ── resolving names ──
base_of_an_exact_name()       { [[ $(aur_resolve ags-hyprpanel-git) == ags-hyprpanel-git ]]; }
# libastal is not a package; libastal-git provides it. This is the install that failed.
virtual_name_uses_provider()  { [[ $(aur_resolve libastal) == libastal-git ]]; }
virtual_name_has_no_package() { ! aur_info_base libastal >/dev/null; }
# A split package: the name asked for is a subpackage, the thing to clone is its base.
split_package_uses_base()     { [[ $(aur_resolve libsplit-extra) == libsplit ]]; }
prefers_the_git_provider()    { [[ $(aur_resolve foo) == foo-git ]]; }
else_the_most_voted()         { [[ $(aur_resolve bar) == bar-b ]]; }
unknown_name_fails()          { ! aur_resolve no-such-thing >/dev/null 2>&1; }
plus_and_at_are_encoded()     { [[ $(aur_urlencode 'c++@x') == 'c%2B%2B%40x' ]]; }

dependency_names_are_plain() {
  [[ $(aur_dep_name 'libfoo>=1.2') == libfoo && $(aur_dep_name 'libfoo: for x') == libfoo \
    && $(aur_dep_name 'libfoo.so=3-64') == libfoo.so && $(aur_dep_name 'a<2') == a ]]
}

srcinfo_dependencies() {
  local deps
  deps=$(aur_srcinfo_deps < "$fixtures/srcinfo-aylurs-gtk-shell-git" | paste -sd' ' -)
  [[ $deps == 'git gjs go gobject-introspection gtk4-layer-shell libastal libastal-4 meson npm' ]] \
    && [[ $deps != *optdepends* && $deps != *blueprint* ]]
}

# A split PKGBUILD's own subpackages and provides are not outside dependencies.
srcinfo_skips_its_own_packages() {
  local deps
  deps=$(aur_srcinfo_deps <<'INFO' | paste -sd' ' -
pkgbase = split
	makedepends = meson
pkgname = split-core
	depends = glib2
	provides = libsplit
pkgname = split-extra
	depends = split-core
	depends = libsplit>=1
	depends = gtk4
INFO
  )
  [[ $deps == 'glib2 gtk4 meson' ]]
}

# ── installing: one clone per resolved PackageBase, and a split base builds once ──
if [[ $EUID -eq 0 ]]; then
  echo "skip aur_install tests: they must not run as root"
else
  export CLONES=$work/clones BUILDS=$work/builds INSTALLED_FILE=$work/installed
  : > "$CLONES"; : > "$BUILDS"; echo glib2 > "$INSTALLED_FILE"
  aur_cache_dir() { printf '%s' "$work/cache"; }
  curl() { return 1; }
  repo_has() { [[ $1 == glib2 || $1 == meson ]]; }
  missing() { local a; for a in "$@"; do grep -qxF -- "$a" "$INSTALLED_FILE" || echo "$a"; done; }
  git() {
    [[ $1 == clone ]] || return 0
    printf '%s\n' "$3" >> "$CLONES"
    mkdir -p "$4/.git"; : > "$4/PKGBUILD"
    case ${3##*/} in
      app-git.git)
        printf 'pkgbase = app-git\npkgname = app-git\n\tdepends = libfoo\n\tdepends = libfoo-extra\n\tdepends = glib2\n' > "$4/.srcinfo" ;;
      foo-git.git)
        printf 'pkgbase = foo-git\npkgname = foo-core-git\n\tprovides = libfoo\n\tdepends = glib2\npkgname = foo-extra-git\n\tdepends = foo-core-git\n\tprovides = libfoo-extra\n' > "$4/.srcinfo" ;;
      *) : > "$4/.srcinfo" ;;
    esac
  }
  makepkg() {
    case $1 in
      --printsrcinfo) cat .srcinfo ;;
      *) basename "$PWD" >> "$BUILDS"
         if [[ $(basename "$PWD") == foo-git ]]; then printf '%s\n' libfoo libfoo-extra >> "$INSTALLED_FILE"; fi ;;
    esac
  }
  # The build steps run in a child bash (as_config_user), which only sees exported functions.
  export -f git makepkg

  install_resolves_and_clones_the_base() {
    aur_install app-git >/dev/null
    # Never a clone named after a virtual dependency.
    [[ $(sort "$CLONES" | paste -sd' ' -) == 'https://aur.archlinux.org/app-git.git https://aur.archlinux.org/foo-git.git' ]]
  }
  split_base_builds_once_in_order() {
    [[ $(paste -sd' ' "$BUILDS") == 'foo-git app-git' ]]
  }
  built_bases_are_remembered() { [[ $_AUR_BUILT == ' foo-git app-git ' ]]; }
  rebuild_is_skipped() {
    aur_install libfoo >/dev/null
    [[ $(wc -l < "$BUILDS") -eq 2 ]]
  }
  check "install: each resolved PackageBase is cloned, never a virtual dependency" install_resolves_and_clones_the_base
  check "install: the split base builds once, before the package that needs it" split_base_builds_once_in_order
  check "install: built bases are remembered" built_bases_are_remembered
  check "install: asking for something already built builds nothing" rebuild_is_skipped
fi

check "the vetted AUR list names brave-origin-bin and its maintainer" vetted_list_is_read
check "a vetted package builds without asking while the AUR names the same maintainer" vetted_while_maintainer_matches
check "a vetted package whose maintainer changed is asked about again" not_vetted_after_a_takeover
check "a list with an unvetted package is asked about" unlisted_is_never_vetted
check "update notices a newer version of a vetted package" vetted_upgrade_seen
check "every vetted package says why it was trusted" every_vetted_entry_has_a_reason
check "an exact AUR name resolves to its own PackageBase" base_of_an_exact_name
check "libastal is not a package, so the provider libastal-git is used" virtual_name_uses_provider
check "info finds nothing for a name that is only provided" virtual_name_has_no_package
check "a subpackage resolves to its split PackageBase" split_package_uses_base
check "among several providers, NAME-git is preferred" prefers_the_git_provider
check "without a -git provider, the most voted wins" else_the_most_voted
check "a name nothing provides fails" unknown_name_fails
check "+ and @ in a name are URL-encoded" plus_and_at_are_encoded
check "dependency names lose version limits and notes" dependency_names_are_plain
check "a .SRCINFO yields its dependencies, not optdepends" srcinfo_dependencies
check "a split PKGBUILD's own packages are not outside dependencies" srcinfo_skips_its_own_packages

printf '\n%d passed, %d failed\n' "$passed" "$failed"
(( failed == 0 ))

# shellcheck shell=bash
# ──────────────────────────────────────────────────────────────────────────────────────────────
# The default apps' setup steps, sourced by desktop.sh. Each one is a module's setup= and runs
# on install and on every demiarch converge, so it only changes what differs. A person's own
# config is never overwritten: a file Demiarch writes the first time is left alone afterwards.
# ──────────────────────────────────────────────────────────────────────────────────────────────

# apps_write_once DEST MODE: DEST becomes standard input, only when there is no DEST yet. The
# file belongs to the account.
apps_write_once() {
  local dest=$1 mode=${2:-644} user
  if [[ -e $dest || -L $dest ]]; then cat >/dev/null; return 0; fi
  if [[ -n ${DEMIARCH_DRY_RUN:-} ]]; then cat >/dev/null; echo "would write the first $dest"; return 0; fi
  ensure_user_dir "$(dirname "$dest")"
  cat > "$dest"
  chmod "$mode" "$dest"
  if [[ $EUID -eq 0 ]]; then user=$(config_user); chown "$user:$(id -gn "$user")" "$dest"; fi
  echo "wrote $dest"
}

# ────────────────────────────────────────────────────────────────────────────────── terminal ──
# desktop_terminal_setup: Ghostty's ~/.config/ghostty/config, which reads Demiarch's settings
# (a link, see ghostty.conf) and the wallpaper colors. An install that came with kitty gets
# Ghostty here on the next converge: the key bindings, the bar and the screensaver follow the
# links, and kitty stays installed with its own config.
desktop_terminal_setup() {
  local home dst
  home=$(config_home)
  dst=$home/.config/ghostty/config
  apps_write_once "$dst" 644 <<'CFG'
# Ghostty settings. Demiarch's defaults (demiarch, a link into the toolbox) and the wallpaper
# colors (matugen, written from the wallpaper) are read first; your own lines below win.
config-file = ?demiarch
config-file = ?matugen
CFG
  if [[ -f $dst ]] && ! grep -q '^[[:space:]]*config-file[[:space:]]*=[[:space:]]*?\?matugen' "$dst"; then
    echo "your Ghostty config has no 'config-file = ?matugen' line, so Ghostty keeps its own colors"
  fi
  return 0
}

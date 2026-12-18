#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034  # the checks are eval strings, expanded when they run
# Display settings (demiArch #27): runs shared/hypr/display.sh against a mock hyprctl and a mock
# rofi. No Hyprland, no rofi window.
#
#   core/tests/test-display.sh
set -uo pipefail

tests_directory=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$tests_directory/..
display=$repo/desktops/shared/hypr/display.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

passed=0 failed=0
ok() { echo "ok   $1"; passed=$(( passed + 1 )); }
bad() { echo "FAIL $1"; failed=$(( failed + 1 )); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

mkdir -p "$work/bin" "$work/home/.config/hypr" "$work/run" "$work/mock"
cat > "$work/bin/hyprctl" <<'MOCK'
#!/usr/bin/env bash
# Mock hyprctl: monitors in $MOCK/monitors.json; eval and reload calls logged to $MOCK/log.
# $MOCK/refuse, when present, makes eval refuse.
set -u
if [[ ${1:-} == monitors && ${2:-} == -j ]]; then cat "$MOCK/monitors.json"; exit 0; fi
if [[ ${1:-} == eval ]]; then
  echo "eval $2" >> "$MOCK/log"
  if [[ -e $MOCK/refuse ]]; then echo "error: invalid mode"; exit 0; fi
  # Apply the mode and scale to the mock monitor, so later reads see the change.
  python3 - "$MOCK/monitors.json" "$2" <<'PY'
import json, re, sys
path, code = sys.argv[1], sys.argv[2]
mons = json.load(open(path))
m = re.search(r'output = "([^"]+)", mode = "([^"]+)"', code)
s = re.search(r'scale = ("auto"|[0-9.]+)', code)
for mon in mons:
    if m and mon["name"] == m.group(1):
        mode = m.group(2)
        wh, _, rate = mode.partition("@")
        if "x" in wh:
            mon["width"], mon["height"] = map(int, wh.split("x"))
        if rate:
            mon["refreshRate"] = float(rate)
        if s and s.group(1) != '"auto"':
            mon["scale"] = float(s.group(1))
json.dump(mons, open(path, "w"))
PY
  echo ok; exit 0
fi
if [[ ${1:-} == reload ]]; then
  echo reload >> "$MOCK/log"
  cp "$MOCK/monitors.initial.json" "$MOCK/monitors.json"
  exit 0
fi
exit 0
MOCK
cat > "$work/bin/rofi" <<'MOCK'
#!/usr/bin/env bash
# Mock rofi: logs its arguments, answers with the next line of $MOCK/answers (or fails, as
# Escape does, when there is none). The line "SLEEP" waits, to test the timeout.
set -u
cat > /dev/null
printf '%s\n' "$*" >> "$MOCK/rofi-args"
answer=""
if [[ -s $MOCK/answers ]]; then
  answer=$(head -n 1 "$MOCK/answers")
  tail -n +2 "$MOCK/answers" > "$MOCK/answers.next" && mv "$MOCK/answers.next" "$MOCK/answers"
fi
[[ $answer == SLEEP ]] && sleep 30
[[ -n $answer ]] || exit 1
printf '%s\n' "$answer"
MOCK
chmod +x "$work/bin/hyprctl" "$work/bin/rofi"

cat > "$work/mock/monitors.initial.json" <<'JSON'
[
  {"name": "DP-1", "width": 3840, "height": 2160, "refreshRate": 60.0, "x": 0, "y": 0,
   "scale": 1.0, "transform": 0,
   "availableModes": ["3840x2160@120.00Hz", "3840x2160@60.00Hz", "2560x1440@120.00Hz",
                      "2560x1440@59.95Hz", "1920x1080@60.00Hz", "1920x1080@59.94Hz",
                      "1920x1080i@60.00Hz"]},
  {"name": "eDP-1", "width": 1920, "height": 1080, "refreshRate": 60.0, "x": 3840, "y": 0,
   "scale": 1.25, "transform": 0, "availableModes": ["1920x1080@60.00Hz"]}
]
JSON

export MOCK=$work/mock HOME=$work/home XDG_CONFIG_HOME=$work/home/.config XDG_RUNTIME_DIR=$work/run
export PATH=$work/bin:$PATH HYPRLAND_INSTANCE_SIGNATURE=mock DEMIARCH_DISPLAY_CONFIRM_SECONDS=2
saved=$HOME/.config/hypr/display.lua

reset_state() {
  cp "$MOCK/monitors.initial.json" "$MOCK/monitors.json"
  rm -f "$saved" "$MOCK/refuse"; : > "$MOCK/log"; : > "$MOCK/answers"; : > "$MOCK/rofi-args"
}
answers() { printf '%s\n' "$@" > "$MOCK/answers"; }

reset_state
check "list shows both monitors with mode and scale" \
  '[[ $(bash "$display" list) == $'"'"'DP-1 3840x2160@60.00 1\neDP-1 1920x1080@60.00 1.25'"'"' ]]'
check "resolutions are unique, largest first, interlaced left out" \
  '[[ $(bash "$display" resolutions DP-1) == $'"'"'3840x2160\n2560x1440\n1920x1080'"'"' ]]'
check "refresh rates are those of the chosen resolution, fastest first" \
  '[[ $(bash "$display" rates DP-1 2560x1440) == $'"'"'120.00\n59.95'"'"' ]]'
check "refresh rates of 1920x1080" \
  '[[ $(bash "$display" rates DP-1 1920x1080) == $'"'"'60.00\n59.94'"'"' ]]'

reset_state; answers Keep
bash "$display" apply DP-1 3840x2160@120.00 1.5 >/dev/null 2>&1
check "apply sends hl.monitor through hyprctl eval, keeping position and rotation" \
  'grep -qxF "eval hl.monitor({ output = \"DP-1\", mode = \"3840x2160@120.00\", position = \"0x0\", scale = 1.5, transform = 0 })" "$MOCK/log"'
check "kept change is saved to ~/.config/hypr/display.lua" \
  'grep -q "^-- display: DP-1$" "$saved" && grep -q "mode = \"3840x2160@120.00\"" "$saved" && grep -q "scale = 1.5" "$saved"'
check "display.lua is valid Lua" 'luac -p "$saved"'
check "the confirm question counts down" 'grep -q "Reverts in 2s" "$MOCK/rofi-args"'

answers Keep
bash "$display" apply eDP-1 1920x1080@60.00 auto >/dev/null 2>&1
check "a second monitor gets its own block, scale auto quoted" \
  'grep -q "^-- display: eDP-1$" "$saved" && grep -q "output = \"eDP-1\".*position = \"3840x0\", scale = \"auto\"" "$saved" && [[ $(grep -c "^-- display: " "$saved") == 2 ]]'
answers Keep
bash "$display" apply DP-1 2560x1440@59.95 1.25 >/dev/null 2>&1
check "changing a monitor replaces its block instead of adding one" \
  '[[ $(grep -c "^-- display: DP-1$" "$saved") == 1 ]] && grep -q "DP-1\", mode = \"2560x1440@59.95\"" "$saved" && grep -q "^-- display: eDP-1$" "$saved"'
check "display.lua still valid Lua after edits" 'luac -p "$saved"'

reset_state; answers Revert
bash "$display" apply DP-1 1920x1080@60.00 2 >/dev/null 2>&1
check "Revert puts the previous mode and scale back live" \
  '[[ $(tail -n 1 "$MOCK/log") == "eval hl.monitor({ output = \"DP-1\", mode = \"3840x2160@60.00\", position = \"0x0\", scale = 1, transform = 0 })" ]]'
check "Revert saves nothing" '[[ ! -e $saved ]]'

reset_state; answers SLEEP
bash "$display" apply DP-1 1920x1080@60.00 2 >/dev/null 2>&1
check "no answer before the timeout reverts and saves nothing" \
  '[[ $(tail -n 1 "$MOCK/log") == *"mode = \"3840x2160@60.00\""* && ! -e $saved ]]'

reset_state; touch "$MOCK/refuse"; answers Keep
bash "$display" apply DP-1 1920x1080@60.00 2 >/dev/null 2>&1; rc=$?
check "a refused mode fails, asks nothing and saves nothing" \
  '[[ $rc != 0 && ! -s $MOCK/rofi-args && ! -e $saved ]]'

reset_state
bash "$display" apply DP-1 1920x1080@60.00 9 >/dev/null 2>&1
bash "$display" apply DP-1 1920x1080@60.00 abc >/dev/null 2>&1
bash "$display" apply DP-1 'bad;mode' 1 >/dev/null 2>&1
bash "$display" apply 'DP 1' 1920x1080 1 >/dev/null 2>&1
bash "$display" apply HDMI-A-9 1920x1080 1 >/dev/null 2>&1
check "bad scales, modes, names and unknown monitors never reach Hyprland" '[[ ! -s $MOCK/log && ! -e $saved ]]'

reset_state; answers Keep Keep Keep
bash "$display" apply DP-1 3840x2160@120.00 1.5 >/dev/null 2>&1
bash "$display" apply eDP-1 1920x1080@60.00 1.25 >/dev/null 2>&1
bash "$display" reset DP-1 >/dev/null 2>&1
check "reset of one monitor drops only its block and reloads" \
  '! grep -q "^-- display: DP-1$" "$saved" && [[ $(grep -c "^-- display: eDP-1$" "$saved") == 1 ]] && grep -qx reload "$MOCK/log"'
answers Keep
bash "$display" apply DP-1 3840x2160@120.00 1.5 >/dev/null 2>&1
before=$(cat "$saved")
answers Revert
bash "$display" reset >/dev/null 2>&1
check "reverted reset restores the saved file" '[[ $(cat "$saved") == "$before" ]]'
answers Keep
bash "$display" reset >/dev/null 2>&1
check "kept reset of every monitor removes display.lua" '[[ ! -e $saved ]]'

# The interactive menu: pick the monitor, change the refresh rate, keep it.
reset_state
answers "DP-1  3840x2160 @ 60.00  scale 1" "Refresh rate    60.00 Hz" "120.00 Hz" Keep Back
bash "$display" >/dev/null 2>&1
check "menu: monitor, refresh rate, keep saves 3840x2160@120.00" \
  'grep -q "mode = \"3840x2160@120.00\", position = \"0x0\", scale = 1," "$saved"'

# Menu: resolution change keeps the refresh rate when the new resolution has it.
reset_state
jq '.[0:1]' "$MOCK/monitors.initial.json" > "$MOCK/monitors.json"
answers "Resolution      3840 × 2160" "1920 × 1080" Keep Back
bash "$display" >/dev/null 2>&1
check "menu with one monitor skips the picker; 1920x1080 keeps 60.00 Hz" \
  'grep -q "mode = \"1920x1080@60.00\"" "$saved" && ! grep -q -- "-p Monitor" "$MOCK/rofi-args"'

printf '\n%d passed, %d failed\n' "$passed" "$failed"
(( failed == 0 ))

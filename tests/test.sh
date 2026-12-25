#!/bin/bash
# Runs the script against a stand-in for hyprctl that keeps its windows in a
# file, never the real desktop.
set -u
script=$(realpath "$(dirname "$0")/../split-half.sh")
box=$(mktemp -d); trap 'rm -rf -- "$box"' EXIT
mkdir -p "$box/bin" "$box/run" "$box/config/omarchy"
fail=0
ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

# Floating windows go where they are told. Tiled ones share the first two
# tiles of a 3440x1440 monitor, and only their shared edge moves.
cat > "$box/bin/hyprctl" <<'P'
#!/bin/bash
cd "$(dirname "$0")/.." || exit 1
change() { jq "$@" clients.json > next.json && mv next.json clients.json; }
case "$1 ${2:-}" in
  "monitors -j") cat monitors.json 2>/dev/null || exit 1 ;;
  "clients -j") cat clients.json ;;
  "workspaces -j") echo "[{\"id\":1,\"tiledLayout\":\"$(cat layout)\"}]" ;;
  "layers -j") cat layers.json ;;
  "getoption general:gaps_in") echo '{"css":"1 1 1 1"}' ;;
  "getoption general:gaps_out") echo '{"css":"2 2 2 2"}' ;;
  "getoption general:border_size") echo '{"int":2}' ;;
  "getoption plugin.hyprbars.enabled") [[ -e titlebars ]] && echo '{"bool":true}' || echo "no such option" ;;
  "getoption plugin.hyprbars.bar_height") echo '{"int":30}' ;;
  dispatch*)
    echo "$2" >> dispatches
    a=$(grep -o 'address:0x[0-9a-f]*' <<<"$2" | tail -1); a=${a#address:}
    x=$(grep -o 'x = [-0-9]*' <<<"$2"); x=${x#x = }; y=$(grep -o 'y = [-0-9]*' <<<"$2"); y=${y#y = }
    case "$2" in
      *togglesplit*) change '(map(select(.floating | not)) | sort_by(.at)) as [$p, $q]
        | if $p.at[1] == $q.at[1] then map(if .address == $p.address then .at = [4, 36] | .size = [3432, 698] elif .address == $q.address then .at = [4, 740] | .size = [3432, 696] else . end)
          else map(if .address == $p.address then .at = [4, 36] | .size = [2000, 1400] elif .address == $q.address then .at = [2010, 36] | .size = [1426, 1400] else . end) end' ;;
      *window.float*\"on\"*) change --arg a "$a" 'map(if .address == $a then .floating = true else . end)' ;;
      *window.float*\"off\"*) change --arg a "$a" 'map(if .address == $a then .floating = false else . end)' ;;
      *window.swap*) b=$(grep -o 'target = "address:0x[0-9a-f]*' <<<"$2"); b=${b##*:}
        change --arg a "$a" --arg b "$b" '(.[] | select(.address == $a) | {at, size}) as $p | (.[] | select(.address == $b) | {at, size}) as $q
          | map(if .address == $a then . + $q elif .address == $b then . + $p else . end)' ;;
      *window.fullscreen*unset*) change --arg a "$a" 'map(if .address == $a then .fullscreen = 0 else . end)' ;;
      *window.fullscreen*maximized*set*) change --arg a "$a" 'map(if .address == $a then .fullscreen = 1 else . end)' ;;
      *window.move*monitor*) [[ -e stuck ]] || change --arg a "$a" --argjson t "$(m=$(grep -o 'monitor = "[^"]*' <<<"$2"); jq -c --arg m "${m#*\"}" '.[] | select(.name == $m)' monitors.json)" 'map(if .address == $a then .monitor = $t.id | .workspace.id = $t.activeWorkspace.id else . end)' ;;
      *window.move*) change --arg a "$a" --argjson x "$x" --argjson y "$y" 'map(if .address == $a then .at = [$x, $y] else . end)' ;;
      *window.resize*"relative = false"*) change --arg a "$a" --argjson x "$x" --argjson y "$y" --argjson least "$(cat least)" 'map(if .address == $a then .size = ([$x, $least] | [max, $y]) else . end)' ;;
      *window.resize*"relative = true"*) change --arg a "$a" --argjson x "$x" --argjson y "$y" '(map(select(.floating | not)) | sort_by(.at)) as [$p, $q]
        | map(if .address == $p.address then .size[0] += $x | .size[1] += $y elif .address == $q.address then .at[0] += $x | .size[0] -= $x | .at[1] += $y | .size[1] -= $y else . end)' ;;
    esac
    echo ok ;;
esac
P
chmod +x "$box/bin/hyprctl"
run() { PATH="$box/bin:$PATH" XDG_RUNTIME_DIR="$box/run" XDG_CONFIG_HOME="$box/config" bash "$script" "$@"; }

monitor() { # <jq change>
  jq -n '[{id: 1, name: "HDMI-A-1", focused: false, width: 1920, height: 1080, physicalWidth: 520, physicalHeight: 290, refreshRate: 60, x: 3440, y: 0, scale: 1, transform: 0, reserved: [0,0,0,0], activeWorkspace: {id: 2}, make: "", model: ""},
    ({id: 0, name: "DP-1", focused: true, width: 3440, height: 1440, physicalWidth: 790, physicalHeight: 350, refreshRate: 200, x: 0, y: 0, scale: 1, transform: 0, reserved: [0,32,0,0], activeWorkspace: {id: 1}, make: "MSI", model: "MAG"} | '"${1:-.}"')]' > "$box/monitors.json"
}
window() { # <address> <floating> <x> <y> <w> <h> <focus> [jq change]
  jq -nc --arg a "$1" --argjson f "$2" --argjson x "$3" --argjson y "$4" --argjson w "$5" --argjson h "$6" --argjson o "$7" \
    '{address: $a, pid: 7, class: "app", title: "<b>t</b>", mapped: true, hidden: false, pinned: false, floating: $f, fullscreen: 0, at: [$x, $y], size: [$w, $h], focusHistoryID: $o, tags: [], monitor: 0, workspace: {id: 1}} | '"${8:-.}"
}
windows() { jq -s . > "$box/clients.json"; }
reset() {
  rm -rf "$box/run/omarchy-split-half" "$box/titlebars" "$box/config/omarchy/shell.json"; : > "$box/dispatches"
  echo 0 > "$box/least"; echo dwindle > "$box/layout"; echo '{}' > "$box/layers.json"; monitor
  { window 0xa true 13 68 2299 1291 1; window 0xb true 2326 71 1098 1288 0; } | windows
}
geometry() { jq -cS 'map({address, at, size, floating, fullscreen})' "$box/clients.json"; }
of() { jq -c ".[] | select(.address == \"$1\") | $2" "$box/clients.json"; }

reset
out=$(run status)
ok "status follows the focused monitor" '[[ $(jq -r .monitor.name <<<"$out") == DP-1 ]]'
ok "the diagonal is in inches" '[[ $(jq ".monitor.diagonal * 10 | round" <<<"$out") == 340 ]]'
ok "windows are listed by last use" '[[ $(jq -c "[.windows[].address]" <<<"$out") == "[\"0xb\",\"0xa\"]" ]]'
ok "nothing to undo at first" '[[ $(jq .undo <<<"$out") == false ]]'
monitor '.physicalWidth = 0 | .physicalHeight = 0'
ok "a monitor without a size" '[[ $(run status | jq .monitor.diagonal) == 0 ]]'
monitor '.physicalWidth = 160 | .physicalHeight = 90'
ok "a shape sent instead of a size is not believed" '[[ $(run status | jq .monitor.diagonal) == 0 ]]'
monitor '.transform = 1 | .scale = 1.25'
out=$(run status)
ok "a turned monitor is portrait" '[[ $(jq -c "[.monitor | .portrait, .width, .logicalWidth]" <<<"$out") == "[true,1440,1152]" ]]'
rm "$box/monitors.json"
ok "no Hyprland gives an error" '[[ $(run status | jq -r .error) == hyprland ]]'

reset; before=$(geometry)
out=$(run split half 0 0xa 0xb)
ok "floating halves are equal" '[[ $(jq .fits <<<"$out") == true && $(of 0xa .size) == "$(of 0xb .size)" ]]'
ok "the halves fill the space" '[[ $(of 0xa .at) == "[4,36]" && $(of 0xb ".at[0] + .size[0]") == 3436 ]]'
ok "the left window stays left" '[[ $(of 0xa ".at[0]") -lt $(of 0xb ".at[0]") ]]'
ok "undo is offered" '[[ $(run status | jq .undo) == true ]]'
run split half 0 0xa 0xb >/dev/null
run undo >/dev/null
ok "undo after splitting twice goes back to the start" '[[ $(geometry) == "$before" ]]'
ok "undo works once" '[[ $(run undo | jq -r .error) == undo ]]'

reset; touch "$box/titlebars"; echo '{"DP-1":{"levels":{"2":[{"namespace":"omarchy-dock"}]}}}' > "$box/layers.json"
echo '{"dock":{"visibility":"always","position":"bottom"}}' > "$box/config/omarchy/shell.json"
run split half 60 0xa 0xb >/dev/null
ok "titlebars get room" '[[ $(of 0xa ".at[1]") == 66 ]]'
ok "an always-visible dock gets room" '[[ $(of 0xa ".at[1] + .size[1]") == 1376 ]]'
echo '{"dock":{"visibility":"hidden"}}' > "$box/config/omarchy/shell.json"
run split half 60 0xa 0xb >/dev/null
ok "a dock that hides does not" '[[ $(of 0xa ".at[1] + .size[1]") == 1436 ]]'

reset; monitor '.width = 3441'
run split half 0 0xa 0xb >/dev/null
ok "an odd width still gives equal halves" '[[ $(of 0xa .size) == "$(of 0xb .size)" ]]'

reset; monitor '.transform = 1'
run split half 0 0xa 0xb >/dev/null
ok "portrait splits into top and bottom" '[[ $(of 0xa .size) == "$(of 0xb .size)" && $(of 0xa ".at[0]") == "$(of 0xb ".at[0]")" && $(of 0xa ".size[0]") == 1432 ]]'

reset; { window 0xa false 4 36 2400 1400 1; window 0xb false 2410 36 1026 1400 0; } | windows; before=$(geometry)
out=$(run split half 0 0xa 0xb)
ok "two tiled windows stay tiled" '[[ $(jq -r .mode <<<"$out") == tiled && $(of 0xa .floating) == false && $(of 0xa .size) == "$(of 0xb .size)" ]]'
run undo >/dev/null
ok "undo puts the tiled edge back" '[[ $(geometry) == "$before" ]]'

reset; { window 0xa false 4 36 3432 900 1; window 0xb false 4 942 3432 494 0; } | windows; before=$(geometry)
out=$(run split half 0 0xa 0xb)
ok "stacked tiles go side by side" '[[ $(jq .fits <<<"$out") == true && $(of 0xa ".at[1]") == "$(of 0xb ".at[1]")" ]]'
run undo >/dev/null
ok "undo stacks them again" '[[ $(geometry) == "$before" ]]'

reset; { window 0xa false 4 36 1000 1400 1; window 0xb false 1010 36 1000 1400 0; window 0xc false 2016 36 1420 1400 2; } | windows; other=$(of 0xc .)
out=$(run split half 0 0xa 0xb)
ok "with a third tiled window the two float" '[[ $(jq -r .mode <<<"$out") == floating && $(of 0xa .size) == "$(of 0xb .size)" && $(of 0xc .) == "$other" ]]'
run undo >/dev/null
ok "undo tiles them again" '[[ $(of 0xa .floating) == false && $(of 0xb .floating) == false ]]'
reset; echo scrolling > "$box/layout"; { window 0xa false 4 36 1000 1400 1; window 0xb false 1010 36 1000 1400 0; } | windows
ok "other tiled layouts float the two" '[[ $(run split half 0 0xa 0xb | jq -r .mode) == floating ]]'

reset; { window 0xa true 13 68 2299 1291 0 ".fullscreen = 1"; window 0xb true 2326 71 1098 1288 1; } | windows; before=$(geometry)
run split half 0 0xa 0xb >/dev/null
ok "a maximized window comes down first" '[[ $(of 0xa .fullscreen) == 0 && $(of 0xa .size) == "$(of 0xb .size)" ]]'
run undo >/dev/null
ok "undo maximizes it again" '[[ $(geometry) == "$before" ]]'

four() { { window 0xa true 13 68 900 600 1; window 0xb true 2326 71 800 700 0; window 0xc true 100 700 500 500 2; window 0xd true 2000 800 640 480 3; } | windows; }
reset; before=$(geometry)
out=$(run split wide 0 0xa 0xb)
ok "70/30 fills the space" '[[ $(jq .fits <<<"$out") == true && $(of 0xa ".size[0]") == 2399 && $(of 0xb ".at[0] + .size[0]") == 3436 ]]'
a=$(of 0xa "[.at, .size]"); b=$(of 0xb "[.at, .size]")
run swap >/dev/null
ok "swap trades the two places" '[[ $(of 0xa "[.at, .size]") == "$b" && $(of 0xb "[.at, .size]") == "$a" ]]'
ok "swap can be done again" '[[ $(run status | jq .placed) == true && $(run swap | jq .ok) == true && $(of 0xa "[.at, .size]") == "$a" ]]'
run undo >/dev/null
ok "undo after swapping goes back to the start" '[[ $(geometry) == "$before" ]]'

reset; four; before=$(geometry)
run split half 0 0xa 0xb >/dev/null
out=$(run split thirds 0 0xa 0xc 0xb)
ok "thirds are equal and fill the space" '[[ $(jq -c "[.fits, (.sizes | unique | length)]" <<<"$out") == "[true,1]" && $(of 0xb ".at[0] + .size[0]") == 3436 ]]'
out=$(run split quarters 0 0xa 0xb 0xc 0xd)
ok "quarters are equal, two over two" '[[ $(jq -c "[.fits, (.sizes | unique | length)]" <<<"$out") == "[true,1]" && $(of 0xa .at) == "[4,36]" && $(of 0xd "[.at[0] + .size[0], .at[1] + .size[1]]") == "[3436,1436]" ]]'
run split half 0 0xc 0xd >/dev/null
run undo >/dev/null
ok "one undo goes back past several layouts" '[[ $(geometry) == "$before" ]]'
run split thirds 0 0xa 0xc 0xb >/dev/null; first=$(of 0xa .at); run swap >/dev/null
ok "swapping three moves each one on" '[[ $(of 0xb .at) == "$first" ]]'

reset; run split half 0 0xa 0xb >/dev/null
{ window 0xa true 50 50 700 700 1; window 0xb true 900 50 700 700 0; } | windows; before=$(geometry)
ok "swap is refused once the windows were moved" '[[ $(run swap | jq -r .error) == undo ]]'
run split half 0 0xa 0xb >/dev/null; run undo >/dev/null
ok "moved windows go back to where they were moved" '[[ $(geometry) == "$before" ]]'

reset; { window 0xa false 4 36 2400 1400 1; window 0xb false 2410 36 1026 1400 0; } | windows; before=$(geometry)
out=$(run split wide 0 0xa 0xb)
ok "tiled 70/30 stays tiled" '[[ $(jq -c "[.fits, .mode]" <<<"$out") == "[true,\"tiled\"]" && $(of 0xa ".size[0]") == 2398 ]]'
run swap >/dev/null
ok "tiled windows swap" '[[ $(of 0xb ".size[0]") == 2398 && $(of 0xb ".at[0]") == 4 ]]'
run undo >/dev/null
ok "undo after a tiled swap" '[[ $(geometry) == "$before" ]]'

reset; echo 2500 > "$box/least"
ok "an app that will not shrink is reported" '[[ $(run split half 0 0xa 0xb | jq -c "[.fits, .sizes[0][0]]") == "[false,2500]" ]]'

reset; { window 0xa true 1 1 9 9 0; window 0xb true 1 1 9 9 1 ".pinned = true"; window 0xc true 1 1 9 9 2 ".hidden = true"; window 0xd true 1 1 9 9 3 ".workspace.id = 2"; window 0xe true 1 1 9 9 4 ".tags = [\"floating-window*\"]"; } | windows
out=$(run status)
ok "pinned, hidden and other workspaces are left out" '[[ $(jq -c "[.windows[].address]" <<<"$out") == "[\"0xa\",\"0xe\"]" ]]'
ok "file pickers are marked" '[[ $(jq -c "[.windows[].helper]" <<<"$out") == "[false,true]" ]]'

reset; run split half 0 0xa 0xb >/dev/null; { window 0xb true 9 9 9 9 0; } | windows
run undo >/dev/null
ok "undo restores the one still open" '[[ $(of 0xb .size) == "[1098,1288]" ]]'
reset; run split half 0 0xa 0xb >/dev/null; { window 0xb true 9 9 9 9 0 ".pid = 8"; } | windows
ok "a reused address is not mistaken for the window" '[[ $(run status | jq .undo) == false ]]'

# The second monitor alone, with the first one's windows under a new number.
unplug() { # [jq change to the windows]
  jq '[.[] | select(.name == "HDMI-A-1") | .focused = true]' "$box/monitors.json" > "$box/m" && mv "$box/m" "$box/monitors.json"
  jq "map(.workspace.id = 2 | .at[0] += 3440 | ${1:-.})" "$box/clients.json" > "$box/c" && mv "$box/c" "$box/clients.json"
}
reset; run split half 0 0xa 0xb >/dev/null; unplug
ok "undo follows the windows to another monitor" '[[ $(run status | jq .undo) == true ]]'
run undo >/dev/null
ok "undo keeps every window on that monitor" 'jq -e "all(.at[0] >= 3440 and .at[1] >= 0 and .at[0] + .size[0] <= 5360 and .at[1] + .size[1] <= 1080)" "$box/clients.json" >/dev/null'
ok "and in the same place, scaled" '[[ $(of 0xa "[.at[0], .size[0]]") == "[3447,1283]" ]]'
reset; run split half 0 0xa 0xb >/dev/null; monitor '.x = 1920 | .y = 100'
jq 'map(.at[0] += 1920 | .at[1] += 100)' "$box/clients.json" > "$box/c" && mv "$box/c" "$box/clients.json"
ok "a split that moved with its monitor can still swap" '[[ $(run status | jq .placed) == true && $(run swap | jq .ok) == true ]]'
run undo >/dev/null
ok "and be undone" '[[ $(of 0xa "[.at, .size]") == "[[1933,168],[2299,1291]]" ]]'
reset; run split half 0 0xa 0xb >/dev/null
jq 'map(if .address == "0xa" then .workspace.id = 2 else . end)' "$box/clients.json" > "$box/c" && mv "$box/c" "$box/clients.json"
ok "the rest of a split stays with its workspace" '[[ $(run status | jq .undo) == true ]]'
jq 'map(.focused |= not)' "$box/monitors.json" > "$box/m" && mv "$box/m" "$box/monitors.json"
ok "and is not offered where one window went" '[[ $(run status | jq .undo) == false ]]'

reset
ok "the next monitor is named" '[[ $(run status | jq -r .next.name) == HDMI-A-1 ]]'
out=$(run send 0xa 0); window=$(of 0xa .)
ok "a window is sent to the next monitor" '[[ $(jq -r .monitor <<<"$out") == HDMI-A-1 && $(jq -c "[.monitor, .workspace.id]" <<<"$window") == "[1,2]" ]]'
ok "one that is too large is made to fit" '[[ $(jq -c "[.at, .size]" <<<"$window") == "[[3444,4],[1912,1072]]" ]]'
ok "the other window stays" '[[ $(of 0xb "[.at, .size, .monitor]") == "[[2326,71],[1098,1288],0]" ]]'
reset; { window 0xa true 2636 736 800 700 0; } | windows; run send 0xa 0 >/dev/null
ok "a small one keeps its size and its corner" '[[ $(of 0xa "[.at, .size]") == "[[4556,376],[800,700]]" ]]'
reset; { window 0xa true 13 68 900 700 0 ".fullscreen = 1"; } | windows; run send 0xa 0 >/dev/null
ok "a maximized one is maximized there too" '[[ $(of 0xa "[.monitor, .fullscreen]") == "[1,1]" ]]'
reset; { window 0xa false 4 36 3432 1400 0; } | windows; run send 0xa 0 >/dev/null
ok "a tiled one is left to the tiles there" '[[ $(of 0xa .floating) == false && $(grep -c resize "$box/dispatches") == 0 ]]'
reset; touch "$box/stuck"
ok "a move that did not happen is an error" '[[ $(run send 0xa 0 | jq -r .error) == action ]]'
rm "$box/stuck"
reset; unplug; : > "$box/dispatches"
ok "with one monitor there is nowhere to send" '[[ $(run status | jq .next) == null && $(run send 0xa 0 | jq -r .error) == monitor && ! -s "$box/dispatches" ]]'

reset
ok "only an address can be sent" '[[ $(run send "0xa\" })" 0 | jq -r .error) == windows ]]'
ok "a missing window is an error" '[[ $(run split half 0 0xa 0xc | jq -r .error) == windows ]]'
ok "the same window twice is an error" '[[ $(run split half 0 0xa 0xa | jq -r .error) == windows ]]'
ok "only addresses are accepted" '[[ $(run split half 0 "0xa\" })" 0xb | jq -r .error) == windows && $(run split half "x[\$(id)]" 0xa 0xb | jq -r .error) == windows ]]'
ok "a layout needs its number of windows" '[[ $(run split thirds 0 0xa 0xb | jq -r .error) == windows && $(run split x 0 0xa 0xb | jq -r .error) == layout ]]'
ok "bad input reaches no dispatcher" '[[ ! -s "$box/dispatches" ]]'

exit $fail

#!/bin/bash
# Reads the focused monitor and shares its screen between windows.
#
#   split-half.sh status      the monitor, its windows, and whether a split can be undone
#   split-half.sh split half|wide|thirds|quarters <dock> <window>...
#   split-half.sh swap        each window of the split moves on to the next one's place
#   split-half.sh undo
#   split-half.sh send <window> <dock>   the window goes to the next monitor
#
# <dock> is the room in pixels an always-visible Omarchy dock needs. Windows
# are given in the order of their places: left to right, then top to bottom.
# Every command prints one JSON object. Nothing is kept past logout.
set -uo pipefail

state_dir="${XDG_RUNTIME_DIR:-/tmp/split-half-$UID}/omarchy-split-half"
shell_config="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/shell.json"

fail() { jq -nc --arg error "$1" '{ok: false, error: $error}'; exit 1; }

# Hyprland answers a dispatch it could not do with "error: ...", not always
# with an exit code.
dispatch() {
  local answer
  answer=$(hyprctl dispatch "$1" 2>&1) && [[ $answer != error* ]]
}

on_window() { # <dispatcher> <window> [options]
  dispatch "hl.dsp.window.$1({ ${3:+$3, }window = \"address:$2\" })"
}

window_now() { hyprctl clients -j | jq -c --arg a "$1" ".[] | select(.address == \$a) | $2"; }

# Hyprland can end a large resize one pixel off, and gets it right when asked again.
place() { # <window> <x> <y> <width> <height>
  local try
  for try in 1 2; do
    on_window resize "$1" "x = $4, y = $5, relative = false"
    on_window move "$1" "x = $2, y = $3, relative = false"
    [[ $(window_now "$1" '[.at[], .size[]]') == "[$2,$3,$4,$5]" ]] && return
  done
}

read_monitor() {
  monitors=$(hyprctl monitors -j 2>/dev/null) || fail hyprland
  # Sizes as the eye sees them: turned with the monitor, then scaled.
  monitors=$(jq -ce 'map( (.transform % 2 == 1) as $turned
    | (if $turned then [.height, .width] else [.width, .height] end) as [$w, $h]
    | (if $turned then [.physicalHeight, .physicalWidth] else [.physicalWidth, .physicalHeight] end) as [$pw, $ph]
    # Some screens and TVs report their shape, 16:9 or 16:10, instead of a size.
    | ([$pw, $ph] | sort) as $mm
    | ($mm[0] > 0 and ([[90, 160], [100, 160], [9, 16], [10, 16]] | index([$mm])) == null) as $known
    | {
        id, focused, name, make, model, width: $w, height: $h, refresh: .refreshRate, scale, x, y,
        logicalWidth: ($w / .scale | round), logicalHeight: ($h / .scale | round),
        physicalWidth: (if $known then $pw / 25.4 else 0 end),
        physicalHeight: (if $known then $ph / 25.4 else 0 end),
        diagonal: (if $known then ($pw * $pw + $ph * $ph | sqrt) / 25.4 else 0 end),
        portrait: ($h > $w), reserved, workspace: .activeWorkspace.id
      }) | sort_by(.x, .y) | select(length > 0)' <<<"$monitors" 2>/dev/null) || fail hyprland
  monitor=$(jq -c '(map(select(.focused)) + .)[0]' <<<"$monitors")
  # The monitor to its right, or the first one again from the last. Null with one monitor.
  next=$(jq -c --argjson m "$monitor" 'if length < 2 then null else .[(map(.name) | index([$m.name]) + 1) % length] end' <<<"$monitors")
  workspace=$(jq -r .workspace <<<"$monitor")
  # The part of the monitor its bars leave free.
  area=$(jq -c '[.x + .reserved[0], .y + .reserved[1],
    .logicalWidth - .reserved[0] - .reserved[2], .logicalHeight - .reserved[1] - .reserved[3]]' <<<"$monitor")
}

# Most recently used first. The tabs of a group that are out of sight are left
# out, and so are pinned windows, which stay above everything on purpose.
read_windows() {
  clients=$(hyprctl clients -j 2>/dev/null) || fail hyprland
  windows=$(jq -ce --argjson workspace "$workspace" '
    map(select(.workspace.id == $workspace and .mapped and (.hidden | not) and (.pinned | not)))
    | sort_by(if .focusHistoryID < 0 then 1e9 else .focusHistoryID end)
    | map({address, pid, class, title: .title[0:200], at, size, floating, fullscreen,
        # Omarchy tags file pickers and other small helper windows with this.
        helper: ((.tags // []) | any(rtrimstr("*") == "floating-window"))})' <<<"$clients") || fail hyprland
}

# The last split of this workspace, with the saved windows that are still here,
# or nothing. "placed" says whether they are all still where the split put them.
#
# Unplugging a monitor moves its workspaces to another one, and Omarchy then
# gives them new numbers. So a split also belongs here when all its windows are
# here, and its places are carried over to the monitor they are on now.
read_undo() {
  local file
  undo="" state=""
  while read -r file; do
    undo=$(jq -ce --argjson windows "$windows" --argjson clients "$clients" --argjson workspace "$workspace" --argjson area "$area" '
      def same($old): .address == $old.address and .pid == $old.pid;
      select(.workspace == $workspace or ([.windows[] as $old | $clients[] | select(same($old))] | all(.workspace.id == $workspace)))
      | .windows |= map(. as $old | select($windows | any(same($old))))
      | select(.windows | length > 0)
      | (.area // $area) as $was
      | def size: [.[0] * $area[2] / $was[2], .[1] * $area[3] / $was[3]] | map(round);
        def at: [$area[0] + (.[0] - $was[0]) * $area[2] / $was[2], $area[1] + (.[1] - $was[1]) * $area[3] / $was[3]] | map(round);
      if $was == $area then . else
        (.windows[], (.after // [])[]) |= (.at |= at | .size |= size)
        | (.tiled // [])[].at |= at
        | if .edge then .edge.size |= size else . end
      end
      | .area = $area
      | .placed = ((.after // []) | length > 0 and all(. as $a | $windows | any(.address == $a.address and .at == $a.at and .size == $a.size)))
      ' "$file" 2>/dev/null) && { state=$file; return; }
  done < <(ls -t -- "$state_dir"/*.json 2>/dev/null)
  undo=""
}

# Where each window goes, in the layout's coordinates and without its borders.
boxes() { # <layout> <dock>
  local gaps_in gaps_out border titlebar=0 dock="$2" edge=""
  gaps_in=$(hyprctl getoption general:gaps_in -j | jq -c '[(.css // .int // 0) | tostring | scan("[0-9]+") | tonumber]')
  gaps_out=$(hyprctl getoption general:gaps_out -j | jq -c '[(.css // .int // 0) | tostring | scan("[0-9]+") | tonumber]')
  border=$(hyprctl getoption general:border_size -j | jq '.int // 0')
  # A floating window's titlebar is drawn above the window.
  if [[ $(hyprctl getoption plugin.hyprbars.enabled -j 2>/dev/null | jq -r '.bool // .int // empty' 2>/dev/null) =~ ^(true|1)$ ]]; then
    titlebar=$(hyprctl getoption plugin.hyprbars.bar_height -j | jq '.int // 0')
  fi
  if [[ $dock -gt 0 ]] && hyprctl layers -j | jq -e --argjson m "$monitor" '.[$m.name].levels | [.[][] | .namespace] | index("omarchy-dock")' >/dev/null 2>&1; then
    edge=$(jq -r '.dock | select(.visibility == "always") | .position // "bottom"' "$shell_config" 2>/dev/null)
  fi

  jq -c --arg layout "$1" --argjson in "$gaps_in" --argjson out "$gaps_out" --argjson border "${border:-0}" \
    --argjson titlebar "${titlebar:-0}" --argjson dock "$dock" --arg edge "$edge" '
    def side($edges; $i): $edges[$i] // $edges[$i - 2] // $edges[0] // 0;
    def room($name): if $edge == $name then $dock else 0 end;
    # Equal parts are cut down to the same whole pixel. What is left over goes in the gaps.
    def equal($from; $to; $gap; $n):
      ($to - $from) as $all | (($all - ($n - 1) * $gap) / $n | floor) as $part
      | [range($n) | [$from + (if $n > 1 then . * ($all - $part) / ($n - 1) | round else 0 end), $part]];
    def wide($from; $to; $gap):
      (($to - $from - $gap) * 0.7 | floor) as $part
      | [[$from, $part], [$from + $part + $gap, $to - $from - $part - $gap]];
    def parts($from; $to; $gap):
      if $layout == "full" then equal($from; $to; $gap; 1)
      elif $layout == "wide" then wide($from; $to; $gap)
      else equal($from; $to; $gap; if $layout == "thirds" then 3 else 2 end) end;

    (.x + .reserved[0] + room("left") + side($out; 3)) as $left
    | (.y + .reserved[1] + room("top") + side($out; 0)) as $top
    | (.x + .logicalWidth - .reserved[2] - room("right") - side($out; 1)) as $right
    | (.y + .logicalHeight - .reserved[3] - room("bottom") - side($out; 2)) as $bottom
    | (side($in; 1) + side($in; 3)) as $across
    | (side($in; 0) + side($in; 2)) as $down
    | (if $layout != "quarters" and .portrait then [[$left, $right - $left]] else parts($left; $right; $across) end) as $columns
    | (if $layout == "quarters" or .portrait then parts($top; $bottom; $down) else [[$top, $bottom - $top]] end) as $rows
    | [$rows[] as $row | $columns[] as $column | {
        at: [$column[0] + $border, $row[0] + $border + $titlebar],
        size: [$column[1] - 2 * $border, $row[1] - 2 * $border - $titlebar]
      }]' <<<"$monitor"
}

# The given windows as they are now, in the order given.
read_group() {
  read_windows
  group=$(jq -ce '[$ARGS.positional[] as $a | .[] | select(.address == $a)] | select(length == ($ARGS.positional | length))' \
    --args "$@" <<<"$windows") || fail windows
}

# Whether two tiled windows sit side by side, rather than one above the other.
beside() { [[ $(window_now "$1" '.at[1]') == "$(window_now "$2" '.at[1]')" ]]; }

# Moves the edge two tiled windows share until the first is this wide or high.
resize_tiled() { # <window> <axis> <size>
  local now delta
  for _ in 1 2 3; do
    now=$(window_now "$1" ".size[$2]")
    delta=$(($3 - ${now:-$3}))
    ((delta == 0)) && return
    if [[ $2 == 0 ]]; then on_window resize "$1" "x = $delta, y = 0, relative = true"
    else on_window resize "$1" "x = 0, y = $delta, relative = true"; fi
  done
}

# Puts two tiled windows beside or above each other, the first one first.
arrange_tiled() { # <window> <window> <beside: true|false>
  local now=false axis=1
  beside "$1" "$2" && now=true
  if [[ $now != "$3" ]]; then
    dispatch "hl.dsp.focus({ window = \"address:$1\" })" && dispatch 'hl.dsp.layout("togglesplit")'
  fi
  [[ $3 == true ]] && axis=0
  if (($(window_now "$1" ".at[$axis]") > $(window_now "$2" ".at[$axis]"))); then
    on_window swap "$1" "target = \"address:$2\""
  fi
}

split_tiled() { # <layout> <window> <window>
  local axis=0 want=true total
  [[ $(jq .portrait <<<"$monitor") == true ]] && axis=1 want=false
  arrange_tiled "$2" "$3" "$want"
  total=$(($(window_now "$2" ".size[$axis]") + $(window_now "$3" ".size[$axis]")))
  if [[ $1 == wide ]]; then total=$((total * 7 / 10)); else total=$((total / 2)); fi
  resize_tiled "$2" "$axis" "$total"
  tiled_target=$total tiled_axis=$axis
}

split_floating() { # <boxes>
  local i address count
  count=$(jq length <<<"$group")
  for ((i = 0; i < count; i++)); do
    address=$(jq -r ".[$i].address" <<<"$group")
    [[ $(jq ".[$i].floating" <<<"$group") == true ]] || on_window float "$address" 'action = "on"'
    place "$address" $(jq -r ".[$i] | .at[], .size[]" <<<"$1")
    on_window alter_zorder "$address" 'mode = "top"'
  done
}

# Notes where the windows ended up, so a later split can tell they were not moved.
save_after() {
  local saved
  saved=$(jq -c --argjson windows "$windows" '
    .after = [.windows[].address as $a | $windows[] | select(.address == $a) | {address, at, size}]' "$state") \
    && printf '%s\n' "$saved" >"$state"
}

split() {
  local layout="${1:-}" dock="${2:-0}" need before address tiled order mode=floating fits wanted old
  case $layout in half | wide) need=2 ;; thirds) need=3 ;; quarters) need=4 ;; *) fail layout ;; esac
  shift 2 || fail windows
  [[ $dock =~ ^[0-9]{1,4}$ && $# == "$need" ]] || fail windows
  for address in "$@"; do [[ $address =~ ^0x[0-9a-f]+$ ]] || fail windows; done
  [[ $(printf '%s\n' "$@" | sort -u | wc -l) == "$need" ]] || fail windows

  read_monitor
  read_group "$@"
  wanted=$(boxes "$layout" "$dock") || fail hyprland
  jq -e 'length > 0 and all(.size[0] > 50 and .size[1] > 50)' <<<"$wanted" >/dev/null 2>&1 || fail room
  before=$windows
  read_undo

  # A full screen window has to come back down first. A floating workspace then
  # floats it a moment later, so its new state is read once that has settled.
  if jq -e 'any(.fullscreen > 0)' <<<"$windows" >/dev/null; then
    for address in $(jq -r '.[] | select(.fullscreen > 0).address' <<<"$windows"); do
      on_window fullscreen "$address" 'mode = "fullscreen", action = "unset"'
      on_window fullscreen "$address" 'mode = "maximized", action = "unset"'
    done
    sleep 0.15
    read_group "$@"
  fi

  tiled=$(jq -c '[.[] | select(.floating | not).address] | sort' <<<"$windows")
  order=$(hyprctl workspaces -j | jq -r --argjson id "$workspace" '.[] | select(.id == $id).tiledLayout')
  [[ $need == 2 && $order == dwindle && $tiled == "$(jq -c 'map(.address) | sort' <<<"$group")" ]] && mode=tiled

  # The way back. A window the last split placed and nobody moved since keeps
  # the place it had before that, so splitting again and again undoes in one go.
  # "edge" is how two tiled windows shared the screen.
  local edge=null
  if [[ $order == dwindle && $(jq length <<<"$tiled") == 2 ]]; then
    edge=$(jq -c '[.[] | select(.floating | not)] | (.[0].at[1] == .[1].at[1]) as $beside
      | sort_by(.at) | {beside: $beside, first: .[0].address, second: .[1].address, size: .[0].size}' <<<"$windows")
  fi
  mkdir -p -m 700 "$state_dir"
  # Named after a window, which keeps its address when its workspace is renumbered.
  old=$state state="$state_dir/$1.json"
  jq -nc --argjson old "${undo:-null}" --argjson now "$windows" --argjson before "$before" \
    --argjson group "$(jq -c 'map(.address)' <<<"$group")" --argjson edge "$edge" \
    --argjson workspace "$workspace" --argjson area "$area" '
    def still($a): $old != null and (($old.after // [])[] | select(.address == $a) | . as $was
      | $now | any(.address == $a and .at == $was.at and .size == $was.size)) // false;
    def full($a): ($before[] | select(.address == $a).fullscreen) // 0;
    ([($old.windows // [])[] | select(still(.address))]) as $kept
    | ($kept | map(.address)) as $names
    | {
        workspace: $workspace, area: $area,
        windows: ($kept + [$now[] | select(.address as $a | ($group | index([$a])) and ($names | index([$a]) | not))
          | {address, pid, at, size, floating, fullscreen: full(.address)}]),
        tiled: (if $kept != [] then $old.tiled else [$now[] | select(.floating | not) | {address, at}] end),
        edge: (if $kept != [] then $old.edge else $edge end)
      }' >"$state" || fail hyprland
  [[ -z $old || $old == "$state" ]] || rm -f -- "$old"

  if [[ $mode == tiled ]]; then split_tiled "$layout" "$@"; else split_floating "$wanted"; fi

  # Some apps refuse to go below a size of their own, so look at the result.
  sleep 0.1
  read_group "$@"
  save_after
  if [[ $mode == tiled ]]; then
    # Tiled halves of an odd number of pixels are one apart.
    fits=$(jq --argjson i "$tiled_axis" --argjson size "$tiled_target" '.[0].size[$i] - $size | fabs <= 1' <<<"$group")
  else
    fits=$(jq --argjson wanted "$wanted" 'map({at, size}) == $wanted' <<<"$group")
  fi
  jq -c --arg mode "$mode" --argjson fits "$fits" '{ok: true, mode: $mode, sizes: map(.size), fits: $fits}' <<<"$group"
}

# Each window takes the next one's place, and the last takes the first.
swap() {
  local order count i address
  read_monitor
  read_windows
  read_undo
  [[ -n $undo && $(jq .placed <<<"$undo") == true ]] || fail undo
  order=$(jq -c '.after | sort_by(.at[1], .at[0])' <<<"$undo")
  count=$(jq length <<<"$order")
  ((count > 1)) || fail undo
  if jq -e --argjson order "$order" '[.[] | select(.address as $a | $order | any(.address == $a)).floating] | any | not' <<<"$windows" >/dev/null; then
    on_window swap "$(jq -r '.[0].address' <<<"$order")" "target = \"address:$(jq -r '.[1].address' <<<"$order")\""
  else
    for ((i = 0; i < count; i++)); do
      address=$(jq -r ".[$i].address" <<<"$order")
      place "$address" $(jq -r ".[($i + 1) % length] | .at[], .size[]" <<<"$order")
    done
  fi
  sleep 0.1
  read_windows
  printf '%s\n' "$undo" >"$state"
  save_after
  echo '{"ok":true}'
}

# A window tiled again can land in another's spot, so they trade places until
# each is back in its own.
reorder_tiled() {
  local address at there
  while read -r address at; do
    there=$(hyprctl clients -j | jq -r --argjson at "$at" --arg a "$address" --argjson id "$workspace" '
      map(select(.workspace.id == $id and (.floating | not) and (.hidden | not)))
      | select(any(.address == $a)) | map(select(.at == $at))[0].address // empty')
    [[ -z $there || $there == "$address" ]] || on_window swap "$address" "target = \"address:$there\""
  done < <(jq -r '(.tiled // [])[] | "\(.address) \(.at | tojson)"' <<<"$undo")
}

undo() {
  local i address count first second axis=1
  read_monitor
  read_windows
  read_undo
  [[ -n $undo ]] || fail undo
  count=$(jq '.windows | length' <<<"$undo")

  for ((i = 0; i < count; i++)); do
    address=$(jq -r ".windows[$i].address" <<<"$undo")
    if [[ $(jq ".windows[$i].floating" <<<"$undo") == true ]]; then
      [[ $(window_now "$address" .floating) == true ]] || on_window float "$address" 'action = "on"'
      place "$address" $(jq -r ".windows[$i] | .at[], .size[]" <<<"$undo")
    elif [[ $(window_now "$address" .floating) == true ]]; then
      on_window float "$address" 'action = "off"'
    fi
  done

  # Two that had the tiles to themselves, and do again, get their shared edge back.
  first=$(jq -r '.edge.first // empty' <<<"$undo"); second=$(jq -r '.edge.second // empty' <<<"$undo")
  read_windows
  if [[ -n $first && $(jq -c '[.[] | select(.floating | not).address] | sort' <<<"$windows") == "$(jq -nc '$ARGS.positional | sort' --args "$first" "$second")" ]]; then
    arrange_tiled "$first" "$second" "$(jq .edge.beside <<<"$undo")"
    [[ $(jq .edge.beside <<<"$undo") == true ]] && axis=0
    resize_tiled "$first" "$axis" "$(jq ".edge.size[$axis]" <<<"$undo")"
  else
    reorder_tiled
  fi

  for ((i = 0; i < count; i++)); do
    address=$(jq -r ".windows[$i].address" <<<"$undo")
    case $(jq ".windows[$i].fullscreen" <<<"$undo") in
      1) on_window fullscreen "$address" 'mode = "maximized", action = "set"' ;;
      2 | 3) on_window fullscreen "$address" 'mode = "fullscreen", action = "set"' ;;
    esac
  done
  rm -f -- "$state"
  echo '{"ok":true}'
}

# A floating window keeps its size where it fits, and its place between the edges.
send() { # <window> <dock>
  local address="${1:-}" dock="${2:-0}" window here there full name
  [[ $address =~ ^0x[0-9a-f]+$ && $dock =~ ^[0-9]{1,4}$ ]] || fail windows
  read_monitor
  read_group "$address"
  name=$(jq -r '.name // empty' <<<"$next")
  [[ $name =~ ^[A-Za-z0-9._:-]+$ ]] || fail monitor
  here=$(boxes full "$dock") && there=$(monitor=$next; boxes full "$dock") || fail hyprland

  full=$(jq '.[0].fullscreen' <<<"$group")
  if ((full > 0)); then
    on_window fullscreen "$address" 'mode = "fullscreen", action = "unset"'
    on_window fullscreen "$address" 'mode = "maximized", action = "unset"'
    sleep 0.15
    read_group "$address"
  fi
  on_window move "$address" "monitor = \"$name\", follow = false"
  # A floating or tiled workspace may take the window in its own way first.
  sleep 0.15
  window=$(window_now "$address" .)
  [[ $(jq .monitor <<<"$window") == "$(jq .id <<<"$next")" ]] || fail action
  if [[ $(jq '.[0].floating' <<<"$group") == true && $(jq .floating <<<"$window") == true ]]; then
    place "$address" $(jq -r --argjson here "$here" --argjson there "$there" '
      .[0] as $w | $here[0] as $h | $there[0] as $t
      | [0, 1 | . as $i | [$w.size[$i], $t.size[$i]] | min] as $size
      | [0, 1 | . as $i | ($h.size[$i] - $w.size[$i]) as $free
          | (if $free > 0 then ($w.at[$i] - $h.at[$i]) / $free else 0 end | [[., 0] | max, 1] | min) as $share
          | $t.at[$i] + ($t.size[$i] - $size[$i]) * $share | round] + $size | .[]' <<<"$group")
    on_window alter_zorder "$address" 'mode = "top"'
  fi
  case $full in
    1) on_window fullscreen "$address" 'mode = "maximized", action = "set"' ;;
    2 | 3) on_window fullscreen "$address" 'mode = "fullscreen", action = "set"' ;;
  esac
  jq -nc --arg name "$name" '{ok: true, monitor: $name}'
}

case "${1:-}" in
  status)
    read_monitor
    read_windows
    read_undo
    jq -nc --argjson monitor "$monitor" --argjson windows "$windows" --argjson undo "${undo:-null}" --argjson next "$next" \
      '{ok: true, monitor: $monitor, next: ($next | if . then {name, model} else null end), windows: $windows, undo: ($undo != null), placed: ($undo.placed // false)}'
    ;;
  split) shift; split "$@" ;;
  swap) swap ;;
  undo) undo ;;
  send) shift; send "$@" ;;
  *) echo "Usage: split-half.sh status | split <layout> <dock> <window>... | swap | undo | send <window> <dock>" >&2; exit 2 ;;
esac

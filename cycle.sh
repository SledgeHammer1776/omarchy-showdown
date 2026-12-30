#!/bin/bash
# io.github.sledgehammer1776.showdown helper: rotates the current theme's backgrounds and switches themes.
#
# Usage: cycle.sh tick | status | next-theme | next-bg | prev-theme | prev-bg
#                 | pin | unpin | toggle-pin | set-bg <path> | reset
#
# Settings live in the io.github.sledgehammer1776.showdown entry of ~/.config/omarchy/shell.json
# (written by the panel, or with: omarchy bar set io.github.sledgehammer1776.showdown <key> <value>).
#   themeInterval        off | 30m | 1h | 2h | 3h | 6h | daily      (default 1h)
#   backgroundInterval   off | 1m | 3m | 5m | 10m | 15m             (default 5m)
#   themeOrder           sequential | random                       (default sequential)
#   paused               true | false                              (default false)
#   featurePlaylist      true | false   theme playlist on/off      (default true)
#   playlist             ["theme", ...] included themes; [] = all  (default [])
#   featureGameMode      true | false                              (default true)
#   gameApps             ["class", ...]  default ["dolphin-emu"]
#   featureHistory       true | false   history + pin              (default true)
#   pinned               true | false                              (default false)
#   featureThumbnails    true | false                              (default true)
#   featureDailyDeal     true | false   Daily Deal: 5 dealt, discard 2, 3 slots (default false)
#   dealMorning/dealAfternoon/dealNight   HH:MM slot starts (06:00 / 17:00 / 21:00)
#   dealEvening is the old name of dealAfternoon and is still read if dealAfternoon is missing.
#
# Test overrides: SLEDGE_AC_ONLINE=0|1, SLEDGE_ACTIVEWINDOW_JSON='{...}', SLEDGE_NOW=<epoch>
#
# Last-run times are wall-clock epoch seconds in the state file, so a tick
# after sleep/resume notices a missed interval and catches up once.
# A flock makes sure only one command acts, even with several bars/monitors.

set -u
OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}"
export PATH="$HOME/.local/bin:/usr/share/omarchy/bin:/usr/local/bin:/usr/bin:$PATH"

ID="io.github.sledgehammer1776.showdown"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/shell.json"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/$ID"
STATE="$STATE_DIR/state"
LOCK="$STATE_DIR/lock"
LOG="$STATE_DIR/cycle.log"
HIST="$STATE_DIR/history"
STATUS="$STATE_DIR/status.json"
CUR="$HOME/.local/state/omarchy/current"
mkdir -p "$STATE_DIR"

now=${SLEDGE_NOW:-$(date +%s)}

log() {
  printf '%s %s\n' "$(date -d "@$now" '+%F %T')" "$*" >>"$LOG"
  if [[ $(wc -l <"$LOG" 2>/dev/null || echo 0) -gt 400 ]]; then
    tail -n 200 "$LOG" >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"
  fi
}

# ---- settings -------------------------------------------------------------
settings_json=$(jq -c --arg id "$ID" '
  [ (.bar.layout // {} | to_entries[] | .value | if type == "array" then .[] else empty end),
    ((.plugins // []) | if type == "array" then .[] else empty end) ]
  | map(select(type == "object" and .id == $id)) | .[0] // {}' "$CONFIG" 2>/dev/null)
[[ -n $settings_json ]] || settings_json='{}'

get_setting() { jq -r --arg k "$1" 'if has($k) and .[$k] != null then .[$k] else empty end | if type == "array" or type == "object" then tojson else . end' <<<"$settings_json" 2>/dev/null; }
bool_setting() { local v; v=$(get_setting "$1"); [[ $v == true || $v == false ]] && echo "$v" || echo "$2"; }

theme_interval=$(get_setting themeInterval); theme_interval=${theme_interval:-1h}
bg_interval=$(get_setting backgroundInterval); bg_interval=${bg_interval:-5m}
theme_order=$(get_setting themeOrder); theme_order=${theme_order:-sequential}
paused=$(bool_setting paused false)
feat_playlist=$(bool_setting featurePlaylist true)
feat_game=$(bool_setting featureGameMode true)
feat_history=$(bool_setting featureHistory true)
feat_thumbs=$(bool_setting featureThumbnails true)
pinned=$(bool_setting pinned false)
feat_deal=$(bool_setting featureDailyDeal false)
slot_morning=$(get_setting dealMorning); [[ $slot_morning =~ ^[0-2][0-9]:[0-5][0-9]$ ]] || slot_morning="06:00"
slot_afternoon=$(get_setting dealAfternoon); [[ -n $slot_afternoon ]] || slot_afternoon=$(get_setting dealEvening)
[[ $slot_afternoon =~ ^[0-2][0-9]:[0-5][0-9]$ ]] || slot_afternoon="17:00"
slot_night=$(get_setting dealNight); [[ $slot_night =~ ^[0-2][0-9]:[0-5][0-9]$ ]] || slot_night="21:00"
[[ $feat_history == true ]] || pinned=false
mapfile -t playlist < <(jq -r '.playlist // [] | if type == "array" then .[] else empty end' <<<"$settings_json" 2>/dev/null)
mapfile -t game_apps < <(jq -r 'if (.gameApps | type) == "array" then .gameApps[] else "dolphin-emu" end' <<<"$settings_json" 2>/dev/null)

to_seconds() {
  case "$1" in
    off|0|false) echo 0 ;;
    1m) echo 60 ;; 3m) echo 180 ;; 5m) echo 300 ;; 10m) echo 600 ;; 15m) echo 900 ;;
    30m) echo 1800 ;; 1h) echo 3600 ;; 2h) echo 7200 ;; 3h) echo 10800 ;; 6h) echo 21600 ;;
    daily|24h|1d) echo 86400 ;;
    *) echo "$2" ;;
  esac
}
theme_secs=$(to_seconds "$theme_interval" 3600)
bg_secs=$(to_seconds "$bg_interval" 300)

# ---- state ----------------------------------------------------------------
lastBg=0; lastTheme=0; wasPaused=false; themeIntervalSeen=""; bgIntervalSeen=""
seenBg=""; seenTheme=""; wasPinned=false; lastDayPart=""
nextTheme=""; nextThemeKey=""
# State is stored as JSON and read back as data with jq. It is never sourced or
# evaluated, so theme names or wallpaper paths containing $(...), backticks,
# quotes, semicolons or newlines stay plain text. Files written by older
# versions (raw key=value lines) are read line by line as data and rewritten as
# JSON on the next save.
STATE_KEYS=(lastBg lastTheme wasPaused themeIntervalSeen bgIntervalSeen seenBg seenTheme wasPinned lastDayPart nextTheme nextThemeKey)
reset_state() {
  lastBg=0; lastTheme=0; wasPaused=false; themeIntervalSeen=""; bgIntervalSeen=""
  seenBg=""; seenTheme=""; wasPinned=false; lastDayPart=""
  nextTheme=""; nextThemeKey=""
}
set_state_value() {
  # $1 = key, $2 = literal value. Only known keys are accepted.
  case "$1" in
    lastBg) lastBg=$2 ;;
    lastTheme) lastTheme=$2 ;;
    wasPaused) wasPaused=$2 ;;
    themeIntervalSeen) themeIntervalSeen=$2 ;;
    bgIntervalSeen) bgIntervalSeen=$2 ;;
    seenBg) seenBg=$2 ;;
    seenTheme) seenTheme=$2 ;;
    wasPinned) wasPinned=$2 ;;
    lastDayPart) lastDayPart=$2 ;;
    nextTheme) nextTheme=$2 ;;
    nextThemeKey) nextThemeKey=$2 ;;
  esac
}
load_state_json() {
  local k v
  jq -e 'type == "object"' "$STATE" >/dev/null 2>&1 || return 0
  for k in "${STATE_KEYS[@]}"; do
    # Values are emitted NUL-terminated so trailing newlines survive; command
    # substitution would strip them, so read directly into the variable.
    IFS= read -r -d '' v < <(jq -j --arg k "$k" '.[$k] // empty | if type == "string" then . else tostring end | . + "\u0000"' "$STATE" 2>/dev/null) || v=""
    set_state_value "$k" "$v"
  done
}
load_state_legacy() {
  # Old format: one key=value per line, written without sourcing-safe quoting.
  # Read as text only. nextThemeKey was written in double quotes; strip one
  # matching pair. Unknown keys are ignored.
  local line key val
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == *=* ]] || continue
    key=${line%%=*}
    val=${line#*=}
    if [[ $key == nextThemeKey && $val == \"*\" && ${#val} -ge 2 ]]; then
      val=${val:1:${#val}-2}
    fi
    set_state_value "$key" "$val"
  done <"$STATE"
}
load_state() {
  reset_state
  if [[ -f $STATE ]]; then
    if [[ $(head -c 4096 "$STATE" | sed 's/^[[:space:]]*//' | head -c 1) == "{" ]]; then
      load_state_json
    else
      load_state_legacy
    fi
  fi
  [[ $lastBg =~ ^[0-9]+$ ]] || lastBg=0
  [[ $lastTheme =~ ^[0-9]+$ ]] || lastTheme=0
}

write_state_file() {
  jq -n \
    --arg lastBg "$lastBg" --arg lastTheme "$lastTheme" --arg wasPaused "$wasPaused" \
    --arg themeIntervalSeen "$themeIntervalSeen" --arg bgIntervalSeen "$bgIntervalSeen" \
    --arg seenBg "$seenBg" --arg seenTheme "$seenTheme" --arg wasPinned "$wasPinned" \
    --arg lastDayPart "$lastDayPart" --arg nextTheme "$nextTheme" --arg nextThemeKey "$nextThemeKey" \
    '{format:"showdown-state-v2", lastBg:$lastBg, lastTheme:$lastTheme, wasPaused:$wasPaused,
      themeIntervalSeen:$themeIntervalSeen, bgIntervalSeen:$bgIntervalSeen, seenBg:$seenBg,
      seenTheme:$seenTheme, wasPinned:$wasPinned, lastDayPart:$lastDayPart,
      nextTheme:$nextTheme, nextThemeKey:$nextThemeKey}' >"$STATE.tmp" && mv "$STATE.tmp" "$STATE"
}

save_state() {
  seenBg=$(current_bg_path); seenTheme=$(current_theme)
  themeIntervalSeen=$theme_interval; bgIntervalSeen=$bg_interval; wasPinned=$pinned
  write_state_file
}

# ---- themes and backgrounds ----------------------------------------------
current_theme() { cat "$CUR/theme.name" 2>/dev/null; }
current_bg_path() { readlink -f "$CUR/background" 2>/dev/null; }

# Same lookup as omarchy-theme-dir, without spawning it.
theme_dir() {
  if [[ -d $HOME/.config/omarchy/themes/$1 ]]; then echo "$HOME/.config/omarchy/themes/$1"
  else echo "$OMARCHY_PATH/themes/$1"; fi
}

list_themes() { omarchy theme list --folders 2>/dev/null | sed '/^$/d'; }

# light | dark: light.mode file, then colors.toml mode, then background luminance
theme_mode() {
  local d; d=$(theme_dir "$1")
  [[ -n $d && -d $d ]] || { echo dark; return; }
  if [[ -f $d/light.mode ]]; then echo light; return; fi
  local m
  m=$(grep -E '^\s*mode\s*=' "$d/colors.toml" 2>/dev/null | head -1 | sed -E 's/.*=\s*"?([a-zA-Z]+)"?.*/\1/')
  if [[ $m == light || $m == dark ]]; then echo "$m"; return; fi
  local bg
  bg=$(grep -E '^\s*background\s*=' "$d/colors.toml" 2>/dev/null | head -1 | grep -oE '#[0-9a-fA-F]{6}' | head -1)
  if [[ -n $bg ]]; then
    local r=$((16#${bg:1:2})) g=$((16#${bg:3:2})) b=$((16#${bg:5:2}))
    (( r * 299 + g * 587 + b * 114 > 140000 )) && { echo light; return; }
  fi
  echo dark
}

theme_preview() {
  local d; d=$(theme_dir "$1"); [[ -n $d ]] || return
  local f
  for f in "$d/preview.png" "$d/preview.jpg" "$d/preview.webp"; do [[ -f $f ]] && { echo "$f"; return; }; done
  find -L "$d/backgrounds" -maxdepth 1 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) 2>/dev/null | sort | head -1
}

theme_backgrounds() {
  local t=${1:-$(current_theme)}
  find -L "$HOME/.config/omarchy/backgrounds/$t/" "$CUR/theme/backgrounds/" -maxdepth 1 -type f \
    \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.gif' -o -iname '*.bmp' -o -iname '*.webp' \
       -o -iname '*.mp4' -o -iname '*.m4v' -o -iname '*.mov' -o -iname '*.webm' -o -iname '*.mkv' -o -iname '*.avi' \) \
    -print 2>/dev/null | sort -u
}

# prints hold reason if game mode should hold
game_hold_reason() {
  [[ $feat_game == true ]] || return 1
  local js
  if [[ -n ${SLEDGE_ACTIVEWINDOW_JSON:-} ]]; then js=$SLEDGE_ACTIVEWINDOW_JSON
  else js=$(hyprctl activewindow -j 2>/dev/null); fi
  [[ -n $js ]] || return 1
  local fs cls
  fs=$(jq -r '.fullscreen // 0' <<<"$js" 2>/dev/null)
  cls=$(jq -r '.class // ""' <<<"$js" 2>/dev/null)
  if [[ $fs =~ ^[0-9]+$ ]] && (( fs != 0 )); then echo "fullscreen"; return 0; fi
  local a
  for a in "${game_apps[@]}"; do
    [[ -n $a ]] || continue
    if [[ ${cls,,} == *"${a,,}"* ]]; then echo "$cls"; return 0; fi
  done
  return 1
}

# eligible themes: playlist (if on and non-empty) and day/night mode (if on)
eligible_themes() {
  local -a all; mapfile -t all < <(list_themes)
  local -a out=()
  local t p ok
  for t in "${all[@]}"; do
    if [[ $feat_playlist == true && ${#playlist[@]} -gt 0 ]]; then
      ok=0; for p in "${playlist[@]}"; do [[ $p == "$t" ]] && ok=1; done
      (( ok )) || continue
    fi
    out+=("$t")
  done
  printf '%s\n' "${out[@]}"
}

pick_next_theme() {
  local -a themes; mapfile -t themes < <(eligible_themes)
  (( ${#themes[@]} > 0 )) || return 1
  local cur; cur=$(current_theme)
  if (( ${#themes[@]} == 1 )); then echo "${themes[0]}"; return; fi
  local idx=-1 i
  for i in "${!themes[@]}"; do [[ ${themes[$i]} == "$cur" ]] && idx=$i; done
  if [[ $theme_order == random ]]; then
    local next tries=0
    while :; do
      next=${themes[RANDOM % ${#themes[@]}]}
      [[ $next != "$cur" ]] && break
      (( ++tries > 50 )) && break
    done
    echo "$next"
  elif (( idx == -1 )); then
    # current theme not in the list: pick the first one after it alphabetically
    local next=${themes[0]}
    for i in "${!themes[@]}"; do [[ ${themes[$i]} > $cur ]] && { next=${themes[$i]}; break; }; done
    echo "$next"
  else
    echo "${themes[(idx + 1) % ${#themes[@]}]}"
  fi
}

next_bg_path() {
  local -a bgs; mapfile -t bgs < <(theme_backgrounds)
  (( ${#bgs[@]} > 0 )) || return 1
  local cur; cur=$(current_bg_path)
  local idx=-1 i
  for i in "${!bgs[@]}"; do [[ $(readlink -f "${bgs[$i]}") == "$cur" ]] && idx=$i; done
  echo "${bgs[(idx + 1) % ${#bgs[@]}]}"
}

# The upcoming theme is chosen once and kept in the state file, so the panel
# preview and the real rotation agree and random order doesn't re-roll on
# every status refresh. It is re-chosen after it is applied, when the current
# theme changes, or when the order or playlist changes.
theme_choice_key() {
  local pl=""
  [[ $feat_playlist == true ]] && pl=$(printf '%s,' "${playlist[@]}")
  echo "$theme_order|$feat_playlist|$pl|$(current_theme)"
}
theme_is_eligible() {
  local t
  while read -r t; do [[ $t == "$1" ]] && return 0; done < <(eligible_themes)
  return 1
}
save_next_theme() {
  # Persist only the upcoming-theme choice, leaving the tick's own markers alone.
  [[ -f $STATE ]] || return 0
  write_state_file
}
ensure_next_theme() {
  local key; key=$(theme_choice_key)
  if [[ -n $nextTheme && $nextThemeKey == "$key" && $nextTheme != "$(current_theme)" ]] && theme_is_eligible "$nextTheme"; then
    return 0
  fi
  nextTheme=$(pick_next_theme 2>/dev/null) || nextTheme=""
  nextThemeKey=$key
}
# Apply the stored upcoming theme (choosing one first if needed), then choose the following one.
apply_next_theme() {
  ensure_next_theme
  [[ -n $nextTheme ]] || return 1
  local n=$nextTheme cur; cur=$(current_theme)
  set_theme "$n" "$theme_order"
  log "theme change: $cur -> $(current_theme)"
  nextTheme=""
  ensure_next_theme
}

# ---- history --------------------------------------------------------------
push_history() {
  [[ $feat_history == true ]] || return 0
  printf '%s\t%s\t%s\n' "$now" "$(current_theme)" "$(current_bg_path)" >>"$HIST"
  tail -n 20 "$HIST" >"$HIST.tmp" && mv "$HIST.tmp" "$HIST"
}

# ---- actions --------------------------------------------------------------
set_theme() {
  local why=${2:-}
  [[ -n $1 && $1 != "$(current_theme)" ]] || return 0
  push_history
  omarchy theme set "$1" >/dev/null 2>&1
  log "theme: -> $1${why:+ ($why)}"
}

set_bg() {
  [[ -f $1 ]] || return 1
  push_history
  omarchy-theme-bg-set "$1" >/dev/null 2>&1
  log "background: -> $(basename "$1") (theme $(current_theme))${2:+ ($2)}"
}

next_theme() { apply_next_theme; }

next_bg() { local n; n=$(next_bg_path) && set_bg "$n"; }

prev_entry() {
  # $1 = bg | theme : newest history entry whose background (or theme) differs
  [[ -s $HIST ]] || return 1
  local cur_bg cur_theme line ts t b
  cur_bg=$(current_bg_path); cur_theme=$(current_theme)
  local -a lines; mapfile -t lines <"$HIST"
  local i
  for (( i = ${#lines[@]} - 1; i >= 0; i-- )); do
    IFS=$'\t' read -r ts t b <<<"${lines[$i]}"
    if [[ $1 == theme ]]; then [[ $t != "$cur_theme" ]] && { echo "$i|$t|$b"; return 0; }
    else [[ $(readlink -f "$b" 2>/dev/null) != "$cur_bg" || $t != "$cur_theme" ]] && { echo "$i|$t|$b"; return 0; }
    fi
  done
  return 1
}

go_prev() {
  local e; e=$(prev_entry "$1") || { log "previous $1: no history"; return 1; }
  local i t b; IFS='|' read -r i t b <<<"$e"
  if [[ $t != "$(current_theme)" ]]; then
    omarchy theme set "$t" >/dev/null 2>&1
  fi
  [[ -f $b ]] && omarchy-theme-bg-set "$b" >/dev/null 2>&1
  head -n "$i" "$HIST" >"$HIST.tmp" && mv "$HIST.tmp" "$HIST"
  log "previous $1: -> $t / $(basename "$b")"
}

# ---- theme info cache -------------------------------------------------------
# One line per theme: name<TAB>mode<TAB>preview. Rebuilt when a theme folder is
# added/removed/changed, otherwise reused, so status doesn't rescan every theme.
CACHE="$STATE_DIR/themes.cache"
TAB=$'\t'
themes_cache_fresh() {
  [[ -s $CACHE ]] || return 1
  local d
  for d in "$HOME/.config/omarchy/themes" "$OMARCHY_PATH/themes"; do
    [[ -d $d && $d -nt $CACHE ]] && return 1
    # a theme folder changed (preview added/removed) — globbing avoids spawning anything
    for d in "$d"/*/; do
      [[ $d -nt $CACHE ]] && return 1
    done
  done
  return 0
}
build_themes_cache() {
  local t
  : >"$CACHE.tmp"
  while read -r t; do
    [[ -n $t ]] || continue
    printf '%s\t%s\t%s\n' "$t" "$(theme_mode "$t")" "$(theme_preview "$t")" >>"$CACHE.tmp"
  done < <(list_themes)
  mv "$CACHE.tmp" "$CACHE"
}
ensure_themes_cache() { themes_cache_fresh || build_themes_cache; }
cached_preview() {
  local p=""
  [[ -s $CACHE ]] && p=$(awk -F'\t' -v t="$1" '$1 == t { print $3; exit }' "$CACHE" 2>/dev/null)
  if [[ -n $p ]]; then echo "$p"; else theme_preview "$1"; fi
}

# ---- newly installed themes ------------------------------------------------
# Remember every installed theme, including ones the user switched off, so only
# themes installed since the previous check are added to a custom playlist.
# Kept outside shell.json because the panel saves its whole settings entry.
KNOWN_THEMES="$STATE_DIR/known-themes.json"
themes_synced=false

sync_new_themes() {
  [[ $themes_synced == false ]] || return 0
  themes_synced=true
  [[ -f $CONFIG ]] || return 0
  local work
  work=$(mktemp -d "$STATE_DIR/.theme-sync.XXXXXX") || return 0
  _sync_new_themes "$work"
  rm -rf "$work"
  return 0
}

_sync_new_themes() {
  local work=$1 initial=false attempt target tmpcfg shown updated ipc_result use_shell
  local live=false
  # A failed or empty listing must not erase the remembered set, or previously
  # disabled themes would later be treated as new and switched back on.
  ( set -o pipefail; list_themes ) >"$work/installed.txt" || return 0
  [[ -s $work/installed.txt ]] || return 0
  jq -Rsc 'split("\n") | map(select(length > 0)) | unique' "$work/installed.txt" >"$work/installed.json" || return 0

  if [[ -e $KNOWN_THEMES ]]; then
    if ! jq -e 'type == "array" and all(.[]; type == "string")' "$KNOWN_THEMES" >/dev/null 2>&1; then
      log "could not read known themes; leaving playlist unchanged"
      return 0
    fi
    cp "$KNOWN_THEMES" "$work/known.json" || return 0
  else
    # First run: keep all existing on/off choices.
    initial=true
    cp "$work/installed.json" "$work/known.json" || return 0
  fi

  if [[ $initial == false ]] && jq -e --slurpfile installed "$work/installed.json" '. == $installed[0]' "$work/known.json" >/dev/null 2>&1; then
    return 0
  fi

  if [[ $CONFIG == "$HOME/.config/omarchy/shell.json" && "${SLEDGE_NO_UI:-0}" != 1 ]] && command -v omarchy-shell >/dev/null 2>&1; then
    live=true
  fi

  cat >"$work/update.jq" <<'JQ'
  [
    ((.bar | if type == "object" then .layout else null end) as $layout
      | if ($layout | type) == "object" then
          ($layout | keys_unsorted[]) as $section
          | $layout[$section] as $items
          | if ($items | type) == "array" then
              (range(0; $items | length)) as $i
              | $items[$i] as $e
              | select(($e | type) == "object" and $e.id == $id)
              | ["bar", "layout", $section, $i]
            else empty end
        else empty end),
    (.plugins as $ps
      | if ($ps | type) == "array" then
          (range(0; $ps | length)) as $i
          | $ps[$i] as $e
          | select(($e | type) == "object" and $e.id == $id)
          | ["plugins", $i]
        else empty end)
  ][0] as $path
  | if $path == null then error("Showdown settings not found") else . end
  | getpath($path) as $entry
  | (if $entry.playlist == null then [] else $entry.playlist end) as $pl
  | if ($pl | type) != "array" then error("playlist is not an array") else . end
  | ($installed[0] - $known[0]) as $new
  | (if ($pl | length) > 0
     then [$new[] as $t | select(($pl | index($t)) == null) | $t]
     else [] end) as $add
  | {
      added: $add,
      playlist: ($pl + $add),
      config: (if ($add | length) > 0 then setpath($path + ["playlist"]; $pl + $add) else . end)
    }
JQ

  for attempt in 1 2 3; do
    cp "$CONFIG" "$work/before.json" || return 0
    if ! jq -e -s 'length == 1 and (.[0] | type) == "object"' "$work/before.json" >/dev/null 2>&1; then
      log "could not read shell.json; will retry checking for new themes"
      return 0
    fi
    cp "$work/before.json" "$work/source.json" || return 0
    use_shell=false

    jq -c --arg id "$ID" --slurpfile installed "$work/installed.json" --slurpfile known "$work/known.json" \
      -f "$work/update.jq" "$work/source.json" >"$work/result.json" 2>/dev/null || {
        log "could not update theme playlist; will retry checking for new themes"
        return 0
      }

    if [[ $live == true ]] && jq -e '(.added | length) > 0' "$work/result.json" >/dev/null; then
      shown=$(timeout 3 omarchy-shell shell listShellConfig 2>/dev/null) || shown=""
      if [[ -n $shown ]] && jq -e --arg id "$ID" --slurpfile installed "$work/installed.json" --slurpfile known "$work/known.json" \
           -f "$work/update.jq" <<<"$shown" >/dev/null 2>&1; then
        printf '%s\n' "$shown" >"$work/source.json"
        jq -c --arg id "$ID" --slurpfile installed "$work/installed.json" --slurpfile known "$work/known.json" \
          -f "$work/update.jq" "$work/source.json" >"$work/result.json" || return 0
        use_shell=true
      fi
    fi

    if jq -e '(.added | length) > 0' "$work/result.json" >/dev/null; then
      cp -p "$CONFIG" "$STATE_DIR/shell.json.before-new-themes" || return 0
      jq '.config' "$work/result.json" >"$work/next.json" || return 0
      jq -e 'type == "object"' "$work/next.json" >/dev/null 2>&1 || return 0
      cmp -s "$work/before.json" "$CONFIG" || continue

      if [[ $use_shell == true ]]; then
        # The running shell compares its current configuration before saving,
        # updating the panel immediately and preserving theme-specific layouts.
        # Save through the official bar CLI so the running shell and panel
        # pick up the new playlist immediately.
        updated=$(jq -c '.playlist' "$work/result.json") || return 0
        if ! timeout 10 omarchy bar set "$ID" playlist "$updated" --json >/dev/null 2>&1; then
          log "could not save new themes through the shell; will retry"
          return 0
        fi
      else
        target=$(readlink -f "$CONFIG" 2>/dev/null) || return 0
        [[ -n $target ]] || return 0
        tmpcfg=$(mktemp "$target.XXXXXX") || return 0
        if ! cp -p "$target" "$tmpcfg" || ! cat "$work/next.json" >"$tmpcfg"; then
          rm -f "$tmpcfg"; return 0
        fi
        if ! cmp -s "$work/before.json" "$CONFIG"; then
          rm -f "$tmpcfg"; continue
        fi
        if ! mv -f "$tmpcfg" "$target"; then
          rm -f "$tmpcfg"; return 0
        fi
        if [[ $live == true ]]; then
          timeout 3 omarchy-shell shell reloadConfig >/dev/null 2>&1 || true
        fi
      fi
      mapfile -t playlist < <(jq -r '.playlist[]' "$work/result.json")
      log "new themes added to playlist: $(jq -r '.added | join(", ")' "$work/result.json")"
    elif [[ $use_shell == true ]]; then
      mapfile -t playlist < <(jq -r '.playlist[]' "$work/result.json")
    fi

    if ! cp "$work/installed.json" "$work/save.json" || ! mv -f "$work/save.json" "$KNOWN_THEMES"; then
      log "could not save known themes"
    fi
    return 0
  done
  log "shell.json kept changing; will retry checking for new themes"
  return 0
}

# ---- status ---------------------------------------------------------------

deal_status_json() {
  deal_load
  local slot=""; [[ $feat_deal == true ]] && slot=$(deal_current_slot)
  ensure_themes_cache
  [[ -s $CACHE ]] || : >"$CACHE"
  jq -c --arg slot "$slot" --rawfile cache "$CACHE" '
    . as $d
    | ($cache | split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: (.[2] // "")}) | from_entries) as $prev
    | ($d.discarded // []) as $disc
    | ($d.slots // []) as $slots
    | (($d.locked // false) == true) as $locked
    | { dealDay: ($d.dealDay // ""), locked: $locked, redealUsed: (($d.redealUsed // false) == true),
        appliedSlot: ($d.appliedSlot // ""), pendingSlot: ($d.pendingSlot // ""), autoKept: (($d.autoKept // false) == true),
        currentSlot: $slot, slots: $slots,
        cards: [ ($d.cards // []) | to_entries[]
                 | select((.key as $k | $disc | index($k)) == null)
                 | select(($locked and ($slots | length) > 0 and ((.value as $v | $slots | index($v)) == null)) | not)
                 | . as $e
                 | { index: $e.key, id: $e.value, preview: ($prev[$e.value] // ""), discarded: false,
                     slot: (if $locked and (($e.value as $v | $slots | index($v)) != null) and (($e.value as $v | $slots | index($v)) < 3)
                            then ["morning", "afternoon", "night"][$e.value as $v | $slots | index($v)] else "" end) } ] }
  ' "$DEAL"
}

write_status() {
  sync_new_themes
  local hold=${1:-}
  local cur_theme cur_bg; cur_theme=$(current_theme); cur_bg=$(current_bg_path)
  local nb=""; nb=$(next_bg_path 2>/dev/null)
  local before="$nextTheme|$nextThemeKey"
  ensure_next_theme
  [[ "$nextTheme|$nextThemeKey" == "$before" ]] || save_next_theme
  local nt=$nextTheme
  local eff_theme=$theme_secs eff_bg=$bg_secs
  local themes_json
  ensure_themes_cache
  local pl=""
  if [[ $feat_playlist == true && ${#playlist[@]} -gt 0 ]]; then pl=$(printf '%s\n' "${playlist[@]}"); fi
  themes_json=$(jq -Rcn --arg pl "$pl" '
    ($pl | split("\n") | map(select(length > 0))) as $p
    | [ inputs | select(length > 0) | split("\t")
        | {id: .[0], mode: .[1], preview: (.[2] // ""), included: (($p | length) == 0 or (.[0] as $themeId | any($p[]; . == $themeId)))} ]' "$CACHE")
  local bgs_json
  bgs_json=$(theme_backgrounds | jq -R . | jq -cs .)
  local hist_n=0; [[ -s $HIST ]] && hist_n=$(wc -l <"$HIST")
  local game_reason=""; game_reason=$(game_hold_reason || true)
  jq -n \
    --arg ti "$theme_interval" --arg bi "$bg_interval" --arg to "$theme_order" \
    --argjson paused "$paused" --argjson pinned "$pinned" \
    --argjson fPlaylist "$feat_playlist" --argjson fGame "$feat_game" \
    --argjson fHistory "$feat_history" --argjson fThumbs "$feat_thumbs" \
    --arg theme "$cur_theme" --arg bg "$cur_bg" --arg curPreview "$(cached_preview "$cur_theme")" \
    --arg nextBg "$nb" --arg nextTheme "$nt" --arg nextThemePreview "$( [[ -n $nt ]] && cached_preview "$nt")" \
    --arg hold "$hold" --arg gameReason "$game_reason" \
    --argjson now "$now" --argjson lb "$lastBg" --argjson lt "$lastTheme" \
    --argjson ts "$eff_theme" --argjson bs "$eff_bg" --argjson histN "$hist_n" \
    --argjson themes "${themes_json:-[]}" --argjson bgs "${bgs_json:-[]}" \
    --argjson fDeal "$feat_deal" --argjson deal "$(deal_status_json)" \
    --arg sm "$slot_morning" --arg sa "$slot_afternoon" --arg sn "$slot_night" \
    '{themeInterval:$ti, backgroundInterval:$bi, themeOrder:$to, paused:$paused, pinned:$pinned,
      features:{playlist:$fPlaylist, gameMode:$fGame, history:$fHistory, thumbnails:$fThumbs, dailyDeal:$fDeal},
      dailyDeal:($deal + {morning:$sm, afternoon:$sa, night:$sn}),
      theme:$theme, background:$bg, currentThemePreview:$curPreview,
      nextBackground:$nextBg, nextTheme:$nextTheme, nextThemePreview:$nextThemePreview,
      hold:$hold, gameReason:$gameReason,
      historyCount:$histN, themes:$themes, backgrounds:$bgs,
      nextThemeIn: (if $ts == 0 then null else ([$lt + $ts - $now, 0] | max) end),
      nextBackgroundIn: (if $bs == 0 then null else ([$lb + $bs - $now, 0] | max) end)}' \
    >"$STATUS.tmp" && mv "$STATUS.tmp" "$STATUS.tmp2" && cp "$STATUS.tmp2" "$STATUS" && rm -f "$STATUS.tmp2"
  cat "$STATUS"
}


# ---- Daily Deal -----------------------------------------------------------
DEAL="$STATE_DIR/daily-deal.json"

deal_day() {
  # The deal day starts at 05:00 local time.
  local h; h=$(date -d "@$now" +%H)
  if (( 10#$h < 5 )); then date -d "@$(( now - 86400 ))" +%F; else date -d "@$now" +%F; fi
}

deal_load() {
  [[ -s $DEAL ]] || echo '{}' >"$DEAL"
  jq -e . "$DEAL" >/dev/null 2>&1 || echo '{}' >"$DEAL"
  deal_migrate_names
}
deal_migrate_names() {
  # Older state used "evening" for the middle slot; rename to "afternoon".
  if jq -e '(.appliedSlot == "evening") or (.pendingSlot == "evening")' "$DEAL" >/dev/null 2>&1; then
    deal_set 'if .appliedSlot == "evening" then .appliedSlot = "afternoon" else . end
              | if .pendingSlot == "evening" then .pendingSlot = "afternoon" else . end'
  fi
}
deal_get() { jq -r "$1" "$DEAL" 2>/dev/null; }
deal_set() { jq "$@" "$DEAL" >"$DEAL.tmp" && mv "$DEAL.tmp" "$DEAL"; }

deal_pool() {
  local -a all; mapfile -t all < <(list_themes)
  local t p ok
  if [[ $feat_playlist == true && ${#playlist[@]} -gt 0 ]]; then
    for t in "${all[@]}"; do
      ok=0; for p in "${playlist[@]}"; do [[ $p == "$t" ]] && ok=1; done
      (( ok )) && echo "$t"
    done
  else
    printf '%s\n' "${all[@]}"
  fi
}

deal_new() {
  # $1 = keep redeal flag? "redeal" marks redeal used
  local day; day=$(deal_day)
  local -a pool; mapfile -t pool < <(deal_pool | sed '/^$/d')
  (( ${#pool[@]} > 0 )) || { log "daily deal: no themes to deal"; return 1; }
  local prev; prev=$(deal_get '(.slots // []) | join(" ")')
  local -a fresh=() avoid=()
  local t
  for t in "${pool[@]}"; do
    if [[ " $prev " == *" $t "* ]]; then avoid+=("$t"); else fresh+=("$t"); fi
  done
  # shuffle
  local -a shuffled=()
  mapfile -t fresh < <(printf '%s\n' "${fresh[@]}" | sed '/^$/d' | shuf)
  mapfile -t avoid < <(printf '%s\n' "${avoid[@]}" | sed '/^$/d' | shuf)
  shuffled=("${fresh[@]}" "${avoid[@]}")
  local -a cards=("${shuffled[@]:0:5}")
  local redeal=false
  [[ ${1:-} == redeal ]] && redeal=true
  local prevSlots; prevSlots=$(deal_get '(.slots // []) | tojson'); [[ $prevSlots == null || -z $prevSlots ]] && prevSlots='[]'
  jq -n --arg day "$day" --argjson cards "$(printf '%s\n' "${cards[@]}" | jq -R . | jq -cs .)" \
    --argjson redeal "$redeal" --argjson prev "$prevSlots" \
    '{dealDay:$day, cards:$cards, discarded:[], slots:[], locked:false, redealUsed:$redeal, appliedSlot:"", pendingSlot:"", prevSlots:$prev, announced:false}' >"$DEAL"
  log "daily deal $day: ${cards[*]}"
}

# Open the panel once per new, unpicked deal and send one short notification.
deal_announce() {
  [[ $(deal_get '.locked') == true ]] && return 0
  [[ $(deal_get '(.cards // []) | length') -gt 0 ]] || return 0
  [[ $(deal_get '.announced // false') == true ]] && return 0
  deal_set '.announced = true'
  log "daily deal: announced (panel summoned once)"
  [[ ${SLEDGE_NO_UI:-0} == 1 ]] && return 0
  omarchy-shell -q shell summon "$ID" '{}' >/dev/null 2>&1 || true
  notify-send -a "Showdown" "Daily Deal" "Your Daily Deal is ready — discard 2" >/dev/null 2>&1 || true
}

deal_lock_if_ready() {
  [[ $(deal_get '.locked') == true ]] && return 0
  local nd; nd=$(deal_get '.discarded | length')
  if (( nd >= 2 )); then
    deal_set '(.discarded // []) as $d | .slots = [.cards | to_entries[] | select(.key as $k | ($d | index($k)) == null) | .value][0:3] | .locked = true'
    log "daily deal: locked $(deal_get '.slots | join(" ")')"
  fi
}

deal_discard() {
  local i=${1:-}
  [[ $i =~ ^[0-9]+$ ]] || return 1
  deal_load
  [[ $(deal_get '.locked') == true ]] && { echo "already locked"; return 1; }
  local n; n=$(deal_get '.cards | length')
  (( i < n )) || return 1
  # Discard is final (no undo). Ignore a card that is already discarded.
  [[ " $(deal_get '.discarded | join(" ")') " == *" $i "* ]] && return 1
  local nd; nd=$(deal_get '.discarded | length')
  (( nd < 2 )) || return 1
  deal_set --argjson i "$i" '.discarded += [$i]'
  deal_lock_if_ready
}

deal_current_slot() {
  # prints morning|afternoon|night based on local time and slot times
  local hm; hm=$(date -d "@$now" +%H:%M)
  local m=$slot_morning a=$slot_afternoon n=$slot_night
  # Slots must be in order Morning < Afternoon < Night; otherwise use defaults.
  if [[ ! ( $m < $a && $a < $n ) ]]; then m="06:00"; a="17:00"; n="21:00"; fi
  if [[ $hm < $m ]]; then echo night
  elif [[ $hm < $a ]]; then echo morning
  elif [[ $hm < $n ]]; then echo afternoon
  else echo night; fi
}

slot_theme() {
  case "$1" in
    morning) deal_get '.slots[0] // empty' ;;
    afternoon|evening) deal_get '.slots[1] // empty' ;;
    night) deal_get '.slots[2] // empty' ;;
  esac
}

# Called from tick (and commands). $1 = blocked? "blocked" if paused/pinned/game.
daily_deal_tick() {
  [[ $feat_deal == true ]] || return 0
  deal_load
  local day; day=$(deal_day)
  if [[ $(deal_get '.dealDay // empty') != "$day" ]]; then
    deal_new
  fi
  # Never pick for the user: an unpicked deal just waits, and no slot theme is applied.
  if [[ $(deal_get '.locked') != true ]]; then
    deal_announce
    return 0
  fi
  local slot; slot=$(deal_current_slot)
  local want; want=$(slot_theme "$slot")
  [[ -n $want ]] || return 0
  if [[ $(deal_get '.appliedSlot // empty') == "$slot" && $(deal_get '.dealDay') == "$day" && -z $(deal_get '.pendingSlot // empty') ]]; then
    return 0
  fi
  if [[ ${1:-} == blocked ]]; then
    deal_set --arg s "$slot" '.pendingSlot=$s'
    return 0
  fi
  if [[ $want != "$(current_theme)" ]]; then
    set_theme "$want" "daily deal $slot"
    lastTheme=$now; lastBg=$now
  fi
  deal_set --arg s "$slot" '.appliedSlot=$s | .pendingSlot=""'
  log "daily deal: $slot slot -> $want"
}

# ---- main -----------------------------------------------------------------
cmd=${1:-tick}

exec 9>"$LOCK"
if [[ $cmd == tick ]]; then
  flock -w 10 9 || exit 0
elif [[ $cmd == status ]]; then
  # Status is read-only-ish; don't wait long behind a tick.
  flock -w 3 9 || { cat "$STATUS" 2>/dev/null; exit 0; }
else
  # Interactive commands: wait briefly for the lock rather than up to 30 s.
  flock -w 5 9 || exit 1
fi

load_state

case "$cmd" in
  tick|status|next-theme|eligible|deal|redeal) sync_new_themes ;;
esac

case "$cmd" in
  tick)
    (( lastBg == 0 )) && lastBg=$now
    (( lastTheme == 0 )) && lastTheme=$now
    (( lastBg > now + 60 )) && lastBg=$now
    (( lastTheme > now + 60 )) && lastTheme=$now

    if [[ -n $themeIntervalSeen && $themeIntervalSeen != "$theme_interval" ]]; then
      log "theme interval: $themeIntervalSeen -> $theme_interval"; lastTheme=$now
    fi
    if [[ -n $bgIntervalSeen && $bgIntervalSeen != "$bg_interval" ]]; then
      log "background interval: $bgIntervalSeen -> $bg_interval"; lastBg=$now
    fi

    # Manual changes (theme switcher, wallpaper picker, keybinds) restart the
    # matching timer so the rotator never fights a manual pick.
    cur_bg_now=$(current_bg_path); cur_theme_now=$(current_theme)
    if [[ -n $seenTheme && $cur_theme_now != "$seenTheme" ]]; then
      log "manual theme change noticed: $seenTheme -> $cur_theme_now"; lastTheme=$now; lastBg=$now
    elif [[ -n $seenBg && $cur_bg_now != "$seenBg" ]]; then
      log "manual background change noticed"; lastBg=$now
    fi

    hold=""
    if [[ $paused == true ]]; then
      daily_deal_tick blocked
      hold="paused"; lastBg=$now; lastTheme=$now; wasPaused=true
      save_state; write_status "$hold" >/dev/null; exit 0
    fi
    if [[ $wasPaused == true ]]; then log "resumed"; lastBg=$now; lastTheme=$now; wasPaused=false; fi

    if [[ $pinned == true ]]; then
      daily_deal_tick blocked
      hold="pinned"; lastBg=$now; lastTheme=$now; wasPinned=true
      save_state; write_status "$hold" >/dev/null; exit 0
    fi
    if [[ $wasPinned == true ]]; then log "unpinned"; lastBg=$now; lastTheme=$now; fi

    if reason=$(game_hold_reason); then
      daily_deal_tick blocked
      hold="game:$reason"; lastBg=$now; lastTheme=$now
      save_state; write_status "$hold" >/dev/null; exit 0
    fi

    if [[ $feat_deal == true ]]; then
      daily_deal_tick
    elif (( theme_secs > 0 && now - lastTheme >= theme_secs )); then
      next_theme
      lastTheme=$now
      lastBg=$now
    fi

    if (( bg_secs > 0 && now - lastBg >= bg_secs )); then
      next_bg
      lastBg=$now
    fi
    save_state
    write_status "$hold" >/dev/null
    ;;
  next-theme)
    next_theme; lastTheme=$now; lastBg=$now; save_state; write_status >/dev/null ;;
  next-bg)
    next_bg; lastBg=$now; save_state; write_status >/dev/null ;;
  prev-theme)
    go_prev theme; lastTheme=$now; lastBg=$now; save_state; write_status >/dev/null ;;
  prev-bg)
    go_prev bg; lastBg=$now; save_state; write_status >/dev/null ;;
  set-bg)
    set_bg "${2:-}" manual; lastBg=$now; save_state; write_status >/dev/null ;;
  pin|unpin|toggle-pin)
    log "$cmd (use the panel pin button; pinned lives in shell.json)" ;;
  reset)
    lastBg=$now; lastTheme=$now; save_state ;;
  status)
    h=""
    [[ $paused == true ]] && h="paused"
    [[ -z $h && $pinned == true ]] && h="pinned"
    if [[ -z $h ]] && r=$(game_hold_reason); then h="game:$r"; fi
    write_status "$h" ;;
  deal)
    deal_load
    if [[ ${2:-} == force ]]; then deal_new; else
      [[ $(deal_get '.dealDay // empty') == "$(deal_day)" ]] || deal_new
    fi
    deal_status_json ;;
  discard)
    deal_discard "${2:-}" || true
    if [[ $(deal_get '.locked') == true ]]; then
      if [[ $paused == true || $pinned == true ]] || game_hold_reason >/dev/null; then daily_deal_tick blocked; else daily_deal_tick; fi
      save_state
    fi
    deal_status_json ;;
  redeal)
    deal_load
    # Unlimited re-deals.
    deal_new redeal; deal_set '.announced = true'; deal_status_json ;;
  apply-slot)
    daily_deal_tick; save_state; deal_status_json ;;
  deal-status)
    deal_status_json ;;
  modes)
    for t in $(list_themes); do echo "$t $(theme_mode "$t")"; done ;;
  eligible)
    eligible_themes ;;
  *)
    echo "usage: $0 tick|status|next-theme|next-bg|prev-theme|prev-bg|set-bg <path>|modes|eligible" >&2
    exit 2 ;;
esac

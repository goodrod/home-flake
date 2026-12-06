# timer - countdowns, clock-time alarms and stopwatches.
#
#   timer                 fuzzel prompt: type a spec to start one, or pick a
#                         running one to cancel/stop it
#   timer add SPEC [LABEL...]
#   timer cancel ID       cancel a countdown/alarm, or stop a stopwatch
#   timer fire ID         run by the systemd timer when one is due
#   timer list            the state file, for scripting
#
# SPEC: 25m, 1h30m, 90s, 2h, a bare number (minutes), 14:30 (next time the
# clock reads that), or sw / stopwatch.
#
# Running timers live in $XDG_RUNTIME_DIR/timers.json, which the Quickshell
# bar watches. Each countdown/alarm is a transient systemd user timer on
# wall-clock time (OnCalendar), not OnActiveSec: monotonic time stops during
# suspend, so a 25m timer would otherwise ring late after the lid was closed.

runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
state="$runtime/timers.json"
lock="$runtime/timers.lock"
sound="@sound@"

[ -s "$state" ] || echo '[]' > "$state"

# Written in place rather than via mv: the bar watches the file itself, and a
# rename would leave its watch on the old inode.
update_state() {
  local new
  exec 9>"$lock"
  flock 9
  new=$(jq -c "$@" "$state")
  printf '%s\n' "$new" > "$state"
  exec 9>&-
}

fmt_secs() {
  local s=$1
  [ "$s" -lt 0 ] && s=0
  if [ "$s" -ge 3600 ]; then
    printf '%d:%02d:%02d' $((s / 3600)) $((s % 3600 / 60)) $((s % 60))
  else
    printf '%d:%02d' $((s / 60)) $((s % 60))
  fi
}

notify() {
  # Plain notify-send from PATH, so the notif-focus wrapper stays in front.
  notify-send -a Timer "$@" || true
}

add() {
  local spec=${1:-} label now end kind id
  shift || true
  label="$*"
  now=$(date +%s)

  if [[ $spec == sw || $spec == stopwatch ]]; then
    kind=stopwatch
    end=null
  elif [[ $spec =~ ^([0-9]{1,2}):([0-9]{2})$ ]]; then
    kind=alarm
    end=$(date -d "$spec" +%s) || { notify "Timer" "Not a time: $spec"; exit 1; }
    [ "$end" -le "$now" ] && end=$(date -d "tomorrow $spec" +%s)
  elif [[ $spec =~ ^[0-9]+$ ]]; then
    kind=countdown
    end=$((now + 10#$spec * 60))
  elif [[ -n $spec && $spec =~ ^(([0-9]+)h)?(([0-9]+)m)?(([0-9]+)s)?$ ]]; then
    kind=countdown
    end=$((now + 10#${BASH_REMATCH[2]:-0} * 3600 + 10#${BASH_REMATCH[4]:-0} * 60 + 10#${BASH_REMATCH[6]:-0}))
  else
    notify "Timer" "Didn't understand \"$spec\". Try 25m, 1h30m, 14:30 or sw."
    exit 1
  fi

  if [ "$kind" != stopwatch ] && [ "$end" -le "$now" ]; then
    notify "Timer" "\"$spec\" is zero length"
    exit 1
  fi

  id="t${now}$RANDOM"
  if [ -z "$label" ]; then
    case $kind in
      stopwatch) label="Stopwatch" ;;
      alarm) label="Alarm $spec" ;;
      *) label="Timer $spec" ;;
    esac
  fi

  if [ "$kind" != stopwatch ]; then
    # PATH is forwarded so the unit finds the same notify-send wrapper.
    systemd-run --user --quiet --collect \
      --unit="timer-$id" \
      --description="Timer: $label" \
      --on-calendar="$(date -d "@$end" '+%Y-%m-%d %H:%M:%S')" \
      --timer-property=AccuracySec=1s \
      --setenv=PATH="$PATH" \
      "$self" fire "$id"
  fi

  update_state --arg id "$id" --arg kind "$kind" --arg label "$label" \
    --argjson start "$now" --argjson end "$end" \
    '. + [{id: $id, kind: $kind, label: $label, start: $start, end: $end}]'
}

fire() {
  local id=$1 entry label kind start
  entry=$(jq -c --arg id "$id" '.[] | select(.id == $id)' "$state")
  [ -n "$entry" ] || exit 0
  label=$(jq -r .label <<<"$entry")
  kind=$(jq -r .kind <<<"$entry")
  start=$(jq -r .start <<<"$entry")
  update_state --arg id "$id" 'map(select(.id != $id))'

  if [ "$kind" = alarm ]; then
    notify -u critical "󰀠  $label" "It's $(date +%H:%M)"
  else
    notify -u critical "󰔛  $label" "Done after $(fmt_secs $(($(date +%s) - start)))"
  fi
  pw-play "$sound" 2>/dev/null || true
}

cancel() {
  local id=$1 entry label kind start
  entry=$(jq -c --arg id "$id" '.[] | select(.id == $id)' "$state")
  [ -n "$entry" ] || exit 0
  label=$(jq -r .label <<<"$entry")
  kind=$(jq -r .kind <<<"$entry")
  start=$(jq -r .start <<<"$entry")

  systemctl --user stop "timer-$id.timer" 2>/dev/null || true
  update_state --arg id "$id" 'map(select(.id != $id))'

  if [ "$kind" = stopwatch ]; then
    notify "󰔛  $label" "Stopped at $(fmt_secs $(($(date +%s) - start)))"
  else
    notify "󰔛  $label" "Cancelled"
  fi
}

menu() {
  local now lines=() ids=() header choice i id kind label start end
  now=$(date +%s)

  # Entries whose unit is gone (e.g. the clock jumped past them while the
  # machine was off) would otherwise sit at 0:00 forever.
  update_state --argjson now "$now" 'map(select(.end == null or .end > $now - 5))'

  while IFS=$'\t' read -r id kind label start end; do
    case $kind in
      stopwatch) lines+=("■  Stop  $label  ($(fmt_secs $((now - start))))") ;;
      alarm) lines+=("✕  Cancel  $label  (at $(date -d "@$end" +%H:%M))") ;;
      *) lines+=("✕  Cancel  $label  ($(fmt_secs $((end - now))) left)") ;;
    esac
    ids+=("$id")
  done < <(jq -r '.[] | [.id, .kind, .label, .start, (.end // 0)] | @tsv' "$state")

  # A non-action first row, so Enter on an empty prompt can't cancel anything.
  header="   Running timers - pick one to stop it"
  choice=$(
    {
      [ ${#lines[@]} -gt 0 ] && printf '%s\n' "$header" "${lines[@]}"
      true
    } | fuzzel --dmenu --match-mode=exact \
          --prompt="󰔛  " \
          --placeholder="25m tea  ·  1h30m  ·  14:30 meeting  ·  sw" \
          --lines=20 --minimal-lines
  ) || exit 0

  [ -n "$choice" ] && [ "$choice" != "$header" ] || exit 0
  for i in "${!lines[@]}"; do
    if [ "${lines[$i]}" = "$choice" ]; then
      cancel "${ids[$i]}"
      return
    fi
  done
  local words
  read -ra words <<<"$choice"
  add "${words[@]}"
}

self=$(readlink -f "$0")
cmd=${1:-menu}
shift || true
case $cmd in
  menu) menu ;;
  add) add "$@" ;;
  cancel) cancel "$1" ;;
  fire) fire "$1" ;;
  list) cat "$state" ;;
  *) add "$cmd" "$@" ;;
esac

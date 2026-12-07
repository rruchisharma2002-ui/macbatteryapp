#!/bin/bash
# Measures the resource usage of a running Mac Battery Guardian instance.
#
# Usage: scripts/measure-performance.sh [duration_seconds=600] [interval_seconds=30]
#
# Leave the popover and Settings window closed while it runs. Every interval it
# prints accumulated CPU time, memory (physical footprint, the "Memory" column in
# Activity Monitor), thread count, cumulative idle wake-ups and top's
# energy-impact score. It ends with a summary and stops cleanly if the app quits.
set -uo pipefail

DURATION=${1:-600}
INTERVAL=${2:-30}
PID=$(pgrep -x MacBatteryGuardian | head -1 || true)
if [[ -z "$PID" ]]; then
  echo "Mac Battery Guardian is not running." >&2
  exit 1
fi

cpu_seconds() {
  # ps cputime is [[h:]m]:ss.cc
  ps -o cputime= -p "$PID" 2>/dev/null | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; printf "%.2f", s }'
}
footprint_mb() { /usr/bin/footprint -p "$PID" 2>/dev/null | awk '/Footprint:/ { for (i = 1; i < NF; i++) if ($i == "Footprint:") { print $(i+1), $(i+2); exit } }'; }
threads() { echo $(( $(ps -M -p "$PID" | wc -l) - 1 )); }
top_fields() {
  # Two samples INTERVAL apart; the second has per-interval CPU% and POWER.
  # IDLEW is cumulative since launch.
  top -l 2 -s "$INTERVAL" -pid "$PID" -stats cpu,idlew,power 2>/dev/null | tail -1
}

printf "PID %s, sampling every %s s for %s s (keep the popover closed)\n\n" "$PID" "$INTERVAL" "$DURATION"
printf "%-8s %9s %10s %8s %7s %7s %6s\n" "time" "cpu_time" "footprint" "threads" "%cpu" "idlew" "power"

START_CPU=$(cpu_seconds)
START_TIME=$(date +%s)
START_IDLEW=$(top -l 1 -pid "$PID" -stats idlew 2>/dev/null | tail -1 | tr -d "+ ")
LAST_IDLEW=""
ELAPSED=0
while (( ELAPSED < DURATION )); do
  FIELDS=$(top_fields)
  if ! kill -0 "$PID" 2>/dev/null; then
    echo "App exited; stopping."
    break
  fi
  read -r CPU IDLEW POWER <<<"$FIELDS"
  IDLEW=${IDLEW%+}
  LAST_IDLEW=$IDLEW
  ELAPSED=$(( $(date +%s) - START_TIME ))
  printf "%-8s %9s %10s %8s %7s %7s %6s\n" "$(date +%H:%M:%S)" "$(cpu_seconds)" "$(footprint_mb)" "$(threads)" "$CPU" "$IDLEW" "$POWER"
  LAST_CPU=$(cpu_seconds)
done

echo
awk -v a="$START_CPU" -v b="${LAST_CPU:-$START_CPU}" -v d="$ELAPSED" -v w0="${START_IDLEW:-0}" -v w1="${LAST_IDLEW:-0}" 'BEGIN {
  if (d <= 0) { print "No complete interval measured."; exit }
  printf "Window: %d s\n", d
  printf "CPU time used: %.2f s  →  average CPU %.4f%%\n", b - a, (b - a) / d * 100
  printf "Idle wake-ups: %d  →  %.2f per minute\n", w1 - w0, (w1 - w0) / d * 60
}'

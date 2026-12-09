#!/usr/bin/env bash
# usage: timer.sh start|stop INC-xx   (records time-to-recover in mttr.csv)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIR="$ROOT/.timers"; CSV="$ROOT/mttr.csv"
cmd="${1:-}"; inc="${2:-}"
[ -n "$cmd" ] && [ -n "$inc" ] || { echo "usage: $0 start|stop INC-xx"; exit 1; }
mkdir -p "$DIR"
[ -s "$CSV" ] || echo 'incident,attempt,seconds,recorded_at' > "$CSV"
case "$cmd" in
  start)
    date +%s > "$DIR/$inc.start"
    echo "timer started for $inc" ;;
  stop)
    if [ ! -f "$DIR/$inc.start" ]; then echo "no running timer for $inc (nothing recorded)"; exit 0; fi
    secs=$(( $(date +%s) - $(cat "$DIR/$inc.start") ))
    attempt=$(( $(grep -c "^$inc," "$CSV" || true) + 1 ))
    echo "$inc,$attempt,$secs,$(date -u +%FT%TZ)" >> "$CSV"
    rm -f "$DIR/$inc.start"
    echo "recorded: $inc attempt $attempt recovered in ${secs}s" ;;
  *) echo "usage: $0 start|stop INC-xx"; exit 1 ;;
esac

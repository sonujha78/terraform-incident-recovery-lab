#!/usr/bin/env bash
# usage: state-restore.sh VERSION_ID   Writes an older state version back as the newest one.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
ENVN="${ENVN:-dev}"
VID="${1:-}"
[ -n "$VID" ] || { echo "usage: $0 VERSION_ID   (list them with: make state-versions)"; exit 1; }
load_state_env
KEY="irlab/$ENVN/terraform.tfstate"

keys="$(aws_state s3api list-objects-v2 --bucket "$STATE_BUCKET" --prefix "irlab/$ENVN/" --query 'Contents[].Key' --output text)"
if grep -q 'tflock' <<<"$keys"; then
  echo "A state lock exists. Resolve it first (see INC-01)."; exit 1
fi

mkdir -p "$ROOT/state-backups" "$ROOT/.timers"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
BADFILE="$ROOT/state-backups/$ENVN-bad-$stamp.tfstate"
CAND="$ROOT/.timers/restore-candidate.json"
FINAL="$ROOT/.timers/restore-final.json"

# 1. keep the current (bad) state for the postmortem
aws_state s3 cp "s3://$STATE_BUCKET/$KEY" - > "$BADFILE"

# 2. download the chosen version and validate it
state_get_version "$KEY" "$VID" > "$CAND"
if ! jq -e '.version == 4 and (.resources | length > 0)' "$CAND" >/dev/null 2>&1; then
  echo "Refusing: that version is empty or not a valid state file."; rm -f "$CAND"; exit 1
fi
cur_lineage="$(jq -r .lineage "$BADFILE")"
cand_lineage="$(jq -r .lineage "$CAND")"
if [ "$cur_lineage" != "$cand_lineage" ]; then
  echo "Refusing: lineage differs (current $cur_lineage, candidate $cand_lineage)."; rm -f "$CAND"; exit 1
fi

cur_serial="$(jq -r .serial "$BADFILE")"
cand_serial="$(jq -r .serial "$CAND")"
new_serial=$(( (cur_serial > cand_serial ? cur_serial : cand_serial) + 1 ))
echo "current : serial $cur_serial, $(jq '.resources | length' "$BADFILE") resources  (saved to ${BADFILE#$ROOT/})"
echo "candidate: serial $cand_serial, $(jq '.resources | length' "$CAND") resources, lineage matches"
echo "it will be written as the newest version with serial $new_serial"
read -r -p "Type yes to restore: " ans
[ "$ans" = "yes" ] || { echo "cancelled"; rm -f "$CAND"; exit 1; }

jq --argjson s "$new_serial" '.serial = $s' "$CAND" > "$FINAL"
( cd "$ROOT" && aws_state s3 cp ".timers/restore-final.json" "s3://$STATE_BUCKET/$KEY" >/dev/null )
rm -f "$CAND" "$FINAL"
echo "restored. Next: make verify INC=INC-04"

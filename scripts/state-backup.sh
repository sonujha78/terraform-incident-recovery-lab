#!/usr/bin/env bash
# Download the current remote state with a timestamp.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
ENVN="${ENVN:-dev}"
load_state_env
mkdir -p "$ROOT/state-backups"
out="$ROOT/state-backups/${ENVN}-$(date -u +%Y%m%dT%H%M%SZ).tfstate"
aws_state s3 cp "s3://$STATE_BUCKET/irlab/$ENVN/terraform.tfstate" - > "$out"
jq '{serial, lineage, resources: (.resources | length)}' "$out"
echo "saved: ${out#$ROOT/}"

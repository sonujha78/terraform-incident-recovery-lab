#!/usr/bin/env bash
# One report: containers, service, lock, drift, data.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
ENVN="${ENVN:-dev}"
load_state_env || exit 1

echo "== Detect report: env '$ENVN' at $(date -u +%FT%TZ) =="

echo; echo "-- containers"
docker ps -a --filter "label=$PROJECT_LABEL" --filter "label=env=$ENVN" --format '{{.Names}}|{{.Status}}' | sort | column -t -s '|'
docker ps -a --filter name=irlab-state --format '{{.Names}}|{{.Status}}' | column -t -s '|'

echo; echo "-- service (6 requests through the proxy)"
for i in $(seq 1 6); do curl -s -o /dev/null -w '%{http_code} ' "http://127.0.0.1:8085/"; done; echo

echo; echo "-- state lock"
keys="$(aws_state s3api list-objects-v2 --bucket "$STATE_BUCKET" --prefix "irlab/$ENVN/" --query 'Contents[].Key' --output text 2>&1)"
echo "$keys" | tr '\t' '\n'
if grep -q 'tflock' <<<"$keys"; then echo "LOCK PRESENT"; else echo "no lock"; fi

echo; echo "-- state versions in the bucket"
aws_state s3api list-object-versions --bucket "$STATE_BUCKET" --prefix "irlab/$ENVN/terraform.tfstate" \
  --query 'length(Versions)' --output text 2>/dev/null

echo; echo "-- data"
SQL="select count(*) || ' rows in orders' from orders"
docker exec "irlab-$ENVN-db" psql -U app -d orders -tAc "$SQL" 2>&1 | head -1

echo; echo "-- drift (terraform plan)"
tfs plan -var-file="envs/$ENVN.tfvars" -detailed-exitcode -lock-timeout=3s -no-color > /tmp/irlab-detect-plan.log 2>&1
rc=$?
case "$rc" in
  0) echo "NO DRIFT: infrastructure matches the code" ;;
  2) echo "CHANGES PENDING:"; grep -E '^  # |^Plan:' /tmp/irlab-detect-plan.log ;;
  *) echo "PLAN FAILED:"; grep -E -A8 '^Error|Error:' /tmp/irlab-detect-plan.log | head -20 ;;
esac
exit "$rc"

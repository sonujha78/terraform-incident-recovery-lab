#!/usr/bin/env bash
# One report: containers, service, lock, state vs reality, data, drift.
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
if grep -q 'tflock' <<<"$keys"; then
  info="$(aws_state s3 cp "s3://$STATE_BUCKET/irlab/$ENVN/terraform.tfstate.tflock" - 2>/dev/null)"
  created="$(jq -r .Created <<<"$info" 2>/dev/null)"
  age=$(( $(date +%s) - $(date -d "$created" +%s 2>/dev/null || date +%s) ))
  echo "LOCK PRESENT: id=$(jq -r .ID <<<"$info") who=$(jq -r .Who <<<"$info") op=$(jq -r .Operation <<<"$info") age=$((age / 60)) min"
  alive=0
  for p in $(pgrep -x terraform); do
    [ "$(readlink "/proc/$p/cwd")" = "$ROOT/stack" ] && alive=1
  done
  if [ "$alive" -eq 1 ]; then echo "a terraform process for this stack IS running (do not force-unlock)"
  else echo "no terraform process for this stack is running (lock may be orphaned)"; fi
else
  echo "no lock"
fi

echo; echo "-- state vs reality"
in_state=$(tfs state list 2>/dev/null | grep -c '^docker_container\.' || true)
in_docker=$(docker ps -a --filter "label=$PROJECT_LABEL" --filter "label=env=$ENVN" -q | wc -l)
echo "containers in state: $in_state | containers in Docker: $in_docker"
[ "$in_state" -ne "$in_docker" ] && echo "MISMATCH: state and Docker disagree"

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

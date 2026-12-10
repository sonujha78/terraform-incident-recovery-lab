#!/usr/bin/env bash
# Fails when a plan deletes or replaces a protected resource (database container, volumes).
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
ENVN="${ENVN:-dev}"
load_state_env || exit 1

mkdir -p "$ROOT/.timers"
PLAN="$ROOT/.timers/gate.tfplan"
tfs plan -var-file="envs/$ENVN.tfvars" -out="$PLAN" -lock-timeout=5s -no-color > /tmp/irlab-gate.log 2>&1
rc=$?
if [ "$rc" -ne 0 ]; then
  echo "GATE ERROR: the plan itself failed"
  grep -E -A6 'Error' /tmp/irlab-gate.log | head -15
  exit 2
fi

grep -E '^Plan:|^No changes' /tmp/irlab-gate.log || true

violations="$(tfs show -json "$PLAN" | jq -r '
  .resource_changes[]?
  | select(.change.actions | index("delete"))
  | select((.type == "docker_volume") or (.address | test("docker_container\\.(db|database)")))
  | "  " + .address + "   actions=" + (.change.actions | join(","))')"

if [ -z "$violations" ]; then
  echo "GATE PASS: no protected resource is deleted or replaced"
  exit 0
fi
echo "GATE FAIL: this plan deletes or replaces protected resources:"
echo "$violations"
exit 1

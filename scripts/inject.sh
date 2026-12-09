#!/usr/bin/env bash
# usage: inject.sh INC-xx   Creates a failure and prints only the symptom.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
ENVN="${ENVN:-dev}"
INC="${1:-}"
load_state_env || exit 1

lock_present() {
  aws_state s3api list-objects-v2 --bucket "$STATE_BUCKET" --prefix "irlab/$ENVN/" \
    --query 'Contents[].Key' --output text 2>/dev/null | grep -q 'terraform.tfstate.tflock'
}

case "$INC" in
  INC-01)
    lock_present && { echo "A lock already exists. Resolve it first, then inject."; exit 1; }
    LOG=/tmp/irlab-inc01.log
    # an apply that holds the state lock while it waits for approval
    sleep 6001 | terraform -chdir="$ROOT/stack" apply -var-file="envs/$ENVN.tfvars" \
      -var release_version=v9.9.9 > "$LOG" 2>&1 &
    for i in $(seq 1 30); do lock_present && break; sleep 1; done
    lock_present || { echo "could not create the incident (no lock appeared); see $LOG"; exit 1; }
    # simulate a CI runner dying: kill -9 the terraform process of THIS stack only
    for p in $(pgrep -x terraform); do
      [ "$(readlink "/proc/$p/cwd")" = "$ROOT/stack" ] && kill -9 "$p"
    done
    pkill -f '^sleep 6001$' || true
    sleep 1
    "$ROOT/scripts/timer.sh" start INC-01
    echo
    echo "INCIDENT INC-01 is live. Message from the team:"
    echo "  'Nobody can run terraform plan or apply on dev. It fails straight away.'"
    echo "Your job: detect, diagnose, fix. Then run:  make verify INC=INC-01"
    ;;
  *)
    echo "usage: $0 INC-01   (the other incidents are added one by one)"
    exit 1 ;;
esac

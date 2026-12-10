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

finish() {
  "$ROOT/scripts/timer.sh" start "$INC"
  echo
  echo "INCIDENT $INC is live. Message from the team:"
  echo "  '$1'"
  echo "Your job: detect, diagnose, fix. Then run:  make verify INC=$INC"
}

case "$INC" in
  INC-01)
    lock_present && { echo "A lock already exists. Resolve it first, then inject."; exit 1; }
    LOG=/tmp/irlab-inc01.log
    sleep 6001 | terraform -chdir="$ROOT/stack" apply -var-file="envs/$ENVN.tfvars" \
      -var release_version=v9.9.9 > "$LOG" 2>&1 &
    for i in $(seq 1 30); do lock_present && break; sleep 1; done
    lock_present || { echo "could not create the incident; see $LOG"; exit 1; }
    for p in $(pgrep -x terraform); do
      [ "$(readlink "/proc/$p/cwd")" = "$ROOT/stack" ] && kill -9 "$p"
    done
    pkill -f '^sleep 6001$' || true
    sleep 1
    finish "Nobody can run terraform plan or apply on dev. It fails straight away." 2>/dev/null
    ;;
  INC-02)
    docker inspect "irlab-$ENVN-app-2" >/dev/null 2>&1 || { echo "app-2 is already missing"; exit 1; }
    docker rm -f "irlab-$ENVN-app-2" >/dev/null
    finish "The capacity alert fired and the site feels slow under load. Someone mentioned they were cleaning up containers."
    ;;
  INC-03)
    terraform -chdir="$ROOT/stack" state list | grep -q 'docker_container.app\[0\]' \
      || { echo "app[0] is already missing from state"; exit 1; }
    terraform -chdir="$ROOT/stack" state rm 'docker_container.app[0]' >/dev/null
    finish "The dev deploy pipeline started failing today. The website itself is still up."
    ;;
  INC-04)
    lock_present && { echo "A lock exists. Resolve it first, then inject."; exit 1; }
    mkdir -p "$ROOT/.timers" "$ROOT/state-backups"
    GOOD="$ROOT/state-backups/$ENVN-before-INC-04-$(date -u +%Y%m%dT%H%M%SZ).tfstate"
    aws_state s3 cp "s3://$STATE_BUCKET/irlab/$ENVN/terraform.tfstate" - > "$GOOD"
    jq -e '.resources | length > 0' "$GOOD" >/dev/null 2>&1 \
      || { echo "the current state is not healthy; refusing to inject"; exit 1; }
    # someone uploads a state with an empty resource list (same lineage, newer serial)
    jq '.resources = [] | .outputs = {} | .serial += 1' "$GOOD" > "$ROOT/.timers/bad-state.json"
    ( cd "$ROOT" && aws_state s3 cp ".timers/bad-state.json" "s3://$STATE_BUCKET/irlab/$ENVN/terraform.tfstate" >/dev/null )
    rm -f "$ROOT/.timers/bad-state.json"
    finish "The nightly plan job now wants to ADD 10 resources and nothing is in state. The site is fine. Do NOT run apply." 
    ;;
  INC-05)
    lock_present && { echo "A lock exists. Resolve it first, then inject."; exit 1; }
    LOG=/tmp/irlab-inc05.log
    terraform -chdir="$ROOT/stack" apply -auto-approve -input=false \
      -var-file="envs/$ENVN.tfvars" -var release_version=v1.1.0 -var migration_ok=false > "$LOG" 2>&1
    rc=$?
    [ "$rc" -ne 0 ] || { echo "the apply unexpectedly succeeded; nothing to investigate"; exit 1; }
    finish "A deploy job for release v1.1.0 ended with an error. The pipeline log is in $LOG."
    ;;
  INC-06)
    git -C "$ROOT" diff --quiet -- stack \
      || { echo "stack/ has uncommitted changes; commit or revert them first"; exit 1; }
    mkdir -p "$ROOT/.timers"
    docker inspect -f '{{.Id}}' "irlab-$ENVN-db" > "$ROOT/.timers/INC-06.dbid"
    # rename the database resource: whichever name it has now becomes the other one
    if grep -q 'resource "docker_container" "database"' "$ROOT/stack/main.tf"; then
      FROM=database; TO=dbserver
    else
      FROM=db; TO=database
    fi
    # drop any moved block so the rename looks like a plain rename
    python3 - "$ROOT/stack/main.tf" <<'PYEOF'
import re, sys
p = sys.argv[1]
s = open(p).read()
s = re.sub(r'\n\s*moved \{[^}]*\}\n?', '\n', s)
open(p, 'w').write(s)
PYEOF
    sed -i -E "s/docker_container\.${FROM}\b/docker_container.${TO}/g; s/resource \"docker_container\" \"${FROM}\"/resource \"docker_container\" \"${TO}\"/" \
      "$ROOT/stack/main.tf" "$ROOT/stack/outputs.tf"
    finish "A teammate pushed 'rename the database resource'. The pipeline plan comment is very long, nobody has read it, and auto-merge is on."
    ;;
  INC-07)
    git -C "$ROOT" diff --quiet -- stack \
      || { echo "stack/ has uncommitted changes; commit or revert them first"; exit 1; }
    lock_present && { echo "A lock exists. Resolve it first, then inject."; exit 1; }
    mkdir -p "$ROOT/.timers"
    TOKEN="$(terraform -chdir="$ROOT/stack" state pull | jq -r '.resources[] | select(.type=="random_password" and .name=="api_token") | .instances[0].attributes.result')"
    [ -n "$TOKEN" ] && [ "$TOKEN" != "null" ] || { echo "api_token is not in state; apply the baseline first"; exit 1; }
    # remember only a hash of the leaked token, never the token
    printf '%s' "$TOKEN" | sha256sum | cut -d' ' -f1 > "$ROOT/.timers/INC-07.leaked"
    cat >> "$ROOT/stack/outputs.tf" <<'TFEOF'

# debug: print the token so it shows up in the CI log
output "api_token_debug" {
  value = nonsensitive(random_password.api_token.result)
}
TFEOF
    LOG=/tmp/irlab-inc07.log
    terraform -chdir="$ROOT/stack" apply -auto-approve -input=false -var-file="envs/$ENVN.tfvars" > "$LOG" 2>&1 \
      || { echo "the apply failed; see $LOG"; tail -5 "$LOG"; exit 1; }
    finish "Security says a credential is visible in the public CI log of the last deploy ($LOG). The site works normally."
    ;;
  INC-08)
    git -C "$ROOT" diff --quiet -- stack \
      || { echo "stack/ has uncommitted changes; commit or revert them first"; exit 1; }
    cur=$(( $(docker inspect -f '{{.HostConfig.Memory}}' "irlab-$ENVN-app-2") / 1024 / 1024 ))
    new=$(( cur * 2 ))
    # an engineer raises the memory limit by hand (swap = memory, as in the code)
    docker update --memory "${new}m" --memory-swap "${new}m" "irlab-$ENVN-app-2" >/dev/null
    finish "A nightly drift report flagged app-2. The on-call engineer says they 'fixed an out-of-memory problem at 3am'. There is no ticket."
    ;;
  INC-09)
    git -C "$ROOT" diff --quiet -- stack \
      || { echo "stack/ has uncommitted changes; commit or revert them first"; exit 1; }
    lock_present && { echo "A lock exists. Resolve it first, then inject."; exit 1; }
    mkdir -p "$ROOT/.timers"
    # a "release" is a commit: change the code, commit it, deploy it
    sed -i -E 's/^release_version *=.*/release_version = "v1.2.0"/; s/^release_healthy *=.*/release_healthy = false/' "$ROOT/stack/envs/$ENVN.tfvars"
    git -C "$ROOT" add stack/envs/$ENVN.tfvars
    git -C "$ROOT" commit -q -m "release v1.2.0: enable new request handling" -- stack/envs/$ENVN.tfvars
    git -C "$ROOT" rev-parse HEAD > "$ROOT/.timers/INC-09.badcommit"
    LOG=/tmp/irlab-inc09.log
    terraform -chdir="$ROOT/stack" apply -auto-approve -input=false -var-file="envs/$ENVN.tfvars" > "$LOG" 2>&1 \
      || { echo "the deploy failed; see $LOG"; tail -5 "$LOG"; exit 1; }
    finish "Customers report errors right after the v1.2.0 release. Support says the whole site shows an error page."
    ;;
  INC-10)
    git -C "$ROOT" diff --quiet -- stack \
      || { echo "stack/ has uncommitted changes; commit or revert them first"; exit 1; }
    LOCKF="$ROOT/stack/.terraform.lock.hcl"
    [ -f "$LOCKF" ] || { echo "no lock file found"; exit 1; }
    # a bad merge corrupts the recorded hashes of the random provider
    python3 - "$LOCKF" <<'PYEOF'
import re, sys
p = sys.argv[1]
s = open(p).read()
start = s.index('provider "registry.terraform.io/hashicorp/random"')
end = s.index('}\n', s.index('hashes', start))
block = s[start:end]
block2 = re.sub(r'"h1:[A-Za-z0-9+/=]+"', '"h1:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="', block)
block2 = re.sub(r'"zh:[0-9a-f]{64}"', '"zh:' + '0' * 64 + '"', block2)
open(p, 'w').write(s[:start] + block2 + s[end:])
PYEOF
    rm -rf "$ROOT/stack/.terraform/providers/registry.terraform.io/hashicorp/random"
    LOG=/tmp/irlab-inc10.log
    terraform -chdir="$ROOT/stack" init -input=false > "$LOG" 2>&1 \
      && { echo "init unexpectedly worked; nothing to investigate"; exit 1; }
    finish "The CI pipeline fails at 'terraform init' on the main branch. Nothing was deployed. Last change merged: 'resolve merge conflict'."
    ;;
  *)
    echo "usage: $0 INC-01 | INC-02 | INC-03 | INC-04 | INC-05 | INC-06 | INC-07 | INC-08 | INC-09 | INC-10   (all ten are available)"
    exit 1 ;;
esac

#!/usr/bin/env bash
# usage: verify.sh INC-xx   Confirms recovery, then stops the timer.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
ENVN="${ENVN:-dev}"
INC="${1:-}"
[ -n "$INC" ] || { echo "usage: $0 INC-xx"; exit 1; }
load_state_env || exit 1

fail=0
ok()  { printf 'PASS  %s\n' "$1"; }
bad() { printf 'FAIL  %s\n' "$1"; fail=1; }

keys="$(aws_state s3api list-objects-v2 --bucket "$STATE_BUCKET" --prefix "irlab/$ENVN/" --query 'Contents[].Key' --output text 2>&1)"
grep -q 'tflock' <<<"$keys" && bad "state lock still present" || ok "no state lock in the bucket"

n=$(for i in $(seq 1 6); do curl -s -o /dev/null -w '%{http_code}\n' "http://127.0.0.1:8085/"; done | grep -c '^200$')
[ "$n" -eq 6 ] && ok "service answers 6 of 6 requests with HTTP 200" || bad "service answered only $n of 6 requests"

notok=$(docker ps -a --filter "label=$PROJECT_LABEL" --filter "label=env=$ENVN" --format '{{.Names}} {{.Status}}' | grep -vc '(healthy)')
[ "$notok" -eq 0 ] && ok "all stack containers healthy" || bad "$notok container(s) not healthy"

rows=$(docker exec "irlab-$ENVN-db" psql -U app -d orders -tAc 'select count(*) from orders' 2>/dev/null || echo 0)
[ "${rows:-0}" -ge 5 ] && ok "database has $rows rows (baseline is 5)" || bad "database has ${rows:-0} rows, expected at least 5"

tfs plan -var-file="envs/$ENVN.tfvars" -detailed-exitcode -lock-timeout=5s -no-color >/dev/null 2>&1
[ $? -eq 0 ] && ok "terraform plan shows no changes" || bad "terraform plan is not clean"

if [ -f "$ROOT/.timers/$INC.dbid" ]; then
  now="$(docker inspect -f '{{.Id}}' "irlab-$ENVN-db" 2>/dev/null || echo none)"
  [ "$now" = "$(cat "$ROOT/.timers/$INC.dbid")" ] \
    && ok "database container was not recreated" || bad "database container was recreated"
fi

if [ -f "$ROOT/.timers/$INC.leaked" ]; then
  cur="$(tfs state pull 2>/dev/null | jq -r '.resources[] | select(.type=="random_password" and .name=="api_token") | .instances[0].attributes.result')"
  if [ "$(printf '%s' "$cur" | sha256sum | cut -d' ' -f1)" = "$(cat "$ROOT/.timers/$INC.leaked")" ]; then
    bad "the leaked token is still the active token (rotate it)"
  else
    ok "the leaked token was rotated"
  fi
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "irlab-$ENVN-app-1" 2>/dev/null \
    | grep -qxF "API_TOKEN=$cur" && ok "running app nodes use the new token" || bad "running app nodes do not use the new token"
  "$ROOT/scripts/secret-scan.sh" >/dev/null 2>&1 && ok "secret scan is clean" || bad "secret scan still finds an exposed secret"
fi

if [ -f "$ROOT/.timers/$INC.badcommit" ]; then
  served="$(curl -s http://127.0.0.1:8085/ | grep -o 'release: [^<]*' | sort -u | tr '\n' ' ')"
  case "$served" in
    *v1.2.0*) bad "still serving the bad release ($served)" ;;
    *)        ok "bad release is gone (serving: $served)" ;;
  esac
fi

echo
if [ "$fail" -eq 0 ]; then
  echo "RESULT: $INC RECOVERED"
  "$ROOT/scripts/timer.sh" stop "$INC"
else
  echo "RESULT: $INC NOT YET RECOVERED (timer keeps running)"
fi
exit "$fail"

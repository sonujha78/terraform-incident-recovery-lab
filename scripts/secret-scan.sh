#!/usr/bin/env bash
# Looks for Terraform-generated secrets in outputs, pipeline logs and tracked files.
# Never prints a secret value.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
load_state_env || exit 1

mkdir -p "$ROOT/.timers"
STATE="$ROOT/.timers/scan-state.json"
tfs state pull > "$STATE" 2>/dev/null || { echo "cannot read the state"; exit 2; }

fail=0
echo "== Secret scan =="
echo "INFO  secrets always live inside the state file. Protect the state bucket."

while IFS=$'\t' read -r name val; do
  [ -n "$val" ] || continue
  echo "-- secret '$name' (${#val} characters)"

  out="$(jq -r --arg v "$val" '.outputs | to_entries[]
        | select((.value.sensitive != true) and ((.value.value | tostring) | contains($v)))
        | .key' "$STATE")"
  if [ -n "$out" ]; then echo "FAIL  appears in non-sensitive output(s): $(echo $out)"; fail=1
  else echo "PASS  not in any non-sensitive output"; fi

  logs="$(grep -lF -- "$val" /tmp/irlab-*.log 2>/dev/null | tr '\n' ' ')"
  if [ -n "$logs" ]; then echo "FAIL  found in pipeline log(s): $logs"; fail=1
  else echo "PASS  not in any pipeline log"; fi

  files="$(git -C "$ROOT" grep -lF -- "$val" 2>/dev/null | tr '\n' ' ')"
  if [ -n "$files" ]; then echo "FAIL  found in tracked file(s): $files"; fail=1
  else echo "PASS  not in any tracked file"; fi
done < <(jq -r '.resources[]? | select(.type=="random_password")
               | .name + "\t" + .instances[0].attributes.result' "$STATE")

echo "-- code check"
smell="$(git -C "$ROOT" grep -n 'nonsensitive(' -- stack 2>/dev/null)"
if [ -n "$smell" ]; then
  echo "FAIL  nonsensitive() strips protection from a secret:"; echo "$smell" | sed 's/^/        /'; fail=1
else
  echo "PASS  no nonsensitive() in the code"
fi

echo
[ "$fail" -eq 0 ] && echo "RESULT: SCAN CLEAN" || echo "RESULT: SECRET EXPOSED"
exit "$fail"

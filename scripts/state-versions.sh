#!/usr/bin/env bash
# List recent versions of the state object and what each one contains.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
ENVN="${ENVN:-dev}"
N="${1:-8}"
load_state_env || exit 1
KEY="irlab/$ENVN/terraform.tfstate"

printf '%-34s %-8s %-7s %-10s %s\n' MODIFIED_UTC SIZE SERIAL RESOURCES VERSION_ID
aws_state s3api list-object-versions --bucket "$STATE_BUCKET" --prefix "$KEY" \
  --query "Versions[?Key=='$KEY'].[LastModified,Size,VersionId,IsLatest]" --output text | sort -r | head -n "$N" |
while IFS=$'\t' read -r when size vid latest; do
  body="$(state_get_version "$KEY" "$vid" 2>/dev/null)"
  serial="$(jq -r '.serial // "?"' <<<"$body" 2>/dev/null)"
  res="$(jq -r '.resources | length' <<<"$body" 2>/dev/null)"
  mark=""; [ "$latest" = "True" ] && mark="  <- current"
  printf '%-34s %-8s %-7s %-10s %s%s\n' "$when" "$size" "${serial:-?}" "${res:-?}" "$vid" "$mark"
done

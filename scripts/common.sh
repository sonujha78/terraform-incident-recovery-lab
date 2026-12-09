#!/usr/bin/env bash
# Shared helpers for the Incident Recovery Lab.
PROJECT_LABEL="project=terraform-incident-recovery-lab"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATE_ENV="$ROOT/.state.env"

load_state_env() {
  [ -f "$STATE_ENV" ] || { echo "Missing $STATE_ENV. Run the bootstrap first." >&2; return 1; }
  # shellcheck disable=SC1090
  source "$STATE_ENV"
}

# AWS CLI against the local state backend. Runs in Docker, nothing to install.
aws_state() {
  load_state_env || return 1
  docker run --rm --network host -v "$PWD":/work -w /work \
    -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_DEFAULT_REGION \
    amazon/aws-cli --endpoint-url "$STATE_ENDPOINT" "$@"
}

# Terraform against the stack, with the state backend credentials loaded
tfs() {
  load_state_env || return 1
  terraform -chdir="$ROOT/stack" "$@"
}

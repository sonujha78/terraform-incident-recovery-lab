# INC-03: Resource exists but is missing from state

**Symptom:** the pipeline fails (name already in use), but the site is still up.

## Runbook
1. `make detect`: "containers in state" is lower than "containers in Docker".
2. Find which one is missing: compare `terraform state list` with `docker ps`.
3. Do NOT delete the running container. Import it instead:
   `ID=$(docker inspect -f '{{.Id}}' irlab-dev-app-1)`
   `source scripts/common.sh; tfs import -var-file=envs/dev.tfvars 'docker_container.app[0]' "$ID"`
4. `make plan`. Read it. The Docker provider cannot read back uploaded files, so an imported
   container is likely to be replaced on the next apply. That is a provider limitation, not drift.
5. `make apply` (the other node keeps serving), then `make verify INC=INC-03`.

## Prevention
Review every `state rm`. Back up state first (`make state-backup`). Prefer `import` blocks in code.

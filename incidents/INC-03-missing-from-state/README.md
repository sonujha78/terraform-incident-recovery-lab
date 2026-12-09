# INC-03: Resource exists but is missing from state

**Symptom:** the pipeline fails (name already in use), but the site is still up.

## Runbook
1. `make detect`: "containers in state" is lower than "containers in Docker".
2. Find which one is missing: compare `terraform state list` with `docker ps`.
3. Do NOT delete the running container. Import it instead:
   `ID=$(docker inspect -f '{{.Id}}' irlab-dev-app-1)`
   `source scripts/common.sh; tfs import -var-file=envs/dev.tfvars 'docker_container.app[0]' "$ID"`
4. `make plan`. Read it. After an import the Docker provider cannot fill in `env`, `labels`,
   `networks_advanced` and `upload`, so the plan shows `# forces replacement` and wants to replace
   the imported container. This is a provider limitation, not drift. It is safe if another node
   keeps serving and the plan touches only that one container.
5. `make apply`, then `make verify INC=INC-03`.

## If another incident is active at the same time
Import first. Then restore capacity before cleaning up:
`terraform apply -target='docker_container.app[1]'`, then a full `apply`. Never run a full apply
first: the name conflict stops it halfway.

## Prevention
Review every `state rm`. Back up state first (`make state-backup`). Prefer `import` blocks in code.

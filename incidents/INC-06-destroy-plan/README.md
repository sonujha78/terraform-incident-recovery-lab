# INC-06: A change wants to destroy the database

**Symptom:** a pull request (here, a resource rename) produces a plan with a destroy of the
database container. Nothing is broken yet. The damage happens only if someone applies it.

## Runbook
1. Do NOT apply. Read the plan: `make plan`. Look for `will be destroyed` / `must be replaced`.
2. `make gate`: the plan gate reads the plan as JSON and lists protected resources being deleted.
3. Understand why. A renamed resource address looks like "delete the old, create the new" to Terraform.
4. Fix, either way:
   - Revert the change: `git checkout -- stack/`
   - Keep the rename safely with a `moved` block in `stack/main.tf`:
     `moved { from = docker_container.db   to = docker_container.database }`
     then `make plan` must show the resource only as "has moved", with no destroy.
5. `make gate` must pass. If the move is kept, `make apply` records it in state (no container change).
6. `make verify INC=INC-06`: plan clean AND the database container is the same one as before.

## Prevention
- `prevent_destroy = true` on the database (blocks a plain replace, but NOT a rename: the old
  address disappears from the code, so the protection disappears with it).
- The plan gate in CI, a required human review for any plan that deletes, no auto-merge for infra.
- Use `moved` blocks for every rename or refactor.

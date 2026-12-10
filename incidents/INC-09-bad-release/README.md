# INC-09: A bad release and a fast rollback

**Symptom:** right after a deploy, customers see errors. Every node serves HTTP 500.

## Runbook
1. Confirm: `make detect` (`page body check` shows 500; `/health` of the proxy still says ok,
   because the proxy health only proves the proxy is alive, not the app).
2. What changed? `git log --oneline -5` and `git show --stat HEAD`.
3. ROLL BACK FIRST, investigate later. Do not debug on a broken production site.
   `git revert --no-edit <bad commit>` (a new commit that undoes it, history stays honest)
4. `make plan`, read it: app nodes go back to the previous release. Database is not touched.
5. `make apply`, then `make verify INC=INC-09`.
6. Push the revert, then find the real bug on a branch.

## Other ways back
- Apply with the old value: `tfs apply -var-file=envs/dev.tfvars -var release_version=v1.0.0 -var release_healthy=true`
  (fast, but Git no longer matches the live site until you commit the same change).
- Never `git reset --hard` shared history.

## Prevention
Health checks that test the app itself (not only the proxy), a gradual rollout (one node first),
automatic rollback when the check fails, and small releases.

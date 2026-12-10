# INC-08: Configuration drift (a manual change nobody told Terraform about)

**Symptom:** the nightly drift report flags a resource. The service works.
Someone changed a live setting by hand (here: raised a memory limit with `docker update`).

## Runbook
1. `make detect`: which resource, which setting? (`setting: ~ memory ...`)
2. `make drift-detail`: refresh-only plan = what changed OUTSIDE Terraform, nothing else.
3. Find the person and the reason. Do not apply before you know why it was changed.
4. DECIDE:
   - **Revert** (the change was wrong or temporary): `make apply`. Terraform puts the code's value back.
     Warn the person first, because the problem they fixed will return.
   - **Accept** (the change was right): make the CODE match, in Git, with a reviewed commit.
     Set `app_memory_mb` in `stack/envs/dev.tfvars` to the live value, `make plan`, `make apply`.
     The other nodes catch up to the new value as well.
5. `make verify INC=INC-08`: plan clean.
6. Write the decision and reason in the postmortem.

## Why a plain apply is not a decision
`apply` silently chooses "revert". If the manual fix was needed, the outage it prevented comes back.

## Prevention
Scheduled drift checks (`make detect` in cron or CI), an on-call way to change things through
Terraform quickly, and a rule that every manual change gets a ticket and a follow-up commit.

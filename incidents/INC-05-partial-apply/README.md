# INC-05: Apply fails halfway

**Symptom:** a deploy job ended with an error. Some resources were changed, one step failed,
and Terraform marked it `tainted`. Reality no longer matches the code.

## Runbook
1. Read the FIRST error in the pipeline log, not the last. Later lines are consequences.
   `grep -n -B2 -A6 'Error' /tmp/irlab-inc05.log | head -40`
2. `make detect`: which release is served, which resource is tainted, what the plan wants.
3. `make state-backup`, so the half-finished state can be inspected later.
4. Fix the CAUSE (here: the job ran with a failing migration; the code and variables are correct).
5. `make plan`, read it: the app nodes return to the release in the code and the tainted step is replaced.
6. `make apply`. Terraform continues from what it recorded.
7. `make verify INC=INC-05`.

## Other tools
- `terraform apply -replace='<address>'` forces one resource to be recreated.
- `terraform untaint '<address>'` clears the mark when the resource is known to be fine.
- `-target` is a last resort. Always follow it with a full `plan`.

## Prevention
Run `plan` in CI before `apply`. Keep changes small. Make migration steps idempotent so a re-run is safe.

# INC-07: Secret leaked in a Terraform output and the CI log

**Symptom:** security reports a credential in a public pipeline log. The service works.

## Runbook
1. Treat the secret as compromised from now on. Removing the line is not enough.
2. `make scan`: where does it appear? (non-sensitive output, pipeline log, tracked file, `nonsensitive()` in code)
3. Remove the leak from the code: `git checkout -- stack/outputs.tf`
   (or delete the output, and never wrap a secret in `nonsensitive()`).
4. Rotate: generate a new secret and roll it out. One command does both here:
   `tfs apply -var-file=envs/dev.tfvars -replace=random_password.api_token`
   (that also removes the output from state, because the code no longer has it).
5. `make verify INC=INC-07`: leaked token rotated, running nodes use the new one, scan clean.
6. In real life: delete or restrict the exposed log, check access logs for use of the old secret.

## Important
Terraform state always contains secret values, even when outputs are `sensitive`. Marking
something sensitive only hides it in plan and apply output. Protect the state bucket,
encrypt it at rest, and limit who can read it.

## Prevention
Never use `nonsensitive()` on secrets. Run `make scan` in CI on every commit. Keep logs private.
Prefer a secrets manager over generated values in state.

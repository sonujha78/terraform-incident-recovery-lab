# INC-10: Provider lock file mismatch

**Symptom:** `terraform init` fails. The error names a provider and says the downloaded package does
not match any of the checksums recorded in `.terraform.lock.hcl`. Nothing is deployed.

## Runbook
1. Read the error: which provider, which version.
   `grep -n -A8 'Error' /tmp/irlab-inc10.log | head -30`
2. What changed? `git diff stack/.terraform.lock.hcl` and `git log --oneline -3 -- stack/.terraform.lock.hcl`
3. Decide:
   - The change was NOT intended (merge accident): restore it, `git checkout -- stack/.terraform.lock.hcl`
   - The change WAS intended (new provider version): regenerate the hashes, then commit:
     `terraform -chdir=stack init -upgrade` or
     `terraform -chdir=stack providers lock -platform=linux_amd64 -platform=darwin_arm64`
4. `tfs init` (it loads the backend credentials), then `make plan` (must be clean) and `make verify INC=INC-10`.

## Never
Never delete the lock file in CI to "make it work". It is the record that every machine gets
the same provider binaries. Never edit hashes by hand.

## Prevention
Always commit the lock file, review changes to it like code, pin provider versions,
and run `terraform init` in CI on every pull request.

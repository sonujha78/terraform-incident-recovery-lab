# INC-04: State overwritten or corrupted

**Symptom:** `terraform plan` wants to ADD every resource, `terraform state list` is empty or short,
but the service is up. A wrong file was written to the state bucket.

## Runbook
1. Do NOT run `apply`. It would try to create things that already exist and stop halfway.
2. `make detect`: "in state" is far lower than "in Docker"; the plan wants to add everything.
3. `make state-versions`: find the newest version that still has the right number of resources.
   The bad version is usually much smaller and has 0 resources.
4. `make state-restore VID=<version id>`: the script saves the bad state, checks the candidate
   (valid, not empty, same lineage), writes it back as the newest version with a higher serial.
5. `make verify INC=INC-04`: plan must show no changes.

## Why the serial is raised
`terraform state push` refuses to overwrite a newer serial. A restored state is written with
serial = highest known + 1 so history stays in order.

## Prevention
Versioning on the state bucket, write access limited to the pipeline, scheduled `make state-backup`,
and a check that alerts when the resource count in state drops.

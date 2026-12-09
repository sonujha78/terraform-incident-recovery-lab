# INC-01: Stuck state lock

**Symptom:** `terraform plan` / `apply` fail with `Error acquiring the state lock` (HTTP 412).

## Runbook
1. Read the Lock Info: ID, Who, Operation, Created.
2. Is the holder alive? `pgrep -x terraform` and check the working directory of each PID
   (`readlink /proc/<pid>/cwd`). Check CI jobs too in a real team.
3. If a live process owns it, wait or stop that process with `kill -INT <pid>` (never `kill -9`).
4. If nothing is running (orphan lock): `make state-backup`, then
   `terraform force-unlock <LOCK_ID>`.
5. Verify: `make verify INC=INC-01`.

## Prevention
One pipeline per state, `-lock-timeout`, never force-unlock without steps 1 and 2.

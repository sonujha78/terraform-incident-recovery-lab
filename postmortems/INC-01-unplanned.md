# Postmortem: INC-01 Stuck state lock (unplanned, first occurrence)

- **Date:** 2026-12-09
- **Impact:** every `terraform plan` and `apply` on the dev stack failed; no infrastructure was affected
- **Detection:** `apply` failed with `Error acquiring the state lock` and HTTP `412 PreconditionFailed`

## Timeline
| Time (UTC) | Event |
|---|---|
| 06:27:31 | Lock created by `OperationTypeApply`, user `sonu@jha`, ID `4e5b5b2b-3f99-2518-725c-5136433b87df` |
| about 06:33 | New `apply` fails: lock held |
| 06:34 | `pgrep -x terraform` finds no process; `.tflock` still in the bucket (orphan lock) |
| 06:35:53 | State backed up before touching the lock (`serial 3`, 9 resources) |
| about 06:36 | `terraform force-unlock <ID>` succeeds |
| about 06:38 | Plan works again; baseline restored; plan exit code 0 |

## Root cause
An earlier `apply` ended without releasing its lock (the terminal session holding it was no longer running). The exact cause was not confirmed.

## What went well
- The lock error named the holder, the operation and the creation time.
- The state was backed up before the lock was forced open.

## What was slow
- The first reaction was to type an answer into the wrong terminal. There was no single command to answer "who holds the lock and is it alive?".

## Prevention added
- `make detect` shows the lock, the services and drift in one report.
- Rule: never `force-unlock` before confirming that no process is running and backing up the state.
- Use `-lock-timeout` in scripts so a briefly held lock is waited for, not treated as an error.

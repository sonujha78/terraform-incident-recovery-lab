# Terraform Incident Recovery Lab

> A local, production-style lab where you break Terraform-managed infrastructure on purpose, then detect, fix, verify and document each incident the way an on-call DevOps engineer does. Everything runs on your own machine with Docker. No cloud account, no cost.

![Terraform](https://img.shields.io/badge/IaC-Terraform-7B42BC)
![Docker](https://img.shields.io/badge/Runtime-Docker-2496ED)
![Linux](https://img.shields.io/badge/OS-Linux-FCC624)
![Bash](https://img.shields.io/badge/Automation-Bash-4EAA25)
![License](https://img.shields.io/badge/License-MIT-green)

Most Terraform tutorials teach you to build. Real DevOps and SRE work is often about what to do when something goes wrong: a stuck lock, a deleted server, a corrupted state file, a plan that wants to destroy the database, a leaked secret. This project builds a small stack (proxy, app nodes, database) with **versioned remote state**, then **injects ten realistic incidents**. For each one you practise the full loop: detect, diagnose, fix, verify, prevent and write it down. A timer records how long every recovery takes.

> **Honest scope:** this is a *production-style local lab*. It uses Docker containers instead of cloud servers, one host instead of several, and a local S3-compatible store for state. The incidents, commands and recovery techniques are the real ones used on production Terraform. See [Local lab vs real production](#6-local-lab-vs-real-production).

---

## Table of contents

1. [Why this project exists](#1-why-this-project-exists)
2. [What it trains](#2-what-it-trains)
3. [What is inside](#3-what-is-inside)
4. [Architecture](#4-architecture)
5. [Where this is used in real production](#5-where-this-is-used-in-real-production)
6. [Local lab vs real production](#6-local-lab-vs-real-production)
7. [Tech stack](#7-tech-stack)
8. [Repository structure](#8-repository-structure)
9. [Safety: only touches its own resources](#9-safety-only-touches-its-own-resources)
10. [Prerequisites](#10-prerequisites)
11. [Step-by-step build](#11-step-by-step-build)
12. [Make commands](#12-make-commands)
13. [How to run an incident](#13-how-to-run-an-incident)
14. [The ten incidents](#14-the-ten-incidents)
15. [Results](#15-results)
16. [Script reference](#16-script-reference)
17. [Lessons learned](#17-lessons-learned)
18. [Troubleshooting](#18-troubleshooting)
19. [Interview talking points](#19-interview-talking-points)
20. [Roadmap](#20-roadmap)
21. [Cleanup](#21-cleanup)
22. [License](#22-license)

---

## 1. Why this project exists

The dangerous Terraform moments are rarely the first deployment. They are:

- a CI job killed halfway, leaving the **state locked**;
- someone deleting or changing a resource **by hand**;
- an `apply` that **fails halfway** and leaves infrastructure half-built;
- a **corrupted or overwritten state file**;
- a plan that quietly wants to **destroy the database**;
- a **secret** that ended up in an output or a log;
- a bad release that needs a **fast rollback**;
- a provider **lock file** problem that blocks every pipeline.

Engineers who have practised these in a safe place stay calm when they happen for real. This lab is that safe place, and every recovery is scripted, timed and documented.

## 2. What it trains

| Skill | Where it shows up |
|---|---|
| Reading Terraform errors and plans carefully | every incident |
| Remote state, locking and versioning | INC-01, INC-04 |
| State surgery: `import`, `state rm`, `moved`, `-replace`, `-target`, `force-unlock` | INC-01, INC-03, INC-05, INC-06 |
| Automated safety nets: plan gate, secret scan, drift report | INC-06, INC-07, INC-08 |
| Choosing between reverting and accepting a change | INC-08 |
| Fast rollback with Git | INC-09 |
| Linux incident habits: `ps`, `pgrep`, `curl`, `jq`, `docker`, `journalctl`-style logging | all |
| Measuring recovery time and writing postmortems | all |

## 3. What is inside

**Infrastructure (`stack/`)**: a private Docker network, an Nginx proxy, two Nginx app nodes, and a PostgreSQL database with a data volume. The database is protected with `prevent_destroy`. App nodes receive a generated API token. A release step runs an idempotent database migration.

**Remote state (`bootstrap/`)**: a local S3-compatible store ([RustFS](https://github.com/rustfs/rustfs)) with a **versioned** bucket. Terraform uses the S3 backend with native locking (`use_lockfile`).

**Toolkit (`scripts/`)**: Bash scripts to inject incidents, detect problems, verify recovery, time it, back up and restore state, gate dangerous plans and scan for leaked secrets.

**Runbooks (`incidents/`)**: one runbook per incident, plus a postmortem template.

## 4. Architecture

### 4.1 Components

```mermaid
flowchart TB
    dev["You in the terminal<br/>make, terraform, scripts"]

    subgraph host["Your machine: Linux or WSL2 with Docker"]
        subgraph state["State backend (bootstrap)"]
            rustfs["RustFS container irlab-state<br/>127.0.0.1:9000 S3 API, 9001 console"]
            bucket[("Bucket tfstate<br/>versioning ON<br/>state object + lock object")]
            rustfs --- bucket
        end

        subgraph net["Docker network irlab-dev-net"]
            proxy["Nginx proxy<br/>127.0.0.1:8085"]
            app1["app-1 Nginx"]
            app2["app-2 Nginx"]
            db["PostgreSQL database<br/>prevent_destroy"]
            vol[("volume db-data")]
        end
    end

    dev -->|"terraform apply, plan, import"| rustfs
    dev -->|"curl"| proxy
    proxy -->|"DNS alias app-pool"| app1
    proxy --> app2
    app1 -.-> db
    app2 -.-> db
    db --- vol
```

### 4.2 The incident loop

```mermaid
flowchart LR
    inj["make inject INC=xx<br/>creates the failure,<br/>starts the timer"] --> det["make detect<br/>containers, service, lock,<br/>state vs Docker, drift"]
    det --> dia["Diagnose<br/>read the first error,<br/>runbook in incidents/"]
    dia --> fix["Fix<br/>correct Terraform technique"]
    fix --> ver["make verify INC=xx<br/>checks service, state, plan<br/>stops the timer"]
    ver --> mttr[("mttr.csv<br/>time to recover")]
    ver --> pm["Postmortem<br/>postmortems/"]
```

### 4.3 State versions and restore (INC-04)

```mermaid
flowchart LR
    s1["version serial 13<br/>9 resources, good"] --> s2["version serial 14<br/>0 resources, BAD"]
    s2 --> list["make state-versions<br/>lists real versions<br/>with serial and resource count"]
    list --> pick["pick the newest good version"]
    pick --> chk["make state-restore<br/>checks: valid, not empty,<br/>same lineage"]
    chk --> keep["saves the bad state<br/>to state-backups/"]
    keep --> new["writes it back as the newest version<br/>serial = highest + 1"]
    new --> ok["terraform plan: no changes"]
```

### 4.4 Drift: revert or accept (INC-08)

```mermaid
flowchart TD
    d["make detect shows a change<br/>made outside Terraform"] --> who["Find who changed it and why"]
    who --> q{"Was the change right?"}
    q -->|"No or temporary"| rev["Revert: make apply<br/>(warn the person first)"]
    q -->|"Yes"| acc["Accept: put the value in code<br/>(tfvars), review, commit"]
    acc --> pl["make plan then make apply<br/>other nodes catch up"]
    rev --> v["make verify"]
    pl --> v
```

## 5. Where this is used in real production

| Practice in this lab | In real teams |
|---|---|
| Versioned remote state with locking | S3 with versioning and locking, Terraform Cloud, GCS |
| `force-unlock` only after checking the holder | Standard on-call rule for stuck pipelines |
| State backup before any state surgery | Routine before `import`, `state rm`, `state push` |
| `terraform import` and `moved` blocks | Adopting existing resources, refactoring without downtime |
| Plan gate reading the plan as JSON | Policy checks in CI (OPA, Conftest, Sentinel) |
| Secret scan and token rotation | Incident response for leaked credentials |
| Drift detection with `-detailed-exitcode` | Scheduled drift jobs in CI |
| Revert-first rollbacks | Release management and incident response |
| Committed provider lock file | Reproducible builds across laptops and CI |
| Postmortems and time to recover | Blameless postmortems, MTTR tracking |

## 6. Local lab vs real production

| Topic | This lab | Real production |
|---|---|---|
| Compute | Docker containers | Cloud VMs, auto scaling groups, Kubernetes |
| State backend | Local RustFS on one machine | Managed object storage with access control and encryption at rest |
| Availability | One host | Multiple hosts and zones |
| Secrets | Generated by Terraform, kept in state | Secrets manager |
| Rollout | Both app nodes replaced together | Rolling or blue/green deploys |
| Alerts | Scripts you run by hand | Monitoring and paging tools |
| Time to recover | Measured with a timer | Tracked as MTTR in an incident system |

Do not deploy this lab as-is to production. Use it to learn and demonstrate the recovery patterns.

## 7. Tech stack

| Layer | Tool |
|---|---|
| IaC | Terraform 1.10 or newer (tested with 1.17.2) |
| Providers | `kreuzwerker/docker ~> 3.0`, `hashicorp/random ~> 3.6`, `hashicorp/local ~> 2.4`, built-in `terraform_data` |
| Runtime | Docker (tested with 29.1.3) on Linux or WSL2 |
| State backend | RustFS (S3-compatible, Apache 2.0), image pinned by digest |
| Services | Nginx 1.27, PostgreSQL 16 |
| Tools | Bash, jq, curl, git, make, python3, AWS CLI (runs in a Docker container, nothing to install) |

**Why RustFS and not MinIO?** MinIO's community Docker images are no longer published. Before building on RustFS, a smoke test checked the two features this lab depends on: bucket versioning (two versions of one object were kept) and conditional writes (the second `If-None-Match: *` write was rejected with HTTP 412), which is what Terraform's native lock uses.

## 8. Repository structure

```
terraform-incident-recovery-lab/
|-- README.md
|-- LICENSE                          MIT
|-- Makefile                         every workflow as a make target
|-- .gitignore                       state, credentials, backups and timers excluded
|-- mttr.csv                         time-to-recover log (committed)
|-- bootstrap/                       RustFS container, bucket, versioning, credentials file
|   |-- versions.tf  variables.tf  main.tf
|-- stack/                           the infrastructure we break and repair
|   |-- backend.tf  versions.tf  providers.tf
|   |-- variables.tf  main.tf  outputs.tf
|   |-- envs/dev.tfvars
|   |-- templates/                   nginx and page templates
|-- scripts/
|   |-- common.sh                    helpers: tfs, aws_state, state_get_version
|   |-- inject.sh                    creates INC-01 to INC-10
|   |-- detect.sh                    one status report
|   |-- verify.sh                    checks recovery, stops the timer
|   |-- timer.sh                     writes mttr.csv
|   |-- plan-gate.sh                 blocks plans that delete protected resources
|   |-- secret-scan.sh               finds leaked generated secrets
|   |-- state-backup.sh  state-versions.sh  state-restore.sh
|-- incidents/INC-01 ... INC-10/     one runbook (README.md) per incident
|-- postmortems/                     TEMPLATE.md and a real postmortem for INC-01
|-- state-backups/                   downloaded state files (git-ignored)
```

## 9. Safety: only touches its own resources

A developer machine usually runs other containers. This lab leaves them alone:

- Every container, network, volume and image created here is named `irlab-*` and carries the label `project=terraform-incident-recovery-lab`.
- All scripts filter by that label.
- Incident injection only targets `irlab-*` resources.
- Public images are created with `keep_locally = true`, so `terraform destroy` never removes images other projects might use.
- **Nothing in this project runs `docker system prune`, `docker image prune` or `docker volume prune`.** Do not run them as part of cleanup.
- All ports are bound to `127.0.0.1` only: `8085` (proxy), `9000` and `9001` (state backend).
- Credentials live in `.state.env` (mode 600, git-ignored). Terraform state and the state backend's own data never go to Git.

## 10. Prerequisites

- Linux, or Windows with WSL2 (Ubuntu recommended)
- Docker, usable without `sudo`
- Terraform 1.10 or newer (needed for S3-native locking)
- git, make, jq, curl, python3
- Free local ports: `8085`, `9000`, `9001`
- Internet access for the first run (Nginx, PostgreSQL, RustFS and AWS CLI images)

```bash
docker --version && docker ps
terraform -version
git --version && jq --version && make --version && python3 --version
ss -tulpn 2>/dev/null | grep -E ':(8085|9000|9001)\b' || echo "ALL PORTS FREE"
```

If `docker ps` says permission denied: `sudo usermod -aG docker $USER && newgrp docker`.

## 11. Step-by-step build

### Step 1: Clone

```bash
git clone https://github.com/sonujha78/terraform-incident-recovery-lab.git
cd terraform-incident-recovery-lab
```

### Step 2: Create the versioned state backend

`bootstrap/` has its own small Terraform configuration with **local** state. This mirrors the real chicken-and-egg problem of creating a state bucket. It creates the RustFS container, a data volume, the `tfstate` bucket with **versioning on**, and a git-ignored credentials file `.state.env`.

```bash
cd bootstrap
terraform init
terraform plan
terraform apply
cd ..
```

Verify:

```bash
source scripts/common.sh
docker ps --filter label=project=terraform-incident-recovery-lab --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
curl -s -o /dev/null -w 'health: %{http_code}\n' http://127.0.0.1:9000/health
aws_state s3api get-bucket-versioning --bucket tfstate
ls -l .state.env
```

Expected: `irlab-state` is running, `health: 200`, versioning `Enabled`, and `.state.env` has mode `-rw-------`.

### Step 3: Build the stack on the remote backend

`source scripts/common.sh` gives you two helpers: `tfs` (Terraform in `stack/` with the backend credentials loaded) and `aws_state` (AWS CLI against the local backend, run in Docker).

```bash
source scripts/common.sh
tfs init
tfs validate
tfs plan -var-file=envs/dev.tfvars
tfs apply -var-file=envs/dev.tfvars
```

Type `yes` when asked. Terraform creates the network, the nodes, the database with its volume, a seed step (5 rows in `orders`), a migration step and two generated passwords.

### Step 4: Check it

```bash
for i in $(seq 1 6); do curl -s localhost:8085 | grep node; done
curl -s -o /dev/null -w 'proxy health: %{http_code}\n' localhost:8085/health
docker exec irlab-dev-db psql -U app -d orders -tc 'select count(*) from orders'
tfs state list
aws_state s3api list-objects-v2 --bucket tfstate --query 'Contents[].Key' --output text
make detect
```

Expected: `app-1` and `app-2` alternate, proxy health `200`, 5 rows, the state object `irlab/dev/terraform.tfstate` exists, and `make detect` ends with `NO DRIFT`.

### Step 5: Baseline checks the toolkit relies on

```bash
make gate     # GATE PASS: no protected resource is deleted or replaced
make scan     # RESULT: SCAN CLEAN
make verify INC=BASELINE   # all PASS (timer line says nothing recorded, which is fine)
```

You are ready to inject incidents.

## 12. Make commands

| Command | What it does |
|---|---|
| `make detect` | One report: containers, service, state lock, state vs Docker by name, data, tainted resources, drift |
| `make inject INC=INC-01` | Creates an incident and starts the timer (INC-01 to INC-10) |
| `make verify INC=INC-01` | Checks recovery and stops the timer, writing `mttr.csv` |
| `make state-backup` | Downloads the current remote state to `state-backups/` |
| `make state-versions` | Lists real versions of the state with serial and resource count |
| `make state-restore VID=<id>` | Restores an older version after validating it |
| `make plan` / `make apply` | Terraform plan or apply for the stack |
| `make gate` | Plan gate: fails if a protected resource would be deleted or replaced |
| `make scan` | Secret scan |
| `make drift-detail` | Refresh-only plan: what changed outside Terraform |

`make detect` returns exit code 2 when changes are pending (drift), which Make prints as `Error 2`. That is expected, not a failure of the tool.

## 13. How to run an incident

```bash
make inject INC=INC-01      # prints only the symptom, not the cause
make detect                 # look around
# ... diagnose and fix using the runbook in incidents/INC-01-state-lock/README.md ...
make verify INC=INC-01      # PASS lines, then "recovered in NNs"
cat mttr.csv
```

Do each incident **twice**. The second run is usually much faster, and that gain is the point. Never run `apply` blindly while an incident is live: read the plan first.

## 14. The ten incidents

Every runbook lives in `incidents/INC-xx-*/README.md`. Summary:

### INC-01: Stuck state lock
- **Symptom:** every `plan` and `apply` fails with `Error acquiring the state lock` and HTTP `412 PreconditionFailed`.
- **Injection:** an `apply` is started and killed with `kill -9` while it holds the lock.
- **Detect:** the error shows lock ID, who, operation and creation time. `make detect` also shows the lock age and whether a Terraform process for this stack is alive.
- **Fix:** confirm no process is running, **back up the state first**, then `terraform force-unlock <ID>`.
- **Prevent:** one pipeline per state, `-lock-timeout`, never force-unlock without checking the holder.

### INC-02: Resource deleted by hand
- **Symptom:** capacity drops; the site may still answer because the proxy skips a dead node.
- **Injection:** `docker rm -f irlab-dev-app-2`.
- **Detect:** `make detect` shows a name in state that is not in Docker, and the plan wants to create it.
- **Fix:** `make apply`.
- **Prevent:** limit manual changes, scheduled drift checks.

### INC-03: Resource exists but is missing from state
- **Symptom:** the pipeline fails with `container name already in use`, but the site is up.
- **Injection:** `terraform state rm 'docker_container.app[0]'`.
- **Detect:** `make detect` shows a name in Docker that is not in state.
- **Fix:** back up the state, then `terraform import`. The Docker provider cannot read back some arguments, so the next plan shows `# forces replacement` for the imported container. That is a provider limitation, not drift; it is safe when another node keeps serving.
- **Prevent:** review every `state rm`, back up state first.

### INC-04: State overwritten or corrupted
- **Symptom:** the plan wants to **add every resource** while everything is running.
- **Injection:** a state with an empty resource list is uploaded to the bucket.
- **Detect:** `in state: 0 | in Docker: 4`, `Plan: 10 to add`. **Do not apply.**
- **Fix:** `make state-versions`, pick the newest version with the right resource count, `make state-restore VID=...`. The script saves the bad state, checks the candidate and writes it back with a higher serial.
- **Prevent:** bucket versioning, restricted write access, scheduled state backups.

### INC-05: Apply fails halfway
- **Symptom:** a deploy ended with an error; a step failed and Terraform marked it `tainted`; live release and code disagree.
- **Injection:** an apply with a failing migration step.
- **Detect:** read the **first** error in the log, then `make detect` (release served vs code, tainted resource).
- **Fix:** back up state, fix the cause, `make plan`, `make apply`. Terraform continues from what it recorded. Because the migration is idempotent, re-running it is safe.
- **Prevent:** plan in CI first, small changes, idempotent migrations.

### INC-06: A change wants to destroy the database
- **Symptom:** a pull request (a resource rename) produces a plan that destroys the database container. Nothing is broken until someone applies.
- **Injection:** the database resource is renamed in code.
- **Detect:** `make gate` reads the plan as JSON and fails with `docker_container.<name> actions=delete`.
- **Fix:** either revert the change (`git checkout -- stack/`) or keep the rename safely with a `moved` block. `make verify` also proves the database container was **not recreated**.
- **Important:** `prevent_destroy` does **not** protect against a rename, because the old address disappears from the code together with its `lifecycle` rule. The plan gate and `moved` blocks are the real protection.

### INC-07: Secret leaked in an output and a log
- **Symptom:** security finds a credential in a public pipeline log.
- **Injection:** a debug output wraps the token in `nonsensitive()` and is applied.
- **Detect:** `make scan` finds the secret in a non-sensitive output, a pipeline log and a `nonsensitive()` call. It never prints the secret value.
- **Fix:** remove the output and **rotate**: `terraform apply -replace=random_password.api_token`. A leaked secret is treated as compromised even after the line is removed. `make verify` checks the token changed and the running nodes use the new one.
- **Remember:** Terraform state always contains secret values. Protect the state bucket.

### INC-08: Configuration drift (revert or accept)
- **Symptom:** a drift report flags a node; someone changed a memory limit by hand at 3am.
- **Injection:** `docker update` doubles the memory limit of one node.
- **Detect:** `make detect` shows `setting: ~ memory = 128 -> 64`; `make drift-detail` (a refresh-only plan) shows what changed outside Terraform. The update is in-place, no container is replaced.
- **Fix, a decision:** **revert** with `make apply`, or **accept** by putting the live value in `stack/envs/dev.tfvars`, committing, then applying so the other node catches up. Both paths were run.
- **Prevent:** scheduled drift checks, a quick way to change things through Terraform, a ticket for every manual change.

### INC-09: Bad release and fast rollback
- **Symptom:** customers see errors right after a release.
- **Injection:** a release commit sets a broken config and is applied.
- **Detect:** `make detect` shows `500 on /` while `/health` of the proxy still answers `200`: the proxy is healthy, the site is not.
- **Fix:** roll back first, debug later: `git revert --no-edit HEAD`, `make plan`, `make apply`, push.
- **Prevent:** health checks that test the app itself, gradual rollout, automatic rollback.

### INC-10: Provider lock file mismatch
- **Symptom:** `terraform init` fails: the package does not match the checksums in `.terraform.lock.hcl`.
- **Injection:** the recorded hashes of one provider are corrupted, like a bad merge.
- **Detect:** the error names the provider and version; `git diff` shows the lock file changed.
- **Fix:** if unintended, `git checkout -- stack/.terraform.lock.hcl` and `terraform init`; if intended, regenerate with `terraform init -upgrade` or `terraform providers lock` and commit.
- **Never:** delete the lock file in CI, or edit hashes by hand.

## 15. Results

Times come from `mttr.csv`, measured by `timer.sh` from injection to a successful `make verify`.

| Incident | First attempt | Second attempt | Notes |
|---|---|---|---|
| INC-01 Stuck state lock | 106 s | **29 s** | |
| INC-02 Resource deleted by hand | 458 s | 237 s | second run done together with INC-03 |
| INC-03 Missing from state | 169 s | 241 s | second run done together with INC-02, not comparable |
| INC-04 State overwritten | 306 s | **77 s** | |
| INC-05 Apply fails halfway | 140 s | **68 s** | |
| INC-06 Rename wants to destroy the database | 574 s | **38 s** | first run included comparing both fixes |
| INC-07 Secret leaked | 211 s | **73 s** | |
| INC-08 Drift | 77 s (revert) | 42 s (accept) | two different decisions |
| INC-09 Bad release | 63 s | **31 s** | |
| INC-10 Lock file mismatch | 31 s | not recorded | |

**How to read these numbers honestly:** the timer includes reading output and thinking, not only machine time, and the first runs of some incidents included learning and comparing options. They show the learning curve in this guided session, not a benchmark of Terraform or of any team.

## 16. Script reference

| Script | Purpose |
|---|---|
| `common.sh` | Defines the project label, `load_state_env`, `aws_state` (AWS CLI in Docker against the local backend), `state_get_version` and `tfs` (Terraform in `stack/`) |
| `inject.sh INC-xx` | Creates the incident, records what is needed to verify it, starts the timer |
| `detect.sh` | Containers, service status codes, release served, state lock (with age and holder), state vs Docker **by name**, data row count, tainted resources, drift |
| `verify.sh INC-xx` | Lock gone, service answers, containers healthy, data intact, plan clean, plus incident-specific checks; stops the timer only on success |
| `timer.sh start/stop INC-xx` | Writes `mttr.csv` |
| `plan-gate.sh` | Saves a plan, reads it as JSON, fails if a protected resource has a `delete` action; exit 0 pass, 1 violation, 2 plan error |
| `secret-scan.sh` | Looks for generated secrets in non-sensitive outputs, pipeline logs, tracked files and `nonsensitive()` calls |
| `state-backup.sh` | Downloads the current state with a timestamp |
| `state-versions.sh` | Lists versions of the state object only (lock files excluded) with serial and resource count |
| `state-restore.sh VID` | Saves the current state, validates the chosen version (valid, not empty, same lineage), writes it back with serial = highest + 1 |

Variables: `ENVN` selects the environment (default `dev`).

## 17. Lessons learned

These came from running the lab, not from theory:

1. **A conditional write is the lock.** The `412 PreconditionFailed` error is not a failure of the backend. It is the lock working: Terraform creates a lock object only if none exists.
2. **Back up before touching the lock or the state.** Every state operation in this lab starts with `make state-backup`.
3. **Lock objects show up as versions.** Listing all versions of everything in the bucket mixes state and lock objects. The version lister filters on the state key.
4. **Count checks can hide two problems.** With one container missing from state and another missing from Docker, the counts matched. Comparing **names** found both.
5. **Import is not always clean.** After `terraform import` the Docker provider wants to replace the container. Plan it, check that only that container is touched, and make sure another node serves meanwhile.
6. **Order matters when incidents overlap.** Restore capacity first (`-target`), then clean up with a full apply.
7. **`prevent_destroy` does not stop a rename.** Add a plan gate and use `moved` blocks.
8. **A rename ripples.** The rename also replaced a seed step whose trigger referenced the database; it was harmless only because the step is idempotent. Read the whole plan.
9. **`terraform output` can print secrets** when `nonsensitive()` was used. Rotate leaked secrets; do not just remove the line.
10. **Proxy health is not app health.** A healthy proxy in front of broken nodes passes a naive check.
11. **A full apply can replace every node at once.** That briefly takes the site down. Real systems use rolling updates.
12. **Make hides exit codes.** `make gate` returns 2 when the script returns 1. In CI call the script directly.

## 18. Troubleshooting

| Problem | Cause and fix |
|---|---|
| `Error acquiring the state lock` | See INC-01. Check `pgrep -x terraform`, back up state, then `terraform force-unlock <ID>` |
| `docker pull` times out during apply | Pull the image by hand (`docker pull <image>`), then re-run apply |
| `make state-restore` says `Refusing: lineage differs` | You picked a version from another state; choose one from `make state-versions` |
| A command with `<...>` or placeholder text fails | Replace placeholders with real values; the restore script refuses ID values that are not real versions |
| `make plan` shows no lines with `grep` | Use `make plan` (it uses `-no-color`); colours break `grep` patterns |
| `terraform output` prints a secret | See INC-07: rotate the secret |
| `InvalidAccessKeyId` or 403 on `terraform init` or `plan` | The state backend credentials are not loaded in this terminal. Run Terraform through `tfs` (it loads `.state.env`), not plain `terraform -chdir=stack ...` |
| `no running timer for INC-xx (nothing recorded)` | You ran `verify` without a fresh `make inject` first; inject again to record a time |
| Another project's containers are missing from output | They are not part of this lab; all scripts filter by label |

## 19. Interview talking points

- *How do you recover a stuck lock safely?* Read the lock info, check that no process holds it, back up the state, then `force-unlock`, then verify with a plan.
- *The state was overwritten. What now?* Do not apply. List versions of the state object, choose the newest good one by serial and resource count, check the lineage, write it back with a higher serial, verify the plan is clean.
- *How do you stop a rename from destroying a database?* A `moved` block for the rename, `prevent_destroy` for plain replacements, and a plan gate in CI that reads the plan as JSON.
- *A resource was changed by hand. Revert or accept?* Find out why. Revert if it was wrong; if it was right, put it in code through review, then apply.
- *A secret appeared in a log.* Treat it as compromised, remove the leak, rotate the secret, check who used it, and remember that state holds secrets.
- *Why did your first release rollback take longer than the second?* Reading, deciding and comparing options; the second time the runbook was muscle memory.

## 20. Roadmap

- Run the plan gate and secret scan in GitHub Actions
- Postmortems for all ten incidents (only INC-01 has a real one)
- Rolling replacement with `create_before_destroy` for the app nodes
- Policy as code with Conftest or OPA
- A cloud variant with S3 state and a managed database

## 21. Cleanup

Only this project's resources are removed. Do this in order.

**1. Allow the protected database to be destroyed.** In `stack/main.tf`, change `prevent_destroy = true` to `false` in the database resource (this is the one place the protection must be lifted on purpose), then:

```bash
source scripts/common.sh
tfs destroy -var-file=envs/dev.tfvars
```

**2. Remove the state backend.** This deletes the state history too, so do it last:

```bash
cd bootstrap
terraform destroy
cd ..
```

**3. Confirm nothing is left:**

```bash
docker ps -a --filter label=project=terraform-incident-recovery-lab
docker volume ls --filter label=project=terraform-incident-recovery-lab
docker network ls --filter label=project=terraform-incident-recovery-lab
```

All three must be empty. If anything remains, remove it by its exact `irlab-...` name.

Public images (`nginx`, `postgres`, `rustfs/rustfs`, `amazon/aws-cli`) are kept on purpose because other projects may use them. Check with `docker ps -a --format '{{.Names}}  {{.Image}}'` before removing any with `docker rmi <image>`.

**Never** use `docker system prune`, `docker image prune` or `docker volume prune` here.

## 22. License

MIT. See [LICENSE](LICENSE).

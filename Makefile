.RECIPEPREFIX = >
SHELL := /usr/bin/env bash
ENVN ?= dev

.PHONY: detect inject verify state-backup plan apply

detect:
> ENVN=$(ENVN) ./scripts/detect.sh

inject:
> ENVN=$(ENVN) ./scripts/inject.sh $(INC)

verify:
> ENVN=$(ENVN) ./scripts/verify.sh $(INC)

state-backup:
> ENVN=$(ENVN) ./scripts/state-backup.sh

plan:
> source scripts/common.sh && tfs plan -no-color -var-file=envs/$(ENVN).tfvars

apply:
> source scripts/common.sh && tfs apply -var-file=envs/$(ENVN).tfvars

.PHONY: state-versions state-restore

state-versions:
> ENVN=$(ENVN) ./scripts/state-versions.sh

state-restore:
> ENVN=$(ENVN) ./scripts/state-restore.sh $(VID)

.PHONY: gate

gate:
> ENVN=$(ENVN) ./scripts/plan-gate.sh

.PHONY: scan

scan:
> ENVN=$(ENVN) ./scripts/secret-scan.sh

.PHONY: drift-detail

drift-detail:
> source scripts/common.sh && tfs plan -refresh-only -no-color -var-file=envs/$(ENVN).tfvars | grep -v 'Refreshing state'

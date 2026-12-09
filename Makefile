.RECIPEPREFIX = >
SHELL := /usr/bin/env bash

.PHONY: detect inject verify state-backup

detect:       ## report on containers, service, lock, drift and data
> ./scripts/detect.sh

inject:       ## make inject INC=INC-01
> ./scripts/inject.sh $(INC)

verify:       ## make verify INC=INC-01
> ./scripts/verify.sh $(INC)

state-backup: ## download the current remote state
> ./scripts/state-backup.sh

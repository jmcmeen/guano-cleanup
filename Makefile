# guano-cleanup — reusable GUANO GPS correction for Wildlife Acoustics WAV files.
#
# Common usage:
#   make setup
#   make dry-run DATA_DIR=/path/to/project SITES=sites.csv
#   make apply   DATA_DIR=/path/to/project SITES=sites.csv
#   make apply   DATA_DIR=/path/to/project SITES=sites.csv WAMD=1  # also fix legacy WAMD
#   make verify  DATA_DIR=/path/to/project SITES=sites.csv
#   make test

# ---- configuration -------------------------------------------------------
SITES    ?= sites.example.csv
DATA_DIR ?=
# WAMD=1 also corrects the legacy Wildlife Acoustics WAMD copy of the
# coordinates on files that carry it (dry-run/apply). Off by default.
WAMD     ?=
WAMD_FLAG := $(if $(WAMD),--wamd,)
VENV     := .venv
BIN      := $(VENV)/bin
PYTHON   := $(BIN)/python

# Put the venv's bin on PATH so the scripts find `riffy`/`python` without
# needing the venv to be "activated".
export PATH := $(CURDIR)/$(BIN):$(PATH)

.DEFAULT_GOAL := help

# ---- helpers -------------------------------------------------------------
# `make <target> DATA_DIR=...` — guard that DATA_DIR was provided.
require-data-dir:
	@if [ -z "$(DATA_DIR)" ]; then \
		echo "error: DATA_DIR is required, e.g. make $(MAKECMDGOALS) DATA_DIR=/path/to/project SITES=sites.csv" >&2; \
		exit 2; \
	fi

# ---- targets -------------------------------------------------------------
.PHONY: help setup dry-run apply verify test lint clean require-data-dir

help: ## Show this help
	@echo "guano-cleanup targets:"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "Vars: DATA_DIR=<data root>  SITES=<mapping csv, default $(SITES)>"

setup: ## Create the uv venv and install pinned dependencies (riffy==0.3.1)
	uv venv --clear $(VENV)
	uv pip install --python $(PYTHON) -r requirements.txt
	@echo "Setup complete. riffy: $$($(PYTHON) -c 'import riffy; print(riffy.__version__)' 2>/dev/null || echo 'not found')"

dry-run: require-data-dir ## Preview coordinate edits without writing (WAMD=1 to include WAMD)
	scripts/update-gps.sh --data-dir "$(DATA_DIR)" --sites "$(SITES)" $(WAMD_FLAG)

apply: require-data-dir ## Write coordinates (creates .bak backups; WAMD=1 to include WAMD)
	scripts/update-gps.sh --data-dir "$(DATA_DIR)" --sites "$(SITES)" --apply $(WAMD_FLAG)

verify: require-data-dir ## Read back metadata and confirm it matches the mapping
	scripts/verify-gps.sh --data-dir "$(DATA_DIR)" --sites "$(SITES)"

test: ## Run the self-contained end-to-end test harness
	tests/test_update_gps.sh

lint: ## Run shellcheck on the scripts (skipped if shellcheck is absent)
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck scripts/*.sh tests/*.sh; \
	else \
		echo "shellcheck not installed — skipping"; \
	fi

clean: ## Remove the venv, backups, and transient test fixtures
	rm -rf $(VENV) .tmp-test
	find . -name '*.bak' -not -path './.git/*' -delete

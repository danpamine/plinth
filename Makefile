SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help

ARGS ?=

.PHONY: help install build run test coverage pre-commit pre-push ci clean

help: ## List every target with its description
	@awk 'BEGIN { FS = ":.*## " } /^[a-zA-Z0-9_-]+:.*## / { printf "  %-12s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

install: ## Configure git hooks and install the pinned tools
	@if [[ "$$(git rev-parse --is-inside-work-tree 2>/dev/null)" != true ]]; then \
		printf 'install: not inside a git work tree\n' >&2; \
		exit 1; \
	fi
	git config core.hooksPath hooks
	@if ! .devsecops/install-tools.sh; then \
		printf 'install: the git hooks need these tools; run make install again\n' >&2; \
		exit 1; \
	fi

build: ## Build bin/plinth from ./cmd/plinth
	go build -o bin/plinth ./cmd/plinth

run: ## Run plinth with ARGS="..."
	go run ./cmd/plinth $(ARGS)

test: ## Run the Go test step of the pipeline
	PROJECT_ROOT="$(CURDIR)" .devsecops/steps/go-test.sh

coverage: ## Run the Go coverage step of the pipeline
	PROJECT_ROOT="$(CURDIR)" .devsecops/steps/go-coverage.sh

pre-commit: ## Run the pipeline in pre-commit mode
	.devsecops/runner.sh pre-commit

pre-push: ## Run the pipeline in pre-push mode
	.devsecops/runner.sh pre-push

ci: ## Run the pipeline in ci mode
	.devsecops/runner.sh ci

clean: ## Remove bin/
	rm -rf bin/

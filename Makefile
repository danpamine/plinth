SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help

ARGS ?=

.PHONY: help install build run test coverage clean

help: ## List every target with its description
	@awk 'BEGIN { FS = ":.*## " } /^[a-zA-Z0-9_-]+:.*## / { printf "  %-12s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

install: ## Configure git hooks and install the pinned tools
	@if [[ "$$(git rev-parse --is-inside-work-tree 2>/dev/null)" != true ]]; then \
		printf 'install: not inside a git work tree\n' >&2; \
		exit 1; \
	fi
	git config core.hooksPath hooks
	@if git remote get-url origin >/dev/null 2>&1 && \
		! git config --get-all remote.origin.fetch >/dev/null 2>&1; then \
		git config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'; \
	fi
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

clean: ## Remove bin/
	rm -rf bin/

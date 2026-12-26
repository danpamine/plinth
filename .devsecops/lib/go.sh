#!/usr/bin/env bash
# Shared setup of the Go steps. Sourced, never executed.
set -u -o pipefail

# go_setup <step>: enters the module at PROJECT_ROOT, or fails. Settings from
# outside the repository (go env file, GOFLAGS, workspace, target platform)
# are dropped, so none of them can choose what the step judges.
go_setup() {
  cd "${PROJECT_ROOT:?PROJECT_ROOT is not set}" || exit 1
  export GOENV=off GOWORK=off GOFLAGS=
  unset GOOS GOARCH CGO_ENABLED
  if [[ ! -f go.mod ]]; then
    printf '%s: no go.mod at the project root\n' "$1" >&2
    exit 1
  fi
}

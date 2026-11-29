#!/usr/bin/env bash
# Helpers for steps that only matter when files of one kind are staged.
# Sourced by steps, never executed. bash 3.2 compatible (macOS /bin/bash).
#
# The filter applies to the pre-commit mode only. pre-push and ci always run
# the whole step, because they check what leaves the machine and ci cannot
# trust a local filter. Outside the runner (RUNNER_MODE unset) a step also
# runs whole.

# staged_skip_unless <what> <glob>...
# In pre-commit, exits 10 (SKIP, reason "no staged <what>") when no staged
# file matches any glob. Globs follow `case` rules, so `*.rs` matches at any
# depth, and a root-level and a nested name need two globs (`Cargo.toml` and
# `*/Cargo.toml`). Deleted files do not count. When git cannot list the
# staged files the step runs: a failed filter must never hide a check.
staged_skip_unless() {
  local what=$1 files file glob
  shift
  [[ ${RUNNER_MODE:-} == pre-commit ]] || return 0
  files=$(git -c core.quotePath=false diff --cached --name-only \
    --diff-filter=ACMR 2>/dev/null) || return 0
  while IFS= read -r file; do
    [[ -n $file ]] || continue
    for glob in "$@"; do
      # shellcheck disable=SC2254
      case $file in
        $glob) return 0 ;;
      esac
    done
  done <<<"$files"
  printf 'no staged %s\n' "$what"
  exit 10
}

# staged_export <dir>: writes the staged version of every added, copied,
# modified or renamed file into <dir>, keeping its path. The index content
# is exported, so an unstaged edit or an untracked file is never included.
staged_export() {
  git -c core.quotePath=false diff --cached --name-only --diff-filter=ACMR \
    -z | git checkout-index --prefix="$1/" -z --stdin
}

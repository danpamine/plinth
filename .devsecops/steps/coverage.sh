#!/usr/bin/env bash
# Pipeline step: run the tests under coverage and require 100% of lines.
# Coverage-hiding attributes are rejected before the gate runs.
set -u -o pipefail
cd "${PROJECT_ROOT:?PROJECT_ROOT is not set}" || exit 1

if command -v rustup >/dev/null 2>&1 &&
  ! rustup component list --installed 2>/dev/null | grep -q '^llvm-tools'; then
  printf 'coverage: llvm-tools component is missing for the pinned toolchain\n' >&2
  exit 1
fi

while IFS= read -r file; do
  if grep -n -E '#\[(coverage|cfg_attr\([^]]*coverage)' "$file"; then
    printf 'coverage: coverage exclusion annotations are not allowed\n' >&2
    exit 1
  fi
done < <(find . -path ./target -prune -o -type f -name '*.rs' -print)

exec cargo llvm-cov --workspace --locked --fail-under-lines 100

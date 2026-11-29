#!/usr/bin/env bash
# Pipeline step: deny every lint warning and every suppression.
set -u -o pipefail
cd "${PROJECT_ROOT:?PROJECT_ROOT is not set}" || exit 1

while IFS= read -r file; do
  if grep -n -E '#\[(allow|expect)\(' "$file"; then
    printf 'rust-clippy: lint suppression is not allowed\n' >&2
    exit 1
  fi
done < <(find . -path ./target -prune -o -type f -name '*.rs' -print)

exec cargo clippy --workspace --all-targets -- -D warnings

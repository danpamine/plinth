#!/usr/bin/env bash
# Pipeline step: every Go file must be formatted by gofmt. In pre-commit it
# judges the staged content and is skipped when no Go file is staged.
set -u -o pipefail
cd "${PROJECT_ROOT:?PROJECT_ROOT is not set}" || exit 1
# shellcheck source=../lib/staged.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/staged.sh"
# shellcheck source=../lib/go.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/go.sh"
staged_skip_unless 'Go files' '\.go$'

if [[ ${RUNNER_MODE:-} == pre-commit ]]; then
  staged=$(mktemp -d "${TMPDIR:-/tmp}/plinth-go-format.XXXXXX") || exit 1
  trap 'rm -rf "$staged"' EXIT HUP INT TERM
  staged_export "$staged" || {
    printf 'go-format: cannot export the staged files\n' >&2
    exit 1
  }
  cd "$staged" || exit 1
else
  go_setup go-format
fi

unformatted=$(gofmt -l .) || exit 1
if [[ -n $unformatted ]]; then
  printf 'go-format: unformatted files:\n%s\n' "$unformatted" >&2
  exit 1
fi

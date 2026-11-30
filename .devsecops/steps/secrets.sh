#!/usr/bin/env bash
# Pipeline step: scan for secrets. Findings are redacted; a missing scanner
# is a failure, never a silent pass. In pre-commit only the staged content
# is scanned (the index version, not the working tree); pre-push and ci scan
# the whole working tree.
set -u -o pipefail
root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
if ! command -v gitleaks >/dev/null 2>&1; then
  printf 'secrets: gitleaks is not installed\n' >&2
  exit 1
fi
cd "$root" || exit 1
# shellcheck source=../lib/staged.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/staged.sh"
staged_skip_unless 'files' '.*'

scan() {
  gitleaks dir --no-banner --redact --report-format json --report-path - .
}

if [[ ${RUNNER_MODE:-} != pre-commit ]]; then
  scan
  exit $?
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/plinth-secrets.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
if ! staged_export "$tmp"; then
  printf 'secrets: cannot export the staged files\n' >&2
  exit 1
fi
cd "$tmp" || exit 1
scan

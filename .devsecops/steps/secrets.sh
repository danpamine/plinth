#!/usr/bin/env bash
# Pipeline step: scan the working tree for secrets. Findings are redacted;
# a missing scanner is a failure, never a silent pass.
set -u -o pipefail
root=${PROJECT_ROOT:?PROJECT_ROOT is not set}
if ! command -v gitleaks >/dev/null 2>&1; then
  printf 'secrets: gitleaks is not installed\n' >&2
  exit 1
fi
cd "$root" || exit 1
exec gitleaks dir --no-banner --redact --report-format json --report-path - .

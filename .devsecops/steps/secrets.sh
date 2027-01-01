#!/usr/bin/env bash
# Pipeline step: scan for secrets. Findings are redacted; a missing scanner
# is a failure, never a silent pass. Scanner configuration files and inline
# allow comments are rejected. In pre-commit only the staged content is
# scanned (the index version, not the working tree); pre-push and ci scan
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
  local configs allows allow_marker
  if ! configs=$(
    find . -path './.git' -prune -o \
      \( -name '.gitleaks*' -o -name 'gitleaks.toml' -o -name 'gitleaksignore' \) \
      -print
  ); then
    printf 'secrets: failed to scan for scanner configuration files\n' >&2
    exit 1
  fi
  if [[ -n $configs ]]; then
    printf '%s\n' "$configs" | LC_ALL=C sort >&2
    printf 'secrets: scanner configuration files are not allowed\n' >&2
    exit 1
  fi
  allow_marker='gitleaks'':allow'
  allows=$(
    find . -path './.git' -prune -o -type f \
      -exec grep -HalF "$allow_marker" {} +
  )
  if [[ -n $allows ]]; then
    printf '%s\n' "$allows" | LC_ALL=C sort >&2
    printf 'secrets: %s is not allowed\n' "$allow_marker" >&2
    exit 1
  fi
  unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
  gitleaks dir --no-banner --redact --ignore-gitleaks-allow \
    --report-format json --report-path - .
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
